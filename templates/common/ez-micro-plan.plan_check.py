#!/usr/bin/env python3
# managed-by: evo-t1-coder-stack -- stack-seeded helper. The canonical source is
# templates/common/ez-micro-plan.plan_check.py in evo-t1-coder-stack: change the seed there and
# re-materialize this copy; editing the copy in a home invites it being restored.
"""Check a micro-plan before a fleet is dispatched, and print the ready wave.

The gate for a fan-out that is meant to fill every subagent slot. A wave narrower
than the slots still free -- the opening wave, or any later level of the `needs:`
graph -- leaves the fleet idle for the whole run and is refused outright by
`report.error`; neither the opening rule nor the level rule has a warning path, and
a level the wave could not have widened anyway (the fleet ran out of streams, or
every task in it is already thin) stays silent rather than blamed. Only a written
reason waives one: `narrow: <why>` on a task block of that wave, or the plan-wide
`narrow waves ok:` line. The opening wave's second refusal -- every producer shipped,
seats still empty, a task in the wave holding more files than a micro task carries --
answers to neither: a plan cannot excuse its own fat tail with a sentence it typed into
prose, so that branch hears only the structured `## Waiver` section below. Two
ready tasks that share a file collide the moment both are spawned, so both are
refused here rather than discovered at wave 3.

Parsed shape (see the skill body for the format): a `## Dispatch` block with
`slots:` and the optional `cap source:` naming where that figure came from, the
optional `fleet:` stream ceiling, `lane:`, the optional `writers lane:`
record of the alias the session pins the writer roles to, the optional `review:`
skeptic panel -- three angles at least, since one skeptic re-reads its own report --
and the optional `narrow waves ok:` waiver, which speaks for every narrow-wave rule
from the opening wave up, the `--ready` dispatch included; the optional `## Waiver`
section, which is the only waiver the fat-tail refusal hears and carries two keys read
the way `## Dispatch` reads `slots:` and `fleet:` -- `narrow waves ok:` giving the
reason and `instrument:` naming the measurement that proves the fleet was already busy
(`cost-line`, `ready-line`, `subagent-check`, or `subagents-table`); a `## Lanes` table,
`### T<nn> -- <summary>` task blocks each carrying
lane/role/owns/reads/needs/calls/done/report and the optional `spawns:`, and a
`## Ledger` table with one row per task.

The task `role:` is the `subagent_type` handed to spawn_subagent, not a prose label for
the work: each accepted value is a key of the profile's `[subagents.models]` block, so
that one field is what decides the lane the child rides. The accepted names are the ten
keys the seed pins -- writers `general-purpose`, `implementer`, `documenter`, `tester`;
mappers `explore`, `explorer`; planners `plan`, `architect`; skeptics `reviewer`,
`security-auditor` -- and a name outside them is an error, because a role the block never
names rides the parent's own model. `general-purpose` is valid and means the spawn
carries no `subagent_type` at all; a wave whose roles lived only in its prompt text came
back general-purpose on all fifteen children, each waiting on one session-pinned queue.
The pin is why a task that names a writer key has to ship something: those four keys
share `grok_subagents_lane`, whose job is to place a wave of writers over the boxes, so a
writer-keyed task owning no file warns -- it pays a writer's placement to do a read that
the mapper, planner, or skeptic keys are pinned elsewhere for.

Usage:
    ez-micro-plan.plan_check.py PLAN [--slots N] [--ready] [--json]
                                      [--no-files] [--strict] [--config PATH]

The session's real slot count is read from the rendered Grok Build config instead of
being taken from the plan: the smaller of `[subagents] max_concurrent` and `[subagents]
sampling_limit` where a profile carries both, the one key where it carries only one, and
the shipped default where it carries neither -- the same number
scripts/subagent-check.sh's `session_width` prices on, so the two answer alike while
every width key reads as a positive integer; a cap only one reads splits them -- that
CLI refuses the profile, this checker prices on the key that read. That path defaults to
~/.grok/config.toml and `--config PATH` or EVO_T1_GROK_CONFIG moves it (the latter is how
the Bats suite drives it). A config that is missing, unreadable, or carries neither key is
not an error: the default answers and the plan still checks clean. Precedence is
`--slots`, then the plan's `slots:`, then the resolved count, and a plan that declares
no `slots:` inherits that count silently. That same file's `[subagents.models]` block
is what decides where the writer roles ride, so it is the witness for the plan's
`writers lane:`; a block that pins no writer role contradicts nobody, exactly as a
profile naming no width does. The one `[subagents]` key a spawner plan cannot go unasked
about is `max_depth`: a child at that ceiling never receives `spawn_subagent` at all, so
a plan that hands a task `spawns:` under a ceiling with no room below it certifies
children that can never be spawned.

Exit codes: 0 clean, 1 violations found, 2 usage/environment error.

With --json the figures the stderr mirror prints ride in the object as
`ready_count`, `wave`, `cost`, `wave_streams`, `in_flight` and `fleet`, where
`cost` is the streams the tree holds: the wave plus everything a `running` Ledger
row still has in flight. `slots_source` names where the `slots` figure came from
(`cli`, `plan`, `plan+config`, `config`, or `default`) and `slots_configured` is the
count the session's own config answered, or the default it fell back to.
`--ready --json` prints the object first and the bare ids after it.

Every run opens stderr with one provenance line -- `note: checker <path> (<n> lines)`,
both figures read off the bytes that are actually running and `<n>` counted the way
`wc -l` counts -- because this gate exists twice on a stack box: the seed at
`templates/common/ez-micro-plan.plan_check.py` and the copy the boot materialized under
a skill home, which stays at whatever that workspace booted with. When the plan's own
checkout holds a checker that is not the running file, the same line names that copy and
says to run it, because the stale twin reports zero errors on rules it never grew. The
line rides stderr, so `--json` stdout and the `--ready` id list stay a bare list.
"""

import argparse
import json
import os
import re
import sys

MARKER = "ez-micro-plan v1"
SECTIONS = ("Goal", "Dispatch", "Lanes", "Tasks", "Ledger")
TASK_KEYS = ("lane", "role", "owns", "reads", "needs", "calls", "done", "report")
# The task `role:` value is the `subagent_type` the spawn passes, which is the key
# `[subagents.models]` is matched on -- so this field, not the prompt text, decides the
# lane. The ten names are exactly the keys the seed pins in
# templates/{devcontainer,workspace}/grok-config.toml.tftpl, grouped by the family each
# one shares a `--var` with; `general-purpose` is what a spawn carries when it names no
# subagent_type, so it stays legal and rides the parent's own model.
ROLES = (
    "general-purpose",
    "implementer",
    "documenter",
    "tester",
    "explore",
    "explorer",
    "plan",
    "architect",
    "reviewer",
    "security-auditor",
)
# The roles whose seeded tools list carries no write, so a task naming one owns nothing.
READ_ONLY_ROLES = (
    "explore",
    "explorer",
    "plan",
    "architect",
    "reviewer",
    "security-auditor",
)
LEDGER_STATES = ("ready", "running", "done", "failed", "blocked", "skipped")
CALLS_HARD_MAX = 25
CALLS_SOFT_MAX = 15
OWNS_SOFT_MAX = 3
# A task at or under this budget with one file and no children has nothing left that
# splitting could produce; see thin_task.
THIN_CALLS_MAX = 5
# The tree-wide stream ceiling: fleet_stream_count in scripts/lib/spark_recipe.sh.
FLEET_DEFAULT = 15
# The session's own ceiling when no rendered profile answers: the width
# scripts/seed-dev-env.sh ships for [subagents] max_concurrent, which is what both a
# stack-rendered workspace and a contributor home boot with.
SLOTS_DEFAULT = 15
# Where that profile sits. EVO_T1_GROK_CONFIG and --config move it, which is what keeps
# the Bats suite off the machine's real ~/.grok/config.toml.
GROK_CONFIG_ENV = "EVO_T1_GROK_CONFIG"
GROK_CONFIG_DEFAULT = "~/.grok/config.toml"
# The two [subagents] keys that bound one parent's in-flight children. A hand-narrowed
# profile can carry either, and one carrying both is priced on the SMALLER -- the cap a
# spawn really queues behind, which is what `session_width` in
# scripts/subagent-check.sh answers with. The tuple order is not a preference: it
# decides a tie, where that CLI names max_concurrent.
SUBAGENT_SLOT_KEYS = ("max_concurrent", "sampling_limit")
# The [subagents] key that decides whether a child may spawn at all. The CLI's own
# default is documented per route -- 5 on the daemon route, 1 on the shell route -- so
# an absent key says nothing about the ceiling, and a child already at that ceiling is
# never handed `spawn_subagent` in the first place. Two is therefore the least ceiling a
# plan with a `spawns:` task can run under: the parent sits at 1, its child at 2, and the
# grandchild that child fans out still has to be able to exist.
SUBAGENT_DEPTH_KEY = "max_depth"
SUBAGENT_KEYS = SUBAGENT_SLOT_KEYS + (SUBAGENT_DEPTH_KEY,)
SPAWN_ROOM_MIN_DEPTH = 2
# The two spellings scripts/subagent-check.sh's profile_carries_marker greps for: the
# comment the render writes, and the TOML key a hand-edited file keeps after the comment
# is lost. A file carrying either is one the render owns, which is what makes a key that
# render should have written a refusal rather than a nudge.
STACK_MARKERS = ("managed-by: evo-t1-coder-stack", "__evoT1Stack = true")

