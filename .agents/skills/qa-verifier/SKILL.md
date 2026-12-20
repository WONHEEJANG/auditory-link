---
name: qa-verifier
description: Use before calling an Auditory Link change done — check DONE.md gates, CI run status, XCTest/E2E/bench outputs, release assets and docs accuracy.
---
# QA Verifier
1. `DONE.md` 각 항목을 실제 증거와 대조한다(추정·부분 통과는 통과 아님).
2. CI 최신 run의 `swift build`·`swift test` 개수·`ci-selftest.sh`·`bench-selftest.sh` 결과를 확인한다.
3. 릴리스 태그·자산 sha256·크기·버전 문자열(앱/MCP)이 맞는지 확인한다.
4. 미검증 항목(실기 승인 클릭 등)을 숨기지 말고 `docs/VERIFICATION.md`에 남긴다.
5. 통과한 항목·미검증·알려진 한계·다음 후보를 `PROGRESS.md`와 최종 보고에 적는다.
