#!/usr/bin/env bats
#
# ## noca-check.bats - hermetic coverage for scripts/noca-check.sh.
#
# The contract pinned here: a missing `noca` binary is a not-measured state and
# exits 0, a gateway that is not running and a LiteLLM that does not answer are
# warnings, a missing route is the one failure that exits 1, --print-wiring
# prints the three pinned wiring commands verbatim with no noca on PATH, --json
# keeps stdout to one flat object, and a usage error is answered with 2 before
# the first probe.
#
# Hermetic by construction. setup() shadows `noca`, `timeout` and `curl` by
# prepending one private bin/ directory to PATH: the CLI reaches everything
# outside itself through capped_run on those three, and the coreutils it pipes
# through (grep, head, tr, wc) stay the host's. The `noca` stub replays canned
# verb output from files this suite writes, so no Go binary, no OpenShell
# gateway, no router on :8090 and no socket are involved.
#
# The whole suite skips while the CLI, its lib or a stub copy is absent: a suite
# for a script that does not exist yet has no right to fail the gate.
#
# Usage: bazelisk test //tests:bats_noca_check_test   (from any cwd)
# Safety: stubs and canned verb output only. No live service, no Docker, no
# network, and no credential value: the fixtures name LITELLM_MASTER_KEY by
# name and never carry a value.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
SCRIPT=""
COMMON_LIB=""
NOCA_LIB=""
BIN=""
SCRATCH=""

# setup - resolve the checkout, shadow noca/timeout/curl, and lay out this
# test's scratch tree (BATS removes BATS_TEST_TMPDIR after each test, so
# nothing here outlives the test).
# Globals:
#   REPO_ROOT, SCRIPT, COMMON_LIB, NOCA_LIB, BIN, SCRATCH, STUB_LOG, PATH, STUB_CURL_OUT
# Arguments:
#   None
# Outputs:
#   The private bin/ and the environment the noca and curl stubs read
# Returns:
#   0, or a skip when the CLI, a lib or a stub copy is not available
setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  SCRIPT="${REPO_ROOT}/scripts/noca-check.sh"
  COMMON_LIB="${REPO_ROOT}/scripts/lib/common.sh"
  NOCA_LIB="${REPO_ROOT}/scripts/lib/noca.sh"
  if [ ! -f "${SCRIPT}" ] || [ ! -f "${COMMON_LIB}" ] || [ ! -f "${NOCA_LIB}" ]; then
    skip "scripts/noca-check.sh or its libs are not in the tree"
  fi
  if [ ! -f "${STUB_BIN_DIR}/noca" ] || [ ! -f "${STUB_BIN_DIR}/timeout" ] || [ ! -f "${STUB_BIN_DIR}/curl" ]; then
    skip "the noca, timeout and curl stubs are not in the tree"
  fi

  SCRATCH="$(make_scratch)"
  export STUB_LOG="${SCRATCH}/stub-logs"
  mkdir -p "${STUB_LOG}"
  BIN="$(stub_bin noca timeout curl)"
  PATH="$(with_path "${BIN}")"
  export PATH
  # The liveliness probe is one unauthenticated GET, and the curl stub's default
  # answer is the "nothing answered" shape (empty body, exit 22), so every wired
  # fixture has to say so explicitly rather than inherit a down stack by accident.
  export STUB_CURL_OUT='llmservice is a go'
}

# wire_noca - point the noca stub at a fully wired install: both pinned routes
# present, the loopback provider listed, a running gateway, and a non-empty MCP
# and VM registry. A test that wants one broken surface sets that one variable
# after this call and keeps the rest honest.
# Globals:
#   SCRATCH
# Arguments:
#   None
# Outputs:
#   The canned verb bodies under SCRATCH, exported as STUB_NOCA_* for the stub
# Returns:
#   0
wire_noca() {
  printf '%s\n' 'alias          provider  model        timeout' \
    'noca/planning  litellm     agent        120' \
    'noca/general   litellm     agent-swarm   60' >"${SCRATCH}/routes"
  printf '%s\n' 'litellm  openai  credential: LITELLM_MASTER_KEY (set)' >"${SCRATCH}/providers"
  export STUB_NOCA_VERSION='noca 0.1.4'
  export STUB_NOCA_GATEWAY_STATUS='gateway: running (pid 4242)'
  export STUB_NOCA_ROUTER_STATUS='router: listening on 127.0.0.1:8090'
  export STUB_NOCA_ROUTER_ROUTE_LIST="${SCRATCH}/routes"
  export STUB_NOCA_ROUTER_PROVIDER_LIST="${SCRATCH}/providers"
  export STUB_NOCA_MCP_LIST='searxng'
  export STUB_NOCA_VM_LIST='byovm-01'
}

