# token-wise

**토큰 효율 직격 플러그인.** `ai-usage-insights` 리포트의 실행 체크리스트 Top 10 중 토큰 지렛대 항목을 도구로 만든 것 — 각 구성요소가 어떤 항목을 자동화하는지 1:1 매핑:

| 리포트 항목 | 진단 수치 | 이 플러그인의 답 |
|---|---|---|
| #2 작업 단위 세션 분리 | 8.4일 세션, /resume 135회 — 컨텍스트 크기에 비례한 매 턴 캐시 읽기 과금 | **자동 압축 임계 주입** — SessionStart 훅이 이 프로필의 `settings.json` 에 공식 변수 **두 개**를 써넣는다: `CLAUDE_CODE_AUTO_COMPACT_WINDOW=500000`(용량) + `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=98`(그 용량의 %) → **발동 490k**. 발동 지점은 용량 자체가 아니라 `용량 × %` 다. %를 함께 못박는 이유는 두 가지다 — 비 Sonnet 5 모델의 기본 %가 문서에 없어 `_WINDOW` 단독이면 발동이 미규정이고, `_PCT` 가 **무시되는 경로가 실측됐다**(이 repo 세션: `_WINDOW=500000 _PCT=60` 인데 발동이 491k = 용량×98%). 그래서 98%를 써서 **먹든 무시되든 같은 값**이 나오게 두 경로를 일치시킨다. **얼마로 잡는가** — 26세션·증분 30.1M 재생: 발동 300k 는 compact **107회**/2551M · 400k 71회/3234M · **490k 53회/3821M** · 600k 43회/4437M · 700k 34회/5070M. compact 1회 회피 단가가 16.7M→21.8M→30.3M→**36.3M** 로 오르다 600k 에서 **61.6M(1.7배)** 로 뛴다 — 그 무릎이 490k 다. **상한은 안전이 정한다**: 임계 검사는 턴 사이에만 돌고 단일 턴 최대 증분이 **325k**(n=14,512 · p99 11k)라, 발동 + 325k 가 1M 창을 넘으면 강제 긴급 압축이 된다 → **675k 이상은 못 쓴다**. 창의 %로 잡지 않는 이유는 비용이 절대량이기 때문이다. compact 자체는 984k→56k(94% 축소)로 확인됐다 |
| #3 모델 라우팅 (탐색→Haiku) | Opus 계열 85.7%, 탐색이 메인 모델로 실행 | **Explore 오버라이드** (`model: haiku`) — 입력 단가 10x(Fable)→1x. ⚠ 플러그인 에이전트는 네임스페이스가 붙어 내장 오버라이드가 보장되지 않으므로 `install-explore-override.sh`로 user 레벨(`~/.claude/agents/`)에 설치해야 확실히 동작 |
| §3.4 대량 출력 격리 | Bash 50.7%(5,686회), 위임 세션 output 62만 | **digest 에이전트** — 테스트/로그/빌드를 격리 실행, 15줄 요약+로그 경로만 반환 |
| #6 "확실하냐?" 32회 대체 | 검증 추궁 왕복 60회+ | **/verify** — 기획 의도에서 행동 계약표(되어야 하는 것/안 되어야 하는 것)를 도출해 **실제 표면에서 실행 관찰**로 증명. 정적 체크리스트·테스트 재실행은 검증으로 인정 안 함 |
| #8 시스템 오버헤드 다이어트 + 유지 | 매 세션 ~1만 토큰 고정 로드였음 (1차 정리로 -71%) | **/token-doctor** — 다중 프로필 환경 점검·유지: 설정·스킬·오버라이드·플러그인 드리프트 실측 → 항목별 예상 효과 명기 → **사용자 승인 후** 적용(백업 필수). 기준선: repo `docs/reports/` |
| (리포트 밖 · 2026-11-14 세션 기록 실측) 매 요청에 실리는 도구 정의 | 도구 정의 합계 74,575자 중 Artifact 도구 하나가 38,645자 (Claude Code 2.1.325) + MCP 스키마 상시 로드 | **/slim-context** — `tools/slim-settings.py` 로 `settings.json` 에 `enableArtifact: false` 와 `env.ENABLE_TOOL_SEARCH: "true"` 를 쓴다(`--artifact-only`·`--tool-search-only`로 개별 선택 가능). 미리보기 → 승인 → 백업 후 적용, 기존 `"true"`·`"auto"`·`"auto:<N>"` 은 보존. 새 대화형 세션에서 Artifact 제거로 도구 정의 34,798자 실측 확인 |
| (Harness² 오프라인 경량화) 반복 실패·토큰 누수의 하네스 반영 | 매 작업 온라인 k회 재실행은 토큰 3~10배 폭증 — 오프라인 회고와 픽스처 검증으로 대체 | **/harness-evolve** — 사용자 호출 시에만 실패 궤적(`agent-cost.py`·세션 기록)에서 1~3건 최소 diff 제안 → 승인 → 픽스처·불변식 저비용 Probe → 기존 중복 줄 정리와 함께 합성 |
| #1·#7 세션 위생 가시성 | /context 4회·/usage 4회 — 상태를 안 봄 | **statusline** — 모델·ctx%·비용·브랜치 상시 표시. `⚠압축임박` 은 `pct ≥ 70`(상한) **또는** `used ≥ 발동지점의 80%` 중 먼저 걸리는 쪽. 발동지점은 위 두 변수를 곱해 얻는다 — 그 변수를 설정하면 압축 임계가 `used_percentage` 와 분리되고 `used_percentage` 는 언제나 모델 전체 창 기준이라, **%만 보면 압축 임박을 볼 수 없다**(공식 문서 명시) |
| #6 커맨드 채택 메커니즘 0 | 습관 의존 커맨드 채택률 ~7% — stdout이 컨텍스트로 주입되는 것이 공식 보장된 유일한 실용 훅(UserPromptSubmit)을 안 씀 | **UserPromptSubmit 넛지 훅** — "커밋해/푸시해"·"확실하냐" 패턴 매치 시 커맨드 제안 1줄(최대 1개, 안 맞으면 무음). 컨텍스트 넛지는 **뺐다** — 위 env 가 지시가 아니라 실행을 하므로 중복이다. PreCompact 훅은 `decision: block` 만 지원하고 컨텍스트를 주입하지 못해 폐기 |

