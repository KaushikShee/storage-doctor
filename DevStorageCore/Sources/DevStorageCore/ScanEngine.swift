import Foundation

public enum ScanEvent: Sendable {
    case started(Place)
    /// Bytes measured so far in the current place.
    case progress(path: String, bytes: Int64)
    case found(StorageItem)
    case finished(Place)
    /// Always last, unless the scan was cancelled.
    case completed(ScanSnapshot)
}

/// Reads metadata and reports what it finds. Scanning never changes a file: the only code that
/// moves anything is `TrashMover`, and nothing here calls it.
public enum ScanEngine {
    /// Cancelling the task that iterates the stream stops every walk in progress.
    public static func scan(_ options: ScanOptions) -> AsyncStream<ScanEvent> {
        AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                let context = ScanContext(options: options) { continuation.yield($0) }
                let places = Place.allCases.filter(options.places.contains)
                do {
                    for place in places {
                        continuation.yield(.started(place))
                        try await run(place, context)
                        continuation.yield(.finished(place))
                    }
                    continuation.yield(.completed(ScanSnapshot(
                        date: .now, places: places, items: context.items, notes: context.notes
                    )))
                } catch {
                    // Only cancellation reaches here: unreadable folders become coverage notes.
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func run(_ place: Place, _ context: ScanContext) async throws {
        let folders = KnownFolderScanner(context: context)
        switch place {
        case .projects: try await ProjectScanner(context: context).scan()
        case .xcode: try await XcodeScanner(context: context).scan()
        case .packageCaches: try await folders.scan(Catalog.packageCaches)
        case .tools:
            try await folders.scan(Catalog.tools)
            try await folders.scanUnknownCaches()
        case .leftovers: try await LeftoverScanner(context: context).scan()
        case .largeFiles: try await LargeFileScanner(context: context).scan()
        }
    }
}

/// Keeps the last completed scan on this Mac and nowhere else.
public struct SnapshotStore: Sendable {
    let url: URL

    public init(folder: URL? = nil) {
        url = (folder ?? Self.defaultFolder).appending(path: "last-scan.json")
    }

    static var defaultFolder: URL { URL.applicationSupportDirectory.appending(path: "DevStorage") }

    public func load() -> ScanSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ScanSnapshot.self, from: data)
    }

    public func save(_ snapshot: ScanSnapshot) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
    }
}

/// Full Disk Access has no query API. Being able to read the permission database is the usual test.
public enum FullDiskAccess {
    public static func isGranted(home: String = NSHomeDirectory()) -> Bool {
        let descriptor = open(home + "/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        guard descriptor >= 0 else { return false }
        close(descriptor)
        return true
    }
}
