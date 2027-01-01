import Foundation

/// Xcode's folders plus the simulator inventory reported by simctl.
struct XcodeScanner {
    let context: ScanContext
    private var developer: String { context.home + "/Library/Developer" }

    private enum Job: Sendable {
        case derivedData(String), deviceSupport(String), export(String), device(Device)
        case folder(name: String, paths: [String], group: ItemGroup, safety: Safety, detail: String, consequence: String)
    }

    func scan() async throws {
        var jobs: [Job] = []
        for root in Self.derivedDataRoots(home: context.home) {
            context.claim([root])
            jobs += folders(in: root).map(Job.derivedData)
        }
        for platform in ["iOS", "watchOS", "tvOS", "visionOS", "macOS"] {
            jobs += folders(in: developer + "/Xcode/\(platform) DeviceSupport").map(Job.deviceSupport)
        }
        for day in folders(in: developer + "/Xcode/Archives") {
            jobs += folders(in: day).filter { $0.hasSuffix(".xcarchive") }.map(Job.export)
        }
        jobs.append(.folder(name: "Test devices", paths: [developer + "/XCTestDevices"], group: .simulators, safety: .yours, detail: "UI test clones", consequence: "Xcode makes new ones for UI tests"))
        jobs.append(.folder(name: "Preview devices", paths: [developer + "/Xcode/UserData/Previews"], group: .simulators, safety: .yours, detail: "SwiftUI previews", consequence: "Xcode makes new ones for previews"))
        jobs.append(.folder(name: "Simulator caches", paths: [developer + "/CoreSimulator/Caches", "/Library/Developer/CoreSimulator/Caches"], group: .runtimes, safety: .rebuilds, detail: "Shared caches", consequence: "The next simulator start takes longer"))

        if Self.hasDeveloperTools() {
            if let data = ToolRunner.run("/usr/bin/xcrun", ToolPolicy.simctl(["list", "devices", "-j"], home: context.home)), let devices = Self.devices(from: data) {
                jobs += devices.map(Job.device)
            } else {
                context.note(developer + "/CoreSimulator", .toolUnavailable, "Xcode did not list its simulators")
            }
            if let data = ToolRunner.run("/usr/bin/xcrun", ["simctl", "runtime", "list", "-j"]), let runtimes = Self.runtimes(from: data) {
                runtimes.forEach { context.add($0) }
            } else {
                context.note("Simulator runtimes", .toolUnavailable, "Xcode did not list its runtimes")
            }
        } else {
            context.note("Xcode", .toolUnavailable, "Xcode is not installed, so simulators were not listed")
        }
        // Known even when simctl is not, so the large-file pass never lists simulator internals.
        context.claim([developer + "/CoreSimulator", developer + "/Xcode"])
        try await context.forEach(jobs) { try self.measure($0) }
    }

    private func measure(_ job: Job) throws {
        switch job {
        case .derivedData(let path): context.add(try derivedData(path))
        case .export(let path): context.add(try export(path))
        case .device(let device): context.add(try simulator(device))
        case .deviceSupport(let path):
            guard let size = try context.measure([path]) else { return }
            let platform = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
                .replacingOccurrences(of: " DeviceSupport", with: "")
            let folder = (path as NSString).lastPathComponent
            context.add(StorageItem(
                id: path, name: folder.first?.isNumber == true ? "\(platform) \(folder)" : folder, path: path,
                group: .deviceSupport, safety: .rebuilds, detail: platform,
                consequence: "Copied again when you plug in a device on that version",
                bytes: size.allocated, sharedBytes: size.shared, logicalBytes: size.logical,
                lastUsed: FileFacts.modified(path), hidden: true
            ))
        case .folder(let name, let paths, let group, let safety, let detail, let consequence):
            guard let size = try context.measure(paths) else { return }
            context.add(StorageItem(
                id: paths[0], name: name, path: paths.first(where: FileFacts.exists), group: group, safety: safety,
                detail: detail, consequence: consequence, bytes: size.allocated, sharedBytes: size.shared,
                logicalBytes: size.logical, lastUsed: size.newest, hidden: true
            ))
        }
    }

