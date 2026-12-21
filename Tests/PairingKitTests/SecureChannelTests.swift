import CryptoKit
import Foundation
import Testing
@testable import PairingKit

@Suite("Secure channel")
struct SecureChannelTests {
    /// Two ends of one channel: what `first` seals, `second` opens, and the reverse.
    func pair() -> (SecureChannel, SecureChannel) {
        let forward = SymmetricKey(size: .bits256), backward = SymmetricKey(size: .bits256)
        return (SecureChannel(sealingKey: forward, openingKey: backward), SecureChannel(sealingKey: backward, openingKey: forward))
    }

    @Test func roundTripInBothDirections() throws {
        var (first, second) = pair()
        for index in 0..<50 {
            let message = Data("message \(index)".utf8)
            #expect(try second.opener.feed(first.sealer.seal(message)) == [message])
            #expect(try first.opener.feed(second.sealer.seal(message)) == [message])
        }
    }

    @Test func emptyAndMaximumPayloads() throws {
        var (first, second) = pair()
        let empty = try first.sealer.seal(Data())
        #expect(empty.count == 2 + 16)
        #expect(try second.opener.feed(empty) == [Data()])
        let large = Data((0..<SecureChannel.maxPlaintext).map { UInt8(truncatingIfNeeded: $0) })
        let record = try first.sealer.seal(large)
        #expect(record.count == 2 + SecureChannel.maxPlaintext + 16)
        #expect(try second.opener.feed(record) == [large])
    }

    @Test func oversizedPlaintextIsRefused() {
        var (first, _) = pair()
        #expect(throws: PairingError.recordTooLarge) { try first.sealer.seal(Data(count: SecureChannel.maxPlaintext + 1)) }
    }

    @Test func recordsSurviveAnySplit() throws {
        var (first, second) = pair()
        let messages = [Data("one".utf8), Data(), Data(repeating: 9, count: 700), Data("four".utf8)]
        let stream = try messages.reduce(Data()) { $0 + (try first.sealer.seal($1)) }
        var received: [Data] = []
        for byte in stream { received += try second.opener.feed(Data([byte])) }
        #expect(received == messages)
        #expect(second.opener.bufferedByteCount == 0)
    }

    @Test func severalRecordsInOneFeedAndAPartialTail() throws {
        var (first, second) = pair()
        let one = try first.sealer.seal(Data("one".utf8)), two = try first.sealer.seal(Data("two".utf8))
        let three = try first.sealer.seal(Data("three".utf8))
        #expect(try second.opener.feed(one + two + three.prefix(7)) == [Data("one".utf8), Data("two".utf8)])
        #expect(second.opener.bufferedByteCount == 7)
        #expect(try second.opener.feed(three.dropFirst(7)) == [Data("three".utf8)])
    }

    /// A length rewritten to a larger value makes the opener wait for the rest; it fails as soon as those bytes arrive.
    @Test func grownLengthFailsOnceTheBytesArrive() throws {
        var (first, second) = pair()
        let record = try first.sealer.seal(Data("important".utf8))
        #expect(try second.opener.feed(record.flipping(0)) == []) // length + 256
        let more = try first.sealer.seal(Data(count: 400))
        #expect(throws: PairingError.authenticationFailed) { try second.opener.feed(more) }
        #expect(throws: PairingError.finished) { try second.opener.feed(record) }
    }

    @Test(arguments: [1, 2, 5, 20, 26]) func anyFlippedBitKillsTheChannel(index: Int) throws {
        var (first, second) = pair()
        let record = try first.sealer.seal(Data("important".utf8))
        #expect(throws: PairingError.self) { try second.opener.feed(record.flipping(index)) }
        #expect(throws: PairingError.finished) { try second.opener.feed(record) }
    }

    @Test func tamperedLengthIsNotAuthenticated() throws {
        var (first, second) = pair()
        // Two records glued into one by rewriting the first length: the header is authenticated, so this fails.
        let one = try first.sealer.seal(Data(count: 4)), two = try first.sealer.seal(Data(count: 4))
        var glued = one + two
        let total = glued.count - 2
        glued[0] = UInt8(total >> 8)
        glued[1] = UInt8(total & 0xFF)
        #expect(throws: PairingError.authenticationFailed) { try second.opener.feed(glued) }
    }

    @Test func replayedRecordIsRejected() throws {
        var (first, second) = pair()
        let record = try first.sealer.seal(Data("pay once".utf8))
        _ = try second.opener.feed(record)
        #expect(throws: PairingError.authenticationFailed) { try second.opener.feed(record) }
    }

    @Test func reorderedAndDroppedRecordsAreRejected() throws {
        var (first, second) = pair()
        let one = try first.sealer.seal(Data("one".utf8)), two = try first.sealer.seal(Data("two".utf8))
        #expect(throws: PairingError.authenticationFailed) { try second.opener.feed(two + one) }

        var (third, fourth) = pair()
        _ = try third.sealer.seal(Data("dropped".utf8))
        let later = try third.sealer.seal(Data("later".utf8))
        #expect(throws: PairingError.authenticationFailed) { try fourth.opener.feed(later) }
    }

    @Test func recordSealedForTheOtherDirectionIsRejected() throws {
        var (first, _) = pair()
        let record = try first.sealer.seal(Data("to the peer".utf8))
        #expect(throws: PairingError.authenticationFailed) { try first.opener.feed(record) }
    }

    @Test func hostileLengthFieldsAreBoundedBeforeBuffering() throws {
        var (_, second) = pair()
        #expect(throws: PairingError.recordTooLarge) { try second.opener.feed(Data([0xFF, 0xFF])) }
        #expect(second.opener.bufferedByteCount == 0)
        var (_, fourth) = pair()
        let tooLong = SecureChannel.maxPlaintext + 16 + 1
        #expect(throws: PairingError.recordTooLarge) { try fourth.opener.feed(Data([UInt8(tooLong >> 8), UInt8(tooLong & 0xFF)])) }
        var (_, sixth) = pair()
        #expect(throws: PairingError.malformed("record shorter than its tag")) { try sixth.opener.feed(Data([0x00, 0x0F])) }
    }

    @Test func partialRecordIsHeldBelowOneMaximumRecord() throws {
        var (first, second) = pair()
        let record = try first.sealer.seal(Data(count: SecureChannel.maxPlaintext))
        #expect(try second.opener.feed(record.dropLast()) == [])
        #expect(second.opener.bufferedByteCount < 2 + SecureChannel.maxPlaintext + 16)
        #expect(try second.opener.feed(record.suffix(1)).count == 1)
    }

    @Test func counterExhaustionStopsBothHalves() throws {
        let key = SymmetricKey(size: .bits256)
        var sealer = SecureChannel.Sealer(key: key, counter: .max - 1)
        let last = try sealer.seal(Data("last".utf8))
        #expect(throws: PairingError.counterExhausted) { try sealer.seal(Data("one too many".utf8)) }

        var opener = SecureChannel.Opener(key: key, counter: .max - 1)
        #expect(try opener.feed(last) == [Data("last".utf8)])
        #expect(throws: PairingError.counterExhausted) { try opener.feed(last) }
    }

    @Test func sameplaintextNeverRepeatsOnTheWire() throws {
        var (first, _) = pair()
        let records = try (0..<20).map { _ in try first.sealer.seal(Data("same".utf8)) }
        #expect(Set(records).count == records.count)
    }
}
