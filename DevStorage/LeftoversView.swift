import DevStorageCore
import SwiftUI

/// Data that outlived its project or app. Popping a bubble picks it; nothing leaves until it's confirmed.
struct LeftoversView: View {
    @Environment(AppModel.self) private var model
    @State private var packed: [BubblePacking.Bubble] = []
    /// Bubbles beyond this many only appear in the list.
    private static let most = 14

    var body: some View {
        let items = model.items(in: .leftovers)
        Page(title: "Leftovers, " + Format.size(model.total(.leftovers)),
             text: items.isEmpty ? "Things that stay behind when you delete a project or an app." : "You deleted the project or app. This stayed behind. Pop it.") {
            if items.isEmpty {
                EmptyNotice(title: "Nothing left behind", text: "Every project, simulator and app that Storage Doctor recognizes still has its owner.")
            } else {
                HStack(spacing: 28) {
                    field(Array(items.prefix(Self.most)))
                    list(items).frame(width: 440).frame(maxHeight: CGFloat(items.count) * 60 + 112)
                }
                .padding(.bottom, Clearance.dock)
            }
        }
    }

    private struct Key: Equatable { let size: CGSize; let bytes: [Int64] }

    private func field(_ items: [StorageItem]) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                Color.clear
                if packed.count == items.count {
                    ForEach(Array(zip(items.indices, items)), id: \.1.id) { index, item in
                        PoppingBubble(item: item, spot: packed[index], order: index)
                    }
                }
            }
            .onChange(of: Key(size: proxy.size, bytes: items.map(\.bytes)), initial: true) { _, key in
                packed = BubblePacking.place(key.bytes.map(Double.init), in: CGRect(origin: .zero, size: key.size), smallest: 96, largest: 240)
            }
        }
    }

    private func list(_ items: [StorageItem]) -> some View {
        let free = items.filter(model.canSelect), every = !free.isEmpty && free.allSatisfy { model.selection.contains($0.id) }
        return VStack(spacing: 14) {
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(items) { item in
                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name).font(.system(size: 16, weight: .bold)).lineLimit(1).truncationMode(.middle).help(item.name)
                                Text(item.detail + (item.lastUsed == nil ? "" : ", " + Format.age(item.lastUsed).lowercased())).fontWeight(.medium).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Text(Format.size(item.bytes)).fontWeight(.semibold).monospacedDigit()
                            PickSwitch(item: item)
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 56)
                        .itemActions(item, radius: 20)
                    }
                }
                .padding(3)
            }
            .scrollIndicators(.never)
            .itemKeys(items)
            PillButton(title: every ? "Put them all back" : "Pop them all", size: 16, height: 46, wide: true) {
                withAnimation(.snappy) { model.setSelected(free, !every) }
            }
            .disabled(free.isEmpty)
        }
        .padding(18)
        .glass(radius: 42)
    }
}

private struct PoppingBubble: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var still
    let item: StorageItem
    let spot: BubblePacking.Bubble
    let order: Int

    var body: some View {
        let popped = model.selection.contains(item.id)
        ZStack {
            if popped {
                Button { toggle(false) } label: {
                    Text("Put back")
                        .font(.system(size: 14, weight: .bold))
                        .frame(width: spot.diameter, height: spot.diameter)
                        .background { Circle().fill(.white.opacity(0.14)).stroke(Theme.ghost, style: .init(lineWidth: 2.5, dash: [8, 7])) }
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Put back \(item.name)")
                .transition(.opacity)
                if !still { Burst(reach: spot.diameter * 0.62).id(item.id) }
            } else {
                Bubble(safety: .leftover, diameter: spot.diameter, order: order) { toggle(true) } label: {
                    BubbleLabel(title: item.name, bytes: item.bytes, diameter: spot.diameter)
                }
                .disabled(!model.canSelect(item))
                .accessibilityLabel("Pop \(item.name), \(Format.size(item.bytes))")
                .contextMenu { ItemMenu(item: item) }
                .transition(.asymmetric(insertion: .scale(scale: 0.7).combined(with: .opacity), removal: .scale(scale: 1.3).combined(with: .opacity)))
            }
        }
        .position(spot.center)
    }

    private func toggle(_ on: Bool) {
        withAnimation(still ? nil : .spring(duration: on ? 0.3 : 0.5, bounce: on ? 0 : 0.45)) { model.setSelected([item], on) }
    }
}

/// Droplets thrown out once, when a bubble pops.
private struct Burst: View {
    let reach: CGFloat
    @State private var flown = false

    var body: some View {
        ZStack {
            ForEach(0..<12, id: \.self) { index in
                let angle = Double(index) / 12 * 2 * .pi, far = [0.72, 1.0, 1.25][index % 3]
                Circle()
                    .fill([Color(hex: 0xF0B39F), .white, Color(hex: 0xF8D3C7)][index % 3])
                    .frame(width: [10, 15, 20][index % 3])
                    .offset(x: cos(angle) * reach * (flown ? far : 0.3), y: sin(angle) * reach * (flown ? far : 0.3))
                    .opacity(flown ? 0 : 1)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { withAnimation(.easeOut(duration: 0.7)) { flown = true } }
    }
}
