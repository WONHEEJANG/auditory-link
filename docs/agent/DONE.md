# DONE — Auditory Link v0.6 (6차 — 실기검증 완료 + 유저 중심 개선 1차)

- [x] **맥북 실기 검증(v0.4/v0.5) 완료** — CRD 원격(잠금 해제→PIN)으로 MacBook Air(macOS 27.2.1)에서 `edefac3` 빌드·실행. Core Audio 캡처(`capturing`, 48 kHz, 리샘플 없음) · `measure_range` 이론값 일치(peak [0.0, −6.02], RMS [−3.0, −9.0]) · `get_spectrogram` PNG 1024×256(13,298 B) · 승인 창 표시 → 「한 번 허용」 클릭 → `get_audio` 200 OK WAV 192,044 B·48,000 frames·`sha256_match:true` · Logic 어댑터 `Quickstart.logicx`(120 BPM·27트랙) 및 실사용 `Nacre.logicx`(Logic Pro 13.0.1·76 BPM·4/4·48 kHz·8트랙) 파싱. 증적: `handoffs/🎧-오디토리링크-실기검증-유저중심-개선-1차/evidence/01~10-*.png`
- [x] **v0.5.0 릴리스** — 태그 `v0.5.0`→`edefac3`, 자산 `AuditoryLink-0.5.0-macOS.zip` 1,505,574 B `sha256 b99ce06d…f1ae06`, 릴리스 노트에 실기 결과 포함
- [x] **v0.6 유저 중심 개선 ① 믹스 진단 `analyze_range`** (MCP 툴 9개, HTTP `POST /v1/analyze`, `get_capabilities.analysis`): `levels`(peak/rms dBFS·crest·headroom·clipped_samples·dc_offset), `dynamics`(250 ms 창), `stereo`(phase_correlation·mono_sum_loss_db·stereo_balance_db·side_mid_ratio_db), `loudness`(ITU-R BS.1770-4 K-weighting·400 ms 75 %·−70/−10 LU 게이팅: integrated/momentary max), `spectrum`(Hann 2048 FFT·8밴드 energy_dbfs/share_pct·centroid_hz·dominant_band), `flags`·`warnings`·`summary`·`method`. 승인 불요(파생 측정)·`measure_only`에서도 허용·감사 로그 메타만. `Sources/AuditoryLinkCore/MixAnalyzer.swift`
- [x] **v0.6 유저 중심 개선 ② 온보딩 — 메뉴막대 "MCP 연결" 섹션**: Claude Desktop / Codex / 기타 JSON 설정 스니펫 원클릭 복사(`MCPConfigSnippets` + `MenuBarView`, 접근성 id 3개), 설정 파일 경로 안내
- [x] 버전·문서: `ALVersion "0.6"`, MCP `0.6.0`, 앱 `0.6.0`, `make-app.sh 0.6.0`, PRD §13, VERIFICATION §6.1·§7, README v0.6, MCP_SETUP, AGENTS, DONE/PROGRESS
- [x] 신규 XCTest: `MixAnalyzerTests` 10 + `ServerTests.testAnalyzeRangeEndpointValidationAndPayload` 1 + `MCPConfigSnippetsTests` 3 (전체 **144개**), 기존 테스트 버전/툴 수 기대값 갱신
- [x] CI(macos-15): PR #3 run 50764535044(`326fe68`) **success** — 141개 0 실패, E2E `analyze_range` 값 검증 포함 SELFTEST OK, 벤치 p50 4.06/p95 7.57 ms. 온보딩 커밋(`5332f6a`) CI 결과는 최종 보고·릴리스에 기록
- [x] v0.6.0 릴리스 (main 머지 후 태그·자산·노트)

범위 밖/한계:
- 실제 REAPER/Ableton/Pro Tools 세션 라이브 연결 검증(맥에 앱 미설치)
- Logic `ProjectData` 바이너리(플러그인·믹서·클립·MIDI·오토메이션) 미파싱
- `~/Music` 직접 지정 시 macOS Media & Apple Music TCC 권한 필요(실기에서 프롬프트 클릭 불가로 /tmp 복사본으로 검증)
- `.github/workflows/ci.yml` 아티팩트 이름 0.6.0 변경은 workflows 권한 없음(유지)
