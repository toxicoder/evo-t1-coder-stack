#!/usr/bin/env bats
#
# ## ez-micro-plan-width.bats - the opening wave has to fill the session's slots
#
# The rulebook tells a parent that a first wave narrower than its slots is "a refusal
# plan_check.py --ready earns you, so the obligation is a gate rather than a
# disposition" (templates/common/GROK_BUILD_AGENTS.md), and ez-micro-plan.SKILL.md names
# the two shapes that earn it. Two shapes put seats idle and they earn different answers,
# because only one of them is something the parent chose.
# Work that was ready and stayed behind is the split's fault and is refused against the
# plan's own producer count capped by the slots. A wave that shipped every producer the
# plan holds into fewer seats than the session has is the change being small: nothing in
# it can fill the fleet, and a draft of this rule that compared that wave against the
# slots too refused a correct twelve-task plan at fifteen seats, so the quiet branch
# stands. It stays quiet only while the split is honest -- a task in that wave holding
# more files than a micro task carries is the rulebook's "fewer, fatter children"
# failure, the one under-fan the plan alone proves, and that is refused as well.
#
# Every refusal here is pinned twice: the plan that must be refused, then one perturbed
# side that must go green through the same code path. A refusal asserted alone passes
# as happily on a broken fixture as on a working rule.
#
# The plan is built in a scratch tree and the session ceiling comes from a profile this
# suite writes, so nothing here reads this machine's ~/.grok/config.toml or the plan the
# run is being driven from.
#
# Usage: env -u DOCKER_HOST bats tests/bats/ez-micro-plan-width.bats
#        bazelisk test //tests:bats_ez_micro_plan_width_test
# Safety: writes only under its own scratch dir; reads the checker seed.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
CHECKER=""
SCRATCH=""
PLAN_DIR=""
PLAN=""
PROFILE=""

# The fixture knobs. Each test states only the shape it is asking about; `omit` leaves
# the line out of the plan, `empty` writes the key with no reason behind it, and any
# other value is the reason itself.
NARROW_OK="omit"
NARROW_T01="omit"
NARROW_T02="omit"
NARROW_T90="omit"
# The structured waiver: the `## Waiver` section the fat-tail refusal answers to, its
# reason, and the instrument that says the fleet was busy. The section is rendered when
# either half is set, which is how "it carries a reason but names nothing" is a shape a
# test can ask for.
WAIVER_OK="omit"
WAIVER_INSTRUMENT="omit"
# A waiver-shaped sentence dropped into prose instead of a key: one bullet in `## Goal`,
# which no reader of this checker consults.
PROSE_OK="omit"
# The same sentence as a `### Waiver` block under `## Tasks`, which split_sections hands
# to the task parser rather than the waiver reader.
PROSE_WAIVER="omit"
LEVEL1_TASKS=0
LEVEL2_TASKS=0
# OWNED_FILES is how many paths each producer's `owns:` names; the fat branch reads it
# against OWNS_SOFT_MAX. GATE_TAIL holds that many trailing producers behind T01 instead
# of on nothing, which is the shape that leaves a seat idle with work still ready.
# FAT_ONLY narrows the fatness to the ids named, so a wave can hold one fat task and a
# thin one beside it -- the pair the fat-carrier rule is about.
OWNED_FILES=1
GATE_TAIL=0
FAT_ONLY=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" ||
    skip "cannot locate the repo root (no docker-compose.yml marker)"
  CHECKER="${REPO_ROOT}/templates/common/ez-micro-plan.plan_check.py"
  [[ -f "${CHECKER}" ]] || skip "the checker seed is missing at ${CHECKER}"
  NARROW_OK="omit"
  NARROW_T01="omit"
  NARROW_T02="omit"
  NARROW_T90="omit"
  WAIVER_OK="omit"
  WAIVER_INSTRUMENT="omit"
  PROSE_OK="omit"
  PROSE_WAIVER="omit"
  LEVEL1_TASKS=0
  LEVEL2_TASKS=0
  OWNED_FILES=1
  GATE_TAIL=0
  FAT_ONLY=""
  SCRATCH="$(make_scratch)"
  PLAN_DIR="${SCRATCH}/.grok/plans/width"
  PLAN="${PLAN_DIR}/plan.md"
  mkdir -p "${PLAN_DIR}/ctx" "${PLAN_DIR}/results"
  printf '# fixture brief\n' >"${PLAN_DIR}/ctx/L0.md"
  printf '# fixture brief\n' >"${PLAN_DIR}/ctx/L1-src.md"
  printf '# fixture brief\n' >"${PLAN_DIR}/ctx/L1-map.md"
  # The session's own ceiling, written here rather than inherited: the checker prices a
  # wave against the profile it is handed, and this suite's whole subject is a 15-seat
  # session with a wave that leaves most of them empty.
  PROFILE="${SCRATCH}/config.toml"
  printf '[subagents]\nmax_concurrent = 15\n' >"${PROFILE}"
}