    private func folders(in path: String) -> [String] {
        FileFacts.children(path).map { path + "/" + $0 }.filter(FileFacts.isDirectory)
    }

    // MARK: Derived data

    static func derivedDataRoots(home: String) -> [String] {
        var roots = [home + "/Library/Developer/Xcode/DerivedData"]
        // Relative custom locations live inside each project and are found by the project scan.
        if let custom = CFPreferencesCopyAppValue("IDECustomDerivedDataLocation" as CFString, "com.apple.dt.Xcode" as CFString) as? String,
           custom.hasPrefix("/") { roots.append(custom) }
        return FileFacts.outermost(roots)
    }

    func derivedData(_ path: String) throws -> StorageItem? {
        guard let size = try context.measure([path]) else { return nil }
        let folder = (path as NSString).lastPathComponent
        let info = FileFacts.plist(path + "/info.plist")
        var item = StorageItem(
            id: path, name: Self.derivedDataName(folder), path: path, group: .derivedData, safety: .rebuilds,
            detail: "Shared", consequence: "Next build takes longer",
            bytes: size.allocated, sharedBytes: size.shared, logicalBytes: size.logical, hidden: context.isHidden(path)
        )
        item.parts = try parts(of: path)
        guard let workspace = info?["WorkspacePath"] as? String else { return item }
        item.lastUsed = info?["LastAccessedDate"] as? Date ?? size.newest
        item.detail = context.display(workspace)
        if FileFacts.isGone(workspace) {
            item.group = .leftovers
            item.safety = .leftover
            item.disposable = true
            item.name += " build data"
            item.detail = "Project folder gone"
            item.consequence = "Was built from \(context.display(workspace))"
        }
        return item
    }

    private func parts(of path: String) throws -> [ItemPart] {
        // A throwaway registry: these bytes are already counted in the parent.
        let links = LinkRegistry()
        return try folders(in: path)
            .map { ItemPart(name: ($0 as NSString).lastPathComponent, bytes: try DiskWalker.measure($0, links: links).allocated) }
            .filter { $0.bytes > 1_000_000 }
            .sorted { $0.bytes > $1.bytes }
    }

    /// "DeliveryApp-bxqvhzklmnopqrstuvwxyzabcdef" becomes "DeliveryApp".
    static func derivedDataName(_ folder: String) -> String {
        let base = folder.replacingOccurrences(of: ".noindex", with: "")
        guard let dash = base.lastIndex(of: "-") else { return base }
        let suffix = base[base.index(after: dash)...]
        return suffix.count == 28 && suffix.allSatisfy(\.isLowercase) ? String(base[..<dash]) : base
    }

    // MARK: Archives and exports

    func export(_ path: String) throws -> StorageItem? {
        let measured = FileFacts.isDirectory(path)
            ? try context.measure([path])
            : try DiskWalker.measure(path, links: context.links, meter: context.meter)
        guard let size = measured else { return nil }
        let ext = (path as NSString).pathExtension
        var name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let kinds = ["xcarchive": "Archive", "ipa": "App export", "xcresult": "Test results", "dSYM": "Debug symbols"]
        var created = FileFacts.modified(path)
        if ext == "xcarchive", let info = FileFacts.plist(path + "/Info.plist") {
            let version = (info["ApplicationProperties"] as? [String: Any])?["CFBundleShortVersionString"] as? String
            name = [info["Name"] as? String ?? name, version].compactMap { $0 }.joined(separator: " ")
            created = info["CreationDate"] as? Date ?? created
        }
        return StorageItem(
            id: path, name: name, path: path, group: .archives, safety: .yours, detail: kinds[ext] ?? "Export",
            consequence: ext == "ipa" ? "You may not be able to export this build again" : "Needed to read crash reports",
            bytes: size.allocated, sharedBytes: size.shared, logicalBytes: size.logical,
            lastUsed: created, hidden: context.isHidden(path)
        )
    }

    // MARK: Simulators

