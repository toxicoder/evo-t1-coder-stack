#!/usr/bin/env python3
"""Close the last coverage gap on the seeded strong-types baseline checker.

`templates/common/ez-strong-types.type_baseline.py` sits at 98.33% under
//tests:py_coverage: 82 statements, 38 branches, one missed line and one partial
branch, both of them the `if __name__ == "__main__"` wrapper. Every existing test
imports the program and calls `main()`, so nothing ever enters that guard, and the
same suite leans on the checker's escape ladder and its census without pinning
either. This module covers the program on its own and bills that wrapper by running
the file once as `__main__`.

Three things are pinned rather than merely exercised:

The shape of the census table. `LANGS` is read two ways at once -- `spec["ext"]` as a
suffix tuple and `spec["metrics"]` as the pattern mapping `measure()` calls `.items()`
on -- so an unannotated table leaves both kinds to mypy's join of them, and that join
has no `.items()` to call. The declared kinds are asserted, not just the runtime dict.

The escape ladder. `measure()` compiles one regex per metric except the ones whose
pattern starts with `__` -- the shell `missing_strict_header` sentinel, which is no
pattern at all and is counted by the per-file shell branch instead. The ratchet and
the census both step over `files`, and the census steps over `totals`. A fixture
that writes the sentinel token twice in a shell file, and a baseline that records a
smaller `files` and `broad_types` than the tree measures, turn removing any one of
those escapes red.

The census. The `== lang (N files)` header, the padded metric rows, and the single
`summary:` line are what a person reads before they wire `--fail-on-increase`, so
the row shape, the order, and the column the count lands in are asserted exactly.

Run: bazelisk test //tests:py_coverage
(or: python3 -m unittest discover -s tests/python -p 'test_type_baseline_coverage.py')
"""

from __future__ import annotations

import collections.abc
import contextlib
import importlib.util
import io
import json
import os
import pathlib
import re
import runpy
import subprocess
import sys
import tempfile
import types
import typing
import unittest

REPO_ROOT = pathlib.Path(__file__).resolve().parents[2]
HELPERS = REPO_ROOT / "templates" / "common"
SUBJECT = "ez-strong-types.type_baseline.py"

# The payload group //tests:py_coverage has to carry for the program to arrive in the
# runfiles tree at all.
PAYLOAD_LABEL = "//templates/common:payload"

# A git fixture must not read anyone's global config or guess an author.
GIT_ENV = {
    "GIT_CONFIG_GLOBAL": "/dev/null",
    "GIT_CONFIG_SYSTEM": "/dev/null",
    "GIT_AUTHOR_NAME": "evo-t1-fixture",
    "GIT_AUTHOR_EMAIL": "fixture@example.invalid",
    "GIT_COMMITTER_NAME": "evo-t1-fixture",
    "GIT_COMMITTER_EMAIL": "fixture@example.invalid",
}

# One census row: two leading spaces, the metric in a 24-column left-justified field,
# one separating space, then the count. The count therefore starts at column 27 for
# every metric of every language, which is what keeps the column skimmable.
ROW_RE = re.compile(r"^  ([a-z_]+) +(\d+)$")
COUNT_COLUMN = 27

# Every metric of the seeded tree earns a nonzero count, so a regex that stops
# matching shows up as a wrong census row rather than a row that was already zero.
# The `untyped_def` pattern is anchored with `^` and matched over the whole text, so
# the file has to open on the unannotated def for that metric to fire at all.
BROAD_PY = (
    "def untyped(a, b):\n"
    "    return cast(Any, a)\n"
    "\n"
    "def f(x: Any) -> Any:\n"
    "    return x  # type: ignore\n"
    "\n"
    "def takes_object(obj: object) -> int:\n"
    "    return len(obj)\n"
)

LOOSE_TS = (
    "const x: any = 1;\n"
    "let y: unknown;\n"
    "// @ts-ignore\n"
    "const z = obj!.value;\n"
)

