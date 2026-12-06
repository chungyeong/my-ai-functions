---
name: harness-evolve
description: Offline, evidence-based harness refinement (Harvest -> Propose -> Probe -> Compose) inspired by Harness2 without online multi-run token overhead. Turns real session failures or token sinks into minimal, verified diffs to hooks, skills, rules, or scripts with anti-bloat pruning. Triggers: "하네스 개선", "방금 삽질 반영", "스킬 진화", "하네스 회고", "규칙 다듬어".
---

Refine the agent harness (`rules`, `skills`, `commands`, `hooks`, `agents`, `scripts`, `AGENTS.md`) from **observed failures or token waste** using an offline Harvest -> Propose -> Probe -> Compose loop.

## Principles (Hard Guards)
1. **Evidence-only** — every proposal must cite an actual observed failure, retry loop, or token sink (current session, `git log`, or project-scoped logs). Never invent speculative rules.
2. **Lowest-cost layer first** — prefer deterministic enforcement (`config` > `hook` / `invariant check` / `script` > on-demand `skill` > always-on policy). Keep always-on rules last.
3. **Anti-bloat (net-neutral bias)** — before adding lines, check whether an existing rule can be tightened, merged, or pruned.
4. **Cheap contrastive Probe (no $k$-run task replay)** — verify edits with a failure-reproducing fixture, unit test, `tests/check-invariants.sh`, or dry-run check. Never re-run full multi-turn tasks multiple times just to compare prose tweaks.
5. **Approval gate** — present at most 3 high-leverage proposals and apply only user-approved numbers.

## 1. Harvest
- Inspect the specified incident, current session mistakes, or recent repo history.
- If inspecting Claude/Codex cost logs (e.g. `agent-cost.py`), **restrict by default to the current project (`--project '*<repo-name>*'`) and target date window (`--since <YYYY-MM-DD>`)**; widen to all projects only if explicitly requested.
- Extract 1–3 recurring or high-cost failure modes; discard one-off flukes. If none warrant a harness change, report `"변경 불필요"` and stop.

## 2. Propose
For each failure mode, specify: root cause, target file/layer, minimal edit (English imperatives), stale lines to prune/merge (net byte delta), and a concrete Probe command/fixture.

## 3. Approval Gate (Korean, 1 Table)
`| # | 실패 근거 | 대상·계층 | 변경 요약 | 검증(Probe) | 크기 변화 |`
Wait for user approval of item numbers before editing.

## 4. Probe (Contrastive Verification)
For each approved edit:
1. Run the failure fixture/check **before** the edit (or on unmodified logic) to confirm it reproduces the gap, then **after** the edit to confirm it passes — plus a negative/decoy case to guard against false positives.
2. Run repository invariants (`bash tests/check-invariants.sh` if present) and affected test suites.
3. If the before-check already passed (unprovable edit) or the after-check fails/introduces false positives, revert that edit and report why.

## 5. Compose & Report (Korean)
Sync required mirrors, versions, and `CHANGELOG.md`. Report applied items, before/after probe results, net byte delta, and any reverted/skipped items.
