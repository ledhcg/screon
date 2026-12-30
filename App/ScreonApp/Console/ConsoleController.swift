import Foundation
import GameController
import InputKit
import Observation
import QuartzCore

/// Coordinates on-screen Console Mode and physical game controllers (Xbox, PlayStation, MFi) over a shared `ConsoleEngine`.
///
/// All emitted `InputIntent`s go through `onIntents` → `SessionController.sendUserInput`, so view-only and session safeguards apply.
@MainActor
@Observable
final class ConsoleController {
    static let profileKey = "consoleProfileV1"
    private static let triggerThreshold: Float = 0.25

    private(set) var isConsoleModeActive = false
    private(set) var profile: ConsoleProfile
    private(set) var physicalControllerName: String?

    /// Live visual state for on-screen controls.
    private(set) var pressedButtons: Set<ConsoleButton> = []
    private(set) var leftStickVisual = StickVector.zero
    private(set) var rightStickVisual = StickVector.zero
    private(set) var isLookPadActive = false

    @ObservationIgnored var onIntents: (([InputIntent]) -> Void)?
    @ObservationIgnored var remoteSizeProvider: (() -> CGSize)?
    @ObservationIgnored var pointerProvider: (() -> RemotePoint?)?

    @ObservationIgnored private var engine: ConsoleEngine
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var isViewOnly = false
    @ObservationIgnored private var displayLink: CADisplayLink?
    @ObservationIgnored private var lastTickTimestamp: CFTimeInterval?
    @ObservationIgnored private weak var attachedController: GCController?
    @ObservationIgnored private var connectTask: Task<Void, Never>?
    @ObservationIgnored private var disconnectTask: Task<Void, Never>?

    /// On-screen controls appear when Console Mode is on and no physical controller is connected.
    var showsOnScreenControls: Bool {
        isConsoleModeActive && physicalControllerName == nil && !isViewOnly
    }

    /// True whenever console mode or a physical controller is actively driving the engine.
    var isEngineActive: Bool {
        !isViewOnly && (isConsoleModeActive || physicalControllerName != nil)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let loaded = defaults.data(forKey: Self.profileKey).map(ConsoleProfile.decodeUntrusted) ?? .preset(.wasdMouse)
        self.profile = loaded
        self.engine = ConsoleEngine(profile: loaded, isEnabled: false)
        #if DEBUG
        let ignorePhysical = ProcessInfo.processInfo.environment["RFB_IGNORE_PHYSICAL_CONTROLLER"] == "1"
        #else
        let ignorePhysical = false
        #endif
        if !ignorePhysical {
            startObservingControllers()
            if let existing = GCController.controllers().first(where: { !$0.isSnapshot && $0.extendedGamepad != nil }) {
                attach(controller: existing)
            }
        }
    }

    deinit {
        connectTask?.cancel()
        disconnectTask?.cancel()
    }

    // MARK: - Lifecycle & Mode

    func setConsoleModeActive(_ active: Bool) {
        guard active != isConsoleModeActive else { return }
        if active, isViewOnly { return }
        isConsoleModeActive = active
        syncEngineActivation()
        if !active { clearVisualState() }
    }

    func toggleConsoleMode() {
        setConsoleModeActive(!isConsoleModeActive)
    }

    func setViewOnly(_ viewOnly: Bool) {
        guard viewOnly != isViewOnly else { return }
        isViewOnly = viewOnly
        if viewOnly {
            isConsoleModeActive = false
            clearVisualState()
        }
        syncEngineActivation()
    }

    /// Releases every held key and mouse button immediately (disconnect, reconnect, background, focus loss, controller disconnect).
    func releaseAll() {
        syncPointerFromScreenIfNeeded() // a held button is let go where the pointer is now
        emit(engine.releaseAll())
        clearVisualState()
    }

    // MARK: - Profile & Customization

