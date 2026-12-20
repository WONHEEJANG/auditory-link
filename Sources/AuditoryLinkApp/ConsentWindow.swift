import SwiftUI
import AppKit
import AuditoryLinkCore

/// One-time raw-audio approval window (FR-06 / SEC-03): shows recipient, range, duration, 30 s expiry.
/// Default action is "거절" (deny); closing or timeout denies.
final class ConsentWindowController {
    private var window: NSWindow?
    private weak var app: AppState?

    init(appState: AppState) {
        self.app = appState
    }

    func show(_ pending: PendingApproval) {
        close()
        guard let app = app else { return }
        let view = ConsentView(app: app, approval: pending)
        let hosting = NSHostingView(rootView: view)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 252), styleMask: [.titled], backing: .buffered, defer: false)
        w.title = "Auditory Link — 원음 전송 승인"
        w.contentView = hosting
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.center()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = w
    }

    func close() {
        window?.orderOut(nil)
        window?.close()
        window = nil
    }
}

struct ConsentView: View {
    @ObservedObject var app: AppState
    let approval: PendingApproval

    var body: some View {
        TimelineView(.periodic(from: Date(), by: 0.5)) { context in
            let remaining = approval.remainingSeconds(now: context.date)
            VStack(alignment: .leading, spacing: 12) {
                Text("\(approval.request.recipient)에 최근 \(prettyDuration(approval.request.durationMs))를 한 번 보낼까요?")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Text("메인 믹스 · 스테레오 · 세션 \(approval.request.sessionId) · 구간 \(approval.request.rangeId)")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.8))
                Text("전송 후에는 상대 서비스가 데이터를 보관할 수 있습니다. 거절이 기본 선택이며 \(remaining)초 후 요청이 만료됩니다.")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.62))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                HStack(spacing: 10) {
                    Button(action: { app.denyPending(approval.id) }) {
                        Text("거절").frame(maxWidth: .infinity)
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.bordered)

                    Button(action: { app.approvePending(approval.id) }) {
                        Text("한 번 허용").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(red: 0.45, green: 0.92, blue: 0.62))
                }
                .controlSize(.large)
            }
            .padding(20)
            .frame(width: 460, height: 252, alignment: .topLeading)
            .background(Color(red: 0.075, green: 0.08, blue: 0.10))
        }
        .preferredColorScheme(.dark)
    }

    private func prettyDuration(_ ms: Int) -> String {
        if ms >= 1000 && ms % 1000 == 0 { return "\(ms / 1000)초" }
        return String(format: "%.1f초", Double(ms) / 1000.0)
    }
}
