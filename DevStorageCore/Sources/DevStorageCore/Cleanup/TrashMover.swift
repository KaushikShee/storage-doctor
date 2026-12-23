import Darwin
import Foundation

public struct PlannedMove: Identifiable, Hashable, Sendable {
    public let item: StorageItem
    public let targets: [MoveTarget]
    /// What stays behind when only part of the item goes.
    public let keeps: String?
    public var id: String { item.id }
    public var bytes: Int64 { targets.reduce(0) { $0 + $1.bytes } }
}

public struct RefusedItem: Identifiable, Hashable, Sendable {
    public let item: StorageItem
    public let reason: String
    public var id: String { item.id }
}

/// A frozen list. What was confirmed is what moves: anything that differs later is skipped.
public struct TrashPlan: Identifiable, Sendable {
    public static let lifetime: TimeInterval = 10 * 60
    public let id = UUID()
    public let created: Date
    public let moves: [PlannedMove]
    public let refused: [RefusedItem]
    public var bytes: Int64 { moves.reduce(0) { $0 + $1.bytes } }

    public static func make(_ items: [StorageItem], policy: CleanupPolicy, now: Date = .now) async throws -> TrashPlan {
        let work = Task.detached(priority: .userInitiated) {
            var moves: [PlannedMove] = [], refused: [RefusedItem] = [], taken: [String] = []
            // Outer folders first, so something inside one is not listed twice.
            for item in items.sorted(by: { ($0.path ?? "").count < ($1.path ?? "").count }) {
                try Task.checkCancellation()
                do {
                    let approval = try policy.approve(item)
                    guard !approval.targets.contains(where: { target in taken.contains { Protection.isInside(target.path, $0) } }) else {
                        throw Refusal("It is part of another item in this list")
                    }
                    taken += approval.targets.map(\.path)
                    moves.append(PlannedMove(item: item, targets: approval.targets, keeps: approval.keeps))
                } catch let refusal as Refusal {
                    refused.append(RefusedItem(item: item, reason: refusal.reason))
                }
            }
            return TrashPlan(created: now, moves: moves.sorted { $0.bytes > $1.bytes }, refused: refused)
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }
}

/// What happened, written down as it happens.
public struct MoveReceipt: Codable, Identifiable, Hashable, Sendable {
    public enum Outcome: String, Codable, Sendable { case moved, skipped, failed }

    public struct Piece: Codable, Hashable, Sendable {
        public let original: String
        public var trashed: String
        public let device: Int32
        public let inode: UInt64
        public let bytes: Int64
        public var restored = false
    }

    public struct Entry: Codable, Identifiable, Hashable, Sendable {
        public let item: StorageItem
        public var outcome: Outcome
        public var reason: String?
        public var pieces: [Piece]
        /// False when only the generated part of the item went.
        public let whole: Bool
        public var id: String { item.id }
        public var bytes: Int64 { pieces.reduce(0) { $0 + $1.bytes } }
        public var inTrash: Bool { pieces.contains { !$0.restored } }
    }

    public let id: UUID
    public let date: Date
    public var entries: [Entry] = []
    public var stopped = false

    public var moved: [Entry] { entries.filter { !$0.pieces.isEmpty } }
    /// Bytes this app moved and has not put back. The person may have emptied the Trash since.
    public var bytesInTrash: Int64 { moved.flatMap(\.pieces).filter { !$0.restored }.reduce(0) { $0 + $1.bytes } }
}

/// The only code in Storage Doctor that moves files. It uses the Trash, or it does nothing:
/// there is no permanent delete here, not even as a fallback.
public enum TrashMover {
    public typealias Trash = @Sendable (URL) throws -> URL

    public static let systemTrash: Trash = { url in
        var result: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &result)
        guard let result else { throw CocoaError(.fileWriteUnknown) }
        return result as URL
    }

