import DevStorageCore
import QuickLookThumbnailing
import SwiftUI

/// What a row like "1,232 smaller photos" stands for: the folders, and the files in each of them.
struct SmallFilesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let summaryID: String
    /// Kept from when the sheet opened, so rows don't jump around while picking.
    @State private var folders: [ItemPart] = []
    @State private var open: String?
    @State private var files: [String: [StorageItem]] = [:]

    var body: some View {
        if let item = model.items.first(where: { $0.id == summaryID }) {
            let noun = item.group == .videos ? "videos" : "photos"
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(item.name), \(Format.size(item.bytes))").font(Theme.display(21, .bold)).tracking(-0.5).accessibilityAddTraits(.isHeader)
                    Text("Each of these \(noun) is under \(Format.size(Int64(model.largeFileThreshold))), so the list adds them up. Open a folder to look at them, then pick the ones you don’t need.")
                        .foregroundStyle(Theme.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.init(top: 24, leading: 28, bottom: 16, trailing: 28))
                if folders.isEmpty {
                    EmptyNotice(title: "Scan again to see the folders", text: "This scan was made before Storage Doctor kept them.").padding(.horizontal, 28)
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(folders, id: \.name) { folder in
                                row(folder)
                                if open == folder.name { list(files[folder.name], item) }
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 12)
                    }
                }
                footer(item)
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.ink)
            .frame(width: 720, height: 580)
            .waterSheet()
            .task {
                folders = MediaSummary.folders(item)
                if folders.count == 1 { await toggle(folders[0].name, item) }
            }
        }
    }

    private func row(_ folder: ItemPart) -> some View {
        HStack(spacing: 12) {
            Button { Task { if let item = model.items.first(where: { $0.id == summaryID }) { await toggle(folder.name, item) } } } label: {
                HStack(spacing: 12) {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).rotationEffect(.degrees(open == folder.name ? 90 : 0)).frame(width: 12)
                    Image(systemName: "folder.fill").font(.system(size: 18)).foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text((folder.name as NSString).lastPathComponent).font(.system(size: 15, weight: .bold)).lineLimit(1)
                        PathText(path: folder.name, lines: 1)
                    }
                    Spacer(minLength: 8)
                    Text(Format.size(folder.bytes)).font(.system(size: 14, weight: .bold)).monospacedDigit()
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(open == folder.name ? "Hides the files" : "Shows the files")
            Button("Open in Finder") { model.openFolder(folder.name) }.glassButton()
        }
        .padding(.horizontal, 8)
        .frame(height: 52)
    }

    @ViewBuilder
    private func list(_ files: [StorageItem]?, _ item: StorageItem) -> some View {
        if let files {
            if files.isEmpty { Text("These files have been moved or changed since the scan.").foregroundStyle(Theme.body).padding(.vertical, 8) }
            ForEach(files) { file in
                HStack(spacing: 12) {
                    Button { model.preview(file) } label: { Thumbnail(path: file.id) }
                        .buttonStyle(.plain)
                        .help("Quick Look")
                        .accessibilityLabel("Preview \(file.name)")
                    Text(file.name).lineLimit(1).truncationMode(.middle).help(file.name)
                    Spacer(minLength: 8)
                    Text(Format.age(file.lastUsed)).foregroundStyle(Theme.body)
                    Text(Format.size(file.bytes)).fontWeight(.bold).monospacedDigit().frame(width: 70, alignment: .trailing)
                    if model.isProtected(file) {
                        PickSwitch(item: file)
                    } else {
                        Toggle("Clean up \(file.name)", isOn: Binding(
                            get: { model.selection.contains(file.id) }, set: { model.setPicked(file, from: item, $0) }
                        ))
                        .toggleStyle(.switch).labelsHidden().tint(Theme.accent).frame(width: 46)
                    }
                }
                .padding(.leading, 52)
                .padding(.trailing, 8)
                .frame(height: 50)
                .contextMenu { ItemMenu(item: file) }
            }
        } else {
            ProgressView().controlSize(.small).padding(8)
        }
    }

    private func footer(_ item: StorageItem) -> some View {
        let picked = model.selectedItems.filter { $0.group == item.group }
        return HStack(spacing: 12) {
            Text(picked.isEmpty ? "Nothing picked" : "\(Format.count(picked.count, item.group == .videos ? "video" : "photo")) picked, \(Format.size(picked.totalBytes))")
                .font(.system(size: 14, weight: .bold))
                .monospacedDigit()
            Spacer()
            PillButton(title: "Done", primary: false, size: 14, height: 36) { dismiss() }.keyboardShortcut(.cancelAction)
            PillButton(title: "Clean up", size: 14, height: 36) { model.show(.review) }.disabled(picked.isEmpty)
        }
        .padding(.init(top: 14, leading: 28, bottom: 18, trailing: 28))
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    private func toggle(_ folder: String, _ item: StorageItem) async {
        if open == folder { open = nil; return }
        open = folder
        files[folder] = await model.smallFiles(in: folder, of: item)
    }
}

/// A small picture of the file, made by Quick Look.
private struct Thumbnail: View {
    let path: String
    @State private var image: CGImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.groove)
            if let image {
                Image(decorative: image, scale: scale).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "photo").foregroundStyle(Theme.muted)
            }
        }
        .frame(width: 42, height: 42)
        .clipShape(.rect(cornerRadius: 8, style: .continuous))
        .task(id: path) {
            let request = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path), size: CGSize(width: 84, height: 84), scale: scale, representationTypes: .thumbnail)
            image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
        }
    }
}
