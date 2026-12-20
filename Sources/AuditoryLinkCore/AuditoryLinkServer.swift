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
    public var recipients: RecipientRegistry
    public var includeConsentKeyInEndpoint: Bool
    /// Policy wall clock (approval TTL / cooldown). Injectable for tests.
    public let policyNow: () -> Date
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
                recipientRegistry: RecipientRegistry? = nil) throws {
        self.homeDirectory = homeDirectory
        try EndpointStore.ensureDirectory(homeDirectory)
        self.recipients = recipientRegistry ?? RecipientRegistry.load(home: homeDirectory)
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
            case ("POST", "/v1/measure"):
                return jsonResponse(200, try handleMeasure(req, requestId: requestId, recipient: recipient), requestId)
            case ("POST", "/v1/audio"):
                let (status, obj) = try handleAudio(req, requestId: requestId, recipient: recipient)
                return jsonResponse(status, obj, requestId)
            case ("POST", "/v1/spectrogram"):
                return jsonResponse(200, try handleSpectrogram(req, requestId: requestId, recipient: recipient), requestId)
            case ("POST", "/v1/stop"):
                return jsonResponse(200, handleStop(requestId: requestId, recipient: recipient), requestId)
            case ("POST", "/v1/consent/respond"):
                return try handleConsentRespond(req, requestId: requestId)
            default:
                let knownPaths = ["/v1/capabilities", "/v1/session", "/v1/measure", "/v1/audio", "/v1/spectrogram", "/v1/stop", "/v1/consent/respond"]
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
            "session_adapter": DAWSupport.capabilitiesJSON,
            "client": [
                "recipient": recipient,
                "registered": recipients.isRegistered(recipient),
                "require_registered": recipients.requireRegistered,
                "registered_aliases": recipients.registered,
                "config_error": recipients.configError ?? NSNull()
            ],
            "pending_approval": pendingObj
        ]
        return obj
    }

    private func sessionJSON(requestId: String) throws -> [String: Any] {
        let snap = engine.stateSnapshot()
        stateLock.lock()
        let source = currentSource
        let state = captureState
        stateLock.unlock()
        let tracks = DAWSupport.currentTracks()
        let transportObj: [String: Any] = [
            "state": snap.transport.rawValue,
            "playing": snap.transport == .playing,
            "pass_id": snap.passId,
            "pass_opened_at": snap.passOpenedAt.map { alISO8601($0) } ?? NSNull(),
            "last_audio_at": snap.lastAudioAt.map { alISO8601($0) } ?? NSNull()
        ]
        let trackObjects: [[String: Any]] = tracks.map { t in
            ["alias": t.alias, "type": t.type, "signal_available": t.signalAvailable]
        }
        let obj: [String: Any] = [
            "version": ALVersion,
            "request_id": requestId,
            "session_id": snap.sessionId,
            "snapshot_id": snap.snapshotId,
            "observed_at": alISO8601(Date()),
            "transport": transportObj,
            "tracks": trackObjects,
            "track_count": tracks.count,
            "source": sourceJSON(source),
            "capture_state": state.rawValue,
            "buffer": ["available_ms": snap.availableFrames / ALFramesPerMs, "max_duration_ms": ALMaxBufferSeconds * 1000],
            "session_adapter": DAWSupport.capabilitiesJSON,
            "notes": "DAW 세션 어댑터가 연결되지 않아 트랙 정보는 오디오 출력 기준 별칭만 제공합니다. 실제 트랙 이름과 파일 경로는 전달하지 않습니다."
        ]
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
