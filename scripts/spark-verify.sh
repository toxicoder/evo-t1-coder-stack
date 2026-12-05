#!/usr/bin/env bash
# spark-verify.sh — READ-ONLY fleet check for the three Qwen3.8-Flash-Next Sparks. It is
# the other half of scripts/spark-configure.sh: that script asserts the setup and, with
# --apply, writes the per-host override file; this one proves that the fleet still
# agrees with itself and that each box can actually serve at the settings the fleet
# routes to.
#
# Usage:
#   bazelisk run //scripts:spark-verify                              # assert-only, the fleet named in .env
#   bazelisk run //scripts:spark-verify -- spark-1.lan               # assert-only, one host
#   bazelisk run //scripts:spark-verify -- --json                    # one JSON object per host
#   bazelisk run //scripts:spark-verify -- --no-tests <host>         # skip the recipe's own probes
#   bazelisk run //scripts:spark-verify -- --needle <host>            # also run the 195k needle on a busy box
#   bazelisk run //scripts:spark-verify -- --expect-down spark-3.lan  # that box is off on purpose: skip it, do not fail on it
#   bazelisk run //scripts:spark-verify -- --tolerate-unreachable 1   # allow up to N boxes that answer nothing, unnamed
#   VISION=1 bazelisk run //scripts:spark-verify -- <host>            # also run visioncheck.py
#   SPARK_HOSTS="host1 host2" bazelisk run //scripts:spark-verify    # process env; overrides the .env-derived fleet
#
# Callable on its own and callable from bazelisk run //scripts:bootstrap, which runs it with
# --no-tests as its last step. Nothing here writes to a Spark and nothing here starts or
# restarts a server: the only files this creates are sparks/<host>.jsonl inside this
# repo, and the recipe probes below are read-only calls against a server that is already
# running (the four of them still occupy streams, which is why they are opt-out).
#
# WHAT EVERY BOX HAS TO ANSWER, and why the spelling of the first one is a check:
#   1. GET http://<host>:8888/v1/models must answer with EXACTLY the id
#      "Qwen3.8-Flash-Next" — case and hyphens matter. LiteLLM sends the `model` field
#      to the backend verbatim, and LiteLLM v1.102.1 builds its Router with
#      ignore_invalid_deployments forced to True (it is not settable from
#      litellm/config.yaml), so a box whose id is spelled even one character differently
#      is dropped from the `agent` model group at boot and then answers curl perfectly
#      well while the proxy calls it "No deployments available" / "deployment
#      unavailable". A wrong id reads as nothing-wrong-with-the-proxy, so it is a
#      failure here and not a note, and it is why the exact spelling is compared across
#      all three boxes as well as against the one id litellm/config.yaml declares.
#   2. GET :8888/health must be green and must show requests_running capacity for
#      ${parallel_want} streams — the "streams": {..., "max": N} object plus the
#      "requests_running" count. That figure is read off the recipe this fleet's own
#      setup writes (scripts/lib/spark_recipe.sh, recipe_parallel), so a box retuned
#      there moves this check with it; --parallel <n> outranks the recipe for one run.
#   3. With a recipe clone on the box, its own four probes, in this order:
#        scripts/toolcheck.py
#        scripts/needle.py --length 195000   the window proof: a 195k needle only fits a
#                                             server whose real max_model_len is the
#                                             262144-token window the fleet expects, so
#                                             this is what catches a box quietly rebuilt
#                                             with a shorter window. Skipped while the
#                                             box reports requests_running above zero:
#                                             the needle prefills 195k unseen tokens, so
#                                             it evicts every warm prompt state to make
#                                             room and a live conversation pays for it in
#                                             a full re-prefill. Pass --needle to run it
#                                             anyway. The window is still read passively
#                                             every run from the server's own startup
#                                             lines (context_pairs, startup_estimate).
#        scripts/visioncheck.py              only when VISION=1
#        scripts/bench.py --suite --seed 1 --jsonl run.jsonl --clients 1,2,4,5
#      --no-tests skips all four. bazelisk run //scripts:bootstrap passes --no-tests: a 195k
#      prompt plus a 1/2/4/5-client sweep costs minutes per box and would stall a re-run of
#      bootstrap on a box that already works.
#   4. Drift, which is the point of this script: model id, served model, PARALLEL and
#      streams.max, the CONTEXT window, the image tag and the KV dtype are collected for
#      every box that answered and compared with each other. Any key that comes back
#      with two different values is a FAIL (exit 1). A mixed fleet — two boxes on
#      tensorfold/decode-native:0.6.1-cu130 and one on another tag, or one box on the
#      recipe's PARALLEL beside a box on another value -- is exactly what this exists to
#      catch: the three boxes sit behind one
#      `agent` model group whose session pins ride on top of `least-busy` and
#      have no `order:` tier, so a differently-configured box is not shunned:
#      its pinned workspaces keep riding on it and new sessions still land on
#      it, and it answers with a degraded or wrong completion instead of an error.
#
# Unreachable is a verdict, not a note: DOWN. A host that answers nothing on :8888 and
# opens no ssh session -- no DNS entry, no route, no ssh credentials, a box that is
# switched off or mid-reboot -- is a box the proxy is routing around while this run
# prints. It reads as DOWN, it is counted in the summary beside the unreachable total,
# and it fails the run, because a green-looking summary over a dead box is what hid the
# failover. Two escapes name a box an operator took out deliberately, both repeatable:
#   --expect-down <host>          that box is skipped, not failed; it is still probed and
#                                 printed, and it joins nothing in the drift comparison
#   --tolerate-unreachable <N>    allow up to N boxes that answer nothing, unnamed
# One fleet keeps the old "not yet" behaviour and exits 0: a host list that is nothing but
# the shipped spark-<n>.lan placeholders. Those names never resolve, nothing routes to
# them, and no failover is in flight, so an unanswered probe there means "not configured
# yet" and the run says so and stays green. Any other name is an address somebody wrote
# down, and a box behind it that answers nothing is DOWN.
# Exit 1 therefore means one of three things: a box could not be reached and nobody
# accounted for it, or a box that COULD be reached disagrees with the fleet's contract, or
# it disagrees with one of its peers.
#
# The same object is written to sparks/<host>.jsonl, one per host: gitignored
# generated state holding this run's answer, and printed to stdout with --json as well,
# ## spark-verify.sh — check the Spark fleet against the serving contract
# one object per host, for jq or for a dashboard.

