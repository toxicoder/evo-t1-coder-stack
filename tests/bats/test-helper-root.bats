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

# cov_mirror -- make the directory tests/coverage/shell_cov.sh hands the suites when it
# wants to count which production functions ever ran: the checkout marker, a tests/bats
# directory, and nothing else. Stands in for the instrumented mirror, whose copies differ
# from the shipping ones only by the ledger statement in every function body.
# Globals:
#   None
# Arguments:
#   None
# Outputs:
#   Absolute path of the stand-in mirror on stdout
# Returns:
#   0 always
cov_mirror() {
  local dir
  dir="$(make_scratch)/mirror"
  mkdir -p "${dir}/tests/bats"
  printf 'version: "3"\n' >"${dir}/docker-compose.yml"
  printf '%s' "${dir}"
}

@test "test_helper: the coverage mirror outranks the anchor, which is what the ledger needs" {
  # The runner hands REPO_ROOT to the mirror and this resolver used to ignore it: under
  # tests/coverage/shell_cov.sh the helper's own bytes sit in the runfiles tree beside
  # the mirror, so every suite executed the uninstrumented copy, the ledger stayed empty,
  # and the gate that answers "which functions ever ran" answered 11 of 768 over a run
  # that had just passed 2957 tests.
  local mirror got
  mirror="$(cov_mirror)"
  # Without the handoff the anchor decides, or the case below proves nothing: a resolver
  # that simply always answered the cwd would pass it for the wrong reason.
  [[ "$(bats_canonical_repo_root)" == "${REPO_ROOT}" ]] \
    || { printf 'FAIL: with no mirror named the resolver did not name this checkout [%s], so the handoff case is vacuous\n' "${REPO_ROOT}" >&2; return 1; }
  got="$(EVO_COV_MIRROR="${mirror}" bats_canonical_repo_root)" \
    || { printf 'FAIL: the resolver refused the mirror the harness named\n' >&2; return 1; }
  [[ ${got} == "${mirror}" ]] \
    || { printf 'FAIL: with EVO_COV_MIRROR=[%s] the resolver named [%s]; the suites would run the uninstrumented copy and the ledger would stay empty\n' "${mirror}" "${got}" >&2; return 1; }
}

@test "test_helper: a mirror that names no checkout is refused, not overruled" {
  # A stale or mistyped mirror path has to stop the run. Answering the tree beside it is
  # the failure this resolver already made once, and it was invisible: the suites stayed
  # green while measuring nothing.
  local bogus out rc=0
  bogus="$(make_scratch)/stale-mirror"
  mkdir -p "${bogus}"
  out="$(EVO_COV_MIRROR="${bogus}" bats_canonical_repo_root 2>&1)" || rc=$?
  [[ ${rc} -ne 0 ]] \
    || { printf 'FAIL: a mirror holding no marker still answered [%s] instead of refusing\n' "${out}" >&2; return 1; }
  [[ ${out} == *'EVO_COV_MIRROR'* ]] \
    || { printf 'FAIL: the refusal does not name the variable it rejected: %s\n' "${out}" >&2; return 1; }
  [[ ${out} == *"${bogus}"* ]] \
    || { printf 'FAIL: the refusal does not name the value it was handed: %s\n' "${out}" >&2; return 1; }
}

@test "test_helper: the resolver and the runner read the mirror from one name" {
  # Two halves of one harness: bats_runner.sh points REPO_ROOT at the mirror and this
  # resolver points at it too. Either side renaming the variable leaves the other
  # executing the instrumented copy while this one reads the tree beside it.
  local body
  body="$(declare -f bats_canonical_repo_root)"
  [[ ${body} == *'EVO_COV_MIRROR'* ]] \
    || { printf 'FAIL: the canonical resolver no longer reads EVO_COV_MIRROR, the variable bats_runner.sh already trusts\n' >&2; return 1; }
  grep -Fq 'REPO_ROOT="${EVO_COV_MIRROR}"' "${REPO_ROOT}/tests/bats_runner.sh" \
    || { printf 'FAIL: bats_runner.sh no longer hands REPO_ROOT to EVO_COV_MIRROR, so the resolver honours a variable nothing sets\n' >&2; return 1; }
}

