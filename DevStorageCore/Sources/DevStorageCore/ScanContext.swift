import Foundation
import os

public struct ScanOptions: Sendable {
    public var home: String
    public var places: Set<Place>
    public var projectRoots: [String]
    public var largeFileThreshold: Int64
    public var hasFullDiskAccess: Bool
    /// Bundle identifiers that Launch Services can find. Supplied by the app so the engine stays UI-free.
    public var isAppInstalled: @Sendable (String) -> Bool

    public init(
        home: String = NSHomeDirectory(), places: Set<Place> = Set(Place.allCases), projectRoots: [String],
        largeFileThreshold: Int64 = 500_000_000, hasFullDiskAccess: Bool,
        isAppInstalled: @escaping @Sendable (String) -> Bool
    ) {
        self.home = home
        self.places = places
        self.projectRoots = projectRoots
        self.largeFileThreshold = largeFileThreshold
        self.hasFullDiskAccess = hasFullDiskAccess
        self.isAppInstalled = isAppInstalled
    }

    /// Common project folders that exist in this home folder.
    public static func suggestedProjectRoots(home: String = NSHomeDirectory()) -> [String] {
        let names = ["Developer", "Projects", "Code", "dev", "src", "repos", "GitHub", "Sites", "workspace", "Desktop", "Documents"]
        return FileFacts.outermost(names.map { home + "/" + $0 }.filter(FileFacts.isDirectory))
    }
}

/// Shared state for one scan: results so far, claimed paths and coverage.
final class ScanContext: Sendable {
    let options: ScanOptions
    let links = LinkRegistry()
    let meter: ProgressMeter
    private let emit: @Sendable (ScanEvent) -> Void

    private struct State {
        var items: [StorageItem] = []
        var notes: [CoverageNote] = []
        var claimed: Set<String> = []
        var requestedNodeVersions: Set<String> = []
        var lastWorked: [String: Date] = [:]
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(options: ScanOptions, emit: @escaping @Sendable (ScanEvent) -> Void) {
        self.options = options
        self.emit = emit
        self.meter = ProgressMeter { emit(.progress(path: $0, bytes: $1)) }
    }

    var home: String { options.home }
    var items: [StorageItem] { state.withLock { $0.items } }
    var notes: [CoverageNote] { state.withLock { $0.notes } }
    var claimed: Set<String> { state.withLock { $0.claimed } }
    var requestedNodeVersions: Set<String> { state.withLock { $0.requestedNodeVersions } }

    func add(_ item: StorageItem?) {
        guard let item, item.bytes > 0 || item.sharedBytes > 0 else { return }
        state.withLock { state in
            state.items.append(item)
            if let path = item.path { state.claimed.insert(path) }
        }
        emit(.found(item))
    }

    func claim(_ paths: [String]) { state.withLock { $0.claimed.formUnion(paths) } }
    /// Looks once at each project around these folders.
    func checkActivity(around folders: [String]) async throws {
        try await forEach(Set(folders.map(project)).sorted()) { root in
            guard let date = try ProjectActivity.lastWorked(in: root, home: self.home) else { return }
            self.state.withLock { $0.lastWorked[root] = date }
        }
    }

    /// Nil when it can't be told. Then nothing in the project counts as old.
    func lastWorked(around folder: String) -> Date? {
        let root = project(folder)
        return state.withLock { $0.lastWorked[root] }
    }

    private func project(_ folder: String) -> String {
        ProjectActivity.root(of: folder, home: home, projectRoots: options.projectRoots)
    }

    func requestNodeVersion(_ version: String) { state.withLock { _ = $0.requestedNodeVersions.insert(version) } }

    func note(_ path: String, _ reason: CoverageNote.Reason, _ message: String) {
        let note = CoverageNote(path: display(path), reason: reason, message: message)
        state.withLock { if !$0.notes.contains(note) { $0.notes.append(note) } }
    }

    func display(_ path: String) -> String {
        path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }

    func isHidden(_ path: String) -> Bool { FileFacts.isHidden(path, home: home) }

    /// Other apps' containers make macOS ask for permission, so they wait for Full Disk Access.
    func needsFullDiskAccess(_ path: String) -> Bool {
        guard !options.hasFullDiskAccess else { return false }
        return ["/Library/Containers", "/Library/Group Containers"].contains {
            Protection.isInside(path, home + $0)
        }
    }

    /// Measures several folders that belong to one item. Nil when none of them exist.
    func measure(_ paths: [String]) throws -> Measurement? {
        var total: Measurement?
        for path in paths where FileFacts.isDirectory(path) {
            if needsFullDiskAccess(path) {
                note(path, .noAccess, "Needs Full Disk Access")
                continue
            }
            let part = try DiskWalker.measure(path, links: links, meter: meter)
            if part.denied > 0 {
                note(path, .noAccess, "\(part.denied) folders could not be read")
            }
            var sum = total ?? Measurement()
            sum.allocated += part.allocated
            sum.shared += part.shared
            sum.logical += part.logical
            sum.files += part.files
            sum.denied += part.denied
            sum.newest = [sum.newest, part.newest].compactMap { $0 }.max()
            total = sum
        }
        return total
    }

    /// Runs blocking jobs with bounded concurrency. Cancellation reaches every running walk.
    func forEach<Job: Sendable>(_ jobs: [Job], width: Int = 4, _ body: @escaping @Sendable (Job) throws -> Void) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            var pending = jobs.makeIterator()
            for _ in 0..<width {
                guard let job = pending.next() else { break }
                group.addTask { try body(job) }
            }
            while try await group.next() != nil {
                if let job = pending.next() { group.addTask { try body(job) } }
            }
        }
    }
}