## 도구로 만들 수 없는 것 (정직한 한계)

- **#1 세션 중간 /model·/effort 금지**: 내장 커맨드는 훅으로 가로챌 수 없다. statusline(상태 가시화)이 보조할 뿐이다.
- **#7 /rewind 습관**: 같은 이유로 습관 영역. UserPromptSubmit 넛지 훅이 보조.
- **compact 이 확신도를 지우는 것**: 실측 — 이 repo 세션의 compact 요약 20,281자에 `미검증`·`미확인` 표기가 **0회**였고, 검증되지 않은 수치가 표의 한 칸이 되어 이후 사실로 취급됐다. 훅으로 막을 수 없다(PreCompact 는 컨텍스트를 주입하지 못한다). 유일한 수단은 CLAUDE.md 의 `# Compact instructions` 에 확신도 보존을 적는 것이고, 그건 사용자 설정이라 이 플러그인이 건드리지 않는다 — 아래 설치 절 참조.
- **#4 디버깅 템플릿·#5 파괴적 작업 절차**: guardrails가 담당 (형제 플러그인).

## 사용법

### 슬래시 커맨드 (Claude Code) · 스킬 (Codex)

| Claude Code | Codex | 호출 예시 | 하는 일 |
|---|---|---|---|
| `/token-wise:slim-context` | — | `/token-wise:slim-context --tool-search-only` | `settings.json`에 `enableArtifact: false` + `env.ENABLE_TOOL_SEARCH: "true"` 미리보기 → 승인 후 적용 (`--artifact-only` / `--tool-search-only`) |
| `/token-wise:token-doctor` | — | `/token-wise:token-doctor --apply` | `~/.claude*` 전체 프로필의 모델(`opusplan`/`sonnet`)·`effortLevel`(`medium`)·스킬 비대·플러그인 드리프트·평문 시크릿 점검 (항목별 승인 후 적용) |
| `/token-wise:verify` | `$verify` | `/token-wise:verify "로그인 만료 처리"` | 행동 계약표 선언 후 실제 CLI/HTTP/UI 실행 관찰로 검증 |
| `/token-wise:harness-evolve` | `$harness-evolve` | `/token-wise:harness-evolve "리뷰 루프 과소비"` | 현재 프로젝트·기간 범위 실패 궤적에서 1~3건 최소 diff 제안 → 승인 → 수정 전 실패/수정 후 통과 Probe → 중복 줄 정리와 함께 반영 |

### CLI 도구 직접 실행

