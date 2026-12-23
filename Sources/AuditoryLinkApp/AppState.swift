import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers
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
    // v0.12: live 8-band mini spectrum + stereo correlation meter, reference track, MCP client setup.
    @Published var bandShares: [Double] = [Double](repeating: 0, count: MixAnalyzer.bands.count)
    @Published var correlation: Double? = nil
    @Published var mixDiagnosticsLine: String? = nil
    @Published var referenceFileName: String? = nil
    @Published var referenceDetailText: String? = nil
    @Published var referenceLiveSummary: String? = nil
    @Published var referenceBandDeltas: [Double?] = []
    @Published var referenceError: String? = nil
    @Published var referenceLoading: Bool = false
    @Published var mcpClients: [MCPClientDescriptor] = []
    @Published var mcpSetupNotice: String? = nil
    @Published var mcpDoctorText: String? = nil
    // v0.13: mix history timeline + report
    @Published var historySnapshots: [MixHistorySnapshot] = []
    @Published var historyNotice: String? = nil
    private var referenceAnalysis: [String: Any]? = nil
    private var referenceInfo: [String: Any] = [:]

    let homeDirectory: URL
    var server: AuditoryLinkServer?
    // The local server owns the sole history store; UI and MCP share it.
    private var historyStore: MixHistoryStore? { server?.history }
    private var latestRecentAnalysis: [String: Any]? = nil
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
            refreshHistory()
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
        bandShares = [Double](repeating: 0, count: MixAnalyzer.bands.count)
        correlation = nil
        mixDiagnosticsLine = nil
        referenceLiveSummary = nil
        referenceBandDeltas = []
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
        // Reflect agent saves/clears even when capture is stopped or a meter job is busy.
        refreshHistory()
        guard let server = server, !meterInFlight else { return }
        meterInFlight = true
        meterTick += 1
        let wantLoudness = meterTick % 4 == 1 // LUFS over ≤10 s is heavier: refresh ~1×/s
        let engine = server.engine
        meterQueue.async { [weak self] in
            let windows = engine.meterWindows(maxCount: ALMaxMeasureWindows)
            let snap = engine.stateSnapshot()
            let loudness = wantLoudness ? engine.recentLoudness() : nil
            // v0.12: live 8-band mini spectrum + correlation (lightweight, ~1.5 s window).
            let mini = engine.recentMiniMeter(maxSeconds: 1.5)
            // v0.12: full recent analysis (~4 s) for the live reference comparison / diagnostics line.
            let analysis = wantLoudness ? engine.recentAnalysis(maxSeconds: 4.0) : nil
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.meterInFlight = false
                self.meterWindows = windows
                self.recentPeakDbfs = windows.compactMap { $0.maxPeakDbfs }.max()
                if let loudness = loudness {
                    self.recentLufs = loudness.integrated
                }
                if let mini = mini {
                    self.bandShares = mini.bandSharesPct
                    self.correlation = mini.correlation
                } else {
                    self.bandShares = [Double](repeating: 0, count: MixAnalyzer.bands.count)
                    self.correlation = nil
                }
                if let analysis = analysis {
                    self.applyRecentAnalysis(analysis)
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

    /// v0.12: updates the diagnostic line and the live reference comparison from a recent MixAnalyzer result.
    private func applyRecentAnalysis(_ analysis: [String: Any]) {
        latestRecentAnalysis = analysis
        var parts: [String] = []
        if let si = analysis["spectral_issues"] as? [String: Any], let codes = si["codes"] as? [String] {
            parts.append(codes.isEmpty ? "스펙트럴 문제 없음" : "스펙트럴: " + codes.joined(separator: ", "))
        }
        if let mc = analysis["mono_compatibility"] as? [String: Any], let rating = mc["rating"] as? String, rating != "unknown" {
            let loss = AppState.doubleValue(mc["fold_down_loss_db"])
            parts.append("모노 \(rating)" + (loss.map { String(format: " (%.2f dB)", $0) } ?? ""))
        }
        mixDiagnosticsLine = parts.isEmpty ? nil : parts.joined(separator: " · ")
        guard let ref = referenceAnalysis else { return }
        let cmp = MixAnalyzer.referenceComparison(mix: analysis, reference: ref, referenceInfo: referenceInfo)
        referenceLiveSummary = cmp["summary"] as? String
        let rows = cmp["bands_8"] as? [[String: Any]] ?? []
        referenceBandDeltas = rows.map { AppState.doubleValue($0["delta_db"]) }
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        if let n = any as? NSNumber { return n.doubleValue }
        if let d = any as? Double { return d }
        return nil
    }

    // MARK: - Reference track (v0.12)

    func chooseReferenceFile() {
        let panel = NSOpenPanel()
        panel.title = "레퍼런스 트랙 선택"
        panel.message = "비교할 레퍼런스 오디오 파일(WAV·AIFF·MP3·M4A)을 선택하세요. 파일은 로컬에서 분석만 되고 원음은 전송되지 않습니다."
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [UTType.audio, UTType.wav, UTType.aiff, UTType.mp3, UTType.mpeg4Audio]
        if panel.runModal() == .OK, let url = panel.url {
            loadReference(url: url)
        }
    }

    /// Loads and analyzes a local reference file (background queue), stores it as the server default
    /// reference (used by MCP analyze_range/compare_ranges when no reference_path is given).
    func loadReference(url: URL) {
        referenceError = nil
        referenceLoading = true
        let path = url.path
        let fileName = url.lastPathComponent
        meterQueue.async { [weak self] in
            guard let self = self else { return }
            do {
                let loaded = try AudioFileLoader.load(path: path, startSec: nil, endSec: nil)
                let durationMs = loaded.durationMs
                let refAnalysis = MixAnalyzer.analyze(left: loaded.left, right: loaded.right, sampleRate: ALSampleRate, durationMs: durationMs)
                let flags = refAnalysis["flags"] as? [String] ?? []
                if flags.contains("silent_range") {
                    throw AudioReferenceError.empty("레퍼런스 구간이 무음입니다.")
                }
                var setError: String? = nil
                do {
                    _ = try self.server?.setDefaultReference(path: path, startSec: nil, endSec: nil)
                } catch {
                    setError = "기본 레퍼런스로 등록하지 못했습니다: \(error)"
                }
                let lufs = AppState.doubleValue((refAnalysis["loudness"] as? [String: Any] ?? [:])["integrated_lufs"])
                let crest = AppState.doubleValue((refAnalysis["levels"] as? [String: Any] ?? [:])["crest_factor_db"])
                let info: [String: Any] = [
                    "file_name": fileName,
                    "source": "main_window",
                    "start_sec": alRound(loaded.startSec, 3),
                    "end_sec": alRound(loaded.endSec, 3),
                    "duration_ms": durationMs,
                    "frame_count": loaded.frameCount,
                    "source_sample_rate_hz": alRound(loaded.sourceSampleRate, 1),
                    "source_channels": loaded.sourceChannels,
                    "resampled": loaded.resampled,
                    "file_duration_sec": alRound(loaded.fileDurationSec, 3)
                ]
                var detail = String(format: "분석 %.1f초 구간(최대 30초) · ", Double(durationMs) / 1000.0)
                if let l = lufs { detail += String(format: "%.1f LUFS · ", l) }
                if let c = crest { detail += String(format: "crest %.1f dB · ", c) }
                detail += loaded.resampled ? String(format: "%.0f Hz → 48 kHz 리샘플", loaded.sourceSampleRate) : "48 kHz"
                DispatchQueue.main.async {
                    self.referenceAnalysis = refAnalysis
                    self.referenceInfo = info
                    self.referenceFileName = fileName
                    self.referenceDetailText = detail
                    self.referenceLoading = false
                    self.referenceError = setError
                    self.referenceLiveSummary = nil
                    self.referenceBandDeltas = []
                }
            } catch let e as AudioReferenceError {
                DispatchQueue.main.async {
                    self.referenceLoading = false
                    self.referenceError = e.message
                }
            } catch {
                DispatchQueue.main.async {
                    self.referenceLoading = false
                    self.referenceError = "레퍼런스를 읽지 못했습니다: \(error.localizedDescription)"
                }
            }
        }
    }

    func clearReference() {
        server?.clearDefaultReference()
        referenceAnalysis = nil
        referenceInfo = [:]
        referenceFileName = nil
        referenceDetailText = nil
        referenceLiveSummary = nil
        referenceBandDeltas = []
        referenceError = nil
    }

    // MARK: - MCP client setup (v0.12)

    private var mcpCommandPath: String {
        return MCPClientSetup.resolveCommandPath(bundleExecutableDirectory: Bundle.main.executableURL?.deletingLastPathComponent().path)
    }

    func refreshMCPClients() {
        mcpClients = MCPClientSetup.detect(home: FileManager.default.homeDirectoryForCurrentUser, commandPath: mcpCommandPath)
    }

    func applyMCPClient(_ id: String) {
        do {
            let result = try MCPClientSetup.apply(clientId: id, home: FileManager.default.homeDirectoryForCurrentUser, commandPath: mcpCommandPath)
            mcpSetupNotice = result.message
            refreshMCPClients()
        } catch {
            mcpSetupNotice = "MCP 설정 실패: \(error)"
        }
    }

    func copyMCPClientSnippet(_ id: String) {
        guard let text = MCPClientSetup.snippet(for: id, commandPath: mcpCommandPath) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        let name = mcpClients.first(where: { $0.id == id })?.name ?? id
        mcpSetupNotice = "\(name) 설정 스니펫을 클립보드에 복사했습니다"
    }

    func runMCPDoctor() {
        refreshDiagnostics()
        let endpointURL = EndpointStore.endpointURL(home: homeDirectory)
        let home = homeDirectory
        let recipient = recipientRegistry.registered.first ?? "doctor"
        mcpDoctorText = "진단 중…"
        meterQueue.async { [weak self] in
            let report = MCPDoctor.run(endpointURL: endpointURL, transport: URLSessionTransport(), homeDirectory: home, recipient: recipient)
            let text = report.plainText
            DispatchQueue.main.async {
                self?.mcpDoctorText = text
            }
        }
    }

    // MARK: - Mix history & report (v0.13)

    func refreshHistory() {
        let snapshots = historyStore?.all() ?? []
        if historySnapshots != snapshots { historySnapshots = snapshots }
    }

    private func currentAnalysisForReport() -> [String: Any]? {
        if let a = latestRecentAnalysis { return a }
        if let engine = server?.engine { return engine.recentAnalysis(maxSeconds: 4.0) }
        return nil
    }

    /// Saves a lightweight snapshot of the most recent analysis into the history timeline.
    func saveHistorySnapshot() {
        guard let store = historyStore, let analysis = currentAnalysisForReport() else {
            historyNotice = "분석할 오디오가 아직 없습니다. 재생 중에 다시 시도하세요."
            return
        }
        let snap = MixHistory.snapshot(from: analysis, project: dawContext?.projectName)
        store.append(snap)
        refreshHistory()
        historyNotice = "Take \(historySnapshots.count) 스냅샷 저장됨"
    }

    func clearHistory() {
        _ = historyStore?.clear()
        refreshHistory()
        historyNotice = "히스토리를 비웠습니다"
    }

    /// Delta between the latest snapshot and the one before it (nil-safe when only one or none).
    var historyDelta: [String: Any]? {
        let list = historySnapshots
        guard let last = list.last else { return nil }
        let prev: MixHistorySnapshot? = list.count >= 2 ? list[list.count - 2] : nil
        return MixHistory.delta(previous: prev, current: last)
    }

    var historyDeltaBadge: String? {
        guard let d = historyDelta, historySnapshots.count >= 2 else { return nil }
        return d["summary"] as? String
    }

    private func mixReportMarkdown() -> String {
        return MixReportExporter.markdown(analysis: currentAnalysisForReport(), history: historyStore?.all() ?? [], reference: server?.defaultReference, project: dawContext?.projectName)
    }

    func copyHistoryPrompt() {
        let text = MixReportExporter.comparisonPrompt(history: historyStore?.all() ?? [], project: dawContext?.projectName)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        historyNotice = "AI 비교 프롬프트를 복사했습니다"
    }

    func copyMixReport() {
        let text = mixReportMarkdown()
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        historyNotice = "믹스 진단 리포트를 복사했습니다"
    }

    func exportMixReport() {
        let panel = NSSavePanel()
        panel.title = "믹스 진단 리포트 내보내기"
        panel.nameFieldStringValue = "mix-report-\(Int(Date().timeIntervalSince1970)).md"
        panel.allowedContentTypes = [UTType.plainText]
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try mixReportMarkdown().write(to: url, atomically: true, encoding: .utf8)
                historyNotice = "리포트 저장: \(url.lastPathComponent)"
            } catch {
                historyNotice = "리포트 저장 실패: \(error.localizedDescription)"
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