SUBAGENT_TABLE_RE = re.compile(r"^\[\s*subagents\s*\]\s*(?:#.*)?$")
# Digits only: a quoted or commented-out width is not a width, which is the same rule
# scripts/subagent-check.sh's reader holds to.
SUBAGENT_INT_RE = re.compile(
    r'^"?(?P<key>[a-z_]+)"?\s*=\s*\+?(?P<value>\d+)(?:\s+#.*)?$'
)
# The writer family, which is what scripts/subagent-check.sh's WRITER_ROLES names and
# what one render moves together: the roles whose pin decides whether a wave of writers
# spreads over every box or queues behind one parent's session-pinned model. The read-
# only roles ride their own lanes and say nothing about where a fan-out lands.
WRITER_ROLES = ("general-purpose", "implementer", "documenter", "tester")
# The optional `## Dispatch` key that records which alias that pin actually gave.
WRITERS_LANE_KEY = "writers lane"
# The wrapping a hand-typed plan puts around that alias. The key of the same line is
# already read through it (`normalize_dispatch_key`), and the value is copied out of the
# very prose that spells the key: a plan that wrote the alias in backticks, quotes, or
# bold meant the one alias the render gave, and comparing the decoration against that
# alias refused a plan for the punctuation around the truth. An alias is a bare slug, so
# none of these characters sits at either end of one and this cannot fold two lanes
# onto each other.
LANE_WRAP_CHARS = "`\"'*_ \t"
# The spellings that carry the key and record no lane: the same nothing-values
# `split_list` reads as empty. Such a line recorded nothing, so it is the absent case the
# contract prices as a warning, never the contradiction it prices as a refusal.
LANE_UNSET_VALUES = (
    "",
    "-",
    "--",
    "none",
    "n/a",
    "na",
    "tbd",
    "todo",
    "0",
    "false",
    "no",
    "nil",
    "null",
    "x",
)
# The optional `## Dispatch` key that records where the `slots:` figure came from. The
# skeleton in ez-micro-plan.SKILL.md asks for it beside `slots:`, because a width with
# no authority named behind it is one the parent remembered rather than one it read.
CAP_SOURCE_KEY = "cap source"
# The `review:` panel is three angles by construction -- the rulebook's requirements,
# proof, and adversary -- because one skeptic re-reads its own report where three argue
# with each other. Which three is the plan's choice; the floor is not.
REVIEW_PANEL_MIN = 3
# The optional `## Dispatch` key carrying the reason a parent gives for a wave it knows
# is narrow, and the spellings that say the opposite of a reason. Both are read in one
# place (`narrow_waves_waived`) because the opening-wave rule and the level forecast have
# to agree on whether the plan said why.
NARROW_WAVES_OK_KEY = "narrow waves ok"
NARROW_WAVES_UNWAIVED = (
    "",
    "-",
    "--",
    "none",
    "n/a",
    "na",
    "tbd",
    "todo",
    "0",
    "false",
    "no",
    "nil",
    "null",
    "x",
)
# The per-task key carrying one wave's own reason: `narrow: <why>` on a task block
# clears the width rule for the wave that task sits in, and no other. It is deliberately
# absent from TASK_KEYS, which lists the keys every task block MUST carry -- a wave's
# reason is optional by construction, and nothing else reads this key.
NARROW_TASK_KEY = "narrow"
# The named section the structured waiver lives in, and the two keys it carries. A
# wave that shipped every producer with seats still empty -- the fat-tail branch -- is
# the one under-fan the plan alone proves, so the sentence that excuses it has to cost
# something a plan cannot invent on the spot: a reason in words AND the name of the
# measurement that says the fleet was already busy. Both are read by `parse_dispatch`,
# the reader `## Dispatch` uses for `slots:` and `fleet:`, so the waiver is a key in a
# named section and not a sentence dropped into prose and called a justification.
NARROW_WAIVER_SECTION = "Waiver"
NARROW_WAIVER_REASON_KEY = "narrow waves ok"
NARROW_WAIVER_INSTRUMENT_KEY = "instrument"
# The measurements that can answer "was the fleet already busy": each prints the figure
# a waiver leans on, so a named instrument is one a reviewer can re-run and disagree
# with. An instrument outside this list names nothing checkable and is refused.
NARROW_WAIVER_INSTRUMENTS = (
    "cost-line",  # the `cost: <n> streams of <fleet>` line --ready prints
    "ready-line",  # the `ready: | wave: | slots:` line the same run prints
    "subagent-check",  # session_width in scripts/subagent-check.sh
    "subagents-table",  # the [subagents] table of the rendered profile
)
# The tail the later-wave refusal answers with. It names `narrow:` rather than the
# dispatch key, because a wave's own reason is the one line that clears that wave alone.
LATER_WAVE_TAIL = (
    "the fleet idles, so split the coarse tasks further, or say why in `narrow:`"
)
# The two tails the opening-wave width rule can answer with, held as constants so the
# reading the plan gets is the reading the suite pins. The idle one keeps the advice the
# report has always given and adds the waiver; the paid one drops "split further"
# altogether, because a wave `fill_wave` bounded at "fleet" has no stream left for a
# finer split to spend and telling a parent to buy one it cannot buy is how a plan ends
# up inventing tasks to look busy. Both name `narrow waves ok:`, which is the only thing
# the plan can type to clear a legitimately narrow opening wave.
OPENING_WAVE_IDLE_TAIL = (
    "the fleet idles, so split the coarse tasks further, or say why in "
    "`narrow waves ok:`"
)
OPENING_WAVE_PAID_TAIL = (
    "the wave already pays every stream the fleet holds, so say why in "
    "`narrow waves ok:`"
)
# The tail for the one narrow opening wave whose idleness the plan itself explains: a
# task in it holding more files than a micro task carries. The advice names the split,
# because that split is what buys the seats back. It names `## Waiver` rather than the
# `narrow waves ok:` line the other two point at, because this is the one branch a
# sentence the plan typed cannot clear -- see `fat_tail_waived`.
OPENING_WAVE_FAT_TAIL = (
    "split the fat task one file per child and the seats fill, or say why in "
    "`## Waiver` with the `instrument:` that says the fleet was already busy"
)
# The table the pin lives in -- `[subagents.models]`, not `[subagents]` above it and not
# any other table whose name happens to end in those two words.
SUBAGENT_MODELS_TABLE_RE = re.compile(r"^\[\s*subagents\.models\s*\]\s*(?:#.*)?$")
# `role = "alias"`, the value quoted: scripts/subagent-check.sh's profile_role_lane reads
# the same shape and a bare word there is not an alias anyone rendered. The key tolerates
# the quotes a hand-edited profile may carry around it.
SUBAGENT_ROLE_RE = re.compile(r'^"?(?P<key>[a-z_-]+)"?\s*=\s*"(?P<value>[^"]+)"')

TASK_RE = re.compile(r"^###\s+(T\d+)\s+(?:--|-{1,2})\s+(.*)$")
KEY_RE = re.compile(r"^-\s+([a-z]+)\s*:\s*(.*)$")
# The key is read through the wrapping a hand-typed plan puts around it. Matching only
# the bare lowercase spelling let a backticked, quoted, bold, or capitalised `review:`
# all drop out of the parse, and the plan then looked like it carried no panel at all:
# the three-angle floor never fired and the run reported zero errors, which is the one
# outcome a mandatory review phase cannot be allowed. The key itself stays bounded to
# three words, which is every key the checker reads (parent keeps, cap source, narrow
# waves ok) and no more, so a prose bullet that happens to carry a colon cannot arrive
# as a key of its own.
DISPATCH_RE = re.compile(
    r"""^-\s*["'`*_]*\s*([A-Za-z][A-Za-z0-9_-]*(?:\s+[A-Za-z][A-Za-z0-9_-]*){0,2})"""
    r"""\s*["'`*_]*\s*:\s*(.*)$"""
)
TABLE_RE = re.compile(r"^\|(.*)\|\s*$")
# Where this checker's own canonical copy sits inside a checkout. The boot materializes a
# second copy at ~/.agents/skills/ez-micro-plan/scripts/plan_check.py (see the
# `config_seed` manifest in scripts/lib/config_seed.sh), and that twin is frozen at the
# boot: a rule the seed grew afterwards never reaches the gate a parent is driving, so
# the answer this program gives depends on which copy was called. The provenance line
# below names both.
SEED_CHECKER_TAIL = os.path.join("templates", "common", "ez-micro-plan.plan_check.py")
# The two directory names a plan sits under -- `<root>/.grok/plans/<slug>/plan.md`, the
# shape `main`'s own `plan` argument documents. It is the one thing that ties a plan
# document to a checkout without asking the cwd, which is the neighbour's root (see the
# decoy in tests/bats/ez-micro-plan.bats).
PLAN_DIR_TAIL = (".grok", "plans")


class Report:
    """Collect findings so the exit code is one decision at the end."""

    def __init__(self):
        self.errors = []
        self.warnings = []

    def error(self, text):
        self.errors.append(text)

    def warn(self, text):
        self.warnings.append(text)


def split_sections(lines):
    """Return {section-title: [lines]} for every `## <title>` block."""
    sections = {}
    current = None
    for line in lines:
        if line.startswith("## ") and not line.startswith("### "):
            current = line[3:].strip()
            sections.setdefault(current, [])
            continue
        if current is not None:
            sections[current].append(line)
    return sections


def parse_table(lines):
    """Return the data rows of the first markdown table in `lines`."""
    rows = []
    for line in lines:
        match = TABLE_RE.match(line.strip())
        if not match:
            if rows:
                break
            continue
        cells = [cell.strip() for cell in match.group(1).split("|")]
        if not cells or all(cell.strip("- ") == "" for cell in cells):
            continue
        rows.append(cells)
    if rows:
        rows = rows[1:]  # the header row is layout, not data
    return rows


def normalize_dispatch_key(key):
    """Fold the ways one Dispatch key is typed onto the one the checker reads.

    Backticks, quotes, bold markers, and a capital first letter are how a key copied out
    of prose arrives; none of them changes what the line means. A reader that matched the
    bare lowercase spelling alone lost the key entirely, and for `review:` that loss was
    a panel that quietly stopped being mandatory rather than a loud finding.
    """
    key = key.strip().strip("`\"'*_").strip().lower()
    return re.sub(r"\s+", " ", key)


def parse_dispatch(lines):
    dispatch = {}
    for line in lines:
        match = DISPATCH_RE.match(line.strip())
        if match:
            dispatch[normalize_dispatch_key(match.group(1))] = match.group(2).strip()
    return dispatch


def parse_tasks(lines):
    """Return ordered task dicts from the `## Tasks` block."""
    tasks = []
    current = None
    for line in lines:
        heading = TASK_RE.match(line)
        if heading:
            current = {"id": heading.group(1), "summary": heading.group(2).strip()}
            tasks.append(current)
            continue
        if line.startswith("### ") or line.startswith("## "):
            current = None
            continue
        if current is None:
            continue
        key = KEY_RE.match(line.strip())
        if key:
            current[key.group(1)] = key.group(2).strip()
    return tasks


def split_list(value):
    """Split a comma or space separated list; `-`, empty, and `none` mean nothing.

    Both separators are accepted because the plan prose writes both -- `reads: L0,
    L1-src` beside `review: T14 T15 T16` -- and a checker that reads only one of
    them turns a three-skeptic panel into one unknown id, which is how a review
    phase silently stops being a panel. These keys hold ids and paths, which carry
    no space here.
    """
    if value is None:
        return []
    text = value.strip()
    if text in ("", "-", "none", "None", "n/a"):
        return []
    return [item.strip("`") for item in re.split(r"[,\s]+", text) if item.strip("`")]


def spawn_count(task):
    """How many children the task spawns itself; absent or unreadable is none."""
    spawns = task.get("spawns", "")
    return int(spawns) if re.match(r"^\d+$", spawns) else 0


def task_streams(task):
    """The model streams one task holds: itself plus every child it spawns."""
    return 1 + task.get("_spawns", 0)


def counted(n, word):
    """`3 slots` / `1 slot`, so a report a parent quotes into its notes reads well."""
    return "%d %s" % (n, word if n == 1 else word + "s")


