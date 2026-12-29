#!/usr/bin/env bash
#
# ## subagent-check.sh - prove the subagent width a session actually gets
#
# The stack renders [subagents] in every workspace's ~/.grok/config.toml from
# var.grok_subagent_max_concurrent, whose shipped default is the fleet width
# fleet_stream_count in scripts/lib/spark_recipe.sh derives, on every lane. A
# --parameter given to `coder start`/`coder update` for a key that really is a
# `coder_parameter`, or a --var pinned on the template, outlives the run that
# passed it: it persists in the Coder database, every later start reuses it, and
# no agent inside the workspace can clear it. The width judged here is no such
# key - it is a plain Terraform variable in templates/workspace/coder.tf, so
# --var on `coder templates push` is the only flag that binds it.
# The render then carries a
# max_concurrent below the fleet's stream count, a fan-out queues behind one
# parent's slots, and nothing in the workspace says so.
#
# The render writes its own diagnosis: the `# fleet-width:` comment above
# max_concurrent, from var.grok_swarm_width, so the pair can disagree. A rendered
# comment over a narrower max_concurrent is the whole finding. This CLI
# reads that pair, the writers' lane in [subagents.models], and the depth, and
# answers what the fan-out of a session started from this profile would get.
#
# That comment is a record of the fleet as the render saw it, not a measurement of
# the fleet there now: a retuned recipe or a swarm deployment taken out of
# litellm/config.yaml leaves that comment certifying a fleet nobody runs any more.
# So where the comment is present and the derived count disagrees with it,
# the comment gets the finding, both numbers are printed, the remedy is named, and
# that finding is the width's single verdict. Which of the two directions is the
# dangerous one is not symmetric: a comment claiming MORE streams than the fleet
# holds prices a wave nobody serves, so it is an error under the stack's own marker
# and a warning in a file no marker claims; a comment claiming FEWER is a fleet the
# operator narrowed by configuring fewer SPARKn_HOST entries, which only leaves the
# fan-out narrower than it could be, so it is a warning whatever the marker says. A
# comment that is present and carries no number at all is judged by the first rule,
# because nothing in the file can be shown to be the conservative kind. And the
# comparison is made only off figures this run actually read: where the per-box
# figure came from a fallback rather than the recipe, or came from --parallel rather
# than from the fleet, a run has no second opinion to convict with - it says the
# comparison could not be made and leaves the render's own line standing.
#
# Two numbers decide the session's own width, not one. sampling_limit is the cap
# that would otherwise drift, and it defaults to max_concurrent only while the key
# is absent (docs/grok-build-and-agents.md), so a profile carrying both is priced
# on the smaller of the two - the cap a spawn actually queues behind - and the
# verdict names both numbers and says which one it used. And a width the render
# could never write is not a healthy fleet: 0, a negative, and a non-numeric value
# admit no subagent at all, so each is a failure that refuses the comparison rather
# than the ok a comparison against a fleet width of 0 used to print - the run leaves
# non-zero and the sentence says the comparison was refused, not quietly skipped.
#
# Usage (Bazel is the entry point; every example is the whole command):
#   bazelisk run //scripts:subagent-check -- [--config PATH] [--parallel N]
#                                            [--json] [--strict] [-h|--help]
#   bazelisk run //scripts:subagent-check -- --all [--json] [--strict]
#
# The --all form is the host sweep: it enumerates every workspace container on
# this host's docker daemon, reads each container's own rendered profile, and
# judges the same pair this CLI judges for one file - max_concurrent against the
# `# fleet-width:` the render wrote above it. A workspace created before the
# template default moved keeps the width Coder stored for it, and no agent
# inside that workspace can see or clear it, so only a host run can find them.
# For each offender it prints the one `coder update` command that clears the
# stale stored parameter. Like scripts/branch-hygiene.sh it reports and never
# writes: it starts nothing, stops nothing, rewrites nothing, and runs no coder
# command. The one thing it does to a running container is docker exec a read of
# the profile that workspace's own boot already rendered.
#
# Options (accepted anywhere in argv):
#   --all             sweep every workspace container on this host's daemon
#                     instead of reading one profile. Needs the docker CLI and
#                     only runs on the stack host: inside a workspace or the
#                     contributor dev container docker addresses that
#                     container's own sidecar. Refused with --config, which
#                     names a single path.
#   --config <path>   the Grok config to read (default $HOME/.grok/config.toml)
#   --parallel <n>    the LiteLLM PARALLEL each Spark box serves, which is the
#                     useful width when the writers ride a pinned lane (default
#                     read off the recipe in scripts/spark-configure.sh, which is
#                     the recipe that decides what a box really runs with; 5 only
#                     when that recipe is not reachable from this run). It outranks
#                     the recipe in the fleet's derived width too, and because that
#                     figure is then one an operator typed rather than one the fleet
#                     states, a run given --parallel makes no stale-comment claim.
#   --strict          a warning is a failure (exit 1 on a warning too)
#   --json            one machine-readable object on stdout, prose on stderr
#   -h, --help        print the usage block and exit 0
#
# Environment:
#   LITELLM_CONFIG    the proxy config that lists the deployments the pin-lifted
#                     swarm alias spreads a fan-out over. The fleet's own stream
#                     count is the product this names and the recipe's PARALLEL,
#                     the same product
#                     tests/bats/grok-subagent-slots.bats derives the ceiling
#                     from. Unset, this run reads the resolved root's own
#                     litellm/config.yaml, so a bare run still prices a wave
#                     against the fleet rather than against nothing. Unreadable
#                     either way, that count is not derivable and the width
#                     phase compares against the `# fleet-width:` line the render
#                     wrote and nothing else - it never compares against a
#                     number nobody chose.
#   SPARK_RECIPE      the file that sets PARALLEL, when this run reaches the
#                     recipe under another path than the resolved root's own
#                     scripts/spark-configure.sh.
#
# Output: the house vocabulary - "== subagent slots ==", "-> the profile",
#   "-> the width", "-> the wave", "-> the lanes", "-> the depth", "-> the ceiling",
#   "summary: N ok, W warnings, F failed". Under --json stdout is that one flat
#   object and every prose line goes to stderr.
#
# The ceiling phase answers the machine's half of the same question rather than the
# fleet's: the slot ceiling a spawn here actually queues behind, which is the SMALLER
# of [subagents] max_concurrent and sampling_limit when the profile carries both (the
# rule ez-micro-plan's checker follows, so the two CLIs quote one number), which writer
# roles ride a pin-lifted alias and so spread over every box, and which ride a
# session-pinned alias or no key at all and so sit behind one box. It prints only
# commentary and counts nothing: the findings stay with the phases that own them. The
# measured peak of a real fan-out is not in any config file, so that line names the one
# command that measures it - the reflection family's sweeper, whose two fan-out lines carry the lane mix and whose
# note: fan-out children: line carries that peak and the bare note: fan-out: line carries no peak. The wave phase counts summary.json mtimes as a live proxy, nothing more.
# The sweep prints "== subagent width sweep ==", then one "-> <workspace>
#   (<container>)" phase line and exactly one verdict line per workspace, then
#   the same closing summary. Under --json it prints one flat object per
#   workspace on stdout, in the key order workspace, owner, container, running,
#   max_concurrent, fleet_width, fleet_width_derived, verdict, remedy - and nothing
#   else on stdout. The row carries the derived figure beside the comment's own for
#   the same reason the single-profile object does, and remedy names the one
#   `coder update` a stale row or a narrow row earned.
# Exit codes: 0 with no failures (warnings allowed unless --strict), 1 with at
#   least one failure (or a warning under --strict), 2 on a usage error. An
#   empty daemon is not a failure: "no workspace containers on this daemon"
#   closes with "summary: 0 ok, 0 warnings, 0 failed" and exits 0. An unset HOME
#   with no --config is a usage error too: the default path would otherwise read
#   whoever's profile /root or /home/coder happens to hold and print a confident
#   verdict about a file this session does not own.
#
# A width below fleet-width is a warning, not a failure: the workspace works and
# the fan-out is only narrower than the fleet can carry, which is also what an
# operator who set the --var on purpose asked for. Above the fleet's streams is the
# other direction and it is not free either: past the streams the fleet holds the
# extra spawns queue in LiteLLM, so it is a warning naming both numbers, and an
# error under --strict - the same promotion a below-width warning gets there. A
# profile carrying neither
# stack marker is a failure under --config, because the render that owns those
# keys never reaches that file again and no restart fixes it; under --all the
# same profile is a warning, because one odd workspace out of a fleet must not
# decide the exit code of a report that is still reading the rest of them.
#
# A subagent type the [subagents.models] block never names rides the parent's own
# model, which on a session-pinned lane is one box's queue - so a missing writer
# or skeptic key is a failure naming the --var that owns it (grok_subagents_lane,
# grok_review_lane) and a missing mapper or planner key is a warning, since some
# profiles let those ride the parent on purpose. Only the single-profile report
# says this: the sweep prints exactly one verdict line per workspace, so its own
# contract stays the width it was handed.
#
# A writer set whose every key names a session-pinned alias is the one lane state the
# render cannot leave behind: its own grok_subagents_lane default is agent-swarm, so a
# profile the stack still owns that pins all four writer keys drifted from that render
# rather than answering an operator. When its declared width is also past what the one
# box a session id resolves to can serve - the same PARALLEL the pinned verdict names -
# the width can never be filled, so that pair is a failure naming the --var that lifts
# the pin and the render's own default, and the note beside it names the coder.tf twin that declares that --var and the re-push that carries it. A profile the render does not own keeps the
# warning, because there a pinned fan-out is an operator's choice; and a width inside
# one box's streams stays a warning under the render too, because that one is reachable.
#
# The same rule now judges the mappers and the skeptics, whose aliases used to be
# consulted for presence and nothing more: a family whose every key names a session-pinned
# alias queues its whole wave behind the one box that alias resolves to, so it fails a
# profile the render owns once the declared width passes that box's PARALLEL, and stays a
# warning in a file no marker claims, at a width one box can fill, or with a key of the
# family missing. The planners are not judged - var.grok_plan_lane pins that family on
# purpose - and a family whose every alias is pin-lifted says nothing at all.
#
# The enabled key of [subagents] is read here and nowhere else in this CLI, which is the
# finding it exists to answer: both twins render enabled = true above the fleet-width
# echo, so a profile that says false has no fan-out to price, yet the width verdict used
# to call its max_concurrent the fleet's own width anyway. That pair is a failure under
# the render's marker and a warning in a file it does not own, and the lanes and depth
# phases say what their verdicts are worth while nothing spawns instead of certifying a
# a full-width session nothing in it can start. A value that is neither true nor false is
# refused the same way, because a run that cannot tell whether subagents spawn at all has
# no business printing an ok about how many of them fit.
#
# Related: scripts/mcp-check.sh (the same profile-read shape and the same two
#   stack markers), scripts/spark-configure.sh (the PARALLEL recipe the --parallel
#   default is read from), litellm/config.yaml (the deployments the swarm alias
#   spreads over, the other factor of the fleet's stream count),
#   tests/bats/grok-subagent-slots.bats (fleet_stream_count, the test-side twin of
#   the lib's derivation, which is what keeps the two from drifting),
#   templates/{workspace,devcontainer}/grok-config.toml.tftpl
#   and scripts/seed-dev-env.sh (the two renders that write the fleet-width
#   line), docs/troubleshooting.md#the-rendered-width-is-below-fleet-width (the
#   runbook the below-width note answers).

set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# @function resolve_repo_root
# Print the checkout this run reads its pins from: the first candidate holding a
# docker-compose.yml marker. A Bazel sandbox holds a copy of the tree, so the
# probe is a marker file and never a cwd assumption.
# Globals:
#   REPO_ROOT, GITHUB_WORKSPACE, PWD, SELF_DIR
# Arguments:
#   None
# Outputs:
#   The root on stdout, or one complaint line on stderr
# Returns:
#   0 with the root, 5 when no candidate holds the marker
resolve_repo_root() {
  local -a candidates=()
  local candidate
  if [ -n "${REPO_ROOT:-}" ]; then
    candidates+=("${REPO_ROOT}")
  fi
  if [ -n "${GITHUB_WORKSPACE:-}" ]; then
    candidates+=("${GITHUB_WORKSPACE}")
  fi
  candidates+=("${PWD}" "${SELF_DIR}" "${SELF_DIR}/..")
  for candidate in "${candidates[@]}"; do
    if [ -f "${candidate}/docker-compose.yml" ]; then
      printf '%s\n' "${candidate}"
      return 0
    fi
  done
  printf 'error: unresolvable repo root: no proven checkout in %s (need docker-compose.yml)\n' \
    "${candidates[*]}" >&2
  return 5
}

# @function find_lib
# Print the path one helper is reachable from: the resolved root first, then this
# script's own directory, so a runfiles copy still finds both halves.
# Globals:
#   SELF_DIR
# Arguments:
#   $1 - helper file name, relative to the lib directory
#   $2 - resolved repo root, possibly empty
# Outputs:
#   The helper path on stdout, or one complaint line on stderr
# Returns:
#   0 when the helper was found, 1 otherwise
find_lib() {
  local name="$1" root="${2:-}" candidate
  local -a candidates=()
  if [ -n "${root}" ]; then
    candidates+=("${root}/scripts/lib/${name}")
  fi
  candidates+=("${SELF_DIR}/lib/${name}")
  for candidate in "${candidates[@]}"; do
    if [ -f "${candidate}" ]; then
      printf '%s\n' "${candidate}"
      return 0
    fi
  done
  printf 'error: %s is not reachable from %s\n' "${name}" "${candidates[*]}" >&2
  return 1
}

REPO_ROOT_RESOLVED="$(resolve_repo_root || true)"
COMMON_LIB="$(find_lib common.sh "${REPO_ROOT_RESOLVED}")" || {
  printf 'error: subagent-check cannot run without its helpers: no scripts/lib/common.sh above\n' >&2
  exit 1
}
# shellcheck source=/dev/null
source "${COMMON_LIB}"
# recipe_parallel reads the per-box PARALLEL off the recipe that sets it, and
# scripts/spark-verify.sh reads the same figure through the same lib, so the
# reader lives in scripts/lib/spark_recipe.sh rather than being written down
# twice where a recipe change can move one copy and not the other.
SPARK_RECIPE_LIB="$(find_lib spark_recipe.sh "${REPO_ROOT_RESOLVED}")" || {
  printf 'error: subagent-check cannot run without its helpers: no scripts/lib/spark_recipe.sh above\n' >&2
  exit 1
}
# shellcheck source=/dev/null
source "${SPARK_RECIPE_LIB}"

# The --all sweep is the only path that touches the daemon, so scripts/lib/
# coder_api.sh is sourced inside that branch rather than here: stack_timeout
# bounds every daemon call and DOCKER_BIN may hold more than one word, and the
# single-profile path calls neither. A workspace boot reads one file, and it
# should not be able to fail because a daemon-side helper went missing.

# The LiteLLM PARALLEL a Spark box serves. It is the useful width once the writers
# ride a session-pinned lane, so the pinned warning names it instead of leaving the
# operator to go look it up. The number an actual run uses is read off the recipe
# that decides it (recipe_parallel, sourced from scripts/lib/spark_recipe.sh,
# reads it from scripts/spark-configure.sh, the one recipe an --apply there writes
# onto a box, and both the global PARALLEL the pinned-lane warning prints and the
# fleet derivation multiply it), so a recipe
# change moves this CLI's verdict with no edit here. This line is the fallback for a
# run that cannot reach the recipe, and it is also the one line the fleet-width
# agreement gate in
# tests/bats/grok-subagent-slots.bats reads as the per-box figure the recipe
# scripts/spark-configure.sh writes, so it stays exactly one assignment of
# digits and no other line here may take that form.
DEFAULT_PARALLEL=8
#
# @function derive_default_parallel
# Overwrite that last resort with the PARALLEL the recipe actually states, so the
# literal above answers only a run that cannot reach the recipe at all. This is the
# sibling CLI's derivation of the same name copied line for line - its body sits at
# scripts/spark-verify.sh:166 - because the global PARALLEL seeded below reads
# DEFAULT_PARALLEL, and a copy a recipe bump left behind would have the pinned-lane
# warning and the fleet-width comparison name a per-box ceiling no box was ever
# given. The recipe is asked through recipe_parallel with the fallback pinned to 0 --
# a figure no keys= line can carry -- which is how this tells "the recipe states 3"
# apart from "there was no recipe to read": the second answer leaves the literal
# alone instead of mistaking an unreadable recipe for a box that serves no streams.
# Globals:
#   DEFAULT_PARALLEL, SPARK_RECIPE, REPO_ROOT_RESOLVED, recipe_parallel
# Arguments:
#   None
# Outputs:
#   Sets DEFAULT_PARALLEL when the recipe states a figure; prints nothing
# Returns:
#   0, always
derive_default_parallel() {
  local probe="" saved="${DEFAULT_PARALLEL}"
  DEFAULT_PARALLEL=0
  probe="$(recipe_parallel)"
  DEFAULT_PARALLEL="${saved}"
  [[ ${probe} =~ ^[1-9][0-9]*$ ]] || return 0
  DEFAULT_PARALLEL="${probe}"
}
derive_default_parallel

# The aliases LiteLLM serves with the session pin lifted, so a fan-out on any one
# of them is placed over the least-busy box and spreads over the fleet. Every
# other alias rides the conversation's own pin, and one box's PARALLEL is then
# the whole width. Names from litellm/config.yaml; docs/litellm-routing.md has
# the routing arithmetic.
#
# Not the same roster as the pin lift, and do not reconcile the two. The source
# of truth for what LiteLLM serves unpinned is model_group_affinity_config in
# litellm/config.yaml, where the bench group is pin-lifted, and bench stays out
# of this list: its boxes are 15-24 tok/s llama.cpp servers serving whichever
# GGUF someone left loaded, one model at a time and sometimes down - an
# evaluation lane, not a lane to place a writer fan-out on.
UNPINNED_LANES="agent-swarm agent-explore agent-review agent-swarm-fast agent-swarm-high agent-swarm-low"
# The writer roles: every key var.grok_subagents_lane drives inside
# [subagents.models]. Read off the two twins it renders into
# (templates/workspace/grok-config.toml.tftpl and its devcontainer twin) and the
# seed that substitutes it (scripts/seed-dev-env.sh), which pin exactly these four.
# The rest of the block belongs to other variables and rides its own lane:
# explore/explorer on grok_explore_lane, plan/architect on grok_plan_lane, and
# reviewer/security-auditor on grok_review_lane. Reading only general-purpose is
# the blind spot this list closes: a render that leaves general-purpose on the
# swarm lane while pinning implementer, tester, or documenter to a session-pinned
# alias queues those writers behind one box's streams and still reads as healthy.
WRITER_ROLES="general-purpose implementer documenter tester"
# The group label for a writer role the profile never pins - no key in
# [subagents.models] - which places it on the parent's own session-pinned model,
# the same placement as a pinned alias. It is also what the writers_roles JSON
# value carries for such a role.
UNKEYED_LABEL="none"
# The other three families of [subagents.models], each from its own --var, read
# off the same two twins and in the order they render them: mappers on
# var.grok_explore_lane, planners on var.grok_plan_lane, skeptics on
# var.grok_review_lane. Together with WRITER_ROLES these ten are every subagent
# type the stack routes, so a type absent from the block is not routed at all -
# it rides the parent's own session-pinned model, which no other phase prints.
# The four are split from WRITER_ROLES because they are judged differently there
# and differently here: a writer or a skeptic left unkeyed is a failure, while a
# mapper or a planner riding the parent's model is a profile some operators write
# on purpose. The aliases the two of them do carry are judged on the writers' rule
# (check_family_lanes), and PLANNER_ROLES is the one family no alias verdict touches,
# because var.grok_plan_lane pins the planner to the parent's alias by design.
MAPPER_ROLES="explore explorer"
PLANNER_ROLES="plan architect"
SKEPTIC_ROLES="reviewer security-auditor"
# The two spellings of stack ownership, kept in step with STACK_MARKER_TEXT and
# STACK_MARKER_TOML in scripts/lib/config_seed.sh. The comment form is what the
# render writes; the plain key is what survives the CLI rewriting this file.
STACK_MARKER="managed-by: evo-t1-coder-stack"
STACK_MARKER_TOML="__evoT1Stack = true"

