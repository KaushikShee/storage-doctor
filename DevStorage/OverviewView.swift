import DevStorageCore
import SwiftUI

/// One bubble in the overview: a kind of data, split by whether Finder shows it.
private struct DiskLayer: Identifiable {
    let group: ItemGroup
    let hidden: Bool
    let items: [StorageItem]
    var id: String { group.rawValue + (hidden ? "-hidden" : "") }
    var bytes: Int64 { items.totalBytes }

    var title: String {
        switch group {
        case .containers: items.count == 1 ? items[0].name : "Containers"
        case .archives: hidden ? "Archives" : "Xcode exports"
        case .runtimes: "Runtimes"
        default: group.title
        }
    }

    /// Coloured by whichever kind of data makes up most of it.
    var safety: Safety {
        if group == .leftovers { return .leftover }
        return items.filter { $0.safety == .rebuilds }.totalBytes * 2 > bytes ? .rebuilds : .yours
    }
}

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    private static let surface = 0.49

    var body: some View {
        let layers = Dictionary(grouping: model.items) { "\($0.group.rawValue)\($0.hidden)" }.values
            .map { DiskLayer(group: $0[0].group, hidden: $0[0].hidden, items: $0) }
            .filter { $0.bytes > 0 }
            .sorted { ($0.bytes, $0.id) > ($1.bytes, $1.id) }
        let shown = layers.filter { !$0.hidden }, hidden = layers.filter(\.hidden)
        GeometryReader { proxy in
            let size = proxy.size, line = size.height * Self.surface
            ZStack(alignment: .topLeading) {
                BubbleSea(layers: shown + hidden, fields: [
                    .init(weights: shown.map { Double($0.bytes) }, area: CGRect(x: 424, y: 12, width: size.width - 440, height: line - 30), obstacles: [
                        CGRect(x: size.width - 342, y: 0, width: 342, height: 62),
                    ]),
                    .init(weights: hidden.map { Double($0.bytes) }, area: CGRect(x: 16, y: line + 10, width: size.width - 32, height: size.height - line - 24), obstacles: [
                        CGRect(x: 0, y: 0, width: 300, height: line + 58),
                        CGRect(x: 0, y: size.height - 114, width: 246, height: 114),
                        CGRect(x: size.width - 266, y: size.height - 114, width: 266, height: 114),
                        CGRect(x: size.width / 2 - 344, y: size.height - 98, width: 688, height: 98),
                    ]),
                ])
                header(hiddenBytes: hidden.reduce(0) { $0 + $1.bytes })
                    .padding(.init(top: 58, leading: 32, bottom: 0, trailing: 0))
                HStack(spacing: 10) {
                    caption("Shown in Finder, " + Format.size(shown.reduce(0) { $0 + $1.bytes }))
                    SettingsButton()
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.init(top: 14, leading: 0, bottom: 0, trailing: 24))
                caption("Hidden from Finder, " + Format.size(hidden.reduce(0) { $0 + $1.bytes }))
                    .padding(.leading, 24)
                    .offset(y: line + 6)
                HStack(alignment: .bottom) {
                    legend
                    Spacer()
                    DiskPill()
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .background { SurfaceBackdrop(line: Self.surface) }
    }

    private func header(hiddenBytes: Int64) -> some View {
        let suggested = model.suggested
        return VStack(alignment: .leading, spacing: 14) {
            Text("\(Format.size(hiddenBytes)) is hiding under the surface")
                .font(Theme.display(29, .bold))
                .tracking(-0.8)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text("Finder shows you what floats. Your development data mostly sinks.")
                .font(.system(size: 15, weight: .medium))
                .frame(maxWidth: 350, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if !suggested.isEmpty {
                PillButton(title: "Clear out \(Format.size(suggested.totalBytes))", size: 15, height: 44) { model.reviewSuggestions() }
                    .help("Picks \(Format.count(suggested.count, "item")): build data of deleted projects, and what rebuilds itself in projects you haven’t touched for 90 days. Nothing moves until you confirm.")
            }
        }
        .frame(width: 390, alignment: .leading)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14, weight: .bold))
            .monospacedDigit()
            .padding(.horizontal, 20)
            .frame(height: 42)
            .glass(.capsule)
            .accessibilityAddTraits(.isHeader)
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 5) {
            SafetyBadge(safety: .rebuilds)
            SafetyBadge(safety: .leftover)
            SafetyBadge(safety: .yours)
        }
        .padding(.horizontal, 24)
        .frame(width: 212, height: 92, alignment: .leading)
        .glass(radius: 28)
    }
}

