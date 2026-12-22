import Foundation
import Network
import RFBKit

/// Explains to the user why a connection failed, and what to do about it.
///
/// Kept separate from the UI so it can be tested: this is where a technical error becomes guidance, and where a vague message
/// ("The server only allows an authentication method the app does not support") once left people unsure what they got wrong.
public enum ConnectionFailureMessage {
    /// - Parameter hasUsername: whether the user entered a username. A Mac needs a macOS account name; when it is empty the app
    ///   only tries the VNC password, which a Mac accepts only if the user enabled it separately in System Settings.
    public static func text(for error: Error, hasUsername: Bool) -> String {
        if let networkError = error as? NWError { return text(for: networkError) }
        guard let error = error as? RFBError else { return tr("Couldn't connect: %@", error.localizedDescription) }
        switch error {
        case .authenticationFailed, .serverRejected:
            return hasUsername
                ? tr("Wrong account name or password. The account must be allowed to share the screen of this Mac.")
                : tr("Wrong password. For a Mac, enter the account name too.")
        case .timedOut:
            return tr("The Mac did not answer. Check the address, and that the Mac is awake.")
        case .connectionClosed:
            return tr("The Mac closed the connection. Try again.")
        case .noCompatibleSecurityType(let offered):
            if !hasUsername, offered.contains(.appleRemoteDesktop) {
                return tr("Enter the name of an account on this Mac.")
            }
            if hasUsername, !offered.contains(.appleRemoteDesktop),
               offered.contains(.vncAuthentication) || offered.contains(.noAuthentication) {
                return tr("This computer has no secure sign-in. To connect anyway, leave the account name empty.")
            }
            return tr("This computer asks for a sign-in that Screon does not support.")
        case .credentialTooLong:
            return tr("The account name or password is too long.")
        default:
            return tr("This computer sent something Screon could not use.")
        }
    }

    /// Why reconnecting was abandoned after a session that had been running.
    public static func giveUp(
        _ reason: ReconnectPolicy.GiveUpReason, error: Error, name: String, hasUsername: Bool
    ) -> String {
        let detail = text(for: error, hasUsername: hasUsername)
        switch reason {
        case .authenticationFailed:
            return tr("Couldn't reconnect to %@. The account name or password is no longer accepted.", name)
        case .incompatible:
            return tr("Couldn't reconnect to %@. %@", name, detail)
        case .attemptsExhausted:
            return tr("Lost the connection to %@. %@", name, detail)
        }
    }

    /// A short code the user can read back when reporting a problem, instead of Swift's long description.
    private static func code(of error: NWError) -> String {
        switch error {
        case .posix(let code): "POSIX \(code.rawValue)"
        case .dns(let code): "DNS \(code)"
        case .tls(let status): "TLS \(status)"
        default: "\(error)"
        }
    }

    /// Network errors with what to do next. Only an error without words of its own shows its code.
    static func text(for error: NWError) -> String {
        switch error {
        case .posix(.ENETDOWN), .posix(.ENETUNREACH), .posix(.EHOSTUNREACH), .dns(-65570):
            return tr("Couldn't reach this Mac. Use the same Wi-Fi network, and allow Local Network for Screon in Settings.")
        case .posix(.ECONNREFUSED):
            return tr("The Mac refused the connection. Turn on Screen Sharing in its System Settings, General, Sharing.")
        case .posix(.ETIMEDOUT):
            return tr("The Mac did not answer. Check the address, and that the Mac is awake.")
        default:
            return tr("Couldn't connect: %@", code(of: error))
        }
    }
}
