import Foundation

/// Saved computers packed for sending to another of the user's devices over a paired, encrypted link.
///
/// What arrives is input from another device and is treated like any other untrusted data: the size, the number of entries and
/// every field are bounded before anything is kept. Computers reached through a helper are never transferred, because the
/// pairing behind them belongs to the device that scanned the Mac; the other device pairs for itself.
public enum ConnectionTransfer {
    public static let formatVersion = 1
    public static let maximumEncodedLength = 1 << 20
    public static let maximumItems = 256
    static let maximumNameLength = 256
    static let maximumHostLength = 255
    static let maximumPasswordLength = 1024

    public enum TransferError: Error, Equatable, Sendable {
        case tooLarge
        case malformed
        case unsupportedVersion(Int)
    }

    /// One computer, with its password only when the sender chose to include passwords.
    public struct Item: Equatable, Sendable {
        public var connection: SavedConnection
        public var password: String?

        public init(connection: SavedConnection, password: String?) {
            self.connection = connection
            self.password = password
        }
    }

    private struct Envelope: Codable {
        var version: Int
        var items: [Entry]
    }

    private struct Entry: Codable {
        var connection: SavedConnection
        var password: String?
    }

    /// Packs `items`, leaving out computers reached through a helper.
    public static func encode(_ items: [Item]) throws -> Data {
        let entries = items.filter { !$0.connection.isLinked }.prefix(maximumItems).map { item in
            var connection = item.connection
            connection.lastUsed = nil // when the sender last used it says nothing about the receiver
            return Entry(connection: connection, password: item.password)
        }
        let data = try JSONEncoder().encode(Envelope(version: formatVersion, items: Array(entries)))
        guard data.count <= maximumEncodedLength else { throw TransferError.tooLarge }
        return data
    }

    public static func decode(_ data: Data) throws(TransferError) -> [Item] {
        guard data.count <= maximumEncodedLength else { throw .tooLarge }
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data) else { throw .malformed }
        guard envelope.version == formatVersion else { throw .unsupportedVersion(envelope.version) }
        guard envelope.items.count <= maximumItems else { throw .tooLarge }
        var items: [Item] = []
        for entry in envelope.items {
            let connection = entry.connection
            guard isAcceptable(connection), (entry.password?.count ?? 0) <= maximumPasswordLength else { throw .malformed }
            items.append(Item(connection: connection, password: entry.password))
        }
        return items
    }

    private static func isAcceptable(_ connection: SavedConnection) -> Bool {
        func plain(_ text: String, max: Int) -> Bool {
            text.utf8.count <= max && !text.unicodeScalars.contains { $0.properties.generalCategory == .control }
        }
        guard !connection.name.isEmpty, plain(connection.name, max: maximumNameLength), plain(connection.username, max: maximumNameLength)
        else { return false }
        switch connection.target {
        case .host(let host, let port):
            return !host.isEmpty && plain(host, max: maximumHostLength) && port != 0
        case .bonjour(let name, let type, let domain):
            return !name.isEmpty && plain(name, max: maximumNameLength) && plain(type, max: 64) && plain(domain, max: maximumHostLength)
        case .helper:
            return false
        }
    }
}

extension ConnectionTransfer.Item: CustomStringConvertible, CustomDebugStringConvertible {
    /// Never prints the password.
    public var description: String { "Item(\(connection.name), password: \(password == nil ? "none" : "<redacted>"))" }
    public var debugDescription: String { description }
}

extension ConnectionsModel {
    /// Everything this device can hand over. Passwords are read from the Keychain only when asked for.
    public func transferItems(includingPasswords: Bool) -> [ConnectionTransfer.Item] {
        saved.filter { !$0.isLinked }.map { connection in
            ConnectionTransfer.Item(connection: connection, password: includingPasswords ? password(for: connection) : nil)
        }
    }

    /// Merges received computers into the list. A computer already saved with the same target and account keeps its own entry
    /// (and its password, unless a new one came with it); everything else is added under a fresh identifier.
    ///
    /// - Returns: how many computers were added or updated.
    @discardableResult
    public func merge(_ items: [ConnectionTransfer.Item]) throws -> Int {
        var count = 0
        for item in items {
            if let existing = matching(target: item.connection.target, username: item.connection.username) {
                guard let password = item.password, !password.isEmpty else { continue }
                try save(existing, password: password)
            } else {
                var connection = item.connection
                connection.id = UUID()
                connection.lastUsed = nil
                try save(connection, password: item.password.flatMap { $0.isEmpty ? nil : $0 })
            }
            count += 1
        }
        return count
    }
}
