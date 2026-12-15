#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## coverage-hermetic.bats -- hermetic pins for the coverage harness itself
#
# tests/coverage/shell_cov.sh is the thing that answers "did the suites actually run
# the production shell", so the failure this suite pins is the one where it answers
# that question without having measured anything. Three holes a panel drove by hand:
# a ledger deleted mid-run, a ledger emptied mid-run, and a floor of zero that every
# percentage clears. Each has to refuse with a named cause and a non-zero status, and
# none of them may print the ok lines a green run prints -- a gate that says ok after
# measuring nothing is worse than a gate that is absent.
#
# The suite also pins the operator's route in: docs/contribute/test-with-bazel.md has
# to carry the direct invocation and the floor override the harness's own Usage block
# advertises, both taken out of that block rather than retyped here.
#
# The scratch directory is pinned too: the mirror is the suites' cwd and the ledger
# sits beside it, so two runs sharing one name delete each other's evidence.
#
# Everything runs against a copied harness in a scratch checkout whose tests/bats_runner.sh
# is a fake that writes (or destroys) the ledger the instrumented mirror would have
# written. Nothing here drives the real suites: that is //tests:shell_coverage, and this
# suite owes it a fast, daemon-free, network-free run of its own.
#
# The runner's find_file is pinned from outside tests/bats_runner.sh: sourcing that
# file's own top level execs bats, so its function is pulled out the way every other
# suite pulls a function out of a CLI.
#
# Usage: bazelisk test //tests:bats_coverage_hermetic_test   (from any cwd)

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT="${REPO_ROOT:-}"
HARNESS=""
DOC_PAGE=""

setup() {
  # //tests:shell_coverage runs this suite INSIDE its own harness, which exports
  # EVO_COV_DIR/EVO_COV_MIRROR/EVO_COV_LEDGER into every suite's environment. Inheriting
  # them here would point a nested run at the outer run's directory, and the nested
  # harness's own clean-up would delete the ledger the outer verdict is read from.
  unset EVO_COV_DIR EVO_COV_MIRROR EVO_COV_LEDGER EVO_COV_SOURCE_ROOT EVO_COV_MIN_FUNCTIONS
  # tests/bats_runner.sh exports REPO_ROOT; a bare `bats` run does not, so resolve it the
  # way every other suite does before reading the harness out of it.
  if [[ -z ${REPO_ROOT} ]]; then
    REPO_ROOT="$(bats_canonical_repo_root || true)"
    [[ -n ${REPO_ROOT} ]] || REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  fi
  HARNESS="${REPO_ROOT}/tests/coverage/shell_cov.sh"
  DOC_PAGE="${REPO_ROOT}/docs/contribute/test-with-bazel.md"
  SCRATCH="$(make_scratch)"
}

# usage_value <regex> -- print the first match of <regex> inside the harness's own
# Usage block. The two page pins below take both of their strings from here rather
# than from a copy typed into a test, so renaming the script path or the floor
# override in the header turns this suite red instead of quietly leaving the page
# documenting an invocation that no longer exists.
usage_value() {
  local pattern="$1" found
  found="$(sed -n '/^# Usage:/,/^[^#]/p' "${HARNESS}" |
    grep -Eo -- "${pattern}" | head -n 1)" || true
  printf '%s' "${found}"
}

# regex_of <literal> -- the literal as a grep -E pattern, dots escaped, so a derived
# path cannot match a near-miss.
regex_of() {
  local literal="$1"
  printf '%s' "${literal//./\\.}"
}

