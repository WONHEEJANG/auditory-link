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

// MARK: - v0.5: Logic .logicx media listing + bundled MIDI (SMF) summaries

private func smfBE16(_ v: Int) -> [UInt8] { return [UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)] }
private func smfBE32(_ v: Int) -> [UInt8] { return [UInt8((v >> 24) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)] }

private func smfData(format: Int, division: Int, tracks: [[UInt8]]) -> Data {
    var d: [UInt8] = Array("MThd".utf8)
    d += smfBE32(6)
    d += smfBE16(format)
    d += smfBE16(tracks.count)
    d += smfBE16(division)
    for t in tracks {
        d += Array("MTrk".utf8)
        d += smfBE32(t.count)
        d += t
    }
    return Data(d)
}

private func smfTwoNoteTrack() -> [UInt8] {
    // 480 PPQ, 120 BPM (500000 us/qn): note 60 at tick 0..480, note 64 at tick 480..720 (vel 0 off)
    return [
        0x00, 0x90, 0x3C, 0x64,
        0x83, 0x60, 0x80, 0x3C, 0x00,   // delta 480
        0x00, 0x90, 0x40, 0x50,
        0x81, 0x70, 0x90, 0x40, 0x00,   // delta 240
        0x00, 0xFF, 0x2F, 0x00
    ]
}

private func smfTempoTrack(usPerQuarter: Int = 500_000) -> [UInt8] {
    return [
        0x00, 0xFF, 0x03, 0x04, 0x4C, 0x65, 0x61, 0x64,   // track name "Lead"
        0x00, 0xFF, 0x51, 0x03, UInt8((usPerQuarter >> 16) & 0xFF), UInt8((usPerQuarter >> 8) & 0xFF), UInt8(usPerQuarter & 0xFF),
        0x00, 0xFF, 0x58, 0x04, 0x04, 0x02, 0x24, 0x08,   // 4/4
        0x00, 0xFF, 0x2F, 0x00
    ]
}

final class LogicMediaV05Tests: XCTestCase {
    func testSMFParserSummarizesType1File() throws {
        let data = smfData(format: 1, division: 480, tracks: [smfTempoTrack(), smfTwoNoteTrack()])
        let summary = try XCTUnwrap(SMFFileParser.summarize(data: data, path: "Media/MIDI/lead.mid"))
        XCTAssertEqual(summary.format, "smf_type1")
        XCTAssertEqual(summary.ticksPerQuarterNote, 480)
        XCTAssertEqual(summary.trackCount, 2)
        XCTAssertEqual(summary.totalNotes, 2)
        XCTAssertEqual(summary.tempos.count, 1)
        XCTAssertEqual(summary.tempos[0].bpm, 120.0, accuracy: 0.0001)
        XCTAssertEqual(summary.tempos[0].seconds, 0.0, accuracy: 0.0001)
        XCTAssertEqual(summary.timeSignatures.count, 1)
        XCTAssertEqual(summary.timeSignatures[0].numerator, 4)
        XCTAssertEqual(summary.timeSignatures[0].denominator, 4)
        let lead = summary.tracks[0]
        XCTAssertEqual(lead.name, "Lead")
        XCTAssertEqual(lead.noteCount, 0)
        let notes = summary.tracks[1]
        XCTAssertEqual(notes.noteCount, 2)
        XCTAssertEqual(notes.minPitch, 60)
        XCTAssertEqual(notes.maxPitch, 64)
        XCTAssertEqual(notes.channels, [1])
        XCTAssertEqual(notes.firstNoteSeconds ?? -1, 0.0, accuracy: 0.0001)
        // tick 720 at 480 ppq / 120 bpm = 1.5 beats = 0.75 s
        XCTAssertEqual(notes.lastNoteEndSeconds ?? -1, 0.75, accuracy: 0.0001)
        XCTAssertEqual(summary.durationSeconds ?? -1, 0.75, accuracy: 0.0001)
    }

    func testSMFTempoChangeAffectsSecondsConversion() throws {
        // Tempo 120 at tick 0, then 60 BPM at tick 480: note 480..960 spans 0.5 s + 1.0 s.
        let tempoChange: [UInt8] = [
            0x00, 0xFF, 0x51, 0x03, 0x07, 0xA1, 0x20,
            0x83, 0x60, 0xFF, 0x51, 0x03, 0x0F, 0x42, 0x40,
            0x00, 0xFF, 0x2F, 0x00
        ]
        let notes: [UInt8] = [
            0x83, 0x60, 0x90, 0x3C, 0x64,   // note on at tick 480
            0x83, 0x60, 0x80, 0x3C, 0x00,   // off at tick 960
            0x00, 0xFF, 0x2F, 0x00
        ]
        let data = smfData(format: 1, division: 480, tracks: [tempoChange, notes])
        let summary = try XCTUnwrap(SMFFileParser.summarize(data: data, path: "Media/tempo.mid"))
        XCTAssertEqual(summary.tempos.count, 2)
        XCTAssertEqual(summary.tempos[0].bpm, 120.0, accuracy: 0.0001)
        XCTAssertEqual(summary.tempos[1].bpm, 60.0, accuracy: 0.0001)
        XCTAssertEqual(summary.tempos[1].seconds, 0.5, accuracy: 0.0001)
        XCTAssertEqual(summary.tracks[1].firstNoteSeconds ?? -1, 0.5, accuracy: 0.0001)
        XCTAssertEqual(summary.tracks[1].lastNoteEndSeconds ?? -1, 1.5, accuracy: 0.0001)
    }

    func testSMFSMPTEDivisionUsesTicksPerSecond() throws {
        // 0xE7 = -25 fps, 0x28 = 40 ticks/frame -> 1000 ticks/second
        let data = smfData(format: 0, division: 0xE728, tracks: [[
            0x00, 0x90, 0x3C, 0x64,
            0x87, 0x68, 0x80, 0x3C, 0x00,   // delta 1000 ticks
            0x00, 0xFF, 0x2F, 0x00
        ]])
        let summary = try XCTUnwrap(SMFFileParser.summarize(data: data, path: "smpte.mid"))
        XCTAssertNil(summary.ticksPerQuarterNote)
        XCTAssertNotNil(summary.smpteDivision)
        XCTAssertEqual(summary.tracks[0].lastNoteEndSeconds ?? -1, 1.0, accuracy: 0.0001)
    }

    func testSMFInvalidAndTruncatedDataReturnsNil() {
        XCTAssertNil(SMFFileParser.summarize(data: Data("not a midi file".utf8), path: "broken.mid"))
        let valid = smfData(format: 0, division: 480, tracks: [smfTwoNoteTrack()])
        XCTAssertNil(SMFFileParser.summarize(data: valid.prefix(valid.count / 2), path: "truncated.mid"))
        XCTAssertNil(SMFFileParser.summarize(data: Data(), path: "empty.mid"))
    }

