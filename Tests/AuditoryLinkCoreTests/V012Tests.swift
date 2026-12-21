import XCTest
@testable import AuditoryLinkCore

// MARK: - v0.12 helpers

private func v012Double(_ any: Any?) -> Double? {
    if let n = any as? NSNumber { return n.doubleValue }
    if let d = any as? Double { return d }
    return nil
}

private func v012Sine(frames: Int, frequency: Double, ampL: Float, ampR: Float, phaseR: Double = 0.0, sampleRate: Int = 48000) -> ([Float], [Float]) {
    var l = [Float](repeating: 0, count: frames)
    var r = [Float](repeating: 0, count: frames)
    for i in 0..<frames {
        let t = Double(i) / Double(sampleRate)
        let a = sin(2.0 * Double.pi * frequency * t)
        let b = sin(2.0 * Double.pi * frequency * t + phaseR)
        l[i] = Float(a) * ampL
        r[i] = Float(b) * ampR
    }
    return (l, r)
}

private func v012Noise(frames: Int, amp: Float, seed: UInt64 = 0x12345678) -> ([Float], [Float]) {
    var state = seed
    func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        let x = Double((state >> 33) & 0x7fffffff) / Double(0x7fffffff)
        return x * 2.0 - 1.0
    }
    var l = [Float](repeating: 0, count: frames)
    var r = [Float](repeating: 0, count: frames)
    for i in 0..<frames {
        let v = Float(next() * Double(amp))
        l[i] = v
        r[i] = v
    }
    return (l, r)
}

private func v012Le16(_ v: UInt16) -> Data {
    var x = v.littleEndian
    return Data(bytes: &x, count: 2)
}

private func v012Le32(_ v: UInt32) -> Data {
    var x = v.littleEndian
    return Data(bytes: &x, count: 4)
}

/// Minimal 16-bit PCM WAV writer for arbitrary sample rates / channel counts (test only).
private func v012WAVData(sampleRate: Int, channels: Int, seconds: Double, frequency: Double, amp: Float) -> Data {
    let frames = Int(Double(sampleRate) * seconds)
    let dataSize = frames * channels * 2
    let byteRate = sampleRate * channels * 2
    var data = Data()
    data.append(contentsOf: Array("RIFF".utf8))
    data.append(v012Le32(UInt32(36 + dataSize)))
    data.append(contentsOf: Array("WAVE".utf8))
    data.append(contentsOf: Array("fmt ".utf8))
    data.append(v012Le32(16))
    data.append(v012Le16(1))
    data.append(v012Le16(UInt16(channels)))
    data.append(v012Le32(UInt32(sampleRate)))
    data.append(v012Le32(UInt32(byteRate)))
    data.append(v012Le16(UInt16(channels * 2)))
    data.append(v012Le16(16))
    data.append(contentsOf: Array("data".utf8))
    data.append(v012Le32(UInt32(dataSize)))
    for i in 0..<frames {
        let v = sin(2.0 * Double.pi * frequency * Double(i) / Double(sampleRate))
        for c in 0..<channels {
            let chAmp = c == 0 ? Double(amp) : Double(amp) * 0.5
            let s = Int16(max(-32768, min(32767, (v * chAmp * 32767.0).rounded())))
            data.append(v012Le16(UInt16(bitPattern: s)))
        }
    }
    return data
}

// MARK: - AudioFileLoader

final class AudioFileLoaderTests: XCTestCase {

    func testLoad48kWAVReturnsStereoFrames() throws {
        let (l, r) = v012Sine(frames: 48000, frequency: 1000, ampL: 0.5, ampR: 0.25)
        let wav = WAVEncoder.encode16(left: l, right: r)
        let url = writeTempFileData(wav, name: "ref-48k.wav")
        let loaded = try AudioFileLoader.load(path: url.path)
        XCTAssertEqual(Double(loaded.frameCount), 48000, accuracy: 4)
        XCTAssertEqual(loaded.sampleRate, 48000)
        XCTAssertEqual(loaded.sourceSampleRate, 48000, accuracy: 0.01)
        XCTAssertEqual(loaded.sourceChannels, 2)
        XCTAssertFalse(loaded.resampled)
        XCTAssertEqual(loaded.startSec, 0.0, accuracy: 0.001)
        XCTAssertEqual(loaded.endSec, 1.0, accuracy: 0.01)
        let peakL = loaded.left.map { abs($0) }.max() ?? 0
        let peakR = loaded.right.map { abs($0) }.max() ?? 0
        XCTAssertEqual(Double(peakL), 0.5, accuracy: 0.02)
        XCTAssertEqual(Double(peakR), 0.25, accuracy: 0.02)
        XCTAssertEqual(Double(loaded.durationMs), 1000, accuracy: 2)
    }

    func testResamples44kAndHonorsSelectionRange() throws {
        let wav = v012WAVData(sampleRate: 44100, channels: 2, seconds: 2.0, frequency: 1000, amp: 0.4)
        let url = writeTempFileData(wav, name: "ref-44k.wav")
        let loaded = try AudioFileLoader.load(path: url.path, startSec: 0.5, endSec: 1.5)
        XCTAssertTrue(loaded.resampled)
        XCTAssertEqual(loaded.sourceSampleRate, 44100, accuracy: 1.0)
        XCTAssertEqual(Double(loaded.frameCount), 48000, accuracy: 400)
        XCTAssertEqual(loaded.startSec, 0.5, accuracy: 0.01)
        XCTAssertEqual(loaded.endSec, 1.5, accuracy: 0.02)
        let peakL = loaded.left.map { abs($0) }.max() ?? 0
        XCTAssertEqual(Double(peakL), 0.4, accuracy: 0.05)
        // Outside the selected segment: the file is 2 s, but we only got ~1 s.
        XCTAssertLessThan(loaded.frameCount, 50000)
    }

    func testMonoFileIsDuplicatedToStereo() throws {
        let wav = v012WAVData(sampleRate: 48000, channels: 1, seconds: 1.0, frequency: 1000, amp: 0.5)
        let url = writeTempFileData(wav, name: "ref-mono.wav")
        let loaded = try AudioFileLoader.load(path: url.path)
        XCTAssertEqual(loaded.sourceChannels, 1)
        XCTAssertEqual(Double(loaded.frameCount), 48000, accuracy: 4)
        let out = MixAnalyzer.analyze(left: loaded.left, right: loaded.right, durationMs: loaded.durationMs)
        let stereo = out["stereo"] as? [String: Any] ?? [:]
        XCTAssertEqual(v012Double(stereo["phase_correlation"]) ?? 9, 1.0, accuracy: 0.01)
    }

