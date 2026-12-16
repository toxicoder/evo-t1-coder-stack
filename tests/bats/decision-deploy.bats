#!/usr/bin/env bats
#
# ## decision-deploy.bats - unit coverage for scripts/decision-deploy.sh
#
# Hermetic: ssh, docker, curl, and timeout resolve through tests/bats/tool_stubs.
# The box-side systemctl has no stub in tests/bats/tool_stubs/, so the cases that
# need one plant it in the per-test bin/ under the same STUB_LOG contract
# (plant_systemctl_stub below); a shared stub belongs in tool_stubs/ as a
# follow-up, which is outside this suite's ownership.
# Usage: bash tests/bats_runner.sh decision-deploy.bats   (from any cwd)
# Safety: no daemon, no network, no DGX box.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

SCRIPTS_ROOT=""
SCRIPT=""
SCRATCH=""

setup() {
  SCRIPTS_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  SCRIPT="${SCRIPTS_ROOT}/scripts/decision-deploy.sh"
  [[ -f "${SCRIPT}" ]] || skip "scripts/decision-deploy.sh is not in the tree"
  export STUB_LOG="${BATS_TEST_TMPDIR}/stub-logs"
  mkdir -p "${STUB_LOG}"
  use_stubs timeout curl ssh docker
  SCRATCH="$(make_checkout)"
  # resolve_checkout honours REPO_ROOT, so the CLI works in this scratch tree and
  # never in the real checkout: the decision/ output stays inside the test tmpdir.
  export REPO_ROOT="${SCRATCH}"
  unset JSON_MODE STUB_SSH_RC STUB_SSH_OUT STUB_SSH_EXEC STUB_CURL_OUT \
    STUB_DOCKER_INSPECT STUB_SYSTEMCTL_ACTIVE STUB_SYSTEMCTL_RC \
    DECISION_CFG_PORT DECISION_CFG_API_KEY DECISION_CFG_MODEL \
    DECISION_CFG_WEIGHTS_REPO DECISION_CFG_WEIGHTS_QUANT DECISION_SSH_USER
}

# make_checkout - the directory resolve_checkout accepts as the checkout: the
# marker is all the CLI reads from it (the script itself is sourced from the real
# tree), and the only thing --apply writes into it is decision/<host>.env.
make_checkout() {
  local scratch
  scratch="$(make_scratch)"
  printf 'services: {}\n' >"${scratch}/docker-compose.yml"
  printf '%s' "${scratch}"
}

source_libs() {
  # shellcheck disable=SC1091
  source "${SCRIPTS_ROOT}/scripts/lib/common.sh"
}

run_cli() {
  run bash "${SCRIPT}" "$@"
}

# plant_systemctl_stub - the box-side systemctl, planted in this test's bin/ under
# the same STUB_LOG contract the shipped stubs keep: --user is-active answers
# STUB_SYSTEMCTL_ACTIVE (default inactive, exit 3 like the real unit state),
# --user restart exits STUB_SYSTEMCTL_RC (default 0), and everything else (the
# daemon-reload the apply payload runs) exits 0.
plant_systemctl_stub() {
  cat >"${BATS_TEST_TMPDIR}/bin/systemctl" <<'STUB'
#!/usr/bin/env bash
set -u
if [ -n "${STUB_LOG:-}" ]; then printf '%s\n' "systemctl $*" >> "${STUB_LOG}/systemctl.log"; fi
case "$*" in
  *"--user is-active"*)
    state="${STUB_SYSTEMCTL_ACTIVE:-inactive}"
    printf '%s\n' "${state}"
    if [ "${state}" = "active" ]; then exit 0; fi
    exit 3
    ;;
  *"--user restart"*)
    exit "${STUB_SYSTEMCTL_RC:-0}"
    ;;
esac
exit 0
STUB
  chmod 755 "${BATS_TEST_TMPDIR}/bin/systemctl"
}

