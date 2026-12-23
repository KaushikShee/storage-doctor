import Foundation
import Testing
@testable import DevStorageCore

/// A pretend Mac: scripted answers from simctl and package managers, and a log of every request.
private final class FakeTools: @unchecked Sendable {
    struct Device { var id: String, name: String, runtime = "com.apple.CoreSimulator.SimRuntime.iOS-26-1", state = "Shutdown", used = "2026-01-02T03:04:05Z" }
    struct Image { var id: String, runtime: String, state = "Ready", deletable = true }

    let lock = NSRecursiveLock()
    let home: String
    var devices: [Device] = [], sets: [String: [Device]] = [:], images: [Image] = []
    var calls: [ToolCall] = []
    var versions = ["npm": "10.9.8", "uv": "uv 0.12.19", "pip3": "pip 21.2.4 from /x (python 3.9)", "pod": "1.16.2"]
    var dryRun: ((String) -> String)?
    var brokenLists = false, deleteFails = false, runtimeStays = false
    var onDelete: (() -> Void)?
    init(home: String) { self.home = home }

    var removals: [[String]] {
        lock.withLock { calls.map(\.arguments).filter { ($0.contains("delete") || $0.contains("clean") || $0.contains("purge")) && !$0.contains("--dry-run") } }
    }

    func run(_ call: ToolCall) -> ToolResult? {
        lock.withLock {
            calls.append(call)
            let program = (call.executable as NSString).lastPathComponent
            if program == "xcode-select" { return ToolResult(status: 0) }
            if program != "xcrun" { return package(program, call) }
            var arguments = Array(call.arguments.dropFirst())
            var list = devices
            if arguments.first == "--set" {
                let name = arguments[1]
                list = name == home + "/Library/Developer/CoreSimulator/Devices" ? devices : sets[name] ?? []
                arguments.removeFirst(2)
            }
            switch arguments.prefix(2) {
            case ["help"]: return ToolResult(status: 0)
            case ["list", "devices"]:
                if brokenLists { return ToolResult(status: 0, output: Data("{\"other\":1}".utf8)) }
                let entries = Dictionary(grouping: list, by: \.runtime).mapValues { $0.map { device in
                    ["udid": device.id, "name": device.name, "state": device.state, "lastUsedAt": device.used, "deviceTypeIdentifier": "type",
                     "dataPath": home + "/Library/Developer/CoreSimulator/Devices/\(device.id)/data"]
                } }
                return ToolResult(status: 0, output: try! JSONSerialization.data(withJSONObject: ["devices": entries]))
            case ["runtime", "list"]:
                let entries = Dictionary(uniqueKeysWithValues: images.map { ($0.id, [
                    "identifier": $0.id, "runtimeIdentifier": $0.runtime, "state": $0.state, "deletable": $0.deletable, "sizeBytes": 8_000_000, "build": "24B1",
                ] as [String: Any]) })
                return ToolResult(status: 0, output: try! JSONSerialization.data(withJSONObject: entries))
            case ["runtime", "delete"]:
                if arguments.contains("--dry-run") { return ToolResult(status: 0, output: Data((dryRun?(arguments[2]) ?? "Would delete P: \(arguments[2]) iOS").utf8)) }
                if deleteFails { return ToolResult(status: 1, errors: "Busy\n") }
                if runtimeStays { images[0].state = "Deleting" } else { images.removeAll { $0.id == arguments[2] } }
                return ToolResult(status: 0)
            default:
                #expect(arguments.first == "delete" && arguments.count == 2)
                onDelete?()
                if deleteFails { return ToolResult(status: 1, errors: "Unable to delete\n") }
                devices.removeAll { $0.id == arguments[1] }
                try? FileManager.default.removeItem(atPath: home + "/Library/Developer/CoreSimulator/Devices/" + arguments[1])
                return ToolResult(status: 0)
            }
        }
    }

    private func package(_ program: String, _ call: ToolCall) -> ToolResult? {
        if call.arguments == ["--version"] { return versions[program].map { ToolResult(status: 0, output: Data($0.utf8)) } }
        if deleteFails { return ToolResult(status: 1, errors: "locked\n") }
        if program == "npm" { try? FileManager.default.removeItem(atPath: home + "/.npm/_cacache") }
        return ToolResult(status: 0)
    }
}

