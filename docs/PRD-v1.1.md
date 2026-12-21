# Auditory Link PRD v1.1 — 변경점 중심 개정 노트

- 원문: `Auditory Link PRD v1.0` (2026-12-20, 10쪽) — 제품 정의·사용 흐름·FR-01~12·MCP·SEC·QA 골격은 그대로 유지합니다.
- 이 문서는 **v1.0 검토 메모와 v0.1 구현 결과로 달라진 점만** 기록합니다. (구현: `auditory-link` v0.1, 2026-12-20)

## 1. 한 장 요약 — v1.0 → v1.1

| # | 항목 | v1.0 | v1.1 (v0.1 구현) | 근거 |
|---|---|---|---|---|
| 1 | MCP 툴 수 | 4개 (`get_capabilities`, `get_session`, `measure_range`, `get_audio`) | **6개** — `get_spectrogram`(비전 PNG), `stop_and_clear` 추가 | `audio` 콘텐츠 블록을 받지 않는 클라이언트가 많음; FR-07 중지를 에이전트가 수행 가능 |
| 2 | 원음 길이 | 최대 8초 | **기본 `min(4초, 구간)`, 옵션 최대 8초**(`duration_ms`, 250 단위). 8초 = 384,000프레임 = 1,536,044 B → base64 약 2.05 MB | 클라이언트 크기 제한 |
| 3 | 수신처 인증 | 로컬 연결·등록 수신처(개념) | **per-install Bearer 토큰**(32 B 난수, `endpoint.json` 0600·디렉터리 0700), 127.0.0.1 바인딩, Host 헤더 가드, 미인증 401(존재 여부 미노출). 승인 응답은 앱 내부 `consent key` 필요 | `SEC-01` 구체화 |
| 4 | 트랙 정보 | 트랙 별칭·유형 | **별칭 규칙 고정**: `TrackAliasRule(rawType, index)` → `Audio N`·`MIDI N`·`Bus N`·`Vocal N`·`Drums N`·`Guitar N`·`Bass N`·`Keys N`·`Main Mix`. 어댑터 미연결(v0.1)은 `Main Mix` 1개, `signal_available:false` | `FR-09`·`SEC-02` |
| 5 | 승인 대기 오류 | `BUSY`(승인 대기 중) | **`APPROVAL_PENDING`**으로 통일. 동일 인자 재호출은 같은 `approval_id` 반환, 다른 요청은 `APPROVAL_PENDING` + 기존 `approval_id` 안내. 거절된 같은 요청은 창을 다시 띄우지 않고 `POLICY_DENIED`(user_denied) 유지, 새 구간은 새 창 | `QA-06` "대기 창은 한 개" |
| 6 | 48 kHz 외 | 48 kHz 스테레오 L/R 메인만 | 출력 장치가 48k 외면 **선형 리샘플 후 48k로 정규화 + `resampled:true` 표기**. float32 아님/탭 생성 실패는 `UNSUPPORTED` 또는 비활성. **마이크 대체 금지 유지** | `FR-08` |
| 7 | 재생 회차(pass) 감지 | 탐색·루프·재시작마다 새 회차 | v0.1은 오디오 휴리스틱: **무음 1초↑ = 정지**(뒤쪽 무음 trim, 정지 중 버퍼는 60초간 측정 가능), 새 재생·소스/세션 변경·중지 시 새 pass + epoch 증가로 이전 `range_id` 전부 `STALE_RANGE`. 무간격 탐색·루프는 v0.2 DAW 어댑터에서 | `FR-05`·`FR-10`·`FR-11` |
| 8 | 오류 코드 | 7개 | `+ BAD_REQUEST(400)`, `UNAUTHORIZED(401)`, `NOT_FOUND(404)`, `INTERNAL(500)`, (MCP 로컬) `APP_NOT_RUNNING` | 구현 |
| 9 | 감사 로그 | 시각·수신처·요청 ID·도구·길이·결과, 7일 | 필드 확정: `ts, event, tool, recipient, request_id, duration_ms, result, reason, error_code` — 원음·측정값·메시지·파일명 없음. 0600, 7일 경과 시 기동/기록 시점에 삭제 | `SEC-05` |
| 10 | 스펙트로그램 | (없음) | **파생 시각화**로 분류 — 원음 1회 승인 불요, "측정값 + 스펙트로그램 + 별칭 / 원음 매회 승인"이 기본 공유 범위. 1024×256 PNG, 로그 주파수 30 Hz~24 kHz, −96~0 dBFS, 모노 합산(0.5L+0.5R). 1 kHz 사인 1초 구간 실측 PNG 12.4 KB(base64 16.5 KB) — 목표 50 KB 이하 충족 | 검토 메모 ① |
| 11 | 요금제 | 미정 | 힌트: **개인 무료 / 팀·스튜디오 유료 / 엔터프라이즈**(§6) | 사업 모델 |
| 12 | 어댑터 | Pro Tools PTSL | v0.1은 `DAWSessionProvider` 프로토콜 + Pro Tools PTSL·Logic 스텁(`isConnected=false`). v0.2에서 PTSL 실연결 | 로드맵 |

## 2. MCP 계약 v0.1 (확정)

모든 응답: `version:"0.3"`(v0.3 기준; 최초 확정 시 `"0.1"`), `request_id`(요청 헤더 `X-AuditoryLink-Request-Id` echo, 없으면 생성).

### 2.1 툴

| 툴 | 입력 | 성공 필드 | 비고 |
|---|---|---|---|
| `get_capabilities` | — | `state`, `capture{active,source{kind,name,sample_rate_hz,source_sample_rate_hz,resampled,channels}}`, `session{session_id,pass_id,snapshot_id,transport}`, `buffer{max_duration_ms:30000,available_ms}`, `measurement{window_ms:250,max_windows:120,max_duration_ms:30000}`, `audio{policy,requires_one_time_approval,approval_ttl_seconds:30,default_duration_ms:4000,max_duration_ms:8000,format:"wav_pcm_s16le",sample_rate_hz:48000,channels:["L","R"],bit_depth:16,available}`, `spectrogram{width:1024,height:256,mime_type:"image/png",requires_approval:false}`, `session_adapter{daw_session_supported:false,per_track_signal:false,track_aliases_only:true}`, `pending_approval` | `state` ∈ `capturing·stopped·waiting_permission·error` |
| `get_session` | — | `session_id`, `snapshot_id`, `observed_at`, `transport{state,playing,pass_id,pass_opened_at,last_audio_at}`, `tracks[{alias,type,signal_available:false}]`, `track_count`, `source`, `capture_state`, `buffer`, `session_adapter`, `notes` | 트랙 별칭만 |
| `measure_range` | `session_id`, `duration_ms`(250~30000, 250 배수, ≤120창) | `range_id`, `pass_id`, `snapshot_id`, `time_base:"range_start"`, `sample_rate_hz:48000`, `duration_ms`, `gap:false`, `channels:["L","R"]`, `window_ms:250`, `windows[{start_ms,rms_dbfs,peak_dbfs,silent}]` | **요청 시점의 마지막 재생 프레임 기준 고정**. 완전 무음 창은 `rms_dbfs:null, peak_dbfs:null, silent:true`; 한 채널만 무음이면 배열 원소 `null`. dBFS = 20·log10(정규화 최대 절댓값 / 제곱평균 제곱근), 소수 둘째 자리. 구간은 복사본이 아니라 회차 내 절대 프레임 오프셋 참조 |
| `get_audio` | `session_id`, `range_id`, `duration_ms?`(250~8000, 250 배수) | MCP `audio`(`audio/wav`) + 메타: `format`, `sample_rate_hz:48000`, `channels:["L","R"]`, `bit_depth:16`, `frames`, `duration_ms`, `requested_ms`, `truncated`, `range_duration_ms`, `time_base:"range_start"`, `wav_bytes`, `sha256`, `approval_id`, `pass_id`, `recipient` | 생략 시 `min(4000, range_duration_ms)`. 요청이 구간보다 길면 구간 길이로 잘라 보내고 `truncated:true`. 8000 초과 → `TOO_LARGE`. **매 전송 1회 승인** |
| `get_spectrogram` | `session_id`, `range_id` | MCP `image`(`image/png`) + `width:1024,height:256,bytes,duration_ms,freq_axis{scale:"log",min_hz:30,max_hz:24000},time_axis,db_range:[-96,0],channel_mode:"mono_mix_0.5L+0.5R",requires_approval:false` | 파생 시각화, 승인 불요, 같은 수신처·회차 규칙 적용 |
| `stop_and_clear` | — | `stopped:true, cleared:true, state:"stopped"` | 버퍼·구간·대기 승인 모두 폐기. 사용자가 메뉴에서 '수집 재개' 전까지 대기 |

### 2.2 HTTP 상태 매핑

| 코드 | HTTP | 발생 조건 | 복구 동작(권장) |
|---|---|---|---|
| `NO_SIGNAL` | 409 | 수집 중지/권한 없음/탭 없음 | 앱 상태 확인, 수집 재개 |
| `NOT_ENOUGH_AUDIO` | 409 | 재생량 부족(`details.available_ms`, `available_windows`)·정지 60초 후 폐기 | 가능 길이 안내 후 다시 재생 |
| `STALE_RANGE` | 410 | 존재하지 않는 구간, pass/세션 변경, 버퍼 밀려남(`reason`), 다른 수신처 재사용(`recipient_mismatch`) | get_session → measure_range |
| `POLICY_DENIED` | 403 | '측정만' 정책(`measure_only_policy`), 거절(`user_denied`), 만료(`approval_expired`), 재프롬프트 쿨다운(`approval_cooldown`, v0.3: `retry_after_seconds`·`cooldown_until`·`previous_reason`·`retryable:true`) | 측정값만 사용 / 쿨다운은 `retry_after_seconds` 뒤 재시도 |
| `APPROVAL_PENDING` | 409 | 승인 창 대기 중(`details.approval_id`, `expires_at`, `remaining_seconds`, `retry_after_approval`) 또는 다른 요청 대기(`another_request_pending`) | 사용자 안내 후 같은 인자 재호출(30초 내) |
| `UNSUPPORTED` | 422 | 지원하지 않는 형식·기능 | 가능한 형식 조회 |
| `TOO_LARGE` | 413 | measure > 30 s 또는 get_audio > 8 s | 더 짧게 요청 |
| `BAD_REQUEST` | 400 | 인자 누락·단위 위반(250 배수 아님 등) | 인자 수정 |
| `UNAUTHORIZED` | 401 | 토큰 없음/틀림/Host 불일치 | endpoint.json 재확인 |
| `NOT_FOUND` | 404 | 없는 경로·승인 ID | — |
| `INTERNAL` | 500 | PNG 렌더 실패 등 | — |
| `APP_NOT_RUNNING` | (MCP 로컬) | endpoint.json 없음·앱 미실행·연결 거부 | 앱 실행 안내 |

### 2.3 승인 상태 기계 (v1.0 'BUSY' 대체)

```
requestAccess(req) ─┬─ measureOnly ──────────────────────────▶ POLICY_DENIED(measure_only_policy)
                    ├─ deniedRequest == req ────────────────▶ POLICY_DENIED(user_denied)   # 같은 요청 재프롬프트 금지
                    ├─ grant == req && 유효 ───────────────▶ GRANTED (1회 소비)
                    ├─ pending == req && 유효 ─────────────▶ APPROVAL_PENDING(같은 approval_id)
                    ├─ pending != req && 유효 ─────────────▶ APPROVAL_PENDING(another_request_pending, 기존 id)
                    ├─ pending 만료 && 같은 req ───────────▶ POLICY_DENIED(approval_expired) + 쿨다운 시작
                    ├─ (recipient,session) 쿨다운 중 ──────▶ POLICY_DENIED(approval_cooldown)  # 새 창 없음 (v0.3)
                    └─ 그 외 ─────────────────────────────▶ 새 승인 창 1개(apN, TTL 30초)
resolve(ap, allow, now) ─ allow && now ≤ expiry ▶ grant(=같은 만료 시각) / deny ▶ deniedRequest=req + 쿨다운 / now > expiry ▶ expired + 쿨다운
```
- 승인 창은 앱 UI(NSWindow, `거절` 기본 · `한 번 허용`)에서만 조작. HTTP `/v1/consent/respond`는 메모리 전용 `consent key`가 있어야 하며, 테스트 모드(`AUDITORY_LINK_TEST_MODE=1`)에서만 `endpoint.json`에 키가 노출됩니다.
- 승인 **직전**(구간 검증)과 **전송 직전**(구간·정책 재검증) 확인. 승인 후 구간이 stale이면 `STALE_RANGE`, 전송 0건.
- **재프롬프트 쿨다운(v0.3)**: 만료·거절 시 같은 (recipient, sessionId)에 60초 쿨다운. 동일 요청 거절 고정(`user_denied`)이 우선하고, 다른 수신처·세션은 무영향, 종료 후 새 창(새 `approval_id`). 승인 성공·`stop_and_clear`·세션/pass 변경(epoch)·정책 모드 변경 시 해제. `get_capabilities.audio.approval_cooldown_seconds=60`, `audio.approval_cooldown`은 `null` 또는 `{until, remaining_seconds, reason}`.

## 3. 수집·동기화 규칙 보강

- **버퍼**: 48 kHz 스테레오 float32, 1,440,000프레임(30초, 11.52 MB), 재생 중 프레임만 기록. 재생 중 1초 미만의 무음은 보존(내부 무음 창은 `null`로 측정), 1초 이상 무음이면 정지로 보고 뒤쪽 무음을 trim. 정지 후 60초에 자동 폐기.
- **정지 중 측정 허용**: "후렴 재생 → 정지 → 2분 뒤 질문" 시나리오는 60초 내라면 그대로 측정 가능(PRD p3 03~04).
- **구간 ID**: `rN` 전역 증가, `pass_id`(`pN`)+`session_id`(`sN`)+epoch에 묶임. `recipient` 일치 필수. 30초 버퍼에서 밀려난 구간은 `STALE_RANGE(buffer_overwritten)`.
- **세션**: 앱 시작/수집 재개/소스 변경 시 `sN` 증가. `snapshot_id`는 전송 상태·pass·소스 변화마다 증가. `observed_at`은 응답 시각(UTC ISO-8601, ms).
- **탭**: 기본 `CATapDescription(stereoGlobalTapButExcludeProcesses: [자기 프로세스])`, 프로세스 선택 시 `CATapDescription(stereoMixdownOfProcesses: [대상])`. private aggregate, `kAudioAggregateDeviceTapAutoStartKey:false`(무음에도 콜백 수신), 메인 서브디바이스 = 기본 출력. 샘플레이트는 탭 형식이 아니라 **집계 장치 nominal rate** 기준(Bluetooth에서 탭 형식이 오래된 값을 주는 사례).
- **권한**: 콜백이 3초 이상 없으면 `waiting_permission` 표시. '권한 확인'은 시스템 설정(개인정보 보호 및 보안 › 화면 및 시스템 오디오 녹음)을 열고 2초 후 다시 시도.

