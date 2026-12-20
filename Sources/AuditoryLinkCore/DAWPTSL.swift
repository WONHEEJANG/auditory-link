import Foundation
#if canImport(AppKit)
import AppKit
#endif

private func ptslDouble(_ any: Any?) -> Double? {
    if let n = any as? NSNumber { return n.doubleValue }
    if let d = any as? Double { return d }
    if let s = any as? String { return Double(s) }
    return nil
}

// MARK: - Pro Tools PTSL command / response mapping

public struct PTSLCommandSpec {
    public let id: String
    public let name: String
    public let requestDefaults: [String: Any]
    public let responseFields: [String]

    public init(id: String, name: String, requestDefaults: [String: Any] = [:], responseFields: [String] = []) {
        self.id = id
        self.name = name
        self.requestDefaults = requestDefaults
        self.responseFields = responseFields
    }

    public var jsonObject: [String: Any] {
        return ["id": id, "name": name, "response_fields": responseFields]
    }
}

public enum PTSLCommandMap {
    public static let getSessionName = PTSLCommandSpec(id: "CId_GetSessionName", name: "GetSessionName", requestDefaults: [:], responseFields: ["session_name"])
    public static let getSessionSampleRate = PTSLCommandSpec(id: "CId_GetSessionSampleRate", name: "GetSessionSampleRate", requestDefaults: [:], responseFields: ["session_sample_rate"])
    public static let getSessionLength = PTSLCommandSpec(id: "CId_GetSessionLength", name: "GetSessionLength", requestDefaults: [:], responseFields: ["session_length"])
    public static let getTrackList = PTSLCommandSpec(
        id: "CId_GetTrackList",
        name: "GetTrackList",
        requestDefaults: [
            "pagination_request": ["limit": 1000, "offset": 0],
            "track_filter_list": [["filter": 0, "is_inverted": false]]
        ],
        responseFields: ["track_list"]
    )
    public static let getTransportState = PTSLCommandSpec(id: "CId_GetTransportState", name: "GetTransportState", requestDefaults: [:], responseFields: ["current_setting"])
    public static let getTransportArmed = PTSLCommandSpec(id: "CId_GetTransportArmed", name: "GetTransportArmed", requestDefaults: [:], responseFields: ["is_transport_armed"])
    public static let getPlaybackModes = PTSLCommandSpec(id: "CId_GetPlaybackModes", name: "GetPlaybackModes", requestDefaults: [:], responseFields: ["current_settings"])
    public static let getTimelineSelection = PTSLCommandSpec(id: "CId_GetTimelineSelection", name: "GetTimelineSelection", requestDefaults: [:], responseFields: ["in_time", "out_time", "start_time", "end_time"])
    public static let getMemoryLocations = PTSLCommandSpec(id: "CId_GetMemoryLocations", name: "GetMemoryLocations", requestDefaults: [:], responseFields: ["memory_locations", "marker_list"])

    public static let all: [PTSLCommandSpec] = [
        getSessionName, getSessionSampleRate, getSessionLength, getTrackList,
        getTransportState, getTransportArmed, getPlaybackModes, getTimelineSelection, getMemoryLocations
    ]
}

public struct ProToolsProcessInfo: Equatable {
    public var running: Bool
    public var processIdentifiers: [Int32]

    public init(running: Bool = false, processIdentifiers: [Int32] = []) {
        self.running = running
        self.processIdentifiers = processIdentifiers
    }
}

public protocol ProToolsProcessDetecting {
    func detect() -> ProToolsProcessInfo
}

public final class DefaultProToolsProcessDetector: ProToolsProcessDetecting {
    public init() {}

    public func detect() -> ProToolsProcessInfo {
        var info = ProToolsProcessInfo()
        #if canImport(AppKit)
        let apps = NSWorkspace.shared.runningApplications.filter { app in
            let bid = app.bundleIdentifier?.lowercased() ?? ""
            return bid == "com.avid.protools" || bid.hasPrefix("com.avid.protools")
        }
        if !apps.isEmpty {
            info.running = true
            info.processIdentifiers = apps.map { $0.processIdentifier }
        }
        #endif
        return info
    }
}

/// Pro Tools PTSL adapter. Talks to a local JSON bridge that forwards PTSL commands
/// (Pro Tools 2022.12+ Scripting SDK) and maps responses into the unified DAWSession.
/// When Pro Tools / the bridge is absent it returns actionable diagnostics.
public final class PTSLAdapter {
    public let bridgeURL: URL?
    private let transport: PTSLTransport?
    private let processDetector: ProToolsProcessDetecting
    private let timeout: TimeInterval

    public init(bridgeURL: URL?, transport: PTSLTransport? = nil, processDetector: ProToolsProcessDetecting = DefaultProToolsProcessDetector(), timeout: TimeInterval = 1.5) {
        self.bridgeURL = bridgeURL
        if let t = transport {
            self.transport = t
        } else if let url = bridgeURL {
            self.transport = PTSLHTTPBridgeTransport(bridgeURL: url)
        } else {
            self.transport = nil
        }
        self.processDetector = processDetector
        self.timeout = timeout
    }