@Suite struct ToolTests {
    let fixture: Fixture
    private let tools: FakeTools
    var home: String { fixture.home }
    let old = "com.apple.CoreSimulator.SimRuntime.iOS-25-0"

    init() throws {
        fixture = try Fixture()
        tools = FakeTools(home: fixture.home)
        for name in ["npm", "uv", "pip3", "pod"] {
            let path = try fixture.file("bin/" + name, text: "#!/bin/sh\n")
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        }
    }

    private func policy(protected: [String] = []) -> ToolPolicy {
        let files = CleanupPolicy(home: home, projectRoots: [], protectedFolders: protected, isAppInstalled: { _ in true }, isAppRunning: { _ in false })
        return ToolPolicy(files: files, run: { [tools] in tools.run($0) }, programFolders: [home + "/bin"])
    }

    private func device(_ name: String, runtime: String = "com.apple.CoreSimulator.SimRuntime.iOS-26-1", state: String = "Shutdown") throws -> StorageItem {
        let id = UUID().uuidString
        tools.devices.append(.init(id: id, name: name, runtime: runtime, state: state))
        try fixture.file("Library/Developer/CoreSimulator/Devices/\(id)/data/Containers/Bundle/Application/A/Shop.app/Shop", bytes: 50_000)
        return StorageItem(id: id, name: name, path: home + "/Library/Developer/CoreSimulator/Devices/" + id, group: .simulators, safety: .yours, bytes: 1, hidden: true)
    }

    private func image(_ runtime: String, deletable: Bool = true) -> StorageItem {
        let id = UUID().uuidString
        tools.images.append(.init(id: id, runtime: runtime, deletable: deletable))
        return StorageItem(id: id, name: "iOS", path: nil, group: .runtimes, safety: .yours, bytes: 8_000_000, hidden: true)
    }

    private func npmCache() throws -> StorageItem {
        try fixture.file(".npm/_cacache/a", bytes: 90_000)
        try fixture.file(".npm/_npx/tool", bytes: 10_000)
        return cache("npm", ".npm/_cacache", .packageCaches)
    }

    private func cache(_ name: String, _ path: String, _ group: ItemGroup) -> StorageItem {
        StorageItem(id: home + "/" + path, name: name, path: home + "/" + path, group: group, safety: .rebuilds, bytes: 1, hidden: true)
    }

    private func reason(_ item: StorageItem, _ policy: ToolPolicy? = nil) async throws -> String? {
        let plan = try await ToolPlan.make([item], policy: policy ?? self.policy())
        #expect(plan.actions.count + plan.refused.count == 1)
        return plan.refused.first?.reason
    }

    private func run(_ plan: ToolPlan, _ policy: ToolPolicy? = nil) async throws -> ToolReceipt {
        try await ToolCleaner.run(plan, policy: policy ?? self.policy(), pollEvery: .milliseconds(5), pollFor: .milliseconds(40)) { _ in }
    }

    // MARK: Simulators

    @Test func onlyTheChosenOfTwoSameNamedSimulatorsGoes() async throws {
        let first = try device("iPhone"), second = try device("iPhone")
        let plan = try await ToolPlan.make([second], policy: policy())
        #expect(plan.actions.first?.apps == ["Shop"] && plan.simulatorsLeft == 1)
        #expect(tools.removals.isEmpty) // planning alone changes nothing
        let receipt = try await run(plan)
        #expect(receipt.entries.map(\.outcome) == [.removed] && receipt.bytes >= 50_000)
        #expect(tools.devices.map(\.id) == [first.id])
        #expect(tools.removals.count == 1 && tools.removals[0].last == second.id)
    }

    @Test func aSimulatorStartedAfterReviewStaysAndKeepsItsRuntime() async throws {
        let phone = try device("iPhone", runtime: old), runtime = image(old)
        let plan = try await ToolPlan.make([runtime, phone], policy: policy())
        #expect(plan.actions.map(\.kind) == [.simulator, .runtime])
        tools.devices[0].state = "Booted"
        let receipt = try await run(plan)
        #expect(receipt.entries.map(\.outcome) == [.skipped, .skipped])
        #expect(receipt.entries.first?.reason == "It is running. Shut it down first")
        #expect(receipt.entries.last?.reason == "This simulator needs it: iPhone")
        #expect(tools.removals.isEmpty)
    }

