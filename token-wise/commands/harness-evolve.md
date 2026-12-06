---
description: Offline, evidence-based harness refinement (Harvest -> Propose -> Probe -> Compose) inspired by Harness2 without online multi-run token overhead. Turns real session failures or token sinks into minimal, verified diffs to hooks, skills, rules, or scripts with anti-bloat pruning. Triggers: "하네스 개선", "방금 삽질 반영", "스킬 진화", "하네스 회고", "규칙 다듬어".
argument-hint: "[failure/session scope — omit to inspect current session or recent logs]"
---

Refine the agent harness (`rules`, `skills`, `commands`, `hooks`, `agents`, `scripts`, `CLAUDE.md`/`AGENTS.md`) from **observed failures or token waste**. Args: $ARGUMENTS

## Principles (Hard Guards)
1. **Evidence-only** — every proposal must cite an actual observed failure, retry loop, or token sink (current session, `git log`, `history.jsonl`, or `token-wise/tools/agent-cost.py`). Never invent speculative rules.
2. **Lowest-cost layer first** — prefer deterministic enforcement (`config` > `hook` / `invariant check` / `script` > on-demand `skill`/`command` > always-on policy). Keep always-on rules as the last resort.
3. **Anti-bloat (net-neutral bias)** — before adding lines, check whether an existing rule can be tightened, merged, or pruned. Never append endless rules.
4. **Cheap contrastive Probe (no $k$-run task replay)** — verify edits with a failure-reproducing fixture, unit test, `tests/check-invariants.sh`, or dry-run check. Never re-run full multi-turn tasks multiple times just to compare prose edits.
5. **Approval gate** — present at most 3 high-leverage proposals and apply only user-approved numbers.

## 1. Harvest (Observed Friction)
- Inspect the specified incident, current session mistakes, or recent project-scoped logs (`history.jsonl` / `git log` / `python3 "${CLAUDE_PLUGIN_ROOT}/tools/agent-cost.py" --project '*<current-repo>*' --since <YYYY-MM-DD>`).
- **Default scope**: restrict `agent-cost.py` to the current project (`--project`) and target date window (`--since`) so other projects' costs do not pollute the audit. Widen across all projects only when explicitly requested.
- Extract 1–3 recurring or high-cost failure modes; discard one-off flukes. If none warrant a harness change, report `"변경 불필요"` and stop.

## 2. Propose (Surgical Harness Diffs)
For each failure mode, draft:
- Root cause in the harness (missing guard, noisy/ambiguous rule, bad default, missing runbook check, over-eager subagent trigger).
- Target file and exact minimal edit (prefer English imperatives + Korean triggers/output).
- Pruning candidate (stale or duplicate lines to remove/merge) and expected net byte delta.
- Concrete Probe command/fixture that proves the edit catches the failure without false positives.

## 3. Approval Gate (Korean, 1 Table)
`| # | 실패 근거 | 대상·계층 | 변경 요약 | 검증(Probe) | 크기 변화 |`
Wait for the user to approve item numbers before editing any file.

## 4. Probe (Contrastive Verification)
For each approved edit:
1. Run the failure fixture/check **before** (or on unmodified logic) to confirm it reproduces the gap, then **after** to confirm it passes (plus a negative/decoy case to guard against false positives).
2. Run repository invariants (`bash tests/check-invariants.sh` if present) and affected test suites.
3. If the before-check already passed (unprovable edit) or the after-check fails/introduces false positives or bloat, revert that edit and report why.

## 5. Compose (Clean Integration & Report)
- Sync any dual/triple-target mirrors, version stamps, and `CHANGELOG.md` entries required by the repo.
- Report in Korean: applied items, probe results (before/after), net byte delta, and any skipped/reverted proposals.
