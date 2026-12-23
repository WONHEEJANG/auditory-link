import Foundation

/// v0.13: a lightweight mix snapshot kept in the history timeline (`history.json`, rolling max 50).
/// Only derived analysis numbers are stored — never audio. Codable with snake_case JSON keys.
public struct MixHistorySnapshot: Codable, Equatable {
    public var id: String
    public var created_at: String
    public var label: String?
    public var project: String?
    public var section: String?
    public var section_type: String?
    public var range_id: String?
    public var duration_ms: Int?
    public var integrated_lufs: Double?
    public var momentary_max_lufs: Double?
    public var crest_factor_db: Double?
    public var headroom_db: Double?
    public var peak_dbfs: Double?
    public var mono_rating: String?
    public var fold_down_loss_db: Double?
    public var issue_count: Int
    public var issue_codes: [String]
    public var reference_distance_db: Double?
    public var reference_file_name: String?
    public var target_genre: String?
    public var target_distance: Double?

    public init(id: String, created_at: String, label: String? = nil, project: String? = nil,
                section: String? = nil, section_type: String? = nil, range_id: String? = nil,
                duration_ms: Int? = nil, integrated_lufs: Double? = nil, momentary_max_lufs: Double? = nil,
                crest_factor_db: Double? = nil, headroom_db: Double? = nil, peak_dbfs: Double? = nil,
                mono_rating: String? = nil, fold_down_loss_db: Double? = nil,
                issue_count: Int = 0, issue_codes: [String] = [],
                reference_distance_db: Double? = nil, reference_file_name: String? = nil,
                target_genre: String? = nil, target_distance: Double? = nil) {
        self.id = id
        self.created_at = created_at
        self.label = label
        self.project = project
        self.section = section
        self.section_type = section_type
        self.range_id = range_id
        self.duration_ms = duration_ms
        self.integrated_lufs = integrated_lufs
        self.momentary_max_lufs = momentary_max_lufs
        self.crest_factor_db = crest_factor_db
        self.headroom_db = headroom_db
        self.peak_dbfs = peak_dbfs
        self.mono_rating = mono_rating
        self.fold_down_loss_db = fold_down_loss_db
        self.issue_count = issue_count
        self.issue_codes = issue_codes
        self.reference_distance_db = reference_distance_db
        self.reference_file_name = reference_file_name
        self.target_genre = target_genre
        self.target_distance = target_distance
    }

    /// JSON-friendly dictionary (snake_case keys, NSNull for missing values).
    public var jsonObject: [String: Any] {
        var obj: [String: Any] = [
            "id": id,
            "created_at": created_at,
            "issue_count": issue_count,
            "issue_codes": issue_codes
        ]
        obj["label"] = label ?? NSNull()
        obj["project"] = project ?? NSNull()
        obj["section"] = section ?? NSNull()
        obj["section_type"] = section_type ?? NSNull()
        obj["range_id"] = range_id ?? NSNull()
        obj["duration_ms"] = duration_ms ?? NSNull()
        obj["integrated_lufs"] = integrated_lufs ?? NSNull()
        obj["momentary_max_lufs"] = momentary_max_lufs ?? NSNull()
        obj["crest_factor_db"] = crest_factor_db ?? NSNull()
        obj["headroom_db"] = headroom_db ?? NSNull()
        obj["peak_dbfs"] = peak_dbfs ?? NSNull()
        obj["mono_rating"] = mono_rating ?? NSNull()
        obj["fold_down_loss_db"] = fold_down_loss_db ?? NSNull()
        obj["reference_distance_db"] = reference_distance_db ?? NSNull()
        obj["reference_file_name"] = reference_file_name ?? NSNull()
        obj["target_genre"] = target_genre ?? NSNull()
        obj["target_distance"] = target_distance ?? NSNull()
        return obj
    }
}

/// v0.13: rolling on-disk mix snapshot history (`history.json`, 0600, max 50 snapshots).
public final class MixHistoryStore {
    public static let fileName = "history.json"
    public static let maxSnapshots = 50

