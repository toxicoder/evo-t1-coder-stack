#!/usr/bin/env bats
#
# ## spark-configure.bats — unit coverage for scripts/lib/spark.sh
#
# Entry-script cases for spark-configure.sh are added beside these lib cases.
# Hermetic: curl, ssh, and timeout resolve through tests/bats/tool_stubs.
# Usage: bazelisk test //tests:bats_spark_configure_test   (from any cwd)
# Safety: no daemon, no network, no Spark box.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  export STUB_LOG="${BATS_TEST_TMPDIR}/stub-logs"
  mkdir -p "${STUB_LOG}"
  use_stubs timeout curl ssh
}

source_libs() {
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/scripts/lib/common.sh"
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/scripts/lib/spark.sh"
}

@test "spark: derive_spark_hosts honours the SPARK_HOSTS environment override" {
  source_libs
  SPARK_HOSTS="h1 h2"
  derive_spark_hosts "${BATS_TEST_TMPDIR}/.env"
  [ "${SPARK_HOSTS_SOURCE}" = "env" ]
  [ "${SPARK_HOSTS_RESOLVED}" = "h1 h2" ]
}

@test "spark: derive_spark_hosts derives and dedupes hosts from .env" {
  source_libs
  # One box spelled two ways (its host key and its full /v1 URL) has to yield one
  # entry; the second box is named only in a URL, which is the other half of the list.
  printf '%s\n' 'SPARK1_HOST=10.9.8.7' 'SPARK1_OPENAI_URL="http://10.9.8.7:8888/v1"' 'SPARK2_OPENAI_URL=http://10.9.8.6:8888/v1' > "${BATS_TEST_TMPDIR}/.env"
  derive_spark_hosts "${BATS_TEST_TMPDIR}/.env"
  [ "${SPARK_HOSTS_SOURCE}" = "derived" ]
  [ "${SPARK_HOSTS_RESOLVED}" = "10.9.8.7 10.9.8.6" ]
}

# The dedup test above still reads the same whether or not the retired keys sit in the
# derivation list, because every host it names is reachable another way. This is the
# falsifying half: a .env whose ONLY Spark keys are the retired SPARKn_OLLAMA_URL pair has
# to fall through to the placeholder trio. Put either key back into derive_spark_hosts'
# list and this fails with "10.9.8.7 10.9.8.6" from source "derived".
@test "spark: the retired SPARKn_OLLAMA_URL keys do not feed the host list" {
  source_libs
  printf '%s\n' 'SPARK1_OLLAMA_URL=http://10.9.8.7:11434' 'SPARK2_OLLAMA_URL=http://10.9.8.6:11434' > "${BATS_TEST_TMPDIR}/stale.env"
  derive_spark_hosts "${BATS_TEST_TMPDIR}/stale.env"
  [ "${SPARK_HOSTS_SOURCE}" = "default" ]
  [ "${SPARK_HOSTS_RESOLVED}" = "spark-1.lan spark-2.lan spark-3.lan" ]
}

@test "spark: derive_spark_hosts falls back to the placeholder trio" {
  source_libs
  derive_spark_hosts "${BATS_TEST_TMPDIR}/.env"
  [ "${SPARK_HOSTS_SOURCE}" = "default" ]
  [ "${SPARK_HOSTS_RESOLVED}" = "spark-1.lan spark-2.lan spark-3.lan" ]
}

# SPARKn_HOST is the key the operator sets once and the one docker-compose.yml
# composes every Spark URL from, so the CLIs have to read it: a .env that names
# its boxes only there still has to point the fleet at those boxes.
@test "spark: derive_spark_hosts reads the SPARKn_HOST keys" {
  source_libs
  printf '%s\n' 'SPARK1_HOST=10.9.8.7' 'SPARK2_HOST=10.9.8.6' 'SPARK3_HOST=10.9.8.6' > "${BATS_TEST_TMPDIR}/.env"
  derive_spark_hosts "${BATS_TEST_TMPDIR}/.env"
  [ "${SPARK_HOSTS_SOURCE}" = "derived" ]
  [ "${SPARK_HOSTS_RESOLVED}" = "10.9.8.7 10.9.8.6" ]
}

