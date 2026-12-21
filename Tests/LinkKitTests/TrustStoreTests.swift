import Foundation
import PairingKit
import Testing
@testable import LinkKit

@Suite("Trust store")
struct TrustStoreTests {
    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("screon-trust-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("peers.json")
    }

    private func peer(_ name: String) throws -> PeerIdentity {
        try PeerIdentity(publicKey: SoftwareIdentity().publicKey, name: name)
    }

    @Test func persistsAcrossInstancesAndCreatesItsDirectory() async throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let alice = try peer("alice's phone"), bob = try peer("bob's tablet")
        let store = FileTrustStore(fileURL: url)
        try await store.add(alice)
        try await store.add(bob)

        let reopened = FileTrustStore(fileURL: url)
        #expect(await reopened.all().map(\.name) == ["alice's phone", "bob's tablet"])
        #expect(await reopened.publicKey(forFingerprint: alice.fingerprint) == alice.publicKey)
        #expect(await reopened.publicKey(forFingerprint: Data(count: 16)) == nil)
        #expect(await reopened.all().first?.id.count == 32)

        try await reopened.remove(fingerprint: alice.fingerprint)
        #expect(await FileTrustStore(fileURL: url).all().map(\.name) == ["bob's tablet"])
    }

    @Test func addingAKnownKeyRefreshesItsNameInsteadOfDuplicating() async throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let identity = SoftwareIdentity()
        let store = FileTrustStore(fileURL: url)
        try await store.add(try PeerIdentity(publicKey: identity.publicKey, name: "old name"))
        try await store.add(try PeerIdentity(publicKey: identity.publicKey, name: "new name"))
        #expect(await store.all().map(\.name) == ["new name"])
    }

    @Test func refusesMoreThanTheCap() async throws {
        let store = MemoryTrustStore()
        for index in 0..<FileTrustStore.maximumPeers { try await store.add(try peer("device \(index)")) }
        await #expect(throws: LinkError.tooLarge) { try await store.add(try peer("one too many")) }
        #expect(await store.all().count == FileTrustStore.maximumPeers)
    }

    @Test func aCorruptFileLoadsAsEmptyAndCanBeWrittenAgain() async throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        for garbage in ["", "{", "[{\"publicKey\": 7}]", "null", "\u{0}\u{1}\u{2}"] {
            try Data(garbage.utf8).write(to: url)
            #expect(await FileTrustStore(fileURL: url).all().isEmpty)
        }
        let store = FileTrustStore(fileURL: url)
        try await store.add(try peer("fresh start"))
        #expect(await FileTrustStore(fileURL: url).all().count == 1)
    }

    @Test func anOversizedFileIsNotLoaded() async throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = FileTrustStore(fileURL: url)
        try await store.add(try peer("alice"))
        // Valid JSON, padded with whitespace past the limit.
        var data = try Data(contentsOf: url)
        data.append(Data(repeating: 0x20, count: 300 * 1024))
        try data.write(to: url)
        #expect(await FileTrustStore(fileURL: url).all().isEmpty)
    }

    @Test func malformedAndDuplicateEntriesAreDroppedOnLoad() async throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let good = SoftwareIdentity().publicKey
        let entries = [
            TrustedPeer(publicKey: good, name: "good"),
            TrustedPeer(publicKey: good, name: "duplicate key"),
            TrustedPeer(publicKey: Data(count: 65), name: "not a curve point"),
            TrustedPeer(publicKey: Data([1, 2, 3]), name: "short key"),
            TrustedPeer(publicKey: SoftwareIdentity().publicKey, name: String(repeating: "n", count: 65)),
            TrustedPeer(publicKey: SoftwareIdentity().publicKey, name: "bell\u{07}"),
        ]
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(entries).write(to: url)
        #expect(await FileTrustStore(fileURL: url).all().map(\.name) == ["good"])
    }

    @Test func aFileWithTooManyEntriesIsCutAtTheCap() async throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let entries = (0..<(FileTrustStore.maximumPeers + 6)).map { TrustedPeer(publicKey: SoftwareIdentity().publicKey, name: "d\($0)") }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(entries).write(to: url)
        #expect(await FileTrustStore(fileURL: url).all().count == FileTrustStore.maximumPeers)
    }
}
