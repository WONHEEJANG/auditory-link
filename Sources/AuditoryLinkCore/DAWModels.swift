import Foundation

// MARK: - v0.4 Rich DAW session data model
//
// The unified model that every adapter (REAPER .rpp + web remote, Ableton .als + OSC,
// Logic .logicx plists, Pro Tools PTSL mapping) produces. All values are read-only
// snapshots of the user's project metadata; raw audio is still only served through the
// existing approval flow.

public enum DAWParseError: Error, CustomStringConvertible {
    case fileNotFound(String)
    case unreadable(String)
    case invalidFormat(String)
    case decompressionFailed(String)
    case unsupported(String)

    public var description: String {
        switch self {
        case .fileNotFound(let p): return "file not found: \(p)"
        case .unreadable(let m): return "unreadable: \(m)"
        case .invalidFormat(let m): return "invalid format: \(m)"
        case .decompressionFailed(let m): return "decompression failed: \(m)"
        case .unsupported(let m): return "unsupported: \(m)"
        }
    }
}

public func alLinearToDb(_ linear: Double) -> Double? {
    guard linear.isFinite, linear > 0 else { return nil }
    return alRound(20.0 * log10(linear), 2)
}

public func alExpandPathURL(_ raw: String, relativeTo base: URL? = nil) -> URL {
    let expanded = (raw as NSString).expandingTildeInPath
    if expanded.hasPrefix("/") {
        return URL(fileURLWithPath: expanded)
    }
    if let base = base {
        return base.appendingPathComponent(expanded)
    }
    return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(expanded)
}

/// Decodes REAPER native colour 0x01BBGGRR (R = low byte) into #rrggbb.
public func alReaperColorHex(_ value: Int) -> String? {
    guard value > 0, (value & 0x1000000) != 0 else { return nil }
    let r = value & 0xFF
    let g = (value >> 8) & 0xFF
    let b = (value >> 16) & 0xFF
    return String(format: "#%02x%02x%02x", r, g, b)
}

/// Decodes 0xRRGGBB (Ableton / REAPER web remote 0xAARRGGBB) into #rrggbb.
public func alRGBColorHex(_ value: Int) -> String? {
    guard value > 0 else { return nil }
    let r = (value >> 16) & 0xFF
    let g = (value >> 8) & 0xFF
    let b = value & 0xFF
    return String(format: "#%02x%02x%02x", r, g, b)
}

public struct DAWTimeSignature: Equatable {
    public var numerator: Int
    public var denominator: Int

    public init(numerator: Int, denominator: Int) {
        self.numerator = numerator
        self.denominator = denominator
    }

    public var jsonObject: [String: Any] {
        return ["numerator": numerator, "denominator": denominator]
    }
}

public struct DAWPlayhead: Equatable {
    public var beat: Double?
    public var seconds: Double?
    public var timecode: String?
    public var sample: Int?
    public var bar: Int?
    public var beatInBar: Double?

    public init(beat: Double? = nil, seconds: Double? = nil, timecode: String? = nil, sample: Int? = nil, bar: Int? = nil, beatInBar: Double? = nil) {
        self.beat = beat
        self.seconds = seconds
        self.timecode = timecode
        self.sample = sample
        self.bar = bar
        self.beatInBar = beatInBar
    }

    public var jsonObject: [String: Any] {
        var obj: [String: Any] = [:]
        obj["beat"] = beat.map { alRound($0, 6) as Any } ?? NSNull()
        obj["seconds"] = seconds.map { alRound($0, 4) as Any } ?? NSNull()
        obj["timecode"] = timecode ?? NSNull()
        obj["sample"] = sample.map { $0 as Any } ?? NSNull()
        obj["bar"] = bar.map { $0 as Any } ?? NSNull()
        obj["beat_in_bar"] = beatInBar.map { alRound($0, 4) as Any } ?? NSNull()
        return obj
    }
}

public struct DAWRange: Equatable {
    public var startBeat: Double?
    public var endBeat: Double?
    public var startSeconds: Double?
    public var endSeconds: Double?

    public init(startBeat: Double? = nil, endBeat: Double? = nil, startSeconds: Double? = nil, endSeconds: Double? = nil) {
        self.startBeat = startBeat
        self.endBeat = endBeat
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
    }

    public var jsonObject: [String: Any] {
        var obj: [String: Any] = [:]
        obj["start_beat"] = startBeat.map { alRound($0, 6) as Any } ?? NSNull()
        obj["end_beat"] = endBeat.map { alRound($0, 6) as Any } ?? NSNull()
        obj["start_seconds"] = startSeconds.map { alRound($0, 4) as Any } ?? NSNull()
        obj["end_seconds"] = endSeconds.map { alRound($0, 4) as Any } ?? NSNull()
        return obj
    }
}