    private func addMediaFixture(to bundle: URL) throws {
        let fm = FileManager.default
        let mediaAudio = bundle.appendingPathComponent("Media/Audio Files", isDirectory: true)
        let mediaMidi = bundle.appendingPathComponent("Media/MIDI", isDirectory: true)
        try fm.createDirectory(at: mediaAudio, withIntermediateDirectories: true)
        try fm.createDirectory(at: mediaMidi, withIntermediateDirectories: true)
        try Data("RIFF____WAVEfmt ".utf8).write(to: mediaAudio.appendingPathComponent("vocal.wav"))
        try Data([0x47, 0x49]).write(to: mediaAudio.appendingPathComponent("notes.txt"))
        try smfData(format: 1, division: 480, tracks: [smfTempoTrack(), smfTwoNoteTrack()]).write(to: mediaMidi.appendingPathComponent("lead.mid"))
        try Data("this is not a midi file".utf8).write(to: mediaMidi.appendingPathComponent("broken.mid"))
        try smfData(format: 0, division: 480, tracks: [smfTwoNoteTrack()]).write(to: bundle.appendingPathComponent("Alternatives/000/extra.midi"))
    }

    func testLogicXBundleListsMediaAndSummarizesBundledMIDI() throws {
        let bundle = makeLogicFixture()
        try addMediaFixture(to: bundle)
        let session = try LogicProjectParser.parse(bundleURL: bundle)
        let media = try XCTUnwrap(session.mediaFiles)
        XCTAssertEqual(session.mediaFilesTruncated, false)
        let paths = media.map { $0.path }
        XCTAssertTrue(paths.contains("Media/Audio Files/vocal.wav"))
        XCTAssertTrue(paths.contains("Media/Audio Files/notes.txt"))
        XCTAssertTrue(paths.contains("Media/MIDI/lead.mid"))
        XCTAssertTrue(paths.contains("Media/MIDI/broken.mid"))
        XCTAssertTrue(paths.contains("Alternatives/000/extra.midi"))
        let wav = try XCTUnwrap(media.first { $0.name == "vocal.wav" })
        XCTAssertEqual(wav.kind, "audio")
        XCTAssertEqual(wav.sizeBytes ?? -1, 16)
        XCTAssertEqual(media.first { $0.name == "notes.txt" }?.kind, "other")
        XCTAssertEqual(media.first { $0.name == "lead.mid" }?.kind, "midi")

        let midi = try XCTUnwrap(session.bundledMidi)
        XCTAssertEqual(midi.map { $0.path }, ["Alternatives/000/extra.midi", "Media/MIDI/lead.mid"])
        let lead = try XCTUnwrap(midi.first { $0.path == "Media/MIDI/lead.mid" })
        XCTAssertEqual(lead.totalNotes, 2)
        XCTAssertEqual(lead.tempos.first?.bpm ?? -1, 120.0, accuracy: 0.0001)
        // Broken SMF is listed in media but skipped from summaries with a warning.
        XCTAssertTrue(session.warnings.contains { $0.contains("broken.mid") && $0.contains("해석하지 못했습니다") })
        // JSON exposes media / bundled_midi sections.
        let daw = session.dawJSONObject(detail: "summary", trackFilter: nil)
        let mediaJSON = daw["media"] as? [String: Any]
        XCTAssertEqual(mediaJSON?["count"] as? Int, media.count)
        XCTAssertEqual(mediaJSON?["midi_count"] as? Int, 3)
        let midiJSON = daw["bundled_midi"] as? [String: Any]
        XCTAssertEqual(midiJSON?["count"] as? Int, 2)
        XCTAssertEqual(midiJSON?["total_notes"] as? Int, 4)
    }

    func testLogicXSymlinkOutsideBundleIsNotListedOrRead() throws {
        let bundle = makeLogicFixture()
        try addMediaFixture(to: bundle)
        let outside = makeTempDirectory().appendingPathComponent("outside.mid")
        try smfData(format: 0, division: 480, tracks: [smfTwoNoteTrack()]).write(to: outside)
        let link = bundle.appendingPathComponent("Media/MIDI/link.mid")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let session = try LogicProjectParser.parse(bundleURL: bundle)
        let paths = (session.mediaFiles ?? []).map { $0.path }
        XCTAssertFalse(paths.contains("Media/MIDI/link.mid"))
        let midiPaths = (session.bundledMidi ?? []).map { $0.path }
        XCTAssertFalse(midiPaths.contains { $0.contains("link.mid") })
    }

    func testLogicXWithoutMediaStillHasEmptySections() throws {
        let bundle = makeLogicFixture()
        let session = try LogicProjectParser.parse(bundleURL: bundle)
        XCTAssertEqual(session.mediaFiles?.count, 0)
        XCTAssertEqual(session.bundledMidi?.count, 0)
    }
}

// MARK: - v0.7 Logic ProjectData context (track names, key signature, mixer strips)

private func logicProjectDataRecord(tag: String, classId: UInt16, payload: [UInt8], idx: UInt32 = 0) -> [UInt8] {
    // `tag` is the readable tag (e.g. "MSeq"); the file stores its 4 bytes reversed.
    var rec = [UInt8](repeating: 0, count: 0x24)
    let tagBytes = Array(tag.utf8.reversed())
    for i in 0..<4 where i < tagBytes.count { rec[i] = tagBytes[i] }
    rec[4] = 1
    rec[6] = UInt8(classId & 0xFF)
    rec[7] = UInt8((classId >> 8) & 0xFF)
    rec[8] = UInt8(idx & 0xFF)
    rec[9] = UInt8((idx >> 8) & 0xFF)
    rec[10] = UInt8((idx >> 16) & 0xFF)
    rec[11] = UInt8((idx >> 24) & 0xFF)
    let n = UInt32(payload.count)
    rec[0x1C] = UInt8(n & 0xFF)
    rec[0x1D] = UInt8((n >> 8) & 0xFF)
    rec[0x1E] = UInt8((n >> 16) & 0xFF)
    rec[0x1F] = UInt8((n >> 24) & 0xFF)
    return rec + payload
}

private func logicProjectDataFile(_ records: [[UInt8]]) -> Data {
    var body: [UInt8] = []
    for r in records { body.append(contentsOf: r) }
    let total = 24 + body.count
    var bytes: [UInt8] = [0x23, 0x47, 0xC0, 0xAB, 0xCF, 0x09, 0x03, 0x00, 0x04, 0x00, 0x00, 0x00, 0x01, 0x00, 0x08, 0x00, 0, 0, 0, 0, 0, 0, 0, 0]
    bytes[0x10] = UInt8(total & 0xFF)
    bytes[0x11] = UInt8((total >> 8) & 0xFF)
    bytes[0x12] = UInt8((total >> 16) & 0xFF)
    bytes[0x13] = UInt8((total >> 24) & 0xFF)
    return Data(bytes + body)
}

