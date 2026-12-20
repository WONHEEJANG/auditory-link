# DONE — Auditory Link v0.3 (3차)

- [ ] 승인 창: 첫 클릭 반응(acceptsFirstMouse 동등), 버튼 높이 ≥44pt·전체 폭, Esc/Return=거절(허용은 키로 트리거 불가), 식별자 consent-deny/consent-allow, 닫기·타임아웃=거절
- [ ] 쿨다운 60초: 만료/거절 후 같은 (recipient, sessionId)는 새 창 없이 403 POLICY_DENIED(approval_cooldown details·감사 로그), 동일 요청 user_denied 고정, 타 recipient/session 무영향, 종료 후 새 창, 승인·stop_and_clear·epoch·정책 변경 시 해제, capabilities·MCP 안내
- [ ] SEC: 별칭 대소문자 무시, recipients.json 설정 오류 시 fail-closed + client.config_error, 파일 없음은 열린 기본값; AuditLog 5MB 초과 시 7일 기준 정리·0600·손상 줄 제거·민감 필드 미기록
- [ ] 버전 ALVersion 0.3 / MCP·앱 0.3.0 / 아티팩트 AuditoryLink-0.3.0-macOS, PRD §2.2·§2.3·v0.3 변경점, VERIFICATION, README 갱신
- [ ] 맥 로컬: swift build && swift test && bash scripts/ci-selftest.sh && bash scripts/bench-selftest.sh 통과
- [ ] 의미 단위 커밋, push 전 git pull --rebase, 태그는 만들지 않음(피클 검수 후)

범위 밖:
- v0.3.0 태그·릴리스, DAW 어댑터 실연결

알려진 한계:
- 승인 창 첫 클릭은 실기(CRD 원격 클릭) 재검증이 별도로 필요함
