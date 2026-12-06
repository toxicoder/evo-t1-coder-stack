#!/usr/bin/env python3
# managed-by: evo-t1-coder-stack
# managed-by: evo-t1-coder-stack -- stack-seeded helper, stdlib only. The marker is what lets
# `seed-dev-env` tell a stack copy from an operator's own and overwrite a drifted one.
# Canonical source: templates/common/reflect-and-evolve.session_signals.py in evo-t1-coder-stack;
# change the seed there and re-materialize, never this copy. Ships with the /reflect-and-evolve
# skill at ~/.agents/skills/reflect-and-evolve/scripts/session_signals.py.
"""Rank the recent sessions of one repository by the friction they already recorded.

The retrospective this feeds asks where the last two weeks actually hurt, and the answer is in
the session store as counters: each session directory carries a `summary.json` (title, last
activity) and a sibling `signals.json` (the model lane, the tool names, and the turn, tool-call,
tool-failure, error, regeneration and compaction counts, plus context window usage).

Reading only those two files is also the safety boundary. The directory holds
`chat_history.jsonl`, `prompt_history.jsonl` and `events.jsonl` too -- prompts, tool output and
diffs -- and this program never opens them: no message body, prompt, diff, credential or file
contents reach a stream, only counters, a truncated title, the model lane and the sorted tool
names, the last two so the skill's ranking step (failures concentrated in one tool name or lane)
needs no hand-read `signals.json`. Each row also carries `subagents` -- a flag saying whether
any of its tool names denotes spawning a subagent, never how wide its wave was -- and the run
closes with one `note:` line giving the fan-out count and the lane mix among the rows that
spawned, which is the fleet-usage question the retrospective asks. Ahead of that line the run
states that the per-call spawn detail stays unmeasured: the two files this sweep opens record the
tool set de-duplicated and hold no per-call record, so a call count or a per-type count here
would be invented rather than read. What the same two files do answer goes on one line beside it,
ahead of the fan-out: a child session's own `summary.json` names the definition it was spawned as,
so the run counts the subagent-kind rows by that name and prints how many named one and how many
named none, naming no value, and says plainly that a child the CLI stored under a worktree key sits
outside a per-repo sweep. Every run also names the store
directory it swept, resolved and on the same stream as its prose, so a reader can tell whose
sessions the table is before it ranks them. A run whose own file sits in one of the two seeded skill
homes warns beside it, because the seed lays a copy there only when absent and an old copy otherwise
answers with the rules of the boot that wrote it, under the same closing summary the tracked source
prints. Every label goes through a sanitizer and every
reported path through the reversible one, so both streams stay control-free and ASCII, and no
table line passes 120 characters.

Usage:
    session_signals.py [--home DIR] [--repo PATH] [--limit N] [--since DAYS]
                       [--store DIR] [--json]

Exit codes: 0 a run that read the store clean (or found no store), 1 a run that reported a
refused row, 2 usage error.
"""

import argparse
import errno
import json
import os
import re
import stat
import sys
from datetime import datetime, timedelta, timezone
from typing import Dict, List, NamedTuple, Optional, Sequence, TextIO, Tuple, Union

DEFAULT_LIMIT = 20
DEFAULT_SINCE_DAYS = 90
# The widest --since the sweep can build: timedelta(days=) takes a magnitude up to 999999999 and
# raises OverflowError past it (an int too wide for C overflows it even earlier), so main()
# refuses at that bound, where a value out of range is a usage error rather than a traceback.
MAX_SINCE_DAYS = 999999999
TITLE_MAX = 48
LINE_MAX = 120
# Caps on the two attribution fields, both model-written store text screened before print: a
# tool name is a short identifier but the field is model-authored, and the tool set is a list a
# broken session could inflate, so each is length- and count-bound to keep one JSON row bounded.
TOOL_MAX = 40
TOOLSET_MAX = 32
MODEL_MAX = 40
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

# One session document is a few hundred bytes, so anything past this is a planted file rather
# than a session: the read is bounded by the cap and a larger file is reported the way an
# unreadable one already is.
MAX_SIGNAL_BYTES = 33554432
# Individually-printed warning and failure lines per run. A store of 20,000 half-empty sessions
# used to write 20,000 lines at --limit 1; past this each kind folds into one note and every one
# of them still counts toward the summary.
MAX_PRINTED_LINES = 20
# Lanes the fan-out note names before the rest fold into one count. The five busiest carry the
# finding, and a store spanning every lane ever configured must not put its whole roster on the
# stream -- the same folding discipline as the cap above, applied to one line's worth of items.
MAX_PRINTED_LANES = 5
# The one tool name that means a session fanned out at all. Decided on the tool roster, not on
# a guess at a naming convention: other shipped tool names hold the word "subagent" --
# get_command_or_subagent_output, kill_command_or_subagent and send_subagent_message are the
# ones this store shows -- and none of them spawns anything, so matching the word alone would
# count a session that merely polled a child as a fan-out. The spawn verb itself is the test,
# and it has to stand whole: a bare substring match also counted no_spawn_subagent_helper, a
# name that only holds the verb inside a longer word and spawns nothing. The verb arrives
# qualified as often as bare, so the namespace separator splits the name first and every segment
# is then tested whole, which is what keeps mcp__<server>__spawn_subagent and
# server:spawn_subagent counting. No other name is admitted without the roster behind it. No
# session count belongs in this comment: the store grows under any number copied out of it, and
# the `note: fan-out:` line is the record of what the store said when you asked.
# The separator a qualified tool name is split on before the whole-segment test. `_` is both
# this separator and a character of the verb itself, so the split has to come first: testing the
# verb against word edges alone would refuse the very namespaced form this match exists for.
SPAWN_NAMESPACE_SEP = "__"
# One whole-segment occurrence of the verb. `_` stays a word character, so it cannot glue an
# extra syllable onto the verb the way no_spawn_subagent_helper does.
SPAWN_SEGMENT = re.compile(r"(?<!\w)%s(?!\w)" % re.escape(SPAWN_TOOL))
# The per-call half of that question -- how many spawn_subagent calls a session made, how many of
# them carried a subagent type, and the count per type -- is stated as unmeasured rather than
# printed as a number. The store cannot answer it from what this sweep opens: `toolsUsed` arrives
# de-duplicated, so the one spawn and the ten-spawn wave carry the same set, and neither of the two
# files this program reads holds a per-call record. Reaching past them would mean opening a file
# this program is not the sanctioned reader of, and printing a zero where no measurement ran is how
# "this machine never fans out" gets read out of a store that was never asked.
SPAWN_CALLS_NOTE = (
    "spawn calls: not measured; %s and %s record the tool set de-duplicated and hold no"
    " per-call record, so how many spawn_subagent calls a session made, how many named a type,"
    " and the count per type stay unknown; subagents on a row is a flag, not a width"
    % (SUMMARY_NAME, SIGNALS_NAME)
)
# The per-call question the store cannot answer has a sibling it can: the child's own side of the
# same two files. A spawned session writes its `summary.json` too, and that document names what it
# was spawned as, so the named-versus-unnamed ratio -- the fleet-usage question the retrospective
# keeps asking -- is read off files this sweep already opens, with no per-call record needed and
# nothing from the transcript touched.
# `session_kind` values that denote a spawned session: measured on the live store these are the two
# a spawn leaves behind, where a parent session carries no `session_kind` at all and `headless` is
# a run of its own rather than somebody's child. The prefix is the test rather than one literal so
# the resumed half counts with the fresh one.
SUBAGENT_KIND_PREFIX = "subagent"
# The name the store writes for a child whose spawn named no type. Measured across the live store
# it is by far the commonest agent_name, which is exactly the ratio the roll-up below exists to
# show, so it is not a value a reader is shown -- it is the one value the count folds away.
UNNAMED_AGENT = "general-purpose"
# The last segment of a store key the CLI gives a child whose cwd was its own worktree: measured
# on the live store, `...%2Fsubagent-<uuid>`. A per-repo sweep opens one key and no other, so a
# child stored under such a key is never in its population, and the roll-up says so rather than
# letting its denominator read as the whole fleet.
SUBAGENT_STORE_SEP = "%2F"
SUBAGENT_STORE_PREFIX = "subagent-"

