---
description: Slim per-request fixed context in settings.json — disables Artifact tool (enableArtifact:false) and enables deferred MCP loading (env.ENABLE_TOOL_SEARCH=true). Preview -> user approval -> backup & apply. Triggers: "Artifact 도구 꺼줘", "고정 컨텍스트 줄여", "도구 정의 줄여", "MCP 도구 줄여", "시작 컨텍스트가 크다".
argument-hint: "[profile path — default $CLAUDE_CONFIG_DIR or ~/.claude] [--artifact-only | --tool-search-only]"
---

Apply fixed-context slimming settings to the profile's `settings.json`. Args: $ARGUMENTS

## What It Changes
1. Top-level `"enableArtifact": false` — removes Artifact tool definitions (measured: 38,645 chars saved per request; total tool defs 74,575 -> 34,798 chars).
2. `env.ENABLE_TOOL_SEARCH = "true"` — defers MCP tool definitions until searched instead of loading all schemas on every request. (Preserves existing `"true"`, `"auto"`, or `"auto:<N>"`.)

Optional scope flags: `--artifact-only` or `--tool-search-only`.

## Trade-offs (State Before Asking Approval)
- `enableArtifact: false` disables claude.ai Artifact publishing (`Artifact`, `ArtifactComments`, `ArtifactData`) and Artifact MCP servers. For profiles that need Artifacts, use `--tool-search-only`.
- `ENABLE_TOOL_SEARCH=true` adds a lightweight tool-search step when first calling a deferred MCP tool.

## Rules (Failure Conditions)
1. **No unapproved edits** — show preview first; run `--apply` only on user-approved profiles.
2. **Never hand-edit** — always use `slim-settings.py` (handles backup, permissions, symlinks, atomic write, JSON re-parse).
3. **Never hide errors** — if exit code is 1, report stderr verbatim and stop.

## Steps
1. **Preview** (read-only):
   ```bash
   python3 "${CLAUDE_PLUGIN_ROOT}/tools/slim-settings.py" <profile-path> [scope-flag]
   ```
   Omit path to use `$CLAUDE_CONFIG_DIR` or `~/.claude`. Run per profile if multiple (`~/.claude-*`).
2. **Report** (Korean) — show planned diffs per profile or "이미 적용돼 있다". Exit if all are already applied.
3. **Approval** — confirm which profiles and options to apply.
4. **Apply**:
   ```bash
   python3 "${CLAUDE_PLUGIN_ROOT}/tools/slim-settings.py" <profile-path> [scope-flag] --apply
   ```
   Report the backup path from stdout.
5. **Post-note** — takes effect on the next interactive session (headless `claude -p` never loads Artifact defs). Revert by deleting the added keys or restoring the backup.
