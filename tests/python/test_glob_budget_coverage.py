#!/usr/bin/env python3
"""Coverage suite for templates/common/ez-bazel-first.glob_budget.py.

The seeded skill helper is the ratchet that keeps a Bazel-first repo naming what
its targets read: every `glob(` owes a `# glob-policy: <reason>` comment and the
total owes a `--max`. test_skill_helpers.py drives the annotated happy path, the
context window, and the budget refusal. What stayed unmeasured there is what this
file pins, and each test below goes red when its own rule is deleted:

- a glob is counted whether or not it matches anything, and `allow_empty = True`
  buys no exemption: an unannotated empty glob is still refused, because a glob
  that lands nothing is a declaration nobody can check. An annotated empty glob
  is legal, and still spends a unit of the budget.
- a BUILD file that holds no glob earns no per-file row: the report praises only
  what it counted.
- the budget figure is echoed in the text summary and in --json, so a reader can
  see what the run was measured against rather than guessing the default.
- an offender names the file and the line to look at, with the text that offended.
- `glob(` is a call, not a word: `myglob(` and `.glob(` are not Bazel globs.
- run as `__main__` the program leaves its exit code on the process, which is how
  a build invokes it and the only way the `sys.exit(main())` line is ever run.

Conventions are copied from tests/python/test_skill_helpers.py: import by path, a
scratch git tree per test, unittest, and a refusal rather than a skip when the
seeded payload is not in the tree.

Run: python3 -m unittest discover -s tests/python -p 'test_*_coverage.py'
"""

from __future__ import annotations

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
import unittest
from typing import Union, cast

REPO_ROOT = pathlib.Path(__file__).resolve().parents[2]
HELPERS = REPO_ROOT / "templates" / "common"
SUBJECT = "ez-bazel-first.glob_budget.py"

# The payload group //tests:py_coverage has to carry for the seeded helpers to
# arrive in the runfiles tree at all. An absent helper under `bazelisk test` is
# that missing data edge, not a broken program, so it fails there and names the
# label; skipping would bill nothing and still print ok.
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

JsonValue = Union["JsonDict", "JsonArray", str, int, float, bool, None]
JsonDict = dict[str, "JsonValue"]
JsonArray = list["JsonValue"]

HELPER_PATH = HELPERS / SUBJECT


def load_helper() -> types.ModuleType:
    """Import the ratchet by path, as the CLI that runs it would."""
    if not HELPER_PATH.is_file():
        message = ("%s is not in the tree; //tests:py_coverage needs data = [%s]"
                   % (SUBJECT, PAYLOAD_LABEL))
        if os.environ.get("TEST_TMPDIR"):
            raise RuntimeError(message)
        raise unittest.SkipTest(message)
    spec = importlib.util.spec_from_file_location("ez_glob_budget_under_test",
                                                  HELPER_PATH)
    if spec is None or spec.loader is None:
        raise RuntimeError("cannot load %s" % HELPER_PATH)
    module = importlib.util.module_from_spec(spec)
    sys.modules["ez_glob_budget_under_test"] = module
    spec.loader.exec_module(module)
    return module


def call_main(module: types.ModuleType, argv: list[str]) -> tuple[int, str, str]:
    """Run `main()` with argv and return (exit code, stdout, stderr)."""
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


def as_dict(value: JsonValue, label: str) -> JsonDict:
    if not isinstance(value, dict):
        raise AssertionError("%s is not a JSON object: %r" % (label, value))
    return value


def as_list(value: JsonValue, label: str) -> list[JsonValue]:
    if not isinstance(value, list):
        raise AssertionError("%s is not a JSON array: %r" % (label, value))
    return value


def as_int(value: JsonValue, label: str) -> int:
    if not isinstance(value, int):
        raise AssertionError("%s is not a number: %r" % (label, value))
    return int(value)


class ScratchRepo:
    """A throwaway git tree: the ratchet reads the index, not the working tree."""

    def __init__(self, tmp: tempfile.TemporaryDirectory[str], name: str) -> None:
        self.path = pathlib.Path(tmp.name) / name
        self.path.mkdir(parents=True, exist_ok=True)
        git(self.path, "init", "-q")

    def write(self, rel: str, body: str) -> pathlib.Path:
        target = self.path / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(body, encoding="utf-8")
        return target

    def stage(self, *rels: str) -> None:
        if rels:
            git(self.path, "add", "--", *rels)
        else:
            git(self.path, "add", "-A")