    func testRejectsUnsupportedMissingAndInvalidRanges() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("al-v012-missing-\(UUID().uuidString).wav").path
        XCTAssertThrowsError(try AudioFileLoader.load(path: missing)) { err in
            XCTAssertEqual((err as? AudioReferenceError)?.code, "reference_not_found")
        }
        let txt = writeTempFileText("not audio", name: "ref.txt")
        XCTAssertThrowsError(try AudioFileLoader.load(path: txt.path)) { err in
            XCTAssertEqual((err as? AudioReferenceError)?.code, "reference_unsupported_format")
        }
        let wav = WAVEncoder.encode16(left: [Float](repeating: 0.1, count: 48000), right: [Float](repeating: 0.1, count: 48000))
        let url = writeTempFileData(wav, name: "ref-1s.wav")
        XCTAssertThrowsError(try AudioFileLoader.load(path: url.path, startSec: 5.0)) { err in
            XCTAssertEqual((err as? AudioReferenceError)?.code, "reference_invalid_range")
        }
        XCTAssertThrowsError(try AudioFileLoader.load(path: url.path, startSec: 0.8, endSec: 0.4)) { err in
            XCTAssertEqual((err as? AudioReferenceError)?.code, "reference_invalid_range")
        }
        XCTAssertThrowsError(try AudioFileLoader.load(path: url.path, startSec: -1.0)) { err in
            XCTAssertEqual((err as? AudioReferenceError)?.code, "reference_invalid_range")
        }
    }
}

// MARK: - spectral_issues / mono_compatibility

final class SpectralMonoV012Tests: XCTestCase {

    private func codes(_ out: [String: Any]) -> [String] {
        let si = out["spectral_issues"] as? [String: Any] ?? [:]
        return si["codes"] as? [String] ?? []
    }

    private func issue(_ out: [String: Any], code: String) -> [String: Any]? {
        let si = out["spectral_issues"] as? [String: Any] ?? [:]
        let rows = si["issues"] as? [[String: Any]] ?? []
        return rows.first { ($0["code"] as? String) == code }
    }

    func testAnalyzeAddsThirdOctaveSpectralIssuesAndMonoCompatibility() {
        let (l, r) = v012Sine(frames: 48000, frequency: 1000, ampL: 0.5, ampR: 0.5)
        let out = MixAnalyzer.analyze(left: l, right: r, durationMs: 1000)
        let spectrum = out["spectrum"] as? [String: Any] ?? [:]
        XCTAssertEqual(spectrum["third_octave_band_count"] as? Int, 30)
        let to = spectrum["third_octave_bands"] as? [[String: Any]] ?? []
        XCTAssertEqual(to.count, 30)
        XCTAssertEqual(v012Double(to.first?["center_hz"]) ?? 0, 25.0, accuracy: 0.01)
        XCTAssertEqual(v012Double(to.last?["center_hz"]) ?? 0, 20000.0, accuracy: 0.01)
        // The 1 kHz band carries essentially all energy for a 1 kHz sine.
        let band1k = to.first { (v012Double($0["center_hz"]) ?? 0) == 1000.0 } ?? [:]
        XCTAssertGreaterThan(v012Double(band1k["share_pct"]) ?? 0, 95.0)

        let si = out["spectral_issues"] as? [String: Any] ?? [:]
        XCTAssertEqual(si["detected"] as? Bool, true, "pure 1 kHz sine is a narrow resonance spike")
        XCTAssertNotNil(si["sub_bass"] as? [String: Any])
        XCTAssertNotNil(si["thresholds"] as? [String: Any])

        let mc = out["mono_compatibility"] as? [String: Any] ?? [:]
        XCTAssertEqual(mc["rating"] as? String, "good")
        let rows = mc["band_losses"] as? [[String: Any]] ?? []
        XCTAssertEqual(rows.count, 8)
        XCTAssertEqual(rows.compactMap { $0["id"] as? String }, ["sub", "bass", "low_mid", "mid", "high_mid", "presence", "brilliance", "air"])
        // Identical L/R: mono sum has the same energy as stereo → ~0 dB loss in the mid band.
        let midRow = rows[3]
        XCTAssertEqual(v012Double(midRow["mono_loss_db"]) ?? 99, 0.0, accuracy: 0.05)
        let hints = out["actionable_hints"] as? [String] ?? []
        XCTAssertFalse(hints.isEmpty)
    }

    func testWhiteNoiseHasNoSpectralIssuesOrMonoWarnings() {
        let (nl, nr) = v012Noise(frames: 144000, amp: 0.2)
        let out = MixAnalyzer.analyze(left: nl, right: nr, durationMs: 3000)
        let si = out["spectral_issues"] as? [String: Any] ?? [:]
        let issueList: Any = si["issues"] ?? []
        XCTAssertEqual(si["detected"] as? Bool, false, "\(issueList)")
        XCTAssertEqual(si["count"] as? Int, 0)
        let mc = out["mono_compatibility"] as? [String: Any] ?? [:]
        XCTAssertEqual(mc["rating"] as? String, "good")
        let hints = out["actionable_hints"] as? [String] ?? []
        XCTAssertTrue(hints.contains { $0.contains("경고·안전 플래그가 없습니다") }, "\(hints)")
    }