@test "test_helper: a byte gate cannot be left holding a mirror and no shipping tree" {
  # The handoff is two variables and the missing half is the dangerous one: with only the
  # mirror named, a size gate falls through to the instrumented copy and grades the
  # harness's bytes as if they shipped.
  local mirror out rc=0
  mirror="$(cov_mirror)"
  # Both halves are named here on purpose: under the coverage harness the real
  # EVO_COV_SOURCE_ROOT is already in the environment, and a case that merely declined to
  # set it would be testing nothing.
  out="$(EVO_COV_SOURCE_ROOT= EVO_COV_MIRROR="${mirror}" bats_source_repo_root 2>&1)" || rc=$?
  [[ ${rc} -ne 0 ]] \
    || { printf 'FAIL: a mirror named with no EVO_COV_SOURCE_ROOT still answered [%s]\n' "${out}" >&2; return 1; }
  [[ ${out} == *'EVO_COV_SOURCE_ROOT'* ]] \
    || { printf 'FAIL: the refusal does not name the missing half: %s\n' "${out}" >&2; return 1; }
}

# A scratch tree that reads as a checkout to the resolvers: the marker and the suite
# directory, nothing else.
fake_checkout() {
  local dir
  dir="$(make_scratch)/checkout"
  mkdir -p "${dir}/tests/bats"
  printf 'version: "3"\n' >"${dir}/docker-compose.yml"
  printf '%s' "${dir}"
}

@test "test_helper: the mirror's own sentinel names the shipping tree when the harness exports nothing" {
  # The harness used to need a second exported name for this, and a caller that forgot it
  # graded the instrumented copy in silence. instrument.py writes the sentinel into the
  # mirror itself, so the mirror describes where it came from and a byte or line gate
  # finds the shipping tree without being handed it.
  local mirror shipping got
  mirror="$(cov_mirror)"
  shipping="$(fake_checkout)"
  printf '%s\n' "${shipping}" >"${mirror}/.evo-cov-source-root"
  got="$(EVO_COV_SOURCE_ROOT= EVO_COV_MIRROR="${mirror}" bats_source_repo_root)" \
    || { printf 'FAIL: a mirror that carries its own source root was refused\n' >&2; return 1; }
  [[ ${got} == "${shipping}" ]] \
    || { printf 'FAIL: the sentinel said [%s] and the resolver answered [%s]\n' "${shipping}" "${got}" >&2; return 1; }
}

@test "test_helper: a mirror whose sentinel names no checkout is refused, not followed" {
  # A sentinel is still just a path a harness wrote. Read it into a tree that holds no
  # marker and the gate is back to measuring something that is not the checkout, so the
  # half-set refusal has to fire rather than a silent fallthrough to the canonical root.
  local mirror junk out rc=0
  mirror="$(cov_mirror)"
  junk="$(make_scratch)/nowhere"
  mkdir -p "${junk}"
  printf '%s\n' "${junk}" >"${mirror}/.evo-cov-source-root"
  out="$(EVO_COV_SOURCE_ROOT= EVO_COV_MIRROR="${mirror}" bats_source_repo_root 2>&1)" || rc=$?
  [[ ${rc} -ne 0 ]] \
    || { printf 'FAIL: a sentinel naming [%s] still answered [%s]\n' "${junk}" "${out}" >&2; return 1; }
  [[ ${out} == *'EVO_COV_SOURCE_ROOT'* ]] \
    || { printf 'FAIL: the refusal does not name the missing half: %s\n' "${out}" >&2; return 1; }
}

@test "test_helper: a mirror can never be the tree a byte gate grades" {
  # The refusal the whole resolver exists for, stated as an invariant instead of left to
  # the branches: even a sentinel that points back at the mirror is stopped, because the
  # instrumented copies there sit below different lines than the file that ships.
  local mirror out rc=0
  mirror="$(cov_mirror)"
  printf '%s\n' "${mirror}" >"${mirror}/.evo-cov-source-root"
  out="$(EVO_COV_SOURCE_ROOT= EVO_COV_MIRROR="${mirror}" bats_source_repo_root 2>&1)" || rc=$?
  [[ ${rc} -ne 0 ]] \
    || { printf 'FAIL: the resolver answered the mirror it was handed: [%s]\n' "${out}" >&2; return 1; }
  [[ ${out} == *"${mirror}"* ]] \
    || { printf 'FAIL: the refusal does not name the mirror it rejected: %s\n' "${out}" >&2; return 1; }
}

