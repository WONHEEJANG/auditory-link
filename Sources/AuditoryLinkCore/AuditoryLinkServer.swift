import Foundation
import CryptoKit

public func alSanitizeRequestId(_ raw: String?) -> String? {
    guard let raw = raw, !raw.isEmpty else { return nil }
    var out = ""
    for ch in raw {
        if out.count >= 64 { break }
        if ch.isLetter || ch.isNumber || ch == "-" || ch == "_" || ch == "." { out.append(ch) }
    }
    return out.isEmpty ? nil : out
}

/// Local daemon behind the menu bar app: loopback HTTP API + policy + audit + session engine.
public final class AuditoryLinkServer {
    public let homeDirectory: URL
    public let engine: SessionEngine
    public let policy: PolicyManager
    public let audit: AuditLog
    public let token: String
    public let consentKey: String
    /// SEC-01/02/05 (v0.2): registered recipient aliases + default-deny option for unknown aliases.
    /// v0.5: lock-protected so the menu bar app can update the registry at runtime.
    private var _recipients: RecipientRegistry
    private let recipientLock = NSLock()
    public var recipients: RecipientRegistry {
        get {
            recipientLock.lock()
            defer { recipientLock.unlock() }
            return _recipients
        }
        set {
            recipientLock.lock()
            _recipients = newValue
            recipientLock.unlock()
        }
    }
    /// v0.5: replace the recipient registry from the UI (recipients.json editor).
    public func updateRecipients(_ registry: RecipientRegistry) {
        recipients = registry
    }
    public var includeConsentKeyInEndpoint: Bool
    /// v0.4: DAW adapter/auto-detection manager (REAPER / Ableton / Logic / Pro Tools PTSL).
    public let dawManager: DAWManager
    /// Policy wall clock (approval TTL / cooldown). Injectable for tests.
    public let policyNow: () -> Date
    /// v0.12: default reference audio file set from the main window (used when analyze/compare has
    /// no `reference_path` argument). Persisted to reference.json (0600) in homeDirectory.
    private var _defaultReference: ReferenceSelection? = nil
    private let referenceLock = NSLock()
    /// v0.13: rolling mix snapshot history (history.json, max 50, lightweight — no audio).
    public let history: MixHistoryStore
    private var _lastAnalysis: [String: Any]? = nil
    private let analysisLock = NSLock()
    public private(set) var port: UInt16 = 0
    public private(set) var captureState: CaptureState = .stopped
    public private(set) var currentSource: CaptureSourceInfo? = nil
    private var http: LocalHTTPServer?
    private let stateLock = NSLock()

    /// Called on the main queue when an approval window must be shown to the user.
    public var onApprovalNeeded: ((PendingApproval) -> Void)? {
        get { policy.onApprovalNeeded }
        set { policy.onApprovalNeeded = newValue }
    }
    /// Called after a pending approval is resolved (hide UI window).
    public var onApprovalResolved: ((String) -> Void)?
    /// Called when stop_and_clear asks the capture layer (tap / synthetic feeder) to halt.
    public var onStopRequested: (() -> Void)?

