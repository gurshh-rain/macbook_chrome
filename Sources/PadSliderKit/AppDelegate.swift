import SwiftUI

public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = Settings()
    private lazy var controller = Controller(settings: settings)
    private var statusItem: NSStatusItem!
    private var window: NSWindow?
    private var targetItems: [NSMenuItem] = []
    private let permissionItem = NSMenuItem(title: "⚠️ Allow macOS Volume Bar…",
                                            action: #selector(allowAccess), keyEquivalent: "")
    private let enabledItem = NSMenuItem(title: "Enabled", action: #selector(toggleEnabled), keyEquivalent: "")

    public func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = Bundle.main.image(forResource: "MenuIcon")
            ?? NSImage(systemSymbolName: "speaker.wave.2.circle", accessibilityDescription: nil)
        icon?.isTemplate = true
        icon?.accessibilityDescription = "Chrome"
        statusItem.button?.image = icon
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(permissionItem)
        menu.addItem(enabledItem)
        menu.addItem(.separator())
        for target in SliderTarget.allCases {
            let item = NSMenuItem(title: target.title, action: #selector(chooseTarget), keyEquivalent: "")
            item.representedObject = target.rawValue
            item.image = NSImage(systemSymbolName: target.symbol, accessibilityDescription: nil)
            targetItems.append(item)
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        menu.addItem(withTitle: "Reconnect Trackpad", action: #selector(reconnect), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Chrome", action: #selector(quit), keyEquivalent: "q")
        menu.items.forEach { $0.target = self }
        statusItem.menu = menu

        controller.start()

        if !UserDefaults.standard.bool(forKey: "launchedBefore") {
            UserDefaults.standard.set(true, forKey: "launchedBefore")
            showSettings()
        }
    }

    public func applicationWillTerminate(_ notification: Notification) { controller.stop() }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings()
        return false
    }

    public func menuWillOpen(_ menu: NSMenu) {
        let c = settings.config
        enabledItem.state = c.enabled ? .on : .off
        permissionItem.isHidden = c.target != .volume || !c.showHUD || c.hudStyle != .system || NativeVolume.isAvailable
        for item in targetItems {
            item.state = item.representedObject as? String == c.target.rawValue ? .on : .off
        }
    }

    @objc private func chooseTarget(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let target = SliderTarget(rawValue: raw) else { return }
        settings.config.target = target
    }

    @objc private func allowAccess() {
        PointerGuard.requestAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func toggleEnabled() { settings.config.enabled.toggle() }
    @objc private func reconnect() { controller.restartTrackpad() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func showSettings() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(settings: settings)))
            w.title = "Chrome"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
