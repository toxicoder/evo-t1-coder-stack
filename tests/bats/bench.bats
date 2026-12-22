#!/usr/bin/env bats
#
# ## bench.bats - hermetic coverage for scripts/bench.sh and scripts/lib/bench.sh.
#
# The CLI is the operator's read-only check on the two EVO-X2 llama.cpp bench boxes and
# the vLLM turbo box beside them. What is pinned here is the policy the operator reads:
# a box that answers nothing is a DOWN that fails `status` but only warns under `models`
# (a listing is not a check); `verify` fails when litellm/config.yaml no longer describes
# the box, and warns - without failing - when a bench box stops ignoring the requested
# model name, because that behaviour is what makes a GGUF swap config-free; a box that
# names no addressable host is refused rather than dialled; and there is no --json.
#
# Usage: bats tests/bats/bench.bats   (from any cwd)
# Safety: curl and timeout resolve through tests/bats/tool_stubs and the CLI runs inside
# a scratch checkout whose .env names loopback addresses, so no box on the operator LAN is
# ever dialled. The library compiles no box address in, so a checkout that names no host
# has nothing to dial at all.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
SCRIPT=""
LIB=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  SCRIPT="${REPO_ROOT}/scripts/bench.sh"
  LIB="${REPO_ROOT}/scripts/lib/bench.sh"
  [[ -f ${SCRIPT} ]] || skip "scripts/bench.sh is not in the tree"
  [[ -f ${LIB} ]] || skip "scripts/lib/bench.sh is not in the tree"
  use_stubs curl timeout
}

# ---------------------------------------------------------------------------
# Fixtures
# ---------------------------------------------------------------------------

# scratch_checkout - a directory resolve_checkout accepts as the checkout, holding the
# CLI, the lib it sources after its repo-root cd, a private .env, a canned
# litellm/config.yaml, and the bodies the curl stub answers with. REPO_ROOT has to be
# handed to the run explicitly (run_bench does it): under Bazel the cwd and
# BUILD_WORKSPACE_DIRECTORY both name the real checkout, and without that pin the CLI
# would read this checkout's own .env and config.
scratch_checkout() {
  local root
  root="$(make_scratch)"
  mkdir -p "${root}/scripts/lib" "${root}/litellm" "${root}/bodies"
  : >"${root}/docker-compose.yml"
  cp "${REPO_ROOT}/scripts/bench.sh" "${root}/scripts/bench.sh"
  cp "${REPO_ROOT}/scripts/lib/"*.sh "${root}/scripts/lib/"
  bench_env_file "${root}"
  bench_config "${root}"
  stub_bodies "${root}"
  printf '%s' "${root}"
}

# bench_env_file <root> [extra line...] - the .env every run reads. Every box is a
# loopback address, so even a probe that somehow escaped the curl stub could not reach
# the LAN the real boxes live on. Later lines win: common.sh's env_get keeps the last
# match, which is how a test overrides one key without restating the file.
bench_env_file() {
  local root="$1"
  shift
  {
    printf '%s\n' \
      'EVOX2_1_HOST=127.0.0.1' \
      'EVOX2_2_HOST=127.0.0.2' \
      'TURBO_HOST=127.0.0.3' \
      'EVOX2_PORT=18080' \
      'TURBO_PORT=18000' \
      'EVOX2_1_OPENAI_URL=http://127.0.0.1:18080/v1' \
      'EVOX2_2_OPENAI_URL=http://127.0.0.2:18080/v1' \
      'TURBO_OPENAI_URL=http://127.0.0.3:18000/v1' \
      'EVOX2_1_HEALTH_URL=http://127.0.0.1:18080/health' \
      'EVOX2_2_HEALTH_URL=http://127.0.0.2:18080/health' \
      'TURBO_HEALTH_URL=http://127.0.0.3:18000/health'
    if [ "$#" -gt 0 ]; then
      printf '%s\n' "$@"
    fi
  } >"${root}/.env"
}

# bench_config <root> - the deployment list, each box on its own *_OPENAI_URL key. Every
# row declares the window its own box reports: agent-turbo 262144 off the turbo vLLM box,
# the bench rows 131072 off the shared llama.cpp body. A row that drifts from its box
# certifies the mismatch instead of catching it, so nothing here drifts.
bench_config() {
  cat >"$1/litellm/config.yaml" <<'YAML'
model_list:
  - model_name: agent-turbo
    litellm_params:
      model: openai//models/Qwen4-35B-A3B-NVFP4
      api_base: os.environ/TURBO_OPENAI_URL
      api_key: os.environ/TURBO_API_KEY
      reasoning_effort: xhigh
    model_info:
      id: agent-turbo-1
      max_input_tokens: 262144
  - model_name: bench
    litellm_params:
      model: openai/evo-x2-bench
      api_base: os.environ/EVOX2_1_OPENAI_URL
      api_key: os.environ/EVOX2_1_API_KEY
    model_info:
      id: bench-llama-1
      max_input_tokens: 131072
  - model_name: bench
    litellm_params:
      model: openai/evo-x2-bench
      api_base: os.environ/EVOX2_2_OPENAI_URL
      api_key: os.environ/EVOX2_2_API_KEY
    model_info:
      id: bench-llama-2
      max_input_tokens: 131072
  - model_name: bench-1
    litellm_params:
      model: openai/evo-x2-bench
      api_base: os.environ/EVOX2_1_OPENAI_URL
      api_key: os.environ/EVOX2_1_API_KEY
    model_info:
      id: bench-1-llama-1
      max_input_tokens: 131072
  - model_name: bench-2
    litellm_params:
      model: openai/evo-x2-bench
      api_base: os.environ/EVOX2_2_OPENAI_URL
      api_key: os.environ/EVOX2_2_API_KEY
    model_info:
      id: bench-2-llama-1
      max_input_tokens: 131072
general_settings: {}
YAML
}

# The served id the canned bodies carry: the GGUF a bench box actually loaded, which is
# never the name a caller asked for.
BENCH_SERVED_ID="/models/Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf"

# stub_bodies <root> - the per-URL answers for the curl stub. /v1/models is the llama.cpp
# reply shape (one id, the loaded file, plus the serving window) and /props is the
# llama.cpp answer for the -c the server was launched with; /health answers with no body,
# which is why the probe reads its status code and not its text.
stub_bodies() {
  local root="$1"
  printf '{"object":"list","data":[{"id":"%s","object":"model","max_context_window":131072}]}' \
    "${BENCH_SERVED_ID}" >"${root}/bodies/models.json"
  printf '{"default_generation_settings":{"n_ctx":131072}}' >"${root}/bodies/props.json"
  printf '{"id":"chatcmpl-1"}' >"${root}/bodies/chat.json"
  printf '{}' >"${root}/bodies/health.json"
  printf '%s\t%s\n' \
    '/v1/chat/completions' "${root}/bodies/chat.json" \
    '/v1/models' "${root}/bodies/models.json" \
    '/v1/props' "${root}/bodies/props.json" \
    '/health' "${root}/bodies/health.json" >"${root}/bodies/map"
}

