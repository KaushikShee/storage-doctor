import Darwin
import Foundation
import os

/// Remembers multiply-linked files so each one is counted once per scan.
public final class LinkRegistry: Sendable {
    private struct Key: Hashable { let device: Int32; let inode: UInt64 }
    private let seen = OSAllocatedUnfairLock(initialState: Set<Key>())
    public init() {}

    func claim(device: Int32, inode: UInt64) -> Bool {
        seen.withLock { $0.insert(Key(device: device, inode: inode)).inserted }
    }
}

public struct Measurement: Sendable, Equatable {
    public var allocated: Int64 = 0
    public var shared: Int64 = 0
    public var logical: Int64 = 0
    public var files = 0
    public var denied = 0
    public var newest: Date?
}

/// Thin wrapper over fts(3). Metadata only: it never opens a file, follows a symlink,
/// crosses a mount point or downloads a cloud placeholder.
enum DiskWalker {
    enum Action { case descend, skip }

    struct Entry {
        let raw: UnsafeMutablePointer<FTSENT>
        var isDirectory: Bool { Int32(raw.pointee.fts_info) == FTS_D }
        var isFile: Bool { Int32(raw.pointee.fts_info) == FTS_F }
        var isDenied: Bool {
            let info = Int32(raw.pointee.fts_info)
            return info == FTS_DNR || info == FTS_ERR || info == FTS_NS
        }
        var level: Int { Int(raw.pointee.fts_level) }
        var path: String { String(cString: raw.pointee.fts_path) }
        var name: String { Self.name(raw) }
        var parentName: String { raw.pointee.fts_parent.map(Self.name) ?? "" }
        var grandparentName: String {
            guard let parent = raw.pointee.fts_parent, parent.pointee.fts_level >= 0,
                  let grand = parent.pointee.fts_parent else { return "" }
            return Self.name(grand)
        }
        var stat: Darwin.stat { raw.pointee.fts_statp.pointee }
        var allocated: Int64 { Int64(stat.st_blocks) * 512 }
        var modified: Date { Date(timeIntervalSince1970: TimeInterval(stat.st_mtimespec.tv_sec)) }

        private static let nameOffset = MemoryLayout<FTSENT>.offset(of: \FTSENT.fts_name)!
        private static func name(_ entry: UnsafeMutablePointer<FTSENT>) -> String {
            // The parent of the root entry has no usable name.
            guard entry.pointee.fts_level >= 0 else { return "" }
            return String(cString: (UnsafeRawPointer(entry) + nameOffset).assumingMemoryBound(to: CChar.self))
        }
    }

    static let datalessFlag = UInt32(0x4000_0000) // SF_DATALESS

    /// Stops this process from materialising cloud placeholders by touching them.
    static let neverDownload: Void = {
        _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS,
                           IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
    }()

    /// Visits every entry before its children. Throws `CancellationError` when the task is cancelled.
    static func walk(_ root: String, visit: (Entry) -> Action) throws {
        _ = neverDownload
        guard let cPath = strdup(root) else { return }
        defer { free(cPath) }
        var argv: [UnsafeMutablePointer<CChar>?] = [cPath, nil]
        guard let stream = fts_open(&argv, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR, nil) else { return }
        defer { fts_close(stream) }

        var visited = 0
        while let raw = fts_read(stream) {
            visited += 1
            if visited % 256 == 0 { try Task.checkCancellation() }
            let entry = Entry(raw: raw)
            guard Int32(raw.pointee.fts_info) != FTS_DP else { continue }
            if entry.isDirectory, entry.stat.st_flags & datalessFlag != 0 {
                fts_set(stream, raw, FTS_SKIP)
                continue
            }
            if visit(entry) == .skip, entry.isDirectory { fts_set(stream, raw, FTS_SKIP) }
        }
        try Task.checkCancellation()
    }

    static func add(_ entry: Entry, to total: inout Measurement, links: LinkRegistry) -> Int64 {
        if entry.isDenied { total.denied += 1; return 0 }
        let info = entry.stat
        let size = entry.allocated
        let modified = entry.modified
        if total.newest.map({ modified > $0 }) ?? true { total.newest = modified }
        if !entry.isDirectory, info.st_nlink > 1, !links.claim(device: info.st_dev, inode: info.st_ino) {
            total.shared += size
            return 0
        }
        total.allocated += size
        if !entry.isDirectory { total.logical += info.st_size; total.files += 1 }
        return size
    }

    static func measure(_ path: String, links: LinkRegistry, meter: ProgressMeter? = nil) throws -> Measurement {
        var total = Measurement()
        var unreported: Int64 = 0
        try walk(path) { entry in
            unreported += add(entry, to: &total, links: links)
            if unreported > 32_000_000 {
                meter?.add(unreported, at: entry.path)
                unreported = 0
            }
            return .descend
        }
        meter?.add(unreported, at: path)
        return total
    }

    struct NodeModules { var total = Measurement(); var packages = 0; var parts: [ItemPart] = [] }

    /// Measures one node_modules tree and attributes its bytes to top-level packages.
    static func measureNodeModules(_ path: String, links: LinkRegistry, meter: ProgressMeter?) throws -> NodeModules {
        var result = NodeModules()
        var byPackage: [String: Int64] = [:]
        var current = ""
        var currentBytes: Int64 = 0
        func flush(_ next: String) {
            if !current.isEmpty { byPackage[current, default: 0] += currentBytes }
            current = next
            currentBytes = 0
        }
        try walk(path) { entry in
            if entry.isDirectory {
                let name = entry.name, parent = entry.parentName
                if entry.level == 1 {
                    // Scopes and pnpm's store hold packages one level further down.
                    flush(name.hasPrefix("@") || name == ".pnpm" ? "" : name)
                } else if entry.level == 2, parent.hasPrefix("@") {
                    flush(parent + "/" + name)
                } else if entry.level == 2, parent == ".pnpm" {
                    flush(name.replacingOccurrences(of: "+", with: "/"))
                }
                let isPackage = (entry.level == 1 || parent == "node_modules")
                    ? !name.hasPrefix(".") && !name.hasPrefix("@")
                    : parent.hasPrefix("@") && (entry.level == 2 || entry.grandparentName == "node_modules")
                if isPackage { result.packages += 1 }
            } else if entry.level == 1 {
                flush("")
            }
            currentBytes += add(entry, to: &result.total, links: links)
            return .descend
        }
        flush("")
        result.parts = byPackage.map { ItemPart(name: $0.key, bytes: $0.value) }
            .sorted { ($0.bytes, $1.name) > ($1.bytes, $0.name) }
        meter?.add(result.total.allocated, at: path)
        return result
    }
}

/// Coalesces progress so the interface hears about it a few times per second.
final class ProgressMeter: Sendable {
    private struct State { var bytes: Int64 = 0; var last = ContinuousClock.now - .seconds(1) }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let report: @Sendable (String, Int64) -> Void

    init(report: @escaping @Sendable (String, Int64) -> Void) { self.report = report }

    func add(_ bytes: Int64, at path: String) {
        let total: Int64? = state.withLock { state in
            state.bytes += bytes
            let now = ContinuousClock.now
            guard now - state.last > .milliseconds(250) else { return nil }
            state.last = now
            return state.bytes
        }
        if let total { report(path, total) }
    }
}
