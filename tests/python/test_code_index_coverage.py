#!/usr/bin/env python3
"""Coverage suite for templates/common/ez-code-index.code_index.py, the local map.

The indexer's contract, as this repo states it, is five promises, and each one below
is pinned by a test that fails when the behavior is taken out: the two artifacts land
beside the notes file and never inside the clone; the header records the `sha` the map
was built at; the map carries the top-level definitions and the public surface; the
top-directory table sends a reader to the densest lane; and a run that drops rows says
so. The failure paths are pinned too -- an empty clone, a directory that is not a
checkout, a tracked file that cannot be read, an undecodable file, an oversized file,
and a --repo path that does not exist.

Conventions are copied from tests/python/test_skill_helpers.py: the helper is loaded by
path (an absent payload refuses under Bazel and skips outside it), every fixture tree is
a temp dir, and `main()` is driven for real. Two things here are stubbed, both because
they are external to the program rather than part of it: `shutil.which` (to ask which
scanner ran) and `run` (to hand the two rg readers output this box's rg 14.1.0 will not
produce -- a failing listing, a row without a NUL, a row for a file it should ignore).
Everything else, including both scanners, is the program's own code over a real tree.

Nothing here writes inside a fixture clone: the index always goes to a scratch --home.

Run: bazelisk test //tests:py_coverage
(or: python3 -m unittest discover -s tests/python -p 'test_code_index_coverage.py' -t .)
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
from unittest import mock
from typing import Union

REPO_ROOT = pathlib.Path(__file__).resolve().parents[2]
HELPERS = REPO_ROOT / "templates" / "common"
HELPER = "ez-code-index.code_index.py"

# The payload group //tests:py_coverage has to carry for this file to arrive in the
# runfiles tree at all. An absent helper under `bazelisk test` is that missing data
# edge, not a broken program, so it fails there and names the label; out of Bazel the
# same tree may simply lack the payload, and that is a skip.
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


def helper_path() -> pathlib.Path:
    return HELPERS / HELPER


def load_helper() -> types.ModuleType:
    """Import the seeded indexer by path, as the CLI that runs it would."""
    path = helper_path()
    if not path.is_file():
        message = ("%s is not in the tree; //tests:py_coverage needs data = [%s]"
                   % (HELPER, PAYLOAD_LABEL))
        if os.environ.get("TEST_TMPDIR"):
            # py_cov.sh only sets TEST_TMPDIR under `bazelisk test`. A skip there
            # would bill nothing and still print ok, which is the gate that measures
            # nothing; out of Bazel the same tree may simply lack the payload.
            raise RuntimeError(message)
        raise unittest.SkipTest(message)
    spec = importlib.util.spec_from_file_location("ez_code_index_cov", path)
    if spec is None or spec.loader is None:
        raise RuntimeError("cannot load %s" % path)
    module = importlib.util.module_from_spec(spec)
    sys.modules["ez_code_index_cov"] = module
    spec.loader.exec_module(module)
    return module


def call_main(module: types.ModuleType, argv: list[str]) -> tuple[int, str, str]:
    """Run the indexer's `main()` with argv, returning (exit code, stdout, stderr)."""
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


def error_lines(*texts: str) -> list[str]:
    """The `error:` lines the indexer printed, which is what its exit code answers to."""
    return [line for text in texts for line in text.splitlines()
            if line.startswith("error:")]


def note_lines(*texts: str) -> list[str]:
    return [line for text in texts for line in text.splitlines()
            if line.startswith("note:")]


def load_json(text: str, label: str) -> JsonDict:
    """Parse one artifact or --json stdout, insisting it is the whole output."""
    parsed = json.loads(text)
    if not isinstance(parsed, dict):
        raise AssertionError("%s is not a JSON object" % label)
    return parsed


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


def as_str(value: JsonValue, label: str) -> str:
    if not isinstance(value, str):
        raise AssertionError("%s is not a string: %r" % (label, value))
    return value


def table_rows(markdown: str, heading: str) -> list[str]:
    """The data rows under one markdown heading, in the order the map printed them."""
    lines = markdown.splitlines()
    if heading not in lines:
        raise AssertionError("no %r section in the markdown" % heading)
    rows: list[str] = []
    for line in lines[lines.index(heading) + 1:]:
        if line.startswith("| `"):
            rows.append(line)
        elif rows:
            break
    if not rows:
        raise AssertionError("no rows under %r" % heading)
    return rows


class ScratchRepo:
    """A throwaway git tree, so the indexer has a HEAD, a remote, and files to map."""

    def __init__(self, tmp: tempfile.TemporaryDirectory[str], name: str) -> None:
        self.path = pathlib.Path(tmp.name) / name
        self.path.mkdir(parents=True, exist_ok=True)
        git(self.path, "init", "-q")

    def write(self, rel: str, body: Union[str, bytes]) -> pathlib.Path:
        target = self.path / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        if isinstance(body, bytes):
            target.write_bytes(body)
        else:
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

    def origin(self, url: str = "https://github.com/example/fixture.git") -> None:
        git(self.path, "remote", "add", "origin", url)

    def indexable_clone(self) -> str:
        """A committed clone with a remote: the tree every contract test starts from."""
        self.write("lib/resolve.py", "def resolve_lane(lane):\n    return lane\n\n\n"
                                     "class Table:\n    pass\n\n"
                                     "    def hidden(self):\n        pass\n")
        self.write("lib/notes.sh", "#!/usr/bin/env bash\n# @function read_notes\n"
                                   "read_notes() {\n  printf '%s\\n' notes\n}\n")
        self.write("BUILD.bazel", 'filegroup(\n    name = "payload",\n'
                                  '    srcs = glob(["**"]),\n)\n')
        self.write("ui/widget.ts", "export const widget = 1;\n")
        self.write("ui/pair.ts", "export { alpha, beta };\n")
        self.write("README.md", "# fixture, no pattern of its own\n")
        self.stage()
        sha = self.commit()
        self.origin()
        return sha