# decoded_ferreries - print the decoded payload of every ssh ferry this test
# recorded: the stub logs `ssh <argv>`, and the CLI's payload travels as the
# quoted `printf '%s' '<b64>' | base64 -d | sh` argument, so each log line is
# decoded back to the script the box would run.
decoded_ferreries() {
  local line b64
  [ -f "${STUB_LOG}/ssh.log" ] || return 0
  while IFS= read -r line; do
    case "${line}" in
      *"printf '%s' '"*)
        b64="$(printf '%s' "${line}" | sed -E "s|.*printf '%s' '([^']*)'.*|\1|")"
        if [ -n "${b64}" ]; then
          printf '%s' "${b64}" | base64 -d 2>/dev/null
          printf '\n'
        fi
        ;;
    esac
  done <"${STUB_LOG}/ssh.log"
}

# script_defaults - the shipped default block read off the script itself, one
# KEY=VALUE per line, so the precedence tests grade the bytes the CLI ships
# rather than a copy kept in this suite.
script_defaults() {
  sed -n '/^decision_keys="/,/^DECISION_WEIGHTS_QUANT=/p' "${SCRIPT}" |
    sed -e '1s/^decision_keys="//' -e '$s/"$//'
}

# ready_report <path> - the probe answer of a box that is fully in place, the
# canned STUB_SSH_OUT the assert-only cases ferry back.
ready_report() {
  printf '%s\n' 'weights=present' 'image=present' 'unit_present=present' \
    'unit_active=active' 'report_end' >"$1"
}

@test "decision-deploy: --help prints the header block and probes nothing" {
  run --separate-stderr bash "${SCRIPT}" --help
  [ "${status}" -eq 0 ]
  assert_match "the header opens the help" '^# decision-deploy\.sh' "${output}"
  assert_match "the usage names the entry point" 'bazelisk run //scripts:decision-deploy' "${output}"
  assert_match "--apply is documented" '^#   bazelisk run //scripts:decision-deploy -- --apply dgx-1\.lan' "${output}"
  assert_match "--restart is documented" '-- --apply --restart dgx-1\.lan' "${output}"
  assert_match "the help ends at the title marker" '^# ## decision-deploy\.sh' "${output}"
  [ "$(stub_log_count ssh)" -eq 0 ]
  [ "$(stub_log_count curl)" -eq 0 ]
}

@test "decision-deploy: the default run asserts every check and writes nothing" {
  ready_report "${BATS_TEST_TMPDIR}/ready-report"
  export STUB_SSH_OUT="${BATS_TEST_TMPDIR}/ready-report" STUB_CURL_OUT='{"data":[]}'
  local before after
  before="$(cd "${SCRATCH}" && find . -type f -exec md5sum {} + | sort)"
  run_cli dgx-1.lan
  [ "${status}" -eq 0 ]
  after="$(cd "${SCRATCH}" && find . -type f -exec md5sum {} + | sort)"
  assert_eq "the tree is byte-identical after a default run" "${before}" "${after}"
  assert_file_not_exists "no decision/ directory appears" "${SCRATCH}/decision"
  assert_match "the run says it is read-only" 'read-only; add --apply to write' "${output}"
  assert_match "the weights check is an ok" 'ok: weights are present at' "${output}"
  assert_match "the image check is an ok" 'ok: the image vllm/vllm-openai:nemotron-3\.5-decision-8b is present' "${output}"
  assert_match "the unit check is an ok" 'ok: the unit nemotron-decision\.service is present' "${output}"
  assert_match "the answering port is an ok" 'ok: the server answers on port 8889' "${output}"
  assert_match "the ready box closes clean" '^summary: 4 ok, 0 warnings, 0 failed$' "${output}"
}