# task_block <id> <role> <lane> <owns> <reads> <needs> <calls> [narrow]
task_block() {
  local id="$1" role="$2" lane="$3" owns="$4" reads="$5" needs="$6" calls="$7"
  local narrow="${8-omit}"
  printf '### %s -- %s the fixture\n' "${id}" "${role}"
  printf -- '- lane: %s\n' "${lane}"
  printf -- '- role: %s\n' "${role}"
  if [[ "${narrow}" != "omit" ]]; then
    printf -- '- narrow: %s\n' "${narrow}"
  fi
  printf -- '- owns: %s\n' "${owns}"
  printf -- '- reads: %s\n' "${reads}"
  printf -- '- needs: %s\n' "${needs}"
  printf -- '- calls: %s\n' "${calls}"
  printf -- '- done: grep -q run_%s scripts/lib/%s.sh\n' "${id}" "${id}"
  printf -- '- report: results/%s.md\n' "${id}"
  printf '\n'
}

# write_plan <producers> - render one whole micro-plan: <producers> tasks that wait on
# nothing, the LEVEL1_TASKS/LEVEL2_TASKS chains behind them when a test asks for a later
# level, and the three-angle `review:` panel behind all of it.
write_plan() {
  local producers="$1"
  local id ids="" later="" all_ids="" n e owned needs ungated files narrow
  {
    printf '# Micro-plan: width-fixture\n\n<!-- ez-micro-plan v1 -->\n\n'
    printf '## Goal\n'
    printf 'Send one opening wave that fills every seat the session has, then review it.\n'
    printf -- '- A1: the checker prices the opening wave -- check: `grep -q initial_ready %s`\n\n' \
      "${CHECKER}"
    if [[ "${PROSE_OK}" != "omit" ]]; then
      printf -- '- narrow waves ok: %s\n' "${PROSE_OK}"
    fi
    printf '## Dispatch\n'
    printf -- '- lane: agent-swarm\n'
    printf -- '- slots: 15\n'
    printf -- '- fleet: 15\n'
    printf -- '- cap source: [subagents] max_concurrent in the fixture profile\n'
    printf -- '- parent keeps: tests/BUILD.bazel\n'
    printf -- '- review: T90, T91, T92\n'
    case "${NARROW_OK}" in
      omit) ;;
      empty) printf -- '- narrow waves ok:\n' ;;
      *) printf -- '- narrow waves ok: %s\n' "${NARROW_OK}" ;;
    esac
    if [[ "${WAIVER_OK}" != "omit" || "${WAIVER_INSTRUMENT}" != "omit" ]]; then
      printf '\n## Waiver\n'
      case "${WAIVER_OK}" in
        omit) ;;
        empty) printf -- '- narrow waves ok:\n' ;;
        *) printf -- '- narrow waves ok: %s\n' "${WAIVER_OK}" ;;
      esac
      if [[ "${WAIVER_INSTRUMENT}" != "omit" ]]; then
        printf -- '- instrument: %s\n' "${WAIVER_INSTRUMENT}"
      fi
    fi
    printf '\n## Lanes\n'
    printf '| lane | owns | role | brief | notes |\n'
    printf '|---|---|---|---|---|\n'
    printf '| src | scripts/lib/ | general-purpose | ctx/L1-src.md | writer lane |\n'
    printf '| map | - | explore | ctx/L1-map.md | skeptic lane |\n'
    printf '\n## Tasks\n\n'
    for ((n = 1; n <= producers; n++)); do
      id="$(printf 'T%02d' "${n}")"
      ids+="${ids:+, }${id}"
      all_ids+="${all_ids:+, }${id}"
      owned=""
      files="${OWNED_FILES}"
      if [[ -n "${FAT_ONLY}" && ",${FAT_ONLY}," != *",${id},"* ]]; then
        files=1
      fi
      for ((e = 1; e <= files; e++)); do
        owned+="${owned:+, }scripts/lib/${id}-${e}.sh"
      done
      # GATE_TAIL producers at the tail wait on T01, so the wave can sit idle with work
      # in the plan still able to run once T01 lands -- the shape the split owns.
      needs="none"
      ungated=$((producers - GATE_TAIL))
      if [[ "${GATE_TAIL}" != "0" && ${n} -gt ${ungated} && ${n} -gt 1 ]]; then
        needs="T01"
      fi
      narrow="${NARROW_T01}"
      if [[ "${id}" == "T02" ]]; then
        narrow="${NARROW_T02}"
      fi
      task_block "${id}" general-purpose src "${owned}" \
        "L0, L1-src" "${needs}" 8 "${narrow}"
    done
    # The T5x/T6x block keeps the later levels clear of the T01..T15 opening wave,
    # which a test may fill to all fifteen seats.
    for ((n = 1; n <= LEVEL1_TASKS; n++)); do
      id="$(printf 'T5%d' "${n}")"
      later+="${later:+, }${id}"
      all_ids+="${all_ids:+, }${id}"
      task_block "${id}" general-purpose src "scripts/lib/${id}.sh" \
        "L0, L1-src" "${ids}" 8
    done
    for ((n = 1; n <= LEVEL2_TASKS; n++)); do
      id="$(printf 'T6%d' "${n}")"
      all_ids+="${all_ids:+, }${id}"
      task_block "${id}" general-purpose src "scripts/lib/${id}.sh" \
        "L0, L1-src" "${later}" 8
    done
    for id in T90 T91 T92; do
      task_block "${id}" explore map "-" "L0, L1-map" "${all_ids}" 6 \
        "${NARROW_T90}"
    done
    if [[ "${PROSE_WAIVER}" != "omit" ]]; then
      # A `### Waiver` block inside `## Tasks`: a subsection, not a named section, so
      # `split_sections` hands its keys to the task parser and the waiver reader never
      # sees them. This is the waiver written where a plan is tempted to write it.
      printf '\n### Waiver -- not a task\n'
      printf -- '- narrow waves ok: %s\n' "${PROSE_WAIVER}"
      printf -- '- instrument: cost-line\n'
    fi
    printf '## Ledger\n'
    printf '| task | state | wave | slot | result | verified |\n'
    printf '|---|---|---|---|---|---|\n'
    for id in ${all_ids//,/ } T90 T91 T92; do
      printf '| %s | ready | - | - | - | - |\n' "${id}"
    done
    printf '\n## Not doing\n- no change to the LiteLLM config and no new model lane\n'
  } >"${PLAN}"
}

