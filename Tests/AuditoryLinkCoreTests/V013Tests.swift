import XCTest
@testable import AuditoryLinkCore

// MARK: - v0.13 helpers

private func v013Double(_ any: Any?) -> Double? {
    if let n = any as? NSNumber { return n.doubleValue }
    if let d = any as? Double { return d }
    return nil
}

private func v013Sine(frames: Int, frequency: Double, amp: Float, sampleRate: Int = 48000) -> ([Float], [Float]) {
    var l = [Float](repeating: 0, count: frames)
    var r = [Float](repeating: 0, count: frames)
    for i in 0..<frames {
        let t = Double(i) / Double(sampleRate)
        let v = Float(sin(2.0 * Double.pi * frequency * t)) * amp
        l[i] = v
        r[i] = v
    }
    return (l, r)
}

private func v013Analysis(amp: Float, seconds: Double = 1.0, frequency: Double = 1000, targetGenre: String? = nil, sectionType: String? = nil) -> [String: Any] {
    let frames = Int(seconds * 48000)
    let (l, r) = v013Sine(frames: frames, frequency: frequency, amp: amp)
    return MixAnalyzer.analyze(left: l, right: r, sampleRate: 48000, durationMs: Int(seconds * 1000), targetGenre: targetGenre, sectionType: sectionType)
}

// MARK: - MixHistoryStore

final class MixHistoryStoreV013Tests: XCTestCase {

    private func snap(_ i: Int, lufs: Double? = nil, ref: Double? = nil, issues: [String] = [], mono: String? = "good") -> MixHistorySnapshot {
        return MixHistorySnapshot(
            id: "snap-\(i)",
            created_at: alISO8601(Date(timeIntervalSince1970: 1_800_000_000 + Double(i))),
            label: "Take \(i)",
            integrated_lufs: lufs ?? (-14.0 + Double(i) * 0.5),
            crest_factor_db: 10.0,
            mono_rating: mono,
            issue_count: issues.count,
            issue_codes: issues,
            reference_distance_db: ref
        )
    }

    func testRollingLimitPersistenceAndPermissions() throws {
        let home = makeTempDirectory()
        let store = MixHistoryStore(home: home)
        XCTAssertEqual(store.count(), 0)
        for i in 1...55 { store.append(snap(i)) }
        XCTAssertEqual(store.count(), 50, "rolling max 50")
        let all = store.all()
        XCTAssertEqual(all.first?.id, "snap-6")
        XCTAssertEqual(all.last?.id, "snap-55")
        let file = home.appendingPathComponent(MixHistoryStore.fileName)
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual(((attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o777, 0o600)
        // Reloads from disk in a fresh store.
        let reloaded = MixHistoryStore(home: home)
        XCTAssertEqual(reloaded.count(), 50)
        XCTAssertEqual(reloaded.latest()?.id, "snap-55")
        // clear() removes everything.
        XCTAssertEqual(reloaded.clear(), 50)
        XCTAssertEqual(MixHistoryStore(home: home).count(), 0)
    }

    func testConcurrentAppendAndClearPersistSameStateAsMemory() {
        let home = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: home) }
        let store = MixHistoryStore(home: home)
        let inputs = (1...40).map { snap($0) }
        DispatchQueue.concurrentPerform(iterations: inputs.count) { i in
            if i % 7 == 0 { _ = store.clear() }
            store.append(inputs[i])
        }
        XCTAssertEqual(MixHistoryStore(home: home).all(), store.all())
        _ = store.clear()
        XCTAssertEqual(MixHistoryStore(home: home).all(), [])
    }

