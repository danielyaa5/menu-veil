import AppKit
import QuartzCore
import MenuVeilCore

/// Renders a menu-bar-matched cover strip with soft horizontal edge fades so hidden app menus disappear cleanly.
final class VeilStripView: NSView {
    private let colorLayer = CALayer()
    private let fadeMask = CAGradientLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true

        layer?.addSublayer(colorLayer)

        fadeMask.startPoint = CGPoint(x: 0, y: 0.5)
        fadeMask.endPoint = CGPoint(x: 1, y: 0.5)
        fadeMask.colors = [
            NSColor.clear.cgColor,
            NSColor.black.cgColor,
            NSColor.black.cgColor,
            NSColor.clear.cgColor
        ]
        layer?.mask = fadeMask

        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        colorLayer.frame = bounds
        fadeMask.frame = bounds
        let width = max(bounds.width, 1)
        let fadeFraction = min(0.12, 8.0 / width)
        fadeMask.locations = [
            0.0,
            NSNumber(value: Double(fadeFraction)),
            NSNumber(value: Double(1.0 - fadeFraction)),
            1.0
        ]
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    func updateAppearance() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        // Match the native macOS menu bar surface tone in Light and Dark appearance.
        let fill: NSColor = isDark
            ? NSColor(srgbRed: 0.14, green: 0.14, blue: 0.15, alpha: 1.0)
            : NSColor(srgbRed: 0.90, green: 0.90, blue: 0.91, alpha: 1.0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        colorLayer.backgroundColor = fill.cgColor
        CATransaction.commit()
    }
}

/// Manages one veil overlay panel per screen and coordinates hover reveal + click tracking.
final class VeilOverlayController {
    private let preferences: VeilPreferences
    private let boundsProvider: MenuBarBoundsProvider
    private var stateMachine = HoverVeilStateMachine(hideDelay: 0.22)

    private var panels: [CGDirectDisplayID: NSPanel] = [:]
    private var stripViews: [CGDirectDisplayID: VeilStripView] = [:]
    private var veilRects: [CGDirectDisplayID: CGRect] = [:]

    private var mouseMoveMonitor: Any?
    private var mouseClickMonitor: Any?
    private var keyDownMonitor: Any?
    private var pollTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []

    var onStateChanged: (() -> Void)?

    init(preferences: VeilPreferences = .shared, boundsProvider: MenuBarBoundsProvider = MenuBarBoundsProvider()) {
        self.preferences = preferences
        self.boundsProvider = boundsProvider
        stateMachine.setPaused(preferences.isPaused)
    }

    func start() {
        rebuildOverlays()
        installMonitors()
        installObservers()
        updateVisibility(animated: false)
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
            self?.handleMouseClick()
        }
        keyDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53 { // Escape closes any open menu
                self?.stateMachine.endMenuTracking(now: Date())
                self?.updateVisibility(animated: true)
            }
        }
        // Lightweight periodic check ensures the veil hides smoothly after hideDelay even if the mouse stops moving.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            self?.handleMouseUpdate()
        }
    }

    private func removeMonitors() {
        if let m = mouseMoveMonitor { NSEvent.removeMonitor(m) }
        if let m = mouseClickMonitor { NSEvent.removeMonitor(m) }
        if let m = keyDownMonitor { NSEvent.removeMonitor(m) }
        mouseMoveMonitor = nil
        mouseClickMonitor = nil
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
        let screensChanged = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.rebuildOverlays()
            self?.updateVisibility(animated: false)
        }
        workspaceObservers = [appChanged, spaceChanged, screensChanged]

        let themeChanged = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                self?.stripViews.values.forEach { $0.updateAppearance() }
            }
        }
        distributedObservers = [themeChanged]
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

    private func rebuildOverlays() {
        let screens = NSScreen.screens
        guard let primaryHeight = screens.first?.frame.height else { return }

        let axFrames = boundsProvider.frontmostAppMenuItemFramesAX()
        var activeIDs = Set<CGDirectDisplayID>()

        for screen in screens {
            guard let displayID = screen.displayID else { continue }
            activeIDs.insert(displayID)

            guard let rect = VeilGeometry.veilRect(
                screenFrame: screen.frame,
                visibleFrame: screen.visibleFrame,
                detectedItemFramesAX: axFrames,
                primaryScreenHeight: primaryHeight,
                scope: preferences.coverScope,
                fallbackWidth: preferences.fallbackWidth
            ) else {
                panels[displayID]?.orderOut(nil)
                veilRects.removeValue(forKey: displayID)
                continue
            }

            veilRects[displayID] = rect
            let panel = panels[displayID] ?? makePanel(for: displayID)
            panel.setFrame(rect, display: true)
            stripViews[displayID]?.frame = CGRect(origin: .zero, size: rect.size)
            stripViews[displayID]?.updateAppearance()
        }

        // Clean up panels for disconnected displays.
        for (id, panel) in panels where !activeIDs.contains(id) {
            panel.orderOut(nil)
            panels.removeValue(forKey: id)
            stripViews.removeValue(forKey: id)
            veilRects.removeValue(forKey: id)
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
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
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

    private func handleMouseUpdate() {
        let loc = NSEvent.mouseLocation
        let inTrigger = isMouseInAnyTriggerZone(loc)
        let wasShown = stateMachine.shouldShowVeil
        stateMachine.update(mouseInTriggerZone: inTrigger, now: Date())
        if wasShown != stateMachine.shouldShowVeil {
            updateVisibility(animated: true)
        }
    }

    private func handleMouseClick() {
        let loc = NSEvent.mouseLocation
        let wasShown = stateMachine.shouldShowVeil
        if isMouseInAnyTriggerZone(loc) {
            stateMachine.registerMenuBarClick()
        } else {
            stateMachine.endMenuTracking(now: Date())
        }
        if wasShown != stateMachine.shouldShowVeil {
            updateVisibility(animated: true)
        }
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
                        ctx.duration = 0.10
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
