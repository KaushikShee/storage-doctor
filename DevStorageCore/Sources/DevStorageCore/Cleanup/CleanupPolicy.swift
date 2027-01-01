import Darwin
import Foundation

/// Why something stays where it is, in words for the person reading it.
public struct Refusal: Error, Equatable, Sendable {
    public let reason: String
    init(_ reason: String) { self.reason = reason }
}

/// One file or folder that may go to the Trash, and what it looked like when it was checked.
public struct MoveTarget: Codable, Hashable, Sendable {
    public let path: String
    public let device: Int32
    public let inode: UInt64
    public let bytes: Int64
    let logical: Int64
    let files: Int
    let newest: Date?
}

/// Decides what may go to the Trash. Anything not named here stays, and a check that
/// cannot be completed counts as a no.
public struct CleanupPolicy: Sendable {
    public var home: String
    public var projectRoots: [String]
    public var protectedFolders: [String]
    public var isAppInstalled: @Sendable (String) -> Bool
    public var isAppRunning: @Sendable (String) -> Bool

    public init(
        home: String = NSHomeDirectory(), projectRoots: [String], protectedFolders: [String],
        isAppInstalled: @escaping @Sendable (String) -> Bool, isAppRunning: @escaping @Sendable (String) -> Bool
    ) {
        self.home = home
        self.projectRoots = projectRoots
        self.protectedFolders = protectedFolders
        self.isAppInstalled = isAppInstalled
        self.isAppRunning = isAppRunning
    }

    // MARK: Quick answer, without touching the disk

    private static let commands = [
        "npm": "npm cache clean --force", "pnpm": "pnpm store prune", "Yarn": "yarn cache clean", "Bun": "bun pm cache rm",
        "Playwright browsers": "npx playwright uninstall --all", "Cypress": "npx cypress cache clear",
        "CocoaPods": "pod cache clean --all", "Swift packages": "swift package purge-cache", "Homebrew downloads": "brew cleanup",
        "pip": "pip cache purge", "uv": "uv cache clean", "Go modules": "go clean -modcache -cache", "Dart and Flutter": "dart pub cache clean",
    ]

    /// Why this kind of item never goes to the Trash. Nil means it can be checked.
    public static func unavailable(_ item: StorageItem) -> String? {
        let path = item.path ?? ""
        switch item.group {
        case .nodeModules:
            guard item.lastUsed != nil else { return "Storage Doctor can’t tell when you last worked on this project, so its packages stay" }
            return isStale(item.lastUsed) ? nil : "You worked on this project in the last 90 days, so its packages stay"
        case .packageCaches, .toolCaches:
            return commands[item.name].map { "Clear it with its own tool: \($0)" } ?? "Clear it with the tool that made it"
        case .simulators:
            return item.path?.hasSuffix("/XCTestDevices") == true ? "Made by UI tests. Clear them with: xcrun simctl --set testing delete all"
                : "Made by SwiftUI previews. Clear them with: xcrun simctl --set previews delete all"
        case .runtimes:
            return item.path == nil ? "Xcode has to delete runtimes. Open Settings, Components" : "Xcode manages these caches for its simulators"
        case .archives:
            return "Archives and exports are never moved, because you may not be able to make them again"
        case .containers, .toolInstalls, .aiModels, .appData:
            return item.consequence.isEmpty ? "Manage this in the app that made it" : item.consequence
        case .leftovers:
            if path.contains("/CoreSimulator/") { return "Xcode has to delete simulators. Run xcrun simctl delete unavailable" }
            if path.contains("/.nvm/") { return "Remove it with nvm uninstall \((path as NSString).lastPathComponent)" }
            return nil
        case .buildFolders:
            return item.detail == "Rust or Java build" ? "It may hold programs you built. Check inside first" : nil
        case .deviceSupport, .derivedData:
            return nil
        case .videos, .photos, .otherFiles:
            return item.selectable ? nil : "Manage this in the app that made it"
        }
    }