set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=lib/spark.sh disable=SC1091
source "${SELF_DIR}/lib/spark.sh" # sources scripts/lib/common.sh
# A leftover JSON_MODE in the environment would hide the human output before
# --json is ever parsed; --json below is the only thing that sets it.
unset JSON_MODE

# The SPARKn_HOST / SPARKn_OPENAI_URL fleet keys come from the checkout's .env and the
# model id from litellm/config.yaml, and the per-host facts land in sparks/<host>.jsonl, so
# the checkout is resolved before any of that is read or written: `bazelisk run`
# runs this from the runfiles tree, where .env is absent (the fleet would fall back
# to the placeholder trio) and a sparks/ write would vanish with the tree.
ROOT_DIR="$(resolve_checkout "${SELF_DIR}")" || exit 5
cd "${ROOT_DIR}"

# The per-box stream figure is read off the recipe that sets it instead of being
# restated here: scripts/lib/spark_recipe.sh is the one reader of that recipe's
# keys="PARALLEL=<n> ..." line, and scripts/subagent-check.sh sources the same file,
# so a recipe change moves both verdicts rather than one. The three globals the reader
# uses are set before the source, because the lib defines none of its own: SPARK_RECIPE
# lets a run reach the recipe under another path, REPO_ROOT_RESOLVED is where this
# checkout's own recipe sits, and DEFAULT_PARALLEL answers only a run that cannot reach
# that recipe at all.
REPO_ROOT_RESOLVED="${ROOT_DIR}"
SPARK_RECIPE="${SPARK_RECIPE:-${REPO_ROOT_RESOLVED}/scripts/spark-configure.sh}"
DEFAULT_PARALLEL=5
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
  printf 'error: spark-verify cannot run without its helpers: no scripts/lib/spark_recipe.sh above\n' >&2
  exit 1
fi
# shellcheck source=/dev/null
source "${SPARK_RECIPE_LIB}"

# The DEFAULT_PARALLEL set above is the last resort and nothing more: it is a copy of
# the PARALLEL= in the keys= line scripts/spark-configure.sh writes with --apply, and it
# speaks only for a run that cannot read that recipe at all. Everywhere else the figure
# is the recipe's own, filled in below, so a retune that forgets this copy cannot leave
# resolve_parallel_want comparing every live box against a per-box ceiling no box was
# ever given. The two are pinned to each other by tests/bats/spark-verify.bats, which
# reads that keys= line through the same recipe_parallel the verdict uses and convicts a
# copy a bump left behind.
#
# @function derive_default_parallel
# Overwrite the last-resort per-box figure with the PARALLEL the recipe actually
# states, so the literal above is only ever what an unreadable recipe answers with. The
# recipe is asked through recipe_parallel with the fallback pinned to 0 -- a figure no
# keys= line can carry -- which is how this tells "the recipe states 3" apart from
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

# The fleet's contract, as facts to CHECK. Nothing here is ever written anywhere: use
# bazelisk run //scripts:spark-configure -- --apply to change what a box actually runs with.
model_id="Qwen3.8-Flash-Next"
# The streams figure is no literal here: it is filled below from the recipe
# (recipe_parallel) unless --parallel outranks that, and DEFAULT_PARALLEL above is what
# answers a run that cannot reach the recipe. Writing it down again would park a second
# copy of the number beside the one the recipe actually pushes onto a box.
parallel_want=""
parallel_from_flag=""
context_want=262144
container="qwen38-flash-next-tf"
recipe_dir='${HOME}/Qwen3.8-Flash-Next-Single-DGX-Spark-TensorFold'

# The six keys this fleet refuses to run mixed. Everything in the list is a fact that
# changes what a box can serve, not a label, which is why a difference is fatal.
drift_keys="model_id_seen served_name parallel streams_max context_length context_pairs container_image kv_dtype spark1_openai spark2_openai spark3_openai"

tests=1
needle_flag=""
# Boxes an operator took out on purpose (--expect-down), and how many unanswered probes
# the run tolerates without being told which (--tolerate-unreachable). Both keep a dead box
# out of the exit code; neither hides it from the report.
expect_down=""
unreachable_ok=0
ssh_user="${SPARK_SSH_USER:-${LOGNAME:-}}"
ssh_port=22
server_port=8888
http_cap=12
ssh_cap=25
test_cap=900
hosts=()