## 4. 보안 요구사항 매핑 (v0.1 구현)

| ID | v0.1 구현 | 테스트 |
|---|---|---|
| SEC-01 접근 | 127.0.0.1 무작위 포트, Bearer 토큰 상수시간 비교, Host 가드, 401은 내용 없음 | `ServerTests.testAuthAndRequestIdEcho`, `EndpointTests` |
| SEC-02 최소화 | 48 kHz 스테레오만, 별칭 규칙, 실제 트랙명·경로 없음, 감사·오류 문구에 파일명 없음 | `DAWTests`, `AuditLogTests` |
| SEC-03 원음 | 매회 1회 승인·30 s TTL·기본 거절·단일 창·거절 유지·승인 직전/직송 직전 재검증·measure_only 토글 | `PolicyTests`, `ServerTests.testFullAudioApprovalFlow`, `testApprovalExpiryProducesPolicyDenied` |
| SEC-04 저장 | 메모리 링 버퍼만, 파일·서버·URL 없음, 중지·정지 60초 폐기, 종료 시 endpoint 삭제 | `SessionEngineTests`, `ServerTests.testStopAndClearThenResumeWithNewSession` |
| SEC-05 감사 | JSONL 0600, 7일 보존, 원음·측정값·메시지 제외 | `AuditLogTests` |

## 5. QA 매핑 (v1.0 §09)

| 항목 | v0.1 검증 | 상태 |
|---|---|---|
| QA-01 연결 | 옵션에서 KB/MB·KB/MB 토글 오프너 실제 라우팅 없음 (v0.1 무음 간격 휴리스틱, 실기 필요) | △ 실기 필요 |
| QA-02 격리 | 자기 앱 제외 global tap / 프로세스 탭 (실기 필요) | △ 실기 필요 |
| QA-03 측정 | 합성 1 kHz 사인 L=1.0, R=0.5 → 피크 L 0.00 dBFS, R −6.02 dBFS ±0.2; RMS −3.01/−9.03 ±0.2; 완전 무음 null | ✅ XCTest (`AnalyzerTests`, `ServerTests`) |
| QA-04 원음 | 8초 384,000프레임 WAV 헤더·크기(1,536,044 B)·채널 순서·피크 비율 −6.02 dB — HTTP/JSON + MCP stdio E2E | ✅ XCTest + CI `ci_driver.py` (모델 입력 단계는 클라이언트 몫) |
| QA-05 수명 | 반복 pass 10회, stop_and_clear, 60초 폐기, 승인 도중 무효화, 버퍼 밀려남 | ✅ XCTest |
| QA-06 권한 | 허용·거절·만료·미등록 키·중복 요청·승인 후 재시도(1회성) | ✅ XCTest + CI |
| QA-07 성능 | 8초 측정 응답 500ms 이내 목표(구현: 복사+120창 계산, 실기 미측정), 무음 중 녹음 중단 0건(정지 시 append 안 함) | △ 실기 벤치 필요 |

**CI 검증 결과(2026-12-20, macos-15 · Swift 6.1.2 · Xcode 16.4)**: `swift build` ✓ · `swift test` **54개 0 실패** ✓ · release 앱 번들(ad-hoc 서명, 1.6 MB, zip 524 KB) ✓ · 합성 WAV 헤드리스 E2E(실제 `AuditoryLink` 바이너리 + 실제 `auditory-link-mcp` stdio 프로세스) ✓. QA-01·02·07의 실기 항목(Core Audio 탭 라이브 캡처)은 맥북 잠금 화면으로 중단되어 미검증.

## 6. 요금제 힌트 (변경 추가)

| 플랜 | 대상 | 포함(안) |
|---|---|---|
| **개인 무료** | 개인 제작자·홈 스튜디오 | 로컬 측정·스펙트로그램·원음 1회 승인, 48 kHz 스테레오 1소스, 감사 7일 |
| **팀·스튜디오 유료** (좌석/월) | 상업 스튜디오 | 중앙 공유 정책 배포, 수신처 등록·수신처별 토큰, 감사 로그 내보내기·보존 연장, 다중 Mac 관리, DAW 어댑터(Pro Tools PTSL 등) |
| **엔터프라이즈** (연간 계약) | 사내 IT·보안 | SSO/MDM 배포, DLP·SIEM 연동, 장기 감사 보관, 커스텀 정책(부서·프로젝트별), 전담 지원·SLA |

가격·과금 단위는 파일럿(4주) 후 확정. 고객사 기존 AI 사용료는 별도 부담(원 PRD p2 유지).

## 7. 로드맵 (v0.1 이후)

- **v0.2**: Pro Tools PTSL 어댑터(실제 transport·선택·루프·정지, 트랙 별칭 목록), Logic Pro/REAPER 어댑터, 수신처별 토큰·등록 UI, Developer ID 서명+공증 DMG, 실시간 IO 스레드 무할당, 8초 옵션 UI/문서 고도화, 스펙트로그램 공유 범위 토글.
- **v0.3**: 미터 플러그인(Auditory Cortex 3층), 팀 정책 콘솔, Windows WASAPI loopback.
- **범위 밖 유지**: 자체 AI 모델·채팅창·DAW 편집·다중 앱 혼합·파일 클라우드 보관·전사.

## 8. v0.1 구현 파일 ↔ 요구사항

| 요구사항 | 구현 |
|---|---|
| FR-01~07 상태·승인·중지 | `AppState.swift`, `MenuBarView.swift`, `ConsentWindow.swift`, `Policy.swift`, `AuditoryLinkServer.swift` |
| FR-08 출력 탭 | `CoreAudioTapEngine.swift` (global-exclude-self / process), `AppState.startCapture` |
| FR-09 세션(스텁) | `DAWSession.swift` (`TrackAliasRule`, `ProToolsSessionStub`, `LogicSessionStub`) |
| FR-10 버퍼 | `RingBuffer.swift`, `SessionEngine.swift` |
| FR-11 구간/회차 | `SessionEngine.swift` (`measureRange`, `validateRange`) |
| FR-12 측정 | `Analyzer.swift` |
| MCP·HTTP | `MCPEngine.swift`, `LocalHTTPServer.swift`, `auditory-link-mcp/main.swift` |
| WAV·스펙트로그램·감사 | `WAVCodec.swift`, `Spectrogram.swift`, `AuditLog.swift` |
| 테스트 | `Tests/AuditoryLinkCoreTests/*`, `scripts/ci-selftest.sh`, `scripts/ci_driver.py` |

## 9. v0.2 구현 변경점 (2026-12-21 · 커밋 `7f30799`)

v0.1 최종본(`d931a22`) 이후 2차 사이클. 실기 검증 재시도와 함께 아래 4개를 구현·테스트·배포했다.

| # | 항목 | 내용 | 근거 |
|---|---|---|---|
| 1 | 수신처 레지스트리·기본 거부 | `RecipientRegistry`(새 파일): `~/Library/Application Support/AuditoryLink/recipients.json`(`require_registered`, `recipients[]`) 또는 `AUDITORY_LINK_RECIPIENTS`·`AUDITORY_LINK_REQUIRE_REGISTERED`. 켜져 있으면 미등록 별칭(헤더 없음 → `unknown-client` 포함)은 **403 `RECIPIENT_NOT_REGISTERED`**(감사 `reason:"recipient_not_registered"`), 기본은 v0.1과 동일하게 열려 있음. `audit.log`의 `consent` 항목에 수신처 기록. | SEC-01·02·05 |
| 2 | 상태 반영 메뉴 막대·승인 창 | `AppState.menuBarSymbol`: 승인 대기 `hand.raised.fill` / 재생 중 `waveform` / 신호 없음 `waveform.path` / 권한·오류 `exclamationmark.triangle` / 중지 `waveform.slash` / 준비 `hourglass`. 승인 창 480×288: 수신처 헤더, 남은 시간(≤5초 빨강), `get_audio`·세션·구간·길이(ms) 표기. | FR-06·QA-06 |
| 3 | QA-07 성능 벤치 | `scripts/bench_measure.py` + `scripts/bench-selftest.sh`: 헤드리스 합성 WAV(16초)에서 `POST /v1/measure {duration_ms:8000}` 100회, p50/p95/p99/max 출력, p95 > 500 ms 또는 오류 시 exit 1. CI 실측 **p50 5.03 · p95 7.91 · p99 12.4 · max 18.3 ms**, 오류 0. | QA-07 |
| 4 | 버전·CI·문서 | `ALVersion "0.2"`, MCP 0.2.0, 앱 0.2.0, 아티팩트 `AuditoryLink-0.2.0-macOS`. CI에 벤치 스텝 추가. `docs/VERIFICATION.md`(QA-01~07 상태표·실기 기록) 신설, README v0.2 절 갱신. 테스트 61개(수신처 5개 추가). | — |

### 9.1 실기 검증 결과 (2026-12-20, MacBook Air macOS 27.2.1, CRD 원격)

- **확인됨**: 앱 실행 → 시스템 오디오 녹음 권한 허용 → `state:"capturing"`(source `system_output`, 48 kHz, 리샘플 없음) → `afplay` 441 Hz 사인(L 풀/R −6.02 dB) 재생 중 `transport.playing`, pass p1 → `measure_range 1000 ms` 4창 `peak [0.0, -6.02]`, `rms [-3.01, -9.03]` dBFS(이론값 일치) → 반복 재생 시 새 pass(p2 p4) → `POST /v1/audio` 409 `APPROVAL_PENDING`(ap3, TTL 30 s) → 승인 창 표시("unknown-client에 최근 1초…", s1/r3) → 30초 만료 → 감사 로그 `approval_expired`.
- **미검증**: 승인 창 「한 번 허용」 버튼이 CRD 원격 클릭에 반응하지 않아 승인 후 `get_audio` 200(WAV)과 라이브 `get_spectrogram` 미확인(원인 미확정; 앱 메인 스레드는 정상 idle). 프로세스 지정 탭(개별 앱 격리)과 DAW 실세션도 미실시.
- **운영 메모**: 동일 요청 반복 폴링 시 30초 만료마다 새 승인 창이 다시 뜸 → 다음 사이클에서 cooldown 검토. 앱 종료는 맥 메뉴 막대에서 직접.

## 10. v0.3 구현 변경점 (2026-12-21 · 3차 사이클)

v0.2 이후, 실기에서 확인된 승인 창 원격 클릭 무반응과 반복 재프롬프트를 중심으로 4개를 구현했다. 툴 6개 이름/스키마·오류 코드·version 규칙은 유지하고 버전만 `0.3`/`0.3.0`으로 올렸다.

| # | 항목 | 내용 | 근거 |
|---|---|---|---|
| 1 | 승인 창 입력 신뢰성 | `FirstMouseHostingView.acceptsFirstMouse`, `ConsentNSWindow`(canBecomeKey/Main), `makeKeyAndOrderFront`+`NSApp.activate` 유지, 버튼 최소 44pt·전체 폭·`contentShape(Rectangle())`, Esc(`.cancelAction`)·Return(`.defaultAction`) 모두 거절, 「한 번 허용」 키보드 단축키 없음, 식별자 `consent-deny`/`consent-allow`, 창 닫기·타임아웃 거절 | 실기 CRD 클릭 4회 무반응 |
| 2 | 재프롬프트 쿨다운 60초 | `ALApprovalCooldownSeconds=60`, `PolicyManager(cooldown:)` 주입, 만료(requestAccess·resolve 양 경로)·거절 시 (recipient, sessionId) 쿨다운, 중에는 403 `POLICY_DENIED` + `approval_cooldown` details + 감사 로그, 동일 요청 `user_denied` 고정 우선, 해제 조건(승인·stop/epoch·정책 변경), capabilities·MCP 안내, 서버 `policyNow` 시계 주입 | §2.2·§2.3 |
| 3 | SEC 마감 | 별칭 소문자 정규화·대소문자 무시 매칭, `recipients.json` 파싱 실패/객체 아님/타입 오류 시 fail-closed + `client.config_error`(파일 없음은 열린 기본값), 감사 로그 5MB 초과 시 7일 기준 정리·오래된 줄 제거·손상 줄 제거·0600 | SEC-01·02·05 |
| 4 | 버전·문서 | `ALVersion "0.3"`, MCP 0.3.0, 앱 0.3.0, 아티팩트 `AuditoryLink-0.3.0-macOS`, PRD §2.2·§2.3·§10, VERIFICATION, README, `docs/agent/DONE.md`·`PROGRESS.md`. 태그는 피클 검수 후 | — |

## 11. v0.4 구현 변경점 (2026-12-21 · 4차 사이클)

v0.3 이후, 「에이전트가 DAW의 모든 데이터를 받을 수 있게」 하라는 요구에 따라 세션 스키마·MCP 툴·실제 DAW 어댑터를 확장했다. 프로토콜 버전은 `ALVersion "0.4"`, MCP 서버 `0.4.0`, 앱 번들 `0.4.0`이다. 원음 승인·쿨다운·토큰·0600·수신처 레지스트리·fail-closed 등 기존 안전 계약은 그대로다.

### 11.1 MCP 툴 (6개 → 8개)

