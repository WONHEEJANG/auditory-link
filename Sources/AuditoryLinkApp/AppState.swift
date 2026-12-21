import Foundation
import SwiftUI
import AppKit
import AuditoryLinkCore

/// UI-facing state: owns the local server, the capture engine (Core Audio tap or synthetic WAV feeder),
/// the level meter timer, and the one-time approval window.
struct DAWContext: Equatable {
    var connected: Bool
    var adapterName: String?
    var adapterId: String?
    var projectName: String?
    var tempoBpm: Double?
    var timeSignature: String?
    var keySignature: String?
    var markerCount: Int
    var trackCount: Int
    var tempoChangeCount: Int
    var timeSignatureChangeCount: Int
    var noteTrackCount: Int
    var summaryLine: String
    var markers: [DAWMarker]
    var copyText: String
}

final class AppState: ObservableObject {
    enum DisplayState: String {
        case starting
        case capturing
        case waitingPermission = "waiting_permission"
        case stopped
        case error
    }

    @Published var displayState: DisplayState = .starting
    @Published var stateDetail: String = "시작하는 중…"
    @Published var transport: String = "idle"
    @Published var sourceName: String = "시스템 전체 출력"
    @Published var sourceSampleRate: Int = ALSampleRate
    @Published var resampled: Bool = false
    @Published var bufferAvailableMs: Int = 0
    @Published var passId: String = "p0"
    @Published var sessionId: String = "s0"
    @Published var policyMode: SharingPolicyMode = .approvalRequired
    @Published var approval: PendingApproval? = nil
    @Published var meterWindows: [WindowMetrics] = []
    // v0.11 main window dashboard: recent peak + integrated LUFS (last ≤10 s).
    @Published var recentPeakDbfs: Double? = nil
    @Published var recentLufs: Double? = nil
    @Published var processChoices: [CoreAudioTapEngine.ProcessChoice] = []
    @Published var selectedProcessPID: Int32? = nil
    @Published var endpointText: String = ""
    @Published var lastError: String? = nil
    // v0.5: recipient registry state for the menu bar recipients editor.
    @Published var recipientRegistry: RecipientRegistry = RecipientRegistry()
    @Published var newRecipientAlias: String = ""
    @Published var recipientNotice: String? = nil
    // v0.7: menu bar diagnostics section (also copied to clipboard for support/doctor).
    @Published var diagnosticsLines: [String] = []
    @Published var diagnosticsCopied: Bool = false
    // v0.9: compact DAW context in the menu bar (project · BPM · time signature · key · markers).
    @Published var dawContext: DAWContext? = nil
    @Published var dawContextCopied: Bool = false
    @Published var showDawMarkers: Bool = false
    // v0.10: clicked marker row copies its segment text (e.g. "Verse1 (16~48박 · 12.6~37.9초)").
    @Published var markerCopiedIndex: Int? = nil
    @Published var markerCopiedText: String? = nil

    let homeDirectory: URL
    var server: AuditoryLinkServer?
    private let tapEngine = CoreAudioTapEngine()
    private var feeder: SyntheticFeeder?
    private var meterTimer: Timer?
    private var captureRetryTimer: Timer?
    private var consentWindow: ConsentWindowController?
    private var syntheticWAVURL: URL?
    private let meterQueue = DispatchQueue(label: "com.wonheejang.auditorylink.meter")
    private var meterInFlight = false
    private var meterTick = 0

