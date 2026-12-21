# AGENTS.md — Auditory Link

macOS 메뉴 막대 앱 + 로컬 MCP 서버. 기존 AI 에이전트에게 DAW의 최근 소리(피크/RMS·WAV·스펙트로그램)를 로컬로 전달한다.
레포: WONHEEJANG/auditory-link (main) · 제품 사양 `docs/PRD-v1.1.md` · 검증 현황 `docs/VERIFICATION.md`

## 명령
- 빌드/테스트: `swift build` · `swift test` (macOS 14.2+ SDK 필요; CI는 GitHub Actions macos-15)
- 앱 번들: `bash scripts/make-app.sh` → `dist/AuditoryLink.app`
- 헤드리스 E2E: `bash scripts/ci-selftest.sh` · 성능 벤치: `bash scripts/bench-selftest.sh`
- 릴리스: 태그 `v*` 푸시 → CI 아티팩트, Release 자산은 수동/브라우저로
- 이 리눅스 워크스페이스에는 Swift가 없으므로 컴파일·테스트는 CI(macOS 러너) 또는 원희 님 맥북에서 확인한다.

## 지켜야 할 것
- **보수적 안전 기본값**: 승인 없는 원음 전송 0건, 30초 TTL, 기본 거절, 세션/출력 장치/표본화율 변경 시 이전 구간 폐기(STALE_RANGE), 마이크로 자동 대체 금지.
- 측정·분석 수치는 관측 사실만 반환한다(원인 추정·추측 금지). dBFS 계산은 테스트로 검증(`QA-03` −6.02 dB).
- 프로토콜 계약(`version`, `request_id`, 오류 코드, MCP 툴 10개 이름/스키마)을 바꾸면 `docs/PRD-v1.1.md`·`docs/VERIFICATION.md`·테스트를 함께 갱신한다.
- v0.6 믹스 진단: MCP 툴 9개 (`analyze_range` 추가) — `MixAnalyzer.swift`가 range 오디오에서 레벨/크레스트/클리핑/DC, 스테레오 위상·모노 손실·밸런스, ITU-R BS.1770-4 LUFS, 8밴드 스펙트럼·센트로이드, 결정론적 `flags`를 계산한다. 원음이 아닌 파생 측정이라 승인 불요·`measure_only`에서도 허용이며, 다른 range 툴과 같은 `validateRange` 규칙·감사 로그(메타만)를 따른다. `docs/PRD-v1.1.md` §13, `docs/VERIFICATION.md` §7.
- v0.4/v0.5 DAW 어댑터(`DAWReaper.swift`·`DAWAbleton.swift`·`DAWLogic.swift`·`DAWPTSL.swift`·`DAWManager.swift`)는 읽기 전용 로컬 파서/브리지다. 어댑터 미연결 시 별칭 전용(`Main Mix`)과 원음 승인·쿨다운·0600·fail-closed 계약을 깨지 않는다. v0.5에서 REAPER 템포 맵(`DAWTempoMap`), Ableton `SampleRef/DefaultSampleRate`·추가 필드, Logic `Media/`·SMF 요약, 메뉴막대 수신처 편집(`recipients.json` 0600 원자적 저장)을 추가했다. `.github/workflows/ci.yml`은 GitHub App `workflows` 권한이 없어 이 워크스페이스 토큰으로 수정할 수 없다.
- 테스트를 약화시켜 통과시키지 않는다. 수정마다 재현 테스트를 추가한다.
- 비밀값(토큰·PIN)을 코드/로그/커밋에 넣지 않는다. `endpoint.json`·토큰 파일 권한(0600) 유지.
- 긴 작업 전 `docs/agent/DONE.example.md`를 복사해 검증 가능한 완료 조건을 먼저 적고, 30분마다 PROGRESS를 남긴다.
- 커밋 전 `git status`, push 전 `git pull --rebase`.

## 역할 스킬
- `.agents/skills/architect/SKILL.md` — 요구→요구사항(FR)·수용 기준·마일스톤
- `.agents/skills/builder/SKILL.md` — Swift 구현·최소 diff·테스트
- `.agents/skills/reviewer/SKILL.md` — PRD·SEC·QA 대조 검수(피클 검수역할)
- `.agents/skills/qa-verifier/SKILL.md` — CI·E2E·벤치·DONE 게이트

