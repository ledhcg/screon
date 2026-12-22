import Foundation
import PairingKit

/// A device this one has paired with. Holds a public key and a display name: nothing here is secret.
public struct TrustedPeer: Codable, Sendable, Equatable, Identifiable {
    public let publicKey: Data
    /// Chosen by the peer. Bounded and free of control characters, but still untrusted text.
    public var name: String
    public let addedAt: Date

    public init(publicKey: Data, name: String, addedAt: Date = Date()) {
        self.publicKey = publicKey
        self.name = name
        self.addedAt = addedAt
    }

    public var fingerprint: Data { IdentityFingerprint.of(publicKey) }
    /// Lowercase hex of the fingerprint.
    public var id: String { LinkService.hex(fingerprint) }

    /// The same checks a live handshake applies, for entries read back from disk.
    var isWellFormed: Bool {
        (try? PeerIdentity(publicKey: publicKey, name: name)) != nil
    }
}

/// The set of devices allowed to reconnect without pairing again.
public protocol TrustStore: Sendable {
    func publicKey(forFingerprint fingerprint: Data) async -> Data?
    /// Adds a peer, or refreshes the name of one already present. Throws `LinkError.tooLarge` when the store is full.
    func add(_ peer: PeerIdentity) async throws
    func remove(fingerprint: Data) async throws
    func all() async -> [TrustedPeer]
}

public actor MemoryTrustStore: TrustStore {
    private var peers: [TrustedPeer] = []

    public init() {}

    public func publicKey(forFingerprint fingerprint: Data) -> Data? {
        peers.first { $0.fingerprint == fingerprint }?.publicKey
    }

    public func add(_ peer: PeerIdentity) throws {
        try FileTrustStore.insert(peer, into: &peers)
    }

    public func remove(fingerprint: Data) {
        peers.removeAll { $0.fingerprint == fingerprint }
    }

    public func all() -> [TrustedPeer] { peers }
}

/// Trusted peers in a JSON file, written atomically.
///
/// The file is read defensively: one that is missing, corrupt, oversized or holds malformed entries loads as far as it is
/// sound (possibly empty) and never crashes. Losing the file only means pairing again.
public actor FileTrustStore: TrustStore {
    public static let maximumPeers = 64
    static let maximumFileSize = 256 * 1024

    private let fileURL: URL
    private var loaded: [TrustedPeer]?

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func publicKey(forFingerprint fingerprint: Data) -> Data? {
        peers().first { $0.fingerprint == fingerprint }?.publicKey
    }

    public func add(_ peer: PeerIdentity) throws {
        var list = peers()
        try Self.insert(peer, into: &list)
        try save(list)
    }

    public func remove(fingerprint: Data) throws {
        var list = peers()
        list.removeAll { $0.fingerprint == fingerprint }
        try save(list)
    }

    public func all() -> [TrustedPeer] { peers() }

    /// Changes the name shown for a device. Throws when the name is not acceptable; does nothing for an unknown device.
    public func rename(fingerprint: Data, to name: String) throws {
        try PeerIdentity.validate(name: name)
        var list = peers()
        guard let index = list.firstIndex(where: { $0.fingerprint == fingerprint }) else { return }
        list[index].name = name
        try save(list)
    }

    static func insert(_ peer: PeerIdentity, into list: inout [TrustedPeer]) throws {
        if let index = list.firstIndex(where: { $0.publicKey == peer.publicKey }) {
            list[index].name = peer.name
            return
        }
        guard list.count < maximumPeers else { throw LinkError.tooLarge }
        list.append(TrustedPeer(publicKey: peer.publicKey, name: peer.name))
    }

    private func peers() -> [TrustedPeer] {
        if let loaded { return loaded }
        let list = Self.read(fileURL)
        loaded = list
        return list
    }

    private func save(_ list: [TrustedPeer]) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(list).write(to: fileURL, options: .atomic)
        loaded = list
    }

    private static func read(_ url: URL) -> [TrustedPeer] {
        // The size is checked before the file is read, so a huge file is never loaded into memory.
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= maximumFileSize,
              let data = try? Data(contentsOf: url)
        else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let list = try? decoder.decode([TrustedPeer].self, from: data) else { return [] }
        var seen = Set<Data>()
        var sound: [TrustedPeer] = []
        for peer in list where peer.isWellFormed && seen.insert(peer.publicKey).inserted {
            sound.append(peer)
            if sound.count == maximumPeers { break }
        }
        return sound
    }
}
