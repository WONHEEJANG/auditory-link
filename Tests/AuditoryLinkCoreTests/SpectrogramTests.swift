import XCTest
@testable import AuditoryLinkCore

final class SpectrogramTests: XCTestCase {
    func testFFTFindsSineBin() {
        let n = 1024
        let freq = 1000.0
        let sampleRate = 48000.0
        var input = [Double](repeating: 0, count: n)
        for i in 0..<n {
            input[i] = sin(2.0 * Double.pi * freq * Double(i) / sampleRate)
        }
        let mags = Radix2FFT.magnitudes(input)
        XCTAssertEqual(mags.count, n / 2)
        var maxIndex = 0
        for i in 1..<mags.count where mags[i] > mags[maxIndex] { maxIndex = i }
        let expected = Int((freq * Double(n) / sampleRate).rounded())
        XCTAssertEqual(maxIndex, expected)
    }

    func testRenderedPNGHasExpectedSizeAndSignature() {
        let frames = 24000 // 500 ms
        var l = [Float](repeating: 0, count: frames)
        for i in 0..<frames {
            l[i] = Float(sin(2.0 * Double.pi * 1000.0 * Double(i) / 48000.0)) * 0.5
        }
        let r = l
        let png = SpectrogramRenderer.renderPNG(left: l, right: r)
        XCTAssertGreaterThan(png.count, 3000, "PNG should contain real data")
        XCTAssertLessThan(png.count, 500_000, "PNG should stay small enough for MCP image content (~1.33x base64)")
        let dims = pngDimensions(png)
        XCTAssertEqual(dims?.width, 1024)
        XCTAssertEqual(dims?.height, 256)
    }

    func testDeterministicOutput() {
        let frames = 12000
        let (l, r) = makeSineChunk(frames: frames, startFrame: 0, frequency: 440, leftAmp: 0.7, rightAmp: 0.7)
        let a = SpectrogramRenderer.renderPNG(left: l, right: r)
        let b = SpectrogramRenderer.renderPNG(left: l, right: r)
        XCTAssertEqual(a, b)
    }

    func testSilenceRendersValidPNG() {
        let frames = 12000
        let zeros = [Float](repeating: 0, count: frames)
        let png = SpectrogramRenderer.renderPNG(left: zeros, right: zeros)
        let dims = pngDimensions(png)
        XCTAssertEqual(dims?.width, 1024)
        XCTAssertEqual(dims?.height, 256)
        XCTAssertGreaterThan(png.count, 1000)
    }

    func testEightSecondRangeRenders() {
        let frames = 384000
        var l = [Float](repeating: 0, count: frames)
        for i in 0..<frames {
            l[i] = Float(sin(2.0 * Double.pi * 220.0 * Double(i) / 48000.0)) * 0.4
        }
        let png = SpectrogramRenderer.renderPNG(left: l, right: l)
        XCTAssertLessThan(png.count, 800_000)
        XCTAssertEqual(pngDimensions(png)?.width, 1024)
    }
}
