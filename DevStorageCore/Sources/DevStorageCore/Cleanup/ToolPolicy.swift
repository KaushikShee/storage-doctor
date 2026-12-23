import Foundation
import os

/// Things only the tool that made them can remove. None of these go through the Trash.
public enum ToolKind: String, Codable, Sendable, CaseIterable {
    case simulator, runtime, cache

    /// Nil when Storage Doctor has no checked way to ask a tool for it.
    public static func of(_ item: StorageItem) -> ToolKind? {
        guard item.selectable else { return nil }
        switch item.group {
        case .simulators: return isExactID(item.id) ? .simulator : nil
        case .leftovers: return isExactID(item.id) && item.path?.contains("/CoreSimulator/Devices/") == true ? .simulator : nil
        case .runtimes: return isExactID(item.id) && item.path == nil ? .runtime : nil
        case .packageCaches, .toolCaches: return CacheRecipe.all.contains { $0.name == item.name } ? .cache : nil
        default: return nil
        }
    }

    /// simctl also accepts words such as "all", so only a real identifier may ever reach it.
    static func isExactID(_ text: String) -> Bool { text.count == 36 && UUID(uuidString: text) != nil }
}

/// How one tool empties its own cache, limited to a folder that is named in the command.
struct CacheRecipe: Sendable {
    let name: String
    let folder: String
    let program: String
    /// The only folders the command empties, inside `folder`. "" means the folder itself.
    let scopes: @Sendable (_ version: String) -> [String]
    let arguments: @Sendable (_ folder: String) -> [String]
    var environment: @Sendable (_ folder: String) -> [String: String] = { _ in [:] }
    var keeps: String?
    let recovery: String

    static let all: [CacheRecipe] = [
        CacheRecipe(
            name: "npm", folder: ".npm", program: "npm", scopes: { _ in ["_cacache"] },
            arguments: { ["cache", "clean", "--force", "--cache", $0, "--no-update-notifier", "--logs-max=0"] },
            keeps: "npx tools and settings stay", recovery: "Packages download again on the next npm install"
        ),
        CacheRecipe(
            name: "uv", folder: ".cache/uv", program: "uv", scopes: { _ in [""] },
            arguments: { ["cache", "clean", "--cache-dir", $0, "--no-config"] }, environment: { _ in ["UV_LOCK_TIMEOUT": "10"] },
            recovery: "Packages download again on the next uv sync"
        ),
        CacheRecipe(
            name: "pip", folder: "Library/Caches/pip", program: "pip3",
            // The layout changed in 23.3, and an older pip can't see the newer one.
            scopes: { $0.compare("23.3", options: .numeric) == .orderedAscending ? ["http"] : ["http", "http-v2"] },
            arguments: { ["cache", "purge", "--cache-dir", $0, "--isolated", "--disable-pip-version-check"] },
            keeps: "Files saved by a newer pip stay", recovery: "Packages download again on the next pip install"
        ),
        CacheRecipe(
            name: "CocoaPods", folder: "Library/Caches/CocoaPods", program: "pod", scopes: { _ in ["Pods"] },
            arguments: { _ in ["cache", "clean", "--all", "--no-ansi"] }, environment: { ["CP_CACHE_DIR": $0] },
            keeps: "Spec repositories stay", recovery: "Pods download again on the next pod install"
        ),
    ]
}

/// One removal, checked and ready to confirm.
public struct ToolAction: Identifiable, Hashable, Sendable {
    public let item: StorageItem
    public let kind: ToolKind
    /// The program that does the work, with its version and location.
    public let tool: String
    public let bytes: Int64
    /// What is lost or stays, in words.
    public let notes: [String]
    /// Test apps installed in a simulator.
    public let apps: [String]
    public let recovery: String
    let call: ToolCall
    /// Folders the tool empties. Measured again afterwards.
    let scopes: [String]
    /// The state that was confirmed. Any difference later means the item is skipped.
    let fingerprint: [String]
    public var id: String { item.id }
}

/// Decides what a tool may be asked to remove. A question that can't be answered counts as a no.
public struct ToolPolicy: Sendable {
    public typealias Run = @Sendable (ToolCall) -> ToolResult?

    let files: CleanupPolicy
    var run: Run
    let programFolders: [String]?
    /// Set only while a plan is being made. Every removal looks again.
    private var openFiles: OpenFiles?
    private var home: String { files.home }

    public init(files: CleanupPolicy) { self.init(files: files, run: { ToolRunner.execute($0) }) }

    init(files: CleanupPolicy, run: @escaping Run, programFolders: [String]? = nil) {
        self.files = files; self.run = run; self.programFolders = programFolders
    }

    /// Asks each question once, so a long list is planned quickly. Planning only asks questions,
    /// and every answer is checked again from scratch before its item is removed.
    func rememberingAnswers() -> ToolPolicy {
        let answers = OSAllocatedUnfairLock(initialState: [ToolCall: ToolResult]()), ask = run
        var copy = self
        copy.openFiles = OpenFiles.current()
        copy.run = { call in
            if let known = answers.withLock({ $0[call] }) { return known }
            let answer = ask(call)
            if let answer { answers.withLock { $0[call] = answer } }
            return answer
        }
        return copy
    }

