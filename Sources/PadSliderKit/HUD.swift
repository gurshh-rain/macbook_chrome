import SwiftUI

enum HUDContent: Equatable {
    case volume(Double)
    case media(icon: String, name: String, position: Double, duration: Double)
    case message(String, icon: String)

    static let noVolume = HUDContent.message("This output has no volume control",
                                             icon: "speaker.badge.exclamationmark.fill")
}

final class HUDModel: ObservableObject {
    @Published var content = HUDContent.volume(0)
    @Published var tint = Color.accentColor
    @Published var artwork: NSImage?
}

struct HUDView: View {
    static let size = CGSize(width: 300, height: 56)
    @ObservedObject var model: HUDModel

    private var icon: String {
        switch model.content {
        case .message(_, let icon): return icon
        case .media(let icon, _, _, _): return icon
        case .volume(let v) where v < 0.005: return "speaker.slash.fill"
        case .volume(let v) where v < 0.34: return "speaker.wave.1.fill"
        case .volume(let v) where v < 0.67: return "speaker.wave.2.fill"
        case .volume: return "speaker.wave.3.fill"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            if case .media = model.content, let artwork = model.artwork {
                Image(nsImage: artwork).resizable().scaledToFill()
                    .frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                Image(systemName: icon).font(.system(size: 17, weight: .medium)).frame(width: 26)
            }
            switch model.content {
            case .volume(let v):
                bar(v)
                Text("\(Int((v * 100).rounded()))")
                    .font(.system(size: 14, weight: .semibold)).monospacedDigit()
                    .frame(width: 30, alignment: .trailing)
            case .media(_, let name, let position, let duration):
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 8)
                        Text("\(Self.time(position)) / \(Self.time(duration))")
                            .font(.system(size: 12, weight: .semibold)).monospacedDigit().fixedSize()
                    }
                    bar(duration > 0 ? position / duration : 0)
                }
            case .message(let text, _):
                Text(text).font(.system(size: 12)).lineLimit(2)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 18)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(.regularMaterial, in: Capsule())
    }

    private func bar(_ v: Double) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.15))
                Capsule().fill(model.tint).frame(width: max(8, g.size.width * v))
            }
        }
        .frame(height: 8)
    }

    static func time(_ seconds: Double) -> String {
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}

final class HUD {
    private let model = HUDModel()
    private var hideWork: DispatchWorkItem?
    private lazy var panel: NSPanel = {
        let p = NSPanel(contentRect: CGRect(origin: .zero, size: HUDView.size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.level = .screenSaver
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.contentView = NSHostingView(rootView: HUDView(model: model))
        return p
    }()

    func show(_ content: HUDContent, config: Config) {
        hideWork?.cancel()
        model.content = content
        model.tint = Color(hex: config.tintHex)
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main {
            let f = screen.visibleFrame
            let y: CGFloat
            switch config.hudPosition {
            case .top: y = f.maxY - HUDView.size.height - 24
            case .center: y = f.midY - HUDView.size.height / 2
            case .bottom: y = f.minY + 48
            }
            panel.setFrameOrigin(CGPoint(x: f.midX - HUDView.size.width / 2, y: y))
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()
    }

    func setArtwork(_ image: NSImage?) { model.artwork = image }

    func hide(after delay: TimeInterval) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup { $0.duration = 0.2; self.panel.animator().alphaValue = 0 }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

extension Color {
    init(hex: String) {
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0x0A84FF
        self.init(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255,
                  blue: Double(v & 255) / 255)
    }

    var hex: String? {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        let parts = [c.redComponent, c.greenComponent, c.blueComponent].map { Int((min(1, max(0, $0)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", parts[0], parts[1], parts[2])
    }
}
