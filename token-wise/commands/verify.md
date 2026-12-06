---
description: Runtime verification against design intent — prove what must work works and what must not happen is refused via live execution observation (not static checks or re-running unit tests). Triggers: "확실하냐", "검증해봐", "제대로 되냐".
argument-hint: "[intent/scope — inferred from diff and conversation if omitted]"
---

Verify recent changes via **live runtime observation**. Args: $ARGUMENTS

## Principles (Violation Invalidates Verification)
- **Verify = runtime observation.** Run the actual app/tool through the real changed path and capture observed output.
- Re-running test suites, type-checks, or static greps is CI, not verification.
- Importing and calling an internal function is not verification — observe at the real user/system boundary (CLI/HTTP/UI/agent).
- **Capture, not claims.** Paste commands, outputs, response bodies, or screenshots as evidence.

## 1. Lock Change Scope
```bash
git diff @{u}.. --stat 2>/dev/null || git diff HEAD --stat
```
Diff is ground truth; any mismatch with conversation claims is itself a finding.

## 2. Declare Behavior Contract Table (Before Running)
Derive from user intent / spec / diff:
`| # | 되어야 하는 것 | 안 되어야 하는 것 | 확인 방법 (실행할 명령/조작) |`
- If intent was inferred from diff, label it **"내 해석"**.
- Every "must NOT happen" row must be **attempted** to observe refusal/non-occurrence.

## 3. Drive the Real Surface
- CLI/script -> execute command · API -> send real HTTP (`curl`) · Web UI -> drive browser · k8s -> deploy to dev & hit · Prompt/agent -> invoke agent.
- If runnable surface is unavailable (missing env/build failure), report **BLOCKED + exact blocker** — never guess PASS.

## 4. Observe & Probe
- Execute every table row and capture command + concise raw output.
- **At least 2 boundary probes** outside the contract: empty input, bad input, duplicate run, consecutive run, wrong order, concurrency. Log probes that find nothing as coverage evidence.
- Never run destructive paths (delete/send/prd) live — use dry-run/dev and label as `"미실행 경로"`.
- Isolate noisy outputs (large test suites/logs) via the `digest` agent so raw logs stay out of main context.

## 5. Report (Korean)
```
## 검증: <한 줄>
판정: PASS | FAIL | BLOCKED   (partial pass = FAIL)
```
Add result column to the contract table: `실행한 것 → 관찰한 것 (증거)` + `✅`/`❌`/`🔍`.
**Findings**: include any surprise even if not a bug (unexpected defaults, slowness, confusing errors).
- On failure: fix and re-run **only the failed row** to update the table.
- When ambiguous -> FAIL + raw capture. False PASS costs more than false FAIL.
