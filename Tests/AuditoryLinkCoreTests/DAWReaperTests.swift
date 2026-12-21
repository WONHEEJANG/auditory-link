import XCTest
@testable import AuditoryLinkCore

let reaperFixtureText = """
<REAPER_PROJECT 0.1 "7.16/macOS-arm64" 1766225573
  TITLE "Test Song"
  TEMPO 120 4 4
  SAMPLERATE 48000 1 0
  LOOP 1
  SELECTION 10 20
  CURSOR 42.5
  MASTER_VOLUME 0.5 -0.25 1 -1 0
  MASTERMUTESOLO 0
  MASTER_FX 1
  MASTERPEAKCOL 33513868
  MARKER 1 2 "Edit Marker" 8 0 1 R {00000000-0000-0000-0000-000000000001} 0
  MARKER 2 4 "Verse" 1 255 1 B {00000000-0000-0000-0000-000000000002} 0
  MARKER 2 12 "" 1
  <MASTERFXLIST
    SHOW 0
    LASTSEL 0
    DOCKED 0
    BYPASS 0 0 0
    <VST "VST3: Master Limiter (Acme Audio)" "masterlimit.vst3" 0 "" 5678
      AAAA
    >
    WAK 0 0
  >
  <TRACK {11111111-1111-1111-1111-111111111111}
    NAME "Lead Vocal"
    PEAKCOL 33513868
    VOLPAN 0.5 -0.2 1 -1 0
    MUTESOLO 0 1 0
    SEL 0
    REC 1 1024 1 0 0 0 0 0
    NCHAN 2
    FX 1
    TRACKID {11111111-1111-1111-1111-111111111111}
    MAINSEND 1 0
    <FXCHAIN
      WNDRECT 0 0 100 100
      SHOW 0
      LASTSEL 0
      DOCKED 0
      BYPASS 1 0 0
      <VST "VST3: bx_digital V3 (Plugin Alliance)" "bx_digital V3.vst3" 0 "" 1846886468
        REAVbu5e7f4CAAAAAQAAAAAAAAACAAAAAAAAAAIAAAABAAAAAAAAAAIAAAAAAAAAIBQAAAEAAAD
        dGhpcyBpcyBtb2NrIGRhdGE=
      >
      WET 0.5 0
      FXID {22222222-2222-2222-2222-222222222222}
      <PARMENV 737:bypass 0 1 0.5 "Bypass / bx_digital V3"
        EGUID {33333333-3333-3333-3333-333333333331}
        ACT 1 -1
        VIS 0 1 1
        ARM 0
        DEFSHAPE 0 -1 -1
        PT 0 0.25 1
        PT 2 0.75 1
      >
      WAK 0 0
      BYPASS 0 0 0
      <VST "VST3: Pro-Q 4 (FabFilter)" "FabFilter Pro-Q 4.vst3" 0 "" 934538646
        lu2zN+5e7f4EAAAAAQAAAAAAAAACAAAAAAAAAAQAAAAAAAAACAAAAAAAAAACAAAAAQAAAAAAAAACAAAAAAAAAMYKAAABAAAAAAAAAA==
      >
      PRESETNAME "Program 1"
      FXID {22222222-2222-2222-2222-222222222223}
      <PARMENV 0:111 0 24 12 "Gain"
        EGUID {33333333-3333-3333-3333-333333333332}
        ACT 1 -1
        VIS 0 1 1
        ARM 0
        DEFSHAPE 0 -1 -1
        PT 0 6 0
        PT 4 12 0
      >
      WAK 0 0
      BYPASS 0 0 0
      <JS "utility/volume" "Volume Tool"
        1.0 2.0 -
      >
      WAK 0 0
    >
    <ITEM
      POSITION 0
      LENGTH 4
      LOOP 1
      MUTE 0 0
      SEL 0
      IGUID {44444444-4444-4444-4444-444444444441}
      NAME "Lead Vocal Take"
      VOLPAN 1 0 1 -1
      SOFFS 0
      <SOURCE WAVE
        FILE "Audio/vocals.wav"
      >
    >
    <ITEM
      POSITION 4
      LENGTH 2
      LOOP 0
      MUTE 1 0
      SEL 0
      IGUID {44444444-4444-4444-4444-444444444442}
      NAME "Muted Take"
      VOLPAN 1 0 1 -1
      SOFFS 0
      <SOURCE WAVE
        FILE "Audio/muted.wav"
      >
    >
    <VOLENV2
      EGUID {55555555-5555-5555-5555-555555555555}
      ACT 1 -1
      VIS 0 1 1
      ARM 0
      DEFSHAPE 0 -1 -1
      PT 0 1 0
      PT 4 0.5 0
    >
  >
  <TRACK {22222222-2222-2222-2222-222222222221}
    NAME "Drums"
    VOLPAN 1 0 1 -1 0
    MUTESOLO 0 0 0
    SEL 0
    REC 0 -1 1 0 0 0 0 0
    NCHAN 2
    FX 1
    TRACKID {22222222-2222-2222-2222-222222222221}
    AUXRECV 0 0 0.5 0.25 0 0 0 0 0 1 0 -1
    AUXRECV 2 1 0.25 0 0 0 0 0 0 1 0 -1
    MAINSEND 1 0
    <ITEM
      POSITION 0
      LENGTH 8
      LOOP 0
      MUTE 0 0
      SEL 0
      IGUID {44444444-4444-4444-4444-444444444443}
      NAME "Drums.wav"
      VOLPAN 1 0 1 -1
      SOFFS 0
      <SOURCE WAVE
        FILE "Audio/drums.wav"
      >
    >
  >
  <TRACK {33333333-3333-3333-3333-333333333331}
    NAME "Bass Synth"
    VOLPAN 1 0 1 -1 0
    MUTESOLO 1 0 0
    SEL 0
    REC 0 5088 1 0 0 0 0 0
    NCHAN 2
    FX 1
    TRACKID {33333333-3333-3333-3333-333333333331}
    MAINSEND 1 0
    <FXCHAIN
      WNDRECT 0 0 100 100
      SHOW 0
      LASTSEL 0
      DOCKED 0
      BYPASS 0 0 0
      <AU "AUi: AUSampler (Apple)" "Apple: AUSampler" 0 "" 42
        AAAA
      >
      WAK 0 0
    >
    <ITEM
      POSITION 2
      LENGTH 4
      LOOP 0
      MUTE 0 0
      SEL 0
      IGUID {44444444-4444-4444-4444-444444444444}
      NAME "Bass Line"
      VOLPAN 1 0 1 -1
      SOFFS 0
      <SOURCE MIDI
        HASDATA 1 960 QN
        E 0 90 24 64
        E 960 80 24 00
        e 480 91 30 7f
        e 960 81 30 00
        E 0 90 1c 33
        E 480 80 1c 00
      >
    >
  >
  <TRACK {44444444-4444-4444-4444-444444444445}
    NAME "FX Bus"
    VOLPAN 1 0 1 -1 0
    MUTESOLO 0 0 0
    SEL 0
    REC 0 -1 1 0 0 0 0 0
    NCHAN 2
    FX 1
    TRACKID {44444444-4444-4444-4444-444444444445}
    AUXRECV 0 0 1 0 0 0 0 0 0 1 0 -1
    MAINSEND 1 0
  >
>
"""