    func testAppendReturnsPredecessorAndCount() {
        let home = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: home) }
        let store = MixHistoryStore(home: home)
        let a = snap(1)
        let b = snap(2)
        let first = store.appendWithPrevious(a)
        XCTAssertNil(first.previous)
        XCTAssertEqual(first.count, 1)
        let second = store.appendWithPrevious(b)
        XCTAssertEqual(second.previous, a)
        XCTAssertEqual(second.count, 2)
        XCTAssertEqual(MixHistoryStore(home: home).all(), [a, b])
    }

    func testDeltaComputesLufsReferenceImprovementAndResolvedIssues() throws {
        let prev = snap(1, lufs: -14.0, ref: 3.4, issues: ["boxiness", "harshness"], mono: "caution")
        let cur = snap(2, lufs: -12.8, ref: 1.8, issues: ["harshness"], mono: "good")
        let d = MixHistory.delta(previous: prev, current: cur)
        XCTAssertEqual(d["has_previous"] as? Bool, true)
        let lufs = d["lufs"] as? [String: Any] ?? [:]
        XCTAssertEqual(v013Double(lufs["delta"]) ?? 0, 1.2, accuracy: 0.001)
        let ref = d["reference_distance_db"] as? [String: Any] ?? [:]
        XCTAssertEqual(ref["improved"] as? Bool, true)
        XCTAssertEqual(v013Double(ref["delta"]) ?? 0, -1.6, accuracy: 0.001)
        XCTAssertEqual(d["resolved_issues"] as? [String], ["boxiness"])
        XCTAssertEqual(d["new_issues"] as? [String], [])
        let mono = d["mono"] as? [String: Any] ?? [:]
        XCTAssertEqual(mono["improved"] as? Bool, true)
        let summary = d["summary"] as? String ?? ""
        XCTAssertTrue(summary.contains("LUFS +1.2"), summary)
        XCTAssertTrue(summary.contains("Ref 거리 3.4→1.8 dB"), summary)
        XCTAssertTrue(summary.contains("해소"), summary)
    }

    func testDeltaWithoutPreviousReportsFirstSnapshot() {
        let d = MixHistory.delta(previous: nil, current: snap(1))
        XCTAssertEqual(d["has_previous"] as? Bool, false)
        XCTAssertTrue((d["summary"] as? String ?? "").contains("첫 스냅샷"))
    }

    func testSnapshotExtractsAnalysisMetrics() {
        let analysis = v013Analysis(amp: 0.12, targetGenre: "pop", sectionType: "intro")
        let s = MixHistory.snapshot(from: analysis, label: "Take A", project: "Song", section: "Intro", sectionType: "intro", rangeId: "r1", durationMs: 1000, targetGenre: "pop", targetDistance: 0.42)
        XCTAssertNotNil(s.integrated_lufs)
        XCTAssertEqual(s.integrated_lufs ?? 0, -19.1, accuracy: 1.2)
        XCTAssertNotNil(s.crest_factor_db)
        XCTAssertEqual(s.mono_rating, "good")
        XCTAssertEqual(s.section_type, "intro")
        XCTAssertEqual(s.target_genre, "pop")
        XCTAssertEqual(s.target_distance ?? 0, 0.42, accuracy: 0.0001)
        XCTAssertEqual(s.issue_count, s.issue_codes.count)
        let json = s.jsonObject
        XCTAssertEqual(json["label"] as? String, "Take A")
        XCTAssertNotNil(json["integrated_lufs"] as? NSNumber)
    }
}

// MARK: - Section-aware targets

final class SectionTargetV013Tests: XCTestCase {

    func testResolveSectionTypeFromNames() {
        XCTAssertEqual(MixAnalyzer.resolveSectionType("Intro"), "intro")
        XCTAssertEqual(MixAnalyzer.resolveSectionType("Verse 1"), "verse")
        XCTAssertEqual(MixAnalyzer.resolveSectionType("V2"), "verse")
        XCTAssertEqual(MixAnalyzer.resolveSectionType("Pre-Chorus"), "pre_chorus")
        XCTAssertEqual(MixAnalyzer.resolveSectionType("Chorus 2"), "chorus")
        XCTAssertEqual(MixAnalyzer.resolveSectionType("Hook"), "hook")
        XCTAssertEqual(MixAnalyzer.resolveSectionType("Drop"), "drop")
        XCTAssertEqual(MixAnalyzer.resolveSectionType("Bridge"), "bridge")
        XCTAssertEqual(MixAnalyzer.resolveSectionType("Breakdown"), "breakdown")
        XCTAssertEqual(MixAnalyzer.resolveSectionType("Outro"), "outro")
        XCTAssertNil(MixAnalyzer.resolveSectionType("Random Marker"))
        XCTAssertNil(MixAnalyzer.resolveSectionType(nil))
    }