@test "spark: spark_openai_url composes the URL the proxy is handed" {
  source_libs
  printf '%s\n' 'SPARK2_HOST=tbox' > "${BATS_TEST_TMPDIR}/.env"
  run spark_openai_url "${BATS_TEST_TMPDIR}/.env" 2
  [ "${status}" -eq 0 ]
  [ "${output}" = "http://tbox:8888/v1" ]
}

@test "spark: spark_openai_url prefers the explicit full-URL override" {
  source_libs
  printf '%s\n' 'SPARK1_HOST=tbox' 'SPARK1_OPENAI_URL=https://proxy.example/v1' > "${BATS_TEST_TMPDIR}/.env"
  run spark_openai_url "${BATS_TEST_TMPDIR}/.env" 1
  [ "${status}" -eq 0 ]
  [ "${output}" = "https://proxy.example/v1" ]
}

@test "spark: spark_openai_url reports a box with no host as no URL" {
  source_libs
  : > "${BATS_TEST_TMPDIR}/.env"
  run spark_openai_url "${BATS_TEST_TMPDIR}/.env" 3
  [ "${status}" -eq 1 ]
  [ -z "${output}" ]
}

@test "spark: probe_http treats an unanswered probe as empty, not as a pass" {
  source_libs
  x="$(probe_http 8 "http://10.255.255.1:11434/version")"
  [ -z "${x}" ]
  [[ "$(stub_log_last timeout)" == timeout* ]]
}

@test "spark: probe_http passes an answering body through" {
  source_libs
  export STUB_CURL_OUT="DGX Spark GB10"
  x="$(probe_http 8 "http://10.0.0.9:11434/version")"
  [ "${x}" = "DGX Spark GB10" ]
}

@test "spark: probe_transport ferries one base64 script, capped and quoted" {
  source_libs
  export STUB_SSH_EXEC=1
  payload="$(printf '%s' 'echo reported: 424242' | base64 | tr -d '\n')"
  probe_transport 30 22 "spark-1@10.0.0.1" "${payload}" > "${BATS_TEST_TMPDIR}/got"
  grep -qx "reported: 424242" "${BATS_TEST_TMPDIR}/got"
  [[ "$(stub_log_last timeout)" == "timeout 30 ssh -n "*"-p 22 -- spark-1@10.0.0.1 "* ]]
  [[ "$(stub_log_last ssh)" == *"base64 -d | sh"* ]]
}

@test "spark-configure: --help prints the header block and probes nothing" {
  # usage() prints its own file's header, so the CLI carries the text and the
  # checkout only has to resolve before the flag is read.
  local scratch
  scratch="$(make_scratch)"
  printf 'services: {}\n' >"${scratch}/docker-compose.yml"
  run --separate-stderr env REPO_ROOT="${scratch}" \
    bash "${REPO_ROOT}/scripts/spark-configure.sh" --help
  [ "${status}" -eq 0 ]
  assert_match "the header opens the help" '^# spark-configure\.sh' "${output}"
  assert_match "the usage names the entry point" 'bazelisk run //scripts:spark-configure' "${output}"
  assert_match "--apply is documented" '^#   bazelisk run //scripts:spark-configure -- --apply 192\.168\.64\.10' "${output}"
  assert_match "--restart is documented" '-- --apply --restart <host>' "${output}"
  [ "$(stub_log_count ssh)" -eq 0 ]
  [ "$(stub_log_count curl)" -eq 0 ]
}

@test "spark-configure: first_line quotes one remote line and an all-blank block does not abort" {
  # The `|| true` is the whole point: pipefail makes a grep that matched nothing
  # exit 1, and every caller is an assignment under `set -e`.
  set -o pipefail
  load_shell_function "${REPO_ROOT}/scripts/spark-configure.sh" first_line
  local block
  block="$(printf '\n\t\nprepare.sh: unsupported option --context\n\ntraceback follows\n')"
  run first_line "${block}"
  [ "${status}" -eq 0 ]
  [ "${output}" = "prepare.sh: unsupported option --context" ]

  run first_line "$(printf '\n \n\t\n')"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]

  run first_line ""
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

