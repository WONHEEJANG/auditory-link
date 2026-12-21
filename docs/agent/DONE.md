# DONE — Auditory Link v0.5 (5차)

- [x] REAPER 템포 맵: `<TEMPOENVEX>` `PT` 포인트 → `DAWTempoMap`(구간별 일정 템포, 초→박 적분·역함수), CURSOR/SELECTION/LOOP/MARKER·리전/오토메이션/ITEM 시작·길이/Web Remote playhead·마커에 적용, `daw.tempo_map` 노출(맵 없으면 null, 회귀 0), 비정상 포인트 정리 테스트
- [x] Ableton `.als`: `SampleRef/DefaultSampleRate` → `sample_rate_hz`(없으면 null + warning, 혼재 시 첫 값 + warning), 트랙 `frozen`·`track_delay_raw`·`track_delay_is_sample_based`, 오디오 클립 `warp_mode`·`pitch_semitones`·`sample_rate_hz`, 파라미터 `normalized`(MidiControllerRange), MainTrack Tempo/TimeSignature/Volume/Pan `AutomationTarget` 전역 맵(트랙 오토메이션 레인 이름 해석)
- [x] Logic `.logicx`: `LogicMediaScanner`(`Media/` 전체 + 번들 내 `.mid/.midi/.smf`, 심링크 제외·경로 가드·500개 상한·5MB 상한), `SMFFileParser`(포맷/PPQ/SMPTE/트랙·노트 수/피치 범위/채널/템포/박자표/노트 구간 초), 손상 SMF skip + warning, `daw.media`·`daw.bundled_midi` JSON, 어댑터 diagnostics·data_capabilities 갱신
- [x] 메뉴막대 수신처 관리: `RecipientRegistry.source`·`environmentOverridden`·`encodedJSON()`·`save()`(0600 원자적), 서버 `recipients` 잠금 보호 + `updateRecipients(_:)`, 팝오버 "수신처" 섹션(출처·오류 강조·require 토글·별칭 추가/삭제·env 우선 안내), `capabilities.client.source/environment_overridden`
- [x] 버전·문서: `ALVersion "0.5"`, MCP `0.5.0`, 앱 `0.5.0`, `make-app.sh` VERSION 0.5.0(0.3.0 호환 복사 유지), PRD §12, README v0.5, VERIFICATION §6, MCP_SETUP, AGENTS, DONE/PROGRESS
- [x] 신규 XCTest 24개(REAPER 템포 맵 5 + DAWTempoMap 3 + Ableton 6 + Logic 미디어/SMF 7(내부 단위 검증 포함) + RecipientRegistry 3)
- [x] CI(macos-15) run 50699499815 **success** (PR #2 `84b871d`, 130 tests 0 failures, E2E PASSED, bench p50 3.64 / p95 4.28 / p99 5.0 / max 5.83 ms)
- [ ] main 머지 후 main CI green 확인(머지 직후 확인)

범위 밖/한계:
- 실제 REAPER/Ableton/Logic/Pro Tools 세션 라이브 검증(맥북 잠금으로 v0.4 실기 검증도 대기)
- Logic 바이너리 `ProjectData` 미파싱(플러그인·믹서·클립·MIDI 노트·오토메이션)
- Ableton `.als`에는 세트 샘플레이트 필드 없음(SampleRef 값만 사용)
- `.github/workflows/ci.yml` 아티팩트 이름 0.5.0 변경은 workflows 권한 없음(메인/사용자 몫)
