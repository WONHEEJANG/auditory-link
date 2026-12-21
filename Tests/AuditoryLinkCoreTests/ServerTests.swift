import XCTest
@testable import AuditoryLinkCore

final class ServerTests: XCTestCase {
    private func makeServer(ttl: TimeInterval = 30, cooldown: TimeInterval = Double(ALApprovalCooldownSeconds), policyNow: @escaping () -> Date = Date.init) throws -> (server: AuditoryLinkServer, clock: FakeClock, home: URL) {
        let clock = FakeClock()
        let home = makeTempHome()
        let server = try AuditoryLinkServer(homeDirectory: home, policyTTL: ttl, policyCooldown: cooldown, policyNow: policyNow, clock: { clock.now })
        server.includeConsentKeyInEndpoint = true
        _ = try server.start()
        return (server, clock, home)
    }

    private func systemSource() -> CaptureSourceInfo {
        return CaptureSourceInfo(kind: "system_output", name: "System Output", processIdentifier: nil)
    }

    // MARK: Auth & routing

    func testAuthAndRequestIdEcho() async throws {
        let (server, _, home) = try makeServer()
        defer { server.stop() }

        let noAuth = await httpCall(server: server, method: "GET", path: "/v1/capabilities", includeAuth: false)
        XCTAssertEqual(noAuth.status, 401)
        XCTAssertEqual(errorCode(noAuth.json), "UNAUTHORIZED")

        let wrong = await httpCall(server: server, method: "GET", path: "/v1/capabilities", token: "not-the-token")
        XCTAssertEqual(wrong.status, 401)
        XCTAssertEqual(errorCode(wrong.json), "UNAUTHORIZED")

        let ok = await httpCall(server: server, method: "GET", path: "/v1/capabilities", requestId: "req-test-42")
        XCTAssertEqual(ok.status, 200)
        XCTAssertEqual(ok.json["version"] as? String, "0.10")
        XCTAssertEqual(ok.json["request_id"] as? String, "req-test-42")

        let unknown = await httpCall(server: server, method: "GET", path: "/v1/nope")
        XCTAssertEqual(unknown.status, 404)
        XCTAssertEqual(errorCode(unknown.json), "NOT_FOUND")

        let wrongMethod = await httpCall(server: server, method: "GET", path: "/v1/measure")
        XCTAssertEqual(wrongMethod.status, 400)
        XCTAssertEqual(errorCode(wrongMethod.json), "BAD_REQUEST")

        // endpoint.json written with 0600 and the per-install token + port
        let endpoint = try EndpointStore.readEndpoint(home: home)
        XCTAssertEqual(endpoint.token, server.token)
        XCTAssertEqual(endpoint.port, Int(server.port))
        XCTAssertEqual(endpoint.host, "127.0.0.1")
        XCTAssertEqual(endpoint.consentKey, server.consentKey, "test-mode endpoint carries consent key for CI self-test")
        let attrs = try FileManager.default.attributesOfItem(atPath: EndpointStore.endpointURL(home: home).path)
        XCTAssertEqual(((attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o777, 0o600)
    }

    // MARK: Capabilities & session

    func testCapabilitiesAndSessionShape() async throws {
        let (server, clock, _) = try makeServer()
        defer { server.stop() }
        server.beginSession(source: systemSource())
        feedSine(engine: server.engine, seconds: 1.5, startAt: 0)
        clock.now = 1.5

        let cap = await httpCall(server: server, method: "GET", path: "/v1/capabilities")
        XCTAssertEqual(cap.status, 200)
        let json = cap.json
        XCTAssertEqual(json["version"] as? String, "0.10")
        XCTAssertEqual(json["state"] as? String, "capturing")
        let capture = json["capture"] as? [String: Any] ?? [:]
        XCTAssertEqual(capture["active"] as? Bool, true)
        let source = capture["source"] as? [String: Any] ?? [:]
        XCTAssertEqual(source["kind"] as? String, "system_output")
        XCTAssertEqual(source["sample_rate_hz"] as? Int, 48000)
        let session = json["session"] as? [String: Any] ?? [:]
        XCTAssertEqual(session["session_id"] as? String, "s1")
        XCTAssertEqual(session["transport"] as? String, "playing")
        let buffer = json["buffer"] as? [String: Any] ?? [:]
        XCTAssertEqual(buffer["max_duration_ms"] as? Int, 30000)
        XCTAssertEqual(buffer["available_ms"] as? Int, 1500)
        let measurement = json["measurement"] as? [String: Any] ?? [:]
        XCTAssertEqual(measurement["window_ms"] as? Int, 250)
        XCTAssertEqual(measurement["max_duration_ms"] as? Int, 30000)
        XCTAssertEqual(measurement["max_windows"] as? Int, 120)
        let audio = json["audio"] as? [String: Any] ?? [:]
        XCTAssertEqual(audio["policy"] as? String, "approval_required")
        XCTAssertEqual(audio["requires_one_time_approval"] as? Bool, true)
        XCTAssertEqual(audio["max_duration_ms"] as? Int, 8000)
        XCTAssertEqual(audio["default_duration_ms"] as? Int, 4000)
        XCTAssertEqual(audio["sample_rate_hz"] as? Int, 48000)
        XCTAssertEqual(audio["bit_depth"] as? Int, 16)
        let spectrogram = json["spectrogram"] as? [String: Any] ?? [:]
        XCTAssertEqual(spectrogram["supported"] as? Bool, true)
        XCTAssertEqual(spectrogram["width"] as? Int, 1024)
        XCTAssertEqual(spectrogram["height"] as? Int, 256)
        let analysis = json["analysis"] as? [String: Any] ?? [:]
        XCTAssertEqual(analysis["supported"] as? Bool, true)
        XCTAssertEqual(analysis["tool"] as? String, "analyze_range")
        XCTAssertEqual(analysis["requires_approval"] as? Bool, false)
        XCTAssertEqual(analysis["loudness_standard"] as? String, "ITU-R BS.1770-4")
        XCTAssertEqual((analysis["bands"] as? [[String: Any]])?.count, 8)
        XCTAssertTrue((analysis["metrics"] as? [String] ?? []).contains("target_comparison"))
        XCTAssertTrue((analysis["metrics"] as? [String] ?? []).contains("actionable_hints"))
        XCTAssertEqual(analysis["target_genre_arg"] as? String, "target_genre")
        XCTAssertEqual(analysis["target_genres"] as? [String], ["pop", "rock", "hip_hop", "rnb", "lofi", "jazz", "edm"])
        XCTAssertEqual((analysis["target_profiles"] as? [[String: Any]])?.count, 7)
        XCTAssertNotNil(analysis["target_profile_basis"] as? String)
        let comparisonCap = json["comparison"] as? [String: Any] ?? [:]
        XCTAssertEqual(comparisonCap["target_genre_arg"] as? String, "target_genre")
        XCTAssertEqual(comparisonCap["target_genres"] as? [String], ["pop", "rock", "hip_hop", "rnb", "lofi", "jazz", "edm"])
        XCTAssertTrue((comparisonCap["metrics"] as? [String] ?? []).contains("target_convergence"))
        let adapter = json["session_adapter"] as? [String: Any] ?? [:]
        XCTAssertEqual(adapter["daw_session_supported"] as? Bool, false)
        XCTAssertEqual(adapter["per_track_signal"] as? Bool, false)
        XCTAssertTrue(json["pending_approval"] is NSNull)

        let sess = await httpCall(server: server, method: "GET", path: "/v1/session")
        XCTAssertEqual(sess.status, 200)
        let sjson = sess.json
        XCTAssertEqual(sjson["session_id"] as? String, "s1")
        XCTAssertNotNil(sjson["snapshot_id"] as? String)
        XCTAssertNotNil(sjson["observed_at"] as? String)
        let transport = sjson["transport"] as? [String: Any] ?? [:]
        XCTAssertEqual(transport["state"] as? String, "playing")
        XCTAssertEqual(transport["playing"] as? Bool, true)
        XCTAssertEqual(transport["pass_id"] as? String, "p1")
        let tracks = sjson["tracks"] as? [[String: Any]] ?? []
        XCTAssertEqual(tracks.count, 1)
        XCTAssertEqual(tracks[0]["alias"] as? String, "Main Mix")
        XCTAssertEqual(tracks[0]["type"] as? String, "main_mix")
        XCTAssertEqual(tracks[0]["signal_available"] as? Bool, false)
        let src = sjson["source"] as? [String: Any] ?? [:]
        XCTAssertEqual(src["kind"] as? String, "system_output")
    }

    // MARK: Measure validation

    func testMeasureValidationErrors() async throws {
        let (server, clock, _) = try makeServer()
        defer { server.stop() }
        let sid = server.beginSession(source: systemSource())
        _ = sid

        let missingSession = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["duration_ms": 500])
        XCTAssertEqual(missingSession.status, 400)
        XCTAssertEqual(errorCode(missingSession.json), "BAD_REQUEST")

        let noAudioYet = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 250])
        XCTAssertEqual(noAudioYet.status, 409)
        XCTAssertEqual(errorCode(noAudioYet.json), "NOT_ENOUGH_AUDIO")
        XCTAssertEqual(errorDetails(noAudioYet.json)["available_ms"] as? Int, 0)

