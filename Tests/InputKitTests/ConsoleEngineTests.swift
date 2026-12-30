import CoreGraphics
import Foundation
import Testing
@testable import InputKit

@Suite("Console mode logic")
struct ConsoleEngineTests {
    private let screen = CGSize(width: 800, height: 600)

    /// Verifies that every key press in `intents` is matched by exactly one release and no key is left down.
    private func assertBalancedKeys(_ intents: [InputIntent], sourceLocation: SourceLocation = #_sourceLocation) {
        var counts: [UInt32: Int] = [:]
        for intent in intents {
            if case .key(let stroke) = intent {
                let next = counts[stroke.keysym, default: 0] + (stroke.isDown ? 1 : -1)
                #expect(next >= 0, "release without matching press for keysym \(stroke.keysym)", sourceLocation: sourceLocation)
                #expect(next <= 1, "duplicate press without release for keysym \(stroke.keysym)", sourceLocation: sourceLocation)
                counts[stroke.keysym] = next
            }
        }
        let stuck = counts.filter { $0.value != 0 }
        #expect(stuck.isEmpty, "stuck keys remain down: \(stuck)", sourceLocation: sourceLocation)
    }

    // MARK: - Stick processing & hysteresis

    @Test func stickDeadZoneClampAndCurve() {
        #expect(StickProcessor.shape(StickVector(x: 0.10, y: 0.05), deadZone: 0.15, curve: 1.6) == .zero)
        #expect(StickProcessor.shape(StickVector(x: .nan, y: 0.5), deadZone: 0.15, curve: 1.6) == .zero)
        #expect(StickProcessor.shape(StickVector(x: .infinity, y: 0), deadZone: 0.15, curve: 1.6) == .zero)

        let full = StickProcessor.shape(StickVector(x: 2.0, y: 0), deadZone: 0.2, curve: 2.0)
        #expect(abs(full.x - 1.0) < 1e-6)
        #expect(abs(full.y) < 1e-6)

        // Halfway past deadZone (0.2 -> 0.6 is normalized 0.5), squared curve -> 0.25.
        let mid = StickProcessor.shape(StickVector(x: 0.6, y: 0), deadZone: 0.2, curve: 2.0)
        #expect(abs(mid.x - 0.25) < 1e-6)
    }

    @Test func hysteresisPreventsChatterAndSupportsDiagonals() {
        var h = AxisHysteresis(engageThreshold: 0.45, releaseThreshold: 0.30)
        #expect(h.update(StickVector(x: 0.40, y: 0.0)) == (0, 0))
        #expect(h.update(StickVector(x: 0.50, y: 0.50)) == (1, 1))
        // Drops into hysteresis band (between 0.30 and 0.45): stays engaged.
        #expect(h.update(StickVector(x: 0.35, y: 0.35)) == (1, 1))
        // Drops below release threshold on x only: y stays held.
        #expect(h.update(StickVector(x: 0.25, y: 0.35)) == (0, 1))
        // Opposite snap.
        #expect(h.update(StickVector(x: -0.60, y: -0.60)) == (-1, -1))
    }

    // MARK: - Presets & untrusted persistence

    @Test func untrustedProfileDecodingBoundsAndFallsBack() {
        // Corrupt JSON falls back to default preset.
        #expect(ConsoleProfile.decodeUntrusted(Data("not json".utf8)) == .preset(.wasdMouse))
        // Oversized payload is rejected before decoding.
        let huge = Data(repeating: 0x20, count: ConsoleProfile.maxEncodedBytes + 1)
        #expect(ConsoleProfile.decodeUntrusted(huge) == .preset(.wasdMouse))

        // Out-of-bounds values are clamped and invalid keysyms sanitized.
        var bad = ConsoleProfile.preset(.arrows)
        bad.deadZone = 99
        bad.sensitivity = -5
        bad.responseCurve = .nan
        bad.layout.scale = 50
        bad.layout.horizontalInset = -20
        bad.layout.verticalOffset = 999
        bad.buttons[.a] = .key(keysym: 0, macKeyCode: nil, label: "Bad")
        bad.buttons[.b] = .mouseButton(PointerButtons(rawValue: 0xF8)) // invalid bits only
        bad.buttons.removeValue(forKey: .menu)

        let clean = bad.validated()
        #expect(clean.deadZone == ConsoleProfile.deadZoneRange.upperBound)
        #expect(clean.sensitivity == ConsoleProfile.sensitivityRange.lowerBound)
        #expect(clean.responseCurve == 1.6)
        #expect(clean.layout.scale == ConsoleLayoutSettings.scaleRange.upperBound)
        #expect(clean.layout.horizontalInset == ConsoleLayoutSettings.horizontalInsetRange.lowerBound)
        #expect(clean.layout.verticalOffset == ConsoleLayoutSettings.verticalOffsetRange.upperBound)
        #expect(clean.action(for: .a) == .none)
        #expect(clean.action(for: .b) == .none)
        #expect(clean.action(for: .menu) == .escape)

        // Round-trip encoded data stays identical.
        let roundTripped = ConsoleProfile.decodeUntrusted(clean.encoded()!)
        #expect(roundTripped == clean)
    }

