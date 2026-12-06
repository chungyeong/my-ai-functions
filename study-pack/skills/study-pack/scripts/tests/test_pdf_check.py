"""Tests for pdf_check.py.

HTML parsing and report logic run against a stubbed pdftotext -bbox output (only the subprocess
boundary, pdf_check.pdftotext_bbox, is replaced). Tests that need poppler skip when it is absent.
"""
from __future__ import annotations

import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
from contextlib import redirect_stderr, redirect_stdout

SCRIPTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPTS))
import pdf_check  # noqa: E402

CLI = SCRIPTS / "pdf_check.py"
HAVE_PDFTOTEXT = shutil.which("pdftotext") is not None


def html_doc(*headings: str, body: str = "") -> str:
    parts = "".join(f"<h1>{h}</h1><p>본문 text</p>" for h in headings)
    return (f"<!doctype html><html><head><title>숨김 제목</title><style>h1{{color:red}}</style></head>"
            f"<body><nav></nav>{parts}{body}</body></html>")


def bbox(*pages) -> str:
    """pages: each is (width, height, [(x0, y0, x1, y1, text), ...])."""
    out = ['<doc>']
    for width, height, words in pages:
        out.append(f'<page width="{width}" height="{height}">')
        for x0, y0, x1, y1, text in words:
            out.append(f'<word xMin="{x0}" yMin="{y0}" xMax="{x1}" yMax="{y1}">{text}</word>')
        out.append('</page>')
    out.append('</doc>')
    return "\n".join(out)


def page(*texts, width=595, height=842):
    return (width, height, [(10 + 5 * i, 10, 40 + 5 * i, 20, t) for i, t in enumerate(texts)])


class StubbedCase(unittest.TestCase):
    def setUp(self):
        self.sandbox = tempfile.TemporaryDirectory()
        self.addCleanup(self.sandbox.cleanup)
        self.root = Path(self.sandbox.name)
        self.html = self.root / "book.html"
        self.pdf = self.root / "book.pdf"
        self.pdf.write_bytes(b"%PDF-stub")

    def run_check(self, html, bbox_text, chapters=None):
        self.html.write_text(html, encoding="utf-8")
        with patch.object(pdf_check, "pdftotext_bbox", return_value=bbox_text):
            return pdf_check.check(str(self.html), str(self.pdf), chapters)

    def run_main(self, html, bbox_text, *extra):
        self.html.write_text(html, encoding="utf-8")
        out, err = io.StringIO(), io.StringIO()
        with patch.object(pdf_check, "pdftotext_bbox", return_value=bbox_text), \
                redirect_stdout(out), redirect_stderr(err):
            code = pdf_check.main([str(self.html), str(self.pdf), *extra])
        return code, out.getvalue(), err.getvalue()