    func testIntroWidensLufsLowerBoundSoQuietIntroIsNotFlagged() {
        // ~-19 LUFS: below the pop target (-14..-10) but inside the intro-adjusted range (-22..-10).
        let base = v013Analysis(amp: 0.12, targetGenre: "pop")
        let baseMetrics = (base["target_comparison"] as? [String: Any] ?? [:])["metrics"] as? [String: Any] ?? [:]
        let baseLufs = baseMetrics["integrated_lufs"] as? [String: Any] ?? [:]
        XCTAssertEqual(baseLufs["status"] as? String, "below")
        XCTAssertEqual(v013Double(baseLufs["target_min"]) ?? 0, -14.0, accuracy: 0.001)

        let intro = v013Analysis(amp: 0.12, targetGenre: "pop", sectionType: "intro")
        XCTAssertEqual(intro["section_type"] as? String, "intro")
        let target = intro["target_comparison"] as? [String: Any] ?? [:]
        let metrics = target["metrics"] as? [String: Any] ?? [:]
        let lufs = metrics["integrated_lufs"] as? [String: Any] ?? [:]
        XCTAssertEqual(lufs["status"] as? String, "within")
        XCTAssertEqual(v013Double(lufs["target_min"]) ?? 0, -22.0, accuracy: 0.001)
        let sat = target["section_adjusted_target"] as? [String: Any] ?? [:]
        XCTAssertEqual(sat["applied"] as? Bool, true)
        XCTAssertEqual(sat["energy_profile"] as? String, "low")
        XCTAssertNotNil(intro["section_adjusted_target"] as? [String: Any])
        XCTAssertFalse((target["flags"] as? [String] ?? []).contains("integrated_lufs_below_target"))
    }

    func testChorusEvaluatesAgainstFullEnergyBounds() {
        // ~-13.8 LUFS: inside pop base (-14..-10) but below the chorus-adjusted lower bound (-13).
        let base = v013Analysis(amp: 0.22, targetGenre: "pop")
        let baseMetrics = (base["target_comparison"] as? [String: Any] ?? [:])["metrics"] as? [String: Any] ?? [:]
        XCTAssertEqual((baseMetrics["integrated_lufs"] as? [String: Any] ?? [:])["status"] as? String, "within")

        let chorus = v013Analysis(amp: 0.22, targetGenre: "pop", sectionType: "Chorus")
        let target = chorus["target_comparison"] as? [String: Any] ?? [:]
        let metrics = target["metrics"] as? [String: Any] ?? [:]
        let lufs = metrics["integrated_lufs"] as? [String: Any] ?? [:]
        XCTAssertEqual(lufs["status"] as? String, "below")
        XCTAssertEqual(v013Double(lufs["target_min"]) ?? 0, -13.0, accuracy: 0.001)
        XCTAssertEqual((target["section_adjusted_target"] as? [String: Any] ?? [:])["energy_profile"] as? String, "full")
    }

    func testSectionWithoutTargetGenreReportsNotApplied() {
        let a = v013Analysis(amp: 0.12, sectionType: "outro")
        XCTAssertEqual(a["section_type"] as? String, "outro")
        let sat = a["section_adjusted_target"] as? [String: Any] ?? [:]
        XCTAssertEqual(sat["applied"] as? Bool, false)
        XCTAssertNil(a["target_comparison"])
    }
}

// MARK: - Report exporter

final class MixReportExporterV013Tests: XCTestCase {

