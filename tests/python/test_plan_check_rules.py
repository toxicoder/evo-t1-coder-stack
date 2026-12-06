#!/usr/bin/env python3
"""Parsing and rule-validation coverage for templates/common/ez-micro-plan.plan_check.py.

The dispatch and report half of this checker is measured by
tests/python/test_plan_check_rules's sibling, test_plan_check_dispatch.py. What lives here
is the other half: the readers that turn markdown into tasks (the table reader, the task
block reader, the path reader) and the refusals that decide whether a plan may go out
(duplicate ids, cycles, collisions, the spawn bill, and the two profile readers behind the
writers-lane and cap-source findings).

Each test reaches a rule for the reason the rule exists, so it asserts the refusal the
checker owes and not merely that the code ran: a `## Ledger` that opens with prose must
still refuse a bogus state, an `owns:` written with a line window must still collide with
the bare file, and a width typed outside `[subagents]` must not size the wave.

Run: python3 -m unittest discover -s tests/python -p 'test_plan_check_rules.py' -t .
"""

from __future__ import annotations

import contextlib
import importlib.util
import io
import os
import pathlib
import sys
import tempfile
import types
import unittest

REPO_ROOT = pathlib.Path(__file__).resolve().parents[2]
HELPERS = REPO_ROOT / "templates" / "common"

# The payload group //tests:py_coverage has to carry for this file to arrive in the
# runfiles tree at all. An absent helper under `bazelisk test` is that missing data edge,
# not a broken program, so it fails there and names the label; out of Bazel the same tree
# may simply lack the payload, and that is a skip.
PAYLOAD_LABEL = "//templates/common:payload"


def load_helper(filename: str, module_name: str) -> types.ModuleType:
    """Import one seeded helper by path, as the CLI that runs it would."""
    path = HELPERS / filename
    if not path.is_file():
        message = ("%s is not in the tree; //tests:py_coverage needs data = [%s]"
                   % (filename, PAYLOAD_LABEL))
        if os.environ.get("TEST_TMPDIR"):
            # A skip under `bazelisk test` would bill nothing and still print ok, which
            # is the gate that measures nothing.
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


def error_lines(*texts: str) -> list[str]:
    """The `error:` lines a checker printed, which is what its exit code answers to."""
    return [line for text in texts for line in text.splitlines()
            if line.startswith("error:")]


