#!/usr/bin/env python3
# managed-by: evo-t1-coder-stack
# Canonical source: skills/reflect-and-evolve/scripts/session_signals.py in
# evo-t1-coder-stack. It ships with the /reflect-and-evolve skill and is stdlib only, so a
# workspace runs it with the python3 already on its PATH.
"""Rank the recent sessions of one repository by the friction they already recorded.

The retrospective this feeds asks "where did the last two weeks actually hurt", and the
honest answer is sitting in the session store as counters, not in anyone's memory. Each
session directory carries a `summary.json` (title, last activity, model) and a sibling
`signals.json` (turn, tool-call, tool-failure, error, regeneration and compaction counts,
plus context window usage). Reading only those two files per session turns a store of
hundreds of directories into one screen of ranked rows.

Reading only those two files is the point and the safety boundary. A session directory also
holds `chat_history.jsonl`, `prompt_history.jsonl` and `events.jsonl`, and those carry
prompts, tool output and diffs: this program never opens them, so a retrospective run cannot
leak a transcript into the transcript. It never prints a message body, a prompt, a diff, a
credential or a file's contents either, only counters and a truncated title.

Usage:
    session_signals.py [--home DIR] [--repo PATH] [--limit N] [--since DAYS]
                       [--store DIR] [--json]

Exit codes: 0 a run that read the store (or found no store), 2 usage error.
"""

import argparse
import json
import os
import re
import sys
from datetime import datetime, timedelta, timezone
from typing import Dict, List, NamedTuple, Optional, Sequence, TextIO, Tuple, Union

DEFAULT_LIMIT = 20
DEFAULT_SINCE_DAYS = 90
TITLE_MAX = 48
LINE_MAX = 120
SUMMARY_NAME = "summary.json"
SIGNALS_NAME = "signals.json"
# How the store spells one repository's directory: under `sessions/`, with every slash of
# the cwd escaped. A worktree-isolated child is filed the same way under its worktree path
# instead, which is why the sweep reads more than one directory (see worktree_child_stores).
SESSIONS_DIR_NAME = "sessions"
ESCAPED_SEP = "%2F"
WORKTREES_SEGMENT = "worktrees"

# The fan-out facts the store really keeps. No key anywhere in signals.json counts a
# spawn, a child or a subagent (measured over the live store), so the honest statement is
# which sessions dispatched, which lanes the child sessions in the same store ran on, and
# how many of those children the store dates as live at one instant -- never how many
# children one dispatch asked for, because `toolsUsed` is already de-duplicated.
SPAWN_TOOL = "spawn_subagent"
CHILD_KINDS = ("subagent", "subagent_resume")
# The mix stays capped so one line stays one screen, and the cut carries the number of
# sessions the suppressed aliases hold: a hidden lane holding a third of the children is
# not the finding a hidden lane holding two is, and only the count tells them apart.
LANE_MAX = 6
# The two timestamps one session may carry. `last_active_at` is the one this program reads
# everywhere else; `created_at` is read on the chance the store dates the open end too, and
# a child carrying only the first is a window closed at both ends.
CREATED_KEY = "created_at"
ACTIVE_KEY = "last_active_at"
# Where this machine says how wide one session's fan-out may run. The pair is the one
# scripts/subagent-check.sh's `session_width` prices and ez-micro-plan.plan_check.py's
# `resolve_session_slots` answers, read the same way: hand-parsed lines, no TOML library,
# because the question is two numbers inside one table. SLOTS_DEFAULT is the last resort
# for a profile that never rendered, so the fan-out line always answers a denominator, and
# the run names the owner's path beside the figure it fell back to the way
# scripts/seed-dev-env.sh prints templates/workspace/coder.tf beside its own
# DEFAULT_TEMPLATE_WIDTH. That template owns the figure -- it is the create-form default of
# grok_subagent_max_concurrent -- and tests/bats/fleet-agents.bats holds this constant
# against the template's own text and against ez-micro-plan.plan_check.py's shipped
# fallback, so a retune that moves one file and not this one is a failing test rather than
# a number that goes on agreeing with an old one.
GROK_CONFIG_NAME = "config.toml"
# The file that owns the figure SLOTS_DEFAULT stands in for, named beside every fallback.
SLOTS_OWNER = "templates/workspace/coder.tf"
SUBAGENT_SLOT_KEYS = ("max_concurrent", "sampling_limit")
SLOTS_DEFAULT = 15
SUBAGENT_TABLE_RE = re.compile(r"^\[\s*subagents\s*\]\s*(?:#.*)?$")
SUBAGENT_SLOT_LINE_RE = re.compile(
    r'^\s*"?(%s)"?\s*=\s*([0-9]+)\s*(?:#.*)?$' % "|".join(SUBAGENT_SLOT_KEYS)
)

