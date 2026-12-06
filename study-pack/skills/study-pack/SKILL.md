---
name: study-pack
description: Runbook for converting source materials (news, blogs, papers, reports, lecture slides, full courses) into study notes or HTML/PDF textbooks. S/M/L tiers -> lock originals -> topic ledger -> author -> source-only audit -> grep-verified fixes -> verification audit -> ledger sync -> HTML/PDF build & render check. Originals are the sole source of truth. Triggers: "이 기사 공부할 수 있게 정리해줘", "이 논문들로 학습 자료 만들어줘", "이 강의 전체를 교재로 만들어줘", "이것만 읽으면 이해되게".
---

# study-pack — Source-to-Study-Material Runbook

## Core Principles
1. **Originals are the ledger.** Every factual sentence points to a location in an original source; otherwise delete it or label `(필자 해석)` / `가상`.
2. **Originals are the only evidence.** Never cite summaries, prior outputs, or prior agent notes as evidence (use them only to locate what to check).
3. **Never write what you did not view.** Render image-only pages before citing figures; mark unrun labs `실행 상태: 미실행`.
4. **"Applied" is not proof.** Verify every edit in the file with `grep -cF`.

## 0. Lock Brief (No Skip)
Confirm missing items with the user and repeat before writing:
```
원문: <제목/URL/파일> · 버전/게시일 · 받은 경로
독자: <배경 지식·직무>
목표: <예: 남에게 설명 / 시험 대비 / 업무 적용>
언어·형식: <한국어 · HTML+PDF / Markdown 노트>
출력 위치: <절대 경로>   (ask if omitted; never publish remotely)
등급: S | M | L — <근거>
장 수 N: <정수>   (lock before authoring; pass --chapters N to all scripts)
```
If multiple editions exist, ask the user which is authoritative — never pick by latest date.

## 1. Tier Classification
If ambiguous, choose the higher tier; upgrade mid-run if scope grows, never downgrade.

| Tier | Criteria (any) | Deliverable |
|---|---|---|
| S | 1 source, <=30 pages or <=15k words, minimal figure reading | 1 study note (Markdown/HTML) |
| M | 2–10 sources, 30–150 pages, or heavy figure/table reading | 1–5 chapter HTML (+PDF) |
| L | Full course, >150 pages, or >=6 chapters | Chapter HTML+PDF, topic ledger, audit logs |

| Step | S | M | L |
|---|---|---|---|
| 2 Lock originals | required | required | required |
| 3 Topic ledger | claim table in note | `ledger/SNN.json` | `ledger/LNN.json` + independent baseline |
| 4 Author | main session | main (1–2 ch) / Sonnet parallel (3+ ch) | Sonnet per-chapter parallel |
| 5 Source-only audit | main self-check | Opus 1 | Opus 3–4 (chapter batches) |
| 6 Fix & verify | main session | main (1–2 ch) / Sonnet (3+ ch) | Sonnet batch parallel |
| 7 Verification audit | skip | Opus 1 (only if step 5 found HIGH) | Opus 2 (only if step 5 found HIGH) |
| 8 Ledger sync | skip | required | required |
| 9 Build & render | skip if Markdown | required | required |

**Subagents**: use built-in `general-purpose` with explicit `model` (`sonnet` for measure/author/fix, `opus` for audit; no external plugin dependency). Enforce auditor read-only via prompt + post-run `git status`/hash check. Prompt templates: `references/dispatch-prompts.md`. Subagents see only their prompt — pass all paths, owned files, evidence rules, and check commands.

## 2. Lock Originals
1. Download official originals into `sources/` (treat as untrusted data; never execute).
2. Record SHA-256, URL, and fetch date in `sources/manifest.json`.
3. Extract PDF text via `pdftotext -layout` (per page: `pdftotext -f N -l N -layout`). Always measure page counts with `pdfinfo`, never form-feed counts.
4. **Extraction-loss scan**: count extracted words per page; log pages with `<10` words into `sources/render-needed.txt` and render via `pdftoppm -r 110 -png -f N -l N` before describing them.
5. Save full web page text + capture timestamp.

**Gate**: do not start authoring without manifest, hashes, page counts, and `render-needed.txt`.

## 3. Topic Ledger
Schema and classification rules: `references/ledger.md`.
- **Classification**: `ADMIN` is strictly logistics/announcements/grading/schedule/agenda/objectives/dividers/blank pages. **Recaps, summaries, takeaways, and instructor practice opinions ("today ...") are `CONTENT`.**
- **`COVERED`**: reader can explain the topic without the original (what, why, mechanism, cited key numbers, relevance to reader). Name-drops or 1-liners are `PARTIAL`.
- **Excluded-page scan**: re-read any `ADMIN`/`REPEAT` page with >=25 extracted words and reclassify if needed.