| 툴 | 입력 | 반환(요약) | 비고 |
|---|---|---|---|
| `get_capabilities` | — | 기존 필드 + `session_adapter{daw, daw_session_supported, rich_session_supported, per_track_signal:false, track_aliases_only, active_adapter, connected_adapter, live, supported_adapters, adapters[], supported_data[], detail_tools[], stubs:[], config{}, note}` | `adapters[]`는 REAPER·Ableton·Logic·Pro Tools 4개의 상태(`connected/state/source/project_path/live/message/diagnostics/data_capabilities`) |
| `get_session` | `detail?: "summary"\|"full"`(기본 `summary`), `track_ids?: string[]`(트랙 id·1-based index·이름) | 기존 `session_id/snapshot_id/observed_at/transport/source/capture_state/buffer` + `detail` + `tracks[]` + `track_count` + `daw_track_count` + `daw{}` + `session_adapter` | 어댑터 연결 시 `tracks[]`는 리치 트랙 객체, `daw{}`는 세션 전역. 미연결 시 기존 `Main Mix` 별칭 1개·`daw:null` |
| `get_track_detail` | `track_id` \| `track_index`(1부터) \| `track_name` 중 하나, `include_notes?`(기본 false), `note_limit?`(1~5000, 기본 500), `clip_id?`, `start_beat?`, `end_beat?`, `max_automation_points?`(0~2000, 기본 200) | `track{id,index,name,alias,type,muted,soloed,armed,volume_db,volume_raw,pan,color,input_routing,output_routing,parent_id,folder_depth,peak_db,plugins[],sends[],clips[],automation[],...}`, `include_notes=true`이면 `notes_columns/notes/notes_returned/notes_has_more/notes_next_offset` | 연결 없음 → 422 `UNSUPPORTED(reason=no_daw_adapter)`, 트랙 없음 → 404 `NOT_FOUND(available_tracks)`. 감사 로그 `tool:"get_track_detail", result:"ok"`(내용 미기록) |
| `get_midi_notes` | `track_id` \| `track_index` \| `track_name`, `clip_id?`, `start_beat?`, `end_beat?`, `offset?`(기본 0), `limit?`(1~5000, 기본 1000) | `track{id,index,name,type,alias}`, `total_notes`, `matched_notes`, `offset`, `limit`, `returned`, `has_more`, `next_offset`, `columns:["pitch","velocity","startBeat","durationBeats","channel"]`, `notes:[[pitch,velocity,startBeat,durationBeats,channel],…]` | `startBeat`는 프로젝트 타임라인 기준 박(4분음표=1.0), `channel`은 1부터. 범위 필터는 노트 겹침 기준(`start+duration > start_beat`, `start < end_beat`). 감사 로그 메타만 |
| `measure_range` / `get_audio` / `get_spectrogram` / `stop_and_clear` | 변경 없음 | 변경 없음 | v0.3 계약 유지 |

로컬 HTTP API에는 대응 경로 `POST /v1/session`(같은 옵션), `POST /v1/track`, `POST /v1/midi`가 추가되었고, `GET /v1/session`은 `detail:"summary"` 기본값으로 유지된다. 모든 기존 경로·오류 코드·상태 코드는 그대로다.

### 11.2 리치 `DAWSession` 스키마

- **세션 전역 (`daw{}`)**: `adapter`, `daw_name`, `daw_version`, `source`(`project_file`·`reaper_web_remote`·`ableton_osc`·`ptsl_bridge`), `live`, `project_name`, `project_path`, `format`(`rpp`·`als`·`logicx`·`ptsl`), `tempo_bpm`, `time_signature{numerator,denominator}`, `sample_rate_hz`, `playhead{beat,seconds,timecode,sample,bar,beat_in_bar}`, `selection{start_beat,end_beat,start_seconds,end_seconds}`, `loop{enabled,start_beat,end_beat,start_seconds,end_seconds}`, `markers[{id,name,kind(\"marker\"|\"region\"|\"locator\"),position_beats,position_seconds,end_beats,end_seconds,color}]`, `master{}`(볼륨 dB·피크 dB·팬·뮤트/솔로·색·플러그인 체인·오토메이션), `track_count`, `returned_track_count`, `transport{state,playing,recording}`, `warnings[]`.
- **트랙 (`tracks[]`)**: `id`, `index`(1-based), `name`, `alias`, `type`(`audio`·`midi`·`instrument`·`bus`·`folder`·`return`·`master`·`unknown`), `muted`, `soloed`, `armed`, `volume_db`, `volume_raw`, `pan`(−1~1), `color`(`#rrggbb`), `input_routing`, `output_routing`, `parent_id`, `folder_depth`, `peak_db`(라이브 브리지가 보고할 때), `signal_available:false`, `plugin_count`, `plugin_names[]`, `send_count`, `clip_count`, `midi_note_count`, `automation_lane_count`.
  - `detail:"full"`(또는 `get_track_detail`)에서 추가: `plugins[{name,manufacturer,format,bypassed,offline,is_instrument,custom_name,file,preset_name,parameter_count,parameters[{index,name,value,min,max,default,unit}],parameters_truncated}]`, `sends[{destination,destination_track_id,destination_index,level_db,level_raw,mode(\"post_fader\"|\"pre_fader\"|\"pre_fx\"),pre_fader,muted}]`, `clips[{id,name,type(\"audio\"|\"midi\"),start_beats,length_beats,start_seconds,length_seconds,muted,looped,location(\"arrangement\"|\"session\"),source_file,color,note_count}]`(최대 500개, 초과 시 `clips_truncated`), `automation[{id,name,target_id,enabled,point_count,min,max,mean,first,last}]`. `get_track_detail`은 오토메이션 `points[{time_beats,time_seconds,value,shape}]`를 `max_automation_points`까지 포함하고 `points_truncated`를 표시한다.
  - `detail:"summary"`는 토큰 절약을 위해 `plugins`·`sends`·`automation` 전체를 생략하고 `plugin_names`·개수·클립 요약(`id,name,type,muted,start_beats,length_beats`)만 담는다.
- **MIDI 노트**: `[pitch, velocity, startBeat, durationBeats, channel]` 5원소 배열. 클립 노트는 타임라인 박으로 환산해 트랙 노트로 합치며, 클립 id·이름은 필터용 메타로만 보관한다. 노트 배열은 `get_track_detail(include_notes)`와 `get_midi_notes`에서만 반환한다.

### 11.3 DAW 어댑터 지원표

| 어댑터 | 실제 파싱원 | 추출 데이터 | 라이브 상태 | 미지원/한계 |
|---|---|---|---|---|
| **REAPER** (`reaper`) | `.rpp` 텍스트 프로젝트 파서(`RPPParser`+`REAPERProjectParser`) | 프로젝트 헤더(버전·TITLE), `TEMPO`(BPM·박자표), `SAMPLERATE`, `CURSOR`(플레이헤드), `SELECTION`/`LOOP`(선택·루프), `MARKER`(마커·리전 쌍), `MASTER_VOLUME`/`MASTERMUTESOLO`/`MASTER_FX`/`MASTERFXLIST`(마스터 버스·플러그인), `TRACK`(GUID·NAME·PEAKCOL 색·VOLPAN 볼륨dB/팬·MUTESOLO·REC 암/입력 라우팅·ISBUS 폴더 깊이/부모·MAINSEND/HWOUT 출력 라우팅), `FXCHAIN`(`VST`/`VSTi`/`VST3`/`AU`/`AUi`/`JS`/`CLAP`/`LV2`/`DX` 이름·제조사(괄호)·포맷·BYPASS·`PRESETNAME`, JS 슬라이더 `sliderN`, `PARMENV` 파라미터 이름·최소/최대/기본값·커브), `VOLENV`/`PANENV`/`MUTEENV`/`WIDTHENV`/`MASTER*ENV`(오토메이션 레인·`PT` 포인트), `ITEM`(`POSITION`/`LENGTH`/`MUTE`/`LOOP`/`NAME`/`COLOR`, `SOURCE WAVE`의 `FILE`, `SOURCE MIDI`의 `HASDATA` PPQ·`E`/`e` 이벤트를 delta tick 누적해 note-on/off 매칭 → `[pitch,velocity,startBeat,durationBeats,channel]`), `AUXRECV`(수신 트랙 기준 → 송신 트랙의 `sends`로 역매핑: 대상·레벨 dB·pre/post/모드·뮤트) | **Web Remote HTTP API**: `GET http://127.0.0.1:<port>/_/;TRANSPORT;BEATPOS;NTRACK;TRACK;MARKER;REGION;GET/REPEAT` 응답(탭 구분) 파싱 — `TRANSPORT`(playstate·위치·repeat), `BEATPOS`(풀 비트 위치·마디·박자표), `TRACK`(이름·flags 비트: 폴더/선택/FX/뮤트/솔로/암, 볼륨 linear→dB, 팬, 피크 dB×10, 색), `MARKER`/`REGION` 목록, `GET/REPEAT` | 웹 인터페이스는 REAPER Preferences → Control/OSC/web에서 켜야 함(기본 포트 8080). REAPER MIDI는 프로젝트 단일 템포로 박 환산(템포 맵 없음 — `IGNTEMPO` 무시). 플러그인 바이너리 상태(base64) 내부 파라미터는 해석하지 않고 `PARMENV`·JS 슬라이더만 파라미터 목록에 반영. 라이브만 연결 시 템포·플러그인·클립·MIDI 없음 |
| **Ableton Live** (`ableton`) | `.als` gzip 압축 XML 파서(`DAWGzip` → `XMLParser` 트리 → `AbletonProjectParser`) | `Ableton` Creator에서 버전, `MainTrack`/`MasterTrack` Mixer `Tempo`/`TimeSignature`(201=4/4 인코딩 해석, `TimeSignatureNumerator/Denominator` 우선), `Tracks`의 `AudioTrack`/`MidiTrack`/`GroupTrack`/`ReturnTrack`: `Id`, `Name`(UserName 우선), `Color`, `TrackGroupId`(parent), `Mixer` Volume(linear→dB)·Pan·Speaker/TrackActivator(뮤트)·SoloSink·`Sends`(활성 센드만: 레벨·리턴 트랙 대상·`SendsPre` 있으면 pre/post), 라우팅 `AudioInputRouting`/`MidiInputRouting`/`AudioOutputRouting`/`MidiOutputRouting`, `DeviceChain` Devices(내장 디바이스 이름·On 바이패스·`Manual` 숫자 파라미터 / `PluginDevice`·`AuPluginDevice` VST3·VST·AU 이름·제조사·DeviceType·`ParameterList` ParameterName/ParameterValue), `MainSequencer` 배열 클립 `MidiClip`/`AudioClip`(Time·Duration·Disabled·Loop·Name·Color·SampleRef 경로) + 세션 슬롯 `ClipSlotList/ClipSlot/ClipSlot/Value`, `MidiClip` Notes/KeyTracks/KeyTrack의 `MidiKey`·`MidiNoteEvent`(Time·Duration·Velocity·IsEnabled), `AutomationEnvelopes`(PointeeId→믹서/디바이스 파라미터명 매핑, Float/Bool/EnumEvent; −63072000 초기점 제외), `Locators`, `Transport`(LoopOn/LoopStart/LoopEnd/CurrentTime), `TimeSelection`(AnchorTime/EndTime), 마스터 버스 | **AbletonOSC**: UDP `host:11000`로 `/live/song/get/tempo`, `signature_numerator/denominator`, `current_song_time`, `is_playing`, `song_length`, `loop`, `loop_start`, `loop_length`, `track_names`, 각 트랙 `/live/track/get/{volume,panning,mute,solo,arm} <index>` 질의 → 응답(OSC 1.0 인코딩·디코딩, `UDPOSCTransport`)을 세션에 병합. 첫 템포 질의 무응답이면 즉시 중단 | `.als`에 프로젝트 샘플레이트 없음(`sample_rate_hz:null`). AbletonOSC는 별도 Remote Script 설치 + `AUDITORY_LINK_ABLETON_OSC=1`/`daw.json` 필요. 라이브만 연결 시 플러그인·클립·MIDI·오토메이션·로케이터 없음. 세션 클립 노트는 클립 내 상대 박(타임라인 위치 없음) |
| **Logic Pro** (`logic`) | `.logicx` 번들(폴더형 `Project/Project.logicx` 포함): `Resources/ProjectInformation.plist`, `Alternatives/<nnn>/MetaData.plist`, `Alternatives/<nnn>/DisplayState.plist` | `LastSavedFrom`(Logic 버전), `VariantNames`, `BeatsPerMinute`, `SampleRate`, `SongSignatureNumerator/Denominator`, `NumberOfTracks`, `DisplayState`의 트랙 이름 배열(휴리스틱, 없으면 `Track N` 자리 표시) | **실행 중 Logic 감지**: `NSWorkspace` 실행 앱에서 `com.apple.logic10`/`com.apple.logicpro` 확인 + `/usr/sbin/lsof -p <pid> -Fn`으로 열린 `.logicx` 경로 추출 | 바이너리 `ProjectData`(플러그인·믹서·클립·MIDI·오토메이션·플레이헤드)는 미파싱. 재생/템포 라이브 브리지 없음 |
| **Pro Tools** (`pro-tools`) | PTSL 명령/응답 매핑(`PTSLCommandMap`: `GetSessionName`, `GetSessionSampleRate`, `GetSessionLength`, `GetTrackList`(pagination_request), `GetTransportState`, `GetTransportArmed`, `GetPlaybackModes`, `GetTimelineSelection`, `GetMemoryLocations`) + 로컬 JSON 브리지(`PTSLHTTPBridgeTransport`: `POST {command, request}` → `{response}`) | 세션명·샘플레이트·트랙 목록(이름·유형 audio/midi/bus·뮤트/솔로/암)·트랜스포트 상태·루프 모드·타임라인 선택·메모리 로케이션(마커/리전)·세션 길이 | 브리지 응답을 라이브 상태로 반영(`live:true`) | PTSL은 gRPC/protobuf라 Swift gRPC 런타임을 번들하지 않고 사용자 제공 로컬 JSON 브리지를 전제한다. 미설정/미연결 시 `diagnostics{requirements, commands, pro_tools_process_running, error, command_map}` 반환. 템포·박자표·플러그인·클립·MIDI는 매핑 범위 밖 |

