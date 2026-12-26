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
    case volume, spotify, video, screen, keyboard, diff, clipboard, timeline

    var title: String {
        switch self {
        case .volume: return "Volume"
        case .spotify: return "Spotify"
        case .video: return "Video"
        case .screen: return "Screen"
        case .keyboard: return "Keyboard"
        case .diff: return "Diff"
        case .clipboard: return "Clipboard"
        case .timeline: return "Timeline"
        }
    }

    /// For the menu, where there is room to say what is meant.
    var menuTitle: String { isBrightness ? "\(title) Brightness" : self == .diff ? "Code Changes" : title }

    var isMedia: Bool { self == .spotify || self == .video }
    var isBrightness: Bool { self == .screen || self == .keyboard }

    var symbol: String {
        switch self {
        case .volume: return "speaker.wave.2.fill"
        case .spotify: return "music.note"
        case .video: return "play.rectangle.fill"
        case .screen: return "sun.max.fill"
        case .keyboard: return "light.max"
        case .diff: return "plus.forwardslash.minus"
        case .clipboard: return "doc.on.clipboard"
        case .timeline: return "film"
        }
    }
}

/// What two taps on the open part of the trackpad do.
public enum DoubleTapAction: String, Codable, CaseIterable {
    case off, screen, area, options
}

public enum HUDStyle: String, Codable, CaseIterable {
    case system, custom
}

public enum HUDGlass: String, Codable, CaseIterable {
    case clear, frosted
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

/// One slider on the trackpad.
public struct Strip: Codable, Equatable {
    public var edge = PadEdge.bottom
    public var target = SliderTarget.volume
    /// Fraction of the trackpad it covers, measured from its edge.
    public var size = 0.25

    public init(edge: PadEdge = .bottom, target: SliderTarget = .volume, size: Double = 0.25) {
        self.edge = edge
        self.target = target
        self.size = size
    }
}

public struct Config: Codable, Equatable {
    public var enabled = true
    /// At least one, at most one per edge. Use `add`, `move` and `remove` to keep it so.
    public var strips = [Strip()]
    public var modifiers: Set<Modifier> = [.fn]
    public var mode = SlideMode.relative
    /// Relative mode: volume change for a full swipe across the pad (1 = 0–100%).
    public var sensitivity = 1.0
    public var inverted = false
    /// Keep going for a moment after a flick. The amount scales the distance (1 = normal).
    public var glide = true
    public var glideAmount = 1.0
    public var doubleTap = DoubleTapAction.screen
    public var freezeCursor = true
    public var blockClicks = false
    public var haptics = true
    public var hapticStrength = HapticStrength.medium
    public var showHUD = true
    public var hudStyle = HUDStyle.system
    public var hudGlass = HUDGlass.clear
    public var hudPosition = HUDPosition.bottom
    public var tintHex = "#0A84FF"
    public var externalTrackpads = true
    public var checkForUpdates = true

    public init() {}

    /// True only when exactly the chosen modifiers are held (caps lock is ignored).
    /// Arrow and function keys set the fn flag too, so fn also has to be down itself.
    public func modifiersHeld(_ flags: CGEventFlags, fnDown: Bool) -> Bool {
        !modifiers.isEmpty && Modifier.allCases.allSatisfy {
            flags.contains($0.flag) == modifiers.contains($0)
        } && (fnDown || !modifiers.contains(.fn))
    }

    /// The same, for the keys held right now.
    func modifiersHeld() -> Bool {
        modifiersHeld(CGEventSource.flagsState(.combinedSessionState),
                      fnDown: CGEventSource.keyState(.combinedSessionState, key: 63)) // kVK_Function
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
        guard var saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if saved["strips"] == nil { // from when there was only one strip
            saved["strips"] = [["edge": saved["edge"] ?? "bottom", "target": saved["target"] ?? "volume",
                                "size": saved["zoneSize"] ?? 0.25]]
        }
        guard
              let base = try? JSONEncoder().encode(Config()),
              let defaults = try? JSONSerialization.jsonObject(with: base) as? [String: Any],
              let merged = try? JSONSerialization.data(withJSONObject: defaults.merging(saved) { $1 })
        else { return nil }
        return try? JSONDecoder().decode(Config.self, from: merged)
    }
}

extension Config {
    public static let sizeRange = 0.1...0.6

    public func strip(on edge: PadEdge) -> Strip? { strips.first { $0.edge == edge } }
    public func uses(_ target: SliderTarget) -> Bool { strips.contains { $0.target == target } }
    /// Whether any strip shows this app's bar whatever the volume bar style is.
    var usesOwnBar: Bool { strips.contains { $0.target != .volume } }

    /// The strip under a finger. Where two overlap in a corner, the corner is split
    /// diagonally between them.
    public func strip(at touch: Touch) -> Strip? {
        strips.map { ($0, $0.edge.distance(x: touch.x, y: touch.y) / $0.size) }
            .filter { $0.1 <= 1 }
            .min { $0.1 < $1.1 }?.0
    }

    /// Strips on opposite edges must not run into each other.
    public func maxSize(on edge: PadEdge) -> Double {
        min(Self.sizeRange.upperBound, 1 - (strip(on: edge.opposite)?.size ?? 0))
    }

    /// Adds a strip on a free edge, for something no other strip controls yet if possible.
    public mutating func add(on edge: PadEdge) {
        guard strip(on: edge) == nil else { return }
        let target = SliderTarget.allCases.first { !uses($0) } ?? .volume
        strips.append(Strip(edge: edge, target: target, size: min(0.25, maxSize(on: edge))))
    }

    public mutating func remove(on edge: PadEdge) {
        if strips.count > 1 { strips.removeAll { $0.edge == edge } }
    }

    /// Moves a strip to another edge, trading places with a strip already there.
    public mutating func move(from: PadEdge, to: PadEdge) {
        for i in strips.indices {
            if strips[i].edge == from { strips[i].edge = to } else if strips[i].edge == to { strips[i].edge = from }
        }
        for i in strips.indices { strips[i].size = min(strips[i].size, maxSize(on: strips[i].edge)) }
    }
}

extension PadEdge {
    var opposite: PadEdge {
        switch self {
        case .bottom: return .top
        case .top: return .bottom
        case .left: return .right
        case .right: return .left
        }
    }

    /// Distance from this edge, with 0,0 at the bottom left of the pad.
    func distance(x: Double, y: Double) -> Double {
        switch self {
        case .bottom: return y
        case .top: return 1 - y
        case .left: return x
        case .right: return 1 - x
        }
    }
}
