#!/usr/bin/env bash
# shellcheck shell=bash
#
# ## dev-stack.sh — drive one isolated compose project (up, down, status, logs, reset).
#
# The dev stack is a second copy of the stack: its own compose project name, so its
# own volumes and networks, and — with --env-file — its own host ports. That is what
# lets a stack-affecting change be checked without taking the stable instance down.
#
# What is decided here:
#
# 1. Which compose project the command addresses. `docker compose` needs one name per
#    invocation because docker-compose.yml declares no top-level `name:` key, and the
#    name is what namespaces volumes and networks. It defaults to `evo-t1-dev`;
#    `--project-name <name>` (or `-p <name>`) renames it.
#
# 2. Which compose file and env file that call uses. The project name only isolates
#    half of the stack: host ports are `${VAR:-default}` interpolations
#    (CODER_HTTP_PORT, LITELLM_PORT, KASM_UI_PORT, HOMEPAGE_HTTP_PORT, …), so two
#    stacks on one box need different numbers to come up at the same time.
#    `--env-file <file>` names one. With nothing named, the dev project takes
#    `<root>/dev-stack.env` when that file exists and every other project gets no
#    `--env-file` at all, so a run that addresses a different stack keeps the dev
#    port numbers out of it and resolves the ports the way a plain
#    `docker compose` call would. Naming a stack is therefore enough to address it.
#
# 3. Where the repo root is. Bazel runs this from a sandbox or a runfiles copy that
#    holds *copies* of the repo, so the root is read from ${REPO_ROOT:-} /
#    ${BUILD_WORKSPACE_DIRECTORY:-} / ${GITHUB_WORKSPACE:-} / $PWD and then PROVEN by
#    two probes: the compose file must exist and `docker` must be on PATH. `bazelisk
#    run` sets BUILD_WORKSPACE_DIRECTORY to the real checkout; that candidate has to
#    beat $PWD, because Bazel's cwd is the runfiles tree, which has docker-compose.yml
#    but not gitignored `.env` or bazelignored proxy/certs/. Relative compose bind
#    mounts resolve next to the compose file, so a runfiles compose file makes Docker
#    create missing sources as directories and then fail mounting them onto nginx
#    files. Neither probe alone is enough — a copy of the repo has the file but no
#    daemon, and the real checkout has both. An unproven root is reported as
#    `unresolvable repo root` and nothing runs: a stack that starts from a directory
#    nobody chose is worse than one that does not start.
#
# `status` is read-only and reports the Docker provider's reachability instead of
# failing when no daemon answers, which is the normal state inside the sandbox.
# `reset` is the one command that destroys volumes, so it stops and asks for
# `--yes` first; without it, nothing is destroyed.
#
# Public names come from the env file, and `up` only derives them when that file
# asks for it: `auto` in STACK_PUBLIC_HOSTS, or in the bootstrap bookkeeping key
# STACK_PUBLIC_HOSTS_MODE, means compose gets the composed names exported into the
# process environment (with STACK_ENV_LABEL=dev for the dev project, so this stack
# reads coder-dev-<suffix>.<base> while the stable one keeps coder-<suffix>.<base>).
# An empty STACK_PUBLIC_HOSTS exports nothing — the stack stays LAN-only — and a
# hand-written list is passed through verbatim, also with nothing exported: only
# `auto` composes, and this script never rewrites a value in the file.
#
# Usage (Bazel is the entry point; every example below is the whole command):
#   bazelisk run //scripts:dev-stack -- up
#   bazelisk run //scripts:dev-stack -- status
#   bazelisk run //scripts:dev-stack -- status --project-name evo-t1-review
#   bazelisk run //scripts:dev-stack -- logs --tail 200 coder
#   bazelisk run //scripts:dev-stack -- logs --follow --tail 200 coder litellm
#   bazelisk run //scripts:dev-stack -- down
#   bazelisk run //scripts:dev-stack -- reset --yes
#
# Options (accepted before or after the subcommand):
#   -p, --project-name <name>  compose project to address, default evo-t1-dev
#   -f, --file <file>          compose file, default <root>/docker-compose.yml
#   -e, --env-file <file>      env file carrying the host ports and the
#                              public-mode keys (STACK_PUBLIC_HOSTS /
#                              STACK_PUBLIC_HOSTS_MODE). With nothing
#                              named, only the dev project gets one (dev-stack.env,
#                              when it exists): a run aimed at any other project
#                              never inherits the dev port numbers.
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

