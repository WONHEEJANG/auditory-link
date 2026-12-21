import XCTest
@testable import AuditoryLinkCore

let alsFixtureXML = """
<?xml version="1.0" encoding="UTF-8"?>
<Ableton Creator="Ableton Live 12.0.1" MajorVersion="5" MinorVersion="11" SchemaChangeCount="3" Version="12.0.1">
  <LiveSet>
    <Tracks>
      <AudioTrack Id="2">
        <Name><EffectiveName Value="Kick In"/><UserName Value="Kick In"/></Name>
        <Color Value="16711680"/>
        <TrackGroupId Value="-1"/>
        <TrackDelay><Value Value="-0.5"/><IsValueSampleBased Value="false"/></TrackDelay>
        <Freeze Value="false"/>
        <DeviceChain>
          <AudioInputRouting><Target Value="AudioIn/External/S0"/><UpperDisplayString Value="Ext. In"/><LowerDisplayString Value="1/2"/></AudioInputRouting>
          <AudioOutputRouting><Target Value="AudioOut/Master"/><UpperDisplayString Value="Master"/><LowerDisplayString Value=""/></AudioOutputRouting>
          <Mixer>
            <On><Manual Value="true"/></On>
            <Volume><Manual Value="0.5"/><AutomationTarget Id="16136"/></Volume>
            <Pan><Manual Value="-0.3"/></Pan>
            <Speaker><Manual Value="true"/></Speaker>
            <SoloSink Value="true"/>
            <Sends>
              <TrackSendHolder Id="0">
                <Send><Manual Value="0.25"/></Send>
                <EnabledByUser Value="true"/>
              </TrackSendHolder>
              <TrackSendHolder Id="1">
                <Send><Manual Value="0.0003162277571"/></Send>
                <EnabledByUser Value="true"/>
              </TrackSendHolder>
            </Sends>
          </Mixer>
          <MainSequencer>
            <ClipTimeable>
              <ArrangerAutomation>
                <Events>
                  <AudioClip Id="10">
                    <Name Value="Kick Loop"/>
                    <Time Value="4"/>
                    <Duration Value="8"/>
                    <Disabled Value="false"/>
                    <Loop><LoopOn Value="true"/></Loop>
                    <Color Value="14"/>
                    <WarpMode Value="4"/>
                    <PitchCoarse Value="2"/>
                    <PitchFine Value="-50"/>
                    <SampleRef><FileRef><RelativePath Value="Samples/Kick.wav"/></FileRef><DefaultSampleRate Value="48000"/></SampleRef>
                  </AudioClip>
                </Events>
              </ArrangerAutomation>
            </ClipTimeable>
          </MainSequencer>
          <DeviceChain>
            <Devices>
              <Eq8 Id="20">
                <On><Manual Value="true"/></On>
                <Gain><Manual Value="3.5"/><AutomationTarget Id="2001"/></Gain>
                <Frequency><Manual Value="1200"/></Frequency>
              </Eq8>
              <PluginDevice Id="21">
                <On><Manual Value="false"/></On>
                <UserName Value="Vocal Comp"/>
                <PluginDesc>
                  <Vst3PluginInfo>
                    <Name Value="FabFilter Pro-C 2"/>
                    <DeviceType Value="2"/>
                  </Vst3PluginInfo>
                </PluginDesc>
                <ParameterList>
                  <PluginFloatParameter>
                    <ParameterName Value="Threshold"/>
                    <ParameterValue><Manual Value="-18.5"/><MidiControllerRange><Min Value="-60"/><Max Value="0"/></MidiControllerRange></ParameterValue>
                  </PluginFloatParameter>
                  <PluginFloatParameter>
                    <ParameterName Value="Ratio"/>
                    <ParameterValue><Manual Value="4"/></ParameterValue>
                  </PluginFloatParameter>
                </ParameterList>
              </PluginDevice>
            </Devices>
          </DeviceChain>
        </DeviceChain>
        <AutomationEnvelopes>
          <Envelopes>
            <AutomationEnvelope Id="0">
              <EnvelopeTarget><PointeeId Value="16136"/></EnvelopeTarget>
              <Automation>
                <Events>
                  <FloatEvent Id="0" Time="0" Value="1"/>
                  <FloatEvent Id="1" Time="16" Value="0.5"/>
                  <BoolEvent Id="2" Time="-63072000" Value="true"/>
                </Events>
              </Automation>
            </AutomationEnvelope>
          </Envelopes>
        </AutomationEnvelopes>
      </AudioTrack>
      <MidiTrack Id="3">
        <Name><EffectiveName Value="Synth Lead"/><UserName Value=""/></Name>
        <TrackGroupId Value="4"/>
        <DeviceChain>
          <MidiInputRouting><Target Value="MidiIn/External.All/-1"/><UpperDisplayString Value="Ext: All Ins"/></MidiInputRouting>
          <AudioOutputRouting><Target Value="AudioOut/Master"/><UpperDisplayString Value="Master"/></AudioOutputRouting>
          <Mixer>
            <Volume><Manual Value="1"/><AutomationTarget Id="3001"/></Volume>
            <Pan><Manual Value="0.25"/></Pan>
            <Speaker><Manual Value="true"/></Speaker>
            <SoloSink Value="false"/>
          </Mixer>
          <MainSequencer>
            <ClipTimeable>
              <ArrangerAutomation>
                <Events>
                  <MidiClip Id="30">
                    <Name Value="Hook"/>
                    <Time Value="8"/>
                    <Duration Value="4"/>
                    <Disabled Value="false"/>
                    <Loop><LoopOn Value="true"/></Loop>
                    <Notes>
                      <KeyTracks>
                        <KeyTrack Id="0">
                          <Notes>
                            <MidiNoteEvent Time="0" Duration="0.5" Velocity="100" OffVelocity="64" IsEnabled="true" NoteId="1"/>
                            <MidiNoteEvent Time="0.5" Duration="0.5" Velocity="90" OffVelocity="0" IsEnabled="true" NoteId="2"/>
                            <MidiNoteEvent Time="3" Duration="0.5" Velocity="50" IsEnabled="false" NoteId="4"/>
                          </Notes>
                          <MidiKey Value="60"/>
                        </KeyTrack>
                        <KeyTrack Id="1">
                          <Notes>
                            <MidiNoteEvent Time="1" Duration="1.5" Velocity="64" OffVelocity="0" IsEnabled="true" NoteId="3"/>
                          </Notes>
                          <MidiKey Value="64"/>
                        </KeyTrack>
                      </KeyTracks>
                    </Notes>
                  </MidiClip>
                </Events>
              </ArrangerAutomation>
            </ClipTimeable>
            <ClipSlotList>
              <ClipSlot Id="0">
                <ClipSlot>
                  <Value>
                    <MidiClip Id="31">
                      <Name Value="Slot A"/>
                      <Time Value="0"/>
                      <Duration Value="2"/>
                      <Notes>
                        <KeyTracks>
                          <KeyTrack Id="0">
                            <Notes><MidiNoteEvent Time="0" Duration="1" Velocity="80" OffVelocity="0" IsEnabled="true" NoteId="9"/></Notes>
                            <MidiKey Value="67"/>
                          </KeyTrack>
                        </KeyTracks>
                      </Notes>
                    </MidiClip>
                  </Value>
                </ClipSlot>
              </ClipSlot>
            </ClipSlotList>
          </MainSequencer>
          <DeviceChain>
            <Devices>
              <Wavetable Id="40">
                <On><Manual Value="true"/></On>
                <UserName Value="Lead Synth"/>
                <FilterCutoff><Manual Value="800"/></FilterCutoff>
              </Wavetable>
            </Devices>
          </DeviceChain>
        </DeviceChain>
        <AutomationEnvelopes>
          <Envelopes>
            <AutomationEnvelope Id="1">
              <EnvelopeTarget><PointeeId Value="3001"/></EnvelopeTarget>
              <Automation><Events><FloatEvent Id="0" Time="0" Value="0.8"/><FloatEvent Id="1" Time="32" Value="1.0"/></Events></Automation>
            </AutomationEnvelope>
            <AutomationEnvelope Id="2">
              <EnvelopeTarget><PointeeId Value="9001"/></EnvelopeTarget>
              <Automation><Events><FloatEvent Id="0" Time="0" Value="124"/><FloatEvent Id="1" Time="64" Value="140"/></Events></Automation>
            </AutomationEnvelope>
          </Envelopes>
        </AutomationEnvelopes>
      </MidiTrack>
      <GroupTrack Id="4">
        <Name><EffectiveName Value="Drums Bus"/><UserName Value="Drums Bus"/></Name>
        <TrackGroupId Value="-1"/>
        <DeviceChain>
          <Mixer><Volume><Manual Value="1"/></Volume><Pan><Manual Value="0"/></Pan><Speaker><Manual Value="true"/></Speaker><SoloSink Value="false"/></Mixer>
        </DeviceChain>
      </GroupTrack>
      <ReturnTrack Id="7">
        <Name><EffectiveName Value="A-Reverb"/><UserName Value="Reverb"/></Name>
        <TrackGroupId Value="-1"/>
        <DeviceChain>
          <Mixer><Volume><Manual Value="1"/></Volume><Pan><Manual Value="0"/></Pan><Speaker><Manual Value="true"/></Speaker><SoloSink Value="false"/></Mixer>
          <DeviceChain><Devices><Reverb Id="50"><On><Manual Value="true"/></On><DecayTime><Manual Value="2.5"/></DecayTime></Reverb></Devices></DeviceChain>
        </DeviceChain>
      </ReturnTrack>
    </Tracks>
    <MainTrack Id="1">
      <DeviceChain>
        <Mixer>
          <Volume><Manual Value="0.7079457844"/></Volume>
          <Pan><Manual Value="0"/></Pan>
          <Speaker><Manual Value="true"/></Speaker>
          <SoloSink Value="false"/>
          <Tempo><Manual Value="124"/><AutomationTarget Id="9001"/></Tempo>
          <TimeSignature><Manual Value="201"/><AutomationTarget Id="9002"/></TimeSignature>
        </Mixer>
        <DeviceChain>
          <Devices>
            <Limiter Id="60"><On><Manual Value="true"/></On><Gain><Manual Value="0"/></Gain></Limiter>
          </Devices>
        </DeviceChain>
      </DeviceChain>
    </MainTrack>
    <Transport>
      <LoopOn Value="true"/>
      <LoopStart Value="8"/>
      <LoopEnd Value="24"/>
      <CurrentTime Value="12"/>
    </Transport>
    <TimeSelection>
      <AnchorTime Value="4"/>
      <EndTime Value="12"/>
    </TimeSelection>
    <Locators>
      <Locators>
        <Locator Id="0"><Name Value="Chorus"/><Time Value="16"/></Locator>
      </Locators>
    </Locators>
  </LiveSet>
</Ableton>
"""

