import DevStorageCore
import SwiftUI

// Liquid Glass comes from macOS itself on 26 and later. Earlier systems get a frosted material.

enum Glass {
    /// "-plainGlass YES" at launch shows what earlier systems see.
    static let isNative: Bool = {
        if #available(macOS 26, *) { return !UserDefaults.standard.bool(forKey: "plainGlass") }
        return false
    }()
}

extension View {
    /// Puts glass behind this view.
    @ViewBuilder
    func glass(_ shape: some Shape, tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(macOS 26, *), Glass.isNative {
            glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            background {
                shape.fill(.ultraThinMaterial)
                    .overlay { if let tint { shape.fill(tint) } }
                    .overlay { shape.stroke(.white.opacity(0.35), lineWidth: 1) }
                    .shadow(color: .black.opacity(0.16), radius: 14, y: 8)
            }
        }
    }

    func glass(radius: CGFloat, tint: Color? = nil, interactive: Bool = false) -> some View {
        glass(.rect(cornerRadius: radius, style: .continuous), tint: tint, interactive: interactive)
    }

    @ViewBuilder
    func glassButton(primary: Bool = false) -> some View {
        if #available(macOS 26, *), Glass.isNative {
            if primary {
                buttonStyle(.glassProminent).buttonBorderShape(.capsule).tint(Theme.primary)
            } else {
                buttonStyle(.glass).buttonBorderShape(.capsule).tint(Color?.none)
            }
        } else {
            buttonStyle(FrostedButtonStyle(primary: primary))
        }
    }
}

/// Glass shapes that sit close together are drawn in one pass, which is cheaper and lets them blend.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 0
    @ViewBuilder var content: Content

    var body: some View {
        if #available(macOS 26, *), Glass.isNative {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

private struct FrostedButtonStyle: ButtonStyle {
    let primary: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .foregroundStyle(primary ? .white : Theme.ink)
            .background { if primary { Capsule().fill(Theme.primary) } else { Capsule().fill(.ultraThinMaterial).stroke(.white.opacity(0.4)) } }
            .contentShape(.capsule)
            .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.8 : 1)
    }
}

/// The design's big and small pills.
struct PillButton: View {
    let title: String
    var primary = true
    var size: CGFloat = 13
    var height: CGFloat = 34
    var wide = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(primary ? Theme.display(size) : .system(size: size, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, size * 0.7)
                .frame(maxWidth: wide ? .infinity : nil)
                .frame(height: height)
        }
        .glassButton(primary: primary)
    }
}

extension View {
    /// Sheets and popovers in the colours of the page behind them.
    func waterSheet() -> some View {
        presentationBackground { LinearGradient(colors: Theme.lagoon, startPoint: .topLeading, endPoint: .bottomTrailing) }
    }
}

// MARK: Moving around

extension Screen {
    /// Order and names in the dock. The history opens from Clean up.
    static let dock: [Screen] = [.overview, .packages, .xcode, .tools, .leftovers, .largeFiles, .review]

    var dockTitle: String {
        switch self {
        case .packages: "Packages"
        case .tools: "Tools"
        default: title
        }
    }

    var icon: String {
        switch self {
        case .overview: "water.waves"
        case .packages: "shippingbox"
        case .xcode: "chevron.left.forwardslash.chevron.right"
        case .tools: "square.stack.3d.up"
        case .leftovers: "questionmark.folder"
        case .largeFiles: "photo"
        case .review, .history: "drop"
        }
    }
}

struct Dock: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var hovered: Screen?
    @Namespace private var space

    static let height: CGFloat = 76

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Screen.dock) { screen in
                let current = model.screen == screen || (screen == .review && model.screen == .history)
                Button { withAnimation(still ? nil : .spring(duration: 0.5, bounce: 0.3)) { model.show(screen) } } label: {
                    VStack(spacing: 4) {
                        Image(systemName: screen.icon).font(.system(size: 17, weight: .semibold)).frame(height: 21)
                        Text(screen.dockTitle).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    }
                    .foregroundStyle(current ? .white : Theme.ink)
                    .frame(width: 90, height: 58)
                    .background {
                        if current { Capsule().fill(Theme.primary.gradient).matchedGeometryEffect(id: "current", in: space) }
                    }
                    .contentShape(.capsule)
                    .scaleEffect(scale(screen), anchor: .bottom)
                    .offset(y: still || hovered != screen ? 0 : -4)
                }
                .buttonStyle(.plain)
                .onHover { inside in hovered = inside ? screen : hovered == screen ? nil : hovered }
                .accessibilityAddTraits(current ? .isSelected : [])
            }
        }
        .padding(.horizontal, 10)
        .frame(height: Self.height)
        .glass(.capsule)
        .animation(.spring(duration: 0.35, bounce: 0.45), value: hovered)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sections")
    }

    private func scale(_ screen: Screen) -> CGFloat {
        guard !still, let hovered, let here = Screen.dock.firstIndex(of: screen), let there = Screen.dock.firstIndex(of: hovered) else { return 1 }
        return here == there ? 1.12 : abs(here - there) == 1 ? 1.03 : 1
    }
}

/// How much is picked, and the way to the last step. Always in the same corner.
struct PickedPill: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let bytes = model.selectedItems.totalBytes, count = model.selection.count
        HStack(spacing: 16) {
            Text(count == 0 ? "Nothing picked" : Format.size(bytes) + " picked")
                .font(.system(size: 15, weight: .bold))
                .monospacedDigit()
                .contentTransition(.numericText())
            PillButton(title: "Clean up") { model.show(.review) }.disabled(count == 0)
        }
        .padding(.leading, 24)
        .padding(.trailing, 9)
        .frame(height: 62)
        .glass(.capsule)
        .animation(.snappy, value: bytes)
    }
}

