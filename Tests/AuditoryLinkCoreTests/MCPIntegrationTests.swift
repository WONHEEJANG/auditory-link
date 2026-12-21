import XCTest
@testable import AuditoryLinkCore

/// Line-buffered pipe to a spawned `auditory-link-mcp` child process.
final class MCPChildProcess {
    let process = Process()
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    private let lock = NSLock()
    private var buffer = Data()
    private let semaphore = DispatchSemaphore(value: 0)

    init(executable: URL, environment: [String: String]) {
        process.executableURL = executable
        process.environment = environment
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self = self, !data.isEmpty else { return }
            self.lock.lock()
            self.buffer.append(data)
            self.lock.unlock()
            self.semaphore.signal()
        }
    }

    func start() throws {
        try process.run()
    }

    func send(_ object: [String: Any]) {
        let line = alJSONString(object)
        stdinPipe.fileHandleForWriting.write(Data((line + "\n").utf8))
    }

    func readLine(timeout: TimeInterval = 30) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            lock.lock()
            if let idx = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer.subdata(in: buffer.startIndex..<idx)
                buffer.removeSubrange(buffer.startIndex...idx)
                lock.unlock()
                return String(data: lineData, encoding: .utf8)
            }
            lock.unlock()
            if process.isRunning == false && buffer.isEmpty {
                // give the reader one more moment
            }
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { return nil }
            _ = semaphore.wait(timeout: .now() + remaining)
        }
    }

    func stop() {
        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        try? stdinPipe.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
    }

    var stderrText: String {
        let data = stderrPipe.fileHandleForReading.availableData
        return String(data: data, encoding: .utf8) ?? ""
    }
}

func locateMCPBinary() -> URL? {
    if let override = ProcessInfo.processInfo.environment["AL_MCP_BIN"], FileManager.default.isExecutableFile(atPath: override) {
        return URL(fileURLWithPath: override)
    }
    let testBundleDir = Bundle(for: MCPChildProcess.self).bundleURL.deletingLastPathComponent()
    let candidates = [
        testBundleDir.appendingPathComponent("auditory-link-mcp"),
        testBundleDir.deletingLastPathComponent().appendingPathComponent("release/auditory-link-mcp"),
        testBundleDir.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("auditory-link-mcp"),
    ]
    for c in candidates where FileManager.default.isExecutableFile(atPath: c.path) {
        return c
    }
    return nil
}

final class MCPEngineUnitTests: XCTestCase {
    func testMissingEndpointGivesAppNotRunning() {
        let engine = MCPEngine(endpointURLProvider: { URL(fileURLWithPath: "/nonexistent/auditory-link/endpoint.json") }, recipientOverride: "unit")
        let line = engine.handleLine("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"get_capabilities\",\"arguments\":{}}}")
        XCTAssertNotNil(line)
        guard let data = line?.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let result = obj["result"] as? [String: Any] else {
            return XCTFail("bad response")
        }
        XCTAssertEqual(result["isError"] as? Bool, true)
        let sc = result["structuredContent"] as? [String: Any] ?? [:]
        XCTAssertEqual(sc["error_code"] as? String, "APP_NOT_RUNNING")
        XCTAssertEqual(sc["version"] as? String, "0.12")
    }

    func testUnknownMethodAndNotificationHandling() {
        let engine = MCPEngine(endpointURLProvider: { URL(fileURLWithPath: "/nonexistent/endpoint.json") }, recipientOverride: "unit")
        XCTAssertNil(engine.handleLine("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}"))
        let resp = engine.handleLine("{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"does/not/exist\"}")
        guard let data = resp?.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let error = obj["error"] as? [String: Any] else {
            return XCTFail("expected error response")
        }
        XCTAssertEqual(error["code"] as? Int, -32601)
    }

