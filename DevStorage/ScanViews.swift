import DevStorageCore
import SwiftUI

struct SetupView: View {
    @Environment(AppModel.self) private var model
    @State private var editsFolders = false

    var body: some View {
        GeometryReader { proxy in
            let ball = min(270, proxy.size.height * 0.33)
            VStack(spacing: 0) {
                VStack(spacing: 10) {
                    Text("What’s your Mac hiding?")
                        .font(Theme.display(44, .bold))
                        .tracking(-1.6)
                        .accessibilityAddTraits(.isHeader)
                    Text("Take a dive and see every hidden development file in one place.").font(.system(size: 17, weight: .medium))
                }
                .padding(.top, 52)
                Spacer(minLength: 12)
                Bubble(safety: .rebuilds, diameter: ball) { model.startScan() } label: {
                    VStack(spacing: 6) {
                        Text("Dive in").font(Theme.display(34, .bold)).tracking(-1)
                        Text("Start the scan").font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(Theme.ink)
                }
                .background { SonarRings(diameter: ball) }
                .keyboardShortcut(.defaultAction)
                .disabled(model.places.isEmpty)
                Spacer(minLength: 12)
                GlassGroup {
                    HStack(spacing: 12) {
                        chip(.projects, "Project folders", rootsText)
                        chip(.xcode, "Xcode", "Builds, simulators, exports")
                        chip(.packageCaches, "Package caches", "npm, pnpm, Yarn, Bun")
                        chip(.tools, "Tools", "Docker, Homebrew, Pods, Gradle, pip")
                        chip(.leftovers, "Leftovers", "Data from deleted apps")
                        chip(.largeFiles, "Large files", "Photos and videos over \(Format.size(Int64(model.largeFileThreshold)))")
                    }
                }
                .padding(.horizontal, 28)
                HStack(spacing: 14) {
                    access
                    PillButton(title: "Choose folders", primary: false, size: 14, height: 40) { editsFolders = true }
                        .popover(isPresented: $editsFolders) { FolderList(kind: .projects).padding(18).frame(width: 370).foregroundStyle(Theme.ink).waterSheet() }
                    if !model.items.isEmpty {
                        PillButton(title: "Back to results", primary: false, size: 14, height: 40) { model.phase = .results }
                    }
                }
                .padding(.vertical, 26)
            }
            .frame(maxWidth: .infinity)
        }
        .overlay(alignment: .topTrailing) { SettingsButton().padding(.init(top: 14, leading: 0, bottom: 0, trailing: 24)) }
        .background { SurfaceBackdrop(line: 0.50, sunAt: 0.5) }
    }

    private var access: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Full Disk Access is \(model.hasFullDiskAccess ? "on" : "off")").font(.system(size: 16, weight: .bold))
                Text(model.hasFullDiskAccess ? "Every hidden folder will be counted." : "Without it, some hidden folders get skipped. A scan never deletes anything.")
                    .font(.system(size: 13, weight: .medium))
            }
            if !model.hasFullDiskAccess { PillButton(title: "Open Settings") { model.openFullDiskAccessSettings() } }
        }
        .padding(.leading, 32)
        .padding(.trailing, model.hasFullDiskAccess ? 32 : 18)
        .frame(height: 76)
        .glass(.capsule)
    }

    private var rootsText: String {
        let names = model.projectRoots.map(Format.path)
        return names.isEmpty ? "No folders yet" : "In " + (names.count > 2 ? "\(names[0]) and \(names.count - 1) more" : names.joined(separator: ", "))
    }

    private func chip(_ place: Place, _ title: String, _ text: String) -> some View {
        Toggle(isOn: Binding(get: { model.places.contains(place) }, set: { on in
            if on { model.places.insert(place) } else { model.places.remove(place) }
        })) { EmptyView() }
            .toggleStyle(ChipStyle(title: title, text: text))
            .accessibilityLabel("\(title). \(text)")
    }

    private struct ChipStyle: ToggleStyle {
        let title: String
        let text: String

        func makeBody(configuration: Configuration) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 15, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    Toggle("", isOn: configuration.$isOn).toggleStyle(.switch).labelsHidden().tint(Theme.accent).controlSize(.small)
                }
                Spacer(minLength: 0)
                Text(text).font(.system(size: 13, weight: .medium)).lineLimit(2).foregroundStyle(Theme.body)
            }
            .padding(.init(top: 16, leading: 18, bottom: 15, trailing: 14))
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 104)
            .glass(radius: 30, interactive: true)
            .contentShape(.rect(cornerRadius: 30))
            .onTapGesture { configuration.isOn.toggle() }
        }
    }
}

