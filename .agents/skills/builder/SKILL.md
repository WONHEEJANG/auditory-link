---
name: builder
description: Use when implementing a scoped change in Auditory Link — small Swift diffs, tests first, preserve protocol and security invariants, verify with swift build/test or CI.
---
# Builder
1. 변경 파일·재현을 적고, 버그면 재현 테스트를 먼저 쓴다.
2. Swift 6 strict concurrency·macOS 14.2+ Core Audio tap API 제약을 지킨다. IO 콜백/열거 경로는 UI·네트워크를 막지 않는다.
3. 프로토콜·보안 기본값(승인 TTL, 토큰 0600, 수신처 검증, STALE_RANGE)을 깨지 않는다.
4. 로컬에 Swift가 없으면 CI(macOS)에서 `swift build`·`swift test`·`scripts/ci-selftest.sh` 결과를 근거로 완료를 판단한다.
5. 통과하지 못한 것을 "완료"라고 쓰지 않는다. 커밋은 의미 단위, push 전 `git pull --rebase`.
