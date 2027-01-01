import Foundation
import Testing
@testable import DevStorageCore

/// A throwaway home folder. Nothing here touches the real one.
final class Fixture {
    let home: String
    init() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "devstorage-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Foundation shortens /private/var to /var, which is itself a link.
        let real = try #require(realpath(folder.path, nil))
        home = String(cString: real)
        free(real)
    }
    deinit { try? FileManager.default.removeItem(atPath: home) }

    @discardableResult
    func file(_ path: String, bytes: Int = 0, text: String? = nil) throws -> String {
        let full = home + "/" + path
        try FileManager.default.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try (text.map { Data($0.utf8) } ?? Data(repeating: 7, count: bytes)).write(to: URL(fileURLWithPath: full))
        return full
    }

    func scan(
        _ places: Set<Place>, threshold: Int64 = 1_000_000, installed: Bool = true, fullDiskAccess: Bool = true
    ) async throws -> ScanSnapshot {
        let options = ScanOptions(
            home: home, places: places, projectRoots: [home + "/Developer"], largeFileThreshold: threshold,
            hasFullDiskAccess: fullDiskAccess, isAppInstalled: { _ in installed }
        )
        for await event in ScanEngine.scan(options) {
            if case .completed(let snapshot) = event { return snapshot }
        }
        throw CancellationError()
    }
}

@Suite struct ScanTests {
    let fixture: Fixture
    init() throws { fixture = try Fixture() }

    @Test func projectsKeepTheirOwnPackagesAndTheSharedCacheCountsOnce() async throws {
        for project in ["shop", "blog"] {
            try fixture.file("Developer/\(project)/package.json", text: "{}")
            try fixture.file("Developer/\(project)/node_modules/@scope/kit/index.js", bytes: 40_000)
            try fixture.file("Developer/\(project)/node_modules/react/index.js", bytes: 20_000)
            try fixture.file("Developer/\(project)/node_modules/react/node_modules/inner/i.js", bytes: 8_000)
        }
        try fixture.file("Developer/shop/yarn.lock")
        try fixture.file(".npm/_cacache/content-v2/blob", bytes: 100_000)

        let items = try await fixture.scan([.projects, .packageCaches]).items
        let projects = items.filter { $0.group == .nodeModules }
        #expect(Set(projects.map(\.name)) == ["shop", "blog"])
        #expect(projects.allSatisfy { $0.count == 3 && !$0.hidden })
        #expect(projects.first?.parts.first?.name == "@scope/kit")
        #expect(projects.first { $0.name == "shop" }?.restoreCommand == "yarn install")
        #expect(projects.first { $0.name == "blog" }?.restoreCommand == "npm install")

        let caches = items.filter { $0.group == .packageCaches }
        #expect(caches.map(\.name) == ["npm"])
        #expect(caches.first?.hidden == true)
    }

    @Test func hardLinksAreCountedOnce() async throws {
        let store = try fixture.file("Library/pnpm/store/blob", bytes: 400_000)
        try fixture.file("Developer/shop/package.json", text: "{}")
        try FileManager.default.createDirectory(atPath: fixture.home + "/Developer/shop/node_modules/a", withIntermediateDirectories: true)
        try FileManager.default.linkItem(atPath: store, toPath: fixture.home + "/Developer/shop/node_modules/a/blob")

        let items = try await fixture.scan([.projects, .packageCaches]).items
        let counted = items.reduce(0) { $0 + $1.bytes }
        #expect(counted >= 400_000 && counted < 500_000)
        #expect(items.reduce(0) { $0 + $1.sharedBytes } >= 400_000)
    }

    @Test func symlinksAreNeverFollowed() async throws {
        try fixture.file("Elsewhere/huge.bin", bytes: 3_000_000)
        try fixture.file("Developer/shop/package.json", text: "{}")
        try fixture.file("Developer/shop/node_modules/a/i.js", bytes: 10)
        try FileManager.default.createSymbolicLink(atPath: fixture.home + "/Developer/shop/node_modules/linked", withDestinationPath: fixture.home + "/Elsewhere")
        let items = try await fixture.scan([.projects]).items
        #expect(items.count == 1)
        #expect(try #require(items.first).bytes < 100_000)
    }