    private static func isStale(_ date: Date?) -> Bool {
        date.map { Date.now.timeIntervalSince($0) > Suggestion.staleAfter } ?? false
    }

    // MARK: Full check

    struct Approval: Equatable { var targets: [MoveTarget]; var keeps: String? }

    /// Runs every check from scratch. Used when the plan is made, and again right before each move.
    func approve(_ item: StorageItem) throws -> Approval {
        if let reason = Self.unavailable(item) { throw Refusal(reason) }
        guard let path = item.path else { throw Refusal("It has no single location") }
        if path.hasPrefix(home + "/Library/Developer/"), isAppRunning("com.apple.dt.Xcode") {
            throw Refusal("Xcode is open. Quit it first")
        }
        try checkLocation(path)
        let (candidates, keeps, wholeBuildFolder) = try candidates(for: item, at: path)
        let open = OpenFiles.current()
        let targets = try candidates.map { candidate in
            let info = try checkLocation(candidate)
            if let program = open.user(of: candidate) { throw Refusal("In use by \(program)") }
            try checkRepository(candidate)
            if wholeBuildFolder { try checkOutputs(candidate) }
            let size = try DiskWalker.measure(candidate, links: LinkRegistry())
            guard size.denied == 0 else { throw Refusal("Some of its contents could not be read") }
            return MoveTarget(path: candidate, device: info.st_dev, inode: info.st_ino, bytes: size.allocated,
                              logical: size.logical, files: size.files, newest: size.newest)
        }
        return Approval(targets: targets, keeps: keeps)
    }

    // MARK: What exactly may go

    private typealias Candidates = (paths: [String], keeps: String?, wholeBuildFolder: Bool)

    private func candidates(for item: StorageItem, at path: String) throws -> Candidates {
        let parent = (path as NSString).deletingLastPathComponent, name = (path as NSString).lastPathComponent
        switch item.group {
        case .derivedData: return try derivedData(path, parent: parent, name: name)
        case .leftovers:
            if XcodeScanner.derivedDataRoots(home: home).contains(parent) { return try derivedData(path, parent: parent, name: name) }
            return (try appData(path, parent: parent, name: name), nil, false)
        case .deviceSupport:
            let known = (parent as NSString).deletingLastPathComponent == home + "/Library/Developer/Xcode" && parent.hasSuffix(" DeviceSupport")
            guard known, FileFacts.isDirectory(path + "/Symbols") || FileFacts.exists(path + "/Info.plist") else {
                throw Refusal("It doesn’t look like device support files")
            }
            return ([path], nil, false)
        case .buildFolders:
            // Offered because it looked old, so it still has to be. Something recent was picked on purpose.
            if Self.isStale(item.lastUsed) { try checkActivity(around: parent) }
            return try buildFolder(path, parent: parent, name: name)
        case .nodeModules:
            guard name == "node_modules", FileFacts.exists(parent + "/package.json") else { throw Refusal("The project files around it are gone") }
            guard ProjectScanner.lockfile(for: parent, stopAt: home) != nil else {
                throw Refusal("No lockfile was found, so an install might not bring back the same packages")
            }
            try checkActivity(around: parent)
            return ([path], nil, false)
        case .videos, .photos, .otherFiles:
            guard let info = FileFacts.info(path), info.st_mode & S_IFMT == S_IFREG, !FileFacts.isHidden(path, home: home) else {
                throw Refusal("It isn’t an ordinary file")
            }
            guard info.st_size == item.logicalBytes else { throw Refusal("It changed since the last scan. Scan again first") }
            return ([path], nil, false)
        default: throw Refusal("Storage Doctor doesn’t move this kind of item")
        }
    }