# without_noca - print a PATH holding no `noca`, or fail the caller out with a
# skip. Removing only this test's stub bin/ is not enough: the gate runs inside
# an image that may ship the real CLI, so every directory holding one goes.
# Globals:
#   PATH
# Arguments:
#   None
# Outputs:
#   The stripped PATH on stdout
# Returns:
#   0 with the PATH; the caller skips when nothing usable is left
without_noca() {
  local stripped
  stripped="$(path_without_exe noca)" || return 1
  printf '%s' "${stripped}"
}

@test "noca-check: --help answers with the usage block and probes nothing" {
  # shellcheck source=/dev/null
  source "${COMMON_LIB}"
  # shellcheck source=/dev/null
  load_shell_function "${SCRIPT}" usage

  run --separate-stderr bash "${SCRIPT}" --help
  [ "${status}" -eq 0 ]
  assert_match "usage names its own flags" 'usage: bazelisk run //scripts:noca-check -- \[--json\] \[--print-wiring\] \[--help\]' "${output}"
  assert_match "usage states the exit codes" '2 = usage error' "${output}"

  run usage
  [ "${status}" -eq 0 ]
  assert_match "the usage block carries the not-a-failure contract" 'A missing noca binary is not a failure' "${output}"
  assert_eq "nothing was probed" "0" "$(stub_log_count noca)"
}

@test "noca-check: a usage error is answered before anything is probed" {
  # A typo has to be answered with the flag list and answered before the first
  # probe, so it can never be read as a result. Run in a subshell because the
  # helper exits rather than returns.
  # shellcheck source=/dev/null
  source "${COMMON_LIB}"
  # shellcheck source=/dev/null
  load_shell_function "${SCRIPT}" usage
  # shellcheck source=/dev/null
  load_shell_function "${SCRIPT}" usage_error

  run --separate-stderr bash "${SCRIPT}" --bogus
  [ "${status}" -eq 2 ]
  assert_match "the unknown argument is named" "unknown argument '--bogus'" "${stderr}"
  assert_match "the usage block comes with it" 'usage: bazelisk run //scripts:noca-check' "${output}"
  assert_eq "no probe ran before the complaint" "0" "$(stub_log_count noca)"
  assert_eq "no liveliness probe ran either" "0" "$(stub_log_count curl)"

  run --separate-stderr usage_error "unknown argument '--bogus' (see --help)"
  [ "${status}" -eq 2 ]
  assert_match "the complaint is one line" "unknown argument" "${stderr}"
  assert_match "the flag list follows it" 'Options: --json' "${output}"
}

@test "noca-check: a missing noca is a note and exit 0, never a failure" {
  # Nothing could be measured, which is a "not yet" state. The same contract
  # search-check.sh keeps for a missing curl, and the reason the exit code is
  # reserved for "every probe answered, or nothing could be measured".
  local stripped
  stripped="$(without_noca)" || skip "cannot build a PATH without noca"

  run --separate-stderr env PATH="${stripped}" bash "${SCRIPT}"
  [ "${status}" -eq 0 ]
  assert_match "the reason is printed" 'noca is not on PATH, so nothing was measured' "${output}"
  assert_match "the fix is named" '--print-wiring' "${output}"
  assert_match "the summary is still printed" 'summary: 0 ok, 0 warnings, 0 failed' "${output}"
  assert_eq "nothing was probed" "0" "$(stub_log_count noca)"
}

@test "noca-check: noca_probe_install keeps the not-measured state on its own" {
  # The per-phase copy of the same branch, so the install section stays honest
  # when it is read alone: a note and a 0, not a failure.
  # shellcheck source=/dev/null
  source "${COMMON_LIB}"
  # shellcheck source=/dev/null
  source "${NOCA_LIB}"
  local stripped
  stripped="$(without_noca)" || skip "cannot build a PATH without noca"
  PATH="${stripped}"
  export PATH

  run noca_probe_install
  [ "${status}" -eq 0 ]
  assert_match "the section is named" '== install ==' "${output}"
  assert_match "the note is the whole answer" 'noca is not on PATH: nothing could be measured' "${output}"
}

