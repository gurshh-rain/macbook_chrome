import AppKit

/// Changes the volume so that the macOS volume bar appears and follows along. The bar
/// only reacts to volume-key steps, and those are slow on some outputs (about 40 ms each
/// over Bluetooth). So this sets the volume directly to one step short of the target and
/// sends a single key step for the rest, waiting for each to land before the next.
/// Sending key events needs Accessibility permission. Main thread only.
public final class NativeVolume {
    /// ⇧⌥ + volume key moves 1/64 of the range.
    static let steps = 64
    private var target = 0
    private var inFlight: (level: Int, sent: Date)?
    private var deadline = Date()
    private var timer: Timer?

    public init() {}
    public static var isAvailable: Bool { AXIsProcessTrusted() }

    /// Starts from the current volume and brings up the bar.
    public func begin(volume: Double) {
        target = Self.level(volume)
        step(up: target > 0)
        run()
    }

    public func move(to volume: Double) {
        let new = Self.level(volume)
        guard new != target else { return }
        target = new
        run()
        pump()
    }

    /// Keeps going after the slide ends until the volume has arrived, or gives up.
    private func run() {
        deadline = Date().addingTimeInterval(1)
        guard timer == nil else { return }
        let t = Timer(timeInterval: 0.015, repeats: true) { [weak self] _ in self?.pump() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func pump() {
        guard Date() < deadline, let now = SystemVolume.get().map(Self.level) else {
            return finish()
        }
        if let f = inFlight, now != f.level, Date().timeIntervalSince(f.sent) < 0.2 { return }
        if now != target { return step(up: target > now) }
        // Arrived. Stop once the last step has surely landed, so that volume changes made
        // elsewhere (the volume keys, say) are left alone.
        if let f = inFlight, Date().timeIntervalSince(f.sent) < 0.12 { return }
        finish()
    }

    private func finish() {
        timer?.invalidate()
        timer = nil
        inFlight = nil
    }

    private func step(up: Bool) {
        let before = up ? target - 1 : target + 1
        if (0...Self.steps).contains(before), SystemVolume.get().map(Self.level) != before {
            SystemVolume.set(Double(before) / Double(Self.steps))
        }
        press(up: up)
        inFlight = (target, Date())
    }

    private static func level(_ v: Double) -> Int { Int((min(1, max(0, v)) * Double(steps)).rounded()) }

    private func press(up: Bool) {
        let key = up ? 0 : 1 // NX_KEYTYPE_SOUND_UP / NX_KEYTYPE_SOUND_DOWN
        let fine = NSEvent.ModifierFlags([.shift, .option]).rawValue
        for state in [0xA, 0xB] { // key down, key up
            NSEvent.otherEvent(with: .systemDefined, location: .zero,
                               modifierFlags: .init(rawValue: fine | UInt(state << 8)),
                               timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                               data1: key << 16 | state << 8, data2: -1)?
                .cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