while [ "$#" -gt 0 ]; do
  case "$1" in
    --json)
      JSON_MODE=1
      shift
      ;;
    --no-tests)
      tests=""
      shift
      ;;
    --tests)
      tests=1
      shift
      ;;
    --needle)
      # Run the 195k window proof even on a box that has requests running. It evicts
      # the server's warm prompt state to fit 195k unseen tokens; see the header.
      needle_flag=1
      shift
      ;;
    --expect-down)
      # A box the operator took out deliberately: it stays probed, printed and counted as
      # unreachable, and it is a SKIP instead of a DOWN. Repeatable, one host per flag.
      [ "$#" -ge 2 ] || die "--expect-down needs a host name"
      expect_down="${expect_down} $2"
      shift 2
      ;;
    --tolerate-unreachable)
      # How many unanswered probes may pass unnamed. It is a count, not a name, because
      # the run already counts hosts_unreachable / hosts_failed per box.
      [ "$#" -ge 2 ] || die "--tolerate-unreachable needs a value"
      case "$2" in
        '' | *[!0-9]*) die "--tolerate-unreachable needs a whole number of hosts, got '$2'" ;;
      esac
      unreachable_ok="$2"
      shift 2
      ;;
    --user)
      [ "$#" -ge 2 ] || die "--user needs a value"
      ssh_user="$2"
      shift 2
      ;;
    --port)
      [ "$#" -ge 2 ] || die "--port needs a value"
      server_port="$2"
      shift 2
      ;;
    --recipe-dir)
      [ "$#" -ge 2 ] || die "--recipe-dir needs a value"
      recipe_dir="$2"
      shift 2
      ;;
    --parallel)
      [ "$#" -ge 2 ] || die "--parallel needs a value"
      parallel_want="$2"
      shift 2
      ;;
    --context)
      [ "$#" -ge 2 ] || die "--context needs a value"
      context_want="$2"
      shift 2
      ;;
    --timeout)
      [ "$#" -ge 2 ] || die "--timeout needs a value"
      ssh_cap="$2"
      shift 2
      ;;
    -h | --help)
      # Bounded by the sentence, not a line number: the tests assert this help ends on
      # "one of its peers.", and a line count silently cuts that sentence off whenever a
      # comment above it grows or shrinks.
      sed -n '2,/it disagrees with one of its peers\.$/p' "$0"
      exit 0
      ;;
    -*)
      die "unknown option '$1' — usage: bazelisk run //scripts:spark-verify -- [options] [host ...] (see --help)"
      ;;
    *)
      hosts+=("$1")
      shift
      ;;
  esac
done

# @function resolve_parallel_want
# Set the streams figure every probe on this run compares a box against, and name which
# of its three sources answered. The --parallel flag outranks everything; the normal
# answer is the keys="PARALLEL=<n> ..." line scripts/spark-configure.sh writes, read
# through recipe_parallel; and DEFAULT_PARALLEL speaks only for a run that could not
# reach that recipe at all. Naming the source is the point: a fallback that prints like
# a fact turns a verify that checked the fleet's contract into one that assumed it.
# Globals:
#   parallel_want, parallel_from_flag, SPARK_RECIPE, DEFAULT_PARALLEL
# Arguments:
#   None
# Outputs:
#   Sets the two globals; logs the source it chose.
# Returns:
#   0, always
resolve_parallel_want() {
  if [ -n "${parallel_want}" ]; then
    if ! [[ ${parallel_want} =~ ^[1-9][0-9]*$ ]]; then
      die "--parallel wants a whole number of streams, got '${parallel_want}'"
    fi
    parallel_from_flag="the --parallel flag"
    return 0
  fi
  if [ -r "${SPARK_RECIPE}" ]; then
    parallel_want="$(recipe_parallel)"
    parallel_from_flag="the recipe at ${SPARK_RECIPE}"
  else
    parallel_want="${DEFAULT_PARALLEL}"
    parallel_from_flag="the fallback, because no recipe was reachable at ${SPARK_RECIPE}"
  fi
}
resolve_parallel_want
log "  streams: each box is compared against ${parallel_want} streams, read off ${parallel_from_flag}"

if [ "${#hosts[@]}" -eq 0 ]; then
  if [ -n "${SPARK_HOSTS:-}" ]; then
    # Word-splitting is the point: SPARK_HOSTS is a space-separated list taken from the
    # process environment, and it overrides the .env-derived default below.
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
      log "note: no host given and SPARK_HOSTS is not set or empty — checking the hosts named by the SPARKn_HOST keys (and any SPARKn_OPENAI_URL) in .env:${derived_hosts}"
      for host in ${derived_hosts}; do
        hosts+=("${host}")
      done
    else
      log 'note: no host given and SPARK_HOSTS is not set or empty, and no SPARKn_HOST or SPARKn_OPENAI_URL key in .env names a host — checking the placeholder trio spark-1.lan spark-2.lan spark-3.lan, which .env.sample ships as the value of SPARKn_HOST. Those names do not resolve: pass your real Spark hostnames or IPs, or set SPARK_HOSTS="host1 host2 ..." in the environment.'
      hosts=("spark-1.lan" "spark-2.lan" "spark-3.lan")
    fi
  fi
fi

# A fleet that is nothing but the shipped placeholders is not a fleet yet: every name is
# one .env.sample ships, none of them resolves, and nothing routes to them, so an
# unanswered probe is "not configured yet" and keeps exit 0. Any other name is an address
# somebody wrote down, and a box behind it that answers nothing is DOWN (see the header).
fleet_is_placeholder=1
for host in ${hosts[@]+"${hosts[@]}"}; do
  case "${host}" in
    spark-[0-9].lan) ;;
    *) fleet_is_placeholder="" ;;
  esac
done

