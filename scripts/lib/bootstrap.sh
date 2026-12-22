# shellcheck shell=bash
#
# ## bootstrap.sh — pure helpers for scripts/bootstrap.sh (sourced; never executed)
#
# The entry script owns the first-boot sequence. These helpers own secret
# generation, in-place .env edits, the agent-endpoint probe, and the DinD
# sidecar image arming so those pieces can be tested without running the rest
# of bootstrap.
#
# Usage (after set -euo pipefail and the repo-root cd):
#   # shellcheck source=lib/bootstrap.sh disable=SC1091
#   source "scripts/lib/bootstrap.sh"

if ! declare -f die >/dev/null 2>&1; then
  # shellcheck source=lib/common.sh disable=SC1091
  source "${BASH_SOURCE[0]%/*}/common.sh"
fi

# @function gen_secret
# Print one 32-hex-character secret from openssl.
# Globals:
#   None
# Arguments:
#   None
# Outputs:
#   32 hex characters and a newline (openssl's own)
# Returns:
#   openssl's status
gen_secret() {
  openssl rand -hex 16
}

# @function gen_secret_for
# Mint one managed value in the shape its own consumer requires. gen_secret's 32 hex
# characters are what Infisical's ENCRYPTION_KEY asks for and what every other managed
# key takes; INFISICAL_AUTH_SECRET is the documented exception - a 32-byte base64
# NextAuth secret - and minting it as 32 hex characters yields an instance that boots
# and then corrupts its own session tokens, which reads as a broken login rather than
# as a weak key. Name a key; get its value on stdout.
# Globals:
#   None
# Arguments:
#   $1 - the key being minted
# Outputs:
#   The minted value on stdout, with no trailing newline
# Returns:
#   the generator's status
gen_secret_for() {
  local key="${1:-}"
  case "${key}" in
    INFISICAL_AUTH_SECRET)
      # openssl -base64 32 emits 44 characters then a newline; the newline is dropped
      # so the value is one line that survives both a sed rewrite of .env and the
      # KEY=@file channel without becoming part of the secret.
      openssl rand -base64 32 | tr -d '\n'
      ;;
    *) printf '%s' "$(gen_secret)" ;;
  esac
}

# @function sed_inplace
# Apply one sed script in place. GNU sed uses -i; BSD sed uses -i ''.
# Globals:
#   None
# Arguments:
#   $1 - sed script
#   $2... - files
# Outputs:
#   None
# Returns:
#   sed's status
sed_inplace() {
  local script="$1"
  shift
  if sed --version >/dev/null 2>&1; then
    sed -i "$script" "$@"
  else
    sed -i '' "$script" "$@"
  fi
}

# @function set_secret
# Replace one .env assignment in the current directory with a fresh secret.
# Globals:
#   None
# Arguments:
#   $1 - variable name
# Outputs:
#   "generated <name>" on stdout
# Returns:
#   0
set_secret() {
  local value
  value="$(gen_secret)"
  sed_inplace "s|^${1}=.*|${1}=${value}|" .env
  echo "generated ${1}"
}

# @function upsert_env
# Write one .env key in the current directory when it is missing or different.
# An empty value clears the key so compose's `:-` fallback applies.
# Globals:
#   None
# Arguments:
#   $1 - variable name
#   $2 - value
# Outputs:
#   "set KEY=value" when the file changes, otherwise nothing
# Returns:
#   0
upsert_env() {
  local key="$1" value="$2" current
  if ! grep -q "^${key}=" .env; then
    printf '%s=%s\n' "${key}" "${value}" >>.env
    echo "set ${key}=${value}"
    return 0
  fi
  current="$(sed -n "s|^${key}=||p" .env | tail -n 1)"
  if [ "${current}" != "${value}" ]; then
    sed_inplace "s|^${key}=.*|${key}=${value}|" .env
    echo "set ${key}=${value}"
  fi
}

# @function probe_agent_endpoint
# Probe one OpenAI-compatible agent URL and print whether it answered.
# The host keeps its port. An empty URL is a warning, not a failure.
# Globals:
#   None
# Arguments:
#   $1 - env key name, used only in the warning text
#   $2 - URL
# Outputs:
#   A reachable line or a warning
# Returns:
#   0
probe_agent_endpoint() {
  local name="$1" url="$2"
  [ -n "${url}" ] || {
    echo "warning: ${name} is empty — the agent aliases cannot route."
    return 0
  }
  local host
  host="$(printf '%s' "${url}" | sed -E 's|^https?://||; s|/.*$||')"
  if curl -fsS -m 5 -o /dev/null "http://${host}/v1/models" 2>/dev/null ||
    curl -fsS -m 5 -o /dev/null "${url}/models" 2>/dev/null; then
    echo "agent endpoint reachable: ${host}"
  else
    echo "warning: no agent endpoint answered at ${host} — the agent aliases fall back to the Arc coder/coder-fast aliases, which return tool calls as plain text. Start a Spark inference server, set ${name} in .env, or point GROK_DEFAULT_MODEL at chat (qwen2.5:7b does emit tool calls)."
  fi
}

