# Changelog

형식: [Keep a Changelog](https://keepachangelog.com/ko/1.1.0/) · 버전: [SemVer](https://semver.org/lang/ko/)

## [Unreleased]

## [1.1.0] - 2026-12-03

### Changed
- `study-pack` 스킬 및 `references/` 3종(`authoring-rules.md`, `dispatch-prompts.md`, `ledger.md`) — 지침 본문을 간결한 영어 명령문으로 전환하고 서두 배경 산문을 축약(한국어 트리거·교재 표기 규약·보고 형식과 모든 게이트·명령 보존). Tier M 1~2장은 메인 세션 직접 집필·수정(3장+ 병렬만 Sonnet 서브에이전트), Step 5 표본 장당 10개, Step 5 HIGH 0건 시 Step 7 검증 감사 스킵으로 조정

## [1.0.0] - 2026-11-09

### Added
- `study-pack` 스킬 — 원문을 학습 자료로 재가공하는 런북. S/M/L 등급, 원문 고정(해시·추출 손실·렌더 필요 목록), 주제 원장, 집필, 원문 전용 감사, 수정 반영 확인(`grep -cF`), 검증 감사(최대 2회), 원장 정합, 빌드·렌더 검사, 보고 형식.
- references: `authoring-rules.md`, `ledger.md`, `dispatch-prompts.md`.
- scripts: `build.py`, `check.py`, `pdf_check.py`, `regen_where.py`, `contact_sheet.py` + 단위 테스트. 장 수(`--chapters N`)와 HTML 제목(`--title`)을 인자로 받는다.
