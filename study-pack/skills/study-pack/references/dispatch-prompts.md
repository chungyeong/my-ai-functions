# Subagent Dispatch Prompt Templates

Fill `<...>` and send via the `Agent` tool. Use absolute paths (subagents cannot see this conversation). Keep return payloads short; write details to files.

| Role | `subagent_type` | `model` | Write Scope |
|---|---|---|---|
| Measure | `general-purpose` | `sonnet` | Ledger files only |
| Author | `general-purpose` | `sonnet` | Owned chapter + owned ledger |
| Audit | `general-purpose` | `opus` | Single audit report file |
| Fix | `general-purpose` | `sonnet` | Owned chapters + audit `## 수정 결과` |

`general-purpose` has full tools; write scope is enforced by the `OWNED` line plus orchestrator post-checks (`git status` or `shasum -a 256`). Put `READ-ONLY: write nothing except the audit report file` on line 1 of auditor prompts. Partition parallel chapters disjointly; never grant ownership of shared files (front matter, appendix, ledger summary).

## Common Block (Include in Every Prompt)
```
PROJECT: <absolute workspace path>
ORIGINALS: <original files, e.g. sources/lectureNN.pdf (SHA-256 manifest: sources/manifest.json)>
EVIDENCE RULE: Only ORIGINALS and official originals you fetched directly (arXiv/official docs) count as evidence.
  Never use prior agent notes/readings/audits under reviews/ or notes/ as evidence (locate-only).
READING: Extract page text via `pdftotext -f N -l N -layout <pdf> -`. If empty/garbled, render via
  `pdftoppm -r 110 -png -f N -l N <pdf> <SCRATCH>/<id>-pNNN` and inspect with Read. Use physical PDF page numbers
  and `pdfinfo` for page counts. Render list: sources/render-needed.txt
RULES: <skill>/references/authoring-rules.md
```

## Measure (Tier L, Pre-Authoring)
```
<Common Block>
TASK: Partition <lectureNN> into topics and grade whether <chapters/NN.md> covers each topic standalone into
  <ledger/LNN.json>. Follow <skill>/references/ledger.md (recaps/summaries/takeaways/practice opinions = CONTENT;
  render image-only pages from render-needed before grading).
OWNED: <ledger/LNN.json>, <ledger/LNN.md>
RETURN <=10 lines: topic count, CONTENT COVERED/PARTIAL/MISSING counts, rendered page list.
```

## Author (Enrichment)
```
<Common Block>
TASK: Bring all PARTIAL/MISSING topics in <ledger/LNN.json> to COVERED (per ledger.md).
  Reader: <brief reader profile>. Goal: <brief goal>.
  Add cited check questions/explanations per major new topic.
  Update ledger status/gap (leave `where` for orchestrator regeneration).
  Update chapter Sources with pages read, rendered figure pages, and external originals read.
OWNED: <chapters/NN.md>, <ledger/LNN.json>
CHECK: `python3 <skill>/scripts/check.py <chapters> --json-output <SCRATCH>/s.json --chapters <N>` passes.
RETURN <=15 lines: sections added, status transitions, shifted section numbers, external originals read.
```

## Source-Only Audit
```
READ-ONLY: write nothing except <reviews/auditK-<batch>.md>.
<Common Block>
TASK: Audit <chapters/NN.md ...> against originals only.
SCOPE:
  A. 100% of factual claims in lines unchanged from <baseline/chapters/NN.md> (script-computed).
  B. 100% of rows in <prev-audit> `## 수정 결과` (locate-only; compare current prose against originals).
  C. >=10 cited numbers per chapter from remaining prose (prioritize figure/table-derived values; open figures).
  Recompute all arithmetic in A & B.
REPORT: Per-chapter summary (A/B/C checked, error counts) +
  `| severity (HIGH=wrong/misattributed, MED=unsupported/misleading, LOW) | file:line | claim | 원문이 보이는 것(쪽+인용/그림 판독) | fix |`.
  Unverifiable claims -> MED(UNSUPPORTED).
RETURN <=20 lines: totals and HIGH/MED list (file:line + 1 line).
```
For verification audits (step 7), replace SCOPE with: all prior `## 수정 결과` rows + newly written paragraphs (line list) + 10 random ledger `where` entries.

## Fix
```
<Common Block>
TASK: Process HIGH/MED/LOW rows in <reviews/auditK-<batch>.md>.
  Re-open the original first per row; if wrong, do not edit — mark rejected with reason.
  Edit via Edit tool only (no heredoc/sed/python writes).
  Verify each edit immediately via `grep -cF '<new string>' <file>`; never mark applied if unverified.
  Do not renumber sections or edit ledger `where`.
OWNED: <chapters/NN.md ...>, `## 수정 결과` section at end of audit file
CHECK: `check.py <chapters> --chapters <N>` + script unit tests pass.
REPORT: `## 수정 결과` table — file:line · applied/rejected · exact verified new string · source page.
RETURN <=12 lines.
```

## Orchestrator Responsibilities
- Open originals directly (including rendered PNGs) for every audit HIGH.
- Update shared files: front matter scope section, ledger summary, source appendix.
- Run `regen_where.py --write`, recompute ledger totals, build/render/`pdf_check`, visually inspect representative pages.
- Snapshot `sources/baseline-<date>-<stage>/` at each stage for subsequent Scope A/B computation.