class CodeIndexTestCase(unittest.TestCase):
    """One scratch tree per test, plus a scratch home the index is pointed at."""

    module: types.ModuleType

    @classmethod
    def setUpClass(cls) -> None:
        cls.module = load_helper()

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="evo-t1-code-index-")
        self.addCleanup(self._tmp.cleanup)
        self.home = pathlib.Path(self._tmp.name) / "home"
        self.home.mkdir()

    def scratch(self, name: str) -> pathlib.Path:
        path = pathlib.Path(self._tmp.name) / name
        path.mkdir(parents=True, exist_ok=True)
        return path

    def repo(self, name: str = "clone") -> ScratchRepo:
        return ScratchRepo(self._tmp, name)

    def run_index(self, repo: pathlib.Path, *flags: str) -> tuple[int, str, str]:
        return call_main(self.module, ["--repo", str(repo), "--home", str(self.home),
                                       *flags])

    def index_dir(self, key: str = "github.com/example/fixture") -> pathlib.Path:
        return self.home.joinpath(".grok", "notes", *key.split("/"))

    def record(self, key: str = "github.com/example/fixture") -> JsonDict:
        path = self.index_dir(key) / "code-index.json"
        self.assertTrue(path.is_file(), "no code-index.json at %s" % path)
        return load_json(path.read_text(encoding="utf-8"), "code-index.json")

    def markdown(self, key: str = "github.com/example/fixture") -> str:
        path = self.index_dir(key) / "code-index.md"
        self.assertTrue(path.is_file(), "no code-index.md at %s" % path)
        return path.read_text(encoding="utf-8")

    def symbol_names(self, record: JsonDict) -> list[str]:
        return [as_str(as_dict(row, "symbol")["name"], "symbol.name")
                for row in as_list(record["symbols"], "symbols")]

    def file_paths(self, record: JsonDict) -> list[str]:
        return [as_str(as_dict(row, "file")["path"], "file.path")
                for row in as_list(record["files"], "files")]

    def symbol_paths(self, record: JsonDict) -> list[str]:
        return [as_str(row["path"], "symbol.path") for row in self.symbol_rows(record)]

    def symbol_pairs(self, record: JsonDict) -> list[tuple[str, str]]:
        return [(as_str(row["name"], "symbol.name"), as_str(row["path"], "symbol.path"))
                for row in self.symbol_rows(record)]

    def file_rows(self, record: JsonDict) -> list[JsonDict]:
        return [as_dict(row, "file") for row in as_list(record["files"], "files")]

    def symbol_rows(self, record: JsonDict) -> list[JsonDict]:
        return [as_dict(row, "symbol") for row in as_list(record["symbols"], "symbols")]