/// Pick one kind; the dark pill slides to it.
struct KindTabs<Kind: Hashable>: View {
    let label: String
    let kinds: [(kind: Kind, title: String)]
    @Binding var selection: Kind
    @Namespace private var space

    var body: some View {
        HStack(spacing: 0) {
            ForEach(kinds, id: \.kind) { kind, title in
                let on = kind == selection
                Button { withAnimation(.spring(duration: 0.45, bounce: 0.25)) { selection = kind } } label: {
                    Text(title)
                        .font(.system(size: 14, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(on ? .white : Theme.ink)
                        .padding(.horizontal, 14)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background { if on { Capsule().fill(Theme.primary.gradient).matchedGeometryEffect(id: "kind", in: space) } }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(8)
        .glass(.capsule)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

// MARK: Pages

/// A page under the dock: drifting shapes, a title, and content that slides beneath the glass.
struct Page<Content: View>: View {
    enum Corner { case picked, history, none }
    let title: String
    let text: String
    var corner = Corner.picked
    /// Where the sea starts, for pages that show it.
    var surface: Double?
    @ViewBuilder var content: Content
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 20) {
                PageTitle(title: title, text: text)
                Spacer(minLength: 0)
                Group {
                    switch corner {
                    case .picked: PickedPill()
                    case .history:
                        if !model.receipts.isEmpty || !model.toolReceipts.isEmpty {
                            PillButton(title: "Cleanup history", primary: false, size: 14, height: 34) { model.show(.history) }
                        }
                    case .none: EmptyView()
                    }
                }
                .padding(.top, -32)
            }
            content
        }
        .padding(.init(top: 52, leading: 28, bottom: 0, trailing: 28))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { if let surface { SurfaceBackdrop(line: surface, sunAt: 0.80) } else { LagoonBackdrop() } }
    }
}

struct PageTitle: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(Theme.display(31, .bold))
                .tracking(-0.8)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 640, alignment: .leading)
    }
}

/// Takes only the height it needs, and scrolls once that is more than there is.
struct FittingScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content.padding(4)
            ScrollView { content.padding(4) }.scrollIndicators(.never)
        }
    }
}

/// Room at the end of a scrolling page, so its last row clears the dock.
enum Clearance { static let dock: CGFloat = 112 }

struct EmptyNotice: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 17, weight: .bold))
            Text(text).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.body)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 22)
        .frame(maxWidth: 620, alignment: .leading)
        .glass(radius: 32)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Small pieces

struct SafetyBadge: View {
    let safety: Safety
    var text: String?

    var body: some View {
        HStack(spacing: 9) {
            SafetyDot(safety: safety)
            Text(text ?? safety.title).font(.system(size: 13, weight: .semibold))
        }
        .accessibilityElement(children: .combine)
    }
}

struct SafetyDot: View {
    let safety: Safety
    var size: CGFloat = 13

    var body: some View {
        Circle()
            .fill(RadialGradient(colors: [.white, safety.dot], center: .init(x: 0.34, y: 0.26), startRadius: 0, endRadius: size * 0.55))
            .strokeBorder(Theme.ink.opacity(0.55), lineWidth: size > 20 ? 0.5 : 1)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct PathText: View {
    let path: String
    var color = Theme.muted
    var lines = 2

    var body: some View {
        Text(Format.path(path))
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(color)
            .lineLimit(lines)
            .truncationMode(.middle)
            .help(path)
    }
}

/// A size as liquid in a glass tube.
struct Tube: View {
    let fraction: Double
    var colors = Theme.tube
    var height: CGFloat = 20

    var body: some View {
        GeometryReader { proxy in
            Capsule()
                .fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
                .overlay { Capsule().inset(by: 0.5).stroke(.white.opacity(0.5), lineWidth: 1) }
                .frame(width: max(height - 6, (proxy.size.width - 6) * min(1, max(0, fraction))))
                .padding(3)
        }
        .frame(height: height)
        .background(Theme.groove.shadow(.inner(color: .black.opacity(0.25), radius: 2.5, y: 2)), in: .capsule)
        .animation(.spring(duration: 0.7, bounce: 0.25), value: fraction)
        .accessibilityHidden(true)
    }
}

/// The number large, its unit small.
struct SizeText: View {
    let bytes: Int64
    var size: CGFloat = 18

    var body: some View {
        let parts = Format.parts(bytes)
        Text("\(Text(parts.number).font(Theme.display(size)))\(Text(" " + parts.unit).font(Theme.display(max(10, size * 0.45))))")
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .accessibilityLabel(Format.size(bytes))
    }
}

/// Picks an item. Shows a lock for protected things and nothing where picking makes no sense.
struct PickSwitch: View {
    @Environment(AppModel.self) private var model
    let item: StorageItem

    var body: some View {
        Group {
            if model.isProtected(item) {
                Image(systemName: "lock.fill")
                    .foregroundStyle(Theme.muted)
                    .help("Protected. Excluded from cleanup.")
                    .accessibilityLabel("Protected")
            } else if item.selectable {
                Toggle("Clean up \(item.name)", isOn: Binding(
                    get: { model.selection.contains(item.id) }, set: { model.setSelected([item], $0) }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
                .tint(Theme.accent)
            } else {
                Color.clear.accessibilityHidden(true)
            }
        }
        .frame(width: 46, height: 26)
    }
}