public struct DAWLoopInfo: Equatable {
    public var enabled: Bool
    public var startBeat: Double?
    public var endBeat: Double?
    public var startSeconds: Double?
    public var endSeconds: Double?

    public init(enabled: Bool, startBeat: Double? = nil, endBeat: Double? = nil, startSeconds: Double? = nil, endSeconds: Double? = nil) {
        self.enabled = enabled
        self.startBeat = startBeat
        self.endBeat = endBeat
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
    }

    public var jsonObject: [String: Any] {
        var obj: [String: Any] = ["enabled": enabled]
        obj["start_beat"] = startBeat.map { alRound($0, 6) as Any } ?? NSNull()
        obj["end_beat"] = endBeat.map { alRound($0, 6) as Any } ?? NSNull()
        obj["start_seconds"] = startSeconds.map { alRound($0, 4) as Any } ?? NSNull()
        obj["end_seconds"] = endSeconds.map { alRound($0, 4) as Any } ?? NSNull()
        return obj
    }
}

public struct DAWTransportInfo: Equatable {
    /// "playing" | "stopped" | "paused" | "recording" | "unknown"
    public var state: String
    public var playing: Bool
    public var recording: Bool?

    public init(state: String, playing: Bool, recording: Bool? = nil) {
        self.state = state
        self.playing = playing
        self.recording = recording
    }

    public var jsonObject: [String: Any] {
        var obj: [String: Any] = ["state": state, "playing": playing]
        obj["recording"] = recording.map { $0 as Any } ?? NSNull()
        return obj
    }
}

public struct DAWMarker: Equatable {
    public var id: String
    public var name: String
    /// "marker" | "region" | "locator" | "section" | "cue"
    public var kind: String
    public var positionBeats: Double?
    public var positionSeconds: Double?
    public var endBeats: Double?
    public var endSeconds: Double?
    public var color: String?

    public init(id: String, name: String, kind: String, positionBeats: Double? = nil, positionSeconds: Double? = nil, endBeats: Double? = nil, endSeconds: Double? = nil, color: String? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.positionBeats = positionBeats
        self.positionSeconds = positionSeconds
        self.endBeats = endBeats
        self.endSeconds = endSeconds
        self.color = color
    }

    public var jsonObject: [String: Any] {
        var obj: [String: Any] = ["id": id, "name": name, "kind": kind]
        obj["position_beats"] = positionBeats.map { alRound($0, 6) as Any } ?? NSNull()
        obj["position_seconds"] = positionSeconds.map { alRound($0, 4) as Any } ?? NSNull()
        obj["end_beats"] = endBeats.map { alRound($0, 6) as Any } ?? NSNull()
        obj["end_seconds"] = endSeconds.map { alRound($0, 4) as Any } ?? NSNull()
        obj["color"] = color ?? NSNull()
        return obj
    }
}

public struct DAWPluginParameter: Equatable {
    public var index: Int
    public var name: String
    public var value: Double?
    public var minValue: Double?
    public var maxValue: Double?
    public var defaultValue: Double?
    public var unit: String?

    public init(index: Int, name: String, value: Double? = nil, minValue: Double? = nil, maxValue: Double? = nil, defaultValue: Double? = nil, unit: String? = nil) {
        self.index = index
        self.name = name
        self.value = value
        self.minValue = minValue
        self.maxValue = maxValue
        self.defaultValue = defaultValue
        self.unit = unit
    }

    public var jsonObject: [String: Any] {
        var obj: [String: Any] = ["index": index, "name": name]
        obj["value"] = value.map { alRound($0, 6) as Any } ?? NSNull()
        obj["min"] = minValue.map { alRound($0, 6) as Any } ?? NSNull()
        obj["max"] = maxValue.map { alRound($0, 6) as Any } ?? NSNull()
        obj["default"] = defaultValue.map { alRound($0, 6) as Any } ?? NSNull()
        obj["unit"] = unit ?? NSNull()
        return obj
    }
}

public struct DAWPlugin: Equatable {
    public var name: String
    public var manufacturer: String?
    /// "VST3" | "VST" | "AU" | "CLAP" | "JS" | "AAX" | "builtin" | "PTSL"
    public var format: String
    public var bypassed: Bool
    public var offline: Bool?
    public var isInstrument: Bool?
    public var customName: String?
    public var file: String?
    public var presetName: String?
    public var parameters: [DAWPluginParameter]