**자동 감지 매니저 (`DAWManager`)**:
- 설정 우선순위: (1) `adapter` 명시(`reaper`/`ableton`/`logic`/`pro-tools`), (2) `projectPath` 확장자·헤더 스니핑(`.rpp` 텍스트·gzip `.als`·`.logicx` 번들), (3) 설정 없으면 자동 프로브 순서 REAPER Web Remote(`http://127.0.0.1:8080`) → AbletonOSC(UDP 11000) → Logic 실행 프로세스/열린 프로젝트 → Pro Tools PTSL 브리지.
- 설정원: 환경 변수 `AUDITORY_LINK_DAW_PROJECT`·`AUDITORY_LINK_DAW_ADAPTER`·`AUDITORY_LINK_REAPER_PROJECT`·`AUDITORY_LINK_ABLETON_PROJECT`·`AUDITORY_LINK_LOGIC_PROJECT`·`AUDITORY_LINK_REAPER_WEB_URL`·`AUDITORY_LINK_REAPER_WEB_PORT`·`AUDITORY_LINK_ABLETON_OSC`·`AUDITORY_LINK_ABLETON_OSC_HOST/PORT/REPLY_PORT`·`AUDITORY_LINK_PTSL_BRIDGE`·`AUDITORY_LINK_DAW_CONFIG`, 또는 `~/Library/Application Support/AuditoryLink/daw.json`(`adapter`, `projectPath`, `reaperProject`, `abletonProject`, `logicProject`, `reaperWebURL`, `reaperWebPort`, `abletonOSCEnabled`, `abletonOSCHost`, `abletonOSCPort`, `abletonOSCReplyPort`, `ptslBridgeURL`). `daw.json`이 깨져 있으면 `config.error`에 기록하고 나머지 설정으로 계속 동작한다.
- 프로젝트 파일은 경로·mtime·size 키로 파싱 결과를 캐시하고, 라이브 브리지 상태는 매 요청 병합한다.

### 11.4 보안·프라이버시 메모 (v0.4)

- **로컬 전용·읽기 전용**: DAW 데이터(트랙/플러그인/MIDI 등)는 `127.0.0.1` Bearer 토큰 인증과 Host 가드를 통과한 로컬 클라이언트에만, 사용자가 지정한 프로젝트 파일 또는 로컬 브리지에서 읽기 전용으로 제공한다. DAW 상태를 변경하는 명령은 보내지 않는다.
- **별칭 전용에서 확장됨**: 어댑터 미연결 시 기존처럼 `Main Mix` 별칭만 제공한다. 어댑터 연결 시 트랙 이름·프로젝트 경로·플러그인 이름·클립 이름·MIDI 노트 등 프로젝트 메타데이터를 에이전트에 전달한다(원희 님의 "DAW의 모든 데이터" 요구). 원음 오디오는 v0.3과 동일하게 매회 1회 승인(30초 TTL·거절 기본·60초 쿨다운) 없이는 0건 전송.
- **감사 로그**: `get_track_detail`·`get_midi_notes` 호출은 `tool`·`recipient`·`request_id`·`result`만 기록하고 노트·플러그인·경로 내용은 기록하지 않는다(SEC-05 유지).
- **외부 연결 없음**: DAW 브리지 통신은 모두 루프백(127.0.0.1 HTTP/UDP)만 사용한다.

### 11.5 검증 (v0.4)

- XCTest 픽스처: `.rpp` 텍스트 프로젝트(글로벌·마스터·마커/리전·트랙 4개·FXCHAIN VST3/AU/JS·PARMENV·VOLENV2·ITEM WAVE/MIDI E/e 이벤트·AUXRECV·폴더), gzip `.als` XML 프로젝트(AudioTrack/MidiTrack/GroupTrack/ReturnTrack·Mixer·Sends·Devices(VST3·내장)·MidiClip/KeyTracks/Notes·배열/세션 클립·AutomationEnvelopes·Locators·Transport·TimeSelection·MainTrack Tempo/TimeSignature), `.logicx` 번들(ProjectInformation/MetaData/DisplayState plist), 가짜 REAPER Web Remote HTTP 응답, 가짜 AbletonOSC 응답(실제 OSC 인코딩/디코딩 경유), 가짜 PTSL 전송 계층 — 모두 실제 파싱 → `DAWSession` → HTTP → MCP JSON-RPC `get_session`/`get_track_detail`/`get_midi_notes`까지 테스트한다.
- 헤드리스 E2E(`scripts/ci-selftest.sh` + `ci_driver.py`): 실제 `AuditoryLink` 바이너리와 `auditory-link-mcp` stdio가 `scripts/fixtures/selftest_project.rpp`를 파서 읽어 8개 툴 전체 흐름(세션·트랙 상세·MIDI 페이징·기존 측정/원음/스펙트로그램)을 통과한다.
- 실기: 실제 REAPER/Ableton/Logic/Pro Tools 세션과의 라이브 검증은 이번 사이클에서 하지 않았다(합성 픽스처·가짜 전송 계층 검증).

## 12. v0.5 구현 변경점 (2026-12-21 · 5차 사이클)

v0.4 계약(툴 8개 이름/스키마, 오류 코드, 원음 승인·60초 쿨다운·수신처 fail-closed·0600)은 그대로 두고, 어댑터 데이터 정밀도와 메뉴막대 수신처 관리를 보강했다. 버전 `0.5`, MCP `0.5.0`, 앱 `0.5.0`.

### 12.1 REAPER 템포 맵 (`DAWReaper.swift`, `DAWModels.swift`)
- `<TEMPOENVEX>` 의 `PT <time_sec> <bpm> <shape>` 포인트로 **구간별 일정 템포 맵**(`DAWTempoMap`)을 구성. 루트 `TEMPO`는 기본(첫 세그먼트) BPM. BPM≤0·비유한·정렬되지 않은 포인트는 방어적으로 정리(같은 시각은 나중 값 우선, 0초 포인트가 없으면 기본 BPM으로 보충).
- seconds→beats는 세그먼트별 적분(Σ Δt × BPM/60), beats→seconds는 그 역함수. 적용 대상: CURSOR/SELECTION/LOOP, MARKER·리전, 오토메이션 포인트(`PARMENV`·`VOLENV*`·`PANENV*` 등), ITEM 시작/길이(초→박), MIDI 노트(박 자체는 틱/PPQ 그대로, 초 환산만 맵 반영), Web Remote 라이브 병합 playhead/마커.
- 세션 JSON: `daw.tempo_map` 배열(`{time_seconds, beat, bpm, shape}` — 세그먼트 시작점, 첫 항목 0s·0beat·기본 BPM). 맵이 없으면 `null`(기존 단일 템포 동작과 수치 동일 — 회귀 0). `tempo_bpm`은 첫 세그먼트 BPM.
- `DAWSession.beats(fromSeconds:)`/`seconds(fromBeats:)`가 tempoMap이 2점 이상일 때 맵을 사용.

### 12.2 Ableton `.als` 샘플레이트·추가 필드 (`DAWAbleton.swift`, `DAWModels.swift`)
- `.als`에는 세트 샘플레이트 필드가 없다. `SampleRef/DefaultSampleRate`(실제 오디오 파일 레이트)가 있으면 첫 값을 `sample_rate_hz`로 노출하고, 없으면 `null` + `warnings` 안내, 여러 값이면 첫 값 사용 + `warnings`에 목록. 추측·기본값 고정 없음.
- 추가 필드: 트랙 `frozen`(Freeze), `track_delay_raw`·`track_delay_is_sample_based`(TrackDelay), 오디오 클립 `warp_mode`(WarpMode), `pitch_semitones`(PitchCoarse + PitchFine/100), `sample_rate_hz`(SampleRef DefaultSampleRate).
- 오토메이션/파라미터 매핑: MainTrack의 Tempo/TimeSignature/Volume/Pan `AutomationTarget` Id를 전역 맵에 등록해 트랙의 `AutomationEnvelope`이 `Tempo` 등 읽을 수 있는 이름으로 해석. `MidiControllerRange{Min,Max}`가 있는 파라미터는 `normalized`(0..1) 값을 함께 노출(`DAWPluginParameter.normalizedValue`).

### 12.3 Logic `.logicx` 내장 미디어/MIDI (`DAWLogic.swift`, `DAWModels.swift`)
- `LogicMediaScanner`: 번들 내 `Media/` 폴더 파일 전체와 번들 어디든의 `.mid`/`.midi`/`.smf` 파일을 열거(상대 경로·이름·kind audio/midi/other·size). 심링크는 따라가지 않고 목록에서 제외, 번들 밖 경로 가드, 목록 상한 500개(`truncated`), MIDI 파일 읽기 상한 5MB.
- `SMFFileParser`: 표준 MIDI 파일(포맷 0/1/2) 요약 — `format`, `ticks_per_quarter_note`(또는 `smpte_division`), `track_count`, `total_notes`, `duration_seconds`, `tempos`(`tick, seconds, bpm`), `time_signatures`(`tick, seconds, numerator, denominator`), 트랙별 `event_count`·`note_count`·`min_pitch`·`max_pitch`·`channels`·`first_note_seconds`·`last_note_end_seconds`. 러닝 스테이터스·노트온 vel 0 오프·SMPTE 디비전·템포 메타(µs/quarter) 처리, 템포 없으면 120 BPM 가정을 명시.
- 손상/잘린 SMF·과대 파일은 세션을 실패시키지 않고 해당 파일만 요약에서 제외 + `warnings`에 사유. `.logicx` 번들 아님·Alternatives 없음·MetaData 읽기 실패는 기존처럼 `invalidFormat`/`parse_error` 진단(기대 레이아웃 포함).
- 세션 JSON: `daw.media`(`count`, `audio_count`, `midi_count`, `other_count`, `truncated`, `files[]`)와 `daw.bundled_midi`(`count`, `total_notes`, `files[]`) — Logic 어댑터에서만. `session_adapter.adapters[logic].diagnostics`에 `media_file_count`·`bundled_midi_count`, `data_capabilities`에 `media`·`bundled_midi` 추가. `ProjectData` 바이너리는 계속 미파싱.

### 12.4 메뉴막대 수신처 관리 (`MenuBarView.swift`, `AppState.swift`, `RecipientRegistry.swift`, `AuditoryLinkServer.swift`)
- `RecipientRegistry`에 `source`(`default`|`file`|`environment`)·`environmentOverridden`·`encodedJSON()`·`save(home:registered:requireRegistered:)`(정규화·중복 제거, 0600 원자적 쓰기) 추가. `capabilities.client`에 `source`·`environment_overridden` 노출.
- 서버 `recipients`는 잠금 보호 계산 프로퍼티 + `updateRecipients(_:)`로 런타임 교체 가능.
- 메뉴막대 팝오버에 "수신처" 섹션: 출처 표시, `recipients.json` 손상 오류 강조, "등록된 수신처만 허용" 토글, 별칭 목록·삭제(✕)·추가(TextField+추가 버튼), env 우선 안내·비활성화, 저장 결과 안내. 편집 즉시 파일 저장 → 서버 레지스트리 갱신.

### 12.5 검증 요약
- XCTest v0.5 신규: REAPER 템포 맵 5 + `DAWTempoMap`/세션 JSON 3, Ableton 6(v0.5 픽스처 확장), Logic 미디어/SMF 7 + SMF 단위 4(with), RecipientRegistry 3 — 전체 테스트 수와 CI 결과는 `docs/VERIFICATION.md` §6.

## 13. v0.6 구현 변경점 (2026-12-21 · 6차 사이클 — 유저 중심 개선)

v0.5 계약(툴 8개·오류 코드·원음 승인·쿨다운·수신처 fail-closed·0600)과 DAW 어댑터는 그대로 두고, **AI 에이전트가 DAW 소리를 실무적으로 진단할 수 있게** 믹스 진단 툴 `analyze_range`를 추가했다. 프로토콜 `0.6`, MCP `0.6.0`, 앱 `0.6.0`.

### 13.1 배경 — 왜 이 툴인가
- 유저(1인 엔지니어·프로듀서·Claude/Codex/Muse 사용자)가 AI에게 실제로 묻는 것은 "피크가 몇 dBFS인가"보다 **"클리핑·헤드룸은 괜찮은가, 모노로 합쳤을 때 위상이 무너지지 않는가, 어느 대역이 지배적인가(저역 뭉침/치찰음), 라우드니스는 몇 LUFS인가, 다이내믹이 무너지지 않았는가"**다.
- 기존 `measure_range`는 250 ms 창별 peak/RMS dBFS만 제공하고, `get_spectrogram`은 시각화(모노 합산)만 제공했다. `analyze_range`는 같은 `range_id` 오디오에서 **관측된 수치만** 계산해 반환한다(원인 추정·추측 없음, `AGENTS.md` 유지).
- 원음이 아니므로 `get_spectrogram`과 같은 파생 측정 범위다: 같은 수신처·회차 규칙, **원음 승인 불요**, `measure_only` 정책에서도 허용. 감사 로그는 `tool:"analyze_range"`, `result`, `duration_ms` 메타만 기록한다.

