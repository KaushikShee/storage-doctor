import DevStorageCore
import SwiftUI

/// The last step before anything goes: what is picked, how to get it back, and which way it leaves.
struct ReviewView: View {
    @Environment(AppModel.self) private var model
    @State private var open: Set<ItemGroup> = []

    private typealias Group = (key: ItemGroup, value: [StorageItem])

    var body: some View {
        let selected = model.selectedItems, movable = model.movable, removable = model.removable
        let bytes = (movable + removable).totalBytes
        let trash = groups { CleanupPolicy.unavailable($0) == nil }, tools = groups { ToolKind.of($0) != nil }
        let staying = selected.filter { CleanupPolicy.unavailable($0) != nil && ToolKind.of($0) == nil }
        Page(title: selected.isEmpty ? "Nothing picked yet" : bytes == 0 ? "None of this can go" : "Let \(Format.size(bytes)) go",
             text: text(movable, removable, selected), corner: .history) {
            if model.reviewItems.isEmpty {
                empty
            } else {
                HStack(alignment: .center, spacing: 44) {
                    orb(bytes, of: model.reviewItems.totalBytes).frame(minWidth: 260, maxWidth: 480)
                    VStack(spacing: 14) {
                        FittingScroll {
                            GlassGroup {
                                VStack(alignment: .leading, spacing: 12) {
                                    if !trash.isEmpty { section("Goes to the Trash", trash, titled: !tools.isEmpty || !staying.isEmpty) }
                                    if !tools.isEmpty { section("Deleted for good by its own tool", tools, titled: true) }
                                    if !staying.isEmpty { StayingList(items: staying.map { ($0, CleanupPolicy.unavailable($0) ?? "") }) }
                                }
                            }
                        }
                        buttons(movable, removable)
                    }
                    .frame(minWidth: 520)
                }
                .padding(.leading, 20)
                .padding(.bottom, Clearance.dock)
            }
        }
    }

    private func groups(_ belongs: (StorageItem) -> Bool) -> [Group] {
        Dictionary(grouping: model.reviewItems.filter(belongs), by: \.group)
            .sorted { ($0.value.totalBytes, $0.key.rawValue) > ($1.value.totalBytes, $1.key.rawValue) }
    }

    private func text(_ movable: [StorageItem], _ removable: [StorageItem], _ selected: [StorageItem]) -> String {
        if selected.isEmpty { return "Pick things on the other pages, or start with what you haven’t touched in 90 days." }
        if movable.isEmpty, removable.isEmpty { return "Storage Doctor has no safe way to remove these. Each one says why." }
        if removable.isEmpty { return "It goes to the Trash first, so you can change your mind." }
        if movable.isEmpty { return "Their own tools delete these, and that can’t be undone." }
        return "Files go to the Trash first. Simulators, runtimes and caches are deleted by their own tools for good."
    }