    public init(name: String, manufacturer: String? = nil, format: String, bypassed: Bool = false, offline: Bool? = nil, isInstrument: Bool? = nil, customName: String? = nil, file: String? = nil, presetName: String? = nil, parameters: [DAWPluginParameter] = []) {
        self.name = name
        self.manufacturer = manufacturer
        self.format = format
        self.bypassed = bypassed
        self.offline = offline
        self.isInstrument = isInstrument
        self.customName = customName
        self.file = file
        self.presetName = presetName
        self.parameters = parameters
    }

    public func jsonObject(maxParameters: Int = 64) -> [String: Any] {
        var obj: [String: Any] = [
            "name": name,
            "format": format,
            "bypassed": bypassed,
            "parameter_count": parameters.count
        ]
        obj["manufacturer"] = manufacturer ?? NSNull()
        obj["offline"] = offline.map { $0 as Any } ?? NSNull()
        obj["is_instrument"] = isInstrument.map { $0 as Any } ?? NSNull()
        obj["custom_name"] = customName ?? NSNull()
        obj["file"] = file ?? NSNull()
        obj["preset_name"] = presetName ?? NSNull()
        let capped = Array(parameters.prefix(max(0, maxParameters)))
        obj["parameters"] = capped.map { $0.jsonObject }
        obj["parameters_truncated"] = parameters.count > capped.count
        return obj
    }
}

public struct DAWSend: Equatable {
    public var destination: String
    public var destinationTrackId: String?
    public var destinationIndex: Int?
    public var levelDb: Double?
    public var levelRaw: Double?
    /// "post_fader" | "pre_fader" | "pre_fx" | "unknown"
    public var mode: String
    public var preFader: Bool
    public var muted: Bool

    public init(destination: String, destinationTrackId: String? = nil, destinationIndex: Int? = nil, levelDb: Double? = nil, levelRaw: Double? = nil, mode: String = "post_fader", preFader: Bool = false, muted: Bool = false) {
        self.destination = destination
        self.destinationTrackId = destinationTrackId
        self.destinationIndex = destinationIndex
        self.levelDb = levelDb
        self.levelRaw = levelRaw
        self.mode = mode
        self.preFader = preFader
        self.muted = muted
    }

    public var jsonObject: [String: Any] {
        var obj: [String: Any] = [
            "destination": destination,
            "mode": mode,
            "pre_fader": preFader,
            "muted": muted
        ]
        obj["destination_track_id"] = destinationTrackId ?? NSNull()
        obj["destination_index"] = destinationIndex.map { $0 as Any } ?? NSNull()
        obj["level_db"] = levelDb.map { alRound($0, 2) as Any } ?? NSNull()
        obj["level_raw"] = levelRaw.map { alRound($0, 6) as Any } ?? NSNull()
        return obj
    }
}

public struct DAWNote: Equatable {
    public var pitch: Int
    public var velocity: Int
    /// Beats on the project timeline.
    public var startBeat: Double
    public var durationBeats: Double
    /// 1-based MIDI channel.
    public var channel: Int
    public var clipId: String?
    public var clipName: String?

    public init(pitch: Int, velocity: Int, startBeat: Double, durationBeats: Double, channel: Int = 1, clipId: String? = nil, clipName: String? = nil) {
        self.pitch = pitch
        self.velocity = velocity
        self.startBeat = startBeat
        self.durationBeats = durationBeats
        self.channel = channel
        self.clipId = clipId
        self.clipName = clipName
    }

    /// Compact tuple required by the MCP contract: [pitch, velocity, startBeat, durationBeats, channel]
    public var arrayValue: [Any] {
        return [pitch, velocity, alRound(startBeat, 6), alRound(durationBeats, 6), channel]
    }

    public var jsonObject: [String: Any] {
        var obj: [String: Any] = [
            "pitch": pitch,
            "velocity": velocity,
            "start_beat": alRound(startBeat, 6),
            "duration_beats": alRound(durationBeats, 6),
            "channel": channel
        ]
        obj["clip_id"] = clipId ?? NSNull()
        obj["clip_name"] = clipName ?? NSNull()
        return obj
    }
}

public struct DAWClip: Equatable {
    public var id: String
    public var name: String
    /// "audio" | "midi"
    public var type: String
    public var startBeat: Double?
    public var lengthBeats: Double?
    public var startSeconds: Double?
    public var lengthSeconds: Double?
    public var muted: Bool
    public var looped: Bool?
    /// "arrangement" | "session"
    public var location: String
    public var sourceFile: String?
    public var color: String?
    public var notes: [DAWNote]

