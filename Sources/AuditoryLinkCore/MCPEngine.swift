import Foundation

// MARK: - HTTP transport abstraction (testable)

public struct HTTPTransportResult {
    public let status: Int
    public let body: Data
    public let transportError: String?

    public init(status: Int, body: Data, transportError: String? = nil) {
        self.status = status
        self.body = body
        self.transportError = transportError
    }
}

public protocol HTTPTransport {
    func send(_ request: URLRequest, timeout: TimeInterval) -> HTTPTransportResult
}

/// Synchronous URLSession transport — the MCP server is a stdio process that answers one request at a time.
public final class URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 25
        self.session = URLSession(configuration: config)
    }

    public func send(_ request: URLRequest, timeout: TimeInterval) -> HTTPTransportResult {
        let semaphore = DispatchSemaphore(value: 0)
        let box = ResultBox()
        let task = session.dataTask(with: request) { data, response, error in
            if let error = error {
                box.set(HTTPTransportResult(status: 0, body: Data(), transportError: error.localizedDescription))
            } else if let http = response as? HTTPURLResponse {
                box.set(HTTPTransportResult(status: http.statusCode, body: data ?? Data(), transportError: nil))
            } else {
                box.set(HTTPTransportResult(status: 0, body: Data(), transportError: "no HTTP response"))
            }
            semaphore.signal()
        }
        task.resume()
        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
            task.cancel()
            return HTTPTransportResult(status: 0, body: Data(), transportError: "timeout")
        }
        return box.value ?? HTTPTransportResult(status: 0, body: Data(), transportError: "no result")
    }

    private final class ResultBox {
        private let lock = NSLock()
        private var stored: HTTPTransportResult?
        func set(_ r: HTTPTransportResult) { lock.lock(); stored = r; lock.unlock() }
        var value: HTTPTransportResult? { lock.lock(); defer { lock.unlock() }; return stored }
    }
}

// MARK: - MCP stdio JSON-RPC engine

/// MCP server over stdio (newline-delimited JSON-RPC 2.0). Proxies 6 tools to the Auditory Link app's
/// loopback HTTP API using the per-install token from endpoint.json.
public final class MCPEngine {
    public static let serverName = "auditory-link"
    public static let serverVersion = "0.13.0"
    public static let supportedProtocolVersions = ["2024-11-05", "2025-03-26", "2025-06-18"]
    public static let latestProtocolVersion = "2025-06-18"

    private let transport: HTTPTransport
    public var endpointURLProvider: () -> URL
    public var recipientOverride: String?
    public var clientName: String = "mcp-client"
    private var negotiatedProtocolVersion: String = MCPEngine.latestProtocolVersion
    private let debug: Bool

    public init(transport: HTTPTransport = URLSessionTransport(),
                endpointURLProvider: @escaping () -> URL = { EndpointStore.currentEndpointURL() },
                recipientOverride: String? = ProcessInfo.processInfo.environment["AUDITORY_LINK_RECIPIENT"],
                debug: Bool = ProcessInfo.processInfo.environment["AUDITORY_LINK_DEBUG"] == "1") {
        self.transport = transport
        self.endpointURLProvider = endpointURLProvider
        self.recipientOverride = recipientOverride
        self.debug = debug
    }

    // MARK: Entry point

