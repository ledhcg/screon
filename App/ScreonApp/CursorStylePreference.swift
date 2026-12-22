import RemoteDisplay
import SwiftUI
import UIKit

extension CursorStyle {
    var title: LocalizedStringKey {
        switch self {
        case .mac: "Mac pointer"
        case .filledArrow: "Arrow"
        case .outlinedArrow: "Outlined arrow"
        case .filledArrowRays: "Arrow with click rays"
        case .outlinedArrowDots: "Outlined arrow with dots"
        case .filledArrowDashedRing: "Arrow with dashed ring"
        case .outlinedArrowDottedRing: "Outlined arrow with dotted ring"
        }
    }
}

/// The pointer style chosen in the session menu, shared by Screen Sharing sessions and App Mode windows.
///
/// `SessionController` persists it; App Mode windows read `current` and compare `version` on each draw tick (an integer compare,
/// no allocation in the draw path).
@MainActor
enum CursorStylePreference {
    static let key = "cursorStyle"

    static var current: CursorStyle = UserDefaults.standard.string(forKey: key).flatMap(CursorStyle.init(rawValue:)) ?? .default {
        didSet { if current != oldValue { version &+= 1 } }
    }

    private(set) static var version = 0
}