    public let homeDirectory: URL
    private var snapshots: [MixHistorySnapshot] = []
    private let lock = NSLock()

    public var fileURL: URL { return homeDirectory.appendingPathComponent(MixHistoryStore.fileName) }

    /// Loads an existing history.json (best-effort: a missing or corrupt file starts empty).
    public init(home: URL) {
        self.homeDirectory = home
        try? EndpointStore.ensureDirectory(home)
        if let data = try? Data(contentsOf: home.appendingPathComponent(MixHistoryStore.fileName)),
           let decoded = try? JSONDecoder().decode([MixHistorySnapshot].self, from: data) {
            self.snapshots = Array(decoded.suffix(MixHistoryStore.maxSnapshots))
        }
    }

    public func all() -> [MixHistorySnapshot] {
        lock.lock()
        defer { lock.unlock() }
        return snapshots
    }

    public func latest() -> MixHistorySnapshot? {
        lock.lock()
        defer { lock.unlock() }
        return snapshots.last
    }

    public func count() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return snapshots.count
    }

    /// Appends a snapshot, rolling off the oldest beyond 50, and persists atomically (0600).
    @discardableResult
    public func append(_ snapshot: MixHistorySnapshot) -> MixHistorySnapshot {
        _ = appendWithPrevious(snapshot)
        return snapshot
    }

    /// Returns the immediately preceding snapshot and resulting count in the same
    /// transaction as the append. Hold the lock through persistence: a delayed
    /// writer must never replace a newer append or restore a cleared history.
    @discardableResult
    public func appendWithPrevious(_ snapshot: MixHistorySnapshot) -> (previous: MixHistorySnapshot?, count: Int) {
        lock.lock()
        defer { lock.unlock() }
        let previous = snapshots.last
        snapshots.append(snapshot)
        if snapshots.count > MixHistoryStore.maxSnapshots {
            snapshots = Array(snapshots.suffix(MixHistoryStore.maxSnapshots))
        }
        persist(snapshots)
        return (previous, snapshots.count)
    }

    /// Clears all snapshots; returns the number removed.
    @discardableResult
    public func clear() -> Int {
        lock.lock()
        defer { lock.unlock() }
        let removed = snapshots.count
        snapshots = []
        persist([])
        return removed
    }

    private func persist(_ list: [MixHistorySnapshot]) {
        do {
            try EndpointStore.ensureDirectory(homeDirectory)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(list)
            let url = fileURL
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            // best-effort persistence; the in-memory timeline still applies
        }
    }
}

/// v0.13: builds snapshots from analysis results and computes `vs_previous_snapshot` deltas.
public enum MixHistory {

    private static func nestedNumber(_ obj: [String: Any], _ path: [String]) -> Double? {
        var cur: Any? = obj
        for key in path {
            guard let dict = cur as? [String: Any] else { return nil }
            cur = dict[key]
        }
        if let n = cur as? NSNumber { return n.doubleValue }
        if let d = cur as? Double { return d }
        return nil
    }

