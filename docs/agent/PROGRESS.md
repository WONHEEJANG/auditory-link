# PROGRESS — Auditory Link v0.5 (5차)

- 시작: main `f3e92c6`(v0.4, CI 105개 green) 확인. 5차 브리프(v0.4 맥북 실기 검증 + v0.5 뮤즈 개발·피클 검수 분업) 중 맥북이 잠금 상태여서, 워크스페이스에서 v0.5 백로그 4건을 직접 구현·검수.
- 1) REAPER 템포 맵: `DAWModels.swift`에 `DAWTempoPoint`/`DAWTempoMap` 추가, `DAWReaper.swift`의 모든 tempo 인자를 `DAWTempoMap`으로 교체(초→박 적분·역함수), 세션 `tempo_map` JSON. `DAWReaperTests`에 `REAPERTempoMapTests` 5 + `DAWTempoMapTests` 3 추가.
- 2) Ableton: `alsScanSampleRate`(SampleRef/DefaultSampleRate), `frozen`/`track_delay_*`, 클립 `warp_mode`/`pitch_semitones`/`sample_rate_hz`, 파라미터 `normalized`, MainTrack 타깃 전역 맵. 픽스처 확장 + `DAWAbletonV05Tests` 6.
- 3) Logic: `SMFFileParser` + `LogicMediaScanner` + 세션 `media`/`bundled_midi` JSON, diagnostics 갱신. `LogicMediaV05Tests` 7.
- 4) 수신처: `RecipientRegistry` source/저장 함수, 서버 잠금 보호 `updateRecipients`, AppState·MenuBarView "수신처" 섹션. `RecipientRegistryTests` v0.5 3개.
- 버전 0.5/0.5.0/0.5.0, ci_driver·테스트 기대값 0.5, 문서 갱신.
- 검증: 로컬 워크스페이스에는 Swift 툴체인이 없어 `tools/swiftcheck.py`(tree-sitter 구문 검사)만 가능 → GitHub Actions(macos-15) CI로 확인. PR CI 1차(50699224809, `b132a9c`): 빌드 성공·테스트 130개 중 5실패(SMF 헤더 청크 advance 버그, 픽스처 Tempo 레인 수 기대값, 정리 테스트 유효 포인트 누락) → 수정 `84b871d`. PR CI 2차(50699499815): **success** — 130개 0실패, E2E PASSED, bench p50 3.64/p95 4.28/p99 5.0/max 5.83 ms.
- 막힘(실기): 맥북이 macOS 잠금 화면(vault 키보드 자동 입력 도구 거부) → CRD 세션 열어 두고 원희 님 직접 입력 대기 중. 잠금 해제되면 v0.4 실기 검증(git pull→make-app→캡처/측정/스펙트로그램/승인창 첫 클릭→WAV/.logicx 파싱) + v0.4.0 태그·릴리스 진행.
- .github/workflows/ci.yml 아티팩트 이름 변경 push 시도 → `refusing to allow a GitHub App to create or update workflow ... without workflows permission`(재확인, 보류).