@test "noca-check: a fully wired install answers every probe and exits 0" {
  wire_noca
  run --separate-stderr bash "${SCRIPT}"
  [ "${status}" -eq 0 ]
  assert_match "install read" 'ok: noca on PATH: noca 0.1.4' "${output}"
  assert_match "gateway read" 'ok: gateway status read' "${output}"
  assert_match "first pinned route wired" 'ok: route noca/planning is wired' "${output}"
  assert_match "second pinned route wired" 'ok: route noca/general is wired' "${output}"
  assert_match "litellm answers" 'ok: LiteLLM answers liveliness on 127.0.0.1:4000' "${output}"
  assert_match "mcp registry read" 'ok: MCP registry read' "${output}"
  assert_match "vm list read" 'ok: VM list read' "${output}"
  assert_match "every probe counted, nothing failed" 'summary: 8 ok, 0 warnings, 0 failed' "${output}"

  # Seven read-only noca verbs and one GET, each under the per-command cap: a
  # wedged verb cannot hold an operator's terminal past the sweep.
  assert_eq "seven noca verbs" "7" "$(stub_log_count noca)"
  assert_match "the cap is applied to the first verb" '^timeout 20 noca version' "$(stub_log timeout)"
  assert_eq "every probe is capped" "8" "$(stub_log_count timeout)"
  assert_match "the liveliness probe is one GET" 'liveliness' "$(stub_log curl)"
  assert_match "the provider list is a phase, and names the key by name only" 'LITELLM_MASTER_KEY \(set\)' "${output}"
}

@test "noca-check: a gateway that is not running is a warning, not a failure" {
  wire_noca
  export STUB_NOCA_GATEWAY_STATUS='gateway: not running'
  run --separate-stderr bash "${SCRIPT}"
  [ "${status}" -eq 0 ]
  assert_match "the lifecycle reading is the warning" 'warning: the gateway reports it is not running' "${output}"
  assert_match "the router verdict is unaffected" 'ok: route noca/planning is wired' "${output}"
  assert_match "counted as a warning" 'summary: 7 ok, 1 warnings, 0 failed' "${output}"

  # The other two warning shapes, both of which the router can be healthy
  # beside: the verb that errors, and the stack that has not answered yet.
  wire_noca
  export STUB_NOCA_GATEWAY_STATUS_RC=7
  run --separate-stderr bash "${SCRIPT}"
  [ "${status}" -eq 0 ]
  assert_match "an errored verb is still a warning" 'warning: noca gateway status exited 7' "${output}"

  wire_noca
  unset STUB_CURL_OUT
  export STUB_CURL_RC=7
  run --separate-stderr bash "${SCRIPT}"
  [ "${status}" -eq 0 ]
  assert_match "a silent stack is a warning" 'warning: LiteLLM does not answer' "${output}"
}

@test "noca-check: a missing route is the failure that exits 1" {
  wire_noca
  printf '%s\n' 'alias          provider  model  timeout' \
    'noca/planning  litellm     agent    120' >"${SCRATCH}/one-route"
  export STUB_NOCA_ROUTER_ROUTE_LIST="${SCRATCH}/one-route"

  run --separate-stderr bash "${SCRIPT}"
  [ "${status}" -eq 1 ]
  assert_match "the wired route still counts" 'ok: route noca/planning is wired' "${output}"
  assert_match "the missing one is named with its fix" 'route noca/general is missing: wire it with --print-wiring' "${stderr}"
  assert_match "it is listed in the summary" 'failed: route noca/general is missing' "${output}"
  assert_match "and the wiring command is printed with it" 'next: bazelisk run //scripts:noca-check -- --print-wiring' "${output}"
}

@test "noca-check: a router or registry verb that errors is a failure" {
  # Every verb the sweep reads has one failure shape: the verb itself refusing.
  # Each is a fail_item, so the run reports which surface broke and exits 1.
  wire_noca
  export STUB_NOCA_ROUTER_STATUS_RC=3
  run --separate-stderr bash "${SCRIPT}"
  [ "${status}" -eq 1 ]
  assert_match "router status failure named" 'noca router status exited 3' "${stderr}"

  wire_noca
  export STUB_NOCA_ROUTER_PROVIDER_LIST_RC=4
  run --separate-stderr bash "${SCRIPT}"
  [ "${status}" -eq 1 ]
  assert_match "provider list failure named" 'noca router provider list exited 4' "${stderr}"

  wire_noca
  export STUB_NOCA_MCP_LIST_RC=5
  run --separate-stderr bash "${SCRIPT}"
  [ "${status}" -eq 1 ]
  assert_match "mcp list failure named" 'noca mcp list exited 5' "${stderr}"

  wire_noca
  export STUB_NOCA_VM_LIST_RC=6
  run --separate-stderr bash "${SCRIPT}"
  [ "${status}" -eq 1 ]
  assert_match "vm list failure named" 'noca vm list exited 6' "${stderr}"
}

