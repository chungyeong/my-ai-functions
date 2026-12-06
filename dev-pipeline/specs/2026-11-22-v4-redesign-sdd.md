# dev-pipeline 4.0.0 재설계 SDD

상태: 확정 (2026-11-22 사용자 확인 — 등급 규칙 · M 구현 주체 · H 리뷰 구조) · 대상 버전 3.2.0 → 4.0.0

## 1. 목표

세션 모델이 강해진 지금, 모델에게 주는 지시와 절차를 줄인다.
독립된 맥락의 검토라는 핵심 가치는 남기고, 그 주변에 쌓인 문서와 단계를 걷어 낸다.

## 2. 근거

### 2.1 이번에 측정한 것 (2026-11-22)

대상: 2026-08-22 이후 수정된 세션 기록 203개. 그중 dev-pipeline 에이전트를 부른 세션은 33개다(시작일이 7월 중순인 긴 세션 포함).

| 항목 | 값 |
|---|---|
| 등급 선언 | H 32회 · M 5회 · L 1회 |
| 구현 호출 | 1,825회 (implementer 1,738 · implementer-lite 87) |
| 리뷰·감사 호출 | 3,183회 (구현의 1.74배) |
| 9월 4일 상한 도입 전 / 후 비율 | 1.97배 / 1.60배 |
| plan-reviewer 호출 | 791회. 상한 도입 후에도 세션당 중앙값 5회, 최대 105회 |
| 구현 없이 리뷰만 이어진 최장 구간 | 세션 중앙값 7회, 최대 177회 |
| 상위 6개 세션의 호출 | 전체 5,008회 중 3,885회 |
| 주입되는 헌법 크기 | 10,222바이트. 세션 시작과 압축 때마다 주입 |

### 2.2 읽히는 것

1. **거의 모든 작업이 H로 간다.** "불확실하면 높게, 내리기 금지" 규칙과 "M = 3파일 이하" 기준 때문이다. 등급 선언이 33개 세션에서 38번뿐이라, 등급은 작업마다가 아니라 세션에 한 번 정해지고 그 뒤 모든 변경이 전체 파이프라인을 탄다.
2. **글로 적은 예산 규칙은 비율을 못 잡았다.** 3.1.0의 "리뷰가 구현을 넘지 않는다"는 지켜지지 않았다. 단계 수를 줄여야 호출이 준다.
3. **리뷰어·게이트별 효과 자료가 없다.** `docs/`에는 호출 횟수와 과잉 리뷰 사고 기록만 있고, 어느 리뷰어가 확인된 결함을 얼마나 잡았는지는 측정된 적이 없다. 그래서 이 설계는 "효과가 입증된 것을 남긴다"가 아니라 "같은 일을 두 번 하는 단계를 없앤다"를 기준으로 삼는다.
4. **기계 검사가 판단형 리뷰보다 잘 잡은 사례는 있다.** 2026-08 조사에서 사람이 놓친 문서 규칙 5건을 `tests/check-invariants.sh`가 잡았다 (`docs/analysis/2026-08-dispatch-census.md`).

## 3. 범위

### 3.1 바꾸는 것

**A. 헌법 다이어트** — 10,222바이트 → 2,600바이트 이하 (구현 결과 2,107바이트).
규칙만 남긴다. 측정 근거 문단, 구호, Caveman 출력, 엔지니어링 기본값, 컨텍스트 규율, 병렬화 일반론, 모델·effort 라우팅 표는 뺀다. 근거는 `docs/analysis/`에, 역할별 모델은 에이전트 파일과 README에 이미 있다.

**B. 등급 규칙**

| | 3.2.0 | 4.0.0 |
|---|---|---|
| 단위 | 사실상 세션 | 작업마다 새로 분류 |
| L | 동작 변화 없음 | 같음 |
| M | 3파일 이하 · 단일 모듈 · H 트리거 없음 | 동작이 바뀌고 H 트리거가 없으면 전부 M (파일 수 기준 삭제) |
| H | 그 밖의 전부 | H 트리거에 닿을 때만 |
| 불확실할 때 | 높은 쪽 | M으로 하고 의심 지점을 보고에 적는다. 단, H 트리거에 닿으면 동작을 보존하는 변경이어도 H |
| 내리기 | 금지 | 다음 작업은 새로 분류한다. 작업 도중 트리거를 만나면 그 작업만 H로 올린다 |