# fake_checkout -- build a scratch tree the harness accepts as a checkout: the two
# markers cov_repo_root probes for, one production function for the aggregator to
# count, and a copy of the harness so the run measures these bytes and nothing in the
# real tree. $1 selects the fixture: "parallel" adds a second production function for
# the ledger-content pair test below; every other mode carries demo.sh alone.
fake_checkout() {
  local mode="${1:-record}" root tests_dir
  root="${SCRATCH}/checkout"
  tests_dir="${root}/tests"
  # The suite tree cov_repo_root probes for is named through tests_dir: this text
  # creates that directory in scratch and opens nothing under it.
  mkdir -p "${root}/scripts/lib" "${tests_dir}/coverage" "${tests_dir}/bats"
  : >"${root}/docker-compose.yml"
  cat >"${root}/scripts/lib/demo.sh" <<'DEMO'
#!/usr/bin/env bash
demo() {
  :
}
DEMO
  if [[ ${mode} == "parallel" ]]; then
    cat >"${root}/scripts/lib/demo2.sh" <<'DEMO2'
#!/usr/bin/env bash
demo2() {
  :
}
DEMO2
  fi
  cp "${HARNESS}" "${tests_dir}/coverage/shell_cov.sh"
  cp "${REPO_ROOT}/tests/coverage/aggregate.py" "${tests_dir}/coverage/aggregate.py"
  cp "${REPO_ROOT}/tests/coverage/instrument.py" "${tests_dir}/coverage/instrument.py"

  # The stand-in for the bats run. It records the invocation line the instrumented
  # mirror writes, or destroys it, which is the only way a caller can hand the harness
  # a ledger that went missing after the suites started. The parallel mode records the
  # fixture's two functions through one writer per job when EVO_BATS_JOBS is an integer
  # >= 2 -- what bats --jobs gives a replay -- and one at a time otherwise.
  cat >"${root}/tests/bats_runner.sh" <<'RUNNER'
#!/usr/bin/env bash
set -euo pipefail
case "${FAKE_RUNNER_MODE:-record}" in
  record)
    printf 'scripts/lib/demo.sh\tdemo\n' >>"${EVO_COV_LEDGER}"
    ;;
  parallel)
    jobs="${EVO_BATS_JOBS:-}"
    if [[ ${jobs} =~ ^[1-9][0-9]*$ ]] && [[ ${jobs} -ge 2 ]]; then
      printf 'scripts/lib/demo.sh\tdemo\n' >>"${EVO_COV_LEDGER}" &
      printf 'scripts/lib/demo2.sh\tdemo2\n' >>"${EVO_COV_LEDGER}" &
      wait
    else
      printf 'scripts/lib/demo.sh\tdemo\n' >>"${EVO_COV_LEDGER}"
      printf 'scripts/lib/demo2.sh\tdemo2\n' >>"${EVO_COV_LEDGER}"
    fi
    ;;
  gone)
    rm -f "${EVO_COV_LEDGER}"
    ;;
  empty)
    : >"${EVO_COV_LEDGER}"
    ;;
  *)
    printf 'error: unknown FAKE_RUNNER_MODE=%s\n' "${FAKE_RUNNER_MODE}" >&2
    exit 2
    ;;
esac
exit "${FAKE_RUNNER_RC:-0}"
RUNNER
  chmod 755 "${root}/tests/bats_runner.sh"
  printf '%s' "${root}"
}

# run_harness -- invoke the copied harness from its own checkout root, so cov_repo_root
# resolves the scratch tree and never the caller's.
run_harness() {
  local root="$1"
  run bash "${root}/tests/coverage/shell_cov.sh"
}

@test 'a measured run still prints every line the other suites grep' {
  local root
  root="$(fake_checkout record)"
  run_harness "${root}"
  assert_eq "exit status" 0 "${status}"
  assert_match "invocation count" '^ok: 1 function invocations recorded$' "${output}"
  assert_match "measured files" '^files measured: 1$' "${output}"
  assert_match "functions reached" '^functions: 1/1 reached \(100\.0%\)$' "${output}"
  assert_match "green summary" '^summary: every production function reached \(floor 100%\)$' "${output}"
}

@test 'two runs get two different private work dirs' {
  local first second first_dir second_dir
  first="$(fake_checkout record)"
  run_harness "${first}"
  assert_eq "first exit status" 0 "${status}"
  assert_match "first work dir printed" '^work dir: .*evo-cov\.' "${output}"
  first_dir="$(printf '%s\n' "${output}" | sed -n 's/^work dir: //p')"

  second="$(fake_checkout record)"
  run_harness "${second}"
  assert_eq "second exit status" 0 "${status}"
  second_dir="$(printf '%s\n' "${output}" | sed -n 's/^work dir: //p')"

  [[ ${first_dir} != "${second_dir}" ]] ||
    fail "two runs shared the work dir ${first_dir}"
  [[ -f ${first_dir}/ledger.tsv ]] || fail "the first run's ledger is not under its own work dir"
  [[ -f ${second_dir}/ledger.tsv ]] || fail "the second run's ledger is not under its own work dir"
}