# A SPARKn_OLLAMA_URL left in .env from the Spark-Ollama era names a box that nothing
# reads any more: the key stopped feeding the host list, so that box quietly left the
# fleet. Say so rather than let it vanish. Advisory only: neither the host list below
# nor the run's exit code changes either way.
if [ -f .env ]; then
  fleet_hosts=" ${hosts[*]+"${hosts[*]}"} "
  for box in 1 2; do
    key="SPARK${box}_OLLAMA_URL"
    url="$(env_get .env "${key}" | tr -d ' \r' || true)"
    [ -n "${url}" ] || continue
    host="$(canonical_url "${url}")"
    # Same guard derive_spark_hosts applies to its own keys: an unparseable value
    # canonicalises to empty or to junk, and a warning that names no host tells the
    # operator nothing. Say nothing rather than print a hole.
    case "${host}" in '' | *[!A-Za-z0-9.-]*) continue ;; esac
    case "${fleet_hosts}" in *" ${host} "*) continue ;; esac
    warn "${key}=${url} in .env is no longer read, so ${host} is not in the fleet: name the box with SPARKn_HOST or SPARKn_OPENAI_URL, or drop the key"
  done
fi

# VISION decides whether visioncheck.py runs, not whether the box has a GPU: it is read
# from the process environment, defaulting to the recipe's own VISION=1, so
# `VISION=0 bazelisk run //scripts:spark-verify` is how you re-check a box you know is text-only.
vision="${VISION:-1}"

# Neither probe needs ssh, so neither waits for it. The boxes may publish :8888
# straight to the LAN, and a box that answers HTTP is a box worth reading even from a
# workstation that has no ssh credentials for it — hence "over ssh when possible, over
# HTTP otherwise", in that order, with the HTTP answers always taken.
if ! command -v curl >/dev/null 2>&1; then
  log "skipped: curl is not on PATH, so no Spark can be probed over HTTP and no recipe probe can be read — nothing was verified"
  exit 0
fi

# timeout(1) is optional, but everything it guards is capped either way: an uncapped
# ssh or curl to a black-holed address hangs until the operating system gives up, which
# is how a fleet check turns into a 40-minute one.
if command -v timeout >/dev/null 2>&1; then
  has_timeout=1
else
  log "note: timeout(1) is not available — the probes below run uncapped, so a Spark that drops packets can stall this run until the operating system times it out"
  has_timeout=""
fi

# One scratch directory per run, one flat remote script per host inside it, and one
# report per host back. Nothing here is a shell argument built out of remote data.
work="$(mktemp -d 2>/dev/null || true)"
[ -n "${work}" ] || die "could not create a scratch directory for the probe scripts"
trap 'rm -f "${work}"/*' EXIT

# first_line: print $1's first non-blank line, so a remote tool's own one-line
# complaint can be quoted without its whole stack trace. The `|| true` is load-bearing:
# pipefail makes an all-blank input abort the caller, and every caller is an assignment
# under `set -e`.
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
  printf '%s\n' "$1" | grep -v '^[[:space:]]*$' | sed -n '1p' || true
}

# report_get / fact_value: read one key out of a per-host key=value file — the probe's
# answer, or the per-host facts gathered from it. An empty answer means "never
# measured" and stays empty on purpose: every comparison below treats that as an
# absence, never as a match, which is the difference between "this box was not checked"
# and "this box agrees with the other two". Read with sed and never sourced, so a
# truncated or hostile answer cannot name a variable and supply the command filling it.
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

# @function fact_value
# Read one fact gathered for one host.
# Globals:
#   work, report_get
# Arguments:
#   $1 - host; $2 - fact name
# Outputs:
#   The fact value, or nothing when it was never measured
# Returns:
#   0
fact_value() {
  report_get "$2" "${work}/${1}.facts"
}

# env_get, json_value, json_escape and probe_http all come from
# scripts/lib/common.sh and scripts/lib/spark.sh (sourced above): the lib copies
# win, so this file keeps only the policy functions below.

# probe_script: the remote half, one ssh round trip per host, emitted as ONE flat
# script. It travels base64-encoded inside the ssh command string below, because a
# heredoc on ssh's stdin would end the session's stdin instead of becoming this
# script's stdin, and because a single base64 blob cannot break out of the quoting that
# carries it. It runs under `sh` on the far end, so it stays POSIX: no arrays, no
# [[, no process substitution. One `key=value` line per fact and `report_end` last, so
# a truncated answer stops the reader instead of poisoning the checks that read it.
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
  cat "scripts/lib/probes/spark-verify.sh"
}

log "spark-verify: fleet verify for ${#hosts[@]} host(s) — read-only, nothing here writes to a Spark"
if [ -n "${tests}" ]; then
  log "note: with the recipe probes enabled, each box that has a recipe clone and a running server gets a 195k-token prompt and a 1/2/4/5-client sweep — minutes per box, and it holds streams on a server that may be live. Pass --no-tests for a read-only check that stays quick."
fi

if [ -n "${tests}" ]; then
  ssh_cap_run="${test_cap}"
else
  ssh_cap_run="${ssh_cap}"
fi

hosts_checked=0
hosts_unreachable=0
hosts_failed=0
# The two halves of hosts_unreachable: a dead box nobody accounted for, and one the
# operator named with --expect-down. Only the first can fail the run.
hosts_down=0
hosts_expected_down=0
down_hosts=""