# stub_turbo_map <root> - the same map with the turbo host's two probes answered by a
# vLLM body. Both figures agree at 262144 now, the window the real turbo box reports, so
# what the shadow buys is the reply shape rather than a different number: this box names
# its window max_model_len and carries no /props window at all. The stub takes the first
# line whose substring appears in the argv, so prepending these two shadows
# 127.0.0.3:18000 and leaves the shared lines to answer the two bench boxes. The props
# line shadows the llama.cpp -c answer too, because n_ctx is read ahead of vLLM's
# max_model_len.
stub_turbo_map() {
  local root="$1"
  printf '{"object":"list","data":[{"id":"%s","object":"model","max_model_len":262144}]}' \
    "${BENCH_SERVED_ID}" >"${root}/bodies/turbo-models.json"
  printf '{}' >"${root}/bodies/turbo-props.json"
  {
    printf '%s\t%s\n' \
      'http://127.0.0.3:18000/v1/models' "${root}/bodies/turbo-models.json" \
      'http://127.0.0.3:18000/v1/props' "${root}/bodies/turbo-props.json"
    cat "${root}/bodies/map"
  } >"${root}/bodies/turbo-map"
  printf '%s' "${root}/bodies/turbo-map"
}

# run_bench <root> [verb...] - run the CLI the way an operator types it. Every key
# bench_env_value consults is pinned empty so the scratch .env decides and nothing the
# invoking shell happens to export can point a probe at a real box, and the stub's own
# knobs are pinned too so a stray STUB_CURL_* in the gate cannot invent a verdict. The
# canned bodies come from that root's map unless a test set STUB_CURL_OUT_MAP itself -
# including setting it empty, which is how a test asks for "the box answered nothing".
run_bench() {
  local root="$1"
  shift
  run --separate-stderr env \
    REPO_ROOT="${root}" \
    BENCH_ENV_FILE=.env \
    LITELLM_CONFIG=litellm/config.yaml \
    BENCH_PROBE_CAP=1 \
    BENCH_PROBE_MODEL=any-name-works \
    EVOX2_1_HOST= EVOX2_2_HOST= TURBO_HOST= \
    EVOX2_PORT= TURBO_PORT= \
    EVOX2_1_OPENAI_URL= EVOX2_2_OPENAI_URL= TURBO_OPENAI_URL= \
    EVOX2_1_HEALTH_URL= EVOX2_2_HEALTH_URL= TURBO_HEALTH_URL= \
    STUB_LOG="${STUB_LOG}" \
    STUB_CURL_OUT="${STUB_CURL_OUT:-}" \
    STUB_CURL_RC="${STUB_CURL_RC:-}" \
    STUB_CURL_STATUS="${STUB_CURL_STATUS:-}" \
    STUB_CURL_OUT_MAP="${STUB_CURL_OUT_MAP-${root}/bodies/map}" \
    bash "${root}/scripts/bench.sh" "$@"
}

# lib_call <root> <fn> [args...] - call one scripts/lib/bench.sh helper directly. The lib
# promises that sourcing it starts no probe and changes no shell option, so this is the
# shape that honest unit coverage takes; the host keys are cleared first because
# BENCH_PORT and BENCH_TURBO_PORT are read at source time, and the stub knobs are handed
# down explicitly because the helper runs in this shell while curl is a child of it. Name
# a root to answer its canned bodies; name none for a box that answers nothing.
lib_call() {
  local root="$1" fn="$2"
  shift 2
  (
    EVOX2_1_HOST= EVOX2_2_HOST= TURBO_HOST= EVOX2_PORT= TURBO_PORT=
    EVOX2_1_OPENAI_URL= EVOX2_2_OPENAI_URL= TURBO_OPENAI_URL=
    EVOX2_1_HEALTH_URL= EVOX2_2_HEALTH_URL= TURBO_HEALTH_URL=
    export STUB_LOG
    export STUB_CURL_OUT="${STUB_CURL_OUT:-}"
    export STUB_CURL_RC="${STUB_CURL_RC:-}"
    export STUB_CURL_STATUS="${STUB_CURL_STATUS:-}"
    export STUB_CURL_OUT_MAP="${STUB_CURL_OUT_MAP-${root:+${root}/bodies/map}}"
    # shellcheck source=/dev/null
    source "${LIB}"
    "${fn}" "$@"
  )
}

# ---------------------------------------------------------------------------
# The verbs dispatch, and the refusals
# ---------------------------------------------------------------------------

@test "bench: the documented verbs dispatch, and every box named by default is printed" {
  local root
  root="$(scratch_checkout)"
  STUB_CURL_STATUS=200
  run_bench "${root}" status
  [ "${status}" -eq 0 ]
  assert_match "box 1 gets its own section, named by its alias" '^== box 1 \(bench-1\) ==$' "${output}"
  assert_match "box 2 follows" '^== box 2 \(bench-2\) ==$' "${output}"
  assert_match "the turbo box is the third, behind agent-turbo" '^== box turbo \(agent-turbo\) ==$' "${output}"
  assert_match "every probe is announced before it is made" '^-> probing http://127\.0\.0\.3:18000/v1$' "${output}"
  assert_match "the closing summary counts the three" '^summary: 3 ok, 0 warnings, 0 failed$' "${output}"
}

