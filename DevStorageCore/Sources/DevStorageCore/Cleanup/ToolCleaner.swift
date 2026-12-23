import Foundation

/// A frozen list of removals that can't be undone. Confirmed on its own, never together with the Trash.
public struct ToolPlan: Identifiable, Sendable {
    public static let lifetime: TimeInterval = 10 * 60
    public let id = UUID()
    public let created: Date
    /// Simulators first, then the runtimes they used, then caches.
    public let actions: [ToolAction]
    public let refused: [RefusedItem]
    /// Simulators that stay after this plan.
    public let simulatorsLeft: Int?
    public var bytes: Int64 { actions.reduce(0) { $0 + $1.bytes } }
    public func count(_ kind: ToolKind) -> Int { actions.filter { $0.kind == kind }.count }

    public static func make(_ items: [StorageItem], policy: ToolPolicy, now: Date = .now) async throws -> ToolPlan {
        let work = Task.detached(priority: .userInitiated) {
            let policy = policy.rememberingAnswers()
            var actions: [ToolAction] = [], refused: [RefusedItem] = []
            for kind in ToolKind.allCases {
                for item in items.filter({ ToolKind.of($0) == kind }).sorted(by: { $0.bytes > $1.bytes }) {
                    try Task.checkCancellation()
                    let leaving = Set(actions.filter { $0.kind == .simulator }.map(\.id))
                    do { actions.append(try policy.approve(item, leaving: leaving)) } catch let refusal as Refusal {
                        refused.append(RefusedItem(item: item, reason: refusal.reason))
                    }
                }
            }
            let going = Set(actions.map(\.id))
            let left = actions.contains { $0.kind == .simulator } ? (try? policy.devices())?.filter { !going.contains($0.udid) }.count : nil
            return ToolPlan(created: now, actions: actions, refused: refused, simulatorsLeft: left)
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }
}

/// What the tools reported, written down as it happens.
public struct ToolReceipt: Codable, Identifiable, Hashable, Sendable {
    public enum Outcome: String, Codable, Sendable {
        case removed
        /// The tool accepted it and is still working.
        case pending
        case skipped, failed
        /// Asked for, but Storage Doctor never saw the result. Never retried on its own.
        case unknown
    }

    public struct Entry: Codable, Identifiable, Hashable, Sendable {
        public let item: StorageItem
        public let kind: ToolKind
        public let recovery: String
        public var outcome: Outcome
        public var reason: String?
        /// Measured before and after for folders, or the size Xcode listed for a runtime.
        public var bytes: Int64
        public var id: String { item.id }
    }

    public let id: UUID
    public let date: Date
    public var entries: [Entry] = []
    public var stopped = false
    public var freeBefore: Int64?
    public var freeAfter: Int64?