CONFIG=""
PARALLEL="${DEFAULT_PARALLEL}"
# PARALLEL_FROM_FLAG says whether the operator typed that figure or this run read it
# off the recipe. The fleet's derived width is the box count times PARALLEL either
# way, so --parallel still moves the number the machine channel carries - but a
# comment is only ever called stale against a figure the fleet itself states, so a
# run given --parallel compares and stays silent about it.
PARALLEL_FROM_FLAG=0
STRICT=0
# MARKER_JSON and PINNED_JSON hold the JSON literals true, false, or nothing for
# "never measured" (finish renders nothing as null), so the --json object answers
# the same two questions the prose verdicts answered.
MARKER_JSON=""
PINNED_JSON=""
# PINNED_CEILING carries the per-box figure a pinned writer set is bounded by - the
# same PARALLEL the pinned verdict prints - so the machine channel answers the question
# that verdict was priced on. It stays empty, and so null, wherever the writers spread.
PINNED_CEILING=""
MAX_CONCURRENT=""
# SAMPLING_LIMIT carries the second cap, the one that defaults to max_concurrent
# only while the key is absent. It is reported beside max_concurrent instead of
# over it, because a reader of the JSON channel has to be able to see that the two
# disagree - that disagreement is the drift the width phase prices its verdict on.
SAMPLING_LIMIT=""
FLEET_WIDTH=""
# SIDECAR names the fleet-width sidecar: the file the boot parks the same figure in
# beside config.toml ($HOME/.grok/.fleet-width), because the CLI strips every comment
# from the profile at session start and the `# fleet-width:` echo vanishes with them.
# The single-profile and sweep paths point it at their own read; empty is the state
# profile_fleet_width_sidecar falls back to the boot's own path in.
SIDECAR=""
# SIDECAR_DISPLAY carries the path the sidecar wording names: on the
# single-profile path it is SIDECAR itself, on the sweep the in-container path
# each row read. The row's own read lands in a host scratch file the row's
# rm -f removes at row end, so the wording names the copy the operator can go
# look at instead, and the fallback keeps it set wherever the wording can fire.
SIDECAR_DISPLAY=""
# FLEET_WIDTH_SRC names where the figure FLEET_WIDTH carries came from when the
# echo above max_concurrent is gone and the sidecar answered: "sidecar" is the
# fallback the width phase ran, "echo" (the default) is every other path. Findings
# that attribute a figure to the render's own line read this, so a sidecar-sourced
# width is never called the echo the render wrote.
FLEET_WIDTH_SRC=""
# FLEET_WIDTH_DERIVED carries what the fleet's own facts say its stream count is -
# fleet_stream_count, the swarm deployments times the PARALLEL this run uses -
# reported beside FLEET_WIDTH rather than over it, because the pair disagreeing is
# the finding: the comment the render wrote is a record of the fleet as it was when
# the template was pushed, and this is the fleet as it is. It stays empty, and so
# null, wherever the count cannot be reached, which is the state that leaves the run
# with no second opinion and no stale-render claim to make. The sweep row carries it
# beside the comment's own figure for the same reason: the row this CLI exists to
# surface is the one where those two numbers disagree.
FLEET_WIDTH_DERIVED=""
# STALE_WIDTH_SEVERITY carries which word the stale-comment body actually printed,
# because the finding and the sweep row's verdict field have to agree on it and only
# the body knows whether the marker or the direction decided. The sweep reads it
# straight back into SWEEP_VERDICT rather than re-deriving a severity a second way.
STALE_WIDTH_SEVERITY=""
# FAMILY_FINDING_SEVERITY is the same carry for the shared pinned-family body: the
# word it printed, for the sweep's lane verdict to agree with its own row's finding.
# It is reset on entry and left empty when the body printed nothing, and the
# single-profile path never reads it - only judge_lanes does.
FAMILY_FINDING_SEVERITY=""
# CHECK_PINS_SEVERITY carries the worst word check_pins printed across the families
# it found missing, empty when it printed nothing, so a sweep row can be upgraded to
# the fault the missing keys earned without re-deriving a severity a second way.
CHECK_PINS_SEVERITY=""
WRITERS_LANE=""
# WRITERS_ROLES_JSON carries every writer role with the alias it rides, as
# "role=alias" pairs comma-joined ("general-purpose=agent-swarm,implementer=agent").
# A role no key pins carries UNKEYED_LABEL. It is the per-role detail behind the
# single writers_lane value, which stays general-purpose's own lane.
WRITERS_ROLES_JSON=""
MAX_DEPTH=""
# LIMIT_BEHAVIOR carries the overflow policy the profile states, verbatim, and stays
# empty for the one state the machine channel must not have to guess at: no line at all.
# A profile that says "fail" answers "fail" rather than null, because null is the answer
# a profile that says nothing gives too, and a script reading the object cannot tell a
# refused wave from an undecided one otherwise. It is a global rather than a local
# because the phase that judges it and the JSON channel both read the same answer.
LIMIT_BEHAVIOR=""
# SLOT_CEILING carries this machine's own width: the smaller of the two caps
# [subagents] states, which is what a spawn really queues behind. It is read through
# session_width, the resolver the width phase prices its verdict on and the one
# ez-micro-plan's checker resolves the same way, so one profile is quoted the same
# number in both CLIs. It stays empty, and so null, wherever the profile offers no
# usable positive integer in either key.
SLOT_CEILING=""
# SWEEP_* hold the workspace the current sweep row is about. They are globals
# rather than arguments because every profile reader the sweep reuses is
# CONFIG-driven, and judge_width and sweep_finish both need the same row.
# SWEEP_RUNNING carries the JSON literals true and false, or nothing for a
# state docker did not report; SWEEP_REMEDY carries the coder update command, or
# nothing for "nothing to fix", which sweep_finish prints as null; SWEEP_JSON
# accumulates one object per workspace for the --json printout.
SWEEP_TMP=""
SWEEP_WORKSPACE=""
SWEEP_OWNER=""
SWEEP_CONTAINER=""
SWEEP_RUNNING=""
SWEEP_VERDICT=""
SWEEP_REMEDY=""
SWEEP_JSON=""

# @function finish
# Close the run: the summary line, the machine-readable object under --json, and
# the exit code that answers the same question both printouts just answered.
# Globals:
#   JSON_MODE, STRICT, SUMMARY_OK, SUMMARY_WARN, SUMMARY_FAIL, CONFIG,
#   MARKER_JSON, PINNED_JSON, PINNED_CEILING, MAX_CONCURRENT, SAMPLING_LIMIT,
#   FLEET_WIDTH, FLEET_WIDTH_DERIVED, WRITERS_LANE, WRITERS_ROLES_JSON, MAX_DEPTH,
#   LIMIT_BEHAVIOR, SLOT_CEILING, LIVE_SESSIONS, LIVE_WINDOW, JSON_ESCAPE_SED
# Arguments:
#   None
# Outputs:
#   The summary, and one flat JSON object on stdout under --json
# Returns:
#   Nothing: exits 0, or 1 on a failure (or a warning under --strict)
finish() {
  summary
  if [ -n "${JSON_MODE:-}" ]; then
    local verdict="ok"
    [ "${SUMMARY_WARN:-0}" -gt 0 ] && verdict="warning"
    [ "${SUMMARY_FAIL:-0}" -gt 0 ] && verdict="error"
    printf '{"config":"%s","marker":%s,"max_concurrent":%s,"sampling_limit":%s,"fleet_width":%s,"fleet_width_derived":%s,"writers_lane":%s,"writers_roles":%s,"pinned":%s,"pinned_ceiling":%s,"max_depth":%s,"limit_behavior":%s,"slot_ceiling":%s,"live_sessions":%s,"live_window_s":%s,"verdict":"%s","ok":%d,"warnings":%d,"failed":%d}\n' \
      "$(json_escape "${CONFIG}")" "${MARKER_JSON:-null}" \
      "$(json_value "${MAX_CONCURRENT}")" "$(json_value "${SAMPLING_LIMIT}")" \
      "$(json_value "${FLEET_WIDTH}")" "$(json_value "${FLEET_WIDTH_DERIVED}")" \
      "$(json_value "${WRITERS_LANE}")" "$(json_value "${WRITERS_ROLES_JSON}")" "${PINNED_JSON:-null}" \
      "$(json_value "${PINNED_CEILING}")" \
      "$(json_ceiling "${MAX_DEPTH}")" "$(json_ceiling "${LIMIT_BEHAVIOR}")" \
      "$(json_value "${SLOT_CEILING}")" "$(json_value "${LIVE_SESSIONS:-}")" "$(json_value "${LIVE_WINDOW:-}")" "${verdict}" \
      "${SUMMARY_OK:-0}" "${SUMMARY_WARN:-0}" "${SUMMARY_FAIL:-0}"
  fi
  if [ "${SUMMARY_FAIL:-0}" -gt 0 ]; then
    exit 1
  fi
  if [ "${STRICT}" = "1" ] && [ "${SUMMARY_WARN:-0}" -gt 0 ]; then
    exit 1
  fi
  exit 0
}

# @function usage
# Print how to run this CLI.
# Globals:
#   None
# Arguments:
#   None
# Outputs:
#   The usage block on stdout
# Returns:
#   0
usage() {
  cat <<'USAGE'
usage: bazelisk run //scripts:subagent-check -- [--config PATH] [--parallel N]
                                              [--json] [--strict] [-h|--help]
       bazelisk run //scripts:subagent-check -- --all [--json] [--strict]

Proves the subagent width a session gets: the rendered max_concurrent against
the fleet width the same render wrote above it, the writers' lane in
[subagents.models], and max_depth. The default path reads one file; it needs no
network and no docker.

--all sweeps instead: every workspace container on this host's docker daemon,
each judged against the fleet-width its own render wrote, with the one coder
update command that clears a stale stored parameter printed per offender. That
path needs the docker CLI and only runs on the stack host - inside a workspace
or the contributor dev container docker addresses that container's own sidecar.
It starts nothing, stops nothing, rewrites nothing, and runs no coder command; the
one thing it does to a running container is docker exec a read of the profile that
workspace's own boot already rendered.

Options: --config (default $HOME/.grok/config.toml; with HOME unset this run
refuses rather than judge whoever's profile that path holds), --parallel (the
LiteLLM PARALLEL each Spark box serves, the useful width on a pinned lane; its
default is read from the recipe in scripts/spark-configure.sh), --all (the host
sweep; refused with --config), --strict (a warning fails the run), --json (one
flat object on stdout, prose on stderr; under --all that is one object per
workspace), -h/--help.

The width phase prices its verdict on the smaller of max_concurrent and
sampling_limit, because sampling_limit only defaults to max_concurrent while the
key is absent, and it questions a width above the fleet's streams in either
direction: below is the persisted --var, above queues the extra spawns in LiteLLM,
and a width that is 0, negative, or not a number admits no subagent at all - that
last one fails the run and says the comparison was refused rather than skipping it.

The lanes phase fails a profile the stack still owns when every writer key names a
session-pinned alias and the declared width sits past the one box's PARALLEL that
alias can serve - the render's own grok_subagents_lane default is agent-swarm, the
pin-lifted alias that places a fan-out on every box. The same writer set in a profile
the render does not own, or a width inside one box's streams, stays a warning. The
mappers and the skeptics are judged on that same rule against their own --vars
(grok_explore_lane, grok_review_lane): a family with every key pinned to a session-pinned
alias fails the render's own profile at a width past one box and warns elsewhere, while a
family that rides pin-lifted aliases says nothing and the planners stay pinned on purpose.

The [subagents] enabled key decides whether any of that is worth saying: both twins
render enabled = true, so a profile that says false has no fan-out to price, and the
width phase refuses the ok with a failure under the render's marker or a warning in a
file it owns itself, while the lanes and depth phases say their verdicts judge nothing.

The ceiling phase reports this machine's own width instead of the fleet's: the slot
ceiling a spawn queues behind, which is the smaller of max_concurrent and sampling_limit
where the profile carries both, the writer roles split by whether they ride a pin-lifted
alias (a wave spreads over every box) or a session-pinned alias or no key at all (one
box), and a pointer at the reflection family's sweeper, which is where the measured peak
of a real fan-out is printed. That phase counts nothing, and it states no peak of its
own: it reads only what the profile says and names the command that measures the rest.

Exit: 0 clean or warned, 1 on any failure (or a warning under --strict),
2 on a usage error.
USAGE
}

# @function usage_error
# Print one usage complaint and exit 2, so a typo is never mistaken for a result.
# Globals:
#   None
# Arguments:
#   $1 - the complaint
# Outputs:
#   The complaint on stderr, plus the usage block on stdout
# Returns:
#   Nothing: exits 2
usage_error() {
  printf 'error: %s\n' "$1" >&2
  # The --json contract is one object on stdout and nothing beside it, and a
  # caller that pipes stdout straight into a parser cannot strip a usage block
  # it was never told to expect; -h/--help still answers on stdout.
  usage >&2
  exit 2
}

# @function profile_table
# Print the body of one top-level table of the profile - the lines between its
# header and the next one - so every reader below asks about one table instead
# of about the whole file. TOML lets an operator pad the brackets, indent the
# line, or end it with a comment, and all three name the same table, so the
# header is compared only after the padding, the brackets and the comment come
# off it. That exact comparison is the point: an unanchored veto keeps
# [subagents.models] inside [subagents], and a key in another table reported as
# this session's setting is precisely the confident wrong number this CLI must
# never print.
# Globals:
#   CONFIG
# Arguments:
#   $1 - the table to slice
# Outputs:
#   The table's lines on stdout, nothing when the file or the table is absent
# Returns:
#   0, always: a failing reader would reach the caller's assignment through
#   pipefail and abort a strict-mode script over a file that has no such table
profile_table() {
  local want="${1:-}"
  [ -n "${want}" ] && [ -r "${CONFIG}" ] || return 0
  awk -v want="${want}" '
    /^[[:space:]]*\[/ {
      header = $0
      sub(/[[:space:]]*#.*$/, "", header)
      sub(/^[[:space:]]+/, "", header)
      sub(/[[:space:]]+$/, "", header)
      sub(/^\[/, "", header)
      sub(/\]$/, "", header)
      sub(/^[[:space:]]+/, "", header)
      sub(/[[:space:]]+$/, "", header)
      inside = (header == want)
      next
    }
    inside { print }
  ' "${CONFIG}" 2>/dev/null
  return 0
}

# @function profile_has_table
# Succeed when the profile opens that table at all. The width phase needs this
# to tell "the table is missing" from "the table is there and carries no such
# line": the first is a profile that predates the render and wants a restart,
# the second is a hand edit that a restart will not fix, and telling an operator
# to restart for the wrong one of the two is how a session is burned.
# Globals:
#   CONFIG
# Arguments:
#   $1 - the table to look for
# Outputs:
#   Nothing; the exit status is the answer
# Returns:
#   0 when the header is there, 1 when it is not
profile_has_table() {
  local want="${1:-}" found=""
  [ -n "${want}" ] && [ -r "${CONFIG}" ] || return 1
  # The same header normaliser as profile_table, kept in its own awk program so
  # each reader stays readable; the test over both fixtures is what keeps the two
  # copies of the normalisation from drifting apart.
  found="$(awk -v want="${want}" '
    /^[[:space:]]*\[/ {
      header = $0
      sub(/[[:space:]]*#.*$/, "", header)
      sub(/^[[:space:]]+/, "", header)
      sub(/[[:space:]]+$/, "", header)
      sub(/^\[/, "", header)
      sub(/\]$/, "", header)
      sub(/^[[:space:]]+/, "", header)
      sub(/[[:space:]]+$/, "", header)
      if (header == want) { print "y"; exit }
    }
  ' "${CONFIG}" 2>/dev/null)" || found=""
  [ "${found}" = "y" ]
}

# @function profile_carries_marker
# Print nothing and answer whether the profile still carries either stack marker, so
# every phase that grades a file by who owns it asks one question instead of
# restating the grep. The two spellings are the comment the render writes and the
# TOML key a hand-edited file keeps after the comment is lost, and a file with
# neither is one the render never touches again, which is why the profile phase calls
# that a failure while a missing key inside it is only a warning: a restart restores
# one and cannot reach the other.
# Globals:
#   CONFIG, STACK_MARKER, STACK_MARKER_TOML
# Arguments:
#   None
# Outputs:
#   None
# Returns:
#   0 when either marker is present, 1 when the file holds neither or cannot be read
profile_carries_marker() {
  [ -n "${CONFIG}" ] &&
    grep -qsF -e "${STACK_MARKER}" -e "${STACK_MARKER_TOML}" "${CONFIG}"
}

# @function profile_line
# Print the value of one key inside the [subagents] table, and nothing when the
# table or the key is absent. The trailing class is [[:space:]] rather than
# end-of-line so a CRLF profile still reads, and a trailing TOML comment is
# allowed because hand-narrowing the width for a pinned lane is the documented
# operator move and annotating it is normal. A leading + is accepted for the same
# reason: it is valid TOML for a positive integer.
# Globals:
#   CONFIG
# Arguments:
#   $1 - the key to read; a bare word, since it is interpolated into the sed
# Outputs:
#   The digits on stdout, nothing when the key is absent
# Returns:
#   0, always: a failing reader would reach the caller's assignment through
#   pipefail and abort a strict-mode script over a file that has no such key
profile_line() {
  local key="${1:-}" value=""
  # The key lands inside an s/// expression, so it stays a bare word: every
  # caller passes a literal today, and a key carrying the delimiter would turn a
  # reader into a sed syntax error instead of a clean nothing.
  case "${key}" in
    "" | *[!A-Za-z0-9_]*) return 0 ;;
  esac
  value="$(profile_table subagents |
    sed -nE "s/^[[:space:]]*\"?${key}\"?[[:space:]]*=[[:space:]]*\+?([0-9][0-9]*)([[:space:]]*#.*)?[[:space:]]*\$/\1/p" |
    head -n 1)" || value=""
  # A hand-edited profile can carry 04. JSON has no leading zeros, and a numeric
  # test reads one as octal and dies on 08, so the digits leave here canonical.
  value="$(printf '%s' "${value}" | sed 's/^0*\([0-9]\)/\1/')"
  printf '%s' "${value}"
}

# @function profile_int
# Print one integer key of the profile's [subagents] table, or nothing. The value
# is constrained to digits, so a commented-out or stringified value cannot read as
# a width.
# Globals:
#   CONFIG
# Arguments:
#   $1 - the key to read
# Outputs:
#   The integer on stdout, nothing when the key is absent
# Returns:
#   0, always (see profile_line for why a reader here never fails)
profile_int() {
  profile_line "${1:-}"
}

# @function profile_raw_value
# Print what sits to the right of one key's `=` inside [subagents] before anything
# judges it - digits, a sign, quotes, a word - with a trailing TOML comment and the
# padding around it taken off. profile_line answers "absent" for every shape it
# cannot read, which left a hand-edited max_concurrent = "4" and a width of 0
# indistinguishable from a table that never carried the line, and those two states
# want different orders: one is a value an operator edits, the other is a render
# that has not run. Nothing here decides whether the text is a width; it only keeps
# the difference between "no line" and "a line that is not a width" readable.
# Globals:
#   CONFIG
# Arguments:
#   $1 - the key to read; a bare word, since it is interpolated into the sed
# Outputs:
#   The raw text on stdout, nothing when the line is absent or carries nothing
# Returns:
#   0, always: a failing reader would reach the caller's assignment through
#   pipefail and abort a strict-mode script over a file that has no such key
profile_raw_value() {
  local key="${1:-}" value=""
  case "${key}" in
    "" | *[!A-Za-z0-9_]*) return 0 ;;
  esac
  value="$(profile_table subagents |
    sed -nE "s/^[[:space:]]*\"?${key}\"?[[:space:]]*=[[:space:]]*(.*)\$/\1/p" |
    head -n 1 |
    sed -E 's/[[:space:]]*#.*$//; s/[[:space:]]+$//')" || value=""
  printf '%s' "${value}"
}

