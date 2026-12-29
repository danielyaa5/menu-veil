import AppKit
import QuartzCore
import MenuVeilCore

/// Renders a seamless, click-through menu-bar-matched cover strip over exposed left-side app menus.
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
        // Subtle 3pt fade strictly inside outer padding so menu glyphs stay 100% covered.
        let fadeFraction = min(0.04, 3.0 / width)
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

/// Manages one click-through veil overlay per screen, automatically coordinates macOS 27's native `«`
/// overflow expansion so real status icons reclaim the veiled space with native dropdowns & ⌘-drag,
/// and smoothly swaps back to `File … Help` on hover.
final class VeilOverlayController {
    private let preferences: VeilPreferences
    private let boundsProvider: MenuBarBoundsProvider
    private let backdropProvider: MenuBarBackdropProvider
    private let overflowController: NativeOverflowController
    private var stateMachine = HoverVeilStateMachine(hideDelay: 0.22)

    private var panels: [CGDirectDisplayID: NSPanel] = [:]
    private var stripViews: [CGDirectDisplayID: VeilStripView] = [:]
    private var layoutsByDisplay: [CGDirectDisplayID: VeilLayoutResult] = [:]

    private var chevronPanels: [CGDirectDisplayID: NSPanel] = [:]
    private var chevronStripViews: [CGDirectDisplayID: VeilStripView] = [:]
    private var chevronRectsByDisplay: [CGDirectDisplayID: CGRect] = [:]

    private var mouseMoveMonitor: Any?
    private var mouseClickMonitor: Any?
    private var mouseUpMonitor: Any?
    private var keyDownMonitor: Any?
    private var pollTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []

    private var lastKnownAXTrusted: Bool = MenuBarBoundsProvider.isAccessibilityGranted
    private var pollTickCounter: Int = 0
    private var isMissionControlHiding: Bool = false

    /// Provides the global AppKit minX of MenuVeil's own status item so fallback bounds never overlap it.
    var statusItemMinXProvider: ((NSScreen) -> CGFloat?)?
    var onStateChanged: (() -> Void)?

    init(
        preferences: VeilPreferences = .shared,
        boundsProvider: MenuBarBoundsProvider = MenuBarBoundsProvider(),
        backdropProvider: MenuBarBackdropProvider = MenuBarBackdropProvider(),
        overflowController: NativeOverflowController = NativeOverflowController()
    ) {
        self.preferences = preferences
        self.boundsProvider = boundsProvider
        self.backdropProvider = backdropProvider
        self.overflowController = overflowController
        stateMachine.setPaused(preferences.isPaused)
    }

    func start() {
        syncNativeOverflowAndRebuild(animated: false)
        installMonitors()
        installObservers()

        if !MenuBarBoundsProvider.isAccessibilityGranted && !preferences.hasPromptedForAccessibility {
            preferences.hasPromptedForAccessibility = true
            MenuBarBoundsProvider.promptForAccessibility()
        }
    }

    func stop() {
        removeMonitors()
        removeObservers()
        // Restore macOS's overflow chevron to collapsed when MenuVeil quits.
        collapseNativeOverflowOnAllDisplays()
        for panel in panels.values {
            panel.orderOut(nil)
        }
        for panel in chevronPanels.values {
            panel.orderOut(nil)
        }
        panels.removeAll()
        stripViews.removeAll()
        layoutsByDisplay.removeAll()
        chevronPanels.removeAll()
        chevronStripViews.removeAll()
        chevronRectsByDisplay.removeAll()
    }

    func setPaused(_ paused: Bool) {
        preferences.isPaused = paused
        stateMachine.setPaused(paused)
        syncNativeOverflowAndRebuild(animated: true)
        onStateChanged?()
    }

