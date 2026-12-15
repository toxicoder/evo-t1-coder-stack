#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## ez-micro-plan.bats - hermetic coverage for the micro-plan dispatcher check
#
# templates/common/ez-micro-plan.plan_check.py decides, before a fleet is spawned,
# whether a micro-plan can actually dispatch. What is worth pinning is the ways that
# decision has most often lied: a document that never carries the
# `ez-micro-plan v1` marker read as a plan at all; a section that went missing
# silently instead of naming itself; a task block that dropped a key still counted
# as a task; two ready tasks sharing a file, which only stops being a collision once
# a `needs:` orders them; a cycle and an unknown id, both of which otherwise surface
# as a wave that is simply empty; a `calls:` budget that warns forever and never
# blocks; a first wave too narrow to fill the fleet, which is the whole point of the
# gate, and the same arithmetic past level 0: the wave whose ready tasks cannot
# fill the free seats, refused, and the `narrow waves ok:` reason that waives it only
# actually there and at both entry points -- the plan-time forecast and the `--ready`
# dispatch that reads it, and the `ready: n | wave: n | slots: n` mirror `--ready`
# prints on stderr above the stream price; a `review:` panel of fewer than the three
# angles that make it a panel, and a `review:` skeptic that owns a file or skips a
# producer, which is the independent review that never happens -- read through every way
# a plan types that key, because a backticked or capitalised one that dropped out of the
# parse made the mandatory floor answer zero errors, and never counted against the
# opening wave's width, because a skeptic waits on every producer and so can never fill
# a seat in wave 1; and the advice that refusal carries, which names the waiver instead
# of a split when the wave already spent every stream the fleet holds. A Ledger that
# drifted from the task blocks in either direction sits past those. Past those sit the
# shapes a run
# only shows up in once it is under way: two task blocks sharing an id, which the ready
# list hands out twice under one Ledger row; a Ledger state the checker cannot read,
# which it now refuses instead of reading as "not placed"; a plan whose open work
# nothing can dispatch any more, which is a run that ended with its review panel still
# at home; and the `cost:` figures the skill body quotes, which a person keeps by hand
# and are therefore the first thing in the file to go stale. Past those sit the plan's
# claim about where its writers ride: `writers lane:` is copied out of the rendered
# profile's [subagents.models] by hand, so a copy that argues with that block is refused
# and a plan that left the key out is warned about, both read off the same file the
# width rule already reads. The `cap source:` the same skeleton asks for beside
# `slots:` is asked for in the same breath: a writer plan that names no authority for
# its width gets a warning, because a width no reader prints is the remembered cap
# again. That block also decides what a task's `role:` may say: the
# value is the subagent_type the spawn carries, so every key it pins is a legal role and
# any name outside it is refused -- and a task under one of the four writer keys that
# ships no file is warned about, because that key's pin is what places a wave of writers
# over the boxes and a read should not be buying it. Each of those gets an asserting
# test below, driven
# over one eleven-task, four-lane fixture that a helper writes into the test's own
# scratch directory, so the fixture lives in exactly one place and a variant
# mutates a row rather than repeating the document.
#
# Usage: bazelisk test //tests:bats_ez_micro_plan_test   (from any cwd)
# Safety: the suite writes only into its own scratch directory (make_scratch) and
# runs python3 over those files; no network, no docker, no bazelisk, and nothing
# outside the per-test tree is touched. The checker is read from the real checkout.
# The body-shape gates at the foot of the file read templates/common/
# ez-micro-plan-seed.sh.tftpl and ez-micro-plan-check-seed.sh.tftpl, both main.tf twins
# and scripts/lib/template-push.sh, run awk plus `sh -n` over each body, and drive the
# rendered checker body against a scratch HOME each test builds -- so the ownership
# contract that decides whether a stale plan_check.py is refreshed or left alone is
# executed here rather than only grepped. Every one of those homes is a per-test scratch
# directory; no real skill home is read or written.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
CHECKER=""
ROOT=""
PLAN=""
PLAN_DIR=""
GROK_CONFIG=""

# The fixture, in one place. A task row is
# id|summary|lane|role|owns|reads|needs|calls|done|report and a lane row is
# lane|owns|role|brief|notes; write_plan renders both tables, so a variant is a
# task_set away rather than a second copy of the document. Every calls: sits at 15
# or below so the clean case is warning-free and a stray warning is a finding.
TASK_ROWS=()
LANE_ROWS=()

# Ledger knobs for the drift tests: ids whose row reads `done`, ids whose row is
# withheld, one extra row with no task block behind it, and `id=state` pairs for the
# states the knobs above do not cover (`running`, `failed`, and the states a person
# invents, which the checker has to refuse rather than read as "not placed").
LEDGER_DONE=""
LEDGER_SKIP=""
LEDGER_EXTRA=""
LEDGER_STATE=""

# The Dispatch `review:` knob. reset_fixture names the three angles the panel needs;
# the absence test empties it, over a fixture that ships no file, which is the one
# shape that must warn rather than refuse.
REVIEW=""

# The Dispatch `narrow waves ok:` knob: the reason a parent gives for a level it
# knows is narrow. Empty means the plan said nothing, which is when the width rule
# is allowed to warn.
NARROW_OK=""

# The same key with nothing after the colon, which is what a plan skeleton copied
# with the key left empty leaves behind. The checker stores an empty reason, so this
# shape must warn exactly as if the key were absent.
NARROW_OK_EMPTY=""

# The checker's own family in the templates: the body of
# coder_script "ez_micro_plan_command", the two payloads main.tf inlines into it,
# and the here-doc tag plus the map key each travels under. The shape gates at the
# bottom of this file read them off the checkout; boot-log.lib.sh is the third map
# entry and is named where it is asserted, not stored here, because the body reaches
# it through the interpolated library rather than through a tag of its own.
EZMP_SEED=""
EZMP_BODY="ez-micro-plan-seed.sh.tftpl"
EZMP_CHECK_BODY="ez-micro-plan-check-seed.sh.tftpl"
EZMP_PAYLOADS=(ez-micro-plan.SKILL.md ez-micro-plan.plan_check.py)
EZMP_TARGETS=(ez-micro-plan/SKILL.md ez-micro-plan/scripts/plan_check.py)
EZMP_TAGS=(EZ_MICRO_PLAN_SKILL_MD_EOF EZ_MICRO_PLAN_PLAN_CHECK_PY_EOF)
EZMP_KEYS=(ez_micro_plan_skill ez_micro_plan_plan_check)
# The body each payload arrives through, indexed with the four arrays above: the skill
# rides coder_script "ez_micro_plan_command" and the checker its own body, rendered by
# coder_script "ez_micro_plan_check", because one ceiling per body is why they were
# split. A shape gate that asks the wrong body for a payload convicts the split, not the
# payload.
EZMP_BODIES=("${EZMP_BODY}" "${EZMP_CHECK_BODY}")

# suite_repo_root - the checkout whose bytes this suite drives. Anchored on
# test_helper.bash's own path rather than on the cwd, because the run's cwd is whoever
# invoked bats: driven from a second linked worktree, the cwd walk-up handed THIS suite
# that worktree's files, and the failures it printed were that checkout's, not the
# checker under test's. test_helper.bash's own header says no helper reads the cwd; this
# is the suite that was reading it.
suite_repo_root() {
  bats_repo_root
}

setup() {
  REPO_ROOT="$(suite_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  CHECKER="${REPO_ROOT}/templates/common/ez-micro-plan.plan_check.py"
  [[ -f ${CHECKER} ]] || skip "templates/common/ez-micro-plan.plan_check.py is not in the tree"
  EZMP_SEED="${REPO_ROOT}/templates/common/${EZMP_BODY}"
  ROOT="$(make_scratch)/repo"
  PLAN_DIR="${ROOT}/.grok/plans/search-lane"
  PLAN="${PLAN_DIR}/plan.md"
  # The checker reads the session's real slot count out of the rendered Grok Build
  # profile, and this machine has one holding the fleet's width. Every run here is
  # therefore pinned to a path in this test's own scratch tree that no fixture has
  # written, so the shipped default is what answers unless the test writes a profile
  # of its own. A suite that read ${HOME} would go red and green with a template
  # parameter nobody touched.
  GROK_CONFIG="$(make_scratch)/subagents.toml"
  export EVO_T1_GROK_CONFIG="${GROK_CONFIG}"
  LEDGER_DONE=""
  LEDGER_SKIP=""
  LEDGER_EXTRA=""
  LEDGER_STATE=""
  REVIEW=""
  NARROW_OK=""
  NARROW_OK_EMPTY=""
  mkdir -p "${ROOT}" "${PLAN_DIR}/ctx" "${PLAN_DIR}/results"
  make_context_files
  make_repo_files
  reset_fixture
  write_plan
  # The checker resolves a task's repo-relative `reads:` against the cwd, so every
  # run is made from the scratch repo root, not from wherever bats was started.
  cd "${ROOT}"
}

# reset_fixture - the one copy of the plan's task and lane tables. Eleven tasks over
# four lanes: three writers and the doc task in src, two writers in tests, one
# read-only map task, and T08, which needs the resolver T03 writes and carries the
# L2 brief. T09, T20, T21 are the panel Dispatch `review:` names: three read-only
# skeptics, each needing every task that owns a file, because a `review:` that names
# fewer than three angles is a refusal and every case below is built on this table.
reset_fixture() {
  REVIEW="T09, T20, T21"
  LANE_ROWS=(
    "src|scripts/lib/search.sh|general-purpose|ctx/L1-src.md|resolver lives here"
    "tests|tests/bats/search.bats|general-purpose|ctx/L1-tests.md|bats suite"
    "map|-|explore|ctx/L1-map.md|context only"
    "review|-|explore|ctx/L1-review.md|independent skeptic"
  )
  TASK_ROWS=(
    "T01|add the lane resolver to scripts/lib/search.sh|src|general-purpose|scripts/lib/search.sh|L0, L1-src|none|12|\`bazelisk test //tests:bats_search_test\`|results/T01.md"
    "T02|add the result cache to scripts/lib/search-cache.sh|src|general-purpose|scripts/lib/search-cache.sh|L0, L1-src|none|10|\`bazelisk test //tests:bats_search_test\`|results/T02.md"
    "T03|add the lane table reader to scripts/lib/search-lane.sh|src|general-purpose|scripts/lib/search-lane.sh|L0, L1-src|none|14|\`bazelisk test //tests:bats_search_test\`|results/T03.md"
    "T04|cover the resolver in tests/bats/search.bats|tests|general-purpose|tests/bats/search.bats|L0, L1-tests, scripts/lib/search.sh:1-40|none|9|\`bazelisk test //tests:bats_search_test\`|results/T04.md"
    "T05|cover the cache in tests/bats/search-cache.bats|tests|general-purpose|tests/bats/search-cache.bats|L0, L1-tests|none|9|\`bazelisk test //tests:bats_search_cache_test\`|results/T05.md"
    "T06|map the search surface into the map lane brief|map|explore|-|L0, L1-map|none|8|ctx/L1-map.md names every file the src lane owns|results/T06.md"
    "T07|document the lane in docs/search-lane.md|src|general-purpose|docs/search-lane.md|L0, L1-src|none|6|\`grep -q swarm lane docs/search-lane.md\`|results/T07.md"
    "T08|cover the lane reader in tests/bats/search-lane.bats|tests|general-purpose|tests/bats/search-lane.bats|L0, L1-tests, L2-T08|T03|11|\`bazelisk test //tests:bats_search_lane_test\`|results/T08.md"
    "T09|independently review the whole change|review|explore|-|L0, L1-review|T01, T02, T03, T04, T05, T06, T07, T08|12|results/T09.md quotes each producer's own done command and its result|results/T09.md"
    "T20|check the change against the goal's acceptance checks|review|explore|-|L0, L1-review|T01, T02, T03, T04, T05, T06, T07, T08|12|results/T20.md answers each acceptance check with its evidence|results/T20.md"
    "T21|break the change from the adversary angle|review|explore|-|L0, L1-review|T01, T02, T03, T04, T05, T06, T07, T08|12|results/T21.md names each edge state it broke and how|results/T21.md"
  )
}

# make_context_files - the layered ctx/ tree the plan cites: L0 for every child, one
# L1 per lane, and the L2 brief only T08 reads.
make_context_files() {
  printf '# L0 contract\n\nAdd the swarm search lane. Seams: resolve_lane(id) in\nscripts/lib/search.sh; the lane table in scripts/lib/search-lane.sh.\nNever touch tests/BUILD.bazel or docs/index.ts.\n' >"${PLAN_DIR}/ctx/L0.md"
  printf '# L1 src\n\nscripts/lib/search.sh holds the resolver; copy the reader in\nscripts/lib/search-core.sh. Prove it with //tests:bats_search_test.\n' >"${PLAN_DIR}/ctx/L1-src.md"
  printf '# L1 tests\n\nOne bats file per source file, load test_helper, no eval.\n' >"${PLAN_DIR}/ctx/L1-tests.md"
  printf '# L1 map\n\nRead only. Report the file map; write nothing.\n' >"${PLAN_DIR}/ctx/L1-map.md"
  printf '# L1 review\n\nRead only. Re-run the done command of every producer\nyourself; results/T<nn>.md is a claim, not the check.\n' >"${PLAN_DIR}/ctx/L1-review.md"
  printf '# L2 T08\n\nThe lane reader returns an empty list for an unknown id; assert that.\n' >"${PLAN_DIR}/ctx/L2-T08.md"
}

# make_repo_files - the checkout files a task reads to copy a pattern. Only files
# named in a `reads:` have to exist: `owns:` paths are what the child creates.
make_repo_files() {
  mkdir -p "${ROOT}/scripts/lib"
  printf '#!/usr/bin/env bash\n# Purpose: resolve a lane id to a model lane.\nset -euo pipefail\n' >"${ROOT}/scripts/lib/search.sh"
}

# task_get <id> <field> - one column of a task row (1 id, 2 summary, 3 lane, 4 role,
# 5 owns, 6 reads, 7 needs, 8 calls, 9 done, 10 report).
task_get() {
  local row
  for row in "${TASK_ROWS[@]}"; do
    if [[ ${row%%|*} == "$1" ]]; then
      awk -F'|' -v f="$2" '{print $f}' <<<"${row}"
      return 0
    fi
  done
  return 1
}

# task_set <id> <field> <value> - mutate one column of a task row. An empty value
# drops the key line entirely, which is how the missing-key test loses `done:`.
task_set() {
  local i row
  for i in "${!TASK_ROWS[@]}"; do
    row="${TASK_ROWS[$i]}"
    if [[ ${row%%|*} == "$1" ]]; then
      TASK_ROWS[$i]="$(awk -F'|' -v OFS='|' -v f="$2" -v v="$3" '{$f=v} 1' <<<"${row}")"
      return 0
    fi
  done
  return 1
}

# panel_needs <needs> - set the `needs:` of every skeptic the fixture's `review:` names.
# A test that adds a producer owes it to all three: each named skeptic re-runs every
# producer's own done check, so a plan that hands only T09 the new task fails the panel
# rule before the rule under test gets to speak. The negative tests set one skeptic's
# needs by hand instead, which is how they name the gap.
panel_needs() {
  local id
  for id in T09 T20 T21; do
    task_set "${id}" 7 "$1"
  done
}

# move_task_first <id> - put one task block at the head of ## Tasks. The dispatcher
# fills a wave in block order, so this is how a test asks whether a finding is a
# property of the plan or of the order its blocks were typed in.
move_task_first() {
  local i row
  for i in "${!TASK_ROWS[@]}"; do
    [[ ${TASK_ROWS[$i]%%|*} == "$1" ]] || continue
    row="${TASK_ROWS[$i]}"
    TASK_ROWS=("$row" "${TASK_ROWS[@]:0:i}" "${TASK_ROWS[@]:i+1}")
    return 0
  done
  return 1
}

# list_has <space-list> <item> - is <item> one of the words in <item list>.
list_has() {
  local -a items=()
  local item
  read -r -a items <<<"$1"
  for item in "${items[@]}"; do
    [[ ${item} == "$2" ]] && return 0
  done
  return 1
}

# render_row <pipe-list> - a markdown row built from a pipe-delimited fixture row.
render_row() {
  awk -F'|' -v OFS=' | ' '{$1=$1} 1' <<<"$1"
}

# write_plan - render ${PLAN} from the fixture rows and the ledger knobs.
write_plan() {
  local row id state
  {
    cat <<'EOF'
# Micro-plan: search-lane

<!-- ez-micro-plan v1 -->

## Goal
Add the swarm search lane to the search helper, its bats suite, and its doc.
- A1: the resolver maps a lane id to a model lane -- check: `bazelisk test //tests:bats_search_test`
- A2: every lane brief names the files its lane owns -- check: `grep -c '^|' .grok/plans/search-lane/ctx/L1-src.md`

## Dispatch
- lane: agent-swarm
- slots: 4
- cap source: [subagents] max_concurrent
EOF
    if [[ -n ${REVIEW} ]]; then
      printf -- '- review: %s\n' "${REVIEW}"
    fi
    if [[ -n ${NARROW_OK} ]]; then
      printf -- '- narrow waves ok: %s\n' "${NARROW_OK}"
    elif [[ -n ${NARROW_OK_EMPTY} ]]; then
      printf -- '- narrow waves ok:\n'
    fi
    cat <<'EOF'
- parent keeps: tests/BUILD.bazel, docs/index.ts
- between waves: run the lane's own test target; keep the tree buildable

## Lanes
EOF
    printf '| lane | owns | role | brief | notes |\n'
    printf '|---|---|---|---|---|\n'
    for row in "${LANE_ROWS[@]}"; do
      printf '| %s |\n' "$(render_row "${row}")"
    done
    printf '\n## Tasks\n'
    for row in "${TASK_ROWS[@]}"; do
      id="${row%%|*}"
      printf '\n### %s -- %s\n' "${id}" "$(task_get "${id}" 2)"
      awk -F'|' '{
        if ($3 != "") printf "- lane: %s\n", $3
        if ($4 != "") printf "- role: %s\n", $4
        if ($5 != "") printf "- owns: %s\n", $5
        if ($6 != "") printf "- reads: %s\n", $6
        if ($7 != "") printf "- needs: %s\n", $7
        if ($8 != "") printf "- calls: %s\n", $8
        if ($9 != "") printf "- done: %s\n", $9
        if ($10 != "") printf "- report: %s\n", $10
      }' <<<"${row}"
    done
    printf '\n## Ledger\n'
    printf '| task | state | wave | slot | result | verified |\n'
    printf '|---|---|---|---|---|---|\n'
    for row in "${TASK_ROWS[@]}"; do
      id="${row%%|*}"
      list_has "${LEDGER_SKIP}" "${id}" && continue
      state="ready"
      list_has "${LEDGER_DONE}" "${id}" && state="done"
      [[ ${LEDGER_STATE} == *"${id}="* ]] && {
        state="${LEDGER_STATE#*"${id}="}"
        state="${state%% *}"
      }
      printf '| %s | %s | - | - | - | no |\n' "${id}" "${state}"
    done
    if [[ -n ${LEDGER_EXTRA} ]]; then
      printf '| %s | ready | - | - | - | no |\n' "${LEDGER_EXTRA}"
    fi
    cat <<'EOF'

## Not doing
- no change to the LiteLLM config and no new model deployment
EOF
  } >"${PLAN}"
}

# drop_section <title> - remove a `## <title>` block from the written plan, which is
# how the section tests lose one heading without rewriting the document.
drop_section() {
  local body
  body="$(awk -v want="$1" 'BEGIN{keep=1} /^## / && !/^### / { keep = ($2 != want) } keep' "${PLAN}")"
  printf '%s\n' "${body}" >"${PLAN}"
}

# add_task <row> - append a row to the fixture task table, for a test that needs a
# task the eleven-row fixture does not carry, such as the second skeptic on the panel.
add_task() {
  TASK_ROWS+=("$1")
}

# set_fleet <n> - add a Dispatch `fleet:` to the written plan. The key is optional
# and the fixture omits it, leaving the checker's own default of 24.
set_fleet() {
  local body
  body="$(awk -v val="$1" '{ print } /^- slots: / { print "- fleet: " val }' "${PLAN}")"
  printf '%s\n' "${body}" >"${PLAN}"
}

# set_spawns <id> <n> - add a `spawns:` key to one task block of the written plan.
# It is optional, so the task table carries no column for it.
set_spawns() {
  local body
  body="$(awk -v want="$1" -v val="$2" '
    /^### T[0-9]+ / { hit = ($2 == want) }
    { print }
    hit && /^- lane: / { print "- spawns: " val; hit = 0 }
  ' "${PLAN}")"
  printf '%s\n' "${body}" >"${PLAN}"
}

# set_slots <n> - rewrite the Dispatch `slots:` line. The fixture declares 4; a test
# that asks what the checker makes of a plan claiming more, or less, than the session
# really has mutates that one line rather than writing a second document.
set_slots() {
  local body
  body="$(awk -v val="$1" '/^- slots: / { print "- slots: " val; next } { print }' "${PLAN}")"
  printf '%s\n' "${body}" >"${PLAN}"
}

# drop_slots - lose the Dispatch `slots:` key entirely: the plan that names no ceiling
# and has to inherit the session's.
drop_slots() {
  local body
  body="$(awk '/^- slots: / { next } { print }' "${PLAN}")"
  printf '%s\n' "${body}" >"${PLAN}"
}

# set_writers_lane <alias> - add the optional Dispatch `writers lane:` key the skeleton
# carries and the fixture leaves out. It is anchored on `cap source:` because that line
# is Dispatch-only: a task block spells its own `- lane:` the same way, and a key landed
# in a task block is a key the checker never sees.
set_writers_lane() {
  local body
  body="$(awk -v val="$1" '{ print } /^- cap source: / { print "- writers lane: " val }' "${PLAN}")"
  printf '%s\n' "${body}" >"${PLAN}"
}

# drop_cap_source - lose the optional Dispatch `cap source:` key: the plan that typed a
# width and recorded no authority for it. It removes the very line set_writers_lane
# anchors on, so a test that wants both shapes has to add the lane before dropping this.
drop_cap_source() {
  local body
  body="$(awk '/^- cap source: / { next } { print }' "${PLAN}")"
  printf '%s\n' "${body}" >"${PLAN}"
}

# set_fleet <n> - rewrite the Dispatch `fleet:` stream ceiling. The fixture leaves it
# out, which is the shipped 24; a test that asks what the checker makes of a wave the
# boxes cannot pay types the number it wants the wave billed against. It anchors on
# `cap source:` the way `set_writers_lane` does, so the line lands inside ## Dispatch.
set_fleet() {
  local body
  body="$(awk -v val="$1" '{ print } /^- cap source: / { print "- fleet: " val }' "${PLAN}")"
  printf '%s\n' "${body}" >"${PLAN}"
}

# set_review_key <key> <ids> - rewrite the Dispatch panel line with <key> spelled as the
# plan typed it. The rulebook writes the key inside backticks, so a plan copied out of
# the prose carries them, and every wrapping has to reach the same panel floor.
set_review_key() {
  local body
  body="$(awk -v key="$1" -v ids="$2" '/^- review: / { print "- " key ": " ids; next } { print }' "${PLAN}")"
  printf '%s\n' "${body}" >"${PLAN}"
}

# drop_review - lose the Dispatch `review:` line entirely, which is the one shape the
# panel floor answers with a nudge rather than a refusal, and only over a plan that
# ships no file.
drop_review() {
  local body
  body="$(awk '/^- review: / { next } { print }' "${PLAN}")"
  printf '%s\n' "${body}" >"${PLAN}"
}

# append_dispatch <line> - add one bullet to ## Dispatch, anchored on `cap source:`
# because that line is Dispatch-only the same way `set_writers_lane` anchors on it.
append_dispatch() {
  local body
  body="$(awk -v line="$1" '{ print } /^- cap source: / { print line }' "${PLAN}")"
  printf '%s\n' "${body}" >"${PLAN}"
}

# make_plan_read_only - turn every writer in the fixture into a mapper: the one plan
# shape with no writers lane to record, since nothing it dispatches rides the pin.
make_plan_read_only() {
  local id
  for id in T01 T02 T03 T04 T05 T07 T08; do
    task_set "${id}" 4 explore
    task_set "${id}" 5 '-'
  done
  write_plan
}

