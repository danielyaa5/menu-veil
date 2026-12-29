import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var overlayController: VeilOverlayController?
    private var statusBarController: StatusBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let overlay = VeilOverlayController()
        let statusBar = StatusBarController(overlayController: overlay)
        overlay.statusItemMinXProvider = { [weak statusBar] screen in
            statusBar?.statusItemMinX(on: screen)
        }
        overlay.onOpenOwnMenuAtView = { [weak statusBar] view in
            statusBar?.popUpMenu(anchoredTo: view)
        }
        overlay.onStateChanged = { [weak statusBar] in
            statusBar?.updateIcon()
        }
        overlay.start()
        self.overlayController = overlay
        self.statusBarController = statusBar
    }

    func applicationWillTerminate(_ notification: Notification) {
        overlayController?.stop()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !MenuBarBoundsProvider.isAccessibilityGranted {
            MenuBarBoundsProvider.promptForAccessibility()
        }
        return false
    }
}

@main
struct MenuVeilMain {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
