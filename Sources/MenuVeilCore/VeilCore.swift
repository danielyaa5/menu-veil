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
    /// Hovering over the Apple logo, active app name, or veiled left strip reveals the app menus
    /// without interfering with right-side or expanded status icons.
    case leftMenuStrip
    /// Hovering anywhere along the top menu bar reveals the app menus.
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

/// Computed veil frame plus the full underlying application menu span (used to keep menus revealed
/// while the cursor travels rightward across File -> Edit -> View -> Window -> Help).
public struct VeilLayoutResult: Equatable, Sendable {
    /// The click-through overlay rect covering exposed app menus strictly to the left of real status icons.
    public let veilRect: CGRect
    /// Global AppKit maxX of the full underlying app menus (`Help.maxX`), used while revealed.
    public let fullAppMenusMaxX: CGFloat

    public init(veilRect: CGRect, fullAppMenusMaxX: CGFloat) {
        self.veilRect = veilRect
        self.fullAppMenusMaxX = fullAppMenusMaxX
    }
}

/// Pure geometry helpers for computing the veil rectangle, hover hit-testing, and Mission Control detection.
/// All screen coordinates use AppKit coordinates (origin at bottom-left of primary screen, Y increases upward).
public enum VeilGeometry {
    /// Margin added outside detected Accessibility menu bounds so edge fades never reveal menu glyphs (e.g. "F" or "w").
    public static let edgeFadePadding: CGFloat = 8

    /// Width of the Apple menu region from screen minX to the start of the active app name hitbox.
    public static let appleMenuEndX: CGFloat = 43

    /// Horizontal padding inside macOS's bold active-app menu item title.
    public static let appNameItemPadding: CGFloat = 16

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

    /// Computes the veil frame on a given screen in AppKit coordinates, strictly stopping before
    /// `leftmostDrawnStatusItemMinX` so real native status icons (including macOS 27's natively expanded
    /// overflow icons) remain 100% uncovered, clickable, properly spaced, and ⌘-draggable.
    public static func veilLayout(
        screenFrame: CGRect,
        visibleFrame: CGRect,
        detectedItemFramesAX: [CGRect]?,
        scope: CoverScope,
        measuredAppNameWidth: CGFloat? = nil,
        fallbackWidth: CGFloat = 240,
        statusItemMinX: CGFloat? = nil,
        leftmostDrawnStatusItemMinX: CGFloat? = nil
    ) -> VeilLayoutResult? {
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
            let fullMaxX = min(screenFrame.maxX - 8, maxX + edgeFadePadding)
            var veilMaxX = fullMaxX

            // Stop inside the leftmost drawn real status icon's blank left padding (+4pt; panel is click-through)
            // so macOS's faded trailing app-menu glyph never peeks out in the gap before the icon.
            if let drawnMinX = leftmostDrawnStatusItemMinX,
               drawnMinX > screenFrame.minX && drawnMinX <= screenFrame.maxX {
                veilMaxX = min(veilMaxX, drawnMinX + 4)
            }

            let width = veilMaxX - paddedMinX
            guard width > 4 else { return nil }

            return VeilLayoutResult(
                veilRect: CGRect(x: paddedMinX, y: veilY, width: width, height: veilHeight),
                fullAppMenusMaxX: fullMaxX
            )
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

        return VeilLayoutResult(
            veilRect: CGRect(x: startX, y: veilY, width: width, height: veilHeight),
            fullAppMenusMaxX: endX
        )
    }

    /// Returns true if `mouseLocation` (AppKit global coordinates) should reveal or keep revealed the veiled app menus.
    ///
    /// - While veiled (`isCurrentlyRevealed == false`): only hovering in the left reveal zone
    ///   (`screenFrame.minX .. veilRect.maxX`, strictly to the left of all real status icons) triggers reveal,
    ///   so hovering, clicking, or ⌘-dragging real status icons never collapses them.
    /// - While revealed (`isCurrentlyRevealed == true`): hovering anywhere across the full `File..Help` span
    ///   (`screenFrame.minX .. fullAppMenusMaxX + 16`) keeps the app menus open.
    public static func isMouseInTriggerZone(
        mouseLocation: CGPoint,
        screenFrame: CGRect,
        layout: VeilLayoutResult,
        triggerZone: HoverTriggerZone,
        isCurrentlyRevealed: Bool = false
    ) -> Bool {
        let menuBarBottomY = layout.veilRect.minY - 2
        guard mouseLocation.y >= menuBarBottomY && mouseLocation.y <= screenFrame.maxY + 2 else {
            return false
        }

        if triggerZone == .entireMenuBar {
            return mouseLocation.x >= screenFrame.minX && mouseLocation.x <= screenFrame.maxX
        }

        if isCurrentlyRevealed {
            return mouseLocation.x >= screenFrame.minX && mouseLocation.x <= layout.fullAppMenusMaxX + 16
        }

        // Strictly to the left of the leftmost drawn status icon (`veilRect.maxX`).
        return mouseLocation.x >= screenFrame.minX && mouseLocation.x <= layout.veilRect.maxX
    }

    /// Computes a tight click-through cover rect directly over macOS 27's expanded `»` chevron
    /// (`menu-bar-overflow-indicator-expanded`) so the chevron disappears without touching adjacent icons.
    public static func chevronCoverRect(
        screenFrame: CGRect,
        visibleFrame: CGRect,
        indicatorFrameAX: CGRect?
    ) -> CGRect? {
        guard let ind = indicatorFrameAX, ind.width > 0 else { return nil }
        let menuBarHeight = max(0, screenFrame.maxY - visibleFrame.maxY)
        guard menuBarHeight >= 18 else { return nil }
        guard ind.midX >= screenFrame.minX && ind.midX <= screenFrame.maxX else { return nil }

        let veilHeight = max(1, menuBarHeight - 1)
        let veilY = screenFrame.maxY - veilHeight
        let pad: CGFloat = 3
        let minX = max(screenFrame.minX + 2, ind.minX - pad)
        let maxX = min(screenFrame.maxX - 2, ind.maxX + pad)
        guard maxX > minX else { return nil }

        return CGRect(x: minX, y: veilY, width: maxX - minX, height: veilHeight)
    }

    /// Pure classifier for macOS Mission Control / Exposé windows.
    ///
    /// Stage Manager raises small off-screen `App Icon Window` and `Gesture Blocking Overlay`
    /// windows owned by `WindowManager` to layer 19 (e.g. `x = -288, w = 66..194`) during normal use.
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

    /// Called when the user clicks inside the left menu reveal zone (opening an app menu dropdown).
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