    @Test func folderNamesAloneProveNothing() async throws {
        try fixture.file("Developer/art/build/render.bin", bytes: 50_000)
        try fixture.file("Developer/art/target/notes.bin", bytes: 50_000)
        try fixture.file("Developer/site/package.json", text: "{}")
        try fixture.file("Developer/site/.next/cache/a", bytes: 50_000)
        let items = try await fixture.scan([.projects]).items
        #expect(items.map(\.name) == ["site/.next"])
        #expect(items.first?.hidden == true)
    }

    @Test func largeFilesSkipWhatIsAlreadyCounted() async throws {
        try fixture.file("Developer/shop/package.json", text: "{}")
        try fixture.file("Developer/shop/node_modules/a/big.bin", bytes: 2_000_000)
        try fixture.file("Developer/shop/dump.sql", bytes: 2_000_000)
        try fixture.file(".npm/_cacache/big", bytes: 2_000_000)
        try fixture.file("Library/Application Support/Thing/model.gguf", bytes: 2_000_000)
        try fixture.file("Movies/cut.mov", bytes: 2_000_000)
        try fixture.file("Movies/clip.mp4", bytes: 300_000)
        try fixture.file("Pictures/All.photoslibrary/originals/a.heic", bytes: 2_000_000)

        let items = try await fixture.scan([.projects, .packageCaches, .largeFiles]).items
        let files = items.filter { $0.section == .largeFiles }
        #expect(Set(files.map(\.name)) == ["dump.sql", "model.gguf", "cut.mov", "1 smaller video", "All.photoslibrary"])
        #expect(files.first { $0.name == "model.gguf" }?.group == .appData)
        #expect(files.first { $0.name == "All.photoslibrary" }?.selectable == false)
        #expect(Set(items.map(\.id)).count == items.count)
    }

    @Test func smallPhotosLeadToTheirFolders() async throws {
        for index in 0..<3 { try fixture.file("Pictures/Trip/IMG_\(index).jpg", bytes: 200_000 + index * 50_000) }
        try fixture.file("Desktop/shot.png", bytes: 150_000)
        try fixture.file("Desktop/icon.png", bytes: 5_000)
        try fixture.file("Desktop/notes.txt", bytes: 300_000)
        try fixture.file("Movies/clip.mp4", bytes: 400_000)
        let items = try await fixture.scan([.largeFiles]).items
        var photos = try #require(items.first { $0.group == .photos })
        #expect(photos.name == "4 smaller photos" && MediaSummary.isSummary(photos) && !photos.selectable)
        #expect(MediaSummary.folders(photos).map(\.name) == [fixture.home + "/Pictures/Trip", fixture.home + "/Desktop"])
        #expect(MediaSummary.folders(photos).reduce(0) { $0 + $1.bytes } == photos.bytes)

        let trip = MediaSummary.files(in: fixture.home + "/Pictures/Trip", for: photos, home: fixture.home, threshold: 1_000_000)
        #expect(trip.map(\.name) == ["IMG_2.jpg", "IMG_1.jpg", "IMG_0.jpg"] && trip.allSatisfy(\.selectable))
        #expect(MediaSummary.files(in: fixture.home + "/Desktop", for: photos, home: fixture.home, threshold: 1_000_000).map(\.name) == ["shot.png"])
        let videos = try #require(items.first { $0.group == .videos })
        #expect(MediaSummary.folders(videos).map(\.name) == [fixture.home + "/Movies"])

        // Taking a file out and putting it back changes nothing in total.
        let before = photos
        MediaSummary.take(trip[0], outOf: &photos)
        #expect(photos.bytes == before.bytes - trip[0].bytes && photos.name == "3 smaller photos")
        MediaSummary.take(trip[0], outOf: &photos, back: true)
        #expect(photos == before)
    }