@test "noca-check: an empty MCP and VM registry is a note, not a failure" {
  # An unwired sandbox has no MCP servers yet and a fresh install registers no
  # targets: both are states a legitimate install holds, so neither is a fault.
  wire_noca
  export STUB_NOCA_MCP_LIST=''
  export STUB_NOCA_VM_LIST=''
  run --separate-stderr bash "${SCRIPT}"
  [ "${status}" -eq 0 ]
  assert_match "the empty registry is noted" 'the MCP registry is empty' "${output}"
  assert_match "the absent targets are noted" 'no targets are registered' "${output}"
  assert_match "nothing failed" 'summary: 6 ok, 0 warnings, 0 failed' "${output}"
}

@test "noca-check: each probe returns 0 on its own, even when it fails something" {
  # The probes record failures through fail_item rather than returning them, so
  # a caller can run one phase alone and still read the whole sweep: the exit
  # code belongs to the CLI, never to a single phase.
  # shellcheck source=/dev/null
  source "${COMMON_LIB}"
  # shellcheck source=/dev/null
  source "${NOCA_LIB}"

  export STUB_NOCA_GATEWAY_STATUS='gateway: not running'
  run noca_probe_gateway
  [ "${status}" -eq 0 ]
  assert_match "the lifecycle reading is printed" 'the gateway reports it is not running' "${output}"

  export STUB_NOCA_ROUTER_ROUTE_LIST=''
  run noca_probe_router
  [ "${status}" -eq 0 ]
  assert_match "a missing route is recorded, not returned" 'route noca/planning is missing' "${output}"

  run noca_probe_litellm
  [ "${status}" -eq 0 ]
  assert_match "the liveliness verdict is printed" 'LiteLLM answers liveliness' "${output}"

  export STUB_NOCA_MCP_LIST=''
  run noca_probe_mcp
  [ "${status}" -eq 0 ]
  assert_match "an empty registry is noted" 'the MCP registry is empty' "${output}"

  export STUB_NOCA_VM_LIST=''
  run noca_probe_vm
  [ "${status}" -eq 0 ]
  assert_match "absent targets are noted" 'no targets are registered' "${output}"
}

@test "noca-check: --print-wiring prints the three pinned commands and needs no noca" {
  # The wiring is printed, never run, and the whole point of the flag is that
  # it works on the machine that does not have noca yet. Three lines, verbatim,
  # from the integration contract.
  local stripped
  stripped="$(without_noca)" || skip "cannot build a PATH without noca"

  run --separate-stderr env PATH="${stripped}" bash "${SCRIPT}" --print-wiring
  [ "${status}" -eq 0 ]
  assert_eq "the three pinned commands, byte for byte" "$(printf '%s\n' \
    'noca router provider create --name litellm --type openai --base-url http://127.0.0.1:4000/v1 --api-key-env LITELLM_MASTER_KEY' \
    'noca router route add --alias noca/planning --provider litellm --model agent --timeout 120' \
    'noca router route add --alias noca/general --provider litellm --model agent-swarm --timeout 60')" "${output}"
  assert_eq "nothing was probed" "0" "$(stub_log_count noca)"
  assert_eq "no liveliness probe ran either" "0" "$(stub_log_count curl)"

  # The credential contract in the same three lines: the key is named by NAME
  # only, so a terminal scrollback and a log carry no secret.
  # shellcheck source=/dev/null
  source "${NOCA_LIB}"
  run noca_print_wiring
  [ "${status}" -eq 0 ]
  assert_match "the key is named, not valued" '--api-key-env LITELLM_MASTER_KEY' "${output}"
  assert_not_match "no key material is printed" '--api-key ' "${output}"
  assert_eq "one command per line" "3" "$(printf '%s\n' "${output}" | wc -l | tr -d '[:space:]')"
}

