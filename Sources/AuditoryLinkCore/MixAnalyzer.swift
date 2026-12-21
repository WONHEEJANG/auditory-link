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
        if hints.isEmpty {
            hints.append("측정된 모든 지표가 \(profile.id) 목표 범위 안이고 경고 플래그도 없습니다 — 현재 설정을 유지하세요. 변경 후에는 compare_ranges(target_genre: \"\(profile.displayName)\")로 A→B 수렴(target_convergence)을 확인할 수 있습니다.")
        } else {
            hints.append("변경 후에는 analyze_range(target_genre: \"\(profile.displayName)\")로 재측정하거나, 수정 전 range를 A로 두고 compare_ranges(target_genre: \"\(profile.displayName)\")로 target_convergence(거리 감소·개선/악화 지표)를 확인하세요.")
        }
        return hints
    }

    // MARK: - Entry point

    /// Analyzes the whole range audio. `left` and `right` are 48 kHz float samples.
    /// v0.9: when `targetGenre` matches a genre profile, `target_comparison` is appended.
    public static func analyze(left: [Float], right: [Float], sampleRate: Int = ALSampleRate, durationMs: Int, targetGenre: String? = nil) -> [String: Any] {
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
                "spectrum": "Hann-windowed 2048-point FFT (hop 1024), mono mix 0.5L+0.5R, per-band mean-square integrated over analyzed frames",
                "tone_balance": "macro-band share sums of the 8-band share_pct (low=sub+bass, low_mid=low_mid, mid=mid, high=high_mid+presence, air=brilliance+air); tilt_db = 10*log10((high+air share)/(low share))",
                "loudness_range_hint_lu": "momentary_max_lufs - integrated_lufs (짧은 구간 다이나믹 힌트; EBU LRA 대체가 아님)",
                "target_comparison": "analyze_range의 선택 인자 target_genre(\(targetProfileIds.joined(separator: ", ")))로 장르 목표 프로파일과 비교한 편차(관측값 − 목표 중앙값)를 target_comparison에 반환"
            ] as [String: Any]
        ]
        if let raw = targetGenre, let profile = resolveTargetProfile(raw) {
            let target = compareToTarget(analysis: obj, profile: profile)
            obj["target_comparison"] = target
            if let targetSummary = target["summary"] as? String {
                obj["summary"] = summary + " · " + targetSummary
            }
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
        let dominant: String? = dominantValue > 0 ? dominantId : nil
        return SpectrumResult(bands: bandObjects, centroidHz: centroidHz, dominantBand: dominant, framesAnalyzed: frames, bandSharePctExact: shareExact)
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
