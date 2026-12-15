#!/usr/bin/env bash
#
# ## bats_runner
#
# Hermetic Bats runner for Bazel sh_test. Locates bats-core and the suite via
# runfiles, then execs bats with REPO_ROOT pointing at the checkout.
#
# The same file also answers to a person who runs it straight from a checkout, where
# there is no runfiles tree at all. There the checkout the script physically stands in
# stands in for one: checkout_root finds it, canonical_repo_name names the directory
# Bazel would key its payload under inside that tree, and resolve_bats_bin falls back to
# the bats on PATH when no runfiles copy exists. A Bazel test never consults either
# fallback (TEST_SRCDIR names its own tree there), so a data edge a target forgot to
# declare stays a red build rather than a silent read of the ambient checkout. A miss
# prints every root it searched.
#
# EVO_BATS_JOBS is the parallel knob: an integer >= 2 adds bats' --jobs N to the exec,
# so the suite files run concurrently. --jobs has two runtime dependencies and the knob
# is guarded against both: bats-core added --jobs in 1.5.0, so the resolved bats is
# asked for its version first, and bats runs its parallel path through GNU parallel,
# which is asked for next. A bats older than 1.5.0, a PATH without parallel -- or a
# value that is not an integer >= 2 -- gets a warning on stderr and leaves the run
# serial. Unset or empty, the exec is exactly the serial one this file always made.

set -euo pipefail

if [[ -n ${TEST_SRCDIR:-} ]]; then
  RUNFILES="${TEST_SRCDIR}"
else
  RUNFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fi

# Roots that stand in for a runfiles tree when the run has none to read. Filled in below,
# once the resolvers are defined, and only for a run that is not a Bazel test.
FALLBACK_ROOTS=()
CHECKOUT_ROOT=""

# @function checkout_root
# Print the tree a path stands in: the nearest ancestor holding a checkout or runfiles
# marker. This script's own location is that answer for a run outside Bazel, because the
# cwd can belong to any tree while the file being executed cannot.
# Globals:
#   None
# Arguments:
#   $1 - path to start from (pass BASH_SOURCE[0] for this script's own file)
# Outputs:
#   Absolute root on stdout; nothing when no ancestor holds a marker
# Returns:
#   0 when an ancestor holds MODULE.bazel or docker-compose.yml; 1 otherwise
checkout_root() {
  local start dir
  start="$1"
  dir="$(readlink -f "${start}" 2>/dev/null || echo "${start}")"
  while [[ -n ${dir} && ${dir} != "/" ]]; do
    if [[ -f ${dir}/MODULE.bazel || -f ${dir}/docker-compose.yml ]]; then
      echo "${dir}"
      return 0
    fi
    dir="$(dirname "${dir}")"
  done
  return 1
}

# @function canonical_repo_name
# Print the directory name Bazel keys this checkout's payload under inside a runfiles
# tree. Bazel writes that name itself: every runfiles tree carries a _repo_mapping of
# `<apparent>,<module>,<canonical>` lines, so where one sits beside the tree it decides.
# With no mapping to read -- a bare checkout, where no build has run -- the name comes
# from the module() declaration in this checkout's MODULE.bazel, and `_main` answers
# when even that is absent, which is the only spelling the runfiles candidates used to
# know.
# Globals:
#   None
# Arguments:
#   $1 - root to read MODULE.bazel and _repo_mapping from (pass checkout_root's answer)
# Outputs:
#   Canonical repository name on stdout
# Returns:
#   0 always
canonical_repo_name() {
  local root module name map
  root="$1"
  module=""
  if [[ -n ${root} && -f ${root}/MODULE.bazel ]]; then
    module="$(awk '/^[[:space:]]*name[[:space:]]*=/ { split($0, p, "\""); if (p[2] != "") { print p[2]; exit } }' \
      "${root}/MODULE.bazel")"
  fi
  name=""
  if [[ -n ${root} && -n ${module} ]]; then
    for map in "${root}/_repo_mapping" "${root}/../_repo_mapping"; do
      [[ -f ${map} ]] || continue
      name="$(awk -F, -v want="${module}" '$2 == want && $3 != "" { print $3; exit }' "${map}")"
      [[ -n ${name} ]] && break
    done
  fi
  if [[ -z ${name} ]]; then
    if [[ -n ${module} ]]; then
      name="_${module//[^a-zA-Z0-9_]/_}"
    else
      name="_main"
    fi
  fi
  echo "${name}"
}

