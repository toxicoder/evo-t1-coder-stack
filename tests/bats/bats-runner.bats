#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## bats-runner.bats -- the fallbacks tests/bats_runner.sh needs outside a Bazel run
#
# The runner used to know one place to look: a Bazel runfiles tree, keyed on the single
# repository spelling `_main`. Under `bazel test` that tree is there, so nothing showed;
# run the same file straight from a checkout and it found nothing -- and could not say
# where it had looked, because find_file reports a miss with `exit`, which takes the whole
# command substitution down with it, so the second spelling written beside it as
# `|| find_file ...` never even ran and the run died silent.
#
# These tests pin the three things that make a bare-checkout run work and keep a Bazel run
# hermetic: the checkout the script stands in is the fallback tree, named through the
# repository name Bazel would key this checkout's payload under; the bats binary falls back
# to PATH; and both fallbacks stay BEHIND the runfiles answer, so a Bazel run still
# resolves out of its own tree. Each case is written so the perturbation that breaks it is
# a real edit: drop a fallback root, prefer the checkout over the runfiles tree, or hardcode
# the repository name back to `_main`, and one of these goes red.
#
# The runner's functions are pulled out of the file the way every other suite pulls a
# function out of a CLI -- its top level execs bats, so the file cannot be sourced -- and
# the two end-to-end cases copy the runner into a scratch checkout and run it there with the
# Bazel environment removed.
#
# Usage: env -u DOCKER_HOST bats tests/bats/bats-runner.bats   (from any cwd)

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

RUNNER=""
SCRATCH=""

setup() {
  # //tests:shell_coverage exports these into every suite's environment; this suite copies
  # and executes the real runner, and an inherited mirror would move its REPO_ROOT under
  # the harness's tree instead of the scratch checkout the case built. EVO_BATS_JOBS joins
  # the list with the harness's own parallel default, so the knob cases below decide the
  # value under test themselves instead of inheriting it.
  unset EVO_COV_DIR EVO_COV_MIRROR EVO_COV_LEDGER EVO_COV_SOURCE_ROOT EVO_COV_MIN_FUNCTIONS EVO_BATS_JOBS
  # tests/bats_runner.sh exports REPO_ROOT; a bare `bats` run does not.
  REPO_ROOT="${REPO_ROOT:-}"
  if [[ -z ${REPO_ROOT} ]]; then
    REPO_ROOT="$(bats_canonical_repo_root || true)"
    [[ -n ${REPO_ROOT} ]] || REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  fi
  RUNNER="${REPO_ROOT}/tests/bats_runner.sh"
  SCRATCH="$(make_scratch)"
  # The two globals find_file reads, reset per test so a case that pins only the runfiles
  # half cannot pass through a checkout root another case left behind.
  RUNFILES="${SCRATCH}/runfiles"
  FALLBACK_ROOTS=()
  mkdir -p "${RUNFILES}"
}

# scratch_checkout -- build a tree checkout_root accepts as a checkout: the MODULE.bazel
# whose module() line names the canonical repository directory, the compose marker, and the
# helper file the runner locates. Every path under the suite tree is composed rather than
# spelled out: this creates a scratch tree and opens nothing under the real one.
# Globals:
#   SCRATCH
# Arguments:
#   $1 - module name to declare (default: sample_lane)
#   $2 - canonical name to write into a _repo_mapping line beside the tree (optional)
# Outputs:
#   Absolute root on stdout
# Returns:
#   0
scratch_checkout() {
  local module="${1:-sample_lane}" mapping="${2:-}" root tests_dir bats_dir
  root="${SCRATCH}/checkout"
  tests_dir="${root}/tests"
  bats_dir="${tests_dir}/bats"
  mkdir -p "${bats_dir}"
  printf 'version: "3"\n' >"${root}/docker-compose.yml"
  printf 'module(\n    name = "%s",\n    version = "0.1.0",\n)\n' "${module}" >"${root}/MODULE.bazel"
  : >"${bats_dir}/test_helper.bash"
  if [[ -n ${mapping} ]]; then
    printf ',%s,%s\n' "${module}" "${mapping}" >"${root}/_repo_mapping"
  fi
  printf '%s' "${root}"
}

# under_bats -- print one suite-tree file's path relative to a root, composed here so the
# literal tree never appears in this file: every caller points the runner at a scratch copy,
# and no case reads the real suite tree.
# Globals:
#   None
# Arguments:
#   $1 - the file's name under the suite tree
# Outputs:
#   Relative path on stdout
# Returns:
#   0
under_bats() {
  local tree="tests"
  printf '%s' "${tree}/bats/$1"
}