# run_checker - drive the checker the way a dispatching parent does.
run_checker() {
  run --separate-stderr python3 "${CHECKER}" "${PLAN}" --config "${PROFILE}" --ready
}

@test "a wave that leaves ready work behind is refused, and the same plan ungated is not" {
  # The shape with teeth: eight producers wait on nothing and only T01 went, so seven
  # seats sat idle on a 15-seat session while work waited on nothing. That idle fleet is
  # the split the parent chose, so it is a refusal and not advice.
  GATE_TAIL=7
  write_plan 8
  run_checker
  assert_eq "a wave that holds back ready work must not dispatch clean" 1 "${status}"
  assert_match "the refusal names the width and the slots" \
    '^error: wave 1 is 1 tasks wide against 15 slots; the fleet idles, so split the coarse tasks further' \
    "${output}"
  # Non-vacuous side: the identical plan with the gate taken back out of it fills the
  # wave and goes green through the same code.
  GATE_TAIL=0
  write_plan 8
  run_checker
  assert_eq "producers that all wait on nothing must dispatch clean" 0 "${status}"
  assert_not_match "a wave that ships its own ready set owes no opening refusal" \
    'wave 1 is' "${output}"
}

@test "every count of withheld producers is refused, not only a one-task wave" {
  # k producers with all but T01 gated reads as a wave of 1 against a ceiling of k, and
  # a suite that pinned only k=2 would let a `min(slots, k + 1)` ship. Each k comes back
  # twice: gated, which owes the refusal, and ungated, which must not read red.
  local k
  for k in 2 4 8 14; do
    GATE_TAIL=$((k - 1))
    write_plan "${k}"
    run_checker
    assert_eq "${k} producers with the tail gated must not dispatch clean" 1 "${status}"
    assert_match "${k} producers must name their width" \
      "^error: wave 1 is 1 tasks wide against 15 slots" "${output}"
    GATE_TAIL=0
    write_plan "${k}"
    run_checker
    assert_eq "${k} ungated producers must dispatch clean" 0 "${status}"
    assert_not_match "${k} ungated producers owe no width line" 'wave 1 is' "${output}"
  done
}