# One width per column, so the numbers line up under the header tokens
# sid8 title turns tools toolfail errors regen compaction ctx% age
WIDTHS: Tuple[int, ...] = (8, TITLE_MAX, 5, 6, 8, 6, 5, 10, 5, 4)

# What json.load can hand back, named rather than written as Any: every field read below is
# narrowed through this, so a session carrying a string where a counter belongs still prints
# a row instead of raising.
JsonValue = Union[
    None, bool, int, float, str, List["JsonValue"], Dict[str, "JsonValue"]
]

TIME_FORMATS = (
    "%Y-%m-%dT%H:%M:%S.%f",
    "%Y-%m-%dT%H:%M:%S",
    "%Y-%m-%dT%H:%M",
    "%Y-%m-%d",
)


class ReadError(Exception):
    """One session file could not be read at all, which is a failure, not a warning."""


class Row(NamedTuple):
    """One session as the table prints it, and as one `--json` object spells it."""

    sid: str
    title: str
    turns: int
    tools: int
    toolfail: int
    errors: int
    regen: int
    compaction: int
    ctx_pct: Optional[int]
    age: str
    score: int
    last_active: Optional[datetime]


class Report:
    """Collect the prose lines of one run so the summary can stay the last line.

    Rows go out as they are rendered and these lines wait, because a reader scanning the
    table should see the ranked rows first and the skipped sessions after them. In `--json`
    mode the whole report moves to stderr so stdout stays machine-readable.
    """

    def __init__(self, stream: TextIO) -> None:
        self.stream = stream
        self.lines: List[str] = []
        self.ok = 0
        self.warnings = 0
        self.failed = 0

    def warn(self, line: str) -> None:
        self.lines.append("warning: %s" % line)
        self.warnings += 1

    def fail(self, line: str) -> None:
        self.lines.append("error: %s" % line)
        self.failed += 1

    def note(self, line: str) -> None:
        self.lines.append("note: %s" % line)

    def emit(self) -> None:
        for line in self.lines:
            self.stream.write("%s\n" % line)


def load_json_object(path: str) -> Optional[Dict[str, JsonValue]]:
    """Return the object at path, or None when it is absent or is not a JSON object.

    A session interrupted mid-write leaves a truncated file behind as often as a corrupt
    one does, so unparsable JSON is a warning about that session, not a failed run.
    """
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as handle:
            raw = handle.read()
    except FileNotFoundError:
        return None
    except OSError as exc:
        raise ReadError(str(exc))
    try:
        parsed = json.loads(raw)
    except ValueError:
        return None
    if not isinstance(parsed, dict):
        return None
    return parsed


def as_int(doc: Dict[str, JsonValue], key: str) -> int:
    """Read one counter, defaulting anything that is not a plain number to zero.

    A session missing a field still prints a row, so every key access goes through here
    with a default instead of raising.
    """
    value = doc.get(key)
    if isinstance(value, bool):
        return 0
    if isinstance(value, int):
        return value
    if isinstance(value, float) and value.is_integer():
        return int(value)
    return 0


def as_number(value: JsonValue) -> Optional[float]:
    """Return the value as a float, or None unless it is a real, finite number.

    The JSON parser answers the bare tokens `NaN`, `Infinity` and `-Infinity` with floats
    that make `round()` raise ValueError and `int()` raise OverflowError, and an integer
    literal can be wider than a float, so every number feeding the percent column is
    screened here first. That is what keeps a hostile store from ending the run in a
    traceback.
    """
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    try:
        number = float(value)
    except OverflowError:
        return None
    if not (float("-inf") < number < float("inf")):
        return None
    return number


