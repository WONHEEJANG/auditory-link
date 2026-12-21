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

    // v0.8: deterministic comparison thresholds (delta = B − A)
    public static let loudnessMismatchThresholdLu = 1.5
    public static let bandShareShiftPp = 5.0
    public static let airShareShiftPp = 1.0
    public static let headroomLossDb = -3.0
    public static let crestReductionDb = -2.0
    public static let phaseCorrelationDropThreshold = -0.15
    public static let monoLossWorsenDb = -1.0
    public static let stereoBalanceShiftDb = 3.0

    // v0.12: spectral issue / mono compatibility / reference comparison thresholds (deterministic, documented).
    public static let resonanceProminenceThresholdDb = 6.0
    public static let sibilanceProminenceThresholdDb = 8.0
    public static let resonanceMinSharePct = 0.5
    public static let regionExcessThresholdDb = 4.0
    public static let regionMinSharePct = 1.0
    public static let subBassLowpassHz = 80.0
    public static let subBassCorrelationThreshold = 0.3
    public static let subBassMinSharePct = 2.0
    public static let monoPoorLossDb = -3.0
    public static let monoCautionLossDb = -1.5
    public static let monoCautionCorrelation = 0.5
    public static let monoBandProblemLossDb = -3.0
    public static let monoBandMinSharePct = 2.0
    public static let referenceBandNotableDeltaDb = 3.0
    /// v0.12: an 8-band participates in the reference distance only when it holds at least this share
    /// in the mix or the reference (leakage-only bands would add meaningless dB differences).
    public static let referenceBandActiveSharePct = 0.5
    public static let thirdOctaveActiveSharePct = 0.2

    /// 1/3-octave band centers (Hz) from 25 Hz to 20 kHz (30 bands).
    public static let thirdOctaveCenters: [Double] = [
        25.0, 31.5, 40.0, 50.0, 63.0, 80.0, 100.0, 125.0, 160.0, 200.0,
        250.0, 315.0, 400.0, 500.0, 630.0, 800.0, 1000.0, 1250.0, 1600.0, 2000.0,
        2500.0, 3150.0, 4000.0, 5000.0, 6300.0, 8000.0, 10000.0, 12500.0, 16000.0, 20000.0
    ]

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

    // MARK: - v0.9: genre target profiles (reference-free mix targets)

    /// A heuristic reference range for a genre so a mix can be checked without a reference track.
    /// Every field is a deterministic threshold used only to report observed deviations;
    /// these are genre conventions, not measurements of specific songs.
    public struct GenreTargetProfile: Equatable {
        public let id: String
        public let displayName: String
        public let aliases: [String]
        public let lufsMin: Double
        public let lufsMax: Double
        public let crestMinDb: Double
        public let crestMaxDb: Double
        public let lowMinPct: Double
        public let lowMaxPct: Double
        public let lowMidMinPct: Double
        public let lowMidMaxPct: Double
        public let midMinPct: Double
        public let midMaxPct: Double
        public let highMinPct: Double
        public let highMaxPct: Double
        public let airMinPct: Double
        public let airMaxPct: Double
        public let basis: String

        /// Target spectral tilt range derived from the share ranges (10*log10((high+air)/low)).
        public var tiltMinDb: Double { 10.0 * log10((highMinPct + airMinPct) / lowMaxPct) }
        public var tiltMaxDb: Double { 10.0 * log10((highMaxPct + airMaxPct) / lowMinPct) }
    }

    public static let targetProfileBasis = "장르별 믹싱·마스터링 관행을 참고해 정한 휴리스틱 목표 범위입니다. 특정 곡의 실측 통계가 아니며 절대 기준이 아닙니다."

    public static let targetProfiles: [GenreTargetProfile] = [
        GenreTargetProfile(
            id: "pop", displayName: "Pop", aliases: ["pop", "팝"],
            lufsMin: -14.0, lufsMax: -10.0, crestMinDb: 8.0, crestMaxDb: 12.0,
            lowMinPct: 22.0, lowMaxPct: 30.0, lowMidMinPct: 12.0, lowMidMaxPct: 18.0,
            midMinPct: 24.0, midMaxPct: 32.0, highMinPct: 15.0, highMaxPct: 21.0,
            airMinPct: 10.0, airMaxPct: 16.0, basis: targetProfileBasis
        ),
        GenreTargetProfile(
            id: "rock", displayName: "Rock", aliases: ["rock", "록"],
            lufsMin: -13.0, lufsMax: -9.0, crestMinDb: 8.0, crestMaxDb: 13.0,
            lowMinPct: 26.0, lowMaxPct: 34.0, lowMidMinPct: 12.0, lowMidMaxPct: 18.0,
            midMinPct: 23.0, midMaxPct: 31.0, highMinPct: 16.0, highMaxPct: 22.0,
            airMinPct: 6.0, airMaxPct: 12.0, basis: targetProfileBasis
        ),
        GenreTargetProfile(
            id: "hip_hop", displayName: "Hip-Hop", aliases: ["hip_hop", "hiphop", "hip hop", "hip-hop", "힙합"],
            lufsMin: -14.0, lufsMax: -9.0, crestMinDb: 8.0, crestMaxDb: 12.0,
            lowMinPct: 34.0, lowMaxPct: 44.0, lowMidMinPct: 12.0, lowMidMaxPct: 18.0,
            midMinPct: 20.0, midMaxPct: 28.0, highMinPct: 12.0, highMaxPct: 18.0,
            airMinPct: 4.0, airMaxPct: 10.0, basis: targetProfileBasis
        ),
        GenreTargetProfile(
            id: "rnb", displayName: "R&B", aliases: ["rnb", "r&b", "r and b", "알앤비"],
            lufsMin: -15.0, lufsMax: -11.0, crestMinDb: 8.0, crestMaxDb: 12.0,
            lowMinPct: 30.0, lowMaxPct: 38.0, lowMidMinPct: 12.0, lowMidMaxPct: 18.0,
            midMinPct: 22.0, midMaxPct: 30.0, highMinPct: 13.0, highMaxPct: 19.0,
            airMinPct: 6.0, airMaxPct: 12.0, basis: targetProfileBasis
        ),
        GenreTargetProfile(
            id: "lofi", displayName: "Lo-Fi", aliases: ["lofi", "lo-fi", "lo fi", "로파이"],
            lufsMin: -16.0, lufsMax: -11.0, crestMinDb: 9.0, crestMaxDb: 14.0,
            lowMinPct: 28.0, lowMaxPct: 38.0, lowMidMinPct: 16.0, lowMidMaxPct: 26.0,
            midMinPct: 18.0, midMaxPct: 28.0, highMinPct: 10.0, highMaxPct: 16.0,
            airMinPct: 6.0, airMaxPct: 14.0, basis: targetProfileBasis
        ),
        GenreTargetProfile(
            id: "jazz", displayName: "Jazz", aliases: ["jazz", "재즈"],
            lufsMin: -18.0, lufsMax: -12.0, crestMinDb: 10.0, crestMaxDb: 16.0,
            lowMinPct: 24.0, lowMaxPct: 34.0, lowMidMinPct: 12.0, lowMidMaxPct: 22.0,
            midMinPct: 24.0, midMaxPct: 32.0, highMinPct: 12.0, highMaxPct: 18.0,
            airMinPct: 8.0, airMaxPct: 14.0, basis: targetProfileBasis
        ),
        GenreTargetProfile(
            id: "edm", displayName: "EDM", aliases: ["edm", "electronic", "일렉트로닉"],
            lufsMin: -10.0, lufsMax: -6.0, crestMinDb: 6.0, crestMaxDb: 11.0,
            lowMinPct: 32.0, lowMaxPct: 42.0, lowMidMinPct: 10.0, lowMidMaxPct: 16.0,
            midMinPct: 20.0, midMaxPct: 28.0, highMinPct: 14.0, highMaxPct: 20.0,
            airMinPct: 6.0, airMaxPct: 12.0, basis: targetProfileBasis
        )
    ]

    public static var targetProfileIds: [String] { return targetProfiles.map { $0.id } }

    public static func normalizeGenreKey(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        s = s.replacingOccurrences(of: "-", with: "").replacingOccurrences(of: "_", with: "").replacingOccurrences(of: " ", with: "")
        return s
    }

    /// Resolves a genre id/alias case-insensitively (e.g. "R&B" → rnb, "lo-fi" → lofi). Nil when unknown.
    public static func resolveTargetProfile(_ raw: String) -> GenreTargetProfile? {
        let key = normalizeGenreKey(raw)
        guard !key.isEmpty else { return nil }
        for profile in targetProfiles {
            if normalizeGenreKey(profile.id) == key || normalizeGenreKey(profile.displayName) == key { return profile }
            for alias in profile.aliases where normalizeGenreKey(alias) == key { return profile }
        }
        return nil
    }

    // MARK: - v0.13: section-aware target adjustment (Intro / Verse / Chorus / Bridge / Outro)

    /// Supported section types for the optional `section_type` argument.
    public static let sectionTypes: [String] = ["intro", "verse", "pre_chorus", "chorus", "hook", "drop", "bridge", "breakdown", "outro"]

    public static func normalizeSectionKey(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        s = s.replacingOccurrences(of: "-", with: "").replacingOccurrences(of: "_", with: "").replacingOccurrences(of: " ", with: "")
        return s
    }

    /// Resolves a section type from an explicit value or a DAW marker name
    /// (e.g. "Intro", "Verse 1", "Pre-Chorus", "Chorus 2", "Hook", "Drop", "Bridge", "Breakdown", "Outro").
    public static func resolveSectionType(_ raw: String?) -> String? {
        guard let raw = raw else { return nil }
        let key = normalizeSectionKey(raw)
        guard !key.isEmpty else { return nil }
        if key.hasPrefix("intro") || key.hasPrefix("인트로") { return "intro" }
        if key.hasPrefix("pre") && key.contains("chorus") || key.hasPrefix("prechorus") || key.hasPrefix("프리코러스") { return "pre_chorus" }
        if key.hasPrefix("chorus") || key.contains("chorus") || key.contains("코러스") { return "chorus" }
        if key.hasPrefix("hook") || key.hasPrefix("후크") { return "hook" }
        if key.hasPrefix("drop") || key.hasPrefix("드롭") { return "drop" }
        if key.hasPrefix("verse") || key.hasPrefix("벌스") || key.hasPrefix("절") { return "verse" }
        if key.hasPrefix("v") && key.count > 1 && key.dropFirst().allSatisfy({ $0.isNumber }) { return "verse" }
        if key.hasPrefix("bridge") || key.hasPrefix("브릿지") || key.hasPrefix("브리지") { return "bridge" }
        if key.hasPrefix("breakdown") || key.hasPrefix("break") || key.hasPrefix("interlude") || key.hasPrefix("브레이크") { return "breakdown" }
        if key.hasPrefix("outro") || key.hasPrefix("아웃트로") { return "outro" }
        return nil
    }

    /// v0.13: adjusts a genre target profile for the arrangement section. Intro/Breakdown/Outro widen
    /// the LUFS lower bound (and crest lower bound) so a naturally quiet section is not flagged against a
    /// full-energy chorus target; Chorus/Drop/Hook evaluate against full-energy bounds; Verse/Bridge get
    /// a moderate widening; Pre-Chorus keeps the base range.
    public static func sectionAdjustedProfile(_ profile: GenreTargetProfile, sectionType: String) -> (profile: GenreTargetProfile, description: [String: Any])? {
        guard let section = resolveSectionType(sectionType) else { return nil }
        var lufsMin = profile.lufsMin
        let lufsMax = profile.lufsMax
        var crestMin = profile.crestMinDb
        var energy = "standard"
        var note = ""
        let center = (profile.lufsMin + profile.lufsMax) / 2.0
        switch section {
        case "intro", "breakdown", "outro":
            lufsMin = profile.lufsMin - 8.0
            crestMin = profile.crestMinDb + 2.0
            energy = "low"
            note = "\(section) 구간은 편곡상 여백·저에너지 구간이므로 \(profile.id) 타깃 LUFS 허용 하한을 \(String(format: "%.1f", profile.lufsMin)) → \(String(format: "%.1f", lufsMin)) LUFS로 넓히고 crest 하한을 \(String(format: "%.1f", crestMin)) dB로 완화했습니다."
        case "verse", "bridge":
            lufsMin = profile.lufsMin - 3.0
            crestMin = profile.crestMinDb + 1.0
            energy = "moderate"
            note = "\(section) 구간은 중간 에너지 구간이므로 \(profile.id) 타깃 LUFS 허용 하한을 \(String(format: "%.1f", profile.lufsMin)) → \(String(format: "%.1f", lufsMin)) LUFS로 완화했습니다."
        case "chorus", "drop", "hook":
            lufsMin = max(profile.lufsMin, center - 1.0)
            energy = "full"
            note = "\(section) 구간은 풀 에너지 기준으로 평가합니다: \(profile.id) LUFS 허용 하한 \(String(format: "%.1f", lufsMin)) LUFS, 상한 \(String(format: "%.1f", lufsMax)) LUFS."
        default:
            energy = "transition"
            note = "\(section)는 기본 \(profile.id) 타깃 범위를 유지합니다(전환 구간)."
        }
        let adjusted = GenreTargetProfile(
            id: profile.id, displayName: profile.displayName, aliases: profile.aliases,
            lufsMin: lufsMin, lufsMax: lufsMax, crestMinDb: crestMin, crestMaxDb: profile.crestMaxDb,
            lowMinPct: profile.lowMinPct, lowMaxPct: profile.lowMaxPct,
            lowMidMinPct: profile.lowMidMinPct, lowMidMaxPct: profile.lowMidMaxPct,
            midMinPct: profile.midMinPct, midMaxPct: profile.midMaxPct,
            highMinPct: profile.highMinPct, highMaxPct: profile.highMaxPct,
            airMinPct: profile.airMinPct, airMaxPct: profile.airMaxPct, basis: profile.basis
        )
        let desc: [String: Any] = [
            "section_type": section,
            "energy_profile": energy,
            "base_genre": profile.id,
            "base_lufs_min": alRound(profile.lufsMin, 2),
            "adjusted_lufs_min": alRound(lufsMin, 2),
            "adjusted_lufs_max": alRound(lufsMax, 2),
            "base_crest_min_db": alRound(profile.crestMinDb, 2),
            "adjusted_crest_min_db": alRound(crestMin, 2),
            "applied": true,
            "note": note,
            "definition": "section_type은 DAW 마커 이름·인자에서 추론한 편곡 구간이며, 섹션 에너지 특성에 맞게 LUFS/crest 허용 하한만 조정합니다(측정값 자체는 변경하지 않음)."
        ]
        return (adjusted, desc)
    }

    /// Public profile list for `get_capabilities.analysis.target_profiles`.
    public static func targetProfilesJSON() -> [[String: Any]] {
        return targetProfiles.map { p in
            var shares: [String: Any] = [:]
            shares["low"] = ["min": p.lowMinPct, "max": p.lowMaxPct]
            shares["low_mid"] = ["min": p.lowMidMinPct, "max": p.lowMidMaxPct]
            shares["mid"] = ["min": p.midMinPct, "max": p.midMaxPct]
            shares["high"] = ["min": p.highMinPct, "max": p.highMaxPct]
            shares["air"] = ["min": p.airMinPct, "max": p.airMaxPct]
            return [
                "id": p.id,
                "display_name": p.displayName,
                "aliases": p.aliases,
                "loudness_lufs": ["min": p.lufsMin, "max": p.lufsMax],
                "crest_factor_db": ["min": p.crestMinDb, "max": p.crestMaxDb],
                "shares_pct": shares,
                "tilt_db": ["min": alRound(p.tiltMinDb, 2), "max": alRound(p.tiltMaxDb, 2)],
                "basis": p.basis
            ] as [String: Any]
        }
    }

    /// Compares an `analyze()` result with a genre target profile. Deterministic observed deviations only.
    /// v0.10: a silent range (`silent_range` flag) has no measurable tone/loudness metrics — all rows stay null.
    public static func compareToTarget(analysis: [String: Any], profile: GenreTargetProfile) -> [String: Any] {
        let isSilent = (analysis["flags"] as? [String] ?? []).contains("silent_range")
        let lufs = isSilent ? nil : nestedNumber(analysis, ["loudness", "integrated_lufs"])
        let crest = isSilent ? nil : nestedNumber(analysis, ["levels", "crest_factor_db"])
        let low = isSilent ? nil : nestedNumber(analysis, ["tone_balance", "low_share_pct"])
        let lowMid = isSilent ? nil : nestedNumber(analysis, ["tone_balance", "low_mid_share_pct"])
        let mid = isSilent ? nil : nestedNumber(analysis, ["tone_balance", "mid_share_pct"])
        let high = isSilent ? nil : nestedNumber(analysis, ["tone_balance", "high_share_pct"])
        let air = isSilent ? nil : nestedNumber(analysis, ["tone_balance", "air_share_pct"])
        let tilt = isSilent ? nil : nestedNumber(analysis, ["tone_balance", "tilt_db"])

        func metricRow(_ measured: Double?, min: Double, max: Double, unit: String) -> [String: Any] {
            let center = (min + max) / 2.0
            var row: [String: Any] = [
                "measured": measured.map { alRound($0, 2) as Any } ?? NSNull(),
                "target_min": alRound(min, 2),
                "target_max": alRound(max, 2),
                "target_center": alRound(center, 2),
                "unit": unit,
                "status": NSNull(),
                "delta": NSNull()
            ]
            if let m = measured, m.isFinite {
                row["delta"] = alRound(m - center, 2)
                if m < min { row["status"] = "below" }
                else if m > max { row["status"] = "above" }
                else { row["status"] = "within" }
            }
            return row
        }

        let metrics: [String: Any] = [
            "low_share_pct": metricRow(low, min: profile.lowMinPct, max: profile.lowMaxPct, unit: "pp"),
            "low_mid_share_pct": metricRow(lowMid, min: profile.lowMidMinPct, max: profile.lowMidMaxPct, unit: "pp"),
            "mid_share_pct": metricRow(mid, min: profile.midMinPct, max: profile.midMaxPct, unit: "pp"),
            "high_share_pct": metricRow(high, min: profile.highMinPct, max: profile.highMaxPct, unit: "pp"),
            "air_share_pct": metricRow(air, min: profile.airMinPct, max: profile.airMaxPct, unit: "pp"),
            "tilt_db": metricRow(tilt, min: profile.tiltMinDb, max: profile.tiltMaxDb, unit: "dB"),
            "integrated_lufs": metricRow(lufs, min: profile.lufsMin, max: profile.lufsMax, unit: "LUFS"),
            "crest_factor_db": metricRow(crest, min: profile.crestMinDb, max: profile.crestMaxDb, unit: "dB")
        ]

        let entries: [(metric: String, label: String, measured: Double?, min: Double, max: Double, unit: String, deltaUnit: String)] = [
            ("low_share_pct", "bass", low, profile.lowMinPct, profile.lowMaxPct, "pp", "pp"),
            ("low_mid_share_pct", "low_mid", lowMid, profile.lowMidMinPct, profile.lowMidMaxPct, "pp", "pp"),
            ("mid_share_pct", "mid", mid, profile.midMinPct, profile.midMaxPct, "pp", "pp"),
            ("high_share_pct", "high", high, profile.highMinPct, profile.highMaxPct, "pp", "pp"),
            ("air_share_pct", "air", air, profile.airMinPct, profile.airMaxPct, "pp", "pp"),
            ("tilt_db", "tilt", tilt, profile.tiltMinDb, profile.tiltMaxDb, "dB", "dB"),
            ("integrated_lufs", "integrated_lufs", lufs, profile.lufsMin, profile.lufsMax, "LUFS", "LU"),
            ("crest_factor_db", "crest_factor", crest, profile.crestMinDb, profile.crestMaxDb, "dB", "dB")
        ]
        var deviations: [[String: Any]] = []
        var flags: [String] = []
        var texts: [String] = []
        var measuredCount = 0
        for e in entries {
            guard let m = e.measured, m.isFinite else { continue }
            measuredCount += 1
            let direction: String
            if m < e.min { direction = "below" }
            else if m > e.max { direction = "above" }
            else { continue }
            let center = (e.min + e.max) / 2.0
            let delta = m - center
            let flag = direction == "above" ? "\(e.metric)_above_target" : "\(e.metric)_below_target"
            flags.append(flag)
            let text = "\(e.label) \(String(format: "%+.1f", delta)) \(e.deltaUnit) \(direction) \(profile.id) target (target \(String(format: "%.1f", e.min))–\(String(format: "%.1f", e.max)) \(e.unit), measured \(String(format: "%.1f", m)) \(e.unit))"
            texts.append(text)
            deviations.append([
                "metric": e.metric,
                "label": e.label,
                "direction": direction,
                "delta": alRound(delta, 2),
                "delta_unit": e.deltaUnit,
                "measured": alRound(m, 2),
                "target_min": alRound(e.min, 2),
                "target_max": alRound(e.max, 2),
                "text": text
            ] as [String: Any])
        }
        let summary: String
        if measuredCount == 0 {
            summary = "target(\(profile.id)): no measurable metrics"
        } else if deviations.isEmpty {
            summary = "target(\(profile.id)): all measured metrics within target ranges"
        } else {
            summary = "target(\(profile.id)): " + texts.joined(separator: "; ")
        }
        return [
            "genre": profile.id,
            "display_name": profile.displayName,
            "matched": deviations.isEmpty && measuredCount > 0,
            "measured_metric_count": measuredCount,
            "deviation_count": deviations.count,
            "metrics": metrics,
            "deviations": deviations,
            "flags": flags,
            "summary": summary,
            "basis": profile.basis,
            "actionable_hints": actionableHints(analysis: analysis, profile: profile, deviations: deviations),
            "definitions": [
                "delta": "measured − target_center (target_min과 target_max의 중간값). share는 pp, loudness는 LU, 나머지는 dB 단위.",
                "status": "below = target_min 미만, within = 범위 안, above = target_max 초과",
                "target_min_max": "장르 관행 기반 휴리스틱 참고 범위(측정값에 대한 절대 기준이 아님)",
                "actionable_hints": "관측 수치와 목표 범위·플래그 임계치의 차이에서 나온 점검 제안입니다. 원인을 단정하지 않으며, 변경 후 analyze_range 또는 compare_ranges(target_genre)로 재측정해 확인하세요."
            ] as [String: Any]
        ]
    }

    // MARK: - v0.10: target distance / convergence + actionable hints

    /// v0.10: measured target metrics in a fixed order, shared by distance/convergence/hints.
    private static func measuredTargetMetrics(_ analysis: [String: Any]) -> [(metric: String, measured: Double?)] {
        return [
            ("low_share_pct", nestedNumber(analysis, ["tone_balance", "low_share_pct"])),
            ("low_mid_share_pct", nestedNumber(analysis, ["tone_balance", "low_mid_share_pct"])),
            ("mid_share_pct", nestedNumber(analysis, ["tone_balance", "mid_share_pct"])),
            ("high_share_pct", nestedNumber(analysis, ["tone_balance", "high_share_pct"])),
            ("air_share_pct", nestedNumber(analysis, ["tone_balance", "air_share_pct"])),
            ("tilt_db", nestedNumber(analysis, ["tone_balance", "tilt_db"])),
            ("integrated_lufs", nestedNumber(analysis, ["loudness", "integrated_lufs"])),
            ("crest_factor_db", nestedNumber(analysis, ["levels", "crest_factor_db"]))
        ]
    }

    private static func targetBounds(_ metric: String, _ profile: GenreTargetProfile) -> (min: Double, max: Double) {
        switch metric {
        case "low_share_pct": return (profile.lowMinPct, profile.lowMaxPct)
        case "low_mid_share_pct": return (profile.lowMidMinPct, profile.lowMidMaxPct)
        case "mid_share_pct": return (profile.midMinPct, profile.midMaxPct)
        case "high_share_pct": return (profile.highMinPct, profile.highMaxPct)
        case "air_share_pct": return (profile.airMinPct, profile.airMaxPct)
        case "tilt_db": return (profile.tiltMinDb, profile.tiltMaxDb)
        case "integrated_lufs": return (profile.lufsMin, profile.lufsMax)
        case "crest_factor_db": return (profile.crestMinDb, profile.crestMaxDb)
        default: return (0.0, 0.0)
        }
    }

    /// v0.10: sum over measured target metrics of the normalized out-of-range distance:
    /// 0 inside [min, max], otherwise (out-of-range amount) / (target range width).
    /// Dimensionless (target-range widths); lower is closer to the genre target.
    public static func targetDistance(analysis: [String: Any], profile: GenreTargetProfile) -> (total: Double, perMetric: [String: Double], matched: Bool, measuredCount: Int) {
        // A silent range has no measurable tone/loudness metrics (shares are 0 only because there is no signal).
        if (analysis["flags"] as? [String] ?? []).contains("silent_range") {
            return (0.0, [:], false, 0)
        }
        var perMetric: [String: Double] = [:]
        var total = 0.0
        var measuredCount = 0
        var outOfRange = false
        for row in measuredTargetMetrics(analysis) {
            guard let m = row.measured, m.isFinite else { continue }
            measuredCount += 1
            let bounds = targetBounds(row.metric, profile)
            let width = bounds.max - bounds.min
            let scale = width > 0 ? width : 1.0
            var d = 0.0
            if m < bounds.min {
                d = (bounds.min - m) / scale
                outOfRange = true
            } else if m > bounds.max {
                d = (m - bounds.max) / scale
                outOfRange = true
            }
            perMetric[row.metric] = d
            total += d
        }
        let matched = measuredCount > 0 && !outOfRange
        return (total, perMetric, matched, measuredCount)
    }

    /// v0.10: `target_convergence` for compare_ranges with `target_genre` — did B get closer to the genre target than A?
    /// `delta_distance = distance_b − distance_a` (negative = closer). `converged` is true when B is inside all
    /// target ranges (distance_b == 0) or B's distance is strictly smaller than A's.
    public static func targetConvergence(a: [String: Any], b: [String: Any], profile: GenreTargetProfile) -> [String: Any] {
        let distA = targetDistance(analysis: a, profile: profile)
        let distB = targetDistance(analysis: b, profile: profile)
        let distanceA = alRound(distA.total, 4)
        let distanceB = alRound(distB.total, 4)
        let deltaDistance = alRound(distB.total - distA.total, 4)
        let metricOrder = ["low_share_pct", "low_mid_share_pct", "mid_share_pct", "high_share_pct", "air_share_pct", "tilt_db", "integrated_lufs", "crest_factor_db"]
        var improved: [String] = []
        var regressed: [String] = []
        var unchanged: [String] = []
        var metricDistances: [String: Any] = [:]
        for metric in metricOrder {
            guard let da = distA.perMetric[metric], let db = distB.perMetric[metric] else { continue }
            metricDistances[metric] = [
                "distance_a": alRound(da, 4),
                "distance_b": alRound(db, 4),
                "delta_distance": alRound(db - da, 4)
            ] as [String: Any]
            if db < da - 1e-9 { improved.append(metric) }
            else if db > da + 1e-9 { regressed.append(metric) }
            else { unchanged.append(metric) }
        }
        let measuredCount = min(distA.measuredCount, distB.measuredCount)
        let aWithin = distA.matched
        let bWithin = distB.matched
        let converged = measuredCount > 0 && (distB.total == 0 || distB.total < distA.total - 1e-9)
        let directionText: String
        if deltaDistance < 0 { directionText = "closer" }
        else if deltaDistance > 0 { directionText = "farther" }
        else { directionText = "unchanged" }
        var summary = String(format: "target(%@) convergence: distance %.3f → %.3f (Δ %+.3f) — B %@ to target · improved %d", profile.id, distanceA, distanceB, deltaDistance, directionText, improved.count)
        if !improved.isEmpty { summary += " [" + improved.joined(separator: ", ") + "]" }
        summary += " · regressed \(regressed.count)"
        if !regressed.isEmpty { summary += " [" + regressed.joined(separator: ", ") + "]" }
        summary += " · B within target: \(bWithin ? "yes" : "no") (A: \(aWithin ? "yes" : "no")) · converged: \(converged ? "true" : "false")"
        return [
            "genre": profile.id,
            "display_name": profile.displayName,
            "distance_a": distanceA,
            "distance_b": distanceB,
            "delta_distance": deltaDistance,
            "converged": converged,
            "a_within_target": aWithin,
            "b_within_target": bWithin,
            "measured_metric_count": measuredCount,
            "improved_metrics": improved,
            "regressed_metrics": regressed,
            "unchanged_metrics": unchanged,
            "metric_distances": metricDistances,
            "summary": summary,
            "definition": [
                "distance": "목표 지표 8종 각각의 범위 이탈량 ÷ 목표 범위 폭의 합(범위 안 0, 무차원·작을수록 목표에 가까움). 측정 불가(null) 지표는 제외.",
                "delta_distance": "distance_b − distance_a (음수 = B가 A보다 목표에 가까워짐)",
                "converged": "B가 목표 범위 안(distance_b == 0)이거나 B의 distance가 A보다 작으면 true",
                "improved_metrics": "범위 이탈 거리가 줄어든 지표 id 목록",
                "regressed_metrics": "범위 이탈 거리가 늘어난 지표 id 목록"
            ] as [String: Any]
        ]
    }

    private static func bandShare(_ analysis: [String: Any], _ id: String) -> Double? {
        guard let spectrum = analysis["spectrum"] as? [String: Any],
              let bands = spectrum["bands"] as? [[String: Any]] else { return nil }
        for band in bands where (band["id"] as? String) == id {
            return nestedNumber(band, ["share_pct"])
        }
        return nil
    }

    private static func bandBreakdown(_ analysis: [String: Any], _ ids: [String]) -> String {
        var parts: [String] = []
        for id in ids {
            if let v = bandShare(analysis, id) {
                parts.append("\(id) \(fmt(v, 1)) %")
            }
        }
        return parts.isEmpty ? "" : " (" + parts.joined(separator: " + ") + ")"
    }

    /// v0.10: measurement-grounded check hints derived from target deviations and safety flags.
    /// Never asserts a cause — every hint cites the measured number and the target/flag threshold.
    private static func actionableHints(analysis: [String: Any], profile: GenreTargetProfile, deviations: [[String: Any]]) -> [String] {
        var hints: [String] = []
        let low = nestedNumber(analysis, ["tone_balance", "low_share_pct"])
        let high = nestedNumber(analysis, ["tone_balance", "high_share_pct"])
        let air = nestedNumber(analysis, ["tone_balance", "air_share_pct"])
        for dev in deviations {
            guard let metric = dev["metric"] as? String,
                  let direction = dev["direction"] as? String,
                  let measured = dev["measured"] as? NSNumber,
                  let targetMin = dev["target_min"] as? NSNumber,
                  let targetMax = dev["target_max"] as? NSNumber else { continue }
            let m = measured.doubleValue
            let tmin = targetMin.doubleValue
            let tmax = targetMax.doubleValue
            let isAbove = direction == "above"
            let outAmount = isAbove ? (m - tmax) : (tmin - m)
            let dirKo = isAbove ? "초과" : "부족"
            let measuredText = fmt(m, 1)
            let outText = fmt(outAmount, 1)
            let rangeText = String(format: "%.1f–%.1f", tmin, tmax)
            switch metric {
            case "low_share_pct":
                let breakdown = bandBreakdown(analysis, ["sub", "bass"])
                hints.append("저역 low(20–250 Hz) share \(measuredText) % → \(profile.id) 목표 \(rangeText) %보다 \(outText) pp \(dirKo)\(breakdown): 20–250 Hz 대역 EQ/레벨을 조정한 뒤 analyze_range로 재측정해 목표 범위로 들어오는지 확인하세요.")
            case "low_mid_share_pct":
                hints.append("중저역 low_mid(250–500 Hz) share \(measuredText) % → \(profile.id) 목표 \(rangeText) %보다 \(outText) pp \(dirKo): 250–500 Hz 대역 EQ/레벨을 조정한 뒤 analyze_range로 재측정하세요.")
            case "mid_share_pct":
                hints.append("중역 mid(500–2000 Hz) share \(measuredText) % → \(profile.id) 목표 \(rangeText) %보다 \(outText) pp \(dirKo): 500–2000 Hz 대역(보컬·악기 본체) EQ/레벨을 조정한 뒤 analyze_range로 재측정하세요.")
            case "high_share_pct":
                let breakdown = bandBreakdown(analysis, ["high_mid", "presence"])
                hints.append("고중역 high(2–6 kHz) share \(measuredText) % → \(profile.id) 목표 \(rangeText) %보다 \(outText) pp \(dirKo)\(breakdown): 2–6 kHz 대역 EQ/레벨을 조정한 뒤 analyze_range로 재측정하세요.")
            case "air_share_pct":
                let breakdown = bandBreakdown(analysis, ["brilliance", "air"])
                hints.append("에어역 air(6–20 kHz) share \(measuredText) % → \(profile.id) 목표 \(rangeText) %보다 \(outText) pp \(dirKo)\(breakdown): 6–20 kHz 하이셸프/대역 EQ를 조정한 뒤 analyze_range로 재측정하세요.")
            case "tilt_db":
                let lowText = fmt(low, 1)
                let hiAirText = fmt((high ?? 0.0) + (air ?? 0.0), 1)
                hints.append("스펙트럴 tilt \(measuredText) dB → \(profile.id) 목표 \(rangeText) dB보다 \(outText) dB \(dirKo): low share \(lowText) %와 high+air share \(hiAirText) %의 균형을 함께 확인한 뒤 EQ를 조정하고 재측정하세요.")
            case "integrated_lufs":
                hints.append("통합 라우드니스 \(measuredText) LUFS → \(profile.id) 목표 \(rangeText) LUFS보다 \(outText) LU \(dirKo): 마스터/버스 게인과 리미터 출력을 조정해 목표 범위 안으로 들어오는지 analyze_range로 재측정하세요.")
            case "crest_factor_db":
                hints.append("크레스트 팩터 \(measuredText) dB → \(profile.id) 목표 \(rangeText) dB보다 \(outText) dB \(dirKo): 다이내믹 처리(컴프레서·리미터) 설정이나 트랜지언트 레벨을 점검하고 crest_factor_db가 목표 범위 안으로 들어오는지 재측정하세요(원인은 측정치만으로 단정하지 않음).")
            default:
                break
            }
        }
        hints.append(contentsOf: flagHints(analysis: analysis))
        hints.append(contentsOf: spectralAndMonoHints(analysis: analysis))
        if hints.isEmpty {
            hints.append("측정된 모든 지표가 \(profile.id) 목표 범위 안이고 경고 플래그도 없습니다 — 현재 설정을 유지하세요. 변경 후에는 compare_ranges(target_genre: \"\(profile.displayName)\")로 A→B 수렴(target_convergence)을 확인할 수 있습니다.")
        } else {
            hints.append("변경 후에는 analyze_range(target_genre: \"\(profile.displayName)\")로 재측정하거나, 수정 전 range를 A로 두고 compare_ranges(target_genre: \"\(profile.displayName)\")로 target_convergence(거리 감소·개선/악화 지표)를 확인하세요.")
        }
        return hints
    }

    // MARK: - v0.12: spectral issues, mono compatibility, reference comparison

    private static func anyDouble(_ any: Any?) -> Double? {
        if let n = any as? NSNumber { return n.doubleValue }
        if let d = any as? Double { return d }
        return nil
    }

    /// Deterministic safety-flag hints (clipping, headroom, phase, DC, balance, silence).
    /// Shared by the genre-target `actionable_hints` and the top-level `actionable_hints`.
    private static func flagHints(analysis: [String: Any]) -> [String] {
        var hints: [String] = []
        let flags = analysis["flags"] as? [String] ?? []
        let levels = analysis["levels"] as? [String: Any] ?? [:]
        let stereo = analysis["stereo"] as? [String: Any] ?? [:]
        if flags.contains("clipping_detected") {
            let clipped = (levels["clipped_samples"] as? NSNumber)?.intValue ?? 0
            let hr = nestedNumber(levels, ["headroom_db"])
            hints.append("클리핑 경고 clipping_detected: 클리핑 샘플 \(clipped)개(임계 |x| ≥ 1.0 = 0 dBFS, headroom \(fmt(hr, 2)) dB) — 마스터/버스 게인을 낮추고(예: −1~−3 dB) clipped_samples 0·headroom_db ≥ 1 dB가 되는지 재측정하세요.")
        }
        if flags.contains("low_headroom") {
            let hr = nestedNumber(levels, ["headroom_db"])
            let peak = nestedNumber(levels, ["peak_dbfs", "max"])
            hints.append("헤드룸 경고 low_headroom: headroom \(fmt(hr, 2)) dB(peak \(fmt(peak, 2)) dBFS, 경고 임계 < \(fmt(headroomWarningDb, 1)) dB) — 최고 피크가 −1 dBFS 이하가 되도록 마스터/버스 레벨을 낮춘 뒤 재측정하세요.")
        }
        if flags.contains("negative_phase_correlation") || flags.contains("low_phase_correlation") {
            let phaseFlag = flags.contains("negative_phase_correlation") ? "negative_phase_correlation" : "low_phase_correlation"
            let corr = nestedNumber(stereo, ["phase_correlation"])
            let mono = nestedNumber(stereo, ["mono_sum_loss_db"])
            let sideMid = nestedNumber(stereo, ["side_mid_ratio_db"])
            hints.append("위상 경고 \(phaseFlag): L/R 위상 상관도 \(fmt(corr, 3))(임계 < \(fmt(lowPhaseCorrelationThreshold, 1))), 모노 합 손실 \(fmt(mono, 2)) dB, 사이드/미드 \(fmt(sideMid, 2)) dB — 역상 여부·위상 관련 처리(폭 확장 등)를 점검하고 phase_correlation·mono_sum_loss_db를 재측정하세요.")
        }
        if flags.contains("dc_offset") {
            let dcL = nestedNumber(levels, ["dc_offset", "L"])
            let dcR = nestedNumber(levels, ["dc_offset", "R"])
            hints.append("DC 오프셋 경고 dc_offset: L \(fmt(dcL, 3)) · R \(fmt(dcR, 3))(임계 |\(dcOffsetThreshold)|) — DC 제거/하이패스 필터나 리전 경계를 확인한 뒤 재측정하세요.")
        }
        if flags.contains("stereo_imbalance") {
            let bal = nestedNumber(stereo, ["stereo_balance_db"])
            hints.append("스테레오 밸런스 경고 stereo_imbalance: L/R 밸런스 \(fmt(bal, 2)) dB(임계 |\(fmt(stereoImbalanceThresholdDb, 1))| dB) — 팬·밸런스 조정 후 재측정하세요.")
        }
        if flags.contains("silent_range") {
            hints.append("무음 구간 silent_range: 피크 0(측정 가능한 지표 없음) — 재생 중인 구간에서 measure_range로 다시 구간을 만든 뒤 analyze_range를 호출하세요.")
        }
        return hints
    }

    private static func issueLabel(_ code: String) -> String {
        switch code {
        case "boxiness": return "200–400 Hz 박스감/뭉침"
        case "harshness": return "3.5–6.5 kHz 거칠음"
        case "sibilance": return "5–8 kHz 치찰음"
        case "sub_bass_phase_cancellation": return "서브베이스(<80 Hz) 위상 상쇄"
        default: return "공진(resonance)"
        }
    }

    /// v0.12: detects protruding 1/3-octave resonances / boxiness / harshness / sibilance and
    /// sub-bass (<80 Hz) phase cancellation from the 1/3-octave band mean-square energies.
    /// All rules are deterministic threshold conditions and never assert a cause.
    public static func buildSpectralIssues(thirdOctaveMS: [Double], thirdOctaveStereoMS: [Double] = [], subCorrelation: Double?, isSilent: Bool) -> [String: Any] {
        let centers = thirdOctaveCenters
        let levels = thirdOctaveMS.map { v -> Double? in v > 0 && v.isFinite ? 10.0 * log10(v) : nil }
        let totalMS = thirdOctaveMS.reduce(0.0, +)
        func sharePct(_ idx: Int) -> Double {
            guard totalMS > 0, idx >= 0, idx < thirdOctaveMS.count else { return 0.0 }
            return 100.0 * thirdOctaveMS[idx] / totalMS
        }
        let edgeFactor = pow(2.0, 1.0 / 6.0)
        var issues: [[String: Any]] = []
        var codes = Set<String>()

        if !isSilent && totalMS > 0 {
            // 1) narrow protruding peaks vs flanking 1/3-octave bands (prominence)
            for i in 0..<centers.count where i < levels.count {
                let center = centers[i]
                guard center >= 50.0, center <= 12500.0, let lv = levels[i] else { continue }
                let share = sharePct(i)
                guard share >= resonanceMinSharePct else { continue }
                guard i - 1 >= 0, i + 1 < levels.count, let lPrev = levels[i - 1], let lNext = levels[i + 1] else { continue }
                guard lv >= lPrev + 1.0, lv >= lNext + 1.0 else { continue }
                let flankIdx = [i - 4, i - 3, i + 3, i + 4].filter { $0 >= 0 && $0 < levels.count }
                let flankLevels = flankIdx.compactMap { levels[$0] }
                guard flankLevels.count >= 2 else { continue }
                let flankMean = flankLevels.reduce(0.0, +) / Double(flankLevels.count)
                let prominence = lv - flankMean
                guard prominence >= resonanceProminenceThresholdDb else { continue }
                let lo = center / edgeFactor
                let hi = center * edgeFactor
                let severity = prominence >= 10.0 ? "high" : "moderate"
                var peakCodes: [(String, Double)] = []
                if center >= 200.0 && center <= 400.0 {
                    peakCodes.append(("boxiness", resonanceProminenceThresholdDb))
                } else if center >= 3500.0 && center <= 6500.0 {
                    peakCodes.append(("harshness", resonanceProminenceThresholdDb))
                } else {
                    peakCodes.append(("resonance", resonanceProminenceThresholdDb))
                }
                if center >= 5000.0 && center <= 8000.0 && prominence >= sibilanceProminenceThresholdDb {
                    peakCodes.append(("sibilance", sibilanceProminenceThresholdDb))
                }
                for (code, threshold) in peakCodes {
                    let label = issueLabel(code)
                    let msg = String(format: "%@: 1/3옥타브 밴드 중심 %.0f Hz(%.0f–%.0f Hz)가 주변 대역 평균보다 %+.1f dB 돌출(임계 ≥ %.1f dB, 밴드 share %.1f %%, 밴드 레벨 %.1f dBFS)", label, center, lo, hi, prominence, threshold, share, lv)
                    issues.append([
                        "code": code,
                        "type": "resonance_peak",
                        "label": label,
                        "band_hz": [alRound(lo, 1), alRound(hi, 1)],
                        "peak_center_hz": center,
                        "peak_band_hz": [alRound(lo, 1), alRound(hi, 1)],
                        "prominence_db": alRound(prominence, 2),
                        "level_dbfs": alRound(lv, 2),
                        "share_pct": alRound(share, 2),
                        "severity": severity,
                        "threshold_db": threshold,
                        "message": msg
                    ] as [String: Any])
                    codes.insert(code)
                }
            }

            // 2) broader region excess: boxiness (200-400 Hz), harshness (3.5-6.5 kHz)
            func regionCheck(code: String, region: [Double], regionLo: Double, regionHi: Double, flanks: [Double]) {
                guard !codes.contains(code) else { return }
                var regMS = 0.0, regCount = 0
                for c in region {
                    if let idx = centers.firstIndex(of: c), idx < thirdOctaveMS.count, levels[idx] != nil {
                        regMS += thirdOctaveMS[idx]
                        regCount += 1
                    }
                }
                var flMS = 0.0, flCount = 0
                for c in flanks {
                    if let idx = centers.firstIndex(of: c), idx < thirdOctaveMS.count, levels[idx] != nil {
                        flMS += thirdOctaveMS[idx]
                        flCount += 1
                    }
                }
                guard regCount > 0, flCount > 0, regMS > 0, flMS > 0 else { return }
                let regMeanDb = 10.0 * log10(regMS / Double(regCount))
                let flMeanDb = 10.0 * log10(flMS / Double(flCount))
                let excess = regMeanDb - flMeanDb
                let regShare = totalMS > 0 ? 100.0 * regMS / totalMS : 0.0
                guard excess >= regionExcessThresholdDb, regShare >= regionMinSharePct else { return }
                let label = issueLabel(code)
                let severity = excess >= 7.0 ? "high" : "moderate"
                let msg = String(format: "%@: %.0f–%.0f Hz 영역 평균이 인접 영역 평균보다 %+.1f dB 높음(임계 ≥ %.1f dB, 영역 share %.1f %%, 영역 평균 %.1f dBFS)", label, regionLo, regionHi, excess, regionExcessThresholdDb, regShare, regMeanDb)
                issues.append([
                    "code": code,
                    "type": "region_excess",
                    "label": label,
                    "band_hz": [regionLo, regionHi],
                    "region_centers_hz": region,
                    "region_excess_db": alRound(excess, 2),
                    "level_dbfs": alRound(regMeanDb, 2),
                    "share_pct": alRound(regShare, 2),
                    "severity": severity,
                    "threshold_db": regionExcessThresholdDb,
                    "message": msg
                ] as [String: Any])
                codes.insert(code)
            }
            regionCheck(code: "boxiness", region: [200.0, 250.0, 315.0, 400.0], regionLo: 200.0, regionHi: 400.0, flanks: [125.0, 160.0, 500.0, 630.0])
            regionCheck(code: "harshness", region: [4000.0, 5000.0, 6300.0], regionLo: 3500.0, regionHi: 6500.0, flanks: [2500.0, 3150.0, 8000.0, 10000.0])
        }

        // 3) sub-bass (<80 Hz) L/R correlation — significance uses the stereo (side-inclusive) energy so a
        // fully cancelled out-of-phase sub-bass (mono mix energy ≈ 0) is still evaluated.
        let subIdx = centers.indices.filter { centers[$0] < subBassLowpassHz && $0 < thirdOctaveMS.count }
        let subMS = subIdx.reduce(0.0) { $0 + thirdOctaveMS[$1] }
        let stereoSource = thirdOctaveStereoMS.count == thirdOctaveMS.count && thirdOctaveStereoMS.reduce(0.0, +) > 0
        let subStereoTotal = stereoSource ? thirdOctaveStereoMS.reduce(0.0, +) : totalMS
        let subStereoMS = subIdx.reduce(0.0) { $0 + (stereoSource ? thirdOctaveStereoMS[$1] : thirdOctaveMS[$1]) }
        let subShare = subStereoTotal > 0 ? 100.0 * subStereoMS / subStereoTotal : 0.0
        let subEvaluated = !isSilent && subCorrelation != nil && subShare >= subBassMinSharePct
        if subEvaluated, let corr = subCorrelation, corr < subBassCorrelationThreshold {
            let label = issueLabel("sub_bass_phase_cancellation")
            let severity = corr < 0 ? "high" : "moderate"
            let msg = String(format: "%@: 80 Hz 저역통과 L/R 상관도 %+.3f(임계 < %.2f), <80 Hz 대역 share %.1f %%", label, corr, subBassCorrelationThreshold, subShare)
            issues.append([
                "code": "sub_bass_phase_cancellation",
                "type": "phase_cancellation",
                "label": label,
                "band_hz": [20.0, 80.0],
                "sub_bass_correlation": alRound(corr, 4),
                "share_pct": alRound(subShare, 2),
                "severity": severity,
                "threshold": subBassCorrelationThreshold,
                "message": msg
            ] as [String: Any])
            codes.insert("sub_bass_phase_cancellation")
        }

        let highest: String
        if issues.contains(where: { ($0["severity"] as? String) == "high" }) { highest = "high" }
        else if !issues.isEmpty { highest = "moderate" }
        else { highest = "none" }
        let subObj: [String: Any] = [
            "low_pass_hz": subBassLowpassHz,
            "band_range_hz": [25.0, 71.3],
            "share_pct": alRound(subShare, 2),
            "correlation": optAny(subCorrelation.map { alRound($0, 4) }),
            "evaluated": subEvaluated,
            "threshold": subBassCorrelationThreshold,
            "min_share_pct": subBassMinSharePct
        ]
        return [
            "detected": !issues.isEmpty,
            "count": issues.count,
            "highest_severity": highest,
            "codes": issues.compactMap { $0["code"] as? String },
            "issues": issues,
            "sub_bass": subObj,
            "thresholds": [
                "resonance_prominence_db": resonanceProminenceThresholdDb,
                "sibilance_prominence_db": sibilanceProminenceThresholdDb,
                "resonance_min_share_pct": resonanceMinSharePct,
                "region_excess_db": regionExcessThresholdDb,
                "region_min_share_pct": regionMinSharePct,
                "sub_bass_lowpass_hz": subBassLowpassHz,
                "sub_bass_correlation": subBassCorrelationThreshold,
                "sub_bass_min_share_pct": subBassMinSharePct
            ] as [String: Any],
            "method": "Hann 2048 FFT(hop 1024) 1/3옥타브 30밴드(25 Hz–20 kHz) 에너지. 공진/뭉침: 밴드가 양옆 ±1밴드보다 ≥1 dB 높고 ±3~4밴드 측면 평균보다 ≥6 dB(치찰음 5–8 kHz는 ≥8 dB) 돌출하며 전체 share ≥0.5 %. 영역 초과: 200–400 Hz(박스감)·3.5–6.5 kHz(거칠음) 영역 평균이 인접 영역 평균 대비 ≥4 dB 높고 share ≥1 %. 서브베이스: 80 Hz 2차 저역통과(L/R) 상관도 <0.3이고 <80 Hz share ≥2 %. 임계치는 관측 조건이며 원인을 단정하지 않습니다.",
            "definitions": [
                "prominence_db": "1/3옥타브 밴드 레벨 − 측면(±3·±4밴드) 레벨 평균(dB)",
                "region_excess_db": "영역 밴드 평균 레벨 − 인접 영역 밴드 평균 레벨(dB)",
                "sub_bass_correlation": "80 Hz 저역통과 필터를 통과한 L/R 파형의 피어슨 상관계수(−1..1)"
            ] as [String: Any]
        ]
    }

    /// v0.12: mono fold-down compatibility — per-band mono loss (mono vs stereo energy in each
    /// of the 8 bands), correlation, sub-bass correlation and a deterministic rating.
    public static func buildMonoCompatibility(overallLossDb: Double?, correlation: Double?, monoEnergyPct: Double?, bandMonoMS: [Double], bandStereoMS: [Double], bandShares: [Double], subCorrelation: Double?, subSharePct: Double, isSilent: Bool) -> [String: Any] {
        let nBands = min(bands.count, min(bandMonoMS.count, bandStereoMS.count))
        var bandRows: [[String: Any]] = []
        var problemBands: [String] = []
        var flags: [String] = []
        var worstId: String? = nil
        var worstLoss: Double = 0.0
        var worstCancelled = false
        var cancelledBand = false
        for i in 0..<nBands {
            let b = bands[i]
            let share = i < bandShares.count ? bandShares[i] : 0.0
            let mono = bandMonoMS[i]
            let stereo = bandStereoMS[i]
            var loss: Double? = nil
            var cancelled = false
            if stereo > 0 {
                if mono > 0 { loss = 10.0 * log10(mono / stereo) }
                else { cancelled = true }
            }
            let significant = share >= monoBandMinSharePct
            if (cancelled && significant) || ((loss ?? 0.0) <= monoBandProblemLossDb && significant) {
                problemBands.append(b.id)
                if cancelled { cancelledBand = true }
            }
            if let l = loss {
                if worstId == nil || l < worstLoss { worstId = b.id; worstLoss = l; worstCancelled = false }
            } else if cancelled && significant {
                if worstId == nil || !worstCancelled { worstId = b.id; worstLoss = -99.0; worstCancelled = true }
            }
            bandRows.append([
                "id": b.id,
                "hz_low": b.hzLow,
                "hz_high": b.hzHigh,
                "mono_loss_db": optAny(loss.map { alRound($0, 2) }),
                "cancelled": cancelled,
                "share_pct": alRound(share, 2)
            ] as [String: Any])
        }

        let subLow = (subCorrelation != nil && subSharePct >= subBassMinSharePct && subCorrelation! < subBassCorrelationThreshold)
        let subNeg = (subCorrelation != nil && subSharePct >= subBassMinSharePct && subCorrelation! < 0.0)
        var effectiveLoss: Double? = overallLossDb
        if effectiveLoss == nil, let c = correlation, c <= -0.99 { effectiveLoss = -60.0 }
        let rating: String
        if isSilent || (overallLossDb == nil && correlation == nil) {
            rating = "unknown"
        } else if (effectiveLoss.map { $0 <= monoPoorLossDb } ?? false) || (correlation.map { $0 <= 0.0 } ?? false) || cancelledBand || subNeg {
            rating = "poor"
        } else if (effectiveLoss.map { $0 <= monoCautionLossDb } ?? false) || (correlation.map { $0 < monoCautionCorrelation } ?? false) || !problemBands.isEmpty || subLow {
            rating = "caution"
        } else {
            rating = "good"
        }

        if rating == "poor" { flags.append("mono_compatibility_poor") }
        if rating == "caution" { flags.append("mono_compatibility_caution") }
        if cancelledBand { flags.append("band_cancellation") }
        if subLow { flags.append("sub_bass_correlation_low") }
        if let c = correlation, c < lowPhaseCorrelationThreshold { flags.append("low_phase_correlation") }

        let message: String
        switch rating {
        case "unknown":
            message = "무음 구간 — 모노 호환성을 측정할 수 없습니다."
        case "good":
            message = "모노 호환성 양호: 모노 합산 손실 \(fmt(overallLossDb, 2, suffix: " dB"))(상관도 \(fmt(correlation, 3))), 문제 대역 없음."
        case "caution":
            let extra = problemBands.isEmpty ? "" : " 문제 대역 " + problemBands.joined(separator: ", ") + "."
            message = "모노 호환성 주의: 모노 합산 손실 \(fmt(overallLossDb, 2, suffix: " dB"))(상관도 \(fmt(correlation, 3))).\(extra)"
        default:
            let extra = problemBands.isEmpty ? "" : " 문제 대역 " + problemBands.joined(separator: ", ") + "."
            message = "모노 호환성 나쁨: 모노 합산 손실 \(fmt(overallLossDb, 2, suffix: " dB"))(상관도 \(fmt(correlation, 3))).\(extra)"
        }

        var worstObj: Any = NSNull()
        if let wid = worstId {
            worstObj = [
                "id": wid,
                "mono_loss_db": worstCancelled ? NSNull() : alRound(worstLoss, 2),
                "cancelled": worstCancelled
            ] as [String: Any]
        }

        return [
            "rating": rating,
            "fold_down_loss_db": optAny(overallLossDb.map { alRound($0, 2) }),
            "phase_correlation": optAny(correlation.map { alRound($0, 4) }),
            "mono_energy_pct_of_stereo": optAny(monoEnergyPct.map { alRound($0, 2) }),
            "sub_bass": [
                "low_pass_hz": subBassLowpassHz,
                "correlation": optAny(subCorrelation.map { alRound($0, 4) }),
                "share_pct": alRound(subSharePct, 2),
                "threshold": subBassCorrelationThreshold
            ] as [String: Any],
            "band_losses": bandRows,
            "problem_bands": problemBands,
            "worst_band": worstObj,
            "flags": flags,
            "thresholds": [
                "poor_loss_db": monoPoorLossDb,
                "caution_loss_db": monoCautionLossDb,
                "caution_correlation": monoCautionCorrelation,
                "band_problem_loss_db": monoBandProblemLossDb,
                "band_min_share_pct": monoBandMinSharePct,
                "sub_bass_correlation": subBassCorrelationThreshold
            ] as [String: Any],
            "message": message,
            "method": "모노 합(sum 0.5L+0.5R)과 스테레오 평균(0.5(L²+R²))의 에너지 비로 밴드별·전체 모노 합산 손실을 계산합니다(10log10, 음수 = 모노에서 손실). 기준: 전체 손실 ≤ −3 dB·상관도 ≤ 0·유의미한 밴드(share ≥2 %) 완전 상쇄 = poor, 손실 ≤ −1.5 dB·상관도 < 0.5·밴드 손실 ≤ −3 dB·서브 상관도 < 0.3 = caution, 그 외 good."
        ]
    }

    /// v0.12: low-pass (2nd-order, 80 Hz) L/R correlation used to detect sub-bass phase cancellation.
    public static func subBassCorrelation(left: [Float], right: [Float], n: Int, cutoffHz: Double = subBassLowpassHz, sampleRate: Int = ALSampleRate) -> Double? {
        guard sampleRate == 48000, n > 0 else { return nil }
        let w0 = 2.0 * Double.pi * cutoffHz / Double(sampleRate)
        let cosw = cos(w0)
        let sinw = sin(w0)
        let alpha = sinw / (2.0 * 0.70710678)
        let a0 = 1.0 + alpha
        let b0 = (1.0 - cosw) / 2.0 / a0
        let b1 = (1.0 - cosw) / a0
        let b2 = b0
        let a1 = -2.0 * cosw / a0
        let a2 = (1.0 - alpha) / a0
        var s1L = 0.0, s2L = 0.0, s1R = 0.0, s2R = 0.0
        var sumL2 = 0.0, sumR2 = 0.0, sumLR = 0.0
        let count = min(n, min(left.count, right.count))
        for i in 0..<count {
            let xl = Double(left[i])
            let xr = Double(right[i])
            let yl = b0 * xl + s1L
            s1L = b1 * xl - a1 * yl + s2L
            s2L = b2 * xl - a2 * yl
            let yr = b0 * xr + s1R
            s1R = b1 * xr - a1 * yr + s2R
            s2R = b2 * xr - a2 * yr
            sumL2 += yl * yl
            sumR2 += yr * yr
            sumLR += yl * yr
        }
        let denom = sqrt(sumL2 * sumR2)
        guard denom > 0, denom.isFinite else { return nil }
        return max(-1.0, min(1.0, sumLR / denom))
    }

    /// v0.12: engineer-level hints from spectral_issues and mono_compatibility (measured numbers, no causal claims).
    private static func spectralAndMonoHints(analysis: [String: Any]) -> [String] {
        var hints: [String] = []
        let issues = analysis["spectral_issues"] as? [String: Any] ?? [:]
        let issueRows = issues["issues"] as? [[String: Any]] ?? []
        for row in issueRows {
            let code = row["code"] as? String ?? ""
            let severity = row["severity"] as? String ?? "moderate"
            let threshold = anyDouble(row["threshold_db"]) ?? (code == "sibilance" ? sibilanceProminenceThresholdDb : resonanceProminenceThresholdDb)
            let share = anyDouble(row["share_pct"]) ?? 0.0
            let peakCenter = anyDouble(row["peak_center_hz"])
            let peakBand = row["peak_band_hz"] as? [Any] ?? []
            let peakLo = peakBand.count > 0 ? anyDouble(peakBand[0]) : nil
            let peakHi = peakBand.count > 1 ? anyDouble(peakBand[1]) : nil
            switch code {
            case "boxiness":
                if let p = anyDouble(row["prominence_db"]), let c = peakCenter {
                    hints.append(String(format: "스펙트럴 문제 boxiness(200–400 Hz 박스감/뭉침, %@): 1/3옥타브 밴드 %.0f Hz(%.0f–%.0f Hz)가 주변 대역 평균보다 %+.1f dB 돌출(임계 ≥ %.1f dB, share %.1f %%) — 200–400 Hz 부근의 좁은 EQ 컷(예: −2~−4 dB)이나 저중역 악기 레벨을 조정한 뒤 analyze_range로 재측정하세요(원인은 측정치만으로 단정하지 않음).", severity, c, peakLo ?? 0, peakHi ?? 0, p, threshold, share))
                } else if let ex = anyDouble(row["region_excess_db"]) {
                    hints.append(String(format: "스펙트럴 문제 boxiness(200–400 Hz 박스감/뭉침, %@): 200–400 Hz 영역 평균이 인접 영역 평균보다 %+.1f dB 높음(임계 ≥ %.1f dB, share %.1f %%) — 200–400 Hz 부근 EQ/레벨을 조정한 뒤 analyze_range로 재측정하세요.", severity, ex, threshold, share))
                }
            case "harshness":
                if let p = anyDouble(row["prominence_db"]), let c = peakCenter {
                    hints.append(String(format: "스펙트럴 문제 harshness(3.5–6.5 kHz 거칠음, %@): 1/3옥타브 밴드 %.0f Hz(%.0f–%.0f Hz)가 주변 대역 평균보다 %+.1f dB 돌출(임계 ≥ %.1f dB, share %.1f %%) — 3.5–6.5 kHz 부근의 좁은 EQ 컷(디에서/벨)이나 보컬·심벌·기타 등 고중역 악기 레벨을 점검하고 재측정하세요.", severity, c, peakLo ?? 0, peakHi ?? 0, p, threshold, share))
                } else if let ex = anyDouble(row["region_excess_db"]) {
                    hints.append(String(format: "스펙트럴 문제 harshness(3.5–6.5 kHz 거칠음, %@): 3.5–6.5 kHz 영역 평균이 인접 영역 평균보다 %+.1f dB 높음(임계 ≥ %.1f dB, share %.1f %%) — 3.5–6.5 kHz 대역 레벨·디에서를 점검하고 재측정하세요.", severity, ex, threshold, share))
                }
            case "sibilance":
                if let p = anyDouble(row["prominence_db"]), let c = peakCenter {
                    hints.append(String(format: "스펙트럴 문제 sibilance(5–8 kHz 치찰음, %@): 1/3옥타브 밴드 %.0f Hz(%.0f–%.0f Hz)가 주변 대역 평균보다 %+.1f dB 돌출(임계 ≥ %.1f dB, share %.1f %%) — 5–8 kHz 디에서(드포인트)나 하이셸프를 점검한 뒤 재측정하세요.", severity, c, peakLo ?? 0, peakHi ?? 0, p, threshold, share))
                }
            case "resonance":
                if let p = anyDouble(row["prominence_db"]), let c = peakCenter {
                    hints.append(String(format: "스펙트럴 문제 resonance(공진, %@): 1/3옥타브 밴드 %.0f Hz(%.0f–%.0f Hz)가 주변 대역 평균보다 %+.1f dB 돌출(임계 ≥ %.1f dB, share %.1f %%) — 해당 주파수 부근의 좁은 Q EQ 컷으로 시도한 뒤 analyze_range로 재측정하세요.", severity, c, peakLo ?? 0, peakHi ?? 0, p, threshold, share))
                }
            case "sub_bass_phase_cancellation":
                let corr = anyDouble(row["sub_bass_correlation"]) ?? 0.0
                hints.append(String(format: "스펙트럴 문제 sub_bass_phase_cancellation(<80 Hz 위상 상쇄, %@): 80 Hz 저역통과 L/R 상관도 %+.3f(임계 < %.2f), <80 Hz share %.1f %% — 서브베이스 레이어의 극성·지연(모노화)을 점검하고 mono_compatibility·sub_bass를 재측정하세요.", severity, corr, subBassCorrelationThreshold, share))
            default:
                break
            }
        }
        if let mono = analysis["mono_compatibility"] as? [String: Any], let rating = mono["rating"] as? String, rating == "caution" || rating == "poor" {
            let problems = mono["problem_bands"] as? [String] ?? []
            let problemText = problems.isEmpty ? "뚜렷한 문제 대역 없음" : "문제 대역 " + problems.joined(separator: ", ")
            hints.append("모노 호환성 \(rating): 모노 합산 손실 \(fmt(anyDouble(mono["fold_down_loss_db"]), 2, suffix: " dB"))(상관도 \(fmt(anyDouble(mono["phase_correlation"]), 3))), \(problemText) — 폭 확장·스테레오 딜레이·역상 처리나 해당 대역의 사이드 성분을 점검하고 analyze_range로 mono_compatibility를 재측정하세요.")
        }
        return hints
    }

    /// Top-level `actionable_hints` for analyze_range (safety flags + spectral issues + mono compatibility).
    private static func topLevelDiagnosticHints(analysis: [String: Any]) -> [String] {
        var hints = flagHints(analysis: analysis)
        hints.append(contentsOf: spectralAndMonoHints(analysis: analysis))
        if hints.isEmpty {
            hints.append("관측된 스펙트럴 문제·모노 호환성 경고·안전 플래그가 없습니다 — 현재 설정을 유지하세요. 변경 전후 비교는 compare_ranges로, 장르 목표 대비 확인은 analyze_range(target_genre: …)로 할 수 있습니다.")
        } else {
            hints.append("수정 후에는 analyze_range로 재측정하고 compare_ranges로 A→B 차이를 확인하세요.")
        }
        return hints
    }

    // MARK: - v0.12: reference audio comparison (LUFS-matched)

    private static func analysisBands8(_ analysis: [String: Any]) -> [[String: Any]] {
        return (analysis["spectrum"] as? [String: Any] ?? [:])["bands"] as? [[String: Any]] ?? []
    }

    private static func analysisThirdOctave(_ analysis: [String: Any]) -> [[String: Any]] {
        return (analysis["spectrum"] as? [String: Any] ?? [:])["third_octave_bands"] as? [[String: Any]] ?? []
    }

    private static func refPair(_ mixValue: Double?, _ refValue: Double?, digits: Int = 2) -> [String: Any] {
        var obj: [String: Any] = ["mix": comparisonValue(mixValue, digits), "ref": comparisonValue(refValue, digits)]
        if let m = mixValue, let r = refValue, m.isFinite, r.isFinite { obj["delta"] = alRound(m - r, digits) } else { obj["delta"] = NSNull() }
        return obj
    }

    /// v0.12: 8-band LUFS-matched deltas: (mix band energy − mix LUFS) − (ref band energy − ref LUFS).
    /// Positive = the mix is louder than the reference in that band once both are matched to the same loudness.
    public static func referenceBandComparison(mix: [String: Any], reference: [String: Any]) -> (rows: [[String: Any]], distanceRmsDb: Double?, validCount: Int) {
        let lufsMix = nestedNumber(mix, ["loudness", "integrated_lufs"])
        let lufsRef = nestedNumber(reference, ["loudness", "integrated_lufs"])
        let mixBands = analysisBands8(mix)
        let refBands = analysisBands8(reference)
        var rows: [[String: Any]] = []
        var sumSq = 0.0
        var valid = 0
        let count = min(mixBands.count, refBands.count)
        for i in 0..<count {
            let mb = mixBands[i]
            let rb = refBands[i]
            let id = (mb["id"] as? String) ?? (rb["id"] as? String) ?? "band\(i)"
            let eMix = nestedNumber(mb, ["energy_dbfs"])
            let eRef = nestedNumber(rb, ["energy_dbfs"])
            let hzLow: Any = (mb["hz_low"] ?? rb["hz_low"]) ?? NSNull()
            let hzHigh: Any = (mb["hz_high"] ?? rb["hz_high"]) ?? NSNull()
            let mixShare = nestedNumber(mb, ["share_pct"]) ?? 0.0
            let refShare = nestedNumber(rb, ["share_pct"]) ?? 0.0
            let active = max(mixShare, refShare) >= referenceBandActiveSharePct
            var relMix: Double? = nil
            var relRef: Double? = nil
            var delta: Double? = nil
            if let em = eMix, let lm = lufsMix { relMix = em - lm }
            if let er = eRef, let lr = lufsRef { relRef = er - lr }
            if let a = relMix, let b = relRef {
                delta = a - b
                if active {
                    sumSq += delta! * delta!
                    valid += 1
                }
            }
            rows.append([
                "id": id,
                "hz_low": hzLow,
                "hz_high": hzHigh,
                "mix_energy_dbfs": comparisonValue(eMix, 2),
                "ref_energy_dbfs": comparisonValue(eRef, 2),
                "mix_rel_lufs_db": comparisonValue(relMix, 2),
                "ref_rel_lufs_db": comparisonValue(relRef, 2),
                "delta_db": comparisonValue(delta, 2),
                "mix_share_pct": comparisonValue(mixShare, 2),
                "ref_share_pct": comparisonValue(refShare, 2),
                "active": active
            ] as [String: Any])
        }
        let rms: Double? = valid > 0 ? sqrt(sumSq / Double(valid)) : nil
        return (rows, rms, valid)
    }

    /// v0.12: 1/3-octave (30 bands, 25 Hz–20 kHz) LUFS-matched deltas + largest deviations.
    private static func thirdOctaveComparison(mix: [String: Any], reference: [String: Any]) -> (rows: [[String: Any]], largest: [[String: Any]], distanceRmsDb: Double?) {
        let lufsMix = nestedNumber(mix, ["loudness", "integrated_lufs"])
        let lufsRef = nestedNumber(reference, ["loudness", "integrated_lufs"])
        let mixBands = analysisThirdOctave(mix)
        let refBands = analysisThirdOctave(reference)
        var rows: [[String: Any]] = []
        var withDelta: [(Double, [String: Any])] = []
        var sumSq = 0.0
        var valid = 0
        let count = min(mixBands.count, refBands.count)
        for i in 0..<count {
            let mb = mixBands[i]
            let rb = refBands[i]
            let center = nestedNumber(mb, ["center_hz"]) ?? nestedNumber(rb, ["center_hz"]) ?? 0.0
            let eMix = nestedNumber(mb, ["energy_dbfs"])
            let eRef = nestedNumber(rb, ["energy_dbfs"])
            let hzLow: Any = (mb["hz_low"] ?? rb["hz_low"]) ?? NSNull()
            let hzHigh: Any = (mb["hz_high"] ?? rb["hz_high"]) ?? NSNull()
            let mixShare = nestedNumber(mb, ["share_pct"]) ?? 0.0
            let refShare = nestedNumber(rb, ["share_pct"]) ?? 0.0
            let active = max(mixShare, refShare) >= thirdOctaveActiveSharePct
            var relMix: Double? = nil
            var relRef: Double? = nil
            var delta: Double? = nil
            if let em = eMix, let lm = lufsMix { relMix = em - lm }
            if let er = eRef, let lr = lufsRef { relRef = er - lr }
            if let a = relMix, let b = relRef {
                delta = a - b
                if active {
                    sumSq += delta! * delta!
                    valid += 1
                }
            }
            var row: [String: Any] = [
                "center_hz": center,
                "hz_low": hzLow,
                "hz_high": hzHigh,
                "mix_energy_dbfs": comparisonValue(eMix, 2),
                "ref_energy_dbfs": comparisonValue(eRef, 2),
                "mix_rel_lufs_db": comparisonValue(relMix, 2),
                "ref_rel_lufs_db": comparisonValue(relRef, 2),
                "delta_db": comparisonValue(delta, 2),
                "mix_share_pct": alRound(mixShare, 2),
                "ref_share_pct": alRound(refShare, 2),
                "active": active
            ]
            if let d = delta, refShare >= thirdOctaveActiveSharePct {
                row["abs_delta_db"] = alRound(abs(d), 2)
                withDelta.append((abs(d), row))
            }
            rows.append(row)
        }
        let sorted = withDelta.sorted { $0.0 > $1.0 }.prefix(5).map { $0.1 }
        let rms: Double? = valid > 0 ? sqrt(sumSq / Double(valid)) : nil
        return (rows, Array(sorted), rms)
    }

    /// v0.12: LUFS-matched comparison of a mix analysis against an external reference track analysis.
    public static func referenceComparison(mix: [String: Any], reference: [String: Any], referenceInfo: [String: Any] = [:]) -> [String: Any] {
        let mixLufs = nestedNumber(mix, ["loudness", "integrated_lufs"])
        let refLufs = nestedNumber(reference, ["loudness", "integrated_lufs"])
        let bandCmp = referenceBandComparison(mix: mix, reference: reference)
        let third = thirdOctaveComparison(mix: mix, reference: reference)

        let mixLev = mix["levels"] as? [String: Any] ?? [:]
        let refLev = reference["levels"] as? [String: Any] ?? [:]
        let mixDyn = mix["dynamics"] as? [String: Any] ?? [:]
        let refDyn = reference["dynamics"] as? [String: Any] ?? [:]
        let mixSt = mix["stereo"] as? [String: Any] ?? [:]
        let refSt = reference["stereo"] as? [String: Any] ?? [:]
        let dynamics: [String: Any] = [
            "crest_factor_db": refPair(nestedNumber(mixLev, ["crest_factor_db"]), nestedNumber(refLev, ["crest_factor_db"])),
            "loudness_range_hint_lu": refPair(nestedNumber(mixDyn, ["loudness_range_hint_lu"]), nestedNumber(refDyn, ["loudness_range_hint_lu"])),
            "rms_range_db": refPair(nestedNumber(mixDyn, ["rms_range_db"]), nestedNumber(refDyn, ["rms_range_db"]))
        ]
        let mixRating: Any = (mix["mono_compatibility"] as? [String: Any])?["rating"] ?? NSNull()
        let refRating: Any = (reference["mono_compatibility"] as? [String: Any])?["rating"] ?? NSNull()
        let stereo: [String: Any] = [
            "phase_correlation": refPair(nestedNumber(mixSt, ["phase_correlation"]), nestedNumber(refSt, ["phase_correlation"]), digits: 4),
            "mono_sum_loss_db": refPair(nestedNumber(mixSt, ["mono_sum_loss_db"]), nestedNumber(refSt, ["mono_sum_loss_db"])),
            "side_mid_ratio_db": refPair(nestedNumber(mixSt, ["side_mid_ratio_db"]), nestedNumber(refSt, ["side_mid_ratio_db"])),
            "stereo_balance_db": refPair(nestedNumber(mixSt, ["stereo_balance_db"]), nestedNumber(refSt, ["stereo_balance_db"])),
            "mono_compatibility_rating": ["mix": mixRating, "ref": refRating] as [String: Any]
        ]

        var flags: [String] = []
        var overBands: [String] = []
        var underBands: [String] = []
        for row in bandCmp.rows {
            guard let d = anyDouble(row["delta_db"]) else { continue }
            let id = row["id"] as? String ?? "band"
            if d >= referenceBandNotableDeltaDb { overBands.append(id) }
            else if d <= -referenceBandNotableDeltaDb { underBands.append(id) }
        }
        if !overBands.isEmpty { flags.append("mix_bands_above_reference") }
        if !underBands.isEmpty { flags.append("mix_bands_below_reference") }
        let crestPair = dynamics["crest_factor_db"] as? [String: Any] ?? [:]
        if let d = anyDouble(crestPair["delta"]), d <= crestReductionDb { flags.append("crest_lower_than_reference") }
        let corrPair = stereo["phase_correlation"] as? [String: Any] ?? [:]
        if let d = anyDouble(corrPair["delta"]), d <= phaseCorrelationDropThreshold { flags.append("phase_correlation_lower_than_reference") }
        let monoLossPair = stereo["mono_sum_loss_db"] as? [String: Any] ?? [:]
        if let d = anyDouble(monoLossPair["delta"]), d <= monoLossWorsenDb { flags.append("mono_loss_worse_than_reference") }

        let name = referenceInfo["file_name"] as? String ?? "reference"
        var rangeText = ""
        if let s = anyDouble(referenceInfo["start_sec"]), let e = anyDouble(referenceInfo["end_sec"]) {
            rangeText = String(format: " [%.1f–%.1f s]", s, e)
        }
        let lufsText: String
        if let lm = mixLufs, let lr = refLufs {
            lufsText = String(format: "LUFS mix %.1f vs ref %.1f (Δ %+.1f LU → 레퍼런스 음량 기준 보정)", lm, lr, lm - lr)
        } else {
            lufsText = "LUFS n/a"
        }
        var bandParts: [String] = []
        for row in bandCmp.rows {
            if let d = anyDouble(row["delta_db"]) {
                bandParts.append("\(row["id"] as? String ?? "?") \(String(format: "%+.1f", d))")
            }
        }
        var summary = "ref \"\(name)\"\(rangeText): \(lufsText) · 8밴드 Δ dB(\(bandParts.joined(separator: ", "))) · 8밴드 RMS 거리 \(fmt(bandCmp.distanceRmsDb, 2, suffix: " dB"))"
        if let top = third.largest.first, let c = anyDouble(top["center_hz"]), let d = anyDouble(top["delta_db"]) {
            summary += String(format: " · 최대 1/3옥타브 Δ %.0f Hz %+.1f dB", c, d)
        }
        summary += " · crest Δ \(fmt(anyDouble(crestPair["delta"]), 2, suffix: " dB")) · 상관 Δ \(fmt(anyDouble(corrPair["delta"]), 3))"
        if !flags.isEmpty { summary += " · flags: " + flags.joined(separator: ", ") }

        let gainDb: Double? = (mixLufs != nil && refLufs != nil) ? (refLufs! - mixLufs!) : nil
        let deltaLufs: Double? = (mixLufs != nil && refLufs != nil) ? (mixLufs! - refLufs!) : nil
        var out: [String: Any] = [
            "reference": referenceInfo,
            "loudness_matching": [
                "mix_lufs": comparisonValue(mixLufs, 2),
                "ref_lufs": comparisonValue(refLufs, 2),
                "delta_lufs": comparisonValue(deltaLufs, 2),
                "gain_to_match_ref_db": comparisonValue(gainDb, 2),
                "matched_to": "reference_integrated_lufs",
                "note": "대역 delta_db = (mix 밴드 energy_dbfs − mix integrated_lufs) − (ref 밴드 energy_dbfs − ref integrated_lufs). 양수 = 같은 음량(LUFS) 기준에서 mix의 그 대역이 레퍼런스보다 큼. integrated LUFS의 K-weighting을 근사한 상대 레벨 비교입니다."
            ] as [String: Any],
            "bands_8": bandCmp.rows,
            "bands_8_distance_rms_db": comparisonValue(bandCmp.distanceRmsDb, 2),
            "third_octave": [
                "band_count": third.rows.count,
                "distance_rms_db": comparisonValue(third.distanceRmsDb, 2),
                "largest_deltas": third.largest,
                "bands": third.rows
            ] as [String: Any],
            "dynamics": dynamics,
            "stereo": stereo,
            "flags": flags,
            "bands_above_reference": overBands,
            "bands_below_reference": underBands,
            "summary": summary,
            "method": [
                "input": "analyze_range 결과(mix)·로컬 레퍼런스 파일(48 kHz 스테레오 변환 후 같은 MixAnalyzer로 분석)으로 계산한 파생 지표. 원음은 반환하지 않습니다.",
                "loudness_matching": "두 구간을 레퍼런스 integrated_lufs에 맞춘 것으로 보고 밴드별 상대 레벨 차이를 계산",
                "bands_8": "8밴드 energy_dbfs − integrated_lufs 차이(dB)",
                "third_octave": "1/3옥타브 30밴드(25 Hz–20 kHz) 별 같은 LUFS-매칭 delta_db. ref_share_pct ≥ 0.2 % 밴드 중 |delta| 상위 5개를 largest_deltas로",
                "flags": "mix_bands_above/below_reference = 8밴드 |delta_db| ≥ 3 dB 밴드 존재; crest_lower_than_reference = Δcrest ≤ −2 dB; phase_correlation_lower_than_reference = Δcorr ≤ −0.15; mono_loss_worse_than_reference = Δmono_sum_loss ≤ −1 dB",
                "bands_8_distance_rms_db": "mix 또는 ref share ≥ 0.5 %인 활성 8밴드의 LUFS-매칭 delta RMS(dB) — 작을수록 레퍼런스와 톤 밸런스가 가까움(누설만 있는 밴드 제외)"
            ] as [String: Any],
            "definitions": [
                "delta_db": "(mix 밴드 레벨 − mix LUFS) − (ref 밴드 레벨 − ref LUFS). 양수 = 레퍼런스보다 해당 대역이 두드러짐",
                "mix_rel_lufs_db": "mix 밴드 energy_dbfs − mix integrated_lufs"
            ] as [String: Any]
        ]
        if let src = referenceInfo["source"] { out["source"] = src }
        return out
    }

    /// v0.12: did candidate B move closer to the external reference track than A? (8-band LUFS-matched RMS distance)
    public static func referenceConvergence(a: [String: Any], b: [String: Any], reference: [String: Any], referenceInfo: [String: Any] = [:]) -> [String: Any] {
        let cmpA = referenceBandComparison(mix: a, reference: reference)
        let cmpB = referenceBandComparison(mix: b, reference: reference)
        let thA = thirdOctaveComparison(mix: a, reference: reference)
        let thB = thirdOctaveComparison(mix: b, reference: reference)
        let measured = cmpA.validCount > 0 && cmpB.validCount > 0 && cmpA.distanceRmsDb != nil && cmpB.distanceRmsDb != nil
        let distAVal = cmpA.distanceRmsDb ?? 0.0
        let distBVal = cmpB.distanceRmsDb ?? 0.0
        let deltaDistance = measured ? (distBVal - distAVal) : nil
        let converged = measured && (distBVal == 0 || distBVal < distAVal - 1e-9)
        var improved: [String] = []
        var regressed: [String] = []
        var unchanged: [String] = []
        var bandDistances: [String: Any] = [:]
        let count = min(cmpA.rows.count, cmpB.rows.count)
        for i in 0..<count {
            let ra = cmpA.rows[i]
            let rb = cmpB.rows[i]
            guard let da = anyDouble(ra["delta_db"]), let db = anyDouble(rb["delta_db"]) else { continue }
            let id = (ra["id"] as? String) ?? (rb["id"] as? String) ?? "band\(i)"
            let active = ((ra["active"] as? Bool) ?? false) || ((rb["active"] as? Bool) ?? false)
            bandDistances[id] = [
                "delta_a_db": alRound(da, 2),
                "delta_b_db": alRound(db, 2),
                "abs_delta_a_db": alRound(abs(da), 2),
                "abs_delta_b_db": alRound(abs(db), 2),
                "delta_change_db": alRound(abs(db) - abs(da), 2),
                "active": active
            ] as [String: Any]
            guard active else { continue }
            if abs(db) < abs(da) - 0.01 { improved.append(id) }
            else if abs(db) > abs(da) + 0.01 { regressed.append(id) }
            else { unchanged.append(id) }
        }
        let directionText: String
        if let dd = deltaDistance {
            if dd < 0 { directionText = "closer to reference" }
            else if dd > 0 { directionText = "farther from reference" }
            else { directionText = "unchanged" }
        } else {
            directionText = "n/a"
        }
        let name = referenceInfo["file_name"] as? String ?? "reference"
        let thDelta: String
        if let ta = thA.distanceRmsDb, let tb = thB.distanceRmsDb {
            thDelta = String(format: " · 1/3옥타브 RMS %.2f → %.2f dB", ta, tb)
        } else {
            thDelta = ""
        }
        var summary: String = String(format: "reference(%@) convergence: 8밴드 RMS %.2f → %.2f dB (Δ %+.2f) — B %@ · improved %d", name, distAVal, distBVal, deltaDistance ?? 0.0, directionText, improved.count)
        summary += " [" + improved.joined(separator: ", ") + "]"
        summary += " · regressed \(regressed.count)"
        if !regressed.isEmpty { summary += " [" + regressed.joined(separator: ", ") + "]" }
        summary += " · converged: " + (converged ? "true" : "false")
        summary += thDelta
        return [
            "reference_file_name": name,
            "distance_a_db": comparisonValue(cmpA.distanceRmsDb, 2),
            "distance_b_db": comparisonValue(cmpB.distanceRmsDb, 2),
            "delta_distance_db": comparisonValue(deltaDistance, 2),
            "converged": converged,
            "improved_bands": improved,
            "regressed_bands": regressed,
            "unchanged_bands": unchanged,
            "band_distances": bandDistances,
            "distance_third_octave_a_db": comparisonValue(thA.distanceRmsDb, 2),
            "distance_third_octave_b_db": comparisonValue(thB.distanceRmsDb, 2),
            "summary": summary,
            "definition": [
                "distance_db": "mix 또는 ref share ≥ 0.5 %인 활성 8밴드 LUFS-매칭 delta_db의 RMS(dB) — 작을수록 레퍼런스 톤 밸런스에 가까움",
                "delta_distance_db": "distance_b − distance_a (음수 = B가 A보다 레퍼런스에 가까워짐)",
                "converged": "B의 거리가 0이거나 A보다 작으면 true"
            ] as [String: Any]
        ]
    }

    // MARK: - Quick meter (main-window live 8-band + correlation, v0.12)

    public struct QuickMeterResult {
        public let bandSharesPct: [Double]
        public let bandEnergyDbfs: [Double?]
        public let correlation: Double?
    }

    /// Lightweight live meter for the main window: 8-band shares (Hann 2048 FFT, hop 2048, at most
    /// `maxFrames` frames) + L/R correlation from the time-domain sums. Derived measurement only.
    public static func quickMeter(left: [Float], right: [Float], sampleRate: Int = ALSampleRate, maxFrames: Int = 24) -> QuickMeterResult {
        let n = min(left.count, right.count)
        var sumL2 = 0.0, sumR2 = 0.0, sumLR = 0.0
        for i in 0..<n {
            let l = Double(left[i])
            let r = Double(right[i])
            sumL2 += l * l
            sumR2 += r * r
            sumLR += l * r
        }
        let denom = sqrt(sumL2 * sumR2)
        let correlation: Double? = denom > 0 ? max(-1.0, min(1.0, sumLR / denom)) : nil

        let nfft = fftSize
        let half = nfft / 2
        let hop = nfft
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
            let totalFrames: Int = n <= nfft ? 1 : ((n - nfft) / hop + 1)
            let stride = max(1, Int(ceil(Double(totalFrames) / Double(max(1, maxFrames)))))
            var frame = [Double](repeating: 0, count: nfft)
            var idx = 0
            while idx < totalFrames && frames < maxFrames {
                let start = idx * hop
                for i in 0..<nfft {
                    let j = start + i
                    if j < n {
                        frame[i] = 0.5 * (Double(left[j]) + Double(right[j])) * hann[i]
                    } else {
                        frame[i] = 0.0
                    }
                }
                let mags = Radix2FFT.magnitudes(frame)
                if mags.count == half {
                    for k in 1..<half { binPowerSum[k] += mags[k] * mags[k] }
                    frames += 1
                }
                idx += stride
            }
        }
        let scale = (frames > 0) ? (2.0 / (Double(nfft) * windowSumSq * Double(frames))) : 0.0
        let binHz = Double(sampleRate) / Double(nfft)
        var bandMS = [Double](repeating: 0, count: bands.count)
        var totalMS = 0.0
        if scale > 0 {
            var binMS = [Double](repeating: 0, count: half)
            for k in 1..<half { binMS[k] = binPowerSum[k] * scale }
            for (bi, band) in bands.enumerated() {
                var sum = 0.0
                let kLo = max(1, Int(ceil(band.hzLow / binHz)))
                let kHi = min(half - 1, Int(ceil(band.hzHigh / binHz)) - 1)
                if kLo <= kHi {
                    for k in kLo...kHi { sum += binMS[k] }
                }
                bandMS[bi] = sum
                totalMS += sum
            }
        }
        var shares: [Double] = []
        var levels: [Double?] = []
        for ms in bandMS {
            shares.append(totalMS > 0 ? 100.0 * ms / totalMS : 0.0)
            levels.append(ms > 0 && ms.isFinite ? 10.0 * log10(ms) : nil)
        }
        return QuickMeterResult(bandSharesPct: shares, bandEnergyDbfs: levels, correlation: correlation)
    }

    // MARK: - Entry point

    /// Analyzes the whole range audio. `left` and `right` are 48 kHz float samples.
    /// v0.9: when `targetGenre` matches a genre profile, `target_comparison` is appended.
    public static func analyze(left: [Float], right: [Float], sampleRate: Int = ALSampleRate, durationMs: Int, targetGenre: String? = nil, sectionType: String? = nil) -> [String: Any] {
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

        // --- v0.8 tone balance: macro-band share sums + spectral tilt ----------------
        var shareByBand: [String: Double] = [:]
        if spec.bandSharePctExact.count == bands.count {
            for (i, band) in bands.enumerated() { shareByBand[band.id] = spec.bandSharePctExact[i] }
        } else {
            for b in spec.bands {
                if let id = b["id"] as? String, let s = b["share_pct"] as? Double { shareByBand[id] = s }
            }
        }
        func macroShare(_ ids: [String]) -> Double? {
            var total: Double = 0
            for id in ids {
                guard let s = shareByBand[id] else { return nil }
                total += s
            }
            return total
        }
        let lowShare = macroShare(["sub", "bass"])
        let lowMidShare = macroShare(["low_mid"])
        let midShare = macroShare(["mid"])
        let highShare = macroShare(["high_mid", "presence"])
        let airShare = macroShare(["brilliance", "air"])
        let tiltDb: Double? = {
            guard let low = lowShare, let high = highShare, let air = airShare, low > 0, (high + air) > 0 else { return nil }
            return 10.0 * log10((high + air) / low)
        }()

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

        let loudnessRangeHint: Double? = (loud.integrated != nil && loud.momentaryMax != nil) ? (loud.momentaryMax! - loud.integrated!) : nil
        let dynamics: [String: Any] = [
            "window_ms": ALWindowMs,
            "window_count": windowCount,
            "silent_windows": silentWindows,
            "rms_dbfs_min": optAny(windowRmsMinDb.map { alRound($0, 2) }),
            "rms_dbfs_max": optAny(windowRmsMaxDb.map { alRound($0, 2) }),
            "rms_range_db": optAny(windowRmsRangeDb.map { alRound($0, 2) }),
            "loudness_range_hint_lu": optAny(loudnessRangeHint.map { alRound($0, 2) })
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
        // v0.12: 1/3-octave fine spectrum (30 bands, 25 Hz–20 kHz) for precise peak comparison & issues.
        spectrum["third_octave_bands"] = spec.thirdOctaveBands
        spectrum["third_octave_band_count"] = spec.thirdOctaveBands.count

        // v0.8: tone balance summary (macro-band shares and spectral tilt).
        var toneBalance: [String: Any] = [
            "low_share_pct": optAny(lowShare.map { alRound($0, 2) }),
            "low_mid_share_pct": optAny(lowMidShare.map { alRound($0, 2) }),
            "mid_share_pct": optAny(midShare.map { alRound($0, 2) }),
            "high_share_pct": optAny(highShare.map { alRound($0, 2) }),
            "air_share_pct": optAny(airShare.map { alRound($0, 2) }),
            "tilt_db": optAny(tiltDb.map { alRound($0, 2) })
        ]
        toneBalance["definitions"] = [
            "low_share_pct": "sub + bass (20-250 Hz)",
            "low_mid_share_pct": "low_mid (250-500 Hz)",
            "mid_share_pct": "mid (500-2000 Hz)",
            "high_share_pct": "high_mid + presence (2000-6000 Hz)",
            "air_share_pct": "brilliance + air (6000-20000 Hz)",
            "tilt_db": "10*log10((high+air share)/(low share)) — 양수 = 고역 쪽 기울기"
        ] as [String: Any]

        var toneText = "n/a"
        if let low = lowShare, let lowMid = lowMidShare, let mid = midShare, let high = highShare, let air = airShare {
            toneText = "\(fmt(low, 1))/\(fmt(lowMid + mid, 1))/\(fmt(high + air, 1)) % (low/mid/high) · tilt \(fmt(tiltDb, 1)) dB"
        }
        let summary = "peak \(fmt(peakMaxDb, suffix: " dBFS")) · RMS \(fmt(overallRmsDb, suffix: " dBFS")) · crest \(fmt(crestDb, suffix: " dB")) · headroom \(fmt(headroomDb, suffix: " dB")) · LUFS \(fmt(loud.integrated)) · correlation \(fmt(correlation)) · mono loss \(fmt(monoLossDb, suffix: " dB")) · centroid \(fmt(spec.centroidHz, 0, suffix: " Hz")) · dominant band \(spec.dominantBand ?? "n/a") · tone \(toneText)"

        // --- v0.12: spectral issues (resonance/boxiness/harshness/sibilance/sub-bass) & mono compatibility ---
        let subCorr: Double? = isSilent ? nil : subBassCorrelation(left: left, right: right, n: n, sampleRate: sampleRate)
        let thirdTotalMS = spec.thirdOctaveMS.reduce(0.0, +)
        let thirdStereoTotal = spec.thirdOctaveStereoMS.reduce(0.0, +)
        let useStereoThird = spec.thirdOctaveStereoMS.count == spec.thirdOctaveMS.count && thirdStereoTotal > 0
        var subMS = 0.0
        for (i, c) in thirdOctaveCenters.enumerated() where c < subBassLowpassHz && i < spec.thirdOctaveMS.count {
            subMS += useStereoThird ? spec.thirdOctaveStereoMS[i] : spec.thirdOctaveMS[i]
        }
        let subShareTotal = useStereoThird ? thirdStereoTotal : thirdTotalMS
        let subSharePct = subShareTotal > 0 ? 100.0 * subMS / subShareTotal : 0.0
        let spectralIssues = buildSpectralIssues(thirdOctaveMS: spec.thirdOctaveMS, thirdOctaveStereoMS: spec.thirdOctaveStereoMS, subCorrelation: subCorr, isSilent: isSilent)
        let monoEnergyPct: Double? = stereoPower > 0 ? 100.0 * monoPower / stereoPower : nil
        let monoCompat = buildMonoCompatibility(overallLossDb: monoLossDb, correlation: correlation, monoEnergyPct: monoEnergyPct, bandMonoMS: spec.bandMonoMS, bandStereoMS: spec.bandStereoMS, bandShares: spec.bandStereoSharePctExact, subCorrelation: subCorr, subSharePct: subSharePct, isSilent: isSilent)

        var obj: [String: Any] = [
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
            "tone_balance": toneBalance,
            "spectral_issues": spectralIssues,
            "mono_compatibility": monoCompat,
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
                "spectrum": "Hann-windowed 2048-point FFT (hop 1024), mono mix 0.5L+0.5R, per-band mean-square integrated over analyzed frames; third_octave_bands = 1/3-octave 30 bands (25 Hz–20 kHz, edges center/2^(1/6)..center*2^(1/6))",
                "tone_balance": "macro-band share sums of the 8-band share_pct (low=sub+bass, low_mid=low_mid, mid=mid, high=high_mid+presence, air=brilliance+air); tilt_db = 10*log10((high+air share)/(low share))",
                "loudness_range_hint_lu": "momentary_max_lufs - integrated_lufs (짧은 구간 다이나믹 힌트; EBU LRA 대체가 아님)",
                "spectral_issues": "1/3옥타브 30밴드에서 돌출 공진(boxiness 200–400 Hz·harshness 3.5–6.5 kHz·sibilance 5–8 kHz·resonance)과 80 Hz 저역통과 서브베이스(<80 Hz) 위상 상쇄를 결정론적 임계치로 검출(원인 단정 없음)",
                "mono_compatibility": "모노 합(0.5L+0.5R)과 스테레오 평균 에너지의 밴드별·전체 손실(dB), 상관도, 서브베이스 상관도로 모노 호환성을 good/caution/poor로 판정",
                "actionable_hints": "플래그·스펙트럴 문제·모노 호환성 경고에서 나온 측정 수치 인용 점검 힌트(원인 단정 없음)",
                "reference_comparison": "analyze_range/compare_ranges의 선택 인자 reference_path(reference_start_sec·reference_end_sec)로 로컬 레퍼런스 파일을 읽어 LUFS-매칭 8밴드·1/3옥타브 차이, 다이내믹·스테레오 차이를 reference_comparison으로 반환",
                "target_comparison": "analyze_range의 선택 인자 target_genre(\(targetProfileIds.joined(separator: ", ")))로 장르 목표 프로파일과 비교한 편차(관측값 − 목표 중앙값)를 target_comparison에 반환"
            ] as [String: Any]
        ]
        obj["actionable_hints"] = topLevelDiagnosticHints(analysis: obj)
        var enrichedSummary = summary
        if let issueCodes = spectralIssues["codes"] as? [String], !issueCodes.isEmpty {
            enrichedSummary += " · spectral_issues: " + issueCodes.joined(separator: ", ")
        }
        if let rating = monoCompat["rating"] as? String, rating != "unknown" {
            enrichedSummary += " · mono: \(rating) (\(fmt(monoLossDb, 2, suffix: " dB")))"
        }
        obj["summary"] = enrichedSummary
        let resolvedSection = resolveSectionType(sectionType)
        if let s = resolvedSection { obj["section_type"] = s }
        if let raw = targetGenre, let profile = resolveTargetProfile(raw) {
            if let s = resolvedSection, let adj = sectionAdjustedProfile(profile, sectionType: s) {
                var target = compareToTarget(analysis: obj, profile: adj.profile)
                target["section_adjusted_target"] = adj.description
                obj["target_comparison"] = target
                obj["section_adjusted_target"] = adj.description
                let baseSummary = target["summary"] as? String ?? ""
                let sectionNote = "section \(s): \(profile.id) LUFS \(String(format: "%.1f", profile.lufsMin))→\(String(format: "%.1f", adj.profile.lufsMin)) LUFS"
                obj["summary"] = enrichedSummary + " · " + baseSummary + " · " + sectionNote
            } else {
                let target = compareToTarget(analysis: obj, profile: profile)
                obj["target_comparison"] = target
                if let targetSummary = target["summary"] as? String {
                    obj["summary"] = enrichedSummary + " · " + targetSummary
                }
            }
        } else if let s = resolvedSection {
            obj["section_adjusted_target"] = [
                "section_type": s,
                "applied": false,
                "note": "target_genre와 함께 호출하면 \(s) 섹션에 맞춰 타깃 LUFS 허용 하한을 보정합니다."
            ] as [String: Any]
        }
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
        /// v0.8: unrounded per-band share percentages (same order as `bands`) for internal tone math.
        public let bandSharePctExact: [Double]
        /// v0.12: 1/3-octave band objects (30 bands, 25 Hz–20 kHz) with energy_dbfs & share_pct.
        public let thirdOctaveBands: [[String: Any]]
        /// v0.12: unrounded 1/3-octave band mean-square energies (same order as thirdOctaveBands).
        public let thirdOctaveMS: [Double]
        /// v0.12: 8-band stereo mean-square (0.5·(|L|²+|R|²)) for per-band mono fold-down loss.
        public let bandStereoMS: [Double]
        /// v0.12: 8-band mono-mix mean-square (same as the 8-band energy_dbfs source).
        public let bandMonoMS: [Double]
        /// v0.12: 8-band stereo mean-square share percentages (100·band / total stereo) — used for band
        /// significance in mono compatibility so fully cancelled (out-of-phase) bands still count.
        public let bandStereoSharePctExact: [Double]
        /// v0.12: 1/3-octave stereo mean-square energies (same order as thirdOctaveBands).
        public let thirdOctaveStereoMS: [Double]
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
        var stereoBinPowerSum = [Double](repeating: 0, count: half)
        var frames = 0
        if n > 0 && windowSumSq > 0 {
            let totalFrames: Int = n <= nfft ? 1 : ((n - nfft) / fftHop + 1)
            let stride = max(1, Int(ceil(Double(totalFrames) / Double(maxSpectralFrames))))
            var idx = 0
            var frame = [Double](repeating: 0, count: nfft)
            var frameL = [Double](repeating: 0, count: nfft)
            var frameR = [Double](repeating: 0, count: nfft)
            while idx < totalFrames {
                let start = idx * fftHop
                for i in 0..<nfft {
                    let j = start + i
                    if j < n {
                        let l = Double(left[j])
                        let r = Double(right[j])
                        let mono = 0.5 * (l + r)
                        frame[i] = mono * hann[i]
                        frameL[i] = l * hann[i]
                        frameR[i] = r * hann[i]
                    } else {
                        frame[i] = 0.0
                        frameL[i] = 0.0
                        frameR[i] = 0.0
                    }
                }
                let mags = Radix2FFT.magnitudes(frame)
                let magsL = Radix2FFT.magnitudes(frameL)
                let magsR = Radix2FFT.magnitudes(frameR)
                if mags.count == half && magsL.count == half && magsR.count == half {
                    for k in 1..<half {
                        binPowerSum[k] += mags[k] * mags[k]
                        stereoBinPowerSum[k] += 0.5 * (magsL[k] * magsL[k] + magsR[k] * magsR[k])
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
        var stereoBinMS = [Double](repeating: 0, count: half)
        if scale > 0 {
            for k in 1..<half {
                binMS[k] = binPowerSum[k] * scale
                stereoBinMS[k] = stereoBinPowerSum[k] * scale
            }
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
        var shareExact: [Double] = []
        var dominantId: String? = nil
        var dominantValue = 0.0
        for (i, band) in bands.enumerated() {
            let ms = bandMS[i]
            let exact = totalMS > 0 ? 100.0 * ms / totalMS : 0.0
            shareExact.append(exact)
            let share: Any = totalMS > 0 ? alRound(exact, 2) : NSNull()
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
        var dominant: String? {
            if dominantValue > 0 { return dominantId }
            return nil
        }
        // v0.12: 8-band stereo mean-square (bandMonoMS is the existing mono-mix bandMS).
        var bandStereoMS: [Double] = []
        var bandStereoTotal = 0.0
        for band in bands {
            var sum = 0.0
            let kLo = max(1, Int(ceil(band.hzLow / binHz)))
            let kHi = min(half - 1, Int(ceil(band.hzHigh / binHz)) - 1)
            if kLo <= kHi {
                for k in kLo...kHi { sum += stereoBinMS[k] }
            }
            bandStereoMS.append(sum)
            bandStereoTotal += sum
        }
        let bandStereoShare: [Double] = bandStereoMS.map { ms in bandStereoTotal > 0 ? 100.0 * ms / bandStereoTotal : 0.0 }

        // v0.12: 1/3-octave bands (30 centers from 25 Hz to 20 kHz, edges center / 2^(1/6) .. center * 2^(1/6)).
        let edgeFactor = pow(2.0, 1.0 / 6.0)
        var thirdMS: [Double] = []
        var thirdTotal = 0.0
        var thirdStereoMS: [Double] = []
        for center in thirdOctaveCenters {
            let lo = center / edgeFactor
            let hi = center * edgeFactor
            var sum = 0.0
            var stereoSum = 0.0
            let kLo = max(1, Int(ceil(lo / binHz)))
            let kHi = min(half - 1, Int(ceil(hi / binHz)) - 1)
            if kLo <= kHi {
                for k in kLo...kHi {
                    sum += binMS[k]
                    stereoSum += stereoBinMS[k]
                }
            }
            thirdMS.append(sum)
            thirdStereoMS.append(stereoSum)
            thirdTotal += sum
        }
        var thirdObjects: [[String: Any]] = []
        for (i, center) in thirdOctaveCenters.enumerated() {
            let ms = thirdMS[i]
            let share: Any = thirdTotal > 0 ? alRound(100.0 * ms / thirdTotal, 2) : NSNull()
            thirdObjects.append([
                "center_hz": center,
                "hz_low": alRound(center / edgeFactor, 1),
                "hz_high": alRound(center * edgeFactor, 1),
                "energy_dbfs": dbPowerOrNull(ms),
                "share_pct": share
            ])
        }
        return SpectrumResult(bands: bandObjects, centroidHz: centroidHz, dominantBand: dominant, framesAnalyzed: frames, bandSharePctExact: shareExact, thirdOctaveBands: thirdObjects, thirdOctaveMS: thirdMS, bandStereoMS: bandStereoMS, bandMonoMS: bandMS, bandStereoSharePctExact: bandStereoShare, thirdOctaveStereoMS: thirdStereoMS)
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
    /// v0.10: when `targetGenre` matches a genre profile, `target_convergence` is appended.
    public static func compare(a: [String: Any], b: [String: Any], targetGenre: String? = nil) -> [String: Any] {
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
        var shareA: [String: Double] = [:]
        var shareB: [String: Double] = [:]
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
                if let va = nestedNumber(ba, ["share_pct"]) { shareA[id] = va }
                if let vb = nestedNumber(bb, ["share_pct"]) { shareB[id] = vb }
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

        // --- v0.8: macro tone balance + deterministic comparison flags (delta = B − A) ---
        func shareSum(_ map: [String: Double], _ ids: [String]) -> Double? {
            var total: Double = 0
            for id in ids {
                guard let v = map[id] else { return nil }
                total += v
            }
            return total
        }
        func pairNumber(_ pair: [String: Any], _ key: String) -> Double? {
            if let n = pair[key] as? NSNumber { return n.doubleValue }
            if let d = pair[key] as? Double { return d }
            return nil
        }
        func fmtSigned(_ d: Double, _ digits: Int = 1) -> String {
            return String(format: "%+.\(digits)f", d)
        }
        let lowPair = comparisonPair(shareSum(shareA, ["sub", "bass"]), shareSum(shareB, ["sub", "bass"]))
        let lowMidPair = comparisonPair(shareSum(shareA, ["low_mid"]), shareSum(shareB, ["low_mid"]))
        let midPair = comparisonPair(shareSum(shareA, ["mid"]), shareSum(shareB, ["mid"]))
        let highPair = comparisonPair(shareSum(shareA, ["high_mid", "presence"]), shareSum(shareB, ["high_mid", "presence"]))
        let airPair = comparisonPair(shareSum(shareA, ["brilliance", "air"]), shareSum(shareB, ["brilliance", "air"]))
        let toneBalance: [String: Any] = [
            "low_share_pct": lowPair,
            "low_mid_share_pct": lowMidPair,
            "mid_share_pct": midPair,
            "high_share_pct": highPair,
            "air_share_pct": airPair
        ]

        let lufsDelta = pairNumber(lufs, "delta")
        let loudnessMismatch = lufsDelta.map { abs($0) >= loudnessMismatchThresholdLu } ?? false
        var comparisonFlags: [String] = []
        var flagNotes: [String: String] = [:]
        if loudnessMismatch, let d = lufsDelta {
            comparisonFlags.append("loudness_mismatch")
            flagNotes["loudness_mismatch"] = "B의 통합 라우드니스가 A보다 \(fmtSigned(d, 2)) LU 차이입니다(|ΔLUFS| ≥ \(loudnessMismatchThresholdLu) LU). 밴드 energy/share·tone delta에는 이 음량 차이가 포함되므로, 톤 비교는 음량을 보정(ΔLUFS \(fmtSigned(d, 2)) LU 기준)해 해석하세요."
        }
        if let d = pairNumber(lowPair, "delta") {
            if d >= bandShareShiftPp {
                comparisonFlags.append("low_end_buildup")
                flagNotes["low_end_buildup"] = "저역(sub+bass, 20–250 Hz) share가 \(fmtSigned(d)) pp 증가했습니다."
            } else if d <= -bandShareShiftPp {
                comparisonFlags.append("low_end_reduction")
                flagNotes["low_end_reduction"] = "저역(sub+bass, 20–250 Hz) share가 \(fmtSigned(d)) pp 감소했습니다."
            }
        }
        if let d = pairNumber(lowMidPair, "delta") {
            if d >= bandShareShiftPp {
                comparisonFlags.append("mud_buildup")
                flagNotes["mud_buildup"] = "중저역(low_mid, 250–500 Hz) share가 \(fmtSigned(d)) pp 증가했습니다."
            } else if d <= -bandShareShiftPp {
                comparisonFlags.append("mud_reduction")
                flagNotes["mud_reduction"] = "중저역(low_mid, 250–500 Hz) share가 \(fmtSigned(d)) pp 감소했습니다."
            }
        }
        if let d = pairNumber(highPair, "delta") {
            if d >= bandShareShiftPp {
                comparisonFlags.append("harshness_shift")
                flagNotes["harshness_shift"] = "고중역(high_mid+presence, 2–6 kHz) share가 \(fmtSigned(d)) pp 증가했습니다."
            } else if d <= -bandShareShiftPp {
                comparisonFlags.append("harshness_reduction")
                flagNotes["harshness_reduction"] = "고중역(high_mid+presence, 2–6 kHz) share가 \(fmtSigned(d)) pp 감소했습니다."
            }
        }
        if let d = pairNumber(airPair, "delta") {
            if d >= airShareShiftPp {
                comparisonFlags.append("air_gain")
                flagNotes["air_gain"] = "에어역(brilliance+air, 6–20 kHz) share가 \(fmtSigned(d)) pp 증가했습니다."
            } else if d <= -airShareShiftPp {
                comparisonFlags.append("air_loss")
                flagNotes["air_loss"] = "에어역(brilliance+air, 6–20 kHz) share가 \(fmtSigned(d)) pp 감소했습니다."
            }
        }
        if let d = pairNumber(headroom, "delta"), d <= headroomLossDb {
            comparisonFlags.append("headroom_loss")
            flagNotes["headroom_loss"] = "헤드룸이 \(fmtSigned(d)) dB 감소했습니다(임계 ≤ \(headroomLossDb) dB)."
        }
        if let d = pairNumber(clipped, "delta"), d > 0 {
            comparisonFlags.append("clipping_increase")
            flagNotes["clipping_increase"] = "클리핑 샘플 수가 \(Int(d))개 증가했습니다."
        }
        if let d = pairNumber(crest, "delta"), d <= crestReductionDb {
            comparisonFlags.append("crest_reduction")
            flagNotes["crest_reduction"] = "크레스트 팩터가 \(fmtSigned(d)) dB 감소했습니다(임계 ≤ \(crestReductionDb) dB)."
        }
        let corrDelta = pairNumber(correlation, "delta")
        let monoLossDelta = pairNumber(monoLoss, "delta")
        let monoRegressed = (corrDelta.map { $0 <= phaseCorrelationDropThreshold } ?? false) || (monoLossDelta.map { $0 <= monoLossWorsenDb } ?? false)
        if monoRegressed {
            comparisonFlags.append("mono_regression")
            var parts: [String] = []
            if let d = corrDelta { parts.append("위상 상관도 \(fmtSigned(d, 3))") }
            if let d = monoLossDelta { parts.append("모노 합 손실 \(fmtSigned(d)) dB") }
            flagNotes["mono_regression"] = "모노 호환성이 나빠졌습니다(\(parts.joined(separator: ", ")))."
        }
        if let d = pairNumber(balance, "delta"), abs(d) >= stereoBalanceShiftDb {
            comparisonFlags.append("stereo_balance_shift")
            flagNotes["stereo_balance_shift"] = "스테레오 밸런스가 \(fmtSigned(d)) dB 치우쳤습니다(임계 |Δ| ≥ \(stereoBalanceShiftDb) dB)."
        }
        let loudnessGuard: [String: Any] = [
            "delta_lufs": comparisonValue(lufsDelta, 2),
            "threshold_lu": loudnessMismatchThresholdLu,
            "mismatch": loudnessMismatch,
            "note": loudnessMismatch
                ? "|ΔLUFS| ≥ \(loudnessMismatchThresholdLu) LU — 두 구간 음량 차이가 큽니다. 대역 energy_dbfs·share_pct·tone_balance delta는 음량 차이를 포함하므로 음량 보정(±ΔLUFS) 관점에서 해석하세요."
                : "|ΔLUFS| < \(loudnessMismatchThresholdLu) LU — 두 구간 음량 차이는 비교적 작습니다(대역 delta 해석 시 참고)."
        ]

        var summary = "A→B: LUFS \(comparisonDeltaText(lufs)) LU · momentary max \(comparisonDeltaText(momentary)) LUFS · peak \(comparisonDeltaText(peak)) dBFS · RMS \(comparisonDeltaText(rms)) dBFS · crest \(comparisonDeltaText(crest)) dB · correlation \(comparisonDeltaText(correlation, digits: 3)) · centroid \(comparisonDeltaText(centroid, digits: 1)) Hz · flags +\(addedFlags.count)/−\(removedFlags.count)"
        if let lowB = pairNumber(lowPair, "b"), let lowMidB = pairNumber(lowMidPair, "b"), let midB = pairNumber(midPair, "b"), let highB = pairNumber(highPair, "b"), let airB = pairNumber(airPair, "b") {
            summary += " · tone B low/mid/high \(fmt(lowB, 1))/\(fmt(lowMidB + midB, 1))/\(fmt(highB + airB, 1)) %"
        }
        if loudnessMismatch, let d = lufsDelta {
            summary += " · ⚠ loudness_mismatch (ΔLUFS \(fmtSigned(d, 2)) LU, |Δ| ≥ \(loudnessMismatchThresholdLu) LU): 대역 비교는 음량 보정 관점으로 해석"
        }
        summary += comparisonFlags.isEmpty ? " · mix_flags: none" : " · mix_flags: " + comparisonFlags.joined(separator: ", ")

        var result: [String: Any] = [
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
            "tone_balance": toneBalance,
            "comparison_flags": comparisonFlags,
            "flag_notes": flagNotes,
            "loudness_guard": loudnessGuard,
            "flags": flags,
            "warnings": warnings,
            "method": [
                "delta": "b - a (candidate minus reference)",
                "loudness_standard": "ITU-R BS.1770-4",
                "spectrum": "8-band mono-mix energy shares and spectral centroid per range; band delta in dB / percentage points",
                "flags": "added = flags only in B, removed = flags only in A (per-range measurement flags)",
                "comparison_flags": "결정론적 임계치 기반(모두 delta = B − A): loudness_mismatch=abs(ΔLUFS)≥1.5 LU; low_end_buildup/reduction=Δlow(sub+bass share) ≥+5/≤−5 pp; mud_buildup/reduction=Δlow_mid share ≥+5/≤−5 pp; harshness_shift/reduction=Δhigh(high_mid+presence, 2–6 kHz) share ≥+5/≤−5 pp; air_gain/loss=Δair(brilliance+air, 6–20 kHz) share ≥+1/≤−1 pp; headroom_loss=Δheadroom_db≤−3 dB; clipping_increase=Δclipped_samples>0; crest_reduction=Δcrest_factor_db≤−2 dB; mono_regression=Δphase_correlation≤−0.15 또는 Δmono_sum_loss_db≤−1 dB; stereo_balance_shift=abs(Δstereo_balance_db)≥3 dB",
                "tone_balance": "macro share sums from the 8-band share_pct (low=sub+bass, low_mid=low_mid, mid=mid, high=high_mid+presence, air=brilliance+air) with {a, b, delta}",
                "loudness_guard": "|ΔLUFS| ≥ 1.5 LU이면 mismatch=true — 밴드·톤 delta는 음량 차이를 포함하므로 음량 보정 관점으로 해석",
                "target_convergence": "compare_ranges에 target_genre를 주면 장르 타깃 대비 A/B 거리(targetDistance: 목표 지표별 범위 이탈량 ÷ 목표 범위 폭의 합, 무차원·작을수록 가까움)로 target_convergence{genre, display_name, distance_a, distance_b, delta_distance, converged, improved_metrics, regressed_metrics, unchanged_metrics, metric_distances, summary, definition}를 계산"
            ] as [String: Any]
        ]
        if let raw = targetGenre, let profile = resolveTargetProfile(raw) {
            let convergence = targetConvergence(a: a, b: b, profile: profile)
            result["target_convergence"] = convergence
            if let convSummary = convergence["summary"] as? String {
                result["summary"] = summary + " · " + convSummary
            }
        }
        return result
    }
}