final class DAWAbletonParserTests: XCTestCase {
    private func writeALSFixture(name: String = "test_set.als") -> URL {
        let gz = testGzip(Data(alsFixtureXML.utf8))
        return writeTempFileData(gz, name: name)
    }

    func testGzipALSParserReadsLiveSet() throws {
        let url = writeALSFixture()
        // Confirm the fixture is actually gzip (1F 8B magic)
        let raw = try Data(contentsOf: url)
        XCTAssertEqual(raw[0], 0x1f)
        XCTAssertEqual(raw[1], 0x8b)

        let session = try AbletonProjectParser.parse(url: url)
        XCTAssertEqual(session.adapterId, "ableton")
        XCTAssertEqual(session.dawName, "Ableton Live")
        XCTAssertEqual(session.dawVersion, "12.0.1")
        XCTAssertEqual(session.source, "project_file")
        XCTAssertFalse(session.live)
        XCTAssertEqual(session.projectName, "test_set")
        XCTAssertEqual(session.projectFormat, "als")
        XCTAssertEqual(session.tempoBpm, 124.0)
        XCTAssertEqual(session.timeSignature, DAWTimeSignature(numerator: 4, denominator: 4))

        // Playhead / loop / selection (beats → seconds using 124 bpm)
        XCTAssertEqual(session.playhead?.beat, 12.0)
        XCTAssertEqual(session.playhead?.seconds ?? -1, 12.0 * 60.0 / 124.0, accuracy: 0.001)
        XCTAssertEqual(session.loop?.enabled, true)
        XCTAssertEqual(session.loop?.startBeat, 8.0)
        XCTAssertEqual(session.loop?.endBeat, 24.0)
        XCTAssertEqual(session.selection?.startBeat, 4.0)
        XCTAssertEqual(session.selection?.endBeat, 12.0)

        // Locator
        XCTAssertEqual(session.markers.count, 1)
        XCTAssertEqual(session.markers[0].kind, "locator")
        XCTAssertEqual(session.markers[0].name, "Chorus")
        XCTAssertEqual(session.markers[0].positionBeats, 16.0)
        XCTAssertEqual(session.markers[0].positionSeconds ?? -1, 16.0 * 60.0 / 124.0, accuracy: 0.001)

        // Master
        let master = try XCTUnwrap(session.master)
        XCTAssertEqual(master.type, "master")
        XCTAssertEqual(master.volumeDb ?? 99, -3.0, accuracy: 0.01)
        XCTAssertEqual(master.plugins.count, 1)
        XCTAssertEqual(master.plugins[0].name, "Limiter")
        XCTAssertEqual(master.plugins[0].format, "builtin")
        XCTAssertEqual(master.plugins[0].manufacturer, "Ableton")
        XCTAssertEqual(master.plugins[0].parameters.first { $0.name == "Gain" }?.value, 0.0)

        // Tracks: AudioTrack, MidiTrack, GroupTrack, ReturnTrack
        XCTAssertEqual(session.tracks.count, 4)
        let kick = session.tracks[0]
        XCTAssertEqual(kick.id, "2")
        XCTAssertEqual(kick.index, 1)
        XCTAssertEqual(kick.name, "Kick In")
        XCTAssertEqual(kick.type, "audio")
        XCTAssertEqual(kick.alias, "Audio 1")
        XCTAssertFalse(kick.muted)
        XCTAssertTrue(kick.soloed)
        XCTAssertEqual(kick.volumeDb ?? 99, -6.02, accuracy: 0.01)
        XCTAssertEqual(kick.pan ?? 99, -0.3, accuracy: 0.0001)
        XCTAssertEqual(kick.color, "#ff0000")
        XCTAssertEqual(kick.inputRouting, "Ext. In 1/2")
        XCTAssertEqual(kick.outputRouting, "Master")

        // Sends: only the active send (-12.04 dB) to the return track "Reverb"
        XCTAssertEqual(kick.sends.count, 1)
        XCTAssertEqual(kick.sends[0].destination, "Reverb")
        XCTAssertEqual(kick.sends[0].levelDb ?? 99, -12.04, accuracy: 0.02)
        XCTAssertEqual(kick.sends[0].preFader, false)
        XCTAssertEqual(kick.sends[0].mode, "post_fader")

        // Devices: builtin Eq8 + VST3 PluginDevice
        XCTAssertEqual(kick.plugins.count, 2)
        XCTAssertEqual(kick.plugins[0].name, "Eq8")
        XCTAssertEqual(kick.plugins[0].format, "builtin")
        XCTAssertFalse(kick.plugins[0].bypassed)
        XCTAssertEqual(kick.plugins[0].parameters.first { $0.name == "Gain" }?.value, 3.5)
        XCTAssertEqual(kick.plugins[0].parameters.first { $0.name == "Frequency" }?.value, 1200.0)
        XCTAssertEqual(kick.plugins[1].name, "FabFilter Pro-C 2")
        XCTAssertEqual(kick.plugins[1].format, "VST3")
        XCTAssertEqual(kick.plugins[1].customName, "Vocal Comp")
        XCTAssertTrue(kick.plugins[1].bypassed)
        XCTAssertEqual(kick.plugins[1].parameters.count, 2)
        XCTAssertEqual(kick.plugins[1].parameters[0].name, "Threshold")
        XCTAssertEqual(kick.plugins[1].parameters[0].value, -18.5)
        XCTAssertEqual(kick.plugins[1].parameters[1].name, "Ratio")
        XCTAssertEqual(kick.plugins[1].parameters[1].value, 4.0)

        // Audio clip
        XCTAssertEqual(kick.clips.count, 1)
        let kickClip = kick.clips[0]
        XCTAssertEqual(kickClip.name, "Kick Loop")
        XCTAssertEqual(kickClip.type, "audio")
        XCTAssertEqual(kickClip.startBeat, 4.0)
        XCTAssertEqual(kickClip.lengthBeats, 8.0)
        XCTAssertEqual(kickClip.looped, true)
        XCTAssertFalse(kickClip.muted)
        XCTAssertEqual(kickClip.location, "arrangement")
        XCTAssertEqual(kickClip.sourceFile, "Samples/Kick.wav")

        // Automation lane named from the mixer Volume AutomationTarget id
        XCTAssertEqual(kick.automation.count, 1)
        XCTAssertEqual(kick.automation[0].name, "Volume")
        XCTAssertEqual(kick.automation[0].targetId, "16136")
        XCTAssertEqual(kick.automation[0].pointCount, 2)
        XCTAssertEqual(kick.automation[0].points[0].value, 1.0)
        XCTAssertEqual(kick.automation[0].points[1].value, 0.5)
        XCTAssertEqual(kick.automation[0].points[1].timeBeats, 16.0)

        // MIDI track with arrangement + session clips and notes
        let synth = session.tracks[1]
        XCTAssertEqual(synth.id, "3")
        XCTAssertEqual(synth.name, "Synth Lead")
        XCTAssertEqual(synth.type, "midi")
        XCTAssertEqual(synth.parentId, "4")
        XCTAssertEqual(synth.pan ?? 99, 0.25, accuracy: 0.0001)
        XCTAssertEqual(synth.inputRouting, "Ext: All Ins")
        XCTAssertEqual(synth.outputRouting, "Master")
        XCTAssertEqual(synth.plugins.count, 1)
        XCTAssertEqual(synth.plugins[0].name, "Wavetable")
        XCTAssertEqual(synth.plugins[0].customName, "Lead Synth")
        XCTAssertEqual(synth.plugins[0].parameters.first { $0.name == "FilterCutoff" }?.value, 800.0)
        XCTAssertEqual(synth.clips.count, 2)
        let hook = try XCTUnwrap(synth.clips.first { $0.name == "Hook" })
        XCTAssertEqual(hook.type, "midi")
        XCTAssertEqual(hook.location, "arrangement")
        XCTAssertEqual(hook.startBeat, 8.0)
        XCTAssertEqual(hook.lengthBeats, 4.0)
        XCTAssertEqual(hook.looped, true)
        XCTAssertEqual(hook.notes.count, 3) // the IsEnabled=false note is skipped
        XCTAssertEqual(hook.notes[0].arrayValue[0] as? Int, 60)
        XCTAssertEqual(hook.notes[0].arrayValue[1] as? Int, 100)
        XCTAssertEqual((hook.notes[0].arrayValue[2] as? Double) ?? -1, 8.0, accuracy: 0.0001)
        XCTAssertEqual((hook.notes[0].arrayValue[3] as? Double) ?? -1, 0.5, accuracy: 0.0001)
        XCTAssertEqual(hook.notes[0].channel, 1)
        XCTAssertEqual(hook.notes[1].pitch, 60)
        XCTAssertEqual(hook.notes[1].startBeat, 8.5, accuracy: 0.0001)
        XCTAssertEqual(hook.notes[2].pitch, 64)
        XCTAssertEqual(hook.notes[2].startBeat, 9.0, accuracy: 0.0001)
        XCTAssertEqual(hook.notes[2].durationBeats, 1.5, accuracy: 0.0001)
        let slot = try XCTUnwrap(synth.clips.first { $0.name == "Slot A" })
        XCTAssertEqual(slot.location, "session")
        XCTAssertEqual(slot.notes.count, 1)
        XCTAssertEqual(slot.notes[0].pitch, 67)
        XCTAssertEqual(slot.notes[0].startBeat, 0.0, accuracy: 0.0001)
        XCTAssertEqual(synth.midiNoteCount, 4)
        // v0.5: fixture MidiTrack has two envelopes — Volume (3001) and main-track Tempo (9001).
        XCTAssertEqual(synth.automation.count, 2)
        let volumeLane = try XCTUnwrap(synth.automation.first { $0.name == "Volume" })
        XCTAssertEqual(volumeLane.pointCount, 2)
        XCTAssertTrue(synth.automation.contains { $0.name == "Tempo" })

        // Group and return tracks
        XCTAssertEqual(session.tracks[2].name, "Drums Bus")
        XCTAssertEqual(session.tracks[2].type, "bus")
        XCTAssertEqual(session.tracks[3].name, "Reverb")
        XCTAssertEqual(session.tracks[3].type, "return")
        XCTAssertEqual(session.tracks[3].alias, "Bus 4")
        XCTAssertEqual(session.tracks[3].plugins.count, 1)
        XCTAssertEqual(session.tracks[3].plugins[0].name, "Reverb")
        XCTAssertEqual(session.tracks[3].plugins[0].parameters.first { $0.name == "DecayTime" }?.value, 2.5)
    }

