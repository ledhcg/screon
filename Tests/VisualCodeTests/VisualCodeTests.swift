import Foundation
import Testing
@testable import VisualCode

private func payload(_ length: Int, seed: UInt8 = 7) -> Data {
    Data((0..<length).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ Int(seed)) })
}

@Suite("Visual code: layout and frames")
struct VisualCodeFrameTests {
    @Test func dataCellsFillExactlyOneFrame() {
        #expect(VisualCodeLayout.dataCells.count == VisualCodeLayout.frameBytes * 8)
        #expect(VisualCodeLayout.payloadCapacity == 84)
    }

    @Test(arguments: [1, 83, 84, 85, 168, 250, 1344])
    func aPayloadSurvivesEncodingAndParsing(length: Int) throws {
        let data = payload(length)
        let frames = try VisualCodeEncoder.frames(for: data, sessionTag: 0xA5)
        #expect(frames.count == VisualCodeEncoder.frameCount(forPayloadOfLength: length))
        var assembler = VisualCodeAssembler(confirmations: 1)
        var result: Data?
        for matrix in frames {
            let frame = try #require(VisualCodeEncoder.parse(matrix))
            #expect(frame.sessionTag == 0xA5)
            if let done = assembler.add(frame) { result = done }
        }
        #expect(result == data)
    }

    /// A real pairing link (a `.local` name, a LAN address, a Tailscale address, keys, expiry) must not need many frames, or the code
    /// takes long to read: three or four frames, each held a third of a second, are read within a couple of seconds.
    @Test func aRealisticPairingLinkNeedsFewFrames() throws {
        let link = "screon-pair:v1;h=Cuongs-Mac-mini.local,192.168.100.123,100.105.163.26;p=51234;"
            + "k=\(String(repeating: "A", count: 43));s=\(String(repeating: "B", count: 22));n=\(String(repeating: "C", count: 22));e=1792265470"
        #expect(VisualCodeEncoder.frameCount(forPayloadOfLength: link.utf8.count) <= 4)
    }

    @Test func emptyAndOversizedPayloadsAreRefused() {
        #expect(throws: VisualCodeError.emptyPayload) { try VisualCodeEncoder.frames(for: Data(), sessionTag: 0) }
        #expect(throws: VisualCodeError.payloadTooLarge) { try VisualCodeEncoder.frames(for: payload(VisualCodeEncoder.maxPayload + 1), sessionTag: 0) }
    }

    @Test func aFlippedCellFailsTheChecksum() throws {
        var matrix = try VisualCodeEncoder.frames(for: payload(40), sessionTag: 1)[0]
        let cell = VisualCodeLayout.dataCells[100]
        matrix[cell.row, cell.column] ^= 1
        #expect(VisualCodeEncoder.parse(matrix) == nil)
    }

    @Test func framesThatThisEncoderCouldNotHaveMadeAreRefused() {
        func parse(_ edit: (inout [UInt8]) -> Void) -> VisualCodeFrame? {
            var bytes = [UInt8](repeating: 0, count: VisualCodeLayout.frameBytes)
            bytes[0] = 0x11  // version 1, two frames
            bytes[3] = 3
            edit(&bytes)
            let crcAt = bytes.count - 2
            let crc = CRC16.checksum(bytes[0..<crcAt])
            bytes[crcAt] = UInt8(crc >> 8)
            bytes[crcAt + 1] = UInt8(crc & 0xFF)
            FrameMask.apply(&bytes)
            return VisualCodeEncoder.parse(maskedBytes: bytes)
        }
        #expect(parse { _ in } == nil)  // not the last frame, yet not full
        #expect(parse { $0[1] = 0x00; $0[3] = 84 } != nil)  // a full first frame is fine
        #expect(parse { $0[0] = 0x21; $0[3] = 84 } == nil)  // version 2
        #expect(parse { $0[1] = 0x20; $0[3] = 84 } == nil)  // index 2 of 2
        #expect(parse { $0[1] = 0x01; $0[3] = 84 } == nil)  // reserved bits set
        #expect(parse { $0[1] = 0x10; $0[3] = 85 } == nil)  // longer than a frame holds
        #expect(parse { $0[1] = 0x10; $0[3] = 0 } == nil)  // empty
    }
}