# The two skill homes the seed lays this helper into, each written only when absent, so the copy a
# workspace booted with never updates itself: it keeps answering with whatever rules the boot that
# wrote it shipped, under the same closing `summary:` the tracked source prints. Which file is
# running is therefore the thing the run can check for that, and no remembered size or session
# count belongs here either -- SPAWN_TOOL's note says why.
SEEDED_SKILL_SUBDIRS = ((".agents", "skills"), (".coder", "skills"))
# The tracked source, spelled the way the two runbooks spell the command they hand the reader:
# relative to an evo-t1-coder-stack checkout, which is where that command gets typed.
TRACKED_SOURCE = "templates/common/reflect-and-evolve.session_signals.py"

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
    """One session file could not be read at all: a failure, not a warning."""


class Row(NamedTuple):
    """One session as the table and the `--json` object both spell it."""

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
    # Attribution, printed by --json only: the model lane and the sorted, de-duplicated tool
    # set. The plain table leaves both out, so its pinned column layout and 120-character cap are
    # untouched; --json is where failures get concentrated on one tool name or one lane.
    model: str = ""
    toolset: Tuple[str, ...] = ()
    # Whether the session fanned out at all: 1 when any name in the session's whole tool set
    # denotes spawning a subagent, 0 when it ran alone. A flag rather than a width, so it agrees
    # with the fan-out note, which counts sessions and cannot count more than one per row.
    # Derived, carried rather than recomputed, and counted off the uncapped set rather than the
    # printed one. Printed by --json only -- the table's pinned columns are untouched.
    subagents: int = 0
    # The other side of that flag: 1 when this session IS somebody's spawned child rather than the
    # parent that spawned it, read off its own `session_kind`. Both directions ride one row of a
    # store that mixes parents and children, so the two are counted apart. Carried for the roll-up
    # and printed by neither stream: a key here would sit empty on every parent row, which is the
    # always-null --json key the note above says the run will not print.
    child: int = 0
    # The definition this child says it rode, sanitized and capped like every other store label,
    # "" when the store named none. Never printed and never keyed into --json: the roll-up counts
    # these and puts no role name on a stream, which is what keeps a run that read no transcript
    # indistinguishable, on both streams, from one that could not.
    child_name: str = ""


class Report:
    """Collect the prose lines of one run so the summary can stay the last line.

    Rows print as they render and these lines wait, so a reader meets the ranked rows
    first. In `--json` mode the report moves to stderr, keeping stdout machine-readable.
    """

    def __init__(self, stream: TextIO) -> None:
        self.stream = stream
        # One line plus the flag saying whether its caller screened it already: a value a
        # sanitizer folded has to reach the stream as it arrived, or the reader's unescape
        # returns the wrong text.
        self.lines: List[Tuple[str, bool]] = []
        self.ok = 0
        self.warnings = 0
        self.failed = 0
        # Lines about the run itself, counted apart from the two above: the summary divides those
        # by the session directories the sweep considered, and a line the store owes nothing to
        # must not be billed to a population that never counted it. See the closing line in `run`.
        self.run_warnings = 0
        self.run_failed = 0
        # Printed and folded totals per kind, kept apart from the two counters the summary
        # reports, so folding a flood never costs the run a counted warning or failure.
        self.warn_shown = 0
        self.warn_folded = 0
        self.fail_shown = 0
        self.fail_folded = 0

    def warn(self, line: str) -> None:
        self.warnings += 1
        if self.warn_shown < MAX_PRINTED_LINES:
            self.warn_shown += 1
            self.lines.append(("warning: %s" % line, False))
        else:
            self.warn_folded += 1

    def warn_run(self, line: str) -> None:
        """Append a warning about the run itself: unfolded, and counted apart from the store.

        `MAX_PRINTED_LINES` bounds the per-session lines, of which a broken store can produce
        twenty thousand. A line about the run itself is not one of those, and a reader who meets
        it only on a quiet store meets it never. It is counted apart, too: `warnings` is divided
        by the session directories this sweep considered, and no directory produced this line, so
        billing it there made a run report an outcome the stated population could not hold.
        """
        self.run_warnings += 1
        self.lines.append(("warning: %s" % line, False))

    def fail(self, line: str) -> None:
        self.failed += 1
        if self.fail_shown < MAX_PRINTED_LINES:
            self.fail_shown += 1
            self.lines.append(("error: %s" % line, False))
        else:
            self.fail_folded += 1

    def fail_run(self, line: str) -> None:
        """Append an error about the run itself: unfolded, and counted apart from the store.

        The store-level refusals name a store this run never opened -- a linked one, an unreadable
        one -- so no session directory sits behind them and they stay out of `failed`, which the
        summary divides by the directories it did consider. Such a run is still a failed run: see
        the status `run` returns.
        """
        self.run_failed += 1
        self.lines.append(("error: %s" % line, False))

    def note(self, line: str) -> None:
        self.lines.append(("note: %s" % line, False))

    def note_screened(self, line: str) -> None:
        """Append a note whose text a sanitizer already folded.

        screen over a value that is already folded escapes its own escapes, so a line built
        out of `clean_label` output -- the fan-out note's lane labels -- goes out as it
        arrived, and prints the same bytes the `--json` row of the same run prints for the
        same lane.
        """
        self.lines.append(("note: %s" % line, True))

    def emit(self) -> None:
        lines = list(self.lines)
        if self.warn_folded:
            lines.append(("note: %d more warnings folded" % self.warn_folded, False))
        if self.fail_folded:
            lines.append(("note: %d more errors folded" % self.fail_folded, False))
        for line, screened in lines:
            self.stream.write("%s\n" % (line if screened else screen(line)))


