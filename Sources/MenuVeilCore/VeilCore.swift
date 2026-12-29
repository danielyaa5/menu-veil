import Foundation
import CoreGraphics

/// Which left-side menu bar items MenuVeil should cover.
public enum CoverScope: String, CaseIterable, Codable, Sendable {
    /// Covers File, Edit, View, Window, Help, etc. while leaving the Apple logo and active app name visible.
    case appMenusOnly
    /// Covers the active app name as well as its menus, leaving only the Apple logo visible.
    case includeAppName

    public var displayName: String {
        switch self {
        case .appMenusOnly:
            return "App Menus Only (File, Edit, View…)"
        case .includeAppName:
            return "Include App Name"
        }
    }
}

/// Which region of the menu bar reveals the veiled menus when hovered.
public enum HoverTriggerZone: String, CaseIterable, Codable, Sendable {
    /// Only hovering over the left-side menu strip (or app name when inline icons occupy the space) reveals the menus.
    case leftMenuStrip
    /// Hovering anywhere along the top menu bar reveals the menus.
    case entireMenuBar

    public var displayName: String {
        switch self {
        case .leftMenuStrip:
            return "Left Menu Strip Only"
        case .entireMenuBar:
            return "Entire Menu Bar"
        }
    }
}

/// Width preset used when Accessibility exact menu bounds are not enabled.
public enum FallbackWidthPreset: Double, CaseIterable, Sendable {
    case compact = 240
    case medium = 320
    case wide = 440

    public var displayName: String {
        switch self {
        case .compact: return "Compact (240 pt)"
        case .medium: return "Medium (320 pt)"
        case .wide: return "Wide (440 pt)"
        }
    }
}

/// Lightweight layout specification for one overflow status icon rendered inside the veiled menu bar strip.
public struct InlineIconSlotSpec: Equatable, Sendable {
    public let id: String
    public let width: CGFloat

    public init(id: String, width: CGFloat) {
        self.id = id
        self.width = width
    }
}

/// Result of packing right-aligned mirrored overflow icons inside a veil strip.
public struct InlineIconLayoutResult: Equatable, Sendable {
    public struct PlacedSlot: Equatable, Sendable {
        public let id: String
        /// Frame in local veil view coordinates (origin at bottom-left of veil strip).
        public let localFrame: CGRect
    }

    public let placed: [PlacedSlot]
    public let overflowCount: Int
    /// Global AppKit X coordinate of the leftmost placed icon, or `nil` if no icons fit.
    public let globalOccupiedMinX: CGFloat?
}

/// Pure geometry helpers for computing the veil rectangle, inline overflow icon packing, and hover hit-testing.
/// All screen coordinates use AppKit coordinates (origin at bottom-left of primary screen, Y increases upward).
public enum VeilGeometry {
    /// Margin added outside detected Accessibility menu bounds so edge fades never reveal menu glyphs (e.g. "F" or "w").
    public static let edgeFadePadding: CGFloat = 8

    /// Width of the Apple menu region from screen minX to the start of the active app name hitbox.
    public static let appleMenuEndX: CGFloat = 43

    /// Horizontal padding inside macOS's bold active-app menu item title.
    public static let appNameItemPadding: CGFloat = 16

    /// Minimum left breathing room kept free inside the veil strip when packing inline icons,
    /// ensuring the user always has an easy hover target to reveal the app menus.
    public static let inlineIconsLeftReserve: CGFloat = 18

    /// Computes the start X (relative to `screenFrame.minX`) when Accessibility frames are unavailable,
    /// using the measured width of the frontmost app's name in the bold menu bar font.
    public static func estimatedStartX(for scope: CoverScope, measuredAppNameWidth: CGFloat?) -> CGFloat {
        switch scope {
        case .includeAppName:
            return 37
        case .appMenusOnly:
            if let nameWidth = measuredAppNameWidth, nameWidth > 0 {
                return appleMenuEndX + nameWidth + appNameItemPadding
            }
            return 130
        }
    }

