import Foundation

/// v0.7: `auditory-link-mcp --doctor` self-diagnostics.
///
/// Runs local, read-only checks that answer "why isn't my MCP client connecting / capturing?":
/// endpoint.json (exists, 0600, decodes), app process, loopback HTTP API (capabilities),
/// capture state & permission, sharing policy / pending approval, DAW adapter, and MCP client config files.

public struct DoctorItem {
    public let key: String
    /// "OK" | "WARN" | "FAIL" | "INFO"
    public let status: String
    public let detail: String
    public let hint: String?

    public init(key: String, status: String, detail: String, hint: String? = nil) {
        self.key = key
        self.status = status
        self.detail = detail
        self.hint = hint
    }
}

public struct DoctorReport {
    public let version: String
    public let endpointPath: String
    public let items: [DoctorItem]
    public let guides: [String]

    public var failures: Int { return items.filter { $0.status == "FAIL" }.count }
    public var warnings: Int { return items.filter { $0.status == "WARN" }.count }
    public var exitCode: Int32 { return failures > 0 ? 1 : 0 }

    public init(version: String, endpointPath: String, items: [DoctorItem], guides: [String]) {
        self.version = version
        self.endpointPath = endpointPath
        self.items = items
        self.guides = guides
    }

    public var plainText: String {
        var lines: [String] = []
        lines.append("Auditory Link Doctor — auditory-link-mcp \(version)")
        lines.append("endpoint: \(endpointPath)")
        lines.append("")
        for item in items {
            let tag = "[" + item.status + "]"
            let padding = String(repeating: " ", count: max(1, 7 - tag.count))
            lines.append(tag + padding + item.key + " — " + item.detail)
        }
        lines.append("")
        let verdict: String
        if failures > 0 {
            verdict = "오류 \(failures)개 · 경고 \(warnings)개 — 아래 해결 가이드를 먼저 처리하세요."
        } else if warnings > 0 {
            verdict = "오류 0개 · 경고 \(warnings)개 — 동작은 하지만 확인이 필요한 항목이 있습니다."
        } else {
            verdict = "오류 0개 · 경고 0개 — 정상입니다."
        }
        lines.append("결과: " + verdict)
        if !guides.isEmpty {
            lines.append("해결 가이드:")
            for guide in guides { lines.append("  - " + guide) }
        }
        return lines.joined(separator: "\n")
    }
}

public enum MCPDoctor {

