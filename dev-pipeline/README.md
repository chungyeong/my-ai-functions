# dev-pipeline

Claude Code, Codex CLI, Antigravity App·CLI·IDE에 같은 L/M/H 정책과 H 스킬을 적용한다. L은 직접 수정 후 diff만 확인한다. M은 직접 수정하고 관련 기존 테스트나 직접 실행으로 확인한다. H에서만 스킬을 로드하고, 독립 정확성 리뷰와 위험에 따른 추가 검증을 수행한다. [동기화 규칙](PARITY.md)

## 작업 규모에 맞춘 기본 경로

| 요청 | 처리 |
|---|---|
| 화면 문구·안내 로그·주석 변경, 동작을 유지하는 이름 변경 | L. 수정한 diff를 확인하고 끝낸다. 구문이나 도구에 영향이 있으면 관련 검사만 실행한다. |
| 일반 기본값 조정이나 단순 분기 수정 | M. 직접 수정하고 관련 테스트 하나나 직접 실행으로 확인한다. 버그는 먼저 재현하고, 기존 테스트가 놓치는 회귀는 필요한 만큼만 추가한다. |
| 파서가 사용하는 문자열 변경 | 실제 입력·출력 계약에 따라 M 또는 H. 사람이 읽는 문구와 같은 기준으로 분류하지 않는다. |
| 승인 조건 변경, 데이터 마이그레이션 | H. 위험 경계가 바뀌므로 스킬을 적용한다. 같은 파일의 주석만 바꾸면 L이다. |

### 커맨드 · 런북 사용법 (Claude · Codex)

| 기능 | 호출 방법 / 예시 | 설명 |
|---|---|---|
| `/dev-pipeline:cp` | `/dev-pipeline:cp` · `/dev-pipeline:cp --no-push "fix: ..."` (Codex: `/cp`) | 스테이징 스냅샷 기준 필수·관련 게이트 확인(통과 결과 재사용) → 커밋 → 푸시 |
| `/dev-pipeline:adv-review` | `/dev-pipeline:adv-review` · `/dev-pipeline:adv-review main --full --codex` (Codex: `/adv-review`) | 기본 `adversarial-reviewer` 1종 실행 (`--full` 시 `test-integrity-reviewer` 추가, `--codex` 시 교차 리뷰, `--rounds=N` 기본 2) |
| `derive-from-source` | `"이 Confluence 문서 기준으로 DDL 뽑아줘"` (Codex: `$derive-from-source`) | 원본 버전 고정 → 추출 손실 대조 → 앵커 인용 → 미명시/모순 분리 |
| `bulk-scan` | `"전 레포에서 하드코딩 크리덴셜 찾아서 바꿔줘"` (Codex: `$bulk-scan`) | 픽스처 8종 선검증 → 레포별 적용·재스캔 → 미검증 항목 분리 집계 |

## 구성

```
.claude-plugin/                      # 플러그인 메타 (마켓플레이스 정의는 배포 레포 루트)
hooks/constitution.md                # 헌법 · SessionStart마다 자동 주입 (법칙·티어·리뷰 규칙만)
skills/dev-pipeline/SKILL.md         # H 티어 파이프라인(0~7 + 1.5 계획리뷰) · 트리거 시에만 로드
skills/derive-from-source/SKILL.md   # 외부 문서(Confluence 등)→스펙/DDL 파생 런북
skills/bulk-scan/SKILL.md            # 다중 레포 스캔·치환 런북 (픽스처 먼저)
agents/                              # Claude용 6개 역할 (model/effort 는 frontmatter 핀)
  plan-reviewer                      #   opus·high   · 구현 전 계획 공격(1.5 게이트) · read-only
  implementer                        #   sonnet·high · 구현/수정/테스트 · 병렬
  adversarial-reviewer               #   opus·high   · correctness — 잘못된 동작 사냥 · read-only
  test-integrity-reviewer            #   opus·high   · 테스트가 실패할 수 있는지 깨서 증명 · read-only
  conformance-reviewer               #   sonnet·high · 명시된 사실 기계 대조(판단 비활성) · 조건부 · read-only
  plan-auditor                       #   opus·high   · 정합성 + finding 재검증(오탐 제거) · 조건부 · read-only
codex/                               # Codex CLI 포트 (AGENTS.md 헌법 + 스킬 3개 + roles/ 계약 6개)
antigravity/install.py              # 공통 정책과 H 스킬을 Antigravity 전역 경로에 설치
```

