#!/usr/bin/env bash
# spark-configure.sh - assert the per-Spark setup of the Qwen4 TensorFold fleet and,
# with --apply, write the per-host override file that keeps the three boxes identical.
#
# Usage:
#   bazelisk run //scripts:spark-configure                          # assert-only, the fleet named in .env
#   bazelisk run //scripts:spark-configure -- spark-1.lan           # assert-only, one host
#   bazelisk run //scripts:spark-configure -- --json spark-1.lan    # one JSON object per host
#   bazelisk run //scripts:spark-configure -- --apply 192.168.64.10 # write sparks/192.168.64.10.env
#   bazelisk run //scripts:spark-configure -- --apply --restart <host> # and restart a RUNNING server
#   SPARK_CFG_PARALLEL=4 bazelisk run //scripts:spark-configure -- --apply <host>
#
# With no host arguments the fleet named in .env is used — the SPARKn_HOST keys and the
# host parts of the SPARKn_OPENAI_URL keys — falling back to the placeholder trio
# spark-1.lan spark-2.lan spark-3.lan, whose names do not resolve. Pass real hostnames
# or IPs, or set SPARK_HOSTS="host1 host2 ..." in the process environment, to override.
#
# WHY one override file per host: three boxes behind one `agent` model group must stay
# identical in everything that affects outputs - same parallel stream count, same
# context length, same served model - because a box that differs answers with a
# degraded or wrong completion rather than an error, and the proxy happily keeps
# handing it requests - pinned workspaces stay glued to their box and least-busy
# still hands a drifted box new sessions. Each Spark runs the engine natively under
# the systemd user unit qwen4-tensorfold (no docker, no recipe clone), serving from
# the serve dir ~/qwen4/tensorfold/serve-fast-plus in the operator's home and
# reading its settings from a .env file in that dir, so one generated file per
# host is the whole mechanism: an unchanged file costs nothing, and a changed one
# takes effect when the unit next restarts, which --restart issues through systemctl.
#
# The generated file is a per-host override file, NOT a copy of any fleet recipe:
# the serve dir on the Spark stays pristine, so a fleet-wide change has to land as
# the file this script writes, and no change can silently rewrite one box's stream
# count behind the fleet's back.
#
# Values come from process env SPARK_CFG_<NAME> (process environment only — the
# repo-root .env is read only to name the default HOST list, never for values) or
# from an existing sparks/<host>.env, which is this script's own output.
#
# No interactive prompts and no reboots: assert-only is the default mode, --apply
# writes, and --restart (which implies --apply) only ever restarts a server that is
# ALREADY running, through its systemd user unit. A cold server is never started,
# and a box that may be mid-stream gets no blind start from this script: a
# `systemctl --user start` there is not a reviewable action, which is the same rule
# the rest of this stack follows.
#
# Exit: 0 when every host is ready or skipped - unreachable, no serve dir and no
# ssh credentials are "not yet" states, not errors; 1 when --apply was attempted and
# something failed (write refused, no unit to restart with, restart failed) or a
# host could not be checked at all, because leaving one box on other settings than its
# peers is the drift this script exists to prevent.
# ## spark-configure.sh — assert, and with --apply write, the Spark fleet config

# shellcheck disable=SC2016 # usage() prints the header block above, where $SPARK_HOSTS
# and $HOME are literal text in this script's own comments, not expansions.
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
usage() { sed -n '2,27p' "$0"; }

set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=lib/spark.sh disable=SC1091
source "${SELF_DIR}/lib/spark.sh" # sources scripts/lib/common.sh
# A leftover JSON_MODE in the environment would hide the human output before
# --json is ever parsed; --json below is the only thing that sets it.
unset JSON_MODE

# The default fleet comes from the checkout's .env and this script's own output is
# sparks/<host>.env, so the checkout is resolved before either is touched:
# `bazelisk run` executes the runfiles copy, where .env is absent (the fleet would
# fall back to the placeholder trio) and an --apply write would land in a tree
# Bazel recreates, leaving the checkout looking untouched.
ROOT_DIR="$(resolve_checkout "${SELF_DIR}")" || exit 5
cd "${ROOT_DIR}"

# The per-box stream figure is asked of the recipe rather than ranged here:
# scripts/lib/spark_recipe.sh is the one reader of the keys="PARALLEL=<n> ..." line
# below, and scripts/subagent-check.sh and scripts/spark-verify.sh source the same file,
# so a recipe change moves every verdict with it. The three globals that reader uses are
# set before the source, because the lib defines none of its own: SPARK_RECIPE lets a run
# reach the recipe under another path, REPO_ROOT_RESOLVED is where this checkout's own
# recipe sits, and DEFAULT_PARALLEL answers only a run that cannot reach that recipe at
# all -- the same figure its three sibling CLIs answer with, never a verdict of its own.
REPO_ROOT_RESOLVED="${ROOT_DIR}"
SPARK_RECIPE="${SPARK_RECIPE:-${REPO_ROOT_RESOLVED}/scripts/spark-configure.sh}"
DEFAULT_PARALLEL=8
SPARK_RECIPE_LIB=""
for recipe_lib_candidate in \
  "${REPO_ROOT_RESOLVED}/scripts/lib/spark_recipe.sh" \
  "${SELF_DIR}/lib/spark_recipe.sh"; do
  if [ -f "${recipe_lib_candidate}" ]; then
    SPARK_RECIPE_LIB="${recipe_lib_candidate}"
    break
  fi
