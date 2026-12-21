import CryptoKit
import Foundation

/// The encrypted, authenticated record channel that a completed handshake yields.
///
/// ChaCha20-Poly1305 with one key per direction. Each record is `u16 length | ciphertext || tag`; the nonce is four zero
/// bytes followed by a 64-bit big-endian record counter, so a replayed, dropped or reordered record fails authentication.
/// The two halves are separate values so one task can own the sealer and another the opener.
public struct SecureChannel: Sendable {
    /// The largest plaintext of one record (16 KiB). Larger payloads are split by the caller.
    public static let maxPlaintext = 16 * 1024
    static let tagLength = 16
    static let headerLength = 2

    public var sealer: Sealer
    public var opener: Opener

    init(sealingKey: SymmetricKey, openingKey: SymmetricKey) {
        sealer = Sealer(key: sealingKey)
        opener = Opener(key: openingKey)
    }

    static func nonce(_ counter: UInt64) throws -> ChaChaPoly.Nonce {
        var bytes = [UInt8](repeating: 0, count: 4)
        for shift in stride(from: 56, through: 0, by: -8) { bytes.append(UInt8(truncatingIfNeeded: counter >> UInt64(shift))) }
        return try ChaChaPoly.Nonce(data: bytes)
    }

    /// The sending half.
    public struct Sealer: Sendable {
        private let key: SymmetricKey
        private var counter: UInt64

        init(key: SymmetricKey, counter: UInt64 = 0) {
            self.key = key
            self.counter = counter
        }

        /// Encrypts one record. Throws `recordTooLarge` above `maxPlaintext` and `counterExhausted` after 2^64 - 1 records.
        public mutating func seal(_ plaintext: Data) throws -> Data {
            guard plaintext.count <= SecureChannel.maxPlaintext else { throw PairingError.recordTooLarge }
            guard counter != .max else { throw PairingError.counterExhausted }
            let length = plaintext.count + SecureChannel.tagLength
            let header = Data([UInt8(length >> 8), UInt8(length & 0xFF)])
            let box: ChaChaPoly.SealedBox
            do {
                box = try ChaChaPoly.seal(plaintext, using: key, nonce: SecureChannel.nonce(counter), authenticating: header)
            } catch {
                throw PairingError.authenticationFailed
            }
            counter += 1
            return header + box.ciphertext + box.tag
        }
    }

    /// The receiving half. Feed it bytes as they arrive; it returns every record completed so far.
    public struct Opener: Sendable {
        private let key: SymmetricKey
        private var counter: UInt64
        private var buffer: [UInt8] = []
        private var isDead = false

        init(key: SymmetricKey, counter: UInt64 = 0) {
            self.key = key
            self.counter = counter
        }

        /// Bytes of an incomplete record held back for the next call: always less than one maximum record.
        public var bufferedByteCount: Int { buffer.count }

        /// Appends received bytes and returns the plaintext of each complete record, in order.
        ///
        /// The length field is bounded before any record is buffered. After any error the channel is dead: every later call
        /// throws `finished`, and records decrypted earlier in the failing call are discarded with it.
        public mutating func feed(_ bytes: Data) throws -> [Data] {
            guard !isDead else { throw PairingError.finished }
            do {
                return try consume(bytes)
            } catch {
                isDead = true
                buffer.removeAll()
                throw error
            }
        }

        private mutating func consume(_ bytes: Data) throws -> [Data] {
            buffer.append(contentsOf: bytes)
            var records: [Data] = []
            var offset = 0
            while buffer.count - offset >= SecureChannel.headerLength {
                let length = Int(buffer[offset]) << 8 | Int(buffer[offset + 1])
                guard length >= SecureChannel.tagLength else { throw PairingError.malformed("record shorter than its tag") }
                guard length <= SecureChannel.maxPlaintext + SecureChannel.tagLength else { throw PairingError.recordTooLarge }
                let bodyStart = offset + SecureChannel.headerLength
                guard buffer.count - bodyStart >= length else { break }
                guard counter != .max else { throw PairingError.counterExhausted }
                let tagStart = bodyStart + length - SecureChannel.tagLength
                do {
                    let box = try ChaChaPoly.SealedBox(
                        nonce: SecureChannel.nonce(counter),
                        ciphertext: buffer[bodyStart..<tagStart],
                        tag: buffer[tagStart..<bodyStart + length]
                    )
                    records.append(try ChaChaPoly.open(box, using: key, authenticating: buffer[offset..<bodyStart]))
                } catch {
                    throw PairingError.authenticationFailed
                }
                counter += 1
                offset = bodyStart + length
            }
            buffer.removeFirst(offset)
            return records
        }
    }
}
