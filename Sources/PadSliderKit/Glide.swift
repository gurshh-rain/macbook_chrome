import Foundation

/// Carries a value on after a flick, slowing smoothly to a stop.
public struct Glide {
    /// Slower than this at lift-off (pad widths per second) is a normal stop, not a flick.
    static let minimumVelocity = 0.4
    static let maximumVelocity = 4.0
    private static let stopVelocity = 0.02
    private static let baseTime = 0.3 // seconds; total distance = velocity × time

    public private(set) var value: Double
    private var velocity: Double
    private let time: Double

    /// nil if the finger was not moving fast enough to glide.
    public init?(value: Double, velocity: Double, config: Config) {
        guard config.glide, abs(velocity) >= Self.minimumVelocity else { return nil }
        self.value = value
        self.velocity = min(Self.maximumVelocity, max(-Self.maximumVelocity, velocity))
        time = Self.baseTime * config.glideAmount
    }

    /// Advances by `dt` seconds. Returns false once it has stopped.
    public mutating func step(_ dt: Double) -> Bool {
        let decay = exp(-dt / time)
        let next = value + velocity * time * (1 - decay)
        velocity *= decay
        value = min(1, max(0, next))
        return value == next && abs(velocity) > Self.stopVelocity
    }
}
