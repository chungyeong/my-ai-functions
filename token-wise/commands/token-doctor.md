---
description: Audit and maintain Claude environment optimization across all ~/.claude* profiles — detect drift in model/effort/skills/overrides/plugins and apply fixes only after user approval with quantified impact. Triggers: "토큰 진단", "오버헤드 줄여", "세션 무거워", "환경 점검", "최적화 유지되고 있어?".
argument-hint: "[--apply (after approval)] [profile path — default all ~/.claude*]"
---

Audit whether this machine's Claude environment is optimal. Args: $ARGUMENTS
Baseline reference: `docs/reports/effectiveness-review.md` and `docs/reports/baseline-20260721.md`.

## Rules (Failure Conditions)
1. **Quantified recommendations only** — state expected numerical impact for every item; omit unmeasurable advice.
2. **Approval gate** — report -> per-item user approval -> apply. Never skip approval even with `--apply`.
3. **Non-destructive** — move disabled skills to `skills-disabled/<date>/` instead of deleting; back up `settings.json.bak-<date>` before edits.
4. If blocked by auto-mode classifier, do not bypass — hand the command to the user.

## 1. Read-Only Audit (All Existing Profiles: `~/.claude`, `~/.claude-*`)

| Item | Check | Optimal Baseline | Impact of Drift |
|---|---|---|---|
| Default model | `settings.json` `model` | `opusplan` (Opus in Plan Mode, Sonnet in execution) or `sonnet` | Measured 22–36%+ cost / 3–5× quota burn — #1 single lever |
| Effort | `effortLevel` | `medium` (thinking bills as output; raise to `high` only when stuck) | Output tokens per session |
| Fixed tool context | `enableArtifact` + `env.ENABLE_TOOL_SEARCH` | `enableArtifact: false` (when unused) + `ENABLE_TOOL_SEARCH: "true"` (or `auto*`) | Artifact defs 38,645 chars + deferred MCP defs per request (apply via `/slim-context`) |
| statusLine | `statusLine` key + smoke test `echo '{}' \| bash <script>` | token-wise statusline registered | Context visibility |
| Leftover hooks | Unused SessionStart injections in `hooks` | None | Payload size × every session |
| Skill bloat | Count + frontmatter bytes (`awk '/^---$/{c++} c<2'`) + `history.jsonl` slash usage | Active skills only (~15 / ~7KB) | Bytes ≈ tokens × every session |
| Explore override | `agents/Explore.md` with `model: haiku` | Installed | 1/5–1/10 input rate per exploration dispatch |
| CLAUDE.md snippets | `# Core Instructions` (Language Decoupling + direct-read-first) + `# Compact instructions` (global single copy only) | Present | Lower output/thinking tokens, avoids subagent duplication & compact drift |
| Plugins | `plugins/cache/my-ai-functions/*` versions vs marketplace clone (`git log -1`) | All 5 installed & up-to-date | Missing bug fixes & token optimizations |
| Plaintext secrets | Token patterns in `settings.json` `env` | None | Security — **warn only, never auto-move** |
| Duplicate installs | Overlapping skills/plugins across profiles | Clean separation | Duplicate maintenance & context overhead |

## 2. Report (Korean, 1 Table)
`| 프로필 | 항목 | 현재 | 최적 | 판정 | 예상 효과 |`
- If all items pass, end with one line: `"최적 상태 유지 중"` (0 findings is valid).
- Note drift against `docs/reports/baseline-*.md` if present.

## 3. `--apply` (Approval Gate)
1. Number each drifting item and apply **only user-approved numbers**.
2. Per item: backup -> apply -> verify (`python3 -m json.tool` / smoke run) -> re-measure.
3. Append `## AFTER (<date>)` to the baseline doc with before/after figures.
4. Plugin install/update is interactive (`/plugin`); print exact commands for the user.

## 4. Periodic Effectiveness Check
- Check `stats-cache.json` model token share (higher sonnet/haiku share = working routing).
- Check `history.jsonl` recurrence of `"커밋 푸시"` / `"확실하냐"`.
- If metrics do not improve, recommend changing the approach rather than maintaining ineffective tools.