    private func checkActivity(around folder: String) throws {
        let root = ProjectActivity.root(of: folder, home: home, projectRoots: projectRoots)
        let cutoff = Date.now.addingTimeInterval(-Suggestion.staleAfter)
        guard let last = try ProjectActivity.lastWorked(in: root, home: home, cutoff: cutoff) else {
            throw Refusal("Storage Doctor couldn’t check when you last worked on this project")
        }
        guard Self.isStale(last) else { throw Refusal("You worked on this project since the last scan") }
    }

    private static let sharedXcodeCaches = ["ModuleCache", "SDKStatCaches", "SDKExplicitPrecompiledModules", "SymbolCache", "CompilationCache"]
    private static let generatedByXcode = [
        "Index.noindex", "Index", "ModuleCache.noindex", "ModuleCache", "SDKStatCaches.noindex", "CompilationCache.noindex",
        "Build/Intermediates.noindex", "Build/Intermediates",
    ]

    private func derivedData(_ path: String, parent: String, name: String) throws -> Candidates {
        guard XcodeScanner.derivedDataRoots(home: home).contains(parent) else { throw Refusal("It isn’t in Xcode’s derived data folder") }
        if Self.sharedXcodeCaches.contains(where: { name == $0 || name == $0 + ".noindex" }) { return ([path], nil, false) }
        guard FileFacts.plist(path + "/info.plist")?["WorkspacePath"] is String else {
            throw Refusal("It doesn’t say which project it belongs to")
        }
        return (try parts(Self.generatedByXcode, of: path), "Built products, logs and package checkouts stay", false)
    }

    private func buildFolder(_ path: String, parent: String, name: String) throws -> Candidates {
        guard let rule = Catalog.buildRule(parent: parent, name: name) else { throw Refusal("The project files around it are gone") }
        switch rule.label {
        case "Xcode build", "iOS build":
            return (try parts(Self.generatedByXcode, of: path), "Built products, logs and package checkouts stay", false)
        case "Android build":
            return (try parts(["intermediates", "tmp"], of: path), "Finished builds such as APKs stay", false)
        case "Flutter build":
            return (try parts(["app/intermediates", "app/tmp"], of: path), "Finished builds such as APKs stay", false)
        case "Python environment":
            let lists = ["requirements.txt", "pyproject.toml", "Pipfile", "setup.py", "uv.lock", "poetry.lock"]
            guard lists.contains(where: { FileFacts.exists(parent + "/" + $0) }) else {
                throw Refusal("No list of its packages was found, so it couldn’t be rebuilt")
            }
        default: break
        }
        guard rule.safety == .rebuilds else { throw Refusal("It may hold programs you built. Check inside first") }
        return ([path], nil, true)
    }

    private func parts(_ names: [String], of path: String) throws -> [String] {
        let found = names.map { path + "/" + $0 }.filter(FileFacts.isDirectory)
        guard !found.isEmpty else { throw Refusal("Only finished builds, logs or checkouts are left, and those stay") }
        return found
    }

    private func appData(_ path: String, parent: String, name: String) throws -> [String] {
        for app in Catalog.apps {
            let folders = app.folders.map { Catalog.expand($0, home: home) }
            guard folders.contains(path) else { continue }
            guard !app.bundleIDs.contains(where: isAppInstalled) else { throw Refusal("\(app.name) is installed again") }
            return folders.filter(FileFacts.isDirectory)
        }
        let google = ["/Library/Caches/Google", "/Library/Application Support/Google"].map { home + $0 }
        guard google.contains(parent), name.hasPrefix("AndroidStudio") else { throw Refusal("Storage Doctor can’t tell which app it belonged to") }
        guard !Catalog.androidStudioIDs.contains(where: isAppInstalled) else { throw Refusal("Android Studio is installed again") }
        return [path]
    }

    // MARK: Checks on one path

