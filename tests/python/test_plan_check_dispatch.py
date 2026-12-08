#!/usr/bin/env python3
"""Unit tests for the dispatch half of templates/common/ez-micro-plan.plan_check.py.

The sibling suite (tests/python/test_skill_helpers.py) drives this checker's parsing
and rule-validation half. This file owns the other half: what `--ready` hands back,
what it refuses to hand back, how the wave is priced against the session's slots and
the plan's `fleet:`, the `--json` record, and the exit code the `__main__` wrapper
leaves behind.

Every fixture profile here is written by the test that asks. Nothing in this file
reads this machine's ~/.grok/config.toml: the width rules answer to the `[subagents]`
block of the file named by `--config`, so a fixture is the only honest witness.

Run: python3 -m unittest discover -s tests/python -p 'test_plan_check_dispatch.py' -t .
"""

from __future__ import annotations

import contextlib
import importlib.util
import io
import json
import os
import pathlib
import runpy
import sys
import tempfile
import types
import unittest
from typing import TypedDict, Union, Unpack

REPO_ROOT = pathlib.Path(__file__).resolve().parents[2]
HELPERS = REPO_ROOT / "templates" / "common"
PLAN_CHECK = "ez-micro-plan.plan_check.py"

# The payload group //tests:py_coverage has to carry for this file to arrive in the
# runfiles tree at all. An absent helper under `bazelisk test` is that missing data
# edge, not a broken program, so it fails there and names the label; out of Bazel the
# same tree may simply lack the payload, and that is a skip.
PAYLOAD_LABEL = "//templates/common:payload"

JsonValue = Union["JsonDict", "JsonArray", str, int, float, bool, None]
JsonDict = dict[str, "JsonValue"]
JsonArray = list["JsonValue"]


class TaskBlock(TypedDict):
    """One `## Tasks` block: the heading the checker keeps and the field map it parses."""

    id: str
    heading: str | None
    fields: dict[str, str]


class RenderKw(TypedDict, total=False):
    """`render_plan`'s keywords, spelled once so the wrappers can forward them."""

    states: dict[str, str]
    slots: str
    fleet: str | None
    review: str | None
    lane: str
    dispatch_extra: list[str] | None
    lane_rows: list[str] | None
    parent_keeps: bool
    cap_source: bool


def load_helper(filename: str, module_name: str) -> types.ModuleType:
    """Import one seeded helper by path, as the CLI that runs it would."""
    path = HELPERS / filename
    if not path.is_file():
        message = "%s is not in the tree; //tests:py_coverage needs data = [%s]" % (
            filename,
            PAYLOAD_LABEL,
        )
        if os.environ.get("TEST_TMPDIR"):
            # A skip under `bazelisk test` would bill nothing and still print ok.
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
    """Run the checker's `main()` with argv, returning (exit code, stdout, stderr)."""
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


def run_as_main(path: pathlib.Path, argv: list[str]) -> tuple[int, str, str]:
    """Execute the file the way `python3 plan_check.py` does, so `__main__` runs."""
    saved = (sys.argv, sys.stdout, sys.stderr)
    out, err = io.StringIO(), io.StringIO()
    sys.argv = [str(path), *argv]
    code: int
    try:
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            try:
                runpy.run_path(str(path), run_name="__main__")
            except SystemExit as exc:
                code = exc.code if isinstance(exc.code, int) else 1
    finally:
        sys.argv, sys.stdout, sys.stderr = saved
    return code, out.getvalue(), err.getvalue()


def error_lines(*texts: str) -> list[str]:
    """The `error:` lines a checker printed, which is what its exit code answers to."""
    return [
        line
        for text in texts
        for line in text.splitlines()
        if line.startswith("error:")
    ]


def warning_lines(*texts: str) -> list[str]:
    """The `warning:` lines a checker printed, which never move the exit code alone."""
    return [
        line
        for text in texts
        for line in text.splitlines()
        if line.startswith("warning:")
    ]


