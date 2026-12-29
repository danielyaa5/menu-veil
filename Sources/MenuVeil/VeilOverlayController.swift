import AppKit
import QuartzCore
import MenuVeilCore

/// Renders a menu-bar-matched cover strip with soft horizontal edge fades so hidden app menus disappear cleanly.
final class VeilStripView: NSView {
    private let backdropLayer = CALayer()
    private let fadeMask = CAGradientLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true

        backdropLayer.contentsGravity = .resize
        layer?.addSublayer(backdropLayer)

        fadeMask.startPoint = CGPoint(x: 0, y: 0.5)
        fadeMask.endPoint = CGPoint(x: 1, y: 0.5)
        fadeMask.colors = [
            NSColor.clear.cgColor,
            NSColor.black.cgColor,
            NSColor.black.cgColor,
            NSColor.clear.cgColor
        ]
        layer?.mask = fadeMask
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdropLayer.frame = bounds
        fadeMask.frame = bounds
        let width = max(bounds.width, 1)
        // Soft 5pt fade strictly inside the outer padding margin so menu glyphs remain 100% opaque-covered.
        let fadeFraction = min(0.08, 5.0 / width)
        fadeMask.locations = [
            0.0,
            NSNumber(value: Double(fadeFraction)),
            NSNumber(value: Double(1.0 - fadeFraction)),
            1.0
        ]
        CATransaction.commit()
    }

    func applyBackdrop(_ backdrop: MenuBarBackdropProvider.Backdrop) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch backdrop {
        case .solidColor(let color):
            backdropLayer.contents = nil
            backdropLayer.backgroundColor = color
        case .stretchedImage(let image):
            backdropLayer.backgroundColor = nil
            backdropLayer.contents = image
        }
        CATransaction.commit()
    }
}

/// Manages one veil overlay panel per screen and coordinates hover reveal + dropdown menu tracking.
final class VeilOverlayController {
    private let preferences: VeilPreferences
    private let boundsProvider: MenuBarBoundsProvider
    private let backdropProvider: MenuBarBackdropProvider
    private var stateMachine = HoverVeilStateMachine(hideDelay: 0.22)

    private var panels: [CGDirectDisplayID: NSPanel] = [:]
    private var stripViews: [CGDirectDisplayID: VeilStripView] = [:]
    private var veilRects: [CGDirectDisplayID: CGRect] = [:]

    private var mouseMoveMonitor: Any?
    private var mouseClickMonitor: Any?
    private var mouseUpMonitor: Any?
    private var keyDownMonitor: Any?
    private var pollTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []

    private var lastKnownAXTrusted: Bool = MenuBarBoundsProvider.isAccessibilityGranted
    private var axCheckCounter: Int = 0

    /// Provides the global AppKit minX of MenuVeil's own status item so the veil never overlaps it.
    var statusItemMinXProvider: ((NSScreen) -> CGFloat?)?
    var onStateChanged: (() -> Void)?

    init(
        preferences: VeilPreferences = .shared,
        boundsProvider: MenuBarBoundsProvider = MenuBarBoundsProvider(),
        backdropProvider: MenuBarBackdropProvider = MenuBarBackdropProvider()
    ) {
        self.preferences = preferences
        self.boundsProvider = boundsProvider
        self.backdropProvider = backdropProvider
        stateMachine.setPaused(preferences.isPaused)
    }

    func start() {
        rebuildOverlays()
        installMonitors()
        installObservers()
        updateVisibility(animated: false)

        if !MenuBarBoundsProvider.isAccessibilityGranted && !preferences.hasPromptedForAccessibility {
            preferences.hasPromptedForAccessibility = true
            MenuBarBoundsProvider.promptForAccessibility()
        }
    }

    func stop() {
        removeMonitors()
        removeObservers()
        for panel in panels.values {
            panel.orderOut(nil)
        }
        panels.removeAll()
        stripViews.removeAll()
        veilRects.removeAll()
    }

