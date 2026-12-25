import AppKit

/// Holds the cursor still, and optionally swallows clicks, while sliding.
final class PointerGuard {
    private var anchor: CGPoint?
    private var tap: CFMachPort?
    private var swallowed: Set<Int64> = []

    static var canBlockClicks: Bool { AXIsProcessTrusted() }

    static func requestAccess() {
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    func begin(freeze: Bool, blockClicks: Bool) {
        if freeze {
            anchor = CGEvent(source: nil)?.location
            CGAssociateMouseAndMouseCursorPosition(0)
        }
        if blockClicks, Self.canBlockClicks {
            if tap == nil { tap = makeTap() }
            swallowed = []
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        }
    }

    /// Puts the cursor back if the system moved it anyway.
    func hold() {
        guard let anchor, let now = CGEvent(source: nil)?.location else { return }
        if hypot(now.x - anchor.x, now.y - anchor.y) > 0.5 { CGWarpMouseCursorPosition(anchor) }
    }

    func end() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        guard anchor != nil else { return }
        hold()
        anchor = nil
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    private func makeTap() -> CFMachPort? {
        let types: [CGEventType] = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1.rawValue)) }
        let port = CGEvent.tapCreate(
            tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, info in
                let me = Unmanaged<PointerGuard>.fromOpaque(info!).takeUnretainedValue()
                let button = event.getIntegerValueField(.mouseEventButtonNumber)
                switch type {
                case .leftMouseDown, .rightMouseDown:
                    me.swallowed.insert(button)
                    return nil
                case .leftMouseUp, .rightMouseUp:
                    // Only eat the release if we ate the press, or a drag would get stuck.
                    return me.swallowed.remove(button) != nil ? nil : Unmanaged.passUnretained(event)
                default:
                    return Unmanaged.passUnretained(event)
                }
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        if let port {
            CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        }
        return port
    }
}