PLAN = """# Micro-plan: rules-fixture

<!-- ez-micro-plan v1 -->

## Goal
Cover the checker's own parsing and refusal rules.
- A1: every rule below is refused by name -- check: `grep -q def tests/BUILD.bazel`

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

# The writer family this session pins, and the alias one render gives the whole family.
WRITER_PINS = ('general-purpose = "agent-swarm"\n'
               'implementer = "agent-swarm"\n')


class PlanCheckRulesTest(unittest.TestCase):
    """The parsing and rule-validation half of the pre-dispatch gate."""

    module: types.ModuleType

    @classmethod
    def setUpClass(cls) -> None:
        cls.module = load_helper("ez-micro-plan.plan_check.py", "ez_plan_check_rules")

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="evo-t1-plan-rules-")
        self.addCleanup(self._tmp.cleanup)
        self.root = pathlib.Path(self._tmp.name) / ".grok/plans/rules-fixture"
        (self.root / "ctx").mkdir(parents=True)
        (self.root / "results").mkdir()
        for name, body in (("L0.md", "# contract\n"), ("L1-src.md", "# src lane\n"),
                           ("L1-map.md", "# map lane\n")):
            (self.root / "ctx" / name).write_text(body, encoding="utf-8")
        # A path no fixture writes, so the checker falls back to its shipped default
        # instead of opening this machine's own ~/.grok/config.toml.
        self.absent_config = str(pathlib.Path(self._tmp.name) / "no-profile"
                                 / "config.toml")

    def plan(self, body: str = PLAN) -> str:
        path = self.root / "plan.md"
        path.write_text(body, encoding="utf-8")
        return str(path)

    def check(self, plan: str, *flags: str) -> tuple[int, str, str]:
        return call_main(self.module, [plan, "--config", self.absent_config, *flags])

    def check_at(self, plan: str, config: str, *flags: str) -> tuple[int, str, str]:
        """The same run against one profile written by the test that asks."""
        return call_main(self.module, [plan, "--config", config, *flags])

    def profile(self, name: str, body: str) -> str:
        path = pathlib.Path(self._tmp.name) / "profiles" / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(body, encoding="utf-8")
        return str(path)

    def set_spawns(self, body: str, role: str, value: str) -> str:
        """Put `spawns: <value>` on every task block that names `role`."""
        return body.replace(f"- role: {role}\n", f"- role: {role}\n- spawns: {value}\n")

    # -- the markdown readers ---------------------------------------------------------

    def test_prose_above_a_table_does_not_blind_the_reader_to_its_rows(self) -> None:
        # A parent that writes a sentence under `## Ledger` is explaining the wave, not
        # ending the table: the rows after it still have to be read, or a bogus state
        # walks out of the gate unseen.
        body = PLAN.replace("## Ledger\n",
                            "## Ledger\n\nThe wave order follows the needs graph.\n")
        code, out, err = self.check(self.plan(body), "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        broken = body.replace("| T01 | ready |", "| T01 | readyish |")
        code, out, err = self.check(self.plan(broken), "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("readyish", out + err)

    def test_a_prose_heading_inside_tasks_closes_the_block(self) -> None:
        # Only `### T<nn> -- ...` opens a task. A heading typed under `## Tasks` that is
        # not one ends the block, or the keys beneath it are quietly added to the last
        # real task and rewrite a role nobody meant to rewrite.
        body = PLAN.replace(
            "\n## Ledger\n",
            "\n### Notes\n\nProse that belongs to no task.\n"
            "- role: general-purpose\n- owns: scripts/lib/fixture.sh\n"
            "- lane: nope\n\n## Ledger\n")
        code, out, err = self.check(self.plan(body), "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn("summary: 5 tasks", out)

    def test_an_owns_entry_with_a_line_window_names_the_same_file(self) -> None:
        # The window is the part a reader edits, not a second path: `a.sh` and `a.sh:40-75`
        # are one file, so both children go out and write it. The refusal has to name the
        # file the children open, not the spelling one of them used.
        body = PLAN.replace("- owns: scripts/lib/fixture-lane.sh\n",
                            "- owns: scripts/lib/fixture.sh:40-75\n")
        code, out, err = self.check(self.plan(body), "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("T01 and T02 both own scripts/lib/fixture.sh and no dependency "
                      "orders them", out)

    def test_a_colon_that_is_not_a_line_window_survives_the_path_reader(self) -> None:
        strip = self.module.strip_line_range
        self.assertEqual(strip("scripts/lib/fixture.sh:40-75"),
                         "scripts/lib/fixture.sh")
        self.assertEqual(strip("scripts/lib/fixture.sh:40"), "scripts/lib/fixture.sh")
        # A drive, an absolute path, and a tail that is not a range are all part of the
        # path: stripping them invents a file that does not exist.
        self.assertEqual(strip("C:/logs/plan.md:40"), "C:/logs/plan.md:40")
        self.assertEqual(strip("/srv/notes.md:40"), "/srv/notes.md:40")
        self.assertEqual(strip("notes.md:latest"), "notes.md:latest")
        self.assertEqual(strip("notes.md"), "notes.md")

    # -- the profile readers ---------------------------------------------------------

    def test_a_width_outside_the_subagents_table_is_not_a_width(self) -> None:
        # `[subagents.models]` below the table is a table of lane ids and a bare key above
        # it belongs to nobody: a width read from either sizes a wave the session can never
        # fill, so only the one table answers.
        config = self.profile(
            "decoys.toml",
            "# a hand-written profile\nmax_concurrent = 99\n\n"
            "[subagents]\n# the real ceiling\nmax_concurrent = 2\n"
            "sampling_limit = 3\n\n[subagents.models]\nmax_concurrent = 7\n")
        body = PLAN.replace("- slots: 2\n", "")
        code, out, err = self.check_at(self.plan(body), config, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn("| 2 slots | wave width 2 |", out)

    def test_a_profile_with_no_subagents_table_leaves_the_depth_rule_silent(self) -> None:
        # A laptop that never rendered a profile answers nothing about the ceiling, and a
        # plan has to check clean there: silence, not a finding it cannot satisfy.
        config = self.profile("no-table.toml", "[other]\nfoo = 1\n")
        code, out, err = self.check_at(self.plan(self.set_spawns(PLAN, "explore", "1")),
                                       config, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertNotIn("max_depth", out)

    def test_an_unreadable_profile_is_not_call_stack_managed(self) -> None:
        # The severity of a missing depth key turns on who owns the file, so a profile the
        # checker cannot open must answer "not the render's" rather than raise.
        a_directory = pathlib.Path(self._tmp.name) / "profiles"
        a_directory.mkdir(parents=True, exist_ok=True)
        self.assertIs(self.module.profile_is_stack_managed(str(a_directory)), False)
        rendered = self.profile("rendered.toml",
                                "# managed-by: evo-t1-coder-stack\n[subagents]\n")
        self.assertIs(self.module.profile_is_stack_managed(rendered), True)
        self.assertIs(self.module.profile_is_stack_managed(self.absent_config), False)

    def test_a_pin_is_read_only_from_subagents_models_and_only_for_writers(self) -> None:
        # A role the block names outside that table, a value nobody quoted, a mapper's
        # pin, and a role pinned twice all say nothing about where the fan-out lands --
        # and the finding that does fire has to name only what is true.
        config = self.profile(
            "pins.toml",
            "[subagents]\nmax_concurrent = 2\ngeneral-purpose = \"agent\"\n\n"
            "[subagents.models]\n# the writer family\n" + WRITER_PINS +
            'explore = "agent-explore"\ngeneral-purpose = "agent-other"\n'
            "implementer = agent-swarm\n")
        code, out, err = self.check_at(self.plan(PLAN), config, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn("Dispatch names no writers lane: this session pins "
                      "general-purpose, implementer to agent-swarm", out)
        self.assertNotIn("explore to", out)
        self.assertNotIn("agent-other", out)
        # A block that pins only the mapper family places no writer anywhere, so the plan
        # that records no lane still owes no finding.
        mappers = self.profile("mappers.toml",
                               "[subagents]\nmax_concurrent = 2\n\n"
                               "[subagents.models]\nexplore = \"agent-explore\"\n")
        code, out, err = self.check_at(self.plan(PLAN), mappers, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertNotIn("writers lane", out)

    def test_a_declared_writers_lane_that_argues_with_the_pin_is_refused(self) -> None:
        # The key records what the render gave, not what the plan wanted: a plan that
        # copied the rollback pin sizes its wave for the whole fleet and queues behind
        # one session-pinned model, and finds that out from a queue.
        config = self.profile("pinned.toml",
                              "[subagents]\nmax_concurrent = 2\n\n"
                              "[subagents.models]\n" + WRITER_PINS)
        declared = PLAN.replace("- lane: agent-swarm\n",
                                "- lane: agent-swarm\n- writers lane: agent\n")
        code, out, err = self.check_at(self.plan(declared), config, "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("Dispatch declares writers lane: agent but this session pins "
                      "general-purpose, implementer to agent-swarm", out)
        # The same key recording the alias the block really gives is the plan that is
        # telling the truth, and it owes no finding either way.
        honest = PLAN.replace("- lane: agent-swarm\n",
                              "- lane: agent-swarm\n- writers lane: agent-swarm\n")
        code, out, err = self.check_at(self.plan(honest), config, "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertNotIn("writers lane", out)

    def test_pins_that_name_no_writer_role_answer_the_lane_rule_with_nothing(self) -> None:
        # `check_writers_lane` turns around on an empty pin dict before either half runs,
        # so the CLI can only hand the two guards a dict that names a writer. A caller
        # that does not is the case each guard holds: a mapper's pin is no writer's
        # placement, and a lane every pin already agrees with argues with nobody.
        report = self.module.Report()
        self.module.check_writers_lane_absent("", {"reviewer": "agent-review"},
                                              "([subagents.models] in x)", report)
        self.assertEqual([], report.errors)
        self.assertEqual([], report.warnings)
        self.module.check_writers_lane_declared("agent-swarm",
                                                {"general-purpose": "agent-swarm"},
                                                "([subagents.models] in x)", report)
        self.assertEqual([], report.errors)
        self.assertEqual([], report.warnings)

    def test_a_writer_plan_that_records_no_cap_source_is_warned(self) -> None:
        # `slots:` is the figure every width rule turns on, and a number typed from memory
        # is the remembered cap again: the fleet is sized for a ceiling nothing prints.
        body = PLAN.replace("- cap source: [subagents] max_concurrent in "
                            "~/.grok/config.toml\n", "")
        code, out, err = self.check(self.plan(body), "--ready")
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertIn("Dispatch records no cap source: a width no reader prints is the "
                      "remembered cap again", out)

    # -- the refusals ---------------------------------------------------------------

    def test_a_task_defined_twice_is_refused_and_the_later_block_dropped(self) -> None:
        # Every later check keys by id, so a twin block is invisible to the Ledger and to
        # the collision rule while the wave walks the list and hands one id out twice.
        twin = """
