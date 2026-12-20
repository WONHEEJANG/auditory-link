import XCTest
@testable import AuditoryLinkCore

private func makeLogicFixture(trackNames: [String]? = ["Vocals", "Guitar", "Bass"], includeMeta: Bool = true) -> URL {
    let bundle = makeTempDirectory().appendingPathComponent("MySong.logicx", isDirectory: true)
    let resources = bundle.appendingPathComponent("Resources", isDirectory: true)
    let alt = bundle.appendingPathComponent("Alternatives/000", isDirectory: true)
    try? FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(at: alt, withIntermediateDirectories: true)
    let projectInfo: [String: Any] = [
        "BundleVersion": 2,
        "LastSavedFrom": "Logic Pro 12.0.1 (6590)",
        "HasProjectFolder": false,
        "VariantNames": ["0": "Main"]
    ]
    try? testXMLPlist(projectInfo).write(to: resources.appendingPathComponent("ProjectInformation.plist"))
    if includeMeta {
        let meta: [String: Any] = [
            "BeatsPerMinute": 110.0,
            "SampleRate": 48000,
            "SongSignatureNumerator": 3,
            "SongSignatureDenominator": 4,
            "NumberOfTracks": 3,
            "SongKey": "C",
            "SongGenderKey": "major",
            "AudioFiles": ["/Music/MySong/Audio Files/vocal.wav"]
        ]
        try? testXMLPlist(meta).write(to: alt.appendingPathComponent("MetaData.plist"))
    }
    if let names = trackNames {
        let headers: [[String: Any]] = names.map { ["Name": $0] }
        let display: [String: Any] = ["TrackHeaders": headers, "ViewState": ["zoom": 1]]
        try? testXMLPlist(display).write(to: alt.appendingPathComponent("DisplayState.plist"))
    }
    return bundle
}

final class DAWLogicTests: XCTestCase {
    func testLogicXBundleParsesPlists() throws {
        let bundle = makeLogicFixture()
        let session = try LogicProjectParser.parse(bundleURL: bundle)
        XCTAssertEqual(session.adapterId, "logic")
        XCTAssertEqual(session.dawName, "Logic Pro")
        XCTAssertEqual(session.dawVersion, "Logic Pro 12.0.1 (6590)")
        XCTAssertEqual(session.source, "project_file")
        XCTAssertFalse(session.live)
        XCTAssertEqual(session.projectName, "MySong")
        XCTAssertEqual(session.projectPath, bundle.path)
        XCTAssertEqual(session.projectFormat, "logicx")
        XCTAssertEqual(session.tempoBpm, 110.0)
        XCTAssertEqual(session.timeSignature, DAWTimeSignature(numerator: 3, denominator: 4))
        XCTAssertEqual(session.sampleRateHz, 48000.0)
        XCTAssertEqual(session.tracks.count, 3)
        XCTAssertEqual(session.tracks.map { $0.name }, ["Vocals", "Guitar", "Bass"])
        XCTAssertEqual(session.tracks.map { $0.index }, [1, 2, 3])
        XCTAssertEqual(session.tracks[0].type, "unknown")
        XCTAssertTrue(session.warnings.contains { $0.contains("ProjectData") })
    }

    func testLogicXWithoutDisplayStateFallsBackToTrackCount() throws {
        let bundle = makeLogicFixture(trackNames: nil)
        let session = try LogicProjectParser.parse(bundleURL: bundle)
        XCTAssertEqual(session.tracks.count, 3)
        XCTAssertEqual(session.tracks.map { $0.name }, ["Track 1", "Track 2", "Track 3"])
        XCTAssertTrue(session.warnings.contains { $0.contains("DisplayState") })
    }

    func testLogicXFolderFormResolvesInnerBundle() throws {
        let bundle = makeLogicFixture()
        let folder = makeTempDirectory().appendingPathComponent("MySong", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let moved = folder.appendingPathComponent("MySong.logicx")
        try? FileManager.default.moveItem(at: bundle, to: moved)
        let session = try LogicProjectParser.parse(bundleURL: folder)
        XCTAssertEqual(session.tempoBpm, 110.0)
        // FileManager may return the symlink-resolved /private/var path on macOS.
        XCTAssertEqual(
            URL(fileURLWithPath: session.projectPath ?? "").resolvingSymlinksInPath().standardizedFileURL.path,
            moved.resolvingSymlinksInPath().standardizedFileURL.path
        )
    }

    func testLogicXMissingMetaDataRejected() {
        let bundle = makeLogicFixture(includeMeta: false)
        XCTAssertThrowsError(try LogicProjectParser.parse(bundleURL: bundle)) { error in
            guard case DAWParseError.invalidFormat = error else { return XCTFail("expected invalidFormat, got \(error)") }
        }
    }

    func testLogicAdapterProcessDetectionAndDiagnostics() throws {
        let bundle = makeLogicFixture()
        let running = FakeLogicDetector(LogicProcessInfo(running: true, processIdentifiers: [4242], openProjectPaths: [bundle.path]))
        let adapter = LogicAdapter(projectPath: nil, detector: running)
        let result = adapter.load()
        XCTAssertNotNil(result.session)
        XCTAssertTrue(result.probe.connected)
        XCTAssertEqual(result.probe.id, "logic")
        XCTAssertEqual(result.probe.source, "project_file")
        XCTAssertEqual(result.probe.projectPath, bundle.path)
        XCTAssertEqual(result.probe.diagnostics["logic_process_running"] as? Bool, true)

        let notRunning = LogicAdapter(projectPath: nil, detector: FakeLogicDetector()).load()
        XCTAssertNil(notRunning.session)
        XCTAssertFalse(notRunning.probe.connected)
        XCTAssertEqual(notRunning.probe.state, "not_running")
        XCTAssertEqual(notRunning.probe.diagnostics["logic_process_running"] as? Bool, false)

        let missing = LogicAdapter(projectPath: "/nonexistent/Song.logicx", detector: FakeLogicDetector()).load()
        XCTAssertEqual(missing.probe.state, "project_file_missing")

        let badDir = makeTempDirectory().appendingPathComponent("Broken.logicx", isDirectory: true)
        try? FileManager.default.createDirectory(at: badDir, withIntermediateDirectories: true)
        let bad = LogicAdapter(projectPath: badDir.path, detector: FakeLogicDetector()).load()
        XCTAssertNil(bad.session)
        XCTAssertEqual(bad.probe.state, "parse_error")
    }
}

final class DAWPTSLTests: XCTestCase {
    private let bridgeURL = URL(string: "http://127.0.0.1:8713")!