    func testBoxinessPeakAt315HzIsDetectedWithHint() {
        let n = 96000
        let (nl, nr) = v012Noise(frames: n, amp: 0.05)
        let (sl, sr) = v012Sine(frames: n, frequency: 315, ampL: 0.2, ampR: 0.2)
        let l = zip(nl, sl).map { $0 + $1 }
        let r = zip(nr, sr).map { $0 + $1 }
        let out = MixAnalyzer.analyze(left: l, right: r, durationMs: 2000)
        XCTAssertTrue(codes(out).contains("boxiness"), "\(codes(out))")
        let iss = issue(out, code: "boxiness") ?? [:]
        XCTAssertEqual(v012Double(iss["peak_center_hz"]) ?? 0, 315.0, accuracy: 0.1)
        XCTAssertEqual(iss["type"] as? String, "resonance_peak")
        XCTAssertGreaterThan(v012Double(iss["prominence_db"]) ?? 0, 6.0)
        let hints = out["actionable_hints"] as? [String] ?? []
        XCTAssertTrue(hints.contains { $0.contains("boxiness") && $0.contains("315 Hz") }, "\(hints)")
        XCTAssertTrue((out["summary"] as? String ?? "").contains("spectral_issues: "), "\(out["summary"] ?? "")")
    }

    func testHarshnessAndSibilancePeakAt6kHzAreDetected() {
        let n = 96000
        let (nl, nr) = v012Noise(frames: n, amp: 0.05)
        let (sl, sr) = v012Sine(frames: n, frequency: 6000, ampL: 0.2, ampR: 0.2)
        let l = zip(nl, sl).map { $0 + $1 }
        let r = zip(nr, sr).map { $0 + $1 }
        let out = MixAnalyzer.analyze(left: l, right: r, durationMs: 2000)
        XCTAssertTrue(codes(out).contains("harshness"), "\(codes(out))")
        XCTAssertTrue(codes(out).contains("sibilance"), "\(codes(out))")
        let harsh = issue(out, code: "harshness") ?? [:]
        XCTAssertEqual(v012Double(harsh["peak_center_hz"]) ?? 0, 6300.0, accuracy: 0.1)
        let sib = issue(out, code: "sibilance") ?? [:]
        XCTAssertEqual(v012Double(sib["threshold_db"]) ?? 0, MixAnalyzer.sibilanceProminenceThresholdDb, accuracy: 0.01)
        let hints = out["actionable_hints"] as? [String] ?? []
        XCTAssertTrue(hints.contains { $0.contains("harshness") }, "\(hints)")
        XCTAssertTrue(hints.contains { $0.contains("sibilance") }, "\(hints)")
    }

    func testOutOfPhaseSubBassIsDetectedAsPoorMonoCompatibility() {
        let (l, r) = v012Sine(frames: 48000, frequency: 60, ampL: 0.5, ampR: -0.5)
        let out = MixAnalyzer.analyze(left: l, right: r, durationMs: 1000)
        XCTAssertTrue(codes(out).contains("sub_bass_phase_cancellation"), "\(codes(out))")
        let iss = issue(out, code: "sub_bass_phase_cancellation") ?? [:]
        XCTAssertEqual(iss["severity"] as? String, "high")
        XCTAssertLessThan(v012Double(iss["sub_bass_correlation"]) ?? 0, 0.0)

        let mc = out["mono_compatibility"] as? [String: Any] ?? [:]
        XCTAssertEqual(mc["rating"] as? String, "poor")
        XCTAssertTrue((mc["problem_bands"] as? [String] ?? []).contains("sub"), "\(mc["problem_bands"] ?? [])")
        let rows = mc["band_losses"] as? [[String: Any]] ?? []
        let subRow = rows.first { ($0["id"] as? String) == "sub" } ?? [:]
        XCTAssertEqual(subRow["cancelled"] as? Bool, true)
        let hints = out["actionable_hints"] as? [String] ?? []
        XCTAssertTrue(hints.contains { $0.contains("sub_bass_phase_cancellation") }, "\(hints)")
        XCTAssertTrue(hints.contains { $0.contains("모노 호환성 poor") }, "\(hints)")
    }

    func testPartiallyDecorrelatedSubBassIsCautionNotPoor() {
        // 80° phase offset at 60 Hz: correlation ≈ cos 80° ≈ 0.17 (< 0.3 sub threshold, < 0.5 mono caution), > 0.
        let (l, r) = v012Sine(frames: 48000, frequency: 60, ampL: 0.5, ampR: 0.5, phaseR: 80.0 * Double.pi / 180.0)
        let out = MixAnalyzer.analyze(left: l, right: r, durationMs: 1000)
        let mc = out["mono_compatibility"] as? [String: Any] ?? [:]
        XCTAssertEqual(mc["rating"] as? String, "caution", "\(mc)")
        XCTAssertTrue((mc["flags"] as? [String] ?? []).contains("sub_bass_correlation_low"), "\(mc["flags"] ?? [])")
        XCTAssertTrue(codes(out).contains("sub_bass_phase_cancellation"), "\(codes(out))")
        let iss = issue(out, code: "sub_bass_phase_cancellation") ?? [:]
        XCTAssertEqual(iss["severity"] as? String, "moderate")
        let hints = out["actionable_hints"] as? [String] ?? []
        XCTAssertTrue(hints.contains { $0.contains("모노 호환성 caution") }, "\(hints)")
    }

    func testSilentRangeYieldsNoIssuesAndUnknownMono() {
        let zeros = [Float](repeating: 0, count: 24000)
        let out = MixAnalyzer.analyze(left: zeros, right: zeros, durationMs: 500)
        let si = out["spectral_issues"] as? [String: Any] ?? [:]
        XCTAssertEqual(si["detected"] as? Bool, false)
        let mc = out["mono_compatibility"] as? [String: Any] ?? [:]
        XCTAssertEqual(mc["rating"] as? String, "unknown")
        let hints = out["actionable_hints"] as? [String] ?? []
        XCTAssertTrue(hints.contains { $0.contains("silent_range") }, "\(hints)")
        XCTAssertFalse(hints.contains { $0.contains("모노 호환성") }, "\(hints)")
    }
}

// MARK: - reference comparison / convergence

final class ReferenceComparisonV012Tests: XCTestCase {

    private func analyzeSine(frequency: Double, amp: Float, seconds: Double = 1.0) -> [String: Any] {
        let (l, r) = v012Sine(frames: Int(seconds * 48000), frequency: frequency, ampL: amp, ampR: amp)
        return MixAnalyzer.analyze(left: l, right: r, durationMs: Int(seconds * 1000))
    }