    func testPlainXMLFallback() throws {
        let plain = writeTempFileText(alsFixtureXML, name: "plain.als")
        let session = try AbletonProjectParser.parse(url: plain)
        XCTAssertEqual(session.tempoBpm, 124.0)
        XCTAssertEqual(session.tracks.count, 4)
    }

    func testInvalidALSRejected() {
        let notAbleton = writeTempFileText("<other/>", name: "bad.als")
        XCTAssertThrowsError(try AbletonProjectParser.parse(url: notAbleton)) { error in
            guard case DAWParseError.invalidFormat = error else { return XCTFail("expected invalidFormat, got \(error)") }
        }
        let brokenXML = writeTempFileText("<Ableton><LiveSet>", name: "broken.als")
        XCTAssertThrowsError(try AbletonProjectParser.parse(url: brokenXML)) { error in
            guard case DAWParseError.invalidFormat = error else { return XCTFail("expected invalidFormat, got \(error)") }
        }
        XCTAssertThrowsError(try AbletonProjectParser.parse(url: URL(fileURLWithPath: "/nonexistent/x.als"))) { error in
            guard case DAWParseError.fileNotFound = error else { return XCTFail("expected fileNotFound, got \(error)") }
        }
    }
}

final class AbletonOSCTests: XCTestCase {
    func testOSCEncodingDecodingRoundTrip() {
        let message = OSCMessage(address: "/live/track/get/volume", arguments: [.int(2), .float(0.5), .string("hello")])
        let data = message.encoded()
        // OSC strings are 4-byte aligned: 23-byte address + padding etc.
        XCTAssertEqual(data.count % 4, 0)
        let decoded = OSCMessage.decode(data)
        XCTAssertEqual(decoded?.address, "/live/track/get/volume")
        XCTAssertEqual(decoded?.arguments.count, 3)
        XCTAssertEqual(decoded?.arguments[0].intValue, 2)
        XCTAssertEqual(decoded?.arguments[1].doubleValue ?? 0, 0.5, accuracy: 0.0001)
        XCTAssertEqual(decoded?.arguments[2].stringValue, "hello")
    }

