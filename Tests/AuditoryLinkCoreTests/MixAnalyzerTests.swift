import XCTest
@testable import AuditoryLinkCore

/// v0.6: MixAnalyzer unit tests (levels, dynamics, stereo, BS.1770 loudness, 8-band spectrum, flags).
final class MixAnalyzerTests: XCTestCase {

    private func sineSamples(frames: Int, frequency: Double, ampL: Float, ampR: Float, sampleRate: Int = 48000) -> ([Float], [Float]) {
        var l = [Float](repeating: 0, count: frames)
        var r = [Float](repeating: 0, count: frames)
        for i in 0..<frames {
            let t = Double(i) / Double(sampleRate)
            let v = Float(sin(2.0 * Double.pi * frequency * t))
            l[i] = v * ampL
            r[i] = v * ampR
        }
        return (l, r)
    }

    private func doubleValue(_ any: Any?) -> Double? {
        if let n = any as? NSNumber { return n.doubleValue }
        if let d = any as? Double { return d }
        return nil
    }

    // MARK: - Levels & stereo

    func testInPhaseSineLevelsAndStereo() {
        let (l, r) = sineSamples(frames: 48000, frequency: 1000, ampL: 0.5, ampR: 0.5)
        let out = MixAnalyzer.analyze(left: l, right: r, durationMs: 1000)

        let levels = out["levels"] as? [String: Any] ?? [:]
        let peak = levels["peak_dbfs"] as? [String: Any] ?? [:]
        XCTAssertEqual(doubleValue(peak["L"]) ?? 99, -6.02, accuracy: 0.05)
        XCTAssertEqual(doubleValue(peak["R"]) ?? 99, -6.02, accuracy: 0.05)
        XCTAssertEqual(doubleValue(peak["max"]) ?? 99, -6.02, accuracy: 0.05)
        let rms = levels["rms_dbfs"] as? [String: Any] ?? [:]
        XCTAssertEqual(doubleValue(rms["L"]) ?? 99, -9.03, accuracy: 0.05)
        XCTAssertEqual(doubleValue(rms["overall"]) ?? 99, -9.03, accuracy: 0.05)
        XCTAssertEqual(doubleValue(levels["crest_factor_db"]) ?? 99, 3.01, accuracy: 0.05)
        XCTAssertEqual(doubleValue(levels["headroom_db"]) ?? 99, 6.02, accuracy: 0.05)
        XCTAssertEqual(levels["clipped_samples"] as? Int, 0)

        let stereo = out["stereo"] as? [String: Any] ?? [:]
        XCTAssertEqual(doubleValue(stereo["phase_correlation"]) ?? 9, 1.0, accuracy: 0.001)
        XCTAssertEqual(doubleValue(stereo["mono_sum_loss_db"]) ?? 99, 0.0, accuracy: 0.05)
        XCTAssertEqual(doubleValue(stereo["stereo_balance_db"]) ?? 99, 0.0, accuracy: 0.05)
        XCTAssertTrue(stereo["side_mid_ratio_db"] is NSNull, "identical L/R has no side energy")

        let loudness = out["loudness"] as? [String: Any] ?? [:]
        XCTAssertEqual(loudness["standard"] as? String, "ITU-R BS.1770-4")
        XCTAssertEqual(doubleValue(loudness["integrated_lufs"]) ?? 99, -6.02, accuracy: 0.3)
        XCTAssertEqual(doubleValue(loudness["momentary_max_lufs"]) ?? 99, -6.02, accuracy: 0.3)
        XCTAssertGreaterThan(loudness["gating_blocks"] as? Int ?? 0, 0)

        let flags = out["flags"] as? [String] ?? []
        XCTAssertFalse(flags.contains("clipping_detected"))
        XCTAssertFalse(flags.contains("low_headroom"))
        XCTAssertFalse(flags.contains("dc_offset"))
        XCTAssertFalse(flags.contains("negative_phase_correlation"))
        XCTAssertFalse(flags.contains("stereo_imbalance"))
    }

    func testStereoBalanceAndUncorrelatedCentroid() {
        let (l, r) = sineSamples(frames: 48000, frequency: 1000, ampL: 1.0, ampR: 0.5)
        let out = MixAnalyzer.analyze(left: l, right: r, durationMs: 1000)
        let stereo = out["stereo"] as? [String: Any] ?? [:]
        XCTAssertEqual(doubleValue(stereo["stereo_balance_db"]) ?? 99, 6.02, accuracy: 0.1)
        XCTAssertEqual(doubleValue(stereo["phase_correlation"]) ?? 9, 1.0, accuracy: 0.001)
        // mono = 0.75·sine ⇒ power 0.28125 vs stereo power 0.3125 ⇒ -0.46 dB
        XCTAssertEqual(doubleValue(stereo["mono_sum_loss_db"]) ?? 99, -0.46, accuracy: 0.05)
        // side = 0.25·sine, mid = 0.75·sine ⇒ 20log10(1/3) = -9.54 dB
        XCTAssertEqual(doubleValue(stereo["side_mid_ratio_db"]) ?? 99, -9.54, accuracy: 0.1)

        let levels = out["levels"] as? [String: Any] ?? [:]
        XCTAssertEqual(doubleValue(levels["headroom_db"]) ?? 99, 0.0, accuracy: 0.05)
        XCTAssertGreaterThan(levels["clipped_samples"] as? Int ?? 0, 0, "full-scale sine samples hit |x| >= 1.0")
        let flags = out["flags"] as? [String] ?? []
        XCTAssertTrue(flags.contains("clipping_detected"), "\(flags)")
        XCTAssertTrue(flags.contains("low_headroom"), "\(flags)")
        XCTAssertTrue(flags.contains("stereo_imbalance"), "\(flags)")
    }

