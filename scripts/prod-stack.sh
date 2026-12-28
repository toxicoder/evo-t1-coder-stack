#!/usr/bin/env bash
# shellcheck shell=bash
#
# ## prod-stack.sh — drive the stable (production) compose project (up, down, status, logs, reset).
#
# The stable stack is the same docker-compose.yml as the dev stack, addressed as
# its own compose project. dev-stack.sh exists because `docker compose` needs one
# project name per invocation and one name namespaces one stack's volumes and
# networks; this script supplies the OTHER half of the pair dev-stack.sh names
# for development work: the stable instance, addressed by default as project
# `evo-t1-prod` on the default ports (80/443, 3001/3002/3443/2112, 4000, 8181,
# 3000/4443, 8080), exactly what docker-compose.yml interpolates when no env
# file remaps anything.
#
# Two projects on one daemon stay apart because each carries its own project
# name: the dev stack defaults to `evo-t1-dev` with the port remap that
# dev-stack.env (or --env-file) supplies; the stable stack defaults to
# `evo-t1-prod` with the default ports and the secrets/URLs that .env beside
# docker-compose.yml carries (compose reads that file itself when --env-file
# names none). A stack that was always brought up by hand (`docker compose up
# -d` from the checkout) lives under the checkout FOLDER's name — this script
# does not guess that name; name it with `--project-name <folder name>` and the
# same volumes and networks it already has stay the ones it addresses.
#
# What is decided here (the same four decisions dev-stack.sh makes, with stable
# defaults):
#
# 1. Which compose project the command addresses. It defaults to `evo-t1-prod`;
#    `--project-name <name>` (or `-p <name>`) renames it — including to the
#    checkout-folder-named project a hand-brought-up stack lives under.
#
# 2. Which compose file and env file that call uses. `--env-file <file>` names
#    one; with nothing named, compose keeps its own `${VAR:-default}` port
#    defaults and reads the .env beside the compose file, which is where the
#    stable stack's own ports and URLs live.
#
# 3. Where the repo root is. Bazel runs this from a sandbox or a runfiles copy
#    that holds *copies* of the repo, so the root is read from ${REPO_ROOT:-} /
#    ${BUILD_WORKSPACE_DIRECTORY:-} / ${GITHUB_WORKSPACE:-} / $PWD and then
#    PROVEN by two probes: the compose file must exist and `docker` must be on
#    PATH. `bazelisk run` sets BUILD_WORKSPACE_DIRECTORY to the real checkout;
#    that candidate has to beat $PWD, because Bazel's cwd is the runfiles tree,
#    which has docker-compose.yml but not gitignored `.env` or bazelignored
#    proxy/certs/. Relative compose bind mounts resolve next to the compose
#    file, so a runfiles compose file makes Docker create missing sources as
#    directories and then fail mounting them onto nginx files. An unproven root
#    is reported as `unresolvable repo root` and nothing runs.
#
# 4. What destroys data. `reset` is the one command that destroys volumes, so
#    it stops and asks for `--yes` first; without it, nothing is destroyed.
#    `status` is read-only and reports the Docker provider's reachability
#    instead of failing when no daemon answers, which is the normal state
#    inside the sandbox.
#
# Public names come from the env file, and `up` only derives them when that file
# asks for it: `auto` in STACK_PUBLIC_HOSTS, or in the bootstrap bookkeeping key
# STACK_PUBLIC_HOSTS_MODE, means compose gets the composed names exported into the
# process environment, which keeps the stable stack on coder-<suffix>.<base> — this
# script never invents an environment label, so STACK_ENV_LABEL comes from the
# process environment or the file or stays empty. An empty STACK_PUBLIC_HOSTS
# exports nothing — the stack stays LAN-only — and a hand-written list is passed
# through verbatim, also with nothing exported: only `auto` composes, and this
# script never rewrites a value in the file.
#
# Usage (Bazel is the entry point; every example below is the whole command):
#   bazelisk run //scripts:prod-stack -- up
#   bazelisk run //scripts:prod-stack -- status
#   bazelisk run //scripts:prod-stack -- status --project-name evo-t1-coder-stack
#   bazelisk run //scripts:prod-stack -- logs --tail 200 coder
#   bazelisk run //scripts:prod-stack -- logs --follow --tail 200 coder litellm
#   bazelisk run //scripts:prod-stack -- down
#   bazelisk run //scripts:prod-stack -- reset --yes
#
# Options (accepted before or after the subcommand):
#   -p, --project-name <name>  compose project to address, default evo-t1-prod
#   -f, --file <file>          compose file, default <root>/docker-compose.yml
#   -e, --env-file <file>      env file to interpolate from, default none
#                              (compose then reads the .env beside the compose
#                              file, which is where the public-mode keys
#                              STACK_PUBLIC_HOSTS / STACK_PUBLIC_HOSTS_MODE live)
#       --tail <n>             for logs: how many lines per service, default 100
#       --follow               for logs: keep following instead of printing a slice
#                              (`-f` is the compose file, never a second meaning)
#       --json                 one JSON object on stdout, prose on stderr
#   -y, --yes                  confirm: the only way to let `reset` destroy volumes
#   -h, --help                 print the usage and exit 0
#
# A bare word is a subcommand, not an option: `up coder` names no service, so it
# is refused. Only `logs` takes trailing words, and they are the services to read.
#
# Exit codes: 0 for a completed or skipped action and for `status`; 1 for a usage
# error, a refused one, or a failed one (an unknown subcommand prints the usage
# first); 2 when argv names no subcommand at all; 5 for an unresolvable repo root.