    func testAbletonOSCClientFetchesLiveState() {
        let fake = FakeOSCTransport()
        fake.handler = { msg in
            switch msg.address {
            case "/live/song/get/tempo": return OSCMessage(address: msg.address, arguments: [.float(128.5)])
            case "/live/song/get/signature_numerator": return OSCMessage(address: msg.address, arguments: [.int(3)])
            case "/live/song/get/signature_denominator": return OSCMessage(address: msg.address, arguments: [.int(4)])
            case "/live/song/get/current_song_time": return OSCMessage(address: msg.address, arguments: [.float(32.5)])
            case "/live/song/get/is_playing": return OSCMessage(address: msg.address, arguments: [.int(1)])
            case "/live/song/get/song_length": return OSCMessage(address: msg.address, arguments: [.float(64)])
            case "/live/song/get/loop": return OSCMessage(address: msg.address, arguments: [.int(1)])
            case "/live/song/get/loop_start": return OSCMessage(address: msg.address, arguments: [.float(8)])
            case "/live/song/get/loop_length": return OSCMessage(address: msg.address, arguments: [.float(16)])
            case "/live/song/get/track_names": return OSCMessage(address: msg.address, arguments: [.string("Kick In"), .string("Synth Lead")])
            case "/live/track/get/volume":
                let idx = msg.arguments.first?.intValue ?? 0
                return OSCMessage(address: msg.address, arguments: [.int(Int32(idx)), .float(idx == 0 ? 0.5 : 1.0)])
            case "/live/track/get/panning":
                let idx = msg.arguments.first?.intValue ?? 0
                return OSCMessage(address: msg.address, arguments: [.int(Int32(idx)), .float(idx == 0 ? -0.3 : 0.25)])
            case "/live/track/get/mute":
                let idx = msg.arguments.first?.intValue ?? 0
                return OSCMessage(address: msg.address, arguments: [.int(Int32(idx)), .int(idx == 1 ? 1 : 0)])
            case "/live/track/get/solo":
                let idx = msg.arguments.first?.intValue ?? 0
                return OSCMessage(address: msg.address, arguments: [.int(Int32(idx)), .int(idx == 0 ? 1 : 0)])
            case "/live/track/get/arm":
                let idx = msg.arguments.first?.intValue ?? 0
                return OSCMessage(address: msg.address, arguments: [.int(Int32(idx)), .int(0)])
            default:
                return nil
            }
        }
        let client = AbletonOSCClient(transport: fake, timeout: 0.05)
        XCTAssertTrue(client.probe())
        let state = client.fetchLiveState()
        XCTAssertEqual(state.tempo ?? 0, 128.5, accuracy: 0.001)
        XCTAssertEqual(state.signatureNumerator, 3)
        XCTAssertEqual(state.signatureDenominator, 4)
        XCTAssertEqual(state.currentSongTime ?? 0, 32.5, accuracy: 0.001)
        XCTAssertEqual(state.isPlaying, true)
        XCTAssertEqual(state.loop, true)
        XCTAssertEqual(state.loopStart, 8.0)
        XCTAssertEqual(state.loopLength, 16.0)
        XCTAssertEqual(state.trackNames, ["Kick In", "Synth Lead"])
        XCTAssertEqual(state.trackVolume[0] ?? 0, 0.5, accuracy: 0.0001)
        XCTAssertEqual(state.trackMute[1], true)
        XCTAssertEqual(state.trackSolo[0], true)
        XCTAssertGreaterThan(state.successfulQueries, 15)
        XCTAssertTrue(fake.sent.contains { $0.address == "/live/song/get/tempo" })
        XCTAssertTrue(fake.sent.contains { $0.address == "/live/track/get/volume" && $0.arguments.first?.intValue == 0 })
    }

