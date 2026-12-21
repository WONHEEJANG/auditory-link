# PROGRESS — Auditory Link v0.10 (10차 — `compare_ranges` 수렴 판정·`actionable_hints`·메뉴바 마커 구간 복사)

- 21:05 5차 핸드오프 시작, 기준 `d94cf81`(v0.9.0), 브랜치 `v0.10/convergence-actionable-hints-marker-copy`.
- `MixAnalyzer.swift`: `targetDistance`·`targetConvergence`(목표 8지표 정규화 범위 이탈 거리 합, improved/regressed, converged) · `actionableHints`(편차·플래그 수치 인용) · `compare(a:b:targetGenre:)`.
- `AuditoryLinkServer.swift`/`MCPEngine.swift`: `/v1/compare` `target_genre` 파싱·검증, capabilities `comparison.target_genre_arg/target_genres/target_convergence_fields`, `analysis.metrics`에 `actionable_hints`; MCP `compare_ranges` inputSchema·툴 description·instructions, 버전 0.10/0.10.0.
- `DAWModels.swift`/`AppState.swift`/`MenuBarView.swift`: `DAWMarkerSegmentFormatter`(Core), 마커 행 클릭 클립보드 복사·`복사됨` 피드백(`daw-marker-row-<i>`, `daw-marker-copied`).
- 테스트: `MixAnalyzerTests` v0.10 3개, `DAWMarkerSegmentCrossValidationV010Tests` 2개, `ServerTests`·`MCPIntegrationTests` 확장, `scripts/ci_driver.py` E2E. 버전 기대값 0.10.
- 문서: README v0.10, PRD §17, AGENTS, DONE/PROGRESS.
- 다음: CI 1차 확인(컴파일 오류 수정) → PR 머지 → 맥북 CRD 실기 검증 → Release v0.10.0.
- 21:11 맥북 CRD 연결 직후 데스크톱 확인(터미널 `~/Documents/auditory-link`) → 유휴로 21:17경 잠금 화면. vault `macbook.local`로 `browser_fill_secret` 3회 시도(전체 QWERTY·Shift 레이어) 모두 "keys could not be matched with certainty" → 중단.
- 21:24 PR #7 CI success(178/178·E2E OK·p95 9.88 ms) → PR 머지 `d24f49f` → main CI 50798667365 success(178/178·E2E OK·p95 5.99 ms·아티팩트 1,811,591 B).
- 21:30 VERIFICATION §11(CI·실기 보류 기록)·README 릴리스 링크 정정·DONE/PROGRESS 갱신, evidence `live_v010.py`·`release-notes-v0.10.0.md`·`summary-5차.md` 작성. 실기 검증·v0.10.0 태그/Release는 사용자 잠금 해제 후로 보류.

## v0.11 (2026-12-21 뮤즈 → 2026-12-22 피클 실기·릴리스)

- 23:19~23:37 KST 사용자가 Muse로 `67520a5`(Dock 아이콘·메인 창 대시보드)·`bce4927`(권한 재시도) 구현·푸시(main 직접), CI 50821495013·50824125654 success(179개).
- 00:17~00:32 5차에서 보류된 v0.10.0 실기 검증 재개(fd8b087 worktree 빌드) → `live_v010.py`·메뉴바 마커 행 클릭 복사 실측 → VERIFICATION §11 커밋 `258950f`·태그 `v0.10.0`·Release `v0.10.0` → main 머지 `65436b9`.
- 00:35~00:43 main `65436b9` 빌드 0.11.0 → 메인 창 대시보드·Dock·중지/재개·권한 확인/요청·창 닫기→메인 창 열기 실측 + `live_v010.py` 재실측 → VERIFICATION §12·README 갱신 → 태그 `v0.11.0`·Release `v0.11.0`.


## v0.12 (2026-12-22 11차 — 레퍼런스 A/B·공진/모노 진단·라이브 대시보드)