def load_json_object(path: str) -> Optional[Dict[str, JsonValue]]:
    """Return the object at path, or None when it is absent or is not a JSON object.

    A session interrupted mid-write leaves a truncated file behind as often as a corrupt one,
    so unparsable JSON is a warning about that session, not a failed run.
    """
    # The type check and the open are one step, not a stat then an open. The store rides a
    # per-owner volume that every one of that owner's workspaces mounts, so a sibling can plant a
    # link where a summary.json belongs, and a stat-then-open lets that link name some other file
    # on the box between the two calls. O_NOFOLLOW makes the link fail at the open and O_NONBLOCK
    # stops a device node from blocking there, so the type fstat reports below is the type of the
    # descriptor this call opened, and only a regular session-sized file is read.
    flags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
    try:
        fd = os.open(path, flags)
    except FileNotFoundError:
        # Not the link case on a kernel that honours O_NOFOLLOW: measured here, the open answers
        # ELOOP for every link a sibling can plant, dangling or chained or a self-loop or one
        # pointing at a directory or out of the store, and every one of those is named by the
        # branch below. This branch is reached by an absent file, by a path whose intermediate
        # directory is itself a dangling link (ENOENT, and islink is false for it), and by a
        # platform without the flag, which O_NOFOLLOW above is getattr'd off of -- there the open
        # follows the link and only the vanished target answers ENOENT, so islink still has to
        # name the planted link ahead of the "absent" answer below, or a planted one reads
        # exactly like a session that never wrote the file.
        if os.path.islink(path):
            raise ReadError("%s is a symlink" % os.path.basename(path))
        return None
    except OSError as exc:
        # O_NOFOLLOW answers a link with ELOOP, and a link a sibling workspace planted in this
        # shared store is the case worth naming, so it says "symlink" rather than the kernel's
        # own "too many levels of symbolic links". islink is the fallback for an open() that
        # reached the target and found a link underneath a dangling intermediate path.
        if exc.errno == getattr(errno, "ELOOP", -1) or os.path.islink(path):
            raise ReadError("%s is a symlink" % os.path.basename(path))
        raise ReadError(str(exc))
    handle = None
    try:
        # fstat the descriptor this call opened, before os.fdopen rather than the handle after
        # it: fdopen raises EISDIR on a directory standing where a session file belongs, and it
        # raises with exc.filename set to the descriptor number, so the reader would meet the
        # bare fd where the wording below names the file. The finally still closes fd either way.
        info = os.fstat(fd)
        # One reached through a symlink included, anything that is not a regular file is refused
        # the way an unreadable file already is: open() on a FIFO or a device node named
        # signals.json blocks forever and takes the whole sweep down with it. A hardlink to a
        # file outside the store passes this test and is read: no syscall here tells it apart
        # from an ordinary file, and an operator has nothing to repair.
        if not stat.S_ISREG(info.st_mode):
            raise ReadError("%s is not a regular file" % os.path.basename(path))
        handle = os.fdopen(fd, "rb")
        # st_size names the size in the message; the bounded read is the real bound, so a file
        # lying about its length still costs MAX_SIGNAL_BYTES and nothing more.
        if info.st_size > MAX_SIGNAL_BYTES:
            raise ReadError(
                "%s is %d bytes, over the %d byte read cap"
                % (os.path.basename(path), info.st_size, MAX_SIGNAL_BYTES)
            )
        raw = handle.read(MAX_SIGNAL_BYTES + 1)
        # A special or networked file can lie about st_size, so the read itself is the bound and
        # one byte over it is refused the same way, rather than handed to the decoder truncated.
        if len(raw) > MAX_SIGNAL_BYTES:
            raise ReadError(
                "%s is at least %d bytes, over the %d byte read cap"
                % (os.path.basename(path), len(raw), MAX_SIGNAL_BYTES)
            )
    except OSError as exc:
        raise ReadError(str(exc))
    finally:
        if handle is None:
            os.close(fd)
        else:
            handle.close()
    try:
        parsed = json.loads(raw.decode("utf-8", "replace"))
    except (ValueError, RecursionError):
        # A deeply nested document overflows the decoder itself, and an uncaught one here
        # would end the sweep with a traceback and no summary line.
        return None
    if not isinstance(parsed, dict):
        return None
    return parsed


def as_int(doc: Dict[str, JsonValue], key: str) -> int:
    """Read one counter, defaulting anything that is not a plain number to zero, so a session
    missing a field still prints a row.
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

    The parser answers `NaN`, `Infinity` and `-Infinity` with floats that make `round()` raise
    ValueError and `int()` raise OverflowError, and an integer literal can be wider than a float,
    so every number feeding the percent column is screened here first.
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

    The store writes `contextWindowUsage` as a percent, so it prints unmultiplied. No count of
    the live store belongs in that sentence, for the reason SPAWN_TOOL's note gives: the store
    grows under any number copied out of it, and what one run's directories held says nothing
    about the next. Only when that key is absent does the percent come from the token pair, and
    then only when both sides are positive; anything else is a gap and prints as one.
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


def to_ascii(text: str) -> str:
    """Fold everything outside printable ASCII into its escape form.

    Store text and the operator's own argv both reach the streams, so any printed string can
    carry the U+0085 and U+2028 separators a reader may treat as a line break. The table prints
    these strings as they are, so the fold is what keeps that stream ASCII; --json leans on
    json.dumps.

    A backslash is doubled first, which is what makes the fold reversible: unicode_escape (or
    printf %b) on the printed value returns the stored text, with a stored "\x41" staying two
    literal characters rather than becoming an A.
    """
    return (
        text.replace("\\", "\\\\").encode("ascii", "backslashreplace").decode("ascii")
    )


def blank_controls(text: str) -> str:
    """Turn every control character and DEL into a space.

    A space rather than deletion, so a stored value or an argv path cannot splice a table row or
    inject an extra report line, and cannot glue two tokens together where the control byte was.
    """
    return "".join(" " if ord(ch) < 32 or ord(ch) == 127 else ch for ch in text)


def screen_path(raw: str) -> str:
    """Fold one path for print, control bytes included, so the name survives the fold.

    Neither existing fold answers this one: to_ascii leaves a control byte alone because a
    newline is ASCII, and blank_controls keeps the line whole but replaces the byte with a
    space, which prints a directory that does not exist and cannot be recovered. A path is the
    one value the reader is told to go and look at, so it goes out in the reversible escape
    form -- unicode_escape's own inverse, or printf %b, returns the name the store holds -- and
    leaves the stream as printable ASCII with no control character in it, the same guarantee
    screen gives every label.
    """
    return raw.encode("unicode_escape", "backslashreplace").decode("ascii")


def screen(text: str) -> str:
    """Make one raw string safe to write as one line: no control character, ASCII only.

    This is the guard for text that never went through a label sanitizer -- the report prose and
    the operator's own --repo and --home values. A value a sanitizer already folded goes through
    screen_row, because folding it again would escape its own escapes.
    """
    return to_ascii(blank_controls(text))


def screen_row(text: str) -> str:
    """Guard one rendered table row: no control character, ASCII only.

    Each cell folded by its own sanitizer before the join, so folding here again would print
    "\\x41" as "\\\\x41" and the reader's unescape would return the wrong text. The fold runs only on
    text still carrying a character outside printable ASCII, the one thing the table may never
    print.
    """
    blanked = blank_controls(text)
    if all(32 <= ord(ch) < 127 for ch in blanked):
        return blanked
    return to_ascii(blanked)


def cap_ascii(raw: str, cap: int) -> str:
    """The longest prefix of raw whose folded form fits cap characters, folded.

    The cut is taken on the unfolded text and the fit measured after the fold, so a cap landing
    inside a character never leaves half an escape sequence behind: a folded label is always whole
    escapes, which is what lets a reader unescape it without a partial sequence raising. Trimming
    whole characters from the tail can cost ten for one astral character, the price of a cap that
    counts terminal bytes.
    """
    cut = raw[:cap]
    while cut and len(to_ascii(cut)) > cap:
        cut = cut[:-1]
    return to_ascii(cut)


# The four tokens this program writes at the head of its own lines. Rows and report prose share
# one stream, and the first column of a row is the head of a store directory name, so a directory
# named `error: x` printed a row that a reader counting '^error:' -- the count that checks the
# closing summary -- took for a report line. `summary:` belongs beside the three the Report writes
# itself: the run closes with that line on the very stream the table prints on, so a directory
# named `summary: forged` left the count disagreeing with the one summary the program wrote, and
# the fold is case-folded so `SUMMARY: forged` cannot print verbatim either. Such a name loses
# its colon to a dot: the column stays eight characters wide, the name stays readable, and the
# row cannot be a report line.
REPORT_PREFIXES = ("error:", "warning:", "note:", "summary:")


def short_id(raw: str) -> str:
    """The first eight characters of a session directory name, screened like every other label.

    The CLI writes this name as a UUID, so it is normally a no-op; it is screened because it is
    store text reaching both streams and one sanitizer is the contract. A name that folds to
    nothing prints the title column's dash, so the row keeps a referenceable first cell, and a
    name opening with one of REPORT_PREFIXES has that colon folded so no row reads as prose.
    """
    label = clean_label(raw, 8)
    for prefix in REPORT_PREFIXES:
        if label[: len(prefix)].lower() == prefix:
            label = "%s.%s" % (label[: len(prefix) - 1], label[len(prefix) :])
            break
    return label or "-"


def collapse_name(raw: str) -> str:
    """One stored identifier with its control characters blanked and its runs of space folded."""
    return " ".join(blank_controls(raw).split())


def clean_label(raw: str, cap: int) -> str:
    """Make one short store label (a model id or a tool name) safe to put on one JSON line.

    Both are model-written store text, so either can carry a control character or run long;
    neither is a transcript, and both are screened the way the title is.
    """
    return cap_ascii(collapse_name(raw), cap)


def as_model(doc: Dict[str, JsonValue], key: str = "primaryModelId") -> str:
    """The session's primary model lane, capped, or empty when the store omits it."""
    raw = doc.get(key)
    return clean_label(raw, MODEL_MAX) if isinstance(raw, str) else ""