class ReportLogicTests(StubbedCase):
    GOOD_HTML = html_doc("1강. 시작", "2장 둘째")
    GOOD_BBOX = bbox(page("1강.", "시작", "본문", "text"), page("2장", "둘째", "본문", "text"))

    def test_clean_document_passes_with_matching_chapter_count(self):
        ok, report = self.run_check(self.GOOD_HTML, self.GOOD_BBOX, chapters=2)
        self.assertTrue(ok, report)
        self.assertEqual(report["pages"], 2)
        self.assertEqual(report["lecture_titles"], 2)
        self.assertEqual(report["empty_text_pages"], [])
        self.assertEqual(report["words_outside_page"], [])
        self.assertEqual(report["replacement_chars"], 0)
        self.assertEqual(report["missing_chars_total"], 0)
        self.assertEqual(report["lecture_titles_absent_in_pdf"], [])
        self.assertEqual(report["visual_review"], "not_assessed")

    def test_chapter_count_defaults_to_at_least_one(self):
        ok, _ = self.run_check(self.GOOD_HTML, self.GOOD_BBOX)
        self.assertTrue(ok)
        no_chapter = html_doc("머리말")
        ok, report = self.run_check(no_chapter, bbox(page("머리말", "본문", "text")))
        self.assertFalse(ok)
        self.assertEqual(report["lecture_titles"], 0)

    def test_chapter_count_must_equal_n_when_given(self):
        for expected in (1, 3):
            with self.subTest(expected=expected):
                ok, report = self.run_check(self.GOOD_HTML, self.GOOD_BBOX, chapters=expected)
                self.assertFalse(ok)
                self.assertEqual(report["lecture_titles"], 2)

    def test_single_chapter_document(self):
        ok, report = self.run_check(html_doc("1장 유일"), bbox(page("1장", "유일", "본문", "text")), chapters=1)
        self.assertTrue(ok, report)

    def test_style_script_head_and_title_text_are_not_visible_text(self):
        ok, report = self.run_check(self.GOOD_HTML + "<script>var 숨김스크립트=1</script>", self.GOOD_BBOX)
        self.assertTrue(ok, report)

    def test_empty_text_page_is_reported(self):
        ok, report = self.run_check(self.GOOD_HTML, bbox(
            page("1강.", "시작", "본문", "text"), page(), page("2장", "둘째", "본문", "text")))
        self.assertFalse(ok)
        self.assertEqual(report["empty_text_pages"], [2])

    def test_word_outside_page_bbox_is_reported(self):
        words = [(10, 10, 40, 20, "1강."), (10, 30, 700, 40, "시작"), (10, 50, 40, 60, "본문"),
                 (10, 70, 40, 80, "text")]
        second = page("2장", "둘째", "본문", "text")
        ok, report = self.run_check(self.GOOD_HTML, bbox((595, 842, words), second))
        self.assertFalse(ok)
        self.assertEqual(report["words_outside_page"], [{"page": 1, "word": "시작"}])

    def test_negative_coordinates_beyond_tolerance_are_outside(self):
        words = [(-3, 10, 40, 20, "1강."), (-0.4, 10, 40, 20, "시작"), (10, 50, 40, 60, "본문"),
                 (10, 70, 40, 80, "text")]
        ok, report = self.run_check(self.GOOD_HTML, bbox((595, 842, words),
                                                          page("2장", "둘째", "본문", "text")))
        self.assertFalse(ok)
        self.assertEqual([w["word"] for w in report["words_outside_page"]], ["1강."])

    def test_replacement_character_is_reported(self):
        ok, report = self.run_check(self.GOOD_HTML, bbox(
            page("1강.", "시작", "본문", "text", "�"), page("2장", "둘째", "본문", "text")))
        self.assertFalse(ok)
        self.assertEqual(report["replacement_chars"], 1)

    def test_html_chars_missing_in_pdf_are_counted(self):
        html = html_doc("1강. 시작", "2장 둘째", body="<p>사라질Zq</p>")
        ok, report = self.run_check(html, self.GOOD_BBOX)
        self.assertFalse(ok)
        self.assertEqual(report["missing_chars_total"], 5)
        self.assertEqual(dict(report["missing_chars_top"])["Z"], 1)

    def test_ligature_glyphs_are_normalized_before_comparison(self):
        html = html_doc("1강. 시작", body="<p>file offline fluffy first</p>")
        words = ["1강.", "시작", "본문", "text", "ﬁle", "oﬀline", "ﬂuﬀy", "ﬁrst"]
        ok, report = self.run_check(html, bbox(page(*words)), chapters=1)
        self.assertTrue(ok, report)
        self.assertEqual(report["missing_chars_total"], 0)

    def test_character_comparison_ignores_whitespace_and_html_entities(self):
        html = html_doc("1강. 시작", body="<p>A &amp; B</p>")
        ok, report = self.run_check(html, bbox(page("1강.", "시작", "본문", "text", "A", "&amp;", "B")), chapters=1)
        self.assertTrue(ok, report)

    def test_absent_chapter_title_is_reported(self):
        ok, report = self.run_check(self.GOOD_HTML, bbox(
            page("1강.", "시작", "본문", "text"), page("2장", "본문", "text", "둘")))
        self.assertFalse(ok)
        self.assertEqual(report["lecture_titles_absent_in_pdf"], ["2장 둘째"])

    def test_chapter_titles_need_separator_and_both_forms_count(self):
        html = html_doc("1강. 가", "2장 나", "3강 다", "4강제 아님", "머리말")
        parser_titles = pdf_check.chapter_titles(html)
        self.assertEqual(parser_titles, ["1강. 가", "2장 나", "3강 다"])


