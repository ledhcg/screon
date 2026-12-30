import InputKit
import SessionKit
import UIKit

extension DeviceProfile {
    /// The device this app is running on. `isiOSAppOnMac` comes first: on an Apple silicon Mac UIKit reports an iPad idiom.
    @MainActor static var current: DeviceProfile {
        #if DEBUG
        // UI tests: pretend to be another kind of device (`RFB_DEVICE=phone|pad|mac|vision`).
        if let kind = ProcessInfo.processInfo.environment["RFB_DEVICE"].flatMap(Kind.init(rawValue:)) { return DeviceProfile(kind: kind) }
        #endif
        let idiom: Idiom = switch UIDevice.current.userInterfaceIdiom {
        case .phone: .phone
        case .pad: .pad
        case .mac: .mac
        case .vision: .vision
        case .tv: .tv
        case .carPlay: .carPlay
        default: .unspecified
        }
        return DeviceProfile(idiom: idiom, isiOSAppOnMac: ProcessInfo.processInfo.isiOSAppOnMac)
    }
}

extension TouchMode {
    /// The value stored in `UserDefaults` (and accepted by `RFB_TOUCH_MODE`).
    var storedValue: String {
        switch self {
        case .directTouch: "direct"
        case .trackpad: "trackpad"
        case .air: "air"
        }
    }

    init?(storedValue: String) {
        switch storedValue {
        case "direct": self = .directTouch
        case "trackpad": self = .trackpad
        case "air": self = .air
        default: return nil
        }
    }
}