- v0.7 사용자 맥락·진단: MCP 툴 10개(`compare_ranges` 추가, `POST /v1/compare`, A=기준·B=비교 대상, delta=B−A). Logic `ProjectData` 읽기 전용 파서(`LogicProjectDataParser`)가 `qeSM` 시퀀스(classId 0x17) record+0x34 이름에서 트랙 이름을, `AuCO` record+0x61에서 믹서 채널 스트립 이름을, `MetaData.plist` `SongKey`/`SongGenderKey`에서 `daw.key_signature`를 뽑는다(컨테이너 이름 필터: Automation/오토 메이션·Global Harmonies·Track Alternatives·Trash·Untitled). `auditory-link-mcp --doctor`(`MCPDoctor`)는 endpoint·프로세스·HTTP·캡처/권한·정책·승인 대기·DAW 어댑터·클라이언트 설정을 표로 출력하고 해결 가이드를 준다. 메뉴막대에 "자가 진단" 섹션·"진단 복사" 버튼.

- v0.8 Logic 구조·비교 진단: Logic `ProjectData`의 `qSvE` classId `0x16` 마커 이벤트(48 B, `0x12`; position−38,400 틱, link)와 `qSxT` RTF 이름(`LogicRTFText`, CP949 `\'hh`·`\uN`)을 읽어 `daw.markers`(name·position_beats·position_seconds)로, 템포 이벤트(classId 3, `0x60`, BPM×10,000) 2개 이상을 `daw.tempo_map`으로 내보낸다(형식 불일치 warning, 최대 64개). `compare_ranges`는 `loudness_guard`(|ΔLUFS|≥1.5 LU → mismatch·음량 보정 해석 note), `comparison_flags`(loudness_mismatch·low_end_buildup/reduction·mud_buildup/reduction·harshness_shift/reduction·air_gain/loss·headroom_loss·clipping_increase·crest_reduction·mono_regression·stereo_balance_shift), `flag_notes`, `tone_balance`(매크로 share {a,b,delta})를 추가하고 `analyze_range`는 `tone_balance`(매크로 share·tilt_db)와 `dynamics.loudness_range_hint_lu`를 반환한다.

- v0.9 타겟·곡 구조: `analyze_range` 선택 인자 `target_genre`(pop·rock·hip_hop·rnb·lofi·jazz·edm 및 별칭)가 레퍼런스 없이 장르 목표 프로파일(`MixAnalyzer.targetProfiles` — LUFS·crest·5매크로 share·tilt_db 휴리스틱 참고 범위)과 비교한 `target_comparison{metrics, deviations(text 예: "bass +6.2 pp above rnb target"), flags, summary}`를 반환한다(`get_capabilities.analysis`에 `target_genres`·`target_profiles`). Logic `ProjectData`의 `qSvE` classId 1 박자표 시퀀스(80 B 헤더+48 B 변경) → `daw.time_signature_changes`, 같은 record idx의 `qeSM` 0x17 트랙과 `qSvE` 0x17 노트 이벤트를 연결한 `daw.track_activity`(트랙별 노트 수·첫/끝 박, `marker_sections` 마커 구간별 활성 트랙)를 추가. `gRuA` 오디오 리전은 실측 샘플이 없어 미파싱(not_extracted). 메뉴바에 DAW 맥락 섹션(BPM·박자표·key·마커 수, 세션 복사, 마커 보기).

- v0.10 타깃 수렴·점검 힌트·마커 복사: `compare_ranges` 선택 인자 `target_genre` → 목표 지표 8종의 정규화 범위 이탈 거리 합으로 A→B 수렴을 판정하는 `target_convergence{genre, distance_a, distance_b, delta_distance, converged, improved_metrics, regressed_metrics, summary}`; `analyze_range` `target_comparison.actionable_hints`(측정 수치·임계치 인용, 원인 단정 없음; 저역/중역/고역 대역·헤드룸·클리핑·위상·DC·밸런스·무음 힌트와 후속 compare_ranges 안내); `DAWMarkerSegmentFormatter` + 메뉴바 마커 행 클릭 시 `Verse1 (16~48박 · 12.6~37.9초)` 형식 클립보드 복사·`복사됨` 피드백. 박자표 변화+템포 변화 교차 검증 XCTest(`DAWMarkerSegmentCrossValidationV010Tests`). `get_capabilities.comparison`에 `target_genre_arg`·`target_genres`·`target_convergence_fields`.

