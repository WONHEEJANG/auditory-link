import Foundation

/// v0.6: Mix diagnostics for a validated range (derived measurement, no raw audio, no approval).
///
/// Everything returned here is an observed number computed from the buffered audio:
///   - levels: sample peak / RMS dBFS, crest factor, headroom, full-scale sample count, DC offset
///   - dynamics: 250 ms window RMS range over the range
///   - stereo: L/R phase correlation, mono-sum loss, L/R balance, side/mid energy ratio
///   - loudness: ITU-R BS.1770-4 integrated loudness (K-weighting + 400 ms blocks, 75 % overlap,
///     -70 LUFS absolute / -10 LU relative gating) and the loudest momentary (400 ms) block
///   - spectrum: 8-band energy balance (mono mix 0.5L+0.5R, Hann 2048 FFT) + spectral centroid
///   - flags: deterministic threshold conditions (no causal interpretation)
public enum MixAnalyzer {

    // MARK: - Constants

    public static let fftSize = 2048
    public static let fftHop = 1024
    public static let maxSpectralFrames = 512

    /// A sample at or above digital full scale (|x| >= 1.0, i.e. 0 dBFS) counts as clipped.
    public static let clipThresholdLinear = 1.0
    public static let headroomWarningDb = 1.0
    public static let dcOffsetThreshold = 0.001
    public static let lowPhaseCorrelationThreshold = 0.2
    public static let stereoImbalanceThresholdDb = 3.0

    /// Frequency bands [hzLow, hzHigh) used for the spectral balance summary.
    public static let bands: [(id: String, hzLow: Double, hzHigh: Double)] = [
        ("sub", 20.0, 60.0),
        ("bass", 60.0, 250.0),
        ("low_mid", 250.0, 500.0),
        ("mid", 500.0, 2000.0),
        ("high_mid", 2000.0, 4000.0),
        ("presence", 4000.0, 6000.0),
        ("brilliance", 6000.0, 12000.0),
        ("air", 12000.0, 20000.0),
    ]

    // MARK: - Small helpers

    private static func optAny(_ value: Double?) -> Any {
        guard let v = value, v.isFinite else { return NSNull() }
        return v
    }

    private static func optAnyString(_ value: String?) -> Any {
        guard let v = value else { return NSNull() }
        return v
    }

    private static func dbAmpOrNull(_ amplitude: Double) -> Any {
        guard amplitude > 0, amplitude.isFinite else { return NSNull() }
        return alRound(20.0 * log10(amplitude), 2)
    }

    private static func dbPowerOrNull(_ power: Double) -> Any {
        guard power > 0, power.isFinite else { return NSNull() }
        return alRound(10.0 * log10(power), 2)
    }

    private static func optDbAmp(_ amplitude: Double) -> Double? {
        guard amplitude > 0, amplitude.isFinite else { return nil }
        return 20.0 * log10(amplitude)
    }

    private static func optDbPower(_ power: Double) -> Double? {
        guard power > 0, power.isFinite else { return nil }
        return 10.0 * log10(power)
    }

    private static func fmt(_ value: Double?, _ digits: Int = 2, suffix: String = "") -> String {
        guard let value = value, value.isFinite else { return "n/a" }
        return String(format: "%.\(digits)f%@", value, suffix)
    }

    // MARK: - Entry point