@test "decision-deploy: --apply writes exactly one per-host file carrying all five keys" {
  ready_report "${BATS_TEST_TMPDIR}/ready-report"
  export STUB_SSH_OUT="${BATS_TEST_TMPDIR}/ready-report" STUB_CURL_OUT='{"data":[]}'
  run_cli --apply dgx-1.lan
  [ "${status}" -eq 0 ]
  local file="${SCRATCH}/decision/dgx-1.lan.env"
  assert_file_exists "the per-host file is written" "${file}"
  local extra
  extra="$(cd "${SCRATCH}" && find . -type f ! -name docker-compose.yml ! -path './decision/dgx-1.lan.env' -print)"
  assert_eq "nothing else joins the tree" "" "${extra}"
  # One key per line, checked whole-line: the file the contract pins.
  local -a want_lines=(
    'DECISION_PORT=8889'
    'DECISION_API_KEY=local-decision'
    'DECISION_MODEL=nemotron-3.5-decision-8b'
    'DECISION_WEIGHTS_REPO=nvidia/Nemotron-3.5-Decision-8B'
    'DECISION_WEIGHTS_QUANT=nvfp4'
  )
  local want_line
  for want_line in "${want_lines[@]}"; do
    grep -qxF -- "${want_line}" "${file}" || fail "the per-host file is missing ${want_line%%=*}"
  done
  assert_match "the write is reported" 'changed: decision/dgx-1\.lan\.env \(written' "${output}"
  assert_match "the unit write is reported" 'changed: nemotron-decision\.service on dgx-1\.lan' "${output}"
  # The key resolves but is never printed: the run's own text stays clean.
  assert_not_match "the key value is never printed" 'local-decision' "${output}"
  # The unit ferry carries the contract: image, port mapping, key, model name.
  local decoded
  decoded="$(decoded_ferreries)"
  assert_match "the apply ferry writes the unit" 'docker run --rm --name nemotron-decision' "${decoded}"
  assert_match "the apply ferry reloads systemd" 'daemon-reload' "${decoded}"
  assert_match "the unit runs the pinned image" 'vllm/vllm-openai:nemotron-3\.5-decision-8b' "${decoded}"
  assert_match "the host port maps from DECISION_PORT" '-p 8889:8000' "${decoded}"
  assert_match "the key rides the command line" '--api-key local-decision' "${decoded}"
  assert_match "the apply closes clean" '^summary: 4 ok, 0 warnings, 0 failed$' "${output}"
}

@test "decision-deploy: DECISION_CFG_PORT overrides the file and the default end to end" {
  ready_report "${BATS_TEST_TMPDIR}/ready-report"
  export STUB_SSH_OUT="${BATS_TEST_TMPDIR}/ready-report" STUB_CURL_OUT='{"data":[]}' DECISION_CFG_PORT=9100
  run_cli --apply dgx-1.lan
  [ "${status}" -eq 0 ]
  assert_match "the port probe dials the override" 'probing http://dgx-1\.lan:9100/v1/models' "${output}"
  assert_contains_file "the per-host file carries the override" "${SCRATCH}/decision/dgx-1.lan.env" '^DECISION_PORT=9100$'
  local decoded
  decoded="$(decoded_ferreries)"
  assert_match "the unit maps the override port" '-p 9100:8000' "${decoded}"
}

@test "decision-deploy: a missing or bad host name is refused before any probe" {
  run_cli
  [ "${status}" -eq 1 ]
  assert_match "the no-host run refuses" '^error: no host named' "${output}"
  assert_match "the refusal names the fix" 'bazelisk run //scripts:decision-deploy -- dgx-1\.lan' "${output}"

  run_cli 'bad host!'
  [ "${status}" -eq 1 ]
  assert_match "the bad name is refused by name" "^error: invalid host name 'bad host!'" "${output}"

  run_cli '../../etc'
  [ "${status}" -eq 1 ]
  assert_match "the traversal name is refused" "^error: invalid host name '\.\./\.\./etc'" "${output}"

  [ "$(stub_log_count ssh)" -eq 0 ]
  [ "$(stub_log_count curl)" -eq 0 ]
}