    /// Extracts a lightweight snapshot from a MixAnalyzer.analyze() result.
    public static func snapshot(from analysis: [String: Any],
                                id: String? = nil,
                                createdAt: Date = Date(),
                                label: String? = nil,
                                project: String? = nil,
                                section: String? = nil,
                                sectionType: String? = nil,
                                rangeId: String? = nil,
                                durationMs: Int? = nil,
                                referenceDistanceDb: Double? = nil,
                                referenceFileName: String? = nil,
                                targetGenre: String? = nil,
                                targetDistance: Double? = nil) -> MixHistorySnapshot {
        let issues = analysis["spectral_issues"] as? [String: Any] ?? [:]
        let codes = issues["codes"] as? [String] ?? []
        let issueCount = (issues["count"] as? Int) ?? (issues["count"] as? NSNumber)?.intValue ?? codes.count
        let mono = analysis["mono_compatibility"] as? [String: Any] ?? [:]
        let peak = nestedNumber(analysis, ["levels", "peak_dbfs", "max"])
        let lufs = nestedNumber(analysis, ["loudness", "integrated_lufs"])
        let refComp = analysis["reference_comparison"] as? [String: Any]
        let refDist = referenceDistanceDb ?? (refComp?["bands_8_distance_rms_db"] as? NSNumber)?.doubleValue
        let refName = referenceFileName ?? ((refComp?["reference"] as? [String: Any])?["file_name"] as? String)
        let targetComp = analysis["target_comparison"] as? [String: Any]
        let genre = targetGenre ?? (targetComp?["genre"] as? String)
        return MixHistorySnapshot(
            id: id ?? ("snap-" + alRandomHex(4)),
            created_at: alISO8601(createdAt),
            label: label,
            project: project,
            section: section,
            section_type: sectionType,
            range_id: rangeId,
            duration_ms: durationMs ?? (analysis["duration_ms"] as? Int),
            integrated_lufs: lufs,
            momentary_max_lufs: nestedNumber(analysis, ["loudness", "momentary_max_lufs"]),
            crest_factor_db: nestedNumber(analysis, ["levels", "crest_factor_db"]),
            headroom_db: nestedNumber(analysis, ["levels", "headroom_db"]),
            peak_dbfs: peak,
            mono_rating: mono["rating"] as? String,
            fold_down_loss_db: (mono["fold_down_loss_db"] as? NSNumber)?.doubleValue,
            issue_count: issueCount,
            issue_codes: codes,
            reference_distance_db: refDist,
            reference_file_name: refName,
            target_genre: genre,
            target_distance: targetDistance
        )
    }

    /// Human-readable Korean labels for spectral issue codes (summary strings only).
    public static func issueLabel(_ code: String) -> String {
        switch code {
        case "boxiness": return "박스감(boxiness)"
        case "harshness": return "쏘는 고역(harshness)"
        case "sibilance": return "치찰음(sibilance)"
        case "resonance": return "공진(resonance)"
        case "sub_bass_phase_cancellation": return "서브베이스 위상 상쇄"
        default: return code
        }
    }

    private static func round2(_ v: Double) -> Double { return (v * 100.0).rounded() / 100.0 }

    private static func roundSigned(_ v: Double, _ digits: Int = 2) -> String {
        return String(format: "%+.\(digits)f", v)
    }

    private static func monoRank(_ rating: String?) -> Int {
        switch rating ?? "" {
        case "good": return 3
        case "caution": return 2
        case "poor": return 1
        default: return 0
        }
    }