# @function profile_fleet_width_line
# Print the raw line the render writes directly above max_concurrent, or nothing. It
# is read from that one position on purpose: scoping to the table was not enough,
# because a stray copy of the same comment earlier in the table otherwise beat the
# render's own line and the width phase then ordered the operator to set the width to
# a number nobody chose. The key may carry the quotes a CLI rewrite leaves on it,
# because profile_line accepts them: every reader of that line has to call the same
# line a width line, or a quoted profile reads as a width to one and as a table that
# never carried the key to the other, and the width then leaves the run without ever
# being compared. That is why the digit reader and the state reader below both come
# through here rather than each carrying its own copy of this walk.
# Globals:
#   CONFIG
# Arguments:
#   None
# Outputs:
#   The line above the width on stdout, nothing when there is none
# Returns:
#   0, always (see profile_int for why a reader here never fails)
profile_fleet_width_line() {
  local line=""
  line="$(profile_table subagents |
    awk '
      /^[[:space:]]*$/ { next }
      /^[[:space:]]*"?max_concurrent"?[[:space:]]*=/ { print prev; exit }
      { prev = $0 }
    ' |
    head -n 1)" || line=""
  printf '%s' "${line}"
}

# @function profile_fleet_width
# Print the integer on the `# fleet-width:` comment the render writes on the line
# directly above max_concurrent, or nothing. Leading zeros come off, because a width
# of 015 is the 15 the render meant. Nothing here decides whether the line above the
# width was meant to be that comment - it answers nothing for a comment that carries
# no number, which is a state profile_fleet_width_comment_state tells apart from a
# table that never carried the line at all, because the two want different orders:
# one is a comment the operator can go read, the other is a render that has not run.
# Globals:
#   CONFIG, profile_fleet_width_line
# Arguments:
#   None
# Outputs:
#   The integer on stdout, nothing when the line is absent or unreadable
# Returns:
#   0, always (see profile_int for why a reader here never fails)
profile_fleet_width() {
  local value=""
  value="$(profile_fleet_width_line |
    sed -nE 's/^[[:space:]]*#[[:space:]]*fleet-width:[[:space:]]*([0-9][0-9]*)([[:space:]]*\([^)]*\))?([[:space:]]*#.*)?[[:space:]]*$/\1/p')" || value=""
  value="$(printf '%s' "${value}" | sed 's/^0*\([0-9]\)/\1/')"
  printf '%s' "${value}"
}

# @function profile_fleet_width_comment_state
# Print whether the line above max_concurrent is the comment the render writes or
# simply not that comment, so a render that wrote `# fleet-width: ten` is not waved
# through with the sentence that belongs to a profile predating the line entirely.
# The match is the digit reader's own prefix, taken from the same line the digit
# reader read: a line one calls a fleet-width comment and the other calls no comment
# is how a comment with an unreadable figure went missing twice.
# Globals:
#   CONFIG, profile_fleet_width_line
# Arguments:
#   None
# Outputs:
#   "present" or "absent" on stdout
# Returns:
#   0, always (a reader here never fails)
profile_fleet_width_comment_state() {
  local line=""
  line="$(profile_fleet_width_line)"
  if [[ ${line} =~ ^[[:space:]]*#[[:space:]]*fleet-width: ]]; then
    printf 'present'
  else
    printf 'absent'
  fi
  return 0
}

# @function profile_fleet_width_sidecar
# Print the integer the boot parked in the fleet-width sidecar, or nothing. The CLI
# strips every comment from config.toml at session start, so the `# fleet-width:`
# echo above max_concurrent is gone from every out-of-boot reader of a live
# workspace; boot writes the same figure to the sidecar - $HOME/.grok/.fleet-width,
# the sibling it never re-serializes - and this reader is how the width phases still
# price it. $SIDECAR names the file and falls back to the boot's own path when it is
# empty, which is the single-profile and sweep paths pointing it at their own read.
# The figure comes off the echo's own extractor, so an optional ` (note)` tail is
# tolerated the same way and leading zeros come off, and only the first line that
# matches is read, so a sidecar carrying more than one line still answers with one
# integer. A missing file, or one with no readable figure on the line, prints
# nothing rather than failing - and so does an unreadable one, whose stderr stays
# off the report: the caller keeps its "predates it" order for that state, and a
# reader here never errors.
# Globals:
#   SIDECAR, HOME
# Arguments:
#   None
# Outputs:
#   The integer on stdout, nothing when the sidecar is absent or malformed
# Returns:
#   0, always (see profile_int for why a reader here never fails)
profile_fleet_width_sidecar() {
  local path="${SIDECAR}" value=""
  if [ -z "${path}" ]; then
    path="${HOME:-}/.grok/.fleet-width"
  fi
  [ -f "${path}" ] || return 0
  value="$(sed -nE 's/^[[:space:]]*#[[:space:]]*fleet-width:[[:space:]]*([0-9][0-9]*)([[:space:]]*\([^)]*\))?([[:space:]]*#.*)?[[:space:]]*$/\1/p' \
    "${path}" 2>/dev/null | head -n 1)" || value=""
  value="$(printf '%s' "${value}" | sed 's/^0*\([0-9]\)/\1/')"
  printf '%s' "${value}"
}

# @function subagents_enabled_state
# Print which of its four states the enabled key of [subagents] is in, so no phase
# prices a fan-out the profile switched off. Both twins write `enabled = true` on the
# line above the fleet-width echo, so only the word false closes the fan-out; an
# absent key is a profile that predates the render and stays judged the way it was,
# and any other text - a yes, a 1, a value this CLI cannot call a TOML boolean -
# leaves the run unable to say whether subagents spawn at all, which is not a state
# to certify a 15-wide wave from either. Surrounding quotes come off first, because a
# CLI rewrite quotes that word the same way it quotes the width.
# Globals:
#   CONFIG
# Arguments:
#   None
# Outputs:
#   "on", "off", "unreadable", or "absent" on stdout
# Returns:
#   0, always (a reader here never fails)
subagents_enabled_state() {
  local value=""
  value="$(profile_raw_value enabled)"
  if [ -z "${value}" ]; then
    printf 'absent'
    return 0
  fi
  value="${value%\"}"
  value="${value#\"}"
  case "${value}" in
    true) printf 'on' ;;
    false) printf 'off' ;;
    *) printf 'unreadable' ;;
  esac
  return 0
}

# @function subagents_fanout_off
# Succeed when the enabled key says no subagent spawns, or says something this run
# cannot read as a yes. One predicate rather than a two-way test copied into every
# phase: a phase that asks the question its own way is how one verdict kept printing
# an ok over a profile whose fan-out does not exist.
# Globals:
#   CONFIG, subagents_enabled_state
# Arguments:
#   None
# Outputs:
#   None
# Returns:
#   0 when the key is off or unreadable, 1 when it is on or absent
subagents_fanout_off() {
  local state=""
  state="$(subagents_enabled_state)"
  [ "${state}" = "off" ] || [ "${state}" = "unreadable" ]
}

# @function profile_role_lane
# Print the value of one key inside [subagents.models], or nothing when the block,
# the key, or the file is absent. The key comes from this script's own constants
# (WRITER_ROLES, MAPPER_ROLES, PLANNER_ROLES, SKEPTIC_ROLES), never from argv, so it
# needs no escaping beyond the quotes a hand-edited profile may or may not carry
# around it.
# Globals:
#   CONFIG
# Arguments:
#   $1 - the key to read
# Outputs:
#   The alias on stdout, nothing when nothing pins that key
# Returns:
#   0, always (see profile_int for why a reader here never fails)
profile_role_lane() {
  local key="${1:-}" value=""
  [ -n "${key}" ] || return 0
  value="$(profile_table subagents.models |
    sed -nE "s/^[[:space:]]*\"?${key}\"?[[:space:]]*=[[:space:]]*\"([^\"]*)\".*/\1/p" |
    head -n 1)" || value=""
  printf '%s' "${value}"
}

# @function profile_writers_lane
# Print the value of general-purpose inside [subagents.models] - the lane the
# writer a fan-out spawns without naming a type rides - or nothing when the block
# or the key is absent, which is the state where the writers inherit the parent's
# own pinned model. The whole writer set is WRITER_ROLES; this one key is what the
# writers_lane JSON field reports, because it is the type a spawn gets by default.
# Globals:
#   CONFIG
# Arguments:
#   None
# Outputs:
#   The alias on stdout, nothing when nothing pins the writers
# Returns:
#   0, always (see profile_int for why a reader here never fails)
profile_writers_lane() {
  profile_role_lane general-purpose
}

# @function family_lane_groups
# Pair each role of one [subagents.models] family with the alias it rides, in the
# order the family's own constant names them, one line per distinct alias. This is the
# reader writers_lane_groups delegates to, so the phase that judges the writers'
# spread judges another family's spread over the same grouping instead of a second
# parser that can drift from the first. A role the block never pins groups under
# UNKEYED_LABEL, which is check_pins' finding to call, not this one's.
# Globals:
#   CONFIG, UNKEYED_LABEL
# Arguments:
#   $1 - the roles to pair, space-separated (MAPPER_ROLES, SKEPTIC_ROLES, ...)
# Outputs:
#   One "<alias><TAB>role,role" line per distinct alias, in first-seen order
# Returns:
#   0, always
family_lane_groups() {
  local want="${1:-}" role lane i found
  local -a aliases=() roles=()
  for role in ${want}; do
    lane="$(profile_role_lane "${role}")"
    [ -n "${lane}" ] || lane="${UNKEYED_LABEL}"
    found=""
    i=0
    while [ "${i}" -lt "${#aliases[@]}" ]; do
      if [ "${aliases[i]}" = "${lane}" ]; then
        roles[i]="${roles[i]},${role}"
        found=1
        break
      fi
      i=$((i + 1))
    done
    if [ -z "${found}" ]; then
      aliases+=("${lane}")
      roles+=("${role}")
    fi
  done
  i=0
  while [ "${i}" -lt "${#aliases[@]}" ]; do
    printf '%s\t%s\n' "${aliases[i]}" "${roles[i]}"
    i=$((i + 1))
  done
  return 0
}

# @function writers_lane_groups
# Pair every writer role with the alias it rides, so the lanes phase can tell one
# alias shared by the whole writer set - the state the render writes - from a
# render that split them, which is what quietly caps a fan-out at one box. A role
# with no key in [subagents.models] groups under UNKEYED_LABEL, because it rides
# the parent's own session-pinned model. The grouping is family_lane_groups' and is
# not restated here, so no second copy of it can drift from the one the other
# families are grouped by.
# Globals:
#   CONFIG, WRITER_ROLES, family_lane_groups
# Arguments:
#   None
# Outputs:
#   One "<alias><TAB>role,role" line per distinct alias, in the order WRITER_ROLES
#   first names each alias, on stdout
# Returns:
#   0, always
writers_lane_groups() {
  family_lane_groups "${WRITER_ROLES}"
}

# @function is_unpinned_lane
# Succeed for an alias LiteLLM serves with the session pin lifted, which is the
# only way a fan-out reaches more than one box.
# Globals:
#   UNPINNED_LANES
# Arguments:
#   $1 - the alias to judge
# Outputs:
#   None
# Returns:
#   0 when the alias is pin-lifted, 1 otherwise
is_unpinned_lane() {
  local lane="${1:-}" candidate
  for candidate in ${UNPINNED_LANES}; do
    if [ "${lane}" = "${candidate}" ]; then
      return 0
    fi
  done
  return 1
}

# @function check_profile
# The profile phase: is the file there at all, and does the stack render still
# own it. A file nobody owns is a failure rather than a warning, because the
# render that writes fleet-width, the width and the lane pins never touches it
# again, so a restart cannot fix what this phase just found.
# Globals:
#   CONFIG, STACK_MARKER, STACK_MARKER_TOML, MARKER_JSON
# Arguments:
#   None
# Outputs:
#   The phase line and its ok or error line
# Returns:
#   0 when there is a profile to read, 1 when there is none (the caller stops and
#   summarizes; the rest of the phases have nothing to read)
check_profile() {
  phase "the profile"
  if [ ! -f "${CONFIG}" ]; then
    MARKER_JSON=""
    fail_item "no profile at ${CONFIG}"
    return 1
  fi
  # A file that exists but cannot be read has to be said here, once. Every reader
  # below swallows its EACCES and answers "absent", which would otherwise leave
  # this run printing a restart order for a file a restart cannot reach.
  if [ ! -r "${CONFIG}" ]; then
    MARKER_JSON=""
    fail_item "${CONFIG} is not readable by this user - fix its mode, a restart cannot"
    return 1
  fi
  if profile_carries_marker; then
    MARKER_JSON=true
    ok "stack-managed (the startup render still owns this file)"
  else
    MARKER_JSON=false
    fail_item "${CONFIG} carries neither stack marker"
  fi
  return 0
}

# @function session_width
# Print the width a session actually gets and the key it came from, tab-joined.
# max_concurrent alone is the shipped state. sampling_limit alone is the width when
# max_concurrent is absent, because that key defaults to max_concurrent only while
# it is not there at all - so a profile that carries it and not the other is priced
# on it, not reported as missing. A profile carrying both is priced on the smaller,
# which is the cap a spawn really queues behind. The two are ordered on their digit
# strings, length first and then order, because a run long enough to be a typo
# reaches here too and bash errors on the arithmetic test instead of answering.
# Globals:
#   None
# Arguments:
#   $1 - max_concurrent as profile_int read it, possibly empty
#   $2 - sampling_limit as profile_int read it, possibly empty
# Outputs:
#   "<width><TAB><key>" on stdout, nothing when neither key is there
# Returns:
#   0, always
session_width() {
  local maxc="${1:-}" sampling="${2:-}" width="" key=""
  if [ -n "${maxc}" ] && [ -n "${sampling}" ]; then
    if [ "${#sampling}" -lt "${#maxc}" ] ||
      { [ "${#sampling}" -eq "${#maxc}" ] && [[ ${sampling} < ${maxc} ]]; }; then
      width="${sampling}"
      key="sampling_limit"
    else
      width="${maxc}"
      key="max_concurrent"
    fi
  elif [ -n "${maxc}" ]; then
    width="${maxc}"
    key="max_concurrent"
  elif [ -n "${sampling}" ]; then
    width="${sampling}"
    key="sampling_limit"
  else
    return 0
  fi
  printf '%s\t%s' "${width}" "${key}"
}

# @function over_fleet_finding
# Count the one finding a width above the fleet's streams earns, in the words both
# channels print, so the sweep and the single-profile run cannot disagree about what
# the same number means - the reason they already share every reader. A warning
# normally and an error under --strict, the same promotion the below-width finding
# gets there and the one the past-the-parameter-ceiling pair above already answers
# to. The width is passed as the label the phase prints with, because a session
# capped by sampling_limit is not capped by max_concurrent and must not be told it
# is.
# Globals:
#   STRICT, SUMMARY_WARN, SUMMARY_FAIL
# Arguments:
#   $1 - the "<key> = <width>" label to print
#   $2 - the fleet's stream count it was compared against
#   $3 - where that count came from, so the operator can go check it
# Outputs:
#   One "warning:" or "error:" line naming both numbers
# Returns:
#   0, always (the counters decide the exit code)
over_fleet_finding() {
  local label="${1:-}" ceiling="${2:-}" source="${3:-}" line=""
  line="${label} is above the fleet width ${ceiling} (${source}) - past the fleet's streams the extra spawns queue in LiteLLM"
  if [ "${STRICT}" = "1" ]; then
    fail_item "${line}"
  else
    warn "${line}"
  fi
}

# @function derive_fleet_width
# Print the fleet's stream count for this run, or nothing when the deployments cannot
# be counted. fleet_stream_count multiplies by the figure recipe_parallel reads, which
# is the right answer while the recipe is what this run trusts and is the wrong one
# once --parallel has outranked it: an operator who says a box serves 8 wants the
# derived width, and the machine channel, to say 8 per box too. So the lib's product is
# rescaled onto PARALLEL, which is that figure already (main parks --parallel in it, or
# the recipe's answer). The product is boxes x per-box by construction, so the division
# is exact and no rounding can invent a stream.
# Globals:
#   PARALLEL, fleet_stream_count, recipe_parallel
# Arguments:
#   None
# Outputs:
#   The product on stdout, nothing when the fleet cannot be counted
# Returns:
#   0, always (an unreachable count is a state the width phase answers, not a failure)
derive_fleet_width() {
  local product="" per_box="" boxes=""
  product="$(fleet_stream_count)"
  if [ -z "${product}" ]; then
    printf ''
    return 0
  fi
  per_box="$(recipe_parallel)"
  if [ "${per_box}" = "${PARALLEL}" ]; then
    printf '%s' "${product}"
    return 0
  fi
  [[ ${per_box} =~ ^[1-9][0-9]*$ ]] || {
    printf ''
    return 0
  }
  [[ ${PARALLEL} =~ ^[1-9][0-9]*$ ]] || {
    printf ''
    return 0
  }
  boxes=$((product / per_box))
  printf '%s' "$((boxes * PARALLEL))"
}

# @function fleet_width_is_derivable
# Succeed only when the per-box half of that product is a figure the fleet states, so
# the width phase may call a comment stale against it. Two states say otherwise, and
# both were condemning correct comments from a number this run made up: a recipe no
# run can reach answers DEFAULT_PARALLEL, which is the fallback the lib documents as
# "no recipe was reachable, so this run assumed it", and --parallel is a figure an
# operator typed rather than one the fleet agreed to. The fallback is told from the
# recipe's own answer by asking recipe_parallel with DEFAULT_PARALLEL set to a figure
# no recipe line can carry - its reader takes only [1-9] led digits - so this stays one
# read of the recipe rather than a second copy of its pattern.
# Globals:
#   PARALLEL_FROM_FLAG, DEFAULT_PARALLEL, recipe_parallel
# Arguments:
#   None
# Outputs:
#   None
# Returns:
#   0 when the per-box figure came off the recipe, 1 when it was assumed or supplied
fleet_width_is_derivable() {
  local probe="" saved="${DEFAULT_PARALLEL:-}"
  if [ "${PARALLEL_FROM_FLAG}" = "1" ]; then
    return 1
  fi
  DEFAULT_PARALLEL=0
  probe="$(recipe_parallel)"
  DEFAULT_PARALLEL="${saved}"
  [ "${probe}" != "0" ]
}