    func testLevelOnlyDifferenceVanishesAfterLufsMatching() {
        let mix = analyzeSine(frequency: 1000, amp: 0.25)
        let ref = analyzeSine(frequency: 1000, amp: 0.5)
        let cmp = MixAnalyzer.referenceComparison(mix: mix, reference: ref, referenceInfo: ["file_name": "ref.wav", "start_sec": 0.0, "end_sec": 1.0])
        let lm = cmp["loudness_matching"] as? [String: Any] ?? [:]
        XCTAssertEqual(v012Double(lm["delta_lufs"]) ?? 0, -6.02, accuracy: 0.4)
        XCTAssertEqual(v012Double(lm["gain_to_match_ref_db"]) ?? 0, 6.02, accuracy: 0.4)
        let rows = cmp["bands_8"] as? [[String: Any]] ?? []
        XCTAssertEqual(rows.count, 8)
        let midRow = rows.first { ($0["id"] as? String) == "mid" } ?? [:]
        XCTAssertEqual(v012Double(midRow["delta_db"]) ?? 99, 0.0, accuracy: 0.5)
        XCTAssertLessThan(v012Double(cmp["bands_8_distance_rms_db"]) ?? 99, 1.0)
        let third = cmp["third_octave"] as? [String: Any] ?? [:]
        XCTAssertEqual(third["band_count"] as? Int, 30)
        XCTAssertNotNil(third["largest_deltas"] as? [[String: Any]])
        let dyn = cmp["dynamics"] as? [String: Any] ?? [:]
        let crest = dyn["crest_factor_db"] as? [String: Any] ?? [:]
        XCTAssertEqual(v012Double(crest["delta"]) ?? 99, 0.0, accuracy: 0.3)
        let summary = cmp["summary"] as? String ?? ""
        XCTAssertTrue(summary.contains("ref \"ref.wav\""), summary)
        XCTAssertTrue(summary.contains("8밴드"), summary)
    }

    func testMajorBandShiftSignAndFlags() {
        let mix = analyzeSine(frequency: 250, amp: 0.5)
        let ref = analyzeSine(frequency: 1000, amp: 0.5)
        let cmp = MixAnalyzer.referenceComparison(mix: mix, reference: ref, referenceInfo: ["file_name": "ref.wav"])
        let rows = cmp["bands_8"] as? [[String: Any]] ?? []
        let bass = rows.first { ($0["id"] as? String) == "bass" } ?? [:]
        let mid = rows.first { ($0["id"] as? String) == "mid" } ?? [:]
        XCTAssertGreaterThan(v012Double(bass["delta_db"]) ?? 0, 10.0, "250 Hz mix is louder in bass at matched loudness")
        XCTAssertLessThan(v012Double(mid["delta_db"]) ?? 0, -10.0, "mix is far quieter in mid")
        XCTAssertTrue((cmp["bands_above_reference"] as? [String] ?? []).contains("bass"))
        XCTAssertTrue((cmp["bands_below_reference"] as? [String] ?? []).contains("mid"))
        let flags = cmp["flags"] as? [String] ?? []
        XCTAssertTrue(flags.contains("mix_bands_above_reference"), "\(flags)")
        XCTAssertTrue(flags.contains("mix_bands_below_reference"), "\(flags)")
        let third = cmp["third_octave"] as? [String: Any] ?? [:]
        let largest = third["largest_deltas"] as? [[String: Any]] ?? []
        XCTAssertFalse(largest.isEmpty)
        XCTAssertEqual(v012Double(largest.first?["abs_delta_db"]) ?? 0, v012Double(largest.first?["delta_db"]).map { abs($0) } ?? -1, accuracy: 0.02)
    }

    func testReferenceConvergenceJudgesAtoBProximityToReference() {
        let a = analyzeSine(frequency: 250, amp: 0.5)
        let b = analyzeSine(frequency: 1000, amp: 0.5)
        let ref = analyzeSine(frequency: 1000, amp: 0.5)
        let conv = MixAnalyzer.referenceConvergence(a: a, b: b, reference: ref, referenceInfo: ["file_name": "ref.wav"])
        XCTAssertEqual(conv["converged"] as? Bool, true)
        let da = v012Double(conv["distance_a_db"]) ?? -1
        let db = v012Double(conv["distance_b_db"]) ?? -1
        XCTAssertGreaterThan(da, 5.0)
        XCTAssertLessThan(db, 1.0)
        XCTAssertEqual(v012Double(conv["delta_distance_db"]) ?? 9, db - da, accuracy: 0.02)
        XCTAssertLessThan(v012Double(conv["delta_distance_db"]) ?? 1, 0.0)
        let improved = conv["improved_bands"] as? [String] ?? []
        XCTAssertTrue(improved.contains("bass"), "\(improved)")
        XCTAssertTrue(improved.contains("mid"), "\(improved)")
        let regressedBands = conv["regressed_bands"] as? [String] ?? []
        XCTAssertFalse(regressedBands.contains("bass"), "\(regressedBands)")
        XCTAssertFalse(regressedBands.contains("mid"), "\(regressedBands)")
        let bandDistances = conv["band_distances"] as? [String: Any] ?? [:]
        XCTAssertNotNil(bandDistances["mid"] as? [String: Any])
        XCTAssertTrue((conv["summary"] as? String ?? "").contains("reference(ref.wav) convergence:"), "\(conv["summary"] ?? "")")

        // B → A moves away from the reference.
        let back = MixAnalyzer.referenceConvergence(a: b, b: a, reference: ref, referenceInfo: ["file_name": "ref.wav"])
        XCTAssertEqual(back["converged"] as? Bool, false)
        XCTAssertTrue((back["regressed_bands"] as? [String] ?? []).contains("bass"))
        XCTAssertTrue((back["regressed_bands"] as? [String] ?? []).contains("mid"))
    }
}

// MARK: - server: /v1/reference, reference_path, default reference

final class ServerReferenceV012Tests: XCTestCase {

    private func makeServer() throws -> (server: AuditoryLinkServer, clock: FakeClock, home: URL) {
        let clock = FakeClock()
        let home = makeTempHome()
        let server = try AuditoryLinkServer(homeDirectory: home, clock: { clock.now })
        server.includeConsentKeyInEndpoint = true
        _ = try server.start()
        return (server, clock, home)
    }

    private func systemSource() -> CaptureSourceInfo {
        return CaptureSourceInfo(kind: "system_output", name: "System Output", processIdentifier: nil)
    }

