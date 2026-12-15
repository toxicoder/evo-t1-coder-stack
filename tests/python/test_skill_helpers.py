#!/usr/bin/env python3
"""Unit tests for the Python this stack ships under templates/common/.

The five seeded skill helpers (the micro-plan checker, the code indexer, the type
baseline, and the two Bazel-first checkers) are CLI programs. Until now the only
suite that ran them was Bats, which bills no statement and no branch to
//tests:py_coverage. Each class below loads one program with importlib and drives
its real `main()`, the way tests/python/test_owned_files_check.py loads its
subject, so their exit codes, summary lines, and refusal messages are both pinned
here and measured.

Both seams that once held that measurement out of the gate's printed report are
closed, and neither was a test decision: //tests:py_coverage carries
//templates/common:payload in its data, so the programs do arrive in the runfiles
tree under `bazelisk test`, and one that is absent fails here naming that label
rather than skipping past it (the same rule py_cov.sh applies to a missing suite
directory); and tests/coverage/py_cov.sh passes `--expect templates/common` to
py_report.py, so the five sit inside the denominator the floor is decided over.
That group carries its own floor, below the shipped 100%: py_cov.sh holds shipped
modules to ${EVO_PY_COV_MIN:-100} and the seeded helpers to 99, because
ez-micro-plan.plan_check.py sits at 99.5% with five of its statements and branches
no suite drives yet, so 100% there is a red gate rather than a covered file. Raise
the seeded floor once a suite drives those lines; never lower it.

One exception is stubbed: owned_files_check's `owned_paths` is replaced with a
fixed set, because the real one shells out to `bazelisk query //...`. Everything
below that seam -- the git index read, the bucketing, the ledger, the report -- is
the program's own code.

Run: bazelisk test //tests:py_coverage
(or: python3 -m unittest discover -s tests/python -p 'test_*.py' -t .)
"""

from __future__ import annotations

import contextlib
import importlib.util
import io
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import types
import unittest
from typing import Union

REPO_ROOT = pathlib.Path(__file__).resolve().parents[2]
HELPERS = REPO_ROOT / "templates" / "common"

# The payload group //tests:py_coverage has to carry for these files to arrive in
# the runfiles tree at all. An absent helper under `bazelisk test` is that missing
# data edge, not a broken program, so it fails there and names the label; out of
# Bazel the same tree may simply lack the payload, and that is a skip.
PAYLOAD_LABEL = "//templates/common:payload"

# A git fixture must not read anyone's global config or guess an author: the run is
# hermetic and needs no identity beyond these two names.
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


def load_helper(filename: str, module_name: str) -> types.ModuleType:
    """Import one seeded helper by path, as the CLI that runs it would."""
    path = HELPERS / filename
    if not path.is_file():
        message = "%s is not in the tree; //tests:py_coverage needs data = [%s]" % (
            filename,
            PAYLOAD_LABEL,
        )
        if os.environ.get("TEST_TMPDIR"):
            # py_cov.sh only sets TEST_TMPDIR under `bazelisk test`. A skip there
            # would bill nothing and still print ok, which is the gate that measures
            # nothing; out of Bazel the same tree may simply lack the payload.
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
    """Run a helper's `main()` with argv, returning (exit code, stdout, stderr).

    A helper exits two ways: `main()` returns the code, or a helper underneath it
    raises SystemExit, which is what the `if __name__ == "__main__"` wrapper hands
    to the process. Both are the program's exit code here, so neither escapes.
    """
    saved = (sys.argv, sys.stdout, sys.stderr)
    out, err = io.StringIO(), io.StringIO()
    sys.argv = [module.__name__, *argv]
    try:
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            try:
                code = int(module.main())
            except SystemExit as exc:  # owned_files_check.run() refuses a bad command
                # CPython turns a SystemExit that carries a message into status 1.
                code = exc.code if isinstance(exc.code, int) else 1
    finally:
        sys.argv, sys.stdout, sys.stderr = saved
    return code, out.getvalue(), err.getvalue()


def git(repo: pathlib.Path, *args: str) -> subprocess.CompletedProcess[str]:
    """Run one git command inside a scratch tree with a pinned environment."""
    env = dict(os.environ)
    env.update(GIT_ENV)
    return subprocess.run(
        ("git", *args),
        cwd=str(repo),
        capture_output=True,
        text=True,
        check=True,
        env=env,
    )


def error_lines(*texts: str) -> list[str]:
    """The `error:` lines a checker printed, which is what its exit code answers to."""
    return [
        line
        for text in texts
        for line in text.splitlines()
        if line.startswith("error:")
    ]


def load_json(text: str, label: str) -> JsonDict:
    """Parse one helper's --json output, insisting it is the whole output."""
    record, tail = load_json_prefix(text, label)
    if tail.strip():
        raise AssertionError("%s has prose after the JSON: %r" % (label, tail))
    return record


def load_json_prefix(text: str, label: str) -> tuple[JsonDict, str]:
    """Parse the one JSON document *text* starts with, and return it with the tail.

    `plan_check.py --ready --json` prints the record and then the dispatchable task
    ids, so the tail is part of that mode's contract, not noise to drop.
    """
    body = text.lstrip()
    parsed, end = json.JSONDecoder().raw_decode(body)
    if not isinstance(parsed, dict):
        raise AssertionError("%s is not a JSON object: %r" % (label, parsed))
    return parsed, body[end:]


def as_dict(value: JsonValue, label: str) -> JsonDict:
    if not isinstance(value, dict):
        raise AssertionError("%s is not a JSON object: %r" % (label, value))
    return value


def as_list(value: JsonValue, label: str) -> JsonArray:
    if not isinstance(value, list):
        raise AssertionError("%s is not a JSON array: %r" % (label, value))
    return value


def as_int(value: JsonValue, label: str) -> int:
    if not isinstance(value, int):
        raise AssertionError("%s is not a number: %r" % (label, value))
    return value


class ScratchRepo:
    """A throwaway git tree, so `git ls-files` has an index to report.

    The checkers read the index, not the working tree, so `stage()` is what makes a
    file visible to them; a commit is only needed by the code indexer, which keys the
    index off HEAD.
    """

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

    def commit(self) -> str:
        git(self.path, "commit", "-q", "--no-verify", "-m", "fixture")
        return git(self.path, "rev-parse", "HEAD").stdout.strip()

    def unlink(self, rel: str) -> None:
        (self.path / rel).unlink()


class HelperTestCase(unittest.TestCase):
    """One scratch tree per test, plus a scratch home for anything that writes."""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="evo-t1-skill-helper-")
        self.addCleanup(self._tmp.cleanup)
        self.home = pathlib.Path(self._tmp.name) / "home"
        self.home.mkdir()

    def scratch(self, name: str) -> pathlib.Path:
        path = pathlib.Path(self._tmp.name) / name
        path.mkdir(parents=True, exist_ok=True)
        return path

    def repo(self, name: str = "repo") -> ScratchRepo:
        return ScratchRepo(self._tmp, name)