PROJECT="evo-t1-dev"
# The project whose host ports come from dev-stack.env. Any other project is a
# stack of its own, and its ports live in .env beside the compose file.
DEV_PROJECT="evo-t1-dev"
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
usage: bazelisk run //scripts:dev-stack -- [--project-name <name>] [--file <file>] [--env-file <file>]
                 [--tail <n>] [--follow] [--json] [--yes]
                 <up | down | status | logs [service...]> [same flags]

  up            docker compose up -d for the project, re-apply the Postgres
                role password from .env, bounce coder if it was failing auth,
                then the URL summary. With INFISICAL_ENABLED on, the env file
                is refreshed from the vault before compose renders; a vault
                that cannot be reached is one warning and the bring-up
                continues. When the env file asks for public mode
                (STACK_PUBLIC_HOSTS=auto, or STACK_PUBLIC_HOSTS_MODE=auto), the
                composed public names and STACK_ENV_LABEL=dev are exported for
                that compose run; an empty value or a hand-written list exports
                nothing.
  down          stop the project and keep its volumes
  status        read-only report: compose CLI, daemon, project, services
  logs          print compose logs (default: the last 100 lines per service;
                trailing words name the services to read)
  reset         stop the project AND destroy its volumes; needs --yes

Options: -p/--project-name (default evo-t1-dev, the dev stack; name the stable
project to drive that one), -f/--file, -e/--env-file (only the dev project gets a
default: dev-stack.env, when it exists; any other project gets none, so compose
reads its own .env, which is also where STACK_PUBLIC_HOSTS and STACK_ENV_LABEL
live), --tail, --follow (logs only), --json, -y/--yes, -h/--help. A
bare word is a subcommand: only `logs` takes trailing words, and they name
services.

Examples (each line is the whole command, run from the repo root):
  bazelisk run //scripts:dev-stack -- status
  bazelisk run //scripts:dev-stack -- status --project-name evo-t1-review
  bazelisk run //scripts:dev-stack -- up --project-name evo-t1-coder-stack
  bazelisk run //scripts:dev-stack -- logs --tail 200 coder
  bazelisk run //scripts:dev-stack -- logs --follow --tail 200 coder litellm
  bazelisk run //scripts:dev-stack -- up
  bazelisk run //scripts:dev-stack -- reset --yes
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

# @function default_env_file
# Print the env file whose port numbers this run should interpolate. An explicit
# --env-file always wins; the dev project takes dev-stack.env when it exists; any
# other project gets nothing here, so compose reads the .env beside the compose
# file exactly as a plain `docker compose` call would. One file can only carry one
# set of host ports, and the two stacks share a host: handing the dev overrides to
# a run that names a different project would republish that stack on the dev ports
# and move the dashboard links off the origin the browser uses.
# Globals:
#   ENV_FILE, DEV_PROJECT
# Arguments:
#   $1 - the repo root to look under
#   $2 - the compose project this run addresses
# Outputs:
#   The chosen file on stdout, or nothing when this run has no file of its own
# Returns:
#   0
default_env_file() {
  local root="${1}"
  local project="${2}"

  if [[ -n ${ENV_FILE} ]]; then
    printf '%s\n' "${ENV_FILE}"
    return 0
  fi

  if [[ ${project} != "${DEV_PROJECT}" ]] || [[ ! -f "${root}/dev-stack.env" ]]; then
    return 0
  fi

  printf '%s\n' "${root}/dev-stack.env"
}

