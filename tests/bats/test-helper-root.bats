# shellcheck shell=bash
#
# ## test-helper-root.bats -- the repo-root resolvers in tests/bats/test_helper.bash
#
# The root a suite reads its payload from is the one thing every other assertion
# silently depends on. It used to be the nearest ancestor of the cwd holding
# docker-compose.yml, which means one `cd` out of the checkout -- a nested run, an
# operator driving bats from a scratch dir, a harness that hands the suite a different
# working directory -- made the whole file grade some other tree and still print all-ok.
# These tests pin the anchor, and pin the one escape hatch that still reads the cwd so a
# future "simplification" cannot quietly merge the two back together.

load 'test_helper'

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
}

# decoy_tree -- make a directory that looks like a checkout to a cwd walk-up: it holds
# the marker file and nothing else a real checkout has.
# Globals:
#   None
# Arguments:
#   $1 - optional extra directory to create inside the decoy (for the "looks even more
#        like a checkout" case)
# Outputs:
#   Absolute path of the decoy on stdout
# Returns:
#   0 always
decoy_tree() {
  local extra="${1:-}" dir
  dir="$(make_scratch)/decoy"
  mkdir -p "${dir}/templates/common"
  printf 'version: "3"\n' >"${dir}/docker-compose.yml"
  if [[ -n ${extra} ]]; then
    mkdir -p "${dir}/${extra}"
  fi
  printf '%s' "${dir}"
}

@test "test_helper: the canonical resolver anchors on its own file, not the cwd" {
  local body
  body="$(declare -f bats_canonical_repo_root)"
  [[ ${body} == *'BASH_SOURCE'* ]] \
    || { printf 'FAIL: bats_canonical_repo_root reads no BASH_SOURCE, so a cwd outside the checkout can point it at another tree: %s\n' "${body}" >&2; return 1; }
  [[ ${body} != *'local dir="${PWD}"'* ]] \
    || { printf 'FAIL: the canonical resolver walks the cwd from its first line again; that is the shape that grades a foreign tree and prints all-ok\n' >&2; return 1; }
}

@test "test_helper: the cwd resolver is kept as its own named escape hatch" {
  local body
  body="$(declare -f bats_repo_root_from_cwd)"
  [[ -n ${body} ]] \
    || { printf 'FAIL: bats_repo_root_from_cwd is gone, so a suite that plants its own marker has no way to name the decoy tree\n' >&2; return 1; }
  [[ ${body} == *'PWD'* ]] \
    || { printf 'FAIL: bats_repo_root_from_cwd no longer reads the cwd, so the decoy suites cannot build a scratch checkout: %s\n' "${body}" >&2; return 1; }
}

@test "test_helper: a cwd outside the checkout still resolves to this checkout" {
  local scratch got
  scratch="$(make_scratch)/empty"
  mkdir -p "${scratch}"
  got="$(cd "${scratch}" && bats_canonical_repo_root)" \
    || { printf 'FAIL: the resolver failed outright from a cwd with no marker in its ancestry\n' >&2; return 1; }
  [[ ${got} == "${REPO_ROOT}" ]] \
    || { printf 'FAIL: from %s the resolver named [%s] instead of this checkout [%s]\n' "${scratch}" "${got}" "${REPO_ROOT}" >&2; return 1; }
}

@test "test_helper: a decoy marker in the cwd cannot steal the canonical resolver" {
  local decoy got
  decoy="$(decoy_tree)"
  # The walk-up form has to see it, or the next test proves nothing.
  [[ "$(cd "${decoy}" && bats_repo_root_from_cwd)" == "${decoy}" ]] \
    || { printf 'FAIL: bats_repo_root_from_cwd did not name the decoy [%s], so the case below is vacuous\n' "${decoy}" >&2; return 1; }
  got="$(cd "${decoy}" && bats_canonical_repo_root)" \
    || { printf 'FAIL: the resolver refused a cwd holding a marker it should simply look past\n' >&2; return 1; }
  [[ ${got} == "${REPO_ROOT}" ]] \
    || { printf 'FAIL: from the decoy [%s] the canonical resolver named [%s]; it graded a foreign tree\n' "${decoy}" "${got}" >&2; return 1; }
}

@test "test_helper: a decoy that also fakes tests/bats still cannot steal it" {
  local decoy got
  decoy="$(decoy_tree tests/bats)"
  [[ "$(cd "${decoy}" && bats_repo_root_from_cwd)" == "${decoy}" ]] \
    || { printf 'FAIL: the fuller decoy [%s] is not a cwd root, so the case below is vacuous\n' "${decoy}" >&2; return 1; }
  got="$(cd "${decoy}" && bats_canonical_repo_root)" || {
    printf 'FAIL: the resolver gave up with a marker in its own ancestry\n' >&2
    return 1
  }
  [[ ${got} == "${REPO_ROOT}" ]] \
    || { printf 'FAIL: a decoy carrying both the marker and tests/bats pulled the resolver to [%s]\n' "${got}" >&2; return 1; }
}

@test "test_helper: a byte gate cannot fall back to the mirror it must not measure" {
  # bats_source_repo_root is what a size gate asks when the coverage harness has the
  # suites running against an instrumented copy. A bogus handoff has to be a refusal:
  # silently answering the mirror would measure the harness and print ok.
  local bogus out rc=0
  bogus="$(make_scratch)/nowhere"
  out="$(EVO_COV_SOURCE_ROOT="${bogus}" bats_source_repo_root 2>&1)" || rc=$?
  [[ ${rc} -ne 0 ]] \
    || { printf 'FAIL: EVO_COV_SOURCE_ROOT pointing at nothing still answered [%s] instead of refusing\n' "${out}" >&2; return 1; }
  [[ ${out} == *'EVO_COV_SOURCE_ROOT'* ]] \
    || { printf 'FAIL: the refusal does not name the variable it rejected: %s\n' "${out}" >&2; return 1; }
  [[ ${out} == *"${bogus}"* ]] \
    || { printf 'FAIL: the refusal does not name the value it was handed: %s\n' "${out}" >&2; return 1; }
}

@test "test_helper: the resolver answers for a checkout reached through a symlink" {
  # A contributor whose checkout is symlinked from elsewhere (a cache, a mount, a
  # worktree dir) must still resolve, and to the tree the helper was actually loaded
  # from. Resolving to the symlink's target's parent is the bug this pins.
  local link target got
  target="$(cd "${REPO_ROOT}" && pwd -P)"
  link="$(make_scratch)/checkout-link"
  ln -s "${target}" "${link}"
  got="$(cd "${link}/tests/bats" && bats_canonical_repo_root)" || {
    printf 'FAIL: a symlinked checkout made the resolver give up\n' >&2
    return 1
  }
  [[ $(cd "${got}" && pwd -P) == "${target}" ]] \
    || { printf 'FAIL: through the symlink the resolver named [%s], not the checkout at [%s]\n' "${got}" "${target}" >&2; return 1; }
}
