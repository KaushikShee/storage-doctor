import DevStorageCore
import SwiftUI

/// Everything cleaned up in the last 30 days: where it went, what stayed, and the way back.
struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmsClear = false

    private enum Record: Identifiable {
        case trash(MoveReceipt), tool(ToolReceipt)
        var id: UUID { switch self { case .trash(let move): move.id; case .tool(let removal): removal.id } }
        var date: Date { switch self { case .trash(let move): move.date; case .tool(let removal): removal.date } }
    }

    private struct Headline { let title: String, text: String, bytes: Int64, note: String, level: Double, waiting: Bool }

    private var records: [Record] {
        (model.receipts.map(Record.trash) + model.toolReceipts.map(Record.tool)).sorted { $0.date > $1.date }
    }

    var body: some View {
        let records = records, headline = headline(records.first)
        Page(title: headline.title, text: headline.text, corner: .none) {
            HStack(alignment: .center, spacing: 44) {
                orb(headline).frame(minWidth: 260, maxWidth: 480)
                VStack(spacing: 14) {
                    FittingScroll {
                        GlassGroup {
                            VStack(spacing: 14) {
                                if records.isEmpty { EmptyNotice(title: "No cleanups yet", text: "What you clean up is listed here for 30 days.") }
                                ForEach(records) { record in
                                    switch record {
                                    case .trash(let move): MoveReceiptCard(receipt: move)
                                    case .tool(let removal): RemovalReceipt(receipt: removal)
                                    }
                                }
                            }
                        }
                    }
                    buttons(headline, records)
                }
                .frame(minWidth: 560)
            }
            .padding(.leading, 20)
            .padding(.bottom, Clearance.dock)
        }
        .confirmationDialog("Clear the history?", isPresented: $confirmsClear) {
            Button("Clear history", role: .destructive) { model.clearHistory() }
        } message: {
            Text("Files in the Trash stay there, but Storage Doctor can no longer put them back for you.")
        }
    }

    private func headline(_ latest: Record?) -> Headline {
        let free = model.capacity?.free ?? 0
        func breathe(_ text: String) -> Headline { Headline(title: "Ahh, room to breathe", text: text, bytes: free, note: "free", level: 0, waiting: false) }
        switch latest {
        case .trash(let move) where move.moved.isEmpty:
            return Headline(title: "Nothing was moved", text: "Each item below says why it stayed.", bytes: free, note: "free", level: 0, waiting: false)
        case .trash(let move) where move.bytesInTrash == 0:
            return Headline(title: "Everything is back in place", text: "Nothing from that cleanup is left in the Trash.", bytes: free, note: "free", level: 0, waiting: false)
        case .trash(let move) where model.emptied.contains(move.id):
            return breathe("These have left the Trash, so the space is yours again.")
        case .trash(let move):
            return Headline(title: "Ready to pull the plug?", text: "Your Mac gets the space back when you empty the Trash. That part can’t be undone, so Storage Doctor leaves it to you.",
                            bytes: move.bytesInTrash, note: "in the Trash", level: 0.72, waiting: true)
        case .tool(let removal) where removal.removed.isEmpty:
            let working = removal.entries.contains { $0.outcome == .pending }
            return Headline(title: working ? "Xcode is still working" : "Nothing was deleted", text: working ? "Scan again in a while to see the result." : "Each item below says why it stayed.",
                            bytes: free, note: "free", level: 0, waiting: false)
        case .tool(let removal): return breathe("\(Format.size(removal.bytes)) deleted by the tools that made it. Each item below says how to get it again.")
        case nil: return Headline(title: "Cleanup history", text: "Nothing has been cleaned up in the last 30 days.", bytes: free, note: "free", level: 0, waiting: false)
        }
    }

    private func orb(_ headline: Headline) -> some View {
        let parts = Format.parts(headline.bytes)
        return WaterOrb(level: headline.level, color: Theme.blueWater) {
            VStack(spacing: 8) {
                Text(parts.number).font(Theme.display(84, .bold)).tracking(-5).monospacedDigit().contentTransition(.numericText())
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text("\(parts.unit) \(headline.note)").font(.system(size: 19, weight: .bold))
            }
            .padding(.horizontal, 36)
        }
        .animation(.spring(duration: 1.6, bounce: 0), value: headline.level)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func buttons(_ headline: Headline, _ records: [Record]) -> some View {
        HStack(spacing: 12) {
            if headline.waiting {
                PillButton(title: "Open Trash", size: 18, height: 54, wide: true) { model.openTrash() }
                if case .trash(let move)? = records.first {
                    PillButton(title: "Put it all back", primary: false, size: 16, height: 54) { model.putBack(move) }
                }
            } else {
                PillButton(title: "Back to the surface", size: 18, height: 54, wide: true) { model.show(.overview) }
            }
            if !records.isEmpty { PillButton(title: "Clear history", primary: false, size: 14, height: 54) { confirmsClear = true } }
        }
    }
}

