# shellcheck shell=bash
#
# ## spark_recipe.sh - the per-box PARALLEL, read off the recipe that sets it
# (sourced; never executed)
#
# scripts/spark-configure.sh both documents and writes the box recipe: the one
# `keys="PARALLEL=<n> ...` line its --apply path pushes onto a Spark box is the
# figure that decides how many full-length streams that box admits. Every
# consumer that prices a fan-out against that figure reads it through the one
# function defined here, so the recipe stays the only place the number is
# written down: scripts/subagent-check.sh multiplies it into the fleet's own
# stream count and into the width its pinned-lane warning prints, and
# scripts/spark-verify.sh compares a live box against it.
#
# Invariants:
#   - Sourcing this file changes no shell option, cwd, or variable, defines no
#     variable of its own, and reaches no network: it defines recipe_parallel
#     and nothing else, and that reader is one sed over one line of a
#     checked-out file.
#   - The caller owns the three globals the reader uses, because each caller
#     resolves its own repo root and names its own fallback: SPARK_RECIPE (the
#     recipe reached under another path), REPO_ROOT_RESOLVED (where this
#     checkout's own recipe sits), DEFAULT_PARALLEL (the answer for a run that
#     cannot reach the recipe at all). Source this file after setting those.
#   - The fallback is the caller's decision and not this file's: an
#     unreachable recipe answers DEFAULT_PARALLEL rather than nothing, which is
#     what lets a caller tell "the recipe states 5" apart from "no recipe was
#     reachable, so this run assumed it".
#
# Usage (from an entry script, after the repo-root cd and its own globals):
#   # shellcheck source=lib/spark_recipe.sh disable=SC1091
#   source "scripts/lib/spark_recipe.sh"   # defines recipe_parallel only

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