- 00:52 핸드오프 시작, 기준 `309d897`(v0.11.0), 브랜치 `v0.12/reference-spectral-dashboard` → PR #8.
- `AudioFileLoader.swift`(AVFoundation: WAV/AIFF/MP3/M4A/AAC/CAF/FLAC → 48 kHz 스테레오, 구간 선택 최대 30초, `AVAudioConverter` 리샘플, 모노 L=R 복제, `AudioReferenceError` 코드) · `ReferenceSelection`(reference.json 0600).
- `MixAnalyzer.swift`: `spectrum.third_octave_bands`(30)·`bandStereoMS`/`bandStereoShare`/`thirdOctaveStereoMS`, `buildSpectralIssues`(boxiness·harshness·sibilance·resonance·sub_bass_phase_cancellation), `subBassCorrelation`(80 Hz LPF 2차), `buildMonoCompatibility`(rating good/caution/poor/unknown, band_losses), `flagHints`/`spectralAndMonoHints`/`topLevelDiagnosticHints`, `referenceBandComparison`/`referenceComparison`/`referenceConvergence`, `quickMeter`.
- `AuditoryLinkServer.swift`: 기본 레퍼런스(`setDefaultReference`·`clearDefaultReference`·`/v1/reference`), `handleAnalyze`/`handleCompare` reference 인자 파싱·로드·비교·오류 매핑, capabilities `reference` 블록·새 metrics.
- `MCPEngine.swift`: 0.12.0, analyze/compare 스키마 3인자, 인자 포워딩, description/instructions. `SessionEngine`: `recentAnalysis`·`recentMiniMeter`. `MCPClientSetup.swift`: Claude Desktop·Cursor·Codex 감지·적용(.bak·idempotent)·스니펫.
- `AppState.swift`/`MainWindowView.swift`: 실시간 8밴드 스펙트럼·상관계수 미터·진단 한 줄, 레퍼런스 드래그&드롭/선택/해제·실시간 요약·Δ 막대, MCP 클라이언트 1클릭 설정·진단 UI, 창 780×740 ScrollView. `AuditoryLinkMenuBarApp` defaultSize 780×740.
- 테스트: `V012Tests.swift` 26개(AudioFileLoader 4·SpectralMono 7·ReferenceComparison 3·ServerReference 3·MCPReference 3·MCPClientSetup 6), 기존 버전 기대값 0.12 갱신, `scripts/ci_driver.py` v0.12 E2E 검증 추가. 총 205개.
- 문서: README v0.12, PRD §18, AGENTS, VERIFICATION §13, DONE/PROGRESS.
- CI 이력: 6270151 빌드 실패(ensureDirectory 라벨·요약식 타입체크 타임아웃) → f2d7f55 테스트 타깃 컴파일 실패(문자열 보간 이스케이프) → 92fe2cb 24/26 통과(백색잡음 문구 1·역상 서브베이스 스테레오 유의성 1) → d165584 스테레오 에너지 기준 유의성으로 수정.
- 맥북 실기 검증: 01:15 CRD(원희-MACBOOK) 연결 직후 잠금 해제 데스크톱 확인 → 01:22 유휴 잠금(`Touch ID 또는 암호 입력`). vault `macbook.local` CRD 캔버스 키 매칭 불가로 반복 시도하지 않고, 실기 스크립트(`evidence/live_v012.py`)·릴리스 노트(`evidence/release-notes-v0.12.0.md`)만 준비한 채 CRD 세션 종료. 실기 빌드·`v0.12.0` 태그·Release는 맥북 잠금 해제 후로 보류.

## v0.13 (2026-12-22 12차 — 믹스 히스토리·섹션 인식 타깃·Markdown 리포트)

- 02:05 핸드오프 시작, 기준 `d7e6d87`(v0.12.0 문서), 브랜치 `v0.13/mix-history-section-targets-report` → PR #9. 맥북 CRD 접속 금지(잠금·취침) → 리눅스 코드 + macOS CI 검증.
- CI 3회 실패 수정: `352d1bd` self.history 초기화 순서 → `cd86955`; `roundSigned` 라벨 → `97b72e0`; `fmt` String(format:) 보간 이중 백슬래시 크래시 → `82dad56`. GitHub macOS 러너 대기열 지연(cancel→rerun으로 즉시 배정).
- 02:44 run 50859432402 attempt 2(`82dad56`) **success** — XCTest 220/220(94.7 s)·app 0.13.0·E2E `SELFTEST OK`(v0.13 체크 포함)·벤치 p50 4.98/p95 8.77 ms·아티팩트 2,316,342 B → PR #9 머지 `03a2fb1` → main CI 50861407499 success(XCTest 220/220·E2E OK·벤치 p50 3.76/p95 5.08 ms).
- `MixHistory.swift`: `MixHistorySnapshot`·`MixHistoryStore`(history.json 0600·50개 롤링)·`MixHistory.snapshot`·`delta`·`MixReportExporter.markdown`·`comparisonPrompt`.
- `MixAnalyzer.swift`: `sectionTypes`·`resolveSectionType`·`sectionAdjustedProfile`·`analyze(sectionType:)` + `target_comparison.section_adjusted_target`.
- `AuditoryLinkServer.swift`: `history` 스토어·`lastAnalysis`, `GET/POST/DELETE /v1/history*`, `GET /v1/report`, analyze/compare `section_type`·`compare_to_history`·`save_snapshot`, capabilities `history`·`report`·`section_types`.
- `MCPEngine.swift`: 0.13.0, analyze_range 3인자·compare_ranges 2인자 스키마/포워딩, instructions. `Models.swift` ALVersion 0.13, `main.swift`·`make-app.sh` 0.13.0.
- `AppState.swift`/`MainWindowView.swift`: 믹스 히스토리 타임라인 섹션(스냅샷 저장·델타 배지·AI 비교 프롬프트 복사·지우기) + 믹스 진단 리포트 섹션(복사·내보내기).
- 테스트: `V013Tests.swift` 14개(MixHistoryStore 4·SectionTarget 3·MixReportExporter 3·ServerHistory 2·MCPHistory 2), 기존 버전 단언 0.13 갱신, `scripts/ci_driver.py` v0.13 E2E 추가.
- 문서: README v0.13, PRD §19, AGENTS, VERIFICATION §14, DONE/PROGRESS.