설치 후 이름: 스킬 `dev-pipeline:dev-pipeline` · 에이전트 `dev-pipeline:implementer` 등 (플러그인 네임스페이스 — 이름 중복처럼 보이는 건 정상).

`derive-from-source` · `bulk-scan` 은 티어와 무관하게 **작업 형태**로 트리거된다 — 전자는 외부 문서를 원본으로 삼는 파생 작업(변환 손실·구버전 인용 사고 이력), 후자는 다중 레포 스캔·치환(탐지기 정규식 누락으로 전 레포 재스캔 사고 이력). 둘 다 원본/탐지기의 신뢰성을 **먼저 증명**하고 넘어가는 구조다.

## 설치 — Claude Code

### 개인 설치

```
/plugin marketplace add https://github.com/chungyeong/my-ai-functions.git
/plugin install dev-pipeline@my-ai-functions
```

세션 재시작 후 적용. `marketplace add`는 git URL·GitHub `owner/repo`·로컬 디렉토리 경로를 받는다 (사내망 주의사항은 아래 '사내망' 섹션).

### 팀 강제 (구 zip 방식의 "클론하면 전원 적용" 복원)

프로젝트에 `.claude/settings.json` 커밋:

```json
{
  "extraKnownMarketplaces": {
    "my-ai-functions": {
      "source": { "source": "url", "url": "https://github.com/chungyeong/my-ai-functions.git" }
    }
  },
  "enabledPlugins": {
    "dev-pipeline@my-ai-functions": true
  }
}
```

클론한 팀원이 세션을 열면 설치 동의 후 자동 활성화된다.

### 옵트아웃 / 제거

- 프로젝트 단위 비활성화: `/plugin disable dev-pipeline@my-ai-functions`
- 완전 제거: `/plugin uninstall dev-pipeline@my-ai-functions`

## 마이그레이션 — 기존 zip 설치 프로젝트 (필수 선행)

구 zip 잔재가 있으면 플러그인과 이중 적용된다: 프로젝트 `.claude/agents/`의 동명 에이전트가 플러그인 에이전트를 **조용히 override**하고(업데이트가 영원히 반영 안 됨), 구 CLAUDE.md 헌법과 주입 헌법이 이중 로드된다. **플러그인 설치 전에** 제거 커밋부터:

1. 루트 `CLAUDE.md`에서 Engineering OS 블록 제거 (다른 프로젝트 지침은 유지)
2. `.claude/agents/{plan-reviewer,implementer,adversarial-reviewer,test-integrity-reviewer,conformance-reviewer,plan-auditor}.md` 삭제
3. `.claude/skills/dev-pipeline/` 삭제
4. 4.0.0 이전에 있던 lite 에이전트 두 파일(`.claude/agents/*-lite.md`)도 남아 있으면 삭제

잔재 확인 (구 dev-pipeline 산출물만 대상 — 프로젝트 자체 에이전트/스킬은 무관):

```bash
ls .claude/skills/dev-pipeline/ 2>/dev/null
ls .claude/agents/{plan-reviewer,implementer,adversarial-reviewer,test-integrity-reviewer,conformance-reviewer,plan-auditor}.md 2>/dev/null
grep -l "Engineering OS" CLAUDE.md 2>/dev/null
```

(세 명령 모두 아무것도 출력되지 않아야 정상. 다른 에이전트·스킬 파일이 남아 있는 것은 문제없다.)

## 설치 — Codex CLI

```bash
./codex/install.sh        # macOS/Linux
./codex/install.ps1       # Windows PowerShell
```

하는 일: ① `skills/` 아래 **모든 스킬**(dev-pipeline·derive-from-source·bulk-scan)을 `~/.agents/skills/<이름>/`에 복사(**`~/.codex/skills`가 아님** — Codex는 그 경로를 스캔하지 않는다), ①b `prompts/*.md` 를 `~/.codex/prompts/` 에 복사해 `/cp`·`/adv-review` 커맨드를 만든다, ② Codex가 실제로 읽는 전역 지침 파일에 헌법을 managed block으로 병합(기존 내용 보존, 재실행 멱등), ③ Codex가 **각 스킬을 개별로** 등록했는지 검증. 스킬 미인식은 에러 없이 조용히 무시되므로 ③이 실패하면 반드시 원인을 잡고 넘어갈 것. `install.ps1` 도 동일 범위다.