# sentinel_pair <instrument.py> <test_helper.bash> -- print "<written> <read>". Both
# names are lifted out of the two files' own bytes, so renaming either constant moves
# the pair; a test that typed the filename twice would not.
sentinel_pair() {
  local py sh
  py="$(sed -n 's/^SOURCE_SENTINEL = "\(.*\)"$/\1/p' "$1")"
  sh="$(sed -n 's/^BATS_COV_SOURCE_SENTINEL="\(.*\)"$/\1/p' "$2")"
  printf '%s %s' "${py}" "${sh}"
}

@test "test_helper: the mirror's sentinel is one name in both halves of the harness" {
  # instrument.py writes the sentinel, this helper reads it. Either side renaming it
  # leaves the resolver blind and the cite gate back to grading the instrumented copy,
  # and the miss is invisible from outside: the file sits in the mirror, just not under
  # the name the reader asks for.
  local pair py sh
  pair="$(sentinel_pair "${REPO_ROOT}/tests/coverage/instrument.py" \
    "${REPO_ROOT}/tests/bats/test_helper.bash")"
  read -r py sh <<<"${pair}"
  [[ -n ${py} ]] \
    || { printf 'FAIL: tests/coverage/instrument.py no longer declares SOURCE_SENTINEL = "<name>"\n' >&2; return 1; }
  [[ -n ${sh} ]] \
    || { printf 'FAIL: tests/bats/test_helper.bash no longer declares BATS_COV_SOURCE_SENTINEL="<name>"\n' >&2; return 1; }
  [[ ${py} == "${sh}" ]] \
    || { printf 'FAIL: instrument.py writes the mirror sentinel as [%s] and test_helper.bash reads it as [%s]\n' "${py}" "${sh}" >&2; return 1; }
  # Declaring is not using: each half has to reach the constant it declares, or a re-typed
  # literal in the other half is the same rename wearing a different hat.
  grep -Fq 'os.path.join(out, SOURCE_SENTINEL)' "${REPO_ROOT}/tests/coverage/instrument.py" \
    || { printf 'FAIL: instrument.py declares the sentinel but never writes it at the mirror root\n' >&2; return 1; }
  grep -Fq '${BATS_COV_SOURCE_SENTINEL}' "${REPO_ROOT}/tests/bats/test_helper.bash" \
    || { printf 'FAIL: test_helper.bash declares the sentinel name but reads a different string\n' >&2; return 1; }
}

@test "test_helper: a sentinel renamed on one side is convicted, not acquiesced to" {
  # Non-vacuity for the pin above, run against scratch bytes so nothing in the tree has
  # to move: the unperturbed copies must agree, and renaming the constant in a copy of
  # instrument.py must make the very comparison the pin above perform disagree.
  local scratch pair py sh
  scratch="$(make_scratch)"
  cp "${REPO_ROOT}/tests/coverage/instrument.py" "${scratch}/instrument.py"
  cp "${REPO_ROOT}/tests/bats/test_helper.bash" "${scratch}/test_helper.bash"
  pair="$(sentinel_pair "${scratch}/instrument.py" "${scratch}/test_helper.bash")"
  read -r py sh <<<"${pair}"
  [[ ${py} == "${sh}" ]] \
    || { printf 'FAIL: the unperturbed copies already disagree: [%s] vs [%s]\n' "${py}" "${sh}" >&2; return 1; }
  sed -i 's/^SOURCE_SENTINEL = "\(.*\)"/SOURCE_SENTINEL = "\1-renamed"/' "${scratch}/instrument.py"
  pair="$(sentinel_pair "${scratch}/instrument.py" "${scratch}/test_helper.bash")"
  read -r py sh <<<"${pair}"
  [[ ${py} == *'-renamed' ]] \
    || { printf 'FAIL: the pin does not read the constant it claims to read: [%s]\n' "${py}" >&2; return 1; }
  [[ ${py} != "${sh}" ]] \
    || { printf 'FAIL: renaming SOURCE_SENTINEL left the pair agreeing: [%s] vs [%s]\n' "${py}" "${sh}" >&2; return 1; }
}