final class DAWReaperParserTests: XCTestCase {
    private func parseFixture() throws -> DAWSession {
        let url = writeTempFileText(reaperFixtureText, name: "test_song.rpp")
        return try REAPERProjectParser.parse(url: url)
    }

    func testProjectGlobalsMasterAndMarkers() throws {
        let url = writeTempFileText(reaperFixtureText, name: "test_song.rpp")
        let session = try REAPERProjectParser.parse(url: url)
        XCTAssertEqual(session.adapterId, "reaper")
        XCTAssertEqual(session.dawName, "REAPER")
        XCTAssertEqual(session.dawVersion, "7.16/macOS-arm64")
        XCTAssertEqual(session.projectName, "Test Song")
        XCTAssertEqual(session.projectPath, url.path)
        XCTAssertEqual(session.projectFormat, "rpp")
        XCTAssertEqual(session.tempoBpm, 120.0)
        XCTAssertEqual(session.timeSignature, DAWTimeSignature(numerator: 4, denominator: 4))
        XCTAssertEqual(session.sampleRateHz, 48000.0)
        XCTAssertEqual(session.playhead?.seconds, 42.5)
        XCTAssertEqual(session.playhead?.beat ?? -1, 85.0, accuracy: 0.001)
        XCTAssertEqual(session.selection?.startSeconds, 10.0)
        XCTAssertEqual(session.selection?.endSeconds, 20.0)
        XCTAssertEqual(session.selection?.startBeat ?? -1, 20.0, accuracy: 0.001)
        XCTAssertEqual(session.loop?.enabled, true)
        XCTAssertEqual(session.loop?.startSeconds, 10.0)
        XCTAssertEqual(session.loop?.endSeconds, 20.0)

        XCTAssertEqual(session.markers.count, 2)
        let marker = session.markers.first { $0.kind == "marker" }
        XCTAssertEqual(marker?.name, "Edit Marker")
        XCTAssertEqual(marker?.positionSeconds, 2.0)
        XCTAssertEqual(marker?.positionBeats ?? -1, 4.0, accuracy: 0.001)
        let region = session.markers.first { $0.kind == "region" }
        XCTAssertEqual(region?.name, "Verse")
        XCTAssertEqual(region?.positionSeconds, 4.0)
        XCTAssertEqual(region?.endSeconds, 12.0)
        XCTAssertEqual(region?.color, "#0000ff")

        let master = try XCTUnwrap(session.master)
        XCTAssertEqual(master.type, "master")
        XCTAssertEqual(master.alias, "Main Mix")
        XCTAssertEqual(master.volumeDb ?? 99, -6.02, accuracy: 0.01)
        XCTAssertEqual(master.pan ?? 99, -0.25, accuracy: 0.0001)
        XCTAssertEqual(master.color, "#8c61ff")
        XCTAssertEqual(master.plugins.count, 1)
        XCTAssertEqual(master.plugins[0].name, "Master Limiter")
        XCTAssertEqual(master.plugins[0].manufacturer, "Acme Audio")
        XCTAssertEqual(master.plugins[0].format, "VST3")
        XCTAssertFalse(master.plugins[0].bypassed)
    }