    private func makeRefWAV(frequency: Double, amp: Float, seconds: Double = 1.0, name: String = "reference.wav") -> URL {
        let frames = Int(seconds * 48000)
        let (l, r) = v012Sine(frames: frames, frequency: frequency, ampL: amp, ampR: amp)
        let wav = WAVEncoder.encode16(left: l, right: r)
        return writeTempFileData(wav, name: name)
    }

    func testReferenceEndpointDefaultUsageAndErrors() async throws {
        let (server, clock, home) = try makeServer()
        defer { server.stop() }
        let sid = server.beginSession(source: systemSource())
        feedSine(engine: server.engine, seconds: 1.0, startAt: 0, frequency: 1000, leftAmp: 0.25, rightAmp: 0.25)
        clock.now = 1.0
        let measure = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 1000])
        XCTAssertEqual(measure.status, 200)
        let rangeId = measure.json["range_id"] as? String ?? ""

        // No reference configured: no reference_comparison key.
        let plain = await httpCall(server: server, method: "POST", path: "/v1/analyze", body: ["session_id": sid, "range_id": rangeId])
        XCTAssertEqual(plain.status, 200)
        XCTAssertNil(plain.json["reference_comparison"])
        XCTAssertNotNil(plain.json["spectral_issues"] as? [String: Any])
        XCTAssertNotNil(plain.json["mono_compatibility"] as? [String: Any])
        XCTAssertNotNil(plain.json["actionable_hints"] as? [String])

        // Set the default reference (main window path).
        let refURL = makeRefWAV(frequency: 1000, amp: 0.5, name: "reference-a.wav")
        let setRef = await httpCall(server: server, method: "POST", path: "/v1/reference", body: ["path": refURL.path])
        XCTAssertEqual(setRef.status, 200, "error: \(setRef.json)")
        XCTAssertEqual(setRef.json["set"] as? Bool, true)
        let active = setRef.json["active_default"] as? [String: Any] ?? [:]
        XCTAssertEqual(active["file_name"] as? String, "reference-a.wav")
        let refFile = home.appendingPathComponent("reference.json")
        let attrs = try FileManager.default.attributesOfItem(atPath: refFile.path)
        XCTAssertEqual(((attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o777, 0o600)
        // Persisted across a fresh server instance.
        XCTAssertEqual(AuditoryLinkServer.loadStoredReference(home: home)?.path, refURL.path)

        // Capabilities expose the reference block and default.
        let cap = await httpCall(server: server, method: "GET", path: "/v1/capabilities")
        let refCap = cap.json["reference"] as? [String: Any] ?? [:]
        XCTAssertEqual(refCap["supported"] as? Bool, true)
        XCTAssertEqual(refCap["arg"] as? String, "reference_path")
        XCTAssertTrue((refCap["supported_extensions"] as? [String] ?? []).contains("wav"))
        let defCap = refCap["default_reference"] as? [String: Any] ?? [:]
        XCTAssertEqual(defCap["file_name"] as? String, "reference-a.wav")
        let anMetrics = (cap.json["analysis"] as? [String: Any] ?? [:])["metrics"] as? [String] ?? []
        XCTAssertTrue(anMetrics.contains("spectral_issues"))
        XCTAssertTrue(anMetrics.contains("mono_compatibility"))
        XCTAssertTrue(anMetrics.contains("reference_comparison"))
        let cmpMetrics = (cap.json["comparison"] as? [String: Any] ?? [:])["metrics"] as? [String] ?? []
        XCTAssertTrue(cmpMetrics.contains("reference_comparison"))
        XCTAssertTrue(cmpMetrics.contains("reference_convergence"))

        // analyze_range without reference_path now uses the default reference.
        let withDefault = await httpCall(server: server, method: "POST", path: "/v1/analyze", body: ["session_id": sid, "range_id": rangeId])
        XCTAssertEqual(withDefault.status, 200, "error: \(withDefault.json)")
        let rc = withDefault.json["reference_comparison"] as? [String: Any] ?? [:]
        XCTAssertEqual(rc["source"] as? String, "default")
        let refMeta = rc["reference"] as? [String: Any] ?? [:]
        XCTAssertEqual(refMeta["file_name"] as? String, "reference-a.wav")
        XCTAssertEqual(refMeta["source"] as? String, "default")
        XCTAssertEqual((rc["bands_8"] as? [[String: Any]])?.count, 8)
        let lm = rc["loudness_matching"] as? [String: Any] ?? [:]
        // mix 1000 Hz at amp 0.25 vs ref at 0.5 → ΔLUFS ≈ −6 LU.
        XCTAssertEqual(v012Double(lm["delta_lufs"]) ?? 0, -6.02, accuracy: 0.6)
        XCTAssertTrue((withDefault.json["summary"] as? String ?? "").contains("ref \"reference-a.wav\""), "\(withDefault.json["summary"] ?? "")")

        // Explicit reference_path overrides the default and honours start/end.
        let withPath = await httpCall(server: server, method: "POST", path: "/v1/analyze", body: [
            "session_id": sid, "range_id": rangeId,
            "reference_path": refURL.path,
            "reference_start_sec": 0.2, "reference_end_sec": 0.6
        ])
        XCTAssertEqual(withPath.status, 200, "error: \(withPath.json)")
        let rc2 = withPath.json["reference_comparison"] as? [String: Any] ?? [:]
        XCTAssertEqual(rc2["source"] as? String, "argument")
        let meta2 = rc2["reference"] as? [String: Any] ?? [:]
        XCTAssertEqual(v012Double(meta2["start_sec"]) ?? 0, 0.2, accuracy: 0.02)
        XCTAssertEqual(v012Double(meta2["end_sec"]) ?? 0, 0.6, accuracy: 0.03)
        XCTAssertEqual(v012Double(meta2["duration_ms"]) ?? 0, 400, accuracy: 10)

        // Error mapping.
        let missing = await httpCall(server: server, method: "POST", path: "/v1/analyze", body: [
            "session_id": sid, "range_id": rangeId,
            "reference_path": FileManager.default.temporaryDirectory.appendingPathComponent("al-v012-none-\(UUID().uuidString).wav").path
        ])
        XCTAssertEqual(missing.status, 404)
        XCTAssertEqual(errorCode(missing.json), "NOT_FOUND")
        XCTAssertEqual(errorDetails(missing.json)["reason"] as? String, "reference_not_found")
        let txt = writeTempFileText("hello", name: "not-audio.txt")
        let unsupported = await httpCall(server: server, method: "POST", path: "/v1/analyze", body: [
            "session_id": sid, "range_id": rangeId, "reference_path": txt.path
        ])
        XCTAssertEqual(unsupported.status, 422)
        XCTAssertEqual(errorCode(unsupported.json), "UNSUPPORTED")
        let badType = await httpCall(server: server, method: "POST", path: "/v1/analyze", body: [
            "session_id": sid, "range_id": rangeId, "reference_path": 42
        ])
        XCTAssertEqual(badType.status, 400)
        XCTAssertEqual(errorCode(badType.json), "BAD_REQUEST")
        let negStart = await httpCall(server: server, method: "POST", path: "/v1/analyze", body: [
            "session_id": sid, "range_id": rangeId, "reference_path": refURL.path, "reference_start_sec": -0.5
        ])
        XCTAssertEqual(negStart.status, 400)
        let badRange = await httpCall(server: server, method: "POST", path: "/v1/analyze", body: [
            "session_id": sid, "range_id": rangeId, "reference_path": refURL.path,
            "reference_start_sec": 0.8, "reference_end_sec": 0.4
        ])
        XCTAssertEqual(badRange.status, 400)
        let badStart = await httpCall(server: server, method: "POST", path: "/v1/analyze", body: [
            "session_id": sid, "range_id": rangeId, "reference_path": refURL.path, "reference_start_sec": 9.0
        ])
        XCTAssertEqual(badStart.status, 400)
        let startNoPath = await httpCall(server: server, method: "POST", path: "/v1/reference", body: ["start_sec": 0.5])
        XCTAssertEqual(startNoPath.status, 400)

        // Clear default → analyze no longer attaches reference_comparison.
        let cleared = await httpCall(server: server, method: "POST", path: "/v1/reference", body: ["clear": true])
        XCTAssertEqual(cleared.status, 200)
        XCTAssertEqual(cleared.json["cleared"] as? Bool, true)
        let afterClear = await httpCall(server: server, method: "POST", path: "/v1/analyze", body: ["session_id": sid, "range_id": rangeId])
        XCTAssertEqual(afterClear.status, 200)
        XCTAssertNil(afterClear.json["reference_comparison"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: refFile.path))

        // Audited without leaking the file path.
        let audit = server.audit.readEntries()
        let setEntries = audit.filter { ($0["tool"] as? String) == "set_reference" }
        XCTAssertGreaterThanOrEqual(setEntries.count, 2)
        XCTAssertFalse(alJSONString(setEntries).contains(refURL.path))
    }

    func testCompareWithReferencePathReturnsConvergence() async throws {
        let (server, clock, _) = try makeServer()
        defer { server.stop() }
        let sid = server.beginSession(source: systemSource())
        feedSine(engine: server.engine, seconds: 1.0, startAt: 0, frequency: 250, leftAmp: 0.5, rightAmp: 0.5)
        clock.now = 1.0
        let mA = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 1000])
        let rangeA = mA.json["range_id"] as? String ?? ""
        feedSine(engine: server.engine, seconds: 1.0, startAt: 1.0, frequency: 1000, leftAmp: 0.5, rightAmp: 0.5)
        clock.now = 2.0
        let mB = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 1000])
        let rangeB = mB.json["range_id"] as? String ?? ""

        // Without a reference, no reference_* keys.
        let plain = await httpCall(server: server, method: "POST", path: "/v1/compare", body: ["session_id": sid, "range_id_a": rangeA, "range_id_b": rangeB])
        XCTAssertEqual(plain.status, 200)
        XCTAssertNil(plain.json["reference_comparison"])
        XCTAssertNil(plain.json["reference_convergence"])

        let refURL = makeRefWAV(frequency: 1000, amp: 0.5, name: "reference-b.wav")
        let cmp = await httpCall(server: server, method: "POST", path: "/v1/compare", body: [
            "session_id": sid, "range_id_a": rangeA, "range_id_b": rangeB, "reference_path": refURL.path
        ])
        XCTAssertEqual(cmp.status, 200, "error: \(cmp.json)")
        let rc = cmp.json["reference_comparison"] as? [String: Any] ?? [:]
        XCTAssertEqual(rc["source"] as? String, "argument")
        let conv = cmp.json["reference_convergence"] as? [String: Any] ?? [:]
        XCTAssertEqual(conv["converged"] as? Bool, true)
        let da = v012Double(conv["distance_a_db"]) ?? -1
        let db = v012Double(conv["distance_b_db"]) ?? -1
        XCTAssertGreaterThan(da, db)
        XCTAssertLessThan(v012Double(conv["delta_distance_db"]) ?? 1, 0.0)
        let improved = conv["improved_bands"] as? [String] ?? []
        XCTAssertTrue(improved.contains("bass"), "\(improved)")
        XCTAssertTrue(improved.contains("mid"), "\(improved)")
        XCTAssertTrue((cmp.json["summary"] as? String ?? "").contains("convergence:"), "\(cmp.json["summary"] ?? "")")
        let audit = server.audit.readEntries().filter { ($0["tool"] as? String) == "compare_ranges" }
        XCTAssertEqual(audit.last?["result"] as? String, "ok")
    }

    func testReferenceEndpointUnavailableWhenInsecureOrUnauthorized() async throws {
        let (server, _, _) = try makeServer()
        defer { server.stop() }
        let noAuth = await httpCall(server: server, method: "POST", path: "/v1/reference", body: ["clear": true], includeAuth: false)
        XCTAssertEqual(noAuth.status, 401)
    }
}

