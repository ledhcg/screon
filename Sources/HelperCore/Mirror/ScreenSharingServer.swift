#if os(macOS)
import Foundation

/// Whether the system's own Screen Sharing is running.
///
/// Its answer "signed in" is what opens the video, and any program may listen on port 5900 and give the same answer while Screen Sharing is off.
/// While it is on, launchd holds the port and no program of a person can take it. Its server starts with the first connection, runs as root and
/// lives on the sealed system volume, so nobody without administrator rights can run something that looks like it here.
public enum ScreenSharingServer {
    static let path = "/System/Library/CoreServices/RemoteManagement/screensharingd.bundle/Contents/MacOS/screensharingd"

    static func isGenuine(path: String, user: uid_t, parent: UInt32) -> Bool { path == Self.path && user == 0 && parent == 1 }

    /// False also when the processes cannot be read.
    public static func isRunning() -> Bool {
        var processes = [pid_t](repeating: 0, count: max(Int(proc_listallpids(nil, 0)), 0) + 256)
        let count = proc_listallpids(&processes, Int32(processes.count * MemoryLayout<pid_t>.stride))
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return processes.prefix(max(Int(count), 0)).contains { process in
            let length = Int(proc_pidpath(process, &buffer, UInt32(buffer.count)))
            guard length > 0, length <= buffer.count, let path = String(bytes: buffer[..<length], encoding: .utf8), path == Self.path else { return false }
            var info = proc_bsdshortinfo()
            let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
            guard proc_pidinfo(process, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { return false }
            return isGenuine(path: path, user: info.pbsi_uid, parent: info.pbsi_ppid)
        }
    }
}
#endif
