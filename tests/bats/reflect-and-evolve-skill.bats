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
# that lands inside a workspace, and the coder_script block that hands this family
# its own seed body, the note that names the store directory every run read, the fan-out note's
# lane being the same bytes as that session's --json model, the sid column unable to open with one
# of the report's own prefixes, the spawn verb matched on the uncut tool name, a dangling
# signals.json link named as the link it is, and the store-directory comment claiming only the
# refusal its lstat actually makes.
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
#         sweeper, the .grok/ link, the reflect seed body that lays the two helpers down, the two
#         main.tf twins that render it, the fixture session tree under tests/bats/fixtures/, and
#         the docs page;
#         runs the two ranking commands the checklist's triage bullet documents, lifted out of
#         the page and repointed at the fixture rows under BATS_TEST_TMPDIR, so no test reads a
#         fixed /tmp path or a real store;
#         writes only per-test scratch under BATS_TEST_TMPDIR, into which setup copies the
#         fixture tree with its links resolved so every sweep reads a store-shaped directory
#         rather than Bazel's symlinked runfiles. Never touches a real ~/.grok
#         session store, and never runs the sweeper without --home pointing at one of these.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
SKILL=""
SKILL_LINK=""
CHECKLIST=""
SWEEPER=""
SEED=""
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
  # The reflection family's own seed body is what lays the two helpers down under the skill's
  # home, which is the path the body's References section sends a reader to. Both main.tf twins
  # render it through coder_script.reflect_and_evolve.
  SEED="${REPO_ROOT}/templates/common/reflect-seed.sh.tftpl"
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
# 90-day default and empty the table as the fixture's fixed dates age out.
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
  [[ "${last}" == "summary: 6 ok, 1 warnings, 0 failed" ]] || {
    echo "the closing line is '${last}', expected 'summary: 6 ok, 1 warnings, 0 failed'" >&2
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
if "summary: 6 ok, 1 warnings, 0 failed" not in err_text:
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
  grep -qF -- 'note: showing 3 of 6 sessions; raise --limit for the rest' \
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
  [[ "${last}" == "summary: 3 ok, 1 warnings, 0 failed" ]] || {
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
  [[ "$(tail -n 1 "${scratch}/empty/out")" == "summary: 0 ok, 0 warnings, 0 failed" ]] || {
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
  # The shipped set is the three templates/common/ payloads the stack seed renders: the body,
  # its checklist page, and its sweeper. Runfiles hand these over as symlinks into the source
  # tree, so the file test reads the bytes that actually ship, and the count is checked or an
  # empty set would satisfy the loop.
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
  # while the body still reads fine.
  local home
  for home in \
    '.coder/skills/reflect-and-evolve/references/checklist.md' \
    '.coder/skills/reflect-and-evolve/scripts/session_signals.py'; do
    grep -qF -- "\$HOME/${home}" "${SEED}" || {
      echo "reflect-seed.sh.tftpl never lays down \$HOME/${home}" >&2
      return 1
    }
  done
}

@test "reflect_and_evolve_skill: both main.tf twins render the family's own seed body" {
  # The three payloads this suite guards travel through coder_script.reflect_and_evolve, a body
  # of their own because coder_agent.startup_script and every coder_script.script is one execve
  # with one argument ceiling, and this family is the widest set in the stack. A twin that lost
  # the block, the body name, or one map key leaves that payload unseeded on every workspace made
  # from it while the body itself still reads fine.
  [[ -f "${SEED}" ]] || {
    echo "missing ${SEED}: nothing lays the runbook, its checklist or its sweeper down" >&2
    return 1
  }
  local twin block pair key uses
  for twin in "${REPO_ROOT}/templates/workspace" "${REPO_ROOT}/templates/devcontainer"; do
    block="$(main_block "${twin}/main.tf" coder_script reflect_and_evolve)"
    [[ -n "${block}" ]] || {
      echo "${twin}/main.tf has no coder_script reflect_and_evolve block" >&2
      return 1
    }
    grep -qE 'display_name[[:space:]]+=[[:space:]]+"Seed the reflection runbook"' <<<"${block}" || {
      echo "${twin}/main.tf does not name the block 'Seed the reflection runbook'" >&2
      return 1
    }
    grep -qE 'script[[:space:]]+=[[:space:]]+templatefile\("\$\{path\.module\}/reflect-seed\.sh\.tftpl"' \
      <<<"${block}" || {
      echo "${twin}/main.tf renders no reflect-seed.sh.tftpl as its script" >&2
      cat <<<"${block}" >&2
      return 1
    }
    # Each key has to arrive chomped and bound to the payload its own name says it does: a key
    # that lost its chomp lands a trailing newline inside the here-doc, and a key aimed at the
    # wrong file seeds the checklist where the sweeper belongs.
    for pair in \
      'boot_log_lib=boot-log.lib.sh' \
      'reflect_and_evolve_skill=reflect-and-evolve.SKILL.md' \
      'reflect_and_evolve_checklist=reflect-and-evolve.checklist.md' \
      'reflect_and_evolve_session_signals=reflect-and-evolve.session_signals.py'; do
      grep -qE "^[[:space:]]*${pair%%=*}[[:space:]]+=" <<<"${block}" || {
        echo "${twin}/main.tf never passes ${pair%%=*} to the block" >&2
        return 1
      }
      grep -qF -- 'chomp(file("${path.module}/'"${pair#*=}"'"))' <<<"${block}" || {
        echo "${twin}/main.tf does not chomp ${pair#*=} into the block as ${pair%%=*}" >&2
        return 1
      }
    done
    # One block, and one feed of each of the three family keys: a second copy is two bodies
    # competing to write one seeded file.
    [[ "$(grep -cF -- 'coder_script" "reflect_and_evolve"' "${twin}/main.tf")" -eq 1 ]] || {
      echo "${twin}/main.tf declares coder_script reflect_and_evolve other than once" >&2
      return 1
    }
    for key in reflect_and_evolve_skill reflect_and_evolve_checklist \
      reflect_and_evolve_session_signals; do
      [[ "$(grep -cF -- "${key}" "${twin}/main.tf")" -eq 1 ]] || {
        echo "${twin}/main.tf mentions ${key} outside the block, so the seed drifted back into" \
          "another resource" >&2
        return 1
      }
    done
  done
  # The two sides of the seam have to agree on the key names: a key main.tf feeds and the body
  # ignores, or one the body reads that nobody passes, is a hole where a payload used to land.
  for key in boot_log_lib reflect_and_evolve_skill reflect_and_evolve_checklist \
    reflect_and_evolve_session_signals; do
    uses="$(grep -oF -- '${'"${key}"'}' "${SEED}" | wc -l | tr -d ' ')"
    [[ "${uses}" == "1" ]] || {
      echo "reflect-seed.sh.tftpl interpolates \${${key}} ${uses} times, expected exactly once" >&2
      return 1
    }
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
  # files per session and nothing else. A session tree is cheap to build, so the probe builds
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
if under != ["signals.json", "summary.json"]:
    raise SystemExit("the sweep opened %r under the store, expected the two sanctioned files"
                     % (under,))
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
  [[ "${rc}" -eq 0 ]] || {
    echo "an unreadable signals.json exited ${rc}, expected 0" >&2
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
  [[ "${last}" == "summary: 1 ok, 0 warnings, 1 failed" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 0 warnings, 1 failed'" >&2
    return 1
  }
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
  [[ "${last}" == "summary: 1 ok, 1 warnings, 0 failed" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 1 warnings, 0 failed'" >&2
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
  [[ "${last}" == "summary: 6 ok, 1 warnings, 0 failed" ]] || {
    echo "the closing line is '${last}', expected 'summary: 6 ok, 1 warnings, 0 failed'" >&2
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
  [[ "${rc}" -eq 0 ]] || {
    echo "a FIFO signals.json exited ${rc} (124 is a hang timeout), expected the 0 of a run that" \
      "carried on" >&2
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
  [[ "${last}" == "summary: 1 ok, 0 warnings, 2 failed" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 0 warnings, 2 failed'" >&2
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
  [[ "${rc}" -eq 0 ]] || {
    echo "a symlinked signals.json exited ${rc}, expected the 0 of a run that carried on" >&2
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
  [[ "${last}" == "summary: 1 ok, 0 warnings, 1 failed" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 0 warnings, 1 failed'" >&2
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
  [[ "${last}" == "summary: 1 ok, 1 warnings, 0 failed" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 1 warnings, 0 failed'" >&2
    return 1
  }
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
  [[ "${rc}" -eq 0 ]] || {
    echo "an oversized signals.json exited ${rc}, expected the 0 of a run that carried on" >&2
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
  [[ "${last}" == "summary: 1 ok, 0 warnings, 1 failed" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 0 warnings, 1 failed'" >&2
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
  [[ "${last}" == "summary: 6 ok, 1 warnings, 0 failed" ]] || {
    echo "the closing line is '${last}', expected 'summary: 6 ok, 1 warnings, 0 failed'" >&2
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
  [[ "${last}" == "summary: 1 ok, 25 warnings, 0 failed" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 25 warnings, 0 failed'" >&2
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

# 01a1s002 holds the spawn tool twice and has to report one, because the field counts distinct
# names in a set that as_toolset already de-duplicates. 01a1s003 is the decoy: four names holding
# "subagent", no spawn, so it did not fan out.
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
  local note='note: fan-out: 3 of 5 sessions spawned a subagent;'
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
  [[ "${last}" == "summary: 5 ok, 0 warnings, 0 failed" ]] || {
    echo "the closing line is '${last}', expected 'summary: 5 ok, 0 warnings, 0 failed'" >&2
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
  grep -qxF -- 'note: fan-out: 0 of 2 sessions spawned a subagent' "${scratch}/run/out" || {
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
  [[ "${last}" == "summary: 2 ok, 0 warnings, 0 failed" ]] || {
    echo "the closing line is '${last}', expected 'summary: 2 ok, 0 warnings, 0 failed'" >&2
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
  notes="$(grep -c '^note: fan-out' "${scratch}/run/err")"
  [[ "${notes}" -eq 1 ]] || {
    echo "the hostile store produced ${notes} fan-out note lines, expected the one:" >&2
    grep -n '^note:' "${scratch}/run/err" >&2
    return 1
  }
  if grep -qE '^(note: forged|\[31m)' "${scratch}/run/out" "${scratch}/run/err"; then
    echo "a stored control character opened a new line on either stream:" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  fi
  # Still counted as the spawn it is, with the lane folded to what is safe to print.
  grep -qF -- '"subagents": 2' "${scratch}/run/out" || {
    echo "the hostile tool names were not counted as two distinct spawns:" >&2
    cat "${scratch}/run/out" >&2
    return 1
  }
  grep -qxF -- 'note: fan-out: 1 of 1 sessions spawned a subagent; lanes: agent -swarm fast x1' \
    "${scratch}/run/err" || {
    echo "the note does not carry the screened lane:" >&2
    grep -n '^note:' "${scratch}/run/err" >&2
    return 1
  }
  last="$(tail -n 1 "${scratch}/run/err")"
  [[ "${last}" == "summary: 1 ok, 0 warnings, 0 failed" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 0 warnings, 0 failed'" >&2
    return 1
  }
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
  local want='note: fan-out: 9 of 9 sessions spawned a subagent; lanes: lane-h x2, lane-a x1,'
  want="${want} lane-b x1, lane-c x1, lane-d x1; 3 more lanes folded"
  grep -qxF -- "${want}" "${scratch}/run/out" || {
    echo "the lane mix is not the five busiest plus a fold count:" >&2
    grep -n '^note: ' "${scratch}/run/out" >&2
    return 1
  }
  [[ "$(grep -c '^note: fan-out' "${scratch}/run/out")" -eq 1 ]] || {
    echo "the fold printed more than one note line:" >&2
    grep -n '^note:' "${scratch}/run/out" >&2
    return 1
  }
  if grep -qE 'lane-[efg] x' "${scratch}/run/out"; then
    echo "a folded lane still appeared on the mix:" >&2
    grep -n '^note: ' "${scratch}/run/out" >&2
    return 1
  fi
  last="$(tail -n 1 "${scratch}/run/out")"
  [[ "${last}" == "summary: 9 ok, 0 warnings, 0 failed" ]] || {
    echo "the closing line is '${last}', expected 'summary: 9 ok, 0 warnings, 0 failed'" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: the fan-out note closes a run that matched no rows" {
  local scratch rc last prev home zero='note: fan-out: 0 of 0 sessions spawned a subagent'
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
  [[ "${last}" == "summary: 0 ok, 0 warnings, 0 failed" ]] || {
    echo "the closing line is '${last}', expected 'summary: 0 ok, 0 warnings, 0 failed'" >&2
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
  [[ "${last}" == "summary: 0 ok, 0 warnings, 0 failed" ]] || {
    echo "the aged-out closing line is '${last}', expected 'summary: 0 ok, 0 warnings, 0 failed'" >&2
    return 1
  }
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
  want='note: fan-out: 1 of 1 sessions spawned a subagent; lanes: agent-swarm x1'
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
  [[ "${rc}" -eq 0 ]] || {
    echo "a symlinked store directory exited ${rc}, expected 0" >&2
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
  grep -qxF -- 'note: fan-out: 0 of 0 sessions spawned a subagent' "${scratch}/run/out" || {
    echo "the fan-out note counted rows the run never owned:" >&2
    grep -n '^note: ' "${scratch}/run/out" >&2
    return 1
  }
  last="$(tail -n 1 "${scratch}/run/out")"
  want='summary: 0 ok, 0 warnings, 1 failed'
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
  # "summary: 0 ok, 0 warnings, 0 failed" and exits 0: it reads as done and reseeds nothing at all.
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
  [[ "${rc}" -eq 0 ]] || {
    echo "a directory named signals.json exited ${rc}, expected 0" >&2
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
  [[ "${last}" == "summary: 1 ok, 0 warnings, 1 failed" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 0 warnings, 1 failed'" >&2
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
  [[ "${last}" == "summary: 1 ok, 0 warnings, 0 failed" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 0 warnings, 0 failed'" >&2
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
  want='note: fan-out: 1 of 1 sessions spawned a subagent; lanes: lane\xe9-x x1'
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
  [[ "${rc}" -eq 0 ]] || {
    echo "the forged-prefix run exited ${rc}, expected 0" >&2
    cat "${scratch}/run/out" "${scratch}/run/err" >&2
    return 1
  }
  # The summary is the authority, so the counts are taken off the stream and compared to it.
  last="$(tail -n 1 "${scratch}/run/out")"
  if [[ "${last}" =~ ^summary:\ ([0-9]+)\ ok,\ ([0-9]+)\ warnings,\ ([0-9]+)\ failed$ ]]; then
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
  whitelist="${whitelist}|(showing [0-9]+ of )|(fan-out: )|([0-9]+ more (warnings|errors) folded))"
  if grep -vE -- "${whitelist}" "${scratch}/run/out" | grep -q '^note:'; then
    echo "a note: line the program does not write reached the stream:" >&2
    grep -vE -- "${whitelist}" "${scratch}/run/out" | grep '^note:' >&2
    return 1
  fi
  # The three forged sessions still print, each in its own eight-character column with its title
  # where the pinned layout puts it, so the guard folded the prefix rather than the row.
  local pair word title
  for pair in "error|the forged error row" "warning|the forged warning row" \
    "note|the forged note row"; do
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
  assert_ascii "${scratch}/run/out"
  assert_ascii "${scratch}/run/err"
}

@test "reflect_and_evolve_skill: a namespaced spawn tool past the name cap is still counted" {
  local tree scratch rc want
  # The spawn test is a substring match on purpose, because the tool is reached under a namespace
  # as often as bare. It ran against the name already cut to TOOL_MAX for print, so a name long
  # enough to lose its tail to that cut stopped holding the verb: a session whose whole fan-out
  # was mcp__<long_server>__spawn_subagent reported "subagents": 0 and dropped out of the note.
  # The print cut is a print bound and stays; the count reads the name as the store wrote it.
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
  want='note: fan-out: 1 of 1 sessions spawned a subagent; lanes: agent-swarm x1'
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
  [[ "${rc}" -eq 0 ]] || {
    echo "the dangling-link run exited ${rc}, expected the 0 of a run that carried on" >&2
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
  [[ "${last}" == "summary: 1 ok, 1 warnings, 1 failed" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 1 warnings, 1 failed'" >&2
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
  # The comment over the store-directory lstat used to say the guard stops a sibling handing this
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
    if text.strip() == "store_entry = os.lstat(store)":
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
