import AppKit
import ServiceManagement
import MenuVeilCore

/// Menu bar status item for toggling MenuVeil, native overflow expansion, cover scope, and Launch at Login.
final class StatusBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let overlayController: VeilOverlayController
    private let preferences: VeilPreferences
    private let menu = NSMenu()

    init(overlayController: VeilOverlayController, preferences: VeilPreferences = .shared) {
        self.overlayController = overlayController
        self.preferences = preferences
        self.statusItem = NSStatusBar.system.statusItem(withLength: 24)
        super.init()

        updateIcon()
        menu.delegate = self
        statusItem.menu = menu
        statusItem.isVisible = !preferences.hideOwnStatusIcon
    }

    func revealStatusIconAndOpenMenu() {
        if preferences.hideOwnStatusIcon {
            preferences.hideOwnStatusIcon = false
            statusItem.isVisible = true
        }
        statusItem.button?.performClick(nil)
    }

    /// Returns the global AppKit minX of this status item if it is visibly positioned on the right side of `screen`.
    func statusItemMinX(on screen: NSScreen) -> CGFloat? {
        guard let win = statusItem.button?.window,
              win.isVisible,
              win.screen == screen,
              win.frame.width >= 12,
              win.frame.minX > screen.frame.minX + 200 else {
            return nil
        }
        return win.frame.minX
    }

    func updateIcon() {
        guard let button = statusItem.button else { return }
        let symbolName = preferences.isPaused ? "eye" : "eye.slash"
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "MenuVeil")
        image?.isTemplate = true
        button.image = image
        button.toolTip = preferences.isPaused ? "MenuVeil (Paused)" : "MenuVeil (Active)"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let toggleItem = NSMenuItem(
            title: preferences.isPaused ? "Resume Veiling" : "Pause Veiling",
            action: #selector(togglePause),
            keyEquivalent: ""
        )
        toggleItem.target = self
        menu.addItem(toggleItem)

        let overflowItem = NSMenuItem(
            title: "Expand Status Icons Into Veiled Space",
            action: #selector(toggleExpandNativeOverflow),
            keyEquivalent: ""
        )
        overflowItem.target = self
        overflowItem.state = preferences.expandNativeOverflow ? .on : .off
        menu.addItem(overflowItem)

        menu.addItem(.separator())

        let scopeHeader = NSMenuItem(title: "Cover Scope", action: nil, keyEquivalent: "")
        scopeHeader.isEnabled = false
        menu.addItem(scopeHeader)

        for scope in CoverScope.allCases {
            let item = NSMenuItem(title: scope.displayName, action: #selector(selectScope(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = scope.rawValue
            item.state = preferences.coverScope == scope ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let triggerHeader = NSMenuItem(title: "Reveal on Hover", action: nil, keyEquivalent: "")
        triggerHeader.isEnabled = false
        menu.addItem(triggerHeader)

        for zone in HoverTriggerZone.allCases {
            let item = NSMenuItem(title: zone.displayName, action: #selector(selectTriggerZone(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = zone.rawValue
            item.state = preferences.triggerZone == zone ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let axGranted = MenuBarBoundsProvider.isAccessibilityGranted
        let axTitle = axGranted
            ? "Exact Bounds & Overflow Expansion: Active"
            : "Enable Exact Bounds & Overflow Expansion (Accessibility)…"
        let axItem = NSMenuItem(
            title: axTitle,
            action: axGranted ? nil : #selector(requestAccessibility),
            keyEquivalent: ""
        )
        axItem.target = self
        axItem.isEnabled = !axGranted
        menu.addItem(axItem)

        if !axGranted {
            let widthItem = NSMenuItem(title: "Fallback Cover Width", action: nil, keyEquivalent: "")
            let widthMenu = NSMenu()
            for preset in FallbackWidthPreset.allCases {
                let pItem = NSMenuItem(title: preset.displayName, action: #selector(selectFallbackWidth(_:)), keyEquivalent: "")
                pItem.target = self
                pItem.representedObject = NSNumber(value: preset.rawValue)
                pItem.state = abs(Double(preferences.fallbackWidth) - preset.rawValue) < 1 ? .on : .off
                widthMenu.addItem(pItem)
            }
            widthItem.submenu = widthMenu
            menu.addItem(widthItem)
        }

        let scGranted = MenuBarBackdropProvider.isScreenCaptureGranted
        let scTitle = scGranted
            ? "Live Wallpaper Color Match: Active"
            : "Enable Live Wallpaper Color Match (Screen Recording)…"
        let scItem = NSMenuItem(
            title: scTitle,
            action: scGranted ? nil : #selector(requestScreenCapture),
            keyEquivalent: ""
        )
        scItem.target = self
        scItem.isEnabled = !scGranted
        menu.addItem(scItem)

        let loginItem = NSMenuItem(
            title: "Launch at Login",
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: ""
        )
        loginItem.target = self
        loginItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        menu.addItem(loginItem)

        let hideIconItem = NSMenuItem(
            title: "Hide MenuVeil Icon (Reopen App for Menu)",
            action: #selector(toggleHideOwnStatusIcon),
            keyEquivalent: ""
        )
        hideIconItem.target = self
        hideIconItem.state = preferences.hideOwnStatusIcon ? .on : .off
        menu.addItem(hideIconItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit MenuVeil", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func togglePause() {
        overlayController.setPaused(!preferences.isPaused)
        updateIcon()
    }

    @objc private func toggleExpandNativeOverflow() {
        preferences.expandNativeOverflow.toggle()
        overlayController.refreshConfiguration()
    }

    @objc private func selectScope(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let scope = CoverScope(rawValue: raw) else { return }
        preferences.coverScope = scope
        overlayController.refreshConfiguration()
    }

    @objc private func selectTriggerZone(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let zone = HoverTriggerZone(rawValue: raw) else { return }
        preferences.triggerZone = zone
        overlayController.refreshConfiguration()
    }

    @objc private func selectFallbackWidth(_ sender: NSMenuItem) {
        guard let num = sender.representedObject as? NSNumber else { return }
        preferences.fallbackWidth = CGFloat(num.doubleValue)
        overlayController.refreshConfiguration()
    }

    @objc private func requestAccessibility() {
        MenuBarBoundsProvider.promptForAccessibility()
    }

    @objc private func requestScreenCapture() {
        MenuBarBackdropProvider.requestScreenCaptureAccess()
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSSound.beep()
        }
    }

    @objc private func toggleHideOwnStatusIcon() {
        preferences.hideOwnStatusIcon.toggle()
        statusItem.isVisible = !preferences.hideOwnStatusIcon
        overlayController.refreshConfiguration()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