set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh disable=SC1091
source "${SELF_DIR}/lib/common.sh"
# shellcheck source=lib/host_state.sh disable=SC1091
source "${SELF_DIR}/lib/host_state.sh"
# shellcheck source=lib/pg-apply-password.sh disable=SC1091
source "${SELF_DIR}/lib/pg-apply-password.sh"
# shellcheck source=lib/infisical.sh disable=SC1091
source "${SELF_DIR}/lib/infisical.sh"
# shellcheck source=lib/domain.sh disable=SC1091
source "${SELF_DIR}/lib/domain.sh"

PROJECT="evo-t1-prod"
COMPOSE_FILE=""
ENV_FILE=""
LOG_TAIL="100"
LOG_FOLLOW=0
CONFIRMED=0

# @function usage
# Print the subcommand and flag list on stdout, so a typo prints something readable.
# Globals:
#   None
# Arguments:
#   None
# Outputs:
#   The usage block on stdout
# Returns:
#   0
usage() {
  cat <<'USAGE'
usage: bazelisk run //scripts:prod-stack -- [--project-name <name>] [--file <file>] [--env-file <file>]
                  [--tail <n>] [--follow] [--json] [--yes]
                  <up | down | status | logs [service...]> [same flags]

  up            docker compose up -d for the stable project, re-apply the
                Postgres role password from .env, bounce coder if it was
                failing auth, then the URL summary. With INFISICAL_ENABLED on,
                the env file is refreshed from the vault before compose renders;
                a vault that cannot be reached is one warning and the bring-up
                continues. When the env file asks for
                public mode (auto in STACK_PUBLIC_HOSTS or in the bootstrap key
                STACK_PUBLIC_HOSTS_MODE), the composed public names are exported
                for that compose run; an empty value or a hand-written list
                exports nothing, and no environment label is invented here.
  down          stop the stable project and keep its volumes
  status        read-only report: compose CLI, daemon, project, services
  logs          print compose logs (default: the last 100 lines per service;
                trailing words name the services to read)
  reset         stop the stable project AND destroy its volumes; needs --yes

Options: -p/--project-name (default evo-t1-prod; name the checkout folder to
address a stack brought up by hand), -f/--file, -e/--env-file (default: the
.env beside the compose file, which is also where STACK_PUBLIC_HOSTS and
STACK_ENV_LABEL live), --tail, --follow (logs only), --json, -y/--yes,
-h/--help. A bare word is a subcommand: only `logs` takes trailing words, and
they name services.

Examples (each line is the whole command, run from the repo root):
  bazelisk run //scripts:prod-stack -- status
  bazelisk run //scripts:prod-stack -- status --project-name evo-t1-coder-stack
  bazelisk run //scripts:prod-stack -- logs --tail 200 coder
  bazelisk run //scripts:prod-stack -- logs --follow --tail 200 coder litellm
  bazelisk run //scripts:prod-stack -- up
  bazelisk run //scripts:prod-stack -- reset --yes
USAGE
}