    public init(id: String, name: String, type: String, startBeat: Double? = nil, lengthBeats: Double? = nil, startSeconds: Double? = nil, lengthSeconds: Double? = nil, muted: Bool = false, looped: Bool? = nil, location: String = "arrangement", sourceFile: String? = nil, color: String? = nil, notes: [DAWNote] = []) {
        self.id = id
        self.name = name
        self.type = type
        self.startBeat = startBeat
        self.lengthBeats = lengthBeats
        self.startSeconds = startSeconds
        self.lengthSeconds = lengthSeconds
        self.muted = muted
        self.looped = looped
        self.location = location
        self.sourceFile = sourceFile
        self.color = color
        self.notes = notes
    }

    public var noteCount: Int { return notes.count }

    public var jsonObject: [String: Any] {
        var obj: [String: Any] = [
            "id": id,
            "name": name,
            "type": type,
            "muted": muted,
            "location": location,
            "note_count": notes.count
        ]
        obj["start_beats"] = startBeat.map { alRound($0, 6) as Any } ?? NSNull()
        obj["length_beats"] = lengthBeats.map { alRound($0, 6) as Any } ?? NSNull()
        obj["start_seconds"] = startSeconds.map { alRound($0, 4) as Any } ?? NSNull()
        obj["length_seconds"] = lengthSeconds.map { alRound($0, 4) as Any } ?? NSNull()
        obj["looped"] = looped.map { $0 as Any } ?? NSNull()
        obj["source_file"] = sourceFile ?? NSNull()
        obj["color"] = color ?? NSNull()
        return obj
    }
}

public struct DAWAutomationPoint: Equatable {
    public var timeBeats: Double?
    public var timeSeconds: Double?
    public var value: Double
    public var shape: Int?

    public init(timeBeats: Double? = nil, timeSeconds: Double? = nil, value: Double, shape: Int? = nil) {
        self.timeBeats = timeBeats
        self.timeSeconds = timeSeconds
        self.value = value
        self.shape = shape
    }

    public var jsonObject: [String: Any] {
        var obj: [String: Any] = ["value": alRound(value, 6)]
        obj["time_beats"] = timeBeats.map { alRound($0, 6) as Any } ?? NSNull()
        obj["time_seconds"] = timeSeconds.map { alRound($0, 4) as Any } ?? NSNull()
        obj["shape"] = shape.map { $0 as Any } ?? NSNull()
        return obj
    }
}

public struct DAWAutomationLane: Equatable {
    public var id: String?
    public var name: String
    public var targetId: String?
    public var enabled: Bool
    public var points: [DAWAutomationPoint]

    public init(id: String? = nil, name: String, targetId: String? = nil, enabled: Bool = true, points: [DAWAutomationPoint] = []) {
        self.id = id
        self.name = name
        self.targetId = targetId
        self.enabled = enabled
        self.points = points
    }

    public var pointCount: Int { return points.count }

    private var stats: (min: Double?, max: Double?, mean: Double?, first: Double?, last: Double?) {
        guard !points.isEmpty else { return (nil, nil, nil, nil, nil) }
        let values = points.map { $0.value }
        let minV = values.min()
        let maxV = values.max()
        let mean = values.reduce(0, +) / Double(values.count)
        return (minV, maxV, mean, values.first, values.last)
    }

    public func jsonObject(includePoints: Bool, maxPoints: Int = 100) -> [String: Any] {
        let s = stats
        var obj: [String: Any] = [
            "name": name,
            "enabled": enabled,
            "point_count": points.count
        ]
        obj["id"] = id ?? NSNull()
        obj["target_id"] = targetId ?? NSNull()
        obj["min"] = s.min.map { alRound($0, 6) as Any } ?? NSNull()
        obj["max"] = s.max.map { alRound($0, 6) as Any } ?? NSNull()
        obj["mean"] = s.mean.map { alRound($0, 6) as Any } ?? NSNull()
        obj["first"] = s.first.map { alRound($0, 6) as Any } ?? NSNull()
        obj["last"] = s.last.map { alRound($0, 6) as Any } ?? NSNull()
        if includePoints {
            let capped = Array(points.prefix(max(0, maxPoints)))
            obj["points"] = capped.map { $0.jsonObject }
            obj["points_truncated"] = points.count > capped.count
        }
        return obj
    }
}

public struct DAWTrack: Equatable {
    public var id: String
    /// 1-based track index in the DAW (master uses 0).
    public var index: Int
    public var name: String
    /// "audio" | "midi" | "instrument" | "bus" | "folder" | "return" | "master" | "unknown"
    public var type: String
    public var muted: Bool
    public var soloed: Bool
    public var armed: Bool
    public var volumeDb: Double?
    public var volumeRaw: Double?
    public var pan: Double?
    public var color: String?
    public var inputRouting: String?
    public var outputRouting: String?
    public var parentId: String?
    public var folderDepth: Int?
    public var sends: [DAWSend]
    public var plugins: [DAWPlugin]
    public var clips: [DAWClip]
    public var automation: [DAWAutomationLane]
    /// Live meter peak in dB (when a live bridge reports it); nil for file-only snapshots.
    public var peakDb: Double?