    @Test func aSimulatorUsedAfterReviewStays() async throws {
        let phone = try device("iPhone")
        let plan = try await ToolPlan.make([phone], policy: policy())
        tools.devices[0].used = "2026-12-01T00:00:00Z"
        #expect(try await run(plan).entries.first?.reason == "It changed after you reviewed it")
        #expect(tools.removals.isEmpty)
    }

    @Test func runningProtectedOrUnlistedSimulatorsStay() async throws {
        #expect(try await reason(try device("Busy", state: "Booted")) == "It is running. Shut it down first")
        let phone = try device("iPhone")
        #expect(try await reason(phone, policy(protected: [home + "/Library/Developer"])) == "Protected")
        tools.devices.removeAll()
        #expect(try await reason(phone) == "Xcode no longer lists this simulator")
        tools.brokenLists = true
        #expect(try await reason(phone) == "Xcode did not list its simulators")
    }

    @Test func wordsNeverReachSimctl() async throws {
        for id in ["all", "unavailable", "unused-default", "--help", "", "booted"] {
            let item = StorageItem(id: id, name: "x", path: home + "/Library/Developer/CoreSimulator/Devices/" + id, group: .simulators, safety: .yours, bytes: 1, hidden: true)
            #expect(ToolKind.of(item) == nil)
            #expect(throws: Refusal.self) { try policy().approve(item) }
        }
        #expect(tools.calls.isEmpty)
    }

    @Test func aFailedRemovalIsReportedAndNothingElseIsTried() async throws {
        let phone = try device("iPhone")
        let plan = try await ToolPlan.make([phone], policy: policy())
        tools.deleteFails = true
        let entry = try #require(try await run(plan).entries.first)
        #expect(entry.outcome == .failed && entry.bytes == 0 && entry.reason == "The tool said: Unable to delete")
        #expect(FileFacts.exists(phone.path!) && tools.removals.count == 1)
    }

    @Test func aLongListIsPlannedWithFewQuestions() async throws {
        let phones = try (0..<30).map { try device("iPhone \($0)") }
        let plan = try await ToolPlan.make(phones, policy: policy())
        #expect(plan.actions.count == 30 && tools.calls.count < 6)
        _ = try await run(plan)
        // One fresh look and one check afterwards for every removal.
        #expect(tools.calls.filter { $0.arguments.contains("list") }.count >= 60)
    }

    // MARK: Runtimes

    @Test func runtimesInUseStay() async throws {
        _ = try device("iPhone", runtime: old)
        #expect(try await reason(image(old)) == "This simulator needs it: iPhone")
        let spare = image("com.apple.CoreSimulator.SimRuntime.iOS-24-0")
        #expect(try await reason(spare) == nil)
        for set in ["testing", "previews", NSHomeDirectory() + "/Library/Developer/CoreSimulator/Devices"] {
            tools.sets = [set: [.init(id: UUID().uuidString, name: "Clone", runtime: "com.apple.CoreSimulator.SimRuntime.iOS-24-0")]]
            #expect(try await reason(spare) != nil, "\(set)")
        }
        tools.sets = [:]
        #expect(try await reason(image("com.apple.CoreSimulator.SimRuntime.iOS-23-0", deletable: false)) == "Xcode doesn’t allow this runtime to be deleted")
    }

    @Test func thePreviewMustNameExactlyOneRuntime() async throws {
        let runtime = image(old), other = image(old)
        tools.dryRun = { _ in "Would delete P: \(runtime.id)\nWould delete P: \(other.id)" }
        #expect(try await reason(runtime)?.contains("did not match") == true)
        tools.dryRun = { _ in "Would delete P: \(other.id)" }
        #expect(try await reason(runtime)?.contains("did not match") == true)
        tools.dryRun = { _ in "New wording" }
        #expect(try await reason(runtime)?.contains("did not match") == true)
        #expect(tools.removals.isEmpty)
    }

    @Test func aSlowRuntimeRemovalIsPending() async throws {
        let runtime = image(old)
        let plan = try await ToolPlan.make([runtime], policy: policy())
        tools.runtimeStays = true
        let entry = try #require(try await run(plan).entries.first)
        #expect(entry.outcome == .pending && entry.bytes == 0)
        #expect(try await reason(runtime) == "Xcode is already deleting it")
    }