    public static func run(endpointURL: URL = EndpointStore.currentEndpointURL(),
                           transport: HTTPTransport = URLSessionTransport(),
                           homeDirectory: URL = EndpointStore.defaultHomeDirectory(),
                           recipient: String? = ProcessInfo.processInfo.environment["AUDITORY_LINK_RECIPIENT"]) -> DoctorReport {
        var items: [DoctorItem] = []
        let endpointPath = endpointURL.path
        let fm = FileManager.default

        // 1. endpoint.json exists / permissions / decodes
        var info: EndpointInfo? = nil
        if !fm.fileExists(atPath: endpointPath) {
            items.append(DoctorItem(key: "endpoint.json", status: "FAIL", detail: "파일 없음: \(endpointPath)", hint: "메뉴 막대에서 Auditory Link 앱을 실행하세요. 앱이 켜지면 endpoint.json이 0600 권한으로 자동 생성됩니다."))
        } else {
            var modeText = "권한 정보 없음"
            if let attrs = try? fm.attributesOfItem(atPath: endpointPath), let perms = attrs[.posixPermissions] as? NSNumber {
                let mode = perms.intValue
                modeText = String(format: "%04o", mode)
                if (mode & 0o077) != 0 {
                    items.append(DoctorItem(key: "endpoint.json", status: "FAIL", detail: "권한이 너무 넓습니다(\(modeText) at \(endpointPath)) — 0600이어야 합니다.", hint: "chmod 600 '\(endpointPath)' 를 실행하거나 앱을 재시작하세요."))
                }
            }
            do {
                let decoded = try EndpointStore.readEndpoint(at: endpointURL, verifyPermissions: true)
                info = decoded
                items.append(DoctorItem(key: "endpoint.json", status: "OK", detail: "\(modeText) · v\(decoded.version) · pid \(decoded.pid) · \(decoded.host):\(decoded.port) · token 있음(\(decoded.token.count)자)"))
            } catch {
                items.append(DoctorItem(key: "endpoint.json", status: "FAIL", detail: "읽지 못했습니다: \(error)", hint: "앱을 재시작해 endpoint.json을 새로 발급받으세요."))
            }
        }

        // 2. app process alive
        if let info = info {
            if kill(info.pid, 0) == 0 || errno == EPERM {
                items.append(DoctorItem(key: "app process", status: "OK", detail: "pid \(info.pid) 실행 중"))
            } else {
                items.append(DoctorItem(key: "app process", status: "WARN", detail: "pid \(info.pid)가 실행 중이 아닙니다(앱 종료 또는 재시작 후 남은 파일).", hint: "메뉴 막대에서 Auditory Link 앱을 다시 실행하세요."))
            }
        }

        // 3. HTTP API → capabilities
        var caps: [String: Any]? = nil
        if let info = info, let url = URL(string: "http://\(info.host):\(info.port)/v1/capabilities") {
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.setValue("Bearer \(info.token)", forHTTPHeaderField: "Authorization")
            req.setValue(recipient ?? "doctor", forHTTPHeaderField: "X-AuditoryLink-Recipient")
            req.setValue("auditory-link-mcp/\(MCPEngine.serverVersion)", forHTTPHeaderField: "X-AuditoryLink-Client")
            req.setValue("auditory-link-doctor", forHTTPHeaderField: "X-AuditoryLink-Request-Id")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            let start = Date()
            let result = transport.send(req, timeout: 5)
            let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
            if let err = result.transportError {
                items.append(DoctorItem(key: "HTTP API", status: "FAIL", detail: "\(url.absoluteString) 연결 실패: \(err)", hint: "앱이 실행 중인지 확인하세요. 앱은 127.0.0.1 루프백에서만 응답합니다."))
            } else if result.status == 401 || result.status == 403 {
                items.append(DoctorItem(key: "HTTP API", status: "FAIL", detail: "GET /v1/capabilities → \(result.status) (토큰 또는 수신처 거부)", hint: "앱을 재시작해 endpoint.json을 새로 발급받으세요. 수신처 기본 거부가 켜져 있으면 recipients.json에 '\(recipient ?? "doctor")'를 등록하세요."))
            } else if result.status == 200, let raw = try? JSONSerialization.jsonObject(with: result.body), let dict = raw as? [String: Any] {
                caps = dict
                items.append(DoctorItem(key: "HTTP API", status: "OK", detail: "GET /v1/capabilities → 200 (\(elapsedMs) ms)"))
            } else {
                items.append(DoctorItem(key: "HTTP API", status: "FAIL", detail: "GET /v1/capabilities → \(result.status) (200 응답을 해석하지 못했습니다)"))
            }
        }

        // 4. capture state, policy, pending approval, DAW adapter
        if let caps = caps {
            let state = caps["state"] as? String ?? "unknown"
            let capture = caps["capture"] as? [String: Any] ?? [:]
            let source = capture["source"] as? [String: Any]
            let sourceName = source?["name"] as? String
            let sampleRate = source?["sample_rate_hz"] as? NSNumber
            let buffer = caps["buffer"] as? [String: Any] ?? [:]
            let availableMs = (buffer["available_ms"] as? NSNumber)?.intValue ?? 0
            var detail = state
            if let name = sourceName { detail += " · \(name)" }
            if let sr = sampleRate { detail += " · \(sr.intValue) Hz" }
            detail += " · 버퍼 \(availableMs) ms"
            switch state {
            case "capturing":
                items.append(DoctorItem(key: "capture", status: "OK", detail: detail))
            case "stopped":
                items.append(DoctorItem(key: "capture", status: "FAIL", detail: detail, hint: "메뉴 막대에서 '수집 재개'를 누르세요."))
            case "waiting_permission":
                items.append(DoctorItem(key: "capture", status: "FAIL", detail: detail + " (권한 대기)", hint: "시스템 설정 > 개인정보 보호 및 보안 > 화면 및 시스템 오디오 녹음에서 Auditory Link를 허용하세요."))
            default:
                items.append(DoctorItem(key: "capture", status: "FAIL", detail: detail, hint: "시스템 설정 > 개인정보 보호 및 보안에서 오디오 녹음 권한을 확인한 뒤 앱을 재시작하세요."))
            }

            let audio = caps["audio"] as? [String: Any] ?? [:]
            let policy = audio["policy"] as? String ?? "unknown"
            items.append(DoctorItem(key: "policy", status: "OK", detail: policy == "measure_only" ? "measure_only — 원음 전송 차단(측정값·스펙트로그램·분석만 허용)" : "\(policy) — 원음(get_audio)은 1회 승인 필요"))

            if let pending = caps["pending_approval"] as? [String: Any] {
                let rec = pending["recipient"] as? String ?? "?"
                let remaining = (pending["remaining_seconds"] as? NSNumber)?.intValue ?? 0
                items.append(DoctorItem(key: "approval", status: "WARN", detail: "원음 승인 대기 중 · recipient \(rec) · \(remaining)초 남음", hint: "메뉴 막대 승인 창에서 '한 번 허용'을 누르세요."))
            } else if let cd = audio["approval_cooldown"] as? [String: Any] {
                let remaining = (cd["remaining_seconds"] as? NSNumber)?.intValue ?? 0
                items.append(DoctorItem(key: "approval", status: "WARN", detail: "원음 승인 쿨다운 중 · \(remaining)초 남음(직전 사유: \(cd["reason"] as? String ?? "?"))", hint: "쿨다운이 끝난 뒤 get_audio를 다시 요청하세요."))
            } else {
                items.append(DoctorItem(key: "approval", status: "INFO", detail: "대기 중인 원음 승인 요청 없음"))
            }

            let adapter = caps["session_adapter"] as? [String: Any] ?? [:]
            let activeId = adapter["active_adapter"] as? String
            let connectedAdapter = adapter["connected_adapter"] as? [String: Any]
            if let id = activeId, let ca = connectedAdapter {
                let name = ca["name"] as? String ?? id
                let path = ca["project_path"] as? String ?? ""
                items.append(DoctorItem(key: "DAW adapter", status: "OK", detail: "\(name) (\(id)) · \(path)"))
            } else {
                let states = (adapter["adapters"] as? [[String: Any]] ?? []).map { a -> String in
                    let aid = a["id"] as? String ?? "?"
                    let st = a["state"] as? String ?? "?"
                    return "\(aid)=\(st)"
                }.joined(separator: ", ")
                items.append(DoctorItem(key: "DAW adapter", status: "INFO", detail: "미연결 — 오디오 출력 별칭(Main Mix)만 제공. adapters: \(states)", hint: "프로젝트 파일(.rpp/.als/.logicx) 경로를 AUDITORY_LINK_DAW_PROJECT 또는 daw.json에 지정하거나 DAW 브리지를 연결하세요."))
            }
        }

        // 5. MCP client config files (informational)
        let home = doctorHomeDirectory(from: homeDirectory)
        let claudeConfig = home.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
        let codexConfig = home.appendingPathComponent(".codex/config.toml")
        var foundClient = false
        if let text = try? String(contentsOf: claudeConfig, encoding: .utf8), text.contains("auditory-link") {
            foundClient = true
            items.append(DoctorItem(key: "MCP client", status: "INFO", detail: "Claude Desktop 설정에서 auditory-link-mcp 발견: \(claudeConfig.path)"))
        }
        if let text = try? String(contentsOf: codexConfig, encoding: .utf8), text.contains("auditory-link") {
            foundClient = true
            items.append(DoctorItem(key: "MCP client", status: "INFO", detail: "Codex 설정에서 auditory-link-mcp 발견: \(codexConfig.path)"))
        }
        if !foundClient {
            items.append(DoctorItem(key: "MCP client", status: "INFO", detail: "Claude Desktop/Codex 설정에서 auditory-link-mcp를 찾지 못했습니다.", hint: "메뉴 막대 'MCP 연결' 섹션의 원클릭 복사(Claude Desktop / Codex / 기타 JSON)로 설정을 붙여넣으세요."))
        }

        var guides: [String] = []
        for item in items where item.status == "FAIL" || item.status == "WARN" {
            if let hint = item.hint, !guides.contains(hint) { guides.append(hint) }
        }
        return DoctorReport(version: MCPEngine.serverVersion, endpointPath: endpointPath, items: items, guides: guides)
    }

    /// EndpointStore.defaultHomeDirectory() is `~/Library/Application Support/AuditoryLink`; derive `~` from it.
    static func doctorHomeDirectory(from applicationSupportHome: URL) -> URL {
        let parent = applicationSupportHome.deletingLastPathComponent()
        if parent.lastPathComponent == "Application Support" {
            return parent.deletingLastPathComponent().deletingLastPathComponent()
        }
        return applicationSupportHome.deletingLastPathComponent()
    }
}
