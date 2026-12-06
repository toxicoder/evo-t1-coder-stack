#!/usr/bin/env python3
"""Unit tests for the dispatch half of templates/common/ez-micro-plan.plan_check.py.

This suite owns the questions a parent asks before it sends a wave: which ids
`--ready` hands back, how wide that wave is against the session's slots, what it
costs the fleet in streams, and every refusal that stands between a plan and a
dispatch -- the `## Lanes` roster, the task keys, the Ledger states, the level
forecast, the stranded-wave warning, the `slots:` resolution, and the CLI entry
point itself.

Every width figure here comes from a profile written into the scratch dir and
passed with `--config`, never from this machine's `~/.grok/config.toml`: the
checker reads the session ceiling off that path, so a test that let it fall
through would price a plan against whoever owns the box.

The rule bodies the sibling suites hold -- the `## Lanes`/`## Goal`/`## Dispatch`
parse rules, the `needs:` graph, the collisions, the `writers lane:` pin, the
per-angle mapper ceiling -- are exercised here only as far as a dispatch question
needs them.

Run: python3 -m unittest discover -s tests/python -p 'test_plan_check_ready.py'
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
from typing import TypedDict

REPO_ROOT = pathlib.Path(__file__).resolve().parents[2]
HELPERS = REPO_ROOT / "templates" / "common"
HELPER_NAME = "ez-micro-plan.plan_check.py"

# The payload group //tests:py_coverage has to carry for this file to arrive in the
# runfiles tree at all. An absent helper under `bazelisk test` is that missing data
# edge, not a broken program, so it fails there and names the label; out of Bazel the
# same tree may simply lack the payload, and that is a skip.
PAYLOAD_LABEL = "//templates/common:payload"


def load_helper(filename: str, module_name: str) -> types.ModuleType:
    """Import one seeded helper by path, as the CLI that runs it would."""
    path = HELPERS / filename
    if not path.is_file():
        message = ("%s is not in the tree; //tests:py_coverage needs data = [%s]"
                   % (filename, PAYLOAD_LABEL))
        if os.environ.get("TEST_TMPDIR"):
            # A skip under `bazelisk test` would bill nothing and still print ok,
            # which is the gate that measures nothing.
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


def error_lines(*texts: str) -> list[str]:
    """The `error:` lines a checker printed, which is what its exit code answers to."""
    return [line for text in texts for line in text.splitlines()
            if line.startswith("error:")]


def warning_lines(*texts: str) -> list[str]:
    return [line for text in texts for line in text.splitlines()
            if line.startswith("warning:")]


def load_json_prefix(text: str, label: str) -> tuple[dict[str, object], str]:
    """Parse the one JSON document *text* starts with, and return it with the tail."""
    body = text.lstrip()
    parsed, end = json.JSONDecoder().raw_decode(body)
    if not isinstance(parsed, dict):
        raise AssertionError("%s is not a JSON object: %r" % (label, parsed))
    return parsed, body[end:]


HEADER = """# Micro-plan: ready-fixture

<!-- ez-micro-plan v1 -->

## Goal
Send one wave that fills every seat the session has, then review it.
- A1: the resolver answers -- check: `grep -q resolve_lane scripts/lib/ready.sh`