    func setPaused(_ paused: Bool) {
        preferences.isPaused = paused
        stateMachine.setPaused(paused)
        if !paused {
            rebuildOverlays()
        }
        updateVisibility(animated: true)
        onStateChanged?()
    }

    func refreshConfiguration() {
        rebuildOverlays()
        updateVisibility(animated: false)
        onStateChanged?()
    }

    private func installMonitors() {
        mouseMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged]) { [weak self] _ in
            self?.handleMouseUpdate()
        }
        mouseClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.handleMouseDown()
        }
        mouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp, .rightMouseUp]) { [weak self] _ in
            self?.handleMouseUp()
        }
        keyDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53 { // Escape closes any open menu
                self?.stateMachine.endMenuTracking(now: Date())
                self?.updateVisibility(animated: true)
            }
        }

        // Add timer to `.common` RunLoop mode so hover updates keep firing even during tracking or scrolling.
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            self?.handlePollTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func removeMonitors() {
        if let m = mouseMoveMonitor { NSEvent.removeMonitor(m) }
        if let m = mouseClickMonitor { NSEvent.removeMonitor(m) }
        if let m = mouseUpMonitor { NSEvent.removeMonitor(m) }
        if let m = keyDownMonitor { NSEvent.removeMonitor(m) }
        mouseMoveMonitor = nil
        mouseClickMonitor = nil
        mouseUpMonitor = nil
        keyDownMonitor = nil
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func installObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        let appChanged = wsCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // Slight delay so the newly activated app finishes populating its menu bar.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                self?.rebuildOverlays()
                self?.updateVisibility(animated: false)
            }
        }
        let spaceChanged = wsCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.rebuildOverlays()
            self?.updateVisibility(animated: false)
        }
        let accessibilityDisplayChanged = wsCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshBackdrops()
        }
        let screensChanged = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.rebuildOverlays()
            self?.updateVisibility(animated: false)
        }
        workspaceObservers = [appChanged, spaceChanged, accessibilityDisplayChanged, screensChanged]

        let themeChanged = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                self?.refreshBackdrops()
            }
        }
        let menuTrackingBegan = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.HIToolbox.beginMenuTrackingNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.stateMachine.registerMenuBarClick()
            self?.updateVisibility(animated: true)
        }
        let menuTrackingEnded = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.HIToolbox.endMenuTrackingNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.stateMachine.endMenuTracking(now: Date())
            self?.updateVisibility(animated: true)
        }
        distributedObservers = [themeChanged, menuTrackingBegan, menuTrackingEnded]
    }

    private func removeObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers {
            wsCenter.removeObserver(obs)
            NotificationCenter.default.removeObserver(obs)
        }
        workspaceObservers.removeAll()
        for obs in distributedObservers {
            DistributedNotificationCenter.default().removeObserver(obs)
        }
        distributedObservers.removeAll()
    }

    private func measuredFrontmostAppNameWidth() -> CGFloat? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        // macOS renders CFBundleName (e.g. "Chrome") in the menu bar rather than localizedName ("Google Chrome").
        let bundleName = app.bundleURL
            .flatMap { Bundle(url: $0)?.object(forInfoDictionaryKey: "CFBundleName") as? String }
        let name = (bundleName?.isEmpty == false ? bundleName : nil) ?? app.localizedName
        guard let displayName = name, !displayName.isEmpty else { return nil }

        let menuFont = NSFont.menuBarFont(ofSize: 0)
        let boldFont = NSFontManager.shared.convert(menuFont, toHaveTrait: .boldFontMask)
        return (displayName as NSString).size(withAttributes: [.font: boldFont]).width
    }

    private func rebuildOverlays() {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }

        let axFrames = boundsProvider.frontmostAppMenuItemFramesAX()
        let appNameWidth = axFrames == nil ? measuredFrontmostAppNameWidth() : nil
        var activeIDs = Set<CGDirectDisplayID>()

        for screen in screens {
            guard let displayID = screen.displayID else { continue }
            activeIDs.insert(displayID)

            let statusMinX = statusItemMinXProvider?(screen)
            guard let rect = VeilGeometry.veilRect(
                screenFrame: screen.frame,
                visibleFrame: screen.visibleFrame,
                detectedItemFramesAX: axFrames,
                scope: preferences.coverScope,
                measuredAppNameWidth: appNameWidth,
                fallbackWidth: preferences.fallbackWidth,
                statusItemMinX: statusMinX
            ) else {
                panels[displayID]?.orderOut(nil)
                veilRects.removeValue(forKey: displayID)
                continue
            }

            veilRects[displayID] = rect
            let panel = panels[displayID] ?? makePanel(for: displayID)
            panel.setFrame(rect, display: true)
            if let strip = stripViews[displayID] {
                strip.frame = CGRect(origin: .zero, size: rect.size)
                applyBackdrop(to: strip, screen: screen, displayID: displayID, rect: rect)
            }
        }

        // Clean up panels for disconnected displays.
        for (id, panel) in panels where !activeIDs.contains(id) {
            panel.orderOut(nil)
            panels.removeValue(forKey: id)
            stripViews.removeValue(forKey: id)
            veilRects.removeValue(forKey: id)
        }
    }

    private func refreshBackdrops() {
        for screen in NSScreen.screens {
            guard let displayID = screen.displayID,
                  let rect = veilRects[displayID],
                  let strip = stripViews[displayID] else { continue }
            applyBackdrop(to: strip, screen: screen, displayID: displayID, rect: rect)
        }
    }

    private func applyBackdrop(to strip: VeilStripView, screen: NSScreen, displayID: CGDirectDisplayID, rect: CGRect) {
        let appearance = strip.effectiveAppearance
        let immediate = backdropProvider.immediateBackdrop(for: screen, veilRect: rect, appearance: appearance)
        strip.applyBackdrop(immediate)

        // Upgrade to exact live pixel sampling when Screen Recording is already granted.
        if MenuBarBackdropProvider.isScreenCaptureGranted {
            backdropProvider.sampleLiveMenuBarStripIfPermitted(for: screen, displayID: displayID, veilRect: rect) { [weak strip] image in
                if let image {
                    strip?.applyBackdrop(.stretchedImage(image))
                }
            }
        }
    }

    private func makePanel(for displayID: CGDirectDisplayID) -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        // Sit right above the menu bar so the cover hides app menu text while remaining click-through.
        // Use `.transient` (not `.stationary`) so macOS automatically hides the veil during Mission Control / Exposé.
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none

        let strip = VeilStripView(frame: .zero)
        panel.contentView = strip
        panels[displayID] = panel
        stripViews[displayID] = strip
        return panel
    }

    private func handlePollTick() {
        // Detect if user granted Accessibility in System Settings while running; snap to exact bounds immediately.
        axCheckCounter += 1
        if axCheckCounter >= 10 { // ~every 0.5s
            axCheckCounter = 0
            let nowTrusted = MenuBarBoundsProvider.isAccessibilityGranted
            if nowTrusted != lastKnownAXTrusted {
                lastKnownAXTrusted = nowTrusted
                rebuildOverlays()
                updateVisibility(animated: false)
                onStateChanged?()
            }
        }
        handleMouseUpdate()
    }

    private func handleMouseUpdate() {
        let loc = NSEvent.mouseLocation
        let inTrigger = isMouseInAnyTriggerZone(loc)
        let popupOpen = (stateMachine.isRevealed || stateMachine.isMenuTrackingActive) && hasOpenMenuPopupWindow()
        let missionControlActive = isMissionControlActive()
        let wasShown = stateMachine.shouldShowVeil
        stateMachine.update(
            mouseInTriggerZone: inTrigger || missionControlActive,
            hasOpenPopupMenu: popupOpen,
            now: Date()
        )
        if wasShown != stateMachine.shouldShowVeil {
            if stateMachine.shouldShowVeil {
                // Re-measure active app menus right before re-veiling in case menus changed while revealed.
                rebuildOverlays()
            }
            updateVisibility(animated: !missionControlActive)
        }
    }

    /// Detects when Mission Control / Exposé is open so the veil never leaves a floating patch over Spaces.
    /// Works with zero permissions: macOS's `WindowManager` raises `Spaces Bar` (layer 14),
    /// `App Icon Window` (layer 17), and `ExposeShieldWindow` (layer 19) strictly while Mission Control is open,
    /// whereas normal desktop `WindowManager` windows stay at layer <= 0.
    private func isMissionControlActive() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        for w in list {
            guard let owner = w[kCGWindowOwnerName as String] as? String, owner == "WindowManager" else { continue }
            guard let layer = w[kCGWindowLayer as String] as? Int else { continue }
            if layer >= 10 && layer <= 22 {
                return true
            }
        }
        return false
    }

    private func handleMouseDown() {
        let loc = NSEvent.mouseLocation
        let wasShown = stateMachine.shouldShowVeil
        if isMouseInAnyTriggerZone(loc) {
            stateMachine.registerMenuBarClick()
        } else if !hasOpenMenuPopupWindow() {
            stateMachine.endMenuTracking(now: Date())
        }
        if wasShown != stateMachine.shouldShowVeil {
            updateVisibility(animated: true)
        }
    }

    private func handleMouseUp() {
        guard stateMachine.isMenuTrackingActive else { return }
        let loc = NSEvent.mouseLocation
        if !isMouseInAnyTriggerZone(loc) && !hasOpenMenuPopupWindow() {
            let wasShown = stateMachine.shouldShowVeil
            stateMachine.endMenuTracking(now: Date())
            if wasShown != stateMachine.shouldShowVeil {
                updateVisibility(animated: true)
            }
        }
    }

    /// Checks whether macOS currently has a native menu bar dropdown open (`popUpMenuWindow` layer 101).
    private func hasOpenMenuPopupWindow() -> Bool {
        let popUpLayer = Int(CGWindowLevelForKey(.popUpMenuWindow))
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        for w in list {
            guard let layer = w[kCGWindowLayer as String] as? Int, layer == popUpLayer else { continue }
            guard let alpha = w[kCGWindowAlpha as String] as? Double, alpha > 0 else { continue }
            guard let bounds = w[kCGWindowBounds as String] as? [String: Any],
                  let h = bounds["Height"] as? Double, h > 20 else { continue }
            return true
        }
        return false
    }

    private func isMouseInAnyTriggerZone(_ loc: CGPoint) -> Bool {
        for screen in NSScreen.screens {
            guard let id = screen.displayID, let rect = veilRects[id] else { continue }
            if VeilGeometry.isMouseInTriggerZone(
                mouseLocation: loc,
                screenFrame: screen.frame,
                veilRect: rect,
                triggerZone: preferences.triggerZone
            ) {
                return true
            }
        }
        return false
    }

    private func updateVisibility(animated: Bool) {
        let show = stateMachine.shouldShowVeil
        for (id, panel) in panels {
            guard veilRects[id] != nil else {
                panel.orderOut(nil)
                continue
            }
            if show {
                if !panel.isVisible {
                    panel.alphaValue = animated ? 0 : 1
                    panel.orderFrontRegardless()
                }
                if animated {
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0.14
                        ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        panel.animator().alphaValue = 1
                    }
                } else {
                    panel.alphaValue = 1
                }
            } else {
                if animated {
                    NSAnimationContext.runAnimationGroup({ ctx in
                        ctx.duration = 0.08
                        ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        panel.animator().alphaValue = 0
                    }, completionHandler: { [weak self, weak panel] in
                        if let self, !self.stateMachine.shouldShowVeil {
                            panel?.orderOut(nil)
                        }
                    })
                } else {
                    panel.alphaValue = 0
                    panel.orderOut(nil)
                }
            }
        }
    }
}

private extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}
