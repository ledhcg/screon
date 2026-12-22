import Foundation
import WindowKit

/// App Mode preferences, kept in `UserDefaults` (the keys are also used by `@AppStorage` in the settings sheet).
enum AppModePreferences {
    static let openStyleKey = "appMode.openStyle"
    static let newWindowPolicyKey = "appMode.newWindowPolicy"
    static let closeShortcutKey = "appMode.closeShortcut"

    static var openStyle: AppOpenStyle {
        UserDefaults.standard.string(forKey: openStyleKey).flatMap(AppOpenStyle.init(rawValue:)) ?? .separateWindows
    }

    static var newWindowPolicy: NewWindowPolicy {
        UserDefaults.standard.string(forKey: newWindowPolicyKey).flatMap(NewWindowPolicy.init(rawValue:)) ?? .autoOpen
    }

    static var closeShortcut: CloseShortcutPolicy {
        UserDefaults.standard.string(forKey: closeShortcutKey).flatMap(CloseShortcutPolicy.init(rawValue:)) ?? .closeIPadWindow
    }
}
