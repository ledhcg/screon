import Foundation
import RFBKit

/// The live sessions of a helper, by the fingerprint of the device behind each.
///
/// Removing a device from the trust store stops new connections, but a session already running is a connection the device
/// authenticated earlier. Without this registry it would keep working after the owner removed the device. `closeAll` ends them.
///
/// Register a session as early as possible: one that is not yet registered when `closeAll` runs is not closed by it.
public actor LinkSessionRegistry {
    private var streams: [UUID: (fingerprint: Data, stream: any ByteStream)] = [:]

    public init() {}

    /// Number of sessions currently registered.
    public var count: Int { streams.count }

    /// Registers a session. Pass the returned token to `unregister` when the session ends.
    public func register(fingerprint: Data, stream: any ByteStream) -> UUID {
        let token = UUID()
        streams[token] = (fingerprint, stream)
        return token
    }

    public func unregister(_ token: UUID) {
        streams[token] = nil
    }

    /// Closes every session of every device, whatever it is for.
    public func closeAll() async {
        let doomed = streams.values
        streams = [:]
        for entry in doomed { await entry.stream.close() }
    }

    /// Closes every session of the device with this fingerprint. Returns how many were closed.
    @discardableResult
    public func closeAll(fingerprint: Data) async -> Int {
        let doomed = streams.filter { $0.value.fingerprint == fingerprint }
        for token in doomed.keys { streams[token] = nil }
        for entry in doomed.values { await entry.stream.close() }
        return doomed.count
    }
}
