import Foundation
import CoreGraphics
import CoreText
import ImageIO

/// Small iterative radix-2 FFT (pure Swift; no Accelerate dependency).
public enum Radix2FFT {
    /// Returns magnitudes for bins 0..<n/2 of a real input of length n (power of two).
    public static func magnitudes(_ input: [Double]) -> [Double] {
        let n = input.count
        guard n >= 2, n & (n - 1) == 0 else { return [] }
        var re = input
        var im = [Double](repeating: 0, count: n)

        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 {
                j ^= bit
                bit >>= 1
            }
            j ^= bit
            if i < j {
                re.swapAt(i, j)
                im.swapAt(i, j)
            }
        }

        var len = 2
        while len <= n {
            let angle = -2.0 * Double.pi / Double(len)
            let wRe = cos(angle)
            let wIm = sin(angle)
            var i = 0
            while i < n {
                var curRe = 1.0
                var curIm = 0.0
                let half = len / 2
                for k in 0..<half {
                    let uRe = re[i + k]
                    let uIm = im[i + k]
                    let tRe = re[i + k + half]
                    let tIm = im[i + k + half]
                    let vRe = tRe * curRe - tIm * curIm
                    let vIm = tRe * curIm + tIm * curRe
                    re[i + k] = uRe + vRe
                    im[i + k] = uIm + vIm
                    re[i + k + half] = uRe - vRe
                    im[i + k + half] = uIm - vIm
                    let nextRe = curRe * wRe - curIm * wIm
                    curIm = curRe * wIm + curIm * wRe
                    curRe = nextRe
                }
                i += len
            }
            len <<= 1
        }

        var out = [Double](repeating: 0, count: n / 2)
        for k in 0..<(n / 2) {
            out[k] = sqrt(re[k] * re[k] + im[k] * im[k])
        }
        return out
    }
}

/// Renders a 1024x256 log-frequency spectrogram PNG (30 Hz - 24 kHz, -96..0 dBFS) from a range.
/// Exists so MCP clients that cannot take an `audio` content block can still "see" a range (vision).
public enum SpectrogramRenderer {
    public static let width = 1024
    public static let height = 256
    public static let fftSize = 1024
    public static let minHz = 30.0
    public static let maxHz = 24000.0
    public static let minDb = -96.0
    public static let maxDb = 0.0
    public static let leftMargin = 46
    public static let rightMargin = 6
    public static let bottomMargin = 18
    public static let topMargin = 6
    public static var plotWidth: Int { width - leftMargin - rightMargin }
    public static var plotHeight: Int { height - bottomMargin - topMargin }

    private static let colorStops: [(Double, Double, Double, Double)] = [
        (0.00, 8, 8, 14),
        (0.22, 28, 18, 86),
        (0.46, 18, 104, 168),
        (0.68, 56, 196, 150),
        (0.84, 238, 206, 72),
        (1.00, 255, 255, 255),
    ]

    private static func color(for v: Double) -> (UInt8, UInt8, UInt8) {
        let clamped = max(0.0, min(1.0, v))
        var i = 0
        while i + 1 < colorStops.count && clamped > colorStops[i + 1].0 { i += 1 }
        let a = colorStops[i]
        let b = colorStops[min(i + 1, colorStops.count - 1)]
        let span = max(1e-9, b.0 - a.0)
        let t = max(0.0, min(1.0, (clamped - a.0) / span))
        let r = a.1 + (b.1 - a.1) * t
        let g = a.2 + (b.2 - a.2) * t
        let bl = a.3 + (b.3 - a.3) * t
        return (UInt8(max(0, min(255, r.rounded()))), UInt8(max(0, min(255, g.rounded()))), UInt8(max(0, min(255, bl.rounded()))))
    }