    /// Analyzes the whole range audio. `left` and `right` are 48 kHz float samples.
    public static func analyze(left: [Float], right: [Float], sampleRate: Int = ALSampleRate, durationMs: Int) -> [String: Any] {
        let n = min(left.count, right.count)
        let dn = Double(max(1, n))

        // --- Sample-level statistics ------------------------------------------------
        var peakL = 0.0, peakR = 0.0
        var sumL2 = 0.0, sumR2 = 0.0, sumLR = 0.0
        var sumMono = 0.0, sumSide = 0.0
        var meanL = 0.0, meanR = 0.0
        var clippedSamples = 0
        for i in 0..<n {
            let l = Double(left[i])
            let r = Double(right[i])
            let al = abs(l)
            let ar = abs(r)
            if al > peakL { peakL = al }
            if ar > peakR { peakR = ar }
            if al >= clipThresholdLinear { clippedSamples += 1 }
            if ar >= clipThresholdLinear { clippedSamples += 1 }
            sumL2 += l * l
            sumR2 += r * r
            sumLR += l * r
            let m = (l + r) * 0.5
            let s = (l - r) * 0.5
            sumMono += m * m
            sumSide += s * s
            meanL += l
            meanR += r
        }
        let peakMax = max(peakL, peakR)
        let powerL = sumL2 / dn
        let powerR = sumR2 / dn
        let stereoPower = (sumL2 + sumR2) / (2.0 * dn)
        let monoPower = sumMono / dn
        let sidePower = sumSide / dn
        let dcL = meanL / dn
        let dcR = meanR / dn

        let peakMaxDb = optDbAmp(peakMax)
        let overallRmsDb = optDbPower(stereoPower)
        let crestDb: Double? = (peakMaxDb != nil && overallRmsDb != nil) ? (peakMaxDb! - overallRmsDb!) : nil
        let headroomDb: Double? = peakMaxDb.map { -$0 }

        // --- Dynamics (250 ms windows) ----------------------------------------------
        let wf = ALWindowFrames
        let windowCount = n / wf
        var windowPowers: [Double] = []
        var silentWindows = 0
        if windowCount > 0 {
            windowPowers.reserveCapacity(windowCount)
            for w in 0..<windowCount {
                var sL = 0.0, sR = 0.0
                let start = w * wf
                for j in start..<(start + wf) {
                    let l = Double(left[j])
                    let r = Double(right[j])
                    sL += l * l
                    sR += r * r
                }
                let pw = (sL + sR) / (2.0 * Double(wf))
                if pw > 0 { windowPowers.append(pw) } else { silentWindows += 1 }
            }
        }
        let windowRmsMinDb = windowPowers.min().flatMap { optDbPower($0) }
        let windowRmsMaxDb = windowPowers.max().flatMap { optDbPower($0) }
        let windowRmsRangeDb: Double? = (windowRmsMinDb != nil && windowRmsMaxDb != nil) ? (windowRmsMaxDb! - windowRmsMinDb!) : nil

        // --- Stereo ------------------------------------------------------------------
        let corrDenom = sqrt(sumL2 * sumR2)
        let correlation: Double? = corrDenom > 0 ? max(-1.0, min(1.0, sumLR / corrDenom)) : nil
        let monoLossDb: Double? = (monoPower > 0 && stereoPower > 0) ? 10.0 * log10(monoPower / stereoPower) : nil
        let balanceDb: Double? = (sumL2 > 0 && sumR2 > 0) ? 10.0 * log10(sumL2 / sumR2) : nil
        let sideMidDb: Double? = (sidePower > 0 && monoPower > 0) ? 10.0 * log10(sidePower / monoPower) : nil

        // --- Loudness (ITU-R BS.1770-4) ---------------------------------------------
        let loud = computeLoudness(left: left, right: right, n: n, sampleRate: sampleRate)

        // --- Spectrum (8-band balance + centroid) ------------------------------------
        let spec = computeSpectrum(left: left, right: right, n: n, sampleRate: sampleRate)

        // --- Flags (deterministic observed conditions) ------------------------------
        var flags: [String] = []
        var warnings: [String] = []
        let isSilent = peakMax == 0
        if isSilent { flags.append("silent_range") }
        if clippedSamples > 0 { flags.append("clipping_detected") }
        if let hr = headroomDb, hr < headroomWarningDb { flags.append("low_headroom") }
        if let c = correlation {
            if c < 0 { flags.append("negative_phase_correlation") }
            else if c < lowPhaseCorrelationThreshold { flags.append("low_phase_correlation") }
        }
        if abs(dcL) > dcOffsetThreshold || abs(dcR) > dcOffsetThreshold { flags.append("dc_offset") }
        if let b = balanceDb, abs(b) > stereoImbalanceThresholdDb { flags.append("stereo_imbalance") }
        if loud.integrated == nil && !isSilent { warnings.append("range_shorter_than_400ms_loudness_null") }

        // --- JSON -------------------------------------------------------------------
        let levels: [String: Any] = [
            "peak_dbfs": [
                "L": dbAmpOrNull(peakL),
                "R": dbAmpOrNull(peakR),
                "max": dbAmpOrNull(peakMax)
            ] as [String: Any],
            "rms_dbfs": [
                "L": dbPowerOrNull(powerL),
                "R": dbPowerOrNull(powerR),
                "overall": optAny(overallRmsDb)
            ] as [String: Any],
            "crest_factor_db": optAny(crestDb.map { alRound($0, 2) }),
            "headroom_db": optAny(headroomDb.map { alRound($0, 2) }),
            "clipped_samples": clippedSamples,
            "dc_offset": [
                "L": alRound(dcL, 6),
                "R": alRound(dcR, 6)
            ] as [String: Any]
        ]

        let dynamics: [String: Any] = [
            "window_ms": ALWindowMs,
            "window_count": windowCount,
            "silent_windows": silentWindows,
            "rms_dbfs_min": optAny(windowRmsMinDb.map { alRound($0, 2) }),
            "rms_dbfs_max": optAny(windowRmsMaxDb.map { alRound($0, 2) }),
            "rms_range_db": optAny(windowRmsRangeDb.map { alRound($0, 2) })
        ]

        let stereo: [String: Any] = [
            "phase_correlation": optAny(correlation.map { alRound($0, 4) }),
            "mono_sum_loss_db": optAny(monoLossDb.map { alRound($0, 2) }),
            "stereo_balance_db": optAny(balanceDb.map { alRound($0, 2) }),
            "side_mid_ratio_db": optAny(sideMidDb.map { alRound($0, 2) })
        ]

        let loudness: [String: Any] = [
            "standard": "ITU-R BS.1770-4",
            "integrated_lufs": optAny(loud.integrated.map { alRound($0, 2) }),
            "momentary_max_lufs": optAny(loud.momentaryMax.map { alRound($0, 2) }),
            "block_ms": 400,
            "overlap_pct": 75,
            "absolute_gate_lufs": -70.0,
            "relative_gate_lu": -10.0,
            "gating_blocks": loud.blockCount,
            "used_blocks": loud.usedBlocks
        ]

        var spectrum: [String: Any] = [
            "fft_size": fftSize,
            "fft_window": "hann",
            "fft_hop": fftHop,
            "spectral_frames_analyzed": spec.framesAnalyzed,
            "channel_mode": "mono_mix_0.5L+0.5R",
            "centroid_hz": optAny(spec.centroidHz.map { alRound($0, 1) }),
            "dominant_band": optAnyString(spec.dominantBand),
            "bands": spec.bands
        ]
        spectrum["band_edges_hz"] = bands.map { ["id": $0.id, "hz_low": $0.hzLow, "hz_high": $0.hzHigh] as [String: Any] }

        let summary = "peak \(fmt(peakMaxDb, suffix: " dBFS")) · RMS \(fmt(overallRmsDb, suffix: " dBFS")) · crest \(fmt(crestDb, suffix: " dB")) · headroom \(fmt(headroomDb, suffix: " dB")) · LUFS \(fmt(loud.integrated)) · correlation \(fmt(correlation)) · mono loss \(fmt(monoLossDb, suffix: " dB")) · centroid \(fmt(spec.centroidHz, 0, suffix: " Hz")) · dominant band \(spec.dominantBand ?? "n/a")"

        let obj: [String: Any] = [
            "duration_ms": durationMs,
            "sample_rate_hz": sampleRate,
            "channels": ["L", "R"],
            "requires_approval": false,
            "note": "원음이 아닌 파생 측정·분석입니다(같은 수신처·회차 규칙, 승인 불요). 수치는 관측값이며 원인 해석은 포함하지 않습니다.",
            "summary": summary,
            "levels": levels,
            "dynamics": dynamics,
            "stereo": stereo,
            "loudness": loudness,
            "spectrum": spectrum,
            "flags": flags,
            "warnings": warnings,
            "method": [
                "level_units": "dBFS (sample peak = 20log10 max|x|; RMS = 10log10 mean(x^2); overall = power average of both channels)",
                "clip_threshold_dbfs": 0.0,
                "headroom_warning_db": headroomWarningDb,
                "dc_offset_threshold": dcOffsetThreshold,
                "low_phase_correlation_threshold": lowPhaseCorrelationThreshold,
                "stereo_imbalance_threshold_db": stereoImbalanceThresholdDb,
                "loudness": "ITU-R BS.1770-4 K-weighting biquads (48 kHz), 400 ms blocks 75 % overlap, absolute gate -70 LUFS, relative gate -10 LU",
                "spectrum": "Hann-windowed 2048-point FFT (hop 1024), mono mix 0.5L+0.5R, per-band mean-square integrated over analyzed frames"
            ] as [String: Any]
        ]
        return obj
    }

