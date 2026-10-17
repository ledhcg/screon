import Foundation

/// What one frame of a visual code says: which part of the message it is, and the bytes of that part.
public struct VisualCodeFrame: Sendable, Equatable {
    /// Tells the frames of one message from those of another (a new code is a new tag).
    public let sessionTag: UInt8
    public let index: Int
    public let count: Int
    public let payload: Data
}

public enum VisualCodeError: Error, Equatable, Sendable {
    case emptyPayload
    /// More bytes than `VisualCodeEncoder.maxPayload`.
    case payloadTooLarge
}

/// CRC-16/CCITT-FALSE: polynomial 0x1021, start 0xFFFF.
enum CRC16 {
    static func checksum(_ bytes: ArraySlice<UInt8>) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for byte in bytes {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 { crc = crc & 0x8000 != 0 ? (crc << 1) ^ 0x1021 : crc << 1 }
        }
        return crc
    }
}

/// A fixed pseudo-random mask over the frame bytes, so that a payload of zeros or repeated bytes does not paint large flat areas
/// (flat areas are harder for a camera to read, and look dead). It carries no secrecy.
enum FrameMask {
    static func apply(_ bytes: inout [UInt8]) {
        var state: UInt32 = 0x5C0A_11E5
        for index in bytes.indices {
            state ^= state << 13
            state ^= state >> 17
            state ^= state << 5
            bytes[index] ^= UInt8(truncatingIfNeeded: state >> 11)
        }
    }
}

/// Turns a message into the frames of a visual code and back into cells.
///
/// The frames are shown one after the other, over and over. A frame carries a checksum, so a frame that was read badly is thrown away
/// and simply read again on the next round: repetition in time takes the place of an error-correcting code.
public enum VisualCodeEncoder {
    /// Frames of one message are numbered with 4 bits.
    public static let maxFrames = 16
    public static let maxPayload = maxFrames * VisualCodeLayout.payloadCapacity

    public static func frameCount(forPayloadOfLength length: Int) -> Int {
        max(1, (length + VisualCodeLayout.payloadCapacity - 1) / VisualCodeLayout.payloadCapacity)
    }

    public static func frames(for payload: Data, sessionTag: UInt8) throws -> [VisualCodeMatrix] {
        guard !payload.isEmpty else { throw VisualCodeError.emptyPayload }
        guard payload.count <= maxPayload else { throw VisualCodeError.payloadTooLarge }
        let count = frameCount(forPayloadOfLength: payload.count)
        let capacity = VisualCodeLayout.payloadCapacity
        return (0..<count).map { index in
            let start = payload.startIndex + index * capacity
            let part = payload[start..<min(start + capacity, payload.endIndex)]
            return matrix(for: bytes(index: index, count: count, tag: sessionTag, part: part))
        }
    }

    /// The 90 bytes of a frame: version and count, index, tag, length, payload (zero padded), checksum.
    static func bytes(index: Int, count: Int, tag: UInt8, part: Data) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: VisualCodeLayout.frameBytes)
        bytes[0] = 0x10 | UInt8(count - 1)  // version 1
        bytes[1] = UInt8(index) << 4
        bytes[2] = tag
        bytes[3] = UInt8(part.count)
        for (offset, byte) in part.enumerated() { bytes[VisualCodeLayout.headerBytes + offset] = byte }
        let crcAt = VisualCodeLayout.frameBytes - 2
        let crc = CRC16.checksum(bytes[0..<crcAt])
        bytes[crcAt] = UInt8(crc >> 8)
        bytes[crcAt + 1] = UInt8(crc & 0xFF)
        FrameMask.apply(&bytes)
        return bytes
    }

    /// Lays frame bytes (already masked) into the grid with the finder and alignment patterns.
    static func matrix(for bytes: [UInt8]) -> VisualCodeMatrix {
        var matrix = VisualCodeMatrix()
        for (row, column) in VisualCodeLayout.finderOrigins {
            for r in 0..<VisualCodeLayout.finderSize {
                for c in 0..<VisualCodeLayout.finderSize { matrix[row + r, column + c] = VisualCodeLayout.finderValue(row: r, column: c) }
            }
        }
        let origin = VisualCodeLayout.alignmentOrigin
        for r in 0..<VisualCodeLayout.alignmentSize {
            for c in 0..<VisualCodeLayout.alignmentSize { matrix[origin + r, origin + c] = VisualCodeLayout.alignmentValue(row: r, column: c) }
        }
        for (position, cell) in VisualCodeLayout.dataCells.enumerated() {
            let byte = bytes[position / 8]
            matrix[cell.row, cell.column] = (byte >> UInt8(7 - position % 8)) & 1
        }
        return matrix
    }

    /// Reads a frame from the data cells of a grid (the decoder's last step). `nil` when the version, the numbers or the checksum are wrong.
    public static func parse(_ matrix: VisualCodeMatrix) -> VisualCodeFrame? {
        guard matrix.size == VisualCodeLayout.size else { return nil }
        var bytes = [UInt8](repeating: 0, count: VisualCodeLayout.frameBytes)
        for (position, cell) in VisualCodeLayout.dataCells.enumerated() where matrix[cell.row, cell.column] != 0 {
            bytes[position / 8] |= 1 << UInt8(7 - position % 8)
        }
        return parse(maskedBytes: bytes)
    }

    static func parse(maskedBytes: [UInt8]) -> VisualCodeFrame? {
        guard maskedBytes.count == VisualCodeLayout.frameBytes else { return nil }
        var bytes = maskedBytes
        FrameMask.apply(&bytes)
        let crcAt = VisualCodeLayout.frameBytes - 2
        guard CRC16.checksum(bytes[0..<crcAt]) == UInt16(bytes[crcAt]) << 8 | UInt16(bytes[crcAt + 1]) else { return nil }
        let version = bytes[0] >> 4
        let count = Int(bytes[0] & 0x0F) + 1
        let index = Int(bytes[1] >> 4)
        let length = Int(bytes[3])
        guard version == 1, bytes[1] & 0x0F == 0, index < count, length <= VisualCodeLayout.payloadCapacity else { return nil }
        // A frame that is not the last one is full: anything else is not made by this encoder.
        guard index == count - 1 || length == VisualCodeLayout.payloadCapacity, length > 0 else { return nil }
        let start = VisualCodeLayout.headerBytes
        return VisualCodeFrame(sessionTag: bytes[2], index: index, count: count, payload: Data(bytes[start..<(start + length)]))
    }
}
