import AppKit

/// Notices two quick taps with one finger on the part of the pad no strip covers.
public struct DoubleTap {
    private var finger: (id: Int32, start: Touch, time: Double)?
    private var first: (at: Touch, time: Double)?
    private var ignoring = false // until every finger is up
    /// The second tap has begun but isn't finished.
    public private(set) var isSecond = false

    public init() {}

    /// Returns true when the second tap is complete.
    public mutating func process(touches: [Touch], held: Bool, config: Config, time: Double) -> Bool {
        guard held, touches.count < 2, config.doubleTap != .off else { return reset(ignoring: !touches.isEmpty) }
        guard let touch = touches.first else {
            ignoring = false
            guard let tap = finger else { return false }
            finger = nil
            guard time - tap.time < 0.3 else { return reset(ignoring: false) }
            if isSecond { _ = reset(ignoring: false); return true }
            first = (tap.start, time)
            return false
        }
        if ignoring { return false }
        if let tap = finger {
            if tap.id != touch.id || Self.distance(tap.start, touch) > 0.03 { return reset(ignoring: true) }
        } else {
            guard config.strip(at: touch) == nil else { return reset(ignoring: true) }
            finger = (touch.id, touch, time)
            isSecond = first.map { time - $0.time < 0.35 && Self.distance($0.at, touch) < 0.2 } ?? false
        }
        return false
    }

    private mutating func reset(ignoring: Bool) -> Bool {
        (finger, first, isSecond, self.ignoring) = (nil, nil, false, ignoring)
        return false
    }

    private static func distance(_ a: Touch, _ b: Touch) -> Double { hypot(a.x - b.x, a.y - b.y) }
}

/// Presses the Mac's own screenshot shortcut, so the usual thumbnail, sound and save
/// location apply, and this app never needs permission to record the screen.
public enum Screenshot {
    public enum Problem { case notAllowed, turnedOff }

    /// The key and modifiers set for it in Keyboard settings, or nil if it is turned off.
    /// `saved` holds only the shortcuts that were ever changed.
    public static func shortcut(for action: DoubleTapAction, saved: [String: Any]?) -> (key: CGKeyCode, flags: CGEventFlags)? {
        let (id, key): (String, CGKeyCode)
        switch action {
        case .off: return nil
        case .screen: (id, key) = ("28", 20) // ⇧⌘3
        case .area: (id, key) = ("30", 21) // ⇧⌘4
        case .options: (id, key) = ("184", 23) // ⇧⌘5
        }
        guard let entry = saved?[id] as? [String: Any] else { return (key, [.maskShift, .maskCommand]) }
        guard entry["enabled"] as? Bool ?? true else { return nil }
        guard let p = (entry["value"] as? [String: Any])?["parameters"] as? [Int], p.count == 3, (0..<128).contains(p[1])
        else { return (key, [.maskShift, .maskCommand]) }
        return (CGKeyCode(p[1]), CGEventFlags(rawValue: UInt64(p[2])))
    }

    static func take(_ action: DoubleTapAction) -> Problem? {
        guard AXIsProcessTrusted() else { return .notAllowed }
        let saved = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys")
        guard let shortcut = shortcut(for: action, saved: saved) else { return .turnedOff }
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: shortcut.key, keyDown: down)
            event?.flags = shortcut.flags // and not the key being held for this app
            event?.post(tap: .cghidEventTap)
        }
        return nil
    }
}