    func testTracksMixerPluginsSendsClipsAndAutomation() throws {
        let session = try parseFixture()
        XCTAssertEqual(session.tracks.count, 4)

        let lead = session.tracks[0]
        XCTAssertEqual(lead.id, "11111111-1111-1111-1111-111111111111")
        XCTAssertEqual(lead.index, 1)
        XCTAssertEqual(lead.name, "Lead Vocal")
        XCTAssertEqual(lead.type, "audio")
        XCTAssertEqual(lead.alias, "Audio 1")
        XCTAssertFalse(lead.muted)
        XCTAssertTrue(lead.soloed)
        XCTAssertTrue(lead.armed)
        XCTAssertEqual(lead.volumeDb ?? 99, -6.02, accuracy: 0.01)
        XCTAssertEqual(lead.pan ?? 99, -0.2, accuracy: 0.0001)
        XCTAssertEqual(lead.color, "#8c61ff")
        XCTAssertEqual(lead.inputRouting, "stereo 1/2")
        XCTAssertEqual(lead.outputRouting, "master")

        // Plugins: VST3 bypassed, VST3 active with preset, JS with slider params
        XCTAssertEqual(lead.plugins.count, 3)
        XCTAssertEqual(lead.plugins[0].name, "bx_digital V3")
        XCTAssertEqual(lead.plugins[0].manufacturer, "Plugin Alliance")
        XCTAssertEqual(lead.plugins[0].format, "VST3")
        XCTAssertTrue(lead.plugins[0].bypassed)
        XCTAssertEqual(lead.plugins[1].name, "Pro-Q 4")
        XCTAssertEqual(lead.plugins[1].manufacturer, "FabFilter")
        XCTAssertFalse(lead.plugins[1].bypassed)
        XCTAssertEqual(lead.plugins[1].presetName, "Program 1")
        let gain = try XCTUnwrap(lead.plugins[1].parameters.first { $0.name == "Gain" })
        XCTAssertEqual(gain.index, 0)
        XCTAssertEqual(gain.minValue, 0)
        XCTAssertEqual(gain.maxValue, 24)
        XCTAssertEqual(gain.defaultValue, 12)
        XCTAssertEqual(lead.plugins[2].name, "Volume Tool")
        XCTAssertEqual(lead.plugins[2].format, "JS")
        XCTAssertEqual(lead.plugins[2].manufacturer, "Cockos")
        XCTAssertEqual(lead.plugins[2].parameters.map { $0.value ?? -1 }, [1.0, 2.0])

        // Sends: AUXRECV on receiving tracks mapped back to source track sends
        XCTAssertEqual(lead.sends.count, 2)
        XCTAssertEqual(lead.sends[0].destination, "Drums")
        XCTAssertEqual(lead.sends[0].destinationTrackId, "22222222-2222-2222-2222-222222222221")
        XCTAssertEqual(lead.sends[0].mode, "post_fader")
        XCTAssertFalse(lead.sends[0].preFader)
        XCTAssertEqual(lead.sends[0].levelDb ?? 99, -6.02, accuracy: 0.01)
        XCTAssertEqual(lead.sends[1].destination, "FX Bus")
        XCTAssertEqual(lead.sends[1].levelDb ?? 99, 0.0, accuracy: 0.001)

        // Clips
        XCTAssertEqual(lead.clips.count, 2)
        XCTAssertEqual(lead.clips[0].name, "Lead Vocal Take")
        XCTAssertEqual(lead.clips[0].type, "audio")
        XCTAssertEqual(lead.clips[0].startSeconds, 0.0)
        XCTAssertEqual(lead.clips[0].lengthSeconds, 4.0)
        XCTAssertEqual(lead.clips[0].startBeat, 0.0)
        XCTAssertEqual(lead.clips[0].lengthBeats, 8.0)
        XCTAssertFalse(lead.clips[0].muted)
        XCTAssertEqual(lead.clips[0].looped, true)
        XCTAssertEqual(lead.clips[0].sourceFile, "Audio/vocals.wav")
        XCTAssertEqual(lead.clips[1].name, "Muted Take")
        XCTAssertTrue(lead.clips[1].muted)

        // Automation lanes: VOLENV2 + two PARMENV plugin envelopes
        XCTAssertEqual(lead.automation.count, 3)
        let volumeLane = try XCTUnwrap(lead.automation.first { $0.name == "volume" })
        XCTAssertEqual(volumeLane.pointCount, 2)
        XCTAssertEqual(volumeLane.points[1].value, 0.5)
        XCTAssertEqual(volumeLane.points[1].timeSeconds, 4.0)
        XCTAssertEqual(volumeLane.points[1].timeBeats ?? -1, 8.0, accuracy: 0.001)
        XCTAssertTrue(lead.automation.contains { $0.name == "Pro-Q 4: Gain" })

        let drums = session.tracks[1]
        XCTAssertEqual(drums.name, "Drums")
        XCTAssertEqual(drums.type, "audio")
        XCTAssertEqual(drums.inputRouting, "none")
        XCTAssertEqual(drums.sends.count, 0)

        let bass = session.tracks[2]
        XCTAssertEqual(bass.name, "Bass Synth")
        XCTAssertEqual(bass.type, "instrument")
        XCTAssertEqual(bass.alias, "MIDI 3")
        XCTAssertTrue(bass.muted)
        XCTAssertFalse(bass.armed)
        XCTAssertEqual(bass.inputRouting, "all_midi_inputs")
        XCTAssertEqual(bass.plugins.count, 1)
        XCTAssertEqual(bass.plugins[0].name, "AUSampler")
        XCTAssertEqual(bass.plugins[0].manufacturer, "Apple")
        XCTAssertEqual(bass.plugins[0].format, "AU")
        XCTAssertEqual(bass.plugins[0].isInstrument, true)
        // Sends: pre-FX send from Bass Synth to Drums
        XCTAssertEqual(bass.sends.count, 1)
        XCTAssertEqual(bass.sends[0].destination, "Drums")
        XCTAssertEqual(bass.sends[0].mode, "pre_fx")
        XCTAssertTrue(bass.sends[0].preFader)
        XCTAssertEqual(bass.sends[0].levelDb ?? 99, -12.04, accuracy: 0.02)

        let bus = session.tracks[3]
        XCTAssertEqual(bus.name, "FX Bus")
        XCTAssertEqual(bus.type, "bus")
        XCTAssertEqual(bus.alias, "Bus 4")

        // MIDI clip + notes [pitch, velocity, startBeat, durationBeats, channel]
        XCTAssertEqual(bass.clips.count, 1)
        let midiClip = bass.clips[0]
        XCTAssertEqual(midiClip.name, "Bass Line")
        XCTAssertEqual(midiClip.type, "midi")
        XCTAssertEqual(midiClip.startSeconds, 2.0)
        XCTAssertEqual(midiClip.startBeat ?? -1, 4.0, accuracy: 0.001)
        XCTAssertEqual(midiClip.lengthBeats ?? -1, 8.0, accuracy: 0.001)
        XCTAssertEqual(midiClip.noteCount, 3)
        XCTAssertEqual(bass.midiNoteCount, 3)
        let notes = bass.allNotes()
        XCTAssertEqual(notes.count, 3)
        XCTAssertEqual(notes[0].pitch, 36)
        XCTAssertEqual(notes[0].velocity, 100)
        XCTAssertEqual(notes[0].startBeat, 4.0, accuracy: 0.0001)
        XCTAssertEqual(notes[0].durationBeats, 1.0, accuracy: 0.0001)
        XCTAssertEqual(notes[0].channel, 1)
        XCTAssertEqual(notes[1].pitch, 48)
        XCTAssertEqual(notes[1].velocity, 127)
        XCTAssertEqual(notes[1].startBeat, 5.5, accuracy: 0.0001)
        XCTAssertEqual(notes[1].durationBeats, 1.0, accuracy: 0.0001)
        XCTAssertEqual(notes[1].channel, 2)
        XCTAssertEqual(notes[2].pitch, 28)
        XCTAssertEqual(notes[2].velocity, 51)
        XCTAssertEqual(notes[2].startBeat, 6.5, accuracy: 0.0001)
        XCTAssertEqual(notes[2].durationBeats, 0.5, accuracy: 0.0001)
        XCTAssertEqual(notes[2].channel, 1)
        // Compact tuple order: [pitch, velocity, startBeat, durationBeats, channel]
        let tuple = notes[1].arrayValue
        XCTAssertEqual(tuple[0] as? Int, 48)
        XCTAssertEqual(tuple[1] as? Int, 127)
        XCTAssertEqual((tuple[2] as? Double) ?? -1, 5.5, accuracy: 0.0001)
        XCTAssertEqual((tuple[3] as? Double) ?? -1, 1.0, accuracy: 0.0001)
        XCTAssertEqual(tuple[4] as? Int, 2)
    }