    /// Compares the current snapshot to the previous one. `delta = current − previous`.
    /// Returns NSNull-friendly [String: Any] with lufs / crest / mono / reference distance /
    /// target distance deltas, resolved & new issue codes and a Korean one-line summary.
    public static func delta(previous: MixHistorySnapshot?, current: MixHistorySnapshot) -> [String: Any] {
        var obj: [String: Any] = [
            "has_previous": previous != nil,
            "to_snapshot_id": current.id,
            "to_created_at": current.created_at,
            "to_label": current.label ?? NSNull(),
            "current": current.jsonObject
        ]
        guard let prev = previous else {
            obj["previous"] = NSNull()
            obj["from_snapshot_id"] = NSNull()
            obj["from_created_at"] = NSNull()
            obj["lufs"] = NSNull()
            obj["crest_factor_db"] = NSNull()
            obj["mono"] = NSNull()
            obj["reference_distance_db"] = NSNull()
            obj["target_distance"] = NSNull()
            obj["resolved_issues"] = [String]()
            obj["new_issues"] = [String]()
            obj["persisting_issues"] = current.issue_codes
            obj["summary"] = "첫 스냅샷입니다. 다음 스냅샷부터 직전 대비 변화(vs_previous_snapshot)가 계산됩니다."
            return obj
        }
        obj["previous"] = prev.jsonObject
        obj["from_snapshot_id"] = prev.id
        obj["from_created_at"] = prev.created_at
        obj["from_label"] = prev.label ?? NSNull()

        var parts: [String] = []

        if let p = prev.integrated_lufs, let c = current.integrated_lufs {
            let d = c - p
            obj["lufs"] = [
                "previous": alRound(p, 2),
                "current": alRound(c, 2),
                "delta": alRound(d, 2),
                "formatted": "LUFS \(roundSigned(d, 1))"
            ] as [String: Any]
            parts.append("LUFS \(roundSigned(d, 1))")
        } else {
            obj["lufs"] = NSNull()
        }

        if let p = prev.crest_factor_db, let c = current.crest_factor_db {
            let d = c - p
            obj["crest_factor_db"] = [
                "previous": alRound(p, 2),
                "current": alRound(c, 2),
                "delta": alRound(d, 2),
                "formatted": "crest \(roundSigned(d, 1)) dB"
            ] as [String: Any]
        } else {
            obj["crest_factor_db"] = NSNull()
        }

        if let p = prev.mono_rating, let c = current.mono_rating {
            let improved = monoRank(c) > monoRank(p)
            let regressed = monoRank(c) < monoRank(p)
            obj["mono"] = [
                "previous": p,
                "current": c,
                "changed": p != c,
                "improved": improved,
                "regressed": regressed
            ] as [String: Any]
            if improved { parts.append("모노 \(p)→\(c) 개선") }
            else if regressed { parts.append("모노 \(p)→\(c) 악화") }
        } else {
            obj["mono"] = NSNull()
        }

        if let p = prev.reference_distance_db, let c = current.reference_distance_db {
            let d = c - p
            let improved = d < -0.05
            obj["reference_distance_db"] = [
                "previous": alRound(p, 2),
                "current": alRound(c, 2),
                "delta": alRound(d, 2),
                "improved": improved,
                "formatted": "Ref 거리 \(String(format: "%.1f→%.1f dB", p, c))"
            ] as [String: Any]
            parts.append("Ref 거리 \(String(format: "%.1f→%.1f dB", p, c))" + (improved ? " (개선)" : (d > 0.05 ? " (악화)" : "")))
        } else {
            obj["reference_distance_db"] = NSNull()
        }

        if let p = prev.target_distance, let c = current.target_distance {
            let d = c - p
            let improved = d < -0.001
            obj["target_distance"] = [
                "previous": alRound(p, 3),
                "current": alRound(c, 3),
                "delta": alRound(d, 3),
                "improved": improved
            ] as [String: Any]
            if improved { parts.append("타깃 거리 \(String(format: "%.2f→%.2f", p, c)) 개선") }
        } else {
            obj["target_distance"] = NSNull()
        }

        let prevSet = Set(prev.issue_codes)
        let curSet = Set(current.issue_codes)
        let resolved = prev.issue_codes.filter { !curSet.contains($0) }
        let added = current.issue_codes.filter { !prevSet.contains($0) }
        let persisting = current.issue_codes.filter { prevSet.contains($0) }
        obj["resolved_issues"] = resolved
        obj["new_issues"] = added
        obj["persisting_issues"] = persisting
        if !resolved.isEmpty {
            parts.append("해소 " + resolved.map(issueLabel).joined(separator: ", "))
        }
        if !added.isEmpty {
            parts.append("신규 " + added.map(issueLabel).joined(separator: ", "))
        }
        if parts.isEmpty {
            parts.append("유의미한 변화 없음")
        }
        obj["summary"] = parts.joined(separator: " · ")
        return obj
    }
}

/// v0.13: Markdown mix diagnosis report generator (current state, spectral issues, mono,
/// reference/target comparison, history trend) and the 1-click AI comparison prompt.
public enum MixReportExporter {

    private static func num(_ obj: [String: Any]?, _ path: [String]) -> Double? {
        var cur: Any? = obj
        for key in path {
            guard let dict = cur as? [String: Any] else { return nil }
            cur = dict[key]
        }
        if let n = cur as? NSNumber { return n.doubleValue }
        if let d = cur as? Double { return d }
        return nil
    }

    private static func fmt(_ v: Double?, _ digits: Int = 2, suffix: String = "") -> String {
        guard let v = v, v.isFinite else { return "n/a" }
        return String(format: "%.\(digits)f%@", v, suffix)
    }

