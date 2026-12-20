import Foundation

public struct DAWManagerResult {
    public var session: DAWSession?
    public var activeProbe: DAWAdapterProbe?
    public var probes: [DAWAdapterProbe]
    public var configError: String?
    public var warnings: [String]
}

/// Auto-detection manager: picks a running DAW bridge (REAPER Web Remote, AbletonOSC, Logic Pro
/// process, Pro Tools PTSL bridge) or a configured project file (.rpp / .als / .logicx) and
/// returns the unified DAWSession.
public final class DAWManager {
    public let config: DAWConfig
    public let homeDirectory: URL?
    private let httpTransport: DAWHTTPTransport
    private let oscTransport: OSCDatagramTransport
    private let ptslTransport: PTSLTransport?
    private let logicDetector: LogicProcessDetecting
    private let proToolsDetector: ProToolsProcessDetecting
    private let fileManager: FileManager
    private let lock = NSLock()
    private var cachedResult: (date: Date, result: DAWManagerResult)?

    public init(config: DAWConfig,
                homeDirectory: URL? = nil,
                httpTransport: DAWHTTPTransport = URLSessionDAWHTTPTransport(),
                oscTransport: OSCDatagramTransport = UDPOSCTransport(),
                ptslTransport: PTSLTransport? = nil,
                logicDetector: LogicProcessDetecting = DefaultLogicProcessDetector(),
                proToolsDetector: ProToolsProcessDetecting = DefaultProToolsProcessDetector(),
                fileManager: FileManager = .default) {
        self.config = config
        self.homeDirectory = homeDirectory
        self.httpTransport = httpTransport
        self.oscTransport = oscTransport
        self.ptslTransport = ptslTransport
        self.logicDetector = logicDetector
        self.proToolsDetector = proToolsDetector
        self.fileManager = fileManager
    }

    public static func fromEnvironment(homeDirectory: URL) -> DAWManager {
        let cfg = DAWConfig.load(homeDirectory: homeDirectory)
        return DAWManager(config: cfg, homeDirectory: homeDirectory)
    }

    // MARK: - Candidate adapters

    private func reaperRunner(projectPath: String?, allowDefaultWeb: Bool) -> () -> DAWLoadResult {
        var webURL: URL? = nil
        if let s = config.reaperWebURL, !s.isEmpty { webURL = URL(string: s) }
        if webURL == nil, let p = config.reaperWebPort { webURL = URL(string: "http://127.0.0.1:\(p)") }
        if webURL == nil && allowDefaultWeb { webURL = URL(string: "http://127.0.0.1:8080") }
        let http = httpTransport
        let fm = fileManager
        return {
            let adapter = REAPERAdapter(projectPath: projectPath, webBaseURL: webURL, httpTransport: http, fileManager: fm)
            return adapter.load()
        }
    }

    private func abletonRunner(projectPath: String?, autoOSC: Bool) -> () -> DAWLoadResult {
        let enabled = config.abletonOSCEnabled ?? autoOSC
        let host = config.abletonOSCHost ?? "127.0.0.1"
        let port = UInt16(clamping: config.abletonOSCPort ?? 11000)
        let replyPort = UInt16(clamping: config.abletonOSCReplyPort ?? 11001)
        let osc = oscTransport
        let fm = fileManager
        return {
            let adapter = AbletonAdapter(projectPath: projectPath, oscEnabled: enabled, oscHost: host, oscPort: port, oscReplyPort: replyPort, oscTransport: osc, fileManager: fm)
            return adapter.load()
        }
    }

    private func logicRunner(projectPath: String?) -> () -> DAWLoadResult {
        let detector = logicDetector
        return {
            let adapter = LogicAdapter(projectPath: projectPath, detector: detector)
            return adapter.load()
        }
    }

    private func ptslRunner() -> () -> DAWLoadResult {
        var url: URL? = nil
        if let s = config.ptslBridgeURL, !s.isEmpty { url = URL(string: s) }
        let trans = ptslTransport
        let detector = proToolsDetector
        return {
            let adapter = PTSLAdapter(bridgeURL: url, transport: trans, processDetector: detector)
            return adapter.load()
        }
    }

