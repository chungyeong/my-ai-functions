#!/usr/bin/env python3
"""Build a standalone UTF-8 HTML book from the documented Markdown subset.

Usage:
  build.py SRC --output HTML --report JSON [--markdown-output MD] [--chapters N] [--title TEXT]

SRC is a Markdown file or a directory whose top-level *.md files are joined in filename order.
A chapter is a level-1 heading matching "N강. ..." or "N장 ..." (e.g. "# 3강. 제목", "# 2장 제목");
other level-1 headings (front matter, appendices) are allowed and not counted. Chapters must be
numbered 1..N when --chapters N is given, otherwise consecutive from 1 with at least one chapter.
The HTML <title> is --title, or the text of the first level-1 heading. Outputs must be outside SRC.

Structural checks do not establish content accuracy, visual quality or execution.
"""
from __future__ import annotations

import argparse
from dataclasses import dataclass
import hashlib
import html
import json
import os
from pathlib import Path
import re
import sys
from urllib.parse import urlsplit


FENCE = re.compile(r'^ {0,3}(`{3,}|~{3,})(.*)$')
HEADING = re.compile(r'^ {0,3}(#{1,6})\s+(.+?)\s*#*\s*$')
CHAPTER = re.compile(r'^(\d+)(?:강|장)(?:\.|\s)')
LIST = re.compile(r'^ {0,3}([-+*]|\d+[.)])\s+(.+)$')
WARNING = 'Structure only: manual source, pedagogy, exercise and visual review remain required.'


@dataclass(frozen=True)
class SourceFile:
    path: Path
    content: bytes


def read_source_snapshot(path: Path) -> tuple[str, tuple[SourceFile, ...]]:
    """Read each input once; decode and provenance must share those exact bytes."""
    if path.is_dir():
        files = sorted((p for p in path.iterdir() if p.is_file() and p.suffix == '.md'),
                       key=lambda p: p.name)
        if not files:
            raise ValueError('Source directory contains no Markdown files')
    else:
        if not path.is_file():
            raise ValueError(f'Source file or directory not found: {path}')
        files = [path]
    snapshots = tuple(SourceFile(p, p.read_bytes()) for p in files)
    # Separate files even when the last file has no terminal newline.
    return '\n\n'.join(item.content.decode('utf-8') for item in snapshots), snapshots


def read_source(path: Path) -> tuple[str, list[Path]]:
    """Compatibility interface used by the structural checker."""
    content, snapshots = read_source_snapshot(path)
    return content, [item.path for item in snapshots]


def aliases(left: Path, right: Path) -> bool:
    if left.resolve() == right.resolve():
        return True
    return left.exists() and right.exists() and os.path.samefile(left, right)


def validate_paths(source: Path, files: list[Path], outputs: list[Path]) -> None:
    for i, output in enumerate(outputs):
        if any(aliases(output, file) for file in files):
            raise ValueError(f'Output aliases source: {output}')
        resolved = output.resolve()
        if source.is_dir() and (resolved == source.resolve() or source.resolve() in resolved.parents):
            raise ValueError('Outputs must be outside the source directory')
        if output.exists() and not output.is_file():
            raise ValueError(f'Output is not a regular file: {output}')
        if any(parent.exists() and not parent.is_dir() for parent in output.parents):
            raise ValueError(f'Output parent is not a directory: {output}')
        for other in outputs[:i]:
            if aliases(output, other):
                raise ValueError('Output paths must be distinct, including links')
            if resolved in other.resolve().parents or other.resolve() in resolved.parents:
                raise ValueError('Output paths cannot be ancestors of one another')