    func testOutOfPhaseStereoIsFlaggedAndMonoSumNull() {
        let (l, r) = sineSamples(frames: 24000, frequency: 1000, ampL: 0.5, ampR: -0.5)
        let out = MixAnalyzer.analyze(left: l, right: r, durationMs: 500)
        let stereo = out["stereo"] as? [String: Any] ?? [:]
        XCTAssertEqual(doubleValue(stereo["phase_correlation"]) ?? 9, -1.0, accuracy: 0.001)
        XCTAssertTrue(stereo["mono_sum_loss_db"] is NSNull, "L+R cancels to zero power")
        XCTAssertTrue(stereo["side_mid_ratio_db"] is NSNull, "mid is zero")
        let flags = out["flags"] as? [String] ?? []
        XCTAssertTrue(flags.contains("negative_phase_correlation"), "\(flags)")
    }

    // MARK: - Dynamics

    func testDynamicsRangeReflectsWindowLevelChange() {
        // 0.5 s at -6.02 dBFS peak, then 0.5 s at -20 dBFS peak (ratio 1/5 ⇒ 13.98 dB).
        let a = sineSamples(frames: 24000, frequency: 1000, ampL: 0.5, ampR: 0.5)
        let b = sineSamples(frames: 24000, frequency: 1000, ampL: 0.1, ampR: 0.1)
        let out = MixAnalyzer.analyze(left: a.0 + b.0, right: a.1 + b.1, durationMs: 1000)
        let dynamics = out["dynamics"] as? [String: Any] ?? [:]
        XCTAssertEqual(dynamics["window_count"] as? Int, 4)
        XCTAssertEqual(dynamics["silent_windows"] as? Int, 0)
        XCTAssertEqual(doubleValue(dynamics["rms_dbfs_max"]) ?? 99, -9.03, accuracy: 0.1)
        XCTAssertEqual(doubleValue(dynamics["rms_dbfs_min"]) ?? 99, -23.01, accuracy: 0.1)
        XCTAssertEqual(doubleValue(dynamics["rms_range_db"]) ?? 99, 13.98, accuracy: 0.2)
    }

    // MARK: - Loudness (BS.1770-4)

    func testLoudnessReferenceDualMonoFullScaleIsZeroLufs() {
        let (l, r) = sineSamples(frames: 96000, frequency: 997, ampL: 1.0, ampR: 1.0)
        let out = MixAnalyzer.analyze(left: l, right: r, durationMs: 2000)
        let loudness = out["loudness"] as? [String: Any] ?? [:]
        // BS.1770-4 anchor: 0 dBFS 997 Hz sine on one channel = -3.01 LKFS; dual mono adds +3.01 ⇒ 0.0
        XCTAssertEqual(doubleValue(loudness["integrated_lufs"]) ?? 99, 0.0, accuracy: 0.3)
        XCTAssertEqual(doubleValue(loudness["momentary_max_lufs"]) ?? 99, 0.0, accuracy: 0.3)
    }

    func testLoudnessSingleChannelAndQuietLevels() {
        let (l1, r1) = sineSamples(frames: 96000, frequency: 997, ampL: 1.0, ampR: 0.0)
        let single = MixAnalyzer.analyze(left: l1, right: r1, durationMs: 2000)
        let loud1 = single["loudness"] as? [String: Any] ?? [:]
        XCTAssertEqual(doubleValue(loud1["integrated_lufs"]) ?? 99, -3.01, accuracy: 0.3)

        let (l2, r2) = sineSamples(frames: 96000, frequency: 997, ampL: 0.1, ampR: 0.1)
        let quiet = MixAnalyzer.analyze(left: l2, right: r2, durationMs: 2000)
        let loud2 = quiet["loudness"] as? [String: Any] ?? [:]
        XCTAssertEqual(doubleValue(loud2["integrated_lufs"]) ?? 99, -20.0, accuracy: 0.3)
    }

    func testLoudnessGatingDropsQuietTail() {
        // 1.5 s loud (dual mono 997 Hz full scale ≈ 0 LUFS) then 1.5 s very quiet (-50 dBFS).
        // BS.1770-4: relative gate (-10 LU) drops the quiet-only blocks, while the three
        // 400 ms blocks crossing the boundary stay above the gate (overlap)
        // → integrated = -0.691 + 10log10(1.1725 × 0.9) ≈ -0.46 LUFS, not the ungated -3.7.
        let loud = sineSamples(frames: 72000, frequency: 997, ampL: 1.0, ampR: 1.0)
        let quiet = sineSamples(frames: 72000, frequency: 997, ampL: 0.00316, ampR: 0.00316)
        let out = MixAnalyzer.analyze(left: loud.0 + quiet.0, right: loud.1 + quiet.1, durationMs: 3000)
        let loudness = out["loudness"] as? [String: Any] ?? [:]
        XCTAssertEqual(doubleValue(loudness["integrated_lufs"]) ?? 99, -0.46, accuracy: 0.2)
        XCTAssertEqual(doubleValue(loudness["momentary_max_lufs"]) ?? 99, 0.0, accuracy: 0.3)
        XCTAssertEqual(loudness["gating_blocks"] as? Int, 27)
        XCTAssertEqual(loudness["used_blocks"] as? Int, 15, "quiet-only blocks are gated out")
        XCTAssertLessThan(loudness["used_blocks"] as? Int ?? 99, loudness["gating_blocks"] as? Int ?? 0)
    }

    func testShortRangeGivesNullLoudnessWithWarning() {
        let (l, r) = sineSamples(frames: 12000, frequency: 1000, ampL: 0.5, ampR: 0.5)
        let out = MixAnalyzer.analyze(left: l, right: r, durationMs: 250)
        let loudness = out["loudness"] as? [String: Any] ?? [:]
        XCTAssertTrue(loudness["integrated_lufs"] is NSNull, "250 ms < 400 ms gating block")
        let warnings = out["warnings"] as? [String] ?? []
        XCTAssertTrue(warnings.contains("range_shorter_than_400ms_loudness_null"), "\(warnings)")
        // Levels still present for short ranges.
        let levels = out["levels"] as? [String: Any] ?? [:]
        XCTAssertEqual(doubleValue(levels["headroom_db"]) ?? 99, 6.02, accuracy: 0.05)
    }

    // MARK: - Spectrum

