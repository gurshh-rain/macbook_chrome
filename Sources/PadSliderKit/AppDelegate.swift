import SwiftUI

public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = Settings()
    private lazy var controller = Controller(settings: settings)
    private var statusItem: NSStatusItem!
    private var window: NSWindow?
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

    public func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusItem.menu else { return }
        let c = settings.config
        enabledItem.state = c.enabled ? .on : .off
        permissionItem.isHidden = !c.uses(.volume) || !c.showHUD || c.hudStyle != .system || NativeVolume.isAvailable

        menu.removeAllItems()
        menu.addItem(permissionItem)
        menu.addItem(enabledItem)
        menu.addItem(.separator())
        if c.strips.count == 1 {
            targetItems(for: c.strips[0]).forEach(menu.addItem)
        } else {
            for strip in PadEdge.allCases.compactMap(c.strip(on:)) {
                let item = NSMenuItem(title: "\(strip.edge.rawValue.capitalized): \(strip.target.title)",
                                      action: nil, keyEquivalent: "")
                item.image = strip.target.menuIcon
                let submenu = NSMenu()
                targetItems(for: strip).forEach(submenu.addItem)
                item.submenu = submenu
                menu.addItem(item)
            }
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        menu.addItem(withTitle: "Reconnect Trackpad", action: #selector(reconnect), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Chrome", action: #selector(quit), keyEquivalent: "q")
        menu.items.forEach { $0.target = self }
    }

    /// Volume, Spotify and Video, with the strip's current one ticked.
    private func targetItems(for strip: Strip) -> [NSMenuItem] {
        SliderTarget.allCases.map { target in
            let item = NSMenuItem(title: target.title, action: #selector(chooseTarget), keyEquivalent: "")
            item.target = self
            item.image = target.menuIcon
            item.state = target == strip.target ? .on : .off
            item.representedObject = Strip(edge: strip.edge, target: target)
            return item
        }
    }

    @objc private func chooseTarget(_ item: NSMenuItem) {
        guard let choice = item.representedObject as? Strip,
              let i = settings.config.strips.firstIndex(where: { $0.edge == choice.edge }) else { return }
        settings.config.strips[i].target = choice.target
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