    func testFoldersAndParentDepth() throws {
        let text = """
        <REAPER_PROJECT 0.1 "7.0/macOS-arm64" 1
          TEMPO 100 3 4
          <TRACK {AAAAAAAA-0000-0000-0000-000000000001}
            NAME "Folder Drums"
            ISBUS 1 1
            VOLPAN 1 0 1 -1 0
            MUTESOLO 0 0 0
            TRACKID {AAAAAAAA-0000-0000-0000-000000000001}
            MAINSEND 1 0
          >
          <TRACK {AAAAAAAA-0000-0000-0000-000000000002}
            NAME "Kick"
            ISBUS 2 -1
            VOLPAN 1 0 1 -1 0
            MUTESOLO 0 0 0
            TRACKID {AAAAAAAA-0000-0000-0000-000000000002}
            MAINSEND 1 0
          >
        >
        """
        let session = try REAPERProjectParser.parse(text: text, filePath: "/tmp/folder.rpp")
        XCTAssertEqual(session.tracks.count, 2)
        XCTAssertEqual(session.tracks[0].type, "bus")
        XCTAssertEqual(session.tracks[0].folderDepth, 0)
        XCTAssertEqual(session.tracks[1].parentId, "AAAAAAAA-0000-0000-0000-000000000001")
        XCTAssertEqual(session.tracks[1].folderDepth, 1)
        XCTAssertEqual(session.timeSignature, DAWTimeSignature(numerator: 3, denominator: 4))
        XCTAssertEqual(session.projectName, "folder")
    }

