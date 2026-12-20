import Foundation
import InputKit
import Testing
@testable import SessionKit

@Suite("DeviceProfile: telling iPhone, iPad, Mac and Vision Pro apart")
struct DeviceProfileTests {
    @Test func idiomDecidesTheKind() {
        #expect(DeviceProfile(idiom: .phone, isiOSAppOnMac: false).kind == .phone)
        #expect(DeviceProfile(idiom: .pad, isiOSAppOnMac: false).kind == .pad)
        #expect(DeviceProfile(idiom: .vision, isiOSAppOnMac: false).kind == .vision)
        #expect(DeviceProfile(idiom: .mac, isiOSAppOnMac: false).kind == .mac)
    }

    @Test func theIPadAppOnAMacIsAMacEvenThoughUIKitSaysPad() {
        #expect(DeviceProfile(idiom: .pad, isiOSAppOnMac: true).kind == .mac)
    }

    @Test func unsupportedIdiomsFallBackToPhoneDefaults() {
        #expect(DeviceProfile(idiom: .unspecified, isiOSAppOnMac: false).kind == .phone)
        #expect(DeviceProfile(idiom: .carPlay, isiOSAppOnMac: false).kind == .phone)
    }

    @Test func phoneDefaults() {
        let phone = DeviceProfile(kind: .phone)
        #expect(phone.defaultTouchMode == .trackpad)
        #expect(!phone.showsSidebarByDefault)
        #expect(phone.startsWithCollapsedToolbar)
        #expect(!phone.supportsPencil)
    }

    @Test func padDefaults() {
        let pad = DeviceProfile(kind: .pad)
        #expect(pad.defaultTouchMode == .directTouch)
        #expect(pad.showsSidebarByDefault)
        #expect(!pad.startsWithCollapsedToolbar)
        #expect(pad.supportsPencil)
        #expect(pad.edgeFollowMargin > DeviceProfile(kind: .phone).edgeFollowMargin)
    }

    @Test func macHasNoSidebarAndNoPencil() {
        let mac = DeviceProfile(kind: .mac)
        #expect(!mac.showsSidebarByDefault)
        #expect(!mac.supportsPencil)
        #expect(mac.defaultTouchMode == .directTouch)
    }

    @Test(arguments: [(320.0, true), (375, true), (507, true), (599, true), (600, false), (744, false), (1366, false), (0, false)])
    func compactWindowWidths(width: Double, compact: Bool) {
        // Slide Over, a one-third Split View and every portrait iPhone are compact; a full iPad window is not. 0 = not measured yet.
        #expect(DeviceProfile.isCompact(windowWidth: width) == compact)
    }
}