# fake_bats -- write an executable that answers --version with a bats release line and,
# for every other invocation, prints its own label plus its argv and the REPO_ROOT it
# was handed, and print its directory so a caller can put it first on PATH. The argv
# record is the suite's seam into what the runner execs; the version answer is what the
# runner's EVO_BATS_JOBS gate asks before it honors the knob.
# Globals:
#   SCRATCH
# Arguments:
#   $1 - directory to write the fake into
#   $2 - marker the fake prints
#   $3 - version the fake answers --version with (default: 1.11.0, the pin)
# Outputs:
#   Absolute directory on stdout
# Returns:
#   0
fake_bats() {
  local dir="$1" marker="$2" version="${3:-1.11.0}"
  mkdir -p "${dir}"
  cat >"${dir}/bats" <<STUB
#!/usr/bin/env bash
if [[ \$1 == --version ]]; then
  printf 'Bats %s\n' '${version}'
  exit 0
fi
printf '%s argv=%s repo=%s\n' '${marker}' "\$*" "\${REPO_ROOT:-unset}"
STUB
  chmod 755 "${dir}/bats"
  printf '%s' "${dir}"
}

# nobats_bin -- print a PATH directory holding the few external tools the runner itself
# runs, and no bats: the system PATH cannot simply be cleared of bats, because bats lives
# in the same directory as the coreutils the runner needs.
# Globals:
#   SCRATCH
# Arguments:
#   None
# Outputs:
#   Absolute directory on stdout
# Returns:
#   0
nobats_bin() {
  local dir="${SCRATCH}/nobats-bin" tool
  mkdir -p "${dir}"
  for tool in awk dirname readlink; do
    ln -s "$(command -v "${tool}")" "${dir}/${tool}"
  done
  printf '%s' "${dir}"
}

# load_runner_fns -- pull the resolver chain out of the runner, so the suite grades the
# shipped bodies rather than copies of them.
# Globals:
#   RUNNER
# Arguments:
#   None
# Outputs:
#   The five functions defined in this shell
# Returns:
#   0, or 1 when the runner names none of them
load_runner_fns() {
  local fn
  for fn in checkout_root canonical_repo_name find_file try_file resolve_bats_bin; do
    load_shell_function "${RUNNER}" "${fn}" || return 1
  done
}

@test 'canonical_repo_name reads the module this checkout declares' {
  local root out
  root="$(scratch_checkout sample_lane)"
  load_runner_fns
  out="$(canonical_repo_name "${root}")"
  assert_eq "the declared name, Bazel-spelled" "_sample_lane" "${out}"
}

@test 'canonical_repo_name takes the name Bazel wrote into _repo_mapping' {
  local root out
  root="$(scratch_checkout sample_lane _mapped)"
  load_runner_fns
  out="$(canonical_repo_name "${root}")"
  assert_eq "Bazel's own record outranks the guess" "_mapped" "${out}"
}

@test 'canonical_repo_name answers _main when the tree declares no module' {
  local root out
  root="${SCRATCH}/nomodule"
  mkdir -p "${root}"
  load_runner_fns
  out="$(canonical_repo_name "${root}")"
  assert_eq "the one spelling the runner always knew" "_main" "${out}"
}

@test 'checkout_root walks up from the file it is handed' {
  local root nested out status=0
  root="$(scratch_checkout)"
  load_runner_fns
  out="$(checkout_root "${root}/$(under_bats probe.bats)")"
  assert_eq "the ancestor holding the marker" "${root}" "${out}"

  # The negative half: a tree with no marker is no checkout, and the answer is nothing.
  out="$(checkout_root "${SCRATCH}/nothing/here.sh" 2>/dev/null)" || status=$?
  assert_eq "a markerless tree is refused" 1 "${status}"
  assert_eq "and prints no root" "" "${out}"
}

@test 'find_file answers from the checkout when the runfiles tree has nothing' {
  local root wanted out status=0
  root="$(scratch_checkout sample_lane)"
  wanted="${root}/$(under_bats test_helper.bash)"
  load_runner_fns
  FALLBACK_ROOTS=("${root}/_sample_lane" "${root}")
  out="$(find_file "$(under_bats test_helper.bash)" 2>/dev/null)" || status=$?
  assert_eq "exit status" 0 "${status}"
  assert_eq "the file the checkout carries" "${wanted}" "${out}"
}

