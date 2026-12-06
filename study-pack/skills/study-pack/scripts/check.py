#!/usr/bin/env python3
"""Inspect manuscript structure only; content and visual review remain manual.

Usage:
  check.py SRC [--chapters N] [--json-output JSON] [--build-out MD] [--min-chars N]

SRC is a Markdown file or a directory of *.md files (joined in filename order). A chapter is a
level-1 heading "N강. ..." or "N장 ..."; other level-1 headings are allowed and not counted.
Chapters must be 1..N when --chapters N is given, otherwise consecutive from 1 (at least one).
Exit 1 when the structure is invalid or on error; --build-out writes the assembled Markdown only
when the structure is valid. --min-chars is accepted for compatibility and ignored.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import sys

# `python3 -I` (isolated mode) leaves the script directory off sys.path; build.py sits next to us.
sys.path.insert(0, str(Path(__file__).resolve().parent))
from build import CHAPTER, WARNING, blocks, check_chapter_order, positive_int, read_source, validate_paths  # noqa: E402


def inspect(content: str, minimum_chars: int | None = None, expected_chapters: int | None = None) -> dict:
    """Keep the former argument for callers; text length never controls the verdict."""
    parsed = blocks(content)
    sequence = []
    chapters = []
    current = None
    for kind, value in parsed:
        if kind == 'heading' and value[0] == 1:
            match = CHAPTER.match(value[1])
            current = None
            if match:
                number = int(match[1])
                sequence.append(number)
                current = {'lecture': number, 'title': value[1], 'subheadings': 0,
                           'paragraphs': 0, 'lists': 0, 'tables': 0, 'code_blocks': 0}
                chapters.append(current)
        elif current is not None:
            key = {'heading': 'subheadings', 'paragraph': 'paragraphs', 'list': 'lists',
                   'table': 'tables', 'code': 'code_blocks'}[kind]
            current[key] += 1
    errors = []
    try:
        check_chapter_order(sequence, expected_chapters)
    except ValueError as exc:
        errors.append(str(exc))
    return {'판정': '구조검사 통과' if not errors else '보완 필요',
            'source_chapters': sequence, 'structural_errors': errors, 'chapters': chapters,
            'source_sha256': hashlib.sha256(content.encode('utf-8')).hexdigest(),
            'warning': WARNING, 'min_chars_option': 'ignored; retained for CLI compatibility',
            'manual_reviews': {'content_coverage': 'not_assessed', 'source_accuracy': 'not_assessed',
                               'exercise_execution': 'not_assessed', 'visual_rendering': 'not_assessed'}}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('textbook', type=Path, help='Markdown file or directory of *.md files')
    parser.add_argument('--chapters', type=positive_int, help='Require exactly chapters 1..N')
    parser.add_argument('--min-chars', type=int, default=None,
                        help='Deprecated compatibility option; no length gate is applied')
    parser.add_argument('--json-output', type=Path)
    parser.add_argument('--build-out', type=Path,
                        help='Copy validated assembled Markdown without modifying the source')
    args = parser.parse_args()
    try:
        content, files = read_source(args.textbook)
        outputs = [p for p in (args.json_output, args.build_out) if p is not None]
        validate_paths(args.textbook, files, outputs)
        result = inspect(content, args.min_chars, args.chapters)
        report = json.dumps(result, ensure_ascii=False, indent=2, sort_keys=True) + '\n'
        # An invalid manuscript may produce its diagnostic, but never an assembled copy.
        if args.json_output:
            args.json_output.parent.mkdir(parents=True, exist_ok=True)
            args.json_output.write_bytes(report.encode('utf-8'))
        if args.build_out and not result['structural_errors']:
            args.build_out.parent.mkdir(parents=True, exist_ok=True)
            args.build_out.write_bytes(content.encode('utf-8'))
        print(report, end='')
        return 1 if result['structural_errors'] else 0
    except (OSError, ValueError) as exc:
        print(f'Check error: {exc}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
