# SDD: dev-pipeline 플러그인화 (설계 v2.1)

날짜: 2026-07-15 · 상태: 적대적 리뷰(finding 21건) + 구현 감사(3렌즈) + FIX 재감사 반영 완료 · v1 대비 델타는 §7, v2→v2.1 개정은 §8

## 1. 목표

기존 zip 배포 방식의 claude-dev-pipeline(헌법 CLAUDE.md + dev-pipeline 스킬 + 에이전트 5개)을
(a) Claude Code 플러그인(셀프 마켓플레이스)과 (b) Codex CLI 포트로 이중 패키징하여
전역 사용·팀 배포를 가능하게 한다.

**비목표**: 방법론 의미 변경. 페이즈 구조(0–7)·에이전트 역할 계약·티어 기준·리포트 포맷은 불변.
허용되는 수정은 ① 참조 문자열(네임스페이스·파일 경로), ② 사실 진술 현행화(구모델명·폐기된 CLI 동작),
③ 타깃별 실행 메커니즘 어댑테이션(디스패치 수단)뿐이다.

## 2. 산출물 트리

```
dev-pipeline-plugin/                   # git repo = 셀프 마켓플레이스
├─ .claude-plugin/
│  ├─ plugin.json                      # name: dev-pipeline, version: 2.0.0
│  └─ marketplace.json                 # owner: <team>, plugins: [{name, source: "./"}]
├─ skills/dev-pipeline/SKILL.md        # H 파이프라인 (참조 네임스페이스화)
├─ agents/                             # 5개: implementer(-lite), adversarial-reviewer(-lite), plan-auditor
├─ hooks/
│  ├─ hooks.json                       # SessionStart: cat constitution.md (plain stdout = 주입)
│  └─ constitution.md                  # Engineering OS v2 (버전 스탬프 + 충돌 우선순위 명문화)
├─ codex/
│  ├─ AGENTS.md                        # 헌법 Codex 어댑테이션 (managed block 마커 포함)
│  ├─ skills/dev-pipeline/
│  │  ├─ SKILL.md                      # Codex 서브에이전트 기반 파이프라인
│  │  └─ roles/                        # 5개 역할 계약 (agents/의 Codex 포트)
│  ├─ install.sh                       # ~/.agents/skills + AGENTS.md managed block, 멱등
│  ├─ install.ps1                      # Windows 동등물 (sh와 동일 상태머신)
│  └─ uninstall.sh                     # managed block + 스킬 제거
├─ specs/                              # 이 문서
├─ PARITY.md                           # 듀얼 포트 동기화 체크리스트
├─ CHANGELOG.md
├─ .gitattributes                      # eol 규칙 (§5)
└─ README.md                           # 한글: 설치 2모드·마이그레이션·튜닝·사내망·주의
```

## 3. Claude Code 플러그인 설계

### 3.1 헌법 주입 (finding #4, #5)
- `hooks.json` SessionStart → `cat "${CLAUDE_PLUGIN_ROOT}/hooks/constitution.md"`.
  plain stdout이 곧 컨텍스트(공식 문서 명시) — JSON 생성·jq·실행권한·CRLF 의존 전부 제거.
  `cat`은 PowerShell alias로도 동작, `${CLAUDE_PLUGIN_ROOT}`는 하니스가 치환.
- 서브에이전트 도달: 구 시스템에서 CLAUDE.md는 서브에이전트에도 로드됐다(문서 확인).
  검증 결과 SubagentStart는 JSON 출력이 필수(plain stdout 특례는 SessionStart 한정) —
  이스케이프·크로스플랫폼 실패 지점이 재발하므로 미채택. 델타 수용 근거: 방법론 자체가
  "서브에이전트는 payload만 본다"를 전제하고 에이전트 정의가 핵심 법칙을 자체 내장(감사 확인).
  PARITY.md '의도된 차이'에 기록.