- `~/.codex/AGENTS.override.md`에 지침이 있으면 그 파일에 병합한다. 없거나 내용이 비어 있으면 `~/.codex/AGENTS.md`에 병합한다.
- 제거: `./codex/uninstall.sh` (managed block과 스킬만 제거, 사용자 내용 보존)
- 재설치/업데이트는 설치 스크립트를 다시 실행한다. 현행 관리 블록과 이전 `DEV-PIPELINE GLOBAL POLICY` 관리 블록이 있으면 둘 다 새 정책으로 교체한다. 관리 블록 밖의 지침은 보존한다. 마커 짝이 손상된 경우 설치 전에 중단한다.
- 특정 레포에만 배포하려면 홈 대신 `<레포 루트>/.agents/skills/dev-pipeline/`에 스킬을 복사해도 된다 (Codex는 CWD→레포 루트→홈 순으로 스캔).
- Codex에 설정된 이름 있는 에이전트가 있으면 사용자·프로젝트의 라우팅 설정을 따른다. 배포되는 역할 파일은 검토 범위와 입력을 정의한다.

### Codex 하드 격리 리뷰 (선택)

기본 리뷰/감사는 인-세션 서브에이전트로 충분하다(payload에 role·diff·SDD만 담아 격리). 구현 대화가 전혀 오염되지 않은 리뷰가 필요하면 **별도 터미널에서** 새 세션으로 실행:

```bash
codex exec -m <리뷰용_모델> -s read-only \
  "ROLE: ~/.agents/skills/dev-pipeline/roles/adversarial-reviewer.md 를 읽고 그 계약대로, \
   SDD specs/<파일>.md 대비 아래 diff를 공격하라: $(git diff <범위>)"
```

세션 내부에서 `codex exec`를 스폰하는 것은 샌드박스·승인 정책에 막히므로 기본 경로가 아니다 — 반드시 사용자가 직접 실행한다. `-s read-only`로 리뷰어의 쓰기 권한을 봉인한다.

## 설치 — Antigravity App · CLI · IDE

저장소 루트에서 실행한다. Windows에서도 Python을 사용할 수 있다면 같은 파일을 `py`로 실행한다.

```bash
python3 dev-pipeline/antigravity/install.py
```