class GlobBudgetTest(HelperTestCase):
    """templates/common/ez-bazel-first.glob_budget.py, the glob ratchet."""

    module: types.ModuleType

    @classmethod
    def setUpClass(cls) -> None:
        cls.module = load_helper("ez-bazel-first.glob_budget.py", "ez_glob_budget")

    def test_an_annotated_glob_inside_its_budget_passes(self) -> None:
        repo = self.repo()
        repo.write(
            "BUILD.bazel",
            'filegroup(\n    name = "payload",\n'
            "    # glob-policy: whole-tree payload by design.\n"
            '    srcs = glob(["**"], allow_empty = True),\n)\n',
        )
        repo.write(
            "defs.bzl",
            "# glob-policy: macros discover their own inputs.\n"
            'def _m():\n    return glob(["*.txt"])\n',
        )
        repo.write("notes.md", "This BUILD file talks about glob() in prose.\n")
        repo.stage()
        code, out, err = call_main(
            self.module, ["--root", str(repo.path), "--max", "2"]
        )
        self.assertEqual(code, 0, out + err)
        self.assertIn(
            "summary: 2 glob() in 2 BUILD files, budget 2, 0 unannotated", out
        )
        # notes.md carries the word glob() but is no BUILD file, and a .bzl counts.
        self.assertNotIn("notes.md", out)

    def test_a_glob_without_a_policy_line_is_refused(self) -> None:
        repo = self.repo()
        repo.write(
            "BUILD.bazel",
            'filegroup(\n    name = "x",\n    srcs = glob(["*.cc"]),\n)\n',
        )
        repo.stage()
        code, out, err = call_main(self.module, ["--root", str(repo.path)])
        self.assertEqual(code, 1, out + err)
        self.assertIn("UNANNOTATED BUILD.bazel:3", out)
        # An unannotated glob alone carries no `error:` line -- only the budget
        # prints one -- so the exit code and the UNANNOTATED row are the refusal.
        self.assertEqual([], error_lines(out, err))
        self.assertIn(
            "summary: 1 glob() in 1 BUILD files, budget any, 1 unannotated", out
        )

    def test_the_policy_may_sit_above_the_glob_but_not_far_above_it(self) -> None:
        repo = self.repo()
        # --context 3 is the default, and the window is the glob line plus that many
        # lines above it: two padding lines put the policy inside, four outside.
        repo.write(
            "a/BUILD",
            "# glob-policy: near enough to belong to the glob.\n"
            "a = 1\nb = 2\nsrcs = glob(['*.cc'])\n",
        )
        repo.write(
            "b/BUILD",
            "# glob-policy: too far above to belong.\n"
            "a = 1\nb = 2\nc = 3\nd = 4\nsrcs = glob(['*.cc'])\n",
        )
        repo.stage()
        code, out, err = call_main(self.module, ["--root", str(repo.path)])
        self.assertEqual(code, 1, out + err)
        self.assertIn("UNANNOTATED b/BUILD:6", out)
        self.assertNotIn("UNANNOTATED a/BUILD", out)
        widened, out2, _ = call_main(
            self.module, ["--root", str(repo.path), "--context", "6"]
        )
        self.assertEqual(widened, 0, out2)
        self.assertIn("0 unannotated", out2)

    def test_a_tree_that_busts_the_budget_is_refused(self) -> None:
        repo = self.repo()
        for name in ("a/BUILD", "b/BUILD"):
            repo.write(
                name,
                "# glob-policy: payload grows by design.\n"
                "srcs = glob(['*.cc'])\nmore = glob(['*.h'])\n",
            )
        repo.stage()
        code, out, err = call_main(
            self.module, ["--root", str(repo.path), "--max", "3"]
        )
        self.assertEqual(code, 1, out + err)
        self.assertIn("error: 4 glob() exceeds the budget of 3", out)
        self.assertIn(
            "summary: 4 glob() in 2 BUILD files, budget 3, 0 unannotated", out
        )

    def test_no_budget_means_report_only(self) -> None:
        repo = self.repo()
        repo.write(
            "BUILD",
            "# glob-policy: payload.\nsrcs = glob(['*.cc'])\nhdrs = glob(['*.h'])\n",
        )
        repo.stage()
        code, out, _ = call_main(self.module, ["--root", str(repo.path)])
        self.assertEqual(code, 0, out)
        self.assertIn("budget any", out)
        # The per-file row is `  {n:>3}  {path}`, so the count is right-aligned.
        self.assertIn("    2  BUILD", out)

    def test_json_carries_the_same_counts(self) -> None:
        repo = self.repo()
        repo.write("BUILD", "srcs = glob(['*.cc'])\n")
        repo.stage()
        code, out, err = call_main(
            self.module, ["--root", str(repo.path), "--max", "0", "--json"]
        )
        self.assertEqual(code, 1, out + err)
        record = load_json(out, "glob budget --json")
        self.assertEqual(as_int(record["total"], "total"), 1)
        self.assertEqual(as_int(record["max"], "max"), 0)
        self.assertIs(record["budget_hit"], True)
        self.assertEqual(
            as_int(as_dict(record["per_file"], "per_file")["BUILD"], "per_file[BUILD]"),
            1,
        )
        offenders = as_list(record["unannotated"], "unannotated")
        self.assertEqual(len(offenders), 1)
        self.assertEqual(as_dict(offenders[0], "offender")["file"], "BUILD")

    def test_a_directory_that_is_not_a_repo_measures_nothing(self) -> None:
        plain = self.scratch("not-a-repo")
        (plain / "BUILD").write_text("srcs = glob(['*.cc'])\n", encoding="utf-8")
        code, out, err = call_main(self.module, ["--root", str(plain)])
        self.assertEqual(code, 0, out + err)
        self.assertIn("summary: 0 glob() in 0 BUILD files", out)

    def test_a_tracked_file_that_cannot_be_read_is_a_usage_error(self) -> None:
        repo = self.repo()
        # A dangling symlink is in the index and unreadable on disk, which is the
        # OSError the per-file loop answers with exit 2.
        os.symlink("nowhere", str(repo.path / "BUILD"))
        repo.stage("BUILD")
        code, out, err = call_main(self.module, ["--root", str(repo.path)])
        self.assertEqual(code, 2, out + err)
        self.assertIn("error: cannot read BUILD", err)