    /// Computes the veil frame on a given screen in AppKit coordinates.
    public static func veilRect(
        screenFrame: CGRect,
        visibleFrame: CGRect,
        detectedItemFramesAX: [CGRect]?,
        scope: CoverScope,
        measuredAppNameWidth: CGFloat? = nil,
        fallbackWidth: CGFloat = 240,
        statusItemMinX: CGFloat? = nil,
        overflowIndicatorFrameAX: CGRect? = nil,
        coverOverflowIndicator: Bool = false,
        leftmostVisibleStatusItemMinX: CGFloat? = nil
    ) -> CGRect? {
        let menuBarHeight = max(0, screenFrame.maxY - visibleFrame.maxY)
        guard menuBarHeight >= 18 else {
            return nil
        }

        // Leave 1pt at the bottom so macOS's native menu bar bottom hairline stays intact.
        let veilHeight = max(1, menuBarHeight - 1)
        let veilY = screenFrame.maxY - veilHeight

        if let axFrames = detectedItemFramesAX, !axFrames.isEmpty {
            let startIndex = scope == .appMenusOnly ? 2 : 1
            guard axFrames.count > startIndex else {
                return nil
            }
            let targetFrames = axFrames[startIndex...]
            let minX = targetFrames.map(\.minX).min() ?? screenFrame.minX
            let maxX = targetFrames.map(\.maxX).max() ?? minX

            guard minX < screenFrame.maxX && maxX > screenFrame.minX else {
                return nil
            }

            let paddedMinX = max(screenFrame.minX + 2, minX - edgeFadePadding)
            var paddedMaxX = min(screenFrame.maxX - 8, maxX + edgeFadePadding)

            if let ov = overflowIndicatorFrameAX,
               ov.minX > paddedMinX && ov.maxX <= screenFrame.maxX {
                if coverOverflowIndicator {
                    // Extend flush across macOS's redundant "«" chevron so mirrored icons flow seamlessly
                    // into the native right-side status icons.
                    paddedMaxX = max(paddedMaxX, min(screenFrame.maxX - 8, ov.maxX + 2))
                } else {
                    // Stop cleanly before "«" while keeping at least the menu bounds covered.
                    paddedMaxX = min(paddedMaxX, max(maxX + 2, ov.minX - 2))
                }
            }

            // Never overlap the leftmost visibly drawn native right-side status icon.
            if let visibleMinX = leftmostVisibleStatusItemMinX,
               visibleMinX > paddedMinX + 20 && visibleMinX <= screenFrame.maxX {
                paddedMaxX = min(paddedMaxX, visibleMinX - 2)
            }

            let width = paddedMaxX - paddedMinX
            guard width > 4 else { return nil }

            return CGRect(x: paddedMinX, y: veilY, width: width, height: veilHeight)
        }

        // Zero-permission fallback when Accessibility is not granted.
        let hardMaxX: CGFloat
        if let statusX = statusItemMinX, statusX > screenFrame.minX + 200, statusX <= screenFrame.maxX {
            hardMaxX = min(screenFrame.maxX - 8, statusX - 4)
        } else {
            hardMaxX = screenFrame.maxX - 8
        }

        let startX = screenFrame.minX + estimatedStartX(for: scope, measuredAppNameWidth: measuredAppNameWidth)
        let maxEndX = min(hardMaxX, screenFrame.maxX - 240)
        let endX = min(startX + fallbackWidth, maxEndX)
        let width = endX - startX
        guard width > 20 else { return nil }

        return CGRect(x: startX, y: veilY, width: width, height: veilHeight)
    }

    /// Packs overflow status icons right-aligned inside `veilRect` so they seamlessly extend the native status bar.
    /// `items` are expected in right-to-left priority order (index 0 sits closest to the native right-side icons).
    public static func layoutInlineIcons(
        items: [InlineIconSlotSpec],
        in veilRect: CGRect,
        spacing: CGFloat = 2,
        rightInset: CGFloat = 4
    ) -> InlineIconLayoutResult {
        guard !items.isEmpty, veilRect.width > inlineIconsLeftReserve + 24 else {
            return InlineIconLayoutResult(placed: [], overflowCount: items.count, globalOccupiedMinX: nil)
        }

        let minLocalX = inlineIconsLeftReserve
        var cursorRight = veilRect.width - rightInset
        var placed: [InlineIconLayoutResult.PlacedSlot] = []
        let iconHeight = min(24, max(16, veilRect.height - 4))
        let iconY = (veilRect.height - iconHeight) / 2

        for spec in items {
            let w = min(max(spec.width, 22), 44)
            let left = cursorRight - w
            if left < minLocalX {
                break
            }
            let frame = CGRect(x: left, y: iconY, width: w, height: iconHeight)
            placed.append(.init(id: spec.id, localFrame: frame))
            cursorRight = left - spacing
        }

        let globalMinX = placed.last.map { veilRect.minX + $0.localFrame.minX }
        return InlineIconLayoutResult(
            placed: placed,
            overflowCount: max(0, items.count - placed.count),
            globalOccupiedMinX: globalMinX
        )
    }