def strip_line_range(path):
    """`src/lib/spark.sh:40-75` names a window; the file is the part that exists."""
    if ":" in path and not path.startswith("/") and not re.match(r"^[A-Za-z]:", path):
        head, _, tail = path.rpartition(":")
        if head and re.match(r"^\d+(-\d+)?$", tail):
            return head
    return path


def owns_paths(task):
    """The files one `owns:` line names, each read the way `reads:` already reads one.

    A collision is about the file a child opens, not the bytes that spelled it. A plan
    that writes `a.py` in one block and `a.py:1-40` or `./a.py` in the next names one
    file twice, and both children go out and write it. The window is the part a reader
    edits rather than a second path, and `./` is the directory it already sits in, so
    both spellings collapse onto the entry `strip_line_range` leaves behind. Duplicates
    inside one task are that task saying one file twice, not a pair of claimants.
    """
    paths = []
    for entry in split_list(task.get("owns")):
        path = os.path.normpath(strip_line_range(entry))
        if path not in paths:
            paths.append(path)
    return paths


def read_subagents_widths(path):
    """The integer width and depth keys of `[subagents]`, first value per key.

    Parsed by hand the way scripts/subagent-check.sh reads the same block: this checker
    carries no dependency and the question is three keys inside one table, not a document
    that needs a TOML library. Anything the file cannot answer -- missing, unreadable,
    not a table at all -- answers nothing here rather than raising, because a plan has
    to check clean on a machine that never rendered a profile.
    """
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as handle:
            lines = handle.readlines()
    except OSError:
        return {}
    widths = {}
    in_table = False
    for line in lines:
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        if stripped.startswith("["):
            # `[subagents]` and nothing else: `[subagents.models]` below it is a table
            # of lane ids, and a width read from there would be no width at all.
            in_table = SUBAGENT_TABLE_RE.match(stripped) is not None
            continue
        if not in_table:
            continue
        entry = SUBAGENT_INT_RE.match(stripped)
        if not entry:
            continue
        key = entry.group("key")
        if key in SUBAGENT_KEYS and key not in widths:
            value = int(entry.group("value"))
            # A zero ceiling dispatches nothing and spawns nothing, so it is not an
            # answer; the checker's own floor for a slots figure is one.
            if value >= 1:
                widths[key] = value
    return widths


def subagents_table_present(path):
    """Whether the profile carries a `[subagents]` table at all.

    The sibling CLI's depth phase answers nothing when the table is gone, and a plan has
    to check clean on a laptop that never rendered a profile, so a missing table is not
    the same finding as a table that forgot one key.
    """
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as handle:
            for line in handle:
                if SUBAGENT_TABLE_RE.match(line.strip()):
                    return True
    except OSError:
        return False
    return False


def profile_is_stack_managed(path):
    """Whether the profile is one the render owns, which is how its gaps are graded.

    scripts/subagent-check.sh's check_depth holds one severity for the depth keys: hard
    in a file the render writes and cannot leave missing, the operator's own choice in a
    file it does not. The same two markers answer it here, so the checker and that CLI
    call the same profile by the same name.
    """
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as handle:
            text = handle.read()
    except OSError:
        return False
    return any(marker in text for marker in STACK_MARKERS)


def read_subagents_model_pins(path):
    """The aliases the profile's `[subagents.models]` table pins the writer roles to.

    The same hand-rolled table slice `read_subagents_widths` uses two functions up: the
    question is a handful of keys inside one named table, not a document, and this checker
    carries no dependency. Only the writer family is kept -- where a mapper or a skeptic
    rides says nothing about whether a fan-out spreads -- and only a role the block really
    names comes back, because a role with no key rides the parent's own session-pinned
    model, which is no alias this file can read. Nothing read is the honest answer for a
    missing or unreadable profile: a plan has to check clean on a machine that never
    rendered one.
    """
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as handle:
            lines = handle.readlines()
    except OSError:
        return {}
    pins = {}
    in_table = False
    for line in lines:
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        if stripped.startswith("["):
            # `[subagents.models]` and nothing else: `[subagents]` above it holds the
            # widths, and a table that merely ends in these two words is not this
            # session's placement either -- a pin read from there is a confident lie.
            in_table = SUBAGENT_MODELS_TABLE_RE.match(stripped) is not None
            continue
        if not in_table:
            continue
        entry = SUBAGENT_ROLE_RE.match(stripped)
        if not entry:
            continue
        role = entry.group("key")
        if role in WRITER_ROLES and role not in pins:
            pins[role] = entry.group("value")
    return pins


def resolve_session_slots(config_path):
    """Return (count, key, read): the width this session actually gets.

    `key` names which `[subagents]` key answered and `read` says whether any did, so the
    caller can tell a ceiling the machine declared from the default it fell back to. Only
    a number that was really read is worth holding a plan to: where nothing was read the
    checker knows nothing about the session and contradicts nobody.

    Both width keys are priced on the smaller, as `session_width` in
    scripts/subagent-check.sh does: a spawn queues behind the lower cap, and a checker
    that read the first key present would certify a wave the session cannot hold. The
    pair is built in SUBAGENT_SLOT_KEYS order, so a tie names max_concurrent; a key the
    digit reader could not read -- absent, empty, quoted, negative, or 0 -- never enters
    it, so the key that did read prices alone.
    """
    widths = read_subagents_widths(config_path)
    pair = [(widths[key], key) for key in SUBAGENT_SLOT_KEYS if key in widths]
    if not pair:
        return SLOTS_DEFAULT, None, False
    count, key = min(pair, key=lambda entry: entry[0])
    return count, key, True


def check_slot_agreement(declared, session, session_key, config_path, report):
    """The plan's own ceiling against the one the session actually has.

    The width rule exists because an under-wide wave idles the fleet for the whole run,
    and it used to be enforced against a number the plan typed itself: a document that
    wrote `slots: 2` in a 15-slot session passed the rule clean and left thirteen seats
    empty. The rendered profile is the witness now. Over the real count is refused,
    because the wave that plan asks for cannot be dispatched and an over-admitted stream
    is refused rather than queued; under it warns, because a parent that sized a small
    plan honestly still gets to run it, and a rule that refused every plan smaller than
    the fleet would teach parents to inflate the number instead. Two shapes answer
    nothing: a plan that claimed no ceiling, and a machine whose profile named none --
    the checker knows no session there to contradict.
    """
    if declared is None or session_key is None or declared < 1:
        return
    where = "([subagents] %s in %s)" % (session_key, config_path)
    if declared > session:
        report.error(
            "Dispatch declares slots: %d, but this session has %d slots %s; a "
            "wave that wide cannot be dispatched" % (declared, session, where)
        )
    elif declared < session:
        report.warn(
            "Dispatch declares slots: %d, but this session has %d slots %s; %s "
            "sit idle against the session's real ceiling, so widen the split "
            "rather than the number"
            % (declared, session, where, counted(session - declared, "slot"))
        )


def writer_tasks(tasks):
    """The tasks that ship a file, which is what the writer pins place.

    Read-only tasks ride their own roles' lanes, so an all-mapper plan records no
    writers lane and is not asked for one. A task that named no role counts here: the
    missing key is already on the page, and a wave that spawned it spawned a writer.
    """
    return [task for task in tasks if task.get("role") not in READ_ONLY_ROLES]


def writer_lane_groups(pins, want=None):
    """Pair the pinned writer roles with the aliases they ride, in WRITER_ROLES order.

    Returns (roles, aliases), the aliases distinct and in the order they were first
    seen, so the one alias the render gives the whole family reads as one name. `want`
    keeps only the roles pinned somewhere else, which is how the contradiction names
    the roles that argue with the plan rather than every role it could have asked
    about. A role the block never names is in neither list: it rides the parent's own
    model, and no value in the plan can agree or argue with that.
    """
    roles = []
    aliases = []
    for role in WRITER_ROLES:
        alias = pins.get(role)
        if alias is None or (want is not None and alias == want):
            continue
        roles.append(role)
        if alias not in aliases:
            aliases.append(alias)
    return roles, aliases


def declared_writer_lane(dispatch):
    """The alias the plan recorded for its writers, read through its wrapping.

    `normalize_dispatch_key` folds the ways a key is typed onto the one the checker
    reads; the value is copied out of that same prose, so it gets the same reading. The
    line carrying nothing is not a lane, and `lane_is_recorded` is what says so.
    """
    return (dispatch.get(WRITERS_LANE_KEY) or "").strip(LANE_WRAP_CHARS)


def lane_is_recorded(declared):
    """Whether the plan named a lane, as against the key standing there with nothing.

    `- writers lane: -` carries the line and records no fact, which is the absent case
    the contract prices as a warning, not the contradiction it prices as a refusal.
    """
    return bool(declared) and declared.lower() not in LANE_UNSET_VALUES


def check_writers_lane_declared(declared, pins, where, report):
    """Refuse the plan that recorded a lane this session does not give its writers.

    The key is a fact copied off the render, so the one thing worth refusing is the plan
    that copied it wrong or left it stale: it sizes a wave for every box in the fleet
    while every writer queues behind one session-pinned model, and the parent finds that
    out from a queue, not from the checker. The block alone is the witness -- no LiteLLM
    is asked where an alias is deployed, and an alias that table does not name is not
    this session's placement either.
    """
    if not lane_is_recorded(declared):
        return
    roles, aliases = writer_lane_groups(pins, want=declared)
    if not roles:
        return
    report.error(
        "Dispatch declares writers lane: %s but this session pins %s to %s %s; "
        "the key records the lane the render gave, not the one the plan wanted"
        % (declared, ", ".join(roles), ", ".join(aliases), where)
    )


def check_writers_lane_absent(declared, pins, where, report):
    """Warn the plan that sent writers out without recording the lane they ride.

    A warning and never a refusal: the key is optional, plans written before it existed
    and plans built by other suites carry no such line, and an unrecorded fact is a run
    that reported nothing rather than a run that cannot be dispatched.
    """
    if lane_is_recorded(declared):
        return
    roles, aliases = writer_lane_groups(pins)
    if not roles:
        return
    report.warn(
        "Dispatch names no writers lane: this session pins %s to %s %s, so "
        "nothing in the plan says whether the fan-out spreads over every box or "
        "queues behind one" % (", ".join(roles), ", ".join(aliases), where)
    )


def check_writers_lane(dispatch, tasks, pins, config_path, report):
    """The lane the plan says its writers ride against the one this session pinned.

    `writers lane:` records what the render decided rather than what the plan wanted, and
    nothing at plan time can see it: the same document fills a fleet on the unpinned
    lane and queues behind one box's PARALLEL on the rollback pin, at the same `slots:`.
    Two shapes are asked about -- a declaration that argues with the pins, and none at
    all where the plan has writers. Two shapes answer nothing: a profile whose block
    pinned no writer role, which is the laptop case and the case of every plan this
    suite wrote before the key existed, and a plan with no writer task, which has no
    writers lane to record. The value is read through the wrapping the plan typed it in,
    and the nothing-values that carry the key without naming a lane are the absent case,
    not the contradiction.
    """
    if not pins or not writer_tasks(tasks):
        return
    declared = declared_writer_lane(dispatch)
    where = "([subagents.models] in %s)" % config_path
    check_writers_lane_declared(declared, pins, where, report)
    check_writers_lane_absent(declared, pins, where, report)