H 트리거 목록은 그대로다: 인증·인가, 돈, 데이터 스키마·마이그레이션·삭제, 동시성, 외부 API 계약, 공개 인터페이스 변경, 새 의존성.

**C. M 등급 절차**

| | 3.2.0 | 4.0.0 |
|---|---|---|
| 구현 | `implementer-lite`(sonnet)에 위임 | 세션 모델이 테스트와 코드를 직접 쓴다. 서로 겹치지 않는 파일 묶음으로 나뉘는 큰 작업만 `implementer`에 나눠 맡긴다 |
| 리뷰 | `adversarial-reviewer-lite`(sonnet) | `adversarial-reviewer`(opus) 1회 |
| 감사 | 조건부 | 없음. 발견은 세션 모델이 `file:line`에서 직접 검증한다 |

**D. H 파이프라인**

| 단계 | 3.2.0 | 4.0.0 |
|---|---|---|
| 0 SPEC · 1 PLAN | 있음 | 같음 |
| 1.5 계획 리뷰 | 계획당 상한 3회 | 작업당 상한 2회 (첫 호출 + 재호출 1회, 계획을 다시 나눠도 초기화되지 않는다) |
| 2 TEST | confirm + bypass 테스트, 빨간 것 확인 | 같음 |
| 2.5 테스트 무결성 게이트 | 세션 모델이 구현을 일부러 깨서 증명 | 삭제. 같은 일을 4단계의 `test-integrity-reviewer`가 독립된 맥락에서 한다 |
| 3 IMPLEMENT | `implementer` 병렬 | 같음 |
| 4 REVIEW | 리뷰어 3종 병렬 + 400줄 초과 시 lite 사전 선별 | 리뷰어 2종 병렬(정확성 · 테스트 무결성). 정합성 리뷰어는 문서·수치·버전·미러 파일을 건드렸고 그것을 덮는 기계 검사가 없을 때만 추가. 사전 선별 삭제 |
| 5 AUDIT | 항상 | 조건부: 검증된 발견이 HIGH 이상이거나, 3건 이상이거나, 확인도 기각도 못 한 발견이 있을 때. 작업당 1회 |
| 6 FIX | 최대 3회 | 최대 2회 |
| 7 GATE | 있음 | 2.5 조건 삭제. 감사가 조건부가 되었으므로 "정합성 실패 없음"은 실행된 정합성 리뷰·감사·기계 검사 기준으로 본다 |

**E. 에이전트 8개 → 6개**
`implementer-lite`와 `adversarial-reviewer-lite`를 삭제한다. 남는 6개의 모델·effort 지정은 바꾸지 않는다.

**F. `/adv-review`**
기본 리뷰어를 D의 4단계와 같게 맞추고, 기본 라운드를 3 → 2로 내린다(헌법의 리뷰 상한과 어긋나 있던 것).

**G. 상한 한 줄로 통일**
작업당 계획 리뷰 2회 · 리뷰 2라운드 · 수정 2회 · 감사 1회. 상한에서 CRITICAL/HIGH가 남으면 멈추고 보고한다. "리뷰 호출이 구현 호출을 넘지 않는다"는 문장은 지운다(지켜지지 않았고, 단계 축소가 대신한다).

**H. 문서 사실 바로잡기**
- CHANGELOG에 빠진 3.0.0 · 3.1.0 · 3.2.0 항목을 커밋 기록으로 채우고 4.0.0을 추가한다.
- README의 "implementer는 opus(H)로 올라갔다"를 실제 지정(sonnet)에 맞춘다.
- 이번 측정을 `docs/analysis/2026-11-usage-census.md`로 남긴다(측정 스크립트 포함).

### 3.2 바꾸지 않는 것

- 역할별 모델·effort 지정 (사용자 결정: 구현 sonnet, 리뷰·감사 opus 유지)
- Law의 핵심: 스펙 우선, confirm + bypass 테스트, 테스트를 약하게 만들지 않기, 버그 수정은 재현 테스트부터
- 리뷰 격리 원칙: 리뷰어에게 스펙과 산출물만 주고 결론은 주지 않는다. 리뷰는 읽기 전용 전용 에이전트로만 보낸다
- `/cp`, `bulk-scan`, `derive-from-source`
- 다른 플러그인(guardrails, token-wise, study-pack)
- Claude·Codex 듀얼 타깃 구조와 PARITY 규칙

## 4. 새 헌법 전문 (안)

