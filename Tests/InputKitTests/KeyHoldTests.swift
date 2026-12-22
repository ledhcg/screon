import Foundation
import RFBKit
import Testing
@testable import InputKit

private func key(_ down: Bool, _ keysym: UInt32) -> ClientMessage { .keyEvent(isDown: down, keysym: keysym) }

@Suite("KeyHold: the Hold button")
struct KeyHoldTests {
    @Test func notArmedPassesKeysThrough() {
        var hold = KeyHold()
        let result1 = hold.capture(VirtualKey.left.tap, label: "←")
        #expect(result1 == nil)
        #expect(hold.state == .off)
    }

    @Test func armedHoldsTheNextKeyDownUntilToggledAgain() {
        var hold = KeyHold()
        let result2 = hold.toggle()
        #expect(result2.isEmpty)
        #expect(hold.state == .armed)
        let space = KeyboardState.typing(" ")
        let result3 = hold.capture(space, label: "␣")
        #expect(result3?.rfb == [key(true, 0x20)])
        #expect(hold.state == .holding(keysyms: [0x20], label: "␣"))
        let result4 = hold.capture(space, label: "␣")
        #expect(result4 == nil, "only the first key is held; later keys type normally")
        let result5 = hold.toggle()
        #expect(result5.rfb == [key(false, 0x20)])
        #expect(hold.state == .off)
    }

    @Test func aCapitalHoldsShiftTooAndReleasesItLast() {
        var hold = KeyHold()
        _ = hold.toggle()
        let shiftA: [InputIntent] = [
            .key(0xFFE1, isDown: true), .key(0x41, isDown: true), .key(0x41, isDown: false), .key(0xFFE1, isDown: false),
        ]
        let result6 = hold.capture(shiftA, label: "A")
        #expect(result6?.rfb == [key(true, 0xFFE1), key(true, 0x41)])
        let result7 = hold.releaseAll()
        #expect(result7.rfb == [key(false, 0x41), key(false, 0xFFE1)])
    }

    @Test func armingTwiceCancels() {
        var hold = KeyHold()
        _ = hold.toggle()
        let result8 = hold.toggle()
        #expect(result8.isEmpty)
        #expect(hold.state == .off)
    }

    @Test func untypableInputKeepsWaiting() {
        var hold = KeyHold()
        _ = hold.toggle()
        let result9 = hold.capture([], label: "🙂")
        #expect(result9?.rfb == [])
        #expect(hold.state == .armed)
    }

    @Test func releaseAllWhenNothingHeldSendsNothing() {
        var hold = KeyHold()
        let result10 = hold.releaseAll()
        #expect(result10.isEmpty)
    }

    @Test func labels() {
        #expect(KeyHold.label(forTyped: " ") == "␣")
        #expect(KeyHold.label(forTyped: "\n") == "⏎")
        #expect(KeyHold.label(forTyped: "w") == "w")
        #expect(VirtualKey.pageUp.symbol == "pg↑")
    }
}
