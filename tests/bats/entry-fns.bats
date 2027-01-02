#!/usr/bin/env bats
#
# ## entry-fns.bats — unit coverage for helpers that still live in entry scripts.
#
# Each test evals the production function (tests/extract_fn.py) and asserts on
# its result. docker, curl, ssh, psql and timeout are stubs.
#
# Usage: bazelisk test //tests:bats_entry_fns_test   (from any cwd)
# Safety: stub only. No daemon and no network.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  export STUB_LOG="${BATS_TEST_TMPDIR}/stub-logs"
  mkdir -p "${STUB_LOG}"
  use_stubs docker timeout curl psql ssh
  export STUB_CURL_RC=0
  export STUB_CURL_OUT='ok'
  # coder-agents.sh sets this at the top of the script; pin_lane validates a
  # model_config_id against it, so every test that reaches a pin needs it.
  UUID_RE='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'
  LANES_PINNED=0
  LANES_UNPINNED=0
  # api_read / api_write / cleanup_token call stack_timeout from coder_api.sh.
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/scripts/lib/coder_api.sh"
}

load_fn() {
  load_shell_function "${REPO_ROOT}/$1" "$2"
}

# load_guard <function> - load one of push-template's measurement guards with the
# environment the script itself always has: the common.sh helpers it calls, and
# SELF_DIR pointing at this checkout's scripts/, which is where the awk parser it
# reads lives (the script sets SELF_DIR from its own BASH_SOURCE, so a function
# eval'd on its own has to be handed one).
load_guard() {
  load_fn scripts/lib/common.sh log
  load_fn scripts/lib/common.sh err
  load_fn scripts/lib/common.sh warn
  load_fn scripts/lib/common.sh die
  SELF_DIR="${REPO_ROOT}/scripts"
  load_fn scripts/push-template.sh "$1"
}

# run_strict <function> [args...] - call a loaded function with `set -u` active, the
# way the production script runs it. Every CLI here opens with `set -euo pipefail`,
# so a guard that reads a variable no one sets aborts the real push outright; without
# nounset here that same read would just expand to nothing and the test would pass.
run_strict() {
  set -u
  "$@"
}

@test "coder-agents: mask_secret follows the length bands" {
  load_fn scripts/coder-agents.sh mask_secret
  [ "$(mask_secret "abcdefghijklmnopqrst")" = "abcd...qrst" ]
  [ "$(mask_secret "1234567890")" = "12...90" ]
  [ "$(mask_secret "12345")" = "1...5" ]
  [ "$(mask_secret "1234")" = "..." ]
}

@test "coder-agents: api_read keeps the session token out of argv" {
  load_fn scripts/coder-agents.sh api_read
  session_token="secret-token-not-in-argv"
  API_TIMEOUT=5
  CODER_SERVICE=coder
  CONTAINER_API_URL="http://127.0.0.1:3000"
  export STUB_CURL_OUT='{"providers":[]}'
  run api_read "/api/v2/ai/providers"
  [ "${status}" -eq 0 ]
  [ "${output}" = '{"providers":[]}' ]
  if grep -q 'secret-token-not-in-argv' "${STUB_LOG}/docker.log"; then
    fail "session token leaked into the host docker argv"
  fi
  assert_match "env pass-through" '-e CODER_SESSION_TOKEN' "$(stub_log_last docker)"
}

@test "coder-agents: api_write posts the JSON body" {
  load_fn scripts/coder-agents.sh api_write
  session_token="secret-token-not-in-argv"
  API_TIMEOUT=5
  CODER_SERVICE=coder
  CONTAINER_API_URL="http://127.0.0.1:3000"
  export STUB_CURL_OUT='{"ok":true}'
  run api_write POST "/api/v2/ai/providers" '{"name":"litellm"}'
  [ "${status}" -eq 0 ]
  [ "${output}" = '{"ok":true}' ]
  assert_match "post path" '/api/v2/ai/providers' "$(stub_log_last curl)"
}

@test "coder-agents: model_config_id reads the uuid next to the model alias" {
  load_fn scripts/coder-agents.sh api_read
  load_fn scripts/coder-agents.sh model_config_chunk
  load_fn scripts/coder-agents.sh model_config_id
  session_token=t
  API_TIMEOUT=5
  CODER_SERVICE=coder
  CONTAINER_API_URL="http://127.0.0.1:3000"
  UUID_RE='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'
  export STUB_CURL_OUT='{"id":"d162f0a4-1111-4444-8888-121212121212","model":"agent"}'
  [ "$(model_config_id agent)" = "d162f0a4-1111-4444-8888-121212121212" ]
  export STUB_CURL_RC=22
  export STUB_CURL_OUT=""
  [ "$(model_config_id agent)" = "" ]
}

@test "coder-agents: create_model_config and pin_lane call the API" {
  load_fn scripts/lib/common.sh log
  load_fn scripts/lib/common.sh err
  load_fn scripts/lib/common.sh die
  load_fn scripts/lib/common.sh warn
  load_fn scripts/lib/common.sh note
  load_fn scripts/coder-agents.sh json_escape
  load_fn scripts/coder-agents.sh api_read
  load_fn scripts/coder-agents.sh api_write
  load_fn scripts/coder-agents.sh create_model_config
  load_fn scripts/coder-agents.sh alias_is_live
  load_fn scripts/coder-agents.sh stack_config_ids
  load_fn scripts/coder-agents.sh dead_config_ids
  load_fn scripts/coder-agents.sh pin_lane
  session_token=t
  API_TIMEOUT=5
  CODER_SERVICE=coder
  CONTAINER_API_URL="http://127.0.0.1:3000"
  provider_id="prov-1"
  ALIASES_PROBED=0
  agent_id=""
  agent_low_id=""
  agent_medium_id=""
  agent_xhigh_id=""
  chat_id=""
  export STUB_CURL_OUT='{"model_config_id":""}'
  run create_model_config agent 'Coder "Agents"' 262144 true
  [ "${status}" -eq 0 ]
  export STUB_CURL_LOG_BODY=1
  run pin_lane general agent "d162f0a4-1111-4444-8888-121212121212"
  [ "${status}" -eq 0 ]
  assert_match "pinned" 'lane general: pinned' "${output}"
  # The body, and not just which lane was written. The shipped bug put
  # "agent d162f0a4-…" in here: the log line still read "pinned", every lane
  # came back 400, and no argv in the stub log could tell the difference.
  grep -qF -- '{"model_config_id":"d162f0a4-1111-4444-8888-121212121212"}' \
    "${STUB_LOG}/curl-in.log"
  grep -qF -- 'model-override/general' "${STUB_LOG}/curl-in.log"
  run pin_lane general agent ""
  [ "${status}" -eq 0 ]
  assert_match "no target" 'left unpinned' "${output}"
}