    init() {
        self.homeDirectory = EndpointStore.defaultHomeDirectory()
        let env = ProcessInfo.processInfo.environment
        if let wav = env["AUDITORY_LINK_TEST_WAV"], !wav.isEmpty, FileManager.default.fileExists(atPath: wav) {
            syntheticWAVURL = URL(fileURLWithPath: wav)
        }
        consentWindow = ConsentWindowController(appState: self)

        tapEngine.onState = { [weak self] state in
            DispatchQueue.main.async { self?.handleTapState(state) }
        }
        tapEngine.onFrames = { [weak self] left, right in
            self?.server?.engine.ingest(left: left, right: right)
        }

        startServer()
        startCapture()
        startMeterTimer()
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.shutdown()
        }
    }

    /// v0.2: the menu bar icon reflects the live state — approval pending (hand), playing (waveform),
    /// no signal (waveform.path), permission needed / error (warning), stopped (slashed waveform).
    var menuBarSymbol: String {
        if approval != nil { return "hand.raised.fill" }
        switch displayState {
        case .capturing: return transport == "playing" ? "waveform" : "waveform.path"
        case .waitingPermission: return "exclamationmark.triangle"
        case .stopped: return "waveform.slash"
        case .starting: return "hourglass"
        case .error: return "exclamationmark.triangle"
        }
    }

    // MARK: - Server

    private func startServer() {
        do {
            let s = try AuditoryLinkServer(homeDirectory: homeDirectory)
            s.onApprovalNeeded = { [weak self] pending in
                DispatchQueue.main.async {
                    self?.approval = pending
                    self?.consentWindow?.show(pending)
                }
            }
            s.onApprovalResolved = { [weak self] _ in
                DispatchQueue.main.async {
                    self?.approval = nil
                    self?.consentWindow?.close()
                }
            }
            s.onStopRequested = { [weak self] in
                DispatchQueue.main.async { self?.handleStopRequestedFromServer() }
            }
            let port = try s.start()
            self.server = s
            endpointText = "127.0.0.1:\(port)"
            policyMode = s.policy.mode
            recipientRegistry = s.recipients
        } catch {
            displayState = .error
            stateDetail = "로컬 서버를 시작하지 못했습니다: \(error)"
            lastError = stateDetail
        }
    }

    // MARK: - Capture

    func startCapture() {
        guard let server = server else { return }
        if let wavURL = syntheticWAVURL {
            do {
                let f = try SyntheticFeeder(wavURL: wavURL, engine: server.engine)
                feeder = f
                let info = CaptureSourceInfo(kind: "test_wav", name: wavURL.lastPathComponent, processIdentifier: nil, sampleRateHz: ALSampleRate, sourceSampleRateHz: f.sourceSampleRate, resampled: f.sourceSampleRate != ALSampleRate, channels: ["L", "R"])
                let sid = server.beginSession(source: info)
                sourceName = "테스트 입력 · \(wavURL.lastPathComponent)"
                sourceSampleRate = f.sourceSampleRate
                resampled = f.sourceSampleRate != ALSampleRate
                displayState = .capturing
                stateDetail = "합성 테스트 입력(AUDITORY_LINK_TEST_WAV)으로 수집 중"
                sessionId = sid
                f.start()
                return
            } catch {
                lastError = "테스트 WAV를 읽지 못했습니다: \(error)"
            }
        }
        displayState = .starting
        stateDetail = "오디오 캡처를 준비하는 중… (권한 창이 뜨면 허용해 주세요)"
        let target: CoreAudioTapEngine.Target
        if let pid = selectedProcessPID {
            target = .process(pid: pid)
        } else {
            target = .systemOutput(excludeSelf: true)
        }
        tapEngine.start(target: target)
    }

    private func handleTapState(_ state: CoreAudioTapEngine.State) {
        guard let server = server else { return }
        switch state {
        case .starting:
            displayState = .starting
            stateDetail = "오디오 캡처를 준비하는 중… (권한 창이 뜨면 허용해 주세요)"
        case .running(let info):
            cancelCaptureRetry()
            let kind = selectedProcessPID == nil ? "system_output" : "process"
            let name: String
            if let pid = selectedProcessPID, let choice = processChoices.first(where: { $0.pid == pid }) {
                name = choice.name
            } else {
                name = "시스템 전체 출력"
            }
            let src = CaptureSourceInfo(kind: kind, name: name, processIdentifier: selectedProcessPID, sampleRateHz: ALSampleRate, sourceSampleRateHz: Int(info.sourceSampleRate.rounded()), resampled: info.resampled, channels: ["L", "R"])
            if server.engine.stateSnapshot().capturing {
                server.setCaptureState(.capturing, source: src)
            } else {
                let sid = server.beginSession(source: src)
                sessionId = sid
            }
            displayState = .capturing
            stateDetail = info.resampled ? "48 kHz로 리샘플 중 (원본 \(Int(info.sourceSampleRate.rounded())) Hz)" : "48 kHz 스테레오 수집 중"
            sourceName = name
            sourceSampleRate = Int(info.sourceSampleRate.rounded())
            resampled = info.resampled
        case .permissionRequired(let message):
            displayState = .waitingPermission
            stateDetail = message
            server.setCaptureState(.waitingPermission)
            scheduleCaptureRetry()
        case .failed(let message):
            displayState = .error
            stateDetail = message
            lastError = message
            server.setCaptureState(.error)
            scheduleCaptureRetry()
        case .stopped:
            if displayState != .error {
                displayState = .stopped
                stateDetail = "수집 중지됨"
            }
        }
    }

    func stopAndClear() {
        server?.stopAndClear()
    }

    private func handleStopRequestedFromServer() {
        cancelCaptureRetry()
        tapEngine.stop()
        feeder?.stop()
        approval = nil
        consentWindow?.close()
        displayState = .stopped
        stateDetail = "수집 중지 · 버퍼와 대기 중인 승인 요청을 지웠습니다"
        bufferAvailableMs = 0
        meterWindows = []
        recentPeakDbfs = nil
        recentLufs = nil
        passId = "p0"
        transport = "idle"
    }

    func resumeCapture() {
        startCapture()
    }

    func switchSource(pid: Int32?) {
        selectedProcessPID = pid
        if let pid = pid, let choice = processChoices.first(where: { $0.pid == pid }) {
            sourceName = choice.name
        } else {
            sourceName = "시스템 전체 출력"
        }
        approval = nil
        consentWindow?.close()
        tapEngine.stop()
        server?.engine.endAll()
        server?.policy.cancelAll()
        startCapture()
    }

    func refreshProcesses() {
        processChoices = CoreAudioTapEngine.listAudioProcesses(excludingSelf: true)
    }

    func checkPermission() {
        openPrivacySettings()
        cancelCaptureRetry()
        stateDetail = "시스템 설정에서 '화면 및 시스템 오디오 녹음'에 Auditory Link를 허용한 뒤 자동으로 다시 시도합니다…"
        // Always restart capture, including from .error/.stopped: the previous gate
        // (capturing/waitingPermission only) left an errored app stuck forever after
        // the user granted permission (2026-12-21 live repro).
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self = self else { return }
            self.tapEngine.stop()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.startCapture()
            }
        }
    }

    /// Permission grants take effect without an app restart, so keep retrying capture
    /// every few seconds while waiting/errored instead of requiring a manual restart.
    private func scheduleCaptureRetry() {
        guard captureRetryTimer == nil else { return }
        captureRetryTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            self.captureRetryTimer = nil
            guard self.displayState == .waitingPermission || self.displayState == .error else { return }
            self.tapEngine.stop()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.startCapture()
            }
        }
    }

    private func cancelCaptureRetry() {
        captureRetryTimer?.invalidate()
        captureRetryTimer = nil
    }

    private func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Policy / consent

    // MARK: - Recipient registry (v0.5)

    /// Re-reads the registry from disk/env and pushes it to the running server.
    func reloadRecipients(notice: String? = nil) {
        let loaded = RecipientRegistry.load(home: homeDirectory)
        server?.updateRecipients(loaded)
        recipientRegistry = loaded
        recipientNotice = notice
    }

    func saveRecipients(requireRegistered: Bool, aliases: [String]) {
        do {
            try RecipientRegistry.save(home: homeDirectory, registered: aliases, requireRegistered: requireRegistered)
        } catch {
            recipientNotice = "수신처 설정을 저장하지 못했습니다: \(error.localizedDescription)"
            return
        }
        reloadRecipients(notice: "수신처 설정을 저장했습니다")
    }

    func setRequireRegistered(_ on: Bool) {
        guard !recipientRegistry.environmentOverridden else { return }
        saveRecipients(requireRegistered: on, aliases: recipientRegistry.registered)
    }

    func addRecipientAlias() {
        guard !recipientRegistry.environmentOverridden else { return }
        let raw = newRecipientAlias.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        let alias = RecipientRegistry.normalize(raw)
        guard !alias.isEmpty, alias != "unknown-client" else {
            recipientNotice = "사용할 수 없는 별칭입니다: \(raw)"
            return
        }
        newRecipientAlias = ""
        if recipientRegistry.registered.contains(alias) { return }
        var aliases = recipientRegistry.registered
        aliases.append(alias)
        saveRecipients(requireRegistered: recipientRegistry.requireRegistered, aliases: aliases)
    }

    func removeRecipientAlias(_ alias: String) {
        guard !recipientRegistry.environmentOverridden else { return }
        let aliases = recipientRegistry.registered.filter { $0 != alias }
        saveRecipients(requireRegistered: recipientRegistry.requireRegistered, aliases: aliases)
    }

    func setMeasureOnly(_ measureOnly: Bool) {
        let mode: SharingPolicyMode = measureOnly ? .measureOnly : .approvalRequired
        policyMode = mode
        server?.setPolicyMode(mode)
        if measureOnly {
            approval = nil
            consentWindow?.close()
        }
    }

    func approvePending(_ approvalId: String) {
        _ = server?.resolveConsent(approvalId: approvalId, decision: .allow)
    }

    func denyPending(_ approvalId: String) {
        _ = server?.resolveConsent(approvalId: approvalId, decision: .deny)
    }

    // MARK: - Diagnostics (v0.7)

    /// Rebuilds the compact diagnostics shown in the menu bar (called when the menu opens).
    func refreshDiagnostics() {
        guard let server = server else {
            diagnosticsLines = ["로컬 서버가 시작되지 않았습니다: \(lastError ?? "원인 불명")"]
            return
        }
        var lines: [String] = []
        let stateLabel: String
        switch displayState {
        case .capturing: stateLabel = "capturing(수집 중)"
        case .waitingPermission: stateLabel = "waiting_permission(권한 필요)"
        case .stopped: stateLabel = "stopped(중지)"
        case .starting: stateLabel = "starting(준비 중)"
        case .error: stateLabel = "error(오류)"
        }
        lines.append("상태: \(stateLabel) · 48 kHz 2ch\(resampled ? " (리샘플)" : "")")
        lines.append("소스: \(sourceName)")
        lines.append("정책: \(policyMode == .measureOnly ? "measure_only(원음 차단)" : "approval_required(원음 1회 승인)")")
        let endpointURL = EndpointStore.endpointURL(home: homeDirectory)
        var endpointNote = "파일 없음"
        if let attrs = try? FileManager.default.attributesOfItem(atPath: endpointURL.path), let perms = attrs[.posixPermissions] as? NSNumber {
            endpointNote = String(format: "%04o", perms.intValue)
        }
        lines.append("엔드포인트: \(endpointText) · endpoint.json \(endpointNote)")
        let eval = server.dawManager.evaluate()
        if let session = eval.session, let probe = eval.activeProbe {
            var daw = "\(probe.name) (\(probe.id)) · \(session.projectName ?? "?")"
            if let key = session.keySignature { daw += " · key \(key)" }
            daw += " · \(session.tracks.count)트랙"
            let names = session.tracks.prefix(4).map { $0.name }.joined(separator: ", ")
            if !names.isEmpty { daw += " · \(names)\(session.tracks.count > 4 ? " …" : "")" }
            lines.append("DAW: \(daw)")
            var parts: [String] = []
            if let bpm = session.tempoBpm { parts.append(formatBpm(bpm)) }
            if let ts = session.timeSignature {
                var t = "\(ts.numerator)/\(ts.denominator)"
                if !session.timeSignatureChanges.isEmpty { t += " (+변화 \(session.timeSignatureChanges.count))" }
                parts.append(t)
            }
            if let key = session.keySignature { parts.append("key \(key)") }
            parts.append("마커 \(session.markers.count)")
            parts.append("트랙 \(session.tracks.count)")
            if let activity = session.trackActivity {
                let active = activity.filter { $0.noteCount > 0 }.count
                parts.append("노트 트랙 \(active)/\(activity.count)")
            }
            if session.tempoMap.count > 1 { parts.append("템포 변화 \(session.tempoMap.count)") }
            let summaryLine = parts.joined(separator: " · ")
            var copyLines: [String] = []
            copyLines.append("DAW: \(probe.name) (\(probe.id)) · \(session.projectName ?? "?")")
            copyLines.append("세션: \(summaryLine)")
            if !session.timeSignatureChanges.isEmpty {
                let items = session.timeSignatureChanges.map { c -> String in
                    var s = "\(c.numerator)/\(c.denominator) @ \(String(format: "%.4g", c.beat))박"
                    if let sec = c.timeSeconds { s += " (\(String(format: "%.2f", sec))s)" }
                    return s
                }
                copyLines.append("박자표 변화: " + items.joined(separator: ", "))
            }
            if !session.markers.isEmpty {
                copyLines.append("마커 \(session.markers.count)개:")
                for m in session.markers {
                    var t = "- \(m.name)"
                    if let b = m.positionBeats { t += " · \(String(format: "%.4g", b))박" }
                    if let s = m.positionSeconds { t += " · \(String(format: "%.2f", s))s" }
                    copyLines.append(t)
                }
            }
            if let activity = session.trackActivity, !activity.isEmpty {
                copyLines.append("트랙 노트 활동:")
                for a in activity where a.noteCount > 0 {
                    var t = "- \(a.trackName): 노트 \(a.noteCount)개"
                    if let f = a.firstNoteBeat, let l = a.lastNoteBeat { t += " · \(String(format: "%.2f", f))–\(String(format: "%.2f", l))박" }
                    copyLines.append(t)
                }
            }
            if let sections = session.markerSectionActivity, !sections.isEmpty {
                copyLines.append("마커 구간별 활성 트랙:")
                for s in sections {
                    let act = s.activeTracks.map { "\($0.trackName)(\($0.noteCount))" }.joined(separator: ", ")
                    copyLines.append("- \(s.markerName): \(act.isEmpty ? "없음" : act)")
                }
            }
            dawContext = DAWContext(
                connected: true,
                adapterName: probe.name,
                adapterId: probe.id,
                projectName: session.projectName,
                tempoBpm: session.tempoBpm,
                timeSignature: session.timeSignature.map { "\($0.numerator)/\($0.denominator)" },
                keySignature: session.keySignature,
                markerCount: session.markers.count,
                trackCount: session.tracks.count,
                tempoChangeCount: session.tempoMap.count,
                timeSignatureChangeCount: session.timeSignatureChanges.count,
                noteTrackCount: session.trackActivity?.filter { $0.noteCount > 0 }.count ?? 0,
                summaryLine: summaryLine,
                markers: session.markers,
                copyText: copyLines.joined(separator: "\n")
            )
        } else {
            let activeStates = eval.probes.map { "\($0.id)=\($0.state)" }.joined(separator: ", ")
            lines.append("DAW: 미연결 — 별칭(Main Mix)만 제공 · \(activeStates)")
            dawContext = DAWContext(
                connected: false, adapterName: nil, adapterId: nil, projectName: nil,
                tempoBpm: nil, timeSignature: nil, keySignature: nil, markerCount: 0, trackCount: 0,
                tempoChangeCount: 0, timeSignatureChangeCount: 0, noteTrackCount: 0,
                summaryLine: "DAW 미연결 · 오디오 출력 별칭(Main Mix)만 제공", markers: [], copyText: ""
            )
        }
        dawContextCopied = false
        markerCopiedIndex = nil
        markerCopiedText = nil
        lines.append("수신처: 등록 \(recipientRegistry.registered.count)개 · \(recipientRegistry.requireRegistered ? "등록만 허용" : "모든 별칭 허용")")
        if let pending = approval {
            lines.append("원음 승인 대기: \(pending.request.recipient) · \(pending.remainingSeconds())초 남음")
        }
        diagnosticsLines = lines
        diagnosticsCopied = false
    }

    func diagnoseAndCopy() {
        refreshDiagnostics()
        let report = "Auditory Link 진단 (v\(ALVersion))\n" + diagnosticsLines.map { "- " + $0 }.joined(separator: "\n") + "\n\n상세 점검: 터미널에서 `auditory-link-mcp --doctor`를 실행하세요."
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(report, forType: .string)
        diagnosticsCopied = true
    }

    /// v0.9: copies a compact DAW context (project, tempo, key, markers, track activity) for chat/AI handoff.
    func copyDawContext() {
        guard let ctx = dawContext, ctx.connected, !ctx.copyText.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(ctx.copyText, forType: .string)
        dawContextCopied = true
    }

    /// v0.10: copies a clicked marker's segment (this marker → next marker) to the clipboard and shows feedback.
    func copyMarkerSegment(at index: Int) {
        guard let ctx = dawContext, ctx.connected, index >= 0, index < ctx.markers.count else { return }
        guard let text = DAWMarkerSegmentFormatter.copyText(markers: ctx.markers, index: index) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        markerCopiedIndex = index
        markerCopiedText = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            guard let self = self else { return }
            if self.markerCopiedIndex == index {
                self.markerCopiedIndex = nil
                self.markerCopiedText = nil
            }
        }
    }

    private func formatBpm(_ bpm: Double) -> String {
        if bpm == bpm.rounded() { return String(format: "%.0f BPM", bpm) }
        return String(format: "%.2f BPM", bpm)
    }

    // MARK: - Meter timer

    private func startMeterTimer() {
        let timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.refreshMeter()
        }
        RunLoop.main.add(timer, forMode: .common)
        meterTimer = timer
    }

    private func refreshMeter() {
        guard let server = server, !meterInFlight else { return }
        meterInFlight = true
        meterTick += 1
        let wantLoudness = meterTick % 4 == 1 // LUFS over ≤10 s is heavier: refresh ~1×/s
        let engine = server.engine
        meterQueue.async { [weak self] in
            let windows = engine.meterWindows(maxCount: ALMaxMeasureWindows)
            let snap = engine.stateSnapshot()
            let loudness = wantLoudness ? engine.recentLoudness() : nil
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.meterInFlight = false
                self.meterWindows = windows
                self.recentPeakDbfs = windows.compactMap { $0.maxPeakDbfs }.max()
                if let loudness = loudness {
                    self.recentLufs = loudness.integrated
                }
                self.bufferAvailableMs = snap.availableFrames / ALFramesPerMs
                self.passId = snap.passId
                self.sessionId = snap.sessionId
                self.transport = snap.transport.rawValue
                if let pending = self.approval, Date() > pending.expiresAt {
                    _ = self.server?.resolveConsent(approvalId: pending.id, decision: .deny)
                }
            }
        }
    }

    private func shutdown() {
        cancelCaptureRetry()
        meterTimer?.invalidate()
        meterTimer = nil
        tapEngine.stop()
        feeder?.stop()
        server?.stop()
    }
}