    public var removed: [Entry] { entries.filter { $0.outcome == .removed } }
    public var bytes: Int64 { entries.reduce(0) { $0 + $1.bytes } }
}

/// The only code that asks another program to remove something. Each request names one exact item.
public enum ToolCleaner {
    /// Runs one removal at a time. `record` runs before each one starts, so an interrupted removal is
    /// never forgotten. Cancelling takes effect before the next item; a running tool is left to finish.
    public static func run(
        _ plan: ToolPlan, policy: ToolPolicy, now: @escaping @Sendable () -> Date = { .now },
        pollEvery: Duration = .seconds(2), pollFor: Duration = .seconds(60),
        record: @escaping @Sendable (ToolReceipt) throws -> Void
    ) async throws -> ToolReceipt {
        let work = Task.detached(priority: .userInitiated) {
            var receipt = ToolReceipt(id: plan.id, date: now())
            receipt.freeBefore = VolumeCapacity.current(for: policy.files.home)?.free
            try record(receipt)
            for action in plan.actions {
                if Task.isCancelled { receipt.stopped = true; break }
                var entry = ToolReceipt.Entry(item: action.item, kind: action.kind, recovery: action.recovery, outcome: .skipped, bytes: 0)
                do {
                    guard now().timeIntervalSince(plan.created) < ToolPlan.lifetime else { throw Refusal("You confirmed this too long ago. Review it again") }
                    let current = try policy.approve(action.item)
                    guard current.fingerprint == action.fingerprint, current.call == action.call else { throw Refusal("It changed after you reviewed it") }
                    entry.outcome = .unknown
                    entry.reason = "Storage Doctor closed before it saw the result. Scan again to check"
                    receipt.entries.append(entry)
                    try record(receipt)
                    // A separate task, so Stop can't interrupt a tool halfway or skip the check afterwards.
                    entry = await Task.detached { [entry] in
                        await perform(current, entry, policy: policy, pollEvery: pollEvery, pollFor: pollFor)
                    }.value
                    receipt.entries[receipt.entries.count - 1] = entry
                } catch let refusal as Refusal {
                    entry.reason = refusal.reason
                    receipt.entries.append(entry)
                } catch is CancellationError {
                    receipt.stopped = true
                    break
                }
                try record(receipt)
            }
            receipt.freeAfter = VolumeCapacity.current(for: policy.files.home)?.free
            try record(receipt)
            return receipt
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    private static func perform(
        _ action: ToolAction, _ start: ToolReceipt.Entry, policy: ToolPolicy, pollEvery: Duration, pollFor: Duration
    ) async -> ToolReceipt.Entry {
        var entry = start
        entry.reason = nil
        guard let result = policy.run(action.call) else {
            entry.outcome = .failed
            entry.reason = "The tool could not be started"
            return entry
        }
        let complaint = result.timedOut ? "The tool took too long and was stopped"
            : result.errors.split(separator: "\n").map(String.init).last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map { "The tool said: " + String($0.prefix(200)) }
            ?? "The tool reported a problem"

        // What is true now decides the outcome, not what the tool claimed.
        switch action.kind {
        case .simulator:
            guard let devices = try? policy.devices() else {
                entry.outcome = .unknown
                entry.reason = "Xcode did not confirm the result. Scan again to check"
                return entry
            }
            let gone = !devices.contains { $0.udid == action.id }
            entry.outcome = gone ? .removed : .failed
            entry.bytes = gone ? max(0, action.bytes - left(in: action.scopes)) : 0
            entry.reason = gone ? nil : complaint
        case .runtime:
            let deadline = ContinuousClock.now + pollFor
            var state: String??
            repeat {
                state = (try? policy.runtimes()).map { list in list.first { $0.identifier == action.id }.map { $0.state ?? "" } }
                if case .some(.none) = state { break }
                if !result.succeeded, state != .some(.some("Deleting")) { break }
                try? await Task.sleep(for: pollEvery)
            } while ContinuousClock.now < deadline
            switch state {
            case .some(.none):
                entry.outcome = .removed
                entry.bytes = action.bytes
            case .some(.some) where result.succeeded || state == .some(.some("Deleting")):
                entry.outcome = .pending
                entry.reason = "Xcode is still removing it. Scan again later"
            case .some(.some):
                entry.outcome = .failed
                entry.reason = complaint
            case .none:
                entry.outcome = .unknown
                entry.reason = "Xcode did not confirm the result. Scan again to check"
            }
        case .cache:
            let remaining = left(in: action.scopes)
            entry.bytes = max(0, action.bytes - remaining)
            entry.outcome = result.succeeded ? .removed : .failed
            if !result.succeeded { entry.reason = complaint } else if remaining * 10 > action.bytes {
                entry.reason = "The tool left part of it in place"
            }
        }
        return entry
    }

    private static func left(in folders: [String]) -> Int64 {
        folders.filter(FileFacts.isDirectory).reduce(0) { $0 + ((try? DiskWalker.measure($1, links: LinkRegistry()).allocated) ?? 0) }
    }
}
