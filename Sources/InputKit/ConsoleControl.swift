import Foundation

/// Normalized 2D stick position: `x` in `-1...1` (right positive), `y` in `-1...1` (up positive).
public struct StickVector: Sendable, Equatable, Hashable, Codable {
    public var x: Double
    public var y: Double

    public static let zero = StickVector(x: 0, y: 0)

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// Physical or on-screen console buttons.
public enum ConsoleButton: String, Sendable, Equatable, Hashable, CaseIterable, Codable {
    case a, b, x, y
    case dpadUp, dpadDown, dpadLeft, dpadRight
    case l1, r1, l2, r2
    case l3, r3
    case menu, options

    public var shortLabel: String {
        switch self {
        case .a: "A"
        case .b: "B"
        case .x: "X"
        case .y: "Y"
        case .dpadUp: "↑"
        case .dpadDown: "↓"
        case .dpadLeft: "←"
        case .dpadRight: "→"
        case .l1: "L1"
        case .r1: "R1"
        case .l2: "L2"
        case .r2: "R2"
        case .l3: "L3"
        case .r3: "R3"
        case .menu: "Menu"
        case .options: "Opt"
        }
    }
}

public enum ConsoleStick: String, Sendable, Equatable, Hashable, CaseIterable, Codable {
    case left, right
}

/// What a single console button or stick direction sends to the remote Mac.
public enum ConsoleAction: Sendable, Equatable, Hashable, Codable {
    case none
    case key(keysym: UInt32, macKeyCode: UInt16?, label: String)
    case mouseButton(PointerButtons)

    public var displayLabel: String {
        switch self {
        case .none: "—"
        case .key(_, _, let label): label
        case .mouseButton(let buttons):
            if buttons.contains(.left) { "LMB" }
            else if buttons.contains(.right) { "RMB" }
            else if buttons.contains(.middle) { "MMB" }
            else { "—" }
        }
    }

    // MARK: Common key actions

    public static let keyW = ConsoleAction.key(keysym: 0x0077, macKeyCode: 13, label: "W")
    public static let keyA = ConsoleAction.key(keysym: 0x0061, macKeyCode: 0, label: "A")
    public static let keyS = ConsoleAction.key(keysym: 0x0073, macKeyCode: 1, label: "S")
    public static let keyD = ConsoleAction.key(keysym: 0x0064, macKeyCode: 2, label: "D")
    public static let keyQ = ConsoleAction.key(keysym: 0x0071, macKeyCode: 12, label: "Q")
    public static let keyE = ConsoleAction.key(keysym: 0x0065, macKeyCode: 14, label: "E")
    public static let keyR = ConsoleAction.key(keysym: 0x0072, macKeyCode: 15, label: "R")
    public static let keyF = ConsoleAction.key(keysym: 0x0066, macKeyCode: 3, label: "F")
    public static let keyC = ConsoleAction.key(keysym: 0x0063, macKeyCode: 8, label: "C")
    public static let keyV = ConsoleAction.key(keysym: 0x0076, macKeyCode: 9, label: "V")
    public static let keyZ = ConsoleAction.key(keysym: 0x007A, macKeyCode: 6, label: "Z")
    public static let keyX = ConsoleAction.key(keysym: 0x0078, macKeyCode: 7, label: "X")
    public static let space = ConsoleAction.key(keysym: 0x0020, macKeyCode: 49, label: "Space")
    public static let returnKey = ConsoleAction.key(keysym: 0xFF0D, macKeyCode: 36, label: "Return")
    public static let backspace = ConsoleAction.key(keysym: 0xFF08, macKeyCode: 51, label: "Delete")
    public static let escape = ConsoleAction.key(keysym: VirtualKey.escape.keysym, macKeyCode: VirtualKey.escape.macKeyCode, label: "Esc")
    public static let tab = ConsoleAction.key(keysym: VirtualKey.tab.keysym, macKeyCode: VirtualKey.tab.macKeyCode, label: "Tab")
    public static let arrowUp = ConsoleAction.key(keysym: VirtualKey.up.keysym, macKeyCode: VirtualKey.up.macKeyCode, label: "↑")
    public static let arrowDown = ConsoleAction.key(keysym: VirtualKey.down.keysym, macKeyCode: VirtualKey.down.macKeyCode, label: "↓")
    public static let arrowLeft = ConsoleAction.key(keysym: VirtualKey.left.keysym, macKeyCode: VirtualKey.left.macKeyCode, label: "←")
    public static let arrowRight = ConsoleAction.key(keysym: VirtualKey.right.keysym, macKeyCode: VirtualKey.right.macKeyCode, label: "→")
    public static let shift = ConsoleAction.key(keysym: StickyModifier.shift.keysym, macKeyCode: StickyModifier.shift.macKeyCode, label: "⇧")
    public static let control = ConsoleAction.key(keysym: StickyModifier.control.keysym, macKeyCode: StickyModifier.control.macKeyCode, label: "⌃")
    public static let option = ConsoleAction.key(keysym: StickyModifier.option.keysym, macKeyCode: StickyModifier.option.macKeyCode, label: "⌥")
    public static let command = ConsoleAction.key(keysym: StickyModifier.command.keysym, macKeyCode: StickyModifier.command.macKeyCode, label: "⌘")
    public static let leftClick = ConsoleAction.mouseButton(.left)
    public static let rightClick = ConsoleAction.mouseButton(.right)
    public static let middleClick = ConsoleAction.mouseButton(.middle)