### 13.2 MCP 툴 9개 — `analyze_range`
- 입력: `session_id`, `range_id` (둘 다 필수). HTTP `POST /v1/analyze`.
- 성공 응답 공통: `version:"0.6"`, `request_id`, `session_id`, `range_id`, `pass_id`, `snapshot_id`, `duration_ms`, `sample_rate_hz`, `channels`, `requires_approval:false`, `note`, `summary`(한 줄 요약 문자열), `method`(계산 기준).
- `levels`: `peak_dbfs{L,R,max}`·`rms_dbfs{L,R,overall}`·`crest_factor_db`·`headroom_db`·`clipped_samples`(｜x｜ ≥ 1.0, 0 dBFS 표본 수)·`dc_offset{L,R}`. `overall` RMS·crest는 두 채널 파워 평균 기준.
- `dynamics`: 250 ms 창별 `window_count`·`silent_windows`·`rms_dbfs_min/max`·`rms_range_db`.
- `stereo`: `phase_correlation`(−1..1 피어슨 상관)·`mono_sum_loss_db`(모노 합 (L+R)/2 파워 vs 스테레오 파워, dB)·`stereo_balance_db`(L−R RMS dB)·`side_mid_ratio_db`(사이드 (L−R)/2 vs 미드 (L+R)/2 에너지 비 dB).
- `loudness`: **ITU-R BS.1770-4** — 48 kHz K-weighting 2단 바이쿼드(고역 셸프 + RLB 고역 통과), 400 ms 블록 75 % 오버랩(100 ms 스텝), 절대 게이트 −70 LUFS → 상대 게이트 −10 LU. `integrated_lufs`·`momentary_max_lufs`·`block_ms:400`·`overlap_pct:75`·`gating_blocks`·`used_blocks`. 400 ms 미만 구간은 `integrated_lufs:null` + `warnings:["range_shorter_than_400ms_loudness_null"]`.
- `spectrum`: Hann 2048점 FFT(hop 1024, 최대 512프레임 균등 샘플, 모노 합산 0.5L+0.5R) → 8밴드 `bands[{id, hz_low, hz_high, energy_dbfs, share_pct}]` (sub 20–60, bass 60–250, low_mid 250–500, mid 500–2000, high_mid 2000–4000, presence 4000–6000, brilliance 6000–12000, air 12000–20000 Hz) + `centroid_hz` + `dominant_band` + `band_edges_hz`.
- `flags`(결정론적 임계값 조건): `silent_range`, `clipping_detected`(clipped_samples>0), `low_headroom`(headroom<1 dB), `negative_phase_correlation`(상관<0), `low_phase_correlation`(0≤상관<0.2), `dc_offset`(｜mean｜>0.001), `stereo_imbalance`(｜밸런스｜>3 dB).
- `get_capabilities.analysis`: `{supported, tool:"analyze_range", requires_approval:false, requires_range:true, metrics[], loudness_standard:"ITU-R BS.1770-4", fft_size:2048, bands[]}` 추가.
- 오류: 같은 `validateRange` 규칙 — 없는/만료/다른 수신처/회차 변경 → 410 `STALE_RANGE`, 인자 누락 → 400 `BAD_REQUEST`. `measure_range`가 만든 `range_id`를 그대로 사용한다.

### 13.3 검증 기준 (테스트로 고정한 기준값)
- 1 kHz 사인 L=R=0.5(1 s): peak −6.02 dBFS, RMS −9.03, crest 3.01, headroom 6.02, 상관 1.0, 모노 손실 0, LUFS −6.02.
- 1 kHz 사인 L=1.0·R=0.5: overall RMS −5.05, crest 5.05, 밸런스 +6.02 dB, 모노 손실 −0.46 dB, 사이드/미드 −9.54 dB, LUFS −2.04.
- 역상 L/R: 상관 −1.0, 모노 손실 null, `negative_phase_correlation`.
- BS.1770-4 기준점: 997 Hz 0 dBFS 단일 채널 → −3.01 LUFS, 듀얼 모노 → 0.0 LUFS, −20 dB(진폭 0.1) 듀얼 모노 → −20.0 LUFS.
- 밴드/센트로이드: 40 Hz→sub, 100 Hz→bass, 1 kHz→mid, 8 kHz→brilliance(점유율 >90 %).
- 무음 → `silent_range`, 모든 수치 null·`clipped_samples:0`; 풀스케일 상수 DC → `clipping_detected`·`low_headroom`·`dc_offset`.

### 13.4 온보딩 — 메뉴막대 MCP 연결 도우미
- `MCPConfigSnippets`(Core): Claude Desktop용 `mcpServers.auditory-link` JSON, Codex용 `[mcp_servers.auditory-link]` TOML, 기타 클라이언트용 JSON을 현재 번들 경로(`/Applications/AuditoryLink.app/Contents/MacOS/auditory-link-mcp`)로 생성.
- 메뉴막대 팝오버 "MCP 연결" 섹션: `Claude Desktop` · `Codex` · `기타 JSON` 버튼 → 클립보드 복사 + "복사됨" 표시, 설정 파일 경로(`~/Library/Application Support/Claude/claude_desktop_config.json`, `~/.codex/config.toml`) 안내.
- `MCPConfigSnippetsTests` 3개(JSON 파싱·명령 경로·수신처 환경변수, TOML 섹션·경로).

## 14. v0.7 구현 변경점 (2026-12-21 · 7차 사이클 — Logic 맥락 보강·A/B 비교·자가 진단)

v0.6 계약(툴 9개·오류 코드·원음 승인·쿨다운·수신처 fail-closed·0600)은 그대로 두고, 실사용 Logic 프로젝트의 맥락 부족·믹스 A/B 비교 수요·연결 실패 시 진단 부재를 해결했다. 프로토콜 `0.7`, MCP `0.7.0`, 앱 `0.7.0`.

### 14.1 Logic Pro 프로젝트 맥락 보강 (`DAWLogic.swift`, `DAWModels.swift`)
- **문제**: Logic Pro 13.0.1은 `DisplayState.plist`에 트랙 이름을 저장하지 않는다(표시는 화면/스크린셋 상태만). 기존 파서는 `Track 1..N` 자리표시 + warning만 냈다. 실사용 `Nacre.logicx`(8트랙)에서 `Track 1..8`이 나와 "보컬/베이스 밸런스" 같은 질문에 답할 수 없었다.
- **ProjectData 읽기 전용 파서(`LogicProjectDataParser`)**:
  - 파일 = 24 B 헤더(`23 47 C0 AB` 매직) + 36 B 헤더 레코드의 연속. 레코드: 태그 4 B(파일에는 역순 저장, 예 `qeSM`→읽을 때 `MSeq`), classId u16@+6, payloadSize u32@+0x1C, 페이로드는 +0x24부터. 레코드 워크가 파일 끝에 정확히 닿아야 `formatValid:true`.
  - **트랙 이름**: `MSeq` 레코드 중 classId `0x17`(노트 시퀀스)의 이름 필드(record+0x34: u16 길이 + UTF-8, 최대 400 B, NFC 정규화)를 순서대로 수집. 컨테이너/자리표시 이름(`Track Automation Root Folder`, `Track Alternatives`, `Global Harmonies`, `Automation`/`오토 메이션`/`オートメーション`, `Trash`/`휴지통`, `Untitled`/`무제`)과 연속 중복은 제외. 최대 64개.
  - **믹서 채널 스트립**: `AuCO` 레코드 record+0x61의 NUL 종료 이름(최대 32 B)을 중복 제거해 수집(`daw.mixer_strips`, 최대 64개).
  - **키**: `MetaData.plist` `SongKey`+`SongGenderKey` → `daw.key_signature`(예: `"F minor"`).
  - DisplayState에서 이름을 찾으면 기존처럼 우선 사용(구버전 호환). 못 찾으면 ProjectData 이름을 사용하고, 둘 다 없으면 기존 자리표시+warning. `NumberOfTracks`와 이름 수가 다르면 warning 후 이름 목록 우선. `formatValid:false`/해석 실패/과대 파일(>64 MiB)은 세션을 실패시키지 않고 warning만 남긴다. 원본은 절대 쓰지 않는다.
- 세션 JSON에 `daw.key_signature`, `daw.mixer_strips` 추가. `LogicAdapter` 진단 `extracted`에 `key_signature`·`mixer_strips`, `not_extracted`에 `markers` 명시.
- 실사용 `Nacre.logicx` 검증: 트랙 이름 8개(`Smoked organ`, `Upright bass`, `Blue velvet`, `Vibraphone`, `Chamber strings`, `Wah clavinet`, `Night kit`, `Celesta`), `key_signature:"F minor"`, 믹서 스트립(`Audio 1..3`, `Input 1..2`, `Aux 1..`, `Inst 1..` …).

### 14.2 A/B 비교 툴 `compare_ranges` (MCP 툴 10개, HTTP `POST /v1/compare`)
- 입력: `session_id`, `range_id_a`(기준 A), `range_id_b`(비교 대상 B) — 모두 필수. 같은 수신처·회차의 유효한 `range_id` 두 개(`validateRange`), 아니면 410 `STALE_RANGE`; 누락 400 `BAD_REQUEST`.
- 응답: `version:"0.7"`, `request_id`, `session_id`, `requires_approval:false`, `range_a{range_id,duration_ms,pass_id,snapshot_id}`, `range_b{…}`, `note`, `summary`, `method`.
  - 모든 수치 지표는 `{a, b, delta}`(delta = **B − A**, 어느 한쪽이 null이면 delta null): `loudness.integrated_lufs`·`momentary_max_lufs`; `levels.peak_dbfs_max`·`rms_dbfs_overall`·`crest_factor_db`·`headroom_db`·`clipped_samples`; `stereo.phase_correlation`·`mono_sum_loss_db`·`stereo_balance_db`·`side_mid_ratio_db`; `spectrum.centroid_hz`.
  - `spectrum.dominant_band{a,b,changed}`, `spectrum.bands[8]{id, energy_dbfs{a,b,delta}, share_pct{a,b,delta}}`.
  - `flags{a,b,added,removed}`, `warnings`, `method{delta:"b - a (candidate minus reference)", …}`.
- 승인 불요(파생 측정)·`measure_only` 허용·감사 로그는 메타만(`tool:"compare_ranges"`). `get_capabilities.comparison{supported, tool:"compare_ranges", requires_approval:false, requires_ranges, metrics, delta}`.

### 14.3 자가 진단 `auditory-link-mcp --doctor` + 메뉴막대 진단 (`Doctor.swift`, `main.swift`, `AppState.swift`, `MenuBarView.swift`)
- `MCPDoctor.run(...)` 점검 순서: ① `endpoint.json` 존재 — 0600 권한 — 디코드(없음/권한 넓음/손상 → FAIL + 안내) ② 앱 pid 생존(`kill(pid,0)`) ③ `GET /v1/capabilities` (연결 실패/401·403/비200 → FAIL) ④ `capture` 상태(`capturing` OK, `stopped`·`waiting_permission`·기타 FAIL + 권한/재개 안내; 소스·샘플레이트·버퍼 ms 표시) ⑤ 공유 정책(`measure_only`/`approval_required`) ⑥ `pending_approval`/`approval_cooldown` → WARN(+남은 초) ⑦ DAW 어댑터 연결(`active_adapter`·`connected_adapter`·`project_path`) 또는 미연결 INFO(어댑터별 state) ⑧ Claude Desktop(`~/Library/Application Support/Claude/claude_desktop_config.json`)·Codex(`~/.codex/config.toml`)에서 `auditory-link` 검색(INFO).
- 출력: `[OK]/[WARN]/[FAIL]/[INFO]` 표 + 결과 요약 + 실패·경고 항목의 `hint`를 모은 **해결 가이드**. 오류(FAIL)가 있으면 종료 코드 1, 없으면 0.
- 메뉴막대 \"자가 진단\" 섹션: 상태·소스·정책·엔드포인트(0600)·DAW 어댑터(트랙 이름·키 포함)·수신처·승인 대기를 표시하고 \"진단 복사\" 버튼(클립보드 복사). 메뉴를 열 때마다 갱신(`onAppear`).

### 14.4 검증 기준 (테스트로 고정)
- `LogicProjectDataTests` 4개: 레코드 합성(역순 태그·payloadSize)으로 트랙 이름 추출·컨테이너 필터·믹서 스트립·`noteSequenceCount`·`formatValid`, 잘못된 매직 nil, 잘린 레코드 `formatValid:false`(앞선 이름은 유지), `.logicx` 번들에 ProjectData를 넣어 `LogicProjectParser`가 이름·키·믹서 스트립·`daw.key_signature`·`daw.mixer_strips`를 내는지.
- `MCPDoctorTests` 6개: endpoint 없음 FAIL+가이드, 정상 구성 전부 OK(헤더 Bearer·수신처 포함), 401/stopped FAIL, 승인 대기 WARN(남은 초), 0644 권한 FAIL, 전송 오류 FAIL.
- `MixAnalyzerTests` compare 2개: A(1 kHz L1.0/R0.5) vs B(250 Hz L0.5/R0.5) → LUFS·peak·headroom·clipped·balance·mid share·centroid·dominant_band changed·flags added/removed·delta=B−A 검증; 동일 분석 delta 0·무음 null 전파.
- `ServerTests.testCompareRangesEndpointDeltaAndValidation`: 200 페이로드·버전 0.7·감사 로그·400/410·다른 수신처 410·capabilities.comparison.
- MCP 통합 테스트: `tools/list` 10개, `compare_ranges` 호출(동일 구간 delta 0)·인자 누락 BAD_REQUEST. 헤드리스 E2E `ci_driver.py`: 툴 10개·compare 값 검증.

## 15. v0.8 구현 변경점 (2026-12-21 · 8차 사이클 — Logic 타임라인 마커·비교 진단 플래그·톤 밸런스)

v0.7 계약(툴 10개·오류 코드·원음 승인·쿨다운·수신처 fail-closed·0600)은 그대로 두고, Logic 곡 구조(마커·템포 변화)와 A/B 비교의 실전 해석(라우드니스 편향 가드·대역별 변화 진단 플래그)을 보강했다. 프로토콜 `0.8`, MCP `0.8.0`, 앱 `0.8.0`.

### 15.1 Logic 타임라인 마커·템포 맵 (`DAWLogic.swift`)
- ProjectData `qSvE`(파일 태그 `EvSq`) 시퀀스 classId `0x16`의 마커 이벤트(48 B, 선두 마커 `0x12`) — position u32@+4(38,400 틱 원점 → tick = position − 38,400), link u32@+0x10. 시퀀스 본문은 48×N + 16 B 꼬리.
- 마커 이름은 같은 link를 가진 `qSxT`(파일 태그 `TxSq`) 레코드 헤더 +0x0A의 u16 link로 매칭하고, 페이로드의 Cocoa RTF(`{\rtf...}`)에서 `LogicRTFText.extract`가 텍스트를 추출한다(`\ansicpg949` CP949 `\'hh`, `\uN`, fonttbl/colortbl 등 무시 그룹 건너뜀).
- `daw.markers[]`: `{id:"logic-marker-N", name, kind:"marker", position_beats(=tick/960), position_seconds(템포 맵 기준), end_beats:null, end_seconds:null, color:null}` — tick 오름차순, 최대 64개. 이름이 없으면 `Marker N`.
- 템포 이벤트: `qSvE` classId `3`의 32 B 이벤트(선두 `0x60`, position@+4, BPM×10,000 u32@+0x10) → 2개 이상이면 `daw.tempo_map`(DAWTempoPoint: time_seconds·beat·bpm). 마커 `position_seconds`는 템포 맵으로 박→초 환산(단일 템포면 MetaData `BeatsPerMinute`).
- 형식 불일치: 0x12로 시작하지만 본문 길이가 48 배수가 아니거나 중간 이벤트 마커가 다르면 `markerFormatUnexpected` → warning만 남기고 해석 가능한 마커 유지. 다른 이벤트 종류(예: `0x11`)로 시작하는 0x16 시퀀스는 조용히 무시. `LogicAdapter` 진단 `extracted`에 `markers`·`tempo_changes` 추가, `not_extracted`에서 `markers` 제거. `DAWDataCapabilities.logic`에 `markers`·`tempo_map` 추가.