# @function stale_fleet_width_finding
# Count the one finding a render that no longer describes the fleet earns, and be the
# only verdict that width gets. The `# fleet-width:` comment is written from
# var.grok_swarm_width at push time, so it freezes the fleet as of that push; the
# derived count reads the deployments and the recipe that exist now, and where the two
# disagree it is the comment that is wrong - the pair agreeing used to be the ok that
# certified a shrunken fleet as the shipped state. The two directions are not the same
# risk, so the caller names which one it found: claiming MORE streams than the fleet
# holds prices a wave nobody serves and takes the severity every render-owned key
# already answers to (an error under the stack's own marker, a warning in a file no
# marker claims); claiming FEWER is the documented fleet-shrink - fewer SPARKn_HOST
# entries in the environment, which the derived count follows while the pushed comment
# cannot - and is safe to run, so it warns whatever owns the file. A comment that is
# present and carries no number takes the first rule, because nothing in the file can
# be shown to be the conservative kind, and an unknown kind is a caller bug landing on
# the error path, the way report_by_severity treats one. Both channels call this one
# body, so the sweep and a single run cannot grade one stale render two ways, and the
# word it chose is left in STALE_WIDTH_SEVERITY for the sweep row to carry.
# Globals:
#   CONFIG, STALE_WIDTH_SEVERITY, FLEET_WIDTH_SRC, SIDECAR, SIDECAR_DISPLAY
# Arguments:
#   $1 - the "<key> = <width>" label the width phase read, for the sentence
#   $2 - the figure the '# fleet-width:' comment carries
#   $3 - the figure the fleet's own facts give, which outranks it
#   $4 - "over", "conservative", or "unreadable"; anything else is judged as "over"
# Outputs:
#   One "error:" or "warning:" line naming both figures, then one "note:" naming the
#   re-push and the parameter refresh that clear it
# Returns:
#   0, always (the counters decide the exit code)
stale_fleet_width_finding() {
  local label="${1:-}" declared="${2:-}" derived="${3:-}" kind="${4:-over}"
  local sev="" line="" tail="" refresh="" src=""
  # Where the figure came from decides the name the finding gives it: the echo the
  # render wrote, or the sidecar boot parked beside the profile when the CLI had
  # already stripped that echo. A sidecar-sourced width is never called the render's
  # own line, and the echo wording stays the byte the tests and the docs pin.
  if [ "${FLEET_WIDTH_SRC:-echo}" = "sidecar" ]; then
    src="the fleet-width sidecar ${SIDECAR_DISPLAY:-${SIDECAR}} that boot parked"
  else
    src="the '# fleet-width:' this render wrote"
  fi
  case "${kind}" in
    conservative)
      sev="warning"
      tail="${label} is priced against the comment, not against the fleet there is now - claiming fewer streams than the fleet holds queues nothing, so this stays a warning whoever owns the file, but the fan-out is narrower than the fleet could carry; the width line is push-derived, and bazelisk run //scripts:push-template on the host re-derives it"
      ;;
    unreadable)
      if profile_carries_marker; then sev="error"; else sev="warning"; fi
      tail="${label} is priced against a comment this CLI cannot read, and a width nobody can read cannot be shown to be the conservative kind"
      ;;
    *)
      if profile_carries_marker; then sev="error"; else sev="warning"; fi
      tail="${label} is priced against the comment, not against the fleet there is now - a render that claims more streams than the fleet holds admits a wave nobody serves"
      ;;
  esac
  if [ "${kind}" = "unreadable" ]; then
    line="${src} carries no width this CLI can read (the line above max_concurrent is that comment and names no number)"
    [ -n "${derived}" ] && line="${line} - the fleet's own width is ${derived} (swarm deployments x PARALLEL)"
  else
    line="${src} is stale: it says ${declared} but the fleet's own width is ${derived} (swarm deployments x PARALLEL) - ${tail}"
  fi
  [ -n "${derived}" ] && refresh=", and coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=${derived} brings the width itself to the fleet there is - it is a plain Terraform variable in templates/workspace/coder.tf, not a coder_parameter, so --var on the push is the only flag that binds it, and the workspace then needs a build on that template version and a restart, because the value is baked into its startup script at push time"
  report_by_severity "${sev}" "${line}"
  STALE_WIDTH_SEVERITY="${sev}"
  note "a fleet-width comment that outlived the fleet comes from the template, not the workspace: //scripts:push-template re-pushes it with the fleet width the recipe and the deployments state today${refresh}. Re-run this check after the restart - the comment moving is the proof."
  return 0
}

# @function unusable_cap_finding
# Count the one verdict a cap that sits in the file and is not a width earns, in the
# words both channels print so the sweep and the single-profile run cannot call one
# line a soft word and the other a fault. It used to be a warning that returned before
# the width-vs-fleet comparison, which is how max_concurrent = 0 and max_concurrent =
# "2" each closed a run clean on one warning while admitting no subagent at all - the
# header calls a width of 0 not a healthy fleet, so the run leaves non-zero, and the
# sentence says the comparison was refused rather than letting it go unmentioned. The
# fleet number is passed in because nothing else in the run prints it once this branch
# returns.
# Globals:
#   SUMMARY_FAIL
# Arguments:
#   $1 - the unusable pair or pairs, "'key' = <raw>" and joined with " and "
#   $2 - the fleet width the comparison would have used, possibly empty
# Outputs:
#   One "error:" line naming the cap and what it was never compared against
# Returns:
#   0, always (the counters decide the exit code)
unusable_cap_finding() {
  local junk="${1:-}" fleet="${2:-}" line="" against=""
  [ -n "${fleet}" ] && against=" (the fleet width it would have been judged against is ${fleet})"
  line="the cap this session is given is not a width it can use: ${junk} - only a positive integer admits a subagent, and 0, a negative, and a quoted or otherwise non-numeric value all admit none, so the width-vs-fleet comparison is refused here rather than silently skipped${against}"
  fail_item "${line}"
  return 0
}

# @function subagents_off_finding
# The one verdict the enabled key earns when it is not on, in the words both channels
# print so one profile cannot read healthy to the sweep and broken to a single run.
# The severity is the rule every render-owned key already answers to: both twins write
# enabled = true, so a false under the render's own marker is a state the render cannot
# leave and the file fails on it, while the same line in a file no marker claims is an
# operator's own decision and stays a warning. The width label comes in because the
# sentence is only honest once it says which claim the run is taking back.
# Globals:
#   CONFIG
# Arguments:
#   $1 - "off" or "unreadable", as subagents_enabled_state named it
#   $2 - the key's own text, for the unreadable sentence
#   $3 - the "<key> = <width>" label the width phase read, empty when it read none
# Outputs:
#   One "error:" or "warning:" line naming the key and the claim it voids
# Returns:
#   0, always (the counters decide the exit code)
subagents_off_finding() {
  local state="${1:-}" raw="${2:-}" label="${3:-}" sev="" what=""
  if profile_carries_marker; then
    sev="error"
  else
    sev="warning"
  fi
  if [ "${state}" = "off" ]; then
    what="enabled = false in [subagents] switches subagents off, so nothing spawns and the fan-out this CLI prices does not exist"
  else
    what="enabled = ${raw} in [subagents] is neither true nor false, so this run cannot tell whether subagents spawn at all"
  fi
  if [ -n "${label}" ]; then
    what="${what}, and ${label} is no width any session gets while the key is off"
  fi
  report_by_severity "${sev}" "${what} - both twins render enabled = true above the fleet-width echo, so a restart re-materializes the line and only a hand edit leaves it otherwise"
  return 0
}

# @function check_width
# The width phase: the cap this session actually gets against the fleet width. The
# cap is the smaller of max_concurrent and sampling_limit (the second only defaults
# to the first while the key is absent), and a value that is present but is not a
# positive integer is a failure that refuses the comparison rather than a soft word
# that skips it. Equal is the shipped
# state. Below is the persisted --var this CLI exists to catch, so the note names
# the two commands that clear it. Above queues the extra spawns in LiteLLM, so it
# names both numbers as a finding - a warning here, an error under --strict. And
# none of it is said as an ok while [subagents] enabled switches the fan-out off:
# that key is read here, at the one verdict that would otherwise certify a 15-wide
# session with nothing in it able to spawn. A comment that disagrees with the fleet
# takes the finding for itself and stops there, so one width never prints two
# verdicts, and a comment that is present with no number on it gets that same finding
# rather than the sentence meant for a profile that never wrote one.
# Globals:
#   CONFIG, MAX_CONCURRENT, SAMPLING_LIMIT, FLEET_WIDTH, FLEET_WIDTH_DERIVED,
#   PARALLEL, PARALLEL_FROM_FLAG, STRICT, FLEET_WIDTH_SRC, SIDECAR,
#   SIDECAR_DISPLAY
# Arguments:
#   None
# Outputs:
#   The phase line and the one verdict for the pair it read, plus the remedy note on
#   the below-width path, the stale-render one, and the one naming a figure this run
#   could not compare
# Returns:
#   0, always (the counters decide the exit code)
check_width() {
  phase "the width"
  local raw_max="" raw_sampling="" junk="" pair="" width="" key="" label=""
  local off_state=""
  MAX_CONCURRENT="$(profile_int max_concurrent)"
  SAMPLING_LIMIT="$(profile_int sampling_limit)"
  FLEET_WIDTH="$(profile_fleet_width)"
  # The CLI strips every comment from config.toml at session start, so the echo is
  # gone from every out-of-boot reader of a live profile. Boot parks the same figure
  # in the sidecar, and this is where the phase falls back to it - only where the
  # echo is gone: a present echo always wins, and an unreadable one keeps its finding.
  FLEET_WIDTH_SRC="echo"
  if [ -z "${FLEET_WIDTH}" ] && [ "$(profile_fleet_width_comment_state)" = "absent" ]; then
    FLEET_WIDTH="$(profile_fleet_width_sidecar)"
    if [ -n "${FLEET_WIDTH}" ]; then FLEET_WIDTH_SRC="sidecar"; fi
  fi
  # A key that sits there and is not a positive integer is a different finding from
  # a table that never carried the line. Zero, a negative, and a stringified value
  # each admit no subagent at all, and each used to fall through into an arithmetic
  # test that called one of them a width - zero even printed as the fleet's own width
  # beside a fleet-width of 0, in the same CLI whose --parallel refuses 0 with exit
  # 2. Leading zeros stay valid, because profile_line reads 04 as the 4 it means.
  raw_max="$(profile_raw_value max_concurrent)"
  raw_sampling="$(profile_raw_value sampling_limit)"
  if [ -n "${raw_max}" ] && ! [[ ${raw_max} =~ ^0*[1-9][0-9]*$ ]]; then
    junk="'max_concurrent' = ${raw_max}"
  fi
  if [ -n "${raw_sampling}" ] && ! [[ ${raw_sampling} =~ ^0*[1-9][0-9]*$ ]]; then
    junk="${junk}${junk:+ and }'sampling_limit' = ${raw_sampling}"
  fi
  if [ -n "${junk}" ]; then
    unusable_cap_finding "${junk}" "${FLEET_WIDTH}"
    return 0
  fi
  pair="$(session_width "${MAX_CONCURRENT}" "${SAMPLING_LIMIT}")"
  if [ -n "${pair}" ]; then
    width="${pair%%$'\t'*}"
    key="${pair#*$'\t'}"
    label="${key} = ${width}"
  fi
  # Read before the pair is judged: a profile whose fan-out is switched off has no
  # width to price, so the ok this phase used to print for it was the claim this CLI
  # is paid not to make. The unusable cap above still answers first, because that is
  # the line the operator has to fix before the key means anything either.
  if subagents_fanout_off; then
    off_state="$(subagents_enabled_state)"
    subagents_off_finding "${off_state}" "$(profile_raw_value enabled)" "${label}"
    return 0
  fi
  if [ -z "${pair}" ]; then
    # Two different states, two different remedies: a profile the render never
    # wrote wants a restart, and a profile whose table lost one line wants an edit.
    # Ordering a restart for the second is how an operator burns a session.
    if profile_has_table subagents; then
      warn "the [subagents] table carries no 'max_concurrent' line - a hand edit, which no restart undoes"
    else
      warn "no 'max_concurrent' line - this profile has no [subagents] table; restart the workspace to re-materialize"
    fi
    return 0
  fi
  # Two caps on one session is legitimate - a render may set both - so the pair is
  # never a failure on its own. It is still the thing an operator has to be told,
  # because the lower of the two is what a spawn queues behind and the higher is
  # what they think they asked for.
  if [ -n "${MAX_CONCURRENT}" ] && [ -n "${SAMPLING_LIMIT}" ] &&
    [ "${MAX_CONCURRENT}" != "${SAMPLING_LIMIT}" ]; then
    warn "the profile caps this session twice: max_concurrent = ${MAX_CONCURRENT} and sampling_limit = ${SAMPLING_LIMIT} - pricing the verdict on the smaller, ${label}"
  fi
  if [ -z "${FLEET_WIDTH}" ]; then
    # Two states hide behind one empty read and used to print one sentence. A table
    # that never carried the line is a profile predating the render, which a restart
    # fixes; a line that is there and carries no number is a comment somebody wrote,
    # and a comment nobody can read is judged the way a comment that disagrees with
    # the fleet is, because nothing in the file can be shown to be the conservative
    # kind. The derived figure goes on the machine channel either way: on the
    # missing-line path it is the only number there is.
    FLEET_WIDTH_DERIVED="$(derive_fleet_width)"
    [ "${FLEET_WIDTH_DERIVED}" = "unreachable" ] && FLEET_WIDTH_DERIVED=""
    if [ "$(profile_fleet_width_comment_state)" = "present" ]; then
      stale_fleet_width_finding "${label}" "" "${FLEET_WIDTH_DERIVED}" "unreadable"
      return 0
    fi
    if [ -n "${FLEET_WIDTH_DERIVED}" ] && [ "${#width}" -le 4 ] &&
      [ "${width}" -gt "${FLEET_WIDTH_DERIVED}" ]; then
      over_fleet_finding "${label}" "${FLEET_WIDTH_DERIVED}" "the fleet's streams: swarm deployments x PARALLEL"
      return 0
    fi
    warn "no '# fleet-width:' line above max_concurrent - this profile predates it; restart the workspace to re-materialize"
    return 0
  fi
  # Both numbers go straight into an arithmetic test. The template caps the
  # parameter at 64, so digits this long are a typo or a corrupted file, and bash
  # would print an error and let both comparisons fall through to the ok branch -
  # reporting an absurd width as the state a fleet should ship with.
  if [ "${#width}" -gt 4 ] || [ "${#FLEET_WIDTH}" -gt 4 ]; then
    warn "${key} = ${width} against fleet-width = ${FLEET_WIDTH} is not a width this stack can mean (the parameter is capped at 64)"
    return 0
  fi
  # The render's own line is a record of the fleet as of the push that wrote it, and
  # the derived count is a measurement of the fleet there now. Where they disagree the
  # comment is the stale one, and that finding is the width's single verdict - printing
  # the comparison after it put an ok beside the error and let one width read as both
  # the shipped state and a fault in the same run. The comparison needs two figures
  # this run actually read: an assumed per-box count or a typed --parallel is not a
  # second opinion to convict a correct comment with, so such a run says which figure
  # it could not get and leaves the render's own line standing, as it did before the
  # derived count existed at all.
  local fleet_ref="${FLEET_WIDTH}"
  if [ "${FLEET_WIDTH_SRC:-echo}" = "sidecar" ]; then
    fleet_src="the fleet-width sidecar ${SIDECAR_DISPLAY:-${SIDECAR}} that boot parked"
  else
    fleet_src="the '# fleet-width:' line this render wrote"
  fi
  local derived_ok=0 why=""
  FLEET_WIDTH_DERIVED="$(derive_fleet_width)"
  [ "${FLEET_WIDTH_DERIVED}" = "unreachable" ] && FLEET_WIDTH_DERIVED=""
  # A count this run did not read, or one too long to be a width the parameter could
  # ever carry (the template caps it at 64), is not a figure to convict a comment with.
  # It still rides the machine channel, because the operator can read what the
  # deployments say even where this run declines to judge against it.
  if [ -n "${FLEET_WIDTH_DERIVED}" ] && [ "${#FLEET_WIDTH_DERIVED}" -le 4 ] &&
    fleet_width_is_derivable; then
    derived_ok=1
  fi
  if [ "${derived_ok}" = "1" ] && [ "${FLEET_WIDTH}" != "${FLEET_WIDTH_DERIVED}" ]; then
    if [ "${FLEET_WIDTH}" -gt "${FLEET_WIDTH_DERIVED}" ]; then
      stale_fleet_width_finding "${label}" "${FLEET_WIDTH}" "${FLEET_WIDTH_DERIVED}" "over"
    else
      stale_fleet_width_finding "${label}" "${FLEET_WIDTH}" "${FLEET_WIDTH_DERIVED}" \
        "conservative"
    fi
    return 0
  fi
  if [ "${derived_ok}" = "0" ] && [ -n "${FLEET_WIDTH_DERIVED}" ] &&
    [ "${#FLEET_WIDTH_DERIVED}" -le 4 ]; then
    if [ "${PARALLEL_FROM_FLAG}" = "1" ]; then
      why="--parallel supplied the per-box figure, which is a number this run was told rather than one the fleet states"
    else
      why="no recipe was reachable, so the per-box figure is ${PARALLEL} by fallback and not a measurement"
    fi
    if [ "${FLEET_WIDTH_SRC:-echo}" = "sidecar" ]; then
      note "the fleet-width sidecar ${SIDECAR_DISPLAY:-${SIDECAR}} that boot parked says ${FLEET_WIDTH} and the deployments on this host would make it ${FLEET_WIDTH_DERIVED}, but the two are not compared here: ${why} - that figure stands as the fleet's width"
    else
      note "the '# fleet-width:' line says ${FLEET_WIDTH} and the deployments on this host would make it ${FLEET_WIDTH_DERIVED}, but the two are not compared here: ${why} - the render's own line stands as the fleet's width"
    fi
  fi
  if [ "${width}" -lt "${fleet_ref}" ]; then
    warn "${label} is below the fleet width ${fleet_ref}"
    # <workspace> stays a placeholder: this CLI cannot know which workspace the
    # profile came from, and on the stack host one run addresses many. The width is
    # a plain Terraform `variable` in templates/workspace/coder.tf, not a
    # coder_parameter, so no `coder start`/`coder update --parameter` binds it -
    # --var on `coder templates push` is the only flag that does, and the value is
    # baked into the workspace's startup script at push time, so that template
    # version has to reach the workspace and the workspace has to restart before
    # the number moves. Which stored value produced this render - the version's own
    # default or an earlier --var - is not visible from inside the container, so the
    # note says where to look and makes the next run of this check the proof, rather
    # than promising an effect it cannot observe.
    note "a rendered width below fleet-width is a value that outlived its template - the route that moves it is a re-push carrying it: on the stack host, coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=${fleet_ref}, or bazelisk run //scripts:push-template, which re-derives the width off this host and forwards the grok_swarm_width and grok_fleet_note pair when both factors are measured. Then build the workspace on that template version and restart it, because the value is baked into the startup script at push time. Re-run this check after the restart - the number moving is the proof."
  elif [ "${width}" -gt "${fleet_ref}" ]; then
    over_fleet_finding "${label}" "${fleet_ref}" "${fleet_src}"
  else
    ok "${label}, the fleet's own width"
  fi
  return 0
}

