import MetalKit
import OpticalLink
import QuartzCore
import SwiftUI

/// Where a pairing stands, as far as the halo's behaviour goes.
public enum HaloPhase: Sendable, Equatable {
    /// Showing a code and waiting for a scanner.
    case waiting
    /// A scanner has read the code and the handshake is under way: gold highlights brighten.
    case engaged
    /// Paired: the optical signal stops and the orb turns into a check mark.
    case completed
}

/// The Metal view behind `HaloView`. Draws continuously while it is in a window.
@MainActor
public final class HaloMetalView: MTKView, MTKViewDelegate {
    public var phase: HaloPhase = .waiting {
        // The data stops with the very next frame, not once the animation gets going.
        didSet { if phase != oldValue { completion = phase == .completed ? .ulpOfOne : 0 } }
    }
    /// Honour Reduce Motion: particles stop drifting, the data keeps cross-fading (that part is function, not decoration).
    public var reduceMotion = false

    /// Off: one still frame, drawn again only when something changes. For an orb that is decoration.
    public var isAnimated = true { didSet { if isAnimated != oldValue { updatePause() } } }

    private var renderer: HaloRenderer?
    private var lastTick: CFTimeInterval?
    private var motionTime = 0.0
    private var tighten: Float = 0
    private var completion: Float = 0

    public init() {
        let device = MTLCreateSystemDefaultDevice()
        super.init(frame: .zero, device: device)
        if let device { renderer = try? HaloRenderer(device: device, colorPixelFormat: .bgra8Unorm_srgb) }
        colorPixelFormat = .bgra8Unorm_srgb
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        framebufferOnly = true
        preferredFramesPerSecond = ProcessInfo.processInfo.isLowPowerModeEnabled ? 30 : 60
        delegate = self
        #if canImport(UIKit)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        #else
        layer?.isOpaque = false
        #endif
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("HaloMetalView is created in code")
    }

    public func show(_ message: PairingMessage?, transmitting: Bool = true, resting: OrbPalette = .glacierGold) {
        // The code is gone once paired, but the particles that showed it are the ones that form the check mark.
        if message == nil, phase == .completed { return }
        renderer?.show(message, transmitting: transmitting, resting: resting)
        if !isAnimated { setNeedsDisplay(bounds) }
    }

    private func updatePause() {
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
        // Nobody sees a covered window: do not spend GPU time on it.
        let hidden = window.map { !$0.occlusionState.contains(.visible) } ?? false
        #else
        let hidden = false
        #endif
        enableSetNeedsDisplay = !isAnimated
        isPaused = !isAnimated || hidden
        if !isAnimated { setNeedsDisplay(bounds) }
    }

    #if canImport(AppKit) && !targetEnvironment(macCatalyst)
    private var occlusion: (any NSObjectProtocol)?

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let occlusion { NotificationCenter.default.removeObserver(occlusion) }
        occlusion = nil
        guard let window else { return }
        occlusion = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePause() }
        }
        updatePause()
    }
    #endif

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    public func draw(in view: MTKView) {
        guard let renderer, let pass = currentRenderPassDescriptor, let drawable = currentDrawable else { return }
        let now = CACurrentMediaTime()
        let delta = min(0.1, now - (lastTick ?? now))
        lastTick = now
        if !reduceMotion { motionTime += delta }
        // Ease towards the phase's targets so a state change reads as a gesture, not a cut.
        let rate = Float(1 - exp(-delta * 5))
        tighten += ((phase == .waiting ? 0 : 1) - tighten) * rate

        if phase == .completed {
            completion = reduceMotion ? 1 : min(1, completion + Float(delta / SphereParticleField.successDuration))
        }

        let appearance = HaloAppearance(motionTime: motionTime, tighten: tighten, completion: completion)
        guard let commandBuffer = renderer.draw(into: pass, size: drawableSize, time: now, appearance: appearance) else { return }
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}

/// A halo code. Give it the message to show, or nil for an idle halo that carries nothing.
public struct HaloView: View {
    private let message: PairingMessage?
    private let phase: HaloPhase
    private let transmitting: Bool
    private let animated: Bool
    private let resting: OrbPalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// - Parameter transmitting: false draws the message's orb without its data: what the scanning device shows after reading it.
    /// - Parameter animated: false draws a single still frame.
    /// - Parameter resting: the colours to wear while there is no message. A message brings its own.
    public init(
        message: PairingMessage?, phase: HaloPhase = .waiting, transmitting: Bool = true, animated: Bool = true, resting: OrbPalette = .glacierGold
    ) {
        self.resting = resting
        self.message = message
        self.phase = phase
        self.transmitting = transmitting
        self.animated = animated
    }

    public var body: some View {
        Representable(message: message, phase: phase, transmitting: transmitting, animated: animated, resting: resting, reduceMotion: reduceMotion)
            .aspectRatio(1, contentMode: .fit)
            .accessibilityHidden(true) // the surrounding screen describes what to do; the particles themselves say nothing
    }

    #if canImport(UIKit)
    private struct Representable: UIViewRepresentable {
        let message: PairingMessage?
        let phase: HaloPhase
        let transmitting: Bool
        let animated: Bool
        let resting: OrbPalette
        let reduceMotion: Bool

        func makeUIView(context: Context) -> HaloMetalView { HaloMetalView() }

        func updateUIView(_ view: HaloMetalView, context: Context) {
            view.phase = phase
            view.show(message, transmitting: transmitting, resting: resting)
            view.reduceMotion = reduceMotion
            view.isAnimated = animated
        }
    }
    #else
    private struct Representable: NSViewRepresentable {
        let message: PairingMessage?
        let phase: HaloPhase
        let transmitting: Bool
        let animated: Bool
        let resting: OrbPalette
        let reduceMotion: Bool

        func makeNSView(context: Context) -> HaloMetalView { HaloMetalView() }

        func updateNSView(_ view: HaloMetalView, context: Context) {
            view.phase = phase
            view.show(message, transmitting: transmitting, resting: resting)
            view.reduceMotion = reduceMotion
            view.isAnimated = animated
        }
    }
    #endif
}