@test "coder-agents: pin_lane re-pins a lane aimed at an alias the proxy calls dead" {
  load_fn scripts/lib/common.sh log
  load_fn scripts/lib/common.sh err
  load_fn scripts/lib/common.sh die
  load_fn scripts/lib/common.sh warn
  load_fn scripts/lib/common.sh note
  load_fn scripts/coder-agents.sh api_read
  load_fn scripts/coder-agents.sh api_write
  load_fn scripts/coder-agents.sh alias_is_live
  load_fn scripts/coder-agents.sh stack_config_ids
  load_fn scripts/coder-agents.sh dead_config_ids
  load_fn scripts/coder-agents.sh pin_lane
  session_token=t
  API_TIMEOUT=5
  CODER_SERVICE=coder
  CONTAINER_API_URL="http://127.0.0.1:3000"
  ALIASES_PROBED=1
  LIVE_ALIASES=$'agent\nagent-low'
  agent_id="11111111-1111-4111-8111-111111111111"
  agent_low_id=""
  agent_medium_id=""
  agent_xhigh_id=""
  chat_id="22222222-2222-4222-8222-222222222222"
  # The lane currently points at the Arc `chat` config, whose alias the proxy
  # holds unhealthy. Before the health gate this was "the admin's choice" and
  # was kept forever; compaction then had no model that could answer.
  export STUB_CURL_OUT="{\"model_config_id\":\"${chat_id}\"}"
  run pin_lane compaction "agent (tool-capable primary)" "${agent_id}"
  [ "${status}" -eq 0 ]
  assert_match "re-pin reason" 'reports unhealthy' "${output}"
  assert_match "re-pin lands" 'lane compaction: pinned to model config agent' "${output}"
  # The body travels on stdin (api_write --data-binary @-), so argv proves only
  # which lane was written.
  assert_match "PUT targets the lane" 'model-override/compaction' "$(stub_log_last curl)"
  [[ ${output} != *"leaving the admin's choice"* ]]
}

@test "coder-agents: pin_lane keeps an admin pin it did not write" {
  load_fn scripts/lib/common.sh log
  load_fn scripts/lib/common.sh err
  load_fn scripts/lib/common.sh die
  load_fn scripts/lib/common.sh warn
  load_fn scripts/lib/common.sh note
  load_fn scripts/coder-agents.sh api_read
  load_fn scripts/coder-agents.sh api_write
  load_fn scripts/coder-agents.sh alias_is_live
  load_fn scripts/coder-agents.sh stack_config_ids
  load_fn scripts/coder-agents.sh dead_config_ids
  load_fn scripts/coder-agents.sh pin_lane
  session_token=t
  API_TIMEOUT=5
  CODER_SERVICE=coder
  CONTAINER_API_URL="http://127.0.0.1:3000"
  ALIASES_PROBED=0
  agent_id="11111111-1111-4111-8111-111111111111"
  agent_low_id=""
  agent_medium_id=""
  agent_xhigh_id=""
  chat_id=""
  export STUB_CURL_OUT='{"model_config_id":"99999999-9999-4999-8999-999999999999"}'
  run pin_lane general "agent (tool-capable primary)" "${agent_id}"
  [ "${status}" -eq 0 ]
  assert_match "admin config" 'did not create' "${output}"
  [ "$(stub_log_count curl)" -eq 1 ]
}

