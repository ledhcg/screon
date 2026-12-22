import CoreGraphics
import Foundation
import Metal
import OpticalLink

/// Draws a halo code on the GPU: a few thousand soft, additive dots.
///
/// All motion and all data come from `OpticalLink` (`SphereParticleField`, `HaloTransmitter`), so there is one definition of what a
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
    private var fieldSeed: UInt32 = 0
    private var transmitter: HaloTransmitter?
    private var levels = HaloLevels()
    private let restingLevels = HaloLevels()

    /// The message on show, if any. Without one the halo idles: same particles, no data.
    public var message: PairingMessage? { transmitter?.message }

    /// A dot is a Gaussian whose standard deviation is the sprite radius, plus a faint wide glow. The quad reaches 3.2 radii.
    /// Colours are written as-is to a non-sRGB target, so the screen shows exactly the values the scanner was designed around.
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
        float core = exp(-d2 * 5.12);
        float glow = (0.035 + 0.12 * smoothstep(0.45, 1.4, max(in.color.g, in.color.r))) * exp(-d2 * 1.6) * saturate(1.0 - d2);
        float light = core + glow;
        float3 color = in.color * light;
        // Cover what is behind only as far as the dot shines: a dot that has gone dark must not leave a black speck on a lit background.
        return float4(color, max3(color.r, color.g, color.b));
    }
    """

    public init(device: MTLDevice, colorPixelFormat: MTLPixelFormat = .bgra8Unorm) throws {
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

        field = SphereParticleField(seed: 0)
        let length = field.spriteCount * MemoryLayout<HaloSprite>.stride
        buffers = try (0..<3).map { _ in
            guard let buffer = device.makeBuffer(length: length, options: .storageModeShared)
            else { throw RendererError.noBuffer }
            return buffer
        }
    }

    /// Changes what the halo shows. Each message gets its own particle field, seeded from the message's public rendezvous name.
    ///
    /// - Parameter transmitting: false draws the same orb without its data, for the device that has just read it.
    public func show(_ message: PairingMessage?, transmitting: Bool = true) {
        let sent = transmitting ? message : nil
        if sent != transmitter?.message { transmitter = sent.map(HaloTransmitter.init(message:)) }
        // Every field has the same number of sprites, so the buffer never needs to grow.
        let seed = message?.styleSeed ?? 0
        guard seed != fieldSeed else { return }
        fieldSeed = seed
        field = SphereParticleField(seed: seed)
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

        if let transmitter {
            transmitter.levels(at: time, into: &levels)
        } else {
            levels = restingLevels
        }
        // Never overwrite vertices still owned by the GPU. Drop a late frame
        // without blocking the main actor or slowing the symbol clock.
        let slot = available[nextBuffer]
        guard slot.wait(timeout: .now()) == .success else { return nil }
        let spriteBuffer = buffers[nextBuffer]
        nextBuffer = (nextBuffer + 1) % buffers.count
        let sprites = UnsafeMutableBufferPointer(
            start: spriteBuffer.contents().bindMemory(to: HaloSprite.self, capacity: field.spriteCount), count: field.spriteCount
        )
        field.write(levels: levels, appearance: appearance, transmitting: transmitter != nil, into: sprites)

        // The reference globe occupies three quarters of the shorter side.
        let radiusInPixels = Float(min(size.width, size.height)) * 0.375 / SphereParticleField.radius
        var uniforms = Uniforms(
            scale: SIMD2(radiusInPixels / Float(size.width / 2), radiusInPixels / Float(size.height / 2)),
            minRadius: 0.75 / radiusInPixels,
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
