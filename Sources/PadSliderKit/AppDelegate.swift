import SwiftUI

public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = Settings()
    private lazy var controller = Controller(settings: settings)
    private let updater = Updater()
    private let system = SystemState()
    private var statusItem: NSStatusItem!
    private var window: NSWindow?
    private let permissionItem = NSMenuItem(title: "⚠️ Allow Accessibility…",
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
        } else if UserDefaults.standard.bool(forKey: "justUpdated"), needsPermission {
            showSettings() // an update has to be allowed again
        }
        UserDefaults.standard.removeObject(forKey: "justUpdated")

        updater.found = { [weak self] in self?.announce($0) }
        updater.start { [settings] in settings.config.checkForUpdates }
    }

    /// Pops up once for each new version. After that it waits in the menu and in Settings.
    private func announce(_ release: Release) {
        guard UserDefaults.standard.string(forKey: "announcedVersion") != release.version else { return }
        UserDefaults.standard.set(release.version, forKey: "announcedVersion")
        let alert = NSAlert()
        alert.messageText = "Chrome \(release.version) is available"
        alert.informativeText = "You have \(Updater.version). The new version replaces it and opens by itself. You’ll need to allow Accessibility again afterwards."
        alert.addButton(withTitle: "Install")
        alert.addButton(withTitle: "Later")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { installUpdate() }
    }

    private var needsPermission: Bool {
        let c = settings.config
        if c.uses(.timeline), !AXIsProcessTrusted() { return true }
        return c.uses(.volume) && c.showHUD && c.hudStyle == .system && !NativeVolume.isAvailable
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
        permissionItem.isHidden = !needsPermission

        menu.removeAllItems()
        switch updater.state {
        case .available(let release):
            menu.addItem(withTitle: "Install Chrome \(release.version)…", action: #selector(installUpdate), keyEquivalent: "")
            menu.addItem(.separator())
        case .installing(let release):
            menu.addItem(withTitle: "Installing Chrome \(release.version)…", action: nil, keyEquivalent: "")
            menu.addItem(.separator())
        default: break
        }
        menu.addItem(permissionItem)
        menu.addItem(enabledItem)
        menu.addItem(.separator())
        if c.strips.count == 1 {
            targetItems(for: c.strips[0]).forEach(menu.addItem)
        } else {
            for strip in PadEdge.allCases.compactMap(c.strip(on:)) {
                let item = NSMenuItem(title: "\(strip.edge.rawValue.capitalized): \(strip.target.menuTitle)",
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
        switch updater.state {
        case .checking: menu.addItem(withTitle: "Checking for Updates…", action: nil, keyEquivalent: "")
        case .available, .installing: break // already at the top
        default: menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        }
        menu.addItem(withTitle: "Reconnect Trackpad", action: #selector(reconnect), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Chrome", action: #selector(quit), keyEquivalent: "q")
        menu.items.forEach { $0.target = self }
    }

    /// Everything a strip can control, with the strip's current one ticked.
    private func targetItems(for strip: Strip) -> [NSMenuItem] {
        SliderTarget.allCases.map { target in
            let item = NSMenuItem(title: target.menuTitle, action: #selector(chooseTarget), keyEquivalent: "")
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

    @objc private func checkForUpdates() {
        system.tab = .general // shows the answer, and the button to install
        showSettings()
        updater.check()
    }

    @objc private func installUpdate() {
        showSettings() // shows how it is going, or what went wrong
        updater.install()
    }

    @objc private func toggleEnabled() { settings.config.enabled.toggle() }
    @objc private func reconnect() { controller.restartTrackpad() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func showSettings() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(settings: settings, system: system, updater: updater)))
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