/// Sizes and folders. Also in the menu bar, under Storage Doctor.
struct SettingsButton: View {
    var body: some View {
        SettingsLink {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 42, height: 42)
                .glass(.circle, interactive: true)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help("Settings: sizes, project folders and protected folders")
        .accessibilityLabel("Settings")
    }
}

private struct BubbleSea: View {
    @Environment(AppModel.self) private var model
    /// In the same order as the weights of all fields together.
    let layers: [DiskLayer]
    let fields: [BubblePacking.Field]
    @State private var packed: [BubblePacking.Bubble] = []

    private struct Key: Equatable { let areas: [CGRect]; let bytes: [Int64] }

    var body: some View {
        GlassGroup {
            ZStack(alignment: .topLeading) {
                Color.clear
                if packed.count == layers.count {
                    ForEach(Array(zip(layers.indices, layers)), id: \.1.id) { index, layer in
                        let spot = packed[index]
                        Bubble(safety: layer.safety, diameter: spot.diameter, order: index) { model.show(Screen(layer.group.section)) } label: {
                            BubbleLabel(title: layer.title, bytes: layer.bytes, diameter: spot.diameter)
                        }
                        .help("\(layer.title): \(Format.size(layer.bytes)). \(layer.safety.title)")
                        .accessibilityLabel("\(layer.title), \(Format.size(layer.bytes)), \(layer.safety.title)")
                        .position(spot.center)
                    }
                }
            }
        }
        .onChange(of: Key(areas: fields.map(\.area), bytes: layers.map(\.bytes)), initial: true) {
            packed = BubblePacking.place(fields).flatMap { $0 }
        }
    }
}

/// Free space, when it was scanned, and what was missed.
private struct DiskPill: View {
    @Environment(AppModel.self) private var model
    @State private var showsNotes = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let capacity = model.capacity {
                HStack {
                    Text(Format.size(capacity.free) + " free").monospacedDigit()
                    Spacer()
                    if model.isScanning {
                        Button("Stop scan") { model.stopScan() }
                    } else {
                        Button("Scan again") { model.phase = .setup }
                    }
                }
                .fontWeight(.bold)
                Tube(fraction: Double(capacity.used) / Double(max(1, capacity.total)), height: 13)
                    .accessibilityHidden(false)
                    .accessibilityElement()
                    .accessibilityLabel("\(Format.size(capacity.used)) of \(Format.size(capacity.total)) used")
            }
            if model.notes.isEmpty {
                Text(scanned).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.body)
            } else {
                Button(model.hasFullDiskAccess ? Format.count(model.notes.count, "place") + " not fully scanned" : "Some places need access") { showsNotes = true }
                    .font(.system(size: 12, weight: .medium))
                    .help(scanned)
                    .popover(isPresented: $showsNotes, arrowEdge: .top) { CoverageList() }
            }
        }
        .font(.system(size: 13))
        .buttonStyle(LinkStyle())
        .padding(.horizontal, 20)
        .frame(width: 236, height: 92)
        .glass(radius: 28)
    }

    private var scanned: String {
        guard !model.isScanning else { return "Still scanning" }
        guard let date = model.scanDate else { return "Scan stopped early" }
        return "Scanned " + Format.age(date).lowercased() + ", " + date.formatted(date: .omitted, time: .shortened)
    }
}

struct LinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.underline().contentShape(.rect).opacity(configuration.isPressed ? 0.6 : 1)
    }
}

struct CoverageList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let blocked = model.notes.filter { $0.reason == .noAccess }
        let others = model.notes.filter { $0.reason != .noAccess }
        VStack(alignment: .leading, spacing: 12) {
            Text("Not fully scanned").font(.system(size: 17, weight: .bold))
            Text("Anything in these places is missing from the totals.").foregroundStyle(Theme.body)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(others) { note in
                        VStack(alignment: .leading, spacing: 2) {
                            PathText(path: note.path)
                            Text(note.message)
                        }
                    }
                    if !blocked.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(model.hasFullDiskAccess ? "macOS did not allow access" : "Needs Full Disk Access").fontWeight(.semibold)
                            ForEach(blocked) { PathText(path: $0.path) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 260)
            if !model.hasFullDiskAccess {
                Button("Open Full Disk Access settings") { model.openFullDiskAccessSettings() }.glassButton()
            }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(Theme.ink)
        .padding(20)
        .frame(width: 350)
        .waterSheet()
    }
}
