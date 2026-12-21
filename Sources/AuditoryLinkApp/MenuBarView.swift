import SwiftUI
import AppKit
import AuditoryLinkCore

struct MenuBarView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.openWindow) private var openWindow
    @State private var copiedConfigLabel: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            Divider().opacity(0.25)
            sourceRow
            dawContextSection
            LevelMeterView(windows: app.meterWindows)
                .frame(height: 46)
            HStack {
                Text("최근 30초 · \(transportLabel)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.85))
                Spacer()
                Text("버퍼 \(formattedSeconds(app.bufferAvailableMs)) · \(app.passId)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.white.opacity(0.55))
            }
            Divider().opacity(0.25)
            policyRow
            recipientsSection
            mcpSetupSection
            sourcePicker
            statusDetailRow
            diagnosticsSection
            buttons
            Divider().opacity(0.25)
            footer
        }
        .padding(14)
        .frame(width: 348)
        .background(Color(red: 0.075, green: 0.08, blue: 0.10))
        .preferredColorScheme(.dark)
        .onAppear { app.refreshDiagnostics() }
    }

    private var diagnosticsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("자가 진단")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.5))
                Spacer()
                Button(app.diagnosticsCopied ? "복사됨" : "진단 복사") { app.diagnoseAndCopy() }
                    .controlSize(.mini)
                    .accessibilityIdentifier("diagnostics-copy")
            }
            ForEach(app.diagnosticsLines, id: \.self) { line in
                Text(line)
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Auditory Link")
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(.white)
            Spacer()
            HStack(spacing: 5) {
                Circle().fill(statusColor).frame(width: 7, height: 7)
                Text(statusLabel)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(statusColor)
            }
        }
    }

    private var statusLabel: String {
        switch app.displayState {
        case .capturing: return app.transport == "playing" ? "연결됨 · 재생 중" : "연결됨 · 신호 없음"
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

    private var sourceRow: some View {
        HStack {
            Text(app.sourceName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white.opacity(0.9))
                .lineLimit(1)
            Spacer()
            Text(app.resampled ? "48 kHz · 2 ch (리샘플)" : "48 kHz · 2 ch")
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.white.opacity(0.55))
        }
    }

    // v0.9: compact DAW context (project · BPM · time signature · key · markers) with copy and marker list.
    private var dawContextSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("DAW 맥락")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.5))
                Spacer()
                if let ctx = app.dawContext, ctx.connected {
                    Button(app.dawContextCopied ? "복사됨" : "세션 복사") { app.copyDawContext() }
                        .controlSize(.mini)
                        .accessibilityIdentifier("daw-context-copy")
                    Button(app.showDawMarkers ? "마커 숨기기" : "마커 보기") { app.showDawMarkers.toggle() }
                        .controlSize(.mini)
                        .accessibilityIdentifier("daw-markers-toggle")
                }
            }
            if let ctx = app.dawContext, ctx.connected {
                HStack(spacing: 6) {
                    Text("\(ctx.adapterName ?? "DAW") · \(ctx.projectName ?? "?")")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.9))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                }
                Text(ctx.summaryLine)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(.white.opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
                if ctx.timeSignatureChangeCount > 0 || ctx.noteTrackCount > 0 {
                    HStack(spacing: 8) {
                        if ctx.timeSignatureChangeCount > 0 {
                            Text("박자표 변화 \(ctx.timeSignatureChangeCount)개")
                                .font(.system(size: 10))
                                .foregroundColor(Color(red: 0.55, green: 0.75, blue: 1.0))
                        }
                        if ctx.noteTrackCount > 0 {
                            Text("노트 있는 트랙 \(ctx.noteTrackCount)")
                                .font(.system(size: 10))
                                .foregroundColor(.white.opacity(0.55))
                        }
                    }
                }
                if app.showDawMarkers {
                    VStack(alignment: .leading, spacing: 3) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(ctx.markers.indices, id: \.self) { index in
                                    let marker = ctx.markers[index]
                                    Button(action: { app.copyMarkerSegment(at: index) }) {
                                        HStack(spacing: 6) {
                                            Text(marker.name)
                                                .font(.system(size: 10.5))
                                                .foregroundColor(.white.opacity(0.85))
                                                .lineLimit(1)
                                            Spacer()
                                            if app.markerCopiedIndex == index {
                                                Text("복사됨")
                                                    .font(.system(size: 9.5, weight: .semibold))
                                                    .foregroundColor(Color(red: 0.45, green: 0.92, blue: 0.62))
                                            }
                                            Text(markerPositionText(marker))
                                                .font(.system(size: 10, design: .monospaced))
                                                .foregroundColor(.white.opacity(0.5))
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .help("클릭하면 구간 정보를 클립보드에 복사합니다")
                                    .accessibilityIdentifier("daw-marker-row-\(index)")
                                }
                            }
                        }
                        .frame(height: 92)
                        if let copied = app.markerCopiedText {
                            Text("복사됨: \(copied)")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundColor(Color(red: 0.45, green: 0.92, blue: 0.62))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .accessibilityIdentifier("daw-marker-copied")
                        } else {
                            Text("마커 행을 클릭하면 구간 정보가 클립보드에 복사됩니다")
                                .font(.system(size: 9.5))
                                .foregroundColor(.white.opacity(0.4))
                        }
                    }
                }
            } else {
                Text(app.dawContext?.summaryLine ?? "DAW 미연결 · 오디오 출력 별칭(Main Mix)만 제공")
                    .font(.system(size: 10.5))
                    .foregroundColor(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func markerPositionText(_ marker: DAWMarker) -> String {
        var parts: [String] = []
        if let b = marker.positionBeats { parts.append(String(format: "%.4g박", b)) }
        if let s = marker.positionSeconds { parts.append(String(format: "%.1f초", s)) }
        return parts.joined(separator: " · ")
    }

    private var policyRow: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top) {
                Text("공유 범위")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.5))
                Spacer()
                Text(app.policyMode == .measureOnly ? "측정값 + 스펙트로그램 + 별칭 / 원음 차단" : "측정값 + 스펙트로그램 + 별칭 / 원음 매회 승인")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.85))
                    .multilineTextAlignment(.trailing)
            }
            Toggle(isOn: Binding(get: { app.policyMode == .measureOnly }, set: { app.setMeasureOnly($0) })) {
                Text("원음 전송 차단 (측정만 허용)")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.75))
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
        }
    }

    private var mcpCommandPath: String {
        let bundled = Bundle.main.bundlePath + "/Contents/MacOS/auditory-link-mcp"
        return FileManager.default.isExecutableFile(atPath: bundled) ? bundled : MCPConfigSnippets.defaultMCPPath
    }

    private func copyConfig(_ label: String, _ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        copiedConfigLabel = label
    }

    private var mcpSetupSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("MCP 연결")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.5))
                Spacer()
                if let copied = copiedConfigLabel {
                    Text("복사됨: \(copied)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(Color(red: 0.45, green: 0.92, blue: 0.62))
                }
            }
            HStack(spacing: 6) {
                Button("Claude Desktop") {
                    copyConfig("Claude Desktop", MCPConfigSnippets.claudeDesktop(commandPath: mcpCommandPath))
                }
                .controlSize(.mini)
                .accessibilityIdentifier("mcp-copy-claude")
                Button("Codex") {
                    copyConfig("Codex", MCPConfigSnippets.codexTOML(commandPath: mcpCommandPath))
                }
                .controlSize(.mini)
                .accessibilityIdentifier("mcp-copy-codex")
                Button("기타 JSON") {
                    copyConfig("JSON", MCPConfigSnippets.genericJSON(commandPath: mcpCommandPath))
                }
                .controlSize(.mini)
                .accessibilityIdentifier("mcp-copy-generic")
            }
            Text("설정 파일: \(MCPConfigSnippets.claudeDesktopConfigHint) · \(MCPConfigSnippets.codexConfigHint)")
                .font(.system(size: 9.5))
                .foregroundColor(.white.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var recipientSourceLabel: String {
        switch app.recipientRegistry.source {
        case .file: return "recipients.json"
        case .environment: return "환경 변수 우선"
        case .none: return "기본값 · 파일 없음"
        }
    }

    private var recipientsSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text("수신처")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.5))
                Spacer()
                Text(recipientSourceLabel)
                    .font(.system(size: 10.5))
                    .foregroundColor(.white.opacity(0.55))
            }
            if let err = app.recipientRegistry.configError {
                Text("recipients.json 손상(\(err)) — 지금은 등록된 수신처만 허용(fail-closed) 중입니다")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(Color(red: 1.0, green: 0.55, blue: 0.45))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle(isOn: Binding(get: { app.recipientRegistry.requireRegistered }, set: { app.setRequireRegistered($0) })) {
                Text("등록된 수신처만 허용")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.75))
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .disabled(app.recipientRegistry.environmentOverridden)
            .accessibilityIdentifier("recipients-require-registered")
            if app.recipientRegistry.environmentOverridden {
                Text("환경 변수(AUDITORY_LINK_RECIPIENTS / AUDITORY_LINK_REQUIRE_REGISTERED)가 recipients.json보다 우선합니다.")
                    .font(.system(size: 10))
                    .foregroundColor(Color(red: 1.0, green: 0.78, blue: 0.35))
                    .fixedSize(horizontal: false, vertical: true)
            } else if app.recipientRegistry.source == .none && app.recipientRegistry.registered.isEmpty {
                Text("recipients.json 없음 · 기본값(모든 별칭 허용)")
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.45))
            }
            if !app.recipientRegistry.registered.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(app.recipientRegistry.registered, id: \.self) { alias in
                            HStack(spacing: 6) {
                                Text(alias)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(.white.opacity(0.85))
                                Spacer()
                                Button(action: { app.removeRecipientAlias(alias) }) {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 11))
                                }
                                .buttonStyle(.plain)
                                .foregroundColor(.white.opacity(0.5))
                                .disabled(app.recipientRegistry.environmentOverridden)
                                .accessibilityIdentifier("recipient-remove-\(alias)")
                            }
                        }
                    }
                }
                .frame(maxHeight: 56)
            }
            HStack(spacing: 6) {
                TextField("수신처 별칭 추가 (예: claude-desktop)", text: $app.newRecipientAlias)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .font(.system(size: 11))
                    .disabled(app.recipientRegistry.environmentOverridden)
                    .onSubmit { app.addRecipientAlias() }
                    .accessibilityIdentifier("recipient-add-field")
                Button("추가") { app.addRecipientAlias() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(app.recipientRegistry.environmentOverridden || app.newRecipientAlias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("recipient-add-button")
            }
            if let notice = app.recipientNotice {
                Text(notice)
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.55))
            }
        }
    }

    private var sourcePicker: some View {
        HStack {
            Text("오디오 소스")
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.5))
            Spacer()
            Menu {
                Button("시스템 전체 출력 (Auditory Link 제외)") { app.switchSource(pid: nil) }
                if !app.processChoices.isEmpty {
                    Divider()
                    ForEach(app.processChoices) { choice in
                        Button(choice.name) { app.switchSource(pid: choice.pid) }
                    }
                }
                Divider()
                Button("앱 목록 새로고침") { app.refreshProcesses() }
            } label: {
                Text(currentSourceMenuLabel)
                    .font(.system(size: 11, weight: .medium))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .onAppear { app.refreshProcesses() }
        }
    }

    private var currentSourceMenuLabel: String {
        if let pid = app.selectedProcessPID, let choice = app.processChoices.first(where: { $0.pid == pid }) {
            return choice.name
        }
        return "시스템 전체 출력"
    }

    private var statusDetailRow: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(app.stateDetail)
                .font(.system(size: 10.5))
                .foregroundColor(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
            if let pending = app.approval {
                Text("원음 승인 대기 중 · \(pending.request.recipient) · \(pending.remainingSeconds())초 남음")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(Color(red: 1.0, green: 0.78, blue: 0.35))
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            Button(action: { app.checkPermission() }) {
                Text("권한 확인").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)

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
        }
    }

    private var footer: some View {
        HStack {
            Text("\(app.endpointText) · MCP 대기 중 · v\(ALVersion)")
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(.white.opacity(0.45))
            Spacer()
            Button("메인 창 열기") {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(.white.opacity(0.85))
            .accessibilityIdentifier("open-main-window")
            Button("종료") { NSApp.terminate(nil) }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.7))
        }
    }

    private func formattedSeconds(_ ms: Int) -> String {
        return String(format: "%.1f초", Double(ms) / 1000.0)
    }
}