    // MARK: - Engine: buttons, diagonals, ref-counting, pointer, scroll

    @Test func buttonsSendRealDownAndUpWithoutAutoRepeat() {
        var engine = ConsoleEngine(profile: .preset(.wasdMouse), isEnabled: true)
        var log: [InputIntent] = []

        log += engine.setButton(.a, isDown: true, remoteSize: screen)
        log += engine.setButton(.a, isDown: true, remoteSize: screen) // duplicate down ignored
        #expect(log == [.key(0x0020, macKeyCode: 49, isDown: true)])

        log += engine.setButton(.a, isDown: false, remoteSize: screen)
        log += engine.setButton(.a, isDown: false, remoteSize: screen) // duplicate up ignored
        assertBalancedKeys(log)
        #expect(log.count == 2)
    }

    @Test func diagonalStickHoldsTwoKeysSimultaneously() {
        var engine = ConsoleEngine(profile: .preset(.wasdMouse), isEnabled: true)
        var log: [InputIntent] = []

        log += engine.setStick(.left, raw: StickVector(x: 0.9, y: 0.9), remoteSize: screen)
        #expect(engine.heldKeyCount == 2)
        // Release X, keep Y held.
        log += engine.setStick(.left, raw: StickVector(x: 0.0, y: 0.9), remoteSize: screen)
        #expect(engine.heldKeyCount == 1)
        // Center stick.
        log += engine.setStick(.left, raw: .zero, remoteSize: screen)
        #expect(engine.heldKeyCount == 0)
        assertBalancedKeys(log)
    }

    @Test func overlappingBindingsRefCountCleanly() {
        // In .arrows preset, both Left Stick Up and D-pad Up send Arrow Up.
        var engine = ConsoleEngine(profile: .preset(.arrows), isEnabled: true)
        var log: [InputIntent] = []

        log += engine.setButton(.dpadUp, isDown: true, remoteSize: screen)
        log += engine.setStick(.left, raw: StickVector(x: 0, y: 1.0), remoteSize: screen)
        #expect(log.count == 1, "already pressed by D-pad; stick must not emit a duplicate keyDown")

        log += engine.setButton(.dpadUp, isDown: false, remoteSize: screen)
        #expect(log.count == 1, "still held by stick; must not emit keyUp yet")

        log += engine.setStick(.left, raw: .zero, remoteSize: screen)
        #expect(log.count == 2)
        assertBalancedKeys(log)
    }

    @Test func pointerAndScrollSticksAdvanceWithDtAndLookPad() {
        var engine = ConsoleEngine(profile: .preset(.wasdMouse), isEnabled: true)
        _ = engine.setStick(.right, raw: StickVector(x: 1.0, y: 0.0), remoteSize: screen)
        let moved = engine.tick(dt: 0.05, remoteSize: screen)
        #expect(moved.count == 1)
        #expect(engine.pointer.x > 400)

        let looked = engine.applyLookDelta(dx: -20, dy: 15, remoteSize: screen)
        #expect(looked.count == 1)

        // Desktop preset: right stick scrolls.
        var desktop = ConsoleEngine(profile: .preset(.desktop), isEnabled: true)
        _ = desktop.setStick(.right, raw: StickVector(x: 0, y: 1.0), remoteSize: screen)
        let scrolled = desktop.tick(dt: 0.1, remoteSize: screen)
        #expect(scrolled.contains { if case .scroll = $0 { true } else { false } })
    }

    // MARK: - Requirement 9: No stuck input across every teardown path

    @Test func everyPressHasExactlyOneReleaseAcrossAllTeardownCases() {
        func holdMixedInputs(_ engine: inout ConsoleEngine) -> [InputIntent] {
            var events: [InputIntent] = []
            events += engine.setButton(.a, isDown: true, remoteSize: screen)       // Space key
            events += engine.setButton(.r2, isDown: true, remoteSize: screen)      // Left mouse button
            events += engine.setStick(.left, raw: StickVector(x: 0.9, y: 0.9), remoteSize: screen) // W + D
            return events
        }

        // 1. Mode closes
        do {
            var engine = ConsoleEngine(profile: .preset(.wasdMouse), isEnabled: true)
            var log = holdMixedInputs(&engine)
            log += engine.setEnabled(false)
            assertBalancedKeys(log)
            #expect(!engine.hasHeldInput)
            #expect(engine.heldMouseButtons.isEmpty)
        }

        // 2. Preset changes
        do {
            var engine = ConsoleEngine(profile: .preset(.wasdMouse), isEnabled: true)
            var log = holdMixedInputs(&engine)
            log += engine.setProfile(.preset(.desktop))
            assertBalancedKeys(log)
            #expect(!engine.hasHeldInput)
        }

        // 3–6. Controller disconnects / session disconnects or reconnects / background / focus loss -> releaseAll()
        for _ in 0..<4 {
            var engine = ConsoleEngine(profile: .preset(.wasdMouse), isEnabled: true)
            var log = holdMixedInputs(&engine)
            let releases = engine.releaseAll()
            log += releases
            assertBalancedKeys(log)
            #expect(!engine.hasHeldInput)
            #expect(engine.releaseAll().isEmpty, "releaseAll must be idempotent")
        }

        // 7. View-only turned on: releases everything and ignores further input
        do {
            var engine = ConsoleEngine(profile: .preset(.wasdMouse), isEnabled: true)
            var log = holdMixedInputs(&engine)
            log += engine.setEnabled(false)
            assertBalancedKeys(log)
            #expect(engine.setButton(.x, isDown: true, remoteSize: screen).isEmpty)
            #expect(engine.setStick(.left, raw: StickVector(x: 1, y: 0), remoteSize: screen).isEmpty)
            #expect(engine.applyLookDelta(dx: 10, dy: 10, remoteSize: screen).isEmpty)
            #expect(engine.tick(dt: 0.05, remoteSize: screen).isEmpty)
        }
    }

