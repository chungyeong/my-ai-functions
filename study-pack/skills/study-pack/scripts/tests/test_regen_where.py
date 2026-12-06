"""Tests for regen_where.py: page-cite parsing, line classification, line choice and CLI behavior."""
from __future__ import annotations

import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout

SCRIPTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPTS))
import regen_where  # noqa: E402

CLI = SCRIPTS / "regen_where.py"


class CiteParserTests(unittest.TestCase):
    def pages(self, line, lec="01", prefix="L"):
        return regen_where.line_pages(line, lec, prefix)

    def test_single_page(self):
        self.assertEqual(self.pages("정의는 p12 에 있다."), {12})

    def test_dotted_and_physical_page_forms(self):
        self.assertEqual(self.pages("p.7"), {7})
        self.assertEqual(self.pages("물리 p9"), {9})

    def test_range_is_expanded(self):
        self.assertEqual(self.pages("p12–14"), {12, 13, 14})
        self.assertEqual(self.pages("p12-14"), {12, 13, 14})
        self.assertEqual(self.pages("p12~14"), {12, 13, 14})
        self.assertEqual(self.pages("p12–p14"), {12, 13, 14})

    def test_dot_separated_list_with_range(self):
        self.assertEqual(self.pages("p13·30–32·53"), {13, 30, 31, 32, 53})

    def test_comma_separated_list(self):
        self.assertEqual(self.pages("p5, 9, 11–12"), {5, 9, 11, 12})

    def test_prefixed_cite_of_this_chapter_counts(self):
        self.assertEqual(self.pages("(L08 p73)", lec="08"), {73})

    def test_prefixed_cite_of_other_chapter_is_ignored(self):
        self.assertEqual(self.pages("(L08 p73)", lec="03"), set())
        self.assertEqual(self.pages("p4 와 (L08 p73)", lec="03"), {4})

    def test_prefix_is_configurable(self):
        self.assertEqual(self.pages("(S08 p73)", lec="08", prefix="S"), {73})
        self.assertEqual(self.pages("(S08 p73)", lec="03", prefix="S"), set())

    def test_cite_of_another_source_id_is_ignored(self):
        # "(HW1 p.21–22)" cites a handout, not this chapter's slides; "(L02 p5)" under --prefix S
        # names a different source family. Neither may count as a bare page cite.
        self.assertEqual(self.pages("(HW1 p.21–22)", lec="04"), set())
        self.assertEqual(self.pages("(L02 p5)", lec="01", prefix="S"), set())
        self.assertEqual(self.pages("물리 p12와 (HW2 p.3)", lec="04"), {12})

    def test_range_expansion_is_per_cite(self):
        self.assertEqual(self.pages("(p12-14) 다음 (p20-22)"), {12, 13, 14, 20, 21, 22})
        self.assertEqual(self.pages("(L08 p5) 그리고 (L08 p12-14)", lec="08"), {5, 12, 13, 14})

    def test_punctuation_between_prefix_and_page_keeps_chapter_binding(self):
        for line in ("L08의 p73", "(L08, p73)", "(L08: p73)", "(L08 의 p73)"):
            self.assertEqual(self.pages(line, lec="09"), set(), line)
            self.assertEqual(self.pages(line, lec="08"), {73}, line)

    def test_page_token_needs_left_boundary(self):
        self.assertEqual(self.pages("HTTP2 와 step3 그리고 mp4"), set())
        self.assertEqual(self.pages("(p5)"), {5})

    def test_inline_code_is_not_a_cite(self):
        self.assertEqual(self.pages("`p95` 지연과 `p99`"), set())
        self.assertEqual(self.pages("`p95` 지연 (p7)"), {7})

    def test_page_token_before_page_token_is_not_a_source_id(self):
        self.assertEqual(self.pages("(p12 p14)"), {12, 14})
        self.assertEqual(self.pages("(L08 p73 p75)", lec="08"), {73, 75})
        self.assertEqual(self.pages("(HW1 p.21)", lec="04"), set())

    def test_no_cite_gives_empty_set(self):
        self.assertEqual(self.pages("페이지 인용이 없는 줄"), set())
        self.assertEqual(self.pages(""), set())

    def test_topic_pages_forms(self):
        self.assertEqual(regen_where.topic_pages("5"), {5})
        self.assertEqual(regen_where.topic_pages("3-6"), {3, 4, 5, 6})
        self.assertEqual(regen_where.topic_pages(7), {7})
        self.assertEqual(regen_where.topic_pages("x"), set())