def check_cap_source(dispatch, tasks, config_path, report):
    """Warn the plan that sent writers out on a width nobody can trace.

    `slots:` is the figure every width rule turns on, and the skill body asks the parent
    to record beside it where that number came from. A plan that typed it from memory is
    the remembered cap again: the fleet is sized for a ceiling nothing prints, and the
    run reads clean because every rule below compares the plan's own number with itself.
    Where the rendered profile answered, the session-agreement check above already
    contradicts such a plan from `[subagents] max_concurrent`; where it did not, the page
    is the only witness left, so this asks for the authority instead of refusing. Two
    shapes answer nothing, and both stay silent: a plan that recorded the line, whatever
    it names, and a plan with no writer task, which pays no fleet width to place anywhere.
    """
    if not writer_tasks(tasks):
        return
    if (dispatch.get(CAP_SOURCE_KEY) or "").strip():
        return
    report.warn(
        "Dispatch records no %s: a width no reader prints is the remembered "
        "cap again, so name where this wave's slots came from -- "
        "[subagents] max_concurrent in ~/.grok/config.toml (%s) is the answer a "
        "reader can go and check" % (CAP_SOURCE_KEY, config_path)
    )


def check_duplicate_ids(tasks, report):
    """One block per id: a repeated id is dispatched twice under one Ledger row.

    Every later check keys by id, so a twin block is invisible to the Ledger and the
    collision rule while `fill_wave` walks the list and hands the id out twice -- two
    children, one `results/T<nn>.md`, one owned file set nobody reviewed. The first
    block wins and the later one is dropped here, so the ready list names the task
    once and the collision rule cannot answer a duplicate with "no dependency orders
    them", which a task can never satisfy about itself.
    """
    seen = set()
    kept = []
    for task in tasks:
        if task["id"] in seen:
            report.error(
                "%s is defined twice in ## Tasks; the later block is ignored"
                % task["id"]
            )
            continue
        seen.add(task["id"])
        kept.append(task)
    tasks[:] = kept


def parse_needs(tasks, report):
    """Attach dependency lists and name unknown task ids."""
    known = {task["id"] for task in tasks}
    for task in tasks:
        needs = split_list(task.get("needs"))
        for need in needs:
            if need not in known:
                report.error("%s needs unknown task %s" % (task["id"], need))
        task["_needs"] = [need for need in needs if need in known]


def ancestors(task_id, needs, seen=None):
    """Every task reachable from task_id through `needs`."""
    seen = set() if seen is None else seen
    for need in needs.get(task_id, []):
        if need not in seen:
            seen.add(need)
            ancestors(need, needs, seen)
    return seen


def check_acyclic(tasks, report):
    needs = {task["id"]: task["_needs"] for task in tasks}
    for task in tasks:
        if task["id"] in ancestors(task["id"], needs):
            report.error("dependency cycle through %s" % task["id"])


def check_collisions(tasks, report):
    """Two tasks that may run at once must not share an owned path."""
    needs = {task["id"]: task["_needs"] for task in tasks}
    order = {task["id"]: ancestors(task["id"], needs) for task in tasks}
    owners = {}
    for task in tasks:
        for path in owns_paths(task):
            owners.setdefault(path, []).append(task["id"])
    for path, claimants in sorted(owners.items()):
        if len(claimants) < 2:
            continue
        for index, first in enumerate(claimants):
            for second in claimants[index + 1 :]:
                ordered = second in order[first] or first in order[second]
                if not ordered:
                    report.error(
                        "%s and %s both own %s and no dependency orders them"
                        % (first, second, path)
                    )


def check_spawns(tasks, dispatch, fleet, report):
    """A spawner pays for every child it fans out, and ships nothing itself.

    `spawns` is optional and a task without it holds the single stream it always
    did. Each child is a session of its own holding a stream too, so a task plus
    its children has to fit the fleet, and a task that spawns is not also a writer.

    One task's fan-out is only half the bill. The rulebook sends the `review:` panel
    out in a single turn -- three skeptics dispatched one at a time pay three serial
    waits for one verdict -- so the panel is the one group a plan cannot serialize
    away, and its `1 + spawns` figures land on the fleet together. Priced per task
    alone, three angles at `spawns: 14` each certify clean while asking 45 streams of
    a 15-stream fleet, and the box refuses the over-admitted ones rather than queueing
    them. No other co-dispatched group owes this: `fill_wave` skips a candidate too
    heavy for the streams still free and lets the cheaper ones behind it go, so a
    level's ordinary tasks reach the fleet a wave at a time, which is the behaviour
    that pin is meant to keep.
    """
    for task in tasks:
        raw = task.get("spawns", "")
        if raw and not re.match(r"^\d+$", raw):
            report.error("%s spawns %r is not a number" % (task["id"], raw))
        task["_spawns"] = spawn_count(task)
        if not task["_spawns"]:
            continue
        owned = split_list(task.get("owns"))
        if owned:
            report.error(
                "%s spawns %d children but owns %s; a spawner ships nothing"
                % (task["id"], task["_spawns"], ", ".join(owned))
            )
        if task_streams(task) > fleet:
            report.error(
                "%s and its %d children need %d streams; the fleet holds %d"
                % (task["id"], task["_spawns"], task_streams(task), fleet)
            )
    panel = panel_ids(dispatch)
    members = [task for task in tasks if task["id"] in panel]
    if len(members) > 1:
        streams = sum(task_streams(task) for task in members)
        if streams > fleet:
            ids = ", ".join(task["id"] for task in members)
            report.error(
                f"{ids} go out in one turn as the `review:` panel and hold "
                f"{streams} streams; the fleet holds {fleet}, and an over-admitted "
                "stream is refused by the box rather than queued, so the panel's "
                "fan-out has to fit it"
            )


def check_spawn_depth(tasks, config_path, report):
    """A plan that spawns owes the profile a ceiling with room under it.

    `[subagents] max_depth` is the key that hands a child `spawn_subagent` or withholds
    it: a task already sitting at the ceiling never receives the tool, so every mapper a
    spawner plan promises comes back through the parent instead of going out at all. The
    checker already reads the widths out of that same table, so the depth is the third
    key it has to read rather than one a plan can hope nobody asks about.

    The CLI's own default is documented per route -- 5 on the daemon route, 1 on the
    shell route -- so a plan cannot tell which ceiling an absent key gave, and the
    severity follows who owns the file the way scripts/subagent-check.sh's check_depth
    grades it: hard for a profile the render writes the key into, a warning for one it
    does not. Where that CLI measures the profile, this measures the plan that asked for
    children, which is why a readable ceiling with no room under it is a refusal here:
    the plan, not the profile, is the thing that can still be re-cut.
    """
    spawners = [task for task in tasks if task.get("_spawns")]
    if not spawners or not subagents_table_present(config_path):
        return
    ids = ", ".join(task["id"] for task in spawners)
    where = f"[subagents] {SUBAGENT_DEPTH_KEY} in {config_path}"
    depth = read_subagents_widths(config_path).get(SUBAGENT_DEPTH_KEY)
    if depth is None:
        finding = (
            f"{ids} spawn children, but {where} is absent and the CLI defaults it 5 "
            "on the daemon route and 1 on the shell route; under the shallow default "
            "a child never receives spawn_subagent, so none of those children ever "
            "goes out"
        )
        if profile_is_stack_managed(config_path):
            report.error(finding)
        else:
            report.warn(finding)
        return
    if depth < SPAWN_ROOM_MIN_DEPTH:
        report.error(
            f"{ids} spawn children, but {where} = {depth} leaves no room below the "
            "ceiling; a child at the ceiling is never handed spawn_subagent, so no "
            "mapper a spawner promises can go out"
        )


def check_review_task(dispatch, tasks, report):
    """Every named skeptic waits on every producer and ships nothing itself.

    The panel is the rulebook's mandatory independent review, so a plan whose tasks ship
    files and which names no skeptic is refused here, in the checker, rather than warned
    about and left to whatever flags the parent happened to pass: the documented
    dispatch line carries no `--strict`, and a mandatory phase that only binds when
    someone remembers a flag is the phase that quietly stops happening. A plan whose
    tasks all read is the one shape that still gets the nudge -- there is no producer
    whose done check went unre-checked. Once a panel is named it is a contract: a
    reviewer that owns a file is its own producer, and one that skips a producer never
    re-runs that producer's `done` check. The key takes a comma list, and each rule below
    runs once per named skeptic. The list is a panel before it is a contract: fewer than
    three distinct ids is a refusal, because a single skeptic reviewing a whole tree
    checks its own reading rather than somebody else's, which is the review phase that
    quietly stops happening.
    """
    reviewers = split_list(dispatch.get("review"))
    if not reviewers:
        finding = (
            "Dispatch names no `review:` task, so nothing re-runs the "
            "producers' own done checks but their own reports"
        )
        shipped = [task for task in tasks if split_list(task.get("owns"))]
        if shipped:
            goods = counted(len(shipped), "file-owning task")
            report.error(
                f"{finding}; the change ships {goods}, which is the change the "
                "mandatory independent review exists to read"
            )
        else:
            report.warn(finding)
        return
    angles = [
        review_id
        for index, review_id in enumerate(reviewers)
        if review_id not in reviewers[:index]
    ]
    if len(angles) < REVIEW_PANEL_MIN:
        report.error(
            "Dispatch `review:` names %s (%s); a panel is %d angles, so the "
            "change is read by three skeptics that did not write it"
            % (counted(len(angles), "angle"), ", ".join(angles), REVIEW_PANEL_MIN)
        )
    for review_id in reviewers:
        check_reviewer(review_id, tasks, report)


def check_reviewer(review_id, tasks, report):
    """The rules one named skeptic is held to, run once per reviewer in the panel."""
    by_id = {task["id"]: task for task in tasks}
    if review_id not in by_id:
        report.error(
            "Dispatch reviews with %s, which ## Tasks does not define" % review_id
        )
        return
    reviewer = by_id[review_id]
    owned = split_list(reviewer.get("owns"))
    if owned:
        report.error(
            "%s is the review task but owns %s; a skeptic cannot review "
            "its own work" % (review_id, ", ".join(owned))
        )
    needs = {task["id"]: task["_needs"] for task in tasks}
    waits = set(reviewer["_needs"])
    for task in tasks:
        if task["id"] == review_id:
            continue
        produced = split_list(task.get("owns"))
        if produced and split_list(task.get("needs")).count(review_id) > 1:
            report.error("%s lists %s in needs twice" % (task["id"], review_id))
        # A fix-up task is allowed to sit behind the reviewer, so it is not one of
        # the producers the reviewer has to wait for.
        if not produced or review_id in ancestors(task["id"], needs):
            continue
        if task["id"] not in waits:
            report.error(
                "%s reviews but does not need %s, which owns %s"
                % (review_id, task["id"], ", ".join(produced))
            )