@test "a plan smaller than the fleet is quiet, and fat until it is split" {
  # The twelve-producers-at-fifteen-seats shape a review measured as refused by the draft
  # that compared the wave against the slots rather than the plan's own producer count:
  # the wave ships every producer the plan holds, three seats stay empty because the
  # change has twelve files, and no split buys a thirteenth. Refusing that asks a parent
  # to invent a task to look busy, so the rule stays quiet and the widths on stderr carry
  # the evidence instead.
  write_plan 12
  run_checker
  assert_eq "a twelve-task plan must dispatch clean at fifteen seats" 0 "${status}"
  assert_not_match "a plan the size of its own change owes no width refusal" \
    'wave 1 is' "${output}"
  assert_match "and it still prints the widths a parent quotes" \
    '^ready: 12 \| wave: 12 \| slots: 15' "${stderr}"
  # The same plan with each producer holding four files rather than one: the seats are
  # empty and the work that could fill them is inside the children that did ship, which
  # is the rulebook's fewer-fatter-children failure and the under-fan the plan proves.
  OWNED_FILES=4
  write_plan 12
  run_checker
  assert_eq "a full wave of fat tasks must not dispatch clean" 1 "${status}"
  assert_match "the fat branch names the width, the tasks and the cap" \
    '^error: wave 1 is 12 tasks wide against 15 slots with every producer shipped, and T01, T02, T03, T04, T05, T06, T07, T08, T09, T10, T11, T12 own more than the 3 files a micro task carries; split the fat task one file per child and the seats fill, or say why in ' \
    "${output}"
}

@test "the recorded reason waives the opening refusal, and the reason-free form does not" {
  # The documented escape for a wave that really is as fine as the change allows:
  # `narrow waves ok: <why>` in `## Dispatch`. Without the reason the key is a checkbox,
  # and a checkbox is not a sentence a reviewer can read, so the refusal has to stand.
  # GATE_TAIL keeps the wave inside the branch that sentence rules: ready work sitting
  # behind T01, which is the idle fleet the plan chose.
  GATE_TAIL=7
  NARROW_OK="one file per commit, so one child is the whole split"
  write_plan 8
  run_checker
  assert_eq "a plan that recorded why owes no width refusal" 0 "${status}"
  assert_not_match "the waiver must clear the opening width line" \
    'wave 1 is' "${output}"
  # Non-vacuous side: the same plan, with the reason taken back out of the same line.
  NARROW_OK="empty"
  write_plan 8
  run_checker
  assert_eq "an empty waiver must not clear the rule" 1 "${status}"
  assert_match "the empty waiver still names the width" \
    '^error: wave 1 is 1 tasks wide against 15 slots; the fleet idles' \
    "${output}"
}

