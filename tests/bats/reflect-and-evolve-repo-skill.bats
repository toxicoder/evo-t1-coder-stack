#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## reflect-and-evolve-repo-skill.bats - the repo-tier reflection runbook stays whole,
# linked, distinct from its sibling, and runnable.
#
# The repo ships a second reflection procedure beside the one that improves the agent
# system: templates/common/reflect-and-evolve-repo.SKILL.md is the canonical body for
# improving the repository itself, .grok/skills/reflect-and-evolve-repo/SKILL.md is the
# tracked symlink that makes it a repo-tier skill the CLI discovers,
# templates/common/reflect-and-evolve-repo.checklist.md is the evidence-and-quality page the
# body hands the reader (seeded at
# ~/.coder/skills/reflect-and-evolve-repo/references/checklist.md), and
# docs/grok-build-and-agents.md is the roster entry that
# tells a person the command exists. Its sweeper is the sibling's, shared and never forked.
#
# Each of those fails in a way nothing else notices. A truncated paste loses a Core Workflow
# step and the skill still loads; a copied-instead-of-linked body drifts from the seed while
# both read fine; a frontmatter key the CLI does not document is parsed, loaded, and dropped,
# so the skill silently stops being user-invocable; a body that pasted the operator's generic
# draft back keeps the instruction to maintain a CHANGELOG.md this repo does not keep, and the
# sentence still reads fine; a body that forked the sweeper would put a second, unaudited
# reader onto a store holding gigabytes of transcripts, three files of which are off-limits;
# and one non-ASCII byte or carriage return in a shipped page breaks whatever consumes it
# without breaking anything a person sees. This suite is the completeness gate for that set:
# the body against the contract's pinned frontmatter, H1, ten ordered and non-empty headings,
# verbatim spans, and exactly seven ordered categories; the link's target; the checklist page
# and its run-report skeleton; the sweeper command the body itself prints, run off a session
# tree built at runtime, against the defaults the page and the program both state; the step-5
# Fleet saturation bullet, probed phrase by phrase so a deleted clause or a hand-typed figure
# reopens its own gap; the step-5 checker-provenance bullet, probed the same way so a deleted
# clause or a page that points the run at the booted plan_check.py reopens its own gap; and the
# docs citation. The sweep's own claims run off a session
# tree built at runtime, against the defaults the page and the program both state, and the same
# sweep run off a tree carrying a planted spawn-bearing trace, where it must state the per-call
# counts as unmeasured and read nothing but its two files, the same sweep rolling the children it
# opened up by the type each of their own summaries names them as - in a store holding a mix of
# them and in one holding none - while putting no stored name on either stream; the closing counts
# adding back up to the store population that same line names, a planted linked session directory
# counted inside it and a planted plain file left outside it; and the docs
# citation.
#
# There is no fixture and there must not be: the cases that run the sweeper each build their own
# session tree under BATS_TEST_TMPDIR, because a store written to be provably unopened is not
# something to commit into the repo.
#
# Usage: bazelisk test //tests:bats_reflect_and_evolve_repo_skill_test   (from any cwd)
# Syntax: a .bats file is not bash source, so plain bash -n exits 2 on every suite in
#         tests/bats, this one and the sibling alike. The two checks that do parse it are
#         the lint runner over this file (shellcheck -x, exit 0), and the same file with its
#         @test headers turned into function headers:
#         sed -E 's/^@test "[^"]*" \{/f_n() {/' <file> | bash -n -
# Safety: reads templates/common/reflect-and-evolve-repo.SKILL.md and its checklist page, the
#         .grok/ link, the sibling body it must stay distinct from, the one sweeper both share, and
#         the docs page; writes only per-test scratch under BATS_TEST_TMPDIR. Never touches a
#         real ~/.grok session store: run_sweeper refuses a --home outside that scratch.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
SKILL=""
SKILL_LINK=""
CHECKLIST=""
SIBLING=""
SWEEPER=""
DOC_PAGE=""

# The docs page, spelled as its repo-relative path, which is how the body and the seed both
# cite it.
DOC_PATH="docs/grok-build-and-agents.md"

# The two pages the body's References section has to name, spelled the way the contract pins
# them (under the skill's own home, where the seed lays them), and the tracked source each one
# ships from under templates/common/. The sweeper belongs to the sibling skill: both skills
# read it and neither owns a copy, so its tracked source sits under the sibling's own name.
CHECKLIST_REF='~/.agents/skills/reflect-and-evolve-repo/references/checklist.md'
SWEEPER_REF='~/.agents/skills/reflect-and-evolve/scripts/session_signals.py'
CHECKLIST_PATH="templates/common/reflect-and-evolve-repo.checklist.md"
SWEEPER_PATH="templates/common/reflect-and-evolve.session_signals.py"
# The stack seed is what lays both helpers down under the skill's home: the
# reflection runbook rides reflect-seed.sh.tftpl, its sweeper payload rides
# reflect-sweeper-seed.sh.tftpl, and the repo-tier pages stayed in
# stack-skills.sh.tftpl, so this suite reads the body that actually carries its payloads.
SEED_PATH="templates/common/stack-skills.sh.tftpl"

# The ten headings the contract pins, in the order the runbook runs them. A heading that is
# renamed or moved silently shortens the procedure, so the claim is the ordered list.
HEADINGS=(
  "## When to Use"
  "## Core Workflow"
  "### 1. Gather Evidence from the Repo and Sessions"
  "### 2. Analyze for High-Leverage Project Improvements"
  "### 3. Plan Changes"
  "### 4. Implement in the Repository"
  "### 5. Validate and Summarize"
  "## Principles"
  "## Common Targets"
  "## References"
)

# The negation line the contract pins for the changelog rule: this repo keeps no first-party
# changelog, so the record is the commit message and the pull request body. Spelled once so
# the claims that read it agree on the bytes.
# shellcheck disable=SC2016  # the backticks are literal text the contract pins
CHANGELOG_NEGATION='first-party `CHANGELOG.md`'

# The spans the contract requires verbatim. Each is a substring the gate greps for, so a
# reworded seam is a red test rather than a seam that quietly stopped naming its command.
VERBATIM=(
  'bazelisk test //:test-fast'
  'bazelisk test //:lint --test_tag_filters=manual'
  'templates/common/'
  "${CHECKLIST_REF}"
  "${SWEEPER_REF}"
  "${CHANGELOG_NEGATION}"
)

# Step 2's seven categories, in the pinned order, with the row pattern each must match. The
# patterns are lower-case and tolerate the spacing around a slash, because a table cell is
# prose; the claim that bites is the order and the one-row-each count.
CATEGORY_NAMES=(
  "Code quality / patterns"
  "Missing automation"
  "Documentation gaps"
  "Convention drift"
  "Testing / reliability"
  "Developer experience"
  "Architectural"
)
CATEGORY_RES=(
  'code quality[ ]*/[ ]*patterns'
  'missing automation'
  'documentation gap'
  'convention drift'
  'testing[ ]*/[ ]*reliability'
  'developer experience'
  'architectural'
)

# The five level-2 sections the checklist page pins, in the order the evidence page runs
# them: gather, read, judge, refuse, report. A renamed or dropped section silently retires
# one of those five moves while the page still reads as a checklist.
CHECKLIST_SECTIONS=(
  "## Evidence checklist"
  "## Signal reading"
  "## Change quality bar"
  "## What not to do"
  "## Run report"
)

# The pinned headings that must carry prose rather than stand empty: a heading over nothing
# is a step nobody runs. The five numbered steps are the five middle HEADINGS entries.
BODY_SECTIONS=(
  "## When to Use"
  "## Principles"
  "## Common Targets"
)

# The sweeper's own documented defaults, which the checklist page and the program's --help
# have to agree on: the page is what a reflection reads before it types the command, and a
# page that drifted from the program sends the reader to the wrong session store.
# shellcheck disable=SC2016,SC2088  # literal page text: $GROK_HOME and ~/.grok are what the reader types
SWEEPER_DEFAULTS_PAGE=(
  '$GROK_HOME'
  '~/.grok'
  'the cwd'
  '--limit` 20'
  '--since` 90'
)
# shellcheck disable=SC2016  # the help text is matched literally, dollar sign included
SWEEPER_DEFAULTS_HELP=(
  'default \$GROK_HOME, else ~/\.grok'
  'rows to print, default 20'
  'days of history to keep, default 90'
)

# The probe session's date is fixed, so the sweep pins its own window instead of trusting the
# 90-day default: a run years from now would drop the row and go red for a reason that is not
# a defect.
WINDOW=3650
PROBE_SID=01a1feed

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root"
  SKILL="${REPO_ROOT}/templates/common/reflect-and-evolve-repo.SKILL.md"
  SKILL_LINK="${REPO_ROOT}/.grok/skills/reflect-and-evolve-repo/SKILL.md"
  CHECKLIST="${REPO_ROOT}/${CHECKLIST_PATH}"
  SIBLING="${REPO_ROOT}/templates/common/reflect-and-evolve.SKILL.md"
  SWEEPER="${REPO_ROOT}/${SWEEPER_PATH}"
  SEED="${REPO_ROOT}/${SEED_PATH}"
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
# the next level-2 heading. The reference claim runs against this slice so a matching path
# elsewhere in the file cannot satisfy it.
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
# satisfy, so a store that produced an outcome no directory held -- a warning billed to a population
# that never counted the entry -- is caught whatever the store looks like. A claim about an unclipped
# run: --limit cuts `ok` down to the printed slice, so a caller that passes --limit pins its own
# numbers instead of calling this.
assert_summary_reconciles() {
  local file="${1}" line counts ok warnings failed population
  line="$(tail -n 1 "${file}")"
  counts="$(sed -n \
    's/^summary: \([0-9][0-9]*\) ok, \([0-9][0-9]*\) warnings, \([0-9][0-9]*\) failed (of \([0-9][0-9]*\) session directories considered store-wide.*$/\1 \2 \3 \4/p' \
    "${file}")"
  [[ -n "${counts}" ]] || {
    echo "the closing line of ${file} is not the summary this helper reads: '${line}'" >&2
    return 1
  }
  read -r ok warnings failed population <<<"${counts}"
  ((ok + warnings + failed == population)) || {
    echo "'${line}' does not reconcile: ${ok} ok + ${warnings} warnings + ${failed} failed is" \
      "$((ok + warnings + failed)), not the ${population} session directories it names" >&2
    return 1
  }
}