    func testInitializeNegotiatesProtocolVersion() {
        let engine = MCPEngine(endpointURLProvider: { URL(fileURLWithPath: "/nonexistent/endpoint.json") }, recipientOverride: "unit")
        let resp = engine.handleLine("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-06-18\",\"clientInfo\":{\"name\":\"claude-ai\",\"version\":\"1.0\"},\"capabilities\":{}}}")
        guard let data = resp?.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let result = obj["result"] as? [String: Any] else {
            return XCTFail("bad initialize response")
        }
        XCTAssertEqual(result["protocolVersion"] as? String, "2025-06-18")
        let serverInfo = result["serverInfo"] as? [String: Any] ?? [:]
        XCTAssertEqual(serverInfo["name"] as? String, "auditory-link")
        XCTAssertNotNil(result["instructions"] as? String)
        let toolsList = engine.handleLine("{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}")
        guard let tdata = toolsList?.data(using: .utf8), let tobj = try? JSONSerialization.jsonObject(with: tdata) as? [String: Any], let tresult = tobj["result"] as? [String: Any], let tools = tresult["tools"] as? [[String: Any]] else {
            return XCTFail("bad tools/list")
        }
        let names = Set(tools.compactMap { $0["name"] as? String })
        XCTAssertEqual(names, ["get_capabilities", "get_session", "get_track_detail", "get_midi_notes", "measure_range", "analyze_range", "compare_ranges", "get_audio", "get_spectrogram", "stop_and_clear"])
        let analyzeTool = tools.first { ($0["name"] as? String) == "analyze_range" }
        let analyzeProps = (analyzeTool?["inputSchema"] as? [String: Any])?["properties"] as? [String: Any] ?? [:]
        XCTAssertNotNil(analyzeProps["target_genre"], "v0.9 analyze_range exposes target_genre")
        let compareTool = tools.first { ($0["name"] as? String) == "compare_ranges" }
        let compareProps = (compareTool?["inputSchema"] as? [String: Any])?["properties"] as? [String: Any] ?? [:]
        XCTAssertNotNil(compareProps["target_genre"], "v0.10 compare_ranges exposes target_genre")
    }
}

final class MCPIntegrationTests: XCTestCase {
    func testStdioEndToEndWithSyntheticAudio() throws {
        guard let binary = locateMCPBinary() else {
            throw XCTSkip("auditory-link-mcp binary not built next to the test bundle")
        }
        let clock = FakeClock()
        let home = makeTempHome()
        let server = try AuditoryLinkServer(homeDirectory: home, clock: { clock.now })
        server.includeConsentKeyInEndpoint = true
        _ = try server.start()
        defer { server.stop() }

        let sid = server.beginSession(source: CaptureSourceInfo(kind: "test_wav", name: "sine.wav", processIdentifier: nil))
        feedSine(engine: server.engine, seconds: 2.0, startAt: 0)
        clock.now = 2.0

        let child = MCPChildProcess(executable: binary, environment: [
            "AUDITORY_LINK_ENDPOINT": EndpointStore.endpointURL(home: home).path,
            "AUDITORY_LINK_RECIPIENT": "mcp-test",
            "HOME": NSHomeDirectory()
        ])
        try child.start()
        defer { child.stop() }

        var nextId = 0
        func call(_ method: String, _ params: [String: Any]? = nil, expectResponse: Bool = true) -> [String: Any] {
            nextId += 1
            var msg: [String: Any] = ["jsonrpc": "2.0", "method": method]
            if expectResponse { msg["id"] = nextId }
            if let params = params { msg["params"] = params }
            child.send(msg)
            guard expectResponse else { return [:] }
            guard let line = child.readLine() else {
                XCTFail("timeout waiting for \(method); stderr: \(child.stderrText)")
                return [:]
            }
            guard let data = line.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                XCTFail("non-JSON line: \(line)")
                return [:]
            }
            return obj
        }