# The PARALLEL check used to sit inline as `case ... '' | NOTSET | [1-5])`, a second,
# code-level copy of the default the keys= line ships. A box whose recipe was legitimately
# retuned above that ceiling was reported as though it were still sitting at the default.
# parallel_drift_note asks recipe_parallel (scripts/lib/spark_recipe.sh) instead, so the
# recipe keeps the only copy of the figure and a retuned box reads as retuned.
@test "spark-configure: a recipe above the old [1-5] range is the box's own figure, not drift" {
  local recipe
  recipe="${BATS_TEST_TMPDIR}/recipe.sh"
  printf '%s\n' "keys=\"PARALLEL=8 CONTEXT=262144 PORT=8888 PROFILE=fast-plus SERVED_NAME=qwen4-35b-a3b-nvfp4 SERVE_DIR='\$HOME/qwen4/tensorfold/serve-fast-plus' UNIT=qwen4-tensorfold\"" >"${recipe}"
  source_libs
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/scripts/lib/spark_recipe.sh"
  load_shell_function "${REPO_ROOT}/scripts/spark-configure.sh" parallel_drift_note
  SPARK_RECIPE="${recipe}"
  REPO_ROOT_RESOLVED="${REPO_ROOT}"
  DEFAULT_PARALLEL=5

  # 8 is above the range the retired case admitted, and it is what the recipe states.
  run parallel_drift_note 8
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]

  # 4 is the escape hatch the note itself documents, so it stays quiet below the recipe.
  run parallel_drift_note 4
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]

  # Above the recipe's own figure the note is the text this CLI has always emitted.
  run parallel_drift_note 9
  [ "${status}" -eq 0 ]
  assert_eq "the verdict string is byte-identical" \
    "  note: PARALLEL=9 is above the recipe default the keys= line above states - the escape hatch for a box ALSO running other GPU work is a lower PARALLEL, and nothing above the recipe default is supported (see docs/litellm-routing.md)" \
    "${output}"
}

# The two states that must not speak: a box that states no PARALLEL at all runs start.sh's
# own default, and a recipe this run cannot reach answers DEFAULT_PARALLEL, which is what
# the run assumed rather than what the fleet agreed to.
@test "spark-configure: an unset live PARALLEL and an unreachable recipe each stay their own case" {
  source_libs
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/scripts/lib/spark_recipe.sh"
  load_shell_function "${REPO_ROOT}/scripts/spark-configure.sh" parallel_drift_note
  SPARK_RECIPE="${BATS_TEST_TMPDIR}/no-such-recipe.sh"
  REPO_ROOT_RESOLVED="${BATS_TEST_TMPDIR}"
  DEFAULT_PARALLEL=5

  run parallel_drift_note NOTSET
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]

  run parallel_drift_note ""
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]

  # No recipe reachable, so the only figure on offer is the fallback: it prices nothing.
  run parallel_drift_note 99
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

# last_resort_parallel <file> - the per-box figure a CLI answers with when no recipe is
# reachable: the one bare DEFAULT_PARALLEL=<n> assignment it carries. Read off the file
# rather than remembered here, so a retune lands in this suite in the same commit it
# lands in the CLI.
last_resort_parallel() {
  sed -n 's/^DEFAULT_PARALLEL=\([1-9][0-9]*\)$/\1/p' "${1}" | head -n 1
}

# recipe_parallel_from <dir> - the PARALLEL the recipe under <dir> states, through the
# production reader, with the fallback pinned to a figure no recipe line can carry so a
# recipe that parsed to nothing cannot read as agreement.
recipe_parallel_from() {
  local root="${1}" value
  SPARK_RECIPE="${root}/scripts/spark-configure.sh"
  REPO_ROOT_RESOLVED="${root}"
  DEFAULT_PARALLEL=0
  value="$(recipe_parallel)"
  printf '%s' "${value}"
}

