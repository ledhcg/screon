#if os(macOS)
import Foundation

/// Whether Screen Sharing on this Mac is the system's own.
///
/// Its answer "signed in" is what opens the video, and any program may listen on port 5900 and give the same answer while Screen Sharing is off.
/// Two things are asked for. The system's server runs: as root, under launchd, from the sealed system volume. And no program of this person has
/// a socket on the port: whoever imitates the server holds the other end of the relayed connection for as long as that lasts. The kernel does
/// not tell an ordinary program who owns a system socket, so this looks at the other side: everything the person runs can be read.
public enum ScreenSharingServer {
    static let path = "/System/Library/CoreServices/RemoteManagement/screensharingd.bundle/Contents/MacOS/screensharingd"

    static func isGenuine(path: String, user: uid_t, parent: UInt32) -> Bool { path == Self.path && user == 0 && parent == 1 }

    /// False also when the processes cannot be read.
    public static func isTrustworthy(port: UInt16) -> Bool {
        let processes = allProcesses()
        return processes.contains(where: isGenuine) && !isHeldByThisPerson(port: port, among: processes)
    }

    static func allProcesses() -> [pid_t] {
        var processes = [pid_t](repeating: 0, count: max(Int(proc_listallpids(nil, 0)), 0) + 256)
        let count = proc_listallpids(&processes, Int32(processes.count * MemoryLayout<pid_t>.stride))
        return Array(processes.prefix(max(Int(count), 0)))
    }

    private static func info(_ process: pid_t) -> proc_bsdshortinfo? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        return proc_pidinfo(process, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size ? info : nil
    }

    private static func isGenuine(_ process: pid_t) -> Bool {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = Int(proc_pidpath(process, &buffer, UInt32(buffer.count)))
        guard length > 0, length <= buffer.count, let path = String(bytes: buffer[..<length], encoding: .utf8), path == Self.path,
              let info = info(process) else { return false }
        return isGenuine(path: path, user: info.pbsi_uid, parent: info.pbsi_ppid)
    }

    /// A TCP socket whose own end is `port`, listening or connected, in any program of this person. Also true when one of them cannot be read.
    ///
    /// Not seen: a socket handed to a program that runs as root on behalf of the person. Refusing whenever one runs would end the video with
    /// every open Terminal window (`login`).
    static func isHeldByThisPerson(port: UInt16, among processes: [pid_t]) -> Bool {
        processes.contains { process in
            guard let owner = info(process), owner.pbsi_uid == getuid() else { return false }
            let entry = MemoryLayout<proc_fdinfo>.stride
            let needed = proc_pidinfo(process, PROC_PIDLISTFDS, 0, nil, 0)
            var files = [proc_fdinfo](repeating: proc_fdinfo(), count: max(Int(needed), 0) / entry + 64)
            let size = proc_pidinfo(process, PROC_PIDLISTFDS, 0, &files, Int32(files.count * entry))
            guard needed > 0, size > 0 else { return info(process).map { $0.pbsi_status != UInt32(SZOMB) } ?? false } // gone meanwhile: no
            guard Int(size) / entry < files.count else { return true } // more than fitted: some were not seen
            return files.prefix(Int(size) / entry).contains { file in
                guard file.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) else { return false }
                var socket = socket_fdinfo()
                let size = Int32(MemoryLayout<socket_fdinfo>.size)
                errno = 0
                guard proc_pidfdinfo(process, file.proc_fd, PROC_PIDFDSOCKETINFO, &socket, size) == size else {
                    return errno != EBADF && errno != ESRCH // closed meanwhile is fine, unreadable is not
                }
                guard socket.psi.soi_kind == SOCKINFO_TCP else { return false }
                return UInt16(truncatingIfNeeded: socket.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport).byteSwapped == port
            }
        }
    }
}
#endif