        feedSine(engine: server.engine, seconds: 1.0, startAt: 0)
        clock.now = 1.0

        let notMultiple = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 300])
        XCTAssertEqual(notMultiple.status, 400)
        XCTAssertEqual(errorCode(notMultiple.json), "BAD_REQUEST")

        let tooShort = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 100])
        XCTAssertEqual(tooShort.status, 400)
        XCTAssertEqual(errorCode(tooShort.json), "BAD_REQUEST")

        let tooLong = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 30250])
        XCTAssertEqual(tooLong.status, 413)
        XCTAssertEqual(errorCode(tooLong.json), "TOO_LARGE")

        let tooMuch = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 30000])
        XCTAssertEqual(tooMuch.status, 409)
        XCTAssertEqual(errorCode(tooMuch.json), "NOT_ENOUGH_AUDIO")
        XCTAssertEqual(errorDetails(tooMuch.json)["available_ms"] as? Int, 1000)
        XCTAssertEqual(errorDetails(tooMuch.json)["requested_ms"] as? Int, 30000)

        let stale = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": "s777", "duration_ms": 500])
        XCTAssertEqual(stale.status, 410)
        XCTAssertEqual(errorCode(stale.json), "STALE_RANGE")

        let ok = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 750])
        XCTAssertEqual(ok.status, 200)
        let windows = ok.json["windows"] as? [[String: Any]] ?? []
        XCTAssertEqual(windows.count, 3)
        XCTAssertEqual(windows.map { $0["start_ms"] as? Int ?? -1 }, [0, 250, 500])
    }

    // MARK: Full audio approval flow

    func testFullAudioApprovalFlow() async throws {
        let (server, clock, _) = try makeServer()
        defer { server.stop() }
        let sid = server.beginSession(source: systemSource())
        feedSine(engine: server.engine, seconds: 2.0, startAt: 0)
        clock.now = 2.0

        // 1) measure_range (500 ms → 2 windows)
        let measure = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 500], requestId: "req-m1")
        XCTAssertEqual(measure.status, 200)
        XCTAssertEqual(measure.json["version"] as? String, "0.10")
        XCTAssertEqual(measure.json["request_id"] as? String, "req-m1")
        XCTAssertEqual(measure.json["range_id"] as? String, "r1")
        XCTAssertEqual(measure.json["pass_id"] as? String, "p1")
        XCTAssertEqual(measure.json["time_base"] as? String, "range_start")
        XCTAssertEqual(measure.json["sample_rate_hz"] as? Int, 48000)
        XCTAssertEqual(measure.json["gap"] as? Bool, false)
        XCTAssertEqual(measure.json["window_ms"] as? Int, 250)
        let windows = measure.json["windows"] as? [[String: Any]] ?? []
        XCTAssertEqual(windows.count, 2)
        let peak0 = windows[0]["peak_dbfs"] as? [Any] ?? []
        let rms0 = windows[0]["rms_dbfs"] as? [Any] ?? []
        XCTAssertEqual((peak0[0] as? NSNumber)?.doubleValue ?? 99, 0.0, accuracy: 0.2)
        XCTAssertEqual((peak0[1] as? NSNumber)?.doubleValue ?? 99, -6.02, accuracy: 0.2)
        XCTAssertEqual((rms0[0] as? NSNumber)?.doubleValue ?? 99, -3.01, accuracy: 0.2)
        XCTAssertEqual((rms0[1] as? NSNumber)?.doubleValue ?? 99, -9.03, accuracy: 0.2)
        let rangeId = measure.json["range_id"] as? String ?? ""

        // 2) get_audio asks for approval first (APPROVAL_PENDING, not BUSY)
        let pending = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": rangeId])
        XCTAssertEqual(pending.status, 409)
        XCTAssertEqual(errorCode(pending.json), "APPROVAL_PENDING")
        let pendingDetails = errorDetails(pending.json)
        XCTAssertEqual(pendingDetails["approval_id"] as? String, "ap1")
        XCTAssertEqual(pendingDetails["retry_after_approval"] as? Bool, true)
        XCTAssertNotNil(pendingDetails["expires_at"] as? String)

        let capPending = await httpCall(server: server, method: "GET", path: "/v1/capabilities")
        let pendingApproval = capPending.json["pending_approval"] as? [String: Any] ?? [:]
        XCTAssertEqual(pendingApproval["approval_id"] as? String, "ap1")

        // 3) The consent endpoint refuses calls without the in-memory consent key
        let noKey = await httpCall(server: server, method: "POST", path: "/v1/consent/respond", body: ["approval_id": "ap1", "decision": "allow"])
        XCTAssertEqual(noKey.status, 403)
        XCTAssertEqual(errorCode(noKey.json), "POLICY_DENIED")

        // 4) User allows once (simulated through the same route the app UI uses)
        let allow = await httpCall(server: server, method: "POST", path: "/v1/consent/respond", body: ["approval_id": "ap1", "decision": "allow"], extraHeaders: ["X-AuditoryLink-Consent-Key": server.consentKey])
        XCTAssertEqual(allow.status, 200)
        XCTAssertEqual(allow.json["resolved"] as? String, "allowed")

        // 5) Same request now returns the WAV
        let audio = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": rangeId])
        XCTAssertEqual(audio.status, 200, "error: \(audio.json)")
        XCTAssertEqual(audio.json["approval_id"] as? String, "ap1")
        XCTAssertEqual(audio.json["format"] as? String, "wav_pcm_s16le")
        XCTAssertEqual(audio.json["mime_type"] as? String, "audio/wav")
        XCTAssertEqual(audio.json["sample_rate_hz"] as? Int, 48000)
        XCTAssertEqual(audio.json["bit_depth"] as? Int, 16)
        XCTAssertEqual(audio.json["frames"] as? Int, 24000)
        XCTAssertEqual(audio.json["duration_ms"] as? Int, 500)
        XCTAssertEqual(audio.json["requested_ms"] as? Int, 500)
        XCTAssertEqual(audio.json["truncated"] as? Bool, false)
        XCTAssertEqual(audio.json["wav_bytes"] as? Int, 44 + 24000 * 4)
        let sha = audio.json["sha256"] as? String ?? ""
        XCTAssertEqual(sha.count, 64)
        let b64 = audio.json["audio_base64"] as? String ?? ""
        let wavData = Data(base64Encoded: b64)
        XCTAssertNotNil(wavData)
        XCTAssertEqual(wavData?.count, 44 + 24000 * 4)
        let decoded = try WAVDecoder.decode(wavData ?? Data())
        XCTAssertEqual(decoded.frames, 24000)
        XCTAssertEqual(decoded.sampleRate, 48000)
        XCTAssertEqual(decoded.channels, 2)
        let peakL = decoded.left.map { abs($0) }.max() ?? 0
        let peakR = decoded.right.map { abs($0) }.max() ?? 0
        XCTAssertEqual(Double(peakL), 1.0, accuracy: 0.01)
        XCTAssertEqual(Double(peakR), 0.5, accuracy: 0.01)
        XCTAssertEqual(20.0 * log10(Double(peakR) / Double(peakL)), -6.02, accuracy: 0.2)

        // 6) Single use: asking again opens a new approval window
        let again = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": rangeId])
        XCTAssertEqual(again.status, 409)
        XCTAssertEqual(errorCode(again.json), "APPROVAL_PENDING")
        XCTAssertEqual(errorDetails(again.json)["approval_id"] as? String, "ap2")

        // 7) Deny → POLICY_DENIED, and the same request keeps being denied without a new window
        let deny = await httpCall(server: server, method: "POST", path: "/v1/consent/respond", body: ["approval_id": "ap2", "decision": "deny"], extraHeaders: ["X-AuditoryLink-Consent-Key": server.consentKey])
        XCTAssertEqual(deny.status, 200)
        XCTAssertEqual(deny.json["resolved"] as? String, "denied")
        let denied = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": rangeId])
        XCTAssertEqual(denied.status, 403)
        XCTAssertEqual(errorCode(denied.json), "POLICY_DENIED")
        XCTAssertEqual(errorDetails(denied.json)["reason"] as? String, "user_denied")

        // 7b) v0.3: a new range from the same (recipient, session) hits the 60 s
        // cooldown instead of opening a window; cancelAll (epoch/stop) clears it.
        let measureCd = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 250])
        let rangeCd = measureCd.json["range_id"] as? String ?? ""
        let cooled = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": rangeCd, "duration_ms": 250])
        XCTAssertEqual(cooled.status, 403)
        XCTAssertEqual(errorCode(cooled.json), "POLICY_DENIED")
        let cdDetails = errorDetails(cooled.json)
        XCTAssertEqual(cdDetails["reason"] as? String, "approval_cooldown")
        XCTAssertEqual(cdDetails["previous_reason"] as? String, "user_denied")
        XCTAssertEqual(cdDetails["retryable"] as? Bool, true)
        XCTAssertGreaterThan(cdDetails["retry_after_seconds"] as? Int ?? 0, 0)
        XCTAssertNotNil(cdDetails["cooldown_until"] as? String)
        let capCd = await httpCall(server: server, method: "GET", path: "/v1/capabilities")
        let audioCd = capCd.json["audio"] as? [String: Any] ?? [:]
        XCTAssertEqual(audioCd["approval_cooldown_seconds"] as? Int, 60)
        let cdObj = audioCd["approval_cooldown"] as? [String: Any] ?? [:]
        XCTAssertEqual(cdObj["reason"] as? String, "user_denied")
        XCTAssertGreaterThan(cdObj["remaining_seconds"] as? Int ?? 0, 0)
        XCTAssertNotNil(cdObj["until"] as? String)
        let cdAudit = server.audit.readEntries().filter { ($0["reason"] as? String) == "approval_cooldown" }
        XCTAssertEqual(cdAudit.count, 1)
        XCTAssertEqual(cdAudit.first?["result"] as? String, "denied")
        XCTAssertEqual(cdAudit.first?["error_code"] as? String, "POLICY_DENIED")
        server.policy.cancelAll()

        // 8) New range → new approval window works with explicit duration
        let measure2 = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 250])
        let range2 = measure2.json["range_id"] as? String ?? ""
        let pending2 = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": range2, "duration_ms": 250])
        XCTAssertEqual(pending2.status, 409)
        XCTAssertEqual(errorCode(pending2.json), "APPROVAL_PENDING")
        let ap3 = errorDetails(pending2.json)["approval_id"] as? String ?? ""
        let allow2 = await httpCall(server: server, method: "POST", path: "/v1/consent/respond", body: ["approval_id": ap3, "decision": "allow"], extraHeaders: ["X-AuditoryLink-Consent-Key": server.consentKey])
        XCTAssertEqual(allow2.status, 200)
        let audio2 = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": range2, "duration_ms": 250])
        XCTAssertEqual(audio2.status, 200)
        XCTAssertEqual(audio2.json["frames"] as? Int, 12000)
        XCTAssertEqual(audio2.json["duration_ms"] as? Int, 250)

        // 9) Spectrogram (no approval needed — derived visualisation)
        let spec = await httpCall(server: server, method: "POST", path: "/v1/spectrogram", body: ["session_id": sid, "range_id": range2])
        XCTAssertEqual(spec.status, 200)
        XCTAssertEqual(spec.json["mime_type"] as? String, "image/png")
        XCTAssertEqual(spec.json["width"] as? Int, 1024)
        XCTAssertEqual(spec.json["height"] as? Int, 256)
        XCTAssertEqual(spec.json["requires_approval"] as? Bool, false)
        let imageData = Data(base64Encoded: spec.json["image_base64"] as? String ?? "")
        XCTAssertNotNil(imageData)
        XCTAssertEqual(pngDimensions(imageData ?? Data())?.width, 1024)
        XCTAssertEqual(pngDimensions(imageData ?? Data())?.height, 256)
        XCTAssertEqual(spec.json["bytes"] as? Int, imageData?.count)

        // 10) Size and step limits
        let tooLarge = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": range2, "duration_ms": 9000])
        XCTAssertEqual(tooLarge.status, 413)
        XCTAssertEqual(errorCode(tooLarge.json), "TOO_LARGE")
        let badStep = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": range2, "duration_ms": 300])
        XCTAssertEqual(badStep.status, 400)
        XCTAssertEqual(errorCode(badStep.json), "BAD_REQUEST")
    }

    // MARK: v0.6 analyze_range

    func testAnalyzeRangeEndpointValidationAndPayload() async throws {
        let (server, clock, _) = try makeServer()
        defer { server.stop() }
        let sid = server.beginSession(source: systemSource())
        feedSine(engine: server.engine, seconds: 2.0, startAt: 0, frequency: 1000, leftAmp: 1.0, rightAmp: 0.5)
        clock.now = 2.0

        let measure = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 1000], requestId: "req-a1")
        XCTAssertEqual(measure.status, 200)
        let rangeId = measure.json["range_id"] as? String ?? ""

        let analysis = await httpCall(server: server, method: "POST", path: "/v1/analyze", body: ["session_id": sid, "range_id": rangeId], requestId: "req-a2")
        XCTAssertEqual(analysis.status, 200, "error: \(analysis.json)")
        let json = analysis.json
        XCTAssertEqual(json["version"] as? String, "0.10")
        XCTAssertEqual(json["request_id"] as? String, "req-a2")
        XCTAssertEqual(json["range_id"] as? String, rangeId)
        XCTAssertEqual(json["session_id"] as? String, sid)
        XCTAssertEqual(json["pass_id"] as? String, "p1")
        XCTAssertEqual(json["duration_ms"] as? Int, 1000)
        XCTAssertEqual(json["sample_rate_hz"] as? Int, 48000)
        XCTAssertEqual(json["requires_approval"] as? Bool, false)
        XCTAssertNotNil(json["summary"] as? String)

        let levels = json["levels"] as? [String: Any] ?? [:]
        let peak = levels["peak_dbfs"] as? [String: Any] ?? [:]
        XCTAssertEqual((peak["L"] as? NSNumber)?.doubleValue ?? 99, 0.0, accuracy: 0.2)
        XCTAssertEqual((peak["R"] as? NSNumber)?.doubleValue ?? 99, -6.02, accuracy: 0.2)
        let rms = levels["rms_dbfs"] as? [String: Any] ?? [:]
        XCTAssertEqual((rms["L"] as? NSNumber)?.doubleValue ?? 99, -3.01, accuracy: 0.2)
        XCTAssertEqual((rms["R"] as? NSNumber)?.doubleValue ?? 99, -9.03, accuracy: 0.2)
        XCTAssertEqual((rms["overall"] as? NSNumber)?.doubleValue ?? 99, -5.05, accuracy: 0.2)
        XCTAssertEqual((levels["crest_factor_db"] as? NSNumber)?.doubleValue ?? 99, 5.05, accuracy: 0.2)
        XCTAssertEqual((levels["headroom_db"] as? NSNumber)?.doubleValue ?? 99, 0.0, accuracy: 0.1)
        XCTAssertGreaterThan(levels["clipped_samples"] as? Int ?? 0, 0)
        let dc = levels["dc_offset"] as? [String: Any] ?? [:]
        XCTAssertEqual((dc["L"] as? NSNumber)?.doubleValue ?? 99, 0.0, accuracy: 0.001)

        let dynamics = json["dynamics"] as? [String: Any] ?? [:]
        XCTAssertEqual(dynamics["window_count"] as? Int, 4)
        XCTAssertEqual(dynamics["silent_windows"] as? Int, 0)
        XCTAssertEqual((dynamics["rms_range_db"] as? NSNumber)?.doubleValue ?? 99, 0.0, accuracy: 0.5)

        let stereo = json["stereo"] as? [String: Any] ?? [:]
        XCTAssertEqual((stereo["phase_correlation"] as? NSNumber)?.doubleValue ?? 9, 1.0, accuracy: 0.01)
        XCTAssertEqual((stereo["mono_sum_loss_db"] as? NSNumber)?.doubleValue ?? 99, -0.46, accuracy: 0.1)
        XCTAssertEqual((stereo["stereo_balance_db"] as? NSNumber)?.doubleValue ?? 99, 6.02, accuracy: 0.2)
        XCTAssertNotNil(stereo["side_mid_ratio_db"] as? NSNumber)

        let loudness = json["loudness"] as? [String: Any] ?? [:]
        XCTAssertEqual(loudness["standard"] as? String, "ITU-R BS.1770-4")
        XCTAssertEqual((loudness["integrated_lufs"] as? NSNumber)?.doubleValue ?? 99, -2.04, accuracy: 0.3)
        XCTAssertEqual((loudness["momentary_max_lufs"] as? NSNumber)?.doubleValue ?? 99, -2.04, accuracy: 0.3)
        XCTAssertGreaterThan(loudness["gating_blocks"] as? Int ?? 0, 0)

        let spectrum = json["spectrum"] as? [String: Any] ?? [:]
        XCTAssertEqual(spectrum["dominant_band"] as? String, "mid")
        XCTAssertEqual((spectrum["centroid_hz"] as? NSNumber)?.doubleValue ?? 0, 1000.0, accuracy: 60.0)
        let bands = spectrum["bands"] as? [[String: Any]] ?? []
        XCTAssertEqual(bands.count, 8)
        XCTAssertEqual(bands.compactMap { $0["id"] as? String }, ["sub", "bass", "low_mid", "mid", "high_mid", "presence", "brilliance", "air"])
        XCTAssertGreaterThan((bands[3]["share_pct"] as? NSNumber)?.doubleValue ?? 0, 95.0)

        let flags = json["flags"] as? [String] ?? []
        XCTAssertTrue(flags.contains("clipping_detected"), "\(flags)")
        XCTAssertTrue(flags.contains("low_headroom"), "\(flags)")

        // Audit log records metadata only.
        let auditEntries = server.audit.readEntries().filter { ($0["tool"] as? String) == "analyze_range" }
        XCTAssertEqual(auditEntries.count, 1)
        XCTAssertEqual(auditEntries.first?["result"] as? String, "ok")

        // Validation and stale-range errors.
        let missing = await httpCall(server: server, method: "POST", path: "/v1/analyze", body: ["session_id": sid])
        XCTAssertEqual(missing.status, 400)
        XCTAssertEqual(errorCode(missing.json), "BAD_REQUEST")
        let stale = await httpCall(server: server, method: "POST", path: "/v1/analyze", body: ["session_id": sid, "range_id": "r999"])
        XCTAssertEqual(stale.status, 410)
        XCTAssertEqual(errorCode(stale.json), "STALE_RANGE")

        // Another recipient cannot reuse the range.
        let bob = await httpCall(server: server, method: "POST", path: "/v1/analyze", body: ["session_id": sid, "range_id": rangeId], recipient: "bob")
        XCTAssertEqual(bob.status, 410)
        XCTAssertEqual(errorCode(bob.json), "STALE_RANGE")

        // Derived analysis stays available under the measure-only policy (no raw audio).
        server.setPolicyMode(.measureOnly)
        let measureOnly = await httpCall(server: server, method: "POST", path: "/v1/analyze", body: ["session_id": sid, "range_id": rangeId])
        XCTAssertEqual(measureOnly.status, 200)

        // v0.9: target_genre compares the range against a genre target profile (aliases accepted).
        let targeted = await httpCall(server: server, method: "POST", path: "/v1/analyze", body: ["session_id": sid, "range_id": rangeId, "target_genre": "R&B"])
        XCTAssertEqual(targeted.status, 200, "error: \(targeted.json)")
        let target = targeted.json["target_comparison"] as? [String: Any] ?? [:]
        XCTAssertEqual(target["genre"] as? String, "rnb")
        XCTAssertEqual(target["matched"] as? Bool, false)
        XCTAssertTrue((targeted.json["summary"] as? String ?? "").contains("target(rnb):"))
        XCTAssertGreaterThan((target["deviations"] as? [[String: Any]])?.count ?? 0, 0)
        let hints = target["actionable_hints"] as? [String] ?? []
        XCTAssertFalse(hints.isEmpty)
        XCTAssertTrue(hints.contains { $0.contains("중역 mid(500–2000 Hz) share") }, "\(hints)")
        XCTAssertTrue(hints.contains { $0.contains("low_headroom") || $0.contains("clipping_detected") }, "\(hints)")
        XCTAssertNotNil((target["definitions"] as? [String: Any])?["actionable_hints"])
        let badGenre = await httpCall(server: server, method: "POST", path: "/v1/analyze", body: ["session_id": sid, "range_id": rangeId, "target_genre": "polka"])
        XCTAssertEqual(badGenre.status, 400)
        XCTAssertEqual(errorCode(badGenre.json), "BAD_REQUEST")
        let notString = await httpCall(server: server, method: "POST", path: "/v1/analyze", body: ["session_id": sid, "range_id": rangeId, "target_genre": 42])
        XCTAssertEqual(notString.status, 400)
        XCTAssertEqual(errorCode(notString.json), "BAD_REQUEST")
    }

    // MARK: Expiry & policy

    func testApprovalExpiryProducesPolicyDenied() async throws {
        let (server, clock, _) = try makeServer(ttl: 0.15)
        defer { server.stop() }
        let sid = server.beginSession(source: systemSource())
        feedSine(engine: server.engine, seconds: 1.0, startAt: 0)
        clock.now = 1.0
        let measure = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 500])
        let rangeId = measure.json["range_id"] as? String ?? ""

        let pending = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": rangeId])
        XCTAssertEqual(errorCode(pending.json), "APPROVAL_PENDING")

        try await Task.sleep(nanoseconds: 300_000_000)

        let expired = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": rangeId])
        XCTAssertEqual(expired.status, 403)
        XCTAssertEqual(errorCode(expired.json), "POLICY_DENIED")
        XCTAssertEqual(errorDetails(expired.json)["reason"] as? String, "approval_expired")

        // v0.3: the next request hits the cooldown instead of opening a new window.
        let fresh = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": rangeId])
        XCTAssertEqual(fresh.status, 403)
        XCTAssertEqual(errorCode(fresh.json), "POLICY_DENIED")
        XCTAssertEqual(errorDetails(fresh.json)["reason"] as? String, "approval_cooldown")
        XCTAssertEqual(errorDetails(fresh.json)["previous_reason"] as? String, "approval_expired")
    }

    func testMeasureOnlyPolicyBlocksAudioButNotSpectrogram() async throws {
        let (server, clock, _) = try makeServer()
        defer { server.stop() }
        let sid = server.beginSession(source: systemSource())
        feedSine(engine: server.engine, seconds: 1.0, startAt: 0)
        clock.now = 1.0
        server.setPolicyMode(.measureOnly)

        let measure = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 500])
        let rangeId = measure.json["range_id"] as? String ?? ""
        let audio = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": rangeId])
        XCTAssertEqual(audio.status, 403)
        XCTAssertEqual(errorCode(audio.json), "POLICY_DENIED")
        XCTAssertEqual(errorDetails(audio.json)["reason"] as? String, "measure_only_policy")

        let spec = await httpCall(server: server, method: "POST", path: "/v1/spectrogram", body: ["session_id": sid, "range_id": rangeId])
        XCTAssertEqual(spec.status, 200)

        let cap = await httpCall(server: server, method: "GET", path: "/v1/capabilities")
        let audioCap = cap.json["audio"] as? [String: Any] ?? [:]
        XCTAssertEqual(audioCap["policy"] as? String, "measure_only")
        XCTAssertEqual(audioCap["available"] as? Bool, false)
    }

    // MARK: Pass / session changes

    func testPassChangeInvalidatesRangesThroughHTTP() async throws {
        let (server, clock, _) = try makeServer()
        defer { server.stop() }
        let sid = server.beginSession(source: systemSource())
        feedSine(engine: server.engine, seconds: 1.0, startAt: 0)
        clock.now = 1.0
        let m1 = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 500])
        let r1 = m1.json["range_id"] as? String ?? ""
        let s1 = await httpCall(server: server, method: "POST", path: "/v1/spectrogram", body: ["session_id": sid, "range_id": r1])
        XCTAssertEqual(s1.status, 200)

        // Stop playback (1.2 s silence) → stopped, buffer kept, range still valid within 60 s
        feedSilence(engine: server.engine, seconds: 1.2, startAt: 1.0)
        clock.now = 2.2
        let stoppedCap = await httpCall(server: server, method: "GET", path: "/v1/capabilities")
        let sess = stoppedCap.json["session"] as? [String: Any] ?? [:]
        XCTAssertEqual(sess["transport"] as? String, "stopped")
        let m2 = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 500])
        XCTAssertEqual(m2.status, 200, "stopped buffer must stay measurable")

        // Playback resumes → new pass p2 → every earlier range is stale
        feedSine(engine: server.engine, seconds: 0.5, startAt: 2.2)
        clock.now = 2.7
        let staleAudio = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": r1])
        XCTAssertEqual(staleAudio.status, 410)
        XCTAssertEqual(errorCode(staleAudio.json), "STALE_RANGE")
        let staleSpec = await httpCall(server: server, method: "POST", path: "/v1/spectrogram", body: ["session_id": sid, "range_id": r1])
        XCTAssertEqual(staleSpec.status, 410)
        let m3 = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 250])
        XCTAssertEqual(m3.status, 200)
        XCTAssertEqual(m3.json["pass_id"] as? String, "p2")
    }

    func testStopAndClearThenResumeWithNewSession() async throws {
        let (server, clock, _) = try makeServer()
        defer { server.stop() }
        let sid = server.beginSession(source: systemSource())
        feedSine(engine: server.engine, seconds: 1.0, startAt: 0)
        clock.now = 1.0
        let m1 = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 500])
        let r1 = m1.json["range_id"] as? String ?? ""

        let stop = await httpCall(server: server, method: "POST", path: "/v1/stop")
        XCTAssertEqual(stop.status, 200)
        XCTAssertEqual(stop.json["stopped"] as? Bool, true)
        XCTAssertEqual(stop.json["cleared"] as? Bool, true)
        XCTAssertEqual(stop.json["state"] as? String, "stopped")

        let cap = await httpCall(server: server, method: "GET", path: "/v1/capabilities")
        XCTAssertEqual(cap.json["state"] as? String, "stopped")
        let capture = cap.json["capture"] as? [String: Any] ?? [:]
        XCTAssertEqual(capture["active"] as? Bool, false)
        let buffer = cap.json["buffer"] as? [String: Any] ?? [:]
        XCTAssertEqual(buffer["available_ms"] as? Int, 0)

        let measureStopped = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 250])
        XCTAssertEqual(measureStopped.status, 409)
        XCTAssertEqual(errorCode(measureStopped.json), "NO_SIGNAL")
        let staleSpec = await httpCall(server: server, method: "POST", path: "/v1/spectrogram", body: ["session_id": sid, "range_id": r1])
        XCTAssertEqual(staleSpec.status, 410)
        XCTAssertEqual(errorCode(staleSpec.json), "STALE_RANGE")

        // Idempotent stop
        let stop2 = await httpCall(server: server, method: "POST", path: "/v1/stop")
        XCTAssertEqual(stop2.status, 200)

        // User resumes: new session; old session IDs are stale
        let sid2 = server.beginSession(source: systemSource())
        XCTAssertEqual(sid2, "s2")
        let oldMeasure = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 250])
        XCTAssertEqual(oldMeasure.status, 410)
        XCTAssertEqual(errorCode(oldMeasure.json), "STALE_RANGE")
        feedSine(engine: server.engine, seconds: 0.5, startAt: 3.0)
        clock.now = 3.5
        let fresh = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid2, "duration_ms": 250])
        XCTAssertEqual(fresh.status, 200)
    }

    func testRecipientCannotReuseAnotherRecipientsRange() async throws {
        let (server, clock, _) = try makeServer()
        defer { server.stop() }
        let sid = server.beginSession(source: systemSource())
        feedSine(engine: server.engine, seconds: 1.0, startAt: 0)
        clock.now = 1.0
        let m = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 500], recipient: "alice")
        let r1 = m.json["range_id"] as? String ?? ""
        let bobSpec = await httpCall(server: server, method: "POST", path: "/v1/spectrogram", body: ["session_id": sid, "range_id": r1], recipient: "bob")
        XCTAssertEqual(bobSpec.status, 410)
        XCTAssertEqual(errorCode(bobSpec.json), "STALE_RANGE")
        XCTAssertEqual(errorDetails(bobSpec.json)["reason"] as? String, "recipient_mismatch")
        let aliceSpec = await httpCall(server: server, method: "POST", path: "/v1/spectrogram", body: ["session_id": sid, "range_id": r1], recipient: "alice")
        XCTAssertEqual(aliceSpec.status, 200)
    }

    func testGetAudioDefaultsToFourSecondsAndClampsToRange() async throws {
        let (server, clock, _) = try makeServer()
        defer { server.stop() }
        let sid = server.beginSession(source: systemSource())
        feedSine(engine: server.engine, seconds: 5.0, startAt: 0)
        clock.now = 5.0

        // 4.5 s range without duration_ms → default min(4000, range) = 4000 ms, not truncated
        let m1 = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 4500])
        let r1 = m1.json["range_id"] as? String ?? ""
        let pending1 = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": r1])
        XCTAssertEqual(errorCode(pending1.json), "APPROVAL_PENDING")
        let ap1 = errorDetails(pending1.json)["approval_id"] as? String ?? ""
        let allow1 = await httpCall(server: server, method: "POST", path: "/v1/consent/respond", body: ["approval_id": ap1, "decision": "allow"], extraHeaders: ["X-AuditoryLink-Consent-Key": server.consentKey])
        XCTAssertEqual(allow1.status, 200)
        let audio1 = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": r1])
        XCTAssertEqual(audio1.status, 200, "\(audio1.json)")
        XCTAssertEqual(audio1.json["duration_ms"] as? Int, 4000)
        XCTAssertEqual(audio1.json["requested_ms"] as? Int, 4000)
        XCTAssertEqual(audio1.json["truncated"] as? Bool, false)
        XCTAssertEqual(audio1.json["frames"] as? Int, 192000)
        XCTAssertEqual(audio1.json["wav_bytes"] as? Int, 44 + 192000 * 4)

        // 500 ms range with explicit 750 ms → clamped to 500 ms and reported as truncated
        let m2 = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 500])
        let r2 = m2.json["range_id"] as? String ?? ""
        let pending2 = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": r2, "duration_ms": 750])
        XCTAssertEqual(errorCode(pending2.json), "APPROVAL_PENDING")
        let ap2 = errorDetails(pending2.json)["approval_id"] as? String ?? ""
        let allow2 = await httpCall(server: server, method: "POST", path: "/v1/consent/respond", body: ["approval_id": ap2, "decision": "allow"], extraHeaders: ["X-AuditoryLink-Consent-Key": server.consentKey])
        XCTAssertEqual(allow2.status, 200)
        let audio2 = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": r2, "duration_ms": 750])
        XCTAssertEqual(audio2.status, 200, "\(audio2.json)")
        XCTAssertEqual(audio2.json["duration_ms"] as? Int, 500)
        XCTAssertEqual(audio2.json["requested_ms"] as? Int, 750)
        XCTAssertEqual(audio2.json["truncated"] as? Bool, true)
        XCTAssertEqual(audio2.json["range_duration_ms"] as? Int, 500)
        XCTAssertEqual(audio2.json["frames"] as? Int, 24000)
    }

    func testDiscardAfterSixtySecondsClearsPendingApproval() async throws {
        let (server, clock, _) = try makeServer()
        defer { server.stop() }
        let sid = server.beginSession(source: systemSource())
        feedSine(engine: server.engine, seconds: 1.0, startAt: 0)
        clock.now = 1.0
        let m = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 500])
        let r1 = m.json["range_id"] as? String ?? ""
        let pending = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": r1])
        XCTAssertEqual(errorCode(pending.json), "APPROVAL_PENDING")
        let capBefore = await httpCall(server: server, method: "GET", path: "/v1/capabilities")
        XCTAssertFalse(capBefore.json["pending_approval"] is NSNull)

        // Silence → stopped at t=1.0; then time passes past the 60 s retention window.
        feedSilence(engine: server.engine, seconds: 1.2, startAt: 1.0)
        clock.now = 62.5
        let stale = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": r1])
        XCTAssertEqual(stale.status, 410)
        XCTAssertEqual(errorCode(stale.json), "STALE_RANGE")

        // The stale pending approval was cancelled along with the discarded pass.
        let capAfter = await httpCall(server: server, method: "GET", path: "/v1/capabilities")
        XCTAssertTrue(capAfter.json["pending_approval"] is NSNull)
        let buffer = capAfter.json["buffer"] as? [String: Any] ?? [:]
        XCTAssertEqual(buffer["available_ms"] as? Int, 0)
        let resolve = await httpCall(server: server, method: "POST", path: "/v1/consent/respond", body: ["approval_id": "ap1", "decision": "allow"], extraHeaders: ["X-AuditoryLink-Consent-Key": server.consentKey])
        XCTAssertEqual(resolve.status, 404, "pending approval no longer exists after discard")
    }

    func testCooldownBoundaryWithInjectedPolicyClock() async throws {
        final class FakeDate { var now = Date(timeIntervalSince1970: 1_700_000_000) }
        let fake = FakeDate()
        let (server, clock, _) = try makeServer(ttl: 30, policyNow: { fake.now })
        defer { server.stop() }
        let sid = server.beginSession(source: systemSource())
        feedSine(engine: server.engine, seconds: 1.0, startAt: 0)
        clock.now = 1.0
        let measure = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 500])
        let rangeId = measure.json["range_id"] as? String ?? ""
        let pending = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": rangeId])
        XCTAssertEqual(errorCode(pending.json), "APPROVAL_PENDING")

        // Expire the window: first response is approval_expired and starts the cooldown.
        fake.now = fake.now.addingTimeInterval(31)
        let expired = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": rangeId])
        XCTAssertEqual(expired.status, 403)
        XCTAssertEqual(errorDetails(expired.json)["reason"] as? String, "approval_expired")

        // 30 s into the cooldown: still denied, retry_after_seconds counts down.
        fake.now = fake.now.addingTimeInterval(30)
        let cooled = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": rangeId])
        XCTAssertEqual(cooled.status, 403)
        XCTAssertEqual(errorDetails(cooled.json)["reason"] as? String, "approval_cooldown")
        XCTAssertEqual(errorDetails(cooled.json)["retry_after_seconds"] as? Int, 30)
        XCTAssertEqual(errorDetails(cooled.json)["previous_reason"] as? String, "approval_expired")

        // Exactly at the boundary a fresh window opens with a new approval_id.
        fake.now = fake.now.addingTimeInterval(30)
        let fresh = await httpCall(server: server, method: "POST", path: "/v1/audio", body: ["session_id": sid, "range_id": rangeId])
        XCTAssertEqual(fresh.status, 409)
        XCTAssertEqual(errorCode(fresh.json), "APPROVAL_PENDING")
        XCTAssertEqual(errorDetails(fresh.json)["approval_id"] as? String, "ap2")
        let cap = await httpCall(server: server, method: "GET", path: "/v1/capabilities")
        let audio = cap.json["audio"] as? [String: Any] ?? [:]
        XCTAssertTrue(audio["approval_cooldown"] is NSNull)
    }

    // MARK: v0.7 compare_ranges

    func testCompareRangesEndpointDeltaAndValidation() async throws {
        let (server, clock, _) = try makeServer()
        defer { server.stop() }
        let sid = server.beginSession(source: systemSource())
        // Range A: 1000 Hz, L 1.0 / R 0.5
        feedSine(engine: server.engine, seconds: 1.0, startAt: 0, frequency: 1000, leftAmp: 1.0, rightAmp: 0.5)
        clock.now = 1.0
        let measureA = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 1000])
        XCTAssertEqual(measureA.status, 200)
        let rangeA = measureA.json["range_id"] as? String ?? ""
        // Range B (same pass): 250 Hz, L 0.5 / R 0.5 — 6 dB quieter and balanced.
        feedSine(engine: server.engine, seconds: 1.0, startAt: 1.0, frequency: 250, leftAmp: 0.5, rightAmp: 0.5)
        clock.now = 2.0
        let measureB = await httpCall(server: server, method: "POST", path: "/v1/measure", body: ["session_id": sid, "duration_ms": 1000])
        XCTAssertEqual(measureB.status, 200)
        let rangeB = measureB.json["range_id"] as? String ?? ""

        let cmp = await httpCall(server: server, method: "POST", path: "/v1/compare", body: ["session_id": sid, "range_id_a": rangeA, "range_id_b": rangeB], requestId: "req-cmp")
        XCTAssertEqual(cmp.status, 200, "error: \(cmp.json)")
        let json = cmp.json
        XCTAssertEqual(json["version"] as? String, "0.10")
        XCTAssertEqual(json["request_id"] as? String, "req-cmp")
        XCTAssertEqual(json["session_id"] as? String, sid)
        XCTAssertEqual(json["requires_approval"] as? Bool, false)
        let ra = json["range_a"] as? [String: Any] ?? [:]
        let rb = json["range_b"] as? [String: Any] ?? [:]
        XCTAssertEqual(ra["range_id"] as? String, rangeA)
        XCTAssertEqual(rb["range_id"] as? String, rangeB)
        XCTAssertEqual(ra["duration_ms"] as? Int, 1000)
        XCTAssertNotNil(json["summary"] as? String)

        let loud = json["loudness"] as? [String: Any] ?? [:]
        let lufs = loud["integrated_lufs"] as? [String: Any] ?? [:]
        let aL = (lufs["a"] as? NSNumber)?.doubleValue ?? 99
        let bL = (lufs["b"] as? NSNumber)?.doubleValue ?? 99
        XCTAssertEqual(aL, -2.04, accuracy: 0.4)
        XCTAssertEqual(bL, -6.87, accuracy: 0.3)
        XCTAssertEqual((lufs["delta"] as? NSNumber)?.doubleValue ?? 99, bL - aL, accuracy: 0.01)

        let levels = json["levels"] as? [String: Any] ?? [:]
        let peak = levels["peak_dbfs_max"] as? [String: Any] ?? [:]
        XCTAssertEqual((peak["a"] as? NSNumber)?.doubleValue ?? 99, 0.0, accuracy: 0.2)
        XCTAssertEqual((peak["b"] as? NSNumber)?.doubleValue ?? 99, -6.02, accuracy: 0.2)
        XCTAssertEqual((peak["delta"] as? NSNumber)?.doubleValue ?? 99, -6.02, accuracy: 0.2)
        let headroom = levels["headroom_db"] as? [String: Any] ?? [:]
        XCTAssertEqual((headroom["delta"] as? NSNumber)?.doubleValue ?? 99, 6.02, accuracy: 0.2)

        let stereo = json["stereo"] as? [String: Any] ?? [:]
        let corr = stereo["phase_correlation"] as? [String: Any] ?? [:]
        XCTAssertEqual((corr["a"] as? NSNumber)?.doubleValue ?? 9, 1.0, accuracy: 0.01)
        XCTAssertEqual((corr["delta"] as? NSNumber)?.doubleValue ?? 99, 0.0, accuracy: 0.01)
        let bal = stereo["stereo_balance_db"] as? [String: Any] ?? [:]
        XCTAssertEqual((bal["a"] as? NSNumber)?.doubleValue ?? 99, 6.02, accuracy: 0.2)
        XCTAssertEqual((bal["b"] as? NSNumber)?.doubleValue ?? 99, 0.0, accuracy: 0.2)
        XCTAssertEqual((bal["delta"] as? NSNumber)?.doubleValue ?? 99, -6.02, accuracy: 0.2)

        let spectrum = json["spectrum"] as? [String: Any] ?? [:]
        let bands = spectrum["bands"] as? [[String: Any]] ?? []
        XCTAssertEqual(bands.count, 8)
        XCTAssertEqual(bands[3]["id"] as? String, "mid")
        let share = bands[3]["share_pct"] as? [String: Any] ?? [:]
        XCTAssertGreaterThan((share["a"] as? NSNumber)?.doubleValue ?? 0, 50.0)
        XCTAssertNotNil(share["delta"] as? NSNumber)
        let dom = spectrum["dominant_band"] as? [String: Any] ?? [:]
        XCTAssertEqual(dom["a"] as? String, "mid")
        XCTAssertEqual(dom["changed"] as? Bool, true)

        let flags = json["flags"] as? [String: Any] ?? [:]
        XCTAssertTrue((flags["a"] as? [String] ?? []).contains("clipping_detected"))
        XCTAssertFalse((flags["b"] as? [String] ?? []).contains("clipping_detected"))
        XCTAssertTrue((flags["removed"] as? [String] ?? []).contains("clipping_detected"))

        // v0.8: loudness guard + comparison flags + tone balance.
        let guardObj = json["loudness_guard"] as? [String: Any] ?? [:]
        XCTAssertEqual(guardObj["mismatch"] as? Bool, true)
        XCTAssertEqual((guardObj["threshold_lu"] as? NSNumber)?.doubleValue ?? 0, 1.5, accuracy: 0.0001)
        let cmpFlags = json["comparison_flags"] as? [String] ?? []
        XCTAssertTrue(cmpFlags.contains("loudness_mismatch"), "\(cmpFlags)")
        let cmpNotes = json["flag_notes"] as? [String: String] ?? [:]
        XCTAssertNotNil(cmpNotes["loudness_mismatch"])
        let toneBalance = json["tone_balance"] as? [String: Any] ?? [:]
        XCTAssertNotNil(toneBalance["low_share_pct"] as? [String: Any])
        XCTAssertNotNil(toneBalance["air_share_pct"] as? [String: Any])
        XCTAssertNil(json["target_convergence"])

        let auditEntries = server.audit.readEntries().filter { ($0["tool"] as? String) == "compare_ranges" }
        XCTAssertEqual(auditEntries.count, 1)
        XCTAssertEqual(auditEntries.first?["result"] as? String, "ok")

        // v0.10: target_genre adds target_convergence (A → B distance to the genre target).
        let targeted = await httpCall(server: server, method: "POST", path: "/v1/compare", body: ["session_id": sid, "range_id_a": rangeA, "range_id_b": rangeB, "target_genre": "R&B"])
        XCTAssertEqual(targeted.status, 200, "error: \(targeted.json)")
        let conv = targeted.json["target_convergence"] as? [String: Any] ?? [:]
        XCTAssertEqual(conv["genre"] as? String, "rnb")
        XCTAssertNotNil(conv["distance_a"] as? NSNumber)
        XCTAssertNotNil(conv["distance_b"] as? NSNumber)
        XCTAssertNotNil(conv["delta_distance"] as? NSNumber)
        XCTAssertNotNil(conv["converged"] as? Bool)
        XCTAssertNotNil(conv["improved_metrics"] as? [String])
        XCTAssertNotNil(conv["regressed_metrics"] as? [String])
        XCTAssertNotNil(conv["metric_distances"] as? [String: Any])
        XCTAssertTrue((conv["summary"] as? String ?? "").contains("target(rnb) convergence:"))
        XCTAssertTrue((targeted.json["summary"] as? String ?? "").contains("target(rnb) convergence:"))
        let badGenre = await httpCall(server: server, method: "POST", path: "/v1/compare", body: ["session_id": sid, "range_id_a": rangeA, "range_id_b": rangeB, "target_genre": "polka"])
        XCTAssertEqual(badGenre.status, 400)
        XCTAssertEqual(errorCode(badGenre.json), "BAD_REQUEST")
        let badType = await httpCall(server: server, method: "POST", path: "/v1/compare", body: ["session_id": sid, "range_id_a": rangeA, "range_id_b": rangeB, "target_genre": 42])
        XCTAssertEqual(badType.status, 400)
        XCTAssertEqual(errorCode(badType.json), "BAD_REQUEST")

        // Validation: missing/unknown/mismatched ranges.
        let missing = await httpCall(server: server, method: "POST", path: "/v1/compare", body: ["session_id": sid, "range_id_a": rangeA])
        XCTAssertEqual(missing.status, 400)
        XCTAssertEqual(errorCode(missing.json), "BAD_REQUEST")
        let missingA = await httpCall(server: server, method: "POST", path: "/v1/compare", body: ["session_id": sid, "range_id_b": rangeB])
        XCTAssertEqual(missingA.status, 400)
        let stale = await httpCall(server: server, method: "POST", path: "/v1/compare", body: ["session_id": sid, "range_id_a": rangeA, "range_id_b": "r999"])
        XCTAssertEqual(stale.status, 410)
        XCTAssertEqual(errorCode(stale.json), "STALE_RANGE")
        let other = await httpCall(server: server, method: "POST", path: "/v1/compare", body: ["session_id": sid, "range_id_a": rangeA, "range_id_b": rangeB], recipient: "bob")
        XCTAssertEqual(other.status, 410)
        XCTAssertEqual(errorCode(other.json), "STALE_RANGE")

        // Capabilities advertise compare_ranges.
        let cap = await httpCall(server: server, method: "GET", path: "/v1/capabilities")
        let comparison = cap.json["comparison"] as? [String: Any] ?? [:]
        XCTAssertEqual(comparison["supported"] as? Bool, true)
        XCTAssertEqual(comparison["tool"] as? String, "compare_ranges")
        XCTAssertEqual(comparison["requires_approval"] as? Bool, false)
        XCTAssertEqual(comparison["target_genre_arg"] as? String, "target_genre")
        XCTAssertEqual(comparison["target_genres"] as? [String], ["pop", "rock", "hip_hop", "rnb", "lofi", "jazz", "edm"])
        XCTAssertTrue((comparison["metrics"] as? [String] ?? []).contains("target_convergence"))
    }
}
