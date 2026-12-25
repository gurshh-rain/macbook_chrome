import SwiftUI

// The clear lens look, and the way of getting it in a window that never has the keyboard,
// follow the "Prism" background of Isle by Matthew Hamilton (MIT, see THIRD-PARTY-NOTICES.md):
// https://github.com/matthewhamilton3141/isle

/// The surface behind the on-screen bar: dark Liquid Glass, or a blur before macOS 26.
struct GlassSurface: View {
    let shape: RoundedRectangle
    let look: HUDGlass

    var body: some View {
        if #available(macOS 26.0, *) {
            ZStack {
                Color.clear.glassEffect(look == .clear ? .clear : .regular, in: shape)
                // Tinting the glass itself turns it gray, so the shade goes on top.
                shape.fill(.black.opacity(look == .clear ? 0.08 : 0.25))
                if look == .clear {
                    // A little more shade behind the text, leaving a bright rim of bare glass.
                    shape.inset(by: 10).fill(.black.opacity(0.14)).blur(radius: 6)
                }
            }
        } else {
            shape.fill(.regularMaterial)
        }
    }
}

/// A see-through, click-through window whose Liquid Glass can act as a lens.
///
/// The system only draws the full lens in a window that looks key. This one takes on that
/// look by calling `becomeKey()` on itself, without being made key: it cannot become key
/// and gets no events, so the keyboard stays where it was. It must not be a non-activating
/// panel, for which `becomeKey()` really does take the keyboard.
final class GlassWindow: NSWindow {
    var lensed = false {
        didSet {
            guard lensed != oldValue else { return }
            if lensed { raiseLens() } else { super.resignKey() }
        }
    }
    private var ask = 0

    init(size: CGSize) {
        super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false // the glass has its own
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Needed whenever the window comes on screen. The look doesn't hold when taken in the
    /// same turn of the run loop, so it is taken in the next one and again shortly after.
    func raiseLens() {
        guard lensed else { return }
        ask += 1
        let current = ask
        for delay in [0, 0.1, 0.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.ask == current, self.lensed, self.isVisible else { return }
                self.takeKeyLook()
            }
        }
    }

    private func takeKeyLook() {
        super.resignKey()
        super.becomeKey()
    }

    override func resignKey() {
        if lensed { raiseLens() } else { super.resignKey() }
    }

    /// AppKit's private handler for the window server taking the key look back, which it
    /// does when another app has the keyboard. If a future macOS renames it, the glass
    /// just looks frosted.
    @objc(_handleResignKeyAppearanceEvent)
    func handleResignKeyAppearanceEvent() {
        guard !lensed else { return }
        let selector = #selector(handleResignKeyAppearanceEvent)
        guard NSWindow.instancesRespond(to: selector),
              let original = class_getMethodImplementation(NSWindow.self, selector) else { return }
        unsafeBitCast(original, to: (@convention(c) (AnyObject, Selector) -> Void).self)(self, selector)
    }
}

extension View {
    /// Dark edges that keep white text and marks readable over anything bright.
    func legibleOnGlass() -> some View {
        shadow(color: .black.opacity(0.45), radius: 1).shadow(color: .black.opacity(0.3), radius: 4)
    }
}