    func testMalformedRPPRejected() {
        XCTAssertThrowsError(try REAPERProjectParser.parse(text: "not an rpp file")) { error in
            guard case DAWParseError.invalidFormat = error else { return XCTFail("expected invalidFormat, got \(error)") }
        }
        XCTAssertThrowsError(try REAPERProjectParser.parse(text: "<OTHER_PROJECT>\n>")) { error in
            guard case DAWParseError.invalidFormat = error else { return XCTFail("expected invalidFormat, got \(error)") }
        }
        XCTAssertThrowsError(try REAPERProjectParser.parse(url: URL(fileURLWithPath: "/nonexistent/missing.rpp"))) { error in
            guard case DAWParseError.fileNotFound = error else { return XCTFail("expected fileNotFound, got \(error)") }
        }
    }
}

final class REAPERAdapterLiveTests: XCTestCase {
    private let liveResponse = """
    TRANSPORT\t1\t15.5\t1\t0:15.500\t2.1.50
    BEATPOS\t1\t15.5\t31.0\t8\t1.0\t4\t4
    NTRACK\t4
    TRACK\t0\tMASTER\t0\t0.5\t-0.25\t-30\t0\t1\t0\t0\t0\t0\t0xff8c61ff
    TRACK\t1\tLead Vocal Live\t24\t0.25\t-0.5\t-60\t0\t1\t0\t1\t0\t0\t0xff00ff00
    TRACK\t2\tDrums\t8\t1\t0\t-120\t0\t1\t0\t0\t0\t0\t0
    MARKER\tIntro\t1\t0\t0
    REGION\tChorus\t2\t8\t16\t0
    GET/REPEAT\t1
    """

    func testWebRemoteMergesLiveStateIntoProjectSession() throws {
        let fileURL = writeTempFileText(reaperFixtureText, name: "merge.rpp")
        let http = FakeDAWHTTPTransport()
        http.getHandler = { url in
            XCTAssertTrue(url.absoluteString.contains("/_/;TRANSPORT;BEATPOS"))
            return DAWHTTPResponse(status: 200, body: Data(self.liveResponse.utf8))
        }
        let adapter = REAPERAdapter(projectPath: fileURL.path, webBaseURL: URL(string: "http://127.0.0.1:8080")!, httpTransport: http)
        let result = adapter.load()
        let session = try XCTUnwrap(result.session)
        XCTAssertTrue(result.probe.connected)
        XCTAssertTrue(result.probe.live)
        XCTAssertEqual(result.probe.source, "project_file")
        XCTAssertTrue(session.live)
        XCTAssertEqual(session.transport?.state, "playing")
        XCTAssertEqual(session.transport?.playing, true)
        XCTAssertEqual(session.playhead?.seconds, 15.5)
        XCTAssertEqual(session.playhead?.beat, 31.0)
        XCTAssertEqual(session.playhead?.bar, 8)
        XCTAssertEqual(session.timeSignature, DAWTimeSignature(numerator: 4, denominator: 4))
        XCTAssertEqual(session.loop?.enabled, true)
        // File-based project data is preserved while live fields are overlaid.
        XCTAssertEqual(session.tempoBpm, 120.0)
        XCTAssertEqual(session.tracks.count, 4)
        let lead = session.tracks[0]
        XCTAssertEqual(lead.name, "Lead Vocal Live")
        XCTAssertEqual(lead.muted, true)       // flags 24 = 8(muted) + 16(soloed)
        XCTAssertEqual(lead.soloed, true)
        XCTAssertEqual(lead.volumeDb ?? 99, -12.04, accuracy: 0.02)
        XCTAssertEqual(lead.pan ?? 99, -0.5, accuracy: 0.0001)
        XCTAssertEqual(lead.peakDb ?? 99, -6.0, accuracy: 0.001)
        XCTAssertEqual(lead.color, "#00ff00")
        XCTAssertEqual(lead.plugins.count, 3, "file-parsed plugins survive live merge")
        XCTAssertEqual(lead.clips.count, 2)
        let drums = session.tracks[1]
        XCTAssertEqual(drums.name, "Drums")
        XCTAssertEqual(drums.muted, true)
        XCTAssertEqual(drums.volumeDb ?? 99, 0.0, accuracy: 0.001)
        let master = try XCTUnwrap(session.master)
        XCTAssertEqual(master.peakDb ?? 99, -3.0, accuracy: 0.001)
        XCTAssertEqual(master.volumeDb ?? 99, -6.02, accuracy: 0.01)
        XCTAssertEqual(master.plugins.count, 1)
        // File markers are kept when the project file already has them.
        XCTAssertEqual(session.markers.count, 2)
        XCTAssertTrue(result.warnings.isEmpty)
    }