    func testSpectrumDominantBandsAndCentroid() {
        let cases: [(Double, String, Double)] = [
            (100.0, "bass", 100.0),
            (1000.0, "mid", 1000.0),
            (8000.0, "brilliance", 8000.0),
            (40.0, "sub", 40.0)
        ]
        for (freq, bandId, centroid) in cases {
            let (l, r) = sineSamples(frames: 48000, frequency: freq, ampL: 0.5, ampR: 0.5)
            let out = MixAnalyzer.analyze(left: l, right: r, durationMs: 1000)
            let spectrum = out["spectrum"] as? [String: Any] ?? [:]
            XCTAssertEqual(spectrum["dominant_band"] as? String, bandId, "freq \(freq)")
            XCTAssertEqual(doubleValue(spectrum["centroid_hz"]) ?? 0, centroid, accuracy: max(50.0, centroid * 0.05), "freq \(freq)")
            let bands = spectrum["bands"] as? [[String: Any]] ?? []
            XCTAssertEqual(bands.count, 8)
            let band = bands.first { ($0["id"] as? String) == bandId } ?? [:]
            XCTAssertGreaterThan(doubleValue(band["share_pct"]) ?? 0, 90.0, "freq \(freq) share")
            XCTAssertNotNil(doubleValue(band["energy_dbfs"]))
        }
    }

    // MARK: - Clipping / DC / silence

    func testClippingDcOffsetAndSilenceFlags() {
        // Constant full-scale DC on L, tiny DC on R, 0.5 s.
        let n = 24000
        let l = [Float](repeating: 1.0, count: n)
        let r = [Float](repeating: 0.005, count: n)
        let out = MixAnalyzer.analyze(left: l, right: r, durationMs: 500)
        let levels = out["levels"] as? [String: Any] ?? [:]
        XCTAssertEqual(levels["clipped_samples"] as? Int, n)
        let dc = levels["dc_offset"] as? [String: Any] ?? [:]
        XCTAssertEqual(doubleValue(dc["L"]) ?? 0, 1.0, accuracy: 0.0001)
        XCTAssertEqual(doubleValue(dc["R"]) ?? 0, 0.005, accuracy: 0.0001)
        let flags = out["flags"] as? [String] ?? []
        XCTAssertTrue(flags.contains("clipping_detected"), "\(flags)")
        XCTAssertTrue(flags.contains("low_headroom"), "\(flags)")
        XCTAssertTrue(flags.contains("dc_offset"), "\(flags)")

        // Digital silence.
        let zeros = [Float](repeating: 0, count: 48000)
        let silent = MixAnalyzer.analyze(left: zeros, right: zeros, durationMs: 1000)
        let sLevels = silent["levels"] as? [String: Any] ?? [:]
        let sPeak = sLevels["peak_dbfs"] as? [String: Any] ?? [:]
        XCTAssertTrue(sPeak["max"] is NSNull)
        XCTAssertTrue(sLevels["crest_factor_db"] is NSNull)
        XCTAssertEqual(sLevels["clipped_samples"] as? Int, 0)
        let sFlags = silent["flags"] as? [String] ?? []
        XCTAssertTrue(sFlags.contains("silent_range"), "\(sFlags)")
        let sSpectrum = silent["spectrum"] as? [String: Any] ?? [:]
        XCTAssertTrue(sSpectrum["dominant_band"] is NSNull)
        XCTAssertTrue(sSpectrum["centroid_hz"] is NSNull)
        let sDyn = silent["dynamics"] as? [String: Any] ?? [:]
        XCTAssertEqual(sDyn["silent_windows"] as? Int, 4)
        XCTAssertTrue(sDyn["rms_dbfs_min"] is NSNull)
        let sLoud = silent["loudness"] as? [String: Any] ?? [:]
        XCTAssertTrue(sLoud["integrated_lufs"] is NSNull)
    }

    // MARK: - v0.7 compare (A = reference, B = candidate; delta = B - A)

