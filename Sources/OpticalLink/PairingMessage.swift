public enum OpticalLinkError: Error, Equatable, Sendable {
    /// The bytes are not a pairing message this version understands. The text never contains message content.
    case malformed(String)
}

/// What a halo code carries: everything the scanning device needs to find the showing device on the local network and to
/// authenticate the first handshake with it. 60 bytes on the wire, checksum included.
///
/// The halo is a one-way, short-range channel. It never carries account passwords or saved computers; those travel over the
/// encrypted connection the handshake sets up.
public struct PairingMessage: Equatable, Sendable {
    public enum Role: UInt8, Sendable {
        /// A Mac running the helper.
        case mac = 1
        /// An iPhone or iPad offering its saved computers to another device.
        case device = 2
    }

    public static let formatVersion: UInt8 = 1
    public static let encodedLength = 60
    public static let secretLength = 16
    public static let rendezvousLength = 4
    public static let fingerprintLength = 16
    public static let commitmentLength = 16
    private static let reservedLength = 5

    public let role: Role
    /// One-time pairing secret. Random, single use, short lived.
    public let secret: [UInt8]
    /// Random Bonjour instance name of the showing device. Public: it also seeds how this particular halo moves.
    public let rendezvous: [UInt8]
    /// Fingerprint of the showing device's long-term identity key.
    public let fingerprint: [UInt8]
    /// Commitment to the ephemeral key the showing device will use in the handshake.
    public let commitment: [UInt8]

    public init(role: Role, secret: [UInt8], rendezvous: [UInt8], fingerprint: [UInt8], commitment: [UInt8]) throws(OpticalLinkError) {
        guard secret.count == Self.secretLength, rendezvous.count == Self.rendezvousLength,
              fingerprint.count == Self.fingerprintLength, commitment.count == Self.commitmentLength
        else { throw .malformed("field length") }
        self.role = role
        self.secret = secret
        self.rendezvous = rendezvous
        self.fingerprint = fingerprint
        self.commitment = commitment
    }

    /// `version/role (1) | secret (16) | rendezvous (4) | fingerprint (16) | commitment (16) | reserved (5) | CRC-16 (2)`.
    public func encoded() -> [UInt8] {
        var bytes: [UInt8] = [Self.formatVersion << 4 | role.rawValue]
        bytes += secret
        bytes += rendezvous
        bytes += fingerprint
        bytes += commitment
        bytes += [UInt8](repeating: 0, count: Self.reservedLength)
        let crc = Checksum.crc16(bytes)
        bytes += [UInt8(crc >> 8), UInt8(crc & 0xFF)]
        return bytes
    }

    public init(decoding bytes: [UInt8]) throws(OpticalLinkError) {
        guard bytes.count == Self.encodedLength else { throw .malformed("length") }
        let body = bytes[..<(Self.encodedLength - 2)]
        let crc = UInt16(bytes[Self.encodedLength - 2]) << 8 | UInt16(bytes[Self.encodedLength - 1])
        guard Checksum.crc16(body) == crc else { throw .malformed("checksum") }
        guard bytes[0] >> 4 == Self.formatVersion else { throw .malformed("version") }
        guard let role = Role(rawValue: bytes[0] & 0x0F) else { throw .malformed("role") }
        var offset = 1
        func take(_ count: Int) -> [UInt8] {
            defer { offset += count }
            return Array(bytes[offset..<(offset + count)])
        }
        // Reserved bytes are ignored on purpose, so a later minor revision can use them without breaking this reader.
        try self.init(
            role: role, secret: take(Self.secretLength), rendezvous: take(Self.rendezvousLength),
            fingerprint: take(Self.fingerprintLength), commitment: take(Self.commitmentLength)
        )
    }

    /// The rendezvous as a number: seeds the look of the halo.
    public var styleSeed: UInt32 {
        rendezvous.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    }
}

extension PairingMessage: CustomStringConvertible, CustomDebugStringConvertible {
    /// Never prints the secret: a pairing message must be safe to pass to `print` or a logger by accident.
    public var description: String { "PairingMessage(role: \(role), secret: <redacted>)" }
    public var debugDescription: String { description }
}