class ClassifyTests(unittest.TestCase):
    def test_sections_by_h2_heading(self):
        lines = ["# 1강. 제목", "머리", "## 개념", "본문", "## 실습", "문제", "## 확인 문제", "q",
                 "## 연습", "e", "## 근거", "s", "## 출처", "t", "## 검토 범위", "u", "## 다시 본문", "b"]
        self.assertEqual(regen_where.classify(lines), [
            "body", "body", "body", "body", "exercise", "exercise", "exercise", "exercise",
            "exercise", "exercise", "source", "source", "source", "source", "source", "source",
            "body", "body"])

    def test_h3_exercise_heading_only_outside_source(self):
        lines = ["## 개념", "### 확인 문제", "q", "## 근거", "### 확인 문제", "s"]
        self.assertEqual(regen_where.classify(lines),
                         ["body", "exercise", "exercise", "source", "source", "source"])


class ClassifyHeadingTests(unittest.TestCase):
    def kinds(self, *titles):
        return [regen_where.classify([f"## {t}", "x"])[0] for t in titles]

    def test_numbered_and_unnumbered_leading_keyword(self):
        self.assertEqual(self.kinds("3.12 근거와 검토 범위", "출처", "검토 범위", "참고 자료", "7. 출처와 검토 범위"),
                         ["source"] * 5)
        self.assertEqual(self.kinds("3.11 실습과 해설", "확인 문제", "연습 문제"), ["exercise"] * 3)

    def test_keyword_later_in_title_is_body(self):
        self.assertEqual(self.kinds("2. 검색 근거 생성(grounding)", "3. 코드 실습 환경", "배경과 출처"),
                         ["body"] * 3)

    def test_fenced_lines_are_not_headings_and_are_marked(self):
        lines = ["## 3. 실습 코드", "```python", "## setup", "p5", "```", "다음 줄 p5"]
        self.assertEqual(regen_where.classify(lines),
                         ["exercise", "fence", "fence", "fence", "fence", "exercise"])


class RegenCase(unittest.TestCase):
    def setUp(self):
        self.sandbox = tempfile.TemporaryDirectory()
        self.addCleanup(self.sandbox.cleanup)
        self.root = Path(self.sandbox.name)
        self.chapters = self.root / "chapters"
        self.ledger = self.root / "ledger"
        self.chapters.mkdir()
        self.ledger.mkdir()

    def chapter(self, nn, text, directory=None):
        (directory or self.chapters).joinpath(f"{nn}.md").write_text(text, encoding="utf-8")

    def write_ledger(self, nn, topics, prefix="L"):
        path = self.ledger / f"{prefix}{nn}.json"
        path.write_text(json.dumps({"lecture": nn, "topics": topics}, ensure_ascii=False, indent=2) + "\n",
                        encoding="utf-8")
        return path

    def topic(self, pages, topic="주제", type_="CONTENT", where="old", **extra):
        return {"pages": pages, "topic": topic, "type": type_, "status": "covered", "where": where,
                "gap": "", **extra}

    def run_cli(self, *extra, chapters_dir=None, ledger_dir=None):
        args = [sys.executable, str(CLI), "--chapters-dir", str(chapters_dir or self.chapters),
                "--ledger-dir", str(ledger_dir or self.ledger), *extra]
        return subprocess.run(args, capture_output=True, text=True, encoding="utf-8", timeout=15,
                              env=dict(os.environ, PYTHONDONTWRITEBYTECODE="1"))

    def read(self, path):
        return json.loads(Path(path).read_text(encoding="utf-8"))


