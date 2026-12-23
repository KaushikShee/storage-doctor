import Foundation

/// Rows that stand for many photos or videos, each too small to list on its own.
/// They can't be picked as a whole, but they lead to the folders and files inside.
public enum MediaSummary {
    static let idPrefix = "small:"
    private static let folderPrefix = "photos:"

    static func name(_ count: Int, _ group: ItemGroup) -> String {
        let one = group == .videos ? "video" : "photo"
        return "\(count.formatted()) smaller \(one)\(count == 1 ? "" : "s")"
    }

    public static func isSummary(_ item: StorageItem) -> Bool {
        item.id.hasPrefix(idPrefix) || item.id.hasPrefix(folderPrefix)
    }

    /// The folders the files are in, biggest first. Empty for scans saved before folders were kept.
    public static func folders(_ item: StorageItem) -> [ItemPart] {
        if item.id.hasPrefix(folderPrefix), let path = item.path { return [ItemPart(name: path, bytes: item.bytes)] }
        return item.id.hasPrefix(idPrefix) ? item.parts : []
    }

    /// The files that were added up for this folder, read again so the list is current.
    public static func files(in folder: String, for item: StorageItem, home: String = NSHomeDirectory(), threshold: Int64) -> [StorageItem] {
        let videos = item.group == .videos
        return FileFacts.children(folder).compactMap { name in
            let path = folder + "/" + name, ext = (name as NSString).pathExtension.lowercased()
            guard (videos ? LargeFileScanner.videos : LargeFileScanner.photos).contains(ext), let info = FileFacts.info(path),
                  info.st_mode & S_IFMT == S_IFREG, info.st_flags & DiskWalker.datalessFlag == 0, !FileFacts.isHidden(path, home: home) else { return nil }
            let size = Int64(info.st_blocks) * 512
            guard size >= LargeFileScanner.smallestPhoto, size < threshold else { return nil }
            return LargeFileScanner.item(path, ext: ext, size: size, logical: info.st_size, hidden: false, isVideo: videos, isPhoto: !videos)
        }.sorted { ($0.bytes, $0.id) > ($1.bytes, $1.id) }
    }

    /// Moves one file out of the summary, or back into it, so nothing is counted twice.
    public static func take(_ file: StorageItem, outOf item: inout StorageItem, back: Bool = false) {
        let sign: Int64 = back ? -1 : 1
        item.bytes = max(0, item.bytes - sign * file.bytes)
        item.logicalBytes = item.bytes
        item.count = item.count.map { max(0, $0 - Int(sign)) }
        guard item.id.hasPrefix(idPrefix) else { return }
        item.name = name(item.count ?? 0, item.group)
        let folder = ((file.path ?? "") as NSString).deletingLastPathComponent
        if let index = item.parts.firstIndex(where: { $0.name == folder }) {
            item.parts[index].bytes = max(0, item.parts[index].bytes - sign * file.bytes)
        }
    }
}
