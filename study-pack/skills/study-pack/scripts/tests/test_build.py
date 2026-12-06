"""CLI tests for build.py: grammar subset, link safety, path refusal, determinism, chapter rules."""
from __future__ import annotations

from html.parser import HTMLParser
import itertools
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest

SCRIPTS = Path(__file__).resolve().parents[1]
CLI = SCRIPTS / "build.py"
COUNTS = (1, 3, 13)


def chapter(number: int, word: str = "강") -> str:
    sep = "." if word == "강" else ""
    return f"# {number}{word}{sep} 한글 학습 {number}\n\n본문 식별자 chapter-{number:02}.\n\n"


def manuscript(order=range(1, 14), word: str = "강") -> str:
    return "".join(chapter(n, word) for n in order)


class Document(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.ids = []
        self.headings = []
        self.links = []
        self.link_labels = []
        self.cells = []
        self.code = []
        self.tags = []
        self.title = None
        self.nav_label = None
        self._heading = None
        self._cell = None
        self._code_depth = 0
        self._link = None
        self._title = None

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        self.tags.append(tag)
        if "id" in attrs:
            self.ids.append(attrs["id"])
        if tag == "h1":
            self._heading = []
        if tag == "title":
            self._title = []
        if tag == "nav":
            self.nav_label = attrs.get("aria-label")
        if tag == "a":
            self.links.append(attrs.get("href", ""))
            self._link = []
        if tag in ("td", "th"):
            self._cell = []
        if tag == "code":
            self._code_depth += 1

    def handle_data(self, data):
        if self._heading is not None:
            self._heading.append(data)
        if self._title is not None:
            self._title.append(data)
        if self._cell is not None:
            self._cell.append(data)
        if self._code_depth:
            self.code.append(data)
        if self._link is not None:
            self._link.append(data)

    def handle_endtag(self, tag):
        if tag == "h1" and self._heading is not None:
            self.headings.append("".join(self._heading).strip())
            self._heading = None
        if tag == "title" and self._title is not None:
            self.title = "".join(self._title)
            self._title = None
        if tag in ("td", "th") and self._cell is not None:
            self.cells.append("".join(self._cell).strip())
            self._cell = None
        if tag == "code":
            self._code_depth -= 1
        if tag == "a" and self._link is not None:
            self.link_labels.append("".join(self._link).strip())
            self._link = None


class CLIBase(unittest.TestCase):
    """Exercise the public CLI with isolated inputs and output paths."""

    def setUp(self):
        self.sandbox = tempfile.TemporaryDirectory()
        self.addCleanup(self.sandbox.cleanup)
        self.root = Path(self.sandbox.name)
        self.source = self.root / "원고.md"
        self.source.write_text(manuscript(), encoding="utf-8")
        self.output = self.root / "book.html"
        self.report = self.root / "report.json"
        self.assembled = self.root / "assembled.md"
        self.empty_path = self.root / "empty-path"
        self.empty_path.mkdir()

    def run_cli(self, *, source=None, output=None, report=None, markdown=None, extra=()):
        args = [sys.executable, str(CLI), str(source or self.source),
                "--output", str(output or self.output),
                "--report", str(report or self.report)]
        if markdown is not None:
            args.extend(["--markdown-output", str(markdown)])
        args.extend(extra)
        env = os.environ.copy()
        env["PATH"] = str(self.empty_path)
        env["PYTHONDONTWRITEBYTECODE"] = "1"
        return subprocess.run(args, capture_output=True, text=True,
                              encoding="utf-8", env=env, timeout=15)

    def assert_success(self, result):
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue(self.output.is_file())
        self.assertTrue(self.report.is_file())
        self.assertIsInstance(json.loads(self.report.read_text(encoding="utf-8")), dict)

    def assert_validation_failure(self, result):
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertNotIn("Traceback", result.stderr,
                         "Expected a CLI validation error, not a crash/dependency error")
        self.assertTrue(result.stderr.strip(), "errors must go to stderr")

    def assert_no_outputs(self):
        self.assertFalse(self.output.exists())
        self.assertFalse(self.report.exists())

    def read_html(self):
        raw = self.output.read_text(encoding="utf-8")
        parsed = Document()
        parsed.feed(raw)
        return raw, parsed


def headings(count, word="강"):
    sep = "." if word == "강" else ""
    return [f"{n}{word}{sep} 한글 학습 {n}" for n in range(1, count + 1)]


class HelpTests(unittest.TestCase):
    def test_help_works_and_docstring_states_usage(self):
        result = subprocess.run([sys.executable, str(CLI), "--help"], capture_output=True,
                                text=True, encoding="utf-8", timeout=15)
        self.assertEqual(result.returncode, 0, result.stderr)
        for flag in ("--output", "--report", "--markdown-output", "--chapters", "--title"):
            self.assertIn(flag, result.stdout)
        self.assertNotIn("CS329Z", CLI.read_text(encoding="utf-8"))


class GenerationTests(CLIBase):
    """File/directory CLI, Markdown preservation, TOC and deterministic artifacts."""

    def test_existing_file_cli_needs_no_pandoc_for_any_chapter_count(self):
        for count in COUNTS:
            with self.subTest(count=count):
                self.source.write_text(manuscript(range(1, count + 1)), encoding="utf-8")
                self.assert_success(self.run_cli())
                _, parsed = self.read_html()
                self.assertEqual(parsed.headings, headings(count))
                data = json.loads(self.report.read_text(encoding="utf-8"))
                self.assertEqual(data["source_chapters"], list(range(1, count + 1)))
                self.assertEqual(data["rendered_chapters"], list(range(1, count + 1)))
                self.assertTrue(data["chapter_order_matches"])

    def test_directory_assembles_markdown_in_filename_order(self):
        for count in COUNTS:
            with self.subTest(count=count):
                directory = self.root / f"chapters{count}"
                directory.mkdir()
                # Deliberately create files in reverse order; listing order is not the contract.
                for n in reversed(range(1, count + 1)):
                    (directory / f"{n:02}.md").write_text(chapter(n), encoding="utf-8")
                (directory / "00-front.md").write_text("표지 시작\n\n", encoding="utf-8")
                (directory / "99-end.md").write_text("끝 자료\n", encoding="utf-8")
                (directory / "ignore.txt").write_text("# 99강. 무시\n", encoding="utf-8")
                self.assert_success(self.run_cli(source=directory, markdown=self.assembled))
                assembled = self.assembled.read_text(encoding="utf-8")
                self.assertLess(assembled.index("표지 시작"), assembled.index("# 1강."))
                self.assertLess(assembled.index(f"# {count}강."), assembled.index("끝 자료"))
                self.assertNotIn("무시", assembled)
                self.assertEqual([int(n) for n in re.findall(r"(?m)^# (\d+)강[.]", assembled)],
                                 list(range(1, count + 1)))
                _, parsed = self.read_html()
                self.assertEqual(parsed.headings, headings(count))

    def test_optional_markdown_output_for_file_is_lossless(self):
        original = self.source.read_bytes()
        self.assert_success(self.run_cli(markdown=self.assembled))
        self.assertEqual(self.assembled.read_bytes(), original)
        self.assertEqual(self.source.read_bytes(), original)

    def test_html_preserves_korean_code_links_tables_lists_and_emphasis(self):
        rich = """## 같은 절

**굵은 강조**와 *기울임* 및 `inline <tag>`.

- 목록 항목

1. 순서 항목

[원문](https://example.org/paper?x=1&y=2)

| 입력 | 기대 결과 |
|---|---|
| 한글 A | 값 & 경계 |

```html
<script>alert("실행 금지")</script>
```

"""
        self.source.write_text(manuscript() + rich, encoding="utf-8")
        self.assert_success(self.run_cli())
        raw, parsed = self.read_html()
        self.assertIn("한글 학습", raw)
        self.assertIn('<script>alert("실행 금지")</script>', "".join(parsed.code))
        self.assertIn("inline <tag>", "".join(parsed.code))
        self.assertNotIn("script", parsed.tags)
        self.assertIn("https://example.org/paper?x=1&y=2", parsed.links)
        for value in ["입력", "기대 결과", "한글 A", "값 & 경계"]:
            self.assertIn(value, parsed.cells)
        for tag in ["ul", "ol", "li", "strong", "em", "pre", "code", "table"]:
            self.assertIn(tag, parsed.tags)
        self.assertRegex(raw.lower(), r"charset\s*=\s*[\"']?utf-8")
        self.assertRegex(raw, r"@media\s+print")

    def test_unsafe_links_are_not_activated(self):
        bad = ("[a](javascript:alert(1)) [b](//evil.example/x) [c](data:text/html,x) "
               "[d](https://ok.example/p)\n\n")
        self.source.write_text(manuscript() + bad, encoding="utf-8")
        self.assert_success(self.run_cli())
        _, parsed = self.read_html()
        self.assertNotIn("javascript:alert(1)", parsed.links)
        self.assertNotIn("//evil.example/x", parsed.links)
        self.assertNotIn("data:text/html,x", parsed.links)
        self.assertIn("https://ok.example/p", parsed.links)

    def test_toc_targets_exist_and_repeated_headings_have_unique_ids(self):
        for count in COUNTS:
            with self.subTest(count=count):
                self.source.write_text("".join(chapter(n) + "## 반복 제목\n\n설명\n\n"
                                               for n in range(1, count + 1)), encoding="utf-8")
                self.assert_success(self.run_cli())
                _, parsed = self.read_html()
                targets = [href[1:] for href in parsed.links if href.startswith("#")]
                self.assertGreaterEqual(len(set(targets)), count, "Each chapter needs a navigable TOC entry")
                self.assertEqual(len(parsed.ids), len(set(parsed.ids)),
                                 "Repeated titles must not duplicate HTML IDs")
                self.assertTrue(set(targets).issubset(set(parsed.ids)))
                self.assertEqual(parsed.headings, headings(count))
                for n in range(1, count + 1):
                    matches = [href for href, label in zip(parsed.links, parsed.link_labels)
                               if re.match(rf"^{n}강[.]", label) and href.startswith("#")]
                    self.assertTrue(matches, f"Chapter {n} needs its own TOC link")

    def test_fenced_fake_chapter_is_literal_not_outline(self):
        fake = "```text\n# 1강. 코드 속 가짜 제목\n```\n\n"
        self.source.write_text(fake + manuscript(), encoding="utf-8")
        self.assert_success(self.run_cli())
        _, parsed = self.read_html()
        self.assertIn("# 1강. 코드 속 가짜 제목", "".join(parsed.code))
        self.assertEqual(len(parsed.headings), 13)

    def test_repeated_build_is_byte_deterministic(self):
        self.assert_success(self.run_cli(markdown=self.assembled))
        paths = [self.output, self.report, self.assembled]
        first = [p.read_bytes() for p in paths]
        self.assert_success(self.run_cli(markdown=self.assembled))
        self.assertEqual([p.read_bytes() for p in paths], first)


class ChapterRuleTests(CLIBase):
    """Mini-spec 1-2: 강/장 headings, non-chapter H1s, --chapters, title, nav label."""

    def test_jang_heading_form_is_a_chapter(self):
        self.source.write_text(manuscript(range(1, 4), word="장"), encoding="utf-8")
        self.assert_success(self.run_cli(extra=["--chapters", "3"]))
        _, parsed = self.read_html()
        self.assertEqual(parsed.headings, headings(3, "장"))
        links = [label for href, label in zip(parsed.links, parsed.link_labels) if href.startswith("#")]
        self.assertEqual(links, headings(3, "장"))
        data = json.loads(self.report.read_text(encoding="utf-8"))
        self.assertEqual(data["source_chapters"], [1, 2, 3])

    def test_mixed_gang_and_jang_forms_count_in_one_sequence(self):
        self.source.write_text("# 1강. 가\n\n본문\n\n# 2장 나\n\n본문\n\n", encoding="utf-8")
        self.assert_success(self.run_cli(extra=["--chapters", "2"]))

    def test_heading_without_separator_is_not_a_chapter(self):
        self.source.write_text("# 1강제 아님\n\n본문\n\n", encoding="utf-8")
        self.assert_validation_failure(self.run_cli())
        self.assert_no_outputs()

    def test_other_level_one_headings_are_allowed_and_not_counted(self):
        text = "# 머리말\n\n서문\n\n" + manuscript(range(1, 4)) + "# 부록 A\n\n부록\n\n"
        self.source.write_text(text, encoding="utf-8")
        self.assert_success(self.run_cli(extra=["--chapters", "3"]))
        raw, parsed = self.read_html()
        self.assertEqual(parsed.headings, ["머리말", *headings(3), "부록 A"])
        data = json.loads(self.report.read_text(encoding="utf-8"))
        self.assertEqual(data["source_chapters"], [1, 2, 3])
        links = [label for href, label in zip(parsed.links, parsed.link_labels) if href.startswith("#")]
        self.assertEqual(links, headings(3), "TOC lists chapters only")

    def test_chapters_mismatch_fails_without_outputs(self):
        for have, want in ((3, 4), (3, 2), (13, 12), (1, 2)):
            with self.subTest(have=have, want=want):
                self.source.write_text(manuscript(range(1, have + 1)), encoding="utf-8")
                result = self.run_cli(extra=["--chapters", str(want)])
                self.assert_validation_failure(result)
                self.assertIn(str(want), result.stderr)
                self.assert_no_outputs()

    def test_chapters_must_be_positive(self):
        for bad in ("0", "-1", "x"):
            with self.subTest(bad=bad):
                self.assert_validation_failure(self.run_cli(extra=["--chapters", bad]))
                self.assert_no_outputs()

    def test_without_chapters_option_sequence_must_be_consecutive_from_one(self):
        for order in ([2, 3], [1, 3], [1, 1], [2, 1], [1, 2, 4]):
            with self.subTest(order=order):
                self.source.write_text(manuscript(order), encoding="utf-8")
                self.assert_validation_failure(self.run_cli())
                self.assert_no_outputs()

    def test_without_chapters_option_at_least_one_chapter_is_required(self):
        self.source.write_text("# 머리말\n\n본문\n\n## 절\n\n", encoding="utf-8")
        self.assert_validation_failure(self.run_cli())
        self.assert_no_outputs()
        self.source.write_text("본문만 있다.\n", encoding="utf-8")
        self.assert_validation_failure(self.run_cli())
        self.assert_no_outputs()

    def test_default_title_is_first_level_one_heading(self):
        self.source.write_text("# 나의 학습서\n\n서문\n\n" + manuscript(range(1, 4)), encoding="utf-8")
        self.assert_success(self.run_cli())
        _, parsed = self.read_html()
        self.assertEqual(parsed.title, "나의 학습서")

    def test_default_title_without_frontmatter_is_first_chapter_heading(self):
        self.source.write_text(manuscript(range(1, 4)), encoding="utf-8")
        self.assert_success(self.run_cli())
        _, parsed = self.read_html()
        self.assertEqual(parsed.title, "1강. 한글 학습 1")

    def test_default_title_ignores_fenced_heading_and_deeper_headings(self):
        self.source.write_text("## 절\n\n```\n# 가짜\n```\n\n" + manuscript(range(1, 3)), encoding="utf-8")
        self.assert_success(self.run_cli())
        _, parsed = self.read_html()
        self.assertEqual(parsed.title, "1강. 한글 학습 1")

    def test_explicit_title_is_escaped(self):
        self.assert_success(self.run_cli(extra=["--title", "A <b> & 교재"]))
        raw, parsed = self.read_html()
        self.assertEqual(parsed.title, "A <b> & 교재")
        self.assertIn("<title>A &lt;b&gt; &amp; 교재</title>", raw)

    def test_nav_label_is_generic_and_no_course_specific_text(self):
        self.assert_success(self.run_cli())
        raw, parsed = self.read_html()
        self.assertEqual(parsed.nav_label, "목차")
        self.assertNotIn("CS329Z", raw)
        self.assertNotIn("독립 학습 교재", raw)


class ValidationTests(CLIBase):
    """Validate chapter sequence and every source/output alias before writing."""

    def test_missing_chapter_fails_without_outputs(self):
        self.source.write_text(manuscript([1, 3]), encoding="utf-8")
        self.assert_validation_failure(self.run_cli())
        self.assert_no_outputs()

    def test_duplicate_chapter_fails_without_outputs(self):
        self.source.write_text(manuscript() + chapter(1), encoding="utf-8")
        self.assert_validation_failure(self.run_cli())
        self.assert_no_outputs()

    def test_out_of_order_chapters_fail_without_outputs(self):
        self.source.write_text(manuscript([2, 1, *range(3, 14)]), encoding="utf-8")
        self.assert_validation_failure(self.run_cli())
        self.assert_no_outputs()

    def test_missing_source_and_empty_directory_fail_cleanly(self):
        self.assert_validation_failure(self.run_cli(source=self.root / "없음.md"))
        empty = self.root / "빈-디렉터리"
        empty.mkdir()
        self.assert_validation_failure(self.run_cli(source=empty))
        self.assert_no_outputs()

    def test_unclosed_fence_and_table_column_mismatch_fail(self):
        for bad in ("```\n코드\n", "| a | b |\n|---|---|\n| 1 |\n"):
            with self.subTest(bad=bad):
                self.source.write_text(manuscript() + bad, encoding="utf-8")
                self.assert_validation_failure(self.run_cli())
                self.assert_no_outputs()

    def test_output_and_report_are_required(self):
        for missing in ["--output", "--report"]:
            with self.subTest(missing=missing):
                args = [sys.executable, str(CLI), str(self.source)]
                args += ["--report", str(self.report)] if missing == "--output" else ["--output", str(self.output)]
                result = subprocess.run(args, capture_output=True, text=True, timeout=15)
                self.assert_validation_failure(result)
                self.assert_no_outputs()

    def test_each_output_cannot_alias_source(self):
        original = self.source.read_bytes()
        for field in ["output", "report", "markdown"]:
            with self.subTest(field=field):
                kwargs = {field: self.source}
                self.assert_validation_failure(self.run_cli(**kwargs))
                self.assertEqual(self.source.read_bytes(), original)
                self.assert_no_outputs()

    def test_output_paths_must_be_pairwise_distinct(self):
        for first, second in itertools.combinations(["output", "report", "markdown"], 2):
            with self.subTest(pair=(first, second)):
                shared = self.root / "shared-artifact"
                shared.write_bytes(b"existing artifact must survive validation")
                before = shared.read_bytes()
                self.assert_validation_failure(self.run_cli(**{first: shared, second: shared}))
                self.assertEqual(shared.read_bytes(), before)
                self.assert_no_outputs()

    def test_symlink_and_hardlink_source_aliases_are_rejected(self):
        original = self.source.read_bytes()
        for kind in ["symlink", "hardlink"]:
            alias = self.root / kind
            if kind == "symlink":
                alias.symlink_to(self.source)
            else:
                os.link(self.source, alias)
            for field in ["output", "report", "markdown"]:
                with self.subTest(kind=kind, field=field):
                    self.assert_validation_failure(self.run_cli(**{field: alias}))
                    self.assertEqual(self.source.read_bytes(), original)
                    self.assert_no_outputs()

    def test_output_paths_cannot_alias_each_other_through_links(self):
        for first, second in itertools.combinations(["output", "report", "markdown"], 2):
            for kind in ["symlink", "hardlink"]:
                with self.subTest(pair=(first, second), kind=kind):
                    base = self.root / f"{first}-{second}-{kind}"
                    base.write_bytes(b"existing artifact")
                    alias = base.with_suffix(".alias")
                    if kind == "symlink":
                        alias.symlink_to(base)
                    else:
                        os.link(base, alias)
                    before = base.read_bytes()
                    self.assert_validation_failure(self.run_cli(**{first: base, second: alias}))
                    self.assertEqual(base.read_bytes(), before)
                    self.assertEqual(alias.read_bytes(), before)
                    self.assert_no_outputs()

    def test_normalized_parent_path_cannot_alias_source(self):
        directory = self.root / "nested"
        directory.mkdir()
        alias = directory / ".." / self.source.name
        original = self.source.read_bytes()
        for field in ["output", "report", "markdown"]:
            with self.subTest(field=field):
                self.assert_validation_failure(self.run_cli(**{field: alias}))
                self.assertEqual(self.source.read_bytes(), original)
                self.assert_no_outputs()

    def test_directory_member_cannot_be_overwritten(self):
        directory = self.root / "chapters"
        directory.mkdir()
        for n in range(1, 14):
            (directory / f"{n:02}.md").write_text(chapter(n), encoding="utf-8")
        protected = directory / "01.md"
        original = protected.read_bytes()
        for field in ["output", "report", "markdown"]:
            with self.subTest(field=field):
                self.assert_validation_failure(self.run_cli(source=directory, **{field: protected}))
                self.assertEqual(protected.read_bytes(), original)
                self.assert_no_outputs()

    def test_outputs_inside_source_directory_are_rejected(self):
        directory = self.root / "chapters"
        directory.mkdir()
        for n in range(1, 4):
            (directory / f"{n:02}.md").write_text(chapter(n), encoding="utf-8")
        for field in ["output", "report", "markdown"]:
            with self.subTest(field=field):
                self.assert_validation_failure(
                    self.run_cli(source=directory, **{field: directory / "new.out"}))
                self.assertFalse((directory / "new.out").exists())
                self.assert_no_outputs()


if __name__ == "__main__":
    unittest.main()
