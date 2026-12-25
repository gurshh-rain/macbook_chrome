import SwiftUI

enum HUDContent: Equatable {
    case level(SliderTarget, Double) // volume or brightness
    case media(icon: String, name: String, subtitle: String, position: Double, duration: Double)
    case message(String, icon: String)
    case diff(DiffStep, index: Int, count: Int)
    case clip(Clip, index: Int, count: Int, isCurrent: Bool)

    static func unavailable(_ target: SliderTarget) -> HUDContent {
        switch target {
        case .screen: return .message("This screen’s brightness can’t be changed", icon: "sun.max.trianglebadge.exclamationmark.fill")
        case .keyboard: return .message("No keyboard backlight found", icon: "keyboard")
        default: return .message("This output has no volume control", icon: "speaker.badge.exclamationmark.fill")
        }
    }
}

extension HUDContent {
    /// Whether both would be drawn the same: the same numbers, and bars less than a pixel apart.
    func looksLike(_ other: HUDContent) -> Bool {
        func bar(_ v: Double) -> Int { Int((v * 400).rounded()) }
        switch (self, other) {
        case let (.level(t1, v1), .level(t2, v2)):
            return t1 == t2 && bar(v1) == bar(v2) && Int((v1 * 100).rounded()) == Int((v2 * 100).rounded())
                && (v1 < 0.005) == (v2 < 0.005) && (v1 < 0.34) == (v2 < 0.34)
                && (v1 < 0.5) == (v2 < 0.5) && (v1 < 0.67) == (v2 < 0.67) // where the icons change
        case let (.media(i1, n1, s1, p1, d1), .media(i2, n2, s2, p2, d2)):
            return i1 == i2 && n1 == n2 && s1 == s2 && d1 == d2 && Int(p1) == Int(p2)
                && (d1 <= 0 || bar(p1 / d1) == bar(p2 / d1))
        default: return self == other
        }
    }
}

final class HUDModel: ObservableObject {
    @Published var content = HUDContent.level(.volume, 0)
    @Published var tint = Color.accentColor
    @Published var glass = HUDGlass.clear
    @Published var artwork: NSImage?
    @Published var badge: String? // symbol shown over the cover
}

struct HUDView: View {
    @ObservedObject var model: HUDModel

    /// Room around the bar for the glass to bend light and cast its shadow in.
    static let margin = 24.0

    static func size(for content: HUDContent) -> CGSize {
        if case .media = content { return CGSize(width: 340, height: 80) }
        if case .diff = content { return CGSize(width: 600, height: 272) }
        if case .clip = content { return CGSize(width: 420, height: 190) }
        return CGSize(width: 300, height: 56)
    }

    var body: some View {
        let size = Self.size(for: model.content)
        let shape = RoundedRectangle(cornerRadius: size.height > 60 ? 20 : size.height / 2, style: .continuous)
        Group {
            switch model.content {
            case .level(let target, let v): level(target, v)
            case .media(let icon, let name, let subtitle, let position, let duration):
                media(icon, name, subtitle, position, duration)
            case .message(let text, let icon): message(text, icon)
            case .diff(let step, let index, let count): diff(step, index, count)
            case .clip(let clip, let index, let count, let isCurrent): self.clip(clip, index, count, isCurrent)
            }
        }
        .legibleOnGlass()
        .frame(width: size.width, height: size.height)
        .background { GlassSurface(shape: shape, look: model.glass) }
        .padding(Self.margin)
        .environment(\.colorScheme, .dark)
    }

    private static func symbol(_ target: SliderTarget, _ v: Double) -> String {
        switch target {
        case .screen: return v < 0.5 ? "sun.min.fill" : "sun.max.fill"
        case .keyboard: return v < 0.5 ? "light.min" : "light.max"
        default: return v < 0.005 ? "speaker.slash.fill" : v < 0.34 ? "speaker.wave.1.fill"
            : v < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
        }
    }

