#!/usr/bin/env python3
# managed-by: evo-t1-coder-stack -- stack-seeded helper, stdlib only. The marker is what lets
# `seed-dev-env` tell a stack copy from an operator's own and overwrite a drifted one.
# Canonical source: templates/common/reflect-and-evolve.session_signals.py in evo-t1-coder-stack;
# change the seed there and re-materialize, never this copy. Ships with the /reflect-and-evolve
# skill at ~/.agents/skills/reflect-and-evolve/scripts/session_signals.py.
"""Rank the recent sessions of one repository by the friction they already recorded.

The retrospective this feeds asks where the last two weeks actually hurt, and the answer is in
the session store as counters: each session directory carries a `summary.json` (title, last
activity, model) and a sibling `signals.json` (turn, tool-call, tool-failure, error,
regeneration and compaction counts, plus context window usage).

Reading only those two files is also the safety boundary. The directory holds
`chat_history.jsonl`, `prompt_history.jsonl` and `events.jsonl` too -- prompts, tool output and
diffs -- and this program never opens them: no message body, prompt, diff, credential or file
contents reach a stream, only counters, a truncated title, the model lane and the sorted tool
names, the last two so the skill's ranking step (failures concentrated in one tool name or lane)
needs no hand-read `signals.json`. Every label goes through one sanitizer, so both streams stay
control-free and ASCII, and no table line passes 120 characters.

Usage:
    session_signals.py [--home DIR] [--repo PATH] [--limit N] [--since DAYS] [--json]

Exit codes: 0 a run that read the store (or found no store), 2 usage error.
"""

import argparse
import json
import os
import sys
from datetime import datetime, timedelta, timezone
from typing import Dict, List, NamedTuple, Optional, Sequence, TextIO, Tuple, Union

DEFAULT_LIMIT = 20
DEFAULT_SINCE_DAYS = 90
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
    # Attribution, printed by --json only: the model lane and the sorted, de-duplicated tool
    # set. The plain table leaves both out, so its pinned column layout and 120-character cap are
    # untouched; --json is where failures get concentrated on one tool name or one lane.
    model: str = ""
    toolset: Tuple[str, ...] = ()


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
            self.stream.write("%s\n" % screen(line))


def load_json_object(path: str) -> Optional[Dict[str, JsonValue]]:
    """Return the object at path, or None when it is absent or is not a JSON object.

    A session interrupted mid-write leaves a truncated file behind as often as a corrupt one,
    so unparsable JSON is a warning about that session, not a failed run.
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
    except (ValueError, RecursionError):
        # A deeply nested document overflows the decoder itself, and an uncaught one here
        # would end the sweep with a traceback and no summary line.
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

    The store writes `contextWindowUsage` as a percent (measured on 848 live sessions: integers
    0 to 75), so it prints unmultiplied. Only when that key is absent does the percent come from
    the token pair, and then only when both sides are positive; anything else is a gap and prints
    as one.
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


def short_id(raw: str) -> str:
    """The first eight characters of a session directory name, screened like every other label.

    The CLI writes this name as a UUID, so it is normally a no-op; it is screened because it is
    store text reaching both streams and one sanitizer is the contract. A name that folds to
    nothing prints the title column's dash, so the row keeps a referenceable first cell.
    """
    return clean_label(raw, 8) or "-"


def clean_label(raw: str, cap: int) -> str:
    """Make one short store label (a model id or a tool name) safe to put on one JSON line.

    Both are model-written store text, so either can carry a control character or run long;
    neither is a transcript, and both are screened the way the title is.
    """
    return cap_ascii(" ".join(blank_controls(raw).split()), cap)


def as_model(doc: Dict[str, JsonValue], key: str = "primaryModelId") -> str:
    """The session's primary model lane, capped, or an empty string when the store omits it."""
    raw = doc.get(key)
    return clean_label(raw, MODEL_MAX) if isinstance(raw, str) else ""