    func testPTSLNotConfiguredDiagnostics() {
        let adapter = PTSLAdapter(bridgeURL: nil, transport: nil, processDetector: FakeProToolsDetector(ProToolsProcessInfo(running: true, processIdentifiers: [777])))
        let result = adapter.load()
        XCTAssertNil(result.session)
        XCTAssertFalse(result.probe.connected)
        XCTAssertEqual(result.probe.state, "not_configured")
        XCTAssertEqual(result.probe.diagnostics["pro_tools_process_running"] as? Bool, true)
        let requirements = result.probe.diagnostics["requirements"] as? [String] ?? []
        XCTAssertFalse(requirements.isEmpty)
        let commands = result.probe.diagnostics["commands"] as? [[String: Any]] ?? []
        XCTAssertEqual(commands.count, PTSLCommandMap.all.count)
        XCTAssertEqual(commands.first?["name"] as? String, "GetSessionName")
        XCTAssertTrue(result.probe.message?.contains("브리지") ?? false)
    }

    func testPTSLAdapterMapsCommandsAndResponses() throws {
        let fake = FakePTSLTransport()
        fake.handler = { command, request in
            switch command {
            case "GetSessionName":
                return PTSLResponse(ok: true, body: ["session_name": "Mix Song"])
            case "GetSessionSampleRate":
                return PTSLResponse(ok: true, body: ["session_sample_rate": 48000])
            case "GetSessionLength":
                return PTSLResponse(ok: true, body: ["session_length": "00:03:00:00"])
            case "GetTransportState":
                return PTSLResponse(ok: true, body: ["current_setting": "TS_TransportPlaying"])
            case "GetTransportArmed":
                return PTSLResponse(ok: true, body: ["is_transport_armed": false])
            case "GetPlaybackModes":
                return PTSLResponse(ok: true, body: ["current_settings": ["PM_Normal", "PM_Loop"]])
            case "GetTimelineSelection":
                return PTSLResponse(ok: true, body: ["start_time": 1.5, "end_time": 4.5])
            case "GetMemoryLocations":
                return PTSLResponse(ok: true, body: ["memory_locations": [
                    ["name": "Verse", "start_time": 0.0, "end_time": 8.0, "time_properties": "TP_Region"],
                    ["name": "Solo", "start_time": 16.0],
                    ["name": "End", "start_time": 30.0, "end_time": 30.0]
                ]])
            case "GetTrackList":
                XCTAssertNotNil(request["pagination_request"])
                return PTSLResponse(ok: true, body: ["track_list": [
                    ["id": "t1", "name": "Vocal", "type": "TT_Audio"],
                    ["id": "t2", "name": "Keys", "type": "TT_Midi"],
                    ["id": "t3", "name": "Reverb", "type": "TT_Aux"]
                ]])
            default:
                return PTSLResponse(ok: false, error: "unknown command")
            }
        }
        let adapter = PTSLAdapter(bridgeURL: bridgeURL, transport: fake, processDetector: FakeProToolsDetector(ProToolsProcessInfo(running: true, processIdentifiers: [777])), timeout: 0.1)
        let result = adapter.load()
        let session = try XCTUnwrap(result.session)
        XCTAssertTrue(result.probe.connected)
        XCTAssertEqual(result.probe.state, "connected")
        XCTAssertEqual(result.probe.source, "ptsl_bridge")
        XCTAssertTrue(result.probe.live)
        XCTAssertEqual(session.adapterId, "pro-tools")
        XCTAssertEqual(session.dawName, "Pro Tools")
        XCTAssertEqual(session.source, "ptsl_bridge")
        XCTAssertEqual(session.projectName, "Mix Song")
        XCTAssertEqual(session.projectFormat, "ptsl")
        XCTAssertEqual(session.sampleRateHz, 48000.0)
        XCTAssertEqual(session.transport?.state, "playing")
        XCTAssertEqual(session.transport?.playing, true)
        XCTAssertEqual(session.transport?.recording, false)
        XCTAssertEqual(session.loop?.enabled, true)
        XCTAssertEqual(session.selection?.startSeconds, 1.5)
        XCTAssertEqual(session.selection?.endSeconds, 4.5)
        XCTAssertEqual(session.tracks.count, 3)
        XCTAssertEqual(session.tracks.map { $0.name }, ["Vocal", "Keys", "Reverb"])
        XCTAssertEqual(session.tracks.map { $0.type }, ["audio", "midi", "bus"])
        XCTAssertEqual(session.tracks[0].id, "t1")
        XCTAssertEqual(session.tracks[0].alias, "Audio 1")
        XCTAssertEqual(session.tracks[1].alias, "MIDI 2")
        XCTAssertEqual(session.tracks[2].alias, "Bus 3")
        XCTAssertEqual(session.markers.count, 3)
        XCTAssertEqual(session.markers[0].kind, "region")
        XCTAssertEqual(session.markers[0].name, "Verse")
        XCTAssertEqual(session.markers[0].endSeconds, 8.0)
        XCTAssertEqual(session.markers[1].kind, "marker")
        XCTAssertEqual(session.markers[1].name, "Solo")
        XCTAssertEqual(session.markers[2].kind, "marker")
        XCTAssertTrue(session.warnings.isEmpty)

        // Command/response mapping structure is exposed in diagnostics.
        let ok = result.probe.diagnostics["commands_ok"] as? [String] ?? []
        XCTAssertTrue(ok.contains("GetSessionName"))
        XCTAssertTrue(ok.contains("GetTrackList"))
        let failed = result.probe.diagnostics["commands_failed"] as? [String: Any] ?? [:]
        XCTAssertTrue(failed.isEmpty)
        let cmdMap = result.probe.diagnostics["command_map"] as? [[String: Any]] ?? []
        XCTAssertEqual(cmdMap.count, PTSLCommandMap.all.count)
        XCTAssertTrue(fake.commands.contains("GetTrackList"))
        XCTAssertTrue(fake.commands.contains("GetMemoryLocations"))
        XCTAssertEqual(fake.commands.first, "GetSessionName")
    }

