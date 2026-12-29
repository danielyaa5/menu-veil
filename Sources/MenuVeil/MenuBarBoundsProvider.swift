import AppKit
import ApplicationServices

/// Reads exact bounding boxes of the frontmost application's menu bar items via Accessibility when granted.
final class MenuBarBoundsProvider {
    static var isAccessibilityGranted: Bool {
        AXIsProcessTrusted()
    }

    static func promptForAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// Returns the AX-coordinate frames (origin top-left) of the frontmost app's top-level menu bar items,
    /// sorted left-to-right (index 0 = Apple menu, index 1 = App name, index 2... = File, Edit, View, ...).
    /// Returns `nil` when Accessibility permission is not granted or the menu bar cannot be queried.
    func frontmostAppMenuItemFramesAX() -> [CGRect]? {
        guard Self.isAccessibilityGranted else { return nil }
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }

        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        var menuBarRef: CFTypeRef?
        let barStatus = AXUIElementCopyAttributeValue(appElement, kAXMenuBarAttribute as CFString, &menuBarRef)
        guard barStatus == .success, let menuBar = menuBarRef else { return nil }

        var childrenRef: CFTypeRef?
        let childrenStatus = AXUIElementCopyAttributeValue(
            menuBar as! AXUIElement,
            kAXChildrenAttribute as CFString,
            &childrenRef
        )
        guard childrenStatus == .success, let children = childrenRef as? [AXUIElement] else {
            return nil
        }

        var frames: [CGRect] = []
        frames.reserveCapacity(children.count)

        for item in children {
            if let rect = axFrame(of: item), rect.width > 0, rect.height > 0 {
                frames.append(rect)
            }
        }

        frames.sort { $0.minX < $1.minX }
        return frames.isEmpty ? nil : frames
    }

    private func axFrame(of element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef,
              let sizeVal = sizeRef else {
            return nil
        }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posVal as! AXValue, .cgPoint, &point),
              AXValueGetValue(sizeVal as! AXValue, .cgSize, &size) else {
            return nil
        }
        return CGRect(origin: point, size: size)
    }
}
