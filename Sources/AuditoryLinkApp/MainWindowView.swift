import SwiftUI
import AppKit
import UniformTypeIdentifiers
import AuditoryLinkCore

/// v0.12 main window: a real mixing cockpit — live capture state, level meter,
/// real-time 8-band mini spectrum + stereo correlation meter, recent LUFS,
/// reference-track drag & drop / file picker with live LUFS-matched comparison,
/// and one-click MCP client setup / diagnostics. The menu-bar extra keeps detailed controls.
struct MainWindowView: View {
    @EnvironmentObject var app: AppState
    @State private var isReferenceTargeted = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                LevelMeterView(windows: app.meterWindows)
                    .frame(height: 62)
                liveMetersRow
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    statCard("녹음 상태", value: statusLabel, detail: app.stateDetail, color: statusColor, id: "main-status")
                    statCard("버퍼", value: String(format: "%.1f초", Double(app.bufferAvailableMs) / 1000.0),
                             detail: "최근 30초 · \(transportLabel) · \(app.passId)", id: "main-buffer")
                    statCard("최근 피크", value: peakText, detail: "최근 구간 최대 dBFS", id: "main-peak")
                    statCard("최근 LUFS", value: lufsText, detail: "최근 최대 10초 · BS.1770-4", id: "main-lufs")
                    statCard("에이전트 · 수신처", value: agentsText, detail: agentsDetail, id: "main-agents")
                    statCard("승인 대기", value: approvalText, detail: approvalDetail,
                             color: app.approval == nil ? nil : Color(red: 1.0, green: 0.78, blue: 0.35), id: "main-approval")
                }
                referenceSection
                historySection
                reportSection
                permissionRow
                if let ctx = app.dawContext {
                    Text("DAW: \(ctx.connected ? "\(ctx.adapterName ?? "DAW") · \(ctx.projectName ?? "?") · \(ctx.summaryLine)" : ctx.summaryLine)")
                        .font(.system(size: 11.5))
                        .foregroundColor(.white.opacity(0.65))
                        .fixedSize(horizontal: false, vertical: true)
                }
                mcpClientSection
                buttons
                footer
            }
            .padding(20)
        }
        .frame(minWidth: 720, minHeight: 620)
        .background(Color(red: 0.075, green: 0.08, blue: 0.10))
        .preferredColorScheme(.dark)
        .onAppear {
            app.refreshDiagnostics()
            app.refreshMCPClients()
            app.refreshHistory()
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Auditory Link")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(.white)
                Text("\(app.sourceName) · \(app.resampled ? "48 kHz · 2 ch (리샘플)" : "48 kHz · 2 ch")")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.6))
            }
            Spacer()
            HStack(spacing: 6) {
                Circle().fill(statusColor).frame(width: 9, height: 9)
                Text(statusLabel)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(statusColor)
            }
            .accessibilityIdentifier("main-status-badge")
        }
    }

    // MARK: - v0.12 live meters (8-band mini spectrum + correlation)

    private var liveMetersRow: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("실시간 8밴드 스펙트럼")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.5))
                MiniSpectrumView(shares: app.bandShares)
                    .frame(height: 72)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
            .accessibilityIdentifier("main-spectrum")

            VStack(alignment: .leading, spacing: 6) {
                Text("스테레오 상관계수")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.5))
                CorrelationMeterView(correlation: app.correlation)
                Text(app.mixDiagnosticsLine ?? "진단: 재생이 감지되면 스펙트럴 문제·모노 호환성을 표시합니다")
                    .font(.system(size: 10.5))
                    .foregroundColor(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("main-diagnostics-line")
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
            .accessibilityIdentifier("main-correlation")
        }
    }

    // MARK: - v0.12 reference track

    private var referenceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("레퍼런스 트랙 (LUFS-매칭 A/B)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.9))
                Spacer()
                Button("파일 선택…") { app.chooseReferenceFile() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("main-reference-choose")
                if app.referenceFileName != nil {
                    Button("해제") { app.clearReference() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityIdentifier("main-reference-clear")
                }
            }
            if let name = app.referenceFileName {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.badge.plus")
                        .foregroundColor(Color(red: 0.45, green: 0.92, blue: 0.62))
                    Text(name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                    Text(app.referenceDetailText ?? "")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.6))
                        .lineLimit(2)
                }
                .accessibilityIdentifier("main-reference-loaded")
                if !app.referenceBandDeltas.isEmpty {
                    ReferenceDeltaBars(deltas: app.referenceBandDeltas)
                        .frame(height: 46)
                        .accessibilityIdentifier("main-reference-deltas")
                }
                Text(app.referenceLiveSummary ?? "재생이 감지되면 현재 믹스와의 LUFS·대역 차이를 실시간으로 표시합니다.")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("main-reference-summary")
            } else if app.referenceLoading {
                Text("레퍼런스 분석 중…")
                    .font(.system(size: 11.5))
                    .foregroundColor(.white.opacity(0.6))
                    .accessibilityIdentifier("main-reference-loading")
            } else {
                Text("레퍼런스 WAV·AIFF·MP3·M4A 파일을 여기로 끌어다 놓거나 [파일 선택]을 누르세요. 메인 창에서 지정한 레퍼런스는 MCP analyze_range·compare_ranges의 기본 레퍼런스로도 쓰입니다.")
                    .font(.system(size: 11.5))
                    .foregroundColor(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("main-reference-hint")
            }
            if let err = app.referenceError {
                Text(err)
                    .font(.system(size: 11))
                    .foregroundColor(Color(red: 1.0, green: 0.55, blue: 0.55))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("main-reference-error")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(isReferenceTargeted ? Color(red: 0.45, green: 0.92, blue: 0.62).opacity(0.14) : Color.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(isReferenceTargeted ? Color(red: 0.45, green: 0.92, blue: 0.62) : Color.white.opacity(0.08), lineWidth: 1))
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            app.loadReference(url: url)
            return true
        } isTargeted: { targeted in
            isReferenceTargeted = targeted
        }
        .accessibilityIdentifier("main-reference-section")
    }

    // MARK: - v0.13 mix history timeline & report

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("믹스 히스토리 타임라인")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.9))
                Spacer()
                Button("스냅샷 저장") { app.saveHistorySnapshot() }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(red: 0.45, green: 0.92, blue: 0.62))
                    .controlSize(.small)
                    .accessibilityIdentifier("main-history-snapshot")
                Button("AI 비교 프롬프트 복사") { app.copyHistoryPrompt() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("main-history-prompt-copy")
                if !app.historySnapshots.isEmpty {
                    Button("지우기") { app.clearHistory() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityIdentifier("main-history-clear")
                }
            }
            if app.historySnapshots.isEmpty {
                Text("EQ·컴프를 고친 뒤 [스냅샷 저장]을 누르면 Take 1 → Take 2 변화를 기록합니다(오디오는 저장하지 않음 · 최대 50개).")
                    .font(.system(size: 11.5))
                    .foregroundColor(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("main-history-hint")
            } else {
                ForEach(Array(app.historySnapshots.suffix(5).enumerated()), id: \.element.id) { _, snap in
                    historyRow(snap)
                }
                if let badge = app.historyDeltaBadge {
                    Text("Take \(app.historySnapshots.count - 1) → Take \(app.historySnapshots.count): \(badge)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Color(red: 0.45, green: 0.92, blue: 0.62))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("main-history-delta")
                }
            }
            if let notice = app.historyNotice {
                Text(notice)
                    .font(.system(size: 10.5))
                    .foregroundColor(.white.opacity(0.7))
                    .accessibilityIdentifier("main-history-notice")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.08), lineWidth: 1))
        .accessibilityIdentifier("main-history-section")
    }

    private func historyRow(_ snap: MixHistorySnapshot) -> some View {
        let idx = (app.historySnapshots.firstIndex(where: { $0.id == snap.id }) ?? 0) + 1
        let lufs = snap.integrated_lufs.map { String(format: "%.1f LUFS", $0) } ?? "LUFS n/a"
        let crest = snap.crest_factor_db.map { String(format: "crest %.1f dB", $0) } ?? "crest n/a"
        let mono = snap.mono_rating ?? "n/a"
        let issues = snap.issue_codes.isEmpty ? "문제 없음" : snap.issue_codes.joined(separator: ", ")
        let ref = snap.reference_distance_db.map { String(format: " · Ref %.2f dB", $0) } ?? ""
        let label = snap.label.map { " · \($0)" } ?? ""
        return HStack(spacing: 8) {
            Text("Take \(idx)")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(.white.opacity(0.9))
                .frame(width: 52, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(lufs) · \(crest) · 모노 \(mono)\(ref)")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.82))
                Text("\(snap.created_at) · 문제 \(snap.issue_count) [\(issues)]\(label)")
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.55))
                    .lineLimit(1)
            }
            Spacer()
        }
        .accessibilityIdentifier("main-history-row-\(idx)")
    }

    private var reportSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("믹스 진단 리포트")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.9))
                Spacer()
                Button("리포트 복사") { app.copyMixReport() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("main-report-copy")
                Button("내보내기…") { app.exportMixReport() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("main-report-export")
            }
            Text("현재 믹스 상태·스펙트럴 문제 대역·모노 호환성·레퍼런스/타깃 비교·히스토리 추이를 Markdown 리포트로 만들고 복사·저장합니다. HTTP GET /v1/report로도 받을 수 있습니다.")
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("main-report-hint")
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.08), lineWidth: 1))
        .accessibilityIdentifier("main-report-section")
    }

    // MARK: - v0.12 MCP client setup

    private var mcpClientSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("MCP 클라이언트 설정 (1클릭)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.9))
                Spacer()
                Button("진단 실행") { app.runMCPDoctor() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("main-mcp-doctor")
                Button("새로고침") { app.refreshMCPClients() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("main-mcp-refresh")
            }
            ForEach(app.mcpClients, id: \.id) { client in
                HStack(spacing: 8) {
                    Circle()
                        .fill(client.configured ? Color(red: 0.45, green: 0.92, blue: 0.62) : (client.installed ? Color(red: 1.0, green: 0.78, blue: 0.35) : Color.white.opacity(0.3)))
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(client.name)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white.opacity(0.92))
                        Text("\(client.configured ? "설정됨" : (client.installed ? "설치됨 · 미설정" : "미설치")) · \(client.configDisplayPath)")
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.55))
                            .lineLimit(1)
                    }
                    Spacer()
                    Button("복사") { app.copyMCPClientSnippet(client.id) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityIdentifier("main-mcp-copy-\(client.id)")
                    Button("자동 설정") { app.applyMCPClient(client.id) }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(red: 0.35, green: 0.68, blue: 1.0))
                        .controlSize(.small)
                        .accessibilityIdentifier("main-mcp-apply-\(client.id)")
                }
                .accessibilityIdentifier("main-mcp-client-\(client.id)")
            }
            if let notice = app.mcpSetupNotice {
                Text(notice)
                    .font(.system(size: 10.5))
                    .foregroundColor(.white.opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("main-mcp-notice")
            }
            if let doctor = app.mcpDoctorText {
                Text(doctor)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundColor(.white.opacity(0.65))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.3)))
                    .accessibilityIdentifier("main-mcp-doctor-text")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
        .accessibilityIdentifier("main-mcp-section")
    }

    private func statCard(_ title: String, value: String, detail: String, color: Color? = nil, id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.5))
            Text(value)
                .font(.system(size: 19, weight: .bold, design: .rounded))
                .foregroundColor(color ?? .white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(detail)
                .font(.system(size: 10.5))
                .foregroundColor(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
        .accessibilityIdentifier(id)
    }

    private var permissionRow: some View {
        HStack(spacing: 10) {
            Image(systemName: permissionSymbol)
                .foregroundColor(statusColor)
            VStack(alignment: .leading, spacing: 1) {
                Text("시스템 오디오 녹음 권한: \(permissionLabel)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.9))
                Text("권한이 없으면 소리가 버퍼에 쌓이지 않습니다. 허용한 뒤 자동으로 다시 시도합니다.")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.55))
            }
            Spacer()
            Button("권한 확인 · 요청") { app.checkPermission() }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("main-permission-button")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            if app.displayState == .stopped {
                Button(action: { app.resumeCapture() }) {
                    Text("수집 재개").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 0.45, green: 0.92, blue: 0.62))
            } else {
                Button(action: { app.stopAndClear() }) {
                    Text("중지 및 지우기").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 0.45, green: 0.92, blue: 0.62))
            }
            Button(action: { app.refreshDiagnostics() }) {
                Text("상태 새로고침").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .controlSize(.large)
    }

    private var footer: some View {
        HStack {
            Text("\(app.endpointText) · MCP 대기 중 · v\(ALVersion) · 세부 설정은 메뉴 막대 아이콘에서")
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.white.opacity(0.45))
            Spacer()
            Button("종료") { NSApp.terminate(nil) }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.7))
        }
    }

    // MARK: - Labels

    private var statusLabel: String {
        switch app.displayState {
        case .capturing: return app.transport == "playing" ? "녹음 중 · 재생 감지" : "녹음 중 · 신호 없음"
        case .waitingPermission: return "권한 필요"
        case .stopped: return "중지됨"
        case .starting: return "준비 중"
        case .error: return "오류"
        }
    }

    private var statusColor: Color {
        switch app.displayState {
        case .capturing: return Color(red: 0.45, green: 0.92, blue: 0.62)
        case .waitingPermission: return Color(red: 1.0, green: 0.78, blue: 0.35)
        case .stopped: return Color.white.opacity(0.45)
        case .starting: return Color(red: 0.55, green: 0.75, blue: 1.0)
        case .error: return Color(red: 1.0, green: 0.42, blue: 0.42)
        }
    }

    private var transportLabel: String {
        switch app.transport {
        case "playing": return "재생 중"
        case "stopped": return "정지(버퍼 보존)"
        default: return "신호 대기"
        }
    }

    private var peakText: String {
        guard let peak = app.recentPeakDbfs else { return "—" }
        return String(format: "%.1f dBFS", peak)
    }

    private var lufsText: String {
        guard let lufs = app.recentLufs else { return "—" }
        return String(format: "%.1f LUFS", lufs)
    }

    private var agentsText: String {
        let registered = app.recipientRegistry.registered
        return registered.isEmpty ? "모든 별칭 허용" : "\(registered.count)개 등록"
    }

    private var agentsDetail: String {
        let registered = app.recipientRegistry.registered
        if registered.isEmpty { return "MCP 에이전트가 붙으면 측정값부터 전달됩니다" }
        return registered.joined(separator: ", ")
    }

    private var approvalText: String {
        guard let pending = app.approval else { return "없음" }
        return "\(pending.remainingSeconds())초 남음"
    }

    private var approvalDetail: String {
        guard let pending = app.approval else { return "원음 요청이 오면 승인 창이 뜹니다" }
        return "\(pending.request.recipient) · 원음 승인 대기 중"
    }

    private var permissionLabel: String {
        switch app.displayState {
        case .capturing: return "허용됨"
        case .waitingPermission: return "필요함"
        case .starting: return "확인 중"
        case .stopped: return "중지 상태"
        case .error: return "오류"
        }
    }

    private var permissionSymbol: String {
        switch app.displayState {
        case .capturing: return "checkmark.shield.fill"
        case .waitingPermission, .error: return "exclamationmark.shield.fill"
        default: return "shield"
        }
    }
}

