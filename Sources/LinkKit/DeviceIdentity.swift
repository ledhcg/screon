import CryptoKit
import Foundation
import PairingKit
import Security

/// This device's long-term pairing identity, kept in the Keychain.
///
/// Where a Secure Enclave exists the private key is generated inside it and never leaves: the Keychain holds only an opaque
/// handle that this device's enclave alone can use. Elsewhere (older Macs, the simulator) the key itself is stored in the
/// Keychain. Either way the item is `WhenUnlockedThisDeviceOnly`: not readable while the device is locked, never backed up
/// or synced.
public struct DeviceIdentity: IdentitySigner {
    public enum IdentityError: Error, Equatable, Sendable {
        case keychain(OSStatus)
        case corrupt
    }

    private enum Backing: Sendable {
        case enclave(SecureEnclave.P256.Signing.PrivateKey)
        case software(P256.Signing.PrivateKey)
    }

    private static let enclaveTag: UInt8 = 1
    private static let softwareTag: UInt8 = 2
    /// An enclave handle is a few hundred bytes; anything far larger is not one.
    private static let maximumStoredLength = 4096

    private let backing: Backing
    public let publicKey: Data

    /// `true` when the private key cannot be copied off this device even by code running as the user.
    public var isHardwareBound: Bool {
        if case .enclave = backing { return true }
        return false
    }

    public func signature(for digestInput: Data) throws -> Data {
        switch backing {
        case .enclave(let key): try key.signature(for: digestInput).rawRepresentation
        case .software(let key): try key.signature(for: digestInput).rawRepresentation
        }
    }

    /// Returns the stored identity, creating one on first use.
    public static func loadOrCreate(service: String = "com.ledinhcuong.screon.link-identity") throws -> DeviceIdentity {
        if let stored = try read(service: service) { return try DeviceIdentity(stored: stored) }
        let identity = try create()
        try write(identity.storedRepresentation, service: service)
        return identity
    }

    /// Forgets the identity. Every device paired with this one will have to pair again.
    public static func delete(service: String = "com.ledinhcuong.screon.link-identity") throws {
        let status = SecItemDelete(query(service) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw IdentityError.keychain(status) }
    }

    private static func create() throws -> DeviceIdentity {
        if SecureEnclave.isAvailable, let key = try? SecureEnclave.P256.Signing.PrivateKey() {
            return DeviceIdentity(backing: .enclave(key), publicKey: key.publicKey.x963Representation)
        }
        let key = P256.Signing.PrivateKey()
        return DeviceIdentity(backing: .software(key), publicKey: key.publicKey.x963Representation)
    }

    private init(backing: Backing, publicKey: Data) {
        self.backing = backing
        self.publicKey = publicKey
    }

    private init(stored: Data) throws {
        guard let tag = stored.first, stored.count > 1, stored.count <= Self.maximumStoredLength else { throw IdentityError.corrupt }
        let body = stored.dropFirst()
        do {
            switch tag {
            case Self.enclaveTag:
                let key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: Data(body))
                self.init(backing: .enclave(key), publicKey: key.publicKey.x963Representation)
            case Self.softwareTag:
                let key = try P256.Signing.PrivateKey(rawRepresentation: Data(body))
                self.init(backing: .software(key), publicKey: key.publicKey.x963Representation)
            default:
                throw IdentityError.corrupt
            }
        } catch {
            throw IdentityError.corrupt
        }
    }

    private var storedRepresentation: Data {
        switch backing {
        case .enclave(let key): [Self.enclaveTag] + key.dataRepresentation
        case .software(let key): [Self.softwareTag] + key.rawRepresentation
        }
    }

    // MARK: Keychain

    private static func query(_ service: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "identity-v1",
        ]
    }

    private static func read(service: String) throws -> Data? {
        var request = query(service)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw IdentityError.keychain(status) }
        return data
    }

    private static func write(_ data: Data, service: String) throws {
        var add = query(service)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw IdentityError.keychain(status) }
    }
}