    /// `leaving` holds simulators that are going first in the same plan.
    func approve(_ item: StorageItem, leaving: Set<String> = []) throws -> ToolAction {
        switch ToolKind.of(item) {
        case .simulator: try simulator(item)
        case .runtime: try runtime(item, leaving: leaving)
        case .cache: try cache(item)
        case nil: throw Refusal("Storage Doctor has no safe way to remove this")
        }
    }

    // MARK: Xcode

    private static let xcrun = "/usr/bin/xcrun"

    private func simctl(_ arguments: [String], timeout: TimeInterval = 60) -> ToolResult? {
        run(ToolCall(executable: Self.xcrun, arguments: Self.simctl(arguments, home: home), timeout: timeout))
    }

    /// A trial home folder gets its own set of simulators, so nothing done there reaches the real ones.
    static func simctl(_ arguments: [String], home: String) -> [String] {
        guard home != NSHomeDirectory(), arguments.first != "runtime", arguments.first != "--set" else { return ["simctl"] + arguments }
        return ["simctl", "--set", home + "/Library/Developer/CoreSimulator/Devices"] + arguments
    }

    private func requireXcode() throws -> String {
        guard run(ToolCall(executable: "/usr/bin/xcode-select", arguments: ["-p"], timeout: 5))?.succeeded == true else {
            throw Refusal("Xcode is not installed")
        }
        guard let result = simctl(["help"], timeout: 30), !result.timedOut else { throw Refusal("Xcode’s simulator tool did not answer") }
        return "Xcode, simctl"
    }

    func devices(set: String? = nil) throws -> [XcodeScanner.Device] {
        guard let result = simctl((set.map { ["--set", $0] } ?? []) + ["list", "devices", "-j"]), result.succeeded,
              let devices = XcodeScanner.devices(from: result.output) else { throw Refusal("Xcode did not list its simulators") }
        return devices
    }

    private func simulator(_ item: StorageItem) throws -> ToolAction {
        let tool = try requireXcode()
        let matches = try devices().filter { $0.udid == item.id }
        guard let device = matches.first, matches.count == 1 else { throw Refusal("Xcode no longer lists this simulator") }
        guard device.state == "Shutdown" else { throw Refusal("It is running. Shut it down first") }
        let folder = home + "/Library/Developer/CoreSimulator/Devices/" + device.udid
        guard item.path == folder, device.dataPath == nil || device.dataPath == folder + "/data" else {
            throw Refusal("It is stored somewhere Storage Doctor doesn’t expect")
        }
        let info = try files.checkLocation(folder)
        if let program = (openFiles ?? OpenFiles.current()).user(of: folder) { throw Refusal("In use by \(program)") }
        let apps = Self.apps(in: folder)
        let used = device.lastUsed.map { "\($0.timeIntervalSince1970)" } ?? "never"
        return ToolAction(
            item: item, kind: .simulator, tool: tool, bytes: try DiskWalker.measure(folder, links: LinkRegistry()).allocated,
            notes: ["\(device.runtime) simulator. Its apps, sign-ins and test data are lost for good"], apps: apps,
            recovery: device.available && !device.runtimeID.isEmpty && !device.typeID.isEmpty
                ? "Makes an empty one: xcrun simctl create \(Self.quoted(device.name)) \(device.typeID) \(device.runtimeID)"
                : "Make a new one in Xcode’s Devices and Simulators window",
            call: ToolCall(executable: Self.xcrun, arguments: Self.simctl(["delete", device.udid], home: home), timeout: 180),
            scopes: [folder], fingerprint: [device.udid, device.name, device.runtimeID, used, "\(info.st_dev)/\(info.st_ino)"] + apps
        )
    }

