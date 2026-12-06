# study-pack

원문 자료를 공부할 수 있는 학습 자료로 재가공하는 Claude Code 스킬이다. 원문 규모는 뉴스 1건부터 교육 과정 전체까지다. 원문이 원장이다. 요약본, 이전 산출물, 다른 에이전트의 노트는 증거로 쓰지 않는다.

## 설치

```
/plugin marketplace add https://github.com/chungyeong/my-ai-functions.git
/plugin install study-pack@my-ai-functions
```

Claude Code 전용이다. Codex 포트는 없다. 다른 플러그인에 의존하지 않는다. 서브에이전트는 내장 `general-purpose` 에이전트에 model(sonnet/opus)을 지정해 쓴다. 외부 도구는 PDF 검사에 poppler(`pdftotext`, `pdfinfo`, `pdftoppm`), PDF 렌더에 Chrome, 접촉 시트에 Pillow를 쓴다.

## 쓰는 법

"이 기사 공부할 수 있게 정리해줘", "이 논문 세 편으로 학습 자료 만들어줘", "이 강의 전체를 교재로 만들어줘"처럼 요청하면 스킬이 동작한다. 첫 단계에서 원문·독자·목표·출력 위치·등급을 확인한다.

| 등급 | 예 | 절차 |
|---|---|---|
| S | 뉴스·블로그 1건 | 원문 고정 → 주장 목록 → 노트 → 자체 대조 |
| M | 논문·보고서 몇 편 | + Sonnet 집필, Opus 원문 감사 1회, 검증 감사, HTML/PDF |
| L | 강의·교육 과정 전체 | + 주제 원장 독립 측정, 장별 병렬 집필, 묶음별 감사·수정, 원장 기계 정합 |

## 구성

```
skills/study-pack/
├── SKILL.md                      런북 (0 의뢰 확정 ~ 10 보고)
├── references/
│   ├── authoring-rules.md        집필 규칙 (인용·가상 표기·실행 상태·Markdown 부분집합·편집 방법)
│   ├── ledger.md                 주제 원장 스키마·분류(ADMIN/CONTENT/REPEAT)·COVERED 기준
│   └── dispatch-prompts.md       측정·집필·감사·수정 서브에이전트 프롬프트 원형
└── scripts/                      Python 3.10+, 표준 라이브러리 (contact_sheet.py만 Pillow)
    ├── build.py                  Markdown 부분집합 → 독립 HTML (목차·print CSS)
    ├── check.py                  구조 검사 (장 순서 1..N, 펜스, 표 열 수)
    ├── pdf_check.py              HTML 가시 문자 ↔ PDF 보존, 빈 쪽, 쪽 밖 단어, U+FFFD (poppler 필요)
    ├── regen_where.py            본문 쪽 인용으로 원장 where 포인터 재생성
    ├── contact_sheet.py          렌더한 쪽 PNG 접촉 시트
    └── tests/
```

스크립트 자체 검사:

```sh
python3 -m unittest discover -s skills/study-pack/scripts/tests
```

## 출처

CS329Z(스탠퍼드) 1–13강을 백엔드 개발자용 교재로 만든 세션(2026-11-05~09)의 절차와 실패를 정리했다. 그 세션에서 실측한 실패와, 각 실패에 둔 게이트는 다음과 같다.

| 실패(실측) | 게이트 |
|---|---|
| 이전 에이전트의 그림 판독 노트를 증거로 재사용 → 원문 재감사에서 HIGH 6 | 증거 규칙: 원문만 |
| 그림 전용 쪽에서 pdftotext가 빈 결과 | 추출 단어 수 검사 → 렌더 필요 목록 |
| 수정이 "applied"로 기록됐지만 미반영 1건 | `grep -cF` 반영 확인 |
| 문단 삽입 뒤 줄 포인터 93/220 어긋남 | `regen_where.py` 기계 재생성 |
| 텍스트 끝 form feed로 쪽 수가 1 크게 기록 | 쪽 수는 `pdfinfo` |
| 내용 있는 리캡 쪽이 공지로 분류돼 누락 | 제외 쪽 단어 수 스캔, 리캡=CONTENT |
| 셸 heredoc이 `$` 값을 삼킴 | 원고는 Edit 도구로만 편집 |
