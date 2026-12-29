import AppKit
import ServiceManagement
import MenuVeilCore

/// Menu bar status item for toggling MenuVeil, choosing cover scope, and configuring Launch at Login.
final class StatusBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let overlayController: VeilOverlayController
    private let preferences: VeilPreferences

    init(overlayController: VeilOverlayController, preferences: VeilPreferences = .shared) {
        self.overlayController = overlayController
        self.preferences = preferences
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        updateIcon()
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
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
            ? "Exact Menu Bounds: Active"
            : "Enable Exact Menu Bounds (Accessibility)…"
        let axItem = NSMenuItem(
            title: axTitle,
            action: axGranted ? nil : #selector(requestAccessibility),
            keyEquivalent: ""
        )
        axItem.target = self
        axItem.isEnabled = !axGranted
        menu.addItem(axItem)

        let loginItem = NSMenuItem(
            title: "Launch at Login",
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: ""
        )
        loginItem.target = self
        loginItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit MenuVeil", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func togglePause() {
        overlayController.setPaused(!preferences.isPaused)
        updateIcon()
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

    @objc private func requestAccessibility() {
        MenuBarBoundsProvider.promptForAccessibility()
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

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
