import CoreGraphics
import Foundation

/// Pure state machine translating console buttons, analog sticks, and look-pad gestures into protocol-neutral `InputIntent`s.
///
/// Guarantees:
/// - Real key down and key up (no auto-repeat).
/// - Reference-counted keysyms and mouse buttons so overlapping bindings emit one press and one matching release.
/// - `releaseAll()` releases every held key (in reverse press order) and mouse button, preventing stuck input on mode close,
///   preset change, controller disconnect, session disconnect/reconnect, backgrounding, focus loss, or view-only.
public struct ConsoleEngine: Sendable, Equatable {
    /// Base pointer speed at full stick deflection and sensitivity 1.0, in remote pixels per second.
    public static let basePointerSpeed = 900.0
    /// Base scroll speed at full stick deflection and sensitivity 1.0, in wheel lines per second.
    public static let baseScrollSpeed = 18.0
    /// Maximum `dt` accepted by `tick(dt:remoteSize:)` so pauses never cause huge pointer jumps.
    public static let maxTickDelta = 0.1

    public private(set) var profile: ConsoleProfile
    public private(set) var isEnabled: Bool
    public private(set) var pointer: RemotePoint
    private var hasPointer = false

    private var pressedButtons: Set<ConsoleButton> = []
    private var leftStickShaped = StickVector.zero
    private var rightStickShaped = StickVector.zero
    private var leftHysteresis = AxisHysteresis()
    private var rightHysteresis = AxisHysteresis()

    /// Active actions held by each source (buttons + stick directions), used for exact ref-counting.
    private var leftStickActiveActions: [ConsoleAction] = []
    private var rightStickActiveActions: [ConsoleAction] = []

    /// Keysyms currently down on the remote Mac, in press order, with reference counts.
    private var heldKeyOrder: [KeyStroke] = []
    private var keyRefCounts: [UInt32: Int] = [:]

    /// Mouse buttons currently down on the remote Mac, with reference counts per bit.
    private var buttonRefCounts: [UInt8: Int] = [:]
    public private(set) var heldMouseButtons: PointerButtons = []

    private var scrollRemainderX = 0.0
    private var scrollRemainderY = 0.0

    public init(profile: ConsoleProfile = .preset(.wasdMouse), isEnabled: Bool = false) {
        self.profile = profile.validated()
        self.isEnabled = isEnabled
        self.pointer = RemotePoint(x: 0, y: 0)
    }

    /// Number of distinct keysyms currently held down on the remote Mac.
    public var heldKeyCount: Int { heldKeyOrder.count }

    /// Whether any key or mouse button is currently held down.
    public var hasHeldInput: Bool { !heldKeyOrder.isEmpty || !heldMouseButtons.isEmpty }

    /// Syncs the pointer position when the user moves the cursor outside Console Mode. The same pixel changes nothing: slow movement lives in
    /// the fraction.
    public mutating func syncPointer(_ point: RemotePoint) {
        guard point.x.isFinite, point.y.isFinite else { return }
        if hasPointer, floor(pointer.x) == floor(point.x), floor(pointer.y) == floor(point.y) { return }
        pointer = point
        hasPointer = true
    }

    /// Enables or disables the engine. Turning off immediately releases every held input.
    public mutating func setEnabled(_ enabled: Bool) -> [InputIntent] {
        guard enabled != isEnabled else { return [] }
        if !enabled {
            isEnabled = false
            return releaseAll()
        }
        isEnabled = true
        return []
    }

    /// Changes the active profile. Always releases every held input first so no key from the old profile can stick.
    public mutating func setProfile(_ newProfile: ConsoleProfile) -> [InputIntent] {
        let releases = releaseAll()
        profile = newProfile.validated()
        return releases
    }

    /// Updates a digital button press or release.
    public mutating func setButton(_ button: ConsoleButton, isDown: Bool, remoteSize: CGSize) -> [InputIntent] {
        guard isEnabled else { return [] }
        ensurePointer(in: remoteSize)
        if isDown {
            guard pressedButtons.insert(button).inserted else { return [] }
            return engage(profile.action(for: button))
        } else {
            guard pressedButtons.remove(button) != nil else { return [] }
            return disengage(profile.action(for: button))
        }
    }