    func testAbletonOSCClientAbortsWhenNoReply() {
        let fake = FakeOSCTransport()
        let client = AbletonOSCClient(transport: fake, timeout: 0.05)
        XCTAssertFalse(client.probe())
        let state = client.fetchLiveState()
        XCTAssertFalse(state.hasAnyData)
        // probe() sends one tempo query; fetchLiveState sends one and aborts immediately on no reply.
        XCTAssertEqual(fake.sent.count, 2, "only the tempo query is sent when the bridge does not respond")
        XCTAssertTrue(fake.sent.allSatisfy { $0.address == "/live/song/get/tempo" })
    }

    func testAbletonAdapterMergesOSCIntoProject() throws {
        let gz = testGzip(Data(alsFixtureXML.utf8))
        let alsURL = writeTempFileData(gz, name: "merge.als")
        let fake = FakeOSCTransport()
        fake.handler = { msg in
            switch msg.address {
            case "/live/song/get/tempo": return OSCMessage(address: msg.address, arguments: [.float(125.0)])
            case "/live/song/get/signature_numerator": return OSCMessage(address: msg.address, arguments: [.int(4)])
            case "/live/song/get/signature_denominator": return OSCMessage(address: msg.address, arguments: [.int(4)])
            case "/live/song/get/current_song_time": return OSCMessage(address: msg.address, arguments: [.float(20.0)])
            case "/live/song/get/is_playing": return OSCMessage(address: msg.address, arguments: [.int(1)])
            case "/live/song/get/loop": return OSCMessage(address: msg.address, arguments: [.int(1)])
            case "/live/song/get/loop_start": return OSCMessage(address: msg.address, arguments: [.float(8)])
            case "/live/song/get/loop_length": return OSCMessage(address: msg.address, arguments: [.float(16)])
            case "/live/song/get/track_names": return OSCMessage(address: msg.address, arguments: [.string("Kick In Live"), .string("Synth Lead Live"), .string("Drums Bus"), .string("Reverb")])
            case "/live/track/get/volume":
                let idx = msg.arguments.first?.intValue ?? 0
                return OSCMessage(address: msg.address, arguments: [.int(Int32(idx)), .float(idx == 0 ? 0.25 : 1.0)])
            case "/live/track/get/panning":
                let idx = msg.arguments.first?.intValue ?? 0
                return OSCMessage(address: msg.address, arguments: [.int(Int32(idx)), .float(0)])
            case "/live/track/get/mute":
                let idx = msg.arguments.first?.intValue ?? 0
                return OSCMessage(address: msg.address, arguments: [.int(Int32(idx)), .int(idx == 1 ? 1 : 0)])
            case "/live/track/get/solo":
                let idx = msg.arguments.first?.intValue ?? 0
                return OSCMessage(address: msg.address, arguments: [.int(Int32(idx)), .int(0)])
            case "/live/track/get/arm":
                let idx = msg.arguments.first?.intValue ?? 0
                return OSCMessage(address: msg.address, arguments: [.int(Int32(idx)), .int(0)])
            default: return nil
            }
        }
        let adapter = AbletonAdapter(projectPath: alsURL.path, oscEnabled: true, oscTransport: fake)
        let result = adapter.load()
        let session = try XCTUnwrap(result.session)
        XCTAssertTrue(result.probe.connected)
        XCTAssertTrue(result.probe.live)
        XCTAssertEqual(result.probe.source, "project_file")
        XCTAssertTrue(session.live)
        XCTAssertEqual(session.tempoBpm, 125.0)
        XCTAssertEqual(session.transport?.state, "playing")
        XCTAssertEqual(session.playhead?.beat, 20.0)
        XCTAssertEqual(session.playhead?.seconds ?? -1, 20.0 * 60.0 / 125.0, accuracy: 0.01)
        XCTAssertEqual(session.loop?.enabled, true)
        XCTAssertEqual(session.loop?.startBeat, 8.0)
        XCTAssertEqual(session.loop?.endBeat, 24.0)
        // OSC overrides live track fields while the .als data (clips, plugins, sends) stays.
        let kick = session.tracks[0]
        XCTAssertEqual(kick.name, "Kick In Live")
        XCTAssertEqual(kick.volumeDb ?? 99, -12.04, accuracy: 0.02)
        XCTAssertEqual(kick.plugins.count, 2)
        XCTAssertEqual(kick.clips.count, 1)
        XCTAssertEqual(kick.sends.count, 1)
        XCTAssertEqual(session.tracks[1].name, "Synth Lead Live")
        XCTAssertEqual(session.tracks[1].muted, true)
    }