done
if [ -z "${SPARK_RECIPE_LIB}" ]; then
  printf 'error: spark-configure cannot run without its helpers: no scripts/lib/spark_recipe.sh above\n' >&2
  exit 1
fi
# shellcheck source=/dev/null
source "${SPARK_RECIPE_LIB}"

# The DEFAULT_PARALLEL set above is the last resort and nothing more: it is a copy of
# the PARALLEL= in this script's own keys= line further down, and it speaks only for a
# run that cannot read that recipe at all. Everywhere else the figure is the recipe's
# own, filled in below, so a retune that forgets this copy cannot leave a verdict here
# pricing a fleet against a per-box ceiling no box was ever given. The two are pinned
# to each other by tests/bats/spark-configure.bats, which reads the keys= line through
# the same recipe_parallel the verdicts use and convicts a copy a bump left behind.
#
# @function derive_default_parallel
# Overwrite the last-resort per-box figure with the PARALLEL the recipe actually
# states, so the literal above is only ever what an unreadable recipe answers with.
# The recipe is asked through recipe_parallel with the fallback pinned to 0 -- a figure
# no keys= line can carry -- which is how this tells "the recipe states 3" apart from
# "there was no recipe to read": the second answer leaves the literal alone instead of
# mistaking an unreadable recipe for a box that serves no streams at all.
# Globals:
#   DEFAULT_PARALLEL, SPARK_RECIPE, REPO_ROOT_RESOLVED, recipe_parallel
# Arguments:
#   None
# Outputs:
#   Sets DEFAULT_PARALLEL when the recipe states a figure; prints nothing
# Returns:
#   0, always
derive_default_parallel() {
  local probe="" saved="${DEFAULT_PARALLEL}"
  DEFAULT_PARALLEL=0
  probe="$(recipe_parallel)"
  DEFAULT_PARALLEL="${saved}"
  [[ ${probe} =~ ^[1-9][0-9]*$ ]] || return 0
  DEFAULT_PARALLEL="${probe}"
}
derive_default_parallel

# The seven settings this script owns. The defaults are the fleet's own and stay as
# shipped in the keys= line below - the one copy recipe_parallel in
# scripts/lib/spark_recipe.sh reads (a lower PARALLEL is the escape hatch for a box
# ALSO running other GPU work). SERVE_DIR is where the unit reads its .env from, and
# UNIT is the systemd user unit that serves it; this script neither installs the unit
# nor fetches the weights, it only asserts and, with --apply, writes that .env. PORT
# is also the port the two HTTP probes below dial, so a host that runs its server
# elsewhere is checked against its own setting, not against 8888.
keys="PARALLEL=8 CONTEXT=262144 PORT=8888 PROFILE=fast-plus \
SERVED_NAME=qwen4-35b-a3b-nvfp4 SERVE_DIR='$HOME/qwen4/tensorfold/serve-fast-plus' \
UNIT=qwen4-tensorfold"

apply=""
restart=""
ssh_user="${SPARK_SSH_USER:-${LOGNAME:-}}"
ssh_port=22
timeout_s=120
probe_cap=15
http_cap=8
unit="qwen4-tensorfold"
serve_dir='${HOME}/qwen4/tensorfold/serve-fast-plus'
model_id="qwen4-35b-a3b-nvfp4"

# The unit and the serve dir live on each Spark under the operator's home, and this
# script neither installs the unit nor fetches the weights: it asserts, and with
# --apply writes the .env file in that dir that the unit reads on every start.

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
      --json)
        JSON_MODE=1
        shift
        ;;
      --dry-run)
        apply=""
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
        timeout_s="$2"
        shift 2
        ;;
      -h | --help)
        usage
        exit 0
        ;;
      -*)
        die "unknown option '$1' — usage: bazelisk run //scripts:spark-configure -- [options] [host ...] (see --help)"
        ;;
      *)
        hosts+=("$1")
        shift
        ;;
    esac
  done
fi