    public init(id: String, index: Int, name: String, type: String, muted: Bool = false, soloed: Bool = false, armed: Bool = false, volumeDb: Double? = nil, volumeRaw: Double? = nil, pan: Double? = nil, color: String? = nil, inputRouting: String? = nil, outputRouting: String? = nil, parentId: String? = nil, folderDepth: Int? = nil, sends: [DAWSend] = [], plugins: [DAWPlugin] = [], clips: [DAWClip] = [], automation: [DAWAutomationLane] = [], peakDb: Double? = nil) {
        self.id = id
        self.index = index
        self.name = name
        self.type = type
        self.muted = muted
        self.soloed = soloed
        self.armed = armed
        self.volumeDb = volumeDb
        self.volumeRaw = volumeRaw
        self.pan = pan
        self.color = color
        self.inputRouting = inputRouting
        self.outputRouting = outputRouting
        self.parentId = parentId
        self.folderDepth = folderDepth
        self.sends = sends
        self.plugins = plugins
        self.clips = clips
        self.automation = automation
        self.peakDb = peakDb
    }

    public var alias: String {
        if type == "master" { return "Main Mix" }
        return TrackAliasRule.alias(rawType: type, index: max(1, index))
    }

    public var midiNoteCount: Int {
        return clips.reduce(0) { $0 + $1.notes.count }
    }

    /// All MIDI notes on the track in timeline order, annotated with clip id/name.
    public func allNotes() -> [DAWNote] {
        var out: [DAWNote] = []
        for clip in clips {
            for noteValue in clip.notes {
                var note = noteValue
                if note.clipId == nil { note.clipId = clip.id }
                if note.clipName == nil { note.clipName = clip.name }
                out.append(note)
            }
        }
        out.sort { a, b in
            if a.startBeat != b.startBeat { return a.startBeat < b.startBeat }
            if a.pitch != b.pitch { return a.pitch < b.pitch }
            return a.clipId ?? "" < b.clipId ?? ""
        }
        return out
    }

    public func jsonObject(detail: String, includeAutomationPoints: Bool = false, maxAutomationPoints: Int = 100, maxClips: Int = 500) -> [String: Any] {
        var obj: [String: Any] = [
            "id": id,
            "index": index,
            "name": name,
            "alias": alias,
            "type": type,
            "muted": muted,
            "soloed": soloed,
            "armed": armed,
            "signal_available": false,
            "plugin_count": plugins.count,
            "plugin_names": plugins.map { $0.name },
            "send_count": sends.count,
            "clip_count": clips.count,
            "midi_note_count": midiNoteCount,
            "automation_lane_count": automation.count
        ]
        obj["volume_db"] = volumeDb.map { alRound($0, 2) as Any } ?? NSNull()
        obj["volume_raw"] = volumeRaw.map { alRound($0, 6) as Any } ?? NSNull()
        obj["pan"] = pan.map { alRound($0, 4) as Any } ?? NSNull()
        obj["color"] = color ?? NSNull()
        obj["input_routing"] = inputRouting ?? NSNull()
        obj["output_routing"] = outputRouting ?? NSNull()
        obj["parent_id"] = parentId ?? NSNull()
        obj["folder_depth"] = folderDepth.map { $0 as Any } ?? NSNull()
        obj["peak_db"] = peakDb.map { alRound($0, 2) as Any } ?? NSNull()
        if detail == "full" {
            obj["plugins"] = plugins.map { $0.jsonObject() }
            obj["sends"] = sends.map { $0.jsonObject }
            let cappedClips = Array(clips.prefix(max(0, maxClips)))
            obj["clips"] = cappedClips.map { $0.jsonObject }
            obj["clips_truncated"] = clips.count > cappedClips.count
            obj["automation"] = automation.map { $0.jsonObject(includePoints: includeAutomationPoints, maxPoints: maxAutomationPoints) }
        } else {
            // summary keeps the response compact and token-friendly
            obj["clips"] = clips.map { clip -> [String: Any] in
                var c: [String: Any] = ["id": clip.id, "name": clip.name, "type": clip.type, "muted": clip.muted]
                c["start_beats"] = clip.startBeat.map { alRound($0, 6) as Any } ?? NSNull()
                c["length_beats"] = clip.lengthBeats.map { alRound($0, 6) as Any } ?? NSNull()
                return c
            }
        }
        return obj
    }
}