# @function resolve_repo_root
# Print the repo root this run should use: the first candidate that holds
# docker-compose.yml AND has docker on PATH.
# Globals:
#   REPO_ROOT, BUILD_WORKSPACE_DIRECTORY, GITHUB_WORKSPACE
# Arguments:
#   None
# Outputs:
#   The root on stdout, or one "unresolvable repo root" line on stderr
# Returns:
#   The root on stdout; prints the complaint and returns 5 when none is proven
resolve_repo_root() {
  local -a candidates=()
  local candidate
  if [ -n "${REPO_ROOT:-}" ]; then
    candidates+=("${REPO_ROOT}")
  fi
  if [ -n "${BUILD_WORKSPACE_DIRECTORY:-}" ]; then
    candidates+=("${BUILD_WORKSPACE_DIRECTORY}")
  fi
  if [ -n "${GITHUB_WORKSPACE:-}" ]; then
    candidates+=("${GITHUB_WORKSPACE}")
  fi
  candidates+=("${PWD}")
  candidates+=("${SELF_DIR}/..")

  for candidate in "${candidates[@]}"; do
    if [ -f "${candidate}/docker-compose.yml" ] && has_tool docker; then
      printf '%s\n' "${candidate}"
      return 0
    fi
  done
  printf 'error: unresolvable repo root: no proven checkout in %s (need docker-compose.yml and docker on PATH)\n' \
    "${candidates[*]}" >&2
  return 5
}

# @function compose_cli
# Print the compose invocation to use: "docker compose", or "docker-compose".
# Globals:
#   None
# Arguments:
#   None
# Outputs:
#   The two words (or the one legacy name) on stdout
# Returns:
#   0 when either spelling exists, 1 when neither does
compose_cli() {
  if has_tool docker && docker compose version >/dev/null 2>&1; then
    printf 'docker compose\n'
    return 0
  fi
  if has_tool docker-compose; then
    printf 'docker-compose\n'
    return 0
  fi
  return 1
}

# @function compose_prefix
# Print the argv that addresses the project: the CLI, the project name, and the
# two files. The project name travels as an argument and never as an environment
# variable, so `status` and `logs` can be checked against one printed command.
# Globals:
#   PROJECT, COMPOSE_FILE, ENV_FILE, OBSERVABILITY_ENABLED (via
#   compose_observability_args, which also reads ENV_FILE/COMPOSE_FILE itself),
#   INFISICAL_ENABLED (via compose_infisical_args, same resolution),
#   VOICE_ENABLED (via compose_voice_args, same resolution)
# Arguments:
#   None
# Outputs:
#   One space-separated command prefix on stdout
# Returns:
#   0
compose_prefix() {
  local -a argv=()
  local -a prof=()
  local -a sec=()
  argv=("$(compose_cli)")
  argv+=("-p" "${PROJECT}")
  if [ -n "${ENV_FILE}" ]; then
    argv+=("--env-file" "${ENV_FILE}")
  fi
  # Read into an array rather than expanding the helper unquoted: the two words
  # have to arrive as two arguments, and an off flag must add no empty word.
  read -r -a prof <<<"$(compose_observability_args)"
  argv+=("${prof[@]}")
  # Same shape for the `secrets` bundle, whose three services are gated the way
  # the six observability ones are, and off is the shipped default.
  read -r -a sec <<<"$(compose_infisical_args)"
  argv+=("${sec[@]}")
  # The voice profile is the one opt-in word here, off by default on
  # VOICE_ENABLED. It rides in the prefix `status` prints, so the reported
  # command names the profile `up` starts with.
  read -r -a voice <<<"$(compose_voice_args)"
  argv+=("${voice[@]}")
  argv+=("-f" "${COMPOSE_FILE}")
  printf '%s\n' "${argv[*]}"
}