// MARK: - MCP schema / forwarding + SessionEngine recent analysis

final class MCPReferenceV012Tests: XCTestCase {

    final class CapturingTransport: HTTPTransport {
        var requests: [(URLRequest, [String: Any]?)] = []
        var body: Data = Data("{\"ok\":true}".utf8)
        func send(_ request: URLRequest, timeout: TimeInterval) -> HTTPTransportResult {
            var parsed: [String: Any]? = nil
            if let d = request.httpBody, let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { parsed = obj }
            requests.append((request, parsed))
            return HTTPTransportResult(status: 200, body: body, transportError: nil)
        }
    }

    func testToolDefinitionsExposeReferenceArguments() {
        let tools = MCPEngine.toolDefinitions
        XCTAssertEqual(tools.count, 10)
        XCTAssertEqual(MCPEngine.serverVersion, "0.12.0")
        for name in ["analyze_range", "compare_ranges"] {
            guard let tool = tools.first(where: { ($0["name"] as? String) == name }) else { return XCTFail("missing \(name)") }
            let props = (tool["inputSchema"] as? [String: Any])?["properties"] as? [String: Any] ?? [:]
            XCTAssertNotNil(props["reference_path"], "\(name) reference_path")
            XCTAssertNotNil(props["reference_start_sec"], "\(name) reference_start_sec")
            XCTAssertNotNil(props["reference_end_sec"], "\(name) reference_end_sec")
        }
    }

