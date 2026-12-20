# Auditory Link v0.3

**한 번 켜면, 기존 AI가 DAW 소리를 받는다.** macOS 메뉴 막대 앱이 DAW(Pro Tools 등)에서 재생 중인 출력 소리를 최근 30초간 메모리에만 보관하고, 측정값·스펙트로그램·(매회 승인된) 원음을 로컬 MCP로 기존 AI 에이전트에 전달합니다.

> 상태: **v0.3** — macOS 14.2+, ad-hoc 서명(공증 없음), DAW 세션 어댑터는 스텁. v0.3 변경점은 아래 [v0.3 변경점](#v03-변경점-2026-12-21)과 [`docs/PRD-v1.1.md`](docs/PRD-v1.1.md) §10, 검증 현황은 [`docs/VERIFICATION.md`](docs/VERIFICATION.md).
> 원 PRD: `Auditory Link PRD v1.0` → v0.1 구현 검토를 반영한 변경점은 [`docs/PRD-v1.1.md`](docs/PRD-v1.1.md).

## v0.3 변경점 (2026-12-21)

- **승인 창 입력 신뢰성**: 실기에서 Chrome Remote Desktop 원격 클릭에 「한 번 허용」이 반응하지 않던 문제 대응 — 호스팅 뷰 `acceptsFirstMouse`, 키 윈도우 보장, 버튼 최소 높이 44pt·전체 폭·사각 히트 영역, 접근성 식별자 `consent-deny`/`consent-allow`. 키보드는 Esc·Return 모두 거절이며 「한 번 허용」은 키로 트리거되지 않습니다. 창 닫기·타임아웃도 거절입니다.
- **반복 재프롬프트 쿨다운 60초**: 승인 만료(`approval_expired`)·거절(`user_denied`) 후 같은 (수신처, 세션) 조합은 60초간 새 승인 창을 띄우지 않고 HTTP 403 `POLICY_DENIED`(`details.reason="approval_cooldown"`, `retry_after_seconds`, `cooldown_until`, `previous_reason`, `retryable:true`)를 반환합니다. 동일 요청 거절 고정은 유지되고, 다른 수신처·세션은 영향이 없으며, 승인 성공·`stop_and_clear`·세션/pass 변경·정책 변경 시 해제됩니다. `get_capabilities`의 `audio.approval_cooldown_seconds`·`audio.approval_cooldown`으로 확인할 수 있습니다.
- **SEC 마감**: 수신처 별칭 대소문자 무시 매칭(소문자 정규화), `recipients.json`이 있으나 깨져 있으면 fail-closed(전부 거절) + `client.config_error` 노출(파일 없음은 기존 열린 기본값), 감사 로그 5MB 초과 시 7일 보존 기준 정리·오래된 줄 제거(0600 유지).
- **프로토콜 버전 `0.3`**, MCP 서버 `0.3.0`, 앱 번들 `0.3.0`, 아티팩트 `AuditoryLink-0.3.0-macOS`. 툴 6개 이름/스키마·오류 코드는 그대로입니다.

## v0.2 변경점 (2026-12-21)

- **수신처(recipient) 레지스트리 + 미등록 수신처 기본 거부 옵션** (SEC-01/02/05): `~/Library/Application Support/AuditoryLink/recipients.json`(`{"require_registered": true, "recipients": ["claude-desktop", "codex"]}`) 또는 환경 변수 `AUDITORY_LINK_RECIPIENTS`(쉼표 구분)·`AUDITORY_LINK_REQUIRE_REGISTERED=1`. `require_registered`가 켜져 있으면 등록되지 않은 별칭(헤더 없음 포함)은 HTTP 403 `RECIPIENT_NOT_REGISTERED`로 거절하고 감사 로그에 남깁니다(기본값 꺼짐 = v0.1과 동일하게 모든 별칭 허용). `get_capabilities`에 `client{recipient, registered, require_registered, registered_aliases}` 추가, `consent` 감사 항목에도 수신처 별칭 기록.
- **메뉴 막대 아이콘 동적 변화**: 원음 승인 대기 `hand.raised.fill` · 재생 중 `waveform` · 신호 없음 `waveform.path` · 권한 필요/오류 `exclamationmark.triangle` · 중지 `waveform.slash` · 준비 중 `hourglass`.
- **승인 창 정보 강화**: 수신처 별칭 헤더, 남은 시간(5초 이하 빨간색), 요청 도구(`get_audio`)·세션·구간·길이(ms)를 한눈에.
- **QA-07 성능 벤치**: `scripts/bench-selftest.sh` + `scripts/bench_measure.py` — 헤드리스 앱에 8초 `measure_range` 100회를 쏴 p50/p95/p99를 출력하고 p95 > 500 ms면 실패. CI(macos-15) 실측: **p50 5.03 ms · p95 7.91 ms · p99 12.4 ms · max 18.3 ms** (오류 0).
- **프로토콜 버전 `0.2`**, MCP 서버 `0.2.0`, 앱 번들 `0.2.0`.
- **실기 검증(부분)**: 원희 님 MacBook Air(macOS 27.2.1)에서 Core Audio 시스템 출력 탭 실제 캡처·`measure_range` 이론값 일치·승인 창 표시·30초 만료까지 확인. 승인 버튼 원격 클릭 문제로 승인 후 `get_audio` 반환은 미검증 — 상세는 [`docs/VERIFICATION.md`](docs/VERIFICATION.md).

---

## 한눈에 보기

```
┌───────────────────────────── macOS 메뉴 막대 앱 (AuditoryLink.app) ─────────────────────────────┐
│  Core Audio Process Tap (시스템 전체 출력, 자기 앱 제외 / 또는 특정 앱 프로세스)                     │
│        │ 48 kHz 스테레오(float32) · 48k 외 출력은 선형 리샘플 후 resampled=true 표기               │
│        ▼                                                                                          │
│  SessionEngine ── 30초 링 버퍼(메모리 전용, 재생 중 프레임만) ── 재생 회차(pass) · range_id           │
│        │ 250 ms 창 피크/RMS dBFS · 16-bit PCM WAV 인코더 · 1024×256 스펙트로그램 PNG · 감사 로그     │
│        ▼                                                                                          │
│  127.0.0.1:<random> HTTP API (Bearer per-install token, endpoint.json 0600)                       │
│  /v1/capabilities /v1/session /v1/measure /v1/audio /v1/spectrogram /v1/stop /v1/consent/respond  │
└──────────────────────────────────────────────────────────────────────────────────────────────────┘
                                    ▲ Authorization: Bearer <token> (0600 파일)
┌───────────────────────────────┐   │
│  auditory-link-mcp (stdio)    │───┘   MCP JSON-RPC 2.0 · 툴 6개
│  Claude Desktop · Codex ·     │
│  ChatGPT 데스크탑 등           │
└───────────────────────────────┘
```

## 요구 사항

- macOS 14.2 이상 (Core Audio Process Tap API)
- Xcode 15 이상 / Swift 5.9 이상
- 마이크 권한은 쓰지 않습니다. 시스템 오디오 녹음 권한(`NSAudioCaptureUsageDescription`)만 사용합니다.

## 빌드 · 설치

```bash
swift build                 # 전 타겟 디버그 빌드
swift test                  # 단위 + HTTP + MCP 통합 테스트 (XCTest)
bash scripts/make-app.sh    # dist/AuditoryLink.app (+ dist/AuditoryLink-0.3.0-macOS.zip) 생성, ad-hoc 서명
open dist/AuditoryLink.app
```

- `AuditoryLink.app` 안에 메뉴 막대 앱(`Contents/MacOS/AuditoryLink`)과 MCP 서버(`Contents/MacOS/auditory-link-mcp`)가 함께 들어 있습니다.
- 처음 실행하면 시스템 오디오 녹음 권한 창이 뜹니다. 허용하지 않으면 앱은 **대기(권한 필요)** 상태로 멈추며, 마이크로 대체하지 않습니다(FR-08).
- ad-hoc 서명이라 다른 맥에서 받은 zip은 Gatekeeper가 막을 수 있습니다: 우클릭 → 열기, 또는 `xattr -dr com.apple.quarantine dist/AuditoryLink.app`.
- 실행하면 `~/Library/Application Support/AuditoryLink/endpoint.json`(0600)에 `127.0.0.1` 포트와 이 설치 전용 토큰이 기록됩니다.

## 사용 방법 (5줄)

1. `AuditoryLink.app`을 실행하고 메뉴 막대에 아이콘이 뜨면, 권한 창에서 **허용**을 누릅니다. (권한이 막혔으면 메뉴의 **권한 확인**)
2. MCP 클라이언트 설정에 `auditory-link-mcp`를 등록합니다(아래 예시).
3. DAW에서 곡을 재생합니다. 메뉴 막대에 `연결됨 · 재생 중`, 최근 30초 레벨 미터, 버퍼 길이가 보입니다.
4. 기존 AI에게 묻습니다: “방금 마지막 8초에서 오른쪽이 작아진 구간 있어?” → 에이전트가 `get_capabilities → get_session → measure_range` 순으로 호출합니다.
5. 에이전트가 `get_audio`를 부르면 메뉴 막대에 **원음 전송 승인 창**(수신처·구간·길이·30초 만료, 거절이 기본)이 뜹니다. **한 번 허용**을 누른 뒤 에이전트가 다시 호출하면 WAV를 받습니다. 끝나면 **중지 및 지우기**를 누릅니다.

## MCP 등록

자세한 설정은 [`docs/MCP_SETUP.md`](docs/MCP_SETUP.md), 예시 파일은 `mcp/` 디렉터리에 있습니다.

**Claude Desktop** — `~/Library/Application Support/Claude/claude_desktop_config.json`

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

**Codex** — `~/.codex/config.toml`

```toml
[mcp_servers.auditory-link]
command = "/Applications/AuditoryLink.app/Contents/MacOS/auditory-link-mcp"
env = { AUDITORY_LINK_RECIPIENT = "codex" }
```

**ChatGPT 데스크탑 / 기타 MCP 클라이언트** — stdio 명령 `auditory-link-mcp`(절대경로)을 등록하면 됩니다.
`AUDITORY_LINK_ENDPOINT`로 `endpoint.json` 경로를 바꿀 수 있고, `AUDITORY_LINK_RECIPIENT`는 승인 창·감사 로그에 표시되는 수신처 별칭입니다.

## MCP 툴 (6개)

| 툴 | 입력 | 반환 |
|---|---|---|
| `get_capabilities` | — | 상태(`capturing`/`stopped`/`waiting_permission`/`error`), 수집 가능 길이, 48 kHz·2ch, 측정/원음 정책, 스펙트로그램 지원, DAW 세션 어댑터 미지원 표시, 대기 중 승인, `client{recipient, registered, require_registered, registered_aliases, config_error}`(v0.2·v0.3), `audio.approval_cooldown_seconds`·`audio.approval_cooldown`(v0.3) |
| `get_session` | — | `session_id`, `snapshot_id`, `observed_at`, `transport`(`playing`/`stopped`/`idle`, `pass_id`), `tracks[]`(**별칭만**: `Main Mix`, `signal_available:false`), `source`, `buffer.available_ms` |
| `measure_range` | `session_id`, `duration_ms`(250~30000, 250 배수, 최대 120창) | `range_id`, `pass_id`, `time_base:"range_start"`, `window_ms:250`, `windows[{start_ms, rms_dbfs[L,R], peak_dbfs[L,R], silent}]` (완전 무음은 `null`) |
| `get_audio` | `session_id`, `range_id`, `duration_ms?`(≤8000, 기본 `min(4000, 구간)`) | **MCP `audio`**(`audio/wav`, 48 kHz 16-bit PCM 스테레오) + 메타(표본화율·채널 순서·프레임 수·sha256·approval_id). 승인 전에는 `APPROVAL_PENDING` |
| `get_spectrogram` | `session_id`, `range_id` | **MCP `image`**(`image/png`, 1024×256, 로그 주파수 30 Hz~24 kHz, −96~0 dBFS, 모노 합산). 원음이 아닌 파생 시각화라 승인 불요 |
| `stop_and_clear` | — | 수집 중지, 30초 버퍼·모든 `range_id`·대기 중 승인 삭제. 재개는 사용자가 메뉴에서 |

오류 코드: `NO_SIGNAL`, `NOT_ENOUGH_AUDIO`, `STALE_RANGE`, `POLICY_DENIED`, `APPROVAL_PENDING`, `UNSUPPORTED`, `TOO_LARGE`, `BAD_REQUEST`, `UNAUTHORIZED`, `RECIPIENT_NOT_REGISTERED`(v0.2), `INTERNAL`, (로컬) `APP_NOT_RUNNING`.

### 응답 예시 — `measure_range`

요청 `{"session_id":"s1","duration_ms":500}`

```json
{
  "version": "0.3", "request_id": "q9", "session_id": "s1", "snapshot_id": "snap-7",
  "range_id": "r42", "pass_id": "p3", "time_base": "range_start",
  "sample_rate_hz": 48000, "duration_ms": 500, "gap": false,
  "channels": ["L", "R"], "window_ms": 250,
  "windows": [
    {"start_ms": 0,   "rms_dbfs": [-18.0, -18.0], "peak_dbfs": [-15.0, -15.0], "silent": false},
    {"start_ms": 250, "rms_dbfs": [-18.0, -24.0], "peak_dbfs": [-15.0, -21.0], "silent": false}
  ]
}
```

완전 무음 창: `{"start_ms":750,"rms_dbfs":null,"peak_dbfs":null,"silent":true}`

### 응답 예시 — `get_audio` 승인 대기 → 전송

```json
// 1차 호출 (isError: true)
{"error":{"code":"APPROVAL_PENDING","message":"원음 전송에는 사용자의 1회 승인이 필요합니다. ... '한 번 허용'을 누른 뒤 30초 안에 같은 요청을 다시 보내세요.",
  "details":{"approval_id":"ap1","expires_at":"2026-12-20T14:30:05.000Z","remaining_seconds":30,"reason":"approval_required","retry_after_approval":true}}}

// 사용자가 앱 승인 창에서 '한 번 허용' → 같은 요청 재호출 (isError: false)
// content: [ {type:"text", text:"{메타 JSON}"}, {type:"audio", data:"<base64 WAV>", mimeType:"audio/wav"} ]
// 메타: format "wav_pcm_s16le", sample_rate_hz 48000, channels ["L","R"], bit_depth 16,
//       frames 24000, duration_ms 500, requested_ms 500, truncated false, wav_bytes 96044,
//       sha256 "...", approval_id "ap1", pass_id "p3", range_id "r42", time_base "range_start"
```

8초 옵션: `duration_ms: 8000` → 384,000프레임 = 1,536,044바이트 → base64 약 2.05 MB. 클라이언트 크기 제한이 있으면 기본 4초(약 1 MB base64)를 쓰세요.

### 로컬 HTTP API

앱 내부 API도 같은 토큰으로 직접 호출할 수 있습니다(모두 `Authorization: Bearer <token>`):

| 메서드 · 경로 | 본문 | 설명 |
|---|---|---|
| `GET /v1/capabilities` | — | 툴 `get_capabilities`와 동일 |
| `GET /v1/session` | — | 툴 `get_session`과 동일 |
| `POST /v1/measure` | `{session_id, duration_ms}` | 측정 + `range_id` 발급 |
| `POST /v1/audio` | `{session_id, range_id, duration_ms?}` | 승인된 원음 WAV JSON(base64 포함) |
| `POST /v1/spectrogram` | `{session_id, range_id}` | 스펙트로그램 PNG JSON(base64 포함) |
| `POST /v1/stop` | `{}` | 중지 및 지우기 |
| `POST /v1/consent/respond` | `{approval_id, decision:"allow"\|"deny"}` | **앱 내부 전용**: 헤더 `X-AuditoryLink-Consent-Key`(메모리에만 존재) 필요. 테스트 모드에서만 `endpoint.json`에 키가 노출됨 |

모든 응답에 `version:"0.3"`과 `request_id`(요청 헤더 `X-AuditoryLink-Request-Id`를 그대로 echo, 없으면 생성)가 들어갑니다. 수신처 별칭은 `X-AuditoryLink-Recipient` 헤더로 전달하며, `range_id`는 만든 수신처만 쓸 수 있습니다.

## 보안 모델 (v0.3에서 지키는 것)

- **로컬 전용**: 서버는 `127.0.0.1` 임의 포트에만 바인딩, Host 헤더 가드(DNS 리바인딩 차단).
- **per-install 토큰**: 첫 실행 때 32바이트 난수 토큰 생성 → `~/Library/Application Support/AuditoryLink/endpoint.json` **0600**(디렉터리 0700). 토큰이 없거나 틀리면 401이며 세션 존재 여부조차 노출하지 않습니다.
- **원음은 매회 1회 승인**(SEC-03): 승인 창은 한 번에 1개, 30초 TTL, **거절이 기본**(Enter=거절), 승인은 정확히 한 번의 전송에만 유효. 거절된 같은 요청은 다시 창을 띄우지 않고 `POLICY_DENIED`. 승인 직전과 전송 직전에 구간·권한을 재검증. '원음 전송 차단(측정만)' 토글 시 `POLICY_DENIED`.
- **메모리 전용**(SEC-04): 오디오는 30초 링 버퍼(11.5 MB)에만 존재. 파일·서버·공개 URL 없음. `중지 및 지우기` 또는 정지 60초 후 폐기.
- **최소 수집**(SEC-02): 48 kHz 스테레오 출력만. 실제 트랙 이름·파일 경로·메모는 다루지 않음. 트랙은 별칭 규칙(`Audio 1`, `MIDI 2`, `Vocal 1`, `Main Mix` …)으로만 표현. 개별 트랙 신호 없음.
- **감사 로그**(SEC-05): `audit.jsonl`(0600)에 시각·이벤트·수신처 별칭·요청 ID·도구명·길이·결과·사유·오류 코드만 7일 보관. 원음·측정값·메시지·파일명은 기록하지 않음.
- **세션 무결성**: 재생 회차(pass)가 바뀌거나 정지·권한 변경 시 이전 `range_id`는 모두 `STALE_RANGE`. 30초 버퍼에서 밀려난 구간도 `STALE_RANGE`. 다른 수신처의 `range_id` 재사용 불가.
- **마이크 대체 금지**: 탭을 만들 수 없으면 마이크로 자동 전환하지 않고 비활성 상태를 표시합니다.
- **수신처 레지스트리(v0.2·v0.3)**: `recipients.json`(0600 디렉터리) 또는 `AUDITORY_LINK_RECIPIENTS`로 별칭 목록을 두고 `require_registered: true`면 미등록 별칭을 403 `RECIPIENT_NOT_REGISTERED`로 거절합니다. 별칭은 대소문자를 무시하고, 설정 파일이 깨져 있으면 fail-closed로 전부 거절하며 `client.config_error`를 노출합니다. 토큰은 여전히 설치 단위 1개입니다.
- **재프롬프트 쿨다운(v0.3)**: 승인 만료·거절 후 60초간 같은 수신처·세션의 원음 재요청은 승인 창 없이 `POLICY_DENIED(approval_cooldown)`로 거절합니다.

## 알려진 한계 (v0.3)

- **DAW 세션 어댑터 없음(스텁)**: Pro Tools PTSL(2022.12+)·Logic 어댑터는 인터페이스만 존재. 그래서 `get_session`의 트랙 목록은 `Main Mix` 1개이며, 재생 상태는 오디오 신호 기반 추정(무음 1초↑ = 정지)입니다. DAW에서의 무간격 탐색·루프 점프는 새 pass로 잡지 못합니다(정지→재생, 정지 1초↑ 후 재생, 소스/세션 변경 시에만 새 pass).
- **서명/공증 없음**: ad-hoc 서명만 되어 있어 Developer ID·notarization·DMG 설치 프로그램이 없습니다.
- **리샘플**: 출력 장치가 48 kHz가 아니면 선형 보간 리샘플(품질 제한)을 쓰고 `resampled:true`로 표시합니다. float32가 아닌 탭 형식은 UNSUPPORTED로 비활성화됩니다.
- **수신처 토큰 분리 없음**: 토큰은 설치 단위 1개이며, 수신처 구분은 헤더 별칭 기준입니다(수신처별 토큰·등록 UI는 v0.2).
- **App Sandbox 미적용**, Core Audio 콜백에서 배열 할당(실시간 오디오 스레드 최적화는 v0.2).
- **스펙트로그램은 원음 승인 없이 제공**(파생 시각화, 모노 합산 0.5L+0.5R). 민감 정책에서는 별도 차단이 필요할 수 있습니다.
- **Live 검증 범위**: 단위·HTTP·MCP 통합 테스트(61개)와 합성 WAV 헤드리스 E2E로 CI에서 검증합니다. 실기는 2026-12-20 원희 님 MacBook Air(macOS 27.2.1, CRD 원격)에서 **Core Audio 시스템 출력 탭 실제 캡처 → `measure_range` 이론값 일치(peak [0.0, −6.02] dBFS, RMS [−3.01, −9.03] dBFS) → `APPROVAL_PENDING` → 승인 창 표시 → 30초 만료**까지 확인했습니다. 승인 창 버튼에 대한 원격 클릭이 반응하지 않아 **승인 후 `get_audio` 반환과 라이브 `get_spectrogram`은 미검증**입니다(합성 E2E에서는 통과). 항목별 상태표와 남은 확인 절차는 [`docs/VERIFICATION.md`](docs/VERIFICATION.md).
- **승인 창 반복 재프롬프트**: 같은 요청을 반복 폴링하면 30초 만료 뒤 새 승인 창이 다시 뜹니다(만료 후 pending이 비워지고 다음 요청이 새 pending을 만들기 때문). cooldown 억제는 다음 사이클 후보.

## 테스트 · CI (2026-12-21 검증됨 — v0.2)

- 다운로드: [GitHub Release v0.2.0](https://github.com/WONHEEJANG/auditory-link/releases/tag/v0.2.0) — `AuditoryLink-0.2.0-macOS.zip` (ad-hoc 서명)
- 이전: [Release v0.1.0](https://github.com/WONHEEJANG/auditory-link/releases/tag/v0.1.0)
- CI: `.github/workflows/ci.yml`, **macos-15** (macOS 15.8.3 · Swift 6.1.2 · Xcode 16.4). 최신 통과 run: [Actions run 50640817487](https://github.com/WONHEEJANG/auditory-link/actions/runs/50640817487) (커밋 `7f30799`) — `swift build` → `swift test`(**61개 0 실패**, 27.3 s) → `scripts/make-app.sh` → `scripts/ci-selftest.sh` → `scripts/bench-selftest.sh`(QA-07) → 아티팩트 `AuditoryLink-0.2.0-macOS`.
- `swift test` — 61개 XCTest: 링 버퍼, QA-03 피크·RMS 정확도, 완전 무음 null, WAV 헤더·8초 384,000프레임, 스펙트로그램 PNG, pass 변경·60초 폐기·버퍼 밀려남 `STALE_RANGE`, 승인 TTL·단일성·거절 유지, 감사 로그, endpoint 0600, 토큰 401, MCP stdio E2E + v0.2 수신처 레지스트리 5개(`RecipientRegistryTests`).
- 헤드리스 E2E(`ci-selftest.sh` + `ci_driver.py`): 실제 `AuditoryLink` 바이너리 + 실제 `auditory-link-mcp` stdio로 6개 툴 전체 흐름 — `APPROVAL_PENDING` → 허용 → WAV 192,044 B → 재요청 `APPROVAL_PENDING` → 거절 `POLICY_DENIED` → 스펙트로그램 PNG 12,406 B → 9000 ms `TOO_LARGE` → `stop_and_clear` 후 `NO_SIGNAL`/`STALE_RANGE`.
- **QA-07 벤치**(`bench-selftest.sh`): 헤드리스 합성 입력에서 8초 `measure_range` 100회 — **p50 5.03 ms · p95 7.91 ms · p99 12.4 ms · max 18.3 ms** (오류 0, 기준 p95 ≤ 500 ms).
- 검증 현황표(QA-01~07, 실기 기록 포함): [`docs/VERIFICATION.md`](docs/VERIFICATION.md)

```bash
# 로컬에서 같은 헤드리스 E2E·벤치 실행 (macOS)
bash scripts/ci-selftest.sh
bash scripts/bench-selftest.sh
```

## 디렉터리

```
Sources/AuditoryLinkCore/   라이브러리: RingBuffer · Analyzer · WAVCodec · Spectrogram · SessionEngine · Policy · RecipientRegistry · AuditLog · Endpoint · LocalHTTPServer · AuditoryLinkServer · MCPEngine · DAWSession(스텁)
Sources/AuditoryLinkApp/    메뉴 막대 앱(SwiftUI MenuBarExtra) · CoreAudioTapEngine · ConsentWindow · SyntheticFeeder · HeadlessRunner
Sources/auditory-link-mcp/  stdio MCP 서버 실행 파일
Tests/AuditoryLinkCoreTests/ XCTest 단위·통합 테스트
scripts/                    make-app.sh · ci-selftest.sh · ci_driver.py · bench-selftest.sh · bench_measure.py
docs/                       PRD-v1.1.md · MCP_SETUP.md · VERIFICATION.md
mcp/                        Claude Desktop · Codex 설정 예시
```

## 로드맵

- **v0.3 (다음 사이클 후보)**: Pro Tools PTSL 어댑터(실제 transport·탐색·루프·트랙 별칭), Logic Pro/REAPER 어댑터, 수신처별 토큰·등록 UI, 승인 창 원격 입력/버튼 문제 해결·재프롬프트 cooldown, 실기에서 승인 후 WAV·스펙트로그램 확인, Developer ID 서명 + 공증 DMG, 실시간 IO 스레드 무할당.
- **v0.4+**: 미터 플러그인(Auditory Cortex 3층), 팀 정책 배포·감사 내보내기, Windows(WASAPI loopback).

## English summary

Auditory Link is a macOS 14.2+ menu bar app plus a local stdio MCP server. It taps system audio output with Core Audio process taps (never the microphone), keeps only the last 30 s of 48 kHz stereo audio in memory, and exposes six MCP tools to existing AI agents: `get_capabilities`, `get_session`, `measure_range` (250 ms peak/RMS dBFS windows with `range_id`), `get_audio` (48 kHz 16-bit PCM WAV as MCP `audio`, one-time user approval required for every transfer, 30 s TTL, default deny, 4 s default / 8 s max), `get_spectrogram` (1024×256 log-frequency PNG as MCP `image`, derived visualisation without approval), and `stop_and_clear`. The loopback HTTP API is protected by a per-install bearer token stored in a 0600 `endpoint.json`; ranges are bound to recipient, session and playback pass (stale after pass change, stop, or buffer eviction); audit logs keep only metadata for 7 days. Track names are never transmitted — only aliases (`Audio 1`, `MIDI 2`, `Main Mix`). v0.2 adds a recipient registry with optional default-deny for unregistered aliases (403 `RECIPIENT_NOT_REGISTERED`, `recipients.json` / `AUDITORY_LINK_RECIPIENTS`), a state-reflecting menu bar icon, a richer consent window (recipient, tool, range, duration, countdown), and a QA-07 latency benchmark (CI: 100 x 8 s measure_range, p50 5.03 ms / p95 7.91 ms). Live Core Audio tap capture was verified on a MacBook Air (macOS 27.2.1): real system output measured peak [0.0, -6.02] dBFS / RMS [-3.01, -9.03] dBFS; approval-click and post-approval WAV/spectrogram live paths remain unverified (see docs/VERIFICATION.md). v0.1 ships stub DAW adapters (Pro Tools PTSL / Logic), ad-hoc signing, and a headless synthetic-WAV self-test that CI runs on macOS.

Build: `swift build && swift test && bash scripts/make-app.sh`. License: MIT.
