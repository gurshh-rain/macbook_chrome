import SwiftUI

/// A picture of the trackpad with its strips. Click one to select it, drag it to resize
/// it, or press + on a free edge to add another.
struct PadEditor: View {
    @Binding var config: Config
    @Binding var selected: PadEdge
    static let size = CGSize(width: 250, height: 156)

    var body: some View {
        let tint = Color(hex: config.tintHex)
        ZStack {
            Rectangle().fill(.primary.opacity(0.07))
            ForEach(config.strips, id: \.edge) { strip in
                let shape = StripShape(strip: strip, in: config)
                let isSelected = strip.edge == selected || config.strips.count == 1
                shape.fill(tint.gradient).opacity(isSelected ? 1 : 0.45)
                    .overlay(shape.stroke(Color(nsColor: .windowBackgroundColor), lineWidth: config.strips.count > 1 ? 2 : 0))
                    .overlay {
                        TargetIcon(target: strip.target, size: 14)
                            .foregroundStyle(tint.readableForeground)
                            .position(shape.center(in: Self.size))
                    }
                    .opacity(config.enabled ? 1 : 0.3)
                    .transition(.opacity)
                    .accessibilityElement()
                    .accessibilityLabel("\(strip.target.title) strip, \(strip.edge.rawValue) edge")
                    .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { selected = strip.edge }
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.18)))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged(drag))
        .overlay {
            ForEach(PadEdge.allCases.filter { config.strip(on: $0) == nil }, id: \.self) { edge in
                PadButton(symbol: "plus", label: "Add a slider on the \(edge.rawValue) edge", color: .primary) {
                    config.add(on: edge)
                    selected = edge
                }
                .position(Self.addPosition(edge, config))
            }
            if config.strips.count > 1 {
                ForEach(config.strips, id: \.edge) { strip in
                    PadButton(symbol: "xmark", label: "Remove the \(strip.target.title) slider",
                              color: tint.readableForeground) {
                        config.remove(on: strip.edge)
                        if selected == strip.edge { selected = config.strips[0].edge }
                    }
                    .position(Self.removePosition(strip, config))
                }
            }
        }
        .overlay {
            let on = config.doubleTap != .off
            PadButton(symbol: on ? "camera.fill" : "camera", label: on
                ? "Double-tap here for a screenshot. Click to turn off." : "Turn on double-tap for a screenshot",
                      color: .primary, size: 30) { config.doubleTap = on ? .off : .screen }
                .opacity(on ? 1 : 0.4)
                .position(Self.openCenter(config))
        }
        .animation(.easeOut(duration: 0.2), value: config.strips.map(\.edge))
        .animation(.easeOut(duration: 0.15), value: selected)
    }

    private func drag(_ value: DragGesture.Value) {
        if hypot(value.translation.width, value.translation.height) < 4 {
            if let strip = config.strip(at: Self.touch(value.startLocation)) { selected = strip.edge }
        } else if let i = config.strips.firstIndex(where: { $0.edge == selected }) {
            let t = Self.touch(value.location)
            config.strips[i].size = min(config.maxSize(on: selected),
                                        max(Config.sizeRange.lowerBound, selected.distance(x: t.x, y: t.y)))
        }
    }

    /// A point in the picture as a touch on the pad, whose y axis points up.
    static func touch(_ p: CGPoint) -> Touch {
        Touch(id: 0, x: p.x / size.width, y: 1 - p.y / size.height)
    }

    /// Next to the strip's icon, along the strip.
    static func removePosition(_ strip: Strip, _ config: Config) -> CGPoint {
        let c = StripShape(strip: strip, in: config).center(in: size)
        return strip.edge.isHorizontal ? CGPoint(x: c.x + 32, y: c.y) : CGPoint(x: c.x, y: c.y + 28)
    }

    /// The middle of the part no strip covers.
    static func openCenter(_ config: Config) -> CGPoint {
        func size(_ e: PadEdge) -> Double { config.strip(on: e)?.size ?? 0 }
        return CGPoint(x: (size(.left) + 1 - size(.right)) / 2 * Self.size.width,
                       y: (size(.top) + 1 - size(.bottom)) / 2 * Self.size.height)
    }

    /// Just inside a free edge, centered on the part the neighbouring strips leave open.
    static func addPosition(_ edge: PadEdge, _ config: Config) -> CGPoint {
        let inset = 16.0
        let (x, y) = (openCenter(config).x, openCenter(config).y)
        switch edge {
        case .bottom: return CGPoint(x: x, y: Self.size.height - inset)
        case .top: return CGPoint(x: x, y: inset)
        case .left: return CGPoint(x: inset, y: y)
        case .right: return CGPoint(x: Self.size.width - inset, y: y)
        }
    }
}