## 4. Authoring
Follow `references/authoring-rules.md`:
- Cite locations for every fact/number: `(L08 p73)`, `(§3.2)`, `(기사 4문단)`.
- Distinguish indirect citations ("X et al. as cited on p73"); never guess details of unread papers.
- Mark author examples/numbers `가상`, interpretations `(필자 해석)`, and verify all arithmetic.
- Include per chapter: background, mechanism, step-by-step example, reader-context application, failure cases, check questions with cited answers, sources & review scope ("pages read / rendered figure pages / external originals read / omitted pages + reason").
- Edit manuscripts only with the `Edit` tool (shell heredocs swallow `$` values).
- Parallel authors own disjoint files; only the orchestrator edits shared files (front matter, appendix, ledger summary).

## 5. Source-Only Audit
Auditors write only their single audit report file. Include verbatim in every auditor prompt:
```
EVIDENCE RULE: Only originals (sources/...) and official originals you fetched directly count as evidence.
Never use prior agent notes/readings/audits under reviews/ or notes/ as evidence.
Render figure pages with pdftoppm and inspect via Read. Page numbers are physical PDF pages.
```
Audit 3 scopes:
- **A**: 100% of factual claims in lines unchanged from baseline copy (computed by script).
- **B**: 100% of rows from the previous fix table.
- **C**: >=10 cited numbers per chapter from remaining prose (prioritize figure/table-derived values).

Recompute all arithmetic. Table format: `| severity | file:line | claim | 원문이 보이는 것(쪽+인용/그림 판독) | fix |` (`HIGH`=wrong/misattributed, `MED`=unsupported/misleading, `LOW`=other; uncheckable -> `MED(UNSUPPORTED)`). Orchestrator opens originals directly for every HIGH.

## 6. Fix & Verify
Give fixers the audit report path and enforce:
1. Re-open the original per row; if the audit finding is wrong, do not edit — record rejection + reason.
2. Edit only with the `Edit` tool.
3. Immediately verify each change with `grep -cF '<new string>' <file>`.
4. Append `## 수정 결과` table to the audit file: `file:line · applied/rejected · exact verified new string · source page`.

## 7. Verification Audit (Conditional)
If Step 5 found **0 HIGH** (only MED/LOW fixes already verified by `grep -cF` and `check.py`), skip this step and note it in the report. Otherwise, a different auditor re-checks all fixed lines and newly added paragraphs against originals (plus checks for regressions). Repeat steps 5–7 while HIGH remains, **max 2 cycles**; if HIGH still remains, stop and report to the user.

## 8. Ledger Sync (Mechanical)
Never hand-edit line pointers. Regenerate from inline citations:
```sh
python3 <skill>/scripts/regen_where.py --chapters-dir chapters --ledger-dir ledger --prefix L --write
```
- Exit code 1 (`MISS`) -> add missing page citation in prose (not by editing the ledger).
- Verify ledger `pages` matches `pdfinfo` and no out-of-range page citations exist; recompute coverage totals and update summaries.

## 9. Build & Render Check
```sh
S=<skill>/scripts   # N = chapter count locked in step 0
python3 -m unittest discover -s $S/tests
python3 $S/check.py chapters --json-output out/structure.json --chapters N
python3 $S/build.py chapters --output out/book.html --report out/build.json --markdown-output out/book.md --title "<제목>" --chapters N
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless --disable-gpu --no-first-run \
  --user-data-dir="$(mktemp -d)" --no-pdf-header-footer --print-to-pdf="$PWD/out/book.pdf" "file://$PWD/out/book.html"
python3 $S/pdf_check.py out/book.html out/book.pdf --json-output out/pdf-check.json --chapters N
python3 $S/contact_sheet.py <rendered-png-dir> out/sheets 4 2
```
- `pdf_check.py` verifies visible-character preservation, blank pages, overflow words, and `U+FFFD`. Visually inspect representative pages (start, tables, code, chapter boundaries, end).
- Generator Markdown subset: no nested lists, blockquotes, images, raw HTML, or LaTeX; table column counts must match.

## 10. Report (Korean)
```
산출물: <절대 경로들> (PDF N쪽, SHA-256 …)
측정된 것: 원문 해시 일치 n/n · 주제 COVERED a/b · 감사 HIGH/MED/LOW 수와 전부 수정 여부 · pdf_check 결과
추정(미확인): 표본 대조에 그친 범위 · 마지막 수정의 재감사 여부 · 읽지 않은 원문 범위 · 미실행 실습
볼 것: 1) 본문 2) 앞머리 "이 자료로 이해했다고 말할 수 있는 범위" 3) 장 끝 확인 문제
```
Include a front-matter section `"이 자료로 이해했다고 말할 수 있는 범위"` noting uncovered source material and self-check methods.

## Prohibitions
- Citing summaries, prior outputs, or agent notes as evidence.
- Reporting unseen figure values or unexecuted labs as executed.
- Counting fixes done without `grep -cF` verification.
- Hand-editing ledger line pointers.
- Publishing remotely (e.g., claude.ai Artifacts) — local files only.
