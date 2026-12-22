import CoreGraphics
import Foundation
import Metal
import OpticalLink
import Testing
import HaloDisplay

private let gpuTestsAvailable: Bool = MTLCreateSystemDefaultDevice() != nil && ProcessInfo.processInfo.environment["CI"] == nil

/// The real renderer feeding the real scanner: what the GPU draws must be what the decoder reads.
@MainActor
@Suite("Halo renderer read back by the scanner (real GPU)", .enabled(if: gpuTestsAvailable))
struct RendererScanTests {
    private func message(_ seed: UInt8) throws -> PairingMessage {
        try PairingMessage(
            role: .mac, secret: (0..<16).map { $0 &* 7 &+ seed }, rendezvous: [seed, 2, 3, 4],
            fingerprint: (0..<16).map { $0 &* 3 &+ seed }, commitment: (0..<16).map { 255 &- $0 &- seed }
        )
    }

    /// Renders `frames` images `1 / fps` apart and scans each. Returns the message read and how many images it took.
    private func scan(
        _ message: PairingMessage, size: Int, fps: Double = 20, frames: Int = 60,
        freezeMotion: Bool = false, appearance: HaloAppearance = HaloAppearance()
    ) throws -> (message: PairingMessage?, used: Int, everLocked: Bool) {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let renderer = try HaloRenderer(device: device)
        renderer.show(message)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: size, height: size, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let texture = try #require(device.makeTexture(descriptor: descriptor))
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store

        var scanner = HaloScanner()
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        var locked = false
        for frame in 0..<frames {
            let time = 0.41 + Double(frame) / fps
            var look = appearance
            look.motionTime = freezeMotion ? 0 : time
            let commands = try #require(renderer.draw(into: pass, size: CGSize(width: size, height: size), time: time, appearance: look))
            commands.commit()
            commands.waitUntilCompleted()
            texture.getBytes(&pixels, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
            let status = pixels.withUnsafeBytes { buffer in
                HaloImage(width: size, height: size, bytesPerRow: size * 4, pixels: buffer).map { scanner.process($0, time: time) }
            }
            locked = locked || status?.locked == true
            if let found = status?.message { return (found, frame + 1, locked) }
        }
        return (nil, frames, locked)
    }

    @Test func whatTheGPUDrawsIsWhatTheScannerReads() throws {
        let message = try message(1)
        let result = try scan(message, size: 512)
        #expect(result.message == message)
        #expect(result.used <= 40, "took \(result.used) images at 20 fps")
    }

    @Test func readsWithMotionFrozen() throws {
        let message = try message(7)
        #expect(try scan(message, size: 512, freezeMotion: true).message == message)
    }

    @Test func readsASmallHalo() throws {
        let message = try message(2)
        #expect(try scan(message, size: 280).message == message)
    }

    @Test func readsALargeHalo() throws {
        let message = try message(3)
        #expect(try scan(message, size: 1100, frames: 45).message == message)
    }

    @Test func staysReadableWhileEngaged() throws {
        let message = try message(4)
        #expect(try scan(message, size: 512, appearance: HaloAppearance(tighten: 1)).message == message)
    }

    @Test func aCompletedHaloNoLongerCarriesTheSecret() throws {
        let result = try scan(try message(5), size: 512, frames: 25, appearance: HaloAppearance(completion: 1))
        #expect(result.message == nil)
        #expect(!result.everLocked)
    }

    @Test func anIdleHaloCarriesNothing() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let renderer = try HaloRenderer(device: device)
        #expect(renderer.message == nil)
        renderer.show(try message(6))
        #expect(renderer.message != nil)
        renderer.show(nil)
        #expect(renderer.message == nil)
    }
}