# @function public_deploy_env
# Export the composed public names for a public "auto" deploy, so compose
# interpolates coder-dev-<suffix>.<base> instead of its LAN fallbacks. The three
# states of STACK_PUBLIC_HOSTS are the whole rule: empty exports nothing (the stack
# stays LAN-only), an explicit list exports nothing (the file is honoured verbatim),
# and `auto` is the only state that derives — in that key or in the bootstrap
# bookkeeping key STACK_PUBLIC_HOSTS_MODE, in the process environment or in the env
# file. Pure env work: nothing is written to a file, docker is never called, and no
# value the operator set by hand is changed.
# Globals:
#   PROJECT, DEV_PROJECT, ENV_FILE, COMPOSE_FILE, STACK_PUBLIC_HOSTS,
#   STACK_PUBLIC_HOSTS_MODE, STACK_ENV_LABEL, and the naming keys domain.sh reads
#   (STACK_DOMAIN_BASE, STACK_SUBDOMAIN_SUFFIX, STACK_*_NAME); JSON_MODE via warn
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

  # The label: this process already carries one, else the file's, else the dev
  # default — which belongs to the dev project only. A run that names another
  # project (--project-name evo-t1-review) is a stack of its own and gets no label.
  label="${STACK_ENV_LABEL:-}"
  if [[ -z ${label} && -f ${env_src} ]]; then
    label="$(env_get "${env_src}" STACK_ENV_LABEL)"
  fi
  if [[ -z ${label} && ${PROJECT} == "${DEV_PROJECT}" ]]; then
    label="dev"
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

# @function compose_prefix
# Print the argv that addresses the project: the CLI, the project name, and the
# two files. The project name travels as an argument and never as an environment
# variable, so `status` and `logs` can be checked against one printed command.
# Globals:
#   PROJECT, COMPOSE_FILE, ENV_FILE, OBSERVABILITY_ENABLED (via
#   compose_observability_args, which also reads ENV_FILE/COMPOSE_FILE itself),
#   INFISICAL_ENABLED (via compose_infisical_args, same resolution)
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
  # The three routing options ride the same off-by-default gate, one profile
  # word each, appended after the bundles: litellm, switchyard, switchyard-api,
  # pair. A flag no operator set keeps its service out of the argv.
  read -r -a sy <<<"$(compose_switchyard_args)"
  argv+=("${sy[@]}")
  read -r -a syapi <<<"$(compose_switchyard_api_args)"
  argv+=("${syapi[@]}")
  read -r -a pair <<<"$(compose_pair_args)"
  argv+=("${pair[@]}")
  # The voice profile rides the same off-by-default gate, keyed on VOICE_ENABLED.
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
    printf 'env-file: none (compose reads the .env beside that file, or its ${VAR:-default} ports)\n'
  fi
  printf 'command: %s ps\n' "$(compose_prefix)"
  printf 'services:\n'
  # `ps` is the read-only half of compose: an empty answer means nothing is up.
  $(compose_cli) -p "${PROJECT}" -f "${COMPOSE_FILE}" ps 2>/dev/null ||
    printf '  (no answer from compose)\n'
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
  local infisical_port switchyard_port switchyard_api_port pair_port decision_host decision_port
  local coder_url litellm_url dash_url hermes_url kasm_url grafana_url prom_url env_src
  local infisical_url switchyard_url switchyard_api_url pair_url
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
  switchyard_port="$(env_get "${env_src}" SWITCHYARD_PORT)"
  switchyard_api_port="$(env_get "${env_src}" SWITCHYARD_API_PORT)"
  pair_port="$(env_get "${env_src}" PAIR_PORT)"
  decision_host="$(env_get "${env_src}" DECISION_HOST)"
  decision_port="$(env_get "${env_src}" DECISION_PORT)"
  coder_url="${STACK_CODER_URL:-$(env_get "${env_src}" STACK_CODER_URL)}"
  litellm_url="${STACK_LITELLM_URL:-$(env_get "${env_src}" STACK_LITELLM_URL)}"
  dash_url="${STACK_DASHBOARD_URL:-$(env_get "${env_src}" STACK_DASHBOARD_URL)}"
  hermes_url="${STACK_HERMES_URL:-$(env_get "${env_src}" STACK_HERMES_URL)}"
  kasm_url="${STACK_KASM_URL:-$(env_get "${env_src}" STACK_KASM_URL)}"
  grafana_url="${GRAFANA_URL:-$(env_get "${env_src}" GRAFANA_URL)}"
  prom_url="${PROMETHEUS_URL:-$(env_get "${env_src}" PROMETHEUS_URL)}"
  infisical_url="${STACK_INFISICAL_URL:-$(env_get "${env_src}" STACK_INFISICAL_URL)}"
  switchyard_url="${SWITCHYARD_URL:-$(env_get "${env_src}" SWITCHYARD_URL)}"
  switchyard_api_url="${SWITCHYARD_API_URL:-$(env_get "${env_src}" SWITCHYARD_API_URL)}"
  pair_url="${PAIR_URL:-$(env_get "${env_src}" PAIR_URL)}"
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
  # The three opt-in routing options take the same shape: the row exists
  # whether or not the profile is up, so the operator sees where the option
  # would listen before the flag is ever turned on.
  printf 'switchyard:     %s\n' "${switchyard_url:-http://${host}:${switchyard_port:-4001}}"
  printf 'switchyard-api: %s\n' "${switchyard_api_url:-http://${host}:${switchyard_api_port:-4002}}"
  printf 'pair:           %s\n' "${pair_url:-http://${host}:${pair_port:-1234}}"
  # The Decision classifier is box-side, not a compose service: its row prints
  # only once the operator has named a box, and the row says where the model
  # answers through the front door's pass-through.
  if [ -n "${decision_host}" ]; then
    printf 'decision:       %s (box-side, behind the /v1/decisions pass-through at the litellm front door)\n' \
      "http://${decision_host}:${decision_port:-8889}"
  fi
  printf 'password:  the dashboard login password is HOMEPAGE_AUTH_PASSWORD in %s (rotate it with bazelisk run //scripts:dashboard-password)\n' \
    "${env_src}"
  printf 'next:      bazelisk run //scripts:dev-stack -- logs --tail 200 coder\n'
}

