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

/// Pure geometry helpers for computing the veil rectangle and hover hit-testing.
/// All coordinates use AppKit screen coordinates (origin at bottom-left of primary screen, Y increases upward).
public enum VeilGeometry {
    /// Horizontal padding added around detected Accessibility menu frames so glyphs and focus rings are fully covered.
    public static let horizontalPadding: CGFloat = 6

    /// Default fallback start X (relative to screen minX) when Accessibility bounds are unavailable.
    public static func fallbackStartX(for scope: CoverScope) -> CGFloat {
        switch scope {
        case .appMenusOnly:
            return 145
        case .includeAppName:
            return 38
        }
    }

    /// Computes the veil frame on a given screen in AppKit coordinates.
    ///
    /// - Parameters:
    ///   - screenFrame: Full screen frame (`NSScreen.frame`).
    ///   - visibleFrame: Screen visible frame (`NSScreen.visibleFrame`).
    ///   - detectedItemFramesAX: Menu item frames in Accessibility (top-left origin) coordinates, ordered left-to-right:
    ///     index 0 = Apple menu, index 1 = App name menu, index 2... = File, Edit, View, etc.
    ///   - primaryScreenHeight: Height of the primary display (`NSScreen.screens.first?.frame.height`), used to convert AX Y coordinates.
    ///   - scope: Whether to cover only app menus or also the app name.
    ///   - fallbackWidth: Width to cover when Accessibility frames are unavailable.
    ///   - rightSafeMargin: Minimum distance to keep clear from the right edge of the screen.
    public static func veilRect(
        screenFrame: CGRect,
        visibleFrame: CGRect,
        detectedItemFramesAX: [CGRect]?,
        primaryScreenHeight: CGFloat,
        scope: CoverScope,
        fallbackWidth: CGFloat = 460,
        rightSafeMargin: CGFloat = 340
    ) -> CGRect? {
        let menuBarHeight = max(0, screenFrame.maxY - visibleFrame.maxY)
        guard menuBarHeight >= 18 else {
            // Menu bar is auto-hidden or in full-screen where no menu bar is currently occupying space.
            return nil
        }

        // Leave 1pt at the bottom so macOS's native menu bar bottom hairline stays intact.
        let veilHeight = max(1, menuBarHeight - 1)
        let veilY = screenFrame.maxY - veilHeight

        if let axFrames = detectedItemFramesAX, !axFrames.isEmpty {
            let startIndex = scope == .appMenusOnly ? 2 : 1
            guard axFrames.count > startIndex else {
                // Active app has no menus in the target scope (e.g. only Apple + App Name).
                return nil
            }
            let targetFrames = axFrames[startIndex...]
            let minX = targetFrames.map(\.minX).min() ?? screenFrame.minX
            let maxX = targetFrames.map(\.maxX).max() ?? minX

            // Convert AX X (already same horizontal axis as global AppKit coordinates) and clamp inside screen.
            let paddedMinX = max(screenFrame.minX + 2, minX - horizontalPadding)
            let maxAllowedX = screenFrame.maxX - 8
            let paddedMaxX = min(maxAllowedX, maxX + horizontalPadding)
            let width = paddedMaxX - paddedMinX
            guard width > 4 else { return nil }

            // Ensure the detected items actually belong to this screen horizontally.
            guard paddedMinX < screenFrame.maxX && paddedMaxX > screenFrame.minX else {
                return nil
            }

            _ = primaryScreenHeight
            return CGRect(x: paddedMinX, y: veilY, width: width, height: veilHeight)
        }

        // Fallback when Accessibility permission is not granted.
        let startX = screenFrame.minX + fallbackStartX(for: scope)
        let maxEndX = max(startX, screenFrame.maxX - rightSafeMargin)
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
            // so hovering near the app name or moving into File/Edit immediately reveals the strip.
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

    /// Called when the user clicks outside the menu bar or presses Escape, ending dropdown menu tracking.
    public mutating func endMenuTracking(now: Date) {
        guard isMenuTrackingActive else { return }
        isMenuTrackingActive = false
        leftTriggerAt = now
    }

    /// Updates state based on whether the cursor is currently inside the trigger zone.
    public mutating func update(mouseInTriggerZone: Bool, now: Date) {
        guard !isPaused else { return }

        if mouseInTriggerZone {
            isRevealed = true
            leftTriggerAt = nil
            return
        }

        if isMenuTrackingActive {
            // Keep menus visible while user navigates an open dropdown below the menu bar.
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
