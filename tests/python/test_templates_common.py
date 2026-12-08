#!/usr/bin/env python3
"""Unit tests for the one seeded helper no other suite runs.

`//tests:py_coverage` bills a statement only when the interpreter reports it
executed, and it discovers its suites from `tests/python/test_*.py`
(tests/coverage/py_cov.sh). Bats bills nothing to it, so a helper program that
only a `.bats` file drives sits in py_report.py's "never executed by any suite"
bucket and fails the seeded floor py_cov.sh now decides over
`--expect templates/common`.

Five of the six helpers under templates/common/ are driven by
tests/python/test_skill_helpers.py. This module drives the sixth,
reflect-and-evolve.session_signals.py, the session-friction ranker the
/reflect-and-evolve skill ships. It is driven the way a workspace invokes it --
`main(argv)`, and once through its `__main__` guard -- plus the pure readers
that fold one session's two JSON documents into one ranked row.

Two seams are left alone on purpose. The program reads only `summary.json` and
`signals.json` and never a transcript, so every fixture here is two files in a
scratch store; and `run()` is handed its `now`, so the age column and the
`--since` window are pinned to a clock the test owns rather than to this
machine. Anything dated against that clock is built by iso(), never written as
a literal, or the window would drift with the calendar.

Run: bazelisk test //tests:py_coverage
(or: python3 -m unittest discover -s tests/python -p 'test_*.py' -t .)
"""

from __future__ import annotations

import contextlib
import importlib.abc
import importlib.util
import io
import json
import os
import pathlib
import sys
import tempfile
import types
import unittest
from datetime import datetime, timedelta, timezone
from typing import Union

REPO_ROOT = pathlib.Path(__file__).resolve().parents[2]
HELPERS = REPO_ROOT / "templates" / "common"

PROGRAM = "reflect-and-evolve.session_signals.py"
MODULE_NAME = "reflect_session_signals"

# The payload group //tests:py_coverage has to carry for this file to arrive in
# the runfiles tree at all. An absent helper under `bazelisk test` is that
# missing data edge, not a broken program, so it fails there and names the
# label; out of Bazel the same tree may simply lack the payload, and that is a
# skip. The same rule tests/python/test_skill_helpers.py applies to its five.
PAYLOAD_LABEL = "//templates/common:payload"

# Every helper the payload ships, and the suite that drives it. py_cov.sh decides
# the floor per directory and already passes --expect templates/common, so this
# group is inside the denominator: a seventh .py has to be driven by one of these
# two suites, or py_report.py bills it never executed by any suite and the seeded
# floor fails it.
SHIPPED_HELPERS = {
    "ez-bazel-first.glob_budget.py": "test_skill_helpers.py",
    "ez-bazel-first.owned_files_check.py": "test_skill_helpers.py",
    "ez-code-index.code_index.py": "test_skill_helpers.py",
    "ez-micro-plan.plan_check.py": "test_skill_helpers.py + test_templates_common.py",
    "ez-strong-types.type_baseline.py": "test_skill_helpers.py",
    PROGRAM: "test_templates_common.py",
}

# A store fixture the program can be pointed at without touching anyone's
# profile home. The escaped directory name is spelled out here so the layout
# this suite writes is asserted, not produced by the function under test.
FIXTURE_REPO = "/fixture/repo"
FIXTURE_STORE_NAME = "%2Ffixture%2Frepo"

JsonValue = Union["JsonDict", "JsonArray", str, int, float, bool, None]
JsonDict = dict[str, "JsonValue"]
JsonArray = list["JsonValue"]

# The clock every age and window assertion is taken against.
NOW = datetime(2026, 1, 15, 12, 0, 0, tzinfo=timezone.utc)


def iso(moment: datetime) -> str:
    """One timestamp in the shape the store writes, which the parser must accept."""
    return moment.strftime("%Y-%m-%dT%H:%M:%SZ")