@test "coder-agents: litellm_live_aliases drops only aliases with no healthy deployment" {
  load_fn scripts/coder-agents.sh litellm_live_aliases
  info='{"data":[{"model_name":"coder","litellm_params":{},"model_info":{"id":"aaa"}},{"model_name":"chat","litellm_params":{},"model_info":{"id":"bbb"}},{"model_name":"agent","litellm_params":{},"model_info":{"id":"agent-spark-1"}},{"model_name":"agent","litellm_params":{},"model_info":{"id":"agent-spark-2"}}]}'
  health='{"healthy_count":2,"healthy_endpoints":[{"model_id":"agent-spark-1"},{"model_id":"agent-spark-2"}],"unhealthy_count":2,"unhealthy_endpoints":[{"model_id":"aaa","error":"404"},{"model_id":"bbb","error":"404"}]}'
  run litellm_live_aliases "${info}" "${health}"
  [ "${status}" -eq 0 ]
  [ "${output}" = "agent" ]
  # An alias the health body says nothing about is not a dead one: a proxy that
  # has not probed yet must not blank the dropdown, so the gate fails open.
  run litellm_live_aliases "${info}" '{"healthy_count":0,"unhealthy_count":0}'
  [ "${status}" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  # One deployment healthy is enough: three Spark boxes, one dark, is a lane
  # that still serves.
  run litellm_live_aliases "${info}" '{"unhealthy_endpoints":[{"model_id":"agent-spark-2"}]}'
  [ "${status}" -eq 0 ]
  [[ ${output} == *agent* ]]
  # No usable /v1/model/info means no answer at all, and the caller falls back
  # to registering every alias.
  run litellm_live_aliases '' "${health}"
  [ "${status}" -eq 1 ]
}

@test "coder-agents: ensure_model_config refuses to register an alias the proxy calls dead" {
  load_fn scripts/lib/common.sh log
  load_fn scripts/lib/common.sh warn
  load_fn scripts/lib/common.sh err
  load_fn scripts/coder-agents.sh json_escape
  load_fn scripts/coder-agents.sh api_read
  load_fn scripts/coder-agents.sh api_write
  load_fn scripts/coder-agents.sh model_config_chunk
  load_fn scripts/coder-agents.sh model_config_id
  load_fn scripts/coder-agents.sh check_model_config_drift
  load_fn scripts/coder-agents.sh create_model_config
  load_fn scripts/coder-agents.sh alias_is_live
  load_fn scripts/coder-agents.sh ensure_model_config
  session_token=t
  API_TIMEOUT=5
  CODER_SERVICE=coder
  CONTAINER_API_URL="http://127.0.0.1:3000"
  UUID_RE='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'
  provider_id="prov-1"
  ALIASES_PROBED=1
  LIVE_ALIASES=$'agent\nagent-low'
  export STUB_CURL_OUT='{"configs":[{"id":"d162f0a4-1111-4444-8888-121212121212","model":"agent","enabled":true,"is_default":true,"context_limit":262144}]}'
  # Called directly with output redirected, never through run or $(): both make a
  # subshell, and MODEL_CONFIG_ID is the contract this function returns through.
  local ensure_out="${BATS_TEST_TMPDIR}/ensure.log"
  ensure_model_config chat 'Coder Agents Arc' 32768 false >"${ensure_out}"
  [ "${MODEL_CONFIG_ID}" = "" ]
  assert_match "skipped dead alias" 'model config chat: skipped' "$(cat "${ensure_out}")"
  [ "$(stub_log_count curl)" -eq 1 ]
  # The live alias still registers, and the row that is already there is left alone.
  ensure_model_config agent 'Coder Agents Spark' 262144 true >"${ensure_out}"
  [ "${MODEL_CONFIG_ID}" = "d162f0a4-1111-4444-8888-121212121212" ]
  assert_match "pre-existing row" 'already present' "$(cat "${ensure_out}")"
}

@test "coder-agents: check_model_config_drift names what the create check would have missed" {
  load_fn scripts/lib/common.sh log
  load_fn scripts/lib/common.sh warn
  load_fn scripts/coder-agents.sh api_read
  load_fn scripts/coder-agents.sh model_config_chunk
  load_fn scripts/coder-agents.sh check_model_config_drift
  session_token=t
  API_TIMEOUT=5
  CODER_SERVICE=coder
  CONTAINER_API_URL="http://127.0.0.1:3000"
  export STUB_CURL_OUT='{"configs":[{"id":"d162f0a4-1111-4444-8888-121212121212","model":"agent","enabled":false,"is_default":false,"context_limit":8192}]}'
  run check_model_config_drift agent 262144 true
  [ "${status}" -eq 0 ]
  assert_match "disabled" 'present but disabled' "${output}"
  assert_match "not default" 'not the deployment default' "${output}"
  assert_match "wrong window" 'context_limit is 8192' "${output}"
  # A row that matches raises nothing, so a healthy deployment stays quiet.
  export STUB_CURL_OUT='{"configs":[{"id":"d162f0a4-1111-4444-8888-121212121212","model":"agent","enabled":true,"is_default":true,"context_limit":262144}]}'
  run check_model_config_drift agent 262144 true
  [ "${status}" -eq 0 ]
  [ "${output}" = "" ]
}

@test "coder-agents: pick_live_config walks the preference list past a dead alias" {
  load_fn scripts/coder-agents.sh alias_is_live
  load_fn scripts/coder-agents.sh pick_live_config
  ALIASES_PROBED=1
  LIVE_ALIASES=$'agent'
  agent_id="11111111-1111-4111-8111-111111111111"
  agent_low_id=""
  agent_medium_id=""
  agent_xhigh_id=""
  chat_id="22222222-2222-4222-8222-222222222222"
  # compaction prefers chat, but chat is unhealthy, so agent wins and the caller
  # learns which alias it is labelling. The pair comes back as two globals now:
  # it used to be returned as one "alias uuid" string that the caller split
  # apart, and that split kept the alias glued to the front of the uuid, so all
  # four model-override PUTs sent "agent 11111111-…" as their model_config_id
  # and the server rejected every lane. Called directly, not under run, so the
  # globals survive into the assertions.
  pick_live_config "chat agent"
  [ "${PICK_ALIAS}" = "agent" ]
  [ "${PICK_ID}" = "${agent_id}" ]
  pick_live_config "agent chat"
  [ "${PICK_ALIAS}" = "agent" ]
  [ "${PICK_ID}" = "${agent_id}" ]
  LIVE_ALIASES=$'chat'
  pick_live_config "chat agent"
  [ "${PICK_ALIAS}" = "chat" ]
  [ "${PICK_ID}" = "${chat_id}" ]
  # Nothing in the list qualifies: both come back empty, so the caller stops
  # rather than pin to nothing.
  LIVE_ALIASES=$'agent-low'
  pick_live_config "chat agent"
  [ "${PICK_ALIAS}" = "" ]
  [ "${PICK_ID}" = "" ]
}

@test "coder-agents: the deployment default follows the health gate, not a fixed alias" {
  load_fn scripts/coder-agents.sh alias_is_live
  load_fn scripts/coder-agents.sh first_live_alias
  load_fn scripts/coder-agents.sh default_flag_for
  # Only the Arc lane answers: the default has to land on chat, or a chat opened
  # without an explicit model pick has nothing to resolve to.
  ALIASES_PROBED=1
  LIVE_ALIASES=$'chat'
  [ "$(first_live_alias "agent chat")" = "chat" ]
  [ "$(first_live_alias "agent agent-low")" = "" ]
  # A gate that could not answer rules nothing out, so the Spark alias wins.
  ALIASES_PROBED=0
  [ "$(first_live_alias "agent chat")" = "agent" ]
  # Only the chosen alias is created as the default, and a deployment that
  # already has one (DEFAULT_ALIAS empty) creates none of them as default.
  DEFAULT_ALIAS=chat
  [ "$(default_flag_for chat)" = "true" ]
  [ "$(default_flag_for agent)" = "false" ]
  DEFAULT_ALIAS=""
  [ "$(default_flag_for chat)" = "false" ]
  [ "$(default_flag_for agent)" = "false" ]
}

@test "coder-agents: litellm_get keeps the master key out of every argv" {  load_fn scripts/lib/common.sh log
  load_fn scripts/coder-agents.sh litellm_get
  API_TIMEOUT=5
  CODER_SERVICE=coder
  CODER_CONTAINER=stack-coder-1
  LITELLM_BASE_URL="http://litellm:4000"
  litellm_key="sk-health-probe-secret-0123456789"
  export STUB_CURL_OUT='{"data":[]}'
  run litellm_get "/v1/model/info"
  [ "${status}" -eq 0 ]
  assert_match "config from stdin" -- '--config' "$(stub_log_last curl)"
  assert_match "asks the health-backed list" '/v1/model/info' "$(stub_log_last curl)"
  if grep -q 'sk-health-probe-secret-0123456789' "${STUB_LOG}"/*.log; then
    fail "the master key reached a stub argv log"
  fi
}

@test "coder-agents: cleanup_token deletes the minted api_keys row" {
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/scripts/lib/coder_api.sh"
  load_fn scripts/coder-agents.sh cleanup_token
  TOKEN_NAME="stack-coder-agents"
  export DB_CONTAINER=stack-db-1 # psql_sql refuses to run without a resolved container
  cleanup_token
  assert_match "delete" 'stack-coder-agents' "$(stub_log_last psql)"
}

@test "push-template: known_templates lists names in TEMPLATES_DEFAULT order" {
  load_fn scripts/push-template.sh known_templates
  # A fixture, not the script's own list: this checks the joining, so the pair
  # here names the template directories the stack ships today (workspace first,
  # the devcontainer template second) and nothing more.
  TEMPLATES_DEFAULT=("workspace:templates/workspace" "devcontainer:templates/devcontainer")
  [ "$(known_templates)" = "workspace, devcontainer" ]
}

@test "push-template: preset_desc_guard rejects a description over 128 bytes" {
  load_guard preset_desc_guard
  dir="${BATS_TEST_TMPDIR}/tpl"
  mkdir -p "${dir}"
  long="$(printf 'x%.0s' {1..129})"
  # The over-long description sits on the SECOND block on purpose: a brace
  # counter that never comes back down holds the first block open forever, so it
  # reports only that one description and this case would pass green while an
  # over-long preset two blocks down still died at push time.
  printf 'resource "coder_workspace_preset" "quick" {\n  name = "quick"\n  description = "short"\n}\nresource "coder_workspace_preset" "big" {\n  name = "big"\n  description = "%s"\n}\n' "${long}" >"${dir}/main.tf"
  run preset_desc_guard "${dir}"
  [ "${status}" -eq 1 ]
  assert_match "limit" '128' "${output}"
  assert_match "names the second preset" 'big' "${output}"
  printf 'resource "coder_workspace_preset" "quick" {\n  name = "quick"\n  description = "short"\n}\nresource "coder_workspace_preset" "second" {\n  name = "second"\n  description = "also short"\n}\n' >"${dir}/main.tf"
  run preset_desc_guard "${dir}"
  [ "${status}" -eq 0 ]
}

@test "push-template: preset_desc_guard measures the preset's own description, not a nested one" {
  load_guard preset_desc_guard
  dir="${BATS_TEST_TMPDIR}/tpl"
  mkdir -p "${dir}"
  long="$(printf 'x%.0s' {1..129})"
  # A nested block that carries a description of its own used to win the slot, so
  # the guard measured that short string and passed a preset whose real
  # description was over the limit. The nested key is text inside the preset, and
  # the over-long value has to be the one the guard reads.
  printf 'resource "coder_workspace_preset" "big" {\n  name = "big"\n  parameters = {\n    name = "wrong"\n    description = "tiny"\n  }\n  description = "%s"\n}\n' "${long}" >"${dir}/main.tf"
  run preset_desc_guard "${dir}"
  [ "${status}" -eq 1 ]
  assert_match "limit" '128' "${output}"
  assert_match "names the preset" 'big' "${output}"
  # A nested block closed on its own line is the same case, and the preset's own
  # short description still has to pass the guard rather than trip it.
  printf 'resource "coder_workspace_preset" "small" {\n  parameters = { description = "also wrong" }\n  name = "small"\n  description = "short enough"\n}\n' >"${dir}/main.tf"
  run preset_desc_guard "${dir}"
  [ "${status}" -eq 0 ]
}

@test "push-template: preset_desc_guard notes an interpolated description instead of passing it" {
  load_guard preset_desc_guard
  dir="${BATS_TEST_TMPDIR}/tpl"
  mkdir -p "${dir}"
  # Coder caps the string Terraform evaluates, so the source between the quotes is
  # not a length this guard can trust. Silence here reads as "measured and fits",
  # which is the bug: the note has to say the description went unchecked.
  printf 'resource "coder_workspace_preset" "interp" {\n  name = "interp"\n  description = "Choose a preset: ${local.blurb}"\n}\n' >"${dir}/main.tf"
  run preset_desc_guard "${dir}"
  [ "${status}" -eq 0 ]
  assert_match "the note" 'not length-checked' "${output}"
  assert_match "names the preset" 'interp' "${output}"
  [ -n "${output}" ]
  # And it must not quiet the guard for the rest of the file: an over-long literal
  # description in a neighbouring block still has to die.
  long="$(printf 'x%.0s' {1..129})"
  printf 'resource "coder_workspace_preset" "interp" {\n  name = "interp"\n  description = "Choose a preset: ${local.blurb}"\n}\nresource "coder_workspace_preset" "big" {\n  name = "big"\n  description = "%s"\n}\n' "${long}" >"${dir}/main.tf"
  run preset_desc_guard "${dir}"
  [ "${status}" -eq 1 ]
  assert_match "limit" '128' "${output}"
}

@test "push-template: preset_desc_guard still measures a description holding a plain dollar sign" {
  load_guard preset_desc_guard
  dir="${BATS_TEST_TMPDIR}/tpl"
  mkdir -p "${dir}"
  # A $ that opens no ${...} is just text, so this stays length-checkable: a
  # dollar sign must not buy a description a free pass out of the guard.
  pad="$(printf 'x%.0s' {1..125})"
  printf 'resource "coder_workspace_preset" "price" {\n  name = "price"\n  description = "Pay $ %s now"\n}\n' "${pad}" >"${dir}/main.tf"
  run preset_desc_guard "${dir}"
  [ "${status}" -eq 1 ]
  assert_match "limit" '128' "${output}"
  printf 'resource "coder_workspace_preset" "price" {\n  name = "price"\n  description = "Pay $5 now"\n}\n' >"${dir}/main.tf"
  run preset_desc_guard "${dir}"
  [ "${status}" -eq 0 ]
  [[ "${output}" != *'not length-checked'* ]]
}

@test "push-template: github_auth_provider_id defaults to github and forwards a custom coder.env id" {
  load_fn scripts/lib/common.sh err
  load_fn scripts/lib/common.sh die
  load_fn scripts/push-template.sh github_auth_provider_id
  [ "$(github_auth_provider_id "${BATS_TEST_TMPDIR}/no-such.env")" = "github" ]
  : >"${BATS_TEST_TMPDIR}/empty.env"
  [ "$(github_auth_provider_id "${BATS_TEST_TMPDIR}/empty.env")" = "github" ]
  printf 'CODER_EXTERNAL_AUTH_0_ID=\n' >"${BATS_TEST_TMPDIR}/blank.env"
  [ "$(github_auth_provider_id "${BATS_TEST_TMPDIR}/blank.env")" = "github" ]
  printf 'CODER_EXTERNAL_AUTH_0_ID="primary-github"\n' >"${BATS_TEST_TMPDIR}/quoted.env"
  [ "$(github_auth_provider_id "${BATS_TEST_TMPDIR}/quoted.env")" = "primary-github" ]
  printf 'CODER_EXTERNAL_AUTH_0_ID=primary-github\n' >"${BATS_TEST_TMPDIR}/custom.env"
  [ "$(github_auth_provider_id "${BATS_TEST_TMPDIR}/custom.env")" = "primary-github" ]
  printf 'CODER_EXTERNAL_AUTH_0_ID=bad id\n' >"${BATS_TEST_TMPDIR}/bad.env"
  run github_auth_provider_id "${BATS_TEST_TMPDIR}/bad.env"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"not a Coder provider id"* ]]
  # Production always passes the path. A no-arg call is SC2120 (function
  # references $1 but none are ever passed) and fails //lints:shell on Linux.
  grep -Fq 'github_auth_id="$(github_auth_provider_id coder.env)"' "${REPO_ROOT}/scripts/push-template.sh"
}

@test "push-template: icon_data_url_guard rejects an SVG whose data URL exceeds 256 characters" {
  load_fn scripts/lib/common.sh err
  load_fn scripts/lib/common.sh die
  load_fn scripts/push-template.sh icon_data_url_guard
  svg="${BATS_TEST_TMPDIR}/vscode-alt.svg"
  # 172 bytes -> 4*ceil(172/3)+26 = 258, just over the column.
  printf 'x%.0s' {1..172} >"${svg}"
  run icon_data_url_guard "${svg}"
  [ "${status}" -eq 1 ]
  assert_match "varchar" '256' "${output}"
  printf '%s\n' '<svg/>' >"${svg}"
  run icon_data_url_guard "${svg}"
  [ "${status}" -eq 0 ]
  # A missing file is template_push_one's job, so this guard stays silent.
  run icon_data_url_guard "${BATS_TEST_TMPDIR}/no-such.svg"
  [ "${status}" -eq 0 ]
}

# size_payload <dir> <bytes> <name> - a payload of exactly <bytes> bytes. The guard
# only ever asks main.tf which files a body inlines and then weighs them, so a
# payload's contents never matter and its size is the only thing worth pinning.
size_payload() {
  head -c "${2}" /dev/zero | tr '\0' 'x' >"${1}/${3}"
}

# size_template <dir> <name> [key...] - the .tftpl a body renders from, one line per
# key so the template interpolates each one it stages. A keyed payload bills once per
# ${key} the body's own template interpolates, so an empty template bills its payloads
# nothing and the fixture has to write the references main.tf hands it.
size_template() {
  local dir="$1" name="$2" key
  shift 2
  : >"${dir}/${name}"
  for key in "$@"; do
    printf 'cat "${%s}"\n' "${key}" >>"${dir}/${name}"
  done
}

@test "push-template: startup_size_guard rejects a body that composes past the budget" {
  load_guard startup_size_guard
  local dir="${BATS_TEST_TMPDIR}/size-over"
  mkdir -p "${dir}"
  size_payload "${dir}" 200 big.sh
  size_template "${dir}" startup.sh.tftpl big
  printf '%s\n' \
    'resource "coder_agent" "main" {' \
    '  startup_script = templatefile("${path.module}/startup.sh.tftpl", {' \
    '    big = file("${path.module}/big.sh")' \
    '  })' \
    '}' >"${dir}/main.tf"

  # 200 bytes of payload over a 100-byte budget: the number that has to appear is the
  # composed total, because that is what the agent hands to a single execve.
  export STARTUP_SIZE_BOUND=100
  run startup_size_guard "${dir}"
  [ "${status}" -eq 1 ] || fail "an over-budget body was accepted: ${output}"
  assert_match "names the composed total" '2[0-9][0-9] bytes' "${output}"
  assert_match "names the body" 'startup\.sh\.tftpl' "${output}"
  assert_match "says what breaks" 'one argument' "${output}"

  export STARTUP_SIZE_BOUND=100000
  run startup_size_guard "${dir}"
  [ "${status}" -eq 0 ] || fail "a body inside the budget was refused: ${output}"
}

@test "push-template: startup_size_guard weighs each coder_script body on its own" {
  load_guard startup_size_guard
  local dir="${BATS_TEST_TMPDIR}/size-per-body"
  mkdir -p "${dir}"
  size_payload "${dir}" 80 a.sh
  size_payload "${dir}" 80 b.sh
  size_template "${dir}" one.sh.tftpl a
  size_template "${dir}" two.sh.tftpl b
  # Two bodies of 80 bytes each, plus the 11-byte template each renders from: 91 apiece.
  # A guard that summed them together would see 182 and refuse a template that boots
  # fine: every coder_script body is its own execve, so each gets its own ceiling and a
  # 100-byte budget must pass both.
  printf '%s\n' \
    'resource "coder_script" "one" {' \
    '  script = templatefile("${path.module}/one.sh.tftpl", {' \
    '    a = file("${path.module}/a.sh")' \
    '  })' \
    '}' \
    'resource "coder_script" "two" {' \
    '  script = templatefile("${path.module}/two.sh.tftpl", {' \
    '    b = file("${path.module}/b.sh")' \
    '  })' \
    '}' >"${dir}/main.tf"

  export STARTUP_SIZE_BOUND=100
  run startup_size_guard "${dir}"
  [ "${status}" -eq 0 ] || fail "two bodies under the budget were refused together: ${output}"

  # One body crosses on its own, and the failure names that body alone.
  size_payload "${dir}" 300 b.sh
  export STARTUP_SIZE_BOUND=100
  run startup_size_guard "${dir}"
  [ "${status}" -eq 1 ] || fail "an over-budget body was accepted: ${output}"
  assert_match "names the offending body" 'two\.sh\.tftpl' "${output}"
  assert_not_match "leaves the fitting body alone" 'one\.sh\.tftpl composes' "${output}"
}

@test "push-template: startup_size_guard charges a payload once per inlining" {
  load_guard startup_size_guard
  local dir="${BATS_TEST_TMPDIR}/size-twice"
  mkdir -p "${dir}"
  size_payload "${dir}" 60 shared.sh
  size_template "${dir}" startup.sh.tftpl first second
  printf '%s\n' \
    'resource "coder_agent" "main" {' \
    '  startup_script = templatefile("${path.module}/startup.sh.tftpl", {' \
    '    first = file("${path.module}/shared.sh")' \
    '    second = file("${path.module}/shared.sh")' \
    '  })' \
    '}' >"${dir}/main.tf"

  # 60 bytes inlined twice is 120 bytes of argument, and the 31 bytes of the template
  # the two keys interpolate sit in the same argument. A parser that deduped by name
  # would measure 60 and wave through a body the kernel refuses.
  export STARTUP_SIZE_BOUND=100
  run startup_size_guard "${dir}"
  [ "${status}" -eq 1 ] || fail "a payload inlined twice was counted once: ${output}"
  assert_match "counts both copies" '1[0-9][0-9] bytes' "${output}"
}

@test "push-template: startup_size_guard refuses a payload it cannot find" {
  load_guard startup_size_guard
  local dir="${BATS_TEST_TMPDIR}/size-missing"
  mkdir -p "${dir}"
  size_template "${dir}" startup.sh.tftpl gone
  printf '%s\n' \
    'resource "coder_agent" "main" {' \
    '  startup_script = templatefile("${path.module}/startup.sh.tftpl", {' \
    '    gone = file("${path.module}/absent-payload.sh")' \
    '  })' \
    '}' >"${dir}/main.tf"

  # Silence here would push a template whose plan fails on a missing file, which is the
  # same slow lesson the size bound exists to avoid.
  export STARTUP_SIZE_BOUND=100000
  run startup_size_guard "${dir}"
  [ "${status}" -eq 1 ] || fail "a missing payload went unreported: ${output}"
  assert_match "says where it looked" 'exists in neither' "${output}"
  assert_match "names the payload" 'absent-payload\.sh' "${output}"
}

@test "push-template: startup_size_guard notes a body it cannot measure and lets it through" {
  load_guard startup_size_guard
  local dir="${BATS_TEST_TMPDIR}/size-heredoc"
  mkdir -p "${dir}"
  printf '%s\n' \
    'resource "coder_script" "inline" {' \
    '  script = <<EOS' \
    'echo hello' \
    'EOS' \
    '}' \
    'resource "coder_script" "fromlocal" {' \
    '  script = local.some_script' \
    '}' >"${dir}/main.tf"

  # A heredoc body cannot be weighed from the assignment line, and guessing would be
  # worse than saying so: preset_desc_guard takes the same stance for the same reason.
  export STARTUP_SIZE_BOUND=10
  run startup_size_guard "${dir}"
  [ "${status}" -eq 0 ] || fail "an unmeasurable body was refused: ${output}"
  assert_match "notes the heredoc body" 'note:.*heredoc' "${output}"
  assert_match "notes the non-template body" 'note:.*not a templatefile' "${output}"
}

@test "push-template: startup_size_guard measures the twin's own copy of a payload" {
  load_guard startup_size_guard
  local dir="${BATS_TEST_TMPDIR}/size-twin-copy"
  mkdir -p "${dir}"
  # templates/common/tmux.conf is thousands of bytes; a 70-byte twin copy beside main.tf
  # plus the 19 bytes of the template that interpolates it is 89, so a 100-byte budget
  # only passes if the guard weighed that copy rather than the canonical one.
  [ "$(wc -c <"${REPO_ROOT}/templates/common/tmux.conf")" -gt 100 ] ||
    skip "templates/common/tmux.conf is no longer larger than the probe budget"
  size_payload "${dir}" 70 tmux.conf
  size_template "${dir}" startup.sh.tftpl tmux_conf
  printf '%s\n' \
    'resource "coder_agent" "main" {' \
    '  startup_script = templatefile("${path.module}/startup.sh.tftpl", {' \
    '    tmux_conf = chomp(file("${path.module}/tmux.conf"))' \
    '  })' \
    '}' >"${dir}/main.tf"

  export STARTUP_SIZE_BOUND=100
  run startup_size_guard "${dir}"
  [ "${status}" -eq 0 ] || fail "the canonical copy was weighed instead of the twin's: ${output}"
}

@test "push-template: startup_size_guard weighs a payload that only exists in templates/common" {
  load_guard startup_size_guard
  local dir="${BATS_TEST_TMPDIR}/size-common-copy"
  mkdir -p "${dir}"
  local bytes
  bytes="$(wc -c <"${REPO_ROOT}/templates/common/tmux.conf")"
  bytes="${bytes//[!0-9]/}"
  [ "${bytes}" -gt 100 ] ||
    skip "templates/common/tmux.conf is no longer larger than the probe budget"
  size_template "${dir}" startup.sh.tftpl tmux_conf
  printf '%s\n' \
    'resource "coder_agent" "main" {' \
    '  startup_script = templatefile("${path.module}/startup.sh.tftpl", {' \
    '    tmux_conf = chomp(file("${path.module}/tmux.conf"))' \
    '  })' \
    '}' >"${dir}/main.tf"
  # The composed total is the canonical payload plus the 19 bytes of the template that
  # interpolates it, and both travel in the one argument.
  local tmpl
  tmpl="$(wc -c <"${dir}/startup.sh.tftpl")"
  tmpl="${tmpl//[!0-9]/}"

  # The state that aborted a real `bazelisk run //scripts:push-template` before the
  # guard said a word: nounset on, REPO_ROOT nowhere in the environment (nothing in
  # scripts/ ever sets one - the checkout is the `root` the script resolved and cd'd
  # into), and a payload only the canonical tree has. The twin-copy test above covers
  # the other branch, and this suite injecting REPO_ROOT is what kept the gap green.
  root="${REPO_ROOT}"
  unset REPO_ROOT
  export STARTUP_SIZE_BOUND=100
  run run_strict startup_size_guard "${dir}"
  [ "${status}" -eq 1 ] ||
    fail "a body composed from templates/common/ went unweighed: ${output}"
  assert_match "reports the bytes it read from templates/common" \
    "$((bytes + tmpl)) bytes" "${output}"

  export STARTUP_SIZE_BOUND=1000000
  run --separate-stderr run_strict startup_size_guard "${dir}"
  # shellcheck disable=SC2154 # $stderr is set by `run --separate-stderr`
  [[ ${stderr} != *"unbound variable"* ]]
  [ "${status}" -eq 0 ] || fail "a body inside the budget was refused: ${output}"
}

@test "push-template: startup_size_guard reads templates/common beside the cwd with no resolved root" {
  load_guard startup_size_guard
  local work="${BATS_TEST_TMPDIR}/size-cwd-root"
  local from="${PWD}"
  mkdir -p "${work}/templates/common" "${work}/twin"
  # 181 bytes of payload plus the 19 bytes of the template that interpolates its key
  # compose to the 200 the assertion quotes: the guard reports a composed total.
  size_payload "${work}/templates/common" 181 tmux.conf
  size_template "${work}/twin" startup.sh.tftpl tmux_conf
  printf '%s\n' \
    'resource "coder_agent" "main" {' \
    '  startup_script = templatefile("${path.module}/startup.sh.tftpl", {' \
    '    tmux_conf = chomp(file("${path.module}/tmux.conf"))' \
    '  })' \
    '}' >"${work}/twin/main.tf"

  # A guard loaded on its own has no resolved root to lean on, so it measures against
  # the directory it was called from. Pinning the fallback keeps the whole-script path
  # (which always has `root`) from being the only case anyone ever proved.
  cd "${work}"
  unset root
  export STARTUP_SIZE_BOUND=100
  run run_strict startup_size_guard "${work}/twin"
  cd "${from}"
  [ "${status}" -eq 1 ] || fail "the cwd copy of templates/common went unweighed: ${output}"
  assert_match "weighed the payload under the cwd" '200 bytes' "${output}"
}

@test "push-template: startup_size_guard stops when its parser is missing" {
  load_guard startup_size_guard
  local dir="${BATS_TEST_TMPDIR}/size-no-parser"
  mkdir -p "${dir}"
  size_payload "${dir}" 10 a.sh
  size_template "${dir}" startup.sh.tftpl a
  printf '%s\n' \
    'resource "coder_agent" "main" {' \
    '  startup_script = templatefile("${path.module}/startup.sh.tftpl", {' \
    '    a = file("${path.module}/a.sh")' \
    '  })' \
    '}' >"${dir}/main.tf"

  # An awk the shell cannot open reads no records, and no records reads back as
  # "every body fits" - the silent pass this gate exists to make impossible. A guard
  # that cannot parse has to stop the push the way a missing payload does.
  SELF_DIR="${BATS_TEST_TMPDIR}/no-lib"
  mkdir -p "${SELF_DIR}"
  export STARTUP_SIZE_BOUND=10
  run run_strict startup_size_guard "${dir}"
  [ "${status}" -eq 1 ] || fail "a guard with no parser reported success: ${output}"
  assert_match "names the parser it could not open" 'startup_size\.awk' "${output}"
  assert_match "says what is missing" 'cannot measure anything' "${output}"
}

@test "push-template: startup_size_guard warns while a body is still inside the budget" {
  load_guard startup_size_guard
  local dir="${BATS_TEST_TMPDIR}/size-near-bound"
  mkdir -p "${dir}"
  size_payload "${dir}" 187 big.sh
  size_template "${dir}" startup.sh.tftpl big
  printf '%s\n' \
    'resource "coder_agent" "main" {' \
    '  startup_script = templatefile("${path.module}/startup.sh.tftpl", {' \
    '    big = file("${path.module}/big.sh")' \
    '  })' \
    '}' >"${dir}/main.tf"

  # The distance to the bound is the number that decides whether the next commit boots,
  # and a hard failure only ever reports the crossing. The 187-byte payload plus the
  # 13 bytes of the template that interpolates its key compose to 200, one comment away
  # from a workspace that cannot fork its startup script against a 210-byte budget.
  export STARTUP_SIZE_BOUND=210 STARTUP_SIZE_WARN=4096
  run run_strict startup_size_guard "${dir}"
  [ "${status}" -eq 0 ] || fail "a body inside the budget was refused: ${output}"
  assert_match "warns with the bytes left" \
    'warning:.*leaving 10 of the single-argument budget' "${output}"
  assert_match "names the way out" 'docs/coder-templates\.md' "${output}"

  # Comfortable room says nothing, and neither does a floor turned off.
  export STARTUP_SIZE_BOUND=100000
  run run_strict startup_size_guard "${dir}"
  [ "${status}" -eq 0 ]
  [[ "${output}" != *"warning:"* ]]

  export STARTUP_SIZE_BOUND=210 STARTUP_SIZE_WARN=0
  run run_strict startup_size_guard "${dir}"
  [ "${status}" -eq 0 ]
  [[ "${output}" != *"warning:"* ]]
}

@test "push-template: startup_size_guard refuses two bodies it cannot tell apart" {
  load_guard startup_size_guard
  local dir="${BATS_TEST_TMPDIR}/size-clash"
  mkdir -p "${dir}"
  size_template "${dir}" same.sh.tftpl a b
  size_payload "${dir}" 10 a.sh
  size_payload "${dir}" 10 b.sh
  printf '%s\n' \
    'resource "coder_script" "one" {' \
    '  script = templatefile("${path.module}/same.sh.tftpl", {' \
    '    a = file("${path.module}/a.sh")' \
    '  })' \
    '}' \
    'resource "coder_script" "two" {' \
    '  script = templatefile("${path.module}/same.sh.tftpl", {' \
    '    b = file("${path.module}/b.sh")' \
    '  })' \
    '}' >"${dir}/main.tf"

  # Both bodies key on the same basename, so the reader would hand the guard one sum
  # covering two separate execve arguments. A generous budget must not buy silence
  # here: the number it would report describes neither body.
  export STARTUP_SIZE_BOUND=100000
  run startup_size_guard "${dir}"
  unset STARTUP_SIZE_BOUND
  [ "${status}" -eq 1 ] || fail "two same-named bodies were summed as one: ${output}"
  assert_match "names the colliding template" 'same\.sh\.tftpl' "${output}"
  assert_match "says what to do" 'Rename one' "${output}"
}

@test "push-template: startup_size_guard stays silent without a main.tf" {
  load_guard startup_size_guard
  run startup_size_guard "${BATS_TEST_TMPDIR}/no-such-template-dir"
  [ "${status}" -eq 0 ]
}

@test "push-template: cleanup_token deletes the push token" {
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/scripts/lib/coder_api.sh"
  load_fn scripts/push-template.sh cleanup_token
  TOKEN_NAME="stack-template-push"
  export DB_CONTAINER=stack-db-1 # psql_sql refuses to run without a resolved container
  cleanup_token
  assert_match "delete" 'stack-template-push' "$(stub_log_last psql)"
}

@test "dashboard-password: read, hash, write, and cleanup round-trip a hostile value" {
  load_fn scripts/dashboard-password.sh read_env_value
  load_fn scripts/dashboard-password.sh hash_of
  load_fn scripts/dashboard-password.sh write_env_line
  load_fn scripts/dashboard-password.sh cleanup
  [ "$(hash_of abc)" = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" ]
  ENV_FILE="${BATS_TEST_TMPDIR}/.env"
  KEY="HOMEPAGE_AUTH_PASSWORD"
  printf '%s\n' 'OTHER=keep' "${KEY}=old" >"${ENV_FILE}"
  write_env_line 'p&a|s\s word'
  [ "$(read_env_value "${KEY}")" = 'p&a|s\s word' ]
  assert_match "untouched" '^OTHER=keep$' "$(cat "${ENV_FILE}")"
  TMP_FILE="${BATS_TEST_TMPDIR}/leftover"
  : >"${TMP_FILE}"
  cleanup
  [ ! -e "${TMP_FILE}" ]
}

@test "new-workspace: cleanup removes the temporary tree" {
  load_fn scripts/new-workspace.sh cleanup
  WORK="${BATS_TEST_TMPDIR}/tree"
  mkdir -p "${WORK}/repo"
  cleanup
  [ ! -d "${WORK}" ]
}

@test "spark-configure: want_value, live_value, and report_get" {
  load_fn scripts/spark-configure.sh want_value
  load_fn scripts/spark-configure.sh live_value
  load_fn scripts/spark-configure.sh report_get
  keys="PARALLEL=8 CONTEXT=262144"
  file="${BATS_TEST_TMPDIR}/host.env"
  printf '%s\n' 'PARALLEL=9' >"${file}"
  [ "$(want_value PARALLEL "${file}")" = "9" ]
  [ "$(want_value CONTEXT "${BATS_TEST_TMPDIR}/missing")" = "262144" ]
  SPARK_CFG_PORT=9999
  [ "$(want_value PORT "${BATS_TEST_TMPDIR}/missing")" = "9999" ]
  report="${BATS_TEST_TMPDIR}/report"
  printf '%s\n' 'inspect.PARALLEL=4' 'recipe.PARALLEL=6' 'inspect.CONTEXT=NOTSET' 'recipe.CONTEXT=8' >"${report}"
  [ "$(live_value PARALLEL "${report}")" = "4" ]
  [ "$(live_value CONTEXT "${report}")" = "8" ]
  [ "$(report_get inspect.PARALLEL "${report}" fallback)" = "4" ]
  [ "$(report_get missing "${report}" fallback)" = "fallback" ]
}

@test "spark-verify: fact_value reads the per-host facts file" {
  load_fn scripts/spark-verify.sh report_get
  load_fn scripts/spark-verify.sh fact_value
  work="${BATS_TEST_TMPDIR}/facts"
  mkdir -p "${work}"
  printf '%s\n' 'parallel=5' 'context=NOTSET' >"${work}/spark-1.facts"
  [ "$(fact_value spark-1 parallel)" = "5" ]
  [ "$(fact_value spark-1 context)" = "" ]
}

@test "spark-configure: ssh_run caps the ssh client" {
  load_fn scripts/spark-configure.sh ssh_run
  has_timeout=1
  ssh_port=2222
  timeout_s=30
  export STUB_SSH_OUT="remote-ok"
  run ssh_run "spark@10.0.0.5" "true" 9
  [ "${status}" -eq 0 ]
  [ "${output}" = "remote-ok" ]
  assert_match "port" '-p 2222' "$(stub_log_last ssh)"
}

@test "spark probes: say, fact, run_test, and probe_script" {
  # say/fact/run_test live in the extracted POSIX probe files; probe_script
  # stays on the entries and prints those files verbatim.
  load_fn scripts/lib/probes/spark-configure.sh say
  [ "$(say have_docker=present)" = "have_docker=present" ]
  load_fn scripts/lib/probes/spark-verify.sh say
  [ "$(say dri=present)" = "dri=present" ]
  load_fn scripts/lib/probes/spark-verify.sh fact
  # scripts/config.sh is the fallback, read only when the .env carries no value.
  RECIPE_DIR="${BATS_TEST_TMPDIR}/no-such-recipe"
  [ "$(fact PARALLEL)" = "NOTSET" ]
  RECIPE_DIR="${BATS_TEST_TMPDIR}/recipe-cfg"
  mkdir -p "${RECIPE_DIR}/scripts"
  printf '%s\n' 'PARALLEL=9' >"${RECIPE_DIR}/scripts/config.sh"
  [ "$(fact PARALLEL)" = "9" ]
  RECIPE_DIR="${BATS_TEST_TMPDIR}/recipe"
  mkdir -p "${RECIPE_DIR}"
  printf '%s\n' 'PARALLEL=3' >"${RECIPE_DIR}/.env"
  [ "$(fact PARALLEL)" = "3" ]
  load_fn scripts/lib/probes/spark-verify.sh run_test
  have_timeout=""
  printf '%s\n' 'echo all-good' >"${RECIPE_DIR}/ok.sh"
  chmod +x "${RECIPE_DIR}/ok.sh"
  [ "$(run_test demo bash ./ok.sh)" = "demo: ok — all-good" ]
  # The entries cat the probe file by repo-root-relative path, which is what the
  # repo-root cd at the top of each script guarantees in production.
  cd "${REPO_ROOT}"
  load_fn scripts/spark-configure.sh probe_script
  run probe_script
  assert_match "configure probe ends" 'report_end' "${output}"
  load_fn scripts/spark-verify.sh probe_script
  run probe_script
  assert_match "verify probe defines fact" '^fact()' "${output}"
}

@test "spark: probe_http caps curl and keeps an unanswered probe empty" {
  # scripts/lib/spark.sh is the only probe_http now; both entries pass cap+url.
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/scripts/lib/spark.sh"
  export STUB_CURL_OUT='{"ok":1}'
  [ "$(probe_http 5 "http://spark.example:8888/health")" = '{"ok":1}' ]
  assert_match "curl still sees its argv" 'curl -fsS -m 5 http://spark.example:8888/health' "$(stub_log_last curl)"
  [[ "$(stub_log_last timeout)" == timeout* ]]
  export STUB_CURL_RC=22
  export STUB_CURL_OUT=""
  [ "$(probe_http 5 "http://spark.example:8888/health")" = "" ]
}

# ── which checkout each CLI works in ─────────────────────────────────────────
# scripts/spark-verify.sh, scripts/spark-configure.sh and scripts/build-dev-image.sh
# read the checkout's .env, write sparks/ output, or use images/dev as a build
# context. Under `bazelisk run` all three used to act on the runfiles copy, where
# that state is missing or thrown away, so each has to resolve the checkout through
# resolve_checkout and stop rather than act on a tree it cannot prove.

orphan_copy() {
  # Print a directory holding one entry script plus scripts/lib/, with no compose
  # file: no candidate can call it a checkout, and nothing it does can reach the
  # real tree this suite runs from.
  local rel="$1" root="${BATS_TEST_TMPDIR?}/orphan"
  mkdir -p "${root}/scripts/lib"
  cp "${REPO_ROOT}/${rel}" "${root}/scripts/"
  cp "${REPO_ROOT}/scripts/lib/"*.sh "${root}/scripts/lib/"
  printf '%s' "${root}"
}

run_orphan() {
  # Run an orphaned script from a directory that holds no marker either, with
  # every inherited checkout name cleared. Bazel's cwd is itself a copy of the
  # repo, so the inherited names and PWD all have to go for the refusal to be
  # the thing under test.
  local rel="$1" root
  root="$(orphan_copy "${rel}")"
  run --separate-stderr env -C "$(mktemp -d "${BATS_TEST_TMPDIR?}/nowhere.XXXXXX")" \
    REPO_ROOT= BUILD_WORKSPACE_DIRECTORY= GITHUB_WORKSPACE= \
    bash "${root}/scripts/$(basename "${rel}")"
}

@test "spark-verify: an unprovable checkout stops before any probe" {
  run_orphan scripts/spark-verify.sh
  [ "${status}" -eq 5 ] || fail "an unprovable root exited ${status}: ${stderr}"
  assert_match "the refusal is printed" 'unresolvable repo root' "${stderr}"
  [ "$(stub_log_count ssh)" -eq 0 ] || fail "a probe left the box: $(stub_log ssh)"
  [ "$(stub_log_count curl)" -eq 0 ] || fail "a probe left the box: $(stub_log curl)"
}

@test "spark-configure: an unprovable checkout writes no sparks/ output" {
  run_orphan scripts/spark-configure.sh
  [ "${status}" -eq 5 ] || fail "an unprovable root exited ${status}: ${stderr}"
  assert_match "the refusal is printed" 'unresolvable repo root' "${stderr}"
  [ ! -e "${BATS_TEST_TMPDIR}/orphan/sparks" ] || fail "sparks/ was written outside a checkout"
  [ "$(stub_log_count ssh)" -eq 0 ] || fail "a probe left the box: $(stub_log ssh)"
}

@test "build-dev-image: an unprovable checkout stops before docker is asked" {
  run_orphan scripts/build-dev-image.sh
  [ "${status}" -eq 5 ] || fail "an unprovable root exited ${status}: ${stderr}"
  assert_match "the refusal is printed" 'unresolvable repo root' "${stderr}"
  [ "$(stub_log_count docker)" -eq 0 ] || fail "docker was called: $(stub_log docker)"
}
