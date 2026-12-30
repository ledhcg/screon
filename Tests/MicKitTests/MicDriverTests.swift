#if os(macOS)
import Foundation
import Testing
@testable import MicKit

@Suite("Microphone driver installer")
struct MicDriverTests {
    private let team = "ABCDE12345"

    @Test func checksTheCopyThatIsInstalled() throws {
        let script = try #require(MicDriver.installScript(from: "/Applications/Screon.app/x.driver", team: team))
        let copy = try #require(script.range(of: "ditto")), check = try #require(script.range(of: "codesign --verify"))
        let move = try #require(script.range(of: "/bin/mv"))
        #expect(copy.lowerBound < check.lowerBound && check.lowerBound < move.lowerBound)
        #expect(script.contains(#"subject.OU] = "ABCDE12345""#) && script.hasPrefix("set -e"))
    }

    @Test(arguments: ["", "abcde12345", "ABCDE1234", "ABCDE12345\"", "ABCDE1234'"])
    func refusesATeamThatIsNotOne(_ text: String) {
        #expect(MicDriver.installScript(from: "/x", team: text) == nil)
    }

    /// The path of the app is chosen by the user: a shell must see it as one word, whatever is in it.
    @Test func pathsCannotBecomeCommands() throws {
        for path in ["/A b/$(id)/`id`", "/it's; echo hacked #", "/a\nb\"c"] {
            let process = Process(), output = Pipe()
            process.executableURL = URL(filePath: "/bin/sh")
            process.arguments = ["-c", "printf %s " + MicDriver.quoted(path)]
            process.standardOutput = output
            try process.run()
            process.waitUntilExit()
            #expect(String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) == path)
        }
    }

    /// Syntax only: `sh -n` runs nothing.
    @Test func theScriptsAreValidShell() throws {
        for script in [try #require(MicDriver.installScript(from: "/it's", team: team)), MicDriver.removeScript] {
            let process = Process()
            process.executableURL = URL(filePath: "/bin/sh")
            process.arguments = ["-n", "-c", script]
            try process.run()
            process.waitUntilExit()
            #expect(process.terminationStatus == 0)
        }
    }

    @Test func knowsWhenAnUpdateIsDue() {
        #expect(MicDriver.state(installed: nil, bundled: "2") == .missing)
        #expect(MicDriver.state(installed: "1", bundled: "2") == .outdated)
        #expect(MicDriver.state(installed: "2", bundled: "2") == .installed)
        #expect(MicDriver.state(installed: "2", bundled: nil) == .installed)
    }
}
#endif