if [ "${#hosts[@]}" -eq 0 ]; then
  if [ -n "${SPARK_HOSTS:-}" ]; then
    # Word-splitting is the point here: SPARK_HOSTS is a space-separated list in the
    # process environment, and a stray glob in it cannot name a host anyway.
    for host in ${SPARK_HOSTS}; do
      hosts+=("${host}")
    done
  else
    # No host list from the caller: check the fleet this checkout already points at.
    # The SPARKn_HOST keys in .env name its addresses as far as the stack is
    # concerned — docker-compose.yml composes every Spark URL from them, so the
    # LiteLLM deployments, the dashboard cards and these probes all read the
    # same three names. The host part of each SPARKn_OPENAI_URL key (scheme and port
    # stripped, deduplicated) joins them, which is how a .env that names a box only in
    # a URL still gets it checked.
    # A .env left on the shipped spark-<n>.lan placeholders still checks the
    # placeholder trio, whose names do not resolve — checked and skipped as a
    # "not yet" state, exactly as before.
    derived_hosts=""
    if [ -f .env ]; then
      for key in SPARK1_HOST SPARK2_HOST SPARK3_HOST \
        SPARK1_OPENAI_URL SPARK2_OPENAI_URL SPARK3_OPENAI_URL; do
        url="$(sed -n "s|^${key}=||p" .env 2>/dev/null | tail -n 1 | sed -E 's|^"(.*)"$|\1|; s|^'\''(.*)'\''$|\1|' | tr -d ' \r' || true)"
        [ -n "${url}" ] || continue
        host="$(printf '%s' "${url}" | sed -E 's|^https?://||; s|[:/].*$||')"
        case "${host}" in '' | *[!A-Za-z0-9.-]*) continue ;; esac
        case " ${derived_hosts} " in *" ${host} "*) continue ;; esac
        derived_hosts="${derived_hosts} ${host}"
      done
    fi
    if [ -n "${derived_hosts}" ]; then
      log "note: no host given and SPARK_HOSTS is not set — checking the hosts named by the SPARKn_HOST keys (and any SPARKn_OPENAI_URL) in .env:${derived_hosts}"
      for host in ${derived_hosts}; do
        hosts+=("${host}")
      done
    else
      log 'note: no host given and SPARK_HOSTS is not set, and no SPARKn_OPENAI_URL key in .env names a host — checking the placeholder trio spark-1.lan spark-2.lan spark-3.lan, which .env.sample ships as the value of SPARKn_HOST. Those names do not resolve: pass your real Spark hostnames or IPs, or set SPARK_HOSTS="host1 host2 ..." in the environment.'
      hosts=("spark-1.lan" "spark-2.lan" "spark-3.lan")
    fi
  fi
fi

command -v ssh >/dev/null 2>&1 ||
  skip "skipped: ssh is not on PATH, so no Spark can be inspected or configured"

# timeout(1) is optional here, unlike in push-template.sh where its absence is a
# reason to skip: an uncapped ssh or curl to a black-holed address hangs until the
# operating system gives up, so every probe and remote command below is capped.
if command -v timeout >/dev/null 2>&1; then
  has_timeout=1
  probe_tool=(timeout "${http_cap}" curl -fsS -m 5)
else
  log "note: timeout(1) is not available — the probes below run uncapped, so a host that drops packets can stall this run until the operating system times it out"
  has_timeout=""
  probe_tool=(curl -fsS -m 5)
fi

# One scratch directory per run, for the per-host probe script and its response.
# Neither script nor response is ever a shell argument: each host gets its own pair of
# files under this directory, and the repo-root .env is read above only to name the
# default host list — never written, and never read for config values.
work="$(mktemp -d 2>/dev/null || true)"
[ -n "${work}" ] || die "could not create a scratch directory for the probe scripts"
trap 'rm -f "${work}"/*' EXIT

# One ssh target per host, and one remote script per target. -n keeps ssh from
# stealing this script's stdin, -o BatchMode=yes and -o StrictHostKeyChecking=accept-new
# are what keep a run non-interactive: an unknown host key or a key passphrase would
# otherwise block until the cap below instead of failing, and a blocked probe loop is
# how a fleet check turns into a 40-minute one.
# @function ssh_run
# Run one remote command over ssh, capped when timeout(1) exists.
# Globals:
#   has_timeout, timeout_s, ssh_port
# Arguments:
#   $1 - user@host; $2 - remote command; $3 - cap seconds, optional
# Outputs:
#   The remote command's stdout and stderr
# Returns:
#   ssh's status, or 124 when timeout cuts it off
ssh_run() {
  # $1 = user@host, $2 = the remote command, $3 = optional wall-clock cap in seconds.
  # timeout(1) takes the duration and the command as separate argv words, which is why
  # the cap is a quoted argument here and an array element in probe_tool above.
  if [ -n "${has_timeout}" ]; then
    timeout "${3:-${timeout_s}}" ssh -n -o BatchMode=yes -o StrictHostKeyChecking=accept-new \
      -o ConnectTimeout=10 -p "${ssh_port}" -- "$1" "$2"
  else
    ssh -n -o BatchMode=yes -o StrictHostKeyChecking=accept-new \
      -o ConnectTimeout=10 -p "${ssh_port}" -- "$1" "$2"
  fi
}