    func selectPreset(_ preset: ConsolePreset) {
        var next = ConsoleProfile.preset(preset)
        next.layout = profile.layout
        next.deadZone = profile.deadZone
        next.sensitivity = profile.sensitivity
        next.responseCurve = profile.responseCurve
        applyProfile(next)
    }

    func resetCurrentPreset() {
        applyProfile(.preset(profile.preset))
    }

    func updateProfile(_ mutate: (inout ConsoleProfile) -> Void) {
        var next = profile
        mutate(&next)
        applyProfile(next)
    }

    private func applyProfile(_ next: ConsoleProfile) {
        let validated = next.validated()
        emit(engine.setProfile(validated))
        profile = validated
        clearVisualState()
        if let data = validated.encoded() {
            defaults.set(data, forKey: Self.profileKey)
        }
    }

    // MARK: - On-screen & Physical Input

    func setButton(_ button: ConsoleButton, isDown: Bool) {
        guard isEngineActive else { return }
        if isDown { pressedButtons.insert(button) } else { pressedButtons.remove(button) }
        syncPointerFromScreenIfNeeded()
        emit(engine.setButton(button, isDown: isDown, remoteSize: currentRemoteSize))
    }

    func setDPad(up: Bool, down: Bool, left: Bool, right: Bool) {
        setButton(.dpadUp, isDown: up)
        setButton(.dpadDown, isDown: down)
        setButton(.dpadLeft, isDown: left)
        setButton(.dpadRight, isDown: right)
    }

    func setStick(_ stick: ConsoleStick, raw: StickVector) {
        guard isEngineActive else { return }
        switch stick {
        case .left: leftStickVisual = raw
        case .right: rightStickVisual = raw
        }
        syncPointerFromScreenIfNeeded()
        emit(engine.setStick(stick, raw: raw, remoteSize: currentRemoteSize))
        if raw != .zero { startDisplayLink() }
    }

    func applyLookDelta(dx: Double, dy: Double) {
        guard isEngineActive else { return }
        syncPointerFromScreenIfNeeded()
        emit(engine.applyLookDelta(dx: dx, dy: dy, remoteSize: currentRemoteSize))
    }

    func setLookPadActive(_ active: Bool) {
        isLookPadActive = active
    }

    // MARK: - Tick loop (continuous stick pointer/scroll)

