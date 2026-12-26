import AppKit

/// Turns finger movement into single frames of video.
public struct FrameStepper {
    /// For a swipe across the whole pad, at normal sensitivity.
    static let framesPerSwipe = 60.0
    /// Editors fall behind when keys come faster than about 60 a second.
    private static let interval = 0.015

    /// Steps made so far: forward minus back.
    public private(set) var frames = 0
    private var last = -Double.infinity

    public init() {}

    /// Returns 1 or -1 when it is time for a step that way, otherwise 0. A finger that was too
    /// fast is caught up with while it rests on the pad.
    public mutating func step(travel: Double, time: Double) -> Int {
        let ahead = travel * Self.framesPerSwipe - Double(frames)
        // A whole frame either way, so a trembling finger doesn't go back and forth.
        // The tiny allowance is for rounding.
        guard abs(ahead) > 1 - 1e-6, time - last >= Self.interval else { return 0 }
        last = time
        let step = ahead > 0 ? 1 : -1
        frames += step
        return step
    }
}

/// The video editor in front. Its playhead is moved with the arrow keys, which step one frame
/// in all of these unless their shortcuts were changed.
struct VideoEditor {
    /// How the bundle identifiers start. Some go on with a version or an edition.
    private static let known = [
        "com.apple.finalcut", "com.apple.imovieapp", "com.apple.quicktimeplayerx",
        "com.adobe.premierepro", "com.blackmagic-design.davinciresolve", "com.lemon.lvoverseas", // CapCut
    ]

    private let app: NSRunningApplication
    var name: String { app.localizedName ?? "Video editor" }

    static func isKnown(_ bundleID: String) -> Bool { known.contains { bundleID.lowercased().hasPrefix($0) } }

    static func inFront() -> VideoEditor? {
        guard let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier, isKnown(id) else { return nil }
        return VideoEditor(app: app)
    }

    /// Presses the right or left arrow key. False if the editor is no longer in front.
    func step(forward: Bool) -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { return false }
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: forward ? 124 : 123, keyDown: down)
            event?.flags = [.maskSecondaryFn, .maskNumericPad] // what real arrow keys have, and not the hold key
            // Straight to the editor. Sent through the system, the flags would replace those of the
            // keys really held, and it would look as if the hold key had been let go.
            event?.postToPid(app.processIdentifier)
        }
        return true
    }
}
