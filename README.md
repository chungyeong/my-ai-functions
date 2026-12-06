# my-ai-functions

**Claude Code / Codex CLI plugins for disciplined AI-assisted development.**

- **dev-pipeline** — spec-first workflow for coding agents: SDD → plan → plan review → failing tests (confirm + bypass) → parallel implementers → isolated adversarial / test-integrity / conformance reviewers → audit → gate. Ships Claude Code agents, skills and hooks plus a Codex port.
- **guardrails** — PreToolUse hooks and git hooks that block secret leaks and destructive commands (prod `kubectl`, force-push to protected branches, ...), fail-closed, with 200+ regression tests.
- **token-wise** — context and token-cost tooling: session cost reports, context-slimming settings, statusline, runtime verification commands.
- **study-pack** — runbook skill that turns source material into study notes.

Repository invariants are machine-checked (`tests/check-invariants.sh`). License: MIT.

---

## 한국어

개인 AI 도구 모음. dev-pipeline은 Claude Code, Codex CLI, Antigravity에서 사용할 수 있다.

## 어디서든 설치 (새 머신 셋업)

**한 번에 설치** — git-hooks·Explore 오버라이드·statusline·CLAUDE.md 스니펫을 한 번에 (멱등, 재실행 안전):
```bash
git clone https://github.com/chungyeong/my-ai-functions.git && cd my-ai-functions
bash install-all.sh            # --codex / --antigravity 옵션으로 해당 런타임 설치 추가
```
마지막에 `/plugin marketplace update` → `/plugin install` 안내가 출력된다 — Claude Code 플러그인 설치 자체는 대화형이라 스크립트로 대신할 수 없다.

**Claude Code** — 설치 시 **user 스코프**를 선택하면 모든 프로젝트에 적용된다:
```
/plugin marketplace add https://github.com/chungyeong/my-ai-functions.git
/plugin install dev-pipeline@my-ai-functions
/plugin install guardrails@my-ai-functions
/plugin install study-pack@my-ai-functions
/plugin install token-wise@my-ai-functions
```
갱신: `/plugin marketplace update my-ai-functions` 후 재설치.

**Codex CLI** — clone 후 플러그인별 install.sh (전부 멱등, 재실행 안전):
```bash
git clone https://github.com/chungyeong/my-ai-functions.git && cd my-ai-functions
bash dev-pipeline/codex/install.sh   # 헌법 AGENTS.md 병합 + 스킬 + /cp·/adv-review 프롬프트
bash guardrails/codex/install.sh     # git-hooks(유니버설 강제층) + 규칙 블록
bash token-wise/codex/install.sh     # $verify·$harness-evolve 스킬
```

**Antigravity App · CLI · IDE** — clone 후 공통 dev-pipeline 규칙과 H 스킬 설치:
```bash
python3 dev-pipeline/antigravity/install.py
```

**git-hooks만** (에이전트 무관 — 어떤 도구를 쓰든 git 레벨에서 강제):
```bash
bash guardrails/install-git-hooks.sh
```

## 일상 사용법 (치트시트)

| 언제 | Claude Code | Codex CLI |
|---|---|---|
| 새 머신·프로필 최초 설정 | `/token-wise:slim-context` · `/model opusplan` · `/effort medium` | — |
| 프로필 오버헤드·드리프트 점검 | `/token-wise:token-doctor` (적용 시 `--apply`) | — |
| 커밋 전 게이트 검증 후 커밋·푸시 | `/dev-pipeline:cp [--no-push] [메시지]` (또는 "커밋 푸시해줘") | `/cp [--no-push] [메시지]` |
| 현재 diff 적대적 리뷰 | `/dev-pipeline:adv-review [base-ref] [--full] [--codex]` | `/adv-review [base-ref] [--full]` |
| 구현 결과 런타임 실행 검증 | `/token-wise:verify [범위]` (또는 "확실하냐", "검증해봐") | `$verify` |
| 실패·토큰 누수를 하네스에 반영 | `/token-wise:harness-evolve [범위]` (또는 "방금 삽질 반영해줘") | `$harness-evolve` |
| 외부 문서(Confluence/위키/PDF) → 스펙·DDL | `"이 위키 보고 스펙 짜줘"` (`derive-from-source`) | 동일 (`$derive-from-source`) |
| 여러 레포 일괄 스캔·치환 | `"전 레포에서 하드코딩 크리덴셜 없애줘"` (`bulk-scan`) | 동일 (`$bulk-scan`) |
| 논문·강의·기사 → 학습 노트/PDF 교재 | `"이 강의 전체를 교재로 만들어줘"` (`study-pack`) | — |
| 작업 하나 완료 시 (캐시 읽기 절감) | `/clear` | `/new` |

- **일반 개발 작업(L/M/H)**은 별도 호출 없이 상시 정책(`dev-pipeline`)이 자동 분류합니다. (L=문구/포맷 diff만 확인, M=직접 수정+관련 테스트, H=인증/돈/스키마/동시성/계약 변경 시에만 파이프라인 로드)
- **안전 훅(`guardrails`)**은 설치 후 자동 동작하며 별도 호출이 필요 없습니다.

## 플러그인 목록

- [dev-pipeline/](dev-pipeline/) — Claude Code·Codex CLI·Antigravity 공통 L/M/H 정책, 회귀 테스트, 위험 기반 리뷰. Claude·Codex에는 `derive-from-source`·`bulk-scan` 런북과 `/cp`·`/adv-review`도 제공한다.
- [guardrails/](guardrails/) — 상시 안전 훅 6종: 보호 브랜치 commit/push 차단, 시크릿 파일 저장 차단, 서브에이전트 git 사후 감사, 작업 컨텍스트(repo/branch/upstream/kube-context) 각인, 파괴적 작업 대상 증명, API 계약 변경 시 스펙 레포 미반영 경고. 전부 사고 이력 기반. [guardrails/README.md](guardrails/README.md)
- [study-pack/](study-pack/) — 원문(뉴스·논문·강의 슬라이드·교육 과정 전체)을 학습 자료로 재가공하는 런북 스킬. S/M/L 등급, 원문 전용 감사, 수정 반영 확인, HTML/PDF 빌드·검사 스크립트 포함. Claude Code 전용(Codex 포트 없음). [study-pack/README.md](study-pack/README.md)
- [token-wise/](token-wise/) — 토큰 효율 직격: **자동 압축 임계 주입**(SessionStart 훅이 `settings.json` 에 `_WINDOW`+`_PCT` 를 써 발동 490k — 26세션 재생 무릎, 675k 안전 상한 안쪽), `/verify`(증거 검증)·`/token-doctor`(오버헤드 다이어트, `opusplan`·`medium` 기준)·`/slim-context`(Artifact 끄기 + `ENABLE_TOOL_SEARCH=true`)·`/harness-evolve`(오프라인 실패 궤적 기반 하네스 개선), Explore→haiku 오버라이드, digest 격리 에이전트, 압축 임박 statusline, 커맨드 넛지 훅, `agent-cost` 디스패치 비용 집계기. [token-wise/README.md](token-wise/README.md)

