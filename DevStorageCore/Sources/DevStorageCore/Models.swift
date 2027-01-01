import Foundation

/// A location group the person can switch on or off, scanned in this order.
/// Large files come last so everything already counted as development data can be skipped.
public enum Place: String, CaseIterable, Codable, Sendable, Identifiable {
    case projects, xcode, packageCaches, tools, leftovers, largeFiles

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .projects: "Project folders"
        case .xcode: "Xcode"
        case .packageCaches: "Package caches"
        case .tools: "Docker and tools"
        case .leftovers: "Leftovers from deleted projects"
        case .largeFiles: "Photos, videos and large files"
        }
    }
}

/// The screen an item belongs to. Every item belongs to exactly one, so totals never overlap.
public enum Section: String, CaseIterable, Codable, Sendable {
    case packages, xcode, tools, leftovers, largeFiles
}

public enum ItemGroup: String, CaseIterable, Codable, Sendable {
    case nodeModules, packageCaches
    case derivedData, simulators, runtimes, deviceSupport, archives
    case containers, toolCaches, toolInstalls, aiModels, buildFolders
    case leftovers
    case videos, photos, otherFiles, appData

    public var section: Section {
        switch self {
        case .nodeModules, .packageCaches: .packages
        case .derivedData, .simulators, .runtimes, .deviceSupport, .archives: .xcode
        case .containers, .toolCaches, .toolInstalls, .aiModels, .buildFolders: .tools
        case .leftovers: .leftovers
        case .videos, .photos, .otherFiles, .appData: .largeFiles
        }
    }

    public var title: String {
        switch self {
        case .nodeModules: "node_modules"
        case .packageCaches: "Package caches"
        case .derivedData: "Derived data"
        case .simulators: "Simulators"
        case .runtimes: "Simulator runtimes"
        case .deviceSupport: "Device support"
        case .archives: "Archives and exports"
        case .containers: "Docker"
        case .toolCaches: "Tool caches"
        case .toolInstalls: "Installed tools"
        case .aiModels: "AI models"
        case .buildFolders: "Build folders"
        case .leftovers: "Leftovers"
        case .videos: "Videos"
        case .photos: "Photos"
        case .otherFiles: "Other large files"
        case .appData: "App data"
        }
    }
}

public enum Safety: String, Codable, Sendable {
    /// Generated or downloaded data its tool recreates on demand.
    case rebuilds
    /// The project, runtime or app it belonged to is no longer on this Mac.
    case leftover
    /// Personal, or not provably disposable.
    case yours

    public var title: String {
        switch self {
        case .rebuilds: "Rebuilds itself"
        case .leftover: "Left behind"
        case .yours: "Yours, check first"
        }
    }
}

/// A named slice of an item, such as one package inside node_modules.
public struct ItemPart: Codable, Hashable, Sendable {
    public var name: String
    public var bytes: Int64
    public init(name: String, bytes: Int64) { self.name = name; self.bytes = bytes }
}

public struct StorageItem: Identifiable, Codable, Hashable, Sendable {
    /// Absolute path, or a tool identifier when there is no single path.
    public var id: String
    public var name: String
    public var path: String?
    public var group: ItemGroup
    public var safety: Safety
    /// Short table text: package manager, runtime, file kind, reason for being left behind.
    public var detail: String
    /// What happens if it goes away.
    public var consequence: String
    /// Allocated bytes counted once across the whole scan.
    public var bytes: Int64
    /// Allocated bytes that hard links share with something counted elsewhere.
    public var sharedBytes: Int64
    public var logicalBytes: Int64
    public var lastUsed: Date?
    /// Packages, files or photos inside, depending on the group.
    public var count: Int?
    public var restoreCommand: String?
    public var parts: [ItemPart]
    /// Inside a dot folder or ~/Library, so Finder does not show it by default.
    public var hidden: Bool
    /// False for summaries and for libraries that must never be picked apart.
    public var selectable: Bool
    /// True when a leftover holds only generated files. Nil means it may hold someone's work, which is
    /// also the answer for scans saved before this was recorded.
    public var disposable: Bool?

    public init(
        id: String, name: String, path: String?, group: ItemGroup, safety: Safety,
        detail: String = "", consequence: String = "", bytes: Int64, sharedBytes: Int64 = 0,
        logicalBytes: Int64? = nil, lastUsed: Date? = nil, count: Int? = nil,
        restoreCommand: String? = nil, parts: [ItemPart] = [], hidden: Bool, selectable: Bool = true, disposable: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.group = group
        self.safety = safety
        self.detail = detail
        self.consequence = consequence
        self.bytes = bytes
        self.sharedBytes = sharedBytes
        self.logicalBytes = logicalBytes ?? bytes
        self.lastUsed = lastUsed
        self.count = count
        self.restoreCommand = restoreCommand
        self.parts = parts
        self.hidden = hidden
        self.selectable = selectable
        self.disposable = disposable
    }

    public var section: Section { group.section }
}

/// Somewhere the scan could not look, or chose not to.
public struct CoverageNote: Codable, Hashable, Sendable, Identifiable {
    public enum Reason: String, Codable, Sendable { case noAccess, cloud, toolUnavailable }
    public var path: String
    public var reason: Reason
    public var message: String
    public var id: String { path + reason.rawValue }
    public init(path: String, reason: Reason, message: String) {
        self.path = path; self.reason = reason; self.message = message
    }
}

public struct VolumeCapacity: Codable, Hashable, Sendable {
    public var name: String
    public var total: Int64
    public var free: Int64
    public init(name: String, total: Int64, free: Int64) {
        self.name = name; self.total = total; self.free = free
    }
    public var used: Int64 { max(0, total - free) }

    /// Free space as Finder reports it, including space macOS can clear on demand.
    public static func current(for home: String = NSHomeDirectory()) -> VolumeCapacity? {
        let keys: Set<URLResourceKey> = [
            .volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
        ]
        guard let values = try? URL(fileURLWithPath: home).resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity,
              let free = values.volumeAvailableCapacityForImportantUsage else { return nil }
        return VolumeCapacity(name: values.volumeName ?? "Startup disk", total: Int64(total), free: free)
    }
}

public struct ScanSnapshot: Codable, Sendable {
    public var date: Date
    public var places: [Place]
    public var items: [StorageItem]
    public var notes: [CoverageNote]
    public init(date: Date, places: [Place], items: [StorageItem], notes: [CoverageNote]) {
        self.date = date; self.places = places; self.items = items; self.notes = notes
    }
}

/// Suggestions are only ever suggestions: nothing is selected until the person asks for it.
/// They never include saved work, or anything that would skip the Trash.
public enum Suggestion {
    public static let staleAfter: TimeInterval = 90 * 24 * 3600
    static let groups: Set<ItemGroup> = [.nodeModules, .derivedData, .deviceSupport, .buildFolders]

    public static func includes(_ item: StorageItem, now: Date = .now) -> Bool {
        guard item.selectable else { return false }
        if item.safety == .leftover { return item.disposable == true }
        guard item.safety == .rebuilds, groups.contains(item.group), let used = item.lastUsed else { return false }
        return now.timeIntervalSince(used) > staleAfter
    }
}

public enum Protection {
    /// True when the item is inside a protected folder, or contains one.
    public static func covers(_ item: StorageItem, folders: [String]) -> Bool {
        guard let path = item.path else { return false }
        return folders.contains { isInside(path, $0) || isInside($0, path) }
    }

    static func isInside(_ path: String, _ folder: String) -> Bool {
        path == folder || path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/")
    }
}