@test "decision-deploy: a bad DECISION_PORT is refused before any probe" {
  export DECISION_CFG_PORT=abc
  run_cli dgx-1.lan
  [ "${status}" -eq 1 ]
  assert_match "the non-numeric port is refused by name" "^error: DECISION_PORT='abc' is not a number" "${output}"
  assert_match "the refusal names every source" 'DECISION_CFG_PORT, decision/<host>\.env, or the shipped default' "${output}"
  unset DECISION_CFG_PORT

  export DECISION_CFG_PORT=70000
  run_cli dgx-1.lan
  [ "${status}" -eq 1 ]
  assert_match "the out-of-range port is refused" "^error: DECISION_PORT='70000' is outside 1\.\.65535" "${output}"
  unset DECISION_CFG_PORT

  # The same refusal reaches a port seeded in the per-host file.
  mkdir -p "${SCRATCH}/decision"
  printf '%s\n' 'DECISION_PORT=abc' >"${SCRATCH}/decision/dgx-1.lan.env"
  run_cli dgx-1.lan
  [ "${status}" -eq 1 ]
  assert_match "the file-seeded port is refused too" "^error: DECISION_PORT='abc' is not a number" "${output}"

  [ "$(stub_log_count ssh)" -eq 0 ]
}

@test "decision-deploy: a fresh box counts four warnings and exits zero" {
  printf '%s\n' 'weights=missing' 'image=missing' 'unit_present=absent' 'report_end' \
    >"${BATS_TEST_TMPDIR}/fresh-report"
  export STUB_SSH_OUT="${BATS_TEST_TMPDIR}/fresh-report"
  run_cli dgx-1.lan
  [ "${status}" -eq 0 ]
  assert_match "the missing weights say what to fetch" 'fetch nvidia/Nemotron-3\.5-Decision-8B at nvfp4' "${output}"
  assert_match "the missing image says the script never pulls" 'this script never pulls' "${output}"
  assert_match "the absent unit points at --apply" '--apply writes it under' "${output}"
  assert_match "the silent port is called what it is" 'nothing answers on port 8889' "${output}"
  assert_match "a not-yet box is not a failure" '^summary: 0 ok, 4 warnings, 0 failed$' "${output}"
}

@test "decision-deploy: an unreachable box is a warning, and a refused --apply is the failure" {
  export STUB_SSH_RC=255
  run_cli dgx-1.lan
  [ "${status}" -eq 0 ]
  assert_match "ssh's own complaint is quoted" 'warning: could not read facts over ssh for dgx-1\.lan \(ssh: stub failure\)' "${output}"
  assert_match "the warning is counted" '^summary: 0 ok, 1 warnings, 0 failed$' "${output}"

  run_cli --apply dgx-1.lan
  [ "${status}" -eq 1 ]
  assert_match "the refused apply is the failure" '^summary: 0 ok, 1 warnings, 1 failed$' "${output}"
  assert_match "the failure names the box" 'error: --apply refused for dgx-1\.lan' "${output}"
  assert_match "the failure names the fix" 'check --user/--port or DECISION_SSH_USER' "${output}"
}

@test "decision-deploy: an ssh cut off by the timeout guard (rc 124) is a warning, and a refused --apply is the failure" {
  export STUB_SSH_RC=124
  run_cli dgx-1.lan
  [ "${status}" -eq 0 ]
  assert_match "the cut-off names the guard and its cap" 'warning: could not read facts over ssh for dgx-1\.lan \(ssh to dgx-1\.lan was cut off after 15s \(timeout\(1\) guard\)\) - no box check ran for it' "${output}"
  assert_match "the warning is counted" '^summary: 0 ok, 1 warnings, 0 failed$' "${output}"
  assert_not_match "the timeout branch never quotes ssh's own stderr" 'ssh: stub failure' "${output}"
  [[ "$(stub_log_last timeout)" == "timeout 15 ssh -n "* ]]

  run_cli --apply dgx-1.lan
  [ "${status}" -eq 1 ]
  assert_match "the refused apply is the failure" '^summary: 0 ok, 1 warnings, 1 failed$' "${output}"
  assert_match "the failure names the box" 'error: --apply refused for dgx-1\.lan' "${output}"
  assert_file_not_exists "the refused apply writes no per-host file" "${SCRATCH}/decision/dgx-1.lan.env"
}

