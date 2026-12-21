# Auditory Link — 검증 현황 (QA-01~07)

- 기준일: 2026-12-21 (v0.6 사이클 — `analyze_range` 믹스 진단) · v0.5 실기 검증 완료(§6.1) · v0.5.0 릴리스
- CI 러너: GitHub Actions **macos-15** (macOS 15.8.3 · Swift 6.1.2 · Xcode 16.4) — v0.4 최신 통과 run: [50695054424](https://github.com/WONHEEJANG/auditory-link/actions/runs/50695054424) (PR #1, 커밋 `1af5dfa`, **success** — 아래 §5.2; v0.3까지의 최신 통과 run은 [50664948639](https://github.com/WONHEEJANG/auditory-link/actions/runs/50664948639))
- 실기(라이브) 환경: 원희 님 **MacBook Air (macOS 27.2.1, arm64, Swift 6.4.2, Xcode 26)** — Chrome Remote Desktop으로 2026-12-20 23:39~23:55 KST에 연결해 확인. 앱은 v0.1 빌드(`d931a22`)를 맥에서 `bash scripts/make-app.sh` → `open dist/AuditoryLink.app`로 실행.

## 1. QA 상태표

| QA | 항목 | 합성·헤드리스 (CI) | 실기 (Mac + Core Audio tap) | 종합 |
|---|---|---|---|---|
| QA-01 연결(수집) | 시스템 출력 캡처 시작·상태 보고 | ✅ 헤드리스 `AUDITORY_LINK_TEST_WAV` | ✅ 시스템 오디오 녹음 권한 허용 → `state:"capturing"`, `source.kind:"system_output"`, 48 kHz·리샘플 없음 | ✅ |
| QA-02 격리 | 자기 앱 제외 / 프로세스 탭 | ⚠️ 합성 입력으로 대체(탭 생성 코드는 실기 전용) | △ 전역(시스템 전체 출력, 자기 앱 제외) 탭 실행 확인. **프로세스 지정 탭·다른 앱 소리 분리 수준은 미검증** | △ 부분 |
| QA-03 측정 | 250 ms 창 피크/RMS dBFS 정확도 | ✅ XCTest + E2E | ✅ 실제 출력 캡처에서 이론값 일치 (아래 2절) | ✅ |
| QA-04 원음 | 8초 WAV·승인 후 전송 | ✅ XCTest + E2E (`APPROVAL_PENDING`→승인→WAV 192,044 B) | ✅ **v0.5 실기**: 승인 창 → 원격에서 「한 번 허용」 클릭 → 200 OK WAV 192,044 B·48,000 frames·`sha256_match:true` (§6.1) | ✅ |
| QA-05 수명 | pass 전환·stop_and_clear·60초 폐기 | ✅ XCTest | ✅ `afplay` 재생 3회에 각각 새 pass(p1→p2→p4)·새 range 발급, 정지 후 transport idle 확인 | ✅ |
| QA-06 권한 | 1회 승인·30초 만료·거절 유지·단일 창 | ✅ XCTest + E2E | ✅ 승인 창 표시·30초 TTL·자동 만료(감사 로그 `approval_expired`), 수신처 별칭 표시, v0.5 실기에서 「한 번 허용」 클릭→1회성 소비까지 확인 (§6.1) | ✅ |
| QA-07 성능 | 8초 측정 응답 ≤ 500 ms | ✅ **p50 5.03 ms · p95 7.91 ms · p99 12.4 ms · max 18.3 ms** (100회, 8초=32창, 오류 0) | — (실기 하드웨어 벤치 미실시) | ✅ (합성 기준) |

범례: ✅ 확인됨 · △ 부분 확인/일부 미검증 · ⚠️ 대체 검증

## 2. 실기 검증 기록 (2026-12-20, macOS 27.2.1 · MacBook Air)

맥에 `~/Documents/auditory-link`를 클론(`d931a22`)하고 `bash scripts/make-app.sh`(release 0.1.0 번들, ad-hoc 서명) → `open dist/AuditoryLink.app` 실행.

1. **권한**: 첫 실행 때 macOS가 "‘AuditoryLink’이(가) 사용자의 시스템 오디오 녹음을 위해 접근하려고 합니다" 팝업 표시 → 「허용」 클릭 → 앱이 캡처 시작.
2. **캡처 상태**: `GET /v1/capabilities`
   - `state: "capturing"`, `capture.active: true`
   - `capture.source`: `kind "system_output"`, `name "시스템 전체 출력"`, `sample_rate_hz 48000`, `source_sample_rate_hz 48000`, `resampled false`, `channels ["L","R"]`
3. **재생 감지**: `afplay /tmp/al.wav` — Python으로 만든 441 Hz 사인 8초 WAV(왼쪽 풀스케일 32767, 오른쪽 16384 = −6.02 dB) 재생 중 `GET /v1/session`
   - `transport: {state:"playing", playing:true, pass_id:"p1"}`, `buffer.available_ms: 3637`, `capture_state: "capturing"`
4. **측정(QA-03)**: `POST /v1/measure {"session_id":"s1","duration_ms":1000}` → `range_id r1`, `pass_id p1`, 창 4개
   - 0 ms: `peak_dbfs [0.0, -6.02]`, `rms_dbfs [-3.01, -9.03]`, `silent false`
   - 250/500 ms: 동일, 750 ms: `rms_dbfs [-3.19, -9.21]`
   - 풀스케일 사인 이론값(피크 0 dBFS, RMS −3.01 dBFS; −6.02 dB 채널은 −9.03 dBFS)과 일치.
   - 같은 재생을 두 번 더 반복(r2/p2, r3/p4): 모두 4창 `peak [0.0, -6.02]`, `rms [-3.01, -9.03]`(r3는 첫 창만 기록).
5. **원음 승인 대기(QA-04·06)**: `POST /v1/audio {"session_id":"s1","range_id":"r3","duration_ms":1000}` →
   HTTP 409 `APPROVAL_PENDING`, `details: {approval_id:"ap3", expires_at:"2026-12-20T14:54:08.911Z", remaining_seconds:30, reason:"approval_required", retry_after_approval:true}`
6. **승인 창**: 화면에 "unknown-client에 최근 1초를 한 번 보낼까요? / 메인 믹스 · 스테레오 · 세션 s1 · 구간 r3 / 30초 카운트다운 / [거절] [한 번 허용]" 창이 최상위로 표시되고 30초를 세었다. 30초 경과 시 자동으로 닫히고 감사 로그에 `{"event":"consent","tool":"get_audio","result":"denied","reason":"approval_expired"}` 1건이 기록됨(감사 로그 73줄).

### 실기에서 막힌 지점 (미검증 항목)

- **승인 창 「한 번 허용」 버튼에 Chrome Remote Desktop 원격 클릭이 반응하지 않았음** (4회 시도, 창은 활성 상태로 표시되고 카운트다운도 진행; 같은 세션에서 Terminal 창 제목줄 클릭 등 다른 클릭·시스템 TCC 대화상자 클릭은 정상 동작). 원인 미확정 — CRD가 합성 클릭을 너무 짧게 보내 SwiftUI 버튼이 놓쳤을 가능성, 또는 `NSWindow`(.titled, .floating) + `NSHostingView` 구성에서 원격 입력 처리 문제 가능성. 앱 프로세스의 메인 스레드는 정상(idle)이며 HTTP 서버도 응답했음(`sample` 확인).
- 이 때문에 **승인 후 `get_audio` 200(WAV base64·sha256) 응답**과 **`get_spectrogram` 실기 PNG** 는 라이브로 확인하지 못했습니다. 둘 다 합성 WAV 헤드리스 E2E(`scripts/ci-selftest.sh` + `ci_driver.py`)에서는 통과합니다.
- 앱 종료를 CRD 텍스트 전송으로 보내지 못해(Enter 키 전달이 간헐적으로 실패) 앱은 맥 메뉴 막대에 실행 상태로 남아 있었음 → **메뉴 막대 AuditoryLink 아이콘 → 종료**(또는 `pkill -x AuditoryLink`) 필요. Terminal에 연 작업 창(`auditory-link — -zsh`)의 입력 줄은 Ctrl+C로 정리함.
- 관찰: 같은 요청을 에이전트가 반복 폴링하면 30초 만료 뒤 새 승인 창이 다시 뜬다(설계상 만료 후 pending이 비워지고 다음 요청이 새 pending을 만들기 때문). 반복 재프롬프트 억제(cooldown)는 다음 사이클 후보.

### 다음에 실기를 마무리하는 방법 (5분)

1. 맥에서 AuditoryLink 실행(권한은 이미 허용됨) → DAW 또는 `afplay`로 소리 재생.
2. 에이전트에서 `measure_range` 후 `get_audio` 호출 → 승인 창이 뜨면 **사람이 직접** 「한 번 허용」 클릭 → 30초 안에 같은 인자 재호출 → WAV 반환 확인. `get_spectrogram`도 같은 `range_id`로 호출.
3. 결과를 이 문서의 QA-04·QA-06 행에 반영.

## 3. CI 검증 기록 (2026-12-21, run 50640817487 · 커밋 `7f30799`)

| 단계 | 결과 |
|---|---|
| `swift build` (debug) | ✅ 22 s |
| `swift test` (XCTest) | ✅ **61개 0 실패** (27.3 s) — 기존 56 + 수신처 레지스트리 5 |
| `scripts/make-app.sh` | ✅ release 앱 번들 + `AuditoryLink-0.2.0-macOS.zip` 아티팩트 |
| `scripts/ci-selftest.sh` + `ci_driver.py` (헤드리스 E2E, 6개 MCP 툴 전체 흐름) | ✅ |
| `scripts/bench-selftest.sh` (QA-07) | ✅ 100회 × 8,000 ms: p50 **5.03 ms**, p95 **7.91 ms**, p99 **12.4 ms**, max **18.3 ms**, 오류 0, 기준 p95 ≤ 500 ms 통과 |

참고: 같은 커밋 계열의 이전 run(50640639355, `4332301`)은 워크플로 아티팩트 이름이 0.1.0으로 남아 있어 Upload 단계만 실패했고(빌드·테스트·E2E는 통과), 워크플로 수정(`7f30799`) 후 전체 통과했습니다.

## 4. v0.3 맥 로컬 검증 (2026-12-21, MacBook Air macOS 27.2, Swift 6.4.2)

| 단계 | 결과 |
|---|---|
| `swift build` | ✅ 20.99 s |
| `swift test` | ✅ **70개 0 실패** (22.7 s) — 기존 61 + 쿨다운 4 + SEC 3 + 감사 로그 2 |
| `scripts/ci-selftest.sh` (헤드리스 E2E) | ✅ SELFTEST OK — 6개 툴, 승인 허용/거절, WAV 192,044 B, PNG 1024×256, version 0.3. 첫 실행은 릴리스 바이너리가 낡아(v0.1) 실패 → 스크립트가 빌드 후 실행하도록 수정(`4989fd8`) |
| `scripts/bench-selftest.sh` (QA-07) | ✅ 100회 × 8,000 ms: p50 **3.69 ms**, p95 **5.26 ms**, p99 **6.25 ms**, max **9.84 ms**, 오류 0 |

미검증: 승인 창 첫 클릭의 CRD 원격 클릭 실기 재검증(피클 검수 단계).

## 5. v0.4 DAW 데이터 어댑터 검증 (2026-12-21)

v0.4의 핵심은 모의/스텁이 아니라 **실제 포맷 파싱 → 통합 `DAWSession` → HTTP → MCP JSON-RPC**까지 검증하는 것이다. XCTest는 기존 70개 + v0.4 35개 = **105개**다.

| 테스트 파일 | 수 | 검증 내용 |
|---|---|---|
| `DAWReaperTests.swift` | 8 | `.rpp` 픽스처 파싱(글로벌·마스터·마커/리전·트랙 4개·FXCHAIN VST3/AU/JS·PARMENV·VOLENV2·ITEM WAVE/MIDI `E`/`e` delta-tick 노트·AUXRECV→센드·폴더 부모/깊이), 가짜 Web Remote HTTP 응답 병합·라이브 전용 세션·연결 실패 폴백·누락/손상 진단 |
| `DAWAbletonTests.swift` | 8 | gzip `.als` XML 픽스처 파싱(LiveSet·MainTrack Tempo/TimeSignature 인코딩·Master·4 트랙 종류·Mixer·Sends·Devices VST3/내장·AudioClip/MidiClip·KeyTracks/Notes·배열/세션 클립·AutomationEnvelopes·Locators·Transport·TimeSelection), 비압축 XML 폴백, 오류, OSC 1.0 인코딩/디코딩, 가짜 OSC로 라이브 상태 조회·병합·OSC 전용·무응답 진단·early abort |
| `DAWLogicPTSLTests.swift` | 9 | `.logicx` 번들(ProjectInformation/MetaData/DisplayState plist) 파싱·폴더형·자리표시 폴백·오류, 가짜 Logic 프로세스 감지, PTSL 명령/응답 매핑(9개 명령)·미설정/미연결 진단·부분 실패 경고·HTTP 브리지 봉투 |
| `DAWIntegrationTests.swift` | 10 | `AuditoryLinkServer` HTTP: capabilities 어댑터 상태·supported_data, `GET/POST /v1/session`(summary/full/track_ids/오류), `/v1/track`, `/v1/midi`(페이징·비트/클립 필터·오류·감사 로그), 미연결 UNSUPPORTED, `DAWManager` 자동 감지(REAPER Web Remote·AbletonOSC·확장자 선택), `daw.json` 로드/손상, **실제 `auditory-link-mcp` stdio 프로세스**로 8개 툴 + `get_session`/`get_track_detail`/`get_midi_notes` JSON-RPC 엔드투엔드 |

### 5.1 픽스처에서 실제 파싱·검증된 DAW 데이터 항목

| DAW | 픽스처 | 검증된 항목(테스트 단언) |
|---|---|---|
| **REAPER** | `.rpp` 텍스트 (`reaperFixtureText`, `scripts/fixtures/selftest_project.rpp`) | DAW 버전 `7.16/macOS-arm64`, TITLE, `TEMPO 120 4 4`→BPM·4/4, `SAMPLERATE 48000`, `CURSOR 42.5`→초/박, `SELECTION 10 20`·`LOOP 1`→선택/루프, `MARKER`(마커) + `MARKER` 2줄(리전 4→12s, 색 `#0000ff`), 마스터 `MASTER_VOLUME 0.5 -0.25`(−6.02 dB·팬 −0.25·색 `#8c61ff`), `MASTERFXLIST` VST3 `Master Limiter`(Acme Audio), 트랙 4개(Lead Vocal/Drums/Bass Synth/FX Bus): GUID, index, 이름, 유형(audio/instrument/bus), soloed/armed/muted, 볼륨 dB·팬, 색, `REC` 입력 라우팅(`stereo 1/2`·`all_midi_inputs`·`none`), `MAINSEND` 출력 라우팅, `FXCHAIN` 3개(VST3 `bx_digital V3`/Plugin Alliance/바이패스, VST3 `Pro-Q 4`/FabFilter/프리셋 `Program 1`/`Gain` 0–24 기본 12, JS `Volume Tool`/Cockos/slider 1.0·2.0, AU `AUSampler`/Apple/instrument), `PARMENV` 파라미터(`Bypass / bx_digital V3`·`Gain`)와 오토메이션 포인트(초·박), `VOLENV2` 레인, `AUXRECV` 역매핑 센드(Lead→Drums −6.02 dB post-fader, Lead→FX Bus 0 dB, Bass Synth→Drums −12.04 dB pre-FX), 오디오 클립 2개(이름·초/박 시작·길이·뮤트·루프·소스 파일), MIDI 클립(`Bass Line` 2s→4박·길이 8박) `E`/`e` 이벤트 3노트: `[36,100,4.0,1.0,1]`·`[48,127,5.5,1.0,2]`·`[28,51,6.5,0.5,1]`, Web Remote 응답(`TRANSPORT` playing 15.5s·`BEATPOS` beat 31·bar 8·4/4·`TRACK` 0/1/2: 이름·flags 24 muted+soloed·볼륨 0.25→−12.04 dB·팬 −0.5·피크 −60→−6.0 dB·색 `#00ff00`, 마스터 피크 −30→−3.0 dB·`GET/REPEAT 1`) 병합 후 파일 데이터 보존 |
| **Ableton Live** | gzip `.als` (XML `alsFixtureXML`) | `Creator="Ableton Live 12.0.1"`→버전 12.0.1, `MainTrack` Mixer `Tempo` 124, `TimeSignature` Manual 201→4/4, `Volume` 0.7079→−3.0 dB, Limiter, `Transport` LoopOn/LoopStart 8/LoopEnd 24/CurrentTime 12→박+초, `TimeSelection` 4..12, `Locators` "Chorus" 16박, 트랙 4종: AudioTrack `Kick In`(Id 2, 색 `#ff0000`, Solo, 볼륨 −6.02 dB, 팬 −0.3, 입력 "Ext. In 1/2", 출력 "Master"), 활성 센드만 1개(`Reverb` 반환 트랙 −12.04 dB post-fader), 내장 `Eq8`(Gain 3.5·Frequency 1200), VST3 `PluginDevice` `FabFilter Pro-C 2`(custom "Vocal Comp", 바이패스, Threshold −18.5·Ratio 4), `AudioClip` "Kick Loop"(4박 시작·8박 길이·루프·샘플 `Samples/Kick.wav`), `AutomationEnvelope` PointeeId 16136→레인명 "Volume"·포인트 2(1.0→0.5, −63072000 초기점 제외), MidiTrack `Synth Lead`(groupId 4→parent, MIDI 입력 "Ext: All Ins", `Wavetable` custom "Lead Synth"·FilterCutoff 800, 배열 `MidiClip` "Hook" 8박 시작·4박 길이·노트 3(비활성 노트 제외: 60@8.0·60@8.5·64@9.0 dur 1.5), 세션 슬롯 `ClipSlotList` "Slot A" 1노트(67@0), Volume 레인), GroupTrack `Drums Bus`(bus), ReturnTrack `Reverb`(return, `Reverb` DecayTime 2.5). OSC: `/live/song/get/tempo` 128.5·3/4·32.5박·재생·루프 8+16·트랙명 2개·볼륨/팬/뮤트/솔로/암 응답 파싱, `.als`에 125 BPM·20박·트랙명·볼륨·뮤트 병합 시 클립/플러그인/센드 보존, OSC 전용 세션, 무응답 시 tempo 질의 1회 후 중단 |
| **Logic Pro** | `.logicx` 번들(3개 XML plist) | `Resources/ProjectInformation.plist`(`LastSavedFrom "Logic Pro 12.0.1 (6590)"`, `VariantNames`), `Alternatives/000/MetaData.plist`(`BeatsPerMinute 110`, `SampleRate 48000`, 3/4, `NumberOfTracks 3`), `DisplayState.plist` 트랙 이름 `Vocals/Guitar/Bass`, 폴더형(`MySong/MySong.logicx`), DisplayState 없음→`Track 1..3` 자리표시+경고, MetaData 없음→`invalidFormat`, 가짜 프로세스 감지(실행+열린 `.logicx`)·미실행 진단 |
| **Pro Tools (PTSL)** | 가짜 `PTSLTransport` + HTTP 브리지 봉투 | `GetSessionName` "Mix Song", `GetSessionSampleRate` 48000, `GetSessionLength`, `GetTransportState TS_TransportPlaying`→playing, `GetTransportArmed`, `GetPlaybackModes [PM_Normal, PM_Loop]`→loop, `GetTimelineSelection` 1.5..4.5, `GetMemoryLocations`(Verse region 0..8·Solo marker·End marker), `GetTrackList` 3트랙(Vocal audio/Keys midi/Reverb aux→bus), 명령 9개 매핑·부분 실패 경고·미설정 진단(요구사항·명령 목록·프로세스 감지)·미연결 진단·HTTP 브리지 `{response}`/`{error}` 봉투 |
| **서버·MCP** | 실제 서버 + 실제 `auditory-link-mcp` 프로세스 | `get_capabilities.session_adapter`(daw=reaper, connected_adapter, adapters 4, supported_data 18항목, detail_tools 3), `get_session` summary 전역·트랙 요약, `detail:"full"`+`track_ids` 필터(플러그인·파라미터·센드·클립·오토메이션 요약·포인트 생략), `get_track_detail`(파라미터·오토메이션 포인트 캡·MIDI 노트), `get_midi_notes`(3노트·컬럼·페이징·박/클립 필터·오류), 미연결 시 `daw:null`/`Main Mix`/422 UNSUPPORTED, 잘못된 인자 400·없는 트랙 404, 감사 로그 `get_track_detail`/`get_midi_notes` 메타 기록, `DAWManager` 자동 감지·확장자 선택·`daw.json` 파싱/손상 |

### 5.2 v0.4 CI 실행 결과 (run 50695054424 · PR #1 · 브랜치 `v0.4/daw-adapters` · 커밋 `1af5dfa`)

| 항목 | 결과 |
|---|---|
| 전체 run | **success** — [Actions run 50695054424](https://github.com/WONHEEJANG/auditory-link/actions/runs/50695054424) (2m 42s) |
| Build (debug, all targets) | success |
| Unit + integration tests (XCTest) | **105개, 0 실패** (30.85 s) — 기존 70개 회귀 0건 + v0.4 35개 |
| Build app bundle (release, ad-hoc signed) | success (`AuditoryLink-0.4.0-macOS.zip`, CI 호환 복사 `AuditoryLink-0.3.0-macOS.zip`) |
| Headless E2E self-test (`ci-selftest.sh`) | **PASSED** — 실제 앱 + `auditory-link-mcp` stdio로 8개 툴 전체 흐름, `scripts/fixtures/selftest_project.rpp` 파싱(reaper 연결, tempo 128, 트랙 2개, get_session full/track_ids, get_track_detail, get_midi_notes 3노트·페이징·필터), 원음 승인·쿨다운·스펙트로그램·NO_SIGNAL/STALE_RANGE |
| QA-07 벤치 (`bench-selftest.sh`) | **PASSED** — 100회 × 8초 `measure_range`: p50 **3.19 ms**, p95 **3.97 ms**, p99 **4.58 ms**, max 4.96 ms, 오류 0 (기준 p95 ≤ 500 ms) |
| Upload app archive | success |

참고: 같은 커밋 이전의 PR run [50694847982](https://github.com/WONHEEJANG/auditory-link/actions/runs/50694847982)는 105개 중 테스트 기대값 2건(OSC probe 질의 횟수 1→2, macOS `/private/var` 심링크 경로 비교)으로 실패했고, 테스트만 고쳐 재실행한 run 50695054424에서 전부 통과했다.

### 5.3 v0.4에서 실기 미검증인 항목

- 실제 REAPER·Ableton Live·Logic Pro·Pro Tools 세션에 어댑터를 붙인 라이브 검증은 하지 않았다(합성 픽스처·가짜 전송 계층으로 파싱·매핑 검증).
- Logic 바이너리 `ProjectData`(플러그인·믹서·클립·MIDI·오토메이션)는 비공개 포맷이라 미파싱.
- Pro Tools는 실제 PTSL gRPC 연결 없이 JSON 브리지 봉투·응답 매핑만 검증.
- REAPER Web Remote / AbletonOSC는 가짜 전송 계층으로 검증했고 실제 DAW 프로세스와의 UDP/HTTP 통신은 미검증.

## 6. v0.5 검증 (2026-12-21 · 5차 사이클)

- 변경 요약: PRD §12 — REAPER 템포 맵(`TEMPOENVEX`), Ableton `.als` 샘플레이트(`SampleRef/DefaultSampleRate`)·추가 필드·파라미터 `normalized`·MainTrack 오토메이션 타깃, Logic `.logicx` `Media/` 목록·SMF `.mid` 요약, 메뉴막대 수신처 관리(DB 아님 — `recipients.json` 편집·저장).
- 신규 XCTest: `REAPERTempoMapTests` 5 + `DAWTempoMapTests` 3, `DAWAbletonV05Tests` 6, `LogicMediaV05Tests` 7(+ SMF 단위 검증 포함), `RecipientRegistryTests` v0.5 3 — 총 **신규 24개**.
- 기존 105개 회귀 0건 전제: REAPER 맵 없는 픽스처 기대값 불변(`testNoTempoEnvMatchesSingleTempoBehaviour`), Ableton 픽스처 확장 필드 외 기존 단언 유지, Logic `.logicx` 기존 9개 유지.
- CI 결과(로컬 워크스페이스에는 Swift 없음 → GitHub Actions macos-15에서 확인): [run 50699499815](https://github.com/WONHEEJANG/auditory-link/actions/runs/50699499815) · PR #2 · 커밋 `84b871d` — **success**: Build(debug) ✅ · XCTest **130개 0 실패** (21.64 s) ✅ · `make-app.sh` release 번들(0.5.0) ✅ · 헤드리스 E2E `SELFTEST OK — all assertions passed` ✅ · QA-07 벤치 PASSED — 100회 × 8,000 ms: p50 **3.64 ms**, p95 **4.28 ms**, p99 **5.0 ms**, max **5.83 ms**, 오류 0 (기준 p95 ≤ 500 ms) · 아티팩트 업로드(0.3.0 호환 이름) ✅. 직전 run 50699224809(`b132a9c`)는 130개 중 5실패(SMF 헤더 청크 skip 버그, 픽스처에 추가한 Tempo 오토메이션 레인 수 기대값, 정리 테스트의 유효 8s 포인트 누락) → 수정 후 전부 통과.
- 맥북 실기 검증: v0.5 실기 검증 완료(§6.1) — 승인 후 WAV·스펙트로그램·실제 `.logicx`(Logic Pro 13.0.1 실사용 프로젝트) 파싱 포함.

### 6.1 v0.5 맥북 실기 검증 (2026-12-21 17:20~17:40 KST · MacBook Air macOS 27.2.1 · Swift 6.4.2 · Chrome Remote Desktop)

맥북 `~/Documents/auditory-link`를 `edefac3`(v0.5)으로 `git pull` → `bash scripts/make-app.sh` → `dist/AuditoryLink.app`(0.5.0 번들, zip `AuditoryLink-0.5.0-macOS.zip` 1,416,890 B) 빌드·실행.

| 항목 | 결과 |
|---|---|
| 권한 | 첫 실행 기존 권한 유지(시스템 오디오 녹음). Nacre 프로젝트를 `~/Music`에서 직접 열면 macOS Media & Apple Music 권한 프롬프트가 떴고 CRD 클릭이 먹지 않아 `killall UserNotificationCenter`(권한 결정 미기록) 후 `/tmp` 복사본으로 검증 |
| QA-01 캡처 | `state:"capturing"`, `capture.active:true`, `source.kind:"system_output"`·`source.name:"시스템 전체 출력"`, 48,000 Hz, `resampled:false`, channels `["L","R"]` |
| QA-03 측정 | `afplay` 441 Hz 사인(L 0 dBFS / R −6.02 dBFS) 재생 중 `measure_range 1000 ms` → 창별 `peak_dbfs [0.0, −6.02]`, `rms_dbfs [−3.0, −9.0]` (이론값 일치, range r3·pass p3) |
| 스펙트로그램 | `get_spectrogram` r1 → PNG 1024×256, 13,298 B, PNG 시그니처 정상(`png_signature_ok:true`, sha256 `dc43874b4ea84637…`) |
| QA-04·06 원음 승인 | `get_audio` r3(1000 ms) → `[0.0s] http=409 reason=APPROVAL_PENDING` → 승인 창("claude-desktop에 최근 1초를 한 번 보낼까요? / get_audio · 메인 믹스 · 스테레오 · 세션 s1 · 구간 r3 · 1,000 ms", 30초 카운트다운) → CRD로 **「한 번 허용」 클릭 성공** → 폴링이 **200 OK**: `wav_bytes 192,044`, `frames 48,000`, `duration_ms 1000`, `format wav_pcm_s16le`, `recipient claude-desktop`, `sha256 c42e45e9c3273ab6…`, `sha256_match:true` |
| DAW 어댑터 (Logic) | 자동 감지 `Quickstart.logicx`(Logic Pro 앱 번들 템플릿): `daw_name:"Logic Pro"`, tempo 120 BPM · 4/4 · 48 kHz · 27트랙, `DisplayState.plist` 트랙 이름 없음 → `Track 1..27` 자리표시 + warning. 실제 사용자 프로젝트 `Nacre.logicx`(`~/Music/Logic/Nacre`, /tmp 복사본): `daw_version "Logic Pro 13.0.1 (7801.111.1)"` · 76 BPM · 4/4 · 48 kHz · 8트랙 · `media{count:0}` · `bundled_midi{count:0,total_notes:0}` · warning에 미파싱 항목(ProjectData 등) 명시 |
| 기타 | REAPER·Ableton·Pro Tools 앱은 맥에 미설치라 라이브 연결은 미검증(픽스처·가짜 전송 계층 XCTest로 검증). 테스트 후 맥 정리: `daw.json`·`/tmp/al_test` 삭제, 앱 종료, CRD 세션 닫음. 증적 스크린샷 10장은 원희 님 핸드오프 `handoffs/🎧-오디토리링크-실기검증-유저중심-개선-1차/evidence/` |

## 7. v0.6 검증 (2026-12-21 · 6차 사이클 — `analyze_range` 믹스 진단)

- 추가: MCP 툴 **9개** — `analyze_range {session_id, range_id}` → 파생 측정(원음 아님·승인 불요): `levels`(peak/rms dBFS, crest, headroom, clipped_samples, dc_offset), `dynamics`(250 ms 창 RMS min/max/range), `stereo`(phase_correlation, mono_sum_loss_db, stereo_balance_db, side_mid_ratio_db), `loudness`(ITU-R BS.1770-4 integrated LUFS, momentary max, gating blocks), `spectrum`(8밴드 — sub/bass/low_mid/mid/high_mid/presence/brilliance/air — energy_dbfs·share_pct, centroid_hz, dominant_band), `flags`, `warnings`, `summary`, `method`. HTTP `POST /v1/analyze`; `get_capabilities.analysis` 추가. 프로토콜 `0.6`, MCP `0.6.0`, 앱 `0.6.0`.
- 신규 XCTest: `MixAnalyzerTests` 10개(동상 사인 레벨·스테레오, 밸런스/사이드미드, 역상 위상, 다이나믹스 범위, BS.1770 기준(듀얼 모노 0 dBFS 997 Hz → 0.0 LUFS; 단일 채널 → −3.01; −20 dB → −20.0), 게이팅(조용한 꼬리 제거), 짧은 구간 null+warning, 4개 주파수 밴드·센트로이드, 클리핑/DC/무음 플래그) + ServerTests `testAnalyzeRangeEndpointValidationAndPayload`(200 페이로드·버전 0.6·감사 로그 메타만·400/410·다른 수신처 410·measure_only에서도 200) + 기존 capabilities/도구 목록 기대값 9개 갱신 + MCP 통합 테스트 `analyze_range` 호출·검증.
- 온보딩(같은 사이클): 메뉴막대 **"MCP 연결"** 섹션 — `Claude Desktop` · `Codex` · `기타 JSON` 설정 스니펫을 클릭 한 번에 클립보드 복사(`MCPConfigSnippets` + `MenuBarView`, 접근성 id `mcp-copy-claude`·`mcp-copy-codex`·`mcp-copy-generic`), 설정 파일 경로 안내. `MCPConfigSnippetsTests` 3개.
- CI 결과 (v0.6, PR #3): 1차 50763593446 빌드 실패(`Any(...)` 생성자) → 50763916070 테스트 2건 실패(DAW E2E 툴 수 8→9, BS.1770 게이팅 기대값) → run [50764535044](https://github.com/WONHEEJANG/auditory-link/actions/runs/50764535044) (`326fe68`) **success** — Build ✅ · XCTest **141개 0 실패** (35.86 s) · `make-app.sh` 0.6.0 ✅ · 헤드리스 E2E `SELFTEST OK — all assertions passed`(툴 9개 + `analyze_range` 값: peak [0.00, −6.02], overall RMS −5.05, crest 5.05, headroom 0.00, clipped 0, 상관 1.000, 모노 손실 −0.46, 밸런스 6.02, 사이드/미드 −9.54, LUFS −2.03, gating 7/7, centroid 1000.0 Hz, mid share 100.00%, flags `[low_headroom, stereo_imbalance]`) · QA-07 벤치 p50 **4.06** / p95 **7.57** / p99 9.51 / max 14.79 ms (기준 ≤500) · 아티팩트 업로드 ✅. 온보딩 커밋(`5332f6a`) CI: run [50765059931](https://github.com/WONHEEJANG/auditory-link/actions/runs/50765059931) **success** — XCTest **144개 0 실패**(44.23 s, `MCPConfigSnippetsTests` 3개 포함), 헤드리스 E2E `SELFTEST OK`, QA-07 벤치 p50 **5.18** / p95 **8.04** ms, 아티팩트 업로드 ✅. PR #3 머지 커밋 `137f40a`, 최종 문서 커밋 `db8241e` main CI run [50765806745](https://github.com/WONHEEJANG/auditory-link/actions/runs/50765806745) **success**. **v0.6.0 릴리스**: 태그 `v0.6.0`→`db8241e`, 자산 `AuditoryLink-0.6.0-macOS.zip` 1,550,337 B, sha256 `8433859f2cb3be714a14bf59575fddd2ea06c7363c7e8f46735552a4e6e1c6eb`.


## 8. v0.7 검증 (2026-12-21 · 7차 사이클 — Logic 맥락·`compare_ranges`·`--doctor`)

- 추가: MCP 툴 **10개** — ⑩ `compare_ranges {session_id, range_id_a, range_id_b}` → A↔B 델타(`delta = B − A`): `loudness`(integrated/momentary LUFS)·`levels`(peak/RMS/crest/headroom/clipped)·`stereo`(상관/모노 손실/밸런스/사이드미드)·`spectrum`(centroid·dominant_band changed·8밴드 energy/share `{a,b,delta}`)·`flags{a,b,added,removed}`·`warnings`·`summary`·`method`. HTTP `POST /v1/compare`, `get_capabilities.comparison`.
- Logic `ProjectData` 읽기 전용 파서(`LogicProjectDataParser`): `qeSM`(classId 0x17) record+0x34 이름 → 트랙 이름, `AuCO` record+0x61 → `daw.mixer_strips`, `MetaData.plist` `SongKey`/`SongGenderKey` → `daw.key_signature`. 컨테이너/자리표시 이름 필터, 레코드 워크 정합성·잘림 처리(`formatValid`).
- 자가 진단 `auditory-link-mcp --doctor`(`MCPDoctor`, `Doctor.swift`) + 메뉴막대 \"자가 진단\" 섹션·\"진단 복사\".
- 신규 XCTest: `LogicProjectDataTests` 4, `MCPDoctorTests` 6, `MixAnalyzerTests` compare 2, `ServerTests.testCompareRangesEndpointDeltaAndValidation` 1 + 기존 버전·툴 수 기대값 갱신(0.6→0.7, 9→10) + MCP 통합 `compare_ranges` 호출 검증.
- 프로토콜 `0.7`, MCP `0.7.0`, 앱 번들 `0.7.0`.
- CI 결과: PR #4 run [50773237485](https://github.com/WONHEEJANG/auditory-link/actions/runs/50773237485) (`7bc9865`) **success** — Build ✅ · XCTest **157개 0 실패** (30.09 s) · `make-app.sh` 0.7.0 ✅ · 헤드리스 E2E `SELFTEST OK — all assertions passed`(툴 10개 + `compare_ranges`: A −2.03 LUFS·delta 0.000·peak delta 0·상관 delta 0·8밴드 delta·flags delta 빈 배열·누락 인자 BAD_REQUEST) · QA-07 벤치 p50 **3.29** / p95 **3.53** ms · 아티팩트 업로드 ✅. 직전 run 50772542673은 테스트 2축 실패(테스트의 ProjectData 태그 바이트 순서 오류, 250 Hz K-weighting LUFS 기대값 −8.06→−6.87, 동일 분석 flags removed 기대) → 수정. 머지(`3381704`) 후 main run 50773974691 success(157개 0 실패). 실기에서 `*오토 메이션` 접두 컨테이너 이름이 필터되지 않는 것을 발견 → `d63a649`에서 정규화(접두 `*`/`•`/`-` 제거) + 테스트 케이스 추가 → main run [50774981874](https://github.com/WONHEEJANG/auditory-link/actions/runs/50774981874) **success** — 157개 0 실패(37.39 s) · E2E `SELFTEST OK` · 벤치 p50 **4.72** / p95 **8.43** ms · 아티팩트 1,612,724 B. **v0.7.0 릴리스**: 태그 `v0.7.0`→`d63a649`, 자산 `AuditoryLink-0.7.0-macOS.zip` 1,625,572 B, sha256 `e3e07999c38a536834b776fec7961d24d7def957af740d76673b91b6091e0b28`(릴리스 자산 재다운로드로 일치 확인), https://github.com/WONHEEJANG/auditory-link/releases/tag/v0.7.0.
- 맥북 실기 검증 (2026-12-21 18:44~19:02 KST · MacBook Air macOS 27.2.1 · CRD): main `d63a649` `git pull` → `bash scripts/make-app.sh` → `dist/AuditoryLink.app`(0.7.0)·`AuditoryLink-0.7.0-macOS.zip` 빌드 → 실행(pid 57766) → 시스템 오디오 녹음 TCC 「허용」.
  - **`--doctor`**: `endpoint.json — 0600 · v0.7 · pid · 127.0.0.1:55610 · token 있음(43자)` · `app process — 실행 중` · `HTTP API — GET /v1/capabilities → 200 (181 ms)` · `capture — capturing · 시스템 전체 출력 · 48000 Hz · 버퍼 0 ms` · `policy — approval_required` · `approval — 대기 없음` · `DAW adapter — Logic Pro (logic) · /tmp/al_live/Nacre.logicx` · `MCP client — Claude Desktop/Codex 설정 없음(INFO)` · **결과: 오류 0개 · 경고 0개 — 정상**.
  - **`get_session` 실사용 `Nacre.logicx`**(/tmp 복사본, daw.json logic): `tracks 8`, tempo 76, 4/4, **`key F minor`**, 이름 `Smoked organ · Upright bass · Blue velvet · Vibraphone · Chamber strings · Wah clavinet · Night kit · Celesta`, `mixer_strips` `Audio 1..3 · Input 1..2 · Aux 1..2 · Inst 1..`. (수정 전 `d63a649` 이전 빌드에서는 `*오토 메이션` 9개가 이름으로 남아 17트랙으로 나옴 → `d63a649` 필터 후 8트랙·MetaData `NumberOfTracks`와 일치.)
  - **실재생 측정**: `afplay` 440 Hz(L 0.5/R 0.25) 2.0 s → `measure_range 1000 ms` **r3/p3**, 880 Hz(L 0.25/R 0.25) 2.0 s → **r4/p3**(같은 재생 회차). `analyze_range r3` → **LUFS −8.75**, peak −6.02 dBFS, 상관 1.0, dominant `low_mid`, centroid 440 Hz, flags `[stereo_imbalance]`.
  - **`compare_ranges` r3→r4**: ΔLUFS **−3.53 LU**(−8.75→−12.28), Δpeak **−6.02 dB**(−6.02→−12.04), ΔRMS −3.98 dB, Δ상관 0.000, dominant `low_mid`→`mid`(changed true), flags removed `[stereo_imbalance]`, summary·8밴드 delta 포함.
  - **메뉴막대 자가 진단**: 상태 capturing(수집 중)·48 kHz 2ch / 소스 / 정책 approval_required(원음 1회 승인) / 엔드포인트 `127.0.0.1:55612 · endpoint.json 0600` / `DAW: Logic Pro (logic) · Nacre · key F minor · 8트랙 · Smoked organ, Upright bass, Blue velvet, Vibraphone …` / 수신처 등록 0개. **"진단 복사"** 클릭 → **"복사됨"** 표시 확인.
  - 정리: `daw.json` 삭제 · `/tmp/al_live`·`/tmp/al_inspect` 삭제 · 앱 종료. 스크린샷 증적은 `handoffs/🎧-오디토리링크-유저중심-개선-2차/evidence/`.
  - 참고: 맥에서 `swift test`를 그대로 돌리면 로컬 `daw.json`(Logic 프로젝트 연결) 때문에 `no_daw_adapter` 기대 테스트 10건이 실패한다(CI 클린 환경에서는 157/157 통과) — 코드 문제 아님, 실기용 설정 때문.

## 9. v0.8 검증 (2026-12-21 · 8차 사이클 — Logic 마커·비교 진단 플래그·톤 밸런스)

- 추가: **Logic 타임라인 마커·템포 맵** — `ProjectData` `qSvE` classId `0x16` 마커 이벤트(48 B, `0x12`, tick = position−38,400, link)와 `qSxT` RTF 이름(link 매칭, `LogicRTFText` CP949 `\'hh`·`\uN`) → `daw.markers`(name·kind·position_beats·position_seconds). 템포 이벤트(classId 3, `0x60`, BPM×10,000) 2개 이상 → `daw.tempo_map`. 최대 64개, 형식 불일치 warning. `DAWDataCapabilities.logic`에 `markers`·`tempo_map`.
- 추가: **`compare_ranges`** — `loudness_guard{delta_lufs, threshold_lu:1.5, mismatch, note}`, `comparison_flags[]`(loudness_mismatch·low_end_buildup/reduction·mud_buildup/reduction·harshness_shift/reduction·air_gain/loss·headroom_loss·clipping_increase·crest_reduction·mono_regression·stereo_balance_shift), `flag_notes`, `tone_balance`(매크로 share {a,b,delta}), summary 보강.
- 추가: **`analyze_range`** — `tone_balance`(low/low_mid/mid/high/air share·tilt_db·definitions), `dynamics.loudness_range_hint_lu`. 카파빌리티 metrics에 `tone_balance`·`comparison_flags`·`loudness_guard`.
- 신규 XCTest: `LogicProjectDataMarkerTests` 4(마커 이벤트·RTF 이름 매칭·0x11 무시 / 형식 불일치 flag / RTF CP949·`\uN`·공백 / 템포 맵 2개에서 마커 초 15.2727 s·`daw.markers`·`tempo_map` JSON), `MixAnalyzerTests` v0.8 5(tone_balance·loudness_range_hint_lu / loudness_mismatch 가드 / 밴드 빌드업 4종 / headroom_loss·clipping_increase·mono_regression / crest_reduction) + `ServerTests` compare 신규 필드 검증·MCP 통합 `comparison_flags`·`loudness_guard` 확인. 총 **166개**.
- 프로토콜 `0.8`, MCP `0.8.0`, 앱 번들 `0.8.0`.
- CI 결과: PR #5 run [50781152448](https://github.com/WONHEEJANG/auditory-link/actions/runs/50781152448) (`6558d4c`) **success** — Build ✅ · XCTest **166개 0 실패** (38.21 s) · `make-app.sh` 0.8.0 ✅ · 헤드리스 E2E `SELFTEST OK — all assertions passed`(analyze `tone_balance mid share 100.00%, tilt −1.93 dB`·`loudness_range_hint_lu present`, compare 동일 구간 `comparison_flags []`·`loudness_guard mismatch false`·`tone_balance macro shares with delta`·`mix_flags none`) · QA-07 벤치 p50 **3.69** / p95 **6.46** ms · 아티팩트 `AuditoryLink-0.3.0-macOS.zip` 1,661,380 B. 머지 `8e68edf` 후 main run [50782555792](https://github.com/WONHEEJANG/auditory-link/actions/runs/50782555792) **success** — 166개 0 실패, E2E OK, 벤치 p50 4.28 / p95 6.44 ms, 아티팩트 1,661,326 B. Release [v0.8.0](https://github.com/WONHEEJANG/auditory-link/releases/tag/v0.8.0) 자산 `AuditoryLink-0.8.0-macOS.zip` 1,673,628 B · sha256 `f187c736f55d733322505f658d28730f3fbd8d10876e00b9d315647607bd241e` (Info.plist 0.8.0 확인, 다운로드 후 해시 일치).
- 맥북 실기 검증 (2026-12-21 19:41~19:53 KST · MacBook Air macOS 27.2.1 · CRD): main `8e68edf` `git pull` → `bash scripts/make-app.sh` → `dist/AuditoryLink.app`(0.8.0) 빌드 → `daw.json {"adapter":"logic","logicProject":"/tmp/al3/Nacre.logicx"}` → 앱 실행(pid 59845) → 시스템 오디오 녹음 TCC 「허용」.
  - **`--doctor`**: `endpoint.json — 0600 · v0.8 · pid 59845 · 127.0.0.1:55613 · token 있음(43자)` · `app process — 실행 중` · `HTTP API — 200 (267 ms)` · `capture — capturing · 시스템 전체 출력 · 48000 Hz · 버퍼 0 ms` · `policy — approval_required` · `approval — 대기 없음` · `DAW adapter — Logic Pro (logic) · /tmp/al3/Nacre.logicx` · `MCP client — INFO` → **오류 0개 · 경고 0개 — 정상**.
  - **`get_session` 실사용 `Nacre.logicx`**: tracks 8 · tempo 76 · 4/4 · key `F minor` · 트랙 이름 8개 · **`markers` 8개** — `00  Pearl`(0박 · 0 s) · `Verse1`(16박 · 12.6316 s) · `Pull1`(48 · 37.8947 s) · `Tide1`(64 · 50.5263 s) · `Glass1`(96 · 75.7895 s) · `Verse B1`(112 · 88.4211 s) · `High Tide1`(144 · 113.6842 s) · `Foam1`(176 · 138.9474 s). `tempo_map:null`(단일 템포).
  - **실재생 측정·분석**: `afplay` 440 Hz(0.45, 2.2 s) → `measure_range 1000 ms` **r5/p6**, 440 Hz(0.12) → **r6/p6**, 110+440+3000 Hz(0.22씩) → **r7/p6**(같은 회차 p6 — 톤 종료 직후 `terminate`로 연결).
    - `analyze_range r5`: LUFS **−7.62**, `tone_balance` low 0 / low_mid 100 / mid 0 / high 0 / air 0 %(440 Hz가 low_mid 대역), **tilt −22.29 dB**, `loudness_range_hint_lu: 0`, summary `tone 0.0/100.0/0.0 % (low/mid/high) · tilt -22.3 dB`.
    - **`compare_ranges r5→r6`(같은 음색, −11.5 dB 음량)**: ΔLUFS **−11.48 LU**, **`loudness_guard.mismatch:true`**, `comparison_flags:["loudness_mismatch"]`, summary에 `⚠ loudness_mismatch (ΔLUFS -11.48 LU, |Δ| ≥ 1.5 LU): 대역 비교는 음량 보정 관점으로 해석 · mix_flags: loudness_mismatch`.
    - **`compare_ranges r5→r7`(음량 유지, 저역·고중역 추가)**: ΔLUFS **+0.02 LU**, `mismatch:false`, `comparison_flags:["low_end_buildup","mud_reduction","harshness_shift","headroom_loss"]` — flag_notes `low_end_buildup +33.3 pp`, `mud_reduction −66.7 pp`, `harshness_shift +33.3 pp`, `headroom_loss −3.1 dB`; tone B low/mid/high 33.3/33.3/33.3 %, centroid 440.0 → 1183.3 Hz, crest 3.01 → 7.57 dB, peak −6.94 → −3.83 dBFS.
  - 정리: `daw.json` 삭제 · `/tmp/al3` 삭제 · 앱 종료(지원 폴더에 `audit.jsonl`만 남음) · CRD 세션 종료. 스크린샷 증적은 `handoffs/🎧-오디토리링크-유저중심-개선-3차/evidence/`.
  - 참고: CRD 텍스트 전송은 700자를 넘기면 가끔 1글자가 누락된다 — base64를 700자 이하 청크로 나눠 보내고 각 청크 md5를 확인해 우회했다(`crd-chunk-md5` 증적). `afplay` 첫 재생 직후엔 Core Audio 탭 버퍼가 비어 `NOT_ENOUGH_AUDIO`가 날 수 있어 1.3 s 대기 + 짧은 재시도 후 측정했다.

## 10. v0.9 검증 (2026-12-21 · 9차 사이클 — 장르 타깃 비교·Logic 박자표 변화·트랙 노트 활동·메뉴바 DAW 맥락)

- 추가: **장르별 타깃 프로파일 7종**(`pop`·`rock`·`hip_hop`·`rnb`·`lofi`·`jazz`·`edm`, 별칭 `R&B`·`hip-hop`·`lo-fi`·`electronic`·`재즈` 등) — `MixAnalyzer.targetProfiles`(LUFS·crest·5매크로 share·tilt_db 참고 범위, 휴리스틱). `analyze_range` 선택 인자 `target_genre` → `target_comparison{genre, display_name, matched, measured_metric_count, deviation_count, metrics, deviations[{metric, label, direction, delta, delta_unit, text}], flags, summary, basis}`. 알 수 없는 장르·비문자열은 `BAD_REQUEST`(`details.supported_genres`). `get_capabilities.analysis`에 `target_genres`·`target_profiles`·`target_genre_arg`·`target_profile_basis` 추가, `metrics`에 `target_comparison`.
- 추가: **Logic 곡 구조** — `ProjectData` `qSvE` classId `1` 박자표 시퀀스(80 B 헤더+48 B 변경) → `daw.time_signature_changes`(초기 시그니처·연속 중복 제외). `qSvE` role `0x17` 노트 시퀀스(32 B 이벤트, 유효 이벤트 과반이면 노트로 인정, 비정상 이벤트는 건너뜀)를 같은 record `idx`의 `qeSM` role `0x17` 트랙과 연결 → `daw.track_activity{tracks[{track_name, note_count, first/last_note_beat/seconds}], marker_sections[{marker_name, start/end_beat, active_tracks}], basis}`. `gRuA` 오디오 리전은 맥북의 Logic 프로젝트 8개 모두 0건이라 미파싱(`not_extracted`). `DAWDataCapabilities.logic`에 `time_signature_changes`·`track_activity` 추가.
- 추가: **메뉴바 DAW 맥락** — `MenuBarView` "DAW 맥락" 섹션(어댑터·프로젝트, `BPM · 박자표 · key · 마커 N · 트랙 N · 노트 트랙 N/M`, "세션 복사"(클립보드), "마커 보기" 토글 → 마커 이름·박·초 목록 `.frame(height: 92)`).
- 신규 XCTest: `MixAnalyzerTests` v0.9 3(프로파일 7종·별칭·중심 합 100 / `analyze(targetGenre:"R&B")` 편차·text·summary / `compareToTarget` within matched), `LogicProjectDataStructureV09Tests` 4(박자표 헤더+변경 2 파싱 / 형식 불일치 flag / note 시퀀스·idx 매칭·비노트 0x17 무시·비정상 1건 건너뛰기 / `.logicx` 번들 `time_signature_changes`·`track_activity`·`marker_sections` JSON) + `ServerTests`·`MCPIntegrationTests` target_genre·schema 검증 확장. 총 **173개**.
- 프로토콜 `0.9`, MCP `0.9.0`, 앱 번들 `0.9.0`.
- CI 결과: PR #6 run [50789590185](https://github.com/WONHEEJANG/auditory-link/actions/runs/50789590185)(`b31c453`) **success** — XCTest **173개 0 실패**(40.63 s) · E2E `SELFTEST OK`(`target_comparison rnb … deviation_count 7`, `mid +74.0 pp above rnb target (target 22.0–30.0 pp, measured 100.0 pp)`, `unknown target_genre -> BAD_REQUEST`) · 벤치 p50 3.9 / p95 6.44 ms · 아티팩트 1,771,454 B. 머지 `f75f4e6` main run [50790158020](https://github.com/WONHEEJANG/auditory-link/actions/runs/50790158020) **success**(173개 0 실패, 32.85 s, E2E OK, p50 3.39 / p95 4.03 ms). 후속 수정 `85de678`(Night kit 노트 610/611 — 비정상 선두 이벤트 1건 건너뜀) main run [50792112000](https://github.com/WONHEEJANG/auditory-link/actions/runs/50792112000) **success**(173개 0 실패, 43.54 s, p50 4.67 / p95 12.6 ms). 최종 `81e0107`(메뉴바 마커 목록 고정 높이 92 pt) main run [50793992222](https://github.com/WONHEEJANG/auditory-link/actions/runs/50793992222) **success** — 173개 0 실패(43.39 s), E2E OK, 벤치 p50 4.4 / p95 6.57 ms, 아티팩트 `AuditoryLink-0.3.0-macOS`(내부 `AuditoryLink-0.9.0-macOS.zip`, Info.plist 0.9.0·서명 포함) 1,786,393 B. 문서 커밋 후 태그 `v0.9.0`, Release [v0.9.0](https://github.com/WONHEEJANG/auditory-link/releases/tag/v0.9.0) 자산 `AuditoryLink-0.9.0-macOS.zip` 1,786,393 B · sha256 `cdd1825b3c49faf0498bed4d5413bfc4eebe967e1aaf86e9300723dd9fa87a65`.
- 맥북 실기 검증 (2026-12-21 20:24~20:56 KST · MacBook Air macOS 27.2.1 · CRD): main `81e0107` `git pull` → `bash scripts/make-app.sh` → `dist/AuditoryLink.app`(0.9.0, pid 63294) → `daw.json {"adapter":"logic","logicProject":"/tmp/al4/Nacre.logicx"}` → 앱 실행 → 시스템 오디오 녹음 TCC 「허용」.
  - **`--doctor`**: `endpoint.json — 0600 · v0.9 · pid 63294 · 127.0.0.1:55616 · token 있음(43자)` · `app process — 실행 중` · `HTTP API — 200` · `capture — capturing · 시스템 전체 출력 · 48000 Hz · 버퍼 0 ms` · `policy — approval_required` · `DAW adapter — Logic Pro (logic) · /tmp/al4/Nacre.logicx` → **오류 0개 · 경고 0개 — 정상**.
  - **`get_session` 실사용 `Nacre.logicx`**: tempo 76 · 4/4 · key `F minor` · markers 8 · `time_signature_changes: null`(4/4 헤더 1개·변경 0) · `track_activity.tracks` 8: Smoked organ **332**(0–188.07박, 0–148.48 s) · Upright bass 126 · Blue velvet 113 · Vibraphone 113 · Chamber strings 80 · Wah clavinet 198 · Night kit **610**(0–174.32박, 0–137.62 s) · Celesta 38(0–181.71박) — 총 1,610 노트 · `marker_sections` 8: `00 Pearl` 0–16박 → Smoked organ(18)·Vibraphone(16)·Celesta(10)·Chamber strings(5)·Upright bass(4)·Blue velvet(2)·Wah clavinet(2) / `High Tide` 144–176박 → Night kit(179)… / `Foam` 176박~ → Smoked organ(18)·Vibraphone(11)·Chamber strings(9)·Celesta(4)·Upright bass(4)·Blue velvet(2)….
  - **실재생 분석 + `target_genre`**: `afplay` 110+880+5000 Hz(0.30/0.30/0.20, 2.6 s) → `measure_range 1000 ms` **r1/p1** → `analyze_range r1`:
    - plain: LUFS **−6.33**, tone low 40.91 / low_mid 0 / mid 40.91 / high 18.18 / air 0 %, tilt −3.52 dB, `target_comparison` 없음.
    - **`target_genre:"R&B"`** → `target_comparison.genre:"rnb"`, `matched:false`, `deviation_count:7`, metrics — low 40.91(target 30–38, **above**) · low_mid 0(12–18, below) · mid 40.91(22–30, **above**) · high 18.18(13–19, within) · air 0(6–12, below) · tilt −3.52(−3.01–0.14, below) · LUFS −6.33(−15–−11, above) · crest 7.58(8–12, below). deviations: `bass +6.9 pp above rnb target (target 30.0–38.0 pp, measured 40.9 pp)` · `low_mid −15.0 pp below rnb target` · `mid +14.9 pp above rnb target` · `air −9.0 pp below rnb target` · `tilt −2.1 dB below rnb target` · `integrated_lufs +6.7 LU above rnb target (target −15.0–−11.0 LUFS, measured −6.3 LUFS)` · `crest_factor −2.4 dB below rnb target (target 8.0–12.0 dB, measured 7.6 dB)`; flags 7개(`low_share_pct_above_target`·`mid_share_pct_above_target`·`integrated_lufs_above_target`·`low_mid_share_pct_below_target`·`air_share_pct_below_target`·`tilt_db_below_target`·`crest_factor_db_below_target`); summary `… · target(rnb): bass +6.9 pp above rnb target …`.
    - **`target_genre:"lo-fi"`** → 별칭 해석 `lofi`(`Lo-Fi`), matched false, devs 7 · **`target_genre:"polka"`** → 400 `BAD_REQUEST` (`details.supported_genres` 7개, `target_genre:"polka"`).
  - **메뉴막대**: "DAW 맥락" — `Logic Pro · Nacre` / `76 BPM · 4/4 · key F minor · 마커 8 · 트랙 8 · 노트 트랙 8/8` / "세션 복사"·"마커 보기" → 토글 **"마커 숨기기"** 상태에서 마커 목록(`00 Pearl 0박 · 0.0초`, `01 Verse 16박 · 12.6초`, `02 Pull 48박 · 37.9초`, `03 Tide 64박 · 50.5초`, `04 Glass 96박 · 75.8초`, `05 Verse B 112박 · 88.4초` … 스크롤) · footer `127.0.0.1:55616 · MCP 대기 중 · v0.9`. (첫 확인에서 ScrollView가 높이 0으로 접혀 목록이 보이지 않아 `.frame(height: 92)`로 고쳐 재빌드 후 정상 표시 확인.)
  - 정리: `daw.json`·`recipients.json` 삭제(지원 폴더에 `audit.jsonl`·`endpoint.json`만) · `/private/tmp/al4*` 삭제 · 앱 종료 · CRD 세션 종료. 스크린샷 증적은 `handoffs/🎧-오디토리링크-유저중심-개선-4차/evidence/`.
  - 참고: CRD 세션이 중간에 자동 종료돼 "다시 연결"로 들어가면 PIN 평문이 데스크톱 입력상자에 남아 스크린샷이 마스킹된다 — 탭을 닫고 호스트 목록에서 새로 연결하면 정상. 또 메뉴막대 팝업이 열린 상태에서 보낸 문자가 "수신처 별칭 추가" 입력에 들어가 `recipients.json`이 생성될 수 있어 정리 시 함께 삭제했다.

## 11. v0.10 검증 (2026-12-21 · 10차 사이클 — `compare_ranges` 수렴 판정·`actionable_hints`·메뉴바 마커 구간 복사)

- 추가: **`compare_ranges` + `target_genre` → `target_convergence`** — 목표 지표 8종(`low/low_mid/mid/high/air_share_pct`·`tilt_db`·`integrated_lufs`·`crest_factor_db`) 각각의 범위 이탈량 ÷ 목표 범위 폭의 합(`distance`, 무차원·작을수록 가까움)으로 A→B 수렴 여부를 판정. 응답 `target_convergence{genre, display_name, distance_a, distance_b, delta_distance(distance_b−distance_a, 음수=가까워짐), converged, a_within_target, b_within_target, measured_metric_count, improved_metrics[], regressed_metrics[], unchanged_metrics[], metric_distances{metric{distance_a,distance_b,delta_distance}}, summary, definition}`. `converged` = 측정 지표가 있고 B가 범위 안(`distance_b == 0`)이거나 거리가 줄었을 때 true. 미지원 장르·비문자열 `BAD_REQUEST`. `get_capabilities.comparison`에 `target_genre_arg`·`target_genres`·`target_convergence_fields`·`target_convergence_note`, `metrics`에 `target_convergence`. `target_genre` 없는 호출 응답은 v0.9와 동일.
- 추가: **`analyze_range` `target_comparison.actionable_hints`** — 편차 지표별 측정값·목표 범위·이탈량(pp/dB/LU)과 해당 Hz 대역(8밴드 세부 share 포함)을 인용한 점검 힌트, 플래그 경고(`clipping_detected`·`low_headroom`·`negative/low_phase_correlation`·`dc_offset`·`stereo_imbalance`·`silent_range`)별 수치·임계치 인용 힌트, 마지막에 후속 `analyze_range`/`compare_ranges(target_genre:)` 안내. 원인 단정 없음. 무음 구간(`silent_range`)은 측정 가능한 목표 지표 없음으로 처리해 가짜 0 % 편차/힌트를 만들지 않는다(무음 힌트 1개 + 후속 안내 1개, `measured_metric_count:0`, summary `no measurable metrics`). `get_capabilities.analysis.metrics`에 `actionable_hints` 추가.
- 추가: **메뉴바 마커 행 클릭 복사** — `DAWMarkerSegmentFormatter`(Core)가 `마커명 (시작~다음마커박 · 시작~다음마커초)` 형식(예 `Verse1 (16~48박 · 12.6~37.9초)`, 마지막 마커 `Outro (176박 · 138.9초)`, region은 자체 end 사용, 공백 이름 `Marker`)을 만들고, `AppState.copyMarkerSegment(at:)`가 클립보드 복사 후 1.8초간 `markerCopiedIndex`·`markerCopiedText` 표시. `MenuBarView` 마커 행 Button(`daw-marker-row-<i>`)·`복사됨`·`daw-marker-copied` 피드백 줄.
- 신규 XCTest: `MixAnalyzerTests` v0.10 3개(`targetConvergence` 개선/악화/동일/양측 범위 안 + `metric_distances`, `compare(a:b:targetGenre:)` 250 Hz 음량 −6.02 dB에서 `improved_metrics:["integrated_lufs"]`·`converged:true` + 별칭·미지원 장르 무시, `actionable_hints` 중역 초과·저역 부족·tilt·LUFS·crest·low_headroom/clipping·stereo_imbalance·DC·silent_range·후속 안내) · `DAWMarkerSegmentCrossValidationV010Tests` 2개(템포 120→60→90 BPM + 박자표 4/4→3/4→6/8→5/4, 마커 5개 박/초 = 0 / 3.0 / 12.0 / 52⁄3 / 28.0 s 를 독립 조각별 적분과 교차 검증 + 박자표 변화 `time_seconds`·`marker_sections`·JSON·복사 텍스트 / 포맷터 region end·부분 값·공백 이름·범위 밖 인덱스) + `ServerTests`·`MCPIntegrationTests` capabilities·`/v1/compare` target_genre 200/400·MCP schema·hints 확장. 총 **178개**.
- 프로토콜 `0.10`, MCP `0.10.0`, 앱 번들 `0.10.0`.
- CI 결과 (macos-15):
  - PR #7 run [50797919448](https://github.com/WONHEEJANG/auditory-link/actions/runs/50797919448)(`86f232c`) **success** — Build ✅ · XCTest **178개 0 실패**(52.73 s) · `make-app.sh` 0.10.0 ✅ · 헤드리스 E2E `SELFTEST OK — all assertions passed`(endpoint/get_capabilities/analyze/compare version 0.10 · `analysis capabilities: 7 genre targets + target_comparison + actionable_hints metrics` · `comparison capabilities: target_genre + target_convergence metric` · `target_comparison actionable_hints: mid excess hint (10 hints)` · `flag hints cite headroom/clipping/balance` · `follow-up compare_ranges hint` · `compare_ranges without target_genre has no target_convergence` · `target_convergence genre rnb / display R&B` · `target_convergence same-range: distance 20.647, delta 0, converged false` · `no improved/regressed metrics, B not within target` · `summary + compare summary suffix` · `unknown target_genre -> BAD_REQUEST`) · QA-07 벤치 p50 **5.5** / p95 **9.88** ms · 아티팩트 1,811,591 B.
  - 이전 실패 2건: run 50796978075(`aa9ebfc`) — 교차 검증 테스트 기대값 오류(beat 12 @60 BPM = 8.0 s), 마커 구간 테스트에 노트 트랙이 없어 sections 0 → `120bcc8`에서 수정. run 50797283098(`120bcc8`) — `targetConvergence` 기대값 오류(B low 33·mid 36 → distance 0.875; `b_within_target:false`), 무음 구간 `tone_balance` 0 %가 목표 편차 7건으로 잡혀 가짜 힌트 생성 → `86f232c`에서 무음 구간은 측정 지표 없음 처리 + 테스트 기대값 수정.
  - main run [50798667365](https://github.com/WONHEEJANG/auditory-link/actions/runs/50798667365)(`d24f49f` merge) **success** — XCTest **178개 0 실패**(46.05 s) · E2E `SELFTEST OK` · 벤치 p50 **4.45** / p95 **5.99** ms · 아티팩트 1,811,591 B.
- 맥북 실기 검증 (2026-12-22 00:17~00:32 KST · MacBook Air macOS 27.2.1 · CRD): 5차에서 맥북 유휴 잠금(`Touch ID 또는 암호 입력`)으로 보류됐던 실기를 재개해 **통과**.
  - 빌드: `git worktree add /tmp/al10-v010 fd8b087` → `bash scripts/make-app.sh` → `dist/AuditoryLink.app` **0.10.0**(`CFBundleShortVersionString 0.10.0`·ad-hoc 서명·5.1M) · `AuditoryLink-0.10.0-macOS.zip` 1,728,014 B(sha256 `5e6893b2822be7a6aef2db1e2f0c816aaaf5d12d18f4efda50fda1b6c91e174f`). `~/Music/Logic/Nacre/Nacre.logicx`를 `/tmp/al5/`로 복사, `daw.json` = `{"adapter":"logic","logicProject":"/tmp/al5/Nacre.logicx"}`.
  - 앱 실행(pid 79562) → 시스템 오디오 녹음 TCC 팝업(`'AuditoryLink'이(가) 사용자의 시스템 오디오 녹음을 위해 접근하려고 합니다`) 「허용」 → **`--doctor`**(auditory-link-mcp 0.10.0): `endpoint.json — 0600 · v0.10 · pid 79562 · 127.0.0.1:55674 · token 있음(43자)` · `app process — 실행 중` · `HTTP API — 200 (111 ms)` · `capture — capturing · 시스템 전체 출력 · 48000 Hz · 버퍼 0 ms` · `policy — approval_required` · `DAW adapter — Logic Pro (logic) · /tmp/al5/Nacre.logicx` → **오류 0개 · 경고 0개 — 정상**.
  - **`live_v010.py` 실측**(같은 pass `p1`: A 3.4 s 110/880/5000 Hz 0.30/0.30/0.20 → B 3.4 s 110/350/1000/3000/10000 Hz 0.16/0.11/0.14/0.12/0.08 연속 재생):
    - `capabilities` version **0.10** · `comparison.target_genres` 7종 · `comparison.metrics`에 `target_convergence` · `analysis.metrics`에 `actionable_hints` ✓. `get_session` — `Nacre` tempo 76 · 4/4 · markers 8 · `time_signature_changes: null`.
    - **A `r1/p1` `analyze_range(target_genre:"R&B")`** → LUFS **−6.33** · crest 7.58 · tone low 40.91 / low_mid 0 / mid 40.91 / high 18.18 / air 0 % · tilt −3.52 dB · `deviations` 7 · **`actionable_hints` 8개** — `저역 low(20–250 Hz) share 40.9 % → rnb 목표 30.0–38.0 %보다 2.9 pp 초과 (sub 0.0 % + bass 40.9 %): 20–250 Hz 대역 EQ/레벨을 조정한 뒤 analyze_range로 재측정해 목표 범위로 들어오는지 확인하세요.` · `중저역 low_mid(250–500 Hz) share 0.0 % → rnb 목표 12.0–18.0 %보다 12.0 pp 부족: 250–500 Hz 대역 EQ/레벨을 조정한 뒤 analyze_range로 재측정하세요.` · `중역 mid(500–2000 Hz) share 40.9 % → rnb 목표 22.0–30.0 %보다 10.9 pp 초과: 500–2000 Hz 대역 EQ/레벨을 조정한 뒤 analyze_range로 재측정하세요.` · 마지막 항목 `변경 후에는 analyze_range(target_genre: "R&B")로 재측정하거나, 수정 전 range를 A로 두고 compare_ranges(target_genre: "R&B")로 target_convergence(거리 감소·개선/악화 지표)를 확인하세요.`
    - **B `r2/p1` `analyze_range(target_genre:"R&B")`** → LUFS −10.29 · crest 11.68 · tone low 33.73 / low_mid 13.69 / mid 26.94 / high 18.41 / air 7.24 % · tilt −1.19 dB · `matched:false` · `deviations` 1(`integrated_lufs +2.7 LU above rnb target (target −15.0–−11.0 LUFS, measured −10.3 LUFS)`) · `actionable_hints` 2개.
    - **`compare_ranges(target_genre:"R&B")`** → `target_convergence{genre:"rnb", distance_a: 6.1617, distance_b: 0.1775, delta_distance: −5.9842, converged: true, b_within_target: false, improved_metrics: [low_share_pct, low_mid_share_pct, mid_share_pct, air_share_pct, tilt_db, integrated_lufs, crest_factor_db], regressed_metrics: []}` · summary `target(rnb) convergence: distance 6.162 → 0.177 (Δ −5.984) — B closer to target · improved 7 [...] · regressed 0 · B within target: no (A: no) · converged: true`. `target_genre` 없는 compare는 `target_convergence` 없음 ✓.
    - **미지원 장르** `target_genre:"polka"` → HTTP **400 `BAD_REQUEST`** (`details.supported_genres` 7종 · `target_genre:"polka"`).
  - **메뉴바 마커 행 클릭 복사**: `waveform` 메뉴바 아이콘 → 팝업(`DAW 맥락 Logic Pro · Nacre` · `76 BPM · 4/4 · key F minor · 마커 8 · 트랙 8 · 노트 트랙 8/8`) → **「마커 보기」** → 목록(`00 Pearl 0박 · 0.0초` · `01 Verse 16박 · 12.6초` · `02 Pull 48박 · 37.9초` · `03 Tide 64박 · 50.5초` · `04 Glass 96박 · 75.8초` · `05 Verse B 112박 · 88.4초`) · 안내 `마커 행을 클릭하면 구간 정보가 클립보드에 복사됩니다` → **`01 Verse` 행 클릭** → `pbpaste` = **`01  Verse (16~48박 · 12.6~37.9초)`**(37 B) → **`02 Pull` 행 클릭** → 행에 `복사됨` 표시·하단 `복사됨: 02  Pull (48~64박 · 37.9~50.5초)` → `pbpaste` = **`02  Pull (48~64박 · 37.9~50.5초)`**. footer `127.0.0.1:55674 · MCP 대기 중 · v0.10`.
  - 정리: `daw.json` 삭제(지원 폴더 `audit.jsonl`·`endpoint.json`만) · 앱 종료(pid 79562) · `/private/tmp/al5`·worktree `/tmp/al10-v010` 제거(`git worktree remove`·`prune`, worktree list에 main만) · 맥북 `dist/AuditoryLink-0.10.0-macOS.zip` 보관 · main 작업트리 clean(`bce4927`) · CRD 세션 종료. 증적 스크린샷: `handoffs/🎧-오디토리링크-v0-10-실기검증-릴리스/evidence/`.
- 릴리스: **v0.10.0** — 태그 `v0.10.0`(이 문서 커밋), GitHub Release [v0.10.0](https://github.com/WONHEEJANG/auditory-link/releases/tag/v0.10.0), 자산 `AuditoryLink-0.10.0-macOS.zip` 1,827,090 B(CI run [50799725456](https://github.com/WONHEEJANG/auditory-link/actions/runs/50799725456) `fd8b087` macos-15 아티팩트 — Info.plist `0.10.0`·`LSUIElement true`·_CodeSignature 확인), sha256 `e352c0d015493be1be55940a6b55d7fcfcebe0b6d569d6ba3711fe33c4cb8185`.

## 12. v0.11 검증 (2026-12-21 뮤즈 구현 → 2026-12-22 실기 검증 — Dock 아이콘·메인 창 대시보드·권한 재시도)

- 구현(뮤즈, main 직접 커밋 `67520a5`·`bce4927`): **Dock 아이콘 + 메인 창 대시보드** — `AuditoryLinkMenuBarApp`(activation policy `.regular`·`WindowGroup(id:"main")`), `MainWindowView.swift`(220줄, 720×560): 녹음 상태(재생 감지/신호 없음)·버퍼 초·최근 피크 dBFS·최근 LUFS(최대 10초, `SessionEngine.recentLoudness` BS.1770-4, `AppState.recentPeakDbfs`/`recentLufs` 1초 주기)·에이전트/수신처·승인 대기·시스템 오디오 녹음 권한 상태 + `권한 확인 · 요청`·`중지 및 지우기`/`수집 재개`·`상태 새로고침`·레벨 미터·DAW 맥락·footer(`127.0.0.1:port · MCP 대기 중 · v0.11 · 세부 설정은 메뉴 막대 아이콘에서`). `Assets/AppIcon.png` → `AppIcon.icns`(sips·iconutil), `LSUIElement false`, 메뉴 막대 `메인 창 열기`(`open-main-window`) 추가 — 메인 창을 닫아도 수집·MCP는 메뉴 막대에서 계속. `CoreTests.testRecentLoudnessForMainWindowDashboard` 추가 → XCTest **179개**. 프로토콜 `0.11`, MCP `0.11.0`, 앱 번들 `0.11.0`(`ALVersion`·`MCPEngine.serverVersion`·`main.swift`·`make-app.sh`), `ci_driver.py` 버전 기대값 0.11.
- 수정: **권한 허용 후 캡처 재시도** — `AppState.scheduleCaptureRetry()`(waitingPermission·error 상태에서 5초 간격 `startCapture` 재시도, `.running` 시 취소), `checkPermission()`이 상태와 무관하게 2.0+0.4초 뒤 캡처를 재시작(이전에는 capturing/waitingPermission만).
- CI 결과 (macos-15):
  - `67520a5` run [50821495013](https://github.com/WONHEEJANG/auditory-link/actions/runs/50821495013) **success** — XCTest **179개 0 실패**(41.78 s) · E2E `SELFTEST OK`(version 0.11 · 10툴 · analyze/compare 0.11) · 벤치 p50 3.82 / p95 6.5 ms · 아티팩트 업로드 1,905,798 B.
  - `bce4927` run [50824125654](https://github.com/WONHEEJANG/auditory-link/actions/runs/50824125654) **success** — XCTest **179개 0 실패**(43.78 s) · E2E `SELFTEST OK` · 벤치 p50 4.85 / p95 8.79 ms · 아티팩트 업로드 1,905,875 B.
- 맥북 실기 검증 (2026-12-22 00:35~00:43 KST · MacBook Air macOS 27.2.1 · CRD): main `65436b9`(release/v0.10.0 §11 머지분 포함) `git pull --ff-only` → `bash scripts/make-app.sh` → `dist/AuditoryLink.app` **0.11.0**(`CFBundleShortVersionString 0.11.0`·`LSUIElement false`·`Resources/AppIcon.icns`·5.6M) · `AuditoryLink-0.11.0-macOS.zip` 1,821,795 B(sha256 `8471bfa3d21cccb12cdeebb293288f8301283d227ef2dc105cc776ba3bdc1a0e`). `daw.json` = logic `/tmp/al5/Nacre.logicx`.
  - 실행: 일반 앱으로 뜸 — 메뉴 막대 `Auditory Link 파일 편집 보기 윈도우 도움말` · Dock 아이콘 · **메인 창 열림**. 시스템 오디오 녹음 TCC 팝업 → 「허용」 → 배지 `녹음 중 · 신호 없음` · 권한 `허용됨`.
  - `--doctor`(auditory-link-mcp 0.11.0): `endpoint.json — 0600 · v0.11 · pid 80178 · 127.0.0.1:55675 · token 있음(43자)` · `capture — capturing · 시스템 전체 출력 · 48000 Hz · 버퍼 0 ms` · `DAW adapter — Logic Pro (logic) · /tmp/al5/Nacre.logicx` → **오류 0개 · 경고 0개**.
  - **`live_v010.py` 재실측**(v0.10 기능이 v0.11 빌드에서도 동일): `capabilities version 0.11` · 7 장르 · `target_convergence`·`actionable_hints` capabilities ✓ · `get_session` Nacre tempo 76 · 4/4 · markers 8 · `time_signature_changes:null` → A `analyze_range(target_genre:"R&B")` LUFS −6.33 · crest 7.58 · tone 40.91/0/40.91/18.18/0 % · tilt −3.52 dB · deviations 7 · `actionable_hints` 8 → B LUFS −10.39 · crest 11.95 · tone 32.82/15.4/25.19/18.44/8.15 % · tilt −0.92 dB · deviations 1(`integrated_lufs +2.6 LU above rnb target (target −15.0–−11.0 LUFS, measured −10.4 LUFS)`) · hints 2 → **`compare_ranges(target_genre:"R&B")`** `distance_a 6.1617 → distance_b 0.1525 (delta −6.0092) · converged true · b_within_target false · improved 7 · regressed 0` · plain compare엔 `target_convergence` 없음 · `"polka"` → 400 `BAD_REQUEST`.
  - **메인 창 대시보드 실측**: 재생 중 배지 `녹음 중 · 재생 감지` + 레벨 미터 → 재생 후 `버퍼 6.8초 · 정지(버퍼 보존) · p1` · `최근 피크 −2.0 dBFS` · `최근 LUFS −7.9 LUFS` · `에이전트 · 수신처 모든 별칭 허용` · `승인 대기 없음` · `시스템 오디오 녹음 권한: 허용됨` · `DAW: Logic Pro · Nacre · 76 BPM · 4/4 · key F minor · 마커 8 · 트랙 8 · 노트 트랙 8/8` · footer `127.0.0.1:55675 · MCP 대기 중 · v0.11`.
  - **동작 확인**: `중지 및 지우기` → `중지됨 · 수집 중지됨`·버퍼 0.0초·피크/LUFS `—`·권한 `중지 상태` → `수집 재개` → `녹음 중 · 신호 없음`·`허용됨`. `권한 확인 · 요청` → 시스템 설정 `화면 및 시스템 오디오 녹음` 패널 열림 + 2.4초 뒤 캡처 재시작 → `--doctor` `capturing` 유지. 메인 창 닫기(빨간 버튼) → 메뉴 막대·Dock 유지 → 메뉴 막대 `메인 창 열기` → 메인 창 다시 열림(수집 상태 유지). 메뉴 막대 팝업 footer `메인 창 열기` 확인.
  - 참고: CRD 세션이 00:35경 한 번 끊겨 재연결(PIN 재입력)했다. "다시 연결" 경로로 들어가면 PIN 평문이 페이지에 남아 스크린샷이 마스킹되므로, 탭을 닫고 호스트 목록에서 새로 연결했다(v0.9 사이클과 동일).
  - **미실측**: TCC 「허용 안 함」 후 오류 상태에서 시스템 설정으로 권한을 다시 켰을 때의 자동 재시도(5초 타이머) 경로는, 시스템 설정 토글이 관리자 인증을 요구해 실기로 밟지 못했다. v0.10 메뉴바 마커 행 클릭 복사는 이 빌드에서 재클릭하지 않았다(코드 변경 없음 — §11에서 실측).
  - 정리: `daw.json` 삭제(지원 폴더 `audit.jsonl`·`endpoint.json`) · 앱 종료(pid 80178) · `/private/tmp/al5` 삭제 · 맥북 `~/Documents/auditory-link` `65436b9` clean · worktree 없음 · CRD 세션 종료. 증적: `handoffs/🎧-오디토리링크-v0-10-실기검증-릴리스/evidence/`.
- 릴리스: **v0.11.0** — 태그 `v0.11.0`(이 문서 커밋), GitHub Release [v0.11.0](https://github.com/WONHEEJANG/auditory-link/releases/tag/v0.11.0), 자산 `AuditoryLink-0.11.0-macOS.zip` 1,922,137 B(CI run [50824125654](https://github.com/WONHEEJANG/auditory-link/actions/runs/50824125654) `bce4927` macos-15 아티팩트 — Info.plist `0.11.0`·`LSUIElement false`·`AppIcon.icns` 확인), sha256 `8721a8a96560315993b29622f18b19f22dd67d11d3dfc490b224f09a51aacc57`.