# @function report_stack
# Print the read-only `status` report: one line per check, never a stack change.
# Globals:
#   PROJECT, COMPOSE_FILE, ENV_FILE
# Arguments:
#   None
# Outputs:
#   The report on stdout
# Returns:
#   0
report_stack() {
  local cli=""
  local -a ps_argv=()
  if ! has_tool docker; then
    printf 'docker: not on PATH\n'
    printf 'daemon: not checked (no docker CLI)\n'
    printf 'project: %s\n' "${PROJECT}"
    printf 'note: nothing was read and nothing was changed.\n'
    return 0
  fi
  if docker info >/dev/null 2>&1; then
    printf 'daemon: reachable\n'
  else
    printf 'daemon: not reachable (the docker CLI is installed, the daemon did not answer)\n'
  fi
  cli="$(compose_cli)" || cli=""
  if [ -z "${cli}" ]; then
    printf 'compose: no compose CLI (neither `docker compose` nor `docker-compose`)\n'
    printf 'project: %s\n' "${PROJECT}"
    return 0
  fi
  printf 'compose: %s\n' "${cli}"
  printf 'project: %s\n' "${PROJECT}"
  if [ -z "${COMPOSE_FILE}" ]; then
    # No proven checkout, so there is no compose file to read: the report says so
    # instead of running `ps` against an empty -f argument.
    printf 'file: (none: no candidate holds both docker-compose.yml and a docker CLI)\n'
    printf 'note: nothing was read and nothing was changed.\n'
    return 0
  fi
  printf 'file: %s\n' "${COMPOSE_FILE}"
  if [ -n "${ENV_FILE}" ]; then
    printf 'env-file: %s\n' "${ENV_FILE}"
  else
    printf 'env-file: none (compose keeps its ${VAR:-default} ports)\n'
  fi
  printf 'command: %s ps\n' "$(compose_prefix)"
  printf 'services:\n'
  # `ps` is the read-only half of compose: an empty answer means nothing is up.
  # It runs on the same prefix the line above printed — project name and env
  # file travel as arguments, so the report reads the project this call means.
  ps_argv=("-p" "${PROJECT}")
  if [ -n "${ENV_FILE}" ]; then
    ps_argv+=("--env-file" "${ENV_FILE}")
  fi
  ps_argv+=("-f" "${COMPOSE_FILE}" "ps")
  # shellcheck disable=SC2086 # $cli is the compose CLI that compose_cli just
  # resolved, two words or one, never a user path; it splits by design here.
  ${cli} "${ps_argv[@]}" 2>/dev/null ||
    printf '  (no answer from compose)\n'
  return 0
}

