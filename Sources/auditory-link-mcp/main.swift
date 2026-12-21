import Foundation
import AuditoryLinkCore

let usage = """
auditory-link-mcp 0.6.0 — Auditory Link MCP server (stdio JSON-RPC)

Auditory Link 맥 메뉴 막대 앱의 로컬 HTTP API에 프록시하는 stdio MCP 서버입니다.
MCP 클라이언트(Claude Desktop, Codex, ChatGPT 데스크탑 등)의 설정에 이 실행 파일을 등록하세요.

환경 변수:
  AUDITORY_LINK_ENDPOINT   endpoint.json 경로 재정의
                           (기본: ~/Library/Application Support/AuditoryLink/endpoint.json)
  AUDITORY_LINK_RECIPIENT  수신처 별칭 재정의 (기본: MCP 클라이언트 이름)
  AUDITORY_LINK_DEBUG=1    진단 메시지를 stderr로 출력

툴: get_capabilities, get_session, get_track_detail, get_midi_notes, measure_range, get_audio, get_spectrogram, stop_and_clear
"""

let args = CommandLine.arguments
if args.contains("--version") {
    print("auditory-link-mcp \(MCPEngine.serverVersion) (Auditory Link protocol \(ALVersion))")
    exit(0)
}
if args.contains("--help") || args.contains("-h") {
    print(usage)
    exit(0)
}

let engine = MCPEngine()
let stdout = FileHandle.standardOutput
let stderr = FileHandle.standardError

func logDebug(_ message: String) {
    if ProcessInfo.processInfo.environment["AUDITORY_LINK_DEBUG"] == "1" {
        if let data = ("[auditory-link-mcp] " + message + "\n").data(using: .utf8) {
            stderr.write(data)
        }
    }
}

logDebug("started (endpoint: \(EndpointStore.currentEndpointURL().path))")

while let line = readLine(strippingNewline: true) {
    if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
    if let response = engine.handleLine(line) {
        if let data = (response + "\n").data(using: .utf8) {
            stdout.write(data)
        }
    }
}
