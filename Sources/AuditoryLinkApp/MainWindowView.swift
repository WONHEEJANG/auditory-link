import SwiftUI
import AppKit
import AuditoryLinkCore

/// v0.11 main window: a real program window (Dock icon + window on launch) showing live capture
/// state — recording, buffer, peak, recent LUFS, agents/recipients, pending approval, permission —
/// instead of only a menu-bar icon. The menu-bar extra keeps the detailed controls.
struct MainWindowView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            LevelMeterView(windows: app.meterWindows)
                .frame(height: 72)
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
            permissionRow
            if let ctx = app.dawContext {
                Text("DAW: \(ctx.connected ? "\(ctx.adapterName ?? "DAW") · \(ctx.projectName ?? "?") · \(ctx.summaryLine)" : ctx.summaryLine)")
                    .font(.system(size: 11.5))
                    .foregroundColor(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            }
            buttons
            footer
        }
        .padding(20)
        .frame(minWidth: 640, minHeight: 460)
        .background(Color(red: 0.075, green: 0.08, blue: 0.10))
        .preferredColorScheme(.dark)
        .onAppear { app.refreshDiagnostics() }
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