class TypeBaselineTest(HelperTestCase):
    """templates/common/ez-strong-types.type_baseline.py, the broad-type ratchet."""

    module: types.ModuleType

    @classmethod
    def setUpClass(cls) -> None:
        cls.module = load_helper("ez-strong-types.type_baseline.py", "ez_type_baseline")

    def seeded(self) -> ScratchRepo:
        repo = self.repo("types")
        repo.write("broad.py", "def f(x: Any) -> Any:\n    return x  # type: ignore\n")
        repo.write("loose.ts", "const x: any = 1;\nlet y: unknown;\n")
        repo.write("wide.sh", '#!/usr/bin/env bash\neval "$1"\necho $HOME\n')
        repo.stage()
        return repo

    def test_the_baseline_counts_broad_types_per_language(self) -> None:
        repo = self.seeded()
        code, out, err = call_main(self.module, ["--root", str(repo.path), "--json"])
        self.assertEqual(code, 0, out + err)
        record = load_json(out, "type baseline --json")
        python = as_dict(record["python"], "python")
        self.assertEqual(as_int(python["explicit_any"], "python.explicit_any"), 2)
        self.assertEqual(as_int(python["type_ignore"], "python.type_ignore"), 1)
        self.assertEqual(as_int(python["files"], "python.files"), 1)
        typescript = as_dict(record["typescript"], "typescript")
        self.assertEqual(as_int(typescript["explicit_any"], "ts.explicit_any"), 1)
        self.assertEqual(as_int(typescript["unknown_widening"], "ts.unknown"), 1)
        shell = as_dict(record["shell"], "shell")
        self.assertEqual(as_int(shell["eval"], "shell.eval"), 1)
        # Counted per file, not per occurrence, or one echo would swamp the ratchet.
        self.assertEqual(as_int(shell["unquoted_expansion"], "shell.unquoted"), 1)
        self.assertEqual(as_int(shell["missing_strict_header"], "shell.strict"), 1)
        totals = as_dict(record["totals"], "totals")
        self.assertEqual(as_int(totals["broad_types"], "totals.broad_types"), 3)

    def test_the_summary_line_names_every_language(self) -> None:
        repo = self.seeded()
        code, out, err = call_main(self.module, ["--root", str(repo.path)])
        self.assertEqual(code, 0, out + err)
        self.assertIn("== python (1 files)", out)
        self.assertIn("== shell (1 files)", out)
        self.assertIn("summary: 3 explicit broad types", out)

    def test_a_strict_header_is_credit(self) -> None:
        repo = self.repo("strict")
        repo.write("safe.sh", '#!/usr/bin/env bash\nset -euo pipefail\necho "${1}"\n')
        repo.stage()
        code, out, err = call_main(self.module, ["--root", str(repo.path), "--json"])
        self.assertEqual(code, 0, out + err)
        shell = as_dict(load_json(out, "baseline")["shell"], "shell")
        self.assertEqual(as_int(shell["missing_strict_header"], "shell.strict"), 0)
        self.assertEqual(as_int(shell["unquoted_expansion"], "shell.unquoted"), 0)

    def test_fail_on_increase_flags_a_regression(self) -> None:
        repo = self.seeded()
        baseline = repo.path.parent / "baseline.json"
        baseline.write_text(
            json.dumps({"python": {"explicit_any": 1, "files": 1}}), encoding="utf-8"
        )
        code, out, err = call_main(
            self.module, ["--root", str(repo.path), "--fail-on-increase", str(baseline)]
        )
        self.assertEqual(code, 1, out + err)
        self.assertIn("REGRESSION python.explicit_any: 2 > baseline 1", out)
        self.assertIn("error: 1 metric(s) regressed", out)

    def test_fail_on_increase_passes_a_tree_that_only_improved(self) -> None:
        repo = self.seeded()
        baseline = repo.path.parent / "baseline.json"
        baseline.write_text(
            json.dumps(
                {"python": {"explicit_any": 9, "files": 1}, "shell": {"eval": 4}}
            ),
            encoding="utf-8",
        )
        code, out, err = call_main(
            self.module, ["--root", str(repo.path), "--fail-on-increase", str(baseline)]
        )
        self.assertEqual(code, 0, out + err)
        self.assertIn("ok: no metric exceeds the recorded baseline", out)
        self.assertNotIn("REGRESSION", out)

    def test_an_unreadable_baseline_is_a_usage_error(self) -> None:
        repo = self.seeded()
        code, out, err = call_main(
            self.module,
            [
                "--root",
                str(repo.path),
                "--fail-on-increase",
                str(repo.path.parent / "gone.json"),
            ],
        )
        self.assertEqual(code, 2, out + err)
        self.assertIn("error: cannot read baseline", err)

    def test_a_directory_that_is_not_a_repo_is_a_usage_error(self) -> None:
        plain = self.scratch("not-a-repo-types")
        code, out, err = call_main(self.module, ["--root", str(plain)])
        self.assertEqual(code, 2, out + err)
        self.assertIn("error: git ls-files returned nothing", err)

    def test_a_tracked_file_that_vanished_is_skipped(self) -> None:
        repo = self.seeded()
        repo.unlink("loose.ts")
        code, out, err = call_main(self.module, ["--root", str(repo.path), "--json"])
        self.assertEqual(code, 0, out + err)
        typescript = as_dict(load_json(out, "baseline")["typescript"], "typescript")
        # The index still names the file, so it is counted; nothing is read off disk.
        self.assertEqual(as_int(typescript["files"], "ts.files"), 1)
        self.assertEqual(as_int(typescript["explicit_any"], "ts.explicit_any"), 0)


