# DONE — Auditory Link v0.4 (4차)

- [x] 리치 `DAWSession` 스키마: 세션 전역(DAW/버전·프로젝트명/경로·템포·박자표·샘플레이트·플레이헤드·선택·루프·마커/리전/로케이터·마스터 버스 볼륨/피크/플러그인·트랜스포트) + 트랙(id·index·name·alias·type·muted·soloed·armed·volumeDb·pan·color·inputRouting·outputRouting·부모/폴더 깊이·peakDb·plugins·sends·clips·automation·MIDI 노트 수)
- [x] MCP 툴 확장(6 → 8): `get_session` `detail:"summary"|"full"`·`track_ids` 필터, `get_track_detail`(플러그인 파라미터·오토메이션 포인트·클립·선택적 MIDI 노트), `get_midi_notes`(`[pitch, velocity, startBeat, durationBeats, channel]`·`clip_id`/`start_beat`/`end_beat` 필터·`offset`/`limit` 페이징), `get_capabilities.session_adapter`에 어댑터 상태·`supported_data`·`detail_tools`
- [x] REAPER 어댑터: `.rpp` 풀 파서(TEMPO/MARKER/LOOP/MASTER_*/TRACK/VOLPAN/MUTESOLO/REC/FXCHAIN VST3·AU·JS/PARMENV/VOLENV/ITEM WAVE·MIDI `E`/`e` delta tick/AUXRECV→센드/폴더) + Web Remote HTTP(`/_/;TRANSPORT;BEATPOS;NTRACK;TRACK;MARKER;REGION;GET/REPEAT`) 라이브 병합
- [x] Ableton 어댑터: `.als` gzip 해제 + XML 파서(LiveSet/Tracks/Mixer/DeviceChain Devices/파라미터/MidiClip·AudioClip·세션 클립/Notes KeyTracks/AutomationEnvelopes/Locators/Transport/TimeSelection/Tempo·TimeSignature) + AbletonOSC UDP(OSC 1.0 인코딩·디코딩, 실제 UDP 소켓) 라이브 병합
- [x] Logic 어댑터: `.logicx` 번들(폴더형 포함) `ProjectInformation.plist`·`MetaData.plist`·`DisplayState.plist` 파싱 + `NSWorkspace` 실행 프로세스·`lsof` 열린 프로젝트 감지
- [x] Pro Tools PTSL 어댑터: `PTSLCommandMap` 9개 명령/응답 매핑 + 로컬 JSON 브리지 + 미설정/미연결 진단(요구사항·명령 목록·프로세스 감지)
- [x] 자동 감지 매니저(`DAWManager`): 프로젝트 경로 확장자·헤더 스니핑 / 자동 프로브(REAPER 8080 → AbletonOSC 11000 → Logic → PTSL), env + `daw.json` 설정, `daw.json` 손상 시 `config.error` 기록 후 계속
- [x] 픽스처 기반 XCTest 35개 추가(전체 105개): `.rpp` 텍스트, gzip `.als`, `.logicx` plist, 가짜 HTTP/OSC/PTSL 전송 계층 → `DAWSession` → HTTP → 실제 `auditory-link-mcp` stdio JSON-RPC `get_session`/`get_track_detail`/`get_midi_notes`
- [x] 기존 안전 계약 회귀 0건: 승인 없는 원음 0건·30초 TTL·60초 쿨다운·0600 endpoint·수신처 fail-closed·스펙트로그램 PNG·기존 MCP/HTTP 테스트 유지
- [x] 헤드리스 E2E(`scripts/ci-selftest.sh` + `ci_driver.py`)를 `scripts/fixtures/selftest_project.rpp`와 8개 툴 전체 흐름으로 확장
- [x] 문서 갱신: `docs/PRD-v1.1.md` §11, `README.md`, `docs/VERIFICATION.md` §5, `docs/MCP_SETUP.md`, `AGENTS.md`, `docs/agent/DONE.md`·`PROGRESS.md`
- [x] 버전: `ALVersion "0.4"`, MCP `0.4.0`, 앱 번들 `0.4.0` (`scripts/make-app.sh`), 호환 CI 아티팩트 복사
- [x] CI run 50695054424 **success** (105 tests 0 failures, E2E PASSED, bench p95 3.97 ms) → `docs/VERIFICATION.md` §5.2 반영
- [x] main 머지·푸시 후 main CI green 확인

범위 밖:
- 실제 REAPER/Ableton/Logic/Pro Tools 세션 라이브 실기 검증
- Logic 바이너리 `ProjectData` 파싱, 실제 PTSL gRPC 런타임
- `.github/workflows/ci.yml` 아티팩트 이름 0.4.0 변경(GitHub App `workflows` 권한 없음 → 메인 에이전트/사용자 몫)

알려진 한계:
- Logic `.logicx`는 plist 메타데이터·트랙 이름만(비공개 `ProjectData` 미파싱)
- Pro Tools는 로컬 JSON 브리지 필요
- REAPER MIDI는 단일 프로젝트 템포로 박 환산, VST/AU 내부 상태 파라미터 미해석(PARMENV·JS 슬라이더만)
- Ableton `.als`에는 샘플레이트 없음, AbletonOSC는 별도 Remote Script 필요