    func testPTSLUnreachableAndPartialCommandFailures() throws {
        let fake = FakePTSLTransport()
        fake.handler = { _, _ in PTSLResponse(ok: false, error: "connection refused") }
        let adapter = PTSLAdapter(bridgeURL: bridgeURL, transport: fake, processDetector: FakeProToolsDetector(), timeout: 0.1)
        let result = adapter.load()
        XCTAssertNil(result.session)
        XCTAssertFalse(result.probe.connected)
        XCTAssertEqual(result.probe.state, "unreachable")
        XCTAssertEqual(result.probe.diagnostics["error"] as? String, "connection refused")
        XCTAssertTrue(result.probe.message?.contains("PTSL 브리지") ?? false)

        // If only some commands fail, the session is still built with warnings.
        let partial = FakePTSLTransport()
        partial.handler = { command, _ in
            switch command {
            case "GetSessionName": return PTSLResponse(ok: true, body: ["session_name": "Partial"])
            case "GetTrackList": return PTSLResponse(ok: true, body: ["track_list": []])
            default: return PTSLResponse(ok: false, error: "unsupported")
            }
        }
        let partialResult = PTSLAdapter(bridgeURL: bridgeURL, transport: partial, processDetector: FakeProToolsDetector(), timeout: 0.1).load()
        XCTAssertNotNil(partialResult.session)
        XCTAssertEqual(partialResult.session?.projectName, "Partial")
        XCTAssertFalse(partialResult.warnings.isEmpty)
        let failed = partialResult.probe.diagnostics["commands_failed"] as? [String: Any] ?? [:]
        XCTAssertNotNil(failed["GetSessionSampleRate"])
    }

    func testPTSLHTTPBridgeTransportEnvelope() {
        let http = FakeDAWHTTPTransport()
        http.postHandler = { url, body in
            XCTAssertEqual(url.absoluteString, "http://127.0.0.1:8713")
            if body["command"] as? String == "GetSessionName" {
                return DAWHTTPResponse(status: 200, body: Data("{\"response\":{\"session_name\":\"Bridge Song\"}}".utf8))
            }
            return DAWHTTPResponse(status: 200, body: Data("{\"error\":{\"message\":\"PT not running\"}}".utf8))
        }
        let transport = PTSLHTTPBridgeTransport(bridgeURL: bridgeURL, http: http)
        let ok = transport.send(command: "GetSessionName", request: [:], timeout: 0.1)
        XCTAssertTrue(ok.ok)
        XCTAssertEqual(ok.body["session_name"] as? String, "Bridge Song")
        let err = transport.send(command: "GetTrackList", request: [:], timeout: 0.1)
        XCTAssertFalse(err.ok)
        XCTAssertEqual(err.error, "PT not running")
    }
}