def load_program() -> types.ModuleType:
    """Import the helper by path, as the CLI that runs it would."""
    path = HELPERS / PROGRAM
    if not path.is_file():
        message = ("%s is not in the tree; //tests:py_coverage needs data = [%s]"
                   % (PROGRAM, PAYLOAD_LABEL))
        if os.environ.get("TEST_TMPDIR"):
            # py_cov.sh only sets TEST_TMPDIR under `bazelisk test`. A skip there
            # would bill nothing and still print ok, which is the gate that
            # measures nothing; out of Bazel the tree may simply lack the payload.
            raise RuntimeError(message)
        raise unittest.SkipTest(message)
    spec = importlib.util.spec_from_file_location(MODULE_NAME, path)
    if spec is None or spec.loader is None:
        raise RuntimeError("cannot load %s" % path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[MODULE_NAME] = module
    spec.loader.exec_module(module)
    return module


def load_helper(file_name: str, module_name: str) -> types.ModuleType:
    """Import one sibling payload helper by path, the way its own CLI does.

    The plan checker ships the same width fallback this program does, and a constant can
    only be held against a seam that really arrives beside it: both ride
    //templates/common:payload, so the pair lands in the runfiles tree together.
    """
    path = HELPERS / file_name
    if not path.is_file():
        raise RuntimeError("%s is not in the tree; //tests:py_coverage needs data = [%s]"
                           % (file_name, PAYLOAD_LABEL))
    spec = importlib.util.spec_from_file_location(module_name, path)
    if spec is None or spec.loader is None:
        raise RuntimeError("cannot load %s" % path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[module_name] = module
    spec.loader.exec_module(module)
    return module


def load_as_cli(argv: list[str]) -> tuple[int, str, str]:
    """Run the file the way `python3 reflect-and-evolve.session_signals.py` does.

    `__name__` is `"__main__"`, so the module's own guard body runs and its
    `sys.exit(main(sys.argv[1:]))` is the status the process leaves behind. The
    module is deliberately not registered under the `"__main__"` name: that slot
    belongs to whoever started the interpreter.
    """
    path = HELPERS / PROGRAM
    if not path.is_file():
        raise RuntimeError("%s is not in the tree; //tests:py_coverage needs "
                           "data = [%s]" % (PROGRAM, PAYLOAD_LABEL))
    spec = importlib.util.spec_from_file_location("__main__", path)
    if spec is None or spec.loader is None:
        raise RuntimeError("cannot load %s" % path)
    module = importlib.util.module_from_spec(spec)
    return exec_under_cli_argv(spec.loader, module, list(argv))


# spec.loader is declared as the importlib.abc.Loader ABC, which is exactly the
# surface this helper uses (exec_module and nothing else), so the parameter takes
# that rather than the concrete SourceFileLoader the spec_from_file_location
# factory happens to hand back.
def exec_under_cli_argv(loader: importlib.abc.Loader,
                        module: types.ModuleType,
                        argv: list[str]) -> tuple[int, str, str]:
    """Execute one module body under the CLI's argv, and report its exit status."""
    saved = (sys.argv, sys.stdout, sys.stderr)
    out, err = io.StringIO(), io.StringIO()
    sys.argv = [PROGRAM, *argv]
    try:
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            try:
                loader.exec_module(module)
                code = 0
            except SystemExit as exc:  # the guard body, or a parser.error refusal
                # CPython turns a SystemExit that carries a message into status 1.
                code = exc.code if isinstance(exc.code, int) else 1
    finally:
        sys.argv, sys.stdout, sys.stderr = saved
    return code, out.getvalue(), err.getvalue()


def call_main(module: types.ModuleType, argv: list[str]) -> tuple[int, str, str]:
    """Run the program's `main(argv)`, returning (exit code, stdout, stderr)."""
    saved = (sys.argv, sys.stdout, sys.stderr)
    out, err = io.StringIO(), io.StringIO()
    sys.argv = [PROGRAM, *argv]
    try:
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            try:
                code = int(module.main(argv))
            except SystemExit as exc:  # parser.error refuses a bad flag
                code = exc.code if isinstance(exc.code, int) else 1
    finally:
        sys.argv, sys.stdout, sys.stderr = saved
    return code, out.getvalue(), err.getvalue()


def call_run(module: types.ModuleType, home: str, repo: str,
             **flags: int | datetime | list[str] | None) -> tuple[int, str, str]:
    """Drive `run()` on its own clock, which is what pins the age column."""
    limit = flags.pop("limit", 20)
    since_days = flags.pop("since", 90)
    as_json = flags.pop("as_json", False)
    now = flags.pop("now", NOW)
    stores = flags.pop("stores", None)
    if flags:
        raise AssertionError("unknown flags: %s" % sorted(flags))
    out, err = io.StringIO(), io.StringIO()
    code = module.run(home, repo, limit, since_days, as_json, out, err, now, stores)
    return int(code), out.getvalue(), err.getvalue()


def documents(summary: JsonDict | None = None,
              signals: JsonDict | None = None) -> dict[str, str]:
    """The two JSON documents of one session, each absent unless it was given.

    Absent and unparsable are different skips the program answers differently, so
    a fixture has to be able to leave a file out rather than write an empty one.
    """
    written: dict[str, str] = {}
    if summary is not None:
        written["summary.json"] = json.dumps(summary)
    if signals is not None:
        written["signals.json"] = json.dumps(signals)
    return written


def error_lines(*texts: str) -> list[str]:
    """The `error:` lines the run printed, which is what its exit code answers to."""
    return [line for text in texts for line in text.splitlines()
            if line.startswith("error:")]


def warning_lines(*texts: str) -> list[str]:
    """The `warning:` lines, one per session the sweep skipped."""
    return [line for text in texts for line in text.splitlines()
            if line.startswith("warning:")]


class SessionSignalsTest(unittest.TestCase):
    """One scratch profile home per test, so no run reads a real session store."""

    module: types.ModuleType

    @classmethod
    def setUpClass(cls) -> None:
        cls.module = load_program()

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="evo-t1-session-signals-")
        self.addCleanup(self._tmp.cleanup)
        self.home = pathlib.Path(self._tmp.name) / "home"
        self.home.mkdir()

    def scratch_file(self, name: str, body: str) -> pathlib.Path:
        path = pathlib.Path(self._tmp.name) / name
        path.write_text(body, encoding="utf-8")
        return path

    def store(self) -> pathlib.Path:
        store = self.home / "sessions" / FIXTURE_STORE_NAME
        store.mkdir(parents=True, exist_ok=True)
        return store

    def add(self, sid: str, summary: JsonDict | None = None,
            signals: JsonDict | None = None,
            extra: dict[str, str] | None = None) -> pathlib.Path:
        """Create one session directory from the documents the caller named."""
        session = self.store() / sid
        session.mkdir(parents=True, exist_ok=True)
        for filename, body in {**documents(summary, signals), **(extra or {})}.items():
            (session / filename).write_text(body, encoding="utf-8")
        return session

    def cli(self, *argv: str) -> tuple[int, str, str]:
        return call_main(self.module, ["--home", str(self.home),
                                       "--repo", FIXTURE_REPO, *argv])

    def sweep(self, **flags: int | datetime | list[str] | None) -> tuple[int, str, str]:
        return call_run(self.module, str(self.home), FIXTURE_REPO, **flags)

    def pin_home(self, value: str) -> None:
        """Say what `~` means for this test, and put it back afterwards.

        seeded_copy_warning() asks the environment which profile home this run sits in, so a
        test that names a seeded copy has to supply the answer rather than borrow the
        machine's: expanduser hands back `/` for an empty HOME and a literal `~` for a uid the
        image's passwd file does not list, which is how one assertion can be green on a seeded
        workspace and red on the CI image.
        """
        saved_home = os.environ.get("HOME")

        def restore_home() -> None:
            if saved_home is None:
                os.environ.pop("HOME", None)
            else:
                os.environ["HOME"] = saved_home

        self.addCleanup(restore_home)
        os.environ["HOME"] = value

    def pin_profile_home(self) -> str:
        """Pin HOME to a fresh absolute directory inside this test's own tmp dir."""
        home = str(pathlib.Path(self._tmp.name) / "profile-home")
        pathlib.Path(home).mkdir(parents=True, exist_ok=True)
        self.pin_home(home)
        return home

    @staticmethod
    def seeded_copy(home: str, subdir: str = ".coder") -> str:
        """The path the sweeper seed lays in one skill home, rooted at `home`.

        Spelled the way templates/common/reflect-sweeper-seed.sh.tftpl spells it, because a
        fixture that names a file no seeder writes would keep passing if the seed moved.
        """
        return os.path.join(home, subdir, "skills", "reflect-and-evolve",
                            "scripts", "session_signals.py")

    # -- the table and its ranking -------------------------------------------

    def test_the_frictioniest_session_is_ranked_first(self) -> None:
        self.add("aaaa1111-deadbeef",
                 {"generated_title": "wire the lane", "num_messages": 4,
                  "last_active_at": iso(NOW - timedelta(minutes=30))},
                 {"turnCount": 9, "toolCallCount": 12, "toolFailureCount": 3,
                  "errorCount": 1, "regenerationCount": 1, "compactionCount": 2,
                  "contextWindowUsage": 42})
        self.add("bbbb2222-deadbeef",
                 {"generated_title": "quiet run",
                  "last_active_at": iso(NOW - timedelta(minutes=5))},
                 {"turnCount": 2, "toolCallCount": 1})
        code, out, err = self.sweep()
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        lines = out.splitlines()
        self.assertEqual("== session signals ==", lines[0])
        # score = 2*toolfail + 2*errors + regen + compaction, so 12 against 0.
        self.assertTrue(lines[1].startswith("aaaa1111"), lines[1])
        self.assertTrue(lines[2].startswith("bbbb2222"), lines[2])
        self.assertIn("wire the lane", lines[1])
        self.assertIn("42%", lines[1])
        self.assertIn("30m", lines[1], "half an hour on the pinned clock")
        self.assertIn("summary: 2 ok, 0 warnings, 0 failed", out)

    def test_the_limit_keeps_the_top_rows_and_notes_the_rest(self) -> None:
        for index in range(3):
            self.add("f000000%d-deadbeef" % index,
                     {"last_active_at": iso(NOW - timedelta(minutes=index))},
                     {"toolFailureCount": index})
        code, out, err = self.sweep(limit=2)
        self.assertEqual(code, 0, out + err)
        self.assertEqual(2, len([line for line in out.splitlines()
                                 if line.startswith("f000000")]), out)
        self.assertIn("note: showing 2 of 3 sessions read; raise --limit for the rest", out)
        self.assertNotIn("f0000000", out, "the frictionless session is the one cut")

    def test_json_mode_keeps_stdout_machine_readable(self) -> None:
        self.add("cccc3333-deadbeef",
                 {"generated_title": "one",
                  "last_active_at": iso(NOW - timedelta(hours=5))},
                 {"turnCount": 3, "toolCallCount": 4, "toolFailureCount": 1})
        self.add("dddd4444-deadbeef")  # neither document: skipped, and it says so
        code, out, err = self.sweep(as_json=True)
        self.assertEqual(code, 0, out + err)
        record = json.loads(out)
        self.assertEqual("cccc3333", record["sid"])
        self.assertEqual(3, record["turns"])
        self.assertEqual(1, record["toolfail"])
        self.assertIsNone(record["ctx%"])
        self.assertEqual("5h", record["age"])
        # The prose moves to stderr so stdout stays one object per line.
        self.assertIn("summary: 1 ok, 1 warnings, 0 failed", err)
        self.assertIn("warning: dddd4444 has no readable summary.json or "
                      "signals.json, skipped", err)
        self.assertNotIn("== session signals ==", out)

    def test_a_store_that_does_not_exist_is_a_note_not_a_failure(self) -> None:
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertIn("note: no sessions for %s" % FIXTURE_REPO, out)
        self.assertNotIn("== session signals ==", out, "no rows, so no table")
        self.assertIn("summary: 0 ok, 0 warnings, 0 failed", out)

    def test_a_store_that_cannot_be_read_fails_the_run(self) -> None:
        (self.home / "sessions").mkdir()
        (self.home / "sessions" / FIXTURE_STORE_NAME).write_text(
            "not a directory\n", encoding="utf-8")
        code, out, err = self.sweep()
        # A store that exists and will not open is a failure of that store, not
        # of the run, which is what read it and answered for it. Either way the
        # run answers non-zero: a sweep that could not read a store it was pointed
        # at has not answered the question it was asked.
        self.assertEqual(code, 1, out + err)
        self.assertTrue(error_lines(out, err), out + err)
        self.assertIn("cannot read", out)
        self.assertIn("summary: 0 ok, 0 warnings, 1 failed", out)

    def test_the_cli_guard_is_the_status_the_process_leaves_behind(self) -> None:
        self.add("eeee5555-deadbeef", {"generated_title": "guard"},
                 {"turnCount": 1})
        code, out, err = load_as_cli(["--home", str(self.home),
                                      "--repo", FIXTURE_REPO, "--json"])
        self.assertEqual(code, 0, out + err)
        self.assertEqual("guard", json.loads(out)["title"])
        self.assertIn("summary: 1 ok, 0 warnings, 0 failed", err)
        code, out, err = load_as_cli(["--home", str(self.home), "--limit", "0"])
        self.assertEqual(code, 2, out + err)
        self.assertIn("--limit must be at least 1", err)

    def test_a_limit_below_one_is_a_usage_error(self) -> None:
        code, out, err = self.cli("--limit", "0")
        self.assertEqual(code, 2, out + err)
        self.assertIn("--limit must be at least 1", err)

    def test_a_negative_window_is_a_usage_error(self) -> None:
        code, out, err = self.cli("--since", "-1")
        self.assertEqual(code, 2, out + err)
        self.assertIn("--since must be 0 or more days", err)

    def test_the_store_is_found_under_grok_home_and_the_cwd_by_default(self) -> None:
        # No --home and no --repo: the profile home comes from $GROK_HOME and the
        # repository from the working directory, which is the invocation the skill
        # documents, so it is the one a fixture has to prove.
        saved_cwd, saved_grok_home = os.getcwd(), os.environ.get("GROK_HOME")
        os.chdir(self._tmp.name)
        os.environ["GROK_HOME"] = str(self.home)

        def restore() -> None:
            # os.chdir is annotated NoReturn and environ assignment returns None,
            # so neither survives in an expression; cleanup runs them as statements.
            os.chdir(saved_cwd)
            if saved_grok_home is None:
                os.environ.pop("GROK_HOME", None)
            else:
                os.environ["GROK_HOME"] = saved_grok_home

        self.addCleanup(restore)
        cwd = os.getcwd()
        store = (self.home / "sessions" / cwd.replace("/", "%2F")
                 / "ffff6666-deadbeef")
        store.mkdir(parents=True)
        (store / "summary.json").write_text(
            json.dumps({"generated_title": "found by default"}), encoding="utf-8")
        (store / "signals.json").write_text(
            json.dumps({"turnCount": 1}), encoding="utf-8")
        code, out, err = call_main(self.module, [])
        self.assertEqual(code, 0, out + err)
        self.assertIn("found by default", out)
        self.assertIn("summary: 1 ok, 0 warnings, 0 failed", out)

    # -- the readers that fold two documents into one row ---------------------

    def test_a_document_that_is_not_a_json_object_is_no_document(self) -> None:
        load = self.module.load_json_object
        self.assertEqual(load(str(self.scratch_file("object.json", '{"a": 1}'))),
                         {"a": 1})
        for body in ("[1, 2]", '{"a"}', "42", "not json at all", ""):
            with self.subTest(body=body):
                self.assertIsNone(
                    load(str(self.scratch_file("bad.json", body))))
        self.assertIsNone(load(str(self.home / "absent.json")))

    def test_a_document_that_cannot_be_opened_is_a_failed_session(self) -> None:
        # A directory where a document belongs is an OSError, which the reader
        # refuses instead of reporting a session with nothing in it.
        unreadable = self.home / "signals.json"
        unreadable.mkdir()
        with self.assertRaises(self.module.ReadError):
            self.module.load_json_object(str(unreadable))

    def test_a_counter_that_is_not_a_plain_number_reads_as_zero(self) -> None:
        doc = {"flag": True, "count": 7, "whole": 3.0, "half": 2.5,
               "text": "9", "nothing": None}
        as_int = self.module.as_int
        self.assertEqual(as_int(doc, "flag"), 0, "a bool is not a counter")
        self.assertEqual(as_int(doc, "count"), 7)
        self.assertEqual(as_int(doc, "whole"), 3)
        self.assertEqual(as_int(doc, "half"), 0)
        self.assertEqual(as_int(doc, "text"), 0)
        self.assertEqual(as_int(doc, "nothing"), 0)
        self.assertEqual(as_int(doc, "absent"), 0)

    def test_a_number_that_cannot_be_a_finite_float_is_rejected(self) -> None:
        as_number = self.module.as_number
        self.assertIsNone(as_number(True))
        self.assertIsNone(as_number("12"))
        self.assertIsNone(as_number(None))
        self.assertIsNone(as_number(float("nan")))
        self.assertIsNone(as_number(float("inf")))
        self.assertIsNone(as_number(float("-inf")))
        self.assertIsNone(as_number(10 ** 400), "float() overflows on a wide int")
        self.assertEqual(as_number(12), 12.0)
        self.assertEqual(as_number(3.5), 3.5)

    def test_the_context_percent_prefers_the_stored_percent(self) -> None:
        as_pct = self.module.as_pct
        key = "contextWindowUsage"
        self.assertEqual(as_pct({key: 42.4}, key), 42)
        self.assertIsNone(as_pct({key: "wide"}, key))
        self.assertIsNone(as_pct({key: -3}, key))

    def test_the_context_percent_falls_back_to_the_token_pair(self) -> None:
        as_pct = self.module.as_pct
        self.assertEqual(as_pct({"contextTokensUsed": 30000,
                                 "contextWindowTokens": 120000},
                                "contextWindowUsage"), 25)
        for doc in ({}, {"contextTokensUsed": 1}, {"contextWindowTokens": 1},
                    {"contextTokensUsed": 0, "contextWindowTokens": 1},
                    {"contextTokensUsed": 1, "contextWindowTokens": 0},
                    {"contextTokensUsed": "x", "contextWindowTokens": 1}):
            with self.subTest(doc=doc):
                self.assertIsNone(as_pct(doc, "contextWindowUsage"))
        self.assertIsNone(
            as_pct({"contextTokensUsed": 1e308, "contextWindowTokens": 1.0},
                   "contextWindowUsage"),
            "a percent that overflows the row is a gap in the data, not a number")

    def test_every_timestamp_shape_the_store_writes_is_parsed(self) -> None:
        parse_time = self.module.parse_time
        self.assertIsNone(parse_time(""))
        self.assertIsNone(parse_time("   "))
        self.assertIsNone(parse_time("not a time"))
        for raw in ("2026-01-15T11:30:00.000Z", "2026-01-15T11:30:00z",
                    "2026-01-15T11:30:00", "2026-01-15T11:30", "2026-01-15",
                    "2026-01-15 11:30:00", "2026-01-15T11:30:00+02:00"):
            with self.subTest(raw=raw):
                when = parse_time(raw)
                self.assertIsNotNone(when)
                self.assertIsNotNone(when.tzinfo, "a naive row is read as UTC")
        # A shape that carries no offset becomes UTC; a stored offset is kept.
        self.assertEqual(parse_time("2026-01-15 11:30:00").utcoffset(),
                         timedelta(0))
        self.assertEqual(parse_time("2026-01-15T11:30:00+02:00").utcoffset(),
                         timedelta(hours=2))

    def test_the_age_column_uses_the_coarsest_unit_that_fits(self) -> None:
        age_text = self.module.age_text
        self.assertEqual(age_text(None, NOW), "-")
        self.assertEqual(age_text(NOW - timedelta(minutes=30), NOW), "30m")
        self.assertEqual(age_text(NOW - timedelta(hours=5), NOW), "5h")
        self.assertEqual(age_text(NOW - timedelta(days=3), NOW), "3d")
        self.assertEqual(age_text(NOW + timedelta(minutes=5), NOW), "0m",
                         "a store clock ahead of this one is not a negative age")

    def test_a_title_loses_control_characters_and_is_capped(self) -> None:
        clean_title = self.module.clean_title
        self.assertEqual(clean_title("wire\tthe\nlane"), "wire the lane")
        self.assertEqual(clean_title("  \x07\x7f  "), "-")
        self.assertEqual(clean_title(""), "-")
        long_title = clean_title("x" * 60)
        self.assertEqual(len(long_title), self.module.TITLE_MAX + 2)
        self.assertTrue(long_title.endswith(".."))

    def test_the_store_path_escapes_every_slash_in_the_repo(self) -> None:
        self.assertEqual(self.module.sessions_dir("/home/coder/.grok", "/a/b/c"),
                         "/home/coder/.grok/sessions/%2Fa%2Fb%2Fc")

    def test_a_row_scores_friction_and_falls_back_to_the_message_count(self) -> None:
        row = self.module.row_for(
            "ffff6666-deadbeef",
            {"num_messages": 11, "last_active_at": iso(NOW - timedelta(hours=1))},
            {"toolFailureCount": 2, "errorCount": 1, "regenerationCount": 3,
             "compactionCount": 4},
            NOW)
        self.assertEqual(row.sid, "ffff6666")
        self.assertEqual(row.turns, 11, "no turnCount, so num_messages stands in")
        self.assertEqual(row.score, 2 * 2 + 2 * 1 + 3 + 4)
        self.assertEqual(row.age, "1h")
        self.assertIsNone(row.ctx_pct, "neither the percent nor the token pair is there")
        bare = self.module.row_for("gggg7777-x", {}, {}, NOW)
        self.assertEqual(bare.turns, 0)
        self.assertEqual(bare.score, 0)
        self.assertEqual(bare.title, "-")
        self.assertEqual(bare.age, "-")

    def test_an_undated_session_sorts_after_a_dated_one_at_the_same_score(self) -> None:
        self.add("aaaa1111", {"last_active_at": iso(NOW - timedelta(days=2))},
                 {"toolFailureCount": 1})
        self.add("bbbb2222", {}, {"toolFailureCount": 1})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertLess(out.index("aaaa1111"), out.index("bbbb2222"),
                        "no timestamp sorts last at an equal score, not first")

    # -- what the sweep skips, and what it refuses to read --------------------

    def test_a_session_with_unreadable_documents_is_skipped_with_a_warning(self) -> None:
        self.add("aaaa1111")  # neither document present
        self.add("bbbb2222", {"generated_title": "signals only"})
        self.add("cccc3333", None, {"turnCount": 2})
        self.add("dddd4444", None, {}, extra={"summary.json": "{truncated"})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertEqual(len(warning_lines(out, err)), 4, out + err)
        # One store on the command line, so the sweeper names it once in the opening
        # `note: reading store` line and keeps the per-session skip line bare; the
        # suffix returns only when a second store makes it load-bearing, which is
        # what the two-store test below pins.
        self.assertIn("aaaa1111 has no readable summary.json or signals.json, "
                      "skipped", out)
        self.assertIn("bbbb2222 has no readable signals.json, "
                      "skipped", out)
        self.assertIn("cccc3333 has no readable summary.json, "
                      "skipped", out)
        self.assertIn("dddd4444 has no readable summary.json, "
                      "skipped", out,
                      "truncated JSON is that session's problem, not the run's")
        self.assertIn("summary: 0 ok, 4 warnings, 0 failed", out)

    def test_a_session_whose_file_cannot_be_opened_fails_that_session(self) -> None:
        # A directory where signals.json belongs is an OSError on open, which is
        # a failure of the run rather than a session missing its data.
        session = self.add("aaaa1111", {"generated_title": "one"}, {"turnCount": 1})
        (session / "signals.json").unlink()
        (session / "signals.json").mkdir()
        code, out, err = self.sweep()
        # A session this run could not read is a failure it has to report, so the
        # exit is non-zero beside the error line and the closing tally.
        self.assertEqual(code, 1, out + err)
        self.assertIn("error: aaaa1111 could not be read:", out)
        self.assertIn("summary: 0 ok, 0 warnings, 1 failed", out)

    def test_a_plain_file_and_a_hidden_directory_are_not_sessions(self) -> None:
        store = self.store()
        (store / "stray.json").write_text("{}", encoding="utf-8")
        (store / ".checkpoint").mkdir()
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertIn("note: no sessions for %s" % FIXTURE_REPO, out)
        self.assertEqual([], warning_lines(out, err), out + err)

    def test_a_session_past_the_window_is_dropped_unless_there_is_no_window(self) -> None:
        self.add("aaaa1111", {"last_active_at": iso(NOW - timedelta(days=1))},
                 {"turnCount": 1})
        self.add("bbbb2222", {"last_active_at": "2020-01-01T00:00:00Z"},
                 {"turnCount": 1})
        self.add("cccc3333", {}, {"turnCount": 1})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertIn("aaaa1111", out)
        self.assertIn("cccc3333", out, "an undated session is kept: it may name a stall")
        self.assertNotIn("bbbb2222", out, "100 days old is past the 90-day window")
        # A negative window is no window. run() documents since=None as "keep
        # everything", which the CLI's own --since floor cannot reach.
        code, out, err = self.sweep(since=-1)
        self.assertEqual(code, 0, out + err)
        self.assertIn("bbbb2222", out)

    # -- the columns themselves ------------------------------------------------

    def test_a_row_wider_than_the_line_cap_is_cut_not_wrapped(self) -> None:
        row = self.module.row_for("hhhh8888-x", {}, {"turnCount": 10 ** 200}, NOW)
        line = self.module.render_row(row)
        self.assertGreater(len(str(row.turns)), self.module.LINE_MAX)
        self.assertLessEqual(len(line), self.module.LINE_MAX)
        self.assertTrue(line.endswith(".."))

    def test_the_json_row_keys_are_the_column_names(self) -> None:
        row = self.module.row_for("iiii9999-x", {"generated_title": "one"},
                                  {"turnCount": 2, "contextWindowUsage": 8}, NOW)
        record = self.module.json_row(row)
        self.assertEqual(list(record), ["sid", "title", "turns", "tools", "toolfail",
                                        "errors", "regen", "compaction", "ctx%",
                                        "age", "model", "toolset", "subagents"])
        self.assertEqual(record["ctx%"], 8)
        self.assertEqual(record["age"], "-")

    # -- the two fan-out notes --------------------------------------------------

    def test_the_sweep_notes_the_fan_out_the_store_records(self) -> None:
        self.add("aaaa1111", {"generated_title": "the parent"},
                 {"turnCount": 4, "toolsUsed": ["read_file", "spawn_subagent"]})
        self.add("bbbb2222", {"generated_title": "the child",
                              "session_kind": "subagent"},
                 {"turnCount": 2, "primaryModelId": "agent-swarm"})
        self.add("cccc3333", {"generated_title": "never dispatched"},
                 {"turnCount": 1, "toolsUsed": ["read_file"]})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertIn("note: fan-out children: 1 of 3 sessions called spawn_subagent; "
                      "child sessions on lanes: agent-swarm=1", out)
        self.assertIn("summary: 3 ok, 0 warnings, 0 failed", out,
                      "the note is a note, not a warning or a failure")

    def test_a_sweep_with_no_fan_out_evidence_prints_no_fan_out_line(self) -> None:
        self.add("aaaa1111", {"generated_title": "one"}, {"turnCount": 2})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertEqual(["note: fan-out: 0 of 1 sessions read spawned a subagent"],
                         self.fan_out_notes(out, err),
                         "a store that never dispatched prints no children line at "
                         "all, and the closing zero carries no lanes tail")

    def test_a_fan_out_with_no_child_session_in_the_store_says_none(self) -> None:
        self.add("aaaa1111", {"generated_title": "one"},
                 {"turnCount": 3, "toolsUsed": ["spawn_subagent"]})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertIn("note: fan-out children: 1 of 1 sessions called spawn_subagent; "
                      "child sessions on lanes: none", out)

    # The tail the sweep adds when it read nothing but children. The store carries no link
    # from a child back to the session that dispatched it -- `session_kind` is the whole
    # of its lineage -- so a zero read off a sweep of children is a gap in the sweep, not
    # a finding about the fleet, and the clause says only what the sweep can reprint.
    SPAWNER_CLAUSE = ("; no spawner in this sweep - every session here is a recorded"
                      " child, so name the dispatching store with --store")

    def test_a_spawner_the_sweep_read_needs_no_clause_about_where_it_is(self) -> None:
        # The shape of a worktree-isolated fleet run: the parent sat in the repository's
        # own store and its children were filed under their worktrees, so the spawner is
        # counted the moment both stores are in the sweep and stays unremarked.
        self.add("aaaa1111", {"generated_title": "the parent"},
                 {"turnCount": 4, "toolsUsed": ["spawn_subagent"]})
        base = NOW - timedelta(minutes=5)
        scratch = self.scratch_store("/tmp/pr2-spawner")
        for index in (1, 2):
            self.add_in(scratch, "b%07d" % index,
                        {"generated_title": "child", "session_kind": "subagent",
                         "created_at": iso(base),
                         "last_active_at": iso(base + timedelta(seconds=index))},
                        {"turnCount": 1, "primaryModelId": "agent-swarm"})
        code, out, err = self.sweep(stores=["%2Ftmp%2Fpr2-spawner"])
        self.assertEqual(code, 0, out + err)
        self.assertEqual(["note: fan-out children: 1 of 3 sessions called spawn_subagent; "
                          "child sessions on lanes: agent-swarm=2; "
                          "peak 2 of 24 slots; "
                          "sweep widened with 2 worktree child sessions",
                          "note: fan-out: 1 of 3 sessions read spawned a subagent; "
                          "lanes: no lane x1"],
                         self.fan_out_notes(out, err),
                         "a sweep that met the spawner counts it and says nothing more")
        self.assertNotIn("no spawner in this sweep", out + err,
                         "the clause is for a spawner the sweep never read")

    def test_a_sweep_of_nothing_but_children_blames_nobody_for_its_zero(self) -> None:
        # The defect this line answers: the children came in through a store the segment
        # rule cannot reach, the session that dispatched them sat in a store nobody named,
        # and `0 of N sessions called spawn_subagent` read as a fleet that under-fanned.
        # The three figures the seeds quote have to survive the clause byte for byte.
        base = NOW - timedelta(minutes=5)
        scratch = self.scratch_store("/tmp/pr2-orphan")
        for index in (1, 2):
            self.add_in(scratch, "b%07d" % index,
                        {"generated_title": "orphaned child",
                         "session_kind": "subagent",
                         "created_at": iso(base),
                         "last_active_at": iso(base + timedelta(seconds=index))},
                        {"turnCount": 1, "primaryModelId": "agent-swarm"})
        code, out, err = self.sweep(stores=["%2Ftmp%2Fpr2-orphan"])
        self.assertEqual(code, 0, out + err)
        self.assertEqual(
            ["note: fan-out children: 0 of 2 sessions called spawn_subagent; "
             "child sessions on lanes: agent-swarm=2; "
             "peak 2 of 24 slots; "
             "sweep widened with 2 worktree child sessions" + self.SPAWNER_CLAUSE,
             "note: fan-out: 0 of 2 sessions read spawned a subagent"],
            self.fan_out_notes(out, err),
            "the clause rides the tail so the quoted figures cannot drift")
        self.assertIn("summary: 2 ok, 0 warnings, 0 failed", out)

    def test_a_zero_that_read_a_possible_spawner_still_reads_as_plain_zero(self) -> None:
        # The clause is not an excuse for any zero: a session that could have dispatched
        # was read and did not, so `0 of 3` is the finding and nothing may soften it.
        self.add("aaaa1111", {"generated_title": "never dispatched"},
                 {"turnCount": 4, "toolsUsed": ["read_file"]})
        for index in (1, 2):
            self.add("b%07d" % index, {"generated_title": "child",
                                       "session_kind": "subagent"},
                     {"turnCount": 1, "primaryModelId": "agent"})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertEqual(["note: fan-out children: 0 of 3 sessions called spawn_subagent; "
                          "child sessions on lanes: agent=2; "
                          "peak 0 of 24 slots",
                          "note: fan-out: 0 of 3 sessions read spawned a subagent"],
                         self.fan_out_notes(out, err),
                         "one non-child session in the sweep is a spawner it did meet")
        self.assertNotIn("no spawner in this sweep", out + err)

    def test_the_spawner_clause_never_fabricates_a_spawner_count(self) -> None:
        # An honest clause carries no digits: the sweep cannot say how many sessions or
        # how many children dispatched, because `toolsUsed` is de-duplicated and filed
        # per session, so a clause that counted would print a figure it cannot reprint.
        base = NOW - timedelta(minutes=5)
        scratch = self.scratch_store("/tmp/pr2-quiet")
        for index in (1, 2, 3):
            self.add_in(scratch, "b%07d" % index,
                        {"generated_title": "child", "session_kind": "subagent",
                         "created_at": iso(base),
                         "last_active_at": iso(base + timedelta(seconds=index))},
                        {"turnCount": 1, "primaryModelId": "agent-explore"})
        code, out, err = self.sweep(stores=["%2Ftmp%2Fpr2-quiet"])
        self.assertEqual(code, 0, out + err)
        notes = self.fan_out_notes(out, err)
        self.assertEqual(2, len(notes),
                         "the children line and the closing line, each once: " + out + err)
        self.assertTrue(notes[0].endswith(self.SPAWNER_CLAUSE), notes[0])
        self.assertFalse(any(char.isdigit()
                             for char in self.SPAWNER_CLAUSE.split("; ", 1)[1]),
                         "the clause itself must not count anything: " + notes[0])

    def test_the_lane_mix_is_ranked_and_capped(self) -> None:
        self.add("aaaa1111", {"generated_title": "one"},
                 {"turnCount": 3, "toolsUsed": ["spawn_subagent"]})
        for index in range(1, 9):
            kind = "subagent_resume" if index == 8 else "subagent"
            self.add("b%07d" % index, {"generated_title": "child",
                                       "session_kind": kind},
                     {"turnCount": 1, "primaryModelId": "lane-%d" % index})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        notes = self.fan_out_notes(out, err)
        self.assertEqual(2, len(notes),
                         "the children line and the closing line, each once: " + out + err)
        self.assertIn("1 of 9 sessions called spawn_subagent", notes[0])
        self.assertIn("lane-1=1, lane-2=1, lane-3=1, lane-4=1, lane-5=1, lane-6=1, "
                      "+2 more (2 sessions)", notes[0],
                      "the mix is ranked, then capped, then says what the cut holds")
        self.assertNotIn("lane-7", notes[0])

    def test_a_lane_comes_from_the_summary_when_signals_name_none(self) -> None:
        self.add("aaaa1111", {"generated_title": "child", "session_kind": "subagent",
                              "current_model_id": "agent-explore"},
                 {"turnCount": 1})
        self.add("bbbb2222", {"generated_title": "orphan",
                              "session_kind": "subagent_resume"}, {"turnCount": 1})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertIn("child sessions on lanes: agent-explore=1, unknown=1", out)

    def test_a_tool_list_that_is_not_a_list_reads_as_no_tools(self) -> None:
        self.assertEqual([], self.module.as_str_list({}, "toolsUsed"))
        self.assertEqual([], self.module.as_str_list(
            {"toolsUsed": "spawn_subagent"}, "toolsUsed"))
        self.assertEqual(["a"], self.module.as_str_list(
            {"toolsUsed": ["a", 3, None]}, "toolsUsed"))

    # -- the width this machine declared --------------------------------------

    def profile(self, body: str) -> pathlib.Path:
        """The profile home's `config.toml`, where the two `[subagents]` widths live."""
        path = self.home / "config.toml"
        path.write_text(body, encoding="utf-8")
        return path

    # The two notes, each under a prefix of its own. The children line answers how wide
    # the dispatching ran and the closing line how much of the sweep fanned out; only the
    # closing one keeps the bare `note: fan-out:` prefix the trunk shipped, so matching
    # both on that prefix alone would leave the children line invisible to this suite.
    FAN_OUT_CHILDREN_PREFIX = "note: fan-out children: "
    FAN_OUT_CLOSING_PREFIX = "note: fan-out: "

    def fan_out_notes(self, *texts: str) -> list[str]:
        """Every fan-out line the run printed, in the order it prints them.

        Each note is counted under its own prefix, so a second copy of either one is a
        longer list here rather than a second reading of the same note. The children line
        prints only when the store holds fan-out evidence and the closing line prints on
        every run, zero included, so a call site compares the exact lines it expects.
        """
        return [line for line in "\n".join(texts).splitlines()
                if line.startswith(self.FAN_OUT_CHILDREN_PREFIX)
                or line.startswith(self.FAN_OUT_CLOSING_PREFIX)]

    def test_the_fallback_names_the_owner_beside_the_figure(self) -> None:
        """A width no profile declared is traced to the template that owns it.

        The seed-dev-env.sh habit: a last-resort figure prints its owner's path beside
        itself, so a copy of someone else's number never reads as a measurement.
        """
        fallbacks: list[str] = []
        missing = str(self.home / "config.toml")
        self.assertEqual(self.module.SLOTS_DEFAULT,
                         self.module.subagent_slots(missing, fallbacks))
        self.assertEqual(1, len(fallbacks), str(fallbacks))
        self.assertIn("no [subagents] width key", fallbacks[0])
        self.assertIn(str(self.module.SLOTS_DEFAULT), fallbacks[0])
        self.assertIn(str(self.module.SLOTS_OWNER), fallbacks[0],
                      "a fallback that names no owner reads as a measurement")

    def test_a_measured_width_records_no_fallback(self) -> None:
        path = self.profile("[subagents]\nmax_concurrent = 7\n")
        fallbacks: list[str] = []
        self.assertEqual(7, self.module.subagent_slots(str(path), fallbacks))
        self.assertEqual([], fallbacks,
                         "a width the profile stated is not a fallback and says nothing")

    def test_the_fallback_note_rides_with_the_fan_out_line_it_prices(self) -> None:
        self.add("aaaa1111", {"generated_title": "the parent"},
                 {"turnCount": 3, "toolsUsed": ["spawn_subagent"]})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertEqual(2, len(self.fan_out_notes(out, err)), out + err)
        self.assertIn("note: no [subagents] width key at %s" % (self.home / "config.toml"),
                      out + err)
        self.assertIn(str(self.module.SLOTS_OWNER), out + err,
                      "the denominator has to name the template it came from")

    def test_a_profile_that_states_the_width_prints_no_fallback_note(self) -> None:
        self.profile("[subagents]\nmax_concurrent = 6\n")
        self.add("aaaa1111", {"generated_title": "the parent"},
                 {"turnCount": 3, "toolsUsed": ["spawn_subagent"]})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertNotIn("no [subagents] width key", out + err,
                         "a measured denominator needs no provenance")

    def test_the_shipped_fallback_agrees_with_the_plan_checker(self) -> None:
        checker = load_helper("ez-micro-plan.plan_check.py", "ez_micro_plan_checker")
        self.assertEqual(checker.SLOTS_DEFAULT, self.module.SLOTS_DEFAULT,
                         "two shipped fallbacks for one width figure move together")

    def test_both_width_keys_read_and_the_smaller_of_the_two_is_answered(self) -> None:
        path = self.profile("[subagents]\nmax_concurrent = 8\nsampling_limit = 5\n")
        self.assertEqual({"max_concurrent": 8, "sampling_limit": 5},
                         self.module.read_subagent_widths(str(path)))
        self.assertEqual(5, self.module.subagent_slots(str(path)),
                         "a spawn queues behind the lower cap, not the key met first")

    def test_the_smaller_key_wins_whichever_order_it_is_written_in(self) -> None:
        path = self.profile("[subagents]\nsampling_limit = 9\nmax_concurrent = 2\n")
        self.assertEqual({"max_concurrent": 2, "sampling_limit": 9},
                         self.module.read_subagent_widths(str(path)))
        self.assertEqual(2, self.module.subagent_slots(str(path)))

    def test_max_concurrent_alone_is_answered_without_the_other_key(self) -> None:
        path = self.profile("[subagents]\nmax_concurrent = 3\n")
        self.assertEqual({"max_concurrent": 3},
                         self.module.read_subagent_widths(str(path)))
        self.assertEqual(3, self.module.subagent_slots(str(path)))

    def test_sampling_limit_alone_is_answered_without_the_other_key(self) -> None:
        path = self.profile("[subagents] # the fan-out ceiling\nsampling_limit = 4\n")
        self.assertEqual({"sampling_limit": 4},
                         self.module.read_subagent_widths(str(path)))
        self.assertEqual(4, self.module.subagent_slots(str(path)))

    def test_a_width_outside_the_subagents_table_is_not_a_width(self) -> None:
        path = self.profile(
            "max_concurrent = 7\n"
            "[subagents]\n"
            "sampling_limit = 6\n"
            "[subagents.models]\n"
            "max_concurrent = 99\n"
            "sampling_limit = 1\n"
        )
        self.assertEqual({"sampling_limit": 6},
                         self.module.read_subagent_widths(str(path)),
                         "the sibling table's keys must not reach the result")
        self.assertEqual(6, self.module.subagent_slots(str(path)))

    def test_a_width_that_is_not_a_whole_positive_number_never_enters(self) -> None:
        path = self.profile(
            "[subagents]\n"
            'max_concurrent = "8"\n'
            "sampling_limit =\n"
            "max_concurrent = 0\n"
            "sampling_limit = -2\n"
            "# max_concurrent = 12\n"
        )
        self.assertEqual({}, self.module.read_subagent_widths(str(path)))
        self.assertEqual(self.module.SLOTS_DEFAULT,
                         self.module.subagent_slots(str(path)))

    def test_the_first_value_wins_when_one_key_is_written_twice(self) -> None:
        path = self.profile("[subagents]\nmax_concurrent = 4\nmax_concurrent = 2\n")
        self.assertEqual({"max_concurrent": 4},
                         self.module.read_subagent_widths(str(path)),
                         "the reader keeps the first value per key")

    def test_a_profile_that_is_absent_answers_the_shipped_default(self) -> None:
        missing = str(self.home / "config.toml")
        self.assertEqual({}, self.module.read_subagent_widths(missing))
        self.assertEqual(self.module.SLOTS_DEFAULT, self.module.subagent_slots(missing))
        self.add("aaaa1111", {"generated_title": "one"},
                 {"turnCount": 2, "toolsUsed": ["spawn_subagent"]})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertEqual(["note: fan-out children: 1 of 1 sessions called spawn_subagent; "
                          "child sessions on lanes: none; peak 0 of 24 slots",
                          "note: fan-out: 1 of 1 sessions read spawned a subagent; "
                          "lanes: no lane x1"],
                         self.fan_out_notes(out, err),
                         "a profile that never rendered still prints a denominator")

    def test_a_profile_that_cannot_be_opened_answers_the_default_too(self) -> None:
        self.assertEqual({}, self.module.read_subagent_widths(str(self.home)))
        self.assertEqual(self.module.SLOTS_DEFAULT,
                         self.module.subagent_slots(str(self.home)))

    def test_the_peak_is_priced_against_the_smaller_declared_width(self) -> None:
        self.profile("[subagents]\nmax_concurrent = 8\nsampling_limit = 3\n")
        self.add("aaaa1111", {"generated_title": "the parent"},
                 {"turnCount": 4, "toolsUsed": ["spawn_subagent"]})
        base = NOW - timedelta(minutes=10)
        for index in range(1, 6):
            self.add("b%07d" % index,
                     {"generated_title": "child", "session_kind": "subagent",
                      "created_at": iso(base),
                      "last_active_at": iso(base + timedelta(seconds=index))},
                     {"turnCount": 1, "primaryModelId": "agent-swarm"})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertEqual(["note: fan-out children: 1 of 6 sessions called spawn_subagent; "
                          "child sessions on lanes: agent-swarm=5; "
                          "peak 5 of 3 slots",
                          "note: fan-out: 1 of 6 sessions read spawned a subagent; "
                          "lanes: no lane x1"],
                         self.fan_out_notes(out, err))

    # -- how many children were live at one instant ---------------------------

    def spans(self, *pairs: tuple[int, int]) -> list[tuple[datetime, datetime]]:
        """Windows as second offsets from the suite's own clock, so none drift."""
        return [(NOW + timedelta(seconds=start), NOW + timedelta(seconds=end))
                for start, end in pairs]

    def test_two_children_whose_spans_overlap_count_together(self) -> None:
        self.assertEqual(2, self.module.peak_children(self.spans((0, 10), (5, 15))))

    def test_two_children_that_only_touch_at_an_endpoint_count_together(self) -> None:
        self.assertEqual(2, self.module.peak_children(self.spans((0, 5), (5, 10))),
                         "second-granular stamps hand off exactly, they do not miss")

    def test_two_children_that_never_meet_count_apart(self) -> None:
        self.assertEqual(1, self.module.peak_children(self.spans((0, 5), (6, 10))))

    def test_one_child_peaks_at_one_and_no_child_peaks_at_zero(self) -> None:
        self.assertEqual(1, self.module.peak_children(self.spans((0, 1))))
        self.assertEqual(0, self.module.peak_children([]))

    def test_the_sweep_orders_the_events_it_was_handed(self) -> None:
        windows = self.spans((30, 40), (0, 35), (0, 20), (10, 12))
        self.assertEqual(3, self.module.peak_children(windows))
        self.assertEqual(3, self.module.peak_children(list(reversed(windows))),
                         "the peak is the set of windows, not the order they arrived in")

    def test_a_child_dated_by_both_stamps_spans_the_two(self) -> None:
        start, end = NOW - timedelta(hours=1), NOW
        self.assertEqual((start, end),
                         self.module.child_window({"created_at": iso(start),
                                                   "last_active_at": iso(end)}))

    def test_that_pair_is_ordered_whichever_way_the_store_wrote_it(self) -> None:
        start, end = NOW - timedelta(hours=1), NOW
        self.assertEqual((start, end),
                         self.module.child_window({"created_at": iso(end),
                                                   "last_active_at": iso(start)}))

    def test_a_child_with_one_stamp_is_a_window_closed_at_both_ends(self) -> None:
        moment = NOW - timedelta(minutes=5)
        self.assertEqual((moment, moment),
                         self.module.child_window({"last_active_at": iso(moment)}))
        created = NOW - timedelta(minutes=9)
        self.assertEqual((created, created),
                         self.module.child_window({"created_at": iso(created)}))

    def test_a_child_the_store_dates_nothing_is_left_out_of_the_sweep(self) -> None:
        self.assertIsNone(self.module.child_window({}))
        self.assertIsNone(self.module.child_window(
            {"created_at": "yesterday", "last_active_at": 7}))

    def test_the_sweep_peaks_over_the_children_it_can_date_only(self) -> None:
        self.add("aaaa1111", {"generated_title": "the parent"},
                 {"turnCount": 3, "toolsUsed": ["spawn_subagent"]})
        self.add("bbbb2222", {"generated_title": "dated", "session_kind": "subagent",
                              "last_active_at": iso(NOW - timedelta(minutes=2))},
                 {"turnCount": 1, "primaryModelId": "agent"})
        self.add("cccc3333", {"generated_title": "undated",
                              "session_kind": "subagent"},
                 {"turnCount": 1, "primaryModelId": "agent"})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertEqual(["note: fan-out children: 1 of 3 sessions called spawn_subagent; "
                          "child sessions on lanes: agent=2; peak 1 of 24 slots",
                          "note: fan-out: 1 of 3 sessions read spawned a subagent; "
                          "lanes: no lane x1"],
                         self.fan_out_notes(out, err),
                         "the lane mix keeps the child the sweep could not date")

    def test_a_run_with_no_fan_out_evidence_prints_no_note_line_at_all(self) -> None:
        for index in range(1, 4):
            self.add("a%07d" % index,
                     {"generated_title": "quiet", "num_messages": 3,
                      "last_active_at": iso(NOW - timedelta(minutes=index))},
                     {"turnCount": index, "toolsUsed": ["read_file", "grep"]})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        notes = self.fan_out_notes(out, err)
        self.assertEqual(["note: fan-out: 0 of 3 sessions read spawned a subagent"],
                         notes,
                         "a store that never dispatched prints no children line at "
                         "all, and the closing zero carries no lanes tail")
        self.assertIn("summary: 3 ok, 0 warnings, 0 failed", out)

    # -- the denominator, the capped mix, and the worktree-isolated children ----

    def worktree_store(self, child: str, root: str = "workspace-repo") -> pathlib.Path:
        """One sibling store the sweep files a worktree-isolated child under.

        Such a child runs with its cwd under the profile's worktrees root rather than the
        repository's, so the store names its directory after that path. The escaped name is
        spelled out here rather than asked of the program, the way the fixture store is.
        FIXTURE_REPO's basename is `repo`, so the default root belongs to it.
        """
        cwd = "/home/coder/.grok/worktrees/%s/%s" % (root, child)
        store = self.home / "sessions" / cwd.replace("/", "%2F")
        store.mkdir(parents=True, exist_ok=True)
        return store

    def scratch_store(self, cwd: str) -> pathlib.Path:
        """One store filed under a path no segment rule reaches: a scratch worktree.

        A fleet the isolation layer did not create -- a hand-made `git worktree add`,
        which is how a contributor flow works in this repository -- files its children
        under wherever that worktree sits, so the only way to the store is the name.
        """
        store = self.home / "sessions" / cwd.replace("/", "%2F")
        store.mkdir(parents=True, exist_ok=True)
        return store

    def add_in(self, store: pathlib.Path, sid: str, summary: JsonDict | None = None,
               signals: JsonDict | None = None) -> pathlib.Path:
        """Create one session directory in a store the caller names, not the fixture's."""
        session = store / sid
        session.mkdir(parents=True)
        for filename, body in documents(summary, signals).items():
            (session / filename).write_text(body, encoding="utf-8")
        return session

    def test_the_fan_out_denominator_is_the_sessions_the_report_judged(self) -> None:
        # Two directories the sweep skipped and one session past the window: none of the
        # three is in the table or the summary count, so none may be in the denominator
        # either, or the note reports a sweep its own rows contradict.
        self.add("aaaa1111", {"generated_title": "the parent"},
                 {"turnCount": 4, "toolsUsed": ["spawn_subagent"]})
        self.add("bbbb2222", {"generated_title": "the child",
                              "session_kind": "subagent"},
                 {"turnCount": 1, "primaryModelId": "agent-swarm"})
        self.add("cccc3333", {"generated_title": "quiet"}, {"turnCount": 1})
        self.add("dddd4444")  # neither document: skipped with a warning
        self.add("eeee5555", None, {}, extra={"summary.json": "{truncated"})
        self.add("ffff6666", {"last_active_at": "2020-01-01T00:00:00Z"},
                 {"turnCount": 1, "toolsUsed": ["spawn_subagent"]})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertEqual(["note: fan-out children: 1 of 3 sessions called spawn_subagent; "
                          "child sessions on lanes: agent-swarm=1; "
                          "peak 0 of 24 slots",
                          "note: fan-out: 1 of 3 sessions read spawned a subagent; "
                          "lanes: no lane x1"],
                         self.fan_out_notes(out, err),
                         "of six directories the sweep judged three")
        self.assertIn("summary: 3 ok, 2 warnings, 0 failed", out)

    def test_the_capped_mix_names_the_sessions_the_cut_aliases_carry(self) -> None:
        self.add("aaaa1111", {"generated_title": "one"},
                 {"turnCount": 3, "toolsUsed": ["spawn_subagent"]})
        # Six aliases hold five children each and stay on the line; two more hold six
        # between them and do not. Only the printed count tells a reader whether what
        # went by the cap could have changed the finding.
        slot = 0
        for index, count in enumerate([5, 5, 5, 5, 5, 5, 4, 2], start=1):
            for _ in range(count):
                slot += 1
                self.add("b%07d" % slot, {"generated_title": "child",
                                          "session_kind": "subagent"},
                         {"turnCount": 1, "primaryModelId": "lane-%d" % index})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        notes = self.fan_out_notes(out, err)
        self.assertEqual(2, len(notes),
                         "the children line and the closing line, each once: " + out + err)
        self.assertIn("1 of 37 sessions called spawn_subagent", notes[0])
        self.assertIn("lane-1=5, lane-2=5, lane-3=5, lane-4=5, lane-5=5, lane-6=5, "
                      "+2 more (6 sessions)", notes[0])
        self.assertNotIn("lane-7=", notes[0])

    def test_the_sweep_folds_in_children_isolated_in_their_own_worktrees(self) -> None:
        self.add("aaaa1111", {"generated_title": "the parent"},
                 {"turnCount": 4, "toolsUsed": ["spawn_subagent"]})
        base = NOW - timedelta(minutes=5)
        for index in (1, 2):
            self.add_in(self.worktree_store("subagent-%02d" % index),
                        "b%07d" % index,
                        {"generated_title": "isolated child",
                         "session_kind": "subagent",
                         "created_at": iso(base),
                         "last_active_at": iso(base + timedelta(seconds=index))},
                        {"turnCount": 1, "primaryModelId": "agent-swarm"})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertEqual(["note: fan-out children: 1 of 3 sessions called spawn_subagent; "
                          "child sessions on lanes: agent-swarm=2; "
                          "peak 2 of 24 slots; "
                          "sweep widened with 2 worktree child sessions",
                          "note: fan-out: 1 of 3 sessions read spawned a subagent; "
                          "lanes: no lane x1"],
                         self.fan_out_notes(out, err),
                         "children filed elsewhere still set the peak they belonged to")
        self.assertIn("isolated child", out, "the folded children are rows as well")
        self.assertIn("summary: 3 ok, 0 warnings, 0 failed", out)

    def test_a_sweep_widened_by_a_single_child_says_so_in_the_singular(self) -> None:
        self.add("aaaa1111", {"generated_title": "the parent"},
                 {"turnCount": 2, "toolsUsed": ["spawn_subagent"]})
        self.add_in(self.worktree_store("subagent-01"), "bbbb2222",
                    {"generated_title": "isolated", "session_kind": "subagent",
                     "last_active_at": iso(NOW)},
                    {"turnCount": 1, "primaryModelId": "agent-explore"})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertEqual(["note: fan-out children: 1 of 2 sessions called spawn_subagent; "
                          "child sessions on lanes: agent-explore=1; "
                          "peak 1 of 24 slots; "
                          "sweep widened with 1 worktree child session",
                          "note: fan-out: 1 of 2 sessions read spawned a subagent; "
                          "lanes: no lane x1"],
                         self.fan_out_notes(out, err))

    def test_an_empty_worktree_store_widens_the_sweep_by_nothing(self) -> None:
        self.add("aaaa1111", {"generated_title": "the parent"},
                 {"turnCount": 2, "toolsUsed": ["spawn_subagent"]})
        self.worktree_store("subagent-empty")
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertEqual(["note: fan-out children: 1 of 1 sessions called spawn_subagent; "
                          "child sessions on lanes: none; peak 0 of 24 slots",
                          "note: fan-out: 1 of 1 sessions read spawned a subagent; "
                          "lanes: no lane x1"],
                         self.fan_out_notes(out, err),
                         "a sibling directory holding nothing widened the sweep by zero")

    def test_another_repositories_worktree_children_are_left_out(self) -> None:
        self.add("aaaa1111", {"generated_title": "the parent"},
                 {"turnCount": 2, "toolsUsed": ["spawn_subagent"]})
        self.add_in(self.worktree_store("subagent-01", root="workspace-other"),
                    "bbbb2222",
                    {"generated_title": "not mine", "session_kind": "subagent",
                     "last_active_at": iso(NOW)},
                    {"turnCount": 1, "primaryModelId": "agent-swarm"})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertNotIn("not mine", out, "another repo's fleet is not this repo's")
        self.assertEqual(["note: fan-out children: 1 of 1 sessions called spawn_subagent; "
                          "child sessions on lanes: none; peak 0 of 24 slots",
                          "note: fan-out: 1 of 1 sessions read spawned a subagent; "
                          "lanes: no lane x1"],
                         self.fan_out_notes(out, err))

    def test_a_worktree_root_belonging_to_the_repo_ends_with_its_name(self) -> None:
        is_root = self.module.is_worktree_root
        self.assertTrue(is_root("repo", "repo"))
        self.assertTrue(is_root("workspace-repo", "repo"))
        self.assertTrue(is_root("lane_repo", "repo"))
        self.assertFalse(is_root("myrepo", "repo"), "a name glued on is another repo")
        self.assertFalse(is_root("repo-extra", "repo"), "the name has to end the segment")

    def test_the_worktree_siblings_are_read_out_of_the_store_listing(self) -> None:
        own = self.module.sessions_dir(str(self.home), FIXTURE_REPO)
        self.store()  # the repo's own directory: a store, never a worktree sibling
        mine = self.worktree_store("subagent-01")
        self.worktree_store("subagent-02", root="workspace-other")
        worktrees = "/home/coder/.grok/worktrees"
        bare = self.home / "sessions" / worktrees.replace("/", "%2F")
        bare.mkdir(parents=True)  # the root itself is no child's cwd
        rooted = self.home / "sessions" / ("%s/repo" % worktrees).replace("/", "%2F")
        rooted.mkdir(parents=True)  # a child whose cwd is the worktree root
        (self.home / "sessions" / "plain-file").write_text("", encoding="utf-8")
        self.assertEqual([str(rooted), str(mine)],
                         self.module.worktree_child_stores(str(self.home),
                                                           FIXTURE_REPO, own),
                         "only this repo's worktree children, in the store's own spelling")
        self.assertEqual([], self.module.worktree_child_stores(str(self.home), "/", own),
                         "a repo path with no basename names no worktree")
        self.assertEqual([str(rooted)],
                         self.module.worktree_child_stores(str(self.home),
                                                           FIXTURE_REPO, str(mine)),
                         "the store being swept is never its own sibling")
        self.assertEqual([], self.module.worktree_child_stores(
            str(self.home / "absent"), FIXTURE_REPO, own),
            "a profile with no sessions/ answers no siblings rather than raising")

    def test_sweeping_a_worktrees_own_cwd_never_reads_it_twice(self) -> None:
        child_cwd = "/home/coder/.grok/worktrees/workspace-repo/subagent-01"
        self.add_in(self.worktree_store("subagent-01"), "aaaa1111",
                    {"generated_title": "isolated", "session_kind": "subagent",
                     "last_active_at": iso(NOW)},
                    {"turnCount": 1, "primaryModelId": "agent"})
        self.add_in(self.worktree_store("subagent-02"), "bbbb2222",
                    {"generated_title": "sibling", "session_kind": "subagent",
                     "last_active_at": iso(NOW)},
                    {"turnCount": 1, "primaryModelId": "agent"})
        code, out, err = call_run(self.module, str(self.home), child_cwd)
        self.assertEqual(code, 0, out + err)
        self.assertIn("summary: 1 ok, 0 warnings, 0 failed", out,
                      "the swept store is read once, not again as its own sibling")
        self.assertEqual(["note: fan-out children: 0 of 1 sessions called spawn_subagent; "
                          "child sessions on lanes: agent=1; peak 1 of 24 slots"
                          + self.SPAWNER_CLAUSE,
                          "note: fan-out: 0 of 1 sessions read spawned a subagent"],
                         self.fan_out_notes(out, err),
                         "a child cwd ends in the child's own name, so it names no "
                         "sibling set: the widened sweep is a repository's view, and "
                         "the one session it kept is a child whose spawner it never "
                         "read, which the clause has to say")

    # -- stores the operator declares ----------------------------------------

    def resolver(self, *values: str) -> tuple[list[str], str]:
        """What `resolve_declared_stores` answers for these values, plus its errors."""
        err = io.StringIO()
        report = self.module.Report(err)
        found = self.module.resolve_declared_stores(
            str(self.home), FIXTURE_REPO, list(values), report)
        return found, err.getvalue()

    def notes(self, *texts: str) -> list[str]:
        """Every `note:` line the run printed, in the order it printed them."""
        return [line for line in "\n".join(texts).splitlines()
                if line.startswith("note:")]

    def test_a_declared_store_resolves_from_a_directory_or_a_bare_name(self) -> None:
        absolute = self.scratch_store("/tmp/pr2-scratch")
        named = self.home / "sessions" / "%2Ftmp%2Fother-scratch"
        named.mkdir(parents=True)
        # A directory the sweep could read no session out of is refused outright, so each
        # spelling has to hold one before the resolver is allowed to accept it.
        self.add_in(absolute, "aaaa1111", {"generated_title": "one"}, {"turnCount": 1})
        self.add_in(named, "bbbb2222", {"generated_title": "two"}, {"turnCount": 1})
        found, errors = self.resolver(str(absolute), "%2Ftmp%2Fother-scratch")
        self.assertEqual([], error_lines(errors), errors)
        self.assertEqual([str(absolute), str(named)], found,
                         "a directory is itself, a bare name sits under sessions/")

    def test_the_own_store_and_a_repeat_are_dropped_from_the_declared_set(self) -> None:
        own = self.store()  # empty on purpose: the dedupe drops it before any read
        extra = self.scratch_store("/tmp/pr2-scratch")
        self.add_in(extra, "cccc3333", {"generated_title": "three"}, {"turnCount": 1})
        found, errors = self.resolver(
            str(own), FIXTURE_STORE_NAME, str(extra), str(extra))
        self.assertEqual([], error_lines(errors), errors)
        self.assertEqual([str(extra)], found,
                         "the store the sweep reads first is never read again as declared")

    def test_the_own_store_is_the_own_store_under_any_spelling(self) -> None:
        # The dedupe compared raw strings, so a trailing separator turned the repository's
        # own store into a second store: the same session got a second row and the run
        # claimed a widening it had not earned.
        self.add("aaaa1111", {"generated_title": "the parent"},
                 {"turnCount": 4, "toolsUsed": ["spawn_subagent"]})
        own = str(self.store())
        for spelling in (own, own + "/", own + "//", own + "/.",
                         FIXTURE_STORE_NAME, FIXTURE_STORE_NAME + "/"):
            code, out, err = self.sweep(stores=[spelling])
            self.assertEqual(code, 0, out + err)
            self.assertIn("summary: 1 ok, 0 warnings, 0 failed", out + err,
                          "%s is the own store, so it adds no second row" % spelling)
            self.assertNotIn("sweep declared", out + err,
                             "%s names no store beyond the one already swept" % spelling)

    def test_the_same_store_spelled_two_ways_enters_the_sweep_once(self) -> None:
        self.add("aaaa1111", {"generated_title": "the parent"},
                 {"turnCount": 2, "toolsUsed": ["spawn_subagent"]})
        scratch = self.scratch_store("/tmp/pr2-scratch")
        self.add_in(scratch, "bbbb2222", {"generated_title": "scratch child"},
                    {"turnCount": 1})
        code, out, err = self.sweep(stores=[str(scratch), str(scratch) + "/"])
        self.assertEqual(code, 0, out + err)
        declared = [line for line in self.notes(out, err) if "sweep declared" in line]
        self.assertEqual(["note: sweep declared 1 store adding 1 session - "
                          "the peak above folds them"], declared,
                         "two spellings of one store are one store, not two")
        self.assertIn("summary: 2 ok, 0 warnings, 0 failed", out + err,
                      "the declared session is counted once")

    def test_a_declared_value_that_names_no_store_is_refused(self) -> None:
        code, out, err = self.cli("--store", "/nope/nothing")
        self.assertEqual(code, 2, out + err)
        self.assertEqual(["error: --store /nope/nothing names no session store "
                          "under %s" % (self.home / "sessions")],
                         error_lines(out, err),
                         "one line naming the value verbatim, never a silent skip")
        self.assertNotIn("== session signals ==", out, "a refused run prints no table")
        self.assertEqual(["note: fan-out: 0 of 0 sessions read spawned a subagent"],
                         self.fan_out_notes(out, err),
                         "a run that lost a declared path prices nothing: the closing "
                         "zero still prints and the children line stays silent")
        self.assertIn("summary: 0 ok, 0 warnings, 1 failed", out + err)

    def test_an_empty_declared_value_is_refused_not_a_sweep_of_the_root(self) -> None:
        # An empty value used to name the whole `sessions/` root, which is a directory and
        # answered to isdir(), so the sweep read every store in the profile, warned about
        # each store it found there and exited 0.
        self.add("aaaa1111", {"generated_title": "the parent"},
                 {"turnCount": 2, "toolsUsed": ["spawn_subagent"]})
        for value in ("", "   "):
            code, out, err = self.cli("--store", value)
            self.assertEqual(code, 2, out + err)
            self.assertEqual(["error: --store %s names no session store under %s"
                              % (value, self.home / "sessions")],
                             error_lines(out, err),
                             "the empty spelling is refused on the existing line")
            self.assertNotIn("== session signals ==", out, "a refused run prints no table")
            self.assertEqual(["note: fan-out: 0 of 0 sessions read spawned a subagent"],
                             self.fan_out_notes(out, err),
                             "a run that swept the root instead of a store prices "
                             "nothing: the closing zero still prints and the children "
                             "line stays silent")

    def test_a_declared_directory_holding_no_session_directory_is_refused(self) -> None:
        # Existence used to be the only test a value had to pass, so `--store /` walked the
        # filesystem root, printed one warning per entry of it, and called that a widening.
        self.add("aaaa1111", {"generated_title": "the parent"},
                 {"turnCount": 2, "toolsUsed": ["spawn_subagent"]})
        stray = self.home / "not-a-store"
        stray.mkdir()
        (stray / "notes.txt").write_text("no session here\n", encoding="utf-8")
        (stray / "plain-subdir").mkdir()
        (stray / ".hidden").mkdir()
        code, out, err = self.cli("--store", str(stray))
        self.assertEqual(code, 2, out + err)
        self.assertEqual(["error: --store %s holds no session directory under %s"
                          % (stray, stray)], error_lines(out, err),
                         "one line naming the directory the resolver inspected")
        self.assertNotIn("== session signals ==", out, "a refused run prints no table")
        self.assertEqual(["note: fan-out: 0 of 0 sessions read spawned a subagent"],
                         self.fan_out_notes(out, err),
                         "a run that folded in no store prices nothing: the closing zero "
                         "still prints and the children line stays silent")
        self.assertIn("summary: 0 ok, 0 warnings, 1 failed", out + err)

    def test_a_directory_with_no_readable_session_is_not_a_store(self) -> None:
        stray = self.home / "not-a-store"
        stray.mkdir()
        (stray / "notes.txt").write_text("no session here\n", encoding="utf-8")
        (stray / ".hidden").mkdir()
        (stray / "document-less").mkdir()
        self.assertFalse(self.module.has_session_directory(str(stray)),
                         "a plain file, a hidden directory and a directory carrying "
                         "neither document are none of them a session")
        self.store()
        self.assertFalse(self.module.has_session_directory(
            str(self.home / "sessions")),
            "the whole sessions/ root is a pile of stores, never one of them")
        self.assertFalse(
            self.module.has_session_directory(
                str(self.scratch_file("plain.txt", "x\n"))),
            "a path that will not list holds no session either")

    def test_one_document_pair_makes_a_directory_a_session_store(self) -> None:
        store = self.scratch_store("/tmp/pr2-scratch")
        self.assertFalse(self.module.has_session_directory(str(store)),
                         "an empty directory held no session to read")
        self.add_in(store, "aaaa1111", {"generated_title": "one"})
        self.assertTrue(self.module.has_session_directory(str(store)),
                        "summary.json alone is enough of the pair collect() reads")
        other = self.scratch_store("/tmp/pr2-other")
        self.add_in(other, "bbbb2222", None, {"turnCount": 1})
        self.assertTrue(self.module.has_session_directory(str(other)),
                        "signals.json alone is the other half of that pair")

    def test_a_declared_store_folds_its_children_into_the_peak(self) -> None:
        self.add("aaaa1111", {"generated_title": "the parent"},
                 {"turnCount": 4, "toolsUsed": ["spawn_subagent"]})
        base = NOW - timedelta(minutes=5)
        scratch = self.scratch_store("/tmp/pr2-scratch")
        for index in (1, 2):
            self.add_in(scratch, "b%07d" % index,
                        {"generated_title": "scratch child",
                         "session_kind": "subagent",
                         "created_at": iso(base),
                         "last_active_at": iso(base + timedelta(seconds=index))},
                        {"turnCount": 1, "primaryModelId": "agent-swarm"})
        code, out, err = self.sweep(stores=["%2Ftmp%2Fpr2-scratch"])
        self.assertEqual(code, 0, out + err)
        self.assertEqual(["note: fan-out children: 1 of 3 sessions called spawn_subagent; "
                          "child sessions on lanes: agent-swarm=2; "
                          "peak 2 of 24 slots; "
                          "sweep widened with 2 worktree child sessions",
                          "note: fan-out: 1 of 3 sessions read spawned a subagent; "
                          "lanes: no lane x1"],
                         self.fan_out_notes(out, err),
                         "a scratch worktree's children set the peak they belonged to")
        self.assertEqual(
            ["note: fan-out children: 1 of 3 sessions called spawn_subagent; "
             "child sessions on lanes: agent-swarm=2; "
             "peak 2 of 24 slots; "
             "sweep widened with 2 worktree child sessions",
             "note: sweep declared 1 store adding 2 sessions - "
             "the peak above folds them",
             "note: fan-out: 1 of 3 sessions read spawned a subagent; "
             "lanes: no lane x1"],
            [line for line in self.notes(out, err)
             if line.startswith(self.FAN_OUT_CHILDREN_PREFIX)
             or line.startswith(self.FAN_OUT_CLOSING_PREFIX)
             or "sweep declared" in line],
            "the declared line follows the children line it explains and the closing "
            "count comes last")
        self.assertIn("scratch child", out, "the declared children are rows as well")

    def test_each_of_the_two_notes_prints_exactly_once(self) -> None:
        """The two fan-out lines and one declared-store line: each note, once.

        All three are sanctioned and the declared one follows the children line it
        explains, so what a reader may not meet is a second copy of any of them: a run
        reads these lines as its fan-out evidence, and a duplicate makes which line it
        meant ambiguous.
        """
        self.add("aaaa1111", {"generated_title": "the parent"},
                 {"turnCount": 4, "toolsUsed": ["spawn_subagent"]})
        base = NOW - timedelta(minutes=5)
        scratch = self.scratch_store("/tmp/pr2-once")
        for index in (1, 2):
            self.add_in(scratch, "b%07d" % index,
                        {"generated_title": "once child",
                         "session_kind": "subagent",
                         "created_at": iso(base),
                         "last_active_at": iso(base + timedelta(seconds=index))},
                        {"turnCount": 1, "primaryModelId": "agent-swarm"})
        code, out, err = self.sweep(stores=["%2Ftmp%2Fpr2-once"])
        self.assertEqual(code, 0, out + err)
        self.assertEqual(
            ["note: fan-out children: 1 of 3 sessions called spawn_subagent; "
             "child sessions on lanes: agent-swarm=2; "
             "peak 2 of 24 slots; "
             "sweep widened with 2 worktree child sessions",
             "note: fan-out: 1 of 3 sessions read spawned a subagent; "
             "lanes: no lane x1"],
            self.fan_out_notes(out, err),
            "each fan-out note is printed once, not twice")
        self.assertEqual(
            ["note: sweep declared 1 store adding 2 sessions - "
             "the peak above folds them"],
            [line for line in self.notes(out, err) if "sweep declared" in line],
            "the declared-store note is printed once, not twice")

    def test_a_declared_store_that_contributes_nothing_prints_no_note(self) -> None:
        self.add("aaaa1111", {"generated_title": "the parent"},
                 {"turnCount": 2, "toolsUsed": ["spawn_subagent"]})
        # A real store -- it holds a session carrying both documents -- whose one session
        # sits outside the window, so the sweep kept nothing from it to fold in.
        self.add_in(self.scratch_store("/tmp/pr2-stale"), "eeee5555",
                    {"generated_title": "stale child",
                     "last_active_at": iso(NOW - timedelta(days=200))},
                    {"turnCount": 1})
        code, out, err = self.sweep(stores=["%2Ftmp%2Fpr2-stale"])
        self.assertEqual(code, 0, out + err)
        self.assertNotIn("sweep declared", out + err,
                         "a declared store that kept no session added nothing to fold")
        self.assertEqual(["note: fan-out children: 1 of 1 sessions called spawn_subagent; "
                          "child sessions on lanes: none; peak 0 of 24 slots",
                          "note: fan-out: 1 of 1 sessions read spawned a subagent; "
                          "lanes: no lane x1"],
                         self.fan_out_notes(out, err))

    def test_declared_stores_are_counted_whether_or_not_they_added(self) -> None:
        self.add("aaaa1111", {"generated_title": "the parent"},
                 {"turnCount": 2, "toolsUsed": ["spawn_subagent"]})
        self.add_in(self.scratch_store("/tmp/pr2-one"), "bbbb2222",
                    {"generated_title": "one child", "session_kind": "subagent",
                     "last_active_at": iso(NOW)},
                    {"turnCount": 1, "primaryModelId": "agent"})
        # Holds a real session, so it is a store, but that session sits outside the window,
        # so the store is counted and adds no row.
        self.add_in(self.scratch_store("/tmp/pr2-none"), "ffff6666",
                    {"generated_title": "stale",
                     "last_active_at": iso(NOW - timedelta(days=200))},
                    {"turnCount": 1})
        code, out, err = self.sweep(
            stores=["%2Ftmp%2Fpr2-one", "%2Ftmp%2Fpr2-none"])
        self.assertEqual(code, 0, out + err)
        self.assertIn("note: sweep declared 2 stores adding 1 session - "
                      "the peak above folds them", out + err)

    def test_the_skip_warning_names_the_store_the_entry_came_from(self) -> None:
        # Every escaped path under /tmp shares its first eight characters, so the entry id
        # alone made two unreadable sessions in two different stores one indistinguishable
        # line: a run that declared three stores could not say which one it could not read.
        one = self.scratch_store("/tmp/pr2-one")
        two = self.scratch_store("/tmp/pr2-two")
        for store in (one, two):
            # One dated session makes each directory a store; one document-less directory
            # is the entry the sweep has to skip and name.
            self.add_in(store, "dddd4444",
                        {"generated_title": "stale",
                         "last_active_at": iso(NOW - timedelta(days=200))},
                        {"turnCount": 1})
            self.add_in(store, "eeee5555")
        code, out, err = self.sweep(stores=["%2Ftmp%2Fpr2-one", "%2Ftmp%2Fpr2-two"])
        self.assertEqual(code, 0, out + err)
        self.assertEqual(
            ["warning: eeee5555 has no readable summary.json or signals.json, "
             "skipped (store %2Ftmp%2Fpr2-one)",
             "warning: eeee5555 has no readable summary.json or signals.json, "
             "skipped (store %2Ftmp%2Fpr2-two)"],
            warning_lines(out, err),
            "one warning per unreadable entry, each naming the store it came from")
        self.assertIn("summary: 0 ok, 2 warnings, 0 failed", out + err)

    def test_the_fan_out_line_is_unchanged_by_a_flag_that_declares_nothing(self) -> None:
        self.add("aaaa1111", {"generated_title": "the parent"},
                 {"turnCount": 2, "toolsUsed": ["spawn_subagent"]})
        self.add("bbbb2222", {"generated_title": "child", "session_kind": "subagent",
                              "created_at": iso(NOW - timedelta(seconds=10)),
                              "last_active_at": iso(NOW)},
                 {"turnCount": 1, "primaryModelId": "agent"})
        without = self.sweep()
        with_flag = self.sweep(stores=[])
        self.assertEqual(without, with_flag,
                         "the seeds quote the fan-out line verbatim, so a flag that "
                         "declares nothing may move one byte of it")

    def test_a_missing_store_names_the_two_flags_that_composed_its_path(self) -> None:
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertIn("note: no sessions for %s" % FIXTURE_REPO, out)
        self.assertIn("--home is the Grok profile home", out)
        self.assertIn("--repo is the checkout", out)
        self.add("aaaa1111", {"generated_title": "one"}, {"turnCount": 1})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        # The flag lesson above is the text that has to go once the store answers. A
        # store whose rows carry no lane or tool set still earns the staleness note,
        # and that note quotes `--home "$HOME"` as the remedy it is offering, so the
        # bare flag name is intended output here and only the lesson is not.
        self.assertNotIn("--home is the Grok profile home", out + err,
                         "a store that answered needs no lesson in its own flags")

    def test_the_seeded_sweeper_carries_the_stack_marker(self) -> None:
        """A sweeper the boot cannot recognise as stack-owned is frozen where it stands.

        `seed_coder`/`seed_twin` in reflect-seed.sh.tftpl leave a file alone when it has
        no marker, so dropping this line means a workspace keeps running whatever copy
        it already holds, however far that copy has drifted from the seed.
        """
        head = (HELPERS / PROGRAM).read_text(encoding="utf-8").splitlines()[:8]
        self.assertIn("# managed-by: evo-t1-coder-stack", head,
                      "the marker has to sit in the leading comment a grep reads")
        self.assertFalse(any(line.startswith(("\"", "'")) for line in head[:2]),
                         "the marker is a comment, so the docstring stays the docstring")

    def test_templates_common_ships_exactly_the_helpers_the_suites_drive(self) -> None:
        shipped = sorted(path.name for path in HELPERS.glob("*.py"))
        self.assertEqual(shipped, sorted(SHIPPED_HELPERS),
                         "a new helper needs a suite that executes it before "
                         "py_cov.sh's seeded floor at templates/common bills it "
                         "never executed by any suite")

    # -- the read path's own refusals ------------------------------------------
    #
    # Everything above hands the reader well-formed JSON. This family hands it a link, a
    # locked file, a file that is too big, and a file that lied about being small, which is
    # where `load_json_object` answers with a ReadError instead of a document, and where the
    # run's exit code and its `error:` count are decided.

    def scratch_session(self, sid: str, files: dict[str, str]) -> pathlib.Path:
        """One session directory whose files the caller wrote as bytes, not as objects.

        `add` can only write a document that parses; every fixture here is refused before
        the decoder is reached, so it has to own the bytes it plants.
        """
        session = self.store() / sid
        session.mkdir(parents=True)
        for filename, body in files.items():
            (session / filename).write_text(body, encoding="utf-8")
        return session

    def patch_os(self, name: str, value: object) -> None:
        """Swap one `os` attribute for the duration of the test, and put it back after.

        Three of the refusals below are named in the module's own comments as answers for a
        platform or a medium this box is not -- a kernel with no `O_NOFOLLOW` to getattr, a
        special or networked file whose bytes disagree with the size `fstat` reported, a
        directory that vanished between two calls. None of them has a fixture shape here, so
        the seam the code reads is what the test moves, and it moves back. Every one of them
        still asserts the refusal the comment promises, not the seam.
        """
        saved = getattr(os, name)
        setattr(os, name, value)
        self.addCleanup(setattr, os, name, saved)

    def test_a_planted_symlink_is_named_a_symlink_and_not_by_the_kernel(self) -> None:
        # O_NOFOLLOW answers every link the open refuses with ELOOP, whose kernel wording is
        # "too many levels of symbolic links": it names no file and points at nothing to
        # repair, on a store this owner's every workspace shares. The reader is told which
        # document to go and unlink.
        outside = self.scratch_file("outside.json", '{"turnCount": 1}')
        session = self.scratch_session("aaaa1111",
                                       {"summary.json": '{"generated_title": "linked"}'})
        (session / "signals.json").symlink_to(outside)
        code, out, err = self.sweep()
        self.assertEqual(code, 1, out + err)
        self.assertEqual(["error: aaaa1111 could not be read: signals.json is a symlink"],
                         error_lines(out, err),
                         "the refusal names the document and calls it a symlink")
        self.assertNotIn("Too many levels", out + err,
                         "the kernel's own ELOOP wording never reaches the reader")
        self.assertIn("summary: 0 ok, 0 warnings, 1 failed", out)

    def test_a_document_the_kernel_will_not_open_keeps_the_kernel_wording(self) -> None:
        # The link arm above rewrites what the kernel said; this arm is the one that does
        # not, so an unreadable file has to arrive quoted rather than collapse into the
        # generic "could not be read" a reader could not act on.
        session = self.scratch_session("aaaa1111",
                                       {"summary.json": '{"generated_title": "locked"}'})
        doc = session / "signals.json"
        doc.write_text('{"turnCount": 1}', encoding="utf-8")
        doc.chmod(0o000)
        self.addCleanup(doc.chmod, 0o644)
        code, out, err = self.sweep()
        self.assertEqual(code, 1, out + err)
        self.assertEqual(["error: aaaa1111 could not be read: "
                          "[Errno 13] Permission denied: '%s'" % doc],
                         error_lines(out, err),
                         "a refusal that is not a link quotes the kernel verbatim")

    def test_a_document_over_the_read_cap_is_refused_by_its_stated_size(self) -> None:
        # One session document is a few hundred bytes, so this is a planted file rather than
        # a session, and the message carries both figures so the reader can tell a planted
        # one from a cap that has become too tight to use.
        cap = self.module.MAX_SIGNAL_BYTES
        session = self.scratch_session("aaaa1111",
                                       {"summary.json": '{"generated_title": "huge"}'})
        (session / "signals.json").write_text("{}", encoding="utf-8")
        os.truncate(str(session / "signals.json"), cap + 1)
        code, out, err = self.sweep()
        self.assertEqual(code, 1, out + err)
        self.assertEqual(["error: aaaa1111 could not be read: signals.json is %d bytes, "
                          "over the %d byte read cap" % (cap + 1, cap)],
                         error_lines(out, err),
                         "st_size is named in the refusal it exceeded")

    def test_a_document_that_lies_about_its_length_is_refused_by_the_read_itself(self) -> None:
        # The size cap is not the bound; the bounded read is. The comment says a special or
        # networked file can lie about st_size, and no regular file on this box will, so the
        # test moves the one call the module reads between the fstat and the read and lets
        # the file report one length to the stat and hand out another to the read.
        cap = self.module.MAX_SIGNAL_BYTES
        session = self.scratch_session("aaaa1111",
                                       {"summary.json": '{"generated_title": "liar"}'})
        doc = session / "signals.json"
        doc.write_text("", encoding="utf-8")
        real_fdopen = os.fdopen

        def lying_fdopen(fd: int, mode: str = "rb") -> object:
            handle = real_fdopen(fd, mode)
            grower = os.open(str(doc), os.O_WRONLY)
            try:
                os.ftruncate(grower, cap + 1)
            finally:
                os.close(grower)
            return handle

        self.patch_os("fdopen", lying_fdopen)
        with self.assertRaises(self.module.ReadError) as caught:
            self.module.load_json_object(str(doc))
        self.assertIn("signals.json is at least %d bytes, over the %d byte read cap"
                      % (cap + 1, cap), str(caught.exception),
                      "the read's own length is what refused it, said as an estimate")
        self.assertNotIn("is %d bytes" % (cap + 1), str(caught.exception),
                         "the size the stat never reported is never printed as fact")

    def test_an_oserror_after_the_open_becomes_a_read_error_that_closes_its_fd(self) -> None:
        # The finally below the try is the only thing standing between a store this program
        # cannot read and a sweep that leaks one descriptor per refusal.
        session = self.scratch_session("aaaa1111",
                                       {"summary.json": '{"generated_title": "broken"}'})
        doc = session / "summary.json"

        def failing_fdopen(fd: int, mode: str = "rb") -> object:
            raise OSError(5, "Input/output error")

        self.patch_os("fdopen", failing_fdopen)
        before = sorted(os.listdir("/proc/self/fd"))
        with self.assertRaises(self.module.ReadError) as caught:
            self.module.load_json_object(str(doc))
        self.assertEqual("[Errno 5] Input/output error", str(caught.exception))
        self.assertEqual(before, sorted(os.listdir("/proc/self/fd")),
                         "the descriptor opened before the failure was closed anyway")

    def test_a_planted_link_is_still_named_a_symlink_where_O_NOFOLLOW_is_absent(self) -> None:
        # A platform with no O_NOFOLLOW to getattr follows the link at the open, so the only
        # answer is the one the code reads as "this session never wrote the file". islink is
        # what keeps a planted link from reading as an absent document, and the only way to
        # stand on that platform from this one is to delete the flag for the call and put it
        # back afterwards.
        session = self.scratch_session("aaaa1111",
                                       {"summary.json": '{"generated_title": "dangling"}'})
        gone = pathlib.Path(self._tmp.name) / "never-written.json"
        (session / "signals.json").symlink_to(gone)
        saved = os.O_NOFOLLOW
        del os.O_NOFOLLOW
        self.addCleanup(setattr, os, "O_NOFOLLOW", saved)
        with self.assertRaises(self.module.ReadError) as caught:
            self.module.load_json_object(str(session / "signals.json"))
        self.assertEqual("signals.json is a symlink", str(caught.exception),
                         "the ENOENT leg still names the link ahead of calling it absent")
        self.assertNotIn("No such file", str(caught.exception))

    def test_a_non_regular_file_where_a_document_belongs_is_refused(self) -> None:
        # open() on a FIFO named signals.json blocks forever and takes the sweep with it, so
        # anything the descriptor is not a regular file for is refused the way an unreadable
        # file already was.
        session = self.scratch_session("aaaa1111",
                                       {"summary.json": '{"generated_title": "fifo"}'})
        os.mkfifo(session / "signals.json")
        code, out, err = self.sweep()
        self.assertEqual(code, 1, out + err)
        self.assertEqual(["error: aaaa1111 could not be read: signals.json is not a "
                          "regular file"], error_lines(out, err),
                         "the sweep returns rather than opening the pipe")

    # -- the two folding caps, and the lines counted apart from the store ------

    def test_the_warning_flood_folds_at_the_print_cap_and_still_counts(self) -> None:
        # A store of twenty thousand half-empty sessions used to write twenty thousand lines
        # at --limit 1. Past the cap each kind folds into one note -- and every one of them
        # still counts in the summary, or the fold would be a cover-up.
        for index in range(1, 26):
            self.add("s%07d" % index, {"generated_title": "half written"})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        printed = warning_lines(out, err)
        self.assertEqual(20, len(printed), "\n".join(printed))
        self.assertEqual(printed[0],
                         "warning: s0000001 has no readable signals.json, skipped",
                         "the lines that print are the first ones, in store order")
        self.assertIn("note: 5 more warnings folded", self.notes(out, err),
                      "the fold says how many it swallowed, not that it was tidy")
        self.assertNotIn("s0000021", out, "the folded half never reaches the stream")
        self.assertIn("summary: 0 ok, 25 warnings, 0 failed "
                      "(of 25 session directories considered store-wide)", out,
                      "the five the reader never saw are still in the total")

    def test_the_failure_flood_folds_at_the_print_cap_and_still_counts(self) -> None:
        # The other half of the same cap: a sibling that planted a link where every session's
        # signals.json belongs costs this run one failure per directory.
        outside = self.scratch_file("outside.json", '{"turnCount": 1}')
        for index in range(1, 26):
            session = self.scratch_session("f%07d" % index,
                                           {"summary.json": '{"generated_title": "linked"}'})
            (session / "signals.json").symlink_to(outside)
        code, out, err = self.sweep()
        self.assertEqual(code, 1, out + err)
        printed = error_lines(out, err)
        self.assertEqual(20, len(printed), "\n".join(printed))
        self.assertIn("note: 5 more errors folded", self.notes(out, err))
        self.assertNotIn("f0000021", out, "the folded half never reaches the stream")
        self.assertIn("summary: 0 ok, 0 warnings, 25 failed "
                      "(of 25 session directories considered store-wide)", out,
                      "a folded failure is still a failed run")

    def test_a_run_level_warning_is_counted_apart_from_the_store(self) -> None:
        # The seed lays this helper into both skill homes only when absent, so the copy a
        # workspace booted with keeps the rules of that boot while closing with the same
        # confident summary the tracked source prints. Which file answered is therefore a
        # fact about the run, and no session directory produced it, so it must not join the
        # warnings the summary divides by the directories it considered.
        profile_home = self.pin_profile_home()
        seeded = self.seeded_copy(profile_home, ".coder")
        saved_file = self.module.__file__
        self.addCleanup(setattr, self.module, "__file__", saved_file)
        self.module.__file__ = seeded
        self.add("aaaa1111", {"generated_title": "one"}, {"turnCount": 1})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        warnings = warning_lines(out, err)
        self.assertEqual(1, len(warnings), "\n".join(warnings))
        self.assertTrue(warnings[0].startswith("warning: this run is a seeded copy at "),
                        warnings[0])
        self.assertIn(seeded, warnings[0], "the line names the copy that answered")
        self.assertIn(self.module.TRACKED_SOURCE, warnings[0],
                      "and the source it may sit behind")
        self.assertIn("summary: 1 ok, 0 warnings, 0 failed "
                      "(of 1 session directories considered store-wide; "
                      "1 line about this run)", out,
                      "the store's own warning count stays clean and the clause carries it")

    # -- the store path itself, refused before anything is listed ---------------

    def test_a_store_directory_that_is_a_link_fails_the_run_apart_from_the_store(self) -> None:
        # The session directory one level down refuses a link; no component above it may
        # either, because this store rides the per-owner volume every one of that owner's
        # workspaces mounts. Such a refusal names a store this run never opened, so it sits
        # outside the count the summary divides by the directories it considered, and the
        # run still costs the caller a non-zero status.
        elsewhere = self.home / "somebody-elses-tree"
        self.add_in(elsewhere, "aaaa1111", {"generated_title": "not mine"},
                    {"turnCount": 1})
        sessions = self.home / "sessions"
        sessions.mkdir()
        (sessions / FIXTURE_STORE_NAME).symlink_to(elsewhere)
        code, out, err = self.sweep()
        self.assertEqual(code, 1, out + err)
        self.assertEqual(["cannot read %s: the store directory is a symlink"
                          % (sessions / FIXTURE_STORE_NAME)],
                         [line[len("error: "):] for line in error_lines(out, err)],
                         "the refusal names the directory the operator has to repair")
        self.assertNotIn("not mine", out, "the tree behind the link is never ranked")
        self.assertIn("summary: 0 ok, 0 warnings, 0 failed "
                      "(of 0 session directories considered store-wide; "
                      "1 line about this run)", out,
                      "the refusal is the run's own, not some directory's outcome")

    def test_a_linked_component_of_the_store_path_names_the_component_to_repair(self) -> None:
        # lstat'ing only the leaf walked straight through a link planted on `sessions`
        # itself, ranked another tree's sessions as this repository's, and closed at exit 0.
        # Every component is checked from the shallowest down and the first link is the one
        # named, because that is the one the operator can go and unlink.
        real = self.home / "real-sessions"
        self.add_in(real / FIXTURE_STORE_NAME, "aaaa1111",
                    {"generated_title": "borrowed"}, {"turnCount": 1})
        (self.home / "sessions").symlink_to(real)
        profile_home = self.pin_profile_home()
        saved_file = self.module.__file__
        self.addCleanup(setattr, self.module, "__file__", saved_file)
        self.module.__file__ = self.seeded_copy(profile_home, ".agents")
        code, out, err = self.sweep()
        self.assertEqual(code, 1, out + err)
        self.assertEqual(["cannot read %s: the store path component %s is a symlink"
                          % (self.home / "sessions" / FIXTURE_STORE_NAME,
                             self.home / "sessions")],
                         [line[len("error: "):] for line in error_lines(out, err)],
                         "the shallowest link is named, not the deepest path")
        self.assertNotIn("borrowed", out, "nothing behind the link is ranked")
        self.assertIn("; 2 lines about this run)", out,
                      "a run-level failure and a run-level warning sum together")

    def test_a_store_the_run_cannot_list_fails_the_run_apart_from_the_store(self) -> None:
        # A store this run could not reach at all is a refusal about the run, which is what
        # the closing clause counts; a store it reached and could not read bills the store's
        # own failure count instead. The two arms answer to different numbers on the same
        # line, so this one pins the refusal wording and the clause together.
        store = self.store()
        store.chmod(0o000)
        self.addCleanup(store.chmod, 0o755)
        code, out, err = self.sweep()
        self.assertEqual(code, 1, out + err)
        self.assertEqual(["cannot read %s: [Errno 13] Permission denied: '%s'"
                          % (store, store)],
                         [line[len("error: "):] for line in error_lines(out, err)],
                         "the kernel's own reason is quoted beside the store it refused")
        self.assertIn("summary: 0 ok, 0 warnings, 0 failed "
                      "(of 0 session directories considered store-wide; "
                      "1 line about this run)", out)

    def test_a_sibling_store_that_vanished_costs_the_run_no_note(self) -> None:
        # A widened sweep opens stores the operator never pointed at, and a sibling the
        # listing found can be gone by the time the read reaches it. Only the repository's
        # own absent directory earns the "no sessions for" lesson; a discovered sibling that
        # is simply not there any more is not the operator aiming at the wrong home.
        self.add("aaaa1111", {"generated_title": "the parent"},
                 {"turnCount": 2, "toolsUsed": ["spawn_subagent"]})
        sibling = self.worktree_store("subagent-01")
        self.add_in(sibling, "bbbb2222", {"generated_title": "gone"}, {"turnCount": 1})
        real_listdir = os.listdir

        def listing(path: object) -> list[str]:
            if str(path) == str(sibling):
                raise FileNotFoundError(2, "No such file or directory")
            return real_listdir(str(path))

        self.patch_os("listdir", listing)
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertEqual([], [line for line in self.notes(out, err)
                              if line.startswith("note: no sessions for")],
                         "the lesson about --home and --repo belongs to the repository's "
                         "own missing store alone")
        self.assertIn("the parent", out)
        self.assertIn("summary: 1 ok, 0 warnings, 0 failed "
                      "(of 1 session directories considered store-wide)", out,
                      "a store that was never listed contributed no denominator")

    def test_an_entry_that_vanished_before_its_stat_costs_no_line_and_no_count(self) -> None:
        # `seen` counts an entry as it produces an outcome, never below the arm that produced
        # it, so an entry that yielded no line at all sits outside the population the warnings
        # and failures are divided by. This is the shape of a child reaped between the
        # listing and the stat.
        self.add("aaaa1111", {"generated_title": "kept"}, {"turnCount": 1})
        gone = self.store() / "bbbb2222"
        gone.mkdir()
        real_lstat = os.lstat

        def lstat(path: object, *args: object, **kwargs: object) -> os.stat_result:
            if str(path) == str(gone):
                raise FileNotFoundError(2, "No such file or directory")
            return real_lstat(str(path))

        self.patch_os("lstat", lstat)
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertEqual([], warning_lines(out, err),
                         "an entry that produced no outcome produces no warning")
        self.assertEqual([], error_lines(out, err))
        self.assertIn("summary: 1 ok, 0 warnings, 0 failed "
                      "(of 1 session directories considered store-wide)", out,
                      "the vanished entry is not in the denominator it never spoke for")

    def test_a_session_directory_that_is_a_link_is_counted_before_it_is_skipped(self) -> None:
        # A store of nothing but links used to report its warnings out of zero directories:
        # the link has to join `seen` on the way to the skip it costs, or the closing line
        # divides a population that does not contain the lines it is describing.
        (self.store() / "bbbb2222").symlink_to(self.home / "somewhere-else")
        self.add("aaaa1111", {"generated_title": "kept"}, {"turnCount": 1})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertEqual(["warning: bbbb2222 is a symlink, skipped"],
                         warning_lines(out, err))
        self.assertIn("summary: 1 ok, 1 warnings, 0 failed "
                      "(of 2 session directories considered store-wide)", out,
                      "the refused link sits inside the population its warning came out of")

    # -- what may reach the two streams ----------------------------------------

    def test_a_row_still_carrying_a_byte_outside_printable_ascii_is_folded(self) -> None:
        # Every cell of a row arrives pre-folded by its own sanitizer, so this arm is the
        # last guard on the stream rather than the usual route to it: the table may never put
        # a byte outside printable ASCII on it, whatever a future column forgets.
        self.assertEqual("plain row", self.module.screen_row("plain row"),
                         "a row that is already ASCII comes back byte for byte, which is "
                         "why a folded lane label must not be folded twice")
        folded = self.module.screen_row("caf\u00e9 \u0085row")
        self.assertTrue(folded.isascii(), folded)
        self.assertEqual("caf\\xe9 \\x85row", folded,
                         "both the accent and the U+0085 separator leave as escapes")

    def test_a_wide_character_at_the_title_cap_is_cut_whole_not_in_half(self) -> None:
        # The cap counts terminal bytes and the cut is taken on the unfolded text, so a cap
        # landing inside one astral character has to back the whole character out: half an
        # escape is a string the reader's own unescape raises on.
        title = "\U0001f600" * 20
        row = self.module.row_for("aaaa1111", {"generated_title": title}, {}, NOW)
        self.assertTrue(row.title.endswith(".."), row.title)
        body = row.title[:-2]
        self.assertLessEqual(len(body), self.module.TITLE_MAX)
        self.assertEqual("\U0001f600" * 4, body.encode("ascii").decode("unicode_escape"),
                         "the cut lands on a whole escape and unescapes back exactly")

    def test_a_session_name_opening_with_a_report_prefix_cannot_forge_a_report_line(self) -> None:
        # Rows and report prose share one stream, and the first column is the head of a
        # store directory name, so a directory named `error: x` printed a row that a reader
        # counting '^error:' took for a report line. The colon goes to a dot and the column
        # keeps its width.
        for name in ("error:deadbeef", "summary:forged", "NOTE: quiet"):
            self.scratch_session(name, {"summary.json": '{"generated_title": "row"}',
                                        "signals.json": '{"turnCount": 1}'})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        rows = [line for line in out.splitlines()
                if not line.startswith(("==", "note:", "warning:", "error:", "summary:"))]
        self.assertEqual(["NOTE. qu", "error.de", "summary."],
                         sorted(line[:8] for line in rows),
                         "each planted name loses its colon to a dot, case-folded, and "
                         "keeps its eight-character column")
        self.assertEqual([], [line for line in out.splitlines() if line.startswith("error:")],
                         "a planted directory name cannot print a line a reader counts as "
                         "a failure")
        self.assertEqual(1, len([line for line in out.splitlines()
                                 if line.startswith("summary:")]),
                         "the run's own closing line is the only summary: on the stream")

    def test_a_tool_name_that_is_not_a_string_is_dropped_by_both_readers(self) -> None:
        # `toolsUsed` is model-written store text: a number, a null and a name that folds to
        # nothing each arrive, and neither the printed set nor the counted one may carry them.
        doc = {"toolsUsed": ["grep", 7, None, "   ", "grep", "\u0001\u0002"]}
        self.assertEqual(("grep",), self.module.tool_names(doc),
                         "the printed reader drops the non-string, the blank and the "
                         "control-only name")
        self.assertEqual(("grep",), self.module.stored_tool_names(doc),
                         "the counted reader agrees, or the fan-out counts a name nobody "
                         "could print")

    def test_a_namespaced_spawn_tool_counts_its_session_as_a_fan_out(self) -> None:
        # The set test admits the verb only whole, so the qualified spelling the store writes
        # as often needs the segment leg beneath it, or a namespaced dispatch reads as a
        # session that ran alone.
        self.add("aaaa1111", {"generated_title": "spawner", "num_messages": 2,
                              "last_active_at": iso(NOW)},
                 {"turnCount": 3, "toolsUsed": ["mcp__fleet__spawn_subagent", "read_file"]})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        self.assertEqual(["note: fan-out: 1 of 1 sessions read spawned a subagent; "
                          "lanes: no lane x1"],
                         [line for line in self.notes(out, err)
                          if line.startswith(self.FAN_OUT_CLOSING_PREFIX)],
                         "the closing line prices the namespaced dispatch as a fan-out")

    def test_the_lane_mix_folds_every_lane_past_the_first_five(self) -> None:
        # The five busiest lanes carry the finding; a store spanning every lane ever
        # configured must not put its whole roster on one line. The count that folds says how
        # much was suppressed, because a hidden lane holding a third of the children is not
        # the finding a hidden lane holding two is.
        for index, lane in enumerate(("lane-a", "lane-b", "lane-c", "lane-d", "lane-e",
                                      "lane-f", "lane-g")):
            self.add("c%07d" % index,
                     {"generated_title": "child %s" % lane, "session_kind": "subagent",
                      "last_active_at": iso(NOW)},
                     {"turnCount": 1, "primaryModelId": lane,
                      "toolsUsed": ["spawn_subagent"]})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        closing = [line for line in self.notes(out, err)
                   if line.startswith(self.FAN_OUT_CLOSING_PREFIX)]
        self.assertEqual(["note: fan-out: 7 of 7 sessions read spawned a subagent; "
                          "lanes: lane-a x1, lane-b x1, lane-c x1, lane-d x1, lane-e x1; "
                          "2 more lanes folded"], closing)
        self.assertNotIn("lane-f", closing[0], "the cut is five lanes, whatever the tail says")
        self.assertNotIn("lane-g", closing[0])

    def test_one_folded_lane_says_lane_and_not_lanes(self) -> None:
        # The same line at exactly one over the cap: the count and the noun have to agree, or
        # a reader reads a roster they were never shown.
        for index, lane in enumerate(("lane-a", "lane-b", "lane-c", "lane-d", "lane-e",
                                      "lane-f")):
            self.add("c%07d" % index,
                     {"generated_title": "child %s" % lane, "session_kind": "subagent",
                      "last_active_at": iso(NOW)},
                     {"turnCount": 1, "primaryModelId": lane,
                      "toolsUsed": ["spawn_subagent"]})
        code, out, err = self.sweep()
        self.assertEqual(code, 0, out + err)
        closing = [line for line in self.notes(out, err)
                   if line.startswith(self.FAN_OUT_CLOSING_PREFIX)]
        self.assertEqual(["note: fan-out: 6 of 6 sessions read spawned a subagent; "
                          "lanes: lane-a x1, lane-b x1, lane-c x1, lane-d x1, lane-e x1; "
                          "1 more lane folded"], closing)

    def test_a_skip_line_in_a_widened_sweep_names_which_document_is_missing(self) -> None:
        # A widened sweep opens stores the operator never pointed at, so its lines name the
        # store; and the line has to say which of the two documents the directory lacks,
        # because "unreadable" for a session that wrote a summary and never got to its
        # signals is a different repair from one that wrote neither.
        self.add("aaaa1111", {"generated_title": "the parent"},
                 {"turnCount": 2, "toolsUsed": ["spawn_subagent"]})
        declared = self.scratch_store("/tmp/pr2-one")
        self.add_in(declared, "bbbb2222", {"generated_title": "no signals"})
        self.add_in(declared, "cccc3333", None, {"turnCount": 1})
        code, out, err = self.sweep(stores=["%2Ftmp%2Fpr2-one"])
        self.assertEqual(code, 0, out + err)
        self.assertEqual(
            ["warning: bbbb2222 has no readable signals.json, skipped "
             "(store %2Ftmp%2Fpr2-one)",
             "warning: cccc3333 has no readable summary.json, skipped "
             "(store %2Ftmp%2Fpr2-one)"],
            warning_lines(out, err),
            "each half-empty directory is named by the one document it never wrote")

    def test_a_seeded_copy_is_named_and_an_ordinary_checkout_is_not(self) -> None:
        # Both skill homes hold a copy the seed writes only when absent, so the one a
        # workspace booted with keeps whatever rules that boot shipped. Nothing in the store
        # tells the two apart, so the question goes to the file that is executing.
        profile_home = self.pin_profile_home()
        for subdir in (".agents", ".coder"):
            copy = self.seeded_copy(profile_home, subdir)
            warning = self.module.seeded_copy_warning(copy)
            self.assertIsNotNone(warning, "%s holds a copy the seed lays absent-only" % subdir)
            self.assertIn("this run is a seeded copy at %s" % copy, str(warning))
            self.assertIn(self.module.TRACKED_SOURCE, str(warning),
                          "the line names the tracked source to run instead")
        self.assertIsNone(
            self.module.seeded_copy_warning(str(HELPERS / PROGRAM)),
            "the checkout's own copy is the one the warning tells the reader to use")
        # An empty HOME is not a home, and expanduser answers `/` for one, so the path this
        # call hands over is the one the unfixed guard did accuse: only the guard on the
        # environment can be what refuses it.
        self.pin_home("")
        self.assertIsNone(
            self.module.seeded_copy_warning(self.seeded_copy("/", ".coder")),
            "with no home to compare against there is no seeded copy to "
            "accuse, and the run prints no warning it cannot support")

    def test_a_home_that_does_not_resolve_to_a_directory_is_no_accusation(self) -> None:
        # expanduser hands a literal `~` to a uid the image's passwd file does not list and
        # the raw value back for a relative HOME. Anchoring either at the cwd would let the
        # verdict turn on where the process happened to start, and would have the CLI name a
        # directory the seed never wrote, so the run keeps silent instead of guessing.
        self.pin_home("profile-home")
        self.assertIsNone(
            self.module.seeded_copy_warning(os.path.join(
                "profile-home", ".agents", "skills", "reflect-and-evolve",
                "scripts", "session_signals.py")),
            "a home that is not an absolute path supports no claim about a seeded copy")
        self.pin_home("~")
        self.assertIsNone(
            self.module.seeded_copy_warning(self.seeded_copy("~", ".agents")),
            "and neither does the literal the unresolved uid gets back")

    def test_a_seeded_home_reached_through_a_link_is_still_named(self) -> None:
        # The candidate is tested as given and as it resolves, so the home has to be offered
        # both ways too: a workspace that mounts or links its skills home elsewhere is still
        # sitting on the copy the seed lays absent-only, and a warning that goes quiet on the
        # linked shape is the one this CLI exists to print.
        real_home = pathlib.Path(self._tmp.name) / "linked-profile-home"
        real_home.mkdir()
        outside = pathlib.Path(self._tmp.name) / "per-owner-volume"
        (outside / ".agents" / "skills" / "reflect-and-evolve" / "scripts").mkdir(parents=True)
        (real_home / ".agents").symlink_to(outside / ".agents")
        self.pin_home(str(real_home))
        copy = str(outside / ".agents" / "skills" / "reflect-and-evolve" / "scripts" /
                   "session_signals.py")
        warning = self.module.seeded_copy_warning(copy)
        self.assertIsNotNone(warning,
                             "a skills home reached through a link is still the seeded home")
        self.assertIn(copy, str(warning), "and the line names the copy the reader can go see")

    def test_a_window_past_the_ceiling_is_a_usage_error(self) -> None:
        # timedelta(days=) raises OverflowError past this bound, so an out-of-range --since
        # has to be a refusal that says the bound rather than a traceback.
        code, out, err = self.cli("--since", str(self.module.MAX_SINCE_DAYS + 1))
        self.assertEqual(2, code, out + err)
        self.assertIn("--since must be %d days or fewer" % self.module.MAX_SINCE_DAYS, err)

    def test_an_empty_home_or_repo_value_is_refused_rather_than_defaulted(self) -> None:
        # `--home "$MISSET"` used to fall through to the real profile store, so a run that
        # meant to read one home ranked another one's sessions and printed the same summary.
        for flag, message in (("--home", "--home needs a directory"),
                              ("--repo", "--repo needs a path")):
            argv = ["--home", str(self.home), "--repo", FIXTURE_REPO]
            argv[argv.index(flag) + 1] = ""
            code, out, err = call_main(self.module, argv)
            self.assertEqual(2, code, out + err)
            self.assertIn(message, err, "%s with an empty value is a usage error" % flag)
            self.assertNotIn("== session signals ==", out,
                             "a refused run reads no store and prints no table")

    def test_a_percent_escaped_repo_value_is_refused(self) -> None:
        # The store key is the absolute cwd with every slash spelled %2F, so a value already
        # carrying an escape reads some other repository's sessions and nothing printed names
        # the store it came from.
        code, out, err = call_main(self.module, ["--home", str(self.home),
                                                 "--repo", "/a%2Fb"])
        self.assertEqual(2, code, out + err)
        self.assertIn("not a %-escaped store name", err)
        self.assertNotIn("== session signals ==", out)


# The plan checker this suite drives alongside tests/python/test_skill_helpers.py, and the
# module name this load uses. The waiver family under `## Waiver` is driven from here as
# well as from tests/bats/ez-micro-plan-width.bats, because Bats bills no statement and no
# branch to //tests:py_coverage, and py_cov.sh holds every helper under templates/common/
# to the seeded floor it prints at `-> seeded helpers`.
PLAN_CHECKER = "ez-micro-plan.plan_check.py"
PLAN_CHECKER_MODULE = "ez_micro_plan_waiver_checker"

# One whole micro-plan in the shape the fat-tail refusal answers for: two producers that
# wait on nothing ship the opening wave, so every producer the plan holds is on the fleet
# while `slots: 4` leaves two seats empty, and T01 holds four files against the checker's
# OWNS_SOFT_MAX of three. It is otherwise the clean fixture the checker's own suite pins,
# so the only finding these tests read is the one each of them asks about.
FAT_TAIL_PLAN = """# Micro-plan: waiver-fixture

<!-- ez-micro-plan v1 -->

## Goal
Add the fixture lane to the search helper and cover it.
- A1: the resolver answers -- check: `grep -q resolve_lane scripts/lib/a.sh`

## Dispatch
- lane: agent-swarm
- slots: 4
- fleet: 15
- cap source: [subagents] max_concurrent in ~/.grok/config.toml
- review: T03, T90, T91
- parent keeps: tests/BUILD.bazel

## Lanes
| lane | owns | role | brief | notes |
|---|---|---|---|---|
| src | scripts/lib/ | general-purpose | ctx/L1-src.md | writer lane |
| map | - | explore | ctx/L1-map.md | skeptic lane |

## Tasks

### T01 -- add the resolver, its reader, and the lane map
- lane: src
- role: general-purpose
- owns: scripts/lib/a.sh, scripts/lib/b.sh, scripts/lib/c.sh, scripts/lib/d.sh
- reads: L0, L1-src
- needs: none
- calls: 8
- done: `grep -q resolve_lane scripts/lib/a.sh`
- report: results/T01.md

### T02 -- cover the resolver
- lane: src
- role: general-purpose
- owns: tests/bats/fixture.bats
- reads: L0, L1-src
- needs: none
- calls: 8
- done: `bats tests/bats/fixture.bats`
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


def call_plan_checker(module: types.ModuleType, argv: list[str]) -> tuple[int, str, str]:
    """Run the plan checker's `main()` the way its CLI does.

    `main()` reads argparse off the process rather than a parameter, so argv is set the
    way a shell invocation sets it -- and argv[0] is the checker's own file name, because
    the answer line names the copy of itself that replied.
    """
    saved = (sys.argv, sys.stdout, sys.stderr)
    out, err = io.StringIO(), io.StringIO()
    sys.argv = [PLAN_CHECKER, *argv]
    try:
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            try:
                code = int(module.main())
            except SystemExit as exc:  # argparse refuses a bad flag
                code = exc.code if isinstance(exc.code, int) else 1
    finally:
        sys.argv, sys.stdout, sys.stderr = saved
    return code, out.getvalue(), err.getvalue()


class PlanWaiverTest(unittest.TestCase):
    """The `## Waiver` family of templates/common/ez-micro-plan.plan_check.py.

    The fat-tail branch is the one under-fan the plan alone proves, so the waiver is the
    only thing that can clear it, and it has two halves: a reason in words that
    `waiver_value` refuses to accept as a placeholder, and an instrument
    `narrow_waiver_instrument` only accepts from the list it can re-run. Both halves are
    read per plan and per wave by `fat_tail_waived`, which is what decides the refusal.
    """

    module: types.ModuleType

    @classmethod
    def setUpClass(cls) -> None:
        cls.module = load_helper(PLAN_CHECKER, PLAN_CHECKER_MODULE)

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="evo-t1-plan-waiver-")
        self.addCleanup(self._tmp.cleanup)
        self.plan_dir = pathlib.Path(self._tmp.name) / ".grok" / "plans" / "waiver-fixture"
        (self.plan_dir / "ctx").mkdir(parents=True)
        (self.plan_dir / "results").mkdir()
        for name, body in (("L0.md", "# contract\n"), ("L1-src.md", "# src lane\n"),
                           ("L1-map.md", "# map lane\n")):
            (self.plan_dir / "ctx" / name).write_text(body, encoding="utf-8")
        # A path no fixture writes, so the checker falls back to its shipped default
        # instead of opening this machine's own ~/.grok/config.toml.
        self.grok_config = str(pathlib.Path(self._tmp.name) / "no-profile" / "config.toml")

    def plan(self, body: str = FAT_TAIL_PLAN) -> str:
        path = self.plan_dir / "plan.md"
        path.write_text(body, encoding="utf-8")
        return str(path)

    def check(self, body: str, *flags: str) -> tuple[int, str, str]:
        return call_plan_checker(self.module, [self.plan(body), "--config",
                                               self.grok_config, *flags])

    def waived(self, *bullets: str) -> str:
        """The fat plan carrying a `## Waiver` section of exactly these bullets."""
        section = "".join("- %s\n" % bullet for bullet in bullets)
        return FAT_TAIL_PLAN.replace(
            "\n## Lanes\n", "\n## Waiver\n%s\n## Lanes\n" % section, 1
        )

    def narrow(self, body: str, task_id: str, reason: str) -> str:
        """Put one wave's own `narrow: <reason>` line on one task block."""
        anchor = "- report: results/%s.md\n" % task_id
        self.assertIn(anchor, body)
        return body.replace(anchor, anchor + "- narrow: %s\n" % reason, 1)

    def sections(self, *bullets: str) -> dict[str, list[str]]:
        """One `## Waiver` section as `split_sections` would hand it to the reader."""
        return {self.module.NARROW_WAIVER_SECTION: ["- %s" % b for b in bullets]}

    def test_the_plan_fixture_without_a_waiver_is_refused_three_ways(self) -> None:
        # The baseline every case below reads against: with no `## Waiver` at all the fat
        # wave is refused by the waiver reader (no instrument, no reason) and by the width
        # rule, so a waiver that clears it has to answer all three.
        code, out, err = self.check(FAT_TAIL_PLAN)
        self.assertEqual(code, 1, out + err)
        self.assertEqual(3, len(error_lines(out, err)), out + err)
        self.assertIn("names no instrument the checker can re-run", out)
        self.assertIn("waives the fat wave but states no reason", out)
        self.assertIn("with every producer shipped, and T01 owns more than the 3 files",
                      out)
        self.assertIn(self.module.OPENING_WAVE_FAT_TAIL, out)

    def test_a_waiver_naming_a_real_instrument_clears_the_fat_wave(self) -> None:
        body = self.waived("narrow waves ok: the three boxes were already saturated",
                           "instrument: cost-line")
        code, out, err = self.check(body)
        self.assertEqual(code, 0, out + err)
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertNotIn("Waiver", out + err)

    def test_a_waiver_without_an_instrument_names_the_four_it_accepts(self) -> None:
        # A reason alone is half a waiver: the plan still has to name a measurement, and
        # the refusal lists the four it would have re-run.
        body = self.waived("narrow waves ok: the three boxes were already saturated")
        code, out, err = self.check(body)
        self.assertEqual(code, 1, out + err)
        self.assertEqual(2, len(error_lines(out, err)), out + err)
        self.assertIn("names no instrument the checker can re-run", out)
        for instrument in self.module.NARROW_WAIVER_INSTRUMENTS:
            self.assertIn(instrument, out,
                          "the refusal has to list what would have answered")
        self.assertNotIn("states no reason", out,
                         "the plan did state one, so the refusal says only what is missing")

    def test_an_instrument_off_the_list_names_nothing_checkable(self) -> None:
        for named in ("vibes", "cost line", "costline", "the cost line"):
            with self.subTest(instrument=named):
                report = self.module.Report()
                sections = self.sections(
                    "narrow waves ok: the three boxes were already saturated",
                    "instrument: %s" % named,
                )
                self.assertIsNone(
                    self.module.narrow_waiver_instrument(sections, report),
                    "an instrument off the list is the nothing the rule asks for",
                )
                self.assertEqual(1, len(report.errors), report.errors)
                self.assertIn("names no instrument the checker can re-run",
                              report.errors[0])

    def test_each_listed_instrument_is_read_back_by_its_own_name(self) -> None:
        for named in self.module.NARROW_WAIVER_INSTRUMENTS:
            with self.subTest(instrument=named):
                report = self.module.Report()
                sections = self.sections("instrument: %s" % named)
                self.assertEqual(
                    named, self.module.narrow_waiver_instrument(sections, report),
                    "the reader answers the measurement a reviewer can re-run",
                )
                self.assertEqual([], report.errors)

    def test_a_placeholder_reason_is_the_empty_value_wearing_a_word(self) -> None:
        for placeholder in self.module.NARROW_WAVES_UNWAIVED:
            with self.subTest(reason=placeholder):
                body = self.waived("narrow waves ok: %s" % placeholder,
                                   "instrument: ready-line")
                code, out, err = self.check(body)
                self.assertEqual(code, 1, out + err)
                self.assertIn("waives the fat wave but states no reason", out)
                self.assertIn("T01 owns more than the 3 files", out)

    def test_the_fat_task_cannot_waive_its_own_tail(self) -> None:
        body = self.narrow(self.waived("instrument: subagent-check"),
                           "T01", "one file per child is not possible")
        code, out, err = self.check(body)
        self.assertEqual(code, 1, out + err)
        self.assertIn("the `narrow:` reason waiving the fat wave is written by T01", out)
        self.assertIn("the fat task cannot waive its own tail", out)

    def test_a_thin_task_s_narrow_line_speaks_for_its_wave(self) -> None:
        body = self.narrow(self.waived("instrument: subagents-table"),
                           "T02", "the second producer is one bats file")
        code, out, err = self.check(body)
        self.assertEqual(code, 0, out + err)
        self.assertEqual([], error_lines(out, err), out + err)

    def test_the_waiver_reader_answers_both_halves_apart(self) -> None:
        # The returned value, not just the printed line: the two halves are decided
        # separately, and each missing half prints its own refusal.
        both = self.sections("narrow waves ok: the boxes were saturated",
                             "instrument: cost-line")
        report = self.module.Report()
        self.assertTrue(
            self.module.fat_tail_waived(both, [{"id": "T01"}], ["T01"], report))
        self.assertEqual([], report.errors)

        reason_only = self.sections("narrow waves ok: the boxes were saturated")
        report = self.module.Report()
        self.assertFalse(
            self.module.fat_tail_waived(reason_only, [{"id": "T01"}], ["T01"], report))
        self.assertEqual(1, len(report.errors), report.errors)
        self.assertIn("names no instrument", report.errors[0])

        # A `narrow:` line on the fat task is a reason the waiver reader will not take,
        # and it says who wrote it rather than saying the reason is missing.
        instrument_only = self.sections("instrument: ready-line")
        self_waived = [{"id": "T01", "narrow": "the split is impossible"}]
        report = self.module.Report()
        self.assertFalse(
            self.module.fat_tail_waived(instrument_only, self_waived, ["T01"], report))
        self.assertEqual(1, len(report.errors), report.errors)
        self.assertIn("written by T01", report.errors[0])
        self.assertIn("cannot waive its own tail", report.errors[0])

        # The same line on a task that is not fat is the wave speaking for itself.
        thin = [{"id": "T01"}, {"id": "T02", "narrow": "one bats file, nothing to split"}]
        report = self.module.Report()
        self.assertTrue(self.module.fat_tail_waived(instrument_only, thin, ["T01"], report))
        self.assertEqual([], report.errors)

    def test_a_plan_path_with_no_plans_tail_answers_no_root(self) -> None:
        # The provenance note reads the checkout off the plan's own path shape, so the
        # walk-up has to stop with None rather than name whatever neighbour holds a
        # marker, and stop at the mount point rather than spin past it.
        self.assertIsNone(self.module.plan_repo_root("plan.md"),
                          "a bare name carries no checkout in it")
        self.assertIsNone(self.module.plan_repo_root("/plan.md"),
                          "the walk-up ends at the mount point, not before it")

    def test_the_answer_names_the_seed_the_plan_s_repo_holds(self) -> None:
        # Two copies of this checker answer on a stack box, and only the seed grows, so
        # a parent driving the materialized twin has to be able to see it did.
        repo = pathlib.Path(self._tmp.name) / "seed-repo"
        plan_dir = repo / ".grok" / "plans" / "waiver-fixture"
        plan_dir.mkdir(parents=True)
        plan = plan_dir / "plan.md"
        plan.write_text(FAT_TAIL_PLAN, encoding="utf-8")
        twin = repo / "templates" / "common" / PLAN_CHECKER
        twin.parent.mkdir(parents=True)
        twin.write_text("# the materialized twin\n", encoding="utf-8")
        note = self.module.checker_provenance(str(plan))
        self.assertIn("note: checker", note)
        self.assertIn("this plan's repo holds", note)
        self.assertIn(str(twin), note)


if __name__ == "__main__":
    unittest.main()