def check_context_files(plan_dir, tasks, lanes, report, want_files):
    """Every context file a task reads must exist, and be the lane it belongs to."""
    if not want_files:
        return
    for task in tasks:
        for ref in split_list(task.get("reads")):
            if ref == "L0":
                want = os.path.join(plan_dir, "ctx", "L0.md")
                if not os.path.isfile(want):
                    report.error(
                        "%s reads L0 but %s is missing"
                        % (task["id"], os.path.join("ctx", "L0.md"))
                    )
            elif ref.startswith("L1-"):
                lane = ref[3:]
                want = os.path.join(plan_dir, "ctx", "L1-%s.md" % lane)
                if not os.path.isfile(want):
                    report.error(
                        "%s reads %s but %s is missing"
                        % (task["id"], ref, os.path.join("ctx", "L1-%s.md" % lane))
                    )
                elif task.get("lane") and task["lane"] != lane:
                    report.warn(
                        "%s reads the %s brief from lane %s"
                        % (task["id"], ref, task.get("lane"))
                    )
            elif ref.startswith("L2-"):
                want = os.path.join(plan_dir, "ctx", "%s.md" % ref)
                if not os.path.isfile(want):
                    report.error(
                        "%s reads %s but %s is missing"
                        % (task["id"], ref, os.path.join("ctx", "%s.md" % ref))
                    )
                elif ref[3:] != task["id"]:
                    report.warn("%s reads %s, another task's brief" % (task["id"], ref))
            else:
                path = strip_line_range(ref)
                if not os.path.exists(path):
                    report.warn(
                        "%s reads %s, which is not in the checkout" % (task["id"], ref)
                    )
        report_path = task.get("report")
        if report_path:
            expected = os.path.join("results", "%s.md" % task["id"])
            if report_path != expected:
                report.warn(
                    "%s reports to %s, not %s" % (task["id"], report_path, expected)
                )
    for lane, row in sorted(lanes.items()):
        brief = row.get("brief")
        if brief and not os.path.exists(os.path.join(plan_dir, brief)):
            report.error("lane %s names brief %s, which is missing" % (lane, brief))


def check_tasks(tasks, lanes, report):
    if not tasks:
        report.error("no task blocks in ## Tasks")
    if not lanes:
        # An empty roster is not a plan with no lanes to check: every task still names
        # one, and a rule that skipped the comparison whenever the table came up empty
        # let any `lane:` through, so the roster the dispatcher reads the lane brief
        # out of stopped meaning anything. A `## Lanes` nobody filled is the refusal.
        report.error("## Lanes lists no lane for any task to name")
    for task in tasks:
        missing = [key for key in TASK_KEYS if key not in task]
        if missing:
            report.error("%s is missing %s" % (task["id"], ", ".join(missing)))
        if not task.get("summary"):
            report.error("%s has no summary on its heading" % task["id"])
        role = task.get("role", "")
        if role and role not in ROLES:
            report.error(
                "%s role %r is not one of %s" % (task["id"], role, ", ".join(ROLES))
            )
        lane = task.get("lane", "")
        if lane and lane not in lanes:
            report.error(
                "%s names lane %s, which ## Lanes does not list" % (task["id"], lane)
            )
        owns = split_list(task.get("owns"))
        if role in READ_ONLY_ROLES and owns:
            report.error("%s is %s but owns %s" % (task["id"], role, ", ".join(owns)))
        if not owns and role in WRITER_ROLES:
            # The four writer keys share one pin, `grok_subagents_lane`, whose whole job is
            # to spread a wave of writers over the fleet. A task under one that ships no
            # file takes a writer's seat and a writer's placement to do a read, which is
            # what the mapper, planner, and skeptic keys are pinned elsewhere for.
            report.warn(
                "%s is %s but owns no file; the writer roles ride "
                "grok_subagents_lane, so a read pays a writer's placement"
                % (task["id"], role)
            )
        if len(owns) > OWNS_SOFT_MAX:
            report.warn(
                "%s owns %d files; a micro task carries %d or fewer"
                % (task["id"], len(owns), OWNS_SOFT_MAX)
            )
        if not task.get("done"):
            report.error("%s has no done check" % task["id"])
        reads = split_list(task.get("reads"))
        if reads and "L0" not in reads:
            report.warn(
                "%s reads no L0, so it starts without the contract every "
                "other child was given" % task["id"]
            )
        calls = task.get("calls", "")
        if calls:
            if not re.match(r"^\d+$", calls):
                report.error("%s calls %r is not a number" % (task["id"], calls))
            else:
                count = int(calls)
                if count > CALLS_HARD_MAX:
                    report.error(
                        "%s budgets %d calls; split it (max %d)"
                        % (task["id"], count, CALLS_HARD_MAX)
                    )
                elif count > CALLS_SOFT_MAX:
                    report.warn(
                        "%s budgets %d calls; a micro task is %d or fewer"
                        % (task["id"], count, CALLS_SOFT_MAX)
                    )


def check_ledger(tasks, rows, report, section_present):
    if not section_present:
        return {}
    states = {}
    seen = []
    for row in rows:
        if not row:
            continue
        task_id = row[0]
        if not task_id:
            report.warn("ledger row is blank")
            continue
        seen.append(task_id)
        state = row[1].strip().lower() if len(row) > 1 else ""
        if state and state not in LEDGER_STATES:
            # A state the checker cannot read is not "not placed": dispatchable would
            # hand a dispatched or finished task back to the parent to spawn again,
            # with its streams counted, and its dependents would never unblock. A
            # refusal is the only honest answer, so the row names the spelling it got
            # and the ones that mean something here.
            report.error(
                "ledger row %s has state %r; it accepts %s"
                % (task_id, state, ", ".join(LEDGER_STATES))
            )
        if task_id in states:
            # One row per id is what makes the Ledger a record. A second row for the
            # same task overwrote the first in silence, so `| T01 | done |` followed by
            # `| T01 | ready |` read as an unplaced row: the finished child went back
            # into the wave to be spawned again and nobody said a word about the row it
            # had just read twice. The first row wins, as a duplicated task block's
            # first block wins, and the id with both states is the refusal.
            report.error(
                "ledger row %s is listed twice, as %r and then %r"
                % (task_id, states[task_id], state)
            )
            continue
        states[task_id] = state
    known = {task["id"] for task in tasks}
    for task in tasks:
        if task["id"] not in seen:
            report.error("%s has no ledger row" % task["id"])
    for task_id in seen:
        if task_id not in known:
            report.error("ledger row %s has no task block" % task_id)
    return states


def dispatchable(task, states):
    """True when the Ledger has not placed this task and every need it has is paid for.

    One predicate for two questions: which tasks `ready_wave` can put on the fleet,
    and how many the graph actually unblocks at a level. The two must agree or the
    width rule refuses a wave the dispatcher would never have built: that rule
    answers with `report.error`, never a warning.
    """
    if states.get(task["id"], "ready") in (
        "running",
        "done",
        "failed",
        "skipped",
        "blocked",
    ):
        return False
    return all(
        states.get(need, "ready") in ("done", "skipped") for need in task["_needs"]
    )


def pending_task(task, states):
    """True while the Ledger has not placed this task at all.

    The level forecast asks a different question from `dispatchable`: not what may go
    on the fleet right now, but what will be able to once every earlier level has
    landed. Read together with `topo_levels` that is what lets the width rule speak
    before wave 1, which is the only moment its answer can still change the split --
    a rule that waits for the Ledger to advance only reports a shape nobody can act on.
    """
    return states.get(task["id"], "ready") not in (
        "running",
        "done",
        "failed",
        "skipped",
        "blocked",
    )


def thin_task(task):
    """True when splitting this task could not produce another child.

    One owned file at most, a call budget the rulebook already calls micro, and no
    children of its own: the width rule's advice has nothing left to act on, which is
    the same reasoning that keeps `fill_wave` silent when the fleet, not the split, is
    what is full.
    """
    if spawn_count(task):
        return False
    if len(split_list(task.get("owns"))) > 1:
        return False
    calls = task.get("calls", "")
    return bool(re.match(r"^\d+$", calls)) and int(calls) <= THIN_CALLS_MAX


def topo_levels(tasks):
    """Map each task id to its depth in the `needs:` graph; 0 waits on nothing.

    A level is what becomes dispatchable once every earlier level has landed, so it
    is the second place a parent can leave fleet streams empty -- and the first place
    a plan can be too serial to fill them. Tasks inside a `needs:` cycle never settle
    and are left out; `check_acyclic` already refuses that plan, so this stays quiet
    rather than stacking a second error on one the operator is already reading.
    """
    by_id = {task["id"]: task for task in tasks}
    pending = {
        task["id"]: [need for need in task["_needs"] if need in by_id] for task in tasks
    }
    levels = {}
    depth = 0
    frontier = [tid for tid, needs in pending.items() if not needs]
    while frontier:
        for tid in frontier:
            levels[tid] = depth
        depth += 1
        frontier = [
            tid
            for tid, needs in pending.items()
            if tid not in levels and all(n in levels for n in needs)
        ]
    return levels


def fill_wave(candidates, slots, fleet):
    """Fill one wave from `candidates` under both budgets, and report what bounded it.

    Two budgets, and they are not the same number: `slots` caps how many children one
    parent holds in flight, and the wave also stops once the tree would hold more than
    `fleet` model streams, a spawner paying for each child it fans out.

    Returns (wave, streams, bounded_by) with bounded_by "slots" when the slots filled,
    "fleet" when the wave took the fleet down to its last stream with slots still
    free, and "done" otherwise. The third value is the whole point: a wave narrower
    than its slots because there was no stream left to pay for another child is the
    fleet being used, not a split left coarse, and only the second is what the width
    rule exists to catch.

    The line is drawn at an empty fleet rather than at a refused candidate on purpose.
    A plan that put one 7-stream spawner in a level of 8 could have dispatched a
    fourth task had that one been split, so 5 free streams is the plan's shape and the
    warning stands; a plan that filled 15 of 15 has nothing left to split into a
    stream the fleet still owns, and the cheapest child it could name costs one.

    One function holds the policy for every caller on purpose. The pre-dispatch forecast
    used to stop at the first candidate too heavy for the streams left, while this
    dispatcher skips such a candidate and lets a cheaper ready task behind it join, so
    the forecast could report a wave narrower than the one about to go out and warn about
    it. Forecasting a wave means filling it the same way.
    """
    wave = []
    streams = 0
    for task in candidates:
        if len(wave) >= slots:
            return wave, streams, "slots"
        if streams + task_streams(task) > fleet:
            # Skip, do not stop. A spawner too heavy for the streams still free does
            # not own the tasks behind it: the budget exists to fill the fleet, and a
            # cheaper ready task still fits it.
            continue
        wave.append(task)
        streams += task_streams(task)
    if (
        len(wave) < slots
        and streams >= fleet
        and all(task_streams(task) == 1 for task in wave)
    ):
        # The slots stayed free, the last stream went with them, and every child in the
        # wave already costs exactly one stream, so no split can buy another seat: the
        # fleet, not the plan, is what is full. A wave that holds a spawner is different
        # -- its own fan-out is the thing eating the streams, and splitting it into two
        # thinner tasks puts more children on the same budget, which is exactly what the
        # width rule exists to say.
        return wave, streams, "fleet"
    return wave, streams, "done"