# require_recipe_parallel <label> <file> <derived> - one last-resort copy against the
# figure the recipe really states. A copy that parsed to nothing fails rather than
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

@test "spark-configure: derive_default_parallel takes the recipe's figure and keeps the literal only for an unreadable recipe" {
  local recipe
  recipe="${BATS_TEST_TMPDIR}/recipe.sh"
  printf '%s\n' "keys=\"PARALLEL=8 CONTEXT=262144 PORT=8888 PROFILE=fast-plus SERVED_NAME=qwen4-35b-a3b-nvfp4 SERVE_DIR='\$HOME/qwen4/tensorfold/serve-fast-plus' UNIT=qwen4-tensorfold\"" >"${recipe}"
  source_libs
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/scripts/lib/spark_recipe.sh"
  load_shell_function "${REPO_ROOT}/scripts/spark-configure.sh" derive_default_parallel

  # A readable recipe owns the figure, so the remembered literal is not what carries.
  SPARK_RECIPE="${recipe}"
  REPO_ROOT_RESOLVED="${REPO_ROOT}"
  DEFAULT_PARALLEL=5
  derive_default_parallel
  assert_eq "the recipe's own figure wins" "8" "${DEFAULT_PARALLEL}"

  # Nothing to read: the literal survives and the probe's 0 does not leak into it.
  SPARK_RECIPE="${BATS_TEST_TMPDIR}/no-such-recipe.sh"
  DEFAULT_PARALLEL=5
  derive_default_parallel
  assert_eq "an unreadable recipe leaves the last resort alone" "5" "${DEFAULT_PARALLEL}"
}

@test "spark-configure: every last-resort per-box figure in the two spark CLIs is the recipe's own PARALLEL" {
  # The keys="PARALLEL=<n> ..." line this script writes with --apply is the one owner of
  # the per-box figure, and each CLI's DEFAULT_PARALLEL is a copy that answers only an
  # unreadable recipe. Nothing compared those copies, so a recipe bump that missed one
  # left that CLI pricing a wave against a ceiling no box was given. Each copy is read
  # off its own file here and weighed against the recipe through the production reader.
  # The fourth copy sits in scripts/subagent-check.sh and its own suite pins it.
  local cfg verify derived scratch moved
  cfg="${REPO_ROOT}/scripts/spark-configure.sh"
  verify="${REPO_ROOT}/scripts/spark-verify.sh"
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/scripts/lib/spark_recipe.sh"
  derived="$(recipe_parallel_from "${REPO_ROOT}")"
  if [[ ! ${derived} =~ ^[1-9][0-9]*$ ]]; then
    printf 'FAIL: no PARALLEL to read off the recipe in %s\n' "${cfg}" >&2
    return 1
  fi
  require_recipe_parallel "spark-configure.sh" "${cfg}" "${derived}" || return 1
  require_recipe_parallel "spark-verify.sh" "${verify}" "${derived}" || return 1

  # Teeth: a bump that moves the recipe and misses the copies has to read red, so the
  # green above cannot be a reader that matched nothing.
  scratch="$(make_scratch)"
  mkdir -p "${scratch}/scripts"
  cp "${cfg}" "${scratch}/scripts/spark-configure.sh"
  cp "${verify}" "${scratch}/scripts/spark-verify.sh"
  sed -i "s/^keys=\"PARALLEL=${derived} /keys=\"PARALLEL=$(( derived + 1 )) /" \
    "${scratch}/scripts/spark-configure.sh"
  moved="$(recipe_parallel_from "${scratch}")"
  if [ "${moved}" != "$(( derived + 1 ))" ]; then
    printf 'FAIL: the perturbed recipe still reads %s, so this proved nothing\n' "${moved}" >&2
    return 1
  fi
  if require_recipe_parallel "perturbed copy" "${scratch}/scripts/spark-verify.sh" "${moved}"; then
    printf 'FAIL: a copy a recipe bump left behind still read as agreement\n' >&2
    return 1
  fi
}

