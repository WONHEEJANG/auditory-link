import SwiftUI
import AppKit
import AuditoryLinkCore

/// One-time raw-audio approval window (FR-06 / SEC-03): shows recipient, range, duration, 30 s expiry.
/// Default action is "거절" (deny); closing or timeout denies.
///
/// v0.3 input reliability: on the real device the consent buttons did not react to
/// Chrome Remote Desktop clicks (4/4) while the window and countdown were fine.
/// The likely causes are first-click delivery to a non-key window and a small
/// SwiftUI hit area, so the hosting view accepts the first mouse click, the
/// window can always become key/main, and both buttons are full-width, at
/// least 44 pt tall, with an explicit rectangular content shape.
final class ConsentNSWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// NSHostingView that delivers the very first click to its controls instead of
/// spending it on window activation (remote-desktop synthetic clicks included).
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class ConsentWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private weak var app: AppState?
    private var approvalId: String?
    /// true while we close the window ourselves (resolved / replaced), so the
    /// delegate does not turn a programmatic close into a user denial.
    private var closingProgrammatically = false

    init(appState: AppState) {
        self.app = appState
        super.init()
    }

    func show(_ pending: PendingApproval) {
        close()
        guard let app = app else { return }
        let view = ConsentView(app: app, approval: pending)
        let hosting = FirstMouseHostingView(rootView: view)
        let w = ConsentNSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 288), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Auditory Link — 원음 전송 승인"
        w.contentView = hosting
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.delegate = self
        w.center()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.makeMain()
        approvalId = pending.id
        window = w
    }

    func close() {
        closingProgrammatically = true
        window?.orderOut(nil)
        window?.close()
        window = nil
        approvalId = nil
        closingProgrammatically = false
    }

    /// User pressed the window close button: that is a denial (default-deny).
    func windowWillClose(_ notification: Notification) {
        guard !closingProgrammatically, let id = approvalId else { return }
        approvalId = nil
        window = nil
        app?.denyPending(id)
    }
}

struct ConsentView: View {
    @ObservedObject var app: AppState
    let approval: PendingApproval

    var body: some View {
        TimelineView(.periodic(from: Date(), by: 0.5)) { context in
            let remaining = approval.remainingSeconds(now: context.date)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "hand.raised.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(red: 1.0, green: 0.78, blue: 0.35))
                    Text("수신처 \(approval.request.recipient)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(red: 1.0, green: 0.78, blue: 0.35))
                    Spacer()
                    Text("남은 시간 \(remaining)초")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundColor(remaining <= 5 ? Color(red: 1.0, green: 0.42, blue: 0.42) : .white.opacity(0.85))
                }
                Text("\(approval.request.recipient)에 최근 \(prettyDuration(approval.request.durationMs))를 한 번 보낼까요?")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Text("요청 도구 get_audio · 메인 믹스 · 스테레오 · 세션 \(approval.request.sessionId) · 구간 \(approval.request.rangeId) · 길이 \(approval.request.durationMs) ms")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundColor(.white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                Text("전송 후에는 상대 서비스가 데이터를 보관할 수 있습니다. 거절이 기본 선택이며 \(remaining)초 후 요청이 만료됩니다.")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.62))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                HStack(spacing: 10) {
                    // Default-deny keyboard contract: Return (.defaultAction) and
                    // Esc (.cancelAction) both deny. "한 번 허용" deliberately has
                    // NO keyboard shortcut, so Enter/Esc can never trigger it.
                    Button(action: { app.denyPending(approval.id) }) {
                        Text("거절")
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("consent-deny")
                    .background(
                        Button(action: { app.denyPending(approval.id) }) { EmptyView() }
                            .keyboardShortcut(.cancelAction)
                            .opacity(0)
                            .accessibilityHidden(true)
                    )

                    Button(action: { app.approvePending(approval.id) }) {
                        Text("한 번 허용")
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(red: 0.45, green: 0.92, blue: 0.62))
                    .accessibilityIdentifier("consent-allow")
                }
                .controlSize(.large)
            }
            .padding(20)
            .frame(width: 480, height: 288, alignment: .topLeading)
            .background(Color(red: 0.075, green: 0.08, blue: 0.10))
        }
        .preferredColorScheme(.dark)
    }

    private func prettyDuration(_ ms: Int) -> String {
        if ms >= 1000 && ms % 1000 == 0 { return "\(ms / 1000)초" }
        return String(format: "%.1f초", Double(ms) / 1000.0)
    }
}
