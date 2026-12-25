import AppKit

/// Brightness of the screen and of the keyboard's backlight. macOS has no public way to
/// change either, so this looks up Apple's private frameworks and does nothing without them.
public enum Brightness {
    /// nil when there is nothing to adjust, such as a monitor with only its own buttons.
    public static func get(_ target: SliderTarget) -> Double? {
        if target == .keyboard { return keyboard?.get() }
        recent = nil // the cursor may be on another screen now
        return currentDisplay().flatMap(read)
    }

    @discardableResult
    public static func set(_ target: SliderTarget, _ value: Double) -> Bool {
        let v = min(1, max(0, value))
        if target == .keyboard { return keyboard?.set(Float(v)) ?? false }
        // At 0 the screen goes completely black. Stop where it can still be read.
        guard let display = currentDisplay(), let setDisplay else { return false }
        return setDisplay(display, Float(max(1.0 / 64, v))) == 0
    }

    // MARK: Screen

    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private static let displayServices = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private static let getDisplay = dlsym(displayServices, "DisplayServicesGetBrightness").map { unsafeBitCast($0, to: Get.self) }
    private static let setDisplay = dlsym(displayServices, "DisplayServicesSetBrightness").map { unsafeBitCast($0, to: Set.self) }

    private static func read(_ display: CGDirectDisplayID) -> Double? {
        var v = Float(0)
        guard let getDisplay, getDisplay(display, &v) == 0 else { return nil }
        return Double(v)
    }

    /// Finding the screen is slow, so a slide keeps the one it began on.
    private static var recent: (display: CGDirectDisplayID, used: Double)?

    private static func currentDisplay() -> CGDirectDisplayID? {
        let now = ProcessInfo.processInfo.systemUptime
        if let recent, now - recent.used < 1 {
            self.recent?.used = now
            return recent.display
        }
        recent = display.map { ($0, now) }
        return recent?.display
    }

    /// The screen the cursor is on if it can be adjusted, otherwise the first one that can.
    private static var display: CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count = UInt32(0)
        if let cursor = CGEvent(source: nil)?.location,
           CGGetDisplaysWithPoint(cursor, 1, &ids, &count) == .success, count > 0, read(ids[0]) != nil { return ids[0] }
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).first { read($0) != nil }
    }

    // MARK: Keyboard

    private static let keyboard = Keyboard()

    private final class Keyboard {
        private typealias Get = @convention(c) (AnyObject, Selector, UInt64) -> Float
        private typealias Set = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool
        private let client: NSObject
        private let getter = NSSelectorFromString("brightnessForKeyboard:")
        private let setter = NSSelectorFromString("setBrightness:forKeyboard:")
        private let list = NSSelectorFromString("copyKeyboardBacklightIDs")

        init?() {
            dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW)
            guard let type = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else { return nil }
            client = type.init()
            guard [getter, setter, list].allSatisfy(client.responds) else { return nil }
        }

        private var id: UInt64? {
            (client.perform(list)?.takeRetainedValue() as? [NSNumber])?.first?.uint64Value
        }

        func get() -> Double? {
            id.map { Double(unsafeBitCast(client.method(for: getter), to: Get.self)(client, getter, $0)) }
        }

        func set(_ v: Float) -> Bool {
            id.map { unsafeBitCast(client.method(for: setter), to: Set.self)(client, setter, v, $0) } ?? false
        }
    }
}
