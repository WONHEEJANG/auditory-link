# DONE — Auditory Link v0.11 (Dock 아이콘·메인 창 대시보드·권한 재시도 — 뮤즈 구현, 피클 실기 검증·릴리스)

- [x] 뮤즈(main 직접 커밋 `67520a5`): Dock 아이콘 + 메인 창 대시보드(`MainWindowView.swift` 220줄, activation policy `.regular`, `LSUIElement false`, `AppIcon.icns`, `SessionEngine.recentLoudness`, `recentPeakDbfs`/`recentLufs`, 메뉴 막대 `메인 창 열기`). XCTest 179개.
- [x] 뮤즈(`bce4927`): 권한 허용 후 캡처 재시도(`AppState.scheduleCaptureRetry()` 5초 간격 waitingPermission/error, `checkPermission()` 상태 무관 재시작).
- [x] 버전: 프로토콜 `0.11`, MCP `0.11.0`, 앱 `0.11.0`. CI green: `67520a5` run 50821495013(179개 0 실패·E2E OK·p95 6.5 ms), `bce4927` run 50824125654(179개 0 실패·E2E OK·p95 8.79 ms).
- [x] 맥북 실기 검증(2026-12-22 00:35~00:43 KST): 0.11.0 빌드·TCC 허용·`--doctor` 오류 0/경고 0 · 메인 창 대시보드(녹음 중·버퍼 6.8초·피크 −2.0 dBFS·LUFS −7.9 LUFS·권한 허용됨·DAW 맥락) · 중지/재개 · 권한 확인·요청 재시작 · 창 닫기→`메인 창 열기` 재열기 · `live_v010.py` 재실측(target_convergence 6.1617→0.1525 converged true). 상세 `docs/VERIFICATION.md` §12.
- [x] `docs/VERIFICATION.md` §11(v0.10.0) · §12(v0.11.0), README 릴리스 링크(§11·§12), GitHub Release `v0.10.0`·`v0.11.0`(태그·자산 `AuditoryLink-0.10.0-macOS.zip` 1,827,090 B sha256 `e352c0d0…c4cb8185` · `AuditoryLink-0.11.0-macOS.zip` 1,922,137 B sha256 `8721a8a9…1aacc57`).

범위 밖·미실측:
- TCC 「허용 안 함」 후 시스템 설정 재허용 시 자동 재시도(5초 타이머) 경로는 관리자 인증 요구로 실기 미실측.
- 새 MCP 툴·오류 코드·안전 계약 변화 없음(10툴 유지).

---

# DONE — Auditory Link v0.12 (레퍼런스 A/B·공진/모노 진단·라이브 대시보드) — 2026-12-22 11차 사이클

- [x] `AudioFileLoader`(AVFoundation) — WAV/AIFF/MP3/M4A/AAC/CAF/FLAC → 48 kHz 스테레오, 구간 선택(최대 30초), `AVAudioConverter` 리샘플, 모노 L=R 복제, `AudioReferenceError` 코드 매핑.
- [x] `analyze_range`·`compare_ranges` 선택 인자 `reference_path`·`reference_start_sec`·`reference_end_sec`, `reference_comparison`(loudness_matching·bands_8 LUFS-매칭 delta_db·third_octave 30밴드/largest_deltas·dynamics·stereo·flags·summary), compare `reference_convergence`, 기본 레퍼런스 `POST /v1/reference`·`reference.json` 0600·capabilities `reference` 블록.
- [x] `spectrum.third_octave_bands`(30) · `spectral_issues`(boxiness·harshness·sibilance·resonance·sub_bass_phase_cancellation) · `mono_compatibility`(good/caution/poor/unknown·band_losses[8]·problem_bands) · 최상위 `actionable_hints`·`target_comparison.actionable_hints` 연결 (스테레오 에너지 기준 유의성으로 역상 서브베이스 검출).
- [x] 메인 창: 실시간 8밴드 미니 스펙트럼(`quickMeter`·`recentMiniMeter`) + 스테레오 상관계수 미터 + 진단 한 줄, 레퍼런스 드래그&드롭/파일 선택·실시간 LUFS-매칭 Δ 막대·요약, 1클릭 MCP 클라이언트 설정(`MCPClientSetup.detect/apply/snippet`, `.bak`·idempotent)·`MCPDoctor` 진단 UI.
- [x] 테스트: 신규 XCTest 26개(`V012Tests.swift`) → 총 205개, `scripts/ci_driver.py` v0.12 E2E 검증, 버전 0.12/0.12.0.
- [x] 문서: README v0.12, PRD §18, AGENTS, VERIFICATION §13, DONE/PROGRESS.
- [ ] 맥북 실기 검증(잠금 해제 후): `live_v012.py` 실행, 새 메인 창 스크린샷 3~4장, `v0.12.0` 태그·GitHub Release(`AuditoryLink-0.12.0-macOS.zip` + sha256).
- [ ] `docs/VERIFICATION.md` §13 실기 결과 반영(현재 보류 기록만).

범위 밖·미실측:
- MP3/M4A 디코드·44.1 kHz 리샘플은 XCTest(44.1k WAV)·AVFoundation 경로로 검증했으나 실기에서 MP3/M4A 파일 자체는 미시연.
- 맥북 실기 검증·릴리스는 맥북 유휴 잠금으로 보류(01:22 잠금, 취침 중이라 해제 요청 보류).
