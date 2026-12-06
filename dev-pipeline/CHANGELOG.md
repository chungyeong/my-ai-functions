# Changelog

형식: [Keep a Changelog](https://keepachangelog.com/ko/1.1.0/) · 버전: [SemVer](https://semver.org/lang/ko/)

## [Unreleased]

## [4.2.2] - 2026-12-03

### Changed
- 공통 `hooks/constitution.md`·`codex/AGENTS.md`의 언어·도구·테스트 2줄을 더 간결하게 압축(2,034B → 1,883B)하고 README 치트시트의 Claude 플러그인 명령 이름을 `/dev-pipeline:cp`·`/dev-pipeline:adv-review`로 정정

## [4.2.1] - 2026-12-03

### Changed
- 공통 `hooks/constitution.md`·`codex/AGENTS.md`(및 Antigravity `always_on` 규칙)에 **언어 분리(영어 추론/간결 한국어 출력)·1~2파일 직접 읽기 우선·테스트 범위/형태 규율**(pass-through CRUD·getter/setter·프레임워크 기본 동작·private 호출 횟수 검증 금지, 3건+ 파라미터화) 2줄 복구
- `PARITY.md`의 추론 effort 표기를 실제 핀(`high`)에 맞게 정리

## [4.2.0] - 2026-12-03

- `/cp`는 스테이징된 스냅샷을 검증하고, `/adv-review`는 기준 ref를 지정해도 로컬 수정과 새 파일을 포함한다. Codex는 활성 override에 설치하고, Antigravity는 정책 교체 실패 시 스킬 교체를 되돌린다.
- 구현 담당자와 커밋 준비 절차가 같은 입력으로 이미 통과한 검사 결과를 재사용한다. 테스트 무결성 에이전트의 호출 조건을 공통 정책과 일치시켰다.
- 표시 문구 등 동작을 보존하는 작업은 diff 확인으로 끝낸다. 일반 변경은 기존 관련 테스트나 직접 확인을 우선하고, H는 실제로 바뀌는 위험 경계에만 적용한다.
- Claude Code·Codex CLI·Antigravity App/CLI/IDE에서 공통 L/M/H 정책과 H 스킬을 적용한다. Antigravity 전역 설치기를 추가하고, Codex 재설치 시 이전 전역 관리 블록을 함께 교체한다.
- H 검증은 영향 범위 테스트를 기본으로 하고 테스트 무결성 리뷰를 조건부로 실행한다. 파일 또는 인라인 스펙을 동일한 리뷰 입력으로 사용한다.

## [4.1.0] - 2026-12-03

### Changed
- **Language Decoupling + 직접 읽기 우선 규칙** — `hooks/constitution.md`·`codex/AGENTS.md`에 영어 내부 추론/한국어 간결 출력 규칙과 1~2파일 직접 `Read`/`Grep`/`Glob` 우선(서브에이전트 중복 호출 차단) 규칙 추가
- **역할 핀 최적화** — 기계적 대조 역할인 `conformance-reviewer`를 `opus·high` → `sonnet·high`로, `adversarial-reviewer`·`test-integrity-reviewer`·`plan-auditor`를 `opus·xhigh` → `opus·high`로 조정
- **스킬·커맨드 영어 지침 전환** — `dev-pipeline/SKILL.md` 내 잔여 한국어 블록, `bulk-scan`·`derive-from-source` 스킬, `/adv-review`·`/cp` 커맨드(Claude/Codex 미러)를 간결한 영어 명령문으로 전환(한국어 출력 템플릿·트리거 유지). 에이전트 본문에서 장황한 측정 배경 산문 제거
- **테스트 범위·형태 규율 추가** — `constitution.md`·`codex/AGENTS.md`·`implementer`·`dev-pipeline/SKILL.md`에 핵심 비즈니스 로직/예외/우회 집중, pass-through CRUD·getter/setter·프레임워크 기본 동작 제외, 3건 이상 유사 케이스 파라미터화 통합, 내부 구현·private 호출 횟수 검증 금지 규칙 반영
- **서브에이전트 조건부화 & 리뷰어 탐색 제한** — H티어 Phase 2·3·6 단일 모듈(≤3파일)은 메인 세션 직접 수행(2개+ disjoint 병렬만 `implementer` 위임), Phase 1.5 단일 태스크/≤3파일 스킵, M티어 소규모(≤~50줄·단순 로직) 자체 diff 검증, Phase 4 테스트 미변경 시 `test-integrity-reviewer` 스킵, 리뷰어·감사 4종에 diff-우선 탐색 제한 추가
- **과잉 게이트·오탐 연쇄 차단** — bypass 테스트를 우회 표면이 실재하는 기준(파싱·매칭·검증·권한·동시성·상태 경계·금액/스키마)으로 한정해 `test-integrity-reviewer`의 단순 기준 HIGH 오탐 제거, H 트리거를 `breaking public interface`·`new runtime dependency`로 정밀화, `plan-auditor`·Phase 6 Round 2 재리뷰를 비자명/분쟁/멀티파일로 한정, `test-integrity-reviewer` 변이 실험 상한 3~5건, `/adv-review` 기본 1종(`--full`·비자명 테스트 시 2종), 소규모 H 작업(≤3파일) 인라인 mini-spec 허용, `derive-from-source` 소규모 단일 문서는 직접 앵커 대조

## [4.0.0] - 2026-11-22

세션 모델이 강해진 것에 맞춰 지시와 절차를 줄였다. 설계와 근거: `specs/2026-11-22-v4-redesign-sdd.md`, `docs/analysis/2026-11-usage-census.md`.

### Changed
- **헌법 축소** — 주입 헌법을 법칙·티어·리뷰 규칙만 남겨 10,222바이트에서 2,107바이트로 줄였다. 측정 근거 문단, 역할 라우팅 표, 병렬화·컨텍스트 규율, Caveman 출력, 엔지니어링 기본값 절을 뺐다
- **등급은 작업마다 분류** — H 트리거에 닿을 때만 H. M의 "3파일 이하" 기준과 "불확실하면 높게 · 내리기 금지"를 없앴다. 불확실하면 M으로 하고 의심 지점을 보고한다. H 트리거에 닿으면 동작 보존 변경이어도 H다
- **M 절차** — 세션 모델이 테스트와 코드를 직접 쓰고 `adversarial-reviewer` 1회로 독립 검토를 받는다. 서로 겹치지 않는 파일 묶음으로 나뉘는 부분만 `implementer`에 맡긴다
- **H 리뷰** — 리뷰어 기본 2종(correctness · test-integrity). `conformance-reviewer`는 문서·개수·버전·미러를 건드렸고 그것을 덮는 기계 검사가 없을 때만, `plan-auditor`는 검증된 발견이 HIGH 이상 · 3건 이상이거나 확인도 기각도 못 한 발견이 있을 때만 실행한다
- **상한** — 작업당 계획 리뷰 2회 · 리뷰 2라운드 · 수정 2회 · 감사 1회 (이전: 계획당 3 · 2 · 3 · 항상)
- `/adv-review` — 기본 리뷰어 2종, 기본 라운드 3 → 2
- 프로젝트 문서뿐 아니라 사용자 전역 CLAUDE.md/AGENTS.md도 헌법보다 우선한다고 명시
- `tests/check-invariants.sh` — 모델·effort 대조 대상을 헌법 라우팅 표에서 README 구성 트리와 `/adv-review` 표기로 옮겼다. effort 허용값 선언과 측정 주장 대조 위치도 README로 옮겼다. 페이즈 범위 주장 검사가 소수 페이즈 1개 이상을 받는다

### Removed
- `implementer-lite`, `adversarial-reviewer-lite` 에이전트와 Codex 역할 계약 (에이전트 8개 → 6개)
- 페이즈 2.5 TEST INTEGRITY — 같은 증명을 페이즈 4의 `test-integrity-reviewer`가 독립된 맥락에서 한다
- 400줄 초과 diff의 lite 사전 선별
- "리뷰 디스패치가 구현 디스패치를 넘지 않는다" 규칙 — 도입 뒤에도 비율이 1.60배였다

### Fixed
- README의 "`implementer`는 opus(H)로 올라갔다"는 서술(실제 핀은 sonnet)을 삭제
- 이 파일에 빠져 있던 3.0.0 · 3.1.0 · 3.2.0 항목을 커밋 기록으로 복원

## [3.2.0] - 2026-10-31

### Changed
- `implementer` 핀을 opus/high → sonnet/high로 변경 — 디스패치 715회 중 247회(35%)가 이미 `model: sonnet` 오버라이드로 실행되고 있었다
- `plan-reviewer` 핀을 opus/xhigh → opus/high로 변경

## [3.1.0] - 2026-09-04

근거: `docs/analysis/2026-09-review-fanout-census.md`.

### Added
- 헌법 `## Review budget` — 계획 리뷰 3회/계획 · 리뷰 2라운드 · 수정 루프 3사이클 상한, 병렬 팬아웃 상한, 비계(검증 스크립트·계획 문서·게이트 자체)는 리뷰 대상에서 제외, 리뷰 디스패치가 구현 디스패치를 넘으면 중단
- 페이즈 7 최종 보고에 페이즈별 사용 라운드 대 상한 표기

## [3.0.0] - 2026-08-18

### Added
- 페이즈 1.5 PLAN REVIEW (`plan-reviewer`) — 구현 전 계획을 격리 리뷰어가 공격
- 페이즈 2.5 TEST INTEGRITY — 구현을 깨서 테스트가 빨개지는지 증명
- 페이즈 2 확장 — 수용 기준마다 confirm + bypass 테스트, negative 기준은 시도로 검증
- 리뷰어 3종 분리 — correctness(`adversarial-reviewer`) · `test-integrity-reviewer` · `conformance-reviewer`
- 런북 스킬 2종 — `derive-from-source`, `bulk-scan`
- 레포 불변식 검사 `tests/check-invariants.sh`

### Changed
- 페이로드 격리를 헌법의 별도 규칙으로 승격
- model과 effort를 에이전트 frontmatter에 핀 — 세션 effortLevel 상속 차단
- haiku 경로 제거 — `implementer-lite`를 sonnet 티어 M 구현자로 재정의

2.1.2는 이 저장소로 옮기기 전에 올라간 버전이라 변경 기록이 남아 있지 않다.

## [2.1.1] - 2026-07-21

### Changed
- `/cp`, `/adv-review` description에 트리거 문구 추가 — 채택률 성공 공식(plan-jira 사례)을 두 커맨드에도 적용해, 관련 요청 시 반드시 사용되도록 명시
- `/cp` 1단계 게이트 절에 digest 에이전트(token-wise) 연동 지시 추가 — gradle test 등 대량 출력 게이트를 격리 실행하고 요약만 받도록 해 로그 원문이 메인 컨텍스트에 쌓이는 것을 방지

## [2.1.0] - 2026-07-20

### Added
- `/cp` 커맨드 — 커밋 전/푸시 전 체크(repo 타입 자동 감지: gradle detekt·test·kover / golangci / tsc) → CHANGELOG 갱신 → 커밋 → 푸시를 원자화. 사용 데이터 분석 결과 최다 반복 의도("커밋 푸시" 계열 496회) 대체
- `/adv-review` 커맨드 — opus 적대적 리뷰 → 오케스트레이터 발견 검증 → 수정 루프(HIGH 0건까지, 최대 3라운드). `--codex` 시 독립 교차 리뷰(플러그인 → `codex exec` → 생략 순 폴백). 반복 타이핑되던 장문 리뷰 지시(132회) 대체
- Codex 포트: `codex/prompts/{cp,adv-review}.md` — install.sh가 `~/.codex/prompts`에 설치해 동일한 `/cp`, `/adv-review` 커맨드 제공 (PARITY 대응표 갱신)

## [2.0.0] - 2026-07-15

### Added
- Claude Code 플러그인 패키징: 셀프 마켓플레이스(`.claude-plugin/`), SessionStart 헌법 주입(`hooks/`), 스킬·에이전트 5종
- Codex CLI 포트: 글로벌 AGENTS.md 헌법(managed block), `~/.agents/skills` 스킬, 역할 계약 5종, install/uninstall 스크립트(sh + ps1)
- PARITY.md — 듀얼 타깃 동기화 규칙 및 의도된 차이 기록
- 설치 검증 단계(Codex 스킬 등록 확인) 및 멱등 재설치, 마커 손상 시 무수정 중단

### Changed
- 배포 방식: 프로젝트별 zip 해제 → 플러그인 설치(개인/팀 강제 2모드)
- 에이전트·스킬 참조를 플러그인 네임스페이스(`dev-pipeline:*`)로 통일
- 헌법의 사실 진술 현행화: 디스패치별 모델 오버라이드 금지를 정책으로 재표현, 구형 모델 핀 권고 제거, 충돌 우선순위(프로젝트 문서 우선) 명문화, 버전 스탬프 추가
- 튜닝 채널 재정의: 팀 마켓플레이스 repo 수정 + 프로젝트 문서 오버라이드

### Removed
- zip 배포 절차 및 프로젝트 루트 CLAUDE.md 직접 설치 방식 (마이그레이션 절차는 README 참조)