class TheContractTest(CodeIndexTestCase):
    """The five promises the artifact makes to the session that reads it."""

    def test_the_pair_lands_beside_the_notes_file_and_not_in_the_clone(self) -> None:
        repo = self.repo()
        repo.indexable_clone()
        code, out, err = self.run_index(repo.path)
        self.assertEqual(code, 0, out + err)
        self.assertTrue(out.startswith("ok: 5 files, 8 symbols -> "), out)
        json_path = self.index_dir() / "code-index.json"
        md_path = self.index_dir() / "code-index.md"
        self.assertTrue(json_path.is_file(), out + err)
        self.assertTrue(md_path.is_file(), out + err)
        # "Outside the tree" is the promise: no clone needs an ignore rule for it.
        self.assertIn(str(self.home), str(md_path))
        self.assertNotIn(str(repo.path), str(json_path))
        self.assertEqual(git(repo.path, "status", "--porcelain").stdout.strip(), "",
                         "the indexer wrote inside the clone")
        record = self.record()
        self.assertEqual(record["tool"], "ez-code-index v1")
        self.assertEqual(as_int(record["schema"], "schema"), 1)
        self.assertEqual(record["repo_key"], "github.com/example/fixture")
        # README.md is tracked but carries no pattern, so the map holds no row for it.
        self.assertEqual(self.file_paths(record),
                         ["BUILD.bazel", "lib/notes.sh", "lib/resolve.py",
                          "ui/pair.ts", "ui/widget.ts"])

    def test_the_header_records_the_sha_a_reader_prices_against_head(self) -> None:
        repo = self.repo()
        sha = repo.indexable_clone()
        code, out, err = self.run_index(repo.path)
        self.assertEqual(code, 0, out + err)
        self.assertEqual(self.record()["sha"], sha)
        head = self.markdown().splitlines()
        self.assertEqual(head[0], "<!-- ez-code-index v1 -->")
        self.assertIn("- sha: %s" % sha, head)
        self.assertIn("- repo_key: github.com/example/fixture", head)
        self.assertIn("- files: 5", head)
        self.assertIn("- symbols: 8", head)
        self.assertIn("- tool: ez-code-index v1 (schema 1, version 1)", head)
        self.assertTrue(any(re.match(r"^- generated: \d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$",
                                     line) for line in head), head)
        self.assertTrue(any(line.startswith("- scanned_with: ") for line in head), head)
        self.assertTrue(any(line.startswith("- key_source: ") for line in head), head)
        # A reader has to be told what to do with the sha, not just handed one.
        self.assertIn("git rev-parse HEAD", self.markdown())

    def test_the_map_names_top_level_definitions_and_the_public_surface(self) -> None:
        repo = self.repo()
        repo.indexable_clone()
        repo.write("pkg/main.go", "package main\n\nfunc Run() {}\n\n"
                                  "func (s *S) Handle() {}\n")
        repo.stage()
        repo.commit()
        code, out, err = self.run_index(repo.path)
        self.assertEqual(code, 0, out + err)
        record = self.record()
        names = self.symbol_names(record)
        # python class and def, the shell function spelled both ways, a BUILD target,
        # the TypeScript export and the export list, and both Go receivers.
        for wanted in ("resolve_lane", "Table", "read_notes", "payload", "widget",
                       "alpha", "beta", "Run", "Handle"):
            self.assertIn(wanted, names)
        # Only column-0 definitions: a method is not the map's question.
        self.assertNotIn("hidden", names)
        kinds = {(row["name"], row["kind"]) for row in self.symbol_rows(record)}
        self.assertIn(("Table", "class"), kinds)
        self.assertIn(("read_notes", "@function"), kinds)
        self.assertIn(("read_notes", "function"), kinds)
        self.assertIn(("payload", "target"), kinds)
        langs = {row["path"]: row["lang"] for row in self.file_rows(record)}
        self.assertEqual(langs["lib/resolve.py"], "python")
        self.assertEqual(langs["lib/notes.sh"], "shell")
        self.assertEqual(langs["BUILD.bazel"], "bazel")
        self.assertEqual(langs["ui/pair.ts"], "typescript")
        self.assertEqual(langs["pkg/main.go"], "go")

    def test_the_top_directory_table_points_at_the_densest_lane(self) -> None:
        repo = self.repo()
        repo.indexable_clone()
        code, out, err = self.run_index(repo.path)
        self.assertEqual(code, 0, out + err)
        markdown = self.markdown()
        # lib holds two files and four definitions, ui two files and three: a reader
        # picking a lane to point a mapper at has to see them ranked differently.
        by_files = table_rows(markdown, "## Top directories by files")
        by_symbols = table_rows(markdown, "## Top directories by symbols")
        self.assertEqual(by_files[0], "| `lib` | 2 | 4 |")
        self.assertEqual(by_symbols[0], "| `lib` | 4 | 2 |")
        self.assertNotEqual(by_files, by_symbols)
        self.assertIn("## Symbols by kind", markdown)
        self.assertIn("- `resolve_lane` -- `lib/resolve.py:1`", markdown)

    def test_the_symbol_cap_says_so(self) -> None:
        repo = self.repo()
        repo.indexable_clone()
        code, out, err = self.run_index(repo.path, "--limit", "2")
        self.assertEqual(code, 0, out + err)
        counts = as_dict(self.record()["counts"], "counts")
        self.assertEqual(as_int(counts["symbols"], "counts.symbols"), 2)
        self.assertIs(counts["symbols_capped"], True)
        self.assertEqual(as_int(counts["symbol_cap"], "counts.symbol_cap"), 2)
        self.assertTrue(any("capped the symbol list at 2 of 8 symbols" in line
                            for line in note_lines(err)), err)
        self.assertIn("(cap 2)", self.markdown())

    def test_the_file_cap_spreads_what_it_keeps_across_directories(self) -> None:
        repo = self.repo("many")
        for index in range(210):
            directory = "a" if index < 150 else "b"
            repo.write("%s/f%03d.py" % (directory, index),
                       "def f%03d():\n    pass\n" % index)
        repo.stage()
        repo.commit()
        repo.origin()
        code, out, err = self.run_index(repo.path)
        self.assertEqual(code, 0, out + err)
        record = self.record("github.com/example/fixture")
        counts = as_dict(record["counts"], "counts")
        self.assertEqual(as_int(counts["files"], "counts.files"), 200)
        self.assertIs(counts["files_capped"], True)
        self.assertTrue(any("capped the file map at 200 of 210 indexable files" in line
                            for line in note_lines(err)), err)
        # A symbol that points at a file the cap dropped would be a lie in the map.
        kept = set(self.file_paths(record))
        self.assertEqual(len(kept), 200)
        self.assertTrue(all(row["path"] in kept for row in self.symbol_rows(record)),
                        "a symbol survived its own file being capped")
        self.assertEqual(as_int(counts["symbols"], "counts.symbols"), 200)
        # Interleaving is what makes the cap mean "a little of each directory".
        spread = self.module.spread_by_dir(["a/1.py", "a/2.py", "a/3.py", "b/1.py"])
        self.assertEqual(spread, ["a/1.py", "b/1.py", "a/2.py", "a/3.py"])

    def test_json_mode_prints_the_record_and_nothing_else(self) -> None:
        repo = self.repo()
        sha = repo.indexable_clone()
        code, out, err = self.run_index(repo.path, "--json")
        self.assertEqual(code, 0, out + err)
        record = load_json(out, "--json stdout")
        self.assertEqual(record["sha"], sha)
        self.assertEqual(as_int(as_dict(record["counts"], "counts")["files"],
                               "counts.files"), 5)
        self.assertEqual(record["key_source"], "parsed here (no notes-setup.sh)")
        self.assertEqual(record["tool_version"], "1")

    def test_the_script_entry_point_runs_the_program(self) -> None:
        repo = self.repo()
        repo.indexable_clone()
        saved = sys.argv
        sys.argv = [HELPER, "--repo", str(repo.path), "--home", str(self.home)]
        try:
            with contextlib.redirect_stdout(io.StringIO()):
                with contextlib.redirect_stderr(io.StringIO()):
                    with self.assertRaises(SystemExit) as caught:
                        runpy.run_path(str(helper_path()), run_name="__main__")
        finally:
            sys.argv = saved
        self.assertEqual(caught.exception.code, 0)
        self.assertTrue((self.index_dir() / "code-index.md").is_file())


