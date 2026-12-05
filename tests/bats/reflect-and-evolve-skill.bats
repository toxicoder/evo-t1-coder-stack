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
# --since defaults, and a decoy transcript that must reach neither stream.
#
# The fixture carries six readable sessions plus one whose signals.json is unparsable, and its
# dates are fixed, so the sweeper is never run against the clock here: sweep() pins --since on
# every call, and the two defaults are read off the sweeper's own source text and its --help
# output instead. The privacy probe and the unreadable-file case build their own throwaway
# session trees under BATS_TEST_TMPDIR, because a store written to be provably unopened is not
# something to commit into the repo.
#
# Usage: bazelisk test //tests:bats_reflect_and_evolve_skill_test   (from any cwd)
# Safety: reads templates/common/reflect-and-evolve.SKILL.md, its checklist page and its
#         sweeper, the .grok/ link, the reflect-seed body that lays the two helpers down, the
#         fixture session tree under tests/bats/fixtures/, and the docs page;
#         writes only per-test scratch under BATS_TEST_TMPDIR. The three seed-body claims
#         render that body and run it with HOME pointed at a scratch home under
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
  # The reflection seed body is what lays this family down under the skill's own home, which
  # is the path the body's References section sends a reader to. The authoring trio stays in
  # stack-skills.sh.tftpl and lays down nothing here, so every seed claim reads this body.
  REFLECT_SEED="${REPO_ROOT}/templates/common/reflect-seed.sh.tftpl"
  # The fixture is this suite's own tree, so it is reached from the suite directory rather
  # than by re-spelling the suite path.
  FIXTURE="${BATS_TEST_DIRNAME}/fixtures/reflect-and-evolve-skill"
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
  # shellcheck disable=SC2086  # the caller passes the sweeper's own argv
  python3 "${SWEEPER}" --home "${home}" "$@" >"${dir}/out" 2>"${dir}/err" || rc="${?}"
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

