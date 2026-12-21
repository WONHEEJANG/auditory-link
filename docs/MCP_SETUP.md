# MCP 설정 가이드 — Auditory Link v0.7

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
  - DAW 데이터는 앱(`AuditoryLink`) 쪽 설정을 따릅니다: `AUDITORY_LINK_DAW_PROJECT`(예: `/path/song.rpp`·`song.als`·`Song.logicx`), `AUDITORY_LINK_DAW_ADAPTER`, `AUDITORY_LINK_REAPER_WEB_URL`/`_PORT`, `AUDITORY_LINK_ABLETON_OSC=1`, `AUDITORY_LINK_PTSL_BRIDGE`, 또는 `~/Library/Application Support/AuditoryLink/daw.json`. MCP 프로세스 자체는 별도 설정이 필요 없고, 앱이 실행 중이면 같은 로컬 API(`/v1/session`, `/v1/track`, `/v1/midi`)를 통해 자동으로 전달됩니다.
- `auditory-link-mcp --version` / `--help`로 버전·사용법 확인.
- **연결이 안 될 때**: `auditory-link-mcp --doctor`를 실행하면 `endpoint.json`(존재·0600)·앱 프로세스·HTTP API·캡처 상태/권한·공유 정책·승인 대기·DAW 어댑터·MCP 클라이언트 설정을 표로 점검하고 해결 가이드를 출력합니다(오류 시 종료 코드 1). 메뉴막대 앱의 "자가 진단" 섹션과 "진단 복사" 버튼도 같은 요약을 보여줍니다.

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
`get_capabilities`, `get_session`, `get_track_detail`, `get_midi_notes`, `measure_range`, `analyze_range`, `compare_ranges`, `get_audio`, `get_spectrogram`, `stop_and_clear` 10개 툴이 보이면 연결된 것입니다.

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
# → {"id":1,"jsonrpc":"2.0","result":{"capabilities":{...},"protocolVersion":"2025-06-18","serverInfo":{"name":"auditory-link","version":"0.6.0"},...}}
```

에이전트에게 물어보는 예:

> “Auditory Link로 방금 마지막 8초에서 오른쪽 채널이 작아진 구간 있는지 250 ms 창으로 알려줘.”
> “방금 재생한 거 클리핑은 없어? 모노로 합쳤을 때 위상 어때? 몇 LUFS야, 어느 대역이 제일 세?”

에이전트가 `get_capabilities → get_session → measure_range(8000)` 순으로 호출하고, 믹스 진단은 같은 `range_id`로 `analyze_range`를 부릅니다. 원음이 필요하면 `get_audio`를 부르며 이때 메뉴 막대에 승인 창이 뜹니다.

## 승인 흐름 요약

1. `get_audio` 첫 호출 → `isError:true`, `error.code = APPROVAL_PENDING`, `details.approval_id`, `expires_at`.
2. 사용자가 메뉴 막대의 Auditory Link 승인 창에서 **한 번 허용** 클릭(30초 내, 기본 선택은 거절).
3. 에이전트가 같은 인자로 `get_audio` 재호출 → MCP `audio`(WAV) + 메타.
4. 같은 승인으로 다시 호출하면 새 승인 창이 뜹니다(1회성). 거절된 요청은 `POLICY_DENIED`를 유지합니다.

## DAW 데이터 툴 (v0.4)

DAW 어댑터가 연결되면(`get_capabilities.session_adapter.daw_session_supported == true`) 아래 순서로 세션 전체를 조회할 수 있습니다.

1. `get_session` (기본 `detail:"summary"`) → `daw{tempo·박자표·샘플레이트·플레이헤드·선택·루프·마커·마스터 버스·라이브 트랜스포트}` + `tracks[]`(id·index·name·type·mute/solo/arm·volume_db·pan·color·라우팅·플러그인 이름·센드/클립 수·MIDI 노트 수).
2. `get_session {detail:"full", track_ids:[...]}` → 플러그인 체인(제조사·포맷·바이패스·파라미터), 센드(대상·레벨 dB·pre/post), 클립(이름·시작/길이·뮤트·MIDI/오디오), 오토메이션 레인 요약.
3. `get_track_detail {track_index:2, include_notes:true}` → 한 트랙의 플러그인 파라미터 전체·오토메이션 커브 포인트·클립·MIDI 노트.
4. `get_midi_notes {track_index:2, start_beat:0, end_beat:16, limit:500}` → `[pitch, velocity, startBeat, durationBeats, channel]` 배열·페이징.

어댑터 미연결 시 `get_session`은 `Main Mix` 별칭 1개와 `daw:null`을 돌려주고, `get_track_detail`/`get_midi_notes`는 `UNSUPPORTED(no_daw_adapter)` 오류를 돌려줍니다. 원음(`get_audio`) 승인 흐름은 v0.3과 동일합니다.

## v0.5 참고 — 새 세션 필드
`get_session` 응답의 `daw`에 `tempo_map`(REAPER 템포 맵), `media`·`bundled_midi`(Logic 번들)가 추가될 수 있고, 트랙 `frozen`·`track_delay_raw`·`track_delay_is_sample_based`, 클립 `warp_mode`·`pitch_semitones`·`sample_rate_hz`, 파라미터 `normalized`가 포함될 수 있습니다. 기존 필드는 그대로입니다. 메뉴 막대 "수신처" 섹션에서 수신처 별칭과 "등록된 수신처만 허용"을 편집하면 `~/Library/Application Support/AuditoryLink/recipients.json`에 저장됩니다.

## 믹스 진단 툴 `analyze_range` (v0.6)

`measure_range`가 돌려준 `range_id`를 그대로 넘기면 파생 측정 결과(원음 아님 → **승인 불요**, `measure_only` 정책에서도 동작)를 JSON으로 돌려줍니다.

```json
{"session_id":"s1","range_id":"r42"}
```

응답 주요 필드:

| 필드 | 내용 |
|---|---|
| `levels` | `peak_dbfs{L,R,max}`, `rms_dbfs{L,R,overall}`, `crest_factor_db`, `headroom_db`, `clipped_samples`(｜x｜≥1.0), `dc_offset{L,R}` |
| `dynamics` | 250 ms 창 `window_count`, `silent_windows`, `rms_dbfs_min/max`, `rms_range_db` |
| `stereo` | `phase_correlation`(−1..1), `mono_sum_loss_db`, `stereo_balance_db`, `side_mid_ratio_db` |
| `loudness` | `standard:"ITU-R BS.1770-4"`, `integrated_lufs`, `momentary_max_lufs`, `gating_blocks`, `used_blocks` (400 ms 미만 구간은 null + `warnings`) |
| `spectrum` | `bands[{id, hz_low, hz_high, energy_dbfs, share_pct}]` (sub/bass/low_mid/mid/high_mid/presence/brilliance/air), `centroid_hz`, `dominant_band`, `spectral_frames_analyzed` |
| `flags` | `clipping_detected`, `low_headroom`, `negative_phase_correlation`, `low_phase_correlation`, `dc_offset`, `stereo_imbalance`, `silent_range` |
| `summary` / `method` | 한 줄 요약 / 계산 기준(임계값 포함) |

모든 수치는 관측값이고 원인 추정을 포함하지 않습니다. 해석과 조언은 에이전트가 맡습니다.