# @function classify_public_entry
# Classify one STACK_PUBLIC_HOSTS entry.
# Globals:
#   None
# Arguments:
#   $1 - trimmed DNS name or junk
# Outputs:
#   "ok <role> <https-url>" or "skip <reason>"
# Returns:
#   0
classify_public_entry() {
  local entry="$1"
  case "${entry}" in
    *:*)
      printf 'skip url\n'
      return 0
      ;;
    */* | *[!A-Za-z0-9.-]*)
      printf 'skip dns\n'
      return 0
      ;;
  esac
  case "${entry}" in
    coder-* | coder.*) printf 'ok coder https://%s\n' "${entry}" ;;
    kasm-* | kasm.*) printf 'ok kasm https://%s\n' "${entry}" ;;
    litellm-* | litellm.*) printf 'ok litellm https://%s\n' "${entry}" ;;
    hermes-* | hermes.*) printf 'ok hermes https://%s\n' "${entry}" ;;
    grafana-* | grafana.*) printf 'ok grafana https://%s\n' "${entry}" ;;
    infisical-* | infisical.*) printf 'ok infisical https://%s\n' "${entry}" ;;
    notediscovery-* | notediscovery.*) printf 'ok notediscovery https://%s\n' "${entry}" ;;
    anchor-* | anchor.*) printf 'ok anchor https://%s\n' "${entry}" ;;
    drawio-* | drawio.*) printf 'ok drawio https://%s\n' "${entry}" ;;
    *) printf 'ok dashboard https://%s\n' "${entry}" ;;
  esac
}

# @function stack_host_path
# Print the physical path of the stack checkout. Prefer
# BUILD_WORKSPACE_DIRECTORY (bazelisk run names the real checkout) so a
# runfiles cwd cannot become the hermes bind source, then git, which knows the
# root when the caller stands in a subdirectory or a linked worktree. The
# answer is the directory compose bind-mounts at the same path inside the
# assistant's container, so it has to be the checkout itself and not wherever
# the operator happened to invoke the CLI.
# Globals:
#   BUILD_WORKSPACE_DIRECTORY
# Arguments:
#   None
# Outputs:
#   One absolute path
# Returns:
#   0
stack_host_path() {
  if [ -n "${BUILD_WORKSPACE_DIRECTORY:-}" ] && [ -f "${BUILD_WORKSPACE_DIRECTORY}/docker-compose.yml" ]; then
    (cd "${BUILD_WORKSPACE_DIRECTORY}" && pwd -P)
    return 0
  fi
  local top=""
  top="$(git rev-parse --show-toplevel 2>/dev/null || true)"
  if [ -n "${top}" ] && [ -f "${top}/docker-compose.yml" ]; then
    (cd "${top}" && pwd -P)
    return 0
  fi
  pwd -P
}

# @function host_user_ids
# Print the calling user's uid:gid. hermes-init chowns /opt/data to this pair
# so the gateway can reopen the seed after s6 drops privileges.
# Globals:
#   None
# Arguments:
#   None
# Outputs:
#   uid:gid
# Returns:
#   0
host_user_ids() {
  printf '%s:%s\n' "$(id -u)" "$(id -g)"
}

# @function dind_image_ref
# Print the dind_image string from a Terraform file, or the default tag.
# Globals:
#   None
# Arguments:
#   $1 - path to main.tf
# Outputs:
#   Image reference
# Returns:
#   0
dind_image_ref() {
  local image=""
  if [ -f "$1" ]; then
    image="$(sed -nE 's/^[[:space:]]*dind_image[[:space:]]*=[[:space:]]*"([^"]*)".*/\1/p' "$1" | head -n 1)"
  fi
  printf '%s\n' "${image:-docker:29.10.2-dind}"
}

# @function ensure_dind_image
# Put one image reference in the host store, pulling it only when it is not
# already present, and print nothing on any path.
# Globals:
#   None
# Arguments:
#   $1 - image reference to ensure
# Outputs:
#   None
# Returns:
#   0 when the image was already present or the pull succeeded, docker pull's
#   status otherwise
ensure_dind_image() {
  local ref="$1"
  docker image inspect "${ref}" >/dev/null 2>&1 && return 0
  docker pull "${ref}" >/dev/null 2>&1
}

# @function warn_missing_router_hosts
# Warn when a public DNS name is not a server_name in the router conf.
# Globals:
#   None
# Arguments:
#   $1 - path to the router conf compose will mount (STACK_ROUTER_CONF decides which)
#   remaining - DNS names
# Outputs:
#   One warning line per unmatched name on stdout
# Returns:
#   0
warn_missing_router_hosts() {
  local conf="${1:-}"
  if [ -z "${conf}" ] || [ ! -f "${conf}" ]; then
    return 0
  fi
  shift
  local names=("$@")
  local name
  for name in ${names[@]+"${names[@]}"}; do
    [ -n "${name}" ] || continue
    # Fixed string, trailing semicolon included: a bare suffix such as "mybox" must not
    # be satisfied by the "coder-mybox" block that merely ends with it.
    if ! grep -Fq -- "server_name ${name};" "${conf}"; then
      echo "warning: ${name} is not a server_name in ${conf}: the router answers 421 for that Host, so add the server block or fix STACK_PUBLIC_HOSTS"
    fi
  done
  return 0
}