class MainTests(StubbedCase):
    GOOD_HTML = ReportLogicTests.GOOD_HTML
    GOOD_BBOX = ReportLogicTests.GOOD_BBOX

    def test_exit_zero_prints_json_and_writes_json_output(self):
        target = self.root / "out" / "pdf.json"
        code, out, err = self.run_main(self.GOOD_HTML, self.GOOD_BBOX, "--chapters", "2",
                                       "--json-output", str(target))
        self.assertEqual(code, 0, out + err)
        self.assertEqual(json.loads(out), json.loads(target.read_text(encoding="utf-8")))
        self.assertEqual(json.loads(out)["pages"], 2)

    def test_exit_one_when_chapter_count_differs(self):
        code, out, _ = self.run_main(self.GOOD_HTML, self.GOOD_BBOX, "--chapters", "3")
        self.assertEqual(code, 1)
        self.assertEqual(json.loads(out)["lecture_titles"], 2)

    def test_chapters_must_be_positive(self):
        for bad in ("0", "-1", "x"):
            with self.subTest(bad=bad), redirect_stderr(io.StringIO()):
                with self.assertRaises(SystemExit) as raised:
                    pdf_check.main([str(self.html), str(self.pdf), "--chapters", bad])
                self.assertEqual(raised.exception.code, 2)

    def test_tool_failure_exits_two_with_message_on_stderr(self):
        self.html.write_text(self.GOOD_HTML, encoding="utf-8")
        err = io.StringIO()
        with patch.object(pdf_check, "pdftotext_bbox", side_effect=pdf_check.ToolError("pdftotext not found")), \
                redirect_stdout(io.StringIO()), redirect_stderr(err):
            code = pdf_check.main([str(self.html), str(self.pdf)])
        self.assertEqual(code, 2)
        self.assertIn("pdftotext not found", err.getvalue())

    def test_missing_html_exits_two_with_message(self):
        err = io.StringIO()
        with redirect_stdout(io.StringIO()), redirect_stderr(err):
            code = pdf_check.main([str(self.root / "없음.html"), str(self.pdf)])
        self.assertEqual(code, 2)
        self.assertIn("error", err.getvalue().lower())


