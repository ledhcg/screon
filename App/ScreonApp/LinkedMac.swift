import ConnectionKit
import Foundation
import LinkKit
import OpticalLink
import PairingKit
import UIKit

/// The app's side of the encrypted tunnel to a Mac: this device's identity, and the encrypted route to a paired Mac.
enum LinkedMac {
    /// The name this device gives when it pairs. iOS only reveals a generic name ("iPhone", "iPad") without a special
    /// entitlement, which is all the Mac needs to label the entry.
    @MainActor static var deviceName: String {
        String(UIDevice.current.name.prefix(48))
    }

    /// Opens the tunnel to a Mac paired earlier. The Mac is found by the name its helper advertises and must then prove it
    /// holds the key pinned at pairing; anything else on the network is refused before a single RFB byte is sent.
    static func open(publicKey: Data, name: String, request: LinkRequest = .remoteControl) async throws -> SecureByteStream {
        let identity = try DeviceIdentity.loadOrCreate()
        return try await LinkClient.resume(peer: TrustedPeer(publicKey: publicKey, name: name), identity: identity, request: request)
    }

    /// Words for a failure on the way to the helper, or nil when the error is not about the link (RFB errors have their own).
    static func failureMessage(for error: Error) -> String? {
        switch error {
        case LinkError.notFound, LinkError.timedOut:
            String(localized: "Couldn't find your Mac. Check that Screon is running on it and that both devices are on the same network.")
        case LinkError.rejected, PairingError.untrustedPeer, PairingError.fingerprintMismatch, PairingError.authenticationFailed:
            String(localized: "The Mac no longer recognizes this device. Scan the orb on your Mac again to pair.")
        case is LinkError, is PairingError, is DeviceIdentity.IdentityError:
            String(localized: "The secure connection to your Mac could not be set up. Try again.")
        default:
            nil
        }
    }
}