    /// Returns PNG bytes, or empty Data on failure.
    public static func renderPNG(left: [Float], right: [Float], sampleRate: Int = ALSampleRate) -> Data {
        let frames = min(left.count, right.count)
        let plotW = plotWidth
        let plotH = plotHeight
        let nfft = fftSize
        let half = nfft / 2

        var mono = [Double](repeating: 0, count: frames)
        for i in 0..<frames {
            mono[i] = 0.5 * (Double(left[i]) + Double(right[i]))
        }

        var hann = [Double](repeating: 0, count: nfft)
        var windowSum = 0.0
        for i in 0..<nfft {
            let w = 0.5 - 0.5 * cos(2.0 * Double.pi * Double(i) / Double(nfft))
            hann[i] = w
            windowSum += w
        }
        let norm = max(1e-9, windowSum / 2.0)

        // Pre-compute the FFT bin window for each output row (log frequency axis, low at bottom).
        let logRatio = log(maxHz / minHz)
        var rowLowBin = [Int](repeating: 1, count: plotH)
        var rowHighBin = [Int](repeating: 1, count: plotH)
        for b in 0..<plotH {
            let fLo = minHz * exp(logRatio * Double(b) / Double(plotH))
            let fHi = minHz * exp(logRatio * Double(b + 1) / Double(plotH))
            var kLo = Int(floor(fLo * Double(nfft) / Double(sampleRate)))
            var kHi = Int(ceil(fHi * Double(nfft) / Double(sampleRate))) - 1
            kLo = max(1, min(half - 1, kLo))
            kHi = max(kLo, min(half - 1, kHi))
            rowLowBin[b] = kLo
            rowHighBin[b] = kHi
        }

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<(width * height) {
            pixels[i * 4] = 8
            pixels[i * 4 + 1] = 8
            pixels[i * 4 + 2] = 14
            pixels[i * 4 + 3] = 255
        }

        let dbSpan = maxDb - minDb // 96
        var fftInput = [Double](repeating: 0, count: nfft)
        let fcount = max(1, frames)

        for col in 0..<plotW {
            let center = (Double(col) + 0.5) / Double(plotW) * Double(fcount)
            let start = Int(center) - nfft / 2
            for i in 0..<nfft {
                let idx = start + i
                if idx >= 0 && idx < frames {
                    fftInput[i] = mono[idx] * hann[i]
                } else {
                    fftInput[i] = 0.0
                }
            }
            let mags = Radix2FFT.magnitudes(fftInput)
            if mags.isEmpty { continue }
            let x = leftMargin + col
            for b in 0..<plotH {
                var best = 0.0
                let kLo = rowLowBin[b]
                let kHi = rowHighBin[b]
                for k in kLo...kHi {
                    let amp = mags[k] / norm
                    if amp > best { best = amp }
                }
                let db = 20.0 * log10(max(best, 1e-9))
                var v = (db - minDb) / dbSpan
                if v < 0 { v = 0 }
                if v > 1 { v = 1 }
                let q = (v * 63.0).rounded() / 63.0
                let c = color(for: q)
                let cgY = bottomMargin + b
                let memRow = height - 1 - cgY
                let p = (memRow * width + x) * 4
                pixels[p] = c.0
                pixels[p + 1] = c.1
                pixels[p + 2] = c.2
                pixels[p + 3] = 255
            }
        }

        let durationSec = Double(frames) / Double(sampleRate)

        let png: Data = pixels.withUnsafeMutableBytes { raw -> Data in
            guard let base = raw.baseAddress else { return Data() }
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
            guard let ctx = CGContext(data: base, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace, bitmapInfo: bitmapInfo) else {
                return Data()
            }
            drawAxes(ctx: ctx, frames: frames, sampleRate: sampleRate, durationSec: durationSec)
            guard let image = ctx.makeImage() else { return Data() }
            let out = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil) else { return Data() }
            CGImageDestinationAddImage(dest, image, nil)
            guard CGImageDestinationFinalize(dest) else { return Data() }
            return out as Data
        }
        return png
    }

    private static func drawAxes(ctx: CGContext, frames: Int, sampleRate: Int, durationSec: Double) {
        let dimLine = CGColor(red: 0.55, green: 0.58, blue: 0.66, alpha: 0.9)
        let border = CGColor(red: 0.38, green: 0.41, blue: 0.50, alpha: 1.0)
        ctx.setShouldAntialias(false)

        // Border of the plot area.
        ctx.setStrokeColor(border)
        ctx.setLineWidth(1.0)
        ctx.stroke(CGRect(x: CGFloat(leftMargin) - 0.5, y: CGFloat(bottomMargin) - 0.5, width: CGFloat(plotWidth), height: CGFloat(plotHeight)))

        // Frequency ticks and labels (log axis).
        let logRatio = log(maxHz / minHz)
        let freqs: [(Double, String)] = [(100, "100"), (1000, "1k"), (10000, "10k")]
        ctx.setStrokeColor(dimLine)
        for (f, label) in freqs {
            let frac = log(f / minHz) / logRatio
            let cgY = Double(bottomMargin) + frac * Double(plotHeight - 1)
            ctx.setLineWidth(1.0)
            ctx.move(to: CGPoint(x: CGFloat(leftMargin - 4), y: cgY))
            ctx.addLine(to: CGPoint(x: CGFloat(leftMargin - 1), y: cgY))
            ctx.strokePath()
            drawLabel(ctx: ctx, text: label, rightAlignedAtX: CGFloat(leftMargin - 6), y: CGFloat(cgY) - 3.0)
        }
        drawLabel(ctx: ctx, text: "Hz", rightAlignedAtX: CGFloat(leftMargin - 2), y: CGFloat(height - topMargin - 10))

        // Time axis labels.
        drawLabel(ctx: ctx, text: "0s", rightAlignedAtX: nil, leftAtX: CGFloat(leftMargin), y: 4.0)
        let mid = String(format: "%.2fs", durationSec / 2.0)
        drawLabel(ctx: ctx, text: mid, rightAlignedAtX: CGFloat(leftMargin + plotWidth / 2 + 16), y: 4.0)
        let end = String(format: "%.2fs", durationSec)
        drawLabel(ctx: ctx, text: end, rightAlignedAtX: CGFloat(width - rightMargin), y: 4.0)
    }

    private static func drawLabel(ctx: CGContext, text: String, rightAlignedAtX: CGFloat?, leftAtX: CGFloat? = nil, y: CGFloat) {
        let font = CTFontCreateWithName("Helvetica" as CFString, 9.0, nil)
        let textColor = CGColor(red: 0.78, green: 0.81, blue: 0.88, alpha: 1.0)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): textColor
        ]
        let attributed = NSAttributedString(string: text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attributed)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let textWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        var x: CGFloat = 0
        if let rightAlignedAtX = rightAlignedAtX { x = rightAlignedAtX - textWidth }
        else if let leftAtX = leftAtX { x = leftAtX }
        ctx.textPosition = CGPoint(x: max(0, x), y: y)
        CTLineDraw(line, ctx)
    }
}
