#!/usr/bin/env python3
"""Mechanically check that a rendered PDF kept the text of its source HTML book.

Usage:
  pdf_check.py HTML PDF [--json-output JSON] [--chapters N]

Checks: page count, pages without text, words outside the page box, U+FFFD, HTML visible
characters missing from the PDF (ligature glyphs such as fi are expanded before comparing), and
presence of every chapter title ("N강. ..." / "N장 ..." level-1 headings) in the PDF. The chapter
count must equal N when --chapters is given, otherwise at least one chapter is required.
Visual quality (overlap, legibility) is not judged; inspect page images yourself.

Requires poppler `pdftotext`; exit 2 when it is missing or cannot read the PDF.
Exit codes: 0 all checks pass, 1 a check failed, 2 the check could not run.
"""
import argparse
import collections
import html
import json
import os
import re
import subprocess
import sys
from html.parser import HTMLParser


class _Visible(HTMLParser):
    SKIP = {"style", "script", "head", "title"}

    def __init__(self):
        super().__init__()
        self.depth = 0
        self.text = []
        self.h1 = []
        self._in_h1 = False

    def handle_starttag(self, tag, attrs):
        if tag in self.SKIP:
            self.depth += 1
        if tag == "h1":
            self._in_h1 = True
            self.h1.append("")

    def handle_endtag(self, tag):
        if tag in self.SKIP and self.depth:
            self.depth -= 1
        if tag == "h1":
            self._in_h1 = False

    def handle_data(self, data):
        if self.depth:
            return
        self.text.append(data)
        if self._in_h1:
            self.h1[-1] += data


_LIGATURES = {0xFB00: "ff", 0xFB01: "fi", 0xFB02: "fl", 0xFB03: "ffi", 0xFB04: "ffl", 0xFB05: "st", 0xFB06: "st"}


def _chars(s):
    return collections.Counter(c for c in s if not c.isspace())


_CHAPTER_TITLE = re.compile(r"\s*\d+(?:강|장)(?:\.|\s)")


class ToolError(Exception):
    """The external pdftotext tool is missing or failed."""


def parse_html(text):
    p = _Visible()
    p.feed(text)
    return p


def chapter_titles(html_text):
    return [t.strip() for t in parse_html(html_text).h1 if _CHAPTER_TITLE.match(t)]


def pdftotext_bbox(pdf_path):
    """Run `pdftotext -bbox`; this is the only subprocess boundary."""
    try:
        done = subprocess.run(["pdftotext", "-bbox", pdf_path, "-"], capture_output=True,
                              text=True, encoding="utf-8", check=True)
    except FileNotFoundError:
        raise ToolError("pdftotext not found; install poppler (e.g. `brew install poppler` or "
                        "`apt install poppler-utils`)") from None
    except subprocess.CalledProcessError as exc:
        raise ToolError(f"pdftotext failed on {pdf_path}: {exc.stderr.strip()}") from None
    return done.stdout


def check(html_path, pdf_path, chapters=None):
    with open(html_path, encoding="utf-8") as f:
        p = parse_html(f.read())
    html_text = "".join(p.text)
    bbox = pdftotext_bbox(pdf_path)
    pages = re.findall(r'<page width="([\d.]+)" height="([\d.]+)">(.*?)</page>', bbox, re.S)
    empty, outside, words_all = [], [], []
    for i, (w, h, body) in enumerate(pages, 1):
        words = re.findall(r'xMin="([-\d.]+)" yMin="([-\d.]+)" xMax="([-\d.]+)" yMax="([-\d.]+)">(.*?)</word>', body)
        if not words:
            empty.append(i)
        for x0, y0, x1, y1, t in words:
            t = html.unescape(t)
            words_all.append(t)
            if float(x0) < -0.5 or float(y0) < -0.5 or float(x1) > float(w) + 0.5 or float(y1) > float(h) + 0.5:
                outside.append({"page": i, "word": t})
    # 합자 글리프(U+FB00–FB06, 예: fi)는 텍스트 손실이 아니므로 풀어서 비교한다. 다른 문자는 바꾸지 않는다.
    pdf_text = "".join(words_all).translate(_LIGATURES)
    missing = _chars(html_text) - _chars(pdf_text)
    pdf_flat = re.sub(r"\s+", "", pdf_text)
    lectures = [t.strip() for t in p.h1 if _CHAPTER_TITLE.match(t)]
    absent_titles = [t for t in lectures if re.sub(r"\s+", "", t) not in pdf_flat]
    report = {
        "pdf": pdf_path,
        "html": html_path,
        "pages": len(pages),
        "empty_text_pages": empty,
        "words_outside_page": outside,
        "replacement_chars": pdf_text.count("�"),
        "html_visible_chars": sum(_chars(html_text).values()),
        "missing_chars_total": sum(missing.values()),
        "missing_chars_top": missing.most_common(20),
        "lecture_titles": len(lectures),
        "lecture_titles_absent_in_pdf": absent_titles,
        "visual_review": "not_assessed",
    }
    ok = (not empty and not outside and report["replacement_chars"] == 0
          and report["missing_chars_total"] == 0 and not absent_titles
          and (len(lectures) == chapters if chapters is not None else len(lectures) >= 1))
    return ok, report


def positive_int(value):
    number = int(value)
    if number < 1:
        raise argparse.ArgumentTypeError("must be a positive integer")
    return number


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("html", help="HTML book the PDF was rendered from")
    ap.add_argument("pdf", help="rendered PDF")
    ap.add_argument("--json-output", help="also write the JSON report here")
    ap.add_argument("--chapters", type=positive_int, help="require exactly N chapter titles (default: at least 1)")
    a = ap.parse_args(argv)
    try:
        ok, report = check(a.html, a.pdf, a.chapters)
        out = json.dumps(report, ensure_ascii=False, indent=2)
        if a.json_output:
            os.makedirs(os.path.dirname(os.path.abspath(a.json_output)), exist_ok=True)
            with open(a.json_output, "w", encoding="utf-8") as f:
                f.write(out + "\n")
    except (ToolError, OSError, UnicodeDecodeError) as exc:
        print(f"PDF check error: {exc}", file=sys.stderr)
        return 2
    print(out)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