    func testCompareBuildsDeltaForLoudnessLevelsStereoAndSpectrum() {
        // A: 1000 Hz in-phase, L 1.0 / R 0.5 (hot, right quieter)
        let aL = sineSamples(frames: 48000, frequency: 1000, ampL: 1.0, ampR: 0.5)
        // B: 250 Hz in-phase, L 0.5 / R 0.5 (6 dB quieter, balanced)
        let bL = sineSamples(frames: 48000, frequency: 250, ampL: 0.5, ampR: 0.5)
        let a = MixAnalyzer.analyze(left: aL.0, right: aL.1, durationMs: 1000)
        let b = MixAnalyzer.analyze(left: bL.0, right: bL.1, durationMs: 1000)
        let out = MixAnalyzer.compare(a: a, b: b)

        let loud = out["loudness"] as? [String: Any] ?? [:]
        let lufs = loud["integrated_lufs"] as? [String: Any] ?? [:]
        let lufsA = doubleValue(lufs["a"]) ?? 99
        let lufsB = doubleValue(lufs["b"]) ?? 99
        XCTAssertEqual(lufsA, -2.04, accuracy: 0.4)
        XCTAssertEqual(lufsB, -6.87, accuracy: 0.3)  // 250 Hz: K-weighting gain 0 dB, so -0.691 + 10log10(2×0.125) - 0.16 dB
        XCTAssertEqual(doubleValue(lufs["delta"]) ?? 99, lufsB - lufsA, accuracy: 0.01)

        let levels = out["levels"] as? [String: Any] ?? [:]
        let peak = levels["peak_dbfs_max"] as? [String: Any] ?? [:]
        XCTAssertEqual(doubleValue(peak["a"]) ?? 99, 0.0, accuracy: 0.05)
        XCTAssertEqual(doubleValue(peak["b"]) ?? 99, -6.02, accuracy: 0.05)
        XCTAssertEqual(doubleValue(peak["delta"]) ?? 99, -6.02, accuracy: 0.05)
        let headroom = levels["headroom_db"] as? [String: Any] ?? [:]
        XCTAssertEqual(doubleValue(headroom["delta"]) ?? 99, 6.02, accuracy: 0.05)
        let clipped = levels["clipped_samples"] as? [String: Any] ?? [:]
        XCTAssertGreaterThan(doubleValue(clipped["a"]) ?? 0, 0.0)
        XCTAssertEqual(doubleValue(clipped["b"]) ?? 99, 0.0, accuracy: 0.0001)
        XCTAssertLessThan(doubleValue(clipped["delta"]) ?? 0, 0.0)
        XCTAssertEqual(doubleValue(clipped["delta"]) ?? 99, (doubleValue(clipped["b"]) ?? 0) - (doubleValue(clipped["a"]) ?? 0), accuracy: 0.0001)

        let stereo = out["stereo"] as? [String: Any] ?? [:]
        let bal = stereo["stereo_balance_db"] as? [String: Any] ?? [:]
        XCTAssertEqual(doubleValue(bal["a"]) ?? 99, 6.02, accuracy: 0.2)
        XCTAssertEqual(doubleValue(bal["b"]) ?? 99, 0.0, accuracy: 0.05)
        XCTAssertEqual(doubleValue(bal["delta"]) ?? 99, -6.02, accuracy: 0.2)

        let spectrum = out["spectrum"] as? [String: Any] ?? [:]
        let bands = spectrum["bands"] as? [[String: Any]] ?? []
        XCTAssertEqual(bands.count, 8)
        XCTAssertEqual(bands.compactMap { $0["id"] as? String }, ["sub", "bass", "low_mid", "mid", "high_mid", "presence", "brilliance", "air"])
        let midShare = bands[3]["share_pct"] as? [String: Any] ?? [:]
        XCTAssertGreaterThan(doubleValue(midShare["a"]) ?? 0, 50.0)
        XCTAssertLessThan(doubleValue(midShare["b"]) ?? 100, 20.0)
        XCTAssertNotNil(doubleValue(midShare["delta"]))
        let dom = spectrum["dominant_band"] as? [String: Any] ?? [:]
        XCTAssertEqual(dom["a"] as? String, "mid")
        XCTAssertEqual(dom["changed"] as? Bool, true)
        let centroid = spectrum["centroid_hz"] as? [String: Any] ?? [:]
        XCTAssertEqual(doubleValue(centroid["a"]) ?? 0, 1000.0, accuracy: 60.0)
        XCTAssertLessThan(doubleValue(centroid["b"]) ?? 9999, 400.0)

        let flags = out["flags"] as? [String: Any] ?? [:]
        XCTAssertTrue((flags["a"] as? [String] ?? []).contains("clipping_detected"))
        XCTAssertFalse((flags["b"] as? [String] ?? []).contains("clipping_detected"))
        XCTAssertTrue((flags["removed"] as? [String] ?? []).contains("clipping_detected"))
        XCTAssertTrue((flags["added"] as? [String] ?? []).isEmpty)
        XCTAssertNotNil(out["summary"] as? String)
    }

    func testCompareOfIdenticalAnalysesHasZeroDeltaAndHandlesNulls() {
        let s = sineSamples(frames: 48000, frequency: 1000, ampL: 0.5, ampR: 0.5)
        let a = MixAnalyzer.analyze(left: s.0, right: s.1, durationMs: 1000)
        let out = MixAnalyzer.compare(a: a, b: a)
        let loud = out["loudness"] as? [String: Any] ?? [:]
        let lufs = loud["integrated_lufs"] as? [String: Any] ?? [:]
        XCTAssertEqual(doubleValue(lufs["delta"]) ?? 99, 0.0, accuracy: 0.0001)
        let flags = out["flags"] as? [String: Any] ?? [:]
        XCTAssertTrue((flags["added"] as? [String] ?? []).isEmpty)
        XCTAssertTrue((flags["removed"] as? [String] ?? []).isEmpty)

        // Silent range: nulls stay null in both slots and delta.
        let zeros = [Float](repeating: 0, count: 48000)
        let silent = MixAnalyzer.analyze(left: zeros, right: zeros, durationMs: 1000)
        let silentCmp = MixAnalyzer.compare(a: silent, b: a)
        let sLoud = silentCmp["loudness"] as? [String: Any] ?? [:]
        let sLufs = sLoud["integrated_lufs"] as? [String: Any] ?? [:]
        XCTAssertTrue(sLufs["a"] is NSNull)
        XCTAssertTrue(sLufs["delta"] is NSNull)
        XCTAssertNotNil(doubleValue(sLufs["b"]))
        let sFlags = silentCmp["flags"] as? [String: Any] ?? [:]
        XCTAssertTrue((sFlags["removed"] as? [String] ?? []).contains("silent_range"))
    }
    // MARK: - v0.8 tone balance, loudness guard and comparison flags

    private func mixedSamples(frames: Int, components: [(frequency: Double, amp: Float)], sampleRate: Int = 48000) -> ([Float], [Float]) {
        var l = [Float](repeating: 0, count: frames)
        var r = [Float](repeating: 0, count: frames)
        for i in 0..<frames {
            let t = Double(i) / Double(sampleRate)
            var v: Float = 0
            for c in components { v += Float(sin(2.0 * Double.pi * c.frequency * t)) * c.amp }
            l[i] = v
            r[i] = v
        }
        return (l, r)
    }

    func testAnalyzeToneBalanceAndLoudnessRangeHint() {
        let (l, r) = sineSamples(frames: 48000, frequency: 1000, ampL: 0.5, ampR: 0.5)
        let out = MixAnalyzer.analyze(left: l, right: r, durationMs: 1000)
        let tone = out["tone_balance"] as? [String: Any] ?? [:]
        XCTAssertGreaterThan(doubleValue(tone["mid_share_pct"]) ?? 0, 90.0)
        XCTAssertLessThan(doubleValue(tone["low_share_pct"]) ?? 100, 5.0)
        XCTAssertNotNil(doubleValue(tone["air_share_pct"]))
        XCTAssertNotNil(doubleValue(tone["tilt_db"]))
        XCTAssertNotNil(tone["definitions"] as? [String: Any])
        let dyn = out["dynamics"] as? [String: Any] ?? [:]
        let hint = doubleValue(dyn["loudness_range_hint_lu"])
        XCTAssertNotNil(hint)
        XCTAssertGreaterThanOrEqual(hint ?? -99, 0.0)
        let summary = out["summary"] as? String ?? ""
        XCTAssertTrue(summary.contains("tone"))

        // A low-frequency-heavy signal tilts toward low end (negative tilt_db).
        let (lowL, lowR) = sineSamples(frames: 48000, frequency: 100, ampL: 0.5, ampR: 0.5)
        let lowOut = MixAnalyzer.analyze(left: lowL, right: lowR, durationMs: 1000)
        let lowTone = lowOut["tone_balance"] as? [String: Any] ?? [:]
        XCTAssertGreaterThan(doubleValue(lowTone["low_share_pct"]) ?? 0, 90.0)
        XCTAssertLessThan(doubleValue(lowTone["tilt_db"]) ?? 99, 0.0)
    }

