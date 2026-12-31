import Foundation
import LinkKit
import Testing

@Suite("Remote login watcher")
struct RemoteLoginWatcherTests {
    private func session(type: UInt8, keyLength: Int = 512, result: [UInt8], chunk: Int) -> Bool {
        var watcher = RemoteLoginWatcher()
        func server(_ bytes: [UInt8]) {
            for start in stride(from: 0, to: bytes.count, by: chunk) { watcher.fromServer(Data(bytes[start..<min(bytes.count, start + chunk)])) }
        }
        server([4, 30, 33, 36, 35])
        watcher.fromClient(Data("RFB 003.889\n".utf8))
        watcher.fromClient(Data([type]))
        server([0, 2, UInt8(keyLength >> 8), UInt8(keyLength & 0xFF)] + [UInt8](repeating: 0, count: keyLength * 2))
        #expect(!watcher.isSignedIn)
        watcher.fromClient(Data(count: 128 + keyLength))
        server(result + [0, 0, 0, 0, 1, 2, 3])
        return watcher.isSignedIn
    }

    @Test(arguments: [1, 7, 1028, 8192]) func anAcceptedLoginCounts(chunk: Int) { #expect(session(type: 30, result: [0, 0, 0, 0], chunk: chunk)) }
    @Test func aRefusedLoginDoesNot() { #expect(!session(type: 30, result: [0, 0, 0, 1], chunk: 64)) }
    @Test(arguments: [1, 2, 33, 36]) func anotherWayInDoesNot(type: Int) { #expect(!session(type: UInt8(type), result: [0, 0, 0, 0], chunk: 64)) }
    @Test func anAbsurdKeyDoesNot() { #expect(!session(type: 30, keyLength: 60000, result: [0, 0, 0, 0], chunk: 4096)) }
    @Test func nothingYetDoesNot() { #expect(!RemoteLoginWatcher().isSignedIn) }
}