/// One finished move to the Trash.
private struct MoveReceiptCard: View {
    @Environment(AppModel.self) private var model
    let receipt: MoveReceipt

    var body: some View {
        let emptied = model.emptied.contains(receipt.id)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(receipt.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 16, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Text(summary).foregroundStyle(Theme.body)
                Spacer()
                if receipt.bytesInTrash > 0, !emptied, receipt.id != model.receipts.first?.id {
                    Button("Put it all back") { model.putBack(receipt) }.glassButton()
                }
            }
            .padding(.bottom, 4)
            ForEach(receipt.entries) { entry in
                let returnable = entry.inTrash && !emptied
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.item.name).fontWeight(.bold)
                        ForEach(entry.pieces.isEmpty ? [entry.item.path ?? ""] : entry.pieces.map(\.original), id: \.self) { PathText(path: $0) }
                        if let reason = entry.reason { Text(reason + ".").foregroundStyle(Theme.body).fixedSize(horizontal: false, vertical: true) }
                    }
                    Spacer(minLength: 12)
                    Text(status(entry, emptied)).foregroundStyle(Theme.body)
                    Text(Format.size(entry.pieces.isEmpty ? entry.item.bytes : entry.bytes)).monospacedDigit().frame(width: 72, alignment: .trailing)
                    if returnable { Button("Put back") { model.putBack(receipt, only: entry) }.glassButton() }
                }
                .padding(.vertical, 10)
                if entry.id != receipt.entries.last?.id { Rectangle().fill(Theme.hairline).frame(height: 1) }
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 20)
        .glass(radius: 36)
    }

    private func status(_ entry: MoveReceipt.Entry, _ emptied: Bool) -> String {
        switch entry.outcome {
        case .moved: !entry.inTrash ? "Back in place" : emptied ? "Gone from the Trash" : "In the Trash"
        case .skipped: "Skipped"
        case .failed: entry.pieces.isEmpty ? "Failed" : "Partly moved"
        }
    }

    private var summary: String {
        let skipped = receipt.entries.filter { $0.outcome == .skipped }.count
        let failed = receipt.entries.filter { $0.outcome == .failed }.count
        return ["\(receipt.moved.count) moved", skipped > 0 ? "\(skipped) skipped" : nil, failed > 0 ? "\(failed) failed" : nil,
                receipt.stopped ? "stopped early" : nil].compactMap { $0 }.joined(separator: ", ")
    }
}

/// One finished run of tool removals.
private struct RemovalReceipt: View {
    @Environment(AppModel.self) private var model
    let receipt: ToolReceipt

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(receipt.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 16, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Text(summary).foregroundStyle(Theme.body)
                Spacer()
            }
            .padding(.bottom, 4)
            if let before = receipt.freeBefore, let after = receipt.freeAfter {
                Text("Free space went from \(Format.size(before)) to \(Format.size(after)). Other apps change this too, and macOS can take a while to update it.")
                    .foregroundStyle(Theme.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(receipt.entries) { entry in
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.item.name).fontWeight(.bold)
                        PathText(path: entry.kind == .cache ? entry.item.path ?? entry.id : entry.id)
                        if let reason = entry.reason { Text(reason + ".").foregroundStyle(Theme.body).fixedSize(horizontal: false, vertical: true) }
                        if entry.outcome == .removed {
                            Text(entry.recovery).foregroundStyle(Theme.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 12)
                    Text(status(entry)).foregroundStyle(Theme.body)
                    Text(Format.size(entry.bytes)).monospacedDigit().frame(width: 72, alignment: .trailing)
                }
                .padding(.vertical, 10)
                if entry.id != receipt.entries.last?.id { Rectangle().fill(Theme.hairline).frame(height: 1) }
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 20)
        .glass(radius: 36)
    }

    private func status(_ entry: ToolReceipt.Entry) -> String {
        switch entry.outcome {
        case .removed: entry.kind == .cache ? "Cleared" : "Deleted"
        case .pending: "Pending"
        case .skipped: "Skipped"
        case .failed: "Failed"
        case .unknown: "Not confirmed"
        }
    }

    private var summary: String {
        let names: [(ToolReceipt.Outcome, String)] = [(.removed, "deleted"), (.pending, "pending"), (.skipped, "skipped"), (.failed, "failed"), (.unknown, "not confirmed")]
        let parts = names.compactMap { outcome, name in
            let count = receipt.entries.filter { $0.outcome == outcome }.count
            return count > 0 ? "\(count) \(name)" : nil
        }
        return (parts + (receipt.stopped ? ["stopped early"] : [])).joined(separator: ", ")
    }
}
