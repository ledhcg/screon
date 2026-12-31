import Foundation
import RFBKit

/// The Mac's screen as hardware-encoded video, beside a Screen Sharing session. Runs on an encrypted link of its own (`LinkRequest.screenVideo`).
///
/// First the viewer sends one `MirrorRequest`. Then the Mac sends messages, `type u8 | length u32 | body`, and the viewer answers with
/// commands of nine bytes. Both sides treat the other as hostile: every length has a cap that is checked before anything is read.
public struct MirrorRequest: Equatable, Sendable {
    public static let version: UInt8 = 1
    static let byteCount = 4

    /// The longer side of the picture never exceeds this many pixels.
    public var maxLongSide: Int
    public var framesPerSecond: Int

    public init(maxLongSide: Int, framesPerSecond: Int = 60) {
        self.maxLongSide = min(max(maxLongSide, 640), 4096)
        self.framesPerSecond = min(max(framesPerSecond, 1), 60)
    }

    public func write(to stream: any ByteStream) async throws {
        try await stream.write(Data([Self.version]) + UInt16(maxLongSide).bigEndianBytes + [UInt8(framesPerSecond)])
    }

    public static func read(from stream: any ByteStream) async throws -> MirrorRequest {
        let bytes = [UInt8](try await stream.read(exactly: byteCount))
        guard bytes[0] == version else { throw MirrorError.malformed }
        return MirrorRequest(maxLongSide: Int(bytes[1]) << 8 | Int(bytes[2]), framesPerSecond: Int(bytes[3]))
    }
}

public enum MirrorError: Error, Equatable, Sendable {
    case malformed
    /// The Mac cannot send video now. The session goes on with the pictures of Screen Sharing.
    case refused(MirrorRefusal)
}

public enum MirrorRefusal: UInt8, Sendable {
    /// Screen Recording is not allowed on the Mac.
    case permission = 1
    /// Several displays: Screen Sharing shows them side by side, which one video of one display cannot match.
    case displays = 2
    /// This device is not signed in to Screen Sharing on the Mac, or it could be signed in to another account than the one on the screen.
    case notSignedIn = 3
    /// The screen is locked, or its size has just changed. Worth another try later.
    case notNow = 4

    public var isTemporary: Bool { self == .notNow }
}

public struct MirrorConfig: Equatable, Sendable {
    public var isHEVC: Bool
    /// Size of the display in pixels, which is also the size of the Screen Sharing picture.
    public var displayWidth: Int
    public var displayHeight: Int
    public var parameterSets: [Data]

    public init(isHEVC: Bool, displayWidth: Int, displayHeight: Int, parameterSets: [Data]) {
        self.isHEVC = isHEVC
        self.displayWidth = displayWidth
        self.displayHeight = displayHeight
        self.parameterSets = parameterSets
    }
}

public struct MirrorFrame: Equatable, Sendable {
    public var sequence: UInt32
    public var ptsMicros: UInt64
    public var isKey: Bool
    public var data: Data

    public init(sequence: UInt32, ptsMicros: UInt64, isKey: Bool, data: Data) {
        self.sequence = sequence
        self.ptsMicros = ptsMicros
        self.isKey = isKey
        self.data = data
    }
}

/// Mac to viewer.
public enum MirrorMessage: Equatable, Sendable {
    case refused(MirrorRefusal)
    case config(MirrorConfig)
    case frame(MirrorFrame)
    case cursor(CursorImage)

    static let maxFrameBytes = 8 << 20
    static let maxParameterSets = 8
    static let maxParameterSetBytes = 4096
    /// A cursor is small, also enlarged for people who see badly.
    public static let maxCursorSide = 256
    private static let frameHeader = 13

    private var type: UInt8 {
        switch self {
        case .refused: 1
        case .config: 2
        case .frame: 3
        case .cursor: 4
        }
    }

    static func maxLength(type: UInt8) -> Int? {
        switch type {
        case 1: 1
        case 2: 6 + maxParameterSets * (2 + maxParameterSetBytes)
        case 3: frameHeader + maxFrameBytes
        case 4: 8 + maxCursorSide * maxCursorSide * 4
        default: nil
        }
    }

    public var wireBytes: Data {
        var body = Data()
        switch self {
        case .refused(let reason): body.append(reason.rawValue)
        case .config(let config):
            body.append(config.isHEVC ? 1 : 0)
            body.append(UInt16(clamping: config.displayWidth).bigEndianBytes)
            body.append(UInt16(clamping: config.displayHeight).bigEndianBytes)
            body.append(UInt8(clamping: config.parameterSets.count))
            for set in config.parameterSets {
                body.append(UInt16(clamping: set.count).bigEndianBytes)
                body.append(set)
            }
        case .frame(let frame):
            body.reserveCapacity(Self.frameHeader + frame.data.count)
            body.append(frame.sequence.bigEndianBytes)
            body.append(frame.ptsMicros.bigEndianBytes)
            body.append(frame.isKey ? 1 : 0)
            body.append(frame.data)
        case .cursor(let cursor):
            for value in [cursor.hotspotX, cursor.hotspotY, cursor.width, cursor.height] { body.append(UInt16(clamping: value).bigEndianBytes) }
            body.append(contentsOf: cursor.bgra)
        }
        return Data([type]) + UInt32(body.count).bigEndianBytes + body
    }

