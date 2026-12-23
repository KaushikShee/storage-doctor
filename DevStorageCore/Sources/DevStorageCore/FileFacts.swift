import CoreServices
import Darwin
import Foundation

/// Small read-only questions about single paths.
enum FileFacts {
    static func exists(_ path: String) -> Bool { info(path) != nil }

    static func info(_ path: String) -> stat? {
        var value = stat()
        return lstat(path, &value) == 0 ? value : nil
    }

    /// True only when the file system says the path is gone. A permission error or an
    /// unplugged disk is not proof that something was deleted.
    static func isGone(_ path: String) -> Bool {
        if path.hasPrefix("/Volumes/") {
            let volume = path.split(separator: "/").prefix(2).joined(separator: "/")
            guard exists("/" + volume) else { return false }
        }
        var value = stat()
        return lstat(path, &value) != 0 && errno == ENOENT
    }

    static func children(_ path: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted()
    }

    static func isDirectory(_ path: String) -> Bool {
        info(path).map { $0.st_mode & S_IFMT == S_IFDIR } ?? false
    }

    static func modified(_ path: String) -> Date? {
        info(path).map { Date(timeIntervalSince1970: TimeInterval($0.st_mtimespec.tv_sec)) }
    }

    /// The date Finder shows as "Last opened", falling back to the modification date.
    static func lastOpened(_ path: String) -> Date? {
        if let item = MDItemCreateWithURL(nil, URL(fileURLWithPath: path) as CFURL),
           let date = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date {
            return date
        }
        return modified(path)
    }

    static func plist(_ path: String) -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }

    static func isHidden(_ path: String, home: String) -> Bool {
        if path.hasPrefix(home + "/Library/") { return true }
        if !path.hasPrefix(home + "/") {
            return path.hasPrefix("/Library/") || path.hasPrefix("/opt/") || path.hasPrefix("/usr/")
                || path.hasPrefix("/private/")
        }
        return path.dropFirst(home.count).split(separator: "/").contains { $0.hasPrefix(".") }
    }

    /// Drops folders that sit inside another folder in the list, and repeats of the same folder
    /// spelled with different letter case.
    static func outermost(_ paths: [String]) -> [String] {
        var seen = Set<UInt64>()
        let unique = paths.filter { path in info(path).map { seen.insert($0.st_ino).inserted } ?? false }
        return unique.filter { path in
            !unique.contains { $0 != path && Protection.isInside(path, $0) }
        }
    }
}