def as_agent_name(doc: Dict[str, JsonValue], key: str = "agent_name") -> str:
    """The definition one child's own summary names, capped, or empty when it names none.

    Same shape as `as_model` and the same bound: a definition name is a short store-written
    identifier beside the lane identifier in the same document, and the roll-up counts these
    rather than printing them, so the cap only bounds what a planted value can reach.
    """
    raw = doc.get(key)
    return clean_label(raw, MODEL_MAX) if isinstance(raw, str) else ""


def is_child_kind(doc: Dict[str, JsonValue], key: str = "session_kind") -> bool:
    """Whether one summary says its session is a spawned child; see SUBAGENT_KIND_PREFIX.

    Read off the document rather than off `child_name`: a parent session carries `agent_name` too
    -- a planning session names itself here -- so the kind is what admits a row to the roll-up and
    the name only says which definition it rode.
    """
    return as_str(doc, key).startswith(SUBAGENT_KIND_PREFIX)


def stored_tool_names(
    doc: Dict[str, JsonValue], key: str = "toolsUsed"
) -> Tuple[str, ...]:
    """The session's tool names as the store wrote them: de-duplicated, sorted, uncapped.

    `tool_names` cuts every name at TOOL_MAX to print it, and a namespaced name long enough to
    lose its tail to that cut -- `mcp__<server>__spawn_subagent` -- stops holding the verb it
    still carries, so anything that reads a tool name for what it denotes rather than for what
    it prints reads this instead. A non-list and a non-string element are dropped the same way.
    """
    raw = doc.get(key)
    if not isinstance(raw, list):
        return ()
    seen = set()
    for item in raw:
        if not isinstance(item, str):
            continue
        collapsed = collapse_name(item)
        if collapsed:
            seen.add(collapsed)
    return tuple(sorted(seen))


def tool_names(doc: Dict[str, JsonValue], key: str = "toolsUsed") -> Tuple[str, ...]:
    """The session's tool names, de-duplicated and sorted for a stable order, as they print.

    A list of identifiers, not message bodies, so surfacing it crosses no transcript boundary;
    it is what makes the checklist's "failures concentrated in one tool name" step answerable from
    `--json`. A non-list, a non-string element or an empty name is dropped. Each name here is cut
    to TOOL_MAX for print; `stored_tool_names` is the uncapped form, and `as_toolset` is the view
    cut again to TOOLSET_MAX names.
    """
    raw = doc.get(key)
    if not isinstance(raw, list):
        return ()
    seen = set()
    for item in raw:
        if not isinstance(item, str):
            continue
        cleaned = clean_label(item, TOOL_MAX)
        if cleaned:
            seen.add(cleaned)
    return tuple(sorted(seen))


def as_toolset(doc: Dict[str, JsonValue], key: str = "toolsUsed") -> Tuple[str, ...]:
    """The tool set as one row prints it: `tool_names` cut to TOOLSET_MAX.

    The cut bounds one JSON row against a tool set a broken session could inflate; it is a print
    bound and nothing more, so a name the cut drops stays counted where counting is the point.
    """
    return tool_names(doc, key)[:TOOLSET_MAX]


def is_spawn_tool(name: str) -> bool:
    """Whether one tool name denotes spawning a subagent; see SPAWN_TOOL for how that was decided.

    The verb must stand whole inside a namespace segment: `spawn_subagent`,
    `mcp__<server>__spawn_subagent` and `server:spawn_subagent` each spawned, while
    `no_spawn_subagent_helper` -- the verb buried inside one longer word -- did not, which is a
    name a bare substring test used to count as a fan-out.
    """
    return any(
        SPAWN_SEGMENT.search(segment)
        for segment in name.lower().split(SPAWN_NAMESPACE_SEP)
    )


def spawn_count(toolset: Sequence[str]) -> int:
    """Whether one tool set holds a spawn tool at all: 1, or 0 when the session ran alone.

    A flag and never a width. The set arrives already de-duplicated by `stored_tool_names`, and
    two names that both denote the verb -- the bare one and a namespaced one -- are still the one
    session that fanned out, which is the number the fan-out note counts a row into. Read off the
    stored names on purpose: the verb is a whole-segment test on the uncut name, and a spawn tool
    sorting past the `TOOLSET_MAX` cut is still a session that fanned out. Reading either answer
    back off the printed row would under-state the fan-out this exists to measure.
    """
    return 1 if any(is_spawn_tool(name) for name in toolset) else 0