    public static func read(from stream: any ByteStream) async throws -> MirrorMessage {
        let head = [UInt8](try await stream.read(exactly: 5))
        let length = head[1...].reduce(0) { $0 << 8 | Int($1) }
        guard let cap = maxLength(type: head[0]), length > 0, length <= cap else { throw MirrorError.malformed }
        return try parse(type: head[0], body: try await stream.read(exactly: length))
    }

    static func parse(type: UInt8, body: Data) throws -> MirrorMessage {
        var reader = Reader(data: body)
        switch type {
        case 1:
            guard let reason = MirrorRefusal(rawValue: UInt8(try reader.number(1))) else { throw MirrorError.malformed }
            return .refused(reason)
        case 2:
            let codec = try reader.number(1), width = try reader.number(2), height = try reader.number(2), count = try reader.number(1)
            guard codec <= 1, width > 0, height > 0, (1...maxParameterSets).contains(count) else { throw MirrorError.malformed }
            var sets: [Data] = []
            for _ in 0..<count {
                let size = try reader.number(2)
                guard (1...maxParameterSetBytes).contains(size) else { throw MirrorError.malformed }
                sets.append(try reader.bytes(size))
            }
            guard reader.isAtEnd else { throw MirrorError.malformed }
            return .config(MirrorConfig(isHEVC: codec == 1, displayWidth: width, displayHeight: height, parameterSets: sets))
        case 3:
            let sequence = UInt32(try reader.number(4)), high = UInt64(try reader.number(4)), low = UInt64(try reader.number(4))
            let flags = try reader.number(1)
            guard !reader.isAtEnd else { throw MirrorError.malformed }
            return .frame(MirrorFrame(sequence: sequence, ptsMicros: high << 32 | low, isKey: flags & 1 == 1, data: reader.rest()))
        case 4:
            let x = try reader.number(2), y = try reader.number(2), width = try reader.number(2), height = try reader.number(2)
            guard width <= maxCursorSide, height <= maxCursorSide, x <= width, y <= height, reader.remaining == width * height * 4 else {
                throw MirrorError.malformed
            }
            return .cursor(CursorImage(width: width, height: height, hotspotX: x, hotspotY: y, premultipliedBGRA: [UInt8](reader.rest())))
        default: throw MirrorError.malformed
        }
    }

    private struct Reader {
        let data: Data
        private var offset = 0

        init(data: Data) { self.data = data }

        var remaining: Int { data.count - offset }
        var isAtEnd: Bool { remaining == 0 }

        mutating func bytes(_ count: Int) throws -> Data {
            guard count >= 0, count <= remaining else { throw MirrorError.malformed }
            defer { offset += count }
            return data.subdata(in: (data.startIndex + offset)..<(data.startIndex + offset + count))
        }

        /// At most four bytes, so it always fits.
        mutating func number(_ count: Int) throws -> Int { try bytes(count).reduce(0) { $0 << 8 | Int($1) } }
        mutating func rest() -> Data { (try? bytes(remaining)) ?? Data() }
    }
}

/// Viewer to Mac: `type u8 | value u32 | value u32`.
public enum MirrorCommand: Equatable, Sendable {
    /// This frame and all before it are decoded.
    case acknowledge(sequence: UInt32)
    /// The picture is broken or has just begun: the next frame must stand on its own.
    case needsKeyFrame

    static let byteCount = 9

    public var wireBytes: Data {
        switch self {
        case .acknowledge(let sequence): Data([1]) + sequence.bigEndianBytes + UInt32(0).bigEndianBytes
        case .needsKeyFrame: Data([2]) + Data(count: 8)
        }
    }

    public static func read(from stream: any ByteStream) async throws -> MirrorCommand {
        let bytes = [UInt8](try await stream.read(exactly: byteCount))
        switch bytes[0] {
        case 1: return .acknowledge(sequence: bytes[1...4].reduce(0) { $0 << 8 | UInt32($1) })
        case 2: return .needsKeyFrame
        default: throw MirrorError.malformed
        }
    }
}

extension FixedWidthInteger {
    var bigEndianBytes: Data { withUnsafeBytes(of: bigEndian) { Data($0) } }
}