    /// Moves one item at a time. `record` runs before the first move and after every step; when it
    /// can't write, moving stops. Cancelling takes effect before the next item.
    public static func run(
        _ plan: TrashPlan, policy: CleanupPolicy, now: @escaping @Sendable () -> Date = { .now }, trash: @escaping Trash = systemTrash,
        record: @escaping @Sendable (MoveReceipt) throws -> Void
    ) async throws -> MoveReceipt {
        let work = Task.detached(priority: .userInitiated) {
            var receipt = MoveReceipt(id: plan.id, date: now())
            try record(receipt)
            for move in plan.moves {
                if Task.isCancelled { receipt.stopped = true; break }
                let whole = move.targets.contains { $0.path == move.item.path }
                receipt.entries.append(.init(item: move.item, outcome: .skipped, reason: nil, pieces: [], whole: whole))
                let index = receipt.entries.count - 1
                do {
                    guard now().timeIntervalSince(plan.created) < TrashPlan.lifetime else { throw Refusal("You confirmed this too long ago. Review it again") }
                    let approval: CleanupPolicy.Approval
                    do { approval = try policy.approve(move.item) } catch is CancellationError {
                        receipt.stopped = true
                        receipt.entries.removeLast()
                        break
                    }
                    guard approval.targets == move.targets else { throw Refusal("It changed after you reviewed it") }
                    for target in move.targets {
                        let piece = try moveOne(target, trash: trash)
                        receipt.entries[index].pieces.append(piece)
                        receipt.entries[index].outcome = .moved
                        try record(receipt)
                    }
                } catch let refusal as Refusal {
                    receipt.entries[index].reason = refusal.reason
                } catch let failure as MoveFailure {
                    receipt.entries[index].outcome = .failed
                    receipt.entries[index].reason = failure.reason
                }
                try record(receipt)
            }
            if receipt.stopped { try record(receipt) }
            return receipt
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    private struct MoveFailure: Error { let reason: String }

    private static func moveOne(_ target: MoveTarget, trash: Trash) throws -> MoveReceipt.Piece {
        let result: URL
        do { result = try trash(URL(fileURLWithPath: target.path)) } catch {
            throw MoveFailure(reason: "It was not moved. \(error.localizedDescription)")
        }
        guard let info = FileFacts.info(result.path) else {
            // macOS may hide the Trash from this app. The move itself was reported as done.
            return .init(original: target.path, trashed: result.path, device: target.device, inode: target.inode, bytes: target.bytes)
        }
        guard info.st_dev == target.device, info.st_ino == target.inode else {
            // Something took its place in the last instant. Return it untouched.
            let undone = renamex_np(result.path, target.path, UInt32(RENAME_EXCL)) == 0
            throw MoveFailure(reason: undone ? "It changed at the last moment, so it was left alone"
                              : "Something else was at this location and is now in the Trash. Use Put Back in Finder")
        }
        return .init(original: target.path, trashed: result.path, device: target.device, inode: target.inode, bytes: target.bytes)
    }

    /// True only when the file system says it has left the Trash. Not being allowed to look is not proof.
    public static func isGone(_ piece: MoveReceipt.Piece) -> Bool { FileFacts.isGone(piece.trashed) }

    /// Returns one piece to exactly where it was. Never replaces anything.
    public static func restore(_ piece: MoveReceipt.Piece) throws {
        var info = stat()
        guard lstat(piece.trashed, &info) == 0 else {
            throw Refusal(errno == ENOENT ? "It is no longer in the Trash" : "macOS didn’t let Storage Doctor look in the Trash. In Finder, open the Trash and choose Put Back")
        }
        guard info.st_dev == piece.device, info.st_ino == piece.inode else { throw Refusal("Something else has its name in the Trash. Use Put Back in Finder") }
        do { _ = try CleanupPolicy.chain((piece.original as NSString).deletingLastPathComponent) } catch {
            throw Refusal("The folder it came from is gone or was replaced")
        }
        // RENAME_EXCL makes "only if nothing is there" part of the move itself.
        guard renamex_np(piece.trashed, piece.original, UInt32(RENAME_EXCL)) == 0 else {
            switch errno {
            case EEXIST, ENOTEMPTY: throw Refusal("Something new is already at the original location")
            case EPERM, EACCES: throw Refusal("macOS didn’t let Storage Doctor take it out of the Trash. In Finder, open the Trash and choose Put Back")
            default: throw Refusal("It could not be put back. \(String(cString: strerror(errno)))")
            }
        }
    }
}

/// Something worth remembering for a while.
public protocol DatedRecord: Codable, Identifiable, Sendable where ID == UUID {
    static var fileName: String { get }
    var date: Date { get }
}

extension MoveReceipt: DatedRecord { public static let fileName = "history.json" }
extension ToolReceipt: DatedRecord { public static let fileName = "tool-history.json" }

public typealias HistoryStore = RecordStore<MoveReceipt>

/// A record of what was done, kept on this Mac for 30 days.
public struct RecordStore<Record: DatedRecord>: Sendable {
    public static var keepFor: TimeInterval { 30 * 24 * 3600 }
    let url: URL

    public init(folder: URL? = nil) {
        url = (folder ?? SnapshotStore.defaultFolder).appending(path: Record.fileName)
    }

    public func load(now: Date = .now) -> [Record] {
        guard let data = try? Data(contentsOf: url), let all = try? JSONDecoder().decode([Record].self, from: data) else { return [] }
        return all.filter { now.timeIntervalSince($0.date) < Self.keepFor }.sorted { $0.date > $1.date }
    }

    /// Adds the receipt, or replaces the earlier version of it.
    public func save(_ receipt: Record) throws {
        if FileFacts.exists(url.path), (try? JSONDecoder().decode([Record].self, from: Data(contentsOf: url))) == nil {
            // Never overwrite a record that can't be read.
            throw CocoaError(.fileReadCorruptFile)
        }
        try write([receipt] + load().filter { $0.id != receipt.id })
    }

    /// Forgets the record. Files in the Trash are not touched.
    public func clear() throws { try write([]) }

    private func write(_ receipts: [Record]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(receipts).write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
    }
}