# make_session <dir> <sid8> <title> <turns> <tools> <toolfail> <errors> <regen> <compaction>
# <usage|-> <last_active> - write one readable session directory under <dir>, the two files
# per session the sweeper opens and nothing else. A usage of - omits the key entirely.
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

# run_sweeper <dir> <home> <program> [flag...] - run the sweeper <program> with the flags the
# body itself hands the reader, its two streams captured under <dir>, and print its exit
# status. The window and the repo are pinned on every call so no run can fall back to the
# 90-day default and empty the table as the probe's fixed date ages out. The home is refused
# unless this test built it: a suite that sweeps a session store only ever sweeps one it wrote
# itself.
run_sweeper() {
  local dir="${1}" home="${2}" program="${3}" rc=0
  shift 3
  if [[ "${home}" != "${BATS_TEST_TMPDIR}"/* ]]; then
    echo "run_sweeper refuses --home ${home}: it is not under ${BATS_TEST_TMPDIR}" >&2
    return 1
  fi
  mkdir -p "${dir}"
  python3 "${program}" "$@" --home "${home}" --repo /r --since "${WINDOW}" \
    >"${dir}/out" 2>"${dir}/err" || rc="${?}"
  printf '%s' "${rc}"
}

# body_sweeper_command <file> - print the backtick-delimited command the body hands the reader
# for the session sweep: the literal line a reflection types. Empty when the body shows no
# runnable form, which is what makes the sweep claim test the reader's command rather than a
# path this suite picked for itself.
body_sweeper_command() {
  # shellcheck disable=SC2016  # the backticks delimit the command span in the markdown body
  grep -oE '`python3 [^`]*session_signals[^`]*`' "${1}" | head -n 1 | tr -d '`'
}

# category_line <file> <lowercase-regex> - print the line number of the first markdown table
# row whose text matches <lowercase-regex>, nothing when no row does. Restricting the match
# to a row is what makes the claim "the table carries the category" rather than "the word
# appears somewhere".
category_line() {
  awk -v re="${2}" '
    { line = tolower($0) }
    /^[ ]*\|/ && line ~ re { print NR; exit }
  ' "${1}"
}

@test "reflect_and_evolve_repo_skill: the canonical body and the repo-tier link are one file" {
  # Silent failure: a second copy of the body loads fine, reads fine, and drifts from the
  # seed the day either one is edited.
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
    */templates/common/reflect-and-evolve-repo.SKILL.md) ;;
    *)
      echo "${SKILL_LINK} resolves to ${target}, not to the templates/common/reflect-and-evolve-repo.SKILL.md body" >&2
      return 1
      ;;
  esac
  cmp -s "${SKILL_LINK}" "${SKILL}" || {
    echo "${SKILL_LINK} does not carry the bytes of ${SKILL}" >&2
    return 1
  }
}

@test "reflect_and_evolve_repo_skill: frontmatter parses, names the skill, and sells it well enough to fire" {
  # Silent failure: an undocumented key loads and is ignored, and a thin description simply
  # never fires, so the skill exists and nobody can reach it.
  python3 -c 'import yaml' >/dev/null 2>&1 || skip "PyYAML is not installed"
  python3 - "${SKILL}" <<'RFE_REPO_FRONTMATTER_CHECK'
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
if doc.get("name") != "reflect-and-evolve-repo":
    raise SystemExit(
        "%s: name must be reflect-and-evolve-repo, got %r" % (path, doc.get("name"))
    )

# Discovery keys off the folder name, but the description is what the model matches on; a
# short one never fires, and the three words a person actually types have to be in it.
description = doc.get("description") or ""
if len(description) <= 200:
    raise SystemExit(
        "%s: description is %d characters, too short to fire" % (path, len(description))
    )
for phrase in ("reflect", "sessions", "codebase"):
    if phrase not in description.lower():
        raise SystemExit("%s: description does not carry %r" % (path, phrase))

# The operator's own two keys sit under metadata beside author and short-description: at the
# top level the CLI would read and drop them. Presence is not the claim; a reference-type or
# a retired lifecycle is a different thing to load, and it still parses.
metadata = doc.get("metadata")
if not isinstance(metadata, dict):
    raise SystemExit("%s: metadata must be a mapping, got %r" % (path, type(metadata).__name__))
for key, want in (("type", "workflow"), ("lifecycle", "active")):
    if metadata.get(key) != want:
        raise SystemExit(
            "%s: metadata.%r is %r, expected %r" % (path, key, metadata.get(key), want)
        )

# The two keys that switch the skill off without breaking the file: user-invocable false hides
# it from a person, and disable-model-invocation true stops the model ever firing it. Both
# load, both read fine, and neither shows up anywhere else in the gate.
if "user-invocable" in doc and not doc["user-invocable"]:
    raise SystemExit(
        "%s: user-invocable is %r, so nobody can call the skill by name" % (path, doc["user-invocable"])
    )
if "disable-model-invocation" in doc and doc["disable-model-invocation"]:
    raise SystemExit(
        "%s: disable-model-invocation is %r, so the model never fires the skill"
        % (path, doc["disable-model-invocation"])
    )
RFE_REPO_FRONTMATTER_CHECK
}

@test "reflect_and_evolve_repo_skill: the body opens as the contract pins it and runs its sections in order" {
  # Silent failure: a body that lost step 4 or renamed a section still loads and still reads
  # like a runbook, so the only thing that says the procedure is short is this claim.
  local head h1 line seen=0 last=0 heading body
  head="$(body_head "${SKILL}")"
  [[ "${head}" == "<!-- managed-by: evo-t1-coder-stack -->" ]] || {
    echo "the first line after the frontmatter is '${head}', not the stack marker" >&2
    return 1
  }
  h1="$(after_marker "${SKILL}")"
  [[ "${h1}" == "# Reflect and Evolve (Repo) - Continuous Improvement of the Current Codebase" ]] || {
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
  # A heading that survived with nothing under it is a step that was cut and a section that
  # was pasted as a placeholder, so each pinned section is also held to carrying content. The
  # five numbered steps are the middle five HEADINGS entries; References is held to the same
  # bar by the reference claim, and Core Workflow by the five steps that sit inside it.
  for heading in "${BODY_SECTIONS[@]}" "${HEADINGS[@]:2:5}"; do
    if [[ "${heading}" == '### '* ]]; then
      body="$(subsection "${SKILL}" "${heading}")"
    else
      body="$(section "${SKILL}" "${heading}")"
    fi
    grep -q '[^[:space:]]' <<<"${body}" || {
      echo "'${heading}' has no content under it" >&2
      return 1
    }
  done
}

# tracked_source_for <home-path> -- print the tracked templates/common/ payload the seed lays
# at that skill-home path, or fail when the path is no page the seed ships. The body names its
# helper pages by the home they land in, because that is what a reader opens, and by the
# templates/common/ payload they ship from, because that is what a person edits; both spellings
# have to resolve to a tracked file, and the source is what the gate proves exists.
tracked_source_for() {
  case "${1}" in
    templates/common/reflect-and-evolve-repo.checklist.md)
      printf '%s\n' "${REPO_ROOT}/templates/common/reflect-and-evolve-repo.checklist.md" ;;
    templates/common/reflect-and-evolve.session_signals.py)
      printf '%s\n' "${REPO_ROOT}/templates/common/reflect-and-evolve.session_signals.py" ;;
    *reflect-and-evolve-repo/references/checklist.md)
      printf '%s\n' "${REPO_ROOT}/templates/common/reflect-and-evolve-repo.checklist.md" ;;
    *reflect-and-evolve/references/checklist.md)
      printf '%s\n' "${REPO_ROOT}/templates/common/reflect-and-evolve.checklist.md" ;;
    */scripts/session_signals.py)
      printf '%s\n' "${REPO_ROOT}/templates/common/reflect-and-evolve.session_signals.py" ;;
    *)
      return 1 ;;
  esac
}

@test "reflect_and_evolve_repo_skill: the body names its reference pages and both exist" {
  # Silent failure: prose that points at a page nobody shipped reads perfectly, and the
  # reader finds out by opening a path that is not there. The paths are extracted from the
  # slice rather than substring-grepped, because a pinned span is also a substring of a
  # renamed target: References aimed at checklist.md.bak satisfies a grep and sends the reader
  # nowhere.
  local block page paths rel src extracted=0
  block="$(section "${SKILL}" "## References")"
  [[ -n "${block}" ]] || {
    echo "no '## References' section in ${SKILL}" >&2
    return 1
  }
  # shellcheck disable=SC2016  # the backticks delimit the path spans in the markdown slice
  paths="$(grep -oE '`[^`]+`' <<<"${block}" | tr -d '`' | grep -E '\.(md|py)$' || true)"
  while IFS= read -r rel; do
    [[ -n "${rel}" ]] || continue
    ((extracted += 1))
    src="$(tracked_source_for "${rel}")" || {
      echo "the References section names ${rel}, which is no page the seed ships:" >&2
      printf '%s\n' "${block}" >&2
      return 1
    }
    [[ -f "${src}" ]] || {
      echo "the References section points at ${rel}, whose tracked source ${src} is not on disk:" >&2
      printf '%s\n' "${block}" >&2
      return 1
    }
  done <<<"${paths}"
  [[ ${extracted} -ge 2 ]] || {
    echo "the References section carries ${extracted} backtick-delimited paths, expected two" >&2
    printf '%s\n' "${block}" >&2
    return 1
  }
  for page in "${CHECKLIST_PATH}" "${SWEEPER_PATH}"; do
    grep -qxF -- "${page}" <<<"${paths}" || {
      echo "the References section never names ${page} as a path of its own:" >&2
      printf '%s\n' "${block}" >&2
      return 1
    }
  done
}

