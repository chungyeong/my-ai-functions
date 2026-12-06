---
description: Run adversarial review loop on current diff, verify findings at file:line, fix until 0 HIGH (--codex for cross-review). Triggers: "적대적 리뷰 받아", "리뷰 돌려", "codex랑 교차 검증".
argument-hint: "[base-ref=auto] [--codex] [--full] [--rounds=2]"
---

Run an adversarial review loop on the current diff. Args: $ARGUMENTS

## 1. Compute Diff
- Resolve the explicit base to a commit. Otherwise use the repository's default integration branch (remote default or an existing `main`/`dev-test` ref). If no default can be resolved, say that only local changes against `HEAD` are in scope. Reject an invalid or unrelated explicit base.
- Run `git merge-base <resolved-base> HEAD` and retain the printed commit ID in the task context. Use `git diff <merge-base-id> --` for the tracked working-tree snapshot. Use `git diff --name-only -z --` to find paths with unstaged edits. For those paths alone, inspect `git diff --cached <merge-base-id> -- <paths>` and label any staged hunks that differ from the working-tree snapshot. Omit duplicates from the review payload and cost estimate.
- Enumerate new files with `git ls-files --others --exclude-standard -z`, and include their reviewable contents without staging. List sensitive or binary files withheld from the payload. Count all included changes in the cost estimate. Exit only if both tracked snapshots and the new-file list are empty.

## 2. Cost Pre-Notice (Before Dispatch)
Print one line immediately before dispatch:
```
리뷰 규모: <diff 줄 수>줄 / <파일 수>개 · 예상 입력 ~<n>K 토큰(추정) · 라운드 상한 <n> · 모델 opus
```
- Estimate tokens from diff bytes (~4 bytes/token) and label as an estimate.
- If diff > 2,000 lines or round cap > 2, get user confirmation before dispatching.
- Post-hoc cumulative cost can be checked with `token-wise/tools/agent-cost.py`.

## 3. Dispatch Reviewer(s)
Default is `dev-pipeline:adversarial-reviewer` (opus·high). Add `dev-pipeline:test-integrity-reviewer` (opus·high) in parallel only when the diff adds/edits tests whose ability to catch a material regression is in doubt, or when `--full` is passed:

| Agent | Payload | Focus |
|---|---|---|
| `dev-pipeline:adversarial-reviewer` (opus·high) | diff + spec | Wrong behavior — bypass inputs (arg order, flag before verb, `=` form, empty/unicode, duplicate, concurrent, chaining), silent failure, boundaries, durability, security. Green suite is not evidence. |
| `dev-pipeline:test-integrity-reviewer` (opus·high) [conditional / `--full`] | diff test files + acceptance criteria | Break the implementation in a scratch copy (three highest-risk assertions) to prove assertions can fail. Green suite is the suspect, not evidence. |

- Conditional: add `dev-pipeline:conformance-reviewer` (sonnet·high) only when docs, versions, counts, mirrors, or cross-references changed and no repo mechanical check covers them (judgment disabled; run commands and report found/not-found). Run the mechanical check instead if one exists.
- Check that the index and worktree match their pre-review state. Preserve pre-existing edits.
- **Hard payload isolation**: pass only artifact + spec — never your reasoning, checks, or another reviewer's report.
- Include in every payload: *"Report only gaps affecting correctness or explicit requirements. No style, preference, or speculative suggestions."*
- Reject any PASS grounded on a green test suite.

## 4. Verify Findings (Orchestrator Direct)
- Verify each finding at `file:line`; reject non-reproducible ones as false positives with reasons.
- Dispatch `dev-pipeline:plan-auditor` (opus·high) (max 1 per run) only if there are disputed/UNVERIFIED findings, ≥3 findings across reviewers, or multi-module spec drift — never for 1–2 obvious bugs already confirmed at `file:line`.

## 5. --codex Cross-Review (Only If Requested)
- Try in order: (1) installed codex plugin review skill -> (2) `codex exec` clean session -> (3) omit and state in report.
- Run independently on the same diff (neither sees the other's report), then verify the union via step 4.

## 6. Fix Loop
- Fix verified findings (directly for ≤3 files, or via `dev-pipeline:implementer` for 2+ disjoint file sets). Re-review changed scope only when non-trivial/multi-file logic changed; verify localized 1–2 file fixes directly with regression tests and diff reading.
- Stop when verified HIGH+ = 0, or at max rounds (default 2) and report remaining open items.

## 7. Report (Korean, 1 Table)
`| # | 리뷰어 | 발견 | 심각도 | 검증 | 조치 |`
Include rejected false positives with reasons. Add one line each for `ATTACKED AND HELD`, `PROVED FAILABLE`, and `CLAIMS CHECKED`, plus final round count and status.
