import AppKit
import ApplicationServices
import CoreGraphics
import ScreenCaptureKit

/// Represents one overflowed (hidden behind macOS's `«` chevron or parked off-bar) status bar item.
struct OverflowStatusItem {
    let id: String
    let ownerPID: pid_t
    let bundleID: String
    let appName: String
    let width: CGFloat
    let axElement: AXUIElement?
    let fallbackAppIcon: NSImage?
    let isSelf: Bool
}

/// Snapshot of macOS 27's menu bar status items for a display: overflow chevron location, visible items, and overflowed items.
struct MenuBarOverflowSnapshot {
    let overflowIndicatorFrameAX: CGRect?
    let visibleItems: [(cacheKey: String, frameAX: CGRect)]
    let overflowItems: [OverflowStatusItem]
}

/// Discovers overflowed right-side status icons via Accessibility (`MenuBarAgent` + running apps' `AXExtrasMenuBar`),
/// caches crisp Retina icon slices from visible on-bar items when Screen Recording is granted,
/// and forwards clicks directly via `AXPress`.
final class OverflowStatusItemProvider {
    private static let overflowIndicatorID = "menu-bar-overflow-indicator"
    private static let ignoredBundleIDs: Set<String> = [
        "com.apple.accessibility.AXVisualSupportAgent",
        "com.apple.MenuBarAgent"
    ]

    /// In-memory cache of crisp Retina (`2x`) menu bar icon images captured whenever an item was visible on-bar.
    private var iconImageCache: [String: NSImage] = [:]
    private var isCapturingStrip = false
    private var lastCaptureTime: Date = .distantPast

    func cachedImage(for id: String) -> NSImage? {
        iconImageCache[id]
    }