@test "reflect_and_evolve_repo_skill: the body carries this repo's seams and none of the un-adapted draft" {
  # Silent failure: the two things that make this body a repo run rather than a generic
  # paste are two sentences, and a reworded one reads just as well while sending a reader
  # somewhere that does not exist here.
  local span changelog offenders
  for span in "${VERBATIM[@]}"; do
    grep -qF -- "${span}" "${SKILL}" || {
      echo "the body never carries the pinned span: ${span}" >&2
      return 1
    }
  done
  # The operator's draft closed step 4 by telling the reader to document changes in a
  # CHANGELOG.md this repo does not keep. The contract pins the adaptation, so the draft
  # sentence coming back is a regression and not a style choice.
  if grep -qiE 'document significant changes in relevant[ ]+changelog' "${SKILL}"; then
    echo "the un-adapted draft instruction to document changes in a CHANGELOG is back:" >&2
    grep -niE 'document significant changes in relevant[ ]+changelog' "${SKILL}" >&2
    return 1
  fi
  # The pinned negation is the one changelog line the contract wants. Every other line that
  # names a changelog may mention one a target repo keeps; none may instruct the reader to
  # maintain one, which is an imperative verb plus the word with no negation near it.
  grep -qF -- "${CHANGELOG_NEGATION}" "${SKILL}" || {
    echo "the body no longer says this repo keeps no first-party changelog" >&2
    return 1
  }
  changelog="$(grep -in 'changelog' "${SKILL}" |
    grep -vF -- "${CHANGELOG_NEGATION}" || true)"
  offenders="$(printf '%s\n' "${changelog}" |
    grep -iE '(^|[^[:alnum:]_])(document|update|maintain|append|add|write|edit|create|record)([^[:alnum:]_]|$)' |
    grep -viwE 'no|not|never|none|neither|without' || true)"
  [[ -z "${offenders}" ]] || {
    echo "leftover instruction to maintain a changelog: ${offenders}" >&2
    return 1
  }
}

@test "reflect_and_evolve_repo_skill: every file the skill ships is pure ASCII with no carriage return" {
  # Silent failure: one curly quote or CRLF in a shipped page is invisible in the editor and
  # breaks whatever later consumes the bytes, so the count is checked too or an empty tree
  # would satisfy the loop.
  local file checked=0
  # The shipped set is the two templates/common/ payloads the stack seed renders
  # for this skill: the body and its checklist page. Runfiles hand them over as symlinks
  # into the source tree, so the file test reads the bytes that actually ship.
  for file in "${SKILL}" "${CHECKLIST}"; do
    [[ -f "${file}" ]] || continue
    assert_ascii "${file}" || return 1
    ((checked += 1))
  done
  [[ ${checked} -eq 2 ]] || {
    echo "only ${checked} of the 2 files this skill ships (body, checklist) are present under templates/common/" >&2
    return 1
  }
  # And the checklist has to reach the home the body names, not just exist beside the body:
  # a payload that stopped being seeded leaves the reader's path missing.
  grep -qF -- '$HOME/.coder/skills/reflect-and-evolve-repo/references/checklist.md' "${SEED}" || {
    echo "stack-skills.sh.tftpl never lays down the checklist under the skill's own home" >&2
    return 1
  }
}