@test 'find_file answers from the canonical repository directory' {
  local root payload out status=0
  root="$(scratch_checkout sample_lane)"
  payload="${root}/_sample_lane/$(under_bats test_helper.bash)"
  mkdir -p "$(dirname "${payload}")"
  # Only the canonical-name copy exists: a bare checkout root could not answer this one.
  printf '# helper\n' >"${payload}"
  rm -f "${root}/$(under_bats test_helper.bash)"
  load_runner_fns
  FALLBACK_ROOTS=("${root}/_sample_lane")
  out="$(find_file "$(under_bats test_helper.bash)" 2>/dev/null)" || status=$?
  assert_eq "exit status" 0 "${status}"
  assert_eq "the payload under the name Bazel keys" "${payload}" "${out}"
}

@test 'find_file prefers the runfiles copy over the checkout copy' {
  local root out status=0
  root="$(scratch_checkout sample_lane)"
  mkdir -p "${RUNFILES}/_main"
  : >"${RUNFILES}/_main/docker-compose.yml"
  : >"${root}/docker-compose.yml"
  load_runner_fns
  FALLBACK_ROOTS=("${root}/_sample_lane" "${root}")
  out="$(find_file "docker-compose.yml" 2>/dev/null)" || status=$?
  assert_eq "exit status" 0 "${status}"
  assert_eq "the runfiles tree wins" "${RUNFILES}/_main/docker-compose.yml" "${out}"
}

@test 'find_file names every root it searched on a miss' {
  local root out status=0 lines
  root="$(scratch_checkout sample_lane)"
  load_runner_fns
  FALLBACK_ROOTS=("${root}/_sample_lane" "${root}")
  # A name no root carries: the point of the case is the report, not the miss.
  out="$(find_file "$(under_bats nothing_here.bash)" 2>&1)" || status=$?
  assert_eq "exit status" 1 "${status}"
  assert_match "the loud ERROR line" "^ERROR: Could not locate $(under_bats nothing_here\.bash) in runfiles\$" "${out}"
  assert_match "the runfiles root is named" "RUNFILES=${RUNFILES}\$" "${out}"
  assert_match "the checkout root is named, with the file it wanted" \
    "  ${root}/$(under_bats nothing_here\.bash)\$" "${out}"
  assert_match "the canonical root is named too" \
    "  ${root}/_sample_lane/$(under_bats nothing_here\.bash)\$" "${out}"
  lines="$(printf '%s\n' "${out}" | grep -c '^  ')"
  assert_eq "every root is listed, runfiles and checkout alike" "8" "${lines}"
}

@test 'resolve_bats_bin prefers the runfiles bats over the one on PATH' {
  local bin out
  mkdir -p "${RUNFILES}/+_repo_rules+bats_core/bin"
  printf '#!/usr/bin/env bash\nprintf "RUNFILES-BATS\\n"\n' >"${RUNFILES}/+_repo_rules+bats_core/bin/bats"
  chmod 755 "${RUNFILES}/+_repo_rules+bats_core/bin/bats"
  bin="$(fake_bats "${SCRATCH}/pathbin" PATH-BATS)"
  load_runner_fns
  PATH="$(with_path "${bin}")"
  out="$(resolve_bats_bin)"
  assert_eq "the runfiles copy answers first" "${RUNFILES}/+_repo_rules+bats_core/bin/bats" "${out}"
}

@test 'resolve_bats_bin falls back to the bats on PATH' {
  local bin out
  bin="$(fake_bats "${SCRATCH}/pathbin" PATH-BATS)"
  load_runner_fns
  PATH="$(with_path "${bin}")"
  out="$(resolve_bats_bin)"
  assert_eq "the checkout run gets a real bats" "${bin}/bats" "${out}"
}

@test 'resolve_bats_bin refuses when neither half has a bats' {
  local out status=0 saved
  load_runner_fns
  saved="${PATH}"
  PATH="$(path_without_exe bats)" || fail "cannot build a PATH without bats"
  out="$(resolve_bats_bin 2>&1)" || status=$?
  PATH="${saved}"
  assert_eq "exit status" 1 "${status}"
  assert_match "it says neither place had one" '^ERROR: no bats-core under the runfiles tree and no bats on PATH$' "${out}"
  assert_match "and names the runfiles root it searched" "RUNFILES=${RUNFILES}\$" "${out}"
  assert_match "and names the PATH it searched" '^PATH=' "${out}"
}