    public init(homeDirectory: URL = EndpointStore.defaultHomeDirectory(),
                token: String? = nil,
                policyTTL: TimeInterval = Double(ALApprovalTTLSeconds),
                policyCooldown: TimeInterval = Double(ALApprovalCooldownSeconds),
                policyNow: @escaping () -> Date = Date.init,
                clock: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime },
                recipientRegistry: RecipientRegistry? = nil,
                dawManager: DAWManager? = nil) throws {
        self.homeDirectory = homeDirectory
        try EndpointStore.ensureDirectory(homeDirectory)
        self.history = MixHistoryStore(home: homeDirectory)
        self._recipients = recipientRegistry ?? RecipientRegistry.load(home: homeDirectory)
        self.dawManager = dawManager ?? DAWManager.fromEnvironment(homeDirectory: homeDirectory)
        self.engine = SessionEngine(clock: clock)
        self.policyNow = policyNow
        self.policy = PolicyManager(ttl: policyTTL, cooldown: policyCooldown)
        self.audit = AuditLog(fileURL: EndpointStore.auditURL(home: homeDirectory))
        self.token = token ?? alRandomToken(bytes: 32)
        self.consentKey = alRandomToken(bytes: 24)
        self.includeConsentKeyInEndpoint = ProcessInfo.processInfo.environment["AUDITORY_LINK_TEST_MODE"] == "1"
        self.engine.onEpochChanged = { [weak self] in
            self?.policy.cancelAll()
        }
        self._defaultReference = AuditoryLinkServer.loadStoredReference(home: homeDirectory)
    }

    // MARK: - Default reference (v0.12)

    public static let referenceFileName = "reference.json"

    private static func referenceFileURL(home: URL) -> URL {
        return home.appendingPathComponent(referenceFileName)
    }

    public static func loadStoredReference(home: URL) -> ReferenceSelection? {
        let url = referenceFileURL(home: home)
        guard let data = try? Data(contentsOf: url), let sel = try? JSONDecoder().decode(ReferenceSelection.self, from: data) else { return nil }
        guard !sel.path.isEmpty else { return nil }
        return sel
    }

    private func saveStoredReference() {
        let url = AuditoryLinkServer.referenceFileURL(home: homeDirectory)
        do {
            if let sel = defaultReference {
                try EndpointStore.ensureDirectory(homeDirectory)
                let data = try JSONEncoder().encode(sel)
                try data.write(to: url, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            } else {
                try? FileManager.default.removeItem(at: url)
            }
        } catch {
            // best-effort persistence; the in-memory selection still applies
        }
    }

    public var defaultReference: ReferenceSelection? {
        referenceLock.lock()
        defer { referenceLock.unlock() }
        return _defaultReference
    }

    /// Validates and stores the default reference file (path expanded, extension allowlist, decodable).
    @discardableResult
    public func setDefaultReference(path: String, startSec: Double? = nil, endSec: Double? = nil) throws -> ReferenceSelection {
        let url = try AudioFileLoader.validatePath(path)
        if let s = startSec, (!s.isFinite || s < 0) {
            throw AudioReferenceError.invalidRange("reference_start_sec는 0 이상이어야 합니다.")
        }
        if let e = endSec, (!e.isFinite || e <= (startSec ?? 0)) {
            throw AudioReferenceError.invalidRange("reference_end_sec는 reference_start_sec보다 커야 합니다.")
        }
        // Decode-check the selected segment now so a broken file fails at selection time, not on the next MCP call.
        _ = try AudioFileLoader.load(path: url.path, startSec: startSec, endSec: endSec)
        let sel = ReferenceSelection(path: url.path, startSec: startSec, endSec: endSec)
        referenceLock.lock()
        _defaultReference = sel
        referenceLock.unlock()
        saveStoredReference()
        return sel
    }

    public func clearDefaultReference() {
        referenceLock.lock()
        _defaultReference = nil
        referenceLock.unlock()
        saveStoredReference()
    }

    private func defaultReferenceJSON() -> Any {
        guard let sel = defaultReference else { return NSNull() }
        var obj: [String: Any] = ["file_name": URL(fileURLWithPath: sel.path).lastPathComponent]
        if let s = sel.startSec { obj["start_sec"] = s } else { obj["start_sec"] = NSNull() }
        if let e = sel.endSec { obj["end_sec"] = e } else { obj["end_sec"] = NSNull() }
        return obj
    }

    // MARK: - Lifecycle

    @discardableResult
    public func start() throws -> UInt16 {
        let server = LocalHTTPServer { [weak self] request in
            guard let self = self else { return HTTPResponse(status: 500, body: Data("{}".utf8)) }
            return self.route(request)
        }
        let boundPort = try server.start()
        self.http = server
        self.port = boundPort
        try publishEndpoint()
        return boundPort
    }

    public func stop() {
        http?.stop()
        http = nil
        EndpointStore.removeEndpoint(home: homeDirectory, onlyIfPID: getpid())
    }

    public func endpointInfo() -> EndpointInfo {
        return EndpointInfo(schema: 1, version: ALVersion, host: "127.0.0.1", port: Int(port), token: token, pid: getpid(), createdAt: alISO8601(Date()), consentKey: includeConsentKeyInEndpoint ? consentKey : nil)
    }

    public func publishEndpoint() throws {
        try EndpointStore.writeEndpoint(endpointInfo(), home: homeDirectory)
    }

    // MARK: - State control

    @discardableResult
    public func beginSession(source: CaptureSourceInfo) -> String {
        stateLock.lock()
        currentSource = source
        captureState = .capturing
        stateLock.unlock()
        return engine.beginSession()
    }

    public func setCaptureState(_ state: CaptureState, source: CaptureSourceInfo? = nil) {
        stateLock.lock()
        captureState = state
        if let source = source { currentSource = source }
        stateLock.unlock()
    }

    public func setPolicyMode(_ mode: SharingPolicyMode) {
        policy.mode = mode
    }

    public func stopAndClear() {
        stateLock.lock()
        captureState = .stopped
        stateLock.unlock()
        engine.endAll()
        policy.cancelAll()
        onStopRequested?()
    }

    public func resolveConsent(approvalId: String, decision: ConsentDecision) -> ConsentResolveResult {
        let pendingRecipient = policy.currentPending(now: policyNow())?.request.recipient
        let result = policy.resolve(approvalId: approvalId, decision: decision, now: policyNow())
        switch result {
        case .allowed(let id):
            audit.log(event: "consent", tool: "get_audio", recipient: pendingRecipient, result: "allowed", reason: "user_approved")
            onApprovalResolved?(id)
        case .denied(let id, let reason):
            audit.log(event: "consent", tool: "get_audio", recipient: pendingRecipient, result: "denied", reason: reason)
            onApprovalResolved?(id)
        case .expired(let id):
            audit.log(event: "consent", tool: "get_audio", recipient: pendingRecipient, result: "denied", reason: "approval_expired")
            onApprovalResolved?(id)
        case .unknown:
            break
        }
        return result
    }

    // MARK: - HTTP routing

    private func route(_ req: HTTPRequest) -> HTTPResponse {
        let requestId = alSanitizeRequestId(req.headers["x-auditorylink-request-id"]) ?? "req-\(alRandomHex(4))"
        let recipient = alSanitizeRecipient(req.headers["x-auditorylink-recipient"])

        guard let auth = req.headers["authorization"], auth.hasPrefix("Bearer ") else {
            return errorResponse(ALError(.unauthorized, "로컬 IPC 토큰이 필요합니다. endpoint.json의 토큰을 Bearer로 보내세요."), requestId: requestId)
        }
        let supplied = String(auth.dropFirst("Bearer ".count)).trimmingCharacters(in: .whitespaces)
        guard alConstantTimeEquals(supplied, token) else {
            return errorResponse(ALError(.unauthorized, "잘못된 로컬 IPC 토큰입니다."), requestId: requestId)
        }

        if let host = req.headers["host"]?.lowercased() {
            let allowed = ["127.0.0.1:\(port)", "localhost:\(port)", "[::1]:\(port)", "127.0.0.1", "localhost"]
            if !allowed.contains(host) {
                return errorResponse(ALError(.unauthorized, "로컬 호스트가 아닌 요청은 거절합니다."), requestId: requestId)
            }
        }

        // SEC-01/02 (v0.2): optional default-deny for recipient aliases that are not registered.
        if !recipients.isAllowed(recipient) {
            audit.log(event: "request", tool: nil, recipient: recipient, requestId: requestId, result: "denied", reason: "recipient_not_registered", errorCode: ALErrorCode.recipientNotRegistered.rawValue)
            return errorResponse(ALError(.recipientNotRegistered, "등록되지 않은 수신처 별칭은 허용되지 않습니다. recipients.json 또는 AUDITORY_LINK_RECIPIENTS에 이 별칭을 등록하세요.", details: ["recipient": recipient, "require_registered": recipients.requireRegistered]), requestId: requestId)
        }

        do {
            switch (req.method, req.path) {
            case ("GET", "/v1/capabilities"):
                return jsonResponse(200, capabilitiesJSON(requestId: requestId, recipient: recipient), requestId)
            case ("GET", "/v1/session"):
                return jsonResponse(200, try sessionJSON(requestId: requestId), requestId)
            case ("POST", "/v1/session"):
                return jsonResponse(200, try handleSessionPost(req, requestId: requestId), requestId)
            case ("POST", "/v1/track"):
                return jsonResponse(200, try handleTrackDetail(req, requestId: requestId, recipient: recipient), requestId)
            case ("POST", "/v1/midi"):
                return jsonResponse(200, try handleMIDINotes(req, requestId: requestId, recipient: recipient), requestId)
            case ("POST", "/v1/measure"):
                return jsonResponse(200, try handleMeasure(req, requestId: requestId, recipient: recipient), requestId)
            case ("POST", "/v1/audio"):
                let (status, obj) = try handleAudio(req, requestId: requestId, recipient: recipient)
                return jsonResponse(status, obj, requestId)
            case ("POST", "/v1/spectrogram"):
                return jsonResponse(200, try handleSpectrogram(req, requestId: requestId, recipient: recipient), requestId)
            case ("POST", "/v1/analyze"):
                return jsonResponse(200, try handleAnalyze(req, requestId: requestId, recipient: recipient), requestId)
            case ("POST", "/v1/compare"):
                return jsonResponse(200, try handleCompare(req, requestId: requestId, recipient: recipient), requestId)
            case ("POST", "/v1/stop"):
                return jsonResponse(200, handleStop(requestId: requestId, recipient: recipient), requestId)
            case ("POST", "/v1/reference"):
                return jsonResponse(200, try handleReference(req, requestId: requestId, recipient: recipient), requestId)
            case ("GET", "/v1/history"):
                return jsonResponse(200, try handleHistoryGet(requestId: requestId), requestId)
            case ("POST", "/v1/history/snapshot"):
                return jsonResponse(200, try handleHistorySnapshot(req, requestId: requestId, recipient: recipient), requestId)
            case ("DELETE", "/v1/history"):
                return jsonResponse(200, handleHistoryDelete(requestId: requestId, recipient: recipient), requestId)
            case ("GET", "/v1/report"):
                return jsonResponse(200, try handleReport(requestId: requestId, recipient: recipient), requestId)
            case ("POST", "/v1/consent/respond"):
                return try handleConsentRespond(req, requestId: requestId)
            default:
                let knownPaths = ["/v1/capabilities", "/v1/session", "/v1/track", "/v1/midi", "/v1/measure", "/v1/audio", "/v1/spectrogram", "/v1/analyze", "/v1/compare", "/v1/stop", "/v1/reference", "/v1/history", "/v1/history/snapshot", "/v1/report", "/v1/consent/respond"]
                if knownPaths.contains(req.path) {
                    throw ALError(.badRequest, "이 경로는 \(req.method) 메서드를 지원하지 않습니다.")
                }
                throw ALError(.notFound, "알 수 없는 경로입니다.")
            }
        } catch let error as ALError {
            return errorResponse(error, requestId: requestId)
        } catch {
            return errorResponse(ALError(.internalError, "서버 내부 오류가 발생했습니다."), requestId: requestId)
        }
    }

    private func sourceJSON(_ source: CaptureSourceInfo?) -> Any {
        if let source = source { return source.jsonObject }
        return NSNull()
    }

    private func jsonResponse(_ status: Int, _ object: [String: Any], _ requestId: String) -> HTTPResponse {
        var obj = object
        if obj["version"] == nil { obj["version"] = ALVersion }
        if obj["request_id"] == nil { obj["request_id"] = requestId }
        return HTTPResponse(status: status, body: alJSONData(obj))
    }

    private func errorResponse(_ error: ALError, requestId: String) -> HTTPResponse {
        return HTTPResponse(status: error.code.httpStatus, body: alJSONData(error.jsonObject(requestId: requestId)))
    }

    private func parseBody(_ data: Data) throws -> [String: Any] {
        if data.isEmpty { return [:] }
        guard let obj = try? JSONSerialization.jsonObject(with: data), let dict = obj as? [String: Any] else {
            throw ALError(.badRequest, "본문은 JSON 객체여야 합니다.")
        }
        return dict
    }

    private func intValue(_ any: Any?) -> Int? {
        if any == nil || any is NSNull { return nil }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s) }
        return nil
    }

    // MARK: - Endpoints

    private func capabilitiesJSON(requestId: String, recipient: String) -> [String: Any] {
        let snap = engine.stateSnapshot()
        stateLock.lock()
        let state = captureState
        let source = currentSource
        stateLock.unlock()
        let mode = policy.mode
        let now = policyNow()
        let pending = policy.currentPending(now: now)
        let cooldown = policy.currentCooldown(recipient: recipient, sessionId: snap.sessionId, now: now)

        var audio: [String: Any] = [
            "supported": true,
            "policy": mode.rawValue,
            "requires_one_time_approval": mode == .approvalRequired,
            "approval_ttl_seconds": ALApprovalTTLSeconds,
            "approval_cooldown_seconds": Int(policy.cooldownSeconds),
            "default_duration_ms": ALDefaultAudioMs,
            "min_duration_ms": ALWindowMs,
            "max_duration_ms": ALMaxAudioMs,
            "duration_step_ms": ALWindowMs,
            "format": "wav_pcm_s16le",
            "mime_type": "audio/wav",
            "sample_rate_hz": ALSampleRate,
            "channels": ["L", "R"],
            "bit_depth": 16
        ]
        audio["available"] = (state == .capturing && mode == .approvalRequired)
        if let cd = cooldown {
            audio["approval_cooldown"] = [
                "until": alISO8601(cd.until),
                "remaining_seconds": cd.remainingSeconds(now: now),
                "reason": cd.previousReason
            ] as [String: Any]
        } else {
            audio["approval_cooldown"] = NSNull()
        }

        var pendingObj: Any = NSNull()
        if let p = pending {
            pendingObj = [
                "approval_id": p.id,
                "expires_at": alISO8601(p.expiresAt),
                "remaining_seconds": p.remainingSeconds(now: now),
                "recipient": p.request.recipient,
                "range_id": p.request.rangeId,
                "duration_ms": p.request.durationMs
            ]
        }

        let obj: [String: Any] = [
            "version": ALVersion,
            "request_id": requestId,
            "state": state.rawValue,
            "capture": [
                "active": state == .capturing,
                "source": sourceJSON(source)
            ],
            "session": [
                "session_id": snap.sessionId,
                "pass_id": snap.passId,
                "snapshot_id": snap.snapshotId,
                "transport": snap.transport.rawValue
            ],
            "buffer": [
                "max_duration_ms": ALMaxBufferSeconds * 1000,
                "available_ms": snap.availableFrames / ALFramesPerMs,
                "pass_id": snap.passId
            ],
            "measurement": [
                "supported": true,
                "window_ms": ALWindowMs,
                "min_duration_ms": ALWindowMs,
                "max_duration_ms": ALMaxMeasureMs,
                "max_windows": ALMaxMeasureWindows,
                "duration_step_ms": ALWindowMs,
                "units": "dBFS",
                "silence": "null"
            ],
            "audio": audio,
            "spectrogram": [
                "supported": true,
                "width": SpectrogramRenderer.width,
                "height": SpectrogramRenderer.height,
                "mime_type": "image/png",
                "freq_scale": "log",
                "freq_range_hz": [Int(SpectrogramRenderer.minHz), Int(SpectrogramRenderer.maxHz)],
                "db_range": [Int(SpectrogramRenderer.minDb), Int(SpectrogramRenderer.maxDb)],
                "requires_approval": false
            ],
            "analysis": [
                "supported": true,
                "tool": "analyze_range",
                "requires_approval": false,
                "requires_range": true,
                "metrics": ["levels", "dynamics", "stereo", "loudness", "spectrum", "tone_balance", "spectral_issues", "mono_compatibility", "reference_comparison", "target_comparison", "section_adjusted_target", "actionable_hints", "flags"],
                "loudness_standard": "ITU-R BS.1770-4",
                "fft_size": MixAnalyzer.fftSize,
                "bands": MixAnalyzer.bands.map { ["id": $0.id, "hz_low": $0.hzLow, "hz_high": $0.hzHigh] as [String: Any] },
                "third_octave_band_count": MixAnalyzer.thirdOctaveCenters.count,
                "target_genre_arg": "target_genre",
                "target_genres": MixAnalyzer.targetProfileIds,
                "target_profiles": MixAnalyzer.targetProfilesJSON(),
                "target_profile_basis": MixAnalyzer.targetProfileBasis,
                "section_type_arg": "section_type",
                "section_types": MixAnalyzer.sectionTypes,
                "section_type_note": "선택 인자 section_type(intro·verse·pre_chorus·chorus·hook·drop·bridge·breakdown·outro; 'Verse 1'·'Pre-Chorus' 같은 마커 이름도 인식)을 주거나 DAW 마커 이름에서 자동 추론하면 intro/breakdown/outro는 LUFS 허용 하한을 -8 dB 넓히고 verse/bridge는 -3 dB 완화, chorus/drop/hook은 풀 에너지 기준으로 평가해 target_comparison.section_adjusted_target에 보정 내역을 반환합니다.",
                "history_delta_args": ["compare_to_history", "save_snapshot"]
            ] as [String: Any],
            "comparison": [
                "supported": true,
                "tool": "compare_ranges",
                "requires_approval": false,
                "requires_ranges": ["range_id_a", "range_id_b"],
                "metrics": ["loudness", "levels", "stereo", "spectrum", "tone_balance", "comparison_flags", "loudness_guard", "reference_comparison", "reference_convergence", "target_convergence", "flags"],
                "delta": "b - a (candidate minus reference)",
                "target_genre_arg": "target_genre",
                "target_genres": MixAnalyzer.targetProfileIds,
                "target_convergence_fields": ["genre", "display_name", "distance_a", "distance_b", "delta_distance", "converged", "improved_metrics", "regressed_metrics", "unchanged_metrics", "metric_distances", "summary"],
                "target_convergence_note": "선택 인자 target_genre를 주면 장르 타깃 대비 A/B 거리(목표 지표별 범위 이탈량 ÷ 목표 범위 폭의 합, 무차원·작을수록 가까움)로 A→B 수렴 여부를 판정합니다. delta_distance = distance_b − distance_a (음수 = 가까워짐)."
            ] as [String: Any],
            "history": [
                "supported": true,
                "methods": ["GET /v1/history", "POST /v1/history/snapshot", "DELETE /v1/history"],
                "storage": "history.json (0600, homeDirectory)",
                "max_snapshots": MixHistoryStore.maxSnapshots,
                "fields": ["id", "created_at", "label", "project", "section", "section_type", "range_id", "duration_ms", "integrated_lufs", "momentary_max_lufs", "crest_factor_db", "headroom_db", "peak_dbfs", "mono_rating", "fold_down_loss_db", "issue_count", "issue_codes", "reference_distance_db", "reference_file_name", "target_genre", "target_distance"],
                "vs_previous_snapshot_note": "analyze_range·compare_ranges에 compare_to_history:true를 주면 직전 스냅샷 대비 vs_previous_snapshot{has_previous, lufs{previous,current,delta}, crest_factor_db, mono, reference_distance_db{previous,current,delta,improved}, target_distance, resolved_issues, new_issues, persisting_issues, summary}를 반환합니다. save_snapshot:true는 현재 결과를 히스토리에 자동 저장합니다.",
                "count": history.count(),
                "latest": history.latest()?.jsonObject ?? NSNull()
            ] as [String: Any],
            "report": [
                "supported": true,
                "method": "GET /v1/report",
                "format": "markdown",
                "fields": ["report_markdown", "generated_at", "has_analysis", "snapshot_count", "latest_snapshot", "project"],
                "note": "현재 믹스 상태(최근 analyze 결과)·스펙트럴 문제 대역·모노 호환성·레퍼런스/타깃 비교·믹스 히스토리 추이를 Markdown 리포트로 반환합니다."
            ] as [String: Any],
            "reference": [
                "supported": true,
                "arg": "reference_path",
                "start_arg": "reference_start_sec",
                "end_arg": "reference_end_sec",
                "supported_extensions": AudioFileLoader.supportedExtensions.sorted(),
                "max_duration_seconds": AudioFileLoader.maxReferenceSeconds,
                "max_file_bytes": AudioFileLoader.maxFileBytes,
                "requires_approval": false,
                "note": "analyze_range·compare_ranges에 reference_path(WAV/AIFF/MP3/M4A/AAC/CAF/FLAC)를 주면 로컬 레퍼런스 구간(최대 30초)을 48 kHz 스테레오로 읽어 LUFS-매칭 8밴드·1/3옥타브 차이·다이내믹·스테레오 차이를 reference_comparison으로 반환합니다. 원음은 전송하지 않습니다. reference_path를 생략하면 메인 창에서 지정한 기본 레퍼런스가 있으면 사용합니다. compare_ranges에서는 reference_convergence(A→B가 레퍼런스에 가까워졌는지)도 반환합니다.",
                "default_reference": defaultReferenceJSON()
            ] as [String: Any],
            "session_adapter": dawManager.capabilitiesJSON(),
            "client": [
                "recipient": recipient,
                "registered": recipients.isRegistered(recipient),
                "require_registered": recipients.requireRegistered,
                "registered_aliases": recipients.registered,
                "config_error": recipients.configError ?? NSNull(),
                "source": recipients.source.rawValue,
                "environment_overridden": recipients.environmentOverridden
            ],
            "pending_approval": pendingObj
        ]
        return obj
    }

    private func sessionJSON(requestId: String, detail: String = "summary", trackFilter: [String]? = nil) throws -> [String: Any] {
        let snap = engine.stateSnapshot()
        stateLock.lock()
        let source = currentSource
        let state = captureState
        stateLock.unlock()
        let eval = dawManager.evaluate()
        let caps = dawManager.capabilitiesJSON(from: eval)
        let transportObj: [String: Any] = [
            "state": snap.transport.rawValue,
            "playing": snap.transport == .playing,
            "pass_id": snap.passId,
            "pass_opened_at": snap.passOpenedAt.map { alISO8601($0) } ?? NSNull(),
            "last_audio_at": snap.lastAudioAt.map { alISO8601($0) } ?? NSNull()
        ]
        var obj: [String: Any] = [
            "version": ALVersion,
            "request_id": requestId,
            "detail": detail,
            "session_id": snap.sessionId,
            "snapshot_id": snap.snapshotId,
            "observed_at": alISO8601(Date()),
            "transport": transportObj,
            "source": sourceJSON(source),
            "capture_state": state.rawValue,
            "buffer": ["available_ms": snap.availableFrames / ALFramesPerMs, "max_duration_ms": ALMaxBufferSeconds * 1000],
            "session_adapter": caps
        ]
        if let session = eval.session {
            let filtered = session.filteredTracks(trackFilter: trackFilter)
            obj["tracks"] = filtered.map { $0.jsonObject(detail: detail) }
            obj["track_count"] = filtered.count
            obj["daw_track_count"] = session.tracks.count
            obj["daw"] = session.dawJSONObject(detail: detail, trackFilter: trackFilter)
            obj["notes"] = "DAW 어댑터(\(session.adapterId)) 연결됨 — 트랙 이름·플러그인·라우팅·클립·MIDI 노트는 로컬 프로젝트 데이터에서 읽습니다. 플러그인/센드/클립 전체는 detail=\"full\", 트랙별 플러그인 파라미터·오토메이션 포인트는 get_track_detail, MIDI 노트는 get_midi_notes를 사용하세요. Logic 어댑터는 daw.markers·tempo_map·time_signature_changes·track_activity(트랙별 노트 활동·마커 구간별 활성 트랙)를 함께 제공합니다."
        } else {
            let tracks = DAWSupport.currentTracks()
            let trackObjects: [[String: Any]] = tracks.map { t in
                ["alias": t.alias, "type": t.type, "signal_available": t.signalAvailable]
            }
            obj["tracks"] = trackObjects
            obj["track_count"] = tracks.count
            obj["daw"] = NSNull()
            obj["notes"] = "DAW 세션 어댑터가 연결되지 않아 트랙 정보는 오디오 출력 기준 별칭만 제공합니다. 프로젝트 파일 또는 DAW 브리지를 설정하면 세션 전역·트랙·플러그인·MIDI 데이터를 제공합니다."
        }
        return obj
    }

    private func handleSessionPost(_ req: HTTPRequest, requestId: String) throws -> [String: Any] {
        let body = try parseBody(req.body)
        let detail = try parseDetailValue(body["detail"])
        let rawFilter: Any? = body["track_ids"] != nil ? body["track_ids"] : body["tracks"]
        let filter = stringArrayValue(rawFilter)
        return try sessionJSON(requestId: requestId, detail: detail, trackFilter: filter)
    }

    private func parseDetailValue(_ any: Any?) throws -> String {
        guard let raw = any, !(raw is NSNull) else { return "summary" }
        guard let s = raw as? String, s == "summary" || s == "full" else {
            throw ALError(.badRequest, "detail은 \"summary\" 또는 \"full\"이어야 합니다.")
        }
        return s
    }

    private func stringArrayValue(_ any: Any?) -> [String]? {
        guard let raw = any, !(raw is NSNull) else { return nil }
        if let arr = raw as? [Any] {
            return arr.compactMap { item -> String? in
                if let s = item as? String { return s }
                if let n = item as? NSNumber { return n.stringValue }
                return nil
            }
        }
        if let s = raw as? String { return [s] }
        return nil
    }

    private func doubleValue(_ any: Any?) -> Double? {
        guard let raw = any, !(raw is NSNull) else { return nil }
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s) }
        return nil
    }

    private func findTrack(in session: DAWSession, body: [String: Any]) -> DAWTrack? {
        if let rawId = body["track_id"], !(rawId is NSNull) {
            if let s = rawId as? String, !s.isEmpty {
                if let t = session.tracks.first(where: { $0.id == s }) { return t }
                if let n = Int(s), let t = session.tracks.first(where: { $0.index == n }) { return t }
            }
            if let n = intValue(rawId), let t = session.tracks.first(where: { $0.index == n }) { return t }
            return nil
        }
        if let rawIndex = body["track_index"], !(rawIndex is NSNull) {
            if let n = intValue(rawIndex), let t = session.tracks.first(where: { $0.index == n }) { return t }
            return nil
        }
        if let rawName = body["track_name"] as? String, !rawName.isEmpty {
            let lower = rawName.lowercased()
            return session.tracks.first { $0.name.lowercased() == lower || $0.alias.lowercased() == lower }
        }
        return nil
    }

    private func filteredNotes(track: DAWTrack, clipId: String?, startBeat: Double?, endBeat: Double?) -> [DAWNote] {
        var notes = track.allNotes()
        if let cid = clipId, !cid.isEmpty {
            notes = notes.filter { $0.clipId == cid || ($0.clipName ?? "").lowercased() == cid.lowercased() }
        }
        if let sb = startBeat {
            notes = notes.filter { ($0.startBeat + $0.durationBeats) > sb }
        }
        if let eb = endBeat {
            notes = notes.filter { $0.startBeat < eb }
        }
        return notes
    }

    private func unsupportedDAWError(_ eval: DAWManagerResult) -> ALError {
        return ALError(.unsupported, "DAW 세션 어댑터가 연결되지 않아 이 데이터를 제공할 수 없습니다. 프로젝트 파일(.rpp/.als/.logicx) 또는 DAW 브리지(REAPER Web Remote·AbletonOSC·PTSL)를 설정하세요.", details: ["reason": "no_daw_adapter", "adapters": eval.probes.map { ["id": $0.id, "state": $0.state] }])
    }

    private func handleTrackDetail(_ req: HTTPRequest, requestId: String, recipient: String) throws -> [String: Any] {
        let body = try parseBody(req.body)
        let eval = dawManager.evaluate()
        guard let session = eval.session else { throw unsupportedDAWError(eval) }
        guard body["track_id"] != nil || body["track_index"] != nil || body["track_name"] != nil else {
            throw ALError(.badRequest, "track_id, track_index(1부터), track_name 중 하나가 필요합니다.")
        }
        guard let track = findTrack(in: session, body: body) else {
            throw ALError(.notFound, "해당 트랙을 찾을 수 없습니다.", details: [
                "available_tracks": session.tracks.map { ["id": $0.id, "index": $0.index, "name": $0.name] },
                "session_id": session.adapterId
            ])
        }
        let includeNotes = (body["include_notes"] as? Bool) ?? false
        let noteLimit = max(1, min(5000, intValue(body["note_limit"]) ?? 500))
        let startBeat = doubleValue(body["start_beat"])
        let endBeat = doubleValue(body["end_beat"])
        let maxPoints = max(0, min(2000, intValue(body["max_automation_points"]) ?? 200))
        var trackJSON = track.jsonObject(detail: "full", includeAutomationPoints: true, maxAutomationPoints: maxPoints)
        let notes = filteredNotes(track: track, clipId: body["clip_id"] as? String, startBeat: startBeat, endBeat: endBeat)
        trackJSON["midi_note_count"] = notes.count
        if includeNotes {
            let capped = Array(notes.prefix(noteLimit))
            let nextNoteOffset: Any = notes.count > capped.count ? capped.count : NSNull()
            trackJSON["notes_columns"] = ["pitch", "velocity", "startBeat", "durationBeats", "channel"]
            trackJSON["notes"] = capped.map { $0.arrayValue }
            trackJSON["notes_returned"] = capped.count
            trackJSON["notes_has_more"] = notes.count > capped.count
            trackJSON["notes_next_offset"] = nextNoteOffset
        }
        audit.log(event: "request", tool: "get_track_detail", recipient: recipient, requestId: requestId, result: "ok")
        var obj: [String: Any] = [
            "version": ALVersion,
            "request_id": requestId,
            "adapter": session.adapterId,
            "daw_name": session.dawName,
            "track": trackJSON,
            "track_count": session.tracks.count
        ]
        obj["project_name"] = session.projectName ?? NSNull()
        return obj
    }

    private func handleMIDINotes(_ req: HTTPRequest, requestId: String, recipient: String) throws -> [String: Any] {
        let body = try parseBody(req.body)
        let eval = dawManager.evaluate()
        guard let session = eval.session else { throw unsupportedDAWError(eval) }
        guard body["track_id"] != nil || body["track_index"] != nil || body["track_name"] != nil else {
            throw ALError(.badRequest, "track_id, track_index(1부터), track_name 중 하나가 필요합니다.")
        }
        guard let track = findTrack(in: session, body: body) else {
            throw ALError(.notFound, "해당 트랙을 찾을 수 없습니다.", details: [
                "available_tracks": session.tracks.map { ["id": $0.id, "index": $0.index, "name": $0.name] }
            ])
        }
        let clipId = body["clip_id"] as? String
        let startBeat = doubleValue(body["start_beat"])
        let endBeat = doubleValue(body["end_beat"])
        let offset = max(0, intValue(body["offset"]) ?? 0)
        let limit = max(1, min(5000, intValue(body["limit"]) ?? 1000))
        let all = filteredNotes(track: track, clipId: clipId, startBeat: startBeat, endBeat: endBeat)
        let startIndex = min(offset, all.count)
        let slice = Array(all.dropFirst(startIndex).prefix(limit))
        let hasMore = startIndex + slice.count < all.count
        let nextOffset: Any = hasMore ? startIndex + slice.count : NSNull()
        audit.log(event: "request", tool: "get_midi_notes", recipient: recipient, requestId: requestId, result: "ok")
        var obj: [String: Any] = [
            "version": ALVersion,
            "request_id": requestId,
            "adapter": session.adapterId,
            "daw_name": session.dawName,
            "track": ["id": track.id, "index": track.index, "name": track.name, "type": track.type, "alias": track.alias] as [String: Any],
            "clip_count": track.clips.count,
            "total_notes": track.midiNoteCount,
            "matched_notes": all.count,
            "offset": offset,
            "limit": limit,
            "returned": slice.count,
            "has_more": hasMore,
            "next_offset": nextOffset,
            "columns": ["pitch", "velocity", "startBeat", "durationBeats", "channel"],
            "notes": slice.map { $0.arrayValue }
        ]
        obj["clip_id"] = clipId ?? NSNull()
        if let sb = startBeat { obj["start_beat"] = sb }
        if let eb = endBeat { obj["end_beat"] = eb }
        return obj
    }

    private func handleMeasure(_ req: HTTPRequest, requestId: String, recipient: String) throws -> [String: Any] {
        let body = try parseBody(req.body)
        guard let sessionId = body["session_id"] as? String, !sessionId.isEmpty else {
            throw ALError(.badRequest, "session_id(문자열)가 필요합니다. get_session으로 먼저 확인하세요.")
        }
        guard let durationMs = intValue(body["duration_ms"]) else {
            throw ALError(.badRequest, "duration_ms(정수, 250~30000, 250 단위)가 필요합니다.")
        }
        if durationMs > ALMaxMeasureMs || durationMs > ALMaxMeasureWindows * ALWindowMs {
            audit.log(event: "request", tool: "measure_range", recipient: recipient, requestId: requestId, durationMs: durationMs, result: "error", reason: "too_large", errorCode: ALErrorCode.tooLarge.rawValue)
            throw ALError(.tooLarge, "measure_range는 한 번에 최대 30초(120개 창)까지입니다.", details: ["max_duration_ms": ALMaxMeasureMs, "max_windows": ALMaxMeasureWindows, "requested_ms": durationMs])
        }
        if durationMs < ALWindowMs || durationMs % ALWindowMs != 0 {
            throw ALError(.badRequest, "duration_ms는 250 이상 30000 이하의 250 배수여야 합니다.", details: ["requested_ms": durationMs, "step_ms": ALWindowMs])
        }
        do {
            let measured = try engine.measureRange(sessionId: sessionId, durationMs: durationMs, recipient: recipient)
            audit.log(event: "request", tool: "measure_range", recipient: recipient, requestId: requestId, durationMs: durationMs, result: "ok")
            let windows = measured.windows.map { $0.jsonObject }
            return [
                "version": ALVersion,
                "request_id": requestId,
                "session_id": measured.record.sessionId,
                "snapshot_id": measured.record.snapshotId,
                "range_id": measured.record.rangeId,
                "pass_id": measured.record.passId,
                "time_base": "range_start",
                "sample_rate_hz": ALSampleRate,
                "duration_ms": durationMs,
                "gap": false,
                "channels": ["L", "R"],
                "window_ms": ALWindowMs,
                "windows": windows
            ]
        } catch let error as ALError {
            audit.log(event: "request", tool: "measure_range", recipient: recipient, requestId: requestId, durationMs: durationMs, result: "error", reason: error.code.rawValue.lowercased(), errorCode: error.code.rawValue)
            throw error
        }
    }

    private func handleAudio(_ req: HTTPRequest, requestId: String, recipient: String) throws -> (Int, [String: Any]) {
        let body = try parseBody(req.body)
        guard let sessionId = body["session_id"] as? String, !sessionId.isEmpty else {
            throw ALError(.badRequest, "session_id가 필요합니다.")
        }
        guard let rangeId = body["range_id"] as? String, !rangeId.isEmpty else {
            throw ALError(.badRequest, "range_id가 필요합니다. 먼저 measure_range를 호출하세요.")
        }
        let explicitDuration = intValue(body["duration_ms"])
        if let d = explicitDuration {
            if d > ALMaxAudioMs {
                audit.log(event: "request", tool: "get_audio", recipient: recipient, requestId: requestId, durationMs: d, result: "error", reason: "too_large", errorCode: ALErrorCode.tooLarge.rawValue)
                throw ALError(.tooLarge, "get_audio는 최대 8초(8000ms)까지 요청할 수 있습니다. 더 짧은 구간을 요청하세요.", details: ["max_duration_ms": ALMaxAudioMs, "requested_ms": d])
            }
            if d < ALWindowMs || d % ALWindowMs != 0 {
                throw ALError(.badRequest, "duration_ms는 250 이상 8000 이하의 250 배수여야 합니다.", details: ["requested_ms": d, "step_ms": ALWindowMs])
            }
        }

        let record: RangeRecord
        do {
            record = try engine.validateRange(sessionId: sessionId, rangeId: rangeId, recipient: recipient)
        } catch let error as ALError {
            audit.log(event: "request", tool: "get_audio", recipient: recipient, requestId: requestId, durationMs: explicitDuration, result: "error", reason: "stale_range", errorCode: error.code.rawValue)
            throw error
        }

        let requested = explicitDuration ?? min(ALDefaultAudioMs, record.durationMs)
        let effective = min(requested, record.durationMs)
        let truncated = explicitDuration != nil && requested > record.durationMs
        let audioRequest = AudioRequest(recipient: recipient, sessionId: sessionId, rangeId: rangeId, durationMs: effective)

        switch policy.requestAccess(audioRequest, now: policyNow()) {
        case .denied(let reason):
            audit.log(event: "request", tool: "get_audio", recipient: recipient, requestId: requestId, durationMs: effective, result: "denied", reason: reason, errorCode: ALErrorCode.policyDenied.rawValue)
            let message: String
            if reason == "measure_only_policy" {
                message = "현재 공유 정책이 '원음 차단(측정만)'이라 원음을 전송할 수 없습니다. 측정값과 스펙트로그램만 사용하세요."
            } else if reason == "approval_expired" {
                message = "원음 승인 요청이 30초 안에 처리되지 않아 만료되었습니다. 필요하면 다시 요청하세요."
            } else {
                message = "원음 전송이 거절되었습니다."
            }
            throw ALError(.policyDenied, message, details: ["reason": reason, "retryable": reason == "approval_expired"])

        case .cooldown(let cd):
            let now = policyNow()
            audit.log(event: "request", tool: "get_audio", recipient: recipient, requestId: requestId, durationMs: effective, result: "denied", reason: "approval_cooldown", errorCode: ALErrorCode.policyDenied.rawValue)
            throw ALError(.policyDenied, "원음 승인 요청이 최근에 만료되었거나 거절되어 잠시 다시 요청할 수 없습니다. \(cd.remainingSeconds(now: now))초 뒤에 다시 시도하세요.", details: ["reason": "approval_cooldown", "retry_after_seconds": cd.remainingSeconds(now: now), "cooldown_until": alISO8601(cd.until), "previous_reason": cd.previousReason, "retryable": true])

        case .pendingBusy(let existing):
            audit.log(event: "request", tool: "get_audio", recipient: recipient, requestId: requestId, durationMs: effective, result: "pending", reason: "another_request_pending", errorCode: ALErrorCode.approvalPending.rawValue)
            throw ALError(.approvalPending, "다른 원음 승인 요청이 이미 대기 중입니다. 사용자가 그 승인 창을 처리한 뒤 다시 시도하세요.", details: ["approval_id": existing.id, "expires_at": alISO8601(existing.expiresAt), "remaining_seconds": existing.remainingSeconds(), "reason": "another_request_pending"])

        case .pending(let p):
            audit.log(event: "request", tool: "get_audio", recipient: recipient, requestId: requestId, durationMs: effective, result: "pending", reason: "approval_required", errorCode: ALErrorCode.approvalPending.rawValue)
            throw ALError(.approvalPending, "원음 전송에는 사용자의 1회 승인이 필요합니다. Auditory Link 메뉴 막대의 승인 창에서 '한 번 허용'을 누른 뒤 30초 안에 같은 요청을 다시 보내세요.", details: ["approval_id": p.id, "expires_at": alISO8601(p.expiresAt), "remaining_seconds": p.remainingSeconds(), "reason": "approval_required", "retry_after_approval": true])

        case .granted(let approvalId):
            // Re-check permission and range validity right before sending.
            let freshRecord: RangeRecord
            do {
                freshRecord = try engine.validateRange(sessionId: sessionId, rangeId: rangeId, recipient: recipient)
            } catch let error as ALError {
                audit.log(event: "request", tool: "get_audio", recipient: recipient, requestId: requestId, durationMs: effective, result: "denied", reason: "stale_range_after_approval", errorCode: error.code.rawValue)
                throw error
            }
            guard let data = engine.readAudio(record: freshRecord, durationMs: effective) else {
                audit.log(event: "request", tool: "get_audio", recipient: recipient, requestId: requestId, durationMs: effective, result: "denied", reason: "range_unavailable", errorCode: ALErrorCode.staleRange.rawValue)
                throw ALError(.staleRange, "승인 후 전송 직전에 구간이 만료되었습니다. 새로 측정하세요.", details: ["reason": "range_unavailable"])
            }
            let wav = WAVEncoder.encode16(left: data.left, right: data.right)
            let digest = SHA256.hash(data: wav).map { String(format: "%02x", $0) }.joined()
            audit.log(event: "request", tool: "get_audio", recipient: recipient, requestId: requestId, durationMs: effective, result: "allowed", reason: "approval_granted")
            let obj: [String: Any] = [
                "version": ALVersion,
                "request_id": requestId,
                "session_id": sessionId,
                "range_id": rangeId,
                "pass_id": freshRecord.passId,
                "snapshot_id": freshRecord.snapshotId,
                "approval_id": approvalId,
                "recipient": recipient,
                "format": "wav_pcm_s16le",
                "mime_type": "audio/wav",
                "sample_rate_hz": ALSampleRate,
                "channels": ["L", "R"],
                "bit_depth": 16,
                "frames": data.left.count,
                "duration_ms": effective,
                "requested_ms": requested,
                "truncated": truncated,
                "range_duration_ms": freshRecord.durationMs,
                "time_base": "range_start",
                "wav_bytes": wav.count,
                "sha256": digest,
                "audio_base64": wav.base64EncodedString()
            ]
            return (200, obj)
        }
    }

    private func handleSpectrogram(_ req: HTTPRequest, requestId: String, recipient: String) throws -> [String: Any] {
        let body = try parseBody(req.body)
        guard let sessionId = body["session_id"] as? String, !sessionId.isEmpty else {
            throw ALError(.badRequest, "session_id가 필요합니다.")
        }
        guard let rangeId = body["range_id"] as? String, !rangeId.isEmpty else {
            throw ALError(.badRequest, "range_id가 필요합니다. 먼저 measure_range를 호출하세요.")
        }
        let record: RangeRecord
        do {
            record = try engine.validateRange(sessionId: sessionId, rangeId: rangeId, recipient: recipient)
        } catch let error as ALError {
            audit.log(event: "request", tool: "get_spectrogram", recipient: recipient, requestId: requestId, result: "error", reason: "stale_range", errorCode: error.code.rawValue)
            throw error
        }
        guard let data = engine.readRange(record: record) else {
            throw ALError(.staleRange, "구간 오디오가 더 이상 버퍼에 없습니다. 새로 측정하세요.", details: ["reason": "range_unavailable"])
        }
        let png = SpectrogramRenderer.renderPNG(left: data.left, right: data.right)
        guard !png.isEmpty else {
            audit.log(event: "request", tool: "get_spectrogram", recipient: recipient, requestId: requestId, result: "error", reason: "render_failed", errorCode: ALErrorCode.internalError.rawValue)
            throw ALError(.internalError, "스펙트로그램 PNG 생성에 실패했습니다.")
        }
        audit.log(event: "request", tool: "get_spectrogram", recipient: recipient, requestId: requestId, durationMs: record.durationMs, result: "ok")
        return [
            "version": ALVersion,
            "request_id": requestId,
            "session_id": sessionId,
            "range_id": rangeId,
            "pass_id": record.passId,
            "snapshot_id": record.snapshotId,
            "mime_type": "image/png",
            "format": "png",
            "width": SpectrogramRenderer.width,
            "height": SpectrogramRenderer.height,
            "bytes": png.count,
            "duration_ms": record.durationMs,
            "freq_axis": ["scale": "log", "min_hz": SpectrogramRenderer.minHz, "max_hz": SpectrogramRenderer.maxHz],
            "time_axis": ["unit": "s", "duration_ms": record.durationMs],
            "db_range": [SpectrogramRenderer.minDb, SpectrogramRenderer.maxDb],
            "channel_mode": "mono_mix_0.5L+0.5R",
            "requires_approval": false,
            "note": "원음이 아닌 파생 시각화입니다. 측정값과 같은 공유 범위로 전달됩니다.",
            "image_base64": png.base64EncodedString()
        ]
    }

    private func handleAnalyze(_ req: HTTPRequest, requestId: String, recipient: String) throws -> [String: Any] {
        let body = try parseBody(req.body)
        guard let sessionId = body["session_id"] as? String, !sessionId.isEmpty else {
            throw ALError(.badRequest, "session_id가 필요합니다.")
        }
        guard let rangeId = body["range_id"] as? String, !rangeId.isEmpty else {
            throw ALError(.badRequest, "range_id가 필요합니다. 먼저 measure_range를 호출하세요.")
        }
        var targetProfile: MixAnalyzer.GenreTargetProfile? = nil
        if let rawGenre = body["target_genre"], !(rawGenre is NSNull) {
            guard let genre = rawGenre as? String, !genre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ALError(.badRequest, "target_genre는 비어 있지 않은 문자열이어야 합니다.", details: ["supported_genres": MixAnalyzer.targetProfileIds])
            }
            guard let profile = MixAnalyzer.resolveTargetProfile(genre) else {
                throw ALError(.badRequest, "지원하지 않는 target_genre입니다: \(genre)", details: ["target_genre": genre, "supported_genres": MixAnalyzer.targetProfileIds])
            }
            targetProfile = profile
        }
        let refArgs = try parseReferenceArguments(body)
        let sectionContext = try resolveSectionContext(body)
        let record: RangeRecord
        do {
            record = try engine.validateRange(sessionId: sessionId, rangeId: rangeId, recipient: recipient)
        } catch let error as ALError {
            audit.log(event: "request", tool: "analyze_range", recipient: recipient, requestId: requestId, result: "error", reason: "stale_range", errorCode: error.code.rawValue)
            throw error
        }
        guard let data = engine.readRange(record: record) else {
            throw ALError(.staleRange, "구간 오디오가 더 이상 버퍼에 없습니다. 새로 측정하세요.", details: ["reason": "range_unavailable"])
        }
        let analysis = MixAnalyzer.analyze(left: data.left, right: data.right, sampleRate: ALSampleRate, durationMs: record.durationMs, targetGenre: targetProfile?.id, sectionType: sectionContext.type)
        var obj: [String: Any] = [
            "version": ALVersion,
            "request_id": requestId,
            "session_id": sessionId,
            "range_id": rangeId,
            "pass_id": record.passId,
            "snapshot_id": record.snapshotId
        ]
        for (key, value) in analysis { obj[key] = value }
        if let resolved = resolveReference(refArgs) {
            do {
                let ref = try loadReferenceAnalysis(resolved.selection, source: resolved.source)
                let refComp = MixAnalyzer.referenceComparison(mix: analysis, reference: ref.analysis, referenceInfo: ref.info)
                obj["reference_comparison"] = refComp
                if let refSummary = refComp["summary"] as? String, let base = obj["summary"] as? String {
                    obj["summary"] = base + " · " + refSummary
                }
            } catch let error as ALError {
                audit.log(event: "request", tool: "analyze_range", recipient: recipient, requestId: requestId, result: "error", reason: "reference_error", errorCode: error.code.rawValue)
                throw error
            }
        }
        setLastAnalysis(obj)
        let snap = makeSnapshot(from: obj, targetProfile: targetProfile, label: (body["label"] as? String).flatMap { $0.isEmpty ? nil : $0 }, section: sectionContext.name, sectionType: sectionContext.type, rangeId: rangeId, durationMs: record.durationMs)
        if boolValue(body["save_snapshot"]) {
            let saved = history.appendWithPrevious(snap)
            if boolValue(body["compare_to_history"]) {
                obj["vs_previous_snapshot"] = MixHistory.delta(previous: saved.previous, current: snap)
            }
            obj["saved_snapshot"] = snap.jsonObject
            obj["history_count"] = saved.count
        } else if boolValue(body["compare_to_history"]) {
            obj["vs_previous_snapshot"] = MixHistory.delta(previous: history.latest(), current: snap)
        }
        audit.log(event: "request", tool: "analyze_range", recipient: recipient, requestId: requestId, durationMs: record.durationMs, result: "ok")
        return obj
    }

    private func handleCompare(_ req: HTTPRequest, requestId: String, recipient: String) throws -> [String: Any] {
        let body = try parseBody(req.body)
        guard let sessionId = body["session_id"] as? String, !sessionId.isEmpty else {
            throw ALError(.badRequest, "session_id가 필요합니다.")
        }
        guard let rangeA = body["range_id_a"] as? String, !rangeA.isEmpty else {
            throw ALError(.badRequest, "range_id_a가 필요합니다. 먼저 measure_range로 구간 A(기준)를 만드세요.")
        }
        guard let rangeB = body["range_id_b"] as? String, !rangeB.isEmpty else {
            throw ALError(.badRequest, "range_id_b가 필요합니다. 먼저 measure_range로 구간 B(비교 대상)를 만드세요.")
        }
        var targetProfile: MixAnalyzer.GenreTargetProfile? = nil
        if let rawGenre = body["target_genre"], !(rawGenre is NSNull) {
            guard let genre = rawGenre as? String, !genre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ALError(.badRequest, "target_genre는 비어 있지 않은 문자열이어야 합니다.", details: ["supported_genres": MixAnalyzer.targetProfileIds])
            }
            guard let profile = MixAnalyzer.resolveTargetProfile(genre) else {
                throw ALError(.badRequest, "지원하지 않는 target_genre입니다: \(genre)", details: ["target_genre": genre, "supported_genres": MixAnalyzer.targetProfileIds])
            }
            targetProfile = profile
        }
        let refArgs = try parseReferenceArguments(body)
        let recA: RangeRecord
        let recB: RangeRecord
        do {
            recA = try engine.validateRange(sessionId: sessionId, rangeId: rangeA, recipient: recipient)
            recB = try engine.validateRange(sessionId: sessionId, rangeId: rangeB, recipient: recipient)
        } catch let error as ALError {
            audit.log(event: "request", tool: "compare_ranges", recipient: recipient, requestId: requestId, result: "error", reason: "stale_range", errorCode: error.code.rawValue)
            throw error
        }
        guard let dataA = engine.readRange(record: recA) else {
            throw ALError(.staleRange, "구간 A 오디오가 더 이상 버퍼에 없습니다. 새로 측정하세요.", details: ["reason": "range_unavailable", "range_id_a": rangeA])
        }
        guard let dataB = engine.readRange(record: recB) else {
            throw ALError(.staleRange, "구간 B 오디오가 더 이상 버퍼에 없습니다. 새로 측정하세요.", details: ["reason": "range_unavailable", "range_id_b": rangeB])
        }
        let analysisA = MixAnalyzer.analyze(left: dataA.left, right: dataA.right, sampleRate: ALSampleRate, durationMs: recA.durationMs)
        let analysisB = MixAnalyzer.analyze(left: dataB.left, right: dataB.right, sampleRate: ALSampleRate, durationMs: recB.durationMs)
        let comparison = MixAnalyzer.compare(a: analysisA, b: analysisB, targetGenre: targetProfile?.id)
        var obj: [String: Any] = [
            "version": ALVersion,
            "request_id": requestId,
            "session_id": sessionId,
            "requires_approval": false,
            "range_a": [
                "range_id": rangeA,
                "duration_ms": recA.durationMs,
                "pass_id": recA.passId,
                "snapshot_id": recA.snapshotId
            ] as [String: Any],
            "range_b": [
                "range_id": rangeB,
                "duration_ms": recB.durationMs,
                "pass_id": recB.passId,
                "snapshot_id": recB.snapshotId
            ] as [String: Any],
            "note": "A=기준(reference), B=비교 대상(candidate). 모든 delta는 B − A입니다. 파생 측정이라 원음 승인이 필요 없습니다. body에 선택 target_genre를 주면 target_convergence{genre, distance_a, distance_b, delta_distance, converged, improved_metrics, regressed_metrics, summary}가 추가됩니다. body에 reference_path(reference_start_sec·reference_end_sec) 또는 기본 레퍼런스가 있으면 B의 reference_comparison과 A→B reference_convergence가 추가됩니다."
        ]
        for (key, value) in comparison { obj[key] = value }
        if let resolved = resolveReference(refArgs) {
            do {
                let ref = try loadReferenceAnalysis(resolved.selection, source: resolved.source)
                let refComp = MixAnalyzer.referenceComparison(mix: analysisB, reference: ref.analysis, referenceInfo: ref.info)
                let refConv = MixAnalyzer.referenceConvergence(a: analysisA, b: analysisB, reference: ref.analysis, referenceInfo: ref.info)
                obj["reference_comparison"] = refComp
                obj["reference_convergence"] = refConv
                if let base = obj["summary"] as? String {
                    var extra = base
                    if let s = refComp["summary"] as? String { extra += " · " + s }
                    if let c = refConv["summary"] as? String { extra += " · " + c }
                    obj["summary"] = extra
                }
            } catch let error as ALError {
                audit.log(event: "request", tool: "compare_ranges", recipient: recipient, requestId: requestId, result: "error", reason: "reference_error", errorCode: error.code.rawValue)
                throw error
            }
        }
        var bForSnapshot = analysisB
        if let rc = obj["reference_comparison"] { bForSnapshot["reference_comparison"] = rc }
        let snap = makeSnapshot(from: bForSnapshot, targetProfile: targetProfile, label: (body["label"] as? String).flatMap { $0.isEmpty ? nil : $0 }, section: nil, sectionType: nil, rangeId: rangeB, durationMs: recB.durationMs)
        if boolValue(body["save_snapshot"]) {
            let saved = history.appendWithPrevious(snap)
            if boolValue(body["compare_to_history"]) {
                obj["vs_previous_snapshot"] = MixHistory.delta(previous: saved.previous, current: snap)
            }
            obj["saved_snapshot"] = snap.jsonObject
            obj["history_count"] = saved.count
        } else if boolValue(body["compare_to_history"]) {
            obj["vs_previous_snapshot"] = MixHistory.delta(previous: history.latest(), current: snap)
        }
        audit.log(event: "request", tool: "compare_ranges", recipient: recipient, requestId: requestId, durationMs: recA.durationMs, result: "ok")
        return obj
    }

    // MARK: - History & report (v0.13)

    private func boolValue(_ any: Any?) -> Bool {
        if any == nil || any is NSNull { return false }
        if let b = any as? Bool { return b }
        if let n = any as? NSNumber { return n.boolValue }
        return false
    }

    private func setLastAnalysis(_ analysis: [String: Any]) {
        analysisLock.lock()
        _lastAnalysis = analysis
        analysisLock.unlock()
    }

    private func lastAnalysis() -> [String: Any]? {
        analysisLock.lock()
        defer { analysisLock.unlock() }
        return _lastAnalysis
    }

    private func dawProjectName() -> String? {
        let eval = dawManager.evaluate()
        return eval.session?.projectName
    }

    private struct SectionContext {
        var name: String?
        var type: String?
    }

    /// v0.13: explicit `section_type` argument wins; otherwise infer from the DAW marker at the
    /// playhead (or the first recognizable marker name). Invalid explicit values are BAD_REQUEST.
    private func resolveSectionContext(_ body: [String: Any]) throws -> SectionContext {
        if let raw = body["section_type"], !(raw is NSNull) {
            guard let s = raw as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ALError(.badRequest, "section_type은 비어 있지 않은 문자열이어야 합니다.", details: ["supported_section_types": MixAnalyzer.sectionTypes])
            }
            guard let resolved = MixAnalyzer.resolveSectionType(s) else {
                throw ALError(.badRequest, "지원하지 않는 section_type입니다: \(s)", details: ["section_type": s, "supported_section_types": MixAnalyzer.sectionTypes])
            }
            return SectionContext(name: s, type: resolved)
        }
        if let inferred = inferSectionTypeFromDAW() {
            return SectionContext(name: inferred.name, type: inferred.type)
        }
        return SectionContext(name: nil, type: nil)
    }

    private func inferSectionTypeFromDAW() -> (name: String, type: String)? {
        guard let session = dawManager.evaluate().session else { return nil }
        let markers = session.markers.compactMap { m -> (DAWMarker, String)? in
            guard let t = MixAnalyzer.resolveSectionType(m.name) else { return nil }
            return (m, t)
        }
        guard !markers.isEmpty else { return nil }
        let sorted = markers.sorted { ($0.0.positionSeconds ?? 0) < ($1.0.positionSeconds ?? 0) }
        var chosen: (DAWMarker, String)? = nil
        if let ph = session.playhead?.seconds {
            for (i, item) in sorted.enumerated() {
                let start = item.0.positionSeconds ?? 0
                let end = item.0.endSeconds ?? (i + 1 < sorted.count ? (sorted[i + 1].0.positionSeconds ?? Double.greatestFiniteMagnitude) : Double.greatestFiniteMagnitude)
                if ph >= start && ph < end { chosen = item; break }
            }
            if chosen == nil { chosen = sorted.last { ($0.0.positionSeconds ?? 0) <= ph } }
        }
        if chosen == nil { chosen = sorted.first }
        guard let c = chosen else { return nil }
        return (name: c.0.name, type: c.1)
    }

    private func makeSnapshot(from analysis: [String: Any], targetProfile: MixAnalyzer.GenreTargetProfile?, label: String?, section: String?, sectionType: String?, rangeId: String?, durationMs: Int?) -> MixHistorySnapshot {
        var targetDistance: Double? = nil
        if let p = targetProfile {
            let d = MixAnalyzer.targetDistance(analysis: analysis, profile: p)
            if d.measuredCount > 0 { targetDistance = d.total }
        }
        let resolvedSectionType = sectionType ?? (analysis["section_type"] as? String)
        return MixHistory.snapshot(from: analysis, label: label, project: dawProjectName(), section: section, sectionType: resolvedSectionType, rangeId: rangeId, durationMs: durationMs, targetGenre: targetProfile?.id, targetDistance: targetDistance)
    }

    private func handleHistoryGet(requestId: String) throws -> [String: Any] {
        let list = history.all()
        return [
            "version": ALVersion,
            "request_id": requestId,
            "count": list.count,
            "max_snapshots": MixHistoryStore.maxSnapshots,
            "history": list.map { $0.jsonObject },
            "latest": list.last?.jsonObject ?? NSNull(),
            "note": "오디오는 저장하지 않는 경량 분석 스냅샷 타임라인입니다(history.json 0600, 최대 50개 롤링)."
        ]
    }

    private func handleHistorySnapshot(_ req: HTTPRequest, requestId: String, recipient: String) throws -> [String: Any] {
        let body = try parseBody(req.body)
        guard let sessionId = body["session_id"] as? String, !sessionId.isEmpty else {
            throw ALError(.badRequest, "session_id가 필요합니다.")
        }
        guard let rangeId = body["range_id"] as? String, !rangeId.isEmpty else {
            throw ALError(.badRequest, "range_id가 필요합니다. 먼저 measure_range를 호출하세요.")
        }
        var targetProfile: MixAnalyzer.GenreTargetProfile? = nil
        if let rawGenre = body["target_genre"], !(rawGenre is NSNull) {
            guard let genre = rawGenre as? String, !genre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ALError(.badRequest, "target_genre는 비어 있지 않은 문자열이어야 합니다.", details: ["supported_genres": MixAnalyzer.targetProfileIds])
            }
            guard let profile = MixAnalyzer.resolveTargetProfile(genre) else {
                throw ALError(.badRequest, "지원하지 않는 target_genre입니다: \(genre)", details: ["target_genre": genre, "supported_genres": MixAnalyzer.targetProfileIds])
            }
            targetProfile = profile
        }
        let refArgs = try parseReferenceArguments(body)
        let sectionContext = try resolveSectionContext(body)
        let record: RangeRecord
        do {
            record = try engine.validateRange(sessionId: sessionId, rangeId: rangeId, recipient: recipient)
        } catch let error as ALError {
            audit.log(event: "request", tool: "history_snapshot", recipient: recipient, requestId: requestId, result: "error", reason: "stale_range", errorCode: error.code.rawValue)
            throw error
        }
        guard let data = engine.readRange(record: record) else {
            throw ALError(.staleRange, "구간 오디오가 더 이상 버퍼에 없습니다. 새로 측정하세요.", details: ["reason": "range_unavailable"])
        }
        let analysis = MixAnalyzer.analyze(left: data.left, right: data.right, sampleRate: ALSampleRate, durationMs: record.durationMs, targetGenre: targetProfile?.id, sectionType: sectionContext.type)
        var obj: [String: Any] = [:]
        for (key, value) in analysis { obj[key] = value }
        if let resolved = resolveReference(refArgs) {
            let ref = try loadReferenceAnalysis(resolved.selection, source: resolved.source)
            obj["reference_comparison"] = MixAnalyzer.referenceComparison(mix: analysis, reference: ref.analysis, referenceInfo: ref.info)
        }
        let label = (body["label"] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        let snap = makeSnapshot(from: obj, targetProfile: targetProfile, label: label, section: sectionContext.name, sectionType: sectionContext.type, rangeId: rangeId, durationMs: record.durationMs)
        let saved = history.appendWithPrevious(snap)
        setLastAnalysis(obj)
        audit.log(event: "request", tool: "history_snapshot", recipient: recipient, requestId: requestId, durationMs: record.durationMs, result: "ok")
        return [
            "version": ALVersion,
            "request_id": requestId,
            "snapshot": snap.jsonObject,
            "count": saved.count,
            "max_snapshots": MixHistoryStore.maxSnapshots,
            "latest": snap.jsonObject,
            "vs_previous_snapshot": MixHistory.delta(previous: saved.previous, current: snap)
        ]
    }

    private func handleHistoryDelete(requestId: String, recipient: String) -> [String: Any] {
        let removed = history.clear()
        audit.log(event: "request", tool: "history_delete", recipient: recipient, requestId: requestId, result: "ok", reason: "cleared")
        return [
            "version": ALVersion,
            "request_id": requestId,
            "deleted": removed,
            "count": 0,
            "history": [Any]()
        ]
    }

    private func handleReport(requestId: String, recipient: String) throws -> [String: Any] {
        let analysis = lastAnalysis()
        let list = history.all()
        let project = dawProjectName()
        let now = Date()
        let md = MixReportExporter.markdown(analysis: analysis, history: list, reference: defaultReference, project: project, generatedAt: now)
        audit.log(event: "request", tool: "report", recipient: recipient, requestId: requestId, result: "ok")
        return [
            "version": ALVersion,
            "request_id": requestId,
            "format": "markdown",
            "report_markdown": md,
            "generated_at": alISO8601(now),
            "has_analysis": analysis != nil,
            "snapshot_count": list.count,
            "latest_snapshot": list.last?.jsonObject ?? NSNull(),
            "project": project ?? NSNull()
        ]
    }

    // MARK: - Reference (v0.12)

    private struct ReferenceArgs {
        var path: String?
        var startSec: Double?
        var endSec: Double?
    }

    private func parseReferenceArguments(_ body: [String: Any]) throws -> ReferenceArgs {
        var args = ReferenceArgs(path: nil, startSec: nil, endSec: nil)
        if let rawPath = body["reference_path"], !(rawPath is NSNull) {
            guard let s = rawPath as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ALError(.badRequest, "reference_path는 비어 있지 않은 문자열(로컬 오디오 파일 경로)이어야 합니다.")
            }
            args.path = s
        }
        for key in ["reference_start_sec", "reference_end_sec"] {
            guard let raw = body[key], !(raw is NSNull) else { continue }
            if raw is Bool {
                throw ALError(.badRequest, "\(key)는 숫자(초)여야 합니다.")
            }
            guard let v = doubleValue(raw), v.isFinite else {
                throw ALError(.badRequest, "\(key)는 숫자(초)여야 합니다.")
            }
            if key == "reference_start_sec" { args.startSec = v } else { args.endSec = v }
        }
        if let s = args.startSec, s < 0 {
            throw ALError(.badRequest, "reference_start_sec는 0 이상이어야 합니다.", details: ["reference_start_sec": s])
        }
        if let s = args.startSec, let e = args.endSec, e <= s {
            throw ALError(.badRequest, "reference_end_sec는 reference_start_sec보다 커야 합니다.", details: ["reference_start_sec": s, "reference_end_sec": e])
        }
        if (args.startSec != nil || args.endSec != nil) && args.path == nil && defaultReference == nil {
            throw ALError(.badRequest, "reference_start_sec/reference_end_sec를 쓰려면 reference_path(또는 메인 창의 기본 레퍼런스)가 필요합니다.")
        }
        return args
    }

    private func resolveReference(_ args: ReferenceArgs) -> (selection: ReferenceSelection, source: String)? {
        if let path = args.path {
            return (ReferenceSelection(path: path, startSec: args.startSec, endSec: args.endSec), "argument")
        }
        if let def = defaultReference {
            return (ReferenceSelection(path: def.path, startSec: args.startSec ?? def.startSec, endSec: args.endSec ?? def.endSec), "default")
        }
        return nil
    }

    private func loadReferenceAnalysis(_ selection: ReferenceSelection, source: String) throws -> (analysis: [String: Any], info: [String: Any]) {
        do {
            let loaded = try AudioFileLoader.load(path: selection.path, startSec: selection.startSec, endSec: selection.endSec)
            let durationMs = loaded.durationMs
            let analysis = MixAnalyzer.analyze(left: loaded.left, right: loaded.right, sampleRate: ALSampleRate, durationMs: durationMs)
            let flags = analysis["flags"] as? [String] ?? []
            if flags.contains("silent_range") {
                throw AudioReferenceError.empty("레퍼런스 구간이 무음입니다.")
            }
            let url = URL(fileURLWithPath: selection.path)
            let info: [String: Any] = [
                "file_name": url.lastPathComponent,
                "extension": url.pathExtension.lowercased(),
                "source": source,
                "start_sec": alRound(loaded.startSec, 3),
                "end_sec": alRound(loaded.endSec, 3),
                "duration_ms": durationMs,
                "frame_count": loaded.frameCount,
                "sample_rate_hz": ALSampleRate,
                "source_sample_rate_hz": alRound(loaded.sourceSampleRate, 1),
                "source_channels": loaded.sourceChannels,
                "resampled": loaded.resampled,
                "truncated_to_max_seconds": loaded.truncatedToMaxSeconds,
                "file_duration_sec": alRound(loaded.fileDurationSec, 3),
                "file_size_bytes": loaded.fileSizeBytes,
                "requires_approval": false
            ]
            return (analysis, info)
        } catch let e as AudioReferenceError {
            throw mapReferenceError(e)
        }
    }

    private func mapReferenceError(_ e: AudioReferenceError) -> ALError {
        switch e {
        case .notFound: return ALError(.notFound, e.message, details: ["reason": e.code])
        case .unsupportedFormat, .decodeFailed: return ALError(.unsupported, e.message, details: ["reason": e.code])
        case .tooLarge: return ALError(.tooLarge, e.message, details: ["reason": e.code])
        case .invalidRange, .empty: return ALError(.badRequest, e.message, details: ["reason": e.code])
        }
    }

    private func handleReference(_ req: HTTPRequest, requestId: String, recipient: String) throws -> [String: Any] {
        let body = try parseBody(req.body)
        if let clear = body["clear"] as? Bool, clear {
            clearDefaultReference()
            audit.log(event: "request", tool: "set_reference", recipient: recipient, requestId: requestId, result: "ok", reason: "cleared")
            return [
                "version": ALVersion,
                "request_id": requestId,
                "cleared": true,
                "active_default": NSNull()
            ]
        }
        guard let rawPath = body["path"], let path = rawPath as? String, !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ALError(.badRequest, "path(로컬 오디오 파일 경로) 또는 clear:true가 필요합니다.")
        }
        var startSec: Double? = nil
        var endSec: Double? = nil
        if let raw = body["start_sec"], !(raw is NSNull) {
            guard let v = doubleValue(raw), v.isFinite else { throw ALError(.badRequest, "start_sec는 숫자(초)여야 합니다.") }
            startSec = v
        }
        if let raw = body["end_sec"], !(raw is NSNull) {
            guard let v = doubleValue(raw), v.isFinite else { throw ALError(.badRequest, "end_sec는 숫자(초)여야 합니다.") }
            endSec = v
        }
        do {
            _ = try setDefaultReference(path: path, startSec: startSec, endSec: endSec)
        } catch let e as AudioReferenceError {
            audit.log(event: "request", tool: "set_reference", recipient: recipient, requestId: requestId, result: "error", reason: "reference_error", errorCode: mapReferenceError(e).code.rawValue)
            throw mapReferenceError(e)
        }
        audit.log(event: "request", tool: "set_reference", recipient: recipient, requestId: requestId, result: "ok")
        return [
            "version": ALVersion,
            "request_id": requestId,
            "set": true,
            "active_default": defaultReferenceJSON()
        ]
    }

    private func handleStop(requestId: String, recipient: String) -> [String: Any] {
        stopAndClear()
        audit.log(event: "request", tool: "stop_and_clear", recipient: recipient, requestId: requestId, result: "ok", reason: "stopped_and_cleared")
        return [
            "version": ALVersion,
            "request_id": requestId,
            "stopped": true,
            "cleared": true,
            "state": CaptureState.stopped.rawValue,
            "message": "수집을 중지하고 버퍼·구간·대기 중인 승인 요청을 지웠습니다. 수집을 다시 시작하려면 사용자가 메뉴 막대에서 '수집 재개'를 눌러야 합니다."
        ]
    }

    private func handleConsentRespond(_ req: HTTPRequest, requestId: String) throws -> HTTPResponse {
        let key = req.headers["x-auditorylink-consent-key"] ?? ""
        guard alConstantTimeEquals(key, consentKey) else {
            return errorResponse(ALError(.policyDenied, "승인 처리는 Auditory Link 앱 UI에서만 할 수 있습니다."), requestId: requestId)
        }
        let body = try parseBody(req.body)
        guard let approvalId = body["approval_id"] as? String, !approvalId.isEmpty else {
            throw ALError(.badRequest, "approval_id가 필요합니다.")
        }
        guard let decisionStr = body["decision"] as? String, let decision = ConsentDecision(rawValue: decisionStr) else {
            throw ALError(.badRequest, "decision은 \"allow\" 또는 \"deny\"여야 합니다.")
        }
        let result = resolveConsent(approvalId: approvalId, decision: decision)
        switch result {
        case .allowed(let id):
            return jsonResponse(200, ["resolved": "allowed", "approval_id": id], requestId)
        case .denied(let id, let reason):
            return jsonResponse(200, ["resolved": "denied", "approval_id": id, "reason": reason], requestId)
        case .expired(let id):
            return jsonResponse(200, ["resolved": "expired", "approval_id": id, "reason": "approval_expired"], requestId)
        case .unknown:
            throw ALError(.notFound, "대기 중인 승인 요청을 찾을 수 없습니다(이미 처리되었거나 만료됨).", details: ["approval_id": approvalId])
        }
    }
}