# @function find_file
# Locate a payload path by name across the Bazel runfiles candidate roots, then across
# the checkout this script stands in when there is no runfiles tree to read. The
# checkout roots are appended, never prepended, so a runfiles tree always wins.
# Globals:
#   RUNFILES, FALLBACK_ROOTS
# Arguments:
#   $1 - relative path to find
# Outputs:
#   Absolute path on stdout; when nothing matched, RUNFILES and every root searched on
#   stderr
# Returns:
#   0 on success; exits 1 otherwise
find_file() {
  local name="$1"
  local -a roots=(
    "${RUNFILES}/_main"
    "${RUNFILES}"
    "${RUNFILES}/external"
    "${RUNFILES}/bats_core"
    "${RUNFILES}/_main/external/bats_core"
    "${RUNFILES}/+_repo_rules+bats_core"
  )
  local r hit=""
  # Carries the checkout roots computed at the top of this script. Unset for a Bazel run,
  # and for a suite that loads only this function out of the file, so the length test is
  # written the set -u safe way.
  if [[ -n ${FALLBACK_ROOTS[*]+set} ]]; then
    for r in "${FALLBACK_ROOTS[@]}"; do
      roots+=("${r}")
    done
  fi
  for r in "${roots[@]}"; do
    if [[ -e ${r}/${name} ]]; then
      hit="${r}/${name}"
      break
    fi
  done
  if [[ -n ${hit} ]]; then
    echo "${hit}"
    return 0
  fi
  echo "ERROR: Could not locate ${name} in runfiles" >&2
  echo "RUNFILES=${RUNFILES}" >&2
  echo "roots searched:" >&2
  for r in "${roots[@]}"; do
    echo "  ${r}/${name}" >&2
  done
  exit 1
}

# @function try_file
# Run find_file as a probe: print the path it answers with, or nothing at all when it
# finds none. Each probe has to run in its own subshell, because find_file reports a miss
# with `exit` and an exit takes the whole command substitution with it -- including the
# `|| next spelling` the caller wrote beside it, and the failing status then aborts the
# caller under set -e. That is how a bare-checkout run used to die without ever naming
# where it had looked.
# Globals:
#   RUNFILES, FALLBACK_ROOTS (through find_file)
# Arguments:
#   $1 - relative path to find
# Outputs:
#   Absolute path on stdout, or nothing; find_file's miss report stays silenced
# Returns:
#   0 always
try_file() {
  (find_file "$@" 2>/dev/null) || true
}

# @function resolve_bats_bin
# Print the bats to exec: the bats-core copy in the runfiles tree when one is there,
# otherwise the bats on PATH, which is what lets the runner work from a bare checkout.
# The runfiles copy is asked for first and wins whenever it exists.
# Globals:
#   RUNFILES, FALLBACK_ROOTS, PATH
# Arguments:
#   None
# Outputs:
#   Absolute path to bats on stdout; what was searched on stderr when nothing answered
# Returns:
#   0 on success; exits 1 otherwise
resolve_bats_bin() {
  local found
  found="$(try_file +_repo_rules+bats_core/bin/bats)"
  if [[ -z ${found} ]]; then
    found="$(try_file bats_core/bin/bats)"
  fi
  if [[ -n ${found} ]]; then
    echo "${found}"
    return 0
  fi
  found="$(command -v bats 2>/dev/null || true)"
  if [[ -n ${found} ]]; then
    echo "${found}"
    return 0
  fi
  echo "ERROR: no bats-core under the runfiles tree and no bats on PATH" >&2
  echo "RUNFILES=${RUNFILES}" >&2
  echo "CHECKOUT_ROOT=${CHECKOUT_ROOT:-}" >&2
  echo "PATH=${PATH}" >&2
  exit 1
}

# @function repo_root_from_marker
# Derive the repository root from a known marker file path.
# Globals:
#   None
# Arguments:
#   $1 - absolute marker file path
# Outputs:
#   Absolute repo root
# Returns:
#   0
repo_root_from_marker() {
  local marker="$1"
  local dir
  dir="$(dirname "${marker}")"
  case "${marker}" in
    */docker-compose.yml) (cd "${dir}" && pwd) ;;
    */scripts/bootstrap.sh) (cd "${dir}/.." && pwd) ;;
    *) (cd "${dir}" && pwd) ;;
  esac
}

# Outside a Bazel run there is no runfiles tree, so the checkout this script physically
# stands in is stood in for one: under the canonical repository name Bazel would key its
# payload under, under the WORKSPACE-era spelling, and bare. A Bazel test never gets these
# roots -- TEST_SRCDIR names its own tree there, and letting payload resolve out of the
# ambient checkout instead would hide a data edge the target forgot to declare.
if [[ -z ${TEST_SRCDIR:-} ]]; then
  CHECKOUT_ROOT="$(checkout_root "${BASH_SOURCE[0]}" || true)"
  if [[ -n ${CHECKOUT_ROOT} ]]; then
    FALLBACK_ROOTS=(
      "${CHECKOUT_ROOT}/$(canonical_repo_name "${CHECKOUT_ROOT}")"
      "${CHECKOUT_ROOT}/_main"
      "${CHECKOUT_ROOT}"
    )
  fi
fi

BATS_BIN="$(resolve_bats_bin)"

REPO_ROOT_MARKER="$(try_file _main/docker-compose.yml)"
if [[ -z ${REPO_ROOT_MARKER} ]]; then
  REPO_ROOT_MARKER="$(try_file docker-compose.yml)"
