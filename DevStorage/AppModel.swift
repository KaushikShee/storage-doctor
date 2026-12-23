import AppKit
import DevStorageCore
import Observation
import QuickLook

enum Screen: String, CaseIterable, Identifiable {
    case overview, packages, xcode, tools, leftovers, largeFiles, review, history
    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .packages: "Node packages"
        case .xcode: "Xcode"
        case .tools: "Docker and tools"
        case .leftovers: "Leftovers"
        case .largeFiles: "Large files"
        case .review: "Clean up"
        case .history: "Cleanup history"
        }
    }

    init(_ section: DevStorageCore.Section) {
        self = switch section {
        case .packages: .packages
        case .xcode: .xcode
        case .tools: .tools
        case .leftovers: .leftovers
        case .largeFiles: .largeFiles
        }
    }
}

/// Everything the windows show. Files only ever move in `performMove`, and only to the Trash.
/// Tools are only ever asked to remove something in `performRemoval`. Both start from an exact
/// list that the person has just confirmed.
@MainActor @Observable
final class AppModel {
    enum Phase { case setup, scanning, results }
    enum PlaceState: Equatable { case waiting, running, done, off }

    var phase: Phase = .setup
    var screen: Screen = .overview
    var previewURL: URL?
    var inspectedID: String?

    private(set) var items: [StorageItem] = []
    private(set) var notes: [CoverageNote] = []
    private(set) var scanDate: Date?
    private(set) var isScanning = false
    private(set) var placeStates: [Place: PlaceState] = [:]
    private(set) var currentPath = ""
    private(set) var selection: Set<String> = []
    /// What the review screen lists. Unticking a row there keeps the row visible.
    private(set) var reviewIDs: Set<String> = []
    private(set) var capacity = VolumeCapacity.current()
    private(set) var hasFullDiskAccess = FullDiskAccess.isGranted()

    /// The list waiting for a yes or no.
    var plan: TrashPlan?
    private(set) var isChecking = false
    private(set) var isMoving = false
    private(set) var movedSoFar = 0
    private(set) var receipts: [MoveReceipt] = []
    /// Moves whose files have since left the Trash, so the space is really free.
    private(set) var emptied: Set<UUID> = []
    var problem: String?

    /// The row of small photos or videos whose folders are open.
    var browsing: StorageItem?

    /// Permanent removals waiting for a yes or no. Always confirmed apart from the Trash.
    var toolPlan: ToolPlan?
    private(set) var isRemoving = false
    private(set) var isStopping = false
    private(set) var removedSoFar = 0
    private(set) var toolReceipts: [ToolReceipt] = []
    var isBusy: Bool { isMoving || isRemoving }

    var places: Set<Place> { didSet { defaults.set(places.map(\.rawValue).sorted(), forKey: "places") } }
    var projectRoots: [String] { didSet { defaults.set(projectRoots, forKey: "projectRoots") } }
    var largeFileThreshold: Int { didSet { defaults.set(largeFileThreshold, forKey: "largeFileThreshold") } }
    private(set) var protectedFolders: [String] { didSet { defaults.set(protectedFolders, forKey: "protectedFolders") } }

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let store: SnapshotStore
    @ObservationIgnored private let history: HistoryStore
    @ObservationIgnored private let toolHistory: RecordStore<ToolReceipt>
    @ObservationIgnored private let home: String
    @ObservationIgnored private var scannedPlaces: [Place] = []
    @ObservationIgnored private var moveTask: Task<Void, Never>?
    @ObservationIgnored private var scanTask: Task<Void, Never>?

    init() {
        places = (defaults.stringArray(forKey: "places")).map { Set($0.compactMap(Place.init)) } ?? Set(Place.allCases)
        // "-homeFolder /some/path" at launch looks at a throwaway home folder instead of the real one.
        home = defaults.string(forKey: "homeFolder") ?? NSHomeDirectory()
        projectRoots = defaults.stringArray(forKey: "projectRoots") ?? ScanOptions.suggestedProjectRoots(home: home)
        protectedFolders = defaults.stringArray(forKey: "protectedFolders") ?? []
        largeFileThreshold = defaults.object(forKey: "largeFileThreshold") as? Int ?? 500_000_000
        // "-stateFolder /some/path" at launch keeps a trial run away from the real records.
        let folder = defaults.string(forKey: "stateFolder").map { URL(fileURLWithPath: $0) }
        store = SnapshotStore(folder: folder)
        history = HistoryStore(folder: folder)
        toolHistory = RecordStore(folder: folder)
        receipts = history.load()
        toolReceipts = toolHistory.load()
        restoreLastScan()
        checkTrash()
        // "-openPage xcode" and "-pickSuggestions YES" set the scene for screenshots.
        if let page = defaults.string(forKey: "openPage").flatMap(Screen.init) { screen = page }
        if defaults.bool(forKey: "pickSuggestions") { reviewSuggestions() }
    }

