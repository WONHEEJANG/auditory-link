import Foundation
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Logic Pro process / open project detection

public struct LogicProcessInfo: Equatable {
    public var running: Bool
    public var processIdentifiers: [Int32]
    public var openProjectPaths: [String]

    public init(running: Bool = false, processIdentifiers: [Int32] = [], openProjectPaths: [String] = []) {
        self.running = running
        self.processIdentifiers = processIdentifiers
        self.openProjectPaths = openProjectPaths
    }
}

public protocol LogicProcessDetecting {
    func detect() -> LogicProcessInfo
}

/// Detects a running Logic Pro via NSWorkspace (macOS) and looks for an open `.logicx`
/// project among the process's open files with `/usr/sbin/lsof`.
public final class DefaultLogicProcessDetector: LogicProcessDetecting {
    public init() {}

    public func detect() -> LogicProcessInfo {
        var info = LogicProcessInfo()
        #if canImport(AppKit)
        let bundleIDs: Set<String> = ["com.apple.logic10", "com.apple.logicpro"]
        let apps = NSWorkspace.shared.runningApplications.filter { app in
            guard let bid = app.bundleIdentifier?.lowercased() else { return false }
            return bundleIDs.contains(bid)
        }
        var pids: [Int32] = []
        for app in apps {
            pids.append(app.processIdentifier)
            // Also include helper processes that hold the project file open (e.g. Logic Pro X Helpers)
        }
        if !pids.isEmpty {
            info.running = true
            info.processIdentifiers = pids
            var paths: [String] = []
            for pid in pids {
                for p in DefaultLogicProcessDetector.openLogicProjects(pid: pid) where !paths.contains(p) {
                    paths.append(p)
                }
            }
            info.openProjectPaths = paths
        }
        #endif
        return info
    }

    static func openLogicProjects(pid: Int32) -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = ["-p", String(pid), "-Fn"]
        let outPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return []
        }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(data: data, encoding: .utf8) ?? ""
        var roots: [String] = []
        for line in text.components(separatedBy: "\n") where line.hasPrefix("n") {
            let path = String(line.dropFirst())
            guard let range = path.range(of: ".logicx") else { continue }
            let root = String(path[..<range.upperBound])
            if !root.isEmpty && !roots.contains(root) {
                roots.append(root)
            }
        }
        return roots
    }
}

// MARK: - Logic Pro (.logicx bundle) parser

public enum LogicProjectParser {
    private static func plistDict(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else { return nil }
        return obj as? [String: Any]
    }

    private static func plistDouble(_ any: Any?) -> Double? {
        if let n = any as? NSNumber { return n.doubleValue }
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let s = any as? String { return Double(s) }
        return nil
    }

    private static func plistInt(_ any: Any?) -> Int? {
        if let n = any as? NSNumber { return n.intValue }
        if let i = any as? Int { return i }
        if let s = any as? String { return Int(s) }
        return nil
    }