# @function public_deploy_env
# Export the composed public names for a public "auto" deploy, so compose
# interpolates coder-<suffix>.<base> instead of its LAN fallbacks. The three states
# of STACK_PUBLIC_HOSTS are the whole rule: empty exports nothing (the stack stays
# LAN-only), an explicit list exports nothing (the file is honoured verbatim), and
# `auto` is the only state that derives — in that key or in the bootstrap bookkeeping
# key STACK_PUBLIC_HOSTS_MODE, in the process environment or in the env file. The
# stable stack carries no environment label unless the operator set one, so this
# never invents one. Pure env work: nothing is written to a file, docker is never
# called, and no value the operator set by hand is changed.
# Globals:
#   ENV_FILE, COMPOSE_FILE, STACK_PUBLIC_HOSTS, STACK_PUBLIC_HOSTS_MODE,
#   STACK_ENV_LABEL, and the naming keys domain.sh reads (STACK_DOMAIN_BASE,
#   STACK_SUBDOMAIN_SUFFIX, STACK_*_NAME); JSON_MODE via warn
# Arguments:
#   $1 - env file compose will read; empty resolves it the way report_urls does
# Outputs:
#   STACK_ENV_LABEL, STACK_PUBLIC_HOSTS, the ten STACK_*_URL keys and any naming
#   part the file carries, exported into the process environment; note:/warning:
#   lines when no name composes
# Returns:
#   0 always
public_deploy_env() {
  local env_src="${1:-}" auto=0 want label key value hosts line
  if [[ -z ${env_src} ]]; then
    env_src="${ENV_FILE:-$(dirname "${COMPOSE_FILE:-/nonexistent}")/.env}"
  fi

  for want in "${STACK_PUBLIC_HOSTS:-}" "${STACK_PUBLIC_HOSTS_MODE:-}"; do
    if [[ ${want} == auto ]]; then
      auto=1
    fi
  done
  if [[ -f ${env_src} ]]; then
    for want in "$(env_get "${env_src}" STACK_PUBLIC_HOSTS)" \
      "$(env_get "${env_src}" STACK_PUBLIC_HOSTS_MODE)"; do
      if [[ ${want} == auto ]]; then
        auto=1
      fi
    done
  fi
  if [[ ${auto} != 1 ]]; then
    return 0
  fi

  # domain.sh reads the process environment and nothing else, so the naming parts the
  # operator put in the file have to travel there first: composing from the baked
  # defaults while the file names another zone would export names nobody owns.
  for key in STACK_DOMAIN_BASE STACK_SUBDOMAIN_SUFFIX STACK_DASHBOARD_NAME \
    STACK_CODER_NAME STACK_KASM_NAME STACK_LITELLM_NAME STACK_HERMES_NAME \
    STACK_GRAFANA_NAME STACK_INFISICAL_NAME \
    STACK_NOTEDISCOVERY_NAME STACK_ANCHOR_NAME STACK_DRAWIO_NAME; do
    if [[ -z ${!key+set} ]]; then
      value="$(env_get "${env_src}" "${key}")"
      if [[ -n ${value} ]]; then
        export "${key}=${value}"
      fi
    fi
  done

  # The label is the operator's, never this script's: the process environment first,
  # then the file, then nothing, which is the unlabelled stable shape.
  label="${STACK_ENV_LABEL:-}"
  if [[ -z ${label} && -f ${env_src} ]]; then
    label="$(env_get "${env_src}" STACK_ENV_LABEL)"
  fi
  export STACK_ENV_LABEL="${label}"

  hosts="$(public_hosts_default)"
  if [[ -z ${hosts} ]]; then
    warn "public auto mode composed no name from ${env_src}: this deploy stays LAN-only"
    note "set STACK_DOMAIN_BASE (with STACK_SUBDOMAIN_SUFFIX and STACK_ENV_LABEL) in that file, or list the names by hand in STACK_PUBLIC_HOSTS"
    return 0
  fi
  export STACK_PUBLIC_HOSTS="${hosts}"
  while IFS= read -r line; do
    [[ -n ${line} ]] || continue
    key="${line%%=*}"
    value="${line#*=}"
    case "${key}" in
      STACK_DASHBOARD_URL) export STACK_DASHBOARD_URL="${value}" ;;
      STACK_CODER_URL) export STACK_CODER_URL="${value}" ;;
      STACK_KASM_URL) export STACK_KASM_URL="${value}" ;;
      STACK_LITELLM_URL) export STACK_LITELLM_URL="${value}" ;;
      STACK_HERMES_URL) export STACK_HERMES_URL="${value}" ;;
      STACK_GRAFANA_URL) export STACK_GRAFANA_URL="${value}" ;;
      STACK_INFISICAL_URL) export STACK_INFISICAL_URL="${value}" ;;
      STACK_NOTEDISCOVERY_URL) export STACK_NOTEDISCOVERY_URL="${value}" ;;
      STACK_ANCHOR_URL) export STACK_ANCHOR_URL="${value}" ;;
      STACK_DRAWIO_URL) export STACK_DRAWIO_URL="${value}" ;;
    esac
  done < <(public_urls_default)
  return 0
}