# @function pinned_family_finding
# The one verdict a family of [subagents.models] keys riding session-pinned aliases
# earns. Every pinned path used to print a warning here; the profile's owner and its
# own width now decide which of the two lines it is. A profile the stack does not own
# is an operator's own file, so the warning is the whole finding, and a width inside
# the one box a session id resolves to is reachable, so it stays one under the render
# as well. Both numbers come from elsewhere: the width is the pair the width phase
# already read, and the per-box figure is the PARALLEL the caller put in the clause, so
# a recipe retune moves this verdict with no edit here. The writers, the mappers and
# the skeptics are judged through this one body, because three copies of the severity
# rule is how one family came to be graded on terms the others did not get.
# Globals:
#   CONFIG, PARALLEL, MAX_CONCURRENT, SAMPLING_LIMIT, FAMILY_FINDING_SEVERITY
# Arguments:
#   $1 - the verdict clause, printed verbatim on either path
#   $2 - 1 when every key of that family names a session-pinned alias, 0 otherwise
#   $3 - what to call one key of that family in the sentence ("writer", "mapper")
#   $4 - the --var that owns that family, for the remedy
#   $5 - the alias the render writes for that family, for the remedy
# Outputs:
#   One warning:, or one error: naming the width that cannot be reached, the --var that
#   lifts the pin, and the alias the render writes by default. The word it printed is
#   left in FAMILY_FINDING_SEVERITY for a caller that prices a sweep row.
# Returns:
#   0, always (the counters decide the exit code)
pinned_family_finding() {
  local clause="${1:-}" all_pinned="${2:-0}" subject="${3:-writer}" var="${4:-}"
  local shipped="${5:-}" pair="" width="" key=""
  FAMILY_FINDING_SEVERITY=""
  if [ "${all_pinned}" != "1" ] || ! profile_carries_marker; then
    warn "${clause}"
    FAMILY_FINDING_SEVERITY="warning"
    return 0
  fi
  pair="$(session_width "${MAX_CONCURRENT}" "${SAMPLING_LIMIT}")"
  if [ -z "${pair}" ]; then
    warn "${clause}"
    FAMILY_FINDING_SEVERITY="warning"
    return 0
  fi
  width="${pair%%$'\t'*}"
  key="${pair#*$'\t'}"
  # The same digit ceiling the width phase holds its own comparisons to: past four
  # digits the number is a typo or a corrupted file and check_width said so already.
  if [ "${#width}" -gt 4 ] || [ "${width}" -le "${PARALLEL}" ]; then
    warn "${clause}"
    FAMILY_FINDING_SEVERITY="warning"
    return 0
  fi
  fail_item "${clause} - ${key} = ${width} cannot be reached: every ${subject} key names a session-pinned alias, so the ${subject} set queues behind the one box that session id resolves to; --var ${var}=${shipped} puts a fan-out on every box, and ${shipped} is what the render writes by default"
  FAMILY_FINDING_SEVERITY="error"
}

# @function pinned_writer_finding
# The writer family's own call of pinned_family_finding, kept under its own name
# because the writers' sentence is the contract the lanes phase is quoted on: same
# clause, same severity rule, same remedy naming grok_subagents_lane and the alias the
# render writes for it. Nothing here decides the severity; the shared body does, so the
# writers and the two families judged beside it cannot drift apart.
# Globals:
#   WRITER_ROLES, pinned_family_finding
# Arguments:
#   $1 - the verdict clause, printed verbatim on either path
#   $2 - 1 when every writer key names a session-pinned alias, 0 otherwise
# Outputs:
#   Whatever the shared body prints
# Returns:
#   0, always (the counters decide the exit code)
pinned_writer_finding() {
  pinned_family_finding "${1:-}" "${2:-0}" writer grok_subagents_lane agent-swarm
}

# @function check_lanes
# The lanes phase: what every writer role of a fan-out rides. The pin-lifted
# aliases are placed over the least-busy box, so the fleet's streams are the
# width; any other alias, and the missing key that leaves a writer on the parent's
# model, puts that writer on one box's PARALLEL. One alias shared by the whole
# writer set gets the short verdict; a split names which roles sit on which alias,
# because the half-spread render is the state that reads as healthy while it
# queues three of its four writers behind one box's streams.
# A writer set with no unkeyed role at all and every key pinned is the drift the
# render's own default rules out, so pinned_writer_finding may raise that verdict to a
# failure on the width. A role with no key is left to check_pins, which calls the
# missing key a failure already; this phase speaks only about the aliases it can read.
# When the enabled key says no subagent spawns, the phase says that instead: an alias
# no role can be placed on is neither spread nor pinned, and the ok this phase printed
# over it certified a placement nothing was placed on.
# Globals:
#   CONFIG, PARALLEL, PINNED_JSON, PINNED_CEILING, WRITERS_LANE, WRITERS_ROLES_JSON,
#   WRITER_ROLES, UNKEYED_LABEL, MAX_CONCURRENT, SAMPLING_LIMIT
# Arguments:
#   None
# Outputs:
#   The phase line, the lane verdict, and the remedy note on any pinned path
# Returns:
#   0, always (the counters decide the exit code)
check_lanes() {
  phase "the lanes"
  local groups="" alias="" group_roles="" role="" line_count=0
  local pinned_count=0 first_alias="" first_roles="" listing="" mapping=""
  local pinned_roles="" pair="" ordered="" all_pinned=0 unkeyed_count=0
  if subagents_fanout_off; then
    note "the enabled key switches subagents off, so no writer rides any lane and the aliases the block pins place nothing"
    return 0
  fi
  WRITERS_LANE="$(profile_writers_lane)"
  WRITERS_ROLES_JSON=""
  groups="$(writers_lane_groups)"
  while IFS=$'\t' read -r alias group_roles; do
    [ -n "${alias}" ] || continue
    line_count=$((line_count + 1))
    if [ "${line_count}" -eq 1 ]; then
      first_alias="${alias}"
      first_roles="${group_roles}"
    fi
    for role in ${group_roles//,/ }; do
      mapping="${mapping}${mapping:+,}${role}=${alias}"
    done
    listing="${listing}${listing:+, }${alias} (${group_roles//,/ })"
    if [ "${alias}" = "${UNKEYED_LABEL}" ]; then
      unkeyed_count=$((unkeyed_count + 1))
    fi
    if [ "${alias}" != "${UNKEYED_LABEL}" ] && is_unpinned_lane "${alias}"; then
      continue
    fi
    pinned_count=$((pinned_count + 1))
    pinned_roles="${pinned_roles}${pinned_roles:+, }${group_roles//,/ }"
  done <<<"${groups}"
  # The groups come out in first-seen alias order; a machine reading the mapping
  # wants the roles in the order WRITER_ROLES names them, so re-order it here.
  for role in ${WRITER_ROLES}; do
    for pair in ${mapping//,/ }; do
      if [ "${pair%%=*}" = "${role}" ]; then
        ordered="${ordered}${ordered:+,}${pair}"
      fi
    done
  done
  WRITERS_ROLES_JSON="${ordered}"
  # Every writer key naming a session-pinned alias, with no role left unkeyed (that
  # gap is check_pins' failure to call), is the state the render's own default rules
  # out - so the pinned verdict below may be the width cannot be reached.
  if [ "${line_count}" -gt 0 ] && [ "${pinned_count}" -eq "${line_count}" ] &&
    [ "${unkeyed_count}" -eq 0 ]; then
    all_pinned=1
  fi
  if [ "${line_count}" -eq 1 ] && [ "${first_alias}" = "${UNKEYED_LABEL}" ]; then
    PINNED_JSON=true PINNED_CEILING="${PARALLEL}"
    warn "writers ride the parent's model (session-pinned: one box's PARALLEL ${PARALLEL} is the useful width)"
    note "$(lane_pin_remedy grok_subagents_lane agent-swarm fan-out)"
    return 0
  fi
  if [ "${line_count}" -eq 1 ] && [ "${pinned_count}" -eq 0 ]; then
    PINNED_JSON=false
    ok "writers ride ${first_alias} (unpinned: least-busy spreads over every box)"
    return 0
  fi
  if [ "${line_count}" -eq 1 ]; then
    PINNED_JSON=true PINNED_CEILING="${PARALLEL}"
    pinned_writer_finding "writers ride ${first_alias} (session-pinned: one box's PARALLEL ${PARALLEL} is the useful width)" "${all_pinned}"
    note "every writer role rides it: ${first_roles//,/ }"
    note "$(lane_pin_remedy grok_subagents_lane agent-swarm fan-out)"
    return 0
  fi
  if [ "${pinned_count}" -eq 0 ]; then
    PINNED_JSON=false
    ok "writers split across ${line_count} pin-lifted aliases: ${listing} (least-busy still places every writer on a box)"
    return 0
  fi
  PINNED_JSON=true PINNED_CEILING="${PARALLEL}"
  pinned_writer_finding "writers split across lanes: ${listing} - ${pinned_roles} ride a pinned alias or no key at all, so one box's PARALLEL ${PARALLEL} is their width" "${all_pinned}"
  note "$(lane_pin_remedy grok_subagents_lane agent-swarm fan-out)"
  return 0
}

# @function family_lane_finding
# The aliases half of the verdict for one non-writer family: what the mappers and the
# skeptics ride, judged on the writers' own terms. Until now the two families were
# consulted for presence only, so a wave of skeptics whose every key named the parent's
# own alias, or a fleet of mappers left on a pinned one, finished clean while each of
# its spawns queued behind one box's streams. The severity is the writer rule's, read
# through pinned_family_finding: a family with every key present and every alias pinned
# is drift the render cannot write (it renders agent-explore and agent-review), so a
# profile the render owns fails once the session's width is past the one box's PARALLEL,
# and anything half-spread, half-unkeyed, inside one box's streams, or in a file no
# marker claims stays a warning. A family whose every alias is pin-lifted says nothing
# at all - the oks of this report belong to the shipped state, and printing one per
# family would move every clean workspace's counts for no finding.
# Globals:
#   CONFIG, PARALLEL, UNKEYED_LABEL, MAX_CONCURRENT, SAMPLING_LIMIT
# Arguments:
#   $1 - what to call the family in the sentence, plural ("mappers", "skeptics")
#   $2 - what to call one of its keys, singular ("mapper", "skeptic")
#   $3 - the roles it covers, space-separated (MAPPER_ROLES, SKEPTIC_ROLES)
#   $4 - the --var that owns that family
#   $5 - the alias the render writes for that family
# Outputs:
#   One warning: or error: naming the aliases, then the note with the --var
# Returns:
#   0, always (the counters decide the exit code)
family_lane_finding() {
  local label="${1:-}" subject="${2:-}" want="${3:-}" var="${4:-}" shipped="${5:-}"
  local groups="" alias="" group_roles="" keyed_count=0 pinned_count=0
  local unkeyed_count=0 listing="" pinned_roles="" all_pinned=0 clause=""
  groups="$(family_lane_groups "${want}")"
  while IFS=$'\t' read -r alias group_roles; do
    [ -n "${alias}" ] || continue
    if [ "${alias}" = "${UNKEYED_LABEL}" ]; then
      unkeyed_count=$((unkeyed_count + 1))
      continue
    fi
    keyed_count=$((keyed_count + 1))
    listing="${listing}${listing:+, }${alias} (${group_roles//,/ })"
    if is_unpinned_lane "${alias}"; then
      continue
    fi
    pinned_count=$((pinned_count + 1))
    pinned_roles="${pinned_roles}${pinned_roles:+, }${group_roles//,/ }"
  done <<<"${groups}"
  if [ "${pinned_count}" -eq 0 ]; then
    return 0
  fi
  if [ "${keyed_count}" -gt 0 ] && [ "${pinned_count}" -eq "${keyed_count}" ] &&
    [ "${unkeyed_count}" -eq 0 ]; then
    all_pinned=1
  fi
  clause="${label} ride ${listing} - ${pinned_roles} ride a session-pinned alias, so one box's PARALLEL ${PARALLEL} is their width"
  pinned_family_finding "${clause}" "${all_pinned}" "${subject}" "${var}" "${shipped}"
  note "$(lane_pin_remedy "${var}" "${shipped}" "${subject} wave")"
  return 0
}

# @function check_family_lanes
# The other half of the lanes phase: the aliases the mappers and the skeptics ride,
# which check_lanes leaves to this function the way it leaves the missing keys to
# check_pins - one phase line, three readers, each answering for its own set of the
# ten routed types. Nothing prints when both families ride pin-lifted aliases, which is
# what both twins render, and the planners are not judged at all: var.grok_plan_lane
# pins that family to the parent's alias on purpose, so a pinned planner is the shipped
# state rather than a wave queued behind one box.
# Globals:
#   CONFIG, MAPPER_ROLES, SKEPTIC_ROLES, subagents_fanout_off
# Arguments:
#   None
# Outputs:
#   One finding and its note per family that rides a session-pinned alias
# Returns:
#   0, always (the counters decide the exit code)
check_family_lanes() {
  profile_has_table subagents.models || return 0
  if subagents_fanout_off; then
    return 0
  fi
  family_lane_finding mappers mapper "${MAPPER_ROLES}" grok_explore_lane agent-explore
  family_lane_finding skeptics skeptic "${SKEPTIC_ROLES}" grok_review_lane agent-review
  return 0
}

# @function check_pins
# The key half of the lanes phase: does [subagents.models] name every subagent
# type the stack routes at all. A type with no key never appears in the block, so
# it never reaches the lane grouping: it rides the parent's own session-pinned
# model, one box's PARALLEL, reported as nothing. A key whose value is not a
# quoted alias is unkeyed here as well, which is what profile_role_lane already
# answers for a line that pins nothing usable. The ten names are WRITER_ROLES
# plus MAPPER_ROLES, PLANNER_ROLES and SKEPTIC_ROLES, exactly the set both
# grok-config.toml.tftpl twins render, so a profile missing one drifted from the
# render.
# Severity follows what the gap costs: writers are the fan-out and skeptics the
# review that checks it, so either missing is a failure; a mapper or planner
# riding the parent's model is a state some profiles ship on purpose, so it is a
# warning. Each finding names the --var that owns that family. The block only has
# to exist for this to speak: a block holding a key of the operator's own and none
# of the ten is the widest gap there is, and the lanes verdict above prices the
# writers half of it as a warning when the contract calls it a failure and says
# nothing about the skeptics. Each family answers in one line however many of its
# roles are missing, so the fully unkeyed state costs four verdicts. With no block
# at all this stays quiet for profile_lanes to price. Keys outside the ten earn no
# finding either way.
# Globals:
#   CONFIG, PARALLEL, WRITER_ROLES, MAPPER_ROLES, PLANNER_ROLES, SKEPTIC_ROLES, CHECK_PINS_SEVERITY
# Arguments:
#   None
# Outputs:
#   One verdict per family left unkeyed, naming those roles and the PARALLEL an
#   unkeyed type is bounded by, then a note giving the --var that pins them.
# Returns:
#   0, always (the counters decide the exit code)
check_pins() {
  # The docstring above sits at the far edge of doc_coverage.sh's 30-line marker
  # window: one more prose line there and the gate calls this function
  # undocumented, so a lengthening belongs below the brace.
  local -a fam_roles=("${WRITER_ROLES}" "${MAPPER_ROLES}" "${PLANNER_ROLES}" "${SKEPTIC_ROLES}")
  local -a fam_vars=(grok_subagents_lane grok_explore_lane grok_plan_lane grok_review_lane)
  local -a fam_kind=(error warn warn error)
  local i role lane missing observed allroles severity=""
  # The worst word this function prints is left in CHECK_PINS_SEVERITY for the
  # sweep's lane verdict to carry, the same way the stale-width body leaves its
  # word in STALE_WIDTH_SEVERITY: a row already at error is not moved, and a
  # function that printed nothing leaves it empty.
  CHECK_PINS_SEVERITY=""
  profile_has_table subagents.models || return 0
  for i in "${!fam_roles[@]}"; do
    missing=""
    observed=""
    for role in ${fam_roles[i]}; do
      lane="$(profile_role_lane "${role}")"
      if [ -z "${lane}" ]; then
        missing="${missing}${missing:+, }${role}"
      elif [ -z "${observed}" ]; then
        observed="${lane}"
      fi
    done
    [ -n "${missing}" ] || continue
    allroles="${fam_roles[i]// /, }"
    if [ "${fam_kind[i]}" = "error" ]; then
      fail_item "[subagents.models] never pins ${missing} - an unkeyed type rides the parent's own model, so one box's PARALLEL ${PARALLEL} is its width"
      severity="error"
    else
      warn "[subagents.models] never pins ${missing} - an unkeyed type rides the parent's own model, so one box's PARALLEL ${PARALLEL} is its width"
      if [ "${severity}" != "error" ]; then
        severity="warning"
      fi
    fi
    if [ -n "${observed}" ]; then
      note "--var ${fam_vars[i]}=${observed} pins ${allroles}"
    else
      note "--var ${fam_vars[i]} pins ${allroles}"
    fi
  done
  CHECK_PINS_SEVERITY="${severity}"
  return 0
}

# @function json_ceiling
# Print one profile key as a JSON token that keeps the two states a reader has to
# separate: the line the render never wrote, and the line an operator typed that this
# CLI cannot use. json_value answers null for both, because it answers null for every
# empty string, and the two repairs are opposite - re-render the file, or edit the line.
# So an absent key stays null, a usable non-negative integer stays a bare number, and
# anything else is the file's own text as an escaped string, quotes and all, which is
# what makes a ceiling typed as a string readable as one.
# Globals:
#   None
# Arguments:
#   $1 - the value the depth phase carried, or nothing for "the line is absent"
# Outputs:
#   null, a bare integer, or one quoted and escaped JSON string
# Returns:
#   0, always
json_ceiling() {
  local value="${1:-}"
  if [ -z "${value}" ]; then
    printf 'null'
    return 0
  fi
  if [[ ${value} =~ ^[0-9]+$ ]]; then
    printf '%s' "${value}"
    return 0
  fi
  printf '"%s"' "$(json_escape "${value}" 0)"
}

# @function report_by_severity
# Print one finding at the severity a caller chose, so a phase whose verdict depends
# on who owns the file says the same sentence once instead of twice. common.sh has
# warn and fail_item and no way to pick between them by name, and a phase that
# hand-wrote both arms drifted into printing two slightly different sentences for
# the same defect - which is what makes an operator's fix depend on which line they
# happened to read. Only the two words the report vocabulary already prints are
# accepted; anything else is a caller bug and lands on the error path, because a
# finding nobody printed is worse than one printed too loudly.
# Globals:
#   SUMMARY_OK, SUMMARY_WARN, SUMMARY_FAIL
# Arguments:
#   $1 - "error" or "warning"; any other value is treated as error
#   $* - the finding text
# Outputs:
#   The finding on stdout through the report vocabulary, at the chosen severity
# Returns:
#   0, always (the counters decide the exit code)
report_by_severity() {
  local severity="${1:-error}"
  shift
  case "${severity}" in
    warning) warn "${*}" ;;
    *) fail_item "${*}" ;;
  esac
  return 0
}