```bash
# 1) settings.json 고정 컨텍스트 축소 (미리보기 / 적용)
python3 tools/slim-settings.py                          # 미리보기 ($CLAUDE_CONFIG_DIR 또는 ~/.claude)
python3 tools/slim-settings.py ~/.claude --apply        # enableArtifact:false + ENABLE_TOOL_SEARCH=true 적용
python3 tools/slim-settings.py --tool-search-only --apply

# 2) 서브에이전트 디스패치 비용 집계 (프로젝트·기간 범위 지정 권장)
python3 tools/agent-cost.py --project '*my-repo*' --since 2026-11-01
python3 tools/agent-cost.py --project '*my-repo*' --agent-type Explore --json
```

### 권장 세션 운영

- 기본 모델: `/model opusplan` (설계만 Opus, 실행은 Sonnet) + `/effort medium`
- 작업 단위 분리: 한 기능/버그가 끝나면 `/clear` (자동 압축 490k 도달 전 캐시 읽기 비용 차단)
- 소형 조회(1~2파일)는 `Explore` 대신 직접 `Read`/`Grep`/`Glob`, 200줄 이상 로그/테스트 출력만 `digest` 에이전트로 격리

## 설치

**Claude Code** (user 스코프 → 전 프로젝트):
```
/plugin install token-wise@my-ai-functions
```
statusline과 Explore 오버라이드는 별도 1회 설치:
```bash
bash statusline/install-statusline.sh    # 스크립트 복사 + settings 스니펫 출력 (/statusline으로도 등록 가능)
bash install-explore-override.sh         # ~/.claude/agents/Explore.md — 내장 Explore를 haiku로 (보장 경로)
```
리포 루트의 `install-all.sh`를 쓰면 이 두 스크립트(+ 형제 플러그인 설치)를 한 번에 실행한다 — 리포 루트 README 참조.

**Language Decoupling + /compact 보존 지시** — 전역 CLAUDE.md에 추가한다(`install-all.sh`가 미존재 시 자동 추가). 지침은 영어 명령문으로 작성하고 출력만 한국어로 고정하며, 두 번째 블록이 compact 시 확신도 소실(실측: 요약 20,281자에 `미검증`·`미확인` 0회)을 방어한다.
```markdown
# Core Instructions
- Process internal reasoning, code analysis, and tool execution strictly in English.
- Communicate all explanations, summaries, and questions to the user in concise natural Korean.
- Keep technical identifiers and domain terms (variable/class names, logs, git commits) in English.
- Omit conversational filler, greetings, and closing remarks.
- For 1-2 known files or direct symbol lookups, use Read/Grep/Glob directly in the main session; do not spawn Explore or subagents.
- Tests: cover business logic, key failures, and bypass boundaries only (skip pass-through CRUD, getters/setters, framework defaults); parameterize 3+ similar cases; assert observable behavior, never private/internal call counts.

# Compact instructions
Preserve: active task state & next step / branch, commit hash, kubectl context / decisions & approvals / failed approaches & reasons / key file paths & verification commands. Discard: raw tool outputs (keep paths only) & intermediate exploration.
Tag every number or claim with confidence: [measured] (command output in this session) / [inferred] / [unverified]. Drop values that cannot be tagged. Never mix unverified values into tables.
```

**Codex** (`$verify` · `$harness-evolve` 스킬을 `~/.agents/skills/`에 설치 — Codex 0.117+는 `~/.codex/prompts`를 제거해 스킬로 배포):
```bash
bash codex/install.sh
```
의도된 타깃 차이: Explore/digest 에이전트(모델 핀), `/token-wise:token-doctor`(~/.claude 진단), `/token-wise:slim-context`(Claude Code 설정 키), statusline, UserPromptSubmit 넛지 훅은 Claude Code 하니스 전용 — Codex에는 대응 메커니즘이 없어 포팅하지 않는다.

## 테스트

```bash
bash tests/run-tests.sh   # 172케이스 — statusline 31 + 압축env 주입 34 + 넛지 훅 7 + agent-cost 26 + slim-settings 71 + 셸 파손 방지 2 + 자기감사 1
```

