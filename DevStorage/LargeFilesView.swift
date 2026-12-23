import DevStorageCore
import SwiftUI

struct LargeFilesView: View {
    @Environment(AppModel.self) private var model
    @State private var kind: ItemGroup?

    var body: some View {
        let all = model.items(in: .largeFiles)
        let kinds: [(ItemGroup?, String)] = [(nil, "All"), (.videos, "Videos"), (.photos, "Photos"), (.otherFiles, "Other"), (.appData, "App data")]
            .filter { kind, _ in kind == nil || all.contains { $0.group == kind } }
        let items = kind.map { kind in all.filter { $0.group == kind } } ?? all
        Page(title: "Large files, " + Format.size(model.total(.largeFiles)), text: "These are yours, so nothing is picked for you.", surface: 0.86) {
            if all.isEmpty {
                EmptyNotice(title: "No large files found", text: "Nothing is over \(Format.size(Int64(model.largeFileThreshold))). You can lower that in Settings.")
            } else {
                KindTabs(label: "Kind of file", kinds: kinds.map { kind, title in
                    (kind, "\(title) \(Format.size(all.filter { kind == nil || $0.group == kind }.totalBytes))")
                }, selection: $kind)
                .frame(maxWidth: CGFloat(kinds.count) * 168)
                list(items)
            }
        }
    }

    private func list(_ items: [StorageItem]) -> some View {
        let largest = Double(max(1, items.first?.bytes ?? 1))
        return ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(items) { item in
                    HStack(spacing: 16) {
                        Image(systemName: Self.icon(item))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color(hex: 0x14202E))
                            .frame(width: 32, height: 32)
                            .background(Self.tile(item).gradient, in: .rect(cornerRadius: 11, style: .continuous))
                            .accessibilityHidden(true)
                        Text(item.name).font(.system(size: 15, weight: .bold)).lineLimit(1).truncationMode(.middle).help(item.name)
                            .frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
                        Group {
                            if let path = item.path {
                                PathText(path: (path as NSString).deletingLastPathComponent, color: Theme.ink, lines: 1)
                            } else {
                                Text("In \(Format.count(MediaSummary.folders(item).count, "folder"))").fontWeight(.medium).opacity(MediaSummary.folders(item).isEmpty ? 0 : 1)
                            }
                        }
                        .frame(width: 150, alignment: .leading)
                        Tube(fraction: Double(item.bytes) / largest, colors: item.group == .videos || item.group == .photos ? Theme.tube : Theme.greyTube)
                            .frame(minWidth: 90, maxWidth: 300)
                        Text(item.lastUsed == nil ? "" : Format.age(item.lastUsed)).fontWeight(.medium).frame(width: 100, alignment: .leading)
                        SizeText(bytes: item.bytes, size: 16).frame(width: 86, alignment: .trailing)
                        if MediaSummary.isSummary(item) {
                            Button { model.browsing = item } label: { Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).frame(width: 14, height: 14) }
                                .glassButton()
                                .frame(width: 46)
                                .help("See the folders and files")
                                .accessibilityLabel("See the folders and files in \(item.name)")
                        } else {
                            PickSwitch(item: item)
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 46)
                    .itemActions(item, radius: 16)
                }
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 10)
        }
        .scrollIndicators(.never)
        .itemKeys(items)
        .clipShape(.rect(cornerRadius: 40, style: .continuous))
        .frame(maxHeight: CGFloat(items.count) * 46 + 24)
        .glass(radius: 40)
        .padding(.bottom, Clearance.dock)
    }

    private static func icon(_ item: StorageItem) -> String {
        switch item.group {
        case .videos: "play.fill"
        case .photos: "photo.fill"
        case .appData: "shippingbox.fill"
        default: "doc.fill"
        }
    }

    private static func tile(_ item: StorageItem) -> Color {
        switch item.group {
        case .videos: Color(hex: 0xB5D3F0)
        case .photos: Color(hex: 0xD9E9F8)
        default: Color(hex: 0xD3DCE5)
        }
    }
}