    // MARK: - ITU-R BS.1770-4 loudness

    private struct Biquad {
        let b0: Double
        let b1: Double
        let b2: Double
        let a1: Double
        let a2: Double
        var z1: Double = 0
        var z2: Double = 0

        mutating func process(_ x: Double) -> Double {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
    }

    public struct LoudnessResult {
        public let integrated: Double?
        public let momentaryMax: Double?
        public let blockCount: Int
        public let usedBlocks: Int
    }

    /// BS.1770-4 (48 kHz coefficients): K-weighting = high-shelf stage + RLB high-pass stage,
    /// 400 ms gating blocks with 75 % overlap (100 ms step), -70 LUFS absolute gate first,
    /// then -10 LU relative gate.
    public static func computeLoudness(left: [Float], right: [Float], n: Int, sampleRate: Int = ALSampleRate) -> LoudnessResult {
        // Coefficients are specified for 48 kHz (Rec. ITU-R BS.1770-4 Tables 1-2).
        guard sampleRate == 48000 else {
            return LoudnessResult(integrated: nil, momentaryMax: nil, blockCount: 0, usedBlocks: 0)
        }
        let chunkFrames = sampleRate / 10 // 100 ms
        let chunkCount = n / chunkFrames
        guard chunkCount >= 4 else {
            return LoudnessResult(integrated: nil, momentaryMax: nil, blockCount: 0, usedBlocks: 0)
        }

        var stage1L = Biquad(b0: 1.53512485958697, b1: -2.69169618940638, b2: 1.19839281085285, a1: -1.69065929318241, a2: 0.73248077421585)
        var stage2L = Biquad(b0: 1.0, b1: -2.0, b2: 1.0, a1: -1.99004745483398, a2: 0.99007225036621)
        var stage1R = Biquad(b0: 1.53512485958697, b1: -2.69169618940638, b2: 1.19839281085285, a1: -1.69065929318241, a2: 0.73248077421585)
        var stage2R = Biquad(b0: 1.0, b1: -2.0, b2: 1.0, a1: -1.99004745483398, a2: 0.99007225036621)

        var chunkSum = [Double](repeating: 0, count: chunkCount)
        for c in 0..<chunkCount {
            var sum = 0.0
            let start = c * chunkFrames
            for i in start..<(start + chunkFrames) {
                let yl = stage2L.process(stage1L.process(Double(left[i])))
                let yr = stage2R.process(stage1R.process(Double(right[i])))
                sum += yl * yl + yr * yr
            }
            chunkSum[c] = sum
        }

        let blockCount = chunkCount - 3
        let blockNorm = Double(4 * chunkFrames)
        var blockZ: [Double] = []
        blockZ.reserveCapacity(blockCount)
        for j in 0..<blockCount {
            let z = (chunkSum[j] + chunkSum[j + 1] + chunkSum[j + 2] + chunkSum[j + 3]) / blockNorm
            blockZ.append(z)
        }

        func loudness(_ z: Double) -> Double? {
            guard z > 0, z.isFinite else { return nil }
            return -0.691 + 10.0 * log10(z)
        }

        // Absolute gate: l_j > -70 LUFS  ⇔  z_j > 10^((-70 + 0.691) / 10)
        let absThresholdZ = pow(10.0, (-70.0 + 0.691) / 10.0)
        var absSet: [Double] = []
        for z in blockZ where z > absThresholdZ { absSet.append(z) }
        guard !absSet.isEmpty else {
            return LoudnessResult(integrated: nil, momentaryMax: nil, blockCount: blockCount, usedBlocks: 0)
        }
        var momentaryMax: Double? = nil
        for z in absSet {
            if let l = loudness(z) {
                if momentaryMax == nil || l > momentaryMax! { momentaryMax = l }
            }
        }
        // Relative gate: gamma_r = loudness(mean z of abs-gated blocks) - 10 LU
        let absMeanZ = absSet.reduce(0.0, +) / Double(absSet.count)
        let relThresholdZ = absMeanZ * pow(10.0, -10.0 / 10.0) // meanZ * 0.1
        var finalSet: [Double] = []
        for z in blockZ where z > absThresholdZ && z > relThresholdZ { finalSet.append(z) }
        guard !finalSet.isEmpty else {
            return LoudnessResult(integrated: nil, momentaryMax: momentaryMax, blockCount: blockCount, usedBlocks: 0)
        }
        let finalMeanZ = finalSet.reduce(0.0, +) / Double(finalSet.count)
        let integrated = -0.691 + 10.0 * log10(finalMeanZ)
        return LoudnessResult(integrated: integrated, momentaryMax: momentaryMax, blockCount: blockCount, usedBlocks: finalSet.count)
    }