# @function run_compose
# Run one compose command against the resolved project, printing it first.
# Globals:
#   PROJECT, COMPOSE_FILE, ENV_FILE, OBSERVABILITY_ENABLED (via
#   compose_observability_args), INFISICAL_ENABLED (via compose_infisical_args),
#   SWITCHYARD_ENABLED, SWITCHYARD_API_ENABLED, PAIR_ENABLED (via the three
#   routing compose_*_args helpers)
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
  # from, which on the stack host is the stable stack: a dev run would then stop
  # the services it was never meant to touch.
  argv=("-p" "${PROJECT}")
  if [ -n "${ENV_FILE}" ]; then
    argv+=("--env-file" "${ENV_FILE}")
  fi
  # The profile sits with the project selector, before -f, so the printed line
  # stays the shape `compose -p <project> [--env-file f] [--profile observability]
  # [--profile secrets] -f <file> <verb>` that the suites pin: each bundle is
  # either addressed on every verb or on none, `up` and `down` included. The
  # three routing options append their profile words after the two bundles,
  # each one still off by default.
  read -r -a prof <<<"$(compose_observability_args)"
  argv+=("${prof[@]}")
  read -r -a sec <<<"$(compose_infisical_args)"
  argv+=("${sec[@]}")
  read -r -a sy <<<"$(compose_switchyard_args)"
  argv+=("${sy[@]}")
  read -r -a syapi <<<"$(compose_switchyard_api_args)"
  argv+=("${syapi[@]}")
  read -r -a pair <<<"$(compose_pair_args)"
  argv+=("${pair[@]}")
  # The voice profile is one word on the same gate, so `up` and `down` address
  # the service on the words `status` prints.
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