def as_toolset(doc: Dict[str, JsonValue], key: str = "toolsUsed") -> Tuple[str, ...]:
    """The session's tool names, de-duplicated, capped, and sorted for a stable row.

    A list of identifiers, not message bodies, so surfacing it crosses no transcript boundary;
    it is what makes the checklist's "failures concentrated in one tool name" step answerable from
    `--json`. A non-list, a non-string element or an empty name is dropped, and the set is bounded
    so one row stays one line.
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
    return tuple(sorted(seen)[:TOOLSET_MAX])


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
    return os.path.join(home, "sessions", repo.replace("/", "%2F"))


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
        toolset=as_toolset(signals),
    )


def sort_key(row: Row) -> Tuple[int, int, float, str]:
    """Score descending, then the more recent session first, then the id ascending.

    The recency leg carries a flag ahead of the timestamp so a session with no usable
    `last_active_at` sorts after every dated one at the same score instead of colliding with the
    epoch and jumping to the top; the id leg makes the order total.
    """
    if row.last_active is None:
        return (-row.score, 1, 0.0, row.sid)
    return (-row.score, 0, -row.last_active.timestamp(), row.sid)


class Sweep(NamedTuple):
    """One store read: the rows to rank, and whether the store ever attributed a session.

    `attributed` is a fact about the store, not about the rows that survived `--since` and
    `--limit`, so it is carried rather than recomputed: a filter that hides the one session that
    recorded a lane must not make a current payload look stale.
    """

    rows: List[Row]
    attributed: bool


def collect(
    store: str, repo: str, since: Optional[timedelta], now: datetime, report: Report
) -> Sweep:
    """Read every session directory under store; count each skip into the report."""
    try:
        names = sorted(os.listdir(store))
    except FileNotFoundError:
        report.note("no sessions for %s" % repo)
        return Sweep([], False)
    except OSError as exc:
        report.fail("cannot read %s: %s" % (store, exc))
        return Sweep([], False)

    rows: List[Row] = []
    seen = 0
    attributed = False
    for name in names:
        session = os.path.join(store, name)
        if not os.path.isdir(session) or name.startswith("."):
            continue
        seen += 1
        try:
            summary = load_json_object(os.path.join(session, SUMMARY_NAME))
            signals = load_json_object(os.path.join(session, SIGNALS_NAME))
        except ReadError as exc:
            report.fail("%s could not be read: %s" % (short_id(name), exc))
            continue
        if summary is None and signals is None:
            report.warn(
                "%s has no readable %s or %s, skipped"
                % (short_id(name), SUMMARY_NAME, SIGNALS_NAME)
            )
            continue
        if summary is None:
            report.warn(
                "%s has no readable %s, skipped" % (short_id(name), SUMMARY_NAME)
            )
            continue
        if signals is None:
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
            continue
        rows.append(row)

    if seen == 0:
        report.note("no sessions for %s" % repo)
    # Stable on purpose: the names arrive sorted, so a tie that reaches the id leg keeps
    # the sessions in that order rather than in whatever order the directory came back in.
    rows.sort(key=sort_key)
    return Sweep(rows, attributed)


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
) -> int:
    """Sweep one repository's store and print the table or the JSON lines."""
    report = Report(out if not as_json else err)
    since = timedelta(days=since_days) if since_days >= 0 else None
    swept = collect(sessions_dir(home, repo), repo, since, now, report)
    rows, attributed = swept.rows, swept.attributed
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
            " those fields reads this way, and bazelisk run //scripts:refresh-configs -- --force"
            " re-materializes it"
        )

    if as_json:
        for row in kept:
            out.write("%s\n" % json.dumps(json_row(row)))
    else:
        if rows:
            out.write("== session signals ==\n")
            for row in kept:
                out.write("%s\n" % screen_row(render_row(row)))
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
    return 0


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
    )


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