    func testMCPForwardsReferenceArgumentsInRequestBody() throws {
        let home = makeTempHome()
        try EndpointStore.ensureDirectory(home)
        try EndpointStore.writeEndpoint(EndpointInfo(schema: 1, version: ALVersion, host: "127.0.0.1", port: 54321, token: "tok-v012", pid: getpid(), createdAt: alISO8601(Date()), consentKey: nil), home: home)
        let transport = CapturingTransport()
        transport.body = Data("{\"ok\":true}".utf8)
        let engine = MCPEngine(transport: transport, endpointURLProvider: { EndpointStore.endpointURL(home: home) }, recipientOverride: "mcp-test")
        let resp = engine.handleLine("{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"tools/call\",\"params\":{\"name\":\"analyze_range\",\"arguments\":{\"session_id\":\"s1\",\"range_id\":\"r1\",\"reference_path\":\"/tmp/ref.wav\",\"reference_start_sec\":0.25,\"reference_end_sec\":1.5}}}")
        XCTAssertNotNil(resp)
        XCTAssertEqual(transport.requests.count, 1)
        let path = transport.requests[0].0.url?.path ?? ""
        XCTAssertEqual(path, "/v1/analyze")
        let sent = transport.requests[0].1 ?? [:]
        XCTAssertEqual(sent["reference_path"] as? String, "/tmp/ref.wav")
        XCTAssertEqual(v012Double(sent["reference_start_sec"]) ?? 0, 0.25, accuracy: 0.001)
        XCTAssertEqual(v012Double(sent["reference_end_sec"]) ?? 0, 1.5, accuracy: 0.001)

        let resp2 = engine.handleLine("{\"jsonrpc\":\"2.0\",\"id\":8,\"method\":\"tools/call\",\"params\":{\"name\":\"compare_ranges\",\"arguments\":{\"session_id\":\"s1\",\"range_id_a\":\"r1\",\"range_id_b\":\"r2\",\"reference_path\":\"/tmp/ref.wav\"}}}")
        XCTAssertNotNil(resp2)
        XCTAssertEqual(transport.requests.count, 2)
        XCTAssertEqual(transport.requests[1].0.url?.path, "/v1/compare")
        XCTAssertEqual(transport.requests[1].1?["reference_path"] as? String, "/tmp/ref.wav")
    }

    func testSessionEngineRecentAnalysisAndMiniMeter() {
        let clock = FakeClock()
        let engine = SessionEngine(clock: { clock.now })
        _ = engine.beginSession()
        XCTAssertNil(engine.recentAnalysis())
        XCTAssertNil(engine.recentMiniMeter())
        feedSine(engine: engine, seconds: 2.0, startAt: 0, frequency: 1000, leftAmp: 0.5, rightAmp: 0.5)
        clock.now = 2.0
        let analysis = engine.recentAnalysis(maxSeconds: 2.0)
        XCTAssertNotNil(analysis)
        XCTAssertNotNil(analysis?["spectral_issues"] as? [String: Any])
        XCTAssertNotNil(analysis?["mono_compatibility"] as? [String: Any])
        let mini = engine.recentMiniMeter()
        XCTAssertNotNil(mini)
        XCTAssertEqual(mini?.bandSharesPct.count, 8)
        XCTAssertEqual(mini?.bandSharesPct[3] ?? 0, 100.0, accuracy: 1.0, "1 kHz sine sits in the mid band")
        XCTAssertEqual(mini?.correlation ?? 0, 1.0, accuracy: 0.001)
    }
}

// MARK: - MCP client auto setup

final class MCPClientSetupV012Tests: XCTestCase {

    private let cmd = "/Applications/AuditoryLink.app/Contents/MacOS/auditory-link-mcp"

    func testDetectListsAllClientsAndConfigPathsUnderHome() {
        let home = makeTempDirectory()
        let clients = MCPClientSetup.detect(home: home, commandPath: cmd)
        XCTAssertEqual(clients.map { $0.id }, ["claude_desktop", "cursor", "codex"])
        XCTAssertTrue(clients.allSatisfy { !$0.configured })
        XCTAssertTrue(clients[0].configPath.hasPrefix(home.path))
        XCTAssertTrue(clients[1].configPath.hasPrefix(home.path))
        XCTAssertTrue(clients[2].configPath.hasPrefix(home.path))
        XCTAssertEqual(clients[0].recipient, "claude-desktop")
        XCTAssertEqual(clients[1].recipient, "cursor")
        XCTAssertEqual(clients[2].recipient, "codex")
    }

