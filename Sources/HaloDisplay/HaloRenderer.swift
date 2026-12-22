import CoreGraphics
import Foundation
import Metal
import OpticalLink

/// Draws a halo code on the GPU: a few thousand soft, additive dots.
///
/// All motion and all data come from `OpticalLink` (`SphereParticleField`, `VeilTransmitter`), so there is one definition of what a
/// halo looks like and the scanner's tests exercise exactly that. Each frame writes the sprites straight into a shared GPU buffer
/// and issues one instanced draw; nothing is allocated per frame.
///
/// No UIKit or AppKit dependency: it renders into any render pass, which is how the tests read its output back and scan it.
@MainActor
public final class HaloRenderer {
    public enum RendererError: Error, Equatable {
        case noCommandQueue
        case noBuffer
        case shader(String)
        case pipeline(String)
    }

    private struct Uniforms {
        var scale: SIMD2<Float>
        var minRadius: Float
        var gain: Float
    }

    public let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let pipelineState: MTLRenderPipelineState
    private let buffers: [MTLBuffer]
    private let available = (0..<3).map { _ in DispatchSemaphore(value: 1) }
    private var nextBuffer = 0
    private var field: SphereParticleField
    /// Seconds a change of colours takes. The stars stay where they are; only their colour travels.
    static let recolouring = 2.4
    private var palette: OrbPalette?
    private var colors = OrbPalette.glacierGold.colors
    private var colorsBefore = OrbPalette.glacierGold.colors
    private var recolouredAt: Double?
    private var transmitter: VeilTransmitter?
    private var signal = VeilSignal()
    /// Symbol time at which the message on show first appeared.
    private var shownSince: Double?

    /// The message on show, if any. Without one the halo idles: same particles, no data.
    public var message: PairingMessage? { transmitter?.message }

    /// A dot is a Gaussian whose standard deviation is the sprite radius and nothing around it, so stars stay crisp.
    /// The quad reaches 3.2 radii.
    /// Colours are linear light on an sRGB target: overlapping stars then add up as light does, which the hidden signal counts on.
    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct Sprite {
        float2 position;
        float radius;
        float alpha;
        float3 color;
    };

    struct Uniforms {
        float2 scale;
        float minRadius;
        float gain;
    };

    struct VertexOut {
        float4 position [[position]];
        float2 local;
        float3 color;
    };