class OwnedFilesCheckTest(HelperTestCase):
    """templates/common/ez-bazel-first.owned_files_check.py, the done gate."""

    module: types.ModuleType

    @classmethod
    def setUpClass(cls) -> None:
        cls.module = load_helper(
            "ez-bazel-first.owned_files_check.py", "ez_owned_files_check"
        )

    def test_label_to_path_maps_both_root_and_package_forms(self) -> None:
        cases = {
            "//pkg:file": "pkg/file",
            "//:README.md": "README.md",
            "@@//pkg:file": "pkg/file",
            "//a/b:c/d.txt": "a/b/c/d.txt",
        }
        for label, want in cases.items():
            self.assertEqual(self.module.label_to_path(label), want, label)
        # A label with no name yields the package directory, which is inert here: no
        # `git ls-files` row ever equals a directory, so it can never claim a file.
        self.assertEqual(self.module.label_to_path("//pkg:"), "pkg/")
        # A named external repo is not this checkout: stripping its repository name
        # would invent an owner for a path `git ls-files` can never report.
        for label in (
            "//pkg",
            "pkg:file",
            "pkg",
            "@@repo//pkg:file",
            "@rules_shell//shell:sh.bzl",
        ):
            self.assertIsNone(self.module.label_to_path(label), label)

    def test_the_bazel_control_plane_is_exempt_and_nothing_else_is(self) -> None:
        for path in (
            ".bazelrc",
            ".bazelversion",
            "MODULE.bazel",
            "REPO.bazel",
            "BUILD",
            "scripts/BUILD.bazel",
            "ide/stack.bazelproject",
            "WORKSPACE.bazelignore",
        ):
            self.assertTrue(self.module.is_control_plane(path), path)
        for path in ("README.md", "litellm/config.yaml", "docs/BUILDING.md"):
            self.assertFalse(self.module.is_control_plane(path), path)

    def test_the_ledger_format_splits_pattern_from_reason(self) -> None:
        ledger = self.scratch("ledger") / "bazel-unowned.txt"
        ledger.write_text(
            "# a comment\n"
            "\n"
            "Makefile\tshim that forwards to //:targets\n"
            "docs/notes.md  prose reason\n"
            ".vscode/*\teditor convenience\n"
            ".vscode/tasks.json single space stays in the pattern\n",
            encoding="utf-8",
        )
        entries = self.module.read_ledger(str(ledger))
        patterns = [pattern for _, pattern, _ in entries]
        self.assertEqual(
            patterns,
            [
                "Makefile",
                "docs/notes.md",
                ".vscode/*",
                ".vscode/tasks.json single space stays in the pattern",
            ],
        )
        self.assertEqual(entries[0][2], "shim that forwards to //:targets")
        self.assertEqual(entries[1][2], "prose reason")
        self.assertEqual(entries[3][2], "", "one space is not a separator")
        self.assertTrue(entries[2][0].match(".vscode/tasks.json"))
        self.assertIsNone(entries[2][0].match("Makefile"))

    def test_a_missing_ledger_is_empty_not_fatal(self) -> None:
        self.assertEqual(self.module.read_ledger(str(self.home / "nope.txt")), [])

    def test_bazelignore_dirs_are_collected_and_comments_dropped(self) -> None:
        repo = self.repo("ignored")
        repo.write(".bazelignore", "# parked\nproxy/certs/\n\n  bazel-out/  # built\n")
        self.assertEqual(
            self.module.bazel_ignored_dirs(str(repo.path)), {"proxy/certs", "bazel-out"}
        )
        self.assertEqual(self.module.bazel_ignored_dirs(str(self.home)), set())

    def test_run_returns_stdout_and_refuses_a_failing_command(self) -> None:
        self.assertEqual(self.module.run(["true"], str(self.home)), "")
        self.assertEqual(self.module.run(["printf", "hi"], str(self.home)), "hi")
        with self.assertRaises(SystemExit) as caught:
            self.module.run(["false"], str(self.home))
        self.assertEqual(caught.exception.code, 2)

    def seeded(self, owned: set[str]) -> ScratchRepo:
        """A tree whose only non-git dependency is the Bazel query, so it is stubbed."""
        repo = self.repo("owned")
        repo.write("README.md", "# fixture\n")
        repo.write("scripts/run.sh", "#!/usr/bin/env bash\necho hi\n")
        repo.write(".bazelrc", "build --keep_going\n")
        repo.write(".bazelignore", "proxy/certs\n")
        repo.write("proxy/certs/stack.crt", "not a real cert\n")
        repo.write("Makefile", "test:\n\t@:\n")
        repo.write(
            "bazel-unowned.txt",
            "Makefile\tshim that forwards to //:targets\n"
            "no-reason.md\t\n"
            "gone.txt\tdeleted with its target\n",
        )
        repo.write("no-reason.md", "ledger entry without a reason\n")
        repo.write("orphan.txt", "nobody owns this\n")
        repo.stage()
        original = self.module.owned_paths
        setattr(self.module, "owned_paths", lambda root: set(owned))
        self.addCleanup(setattr, self.module, "owned_paths", original)
        return repo

    def test_every_tracked_file_lands_in_exactly_one_bucket(self) -> None:
        repo = self.seeded({"scripts/run.sh"})
        code, out, err = call_main(self.module, ["--root", str(repo.path)])
        self.assertEqual(code, 1, out + err)
        self.assertIn(
            "UNOWNED orphan.txt  (no target owns it and no ledger entry covers it)", out
        )
        self.assertIn("UNOWNED no-reason.md  (ledger entry carries no reason)", out)
        # The ledger file is tracked and names nothing, so it owes a reason too.
        self.assertIn("UNOWNED bazel-unowned.txt  (no target owns it", out)
        # 9 tracked = 1 target-owned + 3 control-plane (.bazelrc, .bazelignore, and
        # the .bazelignore'd proxy/certs/stack.crt) + 1 ledger-excluded + 4 unowned.
        self.assertIn(
            "summary: 9 tracked | 1 target-owned | 3 control-plane | "
            "1 ledger-excluded (reasoned) | 4 unowned | 1 stale ledger entries",
            out,
        )

    def test_a_tree_where_everything_is_owned_checks_clean(self) -> None:
        repo = self.seeded(
            {
                "README.md",
                "scripts/run.sh",
                "no-reason.md",
                "orphan.txt",
                "bazel-unowned.txt",
            }
        )
        code, out, err = call_main(self.module, ["--root", str(repo.path)])
        self.assertEqual(code, 0, out + err)
        self.assertNotIn("UNOWNED", out)
        self.assertIn(
            "summary: 9 tracked | 5 target-owned | 3 control-plane | "
            "1 ledger-excluded (reasoned) | 0 unowned",
            out,
        )

    def test_strict_ledger_refuses_an_entry_that_matches_nothing(self) -> None:
        repo = self.seeded(
            {"README.md", "scripts/run.sh", "no-reason.md", "orphan.txt"}
        )
        code, out, err = call_main(
            self.module, ["--root", str(repo.path), "--strict-ledger"]
        )
        self.assertEqual(code, 1, out + err)
        self.assertIn("UNOWNED gone.txt  (ledger entry matches nothing (stale))", out)
        # A file a target claimed never reaches the ledger loop, so its entry counts
        # as matching nothing: the ledger has to retire with the target that owned it.
        self.assertIn(
            "UNOWNED no-reason.md  (ledger entry matches nothing (stale))", out
        )

    def test_json_reports_the_same_buckets(self) -> None:
        repo = self.seeded({"scripts/run.sh"})
        code, out, err = call_main(
            self.module,
            ["--root", str(repo.path), "--json", "--ledger", "bazel-unowned.txt"],
        )
        self.assertEqual(code, 1, out + err)
        record = load_json(out, "owned files --json")
        self.assertEqual(as_int(record["tracked"], "tracked"), 9)
        self.assertEqual(as_int(record["control_plane"], "control_plane"), 3)
        self.assertEqual(as_int(record["excluded"], "excluded"), 1)
        self.assertEqual(as_list(record["stale_ledger"], "stale_ledger"), ["gone.txt"])
        unowned = as_list(record["unowned"], "unowned")
        self.assertEqual(
            sorted(as_dict(row, "row")["path"] for row in unowned),
            ["README.md", "bazel-unowned.txt", "no-reason.md", "orphan.txt"],
        )

    def test_a_directory_that_is_not_a_repo_refuses_to_measure(self) -> None:
        plain = self.scratch("not-a-repo-owned")
        code, out, err = call_main(self.module, ["--root", str(plain)])
        # `run()` answers a failing git by raising SystemExit, which is the exit code
        # the CLI actually leaves behind, not a `return 2` from main().
        self.assertEqual(code, 2, out + err)
        self.assertIn("not a git repository", err)

    def test_an_empty_index_is_a_usage_error(self) -> None:
        empty = self.repo("empty-index")
        code, out, err = call_main(self.module, ["--root", str(empty.path)])
        # git succeeds and names nothing: a gate over zero files must not print ok.
        self.assertEqual(code, 2, out + err)
        self.assertIn("error: git ls-files returned nothing", err)