    private static func snapLine(_ index: Int, _ s: MixHistorySnapshot) -> String {
        let take = "Take \(index + 1)"
        let label = (s.label?.isEmpty == false) ? " — \(s.label!)" : ""
        let time = s.created_at
        let lufs = fmt(s.integrated_lufs, 1, suffix: " LUFS")
        let crest = fmt(s.crest_factor_db, 1, suffix: " dB")
        let mono = s.mono_rating ?? "n/a"
        let issues = s.issue_codes.isEmpty ? "없음" : s.issue_codes.joined(separator: ", ")
        let ref = s.reference_distance_db.map { String(format: "%.2f dB", $0) } ?? "n/a"
        var section = ""
        if let st = s.section_type { section += " · 섹션 \(st)" }
        if let sec = s.section { section += " (\(sec))" }
        return "- **\(take)**\(label) · \(time) · LUFS \(lufs) · crest \(crest) · 모노 \(mono) · 문제 \(s.issue_count)[\(issues)] · Ref 거리 \(ref)\(section)"
    }

    /// Markdown report. `analysis` (the latest analyze result) is optional; history may be empty.
    public static func markdown(analysis: [String: Any]?,
                                history: [MixHistorySnapshot],
                                reference: ReferenceSelection? = nil,
                                project: String? = nil,
                                generatedAt: Date = Date(),
                                title: String = "Auditory Link 믹스 진단 리포트") -> String {
        var lines: [String] = []
        lines.append("# \(title)")
        lines.append("")
        lines.append("- 생성 시각: \(alISO8601(generatedAt))")
        if let project = project, !project.isEmpty { lines.append("- DAW 프로젝트: \(project)") }
        if let ref = reference {
            let name = URL(fileURLWithPath: ref.path).lastPathComponent
            lines.append("- 기본 레퍼런스: \(name)\(ref.startSec != nil ? " (구간 지정)" : "")")
        } else {
            lines.append("- 기본 레퍼런스: 없음")
        }
        lines.append("")

        // 1. Current mix state
        lines.append("## 1. 현재 믹스 상태")
        if let a = analysis {
            let lufs = num(a, ["loudness", "integrated_lufs"])
            let mom = num(a, ["loudness", "momentary_max_lufs"])
            let crest = num(a, ["levels", "crest_factor_db"])
            let headroom = num(a, ["levels", "headroom_db"])
            let peak = num(a, ["levels", "peak_dbfs", "max"])
            let clipped = (a["levels"] as? [String: Any])?["clipped_samples"] as? Int ?? 0
            let corr = num(a, ["stereo", "phase_correlation"])
            let balance = num(a, ["stereo", "stereo_balance_db"])
            lines.append("- Integrated LUFS: \(fmt(lufs, 2)) (momentary max \(fmt(mom, 2)))")
            lines.append("- Peak: \(fmt(peak, 2, suffix: " dBFS")) · Headroom: \(fmt(headroom, 2, suffix: " dB")) · Crest: \(fmt(crest, 2, suffix: " dB")) · 클리핑 샘플: \(clipped)")
            lines.append("- 스테레오 상관도: \(fmt(corr, 3)) · L/R 밸런스: \(fmt(balance, 2, suffix: " dB"))")
            let flags = a["flags"] as? [String] ?? []
            lines.append("- 플래그: \(flags.isEmpty ? "없음" : flags.joined(separator: ", "))")
            if let tb = a["tone_balance"] as? [String: Any] {
                let low = num(tb, ["low_share_pct"])
                let lm = num(tb, ["low_mid_share_pct"])
                let mid = num(tb, ["mid_share_pct"])
                let high = num(tb, ["high_share_pct"])
                let air = num(tb, ["air_share_pct"])
                let tilt = num(tb, ["tilt_db"])
                lines.append("- 톤 밸런스: low \(fmt(low, 1))% / low_mid \(fmt(lm, 1))% / mid \(fmt(mid, 1))% / high \(fmt(high, 1))% / air \(fmt(air, 1))% · tilt \(fmt(tilt, 1, suffix: " dB"))")
            }
            if let summary = a["summary"] as? String {
                lines.append("- 요약: \(summary)")
            }
        } else {
            lines.append("- 아직 분석된 구간이 없습니다. `analyze_range` 또는 스냅샷 저장 후 다시 생성하세요.")
        }
        lines.append("")

        // 2. Spectral issues
        lines.append("## 2. 스펙트럴 문제 대역")
        if let si = analysis?["spectral_issues"] as? [String: Any] {
            let issues = si["issues"] as? [[String: Any]] ?? []
            if issues.isEmpty {
                lines.append("- 검출된 돌출 공진·서브베이스 위상 상쇄 없음 (count 0)")
            } else {
                for issue in issues {
                    let code = issue["code"] as? String ?? "issue"
                    let label = issue["label"] as? String ?? MixHistory.issueLabel(code)
                    let severity = issue["severity"] as? String ?? "n/a"
                    let msg = issue["message"] as? String ?? ""
                    lines.append("- **\(label)** (`\(code)`, \(severity)): \(msg)")
                }
            }
            if let sub = si["sub_bass"] as? [String: Any] {
                lines.append("- 서브베이스(<\(fmt(num(sub, ["low_pass_hz"]), 0)) Hz): share \(fmt(num(sub, ["share_pct"]), 1))% · 상관도 \(fmt(num(sub, ["correlation"]), 3))")
            }
        } else {
            lines.append("- 분석 데이터 없음")
        }
        lines.append("")

        // 3. Mono compatibility
        lines.append("## 3. 모노 호환성")
        if let mc = analysis?["mono_compatibility"] as? [String: Any] {
            lines.append("- 등급: **\(mc["rating"] as? String ?? "unknown")** · 모노 합산 손실 \(fmt(num(mc, ["fold_down_loss_db"]), 2, suffix: " dB")) · 상관도 \(fmt(num(mc, ["phase_correlation"]), 3))")
            let problem = mc["problem_bands"] as? [String] ?? []
            lines.append("- 문제 대역: \(problem.isEmpty ? "없음" : problem.joined(separator: ", "))")
            if let msg = mc["message"] as? String { lines.append("- \(msg)") }
        } else {
            lines.append("- 분석 데이터 없음")
        }
        lines.append("")

        // 4. Reference / target comparison
        lines.append("## 4. 레퍼런스 · 타깃 비교")
        if let rc = analysis?["reference_comparison"] as? [String: Any] {
            let ref = rc["reference"] as? [String: Any] ?? [:]
            lines.append("- 레퍼런스: \(ref["file_name"] as? String ?? "n/a") (source: \(ref["source"] as? String ?? "n/a")) · 8밴드 거리 \(fmt(num(rc, ["bands_8_distance_rms_db"]), 2, suffix: " dB"))")
            let rows = rc["bands_8"] as? [[String: Any]] ?? []
            for row in rows {
                let id = row["id"] as? String ?? ""
                let d = num(row, ["delta_db"])
                if let d = d, abs(d) >= 1.0 {
                    lines.append("  - \(id): \(String(format: "%+.1f", d)) dB vs reference")
                }
            }
            if let s = rc["summary"] as? String { lines.append("- \(s)") }
        } else {
            lines.append("- 레퍼런스 비교 없음")
        }
        if let tc = analysis?["target_comparison"] as? [String: Any] {
            lines.append("- 장르 타깃: \(tc["display_name"] as? String ?? tc["genre"] as? String ?? "n/a") — \(tc["summary"] as? String ?? "")")
            if let sat = tc["section_adjusted_target"] as? [String: Any], let note = sat["note"] as? String {
                lines.append("- 섹션 보정: \(note)")
            }
            let hints = tc["actionable_hints"] as? [String] ?? []
            for h in hints.prefix(5) { lines.append("  - 힌트: \(h)") }
        } else {
            lines.append("- 장르 타깃 비교 없음 (analyze_range에 target_genre를 주세요)")
        }
        lines.append("")

        // 5. History trend
        lines.append("## 5. 믹스 히스토리 추이 (스냅샷 \(history.count)개)")
        if history.isEmpty {
            lines.append("- 저장된 스냅샷이 없습니다. `POST /v1/history/snapshot` 또는 메인 창의 [스냅샷 저장]으로 기록하세요.")
        } else {
            for (i, s) in history.enumerated() {
                lines.append(snapLine(i, s))
            }
            if history.count >= 2 {
                let d = MixHistory.delta(previous: history[history.count - 2], current: history[history.count - 1])
                lines.append("")
                lines.append("- 직전 대비: \(d["summary"] as? String ?? "")")
            }
        }
        lines.append("")
        lines.append("---")
        lines.append("수치는 관측값이며 원인 추정은 포함하지 않습니다. Auditory Link v\(ALVersion)")
        return lines.joined(separator: "\n") + "\n"
    }

