---
# Managed by my-ai-functions/dev-pipeline
name: dev-pipeline
description: Use for changes to auth or authorization, money, schema or data removal, concurrency, external API contracts, breaking public interfaces, or new runtime dependencies.
---

# dev-pipeline

First check for an H trigger based on behavior or contracts that actually change. If none applies, stop this workflow and use the direct L/M path in the installed policy. Use configured role routing where available; for Claude Code or Codex, read the bundled `runtime.md` when delegating. In Antigravity, use the native subagent tool with only the specified role, criteria, and artifacts. Restrict reviewers to read-only tools, with scratch-copy experiments run separately when needed. When isolation is unavailable, do the same checks directly and report that the review was self-run.

## 0. SPEC

Use the relevant approved SDD in `specs/`. If absent, an inline mini-spec suffices for a localized task, including a bug fix. Give expected behavior, risk boundaries, and deciding checks. For architectural or cross-module changes, record the contract in an SDD and obtain approval for unresolved scope or contract decisions. In every phase, "spec" can be a file reference or the exact inline text. If escalating from M, retain valid RED evidence and review the whole change.

## 1. PLAN

Keep a short list of changes, boundaries, and checks. Plan batches only if overlapping files or dependent interfaces require coordination. Use disjoint file ownership for parallel implementation. Give any implementer the spec, task, owned files, frozen interfaces, and verification commands.

## 1.5 PLAN REVIEW

Review the plan independently only when it changes a contract across modules, coordinates risky dependencies, or requires a difficult rollback. Send the spec and plan alone. Resolve UNCOVERED SDD and UNGROUNDED TASKS; turn material BLIND SPOTS into checks. Allow one rerun if a high-severity plan issue merits it.

## 2. TEST (red)

Use one focused regression or acceptance test per distinct missing behavior at the lowest meaningful boundary. Reuse existing tests that fail for the right reason. Include a bypass case when it would catch a plausible incorrect implementation that the representative case misses. Share fixtures or parameterize similar inputs. Record observed RED and the reason; report genuine verification limits.

## 3. IMPLEMENT (green)

Implement directly by default. Parallelize only when independent work has disjoint files and can save time. Verify affected scope after each batch. Reuse passing checks from the current task when their inputs and test environment still match. Run integration checks when changes interact, and rerun only failing checks while iterating on a fix. Keep existing assertions intact.

## 4. REVIEW

- Start with one adversarial-reviewer pass. Give it only the spec and diff; require a concrete failure scenario and file:line for findings, and ATTACKED AND HELD for material boundaries it checked.
- Add test-integrity-reviewer only for material doubt about a test's signal (e.g. complex mocks, suspected vacuous checks, or a critical boundary with weak RED evidence). Give it relevant tests plus the spec. In scratch, probe up to three suspect assertions. Treat PROVED FAILABLE as the result for the probed sample. Resolve demonstrated failures or MISSING BYPASS; report unprobed coverage separately.
- Prefer existing mechanical checks for conformance. Add conformance-reviewer only for unverified material claims. Inspect CLAIMS CHECKED and BOTH-DIRECTION SWEEPS. Forward SPOTTED leads only when relevant to review of a concrete risk.
- Keep reviewers read-only in the worktree. Compare worktree state before and after each independent review so existing changes stay intact.

## 5. AUDIT

Dispatch plan-auditor only for an unresolved material finding or plausible cross-module spec drift. Payload: spec, plan, diff, and relevant implementer reports and reviewer reports. Verify CONFIRMED and UNBACKED claims before acting.

## 6. FIX LOOP

Check each finding against code and spec. Fix confirmed defects and reuse or add a focused regression when needed. Re-review changed scope once if a material risk remains after fixes. At two review rounds or fix cycles, report any unresolved high-severity issue and stop integration.

## 7. GATE

Require relevant checks green, any repository-required checks green, no unresolved high-severity defects, and no known spec deviations. Run the broader suite once before integration when cross-module impact or repository requirements warrant it. Report what changed, checks run and outcomes, review mode, and open risks.