VALID_PLAN = """# Micro-plan: fixture-lane

<!-- ez-micro-plan v1 -->

## Goal
Add the fixture lane to the search helper and cover it.
- A1: the resolver answers -- check: `grep -q resolve_lane scripts/lib/fixture.sh`

## Dispatch
- lane: agent-swarm
- slots: 2
- cap source: [subagents] max_concurrent in ~/.grok/config.toml
- review: T03, T90, T91
- parent keeps: tests/BUILD.bazel

## Lanes
| lane | owns | role | brief | notes |
|---|---|---|---|---|
| src | scripts/lib/fixture.sh | general-purpose | ctx/L1-src.md | writer lane |
| map | - | explore | ctx/L1-map.md | skeptic lane |

## Tasks

### T01 -- add the resolver to scripts/lib/fixture.sh
- lane: src
- role: general-purpose
- owns: scripts/lib/fixture.sh
- reads: L0, L1-src
- needs: none
- calls: 8
- done: `grep -q resolve_lane scripts/lib/fixture.sh`
- report: results/T01.md

### T02 -- add the lane reader to scripts/lib/fixture-lane.sh
- lane: src
- role: general-purpose
- owns: scripts/lib/fixture-lane.sh
- reads: L0, L1-src
- needs: none
- calls: 8
- done: `grep -q read_lane scripts/lib/fixture-lane.sh`
- report: results/T02.md

### T03 -- independently review the whole change
- lane: map
- role: explore
- owns: -
- reads: L0, L1-map
- needs: T01, T02
- calls: 6
- done: results/T03.md quotes each producer's own done command and its result
- report: results/T03.md

### T90 -- proof angle, re-runs each producer's done check
- lane: map
- role: explore
- owns: -
- reads: L0, L1-map
- needs: T01, T02
- calls: 6
- done: results/T90.md quotes each producer's own done command and its result
- report: results/T90.md

### T91 -- adversary angle, breaks the change
- lane: map
- role: explore
- owns: -
- reads: L0, L1-map
- needs: T01, T02
- calls: 6
- done: results/T91.md names the edge state the change leaves broken
- report: results/T91.md

## Ledger
| task | state | wave | slot | result | verified |
|---|---|---|---|---|---|
| T01 | ready | - | - | - | no |
| T02 | ready | - | - | - | no |
| T03 | ready | - | - | - | no |
| T90 | ready | - | - | - | no |
| T91 | ready | - | - | - | no |

## Not doing
- no change to the LiteLLM config and no new model deployment
"""