    func testCompareFlagsLoudnessMismatchWhenDeltaLufsExceedsThreshold() {
        let (aL, aR) = sineSamples(frames: 48000, frequency: 1000, ampL: 0.5, ampR: 0.5)
        let (bL, bR) = sineSamples(frames: 48000, frequency: 1000, ampL: 0.25, ampR: 0.25)
        let a = MixAnalyzer.analyze(left: aL, right: aR, durationMs: 1000)
        let b = MixAnalyzer.analyze(left: bL, right: bR, durationMs: 1000)
        let out = MixAnalyzer.compare(a: a, b: b)
        let flags = out["comparison_flags"] as? [String] ?? []
        XCTAssertTrue(flags.contains("loudness_mismatch"), "\(flags)")
        let guardObj = out["loudness_guard"] as? [String: Any] ?? [:]
        XCTAssertEqual(guardObj["mismatch"] as? Bool, true)
        XCTAssertEqual(doubleValue(guardObj["threshold_lu"]) ?? 0, 1.5, accuracy: 0.0001)
        XCTAssertLessThan(doubleValue(guardObj["delta_lufs"]) ?? 0, -1.5)
        let notes = out["flag_notes"] as? [String: String] ?? [:]
        XCTAssertNotNil(notes["loudness_mismatch"])
        let summary = out["summary"] as? String ?? ""
        XCTAssertTrue(summary.contains("loudness_mismatch"))
        // Same range vs itself has no comparison flags and no loudness mismatch.
        let same = MixAnalyzer.compare(a: a, b: a)
        XCTAssertTrue((same["comparison_flags"] as? [String] ?? []).isEmpty)
        XCTAssertEqual((same["loudness_guard"] as? [String: Any] ?? [:])["mismatch"] as? Bool, false)
        XCTAssertTrue((same["summary"] as? String ?? "").contains("mix_flags: none"))
    }

    func testCompareFlagsBandBuildupsAndAirGain() {
        // A: 1000 Hz only (mid-heavy). B: 100/300/3000/8000/15000 Hz mixture (low, low_mid, high_mid, brilliance, air).
        let (aL, aR) = mixedSamples(frames: 48000, components: [(1000, 0.5)])
        let (bL, bR) = mixedSamples(frames: 48000, components: [(100, 0.25), (300, 0.25), (3000, 0.25), (8000, 0.25), (15000, 0.25)])
        let a = MixAnalyzer.analyze(left: aL, right: aR, durationMs: 1000)
        let b = MixAnalyzer.analyze(left: bL, right: bR, durationMs: 1000)
        let out = MixAnalyzer.compare(a: a, b: b)
        let flags = out["comparison_flags"] as? [String] ?? []
        for expected in ["low_end_buildup", "mud_buildup", "harshness_shift", "air_gain"] {
            XCTAssertTrue(flags.contains(expected), "expected \(expected) in \(flags)")
        }
        let tone = out["tone_balance"] as? [String: Any] ?? [:]
        let low = tone["low_share_pct"] as? [String: Any] ?? [:]
        XCTAssertGreaterThan(doubleValue(low["delta"]) ?? 0, 5.0)
        let notes = out["flag_notes"] as? [String: String] ?? [:]
        XCTAssertNotNil(notes["low_end_buildup"])
    }

    func testCompareFlagsHeadroomLossMonoRegressionAndClipping() {
        let (aL, aR) = sineSamples(frames: 48000, frequency: 1000, ampL: 0.5, ampR: 0.5)
        // B: L full-scale sine, R phase-inverted at half amplitude -> clipped, 0 dBFS headroom, negative correlation.
        var bL = [Float](repeating: 0, count: 48000)
        var bR = [Float](repeating: 0, count: 48000)
        for i in 0..<48000 {
            let t = Double(i) / 48000.0
            let v = Float(sin(2.0 * Double.pi * 1000 * t))
            bL[i] = v
            bR[i] = -0.5 * v
        }
        let a = MixAnalyzer.analyze(left: aL, right: aR, durationMs: 1000)
        let b = MixAnalyzer.analyze(left: bL, right: bR, durationMs: 1000)
        let out = MixAnalyzer.compare(a: a, b: b)
        let flags = out["comparison_flags"] as? [String] ?? []
        XCTAssertTrue(flags.contains("headroom_loss"), "\(flags)")
        XCTAssertTrue(flags.contains("clipping_increase"), "\(flags)")
        XCTAssertTrue(flags.contains("mono_regression"), "\(flags)")
    }

    func testCompareFlagsCrestReductionOnClippedSquareLikeSignal() {
        let (aL, aR) = sineSamples(frames: 48000, frequency: 1000, ampL: 0.5, ampR: 0.5)
        var bL = [Float](repeating: 0, count: 48000)
        var bR = [Float](repeating: 0, count: 48000)
        for i in 0..<48000 {
            let t = Double(i) / 48000.0
            let v = max(-1.0, min(1.0, Float(sin(2.0 * Double.pi * 1000 * t)) * 4.0))
            bL[i] = v
            bR[i] = v
        }
        let a = MixAnalyzer.analyze(left: aL, right: aR, durationMs: 1000)
        let b = MixAnalyzer.analyze(left: bL, right: bR, durationMs: 1000)
        let out = MixAnalyzer.compare(a: a, b: b)
        let flags = out["comparison_flags"] as? [String] ?? []
        XCTAssertTrue(flags.contains("crest_reduction"), "\(flags)")
    }

    // MARK: - v0.9 genre target profiles (reference-free mix targets)