# @function first_line
# Print the first non-blank line of a block of text.
# Globals:
#   None
# Arguments:
#   $1 - text, which may be empty or all blank
# Outputs:
#   That line, or nothing; an all-blank input does not abort the caller
# Returns:
#   0
first_line() {
  # $1 = text; print its first non-blank line, so a remote tool's own complaint can be
  # quoted without dumping its whole output into this script's output. The `|| true` is
  # load-bearing: pipefail makes an all-blank input (grep exits 1) abort the caller,
  # and that caller is an assignment under `set -e`.
  printf '%s\n' "$1" | grep -v '^[[:space:]]*$' | sed -n '1p' || true
}

# want_value: the value this fleet wants for key $1 on this host, from the per-host
# override file this script wrote on an earlier run when there is one (that is why a
# second --apply stays silent), else from process env SPARK_CFG_<NAME>, else the
# default in $keys. The repo-root .env is none of those sources (it is read above
# only to name the default host list, never for values like these).
# @function want_value
# Print the fleet's desired value for one key on one host.
# Globals:
#   keys, SPARK_CFG_<KEY>
# Arguments:
#   $1 - key; $2 - per-host override file, optional
# Outputs:
#   The value from the override file, else SPARK_CFG_<KEY>, else keys
# Returns:
#   0
want_value() {
  # $1 = key, $2 = per-host override file (may be missing)
  local key="$1" file="${2:-}" value="" entry
  if [ -n "${file}" ] && [ -f "${file}" ]; then
    value="$(sed -n "s|^${key}=||p" "${file}" | tail -n 1)"
  fi
  if [ -z "${value}" ]; then
    # Indirect expansion, never `eval`: the key name is data, and a name that came
    # from a file must not be able to execute something by being pasted into a shell.
    local indirect="SPARK_CFG_${key}"
    value="${!indirect:-}"
  fi
  if [ -z "${value}" ]; then
    # shellcheck disable=SC2086 # $keys is this script's own literal default list,
    # assembled above with no whitespace inside any entry, so splitting it cannot
    # lose or merge a key.
    for entry in $keys; do
      if [ "${entry%%=*}" = "${key}" ]; then
        value="${entry#*=}"
        break
      fi
    done
  fi
  printf '%s' "${value}"
}

# live_value: what this box actually runs with for key $1 - the environment the
# running engine was started with first, then the .env in the serve dir, because
# the engine's environment is what the unit read the last time it started. $2 is the
# per-host probe response, one key=value line per fact.
# @function live_value
# Print the value a probed host is actually running for one key.
# Globals:
#   None
# Arguments:
#   $1 - key; $2 - probe report file
# Outputs:
#   The inspect value, else the recipe value, else nothing
# Returns:
#   0
live_value() {
  local key="$1" report="$2" value="" source
  for source in inspect recipe; do
    value="$(sed -n "s|^${source}\.${key}=||p" "${report}" | tail -n 1)"
    if [ -n "${value}" ] && [ "${value}" != NOTSET ]; then
      break
    fi
  done
  printf '%s' "${value}"
}

# probe_script: the remote half, one ssh round trip. It travels to the Spark base64
# encoded inside the ssh command string, because a heredoc on ssh's stdin would end
# the session's stdin instead of becoming the script's stdin, and a single base64 blob
# cannot break out of the quoting around the printf that carries it. Running it
# through `sh -c` rather than a login shell keeps the environment sshd inherited from
# the system: the unit's state and the serve dir are facts the box's own user sees,
# and a box that never got the install answers missing for every one of them. One
# key=value line per fact, and
# `report_end` on its own line ends the report, so a truncated or hostile response
# stops the reader instead of poisoning the checks that read it.
# @function probe_script
# Print the remote probe script that one ssh round trip will run.
# Globals:
#   None
# Arguments:
#   None
# Outputs:
#   The script text on stdout
# Returns:
#   0
probe_script() {
  cat "scripts/lib/probes/spark-configure.sh"
}

# report_get: the value the probe script recorded for key $1 in report file $2, or
# $3 when the file, the key or the value is missing. Read with sed and never
# sourced: a truncated or hostile answer must not be able to name a variable and
# supply the command that fills it (see the note above probe_script).
# @function report_get
# Read one key from a key=value report. Empty and NOTSET use the fallback.
# Globals:
#   None
# Arguments:
#   $1 - key; $2 - report file; $3 - fallback, optional
# Outputs:
#   The value or the fallback
# Returns:
#   0
report_get() {
  local value=""
  if [ -s "$2" ]; then
    value="$(sed -n "s|^${1}=||p" "$2" | tail -n 1)"
  fi
  case "${value}" in
    '' | NOTSET) printf '%s' "${3:-}" ;;
    *) printf '%s' "${value}" ;;
  esac
}