    static func apps(in folder: String) -> [String] {
        let root = folder + "/data/Containers/Bundle/Application"
        return FileFacts.children(root).flatMap { FileFacts.children(root + "/" + $0) }
            .filter { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) }.sorted()
    }

    private static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    func runtimes() throws -> [XcodeScanner.Runtime] {
        guard let result = simctl(["runtime", "list", "-j"]), result.succeeded,
              let runtimes = XcodeScanner.runtimeEntries(from: result.output) else { throw Refusal("Xcode did not list its runtimes") }
        return runtimes
    }

    private func runtime(_ item: StorageItem, leaving: Set<String>) throws -> ToolAction {
        let tool = try requireXcode()
        guard let runtime = try runtimes().first(where: { $0.identifier == item.id }) else { throw Refusal("Xcode no longer lists this runtime") }
        guard runtime.deletable == true else { throw Refusal("Xcode doesn’t allow this runtime to be deleted") }
        guard runtime.state != "Deleting" else { throw Refusal("Xcode is already deleting it") }
        guard let runtimeID = runtime.runtimeIdentifier, !runtimeID.isEmpty else { throw Refusal("Storage Doctor can’t tell which simulators need it") }

        var needed = try devices().filter { $0.runtimeID == runtimeID && !leaving.contains($0.udid) }
        // A runtime belongs to the whole Mac, so a trial home folder still has to respect the real simulators.
        if home != NSHomeDirectory() { needed += try devices(set: NSHomeDirectory() + "/Library/Developer/CoreSimulator/Devices").filter { $0.runtimeID == runtimeID } }
        guard needed.isEmpty else {
            throw Refusal("\(needed.count == 1 ? "This simulator needs it" : "These simulators need it"): \(Set(needed.map(\.name)).sorted().joined(separator: ", "))")
        }
        for (set, owner) in [("testing", "Xcode’s UI test clones need it"), ("previews", "SwiftUI previews need it")]
        where try devices(set: set).contains(where: { $0.runtimeID == runtimeID }) { throw Refusal(owner) }

        // The tool's own preview has to name this image and nothing else.
        guard let preview = simctl(["runtime", "delete", runtime.identifier, "--dry-run"]), preview.succeeded else {
            throw Refusal("Xcode could not preview the removal")
        }
        let text = String(decoding: preview.output, as: UTF8.self) + "\n" + preview.errors
        let named = Set(text.matches(of: /[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}/).map { String($0.output).uppercased() })
        guard named == [runtime.identifier.uppercased()] else { throw Refusal("Xcode’s preview did not match this runtime exactly") }

        return ToolAction(
            item: item, kind: .runtime, tool: tool, bytes: runtime.sizeBytes ?? item.bytes,
            notes: ["Build \(runtime.build ?? "unknown"). Xcode can’t run simulators on it until you download it again"], apps: [],
            recovery: "Download it again in Xcode Settings, Components",
            call: ToolCall(executable: Self.xcrun, arguments: Self.simctl(["runtime", "delete", runtime.identifier], home: home), timeout: 300),
            scopes: [], fingerprint: [runtime.identifier, runtime.build ?? "", runtimeID, runtime.state ?? ""]
        )
    }

    // MARK: Caches

    private func cache(_ item: StorageItem) throws -> ToolAction {
        guard let recipe = CacheRecipe.all.first(where: { $0.name == item.name }) else { throw Refusal("Storage Doctor has no safe way to clear this") }
        let folder = home + "/" + recipe.folder
        guard let path = item.path, Protection.isInside(path, folder) else { throw Refusal("It is stored somewhere Storage Doctor doesn’t expect") }
        try files.checkLocation(folder)
        if recipe.name == "uv" {
            let settings = (try? String(contentsOfFile: home + "/.config/uv/uv.toml", encoding: .utf8)) ?? ""
            guard !settings.contains("symlink") else { throw Refusal("Your uv settings link projects to this cache, so clearing it would break them") }
        }
        let (program, version) = try find(recipe.program)
        let scopes = recipe.scopes(version).map { $0.isEmpty ? folder : folder + "/" + $0 }.filter(FileFacts.isDirectory)
        guard !scopes.isEmpty else { throw Refusal("\(recipe.program) \(version) has nothing here to clear") }
        let open = (openFiles ?? OpenFiles.current())
        var bytes: Int64 = 0, identities: [String] = []
        for scope in scopes {
            let info = try files.checkLocation(scope)
            if let user = open.user(of: scope) { throw Refusal("In use by \(user)") }
            bytes += try DiskWalker.measure(scope, links: LinkRegistry()).allocated
            identities.append("\(info.st_dev)/\(info.st_ino)")
        }
        return ToolAction(
            item: item, kind: .cache, tool: "\(recipe.program) \(version), \(program)", bytes: bytes, notes: [recipe.keeps].compactMap { $0 },
            apps: [], recovery: recipe.recovery,
            call: ToolCall(executable: program, arguments: recipe.arguments(folder),
                           environment: environment(for: program).merging(recipe.environment(folder)) { $1 }, timeout: 600),
            scopes: scopes, fingerprint: [program, version] + scopes + identities
        )
    }

    /// Only standard install locations are searched. Shell profiles are never read.
    private func find(_ name: String) throws -> (path: String, version: String) {
        let folders = programFolders ?? ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
        for path in folders.map({ $0 + "/" + name }) {
            var info = stat()
            guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, access(path, X_OK) == 0 else { continue }
            guard info.st_uid == 0 || info.st_uid == getuid(), info.st_mode & S_IWOTH == 0 else { continue }
            // Apple's own copy opens an install window when the developer tools are missing.
            if path.hasPrefix("/usr/bin/"), run(ToolCall(executable: "/usr/bin/xcode-select", arguments: ["-p"], timeout: 5))?.succeeded != true { continue }
            guard let result = run(ToolCall(executable: path, arguments: ["--version"], environment: environment(for: path))), result.succeeded,
                  let version = String(decoding: result.output, as: UTF8.self).firstMatch(of: /\d+\.\d+(?:\.\d+)*/)
            else { throw Refusal("\(path) did not answer") }
            return (path, String(version.output))
        }
        throw Refusal("\(name) was not found in the usual places, so Storage Doctor can’t ask it to clear this")
    }

    private func environment(for program: String) -> [String: String] {
        ["HOME": home, "PATH": (program as NSString).deletingLastPathComponent + ":/usr/bin:/bin:/usr/sbin:/sbin"]
    }
}