    /// 1-click AI comparison prompt for the last two snapshots (falls back to the single latest snapshot).
    public static func comparisonPrompt(history: [MixHistorySnapshot], project: String? = nil) -> String {
        guard let latest = history.last else {
            return "Auditory Link 믹스 히스토리가 비어 있습니다. 먼저 [스냅샷 저장]을 눌러 주세요."
        }
        var lines: [String] = []
        lines.append("Auditory Link 믹스 비교 프롬프트")
        if let project = project, !project.isEmpty { lines.append("프로젝트: \(project)") }
        lines.append("")
        if history.count >= 2 {
            let prev = history[history.count - 2]
            let d = MixHistory.delta(previous: prev, current: latest)
            let prevTake = "Take \(history.count - 1)"
            let curTake = "Take \(history.count)"
            lines.append("아래 두 믹스 스냅샷의 변화를 비교해, 어떤 조치가 효과가 있었고 다음에 무엇을 점검할지 알려줘.")
            lines.append("")
            lines.append("[\(prevTake)] \(prev.created_at) — LUFS \(fmt(prev.integrated_lufs, 1)) · crest \(fmt(prev.crest_factor_db, 1)) dB · 모노 \(prev.mono_rating ?? "n/a") · 문제 \(prev.issue_count) [\(prev.issue_codes.joined(separator: ", "))] · Ref 거리 \(fmt(prev.reference_distance_db, 2, suffix: " dB"))")
            lines.append("[\(curTake)] \(latest.created_at) — LUFS \(fmt(latest.integrated_lufs, 1)) · crest \(fmt(latest.crest_factor_db, 1)) dB · 모노 \(latest.mono_rating ?? "n/a") · 문제 \(latest.issue_count) [\(latest.issue_codes.joined(separator: ", "))] · Ref 거리 \(fmt(latest.reference_distance_db, 2, suffix: " dB"))")
            lines.append("")
            lines.append("변화 요약: \(d["summary"] as? String ?? "")")
            lines.append("해소된 문제: \(((d["resolved_issues"] as? [String]) ?? []).isEmpty ? "없음" : ((d["resolved_issues"] as? [String]) ?? []).joined(separator: ", "))")
            lines.append("신규 문제: \(((d["new_issues"] as? [String]) ?? []).isEmpty ? "없음" : ((d["new_issues"] as? [String]) ?? []).joined(separator: ", "))")
        } else {
            lines.append("아래 최신 믹스 스냅샷을 진단해, 다음에 점검할 대역·파라미터와 재측정 방법을 알려줘.")
            lines.append("")
            lines.append("[Take 1] \(latest.created_at) — LUFS \(fmt(latest.integrated_lufs, 1)) · crest \(fmt(latest.crest_factor_db, 1)) dB · 모노 \(latest.mono_rating ?? "n/a") · 문제 \(latest.issue_count) [\(latest.issue_codes.joined(separator: ", "))] · Ref 거리 \(fmt(latest.reference_distance_db, 2, suffix: " dB"))")
        }
        lines.append("")
        lines.append("(출처: Auditory Link v\(ALVersion) 믹스 히스토리 스냅샷 — 관측 수치만 포함)")
        return lines.joined(separator: "\n")
    }
}