def blocks(source: str) -> list[tuple[str, object]]:
    """Parse block syntax once, so validation and rendering share fence boundaries."""
    lines = source.splitlines()
    result = []
    i = 0
    while i < len(lines):
        line = lines[i]
        if not line.strip():
            i += 1
            continue
        fence = FENCE.match(line)
        if fence:
            marker, info = fence.groups()
            code = []
            i += 1
            while i < len(lines):
                closing = re.fullmatch(r' {0,3}' + re.escape(marker[0]) + '{' + str(len(marker)) + r',}\s*', lines[i])
                if closing:
                    break
                code.append(lines[i])
                i += 1
            if i == len(lines):
                raise ValueError('Unclosed fenced code block')
            result.append(('code', (info.strip(), '\n'.join(code) + ('\n' if code else ''))))
            i += 1
            continue
        heading = HEADING.match(line)
        if heading:
            result.append(('heading', (len(heading[1]), heading[2])))
            i += 1
            continue
        if i + 1 < len(lines) and '|' in line and table_separator(lines[i + 1]):
            rows = [table_cells(line)]
            if len(table_cells(lines[i + 1])) != len(rows[0]):
                raise ValueError('Table separator has a different number of columns')
            i += 2
            while i < len(lines) and lines[i].strip() and '|' in lines[i]:
                cells = table_cells(lines[i])
                if len(cells) != len(rows[0]):
                    raise ValueError('Table row has a different number of columns')
                rows.append(cells)
                i += 1
            result.append(('table', rows))
            continue
        item = LIST.match(line)
        if item:
            ordered = item[1][0].isdigit()
            items = []
            start = int(re.match(r'\d+', item[1])[0]) if ordered else 1
            while i < len(lines):
                item = LIST.match(lines[i])
                if not item or item[1][0].isdigit() != ordered:
                    break
                items.append(item[2])
                i += 1
            result.append(('list', (ordered, start, items)))
            continue
        paragraph = [line]
        i += 1
        while i < len(lines) and lines[i].strip():
            if FENCE.match(lines[i]) or HEADING.match(lines[i]) or LIST.match(lines[i]):
                break
            if i + 1 < len(lines) and '|' in lines[i] and table_separator(lines[i + 1]):
                break
            paragraph.append(lines[i])
            i += 1
        result.append(('paragraph', '\n'.join(paragraph)))
    return result


def table_cells(line: str) -> list[str]:
    """Split pipes outside code spans; allow an escaped literal pipe."""
    line = line.strip()
    if line.startswith('|'):
        line = line[1:]
    if line.endswith('|') and not line.endswith('\\|'):
        line = line[:-1]
    cells, current = [], []
    code_ticks = 0
    i = 0
    while i < len(line):
        if line[i:i + 2] == '\\|':
            current.append('|')
            i += 2
            continue
        if line[i] == '`':
            end = i
            while end < len(line) and line[end] == '`':
                end += 1
            run = end - i
            code_ticks = 0 if run == code_ticks else (run if not code_ticks else code_ticks)
            current.append(line[i:end])
            i = end
            continue
        if line[i] == '|' and not code_ticks:
            cells.append(''.join(current).strip())
            current = []
        else:
            current.append(line[i])
        i += 1
    cells.append(''.join(current).strip())
    return cells


def table_separator(line: str) -> bool:
    cells = table_cells(line)
    return bool(cells) and all(re.fullmatch(r':?-{3,}:?', cell) for cell in cells)


def safe_href(url: str) -> bool:
    if any(ord(c) <= 32 or ord(c) == 127 for c in url) or '\\' in url:
        return False
    parsed = urlsplit(url)
    return parsed.scheme.lower() in ('', 'http', 'https', 'mailto') and not url.startswith('//')