    func testWebRemoteOnlyBuildsLiveSession() throws {
        let http = FakeDAWHTTPTransport()
        http.getHandler = { _ in DAWHTTPResponse(status: 200, body: Data(self.liveResponse.utf8)) }
        let adapter = REAPERAdapter(projectPath: nil, webBaseURL: URL(string: "http://127.0.0.1:8080")!, httpTransport: http)
        let result = adapter.load()
        let session = try XCTUnwrap(result.session)
        XCTAssertEqual(result.probe.source, "reaper_web_remote")
        XCTAssertTrue(result.probe.live)
        XCTAssertEqual(session.source, "reaper_web_remote")
        XCTAssertTrue(session.live)
        // Remote TRACK lines come for master(0), track 1 and 2 → two user tracks
        XCTAssertEqual(session.tracks.count, 2)
        XCTAssertEqual(session.tracks.map { $0.index }, [1, 2])
        XCTAssertEqual(session.tracks[0].name, "Lead Vocal Live")
        XCTAssertEqual(session.tracks[1].name, "Drums")
        // flags 24 = muted(8) + soloed(16); record-arm(64) is not set
        XCTAssertEqual(session.tracks[0].armed, false)
        XCTAssertEqual(session.tracks[0].muted, true)
        XCTAssertEqual(session.tracks[0].soloed, true)
        XCTAssertEqual(session.tracks[0].volumeDb ?? 99, -12.04, accuracy: 0.02)
        XCTAssertEqual(session.tracks[1].muted, true)
        XCTAssertEqual(session.master?.peakDb ?? 99, -3.0, accuracy: 0.001)
        XCTAssertEqual(session.markers.count, 2)
        XCTAssertEqual(session.loop?.enabled, true)
        XCTAssertEqual(session.playhead?.beat, 31.0)
        XCTAssertFalse(session.warnings.isEmpty)
    }

    func testUnreachableWebRemoteKeepsProjectFileWithWarning() throws {
        let fileURL = writeTempFileText(reaperFixtureText, name: "fallback.rpp")
        let http = FakeDAWHTTPTransport()
        http.getHandler = { _ in DAWHTTPResponse(status: 0, body: Data(), error: "connection refused") }
        let adapter = REAPERAdapter(projectPath: fileURL.path, webBaseURL: URL(string: "http://127.0.0.1:8080")!, httpTransport: http)
        let result = adapter.load()
        let session = try XCTUnwrap(result.session)
        XCTAssertTrue(result.probe.connected)
        XCTAssertFalse(result.probe.live)
        XCTAssertFalse(session.live)
        XCTAssertEqual(session.tempoBpm, 120.0)
        XCTAssertTrue(result.warnings.contains { $0.contains("Web Remote 연결 실패") })
        XCTAssertEqual(result.probe.diagnostics["web_remote_connected"] as? Bool, false)
    }

    func testMissingAndMalformedProjectDiagnostics() throws {
        let missing = REAPERAdapter(projectPath: "/nonexistent/song.rpp", webBaseURL: nil, httpTransport: FakeDAWHTTPTransport())
        let missingResult = missing.load()
        XCTAssertNil(missingResult.session)
        XCTAssertFalse(missingResult.probe.connected)
        XCTAssertEqual(missingResult.probe.state, "project_file_missing")
        XCTAssertNotNil(missingResult.probe.message)

        let badURL = writeTempFileText("this is not an rpp", name: "bad.rpp")
        let bad = REAPERAdapter(projectPath: badURL.path, webBaseURL: nil, httpTransport: FakeDAWHTTPTransport())
        let badResult = bad.load()
        XCTAssertNil(badResult.session)
        XCTAssertEqual(badResult.probe.state, "parse_error")

        let none = REAPERAdapter(projectPath: nil, webBaseURL: nil, httpTransport: FakeDAWHTTPTransport())
        let noneResult = none.load()
        XCTAssertEqual(noneResult.probe.state, "not_configured")
        XCTAssertFalse(noneResult.probe.connected)
    }
}

// MARK: - v0.5: REAPER tempo map (TEMPOENVEX)

final class REAPERTempoMapTests: XCTestCase {
    private let tempoMapFixture = """
    <REAPER_PROJECT 0.1 "7.16/macOS-arm64" 1766225573
      TITLE "Tempo Map"
      TEMPO 120 4 4
      SAMPLERATE 48000 1 0
      CURSOR 10
      SELECTION 2 6
      LOOP 0
      MASTER_VOLUME 1 0 1 -1 0
      MARKER 1 4 "Drop" 0
      <TEMPOENVEX
        EGUID {77777777-7777-7777-7777-777777777777}
        ACT 1 -1
        VIS 0 1 1
        ARM 0
        DEFSHAPE 0 -1 -1
        PT 0 120 0
        PT 4 90 0
        PT 8 140 0
      >
      <TRACK {11111111-1111-1111-1111-111111111111}
        NAME "Piano"
        VOLPAN 1 0 1 -1 0
        MUTESOLO 0 0 0
        TRACKID {11111111-1111-1111-1111-111111111111}
        MAINSEND 1 0
        <ITEM
          POSITION 4
          LENGTH 4
          LOOP 0
          MUTE 0 0
          IGUID {44444444-4444-4444-4444-444444444441}
          NAME "Tempo Clip"
          <SOURCE MIDI
            HASDATA 0 960 QN
            E 0 90 3c 64
            E 960 80 3c 00
          >
        >
        <VOLENV2
          EGUID {55555555-5555-5555-5555-555555555555}
          ACT 1 -1
          PT 4 1 0
          PT 8 0.5 0
        >
      >
    >
    """