private func logicMSeqPayload(name: String) -> [UInt8] {
    let nameBytes = Array(name.utf8)
    var payload = [UInt8](repeating: 0, count: 0x20 + nameBytes.count + 2)
    // u16 name length at record+0x34 → payload offset 0x10
    payload[0x10] = UInt8(nameBytes.count & 0xFF)
    payload[0x11] = UInt8((nameBytes.count >> 8) & 0xFF)
    for (i, b) in nameBytes.enumerated() { payload[0x12 + i] = b }
    return payload
}

private func logicAuCOPayload(stripName: String) -> [UInt8] {
    let nameBytes = Array(stripName.utf8)
    var payload = [UInt8](repeating: 0, count: 0x40 + nameBytes.count)
    // NUL-terminated channel-strip name at record+0x61 → payload offset 0x3D
    for (i, b) in nameBytes.enumerated() { payload[0x3D + i] = b }
    return payload
}

final class LogicProjectDataTests: XCTestCase {
    func testParserExtractsTrackNamesAndFiltersContainers() {
        let data = logicProjectDataFile([
            logicProjectDataRecord(tag: "gnoS", classId: 0, payload: [0]),
            logicProjectDataRecord(tag: "MSeq", classId: 0x17, payload: logicMSeqPayload(name: "Track Automation Root Folder")),
            logicProjectDataRecord(tag: "MSeq", classId: 0x17, payload: logicMSeqPayload(name: "Global Harmonies")),
            logicProjectDataRecord(tag: "MSeq", classId: 0x17, payload: logicMSeqPayload(name: "Smoked organ")),
            logicProjectDataRecord(tag: "MSeq", classId: 0x17, payload: logicMSeqPayload(name: "오토 메이션")),
            // Logic Pro 13 writes container sequences with a leading marker (e.g. "*오토 메이션").
            logicProjectDataRecord(tag: "MSeq", classId: 0x17, payload: logicMSeqPayload(name: "*오토 메이션")),
            logicProjectDataRecord(tag: "MSeq", classId: 0x17, payload: logicMSeqPayload(name: "Celesta")),
            logicProjectDataRecord(tag: "MSeq", classId: 0x01, payload: logicMSeqPayload(name: "무제")),
            logicProjectDataRecord(tag: "AuCO", classId: 0, payload: logicAuCOPayload(stripName: "Audio 1")),
            logicProjectDataRecord(tag: "AuCO", classId: 0, payload: logicAuCOPayload(stripName: "Aux 1")),
            logicProjectDataRecord(tag: "AuCO", classId: 0, payload: logicAuCOPayload(stripName: "Audio 1")),
        ])
        let summary = LogicProjectDataParser.parse(data: data)
        XCTAssertNotNil(summary)
        XCTAssertEqual(summary?.trackNames, ["Smoked organ", "Celesta"])
        XCTAssertEqual(summary?.channelStripNames, ["Audio 1", "Aux 1"])
        XCTAssertEqual(summary?.recordCount, 11)
        XCTAssertEqual(summary?.noteSequenceCount, 6)
        XCTAssertEqual(summary?.formatValid, true)
    }