# @function resolve_auto_public_hosts
# Turn the STACK_PUBLIC_HOSTS sentinel into the names the naming parts compose.
# `auto`, written in either STACK_PUBLIC_HOSTS or the bookkeeping key
# STACK_PUBLIC_HOSTS_MODE, asks for derived names so an operator sets a zone and a
# box label once instead of typing ten long names into .env and again into the
# router's vhost table. The sentinel stays out of STACK_PUBLIC_HOSTS itself, because
# compose appends that raw value to HOMEPAGE_ALLOWED_HOSTS and a literal "auto" in an
# allow list answers nothing; the intent lives in STACK_PUBLIC_HOSTS_MODE instead, so
# a later run re-composes from the parts rather than trusting the resolved list.
# Call this plainly and never inside $( ): the part lift below has to land in the
# caller's environment, where lib/domain.sh reads it.
# Globals:
#   STACK_DOMAIN_BASE, STACK_SUBDOMAIN_SUFFIX, STACK_ENV_LABEL and the per-service
#   *_NAME keys, lifted out of the file and exported when the file carries them (a
#   key the file leaves empty keeps whatever the shell already carried, which is how
#   an operator tries a label for one run without editing .env);
#   public_hosts_mode, public_hosts_are_auto, file_public_hosts, raw_public_hosts
# Arguments:
#   $1 - path to the env file to read; empty means .env
# Outputs:
#   warning: when auto composed no name, note: when the parts override a list that
#   was written into STACK_PUBLIC_HOSTS by hand
# Returns:
#   0
resolve_auto_public_hosts() {
  local env_src="${1:-.env}"
  local part_key part_value composed

  file_public_hosts="$(sed -n 's|^STACK_PUBLIC_HOSTS=||p' "${env_src}" | tail -n 1)"
  raw_public_hosts="${file_public_hosts}"
  public_hosts_are_auto=0
  public_hosts_mode="$(sed -n 's|^STACK_PUBLIC_HOSTS_MODE=||p' "${env_src}" |
    tail -n 1 | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')"
  if [ "${public_hosts_mode}" != "auto" ] &&
    [ "$(printf '%s' "${raw_public_hosts}" | tr -d '[:space:]' |
      tr '[:upper:]' '[:lower:]')" = "auto" ]; then
    public_hosts_mode="auto"
  fi
  if [ "${public_hosts_mode}" != "auto" ]; then
    return 0
  fi

  # The parts live in the file like every other key, while lib/domain.sh reads them
  # from the environment, so lift them out before composing.
  for part_key in STACK_DOMAIN_BASE STACK_SUBDOMAIN_SUFFIX STACK_ENV_LABEL \
    STACK_CODER_NAME STACK_KASM_NAME STACK_LITELLM_NAME STACK_HERMES_NAME \
    STACK_DASHBOARD_NAME STACK_GRAFANA_NAME STACK_INFISICAL_NAME \
    STACK_NOTEDISCOVERY_NAME STACK_ANCHOR_NAME STACK_DRAWIO_NAME; do
    part_value="$(sed -n "s|^${part_key}=||p" "${env_src}" | tail -n 1)"
    if [ -n "${part_value}" ]; then
      # shellcheck disable=SC2163  # the key names are this fixed literal list
      export "${part_key}=${part_value}"
    fi
  done

  composed="$(public_hosts_default)"
  if [ -z "${composed}" ]; then
    warn "STACK_PUBLIC_HOSTS_MODE=auto composed no name — staying LAN-only. Check STACK_DOMAIN_BASE and STACK_SUBDOMAIN_SUFFIX in ${env_src}."
    raw_public_hosts=""
    public_hosts_mode=""
    return 0
  fi

  # Under `auto` the parts are the source of truth and STACK_PUBLIC_HOSTS is output
  # only, so a list edited by hand there is ignored. Say so, and name the key to clear
  # to pin names by hand, rather than letting the edit look like it took effect.
  if [ -n "${file_public_hosts}" ] && [ "${file_public_hosts}" != "auto" ] &&
    [ "${file_public_hosts}" != "${composed}" ]; then
    note "STACK_PUBLIC_HOSTS_MODE=auto so the names come from the naming parts, not from STACK_PUBLIC_HOSTS='${file_public_hosts}'. Clear STACK_PUBLIC_HOSTS_MODE in ${env_src} to pin names by hand."
  fi
  raw_public_hosts="${composed}"
  # shellcheck disable=SC2034 # scripts/bootstrap.sh reads it to gate the router render
  public_hosts_are_auto=1
  return 0
}
