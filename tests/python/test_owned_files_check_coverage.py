#!/usr/bin/env python3
"""Coverage suite for templates/common/ez-bazel-first.owned_files_check.py.

This is the done gate of the `ez-bazel-first` skill: every file `git ls-files`
reports must be a source or data file of some Bazel target, or sit in the ledger
with a reason. Two suites touch this program's neighbourhood and neither pins it
whole: tests/python/test_owned_files_check.py drives the repo-local
tests/owned_files_check.py, which is a different program with an `assess()` seam
this seed does not have, and tests/python/test_skill_helpers.py stubs
`owned_paths()` and never runs the file as a program, which is where its
percentage stops short.

What is pinned here, each rule going red when it is deleted:

- `owned_paths()` parses the Bazel query itself: a label is mapped to a path and
  anything that is not a source-file label is dropped rather than claiming a file.
- an unclaimed file is refused and the row names that file.
- a claim that matches nothing is a *different* error, with its own wording, and
  the two causes are never conflated; neither is an entry that carries no reason.
- a clean tree exits 0 and prints the summary sentence the skill tells a person
  to expect: `summary: N tracked | M target-owned | K control-plane |
  L ledger-excluded (reasoned) | U unowned`.
- the ledger may be named absolutely or relative to --root.
- run as `__main__` the program leaves its exit code on the process.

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
SUBJECT = "ez-bazel-first.owned_files_check.py"

# The payload group //tests:py_coverage has to carry for the seeded helpers to
# arrive in the runfiles tree at all. An absent helper under `bazelisk test` is
# that missing data edge, not a broken program, so it fails there and names the
# label; skipping would bill nothing and still print ok.
PAYLOAD_LABEL = "//templates/common:payload"

GIT_ENV = {
    "GIT_CONFIG_GLOBAL": "/dev/null",
    "GIT_CONFIG_SYSTEM": "/dev/null",
    "GIT_AUTHOR_NAME": "evo-t1-fixture",
    "GIT_AUTHOR_EMAIL": "fixture@example.invalid",
    "GIT_COMMITTER_NAME": "evo-t1-fixture",
    "GIT_COMMITTER_EMAIL": "fixture@example.invalid",
}

# The sentence the skill promises a person, from ez-bazel-first.SKILL.md.
SUMMARY_RE = re.compile(
    r"summary: \d+ tracked \| \d+ target-owned \| \d+ control-plane \| "
    r"\d+ ledger-excluded \(reasoned\) \| \d+ unowned")

JsonValue = Union["JsonDict", "JsonArray", str, int, float, bool, None]
JsonDict = dict[str, "JsonValue"]
JsonArray = list["JsonValue"]

HELPER_PATH = HELPERS / SUBJECT


def load_helper() -> types.ModuleType:
    """Import the gate by path, as the CLI that runs it would."""
    if not HELPER_PATH.is_file():
        message = ("%s is not in the tree; //tests:py_coverage needs data = [%s]"
                   % (SUBJECT, PAYLOAD_LABEL))
        if os.environ.get("TEST_TMPDIR"):
            raise RuntimeError(message)
        raise unittest.SkipTest(message)
    spec = importlib.util.spec_from_file_location("ez_owned_files_check_under_test",
                                                  HELPER_PATH)
    if spec is None or spec.loader is None:
        raise RuntimeError("cannot load %s" % HELPER_PATH)
    module = importlib.util.module_from_spec(spec)
    sys.modules["ez_owned_files_check_under_test"] = module
    spec.loader.exec_module(module)
    return module


def call_main(module: types.ModuleType, argv: list[str]) -> tuple[int, str, str]:
    """Run `main()` with argv and return (exit code, stdout, stderr).

    The program exits two ways: `main()` returns the code, or `run()` underneath it
    raises SystemExit, which is what the `__main__` wrapper hands to the process.
    """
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


def unowned_paths(text: str) -> dict[str, str]:
    """Map each `UNOWNED <path>  (<cause>)` row from path to cause."""
    found: dict[str, str] = {}
    for line in text.splitlines():
        match = re.match(r"^UNOWNED (\S+)  \((.*)\)$", line)
        if match:
            found[match.group(1)] = match.group(2)
    return found


class FakeProc:
    """The slice of a CompletedProcess the program reads off a subprocess."""

    def __init__(self, stdout: str) -> None:
        self.returncode = 0
        self.stdout = stdout
        self.stderr = ""


class ScratchRepo:
    """A throwaway git tree: the gate reads the index, not the working tree."""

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


class OwnedFilesCheckCoverageTest(unittest.TestCase):
    """Every rule the gate carries, measured by the suite that owns its floor."""

    module: types.ModuleType

    @classmethod
    def setUpClass(cls) -> None:
        cls.module = load_helper()

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="evo-t1-owned-cov-")
        self.addCleanup(self._tmp.cleanup)
        # A scratch home for the helpers that take a bare directory and for a
        # --ledger that must not exist.
        self.home = pathlib.Path(self._tmp.name) / "home"
        self.home.mkdir()

    def repo(self, name: str = "repo") -> ScratchRepo:
        return ScratchRepo(self._tmp, name)

    def stub_owned(self, owned: set[str]) -> None:
        """Replace the bazelisk query, which no fixture can answer hermetically."""
        original = self.module.owned_paths
        setattr(self.module, "owned_paths", lambda root: set(owned))
        self.addCleanup(setattr, self.module, "owned_paths", original)

    def run_on(self, repo: ScratchRepo, *flags: str) -> tuple[int, str, str]:
        return call_main(self.module, ["--root", str(repo.path), *flags])

    def clean_tree(self) -> ScratchRepo:
        """A tree where every tracked file is owned by a target or by Bazel itself."""
        repo = self.repo("clean")
        repo.write("README.md", "# fixture\n")
        repo.write("scripts/run.sh", "#!/usr/bin/env bash\necho hi\n")
        repo.write(".bazelrc", "build --keep_going\n")
        repo.write("BUILD.bazel", 'exports_files(["README.md"])\n')
        repo.write("ide/stack.bazelproject", "directories: .\n")
        repo.write(".bazelignore", "# parked build output\n\nbazel-out/\n")
        repo.write("bazel-out/junk.txt", "built\n")
        repo.stage()
        self.stub_owned({"README.md", "scripts/run.sh"})
        return repo

    # -- the query parser nobody else measures ---------------------------

    def test_owned_paths_maps_source_labels_and_drops_everything_else(self) -> None:
        # `deps(//...), kind('source file')` answers with a label per line plus
        # noise. Only a real label may claim a file: mapping a package label or an
        # external-repo path would invent owners for files `git ls-files` never
        # reports, which is how a gate reaches 100% while owning nothing.
        canned = "\n".join([
            "//scripts:run.sh",
            "//:README.md",
            "@@//docs:notes.md",
            "",
            "   ",
            "//bare-package-no-name",
            "@rules_shell//shell:sh.bzl",
            "not-a-label-at-all",
        ]) + "\n"
        original = self.module.run
        calls: list[list[str]] = []

        def fake_run(cmd: list[str], cwd: str) -> str:
            calls.append(cmd)
            self.assertEqual(cwd, str(self.home))
            return canned

        setattr(self.module, "run", fake_run)
        self.addCleanup(setattr, self.module, "run", original)
        self.assertEqual(self.module.owned_paths(str(self.home)),
                         {"scripts/run.sh", "README.md", "docs/notes.md"})
        self.assertEqual(len(calls), 1)
        self.assertEqual(calls[0][0], "bazelisk")
        self.assertIn("--output=label", calls[0])

    def test_label_to_path_maps_both_root_and_package_forms(self) -> None:
        # The root package has no directory: mapping `//:file` to `/file` makes
        # almost every tracked file look unowned.
        cases = {"//pkg:file": "pkg/file", "//:file": "file",
                 "@@//pkg:file": "pkg/file", "@@//:file": "file",
                 "//a/b:c/d.txt": "a/b/c/d.txt"}
        for label, want in cases.items():
            self.assertEqual(self.module.label_to_path(label), want, label)
        for label in ("//pkg", "pkg:file", "@rules_shell//shell:sh.bzl",
                      "@@repo//pkg:file", "README.md"):
            self.assertIsNone(self.module.label_to_path(label), label)

    def test_the_control_plane_is_bazel_itself_and_nothing_else(self) -> None:
        # Too broad and the gate exempts the tree it exists to measure.
        for path in (".bazelrc", ".bazelversion", "MODULE.bazel", "REPO.bazel",
                     "pkg/MODULE.bazel", "WORKSPACE", "pkg/WORKSPACE.bazel",
                     "BUILD", "scripts/BUILD.bazel", "ide/stack.bazelproject",
                     # A prefix match is what the rule reads, not a set membership:
                     # these two sit outside the set and are still Bazel's own.
                     "WORKSPACE.tpl", "pkg/MODULE.bazel.orig"):
            self.assertTrue(self.module.is_control_plane(path), path)
        for path in ("README.md", "litellm/config.yaml", "docs/BUILDING.md",
                     "bazel-out/junk.txt", "workspace/notes.md"):
            self.assertFalse(self.module.is_control_plane(path), path)

    def test_bazelignore_dirs_are_collected_and_a_missing_file_is_no_dirs(self) -> None:
        repo = self.repo("ignored")
        repo.write(".bazelignore", "# parked\nproxy/certs/\n\n  bazel-out/  # built\n")
        self.assertEqual(self.module.bazel_ignored_dirs(str(repo.path)),
                         {"proxy/certs", "bazel-out"})
        self.assertEqual(self.module.bazel_ignored_dirs(str(self.home)), set())

    def test_the_ledger_format_grants_an_exemption_only_with_a_reason(self) -> None:
        ledger = self.scratch_file("bazel-unowned.txt",
                                   "# comment\n"
                                   "\n"
                                   "Makefile\tshim that forwards to //:targets\n"
                                   "docs/notes.md  prose reason\n"
                                   ".vscode/tasks.json single space stays in the pattern\n"
                                   "one?.txt\tquestion mark glob\n")
        entries = self.module.read_ledger(str(ledger))
        self.assertEqual([pattern for _, pattern, _ in entries],
                         ["Makefile", "docs/notes.md",
                          ".vscode/tasks.json single space stays in the pattern",
                          "one?.txt"])
        self.assertEqual(entries[0][2], "shim that forwards to //:targets")
        self.assertEqual(entries[1][2], "prose reason")
        self.assertEqual(entries[2][2], "", "one space is not a separator")
        self.assertTrue(entries[3][0].match("oneX.txt"))
        self.assertIsNone(entries[3][0].match("twoX.txt"))
        self.assertEqual(self.module.read_ledger(str(self.home / "nope.txt")), [])

    def test_run_answers_stdout_and_refuses_a_failing_command_with_two(self) -> None:
        # A gate that cannot ask git or bazelisk has measured nothing, so the
        # refusal has to leave a usage exit code and pass the tool's own stderr on.
        self.assertEqual(self.module.run(["printf", "hi"], str(self.home)), "hi")
        err = io.StringIO()
        with contextlib.redirect_stderr(err):
            with self.assertRaises(SystemExit) as caught:
                self.module.run(["sh", "-c", "echo boom >&2; exit 3"], str(self.home))
        self.assertEqual(caught.exception.code, 2)
        self.assertIn("boom", err.getvalue())

    # -- the verdict a clean tree earns ----------------------------------

    def test_a_clean_tree_exits_zero_and_prints_the_sentence_the_skill_promises(self) -> None:
        repo = self.clean_tree()
        code, out, err = self.run_on(repo)
        self.assertEqual(code, 0, out + err)
        self.assertNotIn("UNOWNED", out)
        self.assertIn("summary: 7 tracked | 2 target-owned | 5 control-plane | "
                      "0 ledger-excluded (reasoned) | 0 unowned | 0 stale ledger "
                      "entries", out)
        self.assertRegex(out, SUMMARY_RE)
        self.assertEqual([], [line for line in out.splitlines()
                              if line.startswith("error:")])

    def test_an_unclaimed_file_is_refused_and_named_by_path(self) -> None:
        repo = self.clean_tree()
        repo.write("orphan.txt", "nobody owns this\n")
        repo.stage()
        code, out, err = self.run_on(repo)
        self.assertEqual(code, 1, out + err)
        rows = unowned_paths(out)
        self.assertEqual(list(rows), ["orphan.txt"])
        self.assertIn("no target owns it", rows["orphan.txt"])
        self.assertIn("no ledger entry covers it", rows["orphan.txt"])
        self.assertIn("| 1 unowned", out)

    def test_a_claim_that_matches_nothing_is_a_different_error(self) -> None:
        # Three causes, three wordings: nothing owns the file, the exemption is
        # silent, and the ledger claims a file that is gone. Read as one message a
        # person cannot act on, so each names its own cause.
        repo = self.clean_tree()
        repo.write("orphan.txt", "no owner, no entry\n")
        repo.write("Makefile", "test:\n\t@:\n")
        repo.write("no-reason.md", "entry without a reason\n")
        repo.write("bazel-unowned.txt",
                   "Makefile\tshim that forwards to //:targets\n"
                   "no-reason.md\t\n"
                   "gone.txt\tdeleted with its target\n")
        self.stub_owned({"README.md", "scripts/run.sh"})
        repo.stage()

        code, out, err = self.run_on(repo, "--ledger", "bazel-unowned.txt")
        self.assertEqual(code, 1, out + err)
        rows = unowned_paths(out)
        self.assertIn("no ledger entry covers it", rows["orphan.txt"])
        self.assertIn("carries no reason", rows["no-reason.md"])
        self.assertIn("no ledger entry covers it", rows["bazel-unowned.txt"])
        self.assertNotIn("Makefile", rows, "a reasoned exemption is not a finding")
        self.assertEqual(len(set(rows.values())), 2, rows)
        self.assertIn("1 ledger-excluded (reasoned)", out)
        self.assertIn("1 stale ledger entries", out)
        # Without --strict-ledger a stale claim is reported but does not fail.
        self.assertNotIn("gone.txt", out)

        strict_code, strict_out, strict_err = self.run_on(
            repo, "--ledger", "bazel-unowned.txt", "--strict-ledger")
        self.assertEqual(strict_code, 1, strict_out + strict_err)
        strict_rows = unowned_paths(strict_out)
        self.assertIn("matches nothing", strict_rows["gone.txt"])
        self.assertEqual(len(set(strict_rows.values())), 3, strict_rows)

    def test_a_strict_ledger_whose_entries_all_matched_checks_clean(self) -> None:
        repo = self.clean_tree()
        repo.write("bazel-unowned.txt", "Makefile\tshim that forwards to //:targets\n")
        repo.write("Makefile", "test:\n\t@:\n")
        self.stub_owned({"README.md", "scripts/run.sh", "bazel-unowned.txt"})
        repo.stage()
        code, out, err = self.run_on(repo, "--strict-ledger",
                                     "--ledger", "bazel-unowned.txt")
        self.assertEqual(code, 0, out + err)
        self.assertIn("1 ledger-excluded (reasoned)", out)
        self.assertIn("0 stale ledger entries", out)

    def test_json_reports_the_same_buckets_and_names_each_cause(self) -> None:
        repo = self.clean_tree()
        repo.write("orphan.txt", "unowned\n")
        self.stub_owned({"README.md", "scripts/run.sh"})
        repo.stage()
        # An absolute --ledger is used as given; a relative one hangs off --root.
        code, out, err = self.run_on(repo, "--json",
                                     "--ledger", str(self.home / "absent-ledger.txt"))
        self.assertEqual(code, 1, out + err)
        record = json.loads(out)
        if not isinstance(record, dict):
            raise AssertionError("--json did not print one object: %r" % (out,))
        self.assertEqual(record["tracked"], 8)
        self.assertEqual(record["control_plane"], 5)
        self.assertEqual(record["excluded"], 0)
        self.assertEqual(record["stale_ledger"], [])
        rows = record["unowned"]
        self.assertEqual([row["path"] for row in rows], ["orphan.txt"])
        self.assertIn("no ledger entry covers it", rows[0]["why"])

    def test_an_empty_index_and_a_directory_that_is_not_a_repo_both_refuse(self) -> None:
        # A gate over zero files must not print ok, and a directory with no git
        # index is an environment error rather than a clean tree.
        empty = self.repo("empty-index")
        code, out, err = self.run_on(empty)
        self.assertEqual(code, 2, out + err)
        self.assertIn("error: git ls-files returned nothing", err)

        plain = pathlib.Path(self._tmp.name) / "not-a-repo"
        plain.mkdir()
        code, out, err = call_main(self.module, ["--root", str(plain)])
        self.assertEqual(code, 2, out + err)
        self.assertIn("not a git repository", err)

    # -- the exit code a build actually sees -----------------------------

    def test_run_as_a_program_it_leaves_its_exit_code_on_the_process(self) -> None:
        # `sys.exit(main())` is all that stands between an unowned file and a green
        # build, and no import-by-path test ever runs that line.
        tracked = ["README.md", "orphan.txt", ".bazelrc"]
        owned = ["//:README.md"]
        state = {"owned": owned}
        real_run = subprocess.run

        def fake_run(cmd: list[str], **kwargs: object) -> FakeProc:
            if cmd[0] == "git":
                return FakeProc("\0".join(tracked) + "\0")
            return FakeProc("\n".join(state["owned"]) + "\n")

        scratch = pathlib.Path(self._tmp.name) / "as-program"
        scratch.mkdir()

        def as_program(*flags: str) -> int:
            saved = (subprocess.run, sys.argv)
            setattr(subprocess, "run", fake_run)
            sys.argv = [str(HELPER_PATH), "--root", str(scratch), *flags]
            try:
                with contextlib.redirect_stdout(io.StringIO()), \
                        contextlib.redirect_stderr(io.StringIO()):
                    runpy.run_path(str(HELPER_PATH), run_name="__main__")
            except SystemExit as exc:
                self.assertIsInstance(exc.code, int)
                status: int = cast(int, exc.code)
                return status
            finally:
                subprocess.run, sys.argv = saved
            self.fail("the program returned instead of exiting")

        self.assertEqual(as_program(), 1)
        self.assertEqual(as_program("--json"), 1)
        state["owned"] = ["//:README.md", "//:orphan.txt"]
        self.assertEqual(as_program(), 0)

    # -- scratch ---------------------------------------------------------

    def scratch_file(self, name: str, body: str) -> pathlib.Path:
        target = pathlib.Path(self._tmp.name) / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(body, encoding="utf-8")
        return target


if __name__ == "__main__":
    unittest.main()
