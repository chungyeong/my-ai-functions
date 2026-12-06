# Authoring Rules

Rules for all authors (human or subagent). Pass this file path in dispatch prompts.

## Accuracy
- Cite locations on every source fact/number. When one chapter covers multiple sources, always prefix (`(S04 p7)`). Use physical PDF pages (`(L08 p73)` or `(S04 p7, §4.3)` for papers — matching `pdftotext -f N -l N`, not printed slide numbers) and paragraphs/headings (`(¶4)`) for web articles.
- State citation depth for indirect citations ("Kim et al. 2025 as cited on slide p73"). If you directly read and supplemented a cited paper, list its URL, version, and section in the Sources section; never guess details of unread papers.
- Describe figure-only content only after rendering and viewing the page. Mark graph estimates `"그림에서 읽은 대략값"`.
- Label author-created examples/data/numbers `가상`, interpretations `(필자 해석)`, and double-check all math.
- Never present unrun exercises as executed; add `실행 상태: 미실행. 아래 결과는 설계상 기대값/수학적 해설`.
- Never mix metrics from different versions/benchmarks/models/splits in one comparison without explicitly noting it.
- Never cite prior editions, summaries, or agent notes in Sources — originals only.
- Always wrap percentile/latency tokens like `` `p95` `` / `` `p99` `` in inline code so `regen_where.py` does not parse them as page citations.

## Chapter Structure
Every chapter includes (ordered naturally to match source flow):
1. Background (why it matters)
2. Mechanism (definitions, equations, figures from source)
3. Step-by-step example (state transitions; label `가상`)
4. Reader-context application (pseudocode suited to the brief's reader, framework-agnostic)
5. Failure & safety cases (distinguish source cases from author-added scenarios)
6. Check questions & cited explanations
7. Sources & review scope (pages read, rendered figure pages, external originals read with URL/version/section, omitted pages + reason)

Tier S (e.g., 1 article) may use 1, 2, 4, 6, 7 plus a key claims table (`| 주장 | 원문 위치 | 근거의 종류(직접 측정/인용/의견) |`).

## Generator Markdown Subset
- Supported: ATX headings, paragraphs, flat lists (`-`, `1.`), fenced code, pipe tables, inline links (bracket label + parenthesized URL), `**bold**`, `*italic*`, inline code.
- Forbidden: nested lists, multi-paragraph list items, blockquotes, images, raw HTML, LaTeX, footnotes, setext headings. Put formulas in inline or fenced code.
- Header, divider, and body rows of a table must have equal column counts; escape literal pipes as `\|`.
- Chapter H1 headings must be `# N강. 제목` or `# N장. 제목` numbered consecutively from 1. Front matter and appendix use other H1 titles.

## Editing Rules
- Edit manuscripts only via the `Edit` tool (no shell heredocs/`sed` — `$` gets dropped).
- Verify every edit immediately with `grep -cF '<new string>' <file>`.
- Never renumber existing sections; report if trailing lab/quiz/source section numbers shift so the orchestrator fixes cross-references.