@test 'an operator-named EVO_COV_DIR is still honoured' {
  local root named
  root="$(fake_checkout record)"
  named="${SCRATCH}/operator-dir"
  export EVO_COV_DIR="${named}"
  run_harness "${root}"
  assert_eq "exit status" 0 "${status}"
  assert_match "the named dir is used" "^work dir: ${named}\$" "${output}"
  assert_file_exists "the ledger sits in the named dir" "${named}/ledger.tsv"
}

@test 'a deleted ledger is refused, not reported as a clean run' {
  local root
  root="$(fake_checkout gone)"
  export FAKE_RUNNER_MODE=gone
  run_harness "${root}"
  assert_eq "exit status" 1 "${status}"
  assert_match "named cause" '^error: the invocation ledger .*/ledger\.tsv is gone; nothing was measured$' "${output}"
  assert_not_match "no invocation count printed" 'function invocations recorded' "${output}"
  assert_not_match "no green summary printed" 'summary: every production function reached' "${output}"
}

@test 'an emptied ledger is refused, not reported as a clean run' {
  local root
  root="$(fake_checkout empty)"
  export FAKE_RUNNER_MODE=empty
  run_harness "${root}"
  assert_eq "exit status" 1 "${status}"
  assert_match "named cause" '^error: the invocation ledger .*/ledger\.tsv is empty; nothing was measured$' "${output}"
  assert_not_match "no invocation count printed" 'function invocations recorded' "${output}"
  assert_not_match "no green summary printed" 'summary: every production function reached' "${output}"
}

@test 'a floor of zero is refused rather than printed as ok' {
  local root
  root="$(fake_checkout record)"
  export EVO_COV_MIN_FUNCTIONS=0
  run_harness "${root}"
  assert_eq "exit status" 1 "${status}"
  assert_match "named cause" '^error: --min-functions=0 is not a floor' "${output}"
  assert_not_match "no green summary printed" 'summary: every production function reached' "${output}"
  assert_not_match "no floor verdict printed" '^summary: [0-9]* reached,' "${output}"
}

# The replay the harness now runs in parallel by default: EVO_BATS_JOBS rides through
# to the runner, and the fixture's parallel mode records its two functions through
# concurrent writers instead of one at a time. What a parallel replay must not break is
# the ledger's content, so the same fixture is replayed once per shape and the two
# ledgers are compared as the sets of function names they carry.

@test 'a parallel replay and a serial one record the same ledger' {
  local root parallel_dir serial_dir parallel_ledger serial_ledger
  root="$(fake_checkout parallel)"
  export FAKE_RUNNER_MODE=parallel

  export EVO_BATS_JOBS=2
  run_harness "${root}"
  assert_eq "parallel replay exit status" 0 "${status}"
  parallel_dir="$(printf '%s\n' "${output}" | sed -n 's/^work dir: //p')"
  [[ -n ${parallel_dir} ]] || fail "the parallel replay printed no work dir"
  parallel_ledger="${parallel_dir}/ledger.tsv"

  # EVO_BATS_JOBS=1 is the serial replay: the harness keeps an operator's value, and
  # the fixture records one line at a time when the knob names no parallelism.
  export EVO_BATS_JOBS=1
  run_harness "${root}"
  assert_eq "serial replay exit status" 0 "${status}"
  serial_dir="$(printf '%s\n' "${output}" | sed -n 's/^work dir: //p')"
  [[ -n ${serial_dir} ]] || fail "the serial replay printed no work dir"
  serial_ledger="${serial_dir}/ledger.tsv"

  local parallel_count serial_count parallel_functions serial_functions
  assert_file_exists "the parallel ledger is on disk" "${parallel_ledger}"
  assert_file_exists "the serial ledger is on disk" "${serial_ledger}"
  parallel_count="$(wc -l <"${parallel_ledger}")"
  serial_count="$(wc -l <"${serial_ledger}")"
  [[ ${parallel_count} -gt 0 && ${serial_count} -gt 0 ]] ||
    fail "a replay recorded nothing: parallel=${parallel_count} serial=${serial_count}"
  assert_eq "both ledgers record the same number of invocations" \
    "${serial_count}" "${parallel_count}"
  parallel_functions="$(cut -f2 "${parallel_ledger}" | sort -u)"
  serial_functions="$(cut -f2 "${serial_ledger}" | sort -u)"
  assert_eq "both ledgers cover the same function names" \
    "${serial_functions}" "${parallel_functions}"
}

