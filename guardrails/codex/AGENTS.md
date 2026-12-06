<!-- BEGIN guardrails rules v0.3.2 -->
# Guardrails v0.3.2 (Codex port)

Git hooks (`pre-commit`/`pre-push`) mechanically enforce these rules; this block prevents wasted attempts before hook rejection.

- Never commit directly on protected branches (`master`/`main`) — create a feature branch first.
- Never push directly to protected branches — push, deploy, and merge require user approval.
- `develop` and `release/*` are not hard-blocked by git hooks (deployment trigger branches), but always confirm intent with the user before committing or pushing there.
- Never store secrets (tokens, keys, private keys) in files, repos, or memory — inject via env vars, credential helpers, or CI masked variables, and record only variable names.
- After subagent or parallel work finishes, verify with `git status --porcelain` and `git log @{u}..HEAD --oneline` for unexpected commits or pushes.
- If a hook blocks an action, never bypass it — report to the user (legitimate overrides are run directly by the user with `GUARDRAILS_SKIP=1`).
<!-- END guardrails rules -->
