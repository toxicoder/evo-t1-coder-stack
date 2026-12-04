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
  printf '%s\n' 'keys="PARALLEL=8 CONTEXT=262144 KV_DTYPE=int8"' >"${recipe}"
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
    "  note: PARALLEL=9 is above the recipe default the keys= line above states - the escape hatch the recipe documents for a box ALSO running other GPU work is 4, and nothing above the recipe default is supported (see docs/v061.md)" \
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