    /// The real folder must be where the path says: no links on the way, on the same disk,
    /// inside a place that was scanned, and clear of anything protected.
    @discardableResult
    func checkLocation(_ path: String) throws -> stat {
        guard path.hasPrefix("/"), !path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }) else {
            throw Refusal("Its location is not valid")
        }
        let chain = try Self.chain(path)
        guard let info = chain.last, chain.count > 1 else { throw Refusal("It is no longer there") }
        let type = info.st_mode & S_IFMT
        guard type == S_IFDIR || type == S_IFREG else { throw Refusal("It isn’t an ordinary file or folder") }
        guard info.st_dev == chain[chain.count - 2].st_dev else { throw Refusal("It is a separate disk") }
        guard info.st_flags & DiskWalker.datalessFlag == 0 else { throw Refusal("It is stored in the cloud, not on this Mac") }

        guard ([home] + projectRoots).contains(where: { path != $0 && Protection.isInside(path, $0) }) else {
            throw Refusal("It is outside the folders Storage Doctor looks in")
        }
        if Protection.isInside(path, home + "/.Trash") { throw Refusal("It is already in the Trash") }
        let identity = Self.identity(info)
        for keep in [home] + projectRoots {
            if let kept = try? Self.chain(keep), kept.contains(where: { Self.identity($0) == identity }) {
                throw Refusal("It holds a folder Storage Doctor looks in")
            }
        }
        // Compared by identity, so a different spelling of the same folder is still protected.
        for folder in protectedFolders {
            if Protection.isInside(path, folder) || Protection.isInside(folder, path) { throw Refusal("Protected") }
            guard let kept = try? Self.chain(folder), let last = kept.last else { continue }
            if chain.contains(where: { Self.identity($0) == Self.identity(last) }) || kept.contains(where: { Self.identity($0) == identity }) {
                throw Refusal("Protected")
            }
        }
        return info
    }

    private struct Identity: Equatable { let device: Int32; let inode: UInt64 }
    private static func identity(_ info: stat) -> Identity { Identity(device: info.st_dev, inode: info.st_ino) }

    /// Every folder from the top of the disk down to the path itself.
    static func chain(_ path: String) throws -> [stat] {
        var current = "", result: [stat] = []
        guard let root = FileFacts.info("/") else { throw Refusal("The disk could not be read") }
        result.append(root)
        for part in path.split(separator: "/") {
            current += "/" + part
            guard let info = FileFacts.info(current) else { throw Refusal("It is no longer there") }
            guard info.st_mode & S_IFMT != S_IFLNK else { throw Refusal("A link points somewhere else on the way to it") }
            result.append(info)
        }
        return result
    }

    /// Anything under version control stays. A repository that can't be read counts as a yes.
    private func checkRepository(_ path: String) throws {
        var folder = (path as NSString).deletingLastPathComponent
        while !FileFacts.exists(folder + "/.git") {
            guard folder.count > 1 else { return }
            folder = (folder as NSString).deletingLastPathComponent
        }
        let relative = String(path.dropFirst(folder.count).drop { $0 == "/" })
        guard XcodeScanner.hasDeveloperTools(), let tracked = ToolRunner.run("/usr/bin/git", [
            // A repository's own settings must not be able to start a program.
            "--literal-pathspecs", "-c", "core.fsmonitor=false", "-C", folder, "ls-files", "-z", "--", relative,
        ]) else { throw Refusal("Git could not say whether it tracks these files") }
        guard tracked.isEmpty else { throw Refusal("Git tracks files in it") }
    }

    private static let keepsakes: Set<String> = ["apk", "aab", "ipa", "xcarchive", "p12", "mobileprovision", "keystore", "jks"]

    private func checkOutputs(_ path: String) throws {
        var found: String?
        try DiskWalker.walk(path) { entry in
            guard found == nil else { return .skip }
            if Self.keepsakes.contains((entry.name as NSString).pathExtension.lowercased()) { found = entry.name }
            return .descend
        }
        if let found { throw Refusal("It holds \(found), which may be the only copy") }
    }
}