    func testMarkdownContainsAllSectionsAndHistoryTrend() {
        let analysis = v013Analysis(amp: 0.12, targetGenre: "pop", sectionType: "intro")
        let h1 = MixHistorySnapshot(id: "s1", created_at: "2026-12-22T01:00:00Z", label: "Take 1", integrated_lufs: -14.0, crest_factor_db: 10.0, mono_rating: "caution", issue_count: 1, issue_codes: ["boxiness"], reference_distance_db: 3.4)
        let h2 = MixHistorySnapshot(id: "s2", created_at: "2026-12-22T01:05:00Z", label: "Take 2", integrated_lufs: -12.8, crest_factor_db: 9.0, mono_rating: "good", issue_count: 0, issue_codes: [], reference_distance_db: 1.8)
        let md = MixReportExporter.markdown(analysis: analysis, history: [h1, h2], reference: ReferenceSelection(path: "/tmp/ref.wav", startSec: nil, endSec: nil), project: "My Song")
        XCTAssertTrue(md.hasPrefix("# Auditory Link 믹스 진단 리포트"))
        for heading in ["## 1. 현재 믹스 상태", "## 2. 스펙트럴 문제 대역", "## 3. 모노 호환성", "## 4. 레퍼런스 · 타깃 비교", "## 5. 믹스 히스토리 추이"] {
            XCTAssertTrue(md.contains(heading), "missing \(heading)")
        }
        XCTAssertTrue(md.contains("Take 1"))
        XCTAssertTrue(md.contains("Take 2"))
        XCTAssertTrue(md.contains("ref.wav"))
        XCTAssertTrue(md.contains("My Song"))
        XCTAssertTrue(md.contains("직전 대비"))
        XCTAssertTrue(md.contains("section intro"))
    }

    func testMarkdownHandlesEmptyAnalysisAndHistory() {
        let md = MixReportExporter.markdown(analysis: nil, history: [])
        XCTAssertTrue(md.contains("아직 분석된 구간이 없습니다"))
        XCTAssertTrue(md.contains("저장된 스냅샷이 없습니다"))
        XCTAssertTrue(md.contains("v0.13"))
    }

    func testComparisonPromptIncludesDeltaAndResolvedIssues() {
        let h1 = MixHistorySnapshot(id: "s1", created_at: "t1", integrated_lufs: -14.0, crest_factor_db: 10.0, mono_rating: "good", issue_count: 1, issue_codes: ["boxiness"], reference_distance_db: 3.4)
        let h2 = MixHistorySnapshot(id: "s2", created_at: "t2", integrated_lufs: -12.8, crest_factor_db: 9.0, mono_rating: "good", issue_count: 0, issue_codes: [], reference_distance_db: 1.8)
        let prompt = MixReportExporter.comparisonPrompt(history: [h1, h2], project: "Song")
        XCTAssertTrue(prompt.contains("Take 1"))
        XCTAssertTrue(prompt.contains("Take 2"))
        XCTAssertTrue(prompt.contains("LUFS +1.2"), prompt)
        XCTAssertTrue(prompt.contains("해소"), prompt)
        XCTAssertTrue(prompt.contains("Ref 거리 3.4→1.8 dB"), prompt)
        let single = MixReportExporter.comparisonPrompt(history: [h1])
        XCTAssertTrue(single.contains("Take 1"))
        XCTAssertTrue(MixReportExporter.comparisonPrompt(history: []).contains("비어 있습니다"))
    }
}

// MARK: - Server history / report endpoints

final class ServerHistoryV013Tests: XCTestCase {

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

