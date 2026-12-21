# DONE — Auditory Link v0.10 (10차 — `compare_ranges` 수렴 판정·`actionable_hints`·메뉴바 마커 구간 복사)

- [x] `compare_ranges` 선택 인자 `target_genre` → `target_convergence{genre, distance_a, distance_b, delta_distance, converged, improved_metrics[], regressed_metrics[], summary}` 결정론적 반환(`MixAnalyzer.targetDistance/targetConvergence`, `compare(a:b:targetGenre:)`, `POST /v1/compare`, MCP `compare_ranges` inputSchema, capabilities `comparison.target_genre*`). 미지원 장르·비문자열 `BAD_REQUEST`.
- [x] `analyze_range` `target_comparison.actionable_hints` — 편차 8지표 + `clipping_detected`·`low_headroom`·위상·`dc_offset`·`stereo_imbalance`·`silent_range` 경고별 측정 수치·임계치 인용 점검 힌트, 원인 단정 없음, 후속 `compare_ranges(target_genre)` 안내. 무음 구간은 측정 지표 없음 처리.
- [x] 메뉴바 마커 목록 행 클릭 → `DAWMarkerSegmentFormatter.copyText` `"Verse1 (16~48박 · 12.6~37.9초)"` 클립보드 복사 + `복사됨` 피드백(`copyMarkerSegment(at:)`, `daw-marker-row-<i>`, `daw-marker-copied`).
- [x] 박자표 변화 + 템포 변화 교차 검증 XCTest(`DAWMarkerSegmentCrossValidationV010Tests` 2개) + `MixAnalyzerTests` v0.10 3개 + `ServerTests`·`MCPIntegrationTests` 확장 + `scripts/ci_driver.py` E2E 검증.
- [x] 버전: 프로토콜 `0.10`, MCP `0.10.0`, 앱 `0.10.0`(`ALVersion`, `MCPEngine.serverVersion`, `main.swift`, `scripts/make-app.sh`), README·PRD §17·VERIFICATION §11·AGENTS 갱신.
- [x] CI(macos-15) green: PR #7 `86f232c` run 50797919448(178개 0 실패·E2E OK·p95 9.88 ms) → PR 머지 `d24f49f` → main run 50798667365(178개 0 실패·E2E OK·p95 5.99 ms).
- [ ] 맥북 CRD 실기 검증: **보류** — 2026-12-21 21:17경 맥북이 유휴로 macOS 잠금 화면 전환. vault `macbook.local`로 CRD canvas 온스크린 키보드 입력 실패(canvas·키 매칭 불가). 사용자 잠금 해제 후 `git pull` → `make-app.sh` → `--doctor` → `compare_ranges(target_genre)` 수렴 실측 → 메뉴바 마커 클릭 복사 확인 → 정리.
- [ ] GitHub Release `v0.10.0` — 실기 검증 후 태그·자산(`AuditoryLink-0.10.0-macOS.zip`)·sha256·Info.plist 0.10.0 확인. 릴리스 노트 초안 `handoffs/🎧-오디토리링크-유저중심-개선-5차/evidence/release-notes-v0.10.0.md`.

범위 밖:
- 새 MCP 툴 추가 없음(10툴 유지), 프로토콜 오류 코드·안전 계약 불변.
- Logic 외 어댑터 실기 미검증, `gRuA` 오디오 리전 미파싱 유지.

알려진 한계:
- 목표 범위·`distance`는 장르별 믹싱 관행 기반 휴리스틱 참고 범위(절대 기준 아님).
- `time_signature_changes` 실사용 `Nacre.logicx`는 변경 0 — 다중 박자표·템포 교차 검증은 XCTest 픽스처로 검증.
