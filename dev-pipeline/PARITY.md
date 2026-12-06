# PARITY — 공통 정책과 배포

- 상시 정책 원본은 `hooks/constitution.md`다. Claude는 SessionStart에서 로드하고, Codex는 관리 마커 안에 동일한 본문을 넣는다. Antigravity는 설치기가 원본을 읽어 `always_on` 규칙으로 설치한다.
- H 스킬 원본은 `skills/dev-pipeline/SKILL.md`다. Codex 복사본은 원본과 일치해야 한다. Antigravity는 원본을 직접 복사한다. `bash tests/check-invariants.sh`가 실제 설치 결과와 복사본을 검증한다.
- 도구별 실행 방식은 Claude와 Codex의 H 스킬 옆 `runtime.md`에 둔다. Antigravity는 네이티브 서브에이전트 기능을 사용할 수 있는 경우 공통 스킬 본문의 입력·범위 규칙으로 실행한다.
- 버전은 Claude `plugin.json`, 정책 헤더, Codex 관리 마커를 함께 올린다. 아래 대응표의 기존 런북·명령·역할 계약은 Claude와 Codex에서 관리한다.

## 대응표

| 방법론 항목 | Claude Code | Codex |
|---|---|---|
| 헌법 (법칙·티어·리뷰 규칙) | `hooks/constitution.md` | `codex/AGENTS.md` |
| H 파이프라인 (페이즈 0–7 + 1.5 계획리뷰) | `skills/dev-pipeline/SKILL.md` | `codex/skills/dev-pipeline/SKILL.md` |
| implementer 계약 | `agents/implementer.md` | `codex/skills/dev-pipeline/roles/implementer.md` |
| adversarial-reviewer 계약 | `agents/adversarial-reviewer.md` | `codex/skills/dev-pipeline/roles/adversarial-reviewer.md` |
| test-integrity-reviewer 계약 (테스트가 실패할 수 있는지 증명) | `agents/test-integrity-reviewer.md` | `codex/skills/dev-pipeline/roles/test-integrity-reviewer.md` |
| conformance-reviewer 계약 (명시된 사실 기계 대조) | `agents/conformance-reviewer.md` | `codex/skills/dev-pipeline/roles/conformance-reviewer.md` |
| plan-reviewer 계약 (구현 전 계획 공격) | `agents/plan-reviewer.md` | `codex/skills/dev-pipeline/roles/plan-reviewer.md` |
| plan-auditor 계약 | `agents/plan-auditor.md` | `codex/skills/dev-pipeline/roles/plan-auditor.md` |
| derive-from-source 런북 | `skills/derive-from-source/SKILL.md` | `codex/skills/derive-from-source/SKILL.md` |
| bulk-scan 런북 | `skills/bulk-scan/SKILL.md` | `codex/skills/bulk-scan/SKILL.md` |
| /cp 커밋·푸시 게이트 | `commands/cp.md` | `codex/prompts/cp.md` |
| /adv-review 리뷰 루프 | `commands/adv-review.md` | `codex/prompts/adv-review.md` |

## 의도된 Claude·Codex 연결 방식 차이

| 항목 | Claude Code | Codex | 근거 |
|---|---|---|---|
| 헌법 전달 | SessionStart hook 주입 (매 세션) | 글로벌 AGENTS.md 병합 (managed block) | 각 타깃의 네이티브 상시 로드 메커니즘 |
| 헌법의 서브에이전트 도달 | 도달 안 함 (SubagentStart는 JSON 필수라 미채택 — 에이전트 정의가 핵심 법칙을 자체 내장, payload 자기완결 원칙이 원래 전제) | AGENTS.md가 서브에이전트에 로드되는지는 Codex 문서상 미보장 — 역할 계약 파일이 동일 역할 수행 | 방법론 자체가 "서브에이전트는 payload만 본다"를 전제 |
| 모델 라우팅 | 에이전트 variant의 frontmatter model 핀 (sonnet/opus — 3.0.0에서 haiku 제거) | 사용자·프로젝트에서 설정한 에이전트가 있으면 해당 설정 사용 | 배포 스킬의 역할 파일은 모델을 지정하지 않는다 |
| 추론 effort | frontmatter `effort:` 핀 (high) — 세션 effortLevel 상속 차단 | 사용자·프로젝트 에이전트 설정에 따름 | 공통 정책에서 effort를 지정하지 않는다 |
| 리뷰 격리의 무게 | 서브에이전트 = 기본 격리 + 모델·effort 핀 | 별도 리뷰 컨텍스트에 역할 계약과 페이로드 전달 | 두 타깃의 페이로드 범위는 공통 스킬을 따른다 |
| 병렬 상한 | 하니스 관리 | `agents.max_threads` (기본 6) 이하 청킹 | Codex 스레드 제한 |
| 리뷰어 하드 격리 | 서브에이전트 = 기본 격리 | 기본: 인-세션 서브에이전트 + payload 최소화 · 옵션: 별도 터미널 `codex exec` | Codex 세션 내 exec는 샌드박스/승인 필요 |
| 임시 파일 경로 | `.claude/tmp/` | `.codex/tmp/` | 타깃 관례 |
| 커맨드 전달 | 플러그인 `commands/*.md` (자동 등록) | `~/.codex/prompts/*.md` 복사 (install.sh 1b) | 각 타깃의 커스텀 커맨드 메커니즘 |
| /adv-review 리뷰어 격리 | 서브에이전트(opus 핀) | 역할 계약 스레드, 하드 격리 시 `codex exec` | 모델 라우팅 차이와 동일 근거 |
| 참조 표기 | `dev-pipeline:implementer` (플러그인 네임스페이스) | `roles/implementer.md` (파일 경로) | 각 타깃의 해석 규칙 |