    private var empty: some View {
        let suggested = model.suggested
        return HStack(alignment: .center, spacing: 44) {
            orb(0, of: 1).frame(minWidth: 260, maxWidth: 480)
            VStack(alignment: .leading, spacing: 18) {
                if suggested.isEmpty {
                    EmptyNotice(title: "Nothing stands out", text: "Nothing that rebuilds itself has been untouched for 90 days. Anything that may hold your work is left for you to pick.")
                } else {
                    EmptyNotice(title: "\(Format.count(suggested.count, "item")) worth a look", text: "Build data of deleted projects, and things that rebuild themselves and haven’t been touched in 90 days. You see the whole list before anything moves.")
                    PillButton(title: "Pick \(Format.size(suggested.totalBytes)) for me", size: 18, height: 54, wide: true) { model.reviewSuggestions() }
                }
            }
            .frame(minWidth: 520, maxWidth: 620)
        }
        .padding(.leading, 20)
        .padding(.bottom, Clearance.dock)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func orb(_ bytes: Int64, of total: Int64) -> some View {
        let parts = Format.parts(bytes)
        return WaterOrb(level: 0.72 * Double(bytes) / Double(max(1, total)), color: Theme.blueWater) {
            VStack(spacing: 8) {
                Text(parts.number).font(Theme.display(84, .bold)).tracking(-5).monospacedDigit().contentTransition(.numericText())
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text("\(parts.unit) to clear out").font(.system(size: 19, weight: .bold))
            }
            .padding(.horizontal, 36)
        }
        .animation(.snappy, value: bytes)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func section(_ title: String, _ groups: [Group], titled: Bool) -> some View {
        if titled {
            Text(title).font(.system(size: 15, weight: .bold)).padding(.leading, 26).accessibilityAddTraits(.isHeader)
        }
        ForEach(groups, id: \.key) { group, items in row(group, items) }
    }

    private func row(_ group: ItemGroup, _ items: [StorageItem]) -> some View {
        let chosen = items.filter { model.selection.contains($0.id) }
        let safety: Safety = items.contains { $0.safety == .yours } ? .yours : items[0].safety
        let backs = Set(items.map(\.consequence))
        return VStack(spacing: 0) {
            HStack(spacing: 18) {
                Button { withAnimation(.snappy) { if open.contains(group) { open.remove(group) } else { open.insert(group) } } } label: {
                    HStack(spacing: 18) {
                        SafetyDot(safety: safety, size: 32).shadow(color: .black.opacity(0.25), radius: 4, y: 3)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 7) {
                                Text(group.title).font(.system(size: 17, weight: .bold))
                                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).rotationEffect(.degrees(open.contains(group) ? 90 : 0))
                            }
                            Text(items.count == 1 ? items[0].name : "\(chosen.count) of \(items.count): " + items.map(\.name).joined(separator: ", "))
                                .fontWeight(.semibold).lineLimit(1)
                            Text(backs.count == 1 ? backs.first! : safety.title).fontWeight(.medium).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        SizeText(bytes: chosen.totalBytes, size: 22)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(open.contains(group) ? "Hides the items" : "Shows every item and path")
                Toggle("Clean up \(group.title)", isOn: Binding(get: { chosen.count == items.count }, set: { model.setSelected(items, $0) }))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .tint(Theme.accent)
            }
            .frame(height: 92)
            if open.contains(group) {
                ForEach(items) { item in
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).fontWeight(.bold)
                            PathText(path: item.path ?? item.id).textSelection(.enabled)
                            ForEach(item.facts, id: \.self) { Text($0).foregroundStyle(Theme.body).fixedSize(horizontal: false, vertical: true) }
                        }
                        Spacer(minLength: 0)
                        Text(Format.size(item.bytes)).fontWeight(.semibold).monospacedDigit()
                        PickSwitch(item: item)
                    }
                    .padding(.leading, 50)
                    .padding(.vertical, 8)
                    .contextMenu { ItemMenu(item: item) }
                }
                .padding(.bottom, 8)
            }
        }
        .padding(.leading, 26)
        .padding(.trailing, 22)
        .glass(radius: 44)
    }

    @ViewBuilder
    private func buttons(_ movable: [StorageItem], _ removable: [StorageItem]) -> some View {
        let blocked = model.isChecking || model.isScanning
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                if !movable.isEmpty || removable.isEmpty {
                    PillButton(title: movable.isEmpty ? "Move to Trash" : "Move \(Format.size(movable.totalBytes)) to Trash", size: removable.isEmpty ? 18 : 15, height: 54, wide: true) { model.prepareMove() }
                        .disabled(movable.isEmpty || blocked)
                }
                if !removable.isEmpty {
                    PillButton(title: "Delete \(Format.size(removable.totalBytes)) for good", primary: movable.isEmpty, size: movable.isEmpty ? 18 : 15, height: 54, wide: true) { model.prepareRemoval() }
                        .disabled(blocked)
                }
            }
            HStack(spacing: 14) {
                if model.isChecking { ProgressView().controlSize(.small) }
                Text(model.isChecking ? "Checking each item" : model.isScanning ? "Wait for the scan to finish"
                     : movable.contains { $0.section == .xcode } ? "Quit Xcode before you move its files." : "You confirm the exact list before anything happens.")
                Spacer()
                Button("Copy list") { model.copy(list(model.selectedItems)) }
                Button("Clear all") { model.clearSelection() }
            }
            .buttonStyle(LinkStyle())
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 20)
        }
    }

    private func list(_ items: [StorageItem]) -> String {
        items.map { "\(Format.size($0.bytes))\t\($0.name)\t\($0.path ?? $0.id)" }.joined(separator: "\n")
    }
}

/// Items that stay where they are, each with its reason.
struct StayingList: View {
    @Environment(AppModel.self) private var model
    let items: [(item: StorageItem, reason: String)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Staying, \(Format.count(items.count, "item"))")
                .font(.system(size: 15, weight: .bold))
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 4)
            ForEach(items, id: \.item.id) { item, reason in
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.group == .nodeModules ? item.name + "/node_modules" : item.name).fontWeight(.bold)
                        Text(reason + ".").foregroundStyle(Theme.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    Text(Format.size(item.bytes)).fontWeight(.semibold).monospacedDigit()
                    if item.path != nil { Button("Show in Finder") { model.reveal(item) }.glassButton() }
                }
                .padding(.vertical, 8)
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 18)
        .glass(radius: 36)
    }
}
