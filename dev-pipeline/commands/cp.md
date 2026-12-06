---
description: Verify required and relevant checks, then commit and push. Triggers: "커밋 푸시", "커밋해줘", "푸시해".
argument-hint: "[--no-push] [commit message]"
---

Execute the commit/push pipeline in order. **Stop on a failed gate. Before commit, leave changes uncommitted. After commit, stop before push.** Args: $ARGUMENTS

## 0. Pre-Check
- `git status --porcelain` + `git diff --stat` + `git diff --cached --stat` — exit with "변경 없음" only when status is empty.
- `git branch --show-current` — if on a protected branch (`master`/`main`/`develop`/`release/*`), stop and propose branching a feature branch.
- Exclude unintended files (secrets, large binaries, `.DS_Store`).

## 1. Prepare the Commit
- Update an existing `[Unreleased]` section when the project requires a changelog entry for the change. Stage only intended changes.
- After all staging, inspect `git diff --cached --check`, `git diff --cached --stat`, and the complete `git diff --cached`. The index is the commit artifact. If a staged path or hunk is not intended, stop and ask the user. Do not unstage or alter it on the user's behalf.
- Run `git write-tree` and retain the printed tree ID as `STAGED_TREE` in the task context after this inspection. If staging changes later, repeat this step and invalidate any reusable result tied to the earlier tree.

## 2. Pre-Commit Gates
Run project-required gates. Use existing tools for optional checks that cover the staged changes or affected build targets. For cosmetic changes, inspect the staged diff and run a focused syntax or formatting check only if relevant.

| Affected project | Optional checks |
|---|---|
| `build.gradle*` | `./gradlew detekt` -> `./gradlew test` (+ `koverVerify` if defined) |
| `go.mod` | `golangci-lint run` -> `go test ./...` |
| `package.json` | `tsc --noEmit` (if tsconfig exists) -> lint -> test (defined scripts only) |
| Hook scripts (`*.py`/`*.sh`) changed | `python3 -m py_compile` / `bash -n` + own test suite |

- Check output for **new warnings**.
- On failure, fix the logic — never weaken expectations or remove assertions.
- Reuse a passing result only when its command, relevant inputs and environment match and its `VERIFIED_TREE` equals `STAGED_TREE`. During verification, record the tree only if the checked files match it and no unstaged or untracked inputs affect the check. Run affected checks on the matching worktree when possible, or use an isolated snapshot of `STAGED_TREE` if there are conflicting edits. Always let required hooks run.
- For noisy output, keep the exit status and a short summary; inspect details on failure.

## 3. Commit
- Use provided message argument, or derive from diff following repo convention.
- Before committing, run `git write-tree` again and compare its output to the recorded `STAGED_TREE`; on mismatch, return to the final staging inspection and gate step.
- Inspect `git log -1 --stat` and compare `git rev-parse "HEAD^{tree}"` with `STAGED_TREE`. If the commit differs, stop and report the unexpected changes. Keep the commit available for inspection.

## 4. Push (Unless `--no-push`)
- Reuse the pre-commit results while `HEAD^{tree}` is still `STAGED_TREE`. If a relevant gate input changed, rerun only that gate. If HEAD changed, stop and report the mismatch before pushing.
- Run `git push`. If blocked by guardrails hook on a protected branch, do not bypass — report to the user.

## 5. Report (Korean, 1 Table)
`| 단계 | 명령 | 결과 |`
Record each executed command and pass/fail (+ cause), ending with commit hash and push status.
