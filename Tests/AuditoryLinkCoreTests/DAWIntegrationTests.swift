import XCTest
@testable import AuditoryLinkCore

final class DAWServerIntegrationTests: XCTestCase {
    private func makeDAWServer(projectPath: String?, configure: ((inout DAWConfig) -> Void)? = nil) throws -> (server: AuditoryLinkServer, clock: FakeClock, home: URL) {
        let clock = FakeClock()
        let home = makeTempHome()
        var cfg = DAWConfig()
        cfg.projectPath = projectPath
        configure?(&cfg)
        let manager = DAWManager(
            config: cfg,
            homeDirectory: home,
            httpTransport: FakeDAWHTTPTransport(),
            oscTransport: FakeOSCTransport(),
            logicDetector: FakeLogicDetector(),
            proToolsDetector: FakeProToolsDetector()
        )
        let server = try AuditoryLinkServer(homeDirectory: home, clock: { clock.now }, dawManager: manager)
        server.includeConsentKeyInEndpoint = true
        _ = try server.start()
        return (server, clock, home)
    }

    private func systemSource() -> CaptureSourceInfo {
        return CaptureSourceInfo(kind: "system_output", name: "System Output", processIdentifier: nil)
    }

    private func writeRPPFixture() -> URL {
        return writeTempFileText(reaperFixtureText, name: "integration_song.rpp")
    }

    func testCapabilitiesReportConnectedAdapterAndSupportedData() async throws {
        let rpp = writeRPPFixture()
        let (server, _, _) = try makeDAWServer(projectPath: rpp.path)
        defer { server.stop() }

        let cap = await httpCall(server: server, method: "GET", path: "/v1/capabilities")
        XCTAssertEqual(cap.status, 200)
        let adapter = cap.json["session_adapter"] as? [String: Any] ?? [:]
        XCTAssertEqual(adapter["daw"] as? String, "reaper")
        XCTAssertEqual(adapter["daw_session_supported"] as? Bool, true)
        XCTAssertEqual(adapter["rich_session_supported"] as? Bool, true)
        XCTAssertEqual(adapter["per_track_signal"] as? Bool, false)
        XCTAssertEqual(adapter["track_aliases_only"] as? Bool, false)
        XCTAssertEqual(adapter["active_adapter"] as? String, "reaper")
        let connected = adapter["connected_adapter"] as? [String: Any] ?? [:]
        XCTAssertEqual(connected["id"] as? String, "reaper")
        XCTAssertEqual(connected["connected"] as? Bool, true)
        XCTAssertEqual(connected["source"] as? String, "project_file")
        XCTAssertEqual(connected["live"] as? Bool, false)
        let adapters = adapter["adapters"] as? [[String: Any]] ?? []
        XCTAssertEqual(adapters.count, 4)
        let reaper = adapters.first { ($0["id"] as? String) == "reaper" }
        XCTAssertEqual(reaper?["connected"] as? Bool, true)
        XCTAssertEqual(adapters.filter { ($0["connected"] as? Bool) == true }.count, 1)
        let supported = adapter["supported_data"] as? [String] ?? []
        for item in ["session_globals", "tempo", "time_signature", "sample_rate", "playhead", "selection", "loop", "markers", "master_bus", "tracks", "track_routing", "plugins", "plugin_parameters", "sends", "clips", "midi_notes", "automation", "live_transport"] {
            XCTAssertTrue(supported.contains(item), "supported_data missing \(item)")
        }
        let detailTools = adapter["detail_tools"] as? [String] ?? []
        XCTAssertEqual(Set(detailTools), ["get_session", "get_track_detail", "get_midi_notes"])
        XCTAssertEqual(adapter["live"] as? Bool, false)
    }