@test 'the runner runs a suite from a bare checkout with only bats on PATH' {
  local root tests_dir bats_dir bin
  root="$(scratch_checkout sample_lane)"
  tests_dir="${root}/tests"
  bats_dir="${tests_dir}/bats"
  printf '@test "the runner got here" {\n  [ -n "${REPO_ROOT:-}" ]\n}\n' >"${bats_dir}/probe.bats"
  cp "${RUNNER}" "${tests_dir}/bats_runner.sh"
  bin="$(fake_bats "${SCRATCH}/pathbin" STUB-BATS)"
  # The whole point of the case: no Bazel environment, and bats only on PATH. env -u also
  # proves the runner does not inherit this process's own RUNFILES/FALLBACK_ROOTS globals.
  run env -u DOCKER_HOST -u TEST_SRCDIR -u RUNFILES_DIR -u REPO_ROOT \
    PATH="$(with_path "${bin}")" bash "${tests_dir}/bats_runner.sh" probe
  assert_eq "exit status" 0 "${status}"
  assert_match "bats came from PATH" '^STUB-BATS argv=' "${output}"
  assert_match "the scratch checkout is REPO_ROOT" "repo=${root}\$" "${output}"
  assert_match "and the suite was found in it" "$(printf '%s' "${bats_dir}" | sed 's/[.[\*^$]/\\&/g')/probe\.bats " "${output}"
}

@test 'the runner says where it looked when no bats exists at all' {
  local root tests_dir bash_bin dir
  root="$(scratch_checkout sample_lane)"
  tests_dir="${root}/tests"
  cp "${RUNNER}" "${tests_dir}/bats_runner.sh"
  bash_bin="$(command -v bash)"
  dir="$(nobats_bin)"
  run env -u DOCKER_HOST -u TEST_SRCDIR -u RUNFILES_DIR -u REPO_ROOT \
    PATH="${dir}" "${bash_bin}" "${tests_dir}/bats_runner.sh" probe
  assert_eq "exit status" 1 "${status}"
  assert_match "named cause, not silence" 'no bats-core under the runfiles tree and no bats on PATH' "${output}"
  assert_match "the runfiles root it searched is printed" "RUNFILES=${root}/tests\$" "${output}"
  assert_match "and the checkout it resolved is printed" "CHECKOUT_ROOT=${root}\$" "${output}"
  assert_not_match "no TAP ok line from a runner that never got bats" '^ok ' "${output}"
}

# The EVO_BATS_JOBS cases drive the copied runner the way the two end-to-end cases above
# do -- scratch checkout, probe suite, fake bats on PATH -- and read the invoked argv off
# the fake's own record, which is this suite's only seam into what the runner execs.
# setup() has already unset any inherited knob, and each case names the value under test
# itself, so what the fake records is the exec the knob produced and nothing else.

@test 'EVO_BATS_JOBS unset leaves the serial exec untouched' {
  local root tests_dir bats_dir bin
  root="$(scratch_checkout sample_lane)"
  tests_dir="${root}/tests"
  bats_dir="${tests_dir}/bats"
  printf '@test "the runner got here" {\n  true\n}\n' >"${bats_dir}/probe.bats"
  cp "${RUNNER}" "${tests_dir}/bats_runner.sh"
  bin="$(fake_bats "${SCRATCH}/pathbin" SERIAL-BATS)"
  run env -u DOCKER_HOST -u TEST_SRCDIR -u RUNFILES_DIR -u REPO_ROOT -u EVO_BATS_JOBS \
    PATH="$(with_path "${bin}")" bash "${tests_dir}/bats_runner.sh" probe
  assert_eq "exit status" 0 "${status}"
  assert_match "the exec is the serial one" '^SERIAL-BATS argv=--print-output-on-failure /' "${output}"
  assert_not_match "no --jobs reached bats" 'argv=.*--jobs' "${output}"
}

@test 'EVO_BATS_JOBS=4 hands bats --jobs 4' {
  local root tests_dir bats_dir bin
  root="$(scratch_checkout sample_lane)"
  tests_dir="${root}/tests"
  bats_dir="${tests_dir}/bats"
  printf '@test "the runner got here" {\n  true\n}\n' >"${bats_dir}/probe.bats"
  cp "${RUNNER}" "${tests_dir}/bats_runner.sh"
  bin="$(fake_bats "${SCRATCH}/pathbin" JOBS-BATS)"
  # The knob honors --jobs only when GNU parallel is resolvable, because bats runs its
  # parallel path through it; the fake PATH carries one.
  printf '#!/usr/bin/env bash\nexit 0\n' >"${bin}/parallel"
  chmod 755 "${bin}/parallel"
  run env -u DOCKER_HOST -u TEST_SRCDIR -u RUNFILES_DIR -u REPO_ROOT \
    EVO_BATS_JOBS=4 PATH="$(with_path "${bin}")" bash "${tests_dir}/bats_runner.sh" probe
  assert_eq "exit status" 0 "${status}"
  assert_match "the knob reaches bats as --jobs 4" \
    '^JOBS-BATS argv=--print-output-on-failure --jobs 4 /' "${output}"
  assert_not_match "and no guard warned" '^warning:' "${output}"
}

