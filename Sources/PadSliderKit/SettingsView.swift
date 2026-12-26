import ServiceManagement
import SwiftUI

enum SettingsTab: String, CaseIterable {
    case gesture, movement, bar, general
}

/// Window state, and values that live in the system rather than in Config.
final class SystemState: ObservableObject {
    @Published var tab = SettingsTab.gesture
    @Published var selectedEdge = PadEdge.bottom // the strip being edited
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var accessibility = PointerGuard.canBlockClicks
    @Published var clipboard = ClipboardHistory.access()
    @Published var loginError: String?

    func refresh() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
        accessibility = PointerGuard.canBlockClicks
        clipboard = ClipboardHistory.access()
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
        refresh()
    }
}

public struct SettingsView: View {
    static let size = CGSize(width: 520, height: 856)
    @ObservedObject var settings: Settings
    @ObservedObject var system: SystemState
    @ObservedObject var updater: Updater

    public init(settings: Settings, updater: Updater) {
        self.init(settings: settings, system: SystemState(), updater: updater)
    }

    init(settings: Settings, system: SystemState, updater: Updater) {
        self.settings = settings
        self.updater = updater
        self.system = system
    }

    private var tint: Color { Color(hex: settings.config.tintHex) }

    /// The strip being edited. Falls back to the first if the selected one is gone.
    private var strip: Strip { settings.config.strip(on: system.selectedEdge) ?? settings.config.strips[0] }
    private var stripBinding: Binding<Strip> {
        Binding(get: { strip }, set: { new in
            if let i = settings.config.strips.firstIndex(where: { $0.edge == strip.edge }) { settings.config.strips[i] = new }
        })
    }
    private var selection: Binding<PadEdge> {
        Binding(get: { strip.edge }, set: { system.selectedEdge = $0 })
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            PillPicker(title: "Section", selection: $system.tab, tint: tint, fillsWidth: true,
                       options: SettingsTab.allCases.map { ($0, $0.rawValue.capitalized) })
            .padding(.horizontal, 20)
            Form {
                switch system.tab {
                case .gesture: gesture
                case .movement: movement
                case .bar: bar
                case .general: general
                }
            }
            .formStyle(.grouped)
        }
        .buttonStyle(PillButtonStyle(tint: tint))
        .tint(tint)
        .frame(width: Self.size.width, height: Self.size.height)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            system.refresh()
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(summary).font(.headline)
                    Text(settings.config.strips.count == 1
                        ? "Press + to add another slider, or drag the strip to resize it"
                        : "Click a strip to change it, drag to resize, or press × to remove").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Enabled", isOn: $settings.config.enabled).toggleStyle(.switch).labelsHidden()
            }
            PadEditor(config: $settings.config, selected: selection)
            TargetPicker(selection: stripBinding.target, tint: tint)
            if updater.release != nil { updateNotice } else { notice }
        }
        .padding(20)
    }

    /// Takes the place of the hint until the update is installed.
    @ViewBuilder private var updateNotice: some View {
        if case .available(let release) = updater.state {
            Notice(icon: "arrow.down.circle.fill", color: tint, text: "Chrome \(release.version) is available.") {
                Button("Install") { updater.install() }.buttonStyle(PillButtonStyle(tint: tint, filled: true))
            }
        } else if case .installing(let release) = updater.state {
            Notice(icon: "arrow.down.circle.fill", color: tint, text: "Installing Chrome \(release.version). It will reopen by itself.") {}
        }
    }

    @ViewBuilder private var updates: some View {
        Section("Updates") {
            Toggle("Check for updates automatically", isOn: $settings.config.checkForUpdates)
            Row("Version \(Updater.version)") {
                switch updater.state {
                case .idle: Button("Check Now") { updater.check() }
                case .checking: Text("Checking…").foregroundStyle(.secondary)
                case .upToDate:
                    HStack {
                        Text("Up to date").foregroundStyle(.secondary)
                        Button("Check Again") { updater.check() }
                    }
                case .available(let release): Button("Install \(release.version)") { updater.install() }
                case .installing: Text("Installing…").foregroundStyle(.secondary)
                case .failed: Button("Try Again") { updater.check() }
                }
            }
            if case .failed(let problem) = updater.state {
                Row("\(problem).") { Button("Open Download Page") { NSWorkspace.shared.open(Updater.releasesPage) } }
            }
        }
    }

    private var summary: String {
        guard settings.config.enabled else { return "Slider is off" }
        let keys = Modifier.allCases.filter(settings.config.modifiers.contains).map(\.symbol).joined(separator: " ")
        return settings.config.strips.count == 1
            ? "Hold \(keys) and slide along the \(strip.edge.rawValue) edge"
            : "Hold \(keys) and slide on any strip"
    }

    /// The one thing worth knowing about the chosen target, or what it still needs.
    @ViewBuilder private var notice: some View {
        switch strip.target {
        case .volume where settings.config.showHUD && settings.config.hudStyle == .system && !system.accessibility:
            Notice(icon: "exclamationmark.triangle.fill", color: .orange,
                   text: "The macOS volume bar needs Accessibility permission.") {
                Button("Allow…") { allowAccessibility() }.buttonStyle(PillButtonStyle(tint: tint, filled: true))
            }
        case .volume:
            Notice(icon: "speaker.wave.2.fill", text: "Slide to change the volume.") {}
        case .spotify:
            Notice(icon: "hand.tap.fill", text: settings.config.mode == .relative
                ? "Tap to play or pause. At 0:00, slide back for the previous song." : "Slide, then lift to jump.") {}
        case .video:
            Notice(icon: "info.circle.fill",
                   text: settings.config.mode == .relative
                       ? "Tap to play or pause. Browsers need a setting turned on."
                       : "Slide, then lift to jump. Browsers need a setting turned on.") {
                HelpButton()
            }
        case .screen:
            Notice(icon: "sun.max.fill", text: "Slide to change the brightness of the screen.") {}
        case .keyboard:
            Notice(icon: "light.max", text: "Slide to change the brightness of the keyboard’s backlight.") {}
        case .diff:
            Notice(icon: "plus.forwardslash.minus",
                   text: "Slide through Claude Code’s uncommitted changes. Tap to open one in VS Code.") {}
        case .timeline where !system.accessibility:
            Notice(icon: "exclamationmark.triangle.fill", color: .orange,
                   text: "The timeline slider needs Accessibility permission.") {
                Button("Allow…") { allowAccessibility() }.buttonStyle(PillButtonStyle(tint: tint, filled: true))
            }
        case .timeline:
            Notice(icon: "film", text: "Slide to go frame by frame in the video editor in front.") {}
        case .clipboard where system.clipboard != .allowed:
            Notice(icon: "exclamationmark.triangle.fill", color: .orange,
                   text: "Set Chrome to “Allow” for pasting from other apps.") {
                Button("Allow…") { allowClipboard() }.buttonStyle(PillButtonStyle(tint: tint, filled: true))
            }
        case .clipboard:
            Notice(icon: "doc.on.clipboard", text: "Slide to something you copied earlier, then lift to use it again.") {}
        }
    }

    // MARK: Tabs

    @ViewBuilder private var gesture: some View {
        Section {
            Row("Hold") {
                HStack(spacing: 6) {
                    ForEach(Modifier.allCases, id: \.self) { m in
                        KeyCap(symbol: m.symbol, name: m.rawValue, tint: tint, isOn: binding(for: m))
                    }
                }
            }
        } footer: {
            if settings.config.modifiers == [.fn] {
                HStack {
                    Text("If fn also opens emoji, set “Press 🌐 key to” to “Do Nothing”.")
                        .multilineTextAlignment(.leading)
                    Spacer()
                    Button("Keyboard Settings…") { open("x-apple.systempreferences:com.apple.Keyboard-Settings.extension") }
                }
                .font(.callout).foregroundStyle(.secondary)
            }
        }
        Section(settings.config.strips.count == 1 ? "Strip" : "\(strip.target.title) strip") {
            pills("Edge", Binding(get: { strip.edge }, set: { new in
                settings.config.move(from: strip.edge, to: new)
                system.selectedEdge = new
            }), PadEdge.allCases.map { ($0, $0.rawValue.capitalized) })
            percentSlider("Size", stripBinding.size,
                          Config.sizeRange.lowerBound...settings.config.maxSize(on: strip.edge))
            if settings.config.strips.count > 1 {
                Row("Remove this strip") {
                    Button("Remove") {
                        settings.config.remove(on: strip.edge)
                        system.selectedEdge = settings.config.strips[0].edge
                    }
                }
            }
        }
        Section("Double-tap the middle of the trackpad") {
            pills("Screenshot", $settings.config.doubleTap,
                  [(.off, "Off"), (.screen, "Whole Screen"), (.area, "Area"), (.options, "Options")])
            if settings.config.doubleTap != .off, !system.accessibility {
                Row("Needs Accessibility permission") { Button("Allow…") { allowAccessibility() } }
                    .foregroundStyle(.secondary)
            }
        }
        Section("While sliding") {
            Toggle("Hold the cursor still", isOn: $settings.config.freezeCursor)
            Toggle("Ignore clicks", isOn: $settings.config.blockClicks)
            if settings.config.blockClicks, !system.accessibility {
                Row("Needs Accessibility permission") { Button("Allow…") { allowAccessibility() } }
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var movement: some View {
        Section {
            pills("When touched", $settings.config.mode,
                  [(.relative, "Keep current"), (.absolute, "Jump to finger")])
            if settings.config.mode == .relative {
                percentSlider("Sensitivity", $settings.config.sensitivity, 0.25...3)
            }
            Toggle("Reverse direction", isOn: $settings.config.inverted)
        }
        Section {
            Toggle("Glide after a flick", isOn: $settings.config.glide)
            if settings.config.glide {
                percentSlider("Glide distance", $settings.config.glideAmount, 0.25...2)
            }
        }
        Section {
            Toggle("Haptic ticks", isOn: $settings.config.haptics)
            if settings.config.haptics {
                pills("Strength", $settings.config.hapticStrength,
                      HapticStrength.allCases.map { ($0, $0.rawValue.capitalized) })
            }
        }
    }

    @ViewBuilder private var bar: some View {
        Section {
            Toggle("Show bar while sliding", isOn: $settings.config.showHUD)
            if settings.config.showHUD, settings.config.uses(.volume) {
                pills("Volume bar style", $settings.config.hudStyle, [(.system, "macOS"), (.custom, "Custom")])
            }
            if settings.config.showHUD, settings.config.usesOwnBar || settings.config.hudStyle == .custom {
                pills("Glass", $settings.config.hudGlass, [(.clear, "Clear"), (.frosted, "Frosted")])
                pills("Position", $settings.config.hudPosition,
                      HUDPosition.allCases.map { ($0, $0.rawValue.capitalized) })
            }
        }
        Section {
            Row("Color") { Swatches(hex: $settings.config.tintHex) }
        } footer: {
            if settings.config.uses(.volume), settings.config.hudStyle == .system {
                Text("macOS draws its own volume bar, so the color applies to the other bars and this window.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var general: some View {
        Section {
            Toggle("Open at login", isOn: Binding(
                get: { system.launchAtLogin }, set: { system.setLaunchAtLogin($0) }))
            if let error = system.loginError { Text(error).font(.callout).foregroundStyle(.red) }
            Toggle("Use external Magic devices too", isOn: $settings.config.externalTrackpads)
        }
        updates
        Section("Permissions") {
            Row("Accessibility") {
                if system.accessibility {
                    Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button("Allow…") { allowAccessibility() }
                }
            }
            Row("Spotify and browsers") {
                Button("Open Automation…") { open("x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") }
            }
        }
        Section {
            Row("All settings") {
                Button("Reset to Defaults") { settings.config = Config() }
            }
        }
    }

    // MARK: Pieces

    private func pills<V: Hashable>(_ title: String, _ value: Binding<V>, _ options: [(V, String)]) -> some View {
        Row(title) {
            PillPicker(title: title, selection: value, tint: tint, options: options.map { (value: $0.0, label: $0.1) })
        }
    }

    private func percentSlider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        Row(title) {
            HStack {
                Slider(value: value, in: range).labelsHidden().frame(width: 210).accessibilityLabel(title)
                Text("\(Int((value.wrappedValue * 100).rounded()))%").monospacedDigit()
                    .frame(width: 44, alignment: .trailing)
            }
        }
    }

    /// At least one key always stays selected.
    private func binding(for m: Modifier) -> Binding<Bool> {
        Binding(
            get: { settings.config.modifiers.contains(m) },
            set: { on in
                if on { settings.config.modifiers.insert(m) }
                else if settings.config.modifiers.count > 1 { settings.config.modifiers.remove(m) }
            })
    }

    private func allowAccessibility() {
        PointerGuard.requestAccess()
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    private func allowClipboard() {
        // The app is only listed in System Settings once macOS has asked.
        if ClipboardHistory.access() == .notAsked { return ClipboardHistory.requestAccess() }
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard")
    }

    private func open(_ url: String) {
        if let url = URL(string: url) { NSWorkspace.shared.open(url) }
    }
}