    func testAbletonAdapterOSCOnlyAndDiagnostics() throws {
        let fake = FakeOSCTransport()
        fake.handler = { msg in
            switch msg.address {
            case "/live/song/get/tempo": return OSCMessage(address: msg.address, arguments: [.float(120.0)])
            case "/live/song/get/track_names": return OSCMessage(address: msg.address, arguments: [.string("Audio 1"), .string("Bass")])
            case "/live/track/get/volume":
                let idx = msg.arguments.first?.intValue ?? 0
                return OSCMessage(address: msg.address, arguments: [.int(Int32(idx)), .float(1.0)])
            case "/live/track/get/panning":
                let idx = msg.arguments.first?.intValue ?? 0
                return OSCMessage(address: msg.address, arguments: [.int(Int32(idx)), .float(0.0)])
            default: return nil
            }
        }
        let adapter = AbletonAdapter(projectPath: nil, oscEnabled: true, oscTransport: fake)
        let result = adapter.load()
        let session = try XCTUnwrap(result.session)
        XCTAssertEqual(result.probe.source, "ableton_osc")
        XCTAssertTrue(session.live)
        XCTAssertEqual(session.source, "ableton_osc")
        XCTAssertEqual(session.tempoBpm, 120.0)
        XCTAssertEqual(session.tracks.count, 2)
        XCTAssertEqual(session.tracks[0].name, "Audio 1")
        XCTAssertEqual(session.tracks[1].name, "Bass")
        XCTAssertFalse(session.warnings.isEmpty)

        let silent = FakeOSCTransport()
        let unreachable = AbletonAdapter(projectPath: nil, oscEnabled: true, oscTransport: silent).load()
        XCTAssertNil(unreachable.session)
        XCTAssertFalse(unreachable.probe.connected)
        XCTAssertEqual(unreachable.probe.state, "unreachable")
        XCTAssertTrue(unreachable.probe.message?.contains("AbletonOSC") ?? false)

        let missing = AbletonAdapter(projectPath: "/nonexistent/song.als", oscEnabled: false, oscTransport: silent).load()
        XCTAssertEqual(missing.probe.state, "project_file_missing")

        let none = AbletonAdapter(projectPath: nil, oscEnabled: false, oscTransport: silent).load()
        XCTAssertEqual(none.probe.state, "not_configured")
    }
}