```markdown
# Engineering OS v4.0.0 (dev-pipeline plugin)

A user or project CLAUDE.md/AGENTS.md wins over this text where they conflict.

## Law
- Behavior change → spec first (SDD in `specs/`, or a mini-spec of ≤ 5 lines) → failing tests → code. Code↔spec conflict → stop and propose a spec amendment.
- Every acceptance criterion gets a confirm test and a bypass test: the input a plausible-but-wrong implementation lets through. "Must not happen" is tested by attempting it.
- See each new test fail before the code that satisfies it exists. Never weaken a test to make it pass.
- A bug fix starts with a regression test that reproduces the bug.

## Tier — classify each task, not the session
State `TIER: L|M|H — <reason>` per task. The next task is classified afresh.
- L — no behavior change (docs, comments, formatting, log text, local rename): edit, run the affected tests.
- M — behavior change with no H trigger: write the tests and the code yourself; dispatch `dev-pipeline:implementer` only for parts that split into disjoint file sets. Then one `dev-pipeline:adversarial-reviewer` on the diff → verify each finding at file:line → fix.
- H — touches auth/authz · money · data schema/migration/deletion · concurrency · external API contract · public interface · new dependency: run the `dev-pipeline:dev-pipeline` skill.

An H trigger makes the task H even when behavior is meant to stay the same. Unsure which tier → M, and name the doubt in the report. A trigger found mid-task → that task becomes H.

## Review
- Review and audit go only to the dev-pipeline reviewer agents (read-only), never `general-purpose`.
- Give a reviewer the spec and the artifact — never your conclusions or another reviewer's report.
- Caps per task: plan review 2 dispatches · review 2 rounds · fix loop 2 cycles · audit 1. At a cap with CRITICAL/HIGH open → stop and report the open items with options.
- Scaffolding that does not ship — verification scripts, plan documents, scratch harnesses — is not a review target.
- Never override an agent's model or effort per dispatch.
```

Codex용 `codex/AGENTS.md`는 같은 내용을 Codex 표기(`roles/<이름>.md`, spawn)로 옮기고, 역할 계약 위치와 병렬 상한(`agents.max_threads`) 두 줄을 더한다.

우선순위 문장에 "user"를 넣은 이유: 사용자 전역 규칙(예: 작은 수정에는 리뷰 파이프라인을 돌리지 않는다)이 M의 리뷰 1회보다 우선해야 한다.

## 5. 함께 바뀌어야 하는 곳

| 바뀌는 사실 | 파일 |
|---|---|
| 헌법 | `hooks/constitution.md`, `codex/AGENTS.md` |
| 단계 구성·상한 | `skills/dev-pipeline/SKILL.md`, `codex/skills/dev-pipeline/SKILL.md` (frontmatter description 포함, 두 파일 동일) |
| 에이전트 6개 | `agents/` 2개 삭제, `codex/skills/dev-pipeline/roles/` 2개 삭제, 남는 에이전트 본문의 lite·등급 언급 수정 |
| 리뷰어 수·이름 | `commands/adv-review.md`, `codex/prompts/adv-review.md`, `README.md`, `PARITY.md`, `.claude-plugin/plugin.json` 설명, 루트 `.claude-plugin/marketplace.json` 설명 |
| 개수 주장 | "8 role agents", "roles/ 계약 8개", 에이전트 트리, 삭제 로스터 2곳 |
| 버전 4.0.0 | `plugin.json`, `constitution.md` 1행, `AGENTS.md` 1~2행, `CHANGELOG.md` |
| 측정 문서 | `docs/analysis/2026-11-usage-census.md` 추가, `docs/README.md` 목록 |

### 불변식 검사(`tests/check-invariants.sh`) 변경

- **헌법 라우팅 매트릭스 검사 → 모델·effort 핀 재기술 검사**: 헌법에서 표가 빠지므로, 비교 대상을 "README 구성 트리와 `/adv-review`의 모델·effort 표기 ↔ 에이전트 frontmatter"로 옮긴다. 지정을 한쪽만 바꾸면 여전히 빨개져야 한다.
- **페이즈 범위 주장 검사**: 소수 페이즈가 1개인 표기(`0~7 + 1.5`)도 읽도록 고친다.
- **리뷰어 렌즈 수 검사**: 검사는 그대로 둔다. 문서의 열거를 기본 2종(correctness · test-integrity)으로 통일하고 conformance는 괄호 열거 밖에서 조건부로 적는다.
- 고친 검사 2개는 사본에서 일부러 어긋나게 만들어 빨개지는 것을 확인한다.

