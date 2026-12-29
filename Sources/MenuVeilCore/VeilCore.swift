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
    /// Only hovering over the left-side menu strip reveals the menus.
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
    case compact = 220
    case medium = 300
    case wide = 420

    public var displayName: String {
        switch self {
        case .compact: return "Compact (220 pt)"
        case .medium: return "Medium (300 pt)"
        case .wide: return "Wide (420 pt)"
        }
    }
}

/// Pure geometry helpers for computing the veil rectangle and hover hit-testing.
/// All coordinates use AppKit screen coordinates (origin at bottom-left of primary screen, Y increases upward).
public enum VeilGeometry {
    /// Soft horizontal fade margin added outside the covered menu items so glyphs stay 100% opaque-covered
    /// while left/right edges blend smoothly into the menu bar.
    public static let edgeFadePadding: CGFloat = 4

    /// Width of the Apple menu region from screen minX to the start of the active app name hitbox.
    public static let appleMenuEndX: CGFloat = 43

    /// Horizontal padding inside macOS's bold active-app menu item title (left + right padding minus slight overlap).
    public static let appNameItemPadding: CGFloat = 16

    /// Computes the start X (relative to `screenFrame.minX`) when Accessibility frames are unavailable,
    /// using the measured width of the frontmost app's name in the bold menu bar font.
    public static func estimatedStartX(for scope: CoverScope, measuredAppNameWidth: CGFloat?) -> CGFloat {
        switch scope {
        case .includeAppName:
            // Starts cleanly in the gap between the Apple logo (~33pt) and the app name text (~53pt).
            return 37
        case .appMenusOnly:
            if let nameWidth = measuredAppNameWidth, nameWidth > 0 {
                // Lands squarely in the gap between the active app title and the "File" glyph.
                return appleMenuEndX + nameWidth + appNameItemPadding
            }
            return 130
        }
    }

    /// Computes the veil frame on a given screen in AppKit coordinates.
    ///
    /// - Parameters:
    ///   - screenFrame: Full screen frame (`NSScreen.frame`).
    ///   - visibleFrame: Screen visible frame (`NSScreen.visibleFrame`).
    ///   - detectedItemFramesAX: Menu item frames in Accessibility (top-left origin) coordinates, ordered left-to-right:
    ///     index 0 = Apple menu, index 1 = App name menu, index 2... = File, Edit, View, etc.
    ///   - scope: Whether to cover only app menus or also the app name.
    ///   - measuredAppNameWidth: Measured width of the active app's name in bold menu bar font (used when AX is unavailable).
    ///   - fallbackWidth: Width to cover when Accessibility frames are unavailable.
    ///   - statusItemMinX: Optional AppKit global X coordinate of MenuVeil's own status item so the veil never covers it.
    public static func veilRect(
        screenFrame: CGRect,
        visibleFrame: CGRect,
        detectedItemFramesAX: [CGRect]?,
        scope: CoverScope,
        measuredAppNameWidth: CGFloat? = nil,
        fallbackWidth: CGFloat = 220,
        statusItemMinX: CGFloat? = nil
    ) -> CGRect? {
        let menuBarHeight = max(0, screenFrame.maxY - visibleFrame.maxY)
        guard menuBarHeight >= 18 else {
            // Menu bar is auto-hidden or in full-screen where no menu bar is occupying space.
            return nil
        }

        // Leave 1pt at the bottom so macOS's native menu bar bottom hairline stays intact.
        let veilHeight = max(1, menuBarHeight - 1)
        let veilY = screenFrame.maxY - veilHeight

        let hardMaxX: CGFloat
        if let statusX = statusItemMinX, statusX > screenFrame.minX, statusX <= screenFrame.maxX {
            hardMaxX = min(screenFrame.maxX - 8, statusX - 4)
        } else {
            hardMaxX = screenFrame.maxX - 8
        }

        if let axFrames = detectedItemFramesAX, !axFrames.isEmpty {
            let startIndex = scope == .appMenusOnly ? 2 : 1
            guard axFrames.count > startIndex else {
                // Active app has no menus in the target scope.
                return nil
            }
            let targetFrames = axFrames[startIndex...]
            let minX = targetFrames.map(\.minX).min() ?? screenFrame.minX
            let maxX = targetFrames.map(\.maxX).max() ?? minX

            // Ensure the detected items belong to this screen horizontally.
            guard minX < screenFrame.maxX && maxX > screenFrame.minX else {
                return nil
            }

            let paddedMinX = max(screenFrame.minX + 2, minX - edgeFadePadding)
            let paddedMaxX = min(screenFrame.maxX - 8, maxX + edgeFadePadding)
            let width = paddedMaxX - paddedMinX
            guard width > 4 else { return nil }

            return CGRect(x: paddedMinX, y: veilY, width: width, height: veilHeight)
        }

        // Zero-permission fallback: accurately measure after the active app name and stay compact
        // so right-side status icons remain untouched.
        let startX = screenFrame.minX + estimatedStartX(for: scope, measuredAppNameWidth: measuredAppNameWidth)
        let maxEndX = min(hardMaxX, screenFrame.maxX - 240)
        let endX = min(startX + fallbackWidth, maxEndX)
        let width = endX - startX
        guard width > 20 else { return nil }

        return CGRect(x: startX, y: veilY, width: width, height: veilHeight)
    }

    /// Returns true if `mouseLocation` (AppKit global coordinates) is inside the reveal trigger zone.
    public static func isMouseInTriggerZone(
        mouseLocation: CGPoint,
        screenFrame: CGRect,
        veilRect: CGRect,
        triggerZone: HoverTriggerZone
    ) -> Bool {
        let menuBarBottomY = veilRect.minY - 2
        guard mouseLocation.y >= menuBarBottomY && mouseLocation.y <= screenFrame.maxY + 2 else {
            return false
        }
        switch triggerZone {
        case .entireMenuBar:
            return mouseLocation.x >= screenFrame.minX && mouseLocation.x <= screenFrame.maxX
        case .leftMenuStrip:
            // Trigger from the left edge of the screen through slightly past the right edge of the veil
            // so hovering over the app name or moving into File/Edit immediately reveals the strip.
            return mouseLocation.x >= screenFrame.minX && mouseLocation.x <= veilRect.maxX + 16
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

    /// Called when the user finishes interacting with a dropdown menu (click outside, mouse-up outside, or Escape).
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
            // Popup menu closed (or wasn't opened) while cursor is outside trigger zone; start hide countdown.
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
