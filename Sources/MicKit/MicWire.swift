import Foundation
import RFBKit

/// What travels over the encrypted link after a microphone request: one answer from the Mac, then sound from the device.
///
/// A frame is `u32 number | u16 length | Opus packet`, big endian, 20 ms each. Numbers only grow; one that is missing was dropped by the
/// sender because the network was slow, and is heard as a short gap.
public enum MicWire {
    public static let samplesPerFrame = 960
    static let sampleRate = 48000.0
    static let maximumPacket = 1500
    static let header = 6

    /// The Mac's first byte.
    public enum Answer: UInt8, Sendable {
        case ready = 1
        /// The virtual microphone is not installed on the Mac.
        case notInstalled = 2
    }

    struct Frame: Equatable {
        var number: UInt32
        var packet: Data
    }

    enum Failure: Error, Equatable { case badFrame }

    static func encode(_ frame: Frame) -> Data? {
        guard !frame.packet.isEmpty, frame.packet.count <= maximumPacket else { return nil }
        var data = Data(capacity: header + frame.packet.count)
        for shift in stride(from: 24, through: 0, by: -8) { data.append(UInt8(truncatingIfNeeded: frame.number >> UInt32(shift))) }
        data.append(UInt8(frame.packet.count >> 8))
        data.append(UInt8(frame.packet.count & 0xFF))
        return data + frame.packet
    }

    /// The length is checked before anything is read or allocated for it.
    static func read(from stream: any ByteStream) async throws -> Frame {
        let head = [UInt8](try await stream.read(exactly: header))
        let number = head[0..<4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let length = Int(head[4]) << 8 | Int(head[5])
        guard (1...maximumPacket).contains(length) else { throw Failure.badFrame }
        return Frame(number: number, packet: try await stream.read(exactly: length))
    }
}
