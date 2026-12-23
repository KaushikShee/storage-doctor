import DevStorageCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Format.binaryUnitsKey) private var binaryUnits = false

    var body: some View {
        @Bindable var model = model
        Form {
            SwiftUI.Section {
                Picker("Show sizes in", selection: $binaryUnits) {
                    Text("GB, like Finder").tag(false)
                    Text("GiB").tag(true)
                }
                Picker("List files over", selection: $model.largeFileThreshold) {
                    ForEach([100, 250, 500, 1000, 5000], id: \.self) { Text(Format.size(Int64($0) * 1_000_000)).tag($0 * 1_000_000) }
                }
            } footer: {
                Text("A new file size or folder applies from the next scan.").foregroundStyle(.secondary)
            }
            SwiftUI.Section("Project folders") { FolderList(kind: .projects) }
            SwiftUI.Section("Protected folders") { FolderList(kind: .protected) }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 520)
    }
}

/// An editable list of folders, used in Settings and before a scan.
struct FolderList: View {
    enum Kind { case projects, protected }
    @Environment(AppModel.self) private var model
    let kind: Kind

    var body: some View {
        let folders = kind == .projects ? model.projectRoots : model.protectedFolders
        VStack(alignment: .leading, spacing: 8) {
            Text(kind == .projects ? "Storage Doctor looks inside these for node_modules, build folders and exported apps."
                 : "These stay visible but can never be selected.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(folders, id: \.self) { folder in
                HStack {
                    PathText(path: folder)
                    Spacer()
                    Button { remove(folder) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(folder)")
                }
            }
            Button("Add folder…") {
                if kind == .projects { model.addProjectRoots() } else { model.chooseFolders(prompt: "Protect").forEach(model.protect) }
            }
        }
    }

    private func remove(_ folder: String) {
        if kind == .projects { model.projectRoots.removeAll { $0 == folder } } else { model.unprotect(folder) }
    }
}
