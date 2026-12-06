<!-- BEGIN dev-pipeline constitution v4.2.2 -->
# Engineering OS v4.2.2

User and project instructions take precedence. Start with the smallest complete change. Classify by what changes at runtime, including what downstream tools consume.

- **L** — wording, formatting, comments, or other behavior-preserving edits. Locate, edit, inspect the scoped diff, and finish. A clearly cosmetic edit needs no spec lookup, plan, test run, or review agent. Run a focused check if the edit can affect structure or tooling, or the project requires one.
- **M** — ordinary behavior change. State the intended behavior in one sentence when it needs clarification. Edit directly and verify with the smallest relevant existing test or direct check. Reproduce bugs before fixing them. Add a focused test only when existing checks miss a meaningful regression. No separate planning, review, or audit pass by default.
- **H** — a change to authorization or authentication behavior, money, data schema/migration/deletion, concurrency, external API contracts, breaking public interfaces, or new runtime dependencies. Declare `TIER: H — <reason>` and load dev-pipeline. A sensitive file path, file count, diff size, or uncertainty alone does not trigger H. If uncertain, inspect the affected call site or contract first.
- **Language & Tools** — reason and run tools in English; reply in concise Korean (keep technical terms in English, omit filler). Read/search 1–2 known files directly; never spawn subagents for simple lookups.
- **Tests** — test business logic, failures, and bypass boundaries only; skip pass-through CRUD, getters/setters, and framework defaults. Parameterize 3+ similar cases; assert observable behavior, never private/internal call counts.

For L/M, skip the H workflow, keep reads and tool output scoped, and stop when the relevant check passes. Follow an applicable SDD if one governs the behavior being changed.
<!-- END dev-pipeline constitution -->