struct ScanningView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let active = Place.allCases.filter { model.placeStates[$0] != .off }
        let done = active.count { model.placeStates[$0] == .done }
        let half = (active.count + 1) / 2
        let share = (Double(done) + 0.5) / (Double(active.count) + 0.5)
        VStack(spacing: 0) {
            Text("Diving through your disk")
                .font(Theme.display(33, .bold))
                .tracking(-1)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 44)
            Text(Format.path(model.currentPath))
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.body)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 560, minHeight: 18)
                .padding(.top, 8)
                .accessibilityHidden(true)
            HStack(spacing: 44) {
                steps(Array(active.prefix(half)))
                orb(share)
                steps(Array(active.dropFirst(half)))
            }
            .frame(maxHeight: .infinity)
            .padding(.horizontal, 40)
            HStack(spacing: 14) {
                PillButton(title: "See results so far", size: 17, height: 50) { model.phase = .results }
                    .disabled(model.items.isEmpty)
                PillButton(title: "Stop", primary: false, size: 16, height: 50) { model.stopScan() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.bottom, 44)
        }
        .frame(maxWidth: .infinity)
        .background { LagoonBackdrop(fizz: true) }
    }

    private func orb(_ share: Double) -> some View {
        let parts = Format.parts(model.items.totalBytes)
        return WaterOrb(level: 0.08 + share * 0.74, color: Theme.blueWater) {
            VStack(spacing: 8) {
                Text(parts.number).font(Theme.display(66, .bold)).tracking(-3).monospacedDigit().contentTransition(.numericText())
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text("\(parts.unit) found").font(.system(size: 16, weight: .bold))
            }
            .padding(.horizontal, 24)
        }
        .frame(maxWidth: 440)
        .background { GeometryReader { proxy in SonarRings(diameter: proxy.size.width).position(x: proxy.size.width / 2, y: proxy.size.height / 2) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Scan progress")
        .accessibilityValue("\(Int(share * 100)) percent, \(Format.size(model.items.totalBytes)) found")
    }

    private func steps(_ places: [Place]) -> some View {
        VStack(spacing: 40) {
            ForEach(places) { place in
                let state = model.placeStates[place] ?? .waiting
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title(place)).font(.system(size: 16, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                        Text(state == .done ? "Found" : state == .running ? "Diving…" : "Up next").fontWeight(.medium)
                    }
                    Spacer(minLength: 0)
                    Text(state == .waiting ? "…" : Format.size(bytes(place)))
                        .font(Theme.display(14))
                        .monospacedDigit()
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(state == .done ? Color(nsColor: Theme.blueWater) : .white.opacity(0.18), in: .capsule)
                }
                .padding(.leading, 26)
                .padding(.trailing, 18)
                .frame(minWidth: 230, maxWidth: 290)
                .frame(height: 84)
                .glass(.capsule)
                .scaleEffect(state == .running ? 1.07 : 1)
                .opacity(state == .waiting ? 0.75 : 1)
                .animation(.spring(duration: 0.6, bounce: 0.5), value: state)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func title(_ place: Place) -> String {
        switch place {
        case .leftovers: "Leftovers"
        case .largeFiles: "Large files"
        default: place.title
        }
    }

    private func bytes(_ place: Place) -> Int64 {
        switch place {
        case .projects: model.items(in: .nodeModules, .buildFolders).totalBytes
        case .xcode: model.total(.xcode)
        case .packageCaches: model.items(in: .packageCaches).totalBytes
        case .tools: model.items(in: .containers, .toolCaches, .toolInstalls, .aiModels).totalBytes
        case .leftovers: model.total(.leftovers)
        case .largeFiles: model.total(.largeFiles)
        }
    }
}