@test "narrow: none on the wave's own task waives nothing" {
  # The per-wave key, read the same way as the plan-wide one: a falsy value is the
  # nothing an author types to say "not waived".
  GATE_TAIL=7
  NARROW_T01="none"
  write_plan 8
  run_checker
  assert_eq "narrow: none must not clear the rule" 1 "${status}"
  assert_match "narrow: none still names the width" \
    '^error: wave 1 is 1 tasks wide against 15 slots; the fleet idles' \
    "${output}"
  # Non-vacuous side: a real reason on that very line, on that very task.
  NARROW_T01="the change is one file and one commit"
  write_plan 8
  run_checker
  assert_eq "a reason on the wave's own task must clear it" 0 "${status}"
  assert_not_match "the per-task waiver must clear the opening width line" \
    'wave 1 is' "${output}"
}

@test "a reason on a later wave does not excuse the opening wave" {
  # Scope, which is what makes the waiver safe to honour at all: `narrow:` clears the
  # wave its task sits in and no other, so one sentence cannot waive a whole plan.
  GATE_TAIL=7
  NARROW_T90="the panel is three angles by construction"
  write_plan 8
  run_checker
  assert_eq "a skeptic's reason cannot clear wave 1" 1 "${status}"
  assert_match "the untouched opening wave is still refused" \
    '^error: wave 1 is 1 tasks wide against 15 slots; the fleet idles' \
    "${output}"
  # Non-vacuous side: the reason moves onto a task of wave 1 and the refusal goes.
  NARROW_T01="the change is one file and one commit"
  write_plan 8
  run_checker
  assert_eq "the same reason on a wave-1 task clears it" 0 "${status}"
  assert_not_match "wave 1's own waiver clears wave 1" \
    'wave 1 is' "${output}"
}

@test "the per-level rule still refuses a later wave narrower than the slots" {
  # The seam this change must not disturb: check_level_width answers with
  # LATER_WAVE_TAIL at every level past the first, and only the opening rule moved.
  LEVEL1_TASKS=2
  LEVEL2_TASKS=1
  write_plan 15
  run_checker
  assert_eq "a two-task later wave must not dispatch clean" 1 "${status}"
  assert_match "the level rule names its wave, its width and the tail" \
    '^error: wave 2 is 2 tasks wide against 15 slots; the fleet idles, so split the coarse tasks further, or say why in ' \
    "${output}"
  # Non-vacuous side: the plan-wide reason clears the level too, which is the one shape
  # that proves the line above came from that rule and not from the fixture.
  NARROW_OK="two tasks is as fine as this level splits"
  write_plan 15
  run_checker
  assert_eq "the recorded reason must clear the level refusal" 0 "${status}"
  assert_not_match "the waiver must clear the level width line" \
    'tasks wide against 15 slots' "${output}"
}

@test "the ready line and the cost line still print what a parent quotes" {
  # Both figures are the seam the rulebook tells a parent to quote into the wave's
  # dispatch note, so they are pinned beside the rule that now refuses.
  write_plan 1
  run_checker
  assert_match "the ready line prints its width, slots and source" \
    '^ready: 1 \| wave: 1 \| slots: 15 \| slots source: plan\+config \| session slots: 15 \(' \
    "${stderr}"
  assert_match "the cost line prices the wave against the fleet" \
    '^cost: 1 stream of 15$' "${stderr}"
  # Non-vacuous side: the same two lines move with the wave they describe.
  write_plan 15
  run_checker
  assert_match "a full wave prints its own width" \
    '^ready: 15 \| wave: 15 \| slots: 15 \| slots source: plan\+config \| session slots: 15 \(' \
    "${stderr}"
  assert_match "a full wave prices itself at the fleet ceiling" \
    '^cost: 15 streams of 15$' "${stderr}"
}