    private func hasLogicxBundle(at url: URL) -> Bool {
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return false }
        if url.pathExtension.lowercased() == "logicx" { return true }
        if let children = try? fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
            return children.contains { $0.pathExtension.lowercased() == "logicx" }
        }
        return false
    }

    private func candidateLoaders() -> [() -> DAWLoadResult] {
        let explicit = (config.adapter ?? "auto").lowercased()
        let proj = config.projectPath
        if ["reaper", "ableton", "logic", "pro-tools"].contains(explicit) {
            switch explicit {
            case "reaper":
                return [reaperRunner(projectPath: config.reaperProject ?? proj, allowDefaultWeb: true)]
            case "ableton":
                return [abletonRunner(projectPath: config.abletonProject ?? proj, autoOSC: true)]
            case "logic":
                return [logicRunner(projectPath: config.logicProject ?? proj)]
            default:
                return [ptslRunner()]
            }
        }
        if let p = proj, !p.isEmpty {
            let url = alExpandPathURL(p)
            let ext = url.pathExtension.lowercased()
            if ext == "rpp" {
                return [reaperRunner(projectPath: p, allowDefaultWeb: config.reaperWebURL != nil || config.reaperWebPort != nil)]
            }
            if ext == "als" {
                return [abletonRunner(projectPath: p, autoOSC: config.abletonOSCEnabled == true)]
            }
            if ext == "logicx" || hasLogicxBundle(at: url) {
                return [logicRunner(projectPath: p)]
            }
            // Sniff the file header for .rpp text or gzip (.als).
            if let data = try? Data(contentsOf: url, options: [.mappedIfSafe]), data.count > 2 {
                if data[data.startIndex] == 0x1f && data[data.startIndex + 1] == 0x8b {
                    return [abletonRunner(projectPath: p, autoOSC: config.abletonOSCEnabled == true)]
                }
                let prefix = String(data: data.prefix(64), encoding: .utf8) ?? ""
                if prefix.contains("REAPER_PROJECT") {
                    return [reaperRunner(projectPath: p, allowDefaultWeb: config.reaperWebURL != nil)]
                }
            }
            return [
                reaperRunner(projectPath: p, allowDefaultWeb: config.reaperWebURL != nil),
                abletonRunner(projectPath: p, autoOSC: config.abletonOSCEnabled == true),
                logicRunner(projectPath: p)
            ]
        }
        // Auto mode without a project path: probe running DAWs / local bridges.
        return [
            reaperRunner(projectPath: config.reaperProject, allowDefaultWeb: true),
            abletonRunner(projectPath: config.abletonProject, autoOSC: config.abletonOSCEnabled != false),
            logicRunner(projectPath: config.logicProject),
            ptslRunner()
        ]
    }

    private func placeholderProbe(for id: String) -> DAWAdapterProbe {
        switch id {
        case "reaper":
            return DAWAdapterProbe(id: "reaper", name: "REAPER", connected: false, state: "not_configured", message: "프로젝트 경로가 다른 어댑터로 지정되어 이번 요청에서 평가하지 않았습니다.", dataCapabilities: DAWDataCapabilities.reaper)
        case "ableton":
            return DAWAdapterProbe(id: "ableton", name: "Ableton Live", connected: false, state: "not_configured", message: "프로젝트 경로가 다른 어댑터로 지정되어 이번 요청에서 평가하지 않았습니다.", dataCapabilities: DAWDataCapabilities.ableton)
        case "logic":
            return DAWAdapterProbe(id: "logic", name: "Logic Pro", connected: false, state: "not_configured", message: "프로젝트 경로가 다른 어댑터로 지정되어 이번 요청에서 평가하지 않았습니다.", dataCapabilities: DAWDataCapabilities.logic)
        default:
            return DAWAdapterProbe(id: "pro-tools", name: "Pro Tools (PTSL)", connected: false, state: "not_configured", message: "PTSL 브리지가 설정되지 않았습니다.", dataCapabilities: DAWDataCapabilities.proTools)
        }
    }

    // MARK: - Evaluation

    public func evaluate() -> DAWManagerResult {
        let loaders = candidateLoaders()
        var results: [DAWLoadResult] = []
        for loader in loaders {
            results.append(loader())
        }
        var probes = results.map { $0.probe }
        let evaluatedIds = Set(probes.map { $0.id })
        for id in ["reaper", "ableton", "logic", "pro-tools"] where !evaluatedIds.contains(id) {
            probes.append(placeholderProbe(for: id))
        }
        var selected: DAWLoadResult? = nil
        for r in results where r.session != nil {
            selected = r
            break
        }
        var warnings: [String] = []
        if let s = selected {
            warnings = s.warnings
            // Ensure the active probe is marked connected.
            if let idx = probes.firstIndex(where: { $0.id == s.probe.id }) {
                probes[idx] = s.probe
            }
        } else {
            warnings = config.configError.map { [$0] } ?? []
        }
        return DAWManagerResult(
            session: selected?.session,
            activeProbe: selected?.probe,
            probes: probes,
            configError: config.configError,
            warnings: warnings
        )
    }

    public func capabilitiesJSON(from existing: DAWManagerResult? = nil) -> [String: Any] {
        let eval = existing ?? evaluate()
        let connectedProbe = eval.activeProbe
        let connected = connectedProbe?.connected == true && eval.session != nil
        var obj: [String: Any] = [
            "daw": connected ? (connectedProbe?.id ?? "none") : "none",
            "daw_session_supported": connected,
            "rich_session_supported": connected,
            "per_track_signal": false,
            "track_aliases_only": !connected,
            "supported_adapters": ["reaper", "ableton", "logic", "pro-tools"],
            "adapters": eval.probes.map { $0.jsonObject },
            "supported_data": DAWDataCapabilities.all,
            "detail_tools": ["get_session", "get_track_detail", "get_midi_notes"],
            "stubs": [],
            "config": [
                "file": config.configFilePath ?? NSNull(),
                "error": config.configError ?? NSNull(),
                "adapter": config.adapter ?? "auto",
                "project_path": config.projectPath ?? NSNull(),
                "reaper_web_url": config.reaperWebURL ?? NSNull(),
                "ableton_osc_enabled": config.abletonOSCEnabled.map { $0 as Any } ?? NSNull(),
                "ptsl_bridge_url": config.ptslBridgeURL ?? NSNull()
            ] as [String: Any]
        ]
        if connected, let p = connectedProbe {
            obj["connected_adapter"] = p.jsonObject
            obj["active_adapter"] = p.id
            obj["live"] = p.live
        } else {
            obj["connected_adapter"] = NSNull()
            obj["active_adapter"] = NSNull()
            obj["live"] = false
        }
        obj["note"] = connected
            ? "DAW 어댑터가 연결되어 세션 전역·트랙·라우팅·플러그인·센드·클립·MIDI 노트·오토메이션·마커 등을 제공합니다. get_session(detail=\"full\"), get_track_detail, get_midi_notes를 사용하세요."
            : "DAW 어댑터 미연결 — 오디오 출력 기준 별칭(Main Mix)만 제공합니다. 프로젝트 파일(.rpp/.als/.logicx) 경로 또는 REAPER Web Remote·AbletonOSC·PTSL 브리지를 설정하세요."
        return obj
    }
}
