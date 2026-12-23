import DevStorageCore
import SwiftUI

/// Confirms removals that can't be undone. Kept apart from the Trash, and Return never confirms it.
struct RemovalSheet: View {
    @Environment(AppModel.self) private var model
    let plan: ToolPlan

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text(plan.actions.isEmpty ? "None of these can be deleted right now" : question)
                    .font(Theme.display(21, .bold))
                    .tracking(-0.5)
                    .accessibilityAddTraits(.isHeader)
                ForEach(warnings, id: \.self) {
                    Text($0).foregroundStyle(Theme.body).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.init(top: 22, leading: 24, bottom: 14, trailing: 24))
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(plan.actions) { action in
                        row(action)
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
                if model.isRemoving {
                    ProgressView(value: Double(model.removedSoFar), total: Double(max(1, plan.actions.count))).frame(width: 140)
                    Text(model.isStopping ? "Stopping after this one" : "\(model.removedSoFar) of \(plan.actions.count)")
                        .monospacedDigit()
                        .foregroundStyle(Theme.body)
                }
                Spacer()
                PillButton(title: model.isRemoving ? "Stop" : plan.actions.isEmpty ? "Close" : "Cancel", primary: false, size: 14, height: 36) { model.cancelRemoval() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(model.isStopping)
                if !plan.actions.isEmpty {
                    PillButton(title: verb, size: 14, height: 36) { model.performRemoval() }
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
        .interactiveDismissDisabled(model.isRemoving)
    }

    /// "Delete 3 simulators", "Clear 2 caches", or "Delete 5 items" for a mix.
    private var verb: String {
        let kinds = ToolKind.allCases.filter { plan.count($0) > 0 }
        guard kinds.count == 1, let kind = kinds.first else { return "Delete \(Format.count(plan.actions.count, "item"))" }
        return switch kind {
        case .simulator: "Delete \(Format.count(plan.actions.count, "simulator"))"
        case .runtime: "Delete \(Format.count(plan.actions.count, "runtime"))"
        case .cache: "Clear \(Format.count(plan.actions.count, "cache"))"
        }
    }

    private var question: String { plan.count(.cache) == plan.actions.count ? "\(verb)?" : "\(verb) for good?" }

    private var warnings: [String] {
        guard !plan.actions.isEmpty else { return [] }
        var lines = ["About \(Format.size(plan.bytes)). This skips the Trash, so you can’t put it back."]
        if plan.count(.simulator) > 0 {
            let left = switch plan.simulatorsLeft {
            case nil: ""
            case 0: " No simulators will be left."
            case 1: " 1 other simulator stays."
            case let count?: " \(count) other simulators stay."
            }
            lines.append("Test apps, sign-ins and local databases on \(plan.count(.simulator) == 1 ? "this simulator" : "these simulators") are lost." + left)
        }
        return lines
    }

    private func row(_ action: ToolAction) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(action.item.name).fontWeight(.semibold)
                Spacer()
                Text(Format.size(action.bytes)).monospacedDigit()
            }
            PathText(path: action.kind == .cache ? action.item.path ?? action.id : action.id).textSelection(.enabled)
            ForEach(facts(action), id: \.self) { Text($0 + ".").foregroundStyle(Theme.body).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.vertical, 10)
    }

    private func facts(_ action: ToolAction) -> [String] {
        var facts = action.notes
        if action.kind == .simulator {
            facts.append(action.apps.isEmpty ? "No test apps installed" : "Installed apps: " + action.apps.prefix(6).joined(separator: ", ") + (action.apps.count > 6 ? " and \(action.apps.count - 6) more" : ""))
            if !action.apps.isEmpty, let used = action.item.lastUsed { facts.append("Last used \(used.formatted(date: .abbreviated, time: .omitted))") }
        } else {
            facts.append(action.recovery)
        }
        return facts + ["Done by \(action.tool)"]
    }
}