- **statusline 31** — 공식 스키마(`context_window.total_input_tokens`/`context_window_size`/`used_percentage`)와 레거시·대체 스키마, 키 결손·타입 변형(문자열/숫자/배열)·파손 JSON에서 크래시 없이 폴백하는지. `⚠압축임박` 트리거는 `pct ≥ 70`(상한) **또는** `used ≥ 발동지점의 80%`(=392k) 두 갈래를 각각 고정하고, 경계를 390k/400k 로 양쪽 2k 차로 집는다. **환경 격리**도 단언한다 — statusline 이 읽는 두 env 가 테스트를 도는 세션에 실려 있으면 기본값 경로가 한 번도 검증되지 않는다. 실제로 그랬다: 같은 350k 입력이 내 세션 env 아래서는 `⚠압축임박`, 벗기면 무경고였고 27개 케이스가 내 머신 env 를 검증하고 있었다. 이제 케이스마다 두 변수를 벗겨 돌리고, **벗기지 않으면 결과가 실제로 달라진다는 대조군**까지 둔다 (대조군이 없으면 격리 검사가 무의미해도 통과한다). statusline 폴백값과 훅 기본값이 갈리지 않는지도 기계 대조한다
- **자기감사 1** — 정의되지 않은 단언 이름은 조용히 건너뛰어진다: bash 는 `command not found` 를 표준에러에 한 줄 쓰고 계속 진행하며 PASS 도 FAIL 도 늘지 않는다. guardrails 스위트에서 실측 — 단언 8개 중 6개가 헬퍼 정의(365행)보다 위(211행)에 놓여 **한 번도 실행되지 않은 채 스위트가 초록**이었다. `command_not_found_handle` 로는 못 막는다(bash 4.0 기능, 이 머신은 3.2.57 — 발동 0회). `tests/audit-assertions.py` 가 정적으로 두 형태를 잡는다: 정의보다 앞선 최상위 호출, 정의된 이름의 근접 오타. heredoc 본문은 건너뛴다(안 그러면 그 안의 파이썬·SQL 첫 단어에 34건 오지목). 감사 스크립트의 **rc 도 본다** — 빼먹었을 때 스크립트를 지우면 출력이 비어 213/0 초록이 나왔다
- **slim-settings 71** — `/slim-context` 가 부르는 설정 적용기(`enableArtifact: false` + `env.ENABLE_TOOL_SEARCH: "true"`, `--artifact-only`·`--tool-search-only`). 사용자 설정 파일을 쓰는 두 번째 컴포넌트라 넷을 고정한다: **미리보기는 아무것도 쓰지 않는가**(파일·백업 무변화, 없는 파일을 만들지 않음) · **적용은 대상 키만 바꾸는가**(다른 최상위 키·`env` 값·한글 값 보존, 백업이 원본과 바이트 단위로 같음, 같은 날 기존 백업을 덮어쓰지 않음, `0600` 권한을 넓히지 않고 umask 가 깎는 `0664` 도 그대로 둠, 심볼릭 링크를 일반 파일로 바꾸지 않음, 기존 `ENABLE_TOOL_SEARCH` 의 `"true"`/`"auto"`/`"auto:5"` 보존 및 비문자열·잘못된 값 교정) · **건드리면 안 되는 설정을 건드리지 않는가**(이미 적용됨 · 옛 키 `disableArtifact: true` · `env` 가 객체가 아님 · 깨진 JSON · 최상위가 객체가 아님 · 프로필 폴더 없음 · 상호배타 플래그 동시 지정 — 오류는 rc≠0 이고 트레이스백이 아니라 메시지로 끝남 · `NaN`·`1e400` 처럼 파이썬은 읽고 쓰지만 Claude Code 는 못 읽는 값이 든 설정 · 빈 문자열 경로) · **출력에 `env` 값이 새지 않는가**. 테스트는 전부 임시 폴더에서 돌고 모든 호출의 `HOME` 을 임시 폴더로 돌린다
- **압축env 주입 34** — 사용자 설정 파일을 **훅으로 자동으로** 쓰는 유일한 컴포넌트라 넷을 고정한다: **정확히 쓰는가**(없으면 생성 · 두 키를 함께 주입 · 안내가 실제 발동 지점을 냄 · 기존 env 키와 최상위 키 보존 · 백업 생성 · `TOKEN_WISE_COMPACT_AT`·`TOKEN_WISE_COMPACT_PCT` 로 값 변경 · 범위 밖 %는 기본값으로 · 기본 발동값이 675k 상한 안쪽) · **사용자 것을 덮지 않는가**(사용자가 정한 값 · %만 정한 경우 · 파싱 불가 설정 · `env` 가 객체가 아닌 설정은 무손상, 그리고 침묵) · **사용자가 지운 것을 되살리지 않는가** · **repo 기본값이 바뀌면 전파되는가**. 마지막 항목은 실제로 겪은 결함이다 — 표식이 무조건 차단하면 기본값을 고쳐도 기존 프로필에 **영구히** 안 들어간다(캐시 디렉토리가 버전으로 이름 붙는 것과 같은 부류). 그래서 표식에 *우리가 쓴 값*을 기록하고 그것과 정확히 같을 때만 1회 갱신한다. 0.5.x 가 남긴 빈 표식은 그 시절 유일한 값이었던 `500000/60` 을 쓴 것으로 읽는다. 표식 없이 이미 값이 있으면 `{"owner":"user"}` 로 못박아, 그 값이 우연히 구 기본값과 같아도 갱신 대상이 되지 않게 한다. 돌연변이 8/8 검출 — 변이가 실제로 적용됐는지 먼저 단언한다(미적용 변이는 "테스트가 못 깬다"로 오독된다). 그 단언이 실제로 공백 하나를 찾아냈다: "사용자가 지우면 되살리지 않는다" 가 키를 **하나만** 지워서 "키가 이미 있다" 분기로 빠지고 있었고, 정작 삭제 분기의 가드를 지우는 변이가 검출되지 않았다 — 둘 다 지운 케이스를 추가해 메웠다
- **넛지 훅 7** — 패턴 제안(`/cp`·`/verify`), 슬래시·시스템 알림 래핑 무음, `커밋 메시지에 푸시라고 써줘` 오탐 방지
- **agent-cost 26** — 산술 정확성, scope 분리(direct/workflow), agentType 필터, 표본 부족 시 지수 미산출. 핵심은 **한 응답 = 한 턴 접기**다: 하니스는 하나의 API 응답을 블록별로 쪼개 여러 JSONL 항목으로 쓰고 `usage` 를 복제하므로 항목 단위로 세면 같은 과금을 2~3번 더한다(실측 411M 과다). `message.id` 로 접고, `tool_use.id` 로 도구 중복을 막고, `output_tokens` 는 항목마다 다르고 마지막이 누계라 응답별 최대값을 쓴다. id 없는 옛 형식을 하나로 접지 않는 것까지 고정. 돌연변이 5/5 검출
- **셸 파손 방지 2** — ① `$VAR` 뒤 비ASCII 바이트 인접 0건. bash는 비ASCII 바이트까지 변수명으로 먹어 `set -u`에서 게이트가 요약 줄도 못 찍고 죽는다(zsh는 통과시켜 손으로는 발견되지 않는다). ② `python3 -c '...'` 블록 안 아포스트로피 0건 — 그 안에 하나만 있어도 셸이 문자열을 닫고 나머지를 셸 코드로 실행한다(실측: 주석의 영문 소유격 하나로 26케이스가 rc=2로 죽었다)