    func testAnalyzeHistoryDeltaSnapshotReportAndDeleteFlow() async throws {
        let (server, clock, home) = try makeServer()
        defer { server.stop() }
        let sid = server.beginSession(source: systemSource())

        // Take 1: quiet sine, intro section, save snapshot + compare to history.
        feedSine(engine: server.engine, seconds: 1.0, startAt: 0, frequency: 1000, leftAmp: 0.12, rightAmp: 0.12)
        clock.now = 1.0
        let m1 = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 1000])
        XCTAssertEqual(m1.status, 200)
        let r1 = m1.json["range_id"] as? String ?? ""
        let a1 = await httpCall(server: server, method: "POST", path: "/v1/analyze", body: [
            "session_id": sid, "range_id": r1,
            "target_genre": "pop", "section_type": "Intro",
            "compare_to_history": true, "save_snapshot": true, "label": "Take 1"
        ])
        XCTAssertEqual(a1.status, 200, "error: \(a1.json)")
        XCTAssertEqual(a1.json["version"] as? String, "0.13")
        XCTAssertEqual(a1.json["section_type"] as? String, "intro")
        XCTAssertNotNil(a1.json["section_adjusted_target"] as? [String: Any])
        XCTAssertNotNil(a1.json["saved_snapshot"] as? [String: Any])
        XCTAssertEqual((a1.json["history_count"] as? NSNumber)?.intValue, 1)
        let vs1 = a1.json["vs_previous_snapshot"] as? [String: Any] ?? [:]
        XCTAssertEqual(vs1["has_previous"] as? Bool, false)

        // Invalid section_type → BAD_REQUEST.
        let badSection = await httpCall(server: server, method: "POST", path: "/v1/analyze", body: ["session_id": sid, "range_id": r1, "section_type": "banana"])
        XCTAssertEqual(badSection.status, 400)

        // Take 2: louder sine saved via POST /v1/history/snapshot.
        feedSine(engine: server.engine, seconds: 1.0, startAt: 1.0, frequency: 1000, leftAmp: 0.24, rightAmp: 0.24)
        clock.now = 2.0
        let m2 = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 1000])
        XCTAssertEqual(m2.status, 200)
        let r2 = m2.json["range_id"] as? String ?? ""
        let s2 = await httpCall(server: server, method: "POST", path: "/v1/history/snapshot", body: ["session_id": sid, "range_id": r2, "label": "Take 2"])
        XCTAssertEqual(s2.status, 200, "error: \(s2.json)")
        XCTAssertEqual((s2.json["count"] as? NSNumber)?.intValue, 2)
        let vs2 = s2.json["vs_previous_snapshot"] as? [String: Any] ?? [:]
        XCTAssertEqual(vs2["has_previous"] as? Bool, true)
        XCTAssertGreaterThan(v013Double((vs2["lufs"] as? [String: Any] ?? [:])["delta"]) ?? 0, 0, "Take 2 louder → positive LUFS delta")

        // compare_to_history on analyze returns the delta against the latest snapshot.
        let a2 = await httpCall(server: server, method: "POST", path: "/v1/analyze", body: ["session_id": sid, "range_id": r2, "compare_to_history": true])
        XCTAssertEqual(a2.status, 200)
        let vs3 = a2.json["vs_previous_snapshot"] as? [String: Any] ?? [:]
        XCTAssertEqual(vs3["has_previous"] as? Bool, true)

        // GET /v1/history.
        let hist = await httpCall(server: server, method: "GET", path: "/v1/history")
        XCTAssertEqual(hist.status, 200)
        XCTAssertEqual((hist.json["count"] as? NSNumber)?.intValue, 2)
        XCTAssertEqual((hist.json["history"] as? [[String: Any]])?.count, 2)
        let latest = hist.json["latest"] as? [String: Any] ?? [:]
        XCTAssertEqual(latest["label"] as? String, "Take 2")

        // history.json persisted with 0600.
        let file = home.appendingPathComponent(MixHistoryStore.fileName)
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual(((attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o777, 0o600)

        // GET /v1/report.
        let rep = await httpCall(server: server, method: "GET", path: "/v1/report")
        XCTAssertEqual(rep.status, 200)
        XCTAssertEqual(rep.json["format"] as? String, "markdown")
        let md = rep.json["report_markdown"] as? String ?? ""
        XCTAssertTrue(md.contains("## 1. 현재 믹스 상태"), md)
        XCTAssertTrue(md.contains("## 5. 믹스 히스토리 추이"))
        XCTAssertTrue(md.contains("Take 1"))
        XCTAssertTrue(md.contains("Take 2"))
        XCTAssertEqual((rep.json["snapshot_count"] as? NSNumber)?.intValue, 2)
        XCTAssertEqual(rep.json["has_analysis"] as? Bool, true)

        // Capabilities advertise history/report/section types.
        let cap = await httpCall(server: server, method: "GET", path: "/v1/capabilities")
        let hcap = cap.json["history"] as? [String: Any] ?? [:]
        XCTAssertEqual(hcap["supported"] as? Bool, true)
        XCTAssertEqual((hcap["max_snapshots"] as? NSNumber)?.intValue, 50)
        let rcap = cap.json["report"] as? [String: Any] ?? [:]
        XCTAssertEqual(rcap["supported"] as? Bool, true)
        let acap = cap.json["analysis"] as? [String: Any] ?? [:]
        XCTAssertEqual(acap["section_type_arg"] as? String, "section_type")
        XCTAssertTrue((acap["section_types"] as? [String] ?? []).contains("chorus"))

        // DELETE /v1/history clears.
        let del = await httpCall(server: server, method: "DELETE", path: "/v1/history")
        XCTAssertEqual(del.status, 200)
        XCTAssertEqual((del.json["deleted"] as? NSNumber)?.intValue, 2)
        XCTAssertEqual((del.json["count"] as? NSNumber)?.intValue, 0)
        let histAfter = await httpCall(server: server, method: "GET", path: "/v1/history")
        XCTAssertEqual((histAfter.json["count"] as? NSNumber)?.intValue, 0)
    }

    // The app writes through server.history (the same store used by these HTTP/MCP endpoints).
    // Alternate UI-style and agent writes and verify both in the persisted timeline.
    func testSharedAppStoreAndAgentHistorySurviveRestartAndClear() async throws {
        let (server, clock, home) = try makeServer()
        defer { server.stop() }
        let appHistory = server.history
        let a = MixHistory.snapshot(from: v013Analysis(amp: 0.12), id: "app-take-a", label: "App A")
        appHistory.append(a)
        let first = await httpCall(server: server, method: "GET", path: "/v1/history")
        XCTAssertEqual(first.status, 200)
        XCTAssertEqual((first.json["latest"] as? [String: Any])?["id"] as? String, a.id)

        let sid = server.beginSession(source: systemSource())
        feedSine(engine: server.engine, seconds: 1.0, startAt: 0, frequency: 1000, leftAmp: 0.24, rightAmp: 0.24)
        clock.now = 1.0
        let m = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 1000])
        XCTAssertEqual(m.status, 200)
        let range = try XCTUnwrap(m.json["range_id"] as? String)
        let saved = await httpCall(server: server, method: "POST", path: "/v1/history/snapshot", body: ["session_id": sid, "range_id": range, "label": "Agent B"])
        XCTAssertEqual(saved.status, 200)
        let b = try XCTUnwrap((saved.json["snapshot"] as? [String: Any])?["id"] as? String)
        let delta = saved.json["vs_previous_snapshot"] as? [String: Any]
        XCTAssertEqual(delta?["from_snapshot_id"] as? String, a.id)
        XCTAssertEqual(appHistory.all().map(\.id), [a.id, b])
        let report = await httpCall(server: server, method: "GET", path: "/v1/report")
        XCTAssertTrue((report.json["report_markdown"] as? String ?? "").contains("App A"))
        XCTAssertTrue((report.json["report_markdown"] as? String ?? "").contains("Agent B"))
        XCTAssertEqual(MixHistoryStore(home: home).all().map(\.id), [a.id, b])

        let clear = await httpCall(server: server, method: "DELETE", path: "/v1/history")
        XCTAssertEqual(clear.status, 200)
        XCTAssertEqual(appHistory.count(), 0)
        XCTAssertEqual(MixHistoryStore(home: home).count(), 0)
        appHistory.append(a)
        XCTAssertEqual(appHistory.clear(), 1)
        let final = await httpCall(server: server, method: "GET", path: "/v1/history")
        XCTAssertEqual((final.json["count"] as? NSNumber)?.intValue, 0)
        XCTAssertTrue(MixHistoryStore(home: home).all().isEmpty)
    }

    func testSnapshotEndpointValidatesInput() async throws {
        let (server, _, _) = try makeServer()
        defer { server.stop() }
        let noRange = await httpCall(server: server, method: "POST", path: "/v1/history/snapshot", body: ["session_id": "s1"])
        XCTAssertEqual(noRange.status, 400)
        let missing = await httpCall(server: server, method: "POST", path: "/v1/history/snapshot", body: ["session_id": "s1", "range_id": "r404"])
        XCTAssertEqual(missing.status, 410)
        let notAllowed = await httpCall(server: server, method: "GET", path: "/v1/history/snapshot")
        XCTAssertEqual(notAllowed.status, 400)
    }
}

