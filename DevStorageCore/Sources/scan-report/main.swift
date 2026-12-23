import DevStorageCore
import Foundation

/// Prints totals from a real scan so they can be compared with du. Reads only.
func report() async throws {
    let options = ScanOptions(
        projectRoots: ScanOptions.suggestedProjectRoots(), hasFullDiskAccess: FullDiskAccess.isGranted(),
        isAppInstalled: { _ in true } // Launch Services is the app's job
    )
    let clock = ContinuousClock.now
    let verbose = CommandLine.arguments.contains("--items")
    print("full disk access:", options.hasFullDiskAccess)
    for await event in ScanEngine.scan(options) {
        switch event {
        case .finished(let place): print("\(ContinuousClock.now - clock)  \(place.title)")
        case .completed(let snapshot):
            for group in ItemGroup.allCases {
                let items = snapshot.items.filter { $0.group == group }
                guard !items.isEmpty else { continue }
                let total = items.reduce(0) { $0 + $1.bytes }
                print(String(format: "%8.2f GB  %4d  ", Double(total) / 1e9, items.count) + group.title)
                guard verbose else { continue }
                for item in items.sorted(by: { $0.bytes > $1.bytes }).prefix(8) {
                    print(String(format: "      %8.3f GB  ", Double(item.bytes) / 1e9) + "\(item.name) | \(item.detail) | \(item.path ?? "-")")
                }
            }
            // A dry run of the Trash checks. It plans and prints; it has no way to move anything.
            if CommandLine.arguments.contains("--plan") {
                let policy = CleanupPolicy(projectRoots: options.projectRoots, protectedFolders: [], isAppInstalled: { _ in true }, isAppRunning: { _ in false })
                let eligible = snapshot.items.filter { CleanupPolicy.unavailable($0) == nil }
                let start = ContinuousClock.now
                let plan = try await TrashPlan.make(eligible, policy: policy)
                print("plan: \(plan.moves.count) could move, \(plan.refused.count) refused, checked in \(ContinuousClock.now - start)")
                for move in plan.moves { print(String(format: "  MOVE %8.3f GB  ", Double(move.bytes) / 1e9) + "\(move.item.name) | \(move.targets.map(\.path).joined(separator: ", "))") }
                for refused in plan.refused { print("  STAY  \(refused.item.name) | \(refused.reason)") }
            }
            if CommandLine.arguments.contains("--plan") {
                let files = CleanupPolicy(projectRoots: options.projectRoots, protectedFolders: [], isAppInstalled: { _ in true }, isAppRunning: { _ in false })
                let plan = try await ToolPlan.make(snapshot.items.filter { ToolKind.of($0) != nil }, policy: ToolPolicy(files: files))
                for action in plan.actions { print("  TOOL  \(action.item.name) | \(action.bytes / 1_000_000) MB | \(action.tool) | \(action.apps.count) apps | \(action.notes.joined(separator: ". "))") }
                for refused in plan.refused { print("  STAY  \(refused.item.name) | \(refused.reason)") }
            }
            print("notes:", snapshot.notes.count)
            for note in snapshot.notes.prefix(15) { print("  ", note.path, "-", note.message) }
        default: break
        }
    }
}

try await report()