# @function check_depth
# The depth phase: whether a child may spawn at all, and whether an over-wide wave
# is held or refused. These two keys decide how much of the fleet a session can
# reach, and they sit off the width path this CLI was written for, so a profile
# whose max_depth is gone or set to 1 still reads as a healthy full-width session
# while no child can run a mapper of its own and every read pays a parent round
# trip. The manual gives max_depth two defaults by route, deep on one and one on
# the other, so an absent key is a finding rather than a pass, and its severity
# follows who owns the file: the render writes both keys, an operator's own profile
# is theirs to set. A depth-2 child is read-only by policy but holds a fleet stream
# like any other spawn, so it counts against the width phase's number too.
# Globals:
#   CONFIG, MAX_DEPTH, LIMIT_BEHAVIOR
# Arguments:
#   None
# Outputs:
#   The phase line, the depth note when a ceiling is readable, and one finding per
#   key that drifted from what the render writes, each with its remedy
# Returns:
#   0, always (the counters decide the exit code)
check_depth() {
  # The docstring above sits at the far edge of doc_coverage.sh's 30-line marker
  # window: one more prose line there and the gate calls this function
  # undocumented, so any lengthening belongs below the brace.
  phase "the depth"
  profile_has_table subagents || return 0
  # Off the marker window for the reason just given: with the enabled key off no child
  # spawns at all, so a missing ceiling or a ceiling of 1 would be reported as a spawn
  # tool lost by a session that has no spawn tool to lose. MAX_DEPTH and LIMIT_BEHAVIOR
  # stay empty, which is the machine channel's own word for "never measured".
  if subagents_fanout_off; then
    note "the enabled key switches subagents off, so max_depth and limit_behavior judge nothing - there is no child to bound"
    return 0
  fi
  local raw ceiling behavior owned sev
  MAX_DEPTH=""
  LIMIT_BEHAVIOR=""
  raw="$(profile_raw_value max_depth)"
  ceiling="$(profile_int max_depth)"
  behavior="$(profile_raw_value limit_behavior)"
  owned=0
  if profile_carries_marker; then
    owned=1
  fi
  # One severity for both keys: a gap the render cannot leave is an error in a file
  # the render owns, and the operator's own choice in a file it does not.
  if [ "${owned}" -eq 1 ]; then
    sev="error"
  else
    sev="warning"
  fi
  if [ -z "${raw}" ]; then
    report_by_severity "${sev}" \
      "max_depth absent - the manual defaults it differently by route, and where that default is 1 a child never gets the spawn tool at all, so every mapper read comes back through the parent"
    note "var.grok_subagent_max_depth renders the key, and the contributor seed passes the same figure"
  elif [[ ${raw} =~ ^0+$ ]]; then
    report_by_severity "${sev}" \
      "max_depth = ${raw} is not a positive integer - the manual says the ceiling is clamped to at least 1, and at 1 a child never gets the spawn tool"
    note "var.grok_subagent_max_depth renders the key"
  elif [ -z "${ceiling}" ]; then
    report_by_severity error \
      "max_depth = ${raw} is not an integer, so the ceiling this session runs under is not the one the file appears to set"
    note "var.grok_subagent_max_depth renders the key, and only a positive integer reaches it"
  elif [ "${ceiling}" -eq 1 ]; then
    warn "max_depth = 1 - only this session may spawn, so a reviewer or tester cannot run its own mappers and each of its reads pays a parent round trip"
    note "var.grok_subagent_max_depth=2 is what the render writes and what the spawner roles assume"
  else
    MAX_DEPTH="${ceiling}"
    note "max_depth = ${MAX_DEPTH} (a depth-2 child holds a fleet stream too)"
  fi
  # A ceiling the machine channel cannot use still has to be distinguishable from no
  # ceiling, so the unusable text is carried through: null means the render never wrote
  # the line, and anything else is the file's own value read back.
  if [ -z "${MAX_DEPTH}" ] && [ -n "${raw}" ]; then
    MAX_DEPTH="${raw%%[[:space:]]*}"
  fi
  # The second key decides what an over-wide wave costs: held, or refused outright.
  # queue is the shipped value and earns no line; the manual lists the pair queue
  # and fail and prints no default, so an absent key is reported as unknown rather
  # than guessed at, and any other value is a hard finding whatever owns the file.
  behavior="${behavior%\"}"
  behavior="${behavior#\"}"
  if [ -z "${behavior}" ]; then
    report_by_severity "${sev}" \
      'limit_behavior absent - the render writes "queue" and this run cannot tell what an unrendered profile falls back to'
    note 'a wave wider than the fleet is refused either way; "queue" is what holds the overflow instead of losing it'
  elif [ "${behavior}" = "queue" ]; then
    LIMIT_BEHAVIOR="queue"
  elif [ "${behavior}" = "fail" ]; then
    LIMIT_BEHAVIOR="fail"
    fail_item "limit_behavior = fail - an over-wide wave is refused rather than queued, so the widest wave a plan can prove dispatches is the one that dies at the cap"
    note 'the render writes limit_behavior = "queue"; an explicit --var grok_subagent_max_concurrent still owns the width itself'
  else
    LIMIT_BEHAVIOR="${behavior}"
    fail_item "limit_behavior = ${behavior} is neither queue nor fail, so the behaviour at the cap is undefined"
    note 'the render writes limit_behavior = "queue"'
  fi
  return 0
}

# @function check_ceiling
# The ceiling phase: this machine's own width, and where the measurement of a real
# fan-out lives. The width phase prices a profile against the fleet; this answers the
# other half of the question - how wide a session here can be at all, and which writer
# roles can be placed on more than one box. The number comes through session_width, the
# resolver the width phase already uses and the one ez-micro-plan's checker follows, so
# a profile carrying both keys is quoted on the smaller of the two in all three places.
# The pin split comes through writers_lane_groups and is_unpinned_lane: a role on a
# pin-lifted alias is placed over every box, one on a session-pinned alias or with no
# key at all queues behind a single box. The measured peak of a real fan-out sits in no
# config file, so this phase names the one command that measures it instead of sweeping
# the session store in shell, and states no number it did not read. It judges nothing:
# every line here is commentary, and the findings stay with the phases that own them.
# Globals:
#   CONFIG, SLOT_CEILING, UNKEYED_LABEL
# Arguments:
#   None
# Outputs:
#   The phase line, the ceiling note, the writer pin split, and the pointer at the
#   sweeper that prints the measured peak
# Returns:
#   0, always (this phase reports and never counts)
check_ceiling() {
  phase "the ceiling"
  local maxc="" sampling="" pair="" width="" key="" other="" tail=""
  local groups="" alias="" group_roles="" spread="" bound="" off=0
  SLOT_CEILING=""
  if subagents_fanout_off; then
    off=1
  fi
  maxc="$(profile_int max_concurrent)"
  sampling="$(profile_int sampling_limit)"
  pair="$(session_width "${maxc}" "${sampling}")"
  if [ -z "${pair}" ]; then
    note "no slot ceiling to quote - [subagents] states no positive integer in either max_concurrent or sampling_limit"
  else
    width="${pair%%$'\t'*}"
    key="${pair#*$'\t'}"
    SLOT_CEILING="${width}"
    if [ -n "${maxc}" ] && [ -n "${sampling}" ]; then
      if [ "${maxc}" = "${sampling}" ]; then
        other="the profile carries both caps and they agree"
      else
        other="the profile carries both caps, and the smaller is what a spawn queues behind"
      fi
    elif [ -n "${maxc}" ]; then
      other="sampling_limit is absent, so it defaults to this same figure"
    else
      other="max_concurrent is absent, so this cap stands alone"
    fi
    if [ "${off}" = "1" ]; then
      tail=" - [subagents] enabled switches the fan-out off, so that ceiling admits no spawn today"
    fi
    note "slot ceiling = ${width}, read off ${key} (${other})${tail}"
  fi
  # The pin split is skipped while nothing spawns: an alias no role can be placed on
  # is neither spread nor pinned, and check_lanes already says so once.
  if [ "${off}" = "0" ] && profile_has_table subagents.models; then
    groups="$(writers_lane_groups)"
    while IFS=$'\t' read -r alias group_roles; do
      [ -n "${alias}" ] || continue
      if [ "${alias}" = "${UNKEYED_LABEL}" ]; then
        bound="${bound}${bound:+, }${group_roles//,/ } (no key: the parent's own model)"
      elif is_unpinned_lane "${alias}"; then
        spread="${spread}${spread:+, }${group_roles//,/ } (${alias})"
      else
        bound="${bound}${bound:+, }${group_roles//,/ } (${alias})"
      fi
    done <<<"${groups}"
    note "writer pins: ${spread:-none} ride a pin-lifted alias, so a wave spreads over every box; ${bound:-none} ride a session-pinned alias or no key at all, which queues them behind one box"
  fi
  note "the measured peak lives in the reflection sweeper, not in this run: python3 ~/.agents/skills/reflect-and-evolve/scripts/session_signals.py --repo . prints two fan-out lines, and the gated note: fan-out children: one carries it, beside the lanes the child sessions rode; the bare note: fan-out: line closes every run and carries no peak"
  return 0
}

# @function host_guard
# Refuse the sweep from any shell that cannot see the stack daemon. Inside a
# Coder workspace or the contributor dev container the docker CLI addresses that
# container's own DinD sidecar, so the sweep would judge one sidecar and call it
# the fleet; and a host with no docker CLI cannot enumerate anything at all.
# Both refusals name the run the operator actually needs rather than returning
# an empty report that reads like a clean fleet. The cap on every docker call is
# checked too: a PROBE_TIMEOUT the caller corrupted makes timeout(1) fail, and
# that is the caller's environment, not a daemon that will not answer.
# Globals:
#   CODER_WORKSPACE_ID, EVO_T1_DEVCONTAINER, PROBE_TIMEOUT
# Arguments:
#   None
# Outputs:
#   One "error: ..." line on stderr when the run is refused
# Returns:
#   0 when this shell can address the stack daemon; exits 1 when it cannot
host_guard() {
  if [ -n "${CODER_WORKSPACE_ID:-}" ] || [ "${EVO_T1_DEVCONTAINER:-}" = "1" ]; then
    die "subagent-check --all is a stack-host run: this shell's docker addresses its own sidecar"
  fi
  command -v docker >/dev/null 2>&1 ||
    die "cannot list workspace containers - the docker CLI is not on this host"
  # stack_timeout calls timeout(1) unconditionally, so without it every daemon
  # call dies with "command not found" and the sweep reports an unreachable
  # daemon. Name the missing binary instead, the way coder-agents and
  # push-template already refuse it.
  command -v timeout >/dev/null 2>&1 ||
    die "cannot bound any daemon call - timeout(1) is not on this host"
  # Checked here rather than left to timeout(1): a non-numeric cap makes the
  # binary fail, and the sweep would then blame the daemon for the caller's own
  # environment. The empty arm is out of reach while coder_api.sh owns the
  # :-20 default, and stays because this is the last place the value is read
  # before it reaches timeout(1). Zero is all digits and means "no limit" to
  # timeout(1), which is the opposite of a cap, so it is refused as well.
  case "${PROBE_TIMEOUT}" in
    '' | *[!0-9]*) die "PROBE_TIMEOUT='${PROBE_TIMEOUT}' is not a whole number of seconds" ;;
  esac
  if [ "${PROBE_TIMEOUT}" -le 0 ] 2>/dev/null; then
    die "PROBE_TIMEOUT='${PROBE_TIMEOUT}' sets no cap: timeout(1) reads 0 as unlimited"
  fi
  return 0
}

# @function workspace_rows
# Ask the daemon once for every workspace container it holds, across every
# compose project, and print the rows exactly as docker printed them. Two
# details are load-bearing. The query goes to the daemon by label and never
# through `docker compose ps`, because a compose call resolves a project from
# the cwd, and under `bazelisk run` that cwd is a runfiles copy whose directory
# name is no project anywhere. `-a` is here because a stopped workspace is one
# of the states this sweep reports - plain `docker ps` would never enumerate it
# and its stale width would go unreported. Filtering is left to the caller, so
# the same answer can be counted twice: what the daemon named, and what the
# sweep could actually judge.
# Globals:
#   DOCKER_BIN, PROBE_TIMEOUT
# Arguments:
#   None
# Outputs:
#   Whatever the daemon printed on stdout, unfiltered: the table and nothing else.
#   The daemon's own words go straight to the caller's stderr, so they reach the
#   operator and stay out of the answer - the caller counts rows in this stream
#   line by line, and a notice merged onto it would be tallied as a container.
# Returns:
#   0 when the daemon answered, the command's status otherwise
workspace_rows() {
  local tab=$'\t' rc=0
  # One call, unfiltered, so the caller can count what the daemon named and what
  # it could use from the same answer; a second `docker ps` could see a different
  # fleet and turn an honest report into an arithmetic accident. Stderr is left on
  # its own descriptor for the same reason it is not dropped: the daemon's reason
  # for refusing is what the operator needs, and it is not a row.
  # shellcheck disable=SC2086 # DOCKER_BIN may legitimately hold "sudo docker"
  stack_timeout "${PROBE_TIMEOUT}" ${DOCKER_BIN} ps -a \
    --filter label=coder.workspace_id \
    --format '{{.Label "coder.workspace_name"}}'"${tab}"'{{.Label "coder.owner"}}'"${tab}"'{{.Names}}'"${tab}"'{{.State}}' \
    </dev/null || rc=$?
  return "${rc}"
}

# @function read_profile
# Print one container's rendered ~/.grok/config.toml. The cat runs inside the
# container and its own redirect swallows the missing-file noise, so what leaves
# here as an exit status is the answer to "does that container have a profile at
# all". The stdin and stderr redirects are what keep one unreachable container
# from stopping the sweep: docker exec -i waits for EOF on a pipe `bazelisk run`
# never closes, and stack_timeout only bounds the wait.
# Globals:
#   DOCKER_BIN, PROBE_TIMEOUT
# Arguments:
#   $1 - container name
# Outputs:
#   The profile bytes on stdout, nothing when the container has none
# Returns:
#   The exec status: 0 with a profile, non-zero when the container is
#   unreachable or the file is absent
read_profile() {
  local container="${1:-}"
  [ -n "${container}" ] || return 1
  # shellcheck disable=SC2086 # DOCKER_BIN may legitimately hold "sudo docker"
  # The -- stops docker parsing the container name as flags: the name is a label
  # value here, and an option-looking one would otherwise make docker read a
  # different container and the sweep attribute that profile to this workspace.
  stack_timeout "${PROBE_TIMEOUT}" ${DOCKER_BIN} exec -- "${container}" \
    sh -c 'cat "${HOME:-/home/coder}/.grok/config.toml" 2>/dev/null' sh \
    </dev/null 2>/dev/null
}

# @function sweep_stale_remedy
# Record and print the one command that clears a row whose comment no longer describes
# the fleet. The shared finding prints the same advice with a <workspace> placeholder,
# because a single-profile run cannot know which workspace its file came from; the
# sweep has the row's own labels, so the operator gets a command they can paste and the
# --json object carries that identical string instead of null on the very row this
# change exists to surface. The width is a plain Terraform variable in
# templates/workspace/coder.tf, so that command is a template push carrying it with
# --var - no coder_parameter update binds it - and the row's own owner and workspace
# name the build that has to follow. With no coder.owner label there is no target to
# build - `coder build /ws` is not a workspace - so the note prints the push it knows,
# leaves the target to the operator, and the machine channel keeps its null.
# Globals:
#   SWEEP_OWNER, SWEEP_WORKSPACE, SWEEP_CONTAINER, SWEEP_REMEDY
# Arguments:
#   $1 - the fleet's own width the row's width should be brought to; nothing when this
#        run could not derive it, which leaves the row no command to name
# Outputs:
#   One "note:" carrying exactly the string recorded in SWEEP_REMEDY, when there is one
# Returns:
#   0, always
sweep_stale_remedy() {
  local derived="${1:-}"
  [ -n "${derived}" ] || return 0
  local push="coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent="
  if [ -n "${SWEEP_OWNER}" ]; then
    SWEEP_REMEDY="${push}${derived}, then build ${SWEEP_OWNER}/${SWEEP_WORKSPACE} on that template version and restart it"
    note "${SWEEP_REMEDY}"
  else
    note "no coder.owner label on ${SWEEP_CONTAINER} - run ${push}${derived}, then build <owner>/${SWEEP_WORKSPACE} on that template version and restart it"
  fi
  return 0
}