    // MARK: - Spectrum balance

    public struct SpectrumResult {
        public let bands: [[String: Any]]
        public let centroidHz: Double?
        public let dominantBand: String?
        public let framesAnalyzed: Int
    }

    public static func computeSpectrum(left: [Float], right: [Float], n: Int, sampleRate: Int = ALSampleRate) -> SpectrumResult {
        let nfft = fftSize
        let half = nfft / 2
        var hann = [Double](repeating: 0, count: nfft)
        var windowSumSq = 0.0
        for i in 0..<nfft {
            let w = 0.5 - 0.5 * cos(2.0 * Double.pi * Double(i) / Double(nfft))
            hann[i] = w
            windowSumSq += w * w
        }

        var binPowerSum = [Double](repeating: 0, count: half)
        var frames = 0
        if n > 0 && windowSumSq > 0 {
            let totalFrames: Int = n <= nfft ? 1 : ((n - nfft) / fftHop + 1)
            let stride = max(1, Int(ceil(Double(totalFrames) / Double(maxSpectralFrames))))
            var idx = 0
            var frame = [Double](repeating: 0, count: nfft)
            while idx < totalFrames {
                let start = idx * fftHop
                for i in 0..<nfft {
                    let j = start + i
                    if j < n {
                        let mono = 0.5 * (Double(left[j]) + Double(right[j]))
                        frame[i] = mono * hann[i]
                    } else {
                        frame[i] = 0.0
                    }
                }
                let mags = Radix2FFT.magnitudes(frame)
                if mags.count == half {
                    for k in 1..<half {
                        binPowerSum[k] += mags[k] * mags[k]
                    }
                    frames += 1
                }
                idx += stride
            }
        }

        let scale = (frames > 0) ? (2.0 / (Double(nfft) * windowSumSq * Double(frames))) : 0.0
        let binHz = Double(sampleRate) / Double(nfft)

        // Per-bin mean square (Parseval: meanSquare = 2/(N * sum(w^2)) * mean_frames(sum |X_k|^2)).
        var binMS = [Double](repeating: 0, count: half)
        if scale > 0 {
            for k in 1..<half { binMS[k] = binPowerSum[k] * scale }
        }

        var bandMS: [Double] = []
        var totalMS = 0.0
        for band in bands {
            var sum = 0.0
            let kLo = max(1, Int(ceil(band.hzLow / binHz)))
            let kHi = min(half - 1, Int(ceil(band.hzHigh / binHz)) - 1)
            if kLo <= kHi {
                for k in kLo...kHi { sum += binMS[k] }
            }
            bandMS.append(sum)
            totalMS += sum
        }

        // Spectral centroid over 20 Hz .. 20 kHz.
        var centroidNum = 0.0
        var centroidDen = 0.0
        let cLo = max(1, Int(ceil(20.0 / binHz)))
        let cHi = min(half - 1, Int(ceil(20000.0 / binHz)) - 1)
        if cLo <= cHi {
            for k in cLo...cHi {
                let p = binMS[k]
                centroidNum += (Double(k) * binHz) * p
                centroidDen += p
            }
        }
        let centroidHz: Double? = centroidDen > 0 ? centroidNum / centroidDen : nil

        var bandObjects: [[String: Any]] = []
        var dominantId: String? = nil
        var dominantValue = 0.0
        for (i, band) in bands.enumerated() {
            let ms = bandMS[i]
            let share: Any = totalMS > 0 ? alRound(100.0 * ms / totalMS, 2) : NSNull()
            let energyDb: Any = dbPowerOrNull(ms)
            bandObjects.append([
                "id": band.id,
                "hz_low": band.hzLow,
                "hz_high": band.hzHigh,
                "energy_dbfs": energyDb,
                "share_pct": share
            ])
            if ms > dominantValue {
                dominantValue = ms
                dominantId = band.id
            }
        }
        let dominant: String? = dominantValue > 0 ? dominantId : nil
        return SpectrumResult(bands: bandObjects, centroidHz: centroidHz, dominantBand: dominant, framesAnalyzed: frames)
    }