## /handoff 를 왜 지웠나 (0.4.0)

실측으로 값이 없었다. 6라운드에 걸쳐 만든 승격·앵커 기계는 **산출물을 낸 적도, 읽힌 적도 없다**:

```
docs/handoff/          전 repo 비어 있음     ← §2 의 1차 목적지
refs/handoff/*         전 repo 0개           ← §5 앵커 전체
handoff/assets/ Read   0회                   ← 승격본을 읽은 세션 없음
docs/handoff/   Read   0회
```

한 번 발동해 폴백 경로에 6건을 만들었고 이틀 만에 사라졌으며 그 사이 아무도 읽지 않았다. 그러면서 사고는 그 기계가 냈다 — repo 2개 오염, k8s Secret 매니페스트 복사. **쓰는 부분만 사고를 내고 값을 낸 적이 없다.**

명시된 목적("초장기 세션을 끊어 과금을 줄인다")도 `/compact` 에게 진다 — compact 은 984k→56k(94%)를 무료·즉시·세션 유지로 한다. 실제로 소비된 것은 손으로 쓴 "어디까지 했다" 블록 파일 하나뿐이었다. 그 자리는 compact + 위 `# Compact instructions` 가 대신한다.

## 기대 효과 측정법

- 도입 전후 `stats-cache.json`의 모델별 토큰 분포 (Explore→haiku 효과)
- 세션 길이 분포 변화 (480분 초과 28개 → 감소가 목표)
- "확실하냐?"·"커밋 푸시 했냐" 류 프롬프트 재발 빈도 (history.jsonl)
