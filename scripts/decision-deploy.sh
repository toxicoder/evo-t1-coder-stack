#!/usr/bin/env bash
# decision-deploy.sh - assert the per-host setup of one Nemotron 3.5 Decision box and,
# with --apply, write the per-host override file and the systemd user unit that serve it.
#
# Usage:
#   bazelisk run //scripts:decision-deploy                                  # errors: no host named
#   bazelisk run //scripts:decision-deploy -- dgx-1.lan                     # assert-only, one box
#   bazelisk run //scripts:decision-deploy -- --apply dgx-1.lan             # write decision/dgx-1.env and the unit
#   bazelisk run //scripts:decision-deploy -- --apply --restart dgx-1.lan   # and restart a RUNNING unit
#   DECISION_CFG_PORT=9000 bazelisk run //scripts:decision-deploy -- --apply dgx-1.lan
#
# The 8B decision classifier runs as one vLLM container under the systemd user unit
# nemotron-decision on a DGX box: the unit runs docker with the pinned vllm image,
# mounts the weights directory read-only, maps the host port from DECISION_PORT, and
# carries the API key from DECISION_API_KEY. This script checks a box against that
# contract and, with --apply, writes the two files that keep it: decision/<host>.env
# in this checkout and nemotron-decision.service under the box operator's
# ~/.config/systemd/user/. The weights themselves are never fetched here: the
# operator fetches DECISION_WEIGHTS_REPO at DECISION_WEIGHTS_QUANT into the weights
# directory the unit mounts, and this script only asserts that directory is in place.
#
# WHY one override file per host: a box that differs from its contract answers with a
# degraded or wrong completion rather than an error, so one generated file per host is
# the whole mechanism - an unchanged file costs nothing, and a changed one takes effect
# when the unit next restarts. --restart (which implies --apply) only ever restarts a
# unit that is ALREADY running: a cold unit is never started here, because a
# `systemctl --user start` on a box that may be mid-stream is not a reviewable action,
# the same rule spark-configure.sh follows.
#
# Values come from process env DECISION_CFG_<NAME> (DECISION_CFG_PORT,
# DECISION_CFG_API_KEY, DECISION_CFG_MODEL, DECISION_CFG_WEIGHTS_REPO,
# DECISION_CFG_WEIGHTS_QUANT), then from an existing decision/<host>.env (this
# script's own output), then from the shipped defaults in the decision_keys= block
# below. The default API key is the inert local placeholder the contract ships; a
# real key comes from DECISION_CFG_API_KEY or the per-host file, never from a
# committed value.
#
# No interactive prompts and no reboots: assert-only is the default mode (read-only
# probes, one ok:/warning: line per check, no writes), and --apply writes the two
# files above plus a best-effort `systemctl --user daemon-reload`. A box without
# docker or systemctl reports those facts as unmeasured rather than guessing.
#
# Exit: 0 when every host was checked or skipped - a missing weight, image, unit, or
# answering port is a "not yet" state, not an error; 1 when a host name or a
# DECISION_PORT value is refused, or --apply was attempted and something failed.
# ## decision-deploy.sh - assert, and with --apply write, the Nemotron Decision box

# shellcheck disable=SC2016 # usage() prints the header block above, where the DECISION_CFG_<NAME> names are literal text in this script's own comments, not expansions.
# @function usage
# Print this script's help text.
# Globals:
#   None
# Arguments:
#   None
# Outputs:
#   The help text on stdout
# Returns:
#   0
usage() { sed -n '2,46p' "$0"; }

set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=lib/common.sh disable=SC1091
source "${SELF_DIR}/lib/common.sh"
# A leftover JSON_MODE in the environment would hide the human output before any
# flag is read; this CLI has no --json, so the unset is the whole story.
unset JSON_MODE

# The checkout is resolved before anything is touched: `bazelisk run` executes the
# runfiles copy, where decision/ output is absent and an --apply write would land in
# a tree Bazel recreates (the same reason spark-configure.sh resolves the checkout
# first, and resolve_checkout's own note).
ROOT_DIR="$(resolve_checkout "${SELF_DIR}")" || exit 5
cd "${ROOT_DIR}"