@test "decision-deploy: an ssh cut off with rc 143 takes the same timeout warning, not the generic one" {
  export STUB_SSH_RC=143
  run_cli dgx-1.lan
  [ "${status}" -eq 0 ]
  assert_match "the cut-off names the guard and its cap" 'warning: could not read facts over ssh for dgx-1\.lan \(ssh to dgx-1\.lan was cut off after 15s \(timeout\(1\) guard\)\) - no box check ran for it' "${output}"
  assert_match "the warning is counted" '^summary: 0 ok, 1 warnings, 0 failed$' "${output}"
  assert_not_match "the timeout branch never quotes ssh's own stderr" 'ssh: stub failure' "${output}"

  run_cli --apply dgx-1.lan
  [ "${status}" -eq 1 ]
  assert_match "the refused apply is the failure" '^summary: 0 ok, 1 warnings, 1 failed$' "${output}"
  assert_match "the failure names the box" 'error: --apply refused for dgx-1\.lan' "${output}"
}

@test "decision-deploy: the probe runs end to end under sh and reads the box facts" {
  plant_systemctl_stub
  local fake_home="${BATS_TEST_TMPDIR}/box"
  mkdir -p "${fake_home}/nemotron-decision/weights" "${fake_home}/.config/systemd/user"
  printf 'w\n' >"${fake_home}/nemotron-decision/weights/model.safetensors"
  printf '[Unit]\n' >"${fake_home}/.config/systemd/user/nemotron-decision.service"
  export STUB_SSH_EXEC=1 STUB_DOCKER_INSPECT=1 STUB_SYSTEMCTL_ACTIVE=active STUB_CURL_OUT='{"data":[]}'
  run --separate-stderr env HOME="${fake_home}" bash "${SCRIPT}" dgx-1.lan
  [ "${status}" -eq 0 ]
  assert_match "the weights read present" 'ok: weights are present at' "${output}"
  assert_match "the image reads present" 'ok: the image vllm/vllm-openai:nemotron-3\.5-decision-8b is present' "${output}"
  assert_match "the unit reads present" 'ok: the unit nemotron-decision\.service is present' "${output}"
  assert_match "the port check reads answered" 'ok: the server answers on port 8889' "${output}"
  assert_match "the ready box closes clean" '^summary: 4 ok, 0 warnings, 0 failed$' "${output}"
  assert_contains_file "the box's docker was asked about the pinned image" "${STUB_LOG}/docker.log" 'image inspect vllm/vllm-openai:nemotron-3\.5-decision-8b'
  assert_contains_file "the box's systemctl was asked for the unit state" "${STUB_LOG}/systemctl.log" '--user is-active nemotron-decision'
}

@test "decision-deploy: --apply --restart writes the unit and restarts a running one" {
  plant_systemctl_stub
  local fake_home="${BATS_TEST_TMPDIR}/box"
  mkdir -p "${fake_home}/nemotron-decision/weights"
  printf 'w\n' >"${fake_home}/nemotron-decision/weights/model.safetensors"
  export STUB_SSH_EXEC=1 STUB_DOCKER_INSPECT=1 STUB_SYSTEMCTL_ACTIVE=active STUB_CURL_OUT='{"data":[]}'
  run --separate-stderr env HOME="${fake_home}" bash "${SCRIPT}" --apply --restart dgx-1.lan
  [ "${status}" -eq 0 ]
  local unit="${fake_home}/.config/systemd/user/nemotron-decision.service"
  assert_file_exists "the unit file is written on the box" "${unit}"
  assert_contains_file "the unit runs the pinned image" "${unit}" 'vllm/vllm-openai:nemotron-3\.5-decision-8b'
  assert_contains_file "the unit maps the host port" "${unit}" '-p 8889:8000'
  assert_contains_file "the unit carries the key" "${unit}" '--api-key local-decision'
  assert_contains_file "the unit serves the model name" "${unit}" '--served-model-name nemotron-3\.5-decision-8b'
  assert_contains_file "the restart was issued" "${STUB_LOG}/systemctl.log" '--user restart nemotron-decision'
  assert_match "the restart is an ok" 'ok: the unit restart answered - dgx-1\.lan is serving again' "${output}"
  assert_file_exists "the per-host file joined the checkout" "${SCRATCH}/decision/dgx-1.lan.env"
  # The unit was absent at probe time (it warns once); the restart is the fifth ok.
  assert_match "the counts name the warned unit" '^summary: 4 ok, 1 warnings, 0 failed$' "${output}"
}

