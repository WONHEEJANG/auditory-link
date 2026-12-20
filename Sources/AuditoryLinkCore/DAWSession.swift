import Foundation

public struct TrackAlias: Equatable {
    public let alias: String
    public let type: String
    public let signalAvailable: Bool

    public init(alias: String, type: String, signalAvailable: Bool) {
        self.alias = alias
        self.type = type
        self.signalAvailable = signalAvailable
    }
}

/// Track alias rule (PRD FR-09 / v1.1 review ④): real track names and file paths are NEVER transmitted.
/// Aliases are derived only from a coarse track type plus an ordinal — e.g. "Audio 1", "MIDI 2", "Bus 1".
public enum TrackAliasRule {
    public static func alias(rawType type: String, index: Int) -> String {
        let t = type.lowercased()
        let idx = max(1, index)
        if t.contains("master") || t.contains("main mix") || t.contains("mainmix") || t == "main_mix" {
            return "Main Mix"
        }
        if t.contains("midi") || t.contains("instrument") || t.contains("synth") { return "MIDI \(idx)" }
        if t.contains("bus") || t.contains("aux") || t.contains("return") { return "Bus \(idx)" }
        if t.contains("vocal") || t.contains("vox") { return "Vocal \(idx)" }
        if t.contains("drum") || t.contains("perc") { return "Drums \(idx)" }
        if t.contains("guitar") { return "Guitar \(idx)" }
        if t.contains("bass") { return "Bass \(idx)" }
        if t.contains("keys") || t.contains("piano") { return "Keys \(idx)" }
        return "Audio \(idx)"
    }
}

/// Read-only DAW session adapter interface (layer 2 of the hybrid architecture).
/// v0.4 ships real adapters in DAWReaper.swift, DAWAbleton.swift, DAWLogic.swift, DAWPTSL.swift,
/// coordinated by `DAWManager`. These legacy stub types remain for source compatibility.
public protocol DAWSessionProvider {
    var identifier: String { get }
    var displayName: String { get }
    var isConnected: Bool { get }
    /// Returns aliased tracks only — implementations must call `TrackAliasRule.alias` and never expose raw names.
    func tracks() -> [TrackAlias]
}

public struct ProToolsSessionStub: DAWSessionProvider {
    public init() {}
    public var identifier: String { "pro-tools-stub" }
    public var displayName: String { "Pro Tools (PTSL) — DAWPTSL.swift 어댑터 사용" }
    public var isConnected: Bool { false }
    public func tracks() -> [TrackAlias] { return [] }
}

public struct LogicSessionStub: DAWSessionProvider {
    public init() {}
    public var identifier: String { "logic-stub" }
    public var displayName: String { "Logic Pro — DAWLogic.swift 어댑터 사용" }
    public var isConnected: Bool { false }
    public func tracks() -> [TrackAlias] { return [] }
}

public enum DAWSupport {
    public static let providers: [DAWSessionProvider] = [ProToolsSessionStub(), LogicSessionStub()]

    public static var connectedProvider: DAWSessionProvider? {
        return providers.first { $0.isConnected }
    }

    /// No-adapter capability snapshot (static; the live server uses DAWManager.capabilitiesJSON(from:)).
    public static var capabilitiesJSON: [String: Any] {
        let placeholders: [DAWAdapterProbe] = [
            DAWAdapterProbe(id: "reaper", name: "REAPER", connected: false, state: "not_configured", message: "REAPER 어댑터 미연결", dataCapabilities: DAWDataCapabilities.reaper),
            DAWAdapterProbe(id: "ableton", name: "Ableton Live", connected: false, state: "not_configured", message: "Ableton 어댑터 미연결", dataCapabilities: DAWDataCapabilities.ableton),
            DAWAdapterProbe(id: "logic", name: "Logic Pro", connected: false, state: "not_configured", message: "Logic 어댑터 미연결", dataCapabilities: DAWDataCapabilities.logic),
            DAWAdapterProbe(id: "pro-tools", name: "Pro Tools (PTSL)", connected: false, state: "not_configured", message: "PTSL 브리지 미연결", dataCapabilities: DAWDataCapabilities.proTools)
        ]
        return [
            "daw": "none",
            "daw_session_supported": false,
            "rich_session_supported": false,
            "per_track_signal": false,
            "track_aliases_only": true,
            "supported_adapters": ["reaper", "ableton", "logic", "pro-tools"],
            "adapters": placeholders.map { $0.jsonObject },
            "supported_data": DAWDataCapabilities.all,
            "detail_tools": ["get_session", "get_track_detail", "get_midi_notes"],
            "stubs": [] as [String],
            "connected_adapter": NSNull(),
            "active_adapter": NSNull(),
            "live": false,
            "note": "DAW 어댑터 미연결 — 오디오 출력 신호만 관찰하며 트랙 목록은 별칭 1개(Main Mix)로 표시됩니다. v0.4 어댑터는 프로젝트 파일(.rpp/.als/.logicx) 또는 REAPER Web Remote·AbletonOSC·PTSL 브리지 설정 시 연결됩니다."
        ]
    }

    /// Current aliased track list. Without a connected DAW adapter the observed stereo output is reported as "Main Mix".
    public static func currentTracks() -> [TrackAlias] {
        if let provider = connectedProvider {
            let aliased = provider.tracks()
            if !aliased.isEmpty { return aliased }
        }
        return [TrackAlias(alias: "Main Mix", type: "main_mix", signalAvailable: false)]
    }
}
