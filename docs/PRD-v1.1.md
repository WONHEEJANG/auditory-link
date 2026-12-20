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
