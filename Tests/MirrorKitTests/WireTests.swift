import Foundation
@testable import MirrorKit
import RFBKit
import Testing

/// Bytes that were written, to be read back.
actor Tape: ByteStream {
    private var bytes: Data
    init(_ bytes: Data = Data()) { self.bytes = bytes }
    func read(exactly count: Int) async throws -> Data {
        guard bytes.count >= count else { throw RFBError.connectionClosed }
        defer { bytes = Data(bytes.dropFirst(count)) }
        return Data(bytes.prefix(count))
    }
    func readSome(maxCount: Int) async throws -> Data { try await read(exactly: min(maxCount, max(bytes.count, 1))) }
    func write(_ data: Data) async throws { bytes.append(data) }
    func close() async {}
}

@Suite("Mirror wire")
struct WireTests {
    private let cursor = CursorImage(width: 2, height: 1, hotspotX: 1, hotspotY: 0, premultipliedBGRA: [1, 2, 3, 255, 0, 0, 0, 0])

    @Test func messagesComeBackAsTheyWere() async throws {
        let messages: [MirrorMessage] = [
            .refused(.permission), .cursor(cursor),
            .config(MirrorConfig(isHEVC: true, displayWidth: 2560, displayHeight: 1440, parameterSets: [Data([1, 2]), Data([3])])),
            .frame(MirrorFrame(sequence: .max, ptsMicros: 0x0102_0304_0506_0708, isKey: true, data: Data([9, 8, 7]))),
        ]
        let tape = Tape()
        for message in messages { try await tape.write(message.wireBytes) }
        for message in messages { #expect(try await MirrorMessage.read(from: tape) == message) }
        try await MirrorRequest(maxLongSide: 2880).write(to: tape)
        #expect(try await MirrorRequest.read(from: tape) == MirrorRequest(maxLongSide: 2880))
        for command in [MirrorCommand.acknowledge(sequence: 0xDEAD_BEEF), .needsKeyFrame] {
            try await tape.write(command.wireBytes)
            #expect(try await MirrorCommand.read(from: tape) == command)
        }
    }

    /// Lengths are refused before the body is asked for: the tape holds no body, and the error is not "closed".
    @Test(arguments: [[3, 0xFF, 0xFF, 0xFF, 0xFF], [4, 0, 5, 0, 0], [1, 0, 0, 0, 2], [2, 0, 1, 0, 0], [9, 0, 0, 0, 1], [3, 0, 0, 0, 0]] as [[UInt8]])
    func absurdLengthsAreRefused(_ head: [UInt8]) async {
        await #expect(throws: MirrorError.malformed) { try await MirrorMessage.read(from: Tape(Data(head))) }
    }

    @Test func badBodiesAreRefused() {
        let bad: [(UInt8, [UInt8])] = [
            (1, [0]), (1, [77]), (2, [2, 0, 1, 0, 1, 1, 0, 1, 5]), (2, [1, 0, 0, 0, 1, 1, 0, 1, 5]), (2, [1, 0, 1, 0, 1, 0]),
            (2, [1, 0, 1, 0, 1, 2, 0, 1, 5]), (2, [1, 0, 1, 0, 1, 1, 0, 1, 5, 6]), (3, Array(repeating: 0, count: 13)),
            (4, [0, 0, 0, 0, 0, 2, 0, 2, 1]), (4, [0, 5, 0, 0, 0, 1, 0, 1, 1, 2, 3, 4]), (4, [0, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF]),
        ]
        for (type, body) in bad { #expect(throws: MirrorError.malformed) { try MirrorMessage.parse(type: type, body: Data(body)) } }
    }

    @Test func noiseNeverCrashes() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<20_000 {
            let body = Data((0..<Int.random(in: 0...60, using: &random)).map { _ in UInt8.random(in: 0...255, using: &random) })
            _ = try? MirrorMessage.parse(type: UInt8.random(in: 0...5, using: &random), body: body)
        }
    }

    @Test func aRequestCannotAskForTooMuch() async throws {
        let request = try await MirrorRequest.read(from: Tape(Data([1, 0xFF, 0xFF, 255])))
        #expect(request.maxLongSide == 4096 && request.framesPerSecond == 60)
        await #expect(throws: MirrorError.malformed) { try await MirrorRequest.read(from: Tape(Data([2, 0, 0, 60]))) }
    }
}