    /// Handles one JSON-RPC line. Returns the response line, or nil for notifications.
    public func handleLine(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        guard let data = trimmed.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data),
              let dict = raw as? [String: Any] else {
            return alJSONString(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
        }
        let method = dict["method"] as? String ?? ""
        let rawId = dict["id"]
        let hasId = rawId != nil && !(rawId is NSNull)
        let idAny: Any = rawId ?? NSNull()
        let params = dict["params"] as? [String: Any] ?? [:]

        if method.hasPrefix("notifications/") { return nil }
        if !hasId && method != "initialize" && method != "ping" && method != "tools/list" && method != "tools/call" {
            return nil
        }

        switch method {
        case "initialize":
            if let client = params["clientInfo"] as? [String: Any], let name = client["name"] as? String, !name.isEmpty {
                clientName = name
            }
            if let requested = params["protocolVersion"] as? String, MCPEngine.supportedProtocolVersions.contains(requested) {
                negotiatedProtocolVersion = requested
            } else {
                negotiatedProtocolVersion = MCPEngine.latestProtocolVersion
            }
            if !hasId { return nil }
            let result: [String: Any] = [
                "protocolVersion": negotiatedProtocolVersion,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": MCPEngine.serverName, "version": MCPEngine.serverVersion],
                "instructions": "Auditory Link는 DAW의 최근 오디오(측정값·스펙트로그램·승인된 원음)와 DAW 세션 데이터를 기존 AI 에이전트에 전달하는 로컬 MCP 서버입니다. 순서: get_capabilities → get_session(detail=\"summary\"|\"full\", track_ids 선택) → (필요 시) get_track_detail / get_midi_notes → measure_range → analyze_range(믹스 진단: 클리핑/헤드룸·크레스트·모노 위상 상관·스테레오 밸런스·LUFS 라우드니스·8밴드 스펙트럼 밸런스·플래그, 승인 불요; 선택 인자 target_genre로 장르 타깃 대비 target_comparison 반환) → compare_ranges(두 구간 A/B 비교: LUFS·8밴드·톤 밸런스·스테레오·헤드룸·플래그 차이, delta=B−A, comparison_flags·loudness_guard·tone_balance 포함, 승인 불요; 선택 인자 target_genre로 장르 타깃 대비 A→B 수렴 target_convergence 반환) → get_spectrogram 또는 get_audio. analyze_range의 target_genre(pop·rock·hip_hop·rnb·lofi·jazz·edm 또는 별칭 r&b·lo-fi·hip-hop·electronic)는 레퍼런스 파일 없이 현재 구간을 장르 목표 프로파일과 비교해 target_comparison{metrics·deviations·flags·actionable_hints·summary}를 돌려줍니다(수치 기반 점검 힌트 포함). compare_ranges의 target_genre는 A→B가 목표 장르에 가까워졌는지 distance·delta_distance·converged·improved_metrics·regressed_metrics로 판정해 target_convergence로 돌려줍니다. v0.12: analyze_range는 항상 spectral_issues(1/3옥타브 돌출 공진 boxiness·harshness·sibilance·resonance와 <80 Hz 서브베이스 위상 상쇄)와 mono_compatibility(모노 합산 손실·밴드별 손실·good/caution/poor 등급)와 이를 잇는 actionable_hints를 포함합니다. analyze_range·compare_ranges의 선택 인자 reference_path(reference_start_sec·reference_end_sec)로 로컬 레퍼런스 오디오 파일(WAV/AIFF/MP3/M4A)을 읽어 LUFS-매칭 8밴드·1/3옥타브 차이·다이내믹·스테레오 차이를 reference_comparison으로 반환하고(compare_ranges는 reference_convergence도), reference_path를 생략하면 메인 창에서 지정한 기본 레퍼런스를 사용합니다. get_session은 DAW 어댑터가 연결되면 세션 전역(DAW·프로젝트·템포·박자표·샘플레이트·플레이헤드·선택 구간·루프·마커·마스터 버스·time_signature_changes)과 트랙 목록(id·이름·유형·음소거·솔로·암·볼륨 dB·팬·색·입출력 라우팅·플러그인·센드·클립)을 반환합니다. Logic 어댑터는 track_activity(트랙별 노트 활동·마커 구간별 활성 트랙)도 제공합니다. detail=\"full\"은 플러그인 체인/파라미터·센드·클립을 포함하고, get_track_detail은 한 트랙의 플러그인 파라미터·오토메이션 커브·클립·선택적 MIDI 노트를, get_midi_notes는 [pitch, velocity, startBeat, durationBeats, channel] 배열을 반환합니다. DAW 어댑터가 없으면 트랙은 Main Mix 별칭 1개이고 상세 툴은 UNSUPPORTED를 반환합니다. get_audio(원음 WAV)는 사용자의 1회 승인이 필요하며, 승인 전 호출은 isError:true와 error.code=APPROVAL_PENDING을 반환합니다. 사용자가 앱 승인 창에서 허용한 뒤 30초 안에 같은 인자로 다시 호출하세요. 승인 요청이 만료되거나 거절되면 같은 수신처·세션은 60초 쿨다운에 들어가, 그 동안 get_audio는 새 승인 창 없이 POLICY_DENIED(reason=approval_cooldown, retry_after_seconds 포함)를 반환하므로 retry_after_seconds 뒤에 다시 시도하세요. 오류 코드: NO_SIGNAL, NOT_ENOUGH_AUDIO, STALE_RANGE, POLICY_DENIED, APPROVAL_PENDING, UNSUPPORTED, TOO_LARGE, NOT_FOUND, BAD_REQUEST. v0.13: analyze_range 선택 인자 section_type(intro·verse·pre_chorus·chorus·hook·drop·bridge·breakdown·outro; 생략 시 DAW 마커 이름에서 자동 추론)로 섹션별 타깃 LUFS 허용 범위를 보정한 section_adjusted_target을 반환합니다. analyze_range·compare_ranges에 compare_to_history:true를 주면 직전 히스토리 스냅샷 대비 vs_previous_snapshot(LUFS·crest·모노·Ref 거리 변화, 해소/신규 문제, summary)을, save_snapshot:true는 현재 결과를 history.json(최대 50개)에 자동 저장합니다. 히스토리·리포트는 HTTP 전용 API(GET /v1/history, POST /v1/history/snapshot, DELETE /v1/history, GET /v1/report)로도 제공하며 MCP 툴 수는 10개 그대로입니다."
            ]
            return response(id: idAny, result: result)

        case "ping":
            if !hasId { return nil }
            return response(id: idAny, result: [:])

        case "tools/list":
            if !hasId { return nil }
            return response(id: idAny, result: ["tools": MCPEngine.toolDefinitions])

        case "tools/call":
            if !hasId { return nil }
            guard let name = params["name"] as? String, !name.isEmpty else {
                return errorResponse(id: idAny, code: -32602, message: "tools/call requires params.name")
            }
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            let result = callTool(name: name, arguments: arguments)
            return response(id: idAny, result: result)

        case "resources/list":
            if !hasId { return nil }
            return response(id: idAny, result: ["resources": [Any]()])

        case "prompts/list":
            if !hasId { return nil }
            return response(id: idAny, result: ["prompts": [Any]()])

        default:
            if !hasId { return nil }
            return errorResponse(id: idAny, code: -32601, message: "Method not found: \(method)")
        }
    }