    func refreshConfiguration() {
        syncNativeOverflowAndRebuild(animated: false)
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
                self?.handleStateTransitionIfNeeded(wasShown: false)
            }
        }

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
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                self?.syncNativeOverflowAndRebuild(animated: false)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                self?.syncNativeOverflowAndRebuild(animated: false)
            }
        }
        let spaceChanged = wsCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                self?.syncNativeOverflowAndRebuild(animated: false)
            }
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
            self?.syncNativeOverflowAndRebuild(animated: false)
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
            guard let self else { return }
            let loc = NSEvent.mouseLocation
            // Only treat as an app-menu click if the cursor is inside our left reveal zone;
            // clicking a real status icon on the right must NOT collapse the expanded status bar!
            if self.isMouseInAnyTriggerZone(loc) {
                let wasShown = self.stateMachine.shouldShowVeil
                self.stateMachine.registerMenuBarClick()
                self.handleStateTransitionIfNeeded(wasShown: wasShown)
            }
        }
        let menuTrackingEnded = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.HIToolbox.endMenuTrackingNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            let wasShown = self.stateMachine.shouldShowVeil
            self.stateMachine.endMenuTracking(now: Date())
            self.handleStateTransitionIfNeeded(wasShown: wasShown)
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
        let bundleName = app.bundleURL
            .flatMap { Bundle(url: $0)?.object(forInfoDictionaryKey: "CFBundleName") as? String }
        let name = (bundleName?.isEmpty == false ? bundleName : nil) ?? app.localizedName
        guard let displayName = name, !displayName.isEmpty else { return nil }

        let menuFont = NSFont.menuBarFont(ofSize: 0)
        let boldFont = NSFontManager.shared.convert(menuFont, toHaveTrait: .boldFontMask)
        return (displayName as NSString).size(withAttributes: [.font: boldFont]).width
    }

    /// Synchronizes macOS 27's native `«` overflow chevron with the veil state (unless ⌘-drag or a status popup is active),
    /// then measures and positions the click-through veil strictly to the left of all real status icons.
    private func syncNativeOverflowAndRebuild(animated: Bool) {
        let isCommandHeld = NSEvent.modifierFlags.contains(.command)
        let isDragging = NSEvent.pressedMouseButtons != 0

        var toggledChevron = false
        if !isCommandHeld && !isDragging && !isMissionControlHiding {
            let shouldExpand = stateMachine.shouldShowVeil && preferences.expandNativeOverflow
            for screen in NSScreen.screens {
                guard let displayID = screen.displayID,
                      let state = overflowController.readState(for: displayID) else { continue }
                if overflowController.setExpanded(shouldExpand, currentState: state) {
                    toggledChevron = true
                }
            }
        }

        rebuildOverlays()
        updateVisibility(animated: animated)

        if toggledChevron {
            // Wait for macOS's native status icon slide animation to finish, then snap the veil right edge
            // cleanly to the leftmost real expanded icon.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
                self?.rebuildOverlays()
                self?.updateVisibility(animated: false)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) { [weak self] in
                self?.rebuildOverlays()
                self?.updateVisibility(animated: false)
            }
        }
    }

    private func collapseNativeOverflowOnAllDisplays() {
        for screen in NSScreen.screens {
            guard let displayID = screen.displayID,
                  let state = overflowController.readState(for: displayID),
                  state.isExpanded else { continue }
            overflowController.setExpanded(false, currentState: state)
        }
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

            let overflowState = overflowController.readState(for: displayID)
            let statusMinX = statusItemMinXProvider?(screen)

            guard let layout = VeilGeometry.veilLayout(
                screenFrame: screen.frame,
                visibleFrame: screen.visibleFrame,
                detectedItemFramesAX: axFrames,
                scope: preferences.coverScope,
                measuredAppNameWidth: appNameWidth,
                fallbackWidth: preferences.fallbackWidth,
                statusItemMinX: statusMinX,
                leftmostDrawnStatusItemMinX: overflowState?.leftmostDrawnItemMinX
            ) else {
                panels[displayID]?.orderOut(nil)
                layoutsByDisplay.removeValue(forKey: displayID)
                continue
            }

            layoutsByDisplay[displayID] = layout
            let panel = panels[displayID] ?? makePanel(for: displayID)
            panel.setFrame(layout.veilRect, display: true)
            if let strip = stripViews[displayID] {
                strip.frame = CGRect(origin: .zero, size: layout.veilRect.size)
                applyBackdrop(to: strip, screen: screen, displayID: displayID, rect: layout.veilRect)
            }

            // Seamlessly cover macOS 27's expanded `»` indicator while overflow is expanded.
            if preferences.expandNativeOverflow,
               let ovState = overflowState,
               ovState.isExpanded,
               let chevRect = VeilGeometry.chevronCoverRect(
                screenFrame: screen.frame,
                visibleFrame: screen.visibleFrame,
                indicatorFrameAX: ovState.indicatorFrameAX
               ) {
                chevronRectsByDisplay[displayID] = chevRect
                let chevPanel = chevronPanels[displayID] ?? makeChevronPanel(for: displayID)
                chevPanel.setFrame(chevRect, display: true)
                if let chevStrip = chevronStripViews[displayID] {
                    chevStrip.frame = CGRect(origin: .zero, size: chevRect.size)
                    applyBackdrop(to: chevStrip, screen: screen, displayID: displayID, rect: chevRect)
                }
            } else {
                chevronPanels[displayID]?.orderOut(nil)
                chevronRectsByDisplay.removeValue(forKey: displayID)
            }
        }

        for (id, panel) in panels where !activeIDs.contains(id) {
            panel.orderOut(nil)
            panels.removeValue(forKey: id)
            stripViews.removeValue(forKey: id)
            layoutsByDisplay.removeValue(forKey: id)
        }
        for (id, panel) in chevronPanels where !activeIDs.contains(id) {
            panel.orderOut(nil)
            chevronPanels.removeValue(forKey: id)
            chevronStripViews.removeValue(forKey: id)
            chevronRectsByDisplay.removeValue(forKey: id)
        }
    }

    private func refreshBackdrops() {
        for screen in NSScreen.screens {
            guard let displayID = screen.displayID else { continue }
            if let layout = layoutsByDisplay[displayID], let strip = stripViews[displayID] {
                applyBackdrop(to: strip, screen: screen, displayID: displayID, rect: layout.veilRect)
            }
            if let chevRect = chevronRectsByDisplay[displayID], let chevStrip = chevronStripViews[displayID] {
                applyBackdrop(to: chevStrip, screen: screen, displayID: displayID, rect: chevRect)
            }
        }
    }

    private func applyBackdrop(to strip: VeilStripView, screen: NSScreen, displayID: CGDirectDisplayID, rect: CGRect) {
        let appearance = strip.effectiveAppearance
        let immediate = backdropProvider.immediateBackdrop(for: screen, veilRect: rect, appearance: appearance)
        strip.applyBackdrop(immediate)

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
        // Always click-through so MenuVeil never blocks clicks or ⌘-drag anywhere on the menu bar.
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

    private func makeChevronPanel(for displayID: CGDirectDisplayID) -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // Absorb stray clicks over the hidden `»` so clicking the empty gap doesn't unexpectedly collapse overflow.
        panel.ignoresMouseEvents = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none

        let strip = VeilStripView(frame: .zero)
        panel.contentView = strip
        chevronPanels[displayID] = panel
        chevronStripViews[displayID] = strip
        return panel
    }

    private func handlePollTick() {
        pollTickCounter += 1
        // Every 0.5s: detect Accessibility grant immediately.
        if pollTickCounter % 10 == 0 {
            let nowTrusted = MenuBarBoundsProvider.isAccessibilityGranted
            if nowTrusted != lastKnownAXTrusted {
                lastKnownAXTrusted = nowTrusted
                syncNativeOverflowAndRebuild(animated: false)
                onStateChanged?()
            }
        }
        // Every 0.75s while veiled: if macOS collapsed `«` (e.g. after closing a status menu), re-expand it
        // cleanly — skipped while ⌘ is held or mouse button is pressed so ⌘-drag is never interrupted.
        if pollTickCounter % 15 == 0 && stateMachine.shouldShowVeil && !isMissionControlHiding {
            let isCommandHeld = NSEvent.modifierFlags.contains(.command)
            let isPressed = NSEvent.pressedMouseButtons != 0
            if !isCommandHeld && !isPressed && !hasOpenMenuPopupWindow() {
                syncNativeOverflowAndRebuild(animated: false)
            }
        }
        handleMouseUpdate()
    }

    private func handleMouseUpdate() {
        // Freeze hover transitions while ⌘ is held so ⌘-dragging a status icon across the bar never collapses it.
        if NSEvent.modifierFlags.contains(.command) {
            return
        }

        let missionControlNow = isMissionControlActive()
        if missionControlNow != isMissionControlHiding {
            isMissionControlHiding = missionControlNow
            updateVisibility(animated: !missionControlNow)
        }
        if missionControlNow {
            return
        }

        let loc = NSEvent.mouseLocation
        let inTrigger = isMouseInAnyTriggerZone(loc)
        let popupOpen = (stateMachine.isRevealed || stateMachine.isMenuTrackingActive) && hasOpenMenuPopupWindow()
        let wasShown = stateMachine.shouldShowVeil
        stateMachine.update(
            mouseInTriggerZone: inTrigger,
            hasOpenPopupMenu: popupOpen,
            now: Date()
        )
        handleStateTransitionIfNeeded(wasShown: wasShown)
    }

    private func handleStateTransitionIfNeeded(wasShown: Bool) {
        guard wasShown != stateMachine.shouldShowVeil else { return }
        syncNativeOverflowAndRebuild(animated: true)
    }

    private func isMissionControlActive() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        let displayBoundsList = NSScreen.screens.compactMap { screen -> CGRect? in
            guard let id = screen.displayID else { return nil }
            return CGDisplayBounds(id)
        }
        for w in list {
            guard let owner = w[kCGWindowOwnerName as String] as? String, owner == "WindowManager" else { continue }
            guard let layer = w[kCGWindowLayer as String] as? Int else { continue }
            guard let bDict = w[kCGWindowBounds as String] as? [String: Any],
                  let x = bDict["X"] as? Double,
                  let y = bDict["Y"] as? Double,
                  let width = bDict["Width"] as? Double,
                  let height = bDict["Height"] as? Double else { continue }
            let bounds = CGRect(x: x, y: y, width: width, height: height)
            if VeilGeometry.isMissionControlWindow(
                ownerName: owner,
                layer: layer,
                bounds: bounds,
                displayBoundsList: displayBoundsList
            ) {
                return true
            }
        }
        return false
    }

    private func handleMouseDown() {
        if NSEvent.modifierFlags.contains(.command) { return }
        let loc = NSEvent.mouseLocation
        let wasShown = stateMachine.shouldShowVeil
        if isMouseInAnyTriggerZone(loc) {
            stateMachine.registerMenuBarClick()
        } else if !hasOpenMenuPopupWindow() {
            stateMachine.endMenuTracking(now: Date())
        }
        handleStateTransitionIfNeeded(wasShown: wasShown)
    }

    private func handleMouseUp() {
        guard stateMachine.isMenuTrackingActive else { return }
        let loc = NSEvent.mouseLocation
        if !isMouseInAnyTriggerZone(loc) && !hasOpenMenuPopupWindow() {
            let wasShown = stateMachine.shouldShowVeil
            stateMachine.endMenuTracking(now: Date())
            handleStateTransitionIfNeeded(wasShown: wasShown)
        }
    }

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
            guard let id = screen.displayID, let layout = layoutsByDisplay[id] else { continue }
            if VeilGeometry.isMouseInTriggerZone(
                mouseLocation: loc,
                screenFrame: screen.frame,
                layout: layout,
                triggerZone: preferences.triggerZone,
                isCurrentlyRevealed: stateMachine.isRevealed
            ) {
                return true
            }
        }
        return false
    }

    private func updateVisibility(animated: Bool) {
        let show = stateMachine.shouldShowVeil && !isMissionControlHiding
        applyVisibility(show: show, animated: animated, panelMap: panels, hasRect: { layoutsByDisplay[$0] != nil })
        applyVisibility(show: show, animated: animated, panelMap: chevronPanels, hasRect: { chevronRectsByDisplay[$0] != nil })
    }

    private func applyVisibility(
        show: Bool,
        animated: Bool,
        panelMap: [CGDirectDisplayID: NSPanel],
        hasRect: (CGDirectDisplayID) -> Bool
    ) {
        for (id, panel) in panelMap {
            guard hasRect(id) else {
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
                        if let self, !(self.stateMachine.shouldShowVeil && !self.isMissionControlHiding) {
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