    /// Updates an analog stick position (`x` in `-1...1`, `y` in `-1...1` with up positive).
    public mutating func setStick(_ stick: ConsoleStick, raw: StickVector, remoteSize: CGSize) -> [InputIntent] {
        guard isEnabled else { return [] }
        ensurePointer(in: remoteSize)
        let shaped = StickProcessor.shape(raw, deadZone: profile.deadZone, curve: profile.responseCurve)
        let binding: StickBinding
        let axes: (x: Int, y: Int)
        let previousActions: [ConsoleAction]

        switch stick {
        case .left:
            leftStickShaped = shaped
            binding = profile.leftStick
            axes = leftHysteresis.update(shaped)
            previousActions = leftStickActiveActions
        case .right:
            rightStickShaped = shaped
            binding = profile.rightStick
            axes = rightHysteresis.update(shaped)
            previousActions = rightStickActiveActions
        }

        let newActions: [ConsoleAction]
        if case .keys(let up, let down, let left, let right) = binding {
            var actions: [ConsoleAction] = []
            if axes.y > 0 { actions.append(up) }
            else if axes.y < 0 { actions.append(down) }
            if axes.x < 0 { actions.append(left) }
            else if axes.x > 0 { actions.append(right) }
            newActions = actions
        } else {
            newActions = []
        }

        switch stick {
        case .left: leftStickActiveActions = newActions
        case .right: rightStickActiveActions = newActions
        }

        return transitionActions(from: previousActions, to: newActions)
    }

    /// Direct touch look-pad delta in screen points (`dx` right positive, `dy` down positive).
    public mutating func applyLookDelta(dx: Double, dy: Double, remoteSize: CGSize) -> [InputIntent] {
        guard isEnabled, dx.isFinite, dy.isFinite, remoteSize.width > 0, remoteSize.height > 0 else { return [] }
        ensurePointer(in: remoteSize)
        let scale = profile.sensitivity * 1.8
        let nextX = clamp(pointer.x + dx * scale, max: remoteSize.width - 1)
        let nextY = clamp(pointer.y + dy * scale, max: remoteSize.height - 1)
        guard nextX != pointer.x || nextY != pointer.y else { return [] }
        pointer = RemotePoint(x: nextX, y: nextY)
        return [.pointer(at: pointer, buttons: heldMouseButtons, modifiers: nil)]
    }

    /// Advances continuous stick bindings (pointer movement and scrolling) by `dt` seconds.
    public mutating func tick(dt: Double, remoteSize: CGSize) -> [InputIntent] {
        guard isEnabled, dt.isFinite, dt > 0, remoteSize.width > 0, remoteSize.height > 0 else { return [] }
        let step = min(dt, Self.maxTickDelta)
        ensurePointer(in: remoteSize)
        var intents: [InputIntent] = []

        intents += stepStick(leftStickShaped, binding: profile.leftStick, dt: step, remoteSize: remoteSize)
        intents += stepStick(rightStickShaped, binding: profile.rightStick, dt: step, remoteSize: remoteSize)
        return intents
    }

    /// Releases every held key (in reverse press order) and mouse button, and resets all stick/button tracking.
    /// Idempotent: calling a second time returns `[]`.
    public mutating func releaseAll() -> [InputIntent] {
        var intents: [InputIntent] = []

        for stroke in heldKeyOrder.reversed() {
            intents.append(.key(stroke.keysym, macKeyCode: stroke.macKeyCode, isDown: false))
        }
        heldKeyOrder.removeAll()
        keyRefCounts.removeAll()

        if !heldMouseButtons.isEmpty {
            heldMouseButtons = []
            buttonRefCounts.removeAll()
            intents.append(.pointer(at: pointer, buttons: [], modifiers: nil))
        } else {
            buttonRefCounts.removeAll()
        }

        pressedButtons.removeAll()
        leftStickShaped = .zero
        rightStickShaped = .zero
        leftHysteresis.reset()
        rightHysteresis.reset()
        leftStickActiveActions.removeAll()
        rightStickActiveActions.removeAll()
        scrollRemainderX = 0
        scrollRemainderY = 0

        return intents
    }

    // MARK: - Helpers

    private mutating func ensurePointer(in remoteSize: CGSize) {
        if !hasPointer, remoteSize.width > 0, remoteSize.height > 0 {
            pointer = RemotePoint(x: floor(remoteSize.width / 2), y: floor(remoteSize.height / 2))
            hasPointer = true
        }
    }