@Suite("Visual code: assembling")
struct VisualCodeAssemblerTests {
    private func frames(_ data: Data, tag: UInt8) throws -> [VisualCodeFrame] {
        try VisualCodeEncoder.frames(for: data, sessionTag: tag).map { try #require(VisualCodeEncoder.parse($0)) }
    }

    @Test func framesInAnyOrderGiveTheMessageOnceEachWasReadTwice() throws {
        let data = payload(200)
        let parts = try frames(data, tag: 9)
        var assembler = VisualCodeAssembler(confirmations: 2)
        for part in parts.reversed() { #expect(assembler.add(part) == nil) }
        #expect(assembler.progress?.received == 0)
        var result: Data?
        for part in parts.reversed() { if let done = assembler.add(part) { result = done } }
        #expect(result == data)
        #expect(assembler.progress == nil)
    }

    @Test func aNewCodeDropsWhatWasGathered() throws {
        var assembler = VisualCodeAssembler(confirmations: 1)
        let old = try frames(payload(200, seed: 1), tag: 1)
        _ = assembler.add(old[0])
        #expect(assembler.progress?.received == 1)
        let fresh = payload(200, seed: 2)
        var result: Data?
        for part in try frames(fresh, tag: 2) { if let done = assembler.add(part) { result = done } }
        #expect(result == fresh)
    }

    @Test func aFrameThatChangesUnderTheSameTagStartsAgain() throws {
        var assembler = VisualCodeAssembler(confirmations: 1)
        let first = try frames(payload(200, seed: 1), tag: 5)
        let second = try frames(payload(200, seed: 2), tag: 5)
        _ = assembler.add(first[0])
        _ = assembler.add(second[0])
        #expect(assembler.progress?.received == 1)
        var result: Data?
        for part in second.dropFirst() { if let done = assembler.add(part) { result = done } }
        #expect(result == payload(200, seed: 2))
    }
}

@Suite("Visual code: reading pictures")
struct VisualCodeDecoderTests {
    private let data = Data("screon-pair:v1;h=mac.local,10.0.0.2;p=7361;k=AAAA;s=BBBB;n=CCCC;e=1".utf8)

    private func roundTrip(_ options: Rasterizer.Options) throws -> Data? {
        let matrices = try VisualCodeEncoder.frames(for: data, sessionTag: 0x3C)
        var assembler = VisualCodeAssembler(confirmations: 1)
        var result: Data?
        for matrix in matrices {
            guard let frame = VisualCodeDecoder.decode(Rasterizer.render(matrix, options)) else { return nil }
            if let done = assembler.add(frame) { result = done }
        }
        return result
    }

    @Test(arguments: [6.0, 9.0, 14.0]) func aCleanPictureIsRead(cell: Double) throws {
        #expect(try roundTrip(Rasterizer.upright(cell: cell)) == data)
    }

    @Test(arguments: [1, 2, 3]) func theCodeMayBeTurned(quarters: Int) throws {
        #expect(try roundTrip(Rasterizer.turned(cell: 10, quarters: quarters)) == data)
    }

    @Test func blurAndNoiseAreTolerated() throws {
        #expect(try roundTrip(Rasterizer.upright(cell: 10, noise: 28, blur: true)) == data)
    }

    @Test func unevenLightingIsTolerated() throws {
        var options = Rasterizer.upright(cell: 10, noise: 10)
        options.gradient = true
        #expect(try roundTrip(options) == data)
    }

    @Test func aTiltedCodeIsRead() throws {
        // A trapezoid: the far edge is 12 % shorter and the picture is turned slightly.
        let cell = 11.0, n = Double(VisualCodeLayout.size) * cell
        var options = Rasterizer.upright(cell: cell)
        options.width = Int(n * 1.3)
        options.height = Int(n * 1.3)
        let inset = n * 0.06
        options.corners = [(40, 50), (40 + n, 50 + 14), (40 + inset, 50 + n), (40 + n - inset, 50 + n + 14 - inset)]
        #expect(try roundTrip(options) == data)
    }

    @Test func aPictureWithoutACodeGivesNothing() {
        let blank = LumaImage(width: 320, height: 240, pixels: [UInt8](repeating: 128, count: 320 * 240))!
        #expect(VisualCodeDecoder.decode(blank) == nil)
        let black = LumaImage(width: 320, height: 240, pixels: [UInt8](repeating: 0, count: 320 * 240))!
        #expect(VisualCodeDecoder.decode(black) == nil)
    }
}

/// The picture comes from a camera pointed at whatever is there: it must never crash the decoder or give a frame.
@Suite("Visual code: hostile input")
struct VisualCodeHostileTests {
    @Test func invalidPicturesAreNotCreated() {
        #expect(LumaImage(width: 0, height: 10, pixels: []) == nil)
        #expect(LumaImage(width: 10, height: 10, pixels: [0]) == nil)
        #expect(LumaImage(width: 5000, height: 5000, pixels: []) == nil)
        #expect(LumaImage(width: -1, height: 4, pixels: [0, 0, 0, 0]) == nil)
    }

    @Test func randomNoiseGivesNoFrame() {
        var state: UInt64 = 99
        for round in 0..<40 {
            let side = 64 + round * 8
            let pixels = (0..<(side * side)).map { _ -> UInt8 in
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return UInt8(truncatingIfNeeded: state >> 40)
            }
            #expect(VisualCodeDecoder.decode(LumaImage(width: side, height: side, pixels: pixels)!) == nil)
        }
    }

    @Test func tinyAndThinPicturesAreSafe() {
        for (w, h) in [(1, 1), (1, 500), (500, 1), (3, 3), (31, 31)] {
            let image = LumaImage(width: w, height: h, pixels: (0..<(w * h)).map { UInt8($0 % 251) })!
            #expect(VisualCodeDecoder.decode(image) == nil)
        }
    }

    @Test func finderPatternsWithoutDataGiveNothing() throws {
        // Only the three finders and the alignment pattern: a real-looking code with no payload must fail the checksum, not crash.
        let matrix = VisualCodeEncoder.matrix(for: [UInt8](repeating: 0, count: VisualCodeLayout.frameBytes))
        let image = Rasterizer.render(matrix, Rasterizer.upright(cell: 10))
        #expect(VisualCodeDecoder.decode(image) == nil)
    }

    /// A transform fitted to a hostile picture can map cells to infinity, NaN or numbers beyond `Int`: reading must refuse, not trap.
    @Test func extremeTransformsAreRefusedNotTrapped() {
        let image = LumaImage(width: 64, height: 64, pixels: [UInt8](repeating: 100, count: 64 * 64))!
        let extremes: [[Double]] = [
            [1e300, 0, 1e300, 0, 1e300, 1e300, 0, 0],
            [.infinity, 0, 0, 0, 1, 0, 0, 0],
            [.nan, 0, 0, 0, 1, 0, 0, 0],
            [1, 0, 0, 0, 1, 0, 1e-12, 1e-12],
            [1e19, 0, 1e19, 0, 1e19, 1e19, 0, 0],
            [0, 0, -0.5, 0, 0, -0.5, 0, 0],  // every sample lands at -0.5, which rounds to -1
            [0, 0, 63.4999, 0, 0, 63.4999, 0, 0],
        ]
        for transform in extremes {
            #expect(VisualCodeDecoder.read(image, geometry: .init(transform: transform, module: 8)) == nil)
        }
    }

    @Test func aPictureCutThroughTheCodeIsSafe() throws {
        let matrix = try VisualCodeEncoder.frames(for: Data("hello".utf8), sessionTag: 4)[0]
        let full = Rasterizer.render(matrix, Rasterizer.upright(cell: 10))
        for fraction in [0.3, 0.6, 0.85] {
            let width = Int(Double(full.width) * fraction)
            var pixels: [UInt8] = []
            for y in 0..<full.height { pixels.append(contentsOf: full.pixels[(y * full.width)..<(y * full.width + width)]) }
            _ = VisualCodeDecoder.decode(LumaImage(width: width, height: full.height, pixels: pixels)!)  // must return, whatever it finds
        }
    }
}

/// Many random views of the same frame, as a hand holding an iPad would make them: any angle, some tilt, some blur and noise.
@Suite("Visual code: random views")
struct VisualCodeRandomViewTests {
    @Test func mostRandomViewsAreRead() throws {
        let matrix = try VisualCodeEncoder.frames(for: Data("screon-pair:v1;h=mac.local;p=7361".utf8), sessionTag: 0x42)[0]
        var state: UInt64 = 2024
        func random(_ range: ClosedRange<Double>) -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return range.lowerBound + Double(state >> 33) / Double(1 << 31) * (range.upperBound - range.lowerBound)
        }
        let trials = 40
        var read = 0
        for _ in 0..<trials {
            let cell = random(7...13)
            let side = Double(VisualCodeLayout.size) * cell
            let angle = random(0...(2 * .pi))
            let tilt = random(-0.10...0.10)  // perspective: how much one edge is shorter than the other
            let size = side * 1.7
            let centre = (size / 2, size / 2)
            let base: [(Double, Double)] = [(-0.5, -0.5), (0.5, -0.5), (-0.5, 0.5), (0.5, 0.5)]
            let corners = base.map { (bx, by) -> (Double, Double) in
                let scale = 1 + tilt * by  // the lower edge is wider or narrower
                let x = bx * side * scale, y = by * side
                return (centre.0 + x * cos(angle) - y * sin(angle), centre.1 + x * sin(angle) + y * cos(angle))
            }
            var options = Rasterizer.Options(corners: corners, width: Int(size), height: Int(size))
            options.blur = random(0...1) > 0.5
            options.noise = Int(random(0...25))
            options.gradient = random(0...1) > 0.5
            options.seed = UInt64(random(1...1000))
            if let frame = VisualCodeDecoder.decode(Rasterizer.render(matrix, options)), frame.sessionTag == 0x42 { read += 1 }
        }
        #expect(Double(read) / Double(trials) >= 0.95, "read \(read) of \(trials)")
    }
}
