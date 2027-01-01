import Foundation

/// Package caches and developer tools at known locations.
struct KnownFolderScanner {
    let context: ScanContext

    func scan(_ folders: [KnownFolder]) async throws {
        try await context.forEach(folders) { folder in
            let paths = folder.paths.map { Catalog.expand($0, home: context.home) }.filter(FileFacts.isDirectory)
            guard let first = paths.first else { return }
            context.claim(paths)
            guard let size = try context.measure(paths) else { return }
            context.add(StorageItem(
                id: first, name: folder.name, path: first, group: folder.group, safety: folder.safety,
                detail: folder.inside, consequence: folder.consequence,
                bytes: size.allocated, sharedBytes: size.shared, logicalBytes: size.logical,
                lastUsed: size.newest, count: size.files,
                parts: paths.count > 1 ? paths.dropFirst().map { ItemPart(name: "Also in " + context.display($0), bytes: 0) } : [],
                hidden: context.isHidden(first)
            ))
        }
    }

    /// Folders in ~/.cache that no rule above recognises. Shown, but never called disposable.
    func scanUnknownCaches() async throws {
        let root = context.home + "/.cache"
        let known = Catalog.allPaths(home: context.home)
        let unknown = FileFacts.children(root).map { root + "/" + $0 }.filter { path in
            FileFacts.isDirectory(path) && !known.contains { Protection.isInside($0, path) }
        }
        try await context.forEach(unknown) { path in
            guard let size = try context.measure([path]), size.allocated > 10_000_000 else { return }
            context.add(StorageItem(
                id: path, name: (path as NSString).lastPathComponent, path: path, group: .toolCaches, safety: .yours,
                detail: "Unrecognized cache", consequence: "Storage Doctor doesn’t know this tool, so check what uses it",
                bytes: size.allocated, sharedBytes: size.shared, logicalBytes: size.logical,
                lastUsed: size.newest, count: size.files, hidden: true
            ))
        }
    }
}

/// Data whose app or Node version is no longer in use. Deleted Xcode projects and simulators
/// without a runtime are found by `XcodeScanner`.
struct LeftoverScanner {
    let context: ScanContext

    func scan() async throws {
        var jobs: [(name: String, paths: [String], isCache: Bool)] = []
        for app in Catalog.apps where !app.bundleIDs.contains(where: context.options.isAppInstalled) {
            jobs.append((app.name + " data", app.folders.map { Catalog.expand($0, home: context.home) }, false))
        }
        if !Catalog.androidStudioIDs.contains(where: context.options.isAppInstalled) {
            for base in ["/Library/Caches/Google", "/Library/Application Support/Google"] {
                let root = context.home + base
                for folder in FileFacts.children(root) where folder.hasPrefix("AndroidStudio") {
                    let isCache = base.contains("Caches")
                    jobs.append(("\(folder) \(isCache ? "cache" : "settings")", [root + "/" + folder], isCache))
                }
            }
        }
        try await context.forEach(jobs) { job in
            let paths = job.paths.filter(FileFacts.isDirectory)
            guard let first = paths.first, let size = try context.measure(paths), size.allocated > 1_000_000 else { return }
            context.claim(paths)
            context.add(StorageItem(
                id: first, name: job.name, path: first, group: .leftovers, safety: .leftover,
                detail: job.isCache ? "App uninstalled" : "May hold saved work",
                consequence: job.isCache ? "Made again if you reinstall the app" : "May hold settings and work saved nowhere else",
                bytes: size.allocated, sharedBytes: size.shared, logicalBytes: size.logical, lastUsed: size.newest, hidden: true,
                disposable: job.isCache
            ))
        }
        try await scanNodeVersions()
    }

    private func scanNodeVersions() async throws {
        let root = context.home + "/.nvm/versions/node"
        let versions = FileFacts.children(root).filter { $0.hasPrefix("v") }
        guard !versions.isEmpty else { return }
        let alias = (try? String(contentsOfFile: context.home + "/.nvm/alias/default", encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Without the project scan there is no evidence about which versions are still needed.
        let unused = context.options.places.contains(.projects)
            ? Self.unusedNodeVersions(installed: versions, requested: context.requestedNodeVersions, defaultAlias: alias) : []
        try await context.forEach(versions) { version in
            let path = root + "/" + version
            guard let size = try context.measure([path]) else { return }
            let stale = unused.contains(version)
            context.add(StorageItem(
                id: path, name: "Node " + version.dropFirst(), path: path, group: stale ? .leftovers : .toolInstalls,
                safety: stale ? .leftover : .yours, detail: stale ? "No .nvmrc asks for it" : "Installed with nvm",
                consequence: "Run nvm install \(version.dropFirst())", bytes: size.allocated, sharedBytes: size.shared,
                logicalBytes: size.logical, lastUsed: size.newest, hidden: true
            ))
        }
    }

    /// Keeps the default, the newest and anything a project names. With no numeric default, keeps everything.
    static func unusedNodeVersions(installed: [String], requested: Set<String>, defaultAlias: String?) -> Set<String> {
        func number(_ text: String) -> String { text.hasPrefix("v") ? String(text.dropFirst()) : text }
        func satisfies(_ version: String, _ wanted: String) -> Bool {
            number(version) == number(wanted) || number(version).hasPrefix(number(wanted) + ".")
        }
        // Aliases such as "lts/*" cannot be resolved offline.
        let wanted = requested.union([defaultAlias].compactMap { $0 })
        let numeric = wanted.filter { number($0).first?.isNumber == true }
        guard let defaultAlias, numeric.count == wanted.count, number(defaultAlias).first?.isNumber == true else { return [] }
        let newest = installed.max { number($0).compare(number($1), options: .numeric) == .orderedAscending }
        return Set(installed.filter { version in version != newest && !numeric.contains { satisfies(version, $0) } })
    }
}
