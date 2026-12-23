import DevStorageCore
import SwiftUI

/// The exact, frozen list. Its button says how many items will move.
struct MoveSheet: View {
    @Environment(AppModel.self) private var model
    let plan: TrashPlan

    private var count: String { Format.count(plan.moves.count, "item") }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text(plan.moves.isEmpty ? "None of these can move right now" : "Move \(count) to the Trash?")
                    .font(Theme.display(21, .bold))
                    .tracking(-0.5)
                    .accessibilityAddTraits(.isHeader)
                if !plan.moves.isEmpty {
                    Text("That is \(Format.size(plan.bytes)). It still takes up space until you empty the Trash. Until then you can put it back.")
                        .foregroundStyle(Theme.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.init(top: 22, leading: 24, bottom: 14, trailing: 24))
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(plan.moves) { move in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(move.item.name).fontWeight(.semibold)
                                Spacer()
                                Text(Format.size(move.bytes)).monospacedDigit()
                            }
                            ForEach(move.targets, id: \.self) { PathText(path: $0.path).textSelection(.enabled) }
                            Text(([move.item.consequence, move.keeps].compactMap { $0 }.filter { !$0.isEmpty }).joined(separator: ". ") + ".")
                                .foregroundStyle(Theme.body)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 10)
                        Rectangle().fill(Theme.hairline).frame(height: 1)
                    }
                    if !plan.refused.isEmpty {
                        Text("Staying, \(Format.count(plan.refused.count, "item"))")
                            .fontWeight(.semibold)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.init(top: 18, leading: 0, bottom: 4, trailing: 0))
                        ForEach(plan.refused) { refused in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(refused.item.name).fontWeight(.medium)
                                Text(refused.reason + ".").foregroundStyle(Theme.body).fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.vertical, 7)
                        }
                    }
                }
                .padding(.horizontal, 24)
            }
            .frame(minHeight: 120, maxHeight: 380)
            HStack(spacing: 10) {
                if model.isMoving {
                    ProgressView(value: Double(model.movedSoFar), total: Double(max(1, plan.moves.count))).frame(width: 160)
                    Text("\(model.movedSoFar) of \(plan.moves.count)").monospacedDigit().foregroundStyle(Theme.body)
                }
                Spacer()
                // Return cancels: moving takes a deliberate click.
                PillButton(title: model.isMoving ? "Stop" : plan.moves.isEmpty ? "Close" : "Cancel", primary: false, size: 14, height: 36) { model.cancelMove() }
                    .keyboardShortcut(.cancelAction)
                if !plan.moves.isEmpty {
                    PillButton(title: "Move \(count) to Trash", size: 14, height: 36) { model.performMove() }
                        .disabled(model.isBusy)
                }
            }
            .padding(.init(top: 14, leading: 24, bottom: 18, trailing: 24))
            .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(Theme.ink)
        .frame(width: 620)
        .waterSheet()
        .interactiveDismissDisabled(model.isMoving)
    }
}
