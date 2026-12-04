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
#
# The rest pin the handoff between the coverage harness and these two resolvers: the
# mirror has to show it is this run's mirror, and a sentinel has to belong to the tree
# that is being asked about before it can name one. Both sides of every case are asserted
# -- a resolver that refuses for the wrong reason passes nothing.

load 'test_helper'

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
}

# A sentinel planted in the directory above the resolver's own tree sits outside
# BATS_TEST_TMPDIR, so BATS cannot clean it up and one left behind would be planted for
# every suite that runs after this one.
STRAY_SENTINEL=""

teardown() {
  if [ -n "${STRAY_SENTINEL}" ]; then
    rm -f "${STRAY_SENTINEL}"
    STRAY_SENTINEL=""
  fi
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
  # The runner hands REPO_ROOT to the mirror and this resolver points at it too: under
  # tests/coverage/shell_cov.sh the helper's own bytes sit in the runfiles tree beside
  # the mirror, so every suite executed the uninstrumented copy, the ledger stayed empty,
  # and the gate that answers "which functions ever ran" answered 11 of 768 over a run
  # that had just passed 2957 tests.
  local mirror got
  mirror="$(cov_mirror)"
  # The harness's own signature, which is what makes a mirror THIS run's mirror rather
  # than just another checkout. shell_cov.sh exports EVO_COV_SOURCE_ROOT beside the
  # variable and instrument.py writes the sentinel into the directory, so a real mirror
  # always carries at least one; the case below plants the sentinel rather than setting
  # the second variable, so it proves the file side is read.
  printf '%s\n' "${REPO_ROOT}" >"${mirror}/${BATS_COV_SOURCE_SENTINEL}"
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

@test "test_helper: a hand-set mirror nobody instrumented is refused by name" {
  # Two markers make a directory A checkout; they do not make it THIS run's instrumented
  # mirror. An operator who exports EVO_COV_MIRROR at any other checkout used to point
  # every suite there -- while bats_source_repo_root refused the same environment, so the
  # two resolvers disagreed about which tree was which, which is the disagreement
  # tests/bats/coverage-hermetic.bats:41 unsets the variable to escape. The harness's own
  # signature (the sentinel instrument.py writes into the mirror, or the source root
  # shell_cov.sh exports beside it) is what the resolver now requires on top.
  local mirror out rc=0 lines
  mirror="$(cov_mirror)"
  # Non-vacuity first: the identical directory IS accepted once EVO_COV_SOURCE_ROOT rides
  # with it, so the refusal below is about the missing evidence and not about the two
  # markers cov_mirror already satisfies.
  [[ "$(EVO_COV_MIRROR="${mirror}" EVO_COV_SOURCE_ROOT="${REPO_ROOT}" bats_canonical_repo_root)" == "${mirror}" ]] \
    || { printf 'FAIL: the resolver would not name a mirror that carries EVO_COV_SOURCE_ROOT, so the case below refuses for some other reason\n' >&2; return 1; }
  rc=0
  out="$(EVO_COV_MIRROR="${mirror}" EVO_COV_SOURCE_ROOT= bats_canonical_repo_root 2>&1)" || rc=$?
  [[ ${rc} -ne 0 ]] \
    || { printf 'FAIL: EVO_COV_MIRROR=[%s] with no sentinel and no source root still answered [%s]; every suite would run a checkout belonging to someone else\n' "${mirror}" "${out}" >&2; return 1; }
  [[ ${out} == *'EVO_COV_MIRROR'* ]] \
    || { printf 'FAIL: the refusal does not name the variable it rejected: %s\n' "${out}" >&2; return 1; }
  [[ ${out} == *"${mirror}"* ]] \
    || { printf 'FAIL: the refusal does not name the value it was handed: %s\n' "${out}" >&2; return 1; }
  [[ ${out} == *"${BATS_COV_SOURCE_SENTINEL}"* ]] \
    || { printf 'FAIL: the refusal does not say which evidence is missing: %s\n' "${out}" >&2; return 1; }
  lines="$(printf '%s\n' "${out}" | wc -l | tr -d '[:space:]')"
  [[ ${lines} -eq 1 ]] \
    || { printf 'FAIL: the refusal printed %s lines instead of one: %s\n' "${lines}" "${out}" >&2; return 1; }
  # The sentinel alone is evidence too, and it is the only evidence a mirror built by
  # instrument.py carries when the caller names just the one variable.
  printf '%s\n' "${REPO_ROOT}" >"${mirror}/${BATS_COV_SOURCE_SENTINEL}"
  out="$(EVO_COV_MIRROR="${mirror}" EVO_COV_SOURCE_ROOT= bats_canonical_repo_root 2>&1)" \
    || { printf 'FAIL: the resolver refused the mirror the harness builds, which always carries its sentinel: %s\n' "${out}" >&2; return 1; }
  [[ ${out} == "${mirror}" ]] \
    || { printf 'FAIL: with its own sentinel the mirror answered [%s] instead of [%s]\n' "${out}" "${mirror}" >&2; return 1; }
  # And the acceptance was the sentinel, not the file lingering: remove it and the same
  # call refuses again.
  rm -f "${mirror}/${BATS_COV_SOURCE_SENTINEL}"
  rc=0
  EVO_COV_MIRROR="${mirror}" EVO_COV_SOURCE_ROOT= bats_canonical_repo_root >/dev/null 2>&1 || rc=$?
  [[ ${rc} -ne 0 ]] \
    || { printf 'FAIL: the mirror was still accepted after its sentinel was removed\n' >&2; return 1; }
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

# checkout_at <dir> -- build a directory the resolvers accept as a checkout at a path the
# caller chooses, so one test can name a tree as another tree's ancestor, its sibling, or
# the unrelated tree a stray sentinel tries to pass off as its origin.
# Globals:
#   None
# Arguments:
#   $1 - the directory to build
# Outputs:
#   Absolute path of the checkout on stdout
# Returns:
#   0 always
checkout_at() {
  local dir="$1"
  mkdir -p "${dir}/tests/bats"
  printf 'version: "3"\n' >"${dir}/docker-compose.yml"
  printf '%s' "${dir}"
}

# loaded_copy <dir> -- copy THIS suite's own helper bytes into <dir>/tests/bats and source
# the copy, so BASH_SOURCE inside it resolves to <dir> and the sentinel resolver reads the
# tree the caller names rather than this checkout. Nothing may be planted in the real
# checkout's own root, so this is the only way to reach the "sentinel beside the helper's
# own loaded copy" candidate as a subject instead of an accident. The copy carries the two
# checkout markers so the anchor branch answers for it, and sourcing it (rather than
# `load`) keeps the shadowed definitions inside this @test body's own process.
# Globals:
#   BATS_TEST_DIRNAME
# Arguments:
#   $1 - the tree to load the helper from
# Returns:
#   0 on success, 1 when the helper cannot be copied
loaded_copy() {
  local root="$1"
  mkdir -p "${root}/tests/bats" || return 1
  printf 'version: "3"\n' >"${root}/docker-compose.yml" || return 1
  cp "${BATS_TEST_DIRNAME?}/test_helper.bash" "${root}/tests/bats/test_helper.bash" || return 1
  # shellcheck source=/dev/null
  source "${root}/tests/bats/test_helper.bash"
}

@test "test_helper: the sentinel beside the loaded helper only proves where that copy came from" {
  # Two of the resolver's three candidates sit beside its own loaded copy: the copy's own
  # directory and that directory's parent. Neither had a test, and the parent one is the
  # bug -- a single stray file two levels above every scratch tree used to name the
  # checkout a byte gate graded while the resolver beside it named the tree that asked.
  # This drives the copy's resolver: (a) nothing planted, (b) a sentinel naming an
  # unrelated checkout, (c) the same file naming a checkout the copy really sits inside,
  # (d) removed again.
  local base origin other copy got rc
  base="$(make_scratch)"
  origin="$(checkout_at "${base}/origin")"
  other="$(checkout_at "${base}/unrelated")"
  copy="${origin}/build"
  loaded_copy "${copy}" || { printf 'FAIL: the helper could not be copied into [%s]\n' "${copy}" >&2; return 1; }
  # The resolver's own candidates come from the environment, so a leftover mirror from
  # //tests:shell_coverage would answer before either was read.
  unset EVO_COV_MIRROR EVO_COV_SOURCE_ROOT
  [[ ${copy} == "${origin}/"* ]] \
    || { printf 'FAIL: the fixture is not nested, so the provenance rule below proves nothing\n' >&2; return 1; }

  # (a) nothing planted: the copy resolves to itself and the sentinel says nothing.
  rc=0
  bats_source_repo_root_sentinel >/dev/null 2>&1 || rc=$?
  [[ ${rc} -ne 0 ]] \
    || { printf 'FAIL: the sentinel resolver answered with no sentinel anywhere under [%s]\n' "${copy}" >&2; return 1; }
  got="$(bats_source_repo_root)" \
    || { printf 'FAIL: with nothing planted the resolver refused its own loaded copy\n' >&2; return 1; }
  [[ ${got} == "${copy}" ]] \
    || { printf 'FAIL: with nothing planted the resolver named [%s] instead of its loaded copy [%s]\n' "${got}" "${copy}" >&2; return 1; }

  # (b) a sentinel naming a checkout this copy is nowhere inside is not provenance: it is
  # a file that decides a byte gate's root for a tree that never asked.
  printf '%s\n' "${other}" >"${copy}/${BATS_COV_SOURCE_SENTINEL}"
  rc=0
  got="$(bats_source_repo_root_sentinel 2>&1)" || rc=$?
  [[ ${rc} -ne 0 ]] \
    || { printf 'FAIL: a sentinel naming the unrelated checkout [%s] was honoured for a copy of [%s]\n' "${other}" "${copy}" >&2; return 1; }
  got="$(bats_source_repo_root)" \
    || { printf 'FAIL: the unrelated sentinel made the resolver refuse outright instead of ignoring it\n' >&2; return 1; }
  [[ ${got} == "${copy}" ]] \
    || { printf 'FAIL: the stray sentinel pulled the byte gate to [%s]; it names [%s], which is no origin of [%s]\n' "${got}" "${other}" "${copy}" >&2; return 1; }

  # (c) the same file naming the checkout the copy actually sits below is honoured -- or
  # the case above refuses for a reason other than provenance.
  printf '%s\n' "${origin}" >"${copy}/${BATS_COV_SOURCE_SENTINEL}"
  got="$(bats_source_repo_root)" \
    || { printf 'FAIL: a sentinel naming the checkout the copy sits inside was refused\n' >&2; return 1; }
  [[ ${got} == "${origin}" ]] \
    || { printf 'FAIL: the sentinel said [%s] and the resolver answered [%s]\n' "${origin}" "${got}" >&2; return 1; }

  # (d) remove it and the answer returns to the copy.
  rm -f "${copy}/${BATS_COV_SOURCE_SENTINEL}"
  got="$(bats_source_repo_root)" \
    || { printf 'FAIL: the resolver refused its own loaded copy after the sentinel went away\n' >&2; return 1; }
  [[ ${got} == "${copy}" ]] \
    || { printf 'FAIL: after removing the sentinel the resolver still named [%s]\n' "${got}" >&2; return 1; }
}

@test "test_helper: a sentinel one level above the loaded tree cannot decide which tree it is" {
  # The candidate that was `${tree}/..`: every scratch tree sits under a directory an
  # earlier run could have left a sentinel in, and that file outranked the tree that
  # asked. The resolver must ignore that depth entirely, so both resolvers still agree
  # about which tree this is, and must still honour the same bytes one level down.
  local base origin copy other got canonical rc
  base="$(make_scratch)"
  origin="$(checkout_at "${base}/origin")"
  other="$(checkout_at "${base}/unrelated")"
  copy="${origin}/build"
  loaded_copy "${copy}" || { printf 'FAIL: the helper could not be copied into [%s]\n' "${copy}" >&2; return 1; }
  unset EVO_COV_MIRROR EVO_COV_SOURCE_ROOT
  # The stray file, at the depth the resolver used to probe: the copy's own parent.
  printf '%s\n' "${other}" >"${origin}/${BATS_COV_SOURCE_SENTINEL}"
  [[ -f "${origin}/${BATS_COV_SOURCE_SENTINEL}" && -f "${other}/docker-compose.yml" && -d "${other}/tests/bats" ]] \
    || { printf 'FAIL: the planted sentinel names no checkout, so the case below is vacuous\n' >&2; return 1; }
  rc=0
  bats_source_repo_root_sentinel >/dev/null 2>&1 || rc=$?
  [[ ${rc} -ne 0 ]] \
    || { printf 'FAIL: a sentinel in the parent directory of the loaded tree still decided the source root\n' >&2; return 1; }
  canonical="$(bats_canonical_repo_root)" || { printf 'FAIL: the canonical resolver refused its loaded copy\n' >&2; return 1; }
  got="$(bats_source_repo_root)" || { printf 'FAIL: the parent sentinel made the byte gate refuse outright\n' >&2; return 1; }
  [[ ${got} == "${canonical}" && ${got} == "${copy}" ]] \
    || { printf 'FAIL: with a stray sentinel at [%s] naming [%s] the resolvers named canonical [%s] and source [%s], not the loaded copy [%s]\n' \
      "${origin}/${BATS_COV_SOURCE_SENTINEL}" "${other}" "${canonical}" "${got}" "${copy}" >&2; return 1; }
  # The same bytes one level down are read: the file is not simply invisible at that
  # content, it is invisible at that depth.
  printf '%s\n' "${origin}" >"${copy}/${BATS_COV_SOURCE_SENTINEL}"
  got="$(bats_source_repo_root)" \
    || { printf 'FAIL: the resolver refused the sentinel beside its own loaded copy\n' >&2; return 1; }
  [[ ${got} == "${origin}" ]] \
    || { printf 'FAIL: the sentinel beside the loaded copy answered [%s] instead of [%s], so the case above tested nothing\n' "${got}" "${origin}" >&2; return 1; }
}

@test "test_helper: a stray sentinel above this checkout cannot decide its source root" {
  # The reviewer's repro, run against the real helper: a sentinel in the directory above
  # the checkout the suites loaded from used to make the byte gate name some other tree
  # while the canonical resolver beside it named this one. Both resolvers have to answer
  # for the tree that asked, before and after the file is planted.
  local anchor decoy stray got canonical rc
  unset EVO_COV_MIRROR EVO_COV_SOURCE_ROOT
  anchor="$(bats_canonical_repo_root)" \
    || { printf 'FAIL: the canonical resolver refused the checkout it was loaded from\n' >&2; return 1; }
  decoy="$(checkout_at "${BATS_TEST_TMPDIR?}/stray-decoy")"
  stray="${anchor}/../${BATS_COV_SOURCE_SENTINEL}"
  if ! printf '%s\n' "${decoy}" >"${stray}" 2>/dev/null; then
    rm -f "${stray}"
    skip "cannot plant a sentinel at ${stray}; the resolver's own tree is not writable here"
  fi
  STRAY_SENTINEL="${stray}"
  rc=0
  bats_source_repo_root_sentinel >/dev/null 2>&1 || rc=$?
  [[ ${rc} -ne 0 ]] \
    || { printf 'FAIL: %s named [%s] as the source root of this tree\n' "${stray}" "${decoy}" >&2; return 1; }
  canonical="$(bats_canonical_repo_root)" || { printf 'FAIL: the canonical resolver refused with a stray sentinel above it\n' >&2; return 1; }
  got="$(bats_source_repo_root)" || { printf 'FAIL: the byte gate refused with a stray sentinel above it\n' >&2; return 1; }
  [[ ${got} == "${anchor}" && ${canonical} == "${anchor}" ]] \
    || { printf 'FAIL: with %s naming [%s] the resolvers named canonical [%s] and source [%s] instead of [%s]\n' \
      "${stray}" "${decoy}" "${canonical}" "${got}" "${anchor}" >&2; return 1; }
  # Deleting the stray file changes nothing, which is the point: nothing read it.
  rm -f "${stray}"
  STRAY_SENTINEL=""
  got="$(bats_source_repo_root)" \
    || { printf 'FAIL: the byte gate refused once the stray sentinel was gone\n' >&2; return 1; }
  [[ ${got} == "${anchor}" ]] \
    || { printf 'FAIL: after removing %s the resolver named [%s], not [%s]\n' "${stray}" "${got}" "${anchor}" >&2; return 1; }
}

@test "test_helper: with a mirror named only the mirror's own sentinel names a tree" {
  # A stale sentinel somewhere else used to outrank nothing but still answer: with
  # EVO_COV_MIRROR naming one tree and that file naming another, the canonical resolver
  # printed the mirror while the byte gate graded a third checkout, quietly. Both halves
  # have to refuse the same environment, and the mirror's own sentinel has to be the one
  # that answers when the run really has it.
  local base mirror treeB copy out got rc
  base="$(make_scratch)"
  mirror="$(cov_mirror)"
  treeB="$(checkout_at "${base}/treeB")"
  copy="${base}/work"
  loaded_copy "${copy}" || { printf 'FAIL: the helper could not be copied into [%s]\n' "${copy}" >&2; return 1; }
  printf '%s\n' "${treeB}" >"${copy}/${BATS_COV_SOURCE_SENTINEL}"
  rc=0
  out="$(EVO_COV_SOURCE_ROOT= EVO_COV_MIRROR="${mirror}" bats_source_repo_root 2>&1)" || rc=$?
  [[ ${rc} -ne 0 ]] \
    || { printf 'FAIL: a mirror with no sentinel of its own let a stale one beside the helper name [%s] as the shipping tree\n' "${out}" >&2; return 1; }
  [[ ${out} != *"${treeB}"* ]] \
    || { printf 'FAIL: the byte gate graded the tree the stale sentinel names, [%s]: %s\n' "${treeB}" "${out}" >&2; return 1; }
  [[ ${out} == *'EVO_COV_SOURCE_ROOT'* ]] \
    || { printf 'FAIL: the refusal does not name the missing half: %s\n' "${out}" >&2; return 1; }
  rc=0
  out="$(EVO_COV_SOURCE_ROOT= EVO_COV_MIRROR="${mirror}" bats_canonical_repo_root 2>&1)" || rc=$?
  [[ ${rc} -ne 0 ]] \
    || { printf 'FAIL: the canonical resolver named a mirror that carries no harness evidence, so the suites ran an uninstrumented tree while the byte gate graded [%s]\n' "${treeB}" >&2; return 1; }
  # The same sentinel as the mirror's own file is the harness's own answer, and then both
  # resolvers agree: the mirror for the suites, treeB for the bytes.
  cp "${copy}/${BATS_COV_SOURCE_SENTINEL}" "${mirror}/${BATS_COV_SOURCE_SENTINEL}"
  got="$(EVO_COV_SOURCE_ROOT= EVO_COV_MIRROR="${mirror}" bats_source_repo_root)" \
    || { printf 'FAIL: the mirror carrying its own sentinel was refused: %s\n' "${got}" >&2; return 1; }
  [[ ${got} == "${treeB}" ]] \
    || { printf 'FAIL: the sentinel the mirror carries itself named [%s] and the resolver answered [%s]\n' "${treeB}" "${got}" >&2; return 1; }
  got="$(EVO_COV_SOURCE_ROOT= EVO_COV_MIRROR="${mirror}" bats_canonical_repo_root)" \
    || { printf 'FAIL: the canonical resolver refused the mirror the harness named: %s\n' "${got}" >&2; return 1; }
  [[ ${got} == "${mirror}" ]] \
    || { printf 'FAIL: with the mirror named it answered [%s]; the suites would run the uninstrumented copy\n' "${got}" >&2; return 1; }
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