    /// Reads the active display's menu bar status layout via Accessibility.
    /// Returns `nil` when Accessibility is not granted.
    func snapshot(for displayID: CGDirectDisplayID) -> MenuBarOverflowSnapshot? {
        guard AXIsProcessTrusted() else { return nil }
        let displayBounds = CGDisplayBounds(displayID)

        guard let mbaApp = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == "com.apple.MenuBarAgent"
        }) else {
            return nil
        }

        let mbaEl = AXUIElementCreateApplication(mbaApp.processIdentifier)

        // Read MenuBarAgent's live AXExtrasMenuBar overflow indicator X so we pick the active Space's AXWindow
        // rather than a stale inactive Space's window.
        let liveOverflowRect = readLiveOverflowIndicatorRect(mbaElement: mbaEl, displayBounds: displayBounds)

        var winsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(mbaEl, kAXWindowsAttribute as CFString, &winsRef) == .success,
              let wins = winsRef as? [AXUIElement], !wins.isEmpty else {
            return nil
        }

        struct RawAgentChild {
            let wrapper: AXUIElement
            let inner: AXUIElement?
            let ownerPID: pid_t
            let frame: CGRect
            let identifier: String?
        }

        var bestWindowChildren: [RawAgentChild] = []
        var bestWindowOverflowRect: CGRect?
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

            var parsed: [RawAgentChild] = []
            var winOvRect: CGRect?
            for k in kids {
                guard let frame = axFrame(of: k), frame.width > 0 else { continue }
                let id = axString(k, attr: "AXIdentifier")
                if id == Self.overflowIndicatorID || id == "\(Self.overflowIndicatorID)-expanded" {
                    winOvRect = frame
                }
                var innerEl: AXUIElement?
                var ownerPID: pid_t = mbaApp.processIdentifier
                var subRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(k, kAXChildrenAttribute as CFString, &subRef) == .success,
                   let first = (subRef as? [AXUIElement])?.first {
                    innerEl = first
                    AXUIElementGetPid(first, &ownerPID)
                } else {
                    AXUIElementGetPid(k, &ownerPID)
                }
                parsed.append(RawAgentChild(wrapper: k, inner: innerEl, ownerPID: ownerPID, frame: frame, identifier: id))
            }

            var score = parsed.count
            if let liveOv = liveOverflowRect, let winOv = winOvRect, abs(liveOv.minX - winOv.minX) <= 3 {
                score += 10_000
            }
            if score > bestScore {
                bestScore = score
                bestWindowChildren = parsed
                bestWindowOverflowRect = winOvRect
            }
        }

        let effectiveOverflowRect = liveOverflowRect ?? bestWindowOverflowRect

        // Classify items from MenuBarAgent's active bar window into visible vs stacked-behind-chevron.
        var visibleItems: [(cacheKey: String, frameAX: CGRect)] = []
        var overflowItems: [OverflowStatusItem] = []
        var seenPIDOrdinals: [pid_t: Int] = [:]
        var seenPIDsInOverflowOrVisible = Set<pid_t>()

        // Sort right-to-left so ordinal keys stay stable and overflow items nearest the visible bar have highest priority.
        let sorted = bestWindowChildren.sorted { $0.frame.minX > $1.frame.minX }
        let selfBundleID = Bundle.main.bundleIdentifier ?? "com.danielyaa5.menuveil"

        for child in sorted {
            if child.identifier == Self.overflowIndicatorID || child.identifier == "\(Self.overflowIndicatorID)-expanded" {
                continue
            }
            guard let app = NSRunningApplication(processIdentifier: child.ownerPID) else { continue }
            let bid = app.bundleIdentifier ?? "pid.\(child.ownerPID)"
            if Self.ignoredBundleIDs.contains(bid) { continue }

            let ord = seenPIDOrdinals[child.ownerPID, default: 0]
            seenPIDOrdinals[child.ownerPID] = ord + 1
            let key = "\(bid)#\(ord)"
            seenPIDsInOverflowOrVisible.insert(child.ownerPID)

            let isBehindChevron: Bool
            if let ov = effectiveOverflowRect {
                isBehindChevron = child.frame.minX < ov.maxX - 2
            } else {
                isBehindChevron = false
            }

            if isBehindChevron {
                overflowItems.append(OverflowStatusItem(
                    id: key,
                    ownerPID: child.ownerPID,
                    bundleID: bid,
                    appName: app.localizedName ?? bid,
                    width: min(max(child.frame.width, 24), 40),
                    axElement: child.inner ?? child.wrapper,
                    fallbackAppIcon: app.icon,
                    isSelf: bid == selfBundleID
                ))
            } else {
                visibleItems.append((cacheKey: key, frameAX: child.frame))
            }
        }

        // Also include apps whose status item is parked completely off-bar (e.g. x < 0 or y > 60 in AXExtrasMenuBar).
        for app in NSWorkspace.shared.runningApplications {
            let bid = app.bundleIdentifier ?? "pid.\(app.processIdentifier)"
            if Self.ignoredBundleIDs.contains(bid) { continue }
            if seenPIDsInOverflowOrVisible.contains(app.processIdentifier) { continue }
            guard app.activationPolicy != .prohibited else { continue }

            let appEl = AXUIElementCreateApplication(app.processIdentifier)
            var barRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(appEl, kAXExtrasMenuBarAttribute as CFString, &barRef) == .success,
                  let bar = barRef else { continue }
            var kidsRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &kidsRef) == .success,
                  let kids = kidsRef as? [AXUIElement], !kids.isEmpty else { continue }

            for (idx, kid) in kids.enumerated() {
                guard let frame = axFrame(of: kid), frame.width > 0 else { continue }
                let isOffBar = frame.minY > displayBounds.minY + 60 || frame.minX < displayBounds.minX
                guard isOffBar else { continue }

                let key = "\(bid)#\(idx)"
                overflowItems.append(OverflowStatusItem(
                    id: key,
                    ownerPID: app.processIdentifier,
                    bundleID: bid,
                    appName: app.localizedName ?? bid,
                    width: min(max(frame.width, 24), 38),
                    axElement: kid,
                    fallbackAppIcon: app.icon,
                    isSelf: bid == selfBundleID
                ))
            }
        }

        return MenuBarOverflowSnapshot(
            overflowIndicatorFrameAX: effectiveOverflowRect,
            visibleItems: visibleItems,
            overflowItems: overflowItems
        )
    }

    /// Captures crisp Retina crops of currently visible on-bar status items when Screen Recording is granted,
    /// populating `iconImageCache` so those exact glyphs appear seamlessly when they overflow behind `«`.
    func refreshVisibleIconCacheIfPermitted(
        for screen: NSScreen,
        displayID: CGDirectDisplayID,
        visibleItems: [(cacheKey: String, frameAX: CGRect)],
        onUpdated: @escaping () -> Void
    ) {
        guard CGPreflightScreenCaptureAccess(), !visibleItems.isEmpty, !isCapturingStrip else { return }
        // Throttle strip capture to at most once every 3 seconds.
        guard Date().timeIntervalSince(lastCaptureTime) >= 3.0 else { return }
        isCapturingStrip = true
        lastCaptureTime = Date()

        let displayBounds = CGDisplayBounds(displayID)
        let scale = screen.backingScaleFactor
        let minX = max(0, (visibleItems.map(\.frameAX.minX).min() ?? 0) - displayBounds.minX)
        let maxX = min(displayBounds.width, (visibleItems.map(\.frameAX.maxX).max() ?? 0) - displayBounds.minX)
        let stripWidth = maxX - minX
        guard stripWidth > 10 else {
            isCapturingStrip = false
            return
        }

        let stripRect = CGRect(x: minX, y: 0, width: stripWidth, height: 30)

        Task {
            defer {
                Task { @MainActor in self.isCapturingStrip = false }
            }
            do {
                let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let scDisplay = shareable.displays.first(where: { $0.displayID == displayID }) else { return }
                let filter = SCContentFilter(display: scDisplay, excludingWindows: [])
                let config = SCStreamConfiguration()
                config.sourceRect = stripRect
                config.width = max(1, Int(round(stripWidth * scale)))
                config.height = max(1, Int(round(30 * scale)))
                config.showsCursor = false

                let stripImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                var updated: [(String, NSImage)] = []
                for item in visibleItems {
                    let relX = (item.frameAX.minX - displayBounds.minX) - minX
                    let cropRect = CGRect(
                        x: round(relX * scale),
                        y: round(2 * scale),
                        width: round(item.frameAX.width * scale),
                        height: round(26 * scale)
                    ).intersection(CGRect(x: 0, y: 0, width: stripImage.width, height: stripImage.height))
                    guard cropRect.width >= 4, cropRect.height >= 4,
                          let cropped = stripImage.cropping(to: cropRect) else { continue }
                    let nsImg = NSImage(cgImage: cropped, size: NSSize(width: cropRect.width / scale, height: cropRect.height / scale))
                    updated.append((item.cacheKey, nsImg))
                }

                let capturedEntries = updated
                await MainActor.run {
                    for (k, img) in capturedEntries {
                        self.iconImageCache[k] = img
                    }
                    onUpdated()
                }
            } catch {
                // Keep existing cache or fallback app icons silently.
            }
        }
    }

    /// Triggers an overflowed status item's native menu/popover on a background queue so modal NSMenu tracking
    /// never blocks MenuVeil's main thread.
    func triggerItem(_ item: OverflowStatusItem) {
        guard let element = item.axElement else { return }
        DispatchQueue.global(qos: .userInteractive).async {
            AXUIElementSetMessagingTimeout(element, 0.4)
            let status = AXUIElementPerformAction(element, kAXPressAction as CFString)
            if status != .success && status != .cannotComplete {
                // Fallback: try AXShowMenu or re-querying the app's AXExtrasMenuBar directly.
                _ = AXUIElementPerformAction(element, kAXShowMenuAction as CFString)
            }
        }
    }

    private func readLiveOverflowIndicatorRect(mbaElement: AXUIElement, displayBounds: CGRect) -> CGRect? {
        var barRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(mbaElement, kAXExtrasMenuBarAttribute as CFString, &barRef) == .success,
              let bar = barRef else { return nil }
        var kidsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &kidsRef) == .success,
              let kids = kidsRef as? [AXUIElement] else { return nil }

        for kid in kids {
            let id = axString(kid, attr: "AXIdentifier")
            if id == Self.overflowIndicatorID || id == "\(Self.overflowIndicatorID)-expanded" {
                if let frame = axFrame(of: kid),
                   frame.midX >= displayBounds.minX && frame.midX <= displayBounds.maxX {
                    return frame
                }
            }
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
