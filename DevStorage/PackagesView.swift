import DevStorageCore
import SwiftUI

struct PackagesView: View {
    @Environment(AppModel.self) private var model
    @State private var showsAll = false
    private static let first = 8

    var body: some View {
        let projects = model.items(in: .nodeModules), caches = model.items(in: .packageCaches)
        let rows = showsAll || projects.count <= Self.first + 1 ? projects : Array(projects.prefix(Self.first))
        let rest = projects.dropFirst(rows.count)
        Page(title: "Node packages, " + Format.size(model.total(.packages)), text: subtitle(projects, Array(rest))) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if projects.isEmpty {
                        EmptyNotice(title: "No node_modules found", text: "Add the folders where you keep projects in Settings, then scan again.")
                    } else {
                        HStack(alignment: .top, spacing: 16) {
                            VStack(alignment: .leading, spacing: 14) {
                                GlassGroup {
                                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 196), spacing: 14)], spacing: 14) {
                                        ForEach(rows) { ProjectCard(item: $0, largest: projects[0].bytes) }
                                    }
                                }
                                if !rest.isEmpty {
                                    PillButton(title: "Show all \(projects.count) projects", primary: false) { withAnimation(.snappy) { showsAll = true } }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            PackagePanel(item: model.inspected.flatMap { projects.contains($0) ? $0 : nil } ?? projects[0]).frame(width: 304)
                        }
                        .itemKeys(rows, step: 4)
                    }
                    if !caches.isEmpty { CachePanel(caches: caches) }
                }
                .padding(3)
                .padding(.bottom, Clearance.dock)
            }
            .scrollClipDisabled()
            .scrollIndicators(.never)
        }
    }

    private func subtitle(_ projects: [StorageItem], _ rest: [StorageItem]) -> String {
        guard !projects.isEmpty else { return "Your projects, and the caches your package managers keep out of sight." }
        let stale = projects.filter(\.isStale).count
        return (stale == 0 ? "You’ve worked on every project in the last 90 days." : "Blue projects haven’t been touched in 90 days.")
            + (rest.isEmpty ? "" : " \(Format.count(rest.count, "smaller one")) \(rest.count == 1 ? "adds" : "add") \(Format.size(rest.totalBytes)).")
    }
}

/// A project as a glass of water: the fuller, the bigger. Blue when it hasn't been touched for a while.
private struct ProjectCard: View {
    let item: StorageItem
    let largest: Int64

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.name).font(.system(size: 15, weight: .bold)).lineLimit(1).truncationMode(.middle).help(item.name)
            Text(Format.age(item.lastUsed)).font(.system(size: 13, weight: .medium))
            Spacer(minLength: 0)
            HStack(alignment: .bottom) {
                SizeText(bytes: item.bytes, size: 27)
                Spacer(minLength: 4)
                PickSwitch(item: item)
            }
        }
        .padding(.init(top: 18, leading: 20, bottom: 16, trailing: 14))
        .frame(height: 176)
        .background {
            WaterFill(level: 0.10 + 0.50 * Double(item.bytes) / Double(max(1, largest)), color: item.isStale ? Theme.blueWater : Theme.clearWater)
                .opacity(item.isStale ? 0.9 : 0.7)
                .clipShape(.rect(cornerRadius: 28, style: .continuous))
                .padding(3)
        }
        .glass(radius: 31, interactive: true)
        .itemActions(item, radius: 31, details: false)
    }
}

private struct PackagePanel: View {
    @Environment(AppModel.self) private var model
    let item: StorageItem

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.system(size: 19, weight: .bold)).lineLimit(2).accessibilityAddTraits(.isHeader)
                Text(Format.count(item.count ?? 0, "package") + (item.detail == "Unknown" ? "" : " with \(item.detail)")).fontWeight(.medium)
            }
            PartsList(parts: Array(item.parts.prefix(4)))
            ForEach(item.facts, id: \.self) {
                Text($0).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.body).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let command = item.restoreCommand {
                VStack(alignment: .leading, spacing: 5) {
                    Text("To bring it back").font(.system(size: 13, weight: .semibold))
                    HStack {
                        Text(command).textSelection(.enabled)
                        Spacer()
                        Button { model.copy(command) } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Copy command")
                    }
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 40)
                    .background(Theme.code, in: .capsule)
                }
            }
            HStack(spacing: 8) {
                Button("Show in Finder") { model.reveal(item) }
                ProtectButton(item: item, path: item.path ?? "")
            }
            .glassButton()
        }
        .padding(.init(top: 24, leading: 24, bottom: 20, trailing: 24))
        .frame(maxWidth: .infinity, minHeight: 366, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .glass(radius: 36)
        .animation(.spring(duration: 0.6), value: item.id)
    }
}

private struct CachePanel: View {
    let caches: [StorageItem]

    var body: some View {
        let largest = Double(max(1, caches.map(\.bytes).max() ?? 1))
        VStack(alignment: .leading, spacing: 16) {
            Text("\(Format.size(caches.totalBytes)) more is hidden in download caches")
                .font(.system(size: 16, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 28, alignment: .top)], alignment: .leading, spacing: 18) {
                ForEach(caches) { cache in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            Text(cache.name).font(.system(size: 15, weight: .bold)).lineLimit(1)
                            Spacer(minLength: 0)
                            SizeText(bytes: cache.bytes, size: 15)
                            PickSwitch(item: cache)
                        }
                        Tube(fraction: Double(cache.bytes) / largest, height: 22)
                        PathText(path: cache.path ?? "", color: Theme.ink, lines: 1)
                    }
                    .padding(6)
                    .itemActions(cache, radius: 16)
                }
            }
        }
        .padding(.init(top: 20, leading: 22, bottom: 16, trailing: 22))
        .glass(radius: 36)
        .itemKeys(caches)
    }
}
