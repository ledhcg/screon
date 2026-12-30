#if os(macOS)
import Foundation
import Security

/// Installs and removes the audio driver behind the virtual microphone.
///
/// The driver goes into a folder that belongs to the system, so macOS asks for an administrator: in its own window, this app never sees the
/// password. Core Audio is restarted afterwards, which interrupts all sound for a moment.
public enum MicDriver {
    public enum State: Equatable, Sendable { case missing, outdated, installed }
    public enum Failure: Error, Equatable, Sendable {
        /// This copy of the app is not signed by a team, so nothing could prove that the driver belongs to it.
        case unsigned
        case cancelled
        case failed
    }

    static let identifier = "com.ledinhcuong.screon.microphone.driver"
    static let name = "ScreonMicrophone.driver"
    static let destination = "/Library/Audio/Plug-Ins/HAL/ScreonMicrophone.driver"

    static var bundled: URL? { Bundle.main.url(forResource: "ScreonMicrophone", withExtension: "driver") }

    public static var state: State {
        state(installed: version(at: URL(filePath: destination)), bundled: bundled.flatMap(version))
    }

    static func state(installed: String?, bundled: String?) -> State {
        guard let installed else { return .missing }
        return bundled == nil || installed == bundled ? .installed : .outdated
    }

    /// This copy of the app can install its driver.
    public static var canInstall: Bool { bundled != nil && ownTeam() != nil }

    public static func install() async throws {
        guard let source = bundled, let team = ownTeam(), let script = installScript(from: source.path, team: team) else { throw Failure.unsigned }
        try await runAsAdministrator(script)
    }

    public static func remove() async throws { try await runAsAdministrator(removeScript) }

    static let removeScript = "/bin/rm -rf '\(destination)' && /usr/bin/killall coreaudiod"

    /// The copy is made in a folder only root can write to, and the signature is checked **on that copy**, so no program of the user can swap
    /// the driver between the check and the move.
    static func installScript(from source: String, team: String) -> String? {
        guard isTeam(team), !source.contains("\0") else { return nil }
        let requirement = #"anchor apple generic and identifier "\#(identifier)" and certificate leaf[subject.OU] = "\#(team)""#
        return """
        set -e; umask 022
        T=$(/usr/bin/mktemp -d /private/var/root/screon.XXXXXX)
        trap '/bin/rm -rf "$T"' EXIT
        /usr/bin/ditto \(quoted(source)) "$T/\(name)"
        /usr/sbin/chown -R root:wheel "$T/\(name)"
        /bin/chmod -RN "$T/\(name)"
        /bin/chmod -R go-w "$T/\(name)"
        /usr/bin/codesign --verify --strict -R=\(quoted(requirement)) "$T/\(name)"
        /usr/bin/xattr -dr com.apple.quarantine "$T/\(name)" || true
        /bin/mkdir -p /Library/Audio/Plug-Ins/HAL
        /bin/rm -rf '\(destination)'
        /bin/mv "$T/\(name)" '\(destination)'
        /usr/bin/killall coreaudiod
        """
    }

    static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    static func isTeam(_ text: String) -> Bool {
        text.utf8.count == 10 && text.utf8.allSatisfy { (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains($0) || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
    }

    private static func version(at url: URL) -> String? {
        NSDictionary(contentsOf: url.appending(path: "Contents/Info.plist"))?["CFBundleVersion"] as? String
    }

    /// The team that signed the running app, read from its signature: it is not written down anywhere in the source.
    private static func ownTeam() -> String? {
        var code: SecCode?, still: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &still) == errSecSuccess, let still,
              SecCodeCopySigningInformation(still, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let team = (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String, isTeam(team) else { return nil }
        return team
    }

    private static func runAsAdministrator(_ script: String) async throws {
        let process = Process(), errors = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/osascript")
        // The script travels as an argument, never as part of the AppleScript source.
        process.arguments = ["-e", "on run argv", "-e", "do shell script (item 1 of argv) with administrator privileges", "-e", "end run", script]
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            process.terminationHandler = { process in
                let text = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                if process.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: text.contains("(-128)") ? Failure.cancelled : Failure.failed)
                }
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: Failure.failed)
            }
        }
    }
}
#endif