    public func load() -> DAWLoadResult {
        let proc = processDetector.detect()
        guard let transport = transport else {
            let probe = DAWAdapterProbe(
                id: "pro-tools",
                name: "Pro Tools (PTSL)",
                connected: false,
                state: "not_configured",
                source: nil,
                projectPath: nil,
                live: false,
                message: proc.running
                    ? "Pro Tools 프로세스는 실행 중이지만 PTSL JSON 브리지가 설정되지 않았습니다."
                    : "Pro Tools PTSL 브리지가 설정되지 않았습니다.",
                diagnostics: [
                    "pro_tools_process_running": proc.running,
                    "pro_tools_process_ids": proc.processIdentifiers.map { Int($0) },
                    "requirements": [
                        "Pro Tools 2022.12 이상에서 Preferences → Scripting → PTSL 활성화",
                        "로컬 PTSL gRPC ↔ HTTP JSON 브리지를 실행하고 AUDITORY_LINK_PTSL_BRIDGE 또는 daw.json ptslBridgeURL 지정",
                        "브리지 프로토콜: POST {command: PTSL 명령 이름, request: 요청 JSON} → {response: 응답 JSON}"
                    ],
                    "commands": PTSLCommandMap.all.map { $0.jsonObject }
                ],
                dataCapabilities: DAWDataCapabilities.proTools
            )
            return DAWLoadResult(session: nil, probe: probe, warnings: [])
        }

        // First command also acts as connectivity probe.
        let nameReply = transport.send(command: PTSLCommandMap.getSessionName.name, request: [:], timeout: timeout)
        guard nameReply.ok else {
            let probe = DAWAdapterProbe(
                id: "pro-tools",
                name: "Pro Tools (PTSL)",
                connected: false,
                state: "unreachable",
                source: nil,
                projectPath: bridgeURL?.absoluteString,
                live: false,
                message: "PTSL 브리지에 연결하지 못했습니다: \(nameReply.error ?? "unknown error")",
                diagnostics: [
                    "bridge_url": bridgeURL?.absoluteString ?? NSNull(),
                    "error": nameReply.error ?? NSNull(),
                    "pro_tools_process_running": proc.running,
                    "commands": PTSLCommandMap.all.map { $0.jsonObject },
                    "requirements": [
                        "Pro Tools 2022.12+ 세션 열림 + PTSL 활성화",
                        "브리지가 POST {command, request} → {response} JSON을 응답해야 함"
                    ]
                ],
                dataCapabilities: DAWDataCapabilities.proTools
            )
            return DAWLoadResult(session: nil, probe: probe, warnings: [])
        }

        var commandErrors: [String: String] = [:]
        func run(_ spec: PTSLCommandSpec) -> [String: Any] {
            let r = transport.send(command: spec.name, request: spec.requestDefaults, timeout: timeout)
            if !r.ok {
                commandErrors[spec.name] = r.error ?? "error"
                return [:]
            }
            return r.body
        }

        let nameBody = nameReply.body
        let sessionName = (nameBody["session_name"] as? String) ?? (nameBody["name"] as? String) ?? ""
        let sampleRateBody = run(PTSLCommandMap.getSessionSampleRate)
        let sampleRate = ptslDouble(sampleRateBody["session_sample_rate"]) ?? ptslDouble(sampleRateBody["sample_rate"])
        let lengthBody = run(PTSLCommandMap.getSessionLength)
        let sessionLength = (lengthBody["session_length"] as? String) ?? ""
        let transportBody = run(PTSLCommandMap.getTransportState)
        let transportRaw = (transportBody["current_setting"] as? String) ?? (transportBody["state"] as? String) ?? ""
        let armedBody = run(PTSLCommandMap.getTransportArmed)
        let armed = (armedBody["is_transport_armed"] as? Bool) ?? false
        let modesBody = run(PTSLCommandMap.getPlaybackModes)
        let modes = (modesBody["current_settings"] as? [Any]) ?? []
        let modeStrings = modes.compactMap { $0 as? String }
        let loopOn = modeStrings.contains { $0.lowercased().contains("loop") }
        let selectionBody = run(PTSLCommandMap.getTimelineSelection)
        let markersBody = run(PTSLCommandMap.getMemoryLocations)
        let trackBody = run(PTSLCommandMap.getTrackList)

        // Session state strings from PTSL enums
        let lowerState = transportRaw.lowercased()
        let stateName: String
        let playing: Bool
        let recording: Bool
        if lowerState.contains("record") {
            stateName = "recording"; playing = true; recording = true
        } else if lowerState.contains("play") {
            stateName = "playing"; playing = true; recording = false
        } else if lowerState.contains("pause") {
            stateName = "paused"; playing = false; recording = false
        } else if lowerState.contains("stop") || lowerState.isEmpty {
            stateName = "stopped"; playing = false; recording = false
        } else {
            stateName = "unknown"; playing = false; recording = false
        }

        var tracks: [DAWTrack] = []
        let rawTracks = (trackBody["track_list"] as? [Any]) ?? (trackBody["tracks"] as? [Any]) ?? []
        for (i, item) in rawTracks.enumerated() {
            guard let dict = item as? [String: Any] else { continue }
            let name = (dict["name"] as? String) ?? (dict["track_name"] as? String) ?? "Track \(i + 1)"
            let rawType = ((dict["type"] as? String) ?? (dict["track_type"] as? String) ?? "").lowercased()
            var type = "audio"
            if rawType.contains("midi") || rawType.contains("instrument") { type = "midi" }
            else if rawType.contains("aux") || rawType.contains("bus") || rawType.contains("master") { type = "bus" }
            else if rawType.contains("audio") || rawType.isEmpty { type = "audio" }
            let trackId = (dict["id"] as? String) ?? "ptsl-track-\(i + 1)"
            tracks.append(DAWTrack(
                id: trackId,
                index: i + 1,
                name: name,
                type: type,
                muted: (dict["mute"] as? Bool) ?? (dict["muted"] as? Bool) ?? false,
                soloed: (dict["solo"] as? Bool) ?? (dict["soloed"] as? Bool) ?? false,
                armed: (dict["record_armed"] as? Bool) ?? false,
                volumeDb: nil,
                volumeRaw: nil,
                pan: nil,
                color: nil,
                inputRouting: nil,
                outputRouting: nil,
                parentId: nil,
                folderDepth: nil,
                sends: [],
                plugins: [],
                clips: [],
                automation: [],
                peakDb: nil
            ))
        }

        var selection: DAWRange? = nil
        let selStart = ptslDouble(selectionBody["start_time"]) ?? ptslDouble(selectionBody["in_time"])
        let selEnd = ptslDouble(selectionBody["end_time"]) ?? ptslDouble(selectionBody["out_time"])
        if let s = selStart, let e = selEnd {
            selection = DAWRange(startSeconds: s, endSeconds: e)
        }
        var markers: [DAWMarker] = []
        let rawMarkers = (markersBody["memory_locations"] as? [Any]) ?? (markersBody["marker_list"] as? [Any]) ?? []
        for (i, item) in rawMarkers.enumerated() {
            guard let dict = item as? [String: Any] else { continue }
            let name = (dict["name"] as? String) ?? "Marker \(i + 1)"
            let start = ptslDouble(dict["start_time"])
            let end = ptslDouble(dict["end_time"])
            let isRegion = (dict["is_region"] as? Bool) ?? ((end != nil && start != nil && end != start) || ((dict["time_properties"] as? String)?.lowercased().contains("region") ?? false))
            markers.append(DAWMarker(
                id: "ptsl-marker-\(i + 1)",
                name: name,
                kind: isRegion ? "region" : "marker",
                positionBeats: nil,
                positionSeconds: start,
                endBeats: nil,
                endSeconds: isRegion ? end : nil,
                color: nil
            ))
        }

        let warnings: [String] = commandErrors.isEmpty ? [] : ["일부 PTSL 명령이 실패했습니다: \(commandErrors.keys.sorted().joined(separator: ", "))"]
        let session = DAWSession(
            adapterId: "pro-tools",
            dawName: "Pro Tools",
            dawVersion: nil,
            source: "ptsl_bridge",
            live: true,
            projectName: sessionName.isEmpty ? nil : sessionName,
            projectPath: nil,
            projectFormat: "ptsl",
            tempoBpm: ptslDouble(nameBody["tempo"]) ?? ptslDouble(trackBody["tempo"]),
            timeSignature: nil,
            sampleRateHz: sampleRate,
            playhead: nil,
            selection: selection,
            loop: DAWLoopInfo(enabled: loopOn),
            markers: markers,
            master: nil,
            tracks: tracks,
            transport: DAWTransportInfo(state: stateName, playing: playing, recording: recording),
            warnings: warnings
        )
        var diag: [String: Any] = [
            "bridge_url": bridgeURL?.absoluteString ?? NSNull(),
            "pro_tools_process_running": proc.running,
            "session_name": sessionName,
            "session_length": sessionLength,
            "transport_armed": armed,
            "playback_modes": modeStrings,
            "commands_ok": PTSLCommandMap.all.map { $0.name }.filter { commandErrors[$0] == nil },
            "commands_failed": commandErrors,
            "command_map": PTSLCommandMap.all.map { $0.jsonObject }
        ]
        let probe = DAWAdapterProbe(
            id: "pro-tools",
            name: "Pro Tools (PTSL)",
            connected: true,
            state: "connected",
            source: "ptsl_bridge",
            projectPath: bridgeURL?.absoluteString,
            live: true,
            message: nil,
            diagnostics: diag,
            dataCapabilities: DAWDataCapabilities.proTools
        )
        return DAWLoadResult(session: session, probe: probe, warnings: warnings)
    }
}