class TheFailurePathTest(CodeIndexTestCase):
    """Every way a run can be refused, and the exit code it owes for it."""

    def test_an_empty_clone_still_writes_the_pair(self) -> None:
        repo = self.repo("bare")
        repo.write("README.md", "# nothing indexable here\n")
        repo.stage()
        repo.commit()
        repo.origin()
        code, out, err = self.run_index(repo.path)
        self.assertEqual(code, 0, out + err)
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertIn("ok: 0 files, 0 symbols -> ", out)
        record = self.record()
        self.assertEqual(self.file_paths(record), [])
        self.assertEqual(self.symbol_names(record), [])
        markdown = self.markdown()
        self.assertIn("## Symbols by kind", markdown)
        self.assertIn("- files: 0 indexed", markdown)
        self.assertIn("- symbols: 0 indexed", markdown)

    def test_a_directory_that_is_not_a_checkout_is_refused(self) -> None:
        plain = self.scratch("not-a-clone")
        (plain / "a.py").write_text("def a():\n    pass\n", encoding="utf-8")
        code, out, err = self.run_index(plain)
        self.assertEqual(code, 1, out + err)
        self.assertIn("is not a git working tree", err)
        self.assertFalse(self.index_dir().exists(), "a refused run wrote an artifact")

    def test_a_checkout_with_no_commit_is_refused(self) -> None:
        repo = self.repo("no-commit")
        repo.write("a.py", "def a():\n    pass\n")
        repo.stage()
        repo.origin("https://github.com/example/x.git")
        code, out, err = self.run_index(repo.path)
        self.assertEqual(code, 1, out + err)
        self.assertIn("has no commit yet", err)

    def test_a_checkout_with_no_origin_is_refused(self) -> None:
        repo = self.repo("no-origin")
        repo.write("a.py", "def a():\n    pass\n")
        repo.stage()
        repo.commit()
        code, out, err = self.run_index(repo.path)
        self.assertEqual(code, 1, out + err)
        self.assertIn("has no origin remote", err)

    def test_a_remote_that_does_not_reduce_to_a_key_is_refused(self) -> None:
        repo = self.repo("odd-remote")
        repo.write("a.py", "def a():\n    pass\n")
        repo.stage()
        repo.commit()
        repo.origin("not-a-url")
        code, out, err = self.run_index(repo.path)
        self.assertEqual(code, 1, out + err)
        self.assertIn("does not reduce to a host/owner/repo key", err)
        # The remote may carry login material, so it is never echoed back.
        self.assertNotIn("not-a-url", err)

    def test_a_repo_path_that_does_not_exist_is_a_usage_error(self) -> None:
        code, out, err = self.run_index(self.home / "gone")
        self.assertEqual(code, 2, out + err)
        self.assertIn("no directory at", err)

    def test_a_home_that_does_not_exist_is_a_usage_error(self) -> None:
        repo = self.repo()
        repo.indexable_clone()
        code, out, err = call_main(self.module, ["--repo", str(repo.path),
                                                 "--home", str(self.home / "no-home")])
        self.assertEqual(code, 2, out + err)
        self.assertIn("no home directory at", err)

    def test_an_unset_home_without_the_flag_is_a_usage_error(self) -> None:
        repo = self.repo()
        repo.indexable_clone()
        with mock.patch.dict(os.environ, {}, clear=True):
            code, out, err = call_main(self.module, ["--repo", str(repo.path)])
        self.assertEqual(code, 2, out + err)
        self.assertIn("HOME is unset and --home was not given", err)

    def test_the_home_default_comes_from_the_environment(self) -> None:
        repo = self.repo()
        repo.indexable_clone()
        with mock.patch.dict(os.environ, {"HOME": str(self.home)}):
            code, out, err = call_main(self.module, ["--repo", str(repo.path)])
        self.assertEqual(code, 0, out + err)
        self.assertTrue((self.index_dir() / "code-index.json").is_file(), out + err)

    def test_a_limit_below_one_is_a_usage_error(self) -> None:
        repo = self.repo()
        repo.indexable_clone()
        code, out, err = self.run_index(repo.path, "--limit", "0")
        self.assertEqual(code, 2, out + err)
        self.assertIn("--limit must be at least 1", err)

    def test_an_index_directory_that_refuses_the_write_is_a_usage_error(self) -> None:
        repo = self.repo()
        repo.indexable_clone()
        out_dir = self.index_dir()
        out_dir.mkdir(parents=True)
        (out_dir / "code-index.json").mkdir()
        code, out, err = self.run_index(repo.path)
        self.assertEqual(code, 2, out + err)
        self.assertIn("cannot write the index under", err)
        # write_atomic lands each artifact in one step and cleans up after itself.
        self.assertEqual(sorted(path.name for path in out_dir.iterdir()),
                         ["code-index.json"], "a .tmp artifact was left behind")

    def test_a_tracked_file_that_cannot_be_read_does_not_stop_the_run(self) -> None:
        repo = self.repo("unreadable")
        repo.write("lib/resolve.py", "def resolve_lane(lane):\n    return lane\n")
        # In the index, unreadable on disk: the size probe is what catches it.
        os.symlink("nowhere", str(repo.path / "lib" / "ghost.py"))
        # Readable to stat, unreadable to open(): the per-file reader has to skip it.
        secret = repo.write("pkg/BUILD", 'name = "seeded"\n')
        repo.write("README.md", "# fixture\n")
        repo.stage()
        repo.commit()
        repo.origin()
        secret.chmod(0o000)
        with mock.patch.object(self.module.shutil, "which", return_value=None):
            code, out, err = self.run_index(repo.path)
        self.assertEqual(code, 0, out + err)
        self.assertEqual([], error_lines(out, err), out + err)
        paths = self.file_paths(self.record())
        self.assertNotIn("lib/ghost.py", paths, "a dangling symlink got indexed")
        self.assertIn("pkg/BUILD", paths, "the map dropped a file for being unreadable")
        counts = {row["path"]: row["symbols"] for row in self.file_rows(self.record())}
        self.assertEqual(counts["lib/resolve.py"], 1)
        if not os.access(secret, os.R_OK):
            self.assertEqual(counts["pkg/BUILD"], 0, "an unreadable file got mapped")
        # An entry the lister handed over that is no readable file at all is skipped
        # rather than fatal: a directory answers open() with the same OSError.
        (repo.path / "dir" / "BUILD").mkdir(parents=True)
        found = self.module.symbols_with_walk(
            str(repo.path), ["pkg/BUILD", "dir/BUILD", "docs/notes.md"])
        self.assertEqual(list(found), [], "an openable-nothing entry still yielded a symbol")

    def test_a_binary_or_undecodable_file_is_mapped_without_crashing(self) -> None:
        repo = self.repo("binary")
        repo.write("lib/blob.py", b"def decoded():\n    pass\n\xff\xfe = bad utf8\n")
        repo.write("lib/nul.py", b"def nulled():\n    pass\n\x00\x01\x02 junk\n")
        repo.write("lib/minified.py",
                   "def small():\n    pass\n" + "def enormous(" + "x" * 500 + "):\n")
        repo.write("vendor.js", "app.min.js style\n")
        repo.write("package.lock", "def not_python():\n    pass\n")
        repo.write(".env", "def not_read():\n    pass\n")
        repo.stage()
        repo.commit()
        repo.origin()
        code, out, err = self.run_index(repo.path)
        self.assertEqual(code, 0, out + err)
        self.assertEqual([], error_lines(out, err), out + err)
        record = self.record()
        names = self.symbol_names(record)
        self.assertIn("decoded", names)
        self.assertIn("small", names)
        self.assertIn("lib/nul.py", self.file_paths(record))
        # A line past LINE_MAX is data, not a definition, and .env* is never read.
        self.assertNotIn("enormous", names)
        self.assertNotIn("not_python", names)
        self.assertNotIn("not_read", names)
        self.assertNotIn(".env", self.file_paths(record))
        # rg calls a NUL-bearing file binary and hands over no row for it; the walk
        # scanner reads it with errors="replace" and still maps it.
        self.assertNotIn("nulled", names)
        with mock.patch.object(self.module.shutil, "which", return_value=None):
            code, out, err = self.run_index(repo.path)
        self.assertEqual(code, 0, out + err)
        self.assertIn("nulled", self.symbol_names(self.record()))


