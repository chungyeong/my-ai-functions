#!/usr/bin/env python3
"""Regenerate the `where` field of coverage ledgers from page citations in chapter files.

Usage:
  regen_where.py --chapters-dir D --ledger-dir L [--prefix L] [--write]

For every ledger file `<prefix>NN.json` in L (sorted), the chapter file is D/NN.md. Each ledger is
{"topics": [{"pages": "N" | "A-B", "topic", "type": CONTENT|ADMIN|REPEAT, "status", "where", "gap"}]}.
For each CONTENT topic, `where` becomes "<basename of D>/NN.md:a,b,c": up to 3 line numbers whose
page cites (p12, p12-14, p13·30-32·53, "(<prefix>08 p73)", "(L08의 p73)") overlap the topic's pages.
A cite prefixed by another chapter (`<prefix>MM`, MM != NN) is ignored. Inline code spans and fenced
code blocks hold no cites (write `p95` as code). Lines are classified by `## ` headings, by the
title's leading words after optional numbering: source (근거|출처|검토 범위|참고 자료) is never used,
exercise (실습|확인 문제|연습) is used only when no body line cites the topic. The lines with the
narrowest cites win.

A ledger with top-level "chapter": "03" maps to chapters/03.md (several ledgers may share it) and only
prefixed cites `(<prefix>NN pX)` with NN == the ledger's own number count; bare pX are ignored.

Without --write the ledgers are left unchanged. Exit 1 when any CONTENT topic has no citing line
(MISS lines are printed); exit 2 on input errors, which are reported on stderr.
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import re
import sys

RANGE = re.compile(r"(\d+)\s*[–\-~]\s*p?(\d+)|(\d+)")
DASHES = ("–", "-", "~")
INLINE_CODE = re.compile(r"`[^`]*`")
FENCE = re.compile(r"^ {0,3}(`{3,}|~{3,})")


def cite_pattern(prefix: str = "L") -> re.Pattern:
    # group 1: chapter number of a prefixed cite ("L08 p73", "L08의 p73", "(L08, p73)"); group 2: first page;
    # group 3: the rest of the cite (range end, "·"/"," continuations).
    return re.compile(
        r"(?:(?<![A-Za-z0-9])" + re.escape(prefix) + r"(\d{2})[\s,:의]*|(?<![A-Za-z0-9]))"
        r"(?:물리\s*)?p\.?(\d+)"
        r"((?:\s*[–\-~]\s*p?\d+)?(?:\s*[·,]\s*p?\d+(?:\s*[–\-]\s*\d+)?)*)")


# A source identifier (letters then digits, e.g. HW1, L02, S10) directly before a bare page cite.
# A page token itself ("p12") is not a source id.
OTHER_SOURCE_ID = re.compile(r"(?<![A-Za-z0-9])(?![pP]\d)[A-Za-z]+\d+[\s,:의]*$")


def topic_pages(spec) -> set[int]:
    out = set()
    for part in re.split(r"[,\s]+", str(spec)):
        m = re.fullmatch(r"(\d+)(?:-(\d+))?", part)
        if m:
            a = int(m.group(1))
            b = int(m.group(2) or a)
            out.update(range(a, b + 1))
    return out


def cite_pages(first: int, tail: str) -> set[int]:
    """Pages of one cite: its first page plus the range/list continuation in `tail`."""
    pages = {first}
    for r in RANGE.finditer(tail):
        if r.group(1):
            pages.update(range(int(r.group(1)), int(r.group(2)) + 1))
            continue
        v = int(r.group(3))
        if tail.lstrip().startswith(DASHES) and v > first and pages == {first}:
            pages.update(range(first, v + 1))
        else:
            pages.add(v)
    return pages


def line_pages(line: str, lec: str, prefix: str = "L", allow_bare: bool = True) -> set[int]:
    """Pages cited for source/chapter `lec` on one line. Inline code spans are not cites.
    With allow_bare=False only prefixed cites of `lec` count."""
    line = INLINE_CODE.sub(" ", line)
    pages = set()
    for m in cite_pattern(prefix).finditer(line):
        if m.group(1):
            if m.group(1) != lec:
                continue
        elif not allow_bare or OTHER_SOURCE_ID.search(line[:m.start()]):
            continue  # e.g. "(HW1 p.21)", or "(L02 p5)" under --prefix S: another source's page
        pages |= cite_pages(int(m.group(2)), m.group(3) or "")
    return pages


def _title(line: str) -> str:
    """Heading title without the marker and optional section numbering ("3.12 ", "2. ")."""
    return re.sub(r"^#+\s+(?:\d+(?:\.\d+)*\.?\s+)?", "", line).strip()


def classify(lines: list[str]) -> list[str]:
    """Per line: body | source | exercise (the section it is in) | fence (inside a fenced code block)."""
    kinds = []
    kind = "body"
    fence = None
    for ln in lines:
        m = FENCE.match(ln)
        if fence:
            kinds.append("fence")
            if m and m[1][0] == fence[0] and len(m[1]) >= len(fence) and not ln.strip().strip(fence[0]):
                fence = None
            continue
        if m:
            fence = m[1]
            kinds.append("fence")
            continue
        if ln.startswith("## "):
            title = _title(ln)
            if re.match(r"(근거|출처|검토 범위|참고 자료)", title):
                kind = "source"
            elif re.match(r"(실습|확인 문제|연습)", title):
                kind = "exercise"
            else:
                kind = "body"
        elif ln.startswith("### ") and kind != "source" and re.match(r"(확인 문제|연습 문제)", _title(ln)):
            kind = "exercise"
        kinds.append(kind)
    return kinds


def find_ledgers(ledger_dir: Path, prefix: str) -> list[tuple[str, Path]]:
    pattern = re.compile(re.escape(prefix) + r"(\d+)\.json")
    found = [(m[1], p) for p in sorted(ledger_dir.iterdir(), key=lambda p: p.name)
             if p.is_file() and (m := pattern.fullmatch(p.name))]
    if not found:
        raise ValueError(f"No ledger files named {prefix}NN.json in {ledger_dir}")
    return found


def regen(chapters_dir: Path, ledger_dir: Path, prefix: str, write: bool) -> tuple[int, int, int]:
    """Return (content, changed, miss); prints MISS lines. Every ledger is validated and computed
    before any file is written, so an input error leaves all ledgers untouched."""
    if not chapters_dir.is_dir():
        raise ValueError(f"Chapters directory not found: {chapters_dir}")
    if not ledger_dir.is_dir():
        raise ValueError(f"Ledger directory not found: {ledger_dir}")
    base = chapters_dir.resolve().name
    total = miss = changed = 0
    results = []
    for num, path in find_ledgers(ledger_dir, prefix):
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
            declared = data.get("chapter")
            lec = str(declared) if declared is not None else num
            chapter = chapters_dir / f"{lec}.md"
            if not chapter.is_file():
                raise ValueError(f"Chapter file not found for {path.name}: {chapter}")
            lines = chapter.read_text(encoding="utf-8").split("\n")
            kinds = classify(lines)
            cites = [(n + 1, line_pages(line, num, prefix, allow_bare=declared is None), k)
                     for n, (line, k) in enumerate(zip(lines, kinds))]
            for t in data["topics"]:
                if t["type"] != "CONTENT":
                    continue
                total += 1
                want = topic_pages(t["pages"])
                # prefer the most specific citations: fewest cited pages on the line
                body = [(len(ps), n) for n, ps, k in cites if k == "body" and ps & want]
                ex = [(len(ps), n) for n, ps, k in cites if k == "exercise" and ps & want]
                hits = sorted(n for _, n in sorted(body or ex)[:3])
                old = t.get("where", "")
                if not hits:
                    miss += 1
                    print(f"MISS {prefix}{num} p{t['pages']} {t['topic'][:40]} (kept {old})")
                    continue
                new = f"{base}/{lec}.md:" + ",".join(str(n) for n in hits)
                if new != old:
                    changed += 1
                    t["where"] = new
        except (json.JSONDecodeError, UnicodeDecodeError, KeyError, TypeError, AttributeError) as exc:
            raise ValueError(f"Malformed ledger {path.name}: {exc!r}") from None
        results.append((path, data))
    if write:
        for path, data in results:
            with open(path, "w", encoding="utf-8") as f:
                json.dump(data, f, ensure_ascii=False, indent=2)
                f.write("\n")
    return total, changed, miss


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--chapters-dir", type=Path, required=True, help="directory holding NN.md chapter files")
    parser.add_argument("--ledger-dir", type=Path, required=True, help="directory holding <prefix>NN.json ledgers")
    parser.add_argument("--prefix", default="L", help="ledger/cite prefix (default: L)")
    parser.add_argument("--write", action="store_true", help="rewrite the ledgers (default: dry run)")
    args = parser.parse_args(argv)
    try:
        total, changed, miss = regen(args.chapters_dir, args.ledger_dir, args.prefix, args.write)
    except (OSError, ValueError) as exc:
        print(f"regen_where error: {exc}", file=sys.stderr)
        return 2
    print(f"content={total} changed={changed} miss={miss} write={args.write}")
    return 1 if miss else 0


if __name__ == "__main__":
    sys.exit(main())