"""

DISPATCH_KEYS = ("lane", "slots", "fleet", "cap source", "parent keeps", "review",
                 "narrow waves ok")
DISPATCH_DEFAULTS = {
    "lane": "agent-swarm",
    "slots": "3",
    "fleet": "15",
    "cap source": "[subagents] max_concurrent in ~/.grok/config.toml",
    "parent keeps": "tests/BUILD.bazel",
    "review": "T90, T91, T92",
    "narrow waves ok": None,
}

LANES = (
    "## Lanes\n"
    "| lane | owns | role | brief | notes |\n"
    "|---|---|---|---|---|\n"
    "| src | scripts/lib/ | general-purpose | ctx/L1-src.md | writer lane |\n"
    "| map | - | explore | ctx/L1-map.md | skeptic lane |\n"
)

TAIL = "\n## Not doing\n- no change to the LiteLLM config and no new model lane\n"

BASE_IDS = ("T01", "T02", "T03", "T04")
BASE_PANEL = ("T90", "T91", "T92")
# Four tasks open, two sit one level behind them, one sits behind those, and the
# panel waits on all seven: the shape the level forecast has to speak about before
# wave 1, which is the only moment its answer can still change the split.
DEEP_IDS = ("T01", "T02", "T03", "T04", "T05", "T06", "T07")
DEEP_NEEDS = {"T05": ["T01"], "T06": ["T02"], "T07": ["T05"]}


def dispatch_lines(**over: str | None) -> str:
    """The `## Dispatch` block, with any key dropped by passing None."""
    values = dict(DISPATCH_DEFAULTS)
    values.update(over)
    lines = ["## Dispatch\n"]
    for key in DISPATCH_KEYS:
        if values.get(key) is not None:
            lines.append("- %s: %s\n" % (key, values[key]))
    return "".join(lines)


def owned_files(task_id: str, count: int = 1) -> list[str]:
    if count == 1:
        return ["scripts/lib/%s.sh" % task_id.lower()]
    return ["scripts/lib/%s-%d.sh" % (task_id.lower(), n)
            for n in range(1, count + 1)]


class TaskSpec(TypedDict, total=False):
    """The keyword shape `task_block` renders, and a `task_over` override carries.

    A `dict[str, Any]` would have let a misspelled key or a wrong-typed value through
    the fixture and into the plan text unread, which is how a width test quietly stops
    testing the width.
    """

    role: str
    lane: str
    owns: list[str]
    needs: list[str]
    calls: str
    spawns: int
    reads: str
    report: str
    narrow: str


def task_block(task_id: str, role: str, lane: str, owns: list[str],
               needs: list[str], calls: str = "8", spawns: int | None = None,
               reads: str | None = None, report: str | None = None,
               narrow: str | None = None) -> str:
    """One `### T<nn>` block carrying every key the checker requires.

    `narrow` is the one optional key a width test plants: an empty string still writes
    the bare `- narrow:` line, which is the shape that names no reason.
    """
    lines = ["### %s -- %s the fixture\n" % (task_id, role),
             "- lane: %s\n" % lane,
             "- role: %s\n" % role]
    if spawns is not None:
        lines.append("- spawns: %d\n" % spawns)
    if narrow is not None:
        lines.append("- narrow: %s\n" % narrow)
    lines += ["- owns: %s\n" % (", ".join(owns) if owns else "-"),
              "- reads: %s\n" % (reads if reads is not None else "L0, L1-%s" % lane),
              "- needs: %s\n" % (", ".join(needs) if needs else "none"),
              "- calls: %s\n" % calls,
              "- done: grep -q run_%s scripts/lib/%s.sh\n" % (task_id.lower(),
                                                              task_id.lower()),
              "- report: %s\n" % (report if report else "results/%s.md" % task_id)]
    return "".join(lines)


def ledger_rows(ids: list[str], states: dict[str, str] | None = None) -> str:
    lines = ["## Ledger\n",
             "| task | state | wave | slot | result | verified |\n",
             "|---|---|---|---|---|---|\n"]
    for task_id in ids:
        lines.append("| %s | %s | - | - | - | - |\n"
                     % (task_id, (states or {}).get(task_id, "ready")))
    return "".join(lines)


def build_plan(ids: list[str], needs: dict[str, list[str]] | None = None,
               panel: list[str] | None = None,
               dispatch_over: dict[str, str | None] | None = None,
               states: dict[str, str] | None = None,
               task_over: dict[str, TaskSpec] | None = None,
               lanes: str = LANES) -> str:
    """Render one whole micro-plan from the shape each test states."""
    panel = list(panel if panel is not None else BASE_PANEL)
    needs = needs or {}
    blocks = []
    for task_id in ids:
        spec: TaskSpec = {"role": "general-purpose", "lane": "src",
                          "owns": owned_files(task_id),
                          "needs": needs.get(task_id, [])}
        spec.update((task_over or {}).get(task_id, {}))
        blocks.append(task_block(task_id, **spec))
    for task_id in panel:
        spec = {"role": "explore", "lane": "map", "owns": [],
                "needs": list(ids), "calls": "6"}
        spec.update((task_over or {}).get(task_id, {}))
        blocks.append(task_block(task_id, **spec))
    return (HEADER + dispatch_lines(**(dispatch_over or {})) + "\n" + lanes
            + "\n## Tasks\n\n" + "\n".join(blocks) + "\n"
            + ledger_rows(list(ids) + panel, states) + TAIL)


class PlanCheckReadyTest(unittest.TestCase):
    """One scratch plan directory per test, plus a profile path nobody wrote."""

    module: types.ModuleType

    @classmethod
    def setUpClass(cls) -> None:
        cls.module = load_helper(HELPER_NAME, "ez_plan_check_ready")

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="evo-t1-plan-check-ready-")
        self.addCleanup(self._tmp.cleanup)
        self.plan_dir = pathlib.Path(self._tmp.name) / ".grok" / "plans" / "ready"
        (self.plan_dir / "ctx").mkdir(parents=True)
        (self.plan_dir / "results").mkdir()
        for name in ("L0.md", "L1-src.md", "L1-map.md"):
            (self.plan_dir / "ctx" / name).write_text("# fixture brief\n",
                                                       encoding="utf-8")
        # A path no test writes, so the checker never opens this machine's profile.
        self.grok_config = str(pathlib.Path(self._tmp.name) / "absent-config.toml")

    def write_plan(self, text: str) -> str:
        path = self.plan_dir / "plan.md"
        path.write_text(text, encoding="utf-8")
        return str(path)

    def check(self, text: str, *flags: str) -> tuple[int, str, str]:
        return call_main(self.module, [self.write_plan(text),
                                       "--config", self.grok_config, *flags])

    def check_at(self, text: str, config: str, *flags: str) -> tuple[int, str, str]:
        """The same run against one profile written by the test that asks."""
        return call_main(self.module, [self.write_plan(text), "--config", config,
                                       *flags])

    def profile(self, name: str, body: str) -> str:
        path = pathlib.Path(self._tmp.name) / "profiles" / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(body, encoding="utf-8")
        return str(path)

    def base(self, *, needs: dict[str, list[str]] | None = None,
             panel: list[str] | None = None,
             dispatch_over: dict[str, str | None] | None = None,
             states: dict[str, str] | None = None,
             task_over: dict[str, TaskSpec] | None = None,
             lanes: str = LANES) -> str:
        return build_plan(list(BASE_IDS), needs=needs, panel=panel,
                          dispatch_over=dispatch_over, states=states,
                          task_over=task_over, lanes=lanes)

    def deep(self, *, needs: dict[str, list[str]] | None = None,
             panel: list[str] | None = None,
             dispatch_over: dict[str, str | None] | None = None,
             states: dict[str, str] | None = None,
             task_over: dict[str, TaskSpec] | None = None,
             lanes: str = LANES) -> str:
        return build_plan(list(DEEP_IDS), needs=needs or DEEP_NEEDS, panel=panel,
                          dispatch_over=dispatch_over, states=states,
                          task_over=task_over, lanes=lanes)

    # -- the wave ------------------------------------------------------------

    def test_ready_names_the_dispatchable_ids_and_caps_at_the_slots(self) -> None:
        # Four tasks are ready and the plan holds three slots: the third seat is the
        # ceiling, so the fourth id stays off the list a dispatcher pipes.
        code, out, err = self.check(self.base(), "--ready")
        self.assertEqual(code, 0, out + err)
        self.assertEqual(out.splitlines()[-3:], ["T01", "T02", "T03"])
        self.assertNotIn("T04", out)
        self.assertIn("ready: 4 | wave: 3 | slots: 3 | slots source: plan", err)

    def test_ready_lets_a_cheaper_task_behind_a_heavy_one_join_the_wave(self) -> None:
        # A spawner too heavy for the streams still free does not own the tasks behind
        # it: fill_wave skips it and the single-stream producers still go out.
        body = self.base(dispatch_over={"fleet": "4"},
                         task_over={"T02": {"role": "explore", "owns": [],
                                            "spawns": 3}})
        code, out, err = self.check(body, "--ready")
        self.assertEqual(code, 0, out + err)
        self.assertEqual(out.splitlines()[-3:], ["T01", "T03", "T04"])
        self.assertIn("cost: 3 streams of 4", err)

    def test_a_wave_that_uses_the_last_stream_is_the_fleet_being_full(self) -> None:
        # Two slots, four ready producers, two streams: the wave is narrower than the
        # slots because the boxes are spent, and every child costs one stream, so no
        # split buys a seat. Silence is the correct answer, not a width refusal.
        body = self.base(dispatch_over={"slots": "4", "fleet": "3"})
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertEqual(out.splitlines()[-3:], ["T01", "T02", "T03"])
        self.assertIn("cost: 3 streams of 3", err)
        self.assertNotIn("the fleet idles", out)

    def test_ready_skips_a_task_whose_need_has_not_landed(self) -> None:
        body = self.base(task_over={"T02": {"needs": ["T01"]}})
        code, out, err = self.check(body, "--ready")
        self.assertEqual(code, 0, out + err)
        self.assertEqual(out.splitlines()[-3:], ["T01", "T03", "T04"])
        landed = build_plan(list(BASE_IDS), states={"T01": "done"},
                            task_over={"T02": {"needs": ["T01"]}})
        code, out, err = self.check(landed, "--ready")
        self.assertEqual(code, 0, out + err)
        self.assertEqual(out.splitlines()[-3:], ["T02", "T03", "T04"])

    def test_json_with_ready_prints_the_record_and_then_the_ids(self) -> None:
        code, out, err = self.check(self.base(), "--ready", "--json")
        self.assertEqual(code, 0, out + err)
        record, tail = load_json_prefix(out, "plan --ready --json")
        self.assertEqual(record["ready"], ["T01", "T02", "T03"])
        self.assertEqual(record["ready_count"], 4)
        self.assertEqual(record["wave"], 3)
        self.assertEqual(record["cost"], 3)
        self.assertEqual(record["in_flight"], 0)
        self.assertEqual(record["fleet"], 15)
        self.assertEqual(tail.split(), ["T01", "T02", "T03"])

    def test_json_without_ready_prints_the_record_and_nothing_after_it(self) -> None:
        code, out, err = self.check(self.base(), "--json")
        self.assertEqual(code, 0, out + err)
        record, tail = load_json_prefix(out, "plan --json")
        self.assertEqual(tail.strip(), "")
        self.assertEqual(record["ready"], ["T01", "T02", "T03"])

    def test_a_plan_that_names_no_fleet_takes_the_shipped_ceiling(self) -> None:
        body = self.base(dispatch_over={"fleet": None})
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn("cost: 3 streams of 15", err)

    def test_the_cost_line_splits_the_wave_from_what_is_already_running(self) -> None:
        # The figure a parent quotes has to carry the streams the running rows still
        # hold, or the wave it dispatches is one the box will refuse.
        body = self.base(states={"T01": "running", "T02": "running"},
                         task_over={"T01": {"role": "explore", "owns": [],
                                            "spawns": 3},
                                    "T02": {"role": "explore", "owns": [],
                                            "spawns": 3}})
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn("cost: 10 streams of 15 (2 streams in the wave + "
                      "8 streams already running)", err)

    # -- the fleet budget ----------------------------------------------------

    def test_a_tree_over_the_fleet_is_refused_while_the_wave_can_still_shrink(self) -> None:
        over = self.base(states={"T01": "running", "T02": "running"},
                         dispatch_over={"fleet": "9"},
                         task_over={"T01": {"role": "explore", "owns": [],
                                            "spawns": 3},
                                    "T02": {"role": "explore", "owns": [],
                                            "spawns": 3}})
        code, out, err = self.check(over, "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("the wave plus the work already running holds 10 streams; the "
                      "fleet holds 9", out)
        same_fleet = over.replace("- fleet: 9\n", "- fleet: 10\n")
        code, out, err = self.check(same_fleet, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)

    def test_a_spawner_that_ships_a_file_of_its_own_is_refused(self) -> None:
        # A spawner gets a seat and a placement for its mappers, not a write of its own.
        body = self.base(task_over={"T01": {"spawns": 2}})
        code, out, err = self.check(body)
        self.assertEqual(code, 1, out + err)
        self.assertIn("T01 spawns 2 children but owns scripts/lib/t01.sh; "
                      "a spawner ships nothing", out)

    def test_a_spawner_the_fleet_cannot_seat_is_refused(self) -> None:
        body = self.base(task_over={"T01": {"role": "explore", "owns": [],
                                            "spawns": 15}})
        code, out, err = self.check(body)
        self.assertEqual(code, 1, out + err)
        self.assertIn("T01 and its 15 children need 16 streams; the fleet holds 15",
                      out)

    def test_a_fan_out_that_idles_the_opening_seats_is_refused(self) -> None:
        # One 4-stream spawner eats the whole fleet while three single-stream tasks
        # wait behind it: the seats idled are the fan-out's own doing, and narrowing
        # it is the fix, so this is a refusal rather than the fleet-full silence.
        body = self.base(dispatch_over={"slots": "4", "fleet": "4"},
                         task_over={"T01": {"role": "explore", "owns": [],
                                            "spawns": 3}})
        code, out, err = self.check(body, "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("wave 1 costs 4 streams against a fleet of 4; a spawner pays "
                      "for its children, so narrow the fan-out", out)

    def test_a_fleet_value_that_is_not_a_count_falls_back_to_the_default(self) -> None:
        body = self.base(dispatch_over={"fleet": "many"})
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn("Dispatch fleet 'many' is not a stream count; using 15", out)
        self.assertIn("cost: 3 streams of 15", err)

    # -- the opening width ---------------------------------------------------

    def test_an_opening_wave_narrower_than_the_slots_is_refused(self) -> None:
        # Four producers exist and two of them wait on the other two, so the opening
        # wave could have gone out three deep and went out two.
        body = self.base(task_over={"T03": {"needs": ["T01"]},
                                    "T04": {"needs": ["T01"]}})
        code, out, err = self.check(body, "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("wave 1 is 2 tasks wide against 3 slots; the fleet idles", out)

    def test_a_wave_two_narrower_than_the_slots_is_refused_too(self) -> None:
        # The graph, not the first dispatch, is what idles the fleet here: four
        # producers open and only two tasks ever reach level 1, so two of the four
        # seats stood empty on a dispatch the plan could have cut finer.
        body = self.deep(dispatch_over={"slots": "4"})
        code, out, err = self.check(body, "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("wave 2 is 2 tasks wide against 4 slots; the fleet idles, so "
                      "split the coarse tasks further, or say why in `narrow:`", out)

    def test_the_wave_its_own_task_speaks_for_dispatches_anyway(self) -> None:
        # `narrow: <why>` on one task block is that wave's reason and nothing wider:
        # the level clears, and the parent never pays for a sentence it already wrote.
        body = self.deep(dispatch_over={"slots": "4"},
                         task_over={"T05": {"narrow": "the panel owns no file"}})
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertNotIn("wave 2 is", out)

    def test_a_bare_narrow_line_names_no_reason_and_clears_nothing(self) -> None:
        # The waiver is the sentence, not the key: `- narrow:` carrying no value is the
        # empty value wearing a word, and a wave that cites it still idles the fleet.
        body = self.deep(dispatch_over={"slots": "4"},
                         task_over={"T05": {"narrow": ""}})
        code, out, err = self.check(body, "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("wave 2 is 2 tasks wide against 4 slots; the fleet idles", out)

    def test_a_narrow_line_clears_the_opening_wave_it_sits_in(self) -> None:
        # The same line one level up speaks for wave 1 alone: the task that carries it
        # is one the wave would have sent, so its reason is that wave's business.
        body = self.base(task_over={"T01": {"narrow": "one file, one writer"},
                                    "T03": {"needs": ["T01"]},
                                    "T04": {"needs": ["T01"]}})
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertNotIn("wave 1 is", out)

    def test_a_reason_on_the_page_speaks_for_every_narrow_wave_rule(self) -> None:
        body = self.deep(dispatch_over={"narrow waves ok": "the graph is serial here",
                                        "slots": "4"})
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertNotIn("wave 2 is", out)
        # A placeholder is the empty value wearing a word, so it waives nothing.
        said_no = body.replace("- narrow waves ok: the graph is serial here\n",
                               "- narrow waves ok: none\n")
        code, out, err = self.check(said_no, "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("wave 2 is 2 tasks wide against 4 slots; the fleet idles", out)

    # -- the level forecast --------------------------------------------------

    def test_a_level_that_could_have_filled_more_seats_is_refused(self) -> None:
        # Two producers at level 1, one of them coarse: the seats sit idle and the plan
        # owes the finer cut, so the sentence names the wave and how wide it went out.
        body = self.deep(dispatch_over={"slots": "4"},
                         task_over={"T05": {"owns": owned_files("T05", 2)}})
        code, out, err = self.check(body, "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("wave 2 is 2 tasks wide against 4 slots; the fleet idles", out)

    def test_a_level_that_spends_the_last_stream_is_the_fleet_being_full(self) -> None:
        # Three single-stream tasks one level deep against a three-stream fleet: the
        # forecast stopped for want of model streams with seats still free, which is
        # the boxes used up rather than a split left coarse.
        needs = {"T05": ["T01"], "T06": ["T02"], "T07": ["T03"], "T08": ["T05"]}
        body = build_plan(list(DEEP_IDS) + ["T08"], needs=needs,
                          dispatch_over={"slots": "4", "fleet": "3"})
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertNotIn("wave 2 is", out)
        self.assertEqual(out.splitlines()[-3:], ["T01", "T02", "T03"])

    def test_a_level_whose_tasks_are_all_thin_is_silent(self) -> None:
        # One file, a micro call budget, no children: nothing a split could produce,
        # so blaming the level would only teach the parent to invent tasks.
        body = self.deep(dispatch_over={"slots": "4"},
                         task_over={"T05": {"owns": owned_files("T05"), "calls": "5"},
                                    "T06": {"owns": owned_files("T06"), "calls": "5"}})
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertNotIn("wave 2 is", out)

    def test_a_thin_looking_level_with_a_spawner_in_it_is_still_refused(self) -> None:
        # A child of its own is the one thing that keeps a task splittable, so the
        # thin silence cannot cover a level that holds one.
        body = self.deep(dispatch_over={"slots": "4"},
                         task_over={"T05": {"role": "explore", "owns": [],
                                            "spawns": 1},
                                    "T06": {"owns": owned_files("T06"), "calls": "5"}})
        code, out, err = self.check(body, "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("wave 2 is 2 tasks wide against 4 slots; the fleet idles", out)

    def test_a_plan_with_no_task_blocks_says_so(self) -> None:
        empty = (HEADER + dispatch_lines() + "\n" + LANES
                 + "\n## Tasks\n\nno task blocks here\n"
                 + ledger_rows([]) + TAIL)
        code, out, err = self.check(empty, "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("no task blocks in ## Tasks", out)

    # -- a wave that cannot go out at all ------------------------------------

    def test_a_finished_plan_reports_nothing_stranded(self) -> None:
        body = self.base(states={task_id: "done" for task_id in BASE_IDS})
        body = body.replace("| T90 | ready |", "| T90 | skipped |")
        body = body.replace("| T91 | ready |", "| T91 | skipped |")
        body = body.replace("| T92 | ready |", "| T92 | skipped |")
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual([], warning_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertNotIn("stranded", out)

    def test_a_failed_producer_names_every_task_it_holds(self) -> None:
        body = self.base(states={task_id: "failed" for task_id in BASE_IDS})
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn("7 tasks left and nothing can be dispatched, ready or "
                      "running; T01 is failed and holds T90, T91, T92", out)

    def test_a_task_no_dependency_explains_is_reported_as_stranded(self) -> None:
        # One task left, nothing running, nothing ready: the sentence has to say why
        # from the graph it parsed, or the parent hunts a need the plan never had.
        alone = build_plan(["T01"], states={"T01": "failed"},
                           panel=list(BASE_PANEL))
        alone = alone.replace("| T90 | ready |", "| T90 | skipped |")
        alone = alone.replace("| T91 | ready |", "| T91 | skipped |")
        alone = alone.replace("| T92 | ready |", "| T92 | skipped |")
        code, out, err = self.check(alone, "--ready")
        self.assertEqual(code, 0, out + err)
        self.assertIn("stranded T01 is failed and waits on nothing", out)

    def test_two_tasks_that_wait_on_each_other_are_both_named(self) -> None:
        # Neither row is failed and neither is running, so nothing else on the page
        # says why the wave came up empty; the sentence has to name each id from the
        # graph it parsed. The cycle itself is refused by another rule.
        looped = build_plan(["T01", "T02"],
                            needs={"T01": ["T02"], "T02": ["T01"]},
                            panel=list(BASE_PANEL))
        for skeptic in BASE_PANEL:
            looped = looped.replace("| %s | ready |" % skeptic,
                                    "| %s | skipped |" % skeptic)
        code, out, err = self.check(looped, "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("stranded T01 waits on T02; T02 waits on T01", out)

    # -- the lane roster -----------------------------------------------------

    def test_a_lanes_table_nobody_filled_is_refused(self) -> None:
        body = self.base(lanes="## Lanes\n| lane | owns | role | brief | notes |\n"
                                 "|---|---|---|---|---|\n")
        code, out, err = self.check(body)
        self.assertEqual(code, 1, out + err)
        self.assertIn("## Lanes lists no lane for any task to name", out)

    def test_a_lane_no_task_names_is_warned(self) -> None:
        (self.plan_dir / "ctx" / "L1-idle.md").write_text("# spare lane\n",
                                                          encoding="utf-8")
        body = self.base(lanes=LANES + "| idle | - | explore | ctx/L1-idle.md | spare |\n")
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn("lane idle has no task", out)

    def test_a_lane_row_with_no_name_and_no_brief_is_inert(self) -> None:
        body = self.base(lanes=LANES + "| | x | explore | | layout row |\n")
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn("| 2 lanes |", out)

    # -- the task keys -------------------------------------------------------

    def test_a_read_only_role_that_owns_a_file_is_refused(self) -> None:
        body = self.base(task_over={"T01": {"role": "explore"}})
        code, out, err = self.check(body)
        self.assertEqual(code, 1, out + err)
        self.assertIn("T01 is explore but owns scripts/lib/t01.sh", out)

    def test_a_skeptic_that_owns_a_file_is_refused(self) -> None:
        # A reviewer with a write in hand reviews its own work.
        body = self.base(task_over={"T90": {"owns": ["docs/notes.md"]}})
        code, out, err = self.check(body)
        self.assertEqual(code, 1, out + err)
        self.assertIn("T90 is the review task but owns docs/notes.md; "
                      "a skeptic cannot review its own work", out)

    def test_a_review_that_names_an_id_tasks_does_not_define_is_refused(self) -> None:
        body = self.base(dispatch_over={"review": "T90, T91, T99"})
        code, out, err = self.check(body)
        self.assertEqual(code, 1, out + err)
        self.assertIn("Dispatch reviews with T99, which ## Tasks does not define", out)

    def test_a_task_that_lists_its_reviewer_twice_is_refused(self) -> None:
        # A fix-up task sits behind the panel legitimately; naming one skeptic twice
        # reads as two seats for one opinion and no ordering at all.
        fixup = build_plan(list(BASE_IDS), panel=list(BASE_PANEL))
        fixup = fixup.replace("\n## Ledger\n",
                              task_block("T05", role="general-purpose", lane="src",
                                         owns=["scripts/lib/fixup.sh"],
                                         needs=["T90", "T90"])
                              + "\n## Ledger\n")
        fixup = fixup.replace("| T90 | ready | - | - | - | - |\n",
                              "| T05 | ready | - | - | - | - |\n"
                              "| T90 | ready | - | - | - | - |\n")
        code, out, err = self.check(fixup)
        self.assertEqual(code, 1, out + err)
        self.assertIn("T05 lists T90 in needs twice", out)

    def test_a_task_that_omits_its_done_check_is_refused(self) -> None:
        # `done:` is the one key a dispatcher cannot work without, so an empty value
        # is a refusal rather than a command that proves nothing.
        body = self.base().replace("- done: grep -q run_t01 scripts/lib/t01.sh\n",
                                   "- done:\n")
        code, out, err = self.check(body)
        self.assertEqual(code, 1, out + err)
        self.assertIn("T01 has no done check", out)

    def test_a_task_with_no_call_budget_is_neither_priced_nor_refused(self) -> None:
        # An empty `calls:` is the one shape the budget rules step around rather than
        # read as zero or as a non-number.
        body = self.base().replace("- calls: 8\n", "- calls:\n", 1)
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertNotIn("is not a number", out)

    def test_a_task_that_reads_an_absent_lane_brief_is_refused(self) -> None:
        (self.plan_dir / "ctx" / "L1-map.md").unlink()
        code, out, err = self.check(self.base())
        self.assertEqual(code, 1, out + err)
        self.assertIn("T90 reads L1-map but ctx/L1-map.md is missing", out)

    def test_a_writer_that_ships_no_file_pays_a_writers_placement(self) -> None:
        body = self.base(task_over={"T01": {"owns": []}})
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn("T01 is general-purpose but owns no file; the writer roles "
                      "ride grok_subagents_lane", out)

    def test_a_task_that_owns_too_many_files_is_warned(self) -> None:
        body = self.base(task_over={"T01": {"owns": owned_files("T01", 4)}})
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertIn("T01 owns 4 files; a micro task carries 3 or fewer", out)

    def test_a_task_that_never_reads_the_contract_is_warned(self) -> None:
        body = self.base(task_over={"T01": {"reads": "L1-src"}})
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertIn("T01 reads no L0, so it starts without the contract every "
                      "other child was given", out)

    def test_a_call_budget_that_is_not_a_number_is_refused(self) -> None:
        body = self.base(task_over={"T01": {"calls": "eight"}})
        code, out, err = self.check(body)
        self.assertEqual(code, 1, out + err)
        self.assertIn("T01 calls 'eight' is not a number", out)

    def test_a_call_budget_over_the_micro_ceiling_is_warned(self) -> None:
        body = self.base(task_over={"T01": {"calls": "20"}})
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn("T01 budgets 20 calls; a micro task is 15 or fewer", out)

    # -- the context files a task reads --------------------------------------

    def test_a_task_that_reads_l0_with_no_contract_brief_is_refused(self) -> None:
        (self.plan_dir / "ctx" / "L0.md").unlink()
        code, out, err = self.check(self.base())
        self.assertEqual(code, 1, out + err)
        self.assertIn("T01 reads L0 but ctx/L0.md is missing", out)

    def test_a_task_that_reads_another_lanes_brief_is_warned(self) -> None:
        body = self.base(task_over={"T01": {"reads": "L0, L1-map"}})
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn("T01 reads the L1-map brief from lane src", out)

    def test_a_task_that_reads_a_missing_level_two_brief_is_refused(self) -> None:
        # Two absent briefs in one `reads:` list: the first refusal must not end the
        # sweep, or the parent fixes one line and meets the other at the next run.
        body = self.base(task_over={"T01": {"reads": "L0, L1-src, L2-T01, L2-T02"}})
        code, out, err = self.check(body)
        self.assertEqual(code, 1, out + err)
        self.assertIn("T01 reads L2-T01 but ctx/L2-T01.md is missing", out)
        self.assertIn("T01 reads L2-T02 but ctx/L2-T02.md is missing", out)

    def test_a_task_that_reads_another_tasks_brief_is_warned(self) -> None:
        (self.plan_dir / "ctx" / "L2-T01.md").write_text("# one fact\n",
                                                         encoding="utf-8")
        body = self.base(task_over={"T02": {"reads": "L0, L1-src, L2-T01"}})
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn("T02 reads L2-T01, another task's brief", out)

    def test_a_read_of_a_path_not_in_the_checkout_is_warned(self) -> None:
        body = self.base(task_over={"T01": {"reads": "L0, L1-src, no/such/a.sh, "
                                                     "no/such/b.sh"}})
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn("T01 reads no/such/a.sh, which is not in the checkout", out)
        self.assertIn("T01 reads no/such/b.sh, which is not in the checkout", out)

    def test_a_task_with_no_report_path_owes_no_report_row(self) -> None:
        # An empty `report:` asks nothing of the results/ mirror, so the checker says
        # nothing about it either.
        body = self.base().replace("- report: results/T01.md\n", "- report:\n")
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertNotIn("T01 reports to", out)

    def test_a_task_that_reports_to_the_wrong_path_is_warned(self) -> None:
        body = self.base(task_over={"T01": {"report": "results/other.md"}})
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn("T01 reports to results/other.md, not results/T01.md", out)

    # -- the Ledger ----------------------------------------------------------

    def test_a_ledger_row_with_an_unreadable_state_is_refused(self) -> None:
        body = self.base(states={"T01": "pending"})
        code, out, err = self.check(body)
        self.assertEqual(code, 1, out + err)
        self.assertIn("ledger row T01 has state 'pending'; it accepts ready, running, "
                      "done, failed, blocked, skipped", out)

    def test_a_ledger_row_listed_twice_keeps_the_first_state_and_refuses(self) -> None:
        body = self.base().replace("| T01 | ready | - | - | - | - |\n",
                                   "| T01 | ready | - | - | - | - |\n"
                                   "| T01 | running | - | - | - | - |\n")
        code, out, err = self.check(body, "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("ledger row T01 is listed twice, as 'ready' and then "
                      "'running'", out)
        # The first row wins, so the task is still dispatchable rather than back in
        # the wave as a finished child.
        self.assertIn("T01", out.splitlines()[-3:])

    def test_a_task_with_no_ledger_row_is_refused(self) -> None:
        body = self.base().replace("| T02 | ready | - | - | - | - |\n", "")
        code, out, err = self.check(body)
        self.assertEqual(code, 1, out + err)
        self.assertIn("T02 has no ledger row", out)

    def test_a_ledger_row_with_no_task_block_is_refused(self) -> None:
        body = self.base().replace("| T90 | ready | - | - | - | - |\n",
                                   "| T77 | ready | - | - | - | - |\n"
                                   "| T90 | ready | - | - | - | - |\n")
        code, out, err = self.check(body)
        self.assertEqual(code, 1, out + err)
        self.assertIn("ledger row T77 has no task block", out)

    def test_a_blank_ledger_row_is_warned_and_prices_nothing(self) -> None:
        body = self.base().replace("| T01 | ready | - | - | - | - |\n",
                                   "|  | ready | - | - | - | - |\n"
                                   "| T01 | ready | - | - | - | - |\n")
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn("ledger row is blank", out)

    def test_a_plan_with_no_ledger_section_dispatches_the_whole_graph(self) -> None:
        body = self.base()
        body = body[:body.index("\n## Ledger\n")] + body[body.index("\n## Not doing"):]
        code, out, err = self.check(body, "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("missing `## Ledger` section", out)
        # With no record at all, nothing is placed, so the wave is the ready set the
        # graph allows rather than an empty list a stall would read as health.
        self.assertEqual(out.splitlines()[-3:], ["T01", "T02", "T03"])

    # -- where the slot count comes from -------------------------------------

    def test_the_slot_count_comes_from_the_profile_the_plan_names_none_of(self) -> None:
        # The ceiling is the machine's to declare, not the document's to remember.
        profile = self.profile("wide.toml", "[subagents]\nenabled = true\n"
                                            "max_concurrent = 4\n")
        body = self.base(dispatch_over={"slots": None})
        code, out, err = self.check_at(body, profile, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn("| 4 slots | wave width 4 |", out)
        self.assertIn("ready: 4 | wave: 4 | slots: 4 | slots source: config | "
                      "session slots: 4 (%s)" % profile, err)

    def test_a_profile_throttling_sampling_below_its_ceiling_prices_the_smaller(
        self,
    ) -> None:
        # A spawn queues behind the lower of the two [subagents] widths, so a profile
        # that caps sampling at 4 under a 15-wide ceiling is a 4-slot session: the
        # wave rule prices 4, and the plan still claiming 15 is contradicted by the
        # very key that answered.
        profile = self.profile("throttled.toml", "[subagents]\nenabled = true\n"
                                                 "max_concurrent = 15\n"
                                                 "sampling_limit = 4\n")
        code, out, err = self.check_at(self.base(dispatch_over={"slots": None}),
                                       profile, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn("| 4 slots | wave width 4 |", out)
        self.assertEqual(out.splitlines()[-4:], ["T01", "T02", "T03", "T04"])
        self.assertIn("cost: 4 streams of 15", err)
        claimed_wide = self.check_at(self.base(dispatch_over={"slots": "15"}),
                                     profile, "--ready")
        self.assertEqual(1, claimed_wide[0], claimed_wide[1] + claimed_wide[2])
        self.assertIn("this session has 4 slots ([subagents] sampling_limit in %s)"
                      % profile, claimed_wide[1])

    def test_a_profile_that_answers_no_width_falls_back_to_the_shipped_default(self) -> None:
        profile = self.profile("no-width.toml", "[subagents]\nenabled = true\n")
        # Four producers over one file each cannot fill the 15 seats the unread
        # profile hands back, and this fixture prices where the width comes from,
        # not the width itself, so its wave takes the waiver the shape owes it.
        body = self.base(dispatch_over={"slots": None,
                                        "narrow waves ok": "four producers, one "
                                                           "file each, so the graph "
                                                           "is the split"})
        code, out, err = self.check_at(body, profile, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn("slots source: default | session slots: 15 (%s, "
                      "no width read)" % profile, err)

    def test_a_writer_plan_that_names_no_authority_for_its_width_is_warned(self) -> None:
        # A width nobody can go and read is the remembered cap again.
        body = self.base(dispatch_over={"cap source": None})
        code, out, err = self.check(body, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn("Dispatch records no cap source: a width no reader prints "
                      "is the remembered cap again", out)

    def test_a_slots_value_the_checker_cannot_read_is_refused(self) -> None:
        profile = self.profile("three.toml", "[subagents]\nmax_concurrent = 3\n")
        body = self.base(dispatch_over={"slots": "a few"})
        code, out, err = self.check_at(body, profile, "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("Dispatch slots 'a few' is not a count; the session's 3 is "
                      "the ceiling", out)
        self.assertIn("| 3 slots |", out)

    def test_the_callers_slots_override_wins_and_says_it_did(self) -> None:
        code, out, err = self.check(self.base(), "--ready", "--slots", "2")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn("| 2 slots | wave width 2 |", out)
        self.assertIn("slots source: cli", err)

    def test_slots_below_one_are_refused(self) -> None:
        code, out, err = self.check(self.base(), "--ready", "--slots", "0")
        self.assertEqual(code, 1, out + err)
        self.assertIn("slots must be at least 1", out)
        self.assertIn("| 1 slots |", out)

    def test_a_dispatch_with_no_lane_names_nothing_to_ride(self) -> None:
        body = self.base(dispatch_over={"lane": None})
        code, out, err = self.check(body, "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("Dispatch names no `lane:` the fleet rides", out)

    # -- how the CLI answers -------------------------------------------------

    def test_a_plan_that_cannot_be_read_is_a_usage_error(self) -> None:
        path = self.plan_dir / "sealed.md"
        path.write_text(self.base(), encoding="utf-8")
        os.chmod(str(path), 0)
        self.addCleanup(os.chmod, str(path), 0o644)
        code, out, err = call_main(self.module, [str(path), "--config",
                                                 self.grok_config])
        self.assertEqual(code, 2, out + err)
        self.assertIn("error: cannot read %s" % path, err)

    def test_the_module_entry_point_exits_with_the_checkers_own_code(self) -> None:
        # `if __name__ == "__main__"` is the whole of what the dispatcher runs, so
        # the code it hands the process is pinned here, not the function's return.
        plan = self.write_plan(self.base())
        for text, want in ((self.base(), 0),
                           (self.base(dispatch_over={"lane": None}), 1)):
            with self.subTest(want=want):
                path = self.write_plan(text)
                code = self.run_as_main([path, "--config", self.grok_config,
                                         "--ready"])
                self.assertEqual(code, want)
                self.assertTrue(plan)

    def run_as_main(self, argv: list[str]) -> int:
        saved = list(sys.argv)
        try:
            sys.argv = ["plan_check.py", *argv]
            with contextlib.redirect_stdout(io.StringIO()):
                with contextlib.redirect_stderr(io.StringIO()):
                    with self.assertRaises(SystemExit) as caught:
                        runpy.run_path(str(HELPERS / HELPER_NAME),
                                       run_name="__main__")
            code = caught.exception.code
            return code if isinstance(code, int) else 1
        finally:
            sys.argv = saved


if __name__ == "__main__":
    unittest.main()
