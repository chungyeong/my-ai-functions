---
name: bulk-scan
description: Runbook for multi-repo or multi-file scans and replacements (secret removal, global replace, migration, audit scans). Validate detector on fixtures first -> apply/rescan/collect evidence per repo -> never count unverified items as done. Triggers: "전 레포에서 하드코딩된 크리덴셜 없애줘", "전부 찾아서 바꿔줘", "레포 다 훑어서 감사해줘".
---

# bulk-scan — Multi-Repo Scan & Replacement Runbook

A broken detector multiplies cost by repo count. Always prove the detector works on known fixtures before touching any real repository.

## 0. Lock Scope
Confirm and repeat before touching any repo:
```
대상: <exhaustive list of repos/paths — never abbreviate with "등">
찾는 것: <one sentence>
바꾸는 것: <one sentence — "없음" if scan-only>
완료 판정: <observable completion condition>
```
If given vague scope ("all repos"), enumerate the concrete list and get user confirmation first.

## 1. Fixtures First (No Skip)
Validate the detector on a labeled `fixtures/` suite before scanning real repos:

| # | Pattern | Expected |
|---|---|---|
| 1 | Unquoted (`KEY=value`) | detect |
| 2 | Single-quoted YAML (`key: 'value'`) | detect |
| 3 | Double-quoted JSON (`"key": "value"`) | detect |
| 4 | Base64-encoded block | detect |
| 5 | Multi-line PEM block | detect |
| 6 | Inline credential URL (`scheme://user:pw@host`) | detect |
| 7 | Commented-out value | detect |
| 8 | Placeholder / decoy (`xxx`, `<TOKEN>`, `dummy`) | **no detect** |

- For replacements, include expected post-replace outputs per fixture.
- Adapt cases for other domains, but always include decoy (negative) cases to catch over-matching regexes.
- Run and print a pass/fail table. Do not proceed until 100% pass:
  `픽스처: N/N 통과`
- Commit the detector and fixtures for regression reuse.

## 2. Per-Repo Execution
Process each repo independently with the same 5 steps and log each result:
1. Scan -> list hits as `file:line` (enumerated list, not just a count).
2. Apply fix (replace / migrate / delete).
3. Verify local dev workflow still works after removing hardcoded values.
4. **Rescan** -> prove 0 hits via command output.
5. Commit/MR -> confirm target branch with the user (in addition to branch protection hooks).

Independent repos may run in parallel via subagents, provided each returns its actual rescan output ("done" is not evidence).

## 3. Aggregate Ledger
Merge per-repo results into one table:
`| 레포 | 발견 | 조치 | 재스캔 | 검증 명령 | 잔여 |`

- Rows without rescan output are **`미검증`**, never done.
- Counts must equal the exact length of enumerated lists — never estimate.
- Ambiguous items stay untouched under **`사용자 판단 필요`** — never guess and delete.

## 4. Recurrence Prevention
- Commit detector + fixtures.
- Offer pre-commit hook or CI gate registration (requires user approval); record the decision either way.

## 5. Report (Korean)
```
## 대량 작업: <한 줄>
픽스처: <n>/<n> 통과
레포: 완료 <n> / 미검증 <n> / 미착수 <n>   (never omit untouched repos)
사용자 판단 필요: <n>건
재발 방지: 등록함 / 등록 안 함(사유)
```
- Never report complete if any repo is untouched or unverified; name what remains.
- If the user asks for a pasteable value, output only that value.