    func testTargetProfilesResolveAliasesAndShareCentersSumTo100() {
        XCTAssertEqual(MixAnalyzer.targetProfiles.count, 7)
        XCTAssertEqual(MixAnalyzer.targetProfileIds, ["pop", "rock", "hip_hop", "rnb", "lofi", "jazz", "edm"])
        XCTAssertEqual(MixAnalyzer.resolveTargetProfile("R&B")?.id, "rnb")
        XCTAssertEqual(MixAnalyzer.resolveTargetProfile("r and b")?.id, "rnb")
        XCTAssertEqual(MixAnalyzer.resolveTargetProfile("hip-hop")?.id, "hip_hop")
        XCTAssertEqual(MixAnalyzer.resolveTargetProfile("Hip Hop")?.id, "hip_hop")
        XCTAssertEqual(MixAnalyzer.resolveTargetProfile("lo-fi")?.id, "lofi")
        XCTAssertEqual(MixAnalyzer.resolveTargetProfile("EDM")?.id, "edm")
        XCTAssertEqual(MixAnalyzer.resolveTargetProfile("electronic")?.id, "edm")
        XCTAssertEqual(MixAnalyzer.resolveTargetProfile("JAZZ")?.id, "jazz")
        XCTAssertNil(MixAnalyzer.resolveTargetProfile(""))
        XCTAssertNil(MixAnalyzer.resolveTargetProfile("polka"))
        for p in MixAnalyzer.targetProfiles {
            let center = (p.lowMinPct + p.lowMaxPct) / 2 + (p.lowMidMinPct + p.lowMidMaxPct) / 2 + (p.midMinPct + p.midMaxPct) / 2 + (p.highMinPct + p.highMaxPct) / 2 + (p.airMinPct + p.airMaxPct) / 2
            XCTAssertEqual(center, 100.0, accuracy: 0.001, p.id)
            XCTAssertLessThan(p.tiltMinDb, p.tiltMaxDb, p.id)
        }
        let json = MixAnalyzer.targetProfilesJSON()
        XCTAssertEqual(json.count, 7)
        XCTAssertEqual(json[0]["id"] as? String, "pop")
        XCTAssertNotNil((json[0]["shares_pct"] as? [String: Any])?["low"])
        XCTAssertNotNil((json[0]["tilt_db"] as? [String: Any])?["min"])
    }

    func testAnalyzeWithTargetGenreReturnsDeterministicDeviations() {
        let (l, r) = sineSamples(frames: 48000, frequency: 1000, ampL: 0.5, ampR: 0.5)
        let plain = MixAnalyzer.analyze(left: l, right: r, durationMs: 1000)
        XCTAssertNil(plain["target_comparison"])
        let out = MixAnalyzer.analyze(left: l, right: r, durationMs: 1000, targetGenre: "R&B")
        let target = out["target_comparison"] as? [String: Any] ?? [:]
        XCTAssertEqual(target["genre"] as? String, "rnb")
        XCTAssertEqual(target["display_name"] as? String, "R&B")
        XCTAssertEqual(target["matched"] as? Bool, false)
        let metrics = target["metrics"] as? [String: Any] ?? [:]
        let midRow = metrics["mid_share_pct"] as? [String: Any] ?? [:]
        XCTAssertEqual(midRow["status"] as? String, "above")
        XCTAssertEqual(doubleValue(midRow["measured"]) ?? 0, 100.0, accuracy: 1.0)
        XCTAssertEqual(doubleValue(midRow["target_center"]) ?? 0, 26.0, accuracy: 0.01)
        let lowRow = metrics["low_share_pct"] as? [String: Any] ?? [:]
        XCTAssertEqual(lowRow["status"] as? String, "below")
        let flags = target["flags"] as? [String] ?? []
        XCTAssertTrue(flags.contains("mid_share_pct_above_target"), "\(flags)")
        XCTAssertTrue(flags.contains("low_share_pct_below_target"), "\(flags)")
        let deviations = target["deviations"] as? [[String: Any]] ?? []
        let midDev = deviations.first { ($0["metric"] as? String) == "mid_share_pct" }
        XCTAssertEqual(midDev?["direction"] as? String, "above")
        XCTAssertTrue((midDev?["text"] as? String ?? "").hasPrefix("mid +"), "\(midDev ?? [:])")
        XCTAssertTrue((midDev?["text"] as? String ?? "").contains("above rnb target"))
        let summary = out["summary"] as? String ?? ""
        XCTAssertTrue(summary.contains("target(rnb):"), summary)
        // Unknown genre is ignored (no target_comparison) by the analyzer itself.
        let unknown = MixAnalyzer.analyze(left: l, right: r, durationMs: 1000, targetGenre: "polka")
        XCTAssertNil(unknown["target_comparison"])
    }

    func testCompareToTargetWithinRangesReportsMatched() {
        let (l, r) = sineSamples(frames: 48000, frequency: 1000, ampL: 0.5, ampR: 0.5)
        var analysis = MixAnalyzer.analyze(left: l, right: r, durationMs: 1000)
        analysis["tone_balance"] = [
            "low_share_pct": 26.0, "low_mid_share_pct": 15.0, "mid_share_pct": 28.0,
            "high_share_pct": 18.0, "air_share_pct": 13.0, "tilt_db": 10.0 * log10(31.0 / 26.0)
        ] as [String: Any]
        analysis["loudness"] = ["integrated_lufs": -13.0]
        analysis["levels"] = ["crest_factor_db": 10.0]
        let pop = MixAnalyzer.resolveTargetProfile("pop")!
        let target = MixAnalyzer.compareToTarget(analysis: analysis, profile: pop)
        XCTAssertEqual(target["matched"] as? Bool, true)
        XCTAssertEqual(target["deviation_count"] as? Int, 0)
        XCTAssertTrue((target["flags"] as? [String] ?? []).isEmpty)
        XCTAssertTrue((target["summary"] as? String ?? "").contains("all measured metrics within target ranges"))
    }

    // MARK: - v0.10 target convergence (compare_ranges + target_genre) and actionable_hints