def inline(text: str, allow_links: bool = True) -> str:
    """Escape all input; only this parser can create markup or attributes."""
    out = []
    i = 0
    while i < len(text):
        if text[i] == '`':
            match = re.match(r'`+', text[i:])
            ticks = match[0]
            closing = re.search(r'(?<!`)' + re.escape(ticks) + r'(?!`)',
                                text[i + len(ticks):])
            if closing is not None:
                end = i + len(ticks) + closing.start()
                out.append('<code>' + html.escape(text[i + len(ticks):end]) + '</code>')
                i = end + len(ticks)
                continue
            # An unmatched run stays literal as a whole; its suffix cannot open
            # a shorter span on the next iteration.
            out.append(ticks)
            i += len(ticks)
            continue
        if text[i] == '[' and allow_links:
            label_end = text.find('](', i + 1)
            if label_end != -1:
                # Balanced URL parentheses, e.g. a Wikipedia article name.
                j, depth = label_end + 2, 1
                while j < len(text) and depth:
                    if text[j] == '(':
                        depth += 1
                    elif text[j] == ')':
                        depth -= 1
                    j += 1
                if depth == 0:
                    url = text[label_end + 2:j - 1]
                    if safe_href(url):
                        out.append('<a href="' + html.escape(url, quote=True) + '">' +
                                   inline(text[i + 1:label_end], False) + '</a>')
                        i = j
                        continue
        matched = False
        for marker, tag in [('**', 'strong'), ('*', 'em')]:
            if text.startswith(marker, i):
                end = text.find(marker, i + len(marker))
                if end > i + len(marker):
                    out.append(f'<{tag}>' + inline(text[i + len(marker):end], allow_links) + f'</{tag}>')
                    i = end + len(marker)
                    matched = True
                    break
        if matched:
            continue
        if text[i] == '\\' and i + 1 < len(text) and text[i + 1] in r'\`*_{}[]()#+-.!|':
            i += 1
        out.append(html.escape(text[i]))
        i += 1
    return ''.join(out)


def check_chapter_order(found: list[int], expected: int | None) -> None:
    """Raise ValueError unless chapters are 1..expected, or consecutive from 1 when expected is None."""
    if expected is not None:
        if found != list(range(1, expected + 1)):
            raise ValueError(f'Source chapter order must be exactly 1 through {expected}; found {found}')
    elif not found or found != list(range(1, len(found) + 1)):
        raise ValueError(f'Source chapters must be consecutive from 1 with at least one chapter; found {found}')


def chapter_numbers(parsed: list[tuple[str, object]]) -> list[int]:
    return [int(CHAPTER.match(value[1])[1]) for kind, value in parsed
            if kind == 'heading' and value[0] == 1 and CHAPTER.match(value[1])]


STYLE = '''
:root{color-scheme:light}body{font-family:system-ui,-apple-system,"Apple SD Gothic Neo",sans-serif;
line-height:1.75;color:#20242a;background:#fff;max-width:1050px;margin:auto;padding:2rem}
a{color:#174c99;overflow-wrap:anywhere}nav{padding:1rem 2rem;background:#f3f5f7;border-radius:.4rem}
h1,h2,h3,h4,h5,h6{line-height:1.35;scroll-margin-top:1rem}h1{margin-top:3rem;border-bottom:2px solid #9aa6b2;padding-bottom:.6rem}
p,li{overflow-wrap:anywhere}pre{padding:1rem;background:#f3f5f7;overflow:auto;line-height:1.5}
code{font-family:ui-monospace,SFMono-Regular,monospace}p code,li code{background:#f3f5f7;padding:.1rem .2rem}
.table-wrap{overflow-x:auto}table{border-collapse:collapse;width:100%;margin:1rem 0}th,td{border:1px solid #b9c1c9;padding:.5rem;text-align:left;vertical-align:top}th{background:#edf1f5}
@media(max-width:650px){body{padding:1rem}nav{padding:1rem}pre{font-size:.85rem}}
@media print{body{max-width:none;margin:0;padding:0;color:#000;font-size:10pt}nav{break-after:page;background:none}h1{break-before:page}h1,h2,h3{break-after:avoid}pre{white-space:pre-wrap;overflow:visible;overflow-wrap:anywhere;font-size:8pt}table{font-size:8pt}thead{display:table-header-group}tr{break-inside:avoid}.table-wrap{overflow:visible}a{color:#000;text-decoration:underline}@page{size:A4;margin:18mm}}
'''


