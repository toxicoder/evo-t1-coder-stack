#!/usr/bin/env bats
#
# ## ez-micro-plan-width.bats - the opening wave has to fill the session's slots
#
# The rulebook tells a parent that a first wave narrower than its slots is "a refusal
# plan_check.py --ready earns you, so the obligation is a gate rather than a
# disposition" (templates/common/GROK_BUILD_AGENTS.md), and ez-micro-plan.SKILL.md
# promises the checker "refuses every wave narrower than the session's slots". A
# requirements review measured that promise as unenforceable: the gate compared the
# wave against min(slots, the plan's own producer count), so a plan that held no more
# producers than slots could never go narrow and the idle fleet it existed for read
# clean -- rc=0 and no width line at 2, 4, 8 and 14 producers against 15 slots. The
# ceiling is the slot count itself; a genuinely small plan is carried by the documented
# `narrow:` waiver, not by the rule never firing.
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
NARROW_T90="omit"
LEVEL1_TASKS=0
LEVEL2_TASKS=0

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" ||
    skip "cannot locate the repo root (no docker-compose.yml marker)"
  CHECKER="${REPO_ROOT}/templates/common/ez-micro-plan.plan_check.py"
  [[ -f "${CHECKER}" ]] || skip "the checker seed is missing at ${CHECKER}"
  NARROW_OK="omit"
  NARROW_T01="omit"
  NARROW_T90="omit"
  LEVEL1_TASKS=0
  LEVEL2_TASKS=0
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
  local id ids="" later="" all_ids="" n
  {
    printf '# Micro-plan: width-fixture\n\n<!-- ez-micro-plan v1 -->\n\n'
    printf '## Goal\n'
    printf 'Send one opening wave that fills every seat the session has, then review it.\n'
    printf -- '- A1: the checker prices the opening wave -- check: `grep -q initial_ready %s`\n\n' \
      "${CHECKER}"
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
      task_block "${id}" general-purpose src "scripts/lib/${id}.sh" \
        "L0, L1-src" "none" 8 "${NARROW_T01}"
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

@test "one producer against fifteen slots is refused, and the same plan filled to the ceiling is not" {
  # The measured hole: the rule used to compare the wave against the plan's own producer
  # count, so this shape -- one task in wave 1 of a 15-seat session, no reason recorded --
  # answered rc=0. The wave is the fleet left idle, and it is now a refusal.
  write_plan 1
  run_checker
  assert_eq "a one-child opening wave must not dispatch clean" 1 "${status}"
  assert_match "the opening width refusal names the width and the slots" \
    '^error: wave 1 is 1 tasks wide against 15 slots' "${output}"
  # Non-vacuous side: the identical plan with the wave widened to the slot count goes
  # green through the same code, so the refusal above is the width and not the fixture.
  write_plan 15
  run_checker
  assert_eq "a wave that fills the slots must dispatch clean" 0 "${status}"
  assert_not_match "a wave at the ceiling owes no width refusal" \
    'tasks wide against 15 slots' "${output}"
}

@test "every producer count below the ceiling is refused, not only a one-task wave" {
  # The review measured 2, 4, 8 and 14 producers as rc=0 with no width line. Each is the
  # same rule, and a test that pinned only k=1 would let a `min(slots, k + 1)` ship.
  local k
  for k in 2 4 8 14; do
    write_plan "${k}"
    run_checker
    assert_eq "${k} producers against 15 slots must not dispatch clean" 1 "${status}"
    assert_match "${k} producers must name their width" \
      "^error: wave 1 is ${k} tasks wide against 15 slots" "${output}"
  done
  # Non-vacuous side: one more producer than the ceiling it fell short of clears it.
  write_plan 15
  run_checker
  assert_eq "the same plan at the ceiling must dispatch clean" 0 "${status}"
  assert_not_match "a wave at the ceiling owes no width refusal" \
    'tasks wide against 15 slots' "${output}"
}

@test "the recorded reason waives the opening refusal, and the reason-free form does not" {
  # The documented escape for a plan that really is small: `narrow waves ok: <why>` in
  # `## Dispatch`. Without the reason the key is a checkbox, and a checkbox is not a
  # sentence a reviewer can read, so the refusal has to stand.
  NARROW_OK="one file per commit, so one child is the whole split"
  write_plan 1
  run_checker
  assert_eq "a plan that recorded why owes no width refusal" 0 "${status}"
  assert_not_match "the waiver must clear the opening width line" \
    'tasks wide against 15 slots' "${output}"
  # Non-vacuous side: the same plan, with the reason taken back out of the same line.
  NARROW_OK="empty"
  write_plan 1
  run_checker
  assert_eq "an empty waiver must not clear the rule" 1 "${status}"
  assert_match "the empty waiver still names the width" \
    '^error: wave 1 is 1 tasks wide against 15 slots' "${output}"
}

@test "narrow: none on the wave's own task waives nothing" {
  # The per-wave key, read the same way as the plan-wide one: a falsy value is the
  # nothing an author types to say "not waived".
  NARROW_T01="none"
  write_plan 1
  run_checker
  assert_eq "narrow: none must not clear the rule" 1 "${status}"
  assert_match "narrow: none still names the width" \
    '^error: wave 1 is 1 tasks wide against 15 slots' "${output}"
  # Non-vacuous side: a real reason on that very line, on that very task.
  NARROW_T01="the change is one file and one commit"
  write_plan 1
  run_checker
  assert_eq "a reason on the wave's own task must clear it" 0 "${status}"
  assert_not_match "the per-task waiver must clear the opening width line" \
    'tasks wide against 15 slots' "${output}"
}

@test "a reason on a later wave does not excuse the opening wave" {
  # Scope, which is what makes the waiver safe to honour at all: `narrow:` clears the
  # wave its task sits in and no other, so one sentence cannot waive a whole plan.
  NARROW_T90="the panel is three angles by construction"
  write_plan 1
  run_checker
  assert_eq "a skeptic's reason cannot clear wave 1" 1 "${status}"
  assert_match "the untouched opening wave is still refused" \
    '^error: wave 1 is 1 tasks wide against 15 slots' "${output}"
  # Non-vacuous side: the reason moves onto a task of wave 1 and the refusal goes.
  NARROW_T01="the change is one file and one commit"
  write_plan 1
  run_checker
  assert_eq "the same reason on a wave-1 task clears it" 0 "${status}"
  assert_not_match "wave 1's own waiver clears wave 1" \
    'tasks wide against 15 slots' "${output}"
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
