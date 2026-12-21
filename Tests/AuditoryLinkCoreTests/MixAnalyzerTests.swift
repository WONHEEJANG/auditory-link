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
}