    @Test func containersWaitForFullDiskAccess() async throws {
        try fixture.file("Library/Containers/com.docker.docker/Data/Docker.raw", bytes: 2_000_000)
        let without = try await fixture.scan([.tools], fullDiskAccess: false)
        // Homebrew lives outside the home folder, so the real one may show up here too.
        #expect(!without.items.contains { $0.group == .containers })
        #expect(without.notes.contains { $0.path.hasSuffix("com.docker.docker") && $0.reason == .noAccess })
        let with = try await fixture.scan([.tools])
        let docker = with.items.filter { $0.group == .containers }
        #expect(docker.map(\.name) == ["Docker"])
        #expect(docker.first?.safety == .yours)
    }

    @Test func dataOfUninstalledAppsIsLeftBehind() async throws {
        try fixture.file("Library/Application Support/Postman/data", bytes: 2_000_000)
        #expect(try await fixture.scan([.leftovers], installed: true).items.isEmpty)
        let items = try await fixture.scan([.leftovers], installed: false).items
        #expect(items.map(\.name) == ["Postman data"])
        #expect(items.first?.safety == .leftover)
    }

    @Test func derivedDataWithoutItsProjectIsALeftover() throws {
        let live = try fixture.file("Developer/Live.xcodeproj/project.pbxproj", bytes: 1)
        let root = "Library/Developer/Xcode/DerivedData/"
        func info(_ workspace: String) -> String {
            "<plist version=\"1.0\"><dict><key>WorkspacePath</key><string>\(workspace)</string></dict></plist>"
        }
        let suffix = "-abcdefghijklmnopqrstuvwxyzab"
        try fixture.file(root + "Live\(suffix)/info.plist", text: info((live as NSString).deletingLastPathComponent))
        try fixture.file(root + "Gone\(suffix)/info.plist", text: info(fixture.home + "/Developer/Gone.xcodeproj"))
        try fixture.file(root + "Away\(suffix)/info.plist", text: info("/Volumes/NotPluggedIn/Away.xcodeproj"))

        let options = ScanOptions(home: fixture.home, projectRoots: [], hasFullDiskAccess: true, isAppInstalled: { _ in true })
        let scanner = XcodeScanner(context: ScanContext(options: options, emit: { _ in }))
        func item(_ name: String) throws -> StorageItem {
            try #require(try scanner.derivedData(fixture.home + "/" + root + name + suffix))
        }
        #expect(try item("Live").group == .derivedData)
        #expect(try item("Live").name == "Live")
        #expect(try item("Gone").group == .leftovers)
        #expect(try item("Away").group == .derivedData) // an unplugged disk is not a deleted project
    }

    @Test func cancellingStopsTheStream() async throws {
        for index in 0..<2_000 { try fixture.file("Developer/many/\(index % 50)/\(index).txt", bytes: 1) }
        let options = ScanOptions(home: fixture.home, places: [.projects], projectRoots: [fixture.home + "/Developer"], hasFullDiskAccess: true, isAppInstalled: { _ in true })
        let task = Task {
            for await event in ScanEngine.scan(options) { if case .completed = event { return true } }
            return false
        }
        task.cancel()
        #expect(await task.value == false)
    }

    @Test func scanningChangesNothing() async throws {
        try fixture.file("Developer/shop/package.json", text: "{}")
        try fixture.file("Developer/shop/node_modules/a/i.js", bytes: 10)
        try fixture.file("Movies/cut.mov", bytes: 2_000_000)
        func listing() -> [String] {
            (FileManager.default.enumerator(atPath: fixture.home)?.compactMap { $0 as? String } ?? []).map {
                let info = FileFacts.info(fixture.home + "/" + $0)
                return "\($0) \(info?.st_size ?? -1) \(info?.st_mtimespec.tv_nsec ?? -1)"
            }.sorted()
        }
        let before = listing()
        _ = try await fixture.scan([.projects, .packageCaches, .tools, .leftovers, .largeFiles])
        #expect(listing() == before)
    }
}