# @function judge_width
# The sweep's verdict for one container: whether the max_concurrent its own
# render wrote equals the `# fleet-width:` above it. It reuses the single-profile
# width phase's readers and the same stack-marker grep, so the two paths cannot
# disagree about what a number means - the finding here is the same finding, read
# off the workspace whose render produced it. Below width is the persisted
# --var this CLI exists to catch, and because the sweep knows the workspace and
# its owner from the container labels, the remedy names the one command that
# clears it instead of pointing at a placeholder. The two verdicts that refuse a
# claim rather than measuring one - a cap that is not a width, and an enabled key
# that switches the fan-out off - are printed by the same helpers the single-profile
# path uses, at the same severity, so the two channels cannot call one profile
# healthy and the other a fault.
# Globals:
#   CONFIG, STACK_MARKER, STACK_MARKER_TOML, SWEEP_WORKSPACE, SWEEP_OWNER,
#   SWEEP_CONTAINER, MAX_CONCURRENT, SAMPLING_LIMIT, FLEET_WIDTH,
#   FLEET_WIDTH_DERIVED, SWEEP_VERDICT, SWEEP_REMEDY, STRICT, PARALLEL,
#   PARALLEL_FROM_FLAG, STALE_WIDTH_SEVERITY, FLEET_WIDTH_SRC, SIDECAR,
#   SIDECAR_DISPLAY
# Arguments:
#   $1 - the label for this container's verdict line, its container name
# Outputs:
#   Exactly one verdict line, plus the remedy note on the below-width path, the
#   stale-render one, and the one naming a figure this run could not compare
# Returns:
#   0, always: one odd profile must not abort the sweep, and the counters
#   decide the exit code
judge_width() {
  local label="${1:-${SWEEP_CONTAINER:-}}"
  SWEEP_VERDICT=""
  SWEEP_REMEDY=""
  STALE_WIDTH_SEVERITY=""
  MAX_CONCURRENT=""
  SAMPLING_LIMIT=""
  FLEET_WIDTH=""
  FLEET_WIDTH_DERIVED=""
  if ! profile_carries_marker; then
    warn "${label} carries neither stack marker"
    SWEEP_VERDICT="warning"
    return 0
  fi
  MAX_CONCURRENT="$(profile_int max_concurrent)"
  SAMPLING_LIMIT="$(profile_int sampling_limit)"
  FLEET_WIDTH="$(profile_fleet_width)"
  # The same fallback the single-profile phase runs, from the same gate: the sidecar
  # answers only where the echo is gone, and never over a present one. The source the
  # single-profile phase names is reset here, so a row whose figure comes from its own
  # sidecar is not attributed to the echo the render wrote.
  FLEET_WIDTH_SRC="echo"
  if [ -z "${FLEET_WIDTH}" ] && [ "$(profile_fleet_width_comment_state)" = "absent" ]; then
    FLEET_WIDTH="$(profile_fleet_width_sidecar)"
    if [ -n "${FLEET_WIDTH}" ]; then FLEET_WIDTH_SRC="sidecar"; fi
  fi
  # The same three shapes the single-profile phase refuses to call healthy, judged
  # here with the same readers: a cap that is present but is not a positive integer,
  # a session capped twice, and a width above every stream the fleet holds.
  local raw_max="" raw_sampling="" junk="" pair="" width="" key="" wlabel=""
  local derived_ok=0 why=""
  raw_max="$(profile_raw_value max_concurrent)"
  raw_sampling="$(profile_raw_value sampling_limit)"
  if [ -n "${raw_max}" ] && ! [[ ${raw_max} =~ ^0*[1-9][0-9]*$ ]]; then
    junk="'max_concurrent' = ${raw_max}"
  fi
  if [ -n "${raw_sampling}" ] && ! [[ ${raw_sampling} =~ ^0*[1-9][0-9]*$ ]]; then
    junk="${junk}${junk:+ and }'sampling_limit' = ${raw_sampling}"
  fi
  if [ -n "${junk}" ]; then
    unusable_cap_finding "${junk}" "${FLEET_WIDTH}"
    SWEEP_VERDICT="error"
    return 0
  fi
  pair="$(session_width "${MAX_CONCURRENT}" "${SAMPLING_LIMIT}")"
  if [ -n "${pair}" ]; then
    width="${pair%%$'\t'*}"
    key="${pair#*$'\t'}"
    wlabel="${key} = ${width}"
  fi
  # The same refusal the single-profile width phase prints, from the same reader, so a
  # container whose render switched subagents off cannot come back from the sweep as
  # the fleet's own width. Only the marker-carrying case reaches here - the row that
  # carries neither is judged and returned above - which is why the severity this
  # prints is the failure the render-owned file gets.
  if subagents_fanout_off; then
    subagents_off_finding "$(subagents_enabled_state)" "$(profile_raw_value enabled)" "${wlabel}"
    SWEEP_VERDICT="error"
    return 0
  fi
  # An unreadably long digit run is not a width this stack can mean (the
  # parameter is capped at 64) and it is not comparable either: bash errors on
  # it and lets both tests fall through, which would report a corrupted file as
  # the shipped state. It gets its own verdict here rather than clearing
  # MAX_CONCURRENT, because falling into the missing-line branch would tell the
  # operator their max_concurrent is absent when it is present and correct - the
  # exact misdiagnosis this function exists to avoid, and the same words the
  # single-profile path prints at the check above.
  if [ "${#width}" -gt 4 ] || [ "${#FLEET_WIDTH}" -gt 4 ]; then
    warn "${key} = ${width} against fleet-width = ${FLEET_WIDTH} is not a width this stack can mean (the parameter is capped at 64)"
    MAX_CONCURRENT=""
    FLEET_WIDTH=""
    SWEEP_VERDICT="warning"
    return 0
  fi
  if [ -z "${pair}" ]; then
    # Two states, two remedies, same rule as the single-profile path: a profile
    # the render never wrote wants a restart, a table that lost one line wants
    # an edit, and ordering a restart for the second burns a session.
    if profile_has_table subagents; then
      warn "the [subagents] table carries no 'max_concurrent' line - a hand edit, which no restart undoes"
    else
      warn "no 'max_concurrent' line - this profile has no [subagents] table; restart the workspace to re-materialize"
    fi
    SWEEP_VERDICT="warning"
    return 0
  fi
  if [ -n "${MAX_CONCURRENT}" ] && [ -n "${SAMPLING_LIMIT}" ] &&
    [ "${MAX_CONCURRENT}" != "${SAMPLING_LIMIT}" ]; then
    warn "the profile caps this session twice: max_concurrent = ${MAX_CONCURRENT} and sampling_limit = ${SAMPLING_LIMIT} - pricing the verdict on the smaller, ${wlabel}"
  fi
  if [ -z "${FLEET_WIDTH}" ]; then
    # The same two states the single-profile path tells apart, judged the same way: a
    # comment that sits there and carries no number is that finding, not the restart
    # order meant for a render that never wrote the line at all.
    FLEET_WIDTH_DERIVED="$(derive_fleet_width)"
    [ "${FLEET_WIDTH_DERIVED}" = "unreachable" ] && FLEET_WIDTH_DERIVED=""
    if [ "$(profile_fleet_width_comment_state)" = "present" ]; then
      stale_fleet_width_finding "${wlabel}" "" "${FLEET_WIDTH_DERIVED}" "unreadable"
      SWEEP_VERDICT="${STALE_WIDTH_SEVERITY}"
      sweep_stale_remedy "${FLEET_WIDTH_DERIVED}"
      return 0
    fi
    if [ -n "${FLEET_WIDTH_DERIVED}" ] && [ "${#width}" -le 4 ] &&
      [ "${width}" -gt "${FLEET_WIDTH_DERIVED}" ]; then
      over_fleet_finding "${wlabel}" "${FLEET_WIDTH_DERIVED}" "the fleet's streams: swarm deployments x PARALLEL"
      SWEEP_VERDICT="warning"
      return 0
    fi
    warn "no '# fleet-width:' line above max_concurrent - this profile predates it; restart the workspace to re-materialize"
    SWEEP_VERDICT="warning"
    return 0
  fi
  # The render's line is a record of the fleet as of its push and the derived count is
  # the fleet there now, so where they disagree the comment is the stale one, and that
  # finding is this row's single verdict - printing the width comparison after it put
  # an ok beside the error, which is the pair this row exists to refuse. The comparison
  # needs two figures this run read itself; see check_width, which makes the same two
  # calls in the same order so the channels cannot grade one row differently.
  local fleet_ref="${FLEET_WIDTH}"
  if [ "${FLEET_WIDTH_SRC:-echo}" = "sidecar" ]; then
    fleet_src="the fleet-width sidecar ${SIDECAR_DISPLAY:-${SIDECAR}} that boot parked"
  else
    fleet_src="the '# fleet-width:' line this render wrote"
  fi
  FLEET_WIDTH_DERIVED="$(derive_fleet_width)"
  [ "${FLEET_WIDTH_DERIVED}" = "unreachable" ] && FLEET_WIDTH_DERIVED=""
  if [ -n "${FLEET_WIDTH_DERIVED}" ] && [ "${#FLEET_WIDTH_DERIVED}" -le 4 ] &&
    fleet_width_is_derivable; then
    derived_ok=1
  fi
  if [ "${derived_ok}" = "1" ] && [ "${FLEET_WIDTH}" != "${FLEET_WIDTH_DERIVED}" ]; then
    if [ "${FLEET_WIDTH}" -gt "${FLEET_WIDTH_DERIVED}" ]; then
      stale_fleet_width_finding "${wlabel}" "${FLEET_WIDTH}" "${FLEET_WIDTH_DERIVED}" "over"
    else
      stale_fleet_width_finding "${wlabel}" "${FLEET_WIDTH}" "${FLEET_WIDTH_DERIVED}" \
        "conservative"
    fi
    SWEEP_VERDICT="${STALE_WIDTH_SEVERITY}"
    sweep_stale_remedy "${FLEET_WIDTH_DERIVED}"
    return 0
  fi
  if [ "${derived_ok}" = "0" ] && [ -n "${FLEET_WIDTH_DERIVED}" ] &&
    [ "${#FLEET_WIDTH_DERIVED}" -le 4 ]; then
    if [ "${PARALLEL_FROM_FLAG}" = "1" ]; then
      why="--parallel supplied the per-box figure, which is a number this run was told rather than one the fleet states"
    else
      why="no recipe was reachable, so the per-box figure is ${PARALLEL} by fallback and not a measurement"
    fi
    if [ "${FLEET_WIDTH_SRC:-echo}" = "sidecar" ]; then
      note "the fleet-width sidecar ${SIDECAR_DISPLAY:-${SIDECAR}} that boot parked says ${FLEET_WIDTH} and the deployments on this host would make it ${FLEET_WIDTH_DERIVED}, but the two are not compared here: ${why} - that figure stands as the fleet's width"
    else
      note "the '# fleet-width:' line says ${FLEET_WIDTH} and the deployments on this host would make it ${FLEET_WIDTH_DERIVED}, but the two are not compared here: ${why} - the render's own line stands as the fleet's width"
    fi
  fi
  if [ "${width}" -lt "${fleet_ref}" ]; then
    warn "${wlabel} is below the fleet width ${fleet_ref}"
    # The width is a plain Terraform `variable` in templates/workspace/coder.tf, not
    # a coder_parameter, so --var on `coder templates push` is the only flag that
    # binds it, and the new template version has to reach the workspace and the
    # workspace restart before the number moves. This prints the command and stops:
    # like scripts/branch-hygiene.sh, the report is the deliverable and nothing here
    # touches the workspace. Re-running this sweep after the re-push and the restart
    # is the proof.
    local push="coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent="
    if [ -n "${SWEEP_OWNER}" ]; then
      SWEEP_REMEDY="${push}${fleet_ref}, then build ${SWEEP_OWNER}/${SWEEP_WORKSPACE} on that template version and restart it"
      note "${SWEEP_REMEDY}"
    else
      # A build needs an owner/name target, so an absent coder.owner label leaves
      # the sweep no owner to name. It prints the push it knows and leaves the
      # target to the operator rather than emitting a command that cannot run;
      # the JSON channel carries null for the same reason.
      note "no coder.owner label on ${SWEEP_CONTAINER} - run ${push}${fleet_ref}, then build <owner>/${SWEEP_WORKSPACE} on that template version and restart it"
    fi
    SWEEP_VERDICT="warning"
  elif [ "${width}" -gt "${fleet_ref}" ]; then
    # The same finding the single-profile phase counts, in the same words, so the
    # two channels cannot call one number healthy and the other an offender. It was
    # a note counted with the oks, which is how a workspace wider than every stream
    # the fleet holds came to close a sweep clean.
    over_fleet_finding "${wlabel}" "${fleet_ref}" "${fleet_src}"
    if [ "${STRICT}" = "1" ]; then
      SWEEP_VERDICT="error"
    else
      SWEEP_VERDICT="warning"
    fi
  else
    ok "${wlabel}, the fleet's own width"
    SWEEP_VERDICT="ok"
  fi
  return 0
}

# @function sweep_workspaces
# The host sweep itself: one row per workspace container, one phase line, and
# exactly one verdict each. Each container's profile lands in its own temp file
# under TMPDIR because every reader this reuses is CONFIG-driven, and reusing
# them is the point - a second parser is how the sweep and the single-profile
# path start disagreeing about the same number. One dead container is a warning
# row, never an aborted sweep, so the loop keeps going whatever one exec
# returns. The per-workspace JSON object is accumulated here and printed by
# sweep_finish, which alone owns stdout under --json.
# Globals:
#   CONFIG, DOCKER_BIN, PROBE_TIMEOUT, TMPDIR, SWEEP_TMP, SWEEP_WORKSPACE,
#   SWEEP_OWNER, SWEEP_CONTAINER, SWEEP_RUNNING, SWEEP_VERDICT, SWEEP_REMEDY,
#   SWEEP_JSON, MAX_CONCURRENT, FLEET_WIDTH, SUMMARY_OK, SUMMARY_WARN,
#   SWEEP_SIDECAR, SIDECAR, SIDECAR_DISPLAY
# Arguments:
#   None
# Outputs:
#   One phase line and one verdict line per workspace container
# Returns:
#   0, always; exits 1 when the daemon itself would not answer at all
sweep_workspaces() {
  local raw="" rows="" rc=0 state="" row="" remedy_json="" judged=0 listed=0
  raw="$(workspace_rows)" ||
    die "cannot list containers - is the docker daemon reachable from this host?"
  # Rows that name a workspace at all. The DinD sidecar carries the same
  # coder.workspace_id label as the workspace it serves, so it is excluded on its
  # container name here as well as below: counting it would print the note at the
  # foot of this loop on every host that runs one. Every other line the daemon
  # printed is a row it named, including the garbled ones - a stray tab inside a
  # label makes a five-field row, and that row is exactly what this note exists to
  # announce. A line with nothing but blanks in it is not a row: docker's --format
  # cannot print one, and a wrapper CLI that does must not be tallied as a container
  # this sweep failed to judge. Empty is the same case, and is what a command
  # substitution leaves behind when the daemon listed nothing.
  listed="$(printf '%s\n' "${raw}" |
    awk -F'\t' '$0 ~ /[^ \t\r\f\v]/ && !($3 ~ /-dind-sidecar$/) { n++ } END { print n + 0 }')"
  # A row is usable when the workspace, container, and state columns each carry
  # something and none is absurdly long. The owner column is exempt, because a
  # container whose coder.owner label is absent is still a workspace whose width
  # deserves a verdict. A state docker never reported is neither the stopped one
  # nor the running one, and exec-ing into it would print a verdict built on
  # nothing, and a field past 255 characters is no Coder name.
  rows="$(printf '%s\n' "${raw}" |
    awk -F'\t' 'NF == 4 && $3 !~ /-dind-sidecar$/ && $1 != "" && $3 != "" && $4 != "" &&
                length($1) <= 255 && length($2) <= 255 && length($3) <= 255 && length($4) <= 255')"
  if [ -z "${rows}" ]; then
    if [ "${listed}" -gt 0 ]; then
      note "the daemon listed ${listed} row(s), none of which was a workspace this sweep could judge"
    else
      note "no workspace containers on this daemon - nothing to sweep"
    fi
    return 0
  fi
  # Two temps per workspace - the profile and the sidecar read - created mode 600
  # and removed as each row finishes. The trap covers the rows that leave the loop
  # before their own cleanup, so an aborted sweep leaves nothing behind. The source
  # the width phase names is reset here too, because judge_width re-derives it from
  # each row's own sidecar and a row must not inherit the previous row's.
  SWEEP_TMP=""
  FLEET_WIDTH_SRC="echo"
  trap 'rm -f "${SWEEP_TMP:-}" "${SWEEP_SIDECAR:-}"' EXIT
  while IFS= read -r row; do
    [ -n "${row}" ] || continue
    judged=$((judged + 1))
    # Split by hand rather than `IFS=$'\t' read -r a b c d`. Tab is IFS
    # whitespace, so read collapses runs of it and an empty middle field - a
    # container whose coder.owner label is absent, which docker prints empty -
    # shifts every later column left, and the sweep then execs a container
    # named after the state column and reports the real one as missing.
    SWEEP_WORKSPACE="${row%%$'\t'*}"
    row="${row#*$'\t'}"
    SWEEP_OWNER="${row%%$'\t'*}"
    row="${row#*$'\t'}"
    SWEEP_CONTAINER="${row%%$'\t'*}"
    state="${row#*$'\t'}"
    [ -n "${SWEEP_CONTAINER}" ] || continue
    phase "${SWEEP_WORKSPACE} (${SWEEP_CONTAINER})"
    SWEEP_RUNNING=""
    SWEEP_VERDICT=""
    SWEEP_REMEDY=""
    SWEEP_SIDECAR=""
    SIDECAR_DISPLAY=""
    MAX_CONCURRENT=""
    SAMPLING_LIMIT=""
    FLEET_WIDTH=""
    FLEET_WIDTH_DERIVED=""
    rc=0
    if [ "${state}" = "running" ]; then
      SWEEP_RUNNING=true
    elif [ -n "${state}" ]; then
      SWEEP_RUNNING=false
    fi
    if [ "${SWEEP_RUNNING}" = "false" ]; then
      # No exec on a stopped container: its filesystem is there but its profile
      # answers nothing, and the width it will get on the next start comes from
      # the stored parameter, which is exactly what this sweep reports.
      warn "${SWEEP_CONTAINER} is stopped (exited) - its profile is unreachable and its width comes from the stored parameter"
      SWEEP_VERDICT="warning"
    else
      # mktemp, not a name built from $$: TMPDIR is shared on a host, and this
      # file holds another user's rendered profile for the length of one row.
      SWEEP_TMP="$(mktemp "${TMPDIR:-/tmp}/subagent-check.$$.XXXXXX")" ||
        die "cannot create a sweep temp file under ${TMPDIR:-/tmp}"
      read_profile "${SWEEP_CONTAINER}" >"${SWEEP_TMP}" 2>/dev/null || rc=$?
      CONFIG="${SWEEP_TMP}"
      # Three different failures, and only one of them is a workspace that has
      # not rendered. docker exec passes cat's status through, so 1 and 2 are
      # "that file is not there"; 124 and 137 are the cap biting; anything else
      # is docker itself refusing. Reporting a hung or refused exec as a missing
      # render sends the operator to restart a workspace whose boot ran fine.
      if [ "${rc}" = "124" ] || [ "${rc}" = "137" ]; then
        warn "${SWEEP_CONTAINER} did not answer within ${PROBE_TIMEOUT}s - the sweep cannot read its profile"
        SWEEP_VERDICT="warning"
      elif [ "${rc}" -ne 0 ] && [ "${rc}" != "1" ] && [ "${rc}" != "2" ]; then
        warn "${SWEEP_CONTAINER} could not be read (docker exec returned ${rc}) - its profile says nothing"
        SWEEP_VERDICT="warning"
      elif [ "${rc}" -ne 0 ] || [ ! -s "${CONFIG}" ]; then
        warn "no profile at /home/coder/.grok/config.toml in ${SWEEP_CONTAINER} - the boot render has not run"
        SWEEP_VERDICT="warning"
      else
        # The sidecar read: issued only once the profile read answered and the
        # row earned a verdict, so a row that timed out or was refused is asked
        # once, for its profile, and never twice. A missing file is fine - cat
        # prints nothing, the helper prints nothing for it, and the row keeps
        # the missing-line order like a single profile whose echo and sidecar
        # are both gone. The exec prints the in-container path first so the
        # wording can name the copy the operator can go look at: the row's own
        # read lands in a host scratch file, and the rm -f below removes it.
        # Its status is not a finding of its own - the profile read is what
        # decides this row - so it never reaches rc.
        SWEEP_SIDECAR="$(mktemp "${TMPDIR:-/tmp}/subagent-check.$$.XXXXXX")" ||
          die "cannot create a sweep temp file under ${TMPDIR:-/tmp}"
        # shellcheck disable=SC2086 # DOCKER_BIN may legitimately hold "sudo docker"
        stack_timeout "${PROBE_TIMEOUT}" ${DOCKER_BIN} exec -- "${SWEEP_CONTAINER}" \
          sh -c 'printf "%s\n" "${HOME:-/home/coder}/.grok/.fleet-width"; cat "${HOME:-/home/coder}/.grok/.fleet-width" 2>/dev/null' sh \
          </dev/null >"${SWEEP_SIDECAR}" 2>/dev/null || true
        SIDECAR="${SWEEP_SIDECAR}"
        SIDECAR_DISPLAY="$(head -n 1 "${SWEEP_SIDECAR}" 2>/dev/null)"
        # A read that answered nothing leaves an empty scratch file; the
        # fallback then names the scratch file itself, the only path this
        # run holds.
        [ -n "${SIDECAR_DISPLAY}" ] || SIDECAR_DISPLAY="${SIDECAR}"
        judge_width "${SWEEP_CONTAINER}"
        judge_lanes "${SWEEP_CONTAINER}"
      fi
      rm -f "${SWEEP_TMP}" "${SWEEP_SIDECAR}"
    fi
    # The remedy is the one field assembled from label text rather than passed
    # through json_escape by the caller, and json_value quotes without escaping,
    # so an owner or workspace name carrying a quote would emit JSON the parser
    # rejects. Escape it here, and keep the empty-means-null rule json_value
    # owns. The 0 asks for no length clip: the 180 default bounds a reply from
    # somewhere else, while this is a command the operator is meant to paste, and
    # a clipped one fails. The prose note prints the same command uncut, so the
    # two channels have to carry the same string.
    if [ -n "${SWEEP_REMEDY}" ]; then
      remedy_json="\"$(json_escape "${SWEEP_REMEDY}" 0)\""
    else
      remedy_json="null"
    fi
    # The newline is appended outside the command substitution because $( ) strips
    # a trailing one, and these lines are the whole stdout contract under --json.
    SWEEP_JSON="${SWEEP_JSON}$(printf '{"workspace":"%s","owner":"%s","container":"%s","running":%s,"max_concurrent":%s,"fleet_width":%s,"fleet_width_derived":%s,"verdict":"%s","remedy":%s}' \
      "$(json_escape "${SWEEP_WORKSPACE}")" "$(json_escape "${SWEEP_OWNER}")" \
      "$(json_escape "${SWEEP_CONTAINER}")" "${SWEEP_RUNNING:-null}" \
      "$(json_value "${MAX_CONCURRENT}")" "$(json_value "${FLEET_WIDTH}")" \
      "$(json_value "${FLEET_WIDTH_DERIVED}")" \
      "${SWEEP_VERDICT:-warning}" "${remedy_json}")"$'\n'
  done <<<"${rows}"
  if [ "${judged}" -lt "${listed}" ]; then
    note "$((listed - judged)) of the ${listed} rows this daemon listed were not judged - a DinD sidecar row is expected among them, and anything else is a row that was not four usable columns"
  fi
  SWEEP_TMP=""
  return 0
}