    private mutating func stepStick(_ vector: StickVector, binding: StickBinding, dt: Double, remoteSize: CGSize) -> [InputIntent] {
        guard vector != .zero else { return [] }
        switch binding {
        case .pointer:
            let speed = Self.basePointerSpeed * profile.sensitivity
            // Stick y > 0 is UP; screen y > 0 is DOWN.
            let nextX = clamp(pointer.x + vector.x * speed * dt, max: remoteSize.width - 1)
            let nextY = clamp(pointer.y - vector.y * speed * dt, max: remoteSize.height - 1)
            guard nextX != pointer.x || nextY != pointer.y else { return [] }
            pointer = RemotePoint(x: nextX, y: nextY)
            return [.pointer(at: pointer, buttons: heldMouseButtons, modifiers: nil)]

        case .scroll:
            let speed = Self.baseScrollSpeed * profile.sensitivity
            scrollRemainderX += vector.x * speed * dt
            scrollRemainderY += vector.y * speed * dt
            let linesX = scrollRemainderX.rounded(.towardZero)
            let linesY = scrollRemainderY.rounded(.towardZero)
            guard linesX != 0 || linesY != 0 else { return [] }
            scrollRemainderX -= linesX
            scrollRemainderY -= linesY
            return [.scroll(
                at: pointer, buttons: heldMouseButtons, dx: linesX, dy: linesY,
                phase: .none, momentumPhase: .none, isContinuous: false
            )]

        case .none, .keys:
            return []
        }
    }

    private mutating func transitionActions(from old: [ConsoleAction], to new: [ConsoleAction]) -> [InputIntent] {
        var intents: [InputIntent] = []
        // Release actions that are no longer active first, then press newly active ones.
        var remainingNew = new
        for action in old {
            if let idx = remainingNew.firstIndex(of: action) {
                remainingNew.remove(at: idx)
            } else {
                intents += disengage(action)
            }
        }
        for action in remainingNew {
            intents += engage(action)
        }
        return intents
    }

    private mutating func engage(_ action: ConsoleAction) -> [InputIntent] {
        switch action {
        case .none:
            return []
        case .key(let keysym, let macKeyCode, _):
            let count = keyRefCounts[keysym, default: 0]
            keyRefCounts[keysym] = count + 1
            guard count == 0 else { return [] }
            let stroke = KeyStroke(keysym: keysym, macKeyCode: macKeyCode, isDown: true)
            heldKeyOrder.append(stroke)
            return [.key(stroke)]
        case .mouseButton(let buttons):
            let previous = heldMouseButtons
            for bit in Self.mouseBits where buttons.contains(bit) {
                buttonRefCounts[bit.rawValue, default: 0] += 1
                heldMouseButtons.insert(bit)
            }
            guard heldMouseButtons != previous else { return [] }
            return [.pointer(at: pointer, buttons: heldMouseButtons, modifiers: nil)]
        }
    }

    private mutating func disengage(_ action: ConsoleAction) -> [InputIntent] {
        switch action {
        case .none:
            return []
        case .key(let keysym, _, _):
            guard let count = keyRefCounts[keysym], count > 0 else { return [] }
            if count > 1 {
                keyRefCounts[keysym] = count - 1
                return []
            }
            keyRefCounts.removeValue(forKey: keysym)
            if let index = heldKeyOrder.firstIndex(where: { $0.keysym == keysym }) {
                let stroke = heldKeyOrder.remove(at: index)
                return [.key(stroke.keysym, macKeyCode: stroke.macKeyCode, isDown: false)]
            }
            return []
        case .mouseButton(let buttons):
            let previous = heldMouseButtons
            for bit in Self.mouseBits where buttons.contains(bit) {
                guard let count = buttonRefCounts[bit.rawValue], count > 0 else { continue }
                if count > 1 {
                    buttonRefCounts[bit.rawValue] = count - 1
                } else {
                    buttonRefCounts.removeValue(forKey: bit.rawValue)
                    heldMouseButtons.remove(bit)
                }
            }
            guard heldMouseButtons != previous else { return [] }
            return [.pointer(at: pointer, buttons: heldMouseButtons, modifiers: nil)]
        }
    }

    private static let mouseBits: [PointerButtons] = [.left, .middle, .right]

    private func clamp(_ value: Double, max upper: Double) -> Double {
        guard upper > 0 else { return 0 }
        return min(max(value, 0), upper)
    }
}