/// A small round button on the trackpad picture.
private struct PadButton: View {
    let symbol: String
    let label: String
    let color: Color
    var size = 20.0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size * 0.45, weight: .bold)).foregroundStyle(color.opacity(0.8))
                .frame(width: size, height: size)
                .background(color.opacity(0.12), in: Circle())
                .overlay(Circle().strokeBorder(color.opacity(0.35)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// The area a strip covers. Its ends are cut at an angle where it meets a neighbour,
/// matching how `Config.strip(at:)` splits the corners.
struct StripShape: Shape {
    let edge: PadEdge
    var size: Double
    var start: Double // neighbour's size at the left or top end
    var end: Double   // and at the right or bottom end

    init(strip: Strip, in config: Config) {
        edge = strip.edge
        size = strip.size
        start = config.strip(on: strip.edge.isHorizontal ? .left : .top)?.size ?? 0
        end = config.strip(on: strip.edge.isHorizontal ? .right : .bottom)?.size ?? 0
    }

    var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> {
        get { .init(size, .init(start, end)) }
        set { (size, start, end) = (newValue.first, newValue.second.first, newValue.second.second) }
    }

    func path(in rect: CGRect) -> Path {
        Path { p in
            p.addLines([(0.0, 0.0), (1, 0), (1 - end, size), (start, size)].map { along, depth in
                point(along, depth, rect.size)
            })
            p.closeSubpath()
        }
    }

    func center(in area: CGSize) -> CGPoint { point((start + 1 - end) / 2, size / 2, area) }

    /// `along` runs left to right or top to bottom, `depth` inwards from the edge.
    private func point(_ along: Double, _ depth: Double, _ area: CGSize) -> CGPoint {
        switch edge {
        case .bottom: return CGPoint(x: along * area.width, y: (1 - depth) * area.height)
        case .top: return CGPoint(x: along * area.width, y: depth * area.height)
        case .left: return CGPoint(x: depth * area.width, y: along * area.height)
        case .right: return CGPoint(x: (1 - depth) * area.width, y: along * area.height)
        }
    }
}

/// Shared look of every button: a full pill, filled when selected, outlined otherwise.
private struct Pill: ViewModifier {
    let filled: Bool
    let tint: Color

    func body(content: Content) -> some View {
        content
            .foregroundStyle(filled ? tint.readableForeground : .primary)
            .background(filled ? AnyShapeStyle(tint) : AnyShapeStyle(.clear), in: Capsule(style: .circular))
            .overlay(Capsule(style: .circular).strokeBorder(.primary.opacity(filled ? 0 : 0.28)))
            .contentShape(Capsule(style: .circular))
    }
}

/// The filled pill behind the chosen option of a row. There is only one, and it takes
/// the frame of whichever option is selected, so it slides and resizes between them.
private struct SlidingPill<ID: Hashable>: ViewModifier {
    let selection: ID
    let tint: Color
    let namespace: Namespace.ID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .background {
                Capsule(style: .circular).fill(tint)
                    .matchedGeometryEffect(id: selection, in: namespace, isSource: false)
            }
            // Only this row animates, not the settings that change along with it.
            .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.92), value: selection)
    }
}

/// What the selected strip controls: an icon in a round chip, then a label.
struct TargetPicker: View {
    @Binding var selection: SliderTarget
    let tint: Color
    @Namespace private var namespace

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(spacing: 6), count: 3), spacing: 6) {
            ForEach(SliderTarget.allCases, id: \.self) { target in
                let selected = selection == target
                Button { selection = target } label: {
                    HStack(spacing: 6) {
                        // Spotify's mark is already a disc, so it goes without the round chip.
                        let hasChip = target != .spotify || SliderTarget.spotifyMark == nil
                        TargetIcon(target: target, size: hasChip ? 12 : 18)
                            .foregroundStyle(!selected ? .primary : hasChip ? tint : tint.readableForeground)
                            .frame(width: 26, height: 26)
                            .background(!hasChip ? .clear : selected ? tint.readableForeground : .primary.opacity(0.1),
                                        in: Circle())
                        Text(target.title).font(.system(size: 12, weight: .semibold)).lineLimit(1).fixedSize()
                            .foregroundStyle(selected ? tint.readableForeground : .primary)
                    }
                    .padding(4).padding(.trailing, 6)
                    .frame(maxWidth: .infinity)
                    .overlay(Capsule(style: .circular).strokeBorder(.primary.opacity(selected ? 0 : 0.28)))
                    .contentShape(Capsule(style: .circular))
                }
                .buttonStyle(.plain)
                .matchedGeometryEffect(id: target, in: namespace)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .modifier(SlidingPill(selection: selection, tint: tint, namespace: namespace))
    }
}

/// A row of choices: plain labels, with the chosen one in a filled pill.
struct PillPicker<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let tint: Color
    var fillsWidth = false
    let options: [(value: Value, label: String)]
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let selected = option.value == selection
                Button { selection = option.value } label: {
                    // One weight throughout, so labels don't shift as the pill arrives.
                    Text(option.label).font(.system(size: 12, weight: .medium))
                        .foregroundStyle(selected ? tint.readableForeground : .primary)
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 12)
                        .frame(maxWidth: fillsWidth ? .infinity : nil)
                        .frame(height: 24)
                        .contentShape(Capsule(style: .circular))
                }
                .buttonStyle(.plain)
                .matchedGeometryEffect(id: option.value, in: namespace)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .modifier(SlidingPill(selection: selection, tint: tint, namespace: namespace))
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