# @function sweep_lane_severity
# Upgrade the sweep row's verdict to the worst of the word it already carries and
# the word a lane finding just printed: an ok row becomes warning, a warning row
# becomes error, and a row already at error is not moved by a warning. An empty
# argument is the finding that printed nothing, and leaves the row alone - which
# is the render's own state, where judge_width's word stands.
# Globals:
#   SWEEP_VERDICT
# Arguments:
#   $1 - "warning" or "error" as the finding body recorded it, or nothing
# Outputs:
#   None; SWEEP_VERDICT carries the worst of the two words
# Returns:
#   0, always
sweep_lane_severity() {
  local sev="${1:-}"
  [ -n "${sev}" ] || return 0
  if [ "${sev}" = "error" ]; then
    SWEEP_VERDICT="error"
  elif [ "${SWEEP_VERDICT}" != "error" ]; then
    SWEEP_VERDICT="warning"
  fi
  return 0
}

# @function judge_lanes
# The sweep's lane verdict for one container: the writers, the mappers and the
# skeptics of [subagents.models], judged through the single-profile lanes phase's
# own bodies - family_lane_finding for the aliases, check_pins for the keys - so
# the two channels cannot call one profile healthy and the other a fault. The
# render's own state prints nothing: a family whose every alias is pin-lifted
# earns no finding, which is why a clean row keeps the width verdict and the
# summary counts it gave. What this sweep exists to catch is the state below it:
# a file the stack owns whose writer keys still name a session-pinned alias past
# one box's PARALLEL fails the row exactly as a single run fails the same file.
# The row's remedy is the re-push that lifts the pin on the family that earned
# the row's worst word - writers first, then mappers, then skeptics, and the
# writers' --var wherever the missing keys are what the row's worst became.
# Globals:
#   CONFIG, PARALLEL, WRITER_ROLES, MAPPER_ROLES, SKEPTIC_ROLES,
#   FAMILY_FINDING_SEVERITY, CHECK_PINS_SEVERITY, SWEEP_CONTAINER, SWEEP_OWNER,
#   SWEEP_WORKSPACE, SWEEP_VERDICT, SWEEP_REMEDY
# Arguments:
#   $1 - the label for this container's verdict, its container name
# Outputs:
#   The family findings and their remedy notes, then the row's own remedy when a
#   family earned a finding; nothing on the render's own state
# Returns:
#   0, always: one odd profile must not abort the sweep, and the counters
#   decide the exit code
judge_lanes() {
  local label="${1:-${SWEEP_CONTAINER:-}}"
  local worst="" var="" shipped="" push=""
  profile_carries_marker || return 0
  if subagents_fanout_off; then
    return 0
  fi
  # A profile with no [subagents] table at all is the render that never ran, and
  # judge_width already sent it to the restart that re-materializes both tables;
  # a second restart order for the same defect is the pair this row exists to
  # refuse. The lane verdict speaks only where the table stands and the pins
  # inside it are what is missing.
  profile_has_table subagents || return 0
  if ! profile_has_table subagents.models; then
    warn "no [subagents.models] table in ${label} - the render never wrote the lane pins, so every subagent rides the parent's own model; restart the workspace to re-materialize"
    sweep_lane_severity warning
    return 0
  fi
  FAMILY_FINDING_SEVERITY=""
  family_lane_finding writers writer "${WRITER_ROLES}" grok_subagents_lane agent-swarm
  if [ -n "${FAMILY_FINDING_SEVERITY}" ]; then
    worst="${FAMILY_FINDING_SEVERITY}"
    var="grok_subagents_lane"
    shipped="agent-swarm"
  fi
  sweep_lane_severity "${FAMILY_FINDING_SEVERITY}"
  FAMILY_FINDING_SEVERITY=""
  family_lane_finding mappers mapper "${MAPPER_ROLES}" grok_explore_lane agent-explore
  if [ "${FAMILY_FINDING_SEVERITY}" = "error" ] && [ "${worst}" != "error" ]; then
    worst="error"
    var="grok_explore_lane"
    shipped="agent-explore"
  fi
  sweep_lane_severity "${FAMILY_FINDING_SEVERITY}"
  FAMILY_FINDING_SEVERITY=""
  family_lane_finding skeptics skeptic "${SKEPTIC_ROLES}" grok_review_lane agent-review
  if [ "${FAMILY_FINDING_SEVERITY}" = "error" ] && [ "${worst}" != "error" ]; then
    worst="error"
    var="grok_review_lane"
    shipped="agent-review"
  fi
  sweep_lane_severity "${FAMILY_FINDING_SEVERITY}"
  CHECK_PINS_SEVERITY=""
  check_pins
  if [ "${CHECK_PINS_SEVERITY}" = "error" ] && [ "${worst}" != "error" ]; then
    var="grok_subagents_lane"
    shipped="agent-swarm"
  fi
  sweep_lane_severity "${CHECK_PINS_SEVERITY}"
  if [ -n "${var}" ]; then
    push="coder templates push <template> --directory templates/workspace --yes --var ${var}=${shipped}"
    if [ -n "${SWEEP_OWNER}" ]; then
      SWEEP_REMEDY="${push}, then build ${SWEEP_OWNER}/${SWEEP_WORKSPACE} on that template version and restart it"
      note "${SWEEP_REMEDY}"
    else
      note "no coder.owner label on ${SWEEP_CONTAINER} - run ${push}, then build <owner>/${SWEEP_WORKSPACE} on that template version and restart it"
    fi
  fi
  return 0
}

# @function sweep_finish
# Close the sweep: the per-workspace objects first, alone on stdout under
# --json, then the house summary and the exit code. Every verdict already
# counted its one item, so nothing here re-judges anything - this only reports
# and chooses the code, which is the same contract finish answers for the
# single-profile path.
# Globals:
#   JSON_MODE, STRICT, SUMMARY_OK, SUMMARY_WARN, SUMMARY_FAIL, SWEEP_JSON
# Arguments:
#   None
# Outputs:
#   One flat JSON object per workspace on stdout under --json, then the summary
# Returns:
#   Nothing: exits 0, or 1 on a failure (or a warning under --strict)
sweep_finish() {
  local line=""
  if [ -n "${JSON_MODE:-}" ]; then
    while IFS= read -r line; do
      if [ -n "${line}" ]; then
        printf '%s\n' "${line}"
      fi
    done <<<"${SWEEP_JSON}"
  fi
  summary
  if [ "${SUMMARY_FAIL:-0}" -gt 0 ]; then
    exit 1
  fi
  if [ "${STRICT}" = "1" ] && [ "${SUMMARY_WARN:-0}" -gt 0 ]; then
    exit 1
  fi
  exit 0
}

# @function lane_pin_remedy
# The one sentence that turns a pinned-family verdict into an order: the alias that
# lifts the pin, the --var that carries it, the two coder.tf twins that declare that
# --var and already default it to that alias, and the re-push that gets the value into
# a running workspace. It rides the note beside the verdict rather than the verdict
# itself, because that line is quoted byte for byte by suites and by
# docs/troubleshooting.md, and a sentence added to it would read as a different
# finding to whoever greps for it. The alias, the --var and the noun come from the
# caller, so the writers, the mappers and the skeptics each get the same remedy naming
# their own pair, and no per-box or per-fleet figure sits in it to outlive the recipe
# that derives those. The push routes are the width remedy's own: push-template passes
# no lane of its own, so its re-push lands the coder.tf default.
# This definition sits below the sweep section rather than beside check_lanes on
# purpose: docs/troubleshooting.md cites every definition at or above
# sweep_workspaces by line, and tests/bats/subagent-check.bats grades those cites
# against where each function really opens, so a line inserted up there convicts the
# page. The function is defined before main runs, which is all the call sites need.
# Globals:
#   None
# Arguments:
#   $1 - the --var that owns that family (grok_subagents_lane, grok_explore_lane, ...)
#   $2 - the alias the render defaults that --var to (agent-swarm, agent-explore, ...)
#   $3 - the noun the sentence puts between "a" and "on every box" ("fan-out", "skeptic wave")
# Outputs:
#   The remedy sentence on stdout, for the caller's note
# Returns:
#   0, always
lane_pin_remedy() {
  local var="${1:-}" shipped="${2:-}" phrase="${3:-}"
  printf '%s\n' "--var ${var}=${shipped} puts a ${phrase} on every box -- ${shipped} is what templates/workspace/coder.tf and its templates/devcontainer/coder.tf twin already default that --var to, so the move is a re-push that carries it: on the stack host, coder templates push <template> --directory templates/workspace --yes --var ${var}=${shipped}, or bazelisk run //scripts:push-template, which passes no lane of its own and so re-pushes that coder.tf default; then build the workspace on that template version and restart it, because the value is baked into the startup script at push time."
}

# @function live_session_count
# Count the live sessions in a store: every file named summary.json whose mtime
# falls inside the last <window> seconds. That file is the one artifact a session
# directory rewrites while the session runs, so its age is the only live signal the
# store gives that asks for no transcript read - this counts names and mtimes and
# opens nothing. Worktree children are filed under
# <store>/<escaped-cwd>/worktrees/<repo>/<branch>/subagent-<uuid>/ rather than beside
# the parent that spawned them, so the walk is deliberately unbounded in depth: a
# sweep capped at the flat layout answers 0 for a wave whose every child rode a
# worktree, and a false zero is the failure this phase exists to avoid. find's own
# errors are swallowed, so one unreadable subdirectory reads as a session that was
# never live - the same weakness the phase's own line admits.
# Globals:
#   None
# Arguments:
#   $1 - the store root (the sessions directory beside the profile being judged)
#   $2 - the freshness window in whole positive seconds
# Outputs:
#   The count on stdout; nothing when the store or the window is unusable
# Returns:
#   0 when it printed a count, 1 when the store is absent or unreadable or the window
#   is not a positive integer, which the caller turns into a note
live_session_count() {
  local store="${1:-}" window="${2:-}" now="" cutoff="" count=""
  [[ ${window} =~ ^[1-9][0-9]*$ ]] || return 1
  if [ ! -d "${store}" ] || [ ! -r "${store}" ]; then
    return 1
  fi
  now="$(date +%s)"
  cutoff=$((now - window))
  count="$(find "${store}" -type f -name summary.json -newermt "@${cutoff}" -print 2>/dev/null | wc -l)"
  count="${count//[!0-9]/}"
  if [ -z "${count}" ]; then
    return 1
  fi
  printf '%s' "${count}"
}

# @function check_wave
# The wave phase: how wide a dispatch this machine is serving right now. Every other
# phase reads a config file and answers what a wave WOULD get; this one reads the
# session store that sits beside the profile it is judging and answers what a wave
# already running got, so an under-fanned run is visible while it still runs rather
# than in a reflection sweep days later. The denominator is the ceiling the width and
# ceiling phases resolve, through session_width, so the CLI quotes one number. It is a
# proxy and its own line says so: the store keeps no parent link beyond session_kind,
# so the count holds this run's own parent, any other session of the same owner
# (shared mode gives one owner one store), and a worktree child filed under
# .../worktrees/<repo>/<branch>/subagent-<uuid>/ alike, and a wave that finished
# before the window closed reads as an idle fleet. So nothing here is ever an error:
# an absent or unreadable store, and a count nobody can price, are notes, a wave under
# half the ceiling is a warning, and the findings stay with the phases that own them.
# Globals:
#   CONFIG, LIVE_SESSIONS, LIVE_WINDOW, LIVE_WINDOW_SECONDS
# Arguments:
#   None
# Outputs:
#   The phase line, the live-count line, and the follow-up note or warning that names
#   what the proxy conflates when the count sits far under the ceiling
# Returns:
#   0, always (a narrow wave is the operator's business, not a failed gate)
check_wave() {
  phase "the wave"
  local store="${CONFIG%/*}/sessions" window="${LIVE_WINDOW_SECONDS:-120}"
  local live="" pair="" slots=""
  LIVE_SESSIONS=""
  LIVE_WINDOW=""
  if subagents_fanout_off; then
    note "no wave to count - [subagents] enabled switches the fan-out off, so nothing started from this profile can spawn"
    return 0
  fi
  pair="$(session_width "$(profile_int max_concurrent)" "$(profile_int sampling_limit)")"
  if [ -z "${pair}" ]; then
    note "no slot ceiling to price the live count against - [subagents] states no positive integer in either max_concurrent or sampling_limit"
    return 0
  fi
  slots="${pair%%$'\t'*}"
  if [ ! -d "${store}" ]; then
    note "no session store at ${store} - the live width is not measurable here, which says nothing about the wave you just dispatched"
    return 0
  fi
  if ! live="$(live_session_count "${store}" "${window}")"; then
    note "the session store at ${store} is not readable by this user - the live width stays unmeasured, which is not a fleet that idled"
    return 0
  fi
  LIVE_SESSIONS="${live}"
  LIVE_WINDOW="${window}"
  note "live ~${live} of ${slots} sessions active in the last ${window}s (proxy: no parent link in the store)"
  if [ "${live}" -le 1 ]; then
    note "one live session is this run's own parent or another session of the same owner, not a wave - the proxy cannot tell a parent, its sibling, or a worktree child under ${store}/<escaped-cwd>/worktrees/<repo>/<branch>/subagent-<uuid> apart"
  elif [ "$((live * 2))" -lt "${slots}" ]; then
    warn "~${live} of ${slots} live sessions is a narrow wave - the fleet idles unless you set the slots that way on purpose; the proxy counts this parent, another session of the same owner, and worktree children under ${store}/<escaped-cwd>/worktrees/<repo>/<branch>/subagent-<uuid> alike, and a wave that finished before ${window}s ago reads as an idle one"
  fi
  return 0
}

# @function main
# Parse argv, then take one of two paths: the five phases under one section for
# a single profile, or the host sweep for --all. The two share the readers, the
# counters, and the exit rule, and never each other's printout.
# Globals:
#   CONFIG, PARALLEL, STRICT, JSON_MODE, DEFAULT_PARALLEL, TMPDIR,
#   CODER_WORKSPACE_ID, EVO_T1_DEVCONTAINER
# Arguments:
#   "$@" - the command line
# Outputs:
#   The report on stdout (stderr under --json), or the usage block
# Returns:
#   0 clean or warned, 1 on failure, 2 on a usage error
main() {
  local config="" parallel="" strict=0 all=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --config)
        [ $# -ge 2 ] || usage_error "--config needs a path"
        config="$2"
        shift 2
        ;;
      --all)
        all=1
        shift
        ;;
      --parallel)
        [ $# -ge 2 ] || usage_error "--parallel needs a number"
        # Judged where it is taken rather than after the loop: a present-but-empty
        # argument is indistinguishable from an omitted one once it is parked in
        # the same variable, and would silently mean the default.
        [[ $2 =~ ^[1-9][0-9]*$ ]] ||
          usage_error "--parallel wants a whole number of streams per box"
        parallel="$2"
        PARALLEL_FROM_FLAG=1
        shift 2
        ;;
      --strict)
        strict=1
        shift
        ;;
      --json)
        JSON_MODE=1
        export JSON_MODE
        shift
        ;;
      -h | --help)
        usage
        exit 0
        ;;
      *) usage_error "unknown option: $1" ;;
    esac
  done
  [ -n "${JSON_MODE:-}" ] || unset JSON_MODE

  # --config names one path and --all judges every workspace, so the two cannot
  # describe one run. Judged after the loop because either flag may come first.
  if [ "${all}" = "1" ] && [ -n "${config}" ]; then
    usage_error "--all judges every workspace, not one path"
  fi

  # An unset HOME used to fall through to a literal /home/coder, so a run from a
  # shell with no HOME judged whoever's profile that path happened to hold and
  # printed a confident verdict about a file this session does not own - the one
  # answer this CLI must never give. Refusing it is a usage error, before any file
  # is opened. --config names the file outright and so needs no HOME, and the sweep
  # re-points CONFIG at each container's own read.
  if [ -z "${config}" ] && [ "${all}" != "1" ] && [ -z "${HOME:-}" ]; then
    usage_error "HOME is unset - set HOME or name the profile with --config, so this run cannot judge someone else's profile"
  fi

  if [ -n "${config}" ]; then
    CONFIG="${config}"
    # The sidecar boot parks beside the profile it rendered, so a --config run
    # prices the named profile against the sidecar that belongs to that profile,
    # never against the caller's own home.
    SIDECAR="$(dirname "${config}")/.fleet-width"
    SIDECAR_DISPLAY="${SIDECAR}"
  elif [ "${all}" = "1" ]; then
    # The sweep overwrites these with each container's own read before anything
    # is opened, so they carry no path of their own and need no HOME either.
    CONFIG=""
    SIDECAR=""
    SIDECAR_DISPLAY=""
  else
    CONFIG="${HOME}/.grok/config.toml"
    # The sidecar boot parked beside it: the CLI strips the echo from the profile
    # at session start, and this is the file that survives it.
    SIDECAR="${HOME}/.grok/.fleet-width"
    SIDECAR_DISPLAY="${SIDECAR}"
  fi
  PARALLEL="${parallel:-$(recipe_parallel)}"
  STRICT="${strict}"

  # The sweep path never reaches the five phases or finish: its exact printout is
  # its own contract, and the single-profile report below stays byte-identical.
  # It runs after the assignments above because sweep_finish reads STRICT.
  if [ "${all}" = "1" ]; then
    CODER_API_LIB="$(find_lib coder_api.sh "${REPO_ROOT_RESOLVED}")" ||
      die "cannot sweep the fleet: no scripts/lib/coder_api.sh above"
    # shellcheck source=lib/coder_api.sh disable=SC1091
    source "${CODER_API_LIB}"
    host_guard
    section "subagent width sweep"
    sweep_workspaces
    sweep_finish
  fi

  section "subagent slots"
  if ! check_profile; then
    finish
  fi
  check_width
  check_wave
  check_lanes
  check_family_lanes
  check_pins
  check_depth
  check_ceiling
  finish
}

main "$@"