# The row keys, in the order the table prints its columns. A renamed key is a silent break
# for whatever downstream reader greps it out of the JSON.
KEYS = ["sid", "title", "turns", "tools", "toolfail", "errors", "regen", "compaction", "ctx%", "age"]
# Score order, and the same six rows the table prints. gggg carries no contextWindowUsage key
# in the fixture, so its 25 is the derived percent; eeee carries a literal 0, so its ctx is 0
# and not None.
EXPECTED = {
    "01a1aaaa": ("add grafana dashboards", 40, 180, 4, 1, 2, 1, 72),
    "01a1gggg": ("derive the percent from tokens", 8, 30, 0, 2, 0, 0, 25),
    "01a1cccc": ("rename the template twin", 12, 60, 1, 0, 0, 0, 30),
    "01a1eeee": ("tie recency older", 9, 40, 1, 0, 0, 0, 0),
    "01a1bbbb": ("fix litellm routing", 6, 20, 0, 0, 1, 0, 11),
    "01a1ffff": ("refactor the observability exporters and split d..", 20, 90, 0, 0, 0, 0, 5),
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
           row["regen"], row["compaction"], row["ctx%"])
    if got != want:
        raise SystemExit("%s: %s carries %r, expected %r" % (out_path, row["sid"], got, want))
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
  # The note is a truncation note: a run that prints every row must not claim it hid any.
  rc="$(sweep "${scratch}/all" "${FIXTURE}" --repo /r --limit 6)"
  [[ "${rc}" -eq 0 ]] || {
    echo "the untruncated run exited ${rc}" >&2
    return 1
  }
  if grep -q '^note: ' "${scratch}/all/out"; then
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
  # The 120-character cap the contract pins is the columns table's, so it is measured on the
  # plain run. --json prints one unpadded object per session and is held to ASCII below.
  # LC_ALL=C so awk counts bytes: a multi-byte title would otherwise slip past the cap as
  # fewer characters than the line really occupies on a terminal.
  toolong="$(LC_ALL=C awk 'length > 120 { printf "%s:%d is %d bytes\n", FILENAME, FNR, length }' \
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
  # The shipped set is the three templates/common/ payloads the reflect-seed body renders:
  # the body, its checklist page, and its sweeper. Runfiles hand these over as symlinks into
  # the source tree, so the file test reads the bytes that actually ship, and the count is
  # checked or an empty set would satisfy the loop.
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
  # while the body still reads fine. The reflection seed body is the only writer of all
  # three, since the family left stack-skills.sh.tftpl for one coder_script of its own.
  local home
  for home in \
    '.coder/skills/reflect-and-evolve/SKILL.md' \
    '.coder/skills/reflect-and-evolve/references/checklist.md' \
    '.coder/skills/reflect-and-evolve/scripts/session_signals.py'; do
    grep -qF -- "\$HOME/${home}" "${REFLECT_SEED}" || {
      echo "reflect-seed.sh.tftpl never lays down \$HOME/${home}" >&2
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

# reflect_seed_targets - print the ten home-relative paths the seed body writes, one per
# line, each tab-suffixed with the main.tf map key whose payload belongs there. The five
# ~/.agents paths are the cp twins of the five ~/.coder paths, so they are derived from them
# rather than spelled a second time: a path that moved in one home and not the other is the
# drift this contract exists to catch, and a list spelled twice hides it.
reflect_seed_targets() {
  local pair rel key
  for pair in \
    ".coder/skills/reflect-and-evolve/SKILL.md|reflect_and_evolve_skill" \
    ".coder/skills/reflect-and-evolve-repo/SKILL.md|reflect_and_evolve_repo_skill" \
    ".coder/skills/reflect-and-evolve/scripts/session_signals.py|reflect_and_evolve_session_signals" \
    ".coder/skills/reflect-and-evolve/references/checklist.md|reflect_and_evolve_checklist" \
    ".coder/skills/reflect-and-evolve-repo/references/checklist.md|reflect_and_evolve_repo_checklist"; do
    rel="${pair%%|*}"
    key="${pair##*|}"
    printf '%s\t%s\n' "${rel}" "${key}"
    printf '%s\t%s\n' ".agents${rel#.coder}" "${key}"
  done
}

# render_reflect_body <dest> - render the seed body the way coder_script "reflect_skills"
# does: the shipped boot logger spliced in by the shared helper, and one inert token per map
# key. The keys come from reflect_seed_targets, which names the five the twins pass, so a
# rename on either side of the seam fails the render instead of seeding a payload-shaped hole.
render_reflect_body() {
  local dest="${1:-}" key
  local -a pairs=()
  while IFS=$'\t' read -r _ key; do
    [[ -n "${key}" ]] || continue
    pairs+=("${key}=reflect-payload-${key}")
  done < <(reflect_seed_targets)
  bats_render_tftpl "${REFLECT_SEED}" "${dest}" "${pairs[@]}"
}

# count_log <log-text> <prefix> - how many lines of the boot log start with <prefix>.
count_log() {
  printf '%s\n' "${1}" | grep -c "^${2}" || true
}

@test "reflect_and_evolve_skill: the seed body guards its ten writes with one definition each" {
  local fn l_pos m_pos n
  [[ -f "${REFLECT_SEED}" ]] || {
    echo "missing ${REFLECT_SEED}" >&2
    return 1
  }
  # Two definitions, not ten copies of the same test: the contract is one place, and a
  # guard re-typed per write is how this body and scripts/lib/config_seed.sh came to
  # disagree about who owns a copy.
  n="$(grep -cE '^seed_coder "\$HOME/\.coder/skills/' "${REFLECT_SEED}" || true)"
  [[ "${n}" == "5" ]] || {
    echo "the body makes ${n} guarded coder writes, expected 5" >&2
    return 1
  }
  n="$(grep -cE '^seed_twin "\$HOME/\.coder/skills/' "${REFLECT_SEED}" || true)"
  [[ "${n}" == "5" ]] || {
    echo "the body makes ${n} guarded twin copies, expected 5" >&2
    return 1
  }
  n="$(grep -c "grep -qs 'managed-by: evo-t1-coder-stack'" "${REFLECT_SEED}" || true)"
  [[ "${n}" == "2" ]] || {
    echo "the marker test appears ${n} times, expected twice - once per definition" >&2
    return 1
  }
  # The link refusal has to sit ahead of the marker test in both: grep reads through a
  # link, so a marker-only guard lets the boot replace whatever a person aimed the path at.
  for fn in seed_coder seed_twin; do
    l_pos="$(awk -v f="${fn}" 'index($0, f "() {") == 1 { on = 1 }
             on && index($0, "[ -L ") { print NR; exit }' "${REFLECT_SEED}")"
    m_pos="$(awk -v f="${fn}" 'index($0, f "() {") == 1 { on = 1 }
             on && index($0, "grep -qs ") { print NR; exit }' "${REFLECT_SEED}")"
    [[ -n "${l_pos}" && -n "${m_pos}" ]] || {
      echo "${fn} carries no link refusal (${l_pos:-none}) or no marker test (${m_pos:-none})" >&2
      return 1
    }
    ((l_pos < m_pos)) || {
      echo "${fn} asks the marker at ${m_pos} before refusing a link at ${l_pos}" >&2
      return 1
    }
  done
}

@test "reflect_and_evolve_skill: the seed body leaves a marker-free copy alone in both homes" {
  # The operator's half of the contract in scripts/lib/config_seed.sh -- the function that
  # answers the states, seed_target_owner(), and the one that stages and compares,
  # seed_container_seed(). A copy that
  # carries no stack marker is not the stack's to rewrite, and this family's paths sit under
  # two skill homes a person may well have edited by hand.
  local rendered home rel key log n
  rendered="${BATS_TEST_TMPDIR}/reflect-seed.sh"
  render_reflect_body "${rendered}" || {
    echo "the reflection seed body did not render from the keys the twins pass" >&2
    return 1
  }
  home="${BATS_TEST_TMPDIR}/operator-home"
  while IFS=$'\t' read -r rel key; do
    mkdir -p "${home}/$(dirname "${rel}")"
    printf 'the operator rewrote this copy\n' >"${home}/${rel}"
  done < <(reflect_seed_targets)
  # Captured, not discarded: the body closes with an exit 0 of its own, so the log is the
  # only place a run that wrote ten files over the operator's own would show up.
  log="$(HOME="${home}" sh "${rendered}" 2>&1)" || {
    echo "the body failed a home of operator copies: ${log}" >&2
    return 1
  }
  while IFS=$'\t' read -r rel key; do
    grep -qF -- 'the operator rewrote this copy' "${home}/${rel}" || {
      echo "${rel} was overwritten although it carries no stack marker" >&2
      return 1
    }
  done < <(reflect_seed_targets)
  n="$(count_log "${log}" 'note: ')"
  [[ "${n}" == "10" ]] || {
    echo "the boot named ${n} copies left alone, expected all 10: ${log}" >&2
    return 1
  }
  n="$(count_log "${log}" 'ok: ')"
  [[ "${n}" == "0" ]] || {
    echo "the boot wrote ${n} files into a home of operator copies" >&2
    return 1
  }
  n="$(count_log "${log}" 'warning: ')"
  [[ "${n}" == "0" ]] || {
    echo "a home of intact operator copies produced ${n} warnings: ${log}" >&2
    return 1
  }
  printf '%s\n' "${log}" | grep -q '^summary: 0 ok, 0 warnings, 0 failed' || {
    echo "the run did not close on the zero tally: ${log}" >&2
    return 1
  }
}

@test "reflect_and_evolve_skill: the seed body replaces a marker-carrying stale copy in both homes" {
  # The half the bare [ ! -f ] guard could never do, and the measured reason this body
  # changed: the sweeper the runbook at reflect-and-evolve.SKILL.md:62 execs booted at 483
  # lines against a 931-line seed, so a reflection ran a stale program and its silence read
  # as an absence of evidence. A marker says the copy is the stack's, so the boot owes it
  # the payload the twin feeds now - in the managed copy and in its cp twin.
  local rendered home rel key log n want
  rendered="${BATS_TEST_TMPDIR}/reflect-seed-stale.sh"
  render_reflect_body "${rendered}" || {
    echo "the reflection seed body did not render from the keys the twins pass" >&2
    return 1
  }
  home="${BATS_TEST_TMPDIR}/stale-home"
  while IFS=$'\t' read -r rel key; do
    mkdir -p "${home}/$(dirname "${rel}")"
    printf 'managed-by: evo-t1-coder-stack\nthis copy predates the rule\n' >"${home}/${rel}"
  done < <(reflect_seed_targets)
  log="$(HOME="${home}" sh "${rendered}" 2>&1)" || {
    echo "the body failed a home of stale stack copies: ${log}" >&2
    return 1
  }
  while IFS=$'\t' read -r rel key; do
    want="reflect-payload-${key}"
    [[ "$(<"${home}/${rel}")" == "${want}" ]] || {
      echo "${rel} still holds '$(<"${home}/${rel}")', expected the current payload ${want}" >&2
      return 1
    }
  done < <(reflect_seed_targets)
  n="$(count_log "${log}" 'ok: ')"
  [[ "${n}" == "10" ]] || {
    echo "the boot rewrote and narrated ${n} of the 10 stale paths: ${log}" >&2
    return 1
  }
  n="$(count_log "${log}" 'warning: ')"
  [[ "${n}" == "0" ]] || {
    echo "the refresh ran with ${n} warnings: ${log}" >&2
    return 1
  }
  printf '%s\n' "${log}" | grep -q '^summary: 10 ok, 0 warnings, 0 failed' || {
    echo "the run did not close on the ten writes it made: ${log}" >&2
    return 1
  }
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
# with nothing readable in it, or a --store the sweeper refused, prints no fan-out note at all,
# so the bullet has to say what to quote and what to mark unmeasured instead of leaving an agent
# to invent a number or quietly drop the line.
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
    'note: fan-out:|the sweeper note it quotes, and quotes from nothing else' \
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
    'in place of that note|what to quote when the sweep printed no fan-out note at all' \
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
  # note truncates, a peak that could be priced against either ceiling, and a sweep that printed
  # no fan-out note at all. Each phrase is lifted out of its own line, so deleting it has to
  # reopen exactly the gap it answers and no other, and the untouched seed has to answer every
  # one of them. Same probe shape as the figure checks above.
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