def ready_wave(tasks, states, slots, fleet):
    """Tasks whose needs are all done and which are not already running.

    Two budgets, and they are not the same number: `slots` caps how many children
    one parent holds in flight, and the wave also stops once the tree would hold
    more than `fleet` model streams, a spawner paying for each child it fans out.
    """
    wave, streams, _ = fill_wave(
        [task for task in tasks if dispatchable(task, states)], slots, fleet
    )
    return [task["id"] for task in wave], streams


def waiver_value(entry, key):
    """One waiver key's value, or None when it carries no reason.

    The single reading every waiver shape goes through, so a placeholder cannot be a
    reason at one entry point and a reason at another: the empty value, and the falsy
    spellings an author types to say "not waived" (`none`, `false`, `no`, and their
    kin), are the nothing the plan said, not the something the rule asks for.
    """
    value = (entry.get(key) or "").strip()
    if value.lower() in NARROW_WAVES_UNWAIVED:
        return None
    return value


def narrow_waves_waived(entry, key=NARROW_WAVES_OK_KEY):
    """The reason one entry gave for a wave it knows is narrow, or None.

    One reading, consulted by every width rule -- the opening wave and the level
    forecast -- so a parent that recorded why cannot be refused a dispatch it already
    justified at one entry point and warned about at the other. `entry` is the `##
    Dispatch` map for the plan-wide key, or one task block for that wave's own `narrow:`
    line. The key is a reason, not
    a checkbox: a placeholder is the empty value wearing a word, and the falsy spellings
    (`none`, `false`, `no`, and their kin) are what an author types to say "not waived",
    so neither form waives anything.
    """
    return waiver_value(entry, key)


def narrow_waiver_instrument(sections, report):
    """The instrument `## Waiver` names, or None when it names nothing checkable.

    The half of the waiver a plan cannot assert its way past: the plan has to name the
    measurement that proves the fleet was already busy, and the only names that answer
    are the ones this checker and `scripts/subagent-check.sh` actually print. It is read
    as a `## Dispatch` key -- one bullet, one colon, one value, decoration folded away
    the way `normalize_dispatch_key` folds the way a hand-typed plan types a key -- so
    the same words in a paragraph buy nothing.
    """
    waiver = parse_dispatch(sections.get(NARROW_WAIVER_SECTION, []))
    named = normalize_dispatch_key(waiver.get(NARROW_WAIVER_INSTRUMENT_KEY) or "")
    if named in NARROW_WAIVER_INSTRUMENTS:
        return named
    report.error(
        "`## %s` names no instrument the checker can re-run; say which measurement "
        "proves the fleet was already busy (%s)"
        % (NARROW_WAIVER_SECTION, ", ".join(NARROW_WAIVER_INSTRUMENTS))
    )
    return None


def fat_tail_waived(sections, wave_tasks, fat, report):
    """Whether the plan's structured waiver speaks for the fat-tail refusal.

    The branch this answers for shipped every producer the plan holds and left seats
    empty because a task in the wave is holding files other children could have taken,
    so the plan is not small -- it is fat -- and the only person writing the excuse is
    the person who packed the files in. Two things make the waiver worth honouring: a
    reason in words, and an instrument (`narrow_waiver_instrument`) naming the figure
    that says the fleet was busy anyway. The reason may ride the wave's own `narrow:`
    line, because that is the one place a wave speaks for itself, but never on one of
    the fat tasks themselves: the child that took the empty seats cannot write the note
    that excuses taking them, which is the difference between a plan that explains the
    split and a plan that asserts it was fine.
    """
    waiver = parse_dispatch(sections.get(NARROW_WAIVER_SECTION, []))
    reason = waiver_value(waiver, NARROW_WAIVER_REASON_KEY)
    self_waived = []
    if reason is None:
        for task in wave_tasks:
            own = waiver_value(task, NARROW_TASK_KEY)
            if own is None:
                continue
            if task["id"] in fat:
                self_waived.append(task["id"])
            else:
                reason = own
                break
    instrument = narrow_waiver_instrument(sections, report)
    if reason is None:
        if self_waived:
            report.error(
                "the `narrow:` reason waiving the fat wave is written by %s, which %s "
                "the %d files a micro task carries; the fat task cannot waive its own "
                "tail, so say why in `## %s` or on a task that is not fat"
                % (
                    ", ".join(self_waived),
                    "own" if len(self_waived) > 1 else "owns",
                    OWNS_SOFT_MAX,
                    NARROW_WAIVER_SECTION,
                )
            )
        else:
            report.error(
                "`## %s` waives the fat wave but states no reason; %s %s more than the "
                "%d files a micro task carries and the plan has to say in words what "
                "the split could not take back"
                % (
                    NARROW_WAIVER_SECTION,
                    ", ".join(fat),
                    "own" if len(fat) > 1 else "owns",
                    OWNS_SOFT_MAX,
                )
            )
    return reason is not None and instrument is not None


def panel_ids(dispatch):
    """The ids `## Dispatch` names as the skeptic panel, as a set.

    One reading of the key, shared by both width rules, so the opening wave and the
    level forecast can never disagree about who is a skeptic. A panel task needs every
    producer, so it is never in the opening wave and never fills a seat there: counting
    one against a wave's width asked a plan to fill the very seats its own review phase
    had promised to sit in, which refused the mandatory three-angle panel out of the
    same checker that demands it.
    """
    return set(split_list(dispatch.get("review")))


def producers_of(tasks, panel):
    """The tasks that are not on the panel -- the work a wave can fill slots with.

    Consulted by both width rules, the way `narrow_waves_waived` is read once: a width
    is worth holding a plan to only when the plan could have grown it, and a skeptic
    waiting on every producer is not work a split could have put in wave 1.
    """
    return [task for task in tasks if task["id"] not in panel]


def opening_wave_tail(bounded_by):
    """The advice half of the opening-wave refusal, read off what bounded the wave.

    One function holds both readings so the width rule stays one report call: a wave
    `fill_wave` bounded at "fleet" went out with the fleet's last stream spent and every
    child already costing one, so no finer split can buy it another seat and the only
    thing left for the plan to do is record why. Every other narrow wave still owes the
    split. Both readings name `narrow waves ok:`, because a wave that is narrow for a
    reason the parent wrote down is a wave the gate should not refuse.
    """
    return OPENING_WAVE_PAID_TAIL if bounded_by == "fleet" else OPENING_WAVE_IDLE_TAIL


def check_level_width(tasks, states, dispatch, slots, fleet, report):
    """Refuse a later level whose wave cannot fill the session's slots.

    A wave narrower than the session's width is refused at every level of the `needs:`
    graph, not only the first: an idle fleet idles the run wherever the dispatch that
    left it idle sits. The opening wave keeps its own wording and this rule answers with
    `LATER_WAVE_TAIL`, which names the wave's own `narrow:` line. Six silences keep it honest. A level
    below two pending tasks is a chain, not a mistake. A level at or past the deepest one
    that holds real work is only followed by skeptics, so its width is the plan's size and
    the wave-1 rule is the one that speaks to a small plan. A level made only of the
    `review:` panel is narrow by construction, since its task needs every producer. A
    wave that took the fleet down to its last stream with slots still free, with every
    child in it already costing one stream, is the fleet being filled and the parent
    cannot buy streams the boxes do not have. A level whose every task is already thin
    (`thin_task`) has nothing left to split, so blaming it is noise. And any wave whose
    reason the plan recorded clears it: `narrow waves ok: <why>` in `## Dispatch` for
    the whole plan, or `narrow: <why>` on that wave's own task block, both read by
    `narrow_waves_waived`, which every width rule honours the same way.

    The forecast reads `pending_task`, not `dispatchable`: consulted before wave 1, when
    the Ledger is empty, a level's tasks are all still pending and none of them is yet
    unblocked, so a rule that asked for finished needs would answer nothing at the one
    moment its answer can still change the split. It fills the wave through the same
    `fill_wave` the dispatcher uses, so the width it warns about is the width that would
    actually have gone out. What no plan-time arithmetic can see is what the parent
    actually spawned, so `--ready` prints the figures to quote.
    """
    if not tasks:
        return
    panel = panel_ids(dispatch)
    waiver = narrow_waves_waived(dispatch)
    by_id = {task["id"]: task for task in tasks}
    grouped = {}
    for task_id, depth in topo_levels(tasks).items():
        grouped.setdefault(depth, []).append(by_id[task_id])
    # How deep real work goes. A `review:` panel sits one level past every producer, so
    # the deepest raw level is usually just the skeptics: counting them as work waiting
    # behind a level would warn on every plan whose producer graph is two levels deep.
    productive = [depth for depth in grouped if producers_of(grouped[depth], panel)]
    deepest = max(productive) if productive else 0
    for depth in sorted(grouped):
        if depth == 0:
            continue  # the opening wave belongs to the error rule above
        if depth >= deepest:
            # Nothing but skeptics waits behind this level, so its width is the plan's
            # size rather than the graph serialising work away from the fleet. A plan
            # too small to fill the fleet is the wave-1 rule's business; warning here
            # would fire on every short plan and teach a parent to ignore the rule.
            continue
        at_level = [task for task in grouped[depth] if pending_task(task, states)]
        producers = producers_of(at_level, panel)
        if len(producers) < 2:
            continue
        if all(thin_task(task) for task in at_level):
            # Every task here is one file, a micro call budget, and no children of its
            # own, so there is no split left that could put another child on the fleet.
            # Blaming it would tell the parent to invent tasks to look busy, which is the
            # failure the rule exists to avoid; this is the fleet-fill silence seen from
            # the plan's side instead of the boxes'.
            continue
        # Fill the wave from everything the level would put on the fleet, skeptics
        # included. A `review:` task owns no file but it still holds a slot and a stream
        # the moment it goes out, so a forecast that counted only the producers reported
        # a wave narrower than the one about to be dispatched and warned about a level
        # that was about to fill its slots.
        wave, streams, bounded_by = fill_wave(at_level, slots, fleet)
        forecast = len(wave)
        # Only the slots nobody is already holding are up for grabs: a level consulted
        # after the wave left has fewer to fill than `--slots` claims, and blaming it for
        # the seats its own earlier dispatch is standing on is not the split's fault.
        free = slots - sum(
            1 for task in tasks if states.get(task["id"], "ready") == "running"
        )
        # A wave's own reason is as good as the plan-wide one: `narrow: <why>` on any
        # task block in the level clears that level alone, so a parent justifies the one
        # wave it knows is thin without waiving every other wave in the plan.
        reason = waiver
        for task in at_level:
            reason = reason or narrow_waves_waived(task, NARROW_TASK_KEY)
        if forecast >= free or reason:
            continue
        if bounded_by == "fleet":
            # The wave stopped for want of model streams with slots still free, every
            # child in it already costs one stream, and no split can buy another seat:
            # this is the fleet being filled rather than a split left coarse, and
            # GROK_BUILD_AGENTS.md names the stream count as a bound in its own right.
            continue
        report.error(
            "wave %d is %d tasks wide against %d slots; %s"
            % (depth + 1, forecast, free, LATER_WAVE_TAIL)
        )