struct LevelMeterView: View {
    let windows: [WindowMetrics]
    private let maxBars = 120

    var body: some View {
        Canvas { context, size in
            let gap: CGFloat = 1.4
            let barWidth = max(1.0, (size.width - gap * CGFloat(maxBars - 1)) / CGFloat(maxBars))
            let midY = size.height / 2
            let recent = Array(windows.suffix(maxBars))
            let offset = maxBars - recent.count
            for i in 0..<recent.count {
                let x = CGFloat(offset + i) * (barWidth + gap)
                let w = recent[i]
                var amp: CGFloat = 0.0
                if let db = w.maxPeakDbfs {
                    let clamped = max(-60.0, min(0.0, db))
                    amp = CGFloat((clamped + 60.0) / 60.0)
                }
                let minH: CGFloat = 1.2
                let h = minH + amp * (size.height / 2 - 1.5)
                let rect = CGRect(x: x, y: midY - h, width: barWidth, height: h * 2)
                let color: Color
                if amp > 0.82 {
                    color = Color(red: 0.55, green: 0.95, blue: 0.62)
                } else if amp > 0.45 {
                    color = Color(red: 0.36, green: 0.56, blue: 0.98)
                } else {
                    color = Color(red: 0.34, green: 0.42, blue: 0.78)
                }
                context.fill(Path(rect), with: .color(color))
            }
        }
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.35)))
    }
}
