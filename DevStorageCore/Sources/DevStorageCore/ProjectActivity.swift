import Foundation

/// When a project was last worked on. Changing a file leaves the folders around it as they were,
/// so every file is looked at, not only the top of the project.
enum ProjectActivity {
    private static let manifests = [
        "package.json", "pnpm-workspace.yaml", "pubspec.yaml", "Podfile", "Package.swift", "Cargo.toml", "go.mod", "pom.xml",
        "build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts",
        "pyproject.toml", "requirements.txt", "Pipfile", "setup.py",
    ]

    /// The whole project around a folder: its repository, or else the highest folder that still describes a project.
    /// "app/ios" belongs to "app", and every package of a workspace belongs to the workspace.
    static func root(of folder: String, home: String, projectRoots: [String]) -> String {
        var best = folder, current = folder
        while current.count > 1, current != home {
            if FileFacts.exists(current + "/.git") { return current }
            // The folder that holds all projects is not one itself.
            if projectRoots.contains(current) { break }
            if manifests.contains(where: { FileFacts.exists(current + "/" + $0) }) { best = current }
            current = (current as NSString).deletingLastPathComponent
        }
        return best
    }

    /// The newest sign of work: an edited file, a build, an install or something done with Git.
    /// Nil when part of the project can't be read, because then nobody can say. With `cutoff`, the
    /// search ends at the first sign that is newer.
    static func lastWorked(in root: String, home: String, cutoff: Date = .distantFuture) throws -> Date? {
        // Everything else in the home folder is not part of a project that sits right in it.
        guard root != home else { return nil }
        var newest: Date?, unreadable = false
        func see(_ date: Date?) { if let date, newest.map({ date > $0 }) ?? true { newest = date } }
        try DiskWalker.walk(root) { entry in
            if let newest, newest > cutoff { return .skip }
            if entry.isDenied { unreadable = true; return .skip }
            let name = entry.name
            guard entry.isDirectory else {
                // Folders are ignored on purpose: moving one thing to the Trash changes the date of the folder it was in.
                if entry.isFile, name != ".DS_Store" { see(entry.modified) }
                return .skip
            }
            guard entry.level > 0 else { return .descend }
            switch name {
            case "node_modules":
                see(installed(entry.path))
                return .skip
            case ".git":
                for file in ["index", "HEAD", "logs/HEAD"] { see(FileFacts.modified(entry.path + "/" + file)) }
                return .skip
            case ".Trash", ".svn", ".hg": return .skip
            default: return ProjectScanner.packageExtensions.contains((name as NSString).pathExtension) ? .skip : .descend
            }
        }
        if let newest, newest > cutoff { return newest }
        return unreadable ? nil : newest
    }

    /// Packages keep the dates they were published with, so this asks the notes that package managers leave.
    private static func installed(_ nodeModules: String) -> Date? {
        let notes = FileFacts.children(nodeModules).filter { $0.hasPrefix(".") && $0 != ".DS_Store" }
        return ([nodeModules] + notes.map { nodeModules + "/" + $0 }).compactMap(FileFacts.modified).max()
    }
}