public struct DAWLoadResult {
    public var session: DAWSession?
    public var probe: DAWAdapterProbe
    public var warnings: [String]

    public init(session: DAWSession?, probe: DAWAdapterProbe, warnings: [String] = []) {
        self.session = session
        self.probe = probe
        self.warnings = warnings
    }
}

public struct DAWAdapterProbe {
    public var id: String
    public var name: String
    public var connected: Bool
    /// "connected" | "not_configured" | "not_running" | "project_file_missing" | "unreachable" | "parse_error" | "idle"
    public var state: String
    public var source: String?
    public var projectPath: String?
    public var live: Bool
    public var message: String?
    public var diagnostics: [String: Any]
    public var dataCapabilities: [String]

    public init(id: String, name: String, connected: Bool, state: String, source: String? = nil, projectPath: String? = nil, live: Bool = false, message: String? = nil, diagnostics: [String: Any] = [:], dataCapabilities: [String] = []) {
        self.id = id
        self.name = name
        self.connected = connected
        self.state = state
        self.source = source
        self.projectPath = projectPath
        self.live = live
        self.message = message
        self.diagnostics = diagnostics
        self.dataCapabilities = dataCapabilities
    }

    public var jsonObject: [String: Any] {
        var obj: [String: Any] = [
            "id": id,
            "name": name,
            "connected": connected,
            "state": state,
            "live": live,
            "data_capabilities": dataCapabilities
        ]
        obj["source"] = source ?? NSNull()
        obj["project_path"] = projectPath ?? NSNull()
        obj["message"] = message ?? NSNull()
        obj["diagnostics"] = diagnostics.isEmpty ? NSNull() : diagnostics
        return obj
    }
}

public struct DAWSession: Equatable {
    public var adapterId: String
    public var dawName: String
    public var dawVersion: String?
    /// "project_file" | "reaper_web_remote" | "ableton_osc" | "logic_process" | "ptsl_bridge" | "live"
    public var source: String
    public var live: Bool
    public var projectName: String?
    public var projectPath: String?
    public var projectFormat: String?
    public var tempoBpm: Double?
    public var timeSignature: DAWTimeSignature?
    public var sampleRateHz: Double?
    public var playhead: DAWPlayhead?
    public var selection: DAWRange?
    public var loop: DAWLoopInfo?
    public var markers: [DAWMarker]
    public var master: DAWTrack?
    public var tracks: [DAWTrack]
    public var transport: DAWTransportInfo?
    public var warnings: [String]

    public init(adapterId: String, dawName: String, dawVersion: String? = nil, source: String, live: Bool = false, projectName: String? = nil, projectPath: String? = nil, projectFormat: String? = nil, tempoBpm: Double? = nil, timeSignature: DAWTimeSignature? = nil, sampleRateHz: Double? = nil, playhead: DAWPlayhead? = nil, selection: DAWRange? = nil, loop: DAWLoopInfo? = nil, markers: [DAWMarker] = [], master: DAWTrack? = nil, tracks: [DAWTrack] = [], transport: DAWTransportInfo? = nil, warnings: [String] = []) {
        self.adapterId = adapterId
        self.dawName = dawName
        self.dawVersion = dawVersion
        self.source = source
        self.live = live
        self.projectName = projectName
        self.projectPath = projectPath
        self.projectFormat = projectFormat
        self.tempoBpm = tempoBpm
        self.timeSignature = timeSignature
        self.sampleRateHz = sampleRateHz
        self.playhead = playhead
        self.selection = selection
        self.loop = loop
        self.markers = markers
        self.master = master
        self.tracks = tracks
        self.transport = transport
        self.warnings = warnings
    }

    public func beats(fromSeconds seconds: Double) -> Double? {
        guard let bpm = tempoBpm, bpm > 0 else { return nil }
        return seconds * bpm / 60.0
    }

    public func seconds(fromBeats beats: Double) -> Double? {
        guard let bpm = tempoBpm, bpm > 0 else { return nil }
        return beats * 60.0 / bpm
    }

    public func filteredTracks(trackFilter: [String]?) -> [DAWTrack] {
        guard let filter = trackFilter, !filter.isEmpty else { return tracks }
        let wanted = Set(filter.map { $0.lowercased() })
        return tracks.filter { t in
            let keys = [t.id, String(t.index), t.name, t.alias].map { $0.lowercased() }
            return keys.contains { wanted.contains($0) }
        }
    }

