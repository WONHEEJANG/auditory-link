import Foundation

/// Peak / RMS dBFS measurement over 250 ms windows (FR-12, QA-03).
public enum Analyzer {

    /// 20*log10 of a linear amplitude. Returns nil for exact digital silence.
    public static func dbfs(_ linear: Double) -> Double? {
        guard linear > 0, linear.isFinite else { return nil }
        return alRound(20.0 * log10(linear), 2)
    }

    public static func measureWindow(left: ArraySlice<Float>, right: ArraySlice<Float>, startMs: Int) -> WindowMetrics {
        let n = min(left.count, right.count)
        var peakL: Double = 0, peakR: Double = 0
        var sumL: Double = 0, sumR: Double = 0
        var idx = 0
        for v in left {
            if idx >= n { break }
            let d = Double(abs(v))
            if d > peakL { peakL = d }
            sumL += d * d
            idx += 1
        }
        idx = 0
        for v in right {
            if idx >= n { break }
            let d = Double(abs(v))
            if d > peakR { peakR = d }
            sumR += d * d
            idx += 1
        }
        if n == 0 { return WindowMetrics(startMs: startMs, rmsDbfs: nil, peakDbfs: nil, silent: true) }
        if peakL == 0 && peakR == 0 {
            return WindowMetrics(startMs: startMs, rmsDbfs: nil, peakDbfs: nil, silent: true)
        }
        let rmsL = sqrt(sumL / Double(n))
        let rmsR = sqrt(sumR / Double(n))
        return WindowMetrics(
            startMs: startMs,
            rmsDbfs: [dbfs(rmsL), dbfs(rmsR)],
            peakDbfs: [dbfs(peakL), dbfs(peakR)],
            silent: false
        )
    }

    public static func measureWindows(left: [Float], right: [Float], windowFrames: Int = ALWindowFrames, maxWindows: Int = ALMaxMeasureWindows) -> [WindowMetrics] {
        let total = min(left.count, right.count)
        let windowCount = min(maxWindows, total / windowFrames)
        var out: [WindowMetrics] = []
        out.reserveCapacity(windowCount)
        for i in 0..<windowCount {
            let start = i * windowFrames
            let end = start + windowFrames
            let m = measureWindow(left: left[start..<end], right: right[start..<end], startMs: i * (windowFrames * 1000 / ALSampleRate))
            out.append(m)
        }
        return out
    }
}
