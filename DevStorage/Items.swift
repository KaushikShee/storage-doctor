import DevStorageCore
import SwiftUI

// What every list of items shares: opening details, menus and the keyboard.

extension View {
    /// Click for details, right-click for actions, and a ring around the current one.
    func itemActions(_ item: StorageItem, radius: CGFloat, details: Bool = true) -> some View {
        modifier(ItemActions(item: item, radius: radius, details: details))
    }

    /// Arrow keys move through the list, Space previews.
    func itemKeys(_ rows: [StorageItem], step: Int = 1) -> some View { modifier(ItemKeys(rows: rows, step: step)) }
}

private struct ItemActions: ViewModifier {
    @Environment(AppModel.self) private var model
    let item: StorageItem
    let radius: CGFloat
    let details: Bool
    @State private var showsDetails = false

    func body(content: Content) -> some View {
        content
            .contentShape(.rect(cornerRadius: radius))
            .overlay {
                if model.inspectedID == item.id {
                    RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Theme.accent, lineWidth: 2.5).allowsHitTesting(false)
                }
            }
            .onTapGesture {
                model.inspectedID = item.id
                if MediaSummary.isSummary(item) { model.browsing = item } else { showsDetails = details }
            }
            .popover(isPresented: $showsDetails, arrowEdge: .leading) { ItemDetails(item: item) }
            .contextMenu { ItemMenu(item: item) }
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: "Show details") {
                model.inspectedID = item.id
                if MediaSummary.isSummary(item) { model.browsing = item } else { showsDetails = details }
            }
    }
}

private struct ItemKeys: ViewModifier {
    @Environment(AppModel.self) private var model
    let rows: [StorageItem]
    let step: Int

    func body(content: Content) -> some View {
        content
            .focusable()
            .focusEffectDisabled()
            .onMoveCommand { direction in
                guard !rows.isEmpty else { return }
                let index = rows.firstIndex { $0.id == model.inspectedID }
                let move = switch direction {
                case .down: step
                case .up: -step
                case .right: 1
                case .left: -1
                default: 0
                }
                model.inspectedID = rows[min(rows.count - 1, max(0, index.map { $0 + move } ?? 0))].id
            }
            .onKeyPress(.space) {
                guard let item = model.inspected, rows.contains(item), item.path != nil else { return .ignored }
                model.preview(item)
                return .handled
            }
    }
}

struct ItemMenu: View {
    @Environment(AppModel.self) private var model
    let item: StorageItem

    var body: some View {
        if let path = item.path {
            Button("Show in Finder") { model.reveal(item) }
            Button("Quick Look") { model.preview(item) }
            Button("Copy Path") { model.copy(path) }
            Divider()
            ProtectButton(item: item, path: path)
        }
    }
}

struct ProtectButton: View {
    @Environment(AppModel.self) private var model
    let item: StorageItem
    let path: String

    var body: some View {
        let rules = model.protections(for: item)
        if rules.isEmpty {
            Button("Protect") { model.protect(path) }
        } else {
            Button("Stop protecting") { rules.forEach(model.unprotect) }
        }
    }
}

/// Where it is, what it costs to lose, and what to do about it.
struct ItemDetails: View {
    @Environment(AppModel.self) private var model
    let item: StorageItem

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(item.name).font(.system(size: 17, weight: .bold)).lineLimit(3)
                Spacer(minLength: 0)
                SizeText(bytes: item.bytes, size: 16)
            }
            if let path = item.path { PathText(path: path, lines: 4).textSelection(.enabled) }
            VStack(alignment: .leading, spacing: 5) {
                SafetyBadge(safety: item.safety)
                if model.isProtected(item) { Text("Protected. Excluded from cleanup.").fontWeight(.semibold) }
                if !item.consequence.isEmpty { Text(item.consequence) }
                if item.selectable, let reason = CleanupPolicy.unavailable(item), ToolKind.of(item) == nil { Text(reason) }
                ForEach(item.facts, id: \.self) { Text($0) }
            }
            .foregroundStyle(Theme.body)
            .fixedSize(horizontal: false, vertical: true)
            if !item.parts.isEmpty { PartsList(parts: Array(item.parts.prefix(6))) }
            if let path = item.path {
                HStack(spacing: 8) {
                    Button("Show in Finder") { model.reveal(item) }
                    Button("Quick Look") { model.preview(item) }
                    ProtectButton(item: item, path: path)
                }
                .glassButton()
            }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(Theme.ink)
        .padding(20)
        .frame(width: 400, alignment: .leading)
        .waterSheet()
    }
}

/// The biggest things inside, as tubes.
struct PartsList: View {
    let parts: [ItemPart]

    var body: some View {
        let largest = Double(max(1, parts.map(\.bytes).max() ?? 1))
        VStack(spacing: 9) {
            ForEach(parts, id: \.self) { part in
                VStack(spacing: 4) {
                    HStack(spacing: 8) {
                        Text(part.name).font(.system(size: 12, weight: .medium, design: .monospaced)).lineLimit(1).truncationMode(.middle).help(part.name)
                        Spacer(minLength: 0)
                        if part.bytes > 0 { Text(Format.size(part.bytes)).font(.system(size: 13, weight: .bold)).monospacedDigit() }
                    }
                    if part.bytes > 0 {
                        GeometryReader { proxy in
                            Capsule().fill(Theme.groove)
                            Capsule().fill(LinearGradient(colors: Theme.tube, startPoint: .top, endPoint: .bottom))
                                .frame(width: max(8, proxy.size.width * Double(part.bytes) / largest))
                        }
                        .frame(height: 8)
                        .accessibilityHidden(true)
                    }
                }
            }
        }
    }
}

extension StorageItem {
    var facts: [String] {
        var facts: [String] = []
        if sharedBytes > 1_000_000 {
            facts.append("\(Format.size(sharedBytes)) more is shared with another item, so removing this alone won’t free it.")
        }
        if logicalBytes > bytes + bytes / 10, logicalBytes - bytes > 100_000_000 {
            facts.append("Reports \(Format.size(logicalBytes)), but takes up \(Format.size(bytes)) on disk.")
        }
        return facts
    }

    var isStale: Bool { lastUsed.map { Date.now.timeIntervalSince($0) > Suggestion.staleAfter } ?? false }
}