# @function parallel_drift_note
# Compare the PARALLEL one live box runs with the figure the recipe states for that box,
# and say so when the two disagree. The ceiling is asked of the recipe, not ranged here:
# the case this replaces carried '' | NOTSET | [1-5], which restated the shipped default
# as a range and so reported a box legitimately retuned above it as though it were still
# sitting at that default. recipe_parallel in scripts/lib/spark_recipe.sh is the one home
# of the figure. Three states stay quiet: a box that states no PARALLEL at all runs
# the engine's own default, so there is nothing to compare; and a recipe no run can reach
# answers DEFAULT_PARALLEL, which is what this run assumed rather than what the fleet
# agreed to, told apart here by asking recipe_parallel with the fallback set to a figure
# no recipe line can carry. Anything else that is not at or below the recipe's own figure
# earns the note, including a value that is not a number at all.
# Globals:
#   DEFAULT_PARALLEL, recipe_parallel
# Arguments:
#   $1 - the PARALLEL the live server runs with, as the report states it
# Outputs:
#   The note via log when that figure is not the recipe's own
# Returns:
#   0, always
parallel_drift_note() {
  local live="${1:-}" probe="" saved="${DEFAULT_PARALLEL:-}"
  case "${live}" in
    '' | NOTSET) return 0 ;;
  esac
  DEFAULT_PARALLEL=0
  probe="$(recipe_parallel)"
  DEFAULT_PARALLEL="${saved}"
  [ "${probe}" != "0" ] || return 0
  if [[ ${live} =~ ^[1-9][0-9]*$ ]] && [ "${live}" -le "${probe}" ]; then
    return 0
  fi
  log "  note: PARALLEL=${live} is above the recipe default the keys= line above states - the escape hatch for a box ALSO running other GPU work is a lower PARALLEL, and nothing above the recipe default is supported (see docs/litellm-routing.md)"
}

log "spark-configure: fleet config check for ${#hosts[@]} host(s) — read-only; add --apply to write"
if [ -n "${apply}" ]; then
  log "note: --apply is set, so sparks/<host>.env and the per-host .env on the Spark may be rewritten (no key this script writes holds a secret: the api_key for the model group lives in LiteLLM's environment, not on a Spark)"
fi

hosts_checked=0
hosts_ready=0
hosts_skipped=0
hosts_failed=0