    @Test func aSimulatorAndItsRuntimeCanGoTogether() async throws {
        let phone = try device("iPhone", runtime: old), runtime = image(old)
        let receipt = try await run(try await ToolPlan.make([runtime, phone], policy: policy()))
        #expect(receipt.entries.map(\.outcome) == [.removed, .removed] && tools.images.isEmpty)
    }

    // MARK: Caches

    @Test func npmClearsOnlyItsDownloadCache() async throws {
        let plan = try await ToolPlan.make([try npmCache()], policy: policy())
        #expect(plan.actions.first?.tool.contains("npm 10.9.8") == true)
        let receipt = try await run(plan)
        #expect(receipt.entries.first?.outcome == .removed && receipt.bytes >= 90_000)
        #expect(FileFacts.exists(home + "/.npm/_npx/tool"))
        #expect(tools.removals.first?.contains(home + "/.npm") == true)
    }

    @Test func cacheChecksFailClosed() async throws {
        let npm = try npmCache()
        #expect(try await reason(npm, policy(protected: [home + "/.npm/_cacache"])) == "Protected")
        tools.versions["npm"] = "11.0.0"
        let plan = try await ToolPlan.make([npm], policy: policy())
        tools.versions["npm"] = "12.0.0"
        #expect(try await run(plan).entries.first?.reason == "It changed after you reviewed it")
        tools.versions["npm"] = nil
        #expect(try await reason(npm)?.contains("did not answer") == true)
        try FileManager.default.removeItem(atPath: home + "/bin/npm")
        #expect(try await reason(npm)?.contains("not found") == true)

        // A cache folder that is really a link to something else.
        try fixture.file("Documents/work/a", bytes: 10)
        try FileManager.default.createDirectory(atPath: home + "/.cache", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: home + "/.cache/uv", withDestinationPath: home + "/Documents/work")
        #expect(try await reason(cache("uv", ".cache/uv", .toolCaches))?.contains("link") == true)
        #expect(tools.removals.isEmpty)
    }

    @Test func uvStaysWhenProjectsLinkToIt() async throws {
        try fixture.file(".cache/uv/a", bytes: 9_000)
        #expect(try await reason(cache("uv", ".cache/uv", .toolCaches)) == nil)
        try fixture.file(".config/uv/uv.toml", text: "link-mode = \"symlink\"")
        #expect(try await reason(cache("uv", ".cache/uv", .toolCaches))?.contains("break") == true)
    }

    @Test func anOldPipOnlyCountsWhatItCanClear() async throws {
        try fixture.file("Library/Caches/pip/http/a", bytes: 20_000)
        try fixture.file("Library/Caches/pip/http-v2/a", bytes: 900_000)
        let item = cache("pip", "Library/Caches/pip", .toolCaches)
        #expect(try await ToolPlan.make([item], policy: policy()).bytes < 100_000)
        tools.versions["pip3"] = "pip 25.0 from /x"
        #expect(try await ToolPlan.make([item], policy: policy()).bytes > 900_000)
    }

    // MARK: Stopping and records

    @Test func theRequestIsOnRecordBeforeTheToolStarts() async throws {
        let phone = try device("iPhone")
        let plan = try await ToolPlan.make([phone], policy: policy())
        await #expect(throws: CocoaError.self) {
            try await ToolCleaner.run(plan, policy: policy()) { if !$0.entries.isEmpty { throw CocoaError(.fileWriteOutOfSpace) } }
        }
        #expect(tools.removals.isEmpty)

        let store = RecordStore<ToolReceipt>(folder: URL(fileURLWithPath: home))
        tools.onDelete = { #expect(store.load().first?.entries.first?.outcome == .unknown) }
        _ = try await ToolCleaner.run(plan, policy: policy()) { try store.save($0) }
        #expect(store.load().first?.entries.first?.outcome == .removed && tools.removals.count == 1)
    }

    @Test func stopWaitsForTheRunningToolAndSkipsTheRest() async throws {
        let phones = try (0..<4).map { try device("iPhone \($0)") }
        let plan = try await ToolPlan.make(phones, policy: policy()), rules = policy()
        let holder = Holder()
        tools.onDelete = { holder.cancel() }
        let task = Task { try await ToolCleaner.run(plan, policy: rules) { _ in } }
        holder.set(task)
        let receipt = try await task.value
        #expect(receipt.stopped && receipt.entries.map(\.outcome) == [.removed] && tools.devices.count == 3)
    }