    vertex VertexOut haloVertex(uint vertexID [[vertex_id]], uint instanceID [[instance_id]],
                                const device Sprite *sprites [[buffer(0)]], constant Uniforms &uniforms [[buffer(1)]]) {
        float2 corners[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
        Sprite sprite = sprites[instanceID];
        // On a small or low-density view a dot would fall below a pixel and shimmer. Widen it and dim it by the same area,
        // so every cell still emits the same total light.
        float radius = max(sprite.radius, uniforms.minRadius);
        float keep = (sprite.radius * sprite.radius) / (radius * radius);
        float2 point = sprite.position + corners[vertexID] * radius * 3.2;
        VertexOut out;
        out.position = float4(point.x * uniforms.scale.x, -point.y * uniforms.scale.y, 0, 1);
        out.local = corners[vertexID];
        out.color = sprite.color * (sprite.alpha * keep * uniforms.gain);
        return out;
    }

    fragment float4 haloFragment(VertexOut in [[stage_in]]) {
        float d2 = dot(in.local, in.local);
        float light = exp(-d2 * 5.12);
        float3 color = in.color * light;
        // Cover what is behind only as far as the dot shines: a dot that has gone dark must not leave a black speck on a lit background.
        // Colour is linear light and the target encodes it; coverage is not encoded, so do it here.
        return float4(color, pow(saturate(max3(color.r, color.g, color.b)), 1.0 / 2.2));
    }
    """

    public init(device: MTLDevice, colorPixelFormat: MTLPixelFormat = .bgra8Unorm_srgb) throws {
        self.device = device
        guard let queue = device.makeCommandQueue() else { throw RendererError.noCommandQueue }
        commandQueue = queue

        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: Self.shaderSource, options: nil)
        } catch {
            throw RendererError.shader("\(error)")
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "haloVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "haloFragment")
        guard let attachment = descriptor.colorAttachments[0] else { throw RendererError.pipeline("no colour attachment") }
        attachment.pixelFormat = colorPixelFormat
        // Light adds up: where swarms overlap the halo gets brighter, never muddier.
        attachment.isBlendingEnabled = true
        attachment.sourceRGBBlendFactor = .one
        attachment.destinationRGBBlendFactor = .one
        attachment.sourceAlphaBlendFactor = .one
        attachment.destinationAlphaBlendFactor = .one
        do {
            pipelineState = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            throw RendererError.pipeline("\(error)")
        }

        field = SphereParticleField()
        let length = field.spriteCount * MemoryLayout<HaloSprite>.stride
        buffers = try (0..<3).map { _ in
            guard let buffer = device.makeBuffer(length: length, options: .storageModeShared)
            else { throw RendererError.noBuffer }
            return buffer
        }
    }

    /// Changes what the orb shows. The globe itself stays the same; a message brings its own colours.
    ///
    /// - Parameters:
    ///   - transmitting: false draws the same orb without its data, for the device that has just read it.
    ///   - resting: the colours to wear while there is no message.
    public func show(_ message: PairingMessage?, transmitting: Bool = true, resting: OrbPalette = .glacierGold) {
        let sent = transmitting ? message : nil
        if sent != transmitter?.message {
            transmitter = sent.map(VeilTransmitter.init(message:))
            shownSince = nil
        }
        let next = message?.palette ?? resting
        guard next != palette else { return }
        colorsBefore = colors
        // The very first colours are simply there.
        recolouredAt = palette == nil ? -.infinity : nil
        palette = next
        if recolouredAt != nil { colors = next.colors }
    }

    /// The colours at `time`: smootherstep from the last palette to the one on show.
    private func recolour(at time: Double) {
        guard let palette else { return }
        let start = recolouredAt ?? time
        recolouredAt = start
        let t = Float(min(1, max(0, (time - start) / Self.recolouring)))
        colors = colorsBefore.mixed(with: palette.colors, t * t * t * (t * (6 * t - 15) + 10))
    }

    /// Encodes one frame into `pass`.
    ///
    /// - Parameters:
    ///   - size: the target's size in pixels.
    ///   - time: seconds on the symbol clock. It must keep running even when motion is reduced: the data depends on it.
    ///   - appearance: motion and state, independent of the symbol clock.
    /// - Returns: the command buffer, not yet committed, so the caller can present a drawable or wait for completion.
    public func draw(into pass: MTLRenderPassDescriptor, size: CGSize, time: Double, appearance: HaloAppearance) -> MTLCommandBuffer? {
        guard size.width >= 1, size.height >= 1, let commandBuffer = commandQueue.makeCommandBuffer() else { return nil }

        // Never overwrite vertices still owned by the GPU. Drop a late frame
        // without blocking the main actor or slowing the symbol clock.
        let slot = available[nextBuffer]
        guard slot.wait(timeout: .now()) == .success else { return nil }
        let spriteBuffer = buffers[nextBuffer]
        nextBuffer = (nextBuffer + 1) % buffers.count
        let sprites = UnsafeMutableBufferPointer(
            start: spriteBuffer.contents().bindMemory(to: HaloSprite.self, capacity: field.spriteCount), count: field.spriteCount
        )
        recolour(at: time)
        if let transmitter {
            let since = shownSince ?? time
            shownSince = since
            transmitter.signal(at: time, into: &signal)
            field.write(signal: signal, strength: VeilTransmitter.strength(age: time - since, palette: transmitter.message.palette), colors: colors, appearance: appearance, into: sprites)
        } else {
            field.write(signal: nil, colors: colors, appearance: appearance, into: sprites)
        }

        // The reference globe occupies three quarters of the shorter side.
        let radiusInPixels = Float(min(size.width, size.height)) * 0.375 / SphereParticleField.radius
        var uniforms = Uniforms(
            scale: SIMD2(radiusInPixels / Float(size.width / 2), radiusInPixels / Float(size.height / 2)),
            minRadius: 0.55 / radiusInPixels,
            gain: 1
        )
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { slot.signal(); return nil }
        commandBuffer.addCompletedHandler { _ in slot.signal() }
        encoder.setRenderPipelineState(pipelineState)
        encoder.setVertexBuffer(spriteBuffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: field.spriteCount)
        encoder.endEncoding()
        return commandBuffer
    }
}
