import Foundation
import os

/// Walks the home folder for big files, photos and videos that nothing else has counted.
struct LargeFileScanner {
    let context: ScanContext

    static let videos: Set<String> = ["mov", "mp4", "m4v", "mkv", "avi", "webm", "mts", "m2ts", "mxf", "braw", "r3d", "prproj"]
    static let photos: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "raw", "dng", "cr2", "cr3", "nef", "arw", "raf", "psd"]
    private static let kinds: [String: String] = [
        "dmg": "Disk image", "iso": "Disk image", "xip": "Installer", "pkg": "Installer", "ipsw": "Installer",
        "zip": "Archive", "gz": "Archive", "tgz": "Archive", "tar": "Archive", "7z": "Archive", "rar": "Archive", "xz": "Archive",
        "wav": "Audio", "aif": "Audio", "aiff": "Audio", "mp3": "Audio", "m4a": "Audio", "flac": "Audio",
        "gguf": "AI model", "safetensors": "AI model", "onnx": "AI model", "pt": "AI model", "ckpt": "AI model",
        "sql": "Database", "sqlite": "Database", "db": "Database", "utm": "Virtual machine", "pvm": "Virtual machine",
        "vmwarevm": "Virtual machine", "raw": "Disk image", "img": "Disk image", "app": "App",
    ]
    private static let photoLibraries: Set<String> = ["photoslibrary", "aplibrary"]
    private static let videoLibraries: Set<String> = ["fcpbundle", "imovielibrary", "tvlibrary"]
    /// Below this, images are mostly icons and thumbnails rather than photos.
    static let smallestPhoto: Int64 = 100_000

    private struct Tally { var count = 0; var bytes: Int64 = 0 }
    private struct Found {
        var items: [StorageItem] = []
        /// By folder, for files too small to list on their own.
        var photos: [String: Tally] = [:], videos: [String: Tally] = [:]
    }

    func scan() async throws {
        let home = context.home
        let cloud = [home + "/Library/CloudStorage", home + "/Library/Mobile Documents"]
        for path in cloud where FileFacts.exists(path) { context.note(path, .cloud, "Cloud files are not scanned") }
        let skip = context.claimed.union(cloud).union(Catalog.allPaths(home: home))
            .union([home + "/.Trash", home + "/Library"])

        // One job per top folder keeps several disks' worth of queues busy.
        let roots = (FileFacts.children(home).map { home + "/" + $0 }
            + FileFacts.children(home + "/Library").map { home + "/Library/" + $0 })
            .filter { !skip.contains($0) }

        let merged = OSAllocatedUnfairLock(initialState: Found())
        try await context.forEach(roots, width: 6) { root in
            if context.needsFullDiskAccess(root) {
                context.note(root, .noAccess, "Needs Full Disk Access")
                return
            }
            let found = try walk(root, skip: skip)
            found.items.forEach { context.add($0) }
            merged.withLock { all in
                let add = { (a: Tally, b: Tally) in Tally(count: a.count + b.count, bytes: a.bytes + b.bytes) }
                all.photos.merge(found.photos, uniquingKeysWith: add)
                all.videos.merge(found.videos, uniquingKeysWith: add)
            }
        }
        summarise(merged.withLock { $0 })
    }

    private func walk(_ root: String, skip: Set<String>) throws -> Found {
        var found = Found()
        let threshold = context.options.largeFileThreshold
        try DiskWalker.walk(root) { entry in
            if entry.isDenied {
                context.note(entry.path, .noAccess, "macOS did not allow access")
                return .skip
            }
            if entry.isDirectory {
                let name = entry.name, path = entry.path
                if name == "node_modules" || name == ".git" || skip.contains(path) { return .skip }
                let ext = (name as NSString).pathExtension
                guard !ext.isEmpty, ProjectScanner.packageExtensions.contains(ext) else { return .descend }
                if let item = try? package(path, ext: ext, threshold: threshold) { found.items.append(item) }
                return .skip
            }
            guard entry.isFile else { return .skip }
            let size = entry.allocated
            guard size >= Self.smallestPhoto else { return .skip }
            let ext = (entry.name as NSString).pathExtension.lowercased()
            let isVideo = Self.videos.contains(ext), isPhoto = Self.photos.contains(ext)
            guard size >= threshold || isVideo || isPhoto else { return .skip }
            let path = entry.path
            guard !skip.contains(path) else { return .skip }
            let info = entry.stat
            if info.st_nlink > 1, !context.links.claim(device: info.st_dev, inode: info.st_ino) { return .skip }
            let hidden = context.isHidden(path)
            if size >= threshold {
                found.items.append(file(path, ext: ext, size: size, logical: info.st_size, hidden: hidden, isVideo: isVideo, isPhoto: isPhoto))
            } else if !hidden {
                let folder = (path as NSString).deletingLastPathComponent
                if isVideo {
                    found.videos[folder, default: Tally()].count += 1
                    found.videos[folder, default: Tally()].bytes += size
                } else {
                    found.photos[folder, default: Tally()].count += 1
                    found.photos[folder, default: Tally()].bytes += size
                }
            }
            return .skip
        }
        return found
    }

    private func file(_ path: String, ext: String, size: Int64, logical: Int64, hidden: Bool, isVideo: Bool, isPhoto: Bool) -> StorageItem {
        context.meter.add(size, at: path)
        return Self.item(path, ext: ext, size: size, logical: logical, hidden: hidden, isVideo: isVideo, isPhoto: isPhoto)
    }

    static func item(_ path: String, ext: String, size: Int64, logical: Int64, hidden: Bool, isVideo: Bool, isPhoto: Bool) -> StorageItem {
        let group: ItemGroup = hidden ? .appData : isVideo ? .videos : isPhoto ? .photos : .otherFiles
        let kind = isVideo ? "Video" : isPhoto ? "Photo" : kinds[ext] ?? (hidden ? "App data" : "File")
        return StorageItem(
            id: path, name: (path as NSString).lastPathComponent, path: path, group: group, safety: .yours, detail: kind,
            consequence: hidden ? "An app keeps this for itself. Remove it from inside that app" : "Your own file, so look at it before you remove it",
            bytes: size, logicalBytes: logical, lastUsed: FileFacts.lastOpened(path), hidden: hidden, selectable: !hidden
        )
    }

    /// Libraries, bundles and virtual machines count as one thing and are never opened up.
    private func package(_ path: String, ext: String, threshold: Int64) throws -> StorageItem? {
        let size = try DiskWalker.measure(path, links: context.links, meter: context.meter)
        if size.denied > 0 { context.note(path, .noAccess, "macOS did not allow access") }
        guard size.allocated >= threshold else { return nil }
        let hidden = context.isHidden(path)
        let isPhotos = Self.photoLibraries.contains(ext), isVideos = Self.videoLibraries.contains(ext)
        return StorageItem(
            id: path, name: (path as NSString).lastPathComponent, path: path,
            group: hidden ? .appData : isPhotos ? .photos : isVideos ? .videos : .otherFiles, safety: .yours,
            detail: isPhotos ? "Photo library" : isVideos ? "Video library" : Self.kinds[ext] ?? "Package",
            consequence: "Manage this in the app that made it", bytes: size.allocated, sharedBytes: size.shared,
            logicalBytes: size.logical, lastUsed: FileFacts.lastOpened(path), hidden: hidden, selectable: false
        )
    }

    /// Folders full of photos become rows. Everything smaller is added up so the totals stay honest.
    private func summarise(_ found: Found) {
        var smallPhotos: [String: Tally] = [:]
        for (folder, tally) in found.photos {
            guard tally.bytes >= context.options.largeFileThreshold else {
                smallPhotos[folder] = tally
                continue
            }
            context.add(StorageItem(
                id: "photos:" + folder, name: (folder as NSString).lastPathComponent, path: folder, group: .photos,
                safety: .yours, detail: "\(tally.count) photos", consequence: "Your own files, so look at them before you remove any",
                bytes: tally.bytes, lastUsed: FileFacts.modified(folder), count: tally.count, hidden: false, selectable: false
            ))
        }
        for (folders, group) in [(smallPhotos, ItemGroup.photos), (found.videos, .videos)] where !folders.isEmpty {
            let count = folders.values.reduce(0) { $0 + $1.count }
            context.add(StorageItem(
                id: MediaSummary.idPrefix + group.rawValue, name: MediaSummary.name(count, group), path: nil, group: group, safety: .yours,
                detail: group.title, consequence: "Your own files, so look at them before you remove any",
                bytes: folders.values.reduce(0) { $0 + $1.bytes }, count: count,
                parts: folders.map { ItemPart(name: $0.key, bytes: $0.value.bytes) }.sorted { ($0.bytes, $0.name) > ($1.bytes, $1.name) },
                hidden: false, selectable: false
            ))
        }
    }
}