# write_grok_config <line...> - put a fixture Grok Build profile at the path setup
# exports as EVO_T1_GROK_CONFIG, so the checker reads the width this test chose and
# never the ~/.grok/config.toml of the machine running the suite.
write_grok_config() {
  printf '%s\n' "$@" >"${GROK_CONFIG}"
}

# json_field <key> - one scalar of the object the last --json run printed, so an
# assertion about the two ceiling keys fits on a line.
json_field() {
  python3 -c '
import json, sys
d, _ = json.JSONDecoder().raw_decode(sys.stdin.read())
print(d[sys.argv[1]])' "$1" <<<"${output}"
}

# head_checker <dest> - a scratch copy of the checker with the session-agreement check
# cut out of it, which is that file as it stood before the check existed and is the
# pair every ceiling finding is read against. Both the function and its call have to
# go, and the strip proves it removed the name: a copy that lost nothing would let the
# pair pass by proving only that the fixture was never run.
head_checker() {
  local dest="${1}"
  awk '
    /^def check_slot_agreement\(/ { skip = 1 }
    skip && /^def / && !/^def check_slot_agreement\(/ { skip = 0 }
    !skip && $0 !~ /check_slot_agreement\(/ { print }
  ' "${CHECKER}" >"${dest}" || return 1
  [[ -s ${dest} ]] || return 1
  if grep -q 'check_slot_agreement' "${dest}"; then
    printf 'FAIL: the strip left the session-agreement check in the copy\n' >&2
    return 1
  fi
  if grep -q 'this session has' "${dest}"; then
    printf 'FAIL: the strip left a ceiling finding in the copy\n' >&2
    return 1
  fi
}

# checker_prechange <dest> <needle> <awk-filter> - a scratch copy of the checker with
# one finding's own lines taken back out of it: that file as it stood before the finding
# existed, which is the copy each finding below is read against. The needle is a string
# only that finding's code carries, so the strip has to remove it -- a copy that lost
# nothing would let the pair pass by proving only that the fixture was never run -- and
# the copy still has to parse, so a strip that gutched the file cannot answer the
# question either. The caller then runs the same plan through both copies.
checker_prechange() {
  local dest="${1}" needle="${2}" filter="${3}"
  awk "${filter}" "${CHECKER}" >"${dest}" || return 1
  [[ -s ${dest} ]] || return 1
  if cmp -s "${CHECKER}" "${dest}"; then
    printf 'FAIL: the strip removed nothing from the checker copy\n' >&2
    return 1
  fi
  if grep -qF -- "${needle}" "${dest}"; then
    printf 'FAIL: the strip left the finding in the copy: %s\n' "${needle}" >&2
    return 1
  fi
  if ! python3 -c 'import ast, sys; ast.parse(open(sys.argv[1], encoding="utf-8").read())' \
    "${dest}"; then
    printf 'FAIL: the stripped copy no longer parses\n' >&2
    return 1
  fi
}

# checker_no_lane_norm <dest> - a scratch copy of the checker that takes the value of
# `writers lane:` at face value: the two readers that fold the plan's own wrapping and
# its nothing-values out of that value are cut, and their call sites go back to the bare
# strip. That copy is the file as it stood before the tolerance, and it is the pair both
# findings below are read against. Unlike a finding's pre-change copy this one has to
# KEEP both finding texts -- the question here is what each copy refuses, not whether the
# words exist -- so the guards are that the strip removed the two readers, left the
# findings, and left a file that still parses.
checker_no_lane_norm() {
  local dest="${1}"
  awk '
    /^def declared_writer_lane\(/ || /^def lane_is_recorded\(/ { skip = 1 }
    skip && /^def / && !/^def declared_writer_lane\(/ && !/^def lane_is_recorded\(/ {
      skip = 0
    }
    !skip {
      if ($0 ~ /declared = declared_writer_lane\(dispatch\)/) {
        print "    declared = (dispatch.get(WRITERS_LANE_KEY) or \"\").strip()"
        next
      }
      if ($0 ~ /lane_is_recorded\(declared\)/) {
        gsub(/lane_is_recorded\(declared\)/, "declared")
        print
        next
      }
      print
    }
  ' "${CHECKER}" >"${dest}" || return 1
  [[ -s ${dest} ]] || return 1
  if cmp -s "${CHECKER}" "${dest}"; then
    printf 'FAIL: the strip removed nothing from the checker copy\n' >&2
    return 1
  fi
  if grep -q 'lane_is_recorded\|declared_writer_lane' "${dest}"; then
    printf 'FAIL: the strip left the lane tolerance in the copy\n' >&2
    return 1
  fi
  if ! grep -qF 'Dispatch declares writers lane:' "${dest}"; then
    printf 'FAIL: the strip took the lane findings out of the copy\n' >&2
    return 1
  fi
  if ! python3 -c 'import ast, sys; ast.parse(open(sys.argv[1], encoding="utf-8").read())' \
    "${dest}"; then
    printf 'FAIL: the stripped copy no longer parses\n' >&2
    return 1
  fi
}

# wave_refusal <n> <w> <slots> - the later-wave saturation refusal, the one sentence
# `check_level_width` answers with once a wave goes out narrower than the seats nobody is
# already holding. It is an error, so the exit code and the whole sentence are both part
# of the contract, and one builder holds it so no test retypes the tail. The wave number
# is the level's depth plus one, so the fixture's depth-1 level prints `wave 2`.
wave_refusal() {
  printf 'wave %s is %s tasks wide against %s slots; the fleet idles, so split the coarse tasks further, or say why in `narrow:`' "${1}" "${2}" "${3}"
}

# WAVE_REFUSAL - that sentence at the figures this suite's fixture earns: two tasks at
# level 1 against the fixture's four slots. The width tests assert against this string.
WAVE_REFUSAL="$(wave_refusal 2 2 4)"

# check <args...> - run the checker over the fixture plan, keeping stderr apart so a
# usage error can be told from a finding.
check() {
  run --separate-stderr python3 "${CHECKER}" "${PLAN}" "$@"
}

# report_status - fail with the whole report on the line, so a red test says why.
report_status() {
  printf 'status: %s\noutput:\n%s\nstderr:\n%s\n' "${status}" "${output}" "${stderr}"
  return 1
}

# ready_csv - the wave printed by the last --ready run, as a comma list, so an
# assertion about the whole wave fits on one line.
ready_csv() {
  local ids
  ids="$(printf '%s\n' "${output}" | grep -E '^T[0-9]+$' || true)"
  [[ -n ${ids} ]] && printf '%s' "${ids}" | paste -sd, -
}

# hdoc_open - the two characters that open a here-document, built from two halves on
# purpose: bats' preprocessor reads that digraph inside a needle as the opener of a
# real here-document and swallows every line below it, so the body's quoted
# delimiters can be pinned without ever spelling them out.
hdoc_open() {
  printf '%s%s' '<' '<'
}

# seed_interps - every terraform interpolation the seed body renders, brace-free and
# sorted, one per line. Nothing in the body spells `${` any other way, so this is the
# whole set of map keys main.tf is asked to fill.
seed_interps() {
  # One body's interpolation set; the caller names which body, because the family now
  # rides two of them and each consumes exactly its own payload key plus the logger.
  grep -oE '\$\{[A-Za-z_][A-Za-z0-9_]*\}' "${1:-${EZMP_SEED}}" | sed 's/[${}]//g' | sort -u
}

# push_payloads - the staged-payload list template_push_one refuses to push without,
# as one space-separated word list. The list is backslash-continued and its last item
# carries the `; do`, so it is split on whitespace and the terminator rather than
# deleted.
push_payloads() {
  awk '/^  for payload in \\/ { on = 1; next }
       on && /^  done$/ { exit }
       on { print }' "${REPO_ROOT}/scripts/lib/template-push.sh" |
    tr ' \t;' '\n' | tr -d '\\' | sed '/^$/d' | paste -sd' ' -
}

@test "a well-formed plan passes and the summary reports no errors" {
  check
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "eleven tasks over four lanes, wave four wide, nothing to fix" \
    "summary: 11 tasks | 4 lanes | 4 slots | wave width 4 | 0 errors, 0 warnings" \
    "${lines[0]}"
}

@test "--ready prints the tasks with no unmet need, capped at slots" {
  check --ready
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "the wave is the first four ready tasks" "T01,T02,T03,T04" "$(ready_csv)"
  assert_not_match "the task waiting on T03 was held back" '^T08$' "${output}"

  check --ready --slots 3
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "--slots is the cap on the wave" "T01,T02,T03" "$(ready_csv)"

  task_set T01 7 T07
  write_plan
  check --ready
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "T01 left the wave while T07 was open" "T02,T03,T04,T05" "$(ready_csv)"

  LEDGER_DONE="T07"
  write_plan
  check --ready
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "T01 re-entered the wave once T07 was done" "T01,T02,T03,T04" "$(ready_csv)"
}

@test "--json emits parseable JSON carrying ready, errors and warnings" {
  check --json
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "stdout parsed as JSON and carried the three finding keys" "True" \
    "$(python3 -c '
import json, sys
d = json.loads(sys.stdin.read())
print(all(k in d for k in ("ready", "errors", "warnings")))' <<<"${output}")"
  assert_eq "the keys held the wave and an empty finding list" "T01,T02,T03,T04|" \
    "$(python3 -c '
import json, sys
d = json.loads(sys.stdin.read())
print(",".join(d["ready"]) + "|" + ",".join(d["errors"]))' <<<"${output}")"
}

@test "--ready --json keeps the id list and carries the mirror's numbers in the object" {
  # --ready is the dispatcher's call and --json is the dispatcher's input, so the two
  # flags together have to answer all three questions a wave is built from: which ids
  # go out, how many were ready, and what the wave costs the fleet. Under --json both
  # the id list and the `ready: | wave: | slots:` and `cost:` lines used to vanish, so
  # the parent driving a run off JSON had no number left to quote into its dispatch
  # note. The same figures now ride in the object and the ids follow it on stdout -
  # nothing human, because stdout is what gets piped.
  LEDGER_STATE="T06=running"
  write_plan
  set_spawns T06 7
  check --ready --json --slots 8
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "the object carried ready_count, wave, and cost beside the wave" \
    "6|6|14|6|8|24" \
    "$(python3 -c '
import json, sys
d, _ = json.JSONDecoder().raw_decode(sys.stdin.read())
print("|".join(str(d[k]) for k in
      ("ready_count", "wave", "cost", "wave_streams", "in_flight", "fleet")))' <<<"${output}")"
  assert_eq "the id list survived on stdout beside the object" \
    "T01,T02,T03,T04,T05,T07" \
    "$(printf '%s\n' "${output}" | grep -E '^T[0-9]+$' | paste -sd, -)"
  assert_not_match "and no human line leaked into the piped stdout" \
    'ready: [0-9]+ \| wave:|cost: [0-9]+ streams' "${output}"

  check --json --slots 8
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "without --ready stdout stayed the object alone" "" \
    "$(printf '%s\n' "${output}" | grep -E '^T[0-9]+$' | paste -sd, -)"
}

@test "a plan without the ez-micro-plan v1 marker is refused" {
  sed -i 's/ez-micro-plan v1/working draft/' "${PLAN}"
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the missing marker was named" 'ez-micro-plan v1` marker' "${output}"
}

@test "a plan with no ## Ledger section names the section" {
  drop_section Ledger
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the missing section was named" 'missing `## Ledger` section' "${output}"
}

@test "a task block missing a required key names the task and the key" {
  task_set T04 9 ""
  write_plan
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the task named itself" 'error: T04 is missing' "${output}"
  assert_match "and so did the key it lost" 'T04 is missing done' "${output}"
  assert_not_match "the clean tasks were not blamed" 'T01 is missing' "${output}"
}

@test "two ready tasks owning the same path are refused" {
  task_set T04 5 "$(task_get T02 5)"
  write_plan
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "both ids and the shared path were named" \
    'T02 and T04 both own scripts/lib/search-cache.sh and no dependency orders them' "${output}"
}

@test "the same two tasks are legal once a need orders them" {
  task_set T04 5 "$(task_get T02 5)"
  task_set T04 7 T02
  write_plan
  check
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "the shared path was no longer a collision" 'both own' "${output}"
  assert_eq "the plan dispatched clean" \
    "summary: 11 tasks | 4 lanes | 4 slots | wave width 4 | 0 errors, 0 warnings" \
    "${lines[0]}"
}

@test "an owns: spelled as a window or as ./ is the same file its twin owns" {
  # `reads:` loses its `:1-40` before anything asks what a task touches, and `owns:` did
  # not, so a plan whose second block wrote `a.py:1-40` or `./a.py` beside a first
  # block's `a.py` carried no collision at all and two children went out to write one
  # file. Both spellings now collapse onto the entry the plainly written pair already
  # produced, and the collision names both ids the way it always did.
  local pre plain
  pre="$(make_scratch)/plan_check_pre.py"
  plain="$(task_get T02 5)"
  task_set T04 5 "${plain}:1-40"
  write_plan
  checker_prechange "${pre}" 'os.path.normpath(strip_line_range(entry))' \
    '{ gsub(/os\.path\.normpath\(strip_line_range\(entry\)\)/, "entry") } { print }' || return 1

  run --separate-stderr python3 "${pre}" "${PLAN}"
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "the checker before the fix saw two different files" \
    'both own' "${output}"
  task_set T04 5 "${plain}"
  write_plan
  run --separate-stderr python3 "${pre}" "${PLAN}"
  [[ ${status} -eq 1 ]] || report_status
  assert_match "while that same copy still caught the plainly spelled pair" \
    'T02 and T04 both own scripts/lib/search-cache.sh and no dependency orders them' "${output}"

  task_set T04 5 "${plain}:1-40"
  write_plan
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "this checker names both ids and the one file behind both spellings" \
    'T02 and T04 both own scripts/lib/search-cache.sh and no dependency orders them' "${output}"

  task_set T04 5 "./${plain}"
  write_plan
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "and the dot-relative spelling is that file too" \
    'T02 and T04 both own scripts/lib/search-cache.sh and no dependency orders them' "${output}"

  task_set T04 5 'tests/bats/search.bats'
  write_plan
  check
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "two paths that really differ are still no collision" 'both own' "${output}"
}

@test "a dependency cycle is refused" {
  task_set T02 7 T03
  task_set T03 7 T02
  write_plan
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the cycle was named by the tasks it runs through" \
    'error: dependency cycle through T[0-9]+' "${output}"
}

@test "a needs: naming an unknown task is refused" {
  task_set T05 7 T99
  write_plan
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the unknown id was named" 'T05 needs unknown task T99' "${output}"
}

@test "calls above 25 fails, 16 to 25 warns, and --strict makes the warning fail" {
  task_set T01 8 40
  write_plan
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the over-budget task was refused" 'T01 budgets 40 calls; split it \(max 25\)' "${output}"

  task_set T01 8 20
  write_plan
  check
  [[ ${status} -eq 0 ]] || report_status
  assert_match "the soft cap warned instead of refusing" \
    'warning: T01 budgets 20 calls; a micro task is 15 or fewer' "${output}"

  check --strict
  [[ ${status} -eq 1 ]] || report_status
  assert_match "strict mode turned the lone warning into a failure" \
    '0 errors, 1 warnings' "${output}"
}

@test "an explore task that owns a file is refused" {
  task_set T06 5 scripts/lib/search-map.sh
  write_plan
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the read-only role and its file were named" \
    'T06 is explore but owns scripts/lib/search-map.sh' "${output}"
}

@test "a first wave narrower than the slots is refused as an idling fleet" {
  task_set T02 7 T01
  task_set T03 7 T01
  task_set T04 7 T01
  task_set T05 7 T01
  write_plan
  check --slots 8
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the narrow wave and the idle fleet were named" \
    'wave 1 is 3 tasks wide against 8 slots; the fleet idles' "${output}"
}

@test "the opening-wave waiver is honoured by the dispatch path too" {
  # `narrow waves ok:` is the plan's own reason for a wave it knows is narrow, and the
  # level forecast already honoured it. The dispatch path is the one a parent cannot
  # route around -- it is where the wave comes from -- so a refusal there makes the
  # recorded reason useless at the moment it is needed. Three shapes: no key refuses, a
  # placeholder refuses, a real reason lets the very same `--ready` wave out.
  local pre
  pre="$(make_scratch)/plan_check_no_opening_waiver.py"
  checker_prechange "${pre}" 'and not opening_waived' \
    '{ gsub(/and not opening_waived/, "") }
     { print }' || return 1
  task_set T02 7 T01
  task_set T03 7 T01
  task_set T04 7 T01
  task_set T05 7 T01
  write_plan

  check --ready --slots 8
  [[ ${status} -eq 1 ]] || report_status
  assert_match "with no reason on the page the narrow opening wave was refused" \
    'wave 1 is 3 tasks wide against 8 slots; the fleet idles' "${output}"

  NARROW_OK="none"
  write_plan
  check --ready --slots 8
  [[ ${status} -eq 1 ]] || report_status
  assert_match "a placeholder after the colon waived nothing" \
    'wave 1 is 3 tasks wide against 8 slots' "${output}"

  NARROW_OK="the four cache tasks are one file each and cannot split further"
  write_plan
  run --separate-stderr python3 "${pre}" "${PLAN}" --ready --slots 8
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the checker before the fix refused the dispatch it had justified" \
    'wave 1 is 3 tasks wide against 8 slots' "${output}"

  check --ready --slots 8
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "the recorded reason silenced the opening-wave refusal" 'wave 1 is' "${output}"
  assert_eq "and the dispatch still printed its wave" "T01,T06,T07" "$(ready_csv)"
  assert_match "the level forecast read the same reason the same way" \
    '0 errors, 0 warnings' "${output}"
}

@test "a plan mid-run is not asked to re-prove the opening wave it already ran" {
  # The gate above fires at the one moment its answer changes what gets dispatched:
  # before wave 1. A parent driving a run re-runs --ready after every landing, and by
  # the review stage the only tasks left are the panel, each needing every producer,
  # so an empty opening wave is the shape of a correct late dispatch. Refusing it
  # there makes the dispatch tool report an error at the exact step that needs a
  # clean answer, and teaches a parent to distrust or skip the gate.
  LEDGER_DONE="T01 T02 T03 T04 T05 T06 T07 T08"
  write_plan
  check --ready
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "the panel is the wave" "T09,T20,T21" "$(ready_csv)"
  assert_not_match "the opening wave was left alone" 'wave 1 is' "${output}"
}

@test "the three required skeptics never count against the opening wave's width" {
  # The rulebook makes the panel mandatory and the same checker demands that wave 1 fill
  # the session's slots. A skeptic needs every producer, so no split could ever have put
  # one in the opening wave: counting the twelve producers *and* the three panel seats
  # against the twelve seats a 15-slot session can fill refused the panel out of the
  # checker that requires it, while the identical plan with no `review:` key at all read
  # clean. The pair is one document through the checker and through the same file with
  # the panel exclusion taken back out of it.
  local pre
  pre="$(make_scratch)/plan_check_no_panel_width.py"
  checker_prechange "${pre}" '        panel = panel_ids(dispatch)' \
    '{ if ($0 == "        panel = panel_ids(dispatch)") print "        panel = set()"; else print }' \
    || return 1
  task_set T08 7 none
  add_task "T10|cover the suggester in tests/bats/search-suggest.bats|tests|general-purpose|tests/bats/search-suggest.bats|L0, L1-tests|none|9|\`bazelisk test //tests:bats_search_suggest_test\`|results/T10.md"
  add_task "T11|cover the suggester cache in tests/bats/search-suggest-cache.bats|tests|general-purpose|tests/bats/search-suggest-cache.bats|L0, L1-tests|none|9|\`bazelisk test //tests:bats_search_suggest_cache_test\`|results/T11.md"
  add_task "T12|cover the suggester lane in tests/bats/search-suggest-lane.bats|tests|general-purpose|tests/bats/search-suggest-lane.bats|L0, L1-tests|none|9|\`bazelisk test //tests:bats_search_suggest_lane_test\`|results/T12.md"
  add_task "T13|cover the suggester ranker in tests/bats/search-suggest-rank.bats|tests|general-purpose|tests/bats/search-suggest-rank.bats|L0, L1-tests|none|9|\`bazelisk test //tests:bats_search_suggest_rank_test\`|results/T13.md"
  panel_needs "T01, T02, T03, T04, T05, T06, T07, T08, T10, T11, T12, T13"
  write_plan
  set_slots 15

  check --ready
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "the panel seats were not charged to the opening wave" 'wave 1 is' "${output}"
  assert_match "twelve producers and their panel checked clean at fifteen slots" \
    'summary: 15 tasks \| 4 lanes \| 15 slots \| wave width 12 \| 0 errors, 0 warnings' "${output}"

  run --separate-stderr python3 "${pre}" "${PLAN}" --ready
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the same plan counted the panel on the wave before the exclusion" \
    'wave 1 is 12 tasks wide against 15 slots' "${output}"
}

@test "a wave that already paid the fleet is pointed at the waiver, not at a split" {
  # `fill_wave` bounded at "fleet" is the wave going out with the fleet's last stream
  # spent and slots still free, every child in it already costing one stream. No finer
  # split buys a stream the boxes do not have, so the refusal names the one thing the
  # plan can still type; the same plan with streams still free owes the split it always
  # owed, and both readings say where a legitimately narrow wave is cleared.
  local row
  for row in T10 T11 T12; do
    add_task "${row}|cover the second-level reader in tests/bats/search-${row,,}.bats|tests|general-purpose|tests/bats/search-${row,,}.bats|L0, L1-tests|T01|9|\`bazelisk test //tests:bats_search_${row,,}_test\`|results/${row}.md"
  done
  panel_needs "T01, T02, T03, T04, T05, T06, T07, T08, T10, T11, T12"
  write_plan
  set_slots 8
  set_fleet 6

  check --ready
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the paid wave was told what it can still do" \
    'wave 1 is 7 tasks wide against 8 slots; the wave already pays every stream the fleet holds, so say why in `narrow waves ok:`' "${output}"
  assert_not_match "and was not sent to split what nothing can split" \
    'split the coarse tasks further' "${output}"

  write_plan
  set_slots 8
  check --ready
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the same wave with streams still free still owes the split" \
    'wave 1 is 7 tasks wide against 8 slots; the fleet idles, so split the coarse tasks further, or say why in `narrow waves ok:`' "${output}"
  assert_not_match "and did not borrow the paid wave's reading" \
    'already pays every stream' "${output}"
}

@test "every way a plan types the review key reaches the three-angle floor" {
  # The rulebook writes the key as `review:`, so a plan copied out of that prose brings
  # the wrapping with it. A reader that matched only the bare lowercase spelling lost the
  # line and the plan reported zero errors with a one-angle panel: the mandatory phase
  # stopped being mandatory in silence. Every wrapping now reaches the same floor, and
  # the plain spelling is read exactly as it always was.
  local spelling
  local spelling
  for spelling in 'review' '`review`' 'Review' '**review**' '"review"'; do
    write_plan
    set_review_key "${spelling}" "T09"
    check
    [[ ${status} -eq 1 ]] || report_status
    assert_match "the ${spelling} key still refused a one-angle panel" \
      'error: Dispatch `review:` names 1 angle \(T09\); a panel is 3 angles' "${output}"
  done
  for spelling in 'review' '`review`' 'Review' '**review**' '"review"'; do
    write_plan
    set_review_key "${spelling}" "T09, T20, T21"
    check
    [[ ${status} -eq 0 ]] || report_status
    assert_match "the ${spelling} key with three angles checked clean" \
      '0 errors, 0 warnings' "${output}"
  done
}

@test "a Dispatch sentence is not the panel key and the panel key is not a sentence" {
  # The key is bounded to the words the checker reads, so a prose bullet that happens to
  # carry a colon cannot name the panel into being or take it away -- and a plan whose
  # only mention of its skeptics is a sentence has no panel, which the floor refuses
  # rather than waves at.
  append_dispatch '- Review notes: T09, T20, T21 each re-run the producers done checks'
  check
  [[ ${status} -eq 0 ]] || report_status
  assert_match "the prose bullet left the named panel alone" \
    '0 errors, 0 warnings' "${output}"

  drop_review
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "a plan whose skeptics live only in prose has no panel" \
    'error: Dispatch names no `review:` task' "${output}"
  assert_not_match "and the sentence did not stand in for the key" \
    '0 errors, 0 warnings' "${output}"
}

@test "a task naming a lane ## Lanes does not list is refused" {
  task_set T05 3 docs
  write_plan
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the unknown lane was named" \
    'T05 names lane docs, which ## Lanes does not list' "${output}"
}

@test "an empty ## Lanes roster is refused and still binds every task's lane:" {
  # The lane rule read `if lane and lanes and lane not in lanes`, so a plan whose
  # `## Lanes` table had lost every row compared nothing at all: every task went on
  # naming a lane, the dispatcher went looking for a lane brief no roster names, and the
  # report stayed silent about both. An empty roster is a finding in its own right now,
  # and the comparison runs whether or not the roster holds anything.
  local body pre
  pre="$(make_scratch)/plan_check_pre.py"
  task_set T05 3 docs
  write_plan
  body="$(awk '
    /^## / { in_lanes = ($0 == "## Lanes") }
    in_lanes && /^\|/ { next }
    { print }
  ' "${PLAN}")"
  printf '%s\n' "${body}" >"${PLAN}"

  checker_prechange "${pre}" '## Lanes lists no lane' \
    '/^    if not lanes:$/,/## Lanes lists no lane/ { next }
     { gsub(/if lane and lane not in lanes:/, "if lane and lanes and lane not in lanes:") }
     { print }' || return 1
  run --separate-stderr python3 "${pre}" "${PLAN}"
  [[ ${status} -eq 0 ]] || report_status
  assert_match "the fixture left that checker no roster to read" '0 lanes' "${output}"
  assert_not_match "and it let the task name a lane nothing lists" 'names lane docs' "${output}"
  assert_not_match "while the empty roster itself raised no finding" '## Lanes' "${output}"

  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "this checker refuses a roster with nothing in it" \
    '## Lanes lists no lane' "${output}"
  assert_match "and refuses the task that named a lane outside it" \
    'T05 names lane docs, which ## Lanes does not list' "${output}"
  assert_match "naming every other task against the same empty roster" \
    'T01 names lane src, which ## Lanes does not list' "${output}"
}

@test "a lane brief missing from disk is refused, and --no-files lets it through" {
  rm "${PLAN_DIR}/ctx/L1-tests.md"
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the missing brief was named" \
    'lane tests names brief ctx/L1-tests.md, which is missing' "${output}"

  check --no-files
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "with the disk out of it the plan is dispatchable" \
    "summary: 11 tasks | 4 lanes | 4 slots | wave width 4 | 0 errors, 0 warnings" \
    "${lines[0]}"
}

@test "a ledger row with no task block, and a task with no row, are both refused" {
  LEDGER_EXTRA="T99"
  LEDGER_SKIP="T05"
  write_plan
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the orphan row was named" 'ledger row T99 has no task block' "${output}"
  assert_match "the unrowed task was named" 'T05 has no ledger row' "${output}"
}

@test "a ledger state the checker does not know is refused, not read as not placed" {
  # `spawned` and `complete` are what a parent types when it is thinking out loud about
  # a wave it just sent. Neither is in the checker's vocabulary, and both used to read
  # as an unplaced row: the dispatched child went back into the wave with its streams
  # counted a second time, the finished producer was handed back to be spawned again,
  # its dependents stayed blocked forever, and the whole run still reported `0 errors,
  # 0 warnings`. A state nobody can look up has no defined meaning, so the row is a
  # refusal that names the task, the spelling it got, and the states that mean something.
  LEDGER_STATE="T01=spawned"
  write_plan
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the row, its state, and the states it accepts were all named" \
    "ledger row T01 has state 'spawned'; it accepts ready, running, done, failed, blocked, skipped" \
    "${output}"
  assert_match "the tally made it a refusal, not a note" '1 errors, 0 warnings' "${output}"

  LEDGER_STATE="T03=complete"
  write_plan
  check --ready
  [[ ${status} -eq 1 ]] || report_status
  assert_match "a finished-looking state is refused rather than dispatched again" \
    "ledger row T03 has state 'complete'; it accepts ready, running, done" "${output}"
  assert_match "the tally counted it as the error it is" '1 errors, 0 warnings' "${output}"
}

@test "a task the Ledger lists twice is refused and its first row keeps its word" {
  # One row per id is what makes the Ledger the record of the run. A second row for the
  # same task overwrote the first in silence, so `| T01 | done |` followed by
  # `| T01 | ready |` read as an unplaced row: the landed child went back into the wave
  # to be spawned again with its streams counted a second time, and the run printed
  # nothing about the row it had just read twice. The refusal names the id and both
  # states it was given, and the first row wins as a duplicated task block's first
  # block wins.
  local body pre
  pre="$(make_scratch)/plan_check_pre.py"
  LEDGER_DONE="T01"
  write_plan
  body="$(awk '
    { print }
    /^\| T01 \| done \|/ && !again {
      print "| T01 | ready | - | - | - | no |"
      again = 1
    }
  ' "${PLAN}")"
  printf '%s\n' "${body}" >"${PLAN}"
  assert_eq "the Ledger really does carry that task twice" "2" "$(grep -c '^| T01 |' "${PLAN}")"

  checker_prechange "${pre}" 'is listed twice' \
    '/if task_id in states:/,/continue$/ { next } { print }' || return 1
  run --separate-stderr python3 "${pre}" "${PLAN}" --ready
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "the checker before the fix complained about neither row" \
    'listed twice' "${output}"
  assert_eq "and the task it had marked done went back out for another spawn" \
    "T01,T02,T03,T04" "$(ready_csv)"

  check --ready
  [[ ${status} -eq 1 ]] || report_status
  assert_match "this checker refuses the second row by its id and both states" \
    "ledger row T01 is listed twice, as 'done' and then 'ready'" "${output}"
  assert_match "the tally counted it as the error it is" '1 errors, 0 warnings' "${output}"
  assert_not_match "and the landed task stayed landed" 'T01' "$(ready_csv)"
}

@test "a missing plan path is a usage error on stderr" {
  run --separate-stderr python3 "${CHECKER}" "${ROOT}/.grok/plans/not-here/plan.md"
  [[ ${status} -eq 2 ]] || report_status
  assert_match "the error line went to stderr" '^error: no plan at ' "${stderr}"
  assert_eq "stdout stayed empty" "" "${output}"
}

@test "a repo file a task reads that is not in the checkout warns without failing" {
  task_set T04 6 "L0, L1-tests, scripts/lib/spark.sh:40-75"
  write_plan
  check
  [[ ${status} -eq 0 ]] || report_status
  assert_match "the unread file was named with its range" \
    'warning: T04 reads scripts/lib/spark.sh:40-75, which is not in the checkout' "${output}"
  # The findings print before the tally, so the one warning occupies the first line.
  assert_eq "one warning, no errors" \
    "summary: 11 tasks | 4 lanes | 4 slots | wave width 4 | 0 errors, 1 warnings" \
    "${lines[1]}"
}

@test "a task that skips the L0 contract is warned about by name" {
  # The layering only holds if every child reads the shared contract: L0 carries
  # the seams two children must agree on, so a task dispatched without it is a
  # task that will invent its own spelling of one.
  task_set T01 6 "L1-src"
  write_plan
  check
  [[ ${status} -eq 0 ]] || report_status
  assert_match "the contract-less task was named" \
    'warning: T01 reads no L0' "${output}"
  check --strict
  [[ ${status} -eq 1 ]] || report_status
}

@test "a review task that owns nothing and needs every producer is clean" {
  # The fixture's Dispatch names T09 as the skeptic: read-only, and it needs all
  # eight other tasks. The gate stays silent on that, and the wave is what it was
  # before the key existed, with the skeptic held back behind its producers.
  check --ready
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "the named skeptic raised no finding" \
    'review task|reviews but|no .review:. task' "${output}"
  assert_eq "the review key does not disturb the wave" "T01,T02,T03,T04" "$(ready_csv)"
  assert_not_match "the skeptic waited for the producers" '^T09$' "${output}"
}

@test "a review task that owns a file is refused" {
  # A skeptic that ships a file reviews its own work, which is the one thing the
  # key exists to prevent; the role moves with it so only the review rule fires.
  task_set T09 4 general-purpose
  task_set T09 5 scripts/lib/search-review.sh
  write_plan
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the skeptic and the file it ships were named" \
    'T09 is the review task but owns scripts/lib/search-review.sh' "${output}"
}

@test "a review task that skips a file-owning task is refused" {
  # The skeptic re-runs each producer's own done command, so a producer it never
  # waits for is a producer nobody but its own author checked.
  task_set T09 7 "T01, T02, T03, T05, T06, T07, T08"
  write_plan
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the skipped producer and its file were named" \
    'T09 reviews but does not need T04, which owns tests/bats/search.bats' "${output}"
  assert_not_match "a producer it does wait for was not blamed" 'does not need T01' "${output}"
}

@test "a fix-up task may sit behind the reviewer instead of before it" {
  # T05 here is the repair task that acts on the skeptic's findings: the reviewer
  # cannot wait on a task that waits on it, so a producer needing the reviewer
  # drops out of the set the reviewer has to cover.
  task_set T09 7 "T01, T02, T03, T04, T06, T07, T08"
  task_set T05 7 T09
  write_plan
  check
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "the fix-up task was not demanded of the reviewer" \
    'reviews but does not need T05' "${output}"
}

@test "a producer that lists the reviewer in needs twice is refused" {
  task_set T09 7 "T01, T02, T03, T04, T06, T07, T08"
  task_set T05 7 "T09, T09"
  write_plan
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the doubled need was named by its task" \
    'T05 lists T09 in needs twice' "${output}"
}

@test "a review task the plan does not define is refused" {
  # Two real angles ride along so the unknown id is the plan's only finding: a panel
  # of one would be refused by the floor before this message could be read.
  REVIEW="T77, T09, T20"
  write_plan
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the unknown skeptic id was named" \
    'Dispatch reviews with T77, which ## Tasks does not define' "${output}"
}

@test "a plan with no review: key still passes and warns instead" {
  # The nudge survives for the one plan it was always a nudge about: the plan that
  # ships no file, where no producer's own done check is left un-re-run. So this
  # empties the key over an all-mapper fixture -- naming a panel here would drop the
  # subject of the test and leave the warn branch unpinned. The plan that does ship
  # files is refused for the same absence, and tests/python/test_skill_helpers.py
  # pins that branch beside this one.
  REVIEW=""
  make_plan_read_only
  check
  [[ ${status} -eq 0 ]] || report_status
  assert_match "the missing skeptic was named" \
    'warning: Dispatch names no .review:. task' "${output}"
  # The findings print before the tally, so the one warning occupies the first line.
  assert_eq "one warning, no errors" \
    "summary: 11 tasks | 4 lanes | 4 slots | wave width 4 | 0 errors, 1 warnings" \
    "${lines[1]}"

  check --strict
  [[ ${status} -eq 1 ]] || report_status
}

@test "a review panel narrower than three angles is refused" {
  # The review phase is a wave of skeptics dispatched in one turn, and a panel is what
  # makes it independent: one skeptic over a whole tree re-reads its own reading, which
  # is the review that never really happens. Two angles is the shape a parent reaches
  # for when it names the skeptic it wrote plus a spare, so it is the shape refused --
  # and the pair below shows the checker before the floor let it through clean.
  local pre
  pre="$(make_scratch)/plan_check_no_panel.py"
  checker_prechange "${pre}" 'REVIEW_PANEL_MIN' \
    '/REVIEW_PANEL_MIN = / { next }
     /if len\(angles\) < REVIEW_PANEL_MIN:/ { skip = 1; next }
     skip == 1 && /REVIEW_PANEL_MIN\)/ { skip = 2; next }
     skip == 2 && /^[[:space:]]*\)[[:space:]]*$/ { skip = 0; next }
     skip { next }
     { print }' || return 1
  REVIEW="T09, T20"
  write_plan
  run --separate-stderr python3 "${pre}" "${PLAN}"
  [[ ${status} -eq 0 ]] || report_status
  assert_match "the same two-angle plan was clean before the floor" \
    '0 errors, 0 warnings' "${output}"

  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the thin panel was refused with the ids it named" \
    'error: Dispatch `review:` names 2 angles \(T09, T20\); a panel is 3 angles' "${output}"

  # One angle is the same refusal, and a single id repeated three times is still one
  # angle: the rule counts skeptics, not commas.
  REVIEW="T09, T09, T09"
  write_plan
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "a skeptic named three times is one angle" \
    'names 1 angle \(T09\)' "${output}"
}

@test "a panel of three angles or more is accepted" {
  # The floor is a floor: three is the default fixture, so this adds a fourth skeptic
  # and asks that the extra angle earn no finding of its own. Each named skeptic is
  # still held to the reviewer rules, and none of them enters the wave ahead of its
  # producers.
  add_task "T10|re-run every producer's own done check|review|explore|-|L0, L1-review|T01, T02, T03, T04, T05, T06, T07, T08|12|results/T10.md quotes each producer's own done command and its result|results/T10.md"
  REVIEW="T09, T20, T21, T10"
  write_plan
  check
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "twelve tasks over four lanes, four skeptics accepted" \
    "summary: 12 tasks | 4 lanes | 4 slots | wave width 4 | 0 errors, 0 warnings" \
    "${lines[0]}"

  check --ready
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "the panel waits behind its producers, so the wave is what it was" \
    "T01,T02,T03,T04" "$(ready_csv)"
  assert_not_match "no skeptic entered the wave" 'T09|T10|T20|T21' "${output}"
}

@test "a panel reviewer that skips a file-owning task is refused" {
  # A skeptic is only as good as its needs list: T10 that never waits on T04 never
  # re-runs T04's own done check, which leaves a hole in the panel. T20 is named too,
  # so the panel is three angles and the gap is the plan's only finding.
  add_task "T10|break the change from the adversary angle|review|explore|-|L0, L1-review|T01, T02, T03, T05, T06, T07, T08|12|results/T10.md quotes each producer's own done command and its result|results/T10.md"
  REVIEW="T09, T10, T20"
  write_plan
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the panel gap and the file behind it were named" \
    'T10 reviews but does not need T04, which owns tests/bats/search.bats' "${output}"
  assert_not_match "the skeptic that waits on every producer was not blamed" \
    'T09 reviews but does not need' "${output}"
}

@test "a task that spawns children while owning a file is refused" {
  # A spawner hands its streams to its children, so it is not also a writer: T01 owns
  # scripts/lib/search.sh and fans out three children on top of itself.
  set_spawns T01 3
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the spawner and the file it also ships were named" \
    'T01 spawns 3 children but owns scripts/lib/search.sh; a spawner ships nothing' "${output}"
  assert_not_match "its own fan-out still fitted the fleet" 'the fleet holds' "${output}"
}

@test "a task with a non-numeric spawns value is refused" {
  # `spawns:` is a bare count, because the tree budget adds it up; unreadable text
  # cannot be priced, and it is not silently read as zero either.
  set_spawns T01 many
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the task and the value it could not read were named" \
    "T01 spawns 'many' is not a number" "${output}"
  assert_not_match "an unreadable count is not also charged as a spawner" \
    'a spawner ships nothing' "${output}"
}

@test "a task whose own fan-out exceeds the fleet is refused" {
  # One task and its children have to fit the stream ceiling the Dispatch names, or a
  # box answers NoRoom. T06 maps read-only and spawns as many children as the fleet.
  set_fleet 6
  set_spawns T06 6
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the single fan-out wider than the fleet was named" \
    'T06 and its 6 children need 7 streams; the fleet holds 6' "${output}"
}

@test "the opening wave is billed at the wave the dispatcher builds" {
  # The price in the refusal has to be the price on the cost line, because the parent
  # quotes both. Summing the declared task blocks charged this plan 11 streams while
  # the very same run dispatched two children for 6 and printed `cost: 6 streams of 6`
  # -- and the five writers the wave never reached, its streams already spent, were
  # charged to it as well. One fill_wave over the same candidates answers both
  # questions from the same arithmetic the dispatcher and the forecast use.
  move_task_first T06
  write_plan
  set_fleet 6
  set_spawns T06 4
  check --ready --slots 7
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the opening wave was priced at what the dispatcher would send" \
    'wave 1 costs 6 streams against a fleet of 6; a spawner pays for its children' "${output}"
  assert_match "and the same run priced the dispatched wave at the same number" \
    'cost: 6 streams of 6' "${stderr}"
  assert_eq "the wave is the mapper and the one writer that fit beside it" \
    "T06,T01" "$(ready_csv)"
}

@test "the opening-wave stream bill does not move with the order of the task blocks" {
  # Whether the fleet can pay for the first wave is a property of the plan, not of the
  # order its `### T<nn>` blocks were typed. Billing the first `--slots` *blocks* made
  # the identical wave -- four one-stream writers at 4 of 5 -- owe 8 streams in one
  # order and nothing in the other, because the heavy mapper the dispatcher skipped
  # still sat inside the first four blocks. The two runs below differ by one row moved,
  # so anything but an order-independent verdict shows up as a mismatch here.
  set_fleet 5
  set_spawns T06 4
  check --ready --slots 4
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "the heavy mapper sat past the four blocks the old bill summed" \
    "T01,T02,T03,T04" "$(ready_csv)"
  assert_match "and the wave cost four of the five streams it has" \
    'cost: 4 streams of 5' "${stderr}"

  move_task_first T06
  move_task_first T01
  write_plan
  set_fleet 5
  set_spawns T06 4
  check --ready --slots 4
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "the same wave, with the mapper typed second instead of sixth" \
    "T01,T02,T03,T04" "$(ready_csv)"
  assert_match "priced exactly as it was before the reorder" \
    'cost: 4 streams of 5' "${stderr}"
  assert_not_match "and charging the wave it skipped is not a finding any more" \
    'wave 1 costs' "${output}"
}

@test "the wave-1 stream budget speaks before wave 1 and goes quiet once that wave ran" {
  # The budget is a pre-dispatch question: it refuses the split while the split can
  # still be re-cut. Once the Ledger has moved, the wave that paid those streams has
  # already gone out, and re-billing it refused a mid-run plan for a cost it no longer
  # pays -- which is worse than noise, because the parent drives the run with `--ready`
  # and every call after wave 1 came back an error. It speaks on the same `started`
  # flag the width rule already uses, so both pre-dispatch rules go quiet together.
  move_task_first T06
  write_plan
  set_fleet 5
  set_spawns T06 3
  check --slots 3
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the over-cost opening wave was refused before any dispatch" \
    'wave 1 costs 5 streams against a fleet of 5; a spawner pays for its children' "${output}"

  LEDGER_DONE="T06 T01"
  write_plan
  set_fleet 5
  set_spawns T06 3
  check --ready --slots 3
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "the wave the parent can still send came out usable" \
    "T02,T03,T04" "$(ready_csv)"
  assert_not_match "one landed pair did not keep the bill open" \
    'wave 1 costs' "${output}"
}

@test "a plan that fills every slot with one-stream tasks stays dispatchable" {
  # The opening wave is priced at what one parent can hold in flight, so a plan of
  # one-stream tasks whose slot count equals the fleet is the shape the width gate
  # asks for. Charging it for every declared task refused a plan the checker then
  # dispatched at full width, and a parent handed that error re-cuts a good split.
  local i
  for i in 10 11 12 13 14 15 16 17; do
    add_task "T${i}|map the search surface from angle ${i}|map|explore|-|L0, L1-map|none|7|ctx/L1-map.md names the angle|results/T${i}.md"
  done
  write_plan
  set_fleet 24
  check --ready --slots 15
  [[ ${status} -eq 0 ]] || report_status
  assert_match "the wave filled every slot at one stream each" \
    'cost: 15 streams of 24' "${stderr}"
  assert_not_match "the fleet was never asked to hold more than it owns" \
    'streams against a fleet of 24' "${output}"
}

@test "a panel written with spaces instead of commas still reads as a panel" {
  # `review:` is documented as a comma or space separated list, and a checker that
  # reads only one separator turns "T09 T20 T21" into a single unknown id: the plan
  # still looks like a review wave to the parent while the skeptic never got a panel,
  # and the three-angle floor would read that one id as a one-angle panel.
  REVIEW="T09 T20 T21"
  write_plan
  check
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "all three skeptics were taken as panel members" \
    "summary: 11 tasks | 4 lanes | 4 slots | wave width 4 | 0 errors, 0 warnings" \
    "${lines[0]}"
}

@test "--ready lets a cheap task past one too heavy for the fleet" {
  # The stream cap keeps a wave inside the fleet; it is not a stop sign for the tasks
  # behind the heavy one. T06's fan-out will not fit beside five writers, and the doc
  # task after it still fits the stream that stays free -- stopping there would idle
  # it, which is the whole cost this change set out to remove.
  set_fleet 6
  set_spawns T06 4
  check --ready --slots 7
  [[ ${status} -eq 0 ]] || report_status
  assert_match "the wave that went out spent the fleet to its last stream" \
    'cost: 6 streams of 6' "${stderr}"
  assert_not_match "and a wave the fleet fills is not billed for the mapper it skipped" \
    'wave 1 costs' "${output}"
  assert_eq "the heavy mapper did not withhold the doc task behind it" \
    "T01,T02,T03,T04,T05,T07" "$(ready_csv)"
}

@test "--ready holds a spawning wave back at the fleet total and prices it on stderr" {
  # Two budgets that are not the same number: six slots would hold six of the parent's
  # own children, but T01 pays three streams for itself plus two children, so against a
  # fleet of five the wave stops at three. Stdout stays the bare id list a parent pipes.
  set_fleet 5
  set_spawns T01 2
  check --ready --slots 6
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the wave-1 cost against the fleet was reported" \
    'wave 1 costs 5 streams against a fleet of 5; a spawner pays for its children' "${output}"
  assert_eq "the cost cap cut the wave below the six slots" "T01,T02,T03" "$(ready_csv)"
  assert_match "the wave price went to stderr" 'cost: 5 streams of 5' "${stderr}"
  assert_not_match "stdout stayed the bare id list" 'cost: [0-9]+ streams' "${output}"
}

@test "a plan with no spawns key anywhere still caps the wave at slots and prints no error" {
  # The no-regression case: with no spawner in the plan every task costs one stream, so
  # against the default fleet of 24 the count cap is what stops the wave, as it did
  # before the cost cap existed.
  check --ready --slots 6
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "the wave stopped at the slot count, not the fleet" \
    "T01,T02,T03,T04,T05,T06" "$(ready_csv)"
  assert_eq "eleven tasks, six in the wave, nothing to fix" \
    "summary: 11 tasks | 4 lanes | 6 slots | wave width 6 | 0 errors, 0 warnings" \
    "${lines[0]}"
  assert_match "the wave was priced against the default fleet" 'cost: 6 streams of 24' "${stderr}"
  assert_not_match "no finding was printed" '^error:' "${output}"
}

@test "a later level too narrow to fill the slots is refused as an idling fleet" {
  # An idling dispatch is the split's fault at any level, so the `needs:` graph
  # deciding the width buys a narrow wave nothing: past level 0 the rule refuses in
  # the same breath wave 1 does. T10 joins T08 at level 1 behind the
  # lane-table reader T03, and T11 waits behind T08 at level 2: real work sits past the
  # thin level, which is what makes its width the graph serialising the fleet away.
  # Nothing is entered in the Ledger -- the forecast counts pending tasks, so the rule
  # speaks at the one moment its answer can still change the split.
  add_task "T10|cover the lane cache in tests/bats/search-lane-cache.bats|tests|general-purpose|tests/bats/search-lane-cache.bats|L0, L1-tests|T03|9|\`bazelisk test //tests:bats_search_lane_cache_test\`|results/T10.md"
  add_task "T11|cover the cache reader lane resolution in tests/bats/search-lane-cache-lane.bats|tests|general-purpose|tests/bats/search-lane-cache-lane.bats|L0, L1-tests|T08|9|\`bazelisk test //tests:bats_search_lane_cache_lane_test\`|results/T11.md"
  panel_needs "T01, T02, T03, T04, T05, T06, T07, T08, T10, T11"
  write_plan
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the level, its width, the slots, and the idle streams were all named" \
    "${WAVE_REFUSAL}" "${output}"
  assert_match "the narrow level was refused, not noted" \
    '1 errors, 0 warnings' "${output}"
}

@test "a plan that says why in narrow waves ok is never refused" {
  # The waiver is the escape hatch for a level the parent already reasoned about: the
  # two tasks below share one fixture file, so one wave of two is the intended shape
  # and the plan says so. Without the key the same plan refuses (the test above), so the
  # silence here is the waiver and not the level rule failing to run: T11 keeps real
  # work waiting at level 2, and the Ledger is empty.
  add_task "T10|cover the lane cache in tests/bats/search-lane-cache.bats|tests|general-purpose|tests/bats/search-lane-cache.bats|L0, L1-tests|T03|9|\`bazelisk test //tests:bats_search_lane_cache_test\`|results/T10.md"
  add_task "T11|cover the cache reader lane resolution in tests/bats/search-lane-cache-lane.bats|tests|general-purpose|tests/bats/search-lane-cache-lane.bats|L0, L1-tests|T08|9|\`bazelisk test //tests:bats_search_lane_cache_lane_test\`|results/T11.md"
  panel_needs "T01, T02, T03, T04, T05, T06, T07, T08, T10, T11"
  NARROW_OK="T08 and T10 share the lane fixture, so two tasks deep is the plan"
  write_plan
  check
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "the waiver silenced the level refusal" 'tasks wide against' "${output}"
  assert_match "the plan still reported clean" '0 errors, 0 warnings' "${output}"
}

@test "a narrow waves ok key left empty waives nothing" {
  # The waiver is a reason, not a checkbox: the checker keeps whatever follows the
  # colon, so an empty value is no reason and the level is still blamed. This is the
  # shape a parent lands on by copying a plan skeleton that carries the key with
  # nothing after it, and it must not read as a silent pass. Fresh Ledger, T11 holding
  # level 2, so the refusal is live without the key.
  add_task "T10|cover the lane cache in tests/bats/search-lane-cache.bats|tests|general-purpose|tests/bats/search-lane-cache.bats|L0, L1-tests|T03|9|\`bazelisk test //tests:bats_search_lane_cache_test\`|results/T10.md"
  add_task "T11|cover the cache reader lane resolution in tests/bats/search-lane-cache-lane.bats|tests|general-purpose|tests/bats/search-lane-cache-lane.bats|L0, L1-tests|T08|9|\`bazelisk test //tests:bats_search_lane_cache_lane_test\`|results/T11.md"
  panel_needs "T01, T02, T03, T04, T05, T06, T07, T08, T10, T11"
  NARROW_OK_EMPTY=1
  write_plan
  assert_match "the plan carried the key with nothing after the colon" \
    '^- narrow waves ok:$' "$(cat "${PLAN}")"
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the empty waiver did not silence the level" \
    "${WAVE_REFUSAL}" "${output}"
  assert_match "the reason was what the report asked for" \
    'or say why in `narrow:`' "${output}"
}

@test "a pure dependency chain is never refused, however deep it runs" {
  # One task deep is not an idling fleet when every task needs the one before it: the
  # wider wave does not exist yet, and a hard rule here would push a parent to invent
  # tasks to look busy. The two-task floor is what keeps this quiet, not the slot
  # count -- the run sits at 4 slots while every level holds a single task. T01 is
  # already dispatched so the opening-wave rule stands down: a chain one task wide at
  # the front is that rule's error to name, and this test is about the levels behind it.
  task_set T02 7 T01
  task_set T03 7 T02
  task_set T04 7 T03
  task_set T05 7 T04
  task_set T06 7 T05
  task_set T07 7 T06
  task_set T08 7 T07
  LEDGER_DONE="T01"
  write_plan
  check --slots 4 --ready
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "the next link alone is the wave" "T02" "$(ready_csv)"
  assert_not_match "no link of the chain was blamed for its width" 'tasks wide against' "${output}"
  assert_match "the chain reported clean" '0 errors, 0 warnings' "${output}"
}

@test "a level holding only the review panel is not refused" {
  # The panel is narrow by construction: every skeptic waits on every producer, so no
  # number of skeptics fills a fleet. T10 joins the fixture's three at that level, and
  # all four are named by `review:`, which is the shape the rule has to skip because
  # every task there is a reviewer and for no other reason. T11 is a fix-up task that
  # waits on the panel, so the panel level is no longer the deepest real work and the
  # `review:` exclusion, not the nothing-behind-it rule, is the only thing left to keep
  # it quiet.
  add_task "T10|break the change from the adversary angle|review|explore|-|L0, L1-review|T01, T02, T03, T04, T05, T06, T07, T08|12|results/T10.md quotes each producer's own done command and its result|results/T10.md"
  add_task "T11|fix up what the panel found in tests/bats/search-review.bats|tests|general-purpose|tests/bats/search-review.bats|L0, L1-tests|T09, T10, T20, T21|9|\`bazelisk test //tests:bats_search_review_test\`|results/T11.md"
  REVIEW="T09, T10, T20, T21"
  LEDGER_DONE="T01 T02 T03 T04 T05 T06 T07 T08"
  write_plan
  check --ready --slots 4
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "the four skeptics stood unblocked at the same level" "T09,T20,T21,T10" "$(ready_csv)"
  assert_not_match "the panel level was not blamed for its width" 'tasks wide against' "${output}"
}

@test "the level rule scales with --slots: idle at 8, exactly full at 2" {
  # Whether the same level is a defect depends on how many children this session can
  # hold, so the figures have to move with the flag and not with the plan. T10 joins
  # T08 at level 1 and T11 waits behind T08 at level 2; T12 sits at level 0 to bring
  # the opening wave to eight, so the 8-slot run owes no wave-1 error of its own.
  add_task "T10|cover the lane cache in tests/bats/search-lane-cache.bats|tests|general-purpose|tests/bats/search-lane-cache.bats|L0, L1-tests|T03|9|\`bazelisk test //tests:bats_search_lane_cache_test\`|results/T10.md"
  add_task "T11|cover the cache reader lane resolution in tests/bats/search-lane-cache-lane.bats|tests|general-purpose|tests/bats/search-lane-cache-lane.bats|L0, L1-tests|T08|9|\`bazelisk test //tests:bats_search_lane_cache_lane_test\`|results/T11.md"
  add_task "T12|document the cache in docs/search-lane-cache.md|src|general-purpose|docs/search-lane-cache.md|L0, L1-src|none|6|\`grep -q cache docs/search-lane-cache.md\`|results/T12.md"
  panel_needs "T01, T02, T03, T04, T05, T06, T07, T08, T10, T11, T12"
  write_plan
  check --slots 8
  [[ ${status} -eq 1 ]] || report_status
  assert_match "eight slots left six of them idle at level 1" \
    "$(wave_refusal 2 2 8)" "${output}"

  check --slots 2
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "two slots were filled exactly, so nothing idled" 'tasks wide against' "${output}"
}

@test "the cost line prices the whole tree, so a running spawner keeps its streams" {
  # `cost:` is the figure a parent quotes into the wave's dispatch note before it spawns,
  # and the fleet refuses an over-admitted stream rather than queueing it. A task the
  # Ledger says `running` still holds its own session plus one per child it spawned, so
  # the wave is not the whole bill: this plan put eight streams behind a mapper that had
  # already gone out and still printed the same `cost: 6 streams of 24` it prints once
  # that mapper lands, which is how a tree holding 14 of 24 was quoted as holding 6.
  LEDGER_STATE="T06=running"
  write_plan
  set_spawns T06 7
  check --ready --slots 8
  [[ ${status} -eq 0 ]] || report_status
  assert_match "the wave was priced beside what is already in flight" \
    'cost: 14 streams of 24' "${stderr}"
  assert_match "and the two figures a parent has to reconcile were broken out" \
    '6 streams in the wave . 8 streams already running' "${stderr}"

  LEDGER_STATE=""
  LEDGER_DONE="T06"
  write_plan
  set_spawns T06 7
  check --ready --slots 8
  [[ ${status} -eq 0 ]] || report_status
  assert_match "a landed task holds no stream, so the price fell back to the wave" \
    'cost: 6 streams of 24' "${stderr}"
}

@test "a fleet with work left and nothing it can send says so instead of reading clean" {
  # A `failed` producer is a legitimate Ledger row and a stranded tail is the graph's
  # answer, not the checker's to refuse, so this stays a warning at exit 0. What must
  # not happen is the silence: with the lane-table reader failed, T08 and the review
  # panel behind it can never go out, nothing is running, and the run still reported
  # `0 errors, 0 warnings` above `ready: 0 | wave: 0 | slots: 4`. The emptiest wave of
  # all was the one the width mirror exists to make visible and did not.
  LEDGER_DONE="T01 T02 T04 T05 T06 T07"
  LEDGER_STATE="T03=failed"
  write_plan
  check --ready
  [[ ${status} -eq 0 ]] || report_status
  assert_match "the stranded count and the row that strands it were both named" \
    '5 tasks left and nothing can be dispatched, ready or running' "${output}"
  assert_match "and the warning said which need can no longer be paid" \
    'T03 is failed and holds T08, T09, T20, T21' "${output}"
  assert_match "the mirror still showed the fleet standing idle" \
    'ready: 0 | wave: 0 | slots: 4' "${stderr}"
  assert_match "the tally kept it a warning, not a refusal" '0 errors, 1 warnings' "${output}"

  # The same shape on a producer the parent parked instead of losing.
  LEDGER_STATE="T03=blocked"
  write_plan
  check --ready
  [[ ${status} -eq 0 ]] || report_status
  assert_match "a parked producer holds its dependents by the same name" \
    'T03 is blocked and holds T08, T09, T20, T21' "${output}"
}

@test "a stalled wave names the tasks it strands and the ids they wait on" {
  # The other half of that warning. With no `failed` or `blocked` row sitting on top of
  # a need, the row-blaming sentence had no row to name and said only that "every task
  # left waits on a need that can no longer be done" -- a dependency the plan never
  # carried, and a parent goes looking for exactly that. A skeptic the parent parked
  # itself waits on nothing at all, every need it has having landed; a pair of tasks
  # that need each other wait on two ids the plan does carry. Both now read off the
  # parsed `needs:` graph instead of being asserted in the abstract.
  local pre
  pre="$(make_scratch)/plan_check_pre.py"
  checker_prechange "${pre}" '= stranded_needs(left, states)' \
    '{ gsub(/= stranded_needs\(left, states\)/, "= \"; every task left waits on a need that can no longer be done\"") }
     { print }' || return 1

  LEDGER_DONE="T01 T02 T03 T04 T05 T06 T07 T08"
  LEDGER_STATE="T09=blocked T20=blocked T21=blocked"
  write_plan
  run --separate-stderr python3 "${pre}" "${PLAN}" --ready
  [[ ${status} -eq 0 ]] || report_status
  assert_match "the checker before the fix invented the thing it blamed" \
    'every task left waits on a need that can no longer be done' "${output}"
  assert_not_match "naming no stranded task and no need the plan holds" 'stranded T[0-9]+' "${output}"

  check --ready
  [[ ${status} -eq 0 ]] || report_status
  assert_match "this checker names the stranded task and its own Ledger state" \
    'warning: 3 tasks left and nothing can be dispatched, ready or running; stranded T09 is blocked and waits on nothing; T20 is blocked and waits on nothing; T21 is blocked and waits on nothing' \
    "${output}"
  assert_match "and the tally kept it a warning, not a refusal" '0 errors, 1 warnings' "${output}"
  assert_not_match "while the need nobody wrote down is gone from the report" \
    'can no longer be done' "${output}"

  task_set T03 7 T08
  LEDGER_DONE="T01 T02 T04 T05 T06 T07"
  LEDGER_STATE=""
  write_plan
  check --ready
  [[ ${status} -eq 1 ]] || report_status
  assert_match "and where the graph itself stalled, it names every id in it" \
    'stranded T03 waits on T08; T08 waits on T03; T09 waits on T03, T08' "${output}"
}

@test "--ready prints the width mirror on stderr and keeps stdout a bare id list" {
  # The two numbers that say how much of the fleet a wave left empty are printed for
  # the parent to quote into the wave's dispatch note, because nothing in the plan can
  # observe what the parent actually spawned. They ride stderr so the ids on stdout
  # stay a list the dispatcher can pipe.
  check --ready
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "the wave parses out of stdout alone" "T01,T02,T03,T04" "$(ready_csv)"
  assert_match "the mirror named ready, wave, and slots" \
    'ready: 7 | wave: 4 | slots: 4' "${stderr}"
  assert_match "the stream price stayed beside it" 'cost: 4 streams of 24' "${stderr}"
  assert_not_match "neither mirror line leaked into the piped list" \
    'ready: [0-9]+ \| wave:|cost: [0-9]+ streams' "${output}"
  assert_eq "stdout carried only ids and the report" "" \
    "$(printf '%s\n' "${output}" | grep -vE '^T[0-9]+$' | grep -vE '^(summary|warning|error): ')"

  LEDGER_DONE="T01 T02"
  write_plan
  check --ready
  [[ ${status} -eq 0 ]] || report_status
  assert_match "the ready count followed the Ledger" \
    'ready: 5 | wave: 4 | slots: 4' "${stderr}"
}

@test "the level refusal never reads like the opening-wave error" {
  # A parent greps the report for `wave 1 is` to decide whether a mid-run plan owes a
  # re-split of its first wave, and the suite pins that absence for a plan past wave 1
  # (:449). A later-level refusal that reused the wording would answer the question
  # wrongly and send the parent back to a wave that already ran. T11 keeps real work at
  # level 2, so the refusal is live in both the unstarted and the mid-run reading.
  add_task "T10|cover the lane cache in tests/bats/search-lane-cache.bats|tests|general-purpose|tests/bats/search-lane-cache.bats|L0, L1-tests|T03|9|\`bazelisk test //tests:bats_search_lane_cache_test\`|results/T10.md"
  add_task "T11|cover the cache reader lane resolution in tests/bats/search-lane-cache-lane.bats|tests|general-purpose|tests/bats/search-lane-cache-lane.bats|L0, L1-tests|T08|9|\`bazelisk test //tests:bats_search_lane_cache_lane_test\`|results/T11.md"
  panel_needs "T01, T02, T03, T04, T05, T06, T07, T08, T10, T11"
  write_plan
  check --ready
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the unstarted plan blamed the later level by name" \
    "${WAVE_REFUSAL}" "${output}"
  assert_not_match "the wording stayed clear of the wave 1 error" 'wave 1 is' "${output}"

  LEDGER_DONE="T01 T02 T03 T04 T05 T06 T07"
  write_plan
  check --ready
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the mid-run plan still blamed it" \
    "${WAVE_REFUSAL}" "${output}"
  assert_not_match "and still never borrowed the opening wave's wording" 'wave 1 is' "${output}"
}

@test "a thin level followed only by the review panel stays silent" {
  # The panel sits one level past every producer, so counting skeptics as work waiting
  # behind a thin level would warn on every plan whose producer graph is two levels
  # deep. T10 makes level 1 two tasks wide against four slots and nothing but T09 waits
  # past it: the plan is small, which is the wave-1 rule's business, not this one's.
  add_task "T10|cover the lane cache in tests/bats/search-lane-cache.bats|tests|general-purpose|tests/bats/search-lane-cache.bats|L0, L1-tests|T03|9|\`bazelisk test //tests:bats_search_lane_cache_test\`|results/T10.md"
  panel_needs "T01, T02, T03, T04, T05, T06, T07, T08, T10"
  write_plan
  check --slots 4
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "skeptics were not counted as work waiting behind level 1" \
    'tasks wide against' "${output}"
  assert_match "and the plan reported clean" '0 errors, 0 warnings' "${output}"
}

@test "one producer waiting behind a thin level is enough to refuse, at an empty Ledger" {
  # The matched pair to the test above, differing by exactly one task: T11 needs T08, so
  # real work sits at level 2 and the thin level 1 is the graph serialising the fleet
  # away rather than the plan simply being small. The Ledger carries no row but `ready`,
  # which is the whole point of the forecast reading pending tasks: this is the moment
  # a parent can still re-split.
  add_task "T10|cover the lane cache in tests/bats/search-lane-cache.bats|tests|general-purpose|tests/bats/search-lane-cache.bats|L0, L1-tests|T03|9|\`bazelisk test //tests:bats_search_lane_cache_test\`|results/T10.md"
  add_task "T11|cover the cache reader lane resolution in tests/bats/search-lane-cache-lane.bats|tests|general-purpose|tests/bats/search-lane-cache-lane.bats|L0, L1-tests|T08|9|\`bazelisk test //tests:bats_search_lane_cache_lane_test\`|results/T11.md"
  panel_needs "T01, T02, T03, T04, T05, T06, T07, T08, T10, T11"
  write_plan
  assert_eq "every ledger row still reads ready" "13" "$(grep -c '| ready |' "${PLAN}")"
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the level warned before wave 1 was dispatched" \
    "${WAVE_REFUSAL}" "${output}"
  assert_match "the tally kept it a refusal" '1 errors, 0 warnings' "${output}"
}

@test "a level whose every task is already thin is not blamed for its width" {
  # The width rule's advice is "split a coarse task". A level made only of one-file,
  # micro-budget, childless tasks has nothing left to split, so blaming it tells the
  # parent to invent tasks to look busy -- the failure the rule exists to avoid, seen
  # from the plan's side instead of the boxes'. The level is genuinely consulted here:
  # T12 keeps real work at level 2, so only the level having no split left in it can
  # hold the rule quiet.
  task_set T08 8 3
  add_task "T10|cover the lane cache in tests/bats/search-lane-cache.bats|tests|general-purpose|tests/bats/search-lane-cache.bats|L0, L1-tests|T03|3|\`bazelisk test //tests:bats_search_lane_cache_test\`|results/T10.md"
  add_task "T11|cover the cache reader in tests/bats/search-lane-cache-lane.bats|tests|general-purpose|tests/bats/search-lane-cache-lane.bats|L0, L1-tests|T03|3|\`bazelisk test //tests:bats_search_lane_cache_lane_test\`|results/T11.md"
  add_task "T12|cover the lane reader in tests/bats/search-lane-reader.bats|tests|general-purpose|tests/bats/search-lane-reader.bats|L0, L1-tests|T08|3|\`bazelisk test //tests:bats_search_lane_reader_test\`|results/T12.md"
  panel_needs "T01, T02, T03, T04, T05, T06, T07, T08, T10, T11, T12"
  write_plan
  check --slots 4
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "no split was left to ask for at level 1" 'tasks wide against' "${output}"
  assert_match "and the plan reported clean" '0 errors, 0 warnings' "${output}"

  # Matched pair, differing by one `calls:`: lift one task of the level out of micro and
  # the level is coarse again, so the silence above is the thin rule and not a width
  # rule that stopped running.
  task_set T10 8 12
  write_plan
  check --slots 4
  [[ ${status} -eq 1 ]] || report_status
  assert_match "one coarse task put the level back on the hook" \
    "$(wave_refusal 2 3 4)" "${output}"
}

@test "the width figure a level owes is the seats still free, not the whole fleet" {
  # The fleet is not a per-level budget: the slots in the refusal are the seats this
  # session still has free, not the fifteen streams the boxes hold. Two figures are
  # pinned here, the same level read against four seats and against three, because a
  # refusal that quoted the fleet would blame the plan for streams it was never
  # allowed to spend.
  add_task "T10|cover the lane cache in tests/bats/search-lane-cache.bats|tests|general-purpose|tests/bats/search-lane-cache.bats|L0, L1-tests|T03|9|\`bazelisk test //tests:bats_search_lane_cache_test\`|results/T10.md"
  add_task "T11|cover the cache reader lane resolution in tests/bats/search-lane-cache-lane.bats|tests|general-purpose|tests/bats/search-lane-cache-lane.bats|L0, L1-tests|T08|9|\`bazelisk test //tests:bats_search_lane_cache_lane_test\`|results/T11.md"
  panel_needs "T01, T02, T03, T04, T05, T06, T07, T08, T10, T11"
  write_plan
  check --slots 4
  [[ ${status} -eq 1 ]] || report_status
  assert_match "two empty seats priced the level at two streams, not thirteen" \
    "${WAVE_REFUSAL}" \
    "${output}"

  check --slots 3
  [[ ${status} -eq 1 ]] || report_status
  assert_match "one empty seat read as one stream" \
    "$(wave_refusal 2 2 3)" \
    "${output}"
}

@test "a narrow waves ok waiver only waives when it states a reason" {
  # `0`, `false`, `no` are what an author types to say "not waived", and `nil`, `null`,
  # `x`, `--`, `-` are the same checkbox spelled differently. A rule that reads them as
  # a reason waives the plan for the one person who meant the opposite. One waiver line
  # still speaks for the plan, so a real reason keeps its silence, case and padding
  # aside -- which is the same value the placeholder is compared against.
  add_task "T10|cover the lane cache in tests/bats/search-lane-cache.bats|tests|general-purpose|tests/bats/search-lane-cache.bats|L0, L1-tests|T03|9|\`bazelisk test //tests:bats_search_lane_cache_test\`|results/T10.md"
  add_task "T11|cover the cache reader lane resolution in tests/bats/search-lane-cache-lane.bats|tests|general-purpose|tests/bats/search-lane-cache-lane.bats|L0, L1-tests|T08|9|\`bazelisk test //tests:bats_search_lane_cache_lane_test\`|results/T11.md"
  panel_needs "T01, T02, T03, T04, T05, T06, T07, T08, T10, T11"
  local value
  for value in 0 false no nil null x -- - " No " "  FALSE  "; do
    NARROW_OK="${value}"
    write_plan
    check
    [[ ${status} -eq 1 ]] || report_status
    assert_match "the waiver '${value}' is a placeholder, not a reason" \
      'tasks wide against' "${output}"
  done

  NARROW_OK="T08 and T10 share the lane fixture, so two tasks deep is the plan"
  write_plan
  check
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "a real reason still waives the level, so the loop is not a mute rule" \
    'tasks wide against' "${output}"
}

@test "a plan that is not valid UTF-8 is one clean error, not a traceback" {
  # A plan can arrive as a UTF-16 redirect or through a merge that left stray bytes
  # behind. The read caught OSError only, so the decode escaped as a Python traceback
  # with no `error:` line to read: the checker's contract is one line per finding and an
  # exit code the parent branches on, and a traceback is neither.
  printf '\xff\xfe\xfb' >>"${PLAN}"
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the file and what is wrong with it were named on stderr" \
    '^error: .*plan[.]md is not valid UTF-8 text' "${stderr}"
  assert_not_match "no traceback escaped" 'Traceback' "${stderr}"
  assert_eq "stdout stayed empty" "" "${output}"
}

@test "a task id defined twice is named, and dispatched once" {
  # Two `### T01` blocks are two children under one Ledger row. Every later check keys by
  # id, so the twin is invisible to the Ledger and to the collision rule while the wave
  # walk hands the id out twice: two children, one `results/T01.md`, one owned file set
  # nobody reviewed. stdout listed T01 twice and the run still reported clean. T10 brings
  # the opening wave to eight so the slot cap, not a width finding, is what truncates it.
  add_task "T01|restate the resolver in docs/search-resolver.md|src|general-purpose|docs/search-resolver.md|L0, L1-src|none|5|\`grep -q resolver docs/search-resolver.md\`|results/T01.md"
  add_task "T10|map the resolver surface into ctx/L1-map.md|map|explore|-|L0, L1-map|none|5|ctx/L1-map.md names the resolver|results/T10.md"
  write_plan
  check --ready --slots 8
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the duplicated id was named and the later block said to be ignored" \
    'T01 is defined twice in ## Tasks; the later block is ignored' "${output}"
  assert_eq "the id was handed out once, and the block that lost does not ride along" \
    "T01,T02,T03,T04,T05,T06,T07,T10" "$(ready_csv)"
}

@test "the checker under test is anchored to this checkout, not to the cwd it was called from" {
  # The suite is run as `bats tests/bats/ez-micro-plan.bats` from wherever the caller
  # stands, and it used to resolve the checker through a walk-up from that cwd. Run from
  # a second linked worktree of this repo, the walk-up stopped at the neighbour's
  # docker-compose.yml and drove the neighbour's plan_check.py against these assertions -
  # four phantom failures that read as a flaky gate. The decoy below is a real repo root
  # holding a checker that could not pass a single one of these tests, so a red here
  # means the suite is again testing whoever called it.
  local foreign bats_bin
  foreign="$(make_scratch)/foreign"
  mkdir -p "${foreign}/templates/common"
  printf 'version: "3"\n' >"${foreign}/docker-compose.yml"
  printf '#!/usr/bin/env python3\nraise SystemExit("DECOY CHECKER FROM THE OTHER WORKTREE")\n' >"${foreign}/templates/common/ez-micro-plan.plan_check.py"
  bats_bin="$(command -v bats || true)"
  [[ -x ${bats_bin} ]] || bats_bin="${BATS_ROOT:-}/bin/bats"
  [[ -x ${bats_bin} ]] || skip "no bats binary reachable to drive the nested run"

  local walked
  walked="$(cd "${foreign}" && bats_repo_root_from_cwd)"
  assert_eq "the decoy really is a root a cwd walk-up would stop at" \
    "${foreign}" "${walked}"

  run --separate-stderr bash -c 'cd "$1" && "$2" --filter "a well-formed plan passes" "$3"' \
    _ "${foreign}" "${bats_bin}" "${BATS_TEST_FILENAME}"
  assert_match "and driving these tests from there still runs this checkout's checker" \
    '^ok 1 a well-formed plan passes' "${output}"
  assert_not_match "the neighbouring checkout's checker was never reached" \
    'DECOY CHECKER' "${stderr}"
}

@test "every cost: figure the skill body quotes is one the checker can print" {
  # The skill body tells a parent to quote the two stderr lines into the wave's dispatch
  # note, so it shows what they look like. Every number in such an example is hand-kept,
  # which is the class of defect this repo already got caught by in docs/coder-templates.md:
  # the code moved, the quoted figure stayed, and the doc became a lie a reader trusts. The
  # split form is the newest of them, so a quote that drifted from `counted()`'s own shape,
  # or whose parts no longer add up to the tree total, is caught here rather than on a
  # dispatch note.
  #
  # A figure the body has no way to know is written as a placeholder instead, and that is
  # the point of the sentence rather than a hole in it: the checker takes the width from
  # the plan's own `fleet:` line or from the default it ships, so a body that ships to
  # every plan has no fleet number to print and a remembered one is exactly the defect
  # this test exists to catch. So both forms are accepted, each still held to a shape the
  # checker really writes: every figure position holds digits or the documented placeholder
  # (`<n>` for a stream count, `<fleet>` for the width), the concrete parts still add up,
  # and a literal fleet figure still has to be the default the checker itself derives --
  # read out of the checker below rather than kept by hand here.
  local body="${REPO_ROOT}/templates/common/ez-micro-plan.SKILL.md"
  local checker="${REPO_ROOT}/templates/common/ez-micro-plan.plan_check.py"
  [[ -f ${body} ]] || fail "the skill body beside the checker is missing"
  [[ -f ${checker} ]] || fail "the checker beside the skill body is missing"

  local fleet_default
  fleet_default="$(sed -nE 's/^FLEET_DEFAULT = ([0-9]+)$/\1/p' "${checker}" | head -n 1)"
  [[ ${fleet_default} =~ ^[0-9]+$ ]] \
    || fail "cannot read the fleet width the checker derives (FLEET_DEFAULT) out of
${checker}, so no figure in the body has anything to be compared against"

  local -a quotes=()
  mapfile -t quotes < <(grep -oE '`cost: [^`]*`' "${body}" | sed -E 's/^`//; s/`$//')

  local fig='[0-9]+|<n>'
  local width_fig='[0-9]+|<fleet>'
  local simple_re="^cost: (${fig}) (streams?) of (${width_fig})$"
  local split_re="^cost: (${fig}) (streams?) of (${width_fig}) [(](${fig}) (streams?) in the wave [+] (${fig}) (streams?) already running[)]$"

  local quote total total_word fleet wave wave_word running running_word
  local figure word pair examples=0
  for quote in "${quotes[@]}"; do
    total=""
    total_word=""
    fleet=""
    wave=""
    wave_word=""
    running=""
    running_word=""
    if [[ ${quote} =~ ${simple_re} ]]; then
      total="${BASH_REMATCH[1]}"
      total_word="${BASH_REMATCH[2]}"
      fleet="${BASH_REMATCH[3]}"
    elif [[ ${quote} =~ ${split_re} ]]; then
      total="${BASH_REMATCH[1]}"
      total_word="${BASH_REMATCH[2]}"
      fleet="${BASH_REMATCH[3]}"
      wave="${BASH_REMATCH[4]}"
      wave_word="${BASH_REMATCH[5]}"
      running="${BASH_REMATCH[6]}"
      running_word="${BASH_REMATCH[7]}"
    else
      fail "the body quotes '${quote}', which is no shape plan_check.py prints (it writes
\`cost: <n> streams of <fleet>\`, with \` (<n> streams in the wave + <n> streams already
running)\` appended once a running Ledger row holds streams, and it names no wave -- a
figure the body cannot know stays the documented placeholder, \`<n>\` for a stream count
or \`<fleet>\` for the width)"
    fi
    examples=$((examples + 1))

    # counted() writes `1 stream` and `2 streams`, so a quote whose number and noun
    # disagree is one the checker cannot print even when its parts add up.
    for pair in "${total}|${total_word}" "${wave}|${wave_word}" "${running}|${running_word}"; do
      figure="${pair%%|*}"
      word="${pair##*|}"
      if [[ -z ${figure} || ${figure} == '<n>' ]]; then
        continue
      fi
      if [[ ${figure} == 1 ]]; then
        [[ ${word} == stream ]] \
          || fail "the quoted '${quote}' disagrees with counted(), which writes one as
\`1 stream\`, not \`${figure} ${word}\`"
      elif [[ ${word} != streams ]]; then
        fail "the quoted '${quote}' disagrees with counted(), which writes ${figure} as
\`${figure} streams\`, not \`${figure} ${word}\`"
      fi
    done

    # The width is derived, so the one fleet number a body that ships to every plan may
    # print literally is the default the checker answers with when a plan names none.
    if [[ ${fleet} != '<fleet>' ]]; then
      [[ ${fleet} -eq ${fleet_default} ]] \
        || fail "the body quotes '${quote}', which no run can print: plan_check.py takes
the width from the plan's own \`fleet:\` line or from the default ${fleet_default} it
ships, so a fleet figure that is neither is a remembered number -- write \`<fleet>\`
where the body cannot know the width"
      if [[ ${total} != '<n>' ]]; then
        [[ ${total} -le ${fleet} ]] \
          || fail "the quoted '${quote}' prices the tree above the fleet it names"
      fi
    fi

    if [[ -n ${wave} && ${total} != '<n>' && ${wave} != '<n>' && ${running} != '<n>' ]]; then
      [[ $((wave + running)) -eq ${total} ]] \
        || fail "the quoted '${quote}' does not add up: ${wave} in the wave plus ${running}
already running is not the ${total} the line says the tree holds"
    fi
  done
  [[ ${examples} -ge 1 ]] || fail "the body shows no \`cost:\` example at all, so the line
a parent is told to copy into its dispatch note is pinned by nothing -- it has to carry
either a concrete \`cost: N streams of M\` the checker can print or the documented
placeholder form \`cost: <n> streams of <fleet>\`"
}

# standing_reserve_gaps <file> - print one line per figure the standing-reserve rule
# leaves out of <file>'s own body, and nothing when it states them all. Step 3 hands the
# freed slot to the next ready task; this is the case that hand-off cannot cover -- the
# seat that stays free while a `needs:` dependency is still in flight -- and the answer
# the body owes for it is a standing reserve of read-only audit tasks written into the
# plan before wave 1: a census of the shipped surfaces, a check that every quoted figure
# still matches what the program prints, a re-measure of a number some earlier task
# quoted without measuring. Each figure is asked for by what it says, not by one
# phrasing, so a body that rewords the sentence still answers; two of the three audit
# kinds count, because a body that names one has named the reserve and not its content.
standing_reserve_gaps() {
  local file="${1}" body kinds
  if [[ ! -e ${file} ]]; then
    printf '%s: the payload is gone, so no reserve duty can be read from it\n' "${file}"
    return 0
  fi
  # Frontmatter is the CLI's metadata, not the prose a parent follows on a dispatch turn.
  body="$(awk 'FNR == 1 && /^---[[:space:]]*$/ { fm = 1; next }
               fm && /^---[[:space:]]*$/ { fm = 0; next }
               !fm' "${file}")"
  printf '%s' "${body}" | grep -qEi -- 'standing reserve' ||
    printf '%s: names no standing reserve for the seat the refill duty cannot fill\n' "${file}"
  printf '%s' "${body}" | grep -qEi -- 'in flight|waiter|blocked on a .needs' ||
    printf '%s: never names the dependency still in flight, so the idle seat reads as the ready-task miss it is not\n' \
      "${file}"
  printf '%s' "${body}" | grep -qEi -- 'before wave 1' ||
    printf '%s: does not put the reserve in the plan before wave 1, so the first idle seat finds nothing to hand out\n' \
      "${file}"
  kinds=0
  if printf '%s' "${body}" | grep -qEi -- 'census|inventor(y|ies) of'; then
    kinds=$((kinds + 1))
  fi
  if printf '%s' "${body}" | grep -qEi -- 'what the program prints'; then
    kinds=$((kinds + 1))
  fi
  if printf '%s' "${body}" | grep -qEi -- 're-measure|without measuring'; then
    kinds=$((kinds + 1))
  fi
  [[ ${kinds} -ge 2 ]] ||
    printf '%s: names no audit the reserve is made of, so it fills a seat with anything\n' "${file}"
  printf '%s' "${body}" | grep -qEi -- 'read-only' ||
    printf '%s: never says the reserve is read-only, which is the whole reason it may run beside a writer\n' \
      "${file}"
  printf '%s' "${body}" | grep -qEi -- 'conflict gate' ||
    printf '%s: does not keep the reserve clear of the conflict gate, so a seat-filling task could own a path\n' \
      "${file}"
  printf '%s' "${body}" | grep -qEi -- 'live writer|live child' ||
    printf '%s: never says the reserve races no live writer\n' "${file}"
}

@test "the skill body states the standing reserve for a seat idle behind a dependency" {
  # Step 3 refills a freed seat from a fresh --ready run, and this body refuses every wave
  # narrower than the slots, so the width rule reads as complete. It is not: a wave whose
  # next level still waits on a `needs:` leaves the seat empty with an empty ready set, and
  # the run that tripped this one had nothing standing to put in it. The fix is planned
  # work, not improvised work, so the body is asked to name the reserve, when it is written
  # (before wave 1), what it holds, and the one property that lets it go into a seat a
  # writer still holds -- read-only, so it never enters the conflict gate.
  local body gaps
  body="${REPO_ROOT}/templates/common/ez-micro-plan.SKILL.md"
  [[ -f ${body} ]] || fail "the skill body beside the checker is missing"
  gaps="$(standing_reserve_gaps "${body}")"
  [[ -z ${gaps} ]] || fail "the skill body leaves the seat that idles behind a dependency
unfilled, so a parent with an empty ready set has nothing to dispatch:
${gaps}"
}

@test "the skill body stripped of its standing-reserve block is refused" {
  # The non-vacuity half, in the shape fleet-agents.bats plants its refill duty: copy the
  # body, prove it reads clean, then delete the whole blank-line-delimited block naming the
  # reserve -- the paragraph, not the one line, because the duty wraps and a surviving tail
  # would hide whether the first figure was load-bearing -- and require the same scan to
  # convict. A scan that stays silent on the stripped copy proves nothing about the shipped
  # one.
  local body scratch probe gaps stripped before after
  body="${REPO_ROOT}/templates/common/ez-micro-plan.SKILL.md"
  [[ -f ${body} ]] || fail "the skill body beside the checker is missing"
  scratch="$(make_scratch)"
  probe="${scratch}/ez-micro-plan.SKILL.md"
  cp "${body}" "${probe}"
  gaps="$(standing_reserve_gaps "${probe}")"
  [[ -z ${gaps} ]] || fail "the copy was refused before anything was stripped, so the
finding is the payload and not the strip:
${gaps}"
  stripped="${scratch}/stripped"
  awk '
    { lines[NR] = $0 }
    END {
      hit = 0
      for (i = 1; i <= NR; i++) {
        if (tolower(lines[i]) ~ /standing reserve/) { hit = i; break }
      }
      if (hit == 0) exit 3
      start = hit
      while (start > 1 && lines[start - 1] !~ /^[[:space:]]*$/) start--
      stop = hit
      while (stop < NR && lines[stop + 1] !~ /^[[:space:]]*$/) stop++
      for (i = 1; i <= NR; i++) if (i < start || i > stop) print lines[i]
    }' "${probe}" >"${stripped}" \
    || fail "the skill body carries no block naming a standing reserve, so the strip had
nothing to remove"
  before="$(wc -l <"${probe}" | tr -d ' ')"
  after="$(wc -l <"${stripped}" | tr -d ' ')"
  [[ ${after} -lt ${before} ]] || fail "stripping the reserve block from a copy of the skill
body removed no line, so the strip proved nothing"
  gaps="$(standing_reserve_gaps "${stripped}")"
  [[ -n ${gaps} ]] || fail "a copy of the skill body stripped of its standing-reserve block
read clean, so the scan convicts nothing"
  [[ ${gaps} == *reserve* ]] || fail "the stripped copy was refused for the wrong reason:
${gaps}"
}

# gate_verdict_gaps <file> - print one line per figure the gate-verdict rule leaves out
# of <file>'s own body, and nothing when it states them all. A gate launched as a
# background task reports the status of the LAST command in it, so a run written
# `bazelisk test ... > log 2>&1; tail -14 log` answers 0 however red the suite was, and
# the completion notice for that run says the gate passed. Measured on this branch: a
# notification reading "completed (exit code: 0)" carried `Executed 111 out of 111 tests:
# 110 tests pass and 1 fails locally`, and the exit line the run really needed had been
# swallowed by the tail that made the log readable. The body owes the fix in the same
# breath as the failure mode, or a parent reads the rule as a style note.
gate_verdict_gaps() {
  local file="${1}" body
  if [[ ! -e ${file} ]]; then
    printf '%s: the payload is gone, so no gate-verdict duty can be read from it\n' "${file}"
    return 0
  fi
  # Frontmatter is the CLI's metadata, not the prose a parent follows on a dispatch turn.
  body="$(awk 'FNR == 1 && /^---[[:space:]]*$/ { fm = 1; next }
               fm && /^---[[:space:]]*$/ { fm = 0; next }
               !fm' "${file}")"
  printf '%s' "${body}" | grep -qEi -- 'gate that runs in the background|backgrounded gate' ||
    printf '%s: never names the background gate run, so the parent has no reason to look for this rule\n' \
      "${file}"
  printf '%s' "${body}" | grep -qEi -- '`tail`|`grep`|tail -|last command' ||
    printf '%s: never names the follow-on command whose status the run reports, so the trap stays invisible\n' \
      "${file}"
  printf '%s' "${body}" | grep -qEi -- 'exits? 0|exit code of 0' ||
    printf '%s: never says the red suite exits 0, which is the whole cost of the trap\n' "${file}"
  printf '%s' "${body}" | grep -qEi -- 'notice|notification' ||
    printf '%s: never says the completion notice is what reads green, so the parent trusts the wrong artefact\n' \
      "${file}"
  printf '%s' "${body}" | grep -qE -- 'rc=\$\?|EXIT=\$\?' ||
    printf '%s: gives no capture form, so the rule asks for a captured exit code without showing how\n' \
      "${file}"
  # The capture alone leaves the notice false: a run that ends in `echo` reports 0 however
  # red the gate was, which the panel proved by running the shipped form. The rule has to
  # re-raise the code, not only write it into the log.
  printf '%s' "${body}" | grep -qF -- 'exit "$rc"' ||
    printf '%s: captures the code but never re-raises it, so the completion notice still reads 0 on a red gate\n' \
      "${file}"
  printf '%s' "${body}" | grep -qEi -- 'never the notice|not the notice' ||
    printf '%s: never tells the parent to distrust the notice, so the rule reads as a second way to read it\n' \
      "${file}"
  printf '%s' "${body}" | grep -qEi -- 'read the log' ||
    printf '%s: never sends the parent to the log, so nothing replaces the notice it just lost\n' \
      "${file}"
}

@test "the skill body says a backgrounded gate's verdict is the exit code it captured" {
  # A fleet reads its own gate out of a background run's completion notice as often as out
  # of the terminal, and the notice carries the status of whatever the command ended with.
  # The tail that makes the log readable is what answers, so a red gate arrives as a pass
  # and the parent records a green it never earned. The body owes the figure and its fix
  # together, in the same L0 list that already pins the one way to count a Bats run.
  local body gaps
  body="${REPO_ROOT}/templates/common/ez-micro-plan.SKILL.md"
  [[ -f ${body} ]] || fail "the skill body beside the checker is missing"
  gaps="$(gate_verdict_gaps "${body}")"
  [[ -z ${gaps} ]] || fail "the skill body leaves a red gate able to announce itself as a pass:
${gaps}"
}

@test "the skill body stripped of its gate-verdict rule is refused" {
  # The non-vacuity half, in the shape the standing-reserve pair above takes it: copy the
  # body, prove it reads clean, then delete the bullet that carries the rule -- this one
  # bullet and its continuation lines rather than the whole block, because the rule sits
  # inside the L0 bullet list and removing the list would convict on every other bullet
  # beside it -- and require the same scan to answer.
  local body scratch probe gaps stripped before after
  body="${REPO_ROOT}/templates/common/ez-micro-plan.SKILL.md"
  [[ -f ${body} ]] || fail "the skill body beside the checker is missing"
  scratch="$(make_scratch)"
  probe="${scratch}/ez-micro-plan.SKILL.md"
  cp "${body}" "${probe}"
  gaps="$(gate_verdict_gaps "${probe}")"
  [[ -z ${gaps} ]] || fail "the copy was refused before anything was stripped, so the
finding is the payload and not the strip:
${gaps}"
  stripped="${scratch}/stripped"
  awk '
    { lines[NR] = $0 }
    END {
      hit = 0
      for (i = 1; i <= NR; i++) {
        if (lines[i] ~ /gate that runs in the background|backgrounded gate/) { hit = i; break }
      }
      if (hit == 0) exit 3
      for (i = 1; i < hit; i++) print lines[i]
      stop = hit
      while (stop < NR && lines[stop + 1] !~ /^- / && lines[stop + 1] !~ /^[[:space:]]*$/) {
        stop++
      }
      for (i = stop + 1; i <= NR; i++) print lines[i]
    }' "${probe}" >"${stripped}" \
    || fail "the skill body carries no line naming the background gate run, so the strip had
nothing to remove"
  before="$(wc -l <"${probe}" | tr -d ' ')"
  after="$(wc -l <"${stripped}" | tr -d ' ')"
  [[ ${after} -lt ${before} ]] || fail "stripping the gate-verdict bullet from a copy of the
skill body removed no line, so the strip proved nothing"
  gaps="$(gate_verdict_gaps "${stripped}")"
  [[ -n ${gaps} ]] || fail "a copy of the skill body stripped of its gate-verdict bullet read
clean, so the scan convicts nothing"
  # Pinned to one message, not to any gap that mentions an exit code: three of the scan's
  # messages say "exit" on their own, so a looser match would convict on an unrelated clause
  # and leave the capture form unguarded.
  [[ ${gaps} == *'capture form'* ]] || fail "the stripped copy was refused for the wrong reason:
${gaps}"
}

# ---------------------------------------------------------------------------
# The shape of the body that ships this checker. coder_script
# "ez_micro_plan_command" in both main.tf twins renders EZMP_BODY with the two
# payloads plus the boot logger inlined; nothing else in the tree gates a
# coder_script body, so a payload that quietly stops arriving is a /ez-micro-plan
# that is simply gone on every workspace built from either twin. These are the
# same invariants tests/bats/ez-skill-authoring.bats pins for the bodies that
# bought their own ceiling for the same reason.
# ---------------------------------------------------------------------------

# ezmp_render_check <dest> - the checker body rendered the way coder_script
# "ez_micro_plan_check" composes it, for a test that runs it. The boot logger comes from
# bats_render_tftpl, which splices in the shipped templates/common/boot-log.lib.sh and
# refuses a caller that brings its own, so the verbs below are the ones an operator reads.
# The payload then goes in as the seed's own bytes rather than a filler token: main.tf
# passes chomp(file(...)) and the here-doc closes on its own line, so a test that claims a
# refreshed copy is byte-identical to the seed can only make that claim over a render that
# carries the seed.
ezmp_render_check() {
  local dest="${1}" sentinel="__EVO_T1_PLAN_CHECK_PAYLOAD__"
  bats_render_tftpl "${REPO_ROOT}/templates/common/${EZMP_CHECK_BODY}" "${dest}" \
    ez_micro_plan_plan_check="${sentinel}" || return 1
  local staged="${dest}.splice"
  awk -v seed="${CHECKER}" -v mark="${sentinel}" '
    $0 == mark {
      n = 0
      while ((getline line < seed) > 0) { rows[n++] = line }
      while (n > 0 && rows[n - 1] == "") { n-- }
      for (i = 0; i < n; i++) { print rows[i] }
      close(seed)
      next
    }
    { print }
  ' "${dest}" >"${staged}"
  mv "${staged}" "${dest}"
}

# ezmp_home <dir> - a scratch HOME with both skill homes present and no checker in
# either, which is the state the body has to reason about.
ezmp_home() {
  mkdir -p "${1}/.coder/skills/ez-micro-plan/scripts" "${1}/.agents/skills/ez-micro-plan/scripts"
}

@test "ez-micro-plan seed: both payloads are refreshed under the marker contract" {
  # What this pinned before: both payloads, both homes, absent-only -- four guards, and
  # any writer outside one of them was a failure. That was the bug for the checker:
  # absent-only froze the program every plan_check.py run shells out to at whatever build
  # first created it, so every rule the seed gained afterwards was silently unenforced in
  # a live workspace. The prose moved onto the same contract one class later for the same
  # reason: the runbook is the text that tells a parent to run that checker, so a fix: to
  # it on main that never reaches a workspace that already booted leaves every fleet
  # following the instructions the first boot happened to catch.
  # What it pins now is the repository's own ownership rule -- a file whose bytes spell
  # the stack marker is stack-owned and gets re-materialized, a marker-free file is the
  # operator's and is left alone -- plus the comparator that decides "already current",
  # both read out of scripts/lib/config_seed.sh rather than restated, because a marker
  # spelled with one drifted space silently turns a stack-owned file into a user-owned
  # one. The mkdir stays asserted: a guard that covers the write but not the directory
  # protects nothing. And the ~/.agents copy stays a cp of whatever the ~/.coder copy now
  # holds, because two inline bodies drift and the CLI's first-match-wins dedupe then
  # decides which of the two actually runs.
  local body seed marker
  for body in "${EZMP_BODIES[@]}"; do
    [[ -f "${REPO_ROOT}/templates/common/${body}" ]] ||
      skip "the seed body is not reachable at ${REPO_ROOT}/templates/common/${body}"
  done
  [[ -f "${REPO_ROOT}/scripts/lib/config_seed.sh" ]] ||
    skip "scripts/lib/config_seed.sh is not in the tree to read the marker from"
  marker="$(sed -n "s/^STACK_MARKER_TEXT='\(.*\)'$/\1/p" \
    "${REPO_ROOT}/scripts/lib/config_seed.sh" | tail -n 1)"
  [[ -n ${marker} ]] || fail "config_seed.sh no longer defines STACK_MARKER_TEXT"

  local i target dir n bad guards
  # The prose skill writes through the body's one shared predicate, exactly as the
  # checker writes through its evo_t1_serve: the link refusal, the marker probe and the
  # comparison are spelled once for the whole body rather than inlined per site, because
  # this file is a coder_script payload weighed against a byte bound and a guard copied
  # to two places is a guard a later edit fixes in one. The needles are the lib's own --
  # the marker is read out of config_seed.sh above, not restated here.
  for i in "${!EZMP_TARGETS[@]}"; do
    [[ ${EZMP_TARGETS[i]} == "ez-micro-plan/SKILL.md" ]] || continue
    seed="${REPO_ROOT}/templates/common/${EZMP_BODIES[i]}"
    target="${EZMP_TARGETS[i]//[.]/\\.}"
    dir="$(dirname "${EZMP_TARGETS[i]}")"
    dir="${dir//[.]/\\.}"
    # The three states, and the link refusal that precedes them, live in one predicate
    # this body calls twice -- the shape stack-advisors.sh.tftpl landed, kept here because
    # a guard inlined at each write is a guard a later edit fixes in one place only.
    assert_contains_file "${EZMP_TARGETS[i]} guard refuses a symlink at the path and above" \
      "${seed}" '^  if \[ -L "\$1" \] \|\| \[ -L "\$\(dirname "\$1"\)" \]; then$'
    assert_contains_file "${EZMP_TARGETS[i]} guard takes absence as its first reason" \
      "${seed}" '^  if \[ ! -f "\$1" \]; then$'
    assert_contains_file "${EZMP_TARGETS[i]} guard reads the marker as config_seed.sh" \
      "${seed}" "grep -qs '${marker//./\\.}' \"\\\$1\""
    assert_contains_file "${EZMP_TARGETS[i]} guard reads the JSON marker spelling too" \
      "${seed}" "grep -qs '\"__evoT1Stack\": true' \"\\\$1\""
    assert_contains_file "${EZMP_TARGETS[i]} guard compares against the managed copy" \
      "${seed}" '^    cmp -s "\$2" "\$1" && return 1$'
    assert_contains_file "${EZMP_TARGETS[i]} guard names a marker-free copy out loud" \
      "${seed}" '^      boot_note "\$1 is the operator'
    n="$(grep -cE '^writable\(\) \{$' "${seed}" || true)"
    assert_eq "${EZMP_TARGETS[i]} has exactly one predicate to ask" "1" "${n}"
    assert_contains_file "${EZMP_TARGETS[i]} coder mkdir" "${seed}" \
      'mkdir -p "\$HOME/\.coder/skills/'"${dir}"'" 2>/dev/null'
    assert_contains_file "${EZMP_TARGETS[i]} coder cat" "${seed}" \
      'cat >"\$HOME/\.coder/skills/'"${target}"'" '"$(hdoc_open)"
    # Both writes ask that one predicate and nothing else, and the twin names the managed
    # coder copy as what it compares against -- the comparison the function that stages
    # and compares, seed_container_seed() in scripts/lib/config_seed.sh, makes
    # before it rewrites, so a start where nothing moved writes nothing.
    n="$(grep -cE '^if writable "\$HOME/\.(coder|agents)/skills/' "${seed}" || true)"
    assert_eq "${EZMP_TARGETS[i]} both writes ask the one predicate" "2" "${n}"
    assert_contains_file "${EZMP_TARGETS[i]} twin gives the predicate the managed copy" \
      "${seed}" '^  "\$HOME/\.coder/skills/'"${target}"'" &&$'
    assert_contains_file "${EZMP_TARGETS[i]} twin copies only from a source that landed" \
      "${seed}" '^  \[ -f "\$HOME/\.coder/skills/'"${target}"'" \]; then$'
    assert_contains_file "${EZMP_TARGETS[i]} agents mkdir" "${seed}" \
      'mkdir -p "\$HOME/\.agents/skills/'"${dir}"'" 2>/dev/null'
    assert_contains_file "${EZMP_TARGETS[i]} copies the managed coder copy" "${seed}" \
      'cp "\$HOME/\.coder/skills/'"${target}"'" \\'
    assert_contains_file "${EZMP_TARGETS[i]} lands it in the agents home" "${seed}" \
      '"\$HOME/\.agents/skills/'"${target}"'" 2>/dev/null'
    n="$(grep -cF -- "cat >\"\$HOME/.agents/skills/" "${seed}" || true)"
    assert_eq "${EZMP_TARGETS[i]} never gets its own here-doc on the agents side" "0" "${n}"
  done
  # No write in either body may sit behind a guard that asks only whether the file is
  # there: "only while absent" is precisely the class that let a stale checker, and then a
  # stale runbook, live out the life of every workspace that had booted once.
  guards=0
  for body in "${EZMP_BODIES[@]}"; do
    seed="${REPO_ROOT}/templates/common/${body}"
    n="$(grep -cE '^if \[ ! -f "\$HOME/\.(coder|agents)/skills/' "${seed}" || true)"
    guards=$((guards + n))
  done
  assert_eq "neither body writes behind an absent-only guard" "0" "${guards}"

  seed="${REPO_ROOT}/templates/common/${EZMP_CHECK_BODY}"
  # One here-doc, staged outside both homes: the payload pays the single-argument ceiling
  # once and every write below compares against or copies from that one file.
  assert_contains_file "the checker is staged once into the boot's own scratch file" "${seed}" \
    '^ *cat >"\$evo_t1_staged" '"$(hdoc_open)"
  # The three decisions, each spelled once, and spelled the lib's way.
  assert_contains_file "the ownership test is the stack marker as config_seed.sh spells it" \
    "${seed}" "grep -qs '${marker//./\\.}' \"\\\$evo_t1_file\""
  assert_contains_file "the drift test is cmp -s, the same comparator config_seed.sh runs" \
    "${seed}" '^  elif cmp -s "\$evo_t1_src" "\$evo_t1_file"; then$'
  assert_contains_file "a planted symlink is refused before the marker is read" "${seed}" \
    '^  if \[ -L "\$evo_t1_file" \]; then$'
  assert_contains_file "the operator's own copy is named on the log, not skipped in silence" \
    "${seed}" '^    evo_t1_note="is the operator'
  assert_contains_file "a drifted copy is written by cp of the source, not a second here-doc" \
    "${seed}" '^    cp "\$evo_t1_src" "\$evo_t1_file" 2>/dev/null || true$'
  n="$(grep -cF -- 'cp "$evo_t1_src" "$evo_t1_file" 2>/dev/null || true' "${seed}" || true)"
  assert_eq "both writes that can land the checker go through the one source" "2" "${n}"
  assert_contains_file "a write is read back before it is claimed" "${seed}" \
    '^    if cmp -s "\$evo_t1_src" "\$evo_t1_file"; then$'
  # One call site per verb: every boot body on the agent shares one log budget, and
  # tests/bats/boot-log.bats holds the fleet's total to 400 of them.
  for bad in ok note warn; do
    n="$(grep -cE "^[[:space:]]*boot_${bad} " "${seed}" || true)"
    assert_eq "the body narrates boot_${bad} from exactly one site" "1" "${n}"
  done
  # The twin is a cp of the managed home, so the pair cannot end up two programs; the
  # managed home is served from the staged seed.
  assert_contains_file "the managed copy is served from the staged seed" "${seed}" \
    '^evo_t1_serve \.coder "\$evo_t1_staged"$'
  assert_contains_file "the twin is served from what the managed home now holds" "${seed}" \
    '^evo_t1_serve \.agents "\$HOME/\.coder/skills/ez-micro-plan/scripts/plan_check\.py"$'
  # The marker the body tests for has to be the lib's spelling and nothing else, because
  # a near-miss in this file silently un-manages every checker in every workspace.
  bad="$(grep -oE 'managed-by:[[:space:]]*[A-Za-z0-9_-]+' "${seed}" | grep -vxF -- "${marker}" || true)"
  assert_eq "the body spells no near-miss of the stack marker" "" "${bad}"
  # The walk the old contract ran on absent guards, kept for this body in the shape it
  # now has: no writer may run outside evo_t1_serve except the staging of the payload and
  # its own removal, which is what catches a write added beside the three-state decision
  # rather than inside it.
  bad="$(awk '
    /^#/ { next }
    /^evo_t1_serve\(\) \{/ { serve = 1; next }
    /^\}$/ { serve = 0 }
    /(^|[[:space:]])(cat|cp|mkdir|touch|tee)[[:space:]]/ && !serve &&
      $0 !~ /cat >"\$evo_t1_staged"/ { print NR ": " $0; bad = 1 }
    END { exit bad }
  ' "${seed}")" || true
  if [ -n "${bad}" ]; then
    printf 'FAIL: %s writes outside evo_t1_serve:\n%s\n' "${seed}" "${bad}" >&2
    return 1
  fi
  # And no literal write to either skills path survives in it, which is the shape a
  # guard-free direct write takes.
  n="$(grep -cE '(cat >|cp |mkdir -p )"?\$HOME/\.(coder|agents)/skills' "${seed}" || true)"
  assert_eq "the checker body reaches neither home by a literal path" "0" "${n}"
}

@test "ez-micro-plan seed: a marker-free checker survives the boot untouched and says so" {
  # The half of the contract that keeps this a safe change: an operator who took the
  # checker over keeps it. Back-dated mtimes are what make "survives" mean more than
  # "still there" -- a body that rewrote the same bytes would leave the bytes alone and
  # move the mtime -- and the cksum of the whole tree catches a write anywhere else in
  # either home. The control beside it is the non-vacuity half: byte-for-byte the same
  # home, the marker added, and the copy is replaced. Without that second home this test
  # is green for any body that simply never writes anything, which is the bug it is
  # supposed to catch, not the contract.
  local home control rendered f before after m0 m1
  home="${BATS_TEST_TMPDIR}/operator-owned"
  control="${BATS_TEST_TMPDIR}/marker-added"
  rendered="${BATS_TEST_TMPDIR}/check-body.sh"
  ezmp_render_check "${rendered}" || fail "the checker body did not render"
  for f in "${home}" "${control}"; do
    ezmp_home "${f}"
    local d
    for d in .coder .agents; do
      printf 'print("the operator wrote this checker")\n' \
        >"${f}/${d}/skills/ez-micro-plan/scripts/plan_check.py"
      touch -d '2000-01-01 00:00:00' "${f}/${d}/skills/ez-micro-plan/scripts/plan_check.py"
    done
  done
  printf '# managed-by: evo-t1-coder-stack\n' \
    >>"${control}/.coder/skills/ez-micro-plan/scripts/plan_check.py"

  m0="$(stat -c %Y "${home}/.coder/skills/ez-micro-plan/scripts/plan_check.py")"
  before="$(find "${home}/.coder" "${home}/.agents" -type f -exec cksum {} \; | sort)"
  run env HOME="${home}" sh "${rendered}"
  [ "${status}" -eq 0 ] || { printf 'the body failed a home of operator-owned checkers: %s\n' "${output}" >&2; return 1; }
  after="$(find "${home}/.coder" "${home}/.agents" -type f -exec cksum {} \; | sort)"
  assert_eq "an operator's checker survives the boot byte for byte" "${before}" "${after}"
  for f in .coder .agents; do
    m1="$(stat -c %Y "${home}/${f}/skills/ez-micro-plan/scripts/plan_check.py")"
    assert_eq "the ${f} mtime proves nothing was written there" "${m0}" "${m1}"
  done
  # Named once on the log per home: a stale checker nobody mentions is how this bug
  # arrived in the first place.
  n="$(printf '%s\n' "${output}" | grep -c "is the operator's own" || true)"
  assert_eq "the boot log names both untouched copies" "2" "${n}"

  # The control: same bytes, marker added to one copy, and that copy is replaced while
  # its marker-free twin is left alone.
  run env HOME="${control}" sh "${rendered}"
  [ "${status}" -eq 0 ] || { printf 'the body failed the control home: %s\n' "${output}" >&2; return 1; }
  cmp -s "${control}/.coder/skills/ez-micro-plan/scripts/plan_check.py" "${CHECKER}" || {
    printf 'FAIL: the marker-marked control copy was left stale, so the marker test is not what decides the write\n' >&2
    return 1; }
  assert_contains_file "the marker-free twin of the control is still the operator's" \
    "${control}/.agents/skills/ez-micro-plan/scripts/plan_check.py" \
    'the operator wrote this checker'
}

@test "ez-micro-plan seed: a marked checker holding stale bytes is replaced by the seed's own bytes" {
  # This is the failure the change exists to end: a workspace created before an upgrade
  # kept answering plan_check.py --ready with the 544-line build it first booted with,
  # because the copy was absent-only and the seed had moved on. Both homes are planted
  # with a marked copy that is deliberately not the seed -- the pre-run cmp is the
  # non-vacuity side, and without it the assertion below would be satisfied by a fixture
  # that started out current. Zero warnings and zero failed is the other half: a cp that
  # silently failed leaves the home exactly as stale as it was.
  local home rendered f
  home="${BATS_TEST_TMPDIR}/stale-marked"
  rendered="${BATS_TEST_TMPDIR}/check-body.sh"
  ezmp_render_check "${rendered}" || fail "the checker body did not render"
  ezmp_home "${home}"
  for f in .coder .agents; do
    printf '# managed-by: evo-t1-coder-stack\nprint("the build this workspace booted with")\n' \
      >"${home}/${f}/skills/ez-micro-plan/scripts/plan_check.py"
    if cmp -s "${home}/${f}/skills/ez-micro-plan/scripts/plan_check.py" "${CHECKER}"; then
      fail "the planted stale copy already is the seed, so the cmp below proves nothing"
    fi
  done
  run env HOME="${home}" sh "${rendered}"
  [ "${status}" -eq 0 ] || { printf 'the body failed a home of stale checkers: %s\n' "${output}" >&2; return 1; }
  for f in .coder .agents; do
    cmp -s "${home}/${f}/skills/ez-micro-plan/scripts/plan_check.py" "${CHECKER}" || {
      printf 'FAIL: the %s copy is still not the seed this checkout ships\n' "${f}" >&2
      return 1; }
    assert_contains_file "the ${f} copy the boot landed carries the marker it was matched on" \
      "${home}/${f}/skills/ez-micro-plan/scripts/plan_check.py" 'managed-by: evo-t1-coder-stack'
  done
  printf '%s\n' "${output}" | grep -q '^summary: 2 ok, 0 warnings, 0 failed ' || {
    printf 'FAIL: the run did not report the two refreshes it made: %s\n' \
      "$(printf '%s\n' "${output}" | grep '^summary:' || true)" >&2
    return 1; }
  printf '%s\n' "${output}" | grep -q '^ok: \.coder copy of ez-micro-plan/scripts/plan_check\.py refreshed from the seed$' || {
    printf 'FAIL: the boot refreshed the managed copy without saying so: %s\n' "${output}" >&2
    return 1; }
}

@test "ez-micro-plan seed: a marked checker that already matches is left in place and the twin ends up identical" {
  # No needless rewrite: a workspace boot has better things to do than rewrite 86 KB it
  # already holds, and the boot that rewrote anyway was indistinguishable from one that
  # refreshed. The paired control is in the same home -- the managed copy is current and
  # back-dated, its twin is marked and stale -- so one cmp -s branch is exercised both
  # ways in one run: the current copy keeps its mtime, the drifted copy loses its. The
  # third claim is the one the twin rule exists for: after the boot the two homes hold
  # the same program, which is what first-match-wins dedupe depends on.
  local home rendered mtime m0 before after
  home="${BATS_TEST_TMPDIR}/one-current-one-stale"
  rendered="${BATS_TEST_TMPDIR}/check-body.sh"
  ezmp_render_check "${rendered}" || fail "the checker body did not render"
  ezmp_home "${home}"
  cp "${CHECKER}" "${home}/.coder/skills/ez-micro-plan/scripts/plan_check.py"
  touch -d '2000-01-01 00:00:00' "${home}/.coder/skills/ez-micro-plan/scripts/plan_check.py"
  m0="$(stat -c %Y "${home}/.coder/skills/ez-micro-plan/scripts/plan_check.py")"
  printf '# managed-by: evo-t1-coder-stack\nprint("the twin fell behind")\n' \
    >"${home}/.agents/skills/ez-micro-plan/scripts/plan_check.py"
  run env HOME="${home}" sh "${rendered}"
  [ "${status}" -eq 0 ] || { printf 'the body failed a mixed home: %s\n' "${output}" >&2; return 1; }
  mtime="$(stat -c %Y "${home}/.coder/skills/ez-micro-plan/scripts/plan_check.py")"
  assert_eq "the copy that already matches was not rewritten" "${m0}" "${mtime}"
  printf '%s\n' "${output}" | grep -q '^note: \.coder copy of ez-micro-plan/scripts/plan_check\.py already matches this build$' || {
    printf 'FAIL: the boot rewrote or silently skipped a current copy instead of saying it matched: %s\n' \
      "${output}" >&2
    return 1; }
  [ "${mtime}" != "$(stat -c %Y "${home}/.agents/skills/ez-micro-plan/scripts/plan_check.py")" ] || {
    printf 'FAIL: the stale twin kept its mtime, so cmp -s cannot tell a drifted copy from a current one\n' >&2
    return 1; }
  cmp -s "${home}/.coder/skills/ez-micro-plan/scripts/plan_check.py" \
    "${home}/.agents/skills/ez-micro-plan/scripts/plan_check.py" || {
    printf 'FAIL: the two homes disagree, so first-match-wins decides which plan_check.py runs\n' >&2
    return 1; }
  # A second start over a home that is now current writes nothing at all -- the claim the
  # absent-only contract used to earn by doing nothing, earned here by comparing.
  before="$(find "${home}/.coder" "${home}/.agents" -type f -exec cksum {} \; | sort)"
  run env HOME="${home}" sh "${rendered}"
  [ "${status}" -eq 0 ] || { printf 'the second start exited %s\n' "${status}" >&2; return 1; }
  after="$(find "${home}/.coder" "${home}/.agents" -type f -exec cksum {} \; | sort)"
  assert_eq "the second start rewrote nothing" "${before}" "${after}"
  printf '%s\n' "${output}" | grep -q '^summary: 0 ok, 0 warnings, 0 failed ' || {
    printf 'FAIL: a boot that wrote nothing claimed writes: %s\n' \
      "$(printf '%s\n' "${output}" | grep '^summary:' || true)" >&2
    return 1; }
  # And the boot's own scratch file is gone: a body that staged the payload into a path
  # it never removed would leave 86 KB per boot in the tmp dir of every workspace.
  n="$(find "${BATS_TEST_TMPDIR}" -maxdepth 1 -name 'evo-t1-plan-check.*' | wc -l | tr -d ' ')"
  assert_eq "the staged payload is cleaned up" "0" "${n}"
}

@test "ez-micro-plan seed: a planted symlink at either copy is refused and its target survives" {
  # The marker test reads the file a path points at, so once the body could overwrite a
  # file that exists, a link aimed at something the operator cares about -- their own
  # AGENTS.md, say -- satisfied the marker test and got that file replaced with the seed.
  # The refusal is the only thing standing between the two, and it has to be visible in
  # the log rather than quiet, or a workspace comes up with no checker and no clue.
  local home rendered victim n
  home="${BATS_TEST_TMPDIR}/planted-link"
  rendered="${BATS_TEST_TMPDIR}/check-body.sh"
  ezmp_render_check "${rendered}" || fail "the checker body did not render"
  mkdir -p "${home}/victim"
  printf 'managed-by: evo-t1-coder-stack\na file this body does not own\n' >"${home}/victim/plan_check.py"
  ezmp_home "${home}"
  ln -s "${home}/victim/plan_check.py" "${home}/.coder/skills/ez-micro-plan/scripts/plan_check.py"
  run env HOME="${home}" sh "${rendered}"
  [ "${status}" -eq 0 ] || { printf 'the body failed a home holding a planted link: %s\n' "${output}" >&2; return 1; }
  [ -L "${home}/.coder/skills/ez-micro-plan/scripts/plan_check.py" ] || {
    printf 'FAIL: the planted link was replaced by a real file\n' >&2
    return 1; }
  assert_contains_file "the file the link aimed at is untouched" "${home}/victim/plan_check.py" \
    'a file this body does not own'
  printf '%s\n' "${output}" | grep -q \
    '^warning: \.coder copy of ez-micro-plan/scripts/plan_check\.py is a symlink' || {
    printf 'FAIL: the body wrote past a planted symlink without saying so: %s\n' "${output}" >&2
    return 1; }
  assert_file_exists "the twin still lands from the managed home's target" \
    "${home}/.agents/skills/ez-micro-plan/scripts/plan_check.py"
}

@test "ez-micro-plan seed: each payload arrives through a quoted here-doc fed by exactly its map keys" {
  # An UNQUOTED delimiter lets the shell expand the dollar-brace text the skill and the
  # checker are made of while the boot runs, so the file that lands is not the payload;
  # a tag that is not exactly twice in the body is a here-doc that never terminates, so
  # the boot swallows the rest of the script; and an opener whose next line is not the
  # interpolation is an empty payload behind a guard that still logs a boot_ok. The
  # interpolation set is pinned in both directions because a key main.tf fills that the
  # body never renders spends the single-argument ceiling on bytes nobody reads, and an
  # extra token is a hole where a payload used to be.
  local body seed
  for body in "${EZMP_BODIES[@]}"; do
    [[ -f "${REPO_ROOT}/templates/common/${body}" ]] ||
      skip "the seed body is not reachable at ${REPO_ROOT}/templates/common/${body}"
  done
  local i tag key n after want got riding
  # One quoted here-doc per payload, counted in the body the payload actually rides: the
  # checker's here-doc moved out with it, so a tally kept on one file reads a payload
  # that arrived elsewhere as a delimiter that never opened.
  for body in "${EZMP_BODIES[@]}"; do
    seed="${REPO_ROOT}/templates/common/${body}"
    riding=0
    for i in "${!EZMP_BODIES[@]}"; do
      if [[ ${EZMP_BODIES[i]} == "${body}" ]]; then
        riding=$((riding + 1))
      fi
    done
    n="$(grep -cE -- "$(hdoc_open)'[A-Z_]+_EOF'" "${seed}" || true)"
    assert_eq "${body} holds one quoted here-doc per payload" "${riding}" "${n}"
  done
  for i in "${!EZMP_TAGS[@]}"; do
    seed="${REPO_ROOT}/templates/common/${EZMP_BODIES[i]}"
    tag="${EZMP_TAGS[i]}"
    key="${EZMP_KEYS[i]}"
    n="$(grep -cF -- "${tag}" "${seed}" || true)"
    assert_eq "${tag} appears exactly twice (opener + closer)" "2" "${n}"
    n="$(grep -cF -- "$(hdoc_open)'${tag}'" "${seed}" || true)"
    assert_eq "${tag} opens quoted exactly once" "1" "${n}"
    n="$(grep -cFx -- "${tag}" "${seed}" || true)"
    assert_eq "${tag} closes alone on its own line" "1" "${n}"
    after="$(grep -A 1 -F -- "$(hdoc_open)'${tag}'" "${seed}" | tail -n 1)"
    assert_eq "${tag} is fed by its payload interpolation" "\${${key}}" "${after}"
    n="$(grep -cF -- "\${${key}}" "${seed}" || true)"
    assert_eq "${key} is rendered exactly once by the body" "1" "${n}"
  done
  for i in "${!EZMP_KEYS[@]}"; do
    seed="${REPO_ROOT}/templates/common/${EZMP_BODIES[i]}"
    want="$(printf '%s\n' boot_log_lib "${EZMP_KEYS[i]}" | sort | tr '\n' ' ')"
    got="$(seed_interps "${seed}" | tr '\n' ' ')"
    assert_eq "${EZMP_BODIES[i]} consumes exactly its payload key plus the boot logger" \
      "${want}" "${got}"
  done
}

@test "ez-micro-plan seed: both bodies are plain-ASCII POSIX sh coder_script bodies" {
  # Coder hands every coder_script.script to sh, not bash, and the agent execs it as
  # one argument: a bashism is a script that dies at boot and leaves the home
  # unseeded, and a stray CR or non-ASCII byte reaches every workspace of both twins
  # as text a byte-wise comparison reads as a different file. The ledger lines are the
  # body's only report to the operator, and they belong to the library main.tf
  # interpolates - a body that grew its own copy has a summary nobody reads. The
  # checker rides its own body since the one-ceiling split, so the gate walks every
  # body in the family and says which one failed in every message.
  local body seed stray n_cr n_defs i label
  local -a boot_labels=("micro-plan planner" "micro-plan checker")
  [[ ${#boot_labels[@]} -eq ${#EZMP_BODIES[@]} ]] || {
    printf 'FAIL: EZMP_BODIES and the boot labels each body opens with are out of step\n' >&2
    return 1
  }
  for i in "${!EZMP_BODIES[@]}"; do
    body="${EZMP_BODIES[i]}"
    seed="${REPO_ROOT}/templates/common/${body}"
    label="${boot_labels[i]}"
    [[ -f ${seed} ]] || skip "the seed body is not reachable at ${seed}"
    assert_eq "${body}: it opens with a POSIX shebang" '#!/bin/sh' "$(head -n 1 "${seed}")"
    assert_eq "${body}: it closes with a successful exit" 'exit 0' "$(tail -n 1 "${seed}")"
    assert_contains_file "${body}: it treats an unset variable as an error" "${seed}" '^set -u$'
    assert_contains_file "${body}: it opens the boot ledger" "${seed}" "^boot_begin \"${label}\""
    assert_contains_file "${body}: it closes the boot ledger" "${seed}" '^boot_summary$'
    n_defs="$(grep -cE '^boot_(begin|ok|note|warn|summary)\(\)' "${seed}" || true)"
    assert_eq "${body}: it borrows the boot logger instead of carrying its own" "0" "${n_defs}"
    stray="$(tr -d '\0-\177' <"${seed}" | wc -c | tr -d ' ')"
    if [ "${stray}" -ne 0 ]; then
      printf 'FAIL: %s holds %s non-ASCII byte(s)\n' "${seed}" "${stray}" >&2
      LC_ALL=C grep -n '[^ -~]' "${seed}" >&2
      return 1
    fi
    n_cr="$(grep -c $'\r' "${seed}" || true)"
    assert_eq "${body}: it carries no carriage return" "0" "${n_cr}"
    run sh -n "${seed}"
    [[ ${status} -eq 0 ]] || {
      printf 'FAIL: sh -n rejected the seed body %s:\n%s\n' "${body}" "${output}" >&2
      return 1
    }
  done
}

@test "ez-micro-plan seed: both twins measure the body and every payload it inlines" {
  # scripts/lib/startup_size.awk is what keeps the one-argument ceiling honest, and
  # this body is a second resource precisely to buy a second ceiling: a payload the
  # reader emits no record for is bytes nobody weighs, and that failure surfaces as a
  # workspace that comes up reporting "A startup script has failed" rather than as a
  # refused push. HEREDOC, OTHER and CLASH are the reader's own ways of saying it could
  # not measure the body at all.
  local twin out name esc n tab body esc_body i
  tab="$(printf '\t')"
  [[ -f "${REPO_ROOT}/scripts/lib/startup_size.awk" ]] ||
    skip "startup_size.awk is not reachable under ${REPO_ROOT}/scripts/lib"
  for twin in workspace devcontainer; do
    out="$(awk -f "${REPO_ROOT}/scripts/lib/startup_size.awk" \
      "${REPO_ROOT}/templates/${twin}/main.tf")"
    # Each body is weighed against its own rows: the reader keys a record by the body it
    # emits from, so a payload billed under the body it no longer rides is bytes nobody
    # weighs, and that arrives as a failed workspace rather than a refused push.
    for body in "${EZMP_BODIES[@]}"; do
      esc_body="${body//[.]/\\.}"
      for name in "${body}" boot-log.lib.sh; do
        esc="${name//[.]/\\.}"
        assert_match "the ${twin} twin sizes ${name} inside the ${body} body" \
          "^${esc_body}${tab}${esc}\$" "${out}"
      done
      for i in "${!EZMP_BODIES[@]}"; do
        if [[ ${EZMP_BODIES[i]} == "${body}" ]]; then
          esc="${EZMP_PAYLOADS[i]//[.]/\\.}"
          assert_match "the ${twin} twin sizes ${EZMP_PAYLOADS[i]} inside the ${body} body" \
            "^${esc_body}${tab}${esc}\$" "${out}"
        fi
      done
      n="$(printf '%s\n' "${out}" | grep -cE "^${esc_body}${tab}" || true)"
      assert_eq "the ${twin} twin bills ${body} itself plus the library and its payload" \
        "3" "${n}"
      assert_not_match "the ${twin} twin never reports ${body} as unmeasurable" \
        "^${esc_body}${tab}(HEREDOC|OTHER|CLASH)\$" "${out}"
    done
  done
}

@test "ez-micro-plan seed: the push stage names the body and both payloads" {
  # Both main.tf twins render these three files out of the pushed copy of
  # templates/common/, so a push that shipped without one leaves a template that
  # renders an empty here-doc into every workspace made from it afterwards. That the
  # list agrees with both twins and with the push guard is tests/bats/push-template.bats'
  # claim; what this suite has to hold on its own is that this family's three files are
  # in the guarded list at all, because a payload nobody guards is the one a later edit
  # can drop without anything noticing.
  local lib got p missing
  lib="${REPO_ROOT}/scripts/lib/template-push.sh"
  [[ -f ${lib} ]] || skip "no template-push lib at ${lib}"
  got="$(push_payloads)"
  [[ -n ${got} ]] || {
    printf 'FAIL: %s names no staged payload at all\n' "${lib}" >&2
    return 1
  }
  missing=""
  for p in "${EZMP_PAYLOADS[@]}" "${EZMP_BODY}"; do
    list_has "${got}" "${p}" || missing="${missing}${p} "
  done
  assert_eq "the staged-payload guard covers the planner body and its payloads" \
    "" "${missing}"
}

@test "a wave the fleet fills to its last stream stays silent" {
  # The warning exists to catch a split left coarse. It is wrong when the wave spent
  # every stream the fleet has with slots still free AND every child in it already costs
  # one stream: there is nothing left to split, so the fleet, not the plan, is what is
  # full. T01-T08 are in the Ledger and T07 was hung off T01 to keep the opening wave
  # inside the six streams this plan declares; T10-T15 are six one-stream mappers at the
  # level the rule consults, and T16 keeps real work at level 2 so the level is genuinely
  # consulted rather than skipped as the deepest.
  LEDGER_DONE="T01 T02 T03 T04 T05 T06 T07 T08"
  task_set T07 7 "T01"
  add_task "T10|map the retry surface into ctx/L1-map.md|map|explore|-|L0, L1-map|T01|9|ctx/L1-map.md names every retry file|results/T10.md"
  add_task "T11|map the budget surface into ctx/L1-map.md|map|explore|-|L0, L1-map|T01|9|ctx/L1-map.md names every budget file|results/T11.md"
  add_task "T12|map the quota surface into ctx/L1-map.md|map|explore|-|L0, L1-map|T01|9|ctx/L1-map.md names every quota file|results/T12.md"
  add_task "T13|map the cache surface into ctx/L1-map.md|map|explore|-|L0, L1-map|T01|9|ctx/L1-map.md names every cache file|results/T13.md"
  add_task "T14|map the retry-cache surface into ctx/L1-map.md|map|explore|-|L0, L1-map|T01|9|ctx/L1-map.md names every retry-cache file|results/T14.md"
  add_task "T15|map the lane surface into ctx/L1-map.md|map|explore|-|L0, L1-map|T01|9|ctx/L1-map.md names every lane file|results/T15.md"
  add_task "T16|cover the retry helper in tests/bats/search-retry.bats|tests|general-purpose|tests/bats/search-retry.bats|L0, L1-tests|T10|9|\`bazelisk test //tests:bats_search_retry_test\`|results/T16.md"
  panel_needs "T01, T02, T03, T04, T05, T06, T07, T08, T16"
  write_plan
  set_fleet 6
  check --ready --slots 8
  [[ ${status} -eq 0 ]] || report_status
  assert_match "the wave took the fleet to its last stream" \
    'cost: 6 streams of 6' "${stderr}"
  assert_match "six children went out while two slots stayed free" \
    'ready: 6 | wave: 6 | slots: 8' "${stderr}"
  assert_match "a full fleet of one-stream children is not a coarse split" \
    '0 errors, 0 warnings' "${output}"
  assert_not_match "the level rule held its tongue" 'tasks wide against' "${output}"

  # Matched pair, differing by one `spawns:`. The same six mappers now hold one that
  # brings 5 children of its own, so that one task alone takes the whole fleet and five
  # mappers are stranded behind it. The fleet is exactly as full as it was and the advice
  # is now true: splitting that mapper into two thinner tasks puts more children on the
  # same six streams, which is the whole thing the width rule exists to say.
  set_spawns T10 5
  check --ready --slots 8
  [[ ${status} -eq 1 ]] || report_status
  assert_match "a wave holding a spawner is a split the parent can still fix" \
    "$(wave_refusal 2 1 8)" "${output}"
}

@test "the forecast skips a heavy candidate the way the dispatcher does" {
  # Matched pair with the test above, and the reason one function now fills both waves:
  # the dispatcher skips a candidate too heavy for the streams still free and lets a
  # cheaper ready task behind it join, while the forecast used to stop dead at that
  # candidate. It then reported a wave narrower than the one about to go out and warned
  # about it. T12 costs 7 of the 8 streams and cannot fit behind T08, T10 and T11, so it
  # is skipped and T13 takes the last slot: four wide, no finding.
  LEDGER_DONE="T01"
  add_task "T10|map the retry surface into ctx/L1-map.md|map|explore|-|L0, L1-map|T01|9|ctx/L1-map.md names every retry file|results/T10.md"
  add_task "T11|map the budget surface into ctx/L1-map.md|map|explore|-|L0, L1-map|T01|9|ctx/L1-map.md names every budget file|results/T11.md"
  add_task "T12|map the quota surface into ctx/L1-map.md|map|explore|-|L0, L1-map|T01|9|ctx/L1-map.md names every quota file|results/T12.md"
  add_task "T13|map the cache surface into ctx/L1-map.md|map|explore|-|L0, L1-map|T01|9|ctx/L1-map.md names every cache file|results/T13.md"
  add_task "T14|cover the retry helper in tests/bats/search-retry.bats|tests|general-purpose|tests/bats/search-retry.bats|L0, L1-tests|T10|9|\`bazelisk test //tests:bats_search_retry_test\`|results/T14.md"
  panel_needs "T01, T02, T03, T04, T05, T06, T07, T08, T14"
  write_plan
  set_fleet 8
  set_spawns T12 6
  check --ready --slots 4
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "a wave that fills its slots is not narrow" 'tasks wide against' "${output}"

  # And the same plan with the cheap task behind the heavy one removed shows the refusal
  # still fires, so the silence above is the skip filling the slot and not a rule that
  # stopped speaking: 3 of 8 streams went out, 5 stayed free, and the one task that
  # would have filled the level is the fat one the plan could have split.
  reset_fixture
  add_task "T10|map the retry surface into ctx/L1-map.md|map|explore|-|L0, L1-map|T01|9|ctx/L1-map.md names every retry file|results/T10.md"
  add_task "T11|map the budget surface into ctx/L1-map.md|map|explore|-|L0, L1-map|T01|9|ctx/L1-map.md names every budget file|results/T11.md"
  add_task "T12|map the quota surface into ctx/L1-map.md|map|explore|-|L0, L1-map|T01|9|ctx/L1-map.md names every quota file|results/T12.md"
  add_task "T14|cover the retry helper in tests/bats/search-retry.bats|tests|general-purpose|tests/bats/search-retry.bats|L0, L1-tests|T10|9|\`bazelisk test //tests:bats_search_retry_test\`|results/T14.md"
  panel_needs "T01, T02, T03, T04, T05, T06, T07, T08, T14"
  write_plan
  set_fleet 8
  set_spawns T12 6
  check --ready --slots 4
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the refusal is still alive when the slots really bind" \
    "$(wave_refusal 2 3 4)" "${output}"
}

@test "a skeptic standing at a producer level fills a slot like any other child" {
  # The forecast has to count who would actually go out. A `review:` task owns no file,
  # but the moment the dispatcher sends it it holds a slot and a stream, so a level of
  # two mappers plus that skeptic fills three slots and is not narrow. Counting only the
  # producers reported a wave of 2 against 3 and warned about a wave about to go out 3
  # wide -- the same divergence the dispatcher shares one fill_wave for.
  LEDGER_DONE="T01 T02 T03 T04 T05 T06 T07 T08"
  REVIEW="T09, T20, T21, T30"
  task_set T08 7 "none"
  add_task "T10|map the retry surface|map|explore|-|L0, L1-map|T01|9|ctx/L1-map.md names every retry file|results/T10.md"
  add_task "T11|map the budget surface|map|explore|-|L0, L1-map|T01|9|ctx/L1-map.md names every budget file|results/T11.md"
  add_task "T30|check the retry map against the lane table|review|explore|-|L0, L1-review|T01, T02, T03, T04, T05, T06, T07, T08|6|ctx/L1-review.md names the check|results/T30.md"
  add_task "T16|map the retry helper's callers into ctx/L1-map.md|map|explore|-|L0, L1-map|T10|9|ctx/L1-map.md names every caller|results/T16.md"
  task_set T09 7 "T01, T02, T03, T04, T05, T06, T07, T08"
  write_plan
  set_spawns T10 2
  set_spawns T11 2
  check --ready --slots 3
  [[ ${status} -eq 0 ]] || report_status
  assert_match "the skeptic rode in the wave it was counted in" 'wave: 3 | slots: 3' "${stderr}"
  assert_not_match "a level that fills its slots is not narrow" 'tasks wide against' "${output}"
}

@test "a narrow waves ok value of none waives nothing" {
  # The waiver is a reason, not a checkbox. `narrow waves ok: none` is the empty value
  # wearing a word, and a parent that types the key plus a placeholder has explained
  # nothing, so the thin level is still blamed. The empty form is pinned by its own test
  # above; this is the shape a skeleton copy actually leaves behind.
  add_task "T10|cover the lane cache in tests/bats/search-lane-cache.bats|tests|general-purpose|tests/bats/search-lane-cache.bats|L0, L1-tests|T03|9|\`bazelisk test //tests:bats_search_lane_cache_test\`|results/T10.md"
  add_task "T11|cover the cache reader lane resolution in tests/bats/search-lane-cache-lane.bats|tests|general-purpose|tests/bats/search-lane-cache-lane.bats|L0, L1-tests|T08|9|\`bazelisk test //tests:bats_search_lane_cache_lane_test\`|results/T11.md"
  panel_needs "T01, T02, T03, T04, T05, T06, T07, T08, T10, T11"
  NARROW_OK="none"
  write_plan
  assert_match "the plan carried the key with a placeholder after the colon" \
    '^- narrow waves ok: none$' "$(cat "${PLAN}")"
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "a placeholder waiver did not silence the level" \
    "${WAVE_REFUSAL}" "${output}"
}

@test "a plan narrower than the session's real slots is warned about by name" {
  # The hole this closes: the width rule measured the plan against the number the plan
  # typed, so `slots: 4` in a 15-slot session read as a fleet filled and thirteen seats
  # went out empty. The rendered profile is the witness now, and the finding has to
  # carry both numbers plus the file it read them from -- a parent that cannot tell a
  # stale home from a coarse split cannot fix either.
  write_grok_config '[subagents]' 'enabled = true' 'max_concurrent = 15'
  check
  [[ ${status} -eq 0 ]] || report_status
  assert_match "the warning named the plan's 4 against the session's 15" \
    'Dispatch declares slots: 4, but this session has 15 slots' "${output}"
  assert_match "it named the key the width came from" \
    '[[]subagents[]] max_concurrent in ' "${output}"
  assert_match "and the profile it read it from" "${GROK_CONFIG}" "${output}"
  assert_match "it stayed a warning over the plan's own 4-slot wave" \
    'summary: 11 tasks | 4 lanes | 4 slots | wave width 4 | 0 errors, 1 warnings' "${output}"
}

@test "a plan wider than the session's real slots is refused, not dispatched" {
  # The other side of the same number: a wave the session cannot hold is not a warning,
  # because the spawns past the ceiling are refused rather than queued and the parent
  # finds that out at spawn time instead of here.
  write_grok_config '[subagents]' 'max_concurrent = 15'
  set_slots 99
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the refusal named the plan's 99 against the session's 15" \
    'Dispatch declares slots: 99, but this session has 15 slots' "${output}"
  assert_match "and said a wave that wide cannot go out" \
    'a wave that wide cannot be dispatched' "${output}"
  assert_match "naming the profile it read" "${GROK_CONFIG}" "${output}"
}

@test "--slots overrules both findings, because the caller owns that number" {
  # The override is the escape hatch the rulebook hands the parent, so it must not be
  # second-guessed by a profile: both findings are the plan's claim being measured, and
  # a command line that named the width itself made no claim to measure.
  write_grok_config '[subagents]' 'max_concurrent = 15'
  check --ready --slots 4
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "the under-wide warning stayed home" 'this session has' "${output}"
  assert_match "and the mirror said the number came off the command line" \
    'slots: 4 | slots source: cli | session slots: 15' "${stderr}"
  set_slots 99
  check --ready --slots 4
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "a plan claiming 99 was held to the session either" \
    'this session has' "${output}"
  assert_match "the plan's own ceiling still went out" \
    'summary: 11 tasks | 4 lanes | 4 slots | wave width 4 | 0 errors, 0 warnings' "${output}"
}

@test "a profile that carries both width keys is priced on the smaller" {
  # One [subagents] table can cap the session twice, and the two tools used to answer
  # that pair with two different numbers. scripts/subagent-check.sh prices it on the
  # smaller -- its session_width, scripts/subagent-check.sh:1129, printed at :1476 as
  # "pricing the verdict on the smaller" -- because the lower cap is the one a spawn
  # really queues behind. A checker that took the first key it looked at read 15 here
  # and blessed a 4-slot wave in a session holding 6, in the same run where the CLI said
  # 6. The smaller governs here too, and the finding names the key that answered.
  write_grok_config '[subagents]' 'enabled = true' 'max_concurrent = 15' \
    'sampling_limit = 6' 'max_depth = 2'
  check --json
  [[ ${status} -eq 0 ]] || report_status
  assert_match "the finding named the 6 the profile declares" \
    'but this session has 6 slots' "${output}"
  assert_match "naming which key answered" \
    '[[]subagents[]] sampling_limit in ' "${output}"
  assert_not_match "and the higher cap never priced the session" \
    'this session has 15 slots' "${output}"
  assert_eq "the object carried the resolved session count" "6" "$(json_field slots_configured)"
  assert_eq "and said the plan's number was the one in force" \
    "plan+config" "$(json_field slots_source)"
}

@test "a profile that carries only sampling_limit still sets the ceiling" {
  # The single-key half of the rule, which a profile carrying both cannot show: that key
  # stands in for max_concurrent only while the latter is absent, so a hand-narrowed home
  # carrying it alone is priced on it. A reader that knew only max_concurrent would fall
  # back to the shipped 24 and bless a 4-slot wave in a session holding 6.
  write_grok_config '[subagents]' 'enabled = true' 'sampling_limit = 6' 'max_depth = 2'
  check --json
  [[ ${status} -eq 0 ]] || report_status
  assert_match "the finding named the 6 the profile declares" \
    'but this session has 6 slots' "${output}"
  assert_match "naming which key answered" \
    '[[]subagents[]] sampling_limit in ' "${output}"
  assert_not_match "and the shipped default never answered in its place" \
    'this session has 24 slots' "${output}"
  assert_eq "the object carried the resolved session count" "6" "$(json_field slots_configured)"
  assert_eq "and said the plan's number was the one in force" \
    "plan+config" "$(json_field slots_source)"
}

@test "a profile that answers nothing falls back to the default and says nothing" {
  # Four shapes of "the machine told us nothing": a table carrying neither width key; a
  # file that is not TOML at all, whose `max_concurrent` sits under an unclosed table
  # header so a line-grep would read 15 and blame a session nobody rendered; an empty
  # file; and a path that does not exist. None may refuse the plan and none may claim a
  # ceiling -- a plan has to check clean on a laptop that never rendered a profile.
  local shape
  for shape in "no keys" "not toml" "empty" "missing"; do
    case ${shape} in
      "no keys") write_grok_config '[subagents]' 'enabled = true' 'max_depth = 2' ;;
      "not toml") write_grok_config '[subagents' 'max_concurrent = 15' '=' ;;
      "empty") : >"${GROK_CONFIG}" ;;
      "missing") rm -f "${GROK_CONFIG}" ;;
    esac
    check --json
    assert_eq "${shape}: the plan still checks clean" "0" "${status}"
    assert_not_match "${shape}: no ceiling finding was made" 'this session has' "${output}"
    assert_eq "${shape}: the shipped default is what the object reports" \
      "24" "$(json_field slots_configured)"
    assert_eq "${shape}: the plan's own number stayed in force" \
      "plan" "$(json_field slots_source)"
  done
}

@test "--config names its own profile and outranks the environment variable" {
  # Both seams exist so a caller that keeps more than one profile can say which one is
  # the session, and so this suite never opens the machine's home. The env var carries a
  # width the home does not (9) and the flag another (7), so a reader that fell through
  # to either of the others is caught rather than agreeing by accident.
  local other
  other="$(dirname "${GROK_CONFIG}")/other-config.toml"
  printf '%s\n' '[subagents]' 'max_concurrent = 7' >"${other}"
  write_grok_config '[subagents]' 'max_concurrent = 9'
  check
  [[ ${status} -eq 0 ]] || report_status
  assert_match "the environment variable's own profile answered" \
    'but this session has 9 slots' "${output}"
  assert_match "naming its path" "${GROK_CONFIG}" "${output}"
  check --config "${other}"
  [[ ${status} -eq 0 ]] || report_status
  assert_match "and the flag outranked it" 'but this session has 7 slots' "${output}"
  assert_match "naming the file the flag pointed at" "${other}" "${output}"
}

@test "a plan that names no slots inherits the session's ceiling silently" {
  # The ceiling stops being the plan's to declare: with no `slots:` key the resolved
  # count is the bound, and it is not a finding, because the plan claimed nothing to
  # measure. The mirror still has to say where the number came from.
  write_grok_config '[subagents]' 'max_concurrent = 6'
  drop_slots
  check --ready
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "no finding was made against a plan that claimed nothing" \
    'this session has' "${output}"
  assert_match "the wave ran under the session's own 6" \
    'summary: 11 tasks | 4 lanes | 6 slots | wave width 6 | 0 errors, 0 warnings' "${output}"
  assert_match "and the mirror named the profile as its source" \
    'ready: 7 | wave: 6 | slots: 6 | slots source: config | session slots: 6' "${stderr}"
}

@test "with no profile at all the shipped default is the ceiling, and it says so" {
  # The laptop case, from the other side: nothing was read, so no plan is contradicted,
  # but the default is still what the width rule holds the wave to and the mirror names
  # it as the default rather than pretending a profile said it.
  rm -f "${GROK_CONFIG}"
  drop_slots
  check --ready
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the shipped 24 was the bound the wave was billed against" \
    'wave 1 is 7 tasks wide against 24 slots' "${output}"
  assert_match "and the mirror called it what it is" \
    'ready: 7 | wave: 7 | slots: 24 | slots source: default | session slots: 24' "${stderr}"
  assert_match "naming the path it looked at and could not read" \
    "${GROK_CONFIG}, no width read" "${stderr}"
}

@test "the ceiling keys ride --json for every source they can name" {
  # The two keys are what a dispatcher-driven run quotes, so each of the five sources
  # has to be distinguishable from the object alone: the command line, the plan against
  # a profile, the plan on a bare machine, the profile with no plan claim, and the
  # default. `slots` stays the number in force and `slots_configured` the session's.
  write_grok_config '[subagents]' 'max_concurrent = 15'
  check --json
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "the plan's claim beside a profile is its own source" \
    "plan+config|15|4" "$(json_field slots_source)|$(json_field slots_configured)|$(json_field slots)"
  check --json --slots 4
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "a command line number says where it came from" \
    "cli|15|4" "$(json_field slots_source)|$(json_field slots_configured)|$(json_field slots)"
  rm -f "${GROK_CONFIG}"
  check --json
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "a plan on a bare machine keeps its own number" \
    "plan|24|4" "$(json_field slots_source)|$(json_field slots_configured)|$(json_field slots)"
  write_grok_config '[subagents]' 'max_concurrent = 6'
  drop_slots
  check --json
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "a plan that named none took the profile's count" \
    "config|6|6" "$(json_field slots_source)|$(json_field slots_configured)|$(json_field slots)"
  rm -f "${GROK_CONFIG}"
  check --json
  [[ ${status} -eq 1 ]] || report_status
  assert_eq "and with nothing to read it took the default" \
    "default|24|24" "$(json_field slots_source)|$(json_field slots_configured)|$(json_field slots)"
  assert_eq "the existing keys survived the two new ones beside them" \
    "11|4|24" "$(json_field tasks)|$(json_field lanes)|$(json_field fleet)"
}

@test "the same plan and profile are silent on the checker before this check existed" {
  # The pair that keeps the two ceiling findings from passing vacuously: the identical
  # plan against the identical profile, run through a copy of the checker with the
  # session-agreement check cut out of it. For this plan that copy is HEAD's behaviour
  # -- nothing else in the finding's path is touched -- and it reads the plan's 4 beside
  # the session's 15 and reports a clean 0-error, 0-warning wave. That is the defect the
  # reviewers reproduced, printed here as an assertion.
  local head_copy
  head_copy="$(make_scratch)/plan_check.py"
  write_grok_config '[subagents]' 'max_concurrent = 15'
  head_checker "${head_copy}" || return 1
  run --separate-stderr python3 "${head_copy}" "${PLAN}"
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "the pre-change checker measured the plan against itself" \
    'this session has' "${output}"
  assert_match "and read the under-wide wave as a healthy run" \
    'summary: 11 tasks | 4 lanes | 4 slots | wave width 4 | 0 errors, 0 warnings' "${output}"
  check
  [[ ${status} -eq 0 ]] || report_status
  assert_match "while this checker warns on that very same pair" \
    'Dispatch declares slots: 4, but this session has 15 slots' "${output}"
}

@test "a writers lane the session does not pin is refused, naming the roles and the alias" {
  # The hole this closes: the skill body tells the parent to copy the writers' alias out
  # of [subagents.models] into `writers lane:`, and nothing ever checked the copy. A plan
  # carrying the rollback alias while the render gave the fleet alias (or the other way
  # round) sized its wave for every box while every writer queued behind one session-
  # pinned model, and read clean. The block alone is the witness: the checker asks no
  # LiteLLM where an alias is deployed, and a role the table never names is not this
  # session's placement either -- hence the read-only role pinned below, which must stay
  # out of the finding.
  local pre
  pre="$(make_scratch)/plan_check_pre.py"
  checker_prechange "${pre}" 'Dispatch declares writers lane:' \
    '/^def check_writers_lane_declared\(/ { skip = 1 }
     skip && /^def / && !/^def check_writers_lane_declared\(/ { skip = 0 }
     !skip && $0 !~ /check_writers_lane_declared\(/ { print }' || return 1
  write_grok_config '[subagents]' 'max_concurrent = 4' '[subagents.models]' \
    'general-purpose = "agent"' 'implementer = "agent"' 'documenter = "agent"' \
    'tester = "agent"' 'explorer = "agent-explore"'
  set_writers_lane agent-swarm

  run --separate-stderr python3 "${pre}" "${PLAN}"
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "the checker before the finding took the plan's word for the lane" \
    'writers lane' "${output}"
  assert_match "and read that same plan as a clean dispatch" \
    'summary: 11 tasks | 4 lanes | 4 slots | wave width 4 | 0 errors, 0 warnings' "${output}"

  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "this checker names the lane the plan wrote and the one the session pins" \
    'Dispatch declares writers lane: agent-swarm but this session pins general-purpose, implementer, documenter, tester to agent' \
    "${output}"
  assert_match "and says which table in which file answered" \
    '[[]subagents.models[]] in '"${GROK_CONFIG}" "${output}"
  assert_match "one refusal over a plan otherwise fit to dispatch" \
    'summary: 11 tasks | 4 lanes | 4 slots | wave width 4 | 1 errors, 0 warnings' "${output}"
  assert_not_match "the read-only role's own pin never entered the finding" \
    'agent-explore' "${output}"
}

@test "the writers lane the render actually gave is recorded without a finding" {
  # The clean half of the same rule: a plan that wrote down what the profile says is not
  # asked to justify it, and records it silently.
  write_grok_config '[subagents]' 'max_concurrent = 4' '[subagents.models]' \
    'general-purpose = "agent"' 'implementer = "agent"' 'documenter = "agent"' \
    'tester = "agent"'
  set_writers_lane agent
  check
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "a lane that matches the pin is no finding" 'writers lane' "${output}"
  assert_match "and the plan still reads as a clean wave" \
    'summary: 11 tasks | 4 lanes | 4 slots | wave width 4 | 0 errors, 0 warnings' "${output}"
}

@test "a split pin names only the role that rides elsewhere" {
  # One alias for the whole writer family is what one render writes. A profile that pins
  # one writer type somewhere else is a state a single `writers lane:` cannot honestly
  # record, and the finding has to point at the roles that argue with the plan rather
  # than at every role the checker could have asked about.
  write_grok_config '[subagents]' 'max_concurrent = 4' '[subagents.models]' \
    'general-purpose = "agent-swarm"' 'implementer = "agent-swarm"' \
    'documenter = "agent-swarm"' 'tester = "agent"'
  set_writers_lane agent-swarm
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "only the role that disagrees is named, against the alias it rides" \
    'Dispatch declares writers lane: agent-swarm but this session pins tester to agent' \
    "${output}"
  assert_not_match "and the three that agree are not dragged into it" 'general-purpose' \
    "${output}"
}

@test "a plan with writers and no writers lane warns and still dispatches" {
  # Absent is a warning by contract, never a refusal: the key is optional, other suites
  # build plans that never carried it, and a plan that recorded no fact is a run that
  # told the parent nothing rather than one that cannot go out.
  local pre
  pre="$(make_scratch)/plan_check_pre.py"
  checker_prechange "${pre}" 'Dispatch names no writers lane:' \
    '/^def check_writers_lane_absent\(/ { skip = 1 }
     skip && /^def / && !/^def check_writers_lane_absent\(/ { skip = 0 }
     !skip && $0 !~ /check_writers_lane_absent\(/ { print }' || return 1
  write_grok_config '[subagents]' 'max_concurrent = 4' '[subagents.models]' \
    'general-purpose = "agent-swarm"' 'implementer = "agent-swarm"' \
    'documenter = "agent-swarm"' 'tester = "agent-swarm"'

  run --separate-stderr python3 "${pre}" "${PLAN}"
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "the checker before the finding never asked where the writers rode" \
    'writers lane' "${output}"
  assert_match "and called that plan clean" \
    'summary: 11 tasks | 4 lanes | 4 slots | wave width 4 | 0 errors, 0 warnings' "${output}"

  check
  [[ ${status} -eq 0 ]] || report_status
  assert_match "this checker says the plan recorded nothing, and says what it left out" \
    'Dispatch names no writers lane: this session pins general-purpose, implementer, documenter, tester to agent-swarm' \
    "${output}"
  assert_match "naming the profile it read the pins from" "${GROK_CONFIG}" "${output}"
  assert_match "and kept it a warning over a wave that still goes out" \
    'summary: 11 tasks | 4 lanes | 4 slots | wave width 4 | 0 errors, 1 warnings' "${output}"
  check --strict
  [[ ${status} -eq 1 ]] || report_status
  assert_match "which is the class --strict fails on" '0 errors, 1 warnings' "${output}"
}

@test "a profile that pins no writer role contradicts nobody" {
  # Three shapes of "the block said nothing about the writers": a block naming only the
  # read-only roles, a file holding no such table, and no file at all. A plan has to
  # check clean on the laptop that never rendered a profile, so neither the missing key
  # nor a lane the block never pinned may be held against a session this file cannot
  # describe -- the same silence the width rule keeps when no width was read.
  local shape
  for shape in "read-only pins only" "no table" "no file"; do
    write_plan
    case ${shape} in
      "read-only pins only")
        write_grok_config '[subagents]' 'max_concurrent = 4' '[subagents.models]' \
          'explorer = "agent-explore"' 'reviewer = "agent-review"' ;;
      "no table") write_grok_config '[subagents]' 'max_concurrent = 4' ;;
      "no file") rm -f "${GROK_CONFIG}" ;;
    esac
    check
    assert_eq "${shape}: the plan without the key still checks clean" "0" "${status}"
    assert_not_match "${shape}: no absent-lane warning was made" \
      'Dispatch names no writers lane' "${output}"
    set_writers_lane agent-swarm
    check
    assert_eq "${shape}: and a lane the block never pinned is contradicted by nobody" \
      "0" "${status}"
    assert_not_match "${shape}: no contradiction finding was made" \
      'Dispatch declares writers lane' "${output}"
  done
}

@test "the pin is read from [subagents.models] alone, and a quoted key is that key" {
  # Two shapes a line-grep gets wrong, and both answer for the whole finding. A table
  # whose name merely ends in these two words is not this session's placement, and a
  # table nested below the real one pins nothing either; while a hand-edited profile that
  # quoted its keys means exactly what the unquoted one does.
  write_grok_config '[subagents]' 'max_concurrent = 4' '[mcp_servers.subagents.models]' \
    'general-purpose = "agent"' 'implementer = "agent"' 'documenter = "agent"' \
    'tester = "agent"'
  check
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "a table that only ends in the name pinned nothing" 'writers lane' \
    "${output}"

  write_grok_config '[subagents]' 'max_concurrent = 4' '[subagents.models]' \
    '"general-purpose" = "agent"' '"tester" = "agent"' 'pinned_comment = "yes"' \
    '[subagents.models.extra]' 'documenter = "agent-xhigh"'
  set_writers_lane agent-swarm
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "quoted keys are the same keys, and a nested table below is not" \
    'Dispatch declares writers lane: agent-swarm but this session pins general-purpose, tester to agent' \
    "${output}"
  assert_not_match "the role pinned under the nested table stayed out of it" 'documenter' \
    "${output}"
}

@test "a plan of mappers alone records no lane and is not asked for one" {
  # `writers lane:` is about the fleet that ships files. A wave of read-only mappers
  # rides its own roles' lanes, so the key is a fact no such plan could record, and a
  # profile that pinned the writers must not go looking for it here.
  write_grok_config '[subagents]' 'max_concurrent = 4' '[subagents.models]' \
    'general-purpose = "agent-swarm"' 'implementer = "agent-swarm"' \
    'documenter = "agent-swarm"' 'tester = "agent-swarm"'
  make_plan_read_only
  check --ready
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "no writer rides anywhere, so nothing was asked for" 'writers lane' \
    "${output}"
}

@test "the lane copied out of prose in backticks, quotes, or bold is that lane" {
  # The hole: the checker folds the wrapping a hand-typed plan puts around a Dispatch
  # KEY, and read the VALUE of this one at face value. The skill body spells the alias in
  # backticks everywhere it names it, so the plan that copied the very lane the render
  # gave, decorated, was refused as a plan that argued with [subagents.models] -- the
  # one outcome this check exists to reserve for a copy that really disagrees. The strip
  # puts that face-value reading back, and the same plan is a refusal there and clean
  # here. The tail is the other half: the wrapping must not launder an alias that really
  # does differ.
  local pre spelling
  pre="$(make_scratch)/plan_check_pre.py"
  checker_no_lane_norm "${pre}" || return 1
  write_grok_config '[subagents]' 'max_concurrent = 4' '[subagents.models]' \
    'general-purpose = "agent-swarm"' 'implementer = "agent-swarm"' \
    'documenter = "agent-swarm"' 'tester = "agent-swarm"'
  for spelling in '`agent-swarm`' '"agent-swarm"' '**agent-swarm**'; do
    write_plan
    set_writers_lane "${spelling}"
    run --separate-stderr python3 "${pre}" "${PLAN}"
    [[ ${status} -eq 1 ]] || report_status
    assert_match "the copy that reads the value at face value refuses ${spelling}" \
      'Dispatch declares writers lane:' "${output}"
    check
    [[ ${status} -eq 0 ]] || report_status
    assert_not_match "this checker reads through the wrapping of ${spelling}" \
      'writers lane' "${output}"
    assert_match "and the plan still reads as a clean wave" \
      'summary: 11 tasks | 4 lanes | 4 slots | wave width 4 | 0 errors, 0 warnings' \
      "${output}"
  done
  write_plan
  set_writers_lane '`agent`'
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "and the wrapping excuses no alias the session never pinned" \
    'Dispatch declares writers lane: agent but this session pins general-purpose, implementer, documenter, tester to agent-swarm' \
    "${output}"
}

@test "a writers lane that records nothing warns the way the missing key does" {
  # The contract prices an unrecorded lane as a warning and reserves the refusal for a
  # copy that argues with the pins. `- writers lane: -` carries the line and names no
  # alias -- the same nothing-values `split_list` reads as empty -- so face value made
  # `-` itself the lane the plan declared and the plan met the refusal for recording
  # nothing. Here it meets the warning the plan that omitted the key meets, and it is
  # still a warning: a placeholder is not a recorded lane either.
  local pre nothing
  pre="$(make_scratch)/plan_check_pre.py"
  checker_no_lane_norm "${pre}" || return 1
  write_grok_config '[subagents]' 'max_concurrent = 4' '[subagents.models]' \
    'general-purpose = "agent-swarm"' 'implementer = "agent-swarm"' \
    'documenter = "agent-swarm"' 'tester = "agent-swarm"'
  for nothing in '-' 'none' 'n/a'; do
    write_plan
    set_writers_lane "${nothing}"
    run --separate-stderr python3 "${pre}" "${PLAN}"
    [[ ${status} -eq 1 ]] || report_status
    assert_match "the copy at face value called the placeholder ${nothing} a lane" \
      'Dispatch declares writers lane:' "${output}"
    check
    [[ ${status} -eq 0 ]] || report_status
    assert_match "this checker says ${nothing} recorded nothing, as an absence says" \
      'Dispatch names no writers lane:' "${output}"
    assert_match "and kept it a warning over a wave that still goes out" \
      'summary: 11 tasks | 4 lanes | 4 slots | wave width 4 | 0 errors, 1 warnings' \
      "${output}"
  done
}

@test "a writer wave whose slots name no source warns and still dispatches" {
  # The skill body (templates/common/ez-micro-plan.SKILL.md:185) tells the parent to
  # write `cap source:` beside `slots:` and nothing ever read the line, so a plan could
  # size a whole fleet off the width somebody remembered and check clean: past that line
  # every width rule compares the plan's own number with itself. Where the profile
  # answers, check_slot_agreement contradicts a plan arguing with [subagents]
  # max_concurrent; where the page says nothing the only witness is the page, so this
  # asks for the authority and keeps walking. Absent is a warning by contract, never a
  # refusal: the key is optional and plans other suites built never carried it.
  write_grok_config '[subagents]' 'max_concurrent = 4'
  drop_cap_source
  check
  [[ ${status} -eq 0 ]] || report_status
  assert_match "this checker says the plan recorded nothing" 'cap source' "${output}"
  assert_match "and names the key it wants as the answer" \
    '[[]subagents[]] max_concurrent in ~/\.grok/config\.toml' "${output}"
  assert_match "naming the very profile it would go and read" "${GROK_CONFIG}" \
    "${output}"
  assert_match "and kept it a warning over a wave that still goes out" \
    'summary: 11 tasks | 4 lanes | 4 slots | wave width 4 | 0 errors, 1 warnings' \
    "${output}"
  check --strict
  [[ ${status} -eq 1 ]] || report_status
  assert_match "which is the class --strict fails on" '0 errors, 1 warnings' "${output}"

  # The two shapes that owe no answer: the plan that recorded the line, whatever it
  # names, and the plan with no writer to place, which pays no fleet width at all.
  write_plan
  check
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "a plan that named its source is not asked to justify it" 'cap source' \
    "${output}"
  make_plan_read_only
  drop_cap_source
  check --ready
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "and a wave of readers is not asked for a width it never spent" \
    'cap source' "${output}"
}

@test "the cap source warning is this checker's code, not the fixture's" {
  # The pair every finding here is read against: the same plan with the one function
  # stripped out of a copy has to read clean, which is what proves the warning below is
  # this code's doing rather than something the document always drew. The range is
  # anchored on `^def` lines alone, because a formatted report.warn(...) is not a
  # landmark -- a range anchored on one of those is how two tests here died the last
  # time this checker was run through the formatter.
  local pre
  pre="$(make_scratch)/plan_check_pre.py"
  checker_prechange "${pre}" 'a width no reader prints is the remembered' \
    '/^def check_cap_source\(/ { skip = 1 }
     skip && /^def / && !/^def check_cap_source\(/ { skip = 0 }
     !skip && $0 !~ /check_cap_source\(/ { print }' || return 1
  write_grok_config '[subagents]' 'max_concurrent = 4'
  drop_cap_source

  run --separate-stderr python3 "${pre}" "${PLAN}"
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "the checker before the finding took an untraced width as written" \
    'cap source' "${output}"
  assert_match "and called that same plan a clean dispatch" \
    'summary: 11 tasks | 4 lanes | 4 slots | wave width 4 | 0 errors, 0 warnings' \
    "${output}"

  check
  [[ ${status} -eq 0 ]] || report_status
  assert_match "and this checker is the one that asks where the width came from" \
    'Dispatch records no cap source' "${output}"
  assert_match "with the tally counting it as the warning it is" \
    'summary: 11 tasks | 4 lanes | 4 slots | wave width 4 | 0 errors, 1 warnings' \
    "${output}"
}

@test "every seeded subagent definition is a legal task role" {
  # `role:` is the subagent_type the spawn hands over, so a plan that cannot name a
  # definition cannot place a child on the lane its [subagents.models] key pins it to.
  # Each name goes on the task that already fits it: a writer on a file-owning task, a
  # read-only definition on the mapper, which owns nothing.
  local role
  local clean="summary: 11 tasks | 4 lanes | 4 slots | wave width 4 | 0 errors, 0 warnings"
  for role in general-purpose implementer documenter tester; do
    reset_fixture
    task_set T01 4 "${role}"
    write_plan
    check
    [[ ${status} -eq 0 ]] || report_status
    assert_eq "the ${role} writer plan is clean" "${clean}" "${lines[0]}"
  done
  for role in explore explorer plan architect reviewer security-auditor; do
    reset_fixture
    task_set T06 4 "${role}"
    write_plan
    check
    [[ ${status} -eq 0 ]] || report_status
    assert_eq "the ${role} read-only plan is clean" "${clean}" "${lines[0]}"
  done
}

@test "the routed definitions are accepted where the three-name list refused them" {
  # The list this checker carried refused precisely the vocabulary that routes a child:
  # a plan could say only general-purpose, explore, or plan, so a wave written in the
  # seeded names was refused and the parent fell back to the one role that rides no lane
  # of its own. The strip puts those three names back; the same plan is a refusal there
  # and clean here.
  local pre
  pre="$(make_scratch)/plan_check_pre.py"
  task_set T01 4 implementer
  task_set T06 4 explorer
  task_set T09 4 reviewer
  write_plan
  checker_prechange "${pre}" '"tester",' \
    '/^ROLES = \(/,/^\)/ {
       if (!seen++) print "ROLES = (\"general-purpose\", \"explore\", \"plan\")"
       next }
     /^READ_ONLY_ROLES = \(/,/^\)/ {
       if (seen2++) print "READ_ONLY_ROLES = (\"explore\", \"plan\")"
       next }
     { print }' || return 1
  run --separate-stderr python3 "${pre}" "${PLAN}"
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the old list refused the writer definition by name" \
    "T01 role 'implementer' is not one of general-purpose, explore, plan" "${output}"
  assert_match "and the mapper definition with it" \
    "T06 role 'explorer' is not one of general-purpose, explore, plan" "${output}"
  check
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "this checker finds no fault with any of the three" \
    'is not one of' "${output}"
}

@test "a role outside the keys the profile pins is still refused" {
  task_set T01 4 deep-thinker
  write_plan
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the unknown role was named" \
    "T01 role 'deep-thinker' is not one of" "${output}"
  assert_match "and the list it is held to carries the routed names" \
    'explore, explorer, plan, architect, reviewer, security-auditor' "${output}"
}

@test "a read-only definition that owns a file is refused, as explore already was" {
  # Widening the read-only set is worth nothing unless the rule that keeps a mapper off
  # the tree still fires for the four definitions it did not use to know.
  task_set T06 4 explorer
  task_set T06 5 scripts/lib/search-map.sh
  write_plan
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the mapper definition and its file were named" \
    'T06 is explorer but owns scripts/lib/search-map.sh' "${output}"

  reset_fixture
  task_set T06 4 reviewer
  task_set T06 5 docs/review-findings.md
  write_plan
  check
  [[ ${status} -eq 1 ]] || report_status
  assert_match "the skeptic definition was refused the same way" \
    'T06 is reviewer but owns docs/review-findings.md' "${output}"
}

@test "a plan whose tasks name the definitions still dispatches the same wave" {
  # The dispatch question has to answer out of the routed vocabulary, not merely accept
  # it: the same eleven tasks over the same four lanes, every role a seeded key, still
  # hands back the wave the dispatcher fills the slots with.
  task_set T01 4 implementer
  task_set T02 4 implementer
  task_set T03 4 tester
  task_set T04 4 tester
  task_set T05 4 documenter
  task_set T06 4 explorer
  task_set T07 4 documenter
  task_set T08 4 tester
  task_set T09 4 reviewer
  write_plan
  check --ready
  [[ ${status} -eq 0 ]] || report_status
  assert_eq "the wave is still the first four ready tasks" \
    "T01,T02,T03,T04" "$(ready_csv)"
}

@test "a task on a writer key that ships no file pays a writer's placement, and is named" {
  # `role:` is the subagent_type the spawn carries, so it is the key [subagents.models]
  # matches on. The four writer keys share one pin -- grok_subagents_lane -- whose whole
  # job is placing a wave of writers over every box, so a task under one of them that
  # owns no file buys a writer's placement and a writer's seat to do a read the roles
  # pinned to other lanes exist to take. All four keys are held to it, from the same
  # constant the role vocabulary is read from, and the two shapes that earn nothing earn
  # nothing: the writer that ships a file, and the no-file task on a read-only key.
  local pre role
  pre="$(make_scratch)/plan_check_unpriced_lane.py"
  checker_prechange "${pre}" "owns no file; the writer roles ride" \
    '/if not owns and role in WRITER_ROLES:/ { skip = 1 }
     skip && /% \(task\["id"\], role\)\)/ { skip = 0; next }
     skip { next }
     { print }' || return 1

  for role in general-purpose implementer documenter tester; do
    reset_fixture
    task_set T06 4 "${role}"
    write_plan
    run --separate-stderr python3 "${pre}" "${PLAN}"
    [[ ${status} -eq 0 ]] || report_status
    assert_not_match "the checker before the rule let a ${role} read ride in a writer's seat" \
      "writer's placement" "${output}"
    check
    [[ ${status} -eq 0 ]] || report_status
    assert_match "the ${role} task that ships nothing was named beside its lane" \
      "T06 is ${role} but owns no file; the writer roles ride grok_subagents_lane" \
      "${output}"
  done

  # A warning about placement, never a refusal: the task is still dispatchable, and
  # --strict is what turns the finding into a failed gate.
  check --strict
  [[ ${status} -eq 1 ]] || report_status

  reset_fixture
  write_plan
  check
  [[ ${status} -eq 0 ]] || report_status
  assert_not_match "the writer that ships its file was not blamed" 'owns no file' "${output}"

  for role in explore explorer plan architect reviewer security-auditor; do
    reset_fixture
    task_set T06 4 "${role}"
    write_plan
    check
    [[ ${status} -eq 0 ]] || report_status
    assert_not_match "the ${role} task that ships nothing was left alone" \
      'owns no file' "${output}"
  done
}

