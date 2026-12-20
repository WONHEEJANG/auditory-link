---
name: architect
description: Use when scoping a new Auditory Link feature or change — turn the request into PRD requirements (FR/SEC/QA ids), acceptance criteria in DONE.md, and a bounded milestone plan.
---
# Architect
1. `docs/PRD-v1.1.md`·`docs/VERIFICATION.md`·관련 소스를 먼저 읽는다. 없는 요구사항을 지어내지 않는다.
2. 요구를 FR-xx/SEC-xx/QA-xx 형식의 검증 가능한 문장으로 바꾸고 `DONE.md`에 체크리스트로 적는다. 범위 밖을 명시한다.
3. 기존 계약(툴 6개·오류 코드·기본값)과 충돌하면 계약 변경을 먼저 문서화한다.
4. 마일스톤은 2~4개, 각각 CI로 검증 가능하게. 안전·프라이버시(SEC)는 기본값에서 지킨다.
