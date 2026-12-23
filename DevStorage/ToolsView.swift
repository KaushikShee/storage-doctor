import DevStorageCore
import SwiftUI

struct ToolsView: View {
    @Environment(AppModel.self) private var model
    @State private var picked = ItemGroup.toolCaches

    private static let groups: [(ItemGroup, String)] = [
        (.containers, "Containers"), (.toolCaches, "Caches"), (.toolInstalls, "Installed tools"), (.aiModels, "AI models"), (.buildFolders, "Build folders"),
    ]

    var body: some View {
        let present = Self.groups.filter { !model.items(in: $0.0).isEmpty }
        let current = present.contains { $0.0 == picked } ? picked : present.first?.0 ?? .toolCaches
        let items = model.items(in: current)
        Page(title: "Docker and tools, " + Format.size(model.total(.tools)),
             text: "Install files from everything outside Xcode and Node. Tap a bubble to look inside.") {
            if present.isEmpty {
                EmptyNotice(title: "No tool data found", text: "Either none of the known tools are installed, or this place was left out of the scan.")
            } else {
                HStack(spacing: 18) {
                    KindTabs(label: "Kind of tool data", kinds: present.map { ($0.0, "\($0.1) \(Format.size(model.items(in: $0.0).totalBytes))") },
                             selection: Binding(get: { current }, set: { picked = $0 }))
                        .frame(maxWidth: CGFloat(present.count) * 206)
                    if let note = model.notes.first(where: { $0.path.contains("com.docker.docker") }) {
                        Text("Docker wasn’t measured. \(note.message).").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.body)
                    }
                }
                VStack(spacing: 14) {
                    row(items).id(current)
                    if let open = model.inspected.flatMap({ items.contains($0) ? $0 : nil }) ?? items.first { panel(open) }
                }
                .padding(.bottom, Clearance.dock)
                .itemKeys(items)
            }
        }
    }

    private func row(_ items: [StorageItem]) -> some View {
        GeometryReader { proxy in
            let most = max(90, min(300, proxy.size.height - 60)), largest = Double(max(1, items.first?.bytes ?? 1))
            ScrollViewReader { scroller in
                ScrollView(.horizontal) {
                    HStack(alignment: .bottom, spacing: 22) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            bubble(item, index, max(68, most * (Double(item.bytes) / largest).squareRoot()), open: item.id == (model.inspected.flatMap { items.contains($0) ? $0 : nil } ?? items.first)?.id)
                                .id(item.id)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
                    .frame(minWidth: proxy.size.width, minHeight: proxy.size.height, alignment: .bottomLeading)
                }
                .scrollIndicators(.never)
                .scrollClipDisabled()
                .onChange(of: model.inspectedID) { _, id in if let id { withAnimation { scroller.scrollTo(id) } } }
            }
        }
    }

    private func bubble(_ item: StorageItem, _ index: Int, _ diameter: CGFloat, open: Bool) -> some View {
        VStack(spacing: 12) {
            Bubble(safety: item.safety, diameter: diameter, order: index) { model.inspectedID = item.id } label: {
                let parts = Format.parts(item.bytes)
                VStack(spacing: 0) {
                    Text(parts.number).font(Theme.display(max(14, diameter * 0.2))).tracking(-diameter * 0.005).lineLimit(1).minimumScaleFactor(0.6)
                    Text(parts.unit).font(.system(size: diameter > 110 ? 12 : 10, weight: .semibold))
                }
                .foregroundStyle(Theme.ink)
            }
            .accessibilityLabel("\(item.name), \(Format.size(item.bytes))")
            .contextMenu { ItemMenu(item: item) }
            Text(item.name)
                .font(.system(size: 14, weight: .bold))
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(open ? .white : Theme.ink)
                .padding(.horizontal, 13)
                .frame(maxWidth: 190)
                .frame(height: 30)
                .fixedSize(horizontal: true, vertical: false)
                .background { if open { Capsule().fill(Theme.primary.gradient) } }
                .glass(.capsule)
        }
        .overlay(alignment: .topTrailing) {
            if model.selection.contains(item.id) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 22))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Theme.accent)
                    .accessibilityLabel("Picked")
            }
        }
    }

    private func panel(_ item: StorageItem) -> some View {
        HStack(spacing: 36) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.name).font(Theme.display(24, .bold)).tracking(-0.6).lineLimit(1).minimumScaleFactor(0.6).truncationMode(.middle)
                PathText(path: item.path ?? "").textSelection(.enabled)
            }
            .frame(width: 320, alignment: .leading)
            VStack(alignment: .leading, spacing: 5) {
                Text(item.detail).font(.system(size: 17, weight: .bold))
                Text((item.safety == .rebuilds ? "Rebuilds itself. " : "") + item.consequence + (item.consequence.hasSuffix(".") ? "" : "."))
                    .font(.system(size: 15, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 12) {
                HStack(spacing: 12) {
                    Text("Clean up \(Format.size(item.bytes))").font(.system(size: 15, weight: .bold)).monospacedDigit()
                    PickSwitch(item: item)
                }
                HStack(spacing: 8) {
                    Button("Show in Finder") { model.reveal(item) }
                    ProtectButton(item: item, path: item.path ?? "")
                }
                .glassButton()
            }
        }
        .padding(.horizontal, 34)
        .frame(height: 138)
        .glass(radius: 46)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Selected tool")
    }
}