class CliTests(RegenCase):
    BODY = ("# 1강. 제목\n"          # 1
            "\n"                      # 2
            "## 개념\n"               # 3
            "넓은 인용 p1–20 이다.\n"  # 4 body, 20 pages
            "좁은 인용 p5 이다.\n"      # 5 body, 1 page
            "역시 좁다 p5–6.\n"        # 6 body, 2 pages
            "또 다른 p5·7.\n"          # 7 body, 2 pages
            "정확히 p6 만.\n"          # 8 body, 1 page
            "인용 없음.\n"             # 9
            "## 실습\n"               # 10
            "실습은 p30 을 본다.\n"     # 11 exercise
            "## 근거\n"               # 12
            "근거는 p5 와 p30.\n")     # 13 source: never chosen

    def test_help_works(self):
        result = subprocess.run([sys.executable, str(CLI), "--help"], capture_output=True,
                                text=True, encoding="utf-8", timeout=15)
        self.assertEqual(result.returncode, 0, result.stderr)
        for flag in ("--chapters-dir", "--ledger-dir", "--prefix", "--write"):
            self.assertIn(flag, result.stdout)

    def test_dry_run_does_not_write_and_reports_summary(self):
        self.chapter("01", self.BODY)
        path = self.write_ledger("01", [self.topic("5")])
        before = path.read_bytes()
        result = self.run_cli()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(path.read_bytes(), before)
        self.assertIn("content=1 changed=1 miss=0 write=False", result.stdout)

    def test_write_picks_three_narrowest_body_lines_in_line_order(self):
        self.chapter("01", self.BODY)
        path = self.write_ledger("01", [self.topic("5-6")])
        result = self.run_cli("--write")
        self.assertEqual(result.returncode, 0, result.stderr)
        # body lines citing 5 or 6 by width: 5(1),8(1),6(2),7(2),4(20) -> narrowest three, sorted
        self.assertEqual(self.read(path)["topics"][0]["where"], "chapters/01.md:5,6,8")

    def test_exercise_lines_are_fallback_only_and_source_lines_never_used(self):
        self.chapter("01", self.BODY)
        path = self.write_ledger("01", [self.topic("30"), self.topic("5")])
        self.assertEqual(self.run_cli("--write").returncode, 0)
        topics = self.read(path)["topics"]
        self.assertEqual(topics[0]["where"], "chapters/01.md:11")
        self.assertNotIn("13", topics[1]["where"].split(":")[1].split(","))

    def test_where_uses_chapters_dir_basename(self):
        other = self.root / "ch-본문"
        other.mkdir()
        self.chapter("01", self.BODY, other)
        path = self.write_ledger("01", [self.topic("5")])
        self.assertEqual(self.run_cli("--write", chapters_dir=other).returncode, 0)
        self.assertTrue(self.read(path)["topics"][0]["where"].startswith("ch-본문/01.md:"))
        # trailing slash and relative-looking paths resolve to the same basename
        self.assertEqual(self.run_cli("--write", chapters_dir=str(other) + "/").returncode, 0)
        self.assertTrue(self.read(path)["topics"][0]["where"].startswith("ch-본문/01.md:"))

    def test_miss_prints_line_and_exits_one_but_keeps_old_where(self):
        self.chapter("01", self.BODY)
        path = self.write_ledger("01", [self.topic("99", topic="없는 주제", where="keep-me"),
                                        self.topic("5")])
        result = self.run_cli("--write")
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        miss = [line for line in result.stdout.splitlines() if line.startswith("MISS")]
        self.assertEqual(len(miss), 1)
        self.assertIn("L01", miss[0])
        self.assertIn("p99", miss[0])
        self.assertIn("없는 주제", miss[0])
        self.assertIn("keep-me", miss[0])
        topics = self.read(path)["topics"]
        self.assertEqual(topics[0]["where"], "keep-me")
        self.assertTrue(topics[1]["where"].startswith("chapters/01.md:"))

    def test_admin_and_repeat_topics_are_untouched_and_not_counted(self):
        self.chapter("01", self.BODY)
        path = self.write_ledger("01", [self.topic("99", type_="ADMIN", where="a"),
                                        self.topic("98", type_="REPEAT", where="r"),
                                        self.topic("5")])
        result = self.run_cli("--write")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("content=1", result.stdout)
        topics = self.read(path)["topics"]
        self.assertEqual((topics[0]["where"], topics[1]["where"]), ("a", "r"))

    def test_prefix_filters_ledger_files_and_cites(self):
        text = "## 개념\n다른 장 인용 (L02 p5) 이다.\n이 장 인용 (S01 p5) 이다.\n맨 인용 p5 이다.\n"
        self.chapter("01", text)
        self.chapter("02", text)
        l_path = self.write_ledger("01", [self.topic("5", where="untouched")], prefix="L")
        s_path = self.write_ledger("01", [self.topic("5")], prefix="S")
        s_other = self.write_ledger("02", [self.topic("5")], prefix="S")
        result = self.run_cli("--prefix", "S", "--write")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.read(l_path)["topics"][0]["where"], "untouched")
        # line 2 "(L02 p5)" names another source family under --prefix S, so it never counts
        self.assertEqual(self.read(s_path)["topics"][0]["where"], "chapters/01.md:3,4")
        # chapter 02: "(S01 p5)" is another chapter's cite and "(L02 p5)" another family's; only bare p5 counts
        self.assertEqual(self.read(s_other)["topics"][0]["where"], "chapters/02.md:4")
        self.assertIn("content=2", result.stdout)

    def test_other_chapter_cites_with_default_prefix_are_ignored(self):
        self.chapter("01", "## 개념\n(L02 p5) 다른 장.\n(L01 p5) 이 장.\n")
        path = self.write_ledger("01", [self.topic("5")])
        self.assertEqual(self.run_cli("--write").returncode, 0)
        self.assertEqual(self.read(path)["topics"][0]["where"], "chapters/01.md:3")

    def test_ledgers_processed_in_sorted_order_and_only_matching_names(self):
        for nn in ("02", "01"):   # created in reverse order; both topics MISS so the print order shows processing order
            self.chapter(nn, "## 개념\n본문 p5.\n")
            self.write_ledger(nn, [self.topic("77", topic=f"주제{nn}")])
        (self.ledger / "notes.json").write_text("{}", encoding="utf-8")
        (self.ledger / "L1x.json").write_text("{}", encoding="utf-8")
        (self.ledger / "L01.json.bak").write_text("{}", encoding="utf-8")
        result = self.run_cli()
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("content=2", result.stdout)
        miss = [ln for ln in result.stdout.splitlines() if ln.startswith("MISS")]
        self.assertEqual([ln.split()[1] for ln in miss], ["L01", "L02"])

    def test_miss_in_one_ledger_does_not_stop_others_from_being_written(self):
        self.chapter("01", "## 개념\n본문 p5.\n")
        self.chapter("02", "## 개념\n본문 p5.\n")
        first = self.write_ledger("01", [self.topic("77")])
        second = self.write_ledger("02", [self.topic("5")])
        result = self.run_cli("--write")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.read(second)["topics"][0]["where"], "chapters/02.md:2")
        self.assertEqual(self.read(first)["topics"][0]["where"], "old")

    def test_json_format_key_order_unicode_indent_and_trailing_newline(self):
        self.chapter("01", self.BODY)
        path = self.write_ledger("01", [self.topic("5", topic="한글 주제")])
        self.run_cli("--write")
        raw = path.read_text(encoding="utf-8")
        data = json.loads(raw)
        self.assertEqual(list(data["topics"][0]), ["pages", "topic", "type", "status", "where", "gap"])
        self.assertEqual(list(data), ["lecture", "topics"])
        self.assertIn("한글 주제", raw)
        self.assertNotIn("\\u", raw)
        self.assertTrue(raw.endswith("}\n") and not raw.endswith("\n\n"))
        self.assertEqual(raw, json.dumps(data, ensure_ascii=False, indent=2) + "\n")

    def test_unchanged_where_counts_as_not_changed(self):
        self.chapter("01", self.BODY)
        self.write_ledger("01", [self.topic("5")])
        self.run_cli("--write")
        again = self.run_cli()
        self.assertIn("changed=0", again.stdout)

    def test_missing_chapter_file_and_missing_dirs_are_errors_on_stderr(self):
        self.write_ledger("01", [self.topic("5")])
        result = self.run_cli()
        self.assertEqual(result.returncode, 2)
        self.assertIn("01.md", result.stderr)
        self.assertNotIn("Traceback", result.stderr)
        result = self.run_cli(ledger_dir=self.root / "없음")
        self.assertEqual(result.returncode, 2)
        self.assertNotIn("Traceback", result.stderr)
        result = self.run_cli(chapters_dir=self.root / "없음")
        self.assertEqual(result.returncode, 2)
        self.assertNotIn("Traceback", result.stderr)

    def test_no_matching_ledger_is_an_error(self):
        result = self.run_cli()
        self.assertEqual(result.returncode, 2)
        self.assertIn("ledger", result.stderr.lower())

    def test_invalid_ledger_json_is_an_error_not_a_traceback(self):
        self.chapter("01", self.BODY)
        (self.ledger / "L01.json").write_text("{not json", encoding="utf-8")
        result = self.run_cli()
        self.assertEqual(result.returncode, 2)
        self.assertIn("L01.json", result.stderr)
        self.assertNotIn("Traceback", result.stderr)