    /// Shows the last complete scan, or the setup screen when there is none.
    private func restoreLastScan() {
        guard let snapshot = store.load() else { phase = .setup; return }
        items = snapshot.items.sorted { $0.bytes > $1.bytes }
        notes = snapshot.notes
        scanDate = snapshot.date
        scannedPlaces = snapshot.places
        phase = .results
    }

    // MARK: Scanning

    func startScan() {
        guard !isBusy else { return }
        plan = nil
        toolPlan = nil
        scanTask?.cancel()
        refreshSystemState()
        items = []
        notes = []
        scanDate = nil
        selection = []
        reviewIDs = []
        inspectedID = nil
        currentPath = ""
        placeStates = Dictionary(uniqueKeysWithValues: Place.allCases.map { ($0, places.contains($0) ? .waiting : .off) })
        isScanning = true
        phase = .scanning
        screen = .overview

        let options = ScanOptions(
            home: home, places: places, projectRoots: projectRoots, largeFileThreshold: Int64(largeFileThreshold),
            hasFullDiskAccess: hasFullDiskAccess,
            isAppInstalled: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
        )
        scanTask = Task { [weak self] in
            for await event in ScanEngine.scan(options) { self?.handle(event) }
        }
    }

    private func handle(_ event: ScanEvent) {
        guard isScanning else { return }
        switch event {
        case .started(let place): placeStates[place] = .running
        case .progress(let path, _): currentPath = path
        case .found(let item):
            let index = items.firstIndex { $0.bytes < item.bytes } ?? items.endIndex
            items.insert(item, at: index)
        case .finished(let place): placeStates[place] = .done
        case .completed(let snapshot):
            isScanning = false
            notes = snapshot.notes
            scanDate = snapshot.date
            scannedPlaces = snapshot.places
            capacity = .current()
            phase = .results
            let store = store
            Task.detached(priority: .utility) { try? store.save(snapshot) }
        }
    }

    func stopScan() {
        scanTask?.cancel()
        isScanning = false
        // Partial results stay on screen but never replace the last complete scan on disk.
        if items.isEmpty { restoreLastScan() } else { phase = .results }
    }

    func refreshSystemState() {
        hasFullDiskAccess = FullDiskAccess.isGranted()
        capacity = .current()
        checkTrash()
    }

    private func checkTrash() {
        emptied = Set(receipts.filter { receipt in
            let waiting = receipt.moved.flatMap(\.pieces).filter { !$0.restored }
            return !waiting.isEmpty && waiting.allSatisfy(TrashMover.isGone)
        }.map(\.id))
    }