def stranded_needs(left, states):
    """Name the tasks a stalled wave leaves behind and the ids each one waits on.

    Nothing in the Ledger reads `failed` or `blocked` by the time this is asked, so no
    single row explains the stall. A sentence that only claims a need exists sends the
    parent hunting for a dependency the plan never carried, so every id here comes off
    the parsed `needs:` graph: the ids still outstanding for each stranded task, or the
    task's own Ledger state when it waits on nothing and simply never went out.
    """
    parts = []
    for task in left:
        waiting = [
            need
            for need in task["_needs"]
            if states.get(need, "ready") not in ("done", "skipped")
        ]
        if waiting:
            parts.append("%s waits on %s" % (task["id"], ", ".join(waiting)))
        else:
            parts.append(
                "%s is %s and waits on nothing"
                % (task["id"], states.get(task["id"], "ready"))
            )
    return "; stranded " + "; ".join(parts)


def check_stalled_wave(tasks, states, report):
    """Warn when the plan still holds work and the fleet has nothing it can send.

    A `failed` producer is a legitimate Ledger row and a stranded tail is the graph's
    answer, not the checker's to refuse, so this stays a warning and exit 0. But a run
    with nothing ready, nothing running, and tasks still open is over: the review panel
    will never go out. Printed as `0 errors, 0 warnings` it read as a healthy plan on an
    idle fleet, which is the same silence the `ready: | wave: | slots:` mirror exists to
    break -- the emptiest wave of all was still invisible.
    """
    left = [
        task
        for task in tasks
        if states.get(task["id"], "ready") not in ("done", "skipped")
    ]
    if not left:
        return  # the plan finished; an empty wave is the correct answer
    if any(states.get(task["id"], "ready") == "running" for task in tasks):
        return  # work is in flight, so the gap is a landing away from closing
    if any(dispatchable(task, states) for task in tasks):
        return  # the wave itself is the thing that came up short, and says so
    held_by = {}
    for task in left:
        for need in task["_needs"]:
            if states.get(need, "ready") in ("failed", "blocked"):
                held_by.setdefault(need, []).append(task["id"])
    if held_by:
        why = "; " + "; ".join(
            "%s is %s and holds %s" % (need, states[need], ", ".join(ids))
            for need, ids in sorted(held_by.items())
        )
    else:
        why = stranded_needs(left, states)
    report.warn(
        "%s left and nothing can be dispatched, ready or running%s"
        % (counted(len(left), "task"), why)
    )


def file_line_count(path):
    """Count <path>'s lines the way `wc -l` does, off the file's own bytes.

    The figure a parent sees has to be the figure `wc -l` gives it, because the whole
    point of printing it is comparing one copy of this checker against another.
    """
    with open(path, "rb") as handle:
        return handle.read().count(b"\n")


def plan_repo_root(plan_path):
    """Return the checkout <plan_path> sits in, or None when its path says nothing.

    A plan belongs to the tree that carries its `.grok/plans/` directory, so the root is
    read off the path's own shape rather than off a marker file or the cwd: a scratch
    fixture holds a plan and nothing else, and a cwd walk-up stops at whatever neighbour
    happens to hold a marker.
    """
    here = os.path.dirname(os.path.abspath(plan_path))
    while True:
        parent = os.path.dirname(here)
        if parent == here:
            return None
        if (
            os.path.basename(parent) == PLAN_DIR_TAIL[1]
            and os.path.basename(os.path.dirname(parent)) == PLAN_DIR_TAIL[0]
        ):
            return os.path.dirname(os.path.dirname(parent))
        here = parent


def checker_provenance(plan_path):
    """One line naming the checker that is answering, and the copy the plan's repo holds.

    Two copies of this program answer on a stack box: the seed in the checkout and the
    twin the boot materialized under a skill home. Only the first grows, so the parent
    that drives the second reads `0 errors` out of a gate that never checked the rule it
    is relying on. Both figures come off the bytes running now -- `__file__` and its line
    count -- and nothing here is typed, because a printed identity a caller could not
    falsify is the only kind worth reading.
    """
    running = os.path.abspath(__file__)
    line = "note: checker %s (%d lines)" % (running, file_line_count(running))
    root = plan_repo_root(plan_path)
    seed = os.path.join(root, SEED_CHECKER_TAIL) if root else None
    if seed and os.path.isfile(seed) and not os.path.samefile(seed, running):
        line += "; this plan's repo holds %s (%d lines) -- run that copy" % (
            seed,
            file_line_count(seed),
        )
    return line