def build(source: str, inputs: tuple[SourceFile, ...], expected_chapters: int | None = None,
          book_title: str | None = None) -> tuple[str, dict]:
    parsed = blocks(source)
    chapters = chapter_numbers(parsed)
    check_chapter_order(chapters, expected_chapters)
    if not book_title:
        book_title = next(value[1] for kind, value in parsed if kind == 'heading' and value[0] == 1)
    rendered, toc = [], []
    counts = {'headings': 0, 'tables': 0, 'code_blocks': 0, 'lists': 0, 'paragraphs': 0}
    for kind, value in parsed:
        if kind == 'heading':
            level, title = value
            counts['headings'] += 1
            anchor = f'section-{counts["headings"]}'
            rendered.append(f'<h{level} id="{anchor}">{inline(title)}</h{level}>')
            if level == 1 and CHAPTER.match(title):
                toc.append(f'<li><a href="#{anchor}">{inline(title, False)}</a></li>')
        elif kind == 'code':
            counts['code_blocks'] += 1
            language, code = value
            attribute = ' class="language-' + html.escape(language, quote=True) + '"' if language else ''
            rendered.append('<pre><code' + attribute + '>' + html.escape(code) + '</code></pre>')
        elif kind == 'table':
            counts['tables'] += 1
            header, *rows = value
            rendered.append('<div class="table-wrap"><table><thead><tr>' + ''.join('<th scope="col">' + inline(c) + '</th>' for c in header) + '</tr></thead><tbody>' + ''.join('<tr>' + ''.join('<td>' + inline(c) + '</td>' for c in row) + '</tr>' for row in rows) + '</tbody></table></div>')
        elif kind == 'list':
            counts['lists'] += 1
            ordered, start, items = value
            tag = 'ol' if ordered else 'ul'
            attr = f' start="{start}"' if ordered and start != 1 else ''
            rendered.append(f'<{tag}{attr}>' + ''.join('<li>' + inline(item) + '</li>' for item in items) + f'</{tag}>')
        else:
            counts['paragraphs'] += 1
            rendered.append('<p>' + inline(value) + '</p>')
    document = '<!doctype html>\n<html lang="ko"><head><meta charset="utf-8">\n<meta name="viewport" content="width=device-width, initial-scale=1">\n<title>' + html.escape(book_title) + '</title>\n<style>' + STYLE + '</style></head><body>\n<nav aria-label="목차"><h2>목차</h2><ol>' + ''.join(toc) + '</ol></nav>\n<main>\n' + '\n'.join(rendered) + '\n</main></body></html>\n'
    report = {'source_chapters': chapters, 'rendered_chapters': chapters,
              'chapter_order_matches': True, 'structure': counts,
              'source_sha256': hashlib.sha256(source.encode('utf-8')).hexdigest(),
              'inputs': [{'path': str(item.path),
                          'sha256': hashlib.sha256(item.content).hexdigest()} for item in inputs],
              'html_sha256': hashlib.sha256(document.encode('utf-8')).hexdigest(),
              'status': 'structural build passed; manual review required', 'warning': WARNING,
              'manual_reviews': {'source_accuracy': 'not_assessed', 'pedagogy': 'not_assessed',
                                 'exercise_execution': 'not_assessed', 'visual_rendering': 'not_assessed'}}
    return document, report


def positive_int(value: str) -> int:
    number = int(value)
    if number < 1:
        raise argparse.ArgumentTypeError('must be a positive integer')
    return number


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('source', type=Path, help='Markdown file or directory of *.md files')
    parser.add_argument('--output', type=Path, required=True, help='HTML output path')
    parser.add_argument('--report', type=Path, required=True, help='JSON build report path')
    parser.add_argument('--markdown-output', type=Path, help='Write the assembled Markdown here')
    parser.add_argument('--chapters', type=positive_int, help='Require exactly chapters 1..N')
    parser.add_argument('--title', help='HTML <title>; default is the first level-1 heading')
    args = parser.parse_args()
    try:
        source, inputs = read_source_snapshot(args.source)
        files = [item.path for item in inputs]
        outputs = [args.output, args.report] + ([args.markdown_output] if args.markdown_output else [])
        validate_paths(args.source, files, outputs)
        document, report = build(source, inputs, args.chapters, args.title)
        payloads = [document, json.dumps(report, ensure_ascii=False, indent=2, sort_keys=True) + '\n']
        if args.markdown_output:
            payloads.append(source)
        for output, payload in zip(outputs, payloads):
            output.parent.mkdir(parents=True, exist_ok=True)
            output.write_bytes(payload.encode('utf-8'))
        print(json.dumps(report, ensure_ascii=False, sort_keys=True))
        return 0
    except (OSError, ValueError) as exc:
        print(f'Build error: {exc}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