# The five settings this script owns, with their shipped defaults, one key per
# line. The per-host override file decision/<host>.env carries the same keys; the
# env override form is DECISION_CFG_ plus the key with its DECISION_ prefix
# stripped (DECISION_PORT -> DECISION_CFG_PORT), mirroring how SPARK_CFG_<KEY>
# works in spark-configure.sh.
decision_keys="DECISION_PORT=8889
DECISION_API_KEY=local-decision
DECISION_MODEL=nemotron-3.5-decision-8b
DECISION_WEIGHTS_REPO=nvidia/Nemotron-3.5-Decision-8B
DECISION_WEIGHTS_QUANT=nvfp4"

# The box-side constants the contract pins: the image the unit runs, the unit name,
# where the unit file and the weights directory live on the box, and the port the
# container listens on inside it. The two ${HOME} paths stay literal here and expand
# ON THE BOX - the probe and the unit both run there - and the unit file keeps them
# literal too, where systemd expands them at start.
decision_image="vllm/vllm-openai:nemotron-3.5-decision-8b"
decision_unit="nemotron-decision"
box_unit_dir='${HOME}/.config/systemd/user'
box_weights_dir='${HOME}/nemotron-decision/weights'
container_port=8000

# @function valid_host
# Report whether one host name is usable: letters, digits, dots, and dashes,
# starting and ending with a letter or digit. A name carrying anything else (a
# slash, a space, a shell metacharacter, a leading or trailing dot) is refused
# before it reaches ssh, where it would become one more word of a remote command.
# Globals:
#   None
# Arguments:
#   $1 - candidate host name
# Outputs:
#   Nothing
# Returns:
#   0 when the name is usable, 1 otherwise
valid_host() {
  [[ ${1:-} =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]]
}

# @function resolve_value
# Print the value this run wants for one key: DECISION_CFG_<NAME> from the process
# environment wins first, then the existing decision/<host>.env (this script's own
# output from an earlier --apply), then the shipped default in decision_keys. The
# env name is DECISION_CFG_ plus the key with its DECISION_ prefix stripped
# (DECISION_PORT -> DECISION_CFG_PORT). Only the precedence differs from
# spark-configure.sh's want_value: an env override is a statement about THIS run,
# so it must not be shadowed by a file it outranks.
# Globals:
#   decision_keys, DECISION_CFG_<NAME>
# Arguments:
#   $1 - key, e.g. DECISION_PORT; $2 - per-host override file, optional
# Outputs:
#   The value on stdout
# Returns:
#   0
resolve_value() {
  local key="$1" file="${2:-}" value="" entry
  local indirect="DECISION_CFG_${key#DECISION_}"
  value="${!indirect:-}"
  if [ -z "${value}" ] && [ -n "${file}" ] && [ -f "${file}" ]; then
    value="$(env_get "${file}" "${key}")"
  fi
  if [ -z "${value}" ]; then
    # shellcheck disable=SC2086 # $decision_keys is this script's own literal default
    # list, assembled above with no whitespace inside any entry, so splitting it
    # cannot lose or merge a key.
    for entry in ${decision_keys}; do
      if [ "${entry%%=*}" = "${key}" ]; then
        value="${entry#*=}"
        break
      fi
    done
  fi
  printf '%s' "${value}"
}

# @function validate_port
# Refuse a DECISION_PORT that is not a number in 1..65535, before any probe or
# write dials it: the value is pasted into the unit's -p mapping, where a
# non-numeric or out-of-range port would produce a unit that fails at start.
# Globals:
#   None
# Arguments:
#   $1 - the resolved DECISION_PORT value
# Outputs:
#   Nothing on success; an error: line on failure
# Returns:
#   0 when the port is usable; does not return when it is not (die)
validate_port() {
  local value="${1:-}"
  if ! [[ ${value} =~ ^[0-9]+$ ]]; then
    die "DECISION_PORT='${value}' is not a number - the port the unit maps must be an integer (the value came from DECISION_CFG_PORT, decision/<host>.env, or the shipped default)"
  fi
  if [ "${value}" -lt 1 ] || [ "${value}" -gt 65535 ]; then
    die "DECISION_PORT='${value}' is outside 1..65535 - the port the unit maps must fit the TCP range"
  fi
}

