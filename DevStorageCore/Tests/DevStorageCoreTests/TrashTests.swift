import Foundation
import Testing
@testable import DevStorageCore

/// Everything here moves files between throwaway folders. The real Trash is never used.
@Suite struct TrashTests {
    let fixture: Fixture
    var home: String { fixture.home }
    init() throws { fixture = try Fixture() }

    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var saved: [MoveReceipt] = []
        func add(_ receipt: MoveReceipt) { lock.withLock { saved.append(receipt) } }
        var all: [MoveReceipt] { lock.withLock { saved } }
    }

    private func policy(protected: [String] = [], installed: Bool = false, xcodeOpen: Bool = false) -> CleanupPolicy {
        CleanupPolicy(home: home, projectRoots: [home + "/Developer"], protectedFolders: protected,
                      isAppInstalled: { _ in installed }, isAppRunning: { _ in xcodeOpen })
    }

    private var fakeTrash: TrashMover.Trash {
        let folder = home + "/.Trash"
        return { url in
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let target = URL(fileURLWithPath: folder + "/" + UUID().uuidString + "-" + url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: target)
            return target
        }
    }

    private func item(_ path: String, _ group: ItemGroup, _ safety: Safety = .rebuilds, detail: String = "", hidden: Bool = false) -> StorageItem {
        let full = home + "/" + path
        return StorageItem(id: full, name: (path as NSString).lastPathComponent, path: full, group: group, safety: safety,
                           detail: detail, bytes: 1, logicalBytes: FileFacts.info(full)?.st_size ?? 0, hidden: hidden)
    }

    private func reason(_ item: StorageItem, _ policy: CleanupPolicy) async throws -> String? {
        let plan = try await TrashPlan.make([item], policy: policy)
        #expect(plan.moves.count + plan.refused.count == 1)
        return plan.refused.first?.reason
    }

    @discardableResult
    private func site(_ name: String = "site") throws -> StorageItem {
        try fixture.file("Developer/\(name)/package.json", text: "{}")
        try fixture.file("Developer/\(name)/.next/cache/a.bin", bytes: 50_000)
        return item("Developer/\(name)/.next", .buildFolders)
    }

    private func git(_ arguments: String...) throws {
        _ = try #require(ToolRunner.run("/usr/bin/git", ["-C", home + "/Developer/site"] + arguments))
    }

    // MARK: Moving and putting back

    @Test func movesAndPutsBackExactly() async throws {
        let site = try site()
        let clip = try fixture.file("Movies/clip.mov", bytes: 90_000)
        let plan = try await TrashPlan.make([site, item("Movies/clip.mov", .videos, .yours)], policy: policy())
        #expect(plan.moves.count == 2 && plan.refused.isEmpty && plan.bytes >= 140_000)
        #expect(FileFacts.exists(clip)) // planning alone changes nothing

        let log = Log()
        let receipt = try await TrashMover.run(plan, policy: policy(), trash: fakeTrash, record: log.add)
        #expect(receipt.entries.map(\.outcome) == [.moved, .moved])
        #expect(!FileFacts.exists(clip) && !FileFacts.exists(site.path!))
        #expect(FileFacts.exists(home + "/Developer/site/package.json"))
        #expect(log.all.first?.entries.isEmpty == true && log.all.last == receipt)

        for piece in receipt.entries.flatMap(\.pieces) { try TrashMover.restore(piece) }
        #expect(FileFacts.info(clip)?.st_size == 90_000)
        #expect(FileFacts.info(home + "/Developer/site/.next/cache/a.bin")?.st_size == 50_000)
    }

    @Test func puttingBackNeverReplacesAnything() async throws {
        let site = try site()
        let plan = try await TrashPlan.make([site], policy: policy())
        let receipt = try await TrashMover.run(plan, policy: policy(), trash: fakeTrash) { _ in }
        let piece = try #require(receipt.entries.first?.pieces.first)
        let rebuilt = try fixture.file("Developer/site/.next/new.bin", bytes: 7)
        #expect(throws: Refusal("Something new is already at the original location")) { try TrashMover.restore(piece) }
        #expect(FileFacts.exists(rebuilt) && FileFacts.exists(piece.trashed))

        try FileManager.default.removeItem(atPath: home + "/Developer/site")
        #expect(throws: Refusal.self) { try TrashMover.restore(piece) }
        try FileManager.default.removeItem(atPath: piece.trashed)
        #expect(throws: Refusal("It is no longer in the Trash")) { try TrashMover.restore(piece) }
    }

    @Test func aFailingTrashLeavesTheOriginal() async throws {
        let site = try site()
        let plan = try await TrashPlan.make([site], policy: policy())
        let receipt = try await TrashMover.run(plan, policy: policy(), trash: { _ in throw CocoaError(.fileWriteNoPermission) }) { _ in }
        #expect(receipt.entries.first?.outcome == .failed && receipt.moved.isEmpty)
        #expect(FileFacts.exists(site.path! + "/cache/a.bin"))
    }

    @Test func nothingMovesWithoutARecord() async throws {
        let site = try site()
        let plan = try await TrashPlan.make([site], policy: policy())
        await #expect(throws: CocoaError.self) {
            try await TrashMover.run(plan, policy: policy(), trash: fakeTrash) { _ in throw CocoaError(.fileWriteOutOfSpace) }
        }
        #expect(FileFacts.exists(site.path!))
    }

    // MARK: Changes between confirming and moving

    @Test func changedItemsAreSkipped() async throws {
        let site = try site(), other = try self.site("other")
        let plan = try await TrashPlan.make([site, other], policy: policy())
        try fixture.file("Developer/site/.next/cache/b.bin", bytes: 9_000)
        let receipt = try await TrashMover.run(plan, policy: policy(), trash: fakeTrash) { _ in }
        #expect(receipt.entries.first { $0.item == site }?.reason == "It changed after you reviewed it")
        #expect(FileFacts.exists(site.path!) && !FileFacts.exists(other.path!))
    }

    @Test func aLinkInPlaceOfTheFolderIsRefused() async throws {
        let site = try site()
        let precious = try fixture.file("Documents/precious/thesis.txt", bytes: 5_000)
        let plan = try await TrashPlan.make([site], policy: policy())
        try FileManager.default.removeItem(atPath: site.path!)
        try FileManager.default.createSymbolicLink(atPath: site.path!, withDestinationPath: home + "/Documents/precious")
        let receipt = try await TrashMover.run(plan, policy: policy(), trash: fakeTrash) { _ in }
        #expect(receipt.moved.isEmpty && FileFacts.exists(precious) && FileFacts.exists(site.path!))
    }

    @Test func aLinkedParentIsRefused() async throws {
        try fixture.file("Real/site/package.json", text: "{}")
        try fixture.file("Real/site/.next/a.bin", bytes: 5_000)
        try FileManager.default.createDirectory(atPath: home + "/Developer", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: home + "/Developer/site", withDestinationPath: home + "/Real/site")
        #expect(try await reason(item("Developer/site/.next", .buildFolders), policy())?.contains("link") == true)
    }

    @Test func protectionAddedAfterReviewStillCounts() async throws {
        let site = try site()
        let plan = try await TrashPlan.make([site], policy: policy())
        let receipt = try await TrashMover.run(plan, policy: policy(protected: [home + "/Developer/site"]), trash: fakeTrash) { _ in }
        #expect(receipt.entries.first?.reason == "Protected" && FileFacts.exists(site.path!))
    }

    @Test func oldConfirmationsExpire() async throws {
        let site = try site()
        let plan = try await TrashPlan.make([site], policy: policy(), now: .now.addingTimeInterval(-TrashPlan.lifetime - 1))
        let receipt = try await TrashMover.run(plan, policy: policy(), trash: fakeTrash) { _ in }
        #expect(receipt.moved.isEmpty && FileFacts.exists(site.path!))
    }

    @Test func stoppingTakesEffectBeforeTheNextItem() async throws {
        let items = try (0..<6).map { try site("p\($0)") }
        let plan = try await TrashPlan.make(items, policy: policy())
        let real = fakeTrash, rules = policy()
        let holder = OSTaskHolder()
        let task = Task {
            try await TrashMover.run(plan, policy: rules, trash: { url in
                let result = try real(url)
                holder.cancel()
                return result
            }) { _ in }
        }
        holder.set(task)
        let receipt = try await task.value
        #expect(receipt.stopped && receipt.moved.count == 1)
        #expect(items.filter { FileFacts.exists($0.path!) }.count == 5)
    }

    // MARK: What is protected

    @Test func protectedFoldersHoldInEveryDirection() async throws {
        let site = try site()
        #expect(try await reason(site, policy(protected: [home + "/Developer"])) == "Protected")
        #expect(try await reason(site, policy(protected: [site.path! + "/cache"])) == "Protected")
        // The same folder in different letter case, as most Mac disks allow.
        #expect(try await reason(site, policy(protected: [home + "/DEVELOPER/Site"])) == "Protected")
        #expect(try await reason(site, policy(protected: [home + "/Developer/sit"])) == nil)
    }

    @Test func trackedFilesStay() async throws {
        let site = try site()
        try git("init", "-q")
        #expect(try await reason(site, policy()) == nil)
        try git("add", "-f", ".next/cache/a.bin")
        #expect(try await reason(site, policy()) == "Git tracks files in it")
        try fixture.file("Developer/site/intro.mov", bytes: 5_000)
        try git("add", "intro.mov")
        #expect(try await reason(item("Developer/site/intro.mov", .videos, .yours), policy()) == "Git tracks files in it")
    }

    @Test func aBrokenRepositoryCountsAsTracked() async throws {
        let site = try site()
        try fixture.file("Developer/site/.git", text: "nonsense")
        #expect(try await reason(site, policy())?.hasPrefix("Git could not say") == true)
    }

    @Test func repositorySettingsCannotRunPrograms() async throws {
        let site = try site()
        try git("init", "-q")
        let marker = home + "/ran"
        let script = try fixture.file("hook.sh", text: "#!/bin/sh\ntouch '\(marker)'\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script)
        try git("config", "core.fsmonitor", script)
        _ = try await reason(site, policy())
        #expect(!FileFacts.exists(marker))
    }

    @Test func finishedBuildsAndSigningFilesStay() async throws {
        let site = try site()
        try fixture.file("Developer/site/.next/out/App.ipa", bytes: 10)
        #expect(try await reason(site, policy())?.contains("App.ipa") == true)

        try fixture.file("Developer/droid/build.gradle", text: "")
        let apk = try fixture.file("Developer/droid/build/outputs/apk/app.apk", bytes: 9_000)
        try fixture.file("Developer/droid/build/intermediates/x.bin", bytes: 9_000)
        let build = item("Developer/droid/build", .buildFolders, .yours, detail: "Android build")
        let plan = try await TrashPlan.make([build], policy: policy())
        #expect(plan.moves.first?.targets.map(\.path) == [home + "/Developer/droid/build/intermediates"])
        #expect(plan.moves.first?.keeps != nil)
        let receipt = try await TrashMover.run(plan, policy: policy(), trash: fakeTrash) { _ in }
        #expect(receipt.entries.first?.whole == false && FileFacts.exists(apk))
    }

    @Test func derivedDataKeepsProductsLogsAndCheckouts() async throws {
        let folder = "Library/Developer/Xcode/DerivedData/App-abcdefghijklmnopqrstuvwxyzab"
        try fixture.file(folder + "/info.plist", text: "<plist version=\"1.0\"><dict><key>WorkspacePath</key><string>/x/App.xcodeproj</string></dict></plist>")
        for part in ["Index.noindex/a", "Build/Intermediates.noindex/a", "Build/Products/App.app/a", "Logs/a", "SourcePackages/checkouts/a", "Mystery/a"] {
            try fixture.file(folder + "/" + part, bytes: 5_000)
        }
        let data = item(folder, .derivedData, hidden: true)
        #expect(try await reason(data, policy(xcodeOpen: true)) == "Xcode is open. Quit it first")
        let plan = try await TrashPlan.make([data], policy: policy())
        _ = try await TrashMover.run(plan, policy: policy(), trash: fakeTrash) { _ in }
        #expect(FileFacts.children(home + "/" + folder) == ["Build", "Logs", "Mystery", "SourcePackages", "info.plist"])
        #expect(FileFacts.children(home + "/" + folder + "/Build") == ["Products"])
        #expect(try await reason(data, policy())?.hasPrefix("Only finished builds") == true)

        try fixture.file("Library/Developer/Xcode/DerivedData/Unknown/a", bytes: 10)
        #expect(try await reason(item("Library/Developer/Xcode/DerivedData/Unknown", .derivedData), policy()) != nil)
    }

    @Test func appDataMovesOnlyWhileTheAppIsGone() async throws {
        try fixture.file("Library/Application Support/Postman/data", bytes: 5_000)
        try fixture.file("Library/Caches/com.postmanlabs.mac/data", bytes: 5_000)
        let data = item("Library/Application Support/Postman", .leftovers, .leftover, hidden: true)
        #expect(try await reason(data, policy(installed: true)) == "Postman is installed again")
        #expect(try await TrashPlan.make([data], policy: policy()).moves.first?.targets.count == 2)
        try fixture.file("Library/Application Support/Mail/data", bytes: 5_000)
        #expect(try await reason(item("Library/Application Support/Mail", .leftovers, .leftover), policy()) != nil)
    }

    @Test func filesInUseStay() async throws {
        let site = try site()
        let reader = Process()
        reader.executableURL = URL(fileURLWithPath: "/usr/bin/tail")
        reader.arguments = ["-f", site.path! + "/cache/a.bin"]
        reader.standardOutput = FileHandle.nullDevice
        try reader.run()
        defer { reader.terminate() }
        var answer: String?
        for _ in 0..<50 where answer == nil {
            try await Task.sleep(for: .milliseconds(20))
            answer = try await reason(site, policy())
        }
        #expect(answer == "In use by tail")
    }

    @Test func aLabelIsNeverEnough() async throws {
        // Rows that claim to be disposable but whose surroundings say otherwise.
        try fixture.file("Developer/art/.next/a.bin", bytes: 5_000)
        #expect(try await reason(item("Developer/art/.next", .buildFolders), policy()) != nil)
        try fixture.file("Developer/py/.venv/pyvenv.cfg", text: "")
        #expect(try await reason(item("Developer/py/.venv", .buildFolders), policy())?.contains("rebuilt") == true)
        try fixture.file("Developer/py/requirements.txt", text: "")
        #expect(try await reason(item("Developer/py/.venv", .buildFolders), policy()) == nil)
        try fixture.file("Library/Developer/Xcode/iOS DeviceSupport/Odd/notes.txt", bytes: 5)
        #expect(try await reason(item("Library/Developer/Xcode/iOS DeviceSupport/Odd", .deviceSupport), policy()) != nil)
        #expect(try await reason(item("Developer", .videos, .yours), policy()) != nil)
        let outside = StorageItem(id: "/etc/hosts", name: "hosts", path: "/etc/hosts", group: .otherFiles, safety: .yours, bytes: 1, hidden: false)
        #expect(try await reason(outside, policy()) != nil)
        try fixture.file("Movies/cut.mov", bytes: 5_000)
        let sneaky = StorageItem(id: "x", name: "x", path: home + "/Developer/../Movies/cut.mov", group: .videos, safety: .yours, bytes: 1, logicalBytes: 5_000, hidden: false)
        #expect(try await reason(sneaky, policy()) == "Its location is not valid")
    }

    /// A project last touched `days` ago.
    private func project(_ name: String, days: Double, lockfile: Bool = true) throws -> StorageItem {
        let date = Date.now.addingTimeInterval(-days * 86_400)
        for file in ["package.json"] + (lockfile ? ["package-lock.json"] : []) {
            let path = try fixture.file("Developer/\(name)/\(file)", text: "{}")
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path)
        }
        try fixture.file("Developer/\(name)/node_modules/a/i.js", bytes: 40_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: home + "/Developer/\(name)/node_modules")
        var item = item("Developer/\(name)/node_modules", .nodeModules)
        item.lastUsed = date
        return item
    }

    @Test func onlyOldInstallsThatCanBeRepeatedMove() async throws {
        let old = try project("old", days: 200)
        #expect(try await reason(old, policy()) == nil)
        #expect(try await reason(try project("fresh", days: 5), policy())?.contains("last 90 days") == true)
        #expect(try await reason(try project("loose", days: 200, lockfile: false), policy())?.contains("lockfile") == true)

        let plan = try await TrashPlan.make([old], policy: policy())
        try fixture.file("Developer/old/index.js", text: "// back to work")
        let receipt = try await TrashMover.run(plan, policy: policy(), trash: fakeTrash) { _ in }
        #expect(receipt.entries.first?.reason == "You worked on this project since the last scan" && FileFacts.exists(old.path!))
    }

    @Test func trackedInstallsStay() async throws {
        let site = try project("site", days: 200)
        try git("init", "-q")
        try git("add", "-f", "node_modules/a/i.js")
        // Git's own files are new, so the project counts as in use. That alone is enough to keep it.
        #expect(try await reason(site, policy()) != nil)
    }

    @Test func emptiedTrashIsNoticed() async throws {
        let plan = try await TrashPlan.make([try site()], policy: policy())
        let receipt = try await TrashMover.run(plan, policy: policy(), trash: fakeTrash) { _ in }
        let piece = try #require(receipt.entries.first?.pieces.first)
        #expect(!TrashMover.isGone(piece))
        try FileManager.default.removeItem(atPath: piece.trashed)
        #expect(TrashMover.isGone(piece))
    }

    @Test func managedThingsAreNeverMoved() {
        let never: [ItemGroup] = [.nodeModules, .packageCaches, .simulators, .runtimes, .archives, .containers, .toolCaches, .toolInstalls, .aiModels, .appData]
        for group in never {
            let item = StorageItem(id: "x", name: "x", path: "/x", group: group, safety: .rebuilds, bytes: 1, hidden: true)
            #expect(CleanupPolicy.unavailable(item) != nil, "\(group)")
        }
        let simulator = StorageItem(id: "u", name: "x", path: "/h/Library/Developer/CoreSimulator/Devices/u", group: .leftovers, safety: .leftover, bytes: 1, hidden: true)
        #expect(CleanupPolicy.unavailable(simulator) != nil)
    }

    // MARK: History

    @Test func historyKeepsThirtyDaysAndNeverOverwritesWhatItCannotRead() throws {
        let store = HistoryStore(folder: URL(fileURLWithPath: home))
        var recent = MoveReceipt(id: UUID(), date: .now)
        try store.save(MoveReceipt(id: UUID(), date: .now.addingTimeInterval(-HistoryStore.keepFor - 60)))
        try store.save(recent)
        recent.stopped = true
        try store.save(recent)
        #expect(store.load() == [recent])
        try store.clear()
        #expect(store.load().isEmpty)
        try fixture.file("history.json", text: "not json")
        #expect(throws: CocoaError.self) { try store.save(recent) }
    }

    @Test func onlyOneFileInTheEngineMovesAnything() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources")
        let words = ["trashItem", "removeItem", "moveItem", "renamex_np", "unlink(", "rmdir(", "rename("]
        var users: Set<String> = []
        for case let file as URL in FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)! where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            if words.contains(where: text.contains) { users.insert(file.lastPathComponent) }
            #expect(!text.contains("removeItem") && !text.contains("unlink("), "\(file.lastPathComponent) can delete")
        }
        #expect(users == ["TrashMover.swift"])
    }
}

/// Lets the fake Trash cancel the task that is using it.
private final class OSTaskHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<MoveReceipt, Error>?
    private var cancelled = false
    func set(_ new: Task<MoveReceipt, Error>) { lock.withLock { task = new; if cancelled { new.cancel() } } }
    func cancel() { lock.withLock { cancelled = true; task?.cancel() } }
}
