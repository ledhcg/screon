import MetalKit
import OpticalLink
import QuartzCore
import SwiftUI

/// Where a pairing stands, as far as the halo's behaviour goes.
public enum HaloPhase: Sendable, Equatable {
    /// Showing a code and waiting for a scanner.
    case waiting
    /// A scanner has read the code and the handshake is under way: the bands pull in, the core spins up.
    case engaged
    /// Paired: the data fades out and the core gathers.
    case completed
}

/// The Metal view behind `HaloView`. Draws continuously while it is in a window.
@MainActor
public final class HaloMetalView: MTKView, MTKViewDelegate {
    public var phase: HaloPhase = .waiting
    /// Honour Reduce Motion: particles stop drifting, the data keeps cross-fading (that part is function, not decoration).
    public var reduceMotion = false

    private var renderer: HaloRenderer?
    private var lastTick: CFTimeInterval?
    private var motionTime = 0.0
    private var tighten: Float = 0
    private var completion: Float = 0

    public init() {
        let device = MTLCreateSystemDefaultDevice()
        super.init(frame: .zero, device: device)
        if let device { renderer = try? HaloRenderer(device: device, colorPixelFormat: .bgra8Unorm) }
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        framebufferOnly = true
        preferredFramesPerSecond = 60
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

    public func show(_ message: PairingMessage?) {
        renderer?.show(message)
    }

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
        completion += ((phase == .completed ? 1 : 0) - completion) * Float(1 - exp(-delta * 3))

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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(message: PairingMessage?, phase: HaloPhase = .waiting) {
        self.message = message
        self.phase = phase
    }

    public var body: some View {
        Representable(message: message, phase: phase, reduceMotion: reduceMotion)
            .aspectRatio(1, contentMode: .fit)
            .accessibilityHidden(true) // the surrounding screen describes what to do; the particles themselves say nothing
    }

    #if canImport(UIKit)
    private struct Representable: UIViewRepresentable {
        let message: PairingMessage?
        let phase: HaloPhase
        let reduceMotion: Bool

        func makeUIView(context: Context) -> HaloMetalView { HaloMetalView() }

        func updateUIView(_ view: HaloMetalView, context: Context) {
            view.show(message)
            view.phase = phase
            view.reduceMotion = reduceMotion
        }
    }
    #else
    private struct Representable: NSViewRepresentable {
        let message: PairingMessage?
        let phase: HaloPhase
        let reduceMotion: Bool

        func makeNSView(context: Context) -> HaloMetalView { HaloMetalView() }

        func updateNSView(_ view: HaloMetalView, context: Context) {
            view.show(message)
            view.phase = phase
            view.reduceMotion = reduceMotion
        }
    }
    #endif
}
