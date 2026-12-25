import AppKit

public enum Modifier: String, Codable, CaseIterable {
    case fn, control, option, shift, command

    var symbol: String {
        switch self {
        case .fn: return "fn"
        case .control: return "⌃"
        case .option: return "⌥"
        case .shift: return "⇧"
        case .command: return "⌘"
        }
    }

    var flag: CGEventFlags {
        switch self {
        case .fn: return .maskSecondaryFn
        case .control: return .maskControl
        case .option: return .maskAlternate
        case .shift: return .maskShift
        case .command: return .maskCommand
        }
    }
}

public enum PadEdge: String, Codable, CaseIterable {
    case bottom, top, left, right
    var isHorizontal: Bool { self == .bottom || self == .top }
}

public enum SlideMode: String, Codable, CaseIterable {
    case relative, absolute
}

public enum SliderTarget: String, Codable, CaseIterable {
    case volume, spotify, video

    var title: String {
        switch self {
        case .volume: return "Volume"
        case .spotify: return "Spotify"
        case .video: return "Video"
        }
    }

    var symbol: String {
        switch self {
        case .volume: return "speaker.wave.2.fill"
        case .spotify: return "music.note"
        case .video: return "play.rectangle.fill"
        }
    }
}

public enum HUDStyle: String, Codable, CaseIterable {
    case system, custom
}

public enum HUDPosition: String, Codable, CaseIterable {
    case top, center, bottom
}

public enum HapticStrength: String, Codable, CaseIterable {
    case light, medium, strong

    /// Built-in actuation patterns of the trackpad's haptic engine.
    var actuationID: Int32 {
        switch self {
        case .light: return 3
        case .medium: return 4
        case .strong: return 6
        }
    }
}

public struct Config: Codable, Equatable {
    public var enabled = true
    public var target = SliderTarget.volume
    public var modifiers: Set<Modifier> = [.fn]
    public var edge = PadEdge.bottom
    /// Fraction of the trackpad covered by the slider strip.
    public var zoneSize = 0.25
    public var mode = SlideMode.relative
    /// Relative mode: volume change for a full swipe across the pad (1 = 0–100%).
    public var sensitivity = 1.0
    public var inverted = false
    /// Keep going for a moment after a flick. The amount scales the distance (1 = normal).
    public var glide = true
    public var glideAmount = 1.0
    public var freezeCursor = true
    public var blockClicks = false
    public var haptics = true
    public var hapticStrength = HapticStrength.medium
    public var showHUD = true
    public var hudStyle = HUDStyle.system
    public var hudPosition = HUDPosition.bottom
    public var tintHex = "#0A84FF"
    public var externalTrackpads = true

    public init() {}

    /// True only when exactly the chosen modifiers are held (caps lock is ignored).
    func modifiersHeld(_ flags: CGEventFlags) -> Bool {
        !modifiers.isEmpty && Modifier.allCases.allSatisfy {
            flags.contains($0.flag) == modifiers.contains($0)
        }
    }
}

public final class Settings: ObservableObject {
    private static let key = "config"
    private let defaults: UserDefaults
    var onChange: ((Config) -> Void)?

    @Published public var config: Config {
        didSet {
            guard config != oldValue else { return }
            if let data = try? JSONEncoder().encode(config) { defaults.set(data, forKey: Self.key) }
            onChange?(config)
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        config = defaults.data(forKey: Self.key)
            .flatMap(Self.decode) ?? Config()
    }

    /// Lays saved values over the defaults, so settings saved by an older version
    /// (without the newer keys) still load.
    private static func decode(_ data: Data) -> Config? {
        guard let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let base = try? JSONEncoder().encode(Config()),
              let defaults = try? JSONSerialization.jsonObject(with: base) as? [String: Any],
              let merged = try? JSONSerialization.data(withJSONObject: defaults.merging(saved) { $1 })
        else { return nil }
        return try? JSONDecoder().decode(Config.self, from: merged)
    }
}