fi

if [[ -n ${REPO_ROOT_MARKER} && -f ${REPO_ROOT_MARKER} ]]; then
  REPO_ROOT="$(repo_root_from_marker "${REPO_ROOT_MARKER}")"
else
  runner_real="$(readlink -f "${BASH_SOURCE[0]}" 2>/dev/null || echo "${BASH_SOURCE[0]}")"
  REPO_ROOT="$(cd "$(dirname "${runner_real}")/.." && pwd)"
fi
# //tests:shell_coverage points the suites at an instrumented mirror of the
# production shell so it can count function invocations. The mirror symlinks
# every other path back into the real tree, so this changes which copy of the
# production .sh files the suites execute and nothing else.
if [[ -n ${EVO_COV_MIRROR:-} && -d ${EVO_COV_MIRROR} ]]; then
  REPO_ROOT="${EVO_COV_MIRROR}"
fi
export REPO_ROOT
cd "${REPO_ROOT}"

BATS_HELPER="$(try_file _main/tests/bats/test_helper.bash)"
if [[ -z ${BATS_HELPER} ]]; then
  BATS_HELPER="$(try_file tests/bats/test_helper.bash)"
fi
if [[ -z ${BATS_HELPER} || ! -f ${BATS_HELPER} ]]; then
  echo "ERROR: Could not locate tests/bats/test_helper.bash in runfiles" >&2
  echo "RUNFILES=${RUNFILES}" >&2
  echo "CHECKOUT_ROOT=${CHECKOUT_ROOT:-}" >&2
  exit 1
fi
BATS_TEST_DIR="$(dirname "${BATS_HELPER}")"

BATS_TEST_FILES=()
if [[ $# -gt 0 ]]; then
  for name in "$@"; do
    case "${name}" in
      *.bats) BATS_TEST_FILES+=("${BATS_TEST_DIR}/${name}") ;;
      *) BATS_TEST_FILES+=("${BATS_TEST_DIR}/${name}.bats") ;;
    esac
  done
else
  BATS_TEST_FILES=("${BATS_TEST_DIR}"/*.bats)
fi

if [[ ! -e ${BATS_TEST_FILES[0]} ]]; then
  echo "ERROR: No .bats files found under ${BATS_TEST_DIR} (args: $*)" >&2
  exit 1
fi

# EVO_BATS_JOBS is the parallel knob (header): an integer >= 2 earns bats' --jobs, and
# --jobs has two runtime dependencies, so the knob is guarded twice -- the resolved
# bats' version first, then the binary bats runs its parallel path through. Anything
# either ask cannot confirm falls back to serial with a warning on stderr.
BATS_JOBS_ARGS=()
if [[ -n ${EVO_BATS_JOBS:-} ]]; then
  if [[ ! ${EVO_BATS_JOBS} =~ ^(0|[1-9][0-9]*)$ || ${EVO_BATS_JOBS} -lt 2 ]]; then
    echo "warning: ignoring EVO_BATS_JOBS=${EVO_BATS_JOBS}: --jobs needs an integer >= 2; running the suite serially" >&2
  else
    BATS_VERSION="$("${BATS_BIN}" --version 2>/dev/null || true)"
    BATS_VERSION="${BATS_VERSION#Bats }"
    if [[ ${BATS_VERSION} =~ ^([0-9]+)\.([0-9]+) ]] &&
      [[ ${BASH_REMATCH[1]} -gt 1 || (${BASH_REMATCH[1]} -eq 1 && ${BASH_REMATCH[2]} -ge 5) ]]; then
      # bats-exec-suite runs its --jobs path through GNU parallel, under the name
      # BATS_PARALLEL_BINARY_NAME overrides; without it bats executes zero tests and
      # exits 1, so the exec must not carry --jobs when the name is unresolvable.
      if command -v "${BATS_PARALLEL_BINARY_NAME:-parallel}" >/dev/null 2>&1; then
        BATS_JOBS_ARGS=(--jobs "${EVO_BATS_JOBS}")
      else
        echo "warning: ignoring EVO_BATS_JOBS=${EVO_BATS_JOBS}: bats' --jobs needs GNU parallel on PATH; running the suite serially" >&2
      fi
    else
      echo "warning: ignoring EVO_BATS_JOBS=${EVO_BATS_JOBS}: --jobs needs bats 1.5.0 or newer; running the suite serially" >&2
    fi
  fi
fi

# Two execs so the unset path keeps the byte-identical serial argv; the empty-array
# guard is the same set -u safe shape find_file's fallback roots use above.
if [[ -n ${BATS_JOBS_ARGS[*]+set} ]]; then
  exec "${BATS_BIN}" --print-output-on-failure "${BATS_JOBS_ARGS[@]}" "${BATS_TEST_FILES[@]}"
else
  exec "${BATS_BIN}" --print-output-on-failure "${BATS_TEST_FILES[@]}"
fi