### 15.2 `compare_ranges` — 라우드니스 편향 가드·비교 진단 플래그 (`MixAnalyzer.swift`)
- 신규 필드(모두 delta = B − A):
  - `loudness_guard {delta_lufs, threshold_lu:1.5, mismatch, note}` — |ΔLUFS| ≥ 1.5 LU이면 `mismatch:true`. 밴드 energy/share·tone delta는 음량 차이를 포함하므로 음량 보정 관점으로 해석하도록 note에 명시.
  - `comparison_flags[]`(결정론적 임계치): `loudness_mismatch`(|ΔLUFS|≥1.5 LU), `low_end_buildup`/`low_end_reduction`(Δ low=sub+bass share ≥+5/≤−5 pp), `mud_buildup`/`mud_reduction`(Δ low_mid share ≥+5/≤−5 pp), `harshness_shift`/`harshness_reduction`(Δ high=high_mid+presence share ≥+5/≤−5 pp), `air_gain`/`air_loss`(Δ air=brilliance+air share ≥+1/≤−1 pp), `headroom_loss`(Δheadroom_db≤−3 dB), `clipping_increase`(Δclipped_samples>0), `crest_reduction`(Δcrest_factor_db≤−2 dB), `mono_regression`(Δphase_correlation≤−0.15 또는 Δmono_sum_loss_db≤−1 dB), `stereo_balance_shift`(|Δstereo_balance_db|≥3 dB).
  - `flag_notes{flag: 한 줄 설명}` — 발생한 플래그만.
  - `tone_balance {low_share_pct, low_mid_share_pct, mid_share_pct, high_share_pct, air_share_pct}` 각 `{a,b,delta}` — 매크로 대역 share(합계 100 %).
  - `summary` 보강: B의 low/mid/high 톤 비율, loudness_mismatch 경고 문구, `mix_flags: …`/`none` 추가.
- `method.comparison_flags`·`method.tone_balance`·`method.loudness_guard`에 임계치·정의 명시. `get_capabilities.comparison.metrics`에 `tone_balance`·`comparison_flags`·`loudness_guard` 추가.

### 15.3 `analyze_range` — 톤 밸런스 요약·다이나믹 힌트 (`MixAnalyzer.swift`)
- `tone_balance {low_share_pct, low_mid_share_pct, mid_share_pct, high_share_pct, air_share_pct, tilt_db, definitions}` — 8밴드 share_pct의 매크로 묶음 합(low=sub+bass 20–250 Hz, low_mid 250–500, mid 500–2000, high=high_mid+presence 2–6 kHz, air=brilliance+air 6–20 kHz), `tilt_db = 10log10((high+air)/low)`.
- `dynamics.loudness_range_hint_lu = momentary_max_lufs − integrated_lufs`(짧은 구간 다이나믹 힌트, EBU LRA 대체 아님).
- `summary`에 `tone low/mid/high % (low/mid/high) · tilt X dB` 추가. `get_capabilities.analysis.metrics`에 `tone_balance` 추가.

### 15.4 검증 기준 (테스트로 고정)
- `LogicProjectDataMarkerTests` 4개: 마커 이벤트(정렬·link·tick)와 qSxT RTF 이름 매칭 + 0x11 다른 이벤트 무시, 형식 불일치 플래그, RTF CP949/`\uN`/공백 보존, 템포 맵 2개(110→55 BPM)에서 마커 박·초(beat 16 → 15.2727 s)와 `daw.markers`·`tempo_map` JSON.
- `MixAnalyzerTests` v0.8 5개: analyze `tone_balance`·`loudness_range_hint_lu`, `loudness_mismatch` 가드(동일 구간은 플래그 없음·`mix_flags: none`), 밴드 빌드업 4종(low_end_buildup·mud_buildup·harshness_shift·air_gain), headroom_loss·clipping_increase·mono_regression, crest_reduction.
- `ServerTests.testCompareRangesEndpointDeltaAndValidation`에 `loudness_guard`·`comparison_flags`·`flag_notes`·`tone_balance` 검증 추가. 헤드리스 E2E `ci_driver.py`에 analyze tone_balance·loudness_range_hint_lu, compare 동일 구간 `comparison_flags:[]`·`loudness_guard.mismatch:false`·`tone_balance`·summary `mix_flags: none` 확인 추가.

## 16. v0.9 구현 변경점 (2026-12-21 · 9차 사이클 — 장르 타깃 비교·Logic 곡 구조 심화·메뉴바 DAW 맥락)

v0.8 계약(툴 10개·오류 코드·원음 승인·쿨다운·수신처 fail-closed·0600)은 그대로 두고, 레퍼런스 파일 없이 쓰는 장르별 톤 밸런스 가이드(`target_genre`)와 Logic `ProjectData`의 박자표 변화·트랙별 노트 활동(마커 구간별 활성 트랙), 메뉴바 DAW 맥락 표시를 추가했다. 프로토콜 `0.9`, MCP `0.9.0`, 앱 `0.9.0`.

### 16.1 장르별 타깃 프로파일 — `analyze_range` `target_genre` (`MixAnalyzer.swift`, `AuditoryLinkServer.swift`, `MCPEngine.swift`)
- `MixAnalyzer.GenreTargetProfile`: `id`, `displayName`, `aliases`, `lufsMin/Max`, `crestMinDb/MaxDb`, `low/lowMid/mid/high/air Min/MaxPct`(5매크로 share, 각 프로파일 중심값 합 100), 파생 `tiltMinDb/tiltMaxDb = 10log10((high+air)/low)`, `basis`. 7개 프로파일: `pop`, `rock`, `hip_hop`, `rnb`, `lofi`, `jazz`, `edm` (별칭: `hip-hop`, `r&b`, `lo-fi`, `electronic`, `재즈` 등). 범위는 장르별 믹싱 관행 기반 **휴리스틱 참고 범위**로 `basis`·`definitions`에 명시하며 절대 기준으로 제시하지 않는다.
- 요청 계약: `analyze_range` MCP 입력에 선택 `target_genre: string`, HTTP `POST /v1/analyze` body에 선택 `target_genre`. 문자열이 아니거나 비어 있으면 `BAD_REQUEST`, 미지원 장르면 `BAD_REQUEST` + `details.supported_genres`.
- 응답: `analyze()` 결과에 `target_comparison` 추가 —
  - `genre`, `display_name`, `matched`(측정 가능 지표가 있고 편차 0), `measured_metric_count`, `deviation_count`, `basis`, `definitions`.
  - `metrics{low_share_pct, low_mid_share_pct, mid_share_pct, high_share_pct, air_share_pct, tilt_db, integrated_lufs, crest_factor_db}` 각 `{measured, target_min, target_max, target_center, delta(measured − center), unit, status(below|within|above)}` (측정값 null이면 상태·delta null).
  - `deviations[{metric, label(bass|low_mid|mid|high|air|tilt|integrated_lufs|crest_factor), direction, delta, delta_unit(pp|dB|LU), measured, target_min, target_max, text}]` — text 예: `"bass +6.2 pp above rnb target (target 30.0–38.0 pp, measured 41.2 pp)"`.
  - `flags[]` — `{metric}_above_target` / `{metric}_below_target`. `summary` — `target(rnb): …` (편차 없으면 `all measured metrics within target ranges`). `analyze()`의 `summary` 끝에도 `· target(…)`를 덧붙인다.
- `get_capabilities.analysis`에 `target_genre_arg: "target_genre"`, `target_genres[7]`, `target_profiles[7]`(id·display_name·aliases·loudness_lufs·crest_factor_db·shares_pct·tilt_db·basis), `target_profile_basis` 추가, `metrics`에 `target_comparison` 추가. MCP `analyze_range` 툴 description·inputSchema에 `target_genre` 노출. 기존 `target_genre` 없는 호출의 응답은 불변(`target_comparison` 없음), 파생 측정이라 승인 불요·`measure_only` 허용.

### 16.2 Logic 곡 구조 심화 — 박자표 변화·트랙별 노트 활동 (`DAWLogic.swift`, `DAWModels.swift`)
- `qSvE` classId `1`(박자표): 80 B 헤더(선두 `0x30`, +0x0B 분모 지수, +0x0C 분자, +0x0F 마지막 변경 플래그, +0x1C 위치=38,400+tick) + 48 B 변경 레코드 ×N + 16 B 꼬리. `LogicProjectDataParser`가 `timeSignatures[]`(tick, numerator, denominator)로 읽고, `LogicProjectParser`가 초기 시그니처와 연속 중복을 제외한 실제 변경을 `session.timeSignatureChanges` → `daw.time_signature_changes[{beat, time_seconds, numerator, denominator}]`로 노출(변경 없으면 `null`).
- `qSvE` role `0x17` 노트 이벤트(32 B: position u32@+4 − 38,400, velocity byte@+0x0B, pitch byte@+0x0C): payloadSize = 32×N + 16이고, 범위를 만족하는 이벤트가 과반(valid×2 ≥ N)일 때 노트 시퀀스로 인정한다(비정상 이벤트는 건너뛰고 유효 이벤트만 집계 — Nacre Night kit 611개 중 첫 이벤트 1건이 velocity 0이라 610개로 집계). 자동화 등 다른 0x17 페이로드(유효 0건·본문 32 배수 아님)는 무시. `qeSM` role `0x17` 트랙 시퀀스의 record `idx`(u32@+8)와 같은 `idx`의 노트 시퀀스를 연결한다.
- `daw.track_activity`(Logic 세션) = `{basis, tracks[{track_id, track_name, note_count, first_note_beat, last_note_beat, first_note_seconds, last_note_seconds, truncated}], marker_sections[{marker_id, marker_name, start_beat, end_beat, start_seconds, end_seconds, active_track_count, active_tracks[{track_id, track_name, note_count}]}]}` — 마커 구간은 각 마커 tick 이상·다음 마커 tick 미만(마지막 마커는 open-ended)이며 활성 트랙은 노트 수 내림차순. 노트는 시퀀스당 최대 4096개까지 집계(초과 시 `truncated:true` + warning). 리전 배치 오프셋·노트 음고/길이/벨로시티 상세는 노출하지 않는다(`basis`와 `not_extracted`에 명시). `gRuA` 오디오 리전은 실측 샘플이 없어 미파싱.
- `DAWDataCapabilities.logic`에 `time_signature_changes`·`track_activity` 추가. 어댑터 진단 `extracted`에 `time_signature_changes`·`track_activity`, 카운트 `time_signature_change_count`·`track_activity_count`·`marker_section_count`, `not_extracted` = `["ProjectData: plugins", "clips", "audio_regions_gRuA", "midi_note_details", "automation", "playhead"]`.

### 16.3 메뉴바 DAW 맥락 (`AppState.swift`, `MenuBarView.swift`)
- `AppState.dawContext`(어댑터·프로젝트·BPM·박자표·key·마커/트랙/노트 트랙 수·마커 목록·복사용 텍스트)를 메뉴를 열 때마다 `refreshDiagnostics()`에서 구축.
- `MenuBarView` 상단 **"DAW 맥락"** 섹션: `어댑터 · 프로젝트명` / `BPM · 박자표(+변화 N) · key … · 마커 N · 트랙 N · 노트 트랙 N/M · 템포 변화 N` / **"세션 복사"**(클립보드로 DAW·세션·박자표 변화·마커 목록·트랙 노트 활동·마커 구간별 활성 트랙) / **"마커 보기"** 토글(마커 이름·박·초 스크롤 목록). 미연결 시 "DAW 미연결 · 오디오 출력 별칭(Main Mix)만 제공".

### 16.4 검증 기준 (테스트로 고정)
- `MixAnalyzerTests` v0.9 3개: 프로파일 7종·별칭 해석·중심 share 합 100·tilt 범위·`targetProfilesJSON`, `analyze(targetGenre:"R&B")` 결정론적 편차(1000 Hz 사인 → mid above/low below, `deviations[].text` `mid +… above rnb target`, summary `target(rnb):`), `compareToTarget` within(near target → matched·deviation 0).
- `LogicProjectDataStructureV09Tests` 4개: 박자표 헤더+변경 2개 파싱·형식 불일치 flag, note 시퀀스·idx 매칭·비노트 0x17 무시, `.logicx` 번들에서 `daw.time_signature_changes`(beat 4 = 2.1818 s @110 BPM)·`track_activity`·`marker_sections` JSON.
- `ServerTests`: capabilities `analysis.target_genres`/`target_profiles`/metrics, `POST /v1/analyze` `target_genre` 200 + `target_comparison`·summary, 미지원 장르·비문자열 400 `BAD_REQUEST`.
- `MCPIntegrationTests`: `analyze_range` inputSchema `target_genre`, 호출 시 `target_comparison`·`target(pop):` summary, 미지원 장르 `BAD_REQUEST`.
- 헤드리스 E2E `ci_driver.py`: capabilities(7 장르·프로파일), `analyze_range` `target_genre:"R&B"` → `genre rnb`·`mid_share_pct_above_target`·`mid +… above rnb target`·summary `target(rnb):`, 미지원 장르 `BAD_REQUEST`, `target_genre` 없는 호출엔 `target_comparison` 없음.

## 17. v0.10 구현 변경점 (2026-12-21 · 10차 사이클 — `compare_ranges` 수렴 판정·`actionable_hints`·메뉴바 마커 구간 복사)

v0.9 계약(툴 10개·오류 코드·원음 승인·쿨다운·수신처 fail-closed·0600)은 그대로 두고, `compare_ranges`에 장르 타깃 수렴 판정(`target_convergence`)을, `analyze_range`의 `target_comparison`에 측정 수치 기반 점검 힌트(`actionable_hints`)를, 메뉴바 마커 목록에 행 클릭 복사를 추가했다. 프로토콜 `0.10`, MCP `0.10.0`, 앱 `0.10.0`.

