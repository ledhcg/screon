import Foundation
import InputKit

/// What kind of device the app runs on, and the defaults that follow from it. Pure logic: the app reads `UIDevice` and
/// `ProcessInfo` once and passes the facts in, so every rule here is tested on macOS.
///
/// "iPhone or iPad" is not one question but two:
/// - the **device** (`kind`): decides input defaults. A phone is held in the hand with a small screen, so trackpad mode (a precise pointer
///   that never hides under the finger) suits it; an iPad lies flat and is big enough to touch the Mac's controls directly.
/// - the **window** (`isCompact(windowWidth:)`): decides layout. An iPad app in Slide Over or a narrow Split View is phone-sized, so it
///   gets the phone layout (no sidebar, modifiers on the extra-keys bar) even though it is an iPad.
public struct DeviceProfile: Equatable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        case phone, pad
        /// The iPad app running on an Apple silicon Mac ("Designed for iPad"): UIKit reports an iPad, but there is a real mouse and keyboard.
        case mac
        /// Apple Vision Pro running the iPad app: no touch screen, input is gaze and pinch, which arrive as direct touches.
        case vision
    }

    /// `UIUserInterfaceIdiom`, copied so this file does not depend on UIKit.
    public enum Idiom: Sendable, Equatable {
        case phone, pad, mac, vision, tv, carPlay, unspecified
    }

    public let kind: Kind

    /// - Parameters:
    ///   - idiom: `UIDevice.current.userInterfaceIdiom`.
    ///   - isiOSAppOnMac: `ProcessInfo.processInfo.isiOSAppOnMac`. Checked first because the idiom says `.pad` there.
    public init(idiom: Idiom, isiOSAppOnMac: Bool) {
        if isiOSAppOnMac {
            kind = .mac
            return
        }
        kind = switch idiom {
        case .phone: .phone
        case .pad: .pad
        case .mac: .mac
        case .vision: .vision
        // Not a supported destination; a phone's defaults are the safest (smallest screen assumptions).
        case .tv, .carPlay, .unspecified: .phone
        }
    }

    public init(kind: Kind) {
        self.kind = kind
    }

    /// Windows narrower than this (points) get the phone layout. Every iPhone in portrait is narrower, and so is an iPad app in Slide Over
    /// (320) or in a one-third Split View (≈ 320–507). Below this width a 60-point sidebar costs more of the Mac screen than it gives.
    public static let compactWidth = 600.0

    public static func isCompact(windowWidth: Double) -> Bool {
        windowWidth > 0 && windowWidth < compactWidth
    }

    /// Windows at least this wide (points) get the wide two-handed iPad session layout (thumb-reachable edge controls).
    public static let wideWidth = 760.0

    public static func isWide(windowWidth: Double) -> Bool {
        windowWidth >= wideWidth
    }

    /// Phone: trackpad (the finger never covers what it points at, and small targets are reachable). Others: direct touch.
    public var defaultTouchMode: TouchMode {
        kind == .phone ? .trackpad : .directTouch
    }

    /// Turning the device to move the pointer: only something held in one hand like a remote control.
    public var supportsAirPointer: Bool {
        kind == .phone
    }

    /// The Sidecar-style sidebar on by default: only on an iPad (a Mac has a real keyboard with ⌘ ⌥ ⌃ ⇧; a phone is too narrow).
    public var showsSidebarByDefault: Bool {
        kind == .pad
    }

    /// The floating toolbar starts collapsed into a pill on a phone, where it would cover a large part of the Mac's menu bar.
    public var startsWithCollapsedToolbar: Bool {
        kind == .phone
    }

    /// Apple Pencil settings make sense only on an iPad.
    public var supportsPencil: Bool {
        kind == .pad
    }

    /// How close (points) the pointer may come to an edge of what is visible before the Mac screen slides along with it. Smaller on a
    /// phone, where every point of the visible area counts.
    public var edgeFollowMargin: Double {
        kind == .phone ? 32 : 56
    }
}