- `~/.gemini/config/rules/dev-pipeline.md`에 항상 적용되는 정책을, `~/.gemini/config/skills/dev-pipeline/SKILL.md`에 H 스킬을 설치한다. 이 경로는 Antigravity App·CLI·IDE에서 공통으로 사용한다. 재실행하면 설치기가 관리하는 두 파일이 갱신된다. 같은 경로의 별도 규칙이나 스킬은 보존한다. 두 파일을 준비한 뒤 교체하며, 규칙 교체가 실패하면 이전 스킬을 복원한다. [Antigravity 규칙](https://antigravity.google/docs/rules/) · [Antigravity 스킬](https://antigravity.google/docs/skills?app=antigravity)
- 설치 시 `--config-dir PATH`를 주면 다른 경로에 복사해 확인할 수 있다. 제거할 때는 위 두 설치 파일을 삭제한다.
- Antigravity는 사용 가능한 네이티브 서브에이전트 기능으로 독립 리뷰한다. 해당 기능을 쓸 수 없는 환경에서는 같은 기준으로 직접 검토하고 보고서에 명시한다. [Antigravity 서브에이전트](https://antigravity.google/docs/subagents?tab=cli)
- 기존에 프로젝트의 `.agents/skills/dev-pipeline/` 또는 별도 규칙 파일에 복사한 버전이 있으면 갱신한다. Antigravity CLI에서 기존 사용자 스킬 경로인 `~/.gemini/antigravity-cli/skills/` 또는 `~/.gemini/skills/`의 동명 스킬도 확인한다. 프로젝트 지침이 전역 설치보다 우선할 수 있다.

## 설치 확인

새 세션에서 표시 문구 수정(L), 단순 동작 변경(M), 인증·인가 동작 변경(H)을 각각 요청해 실행 경로를 확인한다. L/M에서는 H 스킬을 로드하지 않고, H에서만 스킬의 검증 절차를 적용한다. Claude는 플러그인 상태, Codex는 `codex debug prompt-input`, Antigravity는 설정의 **Skills & Rules** 또는 CLI의 `/skills`에서 설치 상태를 확인할 수 있다.

## 사내망

- `marketplace add`가 문서상 지원하는 소스는 git URL(HTTPS)·GitHub `owner/repo`·marketplace.json URL·로컬 디렉토리 경로다. SSH URL은 문서화돼 있지 않다 — 사내 git 인증이 번거로우면 **레포를 클론해 로컬 경로로 추가**하는 방식이 가장 확실하고 오프라인에서도 동작한다.
- 서드파티 마켓플레이스의 자동 업데이트는 기본 비활성 — 그대로 두는 것을 권장한다. 자동 업데이트를 켜면 VPN 단절 상태에서 갱신 실패 시 플러그인이 일시적으로 사라질 수 있다. 업데이트는 VPN 연결 상태에서 수동으로.

## 업데이트 · 버전

- 배포자는 공통 원본을 수정하고 Codex 복사본을 동기화한 뒤 정합성 검사를 실행한다. 버전·원본 경로는 [PARITY.md](PARITY.md)를 따른다.
- Claude는 `/plugin update dev-pipeline@my-ai-functions`로 갱신한다. Codex와 Antigravity는 저장소를 갱신하고 설치기를 다시 실행한다.
- 버전 확인: 세션에서 헌법 첫 줄 스탬프(`Engineering OS vX.Y.Z`)를 물어보거나 `plugin.json`의 version을 본다.

## 튜닝 노브

플러그인 파일은 읽기 전용 캐시에 설치되므로 **직접 편집은 튜닝 채널이 아니다.** 두 채널만 지원:

1. **팀 공통 튜닝** — 이 레포를 수정해 버전 bump 후 배포: H 트리거 목록(토큰↔안전 메인 노브), 작업당 상한(계획 리뷰 2회 · 리뷰 2라운드 · 수정 2회 · 감사 1회), agent frontmatter 모델·effort(`effort: low|medium|high|xhigh|max` — 핀하지 않으면 세션 `effortLevel`을 상속해 프로파일마다 리뷰 깊이가 달라진다. 모델 별칭은 full ID로 핀 가능 — 별칭은 기본 모델을 따라가므로 핀 없이는 신모델로 조용히 이동한다), reviewer/auditor의 Bash 봉인(tools에서 제거 → 오케스트레이터가 테스트 대행).
2. **프로젝트별 오버라이드** — 프로젝트 CLAUDE.md/AGENTS.md에 명시 선언 (헌법 첫 줄의 우선순위 조항이 허용): 예) `dev-pipeline 오버라이드: 결제 모듈 변경은 크기와 무관하게 H` · `dev-pipeline 오버라이드: 리뷰 라운드 상한 3`.

프로젝트 `.claude/agents/`에 동명 파일을 두는 방식의 에이전트 오버라이드는 **비지원** — 네임스페이스 참조와 어긋나 조용히 무효가 된다.

추가 노브:

- **hook 승격** (위반 실사례 발생 시) — 프롬프트 수준 규칙을 하드 게이트로 승격: ① H 트리거 경로(`auth/**`, `migration/**` 등) PreToolUse 차단 훅 ② 테스트 red 상태 push 차단 훅. 프로젝트 `.claude/settings.json` 훅으로 구현.
- **`.claude/rules/` 언어 파일에 `paths:` frontmatter** (예: `paths: ["**/*.kt"]`) — 해당 언어 작업 시에만 로드. 상시 고정비 절감 최대 항목.

auditor는 opus 유지 권장 — 오탐 판정 품질이 fix cycle 낭비를 막는다.

### 검증 비용

- L/M은 상시 정책만 적용한다. 파일 수와 줄 수만으로 H가 되거나 리뷰어가 추가되는 규칙은 없다.
- H는 배치마다 관련 테스트를 확인하고, 교차 영향이나 프로젝트 필수 게이트가 있으면 통합 전 넓은 테스트를 실행한다.
- 코드를 검토하는 리뷰어 2종(correctness·test-integrity) 중 H의 기본은 정확성 리뷰다. 테스트 무결성 리뷰는 실패 신호가 의심되는 경우, 정합성 리뷰는 기계 검사로 입증할 수 없는 중요한 주장에만 붙인다.
- 4.0.0 재설계 당시의 측정 근거에서는 등급 선언의 84%(32/38)가 H였다. [4.0.0 SDD](specs/2026-11-22-v4-redesign-sdd.md)