    func openFullDiskAccessSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }

    // MARK: Totals

    func items(in section: DevStorageCore.Section) -> [StorageItem] { items.filter { $0.section == section } }
    func items(in groups: ItemGroup...) -> [StorageItem] { items.filter { groups.contains($0.group) } }
    func total(_ section: DevStorageCore.Section) -> Int64 { items(in: section).totalBytes }
    var developmentTotal: Int64 { items.filter { $0.section != .largeFiles }.totalBytes }
    var suggested: [StorageItem] { items.filter { Suggestion.includes($0) && !isProtected($0) } }

    // MARK: Selection and protection

    var inspected: StorageItem? { inspectedID.flatMap { id in items.first { $0.id == id } } }
    var selectedItems: [StorageItem] { items.filter { selection.contains($0.id) } }
    var reviewItems: [StorageItem] { items.filter { reviewIDs.contains($0.id) } }

    func isProtected(_ item: StorageItem) -> Bool { Protection.covers(item, folders: protectedFolders) }
    func canSelect(_ item: StorageItem) -> Bool { item.selectable && !isProtected(item) }

    func setSelected(_ items: [StorageItem], _ on: Bool) {
        if on { selection.formUnion(items.filter(canSelect).map(\.id)) } else { selection.subtract(items.map(\.id)) }
    }

    /// The files behind a summary row, in one of its folders.
    func smallFiles(in folder: String, of item: StorageItem) async -> [StorageItem] {
        let home = home, threshold = Int64(largeFileThreshold)
        return await Task.detached(priority: .userInitiated) { MediaSummary.files(in: folder, for: item, home: home, threshold: threshold) }.value
    }

    /// Gives one small file a row of its own while it is picked.
    func setPicked(_ file: StorageItem, from summary: StorageItem, _ on: Bool) {
        guard let index = items.firstIndex(where: { $0.id == summary.id }) else { return }
        if on {
            guard canSelect(file) else { return }
            if !items.contains(where: { $0.id == file.id }) {
                MediaSummary.take(file, outOf: &items[index])
                items.append(file)
            }
            setSelected([file], true)
        } else {
            setSelected([file], false)
            if let position = items.firstIndex(where: { $0.id == file.id }) {
                MediaSummary.take(items[position], outOf: &items[index], back: true)
                items.remove(at: position)
            }
        }
        items.sort { $0.bytes > $1.bytes }
    }

    /// Opens a folder itself, rather than selecting it in its parent.
    func openFolder(_ path: String) { NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true)) }

    func protect(_ path: String) {
        guard !protectedFolders.contains(path) else { return }
        protectedFolders.append(path)
        setSelected(items.filter(isProtected), false)
        reviewIDs.formIntersection(selection)
    }

    func unprotect(_ path: String) { protectedFolders.removeAll { $0 == path } }

    /// The protection rules that apply to this item.
    func protections(for item: StorageItem) -> [String] {
        protectedFolders.filter { Protection.covers(item, folders: [$0]) }
    }

    func show(_ screen: Screen) {
        if screen == .review { reviewIDs = selection }
        inspectedID = nil
        browsing = nil
        self.screen = screen
    }

    func reviewSuggestions() {
        setSelected(suggested, true)
        show(.review)
    }

    func clearSelection() {
        selection = []
        reviewIDs = []
    }

    // MARK: Trash

    /// Selected items that this app may move, before the full check.
    var movable: [StorageItem] { selectedItems.filter { CleanupPolicy.unavailable($0) == nil } }

    private var policy: CleanupPolicy {
        CleanupPolicy(
            home: home, projectRoots: projectRoots, protectedFolders: protectedFolders,
            isAppInstalled: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil },
            isAppRunning: { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
        )
    }

    /// Checks every selected item and freezes the list. Nothing moves yet.
    func prepareMove() {
        guard !isChecking, !isBusy, !isScanning else { return }
        let items = movable, policy = policy
        isChecking = true
        moveTask = Task {
            let result = try? await TrashPlan.make(items, policy: policy)
            isChecking = false
            if !Task.isCancelled { plan = result }
        }
    }

    func cancelMove() {
        moveTask?.cancel()
        if !isMoving { plan = nil }
    }

    /// Moves exactly what the open confirmation lists.
    func performMove() {
        guard let plan, !plan.moves.isEmpty, !isBusy else { return }
        isMoving = true
        movedSoFar = 0
        let policy = policy, history = history
        let report: @Sendable (Int) -> Void = { [weak self] count in Task { @MainActor in self?.movedSoFar = count } }
        moveTask = Task {
            do {
                let receipt = try await TrashMover.run(plan, policy: policy) { receipt in
                    try history.save(receipt)
                    report(receipt.entries.count)
                }
                finish(receipt)
            } catch {
                problem = "The record of what moved could not be written, so Storage Doctor stopped. \(error.localizedDescription)"
                receipts = history.load()
                if let partial = receipts.first(where: { $0.id == plan.id }) { finish(partial) }
            }
            isMoving = false
            self.plan = nil
        }
    }

    private func finish(_ receipt: MoveReceipt) {
        receipts = [receipt] + receipts.filter { $0.id != receipt.id }
        for entry in receipt.moved {
            guard let index = items.firstIndex(where: { $0.id == entry.item.id }) else { continue }
            if entry.whole, entry.outcome == .moved {
                items.remove(at: index)
            } else {
                items[index].bytes = max(0, items[index].bytes - entry.bytes)
                items[index].parts = []
            }
        }
        selection.subtract(receipt.moved.map(\.id))
        reviewIDs.formIntersection(selection)
        saveItems()
        show(.history)
    }

    /// Puts back everything from one move, or only one item of it.
    func putBack(_ receipt: MoveReceipt, only entry: MoveReceipt.Entry? = nil) {
        guard !isBusy, let position = receipts.firstIndex(where: { $0.id == receipt.id }) else { return }
        var updated = receipts[position]
        var failures: [String] = []
        for index in updated.entries.indices where entry == nil || entry?.id == updated.entries[index].id {
            var returned: Int64 = 0
            for piece in updated.entries[index].pieces.indices where !updated.entries[index].pieces[piece].restored {
                do {
                    try TrashMover.restore(updated.entries[index].pieces[piece])
                    updated.entries[index].pieces[piece].restored = true
                    returned += updated.entries[index].pieces[piece].bytes
                } catch {
                    let reason = (error as? Refusal)?.reason ?? error.localizedDescription
                    failures.append("\(updated.entries[index].item.name): \(reason).")
                }
            }
            if returned > 0 { count(returned, backInto: updated.entries[index].item) }
        }
        receipts[position] = updated
        do { try history.save(updated) } catch { failures.append("The record could not be updated.") }
        saveItems()
        if !failures.isEmpty { problem = failures.joined(separator: "\n") }
    }

    private func count(_ bytes: Int64, backInto item: StorageItem) {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index].bytes += bytes
        } else {
            var item = item
            item.bytes = bytes
            items.append(item)
        }
    }

    private func saveItems() {
        items.sort { $0.bytes > $1.bytes }
        capacity = .current()
        // A scan that was stopped early never replaces the last complete one.
        guard let scanDate else { return }
        try? store.save(ScanSnapshot(date: scanDate, places: scannedPlaces, items: items, notes: notes))
    }

    func clearHistory() {
        do {
            try history.clear()
            receipts = []
            try toolHistory.clear()
            toolReceipts = []
        } catch { problem = "The history could not be cleared. \(error.localizedDescription)" }
    }

    func openTrash() {
        NSWorkspace.shared.open(URL.homeDirectory.appending(path: ".Trash"))
    }

    // MARK: Tools

    /// Selected items that only their own tool can remove, before the full check.
    var removable: [StorageItem] { selectedItems.filter { ToolKind.of($0) != nil } }

    /// Asks each tool about every item and freezes the list. Nothing is removed yet.
    func prepareRemoval() {
        guard !isChecking, !isBusy, !isScanning else { return }
        let items = removable, policy = ToolPolicy(files: policy)
        isChecking = true
        moveTask = Task {
            let result = try? await ToolPlan.make(items, policy: policy)
            isChecking = false
            if !Task.isCancelled { toolPlan = result }
        }
    }

    /// Closes the confirmation or, once running, stops before the next item.
    func cancelRemoval() {
        moveTask?.cancel()
        if isRemoving { isStopping = true } else { toolPlan = nil }
    }

    /// Removes exactly what the open confirmation lists.
    func performRemoval() {
        guard let toolPlan, !toolPlan.actions.isEmpty, !isBusy else { return }
        isRemoving = true
        isStopping = false
        removedSoFar = 0
        let policy = ToolPolicy(files: policy), history = toolHistory
        let report: @Sendable (Int) -> Void = { [weak self] count in Task { @MainActor in self?.removedSoFar = count } }
        moveTask = Task {
            do {
                finish(try await ToolCleaner.run(toolPlan, policy: policy) { receipt in
                    try history.save(receipt)
                    report(receipt.entries.filter { $0.outcome != .unknown }.count)
                })
            } catch {
                problem = "The record of what was removed could not be written, so Storage Doctor stopped. Scan again to see what is left. \(error.localizedDescription)"
                if let partial = history.load().first(where: { $0.id == toolPlan.id }) { finish(partial) }
            }
            isRemoving = false
            isStopping = false
            self.toolPlan = nil
        }
    }

    private func finish(_ receipt: ToolReceipt) {
        toolReceipts = [receipt] + toolReceipts.filter { $0.id != receipt.id }
        for entry in receipt.entries where entry.bytes > 0 || entry.outcome == .removed {
            guard let index = items.firstIndex(where: { $0.id == entry.item.id }) else { continue }
            let rest = items[index].bytes - entry.bytes
            // Part of a cache folder can stay, for example the npx tools next to npm's downloads.
            if entry.outcome == .removed, entry.kind != .cache || rest < 1_000_000 {
                items.remove(at: index)
            } else {
                items[index].bytes = max(0, rest)
            }
        }
        selection.subtract(receipt.removed.map(\.id))
        reviewIDs.formIntersection(selection)
        saveItems()
        show(.history)
    }

    // MARK: Finder

    func reveal(_ item: StorageItem) {
        guard let path = item.path else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func preview(_ item: StorageItem) {
        previewURL = item.path.map { URL(fileURLWithPath: $0) }
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func chooseFolders(prompt: String) -> [String] {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.urls.map(\.path) : []
    }

    func addProjectRoots() {
        for path in chooseFolders(prompt: "Add") where !projectRoots.contains(path) { projectRoots.append(path) }
    }
}

extension Sequence where Element == StorageItem {
    var totalBytes: Int64 { reduce(0) { $0 + $1.bytes } }
}