    @Test func oldConfirmationsExpire() async throws {
        let plan = try await ToolPlan.make([try device("iPhone")], policy: policy(), now: .now.addingTimeInterval(-ToolPlan.lifetime - 1))
        #expect(try await run(plan).removed.isEmpty && tools.removals.isEmpty)
    }

    @Test func toolItemsNeverGoToTheTrashAndTheOtherWayRound() throws {
        for item in [try device("iPhone"), image(old), try npmCache()] {
            #expect(ToolKind.of(item) != nil && CleanupPolicy.unavailable(item) != nil)
        }
        #expect(ToolKind.of(cache("Gradle", ".gradle", .toolCaches)) == nil)
    }

    @Test func onlyOneFileAsksToolsToRemoveThings() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources")
        for case let file as URL in FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)! where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for word in ["\"delete\"", "\"clean\"", "\"purge\""] where text.contains(word) { #expect(file.lastPathComponent == "ToolPolicy.swift") }
            if text.contains("policy.run(") { #expect(file.lastPathComponent == "ToolCleaner.swift") }
        }
    }

    // MARK: The real tools, on throwaway folders. Run with DEVSTORAGE_REAL_TOOLS=1.

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DEVSTORAGE_REAL_TOOLS"] == "1"))
    func realToolsStayInsideTheThrowawayHome() async throws {
        let set = home + "/Library/Developer/CoreSimulator/Devices"
        try FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
        let list = try #require(ToolRunner.run("/usr/bin/xcrun", ["simctl", "list", "devices", "-j"]))
        let before = try #require(XcodeScanner.devices(from: list))
        let model = try #require(before.first { $0.available })
        for name in ["Keep", "Go"] { _ = try #require(ToolRunner.run("/usr/bin/xcrun", ["simctl", "--set", set, "create", name, model.typeID, model.runtimeID], timeout: 60)) }
        try fixture.file(".npm/_cacache/a", bytes: 90_000)
        try fixture.file(".npm/_npx/tool", bytes: 90_000)
        try fixture.file(".cache/uv/a", bytes: 90_000)
        try fixture.file("Library/Caches/CocoaPods/Pods/a", bytes: 90_000)
        try fixture.file("Library/Caches/CocoaPods/other", bytes: 90_000)
        try fixture.file("Library/Caches/pip/http/a/b", bytes: 90_000)
        try fixture.file("Library/Caches/pip/selfcheck/a", bytes: 90_000)

        let items = try await fixture.scan([.xcode, .packageCaches, .tools]).items.filter { ToolKind.of($0) != nil }
        let chosen = items.filter { $0.name != "Keep" && ToolKind.of($0) != .runtime }
        #expect(chosen.count == 5)
        let files = CleanupPolicy(home: home, projectRoots: [], protectedFolders: [], isAppInstalled: { _ in true }, isAppRunning: { _ in false })
        let plan = try await ToolPlan.make(chosen, policy: ToolPolicy(files: files))
        #expect(plan.refused.isEmpty, "\(plan.refused.map(\.reason))")
        let receipt = try await ToolCleaner.run(plan, policy: ToolPolicy(files: files)) { _ in }
        #expect(receipt.entries.allSatisfy { $0.outcome == .removed && $0.reason == nil }, "\(receipt.entries.map { ($0.item.name, $0.outcome, $0.reason ?? "") })")
        for kept in [".npm/_npx/tool", "Library/Caches/CocoaPods/other", "Library/Caches/pip/selfcheck/a"] { #expect(FileFacts.exists(home + "/" + kept)) }
        #expect(FileFacts.children(set).filter { $0.count == 36 }.count == 1)
        let after = try #require(ToolRunner.run("/usr/bin/xcrun", ["simctl", "list", "devices", "-j"]).flatMap(XcodeScanner.devices))
        #expect(after.map(\.udid) == before.map(\.udid))
    }
}

private final class Holder: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<ToolReceipt, Error>?
    private var cancelled = false
    func set(_ new: Task<ToolReceipt, Error>) { lock.withLock { task = new; if cancelled { new.cancel() } } }
    func cancel() { lock.withLock { cancelled = true; task?.cancel() } }
}