def main():
    parser = argparse.ArgumentParser(
        description="Check a micro-plan and print its ready wave."
    )
    parser.add_argument("plan", help="path to .grok/plans/<slug>/plan.md")
    parser.add_argument(
        "--slots",
        type=int,
        default=None,
        help="override the plan's slots (default: its Dispatch value)",
    )
    parser.add_argument(
        "--config",
        default=None,
        help="rendered Grok Build config whose [subagents] block is the "
        "session's real ceiling (default: $%s, then %s)"
        % (GROK_CONFIG_ENV, GROK_CONFIG_DEFAULT),
    )
    parser.add_argument(
        "--ready",
        action="store_true",
        help="print the dispatchable task ids, one per line, after the summary",
    )
    parser.add_argument("--json", action="store_true", help="emit the findings as JSON")
    parser.add_argument(
        "--no-files",
        action="store_true",
        help="skip checking that context files exist on disk",
    )
    parser.add_argument(
        "--strict", action="store_true", help="treat warnings as failures"
    )
    args = parser.parse_args()

    # Provenance before anything else this run says: the width rules a wave is dispatched
    # on live in whichever copy of this file was called, and a stale twin is silent rather
    # than wrong. It rides stderr, above the `ready:` and `cost:` lines a parent quotes, so
    # the id list and the `--json` object stay exactly as pipeable as they were.
    sys.stderr.write(checker_provenance(args.plan) + "\n")

    if not os.path.isfile(args.plan):
        sys.stderr.write("error: no plan at %s\n" % args.plan)
        return 2
    try:
        with open(args.plan, "r", encoding="utf-8") as handle:
            text = handle.read()
    except OSError as exc:
        sys.stderr.write("error: cannot read %s: %s\n" % (args.plan, exc))
        return 2
    except UnicodeDecodeError as exc:
        # A plan that is not text -- a bad merge, a UTF-16 redirect -- is a violation of
        # what a plan is, not a missing file: one clean line the parent can show an
        # operator, and the exit code stays the checker's own decision rather than
        # Python's default for an uncaught traceback.
        sys.stderr.write("error: %s is not valid UTF-8 text: %s\n" % (args.plan, exc))
        return 1

    report = Report()
    lines = text.splitlines()
    if MARKER not in text:
        report.error("no `%s` marker; this is not a micro-plan" % MARKER)

    sections = split_sections(lines)
    for name in SECTIONS:
        if name not in sections:
            report.error("missing `## %s` section" % name)

    dispatch = parse_dispatch(sections.get("Dispatch", []))
    slots_value = (dispatch.get("slots") or "").strip()
    # The session's own ceiling, read off the profile that rendered it. A plan that
    # types its own width used to be the whole of the width rule's evidence, and a
    # document that wrote `slots: 2` in a 15-slot session passed it clean.
    config_path = (args.config or os.environ.get(GROK_CONFIG_ENV) or "").strip()
    config_path = os.path.expanduser(config_path or GROK_CONFIG_DEFAULT)
    session, session_key, session_read = resolve_session_slots(config_path)
    # The same profile's other fleet-width fact: which alias the writer roles ride. The
    # plan records it under `writers lane:` and the checker reads it off the render, so
    # one file answers both and no second path moves under a caller's feet.
    writer_pins = read_subagents_model_pins(config_path)
    # `--slots` is the caller taking the blame for the number and wins outright. A plan
    # that named none inherits the session's count silently, which is the point: the
    # ceiling is no longer the plan's to declare. A `slots:` the checker cannot read
    # stays an error -- a plan that meant something by the key has to say it legibly.
    declared = None
    if args.slots is not None:
        slots = args.slots
        slots_source = "cli"
    elif slots_value == "":
        slots = session
        slots_source = "config" if session_read else "default"
    elif re.match(r"^\d+$", slots_value):
        declared = int(slots_value)
        slots = declared
        slots_source = "plan+config" if session_read else "plan"
    else:
        report.error(
            "Dispatch slots %r is not a count; the session's %d is the ceiling"
            % (slots_value, session)
        )
        slots = session
        slots_source = "config" if session_read else "default"
    if slots < 1:
        report.error("slots must be at least 1")
        slots = 1
    # Only a width actually read from a profile can hold a plan to a ceiling: where the
    # machine rendered none there is no session to contradict, and a plan has to check
    # clean on that laptop. `--slots` already replaced the plan's claim, so `declared`
    # stays None and a caller that named the number owns the consequence.
    check_slot_agreement(declared, session, session_key, config_path, report)
    fleet_value = (dispatch.get("fleet") or "").strip()
    fleet = FLEET_DEFAULT
    if fleet_value:
        if re.match(r"^\d+$", fleet_value) and int(fleet_value) >= 1:
            fleet = int(fleet_value)
        else:
            report.warn(
                "Dispatch fleet %r is not a stream count; using %d"
                % (fleet_value, FLEET_DEFAULT)
            )
    if not dispatch.get("lane"):
        report.error("Dispatch names no `lane:` the fleet rides")
    if not dispatch.get("parent keeps"):
        report.warn("Dispatch lists no `parent keeps:`; hotspots stay with the parent")

    lanes = {}
    for row in parse_table(sections.get("Lanes", [])):
        if row and row[0]:
            lanes[row[0]] = {
                "owns": row[1] if len(row) > 1 else "",
                "role": row[2] if len(row) > 2 else "",
                "brief": strip_line_range(row[3]) if len(row) > 3 else "",
            }

    tasks = parse_tasks(sections.get("Tasks", []))
    check_duplicate_ids(tasks, report)
    parse_needs(tasks, report)
    check_acyclic(tasks, report)
    check_tasks(tasks, lanes, report)
    check_spawns(tasks, dispatch, fleet, report)
    check_spawn_depth(tasks, config_path, report)
    check_collisions(tasks, report)
    check_review_task(dispatch, tasks, report)
    check_writers_lane(dispatch, tasks, writer_pins, config_path, report)
    check_cap_source(dispatch, tasks, config_path, report)
    states = check_ledger(
        tasks, parse_table(sections.get("Ledger", [])), report, "Ledger" in sections
    )
    check_context_files(
        os.path.dirname(os.path.abspath(args.plan)),
        tasks,
        lanes,
        report,
        not args.no_files,
    )

    wave, wave_streams = ready_wave(tasks, states, slots, fleet)
    # Wave 1 is only a design question while the plan is still unstarted. Once a
    # task has been dispatched the opening wave has already filled the fleet, and a
    # plan being driven late in the run has an empty initial wave by construction
    # (its review task needs everything), so re-proving it then is a false error.
    started = any(states.get(t["id"], "ready") != "ready" for t in tasks)
    initial_tasks = [task for task in tasks if not task["_needs"]]
    if tasks and not started:
        # One `fill_wave` answers both opening rules: below it is the stream bill this
        # run prints as `cost:`, and here the width rule has to know whether the seats
        # it blames are seats the fleet still owns or seats the wave already paid for.
        opening, wave1_streams, wave1_bounded = fill_wave(initial_tasks, slots, fleet)
        # Both sides of this comparison count producers, through the same exclusion
        # `check_level_width` uses. The width is what a wave could fill seats with; the
        # ceiling is the widest wave this plan could ever have sent, which is its own
        # producer count capped by the slots. Counting the `review:` panel on either
        # side refuses the panel the rulebook makes mandatory: twelve producers with the
        # three required skeptics named read as a wave of 12 held against a target of 15,
        # and 15 counts three tasks that cannot leave until wave 1 lands.
        #
        # What the ceiling leaves unrefused is a plan holding fewer producers than the
        # session has seats, and that is deliberate. Nothing in such a plan can fill the
        # fleet, so refusing it asks a parent to invent a task to look busy -- the same
        # reason `fill_wave` bounds a wave at "fleet" just below -- and it punishes the
        # change that genuinely is one file. Both facts that make an under-wide run
        # provable are still said out loud: the `ready: | wave: | slots:` line on stderr
        # carries the two widths a parent quotes into the wave's dispatch note, and the
        # branch below refuses the one shape where idle seats are the split's own fault.
        panel = panel_ids(dispatch)
        producers = producers_of(tasks, panel)
        initial_ready = producers_of(
            [
                task
                for task in initial_tasks
                if states.get(task["id"], "ready") == "ready"
            ],
            panel,
        )
        # The same waiver the level forecast honours, read the same way: a plan that
        # recorded why its opening wave is narrow has already justified the dispatch
        # `--ready` is about to print, and refusing it here makes the parent re-litigate
        # a sentence it wrote. One wave's reason belongs on that wave, so a `narrow:`
        # line on any task the wave would have sent clears it too. With no reason on the
        # page the rule still refuses. A structured `## Waiver` reason is the same
        # sentence off a stricter key, so it clears this branch as well.
        opening_waived = narrow_waves_waived(dispatch) or waiver_value(
            parse_dispatch(sections.get(NARROW_WAIVER_SECTION, [])),
            NARROW_WAIVER_REASON_KEY,
        )
        for task in initial_ready:
            opening_waived = opening_waived or narrow_waves_waived(
                task, NARROW_TASK_KEY
            )
        if len(initial_ready) < min(slots, len(producers)) and not opening_waived:
            # `fill_wave` bounded the wave at "fleet" when it took the fleet down to its
            # last stream with slots still free and every child already costing one: a
            # finer split cannot buy a stream the boxes do not have, which is the same
            # reading `check_level_width` takes when it stays silent on such a level.
            # Asking that plan to split anyway is the rule pushing a parent to invent a
            # task to look busy, so the advice names the waiver instead.
            tail = opening_wave_tail(wave1_bounded)
            report.error(
                "wave 1 is %d tasks wide against %d slots; %s"
                % (len(initial_ready), slots, tail)
            )
        elif len(initial_ready) < slots:
            # The wave shipped every producer the plan holds and seats still sit empty.
            # That is the change being smaller than the fleet, which no split repairs --
            # unless a task in the wave is holding files other children could have taken
            # at the same time. A task over the micro cap is the rulebook's "fewer,
            # fatter children" failure, and it is the one under-fan the plan alone can
            # prove, so this is the branch that refuses it. A free-text sentence is not
            # read here: the plan that packed the files in is the plan that would write
            # "it was fine", so this branch answers only to the structured `## Waiver`.
            fat = [
                task["id"]
                for task in initial_ready
                if len(split_list(task.get("owns"))) > OWNS_SOFT_MAX
            ]
            if fat and not fat_tail_waived(sections, initial_ready, fat, report):
                report.error(
                    "wave 1 is %d tasks wide against %d slots with every producer "
                    "shipped, and %s %s more than the %d files a micro task carries; %s"
                    % (
                        len(initial_ready),
                        slots,
                        ", ".join(fat),
                        "own" if len(fat) > 1 else "owns",
                        OWNS_SOFT_MAX,
                        OPENING_WAVE_FAT_TAIL,
                    )
                )
    # The stream price of the opening wave is the wave the dispatcher builds, not the
    # sum of the task blocks: the one fill_wave above, over the same level-0 candidates,
    # so the bill is the `cost:` figure this very run prints and it does not move when
    # the `### T<nn>` blocks are reordered. It speaks before wave 1 only, for the same
    # reason the width rule does -- once the Ledger has moved, the wave that paid those
    # streams has already gone out, and re-billing it refuses a plan for a cost it no
    # longer pays and leaves `--ready` unusable mid-run. What stays worth refusing is a
    # wave that left seats empty with candidates still to send and is not the fleet
    # being full: `fill_wave` only skips a candidate that cannot fit the streams left,
    # so the seats the plan's own fan-out bought are what idled them, and narrowing it
    # is the fix. A wave `fill_wave` bounded at "fleet" is the boxes being used up and
    # stays silent, exactly as the level rule reads the same shape.
    if tasks and not started:
        if (
            wave1_bounded != "fleet"
            and len(opening) < slots
            and len(opening) < len(initial_tasks)
        ):
            report.error(
                "wave 1 costs %d streams against a fleet of %d; a spawner pays "
                "for its children, so narrow the fan-out" % (wave1_streams, fleet)
            )
    check_level_width(tasks, states, dispatch, slots, fleet, report)
    check_stalled_wave(tasks, states, report)
    used_lanes = {task.get("lane") for task in tasks}
    for lane in sorted(lanes):
        if lane not in used_lanes:
            report.warn("lane %s has no task" % lane)

    # The tree, not the wave, is what has to fit the fleet. A task the Ledger says
    # `running` still holds its own stream plus one per child it spawned, and an
    # over-admitted stream is refused rather than queued, so the figure a parent quotes
    # into the wave's dispatch note has to carry the work already in flight beside the
    # wave this call would send. Holding that figure to `fleet` is why it is computed: a
    # tree that over-pays buys a refusal at the box, not a queue, so the plan is refused
    # here while the wave can still be narrowed. This speaks after wave 1 too -- the
    # streams a `running` row holds are being paid right now, which is the one cost the
    # pre-dispatch rules above cannot see and the parent cannot re-cut.
    in_flight = sum(
        task_streams(task)
        for task in tasks
        if states.get(task["id"], "ready") == "running"
    )
    tree_streams = wave_streams + in_flight
    if tree_streams > fleet:
        report.error(
            f"the wave plus the work already running holds {tree_streams} streams; the "
            f"fleet holds {fleet}, and an over-admitted stream is refused by the box "
            "rather than queued, so narrow the wave or land a running task first "
            f"({wave_streams} streams in the wave + {in_flight} already running)"
        )
    ready_count = len([task for task in tasks if dispatchable(task, states)])
    failed = bool(report.errors) or (args.strict and bool(report.warnings))
    if args.json:
        print(
            json.dumps(
                {
                    "plan": args.plan,
                    "slots": slots,
                    "slots_source": slots_source,
                    "slots_configured": session,
                    "tasks": len(tasks),
                    "lanes": len(lanes),
                    "ready": wave,
                    "ready_count": ready_count,
                    "wave": len(wave),
                    "cost": tree_streams,
                    "wave_streams": wave_streams,
                    "in_flight": in_flight,
                    "fleet": fleet,
                    "errors": report.errors,
                    "warnings": report.warnings,
                },
                indent=2,
            )
        )
        if args.ready:
            # The id list a dispatcher pipes stays available under --json; the object
            # prints first, so a caller that wants only one of the two asks for one flag.
            for task_id in wave:
                print(task_id)
    else:
        for finding in report.errors:
            print("error: %s" % finding)
        for finding in report.warnings:
            print("warning: %s" % finding)
        print(
            "summary: %d tasks | %d lanes | %d slots | wave width %d | %d errors, %d warnings"
            % (
                len(tasks),
                len(lanes),
                slots,
                len(wave),
                len(report.errors),
                len(report.warnings),
            )
        )
        if args.ready:
            for task_id in wave:
                print(task_id)
            # The width mirror. Nothing here can observe what the parent spawns, so
            # the two numbers that say how much of the fleet a wave left empty are
            # printed for the parent to quote into the wave's dispatch note: an
            # under-wide wave used to be invisible, which is how a 4-of-15 fleet read
            # as a healthy run. stdout stays a bare id list, so it still pipes. The
            # source tail names which of the three numbers above is in force and what
            # the session's own config said, so a ceiling the plan typed for itself can
            # be told from one the machine declared.
            sys.stderr.write(
                "ready: %d | wave: %d | slots: %d | slots source: %s | "
                "session slots: %d (%s)\n"
                % (
                    ready_count,
                    len(wave),
                    slots,
                    slots_source,
                    session,
                    config_path if session_read else "%s, no width read" % config_path,
                )
            )
            cost = "cost: %s of %d" % (counted(tree_streams, "stream"), fleet)
            if in_flight:
                cost += " (%s in the wave + %s already running)" % (
                    counted(wave_streams, "stream"),
                    counted(in_flight, "stream"),
                )
            sys.stderr.write(cost + "\n")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