// MARK: - v0.12 live meter components

struct MiniSpectrumView: View {
    let shares: [Double]
    private let labels = ["sub", "bass", "lmid", "mid", "hmid", "pres", "bril", "air"]

    var body: some View {
        let maxShare = max(10.0, shares.max() ?? 0.0)
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(0..<8, id: \.self) { i in
                let v = i < shares.count ? shares[i] : 0.0
                let frac = CGFloat(min(1.0, max(0.0, v / maxShare)))
                VStack(spacing: 2) {
                    Text(shares.count > i ? String(format: "%.0f", v) : "")
                        .font(.system(size: 8))
                        .foregroundColor(.white.opacity(0.45))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(LinearGradient(colors: [Color(red: 0.45, green: 0.92, blue: 0.62), Color(red: 0.35, green: 0.62, blue: 1.0)], startPoint: .top, endPoint: .bottom))
                        .frame(height: max(2.0, frac * 44.0))
                    Text(labels[i])
                        .font(.system(size: 8.5))
                        .foregroundColor(.white.opacity(0.55))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .frame(maxWidth: .infinity, alignment: .bottom)
            }
        }
        .accessibilityIdentifier("main-spectrum-bars")
    }
}

struct CorrelationMeterView: View {
    let correlation: Double?

    var body: some View {
        let corr = correlation ?? 0.0
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(correlation == nil ? "—" : String(format: "%+.3f", corr))
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundColor(color(corr))
                    .accessibilityIdentifier("main-correlation-value")
                Spacer()
                Text(statusText(corr))
                    .font(.system(size: 10.5))
                    .foregroundColor(.white.opacity(0.55))
            }
            GeometryReader { geo in
                let w = max(geo.size.width, 10.0)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08)).frame(height: 8)
                    Rectangle().fill(Color.white.opacity(0.35)).frame(width: 1, height: 14).position(x: w * 0.5, y: 7)
                    if correlation != nil {
                        let pos = CGFloat((corr + 1.0) / 2.0) * w
                        Circle().fill(color(corr)).frame(width: 12, height: 12).position(x: min(max(pos, 6.0), w - 6.0), y: 7)
                    }
                }
                .frame(height: 14)
            }
            .frame(height: 14)
            HStack {
                Text("−1"); Spacer(); Text("0"); Spacer(); Text("+1")
            }
            .font(.system(size: 8.5))
            .foregroundColor(.white.opacity(0.4))
        }
        .accessibilityIdentifier("main-correlation-meter")
    }

    private func color(_ c: Double) -> Color {
        if correlation == nil { return Color.white.opacity(0.4) }
        if c <= 0.0 { return Color(red: 1.0, green: 0.42, blue: 0.42) }
        if c < 0.5 { return Color(red: 1.0, green: 0.78, blue: 0.35) }
        return Color(red: 0.45, green: 0.92, blue: 0.62)
    }

    private func statusText(_ c: Double) -> String {
        if correlation == nil { return "신호 없음" }
        if c <= 0.0 { return "역상 위험" }
        if c < 0.5 { return "모노 주의" }
        return "모노 양호"
    }
}

