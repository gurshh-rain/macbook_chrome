import Foundation

/// Raw touches via Apple's private MultitouchSupport framework. There is no public
/// API for reading the trackpad while another app is in front.
public final class Trackpad {
    /// Called on a framework thread. The Int identifies the device. Reading the touches is
    /// left to the handler, since most frames are plain pointing and need no work at all.
    public typealias Handler = (Int, () -> [Touch]) -> Void

    // Byte layout of one contact record (96 bytes, 64-bit systems).
    private enum Layout {
        static let stride = 96, id = 16, state = 20, x = 32, y = 36
    }

    private typealias Device = UnsafeMutableRawPointer
    private typealias Callback = @convention(c) (Device?, UnsafeRawPointer?, Int32, Double, Int32) -> Int32
    private typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
    private typealias Register = @convention(c) (Device, Callback) -> Void
    private typealias Start = @convention(c) (Device, Int32) -> Int32
    private typealias Stop = @convention(c) (Device) -> Int32
    private typealias IsBuiltIn = @convention(c) (Device) -> Bool

    private typealias GetDeviceID = @convention(c) (Device, UnsafeMutablePointer<UInt64>) -> Int32
    private typealias CreateActuator = @convention(c) (UInt64) -> Unmanaged<CFTypeRef>?
    private typealias OpenActuator = @convention(c) (CFTypeRef) -> Int32
    private typealias Actuate = @convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> Int32

    private static let library = dlopen(
        "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW)

    private static func function<T>(_ name: String, _: T.Type) -> T? {
        dlsym(library, name).map { unsafeBitCast($0, to: T.self) }
    }

    // The C callback carries no context pointer, so the handler has to be static.
    // It is set once, before any device starts.
    private static var handler: Handler?
    private static let callback: Callback = { device, data, count, _, _ in
        guard let device else { return 0 }
        Trackpad.handler?(Int(bitPattern: device)) { Trackpad.touches(data, Int(count)) }
        return 0
    }

    private static func touches(_ data: UnsafeRawPointer?, _ count: Int) -> [Touch] {
        guard let data else { return [] }
        return (0..<count).compactMap { i in
            let p = data + i * Layout.stride
            let state = p.load(fromByteOffset: Layout.state, as: Int32.self)
            guard state == 3 || state == 4 else { return nil } // landing or touching, not hovering
            return Touch(id: p.load(fromByteOffset: Layout.id, as: Int32.self),
                         x: Double(p.load(fromByteOffset: Layout.x, as: Float.self)),
                         y: Double(p.load(fromByteOffset: Layout.y, as: Float.self)))
        }
    }

    private var running: [Device] = []
    private var actuators: [Int: CFTypeRef] = [:]
    // Device references are kept alive on purpose: releasing one while the framework
    // is delivering a frame can crash.
    private var retained: [CFArray] = []

    public init(handler: @escaping Handler) { Self.handler = handler }

    /// Starts (or restarts) listening. Returns the number of devices running.
    @discardableResult
    public func start(includeExternal: Bool) -> Int {
        stop()
        guard let list = Self.function("MTDeviceCreateList", CreateList.self),
              let register = Self.function("MTRegisterContactFrameCallback", Register.self),
              let start = Self.function("MTDeviceStart", Start.self),
              let builtIn = Self.function("MTDeviceIsBuiltIn", IsBuiltIn.self),
              let devices = list()?.takeRetainedValue() else { return 0 }
        retained.append(devices)
        for i in 0..<CFArrayGetCount(devices) {
            guard let raw = CFArrayGetValueAtIndex(devices, i) else { continue }
            let device = Device(mutating: raw)
            guard includeExternal || builtIn(device) else { continue }
            register(device, Self.callback)
            if start(device, 0) == 0 { running.append(device) }
        }
        return running.count
    }

    /// Plays one haptic tick, on the given device or the first one running.
    /// Returns false if the device has no usable haptic engine.
    @discardableResult
    public func tick(_ strength: HapticStrength, device: Int? = nil) -> Bool {
        guard let device = device ?? running.first.map({ Int(bitPattern: $0) }),
              // The device may have gone since its last touch; asking about it would crash.
              running.contains(where: { Int(bitPattern: $0) == device }),
              let actuate = Self.function("MTActuatorActuate", Actuate.self) else { return false }
        if actuators[device] == nil { actuators[device] = openActuator(device) }
        guard let actuator = actuators[device] else { return false }
        if actuate(actuator, strength.actuationID, 0, 0, 0) == 0 { return true }
        closeActuator(device) // reopened on the next tick
        return false
    }

    private func openActuator(_ device: Int) -> CFTypeRef? {
        var id: UInt64 = 0
        guard let pointer = Device(bitPattern: device),
              let getID = Self.function("MTDeviceGetDeviceID", GetDeviceID.self),
              let create = Self.function("MTActuatorCreateFromDeviceID", CreateActuator.self),
              let open = Self.function("MTActuatorOpen", OpenActuator.self),
              getID(pointer, &id) == 0,
              let actuator = create(id)?.takeRetainedValue(),
              open(actuator) == 0 else { return nil }
        return actuator
    }

    private func closeActuator(_ device: Int) {
        guard let actuator = actuators.removeValue(forKey: device) else { return }
        _ = Self.function("MTActuatorClose", OpenActuator.self)?(actuator)
    }

    public func stop() {
        Array(actuators.keys).forEach(closeActuator)
        let unregister = Self.function("MTUnregisterContactFrameCallback", Register.self)
        let stop = Self.function("MTDeviceStop", Stop.self)
        for device in running {
            unregister?(device, Self.callback)
            _ = stop?(device)
        }
        running = []
    }
}