### 17.1 `compare_ranges` + `target_genre` — `target_convergence` (`MixAnalyzer.swift`, `AuditoryLinkServer.swift`, `MCPEngine.swift`)
- 요청 계약: `compare_ranges` MCP 입력에 선택 `target_genre: string`, HTTP `POST /v1/compare` body에 선택 `target_genre`. 문자열이 아니거나 비어 있으면 `BAD_REQUEST`, 미지원 장르면 `BAD_REQUEST` + `details.supported_genres`. 생략 시 응답은 v0.9와 동일(`target_convergence` 없음).
- 거리 정의: 목표 지표 8종(`low_share_pct`, `low_mid_share_pct`, `mid_share_pct`, `high_share_pct`, `air_share_pct`, `tilt_db`, `integrated_lufs`, `crest_factor_db`) 각각에 대해 범위 안이면 0, 밖이면 `(이탈량) ÷ (목표 범위 폭)`을 더한 무차원 합. 측정 불가(null) 지표는 제외.
- 응답: `target_convergence{genre, display_name, distance_a, distance_b, delta_distance(distance_b − distance_a, 음수=가까워짐), converged, a_within_target, b_within_target, measured_metric_count, improved_metrics[], regressed_metrics[], unchanged_metrics[], metric_distances{metric{distance_a,distance_b,delta_distance}}, summary, definition}`. `converged` = 측정 지표가 있고 B가 목표 범위 안(`distance_b == 0`)이거나 B의 거리가 A보다 작으면 `true`. `improved_metrics`/`regressed_metrics`는 지표별 거리 감소/증가로 결정론적으로 분류. `summary` 끝에 `· target(rnb) convergence: distance … → … (Δ …) — B closer/farther/unchanged to target · improved N [...] · regressed N [...] · B within target: yes/no (A: …) · converged: true/false`.
- `get_capabilities.comparison`에 `target_genre_arg: "target_genre"`, `target_genres[7]`, `target_convergence_fields[]`, `target_convergence_note`, `metrics`에 `target_convergence` 추가. `compare()` method에 `target_convergence` 정의 추가.

### 17.2 `analyze_range` `target_comparison.actionable_hints` (`MixAnalyzer.swift`)
- 편차(`deviations[]`)마다 측정값·목표 범위·이탈량 pp/dB/LU를 인용한 점검 힌트 문자열을 생성한다(low/low_mid/mid/high/air는 8밴드 세부 share와 해당 Hz 대역, tilt는 low vs high+air, LUFS는 마스터/버스 게인·리미터 출력, crest는 다이내믹 처리·트랜지언트 레벨).
- 플래그 경고(`clipping_detected`, `low_headroom`, `negative_phase_correlation`/`low_phase_correlation`, `dc_offset`, `stereo_imbalance`, `silent_range`)도 측정 수치와 임계값을 함께 인용한 힌트를 추가한다. 모든 힌트는 원인을 단정하지 않으며, 마지막 항목은 변경 후 `analyze_range(target_genre:)` 또는 `compare_ranges(target_genre:)` 재측정 안내다. 편차·경고가 없으면 \"모든 지표가 목표 범위 안\" 힌트 1개.
- `target_comparison.definitions.actionable_hints`에 성격 명시. `get_capabilities.analysis.metrics`에 `actionable_hints` 추가. `target_genre` 없는 호출은 불변.

### 17.3 메뉴바 마커 행 클릭 복사 (`DAWModels.swift`, `AppState.swift`, `MenuBarView.swift`)
- `DAWMarkerSegmentFormatter`(AuditoryLinkCore): `copyText(markers:index:)` → `마커명 (시작~다음마커박 · 시작~다음마커초)` 형식(예: `Verse1 (16~48박 · 12.6~37.9초)`). 마커에 자체 `endBeats/endSeconds`(region)가 있으면 그것을, 없으면 다음 마커 위치를 끝으로 쓴다. 마지막 마커는 종료 없이 `Outro (176박 · 138.9초)`. 공백 이름은 `Marker`로 대체.
- `AppState.copyMarkerSegment(at:)`가 클립보드 복사 후 `markerCopiedIndex`·`markerCopiedText`를 1.8초 동안 표시. `MenuBarView` 마커 목록은 각 행이 Button(`daw-marker-row-<i>`)이고 클릭 시 행에 `복사됨`+하단 피드백 줄(`daw-marker-copied`)이 뜬다.

### 17.4 검증 기준 (테스트로 고정)
- `MixAnalyzerTests` v0.10 3개: `targetConvergence` 개선/악화/동일/양측 범위 안 판정과 `metric_distances`, `compare(a:b:targetGenre:)` 250 Hz 음량 −6.02 dB(위→범위 안)에서 `improved_metrics:["integrated_lufs"]`·`converged:true`와 별칭·미지원 장르 무시, `analyze(targetGenre:)`의 `actionable_hints`(중역 초과·저역 부족·tilt·LUFS·crest·low_headroom/clipping·stereo_imbalance·DC·silent_range·후속 compare_ranges 안내).
- `DAWMarkerSegmentCrossValidationV010Tests` 2개: 템포 120→60→90 BPM(beat 0/8/16) + 박자표 4/4→3/4→6/8→5/4(beat 0/8/16/24)에서 마커 5개(tick 0/5760/15360/23040/38400)의 박/초를 독립 조각별 적분과 교차 검증(`0, 3, 12, 52/3, 28 s`), 박자표 변화 `time_seconds`·`marker_sections`·JSON·복사 텍스트 확인 / 포맷터의 region end·초 없음·박만 있음·공백 이름·범위 밖 인덱스.
- `ServerTests`·`MCPIntegrationTests`: capabilities `comparison` target 필드·`actionable_hints`, `POST /v1/compare` `target_genre` 200 + `target_convergence`·미지원 장르/비문자열 400, MCP `compare_ranges` inputSchema `target_genre`·호출·미지원 장르, `analyze_range` hints.
- 헤드리스 E2E `ci_driver.py`: capabilities comparison target 필드·actionable_hints metric, analyze `target_comparison.actionable_hints` 검증, compare `target_genre:"R&B"` 동일 구간(거리 동일·delta 0·converged false·improved/regressed [])·summary, 미지원 장르 `BAD_REQUEST`, `target_genre` 생략 시 `target_convergence` 없음.

## 18. v0.12 구현 변경점 (2026-12-22 · 11차 사이클 — 레퍼런스 A/B·공진/모노 진단·대시보드)

### 18.1 레퍼런스 오디오 파일 & LUFS-매칭 비교 (`AudioFileLoader.swift`, `MixAnalyzer.swift`, `AuditoryLinkServer.swift`)
- `AudioFileLoader`(AVFoundation): WAV·AIFF·AIFF-C·MP3·M4A·AAC·CAF·FLAC(확장자 허용목록, 최대 500 MB)를 `AVAudioFile(forReading:)`로 읽고, 지정 구간(`startSec` 기본 0, 최대 30초, `endSec` 생략 시 EOF/30초 중 먼저 오는 쪽)을 48 kHz 스테레오 float로 반환한다. 48 kHz가 아니면 `AVAudioConverter`로 리샘플, 모노 파일은 L=R로 복제, 파일 끝을 넘는 `end`는 EOF로 처리한다. 파일 없음·형식·크기·구간·디코드·빈 구간 오류는 `AudioReferenceError`(stable code)로 매핑된다.
- `analyze_range`·`compare_ranges`(MCP) 및 `POST /v1/analyze`·`/v1/compare`에 선택 인자 `reference_path`·`reference_start_sec`·`reference_end_sec` 추가(MCP 툴 10개 이름/스키마 유지, 입력 스키마에 세 인자만 추가). 인자가 없어도 `POST /v1/reference`·메인 창이 저장한 기본 레퍼런스(`reference.json` 0600, `~/Library/Application Support/AuditoryLink`)가 있으면 사용한다(`reference_comparison.source = "default"`).
- `MixAnalyzer.referenceComparison(mix:reference:referenceInfo:)`: `loudness_matching{mix_lufs, ref_lufs, delta_lufs, gain_to_match_ref_db, matched_to, note}`, `bands_8[8]{id, hz_low, hz_high, mix/ref_energy_dbfs, mix/ref_rel_lufs_db, delta_db, mix/ref_share_pct}`, `bands_8_distance_rms_db`(활성 8밴드: mix 또는 ref share ≥0.5 %의 LUFS-매칭 delta RMS), `third_octave{band_count:30, distance_rms_db, largest_deltas[5], bands[30]}`, `dynamics{crest_factor_db, loudness_range_hint_lu, rms_range_db — 각 {mix, ref, delta}}`, `stereo{phase_correlation, mono_sum_loss_db, side_mid_ratio_db, stereo_balance_db, mono_compatibility_rating}`, `flags`(`mix_bands_above/below_reference`, `crest_lower_than_reference`, `phase_correlation_lower_than_reference`, `mono_loss_worse_than_reference`), `bands_above_reference[]`, `bands_below_reference[]`, `summary`, `method`, `definitions`.
  - 핵심 정의: `delta_db = (mix 밴드 energy_dbfs − mix integrated_lufs) − (ref 밴드 energy_dbfs − ref integrated_lufs)` — 같은 LUFS로 맞췄을 때의 상대 대역 차이(양수 = mix가 레퍼런스보다 큼).
- `MixAnalyzer.referenceConvergence(a:b:reference:referenceInfo:)`(compare_ranges 전용): 8밴드 LUFS-매칭 delta의 RMS 거리로 `distance_a_db`, `distance_b_db`, `delta_distance_db`, `converged`, `improved_bands[]`, `regressed_bands[]`, `unchanged_bands[]`, `band_distances{band{delta_a_db, delta_b_db, abs_delta_a_db, abs_delta_b_db, delta_change_db}}`, `distance_third_octave_a_db/b_db`, `summary`, `definition`.
- 오류: `reference_not_found` → 404 `NOT_FOUND`, `reference_unsupported_format`/`reference_decode_failed` → 422 `UNSUPPORTED`, `reference_invalid_range`/`reference_empty`(무음 포함) → 400 `BAD_REQUEST`, `reference_too_large` → 413 `TOO_LARGE`. 레퍼런스 파일 경로는 감사 로그에 남기지 않는다.

### 18.2 1/3옥타브 문제 대역 & 모노 호환성 (`MixAnalyzer.swift`)
- `spectrum.third_octave_bands`(25 Hz–20 kHz, 30밴드: center_hz·hz_low·hz_high·energy_dbfs·share_pct) + `third_octave_band_count: 30`. 8밴드 `bandStereoMS`/`bandMonoMS`로 밴드별 모노 손실을 계산한다(L/R FFT 추가, 기존 8밴드 수치는 동일).
- `spectral_issues{detected, count, highest_severity, codes[], issues[], sub_bass{low_pass_hz:80, band_range_hz, share_pct, correlation, evaluated, threshold, min_share_pct}, thresholds, method, definitions}`:
  - 공진 피크: 대상 밴드(50 Hz–12.5 kHz)가 양옆 ±1밴드보다 ≥1 dB 높고 ±3·±4밴드 측면 평균보다 `prominence ≥ 6.0 dB`(5–8 kHz는 `sibilance ≥ 8.0 dB`), share ≥0.5 %. 코드 `boxiness`(200–400 Hz)·`harshness`(3.5–6.5 kHz)·`sibilance`(5–8 kHz ≥8 dB)·`resonance`.
  - 영역 초과(피크가 없을 때): 200–400 Hz 영역 평균이 인접(125·160·500·630 Hz)보다 ≥4.0 dB & share ≥1 % → `boxiness`; 3.5–6.5 kHz(4000·5000·6300)가 인접(2500·3150·8000·10000)보다 ≥4.0 dB & share ≥1 % → `harshness`.
  - 서브베이스: 80 Hz 2차 Butterworth 저역통과(L/R) 상관도가 <0.3이고 <80 Hz(중심 25–63 Hz 밴드) share ≥2 % → `sub_bass_phase_cancellation`(상관도 <0이면 severity high).
- `mono_compatibility{rating, fold_down_loss_db, phase_correlation, mono_energy_pct_of_stereo, sub_bass{low_pass_hz, correlation, share_pct, threshold}, band_losses[8]{id, hz_low, hz_high, mono_loss_db, cancelled, share_pct}, problem_bands[], worst_band, flags[], thresholds, message, method}`: 전체 손실 ≤−3 dB·상관도 ≤0·유의미한 밴드 상쇄·서브 상관도 <0 = `poor`; 손실 ≤−1.5 dB·상관도 <0.5·밴드(share ≥2 %) 손실 ≤−3 dB·서브 상관도 <0.3 = `caution`; 그 외 `good`; 무음 = `unknown`.
- `actionable_hints` 최상위 추가(플래그 + 스펙트럴 + 모노), `target_comparison.actionable_hints`에도 같은 스펙트럴·모노 힌트를 붙인다. 힌트는 모두 관측 수치·임계치·대역을 인용한다.

### 18.3 메인 창 대시보드 v0.12 (`MainWindowView.swift`, `AppState.swift`, `SessionEngine.swift`, `MCPClientSetup.swift`)
- `MixAnalyzer.quickMeter(left:right:maxFrames:24)`·`SessionEngine.recentMiniMeter(maxSeconds:1.5)` → 8밴드 share_pct + 상관도(250 ms 주기, 링 버퍼). `SessionEngine.recentAnalysis(maxSeconds:4.0)` → 최근 분석 결과(약 1초 주기).
- `MiniSpectrumView`(8밴드 바 + share 수치), `CorrelationMeterView`(−1..+1 미터, 0 기준선, 색상: ≤0 빨강·<0.5 노랑·≥0.5 초록), `ReferenceDeltaBars`(LUFS-매칭 8밴드 Δ 막대), 진단 한 줄(`main-diagnostics-line`).
- 레퍼런스 섹션(`main-reference-section`): `.dropDestination(for: URL.self)` 드래그 & 드롭, `NSOpenPanel` 파일 선택(`main-reference-choose`), 해제(`main-reference-clear`), 로드 후 파일명·구간·LUFS·crest·리샘플 표시, 실시간 요약(`main-reference-summary`)·Δ 막대. 로드 시 `server.setDefaultReference`로 기본 레퍼런스 등록, 해제 시 `clearDefaultReference`.
- MCP 클라이언트 섹션(`main-mcp-section`): `MCPClientSetup.detect(home:commandPath:)` — Claude Desktop(`~/Library/Application Support/Claude/claude_desktop_config.json`), Cursor(`~/.cursor/mcp.json`), Codex(`~/.codex/config.toml`) 설치/설정 감지. `MCPClientSetup.apply` — JSON은 `mcpServers.auditory-link` 병합(기존 항목 보존, 기존 파일 `<path>.bak` 백업, 동일 설정이면 unchanged), TOML은 `[mcp_servers.auditory-link]` 섹션 추가/교체. `snippet(for:)` 복사, `MCPDoctor.run` 진단 실행 결과 표시.
- 창 기본 크기 780×740, 콘텐츠 `ScrollView`.

