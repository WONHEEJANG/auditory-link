# DONE — Auditory Link v0.11 (Dock 아이콘·메인 창 대시보드·권한 재시도 — 뮤즈 구현, 피클 실기 검증·릴리스)

- [x] 뮤즈(main 직접 커밋 `67520a5`): Dock 아이콘 + 메인 창 대시보드(`MainWindowView.swift` 220줄, activation policy `.regular`, `LSUIElement false`, `AppIcon.icns`, `SessionEngine.recentLoudness`, `recentPeakDbfs`/`recentLufs`, 메뉴 막대 `메인 창 열기`). XCTest 179개.
- [x] 뮤즈(`bce4927`): 권한 허용 후 캡처 재시도(`AppState.scheduleCaptureRetry()` 5초 간격 waitingPermission/error, `checkPermission()` 상태 무관 재시작).
- [x] 버전: 프로토콜 `0.11`, MCP `0.11.0`, 앱 `0.11.0`. CI green: `67520a5` run 50821495013(179개 0 실패·E2E OK·p95 6.5 ms), `bce4927` run 50824125654(179개 0 실패·E2E OK·p95 8.79 ms).
- [x] 맥북 실기 검증(2026-12-22 00:35~00:43 KST): 0.11.0 빌드·TCC 허용·`--doctor` 오류 0/경고 0 · 메인 창 대시보드(녹음 중·버퍼 6.8초·피크 −2.0 dBFS·LUFS −7.9 LUFS·권한 허용됨·DAW 맥락) · 중지/재개 · 권한 확인·요청 재시작 · 창 닫기→`메인 창 열기` 재열기 · `live_v010.py` 재실측(target_convergence 6.1617→0.1525 converged true). 상세 `docs/VERIFICATION.md` §12.
- [x] `docs/VERIFICATION.md` §11(v0.10.0) · §12(v0.11.0), README 릴리스 링크(§11·§12), GitHub Release `v0.10.0`·`v0.11.0`(태그·자산 `AuditoryLink-0.10.0-macOS.zip` 1,827,090 B sha256 `e352c0d0…c4cb8185` · `AuditoryLink-0.11.0-macOS.zip` 1,922,137 B sha256 `8721a8a9…1aacc57`).

범위 밖·미실측:
- TCC 「허용 안 함」 후 시스템 설정 재허용 시 자동 재시도(5초 타이머) 경로는 관리자 인증 요구로 실기 미실측.
- 새 MCP 툴·오류 코드·안전 계약 변화 없음(10툴 유지).