# @function report_urls
# Print where the running stack can be opened (dashboard, Coder, LiteLLM, Kasm,
# Hermes, Grafana, Prometheus), then where the dashboard password lives and one
# command worth running next.
# Globals:
#   ENV_FILE, COMPOSE_FILE, STACK_DASHBOARD_URL, STACK_CODER_URL, STACK_KASM_URL,
#   STACK_LITELLM_URL, STACK_HERMES_URL, GRAFANA_URL, PROMETHEUS_URL,
#   STACK_INFISICAL_URL (each preferred over the file when exported)
# Arguments:
#   None
# Outputs:
#   URL lines, then the password-location and next-step lines
# Returns:
#   0
report_urls() {
  local host coder_port litellm_port kasm_port dash_port hermes_port grafana_port prom_port
  local infisical_port
  local coder_url litellm_url dash_url hermes_url kasm_url grafana_url prom_url env_src
  local infisical_url
  host=""
  # The env file is where these keys live: compose interpolates them from --env-file
  # when one is named and from the .env beside the compose file when it is not, so
  # the same lookup works for both modes. An exported value wins over the file,
  # because that is what an auto deploy gets composed for it.
  env_src="${ENV_FILE:-}"
  if [ -z "${env_src}" ]; then
    env_src="$(dirname "${COMPOSE_FILE:-/nonexistent}")/.env"
  fi
  if [ -f "${env_src}" ]; then
    host="$(env_get "${env_src}" STACK_LAN_HOST)"
  fi
  [ -n "${host}" ] || host="localhost"
  coder_port="$(env_get "${env_src}" CODER_HTTP_PORT)"
  litellm_port="$(env_get "${env_src}" LITELLM_PORT)"
  kasm_port="$(env_get "${env_src}" KASM_UI_PORT)"
  dash_port="$(env_get "${env_src}" HOMEPAGE_HTTPS_PORT)"
  hermes_port="$(env_get "${env_src}" HERMES_WEBAPP_PORT)"
  grafana_port="$(env_get "${env_src}" GRAFANA_PORT)"
  prom_port="$(env_get "${env_src}" PROMETHEUS_PORT)"
  infisical_port="$(env_get "${env_src}" INFISICAL_PORT)"
  coder_url="${STACK_CODER_URL:-$(env_get "${env_src}" STACK_CODER_URL)}"
  litellm_url="${STACK_LITELLM_URL:-$(env_get "${env_src}" STACK_LITELLM_URL)}"
  dash_url="${STACK_DASHBOARD_URL:-$(env_get "${env_src}" STACK_DASHBOARD_URL)}"
  hermes_url="${STACK_HERMES_URL:-$(env_get "${env_src}" STACK_HERMES_URL)}"
  kasm_url="${STACK_KASM_URL:-$(env_get "${env_src}" STACK_KASM_URL)}"
  grafana_url="${GRAFANA_URL:-$(env_get "${env_src}" GRAFANA_URL)}"
  prom_url="${PROMETHEUS_URL:-$(env_get "${env_src}" PROMETHEUS_URL)}"
  infisical_url="${STACK_INFISICAL_URL:-$(env_get "${env_src}" STACK_INFISICAL_URL)}"
  printf 'dashboard: %s\n' "${dash_url:-https://${host}:${dash_port:-443}}"
  printf 'coder:     %s\n' "${coder_url:-https://${host}:${coder_port:-3001}}"
  printf 'litellm:   %s\n' "${litellm_url:-http://${host}:${litellm_port:-4000}}"
  printf 'kasm:      %s\n' "${kasm_url:-https://${host}:${kasm_port:-4443}}"
  printf 'hermes:    %s\n' "${hermes_url:-http://${host}:${hermes_port:-9120}}"
  # The two observability endpoints print on the same column. Prometheus is
  # published on 127.0.0.1 only (SECURITY.md keeps metrics off the LAN), so the
  # line names the loopback host instead of ${host}, which would send an
  # operator to an address that never answers.
  printf 'grafana:   %s\n' "${grafana_url:-http://${host}:${grafana_port:-3005}}"
  printf 'prom:      %s (loopback-only: 127.0.0.1, not published on the LAN)\n' \
    "${prom_url:-http://127.0.0.1:${prom_port:-9090}}"
  # The vault's row prints on the same column whether or not the `secrets`
  # profile is up, the way the two observability rows do. Its port is published
  # plainly (a workspace reaches the host through the host-gateway), so the row
  # names ${host} rather than the loopback address.
  printf 'infisical: %s\n' "${infisical_url:-http://${host}:${infisical_port:-8182}}"
  printf 'password:  the dashboard login password is HOMEPAGE_AUTH_PASSWORD in %s (rotate it with bazelisk run //scripts:dashboard-password)\n' \
    "${env_src}"
  printf 'next:      bazelisk run //scripts:prod-stack -- logs --tail 200 coder\n'
}