// MARK: - v0.5: ALS sample rate, extra fields, automation/parameter mapping

final class DAWAbletonV05Tests: XCTestCase {
    private func parse(_ xml: String) throws -> DAWSession {
        return try AbletonProjectParser.parse(xmlData: Data(xml.utf8), filePath: "/tmp/v05_set.als")
    }

    func testSampleRateFromSampleRefAndNoWarningWhenConsistent() throws {
        let session = try parse(alsFixtureXML)
        XCTAssertEqual(session.sampleRateHz ?? -1, 48000.0, accuracy: 0.0001)
        XCTAssertFalse(session.warnings.contains { $0.contains("SampleRef") })
    }

    func testSampleRateNullWithWarningWhenNoSampleRefRate() throws {
        let xml = alsFixtureXML.replacingOccurrences(of: "<DefaultSampleRate Value=\"48000\"/>", with: "")
        let session = try parse(xml)
        XCTAssertNil(session.sampleRateHz)
        XCTAssertTrue(session.warnings.contains { $0.contains("DefaultSampleRate") })
    }

    func testMixedSampleRatesUseFirstWithWarning() throws {
        let xml = alsFixtureXML.replacingOccurrences(
            of: "<SampleRef><FileRef><RelativePath Value=\"Samples/Kick.wav\"/></FileRef><DefaultSampleRate Value=\"48000\"/></SampleRef>",
            with: "<SampleRef><FileRef><RelativePath Value=\"Samples/Kick.wav\"/></FileRef><DefaultSampleRate Value=\"44100\"/></SampleRef><SampleRef><FileRef><RelativePath Value=\"Samples/Other.wav\"/></FileRef><DefaultSampleRate Value=\"48000\"/></SampleRef>")
        let session = try parse(xml)
        XCTAssertEqual(session.sampleRateHz ?? -1, 44100.0, accuracy: 0.0001)
        XCTAssertTrue(session.warnings.contains { $0.contains("여러 값") })
    }