    private func level(_ target: SliderTarget, _ v: Double) -> some View {
        HStack(spacing: 12) {
            Image(systemName: Self.symbol(target, v))
                .font(.system(size: 17, weight: .medium)).frame(width: 26)
            bar(v)
            Text(verbatim: "\(Int((v * 100).rounded()))").font(.system(size: 14, weight: .semibold)).monospacedDigit()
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
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                }
                Spacer(minLength: 4)
                HStack(spacing: 8) {
                    Text(Self.time(position)).foregroundStyle(.primary)
                    bar(duration > 0 ? position / duration : 0)
                    Text(Self.time(duration)).foregroundStyle(.white.opacity(0.8))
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

    private func diff(_ step: DiffStep, _ index: Int, _ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(verbatim: (step.file as NSString).lastPathComponent).font(.system(size: 13, weight: .semibold))
                Text(verbatim: step.isNew ? "new file" : "line \(step.line)")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.8))
                Spacer(minLength: 8)
                Text(verbatim: "\(index + 1) / \(count)").font(.system(size: 11, weight: .medium)).monospacedDigit()
            }
            .lineLimit(1)
            bar(count > 1 ? Double(index) / Double(count - 1) : 1)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(step.lines.enumerated()), id: \.offset) { _, line in
                    let color: Color = line.kind == .added ? .green : line.kind == .removed ? .red : .clear
                    Text(verbatim: (line.kind == .added ? "+ " : line.kind == .removed ? "- " : "  ")
                        + line.text.replacingOccurrences(of: "\t", with: "    "))
                        .font(.system(size: 11, design: .monospaced)).lineLimit(1)
                        .foregroundStyle(.white.opacity(line.kind == .same ? 0.65 : 1))
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, minHeight: 16, maxHeight: 16, alignment: .leading)
                        .background(color.opacity(0.28))
                }
                Spacer(minLength: 0)
            }
            .background(.black.opacity(0.55)) // code has to be readable over anything
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(16)
    }

    private func clip(_ clip: Clip, _ index: Int, _ count: Int, _ isCurrent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: isCurrent ? "checkmark.circle.fill" : "doc.on.clipboard").font(.system(size: 12, weight: .semibold))
                Text(verbatim: isCurrent ? "On the clipboard" : Self.ago(clip.copied)).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 8)
                Text(verbatim: "\(index + 1) / \(count)").font(.system(size: 11, weight: .medium)).monospacedDigit()
            }
            .lineLimit(1)
            bar(count > 1 ? Double(index) / Double(count - 1) : 1)
            Group {
                if let image = clip.image {
                    Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Text(verbatim: clip.text).font(.system(size: 12)).lineLimit(7)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .padding(8)
            .background(.black.opacity(0.55))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(16)
    }

    private static func ago(_ date: Date) -> String {
        let minutes = Int(Date().timeIntervalSince(date) / 60)
        return minutes < 1 ? "Copied just now" : minutes < 60 ? "Copied \(minutes) min ago" : "Copied \(minutes / 60) h ago"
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
                Capsule().fill(.white.opacity(0.28))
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
    private var tintHex: String?
    private var position: HUDPosition?
    private lazy var window: GlassWindow = {
        let w = GlassWindow(size: Self.windowSize(for: model.content))
        w.contentView = NSHostingView(rootView: HUDView(model: model))
        return w
    }()

    private static func windowSize(for content: HUDContent) -> CGSize {
        let size = HUDView.size(for: content)
        return CGSize(width: size.width + 2 * HUDView.margin, height: size.height + 2 * HUDView.margin)
    }

    func show(_ content: HUDContent, badge: String? = nil, config: Config) {
        // This runs for every trackpad frame of a slide, and each change to the model redraws
        // the glass, so only pass on what is different.
        let settled = hideWork == nil && window.isVisible
        hideWork?.cancel()
        hideWork = nil
        if !content.looksLike(model.content) { model.content = content }
        if model.badge != badge { model.badge = badge }
        if tintHex != config.tintHex {
            tintHex = config.tintHex
            model.tint = Color(hex: config.tintHex)
        }
        if model.glass != config.hudGlass { model.glass = config.hudGlass }
        window.lensed = config.hudGlass == .clear

        let size = Self.windowSize(for: content)
        if settled, window.frame.size == size, position == config.hudPosition { return }
        position = config.hudPosition
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main {
            let f = screen.visibleFrame
            let y: CGFloat
            switch config.hudPosition {
            case .top: y = f.maxY - size.height + HUDView.margin - 24
            case .center: y = f.midY - size.height / 2
            case .bottom: y = f.minY - HUDView.margin + 48
            }
            let frame = CGRect(x: f.midX - size.width / 2, y: y, width: size.width, height: size.height)
            if window.frame != frame { window.setFrame(frame, display: true) }
        }
        fade(to: 1, duration: 0)
        if !window.isVisible {
            window.orderFrontRegardless()
            window.raiseLens()
        }
    }

    var isShowingDiff: Bool {
        if case .diff = model.content { return window.isVisible }
        return false
    }

    func setArtwork(_ image: NSImage?) { model.artwork = image }

    func hide(after delay: TimeInterval) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.fade(to: 0, duration: 0.2) {
                // Shown again meanwhile? Then `show` has cleared hideWork.
                guard let self, self.hideWork != nil else { return }
                self.hideWork = nil
                self.window.orderOut(nil)
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func fade(to alpha: CGFloat, duration: TimeInterval, then: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            window.animator().alphaValue = alpha
        }, completionHandler: then)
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
