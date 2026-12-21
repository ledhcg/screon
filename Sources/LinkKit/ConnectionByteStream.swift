import Foundation
import Network
import RFBKit

/// `ByteStream` over a connection that a listener accepted. (`NWByteStream` only opens outgoing connections.)
actor ConnectionByteStream: ByteStream {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "LinkKit.ConnectionByteStream")

    init(connection: NWConnection) {
        self.connection = connection
    }

    /// Starts the accepted connection and waits until it can carry data.
    func start() async throws {
        let (states, continuation) = AsyncStream<NWConnection.State>.makeStream()
        connection.stateUpdateHandler = { state in
            continuation.yield(state)
            switch state {
            case .ready, .failed, .cancelled: continuation.finish()
            default: break
            }
        }
        connection.start(queue: queue)
        for await state in states {
            switch state {
            case .ready: return
            case .failed(let error): throw error
            case .cancelled: throw RFBError.connectionClosed
            default: continue
            }
        }
        throw RFBError.connectionClosed
    }

    func read(exactly count: Int) async throws -> Data {
        guard count > 0 else { return Data() }
        return try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data, data.count == count {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: RFBError.connectionClosed)
                }
            }
        }
    }

    func readSome(maxCount: Int) async throws -> Data {
        guard maxCount > 0 else { return Data() }
        return try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: maxCount) { data, _, _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: RFBError.connectionClosed)
                }
            }
        }
    }

    func write(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            })
        }
    }

    func close() {
        connection.cancel()
    }

    deinit {
        connection.cancel()
    }
}
