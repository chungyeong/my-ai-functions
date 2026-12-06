# Changelog

형식: [Keep a Changelog](https://keepachangelog.com/ko/1.1.0/) · 버전: [SemVer](https://semver.org/lang/ko/)

## [Unreleased]

## [0.9.1] - 2026-12-03

### Fixed
- **Codex 0.117+ 스킬 전환** — 제거된 `~/.codex/prompts` 배포를 `~/.agents/skills/{harness-evolve,verify}/SKILL.md` (`$harness-evolve`, `$verify`)로 이전하고 `codex/install.sh`에 `codex debug prompt-input` 등록 검증 추가
- **Codex `harness-evolve` Probe 대조 보강** — 수정 전 실패 재현 + 수정 후 통과 + 오탐 방지 decoy 케이스 검증을 Claude판과 동일하게 강제(수정 전 이미 통과하면 효과 미증명으로 롤백)
- **`agent-cost.py` 집계 범위 기본 제한** — `harness-evolve` 기본 실행에 `--project '*<current-repo>*' --since <YYYY-MM-DD>`를 명시해 타 프로젝트 비용 혼입 차단
- **README 플러그인 명령 표기 교정** — 실제 Claude Code 등록 이름(`/token-wise:*`, `/dev-pipeline:*`)과 Codex 스킬 이름(`$verify`, `$harness-evolve`)으로 정정

## [0.9.0] - 2026-12-03

### Added
- `/harness-evolve` 커맨드(Claude `commands/harness-evolve.md` + Codex `codex/prompts/harness-evolve.md`) — Harness²(arXiv:2610.14224)의 핵심 루프(`Harvest → Propose → Probe → Compose`)를 일상 토큰 비용 0의 오프라인·온디맨드 워크플로로 경량화. 실패 궤적 근거 필수, 결정론적 계층(설정/훅/불변식) 우선, 비대화 방지(기존 규칙 정리 병행), 픽스처 기반 저비용 Probe(작업 k회 재실행 금지), 승인 게이트 내장

## [0.8.0] - 2026-12-03

### Added
- `tools/slim-settings.py` · `/slim-context` — `env.ENABLE_TOOL_SEARCH="true"`(MCP 도구 지연 로딩) 지원 추가. 기본은 `enableArtifact:false`와 함께 적용하며 `--artifact-only`·`--tool-search-only`로 개별 선택 가능. 기존 `"true"`·`"auto"`·`"auto:<N>"` 값은 보존하고 `env`가 객체가 아니면 rc=1로 거부

### Changed
- `/token-doctor` — 최적 기준선에 `model: opusplan`(또는 `sonnet`), `effortLevel: medium`, `ENABLE_TOOL_SEARCH=true`, `CLAUDE.md` `# Core Instructions`(언어 분리·직접 읽기) 항목 반영
- 커맨드(`/slim-context`, `/token-doctor`, `/verify`, Codex `/verify`) 및 에이전트(`Explore`, `digest`) — 지침을 간결한 영어 명령문으로 전환(한국어 트리거·출력 유지). `Explore`에 1~2파일 직접 `Read`/`Grep`/`Glob` 우선 규칙 추가

### Fixed
- `statusline.sh` — 공식 statusline 스키마 키(`context_window.total_input_tokens`·`context_window_size`·`used_percentage`)를 폴백 체인 맨 앞에 추가. 토큰 수치가 없고 `used_percentage`만 있는 경우 pct를 직접 사용해 표시(`(Nk/Nk)` 세그먼트 생략, 70% 이상 경고는 동일 적용). 기존 레거시 키·강건성(파손/빈 입력 폴백)은 불변
- `nudge.py` — task-notification·시스템 알림이 UserPromptSubmit `prompt` 필드로 유입되는 경우(`<task-notification>`, `[SYSTEM NOTIFICATION`, `<system-reminder>`, `<local-command-stdout>` 마커 포함 시) 무음 exit — 알림 본문이 사용자 프롬프트로 오인되어 재주입되던 결함 수정

### Changed
- `git mv agents/Explore.md overrides/Explore.md` — 플러그인 `agents/` 자동 등록에서 제외해 유저 레벨 오버라이드(`install-explore-override.sh`)와의 이중 등록(`Explore`+`token-wise:Explore`) 해소. `install-explore-override.sh`의 원본 경로 갱신

## [0.3.0] - 2026-07-21

### Changed
- `/token-doctor` — "세션 오버헤드 1회 진단"에서 **다중 프로필 환경 최적화 점검·유지**로 승격: 프로필별(~/.claude*) 설정(모델·effort·statusLine·잔여 훅)·스킬 비대·Explore 오버라이드·CLAUDE.md 섹션·플러그인 버전·평문 시크릿 드리프트를 실측 점검. 원칙 명문화 — 효과 수치 없는 권고 금지, 승인 없는 적용 금지(--apply여도 항목별 승인), 백업 필수, 권고 0건도 정상 결과. 기준선은 repo `docs/reports/` 참조 (다른 머신에서도 동일 기준 점검 가능)

## [0.2.0] - 2026-07-21

### Added
- `hooks/scripts/nudge.py` — UserPromptSubmit 넛지 훅. "커밋해/푸시해", "확실하냐", "퇴근/handoff" 패턴 매치 시 관련 커맨드를 한 줄 제안(최대 1개, 우선순위 순), 슬래시 프롬프트·매치 없음·파싱 실패는 전부 무음 exit 0. 테스트 4케이스 추가

### Changed
- `/handoff`, `/verify`, `/token-doctor` description에 트리거 문구 추가 — 채택률 성공 공식(plan-jira 사례) 적용
- `/verify` 4단계에 digest 에이전트 연동 지시 추가 — 대량 출력 관찰은 격리 실행 후 요약만 받도록
- `Explore` 에이전트 description의 "세션의 46%" 표현을 실측치("월 ~52회·회당 ~86K 토큰")로 교정
- `digest` 에이전트 description의 "proactive 사용" 문구를 임계 기준("~2,000토큰 이상 예상 시만")으로 교체 — 소형 조회 과잉 디스패치 방지
- `plugin.json` description의 "Top10 #1·2·3·6·7·8 자동화" 주장을 "#2·3·6·8 자동화 + #1·7 가시화 보조"로 수정 — README 자인과의 모순 제거, 버전 0.2.0
- `statusline.sh`: ctx 70% 이상 세그먼트를 `ctx {pct}% ⚠→/handoff (...)`로 — 경고에 행동 지시 결합. `tests/run-tests.sh` 해당 케이스 기대값 갱신
- `README.md`: 매핑 표의 PreCompact 행을 UserPromptSubmit 넛지 훅 행으로 교체, 설치 절에 리포 루트 `install-all.sh` 언급 추가, 테스트 케이스 수 표기 갱신(13+4)

### Removed
- PreCompact 훅(`hooks/hooks.json`의 PreCompact 엔트리) 및 `hooks/compact-instructions.md` — 공식 훅 문서상 stdout 주입이 보장되지 않는 이벤트로 확인돼 no-op. UserPromptSubmit 넛지 훅으로 대체

## [0.1.0] - 2026-07-20

### Added
- `/handoff` — 세션 인수인계 블록 생성 (커밋 해시·완료·잔여·실패한 접근 → 다음 세션 첫 프롬프트). `--file`로 PROGRESS.md 기록
- `/verify` — 기획 의도 기반 런타임 검증: 행동 계약표(되어야 하는 것/안 되어야 하는 것) 도출 → 실제 표면에서 실행 관찰 → 증거 표. 정적 체크리스트·테스트 재실행은 검증으로 불인정 (사용자 피드백 반영)
- `/token-doctor` — 세션 고정 오버헤드 실측·미사용 자산 진단·정리 플랜. `--apply`는 삭제 아닌 백업 이동 + 사용자 승인 게이트
- `Explore` 에이전트 오버라이드 — 내장 Explore를 `model: haiku`로 (읽기 전용: Read/Glob/Grep). 플러그인 네임스페이스로는 오버라이드가 보장되지 않아 `install-explore-override.sh`(user 레벨 설치, 백업 포함) 제공
- `digest` 에이전트 — 대량 출력 격리 실행 후 15줄 요약+로그 경로 반환 (haiku). 삭제·덮어쓰기·상태 변경 명령 명시적 거부 목록 (리뷰 발견 S2)
- PreCompact 훅 — 압축 시 표준 보존 지시 주입 (실험적 표기) + 보장 대안인 CLAUDE.md `# Compact instructions` 스니펫 문서화
- statusline — 모델·컨텍스트%·비용·브랜치 상시 표시. 키 결손·타입 변형(문자열/숫자/배열)·0값 전부 폴백 (리뷰 발견 S1·S3 수정, 테스트 13케이스)
- Codex 포트: `/handoff`·`/verify` 프롬프트 + install.sh (에이전트·훅·statusline은 하니스 전용 — README에 의도된 차이 명시)