def as_pct(doc: Dict[str, JsonValue], key: str) -> Optional[int]:
    """Read the context window usage as a whole percent, or None when it is unusable.

    The store already writes `contextWindowUsage` as a percent (measured on 848 live
    sessions: integers 0 to 75), so it is printed unmultiplied. Only when that key is
    absent does the percent come from the token pair, and then only when both sides of it
    are positive numbers; anything else is a gap in the data and prints as one.
    """
    if key in doc:
        number = as_number(doc[key])
        if number is None or number < 0:
            return None
        return int(round(number))
    used = as_number(doc.get("contextTokensUsed"))
    window = as_number(doc.get("contextWindowTokens"))
    if used is None or window is None or used <= 0.0 or window <= 0.0:
        return None
    try:
        return int(round(100.0 * used / window))
    except (OverflowError, ValueError, ZeroDivisionError):
        return None


def as_str(doc: Dict[str, JsonValue], key: str) -> str:
    value = doc.get(key)
    return value if isinstance(value, str) else ""


def parse_time(raw: str) -> Optional[datetime]:
    """Parse an ISO-ish timestamp to an aware UTC datetime; None when it is unusable.

    The store writes `%Y-%m-%dT%H:%M:%S.%fZ`, and that trailing Z is trimmed first so the
    strptime list below does not need a %-z variant for the shape it always sees.
    """
    text = (raw or "").strip()
    if not text:
        return None
    if text.endswith(("Z", "z")):
        text = text[:-1]
    for fmt in TIME_FORMATS:
        try:
            return datetime.strptime(text, fmt).replace(tzinfo=timezone.utc)
        except ValueError:
            continue
    try:
        parsed = datetime.fromisoformat(text)
    except ValueError:
        return None
    return parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)