    // MARK: - v0.7: range comparison (A = reference, B = candidate; delta = B - A)

    private static func nestedNumber(_ dict: [String: Any], _ keys: [String]) -> Double? {
        var cur: Any? = dict
        for key in keys {
            guard let d = cur as? [String: Any] else { return nil }
            cur = d[key]
        }
        if let n = cur as? NSNumber { return n.doubleValue }
        if let d = cur as? Double { return d }
        return nil
    }

    private static func comparisonValue(_ value: Double?, _ digits: Int) -> Any {
        guard let v = value, v.isFinite else { return NSNull() }
        return alRound(v, digits)
    }

    private static func comparisonPair(_ a: Double?, _ b: Double?, digits: Int = 2) -> [String: Any] {
        var obj: [String: Any] = [:]
        obj["a"] = comparisonValue(a, digits)
        obj["b"] = comparisonValue(b, digits)
        if let a = a, let b = b, a.isFinite, b.isFinite {
            obj["delta"] = alRound(b - a, digits)
        } else {
            obj["delta"] = NSNull()
        }
        return obj
    }

    private static func comparisonDeltaText(_ pair: [String: Any], digits: Int = 2) -> String {
        guard let a = pair["a"] as? NSNumber, let b = pair["b"] as? NSNumber, let d = pair["delta"] as? NSNumber else {
            return "n/a"
        }
        let format = "%.\(digits)f → %.\(digits)f (%+.\(digits)f)"
        return String(format: format, a.doubleValue, b.doubleValue, d.doubleValue)
    }