for host in ${hosts[@]+"${hosts[@]}"}; do
  # section/phase go through log, so --json keeps them on stderr and stdout stays
  # one JSON object per line, with nothing printed between them.
  section "host ${host}"
  hosts_checked=$((hosts_checked + 1))

  models="${work}/${host}.models"
  health="${work}/${host}.health"
  report="${work}/${host}.report"
  script_file="${work}/${host}.sh"
  facts="${work}/${host}.facts"

  # HTTP first, from this box, whatever ssh does afterwards: that is the path the
  # proxy's own health checks and the dashboard's Spark cards take, so it is the
  # answer that describes what the fleet actually sees.
  phase "probing http://${host}:${server_port}"
  models="$(probe_http "${http_cap}" "http://${host}:${server_port}/v1/models")"
  health="$(probe_http "${http_cap}" "http://${host}:${server_port}/health")"

  # Taken here rather than with the other /health figures because the needle gate below
  # needs it before the ssh session opens: the probe runs on the far side, so the
  # decision has to travel with the script. Anchored with a leading .* so the whole
  # prefix is eaten, the same reason the streams figure below is.
  requests_running="$(printf '%s' "${health}" | sed -n 's|.*"requests_running": *\([0-9][0-9]*\).*|\1|p')"
  [ -n "${requests_running}" ] || requests_running=unmeasured

  # The 195k needle is the one probe that is not free to schedule: it prefills 195k
  # tokens the server has never seen, which evicts every warm prompt state to make room
  # and leaves the conversations that were riding on that prefix to re-prefill in full.
  # Skip it while the box reports work in flight; an unmeasured count is no evidence of
  # load, so that case keeps today's behaviour and runs it. --needle forces it either way.
  needle_wanted=yes
  if [ -z "${needle_flag}" ] && [ "${requests_running}" != "0" ] && [ "${requests_running}" != "unmeasured" ]; then
    needle_wanted=""
  fi

  # The remote half gates on the literal `yes`, so the 1/empty pair that drives this
  # script's own branches has to be translated before it travels. Handing it `1` read as
  # "not asked for", which is why the four recipe probes silently never ran on any
  # invocation, --tests included.
  run_tests=""
  [ -z "${tests}" ] || run_tests=yes

  # Then ssh, for what only the box itself can say: the image tag, the container's
  # environment, the recipe clone's config.sh, and the recipe's own probes.
  target="${host}"
  if [ -n "${ssh_user}" ]; then
    target="${ssh_user}@${host}"
  fi
  ssh_note=""
  report_rc=0
  ssh_out=""
  if command -v ssh >/dev/null 2>&1; then
    phase "probing ${target} over ssh"
    # One flat script, assembled in a file, base64'd into one quoted argument. The five
    # leading assignments are part of that same script, so the remote half still reads
    # as one flat body and the per-host body below keeps appending to it.
    # Double quotes, not single: the default recipe dir holds a literal $HOME that has
    # to expand on the far side, and the rest of these are read as paths on the far side.
    {
      printf '%s\n' "RECIPE_DIR=\"${recipe_dir}\"" "CONTAINER=\"${container}\"" "RUN_TESTS=\"${run_tests}\"" "VISION_WANTED=\"${vision}\"" "NEEDLE_WANTED=\"${needle_wanted}\"" "TEST_CAP=\"${test_cap}\"" "have_timeout=\"${has_timeout}\""
      probe_script
    } >"${script_file}"
    payload="$(base64 <"${script_file}" | tr -d '\n')"
    if [ -n "${has_timeout}" ]; then
      ssh_out="$(timeout "${ssh_cap_run}" ssh -n -o BatchMode=yes -o StrictHostKeyChecking=accept-new \
        -o ConnectTimeout=10 -p "${ssh_port}" -- "${target}" "printf '%s' '${payload}' | base64 -d | sh" 2>"${work}/${host}.err")" || report_rc=$?
    else
      ssh_out="$(ssh -n -o BatchMode=yes -o StrictHostKeyChecking=accept-new \
        -o ConnectTimeout=10 -p "${ssh_port}" -- "${target}" "printf '%s' '${payload}' | base64 -d | sh" 2>"${work}/${host}.err")" || report_rc=$?
    fi
    if [ "${report_rc}" = "124" ] || [ "${report_rc}" = "143" ]; then
      ssh_note="ssh was cut off after ${ssh_cap_run}s (timeout(1) guard)"
    elif [ "${report_rc}" != "0" ]; then
      ssh_err="$(cat "${work}/${host}.err" 2>/dev/null || true)"
      ssh_note="$(first_line "${ssh_err}")"
      [ -n "${ssh_note}" ] || ssh_note="ssh to ${host} exited ${report_rc} and printed nothing"
    elif ! printf '%s\n' "${ssh_out}" | tail -n 1 | grep -qx report_end; then
      # An opened session that did not answer with a report is not a report: a host
      # that prints a login banner, or a shell that prints an error, would otherwise be
      # read as "every prerequisite is missing".
      ssh_note="$(first_line "${ssh_out}")"
      [ -n "${ssh_note}" ] || ssh_note="ssh to ${host} answered but did not produce a probe report"
    fi
    if [ -z "${ssh_note}" ]; then
      printf '%s\n' "${ssh_out}" >"${report}"
    fi
  fi
  [ -n "${ssh_note}" ] || ssh_note="no ssh session — probed over the LAN only"

  # ── the four checks, in the order the header comment lists them ──────────────
  # 1 and 2: the exact served id, then a green /health with room for the recipe's PARALLEL.
  # The served id, taken out of the body and compared as a whole string: "exactly the
  # id" means the id and nothing around it, which a substring search cannot express
  # (one body may list several ids, and a prefix of the right one would pass there).
  model_seen="$(printf '%s' "${models}" | grep -o '"id" *: *"[^"]*"' | head -n 1 | cut -d'"' -f4 || true)"
  if [ "${model_seen}" = "${model_id}" ]; then
    model_served=exact
  elif [ -n "${models}" ]; then
    model_served="a model id with different spelling is served (${model_seen:-no id at all})"
  else
    model_served=unmeasurable
  fi

  health_state=no-answer
  if [ -n "${health}" ]; then
    if printf '%s' "${health}" | grep -qE '"(status|error)"[[:space:]]*:[[:space:]]*"(unhealthy|degraded|error)"'; then
      health_state=red
    else
      health_state=green
    fi
  fi
  # The two figures the fleet contract is written in, from the /health body. Anchored
  # with a leading .* so the whole prefix is eaten: without it sed starts matching at
  # the first `"calls":` and hands back the line up to the number as well.
  streams_max="$(printf '%s' "${health}" | sed -n 's|.*"streams": *{[^{}]*"max": *\([0-9][0-9]*\).*|\1|p')"
  context_length="$(printf '%s' "${health}" | sed -n 's|.*"context_length": *\([0-9][0-9]*\).*|\1|p')"
  # requests_running is already parsed above, ahead of the ssh session that needs it.

  # Everything the fleet refuses to run mixed, gathered per host so the peer
  # comparison after the loop has something to compare. A key that was never measured
  # keeps its empty value: that is an absence, and comparing absences is how a check
  # would pass on a fleet where nothing answered.
  : >"${facts}"
  {
    printf 'model_id_seen=%s\n' "${model_seen}"
    printf 'model_served=%s\n' "${model_served}"
    printf 'health_state=%s\n' "${health_state}"
    printf 'streams_max=%s\n' "${streams_max}"
    printf 'requests_running=%s\n' "${requests_running}"
    printf 'context_length=%s\n' "${context_length}"
  } >>"${facts}"
  # The three proxy-side URLs are what LiteLLM is handed: an explicit
  # SPARKn_OPENAI_URL from .env, or the URL docker-compose.yml composes from
  # SPARKn_HOST plus SPARK_HTTP_PORT. Not from the box: an :8888 that answers on
  # its plain path is a V1OpenAIChatProvider deployment (chat completions), not
  # a /v1/messages one, and the proxy would not say so.
  printf 'spark1_openai=%s\n' "$(spark_openai_url .env 1)" >>"${facts}"
  printf 'spark2_openai=%s\n' "$(spark_openai_url .env 2)" >>"${facts}"
  printf 'spark3_openai=%s\n' "$(spark_openai_url .env 3)" >>"${facts}"
  if [ -s "${report}" ]; then
    {
      printf 'context_pairs=%s\n' "$(report_get context_pairs "${report}")"
      printf 'startup_estimate=%s\n' "$(report_get startup_estimate "${report}")"
      printf 'container_state=%s\n' "$(report_get container_state "${report}")"
      printf 'container_image=%s\n' "$(report_get container_image "${report}")"
      printf 'served_name=%s\n' "$(report_get served_name "${report}")"
      printf 'kv_dtype=%s\n' "$(report_get kv_dtype "${report}")"
      printf 'parallel=%s\n' "$(report_get PARALLEL "${report}")"
      printf 'context=%s\n' "$(report_get CONTEXT "${report}")"
      printf 'toolcheck=%s\n' "$(report_get toolcheck "${report}")"
      printf 'needle=%s\n' "$(report_get needle "${report}")"
      printf 'visioncheck=%s\n' "$(report_get visioncheck "${report}")"
      printf 'bench=%s\n' "$(report_get bench "${report}")"
    } >>"${facts}"
  fi

  # ── the verdict ────────────────────────────────────────────────────────────
  # One decision per host, taken before anything is printed, so the human lines, the
  # --json object and sparks/<host>.jsonl all describe the same measurement.
  #
  # A host that answered on no port and opened no ssh session is a box that is OFF, and a
  # box that is off is traffic failing over: that is a verdict (DOWN), it is counted, and
  # it fails the run. Two things excuse it -- the operator naming the box with
  # --expect-down, or a fleet that is still nothing but the shipped placeholders, where
  # there is no box yet to be down.
  failed_here=""
  reachable=true
  verdict=OK
  detail=""
  expected_down=""
  case " ${expect_down} " in
    *" ${host} "*) expected_down=1 ;;
  esac
  if [ "${model_served}" = unmeasurable ]; then
    reachable=false
    hosts_unreachable=$((hosts_unreachable + 1))
    if [ -n "${expected_down}" ]; then
      verdict=SKIP
      detail="nothing answered on :${server_port} and no ssh session opened either (${ssh_note}) -- named with --expect-down, so this box is out of the fleet on purpose: it is skipped, not failed, and it joins nothing in the peer comparison"
      hosts_expected_down=$((hosts_expected_down + 1))
    elif [ -n "${fleet_is_placeholder}" ]; then
      verdict=SKIP
      detail="nothing answered on :${server_port} and no ssh session opened either (${ssh_note}) -- ${host} is a shipped spark-<n>.lan placeholder, not an address, so this stays a \"not yet\" state rather than a failure: pass your real Spark hostnames or set SPARK_HOSTS"
    else
      verdict=DOWN
      detail="nothing answered on :${server_port} and no ssh session opened either (${ssh_note}) -- the box is DOWN and traffic is failing over around it. The proxy's health filter is the only thing that pulls a dead box out of rotation: enable_health_check_routing in general_settings drives the unhealthy-deployment filter the chat path runs before least-busy picks a box (docs/litellm-routing.md:806). Cooldown cannot -- a box that is simply switched off raises APIConnectionError, which cooldown_handlers lists in ignored_strings, so it never cools. Until that filter marks the box, least-busy still hands it new sessions and each one pays the retry. Read the filter's own view at the proxy's /health/readiness, and the box itself with docker ps / docker logs ${container}; if you took it out on purpose, re-run with --expect-down ${host}"
      hosts_down=$((hosts_down + 1))
      down_hosts="${down_hosts}${down_hosts:+ }${host}"
    fi
  elif [ "${model_served}" != exact ]; then
    verdict=FAIL
    detail="answers /v1/models with \"${model_seen}\" instead of \"${model_id}\" — LiteLLM sends the id verbatim and drops this deployment at boot, so the fleet reads \"No deployments available\" and nothing that looks like an error"
    failed_here=1
  elif [ "${health_state}" = red ]; then
    verdict=FAIL
    detail="answered /health, but not green — read it yourself with: docker logs ${container}"
    failed_here=1
  else
    if [ -n "${streams_max}" ] && [ "${streams_max}" != "${parallel_want}" ]; then
      detail="was offered ${streams_max} streams and the fleet routes with ${parallel_want} — pinned workspaces stay glued to this box and least-busy keeps handing it new sessions either way, so a client's fifth parallel stream lands on a box with no room for it"
      failed_here=1
    fi
    if [ -n "${context_length}" ] && [ "${context_length}" != "${context_want}" ]; then
      detail="${detail}${detail:+; }reports context_length ${context_length} and the fleet's window is ${context_want} — a 195k-token prompt routes here and comes back truncated rather than refused"
      failed_here=1
    fi
    if [ -n "${failed_here}" ]; then
      verdict=FAIL
    fi
  fi
  if [ -n "${failed_here}" ]; then
    hosts_failed=$((hosts_failed + 1))
  fi

  # The four facts, looked up once, so the two outputs below cannot disagree.
  seen_state="$(fact_value "${host}" container_state)"
  seen_image="$(fact_value "${host}" container_image)"
  seen_parallel="$(fact_value "${host}" PARALLEL)"
  seen_context="$(fact_value "${host}" CONTEXT)"
  seen_kv="$(fact_value "${host}" kv_dtype)"
  seen_name="$(fact_value "${host}" served_name)"
  # The three proxy-side routing URLs, printed only when there is a .env to read them
  # from: three blanks would read as "no Spark is wired into the proxy" when all it
  # really means is that this checkout has no .env at all.
  routing="$(fact_value "${host}" spark1_openai) $(fact_value "${host}" spark2_openai) $(fact_value "${host}" spark3_openai)"
  case "${routing}" in
    *http*) ;;
    *) routing="no SPARKn_OPENAI_URL to compare (no .env here, or all three are empty)" ;;
  esac

  # --expect-down on a box that answered is an excuse nobody needs any more: the box is
  # back, and the next run that trusts the flag would ride a dead one. Advisory either way.
  if [ -n "${expected_down}" ] && [ "${reachable}" = true ]; then
    warn "${host} was named with --expect-down but answered on :${server_port} -- it is back; drop the flag or take it out again"
  fi
  expected_down_json=false
  [ -z "${expected_down}" ] || expected_down_json=true

  if [ -z "${JSON_MODE:-}" ]; then
    if [ "${verdict}" = OK ]; then
      log "${host} — serving ${model_id}"
    else
      log "${host} — ${verdict} (${detail})"
    fi
    log "  health: ${health_state} (requests_running: ${requests_running}, streams.max: ${streams_max:-unmeasured} — the fleet routes with ${parallel_want} streams; context_length: ${context_length:-unmeasured} — the fleet's window is ${context_want})"
    log "  container: ${container} is ${seen_state:-unmeasured} on ${seen_image:-unmeasured}"
    log "  routing: ${routing}"
    log "  config: PARALLEL=${seen_parallel:-unmeasured} CONTEXT=${seen_context:-unmeasured} KV_DTYPE=${seen_kv:-unmeasured} SERVED_NAME=${seen_name:-unmeasured}"
  fi

  # One JSON object per host, on one line, carrying the same six facts the drift check
  # compares, written once and read back for stdout so the two cannot disagree and a run
  # piped into jq answers the same question the human output does. sparks/ is
  # gitignored generated state: this file holds this run's answer, not a log.
  printf '{"host":"%s","reachable":%s,"verdict":"%s","probed_via":"%s","model_id":"%s","served":%s,"health":"%s","requests_running":%s,"streams_max":%s,"context_length":%s,"image":"%s","kv_dtype":"%s","parallel":"%s","detail":"%s","expected_down":%s}\n' \
    "${host}" "${reachable}" "${verdict}" \
    "$(json_escape "${ssh_note}")" "${model_id}" "$(json_value "${model_served}")" \
    "$(json_escape "${health_state}")" "$(json_value "${requests_running}")" \
    "$(json_value "${streams_max}")" "$(json_value "${context_length}")" \
    "$(json_escape "${seen_image}")" "$(json_escape "${seen_kv}")" \
    "$(json_escape "${seen_parallel}")" "$(json_escape "${detail}")" "${expected_down_json}" >"${work}/${host}.jsonl"

  if [ -n "${JSON_MODE:-}" ]; then
    cat "${work}/${host}.jsonl"
  fi
  if ! mkdir -p sparks 2>/dev/null; then
    log "  note: sparks/ could not be created, so ${host}'s result stays on stdout"
  elif ! cat "${work}/${host}.jsonl" >"sparks/${host}.jsonl" 2>/dev/null; then
    log "  note: ${host}'s result could not be written to sparks/${host}.jsonl (read-only checkout?) — it is still on stdout above"
  fi