@test "bench: a box argument narrows the run to exactly the boxes named" {
  local root
  root="$(scratch_checkout)"
  STUB_CURL_STATUS=200
  run_bench "${root}" status 1 turbo
  [ "${status}" -eq 0 ]
  assert_match "box 1 ran" '^== box 1 \(bench-1\) ==$' "${output}"
  assert_match "the turbo box ran" '^== box turbo \(agent-turbo\) ==$' "${output}"
  assert_not_match "the box nobody named was never probed" '^== box 2 ' "${output}"
  [[ "$(stub_log_last curl)" == *http://127.0.0.3:18000/health ]]
}

@test "bench: a bad verb, a bad box, and --json are refused before any probe leaves" {
  local root
  root="$(scratch_checkout)"
  run_bench "${root}" bogus
  [ "${status}" -eq 1 ]
  assert_match "the verb is named and the usage line is given" "unknown subcommand 'bogus'" "${stderr}"
  run_bench "${root}" status 3
  [ "${status}" -eq 1 ]
  assert_match "a box outside the three is refused by name" "unknown box '3'" "${stderr}"
  run_bench "${root}" --json
  [ "${status}" -eq 1 ]
  assert_match "--json is refused in words, not silently ignored" 'not offered' "${stderr}"
  [ "$(stub_log_count curl)" -eq 0 ]
}

@test "bench: --help prints the header and probes nothing" {
  local root last
  root="$(scratch_checkout)"
  run_bench "${root}" --help
  [ "${status}" -eq 0 ]
  assert_match "the three verbs are documented" 'bench -- verify' "${output}"
  assert_match "the box selection is documented" 'status 1 turbo' "${output}"
  assert_match "the title line opens the print" '^# ## bench.sh' "${output}"
  # The print is bounded by the header's last sentence, so pin that line and the
  # absence of the code below it: a sed whose end pattern never matches prints the
  # whole script, and the three not_match lines below are what notice.
  last="$(printf '%s\n' "${output}" | tail -n 1)"
  assert_match "the print stops at the header's last sentence" \
    'Nothing here writes to a box: every probe is a read against a server that is already running\.$' "${last}"
  assert_not_match "the shell options below the header stay out" '^set -euo pipefail$' "${output}"
  assert_not_match "the checkout resolution below the header stays out" '^SELF_DIR=' "${output}"
  assert_not_match "the dispatch case at the foot of the script stays out" '^esac$' "${output}"
  [ "$(stub_log_count curl)" -eq 0 ]
}

# ---------------------------------------------------------------------------
# status
# ---------------------------------------------------------------------------

@test "bench: status reports an up box with its served id, window, and alias" {
  local root
  root="$(scratch_checkout)"
  STUB_CURL_STATUS=200
  run_bench "${root}" status 1
  [ "${status}" -eq 0 ]
  assert_match "the ok line carries the id, the window and both status codes" \
    "^ok: box 1 UP -- alias bench-1, model ${BENCH_SERVED_ID}, ctx 131072, /v1/models 200, /health 200$" "${output}"
  assert_match "the summary calls it one ok" '^summary: 1 ok, 0 warnings, 0 failed$' "${output}"
  assert_not_match "no probe ever names the LAN the real boxes sit on" '192\.168\.86\.' "$(stub_log curl)"
  [[ "$(stub_log_last curl)" == "curl -sS -m 5 -o /dev/null -w %{http_code} http://127.0.0.1:18080/health" ]]
}

@test "bench: a box that answers nothing is a DOWN that fails the run" {
  local root
  root="$(scratch_checkout)"
  # No canned body and no canned status here: the curl stub's default answer is an empty
  # body with exit 22, which is what a box that is switched off looks like to a probe.
  # Boxes are routinely down while an operator swaps GGUFs, so this is the normal result
  # and it still has to fail the run: bench-1 with no live deployment leaves the shared
  # bench group one deployment short.
  STUB_CURL_OUT_MAP=
  run_bench "${root}" status 1
  [ "${status}" -eq 1 ]
  assert_match "the phase line still names where it looked" '^-> probing http://127\.0\.0\.1:18080/v1$' "${output}"
  assert_match "the verdict is DOWN, with the box's own next command" \
    'box 1 DOWN -- nothing answered at http://127\.0\.0\.1:18080/v1.*systemctl status llama-server' "${stderr}"
  assert_match "the recap repeats the failure under the summary" \
    '^  failed: box 1 DOWN -- nothing answered' "${output}"
  assert_match "the summary fails one box" '^summary: 0 ok, 0 warnings, 1 failed$' "${output}"
}

@test "bench: a box whose health answers but whose /v1/models does not is still UP" {
  local root
  root="$(scratch_checkout)"
  # /health is the endpoint that answers 200 with no body on both tiers, so a status code
  # alone has to count as life even when the model card is unreachable.
  printf '%s\t%s\n' '/' '{"detail":"Not Found"}' >"${root}/bodies/only-health.map"
  STUB_CURL_OUT_MAP="${root}/bodies/only-health.map"
  STUB_CURL_STATUS=200
  run_bench "${root}" status 1
  [ "${status}" -eq 0 ]
  assert_match "life on either endpoint is life" '^ok: box 1 UP -- alias bench-1, model no id answered' "${output}"
}

# ---------------------------------------------------------------------------
# models
# ---------------------------------------------------------------------------

@test "bench: models prints the served GGUF per bench box off the llama.cpp reply shape" {
  local root
  root="$(scratch_checkout)"
  STUB_CURL_STATUS=200
  run_bench "${root}" models
  [ "${status}" -eq 0 ]
  assert_match "box 1's id is the file it loaded" "^ok: box 1 serves ${BENCH_SERVED_ID}$" "${output}"
  assert_match "box 2 is listed too" "^ok: box 2 serves ${BENCH_SERVED_ID}$" "${output}"
  assert_not_match "the vLLM box is not this listing's business" 'box turbo' "${output}"
  assert_match "two listings, no warnings" '^summary: 2 ok, 0 warnings, 0 failed$' "${output}"
}

@test "bench: models of the turbo box alone warns that it lists the bench boxes only" {
  local root
  root="$(scratch_checkout)"
  STUB_CURL_STATUS=200
  run_bench "${root}" models turbo
  [ "${status}" -eq 0 ]
  assert_match "the warning points at the verb that does cover the vLLM box" \
    'models lists the two bench boxes only.*bench status turbo' "${output}"
  assert_match "and the run is a warning, not a failure" '^summary: 0 ok, 1 warnings, 0 failed$' "${output}"
}

@test "bench: models warns instead of failing on a box that answers no id" {
  local root
  root="$(scratch_checkout)"
  printf '%s' '{"object":"list","data":[]}' >"${root}/bodies/models.json"
  STUB_CURL_STATUS=200
  run_bench "${root}" models 1
  [ "${status}" -eq 0 ]
  assert_match "the empty card is reported as no id, with the curl to read it by hand" \
    'box 1 answered /v1/models with no id in the body -- read it yourself with: curl -s ' "${output}"
  assert_match "a listing warns, it does not fail" '^summary: 0 ok, 1 warnings, 0 failed$' "${output}"
}

@test "bench: models treats a down box as a warning where status calls it a failure" {
  local root
  root="$(scratch_checkout)"
  STUB_CURL_OUT_MAP=
  run_bench "${root}" models 1
  [ "${status}" -eq 0 ]
  assert_match "the down box is named as possibly mid-swap" \
    'box 1 answered nothing at http://127\.0\.0\.1:18080/v1 -- it is down, or a model swap is mid-restart' "${output}"
  assert_match "and the run still exits clean" '^summary: 0 ok, 1 warnings, 0 failed$' "${output}"
}

# ---------------------------------------------------------------------------
# verify
# ---------------------------------------------------------------------------

@test "bench: verify agrees with the config and asks each box the model-name question" {
  local root
  root="$(scratch_checkout)"
  STUB_CURL_STATUS=200
  # The turbo box is compared against its own row, so it answers off its own vLLM body.
  STUB_CURL_OUT_MAP="$(stub_turbo_map "${root}")"
  run_bench "${root}" verify
  [ "${status}" -eq 0 ]
  assert_match "the api_base is compared against the endpoint that answered" \
    'ok: box 1: bench-1 is wired to 127\.0\.0\.1:18080 through EVOX2_1_OPENAI_URL' "${output}"
  assert_match "the declared window matches the reported one" \
    'ok: box 1: bench-1 declares 131072 tokens and the box reports the same window' "${output}"
  assert_match "a bench box that ignores the name keeps a swap config-free" \
    "ok: box 1: answers 200 for model 'any-name-works', so a model swap stays config-free" "${output}"
  assert_match "the turbo box declares the window its own body reports" \
    'ok: box turbo: agent-turbo declares 262144 tokens and the box reports the same window' "${output}"
  assert_match "the turbo box is asked the opposite question" \
    'ok: box turbo: the served id answers 200, which is what a validating box must do' "${output}"
  # Each box is compared against its own single-deployment alias, so a box can only pass
  # on its own deployment's wiring. The shared bench group carries one entry per box as
  # well, and no box here is compared against it.
  assert_match "box 1 is compared against bench-1" '^== box 1 vs bench-1 ==$' "${output}"
  assert_match "box 2 is compared against bench-2" '^== box 2 vs bench-2 ==$' "${output}"
  assert_match "the turbo box against agent-turbo" '^== box turbo vs agent-turbo ==$' "${output}"
  assert_not_match "no box is compared against the shared bench group" '^== box .* vs bench ==$' "${output}"
  assert_match "nine verdicts, nothing to complain about" '^summary: 9 ok, 0 warnings, 0 failed$' "${output}"
  # The model-name question has to be a real chat completion, not a GET dressed up as one.
  [[ "$(stub_log curl)" == *"--data-binary @- http://127.0.0.1:18080/v1/chat/completions"* ]]
}

@test "bench: verify fails when the config wires the alias to a different box" {
  local root
  root="$(scratch_checkout)"
  STUB_CURL_STATUS=200
  # The copy-paste drift this check exists for: bench-1's deployment posts to box 2.
  cat >"${root}/litellm/config.yaml" <<'YAML'
model_list:
  - model_name: bench-1
    litellm_params:
      model: openai/evo-x2-bench
      api_base: os.environ/EVOX2_2_OPENAI_URL
      api_key: os.environ/EVOX2_2_API_KEY
    model_info:
      id: bench-1-llama-1
      max_input_tokens: 131072
YAML
  run_bench "${root}" verify 1
  [ "${status}" -eq 1 ]
  assert_match "the two endpoints are named against each other" \
    'box 1: bench-1 is wired to 127\.0\.0\.2:18080 through EVOX2_2_OPENAI_URL but this box answers at 127\.0\.0\.1:18080' \
    "${stderr}"
  assert_match "and the run fails" '^summary: 2 ok, 0 warnings, 1 failed$' "${output}"
}

@test "bench: verify fails when the declared window is not the window the box reports" {
  local root
  root="$(scratch_checkout)"
  STUB_CURL_STATUS=200
  # A prompt between the two figures routes to a box that truncates it rather than
  # refusing it, so a drifted max_input_tokens is a failure, not a note. The rewrite is
  # pinned to the bench-1 row, the one this run compares.
  sed -i '/id: bench-1-llama-1/{n;s/^\( *max_input_tokens:\) 131072$/\1 4096/}' "${root}/litellm/config.yaml"
  run_bench "${root}" verify 1
  [ "${status}" -eq 1 ]
  assert_match "both figures are printed, config first" \
    'box 1: bench-1 declares max_input_tokens 4096 and the box reports a window of 131072' "${stderr}"
  assert_match "the consequence is stated" 'comes back truncated rather than refused' "${stderr}"
}

@test "bench: verify fails when the declared turbo window is not the window vLLM reports" {
  local root
  root="$(scratch_checkout)"
  STUB_CURL_STATUS=200
  # The turbo box is vLLM: its /v1/models names the window max_model_len and its /props
  # is not the llama.cpp -c answer, so the window comes from that key alone.
  printf '{"object":"list","data":[{"id":"%s","object":"model","max_model_len":262144}]}' \
    "${BENCH_SERVED_ID}" >"${root}/bodies/models.json"
  printf '{}' >"${root}/bodies/props.json"
  # The drift this guard exists for: the box relaunched at the 262144 window while this
  # row still carries the 131072 it held before the move, so a prompt between the two
  # figures comes back truncated rather than refused. The rewrite is pinned to the
  # agent-turbo row, the one this run compares.
  sed -i '/id: agent-turbo-1/{n;s/^\( *max_input_tokens:\) 262144$/\1 131072/}' "${root}/litellm/config.yaml"
  run_bench "${root}" verify turbo
  [ "${status}" -eq 1 ]
  assert_match "both figures are printed, config first" \
    'box turbo: agent-turbo declares max_input_tokens 131072 and the box reports a window of 262144' "${stderr}"
  assert_match "the consequence is stated" 'comes back truncated rather than refused' "${stderr}"
  assert_match "the rest of the box still passes" '^summary: 2 ok, 0 warnings, 1 failed$' "${output}"
}

@test "bench: verify fails when the config declares no deployment for the alias at all" {
  local root
  root="$(scratch_checkout)"
  STUB_CURL_STATUS=200
  printf '%s\n' 'model_list:' '  - model_name: bench-2' '    litellm_params:' \
    '      api_base: os.environ/EVOX2_2_OPENAI_URL' >"${root}/litellm/config.yaml"
  run_bench "${root}" verify 1
  [ "${status}" -eq 1 ]
  assert_match "the missing group is named by the alias that needed it" \
    "box 1: litellm/config.yaml declares no model_name 'bench-1', so nothing routes to this box" "${stderr}"
  assert_match "nothing else was compared for that box" '^summary: 0 ok, 0 warnings, 1 failed$' "${output}"
}

@test "bench: verify fails an api_base that is missing or names a key no host can answer" {
  local root
  root="$(scratch_checkout)"
  STUB_CURL_STATUS=200
  printf '%s\n' 'model_list:' '  - model_name: bench-1' '    litellm_params:' \
    '      model: openai/evo-x2-bench' >"${root}/litellm/config.yaml"
  run_bench "${root}" verify 1
  [ "${status}" -eq 1 ]
  assert_match "no api_base means LiteLLM posts at its default host" \
    "the 'bench-1' deployment declares no api_base" "${stderr}"
  printf '%s\n' 'model_list:' '  - model_name: bench-1' '    litellm_params:' \
    '      api_base: os.environ/EVOX2_9_OPENAI_URL' >"${root}/litellm/config.yaml"
  run_bench "${root}" verify 1
  [ "${status}" -eq 1 ]
  assert_match "an unset key from a family with no host behind it is a real failure" \
    'nothing sets EVOX2_9_OPENAI_URL, while EVOX2_9 has no host family this CLI knows, so this box has no host configured and the deployment cannot be built' \
    "${stderr}"
}

@test "bench: verify composes an unset _OPENAI_URL from _HOST, and says the wiring went unchecked" {
  local root
  root="$(scratch_checkout)"
  # The shipped state, which the suite used to hide: .env.example leaves every
  # _OPENAI_URL commented out because docker-compose.yml composes it inside the litellm
  # container from <PREFIX>_HOST and the port (docker-compose.yml:430-432), so an unset
  # key has to read as the endpoint compose builds, not as an unbuilt deployment.
  # run_bench already clears the three keys from the environment; blanking them in the
  # file is what makes them unset rather than merely unexported here.
  bench_env_file "${root}" 'EVOX2_1_OPENAI_URL=' 'EVOX2_2_OPENAI_URL=' 'TURBO_OPENAI_URL='
  STUB_CURL_STATUS=200
  # The composed-URL note is the point of this test, so the turbo window has to agree
  # first: the fixture's agent-turbo row and the per-host vLLM body both say 262144.
  STUB_CURL_OUT_MAP="$(stub_turbo_map "${root}")"
  run_bench "${root}" verify
  [ "${status}" -eq 0 ]
  assert_match "the probe goes to the composed address" \
    '^-> probing http://127\.0\.0\.1:18080/v1$' "${output}"
  assert_match "the composed value is a note, not a certification" \
    'note: box 1: bench-1 sets no EVOX2_1_OPENAI_URL, so the endpoint was composed from this box'"'"'s own EVOX2_1_HOST and the port \(127\.0\.0\.1:18080\).*the wiring is unverified here, not checked' \
    "${output}"
  assert_match "and the turbo box says the same about its own family" \
    'note: box turbo: agent-turbo sets no TURBO_OPENAI_URL.*TURBO_HOST and the port \(127\.0\.0\.3:18000\).*not checked' \
    "${output}"
  assert_not_match "nothing is certified as wired here" 'is wired to ' "${output}"
  assert_not_match "no box is called unbuilt" 'the deployment cannot be built' "${output}"
  assert_match "all three boxes pass with the keys unset" '^summary: 6 ok, 0 warnings, 0 failed$' "${output}"
}

@test "bench: verify fails a box whose _OPENAI_URL and _HOST are both unset, as compose would" {
  local root
  root="$(scratch_checkout)"
  # compose carries no host default (docker-compose.yml:431 is
  # ${EVOX2_1_OPENAI_URL:-http://${EVOX2_1_HOST:-}:${EVOX2_PORT:-8080}/v1}), so with
  # neither key set the container gets http://:8080/v1. verify must refuse that rather
  # than vouch for an address nobody wrote down. The library compiles no address in, so
  # there is no snapshot to fall back to and no endpoint to probe in its place.
  bench_env_file "${root}" 'EVOX2_1_OPENAI_URL=' 'EVOX2_1_HOST='
  STUB_CURL_STATUS=200
  run_bench "${root}" verify 1
  [ "${status}" -eq 1 ]
  assert_match "both names are called unset, and the compose consequence is stated" \
    'box 1: bench-1 declares api_base os\.environ/EVOX2_1_OPENAI_URL, and nothing sets EVOX2_1_OPENAI_URL or EVOX2_1_HOST, so docker-compose\.yml would build the api_base with no host at all and the deployment cannot be built' \
    "${stderr}"
  assert_match "no endpoint is composed for it, so nothing is probed in a snapshot's place" \
    '^-> probing no url for this box$' "${output}"
  assert_not_match "and the wiring is never certified" 'is wired to ' "${stderr}"
  assert_match "the window check still ran, with nothing on the box to compare" \
    "^note: box 1: no window to compare \(config declares '131072', the box reports 'nothing'\)$" \
    "${output}"
  # Only the failure count is pinned, not the ok count: the run still asks a box it has no
  # address for, so any ok here is the stub answering a request that named no host.
  assert_match "the refusal is the only failure the run reports" \
    '^summary: [0-9]+ ok, [0-9]+ warnings, 1 failed$' "${output}"
}

@test "bench: verify compares a composed key against that key's own box, so a wrong-box key still shows" {
  local root
  root="$(scratch_checkout)"
  # The same copy-paste drift the set-key case pins, with the shipped .env: bench-1 names
  # box 2's key and neither key is set. Composing from the box under test would print
  # box 1's own address and hide the mistake, so the answer comes from EVOX2_2_HOST.
  cat >"${root}/litellm/config.yaml" <<'YAML'
model_list:
  - model_name: bench-1
    litellm_params:
      api_base: os.environ/EVOX2_2_OPENAI_URL
    model_info:
      id: bench-1-llama-1
      max_input_tokens: 131072
YAML
  bench_env_file "${root}" 'EVOX2_1_OPENAI_URL=' 'EVOX2_2_OPENAI_URL='
  STUB_CURL_STATUS=200
  run_bench "${root}" verify 1
  [ "${status}" -eq 1 ]
  assert_match "the composed address of the named family is what is compared" \
    'box 1: bench-1 is wired to 127\.0\.0\.2:18080 through EVOX2_2_HOST and the port \(EVOX2_2_OPENAI_URL unset\) but this box answers at 127\.0\.0\.1:18080' \
    "${stderr}"
}

@test "bench: verify says a host that IS set but is not an address, not that it is unset" {
  local root
  root="$(scratch_checkout)"
  # The second fatal shape, and it has to read differently from the first: the operator
  # did write a host, they pasted a URL into it. Saying "nothing sets EVOX2_1_HOST" here
  # sends them looking for a missing line instead of the wrong one.
  bench_env_file "${root}" 'EVOX2_1_OPENAI_URL=' 'EVOX2_1_HOST=http://127.0.0.1:18080/v1'
  STUB_CURL_STATUS=200
  run_bench "${root}" verify 1
  [ "${status}" -eq 1 ]
  assert_match "the value the operator set is quoted back and called a non-address" \
    'box 1: bench-1 declares api_base os\.environ/EVOX2_1_OPENAI_URL, and EVOX2_1_HOST IS set -- to '"'"'http://127\.0\.0\.1:18080/v1'"'"', which is not an address -- so the api_base docker-compose\.yml composes points nowhere and the deployment cannot be built' \
    "${stderr}"
  assert_not_match "nothing claims the host is unset" 'nothing sets EVOX2_1_HOST' "${stderr}"
  assert_match "the phase line says so instead of pretending to probe" \
    '^-> probing no url for this box$' "${output}"
}

@test "bench: verify notes a window it cannot compare rather than inventing one" {
  local root
  root="$(scratch_checkout)"
  STUB_CURL_STATUS=200
  printf '%s\n' 'model_list:' '  - model_name: bench-1' '    litellm_params:' \
    '      api_base: os.environ/EVOX2_1_OPENAI_URL' '    model_info:' \
    '      id: bench-1-llama-1' >"${root}/litellm/config.yaml"
  run_bench "${root}" verify 1
  [ "${status}" -eq 0 ]
  assert_match "an unreported figure stays unmeasured" \
    "box 1: no window to compare \\(config declares 'nothing', the box reports '131072'\\)" "${output}"
}

@test "bench: verify warns, without failing, when a bench box stops ignoring the model id" {
  local root
  root="$(scratch_checkout)"
  # 404 for every probe: the box still answers its model list, so it is up and still
  # serving, but a name it does not serve no longer answers 200. That is the day a GGUF
  # swap stops being zero-config, so it is a warning the operator reads, not a failed run.
  STUB_CURL_STATUS=404
  run_bench "${root}" verify 1
  [ "${status}" -eq 0 ]
  assert_match "the warning names the behaviour that changed" \
    "answered '404', not 200, for model 'any-name-works' -- this box no longer ignores the requested model name" \
    "${output}"
  assert_match "it says what breaks" '404s behind a config nobody edits' "${output}"
  assert_match "it hands over the two commands to run" \
    "systemctl status llama-server on the box, and the id it serves with 'bench models'" "${output}"
  assert_match "the run warns rather than fails" '^summary: 2 ok, 1 warnings, 0 failed$' "${output}"
  assert_not_match "the agreeing line is absent, so a reader cannot misread it" \
    'answers 200 for model' "${output}"
}

@test "bench: verify fails the turbo box when the served id does not answer 200" {
  local root
  root="$(scratch_checkout)"
  # The opposite rule on the vLLM box: it validates the id by design, so a served id that
  # cannot answer is every request to agent-turbo failing.
  STUB_CURL_STATUS=404
  # The 404 is the failure this test is about, so the window has to agree first or the
  # summary carries a second one: the fixture's row and the vLLM body both say 131072.
  STUB_CURL_OUT_MAP="$(stub_turbo_map "${root}")"
  run_bench "${root}" verify turbo
  [ "${status}" -eq 1 ]
  assert_match "the failure quotes what the box answered" \
    "did not answer 200 for a chat completion \\(it answered '404'\\)" "${stderr}"
  assert_match "and names the alias that is down for traffic" \
    'agent-turbo validates the id, so every request to it is failing' "${stderr}"
  assert_match "the summary fails it" '^summary: 2 ok, 0 warnings, 1 failed$' "${output}"
}

@test "bench: verify refuses to run with no config to compare against" {
  local root
  root="$(scratch_checkout)"
  STUB_CURL_STATUS=200
  rm -f "${root}/litellm/config.yaml"
  run_bench "${root}" verify
  [ "${status}" -eq 1 ]
  assert_match "the missing file is named with the key that points at it" \
    'no litellm/config\.yaml to compare against \(set LITELLM_CONFIG to the deployment list\)' "${stderr}"
  [ "$(stub_log_count curl)" -eq 0 ]
}

# ---------------------------------------------------------------------------
# A box with no address is refused, never dialled
# ---------------------------------------------------------------------------

@test "bench: an explicit _OPENAI_URL that is not http(s) is refused rather than dialled" {
  local root
  root="$(scratch_checkout)"
  bench_env_file "${root}" 'EVOX2_1_OPENAI_URL=ftp://127.0.0.1:18080/v1'
  STUB_CURL_STATUS=200
  run_bench "${root}" status 1
  [ "${status}" -eq 1 ]
  assert_match "the box is reported as having no address" \
    'box 1 has no address -- set EVOX2_1_HOST in .env' "${stderr}"
  assert_match "the phase line says so instead of pretending to probe" \
    '^-> probing no url for this box$' "${output}"
  [ "$(stub_log_count curl)" -eq 0 ]
}

@test "bench: a host that cannot be an address is refused rather than dialled" {
  local root
  root="$(scratch_checkout)"
  # A pasted URL where the host belongs is the usual way this happens; the character gate
  # in bench_endpoint_url is what keeps it from reaching curl as an endpoint. The explicit
  # URL is blanked so the composition path is the one under test.
  bench_env_file "${root}" 'EVOX2_1_OPENAI_URL=' 'EVOX2_1_HOST=http://127.0.0.1:18080/v1'
  STUB_CURL_STATUS=200
  run_bench "${root}" status 1
  [ "${status}" -eq 1 ]
  assert_match "the box is refused by name" 'box 1 has no address' "${stderr}"
  [ "$(stub_log_count curl)" -eq 0 ]
}

@test "bench: a checkout that names no host fails every box instead of dialling one" {
  local root
  root="$(scratch_checkout)"
  # No address is compiled into the library, so this is what a fresh checkout with an
  # empty .env looks like: all three boxes are unaddressed, the run still fails, and no
  # probe leaves. STUB_CURL_STATUS is set to 200 so a regression that dialled anything
  # would read as a healthy box rather than as nothing.
  : >"${root}/.env"
  STUB_CURL_STATUS=200
  run_bench "${root}" status
  [ "${status}" -eq 1 ]
  assert_match "no box is pretended to be probed" '^-> probing no url for this box$' "${output}"
  assert_match "box 1 is refused by name" 'box 1 has no address' "${stderr}"
  assert_match "box 2 is refused by name" 'box 2 has no address' "${stderr}"
  assert_match "and so is the turbo box" 'box turbo has no address' "${stderr}"
  assert_match "the run fails on all three rather than passing silently" \
    '^summary: 0 ok, 0 warnings, 3 failed$' "${output}"
  [ "$(stub_log_count curl)" -eq 0 ]
}

# ---------------------------------------------------------------------------
# The lib, helper by helper
# ---------------------------------------------------------------------------

@test "lib: every name the CLI dispatches is defined in the entry script" {
  local fn
  for fn in bench_usage bench_probe_box bench_cmd_status bench_cmd_models bench_cmd_verify; do
    load_shell_function "${SCRIPT}" "${fn}"
    [ "$(type -t "${fn}")" = function ] || fail "${fn} is not defined in scripts/bench.sh"
  done
}

@test "lib: bench_env_value reads the file, strips quotes, and lets the process win" {
  local root file
  root="$(scratch_checkout)"
  file="${root}/.env"
  printf '%s\n' 'EVOX2_1_API_KEY="local-bench"' "  " 'BENCH_BLANK=' >>"${file}"
  run lib_call "${root}" bench_env_value "${file}" EVOX2_PORT
  [ "${status}" -eq 0 ]
  [ "${output}" = "18080" ]
  run lib_call "${root}" bench_env_value "${file}" EVOX2_1_API_KEY
  [ "${output}" = "local-bench" ]
  run lib_call "${root}" bench_env_value "${file}" BENCH_BLANK
  [ "${output}" = "" ]
  run lib_call "${root}" bench_env_value "${file}" KEY_NOBODY_SETS
  [ "${status}" -eq 0 ]
  [ "${output}" = "" ]
  # compose's own precedence: an exported value outranks the file.
  run env EVOX2_1_HOST=127.9.9.9 bash -c '. "${1}"; bench_env_value "${2}" EVOX2_1_HOST' _ \
    "${LIB}" "${file}"
  [ "${output}" = "127.9.9.9" ]
}

@test "lib: bench_endpoint_url composes the URL compose hands the proxy" {
  local root file
  root="$(scratch_checkout)"
  file="${root}/.env"
  run lib_call "${root}" bench_endpoint_url "${file}" 1 openai
  [ "${status}" -eq 0 ]
  [ "${output}" = "http://127.0.0.1:18080/v1" ]
  run lib_call "${root}" bench_endpoint_url "${file}" turbo health
  [ "${status}" -eq 0 ]
  [ "${output}" = "http://127.0.0.3:18000/health" ]
  # With no URL and no host there is no address left to fall back to -- the library
  # compiles none in -- so the box is refused rather than composed into the hostless
  # http://:<port>/v1 a blank host would build. The port defaults still answer, but a
  # URL needs a host to hang them off.
  bench_env_file "${root}" 'EVOX2_1_OPENAI_URL=' 'EVOX2_2_OPENAI_URL=' 'TURBO_OPENAI_URL=' \
    'EVOX2_1_HEALTH_URL=' 'EVOX2_2_HEALTH_URL=' 'TURBO_HEALTH_URL=' \
    'EVOX2_1_HOST=' 'EVOX2_2_HOST=' 'TURBO_HOST=' 'EVOX2_PORT=' 'TURBO_PORT='
  run lib_call "${root}" bench_endpoint_url "${root}/.env" 1 openai
  [ "${status}" -eq 1 ]
  [ "${output}" = "" ]
  run lib_call "${root}" bench_endpoint_url "${root}/.env" turbo health
  [ "${status}" -eq 1 ]
  [ "${output}" = "" ]
  # A port that is not all digits is a typo, not a port: the box's own default answers.
  bench_env_file "${root}" 'EVOX2_2_HOST=127.0.0.2' 'EVOX2_2_OPENAI_URL=' 'EVOX2_PORT=18o8o'
  run lib_call "${root}" bench_endpoint_url "${root}/.env" 2 openai
  [ "${output}" = "http://127.0.0.2:8080/v1" ]
}

@test "lib: bench_endpoint_url refuses a box or a kind it does not know" {
  local root file
  root="$(scratch_checkout)"
  file="${root}/.env"
  run lib_call "${root}" bench_endpoint_url "${file}" 3 openai
  [ "${status}" -eq 1 ]
  [ "${output}" = "" ]
  run lib_call "${root}" bench_endpoint_url "${file}" 1 metrics
  [ "${status}" -eq 1 ]
  [ "${output}" = "" ]
  run lib_call "${root}" bench_endpoint_url "${file}" '' openai
  [ "${status}" -eq 1 ]
}

@test "lib: bench_openai_url and bench_health_url are the two endpoint kinds" {
  local root file
  root="$(scratch_checkout)"
  file="${root}/.env"
  run lib_call "${root}" bench_openai_url "${file}" 2
  [ "${status}" -eq 0 ]
  [ "${output}" = "http://127.0.0.2:18080/v1" ]
  run lib_call "${root}" bench_health_url "${file}" turbo
  [ "${status}" -eq 0 ]
  [ "${output}" = "http://127.0.0.3:18000/health" ]
  run lib_call "${root}" bench_openai_url "${file}" nosuchbox
  [ "${status}" -eq 1 ]
  run lib_call "${root}" bench_health_url "${file}" nosuchbox
  [ "${status}" -eq 1 ]
}

@test "lib: bench_box_alias maps a box to the alias an operator names" {
  run lib_call "" bench_box_alias 1
  [ "${status}" -eq 0 ]
  [ "${output}" = bench-1 ]
  run lib_call "" bench_box_alias 2
  [ "${output}" = bench-2 ]
  run lib_call "" bench_box_alias turbo
  [ "${output}" = agent-turbo ]
  run lib_call "" bench_box_alias 3
  [ "${status}" -eq 1 ]
  [ "${output}" = "" ]
}

@test "lib: bench_key_box maps a declared api_base key back to the box that owns it" {
  run lib_call "" bench_key_box EVOX2_1_OPENAI_URL
  [ "${status}" -eq 0 ]
  [ "${output}" = 1 ]
  run lib_call "" bench_key_box EVOX2_2_OPENAI_URL
  [ "${status}" -eq 0 ]
  [ "${output}" = 2 ]
  run lib_call "" bench_key_box TURBO_OPENAI_URL
  [ "${status}" -eq 0 ]
  [ "${output}" = turbo ]
  # Only the three keys verify can meet as an api_base have a family: anything else,
  # including a host key or nothing at all, is refused so no argument names a random
  # environment variable.
  run lib_call "" bench_key_box EVOX2_1_HOST
  [ "${status}" -eq 1 ]
  [ "${output}" = "" ]
  run lib_call "" bench_key_box EVOX2_9_OPENAI_URL
  [ "${status}" -eq 1 ]
  run lib_call "" bench_key_box ''
  [ "${status}" -eq 1 ]
}

@test "lib: bench_host_key names the env key that addresses a box, not its token" {
  # The token and the key differ, and the no-host message interpolates the key: box 1
  # reads EVOX2_1_HOST and the serving box reads TURBO_HOST, so a message built from the
  # token sends the operator to a key that is in no .env file.
  run lib_call "" bench_host_key 1
  [ "${status}" -eq 0 ]
  [ "${output}" = EVOX2_1_HOST ]
  run lib_call "" bench_host_key 2
  [ "${status}" -eq 0 ]
  [ "${output}" = EVOX2_2_HOST ]
  run lib_call "" bench_host_key turbo
  [ "${status}" -eq 0 ]
  [ "${output}" = TURBO_HOST ]
  run lib_call "" bench_host_key 3
  [ "${status}" -eq 1 ]
  [ "${output}" = "" ]
  run lib_call "" bench_host_key ''
  [ "${status}" -eq 1 ]
}

@test "lib: bench_probe_get takes one capped GET and an unanswered box is empty" {
  local root
  root="$(scratch_checkout)"
  run lib_call "${root}" bench_probe_get 1 "http://127.0.0.1:18080/v1/models"
  [ "${status}" -eq 0 ]
  assert_match "the canned body came back" "${BENCH_SERVED_ID}" "${output}"
  [[ "$(stub_log_last curl)" == "curl -fsS -m 5 http://127.0.0.1:18080/v1/models" ]]
  # Nothing answered is a result, not an error: the body is empty and the status is 0.
  run env STUB_CURL_OUT= STUB_CURL_STATUS= STUB_CURL_OUT_MAP= STUB_CURL_RC=22 \
    bash -c '. "${1}"; bench_probe_get 1 "${2}"' _ "${LIB}" "http://127.0.0.1:18080/v1/models"
  [ "${status}" -eq 0 ]
  [ "${output}" = "" ]
}

@test "lib: bench_probe_status prints a code, POSTs when a model is named, and drops junk" {
  local root url
  root="$(scratch_checkout)"
  url="http://127.0.0.1:18080/v1/models"
  run env STUB_CURL_STATUS=200 bash -c '. "${1}"; bench_probe_status 1 "${2}"' _ "${LIB}" "${url}"
  [ "${status}" -eq 0 ]
  [ "${output}" = 200 ]
  run env STUB_CURL_STATUS=404 bash -c '. "${1}"; bench_probe_status 1 "${2}" "${3}"' _ \
    "${LIB}" "http://127.0.0.1:18080/v1/chat/completions" "any-name-works"
  [ "${output}" = 404 ]
  # Naming a model makes it a POSTed chat completion, which is the only way a caller can
  # learn whether the box still answers for a name it does not serve.
  [[ "$(stub_log curl)" == *"-H content-type: application/json --data-binary @- http://127.0.0.1:18080/v1/chat/completions"* ]]
  # A write-out that is not three digits never reached an HTTP answer: it reads as
  # nothing, so a caller cannot mistake curl's own noise for a status code.
  run env STUB_CURL_STATUS='000curl' bash -c '. "${1}"; bench_probe_status 1 "${2}"' _ "${LIB}" "${url}"
  [ "${status}" -eq 0 ]
  [ "${output}" = "" ]
}

@test "lib: bench_model_id reads the id the box loaded out of the reply" {
  run lib_call "" bench_model_id '{"data":[{"id":"/models/Inkling-2-Mini-UD-Q4_K_XL.gguf"}]}'
  [ "${status}" -eq 0 ]
  [ "${output}" = "/models/Inkling-2-Mini-UD-Q4_K_XL.gguf" ]
  run lib_call "" bench_model_id '{"data":[]}'
  [ "${status}" -eq 0 ]
  [ "${output}" = "" ]
  run lib_call "" bench_model_id ''
  [ "${output}" = "" ]
}

@test "lib: bench_context_size takes the window from whichever key the tier uses" {
  run lib_call "" bench_context_size '{"max_context_window":131072}'
  [ "${status}" -eq 0 ]
  [ "${output}" = 131072 ]
  run lib_call "" bench_context_size '{"max_context_length":32768}'
  [ "${output}" = 32768 ]
  run lib_call "" bench_context_size '{"default_generation_settings":{"n_ctx":8192}}'
  [ "${output}" = 8192 ]
  run lib_call "" bench_context_size '{"context_length":4096}'
  [ "${output}" = 4096 ]
  # An empty answer is "not reported here", which is not the same as a window of zero.
  run lib_call "" bench_context_size '{"nothing":"of use"}'
  [ "${status}" -eq 0 ]
  [ "${output}" = "" ]
}

@test "lib: bench_context_size reads vLLM's max_model_len when the earlier keys are absent" {
  # The vLLM box names its window max_model_len in /v1/models and carries none of the
  # keys above it, so the search has to reach that key to have a window to compare.
  run lib_call "" bench_context_size '{"data":[{"id":"x","max_model_len":131072}]}'
  [ "${status}" -eq 0 ]
  [ "${output}" = 131072 ]
}

@test "lib: bench_deployment_block prints one group and stops at the next" {
  local root file
  root="$(scratch_checkout)"
  file="${root}/litellm/config.yaml"
  run lib_call "${root}" bench_deployment_block "${file}" bench-1
  [ "${status}" -eq 0 ]
  assert_match "the group's own lines are there" 'id: bench-1-llama-1' "${output}"
  assert_not_match "the next group is not dragged in" 'bench-2-llama-1' "${output}"
  # The shared bench group is written as two "- model_name: bench" entries and the block
  # stops at the next model_name line, so it holds the first deployment only -- which is
  # what the lib's docstring says it does. These two lines are what keep that honest.
  run lib_call "${root}" bench_deployment_block "${file}" bench
  assert_match "the group's first deployment" 'bench-llama-1' "${output}"
  assert_not_match "and the block stops at the next deployment line" 'bench-llama-2' "${output}"
  assert_not_match "bench matched whole, not as the prefix of bench-1" 'bench-1-llama-1' "${output}"
  run lib_call "${root}" bench_deployment_block "${file}" bench-nope
  [ "${status}" -eq 1 ]
  run lib_call "${root}" bench_deployment_block "${root}/no-such-file.yaml" bench-1
  [ "${status}" -eq 1 ]
  run lib_call "${root}" bench_deployment_block "${file}" ''
  [ "${status}" -eq 1 ]
  run lib_call "${root}" bench_deployment_block "${file}" 'bench-1; rm -rf'
  [ "${status}" -eq 1 ]
}

@test "lib: bench_declared_field reads one key out of one group, last answer in the block" {
  local root file
  root="$(scratch_checkout)"
  file="${root}/litellm/config.yaml"
  run lib_call "${root}" bench_declared_field "${file}" bench-1 api_base
  [ "${status}" -eq 0 ]
  [ "${output}" = "os.environ/EVOX2_1_OPENAI_URL" ]
  run lib_call "${root}" bench_declared_field "${file}" bench-1 max_input_tokens
  [ "${output}" = 131072 ]
  # Where one block does carry a key twice, the last answer is the one that reads back.
  printf '%s\n' 'model_list:' '  - model_name: bench-1' '    litellm_params:' \
    '      api_base: os.environ/EVOX2_1_OPENAI_URL' '      api_base: os.environ/TURBO_OPENAI_URL' \
    >"${root}/litellm/dup.yaml"
  run lib_call "${root}" bench_declared_field "${root}/litellm/dup.yaml" bench-1 api_base
  [ "${output}" = "os.environ/TURBO_OPENAI_URL" ]
  # The shared bench group is two deployments, and the block ends at the second entry's
  # model_name line, so this is that block's answer: a caller that means one box has to
  # name the single-deployment alias, which is what verify does.
  run lib_call "${root}" bench_declared_field "${file}" bench api_base
  [ "${output}" = "os.environ/EVOX2_1_OPENAI_URL" ]
  run lib_call "${root}" bench_declared_field "${file}" bench-1 no_such_key
  [ "${status}" -eq 0 ]
  [ "${output}" = "" ]
  run lib_call "${root}" bench_declared_field "${file}" bench-nope api_base
  [ "${status}" -eq 1 ]
  run lib_call "${root}" bench_declared_field "${file}" bench-1 'api base'
  [ "${status}" -eq 1 ]
}

# probe_and_report <env-file> <box> - bench_probe_box lives in the entry script and
# reports through globals, so this is how a test reads it: take its own bytes out of
# scripts/bench.sh, call it over the lib lib_call already sourced, print what it left.
probe_and_report() {
  local file="$1" box="$2"
  load_shell_function "${SCRIPT}" bench_probe_box
  bench_probe_box "${file}" "${box}"
  printf 'state=%s url=[%s] id=[%s] ctx=[%s]\n' \
    "${BENCH_BOX_STATE}" "${BENCH_BOX_URL}" "${BENCH_BOX_ID}" "${BENCH_BOX_CTX}"
}

@test "lib: bench_probe_box leaves no-host for a box it cannot address, and probes nothing" {
  local root
  root="$(scratch_checkout)"
  bench_env_file "${root}" 'TURBO_OPENAI_URL=ftp://not-http.example/v1'
  run lib_call "${root}" probe_and_report "${root}/.env" turbo
  [ "${status}" -eq 0 ]
  assert_match "the state is the third one, not up and not down" '^state=no-host ' "${output}"
  assert_match "and no endpoint was invented for it" 'url=\[\]' "${output}"
  [ "$(stub_log_count curl)" -eq 0 ]
}

@test "lib: bench_probe_box records an up box's id and window, and a dead one as down" {
  local root
  root="$(scratch_checkout)"
  STUB_CURL_STATUS=200
  run lib_call "${root}" probe_and_report "${root}/.env" 1
  [ "${status}" -eq 0 ]
  assert_match "up, with the id and the window read off the replies" \
    "^state=up url=\[http://127\.0\.0\.1:18080/v1\] id=\[${BENCH_SERVED_ID}\] ctx=\[131072\]$" "${output}"
  STUB_CURL_OUT_MAP=
  STUB_CURL_STATUS=
  run lib_call "${root}" probe_and_report "${root}/.env" 2
  [ "${status}" -eq 0 ]
  assert_match "a box that answered nothing is down, with empty answers, not zeros" \
    '^state=down url=\[http://127\.0\.0\.2:18080/v1\] id=\[\] ctx=\[\]$' "${output}"
}
