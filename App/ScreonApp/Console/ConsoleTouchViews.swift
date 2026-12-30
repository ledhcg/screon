import DesignKit
import InputKit
import SwiftUI
import UIKit

/// Multi-touch button touch area: tracks its own `UITouch` so many buttons and sticks can be held simultaneously.
struct ConsoleButtonTouchArea: UIViewRepresentable {
    let label: String
    let value: String
    let identifier: String
    let isPressed: Bool
    let onDown: () -> Void
    let onUp: () -> Void

    func makeUIView(context: Context) -> ConsoleTouchButtonView { ConsoleTouchButtonView() }

    func updateUIView(_ view: ConsoleTouchButtonView, context: Context) {
        view.onDown = onDown
        view.onUp = onUp
        view.accessibilityLabel = label
        view.accessibilityValue = value
        view.accessibilityIdentifier = identifier
        var traits: UIAccessibilityTraits = .button
        if isPressed { traits.insert(.selected) }
        view.accessibilityTraits = traits
    }
}

final class ConsoleTouchButtonView: UIControl {
    var onDown: (() -> Void)?
    var onUp: (() -> Void)?
    private var activeTouch: UITouch?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isAccessibilityElement = true
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard activeTouch == nil, let touch = touches.first else { return }
        activeTouch = touch
        MainActor.assumeIsolated { Haptics.tap() }
        onDown?()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let active = activeTouch, touches.contains(active) { releaseTouch() }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let active = activeTouch, touches.contains(active) { releaseTouch() }
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil { releaseTouch() }
    }

    override func accessibilityActivate() -> Bool {
        onDown?()
        onUp?()
        return true
    }

    private func releaseTouch() {
        guard activeTouch != nil else { return }
        activeTouch = nil
        onUp?()
    }
}

/// Multi-touch analog thumbstick touch area: tracks one touch and reports normalized `StickVector` (`y` up positive).
struct ConsoleStickTouchArea: UIViewRepresentable {
    let label: String
    let identifier: String
    let onChange: (StickVector) -> Void

    func makeUIView(context: Context) -> ConsoleTouchStickView { ConsoleTouchStickView() }

    func updateUIView(_ view: ConsoleTouchStickView, context: Context) {
        view.onChange = onChange
        view.accessibilityLabel = label
        view.accessibilityIdentifier = identifier
    }
}

final class ConsoleTouchStickView: UIView {
    var onChange: ((StickVector) -> Void)?
    private var activeTouch: UITouch?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isAccessibilityElement = true
        accessibilityTraits = .allowsDirectInteraction
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard activeTouch == nil, let touch = touches.first else { return }
        activeTouch = touch
        MainActor.assumeIsolated { Haptics.tap() }
        report(touch)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let active = activeTouch, touches.contains(active) else { return }
        report(active)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let active = activeTouch, touches.contains(active) { resetTouch() }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let active = activeTouch, touches.contains(active) { resetTouch() }
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil { resetTouch() }
    }

    private func report(_ touch: UITouch) {
        let radius = max(min(bounds.width, bounds.height) * 0.42, 1)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let point = touch.location(in: self)
        var dx = Double((point.x - center.x) / radius)
        var dy = Double((center.y - point.y) / radius) // up is positive
        let mag = hypot(dx, dy)
        if mag > 1.0 {
            dx /= mag
            dy /= mag
        }
        onChange?(StickVector(x: dx, y: dy))
    }

    private func resetTouch() {
        guard activeTouch != nil else { return }
        activeTouch = nil
        onChange?(.zero)
    }
}

/// Multi-touch look pad: reports incremental `(dx, dy)` drag deltas in screen points.
struct ConsoleLookPadTouchArea: UIViewRepresentable {
    let label: String
    let identifier: String
    let onDelta: (Double, Double) -> Void
    let onActiveChange: (Bool) -> Void

    func makeUIView(context: Context) -> ConsoleTouchLookPadView { ConsoleTouchLookPadView() }

    func updateUIView(_ view: ConsoleTouchLookPadView, context: Context) {
        view.onDelta = onDelta
        view.onActiveChange = onActiveChange
        view.accessibilityLabel = label
        view.accessibilityIdentifier = identifier
    }
}

final class ConsoleTouchLookPadView: UIView {
    var onDelta: ((Double, Double) -> Void)?
    var onActiveChange: ((Bool) -> Void)?
    private var activeTouch: UITouch?
    private var lastLocation: CGPoint = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isAccessibilityElement = true
        accessibilityTraits = .allowsDirectInteraction
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard activeTouch == nil, let touch = touches.first else { return }
        activeTouch = touch
        lastLocation = touch.location(in: self)
        onActiveChange?(true)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let active = activeTouch, touches.contains(active) else { return }
        let next = active.location(in: self)
        let dx = Double(next.x - lastLocation.x)
        let dy = Double(next.y - lastLocation.y)
        lastLocation = next
        onDelta?(dx, dy)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let active = activeTouch, touches.contains(active) { endTouch() }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let active = activeTouch, touches.contains(active) { endTouch() }
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil { endTouch() }
    }

    private func endTouch() {
        guard activeTouch != nil else { return }
        activeTouch = nil
        onActiveChange?(false)
    }
}

/// Multi-touch 4/8-way D-pad touch area.
struct ConsoleDPadTouchArea: UIViewRepresentable {
    let label: String
    let identifier: String
    let onDirections: (Bool, Bool, Bool, Bool) -> Void

    func makeUIView(context: Context) -> ConsoleTouchDPadView { ConsoleTouchDPadView() }

    func updateUIView(_ view: ConsoleTouchDPadView, context: Context) {
        view.onDirections = onDirections
        view.accessibilityLabel = label
        view.accessibilityIdentifier = identifier
    }
}

final class ConsoleTouchDPadView: UIView {
    var onDirections: ((Bool, Bool, Bool, Bool) -> Void)?
    private var activeTouch: UITouch?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isAccessibilityElement = true
        accessibilityTraits = .allowsDirectInteraction
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard activeTouch == nil, let touch = touches.first else { return }
        activeTouch = touch
        MainActor.assumeIsolated { Haptics.tap() }
        report(touch)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let active = activeTouch, touches.contains(active) else { return }
        report(active)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let active = activeTouch, touches.contains(active) { clearTouch() }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let active = activeTouch, touches.contains(active) { clearTouch() }
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil { clearTouch() }
    }

    private func report(_ touch: UITouch) {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = max(min(bounds.width, bounds.height) * 0.5, 1)
        let point = touch.location(in: self)
        let dx = Double((point.x - center.x) / radius)
        let dy = Double((center.y - point.y) / radius)
        let dead = 0.22
        guard hypot(dx, dy) >= dead else {
            onDirections?(false, false, false, false)
            return
        }
        onDirections?(dy >= 0.35, dy <= -0.35, dx <= -0.35, dx >= 0.35)
    }

    private func clearTouch() {
        guard activeTouch != nil else { return }
        activeTouch = nil
        onDirections?(false, false, false, false)
    }
}