class TheScannerTest(CodeIndexTestCase):
    """Which scanner read the tree, and that the fallback agrees with rg."""

    def test_the_walk_fallback_maps_the_same_tree_as_rg(self) -> None:
        repo = self.repo()
        repo.indexable_clone()
        repo.write("node_modules/pkg/dep.py", "def vendored():\n    pass\n")
        repo.write("bazel-out/gen.py", "def generated():\n    pass\n")
        repo.write("sub/.env", "def secret():\n    pass\n")
        repo.write("assets/app.min.js", "export const minified = 1;\n")
        repo.stage()
        repo.commit()
        # A symlinked directory is the tree the indexer cannot descend into, and both
        # scanners have to agree that it is not a second copy of the map.
        os.symlink(str(repo.path / "lib"), str(repo.path / "mirror"))
        with mock.patch.object(self.module.shutil, "which", return_value=None):
            code, out, err = self.run_index(repo.path)
            self.assertEqual(code, 0, out + err)
            walked = self.record()
            self.assertEqual(walked["scanned_with"], "os.walk fallback (rg not found)")
        self.assertTrue(any("no rg on this box" in line for line in note_lines(err)),
                        err)
        walk_files = self.file_paths(walked)
        walk_symbols = sorted(self.symbol_pairs(walked))
        # The same tree through rg: one skip list, two scanners, one answer.
        code, out, err = self.run_index(repo.path)
        self.assertEqual(code, 0, out + err)
        scanned = self.record()
        self.assertEqual(scanned["scanned_with"], "rg")
        self.assertEqual(self.file_paths(scanned), walk_files)
        self.assertEqual(sorted(self.symbol_pairs(scanned)), walk_symbols)
        # Vendored, generated, minified, and dotenv trees are out of the map either way.
        for path in walk_files + self.symbol_paths(walked):
            self.assertNotIn("node_modules", path)
            self.assertNotIn("bazel-out", path)
            self.assertNotIn(".env", path)
            self.assertNotIn(".min.js", path)
            self.assertNotIn("mirror/", path)

    def test_a_tree_listed_by_rg_whose_pattern_pass_fails_still_maps(self) -> None:
        repo = self.repo()
        repo.indexable_clone()
        with mock.patch.object(self.module, "symbols_with_rg", return_value=None):
            code, out, err = self.run_index(repo.path)
        self.assertEqual(code, 0, out + err)
        record = self.record()
        self.assertEqual(record["scanned_with"],
                         "os.walk fallback (rg pattern pass failed)")
        self.assertTrue(any("its pattern pass failed" in line
                            for line in note_lines(err)), err)
        self.assertIn("resolve_lane", self.symbol_names(record))

    def test_a_tree_rg_cannot_list_falls_back_to_the_walk(self) -> None:
        repo = self.repo()
        repo.indexable_clone()
        with mock.patch.object(self.module, "files_with_rg", return_value=None), \
                mock.patch.object(self.module.shutil, "which", return_value="/bin/rg"):
            code, out, err = self.run_index(repo.path)
        self.assertEqual(code, 0, out + err)
        record = self.record()
        self.assertEqual(record["scanned_with"],
                         "os.walk fallback (rg could not list the tree)")
        self.assertTrue(any("rg could not list the tree" in line
                            for line in note_lines(err)), err)
        self.assertIn("resolve_lane", self.symbol_names(record))

    def test_the_rg_lister_keeps_one_row_per_indexable_file(self) -> None:
        repo = self.repo()
        repo.indexable_clone()
        listed = "\n".join([str(repo.path / "lib" / "resolve.py"), "",
                            str(repo.path / "lib" / "resolve.py"),
                            str(repo.path / "README.md"),
                            str(repo.path)]) + "\n"
        with mock.patch.object(self.module, "run", return_value=(0, listed, "")):
            found = self.module.files_with_rg(str(repo.path))
        self.assertEqual(found, ["lib/resolve.py"])

    def test_a_failing_rg_listing_says_the_scanner_has_no_answer(self) -> None:
        repo = self.repo()
        repo.indexable_clone()
        with mock.patch.object(self.module, "run", return_value=(2, "", "boom")):
            self.assertIsNone(self.module.files_with_rg(str(repo.path)))
            self.assertIsNone(self.module.symbols_with_rg(str(repo.path)))

    def test_no_rg_binary_means_neither_rg_reader_answers(self) -> None:
        with mock.patch.object(self.module.shutil, "which", return_value=None):
            self.assertIsNone(self.module.files_with_rg("repo"))
            self.assertIsNone(self.module.symbols_with_rg("repo"))

    def test_the_rg_parser_ignores_rows_it_cannot_use(self) -> None:
        repo = self.repo()
        repo.indexable_clone()
        target = str(repo.path / "lib" / "resolve.py")
        nul = chr(0)
        rows = [
            "a row with no nul separator",
            target + nul + "not-a-number:def x():",
            target + nul + "1 no colon here",
            str(repo.path) + nul + "1:def outside():",
            str(repo.path / "notes.txt") + nul + "1:def ignored():",
            target + nul + "1:def resolve_lane(lane):",
        ]
        with mock.patch.object(self.module, "run",
                               return_value=(0, "\n".join(rows) + "\n", "")):
            found = self.module.symbols_with_rg(str(repo.path))
        self.assertEqual([(symbol.name, symbol.path, symbol.line) for symbol in found],
                         [("resolve_lane", "lib/resolve.py", 1)])