    private func syncEngineActivation() {
        let active = isEngineActive
        if active {
            syncPointerFromScreenIfNeeded()
            emit(engine.setEnabled(true))
        } else {
            stopDisplayLink()
            emit(engine.setEnabled(false))
        }
    }

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: ConsoleTickProxy(self), selector: #selector(ConsoleTickProxy.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        displayLink = link
        lastTickTimestamp = nil
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        lastTickTimestamp = nil
    }

    fileprivate func displayLinkTick(_ link: CADisplayLink) {
        // Only a stick that is held needs ticks: a controller lying on the table costs nothing.
        guard isEngineActive, leftStickVisual != .zero || rightStickVisual != .zero else {
            stopDisplayLink()
            return
        }
        syncPointerFromScreenIfNeeded()
        let dt = lastTickTimestamp.map { link.targetTimestamp - $0 } ?? link.duration
        lastTickTimestamp = link.targetTimestamp
        let intents = engine.tick(dt: dt, remoteSize: currentRemoteSize)
        if !intents.isEmpty { emit(intents) }
    }

    // MARK: - Physical GameController

    private func startObservingControllers() {
        connectTask = Task { @MainActor [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .GCControllerDidConnect) {
                guard let self else { return }
                self.reconcileConnectedControllers()
            }
        }
        disconnectTask = Task { @MainActor [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .GCControllerDidDisconnect) {
                guard let self else { return }
                self.reconcileConnectedControllers()
            }
        }
    }

    private func reconcileConnectedControllers() {
        let current = GCController.controllers().filter { !$0.isSnapshot && $0.extendedGamepad != nil }
        if let attached = attachedController, !current.contains(where: { $0 === attached }) {
            detach(controller: attached)
        }
        if attachedController == nil, let first = current.first {
            attach(controller: first)
        }
    }

    private func attach(controller: GCController) {
        guard let pad = controller.extendedGamepad else { return }
        attachedController = controller
        physicalControllerName = controller.vendorName ?? String(localized: "Game controller")

        // The handlers run on `handlerQueue`, the main queue unless changed. Handling each event right there keeps presses and releases in order.
        controller.handlerQueue = .main
        func bindButton(_ input: GCControllerButtonInput, to button: ConsoleButton) {
            input.pressedChangedHandler = { [weak self] _, _, pressed in
                MainActor.assumeIsolated { self?.setButton(button, isDown: pressed) }
            }
        }
        func bindTrigger(_ input: GCControllerButtonInput, to button: ConsoleButton) {
            input.valueChangedHandler = { [weak self] _, value, pressed in
                let isDown = pressed || value >= Self.triggerThreshold
                MainActor.assumeIsolated { self?.setButton(button, isDown: isDown) }
            }
        }

        bindButton(pad.buttonA, to: .a)
        bindButton(pad.buttonB, to: .b)
        bindButton(pad.buttonX, to: .x)
        bindButton(pad.buttonY, to: .y)
        bindButton(pad.leftShoulder, to: .l1)
        bindButton(pad.rightShoulder, to: .r1)
        bindTrigger(pad.leftTrigger, to: .l2)
        bindTrigger(pad.rightTrigger, to: .r2)
        if let l3 = pad.leftThumbstickButton { bindButton(l3, to: .l3) }
        if let r3 = pad.rightThumbstickButton { bindButton(r3, to: .r3) }
        bindButton(pad.buttonMenu, to: .menu)
        if let options = pad.buttonOptions { bindButton(options, to: .options) }

        pad.dpad.valueChangedHandler = { [weak self] dpad, _, _ in
            let up = dpad.up.isPressed
            let down = dpad.down.isPressed
            let left = dpad.left.isPressed
            let right = dpad.right.isPressed
            MainActor.assumeIsolated {
                self?.setDPad(up: up, down: down, left: left, right: right)
            }
        }
        pad.leftThumbstick.valueChangedHandler = { [weak self] _, x, y in
            let vector = StickVector(x: Double(x), y: Double(y))
            MainActor.assumeIsolated { self?.setStick(.left, raw: vector) }
        }
        pad.rightThumbstick.valueChangedHandler = { [weak self] _, x, y in
            let vector = StickVector(x: Double(x), y: Double(y))
            MainActor.assumeIsolated { self?.setStick(.right, raw: vector) }
        }

        syncEngineActivation()
    }

    private func detach(controller: GCController) {
        guard attachedController === controller else { return }
        attachedController = nil
        physicalControllerName = nil
        releaseAll()
        if let another = GCController.controllers().first(where: { $0 !== controller && $0.extendedGamepad != nil }) {
            attach(controller: another)
        } else {
            syncEngineActivation()
        }
    }

    // MARK: - Helpers

    private var currentRemoteSize: CGSize {
        let size = remoteSizeProvider?() ?? .zero
        return size.width > 0 && size.height > 0 ? size : CGSize(width: 800, height: 600)
    }

    private func syncPointerFromScreenIfNeeded() {
        if let point = pointerProvider?() { engine.syncPointer(point) }
    }

    private func clearVisualState() {
        pressedButtons.removeAll()
        leftStickVisual = .zero
        rightStickVisual = .zero
        isLookPadActive = false
    }

    private func emit(_ intents: [InputIntent]) {
        guard !intents.isEmpty else { return }
        onIntents?(intents)
    }
}

private final class ConsoleTickProxy: NSObject {
    private weak var controller: ConsoleController?

    init(_ controller: ConsoleController) {
        self.controller = controller
    }

    @MainActor @objc func tick(_ link: CADisplayLink) {
        guard let controller else {
            link.invalidate()
            return
        }
        controller.displayLinkTick(link)
    }
}
