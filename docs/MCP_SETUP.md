# MCP 설정 가이드 — Auditory Link v0.1

`auditory-link-mcp`는 stdio(줄 단위 JSON-RPC 2.0) MCP 서버입니다. 실행 중인 Auditory Link 앱의
`~/Library/Application Support/AuditoryLink/endpoint.json`(0600)을 읽어 `127.0.0.1`의 로컬 HTTP API에
Bearer 토큰으로 프록시합니다. 앱이 꺼져 있으면 툴 호출은 `isError:true, error_code:"APP_NOT_RUNNING"`을 돌려줍니다.

## 공통

- 실행 파일 경로: `/Applications/AuditoryLink.app/Contents/MacOS/auditory-link-mcp`
  (저장소에서 빌드했다면 `dist/AuditoryLink.app/Contents/MacOS/auditory-link-mcp` 또는 `.build/release/auditory-link-mcp`)
- 환경 변수
  - `AUDITORY_LINK_RECIPIENT` — 승인 창·감사 로그에 표시되는 수신처 별칭(예: `claude-desktop`, `codex`). 생략 시 MCP `initialize`의 `clientInfo.name`.
  - `AUDITORY_LINK_ENDPOINT` — `endpoint.json` 경로 재정의(기본값 사용 권장).
  - `AUDITORY_LINK_DEBUG=1` — 진단 로그를 stderr로.
- `auditory-link-mcp --version` / `--help`로 버전·사용법 확인.

## Claude Desktop

`~/Library/Application Support/Claude/claude_desktop_config.json` (예시: `mcp/claude_desktop_config.example.json`):

```json
{
  "mcpServers": {
    "auditory-link": {
      "command": "/Applications/AuditoryLink.app/Contents/MacOS/auditory-link-mcp",
      "env": { "AUDITORY_LINK_RECIPIENT": "claude-desktop" }
    }
  }
}
```

저장 후 Claude Desktop을 완전히 종료(Cmd+Q)했다가 다시 엽니다. 대화 입력창의 도구 아이콘에서
`get_capabilities` 등 6개 툴이 보이면 연결된 것입니다.

## Codex CLI

`~/.codex/config.toml`:

```toml
[mcp_servers.auditory-link]
command = "/Applications/AuditoryLink.app/Contents/MacOS/auditory-link-mcp"
env = { AUDITORY_LINK_RECIPIENT = "codex" }
```

## ChatGPT 데스크탑 / 기타 MCP 클라이언트

커넥터 설정에서 "로컬 MCP 서버(stdio)"를 추가하고 command에 절대경로를 넣습니다.
클라이언트가 JSON 설정만 받는다면:

```json
{
  "mcpServers": {
    "auditory-link": {
      "command": "/Applications/AuditoryLink.app/Contents/MacOS/auditory-link-mcp",
      "args": [],
      "env": { "AUDITORY_LINK_RECIPIENT": "chatgpt-desktop" }
    }
  }
}
```

## 연결 확인 (수동)

```bash
printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"manual","version":"1"},"capabilities":{}}}' \
  | /Applications/AuditoryLink.app/Contents/MacOS/auditory-link-mcp
# → {"id":1,"jsonrpc":"2.0","result":{"capabilities":{...},"protocolVersion":"2025-06-18","serverInfo":{"name":"auditory-link","version":"0.1.0"},...}}
```

에이전트에게 물어보는 예:

> “Auditory Link로 방금 마지막 8초에서 오른쪽 채널이 작아진 구간 있는지 250 ms 창으로 알려줘.”

에이전트가 `get_capabilities → get_session → measure_range(8000)` 순으로 호출하고,
원음이 필요하면 `get_audio`를 부르며 이때 메뉴 막대에 승인 창이 뜹니다.

## 승인 흐름 요약

1. `get_audio` 첫 호출 → `isError:true`, `error.code = APPROVAL_PENDING`, `details.approval_id`, `expires_at`.
2. 사용자가 메뉴 막대의 Auditory Link 승인 창에서 **한 번 허용** 클릭(30초 내, 기본 선택은 거절).
3. 에이전트가 같은 인자로 `get_audio` 재호출 → MCP `audio`(WAV) + 메타.
4. 같은 승인으로 다시 호출하면 새 승인 창이 뜹니다(1회성). 거절된 요청은 `POLICY_DENIED`를 유지합니다.