    func testTempoEnvBuildsPiecewiseTempoMapAndConvertsTimes() throws {
        let session = try REAPERProjectParser.parse(text: tempoMapFixture, filePath: "/tmp/tempomap.rpp")
        XCTAssertEqual(session.tempoBpm ?? -1, 120.0, accuracy: 0.0001)
        XCTAssertEqual(session.tempoMap.count, 3)
        // 0s @120, 4s @90 (8 beats), 8s @140 (8 + 6 = 14 beats)
        XCTAssertEqual(session.tempoMap[0].timeSeconds, 0, accuracy: 0.0001)
        XCTAssertEqual(session.tempoMap[0].beat, 0, accuracy: 0.0001)
        XCTAssertEqual(session.tempoMap[0].bpm, 120, accuracy: 0.0001)
        XCTAssertEqual(session.tempoMap[1].timeSeconds, 4, accuracy: 0.0001)
        XCTAssertEqual(session.tempoMap[1].beat, 8, accuracy: 0.0001)
        XCTAssertEqual(session.tempoMap[1].bpm, 90, accuracy: 0.0001)
        XCTAssertEqual(session.tempoMap[2].timeSeconds, 8, accuracy: 0.0001)
        XCTAssertEqual(session.tempoMap[2].beat, 14, accuracy: 0.0001)
        XCTAssertEqual(session.tempoMap[2].bpm, 140, accuracy: 0.0001)

        // CURSOR 10s -> 14 + 2 * 140 / 60
        XCTAssertEqual(session.playhead?.seconds ?? -1, 10, accuracy: 0.0001)
        XCTAssertEqual(session.playhead?.beat ?? -1, 18.6666667, accuracy: 0.0001)
        // SELECTION 2..6 -> beats 4 .. (8 + 2 * 90 / 60 = 11)
        XCTAssertEqual(session.selection?.startBeat ?? -1, 4, accuracy: 0.0001)
        XCTAssertEqual(session.selection?.endBeat ?? -1, 11, accuracy: 0.0001)
        // MARKER at 4s -> beat 8
        XCTAssertEqual(session.markers.count, 1)
        XCTAssertEqual(session.markers[0].positionBeats ?? -1, 8, accuracy: 0.0001)

        // Clip POSITION 4 LENGTH 4 spans 90 BPM (8 -> 14 beats): length = 6 beats
        let clip = session.tracks[0].clips[0]
        XCTAssertEqual(clip.startBeat ?? -1, 8, accuracy: 0.0001)
        XCTAssertEqual(clip.lengthBeats ?? -1, 6, accuracy: 0.0001)
        XCTAssertEqual(clip.lengthSeconds ?? -1, 4, accuracy: 0.0001)

        // MIDI note stays in musical beats (ticks/PPQ), independent of the tempo map.
        let notes = clip.notes
        XCTAssertEqual(notes.count, 1)
        XCTAssertEqual(notes[0].startBeat, 8, accuracy: 0.0001)
        XCTAssertEqual(notes[0].durationBeats, 1, accuracy: 0.0001)

        // Automation envelope points convert seconds -> beats with the map: 4s -> 8, 8s -> 14.
        let lane = session.tracks[0].automation[0]
        XCTAssertEqual(lane.points.count, 2)
        XCTAssertEqual(lane.points[0].timeBeats ?? -1, 8, accuracy: 0.0001)
        XCTAssertEqual(lane.points[1].timeBeats ?? -1, 14, accuracy: 0.0001)
    }

    func testNoTempoEnvMatchesSingleTempoBehaviour() throws {
        let session = try REAPERProjectParser.parse(text: reaperFixtureText)
        // Existing fixture has no <TEMPOENVEX>: single point at 120 BPM, unchanged conversions.
        XCTAssertEqual(session.tempoMap.count, 1)
        XCTAssertEqual(session.tempoMap[0].bpm, 120, accuracy: 0.0001)
        XCTAssertEqual(session.playhead?.beat ?? -1, 85.0, accuracy: 0.0001) // CURSOR 42.5s @120
        let bass = try XCTUnwrap(session.tracks.first(where: { $0.name == "Bass Synth" }))
        let midiClip = try XCTUnwrap(bass.clips.first(where: { $0.type == "midi" }))
        XCTAssertEqual(midiClip.startBeat ?? -1, 4.0, accuracy: 0.0001)
        XCTAssertEqual(midiClip.lengthBeats ?? -1, 8.0, accuracy: 0.0001)
    }

    func testSinglePointTempoEnvEqualsGlobalTempo() throws {
        let text = """
        <REAPER_PROJECT 0.1 "7.16/macOS-arm64" 1
          TEMPO 100 4 4
          CURSOR 6
          <TEMPOENVEX
            EGUID {77777777-7777-7777-7777-777777777771}
            ACT 1 -1
            PT 0 100 0
          >
        >
        """
        let session = try REAPERProjectParser.parse(text: text)
        XCTAssertEqual(session.tempoMap.count, 1)
        XCTAssertEqual(session.tempoMap[0].bpm, 100, accuracy: 0.0001)
        XCTAssertEqual(session.tempoBpm ?? -1, 100, accuracy: 0.0001)
        XCTAssertEqual(session.playhead?.beat ?? -1, 10.0, accuracy: 0.0001) // 6s @100
    }