# @function run_compose
# Run one compose command against the resolved project, printing it first.
# Globals:
#   PROJECT, COMPOSE_FILE, ENV_FILE, OBSERVABILITY_ENABLED (via
#   compose_observability_args), INFISICAL_ENABLED (via compose_infisical_args),
#   VOICE_ENABLED (via compose_voice_args)
# Arguments:
#   $1... - the compose subcommand and its arguments
# Outputs:
#   The command line and whatever compose prints
# Returns:
#   1 with a note when no compose CLI exists, otherwise compose's status
run_compose() {
  local cli=""
  local -a argv=()
  local -a prof=()
  local -a sec=()
  if ! cli="$(compose_cli)"; then
    printf 'error: no compose CLI (neither `docker compose` nor `docker-compose`)\n' >&2
    return 1
  fi
  # The project name and the two files travel as arguments on every subcommand.
  # Without -p compose addresses the project named after the folder it was called
  # from, which is whichever stack that folder happens to name: a run that means
  # one project must never land on another by way of a cwd nobody chose.
  argv=("-p" "${PROJECT}")
  if [ -n "${ENV_FILE}" ]; then
    argv+=("--env-file" "${ENV_FILE}")
  fi
  # The profile sits with the project selector, before -f, so the printed line
  # keeps the shape the suites pin: the bundle is addressed on every verb or on
  # none, `up` and `down` included.
  read -r -a prof <<<"$(compose_observability_args)"
  argv+=("${prof[@]}")
  read -r -a sec <<<"$(compose_infisical_args)"
  argv+=("${sec[@]}")
  # The same word compose_prefix prints, so the reported command and the argv
  # this one runs agree on the profile.
  read -r -a voice <<<"$(compose_voice_args)"
  argv+=("${voice[@]}")
  argv+=("-f" "${COMPOSE_FILE}")
  argv+=("$@")
  if [ "${JSON_MODE:-}" = "1" ]; then
    printf 'run: %s %s\n' "${cli}" "${argv[*]}" >&2
  else
    printf 'run: %s %s\n' "${cli}" "${argv[*]}"
  fi
  # shellcheck disable=SC2086 # $cli is the two-word `docker compose` or the one
  # word `docker-compose` that compose_cli resolved; it is never a user path.
  ${cli} "${argv[@]}"
}

