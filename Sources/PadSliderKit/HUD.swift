import SwiftUI

enum HUDContent: Equatable {
    case volume(Double)
    case media(icon: String, name: String, subtitle: String, position: Double, duration: Double)
    case message(String, icon: String)

    static let noVolume = HUDContent.message("This output has no volume control",
                                             icon: "speaker.badge.exclamationmark.fill")
}

final class HUDModel: ObservableObject {
    @Published var content = HUDContent.volume(0)
    @Published var tint = Color.accentColor
    @Published var artwork: NSImage?
    @Published var badge: String? // symbol shown over the cover
}

struct HUDView: View {
    @ObservedObject var model: HUDModel

    static func size(for content: HUDContent) -> CGSize {
        if case .media = content { return CGSize(width: 340, height: 80) }
        return CGSize(width: 300, height: 56)
    }

    var body: some View {
        let size = Self.size(for: model.content)
        let shape = RoundedRectangle(cornerRadius: size.height > 60 ? 20 : size.height / 2, style: .continuous)
        Group {
            switch model.content {
            case .volume(let v): volume(v)
            case .media(let icon, let name, let subtitle, let position, let duration):
                media(icon, name, subtitle, position, duration)
            case .message(let text, let icon): message(text, icon)
            }
        }
        .frame(width: size.width, height: size.height)
        .background(.regularMaterial, in: shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.1)))
    }

    private func volume(_ v: Double) -> some View {
        HStack(spacing: 12) {
            Image(systemName: v < 0.005 ? "speaker.slash.fill" : v < 0.34 ? "speaker.wave.1.fill"
                : v < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill")
                .font(.system(size: 17, weight: .medium)).frame(width: 26)
            bar(v)
            Text("\(Int((v * 100).rounded()))").font(.system(size: 14, weight: .semibold)).monospacedDigit()
                .frame(width: 30, alignment: .trailing)
        }
        .padding(.horizontal, 18)
    }

    private func media(_ icon: String, _ name: String, _ subtitle: String,
                       _ position: Double, _ duration: Double) -> some View {
        HStack(spacing: 12) {
            cover(icon)
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                HStack(spacing: 8) {
                    Text(Self.time(position)).foregroundStyle(.primary)
                    bar(duration > 0 ? position / duration : 0)
                    Text(Self.time(duration)).foregroundStyle(.secondary)
                }
                .font(.system(size: 11, weight: .medium)).monospacedDigit()
            }
            .frame(height: 54)
        }
        .padding(.leading, 12)
        .padding(.trailing, 16)
    }

    private func cover(_ icon: String) -> some View {
        ZStack {
            if let artwork = model.artwork {
                Image(nsImage: artwork).resizable().scaledToFill()
                if model.badge != nil { Color.black.opacity(0.5) }
            } else {
                Rectangle().fill(.primary.opacity(0.1))
            }
            if let symbol = model.badge ?? (model.artwork == nil ? icon : nil) {
                Image(systemName: symbol).font(.system(size: 22))
                    .foregroundStyle(model.artwork == nil ? Color.primary : .white)
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func message(_ text: String, _ icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 17, weight: .medium)).frame(width: 26)
            Text(text).font(.system(size: 12)).lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
    }

    private func bar(_ v: Double) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.15))
                Capsule().fill(model.tint).frame(width: max(6, g.size.width * min(1, v)))
            }
        }
        .frame(height: 6)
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
        let p = NSPanel(contentRect: CGRect(origin: .zero, size: HUDView.size(for: model.content)),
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

    func show(_ content: HUDContent, badge: String? = nil, config: Config) {
        hideWork?.cancel()
        model.content = content
        model.badge = badge
        model.tint = Color(hex: config.tintHex)
        let size = HUDView.size(for: content)
        if panel.frame.size != size {
            panel.setContentSize(size)
            panel.invalidateShadow()
        }
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main {
            let f = screen.visibleFrame
            let y: CGFloat
            switch config.hudPosition {
            case .top: y = f.maxY - size.height - 24
            case .center: y = f.midY - size.height / 2
            case .bottom: y = f.minY + 48
            }
            panel.setFrameOrigin(CGPoint(x: f.midX - size.width / 2, y: y))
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