done

# ── the drift check ──────────────────────────────────────────────────────────
# Compare each of the drift keys across every host that was measured, and fail when one
# of them comes back with more than one value. Comparing what was MEASURED is what
# makes this a fleet check instead of three host checks: two boxes on
# tensorfold/decode-native:0.6.1-cu130 beside one on anything else, or one box on the
# recipe's PARALLEL beside a box on another value, is the drift this script exists to
# catch. A host that never
# answered contributes nothing here — see the header comment.
drift=""
for key in ${drift_keys}; do
  first_value=""
  first_host=""
  differs=""
  for host in ${hosts[@]+"${hosts[@]}"}; do
    value="$(fact_value "${host}" "${key}")"
    [ -n "${value}" ] || continue
    if [ -z "${first_value}" ]; then
      first_value="${value}"
      first_host="${host}"
    elif [ "${value}" != "${first_value}" ]; then
      differs="${differs}${differs:+, }${host}=${value}"
    fi
  done
  if [ -n "${differs}" ]; then
    drift="${drift}${drift:+; }${key}: ${first_host}=${first_value} vs ${differs}"
  fi
done

if [ -n "${drift}" ]; then
  log ""
  log "FAIL: the checked boxes do not agree — ${drift}"
  log 'note: mixed images or mixed parallel settings across the boxes is exactly what this check is for, and the proxy cannot see it: they all sit behind one `agent` model group whose session pins ride on top of least-busy routing, so pinned and unpinned requests keep going to the odd box.'
  log "note: read the details with bazelisk run //scripts:spark-configure -- <host> and write the fleet's values with bazelisk run //scripts:spark-configure -- --apply <host> (add --restart to restart a running server), then re-run bazelisk run //scripts:spark-verify."
  exit 1