def fanout_note(fanout: Sequence["Row"], swept: int) -> str:
    """The one closing line: how much of the sweep fanned out, and which lanes rode it.

    `fanout` is the rows that spawned and `swept` the rows the window kept, so the sentence reads
    "N of M sessions read". The denominator names the population this line measured and is spelled
    that way on purpose: it is every session the store yielded to the window, not the rows the
    table printed, which --limit cuts, and a reader who took M for the row count would divide the
    fan-out by the wrong number. "sessions read" is that window and nothing else in this program's
    output: the closing summary counts every directory the sweep considered and says so as "session
    directories considered store-wide", so the two denominators never share a phrase. The lane mix
    counts only the fan-out rows, highest first, with
    the lane name as the tie-break so two stores of the same counts print the same line. Every
    lane label is a folded `clean_label` output (control-free ASCII, capped) and nothing else here
    is store text, so the caller emits the line through `Report.note_screened`: screen over a
    label that is already folded escapes its own escapes, and the lane would stop matching the
    `model` value that session's `--json` row prints. Only sanitized labels may reach here.
    """
    if not fanout:
        return "fan-out: 0 of %d sessions read spawned a subagent" % swept
    lanes: Dict[str, int] = {}
    for row in fanout:
        lane = row.model or "no lane"
        lanes[lane] = lanes.get(lane, 0) + 1
    ranked = sorted(lanes.items(), key=lambda item: (-item[1], item[0]))
    named = ", ".join(
        "%s x%d" % (lane, count) for lane, count in ranked[:MAX_PRINTED_LANES]
    )
    parts = [
        "fan-out: %d of %d sessions read spawned a subagent" % (len(fanout), swept),
        "lanes: %s" % named,
    ]
    folded = len(ranked) - MAX_PRINTED_LANES
    if folded > 0:
        parts.append("%d more %s folded" % (folded, "lane" if folded == 1 else "lanes"))
    return "; ".join(parts)


def child_type_note(children: Sequence["Row"], per_repo_store: bool) -> str:
    """The roll-up these two files do answer: how many children named a type, and what was unseen.

    `children` is the rows whose own `summary.json` says they are a spawned session, so the
    sentence reads "N named a type, M named none (of K subagent sessions read)". The denominator
    names the population this line counted and is spelled like `fanout_note`'s for the reason that
    note gives its own: it is every child the window kept, not the `--limit` slice the table
    printed, and a reader who divided by the row count would divide by the wrong number. The
    closing summary's wider population is spelled apart from this one for the same reason.
    "Named a type" is a child the store names a definition for other than the one it writes when
    the spawn named nothing, so both halves are counted and no value of `child_name` reaches the
    line -- counts only. The zero case prints zeros rather than going silent, so a store holding no
    child reads as a measurement that found none. The tail states the population's edge: a child
    the CLI stored under its own worktree key lives in a directory a per-repo sweep never opens, so
    the ratio is of the children this store holds, never of every child this repository spawned.
    """
    named = sum(
        1 for row in children if row.child_name and row.child_name != UNNAMED_AGENT
    )
    parts = [
        "child types: %d named a type, %d named none (of %d subagent sessions read)"
        % (named, len(children) - named, len(children))
    ]
    if per_repo_store:
        parts.append(
            "children in a worktree-keyed store (...%2Fsubagent-<uuid>) sit outside this sweep"
        )
    return "; ".join(parts)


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
    """Make one title safe to put on one line: printable ASCII only, no more than 48.

    A title is model-written text, so it can carry a stray tab or newline that would split
    a row across two lines, an accent or a CJK run that would leave the ASCII contract and
    misalign the fixed columns, and a long one would push the counters past the line cap.
    """
    collapsed = " ".join(blank_controls(raw).split())
    if not collapsed:
        return "-"
    folded = to_ascii(collapsed)
    if len(folded) <= TITLE_MAX:
        return folded
    return cap_ascii(collapsed, TITLE_MAX) + ".."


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


def first_linked_component(path: str) -> Optional[str]:
    """The shallowest component of path that is a symlink, or None when no component is one.

    The store guard cannot stop at the last element. `sessions` and the store key are both written
    under a home this program was handed, and both ride the per-owner volume every one of this
    owner's workspaces mounts, so a sibling that cannot touch the checkout can still point
    `<home>/sessions` at its own tree: lstat'ing only the leaf walked straight through that link,
    ranked another tree's sessions as this repository's, and closed at exit 0 while the store note
    named the link rather than the directory opened. So every component is lstat'd from the
    shallowest down and the first link is named, because the operator has one component to repair.
    `--home` arrives realpath'd, so the components above the store key are resolved already and
    only what this program was handed can answer here. An absent component is not a link: it
    answers None and the store read below reports it the way it reports a store never written.
    """
    head = os.sep if os.path.isabs(path) else ""
    for part in path.split(os.sep):
        if not part:
            continue
        head = os.path.join(head, part)
        try:
            info = os.lstat(head)
        except OSError:
            return None
        if stat.S_ISLNK(info.st_mode):
            return head
    return None


def is_worktree_child_store(store: str) -> bool:
    """Whether the key this run swept is one the CLI gives a child its own worktree.

    Such a child is stored under its cwd, which ends `subagent-<uuid>` rather than a repository
    path, so it lands in a directory this sweep never opens. A run pointed at one such key by hand
    is the case that does not need saying: there the children are the population, not the gap. The
    key is one path component -- `sessions_dir` folded every slash -- so its last %2F-separated
    segment is the last path element of the cwd the CLI keyed it by.
    """
    tail = os.path.basename(store).rsplit(SUBAGENT_STORE_SEP, 1)[-1]
    return tail.startswith(SUBAGENT_STORE_PREFIX)


def seeded_copy_warning(this_file: str) -> Optional[str]:
    """The warning for a run whose own file sits in a seeded skill home, or None.

    Both homes under `SEEDED_SKILL_SUBDIRS` hold a copy the seed writes only when absent, so the
    one a workspace booted with keeps whatever rules that boot shipped and prints its own
    confident `summary:` while knowing nothing of the notes the tracked source has grown since.
    Nothing in the store tells those two apart, so the question goes to the file that is actually
    executing: `this_file` is `__file__`, tested as given and as it resolves, so a skills home
    reached through a link is named as plainly as an ordinary one. The warning is a warning and not
    a failure -- it says this copy may sit behind the tracked source, not that a row could not be
    read -- and it names both files so the reader can go compare them.

    The home has to be named by the environment and resolve to an absolute path before any of
    this is worth saying. `expanduser` answers `/` for an empty `HOME` and a literal `~` for a
    uid the image's passwd file does not list, and either answer would have this CLI accuse a
    directory the seed never wrote: with a relative home the verdict would turn on the cwd the
    process happened to start in. No supportable home is no warning, which is the same honesty
    the rest of the run keeps about what it cannot see.
    """
    if not os.environ.get("HOME"):
        return None
    profile_home = os.path.expanduser("~")
    if not os.path.isabs(profile_home):
        return None
    given = os.path.abspath(this_file)
    candidates = [given, os.path.realpath(given)]
    for parts in SEEDED_SKILL_SUBDIRS:
        root = os.path.join(profile_home, *parts)
        # The candidate is tested both as given and as it resolves, so the root has to be
        # offered the same two ways: a skills home reached through a link is still the
        # seeded home, and the reader has to be told either way.
        roots = (root, os.path.realpath(root))
        for candidate in candidates:
            if any(candidate == root or candidate.startswith(root + os.sep)
                   for root in roots):
                return (
                    "this run is a seeded copy at %s: the seed lays that file only when absent,"
                    " so it keeps the rules of the boot that wrote it and can sit behind the"
                    " tracked source; run the checkout's own copy instead -- python3 %s from an"
                    " evo-t1-coder-stack checkout" % (candidate, TRACKED_SOURCE)
                )
    return None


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
    toolset = as_toolset(signals)
    # Counted off the stored names, not the printed ones: as_toolset cuts each name at TOOL_MAX,
    # which strips the verb off a namespaced variant, and cuts the list at TOOLSET_MAX, which can
    # drop the spawn tool out of the row entirely. Either cut is a print bound, and a session
    # that fanned out behind one still fanned out.
    spawns = spawn_count(stored_tool_names(signals))
    # The child's own side of the same two documents: a spawned session writes this summary too and
    # names the definition it rode. The kind decides membership and the name is read only off a row
    # the kind admits, because a parent names itself here as well. A child the store left unnamed
    # keeps the empty name as_agent_name returns, which the roll-up counts as unnamed rather than
    # as a name this program invented.
    child = 1 if is_child_kind(summary) else 0
    child_name = as_agent_name(summary) if child else ""
    return Row(
        sid=short_id(sid),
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
        model=as_model(signals),
        toolset=toolset,
        subagents=spawns,
        child=child,
        child_name=child_name,
    )