@test 'aggregate.py refuses a ledger that recorded no invocation' {
  local root ledger
  root="$(fake_checkout record)"
  ledger="${SCRATCH}/quiet-ledger.tsv"
  : >"${ledger}"
  run python3 "${REPO_ROOT}/tests/coverage/aggregate.py" \
    --root "${root}" --ledger "${ledger}"
  assert_eq "exit status" 1 "${status}"
  assert_match "named cause" 'records no function invocation; nothing was measured' "${output}"
  assert_not_match "no green summary printed" 'summary: every production function reached' "${output}"
}

@test 'find_file refuses a name it was not given' {
  local runfiles body out status=0
  runfiles="${SCRATCH}/runfiles"
  mkdir -p "${runfiles}/+_repo_rules+bats_core/bin"
  printf '#!/usr/bin/env bash\n' >"${runfiles}/+_repo_rules+bats_core/bin/bats"

  # bats_runner.sh's top level execs bats, so only the function is taken from it.
  load_shell_function "${REPO_ROOT}/tests/bats_runner.sh" find_file
  RUNFILES="${runfiles}"
  out="$(find_file "_main/docker-compose.yml" 2>&1)" || status=$?

  assert_eq "exit status" 1 "${status}"
  assert_match "loud ERROR line" '^ERROR: Could not locate _main/docker-compose\.yml in runfiles$' "${out}"
  assert_not_match "no unrelated file returned" '+_repo_rules+bats_core/bin/bats' "${out}"
}

@test 'find_file answers with the file it was named for' {
  local runfiles wanted out status=0
  runfiles="${SCRATCH}/runfiles"
  mkdir -p "${runfiles}/+_repo_rules+bats_core/bin" "${runfiles}/scripts/lib"
  printf '#!/usr/bin/env bash\n' >"${runfiles}/+_repo_rules+bats_core/bin/bats"
  wanted="${runfiles}/scripts/lib/common.sh"
  : >"${wanted}"

  load_shell_function "${REPO_ROOT}/tests/bats_runner.sh" find_file
  RUNFILES="${runfiles}"
  out="$(find_file "scripts/lib/common.sh" 2>/dev/null)" || status=$?

  assert_eq "exit status" 0 "${status}"
  assert_eq "the exact path named" "${wanted}" "${out}"
}

# The page at docs/contribute/test-with-bazel.md is the only place an operator meets
# the two invocations the harness advertises in its own header: the Bazel target is
# the gate, and the direct form is the one that answers "what does this one suite
# cover" while you work. Both strings below come out of that header, so the pin breaks
# on either side drifting, and neither assertion is satisfied by a passing mention.

@test 'the page names the direct invocation the harness advertises' {
  local script page
  assert_file_exists "the contributor coverage page exists" "${DOC_PAGE}"
  script="$(usage_value 'tests/coverage/[a-z_]+\.sh')"
  [[ -n ${script} ]] ||
    fail "the harness's Usage block names no script path to derive the invocation from"
  page="$(cat "${DOC_PAGE}")"
  assert_contains_file "the page runs the harness directly" "${DOC_PAGE}" \
    "^bash $(regex_of "${script}") .*\$"
  # The harness ships 0644, so the ./ form the page must not teach would only fail.
  assert_not_match "the page never offers the un-executable ./ form" \
    "^\./$(regex_of "${script}")" "${page}"
}

@test 'the page names the floor override the harness advertises' {
  local assign script page
  assign="$(usage_value 'EVO_COV_[A-Z_]+=[0-9]+')"
  script="$(usage_value 'tests/coverage/[a-z_]+\.sh')"
  [[ -n ${assign} && -n ${script} ]] ||
    fail "the harness's Usage block names no floor override to derive the page pin from"
  page="$(cat "${DOC_PAGE}")"
  # Anchored to a whole command line: a page that only mentions the variable in prose
  # does not clear this.
  assert_contains_file "the page carries the floor override as a runnable line" "${DOC_PAGE}" \
    "^$(regex_of "${assign}") bash .*$(regex_of "${script}")"
  assert_not_match "the page never advertises the floor the harness refuses" \
    "${assign%%=*}=0" "${page}"
}