# @function probe_script
# Print the remote probe: one flat POSIX sh body, self-contained (every path and
# the image are the contract's own constants), one key=value line per fact, and
# `report_end` on its own line ending it, so a truncated or hostile answer stops
# the reader instead of poisoning the checks. It travels base64-encoded inside
# one ssh argument (ssh_ferry), because a heredoc on ssh's stdin would end the
# session instead of becoming the script's. ${HOME} expands on the box, where
# this runs. A fact a box cannot measure stays out of the report: no docker means
# no image= line, no systemctl means no unit_active= line, and the reader reports
# those as unmeasured instead of guessing.
# Globals:
#   None
# Arguments:
#   None
# Outputs:
#   The probe text on stdout
# Returns:
#   0
probe_script() {
  cat <<'PROBE'
weights_dir="${HOME}/nemotron-decision/weights"
if [ -d "${weights_dir}" ] && [ -n "$(ls -A "${weights_dir}" 2>/dev/null)" ]; then
  printf '%s\n' weights=present
else
  printf '%s\n' weights=missing
fi
if command -v docker >/dev/null 2>&1; then
  if docker image inspect vllm/vllm-openai:nemotron-3.5-decision-8b >/dev/null 2>&1; then
    printf '%s\n' image=present
  else
    printf '%s\n' image=missing
  fi
fi
if [ -f "${HOME}/.config/systemd/user/nemotron-decision.service" ]; then
  printf '%s\n' unit_present=present
else
  printf '%s\n' unit_present=absent
fi
if command -v systemctl >/dev/null 2>&1; then
  unit_state="$(systemctl --user is-active nemotron-decision 2>/dev/null || true)"
  if [ -n "${unit_state}" ]; then
    printf '%s\n' "unit_active=${unit_state}"
  fi
fi
printf '%s\n' report_end
PROBE
}

# @function unit_text
# Print the nemotron-decision.service unit file for the given values: the port,
# the API key, and the served model name are substituted here, the image and the
# weights path are the box-side constants, and ${HOME} stays literal in the file
# for systemd to expand at start. The unit runs one docker container; --apply
# writes it and nothing else here reads it.
# Globals:
#   decision_image, decision_unit, box_weights_dir, container_port
# Arguments:
#   $1 - host port; $2 - API key; $3 - served model name
# Outputs:
#   The unit text on stdout
# Returns:
#   0
unit_text() {
  cat <<EOF
[Unit]
Description=Nemotron 3.5 Decision 8B decision classifier (vLLM)

[Service]
Restart=on-failure
RestartSec=5
ExecStart=/usr/bin/env docker run --rm --name ${decision_unit} -p ${1}:${container_port} -v ${box_weights_dir}:/weights:ro ${decision_image} --model /weights --served-model-name ${3} --api-key ${2}

[Install]
WantedBy=default.target
EOF
}

# @function apply_payload
# Print the remote write script: create the systemd user unit directory, write
# the unit text (read from stdin, through a quoted heredoc delimiter, so no
# character in it can break the payload) into nemotron-decision.service, then
# best-effort daemon-reload so systemd sees the new unit. The script's exit
# status is the write's own: a box whose write failed is a failure to report,
# and daemon-reload is best-effort because a box without systemctl already
# reports its unit state as unmeasured.
# Globals:
#   None
# Arguments:
#   stdin - the unit text to write
# Outputs:
#   The payload text on stdout
# Returns:
#   0
apply_payload() {
  cat <<'APPLY_HEAD'
mkdir -p "${HOME}/.config/systemd/user"
if cat >"${HOME}/.config/systemd/user/nemotron-decision.service" <<'NEMOTRON_DECISION_UNIT'; then
APPLY_HEAD
  cat -
  cat <<'APPLY_FOOT'
NEMOTRON_DECISION_UNIT
  write_rc=0
else
  write_rc=1
fi
if command -v systemctl >/dev/null 2>&1; then
  systemctl --user daemon-reload >/dev/null 2>&1 || true
fi
exit "${write_rc}"
APPLY_FOOT
}

# @function ssh_ferry
# Run one remote command over ssh, capped when timeout(1) exists: the payload
# travels base64-encoded as ONE quoted argument, so the remote half is a flat
# script no quoting can break, and ssh's stdin stays untouched (-n). This is
# the same transport spark-configure.sh uses through scripts/lib/spark.sh
# probe_transport; it is kept here so this CLI sources scripts/lib/common.sh
# only and never a Spark lib.
# Globals:
#   ssh_port
# Arguments:
#   $1 - user@host; $2 - base64 payload; $3 - cap seconds, optional
# Outputs:
#   The remote command's stdout and stderr
# Returns:
#   ssh's status, or 124/143 when timeout cuts it off
ssh_ferry() {
  local target="$1" payload="$2" cap="${3:-${probe_cap}}"
  capped_run "${cap}" ssh -n -o BatchMode=yes -o StrictHostKeyChecking=accept-new \
    -o ConnectTimeout=10 -p "${ssh_port}" -- "${target}" \
    "printf '%s' '${payload}' | base64 -d | sh"
}