@test "reflect_and_evolve_repo_skill: the checklist page carries its five pinned sections" {
  # Silent failure: a page whose sections were cut, renamed, or left as headings over nothing
  # still loads, and the reader meets the hole mid-reflection instead of before the proposal.
  local section_name line last=0 seen=0 count empties h1s h1line placeholders report
  [[ -s "${CHECKLIST}" ]] || {
    echo "missing or empty ${CHECKLIST}" >&2
    return 1
  }
  for section_name in "${CHECKLIST_SECTIONS[@]}"; do
    line="$(heading_line "${CHECKLIST}" "${section_name}")"
    [[ -n "${line}" ]] || {
      echo "no heading line for '${section_name}' in ${CHECKLIST}" >&2
      return 1
    }
    ((line > last)) || {
      echo "'${section_name}' sits out of order (line ${line} after ${last})" >&2
      return 1
    }
    last="${line}"
    ((seen += 1))
  done
  [[ ${seen} -eq ${#CHECKLIST_SECTIONS[@]} ]] || {
    echo "matched ${seen} of ${#CHECKLIST_SECTIONS[@]} pinned sections" >&2
    return 1
  }
  # Nothing else may pose as a section: a sixth or a duplicated level-2 heading is a section
  # the contract never pinned, and a rename that left the old one behind reads fine.
  count="$(awk '/^```/ { fence = !fence } !fence && /^## / { n++ } END { print n + 0 }' "${CHECKLIST}")"
  [[ "${count}" -eq ${#CHECKLIST_SECTIONS[@]} ]] || {
    echo "the checklist carries ${count} '## ' sections, expected the five it pins:" >&2
    awk '/^```/ { fence = !fence } !fence && /^## / { printf "  line %d: %s\n", NR, $0 }' \
      "${CHECKLIST}" >&2
    return 1
  }
  # One title above the sections: two H1s is a page assembled from two drafts, and a title
  # after the first section is a page whose head was pasted in at the wrong end.
  h1s="$(awk '/^```/ { fence = !fence } !fence && /^# / { n++ } END { print n + 0 }' "${CHECKLIST}")"
  [[ "${h1s}" -eq 1 ]] || {
    echo "${CHECKLIST} carries ${h1s} level-1 headings, expected one title above the five sections" >&2
    return 1
  }
  h1line="$(awk '/^```/ { fence = !fence } !fence && /^# / { print NR; exit }' "${CHECKLIST}")"
  line="$(heading_line "${CHECKLIST}" "${CHECKLIST_SECTIONS[0]}")"
  [[ -n "${h1line}" && ${h1line} -lt ${line} ]] || {
    echo "the checklist's title (line ${h1line:-none}) does not precede its first section (line ${line})" >&2
    return 1
  }
  # A heading with nothing between it and the next heading is a stub, not a section.
  empties="$(awk '
    /^```/ { fence = !fence }
    fence { next }
    /^#/ { if (head != "" && blank) print head; head = $0; blank = 1; next }
    NF { blank = 0 }
    END { if (head != "" && blank) print head }
  ' "${CHECKLIST}")"
  [[ -z "${empties}" ]] || {
    echo "a heading in ${CHECKLIST} has nothing under it: ${empties}" >&2
    return 1
  }
  # The page is the evidence page, so it has to hand over the sweeper as a command the reader
  # can paste and a report the body's step 5 can copy, not merely name them.
  grep -qF -- "${SWEEPER_PATH}" "${CHECKLIST}" || {
    echo "the checklist never names ${SWEEPER_PATH}" >&2
    return 1
  }
  grep -qE 'python3[ ]+[^ ]*session_signals\.py' "${CHECKLIST}" || {
    echo "the checklist never shows the sweeper being run with python3:" >&2
    grep -n 'session_signals' "${CHECKLIST}" >&2
    return 1
  }
  # The two report claims run against the '## Run report' slice alone. The page carries
  # <path>-style placeholders elsewhere, so a count taken over the whole file stays green with
  # the skeleton itself gutted, which is exactly how a report section becomes a paragraph.
  report="$(section "${CHECKLIST}" "## Run report")"
  placeholders="$(grep -c '<[A-Za-z][^<>]*>' <<<"${report}" || true)"
  [[ ${placeholders} -ge 3 ]] || {
    echo "the '## Run report' slice carries ${placeholders} placeholder lines, too few to be a skeleton" >&2
    printf '%s\n' "${report}" >&2
    return 1
  }
  grep -qiE 'skeleton' <<<"${report}" || {
    echo "the '## Run report' slice names no skeleton for the body's step 5 to copy:" >&2
    printf '%s\n' "${report}" >&2
    return 1
  }
}

@test "reflect_and_evolve_repo_skill: the body's category table carries every pinned category in order" {
  # Silent failure: step 2 ranks findings against this table, so a dropped or reordered row
  # silently retires one whole class of improvement and the run still reports a full sweep.
  local i name re line seen=0 last=0 alt="" row_count
  for i in "${!CATEGORY_NAMES[@]}"; do
    name="${CATEGORY_NAMES[i]}"
    re="${CATEGORY_RES[i]}"
    line="$(category_line "${SKILL}" "${re}")"
    [[ -n "${line}" ]] || {
      echo "no table row in ${SKILL} carries the category '${name}'" >&2
      return 1
    }
    ((line > last)) || {
      echo "the category '${name}' sits out of order (row line ${line} after ${last})" >&2
      return 1
    }
    last="${line}"
    ((seen += 1))
  done
  [[ ${seen} -eq ${#CATEGORY_NAMES[@]} ]] || {
    echo "matched ${seen} of ${#CATEGORY_NAMES[@]} pinned categories" >&2
    return 1
  }
  # Presence and order are not the size of the table. category_line answers with the first
  # match, so a class pasted twice, or an eighth one added on a later edit, keeps every first
  # match ascending while the table no longer holds the seven the contract pins.
  for re in "${CATEGORY_RES[@]}"; do
    alt="${alt:+${alt}|}${re}"
  done
  row_count="$(grep -cEi "^[ ]*[|].*(${alt})" "${SKILL}" || true)"
  [[ "${row_count}" -eq ${#CATEGORY_NAMES[@]} ]] || {
    echo "the category table carries ${row_count} rows, expected exactly ${#CATEGORY_NAMES[@]}:" >&2
    grep -niE "^[ ]*[|].*(${alt})" "${SKILL}" >&2
    return 1
  }
}

@test "reflect_and_evolve_repo_skill: the new body is a distinct skill and not a copy of the sibling" {
  # Silent failure: a rename of the sibling body passes every structural claim above, keeps
  # pointing a repo reflection at the agent setup, and forks or loses the one sweeper.
  [[ -f "${SIBLING}" ]] || {
    echo "missing ${SIBLING}: nothing to be distinct from" >&2
    return 1
  }
  if cmp -s "${SKILL}" "${SIBLING}"; then
    echo "${SKILL} is a byte-for-byte copy of the sibling body" >&2
    return 1
  fi
  if grep -qF -- '# Reflect and Evolve - Continuous Self-Improvement of the Agent System' "${SKILL}"; then
    echo "the new body still carries the sibling's H1, so it is a rename and not a second skill" >&2
    return 1
  fi
  # The pair has to point at each other: the new skill sends an agent-setup ask to the
  # sibling. The leading class excludes a path segment, so skills/reflect-and-evolve/...
  # cannot satisfy it, and the trailing class excludes the new skill's own longer name.
  grep -qE '(^|[^[:alnum:]_/])/reflect-and-evolve($|[^-])' "${SKILL}" || {
    echo "the new body never hands the agent-setup case to /reflect-and-evolve" >&2
    return 1
  }
  # And the sweeper stays shared: neither new page may name one under the new skill's own
  # directory, both must name the sibling's, and no fork may exist on disk.
  local page
  for page in "${SKILL}" "${CHECKLIST}"; do
    [[ -f "${page}" ]] || continue
    if grep -qE 'reflect-and-evolve-repo/[^ ]*session_signals\.py' "${page}"; then
      echo "a forked sweeper is named at $(grep -nE 'reflect-and-evolve-repo/[^ ]*session_signals\.py' "${page}" | head -n 1)" >&2
      return 1
    fi
    grep -qF -- "${SWEEPER_REF}" "${page}" || {
      echo "${page} never names the shared sweeper ${SWEEPER_REF}" >&2
      return 1
    }
  done
  # No fork may exist on disk either: the shared sweeper ships once, under the sibling's own
  # name, and a second payload beside this one would be a second unaudited reader of the store.
  if [[ -e "${REPO_ROOT}/templates/common/reflect-and-evolve-repo.session_signals.py" ]]; then
    echo "the sweeper was forked into templates/common/reflect-and-evolve-repo.session_signals.py: it is shared, never copied" >&2
    return 1
  fi
}

@test "reflect_and_evolve_repo_skill: the body hands the reader a sweeper that actually runs" {
  # Silent failure: the body tells a reader to run one program to get into a store holding
  # gigabytes of transcripts. If that command no longer names a program that starts, or the
  # program stops printing rows, the reflection degrades into reading a transcript by hand,
  # and nothing in the skill itself says so. The command is read out of the body rather than
  # chosen here: this suite can prove the line the reader types works, and a path chosen here
  # would prove only that some program exists.
  local tree session rc out err last invocation program word program_rel
  local -a argv=() flags=()
  [[ -f "${SKILL}" ]] || {
    echo "missing ${SKILL}: there is no body to hand a reader anything" >&2
    return 1
  }
  invocation="$(body_sweeper_command "${SKILL}")"
  [[ -n "${invocation}" ]] || {
    echo "the body shows no backtick-delimited python3 ... session_signals command to run:" >&2
    grep -n 'session_signals' "${SKILL}" >&2
    return 1
  }
  read -r -a argv <<<"${invocation}"
  [[ "${argv[0]:-}" == "python3" ]] || {
    echo "the command the body hands the reader starts with '${argv[0]:-}', not python3: ${invocation}" >&2
    return 1
  }
  program_rel=""
  for word in "${argv[@]:1}"; do
    if [[ -z "${program_rel}" && "${word}" == *session_signals.py ]]; then
      program_rel="${word}"
      continue
    fi
    flags+=("${word}")
  done
  [[ -n "${program_rel}" ]] || {
    echo "the command the body hands the reader names no session_signals.py program: ${invocation}" >&2
    return 1
  }
  [[ "${program_rel}" == "${SWEEPER_PATH}" ]] || {
    echo "the body points the reader at ${program_rel}, not the shared sweeper ${SWEEPER_PATH}" >&2
    return 1
  }
  program="${REPO_ROOT}/${program_rel}"
  [[ -f "${program}" ]] || {
    echo "the command the body hands the reader runs ${program}, which is not on disk" >&2
    return 1
  }
  tree="${BATS_TEST_TMPDIR}/store"
  session="$(make_session "${tree}" "${PROBE_SID}" "tighten the compose profiles" 6 14 1 0 1 0 22 \
    2026-11-19T09:00:00.000000Z)"
  # The probe has to exist, or the empty table below would be a pass.
  [[ -s "${session}/summary.json" && -s "${session}/signals.json" ]] || {
    echo "the probe tree built no session files under ${session}, so the sweep would be vacuous" >&2
    return 1
  }
  out="${BATS_TEST_TMPDIR}/run/out"
  err="${BATS_TEST_TMPDIR}/run/err"
  rc="$(run_sweeper "${BATS_TEST_TMPDIR}/run" "${tree}" "${program}" "${flags[@]}")" || {
    echo "run_sweeper refused to sweep ${tree}" >&2
    return 1
  }
  [[ "${rc}" -eq 0 ]] || {
    echo "the sweeper exited ${rc} on the probe tree" >&2
    cat "${err}" >&2
    return 1
  }
  [[ "$(sed -n '1p' "${out}")" == "== session signals ==" ]] || {
    echo "the first line is '$(sed -n '1p' "${out}")', not '== session signals =='" >&2
    cat "${out}" >&2
    return 1
  }
  grep -q "^${PROBE_SID} " "${out}" || {
    echo "the sweep printed no row for the probe session ${PROBE_SID}:" >&2
    cat "${out}" "${err}" >&2
    return 1
  }
  last="$(tail -n 1 "${out}")"
  [[ "${last}" == "summary: 1 ok, 0 warnings, 0 failed (of 1 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 0 warnings, 0 failed (of 1 session directories considered store-wide)'" >&2
    cat "${out}" >&2
    return 1
  }
}

@test "reflect_and_evolve_repo_skill: the sweeper's counts reconcile against the population it states" {
  local tree moved link broken rc last want
  # The reflection judges a store by this one line, and the line divides its three counts by the
  # population in its own parenthetical. A linked session directory is the entry that used to fall
  # outside it -- warned about, never counted -- so the sweep reported an outcome no directory held
  # and a reader could not add the halves back together. Run on the same program the body hands the
  # reader, whose path the test above pins.
  tree="${BATS_TEST_TMPDIR}/reconcile"
  local row
  row="$(make_session "${tree}" "${PROBE_SID}" "tighten the compose profiles" 6 14 1 0 1 0 22 \
    2026-11-19T09:00:00.000000Z)"
  [[ -s "${row}/summary.json" && -s "${row}/signals.json" ]] || {
    echo "the probe tree built no readable session under ${row}, so the sweep would be vacuous" >&2
    return 1
  }
  moved="$(make_session "${BATS_TEST_TMPDIR}/reconcile-behind" 01a1fe01 "the linked probe" 4 9 0 0 \
    0 0 18 2026-11-19T09:00:00.000000Z)"
  [[ -s "${moved}/signals.json" ]] || {
    echo "the probe built no session behind the link, so the link half of the store is missing" >&2
    return 1
  }
  link="${tree}/sessions/%2Fr/01a1fe01-0000-7000-8000-000000000000"
  ln -s "${moved}" "${link}"
  [[ -L "${link}" ]] || {
    echo "the probe built no symlinked session directory, so the link is not a link" >&2
    return 1
  }
  broken="$(make_session "${tree}" 01a1fe02 "the unparsable probe" 4 9 0 0 0 0 17 \
    2026-11-19T09:00:00.000000Z)"
  printf '"not a session document"\n' >"${broken}/signals.json"
  [[ -s "${broken}/signals.json" ]] || {
    echo "the probe planted no unparsable signals.json under ${broken}" >&2
    return 1
  }
  # And one entry that produces no line at all, which stays outside the population it would otherwise
  # be divided by: a plain file where a session directory belongs is neither a row nor a warning.
  local stray="${tree}/sessions/%2Fr/not-a-session-directory"
  printf 'stray\n' >"${stray}"
  [[ -f "${stray}" && ! -d "${stray}" ]] || {
    echo "the probe planted no plain file where a session directory belongs under ${stray}" >&2
    return 1
  }
  rc="$(run_sweeper "${BATS_TEST_TMPDIR}/run" "${tree}" "${SWEEPER}")" || {
    echo "run_sweeper refused to sweep ${tree}" >&2
    return 1
  }
  [[ "${rc}" -eq 0 ]] || {
    echo "the sweeper exited ${rc} on the four-entry store, expected 0 -- a link and an unparsable" \
      "document are skips, not failures" >&2
    cat "${BATS_TEST_TMPDIR}/run/out" "${BATS_TEST_TMPDIR}/run/err" >&2
    return 1
  }
  grep -qF -- 'warning: 01a1fe01 is a symlink, skipped' "${BATS_TEST_TMPDIR}/run/out" || {
    echo "the linked session directory printed no warning naming it:" >&2
    grep -n '^warning: ' "${BATS_TEST_TMPDIR}/run/out" >&2
    return 1
  }
  last="$(tail -n 1 "${BATS_TEST_TMPDIR}/run/out")"
  want='summary: 1 ok, 2 warnings, 0 failed (of 3 session directories considered store-wide)'
  [[ "${last}" == "${want}" ]] || {
    echo "the closing line is '${last}', expected '${want}'" >&2
    cat "${BATS_TEST_TMPDIR}/run/out" >&2
    return 1
  }
  assert_summary_reconciles "${BATS_TEST_TMPDIR}/run/out"
  assert_ascii "${BATS_TEST_TMPDIR}/run/out"
  assert_ascii "${BATS_TEST_TMPDIR}/run/err"
}

@test "reflect_and_evolve_repo_skill: the docs page lists the skill in the repo-scoped runbook" {
  # Silent failure: an undiscoverable skill is a file nobody runs, and the roster reads fine
  # whether or not it names the command.
  [[ -f "${DOC_PAGE}" ]] || {
    echo "missing ${DOC_PAGE}: the roster never tells a person the command exists" >&2
    return 1
  }
  local block
  block="$(subsection "${DOC_PAGE}" "### The repo-scoped runbook")"
  [[ -n "${block}" ]] || {
    echo "${DOC_PATH} has no '### The repo-scoped runbook' subsection" >&2
    return 1
  }
  # The command, not merely a path that contains the same letters: the leading class rules
  # out a path segment, so only a real /reflect-and-evolve-repo mention satisfies this.
  grep -qE '(^|[^[:alnum:]_/])/reflect-and-evolve-repo($|[^-])' <<<"${block}" || {
    echo "the repo-scoped runbook subsection never names /reflect-and-evolve-repo" >&2
    return 1
  }
  # The canonical-path claim, anchored the same way: the discovery sentence names the
  # .grok/skills/reflect-and-evolve-repo/SKILL.md link, and only the canonical sentence names
  # the templates/common/ body, so an unanchored grep is satisfied by the discovery line alone
  # and the subsection could drop "canonical at" without going red.
  grep -qE '(^|[^[:alnum:]_./])templates/common/reflect-and-evolve-repo\.SKILL\.md' <<<"${block}" || {
    echo "the subsection does not say the canonical body is templates/common/reflect-and-evolve-repo.SKILL.md" >&2
    return 1
  }
}

@test "reflect_and_evolve_repo_skill: the checklist page and the sweeper agree on the defaults" {
  # Silent failure: the page is what a reflection reads before it types the command. A page
  # whose --home default drifted sends every reader at the wrong profile home, and neither
  # the prose nor the program's own --help complains about the other half being wrong.
  local block defaults help re
  block="$(section "${CHECKLIST}" "## Evidence checklist")"
  [[ -n "${block}" ]] || {
    echo "no '## Evidence checklist' section in ${CHECKLIST}" >&2
    return 1
  }
  defaults="$(grep -m1 'Defaults:' <<<"${block}" || true)"
  [[ -n "${defaults}" ]] || {
    echo "the Evidence checklist states no Defaults: line for the sweeper" >&2
    return 1
  }
  for re in "${SWEEPER_DEFAULTS_PAGE[@]}"; do
    grep -qF -- "${re}" <<<"${defaults}" || {
      echo "the page's Defaults line never states ${re}: ${defaults}" >&2
      return 1
    }
  done
  # The same facts as the program states them, so the page is checked against the sweeper and
  # not against this suite's memory of it. COLUMNS is set so argparse cannot wrap a help line
  # across two and hide the number from the match.
  [[ -f "${SWEEPER}" ]] || {
    echo "missing ${SWEEPER}: there is no program left to agree with the page" >&2
    return 1
  }
  help="${BATS_TEST_TMPDIR}/help.txt"
  COLUMNS=200 python3 "${SWEEPER}" --help >"${help}" 2>&1 || {
    echo "the sweeper --help exited $?" >&2
    return 1
  }
  for re in "${SWEEPER_DEFAULTS_HELP[@]}"; do
    grep -qE -- "${re}" "${help}" || {
      echo "the sweeper --help does not state ${re}:" >&2
      cat "${help}" >&2
      return 1
    }
  done
  # And the help strings still feed their own arguments: a constant that stopped binding is a
  # documented default that lies, on both sides of the seam at once.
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
}

# The saturation claim in the repo reflection's run report. A repo run that never says what
# fraction of its fan-out ceiling it used reads as a healthy run, which is how a fleet that
# dispatched two children where the profile admitted far more stays invisible to whoever reads
# the report next. These two claims read the requirement off the step that defines the report
# shape rather than trusting that the sentence exists somewhere on the page.

# saturation_bullet <file> - print the Fleet saturation bullet of the step-5 summary list,
# sliced from the list it belongs to. Scoped on purpose: the same words in the inventory step
# would answer nothing, and the claim is only load-bearing inside the report shape.
saturation_bullet() {
  subsection "${1}" "### 5. Validate and Summarize" | awk '
    /^  - Fleet saturation/ { on = 1 }
    on && /^  - / && !/Fleet saturation/ { exit }
    on { print }'
}

# saturation_gaps <file> - print one line per sub-claim the bullet fails to answer, and nothing
# when it answers all of them. Every needle is a phrase the bullet has to carry verbatim: the
# requirement is only real if it names each figure, the one note it is quoted from, and the
# omission that leaves the report incomplete. The last eight needles cover the three store shapes
# the sweeper actually hands back, each measured against a real run before it was written: a
# store holding more aliases than the note names prints a collapsed tail rather than a full mix,
# so the bullet has to say that tail IS the mix; the note resolves its own denominator off the
# profile, so the bullet has to pin which ceiling the peak is priced against, how it is
# attributed and cross-checked, and keep the narrower per-box figure the same CLI prints for a
# session-pinned writer set out of that denominator; and a store with nothing readable in it, or
# a --store the sweeper refused, prints no `note: fan-out children:` line at all - the bare
# `note: fan-out:` line closes even such a run - so the bullet has to say what to mark unmeasured
# and what to quote in its place rather than leave an agent to invent a number or quietly drop the
# line. No needle is a digit: the seed points at the sweeper's note and at
# scripts/subagent-check.sh's CLI for every figure, so a needle quoting a number would pin a
# figure this suite cannot derive.
#
# The sweeper prints two fan-out notes and neither line's figures belong to the other, so every
# needle here carries its own note's whole prefix and each clause sits with the note that prints
# it. The bare closing note, `note: fan-out: <n> of <m> sessions read spawned a subagent`
# (fanout_note), prints on every run including the zero one, where it keeps that count clause alone
# and prints no `lanes:` tail; with fan-out in the store it adds an optional
# `; lanes: <alias> x<count>` tail and an optional `; <k> more lanes folded` tail. The dispatch-width
# note, `note: fan-out children:` (fan_out_note), prints only when the store holds fan-out evidence
# at all, and it is the one this bullet transcribes: `<n> of <total> sessions called
# spawn_subagent`, the child mix as `<alias>=<count>` busiest first with its optional
# `+<k> more (<m> sessions)` fold, and `peak <p> of <slots> slots`, beside the optional
# `; sweep widened with <w> worktree child session[s]` tail. The mix spelling is what tells the two
# notes apart in a needle: `<alias>=<count>` is the width note's, where the bare line writes
# `<alias> x<count>`. The two prefixes share only the leading `note: fan-out` - the colon sits
# before the space in one and after the word `children` in the other - so neither is a substring of
# the other, and a needle that stopped at the shared head would match both notes and answer
# nothing. One needle guards the seam between them: the bullet has to say the bare line carries no
# mix and no peak and is no source for this line, so a report that quotes the share and calls it
# saturation fails here.
saturation_gaps() {
  local bullet pair needle why before after digits flat
  bullet="$(saturation_bullet "${1}")"
  if [[ -z "${bullet}" ]]; then
    echo "no '  - Fleet saturation' bullet inside the step-5 summary list"
    return 0
  fi
  # The bullet is markdown prose that wraps mid-phrase, so every needle is matched against the
  # bullet refilled onto one line: a claim checked line by line would pass only while the seed
  # happened to break its lines where this suite expects them.
  flat="$(tr -s '[:space:]' ' ' <<<"${bullet}")"
  before="$(grep -n 'Fleet saturation, on its own line' <<<"${bullet}" | head -1 | cut -d: -f1)"
  after="$(awk '/^  - The changes made/ { print NR; exit }' \
    <<<"$(subsection "${1}" "### 5. Validate and Summarize")")"
  if [[ -z "${before}" || -z "${after}" || "${before}" -ge "${after}" ]]; then
    echo "the bullet does not sit inside the summary list above The changes made: bullet=${before:-none} changes=${after:-none}"
  fi
  for pair in \
    'note: fan-out children:|the dispatch-width note it quotes, and quotes from nothing else' \
    'sessions called spawn_subagent|the dispatch count over the sessions the sweep judged' \
    '<alias>=<count>|the child lane mix, busiest first, in the width note spelling' \
    'peak <p> of <slots> slots|the widest instant carried with its denominator' \
    'carries no mix and no peak, so it is no source for this line|the closing share note named and held out of the figures this line transcribes' \
    'incomplete report|the rule that a summary without the figures is not a report' \
    'no denominator beside it|the bare child count that cannot say how much of the fleet ran' \
    'Type no width, box count, or stream count|the refusal of a figure typed in by hand' \
    'admissible finding|the under-fanned repo run admitted as a finding the report has to carry' \
    'as that note prints it|the rule that each figure is transcribed as the note prints it' \
    '+N more (M sessions)|the collapsed tail a store richer than the note alias cap prints' \
    'never name or invent an alias|the alias a truncated note never printed' \
    'figure that same note prints, and nothing else|the one ceiling the peak is priced against' \
    '//scripts:subagent-check|the CLI the ceiling is cross-checked against' \
    'note: slot ceiling = <n>, read off <key>|the ceiling line quoted off the slot-ceiling CLI' \
    'the fallback disclosure the sweeper prints|the shipped-default denominator told on itself' \
    'keep it out of the peak|the narrower per-box width held out of the peak denominator' \
    'in place of that note|what to quote when the dispatch-width note never printed' \
    'mark saturation unmeasured|the absent-note run answered unmeasured instead of guessed'; do
    needle="${pair%%|*}"
    why="${pair##*|}"
    grep -qF -- "${needle}" <<<"${flat}" || echo "missing ${why}: ${needle}"
  done
  # A literal count of slots, boxes, streams, children, or waves in the bullet is a figure no
  # command printed: the note and the CLI answer those, so the seed carries placeholders only.
  digits="$(grep -oE '[0-9]+[[:space:]]+(slots?|boxes?|streams?|children|waves?)|(slots?|boxes?|streams?|children|waves?)[[:space:]]+[0-9]+' <<<"${flat}" | tr '\n' ' ' || true)"
  [[ -z "${digits}" ]] || echo "a figure typed into the saturation requirement instead of quoted: ${digits}"
}

@test "reflect_and_evolve_repo_skill: the repo run report quotes its fleet saturation" {
  # Silent failure this claim exists for: a repo reflection finishes, reports success, and never
  # says how much of its fan-out ceiling it used, so an under-fanned run reads as a healthy one
  # and the next one is planned from a report that hides it. The sweeper already prints the
  # figures on its `note: fan-out children:` line beside the ranked table - the bare
  # `note: fan-out:` line that closes every run states only the share - so the body's job is to
  # make the run carry the width note's figures.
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

# strip_phrase <file> <phrase> - delete every occurrence of <phrase> from <file>, matching it
# across the markdown line wraps the prose carries it in, so a probe lifts a phrase out of the
# seed rather than out of one line of it. A line-based cut here would leave a wrapped phrase in
# place and report a gap this suite cannot tell apart from a deleted one.
strip_phrase() {
  python3 - "${1}" "${2}" <<'PY'
import re
import sys

path, phrase = sys.argv[1], sys.argv[2]
pattern = re.compile(r"\s+".join(re.escape(word) for word in phrase.split()))
with open(path, encoding="utf-8") as handle:
    text = handle.read()
with open(path, "w", encoding="utf-8") as handle:
    handle.write(pattern.sub(" ", text))
PY
}

@test "reflect_and_evolve_repo_skill: each saturation clause the sweeper can be answered by is load-bearing" {
  # The perturbation probe: each phrase is lifted out of its own line rather than the line being
  # deleted, because the seed carries several figures on one wrapped line and a whole-line cut
  # would reopen two gaps at once. Removing one phrase has to reopen exactly its own gap and no
  # other, and the untouched seed has to answer every one of them. The typed-figure case is the
  # same probe pointed the other way: a hand-typed count has to reopen only the no-hand-figure
  # rule, which is what keeps that rule a rule rather than prose.
  local copy gaps
  for needle in \
    'note: fan-out children:' \
    'sessions called spawn_subagent' \
    '<alias>=<count>' \
    'peak <p> of <slots> slots' \
    'carries no mix and no peak, so it is no source for this line' \
    'incomplete report' \
    'no denominator beside it' \
    'Type no width, box count, or stream count' \
    'admissible finding' \
    'as that note prints it' \
    '+N more (M sessions)' \
    'never name or invent an alias' \
    'figure that same note prints, and nothing else' \
    '//scripts:subagent-check' \
    'note: slot ceiling = <n>, read off <key>' \
    'the fallback disclosure the sweeper prints' \
    'keep it out of the peak' \
    'in place of that note' \
    'mark saturation unmeasured'; do
    copy="${BATS_TEST_TMPDIR}/repo-skill-$(tr -dc a-z0-9 </dev/urandom | head -c 6).md"
    cp "${SKILL}" "${copy}"
    strip_phrase "${copy}" "${needle}"
    if tr -s '[:space:]' ' ' <"${copy}" | grep -qF -- "${needle}"; then
      echo "the probe did not remove '${needle}'" >&2
      return 1
    fi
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
  copy="${BATS_TEST_TMPDIR}/repo-skill-typed-width.md"
  awk '/^  - Fleet saturation/ {
         print
         print "    The run filled 15 slots across 3 boxes and held 5 streams at once."
         next
       }
       { print }' "${SKILL}" >"${copy}"
  gaps="$(saturation_gaps "${copy}")"
  printf '%s\n' "${gaps}" | grep -qF -- 'typed into the saturation requirement' || {
    echo "typing a slot, box, and stream count into the bullet left that rule green; gaps: ${gaps:-none}" >&2
    return 1
  }
  [[ "$(wc -l <<<"${gaps}")" == "1" ]] || {
    echo "the injected figures reopened more than the typed-figure gap: ${gaps}" >&2
    return 1
  }
  [[ -z "$(saturation_gaps "${SKILL}")" ]] || {
    echo "the seed as written does not answer every saturation sub-claim" >&2
    return 1
  }
}

# checker_bullet <file> - the step-5 bullet that names which copy of the plan checker answered,
# from its '  - Which checker answered' header to the next bullet of the summary list. Same
# extraction shape as saturation_bullet: the claim lives in that one bullet, so matching prose
# sitting anywhere else on the page must not satisfy it.
checker_bullet() {
  subsection "${1}" "### 5. Validate and Summarize" | awk '
    /^  - Which checker answered/ { on = 1 }
    on && /^  - / && !/Which checker answered/ { exit }
    on { print }'
}

# checker_provenance_gaps <file> - print one line per sub-claim the checker bullet fails to
# answer, and nothing when it answers all of them. A repo reflection decides its wave widths out
# of plan_check.py, and the copy under the CLI skill home enforces only the rules that existed
# when that workspace booted, so a report that quotes a verdict without naming the file that
# printed it can certify rules the copy it drove never enforced. Every needle is a phrase the
# bullet has to carry verbatim and each sits apart from the others, so strip_phrase can lift one
# out at a time. The counter-literal is the booted checker's own path: naming it as the copy to
# drive is the failure this bullet exists to refuse, so the page has to carry the tree path and
# must never carry that one anywhere inside step 5.
checker_provenance_gaps() {
  local bullet sec pair needle why before after flat
  sec="$(subsection "${1}" "### 5. Validate and Summarize")"
  bullet="$(checker_bullet "${1}")"
  if [[ -z "${bullet}" ]]; then
    echo "no '  - Which checker answered' bullet inside the step-5 summary list"
    return 0
  fi
  # Wrapped markdown prose again, so every needle is matched against the bullet refilled onto one
  # line: checked line by line it would pass only while the seed happened to break its lines
  # where this suite expects them.
  flat="$(tr -s '[:space:]' ' ' <<<"${bullet}")"
  before="$(grep -n '^  - Which checker answered' <<<"${sec}" | head -1 | cut -d: -f1)"
  after="$(awk '/^  - The changes made/ { print NR; exit }' <<<"${sec}")"
  if [[ -z "${before}" || -z "${after}" || "${before}" -ge "${after}" ]]; then
    echo "the bullet does not sit inside the summary list above The changes made: bullet=${before:-none} changes=${after:-none}"
  fi
  for pair in \
    'note: checker <path> (<n> lines)|the provenance line the report has to quote' \
    'whenever a wave width came from|the run the requirement fires on' \
    'A copy under|the copy whose verdict cannot answer for the tree' \
    '~/.agents/skills/|the booted copy named as the suspect' \
    'enforces only the|the reason that copy is the suspect' \
    'drive the tree|the instruction to run the copy this repository ships' \
    'templates/common/ez-micro-plan.plan_check.py|the tree copy named by path' \
    'certifies a gate it never ran|the refusal of a report that names no checker'; do
    needle="${pair%%|*}"
    why="${pair##*|}"
    grep -qF -- "${needle}" <<<"${flat}" || echo "missing ${why}: ${needle}"
  done
  if grep -qF -- '~/.agents/skills/ez-micro-plan/scripts/plan_check.py' <<<"${sec}"; then
    echo "names the booted checker as the one to drive: ~/.agents/skills/ez-micro-plan/scripts/plan_check.py"
  fi
}

@test "reflect_and_evolve_repo_skill: the repo run report names the checker that answered" {
  # Silent failure this claim exists for: a repo fleet run takes its wave widths from
  # plan_check.py, reports the gate green, and never says which copy printed that verdict -- and
  # the copy under the CLI skill home is whatever this workspace booted with. The page already
  # carries the bullet; this is the only thing that keeps a truncated paste or a rewrite that
  # drops the path from reading as a finished runbook.
  local gaps copies
  copies="$(grep -c '^  - Which checker answered' "${SKILL}")"
  [[ "${copies}" == "1" ]] || {
    echo "the checker-provenance requirement is not exactly one bullet of the report: ${copies} copies" >&2
    return 1
  }
  gaps="$(checker_provenance_gaps "${SKILL}")"
  [[ -z "${gaps}" ]] || {
    printf '%s\n' "${gaps}" >&2
    echo "the checker bullet does not answer every sub-claim above" >&2
    return 1
  }
}

@test "reflect_and_evolve_repo_skill: dropping a provenance clause or naming the booted checker reopens that gap" {
  # The perturbation probe plus the counter-literal. Each phrase is lifted out of its own line
  # rather than the line being deleted, because the bullet carries several claims on one wrapped
  # line and a whole-line cut would reopen more than one gap at once; removing one phrase has to
  # reopen exactly its own gap and no other. The booted checker is then pointed at two ways --
  # rewritten over the tree path, and added beside it -- because a page that regresses to naming
  # only ~/.agents/skills/ez-micro-plan/scripts/plan_check.py is the failure this bullet exists to
  # refuse, and an untouched seed has to answer every sub-claim.
  local copy gaps needle
  for needle in \
    'note: checker <path> (<n> lines)' \
    'whenever a wave width came from' \
    'A copy under' \
    '~/.agents/skills/' \
    'enforces only the' \
    'drive the tree' \
    'templates/common/ez-micro-plan.plan_check.py' \
    'certifies a gate it never ran'; do
    copy="${BATS_TEST_TMPDIR}/repo-skill-$(tr -dc a-z0-9 </dev/urandom | head -c 6).md"
    cp "${SKILL}" "${copy}"
    strip_phrase "${copy}" "${needle}"
    if tr -s '[:space:]' ' ' <"${copy}" | grep -qF -- "${needle}"; then
      echo "the probe did not remove '${needle}'" >&2
      return 1
    fi
    gaps="$(checker_provenance_gaps "${copy}")"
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
  copy="${BATS_TEST_TMPDIR}/repo-skill-booted-checker.md"
  sed 's|templates/common/ez-micro-plan\.plan_check\.py|~/.agents/skills/ez-micro-plan/scripts/plan_check.py|' \
    "${SKILL}" >"${copy}"
  gaps="$(checker_provenance_gaps "${copy}")"
  printf '%s\n' "${gaps}" | grep -qF -- 'names the booted checker as the one to drive' || {
    echo "pointing the run at the booted checker left it green; gaps: ${gaps:-none}" >&2
    return 1
  }
  copy="${BATS_TEST_TMPDIR}/repo-skill-booted-checker-added.md"
  awk '/^  - Which checker answered/ {
         print
         print "    Run python3 ~/.agents/skills/ez-micro-plan/scripts/plan_check.py <plan> --ready for the verdict."
         next
       }
       { print }' "${SKILL}" >"${copy}"
  gaps="$(checker_provenance_gaps "${copy}")"
  printf '%s\n' "${gaps}" | grep -qF -- 'names the booted checker as the one to drive' || {
    echo "adding the booted checker as the copy to drive left it green; gaps: ${gaps:-none}" >&2
    return 1
  }
  [[ "$(wc -l <<<"${gaps}")" == "1" ]] || {
    echo "naming the booted checker beside the tree one reopened more than its own gap: ${gaps}" >&2
    return 1
  }
  [[ -z "$(checker_provenance_gaps "${SKILL}")" ]] || {
    echo "the seed as written does not answer every checker-provenance sub-claim" >&2
    return 1
  }
}

@test "reflect_and_evolve_repo_skill: the sweep states the per-call spawn counts as unmeasured rather than printing zero" {
  local tree session rc out err last want
  # The reader types the sweep command off this body. The run prints two fan-out notes: the
  # dispatch-width `note: fan-out children:` line beside the table, and the bare `note: fan-out:`
  # line that closes the run, and it is that bare line this claim reads -- its share is a
  # per-session flag: the store keeps its tool set de-duplicated, so how many spawn_subagent calls
  # a session made, how many of them named a type, and the count per type are not in either file
  # the sweep opens. A zero on that line would read as a repository whose parents never fan out,
  # which is the wrong finding to take into a plan, so the run says unmeasured instead -- and a wave
  # planted in the transcript beside those two files, which this program is not the sanctioned
  # reader of, leaves nothing behind.
  tree="${BATS_TEST_TMPDIR}/spawn-trace"
  session="$(make_session "${tree}" 01a1w002 "the wide parent" 6 14 1 0 1 0 22 \
    2026-11-19T09:00:00.000000Z)"
  [[ -s "${session}/summary.json" && -s "${session}/signals.json" ]] || {
    echo "the probe built no session files under ${session}, so the sweep would be vacuous" >&2
    return 1
  }
  python3 - "${session}" <<'RFE_REPO_TRACE' || return 1
import json
import os
import sys

session = sys.argv[1]
# The sanctioned answer first, so both fan-out notes have a session to count: this one fanned out.
# The width it cannot name is three calls, two of them typing the child.
path = os.path.join(session, "signals.json")
with open(path, encoding="utf-8") as handle:
    signals = json.load(handle)
signals["toolsUsed"] = ["spawn_subagent", "read_file"]
signals["primaryModelId"] = "agent-swarm"
with open(path, "w", encoding="utf-8") as handle:
    json.dump(signals, handle)
CALLS = [
    ("c1", {"subagent_type": "explorer", "prompt": "TRACE-CANARY-6b3c"}),
    ("c2", {"subagent_type": "reviewer", "prompt": "TRACE-CANARY-6b3c"}),
    ("c3", {"prompt": "TRACE-CANARY-6b3c with no type named"}),
]
with open(os.path.join(session, "chat_history.jsonl"), "w", encoding="utf-8") as handle:
    for call_id, arguments in CALLS:
        json.dump({"type": "assistant", "model_id": "agent-swarm",
                   "tool_calls": [{"id": call_id, "name": "spawn_subagent",
                                   "arguments": json.dumps(arguments)}]}, handle)
        handle.write("\n")
RFE_REPO_TRACE
  want='note: spawn calls: not measured; summary.json and signals.json record the tool set'
  want="${want} de-duplicated and hold no per-call record, so how many spawn_subagent calls a"
  want="${want} session made, how many named a type, and the count per type stay unknown;"
  want="${want} subagents on a row is a flag, not a width"
  out="${BATS_TEST_TMPDIR}/plain/out"
  err="${BATS_TEST_TMPDIR}/plain/err"
  rc="$(run_sweeper "${BATS_TEST_TMPDIR}/plain" "${tree}" "${SWEEPER}")" || {
    echo "run_sweeper refused to sweep ${tree}" >&2
    return 1
  }
  [[ "${rc}" -eq 0 ]] || {
    echo "the sweeper exited ${rc} on the planted-trace tree" >&2
    cat "${err}" >&2
    return 1
  }
  grep -q '^01a1w002 ' "${out}" || {
    echo "the sweep printed no row for the planted session, so the silence below proves nothing:" >&2
    cat "${out}" "${err}" >&2
    return 1
  }
  grep -qxF -- "${want}" "${out}" || {
    echo "the run printed no line saying the per-call counts are unmeasured, expected:" >&2
    echo "${want}" >&2
    grep -n '^note: ' "${out}" >&2
    return 1
  }
  grep -qxF -- 'note: fan-out: 1 of 1 sessions read spawned a subagent; lanes: agent-swarm x1' \
    "${out}" || {
    echo "the bare fan-out note is not the one-session flag this store supports (the run prints" \
      "the dispatch-width note too, under its own prefix):" >&2
    grep -n '^note: fan-out' "${out}" >&2
    return 1
  }
  # No count, and no value only the planted trace carries: either would mean the transcript was
  # read, and the reader's own command is the one that would have read it.
  if grep -qE 'spawn calls: [0-9]|explorer|reviewer|subagent_type' "${out}" "${err}"; then
    echo "the planted trace left a value on the reader's streams:" >&2
    grep -nE 'spawn calls: [0-9]|explorer|reviewer|subagent_type' "${out}" "${err}" >&2
    return 1
  fi
  assert_ascii "${out}"
  assert_ascii "${err}"
  last="$(tail -n 1 "${out}")"
  [[ "${last}" == "summary: 1 ok, 0 warnings, 0 failed (of 1 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 1 ok, 0 warnings, 0 failed" \
      "(of 1 session directories considered store-wide)'" >&2
    return 1
  }
  # Under --json the note joins the prose on stderr and the row grows no key for the half that was
  # never measured.
  rc="$(run_sweeper "${BATS_TEST_TMPDIR}/json" "${tree}" "${SWEEPER}" --json)" || {
    echo "run_sweeper refused the --json sweep of ${tree}" >&2
    return 1
  }
  [[ "${rc}" -eq 0 ]] || {
    echo "the sweeper --json exited ${rc} on the planted-trace tree" >&2
    cat "${BATS_TEST_TMPDIR}/json/err" >&2
    return 1
  }
  grep -qxF -- "${want}" "${BATS_TEST_TMPDIR}/json/err" || {
    echo "the --json run printed no unmeasured-spawn note on stderr:" >&2
    grep -n '^note: ' "${BATS_TEST_TMPDIR}/json/err" >&2
    return 1
  }
  python3 - "${BATS_TEST_TMPDIR}/json/out" <<'RFE_REPO_ROWS' || return 1
import json
import sys

rows = [json.loads(line) for line in open(sys.argv[1], encoding="utf-8") if line.strip()]
if len(rows) != 1:
    raise SystemExit("%s: %d JSON rows, expected the one planted session"
                     % (sys.argv[1], len(rows)))
keys = sorted(rows[0])
spawned = [key for key in keys if "spawn" in key.lower() and key != "subagents"]
if spawned:
    raise SystemExit("%s: the row carries %r for a width no file this sweep opens can measure"
                     % (sys.argv[1], spawned))
if rows[0].get("subagents") != 1:
    raise SystemExit("%s: subagents is %r, expected the flag for the one session that fanned out"
                     % (sys.argv[1], rows[0].get("subagents")))
RFE_REPO_ROWS
}

@test "reflect_and_evolve_repo_skill: the sweep rolls the children it opened up by the type each names itself" {
  local tree rc out err last prev want sid
  # The reader who types the sweep command off this body gets the fleet answer out of the two files
  # the sweep is allowed to open, not only the half it must call unmeasured. A spawned session writes
  # its own summary.json beside the parent's, and that document names the definition the spawn rode,
  # so the named-versus-unnamed ratio -- the number this machine keeps asking for -- is read off
  # files already in hand. Two store fields decide the count: the kind admits a row, because a parent
  # names itself in the same field and a headless run is nobody's child, and the store's own default
  # name counts as unnamed, being what it writes when the spawn named nothing. The line prints
  # counts, never the names, so a run that opened no transcript still cannot be told from one that
  # could, and it carries its denominator the way the closing line carries its own.
  tree="${BATS_TEST_TMPDIR}/child-rollup"
  for sid in 01a1w010 01a1w011 01a1w012 01a1w013 01a1w014; do
    make_session "${tree}" "${sid}" "a session of the mixed store" 6 14 1 0 1 0 22 \
      2026-11-19T09:00:00.000000Z >/dev/null
  done
  python3 - "${tree}" <<'RFE_REPO_CHILD_STORE' || return 1
import json
import os
import sys

store = os.path.join(sys.argv[1], "sessions", "%2Fr")
# sid: (session_kind, agent_name, lane, toolsUsed). The parent is the row that spawned; the four
# after it are what its wave left in this same store key, two of them named and two not.
SPEC = {
    "01a1w010": (None, None, "agent-swarm", ["spawn_subagent", "read_file"]),
    "01a1w011": ("subagent", "implementer", "agent-swarm", ["read_file"]),
    "01a1w012": ("subagent", "general-purpose", "agent-swarm", ["read_file"]),
    "01a1w013": ("subagent", None, "agent", ["read_file"]),
    "01a1w014": ("subagent_resume", "tester", "agent-review", ["read_file"]),
}
for sid in sorted(SPEC):
    sess = os.path.join(store, "%s-0000-7000-8000-000000000000" % sid)
    for name in ("summary.json", "signals.json"):
        if not os.path.isfile(os.path.join(sess, name)):
            raise SystemExit("%s carries no %s, so the sweep below would read an empty store"
                             % (sess, name))
    kind, agent, lane, tools = SPEC[sid]
    path = os.path.join(sess, "summary.json")
    with open(path, encoding="utf-8") as handle:
        summary = json.load(handle)
    if kind is not None:
        summary["session_kind"] = kind
    if agent is not None:
        summary["agent_name"] = agent
    with open(path, "w", encoding="utf-8") as handle:
        json.dump(summary, handle)
    path = os.path.join(sess, "signals.json")
    with open(path, encoding="utf-8") as handle:
        signals = json.load(handle)
    signals["primaryModelId"] = lane
    signals["toolsUsed"] = tools
    with open(path, "w", encoding="utf-8") as handle:
        json.dump(signals, handle)
RFE_REPO_CHILD_STORE
  want='note: child types: 2 named a type, 2 named none (of 4 subagent sessions read);'
  want="${want} children in a worktree-keyed store (...%2Fsubagent-<uuid>) sit outside this sweep"
  out="${BATS_TEST_TMPDIR}/plain/out"
  err="${BATS_TEST_TMPDIR}/plain/err"
  rc="$(run_sweeper "${BATS_TEST_TMPDIR}/plain" "${tree}" "${SWEEPER}")" || {
    echo "run_sweeper refused to sweep ${tree}" >&2
    return 1
  }
  [[ "${rc}" -eq 0 ]] || {
    echo "the sweeper exited ${rc} on the mixed child store" >&2
    cat "${err}" >&2
    return 1
  }
  grep -q '^01a1w010 ' "${out}" || {
    echo "the sweep printed no row for the planted sessions, so the roll-up below proves nothing:" >&2
    cat "${out}" "${err}" >&2
    return 1
  }
  grep -qxF -- "${want}" "${out}" || {
    echo "the sweep printed no roll-up of the children it opened, expected:" >&2
    echo "${want}" >&2
    grep -n '^note: ' "${out}" >&2
    return 1
  }
  [[ "$(grep -c '^note: child types' "${out}")" -eq 1 ]] || {
    echo "the child roll-up came out as more than one line:" >&2
    grep -n '^note: child types' "${out}" >&2
    return 1
  }
  # Two fan-out notes, one line each, each counted under its own prefix: this store holds fan-out
  # evidence, so the dispatch-width line prints beside the table as well as the bare line that
  # closes the run. A bare '^note: fan-out' would match both, so neither count may use it.
  [[ "$(grep -c '^note: fan-out:' "${out}")" -eq 1 ]] || {
    echo "the run printed the table-closing fan-out note other than once:" >&2
    grep -n '^note: fan-out' "${out}" >&2
    return 1
  }
  [[ "$(grep -c '^note: fan-out children:' "${out}")" -eq 1 ]] || {
    echo "a store holding fan-out evidence printed the dispatch-width note other than once:" >&2
    grep -n '^note: fan-out' "${out}" >&2
    return 1
  }
  # It sits above the bare `note: fan-out:` line, which keeps its own bytes and its place as the
  # run's last word about the fleet, above the summary, which keeps its own; the dispatch-width
  # `note: fan-out children:` line prints higher up, beside the ranked table.
  last="$(tail -n 1 "${out}")"
  [[ "${last}" == "summary: 5 ok, 0 warnings, 0 failed (of 5 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 5 ok, 0 warnings, 0 failed" \
      "(of 5 session directories considered store-wide)'" >&2
    return 1
  }
  prev="$(tail -n 2 "${out}" | head -n 1)"
  [[ "${prev}" == 'note: fan-out: 1 of 5 sessions read spawned a subagent; lanes: agent-swarm x1' ]] || {
    echo "the line before the summary is '${prev}', expected the bare fan-out note" >&2
    return 1
  }
  prev="$(tail -n 3 "${out}" | head -n 1)"
  [[ "${prev}" == "${want}" ]] || {
    echo "the line before the bare fan-out note is '${prev}', expected the child roll-up" >&2
    return 1
  }
  # Counts, not names: a definition name on either stream would mean the run prints the field it was
  # asked to count, and every one of these was written by the child into a file the sweep may open.
  if grep -qE 'implementer|tester|documenter|general-purpose|grok-build-plan' "${out}" "${err}"; then
    echo "the roll-up put a stored name on the reader's streams:" >&2
    grep -nE 'implementer|tester|documenter|general-purpose|grok-build-plan' "${out}" "${err}" >&2
    return 1
  fi
  assert_ascii "${out}"
  assert_ascii "${err}"
  # Under --json the line joins the prose on stderr and no row grows a key for it: a kind or name
  # added to the row would sit empty on every parent, the always-null key the unmeasured note above
  # says this sweep does not print.
  rc="$(run_sweeper "${BATS_TEST_TMPDIR}/json" "${tree}" "${SWEEPER}" --json)" || {
    echo "run_sweeper refused the --json sweep of ${tree}" >&2
    return 1
  }
  [[ "${rc}" -eq 0 ]] || {
    echo "the sweeper --json exited ${rc} on the mixed child store" >&2
    cat "${BATS_TEST_TMPDIR}/json/err" >&2
    return 1
  }
  grep -qxF -- "${want}" "${BATS_TEST_TMPDIR}/json/err" || {
    echo "the --json run printed no child roll-up on the prose stream:" >&2
    grep -n '^note: ' "${BATS_TEST_TMPDIR}/json/err" >&2
    return 1
  }
  python3 - "${BATS_TEST_TMPDIR}/json/out" <<'RFE_REPO_CHILD_ROWS' || return 1
import json
import sys

rows = [json.loads(line) for line in open(sys.argv[1], encoding="utf-8") if line.strip()]
if len(rows) != 5:
    raise SystemExit("%s: %d JSON rows, expected the five planted sessions"
                     % (sys.argv[1], len(rows)))
KEYS = sorted(["sid", "title", "turns", "tools", "toolfail", "errors", "regen", "compaction",
               "ctx%", "age", "model", "toolset", "subagents"])
for row in rows:
    if sorted(row) != KEYS:
        raise SystemExit("%s: %s carries keys %r, expected exactly %r -- a key for a child's own"
                         " kind or name would sit empty on every row that is not somebody's child"
                         % (sys.argv[1], row["sid"], sorted(row), KEYS))
RFE_REPO_CHILD_ROWS
}

@test "reflect_and_evolve_repo_skill: a store holding no child prints the roll-up as zero with its denominator" {
  local tree rc out err last prev want sid
  # A count that goes silent at zero is the failure this body already tells the reader not to read as
  # an absence of fan-out, and the roll-up is held to the same rule: a store of nothing but parents
  # prints both totals and the population it divided, and exits 0. The zero is also where the stated
  # edge earns its keep -- a sweep that found no child here is exactly the run whose wave may be
  # sitting in worktree-keyed stores this key never opens.
  tree="${BATS_TEST_TMPDIR}/no-children"
  for sid in 01a1w020 01a1w021; do
    make_session "${tree}" "${sid}" "a parent alone" 6 14 1 0 1 0 22 \
      2026-11-19T09:00:00.000000Z >/dev/null
  done
  python3 - "${tree}" <<'RFE_REPO_CHILDZERO_STORE' || return 1
import json
import os
import sys

store = os.path.join(sys.argv[1], "sessions", "%2Fr")
for sid in ("01a1w020", "01a1w021"):
    sess = os.path.join(store, "%s-0000-7000-8000-000000000000" % sid)
    path = os.path.join(sess, "signals.json")
    if not os.path.isfile(path):
        raise SystemExit("%s carries no signals.json, so the sweep below would read nothing" % sess)
    with open(path, encoding="utf-8") as handle:
        signals = json.load(handle)
    signals["primaryModelId"] = "agent"
    signals["toolsUsed"] = ["read_file"]
    with open(path, "w", encoding="utf-8") as handle:
        json.dump(signals, handle)
RFE_REPO_CHILDZERO_STORE
  want='note: child types: 0 named a type, 0 named none (of 0 subagent sessions read);'
  want="${want} children in a worktree-keyed store (...%2Fsubagent-<uuid>) sit outside this sweep"
  out="${BATS_TEST_TMPDIR}/plain/out"
  err="${BATS_TEST_TMPDIR}/plain/err"
  rc="$(run_sweeper "${BATS_TEST_TMPDIR}/plain" "${tree}" "${SWEEPER}")" || {
    echo "run_sweeper refused to sweep ${tree}" >&2
    return 1
  }
  [[ "${rc}" -eq 0 ]] || {
    echo "the sweeper exited ${rc} on a childless store, expected the 0 of a clean read" >&2
    cat "${err}" >&2
    return 1
  }
  grep -qF -- 'note: reading store ' "${out}" || {
    echo "the run swept no store at all, so its zero would be silence wearing a count:" >&2
    cat "${out}" "${err}" >&2
    return 1
  }
  grep -qxF -- "${want}" "${out}" || {
    echo "the childless run printed no zero roll-up, expected:" >&2
    echo "${want}" >&2
    grep -n '^note: ' "${out}" >&2
    return 1
  }
  [[ "$(grep -c '^note: child types' "${out}")" -eq 1 ]] || {
    echo "the childless run printed the roll-up more than once:" >&2
    grep -n '^note: child types' "${out}" >&2
    return 1
  }
  # The zero earns the bare note and nothing else: it keeps its count clause alone, with no
  # `lanes:` tail to rank, and with no fan-out evidence in the store the dispatch-width line stays
  # silent -- that silence is exactly what step 5 tells the report to mark saturation unmeasured.
  # Counted per prefix, since '^note: fan-out' matches the two notes alike.
  [[ "$(grep -c '^note: fan-out:' "${out}")" -eq 1 ]] || {
    echo "the childless run printed the table-closing fan-out note other than once:" >&2
    grep -n '^note: fan-out' "${out}" >&2
    return 1
  }
  [[ "$(grep -c '^note: fan-out children:' "${out}")" -eq 0 ]] || {
    echo "a store holding no fan-out evidence printed the dispatch-width note anyway:" >&2
    grep -n '^note: fan-out' "${out}" >&2
    return 1
  }
  last="$(tail -n 1 "${out}")"
  [[ "${last}" == "summary: 2 ok, 0 warnings, 0 failed (of 2 session directories considered store-wide)" ]] || {
    echo "the closing line is '${last}', expected 'summary: 2 ok, 0 warnings, 0 failed" \
      "(of 2 session directories considered store-wide)'" >&2
    return 1
  }
  prev="$(tail -n 2 "${out}" | head -n 1)"
  [[ "${prev}" == 'note: fan-out: 0 of 2 sessions read spawned a subagent' ]] || {
    echo "the line before the summary is '${prev}', expected the zero bare fan-out note" >&2
    return 1
  }
  prev="$(tail -n 3 "${out}" | head -n 1)"
  [[ "${prev}" == "${want}" ]] || {
    echo "the line before the bare fan-out note is '${prev}', expected the zero child roll-up" >&2
    return 1
  }
  assert_ascii "${out}"
  assert_ascii "${err}"
  # The zero reaches the prose stream under --json as well, so a machine reader cannot mistake a
  # store with no child in it for a run that measured nothing.
  rc="$(run_sweeper "${BATS_TEST_TMPDIR}/json" "${tree}" "${SWEEPER}" --json)" || {
    echo "run_sweeper refused the --json sweep of ${tree}" >&2
    return 1
  }
  [[ "${rc}" -eq 0 ]] || {
    echo "the sweeper --json exited ${rc} on the childless store" >&2
    cat "${BATS_TEST_TMPDIR}/json/err" >&2
    return 1
  }
  grep -qxF -- "${want}" "${BATS_TEST_TMPDIR}/json/err" || {
    echo "the --json childless run printed no zero roll-up on the prose stream:" >&2
    grep -n '^note: ' "${BATS_TEST_TMPDIR}/json/err" >&2
    return 1
  }
}