@test "noca-check: --json keeps stdout to one flat object" {
  # `2>/dev/null` silences the commentary and `| jq` still parses: the phases go
  # to stderr and stdout holds the three summary counts and nothing else.
  wire_noca
  run --separate-stderr bash "${SCRIPT}" --json
  [ "${status}" -eq 0 ]
  assert_match "one flat object on stdout" '^\{"ok":[0-9]+,"warnings":[0-9]+,"failed":[0-9]+\}$' "${output}"
  assert_not_match "phase prose stays off stdout" '^== ' "${output}"
  assert_match "the phases went to stderr instead" 'ok: route noca/general is wired' "${stderr}"
  # The final "noca-check" banner is a human-mode line and is not printed under
  # --json, so the wired sweep counts seven ok here where the human run counts eight.
  assert_match "so did the summary" 'summary: 7 ok, 0 warnings, 0 failed' "${stderr}"

  local python
  python="$(real_bin python3)" || python=""
  if [ -n "${python}" ]; then
    printf '%s\n' "${output}" | "${python}" -c 'import json,sys; json.load(sys.stdin)'
  fi

  # The failure path keeps the same shape, because a caller that parses the
  # object must not have to special-case a broken install.
  wire_noca
  export STUB_NOCA_ROUTER_ROUTE_LIST=''
  run --separate-stderr bash "${SCRIPT}" --json
  [ "${status}" -eq 1 ]
  assert_match "the failures are counted in the object" '^\{"ok":[0-9]+,"warnings":[0-9]+,"failed":2\}$' "${output}"
}

@test "noca-check: --json with noca absent still emits one flat object" {
  # The not-measured branch exits before the probes run, so it owes the flat
  # object too: a caller that parses stdout must not get an empty stream back
  # just because noca is not installed yet. Prose stays on stderr.
  local stripped
  stripped="$(without_noca)" || skip "cannot build a PATH without noca"
  run --separate-stderr env PATH="${stripped}" bash "${SCRIPT}" --json
  [ "${status}" -eq 0 ]
  assert_match "one flat object on stdout" '^\{"ok":0,"warnings":0,"failed":0\}$' "${output}"
  assert_not_match "no phase prose leaks onto stdout" '^== ' "${output}"
  assert_match "the note went to stderr instead" 'noca is not on PATH, so nothing was measured' "${stderr}"
  assert_match "so did the summary" 'summary: 0 ok, 0 warnings, 0 failed' "${stderr}"

  local python
  python="$(real_bin python3)" || python=""
  if [ -n "${python}" ]; then
    printf '%s\n' "${output}" | "${python}" -c 'import json,sys; json.load(sys.stdin)'
  fi
}

@test "noca-check: the probe path is found wherever the script is run from" {
  # resolve_repo_root probes for a marker instead of trusting the cwd, and
  # find_lib probes for the helper beside it: under `bazel test` the cwd is a
  # copy of the tree, and a run from a foreign cwd has no helper beside the
  # script at all.
  # shellcheck source=/dev/null
  source "${COMMON_LIB}"
  # shellcheck source=/dev/null
  load_shell_function "${SCRIPT}" resolve_repo_root
  # shellcheck source=/dev/null
  load_shell_function "${SCRIPT}" find_lib

  # The real checkout's root, saved before the shadow below empties REPO_ROOT:
  # the copy tree needs a real docker-compose.yml to plant as its marker.
  local real_root="${REPO_ROOT}"
  local nowhere="${SCRATCH}/nowhere"
  mkdir -p "${nowhere}"
  # Shadowed, not exported: these are what the helper probes, and a leftover
  # value from the harness would answer the question for it.
  local REPO_ROOT=""
  local GITHUB_WORKSPACE=""
  local SELF_DIR="${nowhere}"
  cd "${nowhere}"
  run --separate-stderr resolve_repo_root
  [ "${status}" -eq 5 ]
  assert_match "an unresolvable root is reported" 'unresolvable repo root' "${stderr}"
  assert_eq "a helper with no home is reported, not guessed" "" "$(find_lib noca.sh "")"

  local copy="${SCRATCH}/copy"
  mkdir -p "${copy}/scripts/lib"
  cp "${NOCA_LIB}" "${copy}/scripts/lib/noca.sh"
  cp "${real_root}/docker-compose.yml" "${copy}/docker-compose.yml"
  assert_eq "the root is the first candidate that holds the marker" "${copy}" "$(REPO_ROOT="${copy}" resolve_repo_root)"
  SELF_DIR="${copy}/scripts"
  assert_eq "helper found beside the script, wherever it sits" "${copy}/scripts/lib/noca.sh" "$(find_lib noca.sh "")"
}