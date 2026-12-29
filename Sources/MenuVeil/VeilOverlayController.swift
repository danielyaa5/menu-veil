import AppKit
import QuartzCore
import MenuVeilCore

/// Clickable button rendered inside the veiled menu bar space for a single overflowed status bar item.
final class MirroredStatusIconButton: NSView {
    let item: OverflowStatusItem
    private let usesCapturedSlice: Bool
    private let imageView = NSImageView()
    private let highlightLayer = CALayer()
    private var trackingArea: NSTrackingArea?
    private let onActivate: (OverflowStatusItem, NSView) -> Void

    init(
        frame: NSRect,
        item: OverflowStatusItem,
        cachedImage: NSImage?,
        onActivate: @escaping (OverflowStatusItem, NSView) -> Void
    ) {
        self.item = item
        self.usesCapturedSlice = cachedImage != nil
        self.onActivate = onActivate
        super.init(frame: frame)

        wantsLayer = true
        toolTip = item.appName

        highlightLayer.cornerRadius = 4
        highlightLayer.backgroundColor = NSColor.clear.cgColor
        layer?.addSublayer(highlightLayer)

        imageView.imageAlignment = .alignCenter
        if let cachedImage {
            imageView.imageScaling = .scaleNone
            imageView.image = cachedImage
        } else if item.isSelf {
            imageView.imageScaling = .scaleProportionallyDown
            let sym = NSImage(systemSymbolName: "eye.slash", accessibilityDescription: "MenuVeil")
            sym?.isTemplate = true
            imageView.image = sym
            imageView.contentTintColor = .labelColor
        } else if let appIcon = item.fallbackAppIcon {
            imageView.imageScaling = .scaleProportionallyDown
            let sized = appIcon.copy() as? NSImage ?? appIcon
            sized.size = NSSize(width: 17, height: 17)
            imageView.image = sized
        }
        addSubview(imageView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        highlightLayer.frame = bounds.insetBy(dx: 1, dy: 0)
        imageView.frame = usesCapturedSlice ? bounds : bounds.insetBy(dx: 2, dy: 2)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        highlightLayer.backgroundColor = NSColor.labelColor.withAlphaComponent(0.11).cgColor
    }

    override func mouseExited(with event: NSEvent) {
        highlightLayer.backgroundColor = NSColor.clear.cgColor
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        highlightLayer.backgroundColor = NSColor.labelColor.withAlphaComponent(0.18).cgColor
        onActivate(item, self)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.highlightLayer.backgroundColor = NSColor.clear.cgColor
        }
    }
}

/// Renders a menu-bar-matched cover strip with soft horizontal edge fades and optional right-aligned
/// clickable mirrored overflow status icons.
final class VeilStripView: NSView {
    private let backdropContainer = NSView()
    private let backdropLayer = CALayer()
    private let fadeMask = CAGradientLayer()
    private var iconButtons: [MirroredStatusIconButton] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        backdropContainer.wantsLayer = true
        backdropContainer.layer?.masksToBounds = true
        backdropLayer.contentsGravity = .resize
        backdropContainer.layer?.addSublayer(backdropLayer)

        fadeMask.startPoint = CGPoint(x: 0, y: 0.5)
        fadeMask.endPoint = CGPoint(x: 1, y: 0.5)
        fadeMask.colors = [
            NSColor.clear.cgColor,
            NSColor.black.cgColor,
            NSColor.black.cgColor,
            NSColor.clear.cgColor
        ]
        backdropContainer.layer?.mask = fadeMask
        addSubview(backdropContainer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        backdropContainer.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdropLayer.frame = bounds
        fadeMask.frame = bounds
        let width = max(bounds.width, 1)
        // Subtle 3pt fade strictly inside the 8pt outer padding so glyphs remain 100% opaque-covered.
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

    func updateInlineIcons(
        placed: [InlineIconLayoutResult.PlacedSlot],
        itemsByID: [String: OverflowStatusItem],
        imageProvider: (String) -> NSImage?,
        onActivate: @escaping (OverflowStatusItem, NSView) -> Void
    ) {
        for btn in iconButtons {
            btn.removeFromSuperview()
        }
        iconButtons.removeAll()

        for slot in placed {
            guard let item = itemsByID[slot.id] else { continue }
            let btn = MirroredStatusIconButton(
                frame: slot.localFrame,
                item: item,
                cachedImage: imageProvider(item.id),
                onActivate: onActivate
            )
            addSubview(btn)
            iconButtons.append(btn)
        }
    }
}

/// Manages one veil overlay panel per screen, live mirrored overflow icons, hover reveal, and Mission Control hiding.
final class VeilOverlayController {
    private let preferences: VeilPreferences
    private let boundsProvider: MenuBarBoundsProvider
    private let backdropProvider: MenuBarBackdropProvider
    private let overflowProvider: OverflowStatusItemProvider
    private var stateMachine = HoverVeilStateMachine(hideDelay: 0.22)