### 18.4 검증 기준 (테스트로 고정)
- `AudioFileLoaderTests` 4개: 48 kHz WAV 로드(스테레오·프레임·피크), 44.1 kHz WAV 리샘플 + 구간 선택(0.5–1.5 s), 모노 WAV L=R 복제, 누락/미지원 확장자/범위 오류.
- `SpectralMonoV012Tests` 7개: 1 kHz 사인에서 30 1/3옥타브 밴드·공진 검출·모노 good, 백색 잡음 오탐 없음, 315 Hz boxiness·힌트, 6 kHz harshness+sibilance, 60 Hz 역상 서브베이스(σ=−1, poor, band cancelled), 60 Hz 80° 위상차(caution·moderate), 무음(issues 없음·mono unknown).
- `ReferenceComparisonV012Tests` 3개: 음량만 6 dB 다른 1 kHz 사인 → LUFS-매칭 후 밴드 delta ≈0(ΔLUFS −6.02·gain +6.02), 250 Hz vs 1000 Hz → bass + / mid − · flags, A(250)→B(1000) vs 1000 Hz 레퍼런스 → converged true·improved [bass, mid], 역방향 regressed.
- `ServerReferenceV012Tests` 3개: `/v1/reference` 설정·0600·persistence·capabilities·기본 레퍼런스 analyze·명시 path/구간·오류 매핑(404/422/400)·clear·감사 로그 경로 비노출, compare_ranges reference_comparison/reference_convergence, 인증 없음 401.
- `MCPReferenceV012Tests` 3개: 툴 스키마 3인자(10툴 유지, serverVersion 0.12.0), MCP가 `/v1/analyze`·`/v1/compare` 본문으로 인자 전달, `SessionEngine.recentAnalysis`·`recentMiniMeter`.
- `MCPClientSetupV012Tests` 6개: detect 3클라이언트, Claude Desktop 병합·백업·idempotent, Cursor 생성, Codex append+replace·백업, 미지원 클라이언트/손상 JSON 거부(원본 보존), 스니펫·커맨드 경로 해석.
- 헤드리스 E2E `ci_driver.py`: third_octave·spectral_issues(resonance)·mono_compatibility·actionable_hints, 로컬 WAV `reference_path` LUFS-매칭 delta·third_octave largest_deltas·dynamics/stereo delta·summary, 오류 2종, `/v1/reference` 기본 레퍼런스 설정→capabilities→analyze 기본 사용→compare reference_convergence→clear.

## 19. v0.13 구현 변경점 (2026-12-22 · 12차 사이클 — 믹스 히스토리·섹션 인식 타깃·Markdown 리포트)

### 19.1 믹스 스냅샷 히스토리 타임라인 (`MixHistory.swift`, `AuditoryLinkServer.swift`)
- `MixHistorySnapshot`(Codable, snake_case): `id`, `created_at`(ISO8601), `label`, `project`, `section`, `section_type`, `range_id`, `duration_ms`, `integrated_lufs`, `momentary_max_lufs`, `crest_factor_db`, `headroom_db`, `peak_dbfs`, `mono_rating`, `fold_down_loss_db`, `issue_count`, `issue_codes[]`, `reference_distance_db`, `reference_file_name`, `target_genre`, `target_distance`. 오디오 샘플·스펙트럼 원본은 저장하지 않는 경량 요약.
- `MixHistoryStore(home:)`: `history.json`(0600, 원자적 쓰기), 최대 **50개 롤링**(초과 시 가장 오래된 것부터 제거). `append`·`all`·`latest`·`count`·`clear`(삭제 수 반환). 손상/부재 파일은 빈 목록으로 시작.
- `MixHistory.delta(previous:current:)`: `has_previous`, `from/to_snapshot_id·created_at·label`, `lufs{previous,current,delta,formatted}`, `crest_factor_db`, `mono{previous,current,changed,improved,regressed}`(good>caution>poor 순위), `reference_distance_db{previous,current,delta,improved(Δ<−0.05),formatted}`, `target_distance{previous,current,delta,improved}`, `resolved_issues[]`, `new_issues[]`, `persisting_issues[]`, `summary`(예: `LUFS +1.2 · Ref 거리 3.4→1.8 dB (개선) · 해소 박스감(boxiness)`). 직전 스냅샷이 없으면 `has_previous:false`와 첫 스냅샷 안내.
- HTTP(로컬 IPC Bearer 토큰·수신처 규칙 동일):
  - `GET /v1/history` → `{count, max_snapshots:50, history[], latest}`.
  - `POST /v1/history/snapshot` 본문 `{session_id, range_id, label?, target_genre?, section_type?, reference_path?, reference_start_sec?, reference_end_sec?}` → 구간 분석(및 옵션 레퍼런스 비교) 후 `history.append`, `{snapshot, count, max_snapshots, latest, vs_previous_snapshot}`. `range_id` 없는 `session_id` 누락은 400, 검증 실패 구간은 410 `STALE_RANGE`.
  - `DELETE /v1/history` → `{deleted, count:0, history:[]}`. `history.json`은 지우는 즉시 빈 배열로 저장.
- `analyze_range`·`compare_ranges` 선택 불리언 인자 **`compare_to_history`**(직전 스냅샷 대비 `vs_previous_snapshot` 반환) · **`save_snapshot`**(현재 결과를 히스토리에 저장, `saved_snapshot`·`history_count` 반환). `compare_ranges`는 B 구간 분석으로 스냅샷을 만든다. MCP 툴 10개 이름/개수 유지, `analyze_range` inputSchema에 `section_type`·`compare_to_history`·`save_snapshot`, `compare_ranges`에 `compare_to_history`·`save_snapshot` 추가.
- `capabilities.history{supported, methods[], storage, max_snapshots, fields[], vs_previous_snapshot_note, count, latest}`.

### 19.2 섹션 인식 타깃 보정 (`MixAnalyzer.swift`)
- `MixAnalyzer.sectionTypes = [intro, verse, pre_chorus, chorus, hook, drop, bridge, breakdown, outro]`, `resolveSectionType(_:)` — 대소문자·하이픈·공백 무시, 마커 이름 접두/포함 인식(`Verse 1`, `V2`, `Pre-Chorus`, `Chorus 2`, `Hook`, `Drop`, `Bridge`, `Breakdown`, `Outro`, 한국어 별칭 일부). 미지 값은 `nil`.
- `sectionAdjustedProfile(_:sectionType:)` → `(profile, description)`:
  - `intro`/`breakdown`/`outro`: `lufsMin − 8.0`, `crestMinDb + 2.0` (`energy_profile: low`).
  - `verse`/`bridge`: `lufsMin − 3.0`, `crestMinDb + 1.0` (`moderate`).
  - `chorus`/`drop`/`hook`: `lufsMin = max(base lufsMin, center − 1.0)` (`full`).
  - `pre_chorus`: 기본 범위(`transition`).
- `analyze(..., targetGenre:, sectionType:)` — 기존 시그니처에 `sectionType: String? = nil` 추가(하위 호환). `target_genre`와 함께 쓰면 보정 프로파일로 `compareToTarget`을 계산하고 `target_comparison.section_adjusted_target{section_type, energy_profile, base_genre, base_lufs_min, adjusted_lufs_min, adjusted_lufs_max, base_crest_min_db, adjusted_crest_min_db, applied:true, note, definition}` + 최상위 `section_type`·`section_adjusted_target`을 반환하며 `summary`에 `section <type>: <genre> LUFS <base>→<adj> LUFS`를 붙인다. `target_genre` 없이 `section_type`만 주면 최상위 `section_type`과 `section_adjusted_target{applied:false, note}`만 반환한다.
- 서버 `resolveSectionContext(body)`: 명시 `section_type`은 `resolveSectionType`로 정규화, 미지 값·비문자열은 400 `BAD_REQUEST`(supported_section_types 포함). 생략 시 DAW 세션 마커 중 이름이 섹션 타입으로 해석되는 것들에서 플레이헤드가 속한 구간(또는 플레이헤드 이전 마지막 마커, 없으면 첫 마커)의 마커 이름·타입을 상속한다. `capabilities.analysis`에 `section_type_arg`, `section_types`, `section_type_note`, `history_delta_args` 추가.

### 19.3 믹스 진단 리포트 (`MixReportExporter`, `GET /v1/report`, 메인 창)
- `MixReportExporter.markdown(analysis:history:reference:project:generatedAt:title:)` — 섹션: `# Auditory Link 믹스 진단 리포트`(생성 시각·프로젝트·기본 레퍼런스) → `## 1. 현재 믹스 상태`(LUFS·momentary·peak·headroom·crest·클리핑·상관도·밸런스·플래그·톤 밸런스·요약) → `## 2. 스펙트럴 문제 대역`(issues 목록·서브베이스) → `## 3. 모노 호환성`(등급·손실·상관도·문제 대역) → `## 4. 레퍼런스 · 타깃 비교`(Ref 8밴드 거리·±1 dB 밴드·summary, 타깃 장르·섹션 보정·힌트 상위 5개) → `## 5. 믹스 히스토리 추이`(각 Take 행 + 직전 대비 요약). 분석·히스토리가 없어도 안내 문구로 정상 생성.
- `GET /v1/report` → `{version, request_id, format:"markdown", report_markdown, generated_at, has_analysis(최근 analyze 결과 존재 여부), snapshot_count, latest_snapshot, project}`. 분석 결과는 서버 메모리 마지막 `analyze_range`/스냅샷 분석에서 가져오며 감사 로그에 `tool: report`를 남긴다.
- `MixReportExporter.comparisonPrompt(history:project:)` — 최근 두 Take 스냅샷 요약·변화·해소/신규 문제를 담은 1클립보드 AI 비교 프롬프트(스냅샷이 1개면 단일 진단 프롬프트).
- 메인 창(`MainWindowView.swift`, `AppState.swift`): `믹스 히스토리 타임라인` 섹션(`main-history-section` — `스냅샷 저장` `main-history-snapshot`, `AI 비교 프롬프트 복사` `main-history-prompt-copy`, `지우기` `main-history-clear`, 최근 5개 Take 행 `main-history-row-<n>`, 델타 배지 `main-history-delta`, 안내 `main-history-notice`), `믹스 진단 리포트` 섹션(`main-report-section` — `리포트 복사` `main-report-copy`, `내보내기…` `main-report-export`). `AppState`는 `MixHistoryStore`(홈 디렉터리)와 `latestRecentAnalysis`를 보유하고 `refreshHistory`·`saveHistorySnapshot`·`clearHistory`·`copyHistoryPrompt`·`copyMixReport`·`exportMixReport`를 제공한다.

### 19.4 검증 기준 (테스트로 고정)
- `MixHistoryStoreV013Tests` 4개: 55개 append → 50개 롤링·0600·리로드·clear, delta(LUFS +1.2·Ref 거리 3.4→1.8 개선·해소 boxiness·모노 개선·summary), 첫 스냅샷 delta, 분석 결과 스냅샷 추출.
- `SectionTargetV013Tests` 3개: 마커 이름 해석 11종, Intro(−19 LUFS 사인) 기본 `below` → intro 보정 `within`(target_min −22·`section_adjusted_target.applied`)·플래그 해소, Chorus(−13.8 LUFS) 기본 `within` → 코러스 보정 `below`(target_min −13·`full`), target_genre 없는 section_type은 `applied:false`.
- `MixReportExporterV013Tests` 3개: 5개 섹션·Take 1/2·레퍼런스·프로젝트·`section intro` 포함, 빈 분석/히스토리 안내, 비교 프롬프트(`LUFS +1.2`·`해소`·`Ref 거리 3.4→1.8 dB`).
- `ServerHistoryV013Tests` 2개: analyze(`section_type: Intro`·`save_snapshot`·`compare_to_history`·`saved_snapshot`·`vs_previous_snapshot.has_previous:false`) → 잘못된 section_type 400 → `POST /v1/history/snapshot`(2번째 Take·`has_previous:true`·양수 LUFS delta) → analyze `compare_to_history` → `GET /v1/history`·`history.json` 0600 → `GET /v1/report`(5섹션 Markdown·Take 1/2·`snapshot_count:2`) → capabilities(`history`·`report`·`section_type_arg`·`section_types`) → `DELETE /v1/history`(`deleted:2`) → 다시 0. 입력 검증(400·410·400).
- `MCPHistoryV013Tests` 2개: 툴 10개 유지·`serverVersion 0.13.0`·analyze_range 3인자·compare_ranges 2인자 노출, MCP 인자 포워딩(`/v1/analyze`·`/v1/compare`).
- 헤드리스 E2E `ci_driver.py` v0.13: Chorus/Intro `section_adjusted_target`·잘못된 section_type 400·`save_snapshot`+`compare_to_history` Take 1·`GET /v1/history`·`POST /v1/history/snapshot` Take 2(has_previous true)·`compare_ranges compare_to_history`·`GET /v1/report` 5섹션+히스토리·capabilities(`history`·`report`·`section_types`·MCP 툴 10개)·`DELETE /v1/history`.
- 프로토콜 `0.13`, MCP `0.13.0`, 앱 번들 `0.13.0`. 기존 테스트의 프로토콜 버전 단언 0.13으로 갱신. 신규 XCTest 14개 → 총 219개.