class SubprocessBoundaryTests(unittest.TestCase):
    def test_missing_pdftotext_gives_clear_message_not_traceback(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            html = root / "a.html"
            html.write_text(html_doc("1강. 가"), encoding="utf-8")
            empty = root / "empty-path"
            empty.mkdir()
            env = dict(os.environ, PATH=str(empty), PYTHONDONTWRITEBYTECODE="1")
            result = subprocess.run([sys.executable, str(CLI), str(html), str(root / "a.pdf")],
                                    capture_output=True, text=True, encoding="utf-8", env=env, timeout=15)
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertIn("pdftotext", result.stderr)
        self.assertIn("poppler", result.stderr)
        self.assertNotIn("Traceback", result.stderr)

    def test_help_works(self):
        result = subprocess.run([sys.executable, str(CLI), "--help"], capture_output=True,
                                text=True, encoding="utf-8", timeout=15)
        self.assertEqual(result.returncode, 0, result.stderr)
        for flag in ("--json-output", "--chapters"):
            self.assertIn(flag, result.stdout)
        self.assertNotIn("CS329Z", CLI.read_text(encoding="utf-8"))


def tiny_pdf(page_texts: list[str]) -> bytes:
    """Hand-written PDF (Helvetica, ASCII only); an empty string yields a page without text."""
    objects = [b"<< /Type /Catalog /Pages 2 0 R >>"]
    kids = " ".join(f"{3 + 2 * i} 0 R" for i in range(len(page_texts)))
    objects.append(f"<< /Type /Pages /Kids [{kids}] /Count {len(page_texts)} >>".encode())
    font_id = 3 + 2 * len(page_texts)
    for i, text in enumerate(page_texts):
        content_id = 4 + 2 * i
        objects.append((f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents {content_id} 0 R "
                        f"/Resources << /Font << /F1 {font_id} 0 R >> >> >>").encode())
        stream = f"BT /F1 24 Tf 72 700 Td ({text}) Tj ET".encode() if text else b""
        objects.append(b"<< /Length " + str(len(stream)).encode() + b" >>\nstream\n" + stream + b"\nendstream")
    objects.append(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
    out = bytearray(b"%PDF-1.4\n")
    offsets = []
    for number, body in enumerate(objects, 1):
        offsets.append(len(out))
        out += f"{number} 0 obj\n".encode() + body + b"\nendobj\n"
    xref = len(out)
    out += f"xref\n0 {len(objects) + 1}\n0000000000 65535 f \n".encode()
    for offset in offsets:
        out += f"{offset:010d} 00000 n \n".encode()
    out += f"trailer\n<< /Size {len(objects) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
    return bytes(out)


@unittest.skipUnless(HAVE_PDFTOTEXT, "poppler pdftotext not installed")
class RealPdftotextTests(unittest.TestCase):
    def setUp(self):
        self.sandbox = tempfile.TemporaryDirectory()
        self.addCleanup(self.sandbox.cleanup)
        self.root = Path(self.sandbox.name)
        self.html = self.root / "a.html"
        self.pdf = self.root / "a.pdf"

    def run_cli(self, html_body, pages, *extra):
        self.html.write_text(f"<html><body>{html_body}</body></html>", encoding="utf-8")
        self.pdf.write_bytes(tiny_pdf(pages))
        return subprocess.run([sys.executable, str(CLI), str(self.html), str(self.pdf), *extra],
                              capture_output=True, text=True, encoding="utf-8", timeout=30,
                              env=dict(os.environ, PYTHONDONTWRITEBYTECODE="1"))

    def test_text_preserved_in_real_pdf_but_no_korean_chapter_heading(self):
        result = self.run_cli("<h1>Hello</h1><p>World</p>", ["Hello World"])
        report = json.loads(result.stdout)
        self.assertEqual(report["pages"], 1)
        self.assertEqual(report["empty_text_pages"], [])
        self.assertEqual(report["words_outside_page"], [])
        self.assertEqual(report["missing_chars_total"], 0)
        self.assertEqual(report["lecture_titles"], 0)
        self.assertEqual(result.returncode, 1, "no chapter heading found, default needs at least one")

    def test_missing_text_and_empty_page_in_real_pdf(self):
        result = self.run_cli("<p>Hello Zebra</p>", ["Hello", ""])
        report = json.loads(result.stdout)
        self.assertEqual(report["pages"], 2)
        self.assertEqual(report["empty_text_pages"], [2])
        self.assertEqual(report["missing_chars_total"], 5)
        self.assertEqual(result.returncode, 1)

    def test_invalid_pdf_exits_two_without_traceback(self):
        self.html.write_text("<html><body><p>x</p></body></html>", encoding="utf-8")
        self.pdf.write_bytes(b"not a pdf")
        result = subprocess.run([sys.executable, str(CLI), str(self.html), str(self.pdf)],
                                capture_output=True, text=True, encoding="utf-8", timeout=30,
                                env=dict(os.environ, PYTHONDONTWRITEBYTECODE="1"))
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertTrue(result.stderr.strip())
        self.assertNotIn("Traceback", result.stderr)


if __name__ == "__main__":
    unittest.main()