@test "decision-deploy: --restart never starts a cold unit" {
  plant_systemctl_stub
  local fake_home="${BATS_TEST_TMPDIR}/box"
  mkdir -p "${fake_home}/nemotron-decision/weights"
  printf 'w\n' >"${fake_home}/nemotron-decision/weights/model.safetensors"
  export STUB_SSH_EXEC=1 STUB_DOCKER_INSPECT=1 STUB_SYSTEMCTL_ACTIVE=inactive STUB_CURL_OUT='{"data":[]}'
  run --separate-stderr env HOME="${fake_home}" bash "${SCRIPT}" --apply --restart dgx-1.lan
  [ "${status}" -eq 0 ]
  assert_match "the cold box is told what happened" 'nothing was restarted on dgx-1\.lan: the unit is inactive' "${output}"
  assert_match "the note names the cold rule" 'a cold unit is never started here' "${output}"
  assert_file_exists "the unit was still written" "${fake_home}/.config/systemd/user/nemotron-decision.service"
  assert_not_match "no restart command was issued" 'restart' "$(stub_log systemctl)"
  assert_match "the cold box closes without a failure" '^summary: 3 ok, 1 warnings, 0 failed$' "${output}"
}

@test "decision-deploy: valid_host admits dns names and refuses everything else" {
  load_shell_function "${SCRIPT}" valid_host
  run valid_host "dgx-1.lan"
  [ "${status}" -eq 0 ]
  run valid_host "a"
  [ "${status}" -eq 0 ]
  run valid_host "10.0.0.9"
  [ "${status}" -eq 0 ]
  run valid_host "bad host!"
  [ "${status}" -eq 1 ]
  run valid_host "../../etc"
  [ "${status}" -eq 1 ]
  run valid_host "-lead"
  [ "${status}" -eq 1 ]
  run valid_host "trail."
  [ "${status}" -eq 1 ]
  run valid_host "semi;colon"
  [ "${status}" -eq 1 ]
  run valid_host ""
  [ "${status}" -eq 1 ]
}

@test "decision-deploy: resolve_value takes the env, then the file, then the shipped default" {
  source_libs
  decision_keys="$(script_defaults)"
  # The extraction grades the shipped block, so prove it carried all five keys.
  [ "$(script_defaults | wc -l | tr -d ' ')" -eq 5 ]
  load_shell_function "${SCRIPT}" resolve_value

  local file="${BATS_TEST_TMPDIR}/per-host.env"
  printf '%s\n' 'DECISION_PORT=9001' 'DECISION_API_KEY=filekey' >"${file}"

  # No env and no file value for the key: the shipped default answers.
  run resolve_value DECISION_MODEL ""
  [ "${status}" -eq 0 ]
  [ "${output}" = "nemotron-3.5-decision-8b" ]
  run resolve_value DECISION_WEIGHTS_QUANT ""
  [ "${output}" = "nvfp4" ]

  # The existing per-host file outranks the default.
  run resolve_value DECISION_PORT "${file}"
  [ "${output}" = "9001" ]
  run resolve_value DECISION_API_KEY "${file}"
  [ "${output}" = "filekey" ]

  # The process env outranks the file for this run.
  export DECISION_CFG_PORT=9100
  run resolve_value DECISION_PORT "${file}"
  [ "${output}" = "9100" ]
  export DECISION_CFG_API_KEY=envkey
  run resolve_value DECISION_API_KEY "${file}"
  [ "${output}" = "envkey" ]
  unset DECISION_CFG_PORT DECISION_CFG_API_KEY

  # With neither, the file answers again - and the key default is the inert one.
  run resolve_value DECISION_PORT "${file}"
  [ "${output}" = "9001" ]
  run resolve_value DECISION_API_KEY ""
  [ "${output}" = "local-decision" ]
}

