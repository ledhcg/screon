import Foundation
import Testing
@testable import ConnectionKit

@MainActor
@Suite("Transfer of saved computers between devices")
struct ConnectionTransferTests {
    private func model() -> ConnectionsModel {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("transfer-\(UUID().uuidString).json")
        return ConnectionsModel(store: ConnectionStore(fileURL: url), secrets: InMemorySecretStore())
    }

    private let studio = SavedConnection(name: "Studio", target: .host("10.0.0.2", port: 5900), username: "alice")
    private let mini = SavedConnection(name: "Mac mini", target: .bonjour(name: "Mac mini", type: "_rfb._tcp", domain: "local."), username: "")
    private let linked = SavedConnection(name: "Desk", target: .helper(publicKey: Data(repeating: 4, count: 65), name: "Desk"), username: "alice")

    @Test func roundTripsWithAndWithoutPasswords() throws {
        let items = [ConnectionTransfer.Item(connection: studio, password: "s3cret"), ConnectionTransfer.Item(connection: mini, password: nil)]
        let decoded = try ConnectionTransfer.decode(try ConnectionTransfer.encode(items))
        #expect(decoded == items)
    }

    @Test func helperConnectionsNeverLeaveTheDevice() throws {
        let data = try ConnectionTransfer.encode([
            ConnectionTransfer.Item(connection: linked, password: "s3cret"), ConnectionTransfer.Item(connection: studio, password: nil),
        ])
        #expect(try ConnectionTransfer.decode(data).map(\.connection.name) == ["Studio"])
        #expect(!String(decoding: data, as: UTF8.self).contains("s3cret"))
    }

    @Test func aHelperConnectionSmuggledInIsRejected() throws {
        struct Envelope: Encodable { let version = 1; let items: [Entry] }
        struct Entry: Encodable { let connection: SavedConnection }
        let data = try JSONEncoder().encode(Envelope(items: [Entry(connection: linked)]))
        #expect(throws: ConnectionTransfer.TransferError.malformed) { try ConnectionTransfer.decode(data) }
    }

    @Test func hostileInputIsBounded() throws {
        #expect(throws: ConnectionTransfer.TransferError.tooLarge) {
            try ConnectionTransfer.decode(Data(count: ConnectionTransfer.maximumEncodedLength + 1))
        }
        #expect(throws: ConnectionTransfer.TransferError.malformed) { try ConnectionTransfer.decode(Data("{".utf8)) }
        #expect(throws: ConnectionTransfer.TransferError.malformed) { try ConnectionTransfer.decode(Data()) }
        #expect(throws: ConnectionTransfer.TransferError.unsupportedVersion(9)) {
            try ConnectionTransfer.decode(Data(#"{"version":9,"items":[]}"#.utf8))
        }

        func encoded(_ connection: SavedConnection, password: String? = nil) throws -> Data {
            struct Envelope: Encodable { let version = 1; let items: [Entry] }
            struct Entry: Encodable { let connection: SavedConnection; let password: String? }
            return try JSONEncoder().encode(Envelope(items: [Entry(connection: connection, password: password)]))
        }
        let long = String(repeating: "a", count: 2000)
        for bad in [
            SavedConnection(name: long, target: .host("10.0.0.2", port: 5900), username: ""),
            SavedConnection(name: "", target: .host("10.0.0.2", port: 5900), username: ""),
            SavedConnection(name: "n", target: .host("", port: 5900), username: ""),
            SavedConnection(name: "n", target: .host("10.0.0.2", port: 0), username: ""),
            SavedConnection(name: "n", target: .host("mac.local\u{0}x", port: 5900), username: ""),
            SavedConnection(name: "n", target: .host("10.0.0.2", port: 5900), username: long),
            SavedConnection(name: "n", target: .bonjour(name: "", type: "_rfb._tcp", domain: "local."), username: ""),
        ] {
            #expect(throws: ConnectionTransfer.TransferError.malformed) { try ConnectionTransfer.decode(try encoded(bad)) }
        }
        #expect(throws: ConnectionTransfer.TransferError.malformed) {
            try ConnectionTransfer.decode(try encoded(studio, password: long))
        }

        struct Many: Encodable { let version = 1; let items: [[String: SavedConnection]] }
        let many = try JSONEncoder().encode(Many(items: Array(repeating: ["connection": studio], count: 257)))
        #expect(throws: ConnectionTransfer.TransferError.tooLarge) { try ConnectionTransfer.decode(many) }
    }

    @Test func descriptionNeverShowsThePassword() {
        let item = ConnectionTransfer.Item(connection: studio, password: "s3cret")
        #expect(!"\(item)".contains("s3cret"))
        #expect(!String(reflecting: item).contains("s3cret"))
    }

    @Test func mergeAddsNewComputersAndKeepsExistingOnes() throws {
        let sender = model(), receiver = model()
        try sender.save(studio, password: "s3cret")
        try sender.save(mini, password: nil)
        try sender.save(linked, password: "s3cret")
        try receiver.save(SavedConnection(name: "My Studio", target: .host("10.0.0.2", port: 5900), username: "alice"), password: "old")

        let withoutPasswords = try ConnectionTransfer.decode(try ConnectionTransfer.encode(sender.transferItems(includingPasswords: false)))
        #expect(try receiver.merge(withoutPasswords) == 1, "only the Mac mini is new")
        #expect(receiver.saved.count == 2)
        let kept = try #require(receiver.matching(target: .host("10.0.0.2", port: 5900), username: "alice"))
        #expect(kept.name == "My Studio")
        #expect(receiver.password(for: kept) == "old")

        let withPasswords = try ConnectionTransfer.decode(try ConnectionTransfer.encode(sender.transferItems(includingPasswords: true)))
        #expect(try receiver.merge(withPasswords) == 1, "the Studio password is updated, nothing is duplicated")
        #expect(receiver.saved.count == 2)
        #expect(receiver.password(for: kept) == "s3cret")
        #expect(!receiver.saved.contains { $0.isLinked })
    }

    @Test func oldFilesWithoutHelperTargetsStillLoad() throws {
        let json = #"{"items":[{"id":"6B29FC40-CA47-1067-B31D-00DD010662DA","name":"Studio","target":{"host":{"_0":"10.0.0.2","port":5900}},"username":"alice"}]}"#
        let list = try JSONDecoder().decode(ConnectionList.self, from: Data(json.utf8))
        #expect(list.items.first?.target == .host("10.0.0.2", port: 5900))
        let round = try JSONDecoder().decode(SavedConnection.self, from: JSONEncoder().encode(linked))
        #expect(round == linked)
        #expect(round.isLinked)
        #expect(round.target.endpoint == nil)
    }
}