    private func response(id: Any, result: Any) -> String {
        return alJSONString(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private func errorResponse(id: Any, code: Int, message: String) -> String {
        return alJSONString(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
    }

    // MARK: Tools

    public static let toolDefinitions: [[String: Any]] = [
        [
            "name": "get_capabilities",
            "description": "Auditory Link 앱의 현재 상태(수집 중/중지/권한 필요), 수집 가능한 길이(최대 30초), 채널·표본화율(48 kHz 스테레오), 측정·원음 허용 상태(원음은 1회 승인 필요 여부), 스펙트로그램 지원, DAW 세션 어댑터 지원 여부를 반환합니다. 다른 툴을 부르기 전에 먼저 호출하세요.",
            "inputSchema": [
                "type": "object",
                "properties": [String: Any](),
                "additionalProperties": false
            ],
            "annotations": ["readOnlyHint": true, "idempotentHint": true]
        ],
        [
            "name": "get_session",
            "description": "현재 세션 정보를 반환합니다. DAW 어댑터가 연결되면 `daw` 객체에 세션 전역(DAW 이름/버전, 프로젝트명·경로, 템포 BPM, 박자표, 샘플레이트, 플레이헤드, 선택 구간, 루프 on/off·구간, 마커/로케이터/섹션, 마스터 버스 볼륨·피크·플러그인, 라이브 트랜스포트)이 들어가고, `tracks`에 전체 트랙 목록(id, index, name, type, muted, soloed, armed, volume_db, pan, color, input_routing, output_routing, 플러그인/센드/클립 요약, MIDI 노트 수, 오토메이션 레인 수)이 들어갑니다. detail=\"summary\"(기본)는 토큰을 아끼기 위해 플러그인 이름 목록·클립 요약만, detail=\"full\"은 플러그인 체인(이름·제조사·포맷·바이패스·주요 파라미터), 센드(대상·레벨 dB·pre/post), 클립(이름·시작/길이·뮤트·MIDI/오디오) 전체를 포함합니다. track_ids로 특정 트랙(id·1-based index·이름)만 고를 수 있습니다. DAW 어댑터가 없으면 `tracks`는 Main Mix 별칭 1개, `daw`는 null입니다.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "detail": ["type": "string", "enum": ["summary", "full"], "description": "summary(기본) 또는 full"],
                    "track_ids": ["type": "array", "items": ["type": "string"], "description": "선택: 특정 트랙 id/1-based index/이름만 반환"]
                ],
                "additionalProperties": false
            ],
            "annotations": ["readOnlyHint": true, "idempotentHint": true]
        ],
        [
            "name": "get_track_detail",
            "description": "DAW 트랙 하나의 상세 정보를 반환합니다: 플러그인 체인과 파라미터 목록(이름·값·최소/최대/기본값), 센드 목록, 클립 목록, 오토메이션 레인 요약과 커브 포인트(max_automation_points, 기본 200), 그리고 include_notes=true일 때 MIDI 노트 배열까지. track_id·track_index(1부터)·track_name 중 하나로 지정하세요. DAW 어댑터 미연결 시 UNSUPPORTED, 없는 트랙은 NOT_FOUND를 반환합니다.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "track_id": ["type": "string", "description": "트랙 id (get_session.tracks[].id)"],
                    "track_index": ["type": "integer", "minimum": 1, "description": "1-based 트랙 index"],
                    "track_name": ["type": "string", "description": "트랙 이름 또는 별칭(대소문자 무시)"],
                    "include_notes": ["type": "boolean", "description": "true면 MIDI 노트 배열 포함(기본 false)"],
                    "note_limit": ["type": "integer", "minimum": 1, "maximum": 5000, "description": "include_notes 시 최대 노트 수(기본 500)"],
                    "clip_id": ["type": "string", "description": "선택: MIDI 노트를 특정 클립으로 제한"],
                    "start_beat": ["type": "number", "description": "선택: 이 박자 이후에 겹치는 노트만"],
                    "end_beat": ["type": "number", "description": "선택: 이 박자 이전에 시작하는 노트만"],
                    "max_automation_points": ["type": "integer", "minimum": 0, "maximum": 2000, "description": "오토메이션 레인당 최대 포인트(기본 200)"]
                ],
                "additionalProperties": false
            ],
            "annotations": ["readOnlyHint": true, "idempotentHint": true]
        ],
        [
            "name": "get_midi_notes",
            "description": "DAW 트랙의 MIDI 노트 배열을 [pitch, velocity, startBeat, durationBeats, channel] 형태로 반환합니다(startBeat는 프로젝트 타임라인 기준 박, channel은 1부터). track_id·track_index(1부터)·track_name 중 하나로 지정하고, clip_id·start_beat·end_beat로 범위를 좁힐 수 있으며 offset·limit(기본 1000, 최대 5000)으로 페이징합니다. 응답의 columns로 열 순서를 확인하세요. DAW 어댑터 미연결 시 UNSUPPORTED.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "track_id": ["type": "string"],
                    "track_index": ["type": "integer", "minimum": 1],
                    "track_name": ["type": "string"],
                    "clip_id": ["type": "string", "description": "선택: 특정 클립의 노트만"],
                    "start_beat": ["type": "number", "description": "선택: 이 박자 이후에 겹치는 노트만"],
                    "end_beat": ["type": "number", "description": "선택: 이 박자 이전에 시작하는 노트만"],
                    "offset": ["type": "integer", "minimum": 0, "description": "건너뛸 노트 수(기본 0)"],
                    "limit": ["type": "integer", "minimum": 1, "maximum": 5000, "description": "최대 반환 노트 수(기본 1000)"]
                ],
                "additionalProperties": false
            ],
            "annotations": ["readOnlyHint": true]
        ],
        [
            "name": "measure_range",
            "description": "재생 중 수집된 마지막 duration_ms 구간을 250 ms 창 단위로 나눠 채널별 피크·RMS dBFS를 측정하고 range_id를 반환합니다. duration_ms는 250~30000, 250의 배수이며 최대 120개 창입니다. 요청 시점의 마지막 재생 프레임을 기준으로 구간을 고정합니다. 완전 무음 창은 rms_dbfs/peak_dbfs가 null입니다. 반환된 range_id는 같은 재생 회차·같은 수신처에서 get_audio/get_spectrogram에 사용합니다.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "session_id": ["type": "string", "description": "get_session이 반환한 session_id"],
                    "duration_ms": ["type": "integer", "minimum": 250, "maximum": 30000, "multipleOf": 250, "description": "측정할 최근 구간 길이(ms). 250~30000, 250 단위"]
                ],
                "required": ["session_id", "duration_ms"],
                "additionalProperties": false
            ],
            "annotations": ["readOnlyHint": true]
        ],
        [
            "name": "get_audio",
            "description": "measure_range로 만든 range_id의 원음 WAV(48 kHz, 16-bit PCM 스테레오)를 MCP audio 콘텐츠로 반환합니다. duration_ms를 생략하면 max(4000ms)까지 요청하며, 최대 8000ms입니다(250 단위). 원음은 매 전송마다 사용자의 1회 승인이 필요합니다: 첫 호출은 isError:true, error.code=APPROVAL_PENDING(approval_id·만료 시각 포함)을 반환하므로, 사용자에게 Auditory Link 메뉴 막대 승인 창에서 '한 번 허용'을 눌러 달라고 안내한 뒤 같은 인자로 다시 호출하세요. 거절·만료 시 POLICY_DENIED를 반환하고, 같은 수신처·세션은 60초 쿨다운에 들어갑니다(쿨다운 중 재호출은 새 승인 창 없이 POLICY_DENIED, details.reason=approval_cooldown, retry_after_seconds·cooldown_until·previous_reason 포함 — 그 시간이 지난 뒤 다시 시도). 정책이 '원음 차단'이면 POLICY_DENIED를 반환합니다. 승인 없이 오디오를 전송하지 않습니다.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "session_id": ["type": "string", "description": "get_session이 반환한 session_id"],
                    "range_id": ["type": "string", "description": "measure_range가 반환한 range_id"],
                    "duration_ms": ["type": "integer", "minimum": 250, "maximum": 8000, "multipleOf": 250, "description": "구간 끝에서부터 가져올 길이(ms). 생략 시 최대 4000ms"]
                ],
                "required": ["session_id", "range_id"],
                "additionalProperties": false
            ],
            "annotations": ["readOnlyHint": true]
        ],
        [
            "name": "get_spectrogram",
            "description": "range_id 구간의 스펙트로그램 PNG(1024x256, 로그 주파수 30 Hz~24 kHz, -96~0 dBFS, 모노 합산)를 MCP image 콘텐츠로 반환합니다. 오디오 입력을 지원하지 않는 클라이언트의 '시각' 확인용이며 원음이 아닌 파생 시각화라 원음 승인은 필요 없습니다. 측정값·별칭과 같은 공유 범위입니다.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "session_id": ["type": "string", "description": "get_session이 반환한 session_id"],
                    "range_id": ["type": "string", "description": "measure_range가 반환한 range_id"]
                ],
                "required": ["session_id", "range_id"],
                "additionalProperties": false
            ],
            "annotations": ["readOnlyHint": true]
        ],
        [
            "name": "analyze_range",
            "description": "measure_range로 만든 range_id 구간의 믹스 진단(파생 측정·분석, 원음 아님 → 원음 승인 불요)을 반환합니다. levels: 채널별 피크/RMS dBFS·크레스트 팩터 dB·헤드룸 dB·풀스케일 샘플 수(clipped_samples)·DC 오프셋. dynamics: 250 ms 창별 RMS 최소/최대/범위 dB. stereo: L/R 위상 상관계수(−1..1)·모노 합산 손실 dB·L/R 밸런스 dB·사이드/미드 에너지 비 dB. loudness: ITU-R BS.1770-4 integrated LUFS(400 ms 블록·75 % 오버랩·−70/−10 LU 게이팅)와 최대 momentary(400 ms) LUFS. spectrum: 8개 대역 에너지(sub 20–60, bass 60–250, low_mid 250–500, mid 500–2000, high_mid 2000–4000, presence 4000–6000, brilliance 6000–12000, air 12000–20000 Hz)의 energy_dbfs·share_pct, 스펙트럴 센트로이드 Hz, dominant_band. tone_balance: 대역 묶음 share_pct 합(low=sub+bass, low_mid, mid, high=high_mid+presence, air=brilliance+air)과 tilt_db(10log10((high+air)/low))로 톤 밸런스를 요약. dynamics.loudness_range_hint_lu: momentary_max − integrated LUFS 다이나믹 힌트. flags: 임계값 조건 목록(clipping_detected, low_headroom, negative_phase_correlation, low_phase_correlation, dc_offset, stereo_imbalance, silent_range). summary 문자열과 method(계산 기준) 포함. v0.9: 선택 인자 target_genre(pop·rock·hip_hop·rnb·lofi·jazz·edm 또는 별칭 r&b·lo-fi·hip-hop·electronic)를 주면 레퍼런스 없이 장르 타깃 프로파일과 비교한 target_comparison{genre, display_name, matched, deviation_count, metrics{low_share_pct·low_mid_share_pct·mid_share_pct·high_share_pct·air_share_pct·tilt_db·integrated_lufs·crest_factor_db: measured·target_min·target_max·target_center·delta·status}, deviations[{metric·label·direction·delta·delta_unit·measured·target_min·target_max·text}], actionable_hints(측정 수치와 목표 범위·플래그 임계치의 차이에서 나온 구체적 대역/파라미터 점검 힌트 배열 — 예: 특정 대역 share 초과/부족 pp, low_headroom·clipping_detected·위상 경고의 수치와 임계치, 원인 단정 없음), flags, summary}를 추가로 반환합니다(예: \"bass +6.2 pp above rnb target\"). 장르 목표 범위는 장르별 믹싱 관행 기반 휴리스틱 참고 범위입니다. 모든 수치는 관측값이고 원인 추정은 하지 않습니다. 같은 수신처·회차 규칙이 적용되며 get_audio처럼 사용자 승인은 필요 없습니다. v0.12: spectrum.third_octave_bands(1/3옥타브 30밴드 25 Hz–20 kHz: center_hz·hz_low·hz_high·energy_dbfs·share_pct), spectral_issues{detected, count, highest_severity, codes[], issues[{code(boxiness·harshness·sibilance·resonance·sub_bass_phase_cancellation), type, label, band_hz, peak_center_hz·peak_band_hz 또는 region_excess_db, prominence_db, level_dbfs, share_pct, severity, threshold_db, message}], sub_bass{low_pass_hz:80, share_pct, correlation, evaluated, threshold}, thresholds, method}, mono_compatibility{rating(good·caution·poor·unknown), fold_down_loss_db, phase_correlation, mono_energy_pct_of_stereo, sub_bass{low_pass_hz, correlation, share_pct, threshold}, band_losses[8]{id, hz_low, hz_high, mono_loss_db, cancelled, share_pct}, problem_bands[], worst_band, flags[], thresholds, message, method}, 최상위 actionable_hints(플래그·스펙트럴 문제·모노 호환성 기반 수치 인용 점검 힌트)를 항상 추가합니다. 선택 인자 reference_path(로컬 오디오 파일 경로: WAV·AIFF·MP3·M4A·AAC·CAF·FLAC)와 reference_start_sec·reference_end_sec(초, 생략 시 0초부터 최대 30초)를 주면(또는 메인 창 기본 레퍼런스가 있으면) 그 구간을 48 kHz 스테레오로 읽어 reference_comparison{reference{file_name, source, start_sec, end_sec, duration_ms, source_sample_rate_hz, source_channels, resampled, ...}, loudness_matching{mix_lufs, ref_lufs, delta_lufs, gain_to_match_ref_db, matched_to, note}, bands_8[8]{id, hz_low, hz_high, mix_energy_dbfs, ref_energy_dbfs, mix_rel_lufs_db, ref_rel_lufs_db, delta_db, mix_share_pct, ref_share_pct}, bands_8_distance_rms_db, third_octave{band_count, distance_rms_db, largest_deltas[5], bands[30]}, dynamics{crest_factor_db, loudness_range_hint_lu, rms_range_db — 각 {mix, ref, delta}}, stereo{phase_correlation, mono_sum_loss_db, side_mid_ratio_db, stereo_balance_db, mono_compatibility_rating}, flags[], bands_above_reference[], bands_below_reference[], summary, method}를 반환합니다. delta_db = (mix 밴드 energy_dbfs − mix integrated_lufs) − (ref 밴드 energy_dbfs − ref integrated_lufs)로 양수 = 같은 LUFS 기준에서 mix가 레퍼런스보다 큼. 파일 없음 NOT_FOUND, 지원하지 않는 형식·디코드 실패 UNSUPPORTED, 잘못된 구간·무음 레퍼런스 BAD_REQUEST, 너무 큰 파일 TOO_LARGE.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "session_id": ["type": "string", "description": "get_session이 반환한 session_id"],
                    "range_id": ["type": "string", "description": "measure_range가 반환한 range_id"],
                    "target_genre": ["type": "string", "description": "선택: 장르 타깃 비교 (pop, rock, hip_hop, rnb, lofi, jazz, edm; 별칭 r&b·lo-fi·hip-hop·electronic 허용)"],
                    "reference_path": ["type": "string", "description": "선택: 로컬 레퍼런스 오디오 파일 경로(WAV·AIFF·MP3·M4A·AAC·CAF·FLAC). 최대 30초 구간을 48 kHz 스테레오로 읽어 LUFS-매칭 8밴드·1/3옥타브·다이내믹·스테레오 차이를 reference_comparison으로 반환. 생략하면 메인 창 기본 레퍼런스(있으면) 사용"],
                    "reference_start_sec": ["type": "number", "minimum": 0, "description": "선택: 레퍼런스 분석 시작 위치(초, 기본 0)"],
                    "reference_end_sec": ["type": "number", "minimum": 0, "description": "선택: 레퍼런스 분석 종료 위치(초, 시작보다 커야 함). 생략 시 시작부터 최대 30초 또는 파일 끝"],
                    "section_type": ["type": "string", "description": "선택: 편곡 섹션 타입(intro, verse, pre_chorus, chorus, hook, drop, bridge, breakdown, outro; 'Verse 1'·'Pre-Chorus' 같은 마커 이름도 인식). 생략 시 DAW 마커 이름에서 자동 추론. intro/breakdown/outro는 타깃 LUFS 허용 하한을 넓히고 chorus/drop/hook은 풀 에너지 기준으로 평가해 section_adjusted_target을 반환"],
                    "compare_to_history": ["type": "boolean", "description": "선택: true면 직전 믹스 히스토리 스냅샷 대비 vs_previous_snapshot(LUFS 변화·Ref 거리 개선·해소/신규 문제 대역·summary)을 반환"],
                    "save_snapshot": ["type": "boolean", "description": "선택: true면 이 분석 결과를 믹스 히스토리(history.json, 최대 50개 롤링)에 스냅샷으로 저장(snapshot·history_count 반환)"]
                ],
                "required": ["session_id", "range_id"],
                "additionalProperties": false
            ],
            "annotations": ["readOnlyHint": true, "idempotentHint": true]
        ],
        [
            "name": "compare_ranges",
            "description": "measure_range로 만든 두 range_id 구간을 비교합니다(파생 측정·분석 → 원음 승인 불요). A(range_id_a)=기준(reference), B(range_id_b)=비교 대상(candidate)이며 모든 delta는 B − A입니다. 예: 수정 전/후 구간, 레퍼런스 트랙 vs 현재 믹스. 반환: loudness(integrated_lufs·momentary_max_lufs), levels(peak_dbfs_max·rms_dbfs_overall·crest_factor_db·headroom_db·clipped_samples), stereo(phase_correlation·mono_sum_loss_db·stereo_balance_db·side_mid_ratio_db), spectrum(centroid_hz·dominant_band{a,b,changed}·bands[8]{id, energy_dbfs{a,b,delta}, share_pct{a,b,delta}}), tone_balance{low_share_pct·low_mid_share_pct·mid_share_pct·high_share_pct·air_share_pct — 각 {a,b,delta}}, loudness_guard{delta_lufs·threshold_lu(1.5)·mismatch·note}（|ΔLUFS| ≥ 1.5 LU이면 loudness_mismatch — 밴드·톤 delta는 음량 차이를 포함하므로 음량 보정 관점으로 해석）, comparison_flags(결정론적 임계치 기반 델타 플래그: loudness_mismatch, low_end_buildup/reduction, mud_buildup/reduction, harshness_shift/reduction, air_gain/loss, headroom_loss, clipping_increase, crest_reduction, mono_regression, stereo_balance_shift), flag_notes(플래그별 한 줄 설명), flags{a,b,added,removed}(구간별 측정 플래그), warnings, summary, method. 각 수치는 {a, b, delta}. 두 구간 모두 같은 세션·수신처·재생 회차의 유효한 range_id여야 하며, 아니면 STALE_RANGE를 반환합니다. v0.10: 선택 인자 target_genre(pop·rock·hip_hop·rnb·lofi·jazz·edm 또는 별칭)를 주면 target_convergence{genre, display_name, distance_a, distance_b, delta_distance, converged, improved_metrics[], regressed_metrics[], unchanged_metrics[], metric_distances{metric{distance_a,distance_b,delta_distance}}, summary, definition}를 추가로 반환합니다 — 각 측정 지표의 목표 범위 이탈량 ÷ 목표 범위 폭의 합(범위 안 0, 무차원·작을수록 목표에 가까움)으로 A→B가 목표 장르에 가까워졌는지 판정합니다. delta_distance = distance_b − distance_a(음수 = 가까워짐), converged는 B가 목표 범위 안이거나(distance_b == 0) 거리가 줄었을 때 true입니다. 알 수 없는 장르·비문자열은 BAD_REQUEST입니다. v0.12: 선택 인자 reference_path(reference_start_sec·reference_end_sec) 또는 메인 창 기본 레퍼런스가 있으면 B(range_id_b)의 reference_comparison(LUFS-매칭 8밴드·1/3옥타브 차이·다이내믹·스테레오 차이 — analyze_range와 같은 구조)과 A→B가 레퍼런스에 가까워졌는지 판정하는 reference_convergence{reference_file_name, distance_a_db, distance_b_db, delta_distance_db, converged, improved_bands[], regressed_bands[], unchanged_bands[], band_distances{band{delta_a_db, delta_b_db, abs_delta_a_db, abs_delta_b_db, delta_change_db}}, distance_third_octave_a_db, distance_third_octave_b_db, summary, definition}(distance = 8밴드 LUFS-매칭 delta의 RMS dB, 작을수록 레퍼런스에 가까움; delta_distance_db = distance_b − distance_a, 음수 = 가까워짐)를 추가 반환합니다.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "session_id": ["type": "string", "description": "get_session이 반환한 session_id"],
                    "range_id_a": ["type": "string", "description": "기준(A) range_id — measure_range가 반환한 값"],
                    "range_id_b": ["type": "string", "description": "비교 대상(B) range_id — measure_range가 반환한 값"],
                    "target_genre": ["type": "string", "description": "선택: 장르 타깃 대비 A→B 수렴 판정 (pop, rock, hip_hop, rnb, lofi, jazz, edm; 별칭 r&b·lo-fi·hip-hop·electronic 허용)"],
                    "reference_path": ["type": "string", "description": "선택: 로컬 레퍼런스 오디오 파일 경로(WAV·AIFF·MP3·M4A 등). B의 reference_comparison과 A→B reference_convergence를 반환. 생략하면 메인 창 기본 레퍼런스(있으면) 사용"],
                    "reference_start_sec": ["type": "number", "minimum": 0, "description": "선택: 레퍼런스 분석 시작 위치(초, 기본 0)"],
                    "reference_end_sec": ["type": "number", "minimum": 0, "description": "선택: 레퍼런스 분석 종료 위치(초, 시작보다 커야 함)"],
                    "compare_to_history": ["type": "boolean", "description": "선택: true면 B 분석을 직전 믹스 히스토리 스냅샷과 비교한 vs_previous_snapshot을 반환"],
                    "save_snapshot": ["type": "boolean", "description": "선택: true면 B 분석을 믹스 히스토리에 스냅샷으로 저장"]
                ],
                "required": ["session_id", "range_id_a", "range_id_b"],
                "additionalProperties": false
            ],
            "annotations": ["readOnlyHint": true, "idempotentHint": true]
        ],
        [
            "name": "stop_and_clear",
            "description": "수집을 중지하고 메모리의 30초 버퍼, 모든 range_id, 대기 중인 승인 요청을 지웁니다(PRD FR-07/SEC-04). 사용자가 명시적으로 요청했을 때만 호출하세요. 이후 다시 쓰려면 사용자가 앱 메뉴에서 '수집 재개'를 눌러야 합니다.",
            "inputSchema": [
                "type": "object",
                "properties": [String: Any](),
                "additionalProperties": false
            ],
            "annotations": ["readOnlyHint": false, "destructiveHint": true, "idempotentHint": true]
        ]
    ]

    private func toolError(requestId: String, code: String, message: String, details: [String: Any]? = nil) -> [String: Any] {
        var errorObj: [String: Any] = ["code": code, "message": message]
        if let details = details { errorObj["details"] = details }
        let body: [String: Any] = ["version": ALVersion, "request_id": requestId, "error": errorObj]
        let text = alJSONString(body)
        var structured: [String: Any] = ["version": ALVersion, "request_id": requestId, "error_code": code, "message": message]
        if let details = details { structured["details"] = details }
        return [
            "content": [["type": "text", "text": text]],
            "isError": true,
            "structuredContent": structured
        ]
    }

    private func callTool(name: String, arguments: [String: Any]) -> [String: Any] {
        let requestId = "mcp-\(alRandomHex(6))"
        let recipient = alSanitizeRecipient(recipientOverride ?? clientName)

        let method: String
        let path: String
        var body: [String: Any]? = nil

        switch name {
        case "get_capabilities":
            method = "GET"
            path = "/v1/capabilities"
        case "get_session":
            var b: [String: Any] = [:]
            if let detail = arguments["detail"] as? String, !detail.isEmpty { b["detail"] = detail }
            if let ids = arguments["track_ids"] {
                if let arr = ids as? [Any] {
                    let strings = arr.compactMap { item -> String? in
                        if let s = item as? String { return s }
                        if let n = item as? NSNumber { return n.stringValue }
                        return nil
                    }
                    if !strings.isEmpty { b["track_ids"] = strings }
                } else if let s = ids as? String, !s.isEmpty {
                    b["track_ids"] = [s]
                }
            }
            if b.isEmpty {
                method = "GET"
                path = "/v1/session"
            } else {
                method = "POST"
                path = "/v1/session"
                body = b
            }
        case "get_track_detail":
            var b: [String: Any] = [:]
            for key in ["track_id", "track_name", "clip_id"] {
                if let s = arguments[key] as? String, !s.isEmpty { b[key] = s }
            }
            for key in ["track_index", "note_limit", "max_automation_points"] {
                if let n = intArgument(arguments[key]) { b[key] = n }
            }
            for key in ["start_beat", "end_beat"] {
                if let n = arguments[key] as? NSNumber { b[key] = n.doubleValue }
                else if let d = arguments[key] as? Double { b[key] = d }
            }
            if let inc = arguments["include_notes"] as? Bool { b["include_notes"] = inc }
            guard b["track_id"] != nil || b["track_index"] != nil || b["track_name"] != nil else {
                return toolError(requestId: requestId, code: ALErrorCode.badRequest.rawValue, message: "track_id, track_index(1부터), track_name 중 하나가 필요합니다. get_session으로 트랙 목록을 확인하세요.")
            }
            method = "POST"
            path = "/v1/track"
            body = b
        case "get_midi_notes":
            var b: [String: Any] = [:]
            for key in ["track_id", "track_name", "clip_id"] {
                if let s = arguments[key] as? String, !s.isEmpty { b[key] = s }
            }
            for key in ["track_index", "offset", "limit"] {
                if let n = intArgument(arguments[key]) { b[key] = n }
            }
            for key in ["start_beat", "end_beat"] {
                if let n = arguments[key] as? NSNumber { b[key] = n.doubleValue }
                else if let d = arguments[key] as? Double { b[key] = d }
            }
            guard b["track_id"] != nil || b["track_index"] != nil || b["track_name"] != nil else {
                return toolError(requestId: requestId, code: ALErrorCode.badRequest.rawValue, message: "track_id, track_index(1부터), track_name 중 하나가 필요합니다. get_session으로 트랙 목록을 확인하세요.")
            }
            method = "POST"
            path = "/v1/midi"
            body = b
        case "measure_range":
            guard let sessionId = arguments["session_id"] as? String, !sessionId.isEmpty else {
                return toolError(requestId: requestId, code: ALErrorCode.badRequest.rawValue, message: "session_id(문자열)가 필요합니다. 먼저 get_session을 호출하세요.")
            }
            guard let duration = intArgument(arguments["duration_ms"]) else {
                return toolError(requestId: requestId, code: ALErrorCode.badRequest.rawValue, message: "duration_ms(정수, 250~30000, 250 단위)가 필요합니다.")
            }
            method = "POST"
            path = "/v1/measure"
            body = ["session_id": sessionId, "duration_ms": duration]
        case "get_audio":
            guard let sessionId = arguments["session_id"] as? String, !sessionId.isEmpty else {
                return toolError(requestId: requestId, code: ALErrorCode.badRequest.rawValue, message: "session_id(문자열)가 필요합니다.")
            }
            guard let rangeId = arguments["range_id"] as? String, !rangeId.isEmpty else {
                return toolError(requestId: requestId, code: ALErrorCode.badRequest.rawValue, message: "range_id(문자열)가 필요합니다. 먼저 measure_range를 호출하세요.")
            }
            var b: [String: Any] = ["session_id": sessionId, "range_id": rangeId]
            if let d = intArgument(arguments["duration_ms"]) { b["duration_ms"] = d }
            method = "POST"
            path = "/v1/audio"
            body = b
        case "get_spectrogram":
            guard let sessionId = arguments["session_id"] as? String, !sessionId.isEmpty else {
                return toolError(requestId: requestId, code: ALErrorCode.badRequest.rawValue, message: "session_id(문자열)가 필요합니다.")
            }
            guard let rangeId = arguments["range_id"] as? String, !rangeId.isEmpty else {
                return toolError(requestId: requestId, code: ALErrorCode.badRequest.rawValue, message: "range_id(문자열)가 필요합니다. 먼저 measure_range를 호출하세요.")
            }
            method = "POST"
            path = "/v1/spectrogram"
            body = ["session_id": sessionId, "range_id": rangeId]
        case "stop_and_clear":
            method = "POST"
            path = "/v1/stop"
            body = [String: Any]()
        case "analyze_range":
            guard let sessionId = arguments["session_id"] as? String, !sessionId.isEmpty else {
                return toolError(requestId: requestId, code: ALErrorCode.badRequest.rawValue, message: "session_id(문자열)가 필요합니다.")
            }
            guard let rangeId = arguments["range_id"] as? String, !rangeId.isEmpty else {
                return toolError(requestId: requestId, code: ALErrorCode.badRequest.rawValue, message: "range_id(문자열)가 필요합니다. 먼저 measure_range를 호출하세요.")
            }
            method = "POST"
            path = "/v1/analyze"
            var analyzeBody: [String: Any] = ["session_id": sessionId, "range_id": rangeId]
            if let rawGenre = arguments["target_genre"], !(rawGenre is NSNull) {
                guard let genre = rawGenre as? String, !genre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return toolError(requestId: requestId, code: ALErrorCode.badRequest.rawValue, message: "target_genre는 비어 있지 않은 문자열이어야 합니다(\(MixAnalyzer.targetProfileIds.joined(separator: ", "))).")
                }
                analyzeBody["target_genre"] = genre
            }
            for key in ["reference_path", "reference_start_sec", "reference_end_sec", "section_type", "compare_to_history", "save_snapshot"] {
                if let v = arguments[key], !(v is NSNull) { analyzeBody[key] = v }
            }
            body = analyzeBody
        case "compare_ranges":
            guard let sessionId = arguments["session_id"] as? String, !sessionId.isEmpty else {
                return toolError(requestId: requestId, code: ALErrorCode.badRequest.rawValue, message: "session_id(문자열)가 필요합니다.")
            }
            guard let rangeA = arguments["range_id_a"] as? String, !rangeA.isEmpty else {
                return toolError(requestId: requestId, code: ALErrorCode.badRequest.rawValue, message: "range_id_a(문자열)가 필요합니다. 먼저 measure_range로 구간 A(기준)를 만드세요.")
            }
            guard let rangeB = arguments["range_id_b"] as? String, !rangeB.isEmpty else {
                return toolError(requestId: requestId, code: ALErrorCode.badRequest.rawValue, message: "range_id_b(문자열)가 필요합니다. 먼저 measure_range로 구간 B(비교 대상)를 만드세요.")
            }
            method = "POST"
            path = "/v1/compare"
            var compareBody: [String: Any] = ["session_id": sessionId, "range_id_a": rangeA, "range_id_b": rangeB]
            if let rawGenre = arguments["target_genre"], !(rawGenre is NSNull) {
                guard let genre = rawGenre as? String, !genre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return toolError(requestId: requestId, code: ALErrorCode.badRequest.rawValue, message: "target_genre는 비어 있지 않은 문자열이어야 합니다(\(MixAnalyzer.targetProfileIds.joined(separator: ", "))).")
                }
                compareBody["target_genre"] = genre
            }
            for key in ["reference_path", "reference_start_sec", "reference_end_sec", "compare_to_history", "save_snapshot"] {
                if let v = arguments[key], !(v is NSNull) { compareBody[key] = v }
            }
            body = compareBody
        default:
            return toolError(requestId: requestId, code: ALErrorCode.unsupported.rawValue, message: "알 수 없는 툴입니다: \(name). tools/list로 사용 가능한 툴을 확인하세요.")
        }

        let endpointURL = endpointURLProvider()
        let info: EndpointInfo
        do {
            info = try EndpointStore.readEndpoint(at: endpointURL, verifyPermissions: true)
        } catch {
            return toolError(requestId: requestId, code: ALErrorCode.appNotRunning.rawValue, message: "Auditory Link 앱에 연결할 수 없습니다(\(error)). 맥 메뉴 막대에서 Auditory Link 앱을 실행했는지 확인하세요.", details: ["endpoint_path": endpointURL.path])
        }
        guard let url = URL(string: "http://\(info.host):\(info.port)\(path)") else {
            return toolError(requestId: requestId, code: ALErrorCode.appNotRunning.rawValue, message: "endpoint.json의 주소가 올바르지 않습니다.")
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(info.token)", forHTTPHeaderField: "Authorization")
        request.setValue(requestId, forHTTPHeaderField: "X-AuditoryLink-Request-Id")
        request.setValue(recipient, forHTTPHeaderField: "X-AuditoryLink-Recipient")
        request.setValue("auditory-link-mcp/\(MCPEngine.serverVersion)", forHTTPHeaderField: "X-AuditoryLink-Client")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body = body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = alJSONData(body)
        }

        let result = transport.send(request, timeout: 30)
        if let transportError = result.transportError {
            return toolError(requestId: requestId, code: ALErrorCode.appNotRunning.rawValue, message: "Auditory Link 앱과 통신하지 못했습니다(\(transportError)). 앱이 실행 중인지 확인하세요.", details: ["endpoint_path": endpointURL.path])
        }
        guard let raw = try? JSONSerialization.jsonObject(with: result.body), let dict = raw as? [String: Any] else {
            return toolError(requestId: requestId, code: ALErrorCode.internalError.rawValue, message: "앱 응답을 해석하지 못했습니다(HTTP \(result.status)).")
        }
        if let errorObj = dict["error"] as? [String: Any] {
            let code = errorObj["code"] as? String ?? ALErrorCode.internalError.rawValue
            let message = errorObj["message"] as? String ?? "서버 오류"
            var structured: [String: Any] = [
                "version": dict["version"] ?? ALVersion,
                "request_id": dict["request_id"] ?? requestId,
                "error_code": code,
                "message": message
            ]
            if let details = errorObj["details"] { structured["details"] = details }
            let content: [[String: Any]] = [["type": "text", "text": alJSONString(dict)]]
            return ["content": content, "isError": true, "structuredContent": structured]
        }
        if result.status != 200 {
            return toolError(requestId: requestId, code: ALErrorCode.internalError.rawValue, message: "예상치 못한 HTTP 상태 \(result.status)입니다.", details: ["body_preview": String(data: result.body.prefix(400), encoding: .utf8) ?? ""])
        }

        if name == "get_audio" {
            guard let audioB64 = dict["audio_base64"] as? String else {
                return toolError(requestId: requestId, code: ALErrorCode.internalError.rawValue, message: "앱 응답에 audio_base64가 없습니다.", details: ["request_id": requestId])
            }
            let mime = (dict["mime_type"] as? String) ?? "audio/wav"
            var meta = dict
            meta.removeValue(forKey: "audio_base64")
            let content: [[String: Any]] = [
                ["type": "text", "text": alJSONString(meta)],
                ["type": "audio", "data": audioB64, "mimeType": mime]
            ]
            return ["content": content, "isError": false, "structuredContent": meta]
        }
        if name == "get_spectrogram" {
            guard let imageB64 = dict["image_base64"] as? String else {
                return toolError(requestId: requestId, code: ALErrorCode.internalError.rawValue, message: "앱 응답에 image_base64가 없습니다.", details: ["request_id": requestId])
            }
            let mime = (dict["mime_type"] as? String) ?? "image/png"
            var meta = dict
            meta.removeValue(forKey: "image_base64")
            let content: [[String: Any]] = [
                ["type": "text", "text": alJSONString(meta)],
                ["type": "image", "data": imageB64, "mimeType": mime]
            ]
            return ["content": content, "isError": false, "structuredContent": meta]
        }
        let content: [[String: Any]] = [["type": "text", "text": alJSONString(dict)]]
        return ["content": content, "isError": false, "structuredContent": dict]
    }

    private func intArgument(_ any: Any?) -> Int? {
        if any == nil || any is NSNull { return nil }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s) }
        return nil
    }
}