fi

# A name the operator passed to --expect-down that is not in the fleet excuses nothing: a
# typo there would leave a real dead box failing the run with the operator believing it
# was accounted for.
for wanted in ${expect_down}; do
  matched=""
  for host in ${hosts[@]+"${hosts[@]}"}; do
    [ "${host}" != "${wanted}" ] || matched=1
  done
  [ -n "${matched}" ] || warn "--expect-down ${wanted} names no host in this fleet (${hosts[*]+"${hosts[*]}"}) -- nothing is excused by it and an unanswered probe still fails the run"
done

# -- the down verdict ---------------------------------------------------------
# A box that answered nothing is traffic failing over, so it fails the run unless the
# operator accounted for it. Printed ahead of the summary, which stays the last thing read.
if [ "${hosts_down}" -gt "${unreachable_ok}" ]; then
  log ""
  log "FAIL: ${hosts_down} box(es) answered nothing on :${server_port} and are DOWN (${down_hosts}) -- ${hosts_expected_down} were expected down and ${unreachable_ok} unanswered probe(s) are tolerated"
  log 'note: the health filter is what pulls a dead box out of rotation -- enable_health_check_routing in general_settings drives the unhealthy-deployment filter the chat path runs before least-busy picks a box (docs/litellm-routing.md:806). Cooldown cannot: a box that is simply switched off raises APIConnectionError, which cooldown_handlers lists in ignored_strings, so it never cools, and until that filter marks the box least-busy keeps handing it new sessions.'
  log "note: read the proxy's own view at its /health/readiness, and the box itself with docker ps / docker logs ${container} on ${down_hosts}; bazelisk run //scripts:spark-configure -- <host> reads one that does answer."
  log "note: took one out on purpose? bazelisk run //scripts:spark-verify -- --no-tests --expect-down <host> --expect-down <other>, or allow N unnamed with --tolerate-unreachable N."