    struct Device: Sendable, Equatable {
        var udid: String, name: String, state: String, runtime: String
        var available: Bool, dataPath: String?, lastUsed: Date?
        var runtimeID = "", typeID = ""
    }

    /// /usr/bin/xcrun opens an install dialog when no tools are present, so ask xcode-select first.
    static func hasDeveloperTools() -> Bool { ToolRunner.run("/usr/bin/xcode-select", ["-p"], timeout: 5) != nil }

    static func devices(from data: Data) -> [Device]? {
        struct Response: Decodable {
            struct Entry: Decodable {
                let udid: String, name: String, state: String
                let isAvailable: Bool?, dataPath: String?, lastUsedAt: String?, lastBootedAt: String?, deviceTypeIdentifier: String?
            }
            let devices: [String: [Entry]]
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        return response.devices.flatMap { runtime, entries in
            entries.map {
                Device(udid: $0.udid, name: $0.name, state: $0.state, runtime: runtimeName(runtime),
                       available: $0.isAvailable ?? true, dataPath: $0.dataPath,
                       lastUsed: date($0.lastUsedAt ?? $0.lastBootedAt),
                       runtimeID: runtime, typeID: $0.deviceTypeIdentifier ?? "")
            }
        }.sorted { ($0.name, $0.udid) < ($1.name, $1.udid) }
    }

    /// "com.apple.CoreSimulator.SimRuntime.iOS-26-1" becomes "iOS 26.1".
    static func runtimeName(_ identifier: String) -> String {
        let pieces = (identifier.components(separatedBy: ".").last ?? identifier).split(separator: "-")
        guard let platform = pieces.first else { return identifier }
        let version = pieces.dropFirst().prefix { $0.allSatisfy(\.isNumber) }
        guard !version.isEmpty else { return pieces.joined(separator: " ") }
        let rest = pieces.dropFirst(1 + version.count).joined(separator: "-")
        return "\(platform) \(version.joined(separator: "."))" + (rest.isEmpty ? "" : " (\(rest))")
    }

    private static func date(_ text: String?) -> Date? {
        text.flatMap { try? Date($0, strategy: .iso8601) }
    }

    func simulator(_ device: Device) throws -> StorageItem? {
        let data = device.dataPath ?? developer + "/CoreSimulator/Devices/\(device.udid)/data"
        let folder = (data as NSString).deletingLastPathComponent
        guard let size = try context.measure([folder]) else { return nil }
        let gone = !device.available
        return StorageItem(
            id: device.udid, name: gone ? device.name + " simulator" : device.name, path: folder,
            group: gone ? .leftovers : .simulators, safety: gone ? .leftover : .yours,
            detail: gone ? "\(device.runtime) runtime removed" : device.runtime,
            consequence: "Installed apps and test data go too",
            bytes: size.allocated, sharedBytes: size.shared, logicalBytes: size.logical,
            lastUsed: device.lastUsed ?? FileFacts.modified(data), hidden: true
        )
    }

    struct Runtime: Decodable, Sendable {
        let identifier: String, version: String?, build: String?, state: String?, deletable: Bool?
        let sizeBytes: Int64?, runtimeIdentifier: String?, lastUsedAt: String?
    }

    static func runtimeEntries(from data: Data) -> [Runtime]? {
        (try? JSONDecoder().decode([String: Runtime].self, from: data))?.values.sorted { $0.identifier < $1.identifier }
    }

    /// Runtime disk images are measured by simctl. Their mounted copies are never added on top.
    static func runtimes(from data: Data) -> [StorageItem]? {
        runtimeEntries(from: data)?.map { entry in
            StorageItem(
                id: entry.identifier, name: entry.runtimeIdentifier.map(runtimeName) ?? entry.version ?? "Runtime",
                path: nil, group: .runtimes, safety: .yours, detail: entry.build.map { "Build \($0)" } ?? "",
                consequence: "Xcode downloads it again when you need it", bytes: entry.sizeBytes ?? 0,
                lastUsed: date(entry.lastUsedAt), hidden: true, selectable: entry.deletable ?? false
            )
        }
    }
}