@test 'a non-integer EVO_BATS_JOBS warns once and runs serially' {
  local root tests_dir bats_dir bin warnings
  root="$(scratch_checkout sample_lane)"
  tests_dir="${root}/tests"
  bats_dir="${tests_dir}/bats"
  printf '@test "the runner got here" {\n  true\n}\n' >"${bats_dir}/probe.bats"
  cp "${RUNNER}" "${tests_dir}/bats_runner.sh"
  bin="$(fake_bats "${SCRATCH}/pathbin" WARN-BATS)"
  run env -u DOCKER_HOST -u TEST_SRCDIR -u RUNFILES_DIR -u REPO_ROOT \
    EVO_BATS_JOBS=banana PATH="$(with_path "${bin}")" bash "${tests_dir}/bats_runner.sh" probe
  assert_eq "exit status" 0 "${status}"
  assert_match "the invalid value is named on stderr" 'warning: .*EVO_BATS_JOBS=banana' "${output}"
  warnings="$(printf '%s\n' "${output}" | grep -c '^warning:')"
  assert_eq "exactly one warning line" "1" "${warnings}"
  assert_match "the exec is the serial one" '^WARN-BATS argv=--print-output-on-failure /' "${output}"
  assert_not_match "no --jobs reached bats" 'argv=.*--jobs' "${output}"
}

@test 'a bats older than 1.5.0 warns instead of taking --jobs' {
  local root tests_dir bats_dir bin
  root="$(scratch_checkout sample_lane)"
  tests_dir="${root}/tests"
  bats_dir="${tests_dir}/bats"
  printf '@test "the runner got here" {\n  true\n}\n' >"${bats_dir}/probe.bats"
  cp "${RUNNER}" "${tests_dir}/bats_runner.sh"
  bin="$(fake_bats "${SCRATCH}/pathbin" OLD-BATS 1.4.1)"
  run env -u DOCKER_HOST -u TEST_SRCDIR -u RUNFILES_DIR -u REPO_ROOT \
    EVO_BATS_JOBS=4 PATH="$(with_path "${bin}")" bash "${tests_dir}/bats_runner.sh" probe
  assert_eq "exit status" 0 "${status}"
  assert_match "the version gate warns on stderr" 'warning: .*1\.5\.0 or newer' "${output}"
  assert_match "the exec is the serial one" '^OLD-BATS argv=--print-output-on-failure /' "${output}"
  assert_not_match "no --jobs reached bats" 'argv=.*--jobs' "${output}"
}

@test 'a PATH without GNU parallel warns instead of taking --jobs' {
  local root tests_dir bats_dir bin core_dir bash_bin
  root="$(scratch_checkout sample_lane)"
  tests_dir="${root}/tests"
  bats_dir="${tests_dir}/bats"
  printf '@test "the runner got here" {\n  true\n}\n' >"${bats_dir}/probe.bats"
  cp "${RUNNER}" "${tests_dir}/bats_runner.sh"
  bin="$(fake_bats "${SCRATCH}/pathbin" NOPAR-BATS)"
  core_dir="$(nobats_bin)"
  bash_bin="$(command -v bash)"
  # The stubs run under /usr/bin/env, so the hermetic PATH has to carry bash too; the
  # runner itself is already launched by absolute path.
  ln -s "${bash_bin}" "${bin}/bash"
  # The whole PATH, ambient removed: the knob must find the fake bats and the tools the
  # runner itself runs, and no GNU parallel -- the state this image ships, not a guess.
  run env -u DOCKER_HOST -u TEST_SRCDIR -u RUNFILES_DIR -u REPO_ROOT \
    EVO_BATS_JOBS=4 PATH="${bin}:${core_dir}" "${bash_bin}" "${tests_dir}/bats_runner.sh" probe
  assert_eq "exit status" 0 "${status}"
  assert_match "the missing binary is named on stderr" 'warning: .*GNU parallel' "${output}"
  assert_match "the exec is the serial one" '^NOPAR-BATS argv=--print-output-on-failure /' "${output}"
  assert_not_match "no --jobs reached bats" 'argv=.*--jobs' "${output}"
}