    /// Session-wide DAW data (everything except the track list, which the server emits at top level).
    public func dawJSONObject(detail: String, trackFilter: [String]?, includeAutomationPoints: Bool = false, maxAutomationPoints: Int = 100) -> [String: Any] {
        let filtered = filteredTracks(trackFilter: trackFilter)
        var obj: [String: Any] = [
            "adapter": adapterId,
            "daw_name": dawName,
            "connected": true,
            "live": live,
            "source": source,
            "track_count": tracks.count,
            "returned_track_count": filtered.count,
            "markers": markers.map { $0.jsonObject },
            "warnings": warnings
        ]
        obj["daw_version"] = dawVersion ?? NSNull()
        obj["project_name"] = projectName ?? NSNull()
        obj["project_path"] = projectPath ?? NSNull()
        obj["format"] = projectFormat ?? NSNull()
        obj["tempo_bpm"] = tempoBpm.map { alRound($0, 4) as Any } ?? NSNull()
        obj["time_signature"] = timeSignature?.jsonObject ?? NSNull()
        obj["sample_rate_hz"] = sampleRateHz.map { alRound($0, 2) as Any } ?? NSNull()
        obj["playhead"] = playhead?.jsonObject ?? NSNull()
        obj["selection"] = selection?.jsonObject ?? NSNull()
        obj["loop"] = loop?.jsonObject ?? NSNull()
        obj["master"] = master.map { $0.jsonObject(detail: "full", includeAutomationPoints: includeAutomationPoints, maxAutomationPoints: maxAutomationPoints) } ?? NSNull()
        obj["transport"] = transport?.jsonObject ?? NSNull()
        return obj
    }
}

// MARK: - Config & adapter status

public struct DAWConfig: Codable, Equatable {
    public var adapter: String?
    public var projectPath: String?
    public var reaperProject: String?
    public var abletonProject: String?
    public var logicProject: String?
    public var reaperWebURL: String?
    public var reaperWebPort: Int?
    public var abletonOSCEnabled: Bool?
    public var abletonOSCHost: String?
    public var abletonOSCPort: Int?
    public var abletonOSCReplyPort: Int?
    public var ptslBridgeURL: String?
    public var redactNames: Bool?
    public var configFilePath: String?
    public var configError: String?

    public init() {}

    enum CodingKeys: String, CodingKey {
        case adapter, projectPath, reaperProject, abletonProject, logicProject
        case reaperWebURL, reaperWebPort
        case abletonOSCEnabled, abletonOSCHost, abletonOSCPort, abletonOSCReplyPort
        case ptslBridgeURL, redactNames
    }

    public static func load(homeDirectory: URL) -> DAWConfig {
        var config = DAWConfig()
        let env = ProcessInfo.processInfo.environment
        let fileURL: URL
        if let override = env["AUDITORY_LINK_DAW_CONFIG"], !override.isEmpty {
            fileURL = alExpandPathURL(override, relativeTo: homeDirectory)
        } else {
            fileURL = homeDirectory.appendingPathComponent("daw.json")
        }
        if FileManager.default.fileExists(atPath: fileURL.path) {
            config.configFilePath = fileURL.path
            do {
                let data = try Data(contentsOf: fileURL)
                let decoded = try JSONDecoder().decode(DAWConfig.self, from: data)
                config.adapter = decoded.adapter
                config.projectPath = decoded.projectPath
                config.reaperProject = decoded.reaperProject
                config.abletonProject = decoded.abletonProject
                config.logicProject = decoded.logicProject
                config.reaperWebURL = decoded.reaperWebURL
                config.reaperWebPort = decoded.reaperWebPort
                config.abletonOSCEnabled = decoded.abletonOSCEnabled
                config.abletonOSCHost = decoded.abletonOSCHost
                config.abletonOSCPort = decoded.abletonOSCPort
                config.abletonOSCReplyPort = decoded.abletonOSCReplyPort
                config.ptslBridgeURL = decoded.ptslBridgeURL
                config.redactNames = decoded.redactNames
            } catch {
                config.configError = "daw.json 파싱 실패: \(error)"
            }
        }
        if let v = env["AUDITORY_LINK_DAW_ADAPTER"], !v.isEmpty { config.adapter = v }
        if let v = env["AUDITORY_LINK_DAW_PROJECT"], !v.isEmpty { config.projectPath = v }
        if let v = env["AUDITORY_LINK_REAPER_PROJECT"], !v.isEmpty { config.reaperProject = v }
        if let v = env["AUDITORY_LINK_ABLETON_PROJECT"], !v.isEmpty { config.abletonProject = v }
        if let v = env["AUDITORY_LINK_LOGIC_PROJECT"], !v.isEmpty { config.logicProject = v }
        if let v = env["AUDITORY_LINK_REAPER_WEB_URL"], !v.isEmpty { config.reaperWebURL = v }
        if let v = env["AUDITORY_LINK_REAPER_WEB_PORT"], let p = Int(v) { config.reaperWebPort = p }
        if let v = env["AUDITORY_LINK_ABLETON_OSC"], !v.isEmpty {
            config.abletonOSCEnabled = (v == "1" || v.lowercased() == "true" || v.lowercased() == "yes")
        }
        if let v = env["AUDITORY_LINK_ABLETON_OSC_HOST"], !v.isEmpty { config.abletonOSCHost = v }
        if let v = env["AUDITORY_LINK_ABLETON_OSC_PORT"], let p = Int(v) { config.abletonOSCPort = p }
        if let v = env["AUDITORY_LINK_ABLETON_OSC_REPLY_PORT"], let p = Int(v) { config.abletonOSCReplyPort = p }
        if let v = env["AUDITORY_LINK_PTSL_BRIDGE"], !v.isEmpty { config.ptslBridgeURL = v }
        if let v = env["AUDITORY_LINK_DAW_REDACT_NAMES"], !v.isEmpty {
            config.redactNames = (v == "1" || v.lowercased() == "true")
        }
        // If only an adapter-specific path is set, promote it to the generic project path.
        if config.projectPath == nil {
            if let p = config.reaperProject, !p.isEmpty { config.projectPath = p }
            else if let p = config.abletonProject, !p.isEmpty { config.projectPath = p }
            else if let p = config.logicProject, !p.isEmpty { config.projectPath = p }
        }
        return config
    }
}