    /// Choices offered in the remapping UI.
    public static let remappableOptions: [ConsoleAction] = [
        .none,
        .leftClick, .rightClick, .middleClick,
        .space, .returnKey, .escape, .tab, .backspace,
        .keyW, .keyA, .keyS, .keyD,
        .keyQ, .keyE, .keyR, .keyF, .keyC, .keyV, .keyZ, .keyX,
        .arrowUp, .arrowDown, .arrowLeft, .arrowRight,
        .shift, .control, .option, .command,
    ]

    /// Validates an untrusted action loaded from disk.
    public func validated() -> ConsoleAction {
        switch self {
        case .none:
            return .none
        case .key(let keysym, let macKeyCode, let label):
            guard keysym != 0, keysym <= 0x0110_FFFF else { return .none }
            let trimmed = String(label.trimmingCharacters(in: .whitespacesAndNewlines).prefix(12))
            let safeLabel = trimmed.isEmpty ? "Key" : trimmed
            return .key(keysym: keysym, macKeyCode: macKeyCode, label: safeLabel)
        case .mouseButton(let buttons):
            let allowed = buttons.intersection([.left, .middle, .right])
            return allowed.isEmpty ? .none : .mouseButton(allowed)
        }
    }
}

extension PointerButtons: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(rawValue: try container.decode(UInt8.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// How an analog stick maps to remote input.
public enum StickBinding: Sendable, Equatable, Hashable, Codable {
    case none
    case keys(up: ConsoleAction, down: ConsoleAction, left: ConsoleAction, right: ConsoleAction)
    case pointer
    case scroll

    public static let wasd = StickBinding.keys(up: .keyW, down: .keyS, left: .keyA, right: .keyD)
    public static let arrows = StickBinding.keys(up: .arrowUp, down: .arrowDown, left: .arrowLeft, right: .arrowRight)

    public func validated() -> StickBinding {
        switch self {
        case .none, .pointer, .scroll:
            return self
        case .keys(let up, let down, let left, let right):
            return .keys(up: up.validated(), down: down.validated(), left: left.validated(), right: right.validated())
        }
    }
}

/// Whether the right thumb zone is an analog stick or a direct touch look pad.
public enum RightPadMode: String, Sendable, Equatable, Hashable, CaseIterable, Codable {
    case stick
    case lookPad
}

/// Built-in console presets.
public enum ConsolePreset: String, Sendable, Equatable, Hashable, CaseIterable, Codable {
    case wasdMouse
    case arrows
    case desktop
}

/// Placement and sizing of on-screen console controls.
public struct ConsoleLayoutSettings: Sendable, Equatable, Hashable, Codable {
    public static let scaleRange = 0.75...1.35
    public static let horizontalInsetRange = 0.0...120.0
    public static let verticalOffsetRange = -80.0...120.0

    public var scale: Double
    public var horizontalInset: Double
    public var verticalOffset: Double
    public var isLeftHanded: Bool
    public var rightPadMode: RightPadMode

    public static let `default` = ConsoleLayoutSettings(
        scale: 1.0, horizontalInset: 20.0, verticalOffset: 20.0, isLeftHanded: false, rightPadMode: .stick
    )

    public init(scale: Double = 1.0, horizontalInset: Double = 20.0, verticalOffset: Double = 20.0,
                isLeftHanded: Bool = false, rightPadMode: RightPadMode = .stick) {
        self.scale = scale
        self.horizontalInset = horizontalInset
        self.verticalOffset = verticalOffset
        self.isLeftHanded = isLeftHanded
        self.rightPadMode = rightPadMode
    }

    public func validated() -> ConsoleLayoutSettings {
        ConsoleLayoutSettings(
            scale: Self.clamp(scale, to: Self.scaleRange, fallback: Self.default.scale),
            horizontalInset: Self.clamp(horizontalInset, to: Self.horizontalInsetRange, fallback: Self.default.horizontalInset),
            verticalOffset: Self.clamp(verticalOffset, to: Self.verticalOffsetRange, fallback: Self.default.verticalOffset),
            isLeftHanded: isLeftHanded,
            rightPadMode: rightPadMode
        )
    }

    static func clamp(_ value: Double, to range: ClosedRange<Double>, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}

/// Complete console configuration: bindings, stick tuning, and layout.
public struct ConsoleProfile: Sendable, Equatable, Hashable, Codable {
    public static let deadZoneRange = 0.05...0.45
    public static let sensitivityRange = 0.25...3.0
    public static let curveRange = 1.0...3.0
    /// Hard cap on stored JSON size before decoding (untrusted persistence).
    public static let maxEncodedBytes = 32_768

    public var preset: ConsolePreset
    public var leftStick: StickBinding
    public var rightStick: StickBinding
    public var buttons: [ConsoleButton: ConsoleAction]
    public var deadZone: Double
    public var sensitivity: Double
    public var responseCurve: Double
    public var layout: ConsoleLayoutSettings

    public init(
        preset: ConsolePreset,
        leftStick: StickBinding,
        rightStick: StickBinding,
        buttons: [ConsoleButton: ConsoleAction],
        deadZone: Double = 0.15,
        sensitivity: Double = 1.0,
        responseCurve: Double = 1.6,
        layout: ConsoleLayoutSettings = .default
    ) {
        self.preset = preset
        self.leftStick = leftStick
        self.rightStick = rightStick
        self.buttons = buttons
        self.deadZone = deadZone
        self.sensitivity = sensitivity
        self.responseCurve = responseCurve
        self.layout = layout
    }

    public func action(for button: ConsoleButton) -> ConsoleAction {
        buttons[button] ?? .none
    }

    public static func preset(_ preset: ConsolePreset) -> ConsoleProfile {
        let dpadArrows: [ConsoleButton: ConsoleAction] = [
            .dpadUp: .arrowUp, .dpadDown: .arrowDown, .dpadLeft: .arrowLeft, .dpadRight: .arrowRight,
        ]
        switch preset {
        case .wasdMouse:
            var buttons: [ConsoleButton: ConsoleAction] = [
                .a: .space, .b: .keyC, .x: .keyR, .y: .keyE,
                .l1: .keyQ, .r1: .keyF,
                .l2: .rightClick, .r2: .leftClick,
                .l3: .shift, .r3: .keyV,
                .menu: .escape, .options: .tab,
            ]
            buttons.merge(dpadArrows) { _, new in new }
            return ConsoleProfile(preset: .wasdMouse, leftStick: .wasd, rightStick: .pointer, buttons: buttons)

        case .arrows:
            var buttons: [ConsoleButton: ConsoleAction] = [
                .a: .space, .b: .keyX, .x: .keyZ, .y: .keyC,
                .l1: .shift, .r1: .returnKey,
                .l2: .keyA, .r2: .keyS,
                .l3: .shift, .r3: .space,
                .menu: .escape, .options: .tab,
            ]
            buttons.merge(dpadArrows) { _, new in new }
            return ConsoleProfile(preset: .arrows, leftStick: .arrows, rightStick: .pointer, buttons: buttons)

        case .desktop:
            var buttons: [ConsoleButton: ConsoleAction] = [
                .a: .leftClick, .b: .rightClick, .x: .returnKey, .y: .backspace,
                .l1: .command, .r1: .shift,
                .l2: .control, .r2: .option,
                .l3: .leftClick, .r3: .rightClick,
                .menu: .escape, .options: .tab,
            ]
            buttons.merge(dpadArrows) { _, new in new }
            return ConsoleProfile(preset: .desktop, leftStick: .pointer, rightStick: .scroll, buttons: buttons)
        }
    }

    /// Bounds every numeric parameter and sanitizes every binding. Missing buttons inherit from the preset.
    public func validated() -> ConsoleProfile {
        let defaults = Self.preset(preset)
        var cleanButtons: [ConsoleButton: ConsoleAction] = [:]
        for button in ConsoleButton.allCases {
            if let existing = buttons[button] {
                cleanButtons[button] = existing.validated()
            } else {
                cleanButtons[button] = defaults.buttons[button] ?? ConsoleAction.none
            }
        }
        return ConsoleProfile(
            preset: preset,
            leftStick: leftStick.validated(),
            rightStick: rightStick.validated(),
            buttons: cleanButtons,
            deadZone: ConsoleLayoutSettings.clamp(deadZone, to: Self.deadZoneRange, fallback: 0.15),
            sensitivity: ConsoleLayoutSettings.clamp(sensitivity, to: Self.sensitivityRange, fallback: 1.0),
            responseCurve: ConsoleLayoutSettings.clamp(responseCurve, to: Self.curveRange, fallback: 1.6),
            layout: layout.validated()
        )
    }

    /// Decodes saved JSON as untrusted data: enforces a size cap, validates all fields, and falls back to `.wasdMouse` on error.
    public static func decodeUntrusted(_ data: Data) -> ConsoleProfile {
        guard !data.isEmpty, data.count <= maxEncodedBytes else { return .preset(.wasdMouse) }
        guard let decoded = try? JSONDecoder().decode(ConsoleProfile.self, from: data) else {
            return .preset(.wasdMouse)
        }
        return decoded.validated()
    }

    public func encoded() -> Data? {
        try? JSONEncoder().encode(validated())
    }
}
