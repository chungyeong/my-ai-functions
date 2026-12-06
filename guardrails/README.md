# guardrails

상시 안전 훅 플러그인. CLAUDE.md 규칙은 **권고**(모델이 무시할 수 있음)지만 훅은 **강제**다 — 사고 이력이 있는 규칙을 기계적으로 차단/확인/감사한다.

피드백 메모리 191건 전수 조사에서 추출한 hook 후보 24종 중, **오탐 리스크 下 + 사고 이력 확실 + 전 프로젝트 공통** 조건을 만족하는 것만 도입한다.

**두 계열이 섞여 있다.** 0.2.x까지는 전부 *금지된 행위* 매칭이었다 — 보호 브랜치 push, 시크릿 프리픽스처럼 명령 문자열만 봐도 판정되는 것들. 0.3.0에서 추가된 3종은 *행위는 정당한데 대상이 틀린* 사고를 겨냥한다(usage insights 2026-07~08: 남의 프로덕션 배포, 엉뚱한 repo 편집, 뒤진 base, 계약 스펙 레포 누락). 이 계열은 블랙리스트로 잡히지 않으므로 차단이 아니라 **대상을 눈앞에 놓는 방식**을 쓴다.

## 훅 구성

| 훅 | 이벤트 | 동작 | 근거 사고 |
|---|---|---|---|
| `protect_branches.py` | PreToolUse(Bash) | 하드 보호 브랜치(master/main)에서 `git commit`, 하드 보호 브랜치로의 `git push` **차단** (exit 2). ask 브랜치(develop/release/*)는 **사용자 확인 요청**(PreToolUse ask JSON, exit 0) | 2026-05-08 master 직접 push — 정정도 권한 거부, 사용자가 직접 수습. develop/release/*는 실워크플로(stg 배포 등)와 겹쳐 하드 차단 시 정상 배포를 막아 ask형으로 분리 (D4) |
| `block_secrets.py` | PreToolUse(Write\|Edit\|MultiEdit) | 시크릿 프리픽스(glpat-, xox?-, ghp_, sk-ant-, AKIA, PRIVATE KEY)의 파일 저장 **차단**. placeholder는 허용 | history.jsonl에 GitLab PAT 평문 유입 2건. auto-mode 분류기는 읽기만 커버 — 쓰기는 이 훅이 보완 |
| `record_agent_baseline.py` | PreToolUse(matcher: Agent\|Task) | 서브에이전트 디스패치 시점 `{head, ahead}` 기준선을 상태 파일에 기록 (최초 1회만, 갱신 없음) | post_agent_git_audit.py가 행위 기반 판단을 하려면 디스패치 시점 기준선이 필요 (D2) |
| `post_agent_git_audit.py` | SubagentStop | 디스패치 기준선 대비 **HEAD가 바뀌었거나 ahead가 증가한 경우에만** `hookSpecificOutput.additionalContext` JSON으로 경고 (차단 없음). 기준선 없으면 무음 | 2026-06-22 "commit/push 안 함" 보고 후 서브에이전트가 dev-test push → dev 자동 빌드 트리거. 기존 상태 기반(미푸시 존재=발화) 설계는 노이즈·debug log 소멸 문제가 있어 재설계 (D2) |
| `assert_context.py` (0.3.0) | PreToolUse(Bash\|Write\|Edit\|MultiEdit) | `(repo, worktree, branch, upstream ↓↑, kube-context)` 튜플이 **직전 발화와 다를 때만** additionalContext로 1줄 주입. behind가 임계(기본 5) 이상이면 rebase 확인 문구 추가. 차단 없음 | usage insights 2026-07~08: '~/.claude-lee' 힌트 오독으로 엉뚱한 repo 편집 / weever 브랜치를 보고 "미구현" 오결론 / master 대비 13커밋 뒤진 브랜치에 스테이징 / stale KUBECONFIG를 "클러스터 접근 불가"로 단정 |
| `confirm_destructive.py` (0.3.0) | PreToolUse(Bash\|Write\|Edit\|MultiEdit) | kubectl delete·scale·patch·replace·drain·cordon·taint, rollout undo\|restart, argocd app delete\|rollback\|sync --prune, helm uninstall\|delete\|rollback, SQL 클라이언트를 통한 DELETE/UPDATE/TRUNCATE/DROP, Mongo 셸의 drop()·deleteMany·dropDatabase 계열, COALESCE 없는 `ON CONFLICT ... DO UPDATE SET` → **대상 식별자를 문구에 박아 ask**. `kubectl delete -A/--all-namespaces`만 하드 차단 | 남의 한 달 된 프로덕션 webapp(deploy 74f4ad0c)에 배포 → 전체 롤백 / COALESCE 없는 upsert가 session_file_id를 복구 불가하게 덮어씀 / replica·resource 축소가 프로덕션 메모리를 limit의 81%까지 밀어올림 |
| `contract_sync_check.py` (0.3.0) | Stop | 작업 브랜치에 계약 형태 파일(`*Controller.kt`, `*Dto.kt`, `openapi*.yaml`, `*.proto` 등) 변경이 있는데 짝 스펙 레포에 변경이 없으면 세션 종료 시 **1회** 경고. `GUARDRAILS_SPEC_REPO` 미설정 시 완전 무음 | 서비스 레포 REST 계약 변경 후 별도 api-first OpenAPI 스펙 레포 누락 최소 2건 — 매번 사용자가 'api-first 수정 했냐?'로 사후 발견 |

## 설계 원칙

- **dev-test는 보호하지 않는다** — 팀 작업 베이스 브랜치. 태그 push(`v*`)도 허용 (prd 배포 트리거).
- 차단 메시지는 항상 우회로를 안내한다: 사용자가 직접 실행하거나 `GUARDRAILS_PROTECTED_BRANCHES` 환경변수로 예외 설정.
- ask 브랜치는 `GUARDRAILS_ASK_BRANCHES` 환경변수로 오버라이드 (기본값 `develop,release/*`). 하드 차단이 ask보다 우선.
- 프로젝트 특화 규칙(deploy.yaml 보호, r2dbc 키 검증 등)은 전역 훅 금지 — 해당 repo의 `.claude/settings.json`에 배치할 것.

### 0.3.0 계열의 추가 원칙

- **정상 배포 경로에는 ask를 걸지 않는다.** `kubectl apply`, `argocd app sync`(--prune 없음)는 의도적으로 제외했다. 확인 프롬프트가 일상이 되면 사용자가 눈감고 승인하게 되고, 그러면 진짜 위험한 ask도 같이 통과한다. **확인은 희소해야 작동한다.**
- **판정은 동사만으로 결정된다.** 대상 문자열 파싱은 승인 문구를 채우는 용도라, 파싱이 빗나가도 판정이 뒤집히지 않는다 — 설명이 부실해질 뿐 오차단은 발생하지 않는다.
- **동사를 '첫 위치인자'로 찾지 않고 알려진 동사 집합에서 찾는다.** 전자는 값을 동반하는 전역 옵션을 **전부 열거**해야 맞는데 CLI 는 플래그를 계속 추가하므로 그 목록은 반드시 뒤처지고, 뒤처지는 순간 미지 플래그의 값이 동사로 오인돼 판정이 사라진다. 실측: `kubectl --username admin delete pods -A` 가 무음 통과했고 유일한 하드 차단까지 뚫렸다. 동사 쪽을 찾으면 남는 어긋남은 '미지 플래그의 값이 우연히 동사와 동명'뿐이고 그때 결과는 ask(과탐)이지 무음이 아니다 — **fail-open 이 fail-safe 로 바뀐다.** 값 동반 옵션 표에는 값을 받는다고 확신하는 것만 넣는다(불리언을 잘못 넣으면 그 자체가 fail-open — `--warnings-as-errors` 사례).
- **불리언 플래그의 `=false` 는 '설정 안 됨'이다.** `--all-namespaces=false` 를 '설정됨'으로 읽으면 거짓 하드차단이 난다.
- **동사 위치는 argv[0]가 아니다.** 적대적 리뷰에서 실측: `... | xargs kubectl delete` · `for ns in …; do kubectl delete ns $ns; done` · `if true; then kubectl delete pods -A; fi` · `sh -c "kubectl delete pods -A"` · `sudo|timeout|env|nice|nohup kubectl delete …` · `kubectl exec … -- kubectl delete pods -A` 가 **전부 무음 통과**했고 유일한 하드 차단까지 한 겹에 뚫렸다. `effective_commands()`(protect_branches.py)가 셸 키워드·env 할당·래퍼·`sh -c` 페이로드·`--` 뒤 구간을 벗겨 실제 동사 후보를 전부 검사한다. `protect_branches` 의 git 판정도 같은 계층을 쓴다(`sudo git push origin main` 이 뚫리던 동일 결함).
- **하드 차단이 ask보다 우선한다.** 한 명령에서 여러 판정이 나올 때 먼저 매치된 soft 판정이 뒤의 hard 판정을 가리면 `… && kubectl delete pods -A` 가 1클릭 승인으로 강등된다.
- **SQL 구간 분리는 제어 연산자로만 한다.** 리다이렉트에서도 자르면 `psql -h prod <<SQL … delete from … SQL` 의 본문이 클라이언트와 분리돼 무음 통과한다 — 에이전트가 실제로 SQL을 넣는 방식이 그것이다. heredoc(`<<`)이 있으면 본문이 `;`로 다시 잘리므로 전체 문자열을 검사하되, **그 검사 범위는 클라이언트가 있는 구간으로 한정한다.** 명령 전체로 넓히면 `psql -c 'select 1' && cat <<EOF … truncate … EOF` 처럼 무관한 heredoc 까지 삼켜 읽기 전용 명령을 파괴적으로 오판한다.
- **Mongo 셸은 SQL 을 내지 않는다.** `mongosh`/`mongo` 를 SQL 클라이언트 목록에 넣어두면 상수는 커버를 주장하는데 판정 패턴이 하나도 걸리지 않아 가드가 증명 가능하게 무력해진다 — 별도 패턴(`drop()`·`deleteMany`·`dropDatabase` 등)으로 판정한다.
- **UPSERT 검사도 SQL 클라이언트로 게이트한다.** Bash 경로에서 게이트가 없으면 읽기 전용 `grep 'ON CONFLICT … DO UPDATE SET'` 과 그 문구를 담은 커밋 메시지가 승인 프롬프트를 띄운다. 파일 저장 경로는 내용 자체가 SQL 이므로 게이트하지 않는다.
- **토큰화 실패는 무조건 fail-open 이 아니다.** `shlex` 는 bash 가 받아들이는 ANSI-C 인용(`$'it\'s'`)에서 실패한다. 그대로 통과시키면 실제 명령이 하드차단 동사를 싣고 지나간다 — 파싱 불가 상태에서 판정 가능한 단 하나(명령 위치의 `kubectl … delete …` + 전체 네임스페이스 플래그)만 정규식으로 차단한다.
- **kubectl/argocd 서브프로세스를 띄우지 않는다.** kube-context는 kubeconfig 파일에서 직접 읽는다. 이 훅들은 모든 Bash 호출에 걸리므로(세션당 수천 건) 프로세스 생성 비용을 감당할 수 없다.
- **컨텍스트 각인은 변화 시에만 발화한다.** 매 호출마다 찍으면 token-wise가 아끼는 컨텍스트를 도로 잡아먹는다. 같은 cwd에서 `GUARDRAILS_CTX_THROTTLE`(기본 5초) 안의 재호출은 git 조회조차 하지 않는다.
- **판정 불가는 통과가 아니라 확인이다.** `git push origin $BRANCH` 처럼 타깃이 셸 변수면 브랜치명을 해석할 수 없다 — 무음은 fail-open 이고 그 변수가 보호 브랜치일 수 있다. shlex 토큰화가 실패했을 때 하드 차단 동사만 정규식으로 잡는 것도 같은 원칙이다.
- **승인 문구는 대상을 이름으로 말한다.** kubectl 계열뿐 아니라 SQL·Mongo·UPSERT 도 host·db·테이블·컬렉션을 문구에 넣는다. 대상 파싱은 문구용이라 실패해도 판정은 유지되고 `대상 미상` 으로 표기된다.
- **짝 레포 매핑은 추측하지 않는다.** `GUARDRAILS_SPEC_REPO`가 없으면 계약 동기화 훅은 아무 것도 하지 않는다. 틀린 경고는 진짜 경고까지 무시하게 만든다. 경로가 git 저장소가 아니면 조용히 넘어가지 않고 **설정 오류 전용 메시지**를 낸다 — 조용한 무동작이 이 리포트가 지적한 사고 유형(조용히 실패하는 도구)이기 때문이다.

### 알려진 한계 (confirm_destructive)

- **표에 없는 래퍼는 통과하지 못한다.** 미지 래퍼를 토큰 스캔으로 잡으려 하면 `echo kubectl delete pods -A` 같은 출력문까지 하드 차단이 오발한다 — 실측으로 확인했고, 오발 쪽이 더 비싸다고 판단해 명시 표를 쓴다(`WRAPPER_OPTS_WITH_VALUE`).
- **파일로 주입되는 SQL은 잡지 못한다.** `psql -f migration.sql` · `psql < drop.sql` 은 본문이 파일 안에 있어 훅이 읽을 수 없다. 무음이며, 이 동작은 테스트 케이스로 고정돼 있다.
- **파이프로 주입되는 SQL도 잡지 못한다.** `echo 'delete from t' | psql -d db` 는 제어 연산자 `|` 로 구간이 갈려 클라이언트와 본문이 분리된다. 구간 분리를 없애면 `psql -c 'select 1' && truncate -s 0 log`(coreutils) 류 오탐이 되살아나므로 현재 설계의 대가로 남긴다.

### 알려진 한계 (contract_sync_check)

스펙 레포가 **이미 커밋되고 push까지 끝난 상태**는 "동기화 완료"와 "애초에 손대지 않음"을 구별할 수 없다. 이 경우 훅은 1회 질문한다. 억제 조건은 스펙 레포의 *미커밋 변경* 또는 *미푸시 커밋*뿐이다.

발화 창은 좁다 — 서비스 레포의 계약 변경이 아직 push되지 않은 동안만이고, 세션·변경집합당 1회다. 반대 방향의 오류(스펙 레포 누락을 놓치는 것)는 실측 사고가 최소 2건이므로 이쪽으로 치우친 설계를 택했다. 이 동작은 `tests/run-tests.sh`의 "알려진 한계" 케이스로 고정돼 있다.

### 헤드리스(사람 없음) 자세 — 측정 결과

`ask` 는 사람이 있을 때만 승인 요청이다. **사람이 없는 실행에서는 거부가 된다** — 실측: PreToolUse 훅이 `ask` 를 반환하면 결과 JSON의 `permission_denials` 에 기록되고 도구 호출이 차단된다. 같은 프로브에서 에이전트가 그 차단을 "명령이 에러를 냈다"로 오독해 엉뚱한 복구를 시도하는 것도 관측했다.

**이 동작을 바꾸지 않는다.** 승인할 사람이 없는 상태에서 파괴적 명령이 그냥 나가는 것보다 막히는 편이 이 플러그인의 목적에 맞다. 대신 `ask` 문구에 정책 차단임을 명시해 에이전트가 **재시도가 아니라 보고**로 가게 한다.

자율 실행에서 해당 작업이 정말 필요하면 우회 경로는 기존과 같다 — 사용자가 직접 실행하거나 `GUARDRAILS_*_OFF` / 브랜치 오버라이드 환경변수를 그 실행에 한해 설정한다.

### 고려했으나 채택하지 않음 — SubagentStop 보고 검증 훅

서브에이전트의 최종 보고에 필수 필드(공격 기록·증거·실행한 명령)가 비어 있으면 `exit 2` 로 되돌려보내 다시 쓰게 하는 훅을 설계했다. **하니스 실측으로 두 다리 모두 무너져 폐기했다:**

- **maxTurns 에 걸리면 SubagentStop 훅이 아예 뜨지 않는다.** 부모는 문장 중간에서 잘린 조각을 `status: completed` 로 받고 절단 표시가 없다. 즉 검증기가 가장 필요한 경로에서 검증기가 돌지 않는다. (CLI 2.1.233 바이너리에서 max_turns 분기가 훅 러너 도달 전에 `break` 하는 것도 확인)
- **`exit 2` 는 차단이 아니라 잔소리다.** 15회 연속 거부해도 하니스가 덮어쓰고 턴을 `completed` 로 끝내며 보고를 그대로 전달한다(`is_error=False`).
- 게다가 되돌려보낼수록 보고가 **나빠진다.** 1턴째 정답이 반복 반려를 거치며 검증기 모양의 빈 문자열과 훅에 대한 메타 코멘트로 대체되는 것을 관측했다.

**교훈**: 서브에이전트의 산출물 품질은 이 하니스에서 훅으로 강제할 수 없다. 강제 가능한 층은 (1) 에이전트 정의의 model/effort/tools 핀, (2) PreToolUse 차단, (3) 레포 불변식 스크립트(`tests/check-invariants.sh`)다. 나머지는 자기보고이며, 그 사실을 숨기지 않는다.

### 환경변수

| 변수 | 기본값 | 용도 |
|---|---|---|
| `GUARDRAILS_PROTECTED_BRANCHES` | `master,main` | 하드 차단 브랜치 (콤마 구분, `*` 와일드카드) |
| `GUARDRAILS_ASK_BRANCHES` | `develop,release/*` | 확인 요청 브랜치 |
| `GUARDRAILS_CTX_OFF` | (없음) | `1`이면 컨텍스트 각인 비활성 |
| `GUARDRAILS_CTX_THROTTLE` | `5` | 같은 cwd 재호출 스로틀(초) |
| `GUARDRAILS_BEHIND_WARN` | `5` | rebase 확인 문구를 붙일 behind 임계 (`0`이면 끔) |
| `GUARDRAILS_DESTRUCTIVE_OFF` | (없음) | `1`이면 파괴적 작업 확인 비활성 |
| `GUARDRAILS_SPEC_REPO` | (없음) | 짝 스펙 레포 절대경로. **미설정 시 계약 동기화 훅 완전 무음** |
| `GUARDRAILS_CONTRACT_GLOBS` | 내장 목록 | 계약 파일 fnmatch 패턴 (콤마 구분) |

## 강제 계층 2개 — 어느 에이전트든, 어느 머신이든

| 계층 | 적용 대상 | 메커니즘 |
|---|---|---|
| Claude Code 훅 | Claude Code 세션 | `hooks/hooks.json` (PreToolUse/SubagentStop) — 플러그인 설치로 활성 |
| **git-hooks** | **Claude·Codex·사람 전부** | `git-hooks/pre-commit`·`pre-push` — 글로벌 `core.hooksPath`로 git 레벨에서 강제 |

git-hooks 설계:
- repo가 자체 `core.hooksPath`(husky 등)를 로컬로 설정한 경우 로컬이 우선 → 영향 없음.
- repo가 기본 `.git/hooks`를 쓰는 경우 훅이 로컬 훅을 **체이닝**하므로 기존 동작 보존.
- 우회: `GUARDRAILS_SKIP=1 git ...` 또는 `--no-verify` (사람의 의도적 우회만 — 에이전트는 차단 시 사용자에게 보고해야 함).
- git 훅은 ask(사용자 확인) 응답을 받을 수 없어 exit 1이 곧 하드 차단이다. 그래서 기본 보호 목록은
  Claude 훅(`protect_branches.py`)의 하드 목록과 동일하게 `master, main`만 유지한다 (D4) —
  develop/release/*는 Claude 훅 쪽 ask 흐름에서만 다룬다.

## 테스트

```bash
bash tests/run-tests.sh   # 213 cases (Claude 훅 206 + git-hooks 7)
```

## 설치

**Claude Code** (플러그인 훅 + user 스코프로 설치하면 모든 프로젝트 적용):
```
/plugin marketplace add https://github.com/chungyeong/my-ai-functions.git
/plugin install guardrails@my-ai-functions
```

**git-hooks만** (에이전트 무관, 머신 단위):
```bash
bash install-git-hooks.sh      # 제거: bash uninstall-git-hooks.sh
```

**Codex** (git-hooks 설치 + 글로벌 AGENTS.md에 규칙 블록 병합, 멱등):
```bash
bash codex/install.sh
```