    /// Builds a compact side-by-side comparison from two `analyze()` results.
    /// Every metric is `{a, b, delta}` where `delta` is always B − A (null when either side is null).
    public static func compare(a: [String: Any], b: [String: Any]) -> [String: Any] {
        let loudA = a["loudness"] as? [String: Any] ?? [:]
        let loudB = b["loudness"] as? [String: Any] ?? [:]
        let lufs = comparisonPair(nestedNumber(loudA, ["integrated_lufs"]), nestedNumber(loudB, ["integrated_lufs"]))
        let momentary = comparisonPair(nestedNumber(loudA, ["momentary_max_lufs"]), nestedNumber(loudB, ["momentary_max_lufs"]))

        let levA = a["levels"] as? [String: Any] ?? [:]
        let levB = b["levels"] as? [String: Any] ?? [:]
        let peak = comparisonPair(nestedNumber(levA, ["peak_dbfs", "max"]), nestedNumber(levB, ["peak_dbfs", "max"]))
        let rms = comparisonPair(nestedNumber(levA, ["rms_dbfs", "overall"]), nestedNumber(levB, ["rms_dbfs", "overall"]))
        let crest = comparisonPair(nestedNumber(levA, ["crest_factor_db"]), nestedNumber(levB, ["crest_factor_db"]))
        let headroom = comparisonPair(nestedNumber(levA, ["headroom_db"]), nestedNumber(levB, ["headroom_db"]))
        let clipped = comparisonPair(nestedNumber(levA, ["clipped_samples"]), nestedNumber(levB, ["clipped_samples"]), digits: 0)

        let stA = a["stereo"] as? [String: Any] ?? [:]
        let stB = b["stereo"] as? [String: Any] ?? [:]
        let correlation = comparisonPair(nestedNumber(stA, ["phase_correlation"]), nestedNumber(stB, ["phase_correlation"]), digits: 4)
        let monoLoss = comparisonPair(nestedNumber(stA, ["mono_sum_loss_db"]), nestedNumber(stB, ["mono_sum_loss_db"]))
        let balance = comparisonPair(nestedNumber(stA, ["stereo_balance_db"]), nestedNumber(stB, ["stereo_balance_db"]))
        let sideMid = comparisonPair(nestedNumber(stA, ["side_mid_ratio_db"]), nestedNumber(stB, ["side_mid_ratio_db"]))

        let spA = a["spectrum"] as? [String: Any] ?? [:]
        let spB = b["spectrum"] as? [String: Any] ?? [:]
        let centroid = comparisonPair(nestedNumber(spA, ["centroid_hz"]), nestedNumber(spB, ["centroid_hz"]), digits: 1)

        let bandsA = spA["bands"] as? [[String: Any]] ?? []
        let bandsB = spB["bands"] as? [[String: Any]] ?? []
        var bands: [[String: Any]] = []
        let bandCount = max(bandsA.count, bandsB.count)
        if bandCount > 0 {
            for i in 0..<bandCount {
                let ba = i < bandsA.count ? bandsA[i] : [:]
                let bb = i < bandsB.count ? bandsB[i] : [:]
                let id = (ba["id"] as? String) ?? (bb["id"] as? String) ?? "band\(i)"
                var row: [String: Any] = ["id": id]
                row["energy_dbfs"] = comparisonPair(nestedNumber(ba, ["energy_dbfs"]), nestedNumber(bb, ["energy_dbfs"]))
                row["share_pct"] = comparisonPair(nestedNumber(ba, ["share_pct"]), nestedNumber(bb, ["share_pct"]))
                bands.append(row)
            }
        }
        let domA = spA["dominant_band"] as? String
        let domB = spB["dominant_band"] as? String
        let dominant: [String: Any] = [
            "a": domA ?? NSNull(),
            "b": domB ?? NSNull(),
            "changed": domA != domB
        ]

        let flagsA = a["flags"] as? [String] ?? []
        let flagsB = b["flags"] as? [String] ?? []
        let setA = Set(flagsA)
        let setB = Set(flagsB)
        let addedFlags = flagsB.filter { !setA.contains($0) }
        let removedFlags = flagsA.filter { !setB.contains($0) }
        let flags: [String: Any] = ["a": flagsA, "b": flagsB, "added": addedFlags, "removed": removedFlags]

        var warnings: [String] = []
        for w in (a["warnings"] as? [String] ?? []) + (b["warnings"] as? [String] ?? []) where !warnings.contains(w) {
            warnings.append(w)
        }

        let summary = "A→B: LUFS \(comparisonDeltaText(lufs)) LU · momentary max \(comparisonDeltaText(momentary)) LUFS · peak \(comparisonDeltaText(peak)) dBFS · RMS \(comparisonDeltaText(rms)) dBFS · crest \(comparisonDeltaText(crest)) dB · correlation \(comparisonDeltaText(correlation, digits: 3)) · centroid \(comparisonDeltaText(centroid, digits: 1)) Hz · flags +\(addedFlags.count)/−\(removedFlags.count)"

        return [
            "summary": summary,
            "loudness": [
                "integrated_lufs": lufs,
                "momentary_max_lufs": momentary
            ] as [String: Any],
            "levels": [
                "peak_dbfs_max": peak,
                "rms_dbfs_overall": rms,
                "crest_factor_db": crest,
                "headroom_db": headroom,
                "clipped_samples": clipped
            ] as [String: Any],
            "stereo": [
                "phase_correlation": correlation,
                "mono_sum_loss_db": monoLoss,
                "stereo_balance_db": balance,
                "side_mid_ratio_db": sideMid
            ] as [String: Any],
            "spectrum": [
                "centroid_hz": centroid,
                "dominant_band": dominant,
                "bands": bands
            ] as [String: Any],
            "flags": flags,
            "warnings": warnings,
            "method": [
                "delta": "b - a (candidate minus reference)",
                "loudness_standard": "ITU-R BS.1770-4",
                "spectrum": "8-band mono-mix energy shares and spectral centroid per range; band delta in dB / percentage points",
                "flags": "added = flags only in B, removed = flags only in A"
            ] as [String: Any]
        ]
    }
}
