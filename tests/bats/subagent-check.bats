#!/usr/bin/env bats
#
# ## subagent-check.bats - hermetic coverage for scripts/subagent-check.sh
#
# The contract pinned here: the two numbers the render writes next to each other
# decide the verdict (equal is the shipped state, below is the persisted --var
# this CLI exists to catch, and above queues the extra spawns in LiteLLM so it
# counts as a finding in either direction), the cap that width is priced on is the
# smaller of max_concurrent and sampling_limit (the second only defaults to the
# first while the key is absent), a cap that is 0, negative, or not a number at all
# is a failure that names the comparison it refused rather than an ok or a warning that
# skips it, an unset HOME with no --config is a usage error
# that opens no file, the fleet's own stream count is derived from the deployments
# the swarm alias spreads over and the recipe's PARALLEL rather than from a literal
# written down here, and that derived count outranks a `# fleet-width:` comment that
# no longer matches the fleet (the comment is then the stale thing, named by both
# figures with the remedy, and it is the single verdict that width gets in either
# channel: an error under the stack's own marker and a warning in a file no marker
# claims when it claims MORE streams than the fleet holds, a warning whoever owns the
# file when it claims fewer, no claim of staleness at all where the render wrote no
# comment or where the per-box figure was a fallback or a typed --parallel rather than
# a read recipe, and the same finding rather than the missing-line word where a comment
# is present and names no number), every writer
# role's lane comes from its own key inside [subagents.models] (general-purpose,
# implementer, documenter, tester - the keys var.grok_subagents_lane drives, with
# general-purpose alone behind the writers_lane field), every one of the ten types
# both twins route carries a key there (writers and skeptics, so a gap in either is
# a failure naming its --var; mappers, so a gap there warns), a writer set whose every
# key names a session-pinned alias fails a profile the render still owns once its
# declared width passes the one box's PARALLEL that alias can serve (and stays the
# warning it was in a file no marker claims, or at a width the box can fill) - the
# mappers and the skeptics ride that same rule against their own --vars, and the
# planners, which var.grok_plan_lane pins on purpose, are judged by no alias at all,
# the [subagents] enabled key is read, so a profile whose fan-out is switched off is
# refused the width ok rather than called the fleet's own, both readers of
# max_concurrent call a quoted key the width line it is, so a width is never compared
# against nothing, the exit
# code answers the same question the printout does (a failure is 1, a warning is 1 only
# under --strict, a usage error is its own code), and --json reports the nineteen
# keys the prose just answered with - the newest carrying the slot ceiling the ceiling
# phase quotes, the smaller of the two caps, which is the figure ez-micro-plan's
# checker resolves too - while one --all row reports nine - the comment's
# own figure, the fleet's derived one, and the command that clears the row. The proxy
# config that count is derived from
# defaults to the resolved root's own file, so that default is pinned too - with the
# variable unset, with it exported, and with nothing readable under the root. Nothing
# here reads anyone's real profile:
# every run gets a fixture under BATS_TEST_TMPDIR and an explicit --config, and
# HOME is pinned to the same scratch so the default path resolves to nothing.
#
# Usage: bazelisk test //tests:bats_subagent_check_test   (from any cwd)
# Safety: reads the script, scripts/lib/common.sh, the
# scripts/lib/spark_recipe.sh the script sources, and docs/troubleshooting.md as
# data for the cite pin at the foot of this file; writes only under the per-test
# scratch tree.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
SCRIPT=""
# The lib the CLI sources for the one per-box PARALLEL read, so the tests can name
# the file that defines recipe_parallel rather than the script that only calls it.
RECIPE_LIB=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  SCRIPT="${REPO_ROOT}/scripts/subagent-check.sh"
  if [ ! -f "${SCRIPT}" ]; then
    skip "subagent-check is not in the tree"
  fi
  RECIPE_LIB="${REPO_ROOT}/scripts/lib/spark_recipe.sh"
  if [ ! -f "${RECIPE_LIB}" ]; then
    skip "scripts/lib/spark_recipe.sh is not in the tree"
  fi
  # --config defaults to $HOME/.grok/config.toml, so HOME has to be the per-test
  # scratch or a run would judge the developer's own profile and print its width.
  export HOME="${BATS_TEST_TMPDIR}"
  # The sweep writes each container's profile with mktemp under TMPDIR as
  # `subagent-check.<pid>.XXXXXX` (scripts/subagent-check.sh:2599), and one test here
  # asserts none of those survives the run. Left at the ambient /tmp that assertion
  # counts every other run on the machine, so a concurrent gate or a leftover an
  # aborted run leaked turns it red on its own. The scope has to be the per-test
  # scratch tree, not BATS_RUN_TMPDIR: the run tmpdir is shared by every test bats
  # executes within the file, and with --jobs those tests run concurrently, so a
  # file-scoped directory would count a sibling test's mid-life sweep file as this
  # test's leak. The same tree the rest of the suite isolates through - so the
  # sweep's files land here and the leak check sees only this test.
  export TMPDIR="${BATS_TEST_TMPDIR}"
  # The two fleet-derivation seams are pinned rather than merely emptied: a test
  # that never exports them must not have the fleet's stream count derived from
  # whatever this shell happens to point at, and the file's own verdicts are priced
  # against the `# fleet-width:` its fixtures write unless the test says otherwise.
  # LITELLM_CONFIG names a file that is not there instead of being left unset,
  # because an unset one now falls through to the checkout's own litellm/config.yaml
  # (fleet_stream_count's default) and would price every verdict in this file
  # against that one shipped deployment list. The tests that cover that default
  # name a scratch root of their own instead.
  export LITELLM_CONFIG="${BATS_TEST_TMPDIR}/no-such-proxy-config.yaml"
  unset SPARK_RECIPE
}

# The four families of subagent type [subagents.models] routes, in the order both
# twins render them (templates/workspace/grok-config.toml.tftpl:697-706 and its
# devcontainer twin): the writers on var.grok_subagents_lane, the mappers on
# var.grok_explore_lane, the planners on var.grok_plan_lane, the skeptics on
# var.grok_review_lane. Together these ten are every type the stack routes, so the
# fixtures write all ten - a key a fixture left out is a profile that drifted from
# the render, and the pin findings for it bury the verdict that test is about. The
# test that pins these four lists against the CLI's own constants is below, so the
# names sit here once and cannot quietly drift from what the CLI judges.
WRITER_KEYS="general-purpose implementer documenter tester"
MAPPER_KEYS="explore explorer"
PLANNER_KEYS="plan architect"
SKEPTIC_KEYS="reviewer security-auditor"

# models_lines <lane> [eol] - the ten routed keys as [subagents.models] renders
# them, one per line: the four writers from <lane>, the mappers on agent-explore,
# the planners on agent (pinned on purpose), the skeptics on agent-review. <eol> is
# the extra line ending a fixture needs, which only the CRLF profile passes.
models_lines() {
  local lane="$1" eol="${2:-}" role
  for role in ${WRITER_KEYS}; do
    printf '%s = "%s"%s\n' "${role}" "${lane}" "${eol}"
  done
  for role in ${MAPPER_KEYS}; do
    printf '%s = "agent-explore"%s\n' "${role}" "${eol}"
  done
  for role in ${PLANNER_KEYS}; do
    printf '%s = "agent"%s\n' "${role}" "${eol}"
  done
  for role in ${SKEPTIC_KEYS}; do
    printf '%s = "agent-review"%s\n' "${role}" "${eol}"
  done
}

# write_profile <path> [width] [fleet] [lane] [marker] [depth] - the [subagents]
# block as templates/*/grok-config.toml.tftpl renders it, which is the pair this
# CLI reads: the `# fleet-width:` comment directly above max_concurrent. The width
# renders from var.grok_subagent_max_concurrent, whose shipped default is the
# fleet's own stream count - the per-box figure recipe_parallel in
# scripts/lib/spark_recipe.sh reads off the recipe, times the deployments the
# swarm alias places, as //scripts:subagent-check derives it - and the
# ceiling comment from var.grok_swarm_width, so the two can disagree, which is why
# this fixture writes both numbers by hand. Each argument takes `-` to mean "this
# file never got that line", which is how the missing-key branches get a fixture
# without a second helper per shape. marker takes 1 (the comment the render
# writes), key (only the plain TOML key, which is what survives the CLI rewriting
# the file) or 0 (no ownership marker at all). The models block is the ten routed
# keys at their shipped aliases, which is the state that earns no pin finding.
# queue is the overflow policy, quoted the way the render writes it: `-` leaves the
# line out, and any other word lands between the quotes, which is how the fail and
# the neither-nor branches get a fixture without a hand-written file each.
write_profile() {
  local path="$1" width="${2:-24}" fleet="${3:-24}" lane="${4:-agent-swarm}"
  local marker="${5:-1}" depth="${6:-2}" queue="${7:-queue}"
  {
    case "${marker}" in
      1) printf '# managed-by: evo-t1-coder-stack\n' ;;
      key) printf '__evoT1Stack = true\n' ;;
    esac
    printf '[subagents]\n'
    printf 'enabled = true\n'
    [ "${fleet}" = "-" ] || printf '# fleet-width: %s\n' "${fleet}"
    [ "${width}" = "-" ] || printf 'max_concurrent = %s\n' "${width}"
    [ "${depth}" = "-" ] || printf 'max_depth = %s\n' "${depth}"
    [ "${queue}" = "-" ] || printf 'limit_behavior = "%s"\n' "${queue}"
    if [ "${lane}" != "-" ]; then
      printf '\n[subagents.models]\n'
      models_lines "${lane}"
    fi
  } >"${path}"
}

# pin_role <path> <role> <lane> - move one routed key of [subagents.models] off the
# lane write_profile gave its family. For a writer that split is the render this CLI
# has to see: the writers do not all follow general-purpose, so moving one of them is
# the half-spread state a real workspace ships. `-` drops the key whole, which is the
# state where that type inherits the parent's own session-pinned model.
pin_role() {
  local path="$1" role="$2" lane="$3"
  if [ "${lane}" = "-" ]; then
    sed -i -E "/^[[:space:]]*\"?${role}\"?[[:space:]]*=/d" "${path}"
  else
    sed -i -E "s|^[[:space:]]*\"?${role}\"?[[:space:]]*=.*|${role} = \"${lane}\"|" "${path}"
  fi
}

# write_proxy <path> <boxes> - the deployments the pin-lifted swarm alias spreads a
# fan-out over, one id line per box, which is exactly what fleet_stream_count counts.
# The fleet is these lines times the recipe's PARALLEL, so a test that wants a
# twelve-stream fleet writes three boxes and a PARALLEL of four and trusts the CLI's
# own reader to multiply them rather than naming 12 anywhere.
write_proxy() {
  local path="$1" boxes="$2" i
  : >"${path}"
  for ((i = 1; i <= boxes; i++)); do
    printf '  - model_name: agent-swarm\n    model: x\n      id: agent-swarm-spark-%s\n' "${i}" >>"${path}"
  done
}

# write_recipe <path> <parallel> - the box-side recipe line recipe_parallel reads its
# per-box PARALLEL from, in the shape scripts/spark-configure.sh writes it with
# --apply. Naming it pins the second factor instead of inheriting whatever the
# checkout's own recipe happens to say today.
write_recipe() {
  printf '%s\n' "keys=\"PARALLEL=${2} CONTEXT=262144 KV_DTYPE=int8 \\" \
    'TENSORFOLD_PREFILL_ROWS=2048"' >"${1}"
}

# read_cli_constant <NAME> - print one top-level string constant of the CLI, read
# off the script itself the way load_cli_functions reads its functions, so a fixture
# list that has to name the keys it writes cannot drift from the list the CLI judges.
read_cli_constant() {
  sed -n 's/^\('"${1}"'\)="\([^"]*\)"$/\2/p' "${SCRIPT}" | head -n 1
}

# run_check <config> [args...] - run the CLI the way an operator does, with HOME
# pinned so nothing reaches for a real profile.
run_check() {
  local config="$1"
  shift
  run env HOME="${BATS_TEST_TMPDIR}" bash "${SCRIPT}" --config "${config}" "$@"
}

# check_stdout_only <config> [args...] - print only the CLI's stdout, so a test
# that judges the --json object can never be satisfied by a prose line that
# leaked onto the wrong channel.
check_stdout_only() {
  local config="$1"
  shift
  env HOME="${BATS_TEST_TMPDIR}" bash "${SCRIPT}" --config "${config}" "$@" 2>/dev/null
}

# run_check_in <root> <config> [args...] - run the CLI with no LITELLM_CONFIG in
# its environment at all, against the checkout named by REPO_ROOT.
# resolve_checkout trusts that variable outright, so a scratch root carrying its own
# docker-compose.yml and litellm/config.yaml stands in for a checkout, which is how
# the proxy config's repo-relative default gets a fixture instead of the shipped file.
run_check_in() {
  local root="$1" config="$2"
  shift 2
  run env -u LITELLM_CONFIG HOME="${BATS_TEST_TMPDIR}" REPO_ROOT="${root}" \
    bash "${SCRIPT}" --config "${config}" "$@"
}

# load_cli_functions <name...> - source the house vocabulary the phases call into
# and eval the named production functions into this test shell, with the CLI's
# own globals at the state main() would have left them in. A test that calls a
# phase directly reads the counters, so none of them may carry over from a
# previous call. common.sh defines its own skip, so this runs after every guard
# that would otherwise want the bats builtin.
load_cli_functions() {
  local name assign
  # shellcheck source=/dev/null
  source "${REPO_ROOT}/scripts/lib/common.sh"
  # recipe_parallel lives in scripts/lib/spark_recipe.sh so the CLI and
  # scripts/spark-verify.sh share one read, so this sources the same file the CLI
  # sources and the name arrives from there rather than being extracted below.
  # shellcheck source=/dev/null
  source "${REPO_ROOT}/scripts/lib/spark_recipe.sh"
  # The CLI's top-level string constants are what its helpers compare against, and
  # the extractor carries functions only, so each is read off the script itself
  # rather than restated here: a lane or a marker added in the CLI has to reach
  # these tests in the same commit, and cannot be quietly re-pinned to a copy.
  while IFS= read -r assign; do
    printf -v "${assign%%=*}" '%s' "${assign#*=}"
  done < <(sed -n 's/^\([A-Z_][A-Z0-9_]*\)="\(.*\)"$/\1=\2/p' "${SCRIPT}")
  for name in "$@"; do
    # The report vocabulary (phase/ok/warn/note/fail_item/summary) arrives with
    # common.sh and recipe_parallel with the recipe lib above; only the CLI's own
    # functions have to be pulled out of the script, and asking for a name none of
    # the three defines stays a hard failure.
    if ! declare -F "${name}" >/dev/null; then
      load_shell_function "${SCRIPT}" "${name}"
    fi
  done
  SUMMARY_OK=0 SUMMARY_WARN=0 SUMMARY_FAIL=0 SUMMARY_FAIL_ITEMS=""
  JSON_MODE="" STRICT=0 PARALLEL=8
  MARKER_JSON="" PINNED_JSON="" PINNED_CEILING="" MAX_CONCURRENT=""
  SAMPLING_LIMIT="" FLEET_WIDTH="" FLEET_WIDTH_DERIVED="" FLEET_WIDTH_SRC="echo" WRITERS_LANE=""
  WRITERS_ROLES_JSON="" MAX_DEPTH="" SLOT_CEILING=""
}

# -- the report an operator reads, end to end ------------------------------------

@test "subagent-check: the shipped pair reports the whole report, in order" {
  local cfg="${BATS_TEST_TMPDIR}/match.toml" expected
  write_profile "${cfg}" 15 15 agent-swarm 1 2

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  expected="$(printf '%s\n' \
    '' \
    '== subagent slots ==' \
    '-> the profile' \
    'ok: stack-managed (the startup render still owns this file)' \
    '-> the width' \
    "ok: max_concurrent = 15, the fleet's own width" \
    '-> the wave' \
    "note: no session store at ${BATS_TEST_TMPDIR}/sessions - the live width is not measurable here, which says nothing about the wave you just dispatched" \
    '-> the lanes' \
    'ok: writers ride agent-swarm (unpinned: least-busy spreads over every box)' \
    '-> the depth' \
    'note: max_depth = 2 (a depth-2 child holds a fleet stream too)' \
    '-> the ceiling' \
    'note: slot ceiling = 15, read off max_concurrent (sampling_limit is absent, so it defaults to this same figure)' \
    'note: writer pins: general-purpose implementer documenter tester (agent-swarm) ride a pin-lifted alias, so a wave spreads over every box; none ride a session-pinned alias or no key at all, which queues them behind one box' \
    'note: the measured peak lives in the reflection sweeper, not in this run: python3 ~/.agents/skills/reflect-and-evolve/scripts/session_signals.py --repo . prints two fan-out lines, and the gated note: fan-out children: one carries it, beside the lanes the child sessions rode; the bare note: fan-out: line closes every run and carries no peak' \
    'summary: 3 ok, 0 warnings, 0 failed')"
  assert_eq "the six phases and their verdicts are exactly the contract" \
    "${expected}" "${output}"
}

@test "subagent-check: a width below fleet-width warns and names both ways to clear it" {
  local cfg="${BATS_TEST_TMPDIR}/narrow.toml"
  write_profile "${cfg}" 4 15 agent-swarm 1 2

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the warning names both numbers" \
    'warning: max_concurrent = 4 is below the fleet width 15' "${output}"
  assert_match "the note calls it a value that outlived its template" \
    'a rendered width below fleet-width is a value that outlived its template' "${output}"
  assert_match "the note gives the push that carries the width, at the fleet width" \
    'coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=15' "${output}"
  # The remedy has to bind. grok_subagent_max_concurrent is a plain Terraform
  # variable in templates/workspace/coder.tf, not a coder_parameter, so --var on
  # the push is the only flag that reaches it and a coder_parameter flag would
  # name nothing. The push half of the advice names what the push now does: it
  # re-derives the width off the host and forwards the derived pair when both
  # factors are measured, so the re-push moves the number instead of re-pushing
  # the coder.tf default.
  assert_match "and the template-level route that re-derives the pair" \
    'bazelisk run //scripts:push-template, which re-derives the width off this host' "${output}"
  assert_match "and makes the next run the proof" 'Re-run this check after the restart' "${output}"
  assert_not_match "no --var is ever handed to coder start" 'coder start [^ ]* --var' "${output}"
  assert_match "the number moving is what it asks to be shown" 'the number moving is the proof' "${output}"
  assert_match "a narrow fleet is a warning, not a failure" '2 ok, 1 warnings, 0 failed' "${output}"
  assert_not_match "the width is not also reported as healthy" \
    "ok: max_concurrent = 4, the fleet's own width" "${output}"
}

@test "subagent-check: the width remedy is a --var push, never a --parameter" {
  local cfg="${BATS_TEST_TMPDIR}/narrow.toml"
  write_profile "${cfg}" 4 15 agent-swarm 1 2

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the remedy is the push that carries the width" \
    'coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=15' "${output}"
  assert_match "and it names the stack-host route to the coder.tf default" \
    'bazelisk run //scripts:push-template' "${output}"
  assert_match "and it says the build and restart the push needs" \
    'build the workspace on that template version and restart it' "${output}"
  assert_not_match "no line offers --parameter as the action to run" \
    '--parameter grok_subagent_max_concurrent' "${output}"
}

@test "subagent-check: --strict promotes a narrow width to a failure without recounting it" {
  local cfg="${BATS_TEST_TMPDIR}/narrow.toml"
  write_profile "${cfg}" 4 15 agent-swarm 1 2

  run_check "${cfg}" --strict
  [ "${status}" -eq 1 ]
  assert_match "the same counts, now a non-zero exit" '2 ok, 1 warnings, 0 failed' "${output}"
  assert_match "the warning is still the finding" \
    'warning: max_concurrent = 4 is below the fleet width 15' "${output}"

  # The clean profile has nothing to promote, so --strict changes no exit code.
  write_profile "${BATS_TEST_TMPDIR}/match.toml" 15 15 agent-swarm 1 2
  run_check "${BATS_TEST_TMPDIR}/match.toml" --strict
  [ "${status}" -eq 0 ]
}

@test "subagent-check: a width above the fleet is a finding, not a free note" {
  # Above the fleet's streams is not free: past the streams the fleet holds the
  # extra spawns queue in LiteLLM, the same silent cost the below-width warning
  # exists to catch. It reads as a warning naming both numbers, and --strict
  # promotes it to a failure the way it promotes every other finding.
  local cfg="${BATS_TEST_TMPDIR}/above.toml"
  write_profile "${cfg}" 20 15 agent-swarm 1 2

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the warning names both numbers and where the extra spawns go" \
    'warning: max_concurrent = 20 is above the fleet width 15 \(the .# fleet-width:. line this render wrote\) - past the fleet.s streams the extra spawns queue in LiteLLM' \
    "${output}"
  assert_match "the width is counted as a warning, not as commentary" '2 ok, 1 warnings, 0 failed' "${output}"
  assert_not_match "above the fleet is never the shipped state" \
    "ok: max_concurrent = 20, the fleet's own width" "${output}"
  assert_not_match "and it is no longer the note that cost nothing" \
    'note: max_concurrent = 20 is above the fleet width 15' "${output}"

  run_check "${cfg}" --strict
  assert_eq "--strict makes the same finding a failure" "1" "${status}"
  assert_match "printed as an error there" \
    'error: max_concurrent = 20 is above the fleet width 15' "${output}"
  assert_match "and counted as one failure, with no warning double-counted" '2 ok, 0 warnings, 1 failed' "${output}"
}

@test "subagent-check: a profile with no fleet-width line says it predates it" {
  local cfg="${BATS_TEST_TMPDIR}/no-fleet-width.toml"
  write_profile "${cfg}" 4 - agent-swarm 1 2

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the warning is the contract's, verbatim" \
    "warning: no '# fleet-width:' line above max_concurrent - this profile predates it; restart the workspace to re-materialize" \
    "${output}"
  assert_match "and the width is not silently compared to nothing" '2 ok, 1 warnings, 0 failed' "${output}"
  assert_not_match "no below-width remedy without the number to compare against" \
    'a rendered width below fleet-width' "${output}"
}

@test "subagent-check: a stripped echo falls back to the sidecar boot parked beside it" {
  # The CLI strips every comment from config.toml at session start, so the echo is
  # gone from every out-of-boot reader of a live workspace and the empty read alone
  # would call it a render that never wrote the line. Boot parks the same figure in
  # the sidecar, and this is the state the fallback exists for: the width is priced
  # against it, and the restart order is not printed for a workspace that has it.
  local cfg="${BATS_TEST_TMPDIR}/stripped.toml"
  write_profile "${cfg}" 4 - agent-swarm 1 2
  printf '# fleet-width: 15\n' >"${BATS_TEST_TMPDIR}/.fleet-width"

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the width is priced against the sidecar's figure" \
    "warning: max_concurrent = 4 is below the fleet width 15" "${output}"
  assert_not_match "and a workspace the boot parked the sidecar for is not called predating it" \
    "this profile predates it" "${output}"
  assert_match "the below-width remedy carries the sidecar's figure" \
    "--var grok_subagent_max_concurrent=15" "${output}"
  assert_match "the counts are the below-width pair" '2 ok, 1 warnings, 0 failed' "${output}"
}

@test "subagent-check: a present echo wins over a sidecar that disagrees" {
  # The sidecar answers only where the echo is gone. A profile that still carries
  # the echo is priced on it even when the sidecar holds a different figure: the
  # two disagreeing is not a state this phase invents a verdict for, and reading
  # the sidecar over the echo would price the width on a number the profile never
  # carried.
  local cfg="${BATS_TEST_TMPDIR}/echo-wins.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  printf '# fleet-width: 10\n' >"${BATS_TEST_TMPDIR}/.fleet-width"

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the echo's own figure is what the width is priced against" \
    "ok: max_concurrent = 15, the fleet's own width" "${output}"
  assert_not_match "the sidecar's different figure never reads as the fleet width" \
    'fleet width 10' "${output}"
  assert_not_match "and a profile carrying the echo is never called predating it" \
    "this profile predates it" "${output}"
}

@test "subagent-check: a missing or malformed sidecar leaves the predates-it order" {
  # The fallback only ever removes the misdiagnosis: a profile with neither the
  # echo nor a readable sidecar is the state the order was written for, and the
  # sentence stays byte-for-byte the contract's.
  local cfg="${BATS_TEST_TMPDIR}/no-sidecar.toml"
  write_profile "${cfg}" 4 - agent-swarm 1 2

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "an absent sidecar leaves the order intact" \
    "warning: no '# fleet-width:' line above max_concurrent - this profile predates it; restart the workspace to re-materialize" \
    "${output}"

  printf '# fleet-width: ten\n' >"${BATS_TEST_TMPDIR}/.fleet-width"
  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "a sidecar with no readable figure is no ceiling" \
    "warning: no '# fleet-width:' line above max_concurrent - this profile predates it; restart the workspace to re-materialize" \
    "${output}"
  assert_not_match "and it is not priced against the text on the line" 'fleet width ten' "${output}"
}

@test "subagent-check: a --config run prices the sidecar beside the profile, not the caller's home" {
  # The sidecar boot parks beside the profile it rendered, so a --config run of a
  # foreign profile has to read the sidecar that belongs to that profile. The caller's
  # own home sidecar is the number of the run that invoked this one, and pricing a
  # different profile against it would grade that profile on a ceiling it never
  # carried - the profile is treated as predating the line instead.
  local cfg="${BATS_TEST_TMPDIR}/foreign.toml"
  write_profile "${cfg}" 4 - agent-swarm 1 2
  mkdir -p "${BATS_TEST_TMPDIR}/.grok"
  printf '# fleet-width: 99\n' >"${BATS_TEST_TMPDIR}/.grok/.fleet-width"

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "a foreign home sidecar is not this profile's ceiling" \
    "warning: no '# fleet-width:' line above max_concurrent - this profile predates it; restart the workspace to re-materialize" \
    "${output}"
  assert_not_match "the caller's home figure never reads as the fleet width" \
    'fleet width 99' "${output}"
  assert_match "and the width stands at the predates pair" '2 ok, 1 warnings, 0 failed' "${output}"

  # The same run priced on the sidecar that sits beside the named profile: the file
  # the boot parked for this render, nowhere else.
  printf '# fleet-width: 15\n' >"${BATS_TEST_TMPDIR}/.fleet-width"
  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the sidecar beside the profile is the ceiling a --config run reads" \
    "warning: max_concurrent = 4 is below the fleet width 15" "${output}"
  assert_not_match "and the foreign home figure stays out of the report" \
    'fleet width 99' "${output}"
  assert_match "the below-width counts are the pair the width phase owes" \
    '2 ok, 1 warnings, 0 failed' "${output}"
}

@test "subagent-check: a sidecar with two fleet-width lines answers with one figure" {
  # The reader takes the first line it can price, so a sidecar that ever accumulated
  # more than one echo still answers with one integer. A multi-line value is the
  # shape that would have broken the JSON channel - a raw newline inside a
  # bare number is not a token any parser accepts - and the run that left a
  # predates diagnosis for the same file prints the same figure in prose and in
  # JSON, which is what this asserts together.
  local cfg="${BATS_TEST_TMPDIR}/two-lines.toml"
  local json="" width=""
  write_profile "${cfg}" 4 - agent-swarm 1 2
  printf '# fleet-width: 15\n# fleet-width: 99\n' >"${BATS_TEST_TMPDIR}/.fleet-width"

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the first line's figure is the ceiling" \
    "warning: max_concurrent = 4 is below the fleet width 15" "${output}"
  assert_not_match "the second line's figure is not part of the width" \
    'fleet width 99' "${output}"
  assert_match "the below-width counts are the pair the width phase owes" \
    '2 ok, 1 warnings, 0 failed' "${output}"

  json="$(check_stdout_only "${cfg}" --json)"
  width="$(printf '%s\n' "${json}" | python3 -c \
    'import json,sys; print(json.load(sys.stdin)["fleet_width"])')"
  assert_eq "the machine channel carries the one figure, as a number" "15" "${width}"
}

@test "subagent-check: an unreadable sidecar prints nothing and keeps the predates order" {
  # The reader's stderr stays off the report: a file whose permissions bar it is
  # the same state as an absent one, so the prose keeps the contract's sentence
  # byte for byte, nothing sed-shaped leaks into the run, and the counts are the
  # predates pair.
  local cfg="${BATS_TEST_TMPDIR}/unreadable.toml"
  write_profile "${cfg}" 4 - agent-swarm 1 2
  printf '# fleet-width: 15\n' >"${BATS_TEST_TMPDIR}/.fleet-width"
  chmod 000 "${BATS_TEST_TMPDIR}/.fleet-width"

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the predates order is the one a barred sidecar keeps" \
    "warning: no '# fleet-width:' line above max_concurrent - this profile predates it; restart the workspace to re-materialize" \
    "${output}"
  assert_not_match "the reader's sed never leaks a permission error into the run" \
    'Permission denied' "${output}"
  assert_match "the counts are the predates pair" '2 ok, 1 warnings, 0 failed' "${output}"
}

@test "subagent-check: a sidecar-sourced stale finding names the sidecar, not the render's line" {
  # The echo is gone from this profile - the CLI stripped it at session start - and
  # the sidecar beside it carries the figure the render parked. Where that figure
  # outlives the fleet, the finding is the sidecar's: the operator goes to check the
  # file boot parked, and a sentence naming the render's own line points at a line
  # that is not in the file anymore.
  local cfg="${BATS_TEST_TMPDIR}/stale-sidecar.toml"
  local proxy="${BATS_TEST_TMPDIR}/proxy.yaml" recipe="${BATS_TEST_TMPDIR}/recipe.sh"
  write_profile "${cfg}" 10 - agent-swarm 1 2
  printf '# fleet-width: 15\n' >"${BATS_TEST_TMPDIR}/.fleet-width"
  write_proxy "${proxy}" 2
  write_recipe "${recipe}" 5
  export LITELLM_CONFIG="${proxy}" SPARK_RECIPE="${recipe}"

  run_check "${cfg}"
  assert_eq "a sidecar that no longer describes the fleet is not a clean run" "1" "${status}"
  assert_match "the finding names the sidecar file the operator should check" \
    "error: the fleet-width sidecar ${BATS_TEST_TMPDIR}/.fleet-width that boot parked is stale: it says 15" \
    "${output}"
  assert_match "and the fleet's own figure beside it" \
    'but the fleet.s own width is 10 \(swarm deployments x PARALLEL\)' "${output}"
  assert_not_match "a sidecar-sourced figure is never called the render's own line" \
    "the '# fleet-width:' this render wrote" "${output}"
  assert_match "the stale finding is the width's only verdict, so no ok follows it" \
    '2 ok, 0 warnings, 1 failed' "${output}"
}

@test "subagent-check: the unjudged-comparison note names its source when the sidecar answered" {
  # --parallel outranks the recipe, so the derived count is a number this run was
  # told rather than one the fleet states: the stale test declines and the note
  # says which figure stands. Where the standing figure came off the sidecar boot
  # parked, the note names that file; where it came off the echo, the echo wording
  # stays the byte the docs pin.
  local cfg="${BATS_TEST_TMPDIR}/told.toml"
  local proxy="${BATS_TEST_TMPDIR}/proxy.yaml" recipe="${BATS_TEST_TMPDIR}/recipe.sh"
  write_profile "${cfg}" 8 - agent-swarm 1 2
  printf '# fleet-width: 8\n' >"${BATS_TEST_TMPDIR}/.fleet-width"
  write_proxy "${proxy}" 2
  write_recipe "${recipe}" 5
  export LITELLM_CONFIG="${proxy}" SPARK_RECIPE="${recipe}"

  run_check "${cfg}" --parallel 4
  [ "${status}" -eq 0 ]
  assert_match "the sidecar is the source the note attributes the figure to" \
    "note: the fleet-width sidecar ${BATS_TEST_TMPDIR}/.fleet-width that boot parked says 8 and the deployments on this host would make it 8, but the two are not compared here: --parallel supplied the per-box figure, which is a number this run was told rather than one the fleet states - that figure stands as the fleet's width" \
    "${output}"
  assert_not_match "and the echo's wording stays with the echo" \
    "the '# fleet-width:' line says" "${output}"

  # The same run with the sidecar gone and the echo back in the profile: the note
  # takes the echo's own wording, the byte the docs pin, and the run prices clean.
  rm -f "${BATS_TEST_TMPDIR}/.fleet-width"
  write_profile "${cfg}" 8 8 agent-swarm 1 2
  run_check "${cfg}" --parallel 4
  [ "${status}" -eq 0 ]
  assert_match "the echo's wording is the byte the docs pin, for the run that carries the echo" \
    "note: the '# fleet-width:' line says 8 and the deployments on this host would make it 8, but the two are not compared here: --parallel supplied the per-box figure, which is a number this run was told rather than one the fleet states - the render's own line stands as the fleet's width" \
    "${output}"
  assert_not_match "the sidecar's name stays out of the run that carries the echo" \
    'the fleet-width sidecar' "${output}"
  assert_match "and the run that carries the echo prices itself clean" \
    '3 ok, 0 warnings, 0 failed' "${output}"
}

@test "subagent-check: a profile with no max_concurrent line warns instead of guessing" {
  local cfg="${BATS_TEST_TMPDIR}/no-width.toml"
  write_profile "${cfg}" - 15 agent-swarm 1 2

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "it names the table that is there and the line that is not" \
    "warning: the \[subagents\] table carries no 'max_concurrent' line - a hand edit, which no restart undoes" "${output}"
  assert_not_match "and it does not order a restart for a hand edit" 'restart the workspace' "${output}"
  assert_match "no width verdict is printed for a width that is not there" \
    '2 ok, 1 warnings, 0 failed' "${output}"
}

@test "subagent-check: a width that is not an integer is no width at all" {
  # The render writes a bare integer. A stringified one is what a hand edit or a
  # CLI rewrite leaves behind, and reading it as 4 would report a width the
  # session never gets. It is also not the same finding as a table that never
  # carried the line: the line sits there in plain sight, so the verdict has to
  # quote it rather than order a restart for a render that already ran. And it
  # leaves the run non-zero: a cap that admits no subagent is not a state one
  # warning may close, and the sentence says the comparison was refused rather
  # than letting the skip go unmentioned.
  local cfg="${BATS_TEST_TMPDIR}/stringified.toml"
  write_profile "${cfg}" 4 15 agent-swarm 1 2
  sed -i 's/^max_concurrent = 4$/max_concurrent = "4"/' "${cfg}"

  run_check "${cfg}"
  [ "${status}" -eq 1 ]
  assert_match "the quoted value is quoted back as the thing that is wrong" \
    "the cap this session is given is not a width it can use: 'max_concurrent' = \"4\"" "${output}"
  assert_match "and it says what a width has to be" \
    'only a positive integer admits a subagent' "${output}"
  assert_match "and it refuses the comparison instead of skipping it" \
    'the width-vs-fleet comparison is refused here rather than silently skipped' "${output}"
  assert_match "naming the fleet width it was never compared against" \
    'the fleet width it would have been judged against is 15' "${output}"
  assert_not_match "the quoted value does not read as a width of 4" 'max_concurrent = 4' "${output}"
  assert_not_match "and a line that is present is not called a missing one" \
    "carries no 'max_concurrent' line" "${output}"
  assert_match "the finding is counted as the failure it is" '2 ok, 0 warnings, 1 failed' "${output}"
}

@test "subagent-check: sampling_limit alone is the width when max_concurrent is absent" {
  # docs/grok-build-and-agents.md: sampling_limit defaults to max_concurrent only
  # while the key is absent, so a profile that carries it and not the other does
  # have a width, and calling that profile widthless is how a session with a real
  # cap got sent to restart its workspace over a render that already ran.
  local cfg="${BATS_TEST_TMPDIR}/sampling-only.toml" proxy="${BATS_TEST_TMPDIR}/proxy-config.yaml"
  write_profile "${cfg}" - 15 agent-swarm 1 2
  sed -i 's/^# fleet-width: 15$/# fleet-width: 15\nsampling_limit = 15/' "${cfg}"

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_not_match "a cap that is present is not called a missing line" \
    "carries no 'max_concurrent' line" "${output}"
  assert_not_match "and no restart is ordered for a hand edit that has a cap" \
    "this profile has no \[subagents\] table" "${output}"
  # The ceiling lives on max_concurrent's own line, so with that line gone the
  # profile records no ceiling either and the phase says so rather than comparing
  # the cap against nothing.
  assert_match "the missing ceiling is still the finding" \
    "no '# fleet-width:' line above max_concurrent" "${output}"

  # With the fleet's own facts reachable the cap is judged against them, and the
  # verdict names the key it came from: this session is capped by sampling_limit,
  # not by a max_concurrent it never carried.
  {
    printf '  - model_name: agent-swarm\n    model: x\n'
    printf '      id: agent-swarm-spark-1\n      id: agent-swarm-spark-2\n'
  } >"${proxy}"
  export LITELLM_CONFIG="${proxy}" SPARK_RECIPE="${BATS_TEST_TMPDIR}/none.sh"
  sed -i 's/^sampling_limit = 15$/sampling_limit = 20/' "${cfg}"
  run_check "${cfg}"
  assert_match "the cap is priced against the derived fleet width" \
    'warning: sampling_limit = 20 is above the fleet width 16' "${output}"
}

@test "subagent-check: two caps price the verdict on the smaller and are never a failure" {
  # A render that sets both is legitimate, so nothing here may error because the two
  # disagree. The verdict is priced on the smaller, because that is the cap a spawn
  # really queues behind, and the warning has to name both numbers and say which one
  # it used - the drift the docs warn about is precisely one of them moving alone.
  local cfg="${BATS_TEST_TMPDIR}/two-caps.toml"
  write_profile "${cfg}" 20 15 agent-swarm 1 2
  sed -i 's/^max_concurrent = 20$/max_concurrent = 20\nsampling_limit = 15/' "${cfg}"

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "both numbers are named" \
    "warning: the profile caps this session twice: max_concurrent = 20 and sampling_limit = 15" "${output}"
  assert_match "and the one it used is named with them" \
    'pricing the verdict on the smaller, sampling_limit = 15' "${output}"
  assert_match "the smaller is what was compared to the fleet" \
    "ok: sampling_limit = 15, the fleet's own width" "${output}"
  assert_not_match "the wider cap is not compared, so it is not above the fleet" \
    'is above the fleet width' "${output}"
  assert_not_match "a pair that only differs is never an error" 'error: ' "${output}"
  assert_match "one warning, and the run stays clean" '3 ok, 1 warnings, 0 failed' "${output}"
}

@test "subagent-check: equal caps are the shipped state and say nothing twice" {
  local cfg="${BATS_TEST_TMPDIR}/equal-caps.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  sed -i 's/^max_concurrent = 15$/max_concurrent = 15\nsampling_limit = 15/' "${cfg}"

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_not_match "two caps that agree are not a finding" 'caps this session twice' "${output}"
  assert_match "and the width is the shipped one" \
    "ok: max_concurrent = 15, the fleet's own width" "${output}"
}

@test "subagent-check: zero, a negative, and a non-numeric cap are findings, never an ok" {
  # --parallel refuses 0 with exit 2, so 0 cannot be a healthy width read out of the
  # profile either. Each of the three shapes used to reach the arithmetic test: 0
  # against a fleet-width of 0 printed the ok line for the shipped state outright,
  # and a negative or a string read as a table that never carried the line. Each is
  # now a failure that names the comparison it refused, because a cap admitting no
  # subagent must not leave the run clean on one warning.
  local cfg="${BATS_TEST_TMPDIR}/bad-width.toml" shape
  for shape in 0 -3 '"8"' wide; do
    write_profile "${cfg}" "${shape}" 15 agent-swarm 1 2
    run_check "${cfg}"
    [ "${status}" -eq 1 ]
    assert_match "the shape ${shape} is quoted back as the thing that is wrong" \
      "the cap this session is given is not a width it can use: 'max_concurrent' = ${shape}" "${output}"
    assert_match "and ${shape} is not called the fleet's own width" \
      'only a positive integer admits a subagent' "${output}"
    assert_match "and ${shape} is refused against the fleet rather than skipped" \
      'the width-vs-fleet comparison is refused here rather than silently skipped' "${output}"
    assert_not_match "no ok is printed for ${shape}" \
      "ok: max_concurrent = ${shape}, the fleet's own width" "${output}"
    assert_not_match "and ${shape} is not called a missing line either" \
      "carries no 'max_concurrent' line" "${output}"
    assert_match "the finding is counted for ${shape}" '2 ok, 0 warnings, 1 failed' "${output}"
  done

  # The pair that used to print the shipped-state ok outright: a zero on both sides
  # of the comparison agreed with itself.
  write_profile "${cfg}" 0 0 agent-swarm 1 2
  run_check "${cfg}"
  [ "${status}" -eq 1 ]
  assert_not_match "0 against a fleet width of 0 is not the shipped state" \
    "ok: max_concurrent = 0, the fleet's own width" "${output}"
  assert_match "and it is still the finding, failed rather than warned" \
    '2 ok, 0 warnings, 1 failed' "${output}"
}

@test "subagent-check: sampling_limit carries its own bad shape too" {
  local cfg="${BATS_TEST_TMPDIR}/bad-sampling.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  sed -i 's/^max_concurrent = 15$/max_concurrent = 15\nsampling_limit = 0/' "${cfg}"

  run_check "${cfg}"
  [ "${status}" -eq 1 ]
  assert_match "the second cap is judged by the same rule" \
    "'sampling_limit' = 0 - only a positive integer admits a subagent" "${output}"
  assert_not_match "and a zero there is not compared as a width" \
    'is below the fleet width 15' "${output}"
  assert_match "counted once, not per key, and as a failure" '2 ok, 0 warnings, 1 failed' "${output}"
}

@test "subagent-check: enabled = false refuses the width it cannot earn" {
  # The key both twins write above the fleet-width echo decides whether anything can
  # spawn at all, and no reader in this CLI looked at it, so a profile whose fan-out
  # was switched off closed with the very ok a healthy 15-wide session gets. The width
  # verdict now refuses that claim and names the key, and the two later phases say
  # what their verdicts are worth over a wave that cannot start.
  local cfg="${BATS_TEST_TMPDIR}/off.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  sed -i 's/^enabled = true$/enabled = false/' "${cfg}"

  run_check "${cfg}"
  [ "${status}" -eq 1 ]
  assert_match "the finding names the key and what it switches off" \
    'error: enabled = false in \[subagents\] switches subagents off' "${output}"
  assert_match "and it takes the width claim back by name" \
    'max_concurrent = 15 is no width any session gets while the key is off' "${output}"
  assert_not_match "the off profile is never called the shipped state" \
    "ok: max_concurrent = 15, the fleet's own width" "${output}"
  assert_match "the lanes phase says its aliases judge nothing" \
    'note: the enabled key switches subagents off, so no writer rides any lane' "${output}"
  assert_match "and the depth phase says the same of the two ceiling keys" \
    'max_depth and limit_behavior judge nothing' "${output}"
  assert_match "one failure, beside the profile's own ok" '1 ok, 0 warnings, 1 failed' "${output}"
}

@test "subagent-check: an off fan-out is a warning in a profile no marker claims" {
  # The severity follows who owns the file, the rule every other render-written key
  # already answers to: the render cannot leave enabled = false behind, so a file it
  # still owns fails on it, while the same line in an operator's own file is a choice.
  local cfg="${BATS_TEST_TMPDIR}/off-foreign.toml"
  write_profile "${cfg}" 15 15 agent-swarm 0 2
  sed -i 's/^enabled = true$/enabled = false/' "${cfg}"

  run_check "${cfg}"
  assert_match "the same sentence, printed as a warning" \
    'warning: enabled = false in \[subagents\] switches subagents off' "${output}"
  assert_not_match "and never the failure a rendered profile gets" \
    'error: enabled = false in \[subagents\]' "${output}"
  assert_match "and the missing marker is still its own failure" '0 ok, 1 warnings, 1 failed' "${output}"
}

@test "subagent-check: an enabled value that is neither word is refused, not guessed" {
  # A yes, a 1, or any other text is not the TOML word true, and a run that cannot
  # tell whether subagents spawn has no business printing an ok about how many of them
  # fit. A quoted true is still the word true, which is how a CLI rewrite leaves it.
  local cfg="${BATS_TEST_TMPDIR}/enabled-shape.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  sed -i 's/^enabled = true$/enabled = yes/' "${cfg}"

  run_check "${cfg}"
  [ "${status}" -eq 1 ]
  assert_match "the unreadable value is quoted back as the thing that is wrong" \
    'error: enabled = yes in \[subagents\] is neither true nor false' "${output}"
  assert_not_match "and the width is not certified beside it" \
    "ok: max_concurrent = 15, the fleet's own width" "${output}"

  write_profile "${cfg}" 15 15 agent-swarm 1 2
  sed -i 's/^enabled = true$/enabled = "true"/' "${cfg}"
  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "a quoted true is still on, so the shipped render stays clean" \
    "ok: max_concurrent = 15, the fleet's own width" "${output}"
}

@test "subagent-check: subagents_enabled_state answers the four shapes the key can hold" {
  # The one reader every off-state verdict goes through, pinned on its own: a state it
  # got wrong silences a whole phase or certifies one that should not be certified.
  local cfg="${BATS_TEST_TMPDIR}/enabled-state.toml"
  load_cli_functions profile_table profile_has_table profile_raw_value \
    subagents_enabled_state subagents_fanout_off
  CONFIG="${cfg}"

  write_profile "${cfg}" 15 15 agent-swarm 1 2
  assert_eq "the word the render writes is on" "on" "$(subagents_enabled_state)"
  run ! subagents_fanout_off
  sed -i 's/^enabled = true$/enabled = false/' "${cfg}"
  assert_eq "and false is off" "off" "$(subagents_enabled_state)"
  subagents_fanout_off
  sed -i 's/^enabled = false$/enabled = "false"/' "${cfg}"
  assert_eq "a quoted false is off too, quotes and all" "off" "$(subagents_enabled_state)"
  sed -i 's/^enabled = "false"$/enabled = maybe/' "${cfg}"
  assert_eq "and anything else is unreadable, never silently on" "unreadable" "$(subagents_enabled_state)"
  subagents_fanout_off
  sed -i '/^enabled = maybe$/d' "${cfg}"
  assert_eq "a profile that never carried the key is absent" "absent" "$(subagents_enabled_state)"
  run ! subagents_fanout_off
}

@test "subagent-check: any width above the fleet is questioned, whatever its digit count" {
  # The old test questioned only a run of five digits, so 99 against a fleet of 15
  # printed nothing at all. The ceiling is the fleet's stream count, not a literal
  # 32 written down beside a comment.
  local cfg="${BATS_TEST_TMPDIR}/wide.toml"
  write_profile "${cfg}" 99 15 agent-swarm 1 2

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "99 is named against 15" \
    'warning: max_concurrent = 99 is above the fleet width 15' "${output}"
  assert_match "and the finding is counted" '2 ok, 1 warnings, 0 failed' "${output}"
  assert_not_match "it is not the free note any more" 'note: max_concurrent = 99' "${output}"

  # A width past the parameter's own ceiling still gets that verdict, word for word,
  # because a run that long is not comparable by arithmetic at all.
  write_profile "${cfg}" 99999999999999999999 15 agent-swarm 1 2
  run_check "${cfg}"
  assert_match "the absurd run still reads as impossible" \
    'is not a width this stack can mean' "${output}"
  assert_not_match "and no bash integer error leaks out" 'integer expression expected' "${output}"
}

@test "subagent-check: the fleet width is derived from the deployments and the recipe" {
  # No profile line claims the fleet's width here, so the ceiling has to come from
  # the fleet's own facts: the deployments the pin-lifted swarm alias spreads a
  # fan-out over, times the PARALLEL one box serves. The count is derived, so the
  # number below is what the two fixtures multiply to and not a literal this file
  # trusts - three deployments at the recipe's own PARALLEL.
  local cfg="${BATS_TEST_TMPDIR}/derived.toml" proxy="${BATS_TEST_TMPDIR}/proxy-config.yaml"
  write_profile "${cfg}" 25 - agent-swarm 1 2
  {
    printf '  - model_name: agent-swarm\n    model: x\n      id: agent-swarm-spark-1\n'
    printf '  - model_name: agent-swarm\n    model: x\n      id: agent-swarm-spark-2\n'
    printf '  - model_name: agent-swarm\n    model: x\n      id: agent-swarm-spark-3\n'
    printf '  - model_name: agent-swarm-fast\n    model: x\n      id: agent-swarm-fast-spark-1\n'
  } >"${proxy}"
  export LITELLM_CONFIG="${proxy}"

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the width is named against the derived count" \
    'warning: max_concurrent = 25 is above the fleet width 24' "${output}"
  assert_match "and the verdict says where the count came from" \
    'the fleet.s streams: swarm deployments x PARALLEL' "${output}"
  assert_not_match "the profile is not sent to a restart over a number it never wrote" \
    "no '# fleet-width:' line" "${output}"

  # The other factor comes from the recipe too: a box that serves nine streams
  # carries three boxes at twenty-seven, and 25 is under that. Nothing is hard-coded
  # on either side of this assertion.
  printf '%s\n' 'keys="PARALLEL=9 CONTEXT=262144 KV_DTYPE=int8 \' \
    'TENSORFOLD_PREFILL_ROWS=2048"' >"${BATS_TEST_TMPDIR}/recipe.sh"
  export SPARK_RECIPE="${BATS_TEST_TMPDIR}/recipe.sh"
  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_not_match "nine streams a box makes 25 a legal width" \
    'is above the fleet width' "${output}"
  assert_match "and the profile still says its own fleet-width line is missing" \
    "no '# fleet-width:' line" "${output}"
}

@test "subagent-check: the default PARALLEL is the recipe's, not the CLI's own literal" {
  # Three copies of PARALLEL 8 exist in this repo and only the one in this CLI was
  # ever read by a test, so a box-count or recipe change could move the fleet under
  # the verdict. The default is read off the recipe now, and the literal that stays
  # is only the fallback - which still has to agree with the recipe, or the fleet
  # width the sibling gate multiplies by is a number no box runs with.
  local recipe_parallel cli_parallel cfg="${BATS_TEST_TMPDIR}/derived.toml"
  local proxy="${BATS_TEST_TMPDIR}/proxy-config.yaml"
  load_cli_functions fleet_stream_count recipe_parallel
  recipe_parallel="$(sed -nE 's/^[[:space:]]*keys="PARALLEL=([1-9][0-9]*)[[:space:]]+.*/\1/p' \
    "${REPO_ROOT}/scripts/spark-configure.sh" | head -n 1)"
  assert_eq "the recipe states its own PARALLEL" "1" \
    "$(printf '%s' "${recipe_parallel}" | grep -cE '^[1-9][0-9]*$')"
  cli_parallel="$(sed -n 's/^DEFAULT_PARALLEL=\([1-9][0-9]*\)$/\1/p' "${SCRIPT}")"
  assert_eq "the CLI's fallback is the recipe's own number, not a copy that drifted" \
    "${recipe_parallel}" "${cli_parallel}"
  assert_eq "and it is one line, which is what the fleet-width gate multiplies by" \
    "1" "$(grep -c '^DEFAULT_PARALLEL=[1-9][0-9]*$' "${SCRIPT}")"

  # With no recipe named, the run reads the checkout's own - the same file
  # //scripts:spark-configure writes onto a box - so a recipe change moves this CLI's
  # verdict with no edit here.
  write_profile "${cfg}" 20 - agent-swarm 1 2
  {
    printf '  - model_name: agent-swarm\n    model: x\n'
    printf '      id: agent-swarm-spark-1\n      id: agent-swarm-spark-2\n'
  } >"${proxy}"
  export LITELLM_CONFIG="${proxy}"
  unset SPARK_RECIPE
  REPO_ROOT_RESOLVED="${REPO_ROOT}"
  DEFAULT_PARALLEL="${cli_parallel}"
  assert_eq "two boxes at the PARALLEL the recipe states" \
    "$((2 * recipe_parallel))" "$(fleet_stream_count)"

  # An unreadable source is no answer at all: the caller then compares against the
  # render's own line rather than against a width nobody chose.
  LITELLM_CONFIG="${BATS_TEST_TMPDIR}/no-such-proxy-config.yaml"
  assert_eq "no proxy config is no derived count" "" "$(fleet_stream_count)"
  LITELLM_CONFIG="${proxy}"
  SPARK_RECIPE="${BATS_TEST_TMPDIR}/no-such-recipe.sh"
  assert_eq "and a missing recipe falls back to the literal rather than to nothing" \
    "$((2 * cli_parallel))" "$(fleet_stream_count)"

  # One source, not a copy that can drift: the figure is read in exactly one
  # function, and that function sits in scripts/lib/spark_recipe.sh beside the
  # scripts/spark-verify.sh read of the same figure, so a recipe change cannot move
  # one consumer and leave the other behind. Both callers - the lib's own fleet
  # product and this CLI's global PARALLEL, which the pinned-lane warning prints -
  # go through it rather than naming the fallback themselves.
  assert_eq "the lib defines recipe_parallel once" "1" \
    "$(grep -c '^recipe_parallel() {$' "${RECIPE_LIB}")"
  assert_eq "and documents it the way every other helper is documented" "1" \
    "$(grep -c '^# @function recipe_parallel$' "${RECIPE_LIB}")"
  assert_eq "the CLI carries no second copy of the reader" "0" \
    "$(grep -c '^recipe_parallel() {$' "${SCRIPT}")"
  assert_eq "and sources the one copy instead" "1" \
    "$(grep -c 'find_lib spark_recipe.sh' "${SCRIPT}")"
  assert_eq "the lib's product and this CLI's own readers are the only callers" "5" \
    "$(cat "${SCRIPT}" "${RECIPE_LIB}" | grep -cF '$(recipe_parallel)')"
  assert_eq "and this CLI asks that helper four times - the last-resort derivation, main's PARALLEL, the derived product it rescales onto --parallel, and the provenance probe - never its own pattern" "4" \
    "$(grep -cF '$(recipe_parallel)' "${SCRIPT}")"
  assert_eq "the CLI's own literal is named twice - the global's seed and the derivation that saves it around the probe - and nothing else reads it" "2" \
    "$(grep -c '${DEFAULT_PARALLEL}' "${SCRIPT}")"
  assert_eq "and recipe_parallel owns the fallback read" "1" \
    "$(sed -n '/^recipe_parallel() {/,/^}/p' "${RECIPE_LIB}" | grep -c 'DEFAULT_PARALLEL}')"
  assert_eq "while the product asks the helper, never the literal" "1" \
    "$(sed -n '/^fleet_stream_count() {/,/^}/p' "${RECIPE_LIB}" |
      grep -cF 'parallel="$(recipe_parallel)"')"
  assert_eq "the lib defines the fleet product once" "1" \
    "$(grep -c '^fleet_stream_count() {$' "${RECIPE_LIB}")"
  assert_eq "documents it like every other helper" "1" \
    "$(grep -c '^# @function fleet_stream_count$' "${RECIPE_LIB}")"
  assert_eq "and the CLI carries no second copy of it" "0" \
    "$(grep -c '^fleet_stream_count() {$' "${SCRIPT}")"

  # Not vacuous: perturb the recipe's own figure in a scratch copy and the run
  # follows it, both in the derived count and in the sentence an operator reads.
  local recipe7="${BATS_TEST_TMPDIR}/recipe7.sh"
  sed -E 's/^([[:space:]]*keys="PARALLEL=)[1-9][0-9]*/\17/' \
    "${REPO_ROOT}/scripts/spark-configure.sh" >"${recipe7}"
  assert_eq "the scratch recipe really states 7" "1" \
    "$(grep -cE '^[[:space:]]*keys="PARALLEL=7 ' "${recipe7}")"
  assert_eq "and 7 is not the fallback, so a verdict naming 7 came from the recipe" \
    "0" "$(grep -c '^DEFAULT_PARALLEL=7$' "${SCRIPT}")"
  export SPARK_RECIPE="${recipe7}"
  assert_eq "the derived count follows the perturbed figure" "14" \
    "$(fleet_stream_count)"
}

# last_resort_parallel <file> - the per-box figure this CLI answers with when no recipe
# is reachable: the one bare DEFAULT_PARALLEL=<n> assignment it carries. Read off the
# file rather than remembered here, so a retune lands in this suite in the same commit
# it lands in the CLI.
last_resort_parallel() {
  sed -n 's/^DEFAULT_PARALLEL=\([1-9][0-9]*\)$/\1/p' "${1}" | head -n 1
}

# require_recipe_parallel <label> <file> <derived> - one last-resort copy against the
# PARALLEL the recipe really states. A copy that parsed to nothing fails rather than
# agreeing, because a grep that matched nothing must never report a match.
require_recipe_parallel() {
  local label="${1}" file="${2}" derived="${3}" value
  value="$(last_resort_parallel "${file}")"
  if [[ ! ${value} =~ ^[1-9][0-9]*$ ]]; then
    printf 'FAIL: %s: no DEFAULT_PARALLEL line to read in %s\n' "${label}" "${file}" >&2
    return 1
  fi
  if [ "${value}" != "${derived}" ]; then
    printf 'FAIL: %s: %s answers %s where the recipe states %s\n' \
      "${label}" "${file}" "${value}" "${derived}" >&2
    return 1
  fi
}

@test "subagent-check: derive_default_parallel takes the recipe's figure and keeps the literal only for an unreadable recipe" {
  # One owner for the per-box figure: this CLI ranged its own literal beside the recipe
  # that states it, so a bump the recipe got and this file did not left the pinned-lane
  # warning and the fleet-width comparison naming a ceiling no box was ever given. The
  # literal stays only for a run that cannot read the recipe at all, and the derivation
  # proves it by asking recipe_parallel with the fallback pinned to 0 -- a figure no
  # keys= line can carry.
  local scratch literal
  literal="$(last_resort_parallel "${SCRIPT}")"
  [[ ${literal} =~ ^[1-9][0-9]*$ ]] ||
    fail "no bare DEFAULT_PARALLEL line to read in ${SCRIPT}"
  scratch="$(make_scratch)"
  mkdir -p "${scratch}/scripts"
  load_cli_functions derive_default_parallel
  write_recipe "${scratch}/scripts/spark-configure.sh" 3

  SPARK_RECIPE="${scratch}/scripts/spark-configure.sh"
  REPO_ROOT_RESOLVED="${scratch}"
  DEFAULT_PARALLEL="${literal}"
  derive_default_parallel
  assert_eq "a readable recipe owns the figure" "3" "${DEFAULT_PARALLEL}"

  SPARK_RECIPE="${scratch}/no-such-recipe.sh"
  DEFAULT_PARALLEL="${literal}"
  derive_default_parallel
  assert_eq "an unreadable recipe leaves the last resort alone" "${literal}" \
    "${DEFAULT_PARALLEL}"
}

@test "subagent-check: its last-resort per-box figure is the recipe's own PARALLEL" {
  # The agreement the fleet's arithmetic is billed on, pinned rather than assumed: the
  # figure this CLI falls back to has to be the one the recipe states, read through the
  # production reader rather than a remembered constant. The scratch half carries the
  # teeth, so a comparison that matched nothing cannot pass as agreement.
  local derived scratch copy recipe7
  # shellcheck disable=SC1091
  source "${RECIPE_LIB}"
  SPARK_RECIPE="${REPO_ROOT}/scripts/spark-configure.sh"
  REPO_ROOT_RESOLVED="${REPO_ROOT}"
  DEFAULT_PARALLEL=0
  derived="$(recipe_parallel)"
  if [[ ! ${derived} =~ ^[1-9][0-9]*$ ]]; then
    printf 'FAIL: no PARALLEL to read off the recipe in scripts/spark-configure.sh\n' >&2
    return 1
  fi
  require_recipe_parallel "subagent-check.sh" "${SCRIPT}" "${derived}" || return 1

  scratch="$(make_scratch)"
  mkdir -p "${scratch}/scripts"
  copy="${scratch}/scripts/subagent-check.sh"
  cp "${SCRIPT}" "${copy}"
  sed -i "s/^DEFAULT_PARALLEL=${derived}\$/DEFAULT_PARALLEL=$(( derived + 1 ))/" "${copy}"
  assert_eq "the perturbed copy really moved" \
    "$(( derived + 1 ))" "$(last_resort_parallel "${copy}")"
  if require_recipe_parallel "perturbed copy" "${copy}" "${derived}"; then
    printf 'FAIL: a copy a recipe bump left behind still read as agreement\n' >&2
    return 1
  fi

  # And the derivation is a read rather than a restatement: a perturbed recipe has to
  # move the figure it lands in DEFAULT_PARALLEL, which is the only way this suite can
  # tell the recipe's own answer from the shipped literal echoed back.
  recipe7="${scratch}/scripts/spark-configure.sh"
  write_recipe "${recipe7}" 7
  load_cli_functions derive_default_parallel
  SPARK_RECIPE="${recipe7}"
  REPO_ROOT_RESOLVED="${scratch}"
  DEFAULT_PARALLEL="${derived}"
  derive_default_parallel
  assert_eq "a recipe that states another figure moves the last resort" "7" \
    "${DEFAULT_PARALLEL}"
  assert_eq "and 7 is not the shipped literal, so that figure came off the recipe" "0" \
    "$(last_resort_parallel "${SCRIPT}" | grep -c '^7$' || true)"
}

# extracted_body <file> <name> - the exact bytes of one column-0 function, which is
# the same text load_shell_function evals, so comparing two copies of a function
# compares what actually runs rather than a grep's impression of it. Under
# //tests:shell_coverage ${REPO_ROOT} resolves into the instrumented mirror, and the
# mirror opens every function with one ledger statement naming its own file, so two
# byte-identical copies of a function in two different files can never compare equal
# once instrumented. Drop that one statement here, in the comparison helper only, so
# the compare sees the body rather than the mirror's bookkeeping; tests/extract_fn.py
# still prints it, because a suite that evals an extracted function is credited in
# the ledger by exactly that statement.
extracted_body() {
  local body="" status=0
  body="$(python3 "${REPO_ROOT}/tests/extract_fn.py" "${1}" "${2}")" ||
    status=$?
  [ "${status}" -eq 0 ] || return "${status}"
  printf '%s\n' "${body}" |
    sed -E '\#^  printf .* >>"\$\{EVO_COV_LEDGER:-/dev/null\}";$#d'
}

# write_recipe_state <path> <value> - the recipe's keys= line with PARALLEL set to
# exactly <value>, which may be a figure no box could serve (0, seven, -3), or `-` for
# the keys= line with no PARALLEL key at all. write_recipe above takes only a figure
# the reader would accept, so the states that have to be refused need their own writer.
write_recipe_state() {
  if [ "${2}" = "-" ]; then
    printf '%s\n' 'keys="CONTEXT=262144 KV_DTYPE=int8 \' \
      'TENSORFOLD_PREFILL_ROWS=2048"' >"${1}"
  else
    printf '%s\n' "keys=\"PARALLEL=${2} CONTEXT=262144 KV_DTYPE=int8 \\" \
      'TENSORFOLD_PREFILL_ROWS=2048"' >"${1}"
  fi
}

# pinned_profile <path> - the profile the recipe states are priced against: both caps
# present, so the ceiling phase quotes the smaller of them, and every writer key on a
# session-pinned alias, which is the one profile state that makes this CLI print the
# per-box figure it derived (the prose's "one box's PARALLEL <n>" and pinned_ceiling).
pinned_profile() {
  write_profile "${1}" 2 6 agent 1 2
  sed -i 's/^max_concurrent = 2$/max_concurrent = 2\nsampling_limit = 4/' "${1}"
}

# sibling_parallel <recipe> <checkout> - the per-box figure scripts/spark-verify.sh
# compares a live box against for that recipe, read off the line its own run prints.
# curl, ssh and timeout come from the shared stubs and the host is the address
# tests/bats/spark-verify.bats already stubs, so this half-run dials nothing and writes
# only inside the scratch checkout it is handed; the run exits non-zero over the stub
# DOWN verdict, which is why its status is not the answer here.
sibling_parallel() {
  local recipe="$1" checkout="$2" out=""
  out="$(env -u DOCKER_HOST REPO_ROOT="${checkout}" SPARK_RECIPE="${recipe}" \
    STUB_SSH_RC=1 bash "${REPO_ROOT}/scripts/spark-verify.sh" --no-tests 10.0.0.1 2>&1)" ||
    true
  printf '%s\n' "${out}" |
    sed -nE 's/.*compared against ([1-9][0-9]*) streams.*/\1/p' | head -n 1
}

@test "subagent-check: derive_default_parallel is still the sibling's body, byte for byte" {
  # The copy claim this CLI's own @function block makes - "copied line for line", at
  # scripts/spark-verify.sh:166 - rested on the gate alone: nothing had ever put the
  # two bodies beside each other. They are compared here as the bytes the extractor
  # evals, and the third copy of the same function in the tree - the one in
  # scripts/spark-configure.sh, the recipe's own CLI - is compared the same way, so a
  # retune that reaches one CLI and not the others is a failing test rather than a
  # comment that quietly stops being true.
  local verify="${REPO_ROOT}/scripts/spark-verify.sh"
  local configure="${REPO_ROOT}/scripts/spark-configure.sh"
  local here there other cite cited actual
  if [ ! -f "${verify}" ] || [ ! -f "${configure}" ]; then
    skip "the sibling CLIs this copy is pinned against are not in the tree"
  fi
  here="$(extracted_body "${SCRIPT}" derive_default_parallel)" ||
    fail "no derive_default_parallel to read in ${SCRIPT}"
  there="$(extracted_body "${verify}" derive_default_parallel)" ||
    fail "no derive_default_parallel to read in ${verify}"
  other="$(extracted_body "${configure}" derive_default_parallel)" ||
    fail "no derive_default_parallel to read in ${configure}"
  [ -n "${here}" ] || fail "the extractor answered nothing for ${SCRIPT}"
  assert_eq "the sibling's body and this copy are the same bytes" "${there}" "${here}"
  assert_eq "and so is the recipe CLI's copy, the third of the three" "${other}" "${here}"

  # The block cites the sibling by line as well as by name, and a line cite rots the
  # first time that file grows above the function: the cite is checked against where
  # the sibling really opens it, so a stale cite fails here instead of misleading the
  # next reader who goes to the line and finds something else.
  cite="$(grep -n 'scripts/spark-verify\.sh:[0-9][0-9]*' "${SCRIPT}" | head -n 1)"
  [ -n "${cite}" ] || fail "the @function block no longer cites the sibling by line"
  cited="$(printf '%s' "${cite}" | sed -n 's|.*/spark-verify\.sh:\([0-9][0-9]*\).*|\1|p')"
  actual="$(grep -n '^derive_default_parallel() {$' "${verify}" | head -n 1 | cut -d: -f1)"
  assert_eq "and the cite names the line the sibling really opens the function at" \
    "${actual}" "${cited}"

  # Not vacuous: the comparison has teeth, so a body that moved on its own is caught
  # rather than agreed with. A scratch copy of the sibling gains one statement.
  local scratch perturbed
  scratch="$(make_scratch)"
  perturbed="${scratch}/spark-verify.sh"
  sed 's/^  local probe=""/  local probe="" perturbed=1/' "${verify}" >"${perturbed}"
  assert_eq "the scratch sibling really moved" "1" \
    "$(grep -c 'perturbed=1' "${perturbed}")"
  if [ "$(extracted_body "${perturbed}" derive_default_parallel)" = "${here}" ]; then
    fail "a sibling body with one statement added still read as agreement"
  fi
}

@test "subagent-check: the figure it derives is the figure the sibling derives for the same recipe" {
  # The other half of the gap: neither copy had ever been run against a recipe. Both
  # CLIs are handed the same fixture here, and the number this one prints for a pinned
  # writer set has to be the number the sibling compares every live box against, in
  # every state the one keys= line can carry - including the four a box could never
  # serve, where both answer with the last resort rather than with nothing.
  local verify="${REPO_ROOT}/scripts/spark-verify.sh"
  local cfg="${BATS_TEST_TMPDIR}/parity.toml" proxy="${BATS_TEST_TMPDIR}/parity-proxy.yaml"
  local recipe checkout figure here there state
  if [ ! -f "${verify}" ]; then
    skip "scripts/spark-verify.sh is not in the tree"
  fi
  use_stubs curl ssh timeout || skip "the curl, ssh and timeout stubs are not available"
  # spark-verify writes sparks/*.jsonl into the checkout it resolves, so it runs
  # against a scratch tree that carries the two files it reads by path.
  checkout="$(make_scratch)"
  mkdir -p "${checkout}/scripts/lib/probes"
  printf 'services: {}\n' >"${checkout}/docker-compose.yml"
  cp "${REPO_ROOT}/scripts/lib/probes/spark-verify.sh" \
    "${checkout}/scripts/lib/probes/spark-verify.sh"
  pinned_profile "${cfg}"
  write_proxy "${proxy}" 2
  export LITELLM_CONFIG="${proxy}"
  recipe="${BATS_TEST_TMPDIR}/parity-recipe.sh"

  for state in 3 0 seven -3 -; do
    write_recipe_state "${recipe}" "${state}"
    export SPARK_RECIPE="${recipe}"
    run_check "${cfg}"
    [ "${status}" -eq 0 ]
    here="$(printf '%s\n' "${output}" |
      sed -nE "s/.*one box's PARALLEL ([0-9]+) is the useful width.*/\1/p" |
      head -n 1)"
    there="$(sibling_parallel "${recipe}" "${checkout}")"
    [ -n "${here}" ] ||
      fail "PARALLEL=${state}: this CLI printed no per-box figure at all"
    [ -n "${there}" ] ||
      fail "PARALLEL=${state}: the sibling printed no per-box figure at all"
    assert_eq "both CLIs put the same per-box figure on a recipe whose PARALLEL=${state}" \
      "${there}" "${here}"
    # And a state that changes the figure changes it in both, so the agreement above
    # cannot be two copies of one remembered literal.
    if [ "${state}" = "3" ]; then
      assert_eq "the readable recipe moved both off the last resort" "3" "${here}"
    fi
  done
}

@test "subagent-check: every recipe state lands its figure and leaves the slot ceiling alone" {
  # The five shapes the one keys= line can carry, run end to end through the CLI
  # rather than through the extracted function: a figure the recipe really states, and
  # the four it cannot state (0, a word, a negative, no key at all), each of which has
  # to leave the last resort standing rather than price a wave at zero streams. The
  # ceiling note is the machine's own figure - the smaller of the two caps the profile
  # carries - so it must read the same in every one of those states and never carry a
  # number that came off the recipe.
  local cfg="${BATS_TEST_TMPDIR}/states.toml" proxy="${BATS_TEST_TMPDIR}/states-proxy.yaml"
  local recipe literal state expected json
  literal="$(last_resort_parallel "${SCRIPT}")"
  [[ ${literal} =~ ^[1-9][0-9]*$ ]] ||
    fail "no bare DEFAULT_PARALLEL line to read in ${SCRIPT}"
  [ "${literal}" != "3" ] ||
    fail "the last resort is 3, so a recipe stating 3 would prove nothing here"
  pinned_profile "${cfg}"
  write_proxy "${proxy}" 2
  export LITELLM_CONFIG="${proxy}"
  recipe="${BATS_TEST_TMPDIR}/states-recipe.sh"

  for state in number zero nonnumeric negative absent; do
    case "${state}" in
      number)
        expected=3
        write_recipe_state "${recipe}" 3
        ;;
      zero)
        expected="${literal}"
        write_recipe_state "${recipe}" 0
        ;;
      nonnumeric)
        expected="${literal}"
        write_recipe_state "${recipe}" seven
        ;;
      negative)
        expected="${literal}"
        write_recipe_state "${recipe}" -3
        ;;
      absent)
        expected="${literal}"
        write_recipe_state "${recipe}" -
        ;;
    esac
    export SPARK_RECIPE="${recipe}"
    run_check "${cfg}"
    [ "${status}" -eq 0 ] ||
      fail "[${state}] the run left ${status} behind: ${output}"
    assert_match "[${state}] the prose names the per-box figure the run derived" \
      "warning: writers ride agent .session-pinned: one box's PARALLEL ${expected} is the useful width." \
      "${output}"
    json="$(check_stdout_only "${cfg}" --json)"
    assert_match "[${state}] and the machine channel carries that same figure" \
      "\"pinned_ceiling\":${expected}," "${json}"
    # The ceiling note is the profile's figure in both channels, unchanged by whatever
    # the recipe said: 2 is the smaller of the max_concurrent = 2 and sampling_limit = 4
    # this fixture carries, quoted the way the phase quotes a two-cap profile.
    assert_match "[${state}] the ceiling note still quotes the smaller cap" \
      'note: slot ceiling = 2, read off max_concurrent .the profile carries both caps, and the smaller is what a spawn queues behind.' \
      "${output}"
    assert_match "[${state}] and the machine channel agrees with the note" \
      '"slot_ceiling":2,' "${json}"
    assert_not_match "[${state}] and no recipe figure reaches the ceiling note" \
      'slot ceiling = .*PARALLEL' "${output}"
    if [ "${state}" = "number" ]; then
      assert_not_match "[${state}] a recipe that states its figure is not called a fallback" \
        'the per-box figure is .* by fallback' "${output}"
    else
      assert_match "[${state}] the run says the figure is a fallback, not a measurement" \
        "no recipe was reachable, so the per-box figure is ${literal} by fallback and not a measurement" \
        "${output}"
    fi
  done
}

@test "subagent-check: the fleet's width arithmetic lives in the lib, not in prose" {
  # recipe_parallel and fleet_stream_count in scripts/lib/spark_recipe.sh derive the
  # per-box and total figures once, and both fleet CLIs read them through that one
  # copy, so a comment that spells the product out - a box count times a PARALLEL
  # value, or the render's own width figure - is a second copy that outlives the
  # fleet it describes. That copy is exactly the drift the stale-comment finding
  # exists to catch, so neither file's prose may carry a number the lib derives.
  local configure="${REPO_ROOT}/scripts/spark-configure.sh"
  local remembered='[0-9]+ ?x ?[0-9]+|[0-9]+ ?\* ?[0-9]+|fleet-width: [0-9]+|ships [0-9]+ outright|recipe default of [0-9]+|PARALLEL [0-9]+ is the recipe default'
  if [ ! -f "${configure}" ]; then
    skip "scripts/spark-configure.sh is not in the tree"
  fi
  assert_eq "the CLI's header and help name the deriving functions, never the product" "0" \
    "$(grep -Ec "${remembered}" "${SCRIPT}")"
  assert_eq "and the recipe's own comments and its generated override header agree" "0" \
    "$(grep -Ec "${remembered}" "${configure}")"

  # Not vacuous: a re-introduced literal is the state this refuses, so the same scan
  # has to catch one written back into a scratch copy of the CLI's header.
  local reintroduced="${BATS_TEST_TMPDIR}/subagent-check.remembered.sh"
  {
    printf '%s\n' '# A 3 x 5 fleet leaves # fleet-width: 15 certifying it forever.'
    cat "${SCRIPT}"
  } >"${reintroduced}"
  assert_eq "and the scan refuses the copy that spells the arithmetic out" "1" \
    "$(grep -Ec "${remembered}" "${reintroduced}")"
}

@test "subagent-check: a fleet-width the fleet still agrees with keeps the width ok" {
  # The derived count only outranks the comment when the two disagree, so the ok
  # this CLI is paid to print has to survive a fleet the render still describes:
  # three swarm deployments at a recipe PARALLEL of 5 is the fifteen the comment
  # says, and nothing here may call that render stale.
  local cfg="${BATS_TEST_TMPDIR}/agree.toml"
  local proxy="${BATS_TEST_TMPDIR}/proxy.yaml" recipe="${BATS_TEST_TMPDIR}/recipe.sh"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  write_proxy "${proxy}" 3
  write_recipe "${recipe}" 5
  export LITELLM_CONFIG="${proxy}" SPARK_RECIPE="${recipe}"

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the pair agreeing is still the shipped state" \
    "ok: max_concurrent = 15, the fleet's own width" "${output}"
  assert_not_match "and a fleet the render describes earns no stale line" \
    'is stale' "${output}"
  assert_not_match "nor the restart order that belongs to a missing comment" \
    "no '# fleet-width:' line" "${output}"
}

@test "subagent-check: a fleet-width the fleet outgrew is called stale by name" {
  # The defect: the comment is written from var.grok_swarm_width at push time, so a
  # deployment taken out of the swarm alias leaves `# fleet-width: 15` certifying a
  # ten-stream fleet forever, and the width priced against it printed the ok. The
  # derived count is the measurement and the comment is the record, so the comment
  # gets the finding, both figures are printed, and the remedy is the template
  # re-push and the parameter refresh - not a restart, which cannot rewrite a number
  # the fleet changed.
  local cfg="${BATS_TEST_TMPDIR}/stale.toml"
  local proxy="${BATS_TEST_TMPDIR}/proxy.yaml" recipe="${BATS_TEST_TMPDIR}/recipe.sh"
  local json="" derived="" declared=""
  write_profile "${cfg}" 10 15 agent-swarm 1 2
  write_proxy "${proxy}" 2
  write_recipe "${recipe}" 5
  export LITELLM_CONFIG="${proxy}" SPARK_RECIPE="${recipe}"

  run_check "${cfg}"
  assert_eq "a render that no longer describes the fleet is not a clean run" "1" "${status}"
  assert_match "the finding names the comment it calls stale, and the old figure" \
    "error: the '# fleet-width:' this render wrote is stale: it says 15" "${output}"
  assert_match "and the fleet's own figure beside it" \
    'but the fleet.s own width is 10 \(swarm deployments x PARALLEL\)' "${output}"
  # The finding is the width's single verdict. The ok it used to print beside the
  # error is the bug this asserts against: one width reading as the shipped state and
  # a fault in the same run, and the sweep counted that ok in its summary as well.
  assert_not_match "the stale finding is the width's only verdict, so no ok follows it" \
    "ok: max_concurrent = 10, the fleet's own width" "${output}"
  assert_eq "and the width phase counted exactly the one failure" \
    "summary: 2 ok, 0 warnings, 1 failed" \
    "$(printf '%s\n' "${output}" | grep '^summary: ')"
  assert_match "the remedy names the template re-push" \
    'note: .*//scripts:push-template re-pushes it' "${output}"
  assert_match "and the refresh carries the derived figure on the --var push" \
    '--var grok_subagent_max_concurrent=10 brings the width itself to the fleet there is' "${output}"
  assert_match "and it names the build and restart that make the push take" \
    'the workspace then needs a build on that template version and a restart' "${output}"

  # Both figures on the machine channel, each under its own key: overwriting
  # fleet_width would hide the very disagreement this finding is about. The run
  # exits 1 on this profile, so the command substitution carries that status too.
  json="$(check_stdout_only "${cfg}" --json || true)"
  declared="$(printf '%s\n' "${json}" | python3 -c \
    'import json,sys; print(json.load(sys.stdin)["fleet_width"])')"
  derived="$(printf '%s\n' "${json}" | python3 -c \
    'import json,sys; print(json.load(sys.stdin)["fleet_width_derived"])')"
  assert_eq "fleet_width stays the comment's own figure" "15" "${declared}"
  assert_eq "and fleet_width_derived carries what the fleet says" "10" "${derived}"
}

@test "subagent-check: a stale comment in a file no marker claims stays a warning" {
  # The same pair, judged by who owns the file, exactly as every other render-owned
  # key is judged: a restart cannot fix either one, but a file the render never
  # touches again is the operator's own and gets the warning. The run still exits 1,
  # and it does so on the profile phase's own marker finding - the stale line must
  # not be a second error stacked on it.
  local cfg="${BATS_TEST_TMPDIR}/stale-foreign.toml"
  local proxy="${BATS_TEST_TMPDIR}/proxy.yaml" recipe="${BATS_TEST_TMPDIR}/recipe.sh"
  write_profile "${cfg}" 10 15 agent-swarm 0 2
  write_proxy "${proxy}" 2
  write_recipe "${recipe}" 5
  export LITELLM_CONFIG="${proxy}" SPARK_RECIPE="${recipe}"

  run_check "${cfg}"
  assert_match "the stale comment prints as a warning here" \
    "warning: the '# fleet-width:' this render wrote is stale: it says 15" "${output}"
  assert_not_match "and never as the error the render-owned file gets" \
    "error: the '# fleet-width:'" "${output}"
  assert_eq "the one error is the marker finding, not this one" "1" \
    "$(printf '%s\n' "${output}" | grep -c '^error: ')"
  assert_match "and that one error is the profile phase's own" \
    'error: .* carries neither stack marker' "${output}"
}

@test "subagent-check: with no comment at all the verdict is priced on the derived count" {
  # The other half of the seam: absent is not stale, and the derived figure is what
  # the width gets measured against when the render left no comment behind. Two
  # profiles, because the above-derived path answers and returns: one whose width
  # passes the fleet's streams is the one that keeps the missing-line warning, and
  # the one that does not is the one that names the derived count as its ceiling.
  local cfg="${BATS_TEST_TMPDIR}/no-comment.toml"
  local proxy="${BATS_TEST_TMPDIR}/proxy.yaml" recipe="${BATS_TEST_TMPDIR}/recipe.sh"
  local json="" width="" derived=""
  write_proxy "${proxy}" 3
  write_recipe "${recipe}" 5
  export LITELLM_CONFIG="${proxy}" SPARK_RECIPE="${recipe}"

  write_profile "${cfg}" 20 - agent-swarm 1 2
  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the width is measured against the derived count" \
    "warning: max_concurrent = 20 is above the fleet width 15 \\(the fleet's streams: swarm deployments x PARALLEL\\)" \
    "${output}"
  assert_not_match "and a comment that was never written is not called stale" \
    'is stale' "${output}"

  # The same profile at the derived width is the shipped state with no comment to
  # agree with: the restart order is the whole verdict, and the width ok is priced on
  # the count the fleet states rather than on nothing at all.
  write_profile "${cfg}" 15 - agent-swarm 1 2
  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the missing line keeps its own remedy" \
    "warning: no '# fleet-width:' line above max_concurrent" "${output}"
  assert_not_match "and no stale claim is made about a line that is not there" \
    'is stale' "${output}"

  json="$(check_stdout_only "${cfg}" --json)"
  width="$(printf '%s\n' "${json}" | python3 -c \
    'import json,sys; print(json.load(sys.stdin)["fleet_width"])')"
  derived="$(printf '%s\n' "${json}" | python3 -c \
    'import json,sys; print(json.load(sys.stdin)["fleet_width_derived"])')"
  assert_eq "an absent comment is null on the machine channel" "None" "${width}"
  assert_eq "while the derived figure rides beside it" "15" "${derived}"
}

@test "subagent-check: stale_fleet_width_finding grades one sentence by who owns the file" {
  # The unit half, and the only place the exit code can be read without the profile
  # phase's own marker failure in the way: driven through check_width and finish, the
  # stale comment under the stack marker is the failure that closes the run on 1, and
  # the same pair in a file no marker claims is one warning the run exits 0 on. Both
  # severities come out of one body, so the sweep and a single run cannot grade one
  # stale render two ways.
  local out="${BATS_TEST_TMPDIR}/stale.out" rc=0 owned="" foreign=""
  load_cli_functions phase ok warn note fail_item report_by_severity finish \
    profile_table profile_has_table profile_line profile_int profile_raw_value \
    profile_fleet_width profile_carries_marker session_width fleet_stream_count profile_fleet_width_line \
    over_fleet_finding unusable_cap_finding subagents_enabled_state \
    subagents_fanout_off subagents_off_finding stale_fleet_width_finding check_width derive_fleet_width fleet_width_is_derivable profile_fleet_width_comment_state

  local cfg="${BATS_TEST_TMPDIR}/stale-owned.toml"
  local proxy="${BATS_TEST_TMPDIR}/proxy.yaml" recipe="${BATS_TEST_TMPDIR}/recipe.sh"
  write_profile "${cfg}" 10 24 agent-swarm 1 2
  write_proxy "${proxy}" 2
  write_recipe "${recipe}" 5
  export LITELLM_CONFIG="${proxy}" SPARK_RECIPE="${recipe}"
  CONFIG="${cfg}"
  check_width >"${out}" 2>&1
  assert_eq "under the marker the stale comment is one failure" "1" "${SUMMARY_FAIL}"
  assert_eq "and no warning beside it" "0" "${SUMMARY_WARN}"
  owned="$(grep '^error: ' "${out}" | head -n 1)"

  # The identical pair in a file the render does not own: same body, same words, one
  # notch down, and the run it closes answers 0 because a warning is not a failure.
  write_profile "${cfg}" 10 24 agent-swarm 0 2
  CONFIG="${cfg}"
  SUMMARY_OK=0 SUMMARY_WARN=0 SUMMARY_FAIL=0
  check_width >"${out}" 2>&1
  assert_eq "without the marker nothing fails" "0" "${SUMMARY_FAIL}"
  assert_eq "and the stale comment is the one warning" "1" "${SUMMARY_WARN}"
  foreign="$(grep '^warning: ' "${out}" | head -n 1)"
  rc=0
  (finish >/dev/null 2>&1) || rc=$?
  assert_eq "a stale comment in a file no marker claims exits 0" "0" "${rc}"

  # One sentence, two severities: strip the word each line opens with and the two
  # findings have to be the same bytes.
  assert_eq "both channels say the identical thing about one stale render" \
    "${owned#error: }" "${foreign#warning: }"
}

@test "subagent-check: a narrowed fleet leaves the comment that claims fewer streams a warning" {
  # The documented fleet-shrink: configure fewer SPARKn_HOST entries and the fleet
  # really is the narrower width, while the derived count greps the swarm deployment
  # lines this checkout commits and still answers fifteen. The rule that condemned any
  # disagreement called that render stale under the stack marker and exited 1, which
  # blocked a supported operator move. Direction is what decides: claiming fewer
  # streams than the fleet holds queues nothing, so it warns whoever owns the file,
  # while the profile the test above judges - claiming more - keeps the failure.
  local cfg="${BATS_TEST_TMPDIR}/narrowed-fleet.toml"
  local proxy="${BATS_TEST_TMPDIR}/proxy15.yaml" recipe="${BATS_TEST_TMPDIR}/recipe5.sh"
  local json="" declared="" derived=""
  write_profile "${cfg}" 10 10 agent-swarm 1 2
  write_proxy "${proxy}" 3
  write_recipe "${recipe}" 5
  export LITELLM_CONFIG="${proxy}" SPARK_RECIPE="${recipe}"

  run_check "${cfg}"
  assert_eq "the narrowed fleet is a clean run, not the exit 1 the old rule printed" \
    "0" "${status}"
  assert_match "the warning names the comment's figure and the fleet's own" \
    "warning: the '# fleet-width:' this render wrote is stale: it says 10 but the fleet's own width is 15 \(swarm deployments x PARALLEL\)" \
    "${output}"
  assert_match "and says why fewer is the direction that stays soft" \
    'claiming fewer streams than the fleet holds queues nothing' "${output}"
  assert_not_match "no marker promotes the conservative direction to an error" \
    "error: the '# fleet-width:'" "${output}"
  assert_eq "one warning, and it is this finding alone" \
    "summary: 2 ok, 1 warnings, 0 failed" \
    "$(printf '%s\n' "${output}" | grep '^summary: ')"
  json="$(check_stdout_only "${cfg}" --json || true)"
  declared="$(printf '%s\n' "${json}" | python3 -c \
    'import json,sys; print(json.load(sys.stdin)["fleet_width"])')"
  derived="$(printf '%s\n' "${json}" | python3 -c \
    'import json,sys; print(json.load(sys.stdin)["fleet_width_derived"])')"
  assert_eq "the machine channel keeps both figures apart, as the over-claim does" \
    "10" "${declared}"
  assert_eq "and the fleet's own width beside it" "15" "${derived}"
}

@test "subagent-check: the conservative stale warning carries the re-push remedy itself" {
  # The lane remedy at the foot of pinned_family_finding names the command that
  # lifts the pin beside the finding it prints; the conservative warning names the
  # command that re-derives the width line the same way, because the comment is
  # written from the fleet at push time and only a push reads the fleet again. The
  # remedy rides the warning line, not only the note beside it: the warning is the
  # verdict an operator reads first.
  local cfg="${BATS_TEST_TMPDIR}/remedy.toml"
  local proxy="${BATS_TEST_TMPDIR}/proxy.yaml" recipe="${BATS_TEST_TMPDIR}/recipe.sh"
  local warning=""
  write_profile "${cfg}" 10 10 agent-swarm 1 2
  write_proxy "${proxy}" 3
  write_recipe "${recipe}" 5
  export LITELLM_CONFIG="${proxy}" SPARK_RECIPE="${recipe}"

  run_check "${cfg}"
  assert_eq "the remedy moves no verdict: the run is still the clean warning" "0" "${status}"
  warning="$(printf '%s\n' "${output}" | grep '^warning: ' | head -n 1)"
  assert_match "the warning itself carries the re-push remedy" \
    'the width line is push-derived, and bazelisk run //scripts:push-template on the host re-derives it' \
    "${warning}"
  assert_eq "and the remedy adds no finding to the tally" \
    "summary: 2 ok, 1 warnings, 0 failed" \
    "$(printf '%s\n' "${output}" | grep '^summary: ')"
}

@test "subagent-check: an assumed per-box figure makes no staleness claim at all" {
  # Both figures have to be ones this run read before a comment may be called stale.
  # Two states used to convict a correct comment of being wrong with exit 1: the
  # recipe unreachable, where the per-box figure is DEFAULT_PARALLEL, and --parallel
  # supplied, where it is a number an operator typed. Each now says which figure it
  # could not compare and leaves the render's own line standing - and --parallel still
  # moves the derived figure the machine channel carries, because honouring the flag
  # and trusting it for a verdict are two different questions.
  local cfg="${BATS_TEST_TMPDIR}/guessed.toml"
  local proxy="${BATS_TEST_TMPDIR}/proxy2.yaml" recipe="${BATS_TEST_TMPDIR}/recipe5.sh"
  local derived=""
  write_profile "${cfg}" 7 7 agent-swarm 1 2
  write_proxy "${proxy}" 2
  write_recipe "${recipe}" 5

  # Two boxes at the fallback PARALLEL of 8 would be sixteen, against a comment that says
  # seven - the disagreement the old rule turned into an error nobody could check.
  export LITELLM_CONFIG="${proxy}"
  export SPARK_RECIPE="${BATS_TEST_TMPDIR}/no-such-recipe.sh"
  run_check "${cfg}"
  assert_eq "a comment no fleet was measured against is a clean run" "0" "${status}"
  assert_not_match "and no comment is called stale off an assumed figure" \
    'is stale' "${output}"
  assert_match "the run names the figure it could not get and why" \
    'the two are not compared here: no recipe was reachable, so the per-box figure is 8 by fallback and not a measurement' \
    "${output}"
  assert_match "the render's own line stands as the fleet's width" \
    "ok: max_concurrent = 7, the fleet's own width" "${output}"
  json="$(check_stdout_only "${cfg}" --json || true)"
  derived="$(printf '%s\n' "${json}" | python3 -c \
    'import json,sys; print(json.load(sys.stdin)["fleet_width_derived"])')"
  assert_eq "the assumed product still rides the machine channel, unread as a verdict" \
    "16" "${derived}"

  # The flag outranks the recipe in the product and buys no finding with it.
  export SPARK_RECIPE="${recipe}"
  run_check "${cfg}" --parallel 4
  assert_eq "a run given --parallel over a comment it disagrees with exits clean" \
    "0" "${status}"
  assert_not_match "and a typed figure convicts nothing" 'is stale' "${output}"
  assert_match "the note names the flag as the reason" \
    '--parallel supplied the per-box figure' "${output}"
  derived="$(check_stdout_only "${cfg}" --json --parallel 4 | python3 -c \
    'import json,sys; print(json.load(sys.stdin)["fleet_width_derived"])')"
  assert_eq "two boxes at the supplied 4, not the recipe's 5: the flag is honoured" \
    "8" "${derived}"
}

@test "subagent-check: a comment with no number on it is the finding, not a missing line" {
  # `# fleet-width: ten` is a comment somebody wrote. Answering it with "this profile
  # predates it" and exit 0 told the operator to restart a workspace whose render had
  # already run, and the machine channel still carried the derived figure as if the run
  # had compared something. A comment that exists and cannot be read is judged the way
  # a comment that disagrees is judged - the marker decides the severity, because
  # nothing in the file can be shown to be the conservative kind - and the truly
  # absent line keeps its own sentence, which is what keeps the two states apart.
  local cfg="${BATS_TEST_TMPDIR}/ten.toml"
  local proxy="${BATS_TEST_TMPDIR}/proxy15b.yaml" recipe="${BATS_TEST_TMPDIR}/recipe5b.sh"
  local json="" declared="" derived=""
  write_proxy "${proxy}" 3
  write_recipe "${recipe}" 5
  export LITELLM_CONFIG="${proxy}" SPARK_RECIPE="${recipe}"

  write_profile "${cfg}" 15 ten agent-swarm 1 2
  run_check "${cfg}"
  assert_eq "an unreadable comment under the render's marker is a failure" "1" "${status}"
  assert_match "the finding names the comment it cannot read" \
    "error: the '# fleet-width:' this render wrote carries no width this CLI can read" \
    "${output}"
  assert_match "and carries the fleet's own figure beside it" \
    'the fleet.s own width is 15 \(swarm deployments x PARALLEL\)' "${output}"
  assert_not_match "it is never waved through as a profile that predates the line" \
    "no '# fleet-width:' line" "${output}"
  assert_not_match "and it is not called stale with a figure it never stated" \
    'is stale' "${output}"
  json="$(check_stdout_only "${cfg}" --json || true)"
  declared="$(printf '%s\n' "${json}" | python3 -c \
    'import json,sys; print(json.load(sys.stdin)["fleet_width"])')"
  derived="$(printf '%s\n' "${json}" | python3 -c \
    'import json,sys; print(json.load(sys.stdin)["fleet_width_derived"])')"
  assert_eq "an unreadable comment is null where an absent one is, on the machine channel" \
    "None" "${declared}"
  assert_eq "while the derived figure rides beside it" "15" "${derived}"

  # The same comment in a file no marker claims: the warning the marker rule gives.
  write_profile "${cfg}" 15 ten agent-swarm 0 2
  run_check "${cfg}"
  assert_match "an unowned file gets the same finding one notch down" \
    "warning: the '# fleet-width:' this render wrote carries no width this CLI can read" \
    "${output}"
  assert_not_match "and never as the error the render owns" \
    "error: the '# fleet-width:'" "${output}"

  # With no deployments to count either, the sentence has to stand on its own: a
  # dangling "the fleet's own width is" is worse than the finding without it.
  export LITELLM_CONFIG="${BATS_TEST_TMPDIR}/no-such-proxy-config.yaml"
  write_profile "${cfg}" 15 ten agent-swarm 1 2
  run_check "${cfg}"
  assert_eq "a comment nobody can read fails even with no fleet to measure" "1" "${status}"
  assert_not_match "and names no fleet figure it does not have" \
    "the fleet's own width is" "${output}"

  # The absent line keeps its own words, so the two states stay apart.
  write_profile "${cfg}" 15 - agent-swarm 1 2
  run_check "${cfg}"
  assert_match "a table that never carried the line still says it predates it" \
    "warning: no '# fleet-width:' line above max_concurrent - this profile predates it" \
    "${output}"
}

@test "subagent-check: recipe_parallel is the figure a pinned lane is measured against" {
  # The per-box number inside the pinned-writer warning is provenance-bearing: it
  # is the recipe's PARALLEL, read through recipe_parallel, not a literal that
  # would keep saying 8 after a recipe retuned a box. --parallel still outranks the
  # recipe, which is what the flag exists for.
  local scratch="${BATS_TEST_TMPDIR}/recipe3.sh"
  local cfg="${BATS_TEST_TMPDIR}/pinned.toml"
  load_cli_functions recipe_parallel
  local fallback
  fallback="$(sed -n 's/^DEFAULT_PARALLEL=\([1-9][0-9]*\)$/\1/p' "${SCRIPT}")"
  DEFAULT_PARALLEL="${fallback}"
  printf '%s\n' 'keys="PARALLEL=3 CONTEXT=262144 KV_DTYPE=int8 \' 'PORT=8888"' \
    >"${scratch}"

  SPARK_RECIPE="${scratch}"
  assert_eq "a named recipe states the figure" "3" "$(recipe_parallel)"
  SPARK_RECIPE="${BATS_TEST_TMPDIR}/no-such-recipe.sh"
  assert_eq "an unreachable recipe falls back to the CLI's own literal" \
    "${fallback}" "$(recipe_parallel)"
  SPARK_RECIPE="${BATS_TEST_TMPDIR}"
  assert_eq "and a directory is no recipe either" "${fallback}" "$(recipe_parallel)"

  # End to end: the same figure the recipe states is the number in the warning.
  # The width sits at that figure, so the verdict stays the pinned warning this
  # test reads the number out of: a width past the box the writers ride is the
  # failure the drift tests below judge.
  write_profile "${cfg}" 3 3 agent 1 2
  export SPARK_RECIPE="${scratch}"
  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the pinned warning prints the recipe's figure" \
    'warning: writers ride agent \(session-pinned: one box.s PARALLEL 3 is the useful width\)' \
    "${output}"
  assert_not_match "and never the literal the recipe replaced" 'PARALLEL 8' "${output}"
  assert_match "the finding is still a warning, so the boot path stays clean" \
    '2 ok, 1 warnings, 0 failed' "${output}"

  # The flag is the operator's override and outranks the trusted source.
  run_check "${cfg}" --parallel 9
  assert_match "the flag wins over the recipe" \
    'writers ride agent \(session-pinned: one box.s PARALLEL 9 is the useful width\)' \
    "${output}"
}

@test "subagent-check: the proxy config defaults to the resolved root's own, not to nothing" {
  # An unset LITELLM_CONFIG used to mean no derived count at all, so a bare
  # `bazelisk run //scripts:subagent-check` priced a wave against no figure and
  # nobody could tell that from a fleet of one box. The default now names the
  # resolved root's own litellm/config.yaml the way recipe_parallel names the root's
  # own recipe - and it stays a path rather than a figure: an exported value still
  # outranks it, and a root with nothing readable there is still the empty answer.
  local root="${BATS_TEST_TMPDIR}/fleet-root"
  local exported="${BATS_TEST_TMPDIR}/exported-config.yaml"
  local want=""
  load_cli_functions fleet_stream_count recipe_parallel
  export SPARK_RECIPE="${REPO_ROOT}/scripts/spark-configure.sh"
  want="$(recipe_parallel)"
  assert_eq "the recipe states a usable per-box figure" "1" \
    "$(printf '%s' "${want}" | grep -cE '^[1-9][0-9]*$')"
  mkdir -p "${root}/litellm"
  {
    printf '  - model_name: agent-swarm\n    model: x\n      id: agent-swarm-spark-1\n'
    printf '  - model_name: agent-swarm\n    model: x\n      id: agent-swarm-spark-2\n'
  } >"${root}/litellm/config.yaml"
  {
    printf '  - model_name: agent-swarm\n    model: x\n      id: agent-swarm-spark-1\n'
    printf '  - model_name: agent-swarm\n    model: x\n      id: agent-swarm-spark-2\n'
    printf '  - model_name: agent-swarm\n    model: x\n      id: agent-swarm-spark-3\n'
  } >"${exported}"

  REPO_ROOT_RESOLVED="${root}"
  unset LITELLM_CONFIG
  assert_eq "the unset variable takes the root's own config" \
    "$((2 * want))" "$(fleet_stream_count)"
  LITELLM_CONFIG="${exported}"
  assert_eq "and an exported path still outranks that default" \
    "$((3 * want))" "$(fleet_stream_count)"

  # The empty branch survives the default: with nothing readable under the resolved
  # root the answer is still nothing, so the width phase compares against the line the
  # render wrote and never against a number this run made up.
  unset LITELLM_CONFIG
  REPO_ROOT_RESOLVED="${BATS_TEST_TMPDIR}/no-such-root"
  assert_eq "a root with no config under it derives nothing" "" "$(fleet_stream_count)"
  REPO_ROOT_RESOLVED=""
  assert_eq "and an unresolved root derives nothing either" "" "$(fleet_stream_count)"

  # The read seam holds the default, which is also what bills //litellm:config in
  # scripts/BUILD.bazel: the payload is a path the reader names and opens, not a group
  # a run happened to want. The reader sits in the lib now, so that is where the path
  # has to be written down.
  assert_eq "the default is named inside fleet_stream_count itself" "1" \
    "$(sed -n '/^fleet_stream_count() {/,/^}/p' "${RECIPE_LIB}" |
      grep -c 'LITELLM_CONFIG:-\${REPO_ROOT_RESOLVED}/litellm/config\.yaml}')"
}

@test "subagent-check: a run with no LITELLM_CONFIG still prices the width on the fleet" {
  # The end-to-end half of the same branch, which used to answer empty: the profile
  # writes no `# fleet-width:` line, so the ceiling has to come from the fleet's own
  # facts, and with the variable never set that now means the resolved root's own
  # proxy config. Two deployments at the pinned recipe's three streams each is 6, so
  # a render of 20 is above the fleet and the verdict has to say where it got 6.
  local root="${BATS_TEST_TMPDIR}/e2e-root"
  local cfg="${BATS_TEST_TMPDIR}/derived-default.toml"
  local recipe="${BATS_TEST_TMPDIR}/e2e-recipe.sh"
  load_cli_functions recipe_parallel
  printf '%s\n' 'keys="PARALLEL=3 CONTEXT=262144 KV_DTYPE=int8 \' 'PORT=8888"' >"${recipe}"
  export SPARK_RECIPE="${recipe}"
  assert_eq "the pinned recipe states three streams a box" "3" "$(recipe_parallel)"
  mkdir -p "${root}/litellm"
  printf 'docker-compose marker\n' >"${root}/docker-compose.yml"
  {
    printf '  - model_name: agent-swarm\n    model: x\n      id: agent-swarm-spark-1\n'
    printf '  - model_name: agent-swarm\n    model: x\n      id: agent-swarm-spark-2\n'
  } >"${root}/litellm/config.yaml"
  write_profile "${cfg}" 20 - agent-swarm 1 2

  run_check_in "${root}" "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the unset variable still derived the count off the root" \
    'warning: max_concurrent = 20 is above the fleet width 6' "${output}"
  assert_match "and the verdict names the fleet's own facts as its source" \
    'the fleet.s streams: swarm deployments x PARALLEL' "${output}"
  assert_not_match "the profile is not sent to a restart over a line it never wrote" \
    "no '# fleet-width:' line" "${output}"

  # Same run, nothing under that root: a default that cannot be read derives nothing,
  # so the width falls back to the render's own line and says the profile never wrote
  # one - it does not fall back to a remembered width.
  rm -f "${root}/litellm/config.yaml"
  run_check_in "${root}" "${cfg}"
  [ "${status}" -eq 0 ]
  assert_not_match "no config under the root derives no count" \
    'is above the fleet width' "${output}"
  assert_match "and the verdict still says where it looked" \
    "no '# fleet-width:' line above max_concurrent" "${output}"
}

@test "subagent-check: session_width picks the smaller cap and names its key" {
  local pair
  load_cli_functions session_width
  pair="$(session_width 15 4)"
  assert_eq "both caps, the smaller drives" "4	sampling_limit" "${pair}"
  pair="$(session_width 4 15)"
  assert_eq "and it does not matter which key is the smaller" "4	max_concurrent" "${pair}"
  pair="$(session_width 15 15)"
  assert_eq "equal caps answer with max_concurrent, the render's own key" "15	max_concurrent" "${pair}"
  pair="$(session_width '' 8)"
  assert_eq "one cap alone is that cap, whatever its key" "8	sampling_limit" "${pair}"
  pair="$(session_width 8 '')"
  assert_eq "including when it is max_concurrent" "8	max_concurrent" "${pair}"
  pair="$(session_width '' '')"
  assert_eq "no cap at all is no answer, not a zero" "" "${pair}"
  pair="$(session_width 999999999999999999999 4)"
  assert_eq "a run too long for arithmetic still loses to the small one" "4	sampling_limit" "${pair}"
}

@test "subagent-check: profile_raw_value keeps a bad line apart from no line" {
  local cfg="${BATS_TEST_TMPDIR}/raw.toml"
  load_cli_functions profile_table profile_raw_value

  write_raw_profile "${cfg}" '[subagents]
enabled = true
max_concurrent = "4"
sampling_limit = -3
limit_behavior = "queue"
'
  CONFIG="${cfg}"
  assert_eq "the quoted value survives to be quoted back" '"4"' "$(profile_raw_value max_concurrent)"
  assert_eq "so does the sign" '-3' "$(profile_raw_value sampling_limit)"

  write_raw_profile "${cfg}" '[subagents]
max_concurrent = 4 # the operator narrowed it by hand
'
  CONFIG="${cfg}"
  assert_eq "a trailing comment is not part of the value" "4" "$(profile_raw_value max_concurrent)"

  write_raw_profile "${cfg}" '[subagents]
enabled = true
'
  CONFIG="${cfg}"
  assert_eq "a key that is not there answers with nothing, which is a different finding" \
    "" "$(profile_raw_value max_concurrent)"
  assert_eq "and a key outside the table is not this session's cap" "" "$(profile_raw_value max_concurrent)"
}

@test "subagent-check: an unset HOME is a usage error that opens no file" {
  # The default path used to be ${HOME:-/home/coder}, so a shell with no HOME judged
  # whoever's profile that path held - the developer's own, in a workspace - and
  # printed a confident verdict about a file the session does not own.
  local cfg="${BATS_TEST_TMPDIR}/.grok/config.toml"
  mkdir -p "${BATS_TEST_TMPDIR}/.grok"
  write_profile "${cfg}" 15 15 agent-swarm 1 2

  run env -u HOME bash "${SCRIPT}"
  assert_eq "an unset HOME is the usage code, not a verdict" "2" "${status}"
  assert_match "the complaint names HOME" 'error: HOME is unset' "${output}"
  assert_match "and names the flag that answers it" -- '--config' "${output}"
  assert_not_match "no profile was read, so no phase ran" '== subagent slots ==' "${output}"
  assert_not_match "and the run did not claim a width for whoever lives there" \
    'max_concurrent = 15' "${output}"

  # --config names the file outright, so it needs no HOME at all - and the ordinary
  # path, with HOME set, keeps honouring that profile.
  run env -u HOME bash "${SCRIPT}" --config "${cfg}"
  assert_eq "an explicit path still answers" "0" "${status}"
  assert_match "the named profile is the one judged" \
    "ok: max_concurrent = 15, the fleet's own width" "${output}"
  run bash "${SCRIPT}"
  assert_eq "and the default path under a set HOME still resolves" "0" "${status}"
  assert_match "to the fixture under it" \
    "ok: max_concurrent = 15, the fleet's own width" "${output}"
}

@test "subagent-check: writers on a pinned alias warn, with the fan-out remedy" {
  # The width sits inside one box's streams, which is the reachable state: the
  # pinned lane is then a choice the report only has to name, not a width no
  # fan-out can ever fill. The unreachable pair is the failure below.
  local cfg="${BATS_TEST_TMPDIR}/pinned.toml"
  write_profile "${cfg}" 5 5 agent 1 2

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the warning names the lane and the width that actually binds" \
    'warning: writers ride agent \(session-pinned: one box.s PARALLEL 8 is the useful width\)' \
    "${output}"
  assert_match "the note names the --var that lifts the pin" \
    'note: --var grok_subagents_lane=agent-swarm puts a fan-out on every box' "${output}"
  assert_match "it is a warning, so the run still exits clean" '2 ok, 1 warnings, 0 failed' "${output}"
}

@test "subagent-check: --parallel is the number a pinned lane is measured against" {
  # The width equals the flag's figure, so this stays the verdict that prints the
  # number: the pair that cannot be reached is the failure the drift tests judge.
  local cfg="${BATS_TEST_TMPDIR}/pinned.toml"
  write_profile "${cfg}" 4 4 agent 1 2

  run_check "${cfg}" --parallel 4
  [ "${status}" -eq 0 ]
  assert_match "the recipe default is replaced" \
    'writers ride agent \(session-pinned: one box.s PARALLEL 4 is the useful width\)' "${output}"
  assert_not_match "and the default 8 does not also print" 'PARALLEL 8' "${output}"

  # An unpinned lane is measured against the fleet, so PARALLEL is not in its text
  # at all: the box count is what bounds that fan-out, not one box's streams.
  write_profile "${BATS_TEST_TMPDIR}/swarm.toml" 15 15 agent-swarm 1 2
  run_check "${BATS_TEST_TMPDIR}/swarm.toml" --parallel 4
  [ "${status}" -eq 0 ]
  assert_not_match "the unpinned verdict carries no PARALLEL" 'PARALLEL' "${output}"
}

@test "subagent-check: every pin-lifted alias is an ok that names itself" {
  local cfg lane
  for lane in agent-swarm agent-explore agent-review agent-swarm-fast agent-swarm-high agent-swarm-low; do
    cfg="${BATS_TEST_TMPDIR}/lane-${lane}.toml"
    write_profile "${cfg}" 15 15 "${lane}" 1 2

    run_check "${cfg}"
    [ "${status}" -eq 0 ]
    assert_match "${lane} is judged unpinned" \
      "ok: writers ride ${lane} \(unpinned: least-busy spreads over every box\)" "${output}"
    assert_match "${lane} costs no warning" '3 ok, 0 warnings, 0 failed' "${output}"
    assert_not_match "no remedy printed for an unpinned lane" 'grok_subagents_lane=' "${output}"
  done
}

@test "subagent-check: no models block leaves the writers on the parent's model" {
  local cfg="${BATS_TEST_TMPDIR}/no-models.toml"
  write_profile "${cfg}" 15 15 - 1 2

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the missing pin is the same warning shape" \
    "warning: writers ride the parent's model \(session-pinned: one box.s PARALLEL 8 is the useful width\)" \
    "${output}"
  assert_match "with the same remedy" 'grok_subagents_lane=agent-swarm' "${output}"
}

@test "subagent-check: only general-purpose in [subagents.models] is the writers' lane" {
  # The decoy is the line the reader must ignore: a general-purpose outside the
  # models table pins nothing, and reading it would report an unpinned fan-out for
  # a session whose writers inherit the parent's model.
  local cfg="${BATS_TEST_TMPDIR}/decoy.toml"
  write_profile "${cfg}" 15 15 - 1 2
  {
    printf '\n[model."agent-swarm"]\n'
    printf 'general-purpose = "agent-swarm"\n'
  } >>"${cfg}"

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the decoy does not read as a pin" "writers ride the parent's model" "${output}"
  assert_not_match "no unpinned ok from another table" 'writers ride agent-swarm \(unpinned' "${output}"
}

# -- the writer roles, each on its own lane ---------------------------------------

@test "subagent-check: general-purpose on the swarm lane does not excuse a writer role on a pinned alias" {
  # The state the one-key read missed: the default type spreads while the named
  # writer types queue behind one box, and the report called it healthy.
  local cfg="${BATS_TEST_TMPDIR}/half-spread.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  pin_role "${cfg}" implementer agent

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the split names both aliases and the roles on each" \
    'warning: writers split across lanes: agent-swarm \(general-purpose documenter tester\), agent \(implementer\)' \
    "${output}"
  assert_match "and says whose width one box caps" \
    'implementer ride a pinned alias or no key at all, so one box.s PARALLEL 8 is their width' \
    "${output}"
  assert_not_match "a half-spread render is never an ok" 'ok: writers ride agent-swarm' "${output}"
  assert_match "one warning, the other two phases still judged" '2 ok, 1 warnings, 0 failed' "${output}"
  assert_match "with the same remedy" 'grok_subagents_lane=agent-swarm' "${output}"
}

@test "subagent-check: a writer role with no key rides the parent's model, beside roles that spread" {
  local cfg="${BATS_TEST_TMPDIR}/one-unkeyed.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  pin_role "${cfg}" documenter -

  run_check "${cfg}"
  # The split is a warning and the missing key is a failure, so the run exits 1
  # while both lines still print: the grouping verdict is unchanged by the pin.
  [ "${status}" -eq 1 ]
  assert_match "the role with no key is grouped as none" \
    'warning: writers split across lanes: agent-swarm \(general-purpose implementer tester\), none \(documenter\)' \
    "${output}"
  assert_match "and counted among the pinned, which is where an unkeyed writer sits" \
    'documenter ride a pinned alias or no key at all' "${output}"
  assert_not_match "no ok for a writer set that is not fully spread" 'ok: writers ride agent-swarm' "${output}"
}

@test "subagent-check: every writer role on one pinned alias names the roles and the alias" {
  # Reachable width on purpose (one box's PARALLEL 8): this test is about which
  # roles and which alias the verdict names, not about whether the width fits.
  local cfg="${BATS_TEST_TMPDIR}/all-pinned.toml"
  write_profile "${cfg}" 5 5 agent 1 2

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the pinned verdict keeps its substance" \
    'warning: writers ride agent \(session-pinned: one box.s PARALLEL 8 is the useful width\)' \
    "${output}"
  assert_match "and names every writer role sitting on it" \
    'note: every writer role rides it: general-purpose implementer documenter tester' \
    "${output}"
  assert_match "one warning" '1 warnings' "${output}"
}

# A writer set whose every key names a session-pinned alias is the state the render
# cannot leave behind: grok_subagents_lane defaults to agent-swarm in both coder.tf
# twins (templates/workspace/coder.tf, variable "grok_subagents_lane"), so under the
# render it is drift rather than an operator's rollback. The width decides the
# severity: a declared width past the one box that session id resolves to can never be
# filled, and the per-box figure it is priced against is the CLI's own PARALLEL, never
# a literal written down here.
@test "subagent-check: a stack-managed profile whose pinned writers cannot fill their width fails" {
  local cfg="${BATS_TEST_TMPDIR}/drift.toml"
  write_profile "${cfg}" 15 15 agent 1 2

  run_check "${cfg}"
  assert_eq "the pair the report used to call a warning is a failure" "1" "${status}"
  assert_match "it keeps the pinned clause and names the width that cannot be reached" \
    'error: writers ride agent \(session-pinned: one box.s PARALLEL 8 is the useful width\) - max_concurrent = 15 cannot be reached' \
    "${output}"
  assert_match "it names the --var that lifts the pin" \
    '--var grok_subagents_lane=agent-swarm puts a fan-out on every box' "${output}"
  assert_match "and says that alias is the render's own default" \
    'agent-swarm is what the render writes by default' "${output}"
  assert_match "the width phase still judges its own pair, and the lanes phase counts once" \
    '2 ok, 0 warnings, 1 failed' "${output}"
}

@test "subagent-check: the pinned writer failure prints the remedy beside it" {
  # A parent that reads only the verdict under-fans the fleet: the line names the
  # width no box can fill and stops there, which is how two workers were lost to
  # exactly this state. The order now rides the note beside the verdict, so the
  # verdict stays byte for byte what the suites and docs/troubleshooting.md quote,
  # and the note carries what to do instead of a second finding to count.
  local cfg="${BATS_TEST_TMPDIR}/drift-remedy.toml" hits=""
  write_profile "${cfg}" 15 15 agent 1 2

  run_check "${cfg}"
  assert_eq "it is still the one failure" "1" "${status}"
  assert_match "the verdict line itself is byte-stable" \
    'error: writers ride agent \(session-pinned: one box.s PARALLEL 8 is the useful width\) - max_concurrent = 15 cannot be reached: every writer key names a session-pinned alias, so the writer set queues behind the one box that session id resolves to; --var grok_subagents_lane=agent-swarm puts a fan-out on every box, and agent-swarm is what the render writes by default' \
    "${output}"
  assert_match "the remedy rides the note, so it is commentary and moves no count" \
    '^note: --var grok_subagents_lane=agent-swarm puts a fan-out on every box -- ' "${output}"
  assert_match "it names the alias and the two coder.tf twins that already default to it" \
    'agent-swarm is what templates/workspace/coder.tf and its templates/devcontainer/coder.tf twin already default that --var to' \
    "${output}"
  assert_match "it gives the push that carries that --var" \
    'coder templates push <template> --directory templates/workspace --yes --var grok_subagents_lane=agent-swarm' \
    "${output}"
  assert_match "the push that re-lands the coder.tf default, and the rebuild that makes it take" \
    'bazelisk run //scripts:push-template, which passes no lane of its own and so re-pushes that coder.tf default; then build the workspace on that template version and restart it' \
    "${output}"
  hits="$(printf '%s\n' "${output}" | grep -c 'is what templates/workspace/coder.tf and its' || true)"
  assert_eq "one remedy line for the one pinned verdict" "1" "${hits}"
}

@test "subagent-check: lane_pin_remedy names the pair it is handed and no figure" {
  # The remedy is one body for all three families, so it is called here directly:
  # a sentence that only ever named the writers' --var would satisfy every end-to-end
  # run above and still send a mapper operator to the wrong knob. And a width, a box
  # count, or a stream count written into it is the remembered number this CLI's own
  # arithmetic scan refuses, so the sentence may hold no digit at all.
  local sentence
  load_cli_functions lane_pin_remedy

  sentence="$(lane_pin_remedy grok_review_lane agent-review "skeptic wave")"
  assert_match "it opens with the pair it was handed" \
    '^--var grok_review_lane=agent-review puts a skeptic wave on every box -- ' "${sentence}"
  assert_match "it names both twins that declare that --var" \
    'templates/workspace/coder.tf and its templates/devcontainer/coder.tf twin' "${sentence}"
  assert_match "and the stack-host route to the render's own default" \
    '//scripts:push-template' "${sentence}"
  assert_not_match "it states no per-box or per-fleet figure of its own" '[0-9]' "${sentence}"

  sentence="$(lane_pin_remedy grok_explore_lane agent-explore "mapper wave")"
  assert_match "the same body answers for another family's pair" \
    '^--var grok_explore_lane=agent-explore puts a mapper wave on every box -- ' "${sentence}"
  assert_not_match "and keeps a family it was not handed out of the sentence" \
    'grok_subagents_lane|grok_review_lane' "${sentence}"
}

@test "subagent-check: the pinned mapper failure prints the same remedy for its own --var" {
  # The family verdict is the one a session reads when its mappers queue, so the
  # remedy has to name that family's knob rather than the writers'.
  local cfg="${BATS_TEST_TMPDIR}/mapper-remedy.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  pin_role "${cfg}" explore agent
  pin_role "${cfg}" explorer agent

  run_check "${cfg}"
  assert_eq "the family still fails on its own width" "1" "${status}"
  assert_match "its note names that alias and the twins that default to it" \
    'agent-explore is what templates/workspace/coder.tf and its templates/devcontainer/coder.tf twin already default that --var to' \
    "${output}"
  assert_match "and the push carries that --var, not the writers'" \
    '--var grok_explore_lane=agent-explore, or bazelisk run //scripts:push-template' \
    "${output}"
  assert_match "the writers stay clean while the family counts once" \
    '3 ok, 0 warnings, 1 failed' "${output}"
}

@test "subagent-check: the same drift is a warning only in a profile the stack does not own" {
  # No marker means no render owns the file, so a pinned writer set is a choice this
  # CLI may name and not a drift it may fail. The one failure in the summary is the
  # profile phase's own ownership finding, not the lanes verdict.
  local cfg="${BATS_TEST_TMPDIR}/drift-foreign.toml"
  write_profile "${cfg}" 15 15 agent 0 2

  run_check "${cfg}"
  assert_match "the lanes verdict stays the warning" \
    'warning: writers ride agent \(session-pinned: one box.s PARALLEL 8 is the useful width\)' \
    "${output}"
  assert_not_match "and says nothing about a width no render wrote" 'cannot be reached' "${output}"
  assert_match "one warning from the lanes, the marker's own failure beside it" \
    '1 warnings, 1 failed' "${output}"
}

@test "subagent-check: a pin-lifted writer set is no finding whatever the declared width" {
  local cfg="${BATS_TEST_TMPDIR}/spread-wide.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2

  run_check "${cfg}"
  assert_eq "the fleet's width on the least-busy lane is clean" "0" "${status}"
  assert_match "the writers are an ok" 'ok: writers ride agent-swarm \(unpinned' "${output}"
  assert_not_match "no width finding for a fan-out every box can place" 'cannot be reached' "${output}"
  assert_match "and nothing is counted against it" '3 ok, 0 warnings, 0 failed' "${output}"
}

@test "subagent-check: one writer role still pin-lifted keeps the split a warning" {
  # Every writer key pinned is what promotes the verdict. With one role left on the
  # swarm lane this is the half-spread render, which the split warning already owns.
  local cfg="${BATS_TEST_TMPDIR}/mostly-pinned.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  pin_role "${cfg}" implementer agent
  pin_role "${cfg}" documenter agent-medium
  pin_role "${cfg}" tester agent-medium

  run_check "${cfg}"
  assert_eq "a mixed writer set is still only a warning" "0" "${status}"
  assert_match "and it is still reported, naming every alias and the roles on each" \
    'warning: writers split across lanes: agent-swarm \(general-purpose\), agent \(implementer\), agent-medium \(documenter tester\)' \
    "${output}"
  assert_not_match "the width finding is not the mixed set's" 'cannot be reached' "${output}"
}

@test "subagent-check: every writer key pinned over two pinned aliases cannot reach its width either" {
  # The pin is per conversation, so agent and agent-medium are one box each: a writer
  # set split between two pinned aliases is no wider than either of them.
  local cfg="${BATS_TEST_TMPDIR}/two-pinned.toml"
  write_profile "${cfg}" 15 15 agent 1 2
  pin_role "${cfg}" tester agent-medium

  run_check "${cfg}"
  assert_eq "the split path reaches the same failure" "1" "${status}"
  assert_match "the split clause carries the width that cannot be reached" \
    'error: writers split across lanes:.*is their width - max_concurrent = 15 cannot be reached' \
    "${output}"
  assert_match "and it names the render's own default too" \
    'agent-swarm is what the render writes by default' "${output}"
}

@test "subagent-check: the ceiling that failure is priced on is the run's own figure" {
  # Both numbers come from elsewhere: the recipe or --parallel owns the per-box
  # figure, the profile owns the width. A box wide enough for the declared width puts
  # the verdict back to the warning, which is what proves the comparison is a
  # comparison and not a remembered number.
  local cfg="${BATS_TEST_TMPDIR}/drift.toml"
  write_profile "${cfg}" 15 15 agent 1 2

  run_check "${cfg}" --parallel 3
  assert_eq "a box serving three streams cannot fill fifteen slots" "1" "${status}"
  assert_match "the failure prints the figure this run was given" \
    'error: writers ride agent \(session-pinned: one box.s PARALLEL 3 is the useful width\) - max_concurrent = 15 cannot be reached' \
    "${output}"

  run_check "${cfg}" --parallel 15
  assert_eq "a box serving all fifteen streams reaches the width" "0" "${status}"
  assert_match "so the verdict is the pinned warning again" \
    'warning: writers ride agent \(session-pinned: one box.s PARALLEL 15 is the useful width\)' \
    "${output}"
  assert_not_match "and nothing calls the width unreachable" 'cannot be reached' "${output}"
}

@test "subagent-check: --json carries the ceiling a pinned writer set is priced against" {
  local cfg="${BATS_TEST_TMPDIR}/drift.toml" spread json pair

  write_profile "${cfg}" 15 15 agent 1 2
  json="$(check_stdout_only "${cfg}" --json)" || true
  printf '%s\n' "${json}" | python3 -m json.tool >/dev/null
  pair="$(printf '%s\n' "${json}" | python3 -c '
import json, sys
d = json.load(sys.stdin)
print("%s|%s|%s|%s|%d" % (
    d["marker"], d["pinned"], d["pinned_ceiling"], d["verdict"], d["failed"]))')"
  assert_eq "stack-managed, pinned, the per-box figure, the error verdict, one failure" \
    "True|True|8|error|1" "${pair}"

  # A writer set that spreads is bounded by no single box, so the field is the same
  # never-measured null every other unread field answers with.
  spread="${BATS_TEST_TMPDIR}/spread.toml"
  write_profile "${spread}" 15 15 agent-swarm 1 2
  json="$(check_stdout_only "${spread}" --json)"
  pair="$(printf '%s\n' "${json}" | python3 -c '
import json, sys
d = json.load(sys.stdin)
print("%s|%s|%s|%d" % (d["pinned"], d["pinned_ceiling"], d["verdict"], d["failed"]))')"
  assert_eq "not pinned, no ceiling, clean, nothing failed" \
    "False|None|ok|0" "${pair}"
}

@test "subagent-check: writer roles spread over two pin-lifted aliases still spread" {
  local cfg="${BATS_TEST_TMPDIR}/two-unpinned.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  pin_role "${cfg}" tester agent-explore

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "both aliases and their roles are named, and nothing queues" \
    'ok: writers split across 2 pin-lifted aliases: agent-swarm \(general-purpose implementer documenter\), agent-explore \(tester\)' \
    "${output}"
  assert_match "no warning for a fan-out every writer rides unpinned" '3 ok, 0 warnings, 0 failed' "${output}"
  assert_not_match "no remedy for a spread fan-out" 'grok_subagents_lane=' "${output}"
  assert_not_match "a spread verdict is not measured against one box" 'PARALLEL' "${output}"
}

@test "subagent-check: --json carries every writer role's alias beside the default lane" {
  local cfg="${BATS_TEST_TMPDIR}/half-spread.toml" json roles lane_pinned
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  pin_role "${cfg}" implementer agent
  pin_role "${cfg}" tester -

  # The dropped key is a failure, so the run exits 1; the object still prints and
  # this test is about the mapping it carries, so its status is not the claim.
  json="$(check_stdout_only "${cfg}" --json)" || true
  printf '%s\n' "${json}" | python3 -m json.tool >/dev/null
  roles="$(printf '%s\n' "${json}" | python3 -c '
import json, sys
print(json.load(sys.stdin)["writers_roles"])')"
  assert_eq "one role=alias per writer role, in the order the CLI names them" \
    "general-purpose=agent-swarm,implementer=agent,documenter=agent-swarm,tester=none" \
    "${roles}"
  lane_pinned="$(printf '%s\n' "${json}" | python3 -c '
import json, sys
d = json.load(sys.stdin)
print("%s|%s" % (d["writers_lane"], d["pinned"]))')"
  assert_eq "writers_lane stays general-purpose's own alias, and a pinned role pins the verdict" \
    "agent-swarm|True" "${lane_pinned}"
}

@test "subagent-check: writers_lane stays general-purpose even when the other roles move" {
  local cfg="${BATS_TEST_TMPDIR}/default-moves.toml" json
  write_profile "${cfg}" 15 15 agent 1 2
  pin_role "${cfg}" general-purpose agent-swarm

  json="$(check_stdout_only "${cfg}" --json)"
  assert_match "the default type alone answers writers_lane" '"writers_lane":"agent-swarm"' "${json}"
  assert_match "and the split it leaves behind is still the mapping" \
    '"writers_roles":"general-purpose=agent-swarm,implementer=agent,documenter=agent,tester=agent"' \
    "${json}"
}

# -- the mappers and the skeptics ride that same rule -----------------------------
#
# The two families the block routes at grok_explore_lane and grok_review_lane used to
# be consulted for presence and nothing more, so a wave of skeptics whose every key
# named the parent's own alias finished clean while each of its spawns queued behind
# one box's streams. check_family_lanes judges them through the writers' own body
# (pinned_family_finding), so the severity is the rule the section above pins: a family
# with every key present and every alias session-pinned fails a profile the render still
# owns once the declared width passes that one box's PARALLEL, and stays the warning it
# was in a file no marker claims, at a width one box can fill, or with a key of the
# family missing. The planners are the one family no alias verdict touches, because
# var.grok_plan_lane pins them to the parent's alias on purpose.

@test "subagent-check: a stack-managed profile whose pinned mappers cannot fill their width fails" {
  local cfg="${BATS_TEST_TMPDIR}/mapper-drift.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  pin_role "${cfg}" explore agent
  pin_role "${cfg}" explorer agent

  run_check "${cfg}"
  assert_eq "the family verdict this report used to omit is a failure" "1" "${status}"
  assert_match "it names the family, its alias, and the roles riding it" \
    'error: mappers ride agent \(explore explorer\) - explore explorer ride a session-pinned alias, so one box.s PARALLEL 8 is their width' \
    "${output}"
  assert_match "it keeps the writers' clause and names the width that cannot be reached" \
    '- max_concurrent = 15 cannot be reached: every mapper key names a session-pinned alias' \
    "${output}"
  assert_match "it names that family's own --var, not the writers'" \
    '--var grok_explore_lane=agent-explore puts a fan-out on every box' "${output}"
  assert_match "and says that alias is the render's own default for mappers" \
    'agent-explore is what the render writes by default' "${output}"
  assert_match "and the writers' own ok is untouched while the family counts once" \
    '3 ok, 0 warnings, 1 failed' "${output}"
}

@test "subagent-check: a stack-managed profile whose pinned skeptics cannot fill their width fails" {
  # The review wave the rulebook sends at every multi-file change is the one a pinned
  # skeptic family quietly serialises, so it answers on the writers' terms too.
  local cfg="${BATS_TEST_TMPDIR}/skeptic-drift.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  pin_role "${cfg}" reviewer agent
  pin_role "${cfg}" security-auditor agent

  run_check "${cfg}"
  assert_eq "the skeptic family reaches the same failure" "1" "${status}"
  assert_match "its clause names the skeptics and their --var" \
    'error: skeptics ride agent \(reviewer security-auditor\).*--var grok_review_lane=agent-review puts a fan-out on every box, and agent-review is what the render writes by default' \
    "${output}"
  assert_match "and it calls one key of that family a skeptic, not a mapper" \
    'every skeptic key names a session-pinned alias, so the skeptic set queues behind' "${output}"
  assert_match "one failure, with the writers and the width still oks" \
    '3 ok, 0 warnings, 1 failed' "${output}"
}

@test "subagent-check: both families riding pin-lifted aliases is no finding and moves no count" {
  # The shipped render is what write_profile writes here: the writers on the swarm lane,
  # the mappers on agent-explore, the skeptics on agent-review. Printing an ok per family
  # would move every clean workspace's counts for no finding, so a spread family says
  # nothing at all - and this is the fixture the live workspace's own run is judged by.
  local cfg="${BATS_TEST_TMPDIR}/all-spread.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2

  run_check "${cfg}"
  assert_eq "the shipped profile is still clean" "0" "${status}"
  assert_not_match "the mappers are no finding" 'mappers ride' "${output}"
  assert_not_match "nor are the skeptics" 'skeptics ride' "${output}"
  assert_not_match "and no family remedy note is printed either" 'puts a (mapper|skeptic) wave on every box' "${output}"
  assert_match "the counts a clean workspace reports, unmoved" '3 ok, 0 warnings, 0 failed' "${output}"
}

@test "subagent-check: the planners stay pinned on purpose and earn no verdict" {
  # plan and architect ride agent in the shipped render, so a pinned planner is the
  # state var.grok_plan_lane writes rather than a wave queued behind one box.
  local cfg="${BATS_TEST_TMPDIR}/planners-pinned.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  pin_role "${cfg}" reviewer agent
  pin_role "${cfg}" security-auditor agent

  run_check "${cfg}"
  assert_match "the one family that drifted is the one reported" \
    'error: skeptics ride agent \(reviewer security-auditor\)' "${output}"
  assert_not_match "and the pinned planners are never judged" '(planners|plan architect|architect) ride' "${output}"
  assert_not_match "and their --var is never named as a lever" 'grok_plan_lane' "${output}"
}

@test "subagent-check: a pinned family is a warning only in a profile no marker claims" {
  local cfg="${BATS_TEST_TMPDIR}/mapper-drift-foreign.toml"
  write_profile "${cfg}" 15 15 agent-swarm 0 2
  pin_role "${cfg}" explore agent
  pin_role "${cfg}" explorer agent

  run_check "${cfg}"
  assert_match "the same sentence, printed as the warning an operator's own file gets" \
    'warning: mappers ride agent \(explore explorer\)' "${output}"
  assert_not_match "and never the failure a rendered profile gets" \
    'error: mappers ride agent' "${output}"
  assert_not_match "it says nothing about a width no render wrote" 'cannot be reached' "${output}"
  assert_match "one warning from the family, the marker's own failure beside it" \
    '2 ok, 1 warnings, 1 failed' "${output}"
}

@test "subagent-check: a pinned family inside one box's streams is the comparison's warning" {
  # The severity has to be a comparison and not a remembered number: the same pinned
  # family at a width that box can fill, and at a wider box, both stay warnings.
  local cfg="${BATS_TEST_TMPDIR}/mapper-narrow.toml"
  write_profile "${cfg}" 3 3 agent-swarm 1 2
  pin_role "${cfg}" explore agent
  pin_role "${cfg}" explorer agent

  run_check "${cfg}"
  assert_eq "three slots on a box serving eight is reachable" "0" "${status}"
  assert_match "and the family is the warning it was" \
    'warning: mappers ride agent \(explore explorer\)' "${output}"
  assert_not_match "nothing calls that width unreachable" 'cannot be reached' "${output}"

  run_check "${cfg}" --parallel 2
  assert_eq "a box serving two streams cannot fill three slots" "1" "${status}"
  assert_match "and the failure prints the figure this run was given" \
    'one box.s PARALLEL 2 is their width - max_concurrent = 3 cannot be reached' "${output}"
}

@test "subagent-check: one mapper key left unkeyed keeps that family a warning" {
  # Every key of the family present and pinned is what promotes the verdict. With one
  # mapper left off the block the wave is half-inherited, which is check_pins' finding
  # to call and the warning's to price - the same ceiling either way, not a failure.
  local cfg="${BATS_TEST_TMPDIR}/mapper-half.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  pin_role "${cfg}" explore agent
  pin_role "${cfg}" explorer -

  run_check "${cfg}"
  assert_eq "a family with a gap is still only a warning" "0" "${status}"
  assert_match "and it is still reported, naming the key that is there" \
    'warning: mappers ride agent \(explore\)' "${output}"
  assert_not_match "the width finding is not the half-keyed family's" 'cannot be reached' "${output}"
  assert_match "the gap itself stays check_pins' own warning" \
    'warning: \[subagents.models\] never pins explorer - an unkeyed type rides the parent.s own model' "${output}"
}

@test "subagent-check: check_family_lanes judges each family on its own keys" {
  # The unit run drives both phases the way main does, because the rule this pins is
  # that one family cannot answer for the other: a fixture that pins only the skeptics
  # must print one skeptic line and no mapper line, and a fixture that pins both must
  # print both. The writers' verdict is not this function's to make or to silence.
  local out="${BATS_TEST_TMPDIR}/family-lanes.out"
  load_cli_functions profile_table profile_has_table phase ok warn note fail_item \
    profile_role_lane profile_writers_lane family_lane_groups writers_lane_groups \
    is_unpinned_lane profile_carries_marker profile_line profile_int profile_raw_value \
    profile_fleet_width session_width over_fleet_finding profile_fleet_width_line \
    unusable_cap_finding subagents_enabled_state subagents_fanout_off \
    subagents_off_finding report_by_severity \
    check_width pinned_writer_finding pinned_family_finding family_lane_finding derive_fleet_width fleet_width_is_derivable profile_fleet_width_comment_state \
    lane_pin_remedy check_family_lanes

  CONFIG="${BATS_TEST_TMPDIR}/skeptic-only.toml"
  write_profile "${CONFIG}" 15 15 agent-swarm 1 2
  pin_role "${CONFIG}" reviewer agent
  pin_role "${CONFIG}" security-auditor agent
  check_width >/dev/null 2>&1
  SUMMARY_OK=0 SUMMARY_WARN=0 SUMMARY_FAIL=0
  check_family_lanes >"${out}" 2>&1
  assert_contains_file "the family that drifted is the one it reports" "${out}" \
    'error: skeptics ride agent \(reviewer security-auditor\)'
  assert_not_match "and the spread family says nothing" 'mappers ride' "$(cat "${out}")"
  assert_eq "one finding, counted once" "1" "${SUMMARY_FAIL}"
  assert_eq "and no warning beside it" "0" "${SUMMARY_WARN}"
  assert_contains_file "the note names that family's own --var" "${out}" \
    'note: --var grok_review_lane=agent-review puts a skeptic wave on every box'

  CONFIG="${BATS_TEST_TMPDIR}/both-pinned.toml"
  write_profile "${CONFIG}" 15 15 agent-swarm 1 2
  pin_role "${CONFIG}" explore agent
  pin_role "${CONFIG}" explorer agent
  pin_role "${CONFIG}" reviewer agent
  pin_role "${CONFIG}" security-auditor agent
  check_width >/dev/null 2>&1
  SUMMARY_OK=0 SUMMARY_WARN=0 SUMMARY_FAIL=0
  check_family_lanes >"${out}" 2>&1
  assert_eq "two families pinned are two findings, not one" "2" "${SUMMARY_FAIL}"
  assert_contains_file "the mapper line is there beside the skeptic one" "${out}" \
    'error: mappers ride agent \(explore explorer\)'
  assert_contains_file "and the skeptic line is there too" "${out}" \
    'error: skeptics ride agent \(reviewer security-auditor\)'

  CONFIG="${BATS_TEST_TMPDIR}/family-no-models.toml"
  write_profile "${CONFIG}" 15 15 - 1 2
  check_width >/dev/null 2>&1
  SUMMARY_OK=0 SUMMARY_WARN=0 SUMMARY_FAIL=0
  check_family_lanes >"${out}" 2>&1
  assert_eq "no models block is the one early return, and it prints nothing" "" "$(cat "${out}")"
  assert_eq "nothing counted against it" "0" "${SUMMARY_FAIL}"

  CONFIG="${BATS_TEST_TMPDIR}/family-off.toml"
  write_profile "${CONFIG}" 15 15 agent-swarm 1 2
  pin_role "${CONFIG}" explore agent
  pin_role "${CONFIG}" explorer agent
  pin_role "${CONFIG}" reviewer agent
  pin_role "${CONFIG}" security-auditor agent
  sed -i 's/^enabled = true$/enabled = false/' "${CONFIG}"
  check_width >/dev/null 2>&1
  SUMMARY_OK=0 SUMMARY_WARN=0 SUMMARY_FAIL=0
  check_family_lanes >"${out}" 2>&1
  assert_eq "an off fan-out prices no family, since nothing spawns to queue" "" "$(cat "${out}")"
  assert_eq "and nothing is counted" "0" "${SUMMARY_FAIL}"
}

@test "subagent-check: family_lane_finding asks about the family it is handed" {
  # The arguments are the whole contract of this body: the roles decide which keys it
  # reads, and the last two decide the remedy it names. Handing it the mappers while
  # only the skeptics drifted has to be silence, and the writer family has to be no
  # part of its vocabulary.
  local out="${BATS_TEST_TMPDIR}/one-family.out"
  load_cli_functions profile_table profile_has_table phase ok warn note fail_item \
    profile_role_lane family_lane_groups is_unpinned_lane profile_carries_marker \
    profile_line profile_int profile_raw_value report_by_severity session_width \
    pinned_family_finding family_lane_finding lane_pin_remedy

  CONFIG="${BATS_TEST_TMPDIR}/skeptic-only.toml"
  write_profile "${CONFIG}" 15 15 agent-swarm 1 2
  pin_role "${CONFIG}" reviewer agent
  pin_role "${CONFIG}" security-auditor agent
  MAX_CONCURRENT=15
  SAMPLING_LIMIT=""
  family_lane_finding mappers mapper "${MAPPER_ROLES}" grok_explore_lane agent-explore \
    >"${out}" 2>&1
  assert_eq "the writers and the skeptics are no part of a mapper verdict" "" "$(cat "${out}")"
  assert_eq "nothing counted" "0" "${SUMMARY_FAIL}"

  family_lane_finding skeptics skeptic "${SKEPTIC_ROLES}" grok_review_lane agent-review \
    >"${out}" 2>&1
  assert_contains_file "the same fixture earns the skeptic verdict" "${out}" \
    'error: skeptics ride agent \(reviewer security-auditor\)'
  assert_contains_file "naming the --var that owns that family" "${out}" \
    '--var grok_review_lane=agent-review'
  assert_eq "one finding" "1" "${SUMMARY_FAIL}"

  SUMMARY_OK=0 SUMMARY_WARN=0 SUMMARY_FAIL=0
  CONFIG="${BATS_TEST_TMPDIR}/all-spread.toml"
  write_profile "${CONFIG}" 15 15 agent-swarm 1 2
  family_lane_finding skeptics skeptic "${SKEPTIC_ROLES}" grok_review_lane agent-review \
    >"${out}" 2>&1
  assert_eq "a family on pin-lifted aliases prints no ok and no warning" "" "$(cat "${out}")"
  assert_eq "and nothing is counted against the shipped render" "0" "${SUMMARY_FAIL}"
}

# -- every routed type carries a key ----------------------------------------------
#
# Both twins render ten keys into [subagents.models]
# (templates/workspace/grok-config.toml.tftpl:697-706), one per subagent type the
# stack routes, four --vars between them. A type the block never names is not
# routed at all: it rides the parent's own session-pinned model, so one box's
# PARALLEL is its width, and the lanes phase above cannot see it because a key that
# is absent never reaches the group listing. Severity follows what the gap costs -
# the writers are the fan-out and the skeptics are the review that checks it, so
# either missing is a failure; a mapper or a planner riding the parent on purpose is
# a profile some operators write, so it warns. Each finding names the --var that is
# that family's lever.

@test "subagent-check: a writer key the block omits is a failure naming its --var" {
  # One fixture per writer key: dropping the whole set at once would let one
  # family-level line answer for four keys.
  local cfg role
  for role in ${WRITER_KEYS}; do
    cfg="${BATS_TEST_TMPDIR}/unkeyed-writer-${role}.toml"
    write_profile "${cfg}" 15 15 agent-swarm 1 2
    pin_role "${cfg}" "${role}" -

    run_check "${cfg}"
    assert_eq "${role} with no key fails the run" "1" "${status}"
    assert_match "${role} with no key is an error, not a note" \
      '^error: \[subagents.models\] never pins '"${role}" "${output}"
    # The --var may ride the finding line or the remedy note beside it; either way
    # the report has to name the lever that puts the key back.
    assert_match "and the finding names the --var that sets it" \
      "(^error: .*never pins ${role}.*grok_subagents_lane|--var grok_subagents_lane.*${role})" \
      "${output}"
  done
}

@test "subagent-check: a skeptic key the block omits is a failure naming its --var" {
  # The reviewer that checks a wave is routed by the same block, so a skeptic left
  # unkeyed costs the change its independent pass on one box's streams: a failure
  # on the writers' own terms, with the writers' verdict untouched beside it.
  local cfg role
  for role in ${SKEPTIC_KEYS}; do
    cfg="${BATS_TEST_TMPDIR}/unkeyed-skeptic-${role}.toml"
    write_profile "${cfg}" 15 15 agent-swarm 1 2
    pin_role "${cfg}" "${role}" -

    run_check "${cfg}"
    assert_eq "${role} with no key fails the run" "1" "${status}"
    assert_match "${role} with no key is an error, not a note" \
      '^error: \[subagents.models\] never pins '"${role}" "${output}"
    assert_match "and the finding names the --var that sets it" \
      "--var grok_review_lane.*${role}" "${output}"
    assert_match "the writers' own verdict is still the ok it was" \
      'ok: writers ride agent-swarm \(unpinned' "${output}"
    assert_match "one failure, and nothing else counted" '3 ok, 0 warnings, 1 failed' "${output}"
  done
}

@test "subagent-check: a mapper key the block omits warns, and is no failure" {
  # The mapper families ride a lane of their own and a profile may leave one to the
  # parent on purpose, so the gap is said and not failed - which is the whole
  # difference between this test and the two above, and the reason it is not a note.
  local cfg role
  for role in ${MAPPER_KEYS}; do
    cfg="${BATS_TEST_TMPDIR}/unkeyed-mapper-${role}.toml"
    write_profile "${cfg}" 15 15 agent-swarm 1 2
    pin_role "${cfg}" "${role}" -

    run_check "${cfg}"
    assert_eq "${role} with no key still exits clean" "0" "${status}"
    assert_match "${role} with no key is a warning" \
      '^warning: \[subagents.models\] never pins '"${role}" "${output}"
    assert_not_match "and never the error a writer or a skeptic gap is" \
      '^error: \[subagents.models\] never pins '"${role}" "${output}"
    assert_match "and the finding names the --var that sets it" \
      "--var grok_explore_lane.*${role}" "${output}"
    assert_match "counted as the warning it is, with nothing failed" \
      '3 ok, 1 warnings, 0 failed' "${output}"

    # A counted warning is what --strict promotes, so the severity is the counter's
    # and not just the prefix's. The line keeps its shape there: this CLI promotes
    # the exit code, never the word on the line.
    run_check "${cfg}" --strict
    assert_eq "${role} with no key fails under --strict" "1" "${status}"
    assert_match "still printed as a warning, with the same counts" \
      '^warning: \[subagents.models\] never pins '"${role}" "${output}"
    assert_match "and the same one warning, no failures" '3 ok, 1 warnings, 0 failed' "${output}"
  done
}

@test "subagent-check: a block that pins all ten routed keys prints no pin finding" {
  local cfg key
  # The shipped render: the writers on the swarm lane, the mappers on the explore
  # lane, the planners on the pinned agent (on purpose), the skeptics on the review
  # lane. This is the profile both twins write, so it is the state that has to read
  # clean or every workspace in the fleet reports a fault it does not have.
  cfg="${BATS_TEST_TMPDIR}/all-ten-shipped.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the shipped block is clean" '3 ok, 0 warnings, 0 failed' "${output}"
  assert_not_match "no finding names a routed key" \
    '^(error|warning): .*(general-purpose|implementer|documenter|tester|explore|explorer|plan|architect|reviewer|security-auditor)' \
    "${output}"
  assert_not_match "and no --var remedy prints for a key the block already pins" \
    "--var grok_(subagents|explore|plan|review)_lane" "${output}"

  # The same ten keys with every family on a pin-lifted alias: what the phase asks
  # is whether each type carries a key at all, so an alias choice no family shares
  # still earns nothing.
  cfg="${BATS_TEST_TMPDIR}/all-ten-unpinned.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  for key in ${WRITER_KEYS} ${MAPPER_KEYS} ${PLANNER_KEYS} ${SKEPTIC_KEYS}; do
    pin_role "${cfg}" "${key}" agent-swarm
  done

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "ten keys named, ten keys pinned" '3 ok, 0 warnings, 0 failed' "${output}"
  assert_not_match "no unkeyed-type finding for a block that names all ten" \
    'never pins' "${output}"
}

@test "subagent-check: a block that names none of the ten still omits its skeptics" {
  # check_pins speaks as soon as the block exists. The block here carries a key of
  # the operator's own and none of the ten, so every routed type is unkeyed -- the
  # widest gap there is. The lanes verdict above prices only the writers half, as a
  # warning, and no line of it mentions the reviewers, so a profile whose skeptics
  # are all unkeyed used to finish green. An unkeyed reviewer is a failure by the
  # contract, not silence.
  local cfg="${BATS_TEST_TMPDIR}/foreign-keys-only.toml" role key
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  for key in ${WRITER_KEYS} ${MAPPER_KEYS} ${PLANNER_KEYS} ${SKEPTIC_KEYS}; do
    pin_role "${cfg}" "${key}" -
  done
  printf 'my_own_type = "agent"\n' >>"${cfg}"

  run_check "${cfg}"
  for role in ${SKEPTIC_KEYS}; do
    assert_match "${role} with no key is still an error beside a foreign key" \
      '^error: \[subagents.models\] never pins .*'"${role}" "${output}"
  done
  for role in ${WRITER_KEYS}; do
    assert_match "${role} with no key is an error here too, not the lanes warning" \
      '^error: \[subagents.models\] never pins .*'"${role}" "${output}"
  done
  assert_match "and the render's lever is still handed over" \
    '--var grok_review_lane' "${output}"
}

@test "subagent-check: check_pins keeps exactly one early return, the missing table" {
  # The behavior above is worth pinning at the body too. The bail that silenced a
  # fully unkeyed block was a counted guard, and a counted guard reads like a
  # legitimate quiet case, so it came back once already. Only the absent table may
  # return early: with no [subagents.models] at all the render never wrote this
  # profile's lanes, and profile_lanes prices that state instead.
  local body
  body="$(sed -n '/^check_pins() {/,/^}/p' "${SCRIPT}")"
  [ -n "${body}" ] || fail "check_pins is not in the CLI"
  assert_eq "one early return, and it is the table guard" \
    "  profile_has_table subagents.models || return 0" \
    "$(grep -F '|| return 0' <<<"${body}")"
  assert_not_match "no counted guard silences the phase" 'declared' "${body}"
}

@test "subagent-check: the fixture's four families are the CLI's own role lists" {
  # The fixtures name the ten keys to write them, so the names are checked against
  # the constants the CLI judges with rather than being kept in step by hand.
  assert_eq "the writers" "$(read_cli_constant WRITER_ROLES)" "${WRITER_KEYS}"
  assert_eq "the mappers" "$(read_cli_constant MAPPER_ROLES)" "${MAPPER_KEYS}"
  assert_eq "the planners" "$(read_cli_constant PLANNER_ROLES)" "${PLANNER_KEYS}"
  assert_eq "the skeptics" "$(read_cli_constant SKEPTIC_ROLES)" "${SKEPTIC_KEYS}"
}

@test "subagent-check: a profile with neither stack marker is a failure that keeps talking" {
  local cfg="${BATS_TEST_TMPDIR}/foreign.toml"
  write_profile "${cfg}" 15 15 agent-swarm 0 2

  run_check "${cfg}"
  [ "${status}" -eq 1 ]
  assert_match "it names the file and what is missing" \
    "error: ${cfg} carries neither stack marker" "${output}"
  assert_match "the failed item is echoed under the summary" \
    '  failed: '"${cfg}"' carries neither stack marker' "${output}"
  # The run keeps going: the operator still sees what the unowned file says, which
  # is the point of judging a file the render no longer reaches.
  assert_match "the width is still read" "ok: max_concurrent = 15, the fleet's own width" "${output}"
  assert_match "the lane is still read" 'writers ride agent-swarm' "${output}"
  assert_match "and the depth too" 'note: max_depth = 2' "${output}"
  assert_match "one failure, the rest still judged" '2 ok, 0 warnings, 1 failed' "${output}"
}

@test "subagent-check: the TOML key alone counts as stack ownership" {
  local cfg="${BATS_TEST_TMPDIR}/key-only.toml"
  write_profile "${cfg}" 15 15 agent-swarm key 2

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the plain key is the second spelling of ownership" \
    'ok: stack-managed \(the startup render still owns this file\)' "${output}"
  assert_not_match "no marker failure" 'carries neither stack marker' "${output}"
}

@test "subagent-check: no profile at all stops the run and says where it looked" {
  run_check "${BATS_TEST_TMPDIR}/absent.toml"
  [ "${status}" -eq 1 ]
  assert_match "the error names the path" \
    'error: no profile at '"${BATS_TEST_TMPDIR}"'/absent.toml' "${output}"
  assert_match "and the run still summarizes" 'summary: 0 ok, 0 warnings, 1 failed' "${output}"
  # The three later phases read that file, so printing their headers would claim a
  # verdict about a profile this run never opened.
  assert_not_match "the width phase never runs" '-> the width' "${output}"
  assert_not_match "nor the lanes phase" '-> the lanes' "${output}"
  assert_not_match "nor the depth phase" '-> the depth' "${output}"
  assert_not_match "a missing file is not called unmanaged" 'carries neither stack marker' "${output}"
}

@test "subagent-check: the default config path is the one under the pinned HOME" {
  local cfg="${BATS_TEST_TMPDIR}/.grok/config.toml"
  mkdir -p "${BATS_TEST_TMPDIR}/.grok"
  write_profile "${cfg}" 15 15 agent-swarm 1 2

  run bash "${SCRIPT}"
  [ "${status}" -eq 0 ]
  assert_match "HOME is what decides the default, so the fixture was the file read" \
    "ok: max_concurrent = 15, the fleet's own width" "${output}"

  # Nothing at that path is the state an operator on an unrendered home hits, and
  # it is the one failure that must not be confused with an unowned file.
  rm -f "${cfg}"
  run bash "${SCRIPT}"
  [ "${status}" -eq 1 ]
  assert_match "it says no profile at that default" 'error: no profile at ' "${output}"
}

# -- the machine-readable channel --------------------------------------------------

@test "subagent-check: --json is exactly one object carrying the nineteen pinned keys" {
  local cfg="${BATS_TEST_TMPDIR}/narrow.toml" stdout lines keys verdict

  write_profile "${cfg}" 4 15 agent-swarm 1 2
  stdout="$(check_stdout_only "${cfg}" --json)"
  lines="$(printf '%s\n' "${stdout}" | grep -c .)"
  assert_eq "stdout is one line and nothing else" "1" "${lines}"
  printf '%s\n' "${stdout}" | python3 -m json.tool >/dev/null

  keys="$(printf '%s\n' "${stdout}" | python3 -c '
import json, sys
d = json.load(sys.stdin)
print(",".join(sorted(d)))')"
  assert_eq "the key set is exactly the contract's, with nothing beside it" \
    "config,failed,fleet_width,fleet_width_derived,limit_behavior,live_sessions,live_window_s,marker,max_concurrent,max_depth,ok,pinned,pinned_ceiling,sampling_limit,slot_ceiling,verdict,warnings,writers_lane,writers_roles" \
    "${keys}"

  verdict="$(printf '%s\n' "${stdout}" | python3 -c '
import json, sys
d = json.load(sys.stdin)
flat = all(not isinstance(v, (dict, list)) for v in d.values())
print("%s|%s|%s|%s|%s|%s|%s|%s|%s|%s" % (
    flat, d["marker"], d["max_concurrent"], d["sampling_limit"], d["fleet_width"],
    d["writers_lane"], d["pinned"], d["pinned_ceiling"], d["verdict"],
    d["slot_ceiling"]))')"
  assert_eq "flat object, the two booleans, the two integers, the lane, no ceiling, the verdict, the machine's own ceiling" \
    "True|True|4|None|15|agent-swarm|False|None|warning|4" "${verdict}"
}

@test "subagent-check: --json counts are the counts the prose printed" {
  local cfg="${BATS_TEST_TMPDIR}/narrow.toml" json summary_line counts rc

  write_profile "${cfg}" 4 15 agent 1 2
  json="$(check_stdout_only "${cfg}" --json)"
  summary_line="$(env HOME="${BATS_TEST_TMPDIR}" bash "${SCRIPT}" --config "${cfg}" |
    grep '^summary: ')"
  counts="$(printf '%s\n' "${json}" | python3 -c '
import json, sys
d = json.load(sys.stdin)
print("%d ok, %d warnings, %d failed" % (d["ok"], d["warnings"], d["failed"]))')"
  assert_eq "the object answers with the same three numbers" "${summary_line#summary: }" "${counts}"

  # The prose moves to stderr under --json rather than vanishing, so an operator
  # reading the object still gets the remedy text.
  rc=0
  env HOME="${BATS_TEST_TMPDIR}" bash "${SCRIPT}" --config "${cfg}" --json \
    >"${BATS_TEST_TMPDIR}/json.out" 2>"${BATS_TEST_TMPDIR}/json.err" || rc=$?
  assert_eq "a warning is not a failure without --strict" "0" "${rc}"
  assert_contains_file "the section heading went to stderr" "${BATS_TEST_TMPDIR}/json.err" \
    '== subagent slots =='
  assert_contains_file "and so did the remedy note" "${BATS_TEST_TMPDIR}/json.err" \
    'grok_subagents_lane=agent-swarm'
  assert_not_match "stdout carries no prose" '==' "$(cat "${BATS_TEST_TMPDIR}/json.out")"
}

@test "subagent-check: --json nulls what a missing profile never let it measure" {
  local stdout verdict
  stdout="$(check_stdout_only "${BATS_TEST_TMPDIR}/absent.toml" --json)" || true

  printf '%s\n' "${stdout}" | python3 -m json.tool >/dev/null
  verdict="$(printf '%s\n' "${stdout}" | python3 -c '
import json, sys
d = json.load(sys.stdin)
print("%s|%s|%s|%s|%s|%d" % (
    d["marker"], d["max_concurrent"], d["fleet_width"],
    d["writers_lane"], d["verdict"], d["failed"]))')"
  assert_eq "never measured is null, not zero and not an empty string" \
    "None|None|None|None|error|1" "${verdict}"

  run_check "${BATS_TEST_TMPDIR}/absent.toml" --json
  [ "${status}" -eq 1 ]
}

@test "subagent-check: the unmanaged profile is an error verdict in json too" {
  local cfg="${BATS_TEST_TMPDIR}/foreign.toml" verdict
  write_profile "${cfg}" 15 15 agent-swarm 0 2

  verdict="$(check_stdout_only "${cfg}" --json | python3 -c '
import json, sys
d = json.load(sys.stdin)
print("%s|%s|%s|%d" % (d["marker"], d["verdict"], d["config"], d["failed"]))')"
  assert_eq "marker false, error verdict, the path it read echoed back" \
    "False|error|${cfg}|1" "${verdict}"
}

# -- argv and the exit codes that answer for it ------------------------------------

@test "subagent-check: --help prints the usage block and exits 0" {
  run bash "${SCRIPT}" --help
  [ "${status}" -eq 0 ]
  assert_match "the usage line names the Bazel entry point" \
    'usage: bazelisk run //scripts:subagent-check' "${output}"
  assert_match "names the config flag" '--config' "${output}"
  assert_match "names the parallel flag and what it is" 'PARALLEL' "${output}"
  assert_match "names strict" '--strict' "${output}"
  assert_match "names the exit codes" '2 on a usage error' "${output}"

  run bash "${SCRIPT}" -h
  [ "${status}" -eq 0 ]
  assert_match "the short form is the same block" 'usage: bazelisk run //scripts:subagent-check' "${output}"
}

@test "subagent-check: an unknown option is a usage error, not a result" {
  run bash "${SCRIPT}" --bogus
  [ "${status}" -eq 2 ]
  assert_match "names the flag that is not one" 'error: unknown option: --bogus' "${output}"
  assert_match "and prints the block so the fix is visible" \
    'usage: bazelisk run //scripts:subagent-check' "${output}"
  assert_not_match "a usage error never reports a width" 'max_concurrent = ' "${output}"
}

@test "subagent-check: a missing or malformed option value is a usage error" {
  run bash "${SCRIPT}" --config
  [ "${status}" -eq 2 ]
  assert_match "complains about the path" '--config needs a path' "${output}"

  run bash "${SCRIPT}" --parallel
  [ "${status}" -eq 2 ]
  assert_match "complains about the number" '--parallel needs a number' "${output}"

  run bash "${SCRIPT}" --parallel abc
  [ "${status}" -eq 2 ]
  assert_match "rejects a width that is not a whole number" \
    '--parallel wants a whole number of streams per box' "${output}"

  # Zero is not a narrower fleet, it is a typo: it would make every pinned-lane
  # warning claim a useful width of zero.
  run bash "${SCRIPT}" --parallel 0
  [ "${status}" -eq 2 ]
  assert_match "zero is refused, not obeyed" '--parallel wants a whole number' "${output}"
}

@test "subagent-check: options are accepted in any order and after the config" {
  # The width sits at the --parallel 3 the run passes below, so the lanes verdict
  # stays the warning this test needs strict to promote: two warnings either way.
  local cfg="${BATS_TEST_TMPDIR}/narrow.toml"
  write_profile "${cfg}" 3 15 agent 1 2

  run bash "${SCRIPT}" --strict --config "${cfg}" --parallel 3
  [ "${status}" -eq 1 ]
  assert_match "strict took effect whatever the order" '2 warnings' "${output}"
  assert_match "so did parallel" 'PARALLEL 3' "${output}"

  # --json is order-independent the same way, and its object carries the same
  # counters the prose just did -- the pair is what proves the parser stored the
  # flags rather than merely accepting them.
  local json
  json="$(env HOME="${BATS_TEST_TMPDIR}" bash "${SCRIPT}" --config "${cfg}" --strict --json --parallel 3 2>/dev/null || true)"
  assert_match "the reordered --json run reports the same warning count" \
    '"warnings":2' "${json}"
}

# -- the pieces the CLI is built from, tested where they are defined ---------------
#
# The runs above prove the exit code and the printout; these pin the helpers that
# decide *what* an operator reads: where the root and the helpers come from, what
# counts as a width line, which alias counts as unpinned, and what each phase
# counts.

@test "subagent-check: resolve_repo_root prints the first candidate holding the marker" {
  local root="${BATS_TEST_TMPDIR}/root" out
  mkdir -p "${root}/scripts/lib"
  : >"${root}/docker-compose.yml"
  load_cli_functions profile_table profile_has_table resolve_repo_root

  out="$(REPO_ROOT="${root}" GITHUB_WORKSPACE="" SELF_DIR="${root}" resolve_repo_root)"
  assert_eq "an explicit REPO_ROOT wins" "${root}" "${out}"
  out="$(REPO_ROOT="" GITHUB_WORKSPACE="${root}" SELF_DIR="${root}" resolve_repo_root)"
  assert_eq "CI's workspace variable is the next candidate" "${root}" "${out}"

  # No candidate holds the marker: the run has to say which places it tried rather
  # than guess a root and read a profile off a sandbox tree.
  local empty="${BATS_TEST_TMPDIR}/empty"
  mkdir -p "${empty}/lib"
  local rc=0
  out="$(cd "${empty}" && REPO_ROOT="" GITHUB_WORKSPACE="" SELF_DIR="${empty}" \
    resolve_repo_root 2>&1)" || rc=$?
  assert_eq "an unresolvable root is its own return code" "5" "${rc}"
  assert_match "and it names the candidates it tried" \
    'unresolvable repo root: no proven checkout in' "${out}"
  assert_match "it says what a root has to hold" 'need docker-compose.yml' "${out}"
}

@test "subagent-check: find_lib reaches a helper from the root or from its own directory" {
  local root="${BATS_TEST_TMPDIR}/libroot" out rc=0
  mkdir -p "${root}/scripts/lib" "${root}/self"
  printf '#!/usr/bin/env bash\n' >"${root}/scripts/lib/common.sh"
  load_cli_functions profile_table profile_has_table find_lib

  out="$(find_lib common.sh "${root}")"
  assert_eq "the resolved root is the first place it looks" \
    "${root}/scripts/lib/common.sh" "${out}"

  # The runfiles copy: no root, only this script's own directory beside it.
  mkdir -p "${root}/self/lib"
  printf '#!/usr/bin/env bash\n' >"${root}/self/lib/spark.sh"
  SELF_DIR="${root}/self"
  out="$(find_lib spark.sh "")"
  assert_eq "SELF_DIR/lib is the fallback" "${root}/self/lib/spark.sh" "${out}"

  out="$(find_lib nowhere.sh "${root}" 2>&1)" || rc=$?
  assert_eq "a helper that is not there is not found" "1" "${rc}"
  assert_match "and the complaint names both places it tried" \
    'nowhere.sh is not reachable from' "${out}"
}

@test "subagent-check: profile_int reads only an anchored integer line" {
  local cfg="${BATS_TEST_TMPDIR}/int.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  # profile_int is the public name and profile_line the reader it delegates to;
  # a test that loads only the first gets a 127 and an empty answer.
  load_cli_functions profile_table profile_has_table profile_line profile_int
  CONFIG="${cfg}"

  assert_eq "the rendered width reads" "15" "$(profile_int max_concurrent)"
  assert_eq "so does the depth" "2" "$(profile_int max_depth)"
  assert_eq "a key the file does not carry is nothing" "" "$(profile_int no_such_key)"

  {
    printf '# max_concurrent = 9\n'
    printf '   max_concurrent = 8\n'
    printf 'max_concurrent = "7"\n'
    printf 'max_concurrent = 6x\n'
  } >>"${cfg}"
  CONFIG="${BATS_TEST_TMPDIR}/commented.toml"
  {
    printf '# max_concurrent = 9\n'
    printf '   max_concurrent = 8\n'
    printf 'max_concurrent = "7"\n'
    printf 'max_concurrent = 6x\n'
  } >"${CONFIG}"
  assert_eq "a comment, an indent, a quote or a suffix is not a width" "" "$(profile_int max_concurrent)"

  CONFIG="${cfg}/absent"
  assert_eq "a file that is not there reads as nothing, not an error" "" "$(profile_int max_concurrent)"
}

@test "subagent-check: profile_fleet_width reads only the render's own comment" {
  local cfg="${BATS_TEST_TMPDIR}/fleet.toml"
  write_profile "${cfg}" 4 15 agent-swarm 1 2
  load_cli_functions profile_table profile_has_table profile_fleet_width profile_fleet_width_line
  CONFIG="${cfg}"

  assert_eq "the line the render writes above the width is the fleet width" \
    "15" "$(profile_fleet_width)"

  CONFIG="${BATS_TEST_TMPDIR}/near-misses.toml"
  {
    printf '#fleet-width: 9\n'
    printf '## fleet-width: 8\n'
    printf '# fleet-width: fifteen\n'
    printf '# fleet-width: 7 (the Arc)\n'
  } >"${CONFIG}"
  assert_eq "a comment that is not the render's shape is no fleet width" \
    "" "$(profile_fleet_width)"

  CONFIG="${cfg}/absent"
  assert_eq "an absent profile has no fleet width either" "" "$(profile_fleet_width)"
}

@test "subagent-check: a fleet-width line carrying the render's parenthetical reads its number" {
  # The render appends its derivation note to the fleet-width line once the fleet
  # figure is fully derived: `# fleet-width: 24 (3 boxes x PARALLEL 8)`. The digit
  # reader skips the note and keeps matching the leading integer, so a profile the
  # render wrote healthy is never answered with nothing - and nothing there was the
  # unreadable error, on a line the render itself had written.
  local cfg="${BATS_TEST_TMPDIR}/paren.toml"
  load_cli_functions profile_table profile_has_table profile_fleet_width \
    profile_fleet_width_line profile_fleet_width_comment_state
  write_profile "${cfg}" 10 "15 (3 boxes x PARALLEL 5)" agent-swarm 1 2
  CONFIG="${cfg}"

  assert_eq "the line reader carries the raw render line, note and all" \
    "# fleet-width: 15 (3 boxes x PARALLEL 5)" "$(profile_fleet_width_line)"
  assert_eq "and the state reader still calls it the render's own comment" \
    "present" "$(profile_fleet_width_comment_state)"
  assert_eq "the note does not hide the number: the leading integer is the width" \
    "15" "$(profile_fleet_width)"

  # End to end: three boxes at the recipe's 5 are the fleet the comment names, so
  # the parenthetical profile is the shipped state the comparison has to reach, and
  # the width below it is the ordinary below-width warning - not the error a line
  # this reader once answered nothing for.
  local proxy="${BATS_TEST_TMPDIR}/proxy.yaml" recipe="${BATS_TEST_TMPDIR}/recipe.sh"
  write_proxy "${proxy}" 3
  write_recipe "${recipe}" 5
  export LITELLM_CONFIG="${proxy}" SPARK_RECIPE="${recipe}"

  run_check "${cfg}"
  assert_eq "a parenthetical the fleet agrees with is a clean run" "0" "${status}"
  assert_match "the comment is read as its number and prices the width below it" \
    "warning: max_concurrent = 10 is below the fleet width 15" "${output}"
  assert_not_match "and the line is never called unreadable" \
    "carries no width this CLI can read" "${output}"
  assert_not_match "nor called stale" "is stale" "${output}"
}

@test "subagent-check: both width readers call a quoted key the width line it is" {
  # profile_line has always accepted the quotes a CLI rewrite leaves around a key, and
  # profile_fleet_width used to anchor on the bare word, so one profile read as a width
  # of 8 to the cap reader and as a table that never carried max_concurrent to the fleet
  # reader. The two readings cannot both be right, and the pair that disagreed left the
  # run through the width phase without ever comparing the number. One fixture, both
  # readers, one verdict: they agree or this goes red.
  local cfg="${BATS_TEST_TMPDIR}/quoted-key.toml"
  load_cli_functions profile_table profile_has_table profile_line profile_int \
    profile_fleet_width profile_raw_value profile_fleet_width_line
  {
    printf '# managed-by: evo-t1-coder-stack\n'
    printf '[subagents]\n'
    printf 'enabled = true\n'
    printf '# fleet-width: 15\n'
    printf '"max_concurrent" = 8\n'
    printf 'max_depth = 2\n'
  } >"${cfg}"
  CONFIG="${cfg}"

  assert_eq "the cap reader accepts the quoted key" "8" "$(profile_int max_concurrent)"
  assert_eq "and the fleet reader calls the same line a width line, so it reads the" \
    "15" "$(profile_fleet_width)"
  assert_eq "the raw reader sees that line too" "8" "$(profile_raw_value max_concurrent)"

  run_check "${cfg}"
  assert_match "so the width reaches the comparison the two readers disagree about" \
    'max_concurrent = 8 is below the fleet width 15' "${output}"
  assert_not_match "and the profile is never called a width it did carry" \
    "carries no 'max_concurrent' line" "${output}"
  assert_not_match "nor a render that never wrote the fleet line" \
    'predates' "${output}"
}

@test "subagent-check: profile_writers_lane is scoped to [subagents.models]" {
  local cfg="${BATS_TEST_TMPDIR}/lane.toml" other="${BATS_TEST_TMPDIR}/other.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  load_cli_functions profile_table profile_has_table profile_role_lane \
    profile_writers_lane
  CONFIG="${cfg}"

  assert_eq "general-purpose in the models table is the writers' lane" \
    "agent-swarm" "$(profile_writers_lane)"

  {
    printf '[model."agent-swarm"]\n'
    printf 'general-purpose = "elsewhere"\n'
  } >"${other}"
  CONFIG="${other}"
  assert_eq "the same key in another table pins nothing" "" "$(profile_writers_lane)"

  {
    printf '[subagents.models]\n'
    printf 'general-purpose = "agent-swarm"\n'
    printf '[subagents]\n'
    printf 'general-purpose = "shadowed"\n'
  } >"${other}"
  CONFIG="${other}"
  assert_eq "and the reader stops at the next table" "agent-swarm" "$(profile_writers_lane)"

  CONFIG="${cfg}/absent"
  assert_eq "an absent profile pins nothing" "" "$(profile_writers_lane)"
}

@test "subagent-check: profile_role_lane reads one key of [subagents.models]" {
  local cfg="${BATS_TEST_TMPDIR}/roles.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  pin_role "${cfg}" tester agent
  pin_role "${cfg}" documenter -
  load_cli_functions profile_table profile_has_table profile_role_lane
  CONFIG="${cfg}"

  assert_eq "a named writer role reads its own alias" "agent" "$(profile_role_lane tester)"
  assert_eq "and a role the table never pins reads nothing" "" "$(profile_role_lane documenter)"
  assert_eq "a key the block does not carry reads nothing too" "" "$(profile_role_lane no-such-role)"
}

@test "subagent-check: writers_lane_groups pairs each writer role with its alias" {
  local cfg="${BATS_TEST_TMPDIR}/groups.toml" out
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  pin_role "${cfg}" implementer agent
  pin_role "${cfg}" tester -
  load_cli_functions profile_table profile_has_table profile_role_lane \
    family_lane_groups writers_lane_groups
  CONFIG="${cfg}"

  out="$(writers_lane_groups)"
  assert_eq "one line per distinct alias, roles comma-joined, first-seen order" \
    "$(printf 'agent-swarm\tgeneral-purpose,documenter\nagent\timplementer\nnone\ttester')" \
    "${out}"

  write_profile "${cfg}" 15 15 agent-swarm 1 2
  out="$(writers_lane_groups)"
  assert_eq "one shared alias collapses to one line" \
    "$(printf 'agent-swarm\tgeneral-purpose,implementer,documenter,tester')" "${out}"
}

@test "subagent-check: family_lane_groups groups the mappers and the skeptics by their own order" {
  # The reader writers_lane_groups delegates to, judged on the two families that never
  # went through it: same grouping, same first-seen order, same none label, so the
  # family verdict and the writer verdict cannot be built from two parsers that drift.
  local cfg="${BATS_TEST_TMPDIR}/family-groups.toml" out
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  pin_role "${cfg}" explorer agent-medium
  pin_role "${cfg}" security-auditor -
  load_cli_functions profile_table profile_has_table profile_role_lane family_lane_groups
  CONFIG="${cfg}"

  out="$(family_lane_groups "${MAPPER_ROLES}")"
  assert_eq "the mappers group in the order MAPPER_ROLES names them" \
    "$(printf 'agent-explore\texplore\nagent-medium\texplorer')" "${out}"

  out="$(family_lane_groups "${SKEPTIC_ROLES}")"
  assert_eq "the skeptics group on their own keys, and an absent one joins none" \
    "$(printf 'agent-review\treviewer\nnone\tsecurity-auditor')" "${out}"

  out="$(family_lane_groups "${PLANNER_ROLES}")"
  assert_eq "and the planners group the same way, verdict or no verdict" \
    "$(printf 'agent\tplan,architect')" "${out}"
}

@test "subagent-check: is_unpinned_lane accepts exactly the six aliases the proxy lifts" {
  local lane
  load_cli_functions profile_table profile_has_table is_unpinned_lane

  for lane in agent-swarm agent-explore agent-review agent-swarm-fast agent-swarm-high agent-swarm-low; do
    is_unpinned_lane "${lane}"
    assert_eq "${lane} is pin-lifted" "0" "$?"
  done
  for lane in agent agent-low agent-medium agent-xhigh chat '' agent-swarm-other; do
    if is_unpinned_lane "${lane}"; then
      return 1
    fi
  done
}

@test "subagent-check: check_profile counts a missing file as a failure and stops" {
  local out="${BATS_TEST_TMPDIR}/profile.out" rc=0
  load_cli_functions profile_table profile_has_table phase ok fail_item check_profile
  CONFIG="${BATS_TEST_TMPDIR}/absent.toml"

  check_profile >"${out}" 2>&1 || rc=$?
  assert_eq "the caller is told there is nothing to read" "1" "${rc}"
  assert_contains_file "it opened the profile phase" "${out}" '-> the profile'
  assert_contains_file "and named the path it looked at" "${out}" 'error: no profile at '
  assert_eq "one failure, nothing else" "1" "${SUMMARY_FAIL}"
  assert_eq "and no verdict about a marker it never got to read" "" "${MARKER_JSON}"

  CONFIG="${BATS_TEST_TMPDIR}/foreign.toml"
  write_profile "${CONFIG}" 15 15 agent-swarm 0 2
  SUMMARY_FAIL=0 SUMMARY_FAIL_ITEMS="" rc=0
  check_profile >"${out}" 2>&1 || rc=$?
  assert_eq "an unowned file is judged but still readable" "0" "${rc}"
  assert_eq "and it is the failure that carries the exit code" "1" "${SUMMARY_FAIL}"
  assert_eq "the object reports the marker it did not find" "false" "${MARKER_JSON}"
}

@test "subagent-check: check_width counts the pair it read" {
  local out="${BATS_TEST_TMPDIR}/width.out"
  load_cli_functions profile_table profile_has_table phase ok warn note profile_line profile_int \
    profile_fleet_width profile_raw_value session_width fleet_stream_count over_fleet_finding profile_fleet_width_line \
    stale_fleet_width_finding \
    unusable_cap_finding subagents_enabled_state subagents_fanout_off \
    subagents_off_finding report_by_severity check_width derive_fleet_width fleet_width_is_derivable profile_fleet_width_comment_state

  CONFIG="${BATS_TEST_TMPDIR}/match.toml"
  write_profile "${CONFIG}" 15 15 agent-swarm 1 2
  check_width >"${out}" 2>&1
  assert_contains_file "equal is the shipped state" "${out}" \
    "ok: max_concurrent = 15, the fleet's own width"
  assert_eq "and it is an ok" "1" "${SUMMARY_OK}"

  SUMMARY_OK=0
  CONFIG="${BATS_TEST_TMPDIR}/narrow.toml"
  write_profile "${CONFIG}" 4 15 agent-swarm 1 2
  check_width >"${out}" 2>&1
  assert_contains_file "below is a warning" "${out}" \
    'warning: max_concurrent = 4 is below the fleet width 15'
  assert_eq "one warning" "1" "${SUMMARY_WARN}"
  assert_eq "the pair it read is what the object will carry" "4" "${MAX_CONCURRENT}"
  assert_eq "both of them" "15" "${FLEET_WIDTH}"

  SUMMARY_WARN=0
  CONFIG="${BATS_TEST_TMPDIR}/above.toml"
  write_profile "${CONFIG}" 20 15 agent-swarm 1 2
  check_width >"${out}" 2>&1
  assert_contains_file "above counts as the warning it is" "${out}" \
    'warning: max_concurrent = 20 is above the fleet width 15'
  assert_eq "one warning, not the free note that counted nothing" "1" "${SUMMARY_WARN}"

  # The same phase under --strict, with the counter the exit code answers to.
  SUMMARY_WARN=0
  STRICT=1
  check_width >"${out}" 2>&1
  assert_contains_file "strict prints it as the failure it is" "${out}" \
    'error: max_concurrent = 20 is above the fleet width 15'
  assert_eq "as one failure and no warning" "1" "${SUMMARY_FAIL}"
  assert_eq "and nothing was double-counted" "0" "${SUMMARY_WARN}"
  STRICT=0

  # The second cap is what decides the width when both keys are there, and the ok
  # line has to name the key it came from rather than claim max_concurrent.
  SUMMARY_FAIL=0
  CONFIG="${BATS_TEST_TMPDIR}/two-caps.toml"
  write_profile "${CONFIG}" 15 15 agent-swarm 1 2
  sed -i 's/^max_concurrent = 15$/max_concurrent = 15\nsampling_limit = 4/' "${CONFIG}"
  check_width >"${out}" 2>&1
  assert_contains_file "both caps are named, with the one it priced on" "${out}" \
    "pricing the verdict on the smaller, sampling_limit = 4"
  assert_contains_file "and the finding is about the smaller of the two" "${out}" \
    'warning: sampling_limit = 4 is below the fleet width 15'
  assert_eq "the object answers with both numbers" "15" "${MAX_CONCURRENT}"
  assert_eq "the smaller one beside it" "4" "${SAMPLING_LIMIT}"
}

@test "subagent-check: check_lanes sets the pinned flag and ceiling the object answers with" {
  local out="${BATS_TEST_TMPDIR}/lanes.out"
  load_cli_functions profile_table profile_has_table phase ok warn note fail_item \
    profile_role_lane profile_writers_lane family_lane_groups writers_lane_groups \
    is_unpinned_lane profile_carries_marker profile_line profile_int profile_raw_value \
    profile_fleet_width session_width over_fleet_finding profile_fleet_width_line \
    unusable_cap_finding subagents_enabled_state subagents_fanout_off \
    subagents_off_finding report_by_severity \
    check_width pinned_writer_finding pinned_family_finding check_lanes derive_fleet_width fleet_width_is_derivable profile_fleet_width_comment_state \
    lane_pin_remedy

  # The width phase records the pair pinned_writer_finding prices its verdict on, so
  # the unit run drives both phases the way main does.
  CONFIG="${BATS_TEST_TMPDIR}/pinned.toml"
  write_profile "${CONFIG}" 15 15 agent 1 2
  check_width >/dev/null 2>&1
  SUMMARY_OK=0 SUMMARY_WARN=0 SUMMARY_FAIL=0
  check_lanes >"${out}" 2>&1
  assert_contains_file "a width past the box the writers ride is a failure" "${out}" \
    'error: writers ride agent \(session-pinned: one box.s PARALLEL 8 is the useful width\) - max_concurrent = 15 cannot be reached'
  assert_eq "and the object says pinned" "true" "${PINNED_JSON}"
  assert_eq "with the per-box figure that verdict was priced on" "8" "${PINNED_CEILING}"
  assert_eq "one failure, counted once" "1" "${SUMMARY_FAIL}"
  assert_eq "and no warning beside it" "0" "${SUMMARY_WARN}"

  PINNED_JSON="" PINNED_CEILING=""
  CONFIG="${BATS_TEST_TMPDIR}/pinned-narrow.toml"
  write_profile "${CONFIG}" 4 4 agent 1 2
  check_width >/dev/null 2>&1
  SUMMARY_OK=0 SUMMARY_WARN=0 SUMMARY_FAIL=0
  check_lanes >"${out}" 2>&1
  assert_contains_file "a width inside the box the writers ride stays a warning" "${out}" \
    'warning: writers ride agent \(session-pinned'
  assert_eq "and the object still says pinned" "true" "${PINNED_JSON}"
  assert_eq "still with the figure the warning names" "8" "${PINNED_CEILING}"
  assert_eq "one warning" "1" "${SUMMARY_WARN}"
  assert_eq "no failure" "0" "${SUMMARY_FAIL}"

  PINNED_JSON="" PINNED_CEILING=""
  CONFIG="${BATS_TEST_TMPDIR}/swarm.toml"
  write_profile "${CONFIG}" 15 15 agent-swarm 1 2
  check_width >/dev/null 2>&1
  SUMMARY_OK=0 SUMMARY_WARN=0 SUMMARY_FAIL=0
  check_lanes >"${out}" 2>&1
  assert_contains_file "an unpinned lane is an ok" "${out}" \
    'ok: writers ride agent-swarm \(unpinned'
  assert_eq "and the object says not pinned" "false" "${PINNED_JSON}"
  assert_eq "and measured against no box" "" "${PINNED_CEILING}"
  assert_eq "nothing counted as a warning" "0" "${SUMMARY_WARN}"
  assert_eq "the lane it read is the lane it prints" "agent-swarm" "${WRITERS_LANE}"

  PINNED_JSON="" PINNED_CEILING=""
  CONFIG="${BATS_TEST_TMPDIR}/no-models.toml"
  write_profile "${CONFIG}" 15 15 - 1 2
  check_width >/dev/null 2>&1
  SUMMARY_OK=0 SUMMARY_WARN=0 SUMMARY_FAIL=0
  check_lanes >"${out}" 2>&1
  assert_contains_file "no pin at all is pinned, because the writers inherit the parent" "${out}" \
    "warning: writers ride the parent's model"
  assert_eq "and the object says pinned" "true" "${PINNED_JSON}"
  assert_eq "with the figure that model is bounded by" "8" "${PINNED_CEILING}"
}

@test "subagent-check: check_depth reports a depth and stays silent without one" {
  local out="${BATS_TEST_TMPDIR}/depth.out"
  load_cli_functions profile_table profile_has_table profile_carries_marker \
    profile_line profile_int profile_raw_value report_by_severity phase note \
    subagents_enabled_state subagents_fanout_off check_depth

  CONFIG="${BATS_TEST_TMPDIR}/depth.toml"
  write_profile "${CONFIG}" 15 15 agent-swarm 1 2
  check_depth >"${out}" 2>&1
  assert_contains_file "a stated depth is a note" "${out}" \
    'note: max_depth = 2 \(a depth-2 child holds a fleet stream too\)'
  assert_eq "a depth costs no verdict" "0" "${SUMMARY_WARN}"

  CONFIG="${BATS_TEST_TMPDIR}/no-depth.toml"
  write_profile "${CONFIG}" 15 15 agent-swarm 1 -
  : >"${out}"
  check_depth >"${out}" 2>&1
  assert_contains_file "the phase line still prints" "${out}" '-> the depth'
  assert_not_match "and nothing else prints for a key the file omits" 'max_depth = ' \
    "$(cat "${out}")"
  assert_eq "nothing was measured" "" "${MAX_DEPTH}"
}

@test "subagent-check: finish decides the exit code from the counters, both channels" {
  local out rc=0
  load_cli_functions profile_table profile_has_table summary finish

  SUMMARY_OK=3 SUMMARY_WARN=1 SUMMARY_FAIL=0
  out="$( (finish) 2>&1)" || rc=$?
  assert_eq "a warning alone is clean" "0" "${rc}"
  assert_match "with the counts" 'summary: 3 ok, 1 warnings, 0 failed' "${out}"

  SUMMARY_FAIL=1
  SUMMARY_FAIL_ITEMS="the profile carries neither stack marker"
  rc=0
  out="$( (finish) 2>&1)" || rc=$?
  assert_eq "a failure is a non-zero exit" "1" "${rc}"
  assert_match "and the item is echoed for a human skimming the log" \
    '  failed: the profile carries neither stack marker' "${out}"

  SUMMARY_FAIL=0
  SUMMARY_FAIL_ITEMS=""
  STRICT=1
  rc=0
  out="$( (finish) 2>&1)" || rc=$?
  assert_eq "under --strict a warning is the same non-zero answer" "1" "${rc}"
  STRICT=0

  # The json channel: one object on stdout, the prose on stderr, the same verdict
  # both printouts just answered with.
  JSON_MODE=1
  rc=0
  out="$(finish >"${BATS_TEST_TMPDIR}/f.out" 2>"${BATS_TEST_TMPDIR}/f.err")" || rc=$?
  assert_eq "a warning under --json is still clean" "0" "${rc}"
  assert_contains_file "the object is on stdout" "${BATS_TEST_TMPDIR}/f.out" '"verdict":"warning"'
  assert_not_match "and the summary is not" 'summary: ' "$(cat "${BATS_TEST_TMPDIR}/f.out")"
  assert_contains_file "the summary went to stderr" "${BATS_TEST_TMPDIR}/f.err" \
    'summary: 3 ok, 1 warnings, 0 failed'
}

@test "subagent-check: usage_error complains, prints the block, and exits 2" {
  local out rc=0
  load_cli_functions profile_table profile_has_table usage usage_error

  out="$( (usage) 2>&1)"
  assert_match "the block stands on its own" 'usage: bazelisk run //scripts:subagent-check' "${out}"
  assert_match "and states the exit codes" '2 on a usage error' "${out}"

  out="$(usage_error 'unknown option: --nope' 2>&1)" || rc=$?
  assert_eq "a usage error is its own exit code" "2" "${rc}"
  assert_match "the complaint comes first" 'error: unknown option: --nope' "${out}"
  assert_match "with the block under it" 'Options: --config' "${out}"
}

# -- the profiles that fooled it once ------------------------------------------------
#
# Each case here is a file a person can honestly hand the CLI, found by attacking the
# readers rather than by reading them. They are kept because every one of them used to
# print a confident wrong answer -- a bad diagnosis, a number from another table, or a
# --json object no parser accepts.

@test "subagent-check: a leading zero is read as the number it means" {
  local cfg="${BATS_TEST_TMPDIR}/leading-zero.toml" stdout
  write_profile "${cfg}" 04 15 agent-swarm 1 2

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the width is the number, not the digits" \
    'warning: max_concurrent = 4 is below the fleet width 15' "${output}"
  # run_check points HOME at this test's own temporary directory, and the CLI names
  # that directory in its session-store note, so a bare /04/ scan also reads the
  # directory's name. Fold the path out and judge the numbers the CLI reports.
  local reported="${output//${BATS_TEST_TMPDIR}/<home>}"
  assert_not_match "and it is not also reported as healthy by an octal misread" \
    '04' "${reported}"

  # 08 is the case a numeric test dies on when the digits are not canonicalised.
  write_profile "${cfg}" 08 15 agent-swarm 1 2
  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "a zero no digit can read as octal still compares" \
    'warning: max_concurrent = 8 is below the fleet width 15' "${output}"

  stdout="$(check_stdout_only "${cfg}" --json)"
  printf '%s\n' "${stdout}" | python3 -m json.tool >/dev/null
  assert_match "and the object carries a JSON integer" '"max_concurrent":8' "${stdout}"
}

@test "subagent-check: a CRLF profile is judged on its width, not called a missing table" {
  local cfg="${BATS_TEST_TMPDIR}/crlf.toml"
  # Every line carries its carriage return, including the ten routed keys: a
  # profile that skipped keys would be priced on the pin findings as well and this
  # test is about the reader surviving the \r, not about the block being thin.
  {
    printf '# managed-by: evo-t1-coder-stack\r\n[subagents]\r\nenabled = true\r\n# fleet-width: 15\r\nmax_concurrent = 4\r\nmax_depth = 2\r\nlimit_behavior = "queue"\r\n\r\n[subagents.models]\r\n'
    models_lines agent-swarm $'\r'
  } >"${cfg}"

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the width is read despite the carriage returns" \
    'warning: max_concurrent = 4 is below the fleet width 15' "${output}"
  assert_not_match "the profile is not dismissed as having no table" \
    "this profile has no \[subagents\] table" "${output}"
  assert_not_match "the ceiling is not dismissed as predating the render" \
    "no '# fleet-width:' line" "${output}"
}

@test "subagent-check: a key in another table is not this session's width" {
  local cfg="${BATS_TEST_TMPDIR}/other-table.toml"
  {
    printf '# managed-by: evo-t1-coder-stack\n'
    printf '[litellm_extra]\nmax_concurrent = 999\n'
    printf '# fleet-width: 100\n'
    printf '[subagents]\nenabled = true\n# fleet-width: 15\nmax_concurrent = 15\nmax_depth = 2\nlimit_behavior = "queue"\n'
    printf '\n[subagents.models]\n'
    models_lines agent-swarm
  } >"${cfg}"

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the [subagents] pair is what gets judged" \
    "ok: max_concurrent = 15, the fleet's own width" "${output}"
  # Matched as a width assignment, not the bare digits: run_check pins HOME to
  # the bats tmpdir, and a harness path like test/2999/sessions carries the
  # test's own global number, which would trip a bare '999' without the CLI
  # having read the foreign key.
  assert_not_match "the foreign key never reads as the width" '= 999' "${output}"
  assert_not_match "and the foreign ceiling never outranks the render's line" \
    'fleet width 100' "${output}"
}

@test "subagent-check: --json keeps stdout to the object even on a usage error" {
  local cfg="${BATS_TEST_TMPDIR}/narrow.toml" stdout err rc=0
  write_profile "${cfg}" 15 15 agent-swarm 1 2

  stdout="$(env HOME="${BATS_TEST_TMPDIR}" bash "${SCRIPT}" --config "${cfg}" --json --nope 2>/dev/null)" || rc=$?
  err="$(env HOME="${BATS_TEST_TMPDIR}" bash "${SCRIPT}" --config "${cfg}" --json --nope 2>&1 >/dev/null)" || rc=$?
  assert_eq "the usage error still answers with its own code" "2" "${rc}"
  assert_eq "and stdout carries no prose for a parser to trip over" "" "${stdout}"
  assert_match "the complaint is on stderr" 'error: unknown option: --nope' "${err}"
  assert_match "with the block beside it, where a human reads it" 'usage:.*subagent-check|--config' "${err}"
}

@test "subagent-check: profile_line scopes to the table and canonicalises" {
  local cfg="${BATS_TEST_TMPDIR}/scoped.toml"
  load_cli_functions profile_table profile_has_table profile_line profile_int profile_fleet_width profile_fleet_width_line

  {
    printf '# managed-by: evo-t1-coder-stack\n'
    printf '[other]\nmax_concurrent = 7\n'
    printf '[subagents]\n'
    printf '# fleet-width: 015\n'
    printf 'max_concurrent = 0012 \n'
    printf '[tail]\nmax_concurrent = 3\n'
  } >"${cfg}"
  CONFIG="${cfg}"

  assert_eq "only the [subagents] key is read, trailing space and all" "12" "$(profile_int max_concurrent)"
  assert_eq "the ceiling line is read from inside the table only" "15" "$(profile_fleet_width)"
  assert_eq "profile_int is the same reader under another name" "12" "$(profile_int max_concurrent)"
  assert_eq "a key the table does not carry prints nothing" "" "$(profile_int max_depth)"
}

@test "subagent-check: profile_fleet_width_sidecar reads the parked figure and nothing else" {
  load_cli_functions profile_fleet_width_sidecar
  local sidecar="${BATS_TEST_TMPDIR}/.fleet-width"

  SIDECAR="${sidecar}"
  printf '# fleet-width: 15\n' >"${sidecar}"
  assert_eq "the figure on the line is the integer it prints" "15" "$(profile_fleet_width_sidecar)"

  printf '# fleet-width: 015 (swarm deployments x PARALLEL)\n' >"${sidecar}"
  assert_eq "it is the echo's own extractor: leading zeros off, the note tail tolerated" \
    "15" "$(profile_fleet_width_sidecar)"

  printf '# fleet-width: ten\n' >"${sidecar}"
  assert_eq "a line carrying no readable figure prints nothing" "" "$(profile_fleet_width_sidecar)"

  : >"${sidecar}"
  assert_eq "an empty file prints nothing" "" "$(profile_fleet_width_sidecar)"

  rm -f "${sidecar}"
  assert_eq "an absent file prints nothing and never errors" "" "$(profile_fleet_width_sidecar)"

  # The fallback is the boot's own path under HOME - the state the --config runs
  # leave it in, and the one the run-level fixtures write into.
  SIDECAR=""
  mkdir -p "${HOME}/.grok"
  printf '# fleet-width: 24\n' >"${HOME}/.grok/.fleet-width"
  assert_eq "an empty SIDECAR falls back to the boot's path" "24" "$(profile_fleet_width_sidecar)"
}

# -- stage 6's own advisory -------------------------------------------------------
#
# The same comparison runs at every workspace start, inside the rendered startup
# script, so an operator who never runs this CLI still hears about a narrowed
# width. Those four lines live in the template, which no bats file executes, so
# they are pulled out and run here: the awk program below cuts the hunk from
# `sub_w="$(` to the `fi` that closes the advisory, and it travels verbatim. It
# carries no Terraform token, which is the only reason that is possible - a hunk
# that ever gains a `${...}` stops being runnable and this section goes red, which
# is the right answer rather than a silently skipped one.

# width_hunk <tftpl> - the advisory hunk, byte for byte as the template holds it.
width_hunk() {
  awk '/^  # fleet-width advisory/ {f=1} f {print} f && /^  fi$/ {exit}' "$1"
}

# boot_width_note <tftpl> <width> [fleet] - run that hunk against a fixture
# profile and print what the startup log would carry. The hunk repairs the profile
# and talks through both verbs, so both are stubbed here: templates/common/boot-log.lib.sh
# owns the real boot_note and boot_warn, and its own suite proves the prefix.
boot_width_note() {
  local tftpl="$1" width="$2" fleet="${3:-15}"
  local home="${BATS_TEST_TMPDIR}/hunk-home" driver="${BATS_TEST_TMPDIR}/hunk.sh"
  mkdir -p "${home}/.grok"
  write_profile "${home}/.grok/config.toml" "${width}" "${fleet}" agent-swarm 1 2
  {
    printf 'boot_note() { printf "note: %%s\\n" "$1"; }\n'
    printf 'boot_warn() { printf "warn: %%s\\n" "$1"; }\n'
    width_hunk "${tftpl}"
  } >"${driver}"
  HOME="${home}" bash "${driver}"
}

@test "subagent-check: the startup hunk is there to be extracted from both twins" {
  local workspace="${REPO_ROOT}/templates/workspace/startup.sh.tftpl"
  local devcontainer="${REPO_ROOT}/templates/devcontainer/startup.sh.tftpl"

  assert_match "the workspace twin carries the readers and the advisory" \
    'sub_w="\$\(awk' "$(width_hunk "${workspace}")"
  assert_match "and so does the devcontainer twin" \
    'sub_f="\$\(awk' "$(width_hunk "${devcontainer}")"
  assert_match "the hunk carries its own table slicer, not a bare-file reader" \
    'sub_prog=' "$(width_hunk "${workspace}")"
  # The twins are independent payload copies everywhere except in a hunk a single
  # fault has to answer the same way in both.
  assert_eq "both twins carry the identical hunk" \
    "$(width_hunk "${workspace}")" "$(width_hunk "${devcontainer}")"
}

@test "subagent-check: the startup hunk says so when the render narrowed the width" {
  local out home="${BATS_TEST_TMPDIR}/hunk-home"
  out="$(boot_width_note "${REPO_ROOT}/templates/workspace/startup.sh.tftpl" 4 15)"
  assert_eq "a width under the ceiling is exactly one warning" \
    "warn: subagents width 4 was below the fleet's 15 this render echoes - boot rewrote max_concurrent to 15; a deliberately narrow width sets both grok_subagent_max_concurrent and grok_swarm_width (docs/troubleshooting.md#the-rendered-width-is-below-fleet-width)" \
    "${out}"
  # The warning is commentary; the rewrite is the point, so the fixture the hunk was
  # pointed at is read back rather than the line the log printed.
  assert_eq "the hunk rewrote the fixture's own width line" "1" \
    "$(grep -c '^max_concurrent = 15$' "${home}/.grok/config.toml")"
}

@test "subagent-check: the startup hunk keeps quiet on every state that is not narrow" {
  local hunk="${REPO_ROOT}/templates/workspace/startup.sh.tftpl" out
  local home="${BATS_TEST_TMPDIR}/hunk-home" driver="${BATS_TEST_TMPDIR}/hunk.sh"

  out="$(boot_width_note "${hunk}" 15 15)"
  assert_eq "the shipped pair boots in silence" "" "${out}"

  out="$(boot_width_note "${hunk}" 20 15)"
  assert_eq "a width above the ceiling is the CLI's commentary, not a boot note" "" "${out}"

  out="$(boot_width_note "${hunk}" - 15)"
  assert_eq "no width line means nothing to compare" "" "${out}"

  out="$(boot_width_note "${hunk}" 4 -)"
  assert_eq "and no ceiling line means no claim to make" "" "${out}"

  # The reader anchored its pattern with [[:space:]]*$ for a reason: a profile
  # edited on a Windows host carries \r, and the old anchor called that whole
  # table missing, which silenced the warning on exactly the file worth fixing.
  mkdir -p "${home}/.grok"
  {
    printf '# managed-by: evo-t1-coder-stack\r\n'
    printf '[subagents]\r\n'
    printf '# fleet-width: 15\r\n'
    printf 'max_concurrent = 4\r\n'
  } >"${home}/.grok/config.toml"
  {
    printf 'boot_note() { printf "note: %%s\\n" "$1"; }\n'
    printf 'boot_warn() { printf "warn: %%s\\n" "$1"; }\n'
    width_hunk "${hunk}"
  } >"${driver}"
  out="$(HOME="${home}" bash "${driver}")"
  assert_match "a CRLF profile still gets its warning" \
    "warn: subagents width 4 was below the fleet's 15" "${out}"
  # This match stops before the rewritten value's trailing bytes: the rewrite hands
  # the line back the CRLF it arrived with, and how that CR is handled is a
  # line-ending question grok-profile.bats owns.
  assert_eq "the repair landed in the CRLF fixture" "1" \
    "$(grep -c '^max_concurrent = 15' "${home}/.grok/config.toml")"
}

# -- the hand-edited profile, which is the one that actually happens -------------
#
# The render writes a shape this suite already covers. The profiles below are the
# ones an operator produces afterwards, and every one of them was observed, during
# review, to make the CLI print a wrong verdict or the boot advisory go silent.
# TOML accepts all of them: `python3 -c 'import tomllib; tomllib.load(...)'` reads
# each as the same integer the render would have written.

# write_raw_profile <path> <content> - a profile exactly as handed over, with no
# helper shaping it on the way.
write_raw_profile() {
  printf '%s' "$2" >"$1"
}

# boot_hunk_note <tftpl> <profile-content> - boot the advisory against a profile
# written verbatim, and print what the startup log would carry.
boot_hunk_note() {
  local tftpl="$1" body="$2"
  local home="${BATS_TEST_TMPDIR}/raw-home" driver="${BATS_TEST_TMPDIR}/raw-hunk.sh"
  mkdir -p "${home}/.grok"
  write_raw_profile "${home}/.grok/config.toml" "${body}"
  {
    printf 'boot_note() { printf "note: %%s\\n" "$1"; }\n'
    printf 'boot_warn() { printf "warn: %%s\\n" "$1"; }\n'
    width_hunk "${tftpl}"
  } >"${driver}"
  HOME="${home}" bash "${driver}"
}

@test "subagent-check: a padded header and an annotated key read as the render they are" {
  local cfg="${BATS_TEST_TMPDIR}/padded.toml"
  load_cli_functions profile_table profile_has_table profile_line profile_int profile_fleet_width profile_fleet_width_line

  write_raw_profile "${cfg}" '[ subagents ]
# fleet-width: 15
max_concurrent = 4 # narrowed for the pinned lane
'
  CONFIG="${cfg}"
  assert_eq "padding inside the brackets is the same table" "4" "$(profile_int max_concurrent)"
  assert_eq "and a TOML comment after the digits is the same number" "15" "$(profile_fleet_width)"
  profile_has_table subagents
  assert_eq "the table is found, so the missing-key branch stays silent" "0" "$?"

  write_raw_profile "${cfg}" '[subagents]
# fleet-width: 15
  max_concurrent = 4
'
  CONFIG="${cfg}"
  assert_eq "an indented key is the same key" "4" "$(profile_int max_concurrent)"

  write_raw_profile "${cfg}" '[subagents]
# fleet-width: 15
"max_concurrent" = 4
'
  CONFIG="${cfg}"
  assert_eq "a quoted key is the same key" "4" "$(profile_int max_concurrent)"

  write_raw_profile "${cfg}" '[subagents]
# fleet-width: 15
max_concurrent = +4
'
  CONFIG="${cfg}"
  assert_eq "TOML writes a positive integer with a plus, and that is a width" "4" "$(profile_int max_concurrent)"

  write_raw_profile "${cfg}" '[subagents] # grouped under the header comment
# fleet-width: 15
max_concurrent = 4
'
  CONFIG="${cfg}"
  assert_eq "a comment after the header is still that header" "4" "$(profile_int max_concurrent)"
}

@test "subagent-check: the boot advisory still fires on a hand-edited profile" {
  local hunk="${REPO_ROOT}/templates/workspace/startup.sh.tftpl" out

  out="$(boot_hunk_note "${hunk}" '[ subagents ]
# fleet-width: 15
max_concurrent = 4 # narrowed for the pinned lane
')"
  assert_match "a padded header and an inline comment do not silence the warning" \
    "warn: subagents width 4 was below the fleet's 15" "${out}"

  out="$(boot_hunk_note "${hunk}" '[subagents]
# fleet-width: 0015
max_concurrent = 04
')"
  assert_eq "the boot log prints the numbers the CLI prints, not the raw zeros" \
    "warn: subagents width 4 was below the fleet's 15 this render echoes - boot rewrote max_concurrent to 15; a deliberately narrow width sets both grok_subagent_max_concurrent and grok_swarm_width (docs/troubleshooting.md#the-rendered-width-is-below-fleet-width)" \
    "${out}"

  # The comparison has to survive a value bash's integer test cannot hold, without
  # writing an error line into every boot of that workspace.
  out="$(boot_hunk_note "${hunk}" '[subagents]
# fleet-width: 15
max_concurrent = 999999999999999999999
')"
  assert_eq "an absurd width prints no note and no shell error" "" "${out}"
}

@test "subagent-check: the ceiling is read from the one line the render writes" {
  local cfg="${BATS_TEST_TMPDIR}/stray.toml"
  load_cli_functions profile_table profile_line profile_int profile_fleet_width profile_fleet_width_line

  # The same comment, twice: the render's own line above max_concurrent, and a
  # copy the operator left above another key. head -1 over the whole table used to
  # take the copy, and the tool then ordered the fleet's width to be 100.
  write_raw_profile "${cfg}" '[subagents]
enabled = true
# fleet-width: 100
max_depth = 2
# fleet-width: 15
max_concurrent = 4
'
  CONFIG="${cfg}"
  assert_eq "the ceiling above max_concurrent wins, by position" "15" "$(profile_fleet_width)"
  assert_eq "and the width is still the width" "4" "$(profile_int max_concurrent)"

  write_raw_profile "${cfg}" '[subagents]
enabled = true
# fleet-width: 15
'
  CONFIG="${cfg}"
  assert_eq "a fleet-width comment with no width under it is not a ceiling" "" "$(profile_fleet_width)"
}

@test "subagent-check: a lost line and a missing table get different orders" {
  local cfg="${BATS_TEST_TMPDIR}/keyless.toml" out
  write_raw_profile "${cfg}" '# managed-by: evo-t1-coder-stack
[subagents]
enabled = true
max_depth = 2
'
  run_check "${cfg}"
  assert_match "a table that lost its width line is called a hand edit" \
    "the \[subagents\] table carries no 'max_concurrent' line - a hand edit, which no restart undoes" \
    "${output}"
  assert_not_match "and is not sent off for a restart" 'restart the workspace' "${output}"

  write_raw_profile "${cfg}" '# managed-by: evo-t1-coder-stack
[litellm]
max_concurrent = 4
'
  run_check "${cfg}"
  assert_match "a profile with no table at all still wants the restart" \
    "no 'max_concurrent' line - this profile has no \[subagents\] table; restart the workspace" \
    "${output}"
}

@test "subagent-check: an absurd width is never called the shipped state" {
  local cfg="${BATS_TEST_TMPDIR}/huge.toml"
  write_profile "${cfg}" 999999999999999999999 15 agent-swarm 1 2

  run_check "${cfg}"
  assert_match "the pair is reported as impossible rather than compared" \
    'is not a width this stack can mean' "${output}"
  assert_not_match "no bash integer error reaches the operator" \
    'integer expression expected' "${output}"
  assert_not_match "and it is not the ok the fall-through used to print" \
    "ok: max_concurrent = 999999999999999999999" "${output}"
  assert_match "a warning is what counts" '1 warnings' "${output}"
}

@test "subagent-check: an unreadable profile gets one order, and it is not a restart" {
  local cfg="${BATS_TEST_TMPDIR}/noread.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  chmod 000 "${cfg}"
  # Running as a user that can read everything makes the case unreachable; skip
  # rather than pass on a state the run never produced.
  if [ -r "${cfg}" ]; then
    skip "this run can read a 000 file, so the unreadable branch cannot be reached"
  fi

  run_check "${cfg}"
  assert_match "one error names the mode" 'is not readable by this user' "${output}"
  assert_not_match "and no second line orders a restart that cannot fix it" \
    'restart the workspace' "${output}"
  assert_eq "the run fails, so a gate still catches it" "1" "${status}"
  chmod 644 "${cfg}"
}

@test "subagent-check: a lane key in a nested table is not the writers lane" {
  local cfg="${BATS_TEST_TMPDIR}/laneleak.toml"
  load_cli_functions profile_table profile_has_table profile_role_lane \
    profile_writers_lane

  write_raw_profile "${cfg}" '[subagents.models]
explore = "agent-explore"
[subagents.models.extra]
general-purpose = "chat"
'
  CONFIG="${cfg}"
  assert_eq "the nested table's key never reaches the lane verdict" "" "$(profile_writers_lane)"

  write_raw_profile "${cfg}" '[subagents.models]
general-purpose = "agent-swarm"
'
  CONFIG="${cfg}"
  assert_eq "the real table still answers" "agent-swarm" "$(profile_writers_lane)"
}

@test "subagent-check: --parallel given nothing is a usage error, not the default" {
  local cfg="${BATS_TEST_TMPDIR}/parallel.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2

  run_check "${cfg}" --parallel ""
  assert_eq "an empty argument is refused, not read as the default 5" "2" "${status}"
  assert_match "and the complaint names the option" 'whole number of streams' "${output}"

  run_check "${cfg}" --parallel 0x5
  assert_eq "a non-decimal width is refused too" "2" "${status}"

  run_check "${cfg}" --parallel 3
  assert_eq "a real width still parses" "0" "${status}"
}

@test "subagent-check: the re-push remedy stands on push-template never sending the session width" {
  local hits
  # The note tells an operator to re-push the template to drop a template-level
  # width. That is sound only while the pushing script never sends that parameter
  # itself: a re-push carrying the narrow number would recreate the fault. Pin the
  # condition the advice rests on, so relaying a dotenv key into a --var there
  # reddens this suite instead of quietly making the printed command wrong.
  hits="$(grep -c 'grok_subagent_max_concurrent' "${REPO_ROOT}/scripts/push-template.sh" || true)"
  assert_eq "push-template.sh never names the width parameter" "0" "${hits}"
  # The fleet width is the derived pair's other half: since the push-time
  # derivation landed, push-template forwards it when both factors are measured,
  # so the script names it by design - the pair's own contract (forwarded only
  # when fully derived, never from a dotenv key) is pinned in
  # tests/bats/push-template.bats.
  hits="$(grep -c 'grok_swarm_width' "${REPO_ROOT}/scripts/push-template.sh" || true)"
  assert_match "and it names the fleet width for the derived pair" "^[1-9][0-9]*$" "${hits}"
}

# -- the host sweep: --all, on a daemon made of stubs ------------------------------
#
# --all is the CLI's only path that reaches for a docker daemon, so everything below
# shadows two binaries and nothing else: a file-local docker stub, because the shipped
# tests/bats/tool_stubs/docker answers `docker compose ps` and cannot carry the four
# tab-separated columns workspace_rows parses, and the shipped
# tests/bats/tool_stubs/timeout, because stack_timeout execs timeout(1) itself. No test
# here asks the host's docker, nor the network, nor a live stack: every listing, exec
# and daemon error is canned by the very test that asserts on it.
#
# The container-side profile is real bytes rather than a canned string. The stub hands
# read_profile's in-container `cat` a HOME of ${STUB_EXEC_HOME_DIR}/<container>, so the
# fixtures the single-profile tests already write with write_profile are what each
# container "has" on disk, and a container with no such file fails the way a workspace
# whose boot render never ran fails - which is why the no-profile row needs no stub of
# its own.

# SWEEP_TAB is the column separator workspace_rows emits. A literal tab inside a
# fixture line is invisible to whoever reads this file next, so every row is built
# from this instead.
SWEEP_TAB=$'\t'

# write_docker_stub <path> - the two verbs the sweep issues, and nothing else. Every
# argv is appended tab-separated to ${STUB_LOG}/docker, so a test can hold the CLI to
# the exact `docker ps` filter and format rather than to a result that happens to look
# right. `ps` prints ${STUB_PS_OUT} verbatim on stdout and ${STUB_PS_ERR:-} on stderr,
# which is how a test puts a `sudo docker` notice on the stream the sweep deliberately
# keeps off its answer, and exits ${STUB_PS_RC:-0}. `version` exits
# ${STUB_VERSION_RC:-0}; `exec` refuses any form but
# `exec <container> sh -c <script> sh` - the one form read_profile issues - with exit
# 9, so a rewrite of that call site lands as a failure here instead of as a silently
# canned profile. Otherwise it runs that script for real, on this host's PATH, under
# the container's own fixture HOME.
write_docker_stub() {
  local path="${1}"
  cat >"${path}" <<'STUB'
#!/usr/bin/env bash
{
  printf 'docker'
  for a in "$@"; do printf '\t%s' "${a}"; done
  printf '\n'
} >>"${STUB_LOG}/docker"
cmd="${1:-}"
shift || true
case "${cmd}" in
  version) exit "${STUB_VERSION_RC:-0}" ;;
  ps)
    if [ -n "${STUB_PS_OUT:-}" ]; then printf '%s\n' "${STUB_PS_OUT}"; fi
    if [ -n "${STUB_PS_ERR:-}" ]; then printf '%s\n' "${STUB_PS_ERR}" >&2; fi
    exit "${STUB_PS_RC:-0}"
    ;;
  exec)
    if [ "${1:-}" = "--" ]; then shift; fi
    container="${1:-}"
    shift || true
    if [ "${1:-}" != "sh" ] || [ "${2:-}" != "-c" ]; then
      printf 'stub docker: unexpected exec form: %s\n' "$*" >&2
      exit 9
    fi
    script="${3}"
    shift 3
    if [ "${1:-}" = "sh" ]; then shift; fi
    if [ "${STUB_EXEC_RC:-0}" != "0" ]; then exit "${STUB_EXEC_RC}"; fi
    if [ -n "${STUB_EXEC_HOME_DIR:-}" ]; then
      HOME="${STUB_EXEC_HOME_DIR}/${container}" sh -c "${script}" sh "$@"
    else
      sh -c "${script}" sh "$@"
    fi
    ;;
  *) exit 0 ;;
esac
STUB
  chmod 755 "${path}"
}

# use_sweep_stubs - shadow docker and timeout on this test's PATH and open the farm of
# per-container homes. Called per sweep test and deliberately not from setup(): the
# single-profile tests below must keep a PATH of their own, and one of them proves the
# missing-docker refusal by taking the stub back off it.
use_sweep_stubs() {
  use_stubs timeout
  write_docker_stub "${BATS_TEST_TMPDIR?}/bin/docker"
  STUB_EXEC_HOME_DIR="${BATS_TEST_TMPDIR?}/container-homes"
  export STUB_EXEC_HOME_DIR
  mkdir -p "${STUB_EXEC_HOME_DIR}"
}

# sweep_row <workspace> <owner> <container> <state> - one docker ps row, no trailing
# newline, so rows are joined with $'\n' the way the daemon's own output is.
sweep_row() {
  printf '%s%s%s%s%s%s%s' "$1" "${SWEEP_TAB}" "$2" "${SWEEP_TAB}" "$3" "${SWEEP_TAB}" "$4"
}

# sweep_home <container> [width] [fleet] [marker] [lane] - the profile one container's
# boot render left behind, written by the suite's own write_profile so the sweep judges
# the very bytes the single-profile tests judge. No depth: judge_width reads none, and a
# fixture carries only what the verdict depends on. marker takes 0 for the profile no
# render reaches any more, and lane names the alias the writer family rides: the
# render's own agent-swarm by default, a session-pinned alias for the stale render this
# sweep exists to catch, and `-` for the table that was deleted whole.
sweep_home() {
  local container="$1" width="${2:-15}" fleet="${3:-15}" marker="${4:-1}" lane="${5:-agent-swarm}"
  local path="${STUB_EXEC_HOME_DIR?}/${container}/.grok/config.toml"
  mkdir -p "${path%/*}"
  write_profile "${path}" "${width}" "${fleet}" "${lane}" "${marker}" -
}

# sweep_home_raw <container> <content> - one container's profile exactly as its operator
# left it, with no helper shaping it, for the shapes write_profile cannot express: a
# table that was deleted whole, a header padded by hand.
sweep_home_raw() {
  local path="${STUB_EXEC_HOME_DIR?}/${1}/.grok/config.toml"
  mkdir -p "${path%/*}"
  write_raw_profile "${path}" "${2}"
}

# run_sweep <ps-out> [args...] - the host sweep, with this test's daemon listing. The
# two sentinels are unset and not merely emptied: host_guard reads either one as "this
# shell is a workspace, and its docker addresses its own sidecar", and the ambient
# environment of the very container this suite runs in carries one.
run_sweep() {
  local ps_out="$1"
  shift
  run env -u CODER_WORKSPACE_ID -u EVO_T1_DEVCONTAINER \
    HOME="${BATS_TEST_TMPDIR}" STUB_PS_OUT="${ps_out}" \
    bash "${SCRIPT}" --all "$@"
}

# sweep_stdout <ps-out> [args...] - only the sweep's stdout, which under --json has to
# be nothing but the per-workspace objects.
sweep_stdout() {
  local ps_out="$1"
  shift
  env -u CODER_WORKSPACE_ID -u EVO_T1_DEVCONTAINER \
    HOME="${BATS_TEST_TMPDIR}" STUB_PS_OUT="${ps_out}" \
    bash "${SCRIPT}" --all "$@" 2>/dev/null
}

# sweep_ps_argv - the one docker ps line the stub recorded, tab-separated as logged.
sweep_ps_argv() {
  awk -F'\t' '$2 == "ps" {print; exit}' "${STUB_LOG}/docker" 2>/dev/null || true
}

# sweep_exec_targets - the containers the sweep actually exec'd into, one per line.
# The sidecar read is a second exec of the same container back to back, so a name
# read twice collapses to one line: the set of containers read is what the
# assertions ask, not the call count.
sweep_exec_targets() {
  # The sweep passes `--` before the container so an option-looking label cannot
  # become a docker flag; the target is the field after it when it is there.
  awk -F'\t' '$2 == "exec" { print ($3 == "--" ? $4 : $3) }' "${STUB_LOG}/docker" 2>/dev/null | uniq || true
}

@test "subagent-check: --all sweeps two workspaces and prints the contract exactly" {
  local rows expected
  use_sweep_stubs
  sweep_home coder-alice-evo 15 15
  sweep_home coder-alice-narrow 4 7
  rows="$(sweep_row evo alice coder-alice-evo running)"$'\n'"$(sweep_row narrow alice coder-alice-narrow running)"

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  expected="$(printf '%s\n' \
    '' \
    '== subagent width sweep ==' \
    '-> evo (coder-alice-evo)' \
    "ok: max_concurrent = 15, the fleet's own width" \
    '-> narrow (coder-alice-narrow)' \
    'warning: max_concurrent = 4 is below the fleet width 7' \
    'note: coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=7, then build alice/narrow on that template version and restart it' \
    'summary: 1 ok, 1 warnings, 0 failed')"
  assert_eq "one section, one phase line and one verdict per workspace, then the summary" \
    "${expected}" "${output}"
  assert_not_match "the sweep never prints the five single-profile phases" \
    '^-> the (profile|width|lanes|depth|ceiling)$' "${output}"
  assert_not_match "and no sweep remedy offers --parameter as the action to run" \
    '--parameter grok_subagent_max_concurrent' "${output}"

  # The listing behind that printout, byte-exact, because every piece of it is
  # load-bearing: -a is what makes a stopped workspace enumerable at all, the label is
  # what finds workspaces across every compose project without resolving one from the
  # cwd, and the four columns are the ones the row parser splits on.
  local want
  want="$(printf 'docker\tps\t-a\t--filter\tlabel=coder.workspace_id\t--format\t{{.Label "coder.workspace_name"}}\t{{.Label "coder.owner"}}\t{{.Names}}\t{{.State}}')"
  assert_eq "one bounded docker ps, in the exact form the contract pins" \
    "${want}" "$(sweep_ps_argv)"
  assert_match "and every probe is bounded by timeout(1) with a kill-after" \
    '^timeout -k 2 20 docker ps ' "$(cat "${STUB_LOG}/timeout.log")"
}

@test "subagent-check: each offender's remedy carries that workspace's own fleet width" {
  local rows
  use_sweep_stubs
  # Two offenders rendered at two different widths is what makes this case bite: a
  # remedy that hard-coded the shipped 15 (or any other single number) can satisfy one
  # of these two lines and cannot satisfy both.
  sweep_home coder-alice-seven 4 7
  sweep_home coder-bob-eleven 6 11
  rows="$(sweep_row seven alice coder-alice-seven running)"$'\n'"$(sweep_row eleven bob coder-bob-eleven running)"

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  assert_eq "the seven-wide workspace is told to set seven" \
    'note: coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=7, then build alice/seven on that template version and restart it' \
    "$(printf '%s\n' "${output}" | grep '^note: .*then build alice/')"
  assert_eq "and the eleven-wide one is told to set eleven" \
    'note: coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=11, then build bob/eleven on that template version and restart it' \
    "$(printf '%s\n' "${output}" | grep '^note: .*then build bob/')"
  assert_not_match "no shipped default is relayed instead of the render's own number" \
    'grok_subagent_max_concurrent=15' "${output}"
  assert_match "both offenders, counted once each" 'summary: 0 ok, 2 warnings, 0 failed' "${output}"
}

@test "subagent-check: --all never judges the DinD sidecar the label also returns" {
  local rows
  use_sweep_stubs
  sweep_home coder-alice-evo 15 15
  # The sidecar carries coder.workspace_id too, so the daemon does enumerate it: the
  # exclusion is the sweep's own, on the container name, and nothing else can tell it
  # apart from a workspace. A judged sidecar would report a profile nobody renders and
  # order an update for a parameter no workspace owns.
  rows="$(sweep_row evo alice coder-alice-evo running)"$'\n'"$(sweep_row evo alice coder-alice-evo-dind-sidecar running)"

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  assert_eq "the sidecar gets no phase line and no verdict" \
    "$(printf '%s\n%s' '-> evo (coder-alice-evo)' "ok: max_concurrent = 15, the fleet's own width")" \
    "$(printf '%s\n' "${output}" | grep -E '^-> |^(ok|warning|note): ')"
  assert_eq "one workspace counted, nothing for the sidecar" \
    'summary: 1 ok, 0 warnings, 0 failed' "${output##*$'\n'}"
  assert_not_match "the sidecar name reaches neither a filter nor an exec" 'dind' \
    "$(cat "${STUB_LOG}/docker")"
  assert_eq "so exactly one container was read" "coder-alice-evo" "$(sweep_exec_targets)"
}

@test "subagent-check: --all reports a stopped container once and never execs into it" {
  local rows
  use_sweep_stubs
  rows="$(sweep_row down alice coder-alice-down exited)"

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  assert_eq "the stopped row is exactly the contract's one line" \
    'warning: coder-alice-down is stopped (exited) - its profile is unreachable and its width comes from the stored parameter' \
    "$(printf '%s\n' "${output}" | grep '^warning: ')"
  assert_eq "and it is counted exactly once" "1" \
    "$(printf '%s\n' "${output}" | grep -c '^warning: coder-alice-down')"
  assert_eq "one warning, no ok, no failure" 'summary: 0 ok, 1 warnings, 0 failed' \
    "${output##*$'\n'}"
  assert_eq "a stopped container is never exec'd into" "" "$(sweep_exec_targets)"
}

@test "subagent-check: --all prices a row's stripped echo against the sidecar it parked" {
  # The sweep reads each container's sidecar with the same exec shape as its
  # profile, and the row is priced on it exactly where the single-profile run is:
  # an echo the CLI stripped is not a render that never wrote the line, and the
  # restart order is not printed for a workspace whose boot parked the figure.
  local rows
  use_sweep_stubs
  sweep_home coder-alice-evo 4 - 1
  printf '# fleet-width: 15\n' >"${STUB_EXEC_HOME_DIR}/coder-alice-evo/.grok/.fleet-width"
  rows="$(sweep_row evo alice coder-alice-evo running)"

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  assert_match "the row is priced against the sidecar's figure" \
    "warning: max_concurrent = 4 is below the fleet width 15" "${output}"
  assert_not_match "and the row is not called predating the render" \
    "this profile predates it" "${output}"
  assert_match "the remedy carries the sidecar's figure and the row's own target" \
    'note: coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=15, then build alice/evo on that template version and restart it' \
    "${output}"
  assert_eq "the row is counted as the one warning it is" \
    'summary: 0 ok, 1 warnings, 0 failed' "${output##*$'\n'}"
  assert_eq "one container was read, profile and sidecar together" \
    "coder-alice-evo" "$(sweep_exec_targets)"
}

@test "subagent-check: --all names the in-container sidecar path on an over-fleet row" {
  # The per-row sidecar read lands in a host scratch file the row removes, so the
  # wording must name the in-container path the operator can go look at, not the
  # scratch path that no longer exists.
  local rows
  use_sweep_stubs
  sweep_home coder-alice-evo 20 - 1
  printf '# fleet-width: 15\n' >"${STUB_EXEC_HOME_DIR}/coder-alice-evo/.grok/.fleet-width"
  rows="$(sweep_row evo alice coder-alice-evo running)"

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  assert_eq "the over-fleet row is priced on the sidecar and names its in-container path" \
    "warning: max_concurrent = 20 is above the fleet width 15 (the fleet-width sidecar ${STUB_EXEC_HOME_DIR}/coder-alice-evo/.grok/.fleet-width that boot parked) - past the fleet's streams the extra spawns queue in LiteLLM" \
    "$(printf '%s\n' "${output}" | grep '^warning: ')"
  assert_not_match "the wording never names a host scratch file the row already removed" \
    'subagent-check\.[0-9]' "${output}"
  assert_eq "the row is counted as the one warning it is" \
    'summary: 0 ok, 1 warnings, 0 failed' "${output##*$'\n'}"
}

@test "subagent-check: --all refuses to sweep from inside a workspace or the dev container" {
  local rows
  use_sweep_stubs
  sweep_home coder-alice-evo 15 15
  rows="$(sweep_row evo alice coder-alice-evo running)"

  # Both sentinels mean the same thing here: this shell's docker addresses its own
  # sidecar, so a sweep would judge one container and call it the fleet.
  run env -u EVO_T1_DEVCONTAINER CODER_WORKSPACE_ID=1 \
    HOME="${BATS_TEST_TMPDIR}" STUB_PS_OUT="${rows}" bash "${SCRIPT}" --all
  [ "${status}" -eq 1 ]
  assert_eq "the refusal says where the run belongs" \
    "error: subagent-check --all is a stack-host run: this shell's docker addresses its own sidecar" \
    "$(printf '%s\n' "${output}" | grep '^error: ')"
  assert_not_match "and it refuses before it prints a section or calls anything" '--== subagent width sweep ==' \
    "${output}"

  run env -u CODER_WORKSPACE_ID HOME="${BATS_TEST_TMPDIR}" EVO_T1_DEVCONTAINER=1 \
    STUB_PS_OUT="${rows}" bash "${SCRIPT}" --all
  [ "${status}" -eq 1 ]
  assert_match "the contributor dev container is refused the same way" \
    'subagent-check --all is a stack-host run' "${output}"

  assert_eq "neither refusal listed a single container" "" "$(cat "${STUB_LOG}/docker" 2>/dev/null || true)"
}

@test "subagent-check: --all on an empty daemon is a note and a clean exit" {
  use_sweep_stubs

  run_sweep ""
  [ "${status}" -eq 0 ]
  assert_eq "a host with no workspaces says so, and stops" \
    'note: no workspace containers on this daemon - nothing to sweep' \
    "$(printf '%s\n' "${output}" | grep '^note: ')"
  assert_eq "and the summary carries three zeros" 'summary: 0 ok, 0 warnings, 0 failed' \
    "${output##*$'\n'}"
  assert_eq "an empty listing is not a failure" "0" "${status}"
  assert_eq "the listing was asked for, and nothing else" "1" \
    "$(awk -F'\t' '$2 == "ps"' "${STUB_LOG}/docker" | grep -c .)"
  assert_eq "so nothing was exec'd" "" "$(sweep_exec_targets)"
}

@test "subagent-check: --all with --config is a usage error on either ordering" {
  use_sweep_stubs

  run env -u CODER_WORKSPACE_ID -u EVO_T1_DEVCONTAINER HOME="${BATS_TEST_TMPDIR}" \
    bash "${SCRIPT}" --all --config "${BATS_TEST_TMPDIR}/x.toml"
  [ "${status}" -eq 2 ]
  assert_match "it says why the two cannot describe one run" \
    'error: --all judges every workspace, not one path' "${output}"
  assert_match "with the block beside it, where a human reads it" \
    'usage: bazelisk run //scripts:subagent-check' "${output}"

  # Same refusal, flag order reversed: the parser judges the pair after the loop, so a
  # --config that arrives second is refused exactly as the first one is.
  local stdout rc=0
  stdout="$(env -u CODER_WORKSPACE_ID -u EVO_T1_DEVCONTAINER HOME="${BATS_TEST_TMPDIR}" \
    bash "${SCRIPT}" --config "${BATS_TEST_TMPDIR}/x.toml" --all 2>/dev/null)" || rc=$?
  assert_eq "the reversed order is refused with its own code" "2" "${rc}"
  assert_eq "and stdout carries no prose for a parser to trip over" "" "${stdout}"
  assert_eq "a refused sweep never reached the daemon" "" "$(cat "${STUB_LOG}/docker" 2>/dev/null || true)"
}

@test "subagent-check: --all --json is one flat object per workspace and nothing beside it" {
  local rows stdout lines keys shape line rc=0
  use_sweep_stubs
  sweep_home coder-alice-evo 15 15
  sweep_home coder-alice-narrow 4 7
  mkdir -p "${STUB_EXEC_HOME_DIR}/coder-carol-gone"
  rows="$(sweep_row evo alice coder-alice-evo running)"$'\n'
  rows="${rows}$(sweep_row narrow alice coder-alice-narrow running)"$'\n'
  rows="${rows}$(sweep_row gone carol coder-carol-gone exited)"

  stdout="$(sweep_stdout "${rows}" --json)" || true
  while IFS= read -r line; do
    if [ -n "${line}" ]; then
      printf '%s\n' "${line}" | python3 -m json.tool >/dev/null || rc=$?
    fi
  done <<<"${stdout}"
  assert_eq "every line is one object a parser accepts" "0" "${rc}"
  lines="$(printf '%s\n' "${stdout}" | grep -c .)"
  assert_eq "one object per workspace, one per line, and nothing else" "3" "${lines}"
  assert_not_match "no section heading leaked onto the machine channel" '^==' "${stdout}"
  assert_not_match "no phase line did either" '^-> ' "${stdout}"
  assert_not_match "nor a verdict" '^(ok|warning|note): ' "${stdout}"
  assert_not_match "nor the summary" '^summary: ' "${stdout}"

  keys="$(printf '%s\n' "${stdout}" | python3 -c '
import json, sys
for line in sys.stdin:
    line = line.strip()
    if line:
        d = json.loads(line)
        flat = all(not isinstance(v, (dict, list)) for v in d.values())
        print(",".join(d.keys()) + "|" + str(flat))')"
  assert_eq "every object is flat and carries the nine keys in the pinned order" \
    "$(printf '%s\n' \
      'workspace,owner,container,running,max_concurrent,fleet_width,fleet_width_derived,verdict,remedy|True' \
      'workspace,owner,container,running,max_concurrent,fleet_width,fleet_width_derived,verdict,remedy|True' \
      'workspace,owner,container,running,max_concurrent,fleet_width,fleet_width_derived,verdict,remedy|True')" \
    "${keys}"

  shape="$(printf '%s\n' "${stdout}" | python3 -c '
import json, sys
for line in sys.stdin:
    line = line.strip()
    if line:
        d = json.loads(line)
        print("%s|%s|%s|%s|%s|%s|%s" % (
            d["workspace"], d["owner"], d["container"],
            "%s:%s" % (d["running"], type(d["running"]).__name__),
            d["max_concurrent"], d["fleet_width"], d["verdict"]))')"
  assert_eq "running is a JSON boolean, the widths are numbers, the verdict is the word" \
    "$(printf '%s\n' \
      'evo|alice|coder-alice-evo|True:bool|15|15|ok' \
      'narrow|alice|coder-alice-narrow|True:bool|4|7|warning' \
      'gone|carol|coder-carol-gone|False:bool|None|None|warning')" \
    "${shape}"
  assert_match "the below-width object carries the very command the prose printed" \
    '"remedy":"coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=7, then build alice/narrow on that template version and restart it"' "${stdout}"
  assert_eq "and an object with nothing to fix carries null, not an empty string" \
    "2" "$(printf '%s\n' "${stdout}" | grep -c '"remedy":null')"
  assert_eq "the width a stopped container never yielded is null, not zero and not the stored guess" \
    "1" "$(printf '%s\n' "${stdout}" | grep -c '"max_concurrent":null')"
  assert_eq "and its ceiling is null with it" \
    "1" "$(printf '%s\n' "${stdout}" | grep -c '"fleet_width":null')"

  # The prose the object cannot carry - the remedy text and the counts - still has to
  # reach a human, so it goes to stderr rather than vanishing.
  local errf="${BATS_TEST_TMPDIR}/sweep.err" rc=0
  env -u CODER_WORKSPACE_ID -u EVO_T1_DEVCONTAINER HOME="${BATS_TEST_TMPDIR}" \
    STUB_PS_OUT="${rows}" bash "${SCRIPT}" --all --json 2>"${errf}" >/dev/null || rc=$?
  assert_eq "a warning is not a failure without --strict" "0" "${rc}"
  assert_contains_file "the section heading went to stderr" "${errf}" '== subagent width sweep =='
  assert_contains_file "the phase line went to stderr" "${errf}" \
    '\-> narrow \(coder-alice-narrow\)'
  assert_contains_file "and so did the counts" "${errf}" 'summary: 1 ok, 2 warnings, 0 failed'
}

@test "subagent-check: --all calls a container with no profile an unrendered boot" {
  local rows
  use_sweep_stubs
  # The home farm exists but holds no .grok/config.toml, which is the state the stub's
  # real in-container cat answers with a non-zero exit, not a canned one.
  mkdir -p "${STUB_EXEC_HOME_DIR}/coder-alice-fresh"
  rows="$(sweep_row fresh alice coder-alice-fresh running)"

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  assert_eq "it names the path inside the container and what is missing" \
    'warning: no profile at /home/coder/.grok/config.toml in coder-alice-fresh - the boot render has not run' \
    "$(printf '%s\n' "${output}" | grep '^warning: ')"
  assert_eq "counted once, as a warning" 'summary: 0 ok, 1 warnings, 0 failed' \
    "${output##*$'\n'}"
  assert_not_match "a file that is not there is not called unmanaged" 'carries neither stack marker' \
    "${output}"
  assert_not_match "and no restart is ordered for a boot that never ran" 'restart the workspace' \
    "${output}"
}

@test "subagent-check: --all calls a lost width line a hand edit, and does not order a restart" {
  local rows
  use_sweep_stubs
  sweep_home coder-alice-lost - 15
  rows="$(sweep_row lost alice coder-alice-lost running)"

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  assert_eq "the table is there and the line is not, which no restart undoes" \
    "warning: the [subagents] table carries no 'max_concurrent' line - a hand edit, which no restart undoes" \
    "$(printf '%s\n' "${output}" | grep '^warning: ')"
  assert_not_match "and an operator is not sent off for a restart that cannot fix it" \
    'restart the workspace' "${output}"
  assert_eq "its own count" 'summary: 0 ok, 1 warnings, 0 failed' "${output##*$'\n'}"
}

@test "subagent-check: --all sends a profile with no [subagents] table to a restart" {
  local rows
  use_sweep_stubs
  # The other half of the pair above: a profile the render never wrote at all, told
  # apart from the hand edit by the header alone, and answered with the opposite order.
  sweep_home_raw coder-alice-notable '# managed-by: evo-t1-coder-stack
[litellm]
max_concurrent = 4
'
  rows="$(sweep_row notable alice coder-alice-notable running)"

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  assert_eq "a profile the render never wrote wants the render back" \
    "warning: no 'max_concurrent' line - this profile has no [subagents] table; restart the workspace to re-materialize" \
    "$(printf '%s\n' "${output}" | grep '^warning: ')"
  assert_not_match "and it is not called a hand edit" 'hand edit' "${output}"
  assert_eq "its own count" 'summary: 0 ok, 1 warnings, 0 failed' "${output##*$'\n'}"
}

@test "subagent-check: --all warns about a missing marker where one profile fails on it" {
  local rows cfg
  use_sweep_stubs
  sweep_home coder-alice-foreign 15 15 0
  rows="$(sweep_row foreign alice coder-alice-foreign running)"

  run_sweep "${rows}"
  # The contrast is the finding, so it is asserted from both paths below. The
  # single-profile path calls an unowned file a failure, because it can name the path an
  # operator has to go fix; the sweep judges a container it cannot point anyone at, so
  # the same finding leaves as a warning and the run stays clean.
  [ "${status}" -eq 0 ]
  assert_eq "the sweep's verdict names the container, not a path" \
    'warning: coder-alice-foreign carries neither stack marker' \
    "$(printf '%s\n' "${output}" | grep '^warning: ')"
  assert_eq "counted as a warning, not a failure" 'summary: 0 ok, 1 warnings, 0 failed' \
    "${output##*$'\n'}"
  assert_not_match "nothing is recorded as a failure by the sweep" 'error: ' "${output}"
  assert_not_match "and no width is claimed for a file the render never reaches" \
    'max_concurrent = 15' "${output}"

  # The same profile shape through the single-profile path: there the identical finding
  # is a failure with its own exit code, which is what the two paths disagree on.
  cfg="${BATS_TEST_TMPDIR}/foreign.toml"
  write_profile "${cfg}" 15 15 agent-swarm 0 2
  run_check "${cfg}"
  [ "${status}" -eq 1 ]
  assert_match "the single-profile path fails on the same missing marker" \
    "error: ${cfg} carries neither stack marker" "${output}"
  assert_match "and counts it as a failure, not a warning" '0 warnings, 1 failed' "${output}"
}

@test "subagent-check: --all says so when the render never wrote the fleet-width line" {
  local rows
  use_sweep_stubs
  sweep_home coder-alice-nofleet 4 -
  rows="$(sweep_row nofleet alice coder-alice-nofleet running)"

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  assert_eq "the ceiling is missing, which is a pre-render profile" \
    "warning: no '# fleet-width:' line above max_concurrent - this profile predates it; restart the workspace to re-materialize" \
    "$(printf '%s\n' "${output}" | grep '^warning: ')"
  assert_not_match "a width is not compared against nothing" 'is below the fleet width' "${output}"
  assert_not_match "and no remedy is printed for a number nobody chose" 'coder templates push' "${output}"
  assert_eq "its own count" 'summary: 0 ok, 1 warnings, 0 failed' "${output##*$'\n'}"
}

@test "subagent-check: --all carries the derived figure and the remedy on the row that needs both" {
  # The row this CLI exists to surface is the one whose render no longer describes the
  # fleet, and it used to reach the machine channel with no derived figure at all - an
  # error naming a number no reader could see - with remedy null on the one row that
  # has a one-command fix. Both fields are pinned here on the two shapes of that row:
  # the comment that claims more than the fleet holds, and the comment that names no
  # number. The prose has to carry the same command the object does, or the operator
  # reading stdout and the one reading --json are handed different fixes.
  local rows stdout
  use_sweep_stubs
  local proxy="${BATS_TEST_TMPDIR}/sweep-stale-proxy.yaml"
  local recipe="${BATS_TEST_TMPDIR}/sweep-stale-recipe.sh"
  write_proxy "${proxy}" 2
  write_recipe "${recipe}" 5
  export LITELLM_CONFIG="${proxy}" SPARK_RECIPE="${recipe}"

  sweep_home coder-alice-stale 10 15
  rows="$(sweep_row stale alice coder-alice-stale running)"
  stdout="$(sweep_stdout "${rows}" --json)" || true
  assert_eq "the object carries the comment's figure, the fleet's own, and the command" \
    '{"workspace":"stale","owner":"alice","container":"coder-alice-stale","running":true,"max_concurrent":10,"fleet_width":15,"fleet_width_derived":10,"verdict":"error","remedy":"coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=10, then build alice/stale on that template version and restart it"}' \
    "${stdout}"
  # Three greps, not one alternation: the gate reads these patterns in basic dialect,
  # where a bare `|` is a literal bar and a one-line count would silently be zero. The
  # error verdict rides stderr, as every fail_item does, so this reads the run whole.
  local n_ok=0 n_warn=0 n_fail=0
  run_sweep "${rows}"
  n_ok="$(printf '%s\n' "${output}" | grep -c '^ok: ' || true)"
  n_warn="$(printf '%s\n' "${output}" | grep -c '^warning: ' || true)"
  n_fail="$(printf '%s\n' "${output}" | grep -c '^error: ' || true)"
  assert_match "the prose prints the very command the object carries" \
    'note: coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=10, then build alice/stale on that template version and restart it' "${output}"
  assert_eq "and one verdict line, which is the sweep's own contract" "1" \
    "$((n_ok + n_warn + n_fail))"
  assert_eq "the row closes the sweep on its one failure" \
    'summary: 0 ok, 0 warnings, 1 failed' \
    "$(printf '%s\n' "${output}" | grep '^summary: ')"

  # The comment that names no number, which used to close as a profile predating its
  # own render: same row shape, same two fields filled in.
  sweep_home_raw coder-bob-ten "$(printf '# managed-by: evo-t1-coder-stack\n[subagents]\nenabled = true\n# fleet-width: ten\nmax_concurrent = 15\n')"
  rows="$(sweep_row ten bob coder-bob-ten running)"
  stdout="$(sweep_stdout "${rows}" --json)" || true
  assert_eq "the unreadable comment's row carries them too" \
    '{"workspace":"ten","owner":"bob","container":"coder-bob-ten","running":true,"max_concurrent":15,"fleet_width":null,"fleet_width_derived":10,"verdict":"error","remedy":"coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=10, then build bob/ten on that template version and restart it"}' \
    "${stdout}"
  unset LITELLM_CONFIG SPARK_RECIPE
}

@test "subagent-check: --all counts an above-fleet width as its warning" {
  # The sweep and the single-profile run have to call one number the same thing,
  # and the single-profile path counts an above-fleet width as a finding: it is
  # where the extra spawns queue in LiteLLM. Counting it with the oks let a
  # workspace wider than every stream the fleet holds close a sweep clean.
  local rows
  use_sweep_stubs
  sweep_home coder-alice-wide 20 15
  rows="$(sweep_row wide alice coder-alice-wide running)"

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  assert_eq "the finding names both numbers and says where the extra spawns go" \
    "warning: max_concurrent = 20 is above the fleet width 15 (the '# fleet-width:' line this render wrote) - past the fleet's streams the extra spawns queue in LiteLLM" \
    "$(printf '%s\n' "${output}" | grep '^warning: ')"
  assert_eq "and it is counted as the warning it is" \
    'summary: 0 ok, 1 warnings, 0 failed' "${output##*$'\n'}"
  assert_not_match "above the fleet is no longer the free note" \
    'note: max_concurrent = 20' "${output}"

  run_sweep "${rows}" --strict
  assert_eq "--strict promotes it on the sweep too" "1" "${status}"
  assert_eq "with the row's own verdict carrying that" \
    'summary: 0 ok, 0 warnings, 1 failed' "$(printf '%s\n' "${output}" | grep '^summary: ')"
}

@test "subagent-check: --all judge_lanes fails the pinned writer render the stack's own default rules out" {
  # The row this sweep exists to catch: a file the stack owns whose writer keys
  # still name a session-pinned alias past one box's PARALLEL. It used to close a
  # sweep on the width's ok while every writer queued behind one box; the
  # single-profile lanes phase has failed this exact file since, and the two
  # channels have to fail it together.
  local rows recipe json
  use_sweep_stubs
  recipe="${BATS_TEST_TMPDIR}/recipe"
  write_recipe "${recipe}" 8
  export SPARK_RECIPE="${recipe}"
  sweep_home coder-alice-pinned 15 15 1 agent
  rows="$(sweep_row pinned alice coder-alice-pinned running)"

  run_sweep "${rows}"
  [ "${status}" -eq 1 ]
  assert_match "the writer set queues behind one box, in the lanes phase's own words" \
    "error: writers ride agent \(general-purpose implementer documenter tester\) - general-purpose implementer documenter tester ride a session-pinned alias, so one box.s PARALLEL 8 is their width - max_concurrent = 15 cannot be reached: every writer key names a session-pinned alias, so the writer set queues behind the one box that session id resolves to; --var grok_subagents_lane=agent-swarm puts a fan-out on every box, and agent-swarm is what the render writes by default" \
    "${output}"
  assert_match "and the row carries the re-push that lifts the pin, named for this workspace" \
    "note: coder templates push <template> --directory templates/workspace --yes --var grok_subagents_lane=agent-swarm, then build alice/pinned on that template version and restart it" \
    "${output}"
  assert_eq "its own count" 'summary: 1 ok, 0 warnings, 1 failed' "$(printf '%s\n' "${output}" | grep '^summary: ')"

  json="$(sweep_stdout "${rows}" --json)" || true
  assert_match "the machine channel carries the fault, not the width's ok" \
    '"verdict":"error"' "${json}"
  assert_match "and the remedy field carries the same re-push the prose note prints" \
    "grok_subagents_lane=agent-swarm, then build alice/pinned" "${json}"
}

@test "subagent-check: --all warns the pinned writer render a deliberate rollback keeps" {
  # The same file under a hand-narrowed width: 4 of the box's 8 streams are
  # reachable, so the pin is a choice this profile can live with and the row
  # warns instead of failing - the severity the single-profile path gives the
  # same state, carried onto the sweep.
  local rows recipe
  use_sweep_stubs
  recipe="${BATS_TEST_TMPDIR}/recipe"
  write_recipe "${recipe}" 8
  export SPARK_RECIPE="${recipe}"
  sweep_home coder-alice-throttled 4 4 1 agent
  rows="$(sweep_row throttled alice coder-alice-throttled running)"

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  assert_match "the width inside the one box keeps the finding a warning" \
    "warning: writers ride agent \(general-purpose implementer documenter tester\) - general-purpose implementer documenter tester ride a session-pinned alias, so one box.s PARALLEL 8 is their width" \
    "${output}"
  assert_eq "its own count" 'summary: 1 ok, 1 warnings, 0 failed' "${output##*$'\n'}"
}

@test "subagent-check: --all does not double-report a pinned render the marker line already refused" {
  # An unowned file is the operator's own: judge_width has already refused it for
  # the marker, and judge_lanes says nothing over that - the same contrast the
  # missing-marker test above draws for a clean render, with the pin that would
  # otherwise earn an error held out of the file no render owns.
  local rows
  use_sweep_stubs
  sweep_home coder-bob-unowned 15 15 0 agent
  rows="$(sweep_row unowned bob coder-bob-unowned running)"

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  assert_eq "the marker line is the whole finding for a file no render owns" \
    "warning: coder-bob-unowned carries neither stack marker" \
    "$(printf '%s\n' "${output}" | grep '^warning: ')"
  assert_not_match "and the lane verdict does not print over it" \
    'writers ride' "${output}"
  assert_eq "its own count" 'summary: 0 ok, 1 warnings, 0 failed' "${output##*$'\n'}"
}

@test "subagent-check: --all warns the render that wrote the table but never the lane pins" {
  # The half-state between the two restart orders: the [subagents] table stands,
  # so the width verdict is the render's own, and the models block is what is
  # missing - one finding for the pins, not a second restart order for the file.
  local rows
  use_sweep_stubs
  sweep_home coder-alice-unpinned 15 15 1 -
  rows="$(sweep_row unpinned alice coder-alice-unpinned running)"

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  assert_eq "the width verdict stands and the lane pins are the missing finding" \
    "warning: no [subagents.models] table in coder-alice-unpinned - the render never wrote the lane pins, so every subagent rides the parent's own model; restart the workspace to re-materialize" \
    "$(printf '%s\n' "${output}" | grep '^warning: ')"
  assert_eq "its own count" 'summary: 1 ok, 1 warnings, 0 failed' "${output##*$'\n'}"
}

@test "subagent-check: --all says the daemon is unreachable when the listing fails" {
  local rows
  use_sweep_stubs
  rows="$(sweep_row evo alice coder-alice-evo running)"
  export STUB_PS_RC=1

  run_sweep "${rows}"
  [ "${status}" -eq 1 ]
  assert_eq "one error names the question an operator can actually answer" \
    'error: cannot list containers - is the docker daemon reachable from this host?' \
    "$(printf '%s\n' "${output}" | grep '^error: ')"
  # die, not fail_item: a run that never got a listing has no rows to count, and a
  # summary would read as a fleet this sweep had actually looked at.
  assert_not_match "no summary stands where the rows should be" 'summary: ' "${output}"
  assert_not_match "and no verdict is invented for a daemon that never answered" '^-> ' "${output}"
}

@test "subagent-check: --all refuses a host with no docker CLI instead of reporting an empty fleet" {
  local stripped rows
  use_sweep_stubs
  sweep_home coder-alice-evo 15 15
  rows="$(sweep_row evo alice coder-alice-evo running)"
  # The stub is on PATH, so "no docker" has to mean a PATH with the stub's directory
  # and every other directory holding a docker taken out of it.
  if ! stripped="$(path_without_exe docker)"; then
    skip "no usable PATH is left without docker, so the missing-CLI branch cannot be reached"
  fi

  run env -u CODER_WORKSPACE_ID -u EVO_T1_DEVCONTAINER PATH="${stripped}" \
    HOME="${BATS_TEST_TMPDIR}" STUB_PS_OUT="${rows}" bash "${SCRIPT}" --all
  [ "${status}" -eq 1 ]
  assert_eq "it says what is missing and where" \
    'error: cannot list workspace containers - the docker CLI is not on this host' \
    "$(printf '%s\n' "${output}" | grep '^error: ')"
  assert_not_match "an absent CLI is not reported as a clean fleet" 'nothing to sweep' "${output}"
  assert_not_match "and no empty summary stands in for a sweep" 'summary: ' "${output}"
}

@test "subagent-check: --all --strict fails a narrow sweep on the very same counts" {
  local rows plain strict_plain
  use_sweep_stubs
  sweep_home coder-alice-narrow 4 15
  rows="$(sweep_row narrow alice coder-alice-narrow running)"

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  plain="${output##*$'\n'}"
  assert_eq "a narrow fleet is a warning the operator can walk away from" \
    'summary: 0 ok, 1 warnings, 0 failed' "${plain}"

  run_sweep "${rows}" --strict
  [ "${status}" -eq 1 ]
  strict_plain="${output##*$'\n'}"
  assert_eq "and a gate can fail on it, with no recounting" "${plain}" "${strict_plain}"
  assert_match "the warning itself is unchanged by the flag" \
    'warning: max_concurrent = 4 is below the fleet width 15' "${output}"

  # A sweep with nothing to warn about is clean under --strict too: the flag promotes
  # warnings, it does not demand a finding.
  sweep_home coder-alice-evo 15 15
  run_sweep "$(sweep_row evo alice coder-alice-evo running)" --strict
  [ "${status}" -eq 0 ]
  assert_match "the clean fleet stays clean" 'summary: 1 ok, 0 warnings, 0 failed' "${output}"
}

@test "subagent-check: --all absent still prints the six phases and never the daemon" {
  local cfg
  use_sweep_stubs
  cfg="${BATS_TEST_TMPDIR}/solo.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the single-profile report is byte-for-byte the report it was" \
    '== subagent slots ==' "${output}"
  assert_eq "all six phases, in order" \
    "$(printf '%s\n' '-> the profile' '-> the width' '-> the wave' '-> the lanes' '-> the depth' \
      '-> the ceiling')" \
    "$(printf '%s\n' "${output}" | grep '^-> ')"
  assert_not_match "the sweep section never prints without its flag" 'subagent width sweep' "${output}"
  assert_not_match "nor one of its per-container phase lines" '^-> .*\(coder-' "${output}"
  assert_not_match "nor one of its verdicts, which name a container" 'warning: coder-' "${output}"
  assert_eq "the default path asked the stubbed daemon for nothing" "" \
    "$(cat "${STUB_LOG}/docker" 2>/dev/null || true)"
}

@test "subagent-check: --all keeps the container when the owner label is absent" {
  local rows
  use_sweep_stubs
  # The home exists and is a perfectly ordinary below-width profile: the only oddity
  # in this row is an empty owner column, which is how docker prints a container whose
  # coder.owner label is absent. Tab is IFS whitespace, so the old
  # `IFS=$'\t' read -r workspace owner container state` collapsed the two tabs that
  # sit side by side here, shifted every later column left, and had the sweep exec a
  # container named after the state column while reporting the real one as missing.
  sweep_home c-noowner 4 7
  rows="$(sweep_row wno '' c-noowner running)"

  # --json is what makes the owner visible as a field rather than as prose, and the
  # prose still rides stderr in the same run, so one run answers both channels and
  # leaves exactly one exec behind to check.
  run_sweep "${rows}" --json
  [ "${status}" -eq 0 ]
  assert_eq "the empty owner is its own column and shifts nothing" \
    "$(printf '%s\n%s\n%s' \
      '-> wno (c-noowner)' \
      'warning: max_concurrent = 4 is below the fleet width 7' \
      'note: no coder.owner label on c-noowner - run coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=7, then build <owner>/wno on that template version and restart it')" \
    "$(printf '%s\n' "${output}" | grep -E '^-> |^(warning|note): ')"
  # The row keeps its verdict and its count, and both channels leave the target as a
  # placeholder: `coder build /wno` names no workspace, so an object that carried it
  # would hand the operator a command that cannot run. The prose says which label is
  # missing, which is the one thing the placeholder alone cannot say.
  assert_eq "the object reports the owner as the empty value it is" \
    '{"workspace":"wno","owner":"","container":"c-noowner","running":true,"max_concurrent":4,"fleet_width":7,"fleet_width_derived":null,"verdict":"warning","remedy":null}' \
    "$(printf '%s\n' "${output}" | grep '^{')"
  assert_not_match "and no unrunnable target reaches either channel" \
    'coder build /wno' "${output}"
  assert_eq "and the sweep read that container, not the state column" \
    "c-noowner" "$(sweep_exec_targets)"
  assert_eq "the state word never became a container name" "0" \
    "$(awk -F'\t' '$2 == "exec"' "${STUB_LOG}/docker" | grep -c running || true)"
  assert_eq "counted once" 'summary: 0 ok, 1 warnings, 0 failed' "${output##*$'\n'}"
}

@test "subagent-check: --all keeps an owner carrying a quote or a backslash valid JSON" {
  local rows stdout line rc=0 parsed
  use_sweep_stubs
  # Both offenders are below fleet, so each carries a remedy, and the remedy is the
  # one field the sweep assembles out of label text by hand before quoting it. An
  # owner that closes its own string there takes the whole object down with it, so
  # both of the characters json_escape exists for are in play on the same run.
  sweep_home coder-alice-quote 4 7
  sweep_home coder-bside-backslash 6 11
  rows="$(sweep_row narrow 'al"ice' coder-alice-quote running)"$'\n'
  rows="${rows}$(sweep_row bsided 'al\ice' coder-bside-backslash running)"

  stdout="$(sweep_stdout "${rows}" --json)" || true
  while IFS= read -r line; do
    if [ -n "${line}" ]; then
      printf '%s\n' "${line}" | python3 -m json.tool >/dev/null || rc=$?
    fi
  done <<<"${stdout}"
  assert_eq "every line is still one object a parser accepts" "0" "${rc}"
  assert_eq "one object per offender, neither lost to a stray quote" "2" \
    "$(printf '%s\n' "${stdout}" | grep -c .)"
  assert_eq "the bytes on the wire carry the escapes, so no string closes early" \
    "$(printf '%s\n%s' \
      '{"workspace":"narrow","owner":"al\"ice","container":"coder-alice-quote","running":true,"max_concurrent":4,"fleet_width":7,"fleet_width_derived":null,"verdict":"warning","remedy":"coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=7, then build al\"ice/narrow on that template version and restart it"}' \
      '{"workspace":"bsided","owner":"al\\ice","container":"coder-bside-backslash","running":true,"max_concurrent":6,"fleet_width":11,"fleet_width_derived":null,"verdict":"warning","remedy":"coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=11, then build al\\ice/bsided on that template version and restart it"}')" \
    "$(printf '%s\n' "${stdout}")"
  # The round trip is the real question: an escape that survived onto the wire but
  # never came back would leave an operator with the wrong owner in the command they
  # are about to run.
  parsed="$(printf '%s\n' "${stdout}" | python3 -c '
import json, sys
for line in sys.stdin:
    line = line.strip()
    if line:
        d = json.loads(line)
        print("%s|%s" % (d["owner"], d["remedy"]))')"
  assert_eq "and each owner comes back exactly as the label wrote it, in the remedy too" \
    "$(printf '%s\n%s' \
      'al"ice|coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=7, then build al"ice/narrow on that template version and restart it' \
      'al\ice|coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=11, then build al\ice/bsided on that template version and restart it')" \
    "${parsed}"
}

@test "subagent-check: --all keeps a long remedy whole in the JSON channel" {
  local rows long_owner want json_line note remedy rc=0
  use_sweep_stubs
  # The remedy is the one field the sweep composes itself, and it is the one field
  # json_escape's 180 default was clipping: the prose note printed the whole command
  # while the object beside it carried the first 180 characters of it, so the two
  # channels disagreed about the thing the operator is meant to paste, and the pasted
  # one failed. An owner long enough to push the command past 180 is what makes that
  # disagreement loud; 200 characters of owner is what a real Coder owner name plus a
  # workspace name can reach.
  long_owner="o$(printf 'x%.0s' {1..200})"
  want="coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=7, then build ${long_owner}/evo on that template version and restart it"
  sweep_home coder-longowner-evo 4 7
  rows="$(sweep_row evo "${long_owner}" coder-longowner-evo running)"

  run_sweep "${rows}" --json
  [ "${status}" -eq 0 ]
  json_line="$(printf '%s\n' "${output}" | grep '^{')"
  note="$(printf '%s\n' "${output}" | grep '^note: ')"
  assert_eq "one object and one note, so the two lines compare like for like" "1" \
    "$(printf '%s\n' "${output}" | grep -c '^{')"

  printf '%s\n' "${json_line}" | python3 -m json.tool >/dev/null || rc=$?
  assert_eq "an uncut remedy does not take the object down with it" "0" "${rc}"
  remedy="$(printf '%s\n' "${json_line}" | python3 -c '
import json, sys
print(json.loads(sys.stdin.read())["remedy"])')"

  assert_eq "the object carries the command in full" "${want}" "${remedy}"
  assert_eq "so it is past the 180 the default clip would have stopped it at" "yes" \
    "$([ "${#remedy}" -gt 180 ] && echo yes || echo no)"
  assert_eq "and it still carries the --var the operator has to run" "yes" \
    "$([[ ${remedy} == *"--var grok_subagent_max_concurrent=7"* ]] && echo yes || echo no)"
  assert_eq "the two channels are one string: the JSON remedy is the prose note verbatim" \
    "${note#note: }" "${remedy}"
}

@test "subagent-check: --all calls a hung exec a container that did not answer, not an unrendered boot" {
  local rows
  use_sweep_stubs
  # Both profiles are there and readable: the only thing that goes wrong is the exec
  # never coming back. The stub's own STUB_EXEC_RC is the knob, and it exits before
  # the in-container cat runs, so the status the sweep reads is the cap biting the way
  # timeout(1) reports it. A hung container is not a workspace whose boot never
  # rendered, and ordering a restart for one burns a session chasing a render that
  # already ran. The cap is pinned per run so the seconds in the wording are this
  # caller's number rather than whatever the ambient environment happens to carry.
  sweep_home coder-alice-hang 15 15
  sweep_home coder-alice-killed 15 15
  rows="$(sweep_row hang alice coder-alice-hang running)"
  export STUB_EXEC_RC=124

  run env -u CODER_WORKSPACE_ID -u EVO_T1_DEVCONTAINER HOME="${BATS_TEST_TMPDIR}" \
    STUB_PS_OUT="${rows}" PROBE_TIMEOUT=7 bash "${SCRIPT}" --all
  [ "${status}" -eq 0 ]
  assert_eq "it says the container never answered, and bounds it by the caller's cap" \
    'warning: coder-alice-hang did not answer within 7s - the sweep cannot read its profile' \
    "$(printf '%s\n' "${output}" | grep '^warning: ')"
  assert_not_match "a container that hung is not called an unrendered boot" \
    'the boot render has not run' "${output}"
  assert_not_match "and no restart is ordered for a render that already ran" \
    'restart the workspace' "${output}"
  assert_eq "the profile read was bounded by the cap it just named, and the sidecar read was never issued for a row that did not answer" "1" \
    "$(grep -c '^timeout -k 2 7 docker exec -- coder-alice-hang ' "${STUB_LOG}/timeout.log" || true)"
  assert_eq "counted once, as a warning" 'summary: 0 ok, 1 warnings, 0 failed' \
    "${output##*$'\n'}"

  # The other half of the same branch: timeout(1) escalates to 137 when the exec
  # ignores SIGTERM, and that is the same finding said once.
  rows="$(sweep_row killed alice coder-alice-killed running)"
  export STUB_EXEC_RC=137
  run env -u CODER_WORKSPACE_ID -u EVO_T1_DEVCONTAINER HOME="${BATS_TEST_TMPDIR}" \
    STUB_PS_OUT="${rows}" PROBE_TIMEOUT=7 bash "${SCRIPT}" --all
  [ "${status}" -eq 0 ]
  assert_eq "a killed exec is the same verdict, not a missing profile" \
    'warning: coder-alice-killed did not answer within 7s - the sweep cannot read its profile' \
    "$(printf '%s\n' "${output}" | grep '^warning: ')"
  assert_not_match "and it says nothing about a boot that never ran" \
    'the boot render has not run' "${output}"
  assert_eq "both hung containers are the only exec targets" \
    "$(printf '%s\n%s' 'coder-alice-hang' 'coder-alice-killed')" "$(sweep_exec_targets)"
}

@test "subagent-check: --all says so when docker refuses the exec" {
  local rows
  use_sweep_stubs
  # 126 is docker itself refusing - a paused container, a revoked permission - and it
  # is neither of the two states the sweep already distinguishes: the profile may be
  # sitting right there, readable the moment docker answers. Only cat's own 1 and 2
  # mean "that file is not there", so anything else has to say it could not be read
  # rather than sending the operator to restart a workspace whose boot ran fine.
  sweep_home coder-alice-refused 15 15
  rows="$(sweep_row refused alice coder-alice-refused running)"
  export STUB_EXEC_RC=126

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  assert_eq "it names the refusal and the status docker gave back" \
    'warning: coder-alice-refused could not be read (docker exec returned 126) - its profile says nothing' \
    "$(printf '%s\n' "${output}" | grep '^warning: ')"
  assert_not_match "a refused exec is not reported as a boot that never rendered" \
    'the boot render has not run' "${output}"
  assert_not_match "it is not called a missing profile at all" 'no profile at' "${output}"
  assert_not_match "and no restart is ordered for a refusal" 'restart the workspace' \
    "${output}"
  assert_eq "counted once, as a warning" 'summary: 0 ok, 1 warnings, 0 failed' \
    "${output##*$'\n'}"
  assert_eq "the sweep asked that container, and only that one" \
    "coder-alice-refused" "$(sweep_exec_targets)"
  assert_eq "the refused row was asked once - the profile read - and the sidecar read was never issued" \
    "1" "$(awk -F'\t' '$2 == "exec" && $4 == "coder-alice-refused"' "${STUB_LOG}/docker" | grep -c .)"
}

@test "subagent-check: --all drops a row that is not four columns instead of guessing at it" {
  local rows short_row
  use_sweep_stubs
  # A truncated listing line has no state column. Guessing at it is not harmless:
  # with the state missing, the parser hands the container name to the state slot,
  # reads "not running", and reports a container that is up as stopped. sweep_workspaces
  # drops the row on the field count, so it earns no phase line, no verdict, no count,
  # and above all no exec into a container whose state nobody actually read. It is not
  # swallowed either: the sweep counts what the daemon listed against what it judged
  # and prints the difference, so a row lost to its shape is said aloud at the foot of
  # the report rather than leaving a fleet of one where a fleet of two was listed. The
  # profile exists on purpose: the row is dropped for its shape, not for its bytes.
  sweep_home coder-alice-evo 15 15
  sweep_home coder-alice-short 15 15
  short_row="short${SWEEP_TAB}alice${SWEEP_TAB}coder-alice-short"
  rows="$(sweep_row evo alice coder-alice-evo running)"$'\n'"${short_row}"

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  assert_eq "only the complete row is judged, exactly once, and the drop is counted" \
    "$(printf '%s\n%s\n%s' '-> evo (coder-alice-evo)' \
      "ok: max_concurrent = 15, the fleet's own width" \
      'note: 1 of the 2 rows this daemon listed were not judged - a DinD sidecar row is expected among them, and anything else is a row that was not four usable columns')" \
    "$(printf '%s\n' "${output}" | grep -E '^-> |^(ok|warning|note): ')"
  assert_not_match "the short row earns no phase line" 'short \(coder-alice-short\)' \
    "${output}"
  assert_not_match "and no verdict, least of all a stopped one" 'coder-alice-short' \
    "${output}"
  assert_eq "a container whose state nobody read is never exec'd into" \
    "coder-alice-evo" "$(sweep_exec_targets)"
  assert_eq "the dropped row is counted as neither ok, warning, nor failure" \
    'summary: 1 ok, 0 warnings, 0 failed' "${output##*$'\n'}"
}

@test "subagent-check: --all drops a four-column row whose state column is empty" {
  local rows stateless_row
  use_sweep_stubs
  # The field count alone left this hole open. docker prints an empty {{.State}} for a
  # container it never classified, and that row carries all four columns, so it clears
  # NF == 4 and reaches the loop - where it is neither running nor stopped, which is
  # the one state the sweep has no reading for. Exec-ing into it and reporting what
  # comes back would print a verdict built on a state nobody read. sweep_workspaces
  # requires every one of the four fields to carry something, so this row goes the way
  # of the short one above - and is counted by the same note, because a row the daemon
  # listed and the sweep silently skipped is indistinguishable from a workspace nobody
  # enumerated. The profile exists on purpose: the row is dropped for the
  # empty column, not for its bytes, and a container that would have answered is the
  # point - only the state can say whether it should be asked.
  sweep_home coder-alice-evo 15 15
  sweep_home c-z 4 7
  stateless_row="w3${SWEEP_TAB}carol${SWEEP_TAB}c-z${SWEEP_TAB}"
  rows="$(sweep_row evo alice coder-alice-evo running)"$'\n'"${stateless_row}"

  run_sweep "${rows}" --json
  [ "${status}" -eq 0 ]
  assert_eq "only the row carrying a state is judged, exactly once, and the drop is counted" \
    "$(printf '%s\n%s\n%s' '-> evo (coder-alice-evo)' \
      "ok: max_concurrent = 15, the fleet's own width" \
      'note: 1 of the 2 rows this daemon listed were not judged - a DinD sidecar row is expected among them, and anything else is a row that was not four usable columns')" \
    "$(printf '%s\n' "${output}" | grep -E '^-> |^(ok|warning|note): ')"
  assert_eq "and the object is the surviving row's alone" \
    '{"workspace":"evo","owner":"alice","container":"coder-alice-evo","running":true,"max_concurrent":15,"fleet_width":15,"fleet_width_derived":null,"verdict":"ok","remedy":null}' \
    "$(printf '%s\n' "${output}" | grep '^{')"
  # Escaped because assert_not_match hands the pattern to grep -E, where bare
  # parentheses are grouping and would never match the literal ones phase() prints.
  assert_not_match "the stateless row earns no phase line" 'w3 \(c-z\)' "${output}"
  assert_not_match "its workspace name reaches neither channel" 'w3' "${output}"
  assert_not_match "nor its owner" 'carol' "${output}"
  assert_not_match "nor its container, which is the name an exec would have used" 'c-z' \
    "${output}"
  assert_eq "a container with no state to judge is never exec'd into" \
    "coder-alice-evo" "$(sweep_exec_targets)"
  assert_eq "the dropped row is counted as neither ok, warning, nor failure" \
    'summary: 1 ok, 0 warnings, 0 failed' "${output##*$'\n'}"
}

@test "subagent-check: --all blames the caller for a corrupted PROBE_TIMEOUT, not the daemon" {
  local rows
  use_sweep_stubs
  # The cap is checked before anything reaches timeout(1), because a non-numeric one
  # makes the binary itself fail and the sweep would then tell the operator the daemon
  # will not answer. That is the caller's environment talking, and the refusal has to
  # say so by name and value before a single container is listed.
  rows="$(sweep_row evo alice coder-alice-evo running)"

  run env -u CODER_WORKSPACE_ID -u EVO_T1_DEVCONTAINER HOME="${BATS_TEST_TMPDIR}" \
    STUB_PS_OUT="${rows}" PROBE_TIMEOUT=abc bash "${SCRIPT}" --all
  [ "${status}" -eq 1 ]
  assert_eq "it names the variable and the value it cannot use" \
    "error: PROBE_TIMEOUT='abc' is not a whole number of seconds" \
    "$(printf '%s\n' "${output}" | grep '^error: ')"
  assert_not_match "the daemon is not blamed for the caller's own environment" \
    'docker daemon reachable' "${output}"
  assert_not_match "nor is any listing failure claimed at all" 'cannot list containers' \
    "${output}"
  assert_not_match "and no section heading stands where a report never started" \
    '== subagent width sweep ==' "${output}"
  assert_eq "the daemon was never asked for a listing" "" \
    "$(cat "${STUB_LOG}/docker" 2>/dev/null || true)"
  assert_eq "so no container was read either" "" "$(sweep_exec_targets)"
}

@test "subagent-check: --all refuses a PROBE_TIMEOUT that caps nothing" {
  local rows v
  use_sweep_stubs
  # All digits is not the same thing as a cap. timeout(1) reads 0 as "no limit", so a
  # caller that set PROBE_TIMEOUT=0 would get an unbounded sweep while believing every
  # docker call was bounded - and a daemon that stops answering would hang the run
  # rather than report one. That value passes the non-numeric arm above untouched, so
  # host_guard has to answer it separately, before the listing. 00 travels the same
  # path: it is all digits and zero to the comparison, so it is refused with the same
  # words, and it is what catches an off-by-one in that comparison.
  rows="$(sweep_row evo alice coder-alice-evo running)"

  for v in 0 00; do
    run env -u CODER_WORKSPACE_ID -u EVO_T1_DEVCONTAINER HOME="${BATS_TEST_TMPDIR}" \
      STUB_PS_OUT="${rows}" PROBE_TIMEOUT="${v}" bash "${SCRIPT}" --all
    [ "${status}" -eq 1 ]
    assert_eq "a cap of '${v}' is refused as the no-limit it is, by name and value" \
      "error: PROBE_TIMEOUT='${v}' sets no cap: timeout(1) reads 0 as unlimited" \
      "$(printf '%s\n' "${output}" | grep '^error: ')"
    assert_not_match "the digits arm is not what answered, so the caller is not told" \
      'is not a whole number' "${output}"
    assert_not_match "no section heading stands where a report never started" \
      '== subagent width sweep ==' "${output}"
    assert_not_match "and the daemon is not blamed for the caller's own environment" \
      'docker daemon reachable' "${output}"
    assert_eq "the daemon was never asked for a listing" "" \
      "$(cat "${STUB_LOG}/docker" 2>/dev/null || true)"
    assert_eq "so no container was read either" "" "$(sweep_exec_targets)"
  done
}

@test "subagent-check: --all says so when every row the daemon listed was unusable" {
  local rows
  use_sweep_stubs
  # A tab inside coder.workspace_name is only bytes to docker, so it reaches the sweep as
  # a five-field row and the four-column filter drops it. With nothing left, the old
  # silence printed the empty-daemon line, which is a different fact: this host does hold
  # workspaces, the sweep just could not read any of them, and an operator sent to check
  # whether the daemon is up is being asked to look at the wrong thing.
  sweep_home coder-alice-weird 15 15
  rows="we${SWEEP_TAB}ird${SWEEP_TAB}alice${SWEEP_TAB}coder-alice-weird${SWEEP_TAB}running"

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  assert_eq "the note counts the rows the daemon named, none of them judged" \
    'note: the daemon listed 1 row(s), none of which was a workspace this sweep could judge' \
    "$(printf '%s\n' "${output}" | grep '^note: ')"
  assert_not_match "and the empty-daemon line is not the answer here" 'nothing to sweep' "${output}"
  assert_not_match "nor is the partial note fired on top of it, since nothing was judged" \
    'were not judged' "${output}"
  assert_eq "no row was judged, so the report carries no phase line at all" "" \
    "$(printf '%s\n' "${output}" | grep '^-> ')"
  assert_not_match "the unusable row earns no verdict" 'coder-alice-weird' "${output}"
  assert_eq "and no container was exec'd into on the strength of a row nobody parsed" "" \
    "$(sweep_exec_targets)"
  assert_eq "an unusable row counts as neither ok, warning, nor failure" \
    'summary: 0 ok, 0 warnings, 0 failed' "${output##*$'\n'}"
}

@test "subagent-check: --all counts a label that split its own row across two lines" {
  local rows
  use_sweep_stubs
  # docker prints label bytes as they are, so a newline inside coder.workspace_name
  # arrives as two lines: an orphan field, then the tail of the row carrying all four
  # columns. The tail is judgeable and is judged; the orphan is dropped. The count is the
  # finding - a report that said nothing would leave the operator with one workspace
  # where the daemon named a container, and no way to tell the two apart.
  sweep_home coder-alice-two 15 15
  rows="two"$'\n'"lines${SWEEP_TAB}alice${SWEEP_TAB}coder-alice-two${SWEEP_TAB}running"

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  assert_eq "the surviving half is judged, and the orphan is counted by the note" \
    "$(printf '%s\n%s\n%s' \
      '-> lines (coder-alice-two)' \
      "ok: max_concurrent = 15, the fleet's own width" \
      'note: 1 of the 2 rows this daemon listed were not judged - a DinD sidecar row is expected among them, and anything else is a row that was not four usable columns')" \
    "$(printf '%s\n' "${output}" | grep -E '^-> |^(ok|warning|note): ')"
  assert_not_match "the orphan field earned no phase line of its own" '^-> two (' "${output}"
  assert_eq "exactly the judgeable container was read" "coder-alice-two" "$(sweep_exec_targets)"
  assert_eq "the judged row is counted once and the dropped row not at all" \
    'summary: 1 ok, 0 warnings, 0 failed' "${output##*$'\n'}"
}

@test "subagent-check: --all does not count the DinD sidecar among the rows it failed to judge" {
  local rows
  use_sweep_stubs
  # Load-bearing, and the reason the note is allowed to exist at all: the sidecar carries
  # coder.workspace_id, so the daemon lists it on every host that runs one. If it were
  # counted as listed but unjudged, this note would print at the foot of every sweep on
  # every healthy host, and the one line that says something went wrong would be noise.
  # It is excluded from the count and from the loop by the same name test.
  sweep_home coder-alice-evo 15 15
  rows="$(sweep_row evo alice coder-alice-evo running)"$'\n'
  rows="${rows}$(sweep_row evo alice coder-alice-evo-dind-sidecar running)"

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  assert_eq "a fleet with nothing wrong with it prints no note at all" "" \
    "$(printf '%s\n' "${output}" | grep '^note: ')"
  assert_not_match "the sidecar is not counted as a row this sweep failed to judge" \
    'were not judged' "${output}"
  assert_eq "one workspace judged, listed and judged in equal measure" \
    'summary: 1 ok, 0 warnings, 0 failed' "${output##*$'\n'}"
  assert_eq "and the workspace behind that sidecar was still read" "coder-alice-evo" \
    "$(sweep_exec_targets)"
}

@test "subagent-check: --all does not count a docker stderr notice as a row it failed to judge" {
  local rows
  use_sweep_stubs
  # The listing is read on stdout alone. Merging the daemon's stderr onto it was the
  # defect: a CLI or `sudo docker` notice landing on the same stream as the table was
  # tallied by the "is this line non-empty" counter as a container this sweep failed to
  # judge, so the one note that announces a problem printed on a fleet with nothing
  # wrong with it - the dishonesty the note exists to catch, manufactured out of noise.
  # The notice still has to be heard, because a daemon that refused is the thing an
  # operator has to be told about, so it rides stderr and the counters read rows only.
  sweep_home coder-alice-evo 15 15
  sweep_home coder-alice-narrow 4 15
  sweep_home coder-alice-weird 15 15
  rows="$(sweep_row evo alice coder-alice-evo running)"$'\n'
  rows="${rows}$(sweep_row narrow alice coder-alice-narrow running)"
  export STUB_PS_ERR='WARNING: bridge-nf-call-iptables is disabled'

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  assert_match "the notice is still printed, on the channel the operator reads" \
    'bridge-nf-call-iptables' "${output}"
  # This is the assertion that notices the merge coming back. Captured into the
  # answer, the notice was never printed at all, so a run with 2>&1 restored dies
  # here rather than two lines further down. The next one keeps the report's own
  # stdout to its verdicts: the daemon's noise belongs to stderr, and the note the
  # merge used to fabricate belongs to neither stream.
  assert_not_match "and it never lands on the report's own stdout" \
    'bridge-nf-call-iptables' "$(sweep_stdout "${rows}")"
  assert_not_match "and it earned no place among the rows this sweep failed to judge" \
    'were not judged' "${output}"
  assert_eq "both workspaces were judged, exactly as if the notice had never printed" \
    "$(printf '%s\n%s\n%s\n%s' \
      '-> evo (coder-alice-evo)' \
      "ok: max_concurrent = 15, the fleet's own width" \
      '-> narrow (coder-alice-narrow)' \
      'warning: max_concurrent = 4 is below the fleet width 15')" \
    "$(printf '%s\n' "${output}" | grep -E '^-> |^(ok|warning): ')"
  assert_eq "and the summary counts the fleet it judged, not the noise beside it" \
    'summary: 1 ok, 1 warnings, 0 failed' "${output##*$'\n'}"

  # The guard has to keep a real note alive: with one genuinely unusable row among the
  # two good ones, the note prints and says 1 of 3, which is the arithmetic only a
  # row-shaped counter can produce. Before the guard it said 2 of 4 here.
  rows="${rows}"$'\n'"we${SWEEP_TAB}ird${SWEEP_TAB}alice${SWEEP_TAB}coder-alice-weird${SWEEP_TAB}running"
  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  assert_match "one unusable row out of three listed, the stderr line excluded from both" \
    'note: 1 of the 3 rows this daemon listed were not judged - a DinD sidecar row is expected among them, and anything else is a row that was not four usable columns' \
    "${output}"
  assert_eq "the two good rows still carry their verdicts" \
    'summary: 1 ok, 1 warnings, 0 failed' "${output##*$'\n'}"
}

@test "subagent-check: --all does not count a blank line the daemon printed as a named row" {
  local rows
  use_sweep_stubs
  # docker's --format cannot print a line of nothing but blanks, but a wrapper CLI on
  # the other side of DOCKER_BIN can, and the listed counter reads the answer line by
  # line. A blank it tallied would print the same fabricated note the stderr merge
  # used to print - the sweep accusing itself of dropping a container it never had.
  # A row the daemon really named still has to be counted, garbled or not, so the
  # exclusion is of blanks and not of anything the counter does not like.
  sweep_home coder-alice-evo 15 15
  sweep_home coder-alice-narrow 4 15
  rows="$(sweep_row evo alice coder-alice-evo running)"$'\n'
  rows="${rows}$(sweep_row narrow alice coder-alice-narrow running)"$'\n'
  rows="${rows} 	   "

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  assert_not_match "a line of blanks is not a container this sweep failed to judge" \
    'were not judged' "${output}"
  assert_eq "both real rows were still judged, blanks or no blanks" \
    "$(printf '%s\n%s\n%s\n%s' \
      '-> evo (coder-alice-evo)' \
      "ok: max_concurrent = 15, the fleet's own width" \
      '-> narrow (coder-alice-narrow)' \
      'warning: max_concurrent = 4 is below the fleet width 15')" \
    "$(printf '%s\n' "${output}" | grep -E '^-> |^(ok|warning): ')"
  assert_eq "and the summary counts two workspaces, not three" \
    'summary: 1 ok, 1 warnings, 0 failed' "${output##*$'\n'}"
}

@test "subagent-check: --all drops a field past any length a Coder label can reach" {
  local rows long_owner long_ws own255 own256 blob_owner blob_ws
  use_sweep_stubs
  # A field past 255 characters is no Coder name, and letting one through would paste the
  # blob straight into a phase line and a JSON string. The bound is the finding as much
  # as the drop is: 255 is the longest label the sweep must keep, 256 the first it must
  # drop, and the note has to count what it dropped rather than lose it.
  long_owner="o$(printf 'x%.0s' {1..300})"
  long_ws="w$(printf 'y%.0s' {1..300})"
  own255="o$(printf 'z%.0s' {1..254})"
  own256="o$(printf 'z%.0s' {1..255})"
  blob_owner="$(printf 'x%.0s' {1..60})"
  blob_ws="$(printf 'y%.0s' {1..60})"
  sweep_home coder-alice-evo 15 15
  sweep_home c-longowner 15 15
  sweep_home c-longws 15 15
  sweep_home c-own255 15 15
  sweep_home c-own256 15 15
  rows="$(sweep_row evo alice coder-alice-evo running)"$'\n'
  rows="${rows}$(sweep_row ws "${long_owner}" c-longowner running)"$'\n'
  rows="${rows}$(sweep_row "${long_ws}" bob c-longws running)"$'\n'
  rows="${rows}$(sweep_row w255 "${own255}" c-own255 running)"$'\n'
  rows="${rows}$(sweep_row w256 "${own256}" c-own256 running)"

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  assert_eq "the three over-long rows are counted, the two within the bound are judged" \
    "$(printf '%s\n%s\n%s\n%s\n%s' \
      '-> evo (coder-alice-evo)' \
      "ok: max_concurrent = 15, the fleet's own width" \
      '-> w255 (c-own255)' \
      "ok: max_concurrent = 15, the fleet's own width" \
      'note: 3 of the 5 rows this daemon listed were not judged - a DinD sidecar row is expected among them, and anything else is a row that was not four usable columns')" \
    "$(printf '%s\n' "${output}" | grep -E '^-> |^(ok|warning|note): ')"
  assert_not_match "no 300-character owner blob reaches the report" "${blob_owner}" "${output}"
  assert_not_match "and no 300-character workspace blob does either" "${blob_ws}" "${output}"
  assert_eq "a field nobody parsed is never exec'd into" \
    "$(printf '%s\n%s' 'coder-alice-evo' 'c-own255')" "$(sweep_exec_targets)"
  assert_eq "the two bound-respecting rows are the only ones counted" \
    'summary: 2 ok, 0 warnings, 0 failed' "${output##*$'\n'}"
}

@test "subagent-check: --all puts the container behind -- so a label is never a docker flag" {
  local rows
  use_sweep_stubs
  # read_profile and the sidecar read run `docker exec -- <container>`. The -- is not
  # decoration: the container name here is a label value, and docker reads an
  # option-looking one as its own flag, so the exec would address a different container
  # while the sweep printed the profile it read as this workspace's verdict. The stub
  # takes either form, so only the argv it recorded can pin the -- down. -rf is the
  # shape that would be eaten.
  sweep_home coder-alice-evo 15 15
  sweep_home "-rf" 15 15
  rows="$(sweep_row evo alice coder-alice-evo running)"$'\n'"$(sweep_row dash bob "-rf" running)"

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  assert_eq "every exec - each row's profile read and sidecar read - carries -- in the field docker reads as the container name" "4" \
    "$(awk -F'\t' '$2 == "exec" && $3 == "--"' "${STUB_LOG}/docker" | grep -c .)"
  assert_eq "and no exec was issued without it" "0" \
    "$(awk -F'\t' '$2 == "exec" && $3 != "--"' "${STUB_LOG}/docker" | grep -c . || true)"
  assert_eq "the container follows the --, name and all, even one that starts with a dash, both reads of each row in turn" \
    "$(printf '%s\n%s\n%s\n%s' \
      'exec | -- | coder-alice-evo' 'exec | -- | coder-alice-evo' \
      'exec | -- | -rf' 'exec | -- | -rf')" \
    "$(awk -F'\t' '$2 == "exec" { print $2 " | " $3 " | " $4 }' "${STUB_LOG}/docker")"
  assert_eq "the same argv is what timeout(1) bounded, -- included, for both reads" "2" \
    "$(grep -c '^timeout -k 2 20 docker exec -- coder-alice-evo ' "${STUB_LOG}/timeout.log")"
  assert_eq "so both containers really were read, the option-shaped one included" \
    "$(printf '%s\n%s' 'coder-alice-evo' '-rf')" "$(sweep_exec_targets)"
}

@test "subagent-check: --all refuses a host with no timeout(1) instead of blaming the daemon" {
  local rows isolated
  use_sweep_stubs
  # Every daemon call goes through timeout(1). On a host without it the binary is missing,
  # every probe dies with "command not found", and the sweep reports an unreachable
  # daemon - which sends the operator to restart something that is answering perfectly.
  # The refusal has to name the binary that is not there.
  #
  # A non-executable decoy on the PATH is not the way to reach this branch: bash reports a
  # non-executable file it finds on PATH from `command -v`, decoys included (the same
  # behaviour tests/bats/common.bats pins for capped_run), so the host under test gets a
  # PATH holding no timeout file at all, plus the two binaries the CLI needs to get as far
  # as the guard and its own docker.
  isolated="${BATS_TEST_TMPDIR}/no-timeout"
  mkdir -p "${isolated}"
  write_docker_stub "${isolated}/docker"
  ln -s "$(command -v bash)" "${isolated}/bash"
  ln -s "$(command -v dirname)" "${isolated}/dirname"
  assert_eq "the PATH this run hands the CLI holds no timeout(1) anywhere" "" \
    "$(PATH="${isolated}" bash -c 'command -v timeout' 2>/dev/null || true)"

  sweep_home coder-alice-evo 15 15
  rows="$(sweep_row evo alice coder-alice-evo running)"

  run env -u CODER_WORKSPACE_ID -u EVO_T1_DEVCONTAINER PATH="${isolated}" \
    HOME="${BATS_TEST_TMPDIR}" STUB_PS_OUT="${rows}" bash "${SCRIPT}" --all
  [ "${status}" -eq 1 ]
  assert_eq "it names the binary that is missing, and what it bounds" \
    'error: cannot bound any daemon call - timeout(1) is not on this host' \
    "$(printf '%s\n' "${output}" | grep '^error: ')"
  assert_not_match "the daemon is not blamed for a missing coreutils binary" \
    'docker daemon reachable' "${output}"
  assert_not_match "and no listing failure is claimed at all" 'cannot list containers' "${output}"
  assert_not_match "the docker CLI is not the thing reported missing" \
    'the docker CLI is not on this host' "${output}"
  assert_not_match "no section heading stands where a report never started" \
    '== subagent width sweep ==' "${output}"
  assert_eq "the daemon was never asked for a listing" "" \
    "$(cat "${STUB_LOG}/docker" 2>/dev/null || true)"
  assert_eq "so no container was read either" "" "$(sweep_exec_targets)"
}

@test "subagent-check: --all and --config give one absurd width the very same verdict" {
  local rows cfg sweep_a sweep_b solo_a solo_b stdout rc=0
  use_sweep_stubs
  # The parameter is capped at 64, so a digit run of twenty is a typo or a corrupted
  # file - and it is not comparable either: bash errors on the arithmetic test and lets
  # both branches fall through, which reported a corrupted profile as the shipped state.
  # Clearing the digits instead was worse, because the missing-line branch then told the
  # operator their max_concurrent is absent when it sits there plainly. The two paths
  # share this verdict word for word, which is the whole reason the sweep reuses the
  # single-profile readers rather than carrying its own parser.
  sweep_home coder-alice-hugefw 4 99999999999999999999
  sweep_home coder-alice-hugecw 99999999999999999999 15
  rows="$(sweep_row hugefw alice coder-alice-hugefw running)"$'\n'
  rows="${rows}$(sweep_row hugecw alice coder-alice-hugecw running)"

  run_sweep "${rows}"
  [ "${status}" -eq 0 ]
  sweep_a="$(printf '%s\n' "${output}" | grep '^warning: ' | head -n 1)"
  sweep_b="$(printf '%s\n' "${output}" | grep '^warning: ' | tail -n 1)"
  assert_eq "a ceiling this long gets its own verdict, verbatim, on the sweep" \
    'warning: max_concurrent = 4 against fleet-width = 99999999999999999999 is not a width this stack can mean (the parameter is capped at 64)' \
    "${sweep_a}"
  assert_eq "and so does a max_concurrent this long" \
    'warning: max_concurrent = 99999999999999999999 against fleet-width = 15 is not a width this stack can mean (the parameter is capped at 64)' \
    "${sweep_b}"
  assert_not_match "a line that is present is not reported as absent" \
    "carries no 'max_concurrent' line" "${output}"
  assert_not_match "and a ceiling that is present is not reported as one that predates it" \
    "no '# fleet-width:' line" "${output}"
  assert_eq "both rows are warnings and neither is an ok" \
    'summary: 0 ok, 2 warnings, 0 failed' "${output##*$'\n'}"

  # The same two profiles through the single-profile path, and the two answers compared.
  cfg="${BATS_TEST_TMPDIR}/huge-fleet.toml"
  write_profile "${cfg}" 4 99999999999999999999 agent-swarm 1 2
  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  solo_a="$(printf '%s\n' "${output}" | grep '^warning: ')"
  assert_eq "the two paths say the identical thing about the identical bytes" \
    "${sweep_a}" "${solo_a}"

  cfg="${BATS_TEST_TMPDIR}/huge-width.toml"
  write_profile "${cfg}" 99999999999999999999 15 agent-swarm 1 2
  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  solo_b="$(printf '%s\n' "${output}" | grep '^warning: ')"
  assert_eq "and the same holds for the other number in the pair" \
    "${sweep_b}" "${solo_b}"

  # The machine channel gets nulls, not the absurd digits: an object that carried
  # 99999999999999999999 as max_concurrent would hand a dashboard the corrupted file as
  # the width a fleet really has.
  stdout="$(sweep_stdout "${rows}" --json)" || rc=$?
  assert_eq "a sweep of absurd widths is still a clean run without --strict" "0" "${rc}"
  assert_eq "both objects carry null for a pair that was never a width" "2" \
    "$(printf '%s\n' "${stdout}" | grep -c '"max_concurrent":null,"fleet_width":null')"
}

@test "subagent-check: --all keeps one control byte from taking the JSON channel down" {
  local rows stdout line rc=0 parsed
  use_sweep_stubs
  # A coder.workspace_name label is operator-typed text. One raw 0x01 in it used to make
  # every line of the --json stdout unparseable, so a fleet of forty workspaces vanished
  # from the machine channel over one byte in one label: RFC 8259 forbids a raw C0 control
  # byte inside a string, and json_escape emits no escape for one, so the byte has to go
  # and the line still has to parse. Below fleet width on purpose, so the label rides the
  # remedy as well and both fields the sweep composes out of it are in play.
  sweep_home coder-alice-ctl 4 7
  rows="$(printf 'a\001b\talice\tcoder-alice-ctl\trunning')"

  stdout="$(sweep_stdout "${rows}" --json)" || true
  while IFS= read -r line; do
    if [ -n "${line}" ]; then
      printf '%s\n' "${line}" | python3 -m json.tool >/dev/null || rc=$?
    fi
  done <<<"${stdout}"
  assert_eq "the object is still one a parser accepts, byte stripped and all" "0" "${rc}"
  assert_eq "and the workspace is not lost from the machine channel" "1" \
    "$(printf '%s\n' "${stdout}" | grep -c .)"
  assert_eq "the control byte is gone from both label fields, not left raw in either" \
    '{"workspace":"ab","owner":"alice","container":"coder-alice-ctl","running":true,"max_concurrent":4,"fleet_width":7,"fleet_width_derived":null,"verdict":"warning","remedy":"coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=7, then build alice/ab on that template version and restart it"}' \
    "${stdout}"
  parsed="$(printf '%s\n' "${stdout}" | python3 -c '
import json, sys
d = json.loads(sys.stdin.read())
print("%s|%s" % (d["workspace"], d["remedy"]))')"
  assert_eq "and it comes back gone through the parser, in the command too" \
    "ab|coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=7, then build alice/ab on that template version and restart it" "${parsed}"
}

@test "subagent-check: --all refuses an off fan-out and a junk cap the way --config does" {
  # Two rows the sweep used to let go: a cap that admits no subagent warned and returned
  # before the width-vs-fleet comparison, and a profile whose enabled key says false was
  # never read at all, so its row came back carrying the fleet's own width. Both are the
  # single-profile path's failures now, from the same helpers at the same severity, and
  # the row's verdict says error rather than the warning it was.
  local rows cfg sweep_junk sweep_off solo_line
  use_sweep_stubs
  sweep_home coder-alice-junkcap '"2"' 15
  sweep_home coder-alice-offkey 15 15
  sed -i 's/^enabled = true$/enabled = false/' \
    "${STUB_EXEC_HOME_DIR}/coder-alice-offkey/.grok/config.toml"
  rows="$(sweep_row junkcap alice coder-alice-junkcap running)"$'\n'
  rows="${rows}$(sweep_row offkey alice coder-alice-offkey running)"

  run_sweep "${rows}"
  [ "${status}" -eq 1 ]
  sweep_junk="$(printf '%s\n' "${output}" | grep '^error: ' | head -n 1)"
  sweep_off="$(printf '%s\n' "${output}" | grep '^error: ' | tail -n 1)"
  assert_match "the junk cap is a failure that names the comparison it refused" \
    'error: the cap this session is given is not a width it can use: .max_concurrent. = "2".*the width-vs-fleet comparison is refused here rather than silently skipped' \
    "${sweep_junk}"
  assert_match "and the off fan-out is a failure that takes the width claim back by name" \
    'error: enabled = false in \[subagents\] switches subagents off.*max_concurrent = 15 is no width any session gets while the key is off' \
    "${sweep_off}"
  assert_not_match "neither row is certified as the fleet's own width" \
    "the fleet's own width" "${output}"
  assert_match "both rows carry the error verdict, not the warning they carried" \
    'summary: 0 ok, 0 warnings, 2 failed' "${output}"

  # The same two profiles through --config, compared word for word: two channels, one
  # verdict, which is why neither path carries its own copy of either sentence.
  cfg="${BATS_TEST_TMPDIR}/sweep-junk.toml"
  write_profile "${cfg}" '"2"' 15 agent-swarm 1 2
  run_check "${cfg}"
  solo_line="$(printf '%s\n' "${output}" | grep '^error: ' | head -n 1)"
  assert_eq "the sweep and the single run say the identical thing about the junk cap" \
    "${sweep_junk}" "${solo_line}"

  cfg="${BATS_TEST_TMPDIR}/sweep-off.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  sed -i 's/^enabled = true$/enabled = false/' "${cfg}"
  run_check "${cfg}"
  solo_line="$(printf '%s\n' "${output}" | grep '^error: ' | head -n 1)"
  assert_eq "and the identical thing about an off fan-out" \
    "${sweep_off}" "${solo_line}"
}

@test "subagent-check: sweep_lane_severity upgrades the row verdict to the worst word only" {
  load_cli_functions sweep_lane_severity
  SWEEP_VERDICT="ok"
  sweep_lane_severity "warning"
  assert_eq "an ok row a lane finding touched becomes a warning" "warning" "${SWEEP_VERDICT}"
  SWEEP_VERDICT="warning"
  sweep_lane_severity "error"
  assert_eq "a warning row an error finding touched goes to error" "error" "${SWEEP_VERDICT}"
  SWEEP_VERDICT="error"
  sweep_lane_severity "warning"
  assert_eq "an error row a warning finding touches is not moved back down" "error" "${SWEEP_VERDICT}"
  SWEEP_VERDICT="ok"
  sweep_lane_severity ""
  assert_eq "an empty finding is the render's own state and leaves the row alone" "ok" "${SWEEP_VERDICT}"
}

@test "subagent-check: the six sweep functions each answer for one row" {
  local out rc=0 jsonf="${BATS_TEST_TMPDIR}/sweep.json" errf="${BATS_TEST_TMPDIR}/sweep.err"
  use_sweep_stubs
  load_cli_functions profile_table profile_has_table profile_carries_marker \
    profile_line profile_int \
    profile_fleet_width profile_raw_value session_width fleet_stream_count profile_fleet_width_line \
    over_fleet_finding unusable_cap_finding subagents_enabled_state \
    subagents_fanout_off subagents_off_finding stale_fleet_width_finding \
    report_by_severity \
    host_guard workspace_rows read_profile judge_width derive_fleet_width fleet_width_is_derivable profile_fleet_width_comment_state sweep_stale_remedy \
    sweep_workspaces sweep_finish
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/scripts/lib/coder_api.sh"

  # The two daemon reads, called for themselves. workspace_rows is the listing with
  # nothing taken off it - the daemon's own answer, sidecar row and nameless row
  # included - because filtering moved into sweep_workspaces, which has to count what
  # the daemon named and what it could judge out of the very same answer. One `docker
  # ps` is the whole truth for both numbers; a second call could see a different fleet.
  export STUB_PS_OUT
  STUB_PS_OUT="$(sweep_row evo alice coder-alice-evo running)"$'\n'
  STUB_PS_OUT="${STUB_PS_OUT}$(sweep_row evo alice coder-alice-evo-dind-sidecar running)"$'\n'
  STUB_PS_OUT="${STUB_PS_OUT}$(sweep_row '' alice coder-alice-namless running)"
  assert_eq "workspace_rows prints the daemon's answer exactly as the daemon printed it" \
    "${STUB_PS_OUT}" "$(workspace_rows)"
  # The daemon's words and the daemon's table are two different things, and the
  # counters below read the second one line by line. Merging them was the defect: a
  # `sudo docker` notice on the answer's stream was tallied as a container this sweep
  # failed to judge, so the one note that announces a problem fired on a healthy host.
  export STUB_PS_ERR
  STUB_PS_ERR='WARNING: bridge-nf-call-iptables is disabled'
  local merged="" noticed=""
  merged="$(workspace_rows 2>"${BATS_TEST_TMPDIR}/ps.err")"
  noticed="$(cat "${BATS_TEST_TMPDIR}/ps.err")"
  assert_eq "the answer stays the three rows, with nothing of the notice in it" \
    "${STUB_PS_OUT}" "${merged}"
  assert_match "and the notice reaches the operator on stderr, where it belongs" \
    'bridge-nf-call-iptables' "${noticed}"
  unset STUB_PS_ERR
  sweep_home coder-alice-evo 15 15
  assert_eq "read_profile prints the container's own rendered profile, bytes for bytes" \
    "$(cat "${STUB_EXEC_HOME_DIR}/coder-alice-evo/.grok/config.toml")" \
    "$(read_profile coder-alice-evo)"
  rc=0
  read_profile coder-alice-nosuchcontainer >/dev/null 2>&1 || rc=$?
  [ "${rc}" -ne 0 ]

  # judge_width reads CONFIG, which is exactly how sweep_workspaces drives it: one row,
  # one verdict line, one count, and the remedy recorded for the --json object.
  CONFIG="${BATS_TEST_TMPDIR}/judge.toml"
  write_profile "${CONFIG}" 4 7 agent-swarm 1 -
  SWEEP_WORKSPACE="narrow"
  SWEEP_OWNER="alice"
  SWEEP_CONTAINER="coder-alice-narrow"
  SWEEP_VERDICT=""
  SWEEP_REMEDY=""
  out="${BATS_TEST_TMPDIR}/judge.out"
  judge_width "coder-alice-narrow" >"${out}" 2>&1
  assert_eq "the warning and its remedy note, and nothing else" \
    "$(printf '%s\n%s' \
      'warning: max_concurrent = 4 is below the fleet width 7' \
      'note: coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=7, then build alice/narrow on that template version and restart it')" \
    "$(cat "${out}")"
  assert_eq "one warning, no ok, no failure" "1" "${SUMMARY_WARN}"
  assert_eq "no ok" "0" "${SUMMARY_OK}"
  assert_eq "no failure" "0" "${SUMMARY_FAIL}"
  assert_eq "the verdict the object will carry" "warning" "${SWEEP_VERDICT}"
  assert_eq "the note printed is the remedy recorded, the same string both channels" \
    "coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=7, then build alice/narrow on that template version and restart it" "${SWEEP_REMEDY}"

  # The same row against a fleet the render no longer describes. The sweep grades a
  # stale comment through the one body a single run uses, and that finding is the row's
  # single verdict: the ok its matching width would earn used to print beside the error
  # and was counted in SUMMARY_OK as well, so a row that read as a fault on stdout
  # closed the sweep as one healthy workspace more. The two fleet seams are put back
  # afterwards so the rows judged below keep their own comments as their only record of
  # the fleet.
  local stale_proxy="${BATS_TEST_TMPDIR}/sweep-proxy.yaml"
  local stale_recipe="${BATS_TEST_TMPDIR}/sweep-recipe.sh"
  write_proxy "${stale_proxy}" 2
  write_recipe "${stale_recipe}" 5
  export LITELLM_CONFIG="${stale_proxy}" SPARK_RECIPE="${stale_recipe}"
  write_profile "${CONFIG}" 10 24 agent-swarm 1 -
  SUMMARY_OK=0 SUMMARY_WARN=0 SUMMARY_FAIL=0 SUMMARY_FAIL_ITEMS=""
  SWEEP_VERDICT=""
  SWEEP_REMEDY=""
  STALE_WIDTH_SEVERITY=""
  judge_width "coder-alice-wide" >"${out}" 2>&1
  assert_contains_file "the row prints the shared stale finding, naming the old figure" \
    "${out}" "error: the '# fleet-width:' this render wrote is stale: it says 24"
  assert_eq "and it is an error row, not the ok its matching width would earn" \
    "error" "${SWEEP_VERDICT}"
  assert_eq "one failure counted for the row, and no warning" \
    "1" "${SUMMARY_FAIL}"
  # The counter the row's verdict actually moves: the ok this row used to print was
  # counted here, so a sweep of stale rows reported healthy workspaces it never judged
  # healthy on stdout. Zero is the only answer that says the finding stood alone.
  assert_eq "and no ok counted beside it" "0" "${SUMMARY_OK}"
  # Three greps, not one alternation: the gate's grep reads a bare `|` literally and
  # the count would silently come back zero.
  local v_ok=0 v_warn=0 v_fail=0
  v_ok="$(grep -c '^ok: ' "${out}" || true)"
  v_warn="$(grep -c '^warning: ' "${out}" || true)"
  v_fail="$(grep -c '^error: ' "${out}" || true)"
  assert_eq "one verdict line for the row, whatever the notes beside it say" "1" \
    "$((v_ok + v_warn + v_fail))"
  assert_eq "the row records the derived figure as the width to bring it to" \
    "coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=16, then build alice/narrow on that template version and restart it" \
    "${SWEEP_REMEDY}"
  assert_contains_file "and prints that very command, so both channels carry one string" \
    "${out}" "note: coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=16, then build alice/narrow on that template version and restart it"
  export LITELLM_CONFIG="${BATS_TEST_TMPDIR}/no-such-proxy-config.yaml"
  unset SPARK_RECIPE

  # sweep_finish below reports the counters it is handed, so the narrow row is judged
  # once more with the fleet seams back at their empty default - which is also what
  # leaves the row globals as that row set them.
  write_profile "${CONFIG}" 4 7 agent-swarm 1 -
  SUMMARY_OK=0 SUMMARY_WARN=0 SUMMARY_FAIL=0 SUMMARY_FAIL_ITEMS=""
  SWEEP_VERDICT=""
  SWEEP_REMEDY=""
  judge_width "coder-alice-narrow" >"${out}" 2>&1

  # sweep_finish only reports: the counters were made by the rows, and it chooses the
  # channel and the code. In a subshell, because it closes the run with exit.
  JSON_MODE=1 STRICT=0
  SWEEP_JSON='{"workspace":"narrow","owner":"alice","container":"coder-alice-narrow","running":true,"max_concurrent":4,"fleet_width":7,"fleet_width_derived":null,"verdict":"warning","remedy":"coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=7, then build alice/narrow on that template version and restart it"}'$'\n'
  rc=0
  (sweep_finish >"${jsonf}" 2>"${errf}") || rc=$?
  assert_eq "a warning is clean without --strict" "0" "${rc}"
  assert_contains_file "the object stands alone on stdout" "${jsonf}" '"verdict":"warning"'
  assert_not_match "and the summary is not on stdout with it" 'summary: ' "$(cat "${jsonf}")"
  assert_contains_file "the counts went to stderr, where the prose always goes" "${errf}" \
    'summary: 0 ok, 1 warnings, 0 failed'
  STRICT=1
  rc=0
  (sweep_finish >/dev/null 2>&1) || rc=$?
  assert_eq "the same counters, promoted under --strict" "1" "${rc}"
  STRICT=0
  JSON_MODE=""

  # sweep_workspaces: one phase line and one verdict per row, whatever the row says. In
  # a subshell, because it arms an EXIT trap for its temp files.
  SUMMARY_OK=0 SUMMARY_WARN=0 SUMMARY_FAIL=0 SUMMARY_FAIL_ITEMS=""
  SWEEP_JSON=""
  sweep_home coder-alice-evo 15 15
  sweep_home coder-alice-narrow 4 7
  export STUB_PS_OUT
  STUB_PS_OUT="$(sweep_row evo alice coder-alice-evo running)"$'\n'
  STUB_PS_OUT="${STUB_PS_OUT}$(sweep_row narrow alice coder-alice-narrow running)"
  out="${BATS_TEST_TMPDIR}/loop.out"
  rc=0
  (sweep_workspaces >"${out}" 2>&1) || rc=$?
  assert_eq "the loop never exits the sweep on a row" "0" "${rc}"
  assert_eq "one phase line per row, and exactly one verdict each" \
    "$(printf '%s\n%s\n%s\n%s' \
      '-> evo (coder-alice-evo)' \
      "ok: max_concurrent = 15, the fleet's own width" \
      '-> narrow (coder-alice-narrow)' \
      'warning: max_concurrent = 4 is below the fleet width 7')" \
    "$(grep -E '^-> |^(ok|warning): ' "${out}")"
  # The leak check counts inside this test's own TMPDIR, which setup exports. Against
  # the ambient /tmp it was a count of every other run on the machine: a concurrent
  # gate, or a file an aborted run leaked, turned it red whatever this test did with
  # its own temp files. The assertion below pins the scope per test - a file-scoped
  # BATS_RUN_TMPDIR would count a sibling test's mid-life sweep file under --jobs -
  # so the check cannot quietly fall back to a shared directory and go flaky again.
  local leakdir="${TMPDIR:?}"
  assert_eq "the leak check watches this test's own scratch tree, not the shared /tmp" \
    "${BATS_TEST_TMPDIR}" "${leakdir}"
  assert_eq "and each row's own temp file is gone when its row is" "0" \
    "$(find "${leakdir}" -maxdepth 1 -name 'subagent-check.*' -type f 2>/dev/null | grep -c . || true)"

  # The other half of the split: the listing above was the daemon's raw answer, and this
  # is the same answer run through the filter. The sidecar is excluded on its name (and
  # excluded from the count with it, which is why the note says one and not two), the
  # row whose name column is empty is not four usable columns, and one row survives.
  SUMMARY_OK=0 SUMMARY_WARN=0 SUMMARY_FAIL=0 SUMMARY_FAIL_ITEMS=""
  SWEEP_JSON=""
  : >"${STUB_LOG}/docker"
  STUB_PS_OUT="$(sweep_row evo alice coder-alice-evo running)"$'\n'
  STUB_PS_OUT="${STUB_PS_OUT}$(sweep_row evo alice coder-alice-evo-dind-sidecar running)"$'\n'
  STUB_PS_OUT="${STUB_PS_OUT}$(sweep_row '' alice coder-alice-namless running)"
  out="${BATS_TEST_TMPDIR}/filtered.out"
  rc=0
  (
    sweep_workspaces
    sweep_finish
  ) >"${out}" 2>&1 || rc=$?
  assert_eq "the filter judges the one usable row and counts the row it dropped" \
    "$(printf '%s\n%s\n%s' \
      '-> evo (coder-alice-evo)' \
      "ok: max_concurrent = 15, the fleet's own width" \
      'note: 1 of the 2 rows this daemon listed were not judged - a DinD sidecar row is expected among them, and anything else is a row that was not four usable columns')" \
    "$(grep -E '^-> |^(ok|warning|note): ' "${out}")"
  assert_eq "so exactly one container was exec'd into, and it is not the sidecar" \
    "coder-alice-evo" "$(sweep_exec_targets)"
  assert_eq "and a row dropped for its shape is neither ok, warning, nor failure" \
    'summary: 1 ok, 0 warnings, 0 failed' "$(tail -n 1 "${out}")"
  assert_eq "which is a clean sweep, so the closed run exits clean on it" "0" "${rc}"

  # host_guard is the gate in front of all of it. In a subshell, because die exits.
  rc=0
  (CODER_WORKSPACE_ID=1 host_guard) >"${out}" 2>&1 || rc=$?
  assert_eq "a workspace shell is turned away with its own code" "1" "${rc}"
  assert_contains_file "and told why" "${out}" \
    'error: subagent-check --all is a stack-host run'
  rc=0
  (
    unset CODER_WORKSPACE_ID
    EVO_T1_DEVCONTAINER=1 host_guard
  ) >"${out}" 2>&1 || rc=$?
  assert_eq "so is the contributor container" "1" "${rc}"
  CODER_WORKSPACE_ID="" EVO_T1_DEVCONTAINER="" host_guard
  assert_eq "and a host shell holding a docker CLI is let through" "0" "$?"
}

@test "subagent-check: --config still answers when scripts/lib/coder_api.sh is gone" {
  local copy="${BATS_TEST_TMPDIR}/no-daemon-lib" cfg
  use_sweep_stubs
  # scripts/lib/coder_api.sh is the daemon-side helper: stack_timeout bounds every docker
  # call and DOCKER_BIN may hold more than one word, and the single-profile path calls
  # neither. Sourced at the top of the script it made every one-file read depend on a
  # helper that read never needs, so a tree missing that one file could not answer the
  # question a workspace boot actually asks. It is sourced inside the --all branch now,
  # and this is the shape that pins it: the helper gone, both paths run, and only the one
  # that needs it refuses. The copy carries exactly what the CLI can reach - the scripts
  # tree find_lib walks and the marker resolve_repo_root probes for - and it runs from
  # there, never from the checkout.
  mkdir -p "${copy}/scripts"
  cp -a "${REPO_ROOT}/scripts/." "${copy}/scripts/"
  cp -a "${REPO_ROOT}/docker-compose.yml" "${copy}/docker-compose.yml"
  rm -f "${copy}/scripts/lib/coder_api.sh"
  assert_eq "the copy really has no daemon helper to source" "no" \
    "$([ -e "${copy}/scripts/lib/coder_api.sh" ] && echo yes || echo no)"
  assert_eq "and it keeps the one helper both paths do need" "yes" \
    "$([ -f "${copy}/scripts/lib/common.sh" ] && echo yes || echo no)"

  cfg="${BATS_TEST_TMPDIR}/copy.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2

  # REPO_ROOT is named because resolve_repo_root tries it before anything else and the
  # Bats runner exports its own: left set, the copy would resolve its helpers out of the
  # real checkout and the run would prove nothing.
  run env -u CODER_WORKSPACE_ID -u EVO_T1_DEVCONTAINER REPO_ROOT="${copy}" \
    HOME="${BATS_TEST_TMPDIR}" bash "${copy}/scripts/subagent-check.sh" --config "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the one-profile path never notices the missing daemon helper" \
    '== subagent slots ==' "${output}"
  assert_match "and it still judges the width it was handed" \
    "ok: max_concurrent = 15, the fleet's own width" "${output}"
  assert_match "closing with the summary the contract owes" \
    'summary: 3 ok, 0 warnings, 0 failed' "${output}"
  assert_not_match "and no daemon helper is missed on the way" 'coder_api.sh' "${output}"

  # The sweep is the path that needs the helper, and it refuses by name rather than
  # half-sweeping a fleet with an unbounded docker call.
  run env -u CODER_WORKSPACE_ID -u EVO_T1_DEVCONTAINER REPO_ROOT="${copy}" \
    HOME="${BATS_TEST_TMPDIR}" STUB_PS_OUT="$(sweep_row evo alice coder-alice-evo running)" \
    bash "${copy}/scripts/subagent-check.sh" --all
  [ "${status}" -eq 1 ]
  assert_match "the sweep says what it cannot do and why" \
    'error: cannot sweep the fleet: no scripts/lib/coder_api.sh above' "${output}"
  assert_eq "and that is the last word it speaks" \
    'error: cannot sweep the fleet: no scripts/lib/coder_api.sh above' \
    "$(printf '%s\n' "${output}" | grep '^error: ' | tail -n 1)"
  assert_match "the search stayed inside the copy, where the helper is gone" \
    "${copy}/scripts/lib/coder_api.sh" "${output}"
  assert_not_match "no sweep section printed for a sweep that never started" \
    '== subagent width sweep ==' "${output}"
  assert_not_match "and no summary stands where a report never ran" 'summary: ' "${output}"
  assert_eq "the daemon was never addressed at all" "" \
    "$(cat "${STUB_LOG}/docker" 2>/dev/null || true)"
}

# -- the depth phase: may a child spawn, and is an over-wide wave held? ----------

# depth_verdicts <output> - the verdict lines the depth phase printed, with the
# phase header and the summary cut off. A test that only counts the summary cannot
# tell a phase that stayed silent from one that found the defect and called it a
# note, and those two states ask the operator for opposite actions. The window closes
# on the next phase line as well, so the commentary the ceiling phase prints under the
# depth verdicts is not read back as one of them.
depth_verdicts() {
  printf '%s\n' "$1" |
    awk '/^-> the depth$/ { inside = 1; next }
         /^-> / { inside = 0 }
         /^summary: / { inside = 0 }
         inside && /^(error|warning|note): / { print }'
}

@test "subagent-check: a stack-managed profile missing max_depth is a failure naming the spawn tool" {
  local cfg="${BATS_TEST_TMPDIR}/nodepth.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 -
  run_check "${cfg}"
  [ "${status}" -eq 1 ]
  assert_eq "the depth phase's whole verdict is the error and its remedy" \
    "$(printf '%s\n' \
      'error: max_depth absent - the manual defaults it differently by route, and where that default is 1 a child never gets the spawn tool at all, so every mapper read comes back through the parent' \
      'note: var.grok_subagent_max_depth renders the key, and the contributor seed passes the same figure')" \
    "$(depth_verdicts "${output}")"
  assert_not_match "the healthy note does not stand beside a missing ceiling" \
    'a depth-2 child holds a fleet stream too' "${output}"
}

@test "subagent-check: the same missing ceiling is a warning in a profile the render does not own" {
  local cfg="${BATS_TEST_TMPDIR}/nodepth-unowned.toml"
  write_profile "${cfg}" 15 15 agent-swarm 0 -
  run_check "${cfg}"
  assert_eq "one sentence, the severity that matches who owns the file" \
    "warning: $(printf '%s' \
      'max_depth absent - the manual defaults it differently by route, and where that default is 1 a child never gets the spawn tool at all, so every mapper read comes back through the parent')" \
    "$(depth_verdicts "${output}" | head -n 1)"
  assert_not_match "and an operators own profile is never refused over it" \
    '^error: max_depth absent' "${output}"
}

@test "subagent-check: max_depth = 1 warns about the round trip and does not fail the run" {
  local cfg="${BATS_TEST_TMPDIR}/depth1.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 1
  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_eq "the ceiling is named, the cost is named, the remedy is the variable" \
    "$(printf '%s\n' \
      'warning: max_depth = 1 - only this session may spawn, so a reviewer or tester cannot run its own mappers and each of its reads pays a parent round trip' \
      'note: var.grok_subagent_max_depth=2 is what the render writes and what the spawner roles assume')" \
    "$(depth_verdicts "${output}")"
}

@test "subagent-check: a zero and a stringified ceiling are two different findings" {
  local cfg="${BATS_TEST_TMPDIR}/zero.toml"
  write_raw_profile "${cfg}" '# managed-by: evo-t1-coder-stack
[subagents]
max_concurrent = 15
max_depth = 0
limit_behavior = "queue"
'
  run_check "${cfg}"
  [ "${status}" -eq 1 ]
  assert_match "a zero is read as the clamp the manual says it gets" \
    '^error: max_depth = 0 is not a positive integer - the manual says the ceiling is clamped to at least 1, and at 1 a child never gets the spawn tool$' \
    "${output}"

  write_raw_profile "${cfg}" '# managed-by: evo-t1-coder-stack
[subagents]
max_concurrent = 15
max_depth = "2"
limit_behavior = "queue"
'
  run_check "${cfg}"
  [ "${status}" -eq 1 ]
  assert_match "a quoted ceiling is no ceiling, and says so in its own words" \
    '^error: max_depth = "2" is not an integer, so the ceiling this session runs under is not the one the file appears to set$' \
    "${output}"
  assert_match "and the remedy names the variable that owns the key" \
    '^note: var.grok_subagent_max_depth renders the key, and only a positive integer reaches it$' "${output}"
}

@test "subagent-check: a profile with no subagents table gets no depth finding" {
  local cfg="${BATS_TEST_TMPDIR}/no-table.toml"
  write_raw_profile "${cfg}" '# managed-by: evo-t1-coder-stack
[ui]
theme = "evo"
'
  run_check "${cfg}"
  assert_eq "the phase line is the whole of it" "" "$(depth_verdicts "${output}")"
}

@test "subagent-check: a missing limit_behavior is a failure that refuses to guess the fallback" {
  local cfg="${BATS_TEST_TMPDIR}/noqueue.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2 -
  run_check "${cfg}"
  [ "${status}" -eq 1 ]
  assert_match "the finding names the value the render writes" \
    '^error: limit_behavior absent - the render writes "queue" and this run cannot tell what an unrendered profile falls back to$' \
    "${output}"
  assert_match "and the remedy says what queue buys" \
    '^note: a wave wider than the fleet is refused either way; "queue" is what holds the overflow instead of losing it$' \
    "${output}"
}

@test "subagent-check: limit_behavior fail is refused even in an unowned profile" {
  local cfg="${BATS_TEST_TMPDIR}/failqueue.toml"
  write_profile "${cfg}" 15 15 agent-swarm 0 2 fail
  run_check "${cfg}"
  assert_match "the cap is the finding, not the marker" \
    '^error: limit_behavior = fail - an over-wide wave is refused rather than queued, so the widest wave a plan can prove dispatches is the one that dies at the cap$' \
    "${output}"

  write_profile "${cfg}" 15 15 agent-swarm 1 2 sometimes
  run_check "${cfg}"
  assert_match "and a value outside the pair is its own finding" \
    '^error: limit_behavior = sometimes is neither queue nor fail, so the behaviour at the cap is undefined$' \
    "${output}"
}

@test "subagent-check: --json answers limit_behavior beside max_depth" {
  local cfg="${BATS_TEST_TMPDIR}/json-depth.toml" answer
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  answer="$(check_stdout_only "${cfg}" --json |
    python3 -c 'import json,sys; d=json.load(sys.stdin); print("%s|%s" % (d["max_depth"], d["limit_behavior"]))')"
  assert_eq "the shipped pair answers both depth and overflow policy" "2|queue" "${answer}"

  write_profile "${cfg}" 15 15 agent-swarm 1 - -
  answer="$(check_stdout_only "${cfg}" --json |
    python3 -c 'import json,sys; d=json.load(sys.stdin); print("%s|%s" % (d["max_depth"], d["limit_behavior"]))')"
  assert_eq "and two absent keys are two nulls, not two zeros" "None|None" "${answer}"
}

@test "subagent-check: --json keeps a broken key apart from an absent one" {
  # null is the answer a profile that never carried the line gives. A profile that
  # carried a value the CLI cannot use has to answer with that value, or the machine
  # channel says "nothing to say" about the two states that need opposite repairs:
  # re-render the file, versus edit the line an operator typed.
  local cfg="${BATS_TEST_TMPDIR}/json-broken.toml" answer
  write_raw_profile "${cfg}" '# managed-by: evo-t1-coder-stack
[subagents]
max_concurrent = 15
max_depth = "2"
limit_behavior = "fail"
'
  answer="$(check_stdout_only "${cfg}" --json |
    python3 -c 'import json,sys; d=json.load(sys.stdin); print("%s|%s" % (d["max_depth"], d["limit_behavior"]))')"
  assert_eq "a quoted ceiling and a refused policy come back as what they are" '"2"|fail' "${answer}"

  write_raw_profile "${cfg}" '# managed-by: evo-t1-coder-stack
[subagents]
max_concurrent = 15
max_depth = 0
limit_behavior = sometimes
'
  answer="$(check_stdout_only "${cfg}" --json |
    python3 -c 'import json,sys; d=json.load(sys.stdin); print("%s|%s" % (d["max_depth"], d["limit_behavior"]))')"
  assert_eq "a clamped zero stays a zero, not a null" "0|sometimes" "${answer}"

  write_raw_profile "${cfg}" '# managed-by: evo-t1-coder-stack
[subagents]
max_concurrent = 15
max_depth = 2
'
  answer="$(check_stdout_only "${cfg}" --json |
    python3 -c 'import json,sys; d=json.load(sys.stdin); print("%s|%s" % (d["max_depth"], d["limit_behavior"]))')"
  assert_eq "and only the line that is truly gone reads as null" "2|None" "${answer}"
}

@test "subagent-check: report_by_severity says one sentence at either severity" {
  local out="${BATS_TEST_TMPDIR}/severity.out"
  load_cli_functions report_by_severity
  SUMMARY_OK=0
  SUMMARY_WARN=0
  SUMMARY_FAIL=0
  SUMMARY_FAIL_ITEMS=""
  # Each call writes to a file rather than through a command substitution: a subshell
  # would print the line and lose the counter, which is the half of this contract a
  # caller actually reads off the summary.
  report_by_severity warning 'the same words' >"${out}" 2>&1
  assert_eq "a warning is the report vocabulary's own line" "warning: the same words" "$(head -n 1 "${out}")"
  report_by_severity error 'the same words' >"${out}" 2>&1
  assert_eq "and an error is the same words at the other severity" "error: the same words" "$(head -n 1 "${out}")"
  report_by_severity 'nonsense' 'the same words' >"${out}" 2>&1
  assert_eq "a severity nobody meant lands on the loud side" "error: the same words" "$(head -n 1 "${out}")"
  assert_eq "and the counters followed the three printouts" "1 2" \
    "${SUMMARY_WARN} ${SUMMARY_FAIL}"
}

@test "subagent-check: json_ceiling keeps an absent key apart from an unusable one" {
  local token
  load_cli_functions json_ceiling json_escape
  token="$(json_ceiling '')"
  assert_eq "no line at all is the only null" "null" "${token}"
  token="$(json_ceiling '15')"
  assert_eq "a usable ceiling stays a bare number" "15" "${token}"
  token="$(json_ceiling '0')"
  assert_eq "a clamped zero stays a zero the reader can see" "0" "${token}"
  token="$(json_ceiling '"2"')"
  assert_eq "a ceiling typed as a string comes back as that text, quoted" '"\"2\""' "${token}"
  token="$(json_ceiling 'sometimes')"
  assert_eq "and a policy outside the pair comes back as its own word" '"sometimes"' "${token}"
  printf '%s' "$(json_ceiling 'a"b')" | python3 -m json.tool >/dev/null
  assert_eq "a value carrying a quote still leaves the object parseable" "0" "$?"
}

@test "subagent-check: profile_carries_marker answers both ways and reads nothing else" {
  local owned="${BATS_TEST_TMPDIR}/owned.toml" bare="${BATS_TEST_TMPDIR}/bare.toml"
  load_cli_functions profile_carries_marker
  write_profile "${owned}" 15 15 agent-swarm 1 2
  write_profile "${bare}" 15 15 agent-swarm 0 2
  CONFIG="${owned}"
  profile_carries_marker
  assert_eq "the comment the render writes is ownership" "0" "$?"
  printf '__evoT1Stack = true\n' >"${bare}"
  CONFIG="${bare}"
  profile_carries_marker
  assert_eq "so is the TOML key that survives a hand edit" "0" "$?"
  : >"${bare}"
  CONFIG="${bare}"
  if profile_carries_marker; then
    assert_eq "an empty profile carries no marker" "0" "1"
  else
    assert_eq "an empty profile carries no marker" "1" "1"
  fi
  CONFIG=""
  if profile_carries_marker; then
    assert_eq "and no path at all is no marker" "0" "1"
  else
    assert_eq "and no path at all is no marker" "1" "1"
  fi
}

# -- the machine's own width --------------------------------------------------------
#
# The width phase prices a profile against the fleet; the ceiling phase answers the
# other half of the operator's question - how wide a session here can be at all, which
# writer roles can reach more than one box, and where the measured peak of a real
# fan-out is printed. The figure it quotes is the smaller of the two caps read through
# the CLI's own session_width, which is the rule ez-micro-plan's checker follows, so one
# profile is never quoted two different widths by two CLIs. The phase counts nothing:
# every line it adds is commentary, so a clean report still closes 3 ok, 0, 0.

@test "subagent-check: the ceiling phase reports the machine's width and counts nothing" {
  local cfg="${BATS_TEST_TMPDIR}/ceiling.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2

  run_check "${cfg}"
  [ "${status}" -eq 0 ]
  assert_match "the phase line prints after the depth" '-> the ceiling' "${output}"
  assert_match "and it quotes the one cap the profile carries" \
    'note: slot ceiling = 15, read off max_concurrent \(sampling_limit is absent, so it defaults to this same figure\)' \
    "${output}"
  assert_match "a report is not a finding, so the summary is untouched" \
    'summary: 3 ok, 0 warnings, 0 failed' "${output}"
}

@test "subagent-check: the ceiling quotes the smaller cap, the rule the checker follows" {
  local cfg="${BATS_TEST_TMPDIR}/ceiling-both.toml" pair
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  sed -i 's/^max_concurrent = 15$/max_concurrent = 15\nsampling_limit = 8/' "${cfg}"

  # The note quotes whatever the CLI's own resolver answers, so the two CLIs cannot
  # price one profile two different widths: the resolver is the contract, not a number
  # written down here.
  load_cli_functions session_width
  pair="$(session_width 15 8)"
  assert_eq "the resolver answers the lower cap" "8" "${pair%%$'\t'*}"
  assert_eq "and names the key it came from" "sampling_limit" "${pair#*$'\t'}"

  run_check "${cfg}"
  assert_match "the note quotes that same figure and its key" \
    'note: slot ceiling = 8, read off sampling_limit \(the profile carries both caps, and the smaller is what a spawn queues behind\)' \
    "${output}"
  assert_match "and the width phase prices the session on the smaller cap too" \
    'pricing the verdict on the smaller, sampling_limit = 8' "${output}"
}

@test "subagent-check: the ceiling quotes sampling_limit alone when max_concurrent is gone" {
  local cfg="${BATS_TEST_TMPDIR}/ceiling-sampling.toml"
  write_profile "${cfg}" - 15 agent-swarm 1 2
  sed -i 's/^# fleet-width: 15$/# fleet-width: 15\nsampling_limit = 8/' "${cfg}"

  run_check "${cfg}"
  assert_match "the lone cap stands on its own and says which key it is" \
    'note: slot ceiling = 8, read off sampling_limit \(max_concurrent is absent, so this cap stands alone\)' \
    "${output}"
}

@test "subagent-check: an unusable cap is quoted as no ceiling and null, never a guess" {
  local cfg="${BATS_TEST_TMPDIR}/ceiling-junk.toml" json
  write_profile "${cfg}" '"9"' 15 agent-swarm 1 2

  run_check "${cfg}"
  assert_match "the phase refuses to quote a width the file does not state" \
    'note: no slot ceiling to quote - \[subagents\] states no positive integer in either max_concurrent or sampling_limit' \
    "${output}"
  json="$(check_stdout_only "${cfg}" --json || true)"
  assert_match "and the machine channel carries null rather than a remembered number" \
    '"slot_ceiling":null' "${json}"
}

@test "subagent-check: the pin split names the writers that spread and those that queue" {
  local cfg="${BATS_TEST_TMPDIR}/ceiling-split.toml"
  write_profile "${cfg}" 15 15 agent 1 2
  pin_role "${cfg}" documenter agent-swarm

  run_check "${cfg}"
  assert_match "the spread roles are named with the alias that places them over every box" \
    'writer pins: documenter \(agent-swarm\) ride a pin-lifted alias' "${output}"
  assert_match "and the pinned ones with the alias that binds them to one box" \
    'general-purpose implementer tester \(agent\) ride a session-pinned alias or no key at all' \
    "${output}"
}

@test "subagent-check: a writer with no key queues behind one box like a pinned one" {
  local cfg="${BATS_TEST_TMPDIR}/ceiling-unkeyed.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  pin_role "${cfg}" tester -

  run_check "${cfg}"
  assert_match "the unkeyed writer rides the parent's own model" \
    "tester \\(no key: the parent's own model\\)" "${output}"
  assert_match "while the keyed writers still spread" \
    'general-purpose implementer documenter \(agent-swarm\) ride a pin-lifted alias' "${output}"
}

@test "subagent-check: the peak is pointed at, never stated, by the ceiling phase" {
  local cfg="${BATS_TEST_TMPDIR}/ceiling-peak.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2

  run_check "${cfg}"
  assert_match "the note names the one command that measures a fan-out" \
    'session_signals\.py --repo' "${output}"
  assert_match "and says the peak lives there rather than here" \
    'the measured peak lives in the reflection sweeper, not in this run' "${output}"
  assert_not_match "it states no peak of its own" 'peak [0-9]' "${output}"
  assert_not_match "nor a slot count it did not read from the profile" 'of [0-9]+ slots' \
    "${output}"
}

@test "subagent-check: --json carries slot_ceiling beside the keys it already emitted" {
  local cfg="${BATS_TEST_TMPDIR}/ceiling-json.toml" json
  write_profile "${cfg}" 20 15 agent-swarm 1 2
  sed -i 's/^max_concurrent = 20$/max_concurrent = 20\nsampling_limit = 12/' "${cfg}"

  json="$(check_stdout_only "${cfg}" --json)"
  printf '%s\n' "${json}" | python3 -m json.tool >/dev/null
  assert_match "the new key carries the smaller cap the prose printed" \
    '"slot_ceiling":12' "${json}"
  assert_match "and the keys the CLI already emitted still ride beside it" \
    '"sampling_limit":12' "${json}"
}

@test "subagent-check: a switched-off fan-out is told its ceiling admits no spawn" {
  local cfg="${BATS_TEST_TMPDIR}/ceiling-off.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  sed -i 's/^enabled = true$/enabled = false/' "${cfg}"

  run_check "${cfg}"
  assert_match "the ceiling is still quoted from the file" \
    'slot ceiling = 15, read off max_concurrent' "${output}"
  assert_match "with the claim taken back in the same line" \
    'so that ceiling admits no spawn today' "${output}"
  assert_not_match "and no pin split is priced for writers that ride nothing" \
    'writer pins:' "${output}"
}

# The four phases above are each driven directly as a unit as well as through the
# whole CLI; this drives the fifth the same way, so the phase is pinned by what it
# answers rather than by a run that happens to reach it.

@test "subagent-check: check_ceiling is the fifth phase and reports without counting" {
  local out="${BATS_TEST_TMPDIR}/ceiling-unit.out" body
  load_cli_functions profile_table profile_has_table profile_carries_marker \
    profile_line profile_int profile_raw_value report_by_severity phase note \
    subagents_enabled_state subagents_fanout_off session_width family_lane_groups \
    writers_lane_groups is_unpinned_lane check_ceiling

  # The source declares the phase, carries its doc block, and main calls it last:
  # a renamed or dropped phase breaks each of these three, which is what a bare
  # mention in prose would not.
  assert_match "the source declares the phase" '^check_ceiling\(\) {' "$(cat "${SCRIPT}")"
  assert_match "and the doc block that the inventory gate requires sits above it" \
    '^# @function check_ceiling$' "$(cat "${SCRIPT}")"
  body="$(sed -n '/^main() {/,/^}/p' "${SCRIPT}")"
  assert_match "and main calls it after the depth phase" '^  check_ceiling$' "${body}"

  CONFIG="${BATS_TEST_TMPDIR}/ceiling-unit.toml"
  write_profile "${CONFIG}" 15 15 agent-swarm 1 2
  check_ceiling >"${out}" 2>&1
  assert_contains_file "the phase line prints" "${out}" '\-> the ceiling'
  assert_contains_file "the ceiling is quoted off the cap the file states" "${out}" \
    'note: slot ceiling = 15, read off max_concurrent \(sampling_limit is absent, so it defaults to this same figure\)'
  assert_contains_file "the writers are split by the alias they ride" "${out}" \
    'note: writer pins: .*ride a pin-lifted alias'
  assert_contains_file "and the measured peak is pointed at the sweeper" "${out}" \
    'the measured peak lives in the reflection sweeper'
  assert_not_match "the phase states no peak of its own" 'peak [0-9]' "$(cat "${out}")"
  assert_eq "the figure is carried out for the machine channel" "15" "${SLOT_CEILING}"
  assert_eq "a report is not a warning" "0" "${SUMMARY_WARN}"
  assert_eq "and it fails nothing" "0" "${SUMMARY_FAIL}"
}

@test "subagent-check: check_ceiling quotes no ceiling and carries none, never a guess" {
  local out="${BATS_TEST_TMPDIR}/ceiling-none.out"
  load_cli_functions profile_table profile_has_table profile_line profile_int \
    profile_raw_value phase note subagents_enabled_state subagents_fanout_off \
    session_width family_lane_groups writers_lane_groups is_unpinned_lane check_ceiling

  CONFIG="${BATS_TEST_TMPDIR}/ceiling-none.toml"
  write_profile "${CONFIG}" '"9"' 15 agent-swarm 1 2
  check_ceiling >"${out}" 2>&1
  assert_contains_file "the phase says so rather than pricing an unusable cap" "${out}" \
    'note: no slot ceiling to quote - \[subagents\] states no positive integer in either max_concurrent or sampling_limit'
  assert_eq "and leaves the key empty for the JSON channel to print as null" "" \
    "${SLOT_CEILING}"
  assert_not_match "no peak figure appears anywhere in the phase" 'peak [0-9]' \
    "$(cat "${out}")"
}

# The operator page cites this CLI by function name AND line number, and a line number
# is a position: every edit above it slides the cite into whichever function lives there
# next, which is how a reader twice landed in a neighbouring function's body. The pair is
# pinned here rather than watched by eye. The shape the page writes is
#   (`<fn>`, `scripts/subagent-check.sh:<N>`)
# and each pair must resolve at line N either to `<fn>() {` (a definition cite) or to a
# line still inside that function's own body (the page's mid-function cites, which point
# at one behaviour inside a phase). A function's body is read as the run of lines from its
# own column-0 definition up to the line before the next one.
@test "subagent-check: every cite the operator page pays to this CLI names its own function" {
  # Two trees, and only one of them ships. Under //tests:shell_coverage the suites run
  # against the instrumented mirror, where every production function body carries a
  # ledger statement and so sits below a different line than it does in the checkout,
  # which would convict every cite on the page for the harness's own insertion. A cite
  # grades the file that ships, so both sides of this comparison resolve through
  # bats_source_repo_root - the same seam tests/bats/startup-script-size.bats sets for
  # its byte budgets - rather than through REPO_ROOT, which the harness re-points.
  local src_root script_src page
  src_root="$(bats_source_repo_root)" ||
    fail "EVO_COV_SOURCE_ROOT=${EVO_COV_SOURCE_ROOT:-} names no checkout, so the cite gate cannot tell the shipping file from the instrumented mirror"
  script_src="${src_root}/scripts/subagent-check.sh"
  page="${src_root}/docs/troubleshooting.md"
  local pairs fn n line body start end count ranges row msg nameless
  local stale=()

  [ -f "${page}" ] || fail "docs/troubleshooting.md is not in this run's tree"
  [ -f "${script_src}" ] ||
    fail "scripts/subagent-check.sh is not in the shipping checkout at ${src_root}"

  pairs="$(grep -oE '`[a-zA-Z_][a-zA-Z0-9_]*`, `scripts/subagent-check\.sh:[0-9]+`' "${page}" |
    sed -E 's/`//g; s#, scripts/subagent-check\.sh:# #')"

  # Non-vacuity: the page ships nine pairs today, so a rewrite into any other cite
  # shape would satisfy the loop below by harvesting nothing at all.
  count="$(printf '%s\n' "${pairs}" | grep -c . || true)"
  [ "${count}" -ge 6 ] ||
    fail "harvested only ${count} cites of the shape (\`<fn>\`, \`scripts/subagent-check.sh:<N>\`) from docs/troubleshooting.md - the page ships nine, so the shape this pin reads has been rewritten"

  # A cite that names no function - (`scripts/subagent-check.sh:<N>`) - quotes the
  # CLI's own printed prose or a comment line rather than a definition, so no line of
  # this test can judge it. It is skipped out loud and counted, never silently
  # unmatched: should one ever grow a function name, the paired harvest above picks it
  # up, and should every cite lose its name, the non-vacuity floor above fires.
  nameless="$(grep -cF '(`scripts/subagent-check.sh:' "${page}" || true)"
  printf 'note: %s line(s) carry a nameless cite of the shape (`scripts/subagent-check.sh:<N>`), skipped by design - no function is named inside the tuple, so no line here can judge them\n' "${nameless}" >&3

  # One pass over the CLI maps every top-level function to the body it owns.
  ranges="$(awk '
    /^[a-zA-Z_][a-zA-Z0-9_]*\(\)[[:space:]]*\{/ {
      name = $1; sub(/\(.*/, "", name)
      if (prev != "") { print prev, pstart, NR - 1 }
      prev = name; pstart = NR
    }
    END { if (prev != "") { print prev, pstart, NR } }' "${script_src}")"

  while read -r fn n; do
    [ -n "${fn}" ] || continue
    line="$(sed -n "${n}p" "${script_src}")"
    if printf '%s\n' "${line}" | grep -Eq "^[[:space:]]*${fn}\(\)[[:space:]]*\{"; then
      continue
    fi
    body="$(printf '%s\n' "${ranges}" | awk -v fn="${fn}" '$1 == fn { print $2, $3 }')"
    if [ -z "${body}" ]; then
      stale+=("(\`${fn}\`, \`scripts/subagent-check.sh:${n}\`): the CLI declares no such function")
      continue
    fi
    start="${body%% *}"
    end="${body##* }"
    if [ "${n}" -lt "${start}" ] || [ "${n}" -gt "${end}" ]; then
      stale+=("(\`${fn}\`, \`scripts/subagent-check.sh:${n}\`): line ${n} reads \"${line}\" and sits inside another function's body - \`${fn}() {\` is at line ${start}")
      continue
    fi
    if [ -z "${line//[[:space:]]/}" ]; then
      stale+=("(\`${fn}\`, \`scripts/subagent-check.sh:${n}\`): line ${n} is blank, so the cite points at nothing inside ${fn}")
    fi
  done <<<"${pairs}"

  if [ "${#stale[@]}" -gt 0 ]; then
    msg="stale cite(s) in docs/troubleshooting.md - each number below names the wrong line of ${src_root}/scripts/subagent-check.sh, the tree this gate graded:"
    for row in "${stale[@]}"; do
      msg="${msg}
    ${row}"
    done
    fail "${msg}"
  fi
}

# -- the wave phase: how wide a dispatch is really running -------------------------

# write_session_store <root> <prefix> <count> [age] - <count> live sessions under
# <root>/<prefix>/: one directory per session holding a summary.json stamped <age>
# seconds old. Only the name and the mtime of that one file matter, because the wave
# phase stats it and never opens it, and a real store's transcripts stay entirely out
# of this fixture.
write_session_store() {
  local root="$1" prefix="$2" count="$3" age="${4:-0}" now="" dir i
  now="$(date +%s)"
  for ((i = 1; i <= count; i++)); do
    dir="${root}/${prefix}/sess${i}"
    mkdir -p "${dir}"
    : >"${dir}/summary.json"
    touch -d "@$((now - age))" "${dir}/summary.json"
  done
}

@test "subagent-check: check_wave and live_session_count price the live count on the slot ceiling" {
  local cfg="${BATS_TEST_TMPDIR}/wave.toml" store="${BATS_TEST_TMPDIR}/sessions"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  write_session_store "${store}" "-home-coder-workspace-demo" 3
  mkdir -p "${store}/-home-coder-workspace-demo/worktrees/demo/feat-x/subagent-1"
  : >"${store}/-home-coder-workspace-demo/worktrees/demo/feat-x/subagent-1/summary.json"

  run_check "${cfg}"
  assert_match "the live count is priced on the same ceiling the width phase reads" \
    "note: live ~4 of 15 sessions active in the last 120s" "${output}"
  assert_match "and the line says plainly that it is a proxy" \
    "proxy: no parent link in the store" "${output}"
  assert_match "and a wave under half the ceiling is said out loud with what it conflates" \
    "~4 of 15 live sessions is a narrow wave" "${output}"
}

@test "subagent-check: sessions past the freshness window are not counted as live" {
  local cfg="${BATS_TEST_TMPDIR}/stale.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  write_session_store "${BATS_TEST_TMPDIR}/sessions" "-home-coder-workspace-demo" 3 900
  write_session_store "${BATS_TEST_TMPDIR}/sessions" "-home-coder-workspace-other" 1

  run_check "${cfg}"
  assert_match "only the fresh session is live" \
    "note: live ~1 of 15 sessions active in the last 120s" "${output}"
  assert_not_match "and one live session is never called a narrow wave" \
    "is a narrow wave" "${output}"
}

@test "subagent-check: a wave at or over the ceiling earns no finding at all" {
  local cfg="${BATS_TEST_TMPDIR}/busy.toml"
  write_profile "${cfg}" 4 15 agent-swarm 1 2
  write_session_store "${BATS_TEST_TMPDIR}/sessions" "-home-coder-workspace-demo" 8

  run_check "${cfg}"
  assert_match "the live count is printed over the ceiling it outranks" \
    "note: live ~8 of 4 sessions active in the last 120s" "${output}"
  assert_not_match "and a full wave is never reported as a finding" \
    "is a narrow wave" "${output}"
  assert_match "and the wave phase itself adds no finding to the tally" \
    "summary: 2 ok, 1 warnings, 0 failed" "${output}"
}

@test "subagent-check: an absent session store is a note and counts nothing" {
  local cfg="${BATS_TEST_TMPDIR}/nostore.toml"
  write_profile "${cfg}" 15 15 agent-swarm 1 2

  run_check "${cfg}"
  assert_match "the note names the store it could not find" \
    "note: no session store at ${BATS_TEST_TMPDIR}/sessions - the live width is not measurable here" "${output}"
  assert_match "and a store nobody can read moves no counter" \
    "summary: 3 ok, 0 warnings, 0 failed" "${output}"
}

@test "subagent-check: --json carries the live count and its window, or null" {
  local cfg="${BATS_TEST_TMPDIR}/jsonwave.toml" store="${BATS_TEST_TMPDIR}/sessions"
  local json="" pair=""
  write_profile "${cfg}" 15 15 agent-swarm 1 2
  write_session_store "${store}" "-home-coder-workspace-demo" 4
  json="$(check_stdout_only "${cfg}" --json)"
  pair="$(printf '%s\n' "${json}" | python3 -c \
    'import json,sys; d = json.load(sys.stdin); print("%s|%s" % (d["live_sessions"], d["live_window_s"]))')"
  assert_eq "the object reports the live count beside the window it was measured over" \
    "4|120" "${pair}"

  rm -rf "${store}"
  json="$(check_stdout_only "${cfg}" --json)"
  pair="$(printf '%s\n' "${json}" | python3 -c \
    'import json,sys; d = json.load(sys.stdin); print("%s|%s" % (d["live_sessions"], d["live_window_s"]))')"
  assert_eq "and both are null when no store was there to count" "None|None" "${pair}"
}