    func testApplyClaudeDesktopMergesAndBacksUpExistingConfig() throws {
        let home = makeTempDirectory()
        let claudeDir = home.appendingPathComponent("Library/Application Support/Claude", isDirectory: true)
        try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        let configURL = claudeDir.appendingPathComponent("claude_desktop_config.json")
        let original = "{\"mcpServers\": {\"other\": {\"command\": \"/bin/echo\"}}, \"theme\": \"dark\"}"
        try original.write(to: configURL, atomically: true, encoding: .utf8)

        let before = MCPClientSetup.detect(home: home, commandPath: cmd)
        XCTAssertEqual(before[0].installed, true)
        XCTAssertEqual(before[0].configured, false)

        let result = try MCPClientSetup.apply(clientId: "claude_desktop", home: home, commandPath: cmd)
        XCTAssertTrue(result.changed)
        XCTAssertTrue(result.backedUp)
        XCTAssertEqual(result.backupPath, configURL.path + ".bak")
        XCTAssertEqual(try String(contentsOfFile: configURL.path + ".bak", encoding: .utf8), original)

        let data = try Data(contentsOf: configURL)
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        XCTAssertEqual(obj["theme"] as? String, "dark", "unrelated keys are preserved")
        let servers = obj["mcpServers"] as? [String: Any] ?? [:]
        XCTAssertNotNil(servers["other"] as? [String: Any], "unrelated servers are preserved")
        let al = servers["auditory-link"] as? [String: Any] ?? [:]
        XCTAssertEqual(al["command"] as? String, cmd)
        let env = al["env"] as? [String: Any] ?? [:]
        XCTAssertEqual(env["AUDITORY_LINK_RECIPIENT"] as? String, "claude-desktop")

        let after = MCPClientSetup.detect(home: home, commandPath: cmd)
        XCTAssertEqual(after[0].configured, true)

        let again = try MCPClientSetup.apply(clientId: "claude_desktop", home: home, commandPath: cmd)
        XCTAssertFalse(again.changed)
        XCTAssertFalse(again.backedUp)
    }

    func testApplyCursorCreatesConfigFromScratch() throws {
        let home = makeTempDirectory()
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".cursor"), withIntermediateDirectories: true)
        let result = try MCPClientSetup.apply(clientId: "cursor", home: home, commandPath: cmd)
        XCTAssertTrue(result.changed)
        XCTAssertFalse(result.backedUp)
        let configURL = home.appendingPathComponent(".cursor/mcp.json")
        let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: configURL)) as? [String: Any] ?? [:]
        let servers = obj["mcpServers"] as? [String: Any] ?? [:]
        let al = servers["auditory-link"] as? [String: Any] ?? [:]
        XCTAssertEqual(al["command"] as? String, cmd)
        XCTAssertEqual((al["env"] as? [String: Any])?["AUDITORY_LINK_RECIPIENT"] as? String, "cursor")
        let clients = MCPClientSetup.detect(home: home, commandPath: cmd)
        XCTAssertEqual(clients[1].configured, true)
    }

    func testApplyCodexAppendsThenReplacesSection() throws {
        let home = makeTempDirectory()
        let codexDir = home.appendingPathComponent(".codex", isDirectory: true)
        try FileManager.default.createDirectory(at: codexDir, withIntermediateDirectories: true)
        let configURL = codexDir.appendingPathComponent("config.toml")
        let original = "model = \"gpt-5\"\n\n[mcp_servers.other]\ncommand = \"other-cmd\"\n"
        try original.write(to: configURL, atomically: true, encoding: .utf8)

        let result = try MCPClientSetup.apply(clientId: "codex", home: home, commandPath: cmd)
        XCTAssertTrue(result.changed)
        XCTAssertTrue(result.backedUp)
        let text = try String(contentsOfFile: configURL.path, encoding: .utf8)
        XCTAssertTrue(text.contains("model = \"gpt-5\""))
        XCTAssertTrue(text.contains("[mcp_servers.other]"))
        XCTAssertTrue(text.contains("[mcp_servers.auditory-link]"))
        XCTAssertTrue(text.contains("command = \"\(cmd)\""))
        XCTAssertTrue(text.contains("AUDITORY_LINK_RECIPIENT = \"codex\""))
        XCTAssertEqual(text.components(separatedBy: "[mcp_servers.auditory-link]").count - 1, 1)
        XCTAssertEqual(try String(contentsOfFile: configURL.path + ".bak", encoding: .utf8), original)
        XCTAssertEqual(MCPClientSetup.detect(home: home, commandPath: cmd)[2].configured, true)

        // Re-apply with a new command path replaces the section in place without duplicating it.
        let newCmd = "/opt/AuditoryLink.app/Contents/MacOS/auditory-link-mcp"
        let second = try MCPClientSetup.apply(clientId: "codex", home: home, commandPath: newCmd)
        XCTAssertTrue(second.changed)
        let text2 = try String(contentsOfFile: configURL.path, encoding: .utf8)
        XCTAssertEqual(text2.components(separatedBy: "[mcp_servers.auditory-link]").count - 1, 1)
        XCTAssertTrue(text2.contains("command = \"\(newCmd)\""))
        XCTAssertTrue(text2.contains("[mcp_servers.other]"))
        XCTAssertTrue(text2.contains("model = \"gpt-5\""))

        let third = try MCPClientSetup.apply(clientId: "codex", home: home, commandPath: newCmd)
        XCTAssertFalse(third.changed)
    }

    func testApplyRejectsUnknownClientAndInvalidJSON() throws {
        let home = makeTempDirectory()
        XCTAssertThrowsError(try MCPClientSetup.apply(clientId: "unknown", home: home, commandPath: cmd))
        let claudeDir = home.appendingPathComponent("Library/Application Support/Claude", isDirectory: true)
        try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        let configURL = claudeDir.appendingPathComponent("claude_desktop_config.json")
        try "not json {".write(to: configURL, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try MCPClientSetup.apply(clientId: "claude_desktop", home: home, commandPath: cmd))
        XCTAssertEqual(try String(contentsOfFile: configURL.path, encoding: .utf8), "not json {", "invalid config is left untouched")
    }

    func testSnippetsAndCommandPathResolution() {
        XCTAssertNotNil(MCPClientSetup.snippet(for: "claude_desktop", commandPath: cmd))
        XCTAssertNotNil(MCPClientSetup.snippet(for: "cursor", commandPath: cmd))
        XCTAssertNotNil(MCPClientSetup.snippet(for: "codex", commandPath: cmd))
        XCTAssertNil(MCPClientSetup.snippet(for: "unknown", commandPath: cmd))
        XCTAssertEqual(MCPClientSetup.resolveCommandPath(bundleExecutableDirectory: nil), MCPConfigSnippets.defaultMCPPath)
        XCTAssertEqual(MCPClientSetup.resolveCommandPath(bundleExecutableDirectory: "/nonexistent-dir-\(UUID().uuidString)"), MCPConfigSnippets.defaultMCPPath)
    }
}