- v0.12 레퍼런스·공진/모노 진단·대시보드: `AudioFileLoader`(AVFoundation: WAV/AIFF/MP3/M4A/AAC/CAF/FLAC → 48 kHz 스테레오, 최대 30초, 구간 선택, `AVAudioConverter` 리샘플, 모노 L=R 복제)로 `analyze_range`·`compare_ranges` 선택 인자 `reference_path`·`reference_start_sec`·`reference_end_sec`를 지원한다. 기본 레퍼런스는 메인 창 또는 `POST /v1/reference`로 설정해 `reference.json`(0600)에 저장하고 인자 없는 호출에 사용한다. `reference_comparison{loudness_matching, bands_8 (delta_db = (mix밴드−mix LUFS)−(ref밴드−ref LUFS)), bands_8_distance_rms_db, third_octave{largest_deltas, bands[30]}, dynamics, stereo, flags, summary}`, compare_ranges는 `reference_convergence{distance_a_db, distance_b_db, delta_distance_db, converged, improved_bands, regressed_bands, band_distances}`. `analyze_range`는 `spectrum.third_octave_bands`(30), `spectral_issues{issues(codes boxiness·harshness·sibilance·resonance·sub_bass_phase_cancellation), sub_bass, thresholds}`, `mono_compatibility{rating good/caution/poor/unknown, fold_down_loss_db, band_losses[8], problem_bands}`와 최상위 `actionable_hints`를 항상 반환한다. 메인 창은 실시간 8밴드 미니 스펙트럼·스테레오 상관계수 미터(`MixAnalyzer.quickMeter`·`SessionEngine.recentMiniMeter`·`recentAnalysis`), 레퍼런스 드래그&드롭/파일 선택과 실시간 LUFS-매칭 요약, 1클릭 MCP 클라이언트(Claude Desktop·Cursor·Codex) 감지·자동 설정(`MCPClientSetup`, `.bak` 백업·idempotent)·`MCPDoctor` 진단을 제공한다. 프로토콜 `0.12`, MCP `0.12.0`, 앱 번들 `0.12.0`, MCP 툴 10개 유지.

- v0.13 히스토리·섹션 타깃·리포트: `MixHistory.swift` — `MixHistorySnapshot`·`MixHistoryStore`(`history.json` 0600, 최대 50개 롤링, 오디오 미저장)·`MixHistory.snapshot(from:)`·`MixHistory.delta(previous:current:)`(LUFS·crest·모노·Ref 거리 개선·타깃 거리·해소/신규 문제·summary), `MixReportExporter.markdown`(5섹션 Markdown)·`comparisonPrompt`. HTTP `GET /v1/history`, `POST /v1/history/snapshot`, `DELETE /v1/history`, `GET /v1/report`; `analyze_range`·`compare_ranges` 선택 인자 `compare_to_history`·`save_snapshot`(응답 `vs_previous_snapshot`·`saved_snapshot`·`history_count`). `MixAnalyzer.resolveSectionType`·`sectionAdjustedProfile`·`analyze(..., sectionType:)` — intro/breakdown/outro LUFS 하한 −8 dB·crest +2 dB, verse/bridge −3 dB·+1 dB, chorus/drop/hook 풀 에너지(center−1), `target_comparison.section_adjusted_target`·최상위 `section_adjusted_target`. 서버는 명시 `section_type` 또는 DAW 마커 이름(플레이헤드 기준)에서 자동 추론하고 미지 값은 400 BAD_REQUEST. 메인 창 믹스 히스토리 타임라인(스냅샷 저장·Take 델타 배지·AI 비교 프롬프트 복사)과 믹스 진단 리포트(복사·내보내기). 프로토콜 `0.13`, MCP `0.13.0`, 앱 `0.13.0`, MCP 툴 10개 유지.
