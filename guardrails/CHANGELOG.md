# Changelog

형식: [Keep a Changelog](https://keepachangelog.com/ko/1.1.0/) · 버전: [SemVer](https://semver.org/lang/ko/)

## [Unreleased]

## [0.3.2] - 2026-12-03

### Changed
- `codex/AGENTS.md` — 상시 로드 규칙 블록을 간결한 영어 명령문으로 전환 (Language Decoupling, Codex 매 세션 입력 토큰 절감)

### Fixed
- `protect_branches.py`: 복합 명령(`checkout -b X && commit` 등) 순회 시 매 판정이 실시간 `current_branch()`만 참조해 `git checkout -b feat && git commit`이 main 컨텍스트로 오탐 차단되던 버그 수정. `split_simple_commands` 순회에 effective cwd(-C 오버라이드 or 기본)별 브랜치 컨텍스트를 추가 — `checkout -b/-B`·`switch -c/-C <br>`는 컨텍스트를 그 이름으로, 그 외 checkout/switch는 단일 위치인자가 보호/ask 패턴에 매치할 때만 컨텍스트로 반영(매치 안 하면 무효화→라이브 폴백, pathspec `checkout README.md` false-negative 방지). push 판정(refspec 기반)은 불변 (F3)
- `post_agent_git_audit.py`: upstream 부재 시 `ahead=0`으로 뭉개 "미푸시 0건"으로 오표기하던 버그 수정. `current_state()`에서 upstream 없으면 `ahead=None` 유지, 비교식(`ahead_increased`)은 None→0 정규화를 비교 직전에만 적용해 TypeError 없이 안전 비교. `emit()`은 unpushed가 None이면 "미푸시 N건" 대신 "(upstream 없음)"과 `git log --oneline -N` 힌트를 출력 (F6)

## [0.2.0] - 2026-07-21

효과성 리뷰(effectiveness-review.md §2)에서 확정된 결함 3건 수정.

### Changed
- `protect_branches.py`: 하드 차단(exit 2) 기본 목록을 `master, main`만으로 축소. `develop, release/*`는 ask 목록으로 분리 — 매치 시 exit 2 대신 `hookSpecificOutput.permissionDecision="ask"` JSON을 stdout에 출력하고 exit 0 (사용자 1클릭 확인). 신규 env 오버라이드 `GUARDRAILS_ASK_BRANCHES` (기본값 `develop,release/*`) 추가. 하드 차단이 ask보다 우선. 이 사용자의 stg 배포(`release/*` push, 실측 48건/5.5개월)가 매번 하드 차단되던 문제를 해결 (D4)
- `git-hooks/pre-commit`·`pre-push`: git 훅은 ask 응답을 받을 수 없어(exit 1=하드 차단 확정) 기본 보호 목록을 `master, main`으로 축소. develop/release/*는 Claude 훅 쪽 ask 흐름에 맡긴다 (D4)
- `post_agent_git_audit.py` 재작성: 상태 기반("미푸시 커밋 존재 시 매번 발화") 조건을 행위 기반("디스패치 시점 대비 HEAD 변경 또는 ahead 증가 시에만 발화")으로 교체. 출력 형식을 plain stdout에서 `hookSpecificOutput.additionalContext` JSON으로 변경 — SubagentStop에서 plain stdout은 debug log로만 소진되어 모델에 노출되지 않았던 문제 수정 (D2)

### Added
- `record_agent_baseline.py` (PreToolUse matcher `Agent`) — 서브에이전트 디스패치 시점의 `{head, ahead}` 기준선을 세션·cwd별 상태 파일에 기록 (최초 1회만, 이후 갱신 없음). `post_agent_git_audit.py`의 행위 기반 판단에 필요한 기준선 제공 (D2)

### Fixed
- `protect_branches.py`: `PUSH_OPTS_WITH_VALUE`에서 `--force-with-lease`를 제거. bare 형태(`git push --force-with-lease origin feature:main`)에서 이 옵션을 "값 동반" 취급해 다음 토큰(remote)을 값으로 오인 → refspec 파싱이 붕괴해 보호 브랜치 push가 exit 0으로 통과하던 재현된 버그 수정 (D3)

## [0.1.0] - 2026-07-20

### Added
- `protect_branches.py` — 보호 브랜치(master/main/develop/release/*) commit/push 차단 훅. shlex 토큰화 파싱(따옴표 안 텍스트 오탐 방지), refspec(`HEAD:main`, `+main`, `refs/heads/*`)·`--all`/`--mirror`·`git -C <path>` 처리, 태그 push 허용, `GUARDRAILS_PROTECTED_BRANCHES` 오버라이드
- `block_secrets.py` — 시크릿 프리픽스 6종 파일 저장 차단 훅 (placeholder 판정은 매치 문자열 자체에만 적용)
- `post_agent_git_audit.py` — 서브에이전트 종료 후 git 사후 감사 (정보 제공형)
- `git-hooks/pre-commit`·`pre-push` + `install-git-hooks.sh` — 에이전트 무관(Claude/Codex/사람) git 레벨 강제층. 로컬 훅 체이닝, `GUARDRAILS_SKIP=1` 우회
- `codex/install.sh` — git-hooks 설치 + 글로벌 AGENTS.md 규칙 managed block 병합 (멱등)
- 테스트 스위트 35케이스 (`tests/run-tests.sh`) — 적대적 리뷰 발견 G1~G5 회귀 케이스 포함