class PlanCheckTest(HelperTestCase):
    """templates/common/ez-micro-plan.plan_check.py, the pre-dispatch gate."""

    module: types.ModuleType

    @classmethod
    def setUpClass(cls) -> None:
        cls.module = load_helper("ez-micro-plan.plan_check.py", "ez_plan_check")

    def setUp(self) -> None:
        super().setUp()
        self.plan_dir = self.scratch(".grok/plans/fixture-lane")
        (self.plan_dir / "ctx").mkdir()
        (self.plan_dir / "results").mkdir()
        for name, body in (
            ("L0.md", "# contract\n"),
            ("L1-src.md", "# src lane\n"),
            ("L1-map.md", "# map lane\n"),
        ):
            (self.plan_dir / "ctx" / name).write_text(body, encoding="utf-8")
        # A path no fixture writes, so the checker falls back to its shipped default
        # instead of opening this machine's own ~/.grok/config.toml.
        self.grok_config = str(self.scratch("no-profile") / "config.toml")

    def plan(self, body: str = VALID_PLAN) -> str:
        path = self.plan_dir / "plan.md"
        path.write_text(body, encoding="utf-8")
        return str(path)

    def check(self, plan: str, *flags: str) -> tuple[int, str, str]:
        return call_main(self.module, [plan, "--config", self.grok_config, *flags])

    def check_at(self, plan: str, config: str, *flags: str) -> tuple[int, str, str]:
        """The same run against one profile written by the test that asks."""
        return call_main(self.module, [plan, "--config", config, *flags])

    def profile(self, name: str, body: str) -> str:
        """One rendered-profile fixture, by the path the checker will be told to read."""
        path = self.scratch("profiles") / name
        path.write_text(body, encoding="utf-8")
        return str(path)

    def set_spawns(self, body: str, role: str, count: int) -> str:
        """Put `spawns: <count>` on every task block that names `role`."""
        return body.replace(f"- role: {role}\n", f"- role: {role}\n- spawns: {count}\n")

    def land(self, body: str, *task_ids: str) -> str:
        """Move Ledger rows to `done`, which is how a test moves a wave along."""
        return self.set_states(body, **{task_id: "done" for task_id in task_ids})

    def set_states(self, body: str, **states: str) -> str:
        """Set one Ledger state per task id, which is how a test puts work in flight."""
        for task_id, state in states.items():
            body = body.replace(f"| {task_id} | ready |", f"| {task_id} | {state} |")
        return body

    def test_a_valid_plan_checks_clean(self) -> None:
        code, out, err = self.check(self.plan(), "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn(
            "summary: 5 tasks | 2 lanes | 2 slots | wave width 2 | "
            "0 errors, 0 warnings",
            out,
        )

    def test_a_one_angle_review_panel_is_refused(self) -> None:
        # The panel is the point here: this is the clean plan with two of its three
        # skeptics taken out of `review:`.
        panel = "- review: T03, T90, T91\n"
        narrow = VALID_PLAN.replace(panel, "- review: T03\n")
        code, out, err = self.check(self.plan(narrow))
        self.assertEqual(code, 1, out + err)
        self.assertIn("Dispatch `review:` names 1 angle (T03)", out)
        self.assertIn("a panel is 3 angles", out)
        # Listing one skeptic three times is still one opinion to read the change.
        dupes = VALID_PLAN.replace(panel, "- review: T03, T03, T03\n")
        code, out, err = self.check(self.plan(dupes))
        self.assertEqual(code, 1, out + err)
        self.assertIn("names 1 angle (T03); a panel is 3 angles", out)

    def test_a_wrapped_review_key_still_fires_the_panel_floor(self) -> None:
        # A key that drops out of the parse reads as no panel at all, which is the one
        # outcome the mandatory review phase cannot be allowed to produce quietly.
        panel = "- review: T03, T90, T91\n"
        for spelling in (
            "- `review`: T03\n",
            '- "review": T03\n',
            "- **Review**: T03\n",
            "- REVIEW: T03\n",
        ):
            with self.subTest(spelling=spelling):
                code, out, err = self.check(
                    self.plan(VALID_PLAN.replace(panel, spelling))
                )
                self.assertEqual(code, 1, out + err)
                self.assertIn("names 1 angle (T03)", out)
        # The same key wrapped the same way, with all three angles named, is still a
        # panel: the plan checks clean rather than losing its skeptics to the parse.
        wrapped = VALID_PLAN.replace(panel, "- `Review`: T03, T90, T91\n")
        code, out, err = self.check(self.plan(wrapped), "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)

    def test_a_prose_bullet_in_dispatch_is_never_read_as_a_key(self) -> None:
        # The word bound is what keeps a sentence typed under Dispatch out of the key
        # set, so a plan can explain a decision there without the checker mistaking the
        # bullet for a dispatch field it has to price.
        body = VALID_PLAN.replace(
            "- parent keeps: tests/BUILD.bazel\n",
            "- parent keeps: tests/BUILD.bazel\n"
            "- The fleet rides the swarm lane because every writer is unpinned: "
            "see the run\n",
        )
        code, out, err = self.check(self.plan(body), "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)

    def test_the_mandatory_panel_takes_no_seat_in_the_opening_wave(self) -> None:
        # Three skeptics that need every producer cannot be dispatched before wave 1
        # lands, so counting them against the opening width refuses a split that is
        # already as wide as the session can send. Slots sit above the producer count
        # here on purpose: that is the shape the panel used to be punished for.
        body = VALID_PLAN.replace("- slots: 2\n", "- slots: 5\n")
        code, out, err = self.check(self.plan(body), "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertNotIn("wave 1 is", out)

        # The producers are still counted. Hiding one behind the other is the same
        # narrow wave as ever, which is what keeps this from being a waiver.
        narrow = body.replace(
            "- owns: scripts/lib/fixture-lane.sh\n- reads: L0, L1-src\n- needs: none\n",
            "- owns: scripts/lib/fixture-lane.sh\n- reads: L0, L1-src\n- needs: T01\n",
        )
        code, out, err = self.check(self.plan(narrow), "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("wave 1 is 1 tasks wide against 5 slots", out)

    def test_ready_prints_only_the_dispatchable_ids(self) -> None:
        code, out, err = self.check(self.plan(), "--ready")
        self.assertEqual(code, 0, out + err)
        self.assertIn("T01", out)
        self.assertIn("T02", out)
        self.assertNotIn("T03\n", out, "the reviewer still needs T01 and T02")
        landed = VALID_PLAN.replace("| T01 | ready |", "| T01 | done |").replace(
            "| T02 | ready |", "| T02 | done |"
        )
        code, out, err = self.check(self.plan(landed), "--ready")
        self.assertEqual(code, 0, out + err)
        self.assertIn("T03", out)
        self.assertNotIn("T01\n", out)

    def test_json_carries_the_wave_and_its_stream_cost(self) -> None:
        code, out, err = self.check(self.plan(), "--ready", "--json")
        self.assertEqual(code, 0, out + err)
        record, tail = load_json_prefix(out, "plan --json")
        self.assertEqual(as_int(record["tasks"], "tasks"), 5)
        self.assertEqual(as_int(record["lanes"], "lanes"), 2)
        self.assertEqual(as_int(record["slots"], "slots"), 2)
        self.assertEqual(record["slots_source"], "plan")
        # The three skeptics still need T01 and T02, so two tasks dispatch.
        self.assertEqual(as_int(record["ready_count"], "ready_count"), 2)
        self.assertEqual(as_int(record["wave"], "wave"), 2)
        self.assertEqual(as_int(record["cost"], "cost"), 2)
        self.assertEqual(as_int(record["fleet"], "fleet"), 24)
        self.assertEqual(as_list(record["errors"], "errors"), [])
        # --ready --json prints the record and then the ids it would dispatch.
        self.assertEqual(tail.split(), ["T01", "T02"])

    def test_a_document_without_the_marker_is_not_a_plan(self) -> None:
        code, out, err = self.check(
            self.plan(VALID_PLAN.replace("<!-- ez-micro-plan v1 -->\n", ""))
        )
        self.assertEqual(code, 1, out + err)
        self.assertIn("no `ez-micro-plan v1` marker; this is not a micro-plan", out)

    def test_a_missing_section_is_refused(self) -> None:
        body = "\n".join(
            line
            for line in VALID_PLAN.splitlines()
            if not line.startswith("## Lanes")
            and not line.startswith("| src |")
            and not line.startswith("| map |")
        )
        code, out, err = self.check(self.plan(body + "\n"))
        self.assertEqual(code, 1, out + err)
        self.assertIn("missing `## Lanes` section", out)

    def test_a_plan_that_is_not_text_is_a_violation_not_a_crash(self) -> None:
        path = pathlib.Path(self.plan())
        path.write_bytes(b"\xff\xfe\x00\x00 not a plan")
        code, out, err = self.check(str(path))
        self.assertEqual(code, 1, out + err)
        self.assertIn("is not valid UTF-8 text", err)

    def test_a_missing_plan_is_a_usage_error(self) -> None:
        code, out, err = self.check(str(self.plan_dir / "gone.md"))
        self.assertEqual(code, 2, out + err)
        self.assertIn("no plan at", err)

    def test_two_ready_tasks_that_share_a_file_collide(self) -> None:
        collided = VALID_PLAN.replace(
            "- owns: scripts/lib/fixture-lane.sh", "- owns: scripts/lib/fixture.sh"
        )
        code, out, err = self.check(self.plan(collided), "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertTrue(error_lines(out, err), out + err)
        self.assertIn("T02", out)

    def test_a_read_only_task_that_owns_a_file_is_refused(self) -> None:
        broken = VALID_PLAN.replace("- owns: -\n", "- owns: docs/notes.md\n")
        code, out, err = self.check(self.plan(broken))
        self.assertEqual(code, 1, out + err)
        self.assertIn("T03 is explore but owns docs/notes.md", out)

    def test_a_task_that_overruns_its_call_budget_is_refused(self) -> None:
        broken = VALID_PLAN.replace("- calls: 8\n", "- calls: 30\n", 1)
        code, out, err = self.check(self.plan(broken))
        self.assertEqual(code, 1, out + err)
        self.assertIn("budgets 30 calls; split it", out)

    def test_an_opening_wave_narrower_than_the_slots_is_refused(self) -> None:
        # A wave is only narrow against work it could have sent, so T02 waits on T01:
        # two producers exist and the opening wave can be one task deep at four slots.
        broken = VALID_PLAN.replace("- slots: 2\n", "- slots: 4\n")
        broken = broken.replace(
            "- owns: scripts/lib/fixture-lane.sh\n- reads: L0, L1-src\n- needs: none\n",
            "- owns: scripts/lib/fixture-lane.sh\n- reads: L0, L1-src\n- needs: T01\n",
        )
        code, out, err = self.check(self.plan(broken))
        self.assertEqual(code, 1, out + err)
        self.assertIn("wave 1 is 1 tasks wide against 4 slots", out)

    def test_a_task_that_needs_a_unknown_id_is_refused(self) -> None:
        broken = VALID_PLAN.replace("- needs: T01, T02\n", "- needs: T01, T99\n")
        code, out, err = self.check(self.plan(broken))
        self.assertEqual(code, 1, out + err)
        self.assertIn("T99", out)

    def test_a_missing_context_brief_is_refused(self) -> None:
        (self.plan_dir / "ctx" / "L1-map.md").unlink()
        code, out, err = self.check(self.plan())
        self.assertEqual(code, 1, out + err)
        self.assertIn("lane map names brief ctx/L1-map.md, which is missing", out)

    def test_no_files_skips_the_disk_check(self) -> None:
        (self.plan_dir / "ctx" / "L1-map.md").unlink()
        code, out, err = self.check(self.plan(), "--no-files")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)

    def test_strict_turns_a_warning_into_a_failure(self) -> None:
        broken = VALID_PLAN.replace("- parent keeps: tests/BUILD.bazel\n", "")
        code, out, err = self.check(self.plan(broken))
        self.assertEqual(code, 0, out + err)
        self.assertIn("warning: Dispatch lists no `parent keeps:`", out)
        # A clean plan carries no warning, so this is the only one --strict promotes.
        self.assertIn("0 errors, 1 warnings", out)
        code, out, err = self.check(self.plan(broken), "--strict")
        self.assertEqual(code, 1, out + err)

    def test_a_tree_over_the_fleet_is_refused_before_it_over_admits(self) -> None:
        # The `cost:` line has always summed the wave and the streams the Ledger says
        # `running` still holds, and nothing ever compared that sum to `fleet:`. A plan
        # whose running rows plus its wave passed the ceiling certified `0 errors, 0
        # warnings` and printed every id anyway -- and the boxes refuse an over-admitted
        # stream rather than queue it, so the run the checker just certified is a run
        # with children that die at spawn.
        in_flight = self.set_states(
            VALID_PLAN, T03="running", T90="running", T91="running"
        )
        in_flight = in_flight.replace(
            "- lane: agent-swarm\n", "- lane: agent-swarm\n- fleet: 7\n"
        )
        in_flight = self.set_spawns(in_flight, "explore", 1)
        code, out, err = self.check(self.plan(in_flight), "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("cost: 8 streams of 7", err)
        self.assertIn(
            "the wave plus the work already running holds 8 streams; the fleet holds 7",
            out,
        )
        # The same plan one stream wider is the fleet used up, not a wave refused: three
        # running rows at two streams apiece beside a two-task wave is 8 of 8.
        code, out, err = self.check(
            self.plan(in_flight.replace("- fleet: 7\n", "- fleet: 8\n")), "--ready"
        )
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)

    def test_a_panel_whose_fan_out_passes_the_fleet_is_refused(self) -> None:
        # Priced one task at a time, three skeptics at `spawns: 14` are three clean
        # tasks, each of which fits the fleet by itself. The rulebook dispatches the
        # panel in one turn -- a skeptic at a time pays three serial waits for one
        # verdict -- so all 45 streams land at once, and the per-angle mapper ceiling
        # the rulebook states was never priced at all. The producers are landed here so
        # nothing is in flight: the panel's own fan-out is the only finding.
        landed = self.land(VALID_PLAN, "T01", "T02")
        code, out, err = self.check(
            self.plan(self.set_spawns(landed, "explore", 14)), "--ready"
        )
        self.assertEqual(code, 1, out + err)
        self.assertIn(
            "T03, T90, T91 go out in one turn as the `review:` panel and "
            "hold 45 streams; the fleet holds 24",
            out,
        )
        # Three angles at four mappers each is 15 streams: the panel the rulebook
        # describes, sent in one turn, inside the fleet it has to fit.
        code, out, err = self.check(
            self.plan(self.set_spawns(landed, "explore", 4)), "--ready"
        )
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)

    def test_a_plan_that_ships_files_names_a_panel_or_is_refused(self) -> None:
        # The panel is the mandatory independent review, and the documented dispatch
        # command carries no --strict, so a warn-only absence made the phase optional in
        # practice: this plan, which ships two files, came back `0 errors, 1 warnings`
        # at exit 0. Refusing it in the checker is what takes the flag out of the
        # contract, so no invocation can lose the review again.
        panel = "- review: T03, T90, T91\n"
        code, out, err = self.check(self.plan(VALID_PLAN.replace(panel, "")))
        self.assertEqual(code, 1, out + err)
        self.assertIn("error: Dispatch names no `review:` task", out)
        self.assertIn("the change ships 2 file-owning tasks", out)
        # A plan whose every task reads ships nothing, so the absence stays the nudge it
        # was -- there is no producer whose done check went unchecked.
        readers = VALID_PLAN.replace(panel, "")
        for owned in ("scripts/lib/fixture.sh", "scripts/lib/fixture-lane.sh"):
            readers = readers.replace(
                f"- role: general-purpose\n- owns: {owned}\n",
                "- role: explore\n- owns: -\n",
            )
        code, out, err = self.check(self.plan(readers), "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn("warning: Dispatch names no `review:` task", out)

    def test_a_spawner_plan_needs_a_profile_that_lets_a_child_spawn(self) -> None:
        # The checker read the widths out of [subagents] and never the depth, so this
        # plan's three spawners were certified against a profile that hands no child the
        # spawn tool at all. A child at the ceiling never receives it, so the mappers
        # those tasks promise never go out and every read comes back through the parent.
        spawns = self.set_spawns(VALID_PLAN, "explore", 1)
        depth_1 = self.profile(
            "depth-1.toml",
            "# managed-by: evo-t1-coder-stack\n[subagents]\nmax_depth = 1\n",
        )
        plan = self.plan(spawns)
        code, out, err = self.check_at(plan, depth_1, "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn(
            "T03, T90, T91 spawn children, but [subagents] max_depth in "
            f"{depth_1} = 1 leaves no room below the ceiling",
            out,
        )
        # The ceiling the render writes is the one that clears them.
        depth_2 = self.profile(
            "depth-2.toml",
            "# managed-by: evo-t1-coder-stack\n[subagents]\nmax_depth = 2\n",
        )
        code, out, err = self.check_at(plan, depth_2, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        # An absent key is graded the way scripts/subagent-check.sh grades it, by who
        # owns the file: the render writes this key, so a profile it owns that lost it
        # is a refusal, and a profile it never touches is the operator's own business.
        for name, body, strict in (
            (
                "nodepth-managed.toml",
                "# managed-by: evo-t1-coder-stack\n[subagents]\nenabled = true\n",
                True,
            ),
            ("nodepth-own.toml", "[subagents]\nenabled = true\n", False),
        ):
            with self.subTest(profile=name):
                path = self.profile(name, body)
                code, out, err = self.check_at(plan, path, "--ready")
                self.assertIn(
                    f"spawn children, but [subagents] max_depth in {path} is absent",
                    out,
                )
                if strict:
                    self.assertEqual(code, 1, out + err)
                    self.assertIn("error: T03, T90, T91 spawn children", out)
                else:
                    self.assertEqual([], error_lines(out, err), out + err)
                    self.assertEqual(code, 0, out + err)
                    self.assertIn("warning: T03, T90, T91 spawn children", out)
        # A plan that never spawns is not this finding's business, however shallow the
        # profile under it is -- the depth rule speaks only to the children a plan asks
        # for, and stays out of the way of every plan that asks for none.
        code, out, err = self.check_at(self.plan(), depth_1, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertNotIn("max_depth", out)

    def test_a_profile_carrying_both_width_keys_is_priced_on_the_smaller(self) -> None:
        # The checker and scripts/subagent-check.sh disagreed about one profile that
        # carries both [subagents] widths. That CLI prices its verdict on the smaller
        # (its session_width, scripts/subagent-check.sh:1129) and says so; this checker
        # took the first key of the pair, so max_concurrent = 15 beside sampling_limit = 1
        # printed "session slots: 15" with 0 errors here while that CLI printed
        # "pricing the verdict on the smaller, sampling_limit = 1". One profile, two
        # widths, one of them a lie the parent dispatched against. The smaller governs
        # here too, and the finding has to name the key that answered.
        profile = self.profile(
            "both-widths.toml",
            "[subagents]\nenabled = true\nmax_concurrent = 15\nsampling_limit = 1\n",
        )
        code, out, err = self.check_at(self.plan(), profile, "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn(
            f"Dispatch declares slots: 2, but this session has 1 slots "
            f"([subagents] sampling_limit in {profile})",
            out,
        )
        self.assertIn("a wave that wide cannot be dispatched", out)
        self.assertEqual(
            [
                "error: Dispatch declares slots: 2, but this session has 1 "
                "slots ([subagents] sampling_limit in "
                f"{profile}); a wave that wide cannot be dispatched"
            ],
            error_lines(out, err),
            out + err,
        )
        self.assertIn(f"session slots: 1 ({profile})", err)
        self.assertIn(
            "summary: 5 tasks | 2 lanes | 2 slots | wave width 2 | "
            "1 errors, 0 warnings",
            out,
        )
        # The key the checker discarded is the one it must never price on.
        self.assertNotIn("this session has 15 slots", out)

    def test_a_profile_carrying_one_width_key_is_priced_on_that_key(self) -> None:
        # The other half of the same rule, which the pair above cannot show: a
        # hand-narrowed profile carries one of the two, and sampling_limit alone is a
        # ceiling rather than a note -- that key stands in for max_concurrent only while
        # the latter is absent. The plan's 2 sits under the profile's 6, so 6 is the
        # number reported and the finding stays the nudge it has always been.
        profile = self.profile(
            "sampling-only.toml", "[subagents]\nenabled = true\nsampling_limit = 6\n"
        )
        code, out, err = self.check_at(self.plan(), profile, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn(
            f"warning: Dispatch declares slots: 2, but this session has 6 "
            f"slots ([subagents] sampling_limit in {profile})",
            out,
        )
        self.assertIn(f"session slots: 6 ({profile})", err)
        self.assertIn(
            "summary: 5 tasks | 2 lanes | 2 slots | wave width 2 | "
            "0 errors, 1 warnings",
            out,
        )
        self.assertNotIn("this session has 15 slots", out)


class CodeIndexTest(HelperTestCase):
    """templates/common/ez-code-index.code_index.py, the local map of a clone."""

    module: types.ModuleType

    @classmethod
    def setUpClass(cls) -> None:
        cls.module = load_helper("ez-code-index.code_index.py", "ez_code_index")

    def clone(self, name: str = "clone") -> ScratchRepo:
        repo = self.repo(name)
        repo.write(
            "lib/resolve.py",
            "def resolve_lane(lane):\n    return lane\n\n\nclass Table:\n    pass\n",
        )
        repo.write(
            "lib/notes.sh",
            "#!/usr/bin/env bash\n# @function read_notes\n"
            "read_notes() {\n  printf '%s\\n' notes\n}\n",
        )
        repo.write(
            "BUILD.bazel",
            'filegroup(\n    name = "payload",\n    srcs = glob(["**"]),\n)\n',
        )
        repo.write("README.md", "# fixture\n")
        repo.stage()
        repo.commit()
        git(
            repo.path,
            "remote",
            "add",
            "origin",
            "https://github.com/example/fixture.git",
        )
        return repo

    def index_dir(self) -> pathlib.Path:
        return self.home / ".grok" / "notes" / "github.com" / "example" / "fixture"

    def test_the_index_lands_beside_the_notes_file(self) -> None:
        repo = self.clone()
        code, out, err = call_main(
            self.module, ["--repo", str(repo.path), "--home", str(self.home)]
        )
        self.assertEqual(code, 0, out + err)
        # README.md is tracked but has no pattern, so it is not a file the map carries.
        self.assertTrue(out.startswith("ok: 3 files, 5 symbols -> "), out)
        json_path = self.index_dir() / "code-index.json"
        md_path = self.index_dir() / "code-index.md"
        self.assertTrue(json_path.is_file(), out + err)
        self.assertTrue(md_path.is_file(), out + err)
        record = load_json(json_path.read_text(encoding="utf-8"), "code-index.json")
        self.assertEqual(record["repo_key"], "github.com/example/fixture")
        self.assertEqual(
            record["sha"], git(repo.path, "rev-parse", "HEAD").stdout.strip()
        )
        self.assertEqual(record["tool"], "ez-code-index v1")
        paths = [
            as_dict(row, "file")["path"] for row in as_list(record["files"], "files")
        ]
        self.assertEqual(paths, ["BUILD.bazel", "lib/notes.sh", "lib/resolve.py"])
        names = [
            as_dict(row, "symbol")["name"]
            for row in as_list(record["symbols"], "symbols")
        ]
        self.assertIn("resolve_lane", names)
        self.assertIn("Table", names)
        self.assertIn("read_notes", names)
        self.assertIn("payload", names, "a BUILD target name is a symbol here")
        # Nothing may be written inside the clone: that is what keeps it untracked.
        self.assertEqual(git(repo.path, "status", "--porcelain").stdout.strip(), "")
        markdown = md_path.read_text(encoding="utf-8")
        self.assertIn("ez-code-index v1", markdown)
        self.assertIn(record["sha"], markdown)

    def test_json_mode_prints_the_record(self) -> None:
        repo = self.clone()
        code, out, err = call_main(
            self.module, ["--repo", str(repo.path), "--home", str(self.home), "--json"]
        )
        self.assertEqual(code, 0, out + err)
        record = load_json(out, "--json record")
        self.assertEqual(
            as_int(as_dict(record["counts"], "counts")["files"], "counts.files"), 3
        )
        self.assertEqual(record["key_source"], "parsed here (no notes-setup.sh)")

    def test_the_symbol_cap_says_so(self) -> None:
        repo = self.clone()
        code, out, err = call_main(
            self.module,
            ["--repo", str(repo.path), "--home", str(self.home), "--limit", "2"],
        )
        self.assertEqual(code, 0, out + err)
        record = load_json(
            (self.index_dir() / "code-index.json").read_text(encoding="utf-8"),
            "capped index",
        )
        self.assertIs(as_dict(record["counts"], "counts")["symbols_capped"], True)
        self.assertEqual(
            as_int(as_dict(record["counts"], "counts")["symbols"], "counts.symbols"), 2
        )

    def test_a_directory_that_is_not_a_clone_is_refused(self) -> None:
        plain = self.scratch("not-a-clone")
        code, out, err = call_main(
            self.module, ["--repo", str(plain), "--home", str(self.home)]
        )
        self.assertEqual(code, 1, out + err)
        self.assertIn("is not a git working tree", err)

    def test_a_clone_with_no_commit_is_refused(self) -> None:
        repo = self.repo("empty-clone")
        repo.write("a.py", "def a():\n    pass\n")
        repo.stage()
        git(repo.path, "remote", "add", "origin", "https://github.com/example/x.git")
        code, out, err = call_main(
            self.module, ["--repo", str(repo.path), "--home", str(self.home)]
        )
        self.assertEqual(code, 1, out + err)
        self.assertIn("has no commit yet", err)

    def test_a_clone_without_an_origin_is_refused(self) -> None:
        repo = self.repo("no-origin")
        repo.write("a.py", "def a():\n    pass\n")
        repo.stage()
        repo.commit()
        code, out, err = call_main(
            self.module, ["--repo", str(repo.path), "--home", str(self.home)]
        )
        self.assertEqual(code, 1, out + err)
        self.assertIn("has no origin remote", err)

    def test_a_limit_below_one_is_a_usage_error(self) -> None:
        repo = self.clone()
        code, out, err = call_main(
            self.module,
            ["--repo", str(repo.path), "--home", str(self.home), "--limit", "0"],
        )
        self.assertEqual(code, 2, out + err)
        self.assertIn("--limit must be at least 1", err)

    def test_a_missing_directory_or_home_is_a_usage_error(self) -> None:
        code, out, err = call_main(
            self.module, ["--repo", str(self.home / "gone"), "--home", str(self.home)]
        )
        self.assertEqual(code, 2, out + err)
        self.assertIn("no directory at", err)
        repo = self.clone()
        code, out, err = call_main(
            self.module,
            ["--repo", str(repo.path), "--home", str(self.home / "no-home")],
        )
        self.assertEqual(code, 2, out + err)
        self.assertIn("no home directory at", err)


if __name__ == "__main__":
    unittest.main()