    private func syntheticTargetAnalysis(low: Double, lowMid: Double, mid: Double, high: Double, air: Double, lufs: Double, crest: Double) -> [String: Any] {
        let tilt = 10.0 * log10((high + air) / low)
        return [
            "tone_balance": [
                "low_share_pct": low, "low_mid_share_pct": lowMid, "mid_share_pct": mid,
                "high_share_pct": high, "air_share_pct": air, "tilt_db": tilt
            ] as [String: Any],
            "loudness": ["integrated_lufs": lufs] as [String: Any],
            "levels": [
                "crest_factor_db": crest, "headroom_db": 3.0, "clipped_samples": 0,
                "peak_dbfs": ["max": -3.0] as [String: Any]
            ] as [String: Any],
            "stereo": [
                "phase_correlation": 0.8, "mono_sum_loss_db": -0.5,
                "stereo_balance_db": 0.0, "side_mid_ratio_db": -9.0
            ] as [String: Any],
            "flags": [String]()
        ] as [String: Any]
    }

    func testTargetConvergenceJudgesImprovedAndRegressedMetricsDeterministically() {
        let pop = MixAnalyzer.resolveTargetProfile("pop")!
        // A: every metric out of range. B: closer — low 33 (+3 above 30) and mid 36 (+4 above 32) stay above pop range.
        // C: low / loudness / tilt pushed further past B.
        let a = syntheticTargetAnalysis(low: 40, lowMid: 5, mid: 40, high: 10, air: 5, lufs: -5, crest: 5)
        let b = syntheticTargetAnalysis(low: 33, lowMid: 12, mid: 36, high: 18, air: 13, lufs: -12, crest: 10)
        let c = syntheticTargetAnalysis(low: 45, lowMid: 12, mid: 36, high: 18, air: 13, lufs: -4, crest: 10)

        let ab = MixAnalyzer.targetConvergence(a: a, b: b, profile: pop)
        XCTAssertEqual(ab["genre"] as? String, "pop")
        let da = doubleValue(ab["distance_a"]) ?? -1
        let db = doubleValue(ab["distance_b"]) ?? -1
        XCTAssertGreaterThan(da, 0.0)
        // low: (33−30)/8 = 0.375; mid: (36−32)/8 = 0.5; every other metric is within range.
        XCTAssertEqual(db, 0.875, accuracy: 0.001)
        XCTAssertEqual(doubleValue(ab["delta_distance"]) ?? 9, db - da, accuracy: 0.001)
        XCTAssertEqual(ab["converged"] as? Bool, true)
        XCTAssertEqual(ab["b_within_target"] as? Bool, false)
        XCTAssertEqual(ab["a_within_target"] as? Bool, false)
        XCTAssertEqual(ab["measured_metric_count"] as? Int, 8)
        XCTAssertEqual(ab["improved_metrics"] as? [String], [
            "low_share_pct", "low_mid_share_pct", "mid_share_pct", "high_share_pct",
            "air_share_pct", "tilt_db", "integrated_lufs", "crest_factor_db"
        ])
        XCTAssertTrue((ab["regressed_metrics"] as? [String] ?? []).isEmpty)
        let metricDistances = ab["metric_distances"] as? [String: Any] ?? [:]
        let lowRow = metricDistances["low_share_pct"] as? [String: Any] ?? [:]
        // low target 22–30 (width 8): A 40 → (40−30)/8 = 1.25; B 33 → (33−30)/8 = 0.375
        XCTAssertEqual(doubleValue(lowRow["distance_a"]) ?? 0, 1.25, accuracy: 0.001)
        XCTAssertEqual(doubleValue(lowRow["distance_b"]) ?? 0, 0.375, accuracy: 0.001)
        XCTAssertEqual(doubleValue(lowRow["delta_distance"]) ?? 9, -0.875, accuracy: 0.001)
        let abSummary = ab["summary"] as? String ?? ""
        XCTAssertTrue(abSummary.contains("target(pop) convergence:"), abSummary)
        XCTAssertTrue(abSummary.contains("converged: true"), abSummary)
        XCTAssertNotNil((ab["definition"] as? [String: Any])?["distance"])

        // B → C moves away from the target on low, tilt and loudness.
        let bc = MixAnalyzer.targetConvergence(a: b, b: c, profile: pop)
        XCTAssertEqual(bc["converged"] as? Bool, false)
        let regressed = bc["regressed_metrics"] as? [String] ?? []
        XCTAssertTrue(regressed.contains("low_share_pct"), "\(regressed)")
        XCTAssertTrue(regressed.contains("tilt_db"), "\(regressed)")
        XCTAssertTrue(regressed.contains("integrated_lufs"), "\(regressed)")
        XCTAssertTrue((bc["improved_metrics"] as? [String] ?? []).isEmpty)
        XCTAssertGreaterThan(doubleValue(bc["delta_distance"]) ?? 0, 0.0)

        // Identical out-of-range analyses: no change, not converged.
        let aa = MixAnalyzer.targetConvergence(a: a, b: a, profile: pop)
        XCTAssertEqual(doubleValue(aa["delta_distance"]) ?? 9, 0.0, accuracy: 0.0001)
        XCTAssertEqual(aa["converged"] as? Bool, false)
        XCTAssertTrue((aa["improved_metrics"] as? [String] ?? []).isEmpty)
        XCTAssertTrue((aa["regressed_metrics"] as? [String] ?? []).isEmpty)

        // Both within target: converged true with zero distance.
        let within = syntheticTargetAnalysis(low: 26, lowMid: 15, mid: 28, high: 18, air: 13, lufs: -13, crest: 10)
        let ww = MixAnalyzer.targetConvergence(a: within, b: within, profile: pop)
        XCTAssertEqual(doubleValue(ww["distance_a"]) ?? 9, 0.0, accuracy: 0.0001)
        XCTAssertEqual(ww["converged"] as? Bool, true)
        XCTAssertEqual(ww["a_within_target"] as? Bool, true)
        XCTAssertEqual(ww["b_within_target"] as? Bool, true)
    }

