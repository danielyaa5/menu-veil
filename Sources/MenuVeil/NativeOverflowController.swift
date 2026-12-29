import AppKit
import ApplicationServices
import CoreGraphics

/// Snapshot of macOS 27's native `MenuBarAgent` status bar on a display.
struct NativeOverflowBarState {
    let indicatorElement: AXUIElement?
    let indicatorFrameAX: CGRect?
    let isExpanded: Bool
    /// Minimum X coordinate (global CG/AX coords) of all status icons currently drawn on this display
    /// (including both regular right-side icons and natively expanded overflow icons).
    let leftmostDrawnItemMinX: CGFloat?
}

/// Controls macOS 27's built-in `menu-bar-overflow-indicator` (`«` / `»`) so real native `NSStatusItem`s
/// expand into the veiled menu bar space with native spacing, native dropdown positioning, and native ⌘-drag.
final class NativeOverflowController {
    private static let collapsedID = "menu-bar-overflow-indicator"
    private static let expandedID = "menu-bar-overflow-indicator-expanded"
    private static let ignoredBundleIDs: Set<String> = [
        "com.apple.accessibility.AXVisualSupportAgent"
    ]

    private var lastToggleTime: Date = .distantPast
    private let toggleCooldown: TimeInterval = 0.32

    /// Reads the active Space's `MenuBarAgent` status bar state for `displayID`.
    /// Returns `nil` when Accessibility is not granted or `MenuBarAgent` is unavailable (pre-macOS 27).
    func readState(for displayID: CGDirectDisplayID) -> NativeOverflowBarState? {
        guard AXIsProcessTrusted() else { return nil }
        let displayBounds = CGDisplayBounds(displayID)

        guard let mbaApp = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == "com.apple.MenuBarAgent"
        }) else {
            return nil
        }

        let mbaEl = AXUIElementCreateApplication(mbaApp.processIdentifier)

        // Read the live overflow button from MenuBarAgent's AXExtrasMenuBar (always reflects the active Space).
        let liveIndicator = readLiveIndicator(mbaElement: mbaEl, displayBounds: displayBounds)

        // Find the matching active-Space AXWindow in MenuBarAgent to measure the exact leftmost drawn icon X.
        var winsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(mbaEl, kAXWindowsAttribute as CFString, &winsRef) == .success,
              let wins = winsRef as? [AXUIElement], !wins.isEmpty else {
            return NativeOverflowBarState(
                indicatorElement: liveIndicator?.element,
                indicatorFrameAX: liveIndicator?.frame,
                isExpanded: liveIndicator?.isExpanded ?? false,
                leftmostDrawnItemMinX: liveIndicator?.frame.minX
            )
        }

        struct ParsedChild {
            let frame: CGRect
            let identifier: String?
            let ownerPID: pid_t
        }

        var bestChildren: [ParsedChild] = []
        var bestScore = -1

        for win in wins {
            guard let wFrame = axFrame(of: win),
                  wFrame.height > 15 && wFrame.height <= 48,
                  abs(wFrame.minX - displayBounds.minX) <= 2,
                  abs(wFrame.width - displayBounds.width) <= 4 else {
                continue
            }

            var kidsRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(win, kAXChildrenAttribute as CFString, &kidsRef) == .success,
                  let kids = kidsRef as? [AXUIElement], !kids.isEmpty else {
                continue
            }

            var parsed: [ParsedChild] = []
            var winOvFrame: CGRect?
            var winOvExpanded = false

            for k in kids {
                guard let frame = axFrame(of: k), frame.width > 0 else { continue }
                let id = axString(k, attr: "AXIdentifier")
                if id == Self.collapsedID {
                    winOvFrame = frame
                    winOvExpanded = false
                } else if id == Self.expandedID {
                    winOvFrame = frame
                    winOvExpanded = true
                }

                var pid: pid_t = mbaApp.processIdentifier
                var subRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(k, kAXChildrenAttribute as CFString, &subRef) == .success,
                   let first = (subRef as? [AXUIElement])?.first {
                    AXUIElementGetPid(first, &pid)
                } else {
                    AXUIElementGetPid(k, &pid)
                }
                parsed.append(ParsedChild(frame: frame, identifier: id, ownerPID: pid))
            }

            var score = parsed.count
            if let live = liveIndicator, let winOv = winOvFrame {
                if abs(live.frame.minX - winOv.minX) <= 3 {
                    score += 10_000
                }
                if live.isExpanded == winOvExpanded {
                    score += 5_000
                }
            } else if liveIndicator == nil && winOvFrame == nil {
                score += 5_000
            }

            if score > bestScore {
                bestScore = score
                bestChildren = parsed
            }
        }

        let isExpanded = liveIndicator?.isExpanded ?? false
        let indicatorFrame = liveIndicator?.frame

        // Compute the leftmost X of icons that are actually visibly drawn on the bar right now.
        // - When collapsed (`«`): items stacked behind `«` (`minX < indicator.minX`) are NOT drawn;
        //   the leftmost drawn element is `«` itself (or the leftmost visible item if no `«`).
        // - When expanded (`»`): macOS draws the expanded overflow items to the LEFT of `»`,
        //   so the leftmost drawn item is the minimum `minX` across all drawn children!
        var drawnMinXs: [CGFloat] = []
        if let indFrame = indicatorFrame {
            drawnMinXs.append(indFrame.minX)
        }
        for child in bestChildren {
            if child.identifier == Self.collapsedID || child.identifier == Self.expandedID {
                continue
            }
            if let bid = NSRunningApplication(processIdentifier: child.ownerPID)?.bundleIdentifier,
               Self.ignoredBundleIDs.contains(bid) {
                continue
            }
            // Filter out off-display coordinates
            guard child.frame.minX >= displayBounds.minX + 10 && child.frame.maxX <= displayBounds.maxX + 2 else {
                continue
            }
            if let indFrame = indicatorFrame, !isExpanded {
                // Collapsed: ignore hidden items parked to the left of `«`
                guard child.frame.minX >= indFrame.minX - 1 else { continue }
            }
            drawnMinXs.append(child.frame.minX)
        }

        return NativeOverflowBarState(
            indicatorElement: liveIndicator?.element,
            indicatorFrameAX: indicatorFrame,
            isExpanded: isExpanded,
            leftmostDrawnItemMinX: drawnMinXs.min()
        )
    }

    /// Toggles macOS 27's native overflow chevron (`«` / `»`) if needed to match `desiredExpanded`.
    /// Returns `true` if a toggle action was issued.
    @discardableResult
    func setExpanded(_ desiredExpanded: Bool, currentState: NativeOverflowBarState) -> Bool {
        guard let element = currentState.indicatorElement else { return false }
        guard currentState.isExpanded != desiredExpanded else { return false }
        let now = Date()
        guard now.timeIntervalSince(lastToggleTime) >= toggleCooldown else { return false }
        lastToggleTime = now

        AXUIElementSetMessagingTimeout(element, 0.3)
        let status = AXUIElementPerformAction(element, kAXPressAction as CFString)
        return status == .success
    }

    private func readLiveIndicator(
        mbaElement: AXUIElement,
        displayBounds: CGRect
    ) -> (element: AXUIElement, frame: CGRect, isExpanded: Bool)? {
        var barRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(mbaElement, kAXExtrasMenuBarAttribute as CFString, &barRef) == .success,
              let bar = barRef else { return nil }
        var kidsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &kidsRef) == .success,
              let kids = kidsRef as? [AXUIElement] else { return nil }

        for kid in kids {
            let id = axString(kid, attr: "AXIdentifier")
            guard id == Self.collapsedID || id == Self.expandedID else { continue }
            guard let frame = axFrame(of: kid),
                  frame.midX >= displayBounds.minX && frame.midX <= displayBounds.maxX else { continue }
            return (kid, frame, id == Self.expandedID)
        }
        return nil
    }

    private func axFrame(of element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef, let sizeVal = sizeRef else {
            return nil
        }
        var pt = CGPoint.zero
        var sz = CGSize.zero
        guard AXValueGetValue(posVal as! AXValue, .cgPoint, &pt),
              AXValueGetValue(sizeVal as! AXValue, .cgSize, &sz) else {
            return nil
        }
        return CGRect(origin: pt, size: sz)
    }

    private func axString(_ element: AXUIElement, attr: String) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &ref) == .success else { return nil }
        return ref as? String
    }
}
