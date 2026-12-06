"""CLI tests for check.py: structural inspection with the 1..N / consecutive-from-1 chapter rule."""
from __future__ import annotations

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPTS))
import check  # noqa: E402

CLI = SCRIPTS / "check.py"


def chapter(number: int, word: str = "강") -> str:
    sep = "." if word == "강" else ""
    return f"# {number}{word}{sep} 제목 {number}\n\n문단.\n\n## 절\n\n- 항목\n\n"


def manuscript(order, word: str = "강") -> str:
    return "".join(chapter(n, word) for n in order)


class CheckCLITests(unittest.TestCase):
    def setUp(self):
        self.sandbox = tempfile.TemporaryDirectory()
        self.addCleanup(self.sandbox.cleanup)
        self.root = Path(self.sandbox.name)
        self.source = self.root / "원고.md"
        self.json_out = self.root / "structure.json"
        self.build_out = self.root / "assembled.md"

    def write(self, text):
        self.source.write_text(text, encoding="utf-8")

    def run_cli(self, *extra, source=None, json_output=True, build_out=False):
        args = [sys.executable, str(CLI), str(source or self.source)]
        if json_output:
            args += ["--json-output", str(self.json_out)]
        if build_out:
            args += ["--build-out", str(self.build_out)]
        args += list(extra)
        env = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
        return subprocess.run(args, capture_output=True, text=True, encoding="utf-8", env=env, timeout=15)

    def report(self):
        return json.loads(self.json_out.read_text(encoding="utf-8"))

    def test_runs_in_isolated_mode_from_another_cwd(self):
        # `python3 -I` drops the script directory from sys.path; check.py must still find build.py.
        self.write("# 1장. 하나\n\n본문.\n")
        result = subprocess.run([sys.executable, "-I", str(CLI), str(self.source), "--json-output",
                                 str(self.json_out)], capture_output=True, text=True, encoding="utf-8",
                                cwd=self.root, timeout=15)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.report()["source_chapters"], [1])

    def test_help_works(self):
        result = subprocess.run([sys.executable, str(CLI), "--help"], capture_output=True,
                                text=True, encoding="utf-8", timeout=15)
        self.assertEqual(result.returncode, 0, result.stderr)
        for flag in ("--chapters", "--build-out", "--min-chars", "--json-output"):
            self.assertIn(flag, result.stdout)

    def test_valid_manuscripts_of_any_chapter_count_pass(self):
        for count in (1, 3, 13):
            for extra in ((), ("--chapters", str(count))):
                with self.subTest(count=count, extra=extra):
                    self.write(manuscript(range(1, count + 1)))
                    result = self.run_cli(*extra)
                    self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                    data = self.report()
                    self.assertEqual(data["판정"], "구조검사 통과")
                    self.assertEqual(data["source_chapters"], list(range(1, count + 1)))
                    self.assertEqual(data["structural_errors"], [])
                    self.assertEqual(len(data["chapters"]), count)
                    self.assertEqual(json.loads(result.stdout), data)

    def test_per_chapter_structure_counts(self):
        self.write("# 머리말\n\n전문.\n\n" + chapter(1) + "```\ncode\n```\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n"
                   + chapter(2))
        self.assertEqual(self.run_cli().returncode, 0)
        first, second = self.report()["chapters"]
        self.assertEqual(first["lecture"], 1)
        self.assertEqual(first["title"], "1강. 제목 1")
        self.assertEqual((first["subheadings"], first["paragraphs"], first["lists"],
                          first["tables"], first["code_blocks"]), (1, 1, 1, 1, 1))
        self.assertEqual((second["subheadings"], second["code_blocks"]), (1, 0))

    def test_jang_headings_are_chapters(self):
        self.write(manuscript(range(1, 4), "장"))
        result = self.run_cli("--chapters", "3")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.report()["source_chapters"], [1, 2, 3])

    def test_other_level_one_headings_are_not_counted(self):
        self.write("# 머리말\n\n" + manuscript(range(1, 3)) + "# 부록\n\n본문\n\n")
        self.assertEqual(self.run_cli("--chapters", "2").returncode, 0)
        self.assertEqual(self.report()["source_chapters"], [1, 2])

    def test_chapters_mismatch_reports_and_exits_nonzero(self):
        for have, want in ((3, 4), (3, 2), (13, 12)):
            with self.subTest(have=have, want=want):
                self.write(manuscript(range(1, have + 1)))
                result = self.run_cli("--chapters", str(want), build_out=True)
                self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                data = self.report()
                self.assertEqual(data["판정"], "보완 필요")
                self.assertTrue(data["structural_errors"])
                self.assertIn(str(want), data["structural_errors"][0])
                self.assertFalse(self.build_out.exists(), "invalid manuscript must not be assembled")

    def test_without_chapters_option_sequence_rules(self):
        for order in ([], [2, 3], [1, 3], [1, 1], [2, 1]):
            with self.subTest(order=order):
                self.write(manuscript(order) or "본문만.\n")
                result = self.run_cli()
                self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                self.assertEqual(self.report()["판정"], "보완 필요")

    def test_chapters_option_must_be_positive_integer(self):
        self.write(manuscript(range(1, 3)))
        for bad in ("0", "-2", "x"):
            with self.subTest(bad=bad):
                result = self.run_cli("--chapters", bad)
                self.assertNotEqual(result.returncode, 0)
                self.assertNotIn("Traceback", result.stderr)
                self.assertTrue(result.stderr.strip())

    def test_build_out_written_only_when_valid_and_source_untouched(self):
        self.write(manuscript(range(1, 4)))
        original = self.source.read_bytes()
        self.assertEqual(self.run_cli(build_out=True).returncode, 0)
        self.assertEqual(self.build_out.read_bytes(), original)
        self.assertEqual(self.source.read_bytes(), original)

    def test_build_out_from_directory_joins_files_in_name_order(self):
        directory = self.root / "chapters"
        directory.mkdir()
        for n in (3, 1, 2):
            (directory / f"{n:02}.md").write_text(chapter(n), encoding="utf-8")
        result = self.run_cli(source=directory, build_out=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        expected = "\n\n".join(chapter(n) for n in (1, 2, 3))
        self.assertEqual(self.build_out.read_text(encoding="utf-8"), expected)

    def test_min_chars_is_accepted_and_ignored(self):
        self.write(manuscript(range(1, 3)))
        result = self.run_cli("--min-chars", "999999")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("ignored", self.report()["min_chars_option"])

    def test_errors_go_to_stderr_with_nonzero_exit(self):
        missing = self.run_cli(source=self.root / "없음.md", json_output=False)
        self.assertEqual(missing.returncode, 1)
        self.assertIn("error", missing.stderr.lower())
        self.assertNotIn("Traceback", missing.stderr)
        self.write(manuscript(range(1, 3)) + "```\n닫히지 않음\n")
        unclosed = self.run_cli(json_output=False)
        self.assertEqual(unclosed.returncode, 1)
        self.assertTrue(unclosed.stderr.strip())
        self.assertNotIn("Traceback", unclosed.stderr)

    def test_outputs_cannot_alias_source(self):
        self.write(manuscript(range(1, 3)))
        original = self.source.read_bytes()
        for flag in ("--json-output", "--build-out"):
            with self.subTest(flag=flag):
                result = subprocess.run([sys.executable, str(CLI), str(self.source), flag, str(self.source)],
                                        capture_output=True, text=True, encoding="utf-8", timeout=15)
                self.assertEqual(result.returncode, 1)
                self.assertIn("aliases source", result.stderr)
                self.assertEqual(self.source.read_bytes(), original)

    def test_json_and_build_out_must_differ(self):
        self.write(manuscript(range(1, 3)))
        shared = self.root / "same"
        result = subprocess.run([sys.executable, str(CLI), str(self.source), "--json-output", str(shared),
                                 "--build-out", str(shared)],
                                capture_output=True, text=True, encoding="utf-8", timeout=15)
        self.assertEqual(result.returncode, 1)
        self.assertFalse(shared.exists())

    def test_inspect_function_ignores_minimum_chars_and_has_no_course_text(self):
        result = check.inspect(manuscript(range(1, 3)), 10 ** 9, 2)
        self.assertEqual(result["structural_errors"], [])
        self.assertNotIn("CS329Z", CLI.read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