# @function http_probe
# Print the body of one capped HTTP GET, or nothing when it does not answer. An
# empty body means "did not answer" and is a result, not an error: the port
# check reports it as such instead of the probe dying. Same contract as
# scripts/lib/spark.sh probe_http, which this CLI does not source (it keeps to
# scripts/lib/common.sh), so the three lines are kept here rather than
# cross-sourcing a Spark lib into a non-Spark CLI.
# Globals:
#   None
# Arguments:
#   $1 - cap seconds; $2 - URL; $3 - Bearer key, optional: when non-empty the
#   request carries Authorization: Bearer <key>; an empty or absent $3 keeps
#   the request exactly as the two-argument form sends it
# Outputs:
#   The body, or nothing
# Returns:
#   0
http_probe() {
  local out=""
  local key="${3:-}"
  if [ -n "${key}" ]; then
    out="$(capped_run "${1}" curl -fsS -m 5 -H "Authorization: Bearer ${key}" "${2}" 2>/dev/null || true)"
  else
    out="$(capped_run "${1}" curl -fsS -m 5 "${2}" 2>/dev/null || true)"
  fi
  printf '%s' "${out}"
}

apply=""
restart=""
ssh_user="${DECISION_SSH_USER:-}"
ssh_port=22
probe_cap=15
restart_cap=120
http_cap=8

hosts=()
if [ "$#" -gt 0 ]; then
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --apply)
        apply=1
        shift
        ;;
      --restart)
        apply=1
        restart=1
        shift
        ;;
      --user)
        [ "$#" -ge 2 ] || die "--user needs a value"
        ssh_user="$2"
        shift 2
        ;;
      --port)
        [ "$#" -ge 2 ] || die "--port needs a value"
        ssh_port="$2"
        shift 2
        ;;
      --timeout)
        [ "$#" -ge 2 ] || die "--timeout needs a value"
        restart_cap="$2"
        shift 2
        ;;
      -h | --help)
        usage
        exit 0
        ;;
      -*)
        die "unknown option '$1' - usage: bazelisk run //scripts:decision-deploy -- [options] <host ...> (see --help)"
        ;;
      *)
        hosts+=("$1")
        shift
        ;;
    esac
  done
fi

# A host is the whole point of this CLI, so a missing or unusable name is a
# refusal, not the placeholder fleet spark-configure.sh falls back to: no .env
# key names a Decision box, and guessing one would check the wrong machine.
if [ "${#hosts[@]}" -eq 0 ]; then
  die "no host named - pass the DGX box this checkout should deploy to, e.g. bazelisk run //scripts:decision-deploy -- dgx-1.lan"
fi
for host in "${hosts[@]}"; do
  valid_host "${host}" ||
    die "invalid host name '${host}' - a host name carries letters, digits, dots, and dashes only, starting and ending with a letter or digit"
done

command -v ssh >/dev/null 2>&1 ||
  skip "skipped: ssh is not on PATH, so no Decision box can be inspected or configured"

# One scratch directory per run, for the probe payload and its report. Neither
# is ever a shell argument: each host gets its own pair of files under this
# directory, and the checkout is written to only under --apply.
work="$(mktemp -d 2>/dev/null || true)"
[ -n "${work}" ] || die "could not create a scratch directory for the probe scripts"
trap 'rm -f "${work}"/*' EXIT

log "decision-deploy: box-side deploy check for ${#hosts[@]} host(s) - read-only; add --apply to write"
if [ -n "${apply}" ]; then
  note "--apply is set, so decision/<host>.env here and nemotron-decision.service on the box will be written (the API key written is the inert local default unless DECISION_CFG_API_KEY or decision/<host>.env names a real one)"
fi

hosts_failed=0

