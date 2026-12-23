import Darwin
import Foundation

/// Files and working folders that this person's running programs hold open right now.
struct OpenFiles {
    private var entries: [(path: String, pid: pid_t)] = []

    static func current() -> OpenFiles {
        var result = OpenFiles()
        var pids = [pid_t](repeating: 0, count: 16_384)
        let bytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        for pid in pids.prefix(Int(max(0, bytes)) / MemoryLayout<pid_t>.stride) where pid > 0 && pid != getpid() {
            var folders = proc_vnodepathinfo()
            if proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &folders, Int32(MemoryLayout<proc_vnodepathinfo>.size)) > 0 {
                result.add(string(&folders.pvi_cdir.vip_path), pid)
            }
            let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            guard needed > 0 else { continue }
            var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / MemoryLayout<proc_fdinfo>.stride)
            let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, needed)
            for descriptor in descriptors.prefix(Int(max(0, filled)) / MemoryLayout<proc_fdinfo>.stride)
            where descriptor.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
                var info = vnode_fdinfowithpath()
                let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
                if proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) > 0 {
                    result.add(string(&info.pvip.vip_path), pid)
                }
            }
        }
        return result
    }

    /// The name of a program using this path or something inside it.
    func user(of path: String) -> String? {
        let folder = path.lowercased()
        guard let match = entries.first(where: { Protection.isInside($0.path, folder) }) else { return nil }
        var name = [CChar](repeating: 0, count: 256)
        proc_name(match.pid, &name, UInt32(name.count))
        let text = Self.string(&name)
        return text.isEmpty ? "another program" : text
    }

    private mutating func add(_ path: String, _ pid: pid_t) {
        // Disks usually ignore letter case, so compare without it.
        if !path.isEmpty { entries.append((path.lowercased(), pid)) }
    }

    private static func string<Buffer>(_ buffer: inout Buffer) -> String {
        withUnsafeBytes(of: &buffer) { raw in String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self) }
    }

    private static func string(_ buffer: inout [CChar]) -> String {
        String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }
}