@test "decision-deploy: validate_port refuses a port that is not a number in range" {
  source_libs
  load_shell_function "${SCRIPT}" validate_port
  run validate_port 8889
  [ "${status}" -eq 0 ]
  run validate_port 1
  [ "${status}" -eq 0 ]
  run validate_port 65535
  [ "${status}" -eq 0 ]
  run validate_port abc
  [ "${status}" -eq 1 ]
  assert_match "the refusal names the key" "DECISION_PORT='abc' is not a number" "${output}"
  run validate_port 70000
  [ "${status}" -eq 1 ]
  assert_match "the range refusal names the TCP range" 'outside 1\.\.65535' "${output}"
  run validate_port 0
  [ "${status}" -eq 1 ]
  run validate_port ""
  [ "${status}" -eq 1 ]
}

@test "decision-deploy: probe_script is a flat POSIX report ending at report_end" {
  plant_systemctl_stub
  export STUB_DOCKER_INSPECT=1 STUB_SYSTEMCTL_ACTIVE=active
  load_shell_function "${SCRIPT}" probe_script
  local probe="${BATS_TEST_TMPDIR}/probe.sh" report="${BATS_TEST_TMPDIR}/report"
  probe_script >"${probe}"
  sh -n "${probe}"
  assert_contains_file "the probe's last line prints its terminator" "${probe}" 'report_end$'
  assert_contains_file "the probe checks the weights directory" "${probe}" 'weights=present'
  assert_contains_file "the probe asks docker about the pinned image" "${probe}" 'docker image inspect vllm/vllm-openai:nemotron-3\.5-decision-8b'
  assert_contains_file "the probe checks the unit file" "${probe}" 'unit_present=present'
  assert_contains_file "the probe reads the unit state" "${probe}" 'unit_active='

  # Under sh with a fake box home: the facts the contract names, measured.
  local fake_home="${BATS_TEST_TMPDIR}/box"
  mkdir -p "${fake_home}/nemotron-decision/weights"
  printf 'w\n' >"${fake_home}/nemotron-decision/weights/model.safetensors"
  HOME="${fake_home}" sh "${probe}" >"${report}" 2>/dev/null
  assert_contains_file "a populated weights directory reads present" "${report}" '^weights=present$'
  assert_contains_file "the stubbed inspect reads the image present" "${report}" '^image=present$'
  assert_contains_file "the missing unit file reads absent" "${report}" '^unit_present=absent$'
  assert_contains_file "the stubbed systemctl reads the unit state" "${report}" '^unit_active=active$'
  [ "$(tail -n 1 "${report}")" = "report_end" ]
}

@test "decision-deploy: unit_text renders the contract's unit with the values it is handed" {
  decision_image="vllm/vllm-openai:nemotron-3.5-decision-8b"
  decision_unit="nemotron-decision"
  box_weights_dir='${HOME}/nemotron-decision/weights'
  container_port=8000
  load_shell_function "${SCRIPT}" unit_text
  local got="${BATS_TEST_TMPDIR}/unit.service"
  unit_text 8889 test-key nemotron-3.5-decision-8b >"${got}"
  assert_contains_file "the unit describes the model" "${got}" '^Description=Nemotron 3\.5 Decision 8B decision classifier \(vLLM\)$'
  assert_contains_file "the unit restarts on failure" "${got}" '^Restart=on-failure$'
  grep -qxF -- 'ExecStart=/usr/bin/env docker run --rm --name nemotron-decision -p 8889:8000 -v ${HOME}/nemotron-decision/weights:/weights:ro vllm/vllm-openai:nemotron-3.5-decision-8b --model /weights --served-model-name nemotron-3.5-decision-8b --api-key test-key' "${got}" ||
    fail "the ExecStart line is not the contract's"
  assert_contains_file "the unit installs into the user target" "${got}" '^WantedBy=default\.target$'
}

