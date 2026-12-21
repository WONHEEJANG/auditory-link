# Auditory Link v0.13

**한 번 켜면, 기존 AI가 DAW 소리와 세션 데이터를 받는다.** macOS 앱(Dock·메인 창·메뉴 막대)이 DAW에서 재생 중인 출력 소리를 최근 30초간 메모리에만 보관해 측정값·**믹스 진단**·스펙트로그램·(매회 승인된) 원음을 로컬 MCP로 전달하고, v0.4부터는 **REAPER·Ableton Live·Logic Pro·Pro Tools(PTSL) 프로젝트의 세션 전체 데이터**(템포·박자표·플레이헤드·선택·루프·마커/로케이터·마스터 버스·전체 트랙·라우팅·플러그인 체인/파라미터·센드·클립·MIDI 노트·오토메이션)를 에이전트에게 읽기 전용으로 제공합니다.

> 상태: **v0.13** — macOS 14.2+, ad-hoc 서명(공증 없음). v0.13·v0.12 변경점은 아래 [v0.13 변경점](#v013-변경점-2026-12-22)과 [`docs/PRD-v1.1.md`](docs/PRD-v1.1.md) §19, 검증 현황은 [`docs/VERIFICATION.md`](docs/VERIFICATION.md) §13·§14. v0.13.0 구현·CI는 `main`에 반영, v0.12·v0.13 실기 검증·태그·Release는 맥북 잠금 해제 후 함께 예정입니다. 이전: [v0.12 변경점](#v012-변경점-2026-12-22)·[v0.11 변경점](#v011-변경점-2026-12-21)과 [`docs/PRD-v1.1.md`](docs/PRD-v1.1.md) §18, 검증 현황은 [`docs/VERIFICATION.md`](docs/VERIFICATION.md) §11·§12·§13. v0.12.0 구현·CI는 `main`에 반영됐고 태그·Release는 맥북 실기 검증 후 발행 예정입니다(최신 릴리스: [v0.11.0](https://github.com/WONHEEJANG/auditory-link/releases/tag/v0.11.0) · [v0.10.0](https://github.com/WONHEEJANG/auditory-link/releases/tag/v0.10.0) · [v0.9.0](https://github.com/WONHEEJANG/auditory-link/releases/tag/v0.9.0)) · [v0.9.0](https://github.com/WONHEEJANG/auditory-link/releases/tag/v0.9.0) · [v0.8.0](https://github.com/WONHEEJANG/auditory-link/releases/tag/v0.8.0) · [v0.7.0](https://github.com/WONHEEJANG/auditory-link/releases/tag/v0.7.0) · [v0.6.0](https://github.com/WONHEEJANG/auditory-link/releases/tag/v0.6.0) · [v0.5.0](https://github.com/WONHEEJANG/auditory-link/releases/tag/v0.5.0).
> 원 PRD: `Auditory Link PRD v1.0` → 변경점은 [`docs/PRD-v1.1.md`](docs/PRD-v1.1.md).

## v0.13 변경점 (2026-12-22)

- **믹스 스냅샷 히스토리 타임라인 (`MixHistory.swift`, `AuditoryLinkServer.swift`, `MainWindowView.swift`, `AppState.swift`)**:
  - `MixHistoryStore`: `history.json`(0600, 홈 디렉터리, 최대 50개 롤링)에 **오디오 없이** 분석 요약 스냅샷만 저장합니다 — 생성 시각, 라벨, 프로젝트, 섹션/`section_type`, `range_id`, duration, integrated LUFS, momentary max, crest, headroom, peak, 모노 등급/손실, 문제 대역 수·코드, 레퍼런스 거리(`bands_8_distance_rms_db`)·파일명, 타깃 장르·거리.
  - HTTP: **`GET /v1/history`**, **`POST /v1/history/snapshot`**(`session_id`·`range_id` + 옵션 `target_genre`·`section_type`·`reference_path`·`label` → 분석 후 저장, `vs_previous_snapshot` 반환), **`DELETE /v1/history`**.
  - `analyze_range`·`compare_ranges` 선택 인자 **`compare_to_history:true`** → 직전 스냅샷 대비 **`vs_previous_snapshot`** `{has_previous, lufs{previous,current,delta}, crest_factor_db, mono{previous,current,changed,improved,regressed}, reference_distance_db{previous,current,delta,improved}, target_distance, resolved_issues, new_issues, persisting_issues, summary}`. **`save_snapshot:true`** → 현재 결과를 자동 저장(`saved_snapshot`, `history_count`). MCP 툴 10개 계약 유지(선택 인자만 추가).
  - 메인 창 **믹스 히스토리 타임라인** 섹션: `스냅샷 저장` 버튼, 최근 5개 스냅샷 행(Take 번호·LUFS·crest·모노·문제·Ref 거리), 직전 대비 델타 배지(`Take 1 → Take 2: LUFS +1.2 · Ref 거리 3.4→1.8 dB · 해소 박스감(boxiness)`), **1클릭 AI 비교 프롬프트 복사**(`MixReportExporter.comparisonPrompt`), 지우기.
- **DAW 섹션(마커) 인식 타깃 보정 — `section_type` (`MixAnalyzer.swift`, `AuditoryLinkServer.swift`, `MCPEngine.swift`)**:
  - `analyze_range` 선택 인자 `section_type`(`intro`·`verse`·`pre_chorus`·`chorus`·`hook`·`drop`·`bridge`·`breakdown`·`outro`; `Verse 1`·`Pre-Chorus`·`V2` 같은 마커 이름도 인식). 생략 시 DAW 마커 이름에서 자동 추론(플레이헤드가 속한 마커 우선). 잘못된 값은 400 `BAD_REQUEST`.
  - `intro`/`breakdown`/`outro`: 타깃 LUFS 허용 하한 **−8 dB**, crest 하한 +2 dB 완화(`energy_profile: low`) — `Intro`가 `Chorus`와 같은 기준으로 `below target` 경고를 받지 않습니다. `verse`/`bridge`: −3 dB·+1 dB(`moderate`). `chorus`/`drop`/`hook`: 풀 에너지 기준(`full`, 하한 = max(장르 min, 목표 중앙 −1)). `pre_chorus`: 기본 범위(`transition`).
  - `target_comparison.section_adjusted_target{section_type, energy_profile, base_genre, base/adjusted lufs_min·lufs_max·crest_min, applied, note}` + 최상위 `section_type`·`section_adjusted_target`(target_genre 없이 쓰면 `applied:false` 안내). `get_capabilities.analysis`에 `section_type_arg`·`section_types`·`section_type_note`.
- **믹스 진단 리포트 내보내기 (`MixReportExporter` + `GET /v1/report` + 메인 창)**:
  - `GET /v1/report` → `{report_markdown, format:"markdown", generated_at, has_analysis, snapshot_count, latest_snapshot, project}`. 리포트는 ① 현재 믹스 상태 ② 스펙트럴 문제 대역 ③ 모노 호환성 ④ 레퍼런스·타깃 비교 ⑤ 믹스 히스토리 추이(직전 대비) 5개 섹션 Markdown.
  - 메인 창 **믹스 진단 리포트** 섹션: `리포트 복사`, `내보내기…`(`.md` 저장).
- 프로토콜 `0.13`, MCP 서버 `0.13.0`, 앱 번들 `0.13.0`. MCP 툴 10개 이름·오류 코드·안전 계약(원음 1회 승인·30초 TTL·60초 쿨다운·수신처 fail-closed·0600 토큰)은 그대로. `history.json`도 0600으로 저장되며 오디오 샘플은 포함하지 않습니다.

## v0.12 변경점 (2026-12-22)

- **실제 레퍼런스 오디오 파일 로드 & LUFS-매칭 A/B 비교 (`AudioFileLoader.swift`, `MixAnalyzer.swift`, `AuditoryLinkServer.swift`, `MCPEngine.swift`)**:
  - macOS `AVFoundation`으로 로컬 레퍼런스 파일(WAV·AIFF·MP3·M4A·AAC·CAF·FLAC)의 지정 구간(기본 0초부터 최대 30초)을 읽어 48 kHz 스테레오 float로 변환(필요 시 `AVAudioConverter` 리샘플, 모노 파일은 L=R 복제)한 뒤 같은 `MixAnalyzer`로 분석합니다.
  - `analyze_range`·`compare_ranges`(MCP 10툴 계약 유지)와 `POST /v1/analyze`·`/v1/compare`에 선택 인자 **`reference_path` · `reference_start_sec` · `reference_end_sec`** 추가. `reference_path`를 생략하면 메인 창에서 지정한 **기본 레퍼런스**(`POST /v1/reference`, `reference.json` 0600 저장)가 있으면 사용합니다.
  - 응답 **`reference_comparison`**: `reference`(파일명·구간·원본 샘플레이트/채널·리샘플 여부), `loudness_matching`(mix/ref LUFS·ΔLUFS·레퍼런스 음량에 맞추는 게인), `bands_8`(8밴드 LUFS-매칭 `delta_db` = (mix 밴드 − mix LUFS) − (ref 밴드 − ref LUFS), 양수 = 레퍼런스보다 두드러짐), `bands_8_distance_rms_db`(활성 8밴드: mix 또는 ref share ≥0.5 %의 LUFS-매칭 delta RMS), `third_octave`(1/3옥타브 30밴드 25 Hz–20 kHz `delta_db` 전체 + `largest_deltas` 상위 5), `dynamics`(crest·loudness_range_hint·rms_range Δ), `stereo`(상관·모노 손실·사이드/미드·밸런스 Δ, 모노 등급 비교), `flags`, `summary`, `method`.
  - `compare_ranges`는 추가로 **`reference_convergence`**(A→B가 레퍼런스 톤 밸런스에 가까워졌는지: 8밴드 LUFS-매칭 delta의 RMS 거리, `distance_a_db`→`distance_b_db`, `delta_distance_db`, `converged`, `improved_bands`/`regressed_bands`, `band_distances`, 1/3옥타브 RMS)를 반환합니다.
  - 오류: 파일 없음 `NOT_FOUND(reference_not_found)`, 지원하지 않는 형식·디코드 실패 `UNSUPPORTED`, 잘못된 구간·무음 레퍼런스 `BAD_REQUEST`, 큰 파일 `TOO_LARGE`. 레퍼런스 원음은 HTTP/MCP로 전송하지 않습니다(파생 수치만).
- **정밀 문제 대역(공진/뭉침/치찰음) & 모노 호환성 진단 (`MixAnalyzer.swift`)**:
  - `spectrum.third_octave_bands`(30밴드: center_hz·hz_low·hz_high·energy_dbfs·share_pct) 추가.
  - **`spectral_issues`**: 1/3옥타브 밴드가 양옆 ±1밴드보다 높고 ±3~4밴드 측면 평균보다 ≥6 dB 돌출(share ≥0.5 %)하면 공진 피크로 검출 — 200–400 Hz는 `boxiness`, 3.5–6.5 kHz는 `harshness`, 5–8 kHz & ≥8 dB는 `sibilance`, 그 외 `resonance`. 영역 평균이 인접 영역보다 ≥4 dB 높으면(boxiness 200–400 Hz·harshness 3.5–6.5 kHz) 영역 초과로 추가. 80 Hz 2차 저역통과 L/R 상관도 <0.3이고 <80 Hz share ≥2 %이면 `sub_bass_phase_cancellation`(서브베이스 위상 상쇄). `detected`, `count`, `highest_severity`, `codes`, `issues[]`(peak_center_hz·prominence_db·region_excess_db·threshold_db·severity·message), `sub_bass`, `thresholds`, `method`.
  - **`mono_compatibility`**: 모노 합(0.5L+0.5R) 대 스테레오 평균 에너지의 **밴드별·전체 모노 합산 손실 dB**, 상관도, 서브베이스 상관도로 `good`/`caution`/`poor`(무음은 `unknown`) 판정 — `fold_down_loss_db`, `mono_energy_pct_of_stereo`, `band_losses[8]`, `problem_bands`, `worst_band`, `flags`, `message`.
  - 두 진단은 `analyze_range` 최상위 **`actionable_hints`**(플래그·스펙트럴 문제·모노 호환성 기반, 수치와 임계치를 인용하며 원인 단정 없음)와 `target_genre`의 `target_comparison.actionable_hints`에 연결됩니다. `summary`에도 `spectral_issues: …`·`mono: …`가 붙습니다.
- **메인 창 실사용 믹싱 콕핏 (`MainWindowView.swift`, `AppState.swift`, `SessionEngine.swift`, `MCPClientSetup.swift`)**:
  - **실시간 8밴드 미니 스펙트럼 바 + 스테레오 상관계수 미터**(`MixAnalyzer.quickMeter`, `SessionEngine.recentMiniMeter`, 링 버퍼 최근 1.5초·최대 24 FFT 프레임, 250 ms 주기)와 최근 4초 분석 기반 진단 한 줄(스펙트럴 코드·모노 등급).
  - **레퍼런스 트랙 드래그 & 드롭 / 파일 선택기**: 메인 창에 레퍼런스 WAV·AIFF·MP3·M4A를 끌어다 놓거나 선택 → 분석 요약(길이·LUFS·crest·리샘플)과 현재 믹스와의 LUFS-매칭 8밴드 Δ 막대·실시간 요약 표시. 지정한 레퍼런스는 서버 기본 레퍼런스로 저장되어 MCP `analyze_range`/`compare_ranges`에서도 (인자 없이) 사용됩니다.
  - **1클릭 MCP 클라이언트 자동 설정/진단**: Claude Desktop · Cursor · Codex 설치/설정 여부 감지, 설정 스니펫 복사, **자동 설정**(기존 JSON/TOML 설정에 `auditory-link` 항목만 병합, 변경 전 `<설정>.bak` 백업, idempotent), `MCPDoctor.run` 기반 **진단 실행** 결과 표시.
- 프로토콜 `0.12`, MCP 서버 `0.12.0`, 앱 번들 `0.12.0`. MCP 툴 10개 이름·오류 코드·안전 계약(원음 1회 승인·30초 TTL·60초 쿨다운·수신처 fail-closed·0600 토큰)은 그대로.

## v0.11 변경점 (2026-12-21)

- **프로그램답게: Dock 아이콘 + 메인 창** (`MainWindowView.swift`, `AuditoryLinkMenuBarApp.swift`, `scripts/make-app.sh`, `Assets/AppIcon.png`): 실행하면 메인 창이 뜨고 Dock에 아이콘이 보인다(`LSUIElement=false`, activation policy `.regular`, 앱 아이콘 `.icns` 생성). 메인 창을 닫아도 수집·MCP는 메뉴 막대에서 계속 돌고, 메뉴 막대 "메인 창 열기"나 Dock 클릭으로 다시 연다.
- **메인 창 상태 대시보드**: 녹음 상태·버퍼 초·최근 피크 dBFS·최근 LUFS(최대 10초, BS.1770-4, `SessionEngine.recentLoudness`)·에이전트/수신처·승인 대기·시스템 오디오 녹음 권한 상태와 권한 확인·요청 버튼, 레벨 미터, DAW 맥락 한 줄, 중지/재개. 세부 설정(수신처 편집·MCP 연결·자가 진단)은 기존 메뉴 막대 그대로.
- 프로토콜 `0.11`, MCP 서버 `0.11.0`, 앱 번들 `0.11.0`. MCP 툴 10개·오류 코드·안전 계약(원음 승인·30초 TTL·60초 쿨다운·fail-closed·0600)은 그대로.

## v0.10 변경점 (2026-12-21)

- **`compare_ranges` + `target_genre` — A→B가 목표 장르에 가까워졌는지 판정 (`target_convergence`)** (`MixAnalyzer.swift`, `AuditoryLinkServer.swift`, `MCPEngine.swift`):
  - `compare_ranges`(MCP) · `POST /v1/compare`에 선택 인자 `target_genre`(pop·rock·hip_hop·rnb·lofi·jazz·edm 또는 별칭 `R&B`·`lo-fi`·`hip-hop`·`electronic` 등)를 추가. 알 수 없는 장르·비문자열은 `BAD_REQUEST`(`details.supported_genres`).
  - 응답에 **`target_convergence{genre, display_name, distance_a, distance_b, delta_distance, converged, a_within_target, b_within_target, measured_metric_count, improved_metrics[], regressed_metrics[], unchanged_metrics[], metric_distances{metric{distance_a,distance_b,delta_distance}}, summary, definition}`** 추가. `distance` = 목표 지표 8종(LUFS·crest·low/low_mid/mid/high/air share·tilt) 각각의 목표 범위 이탈량 ÷ 목표 범위 폭의 합(범위 안 0, 무차원·작을수록 가까움). `delta_distance = distance_b − distance_a`(음수 = 가까워짐), `converged`는 B가 목표 범위 안(`distance_b == 0`)이거나 A보다 거리가 줄었을 때 `true`. `improved_metrics`/`regressed_metrics`가 어느 지표가 좋아졌는지/나빠졌는지 결정론적으로 나열한다. `summary` 끝에도 `· target(rnb) convergence: …`가 붙는다.
  - `get_capabilities.comparison`에 `target_genre_arg`·`target_genres`·`target_convergence_fields`·`target_convergence_note` 추가, `metrics`에 `target_convergence`. `target_genre` 없는 호출 응답은 그대로다.
- **`analyze_range` `target_comparison.actionable_hints` — 측정 수치 기반 점검 힌트** (`MixAnalyzer.swift`):
  - 편차가 있는 지표마다 구체적 대역/파라미터 점검 힌트를 생성한다 — 예: `저역 low(20–250 Hz) share 41.2 % → rnb 목표 30.0–38.0 %보다 3.2 pp 초과 (sub 8.0 % + bass 33.2 %): 20–250 Hz 대역 EQ/레벨을 조정한 뒤 analyze_range로 재측정해 목표 범위로 들어오는지 확인하세요.`
  - `clipping_detected`(클리핑 샘플 수·임계 0 dBFS), `low_headroom`(headroom·peak dBFS·임계 1 dB), `negative/low_phase_correlation`(상관도·모노 손실·사이드/미드), `dc_offset`, `stereo_imbalance`, `silent_range` 경고도 해당 수치와 함께 점검 힌트로 들어간다. 모든 힌트는 관측 수치와 목표/임계값을 인용하며 **원인을 단정하지 않는다**. 마지막에는 "변경 후 `compare_ranges(target_genre: …)`로 수렴 확인" 안내가 붙는다. `definitions.actionable_hints`에 성격 명시, `get_capabilities.analysis.metrics`에 `actionable_hints` 추가.
- **메뉴바 마커 행 클릭 → 구간 정보 복사** (`DAWModels.swift`, `AppState.swift`, `MenuBarView.swift`):
  - "마커 보기" 목록의 마커 행을 클릭하면 그 마커 구간(이 마커 → 다음 마커, 또는 리전 끝)이 `Verse1 (16~48박 · 12.6~37.9초)` 형식으로 클립보드에 복사되고, 행에 `복사됨` 표시와 하단 피드백 줄(`복사됨: …`)이 1.8초간 뜬다. 마지막 마커는 종료 위치 없이 `Outro (176박 · 138.9초)` 형식. `DAWMarkerSegmentFormatter`(Core)가 순수 포맷팅을 담당한다.
- **다중 박자표·템포 교차 검증 테스트**: 템포 변화 2개(120→60→90 BPM)와 박자표 변화 3개(4/4→3/4→6/8→5/4)가 같은 타임라인에 있을 때 마커 5개의 박/초, 박자표 변화의 `time_seconds`, 마커 구간 `start/end_seconds`를 독립적인 조각별 템포 적분과 교차 검증하는 XCTest 추가(`DAWMarkerSegmentCrossValidationV010Tests`).
- 프로토콜 `0.10`, MCP 서버 `0.10.0`, 앱 번들 `0.10.0`. 기존 안전 계약(원음 승인·30초 TTL·60초 쿨다운·수신처 fail-closed·0600 토큰)과 오류 코드, MCP 툴 10개 이름은 그대로.

## v0.9 변경점 (2026-12-21)

- **레퍼런스 없는 장르별 톤 밸런스 가이드 — `analyze_range` 선택 인자 `target_genre`** (`MixAnalyzer.swift`):
  - `MixAnalyzer.targetProfiles`: **pop · rock · hip_hop · rnb · lofi · jazz · edm** 7개 장르의 참고 목표 범위(`GenreTargetProfile` — LUFS, crest factor, 5매크로 share low/low_mid/mid/high/air, 파생 `tilt_db` 범위). 별칭 `R&B`·`lo-fi`·`hip-hop`·`hip hop`·`electronic`·`재즈` 등 허용. 목표 범위는 장르별 믹싱 관행을 참고한 **휴리스틱 참고 범위**이며 특정 곡 실측 통계가 아니다(`basis`·`definitions`에 명시).
  - `analyze_range`(MCP)·`POST /v1/analyze`에 `target_genre`를 주면 `target_comparison{genre, display_name, matched, measured_metric_count, deviation_count, metrics{low_share_pct·low_mid_share_pct·mid_share_pct·high_share_pct·air_share_pct·tilt_db·integrated_lufs·crest_factor_db: measured·target_min·target_max·target_center·delta·status}, deviations[{metric, label, direction, delta, delta_unit, measured, target_min, target_max, text}], flags, summary, basis, definitions}`를 추가 반환한다. 예: `text: "bass +7.2 pp above rnb target (target 30.0–38.0 pp, measured 41.2 pp)"`, `flags: ["low_share_pct_above_target", …]`. `summary` 끝에 `· target(rnb): …`가 붙는다.
  - 알 수 없는 장르·비문자열은 `BAD_REQUEST`(`details.supported_genres`). `get_capabilities.analysis`에 `target_genre_arg`·`target_genres`·`target_profiles`(7개 범위)·`target_profile_basis` 추가, `metrics`에 `target_comparison` 추가.
- **Logic 곡 구조 심화 — 박자표 변화 · 트랙별 노트 활동 · 마커 구간 활성 트랙** (`DAWLogic.swift`, `DAWModels.swift`):
  - `qSvE` classId `1` 박자표 시퀀스(80 B 헤더: +0x0B 분모 지수, +0x0C 분자, +0x1C 위치; 이후 48 B 변경 레코드, 16 B 꼬리)를 읽어 초기 시그니처 이후의 실제 변경만 `daw.time_signature_changes[{beat, time_seconds, numerator, denominator}]`로 노출. 형식이 어긋나면 `timeSignatureFormatUnexpected` warning(graceful). 실사용 `Nacre.logicx`는 4/4 헤더 1개·변경 0개.
  - `qSvE` role `0x17` 노트 이벤트(32 B, position@+4 − 38,400, velocity@+0x0B, pitch@+0x0C)를 같은 record `idx`의 `qeSM` role `0x17` 트랙 시퀀스와 연결 → `daw.track_activity.tracks[{track_id, track_name, note_count, first_note_beat, last_note_beat, first_note_seconds, last_note_seconds, truncated}]`, `daw.track_activity.marker_sections[{marker_id, marker_name, start_beat, end_beat, start_seconds, end_seconds, active_track_count, active_tracks[{track_id, track_name, note_count}]}]`. 노트 세부(음고·벨로시티·길이)·리전 배치 오프셋은 노출하지 않는다(`basis`에 명시). 노트가 아닌 0x17 페이로드(자동화류)는 조용히 무시. `gRuA` 오디오 리전은 맥북의 Logic 프로젝트 8개 모두 0건이라 파싱 대상에서 제외하고 `not_extracted`에 명시.
  - `DAWDataCapabilities.logic`에 `time_signature_changes`·`track_activity` 추가, 어댑터 진단 `extracted`/카운트(`time_signature_change_count`·`track_activity_count`·`marker_section_count`) 보강.
- **메뉴바 DAW 맥락 섹션** (`MenuBarView.swift`, `AppState.swift`): 어댑터·프로젝트명과 `BPM · 박자표 · key · 마커 N · 트랙 N · 노트 트랙 N/M` 한 줄 요약, **"세션 복사"**(DAW·세션·박자표 변화·마커 목록·트랙 노트 활동·마커 구간별 활성 트랙을 클립보드로), **"마커 보기"** 토글(마커 이름·박·초 목록). DAW 미연결이면 "DAW 미연결 · 오디오 출력 별칭(Main Mix)만 제공".
- 프로토콜 `0.9`, MCP 서버 `0.9.0`, 앱 번들 `0.9.0`. 기존 안전 계약(원음 승인·60초 쿨다운·수신처 fail-closed·0600 토큰)과 오류 코드, MCP 툴 10개 이름은 그대로.

## v0.8 변경점 (2026-12-21)

- **Logic 타임라인 마커·템포 맵** (`DAWLogic.swift`): `ProjectData`의 `qSvE` classId `0x16` 마커 이벤트(48 B, `0x12` — tick·link)와 `qSxT` RTF 이름(link 매칭, `LogicRTFText`가 CP949 `\'hh`·`\uN` 처리)을 읽어 `daw.markers`를 채운다. 예: `Nacre.logicx` → `00  Pearl`(0박), `Verse1`(16박), `Pull1`(48박), `Tide1`(64박), `Glass1`(96박), `Verse B1`(112박), `High Tide1`(144박), `Foam1`(176박) — 76 BPM 기준 `position_seconds` 포함.
  - 템포 이벤트(`qSvE` classId `3`, `0x60`, BPM×10,000)가 2개 이상이면 `daw.tempo_map`으로 내보내고 마커 초를 템포 맵으로 환산. 형식이 어긋나면 warning만 남기고(graceful) 해석 가능한 마커는 유지. `DAWDataCapabilities.logic`에 `markers`·`tempo_map` 추가, 어댑터 진단 `extracted`에 `markers`·`tempo_changes`.
- **`compare_ranges` 라우드니스 편향 가드·비교 진단 플래그** (`MixAnalyzer.swift`):
  - `loudness_guard {delta_lufs, threshold_lu:1.5, mismatch, note}` — |ΔLUFS| ≥ 1.5 LU이면 `mismatch:true`. B가 단순히 음량만 커져도 "더 좋다"고 착각하지 않도록, 대역·톤 delta는 음량 보정 관점에서 해석하라는 note를 함께 반환.
  - `comparison_flags[]`: `loudness_mismatch`, `low_end_buildup`/`low_end_reduction`, `mud_buildup`/`mud_reduction`, `harshness_shift`/`harshness_reduction`, `air_gain`/`air_loss`, `headroom_loss`, `clipping_increase`, `crest_reduction`, `mono_regression`, `stereo_balance_shift` — 모두 delta=B−A의 결정론적 임계치. `flag_notes{flag: 설명}` 동봉.
  - `tone_balance{low_share_pct, low_mid_share_pct, mid_share_pct, high_share_pct, air_share_pct}` 각 `{a,b,delta}`. `summary`에 B의 low/mid/high 톤 비율·`loudness_mismatch` 경고·`mix_flags` 추가.
- **`analyze_range` 톤 밸런스·다이나믹 힌트** (`MixAnalyzer.swift`): `tone_balance`(매크로 share 합 + `tilt_db = 10log10((high+air)/low)`)와 `dynamics.loudness_range_hint_lu`(momentary_max − integrated LUFS) 추가, `summary`에 `tone … tilt … dB` 포함.
- 프로토콜 `0.8`, MCP 서버 `0.8.0`, 앱 번들 `0.8.0`. 기존 안전 계약과 오류 코드는 그대로.

## v0.7 변경점 (2026-12-21)

- **Logic Pro 실사용 프로젝트 맥락 보강** (`DAWLogic.swift`): Logic Pro 13은 `DisplayState.plist`에 트랙 이름을 두지 않아 `Track 1..N` 자리표시로 나오던 문제를 해결.
  - `Alternatives/<nnn>/ProjectData` 바이너리 레코드 스트림(24 B 헤더 + 36 B 헤더 레코드, 태그 역순·payloadSize u32@0x1C)을 읽기 전용으로 파싱해 **트랙 이름**을 추출(`qeSM` 시퀀스 classId 0x17, record+0x34 u16 길이 + UTF-8 — 한글·NFD 포함). `Track Automation Root Folder`·`Track Alternatives`·`Global Harmonies`·`Automation`/`오토 메이션`·`Trash`/`휴지통`·`Untitled`/`무제` 같은 컨테이너/자리표시 이름은 제외.
  - 실사용 `Nacre.logicx`(8트랙) → `Smoked organ`, `Upright bass`, `Blue velvet`, `Vibraphone`, `Chamber strings`, `Wah clavinet`, `Night kit`, `Celesta` (개수는 MetaData `NumberOfTracks`와 일치 확인).
  - `MetaData.plist`의 `SongKey`+`SongGenderKey` → `daw.key_signature` (예: `"F minor"`).
  - `AuCO` 채널 스트립 레코드(record+0x61 NUL 종료 이름) → `daw.mixer_strips` (`Audio 1`, `Input 1`, `Aux 1`, … 최대 64개).
  - 레코드 워크가 파일 끝에 정확히 닿지 않거나 레코드가 잘리면 `formatValid:false` + warning — 프로젝트를 실패시키지 않는다. 프로젝트 파일은 절대 수정하지 않는다.
- **A/B 비교 툴 `compare_ranges`** (MCP 툴 9개 → **10개**, HTTP `POST /v1/compare`): 두 `range_id`의 믹스 진단 차이를 한눈에 비교. A=기준(reference), B=비교 대상(candidate), 모든 `delta`는 **B − A**. 파생 측정이라 원음 승인 불요·`measure_only`에서도 허용.
  - 비교 항목: `loudness.integrated_lufs`·`momentary_max_lufs`, `levels.peak_dbfs_max`·`rms_dbfs_overall`·`crest_factor_db`·`headroom_db`·`clipped_samples`, `stereo.phase_correlation`·`mono_sum_loss_db`·`stereo_balance_db`·`side_mid_ratio_db`, `spectrum.centroid_hz`·`dominant_band{a,b,changed}`·`bands[8]{id, energy_dbfs{a,b,delta}, share_pct{a,b,delta}}`, `flags{a,b,added,removed}`, `warnings`, `summary`, `method`.
  - `get_capabilities.comparison` 추가. 같은 수신처·회차의 유효한 `range_id` 두 개가 필요하며 아니면 `STALE_RANGE`.
- **자가 진단 `auditory-link-mcp --doctor`** (`Doctor.swift`): `endpoint.json` 존재·0600 권한·디코드 → 앱 프로세스 생존 → `GET /v1/capabilities` 응답 → 캡처 상태/권한(`capturing`·`stopped`·`waiting_permission`) → 공유 정책 → 승인 대기/쿨다운 → DAW 어댑터 연결 → Claude Desktop/Codex 설정 파일에서 `auditory-link` 발견 여부를 `[OK]/[WARN]/[FAIL]/[INFO]` 표로 출력하고, 실패·경고마다 해결 가이드를 제시. 오류가 있으면 종료 코드 1.
- **메뉴막대 "자가 진단" 섹션**: 상태·소스·정책·엔드포인트(권한)·DAW 어댑터(트랙 이름·키 포함)·수신처·승인 대기를 한 화면에 표시하고 **"진단 복사"** 버튼으로 클립보드에 요약 보고서를 복사.
- 프로토콜 `0.7`, MCP 서버 `0.7.0`, 앱 번들 `0.7.0`. 기존 안전 계약(원음 승인·60초 쿨다운·수신처 fail-closed·0600 토큰)과 오류 코드는 그대로.

## v0.6 변경점 (2026-12-21)

- **믹스 진단 툴 `analyze_range`** (MCP 툴 8개 → **9개**): `measure_range`의 `range_id`로 같은 구간을 진단한다(파생 측정 — 원음 아님, 승인 불요, `measure_only` 정책에서도 허용).
  - `levels`: 채널별 `peak_dbfs`·`rms_dbfs`(+`overall`)·`crest_factor_db`·`headroom_db`·`clipped_samples`(｜x｜ ≥ 1.0)·`dc_offset`
  - `dynamics`: 250 ms 창별 `rms_dbfs_min/max`·`rms_range_db`·`silent_windows`
  - `stereo`: `phase_correlation`(−1..1)·`mono_sum_loss_db`·`stereo_balance_db`·`side_mid_ratio_db`
  - `loudness`: **ITU-R BS.1770-4** K-weighting·48 kHz 바이쿼드 → 400 ms 블록(75 % 오버랩)·−70 LUFS 절대 게이트·−10 LU 상대 게이트 → `integrated_lufs`·`momentary_max_lufs`
  - `spectrum`: Hann 2048점 FFT → 8밴드(`sub 20–60`, `bass 60–250`, `low_mid 250–500`, `mid 500–2000`, `high_mid 2000–4000`, `presence 4000–6000`, `brilliance 6000–12000`, `air 12000–20000` Hz) `energy_dbfs`·`share_pct` + `centroid_hz`·`dominant_band`
  - `flags`: `clipping_detected`·`low_headroom`·`negative_phase_correlation`·`low_phase_correlation`·`dc_offset`·`stereo_imbalance`·`silent_range`(임계값 조건만, 원인 추정 없음), `warnings`, `summary`, `method`
- **온보딩 — 메뉴막대 "MCP 연결" 섹션**: Claude Desktop · Codex · 기타 JSON 설정 스니펫을 버튼 한 번으로 클립보드에 복사하고 설정 파일 경로를 안내.
- HTTP `POST /v1/analyze`, `get_capabilities.analysis` 추가. 프로토콜 `0.6`, MCP 서버 `0.6.0`, 앱 번들 `0.6.0`. 기존 툴·오류 코드·안전 계약 불변.
- **v0.5 실기 검증 완료**: 맥북(MacBook Air, macOS 27.2.1)에서 Core Audio 캡처 → `measure_range` → `get_spectrogram` → 승인 창 「한 번 허용」→ `get_audio` 200 WAV(192,044 B, `sha256_match:true`)까지 확인, Logic Pro 13.0.1 실사용 프로젝트(`Nacre.logicx`) 파싱 확인. 상세 [`docs/VERIFICATION.md`](docs/VERIFICATION.md) §6.1.

## v0.5 변경점 (2026-12-21)

- **REAPER 템포 맵**: `<TEMPOENVEX>` `PT` 포인트로 구간별 템포 맵을 만들어 CURSOR·선택·루프·마커·오토메이션·클립 시작/길이·MIDI 클립 시간 환산을 정확히 한다. 세션 JSON `daw.tempo_map`(`time_seconds, beat, bpm, shape`)을 노출(맵 없으면 `null`, 기존과 동일).
- **Ableton `.als` 보강**: `SampleRef/DefaultSampleRate`에서 `sample_rate_hz`(없으면 null + warning), 트랙 `frozen`·`track_delay_raw`·`track_delay_is_sample_based`, 오디오 클립 `warp_mode`·`pitch_semitones`·`sample_rate_hz`, 파라미터 `normalized`(MidiControllerRange Min/Max 기준 0..1), MainTrack의 Tempo/TimeSignature/Volume/Pan `AutomationTarget`을 전역 맵에 등록해 트랙 오토메이션 레인 이름 해석.
- **Logic `.logicx` 내장 미디어/MIDI**: 번들 `Media/` 파일 목록(`daw.media`)과 번들 내 `.mid`/`.midi`/`.smf` 파일의 SMF 요약(`daw.bundled_midi`: 포맷·PPQ/SMPTE·트랙/노트 수·피치 범위·채널·템포·박자표·노트 구간 초). 심링크/상한/손상 파일은 건너뛰고 warning. `ProjectData` 바이너리는 여전히 미파싱.
- **메뉴막대 수신처 관리**: 수신처 섹션에서 출처(`recipients.json`/환경 변수/기본값) 표시, "등록된 수신처만 허용" 토글, 별칭 추가·삭제(즉시 `recipients.json`에 0600 원자적 저장 → 서버 레지스트리 갱신), `recipients_config_invalid` 오류 강조, 환경 변수 우선 안내.
- 프로토콜 버전 `0.5`, MCP 서버 `0.5.0`, 앱 번들 `0.5.0`, 아티팩트 `AuditoryLink-0.5.0-macOS`(CI 워크플로 아티팩트 이름은 0.3.0 호환 복사 유지). MCP 툴 8개 이름/스키마와 기존 안전 계약은 그대로다.

## v0.4 변경점 (2026-12-21)

- **리치 `DAWSession` 스키마**: 세션 전역(DAW 이름/버전, 프로젝트명·경로, 템포 BPM, 박자표, 샘플레이트, 플레이헤드 beat/seconds/timecode/bar, 선택 구간, 루프 on/off·구간, 마커/리전/로케이터, 마스터 버스 볼륨 dB·피크 dB·플러그인 체인, 라이브 트랜스포트)과 트랙(`id`, 1-based `index`, `name`, `alias`, `type`, `muted`, `soloed`, `armed`, `volume_db`/`volume_raw`, `pan`, `color`, `input_routing`, `output_routing`, `parent_id`, `folder_depth`, `peak_db`, 플러그인 체인 이름·제조사·포맷·바이패스·파라미터, 센드 대상·레벨 dB·pre/post, 클립 이름·시작/길이(박·초)·뮤트·MIDI/오디오·소스 파일, 오토메이션 레인 요약·커브 포인트, MIDI 노트 수).
- **MCP 툴 6개 → 8개**: `get_session`에 `detail:"summary"|"full"`과 `track_ids` 필터 추가. `get_track_detail`(한 트랙의 플러그인 파라미터·오토메이션 포인트·클립·선택적 MIDI 노트)과 `get_midi_notes`(`[pitch, velocity, startBeat, durationBeats, channel]` 배열, `clip_id`/`start_beat`/`end_beat` 필터, `offset`/`limit` 페이징) 신설. `get_capabilities.session_adapter`에 연결/감지된 어댑터 상태·`supported_data`·`detail_tools`를 명시.
- **실제 동작하는 DAW 어댑터** (모의/스텁 아님):
  - **REAPER**: `.rpp` 텍스트 프로젝트 풀 파서(`TEMPO`, `MARKER`, `LOOP`, `MASTER_*`, `TRACK`, `VOLPAN`, `MUTESOLO`, `REC`, `FXCHAIN` VST/VST3/AU/JS/CLAP, `PARMENV`, `VOLENV*`/`PANENV*`, `ITEM` `SOURCE WAVE`/`SOURCE MIDI` `E`/`e` 델타틱 이벤트, `AUXRECV`→센드 역매핑, 폴더 깊이/부모) + **REAPER Web Remote HTTP API**(`http://127.0.0.1:8080/_/;TRANSPORT;BEATPOS;NTRACK;TRACK;MARKER;REGION;GET/REPEAT`) 실시간 트랜스포트·트랙 상태 병합.
  - **Ableton Live**: `.als` gzip 해제 → XML 파서(`LiveSet`, `Tracks` Audio/Midi/Group/Return, `Mixer` Volume/Pan/Speaker/Solo/Sends, `DeviceChain` Devices VST3/VST/AU·내장 디바이스·파라미터, `MidiClip`/`AudioClip` 배열·세션 클립, `Notes/KeyTracks` MIDI 노트, `AutomationEnvelopes`, `Locators`, `Transport` Loop/CurrentTime, `TimeSelection`, `MainTrack` Tempo/TimeSignature) + **AbletonOSC**(UDP 127.0.0.1:11000, OSC 1.0 인코더/디코더, 실제 UDP 소켓 전송) 라이브 상태 병합.
  - **Logic Pro**: `.logicx` 번들(폴더형 포함)의 `Resources/ProjectInformation.plist`, `Alternatives/<nnn>/MetaData.plist`(템포·박자표·샘플레이트·트랙 수·키·미디어 목록), `DisplayState.plist`(트랙 이름, 베스트에포트) 파싱 + 실행 중 Logic 프로세스(`NSWorkspace`)·열린 `.logicx`(`lsof`) 감지.
  - **Pro Tools (PTSL)**: `PTSLCommandMap`(GetSessionName/GetSessionSampleRate/GetSessionLength/GetTrackList/GetTransportState/GetTransportArmed/GetPlaybackModes/GetTimelineSelection/GetMemoryLocations)과 로컬 JSON 브리지 전송 계층, 미설정/미연결 시 요구사항·명령 목록·프로세스 감지 상태 진단 반환.
  - **자동 감지 매니저(`DAWManager`)**: 프로젝트 경로(`.rpp`/`.als`/`.logicx`) 확장자·헤더 또는 실행 중 DAW 브리지를 자동 선택. 설정은 환경 변수(`AUDITORY_LINK_DAW_PROJECT`, `AUDITORY_LINK_DAW_ADAPTER`, `AUDITORY_LINK_REAPER_WEB_URL`/`_PORT`, `AUDITORY_LINK_ABLETON_OSC`/`_HOST`/`_PORT`, `AUDITORY_LINK_PTSL_BRIDGE`, `AUDITORY_LINK_DAW_CONFIG`) 또는 `~/Library/Application Support/AuditoryLink/daw.json`.
- **프로토콜 버전 `0.4`**, MCP 서버 `0.4.0`, 앱 번들 `0.4.0`. 원음 승인·60초 쿨다운·수신처 레지스트리·0600 토큰·fail-closed·스펙트로그램 등 기존 안전 계약은 그대로입니다(회귀 0건).
- **검증**: `.rpp`/`.als`(gzip)/`.logicx`(plist) 실제 포맷 픽스처와 가짜 REAPER Web Remote·AbletonOSC·PTSL 전송 계층으로 파싱 → `DAWSession` → HTTP → MCP JSON-RPC `get_session`/`get_track_detail`/`get_midi_notes`까지 XCTest로 검증. 헤드리스 E2E(`ci-selftest.sh`)도 `scripts/fixtures/selftest_project.rpp`를 실제 앱·MCP stdio로 통과합니다. 실기 DAW 세션 라이브 검증은 미실시(픽스처 기준).

## v0.3 변경점 (2026-12-21)

- **승인 창 입력 신뢰성**: 실기에서 Chrome Remote Desktop 원격 클릭에 「한 번 허용」이 반응하지 않던 문제 대응 — 호스팅 뷰 `acceptsFirstMouse`, 키 윈도우 보장, 버튼 최소 높이 44pt·전체 폭·사각 히트 영역, 접근성 식별자 `consent-deny`/`consent-allow`. 키보드는 Esc·Return 모두 거절이며 「한 번 허용」은 키로 트리거되지 않습니다. 창 닫기·타임아웃도 거절입니다.
- **반복 재프롬프트 쿨다운 60초**: 승인 만료(`approval_expired`)·거절(`user_denied`) 후 같은 (수신처, 세션) 조합은 60초간 새 승인 창을 띄우지 않고 HTTP 403 `POLICY_DENIED`(`details.reason="approval_cooldown"`, `retry_after_seconds`, `cooldown_until`, `previous_reason`, `retryable:true`)를 반환합니다. 동일 요청 거절 고정은 유지되고, 다른 수신처·세션은 영향이 없으며, 승인 성공·`stop_and_clear`·세션/pass 변경·정책 변경 시 해제됩니다. `get_capabilities`의 `audio.approval_cooldown_seconds`·`audio.approval_cooldown`으로 확인할 수 있습니다.
- **SEC 마감**: 수신처 별칭 대소문자 무시 매칭(소문자 정규화), `recipients.json`이 있으나 깨져 있으면 fail-closed(전부 거절) + `client.config_error` 노출(파일 없음은 기존 열린 기본값), 감사 로그 5MB 초과 시 7일 보존 기준 정리·오래된 줄 제거(0600 유지).
- **프로토콜 버전 `0.3`**, MCP 서버 `0.3.0`, 앱 번들 `0.3.0`, 아티팩트 `AuditoryLink-0.3.0-macOS`. 툴 6개 이름/스키마·오류 코드는 그대로입니다.

## v0.2 변경점 (2026-12-21)

- **수신처(recipient) 레지스트리 + 미등록 수신처 기본 거부 옵션** (SEC-01/02/05): `~/Library/Application Support/AuditoryLink/recipients.json`(`{"require_registered": true, "recipients": ["claude-desktop", "codex"]}`) 또는 환경 변수 `AUDITORY_LINK_RECIPIENTS`(쉼표 구분)·`AUDITORY_LINK_REQUIRE_REGISTERED=1`. `require_registered`가 켜져 있으면 등록되지 않은 별칭(헤더 없음 포함)은 HTTP 403 `RECIPIENT_NOT_REGISTERED`로 거절하고 감사 로그에 남깁니다(기본값 꺼짐 = v0.1과 동일하게 모든 별칭 허용). `get_capabilities`에 `client{recipient, registered, require_registered, registered_aliases}` 추가, `consent` 감사 항목에도 수신처 별칭 기록.
- **메뉴 막대 아이콘 동적 변화**: 원음 승인 대기 `hand.raised.fill` · 재생 중 `waveform` · 신호 없음 `waveform.path` · 권한 필요/오류 `exclamationmark.triangle` · 중지 `waveform.slash` · 준비 중 `hourglass`.
- **승인 창 정보 강화**: 수신처 별칭 헤더, 남은 시간(5초 이하 빨간색), 요청 도구(`get_audio`)·세션·구간·길이(ms)를 한눈에.
- **QA-07 성능 벤치**: `scripts/bench-selftest.sh` + `scripts/bench_measure.py` — 헤드리스 앱에 8초 `measure_range` 100회를 쏴 p50/p95/p99를 출력하고 p95 > 500 ms면 실패. CI(macos-15) 실측: **p50 5.03 ms · p95 7.91 ms · p99 12.4 ms · max 18.3 ms** (오류 0).
- **프로토콜 버전 `0.2`**, MCP 서버 `0.2.0`, 앱 번들 `0.2.0`.
- **실기 검증(부분)**: 원희 님 MacBook Air(macOS 27.2.1)에서 Core Audio 시스템 출력 탭 실제 캡처·`measure_range` 이론값 일치·승인 창 표시·30초 만료까지 확인. 승인 버튼 원격 클릭 문제로 승인 후 `get_audio` 반환은 미검증 — 상세는 [`docs/VERIFICATION.md`](docs/VERIFICATION.md).

---

## 한눈에 보기

```
┌───────────────────────────── macOS 메뉴 막대 앱 (AuditoryLink.app) ─────────────────────────────┐
│  Core Audio Process Tap (시스템 전체 출력, 자기 앱 제외 / 또는 특정 앱 프로세스)                     │
│        │ 48 kHz 스테레오(float32) · 48k 외 출력은 선형 리샘플 후 resampled=true 표기               │
│        ▼                                                                                          │
│  SessionEngine ── 30초 링 버퍼(메모리 전용, 재생 중 프레임만) ── 재생 회차(pass) · range_id           │
│        │ 250 ms 창 피크/RMS dBFS · 믹스 진단(analyze_range) · WAV 인코더 · 1024×256 PNG · 감사 로그   │
│        ▼                                                                                          │
│  127.0.0.1:<random> HTTP API (Bearer per-install token, endpoint.json 0600)                       │
│  /v1/capabilities /v1/session /v1/track /v1/midi /v1/measure /v1/analyze /v1/audio /v1/spectrogram /v1/stop │
└──────────────────────────────────────────────────────────────────────────────────────────────────┘
                                    ▲ Authorization: Bearer <token> (0600 파일)
┌───────────────────────────────┐   │
│  auditory-link-mcp (stdio)    │───┘   MCP JSON-RPC 2.0 · 툴 10개
│  Claude Desktop · Codex ·     │
│  ChatGPT 데스크탑 등           │
└───────────────────────────────┘
```

## DAW 어댑터 설정 (v0.4)

| 어댑터 | 입력 | 설정 | 라이브 브리지 |
|---|---|---|---|
| **REAPER** | `.rpp` 프로젝트 파서 | `AUDITORY_LINK_DAW_PROJECT=/path/song.rpp` 또는 `daw.json` `projectPath`/`reaperProject` | `AUDITORY_LINK_REAPER_WEB_URL` 또는 `AUDITORY_LINK_REAPER_WEB_PORT`(기본 자동 감지 시 `http://127.0.0.1:8080`) — REAPER Preferences → Control/OSC/web → Web browser interface |
| **Ableton Live** | `.als`(gzip XML) 파서 | `AUDITORY_LINK_DAW_PROJECT=/path/song.als` 또는 `daw.json` `abletonProject` | `AUDITORY_LINK_ABLETON_OSC=1`(+ `_HOST`/`_PORT`/`_REPLY_PORT`) — AbletonOSC Remote Script(기본 127.0.0.1:11000) |
| **Logic Pro** | `.logicx` 번들 plist | `AUDITORY_LINK_DAW_PROJECT=/path/Song.logicx` 또는 `daw.json` `logicProject` | 실행 중 Logic Pro(`com.apple.logic10`)의 열린 `.logicx`를 `lsof`로 자동 감지(라이브 트랜스포트 브리지는 없음) |
| **Pro Tools** | PTSL 명령/응답 매핑 | `AUDITORY_LINK_PTSL_BRIDGE=http://127.0.0.1:<port>` (`POST {command, request}` → `{response}` JSON 브리지) | 브리지 응답으로 라이브 상태 조회 |

- `AUDITORY_LINK_DAW_ADAPTER=reaper|ableton|logic|pro-tools`로 어댑터를 고정할 수 있고, 비우면 확장자·헤더 및 실행 중 브리지로 자동 감지합니다.
- `daw.json` 예: `{"projectPath": "/Users/me/Music/Song.rpp", "reaperWebPort": 8080}` — `~/Library/Application Support/AuditoryLink/daw.json`(또는 `AUDITORY_LINK_DAW_CONFIG`).
- 확인: `get_capabilities.session_adapter`의 `adapters[]`와 `connected_adapter`를 보면 어댑터별 `state`(`connected`/`not_configured`/`not_running`/`project_file_missing`/`unreachable`/`parse_error`)·`source`·`data_capabilities`를 알 수 있습니다.
- 어댑터 미연결 시 `get_session`은 기존 `Main Mix` 별칭 1개만 반환하고 `get_track_detail`/`get_midi_notes`는 `UNSUPPORTED`를 반환합니다.

## 요구 사항

- macOS 14.2 이상 (Core Audio Process Tap API)
- Xcode 15 이상 / Swift 5.9 이상
- 마이크 권한은 쓰지 않습니다. 시스템 오디오 녹음 권한(`NSAudioCaptureUsageDescription`)만 사용합니다.

## 빌드 · 설치

```bash
swift build                 # 전 타겟 디버그 빌드
swift test                  # 단위 + HTTP + MCP 통합 테스트 (XCTest)
bash scripts/make-app.sh    # dist/AuditoryLink.app (+ dist/AuditoryLink-0.7.0-macOS.zip) 생성, ad-hoc 서명
open dist/AuditoryLink.app
```

- `AuditoryLink.app` 안에 메뉴 막대 앱(`Contents/MacOS/AuditoryLink`)과 MCP 서버(`Contents/MacOS/auditory-link-mcp`)가 함께 들어 있습니다.
- 처음 실행하면 시스템 오디오 녹음 권한 창이 뜹니다. 허용하지 않으면 앱은 **대기(권한 필요)** 상태로 멈추며, 마이크로 대체하지 않습니다(FR-08).
- ad-hoc 서명이라 다른 맥에서 받은 zip은 Gatekeeper가 막을 수 있습니다: 우클릭 → 열기, 또는 `xattr -dr com.apple.quarantine dist/AuditoryLink.app`.
- 실행하면 `~/Library/Application Support/AuditoryLink/endpoint.json`(0600)에 `127.0.0.1` 포트와 이 설치 전용 토큰이 기록됩니다.

## 사용 방법 (5줄)

1. `AuditoryLink.app`을 실행하고 메뉴 막대에 아이콘이 뜨면, 권한 창에서 **허용**을 누릅니다. (권한이 막혔으면 메뉴의 **권한 확인**)
2. MCP 클라이언트 설정에 `auditory-link-mcp`를 등록합니다(아래 예시).
3. DAW에서 곡을 재생합니다. 메뉴 막대에 `연결됨 · 재생 중`, 최근 30초 레벨 미터, 버퍼 길이가 보입니다.
4. 기존 AI에게 묻습니다: “방금 마지막 8초에서 오른쪽이 작아진 구간 있어?” → 에이전트가 `get_capabilities → get_session → measure_range` 순으로 호출합니다.
5. 에이전트가 `get_audio`를 부르면 메뉴 막대에 **원음 전송 승인 창**(수신처·구간·길이·30초 만료, 거절이 기본)이 뜹니다. **한 번 허용**을 누른 뒤 에이전트가 다시 호출하면 WAV를 받습니다. 끝나면 **중지 및 지우기**를 누릅니다.

## MCP 등록

자세한 설정은 [`docs/MCP_SETUP.md`](docs/MCP_SETUP.md), 예시 파일은 `mcp/` 디렉터리에 있습니다.

**Claude Desktop** — `~/Library/Application Support/Claude/claude_desktop_config.json`

```json
{
  "mcpServers": {
    "auditory-link": {
      "command": "/Applications/AuditoryLink.app/Contents/MacOS/auditory-link-mcp",
      "env": { "AUDITORY_LINK_RECIPIENT": "claude-desktop" }
    }
  }
}
```

**Codex** — `~/.codex/config.toml`

```toml
[mcp_servers.auditory-link]
command = "/Applications/AuditoryLink.app/Contents/MacOS/auditory-link-mcp"
env = { AUDITORY_LINK_RECIPIENT = "codex" }
```

**ChatGPT 데스크탑 / 기타 MCP 클라이언트** — stdio 명령 `auditory-link-mcp`(절대경로)을 등록하면 됩니다.
`AUDITORY_LINK_ENDPOINT`로 `endpoint.json` 경로를 바꿀 수 있고, `AUDITORY_LINK_RECIPIENT`는 승인 창·감사 로그에 표시되는 수신처 별칭입니다.

## MCP 툴 (10개)

| 툴 | 입력 | 반환 |
|---|---|---|
| `get_capabilities` | — | 상태(`capturing`/`stopped`/`waiting_permission`/`error`), 수집 가능 길이, 48 kHz·2ch, 측정/원음 정책, 스펙트로그램 지원, `session_adapter{daw, daw_session_supported, rich_session_supported, active_adapter, connected_adapter, live, adapters[4], supported_data[], detail_tools[], config}`, 대기 중 승인, `client{...}`, `audio.approval_cooldown_seconds`·`audio.approval_cooldown` |
| `get_session` | `detail?: "summary"\|"full"`(기본 summary), `track_ids?: string[]` | `session_id`, `snapshot_id`, `observed_at`, `transport`, `detail`, `source`, `buffer`, `daw{adapter,daw_name,daw_version,project_name,project_path,format,tempo_bpm,time_signature,sample_rate_hz,playhead,selection,loop,markers[],master{},transport,track_count,warnings[]}`, `tracks[]`(리치 트랙: id·index·name·alias·type·muted·soloed·armed·volume_db·pan·color·input_routing·output_routing·plugin_names·plugin_count·send_count·clip_count·midi_note_count·automation_lane_count; full이면 plugins[]·sends[]·clips[]·automation[] 포함) — 어댑터 미연결 시 `daw:null`, `tracks:[Main Mix]` |
| `get_track_detail` | `track_id` \| `track_index` \| `track_name`, `include_notes?`, `note_limit?`, `clip_id?`, `start_beat?`, `end_beat?`, `max_automation_points?` | 한 트랙의 전체 `plugins[]`(제조사·포맷·바이패스·파라미터 값/범위), `sends[]`, `clips[]`, 오토메이션 레인(요약+`points[]` 커브), `include_notes=true`이면 `notes_columns`·`notes[]`(5원소 배열) |
| `get_midi_notes` | `track_id` \| `track_index` \| `track_name`, `clip_id?`, `start_beat?`, `end_beat?`, `offset?`, `limit?` | `notes:[[pitch,velocity,startBeat,durationBeats,channel],…]`, `columns`, `total_notes`, `matched_notes`, `returned`, `has_more`, `next_offset` — 박은 타임라인 기준, 채널 1부터 |
| `measure_range` | `session_id`, `duration_ms`(250~30000, 250 배수, 최대 120창) | `range_id`, `pass_id`, `time_base:"range_start"`, `window_ms:250`, `windows[{start_ms, rms_dbfs[L,R], peak_dbfs[L,R], silent}]` (완전 무음은 `null`) |
| `analyze_range` | `session_id`, `range_id` | **믹스 진단**(파생 측정, 승인 불요): `levels`(peak/rms dBFS·crest·headroom·clipped_samples·dc_offset), `dynamics`, `stereo`(phase_correlation·mono_sum_loss_db·stereo_balance_db·side_mid_ratio_db), `loudness`(BS.1770-4 `integrated_lufs`·`momentary_max_lufs`), `spectrum`(8밴드 `energy_dbfs`·`share_pct`·`centroid_hz`·`dominant_band`), `flags`, `warnings`, `summary`, `method` |
| `compare_ranges` | `session_id`, `range_id_a`(기준 A), `range_id_b`(비교 B) | A↔B 델타(`delta = B − A`): `loudness`·`levels`·`stereo`·`spectrum`(8밴드 `{a,b,delta}`·`dominant_band changed`)·**`tone_balance`**·**`loudness_guard`**(|ΔLUFS|≥1.5 LU)·**`comparison_flags`**·`flag_notes`·`flags{a,b,added,removed}`·`warnings`·`summary`·`method`. 파생 측정, 승인 불요 |
| `get_audio` | `session_id`, `range_id`, `duration_ms?`(≤8000, 기본 `min(4000, 구간)`) | **MCP `audio`**(`audio/wav`, 48 kHz 16-bit PCM 스테레오) + 메타(표본화율·채널 순서·프레임 수·sha256·approval_id). 승인 전에는 `APPROVAL_PENDING` |
| `get_spectrogram` | `session_id`, `range_id` | **MCP `image`**(`image/png`, 1024×256, 로그 주파수 30 Hz~24 kHz, −96~0 dBFS, 모노 합산). 원음이 아닌 파생 시각화라 승인 불요 |
| `stop_and_clear` | — | 수집 중지, 30초 버퍼·모든 `range_id`·대기 중 승인 삭제. 재개는 사용자가 메뉴에서 |

오류 코드: `NO_SIGNAL`, `NOT_ENOUGH_AUDIO`, `STALE_RANGE`, `POLICY_DENIED`, `APPROVAL_PENDING`, `UNSUPPORTED`, `TOO_LARGE`, `BAD_REQUEST`, `UNAUTHORIZED`, `RECIPIENT_NOT_REGISTERED`(v0.2), `INTERNAL`, (로컬) `APP_NOT_RUNNING`.

### 응답 예시 — `measure_range`

요청 `{"session_id":"s1","duration_ms":500}`

```json
{
  "version": "0.3", "request_id": "q9", "session_id": "s1", "snapshot_id": "snap-7",
  "range_id": "r42", "pass_id": "p3", "time_base": "range_start",
  "sample_rate_hz": 48000, "duration_ms": 500, "gap": false,
  "channels": ["L", "R"], "window_ms": 250,
  "windows": [
    {"start_ms": 0,   "rms_dbfs": [-18.0, -18.0], "peak_dbfs": [-15.0, -15.0], "silent": false},
    {"start_ms": 250, "rms_dbfs": [-18.0, -24.0], "peak_dbfs": [-15.0, -21.0], "silent": false}
  ]
}
```

완전 무음 창: `{"start_ms":750,"rms_dbfs":null,"peak_dbfs":null,"silent":true}`

### 응답 예시 — `get_audio` 승인 대기 → 전송

```json
// 1차 호출 (isError: true)
{"error":{"code":"APPROVAL_PENDING","message":"원음 전송에는 사용자의 1회 승인이 필요합니다. ... '한 번 허용'을 누른 뒤 30초 안에 같은 요청을 다시 보내세요.",
  "details":{"approval_id":"ap1","expires_at":"2026-12-20T14:30:05.000Z","remaining_seconds":30,"reason":"approval_required","retry_after_approval":true}}}

// 사용자가 앱 승인 창에서 '한 번 허용' → 같은 요청 재호출 (isError: false)
// content: [ {type:"text", text:"{메타 JSON}"}, {type:"audio", data:"<base64 WAV>", mimeType:"audio/wav"} ]
// 메타: format "wav_pcm_s16le", sample_rate_hz 48000, channels ["L","R"], bit_depth 16,
//       frames 24000, duration_ms 500, requested_ms 500, truncated false, wav_bytes 96044,
//       sha256 "...", approval_id "ap1", pass_id "p3", range_id "r42", time_base "range_start"
```

8초 옵션: `duration_ms: 8000` → 384,000프레임 = 1,536,044바이트 → base64 약 2.05 MB. 클라이언트 크기 제한이 있으면 기본 4초(약 1 MB base64)를 쓰세요.

### 로컬 HTTP API

앱 내부 API도 같은 토큰으로 직접 호출할 수 있습니다(모두 `Authorization: Bearer <token>`):

| 메서드 · 경로 | 본문 | 설명 |
|---|---|---|
| `GET /v1/capabilities` | — | 툴 `get_capabilities`와 동일 |
| `GET /v1/session` | — | 툴 `get_session`(summary)과 동일 |
| `POST /v1/session` | `{detail?, track_ids?}` | 리치 세션(상세/트랙 필터) |
| `POST /v1/track` | `{track_id\|track_index\|track_name, include_notes?, note_limit?, clip_id?, start_beat?, end_beat?, max_automation_points?}` | 트랙 상세(플러그인·파라미터·센드·클립·오토메이션·MIDI 노트) |
| `POST /v1/midi` | `{track_id\|track_index\|track_name, clip_id?, start_beat?, end_beat?, offset?, limit?}` | MIDI 노트 배열·페이징 |
| `POST /v1/measure` | `{session_id, duration_ms}` | 측정 + `range_id` 발급 |
| `POST /v1/analyze` | `{session_id, range_id}` | 믹스 진단(레벨·스테레오·LUFS·8밴드 스펙트럼·플래그, 승인 불요) |
| `POST /v1/audio` | `{session_id, range_id, duration_ms?}` | 승인된 원음 WAV JSON(base64 포함) |
| `POST /v1/spectrogram` | `{session_id, range_id}` | 스펙트로그램 PNG JSON(base64 포함) |
| `POST /v1/stop` | `{}` | 중지 및 지우기 |
| `POST /v1/consent/respond` | `{approval_id, decision:"allow"\|"deny"}` | **앱 내부 전용**: 헤더 `X-AuditoryLink-Consent-Key`(메모리에만 존재) 필요. 테스트 모드에서만 `endpoint.json`에 키가 노출됨 |

모든 응답에 `version:"0.7"`과 `request_id`(요청 헤더 `X-AuditoryLink-Request-Id`를 그대로 echo, 없으면 생성)가 들어갑니다. 수신처 별칭은 `X-AuditoryLink-Recipient` 헤더로 전달하며, `range_id`는 만든 수신처만 쓸 수 있습니다.

## 보안 모델 (v0.4에서 지키는 것)

- **로컬 전용**: 서버는 `127.0.0.1` 임의 포트에만 바인딩, Host 헤더 가드(DNS 리바인딩 차단).
- **per-install 토큰**: 첫 실행 때 32바이트 난수 토큰 생성 → `~/Library/Application Support/AuditoryLink/endpoint.json` **0600**(디렉터리 0700). 토큰이 없거나 틀리면 401이며 세션 존재 여부조차 노출하지 않습니다.
- **원음은 매회 1회 승인**(SEC-03): 승인 창은 한 번에 1개, 30초 TTL, **거절이 기본**(Enter=거절), 승인은 정확히 한 번의 전송에만 유효. 거절된 같은 요청은 다시 창을 띄우지 않고 `POLICY_DENIED`. 승인 직전과 전송 직전에 구간·권한을 재검증. '원음 전송 차단(측정만)' 토글 시 `POLICY_DENIED`.
- **메모리 전용**(SEC-04): 오디오는 30초 링 버퍼(11.5 MB)에만 존재. 파일·서버·공개 URL 없음. `중지 및 지우기` 또는 정지 60초 후 폐기.
- **최소 수집 + 로컬 DAW 데이터(v0.4)**: 오디오는 48 kHz 스테레오 출력만. DAW 어댑터가 미연결이면 트랙은 별칭 규칙(`Audio 1`, `MIDI 2`, `Vocal 1`, `Main Mix` …)으로만 표현합니다. 어댑터가 연결되면(사용자가 지정한 `.rpp`/`.als`/`.logicx` 또는 로컬 브리지) 트랙 이름·프로젝트 경로·플러그인·클립·MIDI 노트 같은 프로젝트 메타데이터를 **127.0.0.1 Bearer 토큰 인증을 통과한 로컬 클라이언트에만, 읽기 전용으로** 제공합니다. DAW 상태를 변경하는 명령은 보내지 않으며 외부 네트워크 연결은 없습니다. 상세 툴 감사 로그에는 도구명·수신처·결과만 남고 노트·경로 내용은 남기지 않습니다.
- **감사 로그**(SEC-05): `audit.jsonl`(0600)에 시각·이벤트·수신처 별칭·요청 ID·도구명·길이·결과·사유·오류 코드만 7일 보관. 원음·측정값·메시지·파일명은 기록하지 않음.
- **세션 무결성**: 재생 회차(pass)가 바뀌거나 정지·권한 변경 시 이전 `range_id`는 모두 `STALE_RANGE`. 30초 버퍼에서 밀려난 구간도 `STALE_RANGE`. 다른 수신처의 `range_id` 재사용 불가.
- **마이크 대체 금지**: 탭을 만들 수 없으면 마이크로 자동 전환하지 않고 비활성 상태를 표시합니다.
- **수신처 레지스트리(v0.2·v0.3)**: `recipients.json`(0600 디렉터리) 또는 `AUDITORY_LINK_RECIPIENTS`로 별칭 목록을 두고 `require_registered: true`면 미등록 별칭을 403 `RECIPIENT_NOT_REGISTERED`로 거절합니다. 별칭은 대소문자를 무시하고, 설정 파일이 깨져 있으면 fail-closed로 전부 거절하며 `client.config_error`를 노출합니다. 토큰은 여전히 설치 단위 1개입니다.
- **재프롬프트 쿨다운(v0.3)**: 승인 만료·거절 후 60초간 같은 수신처·세션의 원음 재요청은 승인 창 없이 `POLICY_DENIED(approval_cooldown)`로 거절합니다.

## 알려진 한계 (v0.4)

- **DAW 라이브 검증 범위**: v0.4 어댑터는 실제 포맷 픽스처(`.rpp`/`.als` gzip/`.logicx` plist)와 가짜 전송 계층으로 검증했습니다. 실제 REAPER·Ableton Live·Logic Pro·Pro Tools 세션에 붙여 실기 검증은 하지 않았습니다. 설정이 없으면 여전히 `Main Mix` 별칭 1개이며 재생 상태는 오디오 신호 기반 추정입니다.
- **Logic Pro**: `.logicx` 바이너리 `ProjectData`는 Apple 비공개 포맷이라 일부만 읽습니다(v0.7 트랙 이름·믹서 스트립·키, v0.8 타임라인 마커·템포 이벤트, v0.9 박자표 변화·트랙별 노트 활동·마커 구간 활성 트랙). 플러그인·클립·오디오 리전(gRuA)·노트 상세(음고·길이·벨로시티)·오토메이션·플레이헤드는 아직 파싱하지 않습니다. plist 메타데이터(템포·박자표·샘플레이트·트랙 수·Logic 버전)와 `DisplayState.plist`의 트랙
- **Pro Tools PTSL**: PTSL은 gRPC/protobuf이며 Swift gRPC 런타임을 번들하지 않습니다. 사용자가 로컬 JSON 브리지(`POST {command, request}` → `{response}`)를 띄워 `AUDITORY_LINK_PTSL_BRIDGE`로 지정해야 하며, 브리지가 없으면 진단 정보만 반환합니다. 템포·박자표·플러그인·클립·MIDI는 매핑 범위 밖입니다.
- **REAPER**: MIDI 노트 박 환산은 프로젝트 단일 템포 기준(템포 맵·`IGNTEMPO` 무시)입니다. VST/AU 바이너리 상태의 내부 파라미터는 해석하지 않고 `PARMENV`·JS 슬라이더만 파라미터 목록에 넣습니다. Web Remote만 연결하면 플러그인·클립·MIDI 없이 라이브 트랜스포트·트랙 상태만 제공합니다. `MARKER` 리전은 시작·끝 두 줄을 짝지어 하나로 합칩니다.
- **Ableton**: `.als`에는 프로젝트 샘플레이트가 없어 `sample_rate_hz`가 null입니다. AbletonOSC는 별도 Remote Script 설치와 `AUDITORY_LINK_ABLETON_OSC=1` 설정이 필요하며, 라이브만 연결하면 플러그인·클립·MIDI·오토메이션·로케이터가 없습니다. 세션 클립 노트는 클립 내 상대 박입니다.
- **CI 아티팩트 이름**: `.github/workflows/ci.yml`의 업로드 아티팩트 경로는 아직 `AuditoryLink-0.3.0-macOS.zip`으로 고정되어 있습니다(이 워크스페이스의 GitHub App 토큰에 `workflows` 권한이 없어 워크플로 파일을 수정할 수 없음). `scripts/make-app.sh`는 GitHub Actions에서만 호환용으로 같은 zip을 `AuditoryLink-0.3.0-macOS.zip`으로도 복사합니다. `workflows` 권한이 있는 계정에서 0.4.0으로 한 줄 바꾸면 정리됩니다.
- **서명/공증 없음**: ad-hoc 서명만 되어 있어 Developer ID·notarization·DMG 설치 프로그램이 없습니다.
- **리샘플**: 출력 장치가 48 kHz가 아니면 선형 보간 리샘플(품질 제한)을 쓰고 `resampled:true`로 표시합니다. float32가 아닌 탭 형식은 UNSUPPORTED로 비활성화됩니다.
- **수신처 토큰 분리 없음**: 토큰은 설치 단위 1개이며, 수신처 구분은 헤더 별칭 기준입니다(수신처별 토큰·등록 UI는 v0.2).
- **App Sandbox 미적용**, Core Audio 콜백에서 배열 할당(실시간 오디오 스레드 최적화는 v0.2).
- **스펙트로그램은 원음 승인 없이 제공**(파생 시각화, 모노 합산 0.5L+0.5R). 민감 정책에서는 별도 차단이 필요할 수 있습니다.
- **Live 검증 범위**: 단위·HTTP·MCP 통합 테스트와 합성 WAV 헤드리스 E2E로 CI에서 검증합니다. **v0.5 실기(2026-12-21, MacBook Air macOS 27.2.1, CRD 원격)**: Core Audio 시스템 출력 캡처(`capturing`, 48 kHz, 리샘플 없음) → `measure_range` 이론값 일치(peak [0.0, −6.02] dBFS, RMS [−3.0, −9.0] dBFS) → `get_spectrogram` PNG 1024×256 → 승인 창 표시 → 원격에서 「한 번 허용」 클릭 → `get_audio` 200 OK WAV 192,044 B·48,000 frames·`sha256_match:true` → Logic 어댑터로 실제 `Nacre.logicx`(Logic Pro 13.0.1, 76 BPM·4/4·48 kHz·8트랙) 파싱 확인. REAPER·Ableton·Pro Tools는 맥에 미설치라 라이브 연결 미검증(픽스처·가짜 전송 검증). 상세 [`docs/VERIFICATION.md`](docs/VERIFICATION.md) §6.1.
- **v0.4 DAW 라이브 검증 없음**: 어댑터는 실제 포맷 픽스처·가짜 브리지로만 검증했고 실제 REAPER/Ableton/Pro Tools 세션에 연결한 실기 검증은 다음 단계입니다(Logic은 v0.5 실기 확인).

## 테스트 · CI (2026-12-21 — v0.6)

- CI: `.github/workflows/ci.yml`, **macos-15** (macOS 15.8.3 · Swift 6.1.2 · Xcode 16.4). v0.6 온보딩 커밋 검증 run: [Actions run 50765059931](https://github.com/WONHEEJANG/auditory-link/actions/runs/50765059931) — **success**: `swift test` **144개 0 실패** → `scripts/make-app.sh`(0.6.0) → `scripts/ci-selftest.sh`(SELFTEST OK, 9개 툴 + `analyze_range`) → `scripts/bench-selftest.sh`(p50 5.18 / p95 8.04 ms) → 아티팩트 업로드. 직전 run 50764535044(`326fe68`)은 141개 0 실패·벤치 p50 4.06/p95 7.57 ms. v0.5 main run: [50700232569](https://github.com/WONHEEJANG/auditory-link/actions/runs/50700232569)(130개 0 실패, p95 4.28 ms). 상세 [`docs/VERIFICATION.md`](docs/VERIFICATION.md) §6·§7.
- `swift test` — **144개 XCTest**: v0.1~v0.5 130개 + v0.6 14개 — `MixAnalyzerTests` 10(레벨·크레스트·스테레오·역상·다이나믹스·BS.1770 LUFS 기준점·게이팅·짧은 구간 null·밴드/센트로이드·클리핑/DC/무음 플래그), `ServerTests.testAnalyzeRangeEndpointValidationAndPayload` 1(200 페이로드·감사 메타·400/410·수신처 불일치·measure_only 허용), `MCPConfigSnippetsTests` 3.
- 헤드리스 E2E(`ci-selftest.sh` + `ci_driver.py`): 실제 `AuditoryLink` 바이너리 + 실제 `auditory-link-mcp` stdio가 `scripts/fixtures/selftest_project.rpp`를 파서 읽어 **9개 툴** 전체 흐름 — `get_capabilities`(reaper 연결·analysis 능력)·`get_session`(summary/full+track_ids)·`get_track_detail`·`get_midi_notes`(페이징/필터) → `measure_range` → **`analyze_range` 값 검증**(peak [0.00, −6.02], overall RMS −5.05, crest 5.05, 상관 1.000, 모노 손실 −0.46, 밸런스 6.02, 사이드/미드 −9.54, LUFS −2.03, centroid 1000.0 Hz, mid share 100.00%, flags, 저장 요약, BAD_REQUEST) → `APPROVAL_PENDING` → 허용 → WAV → 재요청 → 거절 `POLICY_DENIED` → 스펙트로그램 PNG → 9000 ms `TOO_LARGE` → `stop_and_clear` 후 `NO_SIGNAL`/`STALE_RANGE`.
- **QA-07 벤치**(`bench-selftest.sh`): 헤드리스 합성 입력에서 8초 `measure_range` 100회 — CI 실측 **p50 5.18 ms · p95 8.04 ms** (오류 0, 기준 p95 ≤ 500 ms).
- 검증 현황표(QA-01~07, 실기 검증 §6.1, v0.6 §7): [`docs/VERIFICATION.md`](docs/VERIFICATION.md)

```bash
# 로컬에서 같은 헤드리스 E2E·벤치 실행 (macOS)
bash scripts/ci-selftest.sh
bash scripts/bench-selftest.sh
```

## 디렉터리

```
Sources/AuditoryLinkCore/   라이브러리: RingBuffer · Analyzer · MixAnalyzer · WAVCodec · Spectrogram · SessionEngine · Policy · RecipientRegistry · AuditLog · Endpoint · LocalHTTPServer · AuditoryLinkServer · MCPEngine · DAWSession · DAWModels · DAWReaper · DAWAbleton · DAWLogic · DAWPTSL · DAWTransports · DAWManager
Sources/AuditoryLinkApp/    메뉴 막대 앱(SwiftUI MenuBarExtra) · CoreAudioTapEngine · ConsentWindow · SyntheticFeeder · HeadlessRunner
Sources/auditory-link-mcp/  stdio MCP 서버 실행 파일
Tests/AuditoryLinkCoreTests/ XCTest 단위·통합 테스트
scripts/                    make-app.sh · ci-selftest.sh · ci_driver.py · bench-selftest.sh · bench_measure.py · fixtures/selftest_project.rpp
docs/                       PRD-v1.1.md · MCP_SETUP.md · VERIFICATION.md
mcp/                        Claude Desktop · Codex 설정 예시
```

## 로드맵

- **v0.5 (완료·릴리스 v0.5.0)**: REAPER 템포 맵, Ableton `.als` 추가 필드, Logic 미디어/SMF 요약, 메뉴막대 수신처 편집, 맥북 실기 검증(승인→WAV·스펙트로그램·Logic 실프로젝트).
- **v0.6 (이번 사이클)**: `analyze_range` 믹스 진단(레벨·스테레오·BS.1770 LUFS·8밴드 스펙트럼·플래그).
- **다음 후보**: 메뉴막대 온보딩(원클릭 MCP 설정 복사·자가 진단), 실제 REAPER/Ableton/Pro Tools 세션 라이브 검증, Logic `ProjectData` 부분 파싱, Developer ID 서명 + 공증 DMG, 미터 플러그인(Auditory Cortex 3층), 팀 정책 배포·감사 내보내기, Windows(WASAPI loopback).

## English summary

Auditory Link is a macOS 14.2+ menu bar app plus a local stdio MCP server. It taps system audio output with Core Audio process taps (never the microphone), keeps only the last 30 s of 48 kHz stereo audio in memory, and exposes **nine MCP tools** to existing AI agents: `get_capabilities`, `get_session` (summary/full + track_ids), `get_track_detail`, `get_midi_notes`, `measure_range` (250 ms peak/RMS dBFS windows with `range_id`), `analyze_range` (v0.6 derived mix diagnostics, no approval: sample peak/RMS/crest/headroom/clipping/DC offset, 250 ms dynamics range, stereo phase correlation, mono-sum loss, L/R balance, side/mid ratio, ITU-R BS.1770-4 integrated and momentary LUFS, 8-band spectral balance with centroid and dominant band, and deterministic flags), `get_audio` (48 kHz 16-bit PCM WAV as MCP `audio`, one-time user approval required for every transfer, 30 s TTL, default deny, 4 s default / 8 s max, 60 s re-prompt cooldown), `get_spectrogram` (1024×256 log-frequency PNG as MCP `image`, derived visualisation without approval), and `stop_and_clear`. **v0.4** adds a rich read-only DAW session model (tempo, time signature, sample rate, playhead, selection, loop, markers/regions/locators, master bus volume/peak/plugin chain, tracks with id/index/name/type/mute/solo/arm/volume dB/pan/color/routing, insert FX chains with parameters, sends, clips, automation lanes and MIDI notes as `[pitch, velocity, startBeat, durationBeats, channel]`) with real adapters: REAPER `.rpp` full parser + Web Remote HTTP live state, Ableton `.als` (gzip XML) parser + AbletonOSC UDP client, Logic Pro `.logicx` bundle plists + running-process/open-project detection, Pro Tools PTSL command/response mapping with a local JSON bridge and diagnostics, plus an auto-detection manager configured by `AUDITORY_LINK_DAW_*` env vars or `daw.json`. Without a connected adapter, `get_session` keeps the legacy alias-only `Main Mix` fallback. The loopback HTTP API is protected by a per-install bearer token stored in a 0600 `endpoint.json`; ranges are bound to recipient, session and playback pass; audit logs keep only metadata for 7 days (never notes, paths or audio). Raw audio still requires one-time user approval per transfer. v0.2 added a recipient registry with optional default-deny (403 `RECIPIENT_NOT_REGISTERED`), state-reflecting menu bar icon, richer consent window, and the QA-07 latency benchmark; v0.3 fixed consent-window input reliability and added the 60 s cooldown, case-insensitive aliases, fail-closed recipient config and audit-log size cap. Real DAW sessions were not live-tested in v0.4 — verification uses real-format `.rpp`/gzip `.als`/`.logicx` plist fixtures, fake HTTP/UDP/PTSL transports, and a headless synthetic-WAV end-to-end self-test that CI runs on macOS. v0.5/v0.6 were live-verified on a MacBook Air (macOS 27.2.1): Core Audio system-output capture, `measure_range`, `get_spectrogram`, one-time approval → `get_audio` WAV (sha256 match), and Logic Pro 13.0.1 `.logicx` parsing.

Build: `swift build && swift test && bash scripts/make-app.sh`. License: MIT.