def age_text(when: Optional[datetime], now: datetime) -> str:
    """How long ago the session was last active, in the coarsest unit that fits."""
    if when is None:
        return "-"
    seconds = (now - when).total_seconds()
    if seconds < 0:
        seconds = 0.0
    if seconds < 3600:
        return "%dm" % int(seconds // 60)
    if seconds < 86400:
        return "%dh" % int(seconds // 3600)
    return "%dd" % int(seconds // 86400)


def clean_title(raw: str) -> str:
    """Make one title safe to put on one line: no control character, no more than 48.

    A title is model-written text, so it can carry a stray tab or newline that would split
    a row across two lines, and a long one would push the counters past the line cap.
    """
    text = "".join(" " if ord(ch) < 32 or ord(ch) == 127 else ch for ch in raw)
    collapsed = " ".join(text.split())
    if not collapsed:
        return "-"
    if len(collapsed) > TITLE_MAX:
        return collapsed[:TITLE_MAX] + ".."
    return collapsed


def sessions_dir(home: str, repo: str) -> str:
    """The store path for one repository: every slash in the cwd becomes %2F."""
    return os.path.join(home, SESSIONS_DIR_NAME, repo.replace("/", ESCAPED_SEP))


def is_worktree_root(candidate: str, repo_base: str) -> bool:
    """Does the worktree directory `candidate` belong to the repository `repo_base`?

    A worktree is filed under a directory named for the workspace that owns it, so the
    repository's name sits at the end of the segment -- alone, or behind a separator. A
    name merely glued onto a longer one is a different repository's worktree.
    """
    if candidate == repo_base:
        return True
    if not candidate.endswith(repo_base):
        return False
    return candidate[len(candidate) - len(repo_base) - 1] in "-_"


def worktree_child_stores(home: str, repo: str, main_store: str) -> List[str]:
    """Sibling store directories holding children that ran in a worktree of their own.

    A worktree-isolated child runs with its cwd under the profile's worktrees root rather
    than the repository's, so the store files its records under that escaped path and a
    sweep of the repository's own directory never meets it -- the fleet this stack tells a
    parent to build would be the fleet this instrument under-counts. The names come out of
    the listing and are never rebuilt by hand: the store's own spelling of an escaped path
    is the only spelling that matches, and a guessed one is how a sibling gets missed.

    `main_store` is excluded, because sweeping a worktree's own cwd must not read the same
    session directory twice and call the duplicate a wider wave.
    """
    root = os.path.join(home, SESSIONS_DIR_NAME)
    try:
        names = sorted(os.listdir(root))
    except OSError:
        return []
    base = os.path.basename(os.path.normpath(repo))
    if not base:
        return []
    stores: List[str] = []
    for name in names:
        candidate = os.path.join(root, name)
        if candidate == main_store:
            continue
        parts = name.split(ESCAPED_SEP)
        if WORKTREES_SEGMENT not in parts:
            continue
        at = len(parts) - 1 - parts[::-1].index(WORKTREES_SEGMENT)
        # .../<worktrees>/<worktree root>/<at least one segment of the child's cwd>
        if len(parts) < at + 2 or not is_worktree_root(parts[at + 1], base):
            continue
        stores.append(candidate)
    return stores


def store_label(store: str) -> str:
    """The name one store is known by: its own directory name.

    A skipped entry is reported by the first eight characters of its id, and every escaped
    path under /tmp shares its first eight, so the entry alone cannot say which of three
    declared stores it came from. The store's directory name is the escaped cwd, which
    does, and it stays short enough for the line cap a full path would break.
    """
    return os.path.basename(os.path.normpath(store))


def has_session_directory(store: str) -> bool:
    """Does the directory `store` hold at least one directory the sweep could read?

    The pair `collect` reads decides it: a non-hidden subdirectory carrying a
    `summary.json` or a `signals.json`. A directory with none of those never held a
    session, so calling it a store would let the sweep read an empty tree and report a
    widening that has no sessions behind it.
    """
    try:
        names = os.listdir(store)
    except OSError:
        return False
    for name in names:
        session = os.path.join(store, name)
        if name.startswith(".") or not os.path.isdir(session):
            continue
        if os.path.isfile(os.path.join(session, SUMMARY_NAME)):
            return True
        if os.path.isfile(os.path.join(session, SIGNALS_NAME)):
            return True
    return False


def resolve_declared_stores(
    home: str,
    repo: str,
    values: Sequence[str],
    report: Report,
) -> List[str]:
    """Turn each `--store` value into a session store, or refuse the run.

    `worktree_child_stores` finds children only under the profile's own worktrees root, so
    a fleet run in a scratch `git worktree add` somewhere else -- the contributor flow this
    repository documents files its worktrees under /tmp -- is filed where no segment rule
    can point, and the operator has to say where it is. A value is read the way the store
    spells a directory: an existing directory is itself, anything else is a name under
    `sessions/`, which is the spelling a bare escaped cwd already has.

    Every comparison is made on one normalized spelling of the path, so a trailing
    separator or a redundant segment names the store the operator meant: the repository's
    own directory is recognized -- and dropped -- under any spelling, and two spellings of
    one store collapse to one entry rather than billing the same sessions twice.

    Three refusals keep a declaration the sweep cannot fold in from narrowing the run: an
    empty value, which would otherwise name the whole `sessions/` root; a value that lands
    on no directory; and a directory that holds no session directory at all, which is any
    directory rather than a store. Each goes through `report.fail`, so the run exits 2 and
    prints no table. The flag exists because an invisible fleet under-prices the wave that
    ran, and a declared path quietly dropped reproduces that miss inside a run that printed
    no warning.
    """
    root = os.path.join(home, SESSIONS_DIR_NAME)
    own_store = os.path.abspath(os.path.normpath(sessions_dir(home, repo)))
    resolved: List[str] = []
    for value in values:
        if not value.strip():
            report.fail("--store %s names no session store under %s" % (value, root))
            continue
        given = os.path.normpath(value)
        candidate = os.path.abspath(
            given if os.path.isdir(given) else os.path.join(root, given))
        if not os.path.isdir(candidate):
            report.fail("--store %s names no session store under %s" % (value, root))
            continue
        # The repository's own store is already first in the sweep, and reading it twice
        # would bill its sessions to the operator for declaring it.
        if candidate == own_store or candidate in resolved:
            continue
        if not has_session_directory(candidate):
            report.fail("--store %s holds no session directory under %s"
                        % (value, candidate))
            continue
        resolved.append(candidate)
    return resolved


def row_for(
    sid: str,
    summary: Dict[str, JsonValue],
    signals: Dict[str, JsonValue],
    now: datetime,
) -> Row:
    """Fold the two documents into one row; the score is the ranking the skill reads."""
    toolfail = as_int(signals, "toolFailureCount")
    errors = as_int(signals, "errorCount")
    regen = as_int(signals, "regenerationCount")
    compaction = as_int(signals, "compactionCount")
    last_active = parse_time(as_str(summary, "last_active_at"))
    return Row(
        sid=sid[:8],
        title=clean_title(as_str(summary, "generated_title")),
        turns=as_int(signals, "turnCount") or as_int(summary, "num_messages"),
        tools=as_int(signals, "toolCallCount"),
        toolfail=toolfail,
        errors=errors,
        regen=regen,
        compaction=compaction,
        ctx_pct=as_pct(signals, "contextWindowUsage"),
        age=age_text(last_active, now),
        score=2 * toolfail + 2 * errors + regen + compaction,
        last_active=last_active,
    )


def sort_key(row: Row) -> Tuple[int, int, float, str]:
    """Score descending, then the more recent session first, then the id ascending.

    The recency leg carries a flag ahead of the timestamp so a session with no usable
    `last_active_at` sorts after every dated one at the same score, rather than colliding
    with the epoch and jumping to the top; the id leg then makes the order total.
    """
    if row.last_active is None:
        return (-row.score, 1, 0.0, row.sid)
    return (-row.score, 0, -row.last_active.timestamp(), row.sid)


def as_str_list(doc: Dict[str, JsonValue], key: str) -> List[str]:
    """Read one list of strings, dropping anything in it that is not a string.

    `toolsUsed` is the de-duplicated list of tool names one session called, and it is the
    only trace a fan-out leaves on disk: it says that a session dispatched, never how many
    children it dispatched. A store that wrote the field as a bare string is unreadable
    rather than hostile, so it reads as no list.
    """
    value = doc.get(key)
    if not isinstance(value, list):
        return []
    return [item for item in value if isinstance(item, str)]


def read_subagent_widths(path: str) -> Dict[str, int]:
    """The two `[subagents]` width keys the profile carries, first value per key.

    Parsed by hand the way scripts/subagent-check.sh reads the same block: this program
    ships stdlib only and the question is two numbers inside one table, not a document
    that needs a TOML library. A key spelled any way that is not a whole positive number
    -- quoted, empty, negative, or 0 -- never enters the result, because none of those is
    a width a spawn could queue behind.
    """
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as handle:
            lines = handle.readlines()
    except OSError:
        return {}
    widths: Dict[str, int] = {}
    in_table = False
    for line in lines:
        if SUBAGENT_TABLE_RE.match(line):
            in_table = True
        elif line.lstrip().startswith("["):
            in_table = False
        elif in_table:
            match = SUBAGENT_SLOT_LINE_RE.match(line)
            if match is None:
                continue
            key = match.group(1)
            value = int(match.group(2))
            if value > 0 and key not in widths:
                widths[key] = value
    return widths


def subagent_slots(config_path: str, fallbacks: Optional[List[str]] = None) -> int:
    """How many children one session may have in flight on this machine.

    A profile carrying both keys is answered the SMALLER, as `session_width` in
    scripts/subagent-check.sh and `resolve_session_slots` in ez-micro-plan.plan_check.py
    both do: a spawn queues behind the lower cap, so a peak priced against the first key
    the reader happened to meet would call a wave that fit one cap wide while the other sat
    at half of it. Where neither key reads, the shipped default stands, so the line always
    carries a denominator -- and a `fallbacks` list handed in is told whose figure that
    is, because a fallback a reader cannot trace to its owner reads as a measurement.
    """
    widths = read_subagent_widths(config_path)
    caps = [widths[key] for key in SUBAGENT_SLOT_KEYS if key in widths]
    if not caps:
        if fallbacks is not None:
            fallbacks.append(
                "no [subagents] width key at %s - the denominator is this file's own %d,"
                " the create-form default of grok_subagent_max_concurrent in %s, which"
                " bazelisk run //scripts:subagent-check prices"
                % (config_path, SLOTS_DEFAULT, SLOTS_OWNER)
            )
        return SLOTS_DEFAULT
    return min(caps)


def child_window(
    summary: Dict[str, JsonValue],
) -> Optional[Tuple[datetime, datetime]]:
    """The span one child session was live, or None when the store dates nothing.

    The store keeps one timestamp per session, so a child carrying only `last_active_at`
    is a window closed at both ends and overlaps another child only when the two were
    recorded in the same second -- which is what a wave dispatched in one breath looks
    like. A child with no usable timestamp is left out of the sweep rather than guessed a
    span, because an invented span would price the whole fan-out on one session's absence.
    """
    stamps: List[datetime] = []
    for key in (CREATED_KEY, ACTIVE_KEY):
        moment = parse_time(as_str(summary, key))
        if moment is not None:
            stamps.append(moment)
    if not stamps:
        return None
    return (min(stamps), max(stamps))


def peak_children(windows: Sequence[Tuple[datetime, datetime]]) -> int:
    """The most child sessions live at one instant, swept over their intervals.

    Ends are swept after starts at the same instant, so two children that merely touch at
    one timestamp count together: the store's timestamps are second-granular, and children
    that handed off exactly are not children that never met.
    """
    events: List[Tuple[datetime, int]] = []
    for start, end in windows:
        events.append((start, 1))
        events.append((end, -1))
    events.sort(key=lambda event: (event[0], -event[1]))
    live = 0
    peak = 0
    for _, delta in events:
        live += delta
        if live > peak:
            peak = live
    return peak


def fan_out_note(
    seen: int,
    spawned: int,
    lanes: Dict[str, int],
    peak: int,
    slots: int,
    widened: int = 0,
    spawner_outside: bool = False,
) -> str:
    """One `fan-out:` line: who dispatched, which lanes children rode, the widest instant.

    The mix is ranked busiest lane first, and its counts sum to the child sessions the
    sweep kept, so no separate child total is printed to disagree with it. A store of
    thousands of sessions can name a dozen aliases, so the mix is capped at LANE_MAX, and
    the cut says how many sessions the suppressed aliases carry -- whether the hidden lane
    matters is a question only that number answers. The peak is priced against the width
    this machine declared, so a run that filled every slot reads differently from one that
    never passed two. When the sweep folded in the children the store filed under their
    worktrees, the line says how many it gained, so a widened sweep is never mistaken for
    a store that always held that many. A zero that means "the session that dispatched is
    not one the sweep read" is said in its own clause rather than left beside a zero that
    means nobody dispatched: the store keeps no link from a child back to its spawner, so
    only the caller, which knows what else it read, can tell the two apart.
    """
    ranked = sorted(lanes.items(), key=lambda item: (-item[1], item[0]))
    shown = ["%s=%d" % (name, count) for name, count in ranked[:LANE_MAX]]
    if not shown:
        shown = ["none"]
    elif len(ranked) > LANE_MAX:
        hidden = sum(count for _, count in ranked[LANE_MAX:])
        shown.append("+%d more (%d sessions)" % (len(ranked) - LANE_MAX, hidden))
    line = (
        "fan-out: %d of %d sessions called %s; child sessions on lanes: %s; "
        "peak %d of %d slots"
        % (spawned, seen, SPAWN_TOOL, ", ".join(shown), peak, slots)
    )
    if widened:
        line += "; sweep widened with %d worktree child session%s" % (
            widened,
            "" if widened == 1 else "s",
        )
    if spawner_outside:
        # Tail-only, so the three figures the seeds quote stay byte-identical.
        line += ("; no spawner in this sweep - every session here is a recorded"
                 " child, so name the dispatching store with --store")
    return line


def collect(
    stores: Sequence[str],
    repo: str,
    since: Optional[timedelta],
    now: datetime,
    report: Report,
    slots: int,
    declared: Sequence[str] = (),
) -> List[Row]:
    """Read every session directory under each store; count each skip into the report.

    The stores arrive with the repository's own directory first, then the sibling
    directories the worktree-isolated children were filed under, then the ones the operator
    declared. Every one of them feeds the same ranking, the same lane mix and the same
    peak, and a session past the first store is what the note has to declare as the widened
    sweep. `declared` is the subset named by `--store`, which the sweep can read but could
    not have found on its own, so the line about it has to say what it added.
    """
    entries: List[Tuple[str, str]] = []
    for store in stores:
        try:
            names = sorted(os.listdir(store))
        except FileNotFoundError:
            continue
        except OSError as exc:
            report.fail("cannot read %s: %s" % (store, exc))
            return []
        entries.extend((store, name) for name in names)
    widened_stores = frozenset(stores[1:])
    declared_stores = frozenset(declared)

    rows: List[Row] = []
    met = 0
    judged = 0
    widened = 0
    declared_added = 0
    spawned = 0
    lanes: Dict[str, int] = {}
    windows: List[Tuple[datetime, datetime]] = []
    for store, name in entries:
        session = os.path.join(store, name)
        if not os.path.isdir(session) or name.startswith("."):
            continue
        met += 1
        try:
            summary = load_json_object(os.path.join(session, SUMMARY_NAME))
            signals = load_json_object(os.path.join(session, SIGNALS_NAME))
        except ReadError as exc:
            report.fail("%s could not be read: %s" % (name[:8], exc))
            continue
        if summary is None and signals is None:
            report.warn(
                "%s has no readable %s or %s, skipped (store %s)"
                % (name[:8], SUMMARY_NAME, SIGNALS_NAME, store_label(store))
            )
            continue
        if summary is None:
            report.warn(
                "%s has no readable %s, skipped (store %s)"
                % (name[:8], SUMMARY_NAME, store_label(store))
            )
            continue
        if signals is None:
            report.warn(
                "%s has no readable %s, skipped (store %s)"
                % (name[:8], SIGNALS_NAME, store_label(store))
            )
            continue
        row = row_for(name, summary, signals, now)
        # A session with no usable timestamp is kept: dropping it would hide the one row
        # that might name a stalled run.
        if (
            since is not None
            and row.last_active is not None
            and now - row.last_active > since
        ):
            continue
        rows.append(row)
        # The denominator is exactly the set the table and the summary line speak for: a
        # directory the sweep skipped, or a session past the window, is in neither.
        judged += 1
        if store in widened_stores:
            widened += 1
        if store in declared_stores:
            declared_added += 1
        if SPAWN_TOOL in as_str_list(signals, "toolsUsed"):
            spawned += 1
        if as_str(summary, "session_kind") in CHILD_KINDS:
            lane = (
                as_str(signals, "primaryModelId")
                or as_str(summary, "current_model_id")
                or "unknown"
            )
            lanes[lane] = lanes.get(lane, 0) + 1
            window = child_window(summary)
            if window is not None:
                windows.append(window)

    if met == 0:
        # An absent store and an empty one look the same here, so the line names the two
        # flags that composed the path: a `--home` that is the OS home rather than the Grok
        # profile aims the whole sweep at a directory that never held a session.
        report.note(
            "no sessions for %s; --home is the Grok profile home holding sessions/ "
            "(default ~/.grok), --repo is the checkout whose store that is" % repo
        )
    elif spawned or lanes:
        # No line at all when the store holds no fan-out evidence: a sweep of sessions
        # that never dispatched has nothing to claim, and silence is the claim.
        #
        # A zero is two different findings here, and the store cannot tell them apart: it
        # links a child to nothing (`session_kind` is the only lineage it keeps), so a
        # spawner filed in another store -- the shape of every worktree-isolated fleet --
        # is simply absent and counts as nobody having dispatched. When every session the
        # sweep judged is a recorded child, no candidate spawner was even read, and that
        # is what the clause says; it never claims a spawner it cannot reprint.
        report.note(
            fan_out_note(
                judged,
                spawned,
                lanes,
                peak_children(windows),
                slots,
                widened,
                spawner_outside=not spawned and sum(lanes.values()) == judged,
            )
        )
    if declared_added:
        # Only a line for a store that actually contributed: a declared directory that
        # held nothing is a mistake to be noticed, not a widening to be claimed.
        report.note(
            "sweep declared %d store%s adding %d session%s - the peak above folds them"
            % (
                len(declared_stores),
                "" if len(declared_stores) == 1 else "s",
                declared_added,
                "" if declared_added == 1 else "s",
            )
        )
    # Stable on purpose: the names arrive sorted, so a tie that reaches the id leg keeps
    # the sessions in that order rather than in whatever order the directory came back in.
    rows.sort(key=sort_key)
    return rows


def render_row(row: Row) -> str:
    """One table line: whitespace-separated columns, padded, never longer than the cap."""
    cells = [
        row.sid,
        row.title,
        str(row.turns),
        str(row.tools),
        str(row.toolfail),
        str(row.errors),
        str(row.regen),
        str(row.compaction),
        "-" if row.ctx_pct is None else "%d%%" % row.ctx_pct,
        row.age,
    ]
    line = " ".join(cell.ljust(width) for cell, width in zip(cells, WIDTHS)).rstrip()
    return line if len(line) <= LINE_MAX else line[: LINE_MAX - 3] + ".."


def json_row(row: Row) -> Dict[str, JsonValue]:
    """The same fields as the row, keyed by the column names, for a machine reader."""
    return {
        "sid": row.sid,
        "title": row.title,
        "turns": row.turns,
        "tools": row.tools,
        "toolfail": row.toolfail,
        "errors": row.errors,
        "regen": row.regen,
        "compaction": row.compaction,
        "ctx%": row.ctx_pct,
        "age": row.age,
    }


def run(
    home: str,
    repo: str,
    limit: int,
    since_days: int,
    as_json: bool,
    out: TextIO,
    err: TextIO,
    now: datetime,
    declared: Optional[Sequence[str]] = None,
) -> int:
    """Sweep one repository's store and print the table or the JSON lines.

    `declared` carries the `--store` values as given: stores outside the profile's
    worktrees root, which the sweep can only fold in once the operator points at them.
    """
    report = Report(out if not as_json else err)
    since = timedelta(days=since_days) if since_days >= 0 else None
    width_fallback: List[str] = []
    slots = subagent_slots(os.path.join(home, GROK_CONFIG_NAME), width_fallback)
    own_store = sessions_dir(home, repo)
    stores = [own_store] + worktree_child_stores(home, repo, own_store)
    failed_before_declared = report.failed
    declared_stores = (
        resolve_declared_stores(home, repo, declared, report) if declared else []
    )
    # A declared path the sweep cannot fold in fails the run without sweeping: a table
    # that priced the fleet by the sessions this flag failed to locate is the miss the flag
    # was added for, so it must cost the run rather than quietly narrow it.
    refused = report.failed > failed_before_declared
    rows = (
        []
        if refused
        else collect(
            stores + declared_stores, repo, since, now, report, slots, declared_stores
        )
    )
    # A denominator no profile declared is only worth tracing to its owner on a run that
    # prints one, so the fallback line follows the fan-out note whose figure it prices.
    printed_fan_out = any(line.startswith("note: fan-out:") for line in report.lines)
    if width_fallback and printed_fan_out:
        report.note(width_fallback[0])
    kept = rows[:limit]
    report.ok = len(kept)

    if as_json:
        for row in kept:
            out.write("%s\n" % json.dumps(json_row(row)))
    else:
        if rows:
            out.write("== session signals ==\n")
            for row in kept:
                out.write("%s\n" % render_row(row))
        if len(rows) > limit:
            report.note(
                "showing %d of %d sessions; raise --limit for the rest"
                % (limit, len(rows))
            )

    # Flushed first so that in --json mode a reader merging both streams still sees every
    # object before the prose and the summary.
    out.flush()
    report.emit()
    (err if as_json else out).write(
        "summary: %d ok, %d warnings, %d failed\n"
        % (report.ok, report.warnings, report.failed)
    )
    return 2 if refused else 0


def main(argv: Sequence[str]) -> int:
    parser = argparse.ArgumentParser(
        description="Rank this repository's sessions by the friction their signals "
        "already recorded."
    )
    parser.add_argument(
        "--home",
        default=None,
        help="profile home holding sessions/ (default $GROK_HOME, else ~/.grok)",
    )
    parser.add_argument(
        "--repo",
        default=None,
        help="repository whose sessions to read (default the cwd)",
    )
    parser.add_argument(
        "--limit",
        type=int,
        default=DEFAULT_LIMIT,
        help="rows to print, default %d" % DEFAULT_LIMIT,
    )
    parser.add_argument(
        "--since",
        type=int,
        default=DEFAULT_SINCE_DAYS,
        help="days of history to keep, default %d" % DEFAULT_SINCE_DAYS,
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="print one JSON object per session, with the summary on stderr",
    )
    parser.add_argument(
        "--store",
        action="append",
        default=None,
        help="fold one more session store into the sweep, named as a directory or as a "
        "name under sessions/, for children a scratch worktree filed out of reach",
    )
    args = parser.parse_args(list(argv))

    if args.limit < 1:
        parser.error("--limit must be at least 1")
    if args.since < 0:
        parser.error("--since must be 0 or more days")

    home_env = os.environ.get("GROK_HOME", "")
    home_raw = args.home if args.home else (home_env if home_env else "~/.grok")
    home = os.path.abspath(os.path.expanduser(home_raw))
    repo = os.path.abspath(os.path.expanduser(args.repo if args.repo else os.getcwd()))
    return run(
        home,
        repo,
        args.limit,
        args.since,
        args.json,
        sys.stdout,
        sys.stderr,
        datetime.now(timezone.utc),
        args.store,
    )


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