WIDE_SH = (
    "#!/usr/bin/env bash\n"
    'eval "$1"\n'
    "echo $HOME\n"
    "cat $2\n"
)


def load_helper(filename: str, module_name: str) -> types.ModuleType:
    """Import one seeded helper by path, as the CLI that runs it would."""
    path = HELPERS / filename
    if not path.is_file():
        message = ("%s is not in the tree; //tests:py_coverage needs data = [%s]"
                   % (filename, PAYLOAD_LABEL))
        if os.environ.get("TEST_TMPDIR"):
            # A skip under `bazelisk test` would bill nothing and still print ok, which
            # is the gate that measures nothing; out of Bazel the tree may lack it.
            raise RuntimeError(message)
        raise unittest.SkipTest(message)
    spec = importlib.util.spec_from_file_location(module_name, path)
    if spec is None or spec.loader is None:
        raise RuntimeError("cannot load %s" % path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[module_name] = module
    spec.loader.exec_module(module)
    return module


def call_main(module: types.ModuleType, argv: list[str]) -> tuple[int, str, str]:
    """Run the helper's `main()` with argv, returning (exit code, stdout, stderr)."""
    saved = (sys.argv, sys.stdout, sys.stderr)
    out, err = io.StringIO(), io.StringIO()
    sys.argv = [module.__name__, *argv]
    try:
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            try:
                code = int(module.main())
            except SystemExit as exc:
                code = exc.code if isinstance(exc.code, int) else 1
    finally:
        sys.argv, sys.stdout, sys.stderr = saved
    return code, out.getvalue(), err.getvalue()


def git(repo: pathlib.Path, *args: str) -> subprocess.CompletedProcess[str]:
    """Run one git command inside a scratch tree with a pinned environment."""
    env = dict(os.environ)
    env.update(GIT_ENV)
    return subprocess.run(("git", *args), cwd=str(repo), capture_output=True,
                          text=True, check=True, env=env)


class ScratchRepo:
    """A throwaway git tree: the checker reads the index, so `stage()` shows it a file."""

    def __init__(self, tmp: tempfile.TemporaryDirectory[str], name: str) -> None:
        self.path = pathlib.Path(tmp.name) / name
        self.path.mkdir(parents=True, exist_ok=True)
        git(self.path, "init", "-q")

    def write(self, rel: str, body: str) -> None:
        target = self.path / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(body, encoding="utf-8")

    def stage(self, *rels: str) -> None:
        if rels:
            git(self.path, "add", "--", *rels)
        else:
            git(self.path, "add", "-A")

    def unlink(self, rel: str) -> None:
        (self.path / rel).unlink()


class TypeBaselineCoverageTest(unittest.TestCase):
    """The escape ladder, the census, and the `__main__` wrapper of the type baseline."""

    module: types.ModuleType
    helper_path: pathlib.Path

    @classmethod
    def setUpClass(cls) -> None:
        cls.helper_path = HELPERS / SUBJECT
        cls.module = load_helper(SUBJECT, "ez_type_baseline_coverage_subject")

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="evo-t1-type-baseline-")
        self.addCleanup(self._tmp.cleanup)

    # -- fixtures ------------------------------------------------------------------

    def repo(self, name: str = "repo") -> ScratchRepo:
        return ScratchRepo(self._tmp, name)

    def scratch(self, name: str) -> pathlib.Path:
        path = pathlib.Path(self._tmp.name) / name
        path.mkdir(parents=True, exist_ok=True)
        return path

    def seeded(self) -> ScratchRepo:
        """One file per language, each metric of each one nonzero."""
        repo = self.repo("seeded")
        repo.write("broad.py", BROAD_PY)
        repo.write("loose.ts", LOOSE_TS)
        repo.write("wide.sh", WIDE_SH)
        repo.stage()
        return repo

    def baseline(self, name: str, record: dict[str, dict[str, int]]) -> str:
        path = pathlib.Path(self._tmp.name) / name
        path.write_text(json.dumps(record), encoding="utf-8")
        return str(path)

    # -- assertions ----------------------------------------------------------------

    def section(self, out: str, lang: str) -> dict[str, int]:
        """One language's counts out of a `--json` run, which must be only JSON."""
        record: dict[str, object] = json.loads(out)
        if lang not in record:
            self.fail("%s missing from the report: %s" % (lang, out))
        section = record[lang]
        if not isinstance(section, dict):
            self.fail("%s is not an object in the report: %s" % (lang, out))
        # A counts map is what the report promises per language, so a value that is not
        # a number is a broken report rather than a shape this helper should tolerate.
        return {str(key): int(value) for key, value in section.items()}

    def census_rows(self, out: str, header: str) -> list[str]:
        """The indented rows printed under one `== lang (N files)` header."""
        lines = out.splitlines()
        self.assertIn(header, lines, out)
        rows: list[str] = []
        for line in lines[lines.index(header) + 1:]:
            if line.startswith("== ") or line.startswith("summary:"):
                break
            rows.append(line)
        return rows

    def assert_census(self, out: str, header: str,
                      expected: list[tuple[str, int]]) -> None:
        rows = self.census_rows(out, header)
        self.assertEqual(len(rows), len(expected), out)
        for row, (metric, value) in zip(rows, expected):
            match = ROW_RE.match(row)
            if match is None:
                self.fail("row %r is not two spaces, a metric, padding, a count" % row)
            self.assertEqual(match.group(1), metric, row)
            self.assertEqual(match.group(2), str(value), row)
            self.assertEqual(row.index(str(value)), COUNT_COLUMN,
                             "%s: the count is not in the 24-column field" % row)

    # -- the census a person reads --------------------------------------------------

    def test_the_census_prints_every_metric_padded_under_its_own_header(self) -> None:
        repo = self.seeded()
        code, out, err = call_main(self.module, ["--root", str(repo.path)])
        self.assertEqual(code, 0, out + err)
        # One header per language, in the order LANGS declares them, each naming the
        # file count the index reported.
        self.assertEqual(["== python (1 files)", "== typescript (1 files)",
                          "== shell (1 files)"],
                         [line for line in out.splitlines()
                          if line.startswith("== ")], out)
        self.assert_census(out, "== python (1 files)",
                           [("bare_cast", 1), ("explicit_any", 2), ("object_param", 1),
                            ("type_ignore", 1), ("untyped_def", 1)])
        self.assert_census(out, "== typescript (1 files)",
                           [("explicit_any", 1), ("non_null_assert", 1),
                            ("ts_ignore", 1), ("unknown_widening", 1)])
        self.assert_census(out, "== shell (1 files)",
                           [("eval", 1), ("missing_strict_header", 1),
                            ("unquoted_expansion", 1)])
        # The one line that answers "how broad is this tree", naming every language.
        self.assertIn("summary: 3 explicit broad types across python, typescript, shell",
                      out)
        self.assertEqual(1, len([line for line in out.splitlines()
                                 if line.startswith("summary:")]), out)

    def test_json_mode_prints_the_document_and_nothing_else(self) -> None:
        repo = self.seeded()
        code, out, err = call_main(self.module, ["--root", str(repo.path), "--json"])
        self.assertEqual(code, 0, out + err)
        self.assertEqual([], [line for line in out.splitlines()
                              if line.startswith(("== ", "summary:"))], out)
        self.assertEqual(["python", "shell", "totals", "typescript"],
                         sorted(json.loads(out)), out)
        self.assertEqual(3, self.section(out, "totals")["broad_types"])
        # The totals sum every language's explicit_any and nothing else.
        self.assertEqual(2, self.section(out, "python")["explicit_any"])
        self.assertNotIn("ok: no metric exceeds", out, "--json returns before the gate")

    def test_a_language_with_no_files_reports_zero_rather_than_vanishing(self) -> None:
        repo = self.repo("python-only")
        repo.write("only.py", "def f(a, b):\n    return a\n")
        repo.stage()
        code, out, err = call_main(self.module, ["--root", str(repo.path), "--json"])
        self.assertEqual(code, 0, out + err)
        for lang in ("typescript", "shell"):
            counts = self.section(out, lang)
            self.assertEqual(0, counts["files"], lang)
            self.assertEqual([0] * len([k for k in counts if k != "files"]),
                             [counts[k] for k in counts if k != "files"], lang)
        code, out, err = call_main(self.module, ["--root", str(repo.path)])
        self.assertEqual(code, 0, out + err)
        # A language with no files keeps its header and every one of its rows, printed
        # at zero, so the census always shows the whole grid a person is ratcheting.
        self.assert_census(out, "== typescript (0 files)",
                           [("explicit_any", 0), ("non_null_assert", 0),
                            ("ts_ignore", 0), ("unknown_widening", 0)])
        self.assert_census(out, "== shell (0 files)",
                           [("eval", 0), ("missing_strict_header", 0),
                            ("unquoted_expansion", 0)])
        self.assertIn("summary: 0 explicit broad types across python, typescript, shell",
                      out)

    # -- the escape ladder ---------------------------------------------------------

    # -- the shape of the census table ----------------------------------------------

    def test_the_census_table_declares_its_metrics_as_a_mapping(self) -> None:
        # `measure()` calls `spec["metrics"].items()`. The table shipped with no
        # annotation, so mypy joined the tuple-valued `ext` and the dict-valued
        # `metrics` of every entry into their one common base and read that call as
        # `"Collection[str]" has no attribute "items"` -- attr-defined at line 72,
        # the one error in this file that no annotation debt explained. The runtime
        # shape was always a mapping, so the missing declaration is what lied. Pin
        # the declaration rather than the dict, so the two cannot drift apart again.
        hints = typing.get_type_hints(self.module)
        if "LANGS" not in hints:
            self.fail("LANGS carries no annotation, so `spec` is only the join of the "
                      "value kinds and spec['metrics'].items() has no mapping behind it")
        fields = typing.get_type_hints(typing.get_args(hints["LANGS"])[1])
        self.assertEqual(sorted(fields), ["ext", "metrics"],
                         "the census entry declares exactly an extension list and a "
                         "metric set, which is what the two kinds are")
        kinds = {name: (typing.get_origin(kind) or kind)
                 for name, kind in fields.items()}
        for name in ("ext", "metrics"):
            if not isinstance(kinds[name], type):
                self.fail("LANGS declares %s as %r; a broad type there re-opens the "
                          "join mypy made of an unannotated table" % (name, kinds[name]))
        self.assertTrue(issubclass(kinds["metrics"], collections.abc.Mapping),
                        "spec['metrics'] must be declared a mapping: measure() calls "
                        ".items() on it and compiles one regex per entry")
        self.assertFalse(issubclass(kinds["ext"], collections.abc.Mapping),
                         "spec['ext'] must stay a non-mapping kind; two mapping fields "
                         "are what collapsed the entry back onto one broad type")
        # The declaration is only worth pinning against the table it describes.
        for lang, spec in self.module.LANGS.items():
            self.assertIsInstance(spec["ext"], tuple, lang)
            self.assertTrue(all(isinstance(ext, str) for ext in spec["ext"]), lang)
            self.assertIsInstance(spec["metrics"], dict, lang)
            self.assertTrue(all(isinstance(pattern, str)
                                for pattern in spec["metrics"].values()), lang)

    def test_the_sentinel_metric_escapes_regex_compilation_and_bills_per_file(self) -> None:
        # The rung itself: this metric is the one pattern `measure()` must not compile.
        self.assertEqual("__MISSING_STRICT__",
                         self.module.LANGS["shell"]["metrics"]["missing_strict_header"])
        strict = self.repo("sentinel-strict")
        strict.write("a.sh", "#!/usr/bin/env bash\nset -euo pipefail\n"
                             'echo "${1}"  # __MISSING_STRICT__\n'
                             "# __MISSING_STRICT__\n")
        strict.stage()
        code, out, err = call_main(self.module, ["--root", str(strict.path), "--json"])
        self.assertEqual(code, 0, out + err)
        # Credit for the header, and the sentinel token matched nowhere: compile that
        # literal and this becomes 2.
        self.assertEqual(0, self.section(out, "shell")["missing_strict_header"])
        loose = self.repo("sentinel-loose")
        loose.write("b.sh", "#!/usr/bin/env bash\neval \"$1\"\n"
                            "# __MISSING_STRICT__\n# __MISSING_STRICT__\n")
        loose.stage()
        code, out, err = call_main(self.module, ["--root", str(loose.path), "--json"])
        self.assertEqual(code, 0, out + err)
        # No header: the shell branch bills the file once, never once per token, so two
        # of them still read as 1 and not 2 (and not 3 with the literal matched too).
        self.assertEqual(1, self.section(out, "shell")["missing_strict_header"])

    def test_files_is_censused_and_ratcheted_nowhere(self) -> None:
        repo = self.seeded()
        code, out, err = call_main(self.module, ["--root", str(repo.path)])
        self.assertEqual(code, 0, out + err)
        # It is the file count, not a breadth metric: no row for it, and no totals block.
        self.assertNotIn("\n  files", out, out)
        self.assertNotIn("== totals", out, out)
        # `files` rides in the same dict as the metrics, so the ratchet has to step over
        # it too -- otherwise a tree that gains a file is refused for broadening types.
        baseline = self.baseline("files.json", {"python": {"files": 0},
                                                "typescript": {"files": 0},
                                                "shell": {"files": 0}})
        code, out, err = call_main(self.module, ["--root", str(repo.path),
                                                 "--fail-on-increase", baseline])
        self.assertEqual(code, 0, out + err)
        self.assertNotIn("REGRESSION", out)
        self.assertIn("ok: no metric exceeds the recorded baseline", out)

    def test_totals_is_a_row_the_ratchet_never_reads(self) -> None:
        repo = self.seeded()
        # `totals` is summed, not measured, so it is skipped by name in both reporting
        # loops. Drop that skip and this baseline refuses a tree that did not change.
        baseline = self.baseline("totals.json", {"totals": {"broad_types": 0}})
        code, out, err = call_main(self.module, ["--root", str(repo.path),
                                                 "--fail-on-increase", baseline])
        self.assertEqual(code, 0, out + err)
        self.assertNotIn("REGRESSION", out)
        self.assertNotIn("totals", out.split("summary:")[0], out)

    def test_the_strict_header_ladder_credits_both_spellings_and_nothing_less(self) -> None:
        credit = self.repo("credit")
        credit.write("a.sh", "#!/usr/bin/env bash\nset -euo pipefail\n" 'echo "${1}"\n')
        # The other accepted spelling: `set -e` with a pipefail-guarded pipe, both on
        # the line the checker scans.
        credit.write("b.sh", "#!/usr/bin/env bash\n"
                             "set -e; trap 'exit 1' ERR; run_checks | pipefail_report\n")
        credit.stage()
        code, out, err = call_main(self.module, ["--root", str(credit.path), "--json"])
        self.assertEqual(code, 0, out + err)
        self.assertEqual(0, self.section(out, "shell")["missing_strict_header"])
        blame = self.repo("blame")
        blame.write("c.sh", "#!/usr/bin/env bash\nset -e\n" 'echo "${1}"\n')
        blame.stage()
        code, out, err = call_main(self.module, ["--root", str(blame.path), "--json"])
        self.assertEqual(code, 0, out + err)
        # `set -e` alone is not strict here: the checker wants pipefail with it.
        self.assertEqual(1, self.section(out, "shell")["missing_strict_header"])

    def test_an_unquoted_expansion_is_billed_per_file_and_nothing_when_quoted(self) -> None:
        repo = self.repo("quoting")
        # `"$1"` is outside the pattern's name class and `"$H"` is a quoted expansion
        # closed by `"`: the lookahead turns both away, so this file bills nothing.
        repo.write("clean.sh", "#!/usr/bin/env bash\nset -euo pipefail\n"
                               'echo "$1"\necho "$H"\n')
        # Three bare expansions, which is what makes the other file loose.
        repo.write("loose.sh", "#!/usr/bin/env bash\nset -euo pipefail\n"
                               'echo "$1"\necho $HOME\ncat $INPUT\ngrep x $TARGET\n')
        repo.stage()
        code, out, err = call_main(self.module, ["--root", str(repo.path), "--json"])
        self.assertEqual(code, 0, out + err)
        shell = self.section(out, "shell")
        self.assertEqual(2, shell["files"])
        # One file has three unquoted expansions and the other none: the ratchet bills
        # the file that has any, which is 1 of 2 and not 3.
        self.assertEqual(1, shell["unquoted_expansion"])
        self.assertEqual(0, shell["eval"])
        self.assertEqual(0, shell["missing_strict_header"])

    def test_untyped_def_is_billed_once_and_only_where_the_anchor_can_reach(self) -> None:
        # The pattern is `^\s*...def...` matched over the whole text rather than per
        # line, so one file can never bill more than the def it opens with, and a def
        # that follows any other statement is invisible to the ratchet.
        head = self.repo("untyped-head")
        head.write("head.py", "def first(a, b):\n    return a\n"
                              "\n"
                              "def second(c, d):\n    return c\n")
        head.stage()
        code, out, err = call_main(self.module, ["--root", str(head.path), "--json"])
        self.assertEqual(code, 0, out + err)
        self.assertEqual(1, self.section(out, "python")["untyped_def"],
                         "two unannotated defs bill the one the anchor sees: %s" % out)
        tail = self.repo("untyped-tail")
        tail.write("tail.py", "import os\n"
                              "\n"
                              "def hidden(e, f):\n    return e\n")
        tail.stage()
        code, out, err = call_main(self.module, ["--root", str(tail.path), "--json"])
        self.assertEqual(code, 0, out + err)
        self.assertEqual(0, self.section(out, "python")["untyped_def"],
                         "an unannotated def below the head is not billed: %s" % out)

    # -- the ratchet and the refusals ----------------------------------------------

    def test_every_regression_is_named_and_counted(self) -> None:
        repo = self.seeded()
        baseline = self.baseline("bad.json", {
            "python": {"explicit_any": 1, "bare_cast": 0, "type_ignore": 9},
            "typescript": {"unknown_widening": 0},
        })
        code, out, err = call_main(self.module, ["--root", str(repo.path),
                                                 "--fail-on-increase", baseline])
        self.assertEqual(code, 1, out + err)
        self.assertIn("REGRESSION python.explicit_any: 2 > baseline 1", out)
        self.assertIn("REGRESSION python.bare_cast: 1 > baseline 0", out)
        self.assertIn("REGRESSION typescript.unknown_widening: 1 > baseline 0", out)
        self.assertEqual(3, len([line for line in out.splitlines()
                                 if line.startswith("REGRESSION")]), out)
        self.assertIn("error: 3 metric(s) regressed; strong types only moves forward", out)
        # A refusal never also prints the ok line, or the gate reads both ways.
        self.assertNotIn("ok: no metric exceeds", out)

    def test_a_baseline_that_names_nothing_the_tree_reports_ratchets_nothing(self) -> None:
        repo = self.seeded()
        # A metric that language has never had, and a language this tree has no files
        # for: both read as no recorded allowance and are skipped, not compared to zero.
        baseline = self.baseline("extra.json", {"python": {"made_up_metric": 0},
                                                "rust": {"explicit_any": 0}})
        code, out, err = call_main(self.module, ["--root", str(repo.path),
                                                 "--fail-on-increase", baseline])
        self.assertEqual(code, 0, out + err)
        self.assertNotIn("REGRESSION", out)
        self.assertIn("ok: no metric exceeds the recorded baseline", out)

    def test_a_baseline_exactly_at_the_measured_count_is_not_a_regression(self) -> None:
        repo = self.seeded()
        baseline = self.baseline("equal.json", {
            "python": {"explicit_any": 2, "untyped_def": 1},
            "shell": {"eval": 1, "missing_strict_header": 1, "unquoted_expansion": 1},
        })
        code, out, err = call_main(self.module, ["--root", str(repo.path),
                                                 "--fail-on-increase", baseline])
        self.assertEqual(code, 0, out + err)
        self.assertNotIn("REGRESSION", out)
        self.assertIn("ok: no metric exceeds the recorded baseline", out)

    def test_a_baseline_that_cannot_be_read_is_a_usage_error(self) -> None:
        repo = self.seeded()
        cases = {"absent": pathlib.Path(self._tmp.name) / "gone.json",
                 "directory": repo.path}
        for label, target in cases.items():
            with self.subTest(label=label):
                code, out, err = call_main(self.module,
                                           ["--root", str(repo.path),
                                            "--fail-on-increase", str(target)])
                self.assertEqual(code, 2, out + err)
                self.assertIn("error: cannot read baseline", err)
                self.assertIn(str(target), err)

    def test_a_tracked_file_that_cannot_be_read_is_dropped_not_fatal(self) -> None:
        repo = self.repo("unreadable")
        # In the index and unreadable on disk: the per-file loop answers OSError by
        # moving on, so the rest of the tree is still measured.
        os.symlink("nowhere", str(repo.path / "ghost.py"))
        repo.write("real.py", "def f(x: Any) -> Any:\n    return x\n")
        repo.stage()
        code, out, err = call_main(self.module, ["--root", str(repo.path), "--json"])
        self.assertEqual(code, 0, out + err)
        python = self.section(out, "python")
        self.assertEqual(2, python["files"], "the index names both files")
        self.assertEqual(2, python["explicit_any"], "only the readable one was opened")

    def test_a_tree_that_names_no_tracked_files_refuses_to_measure(self) -> None:
        plain = self.scratch("not-a-repo")
        plain.joinpath("a.py").write_text("def f(x: Any):\n    return x\n",
                                          encoding="utf-8")
        code, out, err = call_main(self.module, ["--root", str(plain)])
        self.assertEqual(code, 2, out + err)
        self.assertIn("error: git ls-files returned nothing; is this a git repo?", err)
        empty = self.repo("empty-index")
        code, out, err = call_main(self.module, ["--root", str(empty.path)])
        self.assertEqual(code, 2, out + err)
        self.assertIn("error: git ls-files returned nothing", err)
        # A gate over zero files must not print a census either.
        self.assertEqual("", out, out)

    # -- the wrapper no import can reach -------------------------------------------

    def call_as_script(self, argv: list[str]) -> tuple[int, str, str]:
        """Enter the module's `if __name__ == "__main__"` guard, which no import does."""
        saved = (sys.argv, sys.stdout, sys.stderr)
        out, err = io.StringIO(), io.StringIO()
        sys.argv = ["type_baseline.py", *argv]
        code = 0
        try:
            with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                try:
                    runpy.run_path(str(self.helper_path), run_name="__main__")
                except SystemExit as exc:  # sys.exit(main()) fires even on a clean run
                    code = exc.code if isinstance(exc.code, int) else 1
        finally:
            sys.argv, sys.stdout, sys.stderr = saved
        return code, out.getvalue(), err.getvalue()

    def test_the_module_leaves_the_shell_with_the_code_main_returns(self) -> None:
        repo = self.seeded()
        code, out, err = self.call_as_script(["--root", str(repo.path)])
        self.assertEqual(0, code, out + err)
        self.assertIn("summary: 3 explicit broad types across python, typescript, shell",
                      out)
        plain = self.scratch("not-a-repo-script")
        code, out, err = self.call_as_script(["--root", str(plain)])
        self.assertEqual(2, code, out + err)
        self.assertIn("error: git ls-files returned nothing", err)


if __name__ == "__main__":
    unittest.main()