    func testInvalidAndUnsortedTempoPointsAreSanitized() throws {
        let text = """
        <REAPER_PROJECT 0.1 "7.16/macOS-arm64" 1
          TEMPO 120 4 4
          <TEMPOENVEX
            EGUID {77777777-7777-7777-7777-777777777772}
            PT 8 140 0
            PT 4 0 0
            PT 6 -20 0
            PT nope 100 0
            PT 0 120 0
            PT 4 60 0
          >
        >
        """
        let session = try REAPERProjectParser.parse(text: text)
        // Valid points: 0s@120, 4s@60 (later duplicate at 4s wins), 8s@140; 0/-20/non-numeric skipped.
        XCTAssertEqual(session.tempoMap.count, 3)
        XCTAssertEqual(session.tempoMap[0].timeSeconds, 0, accuracy: 0.0001)
        XCTAssertEqual(session.tempoMap[1].timeSeconds, 4, accuracy: 0.0001)
        XCTAssertEqual(session.tempoMap[1].beat, 8, accuracy: 0.0001)
        XCTAssertEqual(session.tempoMap[1].bpm, 60, accuracy: 0.0001)
        XCTAssertEqual(session.tempoMap[2].timeSeconds, 8, accuracy: 0.0001)
        XCTAssertEqual(session.tempoMap[2].beat, 12, accuracy: 0.0001) // 8 + 4s * 60/60
        XCTAssertEqual(session.tempoMap[2].bpm, 140, accuracy: 0.0001)
        XCTAssertEqual(session.tempoBpm ?? -1, 120, accuracy: 0.0001)
    }

    func testTempoMapWithoutPointAtZeroUsesGlobalTempoFirstSegment() throws {
        let text = """
        <REAPER_PROJECT 0.1 "7.16/macOS-arm64" 1
          TEMPO 120 4 4
          CURSOR 5
          <TEMPOENVEX
            EGUID {77777777-7777-7777-7777-777777777773}
            PT 2 150 0
          >
        >
        """
        let session = try REAPERProjectParser.parse(text: text)
        XCTAssertEqual(session.tempoMap.count, 2)
        XCTAssertEqual(session.tempoMap[0].timeSeconds, 0, accuracy: 0.0001)
        XCTAssertEqual(session.tempoMap[0].bpm, 120, accuracy: 0.0001)
        XCTAssertEqual(session.tempoMap[1].beat, 4, accuracy: 0.0001) // 2s @120
        // 5s -> 4 + 3 * 150/60 = 11.5 beats
        XCTAssertEqual(session.playhead?.beat ?? -1, 11.5, accuracy: 0.0001)
    }
}

final class DAWTempoMapTests: XCTestCase {
    func testInverseConversionsAndExtrapolation() {
        let map = DAWTempoMap(baseBpm: 120, rawPoints: [(0, 120, nil), (4, 90, 0), (8, 140, nil)])
        XCTAssertEqual(map.baseBpm, 120, accuracy: 0.0001)
        XCTAssertFalse(map.isSingleTempo)
        for s in [0.0, 1.5, 4.0, 5.0, 8.0, 10.25, 30.0] {
            let b = map.beats(fromSeconds: s)
            XCTAssertEqual(map.seconds(fromBeats: b), s, accuracy: 0.000001, "round-trip failed at \(s)s")
        }
        // Before the first point (negative time) extrapolates with the base tempo.
        XCTAssertEqual(map.beats(fromSeconds: -1.0), -2.0, accuracy: 0.0001)
        XCTAssertEqual(map.seconds(fromBeats: map.beats(fromSeconds: 12.0)), 12.0, accuracy: 0.000001)
    }

    func testEmptyAndInvalidPointsFallBackToBaseTempo() {
        let map = DAWTempoMap(baseBpm: 100, rawPoints: [(-1, 90, nil), (2, 0, nil), (Double.infinity, 80, nil)])
        XCTAssertEqual(map.points.count, 1)
        XCTAssertTrue(map.isSingleTempo)
        XCTAssertEqual(map.points[0].bpm, 100, accuracy: 0.0001)
        XCTAssertEqual(map.beats(fromSeconds: 6), 10.0, accuracy: 0.0001)
        let invalidBase = DAWTempoMap(baseBpm: -5, rawPoints: [])
        XCTAssertEqual(invalidBase.baseBpm, 120, accuracy: 0.0001)
    }

    func testSessionDawJSONExposesTempoMap() {
        let map = DAWTempoMap(baseBpm: 120, rawPoints: [(0, 120, nil), (4, 90, 0), (8, 140, nil)])
        let session = DAWSession(adapterId: "reaper", dawName: "REAPER", source: "project_file", tempoBpm: map.baseBpm, tempoMap: map.points)
        let json = session.dawJSONObject(detail: "summary", trackFilter: nil)
        let tm = json["tempo_map"] as? [[String: Any]]
        XCTAssertEqual(tm?.count, 3)
        XCTAssertEqual(tm?[1]["time_seconds"] as? Double ?? -1, 4, accuracy: 0.0001)
        XCTAssertEqual(tm?[1]["beat"] as? Double ?? -1, 8, accuracy: 0.0001)
        XCTAssertEqual(tm?[1]["bpm"] as? Double ?? -1, 90, accuracy: 0.0001)

        let single = DAWSession(adapterId: "reaper", dawName: "REAPER", source: "project_file", tempoBpm: 120)
        let singleJSON = single.dawJSONObject(detail: "summary", trackFilter: nil)
        XCTAssertTrue(singleJSON["tempo_map"] is NSNull)
    }
}