    func testSessionSummaryFullAndTrackFilter() async throws {
        let rpp = writeRPPFixture()
        let (server, _, _) = try makeDAWServer(projectPath: rpp.path)
        defer { server.stop() }

        // GET /v1/session → summary
        let summary = await httpCall(server: server, method: "GET", path: "/v1/session")
        XCTAssertEqual(summary.status, 200)
        XCTAssertEqual(summary.json["version"] as? String, "0.11")
        XCTAssertEqual(summary.json["detail"] as? String, "summary")
        let daw = summary.json["daw"] as? [String: Any] ?? [:]
        XCTAssertEqual(daw["adapter"] as? String, "reaper")
        XCTAssertEqual(daw["daw_name"] as? String, "REAPER")
        XCTAssertEqual(daw["daw_version"] as? String, "7.16/macOS-arm64")
        XCTAssertEqual(daw["project_name"] as? String, "Test Song")
        XCTAssertEqual(daw["project_path"] as? String, rpp.path)
        XCTAssertEqual(daw["format"] as? String, "rpp")
        XCTAssertEqual(daw["tempo_bpm"] as? Double, 120.0)
        let ts = daw["time_signature"] as? [String: Any] ?? [:]
        XCTAssertEqual(ts["numerator"] as? Int, 4)
        XCTAssertEqual(ts["denominator"] as? Int, 4)
        XCTAssertEqual(daw["sample_rate_hz"] as? Double, 48000.0)
        let playhead = daw["playhead"] as? [String: Any] ?? [:]
        XCTAssertEqual(playhead["seconds"] as? Double, 42.5)
        let selection = daw["selection"] as? [String: Any] ?? [:]
        XCTAssertEqual(selection["start_seconds"] as? Double, 10.0)
        XCTAssertEqual(selection["end_seconds"] as? Double, 20.0)
        let loop = daw["loop"] as? [String: Any] ?? [:]
        XCTAssertEqual(loop["enabled"] as? Bool, true)
        XCTAssertEqual(loop["start_seconds"] as? Double, 10.0)
        XCTAssertEqual((daw["markers"] as? [[String: Any]])?.count, 2)
        let master = daw["master"] as? [String: Any] ?? [:]
        XCTAssertEqual(master["type"] as? String, "master")
        XCTAssertEqual(master["volume_db"] as? Double, -6.02)
        XCTAssertEqual((master["plugins"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual((master["plugins"] as? [[String: Any]])?.first?["name"] as? String, "Master Limiter")
        XCTAssertEqual(daw["track_count"] as? Int, 4)
        XCTAssertEqual(daw["returned_track_count"] as? Int, 4)

        let tracks = summary.json["tracks"] as? [[String: Any]] ?? []
        XCTAssertEqual(tracks.count, 4)
        let lead = tracks[0]
        XCTAssertEqual(lead["id"] as? String, "11111111-1111-1111-1111-111111111111")
        XCTAssertEqual(lead["index"] as? Int, 1)
        XCTAssertEqual(lead["name"] as? String, "Lead Vocal")
        XCTAssertEqual(lead["alias"] as? String, "Audio 1")
        XCTAssertEqual(lead["type"] as? String, "audio")
        XCTAssertEqual(lead["soloed"] as? Bool, true)
        XCTAssertEqual(lead["armed"] as? Bool, true)
        XCTAssertEqual(lead["volume_db"] as? Double, -6.02)
        XCTAssertEqual(lead["pan"] as? Double, -0.2)
        XCTAssertEqual(lead["color"] as? String, "#8c61ff")
        XCTAssertEqual(lead["input_routing"] as? String, "stereo 1/2")
        XCTAssertEqual(lead["output_routing"] as? String, "master")
        XCTAssertEqual(lead["plugin_names"] as? [String], ["bx_digital V3", "Pro-Q 4", "Volume Tool"])
        XCTAssertEqual(lead["plugin_count"] as? Int, 3)
        XCTAssertEqual(lead["send_count"] as? Int, 2)
        XCTAssertEqual(lead["clip_count"] as? Int, 2)
        XCTAssertEqual(lead["automation_lane_count"] as? Int, 3)
        XCTAssertNil(lead["plugins"], "summary must not include full plugin chain")
        let leadClips = lead["clips"] as? [[String: Any]] ?? []
        XCTAssertEqual(leadClips.count, 2)
        XCTAssertEqual(leadClips[0]["name"] as? String, "Lead Vocal Take")
        XCTAssertEqual(leadClips[0]["start_beats"] as? Double, 0.0)
        XCTAssertEqual(leadClips[0]["length_beats"] as? Double, 8.0)
        XCTAssertEqual(tracks[2]["name"] as? String, "Bass Synth")
        XCTAssertEqual(tracks[2]["type"] as? String, "instrument")
        XCTAssertEqual(tracks[2]["midi_note_count"] as? Int, 3)
        XCTAssertEqual(tracks[3]["type"] as? String, "bus")

        // POST /v1/session detail=full + track_ids filter
        let full = await httpCall(server: server, method: "POST", path: "/v1/session", body: [
            "detail": "full",
            "track_ids": ["11111111-1111-1111-1111-111111111111"]
        ])
        XCTAssertEqual(full.status, 200)
        XCTAssertEqual(full.json["detail"] as? String, "full")
        XCTAssertEqual(full.json["track_count"] as? Int, 1)
        let fullTracks = full.json["tracks"] as? [[String: Any]] ?? []
        XCTAssertEqual(fullTracks.count, 1)
        let fullLead = fullTracks[0]
        XCTAssertEqual(fullLead["name"] as? String, "Lead Vocal")
        let plugins = fullLead["plugins"] as? [[String: Any]] ?? []
        XCTAssertEqual(plugins.count, 3)
        XCTAssertEqual(plugins[0]["name"] as? String, "bx_digital V3")
        XCTAssertEqual(plugins[0]["manufacturer"] as? String, "Plugin Alliance")
        XCTAssertEqual(plugins[0]["format"] as? String, "VST3")
        XCTAssertEqual(plugins[0]["bypassed"] as? Bool, true)
        XCTAssertEqual(plugins[1]["preset_name"] as? String, "Program 1")
        let gainParams = plugins[1]["parameters"] as? [[String: Any]] ?? []
        let gain = gainParams.first { ($0["name"] as? String) == "Gain" }
        XCTAssertEqual(gain?["min"] as? Double, 0.0)
        XCTAssertEqual(gain?["max"] as? Double, 24.0)
        XCTAssertEqual(gain?["default"] as? Double, 12.0)
        XCTAssertEqual(plugins[2]["format"] as? String, "JS")
        let sends = fullLead["sends"] as? [[String: Any]] ?? []
        XCTAssertEqual(sends.count, 2)
        XCTAssertEqual(sends[0]["destination"] as? String, "Drums")
        XCTAssertEqual(sends[0]["pre_fader"] as? Bool, false)
        XCTAssertEqual(sends[0]["level_db"] as? Double, -6.02)
        XCTAssertEqual(sends[1]["destination"] as? String, "FX Bus")
        let clips = fullLead["clips"] as? [[String: Any]] ?? []
        XCTAssertEqual(clips.count, 2)
        XCTAssertEqual(clips[0]["source_file"] as? String, "Audio/vocals.wav")
        XCTAssertEqual(clips[0]["type"] as? String, "audio")
        let automation = fullLead["automation"] as? [[String: Any]] ?? []
        XCTAssertEqual(automation.count, 3)
        let gainLane = automation.first { ($0["name"] as? String) == "Pro-Q 4: Gain" }
        XCTAssertEqual(gainLane?["point_count"] as? Int, 2)
        XCTAssertEqual(gainLane?["min"] as? Double, 6.0)
        XCTAssertEqual(gainLane?["max"] as? Double, 12.0)
        XCTAssertNil(gainLane?["points"], "session detail=full omits automation points; get_track_detail returns them")

        // Filter by name / numeric index / unknown
        let byName = await httpCall(server: server, method: "POST", path: "/v1/session", body: ["track_ids": ["drums"]])
        XCTAssertEqual(byName.status, 200)
        XCTAssertEqual(byName.json["track_count"] as? Int, 1)
        XCTAssertEqual((byName.json["tracks"] as? [[String: Any]])?.first?["name"] as? String, "Drums")
        let byIndex = await httpCall(server: server, method: "POST", path: "/v1/session", body: ["track_ids": ["3"]])
        XCTAssertEqual((byIndex.json["tracks"] as? [[String: Any]])?.first?["name"] as? String, "Bass Synth")
        let none = await httpCall(server: server, method: "POST", path: "/v1/session", body: ["track_ids": ["does-not-exist"]])
        XCTAssertEqual(none.status, 200)
        XCTAssertEqual(none.json["track_count"] as? Int, 0)

        // Invalid detail
        let badDetail = await httpCall(server: server, method: "POST", path: "/v1/session", body: ["detail": "weird"])
        XCTAssertEqual(badDetail.status, 400)
        XCTAssertEqual(errorCode(badDetail.json), "BAD_REQUEST")
    }

    func testTrackDetailEndpoint() async throws {
        let rpp = writeRPPFixture()
        let (server, _, _) = try makeDAWServer(projectPath: rpp.path)
        defer { server.stop() }

        let bass = await httpCall(server: server, method: "POST", path: "/v1/track", body: [
            "track_index": 3,
            "include_notes": true,
            "note_limit": 2,
            "max_automation_points": 5
        ])
        XCTAssertEqual(bass.status, 200)
        XCTAssertEqual(bass.json["adapter"] as? String, "reaper")
        let bassTrack = bass.json["track"] as? [String: Any] ?? [:]
        XCTAssertEqual(bassTrack["name"] as? String, "Bass Synth")
        XCTAssertEqual(bassTrack["type"] as? String, "instrument")
        let bassPlugins = bassTrack["plugins"] as? [[String: Any]] ?? []
        XCTAssertEqual(bassPlugins.first?["name"] as? String, "AUSampler")
        XCTAssertEqual(bassPlugins.first?["format"] as? String, "AU")
        XCTAssertEqual(bassPlugins.first?["manufacturer"] as? String, "Apple")
        let bassClips = bassTrack["clips"] as? [[String: Any]] ?? []
        XCTAssertEqual(bassClips.count, 1)
        XCTAssertEqual(bassClips.first?["type"] as? String, "midi")
        XCTAssertEqual(bassClips.first?["note_count"] as? Int, 3)
        XCTAssertNil(bassClips.first?["notes"], "clip JSON never embeds raw notes")
        XCTAssertEqual(bassTrack["notes_columns"] as? [String], ["pitch", "velocity", "startBeat", "durationBeats", "channel"])
        let notes = bassTrack["notes"] as? [[Any]] ?? []
        XCTAssertEqual(notes.count, 2)
        XCTAssertEqual(notes[0][0] as? Int, 36)
        XCTAssertEqual(notes[1][0] as? Int, 48)
        XCTAssertEqual(bassTrack["notes_returned"] as? Int, 2)
        XCTAssertEqual(bassTrack["notes_has_more"] as? Bool, true)
        XCTAssertEqual(bassTrack["notes_next_offset"] as? Int, 2)

        // Automation points are included with max_automation_points cap
        let lead = await httpCall(server: server, method: "POST", path: "/v1/track", body: [
            "track_id": "11111111-1111-1111-1111-111111111111",
            "max_automation_points": 1
        ])
        XCTAssertEqual(lead.status, 200)
        let leadTrack = lead.json["track"] as? [String: Any] ?? [:]
        let lanes = leadTrack["automation"] as? [[String: Any]] ?? []
        XCTAssertEqual(lanes.count, 3)
        let volumeLane = lanes.first { ($0["name"] as? String) == "volume" }
        XCTAssertEqual((volumeLane?["points"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual(volumeLane?["points_truncated"] as? Bool, true)
        XCTAssertEqual(volumeLane?["point_count"] as? Int, 2)

        // By track name is case-insensitive
        let byName = await httpCall(server: server, method: "POST", path: "/v1/track", body: ["track_name": "lead vocal"])
        XCTAssertEqual(byName.status, 200)
        XCTAssertEqual((byName.json["track"] as? [String: Any])?["id"] as? String, "11111111-1111-1111-1111-111111111111")

        // Errors
        let missingId = await httpCall(server: server, method: "POST", path: "/v1/track", body: [:])
        XCTAssertEqual(missingId.status, 400)
        XCTAssertEqual(errorCode(missingId.json), "BAD_REQUEST")
        let notFound = await httpCall(server: server, method: "POST", path: "/v1/track", body: ["track_index": 99])
        XCTAssertEqual(notFound.status, 404)
        XCTAssertEqual(errorCode(notFound.json), "NOT_FOUND")
        let details = errorDetails(notFound.json)
        XCTAssertEqual((details["available_tracks"] as? [Any])?.count, 4)

        // Audit log records the new detail tools (metadata only)
        let audit = server.audit.readEntries()
        XCTAssertTrue(audit.contains { ($0["tool"] as? String) == "get_track_detail" && ($0["result"] as? String) == "ok" })
    }

    func testMIDINotesEndpoint() async throws {
        let rpp = writeRPPFixture()
        let (server, _, _) = try makeDAWServer(projectPath: rpp.path)
        defer { server.stop() }

        let all = await httpCall(server: server, method: "POST", path: "/v1/midi", body: ["track_index": 3])
        XCTAssertEqual(all.status, 200)
        XCTAssertEqual(all.json["total_notes"] as? Int, 3)
        XCTAssertEqual(all.json["matched_notes"] as? Int, 3)
        XCTAssertEqual(all.json["returned"] as? Int, 3)
        XCTAssertEqual(all.json["has_more"] as? Bool, false)
        XCTAssertEqual(all.json["columns"] as? [String], ["pitch", "velocity", "startBeat", "durationBeats", "channel"])
        let notes = all.json["notes"] as? [[Any]] ?? []
        XCTAssertEqual(notes.count, 3)
        XCTAssertEqual(notes[0][0] as? Int, 36)
        XCTAssertEqual(notes[0][1] as? Int, 100)
        XCTAssertEqual((notes[0][2] as? Double) ?? -1, 4.0, accuracy: 0.0001)
        XCTAssertEqual((notes[0][3] as? Double) ?? -1, 1.0, accuracy: 0.0001)
        XCTAssertEqual(notes[0][4] as? Int, 1)
        XCTAssertEqual(notes[1][0] as? Int, 48)
        XCTAssertEqual((notes[1][2] as? Double) ?? -1, 5.5, accuracy: 0.0001)
        XCTAssertEqual(notes[1][4] as? Int, 2)
        XCTAssertEqual(notes[2][0] as? Int, 28)
        XCTAssertEqual((notes[2][2] as? Double) ?? -1, 6.5, accuracy: 0.0001)
        XCTAssertEqual((notes[2][3] as? Double) ?? -1, 0.5, accuracy: 0.0001)
        XCTAssertEqual(notes[2][4] as? Int, 1)

        // Paging
        let p1 = await httpCall(server: server, method: "POST", path: "/v1/midi", body: ["track_index": 3, "limit": 1])
        XCTAssertEqual(p1.json["returned"] as? Int, 1)
        XCTAssertEqual(p1.json["has_more"] as? Bool, true)
        XCTAssertEqual(p1.json["next_offset"] as? Int, 1)
        let p2 = await httpCall(server: server, method: "POST", path: "/v1/midi", body: ["track_index": 3, "offset": 2])
        XCTAssertEqual(p2.json["returned"] as? Int, 1)
        XCTAssertEqual(p2.json["has_more"] as? Bool, false)
        XCTAssertEqual((p2.json["notes"] as? [[Any]])?.first?[0] as? Int, 28)

        // Beat range and clip filters
        let fromBeat = await httpCall(server: server, method: "POST", path: "/v1/midi", body: ["track_index": 3, "start_beat": 5.5])
        XCTAssertEqual(fromBeat.json["matched_notes"] as? Int, 2)
        XCTAssertEqual((fromBeat.json["notes"] as? [[Any]])?.map { $0[0] as? Int ?? -1 }, [48, 28])
        let toBeat = await httpCall(server: server, method: "POST", path: "/v1/midi", body: ["track_index": 3, "end_beat": 5.6])
        XCTAssertEqual(toBeat.json["matched_notes"] as? Int, 2)
        XCTAssertEqual((toBeat.json["notes"] as? [[Any]])?.map { $0[0] as? Int ?? -1 }, [36, 48])
        let byClip = await httpCall(server: server, method: "POST", path: "/v1/midi", body: ["track_index": 3, "clip_id": "44444444-4444-4444-4444-444444444444"])
        XCTAssertEqual(byClip.json["matched_notes"] as? Int, 3)
        let unknownClip = await httpCall(server: server, method: "POST", path: "/v1/midi", body: ["track_index": 3, "clip_id": "nope"])
        XCTAssertEqual(unknownClip.json["matched_notes"] as? Int, 0)
        let audioTrack = await httpCall(server: server, method: "POST", path: "/v1/midi", body: ["track_index": 1])
        XCTAssertEqual(audioTrack.status, 200)
        XCTAssertEqual(audioTrack.json["total_notes"] as? Int, 0)
        XCTAssertEqual((audioTrack.json["notes"] as? [Any])?.count, 0)

        // Errors
        let missingId = await httpCall(server: server, method: "POST", path: "/v1/midi", body: [:])
        XCTAssertEqual(missingId.status, 400)
        XCTAssertEqual(errorCode(missingId.json), "BAD_REQUEST")
        let notFound = await httpCall(server: server, method: "POST", path: "/v1/midi", body: ["track_index": 42])
        XCTAssertEqual(notFound.status, 404)
        XCTAssertEqual(errorCode(notFound.json), "NOT_FOUND")
        let audit = server.audit.readEntries()
        XCTAssertTrue(audit.contains { ($0["tool"] as? String) == "get_midi_notes" && ($0["result"] as? String) == "ok" })
    }

    func testDAWToolsWithoutAdapterReturnUnsupported() async throws {
        let (server, _, _) = try makeDAWServer(projectPath: nil)
        defer { server.stop() }

        let cap = await httpCall(server: server, method: "GET", path: "/v1/capabilities")
        let adapter = cap.json["session_adapter"] as? [String: Any] ?? [:]
        XCTAssertEqual(adapter["daw_session_supported"] as? Bool, false)
        XCTAssertEqual(adapter["daw"] as? String, "none")
        XCTAssertEqual(adapter["track_aliases_only"] as? Bool, true)

        let sess = await httpCall(server: server, method: "GET", path: "/v1/session")
        XCTAssertTrue(sess.json["daw"] is NSNull)
        let tracks = sess.json["tracks"] as? [[String: Any]] ?? []
        XCTAssertEqual(tracks.count, 1)
        XCTAssertEqual(tracks[0]["alias"] as? String, "Main Mix")
        XCTAssertEqual(tracks[0]["signal_available"] as? Bool, false)

        let track = await httpCall(server: server, method: "POST", path: "/v1/track", body: ["track_index": 1])
        XCTAssertEqual(track.status, 422)
        XCTAssertEqual(errorCode(track.json), "UNSUPPORTED")
        XCTAssertEqual(errorDetails(track.json)["reason"] as? String, "no_daw_adapter")
        let midi = await httpCall(server: server, method: "POST", path: "/v1/midi", body: ["track_index": 1])
        XCTAssertEqual(midi.status, 422)
        XCTAssertEqual(errorCode(midi.json), "UNSUPPORTED")
    }
}

final class DAWManagerAutoDetectionTests: XCTestCase {
    func testAutoDetectREAPERWebRemoteWhenNoProjectPath() throws {
        let live = """
        TRANSPORT\t1\t12.0\t0\t0:12.000\t2.1.00
        BEATPOS\t1\t12.0\t24.0\t7\t1.0\t4\t4
        TRACK\t1\tVocal\t16\t1\t0\t-120\t0\t1\t0\t0\t0\t0\t0
        GET/REPEAT\t0
        """
        let http = FakeDAWHTTPTransport()
        http.getHandler = { _ in DAWHTTPResponse(status: 200, body: Data(live.utf8)) }
        let mgr = DAWManager(
            config: DAWConfig(),
            httpTransport: http,
            oscTransport: FakeOSCTransport(),
            logicDetector: FakeLogicDetector(),
            proToolsDetector: FakeProToolsDetector()
        )
        let eval = mgr.evaluate()
        XCTAssertEqual(eval.activeProbe?.id, "reaper")
        XCTAssertEqual(eval.activeProbe?.source, "reaper_web_remote")
        XCTAssertEqual(eval.session?.source, "reaper_web_remote")
        XCTAssertEqual(eval.session?.tracks.count, 1)
        XCTAssertEqual(eval.session?.tracks.first?.name, "Vocal")
        let caps = mgr.capabilitiesJSON(from: eval)
        XCTAssertEqual(caps["daw"] as? String, "reaper")
        XCTAssertEqual(caps["daw_session_supported"] as? Bool, true)
        XCTAssertEqual(caps["live"] as? Bool, true)
    }

    func testAutoDetectAbletonOSCWhenREAPERUnavailable() throws {
        let http = FakeDAWHTTPTransport() // returns error by default
        let osc = FakeOSCTransport()
        osc.handler = { msg in
            switch msg.address {
            case "/live/song/get/tempo": return OSCMessage(address: msg.address, arguments: [.float(118.0)])
            case "/live/song/get/track_names": return OSCMessage(address: msg.address, arguments: [.string("Drums"), .string("Synth")])
            default: return nil
            }
        }
        let mgr = DAWManager(
            config: DAWConfig(),
            httpTransport: http,
            oscTransport: osc,
            logicDetector: FakeLogicDetector(),
            proToolsDetector: FakeProToolsDetector()
        )
        let eval = mgr.evaluate()
        XCTAssertEqual(eval.activeProbe?.id, "ableton")
        XCTAssertEqual(eval.session?.source, "ableton_osc")
        XCTAssertEqual(eval.session?.tempoBpm, 118.0)
        XCTAssertEqual(eval.session?.tracks.map { $0.name }, ["Drums", "Synth"])
    }

    func testConfiguredProjectPathSelectsAdapterByExtension() throws {
        let alsURL = writeTempFileData(testGzip(Data(alsFixtureXML.utf8)), name: "picker.als")
        let mgr = DAWManager(
            config: {
                var c = DAWConfig()
                c.projectPath = alsURL.path
                return c
            }(),
            httpTransport: FakeDAWHTTPTransport(),
            oscTransport: FakeOSCTransport(),
            logicDetector: FakeLogicDetector(),
            proToolsDetector: FakeProToolsDetector()
        )
        let eval = mgr.evaluate()
        XCTAssertEqual(eval.activeProbe?.id, "ableton")
        XCTAssertEqual(eval.session?.projectFormat, "als")
        let reaperProbe = eval.probes.first { $0.id == "reaper" }
        XCTAssertEqual(reaperProbe?.connected, false)
        XCTAssertEqual(eval.probes.count, 4)
    }

    func testConfigFileLoadAndMalformedFailSafe() throws {
        let home = makeTempHome()
        try EndpointStore.ensureDirectory(home)
        let valid: [String: Any] = ["adapter": "reaper", "projectPath": "/tmp/song.rpp", "reaperWebPort": 8081, "abletonOSCEnabled": true]
        try JSONSerialization.data(withJSONObject: valid).write(to: home.appendingPathComponent("daw.json"))
        let cfg = DAWConfig.load(homeDirectory: home)
        XCTAssertEqual(cfg.adapter, "reaper")
        XCTAssertEqual(cfg.projectPath, "/tmp/song.rpp")
        XCTAssertEqual(cfg.reaperWebPort, 8081)
        XCTAssertEqual(cfg.abletonOSCEnabled, true)
        XCTAssertNil(cfg.configError)

        try Data("{broken json".utf8).write(to: home.appendingPathComponent("daw.json"))
        let broken = DAWConfig.load(homeDirectory: home)
        XCTAssertNotNil(broken.configError)
        XCTAssertNil(broken.projectPath)
    }
}

final class DAWMCPEndToEndTests: XCTestCase {
    func testMCPStdioGetSessionTrackDetailAndMIDINotesWithRPPFixture() throws {
        guard let binary = locateMCPBinary() else {
            throw XCTSkip("auditory-link-mcp binary not built next to the test bundle")
        }
        let rpp = writeTempFileText(reaperFixtureText, name: "mcp_daw.rpp")
        let clock = FakeClock()
        let home = makeTempHome()
        var cfg = DAWConfig()
        cfg.projectPath = rpp.path
        let manager = DAWManager(
            config: cfg,
            homeDirectory: home,
            httpTransport: FakeDAWHTTPTransport(),
            oscTransport: FakeOSCTransport(),
            logicDetector: FakeLogicDetector(),
            proToolsDetector: FakeProToolsDetector()
        )
        let server = try AuditoryLinkServer(homeDirectory: home, clock: { clock.now }, dawManager: manager)
        server.includeConsentKeyInEndpoint = true
        _ = try server.start()
        defer { server.stop() }
        let sid = server.beginSession(source: CaptureSourceInfo(kind: "test_wav", name: "sine.wav", processIdentifier: nil))
        feedSine(engine: server.engine, seconds: 1.0, startAt: 0)
        clock.now = 1.0

        let child = MCPChildProcess(executable: binary, environment: [
            "AUDITORY_LINK_ENDPOINT": EndpointStore.endpointURL(home: home).path,
            "AUDITORY_LINK_RECIPIENT": "mcp-daw-test",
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
            if let data = text.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                payload = obj
            }
            return (result, payload)
        }

        _ = call("initialize", ["protocolVersion": "2025-06-18", "clientInfo": ["name": "xctest-daw", "version": "1.0"], "capabilities": [:]])
        _ = call("notifications/initialized", [:], expectResponse: false)

        let listResp = call("tools/list")
        let tools = (listResp["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
        XCTAssertEqual(tools.count, 10)
        let toolNames = Set(tools.compactMap { $0["name"] as? String })
        XCTAssertTrue(toolNames.contains("get_track_detail"))
        XCTAssertTrue(toolNames.contains("get_midi_notes"))
        XCTAssertTrue(toolNames.contains("analyze_range"))
        let sessionSchema = tools.first { ($0["name"] as? String) == "get_session" }?["inputSchema"] as? [String: Any] ?? [:]
        let props = sessionSchema["properties"] as? [String: Any] ?? [:]
        XCTAssertNotNil(props["detail"])
        XCTAssertNotNil(props["track_ids"])

        // get_capabilities → DAW adapter connected via .rpp project
        let cap = callTool("get_capabilities")
        XCTAssertEqual(cap.result["isError"] as? Bool, false)
        XCTAssertEqual(cap.payload["version"] as? String, "0.11")
        let adapter = cap.payload["session_adapter"] as? [String: Any] ?? [:]
        XCTAssertEqual(adapter["daw_session_supported"] as? Bool, true)
        XCTAssertEqual(adapter["daw"] as? String, "reaper")
        XCTAssertEqual(adapter["active_adapter"] as? String, "reaper")
        XCTAssertTrue((adapter["supported_data"] as? [String] ?? []).contains("midi_notes"))

        // get_session summary
        let sess = callTool("get_session")
        XCTAssertEqual(sess.result["isError"] as? Bool, false)
        XCTAssertEqual(sess.payload["session_id"] as? String, sid)
        XCTAssertEqual(sess.payload["detail"] as? String, "summary")
        let daw = sess.payload["daw"] as? [String: Any] ?? [:]
        XCTAssertEqual(daw["adapter"] as? String, "reaper")
        XCTAssertEqual(daw["project_name"] as? String, "Test Song")
        XCTAssertEqual(daw["tempo_bpm"] as? Double, 120.0)
        let tracks = sess.payload["tracks"] as? [[String: Any]] ?? []
        XCTAssertEqual(tracks.count, 4)
        XCTAssertEqual(tracks[0]["name"] as? String, "Lead Vocal")
        XCTAssertEqual(tracks[2]["name"] as? String, "Bass Synth")
        XCTAssertEqual(tracks[2]["midi_note_count"] as? Int, 3)

        // get_session full with track_ids through MCP args
        let full = callTool("get_session", ["detail": "full", "track_ids": ["Bass Synth"]])
        XCTAssertEqual(full.result["isError"] as? Bool, false)
        XCTAssertEqual(full.payload["track_count"] as? Int, 1)
        let fullTrack = (full.payload["tracks"] as? [[String: Any]])?.first ?? [:]
        XCTAssertEqual(fullTrack["name"] as? String, "Bass Synth")
        XCTAssertEqual((fullTrack["plugins"] as? [[String: Any]])?.first?["name"] as? String, "AUSampler")
        XCTAssertEqual((fullTrack["clips"] as? [[String: Any]])?.first?["name"] as? String, "Bass Line")

        // get_track_detail
        let detail = callTool("get_track_detail", ["track_index": 3, "include_notes": true, "note_limit": 10])
        XCTAssertEqual(detail.result["isError"] as? Bool, false)
        let detailTrack = detail.payload["track"] as? [String: Any] ?? [:]
        XCTAssertEqual(detailTrack["name"] as? String, "Bass Synth")
        XCTAssertEqual(detailTrack["notes_returned"] as? Int, 3)

        // get_midi_notes with paging and filter
        let midi = callTool("get_midi_notes", ["track_index": 3])
        XCTAssertEqual(midi.result["isError"] as? Bool, false)
        XCTAssertEqual(midi.payload["total_notes"] as? Int, 3)
        XCTAssertEqual(midi.payload["columns"] as? [String], ["pitch", "velocity", "startBeat", "durationBeats", "channel"])
        let noteRows = midi.payload["notes"] as? [[Any]] ?? []
        XCTAssertEqual(noteRows.count, 3)
        XCTAssertEqual(noteRows[0][0] as? Int, 36)
        XCTAssertEqual((noteRows[0][2] as? Double) ?? -1, 4.0, accuracy: 0.0001)
        XCTAssertEqual(noteRows[1][4] as? Int, 2)
        let paged = callTool("get_midi_notes", ["track_index": 3, "limit": 1, "offset": 0])
        XCTAssertEqual(paged.payload["returned"] as? Int, 1)
        XCTAssertEqual(paged.payload["has_more"] as? Bool, true)
        XCTAssertEqual(paged.payload["next_offset"] as? Int, 1)
        let filtered = callTool("get_midi_notes", ["track_index": 3, "start_beat": 5.5])
        XCTAssertEqual(filtered.payload["matched_notes"] as? Int, 2)

        // Invalid arguments come back as tool errors
        let missingId = callTool("get_midi_notes", [:])
        XCTAssertEqual(missingId.result["isError"] as? Bool, true)
        XCTAssertEqual((missingId.result["structuredContent"] as? [String: Any])?["error_code"] as? String, "BAD_REQUEST")
        let unknownTrack = callTool("get_track_detail", ["track_index": 99])
        XCTAssertEqual(unknownTrack.result["isError"] as? Bool, true)
        XCTAssertEqual((unknownTrack.result["structuredContent"] as? [String: Any])?["error_code"] as? String, "NOT_FOUND")
        let badDetail = callTool("get_session", ["detail": "everything"])
        XCTAssertEqual(badDetail.result["isError"] as? Bool, true)
        XCTAssertEqual((badDetail.result["structuredContent"] as? [String: Any])?["error_code"] as? String, "BAD_REQUEST")

        // Audio measurement still works alongside the DAW data
        let measure = callTool("measure_range", ["session_id": sid, "duration_ms": 500])
        XCTAssertEqual(measure.result["isError"] as? Bool, false)
        XCTAssertEqual(measure.payload["duration_ms"] as? Int, 500)
    }
}