    func testTrackFreezeAndDelayFields() throws {
        let session = try parse(alsFixtureXML)
        let kick = session.tracks[0]
        XCTAssertEqual(kick.frozen, false)
        XCTAssertEqual(kick.trackDelayRaw ?? 99, -0.5, accuracy: 0.0001)
        XCTAssertEqual(kick.trackDelaySampleBased, false)
        let json = kick.jsonObject(detail: "summary")
        XCTAssertEqual(json["frozen"] as? Bool, false)
        XCTAssertEqual(json["track_delay_raw"] as? Double ?? 99, -0.5, accuracy: 0.0001)
        XCTAssertEqual(json["track_delay_is_sample_based"] as? Bool, false)
        // Tracks without TrackDelay/Freeze stay nil.
        XCTAssertNil(session.tracks[1].frozen)
        XCTAssertNil(session.tracks[1].trackDelayRaw)
    }

    func testAudioClipWarpModePitchAndSampleRate() throws {
        let session = try parse(alsFixtureXML)
        let clip = session.tracks[0].clips[0]
        XCTAssertEqual(clip.warpMode ?? -1, 4.0, accuracy: 0.0001)
        XCTAssertEqual(clip.pitchSemitones ?? 99, 1.5, accuracy: 0.0001) // 2 semitones - 50 cents
        XCTAssertEqual(clip.sampleRateHz ?? -1, 48000.0, accuracy: 0.0001)
        let json = clip.jsonObject
        XCTAssertEqual(json["warp_mode"] as? Double ?? -1, 4.0, accuracy: 0.0001)
        XCTAssertEqual(json["pitch_semitones"] as? Double ?? 99, 1.5, accuracy: 0.0001)
        XCTAssertEqual(json["sample_rate_hz"] as? Double ?? -1, 48000.0, accuracy: 0.0001)
        // MIDI clips do not get audio warp fields.
        let midiClip = session.tracks[1].clips[0]
        XCTAssertNil(midiClip.warpMode)
        XCTAssertNil(midiClip.pitchSemitones)
    }

    func testParameterNormalizedValueFromMidiControllerRange() throws {
        let session = try parse(alsFixtureXML)
        let comp = session.tracks[0].plugins[1]
        let threshold = try XCTUnwrap(comp.parameters.first { $0.name == "Threshold" })
        // (-18.5 - -60) / (0 - -60) = 0.691666...
        XCTAssertEqual(threshold.normalizedValue ?? -1, 41.5 / 60.0, accuracy: 0.0001)
        let json = threshold.jsonObject
        XCTAssertEqual(json["normalized"] as? Double ?? -1, 41.5 / 60.0, accuracy: 0.0001)
        // No range -> normalized is nil.
        let ratio = try XCTUnwrap(comp.parameters.first { $0.name == "Ratio" })
        XCTAssertNil(ratio.normalizedValue)
    }

    func testMainTrackTempoAutomationTargetResolvesOnTrackEnvelope() throws {
        let session = try parse(alsFixtureXML)
        let midi = session.tracks[1]
        // Envelope 3001 -> "Volume" (existing); envelope 9001 -> "Tempo" (main-track target).
        let names = midi.automation.map { $0.name }
        XCTAssertTrue(names.contains("Volume"))
        XCTAssertTrue(names.contains("Tempo"), "expected Tempo lane, got \(names)")
        let tempoLane = try XCTUnwrap(midi.automation.first { $0.name == "Tempo" })
        XCTAssertEqual(tempoLane.targetId, "9001")
        XCTAssertEqual(tempoLane.points.count, 2)
        XCTAssertEqual(tempoLane.points[0].value, 124.0, accuracy: 0.0001)
    }
}