## 6. 수용 기준

| # | 기준 | 확인 방법 |
|---|---|---|
| 1 | `hooks/constitution.md`가 2,600바이트 이하 | `wc -c` |
| 2 | 헌법과 두 SKILL.md에 "Measured" 근거 문단이 없다 | `grep` |
| 3 | 에이전트 파일이 양쪽 타깃에 정확히 6개씩이고, `specs/`·`CHANGELOG.md`·`docs/` 밖에 `implementer-lite`·`adversarial-reviewer-lite` 언급이 없다 (README 마이그레이션 절의 `*-lite.md` 잔재 삭제 안내는 예외) | `ls`, `grep -r` |
| 4 | 두 SKILL.md의 단계 헤딩이 같고 2.5가 없다 | 불변식 검사 |
| 5 | 상한(2 · 2 · 2 · 1)이 헌법, 두 SKILL.md, `/adv-review` 양쪽, README에서 같다 | `grep` 대조 |
| 6 | `bash tests/check-invariants.sh`가 FAIL 0 | 실행 |
| 7 | 고친 검사 2개가 어긋난 사본에서 각각 FAIL을 낸다 | 사본 시험 |
| 8 | 버전 4곳이 4.0.0이고 CHANGELOG 최신 항목이 4.0.0 | 불변식 검사 |
| 9 | 남는 6개 에이전트의 모델·effort가 3.2.0과 같다 | `git diff` |

릴리스 뒤 확인할 목표(게이트 아님): 4주 뒤 같은 스크립트로 재측정해서 리뷰·감사 대 구현 비율이 1.0 이하인지, 등급 선언에서 M이 절반 이상인지 본다.

## 6.1 독립 리뷰 반영 (2026-11-22)

`adversarial-reviewer` 1회, 발견 13건(HIGH 1 · MED 8 · LOW 4)을 전부 반영했다.

- GATE에 기계 검사 green과 정합성 실패 없음 조건을 되살렸다
- 수정 뒤 재실행 범위를 페이즈 4–5로 하고 감사는 작업당 1회로 못 박았다
- 감사 조건의 "UNSURE"를 남은 계약이 실제로 내는 표기(UNVERIFIED, 확인도 기각도 못 한 발견)로 바꿨다
- 계획 리뷰 상한을 계획당이 아니라 작업당으로 통일했다
- H 트리거는 동작 보존 변경이어도 H이고, 등급이 불확실하면 M이라고 헌법에 적었다
- M에서 H로 올라올 때 이미 쓴 코드를 다루는 진입 규칙을 스킬에 넣었다
- Codex 헌법의 우선순위 문장이 같은 파일 안의 사용자 규칙도 포함하게 했다
- `adversarial-reviewer` 계약이 혼자 디스패치되는 경우(M)와 맞게 문구를 고쳤다
- `/adv-review`에 감사 1회 상한을 넣었다
- 불변식 검사: 모델 토큰에 full ID 허용, effort 허용값은 `|`가 있는 선언만 읽기, 페이즈 범위 주장은 파일마다 1곳 이상 요구

## 7. 위험과 한계

- **H에서 빠지는 것**: 2.5 단계, 상시 감사, 상시 정합성 리뷰, 사전 선별. 이들이 잡던 결함이 있었는지는 자료가 없어 알 수 없다. 재측정 때 사고 기록과 함께 본다.
- **"불확실하면 M"**: 위험한 변경이 M으로 분류될 수 있다. H 트리거 목록이 명시적이고, 작업 도중 트리거를 만나면 올리는 규칙으로 막는다.
- **M을 세션 모델이 직접 구현**: 세션 모델이 sonnet보다 비싸다. 대신 위임 문서 작성, 보고 읽기, 재작업 왕복이 없어진다. 어느 쪽이 싼지는 재측정으로 확인한다.
- **기존 프로젝트 문서**: 프로젝트 CLAUDE.md가 삭제되는 두 에이전트 이름이나 "3파일" 기준을 가리키면 어긋난다. 릴리스 전에 이 Mac의 프로젝트들을 검색해 목록을 보고한다.
- **효과 측정 공백**: 리뷰어별 확인된 결함 수를 남기는 장치는 이번 범위에 넣지 않았다.