    private var panels: [CGDirectDisplayID: NSPanel] = [:]
    private var stripViews: [CGDirectDisplayID: VeilStripView] = [:]
    private var veilRects: [CGDirectDisplayID: CGRect] = [:]
    private var inlineIconsMinXByDisplay: [CGDirectDisplayID: CGFloat] = [:]

    private var mouseMoveMonitor: Any?
    private var mouseClickMonitor: Any?
    private var mouseUpMonitor: Any?
    private var keyDownMonitor: Any?
    private var pollTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []

    private var lastKnownAXTrusted: Bool = MenuBarBoundsProvider.isAccessibilityGranted
    private var pollTickCounter: Int = 0

    /// Provides the global AppKit minX of MenuVeil's own status item so fallback bounds never overlap it.
    var statusItemMinXProvider: ((NSScreen) -> CGFloat?)?
    /// Invoked when the user clicks MenuVeil's own mirrored status icon inside the veil strip.
    var onOpenOwnMenuAtView: ((NSView) -> Void)?
    var onStateChanged: (() -> Void)?

    init(
        preferences: VeilPreferences = .shared,
        boundsProvider: MenuBarBoundsProvider = MenuBarBoundsProvider(),
        backdropProvider: MenuBarBackdropProvider = MenuBarBackdropProvider(),
        overflowProvider: OverflowStatusItemProvider = OverflowStatusItemProvider()
    ) {
        self.preferences = preferences
        self.boundsProvider = boundsProvider
        self.backdropProvider = backdropProvider
        self.overflowProvider = overflowProvider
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
        inlineIconsMinXByDisplay.removeAll()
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
                self?.rebuildOverlays()
                self?.updateVisibility(animated: false)
            }
            // Second settle pass because MenuBarAgent updates overflow chevron slightly after app switch.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                self?.rebuildOverlays()
                self?.updateVisibility(animated: false)
            }
        }
        let spaceChanged = wsCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                self?.rebuildOverlays()
                self?.updateVisibility(animated: false)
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
            guard let self else { return }
            // Only reveal app menus when the click was in the left reveal zone or keyboard-initiated (not clicking our mirrored icons).
            let loc = NSEvent.mouseLocation
            if self.isMouseInAnyTriggerZone(loc) {
                self.stateMachine.registerMenuBarClick()
                self.updateVisibility(animated: true)
            }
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

            let overflowSnapshot = preferences.showOverflowIcons ? overflowProvider.snapshot(for: displayID) : nil

            // Populate crisp Retina icon cache from visible items whenever Screen Recording is granted.
            if let snap = overflowSnapshot, !snap.visibleItems.isEmpty {
                overflowProvider.refreshVisibleIconCacheIfPermitted(
                    for: screen,
                    displayID: displayID,
                    visibleItems: snap.visibleItems
                ) { [weak self] in
                    // Refresh displayed inline icons once new Retina crops land.
                    self?.rebuildInlineIconsOnly(for: screen, displayID: displayID)
                }
            }

            let statusMinX = statusItemMinXProvider?(screen)
            let ovItems = overflowSnapshot?.overflowItems ?? []
            let leftmostVisibleX = overflowSnapshot?.visibleItems.map(\.frameAX.minX).min()

            // First compute base rect to see if all overflow items fit cleanly (so we know whether to cover `«`).
            guard let baseRect = VeilGeometry.veilRect(
                screenFrame: screen.frame,
                visibleFrame: screen.visibleFrame,
                detectedItemFramesAX: axFrames,
                scope: preferences.coverScope,
                measuredAppNameWidth: appNameWidth,
                fallbackWidth: preferences.fallbackWidth,
                statusItemMinX: statusMinX,
                overflowIndicatorFrameAX: overflowSnapshot?.overflowIndicatorFrameAX,
                coverOverflowIndicator: false,
                leftmostVisibleStatusItemMinX: leftmostVisibleX
            ) else {
                panels[displayID]?.orderOut(nil)
                veilRects.removeValue(forKey: displayID)
                inlineIconsMinXByDisplay.removeValue(forKey: displayID)
                continue
            }

            let specs = ovItems.map { InlineIconSlotSpec(id: $0.id, width: $0.width) }
            let probeLayout = VeilGeometry.layoutInlineIcons(items: specs, in: baseRect)
            let shouldCoverChevron = !ovItems.isEmpty && probeLayout.overflowCount == 0

            let finalRect = VeilGeometry.veilRect(
                screenFrame: screen.frame,
                visibleFrame: screen.visibleFrame,
                detectedItemFramesAX: axFrames,
                scope: preferences.coverScope,
                measuredAppNameWidth: appNameWidth,
                fallbackWidth: preferences.fallbackWidth,
                statusItemMinX: statusMinX,
                overflowIndicatorFrameAX: overflowSnapshot?.overflowIndicatorFrameAX,
                coverOverflowIndicator: shouldCoverChevron,
                leftmostVisibleStatusItemMinX: leftmostVisibleX
            ) ?? baseRect

            let finalLayout = VeilGeometry.layoutInlineIcons(items: specs, in: finalRect)

            veilRects[displayID] = finalRect
            if let minX = finalLayout.globalOccupiedMinX {
                inlineIconsMinXByDisplay[displayID] = minX
            } else {
                inlineIconsMinXByDisplay.removeValue(forKey: displayID)
            }

            let panel = panels[displayID] ?? makePanel(for: displayID)
            panel.setFrame(finalRect, display: true)
            // Enable mouse interaction on the panel when clickable inline icons are shown and veiled.
            panel.ignoresMouseEvents = finalLayout.placed.isEmpty || !stateMachine.shouldShowVeil

            if let strip = stripViews[displayID] {
                strip.frame = CGRect(origin: .zero, size: finalRect.size)
                applyBackdrop(to: strip, screen: screen, displayID: displayID, rect: finalRect)
                let itemsByID = Dictionary(uniqueKeysWithValues: ovItems.map { ($0.id, $0) })
                strip.updateInlineIcons(
                    placed: finalLayout.placed,
                    itemsByID: itemsByID,
                    imageProvider: { [weak self] id in self?.overflowProvider.cachedImage(for: id) },
                    onActivate: { [weak self] item, view in self?.handleMirroredIconClick(item, from: view) }
                )
            }
        }

        for (id, panel) in panels where !activeIDs.contains(id) {
            panel.orderOut(nil)
            panels.removeValue(forKey: id)
            stripViews.removeValue(forKey: id)
            veilRects.removeValue(forKey: id)
            inlineIconsMinXByDisplay.removeValue(forKey: id)
        }
    }

    private func rebuildInlineIconsOnly(for screen: NSScreen, displayID: CGDirectDisplayID) {
        guard preferences.showOverflowIcons,
              let rect = veilRects[displayID],
              let strip = stripViews[displayID],
              let snap = overflowProvider.snapshot(for: displayID) else { return }

        let specs = snap.overflowItems.map { InlineIconSlotSpec(id: $0.id, width: $0.width) }
        let layout = VeilGeometry.layoutInlineIcons(items: specs, in: rect)
        let itemsByID = Dictionary(uniqueKeysWithValues: snap.overflowItems.map { ($0.id, $0) })
        strip.updateInlineIcons(
            placed: layout.placed,
            itemsByID: itemsByID,
            imageProvider: { [weak self] id in self?.overflowProvider.cachedImage(for: id) },
            onActivate: { [weak self] item, view in self?.handleMirroredIconClick(item, from: view) }
        )
    }

    private func handleMirroredIconClick(_ item: OverflowStatusItem, from view: NSView) {
        if item.isSelf {
            onOpenOwnMenuAtView?(view)
        } else {
            overflowProvider.triggerItem(item)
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
        // Sit right above the menu bar; `.transient` ensures macOS automatically hides it during Mission Control.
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
        pollTickCounter += 1
        // Every 0.5s: detect Accessibility permission toggle immediately.
        if pollTickCounter % 10 == 0 {
            let nowTrusted = MenuBarBoundsProvider.isAccessibilityGranted
            if nowTrusted != lastKnownAXTrusted {
                lastKnownAXTrusted = nowTrusted
                rebuildOverlays()
                updateVisibility(animated: false)
                onStateChanged?()
            }
        }
        // Every 2.5s while veiled: refresh overflow icon list in case a background app added/removed a status item.
        if pollTickCounter % 50 == 0 && stateMachine.shouldShowVeil && preferences.showOverflowIcons {
            rebuildOverlays()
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
                rebuildOverlays()
            }
            updateVisibility(animated: !missionControlActive)
        }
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
                triggerZone: preferences.triggerZone,
                isCurrentlyRevealed: stateMachine.isRevealed,
                inlineIconsMinX: inlineIconsMinXByDisplay[id]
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
            let hasIcons = inlineIconsMinXByDisplay[id] != nil
            if show {
                panel.ignoresMouseEvents = !hasIcons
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
                panel.ignoresMouseEvents = true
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