for host in "${hosts[@]}"; do
  # section/phase go through log, so the commentary stays human-readable.
  section "host ${host}"

  local_env="decision/${host}.env"
  target="${host}"
  if [ -n "${ssh_user}" ]; then
    target="${ssh_user}@${host}"
  fi

  decision_port="$(resolve_value DECISION_PORT "${local_env}")"
  decision_api_key="$(resolve_value DECISION_API_KEY "${local_env}")"
  decision_model="$(resolve_value DECISION_MODEL "${local_env}")"
  weights_repo="$(resolve_value DECISION_WEIGHTS_REPO "${local_env}")"
  weights_quant="$(resolve_value DECISION_WEIGHTS_QUANT "${local_env}")"
  validate_port "${decision_port}"

  probe_file="${work}/${host}.probe"
  report="${work}/${host}.report"
  stderr_file="${work}/${host}.err"
  probe_script >"${probe_file}"
  payload="$(base64 <"${probe_file}" | tr -d '\n')"

  phase "probing ${target} over ssh"
  ssh_rc=0
  ssh_out="$(ssh_ferry "${target}" "${payload}" "${probe_cap}" 2>"${stderr_file}")" ||
    ssh_rc=$?

  if [ "${ssh_rc}" = "124" ] || [ "${ssh_rc}" = "143" ]; then
    reason="ssh to ${host} was cut off after ${probe_cap}s (timeout(1) guard)"
  elif [ "${ssh_rc}" != "0" ]; then
    probe_err="$(cat "${stderr_file}" 2>/dev/null || true)"
    reason="$(first_line "${probe_err}")"
    [ -n "${reason}" ] || reason="ssh to ${host} returned ${ssh_rc} and printed nothing"
  elif ! printf '%s\n' "${ssh_out}" | tail -n 1 | grep -qx report_end; then
    # A session that opened and answered is not the same thing as a report: a
    # host that prints a banner would otherwise be read as "every prerequisite
    # is missing". The probe's own terminator has to be the last line.
    reason="$(first_line "${ssh_out}")"
    [ -n "${reason}" ] || reason="ssh to ${host} answered but did not produce a probe report"
  else
    reason=""
    printf '%s\n' "${ssh_out}" >"${report}"
  fi

  if [ -n "${reason}" ]; then
    warn "could not read facts over ssh for ${host} (${reason}) - no box check ran for it"
    if [ -n "${apply}" ]; then
      # Nothing was measured, so writing blind would leave this box on settings
      # no run ever checked. That is a failure to act, not a clean run.
      fail_item "--apply refused for ${host}: nothing could be read over ssh, so its settings were not written (check --user/--port or DECISION_SSH_USER)"
      hosts_failed=$((hosts_failed + 1))
    fi
    continue
  fi

  # The port probe is dialled from the workstation, not through ssh: the box may
  # expose the port straight to the LAN, and a probe that had to open an ssh
  # session first would report a healthy server as unreachable.
  phase "probing http://${host}:${decision_port}/v1/models"
  models_body="$(http_probe "${http_cap}" "http://${host}:${decision_port}/v1/models" "${decision_api_key}")"

  weights_state="$(fact_get "${report}" weights unmeasured)"
  image_state="$(fact_get "${report}" image unmeasured)"
  unit_state="$(fact_get "${report}" unit_present unmeasured)"
  unit_active="$(fact_get "${report}" unit_active "")"

  case "${weights_state}" in
    present)
      ok "weights are present at ${box_weights_dir} on ${host} (the unit mounts them read-only)"
      ;;
    missing)
      warn "no weights at ${box_weights_dir} on ${host} - fetch ${weights_repo} at ${weights_quant} into that directory, then re-run"
      ;;
    *)
      warn "weights state is unmeasured on ${host}"
      ;;
  esac
  case "${image_state}" in
    present)
      ok "the image ${decision_image} is present on ${host}"
      ;;
    missing)
      warn "the image ${decision_image} is not on ${host} - pull it there, then re-run (this script never pulls)"
      ;;
    *)
      warn "image state is unmeasured on ${host} (no docker on PATH there)"
      ;;
  esac
  case "${unit_state}" in
    present)
      ok "the unit ${decision_unit}.service is present on ${host}"
      ;;
    absent)
      warn "the unit ${decision_unit}.service is not on ${host} - --apply writes it under ${box_unit_dir}/"
      ;;
    *)
      warn "unit state is unmeasured on ${host}"
      ;;
  esac
  if [ -n "${models_body}" ]; then
    ok "the server answers on port ${decision_port} of ${host}"
  else
    warn "nothing answers on port ${decision_port} of ${host} - the unit is not serving there yet"
  fi

  # The API key resolves like every other value but is never printed: a secret
  # stays data, and the check lines above already name the key's source.
  note "this run's values: DECISION_PORT=${decision_port} DECISION_MODEL=${decision_model} DECISION_WEIGHTS_REPO=${weights_repo} DECISION_WEIGHTS_QUANT=${weights_quant} (the API key resolves but is not printed)"

  if [ -z "${apply}" ]; then
    continue
  fi

  # --apply: the local per-host override first, then the unit on the box. The
  # file records the values THIS run resolved, so it always agrees with what
  # the unit was last deployed with.
  candidate="${work}/${host}.env"
  {
    printf '%s\n' \
      "# Generated by bazelisk run //scripts:decision-deploy -- --apply: the per-host" \
      "# override for one Nemotron 3.5 Decision box. Every key below is optional; the" \
      "# shipped defaults are the decision_keys= block scripts/decision-deploy.sh" \
      "# carries, and DECISION_CFG_<NAME> in the process environment outranks this" \
      "# file for one run. The weights the keys name are fetched by the operator" \
      "# into the weights directory the unit mounts, never by this script."
    printf 'DECISION_PORT=%s\n' "${decision_port}"
    printf 'DECISION_API_KEY=%s\n' "${decision_api_key}"
    printf 'DECISION_MODEL=%s\n' "${decision_model}"
    printf 'DECISION_WEIGHTS_REPO=%s\n' "${weights_repo}"
    printf 'DECISION_WEIGHTS_QUANT=%s\n' "${weights_quant}"
    printf '\n'
  } >"${candidate}"

  if [ ! -f "${local_env}" ]; then
    mkdir -p decision
    if cp "${candidate}" "${local_env}"; then
      log "  changed: ${local_env} (written; the input to the next run's value resolution)"
    else
      fail_item "--apply refused for ${host}: ${local_env} could not be written"
      hosts_failed=$((hosts_failed + 1))
    fi
  elif cmp -s "${candidate}" "${local_env}"; then
    log "  note: ${local_env} already holds these values (unchanged)"
  else
    if cp "${candidate}" "${local_env}"; then
      log "  changed: ${local_env} (rewritten with this run's values)"
    else
      fail_item "--apply refused for ${host}: ${local_env} could not be rewritten"
      hosts_failed=$((hosts_failed + 1))
    fi
  fi

  phase "writing ${decision_unit}.service on ${target}"
  apply_file="${work}/${host}.apply"
  unit_text "${decision_port}" "${decision_api_key}" "${decision_model}" |
    apply_payload >"${apply_file}"
  apply_rc=0
  ssh_ferry "${target}" "$(base64 <"${apply_file}" | tr -d '\n')" "${restart_cap}" >/dev/null 2>&1 ||
    apply_rc=$?
  if [ "${apply_rc}" != 0 ]; then
    fail_item "--apply could not write ${decision_unit}.service on ${host} (exit ${apply_rc})"
    hosts_failed=$((hosts_failed + 1))
    continue
  fi
  log "  changed: ${decision_unit}.service on ${host} (written under ${box_unit_dir}/; systemd reloaded where systemctl exists)"

  # A cold unit is never started here, so there is nothing to reconfigure on a
  # box whose unit is not running: --restart only ever restarts what is already
  # up, and the note below is the whole of what it says about a cold box.
  if [ -n "${restart}" ]; then
    if [ "${unit_active}" = active ]; then
      phase "restarting ${decision_unit} on ${target} (it is already running)"
      restart_payload="$(printf '%s' "systemctl --user restart ${decision_unit}" | base64 | tr -d '\n')"
      restart_rc=0
      restart_out="$(ssh_ferry "${target}" "${restart_payload}" "${restart_cap}")" || restart_rc=$?
      if [ "${restart_rc}" != 0 ]; then
        fail_item "--restart could not restart ${decision_unit} on ${host} (exit ${restart_rc})"
        printf '%s\n' "${restart_out}"
        hosts_failed=$((hosts_failed + 1))
      else
        ok "the unit restart answered - ${host} is serving again"
      fi
    else
      note "nothing was restarted on ${host}: the unit is ${unit_active:-not running}, and a cold unit is never started here - start it on the box, then re-run with --restart"
    fi
  fi
done

log ""
summary

if [ -n "${apply}" ] && [ "${hosts_failed}" != 0 ]; then
  exit 1
fi
exit 0