@test "the fat wave answers to the structured waiver and to no waiver-shaped prose" {
  # The hole this rule closes: the fat branch is the one under-fan the plan alone proves,
  # and the author of the fat task is the author of the sentence that would excuse it. A
  # Dispatch reason and two prose look-alikes all have to read as nothing, and the same
  # two facts as keys of a named `## Waiver` have to read as the waiver.
  local fat='^error: wave 1 is 1 tasks wide against 15 slots with every producer shipped, and T01 owns more than the 3 files'
  OWNED_FILES=4
  NARROW_OK="one file per commit, so one child is the whole split"
  write_plan 1
  run_checker
  assert_eq "a Dispatch sentence must not clear the fat wave" 1 "${status}"
  assert_match "the refusal still names the fat task" "${fat}" "${output}"
  # A waiver written as a bullet in `## Goal` is prose, and no reader of the checker
  # consults it -- the shape a plan reaches for when it wants the rule quiet.
  NARROW_OK="omit"
  PROSE_OK="one file per commit, so one child is the whole split"
  write_plan 1
  run_checker
  assert_eq "a waiver bullet in the Goal must not clear the fat wave" 1 "${status}"
  assert_match "the Goal bullet still leaves the refusal" "${fat}" "${output}"
  # The same two keys as a `### Waiver` block under `## Tasks`: a subsection, so
  # split_sections hands them to the task parser and the waiver reader never sees them.
  PROSE_OK="omit"
  PROSE_WAIVER="one file per commit, so one child is the whole split"
  write_plan 1
  run_checker
  assert_eq "a Waiver subsection must not clear the fat wave" 1 "${status}"
  assert_match "the subsection still leaves the refusal" "${fat}" "${output}"
  # Non-vacuous side: the identical two facts as keys of the named section clear it.
  PROSE_WAIVER="omit"
  WAIVER_OK="one file per commit, so one child is the whole split"
  WAIVER_INSTRUMENT="cost-line"
  write_plan 1
  run_checker
  assert_eq "the structured waiver clears the fat wave" 0 "${status}"
  assert_not_match "the structured waiver clears the width line" \
    'wave 1 is' "${output}"
}

@test "the fat waiver owes a reason and an instrument the checker can re-run" {
  # Both halves are load-bearing. The reason is the sentence a reviewer reads; the
  # instrument is the figure the sentence leans on, and only the four this checker and
  # scripts/subagent-check.sh actually print answer, because a waiver a reviewer cannot
  # re-run is a claim about the fleet with no measurement behind it.
  OWNED_FILES=4
  WAIVER_OK="one file per commit, so one child is the whole split"
  write_plan 1
  run_checker
  assert_eq "a reason with no instrument must not clear the fat wave" 1 "${status}"
  assert_match "the refusal asks for the measurement" \
    'names no instrument the checker can re-run' "${output}"
  WAIVER_INSTRUMENT="vibes"
  write_plan 1
  run_checker
  assert_eq "an instrument no command prints must not clear the fat wave" 1 "${status}"
  assert_match "the refusal lists the instruments it accepts" \
    'cost-line, ready-line, subagent-check, subagents-table' "${output}"
  # Non-vacuous side one: any one of the four named instruments answers.
  WAIVER_INSTRUMENT="subagent-check"
  write_plan 1
  run_checker
  assert_eq "a named instrument clears the fat wave" 0 "${status}"
  # Non-vacuous side two: the instrument alone is a checkbox, and a checkbox is not a
  # sentence -- the reason half still has to be there.
  WAIVER_OK="empty"
  write_plan 1
  run_checker
  assert_eq "an instrument with no reason must not clear the fat wave" 1 "${status}"
  assert_match "the no-reason refusal says which half is missing" \
    'waives the fat wave but states no reason' "${output}"
}

@test "the fat task cannot write the note that excuses its own tail" {
  # Who may hold the pen is the difference between a plan that explains its split and a
  # plan that asserts it was fine. A wave holding one fat producer and one thin one is
  # the pair: the fat child's own `narrow:` cannot clear the wave its own fatness made,
  # and the same sentence on the thin child in that wave does.
  OWNED_FILES=4
  FAT_ONLY="T01"
  NARROW_T01="the change is one file and one commit"
  WAIVER_INSTRUMENT="cost-line"
  write_plan 2
  run_checker
  assert_eq "the fat task's own reason must not clear the fat wave" 1 "${status}"
  assert_match "the refusal names who wrote the note" \
    'the `narrow:` reason waiving the fat wave is written by T01' "${output}"
  # Non-vacuous side: the identical sentence moves onto the thin task of the same wave.
  NARROW_T01="omit"
  NARROW_T02="the second file is the test for the first"
  write_plan 2
  run_checker
  assert_eq "a thin task's reason clears the fat wave" 0 "${status}"
  assert_not_match "the thin task's waiver clears the width line" \
    'wave 1 is' "${output}"
}