public enum DAWDataCapabilities {
    public static let all: [String] = [
        "session_globals", "tempo", "time_signature", "sample_rate", "playhead", "selection", "loop",
        "markers", "master_bus", "tracks", "track_routing", "plugins", "plugin_parameters",
        "sends", "clips", "midi_notes", "automation", "live_transport"
    ]

    public static let reaper: [String] = [
        "session_globals", "tempo", "time_signature", "sample_rate", "playhead", "selection", "loop",
        "markers", "master_bus", "tracks", "track_routing", "plugins", "plugin_parameters",
        "sends", "clips", "midi_notes", "automation"
    ]
    public static let reaperLive: [String] = reaper + ["live_transport"]

    public static let ableton: [String] = [
        "session_globals", "tempo", "time_signature", "playhead", "selection", "loop",
        "markers", "master_bus", "tracks", "track_routing", "plugins", "plugin_parameters",
        "sends", "clips", "midi_notes", "automation"
    ]
    public static let abletonLive: [String] = ableton + ["live_transport"]

    public static let logic: [String] = [
        "session_globals", "tempo", "time_signature", "sample_rate", "tracks"
    ]

    public static let proTools: [String] = [
        "session_globals", "tempo", "time_signature", "sample_rate", "playhead", "selection", "loop",
        "markers", "tracks", "live_transport"
    ]
}

// MARK: - Shared helpers for adapters

public enum DAWGzip {
    /// Decompresses gzip data using the system `gzip -dc` (macOS always ships /usr/bin/gzip).
    /// If the data is not gzip, it is returned unchanged (some .als files are plain XML).
    public static func decompress(data: Data) throws -> Data {
        guard data.count >= 2 else { return data }
        let magic: [UInt8] = [0x1f, 0x8b]
        if [data[data.startIndex], data[data.startIndex + 1]] != magic {
            return data
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        process.arguments = ["-dc"]
        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardInput = inPipe
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()
        let writeQueue = DispatchQueue(label: "com.wonheejang.auditorylink.gzip-write")
        let payload = data
        writeQueue.async {
            inPipe.fileHandleForWriting.write(payload)
            try? inPipe.fileHandleForWriting.close()
        }
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let errText = String(data: errData, encoding: .utf8) ?? ""
            throw DAWParseError.decompressionFailed("gzip exit \(process.terminationStatus): \(errText)")
        }
        return outData
    }

    public static func decompressFile(_ url: URL) throws -> Data {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw DAWParseError.fileNotFound(url.path)
        }
        guard let data = try? Data(contentsOf: url) else {
            throw DAWParseError.unreadable(url.path)
        }
        if data.count >= 2 && data[data.startIndex] == 0x1f && data[data.startIndex + 1] == 0x8b {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
            process.arguments = ["-dc", url.path]
            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe
            try process.run()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            if process.terminationStatus != 0 {
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                let errText = String(data: errData, encoding: .utf8) ?? ""
                throw DAWParseError.decompressionFailed("gzip exit \(process.terminationStatus): \(errText)")
            }
            return outData
        }
        return data
    }
}