@test "decision-deploy: apply_payload writes the unit through a quoted heredoc and reloads best-effort" {
  plant_systemctl_stub
  load_shell_function "${SCRIPT}" apply_payload
  local unit="${BATS_TEST_TMPDIR}/unit.src" payload="${BATS_TEST_TMPDIR}/payload.sh"
  printf '%s\n' '[Unit]' 'Description=unit-under-test' >"${unit}"
  apply_payload <"${unit}" >"${payload}"
  sh -n "${payload}"
  assert_contains_file "the payload creates the user unit directory" "${payload}" 'mkdir -p "\${HOME}/\.config/systemd/user"'
  assert_contains_file "the payload carries the unit text through the heredoc" "${payload}" '^Description=unit-under-test$'
  assert_contains_file "the payload reloads best-effort" "${payload}" 'systemctl --user daemon-reload'
  assert_contains_file "the payload exits with the write status" "${payload}" 'exit "\${write_rc}"'

  # End to end under sh with a fake box home: the unit lands where systemd looks.
  local fake_home="${BATS_TEST_TMPDIR}/box"
  mkdir -p "${fake_home}"
  run env HOME="${fake_home}" sh "${payload}"
  [ "${status}" -eq 0 ]
  local written="${fake_home}/.config/systemd/user/nemotron-decision.service"
  assert_file_exists "the unit file lands under the box home" "${written}"
  assert_contains_file "the written unit carries the text" "${written}" '^Description=unit-under-test$'
  assert_contains_file "the daemon-reload was issued" "${STUB_LOG}/systemctl.log" 'daemon-reload'
}

@test "decision-deploy: ssh_ferry ferries one base64 script, capped and quoted" {
  source_libs
  load_shell_function "${SCRIPT}" ssh_ferry
  ssh_port=22
  probe_cap=30
  export STUB_SSH_EXEC=1
  local payload
  payload="$(printf '%s' 'echo ferry-ok' | base64 | tr -d '\n')"
  run ssh_ferry "ops@dgx-1.lan" "${payload}" 30
  [ "${status}" -eq 0 ]
  [ "${output}" = "ferry-ok" ]
  [[ "$(stub_log_last timeout)" == "timeout 30 ssh -n "* ]]
  [[ "$(stub_log_last ssh)" == *"-p 22 -- ops@dgx-1.lan"* ]]
  [[ "$(stub_log_last ssh)" == *"base64 -d | sh"* ]]
}

@test "decision-deploy: http_probe answers with the body or nothing, never dies" {
  source_libs
  load_shell_function "${SCRIPT}" http_probe
  export STUB_CURL_OUT='{"data":[]}'
  run http_probe 8 "http://dgx-1.lan:8889/v1/models"
  [ "${status}" -eq 0 ]
  [ "${output}" = '{"data":[]}' ]
  [[ "$(stub_log_last curl)" == *"curl -fsS -m 5 http://dgx-1.lan:8889/v1/models"* ]]
  unset STUB_CURL_OUT
  run http_probe 8 "http://dgx-1.lan:8889/v1/models"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "decision-deploy: http_probe sends the Bearer key and survives a refused answer" {
  source_libs
  load_shell_function "${SCRIPT}" http_probe
  export STUB_CURL_OUT='{"data":[]}'
  run http_probe 8 "http://dgx-1.lan:8889/v1/models" "wrong-key"
  [ "${status}" -eq 0 ]
  [[ "$(stub_log_last curl)" == *"curl -fsS -m 5 -H Authorization: Bearer wrong-key http://dgx-1.lan:8889/v1/models"* ]]
  unset STUB_CURL_OUT
  run http_probe 8 "http://dgx-1.lan:8889/v1/models" "wrong-key"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
  run http_probe 8 "http://dgx-1.lan:8889/v1/models" ""
  [[ "$(stub_log_last curl)" == *"curl -fsS -m 5 http://dgx-1.lan:8889/v1/models"* ]]
  [[ "$(stub_log_last curl)" != *"Authorization"* ]]
}
