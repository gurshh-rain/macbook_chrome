import SwiftUI

/// A picture of the trackpad. Click near an edge to move the strip there; drag to size it.
struct PadEditor: View {
    @Binding var config: Config
    static let size = CGSize(width: 250, height: 156)

    var body: some View {
        let size = Self.size, horizontal = config.edge.isHorizontal
        ZStack(alignment: alignment) {
            Rectangle().fill(.primary.opacity(0.07))
            ZStack {
                Rectangle().fill(Color(hex: config.tintHex).gradient)
                Image(systemName: config.target.symbol).font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color(hex: config.tintHex).readableForeground)
            }
            .frame(width: horizontal ? size.width : size.width * config.zoneSize,
                   height: horizontal ? size.height * config.zoneSize : size.height)
            .opacity(config.enabled ? 1 : 0.3)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.18)))
        .animation(.easeOut(duration: 0.2), value: config.edge)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged(drag))
        .accessibilityLabel("Slider strip on the \(config.edge.rawValue) edge")
        .help("Click near an edge to move the strip there. Drag to resize it.")
    }

    private var alignment: Alignment {
        switch config.edge {
        case .bottom: return .bottom
        case .top: return .top
        case .left: return .leading
        case .right: return .trailing
        }
    }

    private func drag(_ value: DragGesture.Value) {
        if hypot(value.translation.width, value.translation.height) < 4 {
            if Self.distance(value.startLocation, config.edge) > config.zoneSize {
                config.edge = Self.nearestEdge(value.startLocation)
            }
        } else {
            config.zoneSize = min(0.6, max(0.1, Self.distance(value.location, config.edge)))
        }
    }

    /// How far a point is from an edge, as a fraction of the pad.
    static func distance(_ p: CGPoint, _ edge: PadEdge) -> Double {
        switch edge {
        case .bottom: return 1 - p.y / size.height
        case .top: return p.y / size.height
        case .left: return p.x / size.width
        case .right: return 1 - p.x / size.width
        }
    }

    static func nearestEdge(_ p: CGPoint) -> PadEdge {
        PadEdge.allCases.min { distance(p, $0) < distance(p, $1) }!
    }
}

/// Shared look of every button: a full pill, filled when selected, outlined otherwise.
private struct Pill: ViewModifier {
    let filled: Bool
    let tint: Color
    var outlined = true

    func body(content: Content) -> some View {
        content
            .foregroundStyle(filled ? tint.readableForeground : .primary)
            .background(filled ? AnyShapeStyle(tint) : AnyShapeStyle(.clear), in: Capsule(style: .circular))
            .overlay(Capsule(style: .circular).strokeBorder(.primary.opacity(filled || !outlined ? 0 : 0.28)))
            .contentShape(Capsule(style: .circular))
    }
}

/// Icon in a round chip, then a label.
struct TargetPill: View {
    let target: SliderTarget
    let tint: Color
    @Binding var selection: SliderTarget

    var body: some View {
        let selected = selection == target
        Button { withAnimation(.easeOut(duration: 0.15)) { selection = target } } label: {
            HStack(spacing: 10) {
                Image(systemName: target.symbol).font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(selected ? tint : .primary)
                    .frame(width: 34, height: 34)
                    .background(selected ? AnyShapeStyle(tint.readableForeground) : AnyShapeStyle(.primary.opacity(0.1)),
                                in: Circle())
                Text(target.title).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
            }
            .padding(5)
            .modifier(Pill(filled: selected, tint: tint))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A row of choices: plain labels, with the chosen one in a filled pill.
struct PillPicker<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let tint: Color
    var fillsWidth = false
    let options: [(value: Value, label: String)]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let selected = option.value == selection
                Button { withAnimation(.easeOut(duration: 0.15)) { selection = option.value } } label: {
                    Text(option.label).font(.system(size: 12, weight: selected ? .semibold : .regular))
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 12)
                        .frame(maxWidth: fillsWidth ? .infinity : nil)
                        .frame(height: 24)
                        .modifier(Pill(filled: selected, tint: tint, outlined: false))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .overlay(Capsule(style: .circular).strokeBorder(.primary.opacity(0.2)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

struct PillButtonStyle: ButtonStyle {
    let tint: Color
    var filled = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize()
            .padding(.horizontal, 14)
            .frame(height: 26)
            .modifier(Pill(filled: filled, tint: tint))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// A round key. Filled while it is part of the shortcut.
struct KeyCap: View {
    let symbol: String
    let name: String
    let tint: Color
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            Text(symbol).font(.system(size: 13, weight: .medium))
                .frame(width: 32, height: 32)
                .modifier(Pill(filled: isOn, tint: tint))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .help(name.capitalized)
    }
}

struct Swatches: View {
    @Binding var hex: String
    private static let presets = [("Blue", "#0A84FF"), ("Green", "#1DB954"), ("Orange", "#FF9F0A"),
                                  ("Red", "#FF453A"), ("Purple", "#BF5AF2"), ("Gray", "#8E8E93")]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Self.presets, id: \.1) { name, value in
                Button { hex = value } label: {
                    Circle().fill(Color(hex: value)).frame(width: 18, height: 18)
                        .padding(3)
                        .overlay(Circle().strokeBorder(hex == value ? Color.primary : .clear, lineWidth: 1.5))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name)
                .help(name)
            }
            ColorPicker("Other color", selection: Binding(
                get: { Color(hex: hex) }, set: { if let new = $0.hex { hex = new } }
            ), supportsOpacity: false).labelsHidden()
        }
    }
}

struct Notice<Trailing: View>: View {
    let icon: String
    var color: Color = .secondary
    let text: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(color)
            Text(text).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 4)
            trailing
        }
        .font(.system(size: 12))
        .frame(height: 24)
    }
}

/// Explains the browser setting that video needs.
struct HelpButton: View {
    var body: some View {
        Button("How…") {
            let alert = NSAlert()
            alert.messageText = "Turn on “Allow JavaScript from Apple Events”"
            alert.informativeText = """
                Google Chrome: View → Developer.

                Safari: Settings → Developer. If there is no Developer tab, first turn on \
                Advanced → Show features for web developers.

                This also lets other apps you have allowed to control the browser run code in your web pages.
                """
            alert.runModal()
        }
    }
}

extension Color {
    /// Black or white, whichever reads better on this color.
    var readableForeground: Color {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return .white }
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.65 ? .black : .white
    }
}

/// A form row with its label vertically centered on the control. (LabeledContent lines
/// up text baselines, which leaves labels sitting high next to pills.)
struct Row<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .center) {
            Text(title)
            Spacer(minLength: 12)
            content
        }
    }
}