class GlobBudgetCoverageTest(unittest.TestCase):
    """Every rule the ratchet carries, measured by the suite that owns its floor."""

    module: types.ModuleType

    @classmethod
    def setUpClass(cls) -> None:
        cls.module = load_helper()

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="evo-t1-glob-budget-cov-")
        self.addCleanup(self._tmp.cleanup)

    def repo(self, name: str = "repo") -> ScratchRepo:
        return ScratchRepo(self._tmp, name)

    def run_on(self, repo: ScratchRepo, *flags: str) -> tuple[int, str, str]:
        return call_main(self.module, ["--root", str(repo.path), *flags])

    def json_on(self, repo: ScratchRepo, *flags: str) -> tuple[int, JsonDict, str]:
        code, out, err = self.run_on(repo, "--json", *flags)
        record = json.loads(out)
        if not isinstance(record, dict):
            raise AssertionError("--json did not print one object: %r" % (out,))
        return code, record, err

    # -- a glob that lands nothing is not a declaration ------------------

    def test_a_glob_that_matches_nothing_is_refused_even_when_it_says_so(self) -> None:
        # `allow_empty = True` is the Bazel spelling of "I meant to match nothing",
        # and it is no exemption here: an unexplained empty glob is exactly the
        # silent hole the ratchet exists to close, so it must still be refused.
        repo = self.repo("empty-unannotated")
        repo.write("BUILD.bazel", 'filegroup(\n    name = "payload",\n'
                                  '    srcs = glob([], allow_empty = True),\n)\n')
        repo.stage()
        code, out, err = self.run_on(repo)
        self.assertEqual(code, 1, out + err)
        self.assertIn("UNANNOTATED BUILD.bazel:3", out)
        self.assertIn("summary: 1 glob() in 1 BUILD files, budget any, "
                      "1 unannotated", out)
        self.assertNotIn("ok:", out)

    def test_an_intentional_empty_glob_is_legal_with_a_reason_and_still_costs(self) -> None:
        # The reason is what makes the empty glob legal, not the Bazel keyword. And
        # it still spends a unit of the budget: at --max 0 the same tree is refused.
        body = ('# glob-policy: config/ is seeded at deploy time, so it is empty today.\n'
                'filegroup(\n    name = "config",\n'
                '    srcs = glob(["config/*"], allow_empty = True),\n)\n')
        repo = self.repo("empty-annotated")
        repo.write("BUILD", body)
        repo.stage()
        code, out, err = self.run_on(repo, "--max", "1")
        self.assertEqual(code, 0, out + err)
        self.assertIn("summary: 1 glob() in 1 BUILD files, budget 1, "
                      "0 unannotated", out)

        over, out2, err2 = self.run_on(repo, "--max", "0")
        self.assertEqual(over, 1, out2 + err2)
        self.assertIn("error: 1 glob() exceeds the budget of 0", out2)

    # -- the report names only what it counted ---------------------------

    def test_a_build_file_that_holds_no_glob_earns_no_row(self) -> None:
        # An empty BUILD and an explicit-srcs filegroup are both tracked and both
        # clean; neither may show up in the per-file report, or the report would
        # praise files the ratchet never counted.
        repo = self.repo("no-globs")
        repo.write("BUILD", "")
        repo.write("app/BUILD.bazel", 'filegroup(\n    name = "srcs",\n'
                                      '    srcs = ["a.cc", "b.cc"],\n)\n')
        repo.write("defs.bzl", "")
        repo.write("notes.md", "The doc mentions glob() in prose.\n")
        repo.stage()
        code, out, err = self.run_on(repo, "--max", "0")
        self.assertEqual(code, 0, out + err)
        self.assertIn("summary: 0 glob() in 0 BUILD files, budget 0, "
                      "0 unannotated", out)
        # A counted file prints as `  {n:>3}  {path}`; no such row may exist here,
        # which is what keeps the report from praising files it never counted.
        rows = [line for line in out.splitlines()
                if re.match(r"^\s+\d+\s+\S+$", line)]
        self.assertEqual([], rows, out)

    # -- the budget figure is part of the report -------------------------

    def test_the_budget_figure_is_echoed_and_the_run_is_measured_against_it(self) -> None:
        body = ('# glob-policy: payload directory grows by design.\n'
                "srcs = glob(['*.cc'])\n"
                "hdrs = glob(['*.h'])\n")
        repo = self.repo("budget")
        repo.write("BUILD", body)
        repo.stage()

        at_limit, out, err = self.run_on(repo, "--max", "2")
        self.assertEqual(at_limit, 0, out + err)
        self.assertIn("  2  BUILD", out)
        self.assertIn("2 glob() in 1 BUILD files, budget 2", out)
        self.assertNotIn("error:", out)

        # One unit lower is the same tree refused, naming both figures.
        over, out2, err2 = self.run_on(repo, "--max", "1")
        self.assertEqual(over, 1, out2 + err2)
        self.assertIn("budget 1", out2)
        self.assertIn("error: 2 glob() exceeds the budget of 1", out2)

    def test_json_reports_the_budget_it_was_measured_against(self) -> None:
        repo = self.repo("json-budget")
        repo.write("BUILD", "# glob-policy: payload.\nsrcs = glob(['*.cc'])\n")
        repo.stage()
        code, record, err = self.json_on(repo, "--max", "7")
        self.assertEqual(code, 0, err)
        self.assertEqual(as_int(record["total"], "total"), 1)
        self.assertEqual(as_int(record["max"], "max"), 7)
        self.assertIs(record["budget_hit"], False)
        self.assertEqual(as_list(record["unannotated"], "unannotated"), [])
        self.assertEqual(as_int(as_dict(record["per_file"], "per_file")["BUILD"],
                                "per_file[BUILD]"), 1)

    # -- an offender names where to look ---------------------------------

    def test_an_offender_names_the_file_the_line_and_the_offending_text(self) -> None:
        # A violation a person cannot locate is a violation they cannot fix, so the
        # row has to carry `file:line` and the text, clipped to 90 columns.
        repo = self.repo("locate")
        long_glob = ("srcs = glob(['%s'])" % ("payload-directory-" * 12))
        repo.write("pkg/BUILD", "# a comment that is not a policy\n"
                                "a = 1\nb = 2\n%s\n" % long_glob)
        repo.stage()
        code, out, err = self.run_on(repo)
        self.assertEqual(code, 1, out + err)
        head = "UNANNOTATED pkg/BUILD:4  "
        row = [line for line in out.splitlines() if line.startswith(head)]
        self.assertEqual(len(row), 1, out)
        text = row[0][len(head):]
        self.assertEqual(text, long_glob.strip()[:90])
        self.assertGreater(len(long_glob.strip()), 90, "the fixture must be clip-able")
        self.assertEqual(len(text), 90, "the row is clipped to 90 columns")

    def test_a_tracked_build_file_that_cannot_be_read_names_the_file(self) -> None:
        # A dangling symlink sits in the index and is unreadable on disk: the run
        # has to say which file it could not read and leave a usage exit code, not
        # score a tree it never looked at.
        repo = self.repo("unreadable")
        os.symlink("nowhere", str(repo.path / "BUILD.bazel"))
        repo.stage("BUILD.bazel")
        code, out, err = self.run_on(repo)
        self.assertEqual(code, 2, out + err)
        self.assertIn("error: cannot read BUILD.bazel", err)

    # -- `glob(` is a call, not a word -----------------------------------

    def test_only_a_bazel_glob_call_is_counted(self) -> None:
        # The lookbehind is the rule: a helper named myglob(), or a method call
        # data.glob(), is not a Bazel glob and must not spend budget. `glob (` with
        # the space between is still the call, so it must.
        repo = self.repo("shape")
        repo.write("BUILD", "a = myglob(['x'])\n"
                            "b = data.glob(['y'])\n"
                            "c = glob (['z'])\n")
        repo.stage()
        code, out, err = self.run_on(repo)
        self.assertEqual(code, 1, out + err)
        self.assertIn("summary: 1 glob() in 1 BUILD files, budget any, "
                      "1 unannotated", out)
        self.assertIn("UNANNOTATED BUILD:3", out)

    def test_a_policy_comment_needs_a_reason_and_is_read_case_insensitively(self) -> None:
        # `# glob-policy:` with nothing after it excuses nothing, so the empty
        # reason has to stay a violation; the keyword itself is case-insensitive.
        repo = self.repo("policy-form")
        repo.write("ok/BUILD", "# GLOB-POLICY: payload grows by design.\n"
                               "srcs = glob(['*.cc'])\n")
        repo.write("bad/BUILD", "# glob-policy:\nsrcs = glob(['*.cc'])\n")
        repo.stage()
        code, out, err = self.run_on(repo)
        self.assertEqual(code, 1, out + err)
        self.assertIn("UNANNOTATED bad/BUILD:2", out)
        self.assertNotIn("UNANNOTATED ok/BUILD", out)

    # -- the exit code a build actually sees -----------------------------

    def test_run_as_a_program_it_leaves_its_exit_code_on_the_process(self) -> None:
        # The `if __name__ == "__main__"` wrapper is how a Bazel test and the skill
        # both invoke this file, and `sys.exit(main())` is the only thing standing
        # between a violation and a green build.
        repo = self.repo("main")
        repo.write("BUILD", "srcs = glob(['*.cc'])\n")
        repo.stage()

        def as_program(*flags: str) -> int:
            saved = sys.argv
            sys.argv = [str(HELPER_PATH), "--root", str(repo.path), *flags]
            try:
                with contextlib.redirect_stdout(io.StringIO()), \
                        contextlib.redirect_stderr(io.StringIO()):
                    runpy.run_path(str(HELPER_PATH), run_name="__main__")
            except SystemExit as exc:
                self.assertIsInstance(exc.code, int)
                status: int = cast(int, exc.code)
                return status
            finally:
                sys.argv = saved
            self.fail("the program returned instead of exiting")

        self.assertEqual(as_program(), 1)
        repo.write("BUILD", "# glob-policy: payload.\nsrcs = glob(['*.cc'])\n")
        repo.stage()
        self.assertEqual(as_program("--max", "1"), 0)


if __name__ == "__main__":
    unittest.main()