def load_json_prefix(text: str, label: str) -> tuple[JsonDict, str]:
    """Parse the one JSON document *text* starts with, and return it with the tail.

    `--ready --json` prints the record and then the dispatchable ids, so the tail is
    part of that mode's contract rather than noise to drop.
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


TASK_FIELDS = ("lane", "role", "owns", "reads", "needs", "calls", "done", "report")


def producer(task_id: str, **over: str) -> TaskBlock:
    """One writer task block, the shape the fleet dispatches a writer with."""
    fields = {
        "lane": "src",
        "role": "general-purpose",
        "owns": "%s.py" % task_id.lower(),
        "reads": "L0, L1-src",
        "needs": "none",
        "calls": "8",
        "done": "test -f %s.py" % task_id.lower(),
        "report": "results/%s.md" % task_id,
    }
    fields.update(over)
    return {"id": task_id, "heading": "%s work" % task_id.lower(), "fields": fields}


def skeptic(task_id: str, needs: str, **over: str) -> TaskBlock:
    """One mapper task block, the shape the `review:` panel is built from."""
    fields = {
        "lane": "map",
        "role": "explore",
        "owns": "-",
        "reads": "L0, L1-map",
        "needs": needs,
        "calls": "6",
        "done": "results/%s.md quotes each done check" % task_id,
        "report": "results/%s.md" % task_id,
    }
    fields.update(over)
    return {"id": task_id, "heading": "%s angle" % task_id.lower(), "fields": fields}


def render_plan(
    tasks: list[TaskBlock],
    *,
    states: dict[str, str] | None = None,
    slots: str = "3",
    fleet: str | None = None,
    review: str | None = "T90, T91, T92",
    lane: str = "agent-swarm",
    dispatch_extra: list[str] | None = None,
    lane_rows: list[str] | None = None,
    parent_keeps: bool = True,
    cap_source: bool = True,
) -> str:
    """Compose one plan the checker accepts, from the task blocks a test names."""
    dispatch = ["- lane: %s" % lane, "- slots: %s" % slots]
    if cap_source:
        dispatch.append(
            "- cap source: [subagents] max_concurrent in ~/.grok/config.toml"
        )
    if review is not None:
        dispatch.append("- review: %s" % review)
    if parent_keeps:
        dispatch.append("- parent keeps: tests/BUILD.bazel")
    if fleet is not None:
        dispatch.append("- fleet: %s" % fleet)
    dispatch += list(dispatch_extra or [])

    lanes = list(
        lane_rows
        or [
            "| src | a.py | general-purpose | ctx/L1-src.md | writers |",
            "| map | - | explore | ctx/L1-map.md | readers |",
        ]
    )

    blocks = []
    for task in tasks:
        lines = ["### %s -- %s" % (task["id"], task["heading"] or "")]
        rest = dict(task["fields"])
        for key in TASK_FIELDS:
            if key in rest:
                lines.append("- %s: %s" % (key, rest.pop(key)))
        lines += ["- %s: %s" % (key, rest[key]) for key in sorted(rest)]
        blocks.append("\n".join(lines))

    rows = [
        "| task | state | wave | slot | result | verified |",
        "|---|---|---|---|---|---|",
    ]
    for task in tasks:
        rows.append(
            "| %s | %s | - | - | - | no |"
            % (task["id"], (states or {}).get(task["id"], "ready"))
        )

    return "\n".join(
        [
            "# Micro-plan: dispatch-fixture",
            "",
            "<!-- ez-micro-plan v1 -->",
            "",
            "## Goal",
            "Price the wave before the fleet is dispatched.",
            "- A1: the checker prints the wave -- check: "
            "`grep -q ready_wave templates/common/ez-micro-plan.plan_check.py`",
            "",
            "## Dispatch",
            *dispatch,
            "",
            "## Lanes",
            "| lane | owns | role | brief | notes |",
            "|---|---|---|---|---|",
            *lanes,
            "",
            "## Tasks",
            "",
            "\n\n".join(blocks),
            "",
            "## Ledger",
            *rows,
            "",
            "## Not doing",
            "- no change to the LiteLLM config",
            "",
        ]
    )


WAIVER = "- narrow waves ok: one file per task, the graph decides the rest"
PANEL_NEEDS_ALL = "T01, T02, T03, T04, T05, T06, T07, T08"
# The later-wave saturation refusal in full, the line `check_level_width` answers with
# once a wave goes out narrower than the seats nobody is already holding. It is an
# error, so the exit code and the whole sentence are both part of the contract.
LATER_WAVE_REFUSAL = (
    "error: wave 2 is 3 tasks wide against 4 slots; the fleet "
    "idles, so split the coarse tasks further, or say why in "
    "`narrow:`"
)


class PlanDispatchTest(unittest.TestCase):
    """The dispatch, ready-wave, budget, output, and CLI half of the checker."""

    module: types.ModuleType

    @classmethod
    def setUpClass(cls) -> None:
        cls.module = load_helper(PLAN_CHECK, "ez_plan_check_dispatch")

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="evo-t1-plan-dispatch-")
        self.addCleanup(self._tmp.cleanup)
        self.plan_dir = pathlib.Path(self._tmp.name) / ".grok/plans/fixture"
        (self.plan_dir / "ctx").mkdir(parents=True)
        (self.plan_dir / "results").mkdir(parents=True)
        for name in ("L0.md", "L1-src.md", "L1-map.md", "L1-spare.md"):
            (self.plan_dir / "ctx" / name).write_text("# %s\n" % name, encoding="utf-8")

    # -- fixtures -------------------------------------------------------------

    def profile(self, body: str) -> str:
        """One rendered-profile fixture, by the path the checker is told to read."""
        path = pathlib.Path(self._tmp.name) / "config.toml"
        path.write_text(body, encoding="utf-8")
        return str(path)

    def session_profile(self, width: int) -> str:
        # max_depth 2 keeps check_spawn_depth out of the way: these tests price waves.
        return self.profile("[subagents]\nmax_concurrent = %d\nmax_depth = 2\n" % width)

    def write_plan(self, body: str) -> str:
        path = self.plan_dir / "plan.md"
        path.write_text(body, encoding="utf-8")
        return str(path)

    def base_tasks(self) -> list[TaskBlock]:
        return [
            producer("T01"),
            producer("T02"),
            producer("T03"),
            skeptic("T90", "T01, T02, T03"),
            skeptic("T91", "T01, T02, T03"),
            skeptic("T92", "T01, T02, T03"),
        ]

    def base_plan(
        self, tasks: list[TaskBlock] | None = None, **kw: Unpack[RenderKw]
    ) -> str:
        kw.setdefault("slots", "3")
        return render_plan(tasks or self.base_tasks(), **kw)

    def wide_tasks(self, ready: int) -> list[TaskBlock]:
        """`ready` unblocked producers, one task behind the first, then the panel."""
        producers = [producer("T%02d" % n) for n in range(1, ready + 1)]
        producers.append(producer("T%02d" % (ready + 1), needs="T01"))
        needs = ", ".join(task["id"] for task in producers)
        return producers + [
            skeptic("T90", needs),
            skeptic("T91", needs),
            skeptic("T92", needs),
        ]

    def level_tasks(self, **over: dict[str, str]) -> list[TaskBlock]:
        """Three producers, three mid-level tasks, one deep task, then the panel.

        T01 goes out early (its Ledger row says `running`), which is what makes the
        forecast speak about a level the plan is already standing on.
        """
        shape = [
            ("T04", "T01"),
            ("T05", "T02"),
            ("T06", "T03"),
            ("T07", "T04"),
            ("T08", "T07"),
        ]
        tasks = [producer("T01"), producer("T02"), producer("T03")]
        for task_id, need in shape:
            task = producer(task_id, needs=need)
            task["fields"].update(over.get(task_id, {}))
            tasks.append(task)
        return tasks + [
            skeptic("T90", PANEL_NEEDS_ALL),
            skeptic("T91", PANEL_NEEDS_ALL),
            skeptic("T92", PANEL_NEEDS_ALL),
        ]

    def level_plan(
        self, over: dict[str, dict[str, str]] | None = None, **kw: Unpack[RenderKw]
    ) -> str:
        kw.setdefault("slots", "5")
        kw.setdefault("states", {"T01": "running"})
        return render_plan(self.level_tasks(**(over or {})), **kw)

    def check(
        self, plan: str, config: str | None = None, *flags: str
    ) -> tuple[int, str, str]:
        return call_main(
            self.module, [plan, "--config", config or self.session_profile(3), *flags]
        )

    # -- the ready wave -------------------------------------------------------

    def test_ready_names_only_the_unblocked_tasks(self) -> None:
        code, out, err = self.check(self.write_plan(self.base_plan()), None, "--ready")
        self.assertEqual(code, 0, out + err)
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(out.splitlines()[-3:], ["T01", "T02", "T03"], out)
        self.assertNotIn("T90", out, "the panel still needs every producer")
        self.assertIn(
            "summary: 6 tasks | 2 lanes | 3 slots | wave width 3 | "
            "0 errors, 0 warnings",
            out,
        )

    def test_ready_caps_the_wave_at_the_slot_count(self) -> None:
        # Four unblocked tasks, two seats: the wave stops when the seats fill, and the
        # count it reports is still everything the graph unblocks.
        plan = self.write_plan(render_plan(self.wide_tasks(4), slots="2"))
        code, out, err = self.check(plan, self.session_profile(2), "--ready")
        self.assertEqual(code, 0, out + err)
        self.assertEqual(out.splitlines()[-2:], ["T01", "T02"], out)
        self.assertIn("wave width 2", out)
        self.assertIn(
            "ready: 4 | wave: 2 | slots: 2 | slots source: plan+config | "
            "session slots: 2 (",
            err,
        )

    def test_ready_prints_the_stream_bill_on_stderr(self) -> None:
        code, out, err = self.check(self.write_plan(self.base_plan()), None, "--ready")
        self.assertEqual(code, 0, out + err)
        self.assertIn("cost: 3 streams of 24", err)

    def test_a_finished_plan_reports_an_empty_wave(self) -> None:
        done = {task["id"]: "done" for task in self.base_tasks()}
        plan = self.write_plan(self.base_plan(states=done))
        code, out, err = self.check(plan, None, "--ready")
        self.assertEqual(code, 0, out + err)
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual([], warning_lines(out, err), out + err)
        self.assertIn("wave width 0", out)
        self.assertIn("cost: 0 streams of 24", err)
        self.assertIn("ready: 0 | wave: 0 | slots: 3", err)

    # -- the two budgets ------------------------------------------------------

    def test_a_wave_the_fleet_cannot_pay_for_stops_at_the_fleet(self) -> None:
        # Four ready single-stream tasks, four slots, three streams: the wave takes the
        # fleet down to its last stream with a seat still free, which is the boxes being
        # used up rather than a split left coarse, so no width rule fires.
        plan = self.write_plan(render_plan(self.wide_tasks(4), slots="4", fleet="3"))
        code, out, err = self.check(plan, self.session_profile(4), "--ready")
        self.assertEqual(code, 0, out + err)
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual([], warning_lines(out, err), out + err)
        self.assertEqual(out.splitlines()[-3:], ["T01", "T02", "T03"], out)
        self.assertNotIn("wave 1 is", out)
        self.assertIn("cost: 3 streams of 3", err)
        self.assertIn("ready: 4 | wave: 3 | slots: 4", err)

    def test_a_spawner_that_asks_more_streams_than_the_fleet_is_refused(self) -> None:
        tasks = self.base_tasks()
        tasks[2]["fields"].update(
            {"owns": "-", "role": "explore", "lane": "map", "spawns": "24"}
        )
        plan = self.write_plan(render_plan(tasks, slots="3"))
        code, out, err = self.check(plan, None, "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn(
            "T03 and its 24 children need 25 streams; the fleet holds 24", out
        )

    def test_a_spawner_ships_nothing_and_its_count_is_a_number(self) -> None:
        # A spawner pays for every child it fans out, so it is not also a writer, and a
        # `spawns:` the checker cannot read is not a fan-out anyone dispatched.
        shipped = self.base_tasks()
        shipped[2]["fields"]["spawns"] = "2"
        code, out, err = self.check(
            self.write_plan(render_plan(shipped, slots="3")), None, "--no-files"
        )
        self.assertEqual(code, 1, out + err)
        self.assertIn(
            "T03 spawns 2 children but owns t03.py; a spawner ships nothing", out
        )
        unreadable = self.base_tasks()
        unreadable[2]["fields"].update(
            {"owns": "-", "role": "explore", "lane": "map", "spawns": "a few"}
        )
        code, out, err = self.check(
            self.write_plan(render_plan(unreadable, slots="3")), None, "--no-files"
        )
        self.assertEqual(code, 1, out + err)
        self.assertIn("T03 spawns 'a few' is not a number", out)

    def test_wave_one_pays_for_its_own_fan_out(self) -> None:
        # Slots and candidates both say three seats; the third candidate is a spawner
        # the streams cannot carry, so it is skipped and a seat goes out empty.
        tasks = [
            producer("T01"),
            producer("T02"),
            producer("T03", owns="-", role="explore", lane="map", spawns="2"),
            skeptic("T90", "T01, T02, T03"),
            skeptic("T91", "T01, T02, T03"),
            skeptic("T92", "T01, T02, T03"),
        ]
        plan = self.write_plan(render_plan(tasks, slots="3", fleet="3"))
        code, out, err = self.check(plan, self.session_profile(3), "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn(
            "wave 1 costs 2 streams against a fleet of 3; a spawner pays "
            "for its children, so narrow the fan-out",
            out,
        )

    def test_a_narrow_opening_wave_is_refused_and_a_reason_waives_it(self) -> None:
        # Three tasks may go out into four seats, and the fourth producer hides behind
        # the first, so the split is what left the seat empty.
        tasks = self.wide_tasks(3)
        plan = self.write_plan(render_plan(tasks, slots="4"))
        code, out, err = self.check(plan, self.session_profile(4), "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn(
            "wave 1 is 3 tasks wide against 4 slots; the fleet idles, so "
            "split the coarse tasks further",
            out,
        )
        waived = self.write_plan(render_plan(tasks, slots="4", dispatch_extra=[WAIVER]))
        code, out, err = self.check(waived, self.session_profile(4), "--ready")
        self.assertEqual(code, 0, out + err)
        self.assertEqual([], error_lines(out, err), out + err)
        # A placeholder is the empty value wearing a word: it waives nothing.
        placeholder = self.write_plan(
            render_plan(tasks, slots="4", dispatch_extra=["- narrow waves ok: tbd"])
        )
        code, out, err = self.check(placeholder, self.session_profile(4), "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("wave 1 is 3 tasks wide against 4 slots", out)

    # -- the level forecast ---------------------------------------------------

    def test_a_level_that_cannot_fill_its_slots_is_refused(self) -> None:
        # Either T04 fans out or T04 ships two files, so the level's first task is not
        # thin: the split still has something to cut, and the level that leaves a seat
        # empty is refused outright, naming the wave, how wide it went out, and the
        # free seats it left idle.
        fan_out = {
            "T04": {
                "owns": "-",
                "role": "explore",
                "lane": "map",
                "reads": "L0, L1-map",
                "spawns": "1",
            },
            "T05": {"owns": "t05.py, extra.py"},
        }
        two_files = {"T04": {"owns": "t04.py, extra.py"}}
        for label, over in (("fan-out", fan_out), ("two files", two_files)):
            with self.subTest(split=label):
                plan = self.write_plan(self.level_plan(over=over))
                code, out, err = self.check(plan, self.session_profile(5), "--ready")
                self.assertEqual(code, 1, out + err)
                self.assertEqual([LATER_WAVE_REFUSAL], error_lines(out, err), out + err)
                self.assertEqual([], warning_lines(out, err), out + err)

    def test_a_level_the_fleet_bound_already_explains_stays_silent(self) -> None:
        plan = self.write_plan(self.level_plan(fleet="3"))
        code, out, err = self.check(plan, self.session_profile(5), "--ready")
        self.assertEqual(code, 0, out + err)
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual([], warning_lines(out, err), out + err)
        self.assertNotIn("wave 2 is", out)
        # The same plan with the streams back is the narrow level again, and the
        # finding it owes is the refusal, not a nudge the exit code walks past.
        wide = self.write_plan(self.level_plan())
        code, out, err = self.check(wide, self.session_profile(5), "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertEqual([LATER_WAVE_REFUSAL], error_lines(out, err), out + err)
        # And a level that fills every seat nobody is already holding owes no finding:
        # the seats the running row stands on are not this level's to fill.
        filled = self.write_plan(self.level_plan(slots="4"))
        code, out, err = self.check(filled, self.session_profile(4), "--ready")
        self.assertEqual(code, 0, out + err)
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual([], warning_lines(out, err), out + err)
        self.assertNotIn("wave 2 is", out)

    def test_a_level_whose_tasks_are_already_thin_stays_silent(self) -> None:
        # One file, a micro call budget, no children: nothing a split could produce.
        thin = {"calls": "5"}
        plan = self.write_plan(
            self.level_plan(
                over={"T04": dict(thin), "T05": dict(thin), "T06": dict(thin)}
            )
        )
        code, out, err = self.check(plan, self.session_profile(5), "--ready")
        self.assertEqual(code, 0, out + err)
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual([], warning_lines(out, err), out + err)
        self.assertNotIn("wave 2 is", out)

    def test_a_wave_nothing_can_dispatch_names_what_is_stranded(self) -> None:
        # Three producers landed, and the rest of the graph waits on each other with
        # nothing running: the panel will never go out, and every id printed is off the
        # parsed needs graph rather than a dependency the plan never carried.
        plan = self.write_plan(
            self.level_plan(
                states={"T01": "done", "T02": "done", "T03": "done"},
                over={
                    "T04": {"needs": "T05"},
                    "T05": {"needs": "T06"},
                    "T06": {"needs": "T05"},
                },
            )
        )
        code, out, err = self.check(plan, self.session_profile(5), "--ready")
        self.assertIn("left and nothing can be dispatched, ready or running", out)
        self.assertIn("T05 waits on T06", out)
        self.assertIn("T06 waits on T05", out)

    def test_a_failed_row_is_named_as_the_thing_holding_the_tail(self) -> None:
        states = {"T01": "done", "T02": "done", "T03": "failed"}
        plan = self.write_plan(self.base_plan(states=states))
        code, out, err = self.check(plan, None, "--ready")
        self.assertEqual(code, 0, out + err)
        self.assertIn(
            "left and nothing can be dispatched, ready or running; "
            "T03 is failed and holds T90, T91, T92",
            out,
        )

    def test_a_stalled_skeptic_says_so_without_a_need(self) -> None:
        states = {task["id"]: "done" for task in self.base_tasks()}
        states["T90"] = "failed"
        states["T91"] = "blocked"
        states["T92"] = "blocked"
        plan = self.write_plan(self.base_plan(states=states))
        code, out, err = self.check(plan, None, "--ready")
        self.assertEqual(code, 0, out + err)
        self.assertIn("T90 is failed and waits on nothing", out)
        self.assertIn("T91 is blocked and waits on nothing", out)

    # -- where the slot count comes from --------------------------------------

    def test_an_absent_slots_key_inherits_the_live_profile(self) -> None:
        # A plan that names no width inherits the session's count silently: the ceiling
        # is no longer the document's to declare, so no finding is owed for it. The
        # three-producer fixture wave is narrow against the 5 it inherits, and that
        # width is the fixture's shape rather than what it proves: the waiver speaks
        # for it so the assertions stay on the slots source.
        plan = self.write_plan(
            self.base_plan(dispatch_extra=[WAIVER]).replace("- slots: 3\n", "")
        )
        config = self.session_profile(5)
        code, out, err = self.check(plan, config, "--ready")
        self.assertEqual(code, 0, out + err)
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertIn("slots source: config | session slots: 5 (", err)
        record, _ = load_json_prefix(
            self.check(plan, config, "--ready", "--json")[1], "inherited slots"
        )
        self.assertEqual(as_int(record["slots"], "slots"), 5)
        self.assertEqual(record["slots_source"], "config")
        self.assertEqual(as_int(record["slots_configured"], "slots_configured"), 5)

    def test_a_profile_that_reads_no_width_falls_back_to_the_default(self) -> None:
        # Waived for the same reason as the inherit test beside it: this fixture
        # prices the fallback default, and its three-task wave is narrow against 24
        # only because the plan stopped declaring its own width. The plan that keeps
        # `- slots: 3` at the foot of this test stays unwavoured.
        plan = self.write_plan(
            self.base_plan(dispatch_extra=[WAIVER]).replace("- slots: 3\n", "")
        )
        empty = self.profile("[subagents]\nenabled = true\n")
        code, out, err = self.check(plan, empty, "--ready")
        self.assertEqual(code, 0, out + err)
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertIn("slots source: default | session slots: 24 (", err)
        self.assertIn("no width read", err)
        record, _ = load_json_prefix(
            self.check(plan, empty, "--ready", "--json")[1], "defaulted slots"
        )
        self.assertEqual(as_int(record["slots"], "slots"), 24)
        self.assertEqual(record["slots_source"], "default")
        self.assertIn("no width read", err)
        # A machine that rendered no width contradicts nobody, so the plan that named
        # its own number checks clean there too.
        code, out, err = self.check(self.write_plan(self.base_plan()), empty, "--ready")
        self.assertEqual(code, 0, out + err)
        self.assertEqual([], error_lines(out, err), out + err)

    def test_the_command_line_slots_outrank_the_plan_and_the_profile(self) -> None:
        # The caller who names the number owns the consequence: neither the plan's
        # figure nor the profile's argues with it.
        code, out, err = self.check(
            self.write_plan(self.base_plan()),
            self.session_profile(9),
            "--ready",
            "--json",
            "--slots",
            "2",
        )
        self.assertEqual(code, 0, out + err)
        self.assertEqual([], error_lines(out, err), out + err)
        record, tail = load_json_prefix(out, "cli slots")
        self.assertEqual(as_int(record["slots"], "slots"), 2)
        self.assertEqual(record["slots_source"], "cli")
        self.assertEqual(as_list(record["ready"], "ready"), ["T01", "T02"])
        self.assertEqual(as_int(record["ready_count"], "ready_count"), 3)
        self.assertEqual(tail.split(), ["T01", "T02"])

    def test_a_slots_value_that_is_not_a_count_is_refused(self) -> None:
        body = self.base_plan().replace("- slots: 3\n", "- slots: about four\n")
        code, out, err = self.check(self.write_plan(body), self.session_profile(3))
        self.assertEqual(code, 1, out + err)
        self.assertIn(
            "Dispatch slots 'about four' is not a count; the session's 3 "
            "is the ceiling",
            out,
        )
        self.assertEqual(len(error_lines(out, err)), 1, out)

    def test_a_slot_count_below_one_is_refused(self) -> None:
        code, out, err = self.check(
            self.write_plan(self.base_plan()), None, "--slots", "0"
        )
        self.assertEqual(code, 1, out + err)
        self.assertIn("slots must be at least 1", out)
        self.assertEqual(len(error_lines(out, err)), 1, out)
        self.assertIn("wave width 1", out)

    def test_a_plan_wider_than_the_live_profile_is_refused(self) -> None:
        # The remembered cap is the failure this pins: the plan's own number cannot
        # outsize the ceiling the session's profile actually hands it.
        body = self.base_plan().replace("- slots: 3\n", "- slots: 9\n")
        code, out, err = self.check(self.write_plan(body), self.session_profile(3))
        self.assertEqual(code, 1, out + err)
        self.assertTrue(
            any(
                "this session has 3 slots ([subagents] max_concurrent in " in line
                for line in error_lines(out, err)
            ),
            out + err,
        )
        # Sizing a small plan honestly is the nudge, not the refusal: the same profile
        # prices a plan that asked for fewer seats than it owns.
        narrow = self.base_plan().replace("- slots: 3\n", "- slots: 2\n")
        code, out, err = self.check(
            self.write_plan(narrow), self.session_profile(3), "--ready"
        )
        self.assertEqual(code, 0, out + err)
        self.assertIn(
            "Dispatch declares slots: 2, but this session has 3 slots "
            "([subagents] max_concurrent in ",
            out,
        )
        self.assertIn("1 slot sit idle against the session's real ceiling", out)

    def test_the_fleet_key_must_be_a_stream_count(self) -> None:
        code, out, err = self.check(self.write_plan(self.base_plan(fleet="wide")), None)
        self.assertEqual(code, 0, out + err)
        self.assertIn("Dispatch fleet 'wide' is not a stream count; using 24", out)

    # -- the --json record ----------------------------------------------------

    def test_json_shape_is_stable_and_ready_appends_the_ids(self) -> None:
        code, out, err = self.check(
            self.write_plan(self.base_plan()), None, "--ready", "--json"
        )
        self.assertEqual(code, 0, out + err)
        record, tail = load_json_prefix(out, "dispatch --json")
        self.assertEqual(
            sorted(record),
            [
                "cost",
                "errors",
                "fleet",
                "in_flight",
                "lanes",
                "plan",
                "ready",
                "ready_count",
                "slots",
                "slots_configured",
                "slots_source",
                "tasks",
                "warnings",
                "wave",
                "wave_streams",
            ],
        )
        self.assertEqual(as_list(record["ready"], "ready"), ["T01", "T02", "T03"])
        self.assertEqual(as_int(record["ready_count"], "ready_count"), 3)
        self.assertEqual(as_int(record["wave"], "wave"), 3)
        self.assertEqual(as_int(record["wave_streams"], "wave_streams"), 3)
        self.assertEqual(as_int(record["in_flight"], "in_flight"), 0)
        self.assertEqual(as_int(record["cost"], "cost"), 3)
        self.assertEqual(as_int(record["fleet"], "fleet"), 24)
        self.assertEqual(as_int(record["tasks"], "tasks"), 6)
        self.assertEqual(as_int(record["lanes"], "lanes"), 2)
        # The plan declared the width and the profile answered: both are on the record.
        self.assertEqual(record["slots_source"], "plan+config")
        self.assertEqual(tail.split(), ["T01", "T02", "T03"])

    def test_json_without_ready_prints_only_the_object(self) -> None:
        code, out, err = self.check(self.write_plan(self.base_plan()), None, "--json")
        self.assertEqual(code, 0, out + err)
        record, tail = load_json_prefix(out, "--json alone")
        self.assertEqual(tail.strip(), "", "no id list without --ready")
        self.assertEqual(as_list(record["ready"], "ready"), ["T01", "T02", "T03"])
        self.assertNotIn("T01", err, "the width mirror is a --ready thing")

    # -- the CLI itself -------------------------------------------------------

    def test_the_main_guard_returns_the_checkers_exit_code(self) -> None:
        path = HELPERS / PLAN_CHECK
        plan = self.write_plan(self.base_plan())
        code, out, err = run_as_main(
            path, [plan, "--config", self.session_profile(3), "--ready"]
        )
        self.assertEqual(code, 0, out + err)
        self.assertIn("summary: 6 tasks", out)
        broken = self.write_plan(self.base_plan(lane=""))
        code, out, err = run_as_main(
            path, [broken, "--config", self.session_profile(3)]
        )
        self.assertEqual(code, 1, out + err)
        self.assertIn("Dispatch names no `lane:` the fleet rides", out)

    def test_an_unreadable_plan_is_a_usage_error(self) -> None:
        plan = self.write_plan(self.base_plan())
        os.chmod(plan, 0)
        self.addCleanup(os.chmod, plan, 0o600)
        code, out, err = self.check(plan, None)
        self.assertEqual(code, 2, out + err)
        self.assertIn("error: cannot read %s" % plan, err)

    # -- the rules a dispatch is refused for ----------------------------------

    def test_a_review_id_the_tasks_never_defined_is_refused(self) -> None:
        code, out, err = self.check(
            self.write_plan(self.base_plan(review="T90, T91, T99")), None
        )
        self.assertEqual(code, 1, out + err)
        self.assertIn("Dispatch reviews with T99, which ## Tasks does not define", out)

    def test_a_producer_that_needs_a_skeptic_twice_is_refused(self) -> None:
        tasks = self.base_tasks()
        tasks[2]["fields"]["needs"] = "T01, T90, T90"
        plan = self.write_plan(render_plan(tasks, slots="3"))
        code, out, err = self.check(plan, None, "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("T03 lists T90 in needs twice", out)

    def test_a_lane_brief_that_is_not_on_disk_is_refused(self) -> None:
        # The reader and the roster name the same file, so one missing brief is two
        # findings: the task cannot start, and the lane has no brief to hand it.
        (self.plan_dir / "ctx" / "L1-src.md").unlink()
        code, out, err = self.check(self.write_plan(self.base_plan()), None)
        self.assertEqual(code, 1, out + err)
        self.assertIn("T01 reads L1-src but ctx/L1-src.md is missing", out)
        self.assertIn("lane src names brief ctx/L1-src.md, which is missing", out)

    def test_a_task_that_reads_a_missing_or_foreign_brief_is_reported(self) -> None:
        (self.plan_dir / "ctx" / "L2-T02.md").write_text("# two\n", encoding="utf-8")
        tasks = self.base_tasks()
        tasks[0]["fields"]["reads"] = "L0, L1-map, L2-T02, L2-T03, gone-note.md"
        tasks[0]["fields"]["report"] = "results/elsewhere.md"
        plan = self.write_plan(render_plan(tasks, slots="3"))
        code, out, err = self.check(plan, None)
        self.assertEqual(code, 1, out + err)
        self.assertIn("T01 reads L2-T03 but ctx/L2-T03.md is missing", out)
        self.assertIn("T01 reads the L1-map brief from lane src", out)
        self.assertIn("T01 reads L2-T02, another task's brief", out)
        self.assertIn("T01 reads gone-note.md, which is not in the checkout", out)
        self.assertIn("T01 reports to results/elsewhere.md, not results/T01.md", out)

    def test_a_task_that_reads_no_contract_is_reported(self) -> None:
        (self.plan_dir / "ctx" / "L0.md").unlink()
        tasks = self.base_tasks()
        tasks[1]["fields"]["reads"] = "L1-src"
        plan = self.write_plan(render_plan(tasks, slots="3"))
        code, out, err = self.check(plan, None)
        self.assertEqual(code, 1, out + err)
        self.assertIn("T01 reads L0 but ctx/L0.md is missing", out)
        self.assertIn(
            "T02 reads no L0, so it starts without the contract every "
            "other child was given",
            out,
        )

    def test_a_task_block_missing_its_keys_is_refused(self) -> None:
        tasks = self.base_tasks()
        del tasks[0]["fields"]["calls"]
        del tasks[0]["fields"]["done"]
        del tasks[0]["fields"]["report"]
        tasks[1]["heading"] = None
        plan = self.write_plan(render_plan(tasks, slots="3"))
        code, out, err = self.check(plan, None)
        self.assertEqual(code, 1, out + err)
        self.assertIn("T01 is missing calls, done, report", out)
        self.assertIn("T01 has no done check", out)
        self.assertIn("T02 has no summary on its heading", out)

    def test_a_task_that_names_an_unknown_role_or_lane_is_refused(self) -> None:
        tasks = self.base_tasks()
        tasks[0]["fields"].update({"role": "wizard", "lane": "ghost"})
        tasks[1]["fields"].update({"role": "tester", "owns": "-"})
        tasks[2]["fields"]["owns"] = "c.py, d.py, e.py, f.py"
        plan = self.write_plan(render_plan(tasks, slots="3"))
        code, out, err = self.check(plan, None, "--no-files")
        self.assertEqual(code, 1, out + err)
        self.assertIn("T01 role 'wizard' is not one of", out)
        self.assertIn("T01 names lane ghost, which ## Lanes does not list", out)
        self.assertIn(
            "T02 is tester but owns no file; the writer roles ride grok_subagents_lane",
            out,
        )
        self.assertIn("T03 owns 4 files; a micro task carries 3 or fewer", out)

    def test_the_call_budget_rules(self) -> None:
        tasks = self.base_tasks()
        tasks[0]["fields"]["calls"] = "many"
        tasks[1]["fields"]["calls"] = "20"
        plan = self.write_plan(render_plan(tasks, slots="3"))
        code, out, err = self.check(plan, None, "--no-files")
        self.assertEqual(code, 1, out + err)
        self.assertIn("T01 calls 'many' is not a number", out)
        self.assertIn("T02 budgets 20 calls; a micro task is 15 or fewer", out)

    def test_a_tasks_section_nobody_filled_is_refused(self) -> None:
        plan = self.write_plan(render_plan([], slots="3"))
        code, out, err = self.check(plan, None)
        self.assertEqual(code, 1, out + err)
        self.assertIn("no task blocks in ## Tasks", out)
        self.assertIn("Dispatch reviews with T90, which ## Tasks does not define", out)

    def test_the_ledger_is_the_record_the_wave_reads(self) -> None:
        plan = self.write_plan(self.base_plan(states={"T01": "shipped"}))
        code, out, err = self.check(plan, None)
        self.assertEqual(code, 1, out + err)
        self.assertIn(
            "ledger row T01 has state 'shipped'; it accepts ready, running, "
            "done, failed, blocked, skipped",
            out,
        )

    def test_a_ledger_row_listed_twice_is_refused(self) -> None:
        body = self.base_plan().replace(
            "| T01 | ready | - | - | - | no |",
            "| T01 | done | - | - | - | yes |\n| T01 | ready | - | - | - | no |",
        )
        code, out, err = self.check(self.write_plan(body), None)
        self.assertEqual(code, 1, out + err)
        self.assertIn("ledger row T01 is listed twice, as 'done' and then 'ready'", out)

    def test_a_task_without_a_row_and_a_row_without_a_task_are_refused(self) -> None:
        body = self.base_plan().replace("| T02 | ready | - | - | - | no |\n", "")
        body = body.replace(
            "| T90 | ready | - | - | - | no |",
            "| T90 | ready | - | - | - | no |\n| T98 | ready | - | - | - | no |",
        )
        code, out, err = self.check(self.write_plan(body), None)
        self.assertEqual(code, 1, out + err)
        self.assertIn("T02 has no ledger row", out)
        self.assertIn("ledger row T98 has no task block", out)

    def test_the_ledger_reader_ignores_rows_that_name_nothing(self) -> None:
        # `check_ledger` answers {} before it reads anything when the plan carries no
        # Ledger at all, and inside a table a row that parses to nothing is stepped
        # over while one that names no id is called blank rather than read as an
        # unplaced task.
        tasks = [{"id": "T01", "_needs": []}]
        report = self.module.Report()
        self.assertEqual(self.module.check_ledger(tasks, [], report, False), {})
        states = self.module.check_ledger(
            tasks, [[], ["", "ready"], ["T01", "running"]], report, True
        )
        self.assertEqual(states, {"T01": "running"})
        self.assertEqual(report.errors, [])
        self.assertEqual(report.warnings, ["ledger row is blank"])

    def test_an_unused_lane_is_warned_and_a_nameless_row_is_dropped(self) -> None:
        plan = self.write_plan(
            self.base_plan(
                lane_rows=[
                    "| src | a.py | general-purpose | ctx/L1-src.md | writers |",
                    "| map | - | explore | ctx/L1-map.md | readers |",
                    "| spare | - | explore | ctx/L1-spare.md | nobody claims it |",
                    "|  | nameless | explore | ctx/L1-spare.md | ignored |",
                ]
            )
        )
        code, out, err = self.check(plan, None, "--ready")
        self.assertEqual(code, 0, out + err)
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertIn("lane spare has no task", out)
        self.assertEqual(len(warning_lines(out, err)), 1, out)
        self.assertIn("summary: 6 tasks | 3 lanes", out)


if __name__ == "__main__":
    unittest.main()