    private struct MockSpace: RemoteCoordinateSpace {
        var remoteSize: CGSize
        var pointsPerRemotePixel: Double = 1.0
        func remotePixel(forView point: CGPoint, clamped: Bool) -> (x: Int, y: Int)? {
            (Int(point.x), Int(point.y))
        }
    }

    // MARK: - Requirement 4: External held mouse button while pointing

    @Test func externalMouseButtonCombinesWithPointerMovementAndReleasesCleanly() {
        let space = MockSpace(remoteSize: screen)
        var mapper = TouchMapper(policy: TouchPolicy(mode: .directTouch))

        let down = mapper.externalButtonDown(.left, in: space)
        #expect(down == [.pointer(at: RemotePoint(x: 400, y: 300), buttons: .left, modifiers: nil)])

        let move = mapper.handle(.pan(location: CGPoint(x: 200, y: 150), translation: .zero, .changed), in: space, isZoomed: false)
        #expect(move.intents == [.pointer(at: RemotePoint(x: 200, y: 150), buttons: .left, modifiers: nil)])

        let up = mapper.externalButtonUp(.left)
        #expect(up == [.pointer(at: RemotePoint(x: 200, y: 150), buttons: [], modifiers: nil)])

        // Release all clears a held external button too.
        _ = mapper.externalButtonDown(.right, in: space)
        let released = mapper.releaseAll()
        #expect(released == [.pointer(at: RemotePoint(x: 200, y: 150), buttons: [], modifiers: nil)])
        #expect(mapper.externalButtons.isEmpty)
    }
}

/// The console and the finger share one Mac pointer.
@Suite("Console and touch pointer")
struct ConsolePointerTests {
    private struct Screen: RemoteCoordinateSpace {
        var remoteSize = CGSize(width: 1920, height: 1080)
        var pointsPerRemotePixel = 1.0
        func remotePixel(forView point: CGPoint, clamped: Bool) -> (x: Int, y: Int)? { (Int(point.x), Int(point.y)) }
    }

    @Test func touchContinuesWhereTheConsoleLeftThePointer() {
        var mapper = TouchMapper(policy: TouchPolicy(mode: .trackpad), initialPointer: (10, 10))
        mapper.pointerMoved(to: RemotePoint(x: 500.7, y: 400.2), buttons: [], in: Screen())
        #expect(mapper.pointer == (500, 400))
        mapper.pointerMoved(to: RemotePoint(x: 1e300, y: -5), buttons: [], in: Screen())
        #expect(mapper.pointer == (1919, 0))
        mapper.pointerMoved(to: RemotePoint(x: .nan, y: 5), buttons: [], in: Screen())
        #expect(mapper.pointer == (1919, 0))
    }

    @Test func aFingerCarriesTheButtonTheConsoleHolds() {
        var mapper = TouchMapper(policy: TouchPolicy(mode: .directTouch), initialPointer: (10, 10))
        mapper.pointerMoved(to: RemotePoint(x: 50, y: 50), buttons: .left, in: Screen())
        #expect(mapper.handle(.hover(CGPoint(x: 80, y: 90)), in: Screen(), isZoomed: false).intents
            == [.pointer(at: RemotePoint(x: 80, y: 90), buttons: .left, modifiers: nil)])
        mapper.pointerMoved(to: RemotePoint(x: 80, y: 90), buttons: [], in: Screen())
        #expect(mapper.releaseAll().isEmpty)
    }

    /// Syncing back the whole pixel must not eat the fraction, or a slow stick would never move the pointer.
    @Test func aSlowStickStillMoves() {
        var engine = ConsoleEngine(profile: .preset(.wasdMouse), isEnabled: true)
        let size = CGSize(width: 1920, height: 1080)
        engine.syncPointer(RemotePoint(x: 100, y: 100))
        for _ in 0..<10 {
            _ = engine.applyLookDelta(dx: 0.2, dy: 0, remoteSize: size)
            engine.syncPointer(RemotePoint(x: engine.pointer.x.rounded(.down), y: engine.pointer.y.rounded(.down)))
        }
        #expect(engine.pointer.x > 102)
        engine.syncPointer(RemotePoint(x: 700, y: 300))
        #expect(engine.pointer == RemotePoint(x: 700, y: 300))
    }
}