# @function routing_image_build_gate
# Build the images behind the opt-in routing options before the `up` that is
# about to start them, so a flag flipped on in the env file cannot make the up
# fail on a missing image. Each option stays independent: a flag that is off
# leaves its image neither inspected nor built, and an image that is already in
# the store is not rebuilt. The build rides run_compose, whose argv already
# carries every profile word this project selected, so the service is addressed
# on the same words as the up that follows it.
# Globals:
#   PROJECT, COMPOSE_FILE, ENV_FILE, SWITCHYARD_ENABLED, SWITCHYARD_API_ENABLED,
#   PAIR_ENABLED (each resolved through routing_flag_on, which prefers an
#   exported flag over the env file)
# Arguments:
#   $1 - env file that carries the keys; defaults to $ENV_FILE, then the .env
#     beside COMPOSE_FILE, the file compose itself will read
# Outputs:
#   One phase line when at least one image has to build; nothing otherwise
# Returns:
#   1 when a requested build failed, 0 otherwise
routing_image_build_gate() {
  local -a missing=()
  # One flag beside the image its service builds, in the same off-by-default
  # order the profile words append to the compose argv. routing_flag_on holds
  # the exported-wins-then-env-file precedence the compose profile helpers
  # share, so this gate and the argv agree on which options are on.
  if [ -n "$(routing_flag_on SWITCHYARD_ENABLED "${1:-}")" ] && ! docker image inspect evo-t1-switchyard >/dev/null 2>&1; then
    missing+=("switchyard")
  fi
  if [ -n "$(routing_flag_on SWITCHYARD_API_ENABLED "${1:-}")" ] && ! docker image inspect evo-t1-switchyard-api >/dev/null 2>&1; then
    missing+=("switchyard-api")
  fi
  if [ -n "$(routing_flag_on PAIR_ENABLED "${1:-}")" ] && ! docker image inspect evo-t1-pair >/dev/null 2>&1; then
    missing+=("pair")
  fi
  if [ "${#missing[@]}" -eq 0 ]; then
    return 0
  fi
  phase "build: the routing options need their images before the up"
  run_compose build "${missing[@]}"
}

# @function main
# Parse argv, resolve the root, and dispatch one subcommand.
# Globals:
#   PROJECT, COMPOSE_FILE, ENV_FILE, LOG_TAIL, LOG_FOLLOW, CONFIRMED, JSON_MODE,
#   INFISICAL_ENABLED (through infisical_enabled and infisical_pull, on `up`
#   only), SWITCHYARD_ENABLED, SWITCHYARD_API_ENABLED, PAIR_ENABLED (through
#   routing_image_build_gate, on `up` only)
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
        die "dev-stack: unknown option '$1' (try --help)"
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
      die "dev-stack: unknown subcommand '${action}' (try --help)"
      ;;
  esac

  if [ "${action}" != "logs" ] && [ "${#rest[@]}" -gt 1 ]; then
    usage
    die "dev-stack: '${action}' takes no arguments (the subcommand is the first bare word)"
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
  if [[ -z ${COMPOSE_FILE} ]]; then
    COMPOSE_FILE="${root}/docker-compose.yml"
  fi
  ENV_FILE="$(default_env_file "${root}" "${PROJECT}")"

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
      # is configured for public mode.
      public_deploy_env "${ENV_FILE}"
      # The vault is the source of record for the managed credentials when the flag
      # is on, so refresh the very file compose is about to interpolate: a key
      # rotated in Infisical then reaches coder, litellm, homepage, hermes, grafana
      # and searxng on this bring-up instead of waiting for a human to run the pull
      # verb. Off is the shipped default and the branch never runs, so a stack that
      # never opted in reads and prints exactly what it did before. A vault that
      # cannot be reached must not hold the stack down: one warning, and the env
      # file keeps the credentials it already has.
      vault_env="${ENV_FILE:-$(dirname "${COMPOSE_FILE}")/.env}"
      if infisical_enabled "${vault_env}"; then
        phase "vault: refreshing the env file from Infisical"
        if ! infisical_pull "${vault_env}"; then
          warn "the env file was not refreshed from Infisical; ${vault_env} keeps the credentials it already has - retry with bazelisk run //scripts:infisical -- pull"
        fi
      fi
      # A routing option the operator just switched on cannot hold the up: its
      # image is built here, before any container is created, and the branch
      # stays silent on a stack where every option is off or already built.
      routing_image_build_gate "${ENV_FILE}"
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