    /// Returns true if `mouseLocation` (AppKit global coordinates) should reveal or keep revealed the veiled app menus.
    ///
    /// - When `isCurrentlyRevealed` is true, hovering anywhere over the full `File..Help` strip keeps the menus revealed.
    /// - When `isCurrentlyRevealed` is false and inline overflow icons occupy the right side of the veil (`inlineIconsMinX != nil`),
    ///   only hovering over the left reveal zone (`` + active app name + blank space left of the icons) reveals the menus,
    ///   so moving directly onto the inline icons lets the user inspect and click them without them vanishing.
    public static func isMouseInTriggerZone(
        mouseLocation: CGPoint,
        screenFrame: CGRect,
        veilRect: CGRect,
        triggerZone: HoverTriggerZone,
        isCurrentlyRevealed: Bool = false,
        inlineIconsMinX: CGFloat? = nil
    ) -> Bool {
        let menuBarBottomY = veilRect.minY - 2
        guard mouseLocation.y >= menuBarBottomY && mouseLocation.y <= screenFrame.maxY + 2 else {
            return false
        }

        if triggerZone == .entireMenuBar && inlineIconsMinX == nil {
            return mouseLocation.x >= screenFrame.minX && mouseLocation.x <= screenFrame.maxX
        }

        if !isCurrentlyRevealed, let iconsMinX = inlineIconsMinX {
            // Left reveal zone: Apple logo + active app name + empty space to the left of the inline icons.
            let revealMaxX = max(veilRect.minX + 8, iconsMinX - 4)
            return mouseLocation.x >= screenFrame.minX && mouseLocation.x <= revealMaxX
        }

        // Either already revealed (keep whole menu strip active while moving across File -> Help)
        // or no inline icons are occupying the veil.
        return mouseLocation.x >= screenFrame.minX && mouseLocation.x <= veilRect.maxX + 16
    }

    /// Pure classifier for macOS Mission Control / Exposé windows.
    ///
    /// Note: Stage Manager raises small off-screen `App Icon Window` and `Gesture Blocking Overlay`
    /// windows owned by `WindowManager` to layer 19 (e.g. `x = -288, w = 66..194`) even during normal use.
    /// Real Mission Control creates full-width top-aligned overlays (`Spaces Bar` at layer 14 or
    /// `ExposeShieldWindow` at layer 19 covering >= 90% of a display width at `y <= 4`).
    public static func isMissionControlWindow(
        ownerName: String,
        layer: Int,
        bounds: CGRect,
        displayBoundsList: [CGRect]
    ) -> Bool {
        guard ownerName == "WindowManager", layer >= 10 && layer <= 22 else {
            return false
        }
        return displayBoundsList.contains { display in
            abs(bounds.minX - display.minX) <= 4
                && abs(bounds.minY - display.minY) <= 4
                && bounds.width >= display.width * 0.9
                && bounds.height >= 60
        }
    }
}

/// Pure state machine governing whether the veil should be visible or revealed.
public struct HoverVeilStateMachine: Sendable {
    public private(set) var isPaused: Bool = false
    public private(set) var isRevealed: Bool = false
    public private(set) var isMenuTrackingActive: Bool = false
    public private(set) var leftTriggerAt: Date?

    public let hideDelay: TimeInterval

    public init(hideDelay: TimeInterval = 0.22) {
        self.hideDelay = hideDelay
    }

    /// Whether the veil overlay should currently be shown (opaque).
    public var shouldShowVeil: Bool {
        !isPaused && !isRevealed && !isMenuTrackingActive
    }

    public mutating func setPaused(_ paused: Bool) {
        isPaused = paused
        if paused {
            isRevealed = false
            isMenuTrackingActive = false
            leftTriggerAt = nil
        }
    }

    /// Called when the user clicks inside the menu bar trigger zone (likely opening a dropdown menu).
    public mutating func registerMenuBarClick() {
        guard !isPaused else { return }
        isRevealed = true
        isMenuTrackingActive = true
        leftTriggerAt = nil
    }

    /// Called when the user finishes interacting with a dropdown menu.
    public mutating func endMenuTracking(now: Date) {
        guard isMenuTrackingActive else { return }
        isMenuTrackingActive = false
        leftTriggerAt = now
    }

    /// Updates state based on whether the cursor is in the trigger zone and whether a native dropdown menu window is open.
    public mutating func update(mouseInTriggerZone: Bool, hasOpenPopupMenu: Bool = false, now: Date) {
        guard !isPaused else { return }

        if mouseInTriggerZone {
            isRevealed = true
            leftTriggerAt = nil
            return
        }

        if hasOpenPopupMenu {
            isRevealed = true
            isMenuTrackingActive = true
            leftTriggerAt = nil
            return
        }

        if isMenuTrackingActive {
            isMenuTrackingActive = false
            leftTriggerAt = now
            return
        }

        if isRevealed {
            if let leftAt = leftTriggerAt {
                if now.timeIntervalSince(leftAt) >= hideDelay {
                    isRevealed = false
                    leftTriggerAt = nil
                }
            } else {
                leftTriggerAt = now
            }
        }
    }
}