    func testCompareWithTargetGenreAppendsTargetConvergence() {
        let aS = sineSamples(frames: 48000, frequency: 250, ampL: 0.5, ampR: 0.5)   // loudness −6.87 LUFS (above R&B range)
        let bS = sineSamples(frames: 48000, frequency: 250, ampL: 0.25, ampR: 0.25) // −12.89 LUFS (within R&B range)
        let a = MixAnalyzer.analyze(left: aS.0, right: aS.1, durationMs: 1000)
        let b = MixAnalyzer.analyze(left: bS.0, right: bS.1, durationMs: 1000)
        let plain = MixAnalyzer.compare(a: a, b: b)
        XCTAssertNil(plain["target_convergence"])

        let cmp = MixAnalyzer.compare(a: a, b: b, targetGenre: "R&B")
        let tc = cmp["target_convergence"] as? [String: Any] ?? [:]
        XCTAssertEqual(tc["genre"] as? String, "rnb")
        XCTAssertEqual(tc["display_name"] as? String, "R&B")
        let da = doubleValue(tc["distance_a"]) ?? -1
        let db = doubleValue(tc["distance_b"]) ?? -1
        XCTAssertEqual(doubleValue(tc["delta_distance"]) ?? 9, db - da, accuracy: 0.001)
        // The only change is loudness (−6.87 → −12.89 LUFS, inside −15..−11): improved and converged.
        XCTAssertEqual(tc["improved_metrics"] as? [String], ["integrated_lufs"])
        XCTAssertTrue((tc["regressed_metrics"] as? [String] ?? []).isEmpty)
        XCTAssertEqual(tc["converged"] as? Bool, true)
        XCTAssertEqual(tc["b_within_target"] as? Bool, false, "shared band shares stay out of target")
        XCTAssertLessThan(doubleValue(tc["delta_distance"]) ?? 1, 0.0)
        XCTAssertTrue((tc["summary"] as? String ?? "").contains("target(rnb) convergence:"))
        XCTAssertTrue((cmp["summary"] as? String ?? "").contains("target(rnb) convergence:"))
        XCTAssertNotNil((cmp["method"] as? [String: Any])?["target_convergence"])

        // Alias resolves to the same genre; unknown genre is ignored by the analyzer itself.
        let alias = MixAnalyzer.compare(a: a, b: b, targetGenre: "r and b")
        XCTAssertEqual((alias["target_convergence"] as? [String: Any])?["genre"] as? String, "rnb")
        let unknown = MixAnalyzer.compare(a: a, b: b, targetGenre: "polka")
        XCTAssertNil(unknown["target_convergence"])
    }

    func testAnalyzeTargetGenreAddsActionableHints() {
        // 1 kHz sine at 0 dBFS peak: mid above target, low below, low headroom, stereo imbalance.
        let (l, r) = sineSamples(frames: 48000, frequency: 1000, ampL: 1.0, ampR: 0.5)
        let out = MixAnalyzer.analyze(left: l, right: r, durationMs: 1000, targetGenre: "R&B")
        let target = out["target_comparison"] as? [String: Any] ?? [:]
        let hints = target["actionable_hints"] as? [String] ?? []
        XCTAssertFalse(hints.isEmpty)
        XCTAssertTrue(hints.contains { $0.contains("중역 mid(500–2000 Hz) share") && $0.contains("초과") }, "\(hints)")
        XCTAssertTrue(hints.contains { $0.contains("저역 low(20–250 Hz)") && $0.contains("부족") }, "\(hints)")
        XCTAssertTrue(hints.contains { $0.contains("스펙트럴 tilt") }, "\(hints)")
        XCTAssertTrue(hints.contains { $0.contains("통합 라우드니스") }, "\(hints)")
        XCTAssertTrue(hints.contains { $0.contains("크레스트 팩터") }, "\(hints)")
        XCTAssertTrue(hints.contains { $0.contains("low_headroom") || $0.contains("clipping_detected") }, "\(hints)")
        XCTAssertTrue(hints.contains { $0.contains("stereo_imbalance") }, "\(hints)")
        XCTAssertTrue(hints.last?.contains("compare_ranges(target_genre: \"R&B\")") ?? false, "\(hints.last ?? "")")
        let definitions = target["definitions"] as? [String: Any] ?? [:]
        XCTAssertNotNil(definitions["actionable_hints"] as? String)

        // Clipping + DC + imbalance hints cite the measured numbers (no causal claim).
        let flat = [Float](repeating: 1.0, count: 24000)
        let dcRight = [Float](repeating: 0.005, count: 24000)
        let clipped = MixAnalyzer.analyze(left: flat, right: dcRight, durationMs: 500, targetGenre: "pop")
        let clippedHints = (clipped["target_comparison"] as? [String: Any] ?? [:])["actionable_hints"] as? [String] ?? []
        XCTAssertTrue(clippedHints.contains { $0.contains("클리핑 경고 clipping_detected") && $0.contains("클리핑 샘플 24000개") }, "\(clippedHints)")
        XCTAssertTrue(clippedHints.contains { $0.contains("헤드룸 경고 low_headroom") }, "\(clippedHints)")
        XCTAssertTrue(clippedHints.contains { $0.contains("DC 오프셋 경고 dc_offset") }, "\(clippedHints)")
        XCTAssertTrue(clippedHints.contains { $0.contains("스테레오 밸런스 경고 stereo_imbalance") }, "\(clippedHints)")

        // Silent range: no measurable metrics, one silent hint plus the follow-up compare hint.
        let zeros = [Float](repeating: 0, count: 24000)
        let silent = MixAnalyzer.analyze(left: zeros, right: zeros, durationMs: 500, targetGenre: "pop")
        let silentTarget = silent["target_comparison"] as? [String: Any] ?? [:]
        let silentHints = silentTarget["actionable_hints"] as? [String] ?? []
        XCTAssertEqual(silentHints.count, 2, "\(silentHints)")
        XCTAssertTrue(silentHints.contains { $0.contains("무음 구간 silent_range") }, "\(silentHints)")
        XCTAssertFalse(silentHints.contains { $0.contains("중역 mid") }, "\(silentHints)")
        XCTAssertEqual(silentTarget["measured_metric_count"] as? Int, 0)
        XCTAssertTrue((silentTarget["summary"] as? String ?? "").contains("no measurable metrics"))
    }
}
