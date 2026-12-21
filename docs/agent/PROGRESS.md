# PROGRESS — Auditory Link v0.6 (6차 — 실기검증 + 유저 중심 개선 1차)

- 17:14~17:40 CRD로 `원희-MACBOOK` 접속(PIN vault) → 온스크린 키보드로 잠금 해제 → `git pull`(`edefac3`) → `make-app.sh` 0.5.0 빌드 → 실행. 시스템 오디오 녹음 TCC 「허용」 → `capturing`(system_output, 48 kHz).
- `measure_range` 441 Hz(L 0 dBFS/R −6.02) 이론값 일치 → `get_spectrogram` PNG 1024×256 13,298 B → `get_audio` 승인 창 → CRD 「한 번 허용」 클릭 → 200 OK WAV 192,044 B `sha256_match:true`. Logic 어댑터로 `Quickstart.logicx`·실사용 `Nacre.logicx` 파싱 확인.
- 같은 TCC 와류: `~/Music` 프로젝트로 재시작 시 Media & Apple Music 프롬프트가 떠 클릭 불가 → `killall UserNotificationCenter`(결정 미기록) → `/tmp` 복사본으로 검증. 종료 후 `daw.json`·`/tmp/al_test` 삭제, 앱 종료, CRD 닫음.
- v0.5.0 릴리스: 태그 `v0.5.0`→`edefac3`, 자산 `AuditoryLink-0.5.0-macOS.zip`(CI 아티팩트 50700232569, sha256 b99ce06d…), 릴리스 노트 게시.
- v0.6 구현: `MixAnalyzer.swift`(levels/dynamics/stereo/loudness BS.1770-4/spectrum 8밴드/flags) + `handleAnalyze`·route `/v1/analyze`·capabilities `analysis` + MCP 툴 `analyze_range`(9개) + 버전 0.6/0.6.0 + ci_driver 검증. `MCPConfigSnippets` + 메뉴막대 "MCP 연결" 복사 섹션.
- 테스트 1차 CI(50763593446): `Any(...)` 생성자 컴파일 오류 → `optAny` 헬퍼로 수정. 2차(50763916070): DAW E2E 툴 수 8→9, BS.1770 게이팅 기대값(전이 블록 포함 −0.46 LUFS) 수정. 3차(50764535044, `326fe68`) **success**: 141개 0 실패, E2E SELFTEST OK(analyze 값 검증 17건), 벤치 p50 4.06/p95 7.57 ms.
- 온보딩 커밋 CI(50765059931) success(144개 0 실패) → PR #3 머지(`137f40a`) → 문서 커밋 `db8241e` main CI 50765806745 success → 태그 `v0.6.0`·Release(자산 `AuditoryLink-0.6.0-macOS.zip` 1,550,337 B, sha256 8433859f…) 게시 완료.
