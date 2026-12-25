import ServiceManagement
import SwiftUI

/// Values that live in the system rather than in Config.
final class SystemState: ObservableObject {
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var accessibility = PointerGuard.canBlockClicks
    @Published var loginError: String?

    func refresh() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
        accessibility = PointerGuard.canBlockClicks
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
    @ObservedObject var settings: Settings
    @ObservedObject var system: SystemState

    public init(settings: Settings) {
        self.init(settings: settings, system: SystemState())
    }

    init(settings: Settings, system: SystemState) {
        self.settings = settings
        self.system = system
    }

    public var body: some View {
        Form {
            Section {
                PadPreview(config: settings.config).frame(maxWidth: .infinity).padding(.vertical, 6)
                Toggle("Enabled", isOn: $settings.config.enabled)
                Picker("Slider controls", selection: $settings.config.target) {
                    ForEach(SliderTarget.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if settings.config.target != .volume {
                    Text("Slide to preview a time, then lift your finger to jump there.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if settings.config.target == .video {
                    Text("""
                        Works with the front tab in Google Chrome or Safari, and with QuickTime. \
                        Browsers need “Allow JavaScript from Apple Events” turned on:
                        • Google Chrome: View → Developer
                        • Safari: Settings → Developer (first turn on Advanced → Show features for web developers)
                        """)
                        .font(.callout).foregroundStyle(.secondary)
                }
            }

            Section("Activation") {
                LabeledContent("Hold") {
                    HStack(spacing: 6) {
                        ForEach(Modifier.allCases, id: \.self) { m in
                            Toggle(m.symbol, isOn: binding(for: m)).toggleStyle(.button)
                                .accessibilityLabel(m.rawValue)
                        }
                    }
                }
                Picker("Edge", selection: $settings.config.edge) {
                    ForEach(PadEdge.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                percentSlider("Strip size", $settings.config.zoneSize, 0.1...0.6)
                if settings.config.modifiers == [.fn] {
                    HStack {
                        Text("If fn also opens emoji or dictation, set “Press 🌐 key to” to “Do Nothing”.")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Keyboard Settings…") {
                            open("x-apple.systempreferences:com.apple.Keyboard-Settings.extension")
                        }
                    }
                }
            }

            Section("Sliding") {
                Picker("Touching the strip", selection: $settings.config.mode) {
                    Text(settings.config.target == .volume ? "Adjusts from current volume" : "Adjusts from current time").tag(SlideMode.relative)
                    Text("Jumps to finger position").tag(SlideMode.absolute)
                }
                if settings.config.mode == .relative {
                    percentSlider("Sensitivity", $settings.config.sensitivity, 0.25...3)
                }
                Toggle("Glide to a stop after a flick", isOn: $settings.config.glide)
                if settings.config.glide {
                    percentSlider("Glide distance", $settings.config.glideAmount, 0.25...2)
                }
                Toggle("Reverse direction", isOn: $settings.config.inverted)
                Toggle("Haptic ticks every 10%", isOn: $settings.config.haptics)
                if settings.config.haptics {
                    Picker("Haptic strength", selection: $settings.config.hapticStrength) {
                        ForEach(HapticStrength.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }
                }
                Toggle("Hold cursor still while sliding", isOn: $settings.config.freezeCursor)
                Toggle("Ignore clicks while sliding", isOn: $settings.config.blockClicks)
                if settings.config.blockClicks, !system.accessibility {
                    HStack {
                        Text("Ignoring clicks needs Accessibility permission.")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Allow…") { PointerGuard.requestAccess() }
                    }
                }
            }

            Section("On-screen display") {
                Toggle(settings.config.target == .volume ? "Show volume bar" : "Show position bar", isOn: $settings.config.showHUD)
                if settings.config.showHUD, settings.config.target == .volume {
                    Picker("Style", selection: $settings.config.hudStyle) {
                        Text("macOS").tag(HUDStyle.system)
                        Text("Custom").tag(HUDStyle.custom)
                    }
                }
                if settings.config.showHUD, settings.config.target == .volume,
                   settings.config.hudStyle == .system, !system.accessibility {
                    HStack {
                        Text("The macOS bar needs Accessibility permission. Until then, the custom bar is used.")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Allow…") { PointerGuard.requestAccess() }
                    }
                }
                if settings.config.showHUD,
                   settings.config.hudStyle == .custom || settings.config.target != .volume {
                    Picker("Position", selection: $settings.config.hudPosition) {
                        ForEach(HUDPosition.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    ColorPicker("Color", selection: Binding(
                        get: { Color(hex: settings.config.tintHex) },
                        set: { if let hex = $0.hex { settings.config.tintHex = hex } }
                    ), supportsOpacity: false)
                }
            }

            Section("General") {
                Toggle("Use external Magic devices too", isOn: $settings.config.externalTrackpads)
                Toggle("Open at login", isOn: Binding(
                    get: { system.launchAtLogin }, set: { system.setLaunchAtLogin($0) }))
                if let error = system.loginError {
                    Text(error).font(.callout).foregroundStyle(.red)
                }
                Button("Reset to Defaults") { settings.config = Config() }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 680)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            system.refresh()
        }
    }

    private func percentSlider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: value, in: range).labelsHidden().accessibilityLabel(title)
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

    private func open(_ url: String) {
        if let url = URL(string: url) { NSWorkspace.shared.open(url) }
    }
}

/// A small drawing of the trackpad with the active strip highlighted.
struct PadPreview: View {
    let config: Config
    private let size = CGSize(width: 220, height: 138)

    var body: some View {
        let horizontal = config.edge.isHorizontal
        let alignment: Alignment = {
            switch config.edge {
            case .bottom: return .bottom
            case .top: return .top
            case .left: return .leading
            case .right: return .trailing
            }
        }()
        ZStack(alignment: alignment) {
            Rectangle().fill(.primary.opacity(0.06))
            Rectangle().fill(Color(hex: config.tintHex).opacity(config.enabled ? 0.85 : 0.25))
                .frame(width: horizontal ? size.width : size.width * config.zoneSize,
                       height: horizontal ? size.height * config.zoneSize : size.height)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.2)))
        .accessibilityLabel("Slider strip on the \(config.edge.rawValue) edge")
    }
}