    /// Resolves a `.logicx` package or the folder form (`Project/Project.logicx`).
    public static func resolveBundle(_ url: URL) -> URL? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return nil }
        if url.pathExtension.lowercased() == "logicx" { return url }
        if let children = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
            if let inner = children.first(where: { $0.pathExtension.lowercased() == "logicx" }) {
                return inner
            }
        }
        return nil
    }

    public static func parse(bundleURL: URL) throws -> DAWSession {
        let fm = FileManager.default
        guard let bundle = resolveBundle(bundleURL) else {
            throw DAWParseError.invalidFormat("not a .logicx bundle: \(bundleURL.path)")
        }
        let projectInfoURL = bundle.appendingPathComponent("Resources/ProjectInformation.plist")
        let projectInfo = plistDict(at: projectInfoURL)
        let alternativesDir = bundle.appendingPathComponent("Alternatives")
        var alternativeURL: URL? = nil
        let preferred = alternativesDir.appendingPathComponent("000")
        if fm.fileExists(atPath: preferred.path) {
            alternativeURL = preferred
        } else if let dirs = try? fm.contentsOfDirectory(at: alternativesDir, includingPropertiesForKeys: nil) {
            alternativeURL = dirs.filter { $0.hasDirectoryPath }.sorted { $0.lastPathComponent < $1.lastPathComponent }.first
        }
        guard let alt = alternativeURL else {
            throw DAWParseError.invalidFormat("logicx bundle has no Alternatives/<nnn> folder: \(bundle.path)")
        }
        let metaURL = alt.appendingPathComponent("MetaData.plist")
        guard let meta = plistDict(at: metaURL) else {
            throw DAWParseError.invalidFormat("logicx MetaData.plist missing or unreadable: \(metaURL.path)")
        }

        let lastSavedFrom = projectInfo?["LastSavedFrom"] as? String
        let variantNames = projectInfo?["VariantNames"] as? [String: Any]
        let altName = variantNames?[alt.lastPathComponent] as? String

        let tempo = plistDouble(meta["BeatsPerMinute"])
        let sampleRate = plistDouble(meta["SampleRate"])
        var timeSignature: DAWTimeSignature? = nil
        if let n = plistInt(meta["SongSignatureNumerator"]), let d = plistInt(meta["SongSignatureDenominator"]), n > 0, d > 0 {
            timeSignature = DAWTimeSignature(numerator: n, denominator: d)
        }
        let trackCount = max(0, plistInt(meta["NumberOfTracks"]) ?? 0)
        var warnings: [String] = [
            "Logic .logicx는 plist 메타데이터(템포·박자표·샘플레이트·트랙 수·Logic 버전)와 DisplayState의 트랙 이름만 추출합니다. 바이너리 ProjectData의 플러그인·믹서·클립·MIDI 노트·오토메이션은 파싱하지 않습니다."
        ]

        // DisplayState.plist is undocumented; best-effort extraction of track names.
        var names: [String] = []
        let displayURL = alt.appendingPathComponent("DisplayState.plist")
        if let display = plistDict(at: displayURL) {
            names = extractTrackNames(from: display)
        }
        let total = max(trackCount, names.count)
        var tracks: [DAWTrack] = []
        for i in 0..<total {
            let name = i < names.count ? names[i] : "Track \(i + 1)"
            tracks.append(DAWTrack(
                id: "logic-track-\(i + 1)",
                index: i + 1,
                name: name,
                type: "unknown",
                muted: false,
                soloed: false,
                armed: false,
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
        if trackCount > 0 && names.isEmpty {
            warnings.append("DisplayState.plist에서 트랙 이름을 찾지 못해 1..\(trackCount) 자리 표시 이름을 사용합니다.")
        }
        let projectName = bundle.deletingPathExtension().lastPathComponent
        var allWarnings = warnings
        if let altName = altName, !altName.isEmpty {
            allWarnings.append("Logic alternative \(alt.lastPathComponent): \(altName)")
        }
        return DAWSession(
            adapterId: "logic",
            dawName: "Logic Pro",
            dawVersion: lastSavedFrom,
            source: "project_file",
            live: false,
            projectName: projectName,
            projectPath: bundle.path,
            projectFormat: "logicx",
            tempoBpm: tempo,
            timeSignature: timeSignature,
            sampleRateHz: sampleRate,
            playhead: nil,
            selection: nil,
            loop: nil,
            markers: [],
            master: nil,
            tracks: tracks,
            transport: nil,
            warnings: allWarnings
        )
    }

    private static func nameFromTrackDictionary(_ dict: [String: Any]) -> String? {
        for key in ["Name", "TrackName", "UserName", "EffectiveName", "Title"] {
            if let s = dict[key] as? String, !s.isEmpty { return s }
        }
        return nil
    }

    static func extractTrackNames(from root: Any) -> [String] {
        func search(_ value: Any, depth: Int) -> [String] {
            if depth > 8 { return [] }
            if let dict = value as? [String: Any] {
                for (key, child) in dict {
                    let lower = key.lowercased()
                    if lower.contains("track"), let arr = child as? [Any] {
                        var collected: [String] = []
                        for item in arr {
                            if let s = item as? String, !s.isEmpty {
                                collected.append(s)
                            } else if let d = item as? [String: Any], let n = nameFromTrackDictionary(d) {
                                collected.append(n)
                            }
                        }
                        if !collected.isEmpty { return collected }
                    }
                }
                for (_, child) in dict {
                    let found = search(child, depth: depth + 1)
                    if !found.isEmpty { return found }
                }
            } else if let arr = value as? [Any] {
                for item in arr {
                    let found = search(item, depth: depth + 1)
                    if !found.isEmpty { return found }
                }
            }
            return []
        }
        return search(root, depth: 0)
    }
}

// MARK: - Logic adapter (bundle + running process detection)

public final class LogicAdapter {
    public let projectPath: String?
    private let detector: LogicProcessDetecting

    public init(projectPath: String?, detector: LogicProcessDetecting = DefaultLogicProcessDetector()) {
        self.projectPath = projectPath
        self.detector = detector
    }

    public func load() -> DAWLoadResult {
        let processInfo = detector.detect()
        var candidate: String? = nil
        if let p = projectPath, !p.isEmpty {
            candidate = alExpandPathURL(p).path
        } else if processInfo.running, let open = processInfo.openProjectPaths.first {
            candidate = open
        }

        if let path = candidate {
            let url = URL(fileURLWithPath: path)
            let exists = FileManager.default.fileExists(atPath: path)
            if exists {
                do {
                    let session = try LogicProjectParser.parse(bundleURL: url)
                    let diag: [String: Any] = [
                        "project_path": session.projectPath ?? path,
                        "alternative": "000",
                        "logic_process_running": processInfo.running,
                        "logic_process_ids": processInfo.processIdentifiers.map { Int($0) },
                        "open_logicx_paths": processInfo.openProjectPaths,
                        "extracted": ["tempo", "time_signature", "sample_rate", "track_count", "track_names", "logic_version"],
                        "not_extracted": ["ProjectData: plugins", "mixer", "clips", "midi_notes", "automation", "playhead"]
                    ]
                    let probe = DAWAdapterProbe(
                        id: "logic",
                        name: "Logic Pro",
                        connected: true,
                        state: "connected",
                        source: "project_file",
                        projectPath: session.projectPath ?? path,
                        live: false,
                        message: nil,
                        diagnostics: diag,
                        dataCapabilities: DAWDataCapabilities.logic
                    )
                    return DAWLoadResult(session: session, probe: probe, warnings: session.warnings)
                } catch {
                    let probe = DAWAdapterProbe(
                        id: "logic",
                        name: "Logic Pro",
                        connected: false,
                        state: "parse_error",
                        source: nil,
                        projectPath: path,
                        live: false,
                        message: "Logic .logicx 번들을 파싱하지 못했습니다: \(error)",
                        diagnostics: [
                            "project_path": path,
                            "logic_process_running": processInfo.running,
                            "expected_layout": ["Resources/ProjectInformation.plist", "Alternatives/000/MetaData.plist", "Alternatives/000/DisplayState.plist"]
                        ],
                        dataCapabilities: DAWDataCapabilities.logic
                    )
                    return DAWLoadResult(session: nil, probe: probe, warnings: [])
                }
            } else {
                let probe = DAWAdapterProbe(
                    id: "logic",
                    name: "Logic Pro",
                    connected: false,
                    state: "project_file_missing",
                    source: nil,
                    projectPath: path,
                    live: false,
                    message: "Logic 프로젝트(.logicx)를 찾을 수 없습니다: \(path)",
                    diagnostics: [
                        "project_path": path,
                        "logic_process_running": processInfo.running,
                        "requirements": [
                            "AUDITORY_LINK_DAW_PROJECT 또는 daw.json logicProject에 .logicx 번들 경로 지정",
                            "또는 Logic Pro를 실행 중이면 열린 프로젝트를 lsof로 감지"
                        ]
                    ],
                    dataCapabilities: DAWDataCapabilities.logic
                )
                return DAWLoadResult(session: nil, probe: probe, warnings: [])
            }
        }

        let state: String
        let message: String
        if processInfo.running {
            state = "not_configured"
            message = "Logic Pro 프로세스는 실행 중이지만 열린 .logicx 프로젝트 파일을 찾지 못했습니다. 프로젝트 경로를 지정하세요."
        } else {
            state = "not_running"
            message = "Logic Pro 프로세스가 감지되지 않았고 .logicx 프로젝트 경로도 설정되지 않았습니다."
        }
        let probe = DAWAdapterProbe(
            id: "logic",
            name: "Logic Pro",
            connected: false,
            state: state,
            source: nil,
            projectPath: projectPath,
            live: false,
            message: message,
            diagnostics: [
                "logic_process_running": processInfo.running,
                "bundle_ids": ["com.apple.logic10", "com.apple.logicpro"],
                "requirements": [
                    "AUDITORY_LINK_DAW_PROJECT 또는 daw.json logicProject에 .logicx 번들 경로 지정",
                    "또는 Logic Pro 실행 중 열린 프로젝트 파일(lsof)을 감지"
                ]
            ],
            dataCapabilities: DAWDataCapabilities.logic
        )
        return DAWLoadResult(session: nil, probe: probe, warnings: [])
    }
}
