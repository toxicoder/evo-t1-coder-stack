#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## reflect-and-evolve-skill.bats - the reflection runbook stays whole, linked, and runnable.
#
# The repo ships one reusable procedure for turning past sessions into planned changes to the
# agent system: templates/common/reflect-and-evolve.SKILL.md is the canonical body,
# .grok/skills/reflect-and-evolve/SKILL.md is the tracked symlink that makes it a repo-tier
# skill the CLI discovers, templates/common/reflect-and-evolve.checklist.md is the
# evidence-and-quality page the body hands the reader (seeded at
# ~/.coder/skills/reflect-and-evolve/references/checklist.md), and
# templates/common/reflect-and-evolve.session_signals.py is the sweeper step 1 runs (seeded at
# ~/.coder/skills/reflect-and-evolve/scripts/session_signals.py), and
# docs/grok-build-and-agents.md is the roster entry that tells a person the command exists.
#
# Each of those fails in a way nothing else notices. A truncated paste loses a Core Workflow
# step and the skill still loads; a copied-instead-of-linked body drifts from the seed while
# both read fine; a frontmatter key the CLI does not document is silently dropped, so the
# skill stops being user-invocable; and the sweeper is the ONLY sanctioned way into a session
# store holding gigabytes of transcripts, so a regression that prints a raw field, a non-ASCII
# title, or an over-long line, or that opens a file it should not, is a leak the next
# reflection performs. This suite is the completeness gate for that set: the body's structure,
# the link's target, the two reference pages, the docs citation, and the sweeper read off a
# shipped fixture - the row order and summary line, every counter pinned in its own column,
# the control-character-and-truncation rule for a model-written title, the recency tie-break,
# a percent derived from the token pair when the store omits the usage key, a zero that has to
# print 0% rather than the missing-value dash, the --limit note, the documented --limit and
# --since defaults, the --json model and toolset attribution (sanitized, deduped, sorted and
# capped on an adversarial session), the same fields cut on whole escapes when an astral name
# crosses the cap, a repository name carrying a newline that must not become a second line on
# either stream, the note that names a stale seeded copy when nothing in the store recorded a
# lane or a tool, the two ranking commands the checklist's triage bullet
# hands the reader (lifted off the page and executed against the fixture rows, tool form and the
# documented lane swap, each pinned to its exact table, and screened before it runs), the ASCII
# fold measured on a title
# carrying an accent, a CJK run and the U+2028 separator, on both streams, the stack marker that
# lets a reseed overwrite a stale seeded copy, a guard that the checklist and the sweeper name the
# canonical templates/common/ sweeper path and never the retired skills/ one under any prefix
# outside the two managed homes, a decoy transcript that must reach neither stream, the two store
# shapes that used to end a run outside the documented exit codes (an out-of-range --since, and a
# FIFO standing where a signals.json belongs), an explicitly empty --home or --repo that has to
# refuse rather than read the fallback store, the four shapes a sibling workspace on the same
# sessions volume can plant (a symlinked signals.json, a symlinked session directory, a symlinked
# store directory, a file sized
# far past MAX_SIGNAL_BYTES), the %-escaped --repo that would otherwise read another repository's
# store silently, the printed-line cap that folds a warning flood at 20 while the summary still
# counts all of it, the fan-out note closing a run that matched no rows at all, the spawn count
# read off the whole tool set rather than the print-capped one, the screen_row ASCII fold reached
# directly on a row still carrying one, the reseed command the stale-payload note prints being one
# that lands inside a workspace, and the two coder_script blocks that hand this family
# its two seed bodies, the note that names the store directory every run read, the fan-out note's
# lane being the same bytes as that session's --json model, the sid column unable to open with one
# of the report's own prefixes, the spawn verb matched on the uncut tool name, a dangling
# signals.json link named as the link it is, the store-directory comment claiming only the refusal
# its lstat actually makes, the summary token the run writes itself unable to be forged by a
# directory name in either case, the spawn verb refused to a name that only holds it inside a
# longer word, two spellings of the verb counted as the one fan-out the note reports, the
# truncation note a clipped --json run owes its reader beside a fan-out counted against the
# sessions read, a symlinked --home named by the directory it resolves to rather than by the link,
# a repository path whose newline stays one reversible line, every link shape a sibling can plant
# named by the errno arm the FileNotFoundError comment now points at, the store-wide population the
# summary counts were drawn from - that population holding the linked session directory it warned
# about and adding back up to the three counts beside it, in a store of nothing but links and in one
# holding a row, a link, an unparsable document and an unreadable one, while a plain file that
# produced no line stays outside it, and the lines about the run itself carried by their own clause
# of the same parenthetical rather than billed to the store, the status a run that refused a row
# exits, beside the clean
# run and the two usage answers, and the per-call spawn detail reported as unmeasured beside a
# planted three-spawn wave that leaves nothing on either stream and stays unopened, and the children
# the sweep opened rolled up by the type each of their own summaries names them as - in the store
# that holds a mix of them, in the one that holds none, and in a worktree-keyed store where the
# edge the note states does not apply, the documented default window swept by a run naming no
# --since at all, and the checklist's measured line map read back against the run it claims to
# describe, then the three that rest on a line of the sweeper and are pinned the way the others
# are: that roll-up counting the rows the window kept while the table printed a slice of them, the
# whole-store refusal an unreadable store directory has to answer with rather than the empty
# store's own quiet zero, and the note naming the directories a --since window aged out, which is
# what lets the closing figures add back up to the population they were drawn from.
#
# Each of those last twelve claims is pinned twice: once against the shipped sweeper and once against
# a scratch copy with that fix's own lines taken back out (prechange_sweeper below), so an
# assertion the fix is what makes true cannot pass on a fixture that never exercised it.
#
# The fixture carries six readable sessions plus one whose signals.json is unparsable, and its
# dates are fixed, so the sweeper is never run against the clock here: sweep() pins --since on
# every call, and the two defaults are read off the sweeper's own source text and its --help
# output instead. The privacy probe, the unreadable-file case, the FIFO and the empty-argument
# case build their own throwaway session trees under BATS_TEST_TMPDIR, because a store written to
# be provably unopened is not something to commit into the repo.
#
# Usage: bazelisk test //tests:bats_reflect_and_evolve_skill_test   (from any cwd)
# Safety: reads templates/common/reflect-and-evolve.SKILL.md, its checklist page and its
#         sweeper, the .grok/ link, the two reflect seed bodies that lay those three down -
#         reflect-seed.sh.tftpl, the runbook body, which opens with boot_begin "reflection
#         runbook", and reflect-sweeper-seed.sh.tftpl, the sweeper body, which opens with
#         boot_begin "reflection sweeper" - the
#         two main.tf twins that render them, the fixture session tree under tests/bats/fixtures/,
#         and the docs page;
#         runs the two ranking commands the checklist's triage bullet documents, lifted out of
#         the page and repointed at the fixture rows under BATS_TEST_TMPDIR, so no test reads a
#         fixed /tmp path or a real store;
#         writes only per-test scratch under BATS_TEST_TMPDIR, into which setup copies the
#         fixture tree with its links resolved so every sweep reads a store-shaped directory
#         rather than Bazel's symlinked runfiles. The seed-body claims
#         render one body apiece and run it with HOME pointed at a scratch home under
#         BATS_TEST_TMPDIR, so no boot ever reaches a real ~/.coder or ~/.agents tree. Never touches a real ~/.grok
#         session store, and never runs the sweeper without --home pointing at one of these.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
SKILL=""
SKILL_LINK=""
CHECKLIST=""
SWEEPER=""
REFLECT_SEED=""
REFLECT_SWEEP_SEED=""
FIXTURE=""
DOC_PAGE=""

# The docs page, spelled as its repo-relative path, which is how the body and the seed both
# cite it.
DOC_PATH="docs/grok-build-and-agents.md"

# The ten headings the contract pins, in the order the runbook runs them. A heading that is
# renamed or moved silently shortens the procedure, so the claim is the ordered list.
HEADINGS=(
  "## When to Use"
  "## Core Workflow"
  "### 1. Gather Evidence"
  "### 2. Analyze for High-Leverage Opportunities"
  "### 3. Plan Changes"
  "### 4. Implement"
  "### 5. Validate and Summarize"
  "## Principles"
  "## Common Targets"
  "## References"
)

# The fixture's rows in the order the friction score puts them: 2*toolfail + 2*errors +
# regen + compaction, descending, then recency, then the id. The scores are 13, 4, 2, 2, 1, 0;
# the cccc/eeee pair is the recency tie-break, ffff's stored title carries a tab, and gggg has
# no contextWindowUsage key at all. The seventh session, 01a1dddd, is the unparsable one the
# run has to warn about instead of dying on.
ROW_SIDS=(01a1aaaa 01a1gggg 01a1cccc 01a1eeee 01a1bbbb 01a1ffff)
ROW_TITLES=("add grafana dashboards" "derive the percent from tokens"
  "rename the template twin" "tie recency older" "fix litellm routing"
  "refactor the observability exporters and split d..")
ROW_CTX=(72% 25% 30% 0% 11% 5%)
WARNED_SID=01a1dddd

# The fixture's session dates are fixed, so a run years from now would drop every row under
# the default 90-day window and the suite would go red for a reason that is not a defect.
# Every call widens the window instead of pinning the age column, which drifts by the hour.
WINDOW=3650

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root"
  SKILL="${REPO_ROOT}/templates/common/reflect-and-evolve.SKILL.md"
  SKILL_LINK="${REPO_ROOT}/.grok/skills/reflect-and-evolve/SKILL.md"
  CHECKLIST="${REPO_ROOT}/templates/common/reflect-and-evolve.checklist.md"
  SWEEPER="${REPO_ROOT}/templates/common/reflect-and-evolve.session_signals.py"
  # The reflection family's two seed bodies are what lay the three payloads down under the
  # skill's home, which is the path the body's References section sends a reader to. Both main.tf
  # twins render both: the runbook and its checklist through coder_script.reflect_and_evolve,
  # the sweeper through coder_script.reflect_and_evolve_sweeper, because the agent execs each
  # body as one argument and this family is the widest set in the stack.
  # The authoring trio and the repo-tier runbook pair stay in stack-skills.sh.tftpl and lay down
  # nothing here, so every seed claim reads one of these two bodies - never both, and never the
  # one it is not about.
  REFLECT_SEED="${REPO_ROOT}/templates/common/reflect-seed.sh.tftpl"
  REFLECT_SWEEP_SEED="${REPO_ROOT}/templates/common/reflect-sweeper-seed.sh.tftpl"
  # The fixture is this suite's own tree, so it is reached from the suite directory rather
  # than by re-spelling the suite path. It is copied with its links resolved into the per-test
  # tmpdir first: Bazel materializes runfiles as a symlink per file, and the sweeper refuses a
  # file or a directory that is a link (a sibling workspace shares a session store's volume), so
  # sweeping the runfiles tree directly would read as a store of nothing but planted links.
  FIXTURE="${BATS_TEST_TMPDIR}/fixture-store"
  cp -rL "${BATS_TEST_DIRNAME}/fixtures/reflect-and-evolve-skill" "${FIXTURE}"
  DOC_PAGE="${REPO_ROOT}/${DOC_PATH}"
}

# heading_line <file> <exact-heading> - print the line number of the heading when the file
# carries that line verbatim, nothing when it does not. Exact match, not substring: the
# contract pins the spelling, and a "## Core Workflow" that became "## Core workflow" is a
# renamed section, not a kept one.
heading_line() {
  awk -v want="${2}" '$0 == want { print NR; exit }' "${1}"
}

# body_head <file> - print the first non-blank line after the frontmatter closes. The contract
# puts the stack marker there, before the H1.
body_head() {
  awk 'NR == 1 { if ($0 != "---") exit 2; next }
       !closed && $0 == "---" { closed = 1; next }
       closed && NF { print; exit }' "${1}"
}

# after_marker <file> - print the first non-blank line after the stack marker line, which is
# where the contract puts the H1.
after_marker() {
  awk '$0 == "<!-- managed-by: evo-t1-coder-stack -->" { seen = 1; next }
       seen && NF { print; exit }' "${1}"
}

# section <file> <exact-heading> - print one level-2 section, from just after its heading to
# the next level-2 heading. The reference and runbook claims both run against this slice so a
# matching path elsewhere in the file cannot satisfy them.
section() {
  awk -v want="${2}" '$0 == want { on = 1; next }
       on && /^## / { exit }
       on { print }' "${1}"
}

# subsection <file> <exact-heading> - print one level-3 section, stopping at the next heading
# of either level.
subsection() {
  awk -v want="${2}" '$0 == want { on = 1; next }
       on && /^(##|###) / { exit }
       on { print }' "${1}"
}

# main_block <main.tf> <resource type> <resource name> - print one resource block, from its
# header to the brace that closes it at column zero. The seed claims are made on the block rather
# than on the file, so a key that also sits in some other resource cannot answer for this one.
main_block() {
  awk -v type="${2}" -v name="${3}" '
    $0 ~ "^resource \"" type "\" \"" name "\" \\{" { on = 1 }
    on { print }
    on && /^\}/ { exit }
  ' "${1}"
}

# sweep <dir> <home> <args...> - run the sweeper against <home> with its two streams captured
# to <dir>/out and <dir>/err, and print its exit status. Every call in this suite points
# --home at a tree this suite ships or a per-test scratch directory, never at a real profile.
# A caller that does not name --since gets WINDOW, so no sweep can ever fall back to the
# 90-day default and empty the table as the fixture's fixed dates age out. A caller that sets
# SWEEP_NO_SINCE gets that fallback on purpose: no --since at all, which is the only way the
# documented default window is ever swept, and only safe on a store built from the clock.
sweep() {
  local dir="${1}" home="${2}" arg has_since=0
  shift 2
  local rc=0
  mkdir -p "${dir}"
  for arg in "$@"; do
    if [[ "${arg}" == "--since" || "${arg}" == --since=* ]]; then
      has_since=1
    fi
  done
  if [[ -n "${SWEEP_NO_SINCE:-}" ]]; then
    has_since=1
  fi
  ((has_since)) || set -- "$@" --since "${WINDOW}"
  # A caller that sets SWEEP_TIMEOUT gets the run wrapped in coreutils timeout, so a store entry
  # that blocks (a FIFO standing where a signals.json belongs) fails with 124 instead of wedging
  # the suite forever. Unset, the run is bare, exactly as every other call above has always run it.
  if [[ -n "${SWEEP_TIMEOUT:-}" ]]; then
    # shellcheck disable=SC2086  # the caller passes the sweeper's own argv
    timeout "${SWEEP_TIMEOUT}" python3 "${SWEEPER}" --home "${home}" "$@" \
      >"${dir}/out" 2>"${dir}/err" || rc="${?}"
  else
    # shellcheck disable=SC2086  # the caller passes the sweeper's own argv
    python3 "${SWEEPER}" --home "${home}" "$@" >"${dir}/out" 2>"${dir}/err" || rc="${?}"
  fi
  printf '%s' "${rc}"
}

# make_session <dir> <sid8> <title> <turns> <tools> <toolfail> <errors> <regen> <compaction>
# <usage|-> <last_active> - write one readable session directory under <dir>, the shape the
# privacy and failure probes need built at runtime. A usage of - omits the key entirely.
make_session() {
  local dir="${1}" sid="${2}" title="${3}" turns="${4}" tools="${5}" tf="${6}" err="${7}"
  local regen="${8}" comp="${9}" usage="${10}" when="${11}"
  local session="${dir}/sessions/%2Fr/${sid}-0000-7000-8000-000000000000"
  mkdir -p "${session}"
  printf '{"generated_title": "%s", "last_active_at": "%s", "num_messages": %s,\n "current_model_id": "agent", "git_root_dir": "/r"}\n' \
    "${title}" "${when}" "${turns}" >"${session}/summary.json"
  if [[ "${usage}" == "-" ]]; then
    printf '{"turnCount": %s, "toolCallCount": %s, "toolFailureCount": %s, "errorCount": %s,\n "regenerationCount": %s, "compactionCount": %s}\n' \
      "${turns}" "${tools}" "${tf}" "${err}" "${regen}" "${comp}" >"${session}/signals.json"
  else
    printf '{"turnCount": %s, "toolCallCount": %s, "toolFailureCount": %s, "errorCount": %s,\n "regenerationCount": %s, "compactionCount": %s, "contextWindowUsage": %s}\n' \
      "${turns}" "${tools}" "${tf}" "${err}" "${regen}" "${comp}" "${usage}" >"${session}/signals.json"
  fi
  printf '%s' "${session}"
}

# make_unreadable <path> - leave <path> where the process cannot open it. The mode bits are the
# realistic case (a store file owned by someone else); a privileged run ignores them, so the
# file becomes a directory instead, which open() refuses for any uid.
make_unreadable() {
  local path="${1}"
  chmod 000 "${path}"
  if [[ -r "${path}" ]]; then
    rm -f "${path}"
    mkdir "${path}"
  fi
}

# make_store_unreadable <path> - leave the store directory <path> where the process cannot list it.
# The mode bits are the realistic case (a store key left on the shared per-owner volume by another
# workspace); a privileged run ignores them, so the directory becomes a plain file there instead,
# which os.listdir refuses for any uid. Either way the run reaches the same OSError arm, and only
# the errno text in its refusal line differs.
make_store_unreadable() {
  local path="${1}"
  chmod 000 "${path}"
  if [[ -r "${path}" ]]; then
    if [[ -d "${path}" ]]; then
      find "${path}" -type f -delete
      find "${path}" -depth -mindepth 1 -type d -exec rmdir {} +
      rmdir "${path}"
    fi
    : >"${path}"
  fi
}

# prechange_sweeper <dest> <fix> - copy the sweeper to <dest> with one fix's own lines taken back
# out, so a test can run the very same fixture against the program as it stood before that fix and
# show the assertion it is about to make was false then. <fix> names the entry in the reverse patch
# below, whose text is copied out of the shipped file verbatim: a fix later reworded makes the strip
# refuse rather than match nothing, and the copy has to differ from the shipped bytes, so a pair
# cannot be vacuous in either direction. Call this before shadowing SWEEPER, which names the source.
prechange_sweeper() {
  local dest="${1}" fix="${2}"
  cp "${SWEEPER}" "${dest}" || return 1
  python3 - "${dest}" "${fix}" <<'RFE_PRECHANGE' || return 1
import sys

# One entry per fix this suite proves: the shipped text of the fix, then what the same lines said
# before it. json-truncation restores the reachability the note had (inside the table branch, so
# never in --json mode) along with its wording; eloop-naming takes back the errno arm the corrected
# FileNotFoundError comment now says names every planted link, which is the only behaviour that
# comment's claim rests on. shared-denominator puts the summary's parenthetical back on the fan-out
# note's own words and on that note's own population -- len(rows), the rows the --since window kept,
# which is neither the --limit slice on the page nor the directories the store holds: the misreading
# the denominator pair proves closed. The run clause
# is left standing in its "before" text so that strip changes only the population it is about.
# run-counters-shared bills the lines about the run back onto the store's own two counters, which
# is the state where a seeded copy over an empty store blamed that store for its own warning;
# link-not-counted moves the count of a linked session directory back below the arm that skips it,
# which is the state where a store of nothing but links printed its warnings out of zero
# directories. linked-component restores the
# leaf-only lstat the component walk replaced, so the linked-component test's refusal is the walk's
# doing and not the leaf case's, and keeps the run-level counter so the strip isolates the walk;
# seeded-copy empties the tuple of seeded homes, which is the state
# where a stale copy answered quietly.
REVERSALS = {
    "report-prefixes": [(
        'REPORT_PREFIXES = ("error:", "warning:", "note:", "summary:")',
        'REPORT_PREFIXES = ("error:", "warning:", "note:")',
    )],
    "spawn-substring": [(
        '    return any(\n'
        '        SPAWN_SEGMENT.search(segment)\n'
        '        for segment in name.lower().split(SPAWN_NAMESPACE_SEP)\n'
        '    )',
        '    return SPAWN_TOOL in name.lower()',
    )],
    "spawn-width": [(
        '    return 1 if any(is_spawn_tool(name) for name in toolset) else 0',
        '    return sum(1 for name in toolset if is_spawn_tool(name))',
    )],
    "json-truncation": [(
        '    if len(rows) > limit:\n'
        '        report.note(\n'
        '            "showing %d of %d sessions read; raise --limit for the rest"\n'
        '            % (limit, len(rows))\n'
        '        )',
        '    if len(rows) > limit and not as_json:\n'
        '        report.note(\n'
        '            "showing %d of %d sessions; raise --limit for the rest"\n'
        '            % (limit, len(rows))\n'
        '        )',
    ), (
        '"fan-out: %d of %d sessions read spawned a subagent" % (len(fanout), swept)',
        '"fan-out: %d of %d sessions spawned a subagent" % (len(fanout), swept)',
    )],
    "abspath-home": [(
        '    home = os.path.realpath(os.path.expanduser(home_raw))',
        '    home = os.path.abspath(os.path.expanduser(home_raw))',
    )],
    "store-note-screen": [(
        '    report.note_screened("reading store %s" % screen_path(store))',
        '    report.note("reading store %s" % store)',
    )],
    "eloop-naming": [(
        '        if exc.errno == getattr(errno, "ELOOP", -1) or os.path.islink(path):',
        '        if os.path.islink(path):',
    )],
    "bare-summary": [(
        '        "summary: %d ok, %d warnings, %d failed (of %d session directories considered"\n'
        '        " store-wide%s)\\n"\n'
        '        % (report.ok, report.warnings, report.failed, swept.read, run_clause)',
        '        "summary: %d ok, %d warnings, %d failed\\n"\n'
        '        % (report.ok, report.warnings, report.failed)',
    )],
    "always-zero": [(
        '    return 1 if (report.failed or report.run_failed) else 0',
        '    return 0',
    )],
    "shared-denominator": [(
        '        "summary: %d ok, %d warnings, %d failed (of %d session directories considered"\n'
        '        " store-wide%s)\\n"\n'
        '        % (report.ok, report.warnings, report.failed, swept.read, run_clause)',
        '        "summary: %d ok, %d warnings, %d failed (of %d sessions read%s)\\n"\n'
        '        % (report.ok, report.warnings, report.failed, len(rows), run_clause)',
    )],
    "run-counters-shared": [(
        '        self.run_warnings += 1',
        '        self.warnings += 1',
    ), (
        '        self.run_failed += 1',
        '        self.failed += 1',
    )],
    "link-not-counted": [(
        '        if stat.S_ISLNK(entry.st_mode):\n'
        '            seen += 1\n'
        '            report.warn("%s is a symlink, skipped" % short_id(name))',
        '        if stat.S_ISLNK(entry.st_mode):\n'
        '            report.warn("%s is a symlink, skipped" % short_id(name))',
    )],
    "linked-component": [(
        '        linked = first_linked_component(store)\n'
        '        if linked is not None:\n'
        '            if linked == store:\n'
        '                report.fail_run(\n'
        '                    "cannot read %s: the store directory is a symlink" % store\n'
        '                )\n'
        '            else:\n'
        '                report.fail_run(\n'
        '                    "cannot read %s: the store path component %s is a symlink"\n'
        '                    % (store, linked)\n'
        '                )\n'
        '            return Sweep([], False, 0)',
        '        store_entry = os.lstat(store)\n'
        '        if stat.S_ISLNK(store_entry.st_mode):\n'
        '            report.fail_run(\n'
        '                "cannot read %s: the store directory is a symlink" % store\n'
        '            )\n'
        '            return Sweep([], False, 0)',
    )],
    "seeded-copy": [(
        'SEEDED_SKILL_SUBDIRS = ((".agents", "skills"), (".coder", "skills"))',
        'SEEDED_SKILL_SUBDIRS = ()',
    )],
    # since-clip-note takes the window's own disclosure back out. That is the state where the
    # directories a --since clip aged out stayed in the closing line's denominator and joined none
    # of the three figures beside it, so the numbers could not be added together and a store of
    # nothing but aged-out sessions read exactly like an empty one.
    "since-clip-note": [(
        '    if swept.dropped:\n'
        '        report.note(\n'
        '            "dropping %d session directories outside the --since window of %d days;"\n'
        '            " raise --since for the rest" % (swept.dropped, since_days)\n'
        '        )\n',
        '',
    )],
    # rollup-kept-slice puts the child roll-up back onto the --limit slice the table printed, which
    # is the state where the roll-up's denominator moved every time a reader raised --limit and a
    # run that printed no child at all reported a store holding none.
    "rollup-kept-slice": [(
        '    children = [row for row in rows if row.child]',
        '    children = [row for row in kept if row.child]',
    )],
    # silent-store-refusal takes the refusal line out of the arm that could not list the store at
    # all, leaving the bare return: the state where a store this run was refused closed on the same
    # zero-ok summary, on the same quiet streams, and at the same exit 0 as a store with nothing in
    # it, so nothing a caller reads could tell the two apart.
    "silent-store-refusal": [(
        '        except OSError as exc:\n'
        '            report.fail_run("cannot read %s: %s" % (store, exc))\n'
        '            return Sweep([], False, 0)',
        '        except OSError:\n'
        '            return Sweep([], False, 0)',
    )],
}

# A pair that hands the program a linked home the way it took one before the realpath fix has to
# stand without the component walk as well: that walk refuses the very link the pair is about, so
# taking back one half without the other would exercise a program that never ran.
REVERSALS["abspath-home-no-walk"] = REVERSALS["abspath-home"] + REVERSALS["linked-component"]

path, fix = sys.argv[1], sys.argv[2]
pairs = REVERSALS.get(fix)
if pairs is None:
    raise SystemExit("no reverse patch named %r; the table names: %s"
                     % (fix, ", ".join(sorted(REVERSALS))))
text = open(path, encoding="utf-8").read()
for old, new in pairs:
    if old not in text:
        raise SystemExit("%s: the shipped sweeper no longer holds the lines this strip takes back"
                         " out, so the pair would be vacuous: %r" % (fix, old[:72]))
    text = text.replace(old, new, 1)
if text == open(sys.argv[1], encoding="utf-8").read():
    raise SystemExit("%s: the strip changed no byte, so the pair is vacuous" % fix)
open(path, "w", encoding="utf-8").write(text)
RFE_PRECHANGE
}

# assert_ascii <file> - fail with the offending line when <file> carries a byte outside
# printable ASCII or a carriage return.
assert_ascii() {
  local file="${1}"
  if LC_ALL=C grep -q '[^[:print:][:space:]]' "${file}"; then
    echo "non-ASCII byte in ${file}: $(LC_ALL=C grep -n '[^[:print:][:space:]]' "${file}" | head -n 1)" >&2
    return 1
  fi
  if LC_ALL=C grep -q $'\r' "${file}"; then
    echo "carriage return in ${file}: $(LC_ALL=C grep -n $'\r' "${file}" | head -n 1)" >&2
    return 1
  fi
}

# assert_summary_reconciles <out-file> - take the closing line's four numbers off <out-file> and
# fail when the three counts do not add back up to the population they were drawn from. The exact
# numbers are pinned by the test that plants the store; this pins the identity those numbers have to
# satisfy, so a store that produces an outcome no directory held -- a warning billed to a population
# that never counted the entry -- is caught whatever the store looks like. The one outcome none of
# the three counts carries is a --since clip: those directories stay in the closing line's
# denominator and join no figure beside it, so the helper takes that number off the run's own
# `note: dropping N session directories ...` line and adds it back. A window that aged rows out and
# said nothing leaves the four numbers short of the population they name and fails here, which is
# what makes that note part of the contract rather than decoration. It stays a claim about a run
# whose table was not cut down: --limit cuts `ok` to the printed slice, so a caller that passes
# --limit pins its own numbers instead of calling this.
assert_summary_reconciles() {
  local file="${1}" line counts ok warnings failed population aged term
  line="$(tail -n 1 "${file}")"
  counts="$(sed -n \
    's/^summary: \([0-9][0-9]*\) ok, \([0-9][0-9]*\) warnings, \([0-9][0-9]*\) failed (of \([0-9][0-9]*\) session directories considered store-wide.*$/\1 \2 \3 \4/p' \
    "${file}")"
  [[ -n "${counts}" ]] || {
    echo "the closing line of ${file} is not the summary this helper reads: '${line}'" >&2
    return 1
  }
  read -r ok warnings failed population <<<"${counts}"
  # The clip is whatever the run disclosed, not what the caller believes it clipped: a note that
  # named the wrong N would land the sum off the population just as a missing one does.
  aged="$(awk '$0 ~ /^note: dropping [0-9]+ session directories outside the --since window of / {
      sub(/^note: dropping /, ""); sub(/ .*/, ""); print; exit }' "${file}")"
  aged="${aged:-0}"
  term=""
  if ((aged)); then
    term=" + ${aged} aged out by the window"
  fi
  ((ok + warnings + failed + aged == population)) || {
    echo "'${line}' does not reconcile: ${ok} ok + ${warnings} warnings + ${failed} failed${term} is" \
      "$((ok + warnings + failed + aged)), not the ${population} session directories it names" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: the canonical body and the repo-tier link are one file" {
  [[ -f "${SKILL}" ]] || {
    echo "missing ${SKILL}" >&2
    return 1
  }
  [[ -L "${SKILL_LINK}" ]] || {
    echo "${SKILL_LINK} is not a symlink, so the body is duplicated and free to drift" >&2
    return 1
  }
  # readlink -f resolves both sides, so the claim is one source of truth rather than two
  # copies that agree today. Under a runfiles tree the chain walks out to the real checkout,
  # so the aim is matched on its templates/common/ tail rather than on an absolute path, and
  # cmp proves the bytes are the payload's. A link still aimed at the retired skills/ path
  # resolves to nothing here, so it fails as a dangling link rather than as a wrong tail.
  local target
  target="$(readlink -f "${SKILL_LINK}")"
  case "${target}" in
    */templates/common/reflect-and-evolve.SKILL.md) ;;
    *)
      echo "${SKILL_LINK} resolves to ${target}, not to the templates/common/reflect-and-evolve.SKILL.md body" >&2
      return 1
      ;;
  esac
  cmp -s "${SKILL_LINK}" "${SKILL}" || {
    echo "${SKILL_LINK} does not carry the bytes of ${SKILL}" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: frontmatter parses, names the skill, and sells it well enough to fire" {
  python3 -c 'import yaml' >/dev/null 2>&1 || skip "PyYAML is not installed"
  python3 - "${SKILL}" <<'RFE_FRONTMATTER_CHECK'
import sys

import yaml

# The keys Grok Build documents for a skill. Anything else parses, loads, and is then ignored
# by the CLI, which is how an operator's intent silently stops taking effect.
ALLOWED = {
    "name",
    "description",
    "when-to-use",
    "allowed-tools",
    "argument-hint",
    "user-invocable",
    "disable-model-invocation",
    "model",
    "effort",
    "license",
    "compatibility",
    "metadata",
}

path = sys.argv[1]
with open(path, encoding="utf-8") as handle:
    lines = handle.read().splitlines()

if not lines or lines[0] != "---":
    raise SystemExit("%s: line 1 must open the frontmatter with ---" % path)
try:
    end = lines.index("---", 1)
except ValueError:
    raise SystemExit("%s: the frontmatter never closes" % path)

doc = yaml.safe_load("\n".join(lines[1:end]))
if not isinstance(doc, dict):
    raise SystemExit("%s: frontmatter is not a mapping" % path)

undocumented = sorted(set(doc) - ALLOWED)
if undocumented:
    raise SystemExit("%s: undocumented frontmatter keys: %s" % (path, ", ".join(undocumented)))
if doc.get("name") != "reflect-and-evolve":
    raise SystemExit(
        "%s: name must be reflect-and-evolve, got %r" % (path, doc.get("name"))
    )

# Discovery keys off the folder name, but the description is what the model matches on; a
# short one never fires, and the two words a person actually types have to be in it.
description = doc.get("description") or ""
if len(description) <= 200:
    raise SystemExit(
        "%s: description is %d characters, too short to fire" % (path, len(description))
    )
for phrase in ("reflect", "sessions"):
    if phrase not in description.lower():
        raise SystemExit("%s: description does not carry %r" % (path, phrase))

# The operator's own two keys sit under metadata beside author and short-description.
metadata = doc.get("metadata")
if not isinstance(metadata, dict):
    raise SystemExit("%s: metadata must be a mapping, got %r" % (path, type(metadata).__name__))
for key in ("type", "lifecycle"):
    if key not in metadata:
        raise SystemExit("%s: metadata is missing %r" % (path, key))
RFE_FRONTMATTER_CHECK
}

@test "reflect_and_evolve_skill: the body opens as the contract pins it and runs its sections in order" {
  local head h1 line seen=0 last=0 heading
  head="$(body_head "${SKILL}")"
  [[ "${head}" == "<!-- managed-by: evo-t1-coder-stack -->" ]] || {
    echo "the first line after the frontmatter is '${head}', not the stack marker" >&2
    return 1
  }
  h1="$(after_marker "${SKILL}")"
  [[ "${h1}" == "# Reflect and Evolve - Continuous Self-Improvement of the Agent System" ]] || {
    echo "the H1 is '${h1}'" >&2
    return 1
  }
  for heading in "${HEADINGS[@]}"; do
    line="$(heading_line "${SKILL}" "${heading}")"
    [[ -n "${line}" ]] || {
      echo "no heading line for '${heading}'" >&2
      return 1
    }
    ((line > last)) || {
      echo "'${heading}' sits out of order (line ${line} after ${last})" >&2
      return 1
    }
    last="${line}"
    ((seen += 1))
  done
  [[ ${seen} -eq 10 ]] || {
    echo "matched ${seen} of ${#HEADINGS[@]} pinned headings" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: the body names its two reference pages and both exist" {
  local block page
  block="$(section "${SKILL}" "## References")"
  [[ -n "${block}" ]] || {
    echo "no '## References' section in ${SKILL}" >&2
    return 1
  }
  # The two helper pages, spelled the way the body spells them: under the skill's own home,
  # which is where the seed lays them. The tracked sources they are rendered from sit under
  # templates/common/, and the pair below proves the reader is sent somewhere that ships.
  for page in \
    '~/.agents/skills/reflect-and-evolve/references/checklist.md' \
    '~/.agents/skills/reflect-and-evolve/scripts/session_signals.py'; do
    grep -qF -- "${page}" <<<"${block}" || {
      echo "the References section never names ${page}" >&2
      return 1
    }
  done
  [[ -f "${CHECKLIST}" ]] || {
    echo "missing ${CHECKLIST}: the page the body sends a reader to is not there" >&2
    return 1
  }
  [[ -f "${SWEEPER}" ]] || {
    echo "missing ${SWEEPER}: step 1 tells the reader to run a program that is not there" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: the body carries this repo's seams and none of the source text's" {
  # The two stack-specific seams: the change is not done until the gate is green, and the
  # thing a reflection edits is the seed under templates/common/, never the workspace copy.
  grep -qF -- 'bazelisk test //:test-fast' "${SKILL}" || {
    echo "the body never names the gate a reflection has to run" >&2
    return 1
  }
  grep -qF -- 'templates/common/GROK_BUILD_AGENTS.md' "${SKILL}" || {
    echo "the body never names the rulebook seed a reflection edits instead of ~/.grok" >&2
    return 1
  }
  # The body was adapted from a generic skill that told the reader to reach for
  # scripts/init_skill.py and to maintain a changelog. Neither belongs in this repo, and a
  # paste that reverts the adaptation is silent: the sentence still reads fine.
  if grep -qF -- 'init_skill.py' "${SKILL}"; then
    echo "leftover init_skill.py instruction: $(grep -nF 'init_skill.py' "${SKILL}" | head -n 1)" >&2
    return 1
  fi
  local changelog
  changelog="$(grep -in 'changelog' "${SKILL}" |
    grep -vF -- 'first-party `CHANGELOG.md`' |
    grep -vF -- 'previous CHANGELOG entries or improvement notes' || true)"
  # The two surviving lines are the negation (this repo keeps no first-party changelog) and
  # the evidence step that notes a target repo's own entries; anything else is an instruction
  # to write one.
  [[ -z "${changelog}" ]] || {
    echo "leftover changelog instruction: ${changelog}" >&2
    return 1
  }
  grep -qF -- 'first-party `CHANGELOG.md`' "${SKILL}" || {
    echo "the body no longer says this repo keeps no first-party changelog" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: the sweeper prints the pinned shape on the shipped fixture" {
  local scratch rc last i row
  scratch="$(make_scratch)"
  rc="$(sweep "${scratch}" "${FIXTURE}" --repo /r --since "${WINDOW}")"
  [[ "${rc}" -eq 0 ]] || {
    echo "the sweeper exited ${rc} on the shipped fixture" >&2
    cat "${scratch}/err" >&2
    return 1
  }
  [[ -s "${FIXTURE}/sessions/%2Fr/01a1aaaa-0000-7000-8000-000000000001/signals.json" ]] || {
    echo "the fixture session tree is missing under ${FIXTURE}" >&2
    return 1
  }
  local -a lines=()
  mapfile -t lines <"${scratch}/out"
  [[ "${lines[0]:-}" == "== session signals ==" ]] || {
    echo "the first line is '${lines[0]:-}', not '== session signals =='" >&2
    return 1
  }
  # The six readable rows, in score order, each with its ctx cell. The age column is not
  # asserted: it is a function of the wall clock, so pinning it would make this suite rot on
  # the calendar.
  for i in 0 1 2 3 4 5; do
    row="${lines[i + 1]:-}"
    [[ "${row}" == "${ROW_SIDS[i]} ${ROW_TITLES[i]}"* ]] || {
      echo "row $((i + 1)) is '${row}', expected '${ROW_SIDS[i]} ${ROW_TITLES[i]}' (score order)" >&2
      return 1
    }
    [[ "${row}" == *" ${ROW_CTX[i]} "* ]] || {
      echo "row $((i + 1)) (${ROW_SIDS[i]}) does not print ctx ${ROW_CTX[i]}: '${row}'" >&2
      return 1
    }
  done
  # Nothing else prints a row: the unparsable session is a warning that names it, not a crash
  # and not a silence, and it never reaches the table.
  [[ "$(grep -c '^01a1' "${scratch}/out")" -eq ${#ROW_SIDS[@]} ]] || {
    echo "the table printed $(grep -c '^01a1' "${scratch}/out") rows, expected ${#ROW_SIDS[@]}" >&2
    cat "${scratch}/out" >&2
    return 1
  }
  if grep -qE "^${WARNED_SID} " "${scratch}/out"; then
    echo "the unparsable session ${WARNED_SID} printed a table row" >&2
    return 1
  fi
  grep -qF -- "warning: ${WARNED_SID} has no readable signals.json, skipped" "${scratch}/out" || {
    echo "no warning line for the unparsable session ${WARNED_SID}" >&2
    return 1
  }
  last="${lines[-1]:-}"
  [[ "${last}" == "summary: 6 ok, 1 warnings, 0 failed (of 7 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 6 ok, 1 warnings, 0 failed (of 7 session directories considered store-wide)'" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: the checklist's measured line map is the run's real line map" {
  local scratch rc line i row
  # The page tells a reader which line carries what, and it claimed the ranked rows sat at lines
  # 2-4 with `note: reading store ...` at line 5. The store this repo ships holds six readable
  # sessions, so the run puts a data row on line 5 and starts its prose only where the rows stop --
  # a reader who took the page at its word greps a row for the line that names the store the rows
  # came from. Both sides are read here: what the shipped program prints over the shipped store,
  # and the sentence the page prints about it.
  scratch="$(make_scratch)"
  rc="$(sweep "${scratch}" "${FIXTURE}" --repo /r --since "${WINDOW}")"
  [[ "${rc}" -eq 0 ]] || {
    echo "the fixture sweep exited ${rc}" >&2
    cat "${scratch}/err" >&2
    return 1
  }
  # The map below is the unclipped one the page describes; say so rather than pin a shape the run
  # did not take. A --since clip would push the prose down a line and make the page wrong again.
  if grep -q '^note: dropping ' "${scratch}/out"; then
    echo "the run over the shipped fixture clipped its own store, so this map is not the one the" \
      "page describes:" >&2
    cat "${scratch}/out" >&2
    return 1
  fi
  line="$(sed -n '1p' "${scratch}/out")"
  [[ "${line}" == "== session signals ==" ]] || {
    echo "line 1 is '${line}', expected the table header" >&2
    return 1
  }
  for i in 0 1 2 3 4 5; do
    row="$(sed -n "$((i + 2))p" "${scratch}/out")"
    [[ "${row}" == "${ROW_SIDS[i]} ${ROW_TITLES[i]}"* ]] || {
      echo "line $((i + 2)) is '${row}', expected the ranked row '${ROW_SIDS[i]} ${ROW_TITLES[i]}'" >&2
      return 1
    }
  done
  # The prose starts at line 8: the first note the run makes is the one that names its store.
  line="$(sed -n '8p' "${scratch}/out")"
  [[ "${line}" == note:* ]] || {
    echo "line 8 is '${line}', expected the run's prose to start where the six rows stop" >&2
    cat "${scratch}/out" >&2
    return 1
  }
  # The page's claim, in the two fragments the run above pins. Grep rather than a positional read:
  # the page wraps its prose, and a fragment the test reads has to sit inside one line of it.
  grep -qF -- 'lines 2-7 the six ranked rows' "${CHECKLIST}" || {
    echo "the checklist does not put the six ranked rows at lines 2-7:" >&2
    grep -n 'lines 2-' "${CHECKLIST}" >&2
    return 1
  }
  grep -qF -- 'line 8 `note: reading store' "${CHECKLIST}" || {
    echo "the checklist does not put the store note at line 8:" >&2
    grep -n 'note: reading store' "${CHECKLIST}" >&2
    return 1
  }
  # And the claim this test exists to keep out: a page that sends the reader to a data row.
  if grep -qF -- 'lines 2-4 the ranked rows' "${CHECKLIST}"; then
    echo "the checklist still claims the ranked rows stop at line 4:" >&2
    grep -n 'lines 2-4' "${CHECKLIST}" >&2
    return 1
  fi
  # The clip note the page promises, spelled the way the program spells it.
  grep -qF -- 'note: dropping N session directories outside the --since window of D days' \
    "${CHECKLIST}" || {
    echo "the checklist does not name the window's clip note:" >&2
    grep -n 'note: dropping' "${CHECKLIST}" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: --json puts one object per session on stdout and the prose on stderr" {
  local scratch rc
  scratch="$(make_scratch)"
  rc="$(sweep "${scratch}" "${FIXTURE}" --repo /r --since "${WINDOW}" --json)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the sweeper --json exited ${rc} on the shipped fixture" >&2
    cat "${scratch}/err" >&2
    return 1
  }
  python3 - "${scratch}/out" "${scratch}/err" <<'RFE_JSON_CHECK'
import json
import re
import sys

# The row keys, in the order the table prints its columns, plus the two attribution fields that
# --json adds. A renamed key is a silent break for whatever downstream reader greps it out of the
# JSON; model and toolset are what let a reader concentrate failures on one tool or one lane.
KEYS = ["sid", "title", "turns", "tools", "toolfail", "errors", "regen", "compaction", "ctx%",
        "age", "model", "toolset", "subagents"]
# Score order, and the same six rows the table prints. gggg carries no contextWindowUsage key
# in the fixture, so its 25 is the derived percent; eeee carries a literal 0, so its ctx is 0
# and not None. model and toolset are the sanitized attribution: bbbb's fixture tool list carries
# a duplicate, an empty string, and a non-string element, all dropped, leaving the sorted pair.
EXPECTED = {
    "01a1aaaa": ("add grafana dashboards", 40, 180, 4, 1, 2, 1, 72,
                 "agent", ["read_file", "run_terminal_command", "write"]),
    "01a1gggg": ("derive the percent from tokens", 8, 30, 0, 2, 0, 0, 25,
                 "agent-medium", ["grep", "read_file"]),
    "01a1cccc": ("rename the template twin", 12, 60, 1, 0, 0, 0, 30,
                 "agent-xhigh", ["read_file", "search_replace"]),
    "01a1eeee": ("tie recency older", 9, 40, 1, 0, 0, 0, 0,
                 "", []),
    "01a1bbbb": ("fix litellm routing", 6, 20, 0, 0, 1, 0, 11,
                 "agent-explore", ["search_tool", "use_tool"]),
    "01a1ffff": ("refactor the observability exporters and split d..", 20, 90, 0, 0, 0, 0, 5,
                 "agent-swarm", ["read_file", "run_terminal_command"]),
}

out_path, err_path = sys.argv[1], sys.argv[2]
with open(out_path, encoding="utf-8") as handle:
    out_lines = [line for line in handle.read().splitlines() if line.strip()]
with open(err_path, encoding="utf-8") as handle:
    err_text = handle.read()

if len(out_lines) != len(EXPECTED):
    raise SystemExit(
        "%s: expected %d JSON objects, got %d" % (out_path, len(EXPECTED), len(out_lines))
    )

seen = []
for line in out_lines:
    row = json.loads(line)
    if not isinstance(row, dict):
        raise SystemExit("%s: not a JSON object: %s" % (out_path, line))
    extra = sorted(set(row) - set(KEYS))
    missing = sorted(set(KEYS) - set(row))
    if extra or missing:
        raise SystemExit(
            "%s: keys are %s (missing %s, unexpected %s)"
            % (out_path, sorted(row), missing, extra)
        )
    want = EXPECTED.get(row["sid"])
    if want is None:
        raise SystemExit("%s: unexpected sid %r" % (out_path, row["sid"]))
    got = (row["title"], row["turns"], row["tools"], row["toolfail"], row["errors"],
           row["regen"], row["compaction"], row["ctx%"], row["model"], row["toolset"])
    if got != want:
        raise SystemExit(
            "%s: %s carries %r, expected %r" % (out_path, row["sid"], got, want))
    # No fixture tool set names the spawn tool, so every row reports a session that ran alone.
    if row["subagents"] != 0:
        raise SystemExit("%s: %s reports subagents %r over a fixture tool set that spawns"
                         " nothing: %r" % (out_path, row["sid"], row["subagents"], row["toolset"]))
    if not re.fullmatch(r"\d+[mhd]", row["age"]):
        raise SystemExit("%s: %s has age %r, not a coarse m/h/d token"
                         % (out_path, row["sid"], row["age"]))
    seen.append(row["sid"])

if seen != list(EXPECTED):
    raise SystemExit("%s: rows came back %r, expected score order %r"
                     % (out_path, seen, list(EXPECTED)))

# stdout stays machine-readable: neither the warning nor the summary may appear in it.
for line in out_lines:
    if line.startswith(("summary:", "warning:", "note:", "error:")):
        raise SystemExit("%s: prose reached stdout: %s" % (out_path, line))
if "warning: 01a1dddd has no readable signals.json, skipped" not in err_text:
    raise SystemExit("%s: the warning for the unparsable session is not on stderr" % err_path)
if "summary: 6 ok, 1 warnings, 0 failed (of 7 session directories considered store-wide)" not in err_text:
    raise SystemExit("%s: the summary line is not on stderr" % err_path)
RFE_JSON_CHECK
}

@test "reflect_and_evolve_skill: the --json model and toolset are sanitized, deduped, sorted and capped" {
  local tree home scratch rc
  # The fixture pins the ordinary attribution; this probe builds an adversarial session under
  # BATS_TEST_TMPDIR to exercise the branches a tidy store never hits: a control character and an
  # over-long model id, a tool list carrying duplicates, an over-long name, whitespace, empty and
  # non-string elements and more valid names than the cap allows, and a title carrying an accent,
  # a CJK run and the U+2028 separator. The title case is the one a real store ships and the
  # committed fixture never does: without the sanitizer's ASCII fold it prints raw UTF-8 on the
  # table, so both streams are measured here rather than assumed from the fixture.
  tree="${BATS_TEST_TMPDIR}/attrib"
  home="${tree}/home"
  scratch="$(make_scratch)"
  python3 - "${home}" <<'RFE_ATTRIB_FIXTURE'
import json
import os
import sys

home = sys.argv[1]
sess = os.path.join(home, "sessions", "%2Fr",
                    "01a1zzzz-0000-7000-8000-000000000009")
os.makedirs(sess, exist_ok=True)
with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
    # 58 raw characters, over the 48-char title cap, so the fold and the cap cannot swap order
    # without changing the printed row: capping first would fold to 120 characters and let
    # render_row truncate the row's counters away.
    json.dump({"generated_title": "attribution " + "\u4f60\u597d" * 20 + " probe",
               "last_active_at": "2026-11-19T09:00:00.000000Z",
               "num_messages": 5, "current_model_id": "agent",
               "git_root_dir": "/r"}, fh)
tools = (["caf\u00e9_tool", "a" * 50, "a" * 50, "", "   ", 7, None, "\t"]
         + ["t%02d" % i for i in range(40)])
with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
    json.dump({"turnCount": 5, "toolCallCount": 10, "toolFailureCount": 3,
               "errorCount": 0, "regenerationCount": 0, "compactionCount": 0,
               "contextWindowUsage": 40,
               "primaryModelId": "agent\t\u00e9" + "m" * 60,
               "toolsUsed": tools}, fh)
RFE_ATTRIB_FIXTURE
  rc="$(sweep "${scratch}" "${home}" --repo /r --json)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the attribution probe exited ${rc}" >&2
    cat "${scratch}/err" >&2
    return 1
  }
  local prc
  prc="$(sweep "${scratch}/plain" "${home}" --repo /r)"
  [[ "${prc}" -eq 0 ]] || {
    echo "the attribution probe's plain run exited ${prc}" >&2
    cat "${scratch}/plain/err" >&2
    return 1
  }
  python3 - "${scratch}/out" "${scratch}/plain/out" "${scratch}/plain/err" <<'RFE_ATTRIB_CHECK'
import json
import re
import sys

rows = [json.loads(line) for line in open(sys.argv[1], encoding="utf-8") if line.strip()]
if len(rows) != 1:
    raise SystemExit("expected one probe row, got %d" % len(rows))
row = rows[0]

# The model label: the tab collapses to a space, the accent becomes its \xNN escape, and the run
# past 40 is cut. The escaped text is pinned because --json is ASCII from json.dumps whatever the
# sanitizer does, so an ASCII-only check could not see this field's fold go missing.
want_model = "agent \\xe9" + "m" * 30
if row["model"] != want_model:
    raise SystemExit("model is %r, expected %r" % (row["model"], want_model))

# The tool set: only strings survive; empty and whitespace-only are dropped; the 50-character
# name is truncated to 40 and sorts first; the accented name is folded, deduped and sorted into
# place; and the sorted set is capped at 32, so t30 onward is cut while a*40 and the folded
# caf\xe9_tool stay. The fixture spells that name \u00e9 on purpose: Python would read \u00ea as
# the next codepoint and fold it differently, so a slipped digit changes the pin, not the row.
ts = row["toolset"]
want = ["a" * 40, "caf\\xe9_tool"] + ["t%02d" % i for i in range(30)]
if ts != want:
    raise SystemExit("toolset is %r, expected %r" % (ts, want))
if len(ts) != 32:
    raise SystemExit("the tool set is %d entries, expected the 32-entry cap" % len(ts))
if sorted(ts) != ts or len(set(ts)) != len(ts):
    raise SystemExit("the tool set is not sorted-and-unique: %r" % (ts,))
if any(len(t) > 40 or re.search(r"[\x00-\x1f\x7f]", t) or not t for t in ts):
    raise SystemExit("a tool name escaped the sanitizer: %r" % (ts,))

# The title: 58 raw characters of CJK, folded then capped, so the printed value is exactly the
# three pairs that fit 48 folded characters plus the ellipsis. Capping first would fold to 120
# characters and render_row would then truncate the row's counters away, which is why the value is
# pinned rather than just screened.
title = row["title"]
want_title = "attribution " + "\\u4f60\\u597d" * 3 + ".."
if title != want_title:
    raise SystemExit("title is %r, expected %r (fold then cap, %d chars)"
                     % (title, want_title, len(want_title)))
if any(ord(ch) > 127 for ch in title) or re.search(r"[\x00-\x1f\x7f]", title):
    raise SystemExit("the title reached --json unescaped: %r" % title)

for label, path in (("the table's stdout", sys.argv[2]), ("the table's stderr", sys.argv[3])):
    raw = open(path, "rb").read()
    stray = [b for b in raw if b > 127 or b == 127 or (b < 32 and b != 10)]
    if stray:
        raise SystemExit("%s carries %d bytes outside printable ASCII: %r"
                         % (label, len(stray), raw[:160]))
if b"attribution \\u4f60\\u597d\\u4f60\\u597d" not in open(sys.argv[2], "rb").read():
    raise SystemExit("the table did not print the folded title at all")
RFE_ATTRIB_CHECK
}

@test "reflect_and_evolve_skill: an astral label is cut on whole escapes and cannot splice a line" {
  # Two shapes a store can hold that a plain ASCII scan cannot see through. An astral character
  # folds to a ten-character \U0001f600 escape, so a cap taken from the folded text can leave half
  # of one behind, and a control character in a value can end the line early and put a row on the
  # stream that no session wrote. Both come from here: the model label and one tool name are
  # pinned character by character at the boundary, and a --repo carrying a newline is checked for
  # the line its own note would otherwise become.
  local scratch home rc irc
  scratch="$(make_scratch)"
  home="${scratch}/home"
  python3 - "${home}" <<'RFE_ASTRAL_FIXTURE'
import json
import os
import sys

home = sys.argv[1]
sess = os.path.join(home, "sessions", "%2Fr",
                    "01a1qqqq-0000-7000-8000-000000000007")
os.makedirs(sess, exist_ok=True)
with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
    json.dump({"generated_title": "astral probe",
               "last_active_at": "2026-11-18T09:00:00.000000Z",
               "num_messages": 4, "current_model_id": "agent",
               "git_root_dir": "/r"}, fh)
with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
    json.dump({"turnCount": 4, "toolCallCount": 9, "toolFailureCount": 2,
               "errorCount": 0, "regenerationCount": 0, "compactionCount": 0,
               "contextWindowUsage": 25,
               # 35 raw characters whose folded form is 47: a cap taken after the fold would
               # keep the first four characters of the astral escape and print them alone.
               "primaryModelId": "agent \u00e9" + "m" * 27 + "\U0001F600",
               # Eight astral characters fold to 80, so exactly four survive, whole.
               "toolsUsed": ["\U0001F600" * 8, "ok_tool"]}, fh)
RFE_ASTRAL_FIXTURE
  rc="$(sweep "${scratch}" "${home}" --repo /r --json)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the astral probe exited ${rc}" >&2
    cat "${scratch}/err" >&2
    return 1
  }
  # The same tree swept for a repository whose name carries a newline. The store lookup misses,
  # and the note that names the repository back is the one line a spliced value could become.
  irc="$(sweep "${scratch}/nl" "${home}" --repo $'/r\nINJECTED-LINE')"
  [[ "${irc}" -eq 0 ]] || {
    echo "the newline probe exited ${irc}" >&2
    cat "${scratch}/nl/err" >&2
    return 1
  }
  python3 - "${scratch}/out" "${scratch}/nl/out" <<'RFE_ASTRAL_CHECK'
import json
import re
import sys

rows = [json.loads(line) for line in open(sys.argv[1], encoding="utf-8") if line.strip()]
if len(rows) != 1:
    raise SystemExit("expected one astral probe row, got %d" % len(rows))
row = rows[0]

want_model = "agent \\xe9" + "m" * 27
if row["model"] != want_model:
    raise SystemExit("model is %r (%d chars), expected %r: the cap cut mid-escape"
                     % (row["model"], len(row["model"]), want_model))
if row["toolset"] != ["\\U0001f600" * 4, "ok_tool"]:
    raise SystemExit("toolset is %r, expected four whole astral escapes then ok_tool"
                     % (row["toolset"],))
if any(re.search(r"\\U0001f60$", t) or t.endswith("\\") for t in row["toolset"]):
    raise SystemExit("a tool name ends inside an escape: %r" % (row["toolset"],))

json_text = open(sys.argv[1], encoding="utf-8").read()
if len([ln for ln in json_text.splitlines() if ln.strip()]) != 1:
    raise SystemExit("the --json stream is not the one row: %r" % json_text)

# The prose rides stdout outside --json, so the note the repository name feeds is on the same
# stream the table would have used.
nl_text = open(sys.argv[2], encoding="utf-8").read()
if "no sessions for /r INJECTED-LINE" not in nl_text:
    raise SystemExit("the newline probe's note did not collapse the control character: %r"
                     % nl_text)
for label, path in (("the --json stream", sys.argv[1]),
                    ("the newline probe's stdout", sys.argv[2])):
    lines = [ln for ln in open(path, encoding="utf-8").read().splitlines() if ln.strip()]
    if any(ln.strip() == "INJECTED-LINE" for ln in lines):
        raise SystemExit("%s carries a spliced line of its own: %r" % (label, lines))
    stray = [b for b in open(path, "rb").read() if b > 127 or b == 127 or (b < 32 and b != 10)]
    if stray:
        raise SystemExit("%s carries %d bytes outside printable ASCII: %r"
                         % (label, len(stray), stray[:12]))
RFE_ASTRAL_CHECK
}

@test "reflect_and_evolve_skill: an all-empty attribution says stale payload, a partial one stays quiet" {
  # Both attribution columns come from store fields the CLI only started writing recently, and the
  # copy in a skill home is written absent-only, so a workspace booted before them reads every lane
  # empty. Exit 0 plus a clean-looking ranking is then the shape of a stale payload and of a store
  # that genuinely recorded nothing, and only the run can tell them apart, so it names the case it
  # can see and keeps quiet on the other: one session that recorded a tool is the store's answer.
  local scratch home rc prc
  scratch="$(make_scratch)"
  home="${scratch}/home"
  make_session "${home}" 01a1aaaa "quiet one" 4 8 1 0 0 0 20 \
    "2026-11-18T09:00:00.000000Z" >/dev/null
  make_session "${home}" 01a1bbbb "quiet two" 3 5 0 0 0 0 10 \
    "2026-11-17T09:00:00.000000Z" >/dev/null
  rc="$(sweep "${scratch}" "${home}" --repo /r --json)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the all-empty sweep exited ${rc}" >&2
    cat "${scratch}/err" >&2
    return 1
  }
  grep -qF -- 'no session recorded a lane or a tool set' "${scratch}/err" || {
    echo "the all-empty sweep printed no stale-payload note:" >&2
    cat "${scratch}/err" >&2
    return 1
  }
  # The note belongs on stderr beside the summary, never in the stream a reader pipes to a
  # ranking: stdout still holds exactly the two rows.
  [[ "$(grep -c . "${scratch}/out")" -eq 2 ]] || {
    echo "the all-empty sweep put prose in the --json stream:" >&2
    cat "${scratch}/out" >&2
    return 1
  }
  # Truncation is not staleness: cutting the table to one row leaves an all-empty table on the
  # terminal, and a store that recorded nothing anywhere still has to be called stale at that
  # limit, so the rule reads the rows the sweep took rather than the rows it printed.
  local lrc
  lrc="$(sweep "${scratch}/limited" "${home}" --repo /r --json --limit 1)"
  [[ "${lrc}" -eq 0 ]] || {
    echo "the limited all-empty sweep exited ${lrc}" >&2
    cat "${scratch}/limited/err" >&2
    return 1
  }
  grep -qF -- 'no session recorded a lane or a tool set' "${scratch}/limited/err" || {
    echo "a --limit cut silenced the stale-payload note on an all-empty store:" >&2
    cat "${scratch}/limited/err" >&2
    return 1
  }
  # One session that did record a tool set is a store that had lanes, and the note has to go.
  local rec
  rec="$(make_session "${home}" 01a1cccc "recorded" 2 3 0 0 0 0 5 \
    "2026-11-16T09:00:00.000000Z")"
  python3 - "${rec}/signals.json" <<'RFE_STALE_PIN' || return 1
import json
import sys

path = sys.argv[1]
doc = json.load(open(path, encoding="utf-8"))
doc["toolsUsed"] = ["read_file"]
json.dump(doc, open(path, "w", encoding="utf-8"))
RFE_STALE_PIN
  prc="$(sweep "${scratch}/second" "${home}" --repo /r --json)"
  [[ "${prc}" -eq 0 ]] || {
    echo "the partial sweep exited ${prc}" >&2
    cat "${scratch}/second/err" >&2
    return 1
  }
  if grep -qF -- 'no session recorded a lane or a tool set' "${scratch}/second/err"; then
    echo "the partial sweep called a store with a recorded tool set stale" >&2
    cat "${scratch}/second/err" >&2
    return 1
  fi
  grep -qF -- '"toolset": ["read_file"]' "${scratch}/second/out" || {
    echo "the partial sweep lost the tool set it was given:" >&2
    cat "${scratch}/second/out" >&2
    return 1
  }
  # And the same truncation over a store that did record a lane must stay quiet even though the
  # one row it prints carries nothing: the highest-scoring session here is one of the quiet two.
  local prc2
  prc2="$(sweep "${scratch}/limited2" "${home}" --repo /r --json --limit 1)"
  [[ "${prc2}" -eq 0 ]] || {
    echo "the limited partial sweep exited ${prc2}" >&2
    cat "${scratch}/limited2/err" >&2
    return 1
  }
  grep -q '^{"sid": "01a1aaaa"' "${scratch}/limited2/out" || {
    echo "the limited partial sweep printed the wrong row, so the pin below proves nothing:" >&2
    cat "${scratch}/limited2/out" >&2
    return 1
  }
  if grep -qF -- 'no session recorded a lane or a tool set' "${scratch}/limited2/err"; then
    echo "a --limit cut called a store with a recorded lane stale:" >&2
    cat "${scratch}/limited2/err" >&2
    return 1
  fi
}

@test "reflect_and_evolve_skill: the checklist's ranking commands run and rank tools and lanes" {
  local scratch rc
  # The triage bullet tells a reader to copy two commands out of the page: the tool ranking, and,
  # after one documented swap of the inner loop, the lane ranking. A sentence that reads like a
  # command and does not run costs a reflection run its step-1 evidence, so both programs are
  # lifted out of the prose here and executed against the fixture rows. The swap text is read off
  # the page as well, so wording that stops naming two interchangeable expressions goes red too.
  scratch="$(make_scratch)"
  rc="$(sweep "${scratch}" "${FIXTURE}" --repo /r --json)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the sweeper --json exited ${rc} on the shipped fixture" >&2
    cat "${scratch}/err" >&2
    return 1
  }
  # A row the store could not have written honestly: failures recorded against no calls at all.
  # The page tells the ranking to drop it, because max(c,1) would otherwise divide by one and put
  # a 900.0% ghost tool at the top of the table a reflection run is told to trust, and would charge
  # its failures to agent, which the pinned lane table below would silently absorb.
  # Built by concatenation, not by three printf arguments: printf takes one line per argument, and
  # a continuation between two quoted fragments separates them, which would append three lines of
  # invalid JSON and fail on the load rather than on the ranking this test is about.
  local corrupt='{"sid": "01a1dead", "title": "corrupt row", "turns": 1, "tools": 0,'
  corrupt+='"toolfail": 9, "errors": 0, "regen": 0, "compaction": 0, "ctx%": 0, "age": "1d",'
  corrupt+='"model": "agent", "toolset": ["ghost_tool"]}'
  printf '%s\n' "${corrupt}" >>"${scratch}/out"
  python3 - "${CHECKLIST}" "${scratch}/out" <<'RFE_RANK_CHECK'
import ast
import json
import re
import shlex
import subprocess
import sys

checklist_path, rows_path = sys.argv[1], sys.argv[2]
page = open(checklist_path, encoding="utf-8").read()

# The path the page tells the reader to dump the rows to, and the one backticked command the page
# is written in. The executed copy reads the fixture rows instead of that path.
DUMP = "/tmp/reflect-and-evolve/signals.json"
found = re.findall(r"`(python3 -c '.*" + re.escape(DUMP) + r")`", page)
if len(found) != 1:
    raise SystemExit("the checklist carries %d ranking commands, expected exactly 1" % len(found))
tool_cmd = found[0]

swap = re.search(r"`(for t in [^`]+)`\s+for\s+`(for t in [^`]+)`", page)
if not swap:
    raise SystemExit("the checklist no longer names the loop it swaps and the loop it swaps in")
from_expr, to_expr = swap.group(1), swap.group(2)
if tool_cmd.count(from_expr) != 1:
    raise SystemExit("the ranking command carries the loop the swap names %d times, expected 1"
                     % tool_cmd.count(from_expr))
lane_cmd = tool_cmd.replace(from_expr, to_expr).replace(DUMP, rows_path)
tool_cmd = tool_cmd.replace(DUMP, rows_path)

# The page is documentation and this next step hands what it lifts to a shell, so the program is
# screened before it runs: a docs edit must not be able to turn //:test-fast into a runner for
# whatever the page happens to print. Parse it, then refuse anything the documented one-liner does
# not use. This is a deny-list around a shape, not a sandbox: it is written to refuse the specific
# escapes that would make a docs edit into code execution -- reaching into a module's guts, reading
# or writing a file the sanctioned dump path is not, and the reflective builtins -- and the
# SCREEN_REFUSALS table below feeds it exactly those programs, so the screen is tested rather than
# trusted. The page itself stays tracked and reviewable, which is why screening beats embedding.
ALLOWED_IMPORTS = {"json", "collections", "sys"}
# The only attribute each allowed module may be reached through. The documented program touches
# defaultdict, loads and argv and nothing else, so sys.modules is not the shape being allowed.
ALLOWED_MODULE_ATTRS = {"sys": {"argv"}, "json": {"loads"}, "collections": {"defaultdict"}}
# The one dunder the documented program uses (a defaultdict is written through it by hand because
# the comprehension cannot assign). Every other underscore-leading attribute is a path to guts.
ALLOWED_DUNDERS = {"__setitem__"}
FORBIDDEN_NAMES = {"os", "subprocess", "builtins", "__builtins__", "importlib", "shutil", "socket",
                   "pathlib", "pickle", "marshal", "ctypes", "threading", "multiprocessing"}
FORBIDDEN_CALLS = {"eval", "exec", "compile", "__import__", "globals", "locals", "vars",
                   "getattr", "setattr", "delattr", "input", "breakpoint"}


# The three tokens a page command may not vary, and the characters none of them may carry. The
# program is quoted, so an operator inside it is Python text; these three reach execve as they
# stand, so a page edit must not be able to hide a second command in one of them.
SHELL_METACHARS = ";|&<>()`$*{}\\\n\r"


def screen_argv(label, argv):
    """Screen one argv the page would hand to a shell: the documented shape, then its program.

    The shape is checked first, and the three tokens the shape pins are then screened for shell
    operators, so neither a second argument nor a metacharacter survives: the command has to be
    exactly `python3 -c <program> <path>`, and only <program> is parsed as Python.
    """
    if len(argv) != 4 or argv[0] != "python3" or argv[1] != "-c":
        raise SystemExit("the %s ranking command is %r, expected 'python3 -c <program> <path>'"
                         % (label, argv[:4]))
    for index in (0, 1, 3):
        hit = sorted(set(argv[index]) & set(SHELL_METACHARS))
        if hit:
            raise SystemExit("the %s ranking command's argv[%d] is %r, carrying shell operator %r"
                             % (label, index, argv[index], hit))
    program = argv[2]
    try:
        tree = ast.parse(program, mode="exec")
    except SyntaxError as exc:
        raise SystemExit("the %s ranking command does not parse: %s" % (label, exc))
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            roots = sorted(alias.name.split(".")[0] for alias in node.names)
            if not set(roots) <= ALLOWED_IMPORTS:
                raise SystemExit("the %s ranking command imports %s, not just %s"
                                 % (label, roots, sorted(ALLOWED_IMPORTS)))
        elif isinstance(node, ast.ImportFrom):
            raise SystemExit("the %s ranking command uses a from-import" % label)
        elif isinstance(node, ast.Name) and node.id in FORBIDDEN_NAMES:
            raise SystemExit("the %s ranking command names %r" % (label, node.id))
        elif isinstance(node, ast.Attribute):
            root = node.value
            while isinstance(root, ast.Attribute):
                root = root.value
            if isinstance(root, ast.Name) and root.id in FORBIDDEN_NAMES:
                raise SystemExit("the %s ranking command reaches into %r" % (label, root.id))
            if node.attr.startswith("_") and node.attr not in ALLOWED_DUNDERS:
                raise SystemExit("the %s ranking command reads the private attribute %r"
                                 % (label, node.attr))
            if (isinstance(root, ast.Name) and root.id in ALLOWED_MODULE_ATTRS
                    and node.attr not in ALLOWED_MODULE_ATTRS[root.id]):
                raise SystemExit("the %s ranking command reaches for %s.%s, beyond the documented"
                                 " shape" % (label, root.id, node.attr))
        elif isinstance(node, ast.Call):
            if isinstance(node.func, ast.Name) and node.func.id in FORBIDDEN_CALLS:
                raise SystemExit("the %s ranking command calls %r" % (label, node.func.id))
            # open() is the one built-in the program needs, and only on the rows file it was
            # handed as argv: that is what keeps a page edit from reading any other path.
            if isinstance(node.func, ast.Name) and node.func.id == "open":
                arg = node.args[0] if node.args else None
                ok = (isinstance(arg, ast.Subscript)
                      and isinstance(arg.value, ast.Attribute)
                      and arg.value.attr == "argv"
                      and isinstance(arg.value.value, ast.Name)
                      and arg.value.value.id == "sys")
                if not ok:
                    raise SystemExit("the %s ranking command opens something other than"
                                     " sys.argv[...]" % label)


def screen_program(label, command):
    """Screen one backticked page command as the reader would copy it: shape, quoting, program."""
    if len(command) > 1200:
        raise SystemExit("the %s ranking command is %d chars, past the documented shape"
                         % (label, len(command)))
    try:
        argv = shlex.split(command)
    except ValueError as exc:
        raise SystemExit("the %s ranking command is not quotable shell: %s" % (label, exc))
    screen_argv(label, argv)


screen_program("tools", tool_cmd)
screen_program("lanes", lane_cmd)

# The screen is a claim about what it refuses, so it is fed what it must refuse. Each program here
# is a page-shaped command a docs edit could have left behind: the sanctioned dump path makes
# them all look like the documented shape from a distance, and the only thing between them and
# subprocess is this function.
SCREEN_REFUSALS = (
    ("a module reached through sys", "import sys\nos = sys.modules['os']\n"),
    ("a file that is not the dump path", "print(open('/etc/passwd').read())\n"),
    ("a write", "open('/tmp/evo-t1-screen-probe', 'w').write('x')\n"),
    ("a reflective builtin", "print(getattr(json, 'loads'))\n"),
    ("a private attribute", "print(json.__loader__)\n"),
    ("an import of a process module", "import subprocess\nprint(1)\n"),
    ("a from-import", "from os import getcwd\nprint(1)\n"),
)
for name, program in SCREEN_REFUSALS:
    try:
        screen_argv("screen-probe(%s)" % name, ["python3", "-c", program, "/tmp/x"])
    except SystemExit:
        continue
    raise SystemExit("the screen accepted %s: %r" % (name, program))

# The shape and the operator rules are claims of their own, and the programs above all arrive in
# the sanctioned four-token shape, so nothing above would notice the shape gate or the operator
# check being removed. These arrive as argv, which is what the refusal has to be measured on.
SCREEN_SHAPE_REFUSALS = (
    ("a second argument", ["python3", "-c", "print(1)\n", "/tmp/x", "extra"]),
    ("a different interpreter", ["python3.12", "-c", "print(1)\n", "/tmp/x"]),
    ("a missing -c", ["python3", "rank.py", "/tmp/x"]),
    ("a path carrying a command separator",
     ["python3", "-c", "print(1)\n", "/tmp/x;id>/tmp/evo-t1-screen-probe"]),
    ("a path carrying a substitution", ["python3", "-c", "print(1)\n", "/tmp/$(id)"]),
    ("a path carrying a redirect", ["python3", "-c", "print(1)\n", "/tmp/x>/tmp/evo-t1-probe"]),
)
for name, argv in SCREEN_SHAPE_REFUSALS:
    try:
        screen_argv("shape-probe(%s)" % name, list(argv))
    except SystemExit:
        continue
    raise SystemExit("the screen accepted %s: %r" % (name, argv))

# Prove the appended row landed before trusting the two tables below: a fixture append that wrote
# nothing would leave both rankings matching EXPECTED on its own, and the zero-call guard this
# test exists to pin would go untested.
rows = [json.loads(line) for line in open(rows_path, encoding="utf-8") if line.strip()]
if len(rows) != 7:
    raise SystemExit("the rows file carries %d rows, expected the 6 fixture rows plus the "
                     "zero-call row" % len(rows))
if not any(r.get("sid") == "01a1dead" and r["tools"] == 0 and r["toolfail"] == 9
           and r.get("toolset") == ["ghost_tool"] for r in rows):
    raise SystemExit("the zero-call row did not land in the rows file: %r"
                     % [r.get("sid") for r in rows])

# The fixture's six sessions: 01a1aaaa carries toolfail 4 over 180 calls on
# read_file/run_terminal_command/write, 01a1cccc 1 over 60 on read_file/search_replace, and
# 01a1eeee 1 over 40 with no recorded lane and no tool at all, which is what puts "?" on top of
# the lane table and off the tool table.
EXPECTED = {
    "tools": [("write", 2.2), ("search_replace", 1.7), ("run_terminal_command", 1.5),
              ("read_file", 1.4), ("grep", 0.0), ("search_tool", 0.0), ("use_tool", 0.0)],
    "lanes": [("?", 2.5), ("agent", 2.2), ("agent-xhigh", 1.7), ("agent-explore", 0.0),
              ("agent-medium", 0.0), ("agent-swarm", 0.0)],
}

for label, cmd in (("tools", tool_cmd), ("lanes", lane_cmd)):
    if cmd.count(DUMP):
        raise SystemExit("the %s command still reads the fixed /tmp dump path" % label)
    # The screen pinned this to `python3 -c <program> <path>`, so it goes straight to execve: no
    # shell sits between a page edit and the run, which is what makes the operator rule above a
    # belt rather than the only barrier.
    run = subprocess.run(shlex.split(cmd), shell=False, capture_output=True, text=True)
    if run.returncode != 0:
        raise SystemExit("the %s ranking command exited %d: %s"
                         % (label, run.returncode, run.stderr.strip()[:200]))
    try:
        got = ast.literal_eval(run.stdout.strip())
    except (SyntaxError, ValueError) as exc:
        raise SystemExit("the %s ranking command printed %r, not a table: %s"
                         % (label, run.stdout[:200], exc))
    if got != EXPECTED[label]:
        raise SystemExit("the %s ranking printed %r, expected %r (the zero-call row leaked, or "
                         "the swap no longer matches the page)" % (label, got, EXPECTED[label]))
    if any(name == "ghost_tool" for name, _ in got):
        raise SystemExit("the %s ranking carried the zero-call row's tool" % label)
RFE_RANK_CHECK
}

@test "reflect_and_evolve_skill: the checklist and the sweeper name the canonical sweeper path, never the retired skills/ one" {
  # The tiering refactor moved the program to templates/common/. A reader who copies a stale
  # `skills/reflect-and-evolve/scripts/session_signals.py` hits "No such file" and burns turns
  # rediscovering the path. That tail is a real path in exactly two spellings, the managed copies
  # the seeder lays down under ~/.agents/skills/ and ~/.coder/skills/; any other prefix, including
  # ./skills/, ~/skills/ and $HOME/skills/, is the deleted top-level directory. A grep anchored on
  # "not a slash" misses those three, so the rule is stated on what may precede it.
  local file
  for file in "${CHECKLIST}" "${SWEEPER}"; do
    python3 - "${file}" <<'RFE_PATH_CHECK' || return 1
import sys

path = sys.argv[1]
RETIRED = "skills/reflect-and-evolve/scripts/session_signals.py"
MANAGED = ("/.agents/", "/.coder/")

# Screen the screen first. A rule that only ever sees text it was written for cannot fail, so the
# two spellings that decide it are run through it here: the managed home the seeder lays down, and
# a directory whose name merely ends in the same characters, which is what a suffix that forgot the
# separator accepts.
MANAGED_TAIL = tuple(prefix + RETIRED for prefix in MANAGED)
for probe, allowed in (("copy the managed ~/.agents/" + RETIRED, True),
                       ("copy the managed ~/.coder/" + RETIRED, True),
                       ("copy it from my.agents/" + RETIRED, False),
                       ("copy it from my.coder/" + RETIRED, False),
                       ("copy it from skills/" + RETIRED, False)):
    answer = probe.endswith(MANAGED_TAIL)
    if answer != allowed:
        raise SystemExit("the managed-prefix rule answered %s, expected %s, for: %s"
                         % (answer, allowed, probe[:40] + "..."))

offenders = []
for lineno, line in enumerate(open(path, encoding="utf-8"), 1):
    start = 0
    while True:
        at = line.find(RETIRED, start)
        if at < 0:
            break
        if not line[:at].endswith(MANAGED):
            offenders.append("%d: %s" % (lineno, line.strip()[:100]))
        start = at + 1
if offenders:
    raise SystemExit("%s names the retired sweeper path outside a managed home:\n  %s"
                     % (path, "\n  ".join(offenders)))
RFE_PATH_CHECK
  done
  grep -qF -- 'python3 templates/common/reflect-and-evolve.session_signals.py' "${CHECKLIST}" || {
    echo "the checklist never names the canonical templates/common/ sweeper path" >&2
    return 1
  }
  grep -qE '^# Canonical source: templates/common/reflect-and-evolve\.session_signals\.py' \
    "${SWEEPER}" || {
    echo "the sweeper's canonical-source header does not name templates/common/" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: the sweeper carries the stack marker a reseed needs to replace it" {
  # The sweeper is stack-owned and the boot body writes it absent-only, so the copy already sitting
  # in a skill home only changes when seed-dev-env recognises it as the stack's own, and that
  # recognition is the marker. A sweeper that ships without one keeps every booted workspace on
  # the old program: the checklist's ranking step then reads a field the old program never printed
  # and comes back an empty table with exit 0, which reads as "no failures" rather than "stale".
  grep -qF -- 'managed-by: evo-t1-coder-stack' "${SWEEPER}" || {
    echo "the sweeper carries no stack marker, so a seeded copy can never be refreshed" >&2
    return 1
  }
  # The marker is only half the repair. The other half is the CLI that overwrites a user-owned
  # copy, and a reader who is staring at an empty lane table has to be pointed at it from the page
  # they were already told to read, and from the roster entry that told them the command exists.
  local where
  for where in "${CHECKLIST}" "${DOC_PAGE}"; do
    grep -qF -- 'refresh-configs -- --force --home "$HOME"' "${where}" || {
      echo "$(basename "${where}") never names the reseed that replaces a stale seeded copy" >&2
      echo "  expected the form that lands inside a workspace: --force --home \"\$HOME\"" >&2
      return 1
    }
  done
  # And the note the current program prints is quoted in that page: the two strings have to agree,
  # or the roster describes a note no run ever prints.
  local note='no session recorded a lane or a tool set'
  for where in "${SWEEPER}" "${CHECKLIST}" "${DOC_PAGE}"; do
    grep -qF -- "${note}" "${where}" || {
      echo "$(basename "${where}") does not carry the stale-payload note '${note}'" >&2
      return 1
    }
  done
}

@test "reflect_and_evolve_skill: a table row pins every counter in the column it belongs to" {
  local scratch rc
  scratch="$(make_scratch)"
  rc="$(sweep "${scratch}" "${FIXTURE}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the plain run exited ${rc}" >&2
    cat "${scratch}/err" >&2
    return 1
  }
  python3 - "${scratch}/out" <<'RFE_COLUMN_CHECK'
import re
import sys

# The pinned column layout: one width per column (8, 48, 5, 6, 8, 6, 5, 10, 5, 4), each cell
# padded to its width and the columns joined by a single space. Offsets are (start, width) into
# the rendered line, so a counter that moved columns fails even when the row still carries the
# right numbers. They are spelled out here rather than read out of the script on purpose: a
# layout change should be a decision made twice.
COLS = (("sid", 0, 8), ("title", 9, 48), ("turns", 58, 5), ("tools", 64, 6),
        ("toolfail", 71, 8), ("errors", 80, 6), ("regen", 87, 5),
        ("compaction", 93, 10), ("ctx%", 104, 5))

# sid, title, turns, tools, toolfail, errors, regen, compaction, ctx%: the whole row but the
# age, which moves with the clock. The truncated ffff title overruns its column by the two dots
# and is pinned by its own claim below, so it is not listed here.
ROWS = [
    ("01a1aaaa", "add grafana dashboards", "40", "180", "4", "1", "2", "1", "72%"),
    ("01a1gggg", "derive the percent from tokens", "8", "30", "0", "2", "0", "0", "25%"),
    ("01a1cccc", "rename the template twin", "12", "60", "1", "0", "0", "0", "30%"),
    ("01a1eeee", "tie recency older", "9", "40", "1", "0", "0", "0", "0%"),
    ("01a1bbbb", "fix litellm routing", "6", "20", "0", "0", "1", "0", "11%"),
]

path = sys.argv[1]
with open(path, encoding="utf-8") as handle:
    lines = [line for line in handle.read().splitlines() if line.strip()]

if lines[:1] != ["== session signals =="]:
    raise SystemExit("%s: the run printed no table header" % path)
rows = lines[1:1 + len(ROWS)]
if len(rows) != len(ROWS):
    raise SystemExit("%s: the table printed %d rows, expected %d"
                     % (path, len(rows), len(ROWS)))

AGE_START = COLS[-1][1] + COLS[-1][2] + 1
for row, want in zip(rows, ROWS):
    for (name, start, width), expected in zip(COLS, want):
        got = row[start:start + width].strip()
        if got != expected:
            raise SystemExit(
                "%s: row %s column %s reads %r, expected %r (line %r)"
                % (path, want[0], name, got, expected, row))
    age = row[AGE_START:].strip()
    if not re.fullmatch(r"\d+[mhd]", age):
        raise SystemExit("%s: row %s has age %r, not a coarse m/h/d token"
                         % (path, want[0], age))
RFE_COLUMN_CHECK
}

@test "reflect_and_evolve_skill: a tab in a stored title becomes a space and a long title truncates" {
  local scratch rc
  scratch="$(make_scratch)"
  rc="$(sweep "${scratch}" "${FIXTURE}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the plain run exited ${rc}" >&2
    return 1
  }
  python3 - "${scratch}/out" "${FIXTURE}" <<'RFE_TITLE_CHECK'
import glob
import json
import os
import re
import sys

SID = "01a1ffff"
TITLE_MAX = 48

out_path, fixture = sys.argv[1], sys.argv[2]
found = glob.glob(os.path.join(fixture, "sessions", "%2Fr", SID + "*"))
if len(found) != 1:
    raise SystemExit("fixture: expected one %s session, found %d" % (SID, len(found)))
with open(os.path.join(found[0], "summary.json"), encoding="utf-8") as handle:
    raw = json.load(handle)["generated_title"]

# The fixture has to carry the case, or this claim proves nothing about the branch.
if "\t" not in raw:
    raise SystemExit(
        "fixture: the stored %s title carries no tab, so the control-character branch is "
        "unexercised" % SID)

text = "".join(" " if ord(ch) < 32 or ord(ch) == 127 else ch for ch in raw)
collapsed = " ".join(text.split())
if len(collapsed) <= TITLE_MAX:
    raise SystemExit("fixture: the cleaned title is %d characters, too short to truncate"
                     % len(collapsed))
want = collapsed[:TITLE_MAX] + ".."

with open(out_path, encoding="utf-8") as handle:
    rows = [line for line in handle.read().splitlines() if line.startswith(SID)]
if len(rows) != 1:
    raise SystemExit("%s: expected one %s row, got %d" % (out_path, SID, len(rows)))
row = rows[0]
if re.search(r"[\x00-\x1f\x7f]", row):
    raise SystemExit("%s: the rendered row still carries a control character: %r"
                     % (out_path, row))

# One row is one line: the title is everything ahead of the eight counter columns, which the
# row splits into from the right because the title itself carries spaces.
fields = row.partition(" ")[2].rsplit(None, 8)
if len(fields) != 9:
    raise SystemExit("%s: the %s row split into %d fields, expected a title plus 8 columns: %r"
                     % (out_path, SID, len(fields), row))
if fields[0] != want:
    raise SystemExit(
        "%s: the title renders as %r, expected the first %d characters of %r plus '..'"
        % (out_path, fields[0], TITLE_MAX, collapsed))
if fields[1:7] != ["20", "90", "0", "0", "0", "0"] or fields[7] != "5%":
    raise SystemExit(
        "%s: the truncated row carries %r, expected its counters after the title"
        % (out_path, fields[1:8]))
RFE_TITLE_CHECK
}

@test "reflect_and_evolve_skill: two sessions on one score come out with the newer row first" {
  local scratch rc
  scratch="$(make_scratch)"
  rc="$(sweep "${scratch}" "${FIXTURE}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the plain run exited ${rc}" >&2
    return 1
  }
  python3 - "${scratch}/out" "${FIXTURE}" <<'RFE_TIE_CHECK'
import glob
import json
import os
import sys

NEWER, OLDER = "01a1cccc", "01a1eeee"


def load(fixture, sid, name):
    found = glob.glob(os.path.join(fixture, "sessions", "%2Fr", sid + "*"))
    if len(found) != 1:
        raise SystemExit("fixture: expected one %s session, found %d" % (sid, len(found)))
    with open(os.path.join(found[0], name), encoding="utf-8") as handle:
        return json.load(handle)


out_path, fixture = sys.argv[1], sys.argv[2]
stamps = {}
for sid in (NEWER, OLDER):
    signals = load(fixture, sid, "signals.json")
    summary = load(fixture, sid, "summary.json")
    stamps[sid] = (
        2 * signals.get("toolFailureCount", 0) + 2 * signals.get("errorCount", 0)
        + signals.get("regenerationCount", 0) + signals.get("compactionCount", 0),
        summary.get("last_active_at"),
    )

# Both legs of the claim come from the fixture: the pair must really tie, and the one the
# suite calls newer must really be the more recent stamp. Otherwise a change to the fixture
# would silently retire the tie-break.
if stamps[NEWER][0] != stamps[OLDER][0]:
    raise SystemExit("fixture: %s scores %s and %s scores %s, so this pair is not a tie"
                     % (NEWER, stamps[NEWER][0], OLDER, stamps[OLDER][0]))
if not (stamps[NEWER][1] > stamps[OLDER][1]):
    raise SystemExit("fixture: %s (%s) is not more recent than %s (%s)"
                     % (NEWER, stamps[NEWER][1], OLDER, stamps[OLDER][1]))

with open(out_path, encoding="utf-8") as handle:
    order = [line.split(" ", 1)[0] for line in handle.read().splitlines()
             if line.startswith("01a1")]
for sid in (NEWER, OLDER):
    if sid not in order:
        raise SystemExit("%s: %s printed no row, so the tie was never ranked" % (out_path, sid))
if order.index(NEWER) > order.index(OLDER):
    raise SystemExit(
        "%s: the rows came out %r; the equal-score session from 2026-11-17 must precede the "
        "2026-11-15 one" % (out_path, order))
RFE_TIE_CHECK
}

@test "reflect_and_evolve_skill: recency still wins when it disagrees with the session id" {
  local tree rc scratch
  # In the shipped fixture the tie-break's newer row also carries the lower id, so recency and
  # the id fallback would print the same order. This probe inverts them under
  # BATS_TEST_TMPDIR: here only the recency leg can put the 2026-11-19 session first, so a
  # sort that dropped it and fell through to the id would go red on this claim and not the one
  # above.
  tree="${BATS_TEST_TMPDIR}/tie"
  scratch="$(make_scratch)"
  make_session "${tree}" 01a1aaaa "the older half of the tie" 4 9 1 0 0 0 9 \
    2026-11-10T09:00:00.000000Z >/dev/null
  make_session "${tree}" 01a1bbbb "the newer half of the tie" 4 9 1 0 0 0 9 \
    2026-11-19T09:00:00.000000Z >/dev/null
  rc="$(sweep "${scratch}/run" "${tree}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the tie probe exited ${rc}" >&2
    cat "${scratch}/run/err" >&2
    return 1
  }
  [[ "$(sed -n '2p' "${scratch}/run/out")" == 01a1bbbb* ]] || {
    echo "row 1 is '$(sed -n '2p' "${scratch}/run/out")'; the equal-score session from 2026-11-19 " >&2
    echo "must precede the 2026-11-10 one even though its id sorts later:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  }
  [[ "$(sed -n '3p' "${scratch}/run/out")" == 01a1aaaa* ]] || {
    echo "row 2 is '$(sed -n '3p' "${scratch}/run/out")', expected the older tied session" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: a missing contextWindowUsage is derived from the token pair" {
  local scratch rc
  scratch="$(make_scratch)"
  rc="$(sweep "${scratch}" "${FIXTURE}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the plain run exited ${rc}" >&2
    return 1
  }
  python3 - "${scratch}/out" "${FIXTURE}" <<'RFE_DERIVED_CHECK'
import glob
import json
import os
import sys

SID = "01a1gggg"
CTX_COL = (104, 5)

out_path, fixture = sys.argv[1], sys.argv[2]
found = glob.glob(os.path.join(fixture, "sessions", "%2Fr", SID + "*"))
if len(found) != 1:
    raise SystemExit("fixture: expected one %s session, found %d" % (SID, len(found)))
with open(os.path.join(found[0], "signals.json"), encoding="utf-8") as handle:
    signals = json.load(handle)
if "contextWindowUsage" in signals:
    raise SystemExit(
        "fixture: %s carries contextWindowUsage, so the derived-percent branch is "
        "unexercised" % SID)
used = signals.get("contextTokensUsed")
window = signals.get("contextWindowTokens")
if (used, window) != (65536, 262144):
    raise SystemExit("fixture: %s carries the token pair %r, expected 65536/262144"
                     % (SID, (used, window)))
want = "%d%%" % round(100.0 * used / window)
if want != "25%":
    raise SystemExit("fixture: 65536 of 262144 derives %s, not 25%%" % want)

with open(out_path, encoding="utf-8") as handle:
    rows = [line for line in handle.read().splitlines() if line.startswith(SID)]
if len(rows) != 1:
    raise SystemExit("%s: expected one %s row, got %d" % (out_path, SID, len(rows)))
start, width = CTX_COL
got = rows[0][start:start + width].strip()
if got != want:
    raise SystemExit(
        "%s: %s prints ctx %r in its column, expected %s derived from %d/%d (line %r)"
        % (out_path, SID, got, want, used, window, rows[0]))
RFE_DERIVED_CHECK
}

@test "reflect_and_evolve_skill: a zero usage prints 0% and is not read as a missing value" {
  local scratch rc
  scratch="$(make_scratch)"
  rc="$(sweep "${scratch}" "${FIXTURE}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the plain run exited ${rc}" >&2
    return 1
  }
  python3 - "${scratch}/out" "${FIXTURE}" <<'RFE_ZERO_CHECK'
import glob
import json
import os
import sys

SID = "01a1eeee"
CTX_COL = (104, 5)

out_path, fixture = sys.argv[1], sys.argv[2]
found = glob.glob(os.path.join(fixture, "sessions", "%2Fr", SID + "*"))
if len(found) != 1:
    raise SystemExit("fixture: expected one %s session, found %d" % (SID, len(found)))
with open(os.path.join(found[0], "signals.json"), encoding="utf-8") as handle:
    usage = json.load(handle).get("contextWindowUsage")
if usage != 0:
    raise SystemExit("fixture: %s carries contextWindowUsage %r, expected a literal 0"
                     % (SID, usage))

with open(out_path, encoding="utf-8") as handle:
    rows = [line for line in handle.read().splitlines() if line.startswith(SID)]
if len(rows) != 1:
    raise SystemExit("%s: expected one %s row, got %d" % (out_path, SID, len(rows)))
start, width = CTX_COL
got = rows[0][start:start + width].strip()
# A falsy test in the renderer turns this row's 0 into the '-' that means "no data", which is
# how an empty context window gets reported as an unknown one.
if got != "0%":
    raise SystemExit(
        "%s: %s prints ctx %r, expected '0%%': a zero is a measurement, not a gap (line %r)"
        % (out_path, SID, got, rows[0]))
RFE_ZERO_CHECK
}

@test "reflect_and_evolve_skill: --limit truncates the table and says how many rows it hid" {
  local scratch rc last
  scratch="$(make_scratch)"
  rc="$(sweep "${scratch}/three" "${FIXTURE}" --repo /r --limit 3)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the --limit run exited ${rc}" >&2
    cat "${scratch}/three/err" >&2
    return 1
  }
  grep -qF -- 'note: showing 3 of 6 sessions read; raise --limit for the rest' \
    "${scratch}/three/out" || {
    echo "a run that hid 3 of 6 sessions printed no note line:" >&2
    cat "${scratch}/three/out" >&2
    return 1
  }
  rc="$(grep -c '^01a1' "${scratch}/three/out")"
  [[ "${rc}" -eq 3 ]] || {
    echo "the --limit run printed ${rc} rows, expected 3" >&2
    cat "${scratch}/three/out" >&2
    return 1
  }
  last="$(tail -n 1 "${scratch}/three/out")"
  [[ "${last}" == "summary: 3 ok, 1 warnings, 0 failed (of 7 session directories considered store-wide)" ]] || {
    echo "the --limit run closed with '${last}', expected the count it printed" >&2
    return 1
  }
  # The note is a truncation note: a run that prints every row must not claim it hid any. Scoped
  # to that note, because the run closes with a second, permanent one on the fan-out.
  rc="$(sweep "${scratch}/all" "${FIXTURE}" --repo /r --limit 6)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the untruncated run exited ${rc}" >&2
    return 1
  }
  if grep -q '^note: showing ' "${scratch}/all/out"; then
    echo "a run that printed all six sessions still printed a note line:" >&2
    cat "${scratch}/all/out" >&2
    return 1
  fi
  [[ "$(grep -c '^01a1' "${scratch}/all/out")" -eq 6 ]] || {
    echo "--limit 6 did not print all six sessions" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: the documented defaults are 20 rows and 90 days" {
  local help
  # Pinned from the sweeper's own text and its --help, never by dropping the flag on the
  # shipped fixture: the fixture's dates are fixed, so an unwindowed sweep would drop every row
  # roughly 90 days out and the suite would go red for a reason that is not a defect.
  grep -qE '^DEFAULT_LIMIT = 20$' "${SWEEPER}" || {
    echo "the sweeper no longer declares a 20-row default" >&2
    grep -n 'DEFAULT_LIMIT' "${SWEEPER}" >&2
    return 1
  }
  grep -qE '^DEFAULT_SINCE_DAYS = 90$' "${SWEEPER}" || {
    echo "the sweeper no longer declares a 90-day default" >&2
    grep -n 'DEFAULT_SINCE_DAYS' "${SWEEPER}" >&2
    return 1
  }
  grep -qE 'default=DEFAULT_LIMIT' "${SWEEPER}" || {
    echo "the --limit argument is no longer bound to DEFAULT_LIMIT" >&2
    return 1
  }
  grep -qE 'default=DEFAULT_SINCE_DAYS' "${SWEEPER}" || {
    echo "the --since argument is no longer bound to DEFAULT_SINCE_DAYS" >&2
    return 1
  }
  # And the same two numbers as a person reads them: a constant that stopped feeding its own
  # help string, or a help string that drifted, is a documented default that lies. COLUMNS is
  # set so argparse cannot wrap either line across two and hide the number.
  help="${BATS_TEST_TMPDIR}/help.txt"
  COLUMNS=100 python3 "${SWEEPER}" --help >"${help}" 2>&1 || {
    echo "the sweeper --help exited $?" >&2
    return 1
  }
  grep -qE '^ +--limit +LIMIT +rows to print, default 20$' "${help}" || {
    echo "--help does not offer 20 as the row limit:" >&2
    cat "${help}" >&2
    return 1
  }
  grep -qE '^ +--since +SINCE +days of history to keep, default 90$' "${help}" || {
    echo "--help does not offer 90 days as the history window:" >&2
    cat "${help}" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: every table row fits the cap and no output line leaves ASCII" {
  local scratch rc toolong file
  scratch="$(make_scratch)"
  rc="$(sweep "${scratch}" "${FIXTURE}" --repo /r --since "${WINDOW}")"
  [[ "${rc}" -eq 0 ]] || {
    echo "the plain run exited ${rc}" >&2
    return 1
  }
  rc="$(sweep "${scratch}/json" "${FIXTURE}" --repo /r --since "${WINDOW}" --json)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the json run exited ${rc}" >&2
    return 1
  }
  # The 120-character cap the contract pins is the columns table's, so it is measured on the rows.
  # Report prose is bounded by being one line, not by a width -- the stale-payload note runs far
  # past any table cap and the store note carries a path as long as the operator's home -- so the
  # four prefixes the report writes are what separates the two, and no row can carry one of them
  # because short_id folds a name that opens that way.
  # LC_ALL=C so awk counts bytes: a multi-byte title would otherwise slip past the cap as
  # fewer characters than the line really occupies on a terminal.
  toolong="$(LC_ALL=C awk '!/^(warning: |error: |note: |summary: )/ && length > 120 \
    { printf "%s:%d is %d bytes\n", FILENAME, FNR, length }' \
    "${scratch}/out" "${scratch}/err")"
  [[ -n "$(sed -n '1p' "${scratch}/out")" ]] || {
    echo "the plain run printed no table at all" >&2
    return 1
  }
  [[ -z "${toolong}" ]] || {
    echo "a table line is past the 120-character cap:" >&2
    printf '%s\n' "${toolong}" >&2
    return 1
  }
  # The measured side of that claim cannot see the constant: with the columns pinned to their
  # widths the longest row this fixture can render is 113 characters, so raising LINE_MAX to 400
  # leaves every line short enough to pass. The number is therefore read off the source too, which
  # is the only way the cap itself can go red.
  grep -qE '^LINE_MAX = 120$' "${SWEEPER}" || {
    echo "the sweeper's table cap is no longer the pinned 120 characters:" >&2
    grep -n 'LINE_MAX' "${SWEEPER}" | head -n 3 >&2
    return 1
  }
  # The truncation the cap depends on is unreachable from the fixture, so it is exercised directly
  # on a row wider than any the store could hand over. Without this the guard could be deleted and
  # every run above would stay green, because no fixture row ever reaches the bound.
  python3 - "${SWEEPER}" <<'RFE_TRUNC_CHECK' || return 1
import importlib.util
import sys

spec = importlib.util.spec_from_file_location("evo_t1_sweeper", sys.argv[1])
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
wide = module.Row(sid="01a1wide", title="w" * 400, turns=9, tools=9, toolfail=9, errors=9,
                  regen=9, compaction=9, ctx_pct=99, age="999d", score=9, last_active=None)
line = module.render_row(wide)
if len(line) > module.LINE_MAX:
    raise SystemExit("a row over the bound came back %d characters: %r" % (len(line), line[:60]))
if not line.endswith(".."):
    raise SystemExit("the row was cut without the truncation mark, so the branch never ran: %r"
                     % line[-30:])
RFE_TRUNC_CHECK
  for file in "${scratch}/out" "${scratch}/err" "${scratch}/json/out" "${scratch}/json/err"; do
    assert_ascii "${file}" || return 1
  done
}

@test "reflect_and_evolve_skill: an absent store is a note and an unknown flag is a usage error" {
  local scratch rc
  scratch="$(make_scratch)"
  # The absent store is the ordinary first run in a repo that has never had a session: it has
  # to be a note and exit 0, so a reflection can still report instead of dying on a traceback.
  rc="$(sweep "${scratch}/empty" "${scratch}/no-home" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "an absent sessions directory exited ${rc}, expected 0" >&2
    cat "${scratch}/empty/err" >&2
    return 1
  }
  grep -qF -- 'note: no sessions for /r' "${scratch}/empty/out" || {
    echo "an absent store did not print 'note: no sessions for /r'" >&2
    cat "${scratch}/empty/out" "${scratch}/empty/err" >&2
    return 1
  }
  [[ "$(tail -n 1 "${scratch}/empty/out")" == "summary: 0 ok, 0 warnings, 0 failed (of 0 session directories considered store-wide)" ]] || {
    echo "an absent store did not close with the zero summary line" >&2
    cat "${scratch}/empty/out" >&2
    return 1
  }
  # The unknown flag is a usage error: exit 2, the usage text on stderr, nothing on stdout.
  rc="$(sweep "${scratch}/bogus" "${FIXTURE}" --bogus)"
  [[ "${rc}" -eq 2 ]] || {
    echo "an unknown flag exited ${rc}, expected 2" >&2
    return 1
  }
  [[ ! -s "${scratch}/bogus/out" ]] || {
    echo "an unknown flag printed a table before refusing:" >&2
    cat "${scratch}/bogus/out" >&2
    return 1
  }
  grep -qE '^usage: ' "${scratch}/bogus/err" || {
    echo "an unknown flag printed no 'usage:' line on stderr" >&2
    cat "${scratch}/bogus/err" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: every file the skill ships is pure ASCII with no carriage return" {
  local file checked=0
  # The shipped set is the three templates/common/ payloads the family's two seed bodies render:
  # the runbook body, reflect-seed.sh.tftpl, renders the body and its checklist page, and the
  # sweeper body, reflect-sweeper-seed.sh.tftpl, renders the sweeper. Runfiles hand these over as
  # symlinks into the source tree, so the file test reads the bytes that actually ship, and the
  # count is checked or an empty set would satisfy the loop.
  for file in "${SKILL}" "${CHECKLIST}" "${SWEEPER}"; do
    [[ -f "${file}" ]] || continue
    assert_ascii "${file}" || return 1
    ((checked += 1))
  done
  [[ ${checked} -eq 3 ]] || {
    echo "only ${checked} of the 3 files the skill ships (body, checklist, sweeper) are present under templates/common/" >&2
    return 1
  }
  # Each helper ships into the skill's own home, which is the path the body's References
  # section sends a reader to: a payload that stopped being seeded leaves that path missing
  # while the body still reads fine. Each of the two bodies is the only writer of the paths it
  # lays, since the family left stack-skills.sh.tftpl for two coder_script blocks of its own:
  # the runbook body lays the runbook and its checklist, the sweeper body lays the sweeper.
  local pair
  for pair in \
    "${REFLECT_SEED}|.coder/skills/reflect-and-evolve/SKILL.md" \
    "${REFLECT_SEED}|.coder/skills/reflect-and-evolve/references/checklist.md" \
    "${REFLECT_SWEEP_SEED}|.coder/skills/reflect-and-evolve/scripts/session_signals.py"; do
    grep -qF -- "\$HOME/${pair#*|}" "${pair%%|*}" || {
      echo "$(basename "${pair%%|*}") never lays down \$HOME/${pair#*|}" >&2
      return 1
    }
  done
}

@test "reflect_and_evolve_skill: both main.tf twins render the family's two seed bodies" {
  # The three payloads this suite guards travel through two coder_script blocks of the family's
  # own -- coder_script.reflect_and_evolve for the runbook body and
  # coder_script.reflect_and_evolve_sweeper for the sweeper body -- because
  # coder_agent.startup_script and every coder_script.script is one execve with one argument
  # ceiling, and these three payloads together compose past it. A twin that lost a block, a body
  # name, or one map key leaves that payload unseeded on every workspace made from it while the
  # body itself still reads fine.
  [[ -f "${REFLECT_SEED}" ]] || {
    echo "missing ${REFLECT_SEED}: nothing lays the runbook or its checklist down" >&2
    return 1
  }
  [[ -f "${REFLECT_SWEEP_SEED}" ]] || {
    echo "missing ${REFLECT_SWEEP_SEED}: nothing lays the sweeper down" >&2
    return 1
  }
  local spec twin resource body_name body_path display rest block pair key uses
  # One row per block: the resource name, the body it renders, the name it displays, and the map
  # keys that body reads - the runbook body takes the runbook and its checklist, the sweeper body
  # takes the sweeper, and no key is passed to both.
  for spec in \
    'reflect_and_evolve|reflect-seed.sh.tftpl|Seed the reflection runbook|boot_log_lib=boot-log.lib.sh reflect_and_evolve_skill=reflect-and-evolve.SKILL.md reflect_and_evolve_checklist=reflect-and-evolve.checklist.md' \
    'reflect_and_evolve_sweeper|reflect-sweeper-seed.sh.tftpl|Seed the reflection session sweeper|boot_log_lib=boot-log.lib.sh reflect_and_evolve_session_signals=reflect-and-evolve.session_signals.py'; do
    resource="${spec%%|*}"
    rest="${spec#*|}"
    body_name="${rest%%|*}"
    rest="${rest#*|}"
    display="${rest%%|*}"
    for twin in "${REPO_ROOT}/templates/workspace" "${REPO_ROOT}/templates/devcontainer"; do
      block="$(main_block "${twin}/main.tf" coder_script "${resource}")"
      [[ -n "${block}" ]] || {
        echo "${twin}/main.tf has no coder_script ${resource} block" >&2
        return 1
      }
      grep -qE "display_name[[:space:]]+=[[:space:]]+\"${display}\"" <<<"${block}" || {
        echo "${twin}/main.tf does not name the ${resource} block '${display}'" >&2
        return 1
      }
      grep -qE 'script[[:space:]]+=[[:space:]]+templatefile\("\$\{path\.module\}/'"${body_name}"'"' \
        <<<"${block}" || {
        echo "${twin}/main.tf renders no ${body_name} as the ${resource} block's script" >&2
        cat <<<"${block}" >&2
        return 1
      }
      # Each key has to arrive chomped and bound to the payload its own name says it does: a key
      # that lost its chomp lands a trailing newline inside the here-doc, and a key aimed at the
      # wrong file seeds the checklist where the sweeper belongs.
      for pair in ${rest#*|}; do
        grep -qE "^[[:space:]]*${pair%%=*}[[:space:]]+=" <<<"${block}" || {
          echo "${twin}/main.tf never passes ${pair%%=*} to the ${resource} block" >&2
          return 1
        }
        grep -qF -- 'chomp(file("${path.module}/'"${pair#*=}"'"))' <<<"${block}" || {
          echo "${twin}/main.tf does not chomp ${pair#*=} into the ${resource} block as ${pair%%=*}" >&2
          return 1
        }
      done
      # One block, and one feed of each of its family keys: a second copy is two bodies competing
      # to write one seeded file. The closing quote in the needle is what keeps the runbook row
      # from counting the sweeper's block, whose resource name only extends it.
      [[ "$(grep -cF -- "coder_script\" \"${resource}\"" "${twin}/main.tf")" -eq 1 ]] || {
        echo "${twin}/main.tf declares coder_script ${resource} other than once" >&2
        return 1
      }
      for pair in ${rest#*|}; do
        key="${pair%%=*}"
        # boot_log_lib is the shared logger every body in the twin reads, so its many mentions
        # here are the other resources' and say nothing about this family.
        [[ "${key}" == "boot_log_lib" ]] && continue
        [[ "$(grep -cF -- "${key}" "${twin}/main.tf")" -eq 1 ]] || {
          echo "${twin}/main.tf mentions ${key} outside the block, so the seed drifted back into" \
            "another resource" >&2
          return 1
        }
      done
    done
    # The two sides of the seam have to agree on the key names: a key main.tf feeds and the body
    # ignores, or one the body reads that nobody passes, is a hole where a payload used to land.
    # Each key is counted in the one body its own block renders, so the sweeper's key is never
    # asked of the runbook body and the other way round.
    case "${body_name}" in
      reflect-seed.sh.tftpl) body_path="${REFLECT_SEED}" ;;
      reflect-sweeper-seed.sh.tftpl) body_path="${REFLECT_SWEEP_SEED}" ;;
      *)
        echo "no seed body path is pinned for ${body_name}" >&2
        return 1
        ;;
    esac
    for pair in ${rest#*|}; do
      key="${pair%%=*}"
      uses="$(grep -oF -- '${'"${key}"'}' "${body_path}" | wc -l | tr -d ' ')"
      [[ "${uses}" == "1" ]] || {
        echo "${body_name} interpolates \${${key}} ${uses} times, expected exactly once" >&2
        return 1
      }
    done
  done
}

@test "reflect_and_evolve_skill: the docs page lists the skill under the reflection runbooks" {
  [[ -f "${DOC_PAGE}" ]] || {
    echo "missing ${DOC_PAGE}: the roster never tells a person the command exists" >&2
    return 1
  }
  local block
  block="$(subsection "${DOC_PAGE}" "#### The session reviewer")"
  [[ -n "${block}" ]] || {
    echo "${DOC_PATH} has no '#### The session reviewer' subsection under the reflection runbooks" >&2
    return 1
  }
  grep -qF -- '/reflect-and-evolve' <<<"${block}" || {
    echo "the repo-scoped runbook subsection never names /reflect-and-evolve" >&2
    return 1
  }
  grep -qF -- 'templates/common/reflect-and-evolve.SKILL.md' <<<"${block}" || {
    echo "the subsection does not say the canonical body is templates/common/reflect-and-evolve.SKILL.md" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: the sweeper never reads or prints a transcript sitting beside its two files" {
  local tree session canary rc scratch
  # The whole reason the sweeper is the sanctioned way into the store is that it opens two
  # files per session, plus the home's own config.toml for the slot ceiling the dispatch-width
  # note prices its peak against, and nothing else. A session tree is cheap to build, so the
  # probe builds
  # its own under BATS_TEST_TMPDIR and plants a sentinel in the three files the contract names
  # as off-limits: if any code path starts opening them, or prints a path or a line from them,
  # this is the claim that goes red.
  tree="${BATS_TEST_TMPDIR}/privacy"
  scratch="$(make_scratch)"
  canary="EVIDENCE-LEAK-CANARY-9d2f"
  session="$(make_session "${tree}" 01a1pppp "privacy probe" 3 7 1 0 0 0 12 \
    2026-11-19T09:00:00.000000Z)"
  printf '%s\n' \
    "{\"role\": \"user\", \"content\": \"${canary} the whole prompt body\"}" \
    "{\"role\": \"assistant\", \"content\": \"${canary} the whole diff body\"}" \
    >"${session}/chat_history.jsonl"
  printf '%s\n' "{\"prompt\": \"${canary} the resent prompt\"}" >"${session}/prompt_history.jsonl"
  printf '%s\n' "{\"event\": \"tool_result\", \"body\": \"${canary} the tool output\"}" \
    >"${session}/events.jsonl"
  [[ -s "${session}/chat_history.jsonl" ]] || {
    echo "the probe tree built no decoy transcript, so the claim would be vacuous" >&2
    return 1
  }
  grep -qrF -- "${canary}" "${tree}" || {
    echo "the probe tree holds no sentinel, so the claim would be vacuous" >&2
    return 1
  }
  rc="$(sweep "${scratch}/run" "${tree}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the sweeper exited ${rc} on the probe tree" >&2
    cat "${scratch}/run/err" >&2
    return 1
  }
  # The probe has to have been swept, or the silence below would prove nothing.
  grep -q '^01a1pppp ' "${scratch}/run/out" || {
    echo "the sweeper printed no row for the probe session, so it never reached the tree:" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  if grep -qF -- "${canary}" "${scratch}/run/out" "${scratch}/run/err"; then
    echo "a transcript sentinel reached the output:" >&2
    grep -nF -- "${canary}" "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  fi
  # Not even the file names: the program must not have a reason to name what it must not open.
  if grep -qiE 'chat_history|prompt_history|events\.jsonl' "${scratch}/run/out" \
    "${scratch}/run/err"; then
    echo "the output names a transcript file the sweeper is not allowed to open:" >&2
    grep -niE 'chat_history|prompt_history|events\.jsonl' "${scratch}/run/out" \
      "${scratch}/run/err" >&2
    return 1
  fi
  # "Never reads" is the half a sentinel cannot see: a value can be opened, read, and left
  # unprinted. The interpreter's own audit hook sees every open() it performs, so the same tree
  # is swept in-process here and the claim is made on what was opened, not on what came back.
  python3 - "${SWEEPER}" "${tree}" <<'RFE_OPEN_CHECK' || return 1
import importlib.util
import sys
from datetime import datetime, timezone

sweeper, home = sys.argv[1], sys.argv[2]
opened = []


def hook(event, args):
    if event in ("open", "os.open"):
        opened.append(str(args[0]))


sys.addaudithook(hook)
spec = importlib.util.spec_from_file_location("session_signals", sweeper)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
with open("/dev/null", "w", encoding="utf-8") as sink:
    rc = module.run(home, "/r", 20, 3650, False, sink, sink,
                    datetime(2026, 11, 20, tzinfo=timezone.utc))
if rc != 0:
    raise SystemExit("the in-process sweep exited %d" % rc)
# Only paths inside the probe tree are this claim's business: loading the module opens the
# sweeper's own file, and the interpreter opens whatever its bootstrap needs.
under = sorted({p.rsplit("/", 1)[-1] for p in opened if p.startswith(home)})
# Two files per session, and one file for the run: the home's own config.toml is where the
# dispatch-width note reads its slot ceiling, so it joins the set as a home-level read, never as
# a session file. Anything else under here -- a transcript, a session document no row needed --
# is the leak this claim exists for, so the set stays an equality rather than a subset test.
if under != ["config.toml", "signals.json", "summary.json"]:
    raise SystemExit("the sweep opened %r under the store, expected the two session files and"
                     " the home's config.toml" % (under,))
RFE_OPEN_CHECK
}

@test "reflect_and_evolve_skill: an unreadable signals.json is one error line and one failed" {
  local tree good bad rc last scratch
  # The two prose counters the summary carries are only useful if a file that cannot be opened
  # is counted as failed while its neighbours still print. The store hits this for real when a
  # session directory is owned by someone else, so the probe makes one signals.json unreadable
  # beside one that reads fine.
  tree="${BATS_TEST_TMPDIR}/unreadable"
  scratch="$(make_scratch)"
  good="$(make_session "${tree}" 01a1iiii "the readable neighbour" 5 11 0 0 0 0 8 \
    2026-11-18T09:00:00.000000Z)"
  bad="$(make_session "${tree}" 01a1hhhh "the locked one" 4 9 1 0 0 0 6 \
    2026-11-18T10:00:00.000000Z)"
  [[ -s "${good}/signals.json" ]] || {
    echo "the probe tree built no readable neighbour session, so the claim would be vacuous" >&2
    return 1
  }
  make_unreadable "${bad}/signals.json"
  rc="$(sweep "${scratch}/run" "${tree}" --repo /r)"
  [[ "${rc}" -eq 1 ]] || {
    echo "an unreadable signals.json exited ${rc}, expected 1, the status of a run that reported a failed row" >&2
    cat "${scratch}/run/err" >&2
    return 1
  }
  grep -qF -- 'error: 01a1hhhh could not be read:' "${scratch}/run/out" || {
    echo "the unreadable session produced no error: line" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  if grep -qE '^01a1hhhh ' "${scratch}/run/out"; then
    echo "the unreadable session still printed a table row:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  fi
  grep -qE '^01a1iiii ' "${scratch}/run/out" || {
    echo "one unreadable file stopped the readable neighbour from printing:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  }
  last="$(tail -n 1 "${scratch}/run/out")"
  [[ "${last}" == "summary: 1 ok, 0 warnings, 1 failed (of 2 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 0 warnings, 1 failed (of 2 session directories considered store-wide)'" >&2
    return 1
  }
}

# reflect_seed_targets <body> - print the home-relative paths that one seed body writes, one
# per line, each tab-suffixed with the main.tf map key whose payload belongs there: four from
# the runbook body (the runbook and its checklist) and two from the sweeper body (the sweeper).
# The ~/.agents paths are the cp twins of the ~/.coder paths, so they are derived from them
# rather than spelled a second time: a path that moved in one home and not the other is the
# drift this contract exists to catch, and a list spelled twice hides it. The two repo-tier
# copies under reflect-and-evolve-repo/ are deliberately absent: coder_script "stack_skills"
# lays those from stack-skills.sh.tftpl, and reflect-and-evolve-repo-skill.bats holds them.
reflect_seed_targets() {
  local body="${1:-}" pair rel key
  local -a pairs=()
  case "$(basename "${body}")" in
    reflect-seed.sh.tftpl)
      # The runbook body: the runbook and its working checklist.
      pairs=(
        ".coder/skills/reflect-and-evolve/SKILL.md|reflect_and_evolve_skill"
        ".coder/skills/reflect-and-evolve/references/checklist.md|reflect_and_evolve_checklist"
      )
      ;;
    reflect-sweeper-seed.sh.tftpl)
      # The sweeper body: the one python program, under scripts/ in both homes.
      pairs=(
        ".coder/skills/reflect-and-evolve/scripts/session_signals.py|reflect_and_evolve_session_signals"
      )
      ;;
    *)
      echo "no payload map is pinned for ${body:-<no body>}" >&2
      return 1
      ;;
  esac
  for pair in "${pairs[@]}"; do
    rel="${pair%%|*}"
    key="${pair##*|}"
    printf '%s\t%s\n' "${rel}" "${key}"
    printf '%s\t%s\n' ".agents${rel#.coder}" "${key}"
  done
}

# render_reflect_body <body> <dest> - render one seed body the way its own coder_script does:
# the shipped boot logger spliced in by the shared helper, and one inert token per map key. The
# keys come from reflect_seed_targets for that one body - the three the reflect_and_evolve block
# passes and the two the reflect_and_evolve_sweeper block passes - so a rename on either side of
# the seam fails the render instead of seeding a payload-shaped hole.
render_reflect_body() {
  local body="${1:-}" dest="${2:-}" key
  local -a pairs=()
  local targets
  targets="$(reflect_seed_targets "${body}")" || return 1
  while IFS=$'\t' read -r _ key; do
    [[ -n "${key}" ]] || continue
    pairs+=("${key}=reflect-payload-${key}")
  done <<<"${targets}"
  bats_render_tftpl "${body}" "${dest}" "${pairs[@]}"
}

# count_log <log-text> <prefix> - how many lines of the boot log start with <prefix>.
count_log() {
  printf '%s\n' "${1}" | grep -c "^${2}" || true
}

@test "reflect_and_evolve_skill: each seed body guards its writes with one definition each" {
  local spec body rest fn l_pos m_pos n want phase
  # Two definitions per body, not one copy of the guard per write: the contract is one place, and
  # a guard re-typed per write is how this body and scripts/lib/config_seed.sh came to
  # disagree about who owns a copy. The runbook body lays two payloads into the two homes and the
  # sweeper body one, so the runbook body carries two guarded coder writes and two guarded cp
  # twins and the sweeper body one of each. Each body also names itself in its own tally, which
  # is the only thing that tells a reader of a boot log which half of the family ran.
  for spec in \
    "${REFLECT_SEED}|2|reflection runbook" \
    "${REFLECT_SWEEP_SEED}|1|reflection sweeper"; do
    body="${spec%%|*}"
    rest="${spec#*|}"
    want="${rest%%|*}"
    phase="${rest##*|}"
    [[ -f "${body}" ]] || {
      echo "missing ${body}" >&2
      return 1
    }
    grep -qE "^boot_begin \"${phase}\" 2$" "${body}" || {
      echo "$(basename "${body}") carries no boot_begin \"${phase}\" 2 opening line" >&2
      return 1
    }
    n="$(grep -cE '^seed_coder "\$HOME/\.coder/skills/' "${body}" || true)"
    [[ "${n}" == "${want}" ]] || {
      echo "$(basename "${body}") makes ${n} guarded coder writes, expected ${want}" >&2
      return 1
    }
    n="$(grep -cE '^seed_twin "\$HOME/\.coder/skills/' "${body}" || true)"
    [[ "${n}" == "${want}" ]] || {
      echo "$(basename "${body}") makes ${n} guarded twin copies, expected ${want}" >&2
      return 1
    }
    n="$(grep -c "grep -qs 'managed-by: evo-t1-coder-stack'" "${body}" || true)"
    [[ "${n}" == "2" ]] || {
      echo "$(basename "${body}") carries the marker test ${n} times, expected twice - once per" \
        "definition" >&2
      return 1
    }
    # The link refusal has to sit ahead of the marker test in both: grep reads through a
    # link, so a marker-only guard lets the boot replace whatever a person aimed the path at.
    for fn in seed_coder seed_twin; do
      l_pos="$(awk -v f="${fn}" 'index($0, f "() {") == 1 { on = 1 }
               on && index($0, "[ -L ") { print NR; exit }' "${body}")"
      m_pos="$(awk -v f="${fn}" 'index($0, f "() {") == 1 { on = 1 }
               on && index($0, "grep -qs ") { print NR; exit }' "${body}")"
      [[ -n "${l_pos}" && -n "${m_pos}" ]] || {
        echo "${fn} in $(basename "${body}") carries no link refusal (${l_pos:-none}) or no" \
          "marker test (${m_pos:-none})" >&2
        return 1
      }
      ((l_pos < m_pos)) || {
        echo "${fn} in $(basename "${body}") asks the marker at ${m_pos} before refusing a link" \
          "at ${l_pos}" >&2
        return 1
      }
    done
  done
}

@test "reflect_and_evolve_skill: each seed body leaves a marker-free copy alone in both homes" {
  # The operator's half of the contract in scripts/lib/config_seed.sh -- the function that
  # answers the states, seed_target_owner(), and the one that stages and compares,
  # seed_container_seed(). A copy that
  # carries no stack marker is not the stack's to rewrite, and this family's paths sit under
  # two skill homes a person may well have edited by hand. One home per body, so neither body
  # can borrow the other's writes to make its own tally look right.
  local body rendered home rel key log n want stem phase
  for spec in \
    "${REFLECT_SEED}|reflection runbook" \
    "${REFLECT_SWEEP_SEED}|reflection sweeper"; do
    body="${spec%%|*}"
    phase="${spec##*|}"
    stem="$(basename "${body}" .sh.tftpl)"
    rendered="${BATS_TEST_TMPDIR}/${stem}.operator.sh"
    render_reflect_body "${body}" "${rendered}" || {
      echo "$(basename "${body}") did not render from the keys its own block passes" >&2
      return 1
    }
    home="${BATS_TEST_TMPDIR}/${stem}-operator-home"
    want="$(reflect_seed_targets "${body}" | wc -l | tr -d ' ')"
    while IFS=$'\t' read -r rel key; do
      mkdir -p "${home}/$(dirname "${rel}")"
      printf 'the operator rewrote this copy\n' >"${home}/${rel}"
    done < <(reflect_seed_targets "${body}")
    # Captured, not discarded: the body closes with an exit 0 of its own, so the log is the
    # only place a run that wrote over the operator's own would show up.
    log="$(HOME="${home}" sh "${rendered}" 2>&1)" || {
      echo "$(basename "${body}") failed a home of operator copies: ${log}" >&2
      return 1
    }
    while IFS=$'\t' read -r rel key; do
      grep -qF -- 'the operator rewrote this copy' "${home}/${rel}" || {
        echo "${rel} was overwritten although it carries no stack marker" >&2
        return 1
      }
    done < <(reflect_seed_targets "${body}")
    n="$(count_log "${log}" 'note: ')"
    [[ "${n}" == "${want}" ]] || {
      echo "$(basename "${body}") named ${n} copies left alone, expected all ${want}: ${log}" >&2
      return 1
    }
    n="$(count_log "${log}" 'ok: ')"
    [[ "${n}" == "0" ]] || {
      echo "$(basename "${body}") wrote ${n} files into a home of operator copies" >&2
      return 1
    }
    n="$(count_log "${log}" 'warning: ')"
    [[ "${n}" == "0" ]] || {
      echo "a home of intact operator copies produced ${n} warnings: ${log}" >&2
      return 1
    }
    printf '%s\n' "${log}" | grep -qE "^summary: 0 ok, 0 warnings, 0 failed \(\\+[0-9]+s, ${phase}\)$" || {
      echo "$(basename "${body}") did not close on the zero tally naming itself '${phase}': ${log}" >&2
      return 1
    }
  done
}

@test "reflect_and_evolve_skill: a deeply nested signals.json is one warning and the run survives" {
  # json.loads raises RecursionError on a document nested thousands deep, and that is a
  # RuntimeError, not the ValueError the unparsable-file handler already catches for a truncated
  # write. Uncaught it ends the sweep with a traceback and no closing summary line, so the one
  # corrupt directory destroys every other row the run was invoked to read.
  local tree rc last
  tree="${BATS_TEST_TMPDIR}/deep"
  make_session "${tree}" 01a1dddd "the good neighbour" 4 6 1 0 0 0 9 \
    "2026-11-18T09:00:00.000000Z" >/dev/null
  python3 - "${tree}/sessions/%2Fr" <<'RFE_DEEP_FIXTURE'
import json
import os
import sys

root = sys.argv[1]
sess = os.path.join(root, "01a1eeee-0000-7000-8000-000000000000")
os.makedirs(sess, exist_ok=True)
with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
    json.dump({"generated_title": "the deep one",
               "last_active_at": "2026-11-18T09:00:00.000000Z",
               "num_messages": 2, "git_root_dir": "/r"}, fh)
# Two hundred thousand levels: well past the interpreter's recursion limit, and the shape a
# hand-edited or loop-written file takes when nobody meant to nest that far.
with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
    fh.write('{"a": ' + "[" * 200000 + "]" * 200000 + "}")
RFE_DEEP_FIXTURE
  rc="$(sweep "${BATS_TEST_TMPDIR}/deep-run" "${tree}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the deep-nesting probe exited ${rc}, expected 0 with the bad session skipped" >&2
    cat "${BATS_TEST_TMPDIR}/deep-run/out" "${BATS_TEST_TMPDIR}/deep-run/err" >&2
    return 1
  }
  grep -qF -- 'warning: 01a1eeee has no readable signals.json, skipped' \
    "${BATS_TEST_TMPDIR}/deep-run/out" || {
    echo "the deep session produced no warning:" >&2
    cat "${BATS_TEST_TMPDIR}/deep-run/out" "${BATS_TEST_TMPDIR}/deep-run/err" >&2
    return 1
  }
  grep -qE '^01a1dddd ' "${BATS_TEST_TMPDIR}/deep-run/out" || {
    echo "the deep session stopped the readable neighbour from printing:" >&2
    cat "${BATS_TEST_TMPDIR}/deep-run/out" >&2
    return 1
  }
  last="$(tail -n 1 "${BATS_TEST_TMPDIR}/deep-run/out")"
  [[ "${last}" == "summary: 1 ok, 1 warnings, 0 failed (of 2 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 1 warnings, 0 failed (of 2 session directories considered store-wide)'" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: each seed body replaces a marker-carrying stale copy in both homes" {
  # The half the bare [ ! -f ] guard could never do, and the measured reason this family
  # changed: the sweeper the runbook at reflect-and-evolve.SKILL.md:62 execs booted at 483
  # lines against a 931-line seed, so a reflection ran a stale program and its silence read
  # as an absence of evidence. A marker says the copy is the stack's, so the boot owes it
  # the payload the twin feeds now - in the managed copy and in its cp twin, in each of the
  # two bodies that owns its own paths.
  local spec body rendered home rel key log n want stem phase payload
  for spec in \
    "${REFLECT_SEED}|reflection runbook" \
    "${REFLECT_SWEEP_SEED}|reflection sweeper"; do
    body="${spec%%|*}"
    phase="${spec##*|}"
    stem="$(basename "${body}" .sh.tftpl)"
    rendered="${BATS_TEST_TMPDIR}/${stem}-stale.sh"
    render_reflect_body "${body}" "${rendered}" || {
      echo "$(basename "${body}") did not render from the keys its own block passes" >&2
      return 1
    }
    home="${BATS_TEST_TMPDIR}/${stem}-stale-home"
    want="$(reflect_seed_targets "${body}" | wc -l | tr -d ' ')"
    while IFS=$'\t' read -r rel key; do
      mkdir -p "${home}/$(dirname "${rel}")"
      printf 'managed-by: evo-t1-coder-stack\nthis copy predates the rule\n' >"${home}/${rel}"
    done < <(reflect_seed_targets "${body}")
    log="$(HOME="${home}" sh "${rendered}" 2>&1)" || {
      echo "$(basename "${body}") failed a home of stale stack copies: ${log}" >&2
      return 1
    }
    while IFS=$'\t' read -r rel key; do
      payload="reflect-payload-${key}"
      [[ "$(<"${home}/${rel}")" == "${payload}" ]] || {
        echo "${rel} still holds '$(<"${home}/${rel}")', expected the current payload ${payload}" >&2
        return 1
      }
    done < <(reflect_seed_targets "${body}")
    n="$(count_log "${log}" 'ok: ')"
    [[ "${n}" == "${want}" ]] || {
      echo "$(basename "${body}") rewrote and narrated ${n} of the ${want} stale paths: ${log}" >&2
      return 1
    }
    n="$(count_log "${log}" 'warning: ')"
    [[ "${n}" == "0" ]] || {
      echo "the refresh ran with ${n} warnings: ${log}" >&2
      return 1
    }
    printf '%s\n' "${log}" | grep -qE "^summary: ${want} ok, 0 warnings, 0 failed \(\\+[0-9]+s, ${phase}\)$" || {
      echo "$(basename "${body}") did not close on the ${want} writes it made, named '${phase}': ${log}" >&2
      return 1
    }
  done
}

# The checklist's seed-to-boot step, and the reason it exists: a body that lays a payload
# absent-only keeps the first boot's copy forever, so a rule can pass the gate over its seed and
# reach no workspace at all. These two claims read that step off the page rather than trusting
# that a green gate means a live rule.

# seed_boot_step <file> - print the body of the seed-to-boot step, the lines between its own
# ### heading and the next heading of either level. Scoped to that slice on purpose: the
# sub-claims are about what the step tells the reader to run, and the same words in some other
# section of the page would answer nothing.
seed_boot_step() {
  section "${1}" "## Change quality bar" | awk '
    $0 == "### Prove the seeded bytes are the booted bytes" { on = 1; next }
    on && /^(##|###) / { exit }
    on { print }'
}

# seed_boot_gaps <file> - print one line per sub-claim the step fails to answer, and nothing
# when it answers all of them. Each needle is a phrase the step has to carry verbatim, because
# the step is only load-bearing if it names the comparison, the boot-side path, the refusal of a
# bare gate pass, and the report-the-drift rule.
seed_boot_gaps() {
  local step pair needle why
  step="$(seed_boot_step "${1}")"
  if [[ -z "${step}" ]]; then
    echo "no '### Prove the seeded bytes are the booted bytes' step inside ## Change quality bar"
    return 0
  fi
  for pair in \
    'diff -u|the seed-to-booted byte comparison' \
    'cmp -s|the yes-or-no form of that comparison' \
    'wc -l|the line count of both copies, which is how a truncated boot copy shows' \
    '~/.coder/skills/<name>/references/checklist.md|a materialized boot path to diff against' \
    'on a gate pass alone|the refusal of a gate pass as proof the change is live' \
    'never rounded up to a pass|the rule that an unfixable drift is reported as drift' \
    'absent-only|the guard shape that can never take the seed'; do
    needle="${pair%%|*}"
    why="${pair##*|}"
    grep -qF -- "${needle}" <<<"${step}" || echo "missing ${why}: ${needle}"
  done
}

@test "reflect_and_evolve_skill: the checklist step makes a run diff its seed against the booted copy" {
  local first last here gaps
  # One step, in place, not a new section: it sits after the carrier step and before What not to
  # do, so the procedure still runs its five quality lines and closes on the run report.
  first="$(heading_line "${CHECKLIST}" "### The cheapest carrier")"
  here="$(heading_line "${CHECKLIST}" "### Prove the seeded bytes are the booted bytes")"
  last="$(heading_line "${CHECKLIST}" "## What not to do")"
  [[ -n "${first}" && -n "${here}" && -n "${last}" ]] || {
    echo "missing a heading of the quality bar: cheapest carrier=${first:-none} seed-to-boot=${here:-none} what not to do=${last:-none}" >&2
    return 1
  }
  ((here > first && here < last)) || {
    echo "the seed-to-boot step is out of place at line ${here}: expected between ${first} and ${last}" >&2
    return 1
  }
  [[ "$(grep -c '^### Prove the seeded bytes are the booted bytes$' "${CHECKLIST}")" == "1" ]] || {
    echo "the seed-to-boot heading is not exactly one step: $(grep -c '^### Prove the seeded bytes are the booted bytes$' "${CHECKLIST}") copies" >&2
    return 1
  }
  gaps="$(seed_boot_gaps "${CHECKLIST}")"
  [[ -z "${gaps}" ]] || {
    printf '%s\n' "${gaps}" >&2
    echo "the seed-to-boot step does not answer every sub-claim above" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: dropping the comparison line or the gate-pass line turns that claim red" {
  # The perturbation probe for the claim above: the needles are read off the lines that carry
  # them, so deleting the diff line, the gate-pass sentence, or the step's own heading has to
  # reopen exactly the gap it answers. A probe that stayed green would mean the positive claim
  # matched prose sitting anywhere in the page.
  local probe gaps
  probe="${BATS_TEST_TMPDIR}/checklist-no-diff.md"
  sed '/diff -u/d' "${CHECKLIST}" >"${probe}"
  gaps="$(seed_boot_gaps "${probe}")"
  printf '%s\n' "${gaps}" | grep -qF -- 'the seed-to-booted byte comparison' || {
    echo "deleting the diff -u line left the comparison claim green; gaps: ${gaps:-none}" >&2
    return 1
  }
  probe="${BATS_TEST_TMPDIR}/checklist-no-gatepass.md"
  sed '/on a gate pass alone/d' "${CHECKLIST}" >"${probe}"
  gaps="$(seed_boot_gaps "${probe}")"
  printf '%s\n' "${gaps}" | grep -qF -- 'the refusal of a gate pass' || {
    echo "deleting the gate-pass sentence left that refusal green; gaps: ${gaps:-none}" >&2
    return 1
  }
  probe="${BATS_TEST_TMPDIR}/checklist-no-step.md"
  sed '/^### Prove the seeded bytes are the booted bytes$/d' "${CHECKLIST}" >"${probe}"
  gaps="$(seed_boot_gaps "${probe}")"
  printf '%s\n' "${gaps}" | grep -qF -- "no '### Prove the seeded bytes are the booted bytes' step" || {
    echo "deleting the step heading left the whole step green; gaps: ${gaps:-none}" >&2
    return 1
  }
}

# report_shape_section <file> - print the step-5 body, from just under its heading to the next
# heading of either level. That is where the runbook lists the lines the run report has to carry,
# so every saturation claim is graded against that slice alone: the same words sitting in some
# other section of the page would answer nothing.
report_shape_section() {
  subsection "${1}" "### 5. Validate and Summarize"
}

# report_shape_gaps <file> - print one line per sub-claim the report shape fails to answer, and
# nothing when it answers all of them. Each needle is a phrase the required-lines list has to
# carry verbatim: a run is only forced to state what fraction of its fleet it used if the page
# names the note it quotes, the three figures that note prints, the rule that an omitted figure
# makes the report incomplete, the refusal of a peak with no denominator, and the command that
# prints that denominator. No needle is a digit and no needle is a lane count - the seed points at
# the sweeper's note and at scripts/subagent-check.sh's CLI for every number, so a needle that
# quoted a figure would pin a number this suite cannot derive. The last two claims sit outside
# that slice on purpose: the digit scan is the seed's own no-hand-typed-figure rule over the
# section, and the change-table row is what makes an under-fanned run a category a run can file.
report_shape_gaps() {
  local file="${1}" step pair needle why digits
  step="$(report_shape_section "${file}")"
  if [[ -z "${step}" ]]; then
    echo "no '### 5. Validate and Summarize' section in ${file}"
    return 0
  fi
  for pair in \
    'quoted from the sweeper|the sweeper note named as the only source of the figures' \
    'sessions called spawn_subagent|the dispatch count over the sessions the sweep judged' \
    '<alias>=<count>|the lane mix the children rode' \
    'peak <p> of <slots> slots|the peak carried with the denominator it was measured against' \
    'is an incomplete report|the rule that a summary without the figures is not a report' \
    'no denominator beside it|the refusal of a peak that names no slot ceiling' \
    '//scripts:subagent-check|the command named as the source of the ceiling' \
    'no width, box count, or stream count|the refusal of a figure typed in by hand' \
    'admissible finding|the under-fanned run admitted as a finding the report has to carry'; do
    needle="${pair%%|*}"
    why="${pair##*|}"
    grep -qF -- "${needle}" <<<"${step}" || echo "missing ${why}: ${needle}"
  done
  # A literal count of slots, boxes, streams, children, or waves in the report shape is a figure
  # no command printed: the note and the CLI answer those, so the seed carries placeholders only.
  digits="$(grep -nE '[0-9]+[[:space:]]+(slots?|boxes?|streams?|children|waves?)|(slots?|boxes?|streams?|children|waves?)[[:space:]]+[0-9]+' <<<"${step}" || true)"
  [[ -z "${digits}" ]] || echo "a figure typed into the report shape instead of quoted: ${digits}"
  grep -qE '^\| Under-fanned run \|' "${file}" ||
    echo "missing the change-table row that makes an under-fanned run a filing category"
}

@test "reflect_and_evolve_skill: the step-5 report shape has to quote the run's fleet saturation" {
  local gaps
  # The measured failure this claim exists for: a fleet run finishes, reports success, and never
  # says how much of its fan-out ceiling it used, so an under-fanned run reads as a healthy one.
  # The sweeper already prints the figures beside its ranked table, so the body's job is only to
  # make the run carry them.
  gaps="$(report_shape_gaps "${SKILL}")"
  [[ -z "${gaps}" ]] || {
    printf '%s\n' "${gaps}" >&2
    echo "the step-5 report shape does not require every figure the sweeper's fan-out note prints" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: dropping a saturation line or typing a figure reopens that gap" {
  # The perturbation probe for the claim above: each needle is read off the line that carries it,
  # so deleting that line has to reopen exactly the gap it answers, and a hand-typed count has to
  # reopen only the no-hand-figure rule. A probe that stayed green would mean the claim matched
  # prose sitting anywhere in the page rather than in the report shape.
  local probe gaps i=0
  for needle in \
    'quoted from the sweeper' \
    'sessions called spawn_subagent' \
    '<alias>=<count>' \
    'peak <p> of <slots> slots' \
    'is an incomplete report' \
    'no denominator beside it' \
    '//scripts:subagent-check' \
    'no width, box count, or stream count' \
    'admissible finding'; do
    probe="${BATS_TEST_TMPDIR}/skill-no-figure-$((i += 1)).md"
    grep -vF -- "${needle}" "${SKILL}" >"${probe}"
    gaps="$(report_shape_gaps "${probe}")"
    printf '%s\n' "${gaps}" | grep -qF -- "${needle}" || {
      echo "deleting the line carrying '${needle}' left that claim green; gaps: ${gaps:-none}" >&2
      return 1
    }
  done
  probe="${BATS_TEST_TMPDIR}/skill-no-underfanned-row.md"
  grep -vF -- '| Under-fanned run |' "${SKILL}" >"${probe}"
  gaps="$(report_shape_gaps "${probe}")"
  printf '%s\n' "${gaps}" | grep -qF -- 'the change-table row' || {
    echo "deleting the Under-fanned run row left it green; gaps: ${gaps:-none}" >&2
    return 1
  }
  probe="${BATS_TEST_TMPDIR}/skill-typed-width.md"
  awk '/^  - Fleet saturation/ {
         print
         print "    The run filled 15 slots across 3 boxes and held 5 streams at once."
         next
       }
       { print }' "${SKILL}" >"${probe}"
  gaps="$(report_shape_gaps "${probe}")"
  printf '%s\n' "${gaps}" | grep -qF -- 'typed into the report shape' || {
    echo "typing a slot, box, and stream count into the report shape left that rule green; gaps: ${gaps:-none}" >&2
    return 1
  }
  [[ "$(printf '%s\n' "${gaps}" | wc -l)" -eq 1 ]] || {
    echo "the injected figures reopened more than the typed-figure gap: ${gaps}" >&2
    return 1
  }
}

# The saturation claim in the run report. A fleet run that never says what fraction of its
# lanes it used reads as a healthy run, which is how an under-fanned session stays invisible
# to the person who reads the report. These two claims read the requirement off the step that
# defines the report shape rather than trusting that the sentence exists somewhere.

# saturation_bullet <file> - print the Fleet saturation bullet of the step-5 summary list,
# sliced from the list it belongs to. Scoped on purpose: the same words in another step of the
# procedure would answer nothing, and the claim is only load-bearing inside the report shape.
saturation_bullet() {
  subsection "${1}" "### 5. Validate and Summarize" | awk '
    /^  - Fleet saturation/ { on = 1 }
    on && /^  - / && !/Fleet saturation/ { exit }
    on { print }'
}

# saturation_gaps <file> - print one line per sub-claim the bullet fails to answer, and nothing
# when it answers all of them. Every needle is a phrase the bullet has to carry verbatim,
# because the requirement is only real if it names each figure, its source, and the omission
# that makes a report incomplete. The last seven needles cover the three store shapes the
# sweeper actually hands back, measured against this box: a store holding more aliases than the
# note names prints a collapsed tail rather than a full mix, so the bullet has to say the tail IS
# the mix; the note resolves its own denominator off the profile, so the bullet has to pin which
# ceiling the peak is priced against and how the agent attributes it, keeping the narrower
# per-box figure the same CLI prints for a pinned writer set out of that denominator; and a store
# with nothing readable in it, or a --store the sweeper refused, prints no `note: fan-out
# children:` line, the bare `note: fan-out:` line still printing, so the bullet has to say what to
# quote and what to mark unmeasured rather than let an agent invent a number or drop the line.
saturation_gaps() {
  local bullet pair needle why before after
  bullet="$(saturation_bullet "${1}")"
  if [[ -z "${bullet}" ]]; then
    echo "no '  - Fleet saturation' bullet inside the step-5 summary list"
    return 0
  fi
  before="$(grep -n 'Fleet saturation, on its own line' <<<"${bullet}" | head -1 | cut -d: -f1)"
  after="$(awk '/^  - Changes made \(with file paths\)/ { print NR; exit }' \
    <<<"$(subsection "${1}" "### 5. Validate and Summarize")")"
  if [[ -z "${before}" || -z "${after}" || "${before}" -ge "${after}" ]]; then
    echo "the bullet does not sit inside the summary list above Changes made: bullet=${before:-none} changes=${after:-none}"
  fi
  for pair in \
    'note: fan-out children:|the sweeper note it quotes, and quotes from nothing else' \
    'sessions called spawn_subagent|the dispatch count' \
    '<alias>=<count>|the lane mix, busiest first' \
    'peak <p> of <slots> slots|the widest instant carrying its denominator' \
    '//scripts:subagent-check|the CLI the ceiling is cross-checked against' \
    'incomplete report|the omission that leaves the report incomplete' \
    'no denominator beside it|the bare child count that cannot say how much of the fleet ran' \
    'Type no width, box count, or stream count|the refusal of a figure no command printed' \
    'as that note prints it|the rule that each figure is transcribed as the note prints it' \
    '+N more (M sessions)|the collapsed tail a store richer than the note alias cap prints' \
    'figure that same note prints, and nothing else|the one ceiling the peak is priced against' \
    'note: slot ceiling = <n>, read off <key>|the ceiling line quoted off the slot-ceiling CLI' \
    'the fallback disclosure the sweeper prints|the shipped-default denominator told on itself' \
    'keep it out of the peak|the narrower per-box width held out of the peak denominator' \
    'in place of that note|what to quote when the sweep printed no width note' \
    'mark saturation unmeasured|the absent-note run answered unmeasured instead of guessed'; do
    needle="${pair%%|*}"
    why="${pair##*|}"
    grep -qF -- "${needle}" <<<"${bullet}" || echo "missing ${why}: ${needle}"
  done
}

@test "reflect_and_evolve_skill: the run report quotes its fleet saturation" {
  local gaps copies
  copies="$(grep -c '^  - Fleet saturation' "${SKILL}")"
  [[ "${copies}" == "1" ]] || {
    echo "the saturation requirement is not exactly one bullet of the report: ${copies} copies" >&2
    return 1
  }
  gaps="$(saturation_gaps "${SKILL}")"
  [[ -z "${gaps}" ]] || {
    printf '%s\n' "${gaps}" >&2
    echo "the saturation bullet does not answer every sub-claim above" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: a --since window that ages the lane out is not called stale" {
  # The stale-payload note is a claim about the store, so it has to survive a window that hides
  # the evidence: here the only session that ever recorded a lane is 400 days old, and the 30-day
  # sweep is left holding one row with nothing in its attribution columns. Reading the printed
  # rows would send the operator to force-re-materialize a payload that is current.
  local tree rc old recent
  tree="${BATS_TEST_TMPDIR}/aged"
  old="$(date -u -d '400 days ago' +%Y-%m-%dT%H:%M:%S.000000Z)"
  recent="$(date -u -d 'yesterday' +%Y-%m-%dT%H:%M:%S.000000Z)"
  make_session "${tree}" 01a1ffff "the aged lane" 6 12 1 0 0 0 20 "${old}" >/dev/null
  make_session "${tree}" 01a1gggg "the recent blank" 3 4 0 0 0 0 7 "${recent}" >/dev/null
  python3 - "${tree}/sessions/%2Fr/01a1ffff-0000-7000-8000-000000000000/signals.json" \
    <<'RFE_AGED_PIN' || return 1
import json
import sys

path = sys.argv[1]
doc = json.load(open(path, encoding="utf-8"))
doc["primaryModelId"] = "agent-xhigh"
doc["toolsUsed"] = ["read_file", "write"]
json.dump(doc, open(path, "w", encoding="utf-8"))
RFE_AGED_PIN
  rc="$(sweep "${BATS_TEST_TMPDIR}/aged-run" "${tree}" --repo /r --json --since 30)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the aged sweep exited ${rc}" >&2
    cat "${BATS_TEST_TMPDIR}/aged-run/err" >&2
    return 1
  }
  # The probe has to have been swept and the window to have done its work, or the silence below
  # would only prove that nothing ran.
  grep -qF -- '"sid": "01a1gggg"' "${BATS_TEST_TMPDIR}/aged-run/out" || {
    echo "the 30-day sweep printed no recent row, so it proved nothing:" >&2
    cat "${BATS_TEST_TMPDIR}/aged-run/out" "${BATS_TEST_TMPDIR}/aged-run/err" >&2
    return 1
  }
  if grep -qF -- '"sid": "01a1ffff"' "${BATS_TEST_TMPDIR}/aged-run/out"; then
    echo "the 30-day window kept the aged session, so the claim below is untested:" >&2
    cat "${BATS_TEST_TMPDIR}/aged-run/out" >&2
    return 1
  fi
  if grep -qF -- 'no session recorded a lane or a tool set' "${BATS_TEST_TMPDIR}/aged-run/err"; then
    echo "a window that hid the one attributed session called the payload stale:" >&2
    cat "${BATS_TEST_TMPDIR}/aged-run/err" >&2
    return 1
  fi
  # The same run owes the arithmetic, too. Two directories were considered, one row survived the
  # window, and nothing else on either stream accounts for the other -- the hand-pinned summary
  # alone let this pass with the four numbers short of the population beside them, so the closing
  # line is checked against the identity here rather than against a number this file believes.
  assert_summary_reconciles "${BATS_TEST_TMPDIR}/aged-run/err"
}

@test "reflect_and_evolve_skill: a --since clip names the directories it aged out" {
  local tree scratch rc last pre rc2 i sid old
  # --limit says when it cut the table down; --since used to age rows out of the run in silence.
  # Eight sessions 400 days old under a 90-day window closed on "summary: 0 ok, 0 warnings, 0
  # failed (of 8 session directories considered store-wide)" and "note: fan-out: 0 of 0 sessions
  # read spawned a subagent", with no line anywhere saying eight directories had left the window:
  # the three figures could not be added back up to the denominator beside them, and a store of
  # nothing but aged-out sessions read exactly like a repository with no sessions at all.
  tree="${BATS_TEST_TMPDIR}/aged-window"
  scratch="$(make_scratch)"
  old="$(date -u -d '400 days ago' +%Y-%m-%dT%H:%M:%S.000000Z)"
  for i in 1 2 3 4 5 6 7 8; do
    sid="$(printf '01a1d%03d' "${i}")"
    make_session "${tree}" "${sid}" "aged session ${i}" 4 9 0 0 0 0 20 "${old}" >/dev/null
  done
  rc="$(sweep "${scratch}/clip" "${tree}" --repo /r --since 90)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the clipped run exited ${rc}" >&2
    cat "${scratch}/clip/err" >&2
    return 1
  }
  grep -qxF -- 'note: dropping 8 session directories outside the --since window of 90 days; raise --since for the rest' \
    "${scratch}/clip/out" || {
    echo "a window that aged all eight directories out named none of them:" >&2
    grep -n '^note: ' "${scratch}/clip/out" >&2
    return 1
  }
  # The clip is a clip, not a claim: the directories stay in the closing denominator, which is the
  # only reason the note has to exist, and the run stays a clean read at 0.
  last="$(tail -n 1 "${scratch}/clip/out")"
  [[ "${last}" == "summary: 0 ok, 0 warnings, 0 failed (of 8 session directories considered store-wide)" ]] || {
    echo "the clipped run closed with '${last}', expected the eight it considered" >&2
    return 1
  }
  assert_summary_reconciles "${scratch}/clip/out"
  # A note about a clip is owed only by a run that clipped: widen the window over the same store
  # and the line has to go, or every run reads as though it had dropped something.
  rc="$(sweep "${scratch}/wide" "${tree}" --repo /r --since 900)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the unclipped run exited ${rc}" >&2
    cat "${scratch}/wide/err" >&2
    return 1
  }
  if grep -q '^note: dropping ' "${scratch}/wide/out"; then
    echo "a window that aged nothing out still printed the clip note:" >&2
    grep -n '^note: ' "${scratch}/wide/out" >&2
    return 1
  fi
  [[ "$(grep -c '^01a1' "${scratch}/wide/out")" -eq 8 ]] || {
    echo "--since 900 did not keep all eight sessions" >&2
    return 1
  }
  # Both streams, like the truncation note beside it: a --json reader holds the objects and the
  # summary and has the same right to know what the window threw away.
  rc="$(sweep "${scratch}/json" "${tree}" --repo /r --since 90 --json)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the clipped --json run exited ${rc}" >&2
    cat "${scratch}/json/err" >&2
    return 1
  }
  grep -qF -- 'note: dropping 8 session directories outside the --since window of 90 days' \
    "${scratch}/json/err" || {
    echo "the clipped --json run named no window clip on the prose stream:" >&2
    grep -n '^note: ' "${scratch}/json/err" >&2
    return 1
  }
  if grep -q '^note: ' "${scratch}/json/out"; then
    echo "the clip note landed on the machine-readable stream:" >&2
    grep -n '^note: ' "${scratch}/json/out" >&2
    return 1
  fi
  # The pair: with the note taken back out the same run says nothing about the eight it dropped,
  # and its four closing figures no longer add up -- which is the reader-side defect, not a line of
  # prose missing.
  pre="${scratch}/pre-fix.py"
  prechange_sweeper "${pre}" since-clip-note || return 1
  local SWEEPER="${pre}"
  rc2="$(sweep "${scratch}/pre" "${tree}" --repo /r --since 90)"
  [[ "${rc2}" -eq 0 ]] || {
    echo "the pre-change clipped run exited ${rc2}, expected the same 0" >&2
    cat "${scratch}/pre/out" "${scratch}/pre/err" >&2
    return 1
  }
  if grep -q '^note: dropping ' "${scratch}/pre/out"; then
    echo "the pre-change run already disclosed the clip, so the claim above proves nothing:" >&2
    grep -n '^note: dropping ' "${scratch}/pre/out" >&2
    return 1
  fi
  if assert_summary_reconciles "${scratch}/pre/out" 2>/dev/null; then
    echo "the pre-change run's closing figures still added up without naming what the window" \
      "dropped, so the note above is decoration:" >&2
    tail -n 1 "${scratch}/pre/out" >&2
    return 1
  fi
  assert_ascii "${scratch}/clip/out"
  assert_ascii "${scratch}/json/err"
}

@test "reflect_and_evolve_skill: the documented default window is swept by a run naming no --since" {
  local tree scratch rc last recent aged
  # Every sweep in this file pins --since, because the shipped fixture's dates are fixed and would
  # otherwise rot the suite on the calendar -- and the cost was that the window the program
  # advertises, the 90 days a person actually gets when they type nothing, was never swept by
  # anything here. This store is built from the clock instead, so the run keeps the fresh row and
  # ages the other one out whatever day the suite runs, and a default that drifted either way shows
  # up as a wrong row or a wrong clip count rather than as silence.
  tree="${BATS_TEST_TMPDIR}/default-window"
  scratch="$(make_scratch)"
  recent="$(date -u -d 'yesterday' +%Y-%m-%dT%H:%M:%S.000000Z)"
  aged="$(date -u -d '400 days ago' +%Y-%m-%dT%H:%M:%S.000000Z)"
  make_session "${tree}" 01a1k001 "inside the default window" 4 9 0 0 0 0 20 "${recent}" >/dev/null
  make_session "${tree}" 01a1k002 "outside the default window" 6 12 1 0 0 0 20 "${aged}" >/dev/null
  local SWEEP_NO_SINCE=1
  rc="$(sweep "${scratch}/run" "${tree}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the unwindowed run exited ${rc}" >&2
    cat "${scratch}/run/err" >&2
    return 1
  }
  grep -q '^01a1k001 ' "${scratch}/run/out" || {
    echo "the default window dropped a session from yesterday, so it is not the 90 days --help" \
      "advertises:" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  if grep -q '^01a1k002 ' "${scratch}/run/out"; then
    echo "the default window kept a session 400 days old, so no window was applied:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  fi
  grep -qF -- 'note: dropping 1 session directories outside the --since window of 90 days' \
    "${scratch}/run/out" || {
    echo "the unwindowed run aged one directory out and named none:" >&2
    grep -n '^note: ' "${scratch}/run/out" >&2
    return 1
  }
  last="$(tail -n 1 "${scratch}/run/out")"
  [[ "${last}" == "summary: 1 ok, 0 warnings, 0 failed (of 2 session directories considered store-wide)" ]] || {
    echo "the unwindowed run closed with '${last}', expected one row kept of the two directories" >&2
    return 1
  }
  assert_summary_reconciles "${scratch}/run/out"
}

@test "reflect_and_evolve_skill: a folded label unescapes back to what the store held" {
  # cap_ascii's contract is that a reader can undo the fold, and undoing it means unicode_escape
  # over the printed value. A stored backslash has to survive that: doubled on the way out, it
  # prints as two characters and comes back as the one the store held, rather than turning a
  # literal \x41 in a title into an A, or a literal \n into a second line.
  local tree rc
  tree="${BATS_TEST_TMPDIR}/unescape"
  make_session "${tree}" 01a1jjjj "placeholder" 3 5 0 0 0 0 6 \
    "2026-11-18T09:00:00.000000Z" >/dev/null
  # The title is written with json.dump, not through make_session's printf: the store holds a
  # literal backslash, which JSON spells as two of them, and a hand-quoted \x41 in the file is an
  # escape the decoder refuses outright -- which would skip the session and test nothing.
  python3 - "${tree}/sessions/%2Fr/01a1jjjj-0000-7000-8000-000000000000/summary.json" \
    <<'RFE_UNESCAPE_FIXTURE' || return 1
import json
import sys

path = sys.argv[1]
doc = json.load(open(path, encoding="utf-8"))
doc["generated_title"] = "path \\x41 and \\n end"
json.dump(doc, open(path, "w", encoding="utf-8"))
RFE_UNESCAPE_FIXTURE
  rc="$(sweep "${BATS_TEST_TMPDIR}/unescape-run" "${tree}" --repo /r --json)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the unescape probe exited ${rc}" >&2
    cat "${BATS_TEST_TMPDIR}/unescape-run/err" >&2
    return 1
  }
  # The table has to print the same folded label the JSON line holds: the row is built from cells
  # that each folded on their own way in, so a row-level fold there escapes the escapes a second
  # time and the two streams disagree on one stored backslash.
  local prc
  prc="$(sweep "${BATS_TEST_TMPDIR}/unescape-plain" "${tree}" --repo /r)"
  [[ "${prc}" -eq 0 ]] || {
    echo "the unescape probe's plain run exited ${prc}" >&2
    cat "${BATS_TEST_TMPDIR}/unescape-plain/err" >&2
    return 1
  }
  grep -qF -- 'path \\x41 and \\n end' "${BATS_TEST_TMPDIR}/unescape-plain/out" || {
    echo "the table did not print the doubled label the JSON line holds:" >&2
    cat "${BATS_TEST_TMPDIR}/unescape-plain/out" >&2
    return 1
  }
  python3 - "${BATS_TEST_TMPDIR}/unescape-run/out" <<'RFE_UNESCAPE_CHECK' || return 1
import json
import sys

rows = [json.loads(line) for line in open(sys.argv[1], encoding="utf-8") if line.strip()]
if len(rows) != 1:
    raise SystemExit("expected one probe row, got %d" % len(rows))
title = rows[0]["title"]
stored = "path \\x41 and \\n end"
if title != "path \\\\x41 and \\\\n end":
    raise SystemExit("title is %r, expected the stored backslashes doubled" % title)
back = title.encode("ascii", "backslashreplace").decode("unicode_escape")
if back != stored:
    raise SystemExit("unicode_escape returned %r, expected the stored %r" % (back, stored))
RFE_UNESCAPE_CHECK
}

@test "reflect_and_evolve_skill: an out-of-range --since is a usage error and never a traceback" {
  local scratch rc last
  # timedelta(days=) takes a magnitude up to 999999999 and raises OverflowError past it (an int
  # too wide for C overflows it even earlier), and run() built one straight from --since while
  # main() only refused the negatives. Unbounded, the one flag the docstring calls a usage error
  # ended the run on a traceback with exit 1 and no closing summary line, which a reader cannot
  # tell apart from a store that broke.
  scratch="$(make_scratch)"
  rc="$(sweep "${scratch}/huge" "${FIXTURE}" --repo /r --since 1000000000)"
  [[ "${rc}" -eq 2 ]] || {
    echo "--since 1000000000 exited ${rc}, expected the 2 every other usage error exits with" >&2
    cat "${scratch}/huge/out" "${scratch}/huge/err" >&2
    return 1
  }
  if grep -qE 'Traceback|OverflowError' "${scratch}/huge/out" "${scratch}/huge/err"; then
    echo "--since 1000000000 escaped as a traceback instead of a refusal:" >&2
    grep -nE 'Traceback|OverflowError' "${scratch}/huge/out" "${scratch}/huge/err" >&2
    return 1
  fi
  [[ ! -s "${scratch}/huge/out" ]] || {
    echo "--since 1000000000 printed a table before refusing:" >&2
    cat "${scratch}/huge/out" >&2
    return 1
  }
  grep -qE '^usage: ' "${scratch}/huge/err" || {
    echo "--since 1000000000 printed no 'usage:' line on stderr" >&2
    cat "${scratch}/huge/err" >&2
    return 1
  }
  grep -qF -- 'error: --since' "${scratch}/huge/err" || {
    echo "the refusal does not name --since, so an operator cannot see what to fix:" >&2
    cat "${scratch}/huge/err" >&2
    return 1
  }
  # The other shape: an int past what C can hold, which overflows timedelta before its days
  # magnitude is even checked.
  rc="$(sweep "${scratch}/wide" "${FIXTURE}" --repo /r --since=999999999999999999999)"
  [[ "${rc}" -eq 2 ]] || {
    echo "--since=999999999999999999999 exited ${rc}, expected 2" >&2
    cat "${scratch}/wide/out" "${scratch}/wide/err" >&2
    return 1
  }
  if grep -qE 'Traceback|OverflowError' "${scratch}/wide/out" "${scratch}/wide/err"; then
    echo "--since=999999999999999999999 escaped as a traceback:" >&2
    grep -nE 'Traceback|OverflowError' "${scratch}/wide/out" "${scratch}/wide/err" >&2
    return 1
  fi
  # And the bound has to sit at that ceiling rather than somewhere narrower: a window past any
  # real store is the ordinary way to ask for every session, so a legal value just under it (and
  # one at half of it) still prints the whole fixture.
  rc="$(sweep "${scratch}/bound" "${FIXTURE}" --repo /r --since 999999999)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the legal --since 999999999 exited ${rc}, expected 0" >&2
    cat "${scratch}/bound/out" "${scratch}/bound/err" >&2
    return 1
  }
  grep -qE '^01a1aaaa ' "${scratch}/bound/out" || {
    echo "a legal wide --since printed no row, so the refusal above is a tighter cap:" >&2
    cat "${scratch}/bound/out" "${scratch}/bound/err" >&2
    return 1
  }
  last="$(tail -n 1 "${scratch}/bound/out")"
  [[ "${last}" == "summary: 6 ok, 1 warnings, 0 failed (of 7 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 6 ok, 1 warnings, 0 failed (of 7 session directories considered store-wide)'" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: dropping a figure, its source, or its denominator turns that claim red" {
  # The perturbation probe: each figure is lifted out of its own line rather than the line
  # being deleted, because the seed carries several figures on one wrapped line and a whole-line
  # cut would reopen two gaps at once. Removing one phrase has to reopen exactly its own gap.
  local copy gaps
  for needle in \
    'peak <p> of <slots> slots' \
    '//scripts:subagent-check' \
    'Type no width, box count, or stream count' \
    '<alias>=<count>'; do
    copy="${BATS_TEST_TMPDIR}/skill-$(tr -dc a-z0-9 </dev/urandom | head -c 6).md"
    cp "${SKILL}" "${copy}"
    sed -i "s|${needle}||" "${copy}"
    grep -qF -- "${needle}" "${copy}" && {
      echo "the probe did not remove '${needle}'" >&2
      return 1
    }
    gaps="$(saturation_gaps "${copy}")"
    [[ -n "${gaps}" ]] || {
      echo "removing '${needle}' reopened nothing" >&2
      return 1
    }
    [[ "$(wc -l <<<"${gaps}")" == "1" ]] || {
      echo "removing '${needle}' reopened more than its own gap:" >&2
      printf '%s\n' "${gaps}" >&2
      return 1
    }
    grep -qF -- "${needle}" <<<"${gaps}" || {
      echo "removing '${needle}' did not name its own gap; got:" >&2
      printf '%s\n' "${gaps}" >&2
      return 1
    }
  done
}

@test "reflect_and_evolve_skill: each store shape the sweeper can hand back is a load-bearing clause" {
  # The perturbation probe for the three store shapes the sweeper actually returns, measured
  # against a real store, a store holding nothing readable, and a refused --store: a lane mix the
  # note truncates, a peak that could be priced against either ceiling, and a sweep whose store
  # held nothing readable, so it carries no `note: fan-out children:` line while the bare
  # `note: fan-out:` line still prints. Each phrase is lifted out of its own line, so deleting it
  # has to reopen exactly the gap it answers and no other, and the untouched seed has to answer
  # every one of them. Same probe shape as the figure checks above.
  local copy gaps
  for needle in \
    'as that note prints it' \
    '+N more (M sessions)' \
    'figure that same note prints, and nothing else' \
    'note: slot ceiling = <n>, read off <key>' \
    'the fallback disclosure the sweeper prints' \
    'keep it out of the peak' \
    'in place of that note' \
    'mark saturation unmeasured'; do
    copy="${BATS_TEST_TMPDIR}/skill-store-shape-$(tr -dc a-z0-9 </dev/urandom | head -c 6).md"
    cp "${SKILL}" "${copy}"
    sed -i "s|${needle}||" "${copy}"
    grep -qF -- "${needle}" "${copy}" && {
      echo "the probe did not remove '${needle}'" >&2
      return 1
    }
    gaps="$(saturation_gaps "${copy}")"
    [[ -n "${gaps}" ]] || {
      echo "removing '${needle}' reopened nothing" >&2
      return 1
    }
    [[ "$(wc -l <<<"${gaps}")" == "1" ]] || {
      echo "removing '${needle}' reopened more than its own gap:" >&2
      printf '%s\n' "${gaps}" >&2
      return 1
    }
    grep -qF -- "${needle}" <<<"${gaps}" || {
      echo "removing '${needle}' did not name its own store-shape gap; got:" >&2
      printf '%s\n' "${gaps}" >&2
      return 1
    }
  done
  [[ -z "$(saturation_gaps "${SKILL}")" ]] || {
    echo "the seed as written does not answer every store-shape sub-claim" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: a FIFO where a signals.json belongs is one error line, not a hung run" {
  local tree good bad linked rc last scratch
  # open() on a FIFO blocks until a writer arrives, and a store entry is free to be one: a
  # hand-made signals.json, a leftover mkfifo, a device node planted by anything that can write
  # the profile. Unguarded it wedged the whole sweep with no row and no summary line, so the one
  # seam that opens the file has to refuse anything that is not a regular file and let the run
  # go on. SWEEP_TIMEOUT turns a hang into exit 124 rather than a stalled suite.
  tree="${BATS_TEST_TMPDIR}/fifo"
  scratch="$(make_scratch)"
  good="$(make_session "${tree}" 01a1kkkk "the readable neighbour" 5 11 0 0 0 0 8 \
    "2026-11-18T09:00:00.000000Z")"
  bad="$(make_session "${tree}" 01a1jjjj "the fifo one" 4 9 1 0 0 0 6 \
    "2026-11-18T10:00:00.000000Z")"
  [[ -s "${good}/signals.json" ]] || {
    echo "the probe tree built no readable neighbour session, so the claim would be vacuous" >&2
    return 1
  }
  rm -f "${bad}/signals.json"
  mkfifo "${bad}/signals.json"
  [[ -p "${bad}/signals.json" ]] || {
    echo "the probe built no FIFO at ${bad}/signals.json, so the claim would be vacuous" >&2
    return 1
  }
  # The store rides a per-owner volume every one of that owner's workspaces mounts, so a sibling
  # can plant a link under a session name that points at a regular file anywhere on the box. What
  # sits on the far side is not this store's to read, so the guard is on the link itself: this
  # pair is refused the way an unreadable file is and only the neighbour prints a row.
  linked="$(make_session "${tree}" 01a1llll "the symlinked pair" 3 7 0 0 0 0 5 \
    "2026-11-18T09:00:00.000000Z")"
  mkdir -p "${tree}/outside"
  mv "${linked}/summary.json" "${tree}/outside/summary.json"
  mv "${linked}/signals.json" "${tree}/outside/signals.json"
  ln -s "${tree}/outside/summary.json" "${linked}/summary.json"
  ln -s "${tree}/outside/signals.json" "${linked}/signals.json"
  [[ -L "${linked}/summary.json" && -f "${linked}/signals.json" ]] || {
    echo "the probe built no symlinked pair, so the claim would be vacuous" >&2
    return 1
  }
  local SWEEP_TIMEOUT=20
  rc="$(sweep "${scratch}/run" "${tree}" --repo /r)"
  [[ "${rc}" -eq 1 ]] || {
    echo "a FIFO signals.json exited ${rc} (124 is a hang timeout), expected 1, the status of a" \
      "run that carried on and reported a failure" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  grep -qF -- 'error: 01a1jjjj could not be read:' "${scratch}/run/out" || {
    echo "the FIFO produced no error: line naming its session" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  if grep -qE '^01a1jjjj ' "${scratch}/run/out"; then
    echo "the session holding the FIFO still printed a table row:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  fi
  grep -qE '^01a1kkkk ' "${scratch}/run/out" || {
    echo "the FIFO stopped the readable neighbour from printing:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  }
  if grep -qE '^01a1llll ' "${scratch}/run/out"; then
    echo "the run printed a row for a session whose files are links:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  fi
  grep -qF -- 'error: 01a1llll could not be read: summary.json is a symlink' "${scratch}/run/out" || {
    echo "the symlinked pair produced no error: line naming it a symlink" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  last="$(tail -n 1 "${scratch}/run/out")"
  [[ "${last}" == "summary: 1 ok, 0 warnings, 2 failed (of 3 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 0 warnings, 2 failed (of 3 session directories considered store-wide)'" >&2
    return 1
  }
}

# spawner_tail_gaps <file> - print one line per sub-claim the step-1 reading of the sweeper's
# zero-spawner tail fails to answer, and nothing when it answers all of them. The sweeper prints
# that tail (`session_signals.py`, fan_out_note) when every session it judged is a recorded child,
# and the store keeps no child-to-parent link, so a worktree-hosted parent reads as nobody having
# dispatched. Each needle is a phrase the clause has to carry verbatim and each sits on one line of
# its own, so a probe can delete it: the tail quoted, the remedy the tail itself names, the
# worktree-hosted parent that explains the zero, the right reading, and the counter-literal - the
# wrong reading the clause has to refuse out loud. A page that only transcribed the tail answers
# none of them.
spawner_tail_gaps() {
  local file="${1}" step pair needle why
  step="$(subsection "${file}" "#### Collect the real signal first")"
  if [[ -z "${step}" ]]; then
    echo "no '#### Collect the real signal first' section in ${file}"
    return 0
  fi
  for pair in \
    'no spawner in this sweep|the tail the sweeper prints, quoted verbatim' \
    'name the dispatching store with --store|the remedy that tail carries' \
    'worktree-hosted parent|the parent whose children sit in the worktree store' \
    'never read the spawner|the reading that says the sweep missed the spawner' \
    'not a run that fanned out to nobody|the counter-literal refusing an un-dispatched run' \
    'reporting the run unfanned|the report the zero must not be allowed to produce'; do
    needle="${pair%%|*}"
    why="${pair##*|}"
    grep -qF -- "${needle}" <<<"${step}" || echo "missing ${why}: ${needle}"
  done
}

# checker_provenance_gaps <file> - print one line per sub-claim the step-5 report shape fails to
# answer about which copy of the plan checker answered. Both reflection pages run their fleet's
# width gate out of a checker this repository also ships, so a run that quotes a verdict without
# naming the file that printed it can certify rules the copy it drove never enforced. The counter-
# literal is the booted path: naming it as the copy to drive is the failure, so the page has to
# carry the tree path and must never carry the booted one.
checker_provenance_gaps() {
  local file="${1}" step pair needle why
  step="$(report_shape_section "${file}")"
  if [[ -z "${step}" ]]; then
    echo "no '### 5. Validate and Summarize' section in ${file}"
    return 0
  fi
  for pair in \
    'note: checker <path> (<n> lines)|the provenance line the report has to quote' \
    '~/.agents/skills/|the booted copy named as the suspect' \
    'templates/common/ez-micro-plan.plan_check.py|the tree copy the run has to drive instead' \
    'certifies a gate it never ran|the refusal of a report that names no checker'; do
    needle="${pair%%|*}"
    why="${pair##*|}"
    grep -qF -- "${needle}" <<<"${step}" || echo "missing ${why}: ${needle}"
  done
  if grep -qF -- 'skills/ez-micro-plan' <<<"${step}"; then
    echo "names the booted checker as the one to drive: skills/ez-micro-plan"
  fi
}

@test "reflect_and_evolve_skill: the zero-spawner tail is read as an unread store, not an unfanned run" {
  # The measured failure: a sweep of a worktree-hosted fleet printed zero spawners because the
  # parent sits in another store, and the reflection read that as a run that never fanned out. The
  # sweeper already says so in its own tail (fan_out_note's spawner_outside clause); the body's job
  # is to tell the run what that line means and to send it back with --store.
  local gaps
  gaps="$(spawner_tail_gaps "${SKILL}")"
  [[ -z "${gaps}" ]] || {
    printf '%s\n' "${gaps}" >&2
    echo "step 1 does not read the sweeper's zero-spawner tail as a store it never looked at" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: an empty --home or --repo refuses instead of reading the fallback store" {
  local fake src src2 rc out err cwd_dir cwd_abs store when
  # A flag handed an empty string used to read as though it had never been passed, so --home
  # "$MISSET_VAR" fell back to $GROK_HOME or ~/.grok and printed the operator's own sessions
  # under a command that asked for something else, and --repo '' fell back to the cwd the same
  # way. Both stores the two flags can fall back to are planted here, so the silence below can
  # only mean the fallback was refused, and the same trees prove an absent flag still resolves.
  fake="${BATS_TEST_TMPDIR}/fake-profile"
  when="2026-11-18T09:00:00.000000Z"
  src="$(make_session "${fake}/.grok" 01a1mmmm "planted in the home fallback" 5 11 0 0 0 0 8 \
    "${when}")"
  [[ -s "${src}/summary.json" ]] || {
    echo "no session was planted at the home fallback, so the claim would be vacuous" >&2
    return 1
  }
  # GROK_HOME is set to the empty string on purpose: that is a variable an operator exported but
  # left empty, and the fallback chain below has to answer it with ~/.grok under HOME.
  # shellcheck disable=SC1007  # the empty assignment is the value, not a typo
  rc="$(HOME="${fake}" GROK_HOME= sweep "${BATS_TEST_TMPDIR}/empty-home" "" --repo /r)"
  [[ "${rc}" -eq 2 ]] || {
    echo "--home '' exited ${rc}, expected the 2 of a usage error" >&2
    cat "${BATS_TEST_TMPDIR}/empty-home/out" "${BATS_TEST_TMPDIR}/empty-home/err" >&2
    return 1
  }
  if grep -qF -- '01a1mmmm' "${BATS_TEST_TMPDIR}/empty-home/out" \
    "${BATS_TEST_TMPDIR}/empty-home/err"; then
    echo "--home '' read the fallback store and printed its row:" >&2
    grep -nF -- '01a1mmmm' "${BATS_TEST_TMPDIR}/empty-home/out" \
      "${BATS_TEST_TMPDIR}/empty-home/err" >&2
    return 1
  fi
  [[ ! -s "${BATS_TEST_TMPDIR}/empty-home/out" ]] || {
    echo "--home '' printed a table before refusing:" >&2
    cat "${BATS_TEST_TMPDIR}/empty-home/out" >&2
    return 1
  }
  grep -qF -- 'error: --home' "${BATS_TEST_TMPDIR}/empty-home/err" || {
    echo "the refusal does not name --home" >&2
    cat "${BATS_TEST_TMPDIR}/empty-home/err" >&2
    return 1
  }
  # The absent-flag side of the same seam, which must keep working exactly as documented: with no
  # --home the run still resolves ~/.grok under HOME, and the planted row prints.
  out="${BATS_TEST_TMPDIR}/fallback-home.out"
  err="${BATS_TEST_TMPDIR}/fallback-home.err"
  # shellcheck disable=SC1007  # the empty GROK_HOME is the value under test
  HOME="${fake}" GROK_HOME= python3 "${SWEEPER}" --repo /r --since "${WINDOW}" \
    >"${out}" 2>"${err}" || {
    echo "the run with no --home exited $?, expected 0" >&2
    cat "${err}" >&2
    return 1
  }
  grep -qE '^01a1mmmm ' "${out}" || {
    echo "a run with no --home no longer falls back to ~/.grok, so the guard overreached:" >&2
    cat "${out}" "${err}" >&2
    return 1
  }
  # Now the cwd fallback, planted under the store directory the cwd escapes to.
  cwd_dir="${BATS_TEST_TMPDIR}/cwdrepo"
  mkdir -p "${cwd_dir}"
  # os.path.abspath(os.getcwd()) is the physical path, so the store name has to come from pwd -P
  # rather than from ${BATS_TEST_TMPDIR} as spelled here.
  cwd_abs="$(cd "${cwd_dir}" && pwd -P)"
  store="${fake}/.grok/sessions/$(printf '%s' "${cwd_abs}" | sed 's|/|%2F|g')"
  mkdir -p "${store}"
  src2="$(make_session "${BATS_TEST_TMPDIR}/cwd-src" 01a1nnnn "planted in the cwd fallback" \
    3 7 0 0 0 0 5 "${when}")"
  mv "${src2}" "${store}/01a1nnnn-0000-7000-8000-000000000000"
  [[ -s "${store}/01a1nnnn-0000-7000-8000-000000000000/summary.json" ]] || {
    echo "no session was planted at the cwd fallback, so the claim would be vacuous" >&2
    return 1
  }
  out="${BATS_TEST_TMPDIR}/empty-repo.out"
  err="${BATS_TEST_TMPDIR}/empty-repo.err"
  rc=0
  ( cd "${cwd_dir}" && python3 "${SWEEPER}" --home "${fake}/.grok" --repo '' \
      --since "${WINDOW}" >"${out}" 2>"${err}" ) || rc="${?}"
  [[ "${rc}" -eq 2 ]] || {
    echo "--repo '' exited ${rc}, expected the 2 of a usage error" >&2
    cat "${out}" "${err}" >&2
    return 1
  }
  if grep -qF -- '01a1nnnn' "${out}" "${err}"; then
    echo "--repo '' read the cwd fallback and printed its row:" >&2
    grep -nF -- '01a1nnnn' "${out}" "${err}" >&2
    return 1
  fi
  [[ ! -s "${out}" ]] || {
    echo "--repo '' printed a table before refusing:" >&2
    cat "${out}" >&2
    return 1
  }
  grep -qF -- 'error: --repo' "${err}" || {
    echo "the refusal does not name --repo" >&2
    cat "${err}" >&2
    return 1
  }
  out="${BATS_TEST_TMPDIR}/fallback-repo.out"
  err="${BATS_TEST_TMPDIR}/fallback-repo.err"
  rc=0
  ( cd "${cwd_dir}" && python3 "${SWEEPER}" --home "${fake}/.grok" \
      --since "${WINDOW}" >"${out}" 2>"${err}" ) || rc="${?}"
  [[ "${rc}" -eq 0 ]] || {
    echo "the run with no --repo exited ${rc}, expected 0" >&2
    cat "${err}" >&2
    return 1
  }
  grep -qE '^01a1nnnn ' "${out}" || {
    echo "a run with no --repo no longer falls back to the cwd, so the guard overreached:" >&2
    cat "${out}" "${err}" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: a symlinked signals.json is one error line and the neighbour still prints" {
  local tree scratch good victim decoy rc last
  # The store rides the per-owner sessions volume that every one of that owner's workspaces
  # mounts, so a sibling workspace is free to drop a file anywhere on the box and a link where a
  # signals.json belongs. A stat followed by an open let that link name the far file and print its
  # counters as this session's; the open is now O_NOFOLLOW with the type taken off the descriptor,
  # so the link is refused as its own error line and the session beside it still prints a row.
  tree="${BATS_TEST_TMPDIR}/link-file"
  scratch="$(make_scratch)"
  good="$(make_session "${tree}" 01a1kkkk "the readable neighbour" 5 11 0 0 0 0 8 \
    "2026-11-18T09:00:00.000000Z")"
  [[ -s "${good}/signals.json" ]] || {
    echo "the probe tree built no readable neighbour session, so the claim would be vacuous" >&2
    return 1
  }
  victim="$(make_session "${tree}" 01a1pppp "the linked one" 4 9 0 0 0 0 6 \
    "2026-11-18T10:00:00.000000Z")"
  decoy="${BATS_TEST_TMPDIR}/sibling-workspace"
  mkdir -p "${decoy}"
  python3 - "${decoy}/signals.json" <<'RFE_LINK_DECOY' || return 1
import json
import sys

# Counters no session in this store holds, so one of them reaching either stream means the run
# read through the link and served another tree's numbers up as this repository's friction.
json.dump({"turnCount": 424242, "toolCallCount": 424242, "toolFailureCount": 424242,
           "errorCount": 424242, "regenerationCount": 424242, "compactionCount": 424242,
           "contextWindowUsage": 99, "primaryModelId": "agent-xhigh",
           "toolsUsed": ["web_fetch"]}, open(sys.argv[1], "w", encoding="utf-8"))
RFE_LINK_DECOY
  rm -f "${victim}/signals.json"
  ln -s "${decoy}/signals.json" "${victim}/signals.json"
  [[ -L "${victim}/signals.json" ]] || {
    echo "the probe built no symlink at ${victim}/signals.json, so the claim would be vacuous" >&2
    return 1
  }
  rc="$(sweep "${scratch}/run" "${tree}" --repo /r)"
  [[ "${rc}" -eq 1 ]] || {
    echo "a symlinked signals.json exited ${rc}, expected 1, the status of a run that carried on and reported a failure" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  grep -qF -- 'error: 01a1pppp could not be read: signals.json is a symlink' \
    "${scratch}/run/out" || {
    echo "the symlink produced no error: line naming it a symlink, in the per-row shape:" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  local errors
  errors="$(grep -c '^error: ' "${scratch}/run/out")"
  [[ "${errors}" -eq 1 ]] || {
    echo "the symlinked file cost ${errors} error lines, expected the one per-row line" >&2
    cat "${scratch}/run/out" >&2
    return 1
  }
  if grep -qE '^01a1pppp ' "${scratch}/run/out"; then
    echo "the session whose signals.json is a link still printed a table row:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  fi
  grep -qE '^01a1kkkk ' "${scratch}/run/out" || {
    echo "the symlink stopped the readable neighbour from printing:" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  if grep -qF -- '424242' "${scratch}/run/out" "${scratch}/run/err"; then
    echo "a counter from the file behind the link reached the output, so it was read:" >&2
    grep -nF -- '424242' "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  fi
  last="$(tail -n 1 "${scratch}/run/out")"
  [[ "${last}" == "summary: 1 ok, 0 warnings, 1 failed (of 2 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 0 warnings, 1 failed (of 2 session directories considered store-wide)'" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: a symlinked session directory is skipped as a warning, not swept" {
  local tree scratch other moved good store rc last
  # Same volume, one level up: a link standing where a session directory belongs used to be
  # accepted by os.path.isdir, which follows it, so the whole tree behind the link was swept and
  # ranked as this repository's. The candidate is now lstat'ed and a link is skipped through the
  # same report path a bad row takes, so it shows as the warning it is and counts.
  tree="${BATS_TEST_TMPDIR}/link-dir"
  scratch="$(make_scratch)"
  store="${tree}/sessions/%2Fr"
  good="$(make_session "${tree}" 01a1kkkk "the readable neighbour" 5 11 0 0 0 0 8 \
    "2026-11-18T09:00:00.000000Z")"
  [[ -s "${good}/signals.json" ]] || {
    echo "the probe tree built no readable neighbour session, so the claim would be vacuous" >&2
    return 1
  }
  other="${BATS_TEST_TMPDIR}/elsewhere"
  moved="$(make_session "${other}" 01a1qqqq "the linked session dir" 9 20 4 3 0 0 7 \
    "2026-11-18T09:00:00.000000Z")"
  [[ -s "${moved}/signals.json" ]] || {
    echo "the probe built no session behind the link, so the claim would be vacuous" >&2
    return 1
  }
  ln -s "${moved}" "${store}/01a1qqqq-0000-7000-8000-000000000000"
  [[ -L "${store}/01a1qqqq-0000-7000-8000-000000000000" ]] || {
    echo "the probe built no symlinked session directory, so the claim would be vacuous" >&2
    return 1
  }
  rc="$(sweep "${scratch}/run" "${tree}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "a symlinked session directory exited ${rc}, expected 0" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  grep -qF -- 'warning: 01a1qqqq is a symlink, skipped' "${scratch}/run/out" || {
    echo "the symlinked session directory printed no warning naming it:" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  if grep -qE '^01a1qqqq ' "${scratch}/run/out"; then
    echo "the run swept the tree behind the link and printed it as a row:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  fi
  if grep -qF -- 'the linked session dir' "${scratch}/run/out" "${scratch}/run/err"; then
    echo "a title from behind the linked session directory reached the output:" >&2
    grep -nF -- 'the linked session dir' "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  fi
  grep -qE '^01a1kkkk ' "${scratch}/run/out" || {
    echo "the linked directory stopped the readable neighbour from printing:" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  last="$(tail -n 1 "${scratch}/run/out")"
  # The link sits inside the denominator: it produced the warning above, so the population the
  # warning is divided by has to hold the directory that produced it. 1 row + 1 warning = 2.
  [[ "${last}" == "summary: 1 ok, 1 warnings, 0 failed (of 2 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 1 warnings, 0 failed (of 2 session directories considered store-wide)'" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: a store of nothing but linked session directories reconciles its counters" {
  local tree scratch other moved sid links rc last want pre preout preerr
  # The population the closing line divides by has to hold every entry that produced a line. The
  # link arm warned and skipped while seen was only raised below it, so a store of nothing but
  # links closed with "0 ok, 2 warnings, 0 failed (of 0 session directories ...)": two outcomes out
  # of a population of zero, and a reader who added the halves got a number no store held.
  tree="${BATS_TEST_TMPDIR}/links-only"
  other="${BATS_TEST_TMPDIR}/behind-the-links"
  scratch="$(make_scratch)"
  mkdir -p "${tree}/sessions/%2Fr"
  local i
  for i in 1 2 3; do
    sid="01a1lk0${i}"
    moved="$(make_session "${other}" "${sid}" "the linked session ${i}" 9 20 4 3 0 0 7 \
      "2026-11-18T09:00:00.000000Z")"
    [[ -s "${moved}/signals.json" ]] || {
      echo "the probe built no session behind link ${sid}, so the link would name nothing" >&2
      return 1
    }
    ln -s "${moved}" "${tree}/sessions/%2Fr/${sid}-0000-7000-8000-000000000000"
    [[ -L "${tree}/sessions/%2Fr/${sid}-0000-7000-8000-000000000000" ]] || {
      echo "the probe built no symlinked session directory for ${sid}" >&2
      return 1
    }
  done
  links="$(find "${tree}/sessions/%2Fr" -mindepth 1 -maxdepth 1 -type l | wc -l)"
  [[ "${links}" -eq 3 ]] || {
    echo "the store holds ${links} linked session directories, expected 3" >&2
    return 1
  }
  rc="$(sweep "${scratch}/run" "${tree}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "a store of nothing but links exited ${rc}, expected 0 -- a link is a skip, not a failure" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  [[ "$(grep -c 'is a symlink, skipped' "${scratch}/run/out")" -eq 3 ]] || {
    echo "the store of three links did not produce three warnings:" >&2
    grep -n '^warning: ' "${scratch}/run/out" >&2
    return 1
  }
  last="$(tail -n 1 "${scratch}/run/out")"
  want='summary: 0 ok, 3 warnings, 0 failed (of 3 session directories considered store-wide)'
  [[ "${last}" == "${want}" ]] || {
    echo "the closing line is '${last}', expected '${want}'" >&2
    return 1
  }
  assert_summary_reconciles "${scratch}/run/out"
  # The pair: with the count taken back below the skip, the same three links are warned about and
  # then vanish from the population they are divided by.
  pre="${scratch}/pre-fix.py"
  prechange_sweeper "${pre}" link-not-counted || return 1
  preout="${scratch}/pre/out"
  preerr="${scratch}/pre/err"
  mkdir -p "${scratch}/pre"
  # shellcheck disable=SC2086  # the sweeper's own argv, spelled here
  python3 "${pre}" --home "${tree}" --repo /r --since "${WINDOW}" >"${preout}" 2>"${preerr}" || {
    echo "the pre-fix run over the link-only store exited $?, expected the same 0" >&2
    cat "${preout}" "${preerr}" >&2
    return 1
  }
  [[ "$(grep -c 'is a symlink, skipped' "${preout}")" -eq 3 ]] || {
    echo "the pre-fix run never reached the three links this pair is the negative of:" >&2
    grep -n '^warning: ' "${preout}" >&2
    return 1
  }
  [[ "$(tail -n 1 "${preout}")" == \
    "summary: 0 ok, 3 warnings, 0 failed (of 0 session directories considered store-wide)" ]] || {
    echo "the pre-fix closing line is '$(tail -n 1 "${preout}")', expected the three warnings to be" \
      "billed to a population of zero, so the assertion above proves nothing:" >&2
    tail -n 3 "${preout}" >&2
    return 1
  }
  assert_ascii "${scratch}/run/out"
  assert_ascii "${scratch}/run/err"
}

@test "reflect_and_evolve_skill: a store of a row, a link, an unparsable file, and an unreadable one reconciles" {
  local tree scratch other moved rc last want
  # The four outcomes one sweep can reach for one directory -- a row, a warning, a warning, an error
  # -- each owe the closing line one field, and all four sit inside the population those fields are
  # divided by. Pinning one of each is what makes the identity a claim about the sweep rather than
  # about one fixture shape.
  tree="${BATS_TEST_TMPDIR}/mixed"
  other="${BATS_TEST_TMPDIR}/mixed-behind"
  scratch="$(make_scratch)"
  local row link broken unread
  row="$(make_session "${tree}" 01a1mx01 "the readable row" 5 11 0 0 0 0 8 \
    "2026-11-18T09:00:00.000000Z")"
  [[ -s "${row}/signals.json" ]] || {
    echo "the probe built no readable session, so the row half of the store is missing" >&2
    return 1
  }
  moved="$(make_session "${other}" 01a1mx02 "the linked session" 9 20 4 3 0 0 7 \
    "2026-11-18T09:00:00.000000Z")"
  [[ -s "${moved}/signals.json" ]] || {
    echo "the probe built no session behind the link, so the link half of the store is missing" >&2
    return 1
  }
  link="${tree}/sessions/%2Fr/01a1mx02-0000-7000-8000-000000000000"
  ln -s "${moved}" "${link}"
  [[ -L "${link}" ]] || {
    echo "the probe built no symlinked session directory, so the link half is not a link" >&2
    return 1
  }
  broken="$(make_session "${tree}" 01a1mx03 "the unparsable session" 4 9 0 0 0 0 6 \
    "2026-11-18T09:00:00.000000Z")"
  printf '"not a session document"\n' >"${broken}/signals.json"
  [[ -s "${broken}/signals.json" ]] || {
    echo "the probe planted no unparsable signals.json under ${broken}" >&2
    return 1
  }
  unread="$(make_session "${tree}" 01a1mx04 "the unreadable session" 4 9 0 0 0 0 6 \
    "2026-11-18T09:00:00.000000Z")"
  make_unreadable "${unread}/signals.json"
  [[ ! -r "${unread}/signals.json" ]] || {
    echo "the probe planted a signals.json under ${unread} this run can still read, so the failure" \
      "half of the store is missing" >&2
    return 1
  }
  rc="$(sweep "${scratch}/run" "${tree}" --repo /r)"
  [[ "${rc}" -eq 1 ]] || {
    echo "the store holding one unreadable session exited ${rc}, expected 1" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  last="$(tail -n 1 "${scratch}/run/out")"
  want='summary: 1 ok, 2 warnings, 1 failed (of 4 session directories considered store-wide)'
  [[ "${last}" == "${want}" ]] || {
    echo "the closing line is '${last}', expected '${want}'" >&2
    return 1
  }
  assert_summary_reconciles "${scratch}/run/out"
  assert_ascii "${scratch}/run/out"
  assert_ascii "${scratch}/run/err"
}

@test "reflect_and_evolve_skill: an oversized signals.json is refused by size and the run stays small" {
  local tree scratch good victim rc last rss
  # One session document is a few hundred bytes, so a megabyte-scale file under a store name is a
  # planted file rather than a session. read() with no bound made the sweep pay for all of it at
  # --limit 1 (a 160 MB plant measured 776 MiB of peak RSS), which turns one hostile directory
  # into a memory exhaustion on every reflection run. The read is now bounded by MAX_SIGNAL_BYTES
  # and a bigger file is reported the way an unreadable one already is, naming its size.
  tree="${BATS_TEST_TMPDIR}/oversize"
  scratch="$(make_scratch)"
  good="$(make_session "${tree}" 01a1kkkk "the readable neighbour" 5 11 0 0 0 0 8 \
    "2026-11-18T09:00:00.000000Z")"
  victim="$(make_session "${tree}" 01a1vvvv "the oversized one" 4 9 0 0 0 0 6 \
    "2026-11-18T10:00:00.000000Z")"
  python3 - "${victim}/signals.json" <<'RFE_BIG_FILE' || return 1
import sys

with open(sys.argv[1], "wb") as fh:
    # Sparse: st_size names 200 MiB with nothing behind it, which is exactly what a hostile
    # directory costs a sweep that reads whatever it finds.
    fh.truncate(209715200)
RFE_BIG_FILE
  [[ "$(wc -c <"${victim}/signals.json")" -eq 209715200 ]] || {
    echo "the probe built no oversized signals.json, so the claim would be vacuous" >&2
    return 1
  }
  rc="$(sweep "${scratch}/run" "${tree}" --repo /r --limit 1)"
  [[ "${rc}" -eq 1 ]] || {
    echo "an oversized signals.json exited ${rc}, expected 1, the status of a run that carried on and reported a failure" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  grep -qF -- 'error: 01a1vvvv could not be read: signals.json is 209715200 bytes, over the 33554432 byte read cap' \
    "${scratch}/run/out" || {
    echo "the oversized file produced no error: line naming its size and the cap:" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  grep -qE '^MAX_SIGNAL_BYTES = 33554432$' "${SWEEPER}" || {
    echo "the cap named in the message is not the constant the read uses:" >&2
    grep -n 'MAX_SIGNAL_BYTES' "${SWEEPER}" >&2
    return 1
  }
  if grep -qE '^01a1vvvv ' "${scratch}/run/out"; then
    echo "the session holding the oversized file still printed a table row:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  fi
  grep -qE '^01a1kkkk ' "${scratch}/run/out" || {
    echo "the oversized file stopped the readable neighbour from printing:" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  # The refusal has to be cheap, not just quiet: peak child RSS is the measurement the audit
  # quoted, so an unbounded read fails here on the number rather than on the wording above.
  rss="$(python3 - "${SWEEPER}" "${tree}" "${WINDOW}" <<'RFE_BIG_RSS' || return 1
import resource
import subprocess
import sys

subprocess.run(
    [sys.executable, sys.argv[1], "--home", sys.argv[2], "--repo", "/r",
     "--since", sys.argv[3], "--limit", "1"],
    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
print(resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss // 1024)
RFE_BIG_RSS
)"
  [[ "${rss}" =~ ^[0-9]+$ ]] || {
    echo "the peak-RSS probe printed '${rss}', expected a MiB figure" >&2
    return 1
  }
  [[ "${rss}" -lt 128 ]] || {
    echo "the bounded read peaked at ${rss} MiB of child RSS, expected well under the 200 MiB file" >&2
    return 1
  }
  last="$(tail -n 1 "${scratch}/run/out")"
  [[ "${last}" == "summary: 1 ok, 0 warnings, 1 failed (of 2 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 0 warnings, 1 failed (of 2 session directories considered store-wide)'" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: a %-escaped --repo refuses instead of selecting another store" {
  local scratch rc last
  # The store key is the absolute cwd with every slash spelled %2F, so a value that already
  # carries an escape names some other repository's store: --repo '/a%2Fb' sweeps the sessions of
  # the cwd /a/b, and since no printed line names the store, that friction reads as this
  # repository's own. It is refused at the same seam as the two empty values, as a usage error.
  scratch="$(make_scratch)"
  rc="$(sweep "${scratch}/pct" "${FIXTURE}" --repo '/a%2Fb')"
  [[ "${rc}" -eq 2 ]] || {
    echo "--repo '/a%2Fb' exited ${rc}, expected the 2 every other usage error exits with" >&2
    cat "${scratch}/pct/out" "${scratch}/pct/err" >&2
    return 1
  }
  if grep -qE 'Traceback|Error:' "${scratch}/pct/out" "${scratch}/pct/err"; then
    echo "a %-escaped --repo escaped as a traceback instead of a refusal:" >&2
    grep -nE 'Traceback|Error:' "${scratch}/pct/out" "${scratch}/pct/err" >&2
    return 1
  fi
  [[ ! -s "${scratch}/pct/out" ]] || {
    echo "a %-escaped --repo printed a table before refusing:" >&2
    cat "${scratch}/pct/out" >&2
    return 1
  }
  grep -qE '^usage: ' "${scratch}/pct/err" || {
    echo "a %-escaped --repo printed no 'usage:' line on stderr" >&2
    cat "${scratch}/pct/err" >&2
    return 1
  }
  grep -qF -- 'error: --repo' "${scratch}/pct/err" || {
    echo "the refusal does not name --repo, so an operator cannot see what to fix:" >&2
    cat "${scratch}/pct/err" >&2
    return 1
  }
  local errlines
  errlines="$(grep -c 'error: ' "${scratch}/pct/err")"
  [[ "${errlines}" -eq 1 ]] || {
    echo "the refusal printed ${errlines} error: lines, expected the one usage error" >&2
    cat "${scratch}/pct/err" >&2
    return 1
  }
  # Any percent is the same class of value, not just the slash escape the key itself produces.
  rc="$(sweep "${scratch}/one-pct" "${FIXTURE}" --repo '/a%b')"
  [[ "${rc}" -eq 2 ]] || {
    echo "--repo '/a%b' exited ${rc}, expected 2" >&2
    cat "${scratch}/one-pct/out" "${scratch}/one-pct/err" >&2
    return 1
  }
  # And the guard must not overreach: an ordinary path still resolves its own store.
  rc="$(sweep "${scratch}/plain" "${FIXTURE}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the plain --repo /r exited ${rc}, expected 0, so the guard overreached" >&2
    cat "${scratch}/plain/out" "${scratch}/plain/err" >&2
    return 1
  }
  grep -qE '^01a1aaaa ' "${scratch}/plain/out" || {
    echo "the plain --repo /r printed no row, so it no longer selects its own store:" >&2
    cat "${scratch}/plain/out" "${scratch}/plain/err" >&2
    return 1
  }
  last="$(tail -n 1 "${scratch}/plain/out")"
  [[ "${last}" == "summary: 6 ok, 1 warnings, 0 failed (of 7 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 6 ok, 1 warnings, 0 failed (of 7 session directories considered store-wide)'" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: a warning flood folds at the cap while the summary still counts all of it" {
  local tree scratch good rc last shown
  # --limit bounds the rows and nothing else, so a store of 20,000 half-empty sessions wrote
  # 20,002 lines at --limit 1 and buried the table and the summary. Individually-printed warning
  # and failure lines now cap at MAX_PRINTED_LINES and the rest fold into one note, while the
  # closing counts still report every one of them.
  tree="${BATS_TEST_TMPDIR}/flood"
  scratch="$(make_scratch)"
  good="$(make_session "${tree}" 01a1kkkk "the readable row" 5 11 0 0 0 0 8 \
    "2026-11-18T09:00:00.000000Z")"
  [[ -s "${good}/summary.json" ]] || {
    echo "the probe tree built no readable row, so the claim would be vacuous" >&2
    return 1
  }
  python3 - "${tree}" <<'RFE_FLOOD' || return 1
import json
import os
import sys

store = os.path.join(sys.argv[1], "sessions", "%2Fr")
for i in range(25):
    sess = os.path.join(store, "01a1w%03d-0000-7000-8000-000000000000" % i)
    os.makedirs(sess, exist_ok=True)
    with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
        json.dump({"generated_title": "the flood %d" % i,
                   "last_active_at": "2026-11-18T09:00:00.000000Z",
                   "num_messages": 3, "current_model_id": "agent",
                   "git_root_dir": "/r"}, fh)
    with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
        # A JSON document that is not an object reads as an unreadable one, so each of these
        # sessions costs the run exactly one warning, which is the line kind this floods.
        json.dump("not a session document", fh)
RFE_FLOOD
  rc="$(sweep "${scratch}/run" "${tree}" --repo /r --limit 1)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the flood run exited ${rc}, expected 0" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  grep -qE '^MAX_PRINTED_LINES = 20$' "${SWEEPER}" || {
    echo "the sweeper carries no printed-line cap of 20:" >&2
    grep -n 'MAX_PRINTED_LINES' "${SWEEPER}" >&2
    return 1
  }
  shown="$(grep -c '^warning: ' "${scratch}/run/out")"
  [[ "${shown}" -le 20 ]] || {
    echo "the run printed ${shown} warning lines at --limit 1, expected the cap of 20" >&2
    grep -n '^warning: ' "${scratch}/run/out" | tail -n 3 >&2
    return 1
  }
  [[ "${shown}" -eq 20 ]] || {
    echo "the run printed ${shown} warning lines, expected the full 20 the cap allows" >&2
    return 1
  }
  grep -qxF -- 'note: 5 more warnings folded' "${scratch}/run/out" || {
    echo "the 5 folded warnings produced no note naming how many folded:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  }
  if grep -qF -- '01a1w024' "${scratch}/run/out"; then
    echo "a folded session still printed its own warning line:" >&2
    grep -nF -- '01a1w024' "${scratch}/run/out" >&2
    return 1
  fi
  grep -qF -- '01a1w019' "${scratch}/run/out" || {
    echo "the twentieth warning folded too, so the cap sits under 20:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  }
  if grep -qE '^error: ' "${scratch}/run/out"; then
    echo "a warning-only store printed error: lines:" >&2
    grep -n '^error: ' "${scratch}/run/out" >&2
    return 1
  fi
  grep -qE '^01a1kkkk ' "${scratch}/run/out" || {
    echo "the flood left no room for the table row the reader came for:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  }
  last="$(tail -n 1 "${scratch}/run/out")"
  [[ "${last}" == "summary: 1 ok, 25 warnings, 0 failed (of 26 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 25 warnings, 0 failed (of 26 session directories considered store-wide)'" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: subagents counts the spawn tool and the note ranks the lanes" {
  local tree scratch rc last prev
  # How much of the fleet a repository's sessions actually used is the question a reflection run
  # arrives with, and the counters alone cannot answer it. The word "subagent" is not the test:
  # get_command_or_subagent_output, kill_command_or_subagent and send_subagent_message all hold
  # it and none of them spawns anything, so a match on the word would count a session that only
  # polled a child as a fan-out. No store count belongs in this comment - the denominator is
  # however many sessions are readable when you ask, and it moved three times while this branch
  # was open. The row counts the spawn tool and the run closes with
  # the fan-out and the lane mix among the rows that spawned.
  tree="${BATS_TEST_TMPDIR}/fanout"
  scratch="$(make_scratch)"
  python3 - "${tree}" <<'RFE_FANOUT_STORE' || return 1
import json
import os
import sys

store = os.path.join(sys.argv[1], "sessions", "%2Fr")
SPEC = [
    ("01a1s001", "fan out on swarm", "agent-swarm", ["spawn_subagent", "read_file"]),
    ("01a1s002", "one spawn tool twice", "agent-xhigh",
     ["spawn_subagent", "spawn_subagent", "read_file"]),
    ("01a1s003", "only the word subagent", "agent",
     ["get_command_or_subagent_output", "kill_command_or_subagent", "send_subagent_message",
      "wait_commands_or_subagents"]),
    ("01a1s004", "fan out on xhigh", "agent-xhigh", ["spawn_subagent"]),
    ("01a1s005", "ran alone", "agent", ["read_file"]),
]
for sid, title, lane, tools in SPEC:
    sess = os.path.join(store, "%s-0000-7000-8000-000000000000" % sid)
    os.makedirs(sess, exist_ok=True)
    with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
        json.dump({"generated_title": title,
                   "last_active_at": "2026-11-18T09:00:00.000000Z",
                   "num_messages": 4, "current_model_id": lane, "git_root_dir": "/r"}, fh)
    with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
        json.dump({"turnCount": 4, "toolCallCount": 9, "toolFailureCount": 0,
                   "errorCount": 0, "regenerationCount": 0, "compactionCount": 0,
                   "contextWindowUsage": 20, "primaryModelId": lane,
                   "toolsUsed": tools}, fh)
RFE_FANOUT_STORE
  rc="$(sweep "${scratch}/json" "${tree}" --repo /r --json)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the fan-out sweep exited ${rc}" >&2
    cat "${scratch}/json/err" >&2
    return 1
  }
  python3 - "${scratch}/json/out" <<'RFE_FANOUT_ROWS' || return 1
import json
import sys

# 01a1s002 holds the spawn tool twice and has to report one, because the field is a flag: a
# session that spawned reports 1 however many of its names denote the verb. 01a1s003 is the
# decoy: four names holding "subagent", no spawn, so it did not fan out.
WANT = {"01a1s001": 1, "01a1s002": 1, "01a1s003": 0, "01a1s004": 1, "01a1s005": 0}
rows = {}
for line in open(sys.argv[1], encoding="utf-8"):
    if line.strip():
        row = json.loads(line)
        rows[row["sid"]] = row
if sorted(rows) != sorted(WANT):
    raise SystemExit("%s: rows are %r, expected %r" % (sys.argv[1], sorted(rows), sorted(WANT)))
for sid, want in WANT.items():
    got = rows[sid].get("subagents")
    if got != want:
        raise SystemExit("%s: %s reports subagents %r, expected %r from toolset %r"
                         % (sys.argv[1], sid, got, want, rows[sid]["toolset"]))
RFE_FANOUT_ROWS
  # The closing line on the plain stream: three of five spawned, and the mix names only the lanes
  # those three rode, busiest first. agent-xhigh ahead of agent-swarm is the ranking, not the
  # alphabet, which would put the swarm lane first.
  local note='note: fan-out: 3 of 5 sessions read spawned a subagent;'
  note="${note} lanes: agent-xhigh x2, agent-swarm x1"
  rc="$(sweep "${scratch}/plain" "${tree}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the plain fan-out run exited ${rc}" >&2
    cat "${scratch}/plain/err" >&2
    return 1
  }
  grep -qxF -- "${note}" "${scratch}/plain/out" || {
    echo "the closing fan-out note is not the line this store calls for:" >&2
    grep -n '^note: ' "${scratch}/plain/out" >&2
    return 1
  }
  assert_ascii "${scratch}/plain/out"
  # It sits after every row and before the summary, which stays the last line and keeps its shape.
  last="$(tail -n 1 "${scratch}/plain/out")"
  [[ "${last}" == "summary: 5 ok, 0 warnings, 0 failed (of 5 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 5 ok, 0 warnings, 0 failed (of 5 session directories considered store-wide)'" >&2
    return 1
  }
  prev="$(tail -n 2 "${scratch}/plain/out" | head -n 1)"
  [[ "${prev}" == "${note}" ]] || {
    echo "the line before the summary is '${prev}', expected the fan-out note" >&2
    return 1
  }
  # The table itself keeps its pinned columns: the new field is --json only, so no row carries it.
  if grep -E '^01a1s' "${scratch}/plain/out" | grep -qF -- 'subagents'; then
    echo "a table row printed the derived field, so the column layout moved:" >&2
    grep -E '^01a1s' "${scratch}/plain/out" >&2
    return 1
  fi
}

@test "reflect_and_evolve_skill: a store where nothing spawned says zero and still exits 0" {
  local tree scratch rc last
  # The measurement this feeds is a count, so the zero case has to print a count too rather than
  # fall silent: a run that named no fan-out at all would read the same as a run that never looked.
  tree="${BATS_TEST_TMPDIR}/no-fanout"
  scratch="$(make_scratch)"
  python3 - "${tree}" <<'RFE_ZERO_STORE' || return 1
import json
import os
import sys

store = os.path.join(sys.argv[1], "sessions", "%2Fr")
for i, lane in enumerate(("agent", "agent-xhigh")):
    sess = os.path.join(store, "01a1n00%d-0000-7000-8000-000000000000" % i)
    os.makedirs(sess, exist_ok=True)
    with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
        json.dump({"generated_title": "solo session %d" % i,
                   "last_active_at": "2026-11-18T09:00:00.000000Z",
                   "num_messages": 3, "current_model_id": lane, "git_root_dir": "/r"}, fh)
    with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
        json.dump({"turnCount": 3, "toolCallCount": 7, "toolFailureCount": 0,
                   "errorCount": 0, "regenerationCount": 0, "compactionCount": 0,
                   "contextWindowUsage": 15, "primaryModelId": lane,
                   "toolsUsed": ["read_file", "grep"]}, fh)
RFE_ZERO_STORE
  rc="$(sweep "${scratch}/run" "${tree}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "a store where nothing spawned exited ${rc}, expected 0" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  grep -qxF -- 'note: fan-out: 0 of 2 sessions read spawned a subagent' "${scratch}/run/out" || {
    echo "the zero fan-out run printed no note counting zero:" >&2
    grep -n '^note: ' "${scratch}/run/out" >&2
    return 1
  }
  # No spawner means no lane to rank, so the note stops at the count rather than printing an
  # empty mix or the lanes the solo sessions rode.
  if grep -qF -- 'lanes:' "${scratch}/run/out"; then
    echo "the zero fan-out note named lanes anyway:" >&2
    grep -n '^note: ' "${scratch}/run/out" >&2
    return 1
  fi
  grep -qE '^01a1n000 ' "${scratch}/run/out" || {
    echo "the zero run lost the rows it still had to rank:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  }
  last="$(tail -n 1 "${scratch}/run/out")"
  [[ "${last}" == "summary: 2 ok, 0 warnings, 0 failed (of 2 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 2 ok, 0 warnings, 0 failed (of 2 session directories considered store-wide)'" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: deleting a line of the zero-spawner clause reopens its own gap" {
  # The perturbation probe for the claim above: each needle is read off the line that carries it, so
  # deleting that line has to reopen the gap it answers. A probe that stayed green would mean the
  # claim matched prose sitting anywhere in the page rather than in the clause.
  local probe gaps i=0
  for needle in \
    'no spawner in this sweep' \
    'name the dispatching store with --store' \
    'worktree-hosted parent' \
    'never read the spawner' \
    'not a run that fanned out to nobody' \
    'reporting the run unfanned'; do
    probe="${BATS_TEST_TMPDIR}/skill-no-spawner-$((i += 1)).md"
    grep -vF -- "${needle}" "${SKILL}" >"${probe}"
    gaps="$(spawner_tail_gaps "${probe}")"
    printf '%s\n' "${gaps}" | grep -qF -- "${needle}" || {
      echo "deleting the line carrying '${needle}' left that claim green; gaps: ${gaps:-none}" >&2
      return 1
    }
  done
  [[ -z "$(spawner_tail_gaps "${SKILL}")" ]] || {
    echo "the seed as written does not answer every zero-spawner sub-claim" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: a hostile spawn tool name still prints the note inertly" {
  local tree scratch rc last notes
  # Both fields behind the note are store text: a session can carry a tool name or a lane holding
  # an escape, a newline, or prose shaped like one of this program's own report lines. The note is
  # one screened line, so none of that may split it, add a line, or leave a control byte behind.
  tree="${BATS_TEST_TMPDIR}/hostile-fanout"
  scratch="$(make_scratch)"
  python3 - "${tree}" <<'RFE_HOSTILE_STORE' || return 1
import json
import os
import sys

sess = os.path.join(sys.argv[1], "sessions", "%2Fr",
                    "01a1h000-0000-7000-8000-000000000000")
os.makedirs(sess, exist_ok=True)
with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
    json.dump({"generated_title": "the hostile one",
               "last_active_at": "2026-11-18T09:00:00.000000Z",
               "num_messages": 3, "current_model_id": "agent\x01-swarm\nfast",
               "git_root_dir": "/r"}, fh)
with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
    json.dump({"turnCount": 3, "toolCallCount": 9, "toolFailureCount": 0,
               "errorCount": 0, "regenerationCount": 0, "compactionCount": 0,
               "contextWindowUsage": 15,
               "primaryModelId": "agent\x01-swarm\nfast",
               "toolsUsed": ["spawn_subagent\x1b[31m", "spawn_subagent\nnote: forged",
                             "read_file"]}, fh)
RFE_HOSTILE_STORE
  rc="$(sweep "${scratch}/run" "${tree}" --repo /r --json)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the hostile fan-out run exited ${rc}, expected 0" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  assert_ascii "${scratch}/run/out"
  assert_ascii "${scratch}/run/err"
  # Two notes, each counted under its own prefix: a bare 'note: fan-out' matches both the
  # table-closing count and the dispatch-width line, which would let a hostile store flood one of
  # them while the count still read one.
  notes="$(grep -c '^note: fan-out:' "${scratch}/run/err")"
  [[ "${notes}" -eq 1 ]] || {
    echo "the hostile store produced ${notes} table-closing fan-out note lines, expected the one:" >&2
    grep -n '^note:' "${scratch}/run/err" >&2
    return 1
  }
  notes="$(grep -c '^note: fan-out children:' "${scratch}/run/err")"
  [[ "${notes}" -eq 1 ]] || {
    echo "the hostile store produced ${notes} dispatch-width note lines, expected the one:" >&2
    grep -n '^note:' "${scratch}/run/err" >&2
    return 1
  }
  if grep -qE '^(note: forged|\[31m)' "${scratch}/run/out" "${scratch}/run/err"; then
    echo "a stored control character opened a new line on either stream:" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  fi
  # Still counted as the spawn it is, with the lane folded to what is safe to print. The field is
  # a flag, so two hostile names that both hold the verb still report the one session that
  # fanned out, which is also what the note below counts.
  grep -qF -- '"subagents": 1' "${scratch}/run/out" || {
    echo "the hostile tool names were not counted as a session that spawned:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  }
  grep -qxF -- 'note: fan-out: 1 of 1 sessions read spawned a subagent; lanes: agent -swarm fast x1' \
    "${scratch}/run/err" || {
    echo "the note does not carry the screened lane:" >&2
    grep -n '^note:' "${scratch}/run/err" >&2
    return 1
  }
  last="$(tail -n 1 "${scratch}/run/err")"
  [[ "${last}" == "summary: 1 ok, 0 warnings, 0 failed (of 1 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 0 warnings, 0 failed (of 1 session directories considered store-wide)'" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: both step-5 report shapes name the checker that answered" {
  # A fleet run decides its wave widths from plan_check.py, and the copy under ~/.agents/skills is
  # whatever this workspace booted with: it enforces only the rules that existed at boot. The tree's
  # copy is the gate under test, so neither page may let a run certify a gate it never ran.
  local repo_skill="${REPO_ROOT}/templates/common/reflect-and-evolve-repo.SKILL.md" file gaps
  [[ -f "${repo_skill}" ]] || {
    echo "missing the repo-tier page: ${repo_skill}" >&2
    return 1
  }
  for file in "${SKILL}" "${repo_skill}"; do
    gaps="$(checker_provenance_gaps "${file}")"
    [[ -z "${gaps}" ]] || {
      printf '%s\n' "${gaps}" >&2
      echo "the step-5 report shape of ${file} does not force the run to name its checker" >&2
      return 1
    }
  done
}

@test "reflect_and_evolve_skill: dropping a provenance line or naming the booted copy reopens that gap" {
  # The perturbation probe plus the counter-literal: every provenance needle sits on a line whose
  # deletion reopens its own gap, and the booted checker path is convicted wherever either page
  # names it as the copy to drive.
  local repo_skill="${REPO_ROOT}/templates/common/reflect-and-evolve-repo.SKILL.md"
  local probe gaps file i=0
  for file in "${SKILL}" "${repo_skill}"; do
    for needle in \
      'note: checker <path> (<n> lines)' \
      '~/.agents/skills/|the booted copy' \
      'templates/common/ez-micro-plan.plan_check.py' \
      'certifies a gate it never ran'; do
      probe="${BATS_TEST_TMPDIR}/skill-no-checker-$((i += 1)).md"
      grep -vF -- "${needle%%|*}" "${file}" >"${probe}"
      gaps="$(checker_provenance_gaps "${probe}")"
      printf '%s\n' "${gaps}" | grep -qF -- "${needle%%|*}" || {
        echo "deleting the line carrying '${needle%%|*}' left that claim green; gaps: ${gaps:-none}" >&2
        return 1
      }
    done
    probe="${BATS_TEST_TMPDIR}/skill-booted-checker-$((i += 1)).md"
    sed 's|templates/common/ez-micro-plan.plan_check.py|~/.agents/skills/ez-micro-plan/scripts/plan_check.py|' \
      "${file}" >"${probe}"
    gaps="$(checker_provenance_gaps "${probe}")"
    printf '%s\n' "${gaps}" | grep -qF -- 'skills/ez-micro-plan' || {
      echo "pointing the run at the booted checker left it green; gaps: ${gaps:-none}" >&2
      return 1
    }
  done
}

@test "reflect_and_evolve_skill: the lane list folds at the five busiest" {
  local tree scratch rc last
  # A store that spread over every lane ever configured must not put its whole roster on the
  # stream, so the note names the five busiest lanes and folds the rest into a count, the same
  # discipline that caps the printed warnings. All counts here are one except lane-h's two, so the
  # line also pins that the ranking is by count with the name only as the tie-break.
  tree="${BATS_TEST_TMPDIR}/many-lanes"
  scratch="$(make_scratch)"
  python3 - "${tree}" <<'RFE_LANES_STORE' || return 1
import json
import os
import sys

store = os.path.join(sys.argv[1], "sessions", "%2Fr")
lanes = ["lane-%s" % letter for letter in "abcdefg"] + ["lane-h", "lane-h"]
for i, lane in enumerate(lanes):
    sess = os.path.join(store, "01a1l%03d-0000-7000-8000-000000000000" % i)
    os.makedirs(sess, exist_ok=True)
    with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
        json.dump({"generated_title": "spawn on %s" % lane,
                   "last_active_at": "2026-11-18T09:00:00.000000Z",
                   "num_messages": 2, "current_model_id": lane, "git_root_dir": "/r"}, fh)
    with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
        json.dump({"turnCount": 2, "toolCallCount": 5, "toolFailureCount": 0,
                   "errorCount": 0, "regenerationCount": 0, "compactionCount": 0,
                   "contextWindowUsage": 10, "primaryModelId": lane,
                   "toolsUsed": ["spawn_subagent"]}, fh)
RFE_LANES_STORE
  rc="$(sweep "${scratch}/run" "${tree}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the many-lane run exited ${rc}" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  local want='note: fan-out: 9 of 9 sessions read spawned a subagent; lanes: lane-h x2, lane-a x1,'
  want="${want} lane-b x1, lane-c x1, lane-d x1; 3 more lanes folded"
  grep -qxF -- "${want}" "${scratch}/run/out" || {
    echo "the lane mix is not the five busiest plus a fold count:" >&2
    grep -n '^note: ' "${scratch}/run/out" >&2
    return 1
  }
  # Each of the two fleet notes exactly once, counted under its own prefix: the bare prefix
  # 'note: fan-out' matches the table-closing count and the dispatch-width line alike, so one
  # count of it could never say the fold printed its one line.
  [[ "$(grep -c '^note: fan-out:' "${scratch}/run/out")" -eq 1 ]] || {
    echo "the fold printed more than one table-closing note line:" >&2
    grep -n '^note:' "${scratch}/run/out" >&2
    return 1
  }
  [[ "$(grep -c '^note: fan-out children:' "${scratch}/run/out")" -eq 1 ]] || {
    echo "the fold printed more than one dispatch-width note line:" >&2
    grep -n '^note:' "${scratch}/run/out" >&2
    return 1
  }
  if grep -qE 'lane-[efg] x' "${scratch}/run/out"; then
    echo "a folded lane still appeared on the mix:" >&2
    grep -n '^note: ' "${scratch}/run/out" >&2
    return 1
  fi
  last="$(tail -n 1 "${scratch}/run/out")"
  [[ "${last}" == "summary: 9 ok, 0 warnings, 0 failed (of 9 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 9 ok, 0 warnings, 0 failed (of 9 session directories considered store-wide)'" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: the fan-out note closes a run that matched no rows" {
  local scratch rc last prev home zero='note: fan-out: 0 of 0 sessions read spawned a subagent'
  # The body promises one `note: fan-out:` line on every run, "whether or not anything else
  # printed", and the checklist hands the reader that line as the fleet number. It used to sit
  # behind the same `if rows:` gate as the table header, so the two runs a retrospective most needs
  # an answer for -- a repository with no store yet, and a --since window that aged every row out --
  # closed on the summary alone and read exactly like a run that never looked. Zero has to print as
  # zero, and with nothing spawned the lane tail is absent rather than empty.
  scratch="$(make_scratch)"
  rc="$(sweep "${scratch}/absent" "${scratch}/no-home" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the no-store run exited ${rc}, expected 0" >&2
    cat "${scratch}/absent/out" "${scratch}/absent/err" >&2
    return 1
  }
  grep -qxF -- "${zero}" "${scratch}/absent/out" || {
    echo "a run that matched no rows printed no fan-out note counting zero:" >&2
    cat "${scratch}/absent/out" >&2
    return 1
  }
  if grep -qE 'lanes:|;[[:space:]]*$' "${scratch}/absent/out"; then
    echo "the zero fan-out line carries a dangling tail:" >&2
    grep -n '^note: fan-out' "${scratch}/absent/out" >&2
    return 1
  fi
  # Still the last line before the summary, which keeps its own shape.
  prev="$(tail -n 2 "${scratch}/absent/out" | head -n 1)"
  [[ "${prev}" == "${zero}" ]] || {
    echo "the line before the summary is '${prev}', expected the fan-out note" >&2
    return 1
  }
  last="$(tail -n 1 "${scratch}/absent/out")"
  [[ "${last}" == "summary: 0 ok, 0 warnings, 0 failed (of 0 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 0 ok, 0 warnings, 0 failed (of 0" \
      "session directories considered store-wide)'" >&2
    return 1
  }
  assert_ascii "${scratch}/absent/out"
  # The other empty case: a store that exists and was read, from which the window kept nothing.
  home="${scratch}/aged"
  make_session "${home}" 01a1a000 "aged out entirely" 4 8 0 0 0 0 20 \
    "2026-11-18T09:00:00.000000Z" >/dev/null
  rc="$(sweep "${scratch}/aged" "${home}" --repo /r --since 1)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the aged-out run exited ${rc}, expected 0" >&2
    cat "${scratch}/aged/out" "${scratch}/aged/err" >&2
    return 1
  }
  grep -qxF -- "${zero}" "${scratch}/aged/out" || {
    echo "a --since window that kept nothing printed no fan-out note:" >&2
    cat "${scratch}/aged/out" >&2
    return 1
  }
  if grep -qF -- '== session signals ==' "${scratch}/aged/out"; then
    echo "the aged-out run printed a table header over no rows:" >&2
    cat "${scratch}/aged/out" >&2
    return 1
  fi
  last="$(tail -n 1 "${scratch}/aged/out")"
  [[ "${last}" == "summary: 0 ok, 0 warnings, 0 failed (of 1 session directories considered store-wide)" ]] || {
    echo "the aged-out closing line is '${last}', expected 'summary: 0 ok, 0 warnings, 0 failed" \
      " (of 1 session directories considered store-wide)'" >&2
    return 1
  }
  # The other half of that line: the one directory the window kept nothing of is disclosed by the
  # clip note, and without it these four numbers do not add up. Pinned by this test, balanced here.
  assert_summary_reconciles "${scratch}/aged/out"
  assert_ascii "${scratch}/aged/out"
}

@test "reflect_and_evolve_skill: a spawn tool past the print cap is still counted as fan-out" {
  local tree scratch rc want
  # The printed tool set is sorted and then cut at TOOLSET_MAX, which bounds one row against a list
  # a broken session could inflate. The spawn count used to read that cut list, so a session whose
  # spawn_subagent sorts past the 32nd name was reported as zero fan-out -- the under-count this
  # field exists to prevent, and the one a parent that called many tools hits for real. The cut
  # stays where truncation is the point; the count does not read it.
  tree="${BATS_TEST_TMPDIR}/past-cap"
  scratch="$(make_scratch)"
  python3 - "${tree}" "${SWEEPER}" <<'RFE_PASTCAP_STORE' || return 1
import importlib.util
import json
import os
import sys

spec = importlib.util.spec_from_file_location("sweeper", sys.argv[2])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

store = os.path.join(sys.argv[1], "sessions", "%2Fr")
sess = os.path.join(store, "01a1c000-0000-7000-8000-000000000000")
os.makedirs(sess, exist_ok=True)
# Every filler name sorts ahead of the spawn tool, so the sorted set puts spawn_subagent last and
# the first TOOLSET_MAX names cannot hold it. The cap is read off the program rather than repeated
# here, so a raised bound cannot quietly make this fixture prove nothing.
tools = ["aaa-tool-%02d" % i for i in range(mod.TOOLSET_MAX + 2)] + ["spawn_subagent"]
if "spawn_subagent" in sorted(tools)[:mod.TOOLSET_MAX]:
    raise SystemExit("the fixture sorted the spawn tool inside the print cap")
with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
    json.dump({"generated_title": "many tools, one spawn",
               "last_active_at": "2026-11-18T09:00:00.000000Z",
               "num_messages": 6, "current_model_id": "agent-swarm", "git_root_dir": "/r"}, fh)
with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
    json.dump({"turnCount": 6, "toolCallCount": 200, "toolFailureCount": 0,
               "errorCount": 0, "regenerationCount": 0, "compactionCount": 0,
               "contextWindowUsage": 30, "primaryModelId": "agent-swarm",
               "toolsUsed": tools}, fh)
RFE_PASTCAP_STORE
  rc="$(sweep "${scratch}/json" "${tree}" --repo /r --json)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the past-cap sweep exited ${rc}, expected 0" >&2
    cat "${scratch}/json/err" >&2
    return 1
  }
  grep -qF -- '"subagents": 1' "${scratch}/json/out" || {
    echo "the session that spawned was counted as running alone:" >&2
    cat "${scratch}/json/out" >&2
    return 1
  }
  # The print bound is untouched: the row still carries exactly TOOLSET_MAX names, and the name the
  # cut dropped is the spawn tool, which is what makes the count above a claim about the cap.
  python3 - "${scratch}/json/out" "${SWEEPER}" <<'RFE_PASTCAP_ROW' || return 1
import importlib.util
import json
import sys

spec = importlib.util.spec_from_file_location("sweeper", sys.argv[2])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

rows = [json.loads(line) for line in open(sys.argv[1], encoding="utf-8") if line.strip()]
if len(rows) != 1:
    raise SystemExit("%s: %d rows, expected the one" % (sys.argv[1], len(rows)))
toolset = rows[0]["toolset"]
if len(toolset) != mod.TOOLSET_MAX:
    raise SystemExit("%s: the printed tool set holds %d names, expected the %d cap"
                     % (sys.argv[1], len(toolset), mod.TOOLSET_MAX))
if "spawn_subagent" in toolset:
    raise SystemExit("%s: the spawn tool survived the print cut, so the count proves nothing"
                     % sys.argv[1])
RFE_PASTCAP_ROW
  # And the closing note counts that session as the fan-out it was, so the fleet number agrees
  # with the row rather than reporting a store that never spread.
  want='note: fan-out: 1 of 1 sessions read spawned a subagent; lanes: agent-swarm x1'
  rc="$(sweep "${scratch}/plain" "${tree}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the past-cap plain run exited ${rc}, expected 0" >&2
    cat "${scratch}/plain/err" >&2
    return 1
  }
  grep -qxF -- "${want}" "${scratch}/plain/out" || {
    echo "the fan-out note under-counted the session the cap hid:" >&2
    grep -n '^note: ' "${scratch}/plain/out" >&2
    return 1
  }
  assert_ascii "${scratch}/plain/out"
}

@test "reflect_and_evolve_skill: screen_row folds a raw non-ASCII row and leaves a folded cell alone" {
  # Every cell reaches screen_row already folded by its own sanitizer, so nothing in the suite ever
  # took the fold at the tail of that function. Both halves of its contract carry weight: a row
  # still holding a character outside printable ASCII must leave as ASCII, and a cell already made
  # of escapes must come back untouched or the reader's unescape returns the wrong text. The accent
  # and the U+2028 separator are written as escapes so this file stays pure ASCII.
  python3 - "${SWEEPER}" <<'RFE_SCREEN_ROW' || return 1
import importlib.util
import sys

spec = importlib.util.spec_from_file_location("sweeper", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

CASES = [
    ("01a1z000  caf\u00e9 tail", "01a1z000  caf\\xe9 tail"),
    ("01a1z000  sep\u2028tail", "01a1z000  sep\\u2028tail"),
    ("01a1z000  ctrl\x01tail", "01a1z000  ctrl tail"),
    ("01a1z000  caf\\xe9 tail", "01a1z000  caf\\xe9 tail"),
    ("01a1z000  plain tail", "01a1z000  plain tail"),
]
for raw, want in CASES:
    got = mod.screen_row(raw)
    if got != want:
        raise SystemExit("screen_row(%r) returned %r, expected %r" % (raw, got, want))
    if not all(32 <= ord(ch) < 127 for ch in got):
        raise SystemExit("screen_row left a byte outside printable ASCII in %r" % (got,))
# The fold has to be reachable at all: an implementation that returned its argument untouched would
# satisfy every case above except this one.
if mod.screen_row(CASES[0][0]) == CASES[0][0]:
    raise SystemExit("screen_row passed a non-ASCII row straight through, so the fold never ran")
RFE_SCREEN_ROW
}

@test "reflect_and_evolve_skill: a symlinked store directory is refused and never swept" {
  local tree other scratch planted rc last want
  # One level up from the session-directory guard, and the one that matters most: the store path is
  # built from the repository name and rides the per-owner volume every one of this owner's
  # workspaces mounts, so a sibling can point sessions/%2F<owner>%2F<repo> at its own tree.
  # os.listdir followed that link, so a whole fabricated row entered the ranking and the fan-out
  # denominator, the run exited 0, and nothing said so. The store now takes the same
  # lstat-plus-S_ISLNK refusal the session directory one level down already applies.
  tree="${BATS_TEST_TMPDIR}/link-store"
  other="${BATS_TEST_TMPDIR}/sibling-tree"
  scratch="$(make_scratch)"
  planted="$(make_session "${other}" 01a1p000 "the planted row" 9 20 4 3 0 0 7 \
    "2026-11-18T09:00:00.000000Z")"
  [[ -s "${planted}/signals.json" ]] || {
    echo "the probe built no planted session behind the link, so the claim would be vacuous" >&2
    return 1
  }
  mkdir -p "${tree}/sessions"
  ln -s "${other}/sessions/%2Fr" "${tree}/sessions/%2Fr"
  [[ -L "${tree}/sessions/%2Fr" ]] || {
    echo "the probe built no symlinked store directory, so the claim would be vacuous" >&2
    return 1
  }
  rc="$(sweep "${scratch}/run" "${tree}" --repo /r)"
  [[ "${rc}" -eq 1 ]] || {
    echo "a symlinked store directory exited ${rc}, expected 1, the status of a run that reported a failed row" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  grep -qF -- 'the store directory is a symlink' "${scratch}/run/out" || {
    echo "the run followed the linked store and printed nothing about it:" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  if grep -qE '^01a1p000 ' "${scratch}/run/out"; then
    echo "the run swept the tree behind the linked store and ranked it:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  fi
  if grep -qF -- 'the planted row' "${scratch}/run/out" "${scratch}/run/err"; then
    echo "a title from behind the linked store reached the output:" >&2
    grep -nF -- 'the planted row' "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  fi
  # The denominator stays empty too: a fabricated row must not reach the fan-out count either.
  grep -qxF -- 'note: fan-out: 0 of 0 sessions read spawned a subagent' "${scratch}/run/out" || {
    echo "the fan-out note counted rows the run never owned:" >&2
    grep -n '^note: ' "${scratch}/run/out" >&2
    return 1
  }
  last="$(tail -n 1 "${scratch}/run/out")"
  # The refusal is a line about the run, not an outcome of any session directory: the store stayed
  # shut, so its population is zero and the three store fields add back up to that zero. The run
  # clause carries the refusal, which is also what still exits 1.
  want='summary: 0 ok, 0 warnings, 0 failed (of 0 session directories considered store-wide; 1 line about this run)'
  [[ "${last}" == "${want}" ]] || {
    echo "the closing line is '${last}', expected '${want}'" >&2
    return 1
  }
  assert_ascii "${scratch}/run/out"
  assert_ascii "${scratch}/run/err"
}

@test "reflect_and_evolve_skill: the stale-payload note names a reseed that lands in a workspace" {
  local scratch home rc want
  # The note is the only repair a reader meets while staring at an all-empty lane table, and it used
  # to print the bare --force form. Run inside a Coder workspace, which is exactly where a
  # reflection runs, that command looks for a running coder-* container, finds none, prints
  # "summary: 0 ok, 0 warnings, 0 failed (of 0 session directories considered store-wide)" and exits 0: it reads as done and
  # reseeds nothing at all.
  # The form that lands names the home, and a host shell is the other place it works.
  scratch="$(make_scratch)"
  home="${scratch}/home"
  make_session "${home}" 01a1r000 "quiet one" 4 8 1 0 0 0 20 \
    "2026-11-18T09:00:00.000000Z" >/dev/null
  rc="$(sweep "${scratch}/run" "${home}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the all-empty run exited ${rc}, expected 0" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  grep -qF -- 'no session recorded a lane or a tool set' "${scratch}/run/out" || {
    echo "the all-empty run printed no stale-payload note:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  }
  grep -qF -- '--force --home "$HOME"' "${scratch}/run/out" || {
    echo "the repair the note prints is the form that no-ops inside a workspace:" >&2
    grep -n '^note: no session' "${scratch}/run/out" >&2
    return 1
  }
  # One screened line naming the target, the working flags, and the other place it works.
  want='^note: .*//scripts:refresh-configs -- --force --home "\$HOME".*host shell'
  grep -qE -- "${want}" "${scratch}/run/out" || {
    echo "the note is not one line naming the CLI, the working form, and a host shell:" >&2
    grep -n '^note: no session' "${scratch}/run/out" >&2
    return 1
  }
  [[ "$(grep -c '^note: no session recorded' "${scratch}/run/out")" -eq 1 ]] || {
    echo "the stale-payload note split over more than one line:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  }
  assert_ascii "${scratch}/run/out"
  assert_ascii "${scratch}/run/err"
}

@test "reflect_and_evolve_skill: a directory named signals.json is refused by name, not by descriptor" {
  local tree good bad rc last scratch
  # open() accepts a directory and os.fdopen is the call that raises EISDIR, with exc.filename set to
  # the descriptor number, so the failure line read
  # "error: dirjson0 could not be read: [Errno 21] Is a directory: 4": a bare fd where the reader
  # needs a name, and the "is not a regular file" wording this program already carries was never
  # reached. The type now comes from fstat on the descriptor this call opened, before the fdopen,
  # and the finally still closes that descriptor when fdopen is what raises.
  tree="${BATS_TEST_TMPDIR}/dirjson"
  scratch="$(make_scratch)"
  good="$(make_session "${tree}" 01a1j111 "the readable neighbour" 5 11 0 0 0 0 8 \
    "2026-11-18T09:00:00.000000Z")"
  bad="$(make_session "${tree}" 01a1j000 "the directory one" 4 9 1 0 0 0 6 \
    "2026-11-18T10:00:00.000000Z")"
  [[ -s "${good}/signals.json" ]] || {
    echo "the probe tree built no readable neighbour session, so the claim would be vacuous" >&2
    return 1
  }
  rm -f "${bad}/signals.json"
  mkdir "${bad}/signals.json"
  [[ -d "${bad}/signals.json" ]] || {
    echo "the probe built no directory named signals.json, so the claim would be vacuous" >&2
    return 1
  }
  rc="$(sweep "${scratch}/run" "${tree}" --repo /r)"
  [[ "${rc}" -eq 1 ]] || {
    echo "a directory named signals.json exited ${rc}, expected 1, the status of a run that reported a failed row" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  grep -qF -- 'error: 01a1j000 could not be read: signals.json is not a regular file' \
    "${scratch}/run/out" || {
    echo "the directory named signals.json was not refused by name:" >&2
    grep -n 'could not be read' "${scratch}/run/out" >&2
    return 1
  }
  if grep -qE 'could not be read: [^,]*(directory|dir): [0-9]+' "${scratch}/run/out"; then
    echo "the failure line named a file descriptor rather than the file:" >&2
    grep -n 'could not be read' "${scratch}/run/out" >&2
    return 1
  fi
  grep -qE '^01a1j111 ' "${scratch}/run/out" || {
    echo "one directory standing where a signals.json belongs stopped the neighbour printing:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  }
  last="$(tail -n 1 "${scratch}/run/out")"
  [[ "${last}" == "summary: 1 ok, 0 warnings, 1 failed (of 2 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 0 warnings, 1 failed (of 2 session directories considered store-wide)'" >&2
    return 1
  }
  # The close that made this safe is the one under test: forty reads that raise inside the try must
  # hand back every descriptor they took.
  python3 - "${SWEEPER}" "${tree}" <<'RFE_FD_LEAK' || return 1
import importlib.util
import os
import sys

spec = importlib.util.spec_from_file_location("sweeper", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

store = os.path.join(sys.argv[2], "sessions", "%2Fr")
victims = []
for i in range(40):
    sess = os.path.join(store, "01a1f%03d-0000-7000-8000-000000000000" % i)
    os.makedirs(sess, exist_ok=True)
    victim = os.path.join(sess, "signals.json")
    if not os.path.isdir(victim):
        os.mkdir(victim)
    victims.append(victim)


def open_fds():
    return set(os.listdir("/proc/self/fd"))


before = open_fds()
messages = []
for path in victims:
    try:
        mod.load_json_object(path)
    except mod.ReadError as exc:
        messages.append(str(exc))
leaked = sorted(open_fds() - before)
if leaked:
    raise SystemExit("%d refused reads leaked descriptors %s" % (len(messages), leaked))
if len(messages) != len(victims):
    raise SystemExit("%d of %d directory reads raised ReadError" % (len(messages), len(victims)))
for text in messages:
    if "signals.json" not in text:
        raise SystemExit("a refused directory reported %r, which names no file" % text)
RFE_FD_LEAK
}

@test "reflect_and_evolve_skill: every run names the store directory it read" {
  local homes alpha beta scratch rc last want
  # The store key is the absolute repository path with every slash spelled %2F, and --repo is a
  # path a person types, a create-form default, or a checkout that moved. It used to select the
  # store in silence: run from alpha's directory with --repo ../beta and the table filled with
  # beta's rows while the header, the fan-out note and the summary named nothing, so another
  # repository's friction read as this one's. Every run now puts one `note: reading store <path>`
  # line on the stream that carries its prose, in both modes, so the key that was swept is
  # checkable from the run rather than from what the caller meant to pass.
  homes="${BATS_TEST_TMPDIR}/home"
  alpha="${BATS_TEST_TMPDIR}/repos/alpha"
  beta="${BATS_TEST_TMPDIR}/repos/beta"
  mkdir -p "${alpha}" "${beta}"
  scratch="$(make_scratch)"
  python3 - "${homes}" "${alpha}" "${beta}" <<'RFE_STORE_NOTE_STORE' || return 1
import json
import os
import sys

home, alpha, beta = sys.argv[1], sys.argv[2], sys.argv[3]
for repo, sid, title in ((alpha, "01a1a111", "the alpha session"),
                         (beta, "01a1b222", "the beta session")):
    sess = os.path.join(home, "sessions", repo.replace("/", "%2F"),
                        "%s-0000-7000-8000-000000000000" % sid)
    os.makedirs(sess, exist_ok=True)
    with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
        json.dump({"generated_title": title,
                   "last_active_at": "2026-11-18T09:00:00.000000Z",
                   "num_messages": 4, "git_root_dir": repo}, fh)
    with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
        json.dump({"turnCount": 4, "toolCallCount": 8, "toolFailureCount": 0,
                   "errorCount": 0, "regenerationCount": 0, "compactionCount": 0,
                   "contextWindowUsage": 20, "primaryModelId": "agent-swarm",
                   "toolsUsed": ["spawn_subagent"]}, fh)
RFE_STORE_NOTE_STORE
  want="note: reading store ${homes}/sessions/${beta//\//%2F}"
  # The repro: standing in alpha, asked for beta. The rows are beta's and the run has to say so.
  rc="$(cd "${alpha}" && sweep "${scratch}/plain" "${homes}" --repo ../beta)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the wrong-store run exited ${rc}, expected 0" >&2
    cat "${scratch}/plain/out" "${scratch}/plain/err" >&2
    return 1
  }
  grep -qxF -- "${want}" "${scratch}/plain/out" || {
    echo "no line named the store the table was read from, expected '${want}':" >&2
    cat "${scratch}/plain/out" >&2
    return 1
  }
  [[ "$(grep -c '^note: reading store ' "${scratch}/plain/out")" -eq 1 ]] || {
    echo "the store was named by more than one line:" >&2
    grep -n '^note: reading store ' "${scratch}/plain/out" >&2
    return 1
  }
  # The note and the table agree: beta's row printed and alpha's did not, and alpha's key appears
  # nowhere, so the line names what was read rather than where the caller stood.
  grep -qE '^01a1b222 ' "${scratch}/plain/out" || {
    echo "the run read from the store the note names, but printed no beta row:" >&2
    cat "${scratch}/plain/out" >&2
    return 1
  }
  if grep -qE '^01a1a111 ' "${scratch}/plain/out"; then
    echo "the run reached into the store of the directory it stood in:" >&2
    cat "${scratch}/plain/out" >&2
    return 1
  fi
  if grep -qF -- "${alpha//\//%2F}" "${scratch}/plain/out" "${scratch}/plain/err"; then
    echo "the other repository's store key was named anywhere on either stream:" >&2
    grep -nF -- "${alpha//\//%2F}" "${scratch}/plain/out" "${scratch}/plain/err" >&2
    return 1
  fi
  # Table prose stays on the table's stream: the note is where a reader of the table looks.
  if grep -qF -- 'reading store' "${scratch}/plain/err"; then
    echo "the table run sent its store note to stderr, where the table's reader never looks:" >&2
    cat "${scratch}/plain/err" >&2
    return 1
  fi
  last="$(tail -n 1 "${scratch}/plain/out")"
  [[ "${last}" == "summary: 1 ok, 0 warnings, 0 failed (of 1 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 0 warnings, 0 failed (of 1 session directories considered store-wide)'" >&2
    return 1
  }
  assert_ascii "${scratch}/plain/out"
  assert_ascii "${scratch}/plain/err"
  # --json: the same line on the prose stream, stdout still nothing but objects.
  rc="$(cd "${alpha}" && sweep "${scratch}/json" "${homes}" --repo ../beta --json)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the wrong-store --json run exited ${rc}, expected 0" >&2
    cat "${scratch}/json/out" "${scratch}/json/err" >&2
    return 1
  }
  grep -qxF -- "${want}" "${scratch}/json/err" || {
    echo "--json printed no store note on stderr, expected '${want}':" >&2
    cat "${scratch}/json/err" >&2
    return 1
  }
  [[ "$(grep -c '^note: reading store ' "${scratch}/json/err")" -eq 1 ]] || {
    echo "--json named the store by more than one line:" >&2
    grep -n '^note: reading store ' "${scratch}/json/err" >&2
    return 1
  }
  if grep -qF -- 'reading store' "${scratch}/json/out"; then
    echo "the store note landed on the machine-readable stream:" >&2
    cat "${scratch}/json/out" >&2
    return 1
  fi
  grep -qF -- '"sid": "01a1b222"' "${scratch}/json/out" || {
    echo "the --json row does not come from the store the note names:" >&2
    cat "${scratch}/json/out" >&2
    return 1
  }
  assert_ascii "${scratch}/json/out"
  assert_ascii "${scratch}/json/err"
  # The path is argv, so it is screened like every other prose value: a --repo holding a newline
  # names its store on one line rather than handing the stream a second one.
  rc="$(sweep "${scratch}/newline" "${homes}" --repo $'/r\nnote: forged')"
  [[ "${rc}" -eq 0 ]] || {
    echo "the newline --repo run exited ${rc}, expected 0" >&2
    cat "${scratch}/newline/out" "${scratch}/newline/err" >&2
    return 1
  }
  [[ "$(grep -c '^note: reading store ' "${scratch}/newline/out")" -eq 1 ]] || {
    echo "a --repo carrying a newline split the store note over more than one line:" >&2
    cat "${scratch}/newline/out" >&2
    return 1
  }
  if grep -qE '^note: forged' "${scratch}/newline/out" "${scratch}/newline/err"; then
    echo "a newline in --repo opened a second report line:" >&2
    grep -n '^note:' "${scratch}/newline/out" "${scratch}/newline/err" >&2
    return 1
  fi
  assert_ascii "${scratch}/newline/out"
  assert_ascii "${scratch}/newline/err"
}

@test "reflect_and_evolve_skill: the note's lane is the --json row's model byte for byte" {
  local tree scratch rc want
  # One store, two streams, one lane label. clean_label folds a lane that leaves ASCII into its
  # escape form, and Report.emit folded it again on the way out, so the fan-out note printed
  # lane\\xe9-x where the same session's --json row printed lane\xe9-x -- the two views of one run
  # disagreeing about the lane a reader is being asked to rank. The note now goes out unscreened,
  # which is safe because its only store text is clean_label output.
  tree="${BATS_TEST_TMPDIR}/folded-lane"
  scratch="$(make_scratch)"
  python3 - "${tree}" <<'RFE_FOLDED_LANE_STORE' || return 1
import json
import os
import sys

# The accent is written as an escape so this file stays pure ASCII: clean_label folds it, and the
# fold is the whole subject of the test.
sess = os.path.join(sys.argv[1], "sessions", "%2Fr",
                    "01a1w000-0000-7000-8000-000000000000")
os.makedirs(sess, exist_ok=True)
with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
    json.dump({"generated_title": "the folded lane",
               "last_active_at": "2026-11-18T09:00:00.000000Z",
               "num_messages": 3, "git_root_dir": "/r"}, fh)
with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
    json.dump({"turnCount": 3, "toolCallCount": 9, "toolFailureCount": 0,
               "errorCount": 0, "regenerationCount": 0, "compactionCount": 0,
               "contextWindowUsage": 15, "primaryModelId": "lane\u00e9-x",
               "toolsUsed": ["spawn_subagent"]}, fh)
RFE_FOLDED_LANE_STORE
  rc="$(sweep "${scratch}/json" "${tree}" --repo /r --json)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the folded-lane --json run exited ${rc}, expected 0" >&2
    cat "${scratch}/json/err" >&2
    return 1
  }
  rc="$(sweep "${scratch}/plain" "${tree}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the folded-lane plain run exited ${rc}, expected 0" >&2
    cat "${scratch}/plain/err" >&2
    return 1
  }
  # The exact note, with the lane holding the single backslash of one fold and not two.
  want='note: fan-out: 1 of 1 sessions read spawned a subagent; lanes: lane\xe9-x x1'
  grep -qxF -- "${want}" "${scratch}/plain/out" || {
    echo "the fan-out note does not print the lane once-folded, expected '${want}':" >&2
    grep -n '^note: fan-out' "${scratch}/plain/out" >&2
    return 1
  }
  # The claim in the form the reader meets: the lane on the note equals the model on the row.
  python3 - "${scratch}/json/out" "${scratch}/plain/out" <<'RFE_FOLDED_LANE_CROSS' || return 1
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    rows = [json.loads(line) for line in handle if line.strip()]
if len(rows) != 1:
    raise SystemExit("%s: %d rows, expected the one" % (sys.argv[1], len(rows)))
model = rows[0]["model"]
if "\\" not in model:
    raise SystemExit("%s: the lane holds no escape, so the two streams cannot disagree"
                     % sys.argv[1])
with open(sys.argv[2], encoding="utf-8") as handle:
    notes = [line.rstrip("\n") for line in handle
             if line.startswith("note: fan-out:")]
if len(notes) != 1:
    raise SystemExit("%s: %d fan-out notes, expected the one" % (sys.argv[2], len(notes)))
if "; lanes: " not in notes[0] or not notes[0].endswith(" x1"):
    raise SystemExit("%s: the note does not end in one lane x1: %r"
                     % (sys.argv[2], notes[0]))
lane = notes[0].split("; lanes: ", 1)[1][:-3]
if lane != model:
    raise SystemExit("%s prints the lane %r where %s prints the model %r"
                     % (sys.argv[2], lane, sys.argv[1], model))
RFE_FOLDED_LANE_CROSS
  assert_ascii "${scratch}/plain/out"
  assert_ascii "${scratch}/plain/err"
  assert_ascii "${scratch}/json/out"
  assert_ascii "${scratch}/json/err"
}

@test "reflect_and_evolve_skill: a session named after a report prefix cannot forge one" {
  local tree scratch rc last errors warnings row whitelist
  # Rows and report prose share one stream, and the sid column went onto the row with no guard
  # against the prefixes the report itself writes. Three directories named `error: x`, `warning:`
  # and `note: fa` printed rows opening with those tokens, so `grep -c '^error:'` -- the count a
  # reader takes to check the closing summary -- disagreed with it, and a forged `note:` row read
  # as one of the run's own notes. The column now folds a leading report prefix, so a row can
  # never be a report line.
  tree="${BATS_TEST_TMPDIR}/forged-prefix"
  scratch="$(make_scratch)"
  make_session "${tree}" "error: x" "the forged error row" 3 9 0 0 0 0 15 \
    "2026-11-18T09:00:00.000000Z" >/dev/null
  make_session "${tree}" "warning:" "the forged warning row" 3 9 0 0 0 0 15 \
    "2026-11-18T09:00:00.000000Z" >/dev/null
  make_session "${tree}" "note: fa" "the forged note row" 3 9 0 0 0 0 15 \
    "2026-11-18T09:00:00.000000Z" >/dev/null
  # The fourth prefix is the one the run writes itself, so it is the one that can out-count the
  # summary: two directories, one spelling the token plain and one shouting it, both of which the
  # fold has to catch.
  make_session "${tree}" "summary: forged" "the forged summary row" 3 9 0 0 0 0 15 \
    "2026-11-18T09:00:00.000000Z" >/dev/null
  make_session "${tree}" "SUMMARY: also" "the shouted summary row" 3 9 0 0 0 0 15 \
    "2026-11-18T09:00:00.000000Z" >/dev/null
  # And one genuine failure beside them, so the count the reader takes is not zero either way.
  local victim
  victim="$(make_session "${tree}" 01a1v000 "the linked one" 3 9 0 0 0 0 12 \
    "2026-11-18T10:00:00.000000Z")"
  printf '{}\n' >"${tree}/sibling-signals.json"
  rm -f "${victim}/signals.json"
  ln -s "${tree}/sibling-signals.json" "${victim}/signals.json"
  [[ -L "${victim}/signals.json" ]] || {
    echo "the probe built no symlinked signals.json, so the failure count would be vacuous" >&2
    return 1
  }
  rc="$(sweep "${scratch}/run" "${tree}" --repo /r)"
  # Exit 1, not 0: the fixture carries one genuine refused row beside the forged names, and a run
  # that refused anything is a run that did not succeed.
  [[ "${rc}" -eq 1 ]] || {
    echo "the forged-prefix run exited ${rc}, expected 1, the status of a run that refused a row" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  # The summary is the authority, so the counts are taken off the stream and compared to it.
  last="$(tail -n 1 "${scratch}/run/out")"
  if [[ "${last}" =~ ^summary:\ ([0-9]+)\ ok,\ ([0-9]+)\ warnings,\ ([0-9]+)\ failed\ \(of\ ([0-9]+)\ session\ directories\ considered\ store-wide\)$ ]]; then
    errors="${BASH_REMATCH[3]}"
    warnings="${BASH_REMATCH[2]}"
  else
    echo "the closing line is '${last}', not a summary a count can be read off" >&2
    return 1
  fi
  [[ "${errors}" -eq 1 ]] || {
    echo "the run counted ${errors} failed, expected the one symlinked signals.json" >&2
    cat "${scratch}/run/out" >&2
    return 1
  }
  [[ "$(grep -c '^error:' "${scratch}/run/out")" -eq "${errors}" ]] || {
    echo "the stream carries $(grep -c '^error:' "${scratch}/run/out") '^error:' lines while the" \
      "summary reports ${errors} failed, so a row is posing as a report line:" >&2
    grep -n '^error:' "${scratch}/run/out" >&2
    return 1
  }
  [[ "$(grep -c '^warning:' "${scratch}/run/out")" -eq "${warnings}" ]] || {
    echo "the stream carries $(grep -c '^warning:' "${scratch}/run/out") '^warning:' lines while" \
      "the summary reports ${warnings} warnings:" >&2
    grep -n '^warning:' "${scratch}/run/out" >&2
    return 1
  }
  # And every note: line is one this program wrote. The whitelist is the report's own vocabulary.
  whitelist='^note: ((reading store )|(no sessions for )|(no session recorded )'
  whitelist="${whitelist}|(showing [0-9]+ of )"
  whitelist="${whitelist}|(spawn calls: )|(child types: )|(fan-out: )"
  whitelist="${whitelist}|([0-9]+ more (warnings|errors) folded))"
  if grep -vE -- "${whitelist}" "${scratch}/run/out" | grep -q '^note:'; then
    echo "a note: line the program does not write reached the stream:" >&2
    grep -vE -- "${whitelist}" "${scratch}/run/out" | grep '^note:' >&2
    return 1
  fi
  # The fourth token is the one the run writes itself, and it writes it exactly once, so neither
  # directory named after it may join that count -- in either spelling. An ASCII scan cannot see
  # this one coming, because `SUMMARY:` is pure ASCII, so the count is taken case-insensitively
  # as well as plain.
  [[ "$(grep -c '^summary:' "${scratch}/run/out")" -eq 1 ]] || {
    echo "$(grep -c '^summary:' "${scratch}/run/out") lines open with '^summary:' while the run" \
      "writes one summary line:" >&2
    grep -n '^summary:' "${scratch}/run/out" >&2
    return 1
  }
  [[ "$(grep -ci '^summary:' "${scratch}/run/out")" -eq 1 ]] || {
    echo "$(grep -ci '^summary:' "${scratch}/run/out") lines open with the summary token in any" \
      "case, so a directory named SUMMARY: forged one:" >&2
    grep -ni '^summary:' "${scratch}/run/out" >&2
    return 1
  }
  # The five forged sessions still print, each in its own eight-character column with its title
  # where the pinned layout puts it, so the guard folded the prefix rather than the row.
  local pair word title
  for pair in "error|the forged error row" "warning|the forged warning row" \
    "note|the forged note row" "summary|the forged summary row" \
    "SUMMARY|the shouted summary row"; do
    word="${pair%%|*}"
    title="${pair#*|}"
    [[ "$(grep -cF -- "${title}" "${scratch}/run/out")" -eq 1 ]] || {
      echo "the session named after '${word}' printed no single row:" >&2
      cat "${scratch}/run/out" >&2
      return 1
    }
    row="$(grep -F -- "${title}" "${scratch}/run/out")"
    [[ "${row:9:${#title}}" == "${title}" ]] || {
      echo "the row for '${word}' does not start its title at column 10, so the sid column" \
        "changed width: '${row}'" >&2
      return 1
    }
    [[ "${row:0:8}" == "${word}"* ]] || {
      echo "the row for '${word}' lost its own name in the first column: '${row}'" >&2
      return 1
    }
    [[ "${row}" != "${word}:"* ]] || {
      echo "the row for '${word}' still opens with the report prefix '${word}:'" >&2
      return 1
    }
  done
  # The pair: the same store, run against the program with this fix's own lines taken back out.
  # Before the fourth token and the case fold the column held `summary:` and `SUMMARY:` verbatim, so
  # the count a reader takes of the run's own closing line came back 2 plain and 3 case-folded.
  local pre="${scratch}/pre-fix.py" rc2
  prechange_sweeper "${pre}" report-prefixes || return 1
  local SWEEPER="${pre}"
  rc2="$(sweep "${scratch}/pre" "${tree}" --repo /r)"
  [[ "${rc2}" -eq 1 ]] || {
    echo "the pre-fix run exited ${rc2}, expected the same 1 for the same refused row" >&2
    cat "${scratch}/pre/out" "${scratch}/pre/err" >&2
    return 1
  }
  [[ "$(grep -c '^summary:' "${scratch}/pre/out")" -eq 2 ]] || {
    echo "the pre-fix run printed $(grep -c '^summary:' "${scratch}/pre/out") '^summary:' lines," \
      "expected the forged one beside the run's own, so the count above proves nothing:" >&2
    grep -n '^summary:' "${scratch}/pre/out" >&2
    return 1
  }
  [[ "$(grep -ci '^summary:' "${scratch}/pre/out")" -eq 3 ]] || {
    echo "the pre-fix run printed $(grep -ci '^summary:' "${scratch}/pre/out") lines opening with" \
      "the summary token in any case, expected two forged spellings beside the run's own:" >&2
    grep -ni '^summary:' "${scratch}/pre/out" >&2
    return 1
  }
  assert_ascii "${scratch}/run/out"
  assert_ascii "${scratch}/run/err"
}

@test "reflect_and_evolve_skill: a namespaced spawn tool past the name cap is still counted" {
  local tree scratch rc want
  # The verb arrives under a namespace as often as bare, so the name is split on the namespace
  # separator and each segment is tested whole. This test ran the count against the name already
  # cut to TOOL_MAX for print, so a name long enough to lose its tail to that cut stopped holding
  # the verb: a session whose whole fan-out was mcp__<long_server>__spawn_subagent reported
  # "subagents": 0 and dropped out of the note. The print cut is a print bound and stays; the
  # count reads the name as the store wrote it.
  tree="${BATS_TEST_TMPDIR}/namespaced"
  scratch="$(make_scratch)"
  python3 - "${tree}" "${SWEEPER}" <<'RFE_NAMESPACED_STORE' || return 1
import importlib.util
import json
import os
import sys

spec = importlib.util.spec_from_file_location("sweeper", sys.argv[2])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

NAME = "mcp__a_very_long_namespaced_server_prefix__spawn_subagent"
if mod.SPAWN_TOOL not in NAME:
    raise SystemExit("the fixture name no longer carries the spawn verb at all")
if len(NAME) <= mod.TOOL_MAX:
    raise SystemExit("the fixture name fits the %d-character print cut, so the count proves"
                     " nothing" % mod.TOOL_MAX)
if mod.SPAWN_TOOL in NAME[:mod.TOOL_MAX]:
    raise SystemExit("the fixture name keeps the verb after the print cut, so the count proves"
                     " nothing")

store = os.path.join(sys.argv[1], "sessions", "%2Fr")
sess = os.path.join(store, "01a1n000-0000-7000-8000-000000000000")
os.makedirs(sess, exist_ok=True)
with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
    json.dump({"generated_title": "spawned through a namespace",
               "last_active_at": "2026-11-18T09:00:00.000000Z",
               "num_messages": 5, "git_root_dir": "/r"}, fh)
with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
    json.dump({"turnCount": 5, "toolCallCount": 30, "toolFailureCount": 0,
               "errorCount": 0, "regenerationCount": 0, "compactionCount": 0,
               "contextWindowUsage": 30, "primaryModelId": "agent-swarm",
               "toolsUsed": [NAME, "read_file", NAME]}, fh)
RFE_NAMESPACED_STORE
  rc="$(sweep "${scratch}/json" "${tree}" --repo /r --json)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the namespaced-spawn run exited ${rc}, expected 0" >&2
    cat "${scratch}/json/err" >&2
    return 1
  }
  grep -qF -- '"subagents": 1' "${scratch}/json/out" || {
    echo "the session that spawned through a namespaced tool was counted as running alone:" >&2
    cat "${scratch}/json/out" >&2
    return 1
  }
  # The print bound is untouched: the name still goes out cut to TOOL_MAX, still without the verb,
  # and the duplicate entry is still de-duplicated to two names.
  python3 - "${scratch}/json/out" "${SWEEPER}" <<'RFE_NAMESPACED_ROW' || return 1
import importlib.util
import json
import sys

spec = importlib.util.spec_from_file_location("sweeper", sys.argv[2])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

rows = [json.loads(line) for line in open(sys.argv[1], encoding="utf-8") if line.strip()]
if len(rows) != 1:
    raise SystemExit("%s: %d rows, expected the one" % (sys.argv[1], len(rows)))
toolset = rows[0]["toolset"]
if len(toolset) != 2:
    raise SystemExit("%s: the printed tool set holds %d names, expected the stored two"
                     % (sys.argv[1], len(toolset)))
for name in toolset:
    if len(name) > mod.TOOL_MAX:
        raise SystemExit("%s: the print cut let %r past the %d-character bound"
                         % (sys.argv[1], name, mod.TOOL_MAX))
if mod.SPAWN_TOOL in toolset[0]:
    raise SystemExit("%s: the tool set prints the uncut name %r, so the cap moved"
                     % (sys.argv[1], toolset[0]))
if toolset[0] != "mcp__a_very_long_namespaced_server_prefi":
    raise SystemExit("%s: the namespaced name printed as %r, not as the cut form"
                     % (sys.argv[1], toolset[0]))
RFE_NAMESPACED_ROW
  # And the fleet number agrees with the row rather than reporting a store that never spread.
  want='note: fan-out: 1 of 1 sessions read spawned a subagent; lanes: agent-swarm x1'
  rc="$(sweep "${scratch}/plain" "${tree}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the namespaced-spawn plain run exited ${rc}, expected 0" >&2
    cat "${scratch}/plain/err" >&2
    return 1
  }
  grep -qxF -- "${want}" "${scratch}/plain/out" || {
    echo "the fan-out note missed the session the print cut hid:" >&2
    grep -n '^note: fan-out' "${scratch}/plain/out" >&2
    return 1
  }
  assert_ascii "${scratch}/plain/out"
  assert_ascii "${scratch}/json/err"
}

@test "reflect_and_evolve_skill: a dangling signals.json link is named as a link" {
  local tree scratch good ghost dangling rc last
  # A link planted where a session's signals.json belongs is the shape a sibling workspace on the
  # shared sessions volume leaves behind, and one whose target is gone has to read as the link it
  # is rather than as a session that never wrote the file. The open answers ELOOP for a link on
  # this kernel, measured, so the ENOENT branch this guard sits in is reached only where the flag
  # is not honoured or the link appears behind the open -- which is why the branch itself is
  # driven below with the open answering ENOENT, and the store shape above is held by the run.
  tree="${BATS_TEST_TMPDIR}/dangling"
  scratch="$(make_scratch)"
  good="$(make_session "${tree}" 01a1k000 "the readable neighbour" 5 11 0 0 0 0 8 \
    "2026-11-18T09:00:00.000000Z")"
  [[ -s "${good}/signals.json" ]] || {
    echo "the probe tree built no readable neighbour session, so the claim would be vacuous" >&2
    return 1
  }
  dangling="$(make_session "${tree}" 01a1d000 "the dangling one" 4 9 0 0 0 0 6 \
    "2026-11-18T10:00:00.000000Z")"
  rm -f "${dangling}/signals.json"
  ln -s "${tree}/no-such-file.json" "${dangling}/signals.json"
  [[ -L "${dangling}/signals.json" && ! -e "${dangling}/signals.json" ]] || {
    echo "the probe built no dangling signals.json link, so the claim would be vacuous" >&2
    return 1
  }
  ghost="$(make_session "${tree}" 01a1g000 "never wrote signals" 4 9 0 0 0 0 6 \
    "2026-11-18T11:00:00.000000Z")"
  rm -f "${ghost}/signals.json"
  [[ ! -e "${ghost}/signals.json" && ! -L "${ghost}/signals.json" ]] || {
    echo "the probe left a file where the truly absent session belongs" >&2
    return 1
  }
  rc="$(sweep "${scratch}/run" "${tree}" --repo /r)"
  [[ "${rc}" -eq 1 ]] || {
    echo "the dangling-link run exited ${rc}, expected 1, the status of a run that carried on and reported a failure" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  grep -qF -- 'error: 01a1d000 could not be read: signals.json is a symlink' \
    "${scratch}/run/out" || {
    echo "the dangling link printed no line naming it a symlink:" >&2
    grep -n '01a1d000' "${scratch}/run/out" >&2
    return 1
  }
  if grep -qF -- '01a1d000 has no readable signals.json' "${scratch}/run/out"; then
    echo "a planted link read as a session that never wrote its signals.json:" >&2
    grep -n '01a1d000' "${scratch}/run/out" >&2
    return 1
  fi
  # The other half of the guard: a session that truly never wrote the file still says so, so the
  # link check cannot swallow the ordinary missing-file case.
  grep -qF -- 'warning: 01a1g000 has no readable signals.json, skipped' \
    "${scratch}/run/out" || {
    echo "the session with no signals.json at all stopped printing its missing-file warning:" >&2
    grep -n '01a1g000' "${scratch}/run/out" >&2
    return 1
  }
  grep -qE '^01a1k000 ' "${scratch}/run/out" || {
    echo "one planted link stopped the readable neighbour printing:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  }
  last="$(tail -n 1 "${scratch}/run/out")"
  [[ "${last}" == "summary: 1 ok, 1 warnings, 1 failed (of 3 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 1 warnings, 1 failed (of 3 session directories considered store-wide)'" >&2
    return 1
  }
  assert_ascii "${scratch}/run/out"
  assert_ascii "${scratch}/run/err"
  # The branch itself, driven directly: an open() that answers ENOENT for a path islink names a
  # link -- what a filesystem that does not honour O_NOFOLLOW hands this program, and what the
  # module's own comment already treats as the link case on the other branch. Absent is still
  # absent, so the guard cannot turn a missing file into a failure.
  python3 - "${SWEEPER}" "${tree}" <<'RFE_DANGLING_BRANCH' || return 1
import importlib.util
import os
import sys

spec = importlib.util.spec_from_file_location("sweeper", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

store = os.path.join(sys.argv[2], "sessions", "%2Fr")
victim = os.path.join(store, "01a1d000-0000-7000-8000-000000000000", "signals.json")
if not os.path.islink(victim):
    raise SystemExit("%s: the victim is not a link, so the branch cannot be reached" % victim)
absent = os.path.join(store, "01a1g000-0000-7000-8000-000000000000", "signals.json")
if os.path.islink(absent) or os.path.exists(absent):
    raise SystemExit("%s: the absent case is not an ordinary missing file" % absent)

real_open = os.open


def enoent_open(path, flags, *args):
    if os.path.abspath(path) == victim:
        raise FileNotFoundError(2, "No such file or directory")
    return real_open(path, flags, *args)


mod.os.open = enoent_open
try:
    try:
        got = mod.load_json_object(victim)
    except mod.ReadError as exc:
        got = "ReadError: %s" % exc
    else:
        if got is not None:
            raise SystemExit("%s: the link read as a document, not as a link" % victim)
        raise SystemExit("%s: an open that answered ENOENT over a planted link returned absent,"
                         " which is what a session that never wrote the file says" % victim)
    if "is a symlink" not in got:
        raise SystemExit("%s: the link reported %r, which does not name a symlink"
                         % (victim, got))
    if mod.load_json_object(absent) is not None:
        raise SystemExit("%s: a genuinely missing file stopped reading as absent" % absent)
finally:
    mod.os.open = real_open
RFE_DANGLING_BRANCH
}

@test "reflect_and_evolve_skill: the store lstat comment claims only the refusal it makes" {
  # The comment over the store-component walk used to say the guard stops a sibling handing this
  # run a fabricated row to rank and to count in the fan-out denominator. It stops the link and
  # nothing else: the same sibling's ordinary mkdir under the store key, with two regular JSON
  # files in it, lands a row that ranks beside the real ones, because a volume every one of this
  # owner's workspaces mounts carries nothing this run could authenticate a directory by. The
  # comment has to say which of the two it refuses.
  python3 - "${SWEEPER}" <<'RFE_STORE_COMMENT' || return 1
import sys

path = sys.argv[1]
with open(path, encoding="utf-8") as handle:
    lines = handle.read().splitlines()
hit = None
for index, text in enumerate(lines):
    if text.strip() == "linked = first_linked_component(store)":
        hit = index
        break
if hit is None:
    raise SystemExit("%s: the store lstat is gone, so the comment has nothing to document" % path)
start = hit
while start > 0 and lines[start - 1].strip().startswith("#"):
    start -= 1
comment = " ".join(text.strip().lstrip("#").strip() for text in lines[start:hit])
if not comment:
    raise SystemExit("%s:%d: the store lstat carries no comment" % (path, hit + 1))
if "symlink" not in comment:
    raise SystemExit("the comment never names the symlink its guard refuses: %s" % comment)
if "planted directory" not in comment or "authenticat" not in comment:
    raise SystemExit("the comment does not say an ordinary planted directory under the store key"
                     " is left unauthenticated: %s" % comment)
for claim in ("fabricated row", "fan-out denominator"):
    if claim in comment:
        raise SystemExit("the comment still promises the guard closes the %s: %s"
                         % (claim, comment))
RFE_STORE_COMMENT
}

@test "reflect_and_evolve_skill: a tool name merely holding the spawn verb is not a spawn" {
  local tree scratch rc pre rc2
  # The fan-out number is only worth reading if the roster behind it is honest, and this store's
  # roster holds names that carry the verb without spawning anything. no_spawn_subagent_helper
  # buries the verb inside one longer word; mcp__s__spawn_subagent carries it as its own whole
  # segment after the namespace separator. A bare substring test counted both, so a session that
  # merely polled a child was ranked as a wave, and three of the polling tools this store shows
  # hold the word "subagent" without spawning a thing.
  tree="${BATS_TEST_TMPDIR}/verb-inside-a-word"
  scratch="$(make_scratch)"
  python3 - "${tree}" <<'RFE_VERB_STORE' || return 1
import json
import os
import sys

store = os.path.join(sys.argv[1], "sessions", "%2Fr")
SPEC = [
    ("01a1h001", "the helper only", ["no_spawn_subagent_helper"]),
    ("01a1h002", "namespaced verb", ["mcp__s__spawn_subagent"]),
    ("01a1h003", "namespaced helper", ["mcp__s__no_spawn_subagent_helper"]),
    ("01a1h004", "ran alone", ["read_file"]),
]
for sid, title, tools in SPEC:
    sess = os.path.join(store, "%s-0000-7000-8000-000000000000" % sid)
    os.makedirs(sess, exist_ok=True)
    with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
        json.dump({"generated_title": title,
                   "last_active_at": "2026-11-18T09:00:00.000000Z",
                   "num_messages": 4, "git_root_dir": "/r"}, fh)
    with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
        json.dump({"turnCount": 4, "toolCallCount": 9, "toolFailureCount": 0,
                   "errorCount": 0, "regenerationCount": 0, "compactionCount": 0,
                   "contextWindowUsage": 20, "primaryModelId": "agent",
                   "toolsUsed": tools}, fh)
RFE_VERB_STORE
  rc="$(sweep "${scratch}/json" "${tree}" --repo /r --json)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the verb-shape sweep exited ${rc}" >&2
    cat "${scratch}/json/err" >&2
    return 1
  }
  python3 - "${scratch}/json/out" <<'RFE_VERB_ROWS' || return 1
import json
import sys

# The verb has to stand whole inside a namespace segment: the namespaced name spawned, the two
# names that only hold it inside a longer word did not.
WANT = {"01a1h001": 0, "01a1h002": 1, "01a1h003": 0, "01a1h004": 0}
rows = {}
for line in open(sys.argv[1], encoding="utf-8"):
    if line.strip():
        row = json.loads(line)
        rows[row["sid"]] = row
if sorted(rows) != sorted(WANT):
    raise SystemExit("%s: rows are %r, expected %r" % (sys.argv[1], sorted(rows), sorted(WANT)))
for sid, want in WANT.items():
    got = rows[sid].get("subagents")
    if got != want:
        raise SystemExit("%s: %s reports subagents %r, expected %r from toolset %r"
                         % (sys.argv[1], sid, got, want, rows[sid]["toolset"]))
RFE_VERB_ROWS
  # One of the four fanned out, which is the number the closing line has to carry.
  rc="$(sweep "${scratch}/plain" "${tree}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the verb-shape table run exited ${rc}" >&2
    cat "${scratch}/plain/err" >&2
    return 1
  }
  grep -qxF -- 'note: fan-out: 1 of 4 sessions read spawned a subagent; lanes: agent x1' \
    "${scratch}/plain/out" || {
    echo "the fan-out note did not count one session out of four:" >&2
    grep -n '^note: fan-out' "${scratch}/plain/out" >&2
    return 1
  }
  # The pair: a bare substring test on the lower-cased name is what this fix took out, and it
  # counts both helper names, so the assertions above would have passed on nothing at all had the
  # strip not restored it.
  pre="${scratch}/pre-fix.py"
  prechange_sweeper "${pre}" spawn-substring || return 1
  local SWEEPER="${pre}"
  rc2="$(sweep "${scratch}/pre" "${tree}" --repo /r)"
  [[ "${rc2}" -eq 0 ]] || {
    echo "the pre-fix verb-shape run exited ${rc2}, expected the same 0" >&2
    cat "${scratch}/pre/out" "${scratch}/pre/err" >&2
    return 1
  }
  grep -qxF -- 'note: fan-out: 3 of 4 sessions read spawned a subagent; lanes: agent x3' \
    "${scratch}/pre/out" || {
    echo "the pre-fix run did not count the two helper names as fan-out, so the claim above is" \
      "not the substring test's to make:" >&2
    grep -n '^note: fan-out' "${scratch}/pre/out" >&2
    return 1
  }
  assert_ascii "${scratch}/json/out"
  assert_ascii "${scratch}/plain/out"
}

@test "reflect_and_evolve_skill: two spellings of the verb in one tool set are one fan-out" {
  local tree scratch rc pre rc2
  # The field is a flag and the note counts sessions, so a row can never carry more than one. The
  # verb arrives bare and namespaced as often as not, and a tool set holding both spellings is
  # still the one session that fanned out. Counting names rather than sessions also put the note at
  # odds with the rows it sums: the note counted a row into the fan-out once while the row itself
  # reported two.
  tree="${BATS_TEST_TMPDIR}/two-spellings"
  scratch="$(make_scratch)"
  python3 - "${tree}" <<'RFE_SPELLINGS_STORE' || return 1
import json
import os
import sys

store = os.path.join(sys.argv[1], "sessions", "%2Fr")
SPEC = [
    ("01a1d001", "both spellings", ["spawn_subagent", "mcp__s__spawn_subagent"]),
    ("01a1d002", "one spelling", ["spawn_subagent"]),
    ("01a1d003", "ran alone", ["read_file"]),
]
for sid, title, tools in SPEC:
    sess = os.path.join(store, "%s-0000-7000-8000-000000000000" % sid)
    os.makedirs(sess, exist_ok=True)
    with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
        json.dump({"generated_title": title,
                   "last_active_at": "2026-11-18T09:00:00.000000Z",
                   "num_messages": 4, "git_root_dir": "/r"}, fh)
    with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
        json.dump({"turnCount": 4, "toolCallCount": 9, "toolFailureCount": 0,
                   "errorCount": 0, "regenerationCount": 0, "compactionCount": 0,
                   "contextWindowUsage": 20, "primaryModelId": "agent",
                   "toolsUsed": tools}, fh)
RFE_SPELLINGS_STORE
  rc="$(sweep "${scratch}/json" "${tree}" --repo /r --json)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the two-spelling sweep exited ${rc}" >&2
    cat "${scratch}/json/err" >&2
    return 1
  }
  rc="$(sweep "${scratch}/plain" "${tree}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the two-spelling table run exited ${rc}" >&2
    cat "${scratch}/plain/err" >&2
    return 1
  }
  python3 - "${scratch}/json/out" "${scratch}/plain/out" <<'RFE_SPELLINGS_ROWS' || return 1
import json
import re
import sys

rows = []
for line in open(sys.argv[1], encoding="utf-8"):
    if line.strip():
        rows.append(json.loads(line))
by_sid = {row["sid"]: row for row in rows}
if sorted(by_sid) != ["01a1d001", "01a1d002", "01a1d003"]:
    raise SystemExit("%s: rows are %r" % (sys.argv[1], sorted(by_sid)))
both = by_sid["01a1d001"]
if both["subagents"] != 1:
    raise SystemExit("%s: the session holding both spellings reports subagents %r, expected 1:"
                     " a flag is not a width (toolset %r)"
                     % (sys.argv[1], both["subagents"], both["toolset"]))
if any(row["subagents"] > 1 for row in rows):
    raise SystemExit("%s: a row counts more than one spawn: %r"
                     % (sys.argv[1], [(r["sid"], r["subagents"]) for r in rows]))
note = [line for line in open(sys.argv[2], encoding="utf-8")
        if line.startswith("note: fan-out: ")]
if len(note) != 1:
    raise SystemExit("%s: expected one fan-out note, got %r" % (sys.argv[2], note))
matched = re.match(r"note: fan-out: (\d+) of (\d+) sessions read spawned", note[0])
if not matched:
    raise SystemExit("%s: the fan-out note is not the pinned shape: %r" % (sys.argv[2], note[0]))
counted = sum(1 for row in rows if row["subagents"])
if int(matched.group(1)) != counted or int(matched.group(2)) != len(rows):
    raise SystemExit("%s: the note counts %r of %r while the rows give %d of %d, so the note and"
                     " the rows are two different populations"
                     % (sys.argv[2], matched.group(1), matched.group(2), counted, len(rows)))
RFE_SPELLINGS_ROWS
  # The pair: counting names rather than sessions is what the fix took out. Restored, the row for
  # the double-spelling session carries 2 and the note, which counts rows, says 2 of 3 -- the note
  # and the rows disagree, which is the state this test exists to refuse.
  pre="${scratch}/pre-fix.py"
  prechange_sweeper "${pre}" spawn-width || return 1
  local SWEEPER="${pre}"
  rc2="$(sweep "${scratch}/pre" "${tree}" --repo /r --json)"
  [[ "${rc2}" -eq 0 ]] || {
    echo "the pre-fix two-spelling sweep exited ${rc2}, expected the same 0" >&2
    cat "${scratch}/pre/out" "${scratch}/pre/err" >&2
    return 1
  }
  rc2="$(sweep "${scratch}/pre-plain" "${tree}" --repo /r)"
  [[ "${rc2}" -eq 0 ]] || {
    echo "the pre-fix two-spelling table run exited ${rc2}, expected the same 0" >&2
    return 1
  }
  python3 - "${scratch}/pre/out" "${scratch}/pre-plain/out" <<'RFE_SPELLINGS_PRE' || return 1
import json
import re
import sys

rows = [json.loads(line) for line in open(sys.argv[1], encoding="utf-8") if line.strip()]
by_sid = {row["sid"]: row for row in rows}
if by_sid["01a1d001"]["subagents"] != 2:
    raise SystemExit("%s: the pre-fix run did not count both spellings as two spawns, so the"
                     " flag assertion above proves nothing: %r"
                     % (sys.argv[1], by_sid["01a1d001"]["subagents"]))
note = [line for line in open(sys.argv[2], encoding="utf-8")
        if line.startswith("note: fan-out: ")]
matched = re.match(r"note: fan-out: (\d+) of (\d+) sessions read spawned", note[0])
if not matched or int(matched.group(1)) != 2:
    raise SystemExit("%s: the pre-fix note is %r, expected it to count the two rows that spawned"
                     " while the rows sum to 3" % (sys.argv[2], note))
if sum(row["subagents"] for row in rows) != 3:
    raise SystemExit("%s: the pre-fix rows do not sum past the note, so no disagreement was shown"
                     ": %r" % (sys.argv[1], [(r["sid"], r["subagents"]) for r in rows]))
RFE_SPELLINGS_PRE
  assert_ascii "${scratch}/json/out"
  assert_ascii "${scratch}/plain/out"
}

@test "reflect_and_evolve_skill: a --json run that clips the store says so and counts what it read" {
  local tree scratch rc pre rc2
  # The table's truncation note reached the reader in one mode only. A --json run off a store of 21
  # printed 3 objects, closed with "3 ok", and named a fan-out counted against all 21, with nothing
  # anywhere on either stream saying those were two views of one store rather than two stores -- and
  # the fan-out line counts the sessions read, so a reader holding no truncation line has nothing to
  # divide it against.
  tree="${BATS_TEST_TMPDIR}/clipped"
  scratch="$(make_scratch)"
  python3 - "${tree}" <<'RFE_CLIP_STORE' || return 1
import json
import os
import sys

store = os.path.join(sys.argv[1], "sessions", "%2Fr")
# Twenty-one readable sessions, nine of which spawned: the truncation note has to name the whole
# store and the fan-out has to count against it, not against the three rows printed.
for i in range(21):
    sid = "01a1c%03d" % i
    sess = os.path.join(store, "%s-0000-7000-8000-000000000000" % sid)
    os.makedirs(sess, exist_ok=True)
    with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
        json.dump({"generated_title": "clipped session %d" % i,
                   "last_active_at": "2026-11-18T09:00:00.000000Z",
                   "num_messages": 4, "git_root_dir": "/r"}, fh)
    with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
        json.dump({"turnCount": 4, "toolCallCount": 9, "toolFailureCount": i % 3,
                   "errorCount": 0, "regenerationCount": 0, "compactionCount": 0,
                   "contextWindowUsage": 20, "primaryModelId": "agent",
                   "toolsUsed": ["spawn_subagent"] if i < 9 else ["read_file"]}, fh)
RFE_CLIP_STORE
  rc="$(sweep "${scratch}/json" "${tree}" --repo /r --limit 3 --json)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the clipped --json run exited ${rc}" >&2
    cat "${scratch}/json/err" >&2
    return 1
  }
  [[ "$(grep -c . "${scratch}/json/out")" -eq 3 ]] || {
    echo "the --json run printed $(grep -c . "${scratch}/json/out") objects, expected the 3 --limit" \
      "allows:" >&2
    cat "${scratch}/json/out" >&2
    return 1
  }
  grep -qxF -- 'note: showing 3 of 21 sessions read; raise --limit for the rest' \
    "${scratch}/json/err" || {
    echo "the clipped --json run named no truncation on the prose stream:" >&2
    grep -n '^note: ' "${scratch}/json/err" >&2
    return 1
  }
  # The fan-out names the population it counted: all 21 the store yielded, not the 3 printed.
  grep -qxF -- 'note: fan-out: 9 of 21 sessions read spawned a subagent; lanes: agent x9' \
    "${scratch}/json/err" || {
    echo "the fan-out note did not count against the sessions read:" >&2
    grep -n '^note: fan-out' "${scratch}/json/err" >&2
    return 1
  }
  # The machine stream stays machine-readable: the note rides stderr with the rest of the prose.
  if grep -q '^note: ' "${scratch}/json/out"; then
    echo "a report note landed on the machine-readable stream:" >&2
    grep -n '^note: ' "${scratch}/json/out" >&2
    return 1
  fi
  # The pair: before the fix the note sat inside the table branch, so --json printed no truncation
  # line at all, and it spelled the denominator "sessions" rather than "sessions read".
  pre="${scratch}/pre-fix.py"
  prechange_sweeper "${pre}" json-truncation || return 1
  local SWEEPER="${pre}"
  rc2="$(sweep "${scratch}/pre" "${tree}" --repo /r --limit 3 --json)"
  [[ "${rc2}" -eq 0 ]] || {
    echo "the pre-fix clipped run exited ${rc2}, expected the same 0" >&2
    cat "${scratch}/pre/out" "${scratch}/pre/err" >&2
    return 1
  }
  if grep -q '^note: showing ' "${scratch}/pre/err"; then
    echo "the pre-fix run already printed the truncation note in --json mode, so the claim above" \
      "proves nothing:" >&2
    grep -n '^note: showing ' "${scratch}/pre/err" >&2
    return 1
  fi
  grep -qxF -- 'note: fan-out: 9 of 21 sessions spawned a subagent; lanes: agent x9' \
    "${scratch}/pre/err" || {
    echo "the pre-fix fan-out note is not the unqualified line this fix replaced:" >&2
    grep -n '^note: fan-out' "${scratch}/pre/err" >&2
    return 1
  }
  assert_ascii "${scratch}/json/out"
  assert_ascii "${scratch}/json/err"
}

@test "reflect_and_evolve_skill: a symlinked home is named by the directory it resolves to" {
  local tree real link want scratch rc pre rc2
  # The store note is the one line a reader uses to check whose sessions the table holds, and --home
  # is a path a person or a boot script types. Resolved to the absolute path only, a --home that is
  # itself a link to a store printed the link while every row came from the directory the link points
  # at, so the line meant to prove provenance named somewhere the rows are not.
  tree="${BATS_TEST_TMPDIR}/linked-home"
  real="${tree}/real-home"
  link="${tree}/link-home"
  scratch="$(make_scratch)"
  mkdir -p "${real}"
  ln -s "${real}" "${link}"
  [[ -L "${link}" ]] || {
    echo "the probe built no symlinked home, so the claim would be vacuous" >&2
    return 1
  }
  python3 - "${real}" <<'RFE_LINKHOME_STORE' || return 1
import json
import os
import sys

store = os.path.join(os.path.realpath(sys.argv[1]), "sessions", "%2Fr")
sess = os.path.join(store, "01a1n000-0000-7000-8000-000000000000")
os.makedirs(sess, exist_ok=True)
with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
    json.dump({"generated_title": "behind the link",
               "last_active_at": "2026-11-18T09:00:00.000000Z",
               "num_messages": 4, "git_root_dir": "/r"}, fh)
with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
    json.dump({"turnCount": 4, "toolCallCount": 9, "toolFailureCount": 0,
               "errorCount": 0, "regenerationCount": 0, "compactionCount": 0,
               "contextWindowUsage": 20, "primaryModelId": "agent",
               "toolsUsed": ["read_file"]}, fh)
RFE_LINKHOME_STORE
  real="$(realpath "${real}")"
  [[ "${link}" != "${real}" ]] || {
    echo "the link path and the resolved path are the same string, so nothing is being proved" >&2
    return 1
  }
  rc="$(sweep "${scratch}/run" "${link}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the linked-home run exited ${rc}, expected 0" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  grep -qE '^01a1n000 ' "${scratch}/run/out" || {
    echo "the run through the linked home printed no row, so it read nothing:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  }
  want="note: reading store ${real}/sessions/%2Fr"
  grep -qxF -- "${want}" "${scratch}/run/out" || {
    echo "the store note did not name the resolved directory, expected '${want}':" >&2
    grep -n '^note: reading store' "${scratch}/run/out" >&2
    return 1
  }
  if grep -qF -- "${link}/sessions" "${scratch}/run/out" "${scratch}/run/err"; then
    echo "the note named the link rather than the directory the rows came from:" >&2
    grep -nF -- "${link}/sessions" "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  fi
  # The pair: abspath leaves the link standing, which is the line this fix replaced. The component
  # walk has to come back out too, or the pre-fix copy refuses the link instead of printing it.
  pre="${scratch}/pre-fix.py"
  prechange_sweeper "${pre}" abspath-home-no-walk || return 1
  local SWEEPER="${pre}"
  rc2="$(sweep "${scratch}/pre" "${link}" --repo /r)"
  [[ "${rc2}" -eq 0 ]] || {
    echo "the pre-fix linked-home run exited ${rc2}, expected the same 0" >&2
    return 1
  }
  grep -qxF -- "note: reading store ${link}/sessions/%2Fr" "${scratch}/pre/out" || {
    echo "the pre-fix run did not print the link as the store it read, so the claim above proves" \
      "nothing:" >&2
    grep -n '^note: reading store' "${scratch}/pre/out" >&2
    return 1
  }
  assert_ascii "${scratch}/run/out"
  assert_ascii "${scratch}/run/err"
}

@test "reflect_and_evolve_skill: a newline in a repository path stays one reversible line" {
  local tree home repo scratch rc rc2 line_count
  # A path is the one value on the stream the reader is told to go and look at, and a repository
  # directory name can hold a control byte. Folding it the way a label is folded blanks the byte to a
  # space, which prints a directory that does not exist and cannot be recovered; leaving it alone
  # hands the stream a second report line, because a newline is itself ASCII and no ASCII filter
  # catches it. The path goes out in the reversible escape form instead, so the line stays whole and
  # the reader's unescape returns the name the store really holds.
  tree="${BATS_TEST_TMPDIR}/newline-path"
  home="${tree}/home"
  repo="${tree}/repo dir"$'\n'"note: forged"
  scratch="$(make_scratch)"
  python3 - "${home}" "${repo}" <<'RFE_NEWLINE_STORE' || return 1
import json
import os
import sys

home, repo = sys.argv[1], sys.argv[2]
store = os.path.join(os.path.realpath(home), "sessions",
                     os.path.abspath(repo).replace("/", "%2F"))
sess = os.path.join(store, "01a1z000-0000-7000-8000-000000000000")
os.makedirs(sess, exist_ok=True)
with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
    json.dump({"generated_title": "the odd-named repository",
               "last_active_at": "2026-11-18T09:00:00.000000Z",
               "num_messages": 4, "git_root_dir": repo}, fh)
with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
    json.dump({"turnCount": 4, "toolCallCount": 9, "toolFailureCount": 0,
               "errorCount": 0, "regenerationCount": 0, "compactionCount": 0,
               "contextWindowUsage": 20, "primaryModelId": "agent",
               "toolsUsed": ["read_file"]}, fh)
RFE_NEWLINE_STORE
  rc="$(sweep "${scratch}/run" "${home}" --repo "${repo}")"
  [[ "${rc}" -eq 0 ]] || {
    echo "the newline-path run exited ${rc}, expected 0" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  grep -qE '^01a1z000 ' "${scratch}/run/out" || {
    echo "the run read no row out of the store the odd key names:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  }
  # One header, one row, the store note, the unmeasured-spawn note, the child roll-up, the fan-out
  # note, one summary: a forged second line would show up here as an eighth, and no ASCII scan would
  # have noticed the byte that wrote it. The count moved with the roll-up, which every run now owes
  # its reader.
  line_count="$(grep -c . "${scratch}/run/out")"
  [[ "${line_count}" -eq 7 ]] || {
    echo "the newline-path run printed ${line_count} lines, expected 7:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  }
  [[ "$(grep -c '^note: reading store ' "${scratch}/run/out")" -eq 1 ]] || {
    echo "the store was named by other than one line:" >&2
    grep -n '^note: reading store ' "${scratch}/run/out" >&2
    return 1
  }
  if grep -qE '^note: forged' "${scratch}/run/out" "${scratch}/run/err"; then
    echo "the control byte in the path opened a second report line:" >&2
    grep -n '^note:' "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  fi
  python3 - "${scratch}/run/out" "${home}" "${repo}" escaped <<'RFE_NEWLINE_NOTE' || return 1
import codecs
import os
import sys

out_path, home, repo, mode = sys.argv[1:5]
store = os.path.join(os.path.realpath(home), "sessions",
                     os.path.abspath(repo).replace("/", "%2F"))
notes = [line.rstrip("\n") for line in open(out_path, encoding="utf-8")
         if line.startswith("note: reading store ")]
if len(notes) != 1:
    raise SystemExit("%s: expected one store note, got %r" % (out_path, notes))
printed = notes[0][len("note: reading store "):]
recovered = codecs.decode(printed, "unicode_escape")
if any(ord(ch) < 32 or ord(ch) == 127 for ch in printed):
    raise SystemExit("%s: the store note carries a raw control byte: %r" % (out_path, printed))
if mode == "escaped":
    if recovered != store:
        raise SystemExit("%s: the note prints %r, which unescapes to %r and not to the store the"
                         " rows came from (%r)" % (out_path, printed, recovered, store))
    if not os.path.isdir(recovered):
        raise SystemExit("%s: the path the note names is no directory: %r" % (out_path, recovered))
else:
    if recovered == store or os.path.isdir(recovered):
        raise SystemExit("%s: the unfolded note still names the real store (%r), so the fold this"
                         " test pins was never the thing at work" % (out_path, recovered))
RFE_NEWLINE_NOTE
  # The pair: the line the fix replaced screened the path as a label, which blanked the byte to a
  # space -- one line still, but a directory that does not exist and no way back to the real name.
  local pre="${scratch}/pre-fix.py"
  prechange_sweeper "${pre}" store-note-screen || return 1
  local SWEEPER="${pre}"
  rc2="$(sweep "${scratch}/pre" "${home}" --repo "${repo}")"
  [[ "${rc2}" -eq 0 ]] || {
    echo "the pre-fix newline-path run exited ${rc2}, expected the same 0" >&2
    return 1
  }
  python3 - "${scratch}/pre/out" "${home}" "${repo}" blanked <<'RFE_NEWLINE_PRE' || return 1
import codecs
import os
import sys

out_path, home, repo, mode = sys.argv[1:5]
store = os.path.join(os.path.realpath(home), "sessions",
                     os.path.abspath(repo).replace("/", "%2F"))
notes = [line.rstrip("\n") for line in open(out_path, encoding="utf-8")
         if line.startswith("note: reading store ")]
if len(notes) != 1:
    raise SystemExit("%s: expected one store note from the pre-fix run, got %r"
                     % (out_path, notes))
printed = notes[0][len("note: reading store "):]
if printed == store or codecs.decode(printed, "unicode_escape") == store:
    raise SystemExit("%s: the pre-fix note still names the real store (%r), so the reversible fold"
                     " above proves nothing" % (out_path, printed))
if os.path.isdir(codecs.decode(printed, "unicode_escape")):
    raise SystemExit("%s: the pre-fix note names a directory that exists (%r), so nothing was"
                     " blanked" % (out_path, printed))
RFE_NEWLINE_PRE
  assert_ascii "${scratch}/run/out"
  assert_ascii "${scratch}/run/err"
}

@test "reflect_and_evolve_skill: the summary names the store its counts were drawn from" {
  local tree scratch rc pre pre2 rc2 rc3 dirs
  # The three counts on the closing line do not share one population: ok is the slice --limit kept,
  # while the warnings and failures were counted against every directory the sweep considered, the
  # links it refused included. A bare "20 ok, 52 warnings, 0 failed" off a store of thirteen hundred
  # sessions read as twenty rows that were nearly clean, so the line has to name the population
  # beside the slice -- and name the store's, not the window's the fleet notes divide by.
  tree="${BATS_TEST_TMPDIR}/denominators"
  scratch="$(make_scratch)"
  python3 - "${tree}" <<'RFE_DENOM_STORE' || return 1
import json
import os
import sys

store = os.path.join(sys.argv[1], "sessions", "%2Fr")
# Forty session directories: twenty readable, twenty that never wrote a signals.json and so each
# carry a store-wide warning. Neither --since nor --limit changes how many directories were read.
for i in range(40):
    sid = "01a1y%03d" % i
    sess = os.path.join(store, "%s-0000-7000-8000-000000000000" % sid)
    os.makedirs(sess, exist_ok=True)
    with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
        json.dump({"generated_title": "denominator row %d" % i,
                   "last_active_at": "2026-11-18T09:00:00.000000Z",
                   "num_messages": 4, "git_root_dir": "/r"}, fh)
    if i < 20:
        with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
            json.dump({"turnCount": 4, "toolCallCount": 9, "toolFailureCount": i % 4,
                       "errorCount": 0, "regenerationCount": 0, "compactionCount": 0,
                       "contextWindowUsage": 20, "primaryModelId": "agent",
                       "toolsUsed": ["read_file"]}, fh)
RFE_DENOM_STORE
  dirs="$(find "${tree}/sessions/%2Fr" -mindepth 1 -maxdepth 1 -type d | wc -l)"
  [[ "${dirs}" -eq 40 ]] || {
    echo "the fixture holds ${dirs} session directories, expected 40" >&2
    return 1
  }
  rc="$(sweep "${scratch}/run" "${tree}" --repo /r --limit 5)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the --limit run over the forty-directory store exited ${rc}" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  # The slice is five rows; the warnings and the denominator are the whole store's.
  local last='summary: 5 ok, 20 warnings, 0 failed (of 40 session directories considered store-wide)'
  [[ "$(tail -n 1 "${scratch}/run/out")" == "${last}" ]] || {
    echo "the closing line is '$(tail -n 1 "${scratch}/run/out")', expected '${last}'" >&2
    return 1
  }
  [[ "$(grep -c '^01a1y' "${scratch}/run/out")" -eq 5 ]] || {
    echo "the table printed other than the five rows --limit allows:" >&2
    grep -c '^01a1y' "${scratch}/run/out" >&2
    return 1
  }
  # The pairs, taken from the shipped bytes before either copy is made: without the parenthetical the
  # line reads as twenty warnings from the five rows the reader is looking at, and with the fan-out
  # note's own words over its own population the line reports the --limit window as the store.
  pre="${scratch}/pre-bare.py"
  pre2="${scratch}/pre-window.py"
  prechange_sweeper "${pre}" bare-summary || return 1
  prechange_sweeper "${pre2}" shared-denominator || return 1
  local SWEEPER="${pre}"
  rc2="$(sweep "${scratch}/pre" "${tree}" --repo /r --limit 5)"
  [[ "${rc2}" -eq 0 ]] || {
    echo "the pre-fix --limit run exited ${rc2}, expected the same 0" >&2
    return 1
  }
  [[ "$(tail -n 1 "${scratch}/pre/out")" == "summary: 5 ok, 20 warnings, 0 failed" ]] || {
    echo "the pre-fix closing line is '$(tail -n 1 "${scratch}/pre/out")', expected it to name no" \
      "population at all, so the assertion above proves nothing:" >&2
    tail -n 3 "${scratch}/pre/out" >&2
    return 1
  }
  SWEEPER="${pre2}"
  rc3="$(sweep "${scratch}/pre-window" "${tree}" --repo /r --limit 5)"
  [[ "${rc3}" -eq 0 ]] || {
    echo "the second pre-fix --limit run exited ${rc3}, expected the same 0" >&2
    return 1
  }
  # The twenty rows the --since window kept, printed as the population the twenty warnings came out
  # of -- neither the five rows --limit left on the page nor the forty directories the store holds.
  # The reader who divides the fan-out note's M by this number gets a store twenty wide.
  [[ "$(tail -n 1 "${scratch}/pre-window/out")" == \
    "summary: 5 ok, 20 warnings, 0 failed (of 20 sessions read)" ]] || {
    echo "the second pre-fix closing line is '$(tail -n 1 "${scratch}/pre-window/out")', expected the" \
      "window the fleet notes counted to be stated as the population, so the store-wide denominator" \
      "above proves nothing:" >&2
    tail -n 3 "${scratch}/pre-window/out" >&2
    return 1
  }
  assert_ascii "${scratch}/run/out"
  assert_ascii "${scratch}/run/err"
}

@test "reflect_and_evolve_skill: every link shape a sibling can plant is named by the errno arm" {
  local tree scratch rc pre
  # The store rides the per-owner volume every one of this owner's workspaces mounts, so a sibling
  # plants links where a session's signals.json belongs. The comment over the FileNotFoundError
  # branch now claims the measured truth: on a kernel that honours O_NOFOLLOW the open answers ELOOP
  # for every shape such a link takes -- dangling, chained, a self-loop, one aimed at a directory,
  # one aimed out of the store -- and the branch below that, not the absent-file branch, is what
  # names each of them. That claim is behaviour, so it is pinned here rather than restated: the
  # errno arm is driven with islink taken away, which leaves it the only thing that can answer.
  tree="${BATS_TEST_TMPDIR}/link-shapes"
  scratch="$(make_scratch)"
  python3 - "${tree}" <<'RFE_SHAPES_STORE' || return 1
import json
import os
import sys

home = sys.argv[1]
os.makedirs(home, exist_ok=True)
store = os.path.join(home, "sessions", "%2Fr")
outside = os.path.join(home, "outside-424242.json")
with open(outside, "w", encoding="utf-8") as fh:
    json.dump({"turnCount": 424242, "toolCallCount": 424242, "toolFailureCount": 0,
               "errorCount": 0, "regenerationCount": 0, "compactionCount": 0,
               "contextWindowUsage": 20, "primaryModelId": "agent",
               "toolsUsed": ["OUTSIDE-READ-424242"]}, fh)
os.makedirs(os.path.join(home, "adir"), exist_ok=True)


def session(sid):
    sess = os.path.join(store, "%s-0000-7000-8000-000000000000" % sid)
    os.makedirs(sess, exist_ok=True)
    with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
        json.dump({"generated_title": "planted link %s" % sid,
                   "last_active_at": "2026-11-18T09:00:00.000000Z",
                   "num_messages": 4, "git_root_dir": "/r"}, fh)
    return sess


def plant(sid, target):
    sess = session(sid)
    path = os.path.join(sess, "signals.json")
    if os.path.lexists(path):
        os.remove(path)
    os.symlink(target, path)
    return sess


plant("01a1g101", os.path.join(home, "gone.json"))
chain = plant("01a1g102", "chain2.json")
os.symlink("signals.json", os.path.join(chain, "chain2.json"))
plant("01a1g103", "signals.json")
plant("01a1g104", os.path.join(home, "adir"))
plant("01a1g105", outside)
good = session("01a1g100")
with open(os.path.join(good, "signals.json"), "w", encoding="utf-8") as fh:
    json.dump({"turnCount": 4, "toolCallCount": 9, "toolFailureCount": 0,
               "errorCount": 0, "regenerationCount": 0, "compactionCount": 0,
               "contextWindowUsage": 20, "primaryModelId": "agent",
               "toolsUsed": ["read_file"]}, fh)
for sid in ("01a1g101", "01a1g102", "01a1g103", "01a1g104", "01a1g105"):
    path = os.path.join(store, "%s-0000-7000-8000-000000000000" % sid, "signals.json")
    if not os.path.islink(path):
        raise SystemExit("%s: the probe planted no link, so the claim would be vacuous" % path)
RFE_SHAPES_STORE
  rc="$(sweep "${scratch}/run" "${tree}" --repo /r)"
  [[ "${rc}" -eq 1 ]] || {
    echo "the link-shape run exited ${rc}, expected 1, the status of a run that refused rows" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  local sid
  for sid in 01a1g101 01a1g102 01a1g103 01a1g104 01a1g105; do
    grep -qF -- "error: ${sid} could not be read: signals.json is a symlink" \
      "${scratch}/run/out" || {
      echo "the link named ${sid} printed no line naming it a symlink:" >&2
      grep -n "${sid}" "${scratch}/run/out" >&2
      return 1
    }
    if grep -qF -- "${sid} has no readable" "${scratch}/run/out"; then
      echo "a planted link read as a session that never wrote its file: ${sid}" >&2
      grep -n "${sid}" "${scratch}/run/out" >&2
      return 1
    fi
  done
  if grep -qF -- '424242' "${scratch}/run/out" "${scratch}/run/err"; then
    echo "a counter from the file outside the store reached the output, so the link was followed:" >&2
    grep -nF -- '424242' "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  fi
  grep -qE '^01a1g100 ' "${scratch}/run/out" || {
    echo "five planted links stopped the readable neighbour printing:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  }
  [[ "$(tail -n 1 "${scratch}/run/out")" == "summary: 1 ok, 0 warnings, 5 failed (of 6 session directories considered store-wide)" ]] || {
    echo "the closing line is '$(tail -n 1 "${scratch}/run/out")', expected the five refusals and" \
      "the one readable row:" >&2
    return 1
  }
  # The branch, driven: with islink answering False for every path, only the errno arm can name the
  # link. That is the arm the corrected comment says carries all five shapes.
  python3 - "${SWEEPER}" "${tree}" symlink <<'RFE_SHAPES_BRANCH' || return 1
import importlib.util
import os
import sys

spec = importlib.util.spec_from_file_location("sweeper", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
store = os.path.join(sys.argv[2], "sessions", "%2Fr")
want = sys.argv[3]
mod.os.path.islink = lambda path: False
for sid in ("01a1g101", "01a1g102", "01a1g103", "01a1g104", "01a1g105"):
    path = os.path.join(store, "%s-0000-7000-8000-000000000000" % sid, "signals.json")
    try:
        got = "returned %r" % (mod.load_json_object(path),)
    except mod.ReadError as exc:
        got = "ReadError: %s" % exc
    named = "is a symlink" in got
    if named != (want == "symlink"):
        raise SystemExit("%s: with islink taken away the answer is %r, expected naming a symlink"
                         " = %r" % (path, got, want == "symlink"))
RFE_SHAPES_BRANCH
  # The pair: take the errno arm out and the same five links answer with the kernel's own wording,
  # which is what the store-wide reader would meet.
  pre="${scratch}/pre-fix.py"
  prechange_sweeper "${pre}" eloop-naming || return 1
  python3 - "${pre}" "${tree}" kernel <<'RFE_SHAPES_PRE' || return 1
import importlib.util
import os
import sys

spec = importlib.util.spec_from_file_location("sweeper", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
store = os.path.join(sys.argv[2], "sessions", "%2Fr")
mod.os.path.islink = lambda path: False
for sid in ("01a1g101", "01a1g102", "01a1g103", "01a1g104", "01a1g105"):
    path = os.path.join(store, "%s-0000-7000-8000-000000000000" % sid, "signals.json")
    try:
        got = "returned %r" % (mod.load_json_object(path),)
    except mod.ReadError as exc:
        got = "ReadError: %s" % exc
    if "is a symlink" in got:
        raise SystemExit("%s: the pre-fix copy still named the link a symlink (%r), so the errno"
                         " arm above is not what answers" % (path, got))
    if "Too many levels" not in got:
        raise SystemExit("%s: the pre-fix copy answered %r, not the kernel's own ELOOP wording,"
                         " so the pair proves nothing" % (path, got))
RFE_SHAPES_PRE
  assert_ascii "${scratch}/run/out"
  assert_ascii "${scratch}/run/err"
}

@test "reflect_and_evolve_skill: a run that refused a row exits 1, a clean run 0, usage 2" {
  local tree clean scratch rc pre rc2 outside victim fifo
  # Every caller of this sweeper -- a Bats test, a shell && chain, the coder_script boot path --
  # reads the status and nothing else. Refusing every row a store held used to close with the same
  # 0 as a clean sweep, so a store this program could not read looked like a store with nothing
  # wrong in it. The status is asserted here on the three refusal shapes, on a clean store, and on
  # the two usage answers that stay argparse's.
  tree="${BATS_TEST_TMPDIR}/exit-codes"
  scratch="$(make_scratch)"
  # (a) a symlinked store directory, refused by collect's lstat.
  mkdir -p "${tree}/storelink/sessions"
  clean="${tree}/clean"
  victim="$(make_session "${clean}" 01a1x000 "the readable one" 4 9 0 0 0 0 20 \
    "2026-11-18T09:00:00.000000Z")"
  [[ -s "${victim}/signals.json" ]] || {
    echo "the probe built no readable session, so the clean-run claim would be vacuous" >&2
    return 1
  }
  ln -s "${clean}/sessions/%2Fr" "${tree}/storelink/sessions/%2Fr"
  [[ -L "${tree}/storelink/sessions/%2Fr" ]] || {
    echo "the probe built no symlinked store directory, so the claim would be vacuous" >&2
    return 1
  }
  # (b) a signals.json linked out of the store.
  mkdir -p "${tree}/outsidelink/sessions"
  cp -r "${clean}/sessions/%2Fr" "${tree}/outsidelink/sessions/"
  outside="${tree}/outside-signals.json"
  printf '{"turnCount": 4, "toolCallCount": 424242, "toolFailureCount": 0, "errorCount": 0,\n "regenerationCount": 0, "compactionCount": 0, "contextWindowUsage": 20}\n' \
    >"${outside}"
  rm -f "${tree}/outsidelink/sessions/%2Fr/01a1x000-0000-7000-8000-000000000000/signals.json"
  ln -s "${outside}" "${tree}/outsidelink/sessions/%2Fr/01a1x000-0000-7000-8000-000000000000/signals.json"
  [[ -L "${tree}/outsidelink/sessions/%2Fr/01a1x000-0000-7000-8000-000000000000/signals.json" ]] || {
    echo "the probe built no symlinked signals.json, so the claim would be vacuous" >&2
    return 1
  }
  # (c) a FIFO where a signals.json belongs, which is the shape that used to hang a sweep.
  mkdir -p "${tree}/fifo/sessions"
  cp -r "${clean}/sessions/%2Fr" "${tree}/fifo/sessions/"
  fifo="${tree}/fifo/sessions/%2Fr/01a1x000-0000-7000-8000-000000000000/signals.json"
  rm -f "${fifo}"
  mkfifo "${fifo}"
  [[ -p "${fifo}" ]] || {
    echo "the probe built no FIFO signals.json, so the claim would be vacuous" >&2
    return 1
  }
  local SWEEP_TIMEOUT=20
  for shape in storelink outsidelink fifo; do
    rc="$(sweep "${scratch}/${shape}" "${tree}/${shape}" --repo /r)"
    [[ "${rc}" -eq 1 ]] || {
      echo "the ${shape} store exited ${rc}, expected 1, the status of a run that refused a row" >&2
      cat "${scratch}/${shape}/out" "${scratch}/${shape}/err" >&2
      return 1
    }
    if grep -qE '^01a1x000 ' "${scratch}/${shape}/out"; then
      echo "the ${shape} store refused nothing: it printed the row behind the refused path:" >&2
      cat "${scratch}/${shape}/out" >&2
      return 1
    fi
  done
  if grep -qF -- '424242' "${scratch}/outsidelink/out" "${scratch}/outsidelink/err"; then
    echo "the file outside the store was read through the link:" >&2
    grep -nF -- '424242' "${scratch}/outsidelink/out" "${scratch}/outsidelink/err" >&2
    return 1
  fi
  rc="$(sweep "${scratch}/clean" "${clean}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the clean store exited ${rc}, expected 0" >&2
    cat "${scratch}/clean/out" "${scratch}/clean/err" >&2
    return 1
  }
  rc="$(sweep "${scratch}/limit0" "${clean}" --repo /r --limit 0 --since "${WINDOW}")"
  [[ "${rc}" -eq 2 ]] || {
    echo "--limit 0 exited ${rc}, expected 2, the usage answer" >&2
    cat "${scratch}/limit0/out" "${scratch}/limit0/err" >&2
    return 1
  }
  rc="$(sweep "${scratch}/since-neg" "${clean}" --repo /r --since -1)"
  [[ "${rc}" -eq 2 ]] || {
    echo "--since -1 exited ${rc}, expected 2, the usage answer" >&2
    cat "${scratch}/since-neg/out" "${scratch}/since-neg/err" >&2
    return 1
  }
  # The pair: exit 0 whatever the run refused is the behaviour this fix took out, and the refusal
  # statuses above are the only thing standing between a broken store and a green boot path.
  pre="${scratch}/pre-fix.py"
  prechange_sweeper "${pre}" always-zero || return 1
  local SWEEPER="${pre}"
  for shape in storelink outsidelink fifo; do
    rc2="$(sweep "${scratch}/pre-${shape}" "${tree}/${shape}" --repo /r)"
    [[ "${rc2}" -eq 0 ]] || {
      echo "the pre-fix ${shape} store exited ${rc2}, expected the 0 this fix refuses, so the" \
        "statuses above prove nothing:" >&2
      cat "${scratch}/pre-${shape}/out" "${scratch}/pre-${shape}/err" >&2
      return 1
    }
  done
  rc2="$(sweep "${scratch}/pre-limit0" "${clean}" --repo /r --limit 0 --since "${WINDOW}")"
  [[ "${rc2}" -eq 2 ]] || {
    echo "the pre-fix usage answer moved off 2 to ${rc2}, so the usage pair is not the same story" >&2
    return 1
  }
  assert_ascii "${scratch}/clean/out"
  assert_ascii "${scratch}/storelink/out"
}

@test "reflect_and_evolve_skill: the per-call spawn detail is reported unmeasured and a planted trace stays unopened" {
  local tree scratch rc want
  # The width half of the fan-out question -- how many spawn_subagent calls one session made, how
  # many of them carried a subagent_type, and the count per named type -- has no source in the two
  # files this sweep opens: signals.json stores toolsUsed de-duplicated, so the one spawn and the
  # ten-spawn wave carry the identical set, and neither file holds a per-call record at all. The
  # store does keep such a record, in the transcript beside them, and that transcript is the file
  # this program is not the sanctioned reader of. So the run states the half it cannot measure, and
  # a wave planted in that transcript has to leave nothing on either stream -- a printed zero least
  # of all, since a zero is what a reader would take for a machine that never fans out.
  tree="${BATS_TEST_TMPDIR}/spawn-trace"
  scratch="$(make_scratch)"
  python3 - "${tree}" <<'RFE_TRACE_STORE' || return 1
import json
import os
import sys

store = os.path.join(sys.argv[1], "sessions", "%2Fr")
sess = os.path.join(store, "01a1w001-0000-7000-8000-000000000000")
os.makedirs(sess, exist_ok=True)
with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
    json.dump({"generated_title": "the wide parent",
               "last_active_at": "2026-11-18T09:00:00.000000Z",
               "num_messages": 4, "current_model_id": "agent", "git_root_dir": "/r"}, fh)
with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
    json.dump({"turnCount": 4, "toolCallCount": 9, "toolFailureCount": 0,
               "errorCount": 0, "regenerationCount": 0, "compactionCount": 0,
               "contextWindowUsage": 20, "primaryModelId": "agent",
               "toolsUsed": ["spawn_subagent", "read_file"]}, fh)
# The store's own shape for a call: one assistant line per turn, each call carrying its name and
# its JSON-encoded arguments. Three spawns here, two naming a type and one naming none, which is
# the wave this line is asked to count and cannot.
CALLS = [
    ("c1", {"subagent_type": "explorer", "prompt": "TRACE-CANARY-4f1a"}),
    ("c2", {"subagent_type": "reviewer", "prompt": "TRACE-CANARY-4f1a"}),
    ("c3", {"prompt": "TRACE-CANARY-4f1a with no type named"}),
]
with open(os.path.join(sess, "chat_history.jsonl"), "w", encoding="utf-8") as fh:
    for call_id, arguments in CALLS:
        json.dump({"type": "assistant", "model_id": "agent",
                   "tool_calls": [{"id": call_id, "name": "spawn_subagent",
                                   "arguments": json.dumps(arguments)}]}, fh)
        fh.write("\n")
RFE_TRACE_STORE
  [[ -s "${tree}/sessions/%2Fr/01a1w001-0000-7000-8000-000000000000/chat_history.jsonl" ]] || {
    echo "the probe planted no trace, so every claim below would be vacuous" >&2
    return 1
  }
  want='note: spawn calls: not measured; summary.json and signals.json record the tool set'
  want="${want} de-duplicated and hold no per-call record, so how many spawn_subagent calls a"
  want="${want} session made, how many named a type, and the count per type stay unknown;"
  want="${want} subagents on a row is a flag, not a width"
  rc="$(sweep "${scratch}/plain" "${tree}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the planted-trace run exited ${rc}" >&2
    cat "${scratch}/plain/out" "${scratch}/plain/err" >&2
    return 1
  }
  # The probe has to have been swept, or the silence below would prove nothing.
  grep -q '^01a1w001 ' "${scratch}/plain/out" || {
    echo "the sweep printed no row for the planted session:" >&2
    cat "${scratch}/plain/out" "${scratch}/plain/err" >&2
    return 1
  }
  grep -qxF -- "${want}" "${scratch}/plain/out" || {
    echo "the run printed no line saying the per-call counts are unmeasured, expected:" >&2
    echo "${want}" >&2
    grep -n '^note: ' "${scratch}/plain/out" >&2
    return 1
  }
  # The half the store does answer stays the flag it is: one spawn tool, three planted calls, and
  # the fan-out line counts the one session that fanned out.
  grep -qxF -- 'note: fan-out: 1 of 1 sessions read spawned a subagent; lanes: agent x1' \
    "${scratch}/plain/out" || {
    echo "the fan-out line is not the one-session flag this store supports:" >&2
    grep -n '^note: fan-out' "${scratch}/plain/out" >&2
    return 1
  }
  # Neither a count nor any value only the planted trace carries may reach a stream.
  if grep -qE 'spawn calls: [0-9]' "${scratch}/plain/out" "${scratch}/plain/err"; then
    echo "a spawn count reached the stream off a store that cannot supply one:" >&2
    grep -nE 'spawn calls: [0-9]' "${scratch}/plain/out" "${scratch}/plain/err" >&2
    return 1
  fi
  if grep -qiE 'explorer|reviewer|subagent_type' "${scratch}/plain/out" "${scratch}/plain/err"; then
    echo "a value only the planted trace carries reached the stream:" >&2
    grep -niE 'explorer|reviewer|subagent_type' "${scratch}/plain/out" \
      "${scratch}/plain/err" >&2
    return 1
  fi
  assert_ascii "${scratch}/plain/out"
  # --json: the note joins the prose on stderr, and the row gains no key. A key pinned to null
  # would let a reader fold the missing measurement into a zero, so the absence is the schema here
  # and the note above is what says so.
  rc="$(sweep "${scratch}/json" "${tree}" --repo /r --json)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the planted-trace --json run exited ${rc}" >&2
    cat "${scratch}/json/err" >&2
    return 1
  }
  grep -qxF -- "${want}" "${scratch}/json/err" || {
    echo "the --json run printed no unmeasured-spawn note on stderr:" >&2
    grep -n '^note: ' "${scratch}/json/err" >&2
    return 1
  }
  python3 - "${scratch}/json/out" <<'RFE_TRACE_ROWS' || return 1
import json
import sys

KEYS = ["sid", "title", "turns", "tools", "toolfail", "errors", "regen", "compaction", "ctx%",
        "age", "model", "toolset", "subagents"]
rows = [json.loads(line) for line in open(sys.argv[1], encoding="utf-8") if line.strip()]
if len(rows) != 1:
    raise SystemExit("%s: %d JSON rows, expected the one planted session"
                     % (sys.argv[1], len(rows)))
row = rows[0]
extra = sorted(set(row) - set(KEYS))
missing = sorted(set(KEYS) - set(row))
if extra or missing:
    raise SystemExit("%s: keys are %s (missing %s, unexpected %s)"
                     % (sys.argv[1], sorted(row), missing, extra))
if row["subagents"] != 1:
    raise SystemExit("%s: subagents is %r, expected the flag for one session that fanned out"
                     " while the planted trace holds three calls"
                     % (sys.argv[1], row["subagents"]))
RFE_TRACE_ROWS
  # "Never reads" is the half an output scan cannot see, so the same tree is swept in-process here
  # and the claim is made on what was opened: the transcript stays unopened even though it is
  # exactly the file the question this note answers would live in.
  python3 - "${SWEEPER}" "${tree}" <<'RFE_TRACE_OPEN' || return 1
import importlib.util
import sys
from datetime import datetime, timezone

sweeper, home = sys.argv[1], sys.argv[2]
opened = []


def hook(event, args):
    if event in ("open", "os.open"):
        opened.append(str(args[0]))


sys.addaudithook(hook)
spec = importlib.util.spec_from_file_location("session_signals", sweeper)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
with open("/dev/null", "w", encoding="utf-8") as sink:
    rc = module.run(home, "/r", 20, 3650, False, sink, sink,
                    datetime(2026, 11, 20, tzinfo=timezone.utc))
if rc != 0:
    raise SystemExit("the in-process sweep exited %d" % rc)
under = sorted({p.rsplit("/", 1)[-1] for p in opened if p.startswith(home)})
# The same three as the privacy probe: the two session documents, plus the home's config.toml the
# dispatch-width note reads its ceiling off. A planted trace file is exactly what must not join
# that set, so the equality stays.
if under != ["config.toml", "signals.json", "summary.json"]:
    raise SystemExit("the sweep opened %r under a store holding a spawn-bearing trace, expected"
                     " the two session files and the home's config.toml" % (under,))
RFE_TRACE_OPEN
}

@test "reflect_and_evolve_skill: the run rolls up the children it opened by the type each names itself" {
  local tree scratch rc last prev want
  # The per-call width stays unmeasured, but the store answers the other half of the fleet question
  # out of the two files this sweep already opens: a spawned session writes its own summary.json,
  # and that document names the definition the spawn rode. How many children carry a definition and
  # how many carry the store's own default is the ratio a reflection arrives asking for, so the run
  # counts them -- and prints counts, never the names, which is what keeps a run that read no
  # transcript indistinguishable, on either stream, from one that could not. Two store fields decide
  # the count and neither is the name alone: the kind admits a row, because a parent names itself in
  # this field as well and a headless run is nobody's child, and the store's default name counts as
  # unnamed, because that is what it writes when the spawn named nothing.
  tree="${BATS_TEST_TMPDIR}/children"
  scratch="$(make_scratch)"
  python3 - "${tree}" <<'RFE_CHILD_STORE' || return 1
import json
import os
import sys

store = os.path.join(sys.argv[1], "sessions", "%2Fr")
# sid, title, session_kind, agent_name, toolsUsed, lane. The parent is the only row that spawned;
# the rest are what its wave wrote into this same store key.
SPEC = [
    ("01a1h001", "the parent that spawned", None, None, ["spawn_subagent"], "agent-swarm"),
    ("01a1h002", "child on a named definition", "subagent", "implementer", ["read_file"],
     "agent-swarm"),
    ("01a1h003", "child on another definition", "subagent", "tester", ["read_file"], "agent-review"),
    ("01a1h004", "child on the store default", "subagent", "general-purpose", ["read_file"],
     "agent-swarm"),
    ("01a1h005", "child naming nothing", "subagent", None, ["read_file"], "agent"),
    ("01a1h006", "resumed child naming a definition", "subagent_resume", "documenter",
     ["read_file"], "agent-swarm"),
    ("01a1h007", "a headless run naming itself", "headless", "grok-build-plan", ["read_file"],
     "agent"),
]
for sid, title, kind, name, tools, lane in SPEC:
    sess = os.path.join(store, "%s-0000-7000-8000-000000000000" % sid)
    os.makedirs(sess, exist_ok=True)
    summary = {"generated_title": title,
               "last_active_at": "2026-11-18T09:00:00.000000Z",
               "num_messages": 4, "current_model_id": lane, "git_root_dir": "/r"}
    if kind is not None:
        summary["session_kind"] = kind
    if name is not None:
        summary["agent_name"] = name
    with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
        json.dump(summary, fh)
    with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
        json.dump({"turnCount": 4, "toolCallCount": 9, "toolFailureCount": 0,
                   "errorCount": 0, "regenerationCount": 0, "compactionCount": 0,
                   "contextWindowUsage": 20, "primaryModelId": lane,
                   "toolsUsed": tools}, fh)
RFE_CHILD_STORE
  want='note: child types: 3 named a type, 2 named none (of 5 subagent sessions read);'
  want="${want} children in a worktree-keyed store (...%2Fsubagent-<uuid>) sit outside this sweep"
  rc="$(sweep "${scratch}/plain" "${tree}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the child sweep exited ${rc}" >&2
    cat "${scratch}/plain/err" >&2
    return 1
  }
  grep -qxF -- "${want}" "${scratch}/plain/out" || {
    echo "the run printed no roll-up of the children it opened, expected:" >&2
    echo "${want}" >&2
    grep -n '^note: ' "${scratch}/plain/out" >&2
    return 1
  }
  [[ "$(grep -c '^note: child types' "${scratch}/plain/out")" -eq 1 ]] || {
    echo "the child roll-up came out as more than one line:" >&2
    grep -n '^note: child types' "${scratch}/plain/out" >&2
    return 1
  }
  # The measured half and the unmeasured half stay two lines, and the fan-out stays the run's last
  # word about the fleet with the summary last of all -- each still the bytes its own test pins.
  last="$(tail -n 1 "${scratch}/plain/out")"
  [[ "${last}" == "summary: 7 ok, 0 warnings, 0 failed (of 7 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 7 ok, 0 warnings, 0 failed (of 7 session directories considered store-wide)'" >&2
    return 1
  }
  prev="$(tail -n 2 "${scratch}/plain/out" | head -n 1)"
  [[ "${prev}" == 'note: fan-out: 1 of 7 sessions read spawned a subagent; lanes: agent-swarm x1' ]] || {
    echo "the line before the summary is '${prev}', expected the fan-out note" >&2
    return 1
  }
  prev="$(tail -n 3 "${scratch}/plain/out" | head -n 1)"
  [[ "${prev}" == "${want}" ]] || {
    echo "the line before the fan-out note is '${prev}', expected the child roll-up" >&2
    return 1
  }
  # Counts only: a stored definition name on either stream would mean the run prints what it was
  # asked to count, and this store wrote every one of them into a file the sweep is allowed to open.
  if grep -qE 'implementer|tester|documenter|general-purpose|grok-build-plan' \
    "${scratch}/plain/out" "${scratch}/plain/err"; then
    echo "the roll-up put a stored name on a stream:" >&2
    grep -nE 'implementer|tester|documenter|general-purpose|grok-build-plan' \
      "${scratch}/plain/out" "${scratch}/plain/err" >&2
    return 1
  fi
  assert_ascii "${scratch}/plain/out"
  assert_ascii "${scratch}/plain/err"
  # Under --json the line joins the prose on stderr and the rows grow no key for it: a field every
  # parent row would carry empty is the always-null key the note above says this run will not print.
  rc="$(sweep "${scratch}/json" "${tree}" --repo /r --json)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the --json child sweep exited ${rc}" >&2
    cat "${scratch}/json/err" >&2
    return 1
  }
  grep -qxF -- "${want}" "${scratch}/json/err" || {
    echo "the --json run printed no child roll-up on the prose stream:" >&2
    grep -n '^note: ' "${scratch}/json/err" >&2
    return 1
  }
  python3 - "${scratch}/json/out" <<'RFE_CHILD_ROWS' || return 1
import json
import sys

rows = [json.loads(line) for line in open(sys.argv[1], encoding="utf-8") if line.strip()]
if len(rows) != 7:
    raise SystemExit("%s: %d JSON rows, expected the seven planted sessions"
                     % (sys.argv[1], len(rows)))
# The row keys the suite pins elsewhere, unchanged. A child's kind or name added here would sit
# empty on every row that is not somebody's child, which is the always-null key the note above
# says this run does not print; the roll-up rides the prose stream instead.
KEYS = sorted(["sid", "title", "turns", "tools", "toolfail", "errors", "regen", "compaction",
               "ctx%", "age", "model", "toolset", "subagents"])
for row in rows:
    if sorted(row) != KEYS:
        raise SystemExit("%s: %s carries keys %r, expected exactly %r"
                         % (sys.argv[1], row["sid"], sorted(row), KEYS))
RFE_CHILD_ROWS
  # The tail is a claim about this run's reach, so it has to go when the run is the one case it does
  # not describe: pointed at a worktree-keyed child store, those children are the population rather
  # than the gap, and a note still calling them invisible would be the dishonest one.
  local wtree
  wtree="${BATS_TEST_TMPDIR}/worktree"
  python3 - "${wtree}" <<'RFE_CHILDT_STORE' || return 1
import json
import os
import sys

store = os.path.join(sys.argv[1], "sessions",
                     "%2Fhome%2Fcoder%2F.grok%2Fworktrees%2Fez%2Fsubagent-01a1c001")
sess = os.path.join(store, "01a1c001-0000-7000-8000-000000000000")
os.makedirs(sess)
with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
    json.dump({"generated_title": "the child in its own worktree",
               "session_kind": "subagent", "agent_name": "tester",
               "last_active_at": "2026-11-18T09:00:00.000000Z",
               "num_messages": 4, "current_model_id": "agent-swarm",
               "git_root_dir": "/home/coder/.grok/worktrees/ez/subagent-01a1c001"}, fh)
with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
    json.dump({"turnCount": 3, "toolCallCount": 5, "toolFailureCount": 0, "errorCount": 0,
               "regenerationCount": 0, "compactionCount": 0, "contextWindowUsage": 12,
               "primaryModelId": "agent-swarm", "toolsUsed": ["read_file"]}, fh)
RFE_CHILDT_STORE
  rc="$(sweep "${scratch}/wt" "${wtree}" --repo '/home/coder/.grok/worktrees/ez/subagent-01a1c001')"
  [[ "${rc}" -eq 0 ]] || {
    echo "the worktree-child sweep exited ${rc}" >&2
    cat "${scratch}/wt/err" >&2
    return 1
  }
  grep -qxF -- 'note: child types: 1 named a type, 0 named none (of 1 subagent sessions read)' \
    "${scratch}/wt/out" || {
    echo "the run over a worktree-keyed child store did not print the roll-up on its own:" >&2
    grep -n '^note: child types' "${scratch}/wt/out" >&2
    return 1
  }
  if grep -qF -- 'sit outside this sweep' "${scratch}/wt/out"; then
    echo "the run over a worktree-keyed child store still called those children invisible:" >&2
    grep -n '^note: child types' "${scratch}/wt/out" >&2
    return 1
  fi
}

@test "reflect_and_evolve_skill: a store holding no child prints the roll-up as zero with its denominator" {
  local tree scratch rc last prev want
  # A count that goes silent at zero is the failure the fan-out note already closes against, and the
  # same reason holds here: a sweep over a store of nothing but parents has to read as a measurement
  # that found no child, not as a run that never asked. The zero case keeps the denominator and the
  # edge, because a store this run counted as holding no child is exactly where a wave parked in
  # worktree-keyed stores would explain the nothing.
  tree="${BATS_TEST_TMPDIR}/no-children"
  scratch="$(make_scratch)"
  python3 - "${tree}" <<'RFE_CHILDZERO_STORE' || return 1
import json
import os
import sys

store = os.path.join(sys.argv[1], "sessions", "%2Fr")
for sid, lane in (("01a1i001", "agent"), ("01a1i002", "agent-xhigh")):
    sess = os.path.join(store, "%s-0000-7000-8000-000000000000" % sid)
    os.makedirs(sess, exist_ok=True)
    with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
        json.dump({"generated_title": "a parent alone",
                   "last_active_at": "2026-11-18T09:00:00.000000Z",
                   "num_messages": 4, "current_model_id": lane, "git_root_dir": "/r"}, fh)
    with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
        json.dump({"turnCount": 4, "toolCallCount": 9, "toolFailureCount": 0,
                   "errorCount": 0, "regenerationCount": 0, "compactionCount": 0,
                   "contextWindowUsage": 20, "primaryModelId": lane,
                   "toolsUsed": ["read_file"]}, fh)
RFE_CHILDZERO_STORE
  want='note: child types: 0 named a type, 0 named none (of 0 subagent sessions read);'
  want="${want} children in a worktree-keyed store (...%2Fsubagent-<uuid>) sit outside this sweep"
  rc="$(sweep "${scratch}/plain" "${tree}" --repo /r)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the childless sweep exited ${rc}, expected 0 from a store that read clean" >&2
    cat "${scratch}/plain/err" >&2
    return 1
  }
  grep -qxF -- "${want}" "${scratch}/plain/out" || {
    echo "the childless run printed no zero roll-up, expected:" >&2
    echo "${want}" >&2
    grep -n '^note: ' "${scratch}/plain/out" >&2
    return 1
  }
  [[ "$(grep -c '^note: child types' "${scratch}/plain/out")" -eq 1 ]] || {
    echo "the childless run printed the roll-up more than once:" >&2
    grep -n '^note: child types' "${scratch}/plain/out" >&2
    return 1
  }
  # Its own zero, and the fan-out's, on two lines that do not contradict each other.
  last="$(tail -n 1 "${scratch}/plain/out")"
  [[ "${last}" == "summary: 2 ok, 0 warnings, 0 failed (of 2 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 2 ok, 0 warnings, 0 failed (of 2 session directories considered store-wide)'" >&2
    return 1
  }
  prev="$(tail -n 2 "${scratch}/plain/out" | head -n 1)"
  [[ "${prev}" == 'note: fan-out: 0 of 2 sessions read spawned a subagent' ]] || {
    echo "the line before the summary is '${prev}', expected the zero fan-out note" >&2
    return 1
  }
  prev="$(tail -n 3 "${scratch}/plain/out" | head -n 1)"
  [[ "${prev}" == "${want}" ]] || {
    echo "the line before the fan-out note is '${prev}', expected the zero child roll-up" >&2
    return 1
  }
  assert_ascii "${scratch}/plain/out"
  assert_ascii "${scratch}/plain/err"
  # The zero rides the prose stream under --json too, so a machine reader cannot tell a store with
  # no child in it from a run that printed nothing at all.
  rc="$(sweep "${scratch}/json" "${tree}" --repo /r --json)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the --json childless sweep exited ${rc}" >&2
    cat "${scratch}/json/err" >&2
    return 1
  }
  grep -qxF -- "${want}" "${scratch}/json/err" || {
    echo "the --json childless run printed no zero roll-up on the prose stream:" >&2
    grep -n '^note: ' "${scratch}/json/err" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: the child roll-up counts the window it swept, not the rows it printed" {
  local tree scratch rc pre rc2 want prewant
  # The roll-up is a claim about the store, so it reads every row the --since window kept -- the
  # same population the fan-out counts -- and not the --limit slice the table happened to print.
  # Counted off the printed rows, its denominator would move every time a reader raised --limit, and
  # the run below, whose two highest-scoring rows are both parents, would report a store holding no
  # child at all while five children sat in the same directory unread by the table.
  tree="${BATS_TEST_TMPDIR}/rollup-clipped"
  scratch="$(make_scratch)"
  python3 - "${tree}" <<'RFE_ROLLUP_STORE' || return 1
import json
import os
import sys

store = os.path.join(sys.argv[1], "sessions", "%2Fr")
# sid, title, session_kind, agent_name, toolfail, errors, spawned. The two parents carry the two
# highest scores, so --limit 2 prints them and no child at all; the five children all score zero
# and all sit inside the window.
SPEC = [
    ("01a1n001", "the parent that fanned out", None, None, 3, 1, True),
    ("01a1n002", "the other parent", None, None, 3, 1, True),
    ("01a1n003", "child on a named definition", "subagent", "implementer", 0, 0, False),
    ("01a1n004", "child on another definition", "subagent", "tester", 0, 0, False),
    ("01a1n005", "child on a third definition", "subagent", "reviewer", 0, 0, False),
    ("01a1n006", "child naming nothing", "subagent", None, 0, 0, False),
    ("01a1n007", "child on the store default", "subagent", "general-purpose", 0, 0, False),
]
for sid, title, kind, name, toolfail, errors, spawned in SPEC:
    sess = os.path.join(store, "%s-0000-7000-8000-000000000000" % sid)
    os.makedirs(sess, exist_ok=True)
    summary = {"generated_title": title,
               "last_active_at": "2026-11-18T09:00:00.000000Z",
               "num_messages": 4, "current_model_id": "agent-swarm", "git_root_dir": "/r"}
    if kind is not None:
        summary["session_kind"] = kind
    if name is not None:
        summary["agent_name"] = name
    with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
        json.dump(summary, fh)
    with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
        json.dump({"turnCount": 4, "toolCallCount": 9, "toolFailureCount": toolfail,
                   "errorCount": errors, "regenerationCount": 0, "compactionCount": 0,
                   "contextWindowUsage": 20, "primaryModelId": "agent-swarm",
                   "toolsUsed": ["spawn_subagent"] if spawned else ["read_file"]}, fh)
RFE_ROLLUP_STORE
  want='note: child types: 3 named a type, 2 named none (of 5 subagent sessions read);'
  want="${want} children in a worktree-keyed store (...%2Fsubagent-<uuid>) sit outside this sweep"
  rc="$(sweep "${scratch}/cut" "${tree}" --repo /r --limit 2)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the clipped roll-up run exited ${rc}" >&2
    cat "${scratch}/cut/err" >&2
    return 1
  }
  # The probe has to have been cut, or the claim below is the ordinary one the other two roll-up
  # tests already make: the table prints the two parents and none of the five children.
  [[ "$(grep -c '^01a1' "${scratch}/cut/out")" -eq 2 ]] || {
    echo "--limit 2 printed $(grep -c '^01a1' "${scratch}/cut/out") rows, expected the two parents" >&2
    cat "${scratch}/cut/out" >&2
    return 1
  }
  if grep -qE '^01a1n00[34567] ' "${scratch}/cut/out"; then
    echo "a child reached the printed slice, so the roll-up below could be reading the table:" >&2
    cat "${scratch}/cut/out" >&2
    return 1
  fi
  grep -qxF -- "${want}" "${scratch}/cut/out" || {
    echo "the roll-up did not count the five children the window kept:" >&2
    grep -n '^note: child types' "${scratch}/cut/out" >&2
    return 1
  }
  # The pair: counted off the printed slice, the same run over the same store reports a store with
  # no child in it, because the two rows it printed are both parents.
  pre="${scratch}/pre-fix.py"
  prechange_sweeper "${pre}" rollup-kept-slice || return 1
  local SWEEPER="${pre}"
  rc2="$(sweep "${scratch}/pre" "${tree}" --repo /r --limit 2)"
  [[ "${rc2}" -eq 0 ]] || {
    echo "the pre-change clipped run exited ${rc2}, expected the same 0" >&2
    cat "${scratch}/pre/out" "${scratch}/pre/err" >&2
    return 1
  }
  if grep -qxF -- "${want}" "${scratch}/pre/out"; then
    echo "the pre-change run already counted the whole window, so the claim above proves nothing:" >&2
    grep -n '^note: child types' "${scratch}/pre/out" >&2
    return 1
  fi
  prewant='note: child types: 0 named a type, 0 named none (of 0 subagent sessions read);'
  prewant="${prewant} children in a worktree-keyed store (...%2Fsubagent-<uuid>) sit outside this sweep"
  grep -qxF -- "${prewant}" "${scratch}/pre/out" || {
    echo "the pre-change roll-up is not the printed-slice count this pair is about:" >&2
    grep -n '^note: child types' "${scratch}/pre/out" >&2
    echo "expected: ${prewant}" >&2
    return 1
  }
  assert_ascii "${scratch}/cut/out"
  assert_ascii "${scratch}/cut/err"
}

@test "reflect_and_evolve_skill: a linked component above the store is refused and named" {
  local base tree other scratch planted rc rc2 last want pre
  # One level up from the store directory the sibling test above refuses, and the cheaper link to
  # plant: the store key is a single %-escaped component, so the one path element a sibling on the
  # shared per-owner volume has to touch is sessions itself. Neither guard one level down sees it.
  # The leaf lstat looks at the key only, and the store directory lstat answers "ordinary directory"
  # because os.path.join hands listdir the joined path and the kernel resolves the link on the way
  # in -- so the run ranked another tree's sessions as this repository's and closed at 0 while the
  # store note named the link. Every component of the store path now takes the lstat the leaf takes,
  # from the shallowest down, and the refusal names the one element to repair.
  base="$(cd "${BATS_TEST_TMPDIR}" && pwd -P)"
  tree="${base}/linked-parent"
  other="${base}/sibling-store"
  scratch="$(make_scratch)"
  planted="$(make_session "${other}" 01a1c000 "the row behind the linked parent" 9 20 4 3 0 0 7 \
    "2026-11-18T09:00:00.000000Z")"
  [[ -s "${planted}/signals.json" ]] || {
    echo "the probe built no planted session behind the link, so the claim would be vacuous" >&2
    return 1
  }
  mkdir -p "${tree}"
  ln -s "${other}/sessions" "${tree}/sessions"
  [[ -L "${tree}/sessions" ]] || {
    echo "the probe built no linked sessions directory, so the claim would be vacuous" >&2
    return 1
  }
  rc="$(sweep "${scratch}/run" "${tree}" --repo /r)"
  [[ "${rc}" -eq 1 ]] || {
    echo "a linked component above the store exited ${rc}, expected 1, the status of a run that" \
      "reported a failed row" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  want="the store path component ${tree}/sessions is a symlink"
  grep -qF -- "${want}" "${scratch}/run/out" || {
    echo "the run swept the tree behind the linked parent and printed nothing about the link:" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  # The operator gets one element to repair, so the line names the component rather than repeating
  # the leaf's wording about the store directory.
  if grep -qF -- 'the store directory is a symlink' "${scratch}/run/out"; then
    echo "the refusal blamed the store directory while the link sits one level above it:" >&2
    grep -n 'cannot read' "${scratch}/run/out" >&2
    return 1
  fi
  if grep -qE '^01a1c000 ' "${scratch}/run/out"; then
    echo "the run swept the tree behind the linked parent and ranked it:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  fi
  if grep -qF -- 'the row behind the linked parent' "${scratch}/run/out" "${scratch}/run/err"; then
    echo "a title from behind the linked parent reached the output:" >&2
    grep -nF -- 'the row behind the linked parent' "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  fi
  grep -qxF -- 'note: fan-out: 0 of 0 sessions read spawned a subagent' "${scratch}/run/out" || {
    echo "the fan-out note counted rows the run never owned:" >&2
    grep -n '^note: ' "${scratch}/run/out" >&2
    return 1
  }
  last="$(tail -n 1 "${scratch}/run/out")"
  # The refusal is a line about the run, not an outcome of any session directory: the store stayed
  # shut, so its population is zero and the three store fields add back up to that zero. The run
  # clause carries the refusal, which is also what still exits 1.
  want='summary: 0 ok, 0 warnings, 0 failed (of 0 session directories considered store-wide; 1 line about this run)'
  [[ "${last}" == "${want}" ]] || {
    echo "the closing line is '${last}', expected '${want}'" >&2
    return 1
  }
  # The pair: with the leaf-only lstat back, the same tree opens. The kernel resolves the linked
  # parent inside listdir, so the sibling's row ranks and the run calls it a clean sweep.
  pre="${scratch}/pre-fix.py"
  prechange_sweeper "${pre}" linked-component || return 1
  local SWEEPER="${pre}"
  rc2="$(sweep "${scratch}/pre" "${tree}" --repo /r)"
  [[ "${rc2}" -eq 0 ]] || {
    echo "the pre-fix linked-parent run exited ${rc2}, expected the 0 of a sweep that never looked" \
      "at the link" >&2
    cat "${scratch}/pre/out" "${scratch}/pre/err" >&2
    return 1
  }
  grep -qE '^01a1c000 ' "${scratch}/pre/out" || {
    echo "the pre-fix copy refused the tree too, so the claim above proves nothing:" >&2
    cat "${scratch}/pre/out" "${scratch}/pre/err" >&2
    return 1
  }
  assert_ascii "${scratch}/run/out"
  assert_ascii "${scratch}/run/err"
}

@test "reflect_and_evolve_skill: a store the run cannot list is refused by name and exits 1" {
  local home store scratch rc last pre rc2
  # The store-level refusals each name the directory they could not open and move the run to 1. A
  # linked store and a linked component above it have their own tests; this arm is the plain one --
  # a store directory the process cannot list, which is what a sibling workspace on the shared
  # per-owner sessions volume can leave behind. Nothing here reached it: taken back to a bare
  # return, the run closed on the same `summary: 0 ok, ... (of 0 ...)` at the same exit 0 as a
  # repository with no sessions, so the one thing a caller reads could not tell a refused store from
  # an empty one, and a reflection run reported a store it was never given.
  home="${BATS_TEST_TMPDIR}/unreadable-store"
  store="${home}/sessions/%2Fr"
  mkdir -p "${store}"
  make_session "${home}" 01a1m001 "the session behind the refusal" 4 9 0 0 0 0 20 \
    "$(date -u -d 'yesterday' +%Y-%m-%dT%H:%M:%S.000000Z)" >/dev/null
  make_store_unreadable "${store}"
  scratch="$(make_scratch)"
  # The mode goes back on straight after each run, before any assertion can bail out and leave the
  # runner a directory it cannot remove.
  rc="$(sweep "${scratch}/run" "${home}" --repo /r)"
  chmod 755 "${store}"
  [[ "${rc}" -eq 1 ]] || {
    echo "the unreadable store exited ${rc}, expected 1, the reported-failure status" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  # Named by the directory it refused, so the reader knows which key on the shared volume to repair.
  # The errno text is the two shapes' only difference and is not pinned here.
  grep -qE '^error: cannot read .*sessions/%2Fr: .+' "${scratch}/run/out" || {
    echo "the refusal did not name the store it could not list:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  }
  # Refused, not swept: no table, no row, and no per-session line out of the directory behind it.
  if grep -qE '== session signals ==|^01a1|^warning: 01a1' "${scratch}/run/out"; then
    echo "the run swept the store it said it could not read:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  fi
  # Counted as a line about the run, not as a failure of a directory: the population beside these
  # figures is empty, because the run never got as far as counting one.
  last="$(tail -n 1 "${scratch}/run/out")"
  [[ "${last}" == "summary: 0 ok, 0 warnings, 0 failed (of 0 session directories considered store-wide; 1 line about this run)" ]] || {
    echo "the refusal closed with '${last}', expected the store's own zeroes and the run clause" >&2
    return 1
  }
  # The pair: silent, the same store reads as an empty repository, at the status a chain tests.
  pre="${scratch}/pre-fix.py"
  prechange_sweeper "${pre}" silent-store-refusal || return 1
  local SWEEPER="${pre}"
  make_store_unreadable "${store}"
  rc2="$(sweep "${scratch}/pre" "${home}" --repo /r)"
  chmod 755 "${store}"
  [[ "${rc2}" -eq 0 ]] || {
    echo "the pre-change refusal exited ${rc2}, expected the 0 that made it indistinguishable from" \
      "an empty store" >&2
    cat "${scratch}/pre/out" "${scratch}/pre/err" >&2
    return 1
  }
  if grep -qE '^error: cannot read ' "${scratch}/pre/out"; then
    echo "the pre-change run still refused out loud, so the pair isolates nothing:" >&2
    grep -n '^error: ' "${scratch}/pre/out" >&2
    return 1
  fi
  [[ "$(tail -n 1 "${scratch}/pre/out")" == "summary: 0 ok, 0 warnings, 0 failed (of 0 session directories considered store-wide)" ]] || {
    echo "the pre-change silent refusal did not close like an empty store:" >&2
    tail -n 1 "${scratch}/pre/out" >&2
    return 1
  }
  assert_ascii "${scratch}/run/out"
}

@test "reflect_and_evolve_skill: a run from a seeded skill home says so and the print cap keeps it" {
  local base fake home_dir seed_copy tree scratch good rc last shown cap pre
  local out err preout preerr
  # The seed lays this helper into two skill homes with a cp that fires only when the target is
  # absent, so the copy a workspace booted with is the copy it keeps: it ranks the same store under
  # the rules of that boot and closes with the same confident summary: the tracked source does, and
  # nothing in the store tells the two apart. The question therefore goes to the file that is
  # actually executing. The line is also proof of its own shape: it is printed outside the
  # per-session line cap, because a broken store that floods 20 warnings is exactly the store where
  # the one line about the program must still be readable.
  base="$(cd "${BATS_TEST_TMPDIR}" && pwd -P)"
  fake="${base}/seeded-profile"
  home_dir="${fake}/.agents/skills/reflect-and-evolve/scripts"
  seed_copy="${home_dir}/reflect-and-evolve.session_signals.py"
  mkdir -p "${home_dir}"
  cp "${SWEEPER}" "${seed_copy}" || return 1
  tree="${base}/seeded-store"
  scratch="$(make_scratch)"
  good="$(make_session "${tree}" 01a1kk00 "the readable row" 5 11 0 0 0 0 8 \
    "2026-11-18T09:00:00.000000Z")"
  [[ -s "${good}/summary.json" ]] || {
    echo "the probe tree built no readable row, so the claim would be vacuous" >&2
    return 1
  }
  python3 - "${tree}" <<'RFE_SEED_FLOOD' || return 1
import json
import os
import sys

store = os.path.join(sys.argv[1], "sessions", "%2Fr")
for i in range(25):
    sess = os.path.join(store, "01a1s%03d-0000-7000-8000-000000000000" % i)
    os.makedirs(sess, exist_ok=True)
    with open(os.path.join(sess, "summary.json"), "w", encoding="utf-8") as fh:
        json.dump({"generated_title": "the seeded flood %d" % i,
                   "last_active_at": "2026-11-18T09:00:00.000000Z",
                   "num_messages": 3, "current_model_id": "agent",
                   "git_root_dir": "/r"}, fh)
    with open(os.path.join(sess, "signals.json"), "w", encoding="utf-8") as fh:
        # A document that is not an object reads as an unreadable session, so each of these costs
        # the run exactly one warning: the line kind that floods, and the cap this claim is about.
        json.dump("not a session document", fh)
RFE_SEED_FLOOD
  out="${scratch}/seeded.out"
  err="${scratch}/seeded.err"
  # shellcheck disable=SC2086  # the sweeper's own argv, spelled here
  HOME="${fake}" python3 "${seed_copy}" --home "${tree}" --repo /r --since "${WINDOW}" \
    >"${out}" 2>"${err}" || {
    echo "the seeded copy exited $?, expected 0" >&2
    cat "${out}" "${err}" >&2
    return 1
  }
  grep -qF -- "this run is a seeded copy at ${seed_copy}" "${out}" || {
    echo "a run whose own file sits in a seeded skill home printed no warning naming that file:" >&2
    grep -n '^warning: ' "${out}" >&2
    cat "${err}" >&2
    return 1
  }
  # It has to say where to go instead, or the reader has a complaint and no remedy.
  grep -qF -- 'templates/common/reflect-and-evolve.session_signals.py' "${out}" || {
    echo "the seeded-copy warning names no tracked source to run instead:" >&2
    grep -nF -- 'seeded copy' "${out}" >&2
    return 1
  }
  cap="$(sed -n 's/^MAX_PRINTED_LINES = \([0-9][0-9]*\)$/\1/p' "${SWEEPER}")"
  [[ -n "${cap}" ]] || {
    echo "the sweeper carries no printed-line cap to compare against" >&2
    return 1
  }
  grep -qxF -- "note: $((25 - cap)) more warnings folded" "${out}" || {
    echo "the 25 per-session warnings did not fold at the cap of ${cap}:" >&2
    grep -n '^note: ' "${out}" >&2
    return 1
  }
  shown="$(grep -c '^warning: ' "${out}")"
  [[ "${shown}" -eq $((cap + 1)) ]] || {
    echo "the run printed ${shown} warning lines, expected the ${cap} the cap allows plus the" \
      "warning about the run itself" >&2
    grep -n '^warning: ' "${out}" | tail -n 3 >&2
    return 1
  }
  last="$(tail -n 1 "${out}")"
  # The 25 per-session warnings are the store's and reconcile against the 26 directories it holds;
  # the one line about the run itself rides its own clause, so the store is never charged for it.
  want="summary: 1 ok, 25 warnings, 0 failed (of 26 session directories considered store-wide; 1 line about this run)"
  [[ "${last}" == "${want}" ]] || {
    echo "the closing line is '${last}', expected '${want}'" >&2
    return 1
  }
  # The pair: with the tuple of seeded homes emptied, the same copy in the same home answers
  # quietly, which is the state a stale workspace copy is in today.
  pre="${scratch}/pre-fix.py"
  prechange_sweeper "${pre}" seeded-copy || return 1
  mkdir -p "${home_dir}"
  cp "${pre}" "${home_dir}/pre-fix.py" || return 1
  preout="${scratch}/pre.out"
  preerr="${scratch}/pre.err"
  # shellcheck disable=SC2086  # the sweeper's own argv, spelled here
  HOME="${fake}" python3 "${home_dir}/pre-fix.py" --home "${tree}" --repo /r --since "${WINDOW}" \
    >"${preout}" 2>"${preerr}" || {
    echo "the pre-fix seeded run exited $?, expected 0" >&2
    cat "${preout}" "${preerr}" >&2
    return 1
  }
  if grep -qF -- 'seeded copy' "${preout}"; then
    echo "the pre-fix copy warned too, so the claim above proves nothing:" >&2
    grep -nF -- 'seeded copy' "${preout}" >&2
    return 1
  fi
  grep -qxF -- "note: $((25 - cap)) more warnings folded" "${preout}" || {
    echo "the pre-fix run never reached the flood it is the negative of:" >&2
    grep -n '^note: ' "${preout}" >&2
    return 1
  }
  assert_ascii "${out}"
  assert_ascii "${err}"
}

@test "reflect_and_evolve_skill: a seeded copy over an empty store charges the run, not the store" {
  local base fake home_dir seed_copy tree scratch out err rc last want pre preout preerr prelast
  # The store population and the lines about the run are two different things, and the closing line
  # used to divide one by the other: the seeded-copy warning went through the same counter the
  # store's skips raise, so the runbook's own command over a store holding nothing closed with
  # "0 ok, 1 warnings, 0 failed (of 0 session directories ...)" -- one outcome out of a population
  # of zero, and a reader cannot tell a stale copy from a store this program failed to read. The
  # store's three fields now hold only what its directories produced, and the run's own line rides
  # the clause at the end of the same parenthetical.
  base="$(cd "${BATS_TEST_TMPDIR}" && pwd -P)"
  fake="${base}/seeded-empty"
  home_dir="${fake}/.coder/skills/reflect-and-evolve/scripts"
  seed_copy="${home_dir}/session_signals.py"
  mkdir -p "${home_dir}"
  cp "${SWEEPER}" "${seed_copy}" || return 1
  [[ -s "${seed_copy}" ]] || {
    echo "the probe planted no seeded copy at ${seed_copy}, so the run would not be a seeded one" >&2
    return 1
  }
  tree="${base}/empty-store"
  mkdir -p "${tree}/sessions/%2Fr"
  [[ -d "${tree}/sessions/%2Fr" ]] || {
    echo "the probe built no empty store directory under ${tree}" >&2
    return 1
  }
  scratch="$(make_scratch)"
  out="${scratch}/out"
  err="${scratch}/err"
  # shellcheck disable=SC2086  # the sweeper's own argv, spelled here
  HOME="${fake}" python3 "${seed_copy}" --home "${tree}" --repo /r --since "${WINDOW}" \
    >"${out}" 2>"${err}" || {
    echo "the seeded copy over an empty store exited $?, expected 0" >&2
    cat "${out}" "${err}" >&2
    return 1
  }
  grep -qF -- "this run is a seeded copy at ${seed_copy}" "${out}" || {
    echo "the seeded run printed no warning naming its own file:" >&2
    grep -n '^warning: ' "${out}" >&2
    cat "${err}" >&2
    return 1
  }
  last="$(tail -n 1 "${out}")"
  want='summary: 0 ok, 0 warnings, 0 failed (of 0 session directories considered store-wide; 1 line about this run)'
  [[ "${last}" == "${want}" ]] || {
    echo "the closing line is '${last}', expected '${want}'" >&2
    return 1
  }
  # The store clause reads at zeros whatever the run says about itself, so the identity between the
  # three store fields and the population they name holds on this run too.
  assert_summary_reconciles "${out}"
  # The pair: with the run's own lines billed back onto the store's counters, that single line about
  # the program is charged to a store holding nothing at all.
  pre="${scratch}/pre-fix.py"
  prechange_sweeper "${pre}" run-counters-shared || return 1
  cp "${pre}" "${home_dir}/pre-fix.py" || return 1
  [[ -s "${home_dir}/pre-fix.py" ]] || {
    echo "the probe planted no pre-fix copy in the seeded home, so the pair would be vacuous" >&2
    return 1
  }
  preout="${scratch}/pre.out"
  preerr="${scratch}/pre.err"
  # shellcheck disable=SC2086  # the sweeper's own argv, spelled here
  HOME="${fake}" python3 "${home_dir}/pre-fix.py" --home "${tree}" --repo /r --since "${WINDOW}" \
    >"${preout}" 2>"${preerr}" || {
    echo "the pre-fix seeded run over an empty store exited $?, expected the same 0" >&2
    cat "${preout}" "${preerr}" >&2
    return 1
  }
  grep -qF -- "this run is a seeded copy at ${home_dir}/pre-fix.py" "${preout}" || {
    echo "the pre-fix run printed no seeded-copy warning, so the line below is not the same line:" >&2
    grep -n '^warning: ' "${preout}" >&2
    return 1
  }
  prelast="$(tail -n 1 "${preout}")"
  [[ "${prelast}" == \
    "summary: 0 ok, 1 warnings, 0 failed (of 0 session directories considered store-wide)" ]] || {
    echo "the pre-fix closing line is '${prelast}', expected the store to carry the run's own" \
      "warning out of a population of zero, so the assertion above proves nothing:" >&2
    tail -n 3 "${preout}" >&2
    return 1
  }
  assert_ascii "${out}"
  assert_ascii "${err}"
}

@test "reflect_and_evolve_skill: the seeded-copy warning covers both homes, a linked one, and stays quiet elsewhere" {
  local base fake tree scratch good out err link
  # Three arms of one matcher. The seed writes the helper into two homes, so both belong to the
  # set; a home reached through a link is the shape a mounted volume leaves, and the given path is
  # then outside the set while the resolved path is inside it, which is why the test is on both;
  # and an ordinary copy of the same bytes outside either home is the run that must stay silent,
  # because the warning is a claim about where the file lives and not about the store it read.
  base="$(cd "${BATS_TEST_TMPDIR}" && pwd -P)"
  fake="${base}/seeded-profile-2"
  tree="${base}/seeded-store-2"
  scratch="$(make_scratch)"
  good="$(make_session "${tree}" 01a1kk01 "the readable row" 5 11 0 0 0 0 8 \
    "2026-11-18T09:00:00.000000Z")"
  [[ -s "${good}/summary.json" ]] || {
    echo "the probe tree built no readable row, so the claim would be vacuous" >&2
    return 1
  }
  mkdir -p "${fake}/.coder/skills/reflect-and-evolve/scripts"
  cp "${SWEEPER}" "${fake}/.coder/skills/reflect-and-evolve/scripts/reflect-and-evolve.session_signals.py" \
    || return 1
  out="${scratch}/coder.out"
  err="${scratch}/coder.err"
  # shellcheck disable=SC2086  # the sweeper's own argv, spelled here
  HOME="${fake}" python3 "${fake}/.coder/skills/reflect-and-evolve/scripts/reflect-and-evolve.session_signals.py" \
    --home "${tree}" --repo /r --since "${WINDOW}" >"${out}" 2>"${err}" || {
    echo "the coder-home copy exited $?, expected 0" >&2
    cat "${out}" "${err}" >&2
    return 1
  }
  grep -qF -- 'this run is a seeded copy at ' "${out}" || {
    echo "a copy under ~/.coder/skills printed no seeded-copy warning:" >&2
    grep -n '^warning: ' "${out}" >&2
    return 1
  }
  # The same file reached through a link whose own path sits outside the profile home, so only the
  # resolved candidate can match.
  link="${base}/skillslink"
  ln -s "${fake}/.coder/skills" "${link}" || return 1
  [[ -L "${link}" ]] || {
    echo "the probe built no linked skills home, so the claim would be vacuous" >&2
    return 1
  }
  out="${scratch}/linked.out"
  err="${scratch}/linked.err"
  # shellcheck disable=SC2086  # the sweeper's own argv, spelled here
  HOME="${fake}" python3 "${link}/reflect-and-evolve/scripts/reflect-and-evolve.session_signals.py" \
    --home "${tree}" --repo /r --since "${WINDOW}" >"${out}" 2>"${err}" || {
    echo "the linked-home copy exited $?, expected 0" >&2
    cat "${out}" "${err}" >&2
    return 1
  }
  grep -qF -- 'this run is a seeded copy at ' "${out}" || {
    echo "a skills home reached through a link printed no seeded-copy warning, so the run trusted" \
      "the given path alone:" >&2
    grep -n '^warning: ' "${out}" >&2
    return 1
  }
  # And the silent arm: the identical bytes sitting in an ordinary directory under the same HOME.
  mkdir -p "${base}/plain-copy"
  cp "${SWEEPER}" "${base}/plain-copy/reflect-and-evolve.session_signals.py" || return 1
  out="${scratch}/plain.out"
  err="${scratch}/plain.err"
  # shellcheck disable=SC2086  # the sweeper's own argv, spelled here
  HOME="${fake}" python3 "${base}/plain-copy/reflect-and-evolve.session_signals.py" \
    --home "${tree}" --repo /r --since "${WINDOW}" >"${out}" 2>"${err}" || {
    echo "the copy outside both homes exited $?, expected 0" >&2
    cat "${out}" "${err}" >&2
    return 1
  }
  if grep -qF -- 'seeded copy' "${out}" "${err}"; then
    echo "a copy that sits in no seeded home claimed to be one:" >&2
    grep -nF -- 'seeded copy' "${out}" "${err}" >&2
    return 1
  fi
  grep -qE '^01a1kk01 ' "${out}" || {
    echo "the silent run swept nothing, so its silence proves nothing:" >&2
    cat "${out}" "${err}" >&2
    return 1
  }
  assert_ascii "${out}"
  assert_ascii "${err}"
}