def sort_key(row: Row) -> Tuple[int, int, float, str]:
    """Score descending, then the more recent session first, then the id ascending.

    The recency leg carries a flag ahead of the timestamp, so a session with no usable
    `last_active_at` sorts after every dated one at the same score instead of colliding
    with the epoch; the id leg makes the order total.
    """
    if row.last_active is None:
        return (-row.score, 1, 0.0, row.sid)
    return (-row.score, 0, -row.last_active.timestamp(), row.sid)


def sweep_stores(home: str, repo: str) -> List[str]:
    """The stores one sweep reads: the repository's own directory, then its worktree children.

    A worktree-isolated child is filed under its own escaped cwd, so the repository's own
    directory alone under-counts the fleet. `worktree_child_stores` finds the sibling
    directories and excludes the repository's own path, which this puts first so the ranking,
    the lane mix and the peak all read the same population.
    """
    own_store = sessions_dir(home, repo)
    stores = [own_store] + worktree_child_stores(home, repo, own_store)
    return stores


def sweep_exit_code(report: Report) -> int:
    """The status a swept run owes its caller: 1 for a reported failure, 0 for a clean run."""
    # A run that refused a row did not succeed, whatever it printed: every caller of this
    # sweeper -- a Bats test, a shell && chain, the coder_script boot path -- reads the status
    # and nothing else, so exiting 0 made a store this program could not read look like a store
    # with nothing wrong in it. A store this program could not open at all is the same kind of run,
    # so the run-level refusals count it as failed even though they stay out of the store's own
    # `failed` field above. 1 is the reported-failure status and stays clear of the 2
    # argparse answers for a usage error; a run that read the store, or found no store, is 0.
    return 1 if (report.failed or report.run_failed) else 0


class Prose(NamedTuple):
    """One run's collected prose, text alone, for the reader that ignores the screened flag."""

    lines: List[str]


def fan_out_printed(report: Prose) -> bool:
    """Whether this run has already printed the dispatch-width fan-out note.

    The denominator fallback prices the `peak <p> of <slots> slots` figure, and only the
    children note prints it, so the gate asks for that note by its whole prefix. The bare
    `note: fan-out:` prefix is the closing share note, which every run prints whether or not
    the store holds any fan-out evidence; matching it here would make the fallback follow
    every run and disclose on a sweep that never printed the figure it prices.
    """
    printed_fan_out = any(line.startswith("note: fan-out children:") for line in report.lines)
    return printed_fan_out


