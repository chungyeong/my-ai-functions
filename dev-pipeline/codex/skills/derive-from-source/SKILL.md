---
name: derive-from-source
description: Runbook for deriving specs, DDL, or design docs from external sources (Confluence, wiki, policy docs, PDF). Lock authoritative version -> prove zero extraction loss -> cite anchors -> discard uncited claims. Never treat converted output as the source. Triggers: "이 위키 보고 스펙 짜줘", "Confluence 기준으로 DDL 뽑아줘", "정책 문서대로 설계해줘", "이 문서에서 요구사항 정리해줘".
---

# derive-from-source — Deriving Artifacts from External Sources

Never treat converted HTML, cached pages, or old versions as authoritative. **Core rule**: every derived statement must point to an exact anchor in the source; anything uncited is a hallucination — delete it or convert it to a user question.

## 0. Lock Authoritative Source (No Skip)
1. List all candidate docs: title, URL, version/modified date, status (`current`/`deprecated`/`draft`).
2. If 2+ docs cover the same topic, ask the user which is authoritative — never auto-pick by latest modified date.
3. Repeat the confirmed source set before writing any file:
```
원본: <제목> (<URL>) v<버전> · <수정일> · 상태=current
제외: <제목> — 사유(deprecated / draft / 주제 불일치)
```

## 1. Extraction & Loss Proof
If readable natively (MCP/API/raw Markdown), do not convert. If conversion is unavoidable, compare element counts immediately:

| Element | Source | Extracted | Verdict |
|---|---|---|---|
| Code blocks / code macros | | | |
| Tables (incl. row counts) | | | |
| Formulas / inline math | | | |
| Images / attachments | | | |
| Links | | | |
| Headings (h1–h4) | | | |

- Any mismatch -> **STOP**. Read missing elements directly from source or switch extraction path. Never judge a missing element as "unimportant".
- Non-empty output is not proof of lossless extraction.
- If counts cannot be checked (screenshots / scanned PDFs), mark the derived artifact `추출 미검증`.

## 2. Anchor Citations
Attach a source anchor to every unit (table, column, policy rule, formula, threshold):
```
| 항목 | 값 | 근거 |
|---|---|---|
| credit.expire_days | 365 | <문서> v3 §4.2 "유효기간" |
```
- Quote formulas, thresholds, and state transitions verbatim — never paraphrase.
- Missing required values (defaults, types, nullability) -> mark `[미명시]` and add to open questions; never fill by convention.
- Delete any claim that cannot carry an anchor.

## 3. Separate Open Questions
Split derived items into three buckets:
- **확정** — explicit in source (anchored).
- **`[미명시]`** — absent from source; ask the user to decide.
- **모순** — conflicting source statements; show both verbatim quotes side-by-side and halt derivation until resolved.

## 4. Execution Verification (Executable Artifacts)
For DDL, configs, or schemas, execute against a matching engine container:
- Report **measured** table/constraint/index counts (not intended counts).
- For migrations, also run rollback.
- If unexecutable in current env, mark `미실행` — never pass on syntax inspection alone.

## 5. Independent Verification (Source Comparison)
For small single-page derivations, verify anchor-by-anchor directly against the source. For multi-page or high-risk DDL/policy specs, never review in the same context that wrote it — spawn a subagent with **only the source and the derived artifact** (no reasoning or conclusions):
```
Instruction: Independently re-derive the schema/policy from the source below, then diff against the attached artifact and report every discrepancy. Do not speculate on why — state differences only.
Source: <path/URL + version>
Artifact: <path>
```
- Receive discrepancies as `항목 | 원본 값 | 산출물 값 | 원본 앵커`.
- Finding counts must equal the exact enumerated list length — never estimate.

## 6. Report (Korean)
```
## 파생: <한 줄>
원본: <문서 v버전> (+ 제외한 문서와 사유)
추출 손실 검증: PASS / FAIL(보완함) / 미검증(사유)
확정 N건 · [미명시] M건 · 모순 K건
실행 검증: <측정된 개수> / 미실행(사유)
독립 검토 불일치: <열거 목록 길이>건
```
- If any `[미명시]` or `모순` remains, the artifact is incomplete — do not report done.
- If the user asks for a value, output only the value unless explanation is requested.