fi

if [ "${hosts_checked}" = "${#hosts[@]}" ] && [ "${hosts_unreachable}" != "${hosts_checked}" ]; then
  log ""
  log "summary: ${hosts_checked} of ${#hosts[@]} host(s) checked (${hosts_unreachable} unreachable, ${hosts_down} down, ${hosts_expected_down} expected down) and ${hosts_failed} failed -- see the lines above"
elif [ "${hosts_unreachable}" = "${hosts_checked}" ]; then
  log ""
  log "summary: no Spark answered on :${server_port} and no ssh session opened, so nothing was verified"
  if [ -n "${fleet_is_placeholder}" ]; then
    log "note: none of the ${#hosts[@]} host(s) could be reached and every one is a shipped spark-<n>.lan placeholder, not an address -- check SPARK_HOSTS (spark-1.lan/2/3 are placeholders, not addresses) or pass --user/--port; this is a \"not yet\" state, so the exit code stays 0"
  elif [ "${hosts_down}" -gt "${unreachable_ok}" ]; then
    log "note: none of the ${#hosts[@]} host(s) could be reached -- every box in the fleet is DOWN, and the proxy's health filter (enable_health_check_routing in general_settings, docs/litellm-routing.md:806) is what has to clear it. Read the proxy's /health/readiness and the boxes themselves, or account for the run with --expect-down <host> / --tolerate-unreachable N"
  else
    log "note: none of the ${#hosts[@]} host(s) could be reached and every one is accounted for by --expect-down / --tolerate-unreachable, so this stays green -- drop the flags once the boxes are back, or a genuinely dead one will pass unseen"
  fi
fi

if [ "${hosts_down}" -gt "${unreachable_ok}" ] || [ "${hosts_failed}" != 0 ]; then
  exit 1
fi
exit 0