struct ReferenceDeltaBars: View {
    let deltas: [Double?]
    private let labels = ["sub", "bass", "lmid", "mid", "hmid", "pres", "bril", "air"]

    var body: some View {
        let maxAbs = max(3.0, deltas.compactMap { $0.map { abs($0) } }.max() ?? 0.0)
        HStack(alignment: .center, spacing: 6) {
            ForEach(0..<8, id: \.self) { i in
                let d = i < deltas.count ? deltas[i] : nil
                let frac = CGFloat(min(1.0, (d.map { abs($0) } ?? 0.0) / maxAbs))
                VStack(spacing: 1) {
                    ZStack {
                        Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1)
                        VStack(spacing: 0) {
                            if let v = d {
                                if v >= 0 {
                                    Spacer(minLength: 0)
                                    RoundedRectangle(cornerRadius: 1.5).fill(Color(red: 1.0, green: 0.65, blue: 0.35)).frame(height: max(1.5, frac * 18.0))
                                } else {
                                    RoundedRectangle(cornerRadius: 1.5).fill(Color(red: 0.4, green: 0.65, blue: 1.0)).frame(height: max(1.5, frac * 18.0))
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                        .frame(height: 18)
                    }
                    .frame(height: 18)
                    Text(d.map { String(format: "%+.1f", $0) } ?? "—")
                        .font(.system(size: 8))
                        .foregroundColor(.white.opacity(0.55))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(labels[i])
                        .font(.system(size: 8))
                        .foregroundColor(.white.opacity(0.45))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}