for host in ${hosts[@]+"${hosts[@]}"}; do
  # section/phase go through log, so --json keeps them on stderr and stdout stays
  # one JSON object per line, with no blank line between them.
  section "host ${host}"
  hosts_checked=$((hosts_checked + 1))

  probe="${work}/${host}.probe"
  report="${work}/${host}.report"
  stderr_file="${work}/${host}.err"
  models="${work}/${host}.models"
  local_env="sparks/${host}.env"
  target="${host}"
  if [ -n "${ssh_user}" ]; then
    target="${ssh_user}@${host}"
  fi

  server_port="$(want_value PORT "${local_env}")"

  # The two HTTP probes are dialled from the workstation and not through ssh: a
  # Spark may expose :8888 straight to the LAN, and a probe that had to open an ssh
  # session first would report a healthy server as unreachable. Each one is capped
  # twice over — timeout(1) around a curl that carries its own -m — because a
  # black-holed address must not be able to stall this loop (see probe_tool above).
  phase "probing http://${host}:${server_port}"
  "${probe_tool[@]}" "http://${host}:${server_port}/v1/models" >"${models}" 2>/dev/null || true
  health="$(probe_http "${http_cap}" "http://${host}:${server_port}/health")"

  # ── the remote half: one flat script, one ssh round trip ────────────────────
  # probe_script below emits the whole remote body as ONE flat sh script into
  # ${probe}: the two per-host assignments first, then the probe itself. Nothing in
  # it is assembled by nesting a command substitution inside another one, so the
  # file is checkable with `bash -n`/shellcheck here before it ever travels, and
  # what travels is exactly that file, base64'd into one single-quoted ssh
  # argument. base64's alphabet holds no quote and no space, so the payload cannot
  # close the printf that carries it, and ssh's stdin stays untouched.

  # The serve dir goes out in double quotes, not single: the default holds a literal
  # $HOME, which has to expand ON THE SPARK. Single-quoted it would arrive as those six
  # characters and every box would read as "no serve dir".
  {
    printf '%s\n' "UNIT=\"${unit}\"" "SERVE_DIR=\"${serve_dir}\""
    probe_script
  } >"${probe}"
  payload="$(base64 <"${probe}" | tr -d '\n')"

  phase "probing ${target} over ssh"
  ssh_rc=0
  ssh_out="$(ssh_run "${target}" "printf '%s' '${payload}' | base64 -d | sh" "${probe_cap}" 2>"${stderr_file}")" ||
    ssh_rc=$?

  if [ "${ssh_rc}" = "124" ] || [ "${ssh_rc}" = "143" ]; then
    reason="ssh to ${host} was cut off after ${probe_cap}s (timeout(1) guard)"
  elif [ "${ssh_rc}" != "0" ]; then
    probe_err="$(cat "${stderr_file}" 2>/dev/null || true)"
    reason="$(first_line "${probe_err}")"
    [ -n "${reason}" ] || reason="ssh to ${host} returned ${ssh_rc} and printed nothing"
  elif ! printf '%s\n' "${ssh_out}" | tail -n 1 | grep -qx report_end; then
    # A session that opened and answered is not the same thing as a report: a host
    # that prints a banner, or a shell that prints an error, would otherwise be read
    # as "every prerequisite is missing". The probe's own terminator has to be the
    # last line, so an answer cut off mid-way counts as nothing having been measured.
    reason="$(first_line "${ssh_out}")"
    [ -n "${reason}" ] || reason="ssh to ${host} answered but did not produce a probe report"
  else
    reason=""
    printf '%s\n' "${ssh_out}" >"${report}"
  fi

  # Everything past here reads ${report} instead of dialling the box a second time.
  # A host with no report gets "unmeasured" in every field and prints the reason
  # instead of the checks, because "the unit is not active" said about a box that was
  # never reached is a statement about this run, not about that box.
  if [ -z "${reason}" ]; then
    unit_active="$(report_get unit_active "${report}" unmeasured)"
    engine_alive="$(report_get engine_alive "${report}" unmeasured)"
    serve_state="$(report_get serve_dir "${report}" unmeasured)"
    dri="$(report_get dri "${report}" unmeasured)"
    disk_gib="$(report_get disk_free_gib "${report}" 0)"
    mem_gib="$(report_get mem_free_gib "${report}" 0)"

    # The two figures the engine needs before it can serve at all: ~160 GB free
    # disk (weights plus headroom) and ~103 GiB free memory (its startup estimate is
    # ~102.5 GiB of a 128 GB unified-memory machine).
    disk_enough="$(awk -v g="${disk_gib}" 'BEGIN { print (g + 0 >= 160) ? 1 : 0 }')"
    mem_enough="$(awk -v g="${mem_gib}" 'BEGIN { print (g + 0 >= 103) ? 1 : 0 }')"
    if [ "${disk_enough}" = 1 ]; then disk_ok=ok; else disk_ok=""; fi
    if [ "${mem_enough}" = 1 ]; then mem_ok=ok; else mem_ok=""; fi

    # The three facts the engine needs, from the same report, in the order the box
    # itself reports them: the serve dir with the unit's .env in it, the unit
    # active, and the engine alive on the port. Then the two box checks this
    # script owns, free disk and free memory, which are a check on the box, not a
    # promise from this script - the engine enforces its own numbers when it starts.
    # None of them is fatal: this script reports and, with --apply, writes. It does
    # not decide to reformat a disk, and it never starts a cold server.
    missing_prereq=""
    case "${serve_state}" in
      present)
        log "  ok: serve dir ${serve_dir} is in place"
        ;;
      unmeasured)
        ;;
      *)
        log "  warn: no serve dir at ${serve_dir} - the unit and its .env live there, and nothing here can be written until they do"
        missing_prereq="${missing_prereq}${missing_prereq:+, }serve-dir"
        ;;
    esac
    case "${unit_active}" in
      active)
        log "  ok: unit ${unit} is active"
        ;;
      unmeasured)
        ;;
      *)
        log "  warn: unit ${unit} is ${unit_active} on this box - start it on the Spark, then re-run"
        missing_prereq="${missing_prereq}${missing_prereq:+, }unit"
        ;;
    esac
    case "${engine_alive}" in
      present)
        log "  ok: the engine answers on port ${server_port}"
        ;;
      unmeasured)
        ;;
      missing)
        log "  warn: the engine is not alive on port ${server_port}; the unit is up, but the server it runs has not answered its startup probe"
        ;;
    esac
    if [ "${disk_ok}" = ok ]; then
      log "  ok: ${disk_gib} GiB free on / (the engine needs ~160 GB: the weights plus headroom)"
    else
      log "  warn: ${disk_gib} GiB free on / - below the ~160 GB the weights plus headroom need; free space on the Spark, then re-run"
      missing_prereq="${missing_prereq}${missing_prereq:+, }disk"
    fi
    if [ "${mem_ok}" = ok ]; then
      log "  ok: ${mem_gib} GiB of memory available (the engine's startup estimate needs ~103 GiB free, and a second workload on the same box eats into that)"
    else
      log "  warn: only ${mem_gib} GiB of memory available - the startup estimate is ~102.5 GiB of a 128 GB unified-memory machine, so the server would not come up"
      missing_prereq="${missing_prereq}${missing_prereq:+, }memory"
    fi
    if [ "${dri}" = present ]; then
      log "  ok: /dev/dri present"
    else
      log "  warn: /dev/dri not found - irrelevant to a CUDA Spark, but it is what tells a healthy GPU box from an Arc-style one, so check nvidia-smi yourself if the next lines look thin"
    fi
  else
    unit_active=unmeasured
    engine_alive=unmeasured
    serve_state=unmeasured
    dri=unmeasured
    disk_gib=unmeasured
    mem_gib=unmeasured
    disk_ok=unmeasured
    mem_ok=unmeasured
    missing_prereq=""
  fi

  # The fleet's contract for a fleet check: one comparable fingerprint per box, so a
  # box left on other settings than its two peers shows up in the output instead of
  # only in a diff someone has to think to go and read.
  fingerprint="$(printf '%s\n' "${keys}" | tr ' ' '\n' | sed -n 's|^\([A-Z_0-9]*\)=\(.*\)$|\1=\2|p' |
    tr '\n' ' ')"
  if [ -n "${reason}" ]; then
    # Nothing was compared, so there is no fingerprint to compare and --json must not
    # claim there was one.
    fingerprint=""
  fi

  # max_batch_size is the one parallel fact this script reads off the /health body:
  # the engine reports it, it is set from PARALLEL at start, and the drift block
  # below compares it with the PARALLEL the .env would hold. Everything else on the
  # health body is advisory here; spark-verify.sh is where a box that disagrees with
  # its peers is a failure.
  max_batch_size="$(printf '%s' "${health}" | sed -n 's|.*"max_batch_size": *\([0-9][0-9]*\).*|\1|p')"
  # Read out of the body and compared as a whole id: a substring search would also
  # match a body that serves a differently-spelled model, which is the one case that
  # matters here (see the note in spark-verify.sh's header on ignore_invalid_deployments).
  # ${models} is the FILE the probe wrote, hence cat — the path is not the payload.
  models_body=""
  if [ -s "${models}" ]; then
    models_body="$(cat "${models}")"
  fi
  model_seen="$(printf '%s' "${models_body}" | grep -o '"id" *: *"[^"]*"' | head -n 1 | cut -d'"' -f4 || true)"
  model_served=unmeasured
  if [ "${model_seen}" = "${model_id}" ]; then
    model_served=present
  elif [ -s "${models}" ]; then
    model_served="a model id with different spelling is served (${model_seen:-no id at all})"
  fi

  # The server is running when the unit is active and the engine answers on the
  # port, the two facts the probe reads from the box's own user session. A box
  # that is not running is the one where comparing settings and refusing to
  # write .env matter, because this script never starts a cold server.
  server_running=""
  if [ "${unit_active}" = active ] && [ "${engine_alive}" = present ]; then
    server_running=1
  fi

  if [ -z "${reason}" ] && [ -z "${server_running}" ] && [ "${unit_active}" != unmeasured ]; then
    if [ "${unit_active}" = active ]; then
      reason="the unit is active but the engine is not alive on this box, and a cold server is never started here"
    else
      reason="unit ${unit} is ${unit_active} on this box, and a cold server is never started here"
    fi
  fi

  if [ -n "${JSON_MODE:-}" ]; then
    # --json: one JSON object per host, one line each, for jq or for a dashboard. A
    # check that never ran prints null (see json_value) rather than a plausible 0.
    printf '{"host":"%s","checked":%s,"reason":"%s","model_id":"%s","served":%s,"max_batch_size":%s,"missing_prereq":"%s","config":"%s"}\n' \
      "${host}" \
      "$(json_value "${server_running}")" \
      "$(json_escape "${reason}")" \
      "${model_id}" \
      "$(json_value "${model_served}")" \
      "$(json_value "${max_batch_size}")" \
      "$(json_escape "${missing_prereq}")" \
      "$(json_escape "${fingerprint}")"
  else
    if [ -n "${reason}" ]; then
      printf 'spark-configure: %s - SKIP (%s)\n' "${host}" "$(json_escape "${reason}")"
    fi
    log "  served model id: ${model_served} (max_batch_size: ${max_batch_size:-unmeasured})"
    log "  config: ${fingerprint}"
    log "  unit ${unit} on ${host}: ${unit_active}; serve dir: ${serve_state}; engine: ${engine_alive}"
  fi

  if [ -n "${reason}" ]; then
    hosts_skipped=$((hosts_skipped + 1))
    if [ -n "${apply}" ]; then
      # Nothing was compared, so this box keeps whatever it ran with before — exactly
      # the drift --apply exists to prevent. That is a failure to act, not a clean run.
      hosts_failed=$((hosts_failed + 1))
      log "  error: --apply refused for ${host}: nothing could be read over ssh, so its settings were not compared with the other two hosts (check --user/--port or SPARK_SSH_USER)"
    fi
    continue
  fi
  hosts_ready=$((hosts_ready + 1))

  # Drift: the .env in the serve dir and the environment the running engine was
  # started with, both against the override file this script would write right now.
  drift=""
  while IFS= read -r key; do
    want="$(want_value "${key}" "${local_env}")"
    have="$(live_value "${key}" "${report}")"
    if [ -n "${have}" ] && [ "${have}" != "${want}" ]; then
      drift="${drift}${drift:+; }${key}=${have} (want ${want})"
    fi
  done <<EOF2
$(sed -n 's|^recipe\.[A-Z_0-9]*=.*|\1|p' "${report}")
EOF2

  if [ -n "${drift}" ]; then
    log "  drift: ${drift}"
    if [ -z "${apply}" ]; then
      log "  note: nothing was written (assert-only mode) - add --apply to write ${local_env}"
    fi
  else
    log "  config: the serve dir's .env and the running engine already agree with what this script would write"
  fi

  parallel_now="$(live_value PARALLEL "${report}")"
  parallel_drift_note "${parallel_now}"
  parallel_want="$(want_value PARALLEL "${local_env}")"
  if [ -n "${max_batch_size}" ] && [ "${max_batch_size}" != "${parallel_want}" ]; then
    log "  drift: max_batch_size is ${max_batch_size} but PARALLEL is ${parallel_want}: the engine was not started with the .env this script would write"
  fi

  if [ -z "${apply}" ]; then
    continue
  fi

  # ── --apply ──
  candidate="${work}/${host}.env"
  {
    printf '%s\n' \
      "# Generated by bazelisk run //scripts:spark-configure -- --apply: the per-host" \
      "# override, not a copy of any fleet recipe. Every key below is optional (the" \
      "# unit reads this .env after its own defaults, so an omitted key is not" \
      '# "unset"), and the three Sparks must agree on all of them.' \
      "# PARALLEL's default is the keys= line scripts/spark-configure.sh ships, which" \
      "# recipe_parallel in scripts/lib/spark_recipe.sh reads; a lower PARALLEL is" \
      "# the documented escape hatch for a box ALSO running other GPU work."
    for entry in $keys; do
      printf '%s\n' "${entry}"
    done
    printf '\n'
  } >"${candidate}"

  if [ ! -f "${local_env}" ]; then
    mkdir -p sparks
    if cp "${candidate}" "${local_env}"; then
      log "  changed: ${local_env} (written; gitignored, and the input to spark-verify.sh's drift and readiness checks)"
    else
      log "  error: --apply refused for ${host}: ${local_env} could not be written"
      hosts_failed=$((hosts_failed + 1))
    fi
  elif cmp -s "${candidate}" "${local_env}"; then
    log "  config: ${local_env} already holds the fleet's values (unchanged)"
  else
    if cp "${candidate}" "${local_env}"; then
      log "  changed: ${local_env} (rewritten with the fleet's values)"
    else
      log "  error: --apply refused for ${host}: ${local_env} could not be rewritten"
      hosts_failed=$((hosts_failed + 1))
    fi
  fi

  # A cold server is never started here, so there is nothing to reconfigure on a box
  # that is not serving: writing .env there would only take effect the moment
  # someone starts the unit, with nothing to verify afterwards.
  if [ -z "${server_running}" ]; then
    log "  note: nothing was copied to ${host} (no running server to reconfigure, and this script never starts a cold one) - start the unit on the Spark first, then re-run bazelisk run //scripts:spark-configure -- --apply ${host}"
    continue
  fi
  if [ ! -s "${models}" ] || ! grep -qF "${model_id}" "${models}"; then
    log "  warn: ${host} served no model id under the fleet's spelling over HTTP, so this script cannot tell what the engine was started with; nothing was copied to ${host} (a copied .env the unit reads on the next start would reconfigure a server this run cannot see)"
    continue
  fi

  # One remote copy: the .env in the serve dir is what the unit reads on every
  # start, so the write takes effect at the next restart, which --restart issues.
  if ssh_run "${target}" "cat > \"${serve_dir}/.env\""; then
    log "  changed: ${serve_dir}/.env on ${host} (from ${local_env})"
  else
    log "  error: --apply could not write ${serve_dir}/.env on ${host}"
    hosts_failed=$((hosts_failed + 1))
    continue
  fi

  if [ -n "${restart}" ]; then
    # systemctl prints nothing on success, so the exit code is the answer: non-zero
    # is the host failing, and the ok line below is the two-way check.
    restart_rc=0
    restart_out="$(ssh_run "${target}" "systemctl --user restart qwen4-tensorfold" "${timeout_s}")" || restart_rc=$?
    if [ "${restart_rc}" != 0 ]; then
      log "  error: --apply could not restart the unit (exit ${restart_rc})"
      printf '%s\n' "${restart_out}"
      hosts_failed=$((hosts_failed + 1))
    else
      log "  ok: the unit restart answered - ${host} is serving again"
    fi
  fi
done

if [ "${hosts_checked}" = "${#hosts[@]}" ] && [ "${hosts_skipped}" != "${hosts_checked}" ]; then
  log ""
  log "summary: ${hosts_checked} of ${#hosts[@]} host(s) checked (${hosts_ready} with a server to compare against) and ${hosts_failed} failed — see the lines above (no host was skipped, so no SPARK_HOSTS or SPARK_SSH_USER short-circuit applies)"
elif [ "${hosts_skipped}" = "${hosts_checked}" ]; then
  log ""
  log "summary: no Spark could be reached with these credentials, so nothing was verified"
  log "note: none of the ${#hosts[@]} host(s) answered over ssh — check SPARK_HOSTS (spark-1.lan/2/3 are placeholders, not addresses) and SPARK_SSH_USER, or pass --user/--port; this is a \"not yet\" state, so the exit code stays 0"
fi

if [ -n "${apply}" ] && [ "${hosts_failed}" != 0 ]; then
  exit 1
fi
exit 0