        func callTool(_ name: String, _ arguments: [String: Any] = [:]) -> (result: [String: Any], payload: [String: Any]) {
            let resp = call("tools/call", ["name": name, "arguments": arguments])
            let result = resp["result"] as? [String: Any] ?? [:]
            let content = result["content"] as? [[String: Any]] ?? []
            let text = content.first?["text"] as? String ?? "{}"
            var payload: [String: Any] = [:]
            if let textData = text.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: textData),
               let dict = obj as? [String: Any] {
                payload = dict
            }
            return (result, payload)
        }

        // initialize
        let initResp = call("initialize", ["protocolVersion": "2025-06-18", "clientInfo": ["name": "xctest-client", "version": "1.0"], "capabilities": [:]])
        let initResult = initResp["result"] as? [String: Any] ?? [:]
        XCTAssertEqual(initResult["protocolVersion"] as? String, "2025-06-18")
        // notification: no reply expected; ping must be the next reply
        _ = call("notifications/initialized", [:], expectResponse: false)
        let pingResp = call("ping")
        XCTAssertNotNil(pingResp["result"])

        // tools/list
        let listResp = call("tools/list")
        let tools = (listResp["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
        XCTAssertEqual(tools.count, 10)

        // get_capabilities
        let cap = callTool("get_capabilities")
        XCTAssertEqual(cap.result["isError"] as? Bool, false)
        XCTAssertEqual(cap.payload["version"] as? String, "0.12")
        XCTAssertEqual(cap.payload["state"] as? String, "capturing")
        let audioCap = cap.payload["audio"] as? [String: Any] ?? [:]
        XCTAssertEqual(audioCap["policy"] as? String, "approval_required")
        let bufferCap = cap.payload["buffer"] as? [String: Any] ?? [:]
        XCTAssertGreaterThanOrEqual(bufferCap["available_ms"] as? Int ?? 0, 1900)

        // get_session
        let session = callTool("get_session")
        XCTAssertEqual(session.payload["session_id"] as? String, sid)
        let tracks = session.payload["tracks"] as? [[String: Any]] ?? []
        XCTAssertEqual(tracks.first?["alias"] as? String, "Main Mix")
        XCTAssertEqual(tracks.first?["signal_available"] as? Bool, false)

        // measure_range
        let measure = callTool("measure_range", ["session_id": sid, "duration_ms": 500])
        XCTAssertEqual(measure.result["isError"] as? Bool, false)
        XCTAssertEqual(measure.payload["range_id"] as? String, "r1")
        let windows = measure.payload["windows"] as? [[String: Any]] ?? []
        XCTAssertEqual(windows.count, 2)
        let peak0 = windows[0]["peak_dbfs"] as? [Any] ?? []
        XCTAssertEqual((peak0[0] as? NSNumber)?.doubleValue ?? 99, 0.0, accuracy: 0.2)
        XCTAssertEqual((peak0[1] as? NSNumber)?.doubleValue ?? 99, -6.02, accuracy: 0.2)
        let rangeId = measure.payload["range_id"] as? String ?? ""

        // get_audio → APPROVAL_PENDING first
        let pending = callTool("get_audio", ["session_id": sid, "range_id": rangeId])
        XCTAssertEqual(pending.result["isError"] as? Bool, true)
        let pendingSc = pending.result["structuredContent"] as? [String: Any] ?? [:]
        XCTAssertEqual(pendingSc["error_code"] as? String, "APPROVAL_PENDING")
        let pendingDetails = pendingSc["details"] as? [String: Any] ?? [:]
        let approvalId = pendingDetails["approval_id"] as? String ?? ""
        XCTAssertEqual(approvalId, "ap1")

        // User allows once in the app (same code path as the consent window)
        if case .allowed = server.resolveConsent(approvalId: approvalId, decision: .allow) {} else { XCTFail("allow failed") }

        // get_audio again → MCP audio content
        let audio = callTool("get_audio", ["session_id": sid, "range_id": rangeId])
        XCTAssertEqual(audio.result["isError"] as? Bool, false, "\(audio.payload)")
        let audioContent = audio.result["content"] as? [[String: Any]] ?? []
        XCTAssertEqual(audioContent.count, 2)
        XCTAssertEqual(audioContent[0]["type"] as? String, "text")
        XCTAssertEqual(audioContent[1]["type"] as? String, "audio")
        XCTAssertEqual(audioContent[1]["mimeType"] as? String, "audio/wav")
        XCTAssertEqual(audio.payload["sample_rate_hz"] as? Int, 48000)
        XCTAssertEqual(audio.payload["channels"] as? [String], ["L", "R"])
        XCTAssertEqual(audio.payload["frames"] as? Int, 24000)
        XCTAssertEqual(audio.payload["duration_ms"] as? Int, 500)
        let wavData = Data(base64Encoded: audioContent[1]["data"] as? String ?? "")
        XCTAssertNotNil(wavData)
        let decoded = try WAVDecoder.decode(wavData ?? Data())
        XCTAssertEqual(decoded.frames, 24000)
        XCTAssertEqual(decoded.sampleRate, 48000)
        XCTAssertEqual(decoded.channels, 2)
        let peakL = decoded.left.map { abs($0) }.max() ?? 0
        let peakR = decoded.right.map { abs($0) }.max() ?? 0
        XCTAssertEqual(Double(peakR) / Double(peakL), 0.5, accuracy: 0.01)

        // get_spectrogram → MCP image content
        let spec = callTool("get_spectrogram", ["session_id": sid, "range_id": rangeId])
        XCTAssertEqual(spec.result["isError"] as? Bool, false)
        let specContent = spec.result["content"] as? [[String: Any]] ?? []
        XCTAssertEqual(specContent.count, 2)
        XCTAssertEqual(specContent[1]["type"] as? String, "image")
        XCTAssertEqual(specContent[1]["mimeType"] as? String, "image/png")
        let pngData = Data(base64Encoded: specContent[1]["data"] as? String ?? "")
        XCTAssertEqual(pngDimensions(pngData ?? Data())?.width, 1024)
        XCTAssertEqual(pngDimensions(pngData ?? Data())?.height, 256)

        // v0.6 analyze_range → derived mix diagnostics, no approval needed
        let analysis = callTool("analyze_range", ["session_id": sid, "range_id": rangeId])
        XCTAssertEqual(analysis.result["isError"] as? Bool, false, "\(analysis.payload)")
        XCTAssertEqual(analysis.payload["version"] as? String, "0.12")
        XCTAssertEqual(analysis.payload["range_id"] as? String, rangeId)
        XCTAssertEqual(analysis.payload["requires_approval"] as? Bool, false)
        let aLevels = analysis.payload["levels"] as? [String: Any] ?? [:]
        let aPeak = aLevels["peak_dbfs"] as? [String: Any] ?? [:]
        XCTAssertEqual((aPeak["L"] as? NSNumber)?.doubleValue ?? 99, 0.0, accuracy: 0.2)
        XCTAssertEqual((aPeak["R"] as? NSNumber)?.doubleValue ?? 99, -6.02, accuracy: 0.2)
        let aStereo = analysis.payload["stereo"] as? [String: Any] ?? [:]
        XCTAssertEqual((aStereo["phase_correlation"] as? NSNumber)?.doubleValue ?? 9, 1.0, accuracy: 0.01)
        let aLoud = analysis.payload["loudness"] as? [String: Any] ?? [:]
        XCTAssertEqual((aLoud["integrated_lufs"] as? NSNumber)?.doubleValue ?? 99, -2.04, accuracy: 0.3)
        let aSpectrum = analysis.payload["spectrum"] as? [String: Any] ?? [:]
        XCTAssertEqual(aSpectrum["dominant_band"] as? String, "mid")
        let aFlags = analysis.payload["flags"] as? [String] ?? []
        XCTAssertTrue(aFlags.contains("clipping_detected") || aFlags.contains("low_headroom"))

        // analyze_range argument validation
        let analyzeBad = callTool("analyze_range", ["session_id": sid])
        XCTAssertEqual(analyzeBad.result["isError"] as? Bool, true)
        XCTAssertEqual((analyzeBad.result["structuredContent"] as? [String: Any])?["error_code"] as? String, "BAD_REQUEST")

        // v0.9: target_genre returns deterministic target_comparison; unknown genre -> BAD_REQUEST.
        let targeted = callTool("analyze_range", ["session_id": sid, "range_id": rangeId, "target_genre": "pop"])
        XCTAssertEqual(targeted.result["isError"] as? Bool, false, "\(targeted.payload)")
        let tc = targeted.payload["target_comparison"] as? [String: Any] ?? [:]
        XCTAssertEqual(tc["genre"] as? String, "pop")
        XCTAssertEqual(tc["matched"] as? Bool, false)
        let tcMetrics = tc["metrics"] as? [String: Any] ?? [:]
        XCTAssertEqual((tcMetrics["mid_share_pct"] as? [String: Any])?["status"] as? String, "above")
        let tcHints = tc["actionable_hints"] as? [String] ?? []
        XCTAssertFalse(tcHints.isEmpty)
        XCTAssertTrue(tcHints.contains { $0.contains("중역 mid(500–2000 Hz) share") }, "\(tcHints)")
        XCTAssertTrue((targeted.payload["summary"] as? String ?? "").contains("target(pop):"))
        let badGenre = callTool("analyze_range", ["session_id": sid, "range_id": rangeId, "target_genre": "polka"])
        XCTAssertEqual(badGenre.result["isError"] as? Bool, true)
        XCTAssertEqual((badGenre.result["structuredContent"] as? [String: Any])?["error_code"] as? String, "BAD_REQUEST")

        // v0.7 compare_ranges (same range as A and B → zero delta, no approval)
        let compare = callTool("compare_ranges", ["session_id": sid, "range_id_a": rangeId, "range_id_b": rangeId])
        XCTAssertEqual(compare.result["isError"] as? Bool, false, "\(compare.payload)")
        XCTAssertEqual(compare.payload["version"] as? String, "0.12")
        XCTAssertEqual(compare.payload["requires_approval"] as? Bool, false)
        let cmpLoud = compare.payload["loudness"] as? [String: Any] ?? [:]
        let cmpLufs = cmpLoud["integrated_lufs"] as? [String: Any] ?? [:]
        XCTAssertEqual((cmpLufs["a"] as? NSNumber)?.doubleValue ?? 99, -2.04, accuracy: 0.3)
        XCTAssertEqual((cmpLufs["delta"] as? NSNumber)?.doubleValue ?? 99, 0.0, accuracy: 0.01)
        let cmpSpectrum = compare.payload["spectrum"] as? [String: Any] ?? [:]
        XCTAssertEqual((cmpSpectrum["bands"] as? [[String: Any]])?.count, 8)
        XCTAssertNotNil(compare.payload["comparison_flags"] as? [String])
        XCTAssertNotNil(compare.payload["loudness_guard"] as? [String: Any])
        XCTAssertNil(compare.payload["target_convergence"])
        // v0.10: compare_ranges target_genre → target_convergence (same range: zero delta, not yet converged).
        let compareTargeted = callTool("compare_ranges", ["session_id": sid, "range_id_a": rangeId, "range_id_b": rangeId, "target_genre": "pop"])
        XCTAssertEqual(compareTargeted.result["isError"] as? Bool, false, "\(compareTargeted.payload)")
        let conv = compareTargeted.payload["target_convergence"] as? [String: Any] ?? [:]
        XCTAssertEqual(conv["genre"] as? String, "pop")
        XCTAssertEqual((conv["delta_distance"] as? NSNumber)?.doubleValue ?? 9, 0.0, accuracy: 0.0001)
        XCTAssertEqual(conv["converged"] as? Bool, false)
        XCTAssertEqual((conv["improved_metrics"] as? [String])?.isEmpty, true)
        XCTAssertEqual((conv["regressed_metrics"] as? [String])?.isEmpty, true)
        XCTAssertTrue((conv["summary"] as? String ?? "").contains("target(pop) convergence:"))
        XCTAssertTrue((compareTargeted.payload["summary"] as? String ?? "").contains("target(pop) convergence:"))
        let compareBadGenre = callTool("compare_ranges", ["session_id": sid, "range_id_a": rangeId, "range_id_b": rangeId, "target_genre": "polka"])
        XCTAssertEqual(compareBadGenre.result["isError"] as? Bool, true)
        XCTAssertEqual((compareBadGenre.result["structuredContent"] as? [String: Any])?["error_code"] as? String, "BAD_REQUEST")
        let compareBad = callTool("compare_ranges", ["session_id": sid, "range_id_a": rangeId])
        XCTAssertEqual(compareBad.result["isError"] as? Bool, true)
        XCTAssertEqual((compareBad.result["structuredContent"] as? [String: Any])?["error_code"] as? String, "BAD_REQUEST")

        // single use: second get_audio asks again
        let again = callTool("get_audio", ["session_id": sid, "range_id": rangeId])
        XCTAssertEqual(again.result["isError"] as? Bool, true)
        XCTAssertEqual((again.result["structuredContent"] as? [String: Any])?["error_code"] as? String, "APPROVAL_PENDING")

        // v0.4 DAW tools without a connected adapter -> UNSUPPORTED
        let noDawTrack = callTool("get_track_detail", ["track_index": 1])
        XCTAssertEqual(noDawTrack.result["isError"] as? Bool, true)
        XCTAssertEqual((noDawTrack.result["structuredContent"] as? [String: Any])?["error_code"] as? String, "UNSUPPORTED")
        let noDawMidi = callTool("get_midi_notes", ["track_index": 1])
        XCTAssertEqual(noDawMidi.result["isError"] as? Bool, true)
        XCTAssertEqual((noDawMidi.result["structuredContent"] as? [String: Any])?["error_code"] as? String, "UNSUPPORTED")
        let sessNoDaw = callTool("get_session", [:])
        XCTAssertEqual(sessNoDaw.payload["detail"] as? String, "summary")
        XCTAssertTrue(sessNoDaw.payload["daw"] is NSNull)

        // unknown tool
        let unknownTool = callTool("drop_the_bass", [:])
        XCTAssertEqual(unknownTool.result["isError"] as? Bool, true)
        XCTAssertEqual((unknownTool.result["structuredContent"] as? [String: Any])?["error_code"] as? String, "UNSUPPORTED")

        // stop_and_clear
        let stop = callTool("stop_and_clear")
        XCTAssertEqual(stop.result["isError"] as? Bool, false)
        XCTAssertEqual(stop.payload["stopped"] as? Bool, true)
        XCTAssertEqual(stop.payload["cleared"] as? Bool, true)

        let capAfter = callTool("get_capabilities")
        XCTAssertEqual(capAfter.payload["state"] as? String, "stopped")
        let measureAfter = callTool("measure_range", ["session_id": sid, "duration_ms": 250])
        XCTAssertEqual(measureAfter.result["isError"] as? Bool, true)
        let afterSc = measureAfter.result["structuredContent"] as? [String: Any] ?? [:]
        XCTAssertEqual(afterSc["error_code"] as? String, "NO_SIGNAL")

        let specAfter = callTool("get_spectrogram", ["session_id": sid, "range_id": rangeId])
        XCTAssertEqual(specAfter.result["isError"] as? Bool, true)
        XCTAssertEqual((specAfter.result["structuredContent"] as? [String: Any])?["error_code"] as? String, "STALE_RANGE")
    }
}