### T01 -- a second block under the same id
- lane: src
- role: general-purpose
- owns: scripts/lib/fixture.sh
- reads: L0, L1-src
- needs: none
- calls: 8
- done: `grep -q resolve_lane scripts/lib/fixture.sh`
- report: results/T01.md

"""
        body = PLAN.replace("\n## Ledger\n", twin + "## Ledger\n")
        code, out, err = self.check(self.plan(body), "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("T01 is defined twice in ## Tasks; the later block is ignored", out)
        # Because the later block is dropped, the twin cannot answer with a collision
        # against itself, which a task can never satisfy about its own dependency list.
        self.assertNotIn("no dependency orders them", out)
        self.assertIn("summary: 5 tasks", out)

    def test_a_dependency_cycle_is_refused(self) -> None:
        # A cycle has no ready member, so it is not a narrow wave but a plan that can
        # never dispatch at all, and no wave rule can answer it.
        body = PLAN.replace("- owns: scripts/lib/fixture-lane.sh\n- reads: L0, L1-src\n"
                            "- needs: none\n",
                            "- owns: scripts/lib/fixture-lane.sh\n- reads: L0, L1-src\n"
                            "- needs: T01\n")
        body = body.replace("- needs: none\n", "- needs: T02\n", 1)
        code, out, err = self.check(self.plan(body))
        self.assertEqual(code, 1, out + err)
        self.assertIn("dependency cycle through T01", out)
        self.assertIn("dependency cycle through T02", out)

    def test_two_tasks_that_share_a_file_in_order_do_not_collide(self) -> None:
        # The rule is about two children open at once. A task that needs the other runs
        # after it, so the hand-off is the plan working, not the plan colliding.
        body = PLAN.replace("- owns: scripts/lib/fixture-lane.sh\n- reads: L0, L1-src\n"
                            "- needs: none\n",
                            "- owns: scripts/lib/fixture.sh\n- reads: L0, L1-src\n"
                            "- needs: T01\n")
        body = body.replace("- lane: agent-swarm\n",
                            "- lane: agent-swarm\n- narrow waves ok: T02 follows T01\n")
        code, out, err = self.check(self.plan(body))
        self.assertEqual([], error_lines(out, err), out + err)
        self.assertEqual(code, 0, out + err)
        self.assertNotIn("both own", out)

    def test_a_spawns_value_that_is_not_a_number_is_refused(self) -> None:
        # A prose `spawns: several` is not zero children: priced as none it certifies a
        # tree whose streams nobody counted.
        code, out, err = self.check(self.plan(self.set_spawns(PLAN, "explore",
                                                              "several")), "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("T03 spawns 'several' is not a number", out)

    def test_a_spawner_that_ships_a_file_is_refused(self) -> None:
        # A child that fans out has its own wave to merge; the rulebook holds it to
        # `owns: -`, so a writer that also spawns is a task cut wrong, not a saving.
        body = PLAN.replace("- role: general-purpose\n- owns: scripts/lib/fixture.sh\n",
                            "- role: general-purpose\n- spawns: 1\n"
                            "- owns: scripts/lib/fixture.sh\n")
        code, out, err = self.check(self.plan(body), "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("T01 spawns 1 children but owns scripts/lib/fixture.sh; "
                      "a spawner ships nothing", out)

    def test_a_spawner_whose_fan_out_passes_the_fleet_is_refused(self) -> None:
        # Each child is a session holding a stream, and the boxes refuse an over-admitted
        # stream rather than queue it, so one task's fan-out has to fit on its own.
        body = self.set_spawns(PLAN, "explore", "20")
        body = body.replace("- review: T03, T90, T91\n", "- review: T03\n")
        code, out, err = self.check(self.plan(body), "--ready")
        self.assertEqual(code, 1, out + err)
        self.assertIn("T03 and its 20 children need 21 streams; the fleet holds 15", out)


if __name__ == "__main__":
    unittest.main()