def store_skip_lines(
    report: Report, name: str, store: str, missing: Sequence[str]
) -> None:
    """The skip line one directory earns in a sweep that read more than one store.

    A widened sweep opens stores the operator never pointed at, so the line names the one the
    directory came from; the single-store case prints the shorter line, whose store the run
    already named beside its rows. The id goes through `short_id` before the slice, so the
    field carries neither a control byte nor a non-ASCII character.
    """
    name = short_id(name)
    if len(missing) > 1:
        report.warn(
            "%s has no readable %s or %s, skipped (store %s)"
            % (name[:8], SUMMARY_NAME, SIGNALS_NAME, store_label(store))
        )
    elif missing[0] == SIGNALS_NAME:
        report.warn(
            "%s has no readable %s, skipped (store %s)"
            % (name[:8], SIGNALS_NAME, store_label(store))
        )
    else:
        report.warn(
            "%s has no readable %s, skipped (store %s)"
            % (name[:8], SUMMARY_NAME, store_label(store))
        )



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
    """One `fan-out children:` line: who dispatched, which lanes children rode, the widest
    instant.

    The prefix is its own on purpose. `fanout_note` closes the table with the sweep-wide answer
    and keeps the bare `fan-out:` prefix the trunk shipped, and this line answers the different
    question of how wide the dispatching ran, so a reader and a test can name either one without
    a substring that matches both.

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
        "fan-out children: %d of %d sessions called %s; child sessions on lanes: %s; "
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


class Sweep(NamedTuple):
    """One store read: the rows to rank, and three facts about the store itself.

    `attributed` is a fact about the store, not about the rows that survived `--since` and
    `--limit`, so it is carried rather than recomputed: a filter that hides the one session that
    recorded a lane must not make a current payload look stale. `read` is carried for the same
    reason: it is how many session directories this run considered -- every one it opened and
    evaluated, plus the links it refused without opening, because a refused link still cost the
    run the warning it is counted with. That is the population the per-directory warnings and
    failures were counted against, and neither `--since` nor `--limit` changes it, so on a run
    that clipped nothing `ok + warnings + failed` comes back equal to `read`. An entry that
    produced no line at all -- a name this run could not lstat, a plain file where a directory
    belongs -- sits in neither total. The closing summary needs `read` to say so, or its row count
    and its warning count read as two halves of one total when they are two different populations.
    `dropped` is the part of `read` the `--since` window aged out: directories this run opened,
    evaluated and then threw away, so they sit in `read` and in no count the run prints. The
    closing line keeps them in its denominator, which is why the run names them in a note of their
    own -- without that number the three counts cannot be added back up to the population beside
    them, and a store of nothing but aged-out sessions reads exactly like an empty one.
    """

    rows: List[Row]
    attributed: bool
    read: int = 0
    dropped: int = 0


def collect(
    stores: Sequence[str],
    repo: str,
    since: Optional[timedelta],
    now: datetime,
    report: Report,
    slots: int,
    declared: Sequence[str] = (),
) -> Sweep:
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
        # lstat every component of the store path before listdir follows any of them. The refusal
        # below closes the symlink route and nothing wider: this directory sits on the per-owner
        # volume every one of this owner's workspaces mounts, so a sibling can point sessions, or
        # the key under it, at its own tree and have this run rank another tree's sessions as this
        # repository's. The session directory one level down refuses that same link; no component
        # of the store path may either, and the component named is the one to repair. An ordinary
        # planted directory under the store key is the case the shared volume leaves open, and it
        # stays open: an mkdir plus two regular JSON files is the shape the CLI writes, and the
        # volume hands this run no owner, uid, or write time it could authenticate such a directory
        # by, so its row prints and ranks beside the real ones.
        linked = first_linked_component(store)
        if linked is not None:
            if linked == store:
                report.fail_run(
                    "cannot read %s: the store directory is a symlink" % store
                )
            else:
                report.fail_run(
                    "cannot read %s: the store path component %s is a symlink"
                    % (store, linked)
                )
            return Sweep([], False, 0)
        try:
            names = sorted(os.listdir(store))
        except NotADirectoryError as exc:
            # A path that exists and is not a directory is one this run reached, so it bills
            # the store's own failure count; a store it could not reach at all is a refusal
            # about the run, which is what the closing clause counts.
            report.fail("cannot read %s: %s" % (store, exc))
            return Sweep([], False, 0)
        except FileNotFoundError:
            # Only the repository's own directory is worth a line when it is absent: a
            # discovered sibling or a declared directory may legitimately not exist, and the
            # note below already covers a sweep that found no session anywhere.
            if store == stores[0]:
                report.note("no sessions for %s" % repo)
            continue
        except OSError as exc:
            report.fail_run("cannot read %s: %s" % (store, exc))
            return Sweep([], False, 0)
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
    seen = 0
    dropped = 0
    attributed = False
    for store, name in entries:
        session = os.path.join(store, name)
        if name.startswith("."):
            continue
        # lstat, not isdir: a session directory is one the CLI wrote, so a link planted under the
        # store name points at a tree this run has no claim on, and this store is shared with
        # every workspace of this owner. A link is skipped the way a bad row is, and counted the
        # same way too: see the two legs of `seen` below.
        try:
            entry = os.lstat(session)
        except OSError:
            continue
        # `seen` counts an entry as it produces an outcome, never below the arm that produced it.
        # The warnings and failures on the closing line are divided by this count, so an entry that
        # costs the run a line has to sit inside the population those lines came out of; counting
        # the link only after the skip below let a store of nothing but links report its warnings
        # out of zero directories. An entry that yields no line at all -- a failed lstat, a plain
        # file where a directory belongs -- stays outside the population it would be divided by.
        if stat.S_ISLNK(entry.st_mode):
            seen += 1
            report.warn("%s is a symlink, skipped" % short_id(name))
            continue
        if not stat.S_ISDIR(entry.st_mode):
            continue
        seen += 1
        met += 1
        try:
            summary = load_json_object(os.path.join(session, SUMMARY_NAME))
            signals = load_json_object(os.path.join(session, SIGNALS_NAME))
        except ReadError as exc:
            report.fail("%s could not be read: %s" % (short_id(name), exc))
            continue
        if summary is None and signals is None:
            # A widened sweep reads more than one store, so its lines name the one the
            # directory came from; a single-store run already named its store up front.
            if len(stores) > 1:
                store_skip_lines(report, name, store, (SUMMARY_NAME, SIGNALS_NAME))
            else:
                report.warn(
                    "%s has no readable %s or %s, skipped"
                    % (short_id(name), SUMMARY_NAME, SIGNALS_NAME)
                )
            continue
        if summary is None:
            if len(stores) > 1:
                store_skip_lines(report, name, store, (SUMMARY_NAME,))
            else:
                report.warn(
                    "%s has no readable %s, skipped" % (short_id(name), SUMMARY_NAME)
                )
            continue
        if signals is None:
            if len(stores) > 1:
                store_skip_lines(report, name, store, (SIGNALS_NAME,))
            else:
                report.warn(
                    "%s has no readable %s, skipped" % (short_id(name), SIGNALS_NAME)
                )
            continue
        row = row_for(name, summary, signals, now)
        # Read before the window below, so a --since that hides the only attributed session
        # cannot make a current payload look stale.
        if row.model or row.toolset:
            attributed = True
        # A session with no usable timestamp is kept: dropping it would hide the one row
        # that might name a stalled run.
        if (
            since is not None
            and row.last_active is not None
            and now - row.last_active > since
        ):
            # Counted on the way out, not left in `seen` alone: this directory cost the run the
            # same read as one that stayed, and nothing else in the output can say how many of
            # them the window threw away. See the note `run` hangs on this count.
            dropped += 1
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
        elif spawn_count(as_str_list(signals, "toolsUsed")):
            # The set test above admits the verb only whole, so the qualified spelling the
            # store writes as often -- mcp__<server>__spawn_subagent -- needs the segment
            # test below it, or a namespaced dispatch reads as a session that ran alone.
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
    return Sweep(rows, attributed, seen, dropped)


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
    """The same fields as the row, keyed by the column names, for a machine reader.

    The attribution the plain table leaves out - `model` and `toolset` - is added here: a human
    reads the ranked table, while a reader concentrating failures on one tool name or one lane
    greps the JSON. Both are bounded by the caps in `Row`.
    """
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
        "model": row.model,
        "toolset": list(row.toolset),
        "subagents": row.subagents,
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
    # Which file is answering has to be as checkable as which store it read. The seed lays this
    # helper into both skill homes absent-only, so the copy a workspace booted with is the copy it
    # keeps, and it closes with the same confident `summary:` the tracked source does while ranking
    # the store under rules this file has since changed. The line leads the report because it is a
    # fact about the thing just executed rather than about the store, and it is a warning rather
    # than a refusal: a stale copy is not a row this run could not read. Being about the run is
    # also what decides its counter: no session directory produced this line, so `warn_run` keeps
    # it out of the store's warnings and the closing line carries it in its own clause.
    seeded = seeded_copy_warning(__file__)
    if seeded is not None:
        report.warn_run(seeded)
    since = timedelta(days=since_days) if since_days >= 0 else None
    width_fallback: List[str] = []
    slots = subagent_slots(os.path.join(home, GROK_CONFIG_NAME), width_fallback)
    failed_before_declared = report.failed
    declared_stores = (
        resolve_declared_stores(home, repo, declared, report) if declared else []
    )
    # A declared path the sweep cannot fold in fails the run without sweeping: a table
    # that priced the fleet by the sessions this flag failed to locate is the miss the flag
    # was added for, so it must cost the run rather than quietly narrow it.
    refused = report.failed > failed_before_declared
    # Which store this run swept has to be checkable from the run itself. --repo is a path a
    # person types, a create-form default, or a checkout that moved, and the key is that path
    # with every slash spelled %2F, so the rows of a neighbouring repository read exactly like
    # this one's until something names the directory they came from. The path is argv and store
    # text, so it joins the prose on its way out -- and it goes out through note_screened rather
    # than note, because the whole point of the line is that it names a path a reader can go and
    # look at: screen blanks a control byte to a space, which would print a directory that does
    # not exist, while screen_path folds it reversibly, so the reader's unescape returns the name
    # the rows really came from.
    store = sessions_dir(home, repo)
    report.note_screened("reading store %s" % screen_path(store))
    stores = sweep_stores(home, repo)
    swept = (
        Sweep([], False, 0)
        if refused
        else collect(
            stores + declared_stores, repo, since, now, report, slots, declared_stores
        )
    )
    rows = (
        # a refused run swept no store, so the table has no rows to rank
        []
        if refused
        else swept.rows
    )
    attributed = swept.attributed
    # A denominator no profile declared is only worth tracing to its owner on a run that
    # prints one, so the fallback line follows the fan-out note whose figure it prices.
    printed_fan_out = fan_out_printed(Prose([text for text, _ in report.lines]))
    if width_fallback and printed_fan_out:
        report.note(width_fallback[0])
    kept = rows[:limit]
    report.ok = len(kept)

    # A copy of this program seeded before the attribution columns existed fills the counters
    # right and every lane empty, and a reflection run that ranks those lanes concludes the
    # sessions were clean. That is a stale payload, not a clean store, and only the run can tell
    # them apart. The test is on the store it read, not the rows it printed: neither a --limit that
    # truncates nor a --since that ages the one attributed session out is staleness.
    if rows and not attributed:
        report.note(
            "no session recorded a lane or a tool set: a copy of this program seeded before"
            " those fields reads this way, and bazelisk run //scripts:refresh-configs --"
            ' --force --home "$HOME" re-materializes it, from a host shell or from inside'
            " the workspace whose home it names; run there without --home the CLI finds no"
            " coder-* container, reports 0 ok, and lands nothing"
        )

    if as_json:
        for row in kept:
            out.write("%s\n" % json.dumps(json_row(row)))
    elif rows:
        out.write("== session signals ==\n")
        for row in kept:
            out.write("%s\n" % screen_row(render_row(row)))
    # The truncation goes out in both modes and on whichever stream carries the prose, so the
    # rows a reader holds and the number they were cut down from arrive together. The --json run
    # that kept 3 of 21 used to print 3 objects, a summary of 3 ok, and a fan-out note counting
    # all 21, with nothing anywhere saying those were two views of one store rather than two
    # stores -- and the note below counts what it counts, so a reader with no truncation line to
    # read has nothing to divide the fan-out against.
    if len(rows) > limit:
        report.note(
            "showing %d of %d sessions read; raise --limit for the rest"
            % (limit, len(rows))
        )
    # The window's clip is the other half of the same disclosure, and it is the half no number on
    # the closing line carries: `read` keeps the directories the window aged out, none of them is
    # an ok, a warning or a failure, and a run that dropped eight of eight used to close on
    # "summary: 0 ok, 0 warnings, 0 failed (of 8 ...)" and a fan-out counting zero -- the figures
    # short of their own denominator and the silence reading exactly like a store with nothing in
    # it. Same shape as the line above, both modes, the stream that carries the prose, and only on
    # a clip that actually dropped something: a run that aged nothing owes the reader no such line.
    if swept.dropped:
        report.note(
            "dropping %d session directories outside the --since window of %d days;"
            " raise --since for the rest" % (swept.dropped, since_days)
        )

    # The unmeasured per-call half goes out first, so the fan-out line stays the last word the run
    # says about the fleet; SPAWN_CALLS_NOTE carries why the width cannot come from these files.
    report.note(SPAWN_CALLS_NOTE)
    # What the same two files do answer about the fleet rides beside that, ahead of the fan-out for
    # the same reason: the fan-out stays the run's last word. Counted off every child the window
    # kept rather than the --limit slice, exactly as fanout_note counts, and its tail is decided by
    # the key this run opened, not by its rows: a per-repo sweep cannot see a child the CLI keyed by
    # its own worktree, and the note says so instead of letting the denominator imply more than it
    # covers.
    children = [row for row in rows if row.child]
    report.note(child_type_note(children, not is_worktree_child_store(store)))
    # How much of this store actually fanned out, which is the fleet-usage question the
    # retrospective asks and the one the counters above cannot answer. It counts every row the
    # window kept rather than the --limit slice the table printed, for the same reason the
    # stale-payload note reads `rows`: a truncated table is not a truncated store. It closes every
    # run the body promises it on, an empty store, an aged-out --since window and a store of
    # nothing but refused links included, so a run that named no fan-out never reads the same as a
    # run that never looked. fanout_note drops the "; lanes:" tail at zero, so the line stays well
    # formed at nothing, and it is one line whatever the store holds, so it cannot flood. It is
    # emitted unscreened: its lane labels arrive folded from clean_label, and folding them again
    # would put a lane on this line that the --json row of the same run does not print.
    report.note_screened(fanout_note([row for row in rows if row.subagents], len(rows)))

    # Flushed first so that in --json mode a reader merging both streams still sees every
    # object before the prose and the summary.
    out.flush()
    report.emit()
    # Three populations, three windows, and one phrase cannot cover them: `ok` is the slice --limit
    # kept, the two fleet notes count every row the --since window kept, and this parenthetical
    # counts every session directory the sweep considered, whatever its age or the limit -- the
    # links it refused without opening included, because a refused link still cost the run the
    # warning sitting in the second field. So on a run that clipped nothing the three fields add
    # back up to the stated denominator, which is the identity a reader who adds the halves together
    # is entitled to get. The runbook tells a reader to divide the fan-out's N by its M, so the two
    # denominators are spelled apart rather than made to agree: "sessions read" is the window the
    # notes above counted and is their words alone, and this line says "session directories
    # considered store-wide" for the wider one, so no reader takes K for M -- and `considered`
    # rather than `opened` because the wider population holds a directory the sweep skipped for
    # being a link. A bare "summary: 20 ok, 52 warnings, 0 failed" off a store of thirteen hundred
    # sessions read as twenty rows that were nearly clean, and the parenthetical is what stops a
    # reader adding the two halves together. Scoping the warnings down to the kept slice was the
    # other choice and is the wrong one: a skipped session never becomes a row, so its warning
    # would vanish from the total the body tells a reader to trust over the folded tail. Lines about
    # the run itself -- the seeded-copy warning and the store-level refusals in `collect` -- are not
    # outcomes of any directory either, so they never join those three fields; they ride the clause
    # at the end of this same parenthetical, and the store's own arithmetic stays clean.
    run_lines = report.run_warnings + report.run_failed
    run_clause = ""
    if run_lines:
        run_clause = "; %d %s about this run" % (
            run_lines,
            "line" if run_lines == 1 else "lines",
        )
    (err if as_json else out).write(
        "summary: %d ok, %d warnings, %d failed (of %d session directories considered"
        " store-wide%s)\n"
        % (report.ok, report.warnings, report.failed, swept.read, run_clause)
    )
    # A declared path the sweep could not fold in is the operator's usage error and outranks
    # the refusals this run reported about the store; the swept status answers everything else.
    if report.failed or report.run_failed:
        return 2 if refused else sweep_exit_code(report)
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
    if args.since > MAX_SINCE_DAYS:
        parser.error("--since must be %d days or fewer" % MAX_SINCE_DAYS)
    # An empty value a person typed is not the same as a flag they never passed: --home "$MISSET"
    # has to refuse rather than fall through to the real profile store below. None is what
    # argparse hands back for absent, so the two defaults stay reachable.
    if args.home is not None and not args.home:
        parser.error("--home needs a directory")
    if args.repo is not None and not args.repo:
        parser.error("--repo needs a path")
    # The store key is the absolute cwd with every slash spelled %2F, so a value already carrying
    # an escape names some other repository's store -- --repo '/a%2Fb' reads the sessions of /a/b
    # -- and nothing printed names the store, so that friction reads as this repository's own. A
    # percent is not a character a filesystem path is asked to carry here.
    if args.repo is not None and "%" in args.repo:
        parser.error("--repo needs a path, not a %-escaped store name")

    home_env = os.environ.get("GROK_HOME", "")
    home_raw = (
        args.home if args.home is not None else (home_env if home_env else "~/.grok")
    )
    # realpath, not abspath: the run names the store it swept, and a --home that is itself a link
    # to a store printed the link while every row came from the directory the link points at, so
    # the one line a reader uses to check whose sessions these are named somewhere the rows are
    # not. Resolved here, above sessions_dir, the directory opened and the directory named are
    # the same one, and the store key stays the final component of the path -- which is what
    # collect()'s lstat still refuses a sibling's planted link on.
    home = os.path.realpath(os.path.expanduser(home_raw))
    repo = os.path.abspath(
        os.path.expanduser(args.repo if args.repo is not None else os.getcwd())
    )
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