@Suite struct RuleTests {
    @Test func catalogFoldersNeverOverlap() {
        let paths = Catalog.allPaths(home: "/Users/me")
        #expect(Set(paths).count == paths.count)
        for path in paths {
            #expect(!paths.contains { $0 != path && Protection.isInside(path, $0) }, "\(path) is inside another entry")
        }
    }

    @Test func protectionCoversParentsAndChildren() {
        let item = StorageItem(id: "/a/b", name: "b", path: "/a/b", group: .otherFiles, safety: .yours, bytes: 1, hidden: false)
        #expect(Protection.covers(item, folders: ["/a"]))
        #expect(Protection.covers(item, folders: ["/a/b/keep"]))
        #expect(!Protection.covers(item, folders: ["/a/bc"]))
    }

    @Test func suggestionsNeedProofOfAge() {
        func item(_ group: ItemGroup, _ safety: Safety, days: Double?) -> StorageItem {
            StorageItem(id: "x", name: "x", path: "/x", group: group, safety: safety, bytes: 1,
                        lastUsed: days.map { Date.now.addingTimeInterval(-$0 * 86_400) }, hidden: false)
        }
        #expect(Suggestion.includes(item(.nodeModules, .rebuilds, days: 120)))
        #expect(!Suggestion.includes(item(.nodeModules, .rebuilds, days: 10)))
        #expect(!Suggestion.includes(item(.nodeModules, .rebuilds, days: nil)))
        #expect(!Suggestion.includes(item(.simulators, .yours, days: 900)))
        #expect(!Suggestion.includes(item(.otherFiles, .yours, days: 900)))
        var leftover = item(.leftovers, .leftover, days: 900)
        #expect(!Suggestion.includes(leftover)) // may hold someone's work
        leftover.disposable = true
        #expect(Suggestion.includes(leftover))
    }

    @Test func simulatorsWithTheSameNameStayApart() throws {
        let json = """
        {"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-1":[
        {"udid":"A","name":"iPhone 17","state":"Shutdown","isAvailable":true,"dataPath":"/d/A/data","lastBootedAt":"2026-12-01T10:00:00Z"},
        {"udid":"B","name":"iPhone 17","state":"Booted","isAvailable":false}]}}
        """
        let devices = try #require(XcodeScanner.devices(from: Data(json.utf8)))
        #expect(devices.map(\.udid) == ["A", "B"])
        #expect(devices.map(\.runtime) == ["iOS 26.1", "iOS 26.1"])
        #expect(devices[0].lastUsed != nil && !devices[1].available)
        #expect(XcodeScanner.devices(from: Data("{\"changed\":true}".utf8)) == nil)
        #expect(XcodeScanner.runtimeName("com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4") == "iOS 27.2 (iPhone19-4)")
    }

    @Test func nodeVersionsAreKeptWhenInDoubt() {
        let installed = ["v14.21.3", "v18.20.0", "v22.3.0"]
        #expect(LeftoverScanner.unusedNodeVersions(installed: installed, requested: ["18"], defaultAlias: "22") == ["v14.21.3"])
        #expect(LeftoverScanner.unusedNodeVersions(installed: installed, requested: ["lts/*"], defaultAlias: "22").isEmpty)
        #expect(LeftoverScanner.unusedNodeVersions(installed: installed, requested: [], defaultAlias: nil).isEmpty)
    }

    @Test func snapshotSurvivesSaving() throws {
        let fixture = try Fixture()
        let store = SnapshotStore(folder: URL(fileURLWithPath: fixture.home))
        #expect(store.load() == nil)
        let item = StorageItem(id: "x", name: "x", path: nil, group: .runtimes, safety: .yours, bytes: 5, hidden: true)
        try store.save(ScanSnapshot(date: .now, places: [.xcode], items: [item], notes: []))
        #expect(store.load()?.items == [item])
    }
}
