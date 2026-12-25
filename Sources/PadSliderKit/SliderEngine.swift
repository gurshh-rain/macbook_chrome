/// One finger on the pad. Coordinates are 0...1 with the origin at the bottom left.
public struct Touch {
    public var id: Int32
    public var x: Double
    public var y: Double
    public init(id: Int32, x: Double, y: Double) { self.id = id; self.x = x; self.y = y }
}

public enum SliderEvent: Equatable {
    case began
    case changed(Double)
    case ended
}

/// Turns touch frames into slider events. No hardware or system calls in here.
public struct SliderEngine {
    private var wasHeld = false
    private var seen: Set<Int32> = []
    private var eligible: [Int32: Strip] = [:]
    /// The strip of the current slide, or of the last one.
    public private(set) var strip = Strip()
    private var activeID: Int32?
    private var lastPosition = 0.0
    public private(set) var value = 0.0
    private var beganAt = 0.0
    private var startPosition = 0.0
    private var farthest = 0.0 // from startPosition, in pad widths
    private var recent: [(time: Double, position: Double)] = []
    /// Relative movement since the slide began, not clamped. Kept after it ends.
    public private(set) var travel = 0.0

    public init() {}
    public var isActive: Bool { activeID != nil }

    public mutating func process(touches: [Touch], held: Bool, config: Config, time: Double = 0,
                                 startValue: (SliderTarget) -> Double) -> [SliderEvent] {
        defer { wasHeld = held; seen = Set(touches.map(\.id)) }

        guard held else {
            eligible = [:]
            return end()
        }

        // A finger counts if it is in the strip when it lands, or when the key goes down.
        // Fingers that merely wander into the strip do not.
        eligible = eligible.filter { id, _ in touches.contains { $0.id == id } }
        for t in touches where !wasHeld || !seen.contains(t.id) {
            if let strip = config.strip(at: t) { eligible[t.id] = strip }
        }

        if let id = activeID {
            guard let t = touches.first(where: { $0.id == id }) else { return end() }
            record(position(t, config), time)
            return move(to: position(t, config), config)
        }

        // Single finger only, so modifier + two-finger scroll keeps working.
        guard touches.count == 1, let t = touches.first, let landed = eligible[t.id] else { return [] }
        strip = landed
        activeID = t.id
        lastPosition = position(t, config)
        value = startValue(strip.target)
        travel = 0
        beganAt = time
        startPosition = lastPosition
        farthest = 0
        recent = []
        record(lastPosition, time)
        if config.mode == .absolute {
            value = Self.absolute(lastPosition)
            return [.began, .changed(value)]
        }
        return [.began]
    }

    private mutating func record(_ position: Double, _ time: Double) {
        farthest = max(farthest, abs(position - startPosition))
        recent.append((time, position))
        recent.removeAll { time - $0.time > 0.08 }
    }

    /// Whether the slide that ended at `time` was just a quick tap in one spot.
    public func isTap(at time: Double) -> Bool { time - beganAt < 0.3 && farthest < 0.015 }

    /// How fast the value was changing just before `time`, per second. Zero if the finger
    /// had come to rest.
    public func velocity(at time: Double, config: Config) -> Double {
        guard let first = recent.first, let last = recent.last,
              last.time - first.time > 0.01, time - last.time < 0.1 else { return 0 }
        let scale = config.mode == .absolute ? 1 / 0.88 : config.sensitivity
        return (last.position - first.position) / (last.time - first.time) * scale
    }

    /// Supplies the real starting value when it only became known after the slide began.
    /// Movement made in the meantime is kept.
    public mutating func rebase(from start: Double, config: Config) -> Double {
        if config.mode == .relative { value = min(1, max(0, start + travel)) }
        return value
    }

    /// Whether a slide that began `start` seconds into a song keeps pulling back past its
    /// beginning. Sliding forward again takes it back.
    public func pullsBeforeStart(from start: Double, config: Config) -> Bool {
        // The song plays on between two slides, so its first seconds count as the beginning.
        config.mode == .relative && start <= 3 && value <= 0 && travel <= -0.06 * config.sensitivity
    }

    public mutating func end() -> [SliderEvent] {
        guard activeID != nil else { return [] }
        activeID = nil
        return [.ended]
    }

    private mutating func move(to p: Double, _ config: Config) -> [SliderEvent] {
        guard p != lastPosition else { return [] }
        travel += (p - lastPosition) * config.sensitivity
        let new = config.mode == .absolute
            ? Self.absolute(p)
            : min(1, max(0, value + (p - lastPosition) * config.sensitivity))
        lastPosition = p
        guard new != value else { return [] }
        value = new
        return [.changed(new)]
    }

    private func position(_ t: Touch, _ c: Config) -> Double {
        let p = strip.edge.isHorizontal ? t.x : t.y
        return c.inverted ? 1 - p : p
    }

    /// Small margins at each end so 0% and 100% are easy to reach.
    static func absolute(_ p: Double) -> Double { min(1, max(0, (p - 0.06) / 0.88)) }
}