// MARK: - MCP v0.13 arguments

final class MCPHistoryV013Tests: XCTestCase {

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

    func testToolDefinitionsExposeSectionAndHistoryArguments() {
        let tools = MCPEngine.toolDefinitions
        XCTAssertEqual(tools.count, 10, "MCP tool contract stays at 10 tools")
        XCTAssertEqual(MCPEngine.serverVersion, "0.13.0")
        guard let analyze = tools.first(where: { ($0["name"] as? String) == "analyze_range" }) else { return XCTFail("missing analyze_range") }
        let aProps = (analyze["inputSchema"] as? [String: Any])?["properties"] as? [String: Any] ?? [:]
        XCTAssertNotNil(aProps["section_type"])
        XCTAssertNotNil(aProps["compare_to_history"])
        XCTAssertNotNil(aProps["save_snapshot"])
        guard let compare = tools.first(where: { ($0["name"] as? String) == "compare_ranges" }) else { return XCTFail("missing compare_ranges") }
        let cProps = (compare["inputSchema"] as? [String: Any])?["properties"] as? [String: Any] ?? [:]
        XCTAssertNotNil(cProps["compare_to_history"])
        XCTAssertNotNil(cProps["save_snapshot"])
    }

    func testMCPForwardsSectionAndHistoryArguments() throws {
        let home = makeTempHome()
        try EndpointStore.ensureDirectory(home)
        try EndpointStore.writeEndpoint(EndpointInfo(schema: 1, version: ALVersion, host: "127.0.0.1", port: 54321, token: "tok-v013", pid: getpid(), createdAt: alISO8601(Date()), consentKey: nil), home: home)
        let transport = CapturingTransport()
        let engine = MCPEngine(transport: transport, endpointURLProvider: { EndpointStore.endpointURL(home: home) }, recipientOverride: "mcp-test")
        let resp = engine.handleLine("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"analyze_range\",\"arguments\":{\"session_id\":\"s1\",\"range_id\":\"r1\",\"section_type\":\"Intro\",\"compare_to_history\":true,\"save_snapshot\":true}}}")
        XCTAssertNotNil(resp)
        XCTAssertEqual(transport.requests.count, 1)
        let sent = transport.requests[0].1 ?? [:]
        XCTAssertEqual(sent["section_type"] as? String, "Intro")
        XCTAssertEqual(sent["compare_to_history"] as? Bool, true)
        XCTAssertEqual(sent["save_snapshot"] as? Bool, true)

        let resp2 = engine.handleLine("{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"compare_ranges\",\"arguments\":{\"session_id\":\"s1\",\"range_id_a\":\"r1\",\"range_id_b\":\"r2\",\"compare_to_history\":true,\"save_snapshot\":true}}}")
        XCTAssertNotNil(resp2)
        XCTAssertEqual(transport.requests.count, 2)
        let sent2 = transport.requests[1].1 ?? [:]
        XCTAssertEqual(sent2["compare_to_history"] as? Bool, true)
        XCTAssertEqual(sent2["save_snapshot"] as? Bool, true)
    }
}
