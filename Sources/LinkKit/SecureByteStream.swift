import Foundation
import PairingKit
import RFBKit

/// A `ByteStream` that runs inside a PairingKit `SecureChannel` over another `ByteStream`. This is what RFBKit talks through
/// when a session goes via the Mac helper.
///
/// One task may read while another writes. Writes from several tasks are serialised in the order they were made, because
/// records must reach the peer in the order they were sealed.
public final class SecureByteStream: ByteStream {
    private let inner: any ByteStream
    private let reader: Reader
    private let writer: Writer

    public init(inner: any ByteStream, channel: SecureChannel) {
        self.inner = inner
        reader = Reader(inner: inner, opener: channel.opener)
        writer = Writer(inner: inner, sealer: channel.sealer)
    }

    public func read(exactly count: Int) async throws -> Data {
        try await reader.read(exactly: count)
    }

    public func readSome(maxCount: Int) async throws -> Data {
        try await reader.readSome(maxCount: maxCount)
    }

    public func write(_ data: Data) async throws {
        try await writer.write(data)
    }

    public func close() async {
        await inner.close()
    }

    private actor Reader {
        private static let chunk = 65536

        private let inner: any ByteStream
        private var opener: SecureChannel.Opener
        private var buffer = Data()
        private var isDead = false

        init(inner: any ByteStream, opener: SecureChannel.Opener) {
            self.inner = inner
            self.opener = opener
        }

        func read(exactly count: Int) async throws -> Data {
            guard count > 0 else { return Data() }
            while buffer.count < count { try await fill() }
            return take(count)
        }

        func readSome(maxCount: Int) async throws -> Data {
            guard maxCount > 0 else { return Data() }
            // An empty record is legal and carries nothing: keep reading until there is at least one byte.
            while buffer.isEmpty { try await fill() }
            return take(min(maxCount, buffer.count))
        }

        private func take(_ count: Int) -> Data {
            let head = Data(buffer.prefix(count))
            buffer = Data(buffer.dropFirst(count))
            return head
        }

        /// Pulls one chunk of ciphertext and appends whatever records it completes. A record that fails authentication kills
        /// the stream: nothing after it can be trusted, and the counter no longer matches the peer's.
        private func fill() async throws {
            guard !isDead else { throw RFBError.connectionClosed }
            let ciphertext: Data
            do {
                ciphertext = try await inner.readSome(maxCount: Self.chunk)
            } catch {
                isDead = true
                throw error
            }
            do {
                for record in try opener.feed(ciphertext) { buffer.append(record) }
            } catch {
                isDead = true
                buffer.removeAll()
                await inner.close()
                throw LinkError.protocolViolation("encrypted record rejected")
            }
        }
    }

    private actor Writer {
        private let inner: any ByteStream
        private var sealer: SecureChannel.Sealer
        private var tail: Task<Void, Never>?
        private var isDead = false

        init(inner: any ByteStream, sealer: SecureChannel.Sealer) {
            self.inner = inner
            self.sealer = sealer
        }

        func write(_ data: Data) async throws {
            guard !isDead else { throw RFBError.connectionClosed }
            // Seal synchronously (no suspension between records), then queue the bytes behind every earlier write.
            var sealed = Data()
            do {
                var offset = data.startIndex
                while offset < data.endIndex {
                    let end = min(data.endIndex, offset + SecureChannel.maxPlaintext)
                    sealed.append(try sealer.seal(Data(data[offset..<end])))
                    offset = end
                }
            } catch {
                isDead = true
                throw error
            }
            guard !sealed.isEmpty else { return }
            let previous = tail
            let inner = self.inner
            let send = Task {
                await previous?.value
                try await inner.write(sealed)
            }
            tail = Task { _ = try? await send.value }
            do {
                try await send.value
            } catch {
                isDead = true
                throw error
            }
        }
    }
}
