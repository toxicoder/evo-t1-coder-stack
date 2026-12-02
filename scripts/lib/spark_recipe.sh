# shellcheck shell=bash
#
# ## spark_recipe.sh - the fleet's width, read off the recipe and the config that set it
# (sourced; never executed)
#
# scripts/spark-configure.sh both documents and writes the box recipe: the one
# `keys="PARALLEL=<n> ...` line its --apply path pushes onto a Spark box is the
# figure that decides how many full-length streams that box admits. Every
# consumer that prices a fan-out against that figure reads it through the two
# functions defined here, so the recipe and litellm/config.yaml stay the only
# places the numbers are written down: scripts/subagent-check.sh uses them for the
# width's verdict and its pinned-lane warning, scripts/seed-dev-env.sh ranks a
# contributor home's `# fleet-width:` echo against the derived product, and
# scripts/spark-verify.sh compares a live box against the recipe.
#
# Invariants:
#   - Sourcing this file changes no shell option, cwd, or variable, defines no
#     variable of its own, and reaches no network: it defines recipe_parallel and
#     fleet_stream_count and nothing else, and those readers are one sed and one
#     grep over checked-out files.
#   - The caller owns the four globals the readers use, because each caller
#     resolves its own repo root and names its own fallback: SPARK_RECIPE (the
#     recipe reached under another path), REPO_ROOT_RESOLVED (where this
#     checkout's own recipe and proxy config sit), DEFAULT_PARALLEL (the answer for
#     a run that cannot reach the recipe at all), LITELLM_CONFIG (the deployment
#     list read under another path). Source this file after setting those.
#   - The fallback is the caller's decision and not this file's: an
#     unreachable recipe answers DEFAULT_PARALLEL rather than nothing, which is
#     what lets a caller tell "the recipe states 5" apart from "no recipe was
#     reachable, so this run assumed it". A fleet total with no deployment list to
#     count answers empty instead, because a box count has no honest default.
#
# Usage (from an entry script, after the repo-root cd and its own globals):
#   # shellcheck source=lib/spark_recipe.sh disable=SC1091
#   source "scripts/lib/spark_recipe.sh"   # defines recipe_parallel, fleet_stream_count

# @function recipe_parallel
# Print the PARALLEL one Spark box serves, read off the recipe that decides it:
# the `keys="PARALLEL=<n> ...` line scripts/spark-configure.sh both documents and
# writes onto a box with --apply. This is the one source of the per-box figure, so
# main seeds PARALLEL from it and fleet_stream_count multiplies it, which keeps the
# pinned-lane warning and the derived fleet width moving together when a recipe
# change retunes a box. The --parallel flag still outranks this, and
# DEFAULT_PARALLEL answers only a run that cannot reach the recipe at all.
# Globals:
#   SPARK_RECIPE, REPO_ROOT_RESOLVED, DEFAULT_PARALLEL
# Arguments:
#   None
# Outputs:
#   The figure on stdout, the fallback when the recipe is unreachable
# Returns:
#   0, always
recipe_parallel() {
  local recipe="${SPARK_RECIPE:-${REPO_ROOT_RESOLVED}/scripts/spark-configure.sh}"
  local parallel=""
  parallel="$(sed -nE 's/^[[:space:]]*keys="PARALLEL=([1-9][0-9]*)[[:space:]]+.*/\1/p' \
    "${recipe}" 2>/dev/null | head -n 1)" || parallel=""
  [ -n "${parallel}" ] || parallel="${DEFAULT_PARALLEL}"
  printf '%s' "${parallel}"
}

# @function fleet_stream_count
# Print the fleet's own stream count: the deployments the pin-lifted swarm alias
# places a fan-out over, times the PARALLEL one box serves (recipe_parallel). This
# is the number a width should be priced against, and it is the same product
# tests/bats/grok-subagent-slots.bats multiplies to prove the plan checker's
# ceiling, both coder.tf twins' swarm width, and the seed's fallback still agree, so
# the count is derived here rather than written down beside a literal no box reads.
# scripts/subagent-check.sh weighs a rendered width against it and
# scripts/seed-dev-env.sh prices a contributor home's `# fleet-width:` echo on it.
# Either factor that cannot be reached makes the answer empty rather than
# approximate: a verdict priced on a guessed width is the confident wrong number
# this reader exists to refuse, and the caller then compares against the render's
# own number and says where it came from.
#
# The proxy config is named rather than only inherited: an exported LITELLM_CONFIG
# outranks the checkout's own litellm/config.yaml, which is what lets a bare
# `bazelisk run //scripts:subagent-check` count the deployments at all instead of
# answering empty because nobody exported the variable. A default is a path, never a
# figure: a config that is not there or not readable still answers empty.
# Globals:
#   LITELLM_CONFIG, REPO_ROOT_RESOLVED, recipe_parallel
# Arguments:
#   None
# Outputs:
#   The product on stdout, nothing when the deployments cannot be counted
# Returns:
#   0, always
fleet_stream_count() {
  local boxes=""
  local parallel
  local config="${LITELLM_CONFIG:-${REPO_ROOT_RESOLVED}/litellm/config.yaml}"
  parallel="$(recipe_parallel)"
  if [ ! -r "${config}" ]; then
    return 0
  fi
  boxes="$(grep -c '^[[:space:]]*id: agent-swarm-spark-' "${config}" 2>/dev/null)" ||
    boxes=""
  [[ ${boxes} =~ ^[1-9][0-9]*$ ]] || return 0
  printf '%s' "$((boxes * parallel))"
}
