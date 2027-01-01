import Foundation

/// Finds node_modules, generated build folders and exported apps inside project roots.
struct ProjectScanner {
    let context: ScanContext

    enum Finding: Sendable {
        case nodeModules(String)
        case build(path: String, label: String, safety: Safety, consequence: String)
        case export(String)
        case nodeVersion(String)

        /// The folder this was generated in. Its age depends on the project there.
        var project: String? {
            switch self {
            case .nodeModules(let path), .build(let path, _, _, _): (path as NSString).deletingLastPathComponent
            case .export, .nodeVersion: nil
            }
        }
    }

    static let exportExtensions: Set<String> = ["ipa", "xcarchive", "xcresult", "dSYM"]
    private static let opaque: Set<String> = [".git", ".Trash", ".svn", ".hg"]
    static let packageExtensions: Set<String> = [
        "app", "photoslibrary", "fcpbundle", "imovielibrary", "tvlibrary", "musiclibrary", "aplibrary",
        "sparsebundle", "utm", "pvm", "vmwarevm", "logicx", "band", "bundle", "framework",
    ]

    func scan() async throws {
        let roots = FileFacts.outermost(context.options.projectRoots)
        var findings: [Finding] = []
        for root in roots { findings += try find(in: root) }
        try await context.checkActivity(around: findings.compactMap(\.project))
        try await context.forEach(findings) { try self.measure($0) }
    }

    func find(in root: String) throws -> [Finding] {
        var findings: [Finding] = []
        let library = context.home + "/Library"
        try DiskWalker.walk(root) { entry in
            if entry.isDenied {
                context.note(entry.path, .noAccess, "macOS did not allow access")
                return .skip
            }
            let name = entry.name
            let ext = (name as NSString).pathExtension
            if entry.isFile {
                if ext == "ipa" { findings.append(.export(entry.path)) }
                if name == ".nvmrc" || name == ".node-version" { findings.append(.nodeVersion(entry.path)) }
                return .skip
            }
            guard entry.isDirectory, entry.level > 0 else { return .descend }
            if Self.opaque.contains(name) || entry.path == library { return .skip }
            if name == "node_modules" {
                findings.append(.nodeModules(entry.path))
                return .skip
            }
            if Self.exportExtensions.contains(ext) {
                findings.append(.export(entry.path))
                return .skip
            }
            if Self.packageExtensions.contains(ext) { return .skip }
            if Catalog.buildRules[name] != nil {
                let path = entry.path
                let parent = (path as NSString).deletingLastPathComponent
                if let rule = Catalog.buildRule(parent: parent, name: name) {
                    findings.append(.build(path: path, label: rule.label, safety: rule.safety, consequence: rule.consequence))
                    return .skip
                }
            }
            return .descend
        }
        return findings
    }

    private func measure(_ finding: Finding) throws {
        switch finding {
        case .nodeModules(let path):
            context.add(try nodeModules(path))
        case .build(let path, let label, let safety, let consequence):
            guard let size = try context.measure([path]) else { return }
            let project = (path as NSString).deletingLastPathComponent
            context.add(StorageItem(
                id: path, name: Self.projectName(project) + "/" + (path as NSString).lastPathComponent, path: path,
                group: .buildFolders, safety: safety, detail: label, consequence: consequence,
                bytes: size.allocated, sharedBytes: size.shared, logicalBytes: size.logical,
                // An environment can be in daily use without ever changing, so the project decides too.
                lastUsed: context.lastWorked(around: project).map { max($0, size.newest ?? $0) },
                count: size.files, hidden: context.isHidden(path)
            ))
        case .export(let path):
            context.add(try XcodeScanner(context: context).export(path))
        case .nodeVersion(let path):
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return }
            context.requestNodeVersion(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private func nodeModules(_ path: String) throws -> StorageItem {
        let project = (path as NSString).deletingLastPathComponent
        let result = try DiskWalker.measureNodeModules(path, links: context.links, meter: context.meter)
        let manager = Self.packageManager(for: project, stopAt: context.home)
        return StorageItem(
            id: path, name: Self.projectName(project), path: path, group: .nodeModules, safety: .rebuilds,
            detail: manager?.name ?? "Unknown", consequence: "Run your install command in the project",
            bytes: result.total.allocated, sharedBytes: result.total.shared, logicalBytes: result.total.logical,
            lastUsed: context.lastWorked(around: project), count: result.packages, restoreCommand: manager?.install,
            parts: Array(result.parts.prefix(12)), hidden: context.isHidden(path)
        )
    }

    /// Platform folders say nothing on their own, so "ios" becomes "delivery-app/ios".
    static func projectName(_ path: String) -> String {
        let name = (path as NSString).lastPathComponent
        let generic: Set<String> = [
            "ios", "android", "app", "web", "client", "server", "frontend", "backend", "api", "src", "functions",
            "admin", "mobile", "example",
        ]
        guard generic.contains(name.lowercased()) else { return name }
        let parent = (path as NSString).deletingLastPathComponent
        return parent.count > 1 ? projectName(parent) + "/" + name : name
    }

    static func packageManager(for project: String, stopAt home: String) -> (name: String, install: String)? {
        lockfile(for: project, stopAt: home) ?? (FileFacts.exists(project + "/package.json") ? ("npm", "npm install") : nil)
    }

    /// The manager whose lockfile pins this project's packages.
    static func lockfile(for project: String, stopAt home: String) -> (name: String, install: String)? {
        let lockfiles = [
            ("pnpm-lock.yaml", "pnpm", "pnpm install"), ("yarn.lock", "Yarn", "yarn install"),
            ("bun.lock", "Bun", "bun install"), ("bun.lockb", "Bun", "bun install"),
            ("package-lock.json", "npm", "npm install"), ("npm-shrinkwrap.json", "npm", "npm install"),
        ]
        var folder = project
        // A workspace keeps its lockfile at the top, so look upwards until the repository root.
        while folder.count > 1, folder != home {
            if let match = lockfiles.first(where: { FileFacts.exists(folder + "/" + $0.0) }) {
                return (match.1, match.2)
            }
            if FileFacts.exists(folder + "/.git") { break }
            folder = (folder as NSString).deletingLastPathComponent
        }
        return nil
    }
}