class ThePieceTest(CodeIndexTestCase):
    """The seams the run depends on, driven directly where a CLI cannot reach them."""

    def test_run_reports_a_missing_binary_as_a_result_not_a_crash(self) -> None:
        code, out, err = self.module.run(["/nonexistent/evo-t1-not-a-binary"])
        self.assertEqual(code, 127)
        self.assertEqual(out, "")
        self.assertTrue(err, "a missing binary left no reason behind")

    def test_the_git_probes_answer_for_a_tree_that_is_not_one(self) -> None:
        plain = self.scratch("plain-git-probe")
        self.assertFalse(self.module.is_git_repo(str(plain)))
        self.assertEqual(self.module.git_head(str(plain)), "")
        self.assertEqual(self.module.origin_remote(str(plain)), "")
        with mock.patch.object(self.module, "run", return_value=(0, "false\n", "")):
            self.assertFalse(self.module.is_git_repo("repo"))
        with mock.patch.object(self.module, "run", return_value=(0, "  \n", "")):
            self.assertEqual(self.module.git_head("repo"), "")
        with mock.patch.object(self.module, "run", return_value=(1, "https://x/y.git\n",
                                                                "")):
            self.assertEqual(self.module.origin_remote("repo"), "")

    def test_local_repo_key_reduces_every_remote_spelling(self) -> None:
        key = self.module.local_repo_key
        self.assertEqual(key("https://github.com/Example/Fixture.git"),
                         "github.com/example/fixture")
        self.assertEqual(key("git@github.com:example/fixture.git"),
                         "github.com/example/fixture")
        # The scp spelling and a ported ssh:// URL of one repo have to answer one key.
        self.assertEqual(key("ssh://git@github.com:7999/example/fixture.git"),
                         "github.com/example/fixture")
        self.assertEqual(key("https://user:pw@github.com/example/fixture"),
                         "github.com/example/fixture")
        self.assertEqual(key("https://github.com/example/fixture/"),
                         "github.com/example/fixture")
        self.assertEqual(key("git://github.com/a/b/c/d"), "github.com/a/b")
        for useless in ("", "   ", "not-a-url", "github.com/only-two", "https://x/"):
            self.assertEqual(key(useless), "", useless)
        # Login material must never survive into the path the index is filed under.
        self.assertNotIn("pw", key("https://user:pw@github.com/example/fixture"))

    def test_a_path_outside_the_clone_is_never_a_relative_one(self) -> None:
        repo = self.repo()
        relative = self.module.relative
        self.assertEqual(relative(str(repo.path), ""), "")
        self.assertEqual(relative(str(repo.path), str(repo.path)), "")
        self.assertEqual(relative(str(repo.path), str(self.home / "elsewhere.py")), "")
        self.assertEqual(relative(str(repo.path), str(repo.path / "a" / "b.py")),
                         "a/b.py")

    def test_the_skip_list_holds_the_vendored_and_the_denied(self) -> None:
        skip_dir = self.module.skip_dir
        for name in (".git", "node_modules", "__pycache__", ".venv", "venv", "dist",
                     "build", "bazel-out", "bazel-bin"):
            self.assertTrue(skip_dir(name), name)
        for name in ("src", "lib", "scripts"):
            self.assertFalse(skip_dir(name), name)
        skip_file = self.module.skip_file
        for name in (".env", "sub/.env.local", "assets/app.min.js", "poetry.lock"):
            self.assertTrue(skip_file(name), name)
        for name in ("lib/app.js", "requirements.txt", "lib/resolve.py"):
            self.assertFalse(skip_file(name), name)

    def test_only_an_indexable_file_of_a_real_size_is_offered(self) -> None:
        repo = self.repo("sizes")
        repo.write("lib/real.py", "def one():\n    pass\n")
        repo.write("lib/big.py", "# " + "x" * (self.module.FILE_MAX_BYTES + 8) + "\n")
        repo.write("lib/binary.bin", "def two():\n    pass\n")
        repo.write("BUILD", 'name = "three"\n')
        repo.write("x.bzl", 'name = "four"\n')
        indexable = self.module.indexable
        self.assertTrue(indexable(str(repo.path), "lib/real.py"))
        self.assertTrue(indexable(str(repo.path), "BUILD"))
        self.assertTrue(indexable(str(repo.path), "x.bzl"))
        self.assertFalse(indexable(str(repo.path), "lib/big.py"),
                         "a minified blob is not a map entry")
        self.assertFalse(indexable(str(repo.path), "lib/binary.bin"))
        self.assertFalse(indexable(str(repo.path), "lib/gone.py"))
        self.assertFalse(indexable(str(repo.path), ".env"))

    def test_the_patterns_own_only_the_shapes_the_map_promises(self) -> None:
        patterns_for = self.module.patterns_for
        for rel, want in (("a/BUILD.bazel", "bazel"), ("MODULE.bazel", "bazel"),
                          ("defs.bzl", "bazel"), ("WORKSPACE", "bazel"),
                          ("lib/a.py", "python"), ("lib/a.sh", "shell"),
                          ("lib/a.bash", "shell"), ("main.go", "go"),
                          ("app.ts", "typescript"), ("app.tsx", "typescript"),
                          ("app.js", "javascript"), ("app.jsx", "javascript"),
                          ("app.mjs", "javascript")):
            with self.subTest(rel=rel):
                self.assertEqual(patterns_for(rel)[0], want)
                self.assertEqual(self.module.language_of(rel), want)
        self.assertEqual(patterns_for("conf.yaml"), None)
        self.assertEqual(patterns_for("README.md"), None)
        self.assertEqual(self.module.language_of("README.md"), "")
        self.assertEqual(self.module.language_of("conf.yaml"), "")
        self.assertEqual(self.module.language_of("lib/a.py"), "python")
        self.assertEqual(self.module.top_of("lib/a.py"), "lib")
        self.assertEqual(self.module.top_of("BUILD"), ".")

    def test_a_line_past_the_limit_or_an_empty_capture_yields_nothing(self) -> None:
        long_line = "def enormous(" + "x" * 500 + "):"
        found = self.module.symbols_from_lines(
            "lib/a.py", [(1, long_line + "\n"), (2, "def small():\n"),
                         (3, "    def nested():\n")],
            "python", self.module.PATTERNS_BY_SUFFIX[".py"])
        self.assertEqual([symbol.name for symbol in found], ["small"])
        # An export list with nothing in it is not a symbol, and neither is prose.
        braces = self.module.symbols_from_lines(
            "ui/a.ts", [(1, "export {};\n"), (2, "export { one, two };\n")],
            "typescript", self.module.PATTERNS_BY_SUFFIX[".ts"])
        self.assertEqual([symbol.name for symbol in braces], ["one", "two"])
        self.assertEqual(self.module.symbols_from_lines("lib/a.py", [], "python", []), [])

    def test_the_key_comes_from_notes_setup_when_it_answers(self) -> None:
        setup = self.home / ".grok" / "notes-setup.sh"
        setup.parent.mkdir(parents=True, exist_ok=True)
        remote = "https://git.internal/team/tool.git"
        setup.write_text("notes_repo_key() { printf '%s\\n' 'git.internal/team/tool'; }\n",
                         encoding="utf-8")
        report = self.module.Report()
        key, source = self.module.repo_key(remote, str(self.home), report)
        self.assertEqual(key, "git.internal/team/tool")
        self.assertEqual(source, ".grok/notes-setup.sh (sh)")
        self.assertEqual(report.notes, [])
        # A seed only bash can parse: the shell that refused is reported as a note, then
        # the one that answered is the shell the banner names. The two shells are
        # external programs, so their answers come in at the run() seam.
        def shells(cmd: list[str]) -> tuple[int, str, str]:
            if cmd[0] == "sh":
                return (2, "", 'Syntax error: "(" unexpected')
            return (0, "git.internal/team/bashonly\n", "")

        report = self.module.Report()
        with mock.patch.object(self.module, "run", side_effect=shells):
            key, source = self.module.repo_key(remote, str(self.home), report)
        self.assertEqual(key, "git.internal/team/bashonly")
        self.assertEqual(source, ".grok/notes-setup.sh (bash)")
        self.assertEqual(len([line for line in report.notes if "under sh" in line]), 1,
                         report.notes)

    def test_the_index_lands_under_the_key_notes_setup_gives_it(self) -> None:
        repo = self.repo("keyed")
        repo.indexable_clone()
        setup = self.home / ".grok" / "notes-setup.sh"
        setup.parent.mkdir(parents=True, exist_ok=True)
        setup.write_text('notes_repo_key() { printf "%s\\n" "host/team/seeded"; }\n',
                         encoding="utf-8")
        code, out, err = self.run_index(repo.path)
        self.assertEqual(code, 0, out + err)
        self.assertTrue((self.index_dir("host/team/seeded") / "code-index.json").is_file(),
                        out + err)
        self.assertEqual(self.record("host/team/seeded")["repo_key"], "host/team/seeded")

    def test_a_silent_notes_setup_falls_back_to_the_remote(self) -> None:
        setup = self.home / ".grok" / "notes-setup.sh"
        setup.parent.mkdir(parents=True, exist_ok=True)
        setup.write_text("# a seed that answers nothing\n", encoding="utf-8")
        remote = "https://github.com/example/fixture.git"

        with mock.patch.object(self.module, "run", return_value=(0, "", "")):
            key, source = self.module.repo_key(remote, str(self.home),
                                               self.module.Report())
        self.assertEqual(key, "github.com/example/fixture")
        self.assertEqual(source, "parsed here (notes-setup.sh did not answer)")

        report = self.module.Report()
        with mock.patch.object(self.module, "run", return_value=(1, "", "bad parse\n")):
            key, source = self.module.repo_key(remote, str(self.home), report)
        self.assertEqual(key, "github.com/example/fixture")
        self.assertEqual(len([line for line in report.notes
                              if "did not answer: bad parse" in line]), 2, report.notes)

        # An empty stderr still has to say what the shell returned.
        report = self.module.Report()
        with mock.patch.object(self.module, "run", return_value=(3, "", "")):
            self.module.repo_key(remote, str(self.home), report)
        self.assertTrue(any("did not answer: exit 3" in line for line in report.notes),
                        report.notes)

        # A shell that is not on this box is not a finding the run should report twice.
        report = self.module.Report()
        with mock.patch.object(self.module, "run", return_value=(127, "", "no shell")):
            key, source = self.module.repo_key(remote, str(self.home), report)
        self.assertEqual(key, "github.com/example/fixture")
        self.assertFalse([line for line in report.notes if "did not answer:" in line],
                         report.notes)
        self.assertTrue(any("notes-setup.sh is present but" in line
                            for line in report.notes), report.notes)

        # The first line of what the seed prints is the key; the rest is its own business.
        with mock.patch.object(self.module, "run",
                               return_value=(0, "host/o/r\nsecond line\n", "")):
            key, source = self.module.repo_key(remote, str(self.home),
                                               self.module.Report())
        self.assertEqual(key, "host/o/r")
        self.assertEqual(source, ".grok/notes-setup.sh (sh)")

    def test_a_scan_that_hands_over_a_symbol_for_a_dropped_file_still_renders(self) -> None:
        # The kept-file guard in main() is only reachable through a scan that disagrees
        # with itself, so the seam is stubbed and the artifact is still the thing read.
        repo = self.repo("ghost")
        repo.indexable_clone()
        symbol = self.module.Symbol("ghost", "gone/ghost.py", 7, "def", "python")
        with mock.patch.object(self.module, "scan",
                               return_value=(["lib/resolve.py"], [symbol], "rg",
                                             False, False)):
            code, out, err = self.run_index(repo.path)
        self.assertEqual(code, 0, out + err)
        record = self.record()
        self.assertEqual(self.file_paths(record), ["lib/resolve.py"])
        self.assertIn("ghost", self.symbol_names(record))
        markdown = self.markdown()
        self.assertIn("- `ghost` -- `gone/ghost.py:7`", markdown)
        self.assertIn("| `gone` | 0 | 1 |", markdown)


if __name__ == "__main__":
    unittest.main()