    func testParserRejectsBadMagic() {
        let bad = Data([0x00, 0x01, 0x02, 0x03, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertNil(LogicProjectDataParser.parse(data: bad))
    }

    func testParserMarksTruncatedDataInvalid() {
        var data = logicProjectDataFile([
            logicProjectDataRecord(tag: "MSeq", classId: 0x17, payload: logicMSeqPayload(name: "Smoked organ")),
            logicProjectDataRecord(tag: "MSeq", classId: 0x17, payload: logicMSeqPayload(name: "Celesta")),
        ])
        data = data.prefix(data.count - 5)
        let summary = LogicProjectDataParser.parse(data: data)
        XCTAssertNotNil(summary)
        XCTAssertEqual(summary?.formatValid, false)
        XCTAssertEqual(summary?.trackNames, ["Smoked organ"])
    }

    func testLogicParserUsesProjectDataNamesKeyAndMixerStrips() throws {
        let bundle = makeLogicFixture(trackNames: nil)
        let alt = bundle.appendingPathComponent("Alternatives/000")
        let data = logicProjectDataFile([
            logicProjectDataRecord(tag: "MSeq", classId: 0x17, payload: logicMSeqPayload(name: "Smoked organ")),
            logicProjectDataRecord(tag: "MSeq", classId: 0x17, payload: logicMSeqPayload(name: "오토 메이션")),
            logicProjectDataRecord(tag: "MSeq", classId: 0x17, payload: logicMSeqPayload(name: "Upright bass")),
            logicProjectDataRecord(tag: "MSeq", classId: 0x17, payload: logicMSeqPayload(name: "Blue velvet")),
            logicProjectDataRecord(tag: "AuCO", classId: 0, payload: logicAuCOPayload(stripName: "Audio 1")),
            logicProjectDataRecord(tag: "AuCO", classId: 0, payload: logicAuCOPayload(stripName: "Aux 1")),
        ])
        try data.write(to: alt.appendingPathComponent("ProjectData"))
        let session = try LogicProjectParser.parse(bundleURL: bundle)
        XCTAssertEqual(session.tracks.count, 3)
        XCTAssertEqual(session.tracks.map { $0.name }, ["Smoked organ", "Upright bass", "Blue velvet"])
        XCTAssertEqual(session.keySignature, "C major")
        XCTAssertEqual(session.mixerStrips, ["Audio 1", "Aux 1"])
        XCTAssertTrue(session.warnings.contains { $0.contains("ProjectData") })
        let json = session.dawJSONObject(detail: "summary", trackFilter: nil)
        XCTAssertEqual(json["key_signature"] as? String, "C major")
        XCTAssertEqual(json["mixer_strips"] as? [String], ["Audio 1", "Aux 1"])
    }
}

// MARK: - v0.8 Logic markers + tempo events (ProjectData qSvE 0x16 / qSxT RTF / tempo)

private func logicMarkerEvent(tick: Int, link: Int) -> [UInt8] {
    var ev = [UInt8](repeating: 0, count: 48)
    ev[0] = 0x12
    let pos = UInt32(38400 + tick)
    ev[4] = UInt8(pos & 0xFF); ev[5] = UInt8((pos >> 8) & 0xFF); ev[6] = UInt8((pos >> 16) & 0xFF); ev[7] = UInt8((pos >> 24) & 0xFF)
    let linkValue = UInt32(link)
    ev[0x10] = UInt8(linkValue & 0xFF); ev[0x11] = UInt8((linkValue >> 8) & 0xFF)
    ev[0x12] = UInt8((linkValue >> 16) & 0xFF); ev[0x13] = UInt8((linkValue >> 24) & 0xFF)
    ev[0x17] = 0x88
    ev[0x1C] = 0x01
    ev[0x27] = 0x88
    return ev
}

private func logicSequenceTail() -> [UInt8] {
    return [0xF1, 0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0x3F] + [UInt8](repeating: 0, count: 8)
}

private func logicMarkerSequencePayload(_ events: [[UInt8]]) -> [UInt8] {
    var body: [UInt8] = []
    for e in events { body.append(contentsOf: e) }
    body.append(contentsOf: logicSequenceTail())
    return body
}

private func logicTempoEvent(tick: Int, bpm: Double) -> [UInt8] {
    var ev = [UInt8](repeating: 0, count: 32)
    ev[0] = 0x60
    let pos = UInt32(38400 + tick)
    ev[4] = UInt8(pos & 0xFF); ev[5] = UInt8((pos >> 8) & 0xFF); ev[6] = UInt8((pos >> 16) & 0xFF); ev[7] = UInt8((pos >> 24) & 0xFF)
    let raw = UInt32((bpm * 10000.0).rounded())
    ev[0x10] = UInt8(raw & 0xFF); ev[0x11] = UInt8((raw >> 8) & 0xFF); ev[0x12] = UInt8((raw >> 16) & 0xFF); ev[0x13] = UInt8((raw >> 24) & 0xFF)
    return ev
}

private func logicTempoSequencePayload(_ events: [[UInt8]]) -> [UInt8] {
    var body: [UInt8] = []
    for e in events { body.append(contentsOf: e) }
    body.append(contentsOf: logicSequenceTail())
    return body
}

private func logicTxSqRecord(link: Int, rtf: String) -> [UInt8] {
    var payload = [UInt8](repeating: 0, count: 16)
    payload.append(contentsOf: Array(rtf.utf8))
    var rec = logicProjectDataRecord(tag: "TxSq", classId: 32, payload: payload)
    rec[0x0A] = UInt8(link & 0xFF)
    rec[0x0B] = UInt8((link >> 8) & 0xFF)
    return rec
}

private func logicMarkerRTF(_ text: String) -> String {
    return "{\\rtf1\\ansi\\ansicpg949\\cocoartf2822\\cocoatextscaling0\\cocoaplatform0{\\fonttbl\\f0\\fnil\\fcharset0 HelveticaNeue;}{\\colortbl;\\red255\\green255\\blue255;}{\\*\\expandedcolortbl;;\\cssrgb\\c100000\\c100000\\c100000\\c0;}\\pard\\tx560\\pardirnatural\\partightenfactor0\n\\f0\\fs24 \\cf2 \(text)}"
}

final class LogicProjectDataMarkerTests: XCTestCase {
    func testParserExtractsMarkersNamesAndIgnoresOtherEventKinds() {
        // A qSvE 0x16 record whose first event is another kind (0x11, like Nacre's 80-byte record)
        // is ignored without flagging the sequence as malformed.
        var otherSequence = [UInt8](repeating: 0, count: 64)
        otherSequence[0] = 0x11
        otherSequence.append(contentsOf: logicSequenceTail())
        let data = logicProjectDataFile([
            logicProjectDataRecord(tag: "gnoS", classId: 0, payload: [0]),
            logicProjectDataRecord(tag: "EvSq", classId: 0x16, payload: logicMarkerSequencePayload([
                logicMarkerEvent(tick: 15360, link: 8),
                logicMarkerEvent(tick: 0, link: 4),
            ])),
            logicProjectDataRecord(tag: "EvSq", classId: 0x16, payload: otherSequence),
            logicTxSqRecord(link: 4, rtf: logicMarkerRTF("Intro")),
            logicTxSqRecord(link: 8, rtf: logicMarkerRTF("Chorus")),
        ])
        let summary = LogicProjectDataParser.parse(data: data)
        XCTAssertNotNil(summary)
        XCTAssertEqual(summary?.markers.count, 2)
        XCTAssertEqual(summary?.markers.map { $0.tick }, [0, 15360])
        XCTAssertEqual(summary?.markers.map { $0.link }, [4, 8])
        XCTAssertEqual(summary?.markers.map { $0.name }, ["Intro", "Chorus"])
        XCTAssertEqual(summary?.markerFormatUnexpected, false)
        XCTAssertEqual(summary?.formatValid, true)
    }

    func testParserFlagsUnexpectedMarkerLayout() {
        // Starts with marker 0x12 but the body is not a multiple of 48 bytes (plus 16-byte tail).
        var payload = logicMarkerEvent(tick: 0, link: 4)
        payload.append(contentsOf: [UInt8](repeating: 0, count: 16 + 8))
        let data = logicProjectDataFile([
            logicProjectDataRecord(tag: "EvSq", classId: 0x16, payload: payload),
        ])
        let summary = LogicProjectDataParser.parse(data: data)
        XCTAssertEqual(summary?.markerFormatUnexpected, true)
        XCTAssertTrue(summary?.markers.isEmpty ?? false)
    }

    func testRTFTextHandlesFontTableCP949AndUnicodeEscapes() {
        let korean = logicMarkerRTF("\\'c8\\'c4\\'b7\\'c5") // 후렴 in CP949 (ansicpg949)
        XCTAssertEqual(LogicRTFText.extract(from: Array(korean.utf8)), "후렴")
        let unicode = "{\\rtf1\\ansi{\\fonttbl\\f0 Arial;}\\f0 \\u48148?\\u52380?}"
        XCTAssertEqual(LogicRTFText.extract(from: Array(unicode.utf8)), "바천")
        let spaced = logicMarkerRTF("00  Pearl")
        XCTAssertEqual(LogicRTFText.extract(from: Array(spaced.utf8)), "00  Pearl")
        XCTAssertNil(LogicRTFText.extract(from: Array("not rtf".utf8)))
    }

    func testLogicParserBuildsMarkersWithTempoMapSeconds() throws {
        let bundle = makeLogicFixture(trackNames: nil)
        let alt = bundle.appendingPathComponent("Alternatives/000")
        let data = logicProjectDataFile([
            logicProjectDataRecord(tag: "MSeq", classId: 0x17, payload: logicMSeqPayload(name: "Smoked organ")),
            logicProjectDataRecord(tag: "EvSq", classId: 0x16, payload: logicMarkerSequencePayload([
                logicMarkerEvent(tick: 0, link: 4),
                logicMarkerEvent(tick: 15360, link: 8),
            ])),
            logicProjectDataRecord(tag: "EvSq", classId: 0x03, payload: logicTempoSequencePayload([
                logicTempoEvent(tick: 0, bpm: 110.0),
                logicTempoEvent(tick: 3840, bpm: 55.0),
            ])),
            logicTxSqRecord(link: 4, rtf: logicMarkerRTF("Intro")),
            logicTxSqRecord(link: 8, rtf: logicMarkerRTF("Chorus")),
        ])
        try data.write(to: alt.appendingPathComponent("ProjectData"))
        let session = try LogicProjectParser.parse(bundleURL: bundle)
        XCTAssertEqual(session.markers.count, 2)
        XCTAssertEqual(session.markers.map { $0.name }, ["Intro", "Chorus"])
        XCTAssertEqual(session.markers.map { $0.kind }, ["marker", "marker"])
        XCTAssertEqual(session.markers[0].positionBeats ?? -1, 0.0, accuracy: 0.0001)
        XCTAssertEqual(session.markers[0].positionSeconds ?? -1, 0.0, accuracy: 0.001)
        // tick 15360 = beat 16: 4 beats at 110 BPM (2.1818 s) + 12 beats at 55 BPM (13.0909 s)
        XCTAssertEqual(session.markers[1].positionBeats ?? -1, 16.0, accuracy: 0.0001)
        XCTAssertEqual(session.markers[1].positionSeconds ?? -1, 15.2727, accuracy: 0.01)
        XCTAssertEqual(session.tempoMap.count, 2)
        XCTAssertEqual(session.tempoMap.first?.bpm ?? 0, 110.0, accuracy: 0.001)
        XCTAssertEqual(session.tempoMap.last?.beat ?? -1, 4.0, accuracy: 0.0001)
        let json = session.dawJSONObject(detail: "summary", trackFilter: nil)
        let markersJSON = json["markers"] as? [[String: Any]] ?? []
        XCTAssertEqual(markersJSON.count, 2)
        XCTAssertEqual(markersJSON[1]["name"] as? String, "Chorus")
        XCTAssertNotNil(markersJSON[1]["position_seconds"] as? Double)
        XCTAssertNotNil(json["tempo_map"] as? [[String: Any]])
    }
}

// MARK: - v0.9 Logic time-signature changes + per-track note activity (ProjectData qSvE classId 1 / 0x17)

private func logicTimeSignatureSequencePayload(first: (numerator: Int, denomExp: Int), changes: [(tick: Int, numerator: Int, denomExp: Int)]) -> [UInt8] {
    var header = [UInt8](repeating: 0, count: 80)
    header[0] = 0x30
    header[0x0B] = UInt8(first.denomExp)
    header[0x0C] = UInt8(first.numerator)
    header[0x0F] = changes.isEmpty ? 0x80 : 0x00
    header[0x10] = 0x30
    header[0x20] = 0x88
    let origin = UInt32(38400)
    header[0x1C] = UInt8(origin & 0xFF); header[0x1D] = UInt8((origin >> 8) & 0xFF)
    header[0x1E] = UInt8((origin >> 16) & 0xFF); header[0x1F] = UInt8((origin >> 24) & 0xFF)
    var body = header
    for (i, ch) in changes.enumerated() {
        var rec = [UInt8](repeating: 0, count: 48)
        rec[0] = 0x30
        rec[0x0B] = UInt8(ch.denomExp)
        rec[0x0C] = UInt8(ch.numerator)
        rec[0x0F] = i == changes.count - 1 ? 0x80 : 0x00
        rec[0x10] = 0x30
        rec[0x20] = 0x88
        let pos = UInt32(38400 + ch.tick)
        rec[0x04] = UInt8(pos & 0xFF); rec[0x05] = UInt8((pos >> 8) & 0xFF)
        rec[0x06] = UInt8((pos >> 16) & 0xFF); rec[0x07] = UInt8((pos >> 24) & 0xFF)
        rec[0x1C] = UInt8(pos & 0xFF); rec[0x1D] = UInt8((pos >> 8) & 0xFF)
        rec[0x1E] = UInt8((pos >> 16) & 0xFF); rec[0x1F] = UInt8((pos >> 24) & 0xFF)
        body.append(contentsOf: rec)
    }
    body.append(contentsOf: logicSequenceTail())
    return body
}

private func logicNoteEvent(tick: Int, pitch: Int, velocity: Int = 90, length: Int = 960) -> [UInt8] {
    var ev = [UInt8](repeating: 0, count: 32)
    ev[0] = 0x91
    let pos = UInt32(38400 + tick)
    ev[4] = UInt8(pos & 0xFF); ev[5] = UInt8((pos >> 8) & 0xFF)
    ev[6] = UInt8((pos >> 16) & 0xFF); ev[7] = UInt8((pos >> 24) & 0xFF)
    ev[0x0B] = UInt8(velocity)
    ev[0x0C] = UInt8(pitch)
    ev[0x17] = 0x89
    let len = UInt32(length)
    ev[0x1C] = UInt8(len & 0xFF); ev[0x1D] = UInt8((len >> 8) & 0xFF)
    ev[0x1E] = UInt8((len >> 16) & 0xFF); ev[0x1F] = UInt8((len >> 24) & 0xFF)
    return ev
}

private func logicNoteSequencePayload(_ events: [[UInt8]]) -> [UInt8] {
    var body: [UInt8] = []
    for e in events { body.append(contentsOf: e) }
    body.append(contentsOf: logicSequenceTail())
    return body
}

final class LogicProjectDataStructureV09Tests: XCTestCase {
    func testParserExtractsTimeSignatureHeaderAndChanges() {
        let data = logicProjectDataFile([
            logicProjectDataRecord(tag: "gnoS", classId: 0, payload: [0]),
            logicProjectDataRecord(tag: "EvSq", classId: 0x01, payload: logicTimeSignatureSequencePayload(first: (4, 2), changes: [
                (tick: 3840, numerator: 3, denomExp: 2),
                (tick: 7680, numerator: 6, denomExp: 3)
            ])),
        ])
        let summary = LogicProjectDataParser.parse(data: data)
        XCTAssertEqual(summary?.timeSignatures.map { $0.tick }, [0, 3840, 7680])
        XCTAssertEqual(summary?.timeSignatures.map { $0.numerator }, [4, 3, 6])
        XCTAssertEqual(summary?.timeSignatures.map { $0.denominator }, [4, 4, 8])
        XCTAssertEqual(summary?.timeSignatureFormatUnexpected, false)
        XCTAssertEqual(summary?.formatValid, true)
    }

    func testParserFlagsUnexpectedTimeSignatureLayout() {
        var payload = logicTimeSignatureSequencePayload(first: (4, 2), changes: [])
        payload.removeLast(20)
        let data = logicProjectDataFile([
            logicProjectDataRecord(tag: "EvSq", classId: 0x01, payload: payload),
        ])
        let summary = LogicProjectDataParser.parse(data: data)
        XCTAssertEqual(summary?.timeSignatureFormatUnexpected, true)
        XCTAssertTrue(summary?.timeSignatures.isEmpty ?? false)
    }

    func testParserExtractsNoteSequencesAndPairsByIndex() {
        let data = logicProjectDataFile([
            logicProjectDataRecord(tag: "MSeq", classId: 0x17, payload: logicMSeqPayload(name: "Smoked organ"), idx: 1024),
            logicProjectDataRecord(tag: "MSeq", classId: 0x17, payload: logicMSeqPayload(name: "*오토 메이션"), idx: 2048),
            logicProjectDataRecord(tag: "MSeq", classId: 0x17, payload: logicMSeqPayload(name: "Celesta"), idx: 3072),
            logicProjectDataRecord(tag: "MSeq", classId: 0x17, payload: logicMSeqPayload(name: "Night kit"), idx: 4096),
            logicProjectDataRecord(tag: "EvSq", classId: 0x17, payload: logicNoteSequencePayload([
                logicNoteEvent(tick: 960, pitch: 60), logicNoteEvent(tick: 0, pitch: 62), logicNoteEvent(tick: 15360, pitch: 64)
            ]), idx: 1024),
            // Non-note 0x17 sequence (all events fail the note check) is ignored without failing the parse.
            logicProjectDataRecord(tag: "EvSq", classId: 0x17, payload: logicNoteSequencePayload([
                logicNoteEvent(tick: 0, pitch: 60, velocity: 0)
            ]), idx: 2048),
            logicProjectDataRecord(tag: "EvSq", classId: 0x17, payload: logicNoteSequencePayload([
                logicNoteEvent(tick: 15360, pitch: 72), logicNoteEvent(tick: 15361, pitch: 74)
            ]), idx: 3072),
            // One odd leading event (velocity 0, like Nacre's Night kit) is skipped; the rest counts.
            logicProjectDataRecord(tag: "EvSq", classId: 0x17, payload: logicNoteSequencePayload([
                logicNoteEvent(tick: 0, pitch: 0, velocity: 0), logicNoteEvent(tick: 0, pitch: 36), logicNoteEvent(tick: 960, pitch: 38)
            ]), idx: 4096),
        ])
        let summary = LogicProjectDataParser.parse(data: data)
        XCTAssertEqual(summary?.trackNames, ["Smoked organ", "Celesta", "Night kit"])
        XCTAssertEqual(summary?.trackSequences.map { $0.idx }, [1024, 3072, 4096])
        XCTAssertEqual(summary?.noteSequences.count, 3)
        XCTAssertEqual(summary?.noteSequences.first { $0.idx == 1024 }?.noteCount, 3)
        XCTAssertEqual(summary?.noteSequences.first { $0.idx == 1024 }?.noteTicks, [0, 960, 15360])
        XCTAssertEqual(summary?.noteSequences.first { $0.idx == 3072 }?.noteCount, 2)
        XCTAssertEqual(summary?.noteSequences.first { $0.idx == 4096 }?.noteCount, 2)
        XCTAssertEqual(summary?.noteSequences.first { $0.idx == 4096 }?.noteTicks, [0, 960])
        XCTAssertNil(summary?.noteSequences.first { $0.idx == 2048 })
    }

    func testLogicParserBuildsTimeSignatureChangesTrackActivityAndMarkerSections() throws {
        let bundle = makeLogicFixture(trackNames: nil) // BPM 110, MetaData 3/4
        let alt = bundle.appendingPathComponent("Alternatives/000")
        let data = logicProjectDataFile([
            logicProjectDataRecord(tag: "MSeq", classId: 0x17, payload: logicMSeqPayload(name: "Smoked organ"), idx: 1024),
            logicProjectDataRecord(tag: "MSeq", classId: 0x17, payload: logicMSeqPayload(name: "Celesta"), idx: 3072),
            logicProjectDataRecord(tag: "EvSq", classId: 0x01, payload: logicTimeSignatureSequencePayload(first: (4, 2), changes: [
                (tick: 3840, numerator: 3, denomExp: 2)
            ])),
            logicProjectDataRecord(tag: "EvSq", classId: 0x16, payload: logicMarkerSequencePayload([
                logicMarkerEvent(tick: 0, link: 4),
                logicMarkerEvent(tick: 15360, link: 8)
            ])),
            logicProjectDataRecord(tag: "EvSq", classId: 0x17, payload: logicNoteSequencePayload([
                logicNoteEvent(tick: 0, pitch: 60), logicNoteEvent(tick: 960, pitch: 62), logicNoteEvent(tick: 15360, pitch: 64)
            ]), idx: 1024),
            logicProjectDataRecord(tag: "EvSq", classId: 0x17, payload: logicNoteSequencePayload([
                logicNoteEvent(tick: 15360, pitch: 72), logicNoteEvent(tick: 15361, pitch: 74)
            ]), idx: 3072),
            logicTxSqRecord(link: 4, rtf: logicMarkerRTF("Intro")),
            logicTxSqRecord(link: 8, rtf: logicMarkerRTF("Chorus")),
        ])
        try data.write(to: alt.appendingPathComponent("ProjectData"))
        let session = try LogicProjectParser.parse(bundleURL: bundle)
        XCTAssertEqual(session.timeSignatureChanges.count, 1)
        XCTAssertEqual(session.timeSignatureChanges[0].beat, 4.0, accuracy: 0.0001)
        XCTAssertEqual(session.timeSignatureChanges[0].numerator, 3)
        XCTAssertEqual(session.timeSignatureChanges[0].denominator, 4)
        XCTAssertEqual(session.timeSignatureChanges[0].timeSeconds ?? -1, 2.1818, accuracy: 0.01)
        XCTAssertEqual(session.trackActivity?.count, 2)
        let organ = session.trackActivity?.first { $0.trackName == "Smoked organ" }
        XCTAssertEqual(organ?.noteCount, 3)
        XCTAssertEqual(organ?.firstNoteBeat ?? -1, 0.0, accuracy: 0.0001)
        XCTAssertEqual(organ?.lastNoteBeat ?? -1, 16.0, accuracy: 0.0001)
        let celesta = session.trackActivity?.first { $0.trackName == "Celesta" }
        XCTAssertEqual(celesta?.noteCount, 2)
        XCTAssertEqual(celesta?.firstNoteBeat ?? -1, 16.0, accuracy: 0.0001)
        XCTAssertEqual(session.markerSectionActivity?.count, 2)
        let intro = session.markerSectionActivity?[0]
        XCTAssertEqual(intro?.markerName, "Intro")
        XCTAssertEqual(intro?.activeTracks.count, 1)
        XCTAssertEqual(intro?.activeTracks.first?.trackName, "Smoked organ")
        XCTAssertEqual(intro?.activeTracks.first?.noteCount, 2)
        let chorus = session.markerSectionActivity?[1]
        XCTAssertEqual(chorus?.markerName, "Chorus")
        XCTAssertEqual(chorus?.activeTracks.count, 2)
        XCTAssertEqual(chorus?.activeTracks.first { $0.trackName == "Celesta" }?.noteCount, 2)
        XCTAssertEqual(chorus?.activeTracks.first { $0.trackName == "Smoked organ" }?.noteCount, 1)
        let json = session.dawJSONObject(detail: "summary", trackFilter: nil)
        XCTAssertEqual((json["time_signature_changes"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual((json["time_signature_changes"] as? [[String: Any]])?.first?["numerator"] as? Int, 3)
        let activity = json["track_activity"] as? [String: Any] ?? [:]
        XCTAssertEqual((activity["tracks"] as? [[String: Any]])?.count, 2)
        let sections = activity["marker_sections"] as? [[String: Any]] ?? []
        XCTAssertEqual(sections.count, 2)
        XCTAssertEqual(sections[1]["marker_name"] as? String, "Chorus")
        XCTAssertEqual((sections[1]["active_tracks"] as? [[String: Any]])?.count, 2)
        XCTAssertNotNil(activity["basis"] as? String)
    }
}

// MARK: - v0.10 cross-validation: tempo_map + time_signature_changes marker beats/seconds + marker segment copy format

final class DAWMarkerSegmentCrossValidationV010Tests: XCTestCase {
    private func num(_ any: Any?) -> Double? {
        if let n = any as? NSNumber { return n.doubleValue }
        if let d = any as? Double { return d }
        return nil
    }

    /// Independent piecewise-constant tempo integration used to cross-check DAWLogic / DAWTempoMap output.
    private func referenceSeconds(beats: Double, changes: [(beat: Double, bpm: Double)], initialBpm: Double) -> Double {
        var t = 0.0
        var prevBeat = 0.0
        var prevBpm = initialBpm
        for change in changes.sorted(by: { $0.beat < $1.beat }) {
            if beats <= change.beat {
                return t + (beats - prevBeat) * 60.0 / prevBpm
            }
            t += (change.beat - prevBeat) * 60.0 / prevBpm
            prevBeat = change.beat
            prevBpm = change.bpm
        }
        return t + (beats - prevBeat) * 60.0 / prevBpm
    }

    func testMarkerBeatsAndSecondsWithTempoAndTimeSignatureChangesCrossValidate() throws {
        let bundle = makeLogicFixture(trackNames: nil) // MetaData: 110 BPM, 3/4 — tick-0 tempo event overrides BPM.
        let alt = bundle.appendingPathComponent("Alternatives/000")
        // Markers: tick 0, 5760 (beat 6), 15360 (beat 16), 23040 (beat 24), 38400 (beat 40).
        // Tempo: 120 BPM at tick 0, 60 BPM at tick 7680 (beat 8), 90 BPM at tick 15360 (beat 16).
        // Time signatures: 4/4 header, 3/4 at beat 8, 6/8 at beat 16, 5/4 at beat 24.
        let data = logicProjectDataFile([
            logicProjectDataRecord(tag: "MSeq", classId: 0x17, payload: logicMSeqPayload(name: "Smoked organ"), idx: 1024),
            logicProjectDataRecord(tag: "EvSq", classId: 0x16, payload: logicMarkerSequencePayload([
                logicMarkerEvent(tick: 0, link: 4),
                logicMarkerEvent(tick: 5760, link: 5),
                logicMarkerEvent(tick: 15360, link: 6),
                logicMarkerEvent(tick: 23040, link: 7),
                logicMarkerEvent(tick: 38400, link: 8)
            ])),
            logicProjectDataRecord(tag: "EvSq", classId: 0x03, payload: logicTempoSequencePayload([
                logicTempoEvent(tick: 0, bpm: 120.0),
                logicTempoEvent(tick: 7680, bpm: 60.0),
                logicTempoEvent(tick: 15360, bpm: 90.0)
            ])),
            logicProjectDataRecord(tag: "EvSq", classId: 0x01, payload: logicTimeSignatureSequencePayload(first: (4, 2), changes: [
                (tick: 7680, numerator: 3, denomExp: 2),
                (tick: 15360, numerator: 6, denomExp: 3),
                (tick: 23040, numerator: 5, denomExp: 2)
            ])),
            logicProjectDataRecord(tag: "EvSq", classId: 0x17, payload: logicNoteSequencePayload([
                logicNoteEvent(tick: 0, pitch: 60),
                logicNoteEvent(tick: 5760, pitch: 62),
                logicNoteEvent(tick: 15360, pitch: 64),
                logicNoteEvent(tick: 23040, pitch: 65),
                logicNoteEvent(tick: 38400, pitch: 67)
            ]), idx: 1024),
            logicTxSqRecord(link: 4, rtf: logicMarkerRTF("Intro")),
            logicTxSqRecord(link: 5, rtf: logicMarkerRTF("Verse1")),
            logicTxSqRecord(link: 6, rtf: logicMarkerRTF("Chorus")),
            logicTxSqRecord(link: 7, rtf: logicMarkerRTF("Bridge")),
            logicTxSqRecord(link: 8, rtf: logicMarkerRTF("Outro"))
        ])
        try data.write(to: alt.appendingPathComponent("ProjectData"))
        let session = try LogicProjectParser.parse(bundleURL: bundle)

        // Tempo map: (0 s, beat 0, 120) → (4 s, beat 8, 60) → (12 s, beat 16, 90)
        XCTAssertEqual(session.tempoMap.count, 3)
        XCTAssertEqual(session.tempoMap[0].bpm, 120.0, accuracy: 0.001)
        XCTAssertEqual(session.tempoMap[1].beat, 8.0, accuracy: 0.0001)
        XCTAssertEqual(session.tempoMap[1].timeSeconds, 4.0, accuracy: 0.0001)
        XCTAssertEqual(session.tempoMap[2].beat, 16.0, accuracy: 0.0001)
        XCTAssertEqual(session.tempoMap[2].timeSeconds, 12.0, accuracy: 0.0001)

        // Time-signature changes share the same tick/beat and tempo-map seconds conversion.
        XCTAssertEqual(session.timeSignatureChanges.count, 3)
        XCTAssertEqual(session.timeSignatureChanges.map { $0.numerator }, [3, 6, 5])
        XCTAssertEqual(session.timeSignatureChanges.map { $0.denominator }, [4, 8, 4])
        XCTAssertEqual(session.timeSignatureChanges[0].beat, 8.0, accuracy: 0.0001)
        XCTAssertEqual(session.timeSignatureChanges[0].timeSeconds ?? -1, 4.0, accuracy: 0.0001)
        XCTAssertEqual(session.timeSignatureChanges[1].beat, 16.0, accuracy: 0.0001)
        XCTAssertEqual(session.timeSignatureChanges[1].timeSeconds ?? -1, 12.0, accuracy: 0.0001)
        XCTAssertEqual(session.timeSignatureChanges[2].beat, 24.0, accuracy: 0.0001)
        XCTAssertEqual(session.timeSignatureChanges[2].timeSeconds ?? -1, 52.0 / 3.0, accuracy: 0.001)

        // Markers: beats = tick / 960; seconds = piecewise tempo integration, cross-checked against an independent reference.
        // A time signature change (e.g. 6/8) changes bar grouping, not the 960-ticks-per-quarter beat grid.
        let changes: [(beat: Double, bpm: Double)] = [(8.0, 60.0), (16.0, 90.0)]
        let expectedBeats = [0.0, 6.0, 16.0, 24.0, 40.0]
        let expectedSeconds = [0.0, 3.0, 12.0, 52.0 / 3.0, 28.0]
        XCTAssertEqual(session.markers.count, 5)
        XCTAssertEqual(session.markers.map { $0.name }, ["Intro", "Verse1", "Chorus", "Bridge", "Outro"])
        for (i, marker) in session.markers.enumerated() {
            XCTAssertEqual(marker.positionBeats ?? -1, expectedBeats[i], accuracy: 0.0001, "marker \(i) beat")
            XCTAssertEqual(marker.positionSeconds ?? -1, expectedSeconds[i], accuracy: 0.001, "marker \(i) seconds")
            XCTAssertEqual(marker.positionSeconds ?? -1, referenceSeconds(beats: expectedBeats[i], changes: changes, initialBpm: 120.0), accuracy: 0.001, "marker \(i) reference")
            XCTAssertEqual(session.seconds(fromBeats: expectedBeats[i]) ?? -1, expectedSeconds[i], accuracy: 0.001)
            XCTAssertEqual(session.beats(fromSeconds: expectedSeconds[i]) ?? -1, expectedBeats[i], accuracy: 0.001)
        }
        let map = DAWTempoMap(points: session.tempoMap)
        XCTAssertEqual(map.seconds(fromBeats: 24.0), 52.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual(map.beats(fromSeconds: 28.0), 40.0, accuracy: 0.001)
        XCTAssertEqual(map.seconds(fromBeats: 12.0), 8.0, accuracy: 0.001) // 4 s + 4 beats at 60 BPM

        // Marker sections (marker tick → next marker tick) carry the same conversions.
        let sections = session.markerSectionActivity ?? []
        XCTAssertEqual(sections.count, 5)
        XCTAssertEqual(sections[1].startBeat, 6.0, accuracy: 0.0001)
        XCTAssertEqual(sections[1].endBeat ?? -1, 16.0, accuracy: 0.0001)
        XCTAssertEqual(sections[1].startSeconds ?? -1, 3.0, accuracy: 0.001)
        XCTAssertEqual(sections[1].endSeconds ?? -1, 12.0, accuracy: 0.001)
        XCTAssertNil(sections[4].endBeat)
        XCTAssertNil(sections[4].endSeconds)

        // JSON output round-trips the same numbers (seconds rounded to 4 decimals).
        let json = session.dawJSONObject(detail: "summary", trackFilter: nil)
        let markersJSON = json["markers"] as? [[String: Any]] ?? []
        XCTAssertEqual(markersJSON.count, 5)
        XCTAssertEqual(num(markersJSON[3]["position_seconds"]) ?? -1, 17.3333, accuracy: 0.001)
        let tsJSON = json["time_signature_changes"] as? [[String: Any]] ?? []
        XCTAssertEqual(tsJSON.count, 3)
        XCTAssertEqual(tsJSON[2]["numerator"] as? Int, 5)
        XCTAssertEqual(num(tsJSON[2]["time_seconds"]) ?? -1, 17.3333, accuracy: 0.001)

        // Menu-bar marker copy text is built from the same markers.
        XCTAssertEqual(DAWMarkerSegmentFormatter.copyText(markers: session.markers, index: 1), "Verse1 (6~16박 · 3.0~12.0초)")
        XCTAssertEqual(DAWMarkerSegmentFormatter.copyText(markers: session.markers, index: 3), "Bridge (24~40박 · 17.3~28.0초)")
        XCTAssertEqual(DAWMarkerSegmentFormatter.copyText(markers: session.markers, index: 4), "Outro (40박 · 28.0초)")
    }

    func testMarkerSegmentFormatterHandlesRegionEndsMissingSecondsAndEmptyNames() {
        let markers = [
            DAWMarker(id: "m1", name: "Intro", kind: "marker", positionBeats: 0, positionSeconds: 0),
            DAWMarker(id: "m2", name: "Verse1", kind: "marker", positionBeats: 16, positionSeconds: 12.6316),
            DAWMarker(id: "m3", name: "Pull1", kind: "marker", positionBeats: 48, positionSeconds: 37.8947),
            DAWMarker(id: "m4", name: "  ", kind: "marker", positionBeats: 64, positionSeconds: 50.5263),
            DAWMarker(id: "m5", name: "Foam1", kind: "marker", positionBeats: 176, positionSeconds: 138.9474)
        ]
        XCTAssertEqual(DAWMarkerSegmentFormatter.copyText(markers: markers, index: 0), "Intro (0~16박 · 0.0~12.6초)")
        XCTAssertEqual(DAWMarkerSegmentFormatter.copyText(markers: markers, index: 1), "Verse1 (16~48박 · 12.6~37.9초)")
        XCTAssertEqual(DAWMarkerSegmentFormatter.copyText(markers: markers, index: 2), "Pull1 (48~64박 · 37.9~50.5초)")
        XCTAssertEqual(DAWMarkerSegmentFormatter.copyText(markers: markers, index: 3), "Marker (64~176박 · 50.5~138.9초)")
        XCTAssertEqual(DAWMarkerSegmentFormatter.copyText(markers: markers, index: 4), "Foam1 (176박 · 138.9초)")
        XCTAssertNil(DAWMarkerSegmentFormatter.copyText(markers: markers, index: 5))
        XCTAssertNil(DAWMarkerSegmentFormatter.copyText(markers: markers, index: -1))
        XCTAssertEqual(DAWMarkerSegmentFormatter.copyTexts(markers: markers).count, 5)

        // A region with its own end uses that end instead of the next marker.
        let region = DAWMarker(id: "r1", name: "Chorus", kind: "region", positionBeats: 16, positionSeconds: 12.0, endBeats: 40, endSeconds: 30.0)
        XCTAssertEqual(DAWMarkerSegmentFormatter.copyText(marker: region), "Chorus (16~40박 · 12.0~30.0초)")

        // Beats only / seconds only / neither.
        let beatsOnly = DAWMarker(id: "b1", name: "A", kind: "marker", positionBeats: 8)
        XCTAssertEqual(DAWMarkerSegmentFormatter.copyText(marker: beatsOnly, endBeats: 16), "A (8~16박)")
        let secondsOnly = DAWMarker(id: "s1", name: "B", kind: "marker", positionSeconds: 1.26)
        XCTAssertEqual(DAWMarkerSegmentFormatter.copyText(marker: secondsOnly, endSeconds: 2.5), "B (1.3~2.5초)")
        let bare = DAWMarker(id: "x1", name: "Solo", kind: "marker")
        XCTAssertEqual(DAWMarkerSegmentFormatter.copyText(marker: bare), "Solo")
    }
}