- constitution.md 헤더: `# Engineering OS v2.0.0` 버전 스탬프(finding #16) +
  충돌 규칙 명문화(finding #7, #8): "프로젝트 CLAUDE.md/AGENTS.md의 명시 규칙이 이 헌법과
  충돌하면 프로젝트 규칙이 우선한다. 티어 임계값 등 노브 오버라이드는 프로젝트 문서에 명시."

### 3.2 참조 네임스페이스 통일 (finding #2)
- SKILL.md 본문·헌법의 에이전트 참조 전부 `dev-pipeline:implementer` 형식.
- SKILL.md의 "per CLAUDE.md tiers" → "per the Engineering OS constitution (session-injected)".
- 헌법의 "run dev-pipeline skill" → "run the `dev-pipeline:dev-pipeline` skill".
- 스킬 호출명 `dev-pipeline:dev-pipeline` 중복은 수용(설치명·방법론 용어 일관성 우선), README에 명기.

### 3.3 사실 진술 현행화 (finding #10)
- "Task calls cannot set a model"(현행 허위) → 정책 재표현: "Route by choosing the agent
  variant; never override the model per dispatch call."
- `opusplan`·구모델 핀(claude-sonnet-4-6) 참조 → 헌법은 "H 페이즈 0–1은 Plan Mode에서 설계"
  로 일반화, 구체 모델 구성·핀 권고는 README 튜닝 노브로 이동해 현행화(세션 모델 구성 항목 포함).
- 에이전트 frontmatter model 별칭(sonnet/opus/haiku)은 유지.

### 3.4 설치 모드 (finding #6, #7)
- 개인: `/plugin marketplace add <repo>` → `/plugin install dev-pipeline@dev-pipeline-marketplace`.
- 팀 강제: 프로젝트 `.claude/settings.json`에 extraKnownMarketplaces + enabledPlugins 커밋 —
  클론한 팀원 전원에게 자동 적용(구 zip의 팀 강제력 복원). 키 이름·형식은 공식 문서 검증 완료.
- 옵트아웃: `/plugin disable dev-pipeline@dev-pipeline-marketplace` README에 명기.

### 3.5 마이그레이션 (finding #3)
README 필수 섹션: 구 zip 설치 프로젝트에서 ① 루트 CLAUDE.md의 Engineering OS 블록 제거,
② `.claude/agents/{5개}` 제거, ③ `.claude/skills/dev-pipeline/` 제거 → 커밋.
잔재 검증 명령은 dev-pipeline 산출물(에이전트 5개 파일명·스킬 디렉토리·Engineering OS 블록)만
대상으로 한정 — 프로젝트 자체 에이전트/스킬 오탐 금지. 제거 전 플러그인 설치 금지 명시
(구 에이전트가 플러그인 에이전트를 silently override — 공식 문서 근거).

### 3.6 튜닝 노브 재정의 (finding #11)
- 공식 채널: 팀 마켓플레이스 repo를 fork/clone해 파일 수정 → version bump → `/plugin update`.
- 프로젝트별 수치 노브(티어 임계값, pre-pass ~400줄, FIX LOOP 상한 3): 프로젝트 CLAUDE.md에
  오버라이드 선언(§3.1 충돌 규칙이 이를 합법화).
- 프로젝트 `.claude/agents/`로 에이전트 파일 오버라이드는 비지원 명시(네임스페이스 참조와 충돌).
- 구 README 노브 보존: hook 승격(PreToolUse 차단·push 차단), `.claude/rules/` paths frontmatter,
  세션 모델 구성 권고 — README 튜닝 노브 절에 유지.

### 3.7 사내망·업데이트 (finding #12, #16)
README '사내망' 섹션: 문서화된 소스만 안내(git URL·GitHub shorthand·로컬 경로 — SSH URL은 공식 미문서화라
권장하지 않음, 로컬 클론 폴백을 1순위로), marketplace auto-update 비활성 유지(기본값) + VPN 단절 리스크,
수동 `/plugin update` 절차. 버전 확인법: 헌법 스탬프(세션에서 식별 가능) + plugin.json.

### 3.8 설치 후속 단계 복원 (finding #17)
README 설치 체크리스트: `specs/` 생성 · `.claude/tmp/` gitignore · 세션 재시작 ·
M급 스모크 테스트(TIER 선언·위임·리포트 포맷 확인 + 새 세션에서 헌법 주입 확인).

## 4. Codex 포트 설계

### 4.1 설치 목적지 (finding #1)
- 스킬: `~/.agents/skills/dev-pipeline/` (실측: codex 0.142.4의 유저 스킬 루트.
  `~/.codex/skills`는 스캔 대상 아님). repo 단위 배포 시 `<repo>/.agents/skills`도 안내.
- 검증 단계 필수: `codex debug prompt-input` 출력에서 **스킬 등록 라인**(`dev-pipeline/SKILL.md`)을
  확인 — 실패 시 명시 에러. 스킬 루트 경로나 'dev-pipeline' 단어 grep은 불충분(루트 인식 ≠ 스킬 인식,
  AGENTS.md 본문 오탐). SIGPIPE 방지를 위해 출력 캡처 후 herestring으로 grep(파이프 금지 —
  pipefail 환경에서 대용량 출력 시 141 오판, 재감사 실증).
  비표준 루트 오버라이드(CODEX_SKILLS_DIR) 시 검증은 경고로 강등(리허설·CI 지원).
  (스킬 미인식은 조용히 폴백되므로 검증 없인 침묵 실패)

### 4.2 역할 계약 (U1)
- `codex/skills/dev-pipeline/roles/{implementer,implementer-lite,adversarial-reviewer,adversarial-reviewer-lite,plan-auditor}.md`
  — agents/*.md의 포트: 페르소나·규칙·리포트 포맷 동일, Claude frontmatter 제거,
  "Codex 서브에이전트로 스폰됨 · payload 자기완결" 전제 명시.
- SKILL이 서브에이전트 스폰 시 payload에 역할 파일 경로를 포함(디스패치 payload 규격 유지).

### 4.3 격리·병렬 (finding #9, #14, U2)
- 기본 실행: in-session 서브에이전트(GA). 병렬 배치는 `agents.max_threads`(기본 6) 이하로
  청킹 — SKILL에 명시.
- 모델 라우팅: 서브에이전트는 세션 모델 상속이 기본. lite 계열의 저비용 라우팅은
  Codex에서 미보장 — 역할 계약(범위 제한)으로 대체하고 한계를 README에 명시.
- 하드 격리 옵션: `codex exec -m <model> -s read-only` 신규 세션. 단 세션 내부에서 실행 시
  샌드박스·승인 필요(자동 아님) — 사용자가 별도 터미널에서 돌리는 절차로 README에 문서화.
- 컨텍스트 격리 원칙(리뷰어는 구현 대화를 보지 않는다) 명문화: payload = diff·SDD·역할 파일만.

### 4.4 AGENTS.md 헌법 (finding #10, #15)
- managed block: `<!-- BEGIN dev-pipeline constitution v2.0.0 -->` … `<!-- END dev-pipeline constitution -->`
- install.sh: 마커 존재 → 블록 교체(멱등), 부재 → append, 기존 사용자 내용 보존.
  `~/.codex/AGENTS.override.md` 존재 시 경고(병합 전체가 무시되는 문서화된 우선순위).
- 마커 손상(BEGIN/END 짝 불일치 — 고아 BEGIN, 고아 END, 이중 BEGIN 포함. BEGIN 라인은 반드시
  `-->`로 끝나는 라인만 인정) → **파일 무수정 중단 + 수동 정리 안내**. install/uninstall/ps1
  세 스크립트가 동일한 라인 단위 상태머신 사용(sh↔ps1 로직 통일 — regex 방식 금지,
  본문 중간 마커 인용 문자열을 블록으로 오인 금지).
- uninstall.sh: 블록 제거 + `~/.agents/skills/dev-pipeline` 제거.
- install.ps1: Windows 동등물(finding #18).
- 헌법 블록 8KiB 이하 유지(32KiB 총예산 배려), "프로젝트 AGENTS.md가 근접 우선으로
  이긴다"는 Codex 규칙을 §3.1과 동일한 충돌 정책으로 문서화.

## 5. 공통

- `PARITY.md` (U3): 방법론 항목 ↔ Claude 파일 ↔ Codex 파일 대응표 +
  "방법론 변경 시 양쪽 트리 동시 수정 또는 사유 명기" 규칙. 타깃 간 의도된 차이
  (서브에이전트 도달성, lite 모델 라우팅)도 여기에 기록.
- `.gitattributes`: `* text=auto eol=lf` (CRLF 사고 차단) + `*.ps1 text eol=crlf`
  (PowerShell 5.1의 non-BOM UTF-8/LF 취급 문제 방어).
- CHANGELOG.md: Keep a Changelog 형식, v2.0.0 = 플러그인화.

## 6. 검증 계획

1. JSON 유효성: plugin.json / marketplace.json / hooks.json — `jq empty`.
2. 셸 문법: install.sh / uninstall.sh — `bash -n`; install.ps1은 pwsh 있으면 구문 검사.
3. 구조 검증: 공식 플러그인 디렉토리 규약 대조. `claude plugin validate` 실행(경고 0).
4. Codex 설치 리허설: `CODEX_SKILLS_DIR`·`CODEX_AGENTS_FILE` 오버라이드로 임시 디렉토리에
   설치 → 멱등성(2회 실행 diff 동일) · 사용자 내용 보존 · uninstall 복원 · 마커 손상
   엣지(T3–T5: END 삭제, 유사 마커, 접두사 비마커 라인) 무수정 중단 확인. 실환경(~/.agents)
   설치는 사용자 승인 후.
5. 스모크 테스트 절차를 README에 수록(실행은 설치자 몫).

## 7. v1 대비 델타 요약 (finding → 조치)

#1 스킬 경로→§4.1 · #2 네임스페이스→§3.2 · #3 마이그레이션→§3.5 · #4 inject.sh 삭제→§3.1 ·
#5 서브에이전트 도달→§3.1 · #6 팀 강제→§3.4 · #7 옵트아웃→§3.4 · #8 충돌 우선순위→§3.1 ·
#9 exec 샌드박스→§4.3 · #10 install 멱등→§4.4 · #11 튜닝 채널→§3.6 · #12 사내망→§3.7 ·
#13 허위 문장→§3.3 · #14 컨텍스트 격리→§4.3 · #15 32KiB/근접우선→§4.4 · #16 버전 스탬프→§3.1,§3.7 ·
#17 후속 단계→§3.8 · #18 Windows→§4.4 · U1 역할 계약→§4.2 · U2 동시 6→§4.3 · U3 드리프트→§5

## 8. v2 → v2.1 개정 (구현 감사 3렌즈 + FIX 재감사)

1차 감사(conformance FAIL·preservation PASS·scripts FAIL) finding → 조치:
- 설치 검증 대상 교정(스킬 루트 → 스킬 등록 라인) + 오버라이드 시 검증 강등 → §4.1, 스크립트 3종
- 마커 손상 시 무수정 중단·라인 앵커 → §4.4, 스크립트 3종
- README 보강: Codex 하드 격리 절차(codex exec, 별도 터미널) · 사내망 섹션 · repo 단위 `.agents/skills` 안내 ·
  lite 모델 라우팅 미보장 명시 · 마이그레이션 검증 명령을 dev-pipeline 산출물 5+1개로 한정
- 구 튜닝 노브 복원: hook 승격 · `.claude/rules/` paths frontmatter · 세션 모델 구성 권고
- SDD 자체 정정: SSH URL 권장 철회(§3.7 — 공식 미문서화), .gitattributes ps1 예외 명문화(§5)

FIX 재감사 잔존 2건 → 조치:
- install.sh 검증의 `printf | grep -q` 재파이프 SIGPIPE(재감사 실증: 64KB 초과 출력 시 결정적 오판)
  → herestring(`grep -qE … <<<"$OUT"`)으로 파이프 제거 (§4.1 반영)
- install.ps1이 고아 END·이중 BEGIN을 미검출(sh와 불일치) → regex 방식 폐기, sh와 동일한
  라인 단위 상태머신(무결성 검사 + 블록 제거)으로 재작성 (§4.4 반영)

기록: 2026-07-15 밤 구현 완료 직후 ~/Downloads 전체가 외부 요인으로 소실됨(레포 포함,
git 커밋 전이라 git 복구 불가). 전 파일을 세션 컨텍스트 + 리허설 사본에서 재구성했고,
이 개정판이 그 재구성본이다. 재발 방지: 재구성 직후 git 커밋 + 번들 백업.

호스팅 이관(2026-07-15): 개인 컬렉션 레포(github.com/chungyeong/my-ai-functions)의
dev-pipeline/ 하위로 이동. 마켓플레이스 정의는 컬렉션 루트로 승격(이름 my-ai-functions,
플러그인 source "./dev-pipeline") — §2의 "repo = 셀프 마켓플레이스"는 이 레이아웃으로 대체됨.
팀 배포 정본은 추후 다른 git 호스팅 이전 가능(URL 교체만 필요).