class CliFindingTests(RegenCase):
    def test_range_after_earlier_cite_on_same_line_resolves(self):
        self.chapter("02", "## 개념\n(L02 p5) 그리고 (L02 p12-14).\n")
        path = self.write_ledger("02", [self.topic("13")])
        self.assertEqual(self.run_cli("--write").returncode, 0)
        self.assertEqual(self.read(path)["topics"][0]["where"], "chapters/02.md:2")

    def test_percentile_code_span_and_fence_do_not_resolve_a_topic(self):
        self.chapter("01", "## 개념\n지연은 `p99` 로 본다.\n```\nlat p99\n```\n")
        self.write_ledger("01", [self.topic("99")])
        result = self.run_cli()
        self.assertEqual(result.returncode, 1)
        self.assertIn("MISS", result.stdout)

    def test_other_chapter_cite_with_punctuation_is_a_miss_here(self):
        self.chapter("02", "## 개념\nL01의 p30 을 본다.\n")
        self.write_ledger("02", [self.topic("30")])
        self.assertEqual(self.run_cli().returncode, 1)

    def test_grounding_heading_is_body(self):
        self.chapter("01", "## 2. 검색 근거 생성(grounding)\n(L01 p12)\n")
        path = self.write_ledger("01", [self.topic("12")])
        self.assertEqual(self.run_cli("--write").returncode, 0)
        self.assertEqual(self.read(path)["topics"][0]["where"], "chapters/01.md:2")

    def test_ledger_chapter_key_maps_many_ledgers_to_one_chapter_with_prefixed_cites_only(self):
        self.chapter("03", "## 개념\n맨 인용 p7.\n(S04 p7) 넷째 논문.\n(S05 p7) 다섯째.\n")
        a = self.write_ledger("04", [self.topic("7")], prefix="S")
        b = self.write_ledger("05", [self.topic("7")], prefix="S")
        for path in (a, b):
            d = self.read(path)
            d["chapter"] = "03"
            path.write_text(json.dumps(d, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        result = self.run_cli("--prefix", "S", "--write")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.read(a)["topics"][0]["where"], "chapters/03.md:3")
        self.assertEqual(self.read(b)["topics"][0]["where"], "chapters/03.md:4")

    def test_ledger_chapter_key_bare_cite_only_is_miss(self):
        self.chapter("03", "## 개념\n맨 인용 p7.\n")
        path = self.write_ledger("04", [self.topic("7")], prefix="S")
        d = self.read(path)
        d["chapter"] = "03"
        path.write_text(json.dumps(d), encoding="utf-8")
        self.assertEqual(self.run_cli("--prefix", "S").returncode, 1)

    def test_missing_where_key_is_allowed(self):
        self.chapter("01", "## 개념\n본문 p5.\n")
        path = self.ledger / "L01.json"
        t = self.topic("5")
        del t["where"]
        path.write_text(json.dumps({"topics": [t]}), encoding="utf-8")
        self.assertEqual(self.run_cli("--write").returncode, 0)
        self.assertEqual(self.read(path)["topics"][0]["where"], "chapters/01.md:2")

    def test_bad_later_ledger_aborts_before_any_write(self):
        self.chapter("01", "## 개념\n본문 p5.\n")
        first = self.write_ledger("01", [self.topic("5")])
        before = first.read_bytes()
        (self.ledger / "L02.json").write_text('{"topics": [{"pages": "1"}]}', encoding="utf-8")
        self.chapter("02", "x\n")
        result = self.run_cli("--write")
        self.assertEqual(result.returncode, 2)
        self.assertIn("L02.json", result.stderr)
        self.assertEqual(first.read_bytes(), before)

    def test_missing_chapter_for_later_ledger_aborts_before_any_write(self):
        self.chapter("01", "## 개념\n본문 p5.\n")
        first = self.write_ledger("01", [self.topic("5")])
        before = first.read_bytes()
        self.write_ledger("02", [self.topic("5")])
        self.assertEqual(self.run_cli("--write").returncode, 2)
        self.assertEqual(first.read_bytes(), before)


class MainFunctionTests(RegenCase):
    def test_main_returns_exit_code_in_process(self):
        self.chapter("01", "## 개념\n본문 p5.\n")
        self.write_ledger("01", [self.topic("5")])
        out, err = io.StringIO(), io.StringIO()
        with redirect_stdout(out), redirect_stderr(err):
            code = regen_where.main(["--chapters-dir", str(self.chapters), "--ledger-dir", str(self.ledger)])
        self.assertEqual(code, 0, err.getvalue())


if __name__ == "__main__":
    unittest.main()