# @function main
# Parse argv, resolve the root, and dispatch one subcommand.
# Globals:
#   PROJECT, COMPOSE_FILE, ENV_FILE, LOG_TAIL, LOG_FOLLOW, CONFIRMED, JSON_MODE,
#   INFISICAL_ENABLED (through infisical_enabled and infisical_pull, on `up` only)
# Arguments:
#   $* - optional flags, one subcommand, that subcommand's arguments, and the
#     same flags again (a leading `-` is what makes a word an option)
# Outputs:
#   The usage block, the report, or the compose output
# Returns:
#   0, or 1 (refused or failed), 2 (no subcommand given), 5 (unresolvable root)
main() {
  local -a rest=()
  local -a services=()
  local root="" action="" vault_env=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        usage
        return 0
        ;;
      --json)
        JSON_MODE=1
        export JSON_MODE
        ;;
      -y | --yes | --force) CONFIRMED=1 ;;
      --tail)
        [ "$#" -ge 2 ] || die "--tail needs a line count"
        LOG_TAIL="$2"
        shift
        ;;
      --follow) LOG_FOLLOW=1 ;;
      -p | --project-name)
        [ "$#" -ge 2 ] || die "--project-name needs a project name"
        PROJECT="$2"
        shift
        ;;
      -f | --file)
        [ "$#" -ge 2 ] ||
          die "--file needs a compose file (-f always names the compose file; --follow is the flag that follows logs)"
        COMPOSE_FILE="$2"
        shift
        ;;
      -e | --env-file)
        [ "$#" -ge 2 ] || die "--env-file needs an env file"
        ENV_FILE="$2"
        shift
        ;;
      -*)
        usage
        die "prod-stack: unknown option '$1' (try --help)"
        ;;
      *)
        rest+=("$1")
        ;;
    esac
    shift
  done

  if [ "${#rest[@]}" -eq 0 ]; then
    usage
    return 2
  fi

  # The first bare word is the subcommand; `logs` keeps the rest as service names
  # and every other subcommand takes none, so a typo cannot quietly become an
  # argument that gets ignored.
  action="${rest[0]}"
  case "${action}" in
    up | down | status | logs | reset) ;;
    *)
      usage
      die "prod-stack: unknown subcommand '${action}' (try --help)"
      ;;
  esac

  if [ "${action}" != "logs" ] && [ "${#rest[@]}" -gt 1 ]; then
    usage
    die "prod-stack: '${action}' takes no arguments (the subcommand is the first bare word)"
  fi

  if [ "${action}" = "logs" ] && [ "${#rest[@]}" -gt 1 ]; then
    services=("${rest[@]:1}")
  fi

  root="$(resolve_repo_root)" || {
    # `status` reads nothing and changes nothing, so it still reports on a host
    # where no checkout could be proven; anything that would drive compose cannot
    # guess where the compose file is, and stops instead.
    if [ "${action}" = "status" ]; then
      section "Status"
      report_stack
      summary
      return 0
    fi
    return 5
  }
  if [ -z "${COMPOSE_FILE}" ]; then
    COMPOSE_FILE="${root}/docker-compose.yml"
  fi

  case "${action}" in
    status)
      section "Status"
      report_stack
      ;;
    up)
      section "Compose"
      phase "compose up"
      repair_stale_runfiles "${root}" 0 || true
      # The coder service bind-mounts the host's /etc/timezone and /etc/localtime
      # read-only, both with bind.create_host_path: false, so on a host that ships
      # neither the daemon refuses the create mid-`up` with
      # `bind source path does not exist: /etc/timezone`. That line names no remedy,
      # and the db logs this verb dumps on a failed up say nothing about it, so ask
      # the same question here — before the vault is dialed or a container is
      # created — and print the host command that grows the file.
      # Ubuntu 26.04's tzdata retires /etc/timezone outright: its postinst deletes the
      # file and dpkg-reconfigure tzdata no longer writes it, so a current LTS host can
      # lack the path while /etc/localtime stays a healthy link. Fill that one gap with a
      # stack-owned stand-in first, handing it the operator's TZ pin so the file and the
      # TZ compose is about to pass the container agree. A path occupied by the old
      # short-form leftover, and a host that cannot name a zone at all, still refuse in
      # the check below.
      host_timezone_bind_source "" \
        "$(env_get "${ENV_FILE:-$(dirname "${COMPOSE_FILE}")/.env}" TZ)" || true
      host_clock_files_report "${COMPOSE_FILE}" ||
        die "compose up refused: this host lacks a clock file the coder service mounts read-only (the fix is the note above)"
      # Advisory, and silent on a host that has promised nothing: a box that systemd or
      # apt has already scheduled to go down takes this bring-up, and any agent session
      # attached to it, down with it, and nothing else in this verb would ever mention
      # the promise. It never refuses the up — bringing the stack back is exactly what
      # you want to do on a host that has been rebooting.
      host_reboot_scheduled_report || true
      # Only `up` interpolates: the exports have to be in place before the first
      # compose call here, and status/logs must stay byte-identical on a host that
      # is configured for public mode. No --env-file means the .env beside the
      # compose file, which is what the function resolves for itself.
      public_deploy_env "${ENV_FILE}"
      # The vault is the source of record for the managed credentials when the flag
      # is on, so refresh the very file compose is about to interpolate: a key
      # rotated in Infisical then reaches coder, litellm, homepage, hermes, grafana
      # and searxng on this bring-up instead of waiting for a human to run the pull
      # verb. Off is the shipped default and the branch never runs, so a stack that
      # never opted in reads and prints exactly what it did before. A vault that
      # cannot be reached must not hold the stable stack down: one warning, and the
      # env file keeps the credentials it already has.
      vault_env="${ENV_FILE:-$(dirname "${COMPOSE_FILE}")/.env}"
      if infisical_enabled "${vault_env}"; then
        phase "vault: refreshing the env file from Infisical"
        if ! infisical_pull "${vault_env}"; then
          warn "the env file was not refreshed from Infisical; ${vault_env} keeps the credentials it already has - retry with bazelisk run //scripts:infisical -- pull"
        fi
      fi
      compose_up_or_diagnose_db
      restart_coder_if_pg_auth_failed
      start_coder_agents_wait "${root}"
      if [[ -t 0 ]]; then
        host_dns_report /etc/resolv.conf github.com || true
      fi
      section "Endpoints"
      report_urls
      ;;
    down)
      section "Compose"
      phase "compose down"
      run_compose down --remove-orphans
      ;;
    logs)
      section "Logs"
      phase "compose logs"
      if [ "${LOG_FOLLOW}" = "1" ]; then
        run_compose logs -f --tail "${LOG_TAIL}" ${services[@]+"${services[@]}"}
      else
        run_compose logs --tail "${LOG_TAIL}" ${services[@]+"${services[@]}"}
      fi
      ;;
    reset)
      if [ "${CONFIRMED}" != "1" ]; then
        log "reset refused: pass --yes to confirm destroying the ${PROJECT} volumes"
        summary
        return 1
      fi
      section "Compose"
      phase "compose down --volumes"
      run_compose down --volumes --remove-orphans
      ;;
  esac
  summary
}

if [[ ${BASH_SOURCE[0]} == "${0}" ]]; then
  main "$@"
fi
