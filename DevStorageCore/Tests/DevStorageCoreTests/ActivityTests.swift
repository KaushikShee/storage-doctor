import Darwin
import Foundation
import Testing
@testable import DevStorageCore

/// "Untouched for 90 days" has to be true of the whole project, not only of its top folder.
/// Everything here lives in throwaway folders, and the real Trash is never used.
@Suite struct ActivityTests {
    let fixture: Fixture
    var home: String { fixture.home }
    init() throws { fixture = try Fixture() }

    private var policy: CleanupPolicy {
        CleanupPolicy(home: home, projectRoots: [home + "/Developer"], protectedFolders: [], isAppInstalled: { _ in false }, isAppRunning: { _ in false })
    }

    private var fakeTrash: TrashMover.Trash {
        let folder = home + "/.Trash"
        return { url in
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let target = URL(fileURLWithPath: folder + "/" + UUID().uuidString)
            try FileManager.default.moveItem(at: url, to: target)
            return target
        }
    }

    /// Writes the files, then makes everything in the project look `days` old.
    private func project(_ name: String, _ files: [String], days: Double = 120) throws {
        for file in files { try fixture.file("Developer/\(name)/\(file)", bytes: 20_000) }
        try age("Developer/\(name)", days: days)
    }

    private func age(_ path: String, days: Double) throws {
        let root = home + "/" + path
        let then = timeval(tv_sec: Int(Date.now.timeIntervalSince1970 - days * 86_400), tv_usec: 0)
        let inside = try FileManager.default.subpathsOfDirectory(atPath: root).map { root + "/" + $0 }
        for path in inside + [root] { #expect(lutimes(path, [then, then]) == 0) }
    }

    /// What an editor does: the same file with new contents. No folder's date changes.
    private func edit(_ path: String) throws {
        let file = try #require(FileHandle(forWritingAtPath: home + "/Developer/" + path))
        try file.write(contentsOf: Data("new work".utf8))
        try file.close()
    }

    private func found(_ path: String) async throws -> StorageItem {
        let items = try await fixture.scan([.projects]).items
        return try #require(items.first { $0.path == home + "/Developer/" + path })
    }

    private func refusal(_ item: StorageItem) async throws -> String? {
        try await TrashPlan.make([item], policy: policy).refused.first?.reason
    }

    private static let node = ["package.json", "package-lock.json", "src/pages/index.ts", "node_modules/react/index.js"]

    @Test func aProjectNobodyTouchedCanGo() async throws {
        try project("old", Self.node)
        let item = try await found("old/node_modules")
        #expect(Suggestion.includes(item))
        #expect(try await refusal(item) == nil)
    }

    @Test(arguments: [false, true]) func anEditDeepInsideKeepsThePackages(usesGit: Bool) async throws {
        try project("site", Self.node)
        if usesGit {
            for arguments in [["init", "-q"], ["add", "package.json", "src"]] {
                _ = try #require(ToolRunner.run("/usr/bin/git", ["-C", home + "/Developer/site"] + arguments))
            }
            try age("Developer/site", days: 120)
        }
        let before = try await found("site/node_modules")
        #expect(Suggestion.includes(before))
        try edit("site/src/pages/index.ts")
        #expect(try await !Suggestion.includes(found("site/node_modules")))
        // Picked from a scan made before the edit.
        #expect(try await refusal(before) == "You worked on this project since the last scan")
    }

    @Test(arguments: [".package-lock.json", ".modules.yaml", ".yarn-integrity"]) func aFreshInstallStays(marker: String) async throws {
        try project("site", Self.node)
        let before = try await found("site/node_modules")
        try fixture.file("Developer/site/node_modules/\(marker)", text: "{}")
        #expect(try await !Suggestion.includes(found("site/node_modules")))
        #expect(try await refusal(before) != nil)
    }

    @Test func aBuildCountsAsWork() async throws {
        try project("site", Self.node + [".next/cache/a.pack"])
        try edit("site/.next/cache/a.pack")
        #expect(try await !Suggestion.includes(found("site/node_modules")))
    }

    @Test(arguments: [
        ("ml", ["requirements.txt", "jobs/train.py", ".venv/pyvenv.cfg", ".venv/lib/torch.py"], ".venv", "jobs/train.py"),
        ("ios", ["Podfile", "App/Main.swift", "Pods/Kit/kit.m"], "Pods", "App/Main.swift"),
        // React Native keeps its code next to the ios folder, not in it.
        ("rn", ["package.json", "src/App.tsx", "ios/Podfile", "ios/Pods/Kit/kit.m"], "ios/Pods", "src/App.tsx"),
        ("app", ["pubspec.yaml", "lib/main.dart", ".dart_tool/package_config.json"], ".dart_tool", "lib/main.dart"),
    ]) func installedFoldersFollowTheirProject(name: String, files: [String], folder: String, source: String) async throws {
        try project(name, files)
        let before = try await found(name + "/" + folder)
        #expect(Suggestion.includes(before))
        #expect(try await refusal(before) == nil)
        try edit(name + "/" + source)
        #expect(try await !Suggestion.includes(found(name + "/" + folder)))
        #expect(try await refusal(before) == "You worked on this project since the last scan")
    }

    @Test func aBuildFolderPickedOnPurposeCanStillGo() async throws {
        try project("site", Self.node + [".next/cache/a.pack"])
        try edit("site/src/pages/index.ts")
        let item = try await found("site/.next")
        #expect(!Suggestion.includes(item))
        #expect(try await refusal(item) == nil)
    }

    @Test func workAnywhereInAWorkspaceKeepsAllOfIt() async throws {
        try project("mono", ["package.json", "pnpm-lock.yaml", "node_modules/a/i.js", "packages/web/package.json", "packages/web/node_modules/b/i.js", "packages/api/src/main.ts"])
        #expect(try await Suggestion.includes(found("mono/packages/web/node_modules")))
        try edit("mono/packages/api/src/main.ts")
        #expect(try await !Suggestion.includes(found("mono/packages/web/node_modules")))
        #expect(try await !Suggestion.includes(found("mono/node_modules")))
    }

    @Test func movingOnePartIsNotWorkOnTheRest() async throws {
        try project("mono", ["package.json", "pnpm-lock.yaml", "node_modules/a/i.js", "packages/web/package.json", "packages/web/node_modules/b/i.js", "packages/web/.next/c"])
        let items = try await fixture.scan([.projects]).items
        #expect(items.count == 3 && items.allSatisfy { Suggestion.includes($0) })
        let plan = try await TrashPlan.make(items, policy: policy)
        let receipt = try await TrashMover.run(plan, policy: policy, trash: fakeTrash) { _ in }
        #expect(receipt.entries.map(\.outcome) == [.moved, .moved, .moved])
        for piece in receipt.entries.flatMap(\.pieces) { try TrashMover.restore(piece) }
        #expect(try await fixture.scan([.projects]).items.filter { Suggestion.includes($0) }.count == 3)
    }

    @Test func neighboursAreNotTheSameProject() async throws {
        try project("old", Self.node)
        try project("busy", Self.node, days: 1)
        // A stray file in the folder that holds every project doesn't turn them into one.
        try fixture.file("Developer/package.json", text: "{}")
        #expect(try await Suggestion.includes(found("old/node_modules")))
        #expect(try await !Suggestion.includes(found("busy/node_modules")))
    }

    @Test func aProjectThatCannotBeReadStays() async throws {
        try project("site", Self.node)
        let before = try await found("site/node_modules")
        let locked = home + "/Developer/site/src/pages"
        chmod(locked, 0)
        defer { chmod(locked, 0o755) }
        let item = try await found("site/node_modules")
        #expect(item.lastUsed == nil && !Suggestion.includes(item))
        #expect(CleanupPolicy.unavailable(item) != nil)
        #expect(try await refusal(before) != nil)
    }

    // MARK: Leftovers

    @Test func savedWorkOfADeletedAppIsNeverPickedForYou() async throws {
        try fixture.file("Library/Application Support/Insomnia/collections.db", bytes: 2_000_000)
        try fixture.file("Library/Application Support/Google/AndroidStudio2024.1/options.xml", bytes: 2_000_000)
        try fixture.file("Library/Caches/Google/AndroidStudio2024.1/index", bytes: 2_000_000)
        let items = try await fixture.scan([.leftovers], installed: false).items
        #expect(items.count == 3 && items.allSatisfy { $0.safety == .leftover })
        // Only the cache holds nothing of its own.
        #expect(items.filter { Suggestion.includes($0) }.map(\.name) == ["AndroidStudio2024.1 cache"])
        // Picking them by hand still works.
        for item in items { #expect(try await refusal(item) == nil) }
    }

    @Test func nothingThatSkipsTheTrashIsPickedForYou() throws {
        let scanner = XcodeScanner(context: ScanContext(
            options: ScanOptions(home: home, projectRoots: [], hasFullDiskAccess: true, isAppInstalled: { _ in true }), emit: { _ in }))
        let id = UUID().uuidString
        try fixture.file("Library/Developer/CoreSimulator/Devices/\(id)/data/app.db", bytes: 50_000)
        let device = XcodeScanner.Device(udid: id, name: "iPhone", state: "Shutdown", runtime: "iOS 17.0", available: false, dataPath: nil, lastUsed: nil)
        let simulator = try #require(try scanner.simulator(device))
        #expect(simulator.group == .leftovers && ToolKind.of(simulator) == .simulator)
        #expect(!Suggestion.includes(simulator))
    }

    @Test func buildDataOfADeletedProjectIsStillPicked() throws {
        let scanner = XcodeScanner(context: ScanContext(
            options: ScanOptions(home: home, projectRoots: [], hasFullDiskAccess: true, isAppInstalled: { _ in true }), emit: { _ in }))
        let folder = "Library/Developer/Xcode/DerivedData/Gone-abcdefghijklmnopqrstuvwxyzab"
        try fixture.file(folder + "/info.plist", text: "<plist version=\"1.0\"><dict><key>WorkspacePath</key><string>\(home)/Gone.xcodeproj</string></dict></plist>")
        let item = try #require(try scanner.derivedData(home + "/" + folder))
        #expect(item.group == .leftovers && Suggestion.includes(item))
    }

    /// Scans and history saved by 0.1.2 and earlier have to open, and must not be trusted to say what is disposable.
    @Test func olderRecordsStillOpen() throws {
        let saved = """
        {"id":"/x","name":"Insomnia data","path":"/x","group":"leftovers","safety":"leftover","detail":"App uninstalled","consequence":"",
         "bytes":5,"sharedBytes":0,"logicalBytes":5,"parts":[],"hidden":true,"selectable":true}
        """
        let item = try JSONDecoder().decode(StorageItem.self, from: Data(saved.utf8))
        #expect(item.bytes == 5 && !Suggestion.includes(item))
    }
}
