# shellcheck shell=bash
#
# ## domain.sh — composed public hostnames (sourced; never executed)
#
# One place that turns composable parts into the stack's public DNS names, so an
# operator sets a zone and a box label once instead of typing ten long names into
# STACK_PUBLIC_HOSTS and again into the router's vhost table.
#
# The grammar is `[<service>-][<environment>-][<suffix>-]<base>`, always ONE label
# under the zone. A wildcard certificate covers exactly one label, so the dotted
# two-label form (`coder.<suffix>.`) has no certificate at the public edge and the
# browser aborts the handshake before Traefik is reached. The environment label sits
# AFTER the service prefix for that same reason and because classify_public_entry in
# lib/bootstrap.sh routes an entry by its service prefix: `coder-dev-box.example.com`
# is Coder, while `dev-coder-box.example.com` would fall through to the dashboard.
#
# Nothing here ships a zone. STACK_DOMAIN_BASE is the only required part and no default
# supplies it, so a checkout whose environment names no zone composes no public name and
# stays LAN-only. STACK_SUBDOMAIN_SUFFIX is optional: empty for `<service>.<base>`, set
# for `<service>-<suffix>.<base>`. Every part but the base is optional, and an empty part
# is dropped rather than left behind as a stray hyphen. With no service, environment
# label or suffix the name is the bare base, which a `*.<base>` wildcard certificate does
# NOT cover, so a zone-less-suffix deploy needs its own certificate for the apex.
#
# Every part is normalized before it is joined. A part that cannot be a DNS label is
# refused rather than pasted into an `https://` origin, a HOMEPAGE_ALLOWED_HOSTS entry,
# a certificate SAN or an nginx server_name: the composition prints nothing and the
# caller keeps its LAN default. Only an empty part is dropped from the join.
#
# The composition reads the process environment and nothing else: callers resolve the
# keys they want and hand the values over through the environment, which is what lets a
# dev deploy carry a label the stable file does not have. `export_public_names` is the
# one function that reads an env file, and it exists to fill that environment first.
#
# Usage (after set -euo pipefail and the repo-root cd):
#   # shellcheck source=lib/domain.sh disable=SC1091
#   source "scripts/lib/domain.sh"
#   # with STACK_DOMAIN_BASE=example.com and STACK_SUBDOMAIN_SUFFIX=mybox in the
#   # environment, the same call composes the labelled name:
#   public_host_for STACK_CODER_NAME coder   # -> coder-mybox.example.com
#   # with no suffix set it yields coder.example.com instead
#   STACK_ENV_LABEL=dev public_host_for STACK_CODER_NAME coder

# The zone and the box suffix carry no default on purpose: a checkout whose environment
# names no zone composes no public name and stays LAN-only, which is a handled path
# rather than a broken one. STACK_ENV_LABEL and STACK_DASHBOARD_NAME have no default for
# the same reason. The service labels in the table below are the one shipped default
# family left, because `coder` or `grafana` is this stack's own vocabulary rather than
# an operator's state.

# @function domain_service_default
# Print the shipped default service label for one naming key, so the defaults live in
# exactly one case table. An unknown key prints nothing, which the caller treats as
# "no label" rather than guessing.
# Globals:
#   None
# Arguments:
#   $1 - the naming key, one of STACK_CODER_NAME, STACK_KASM_NAME, STACK_LITELLM_NAME,
#        STACK_HERMES_NAME, STACK_GRAFANA_NAME, STACK_INFISICAL_NAME,
#        STACK_NOTEDISCOVERY_NAME, STACK_ANCHOR_NAME, STACK_DRAWIO_NAME,
#        STACK_DASHBOARD_NAME
# Outputs:
#   The default label on stdout, or nothing for an unknown or unlabelled key
# Returns:
#   0 always
domain_service_default() {
  case "${1:-}" in
    STACK_CODER_NAME) printf 'coder\n' ;;
    STACK_KASM_NAME) printf 'kasm\n' ;;
    STACK_LITELLM_NAME) printf 'litellm\n' ;;
    STACK_HERMES_NAME) printf 'hermes\n' ;;
    STACK_GRAFANA_NAME) printf 'grafana\n' ;;
    STACK_INFISICAL_NAME) printf 'infisical\n' ;;
    STACK_NOTEDISCOVERY_NAME) printf 'notediscovery\n' ;;
    STACK_ANCHOR_NAME) printf 'anchor\n' ;;
    STACK_DRAWIO_NAME) printf 'drawio\n' ;;
    *) printf '\n' ;;
  esac
}

# @function domain_part_value
# Print one naming part normalized: trimmed of spaces and CRs, lowercased, and stripped
# of leading and trailing dots and hyphens, so a value copied from a browser bar or left
# with a trailing dot cannot leak into an origin or a server_name.
# Globals:
#   None
# Arguments:
#   $1 - the raw part
# Outputs:
#   The normalized part on stdout, or nothing when the part is empty or unusable
# Returns:
#   0 when the part is empty or a valid DNS name, 1 when it holds characters a DNS name
#   cannot carry (a scheme, a slash, a port, an underscore, or punctuation at a join), or
#   when it carried characters but normalizes to no label at all (`---`, `.`)
domain_part_value() {
  local raw="${1-}" normalized
  raw="${raw//"$(printf '\r')"/}"
  raw="${raw#"${raw%%[![:space:]]*}"}"
  raw="${raw%"${raw##*[![:space:]]}"}"
  [ -n "${raw}" ] || return 0
  normalized="$(printf '%s' "${raw}" | tr '[:upper:]' '[:lower:]' |
    sed -E 's/^[-.]+//; s/[-.]+$//')"
  # A value that carried characters but normalizes to no label is unusable, not absent.
  # `---` and `.` are mistakes an operator wrote, and reading them as "no part" would
  # compose the bare apex -- the one name a `*.<base>` wildcard does not cover -- with
  # nothing said. Only an empty or whitespace-only value means "no part here".
  [ -n "${normalized}" ] || return 1
  if [[ ! ${normalized} =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*$ ]]; then
    return 1
  fi
  printf '%s\n' "${normalized}"
}

# @function domain_part
# Print one naming part resolved from the environment: the named variable when it holds
# anything, the fallback when it is unset or empty. The fallback is passed in rather than
# baked in so a caller can override one part without touching the table.
# Globals:
#   None
# Arguments:
#   $1 - variable name to read
#   $2 - fallback used when that variable is unset or empty
# Outputs:
#   The normalized part on stdout, or nothing when both are empty
# Returns:
#   0 when the part is empty or valid, 1 when the value is unusable
domain_part() {
  local name="$1" fallback="${2:-}" raw
  raw="${!name-}"
  [ -n "${raw}" ] || raw="${fallback}"
  domain_part_value "${raw}"
}

# @function public_host_for
# Print the public DNS name for one service: the service label, then the optional
# environment label, then the optional box suffix, then the domain base, joined with
# hyphens and with every empty part dropped. An empty service label yields the apex of
# whatever is left, which is the dashboard's shape. Prints nothing when the zone is
# missing or any part is unusable, so a caller keeps its LAN default instead of building
# an `https://` origin out of a stray hyphen.
# Globals:
#   STACK_DOMAIN_BASE, STACK_SUBDOMAIN_SUFFIX, STACK_ENV_LABEL, and the key named by $1
# Arguments:
#   $1 - naming key to read the service label from; empty or omitted for the apex
#   $2 - default service label when that key is unset or empty
# Outputs:
#   One DNS name on stdout, or nothing
# Returns:
#   0 when a name was printed, 1 when a part was missing or invalid
public_host_for() {
  local key="${1:-}" label_default="${2:-}" base suffix label service="" host part
  base="$(domain_part STACK_DOMAIN_BASE)" || return 1
  suffix="$(domain_part STACK_SUBDOMAIN_SUFFIX)" || return 1
  label="$(domain_part STACK_ENV_LABEL)" || return 1
  if [ -n "${key}" ]; then
    service="$(domain_part "${key}" "${label_default}")" || return 1
  fi
  [ -n "${base}" ] || return 1
  host=""
  for part in "${service}" "${label}" "${suffix}"; do
    [ -n "${part}" ] || continue
    if [ -n "${host}" ]; then
      host="${host}-${part}"
    else
      host="${part}"
    fi
  done
  if [ -n "${host}" ]; then
    printf '%s\n' "${host}.${base}"
  else
    printf '%s\n' "${base}"
  fi
}

# @function public_hosts_default
# Print the comma-separated name list STACK_PUBLIC_HOSTS carries, composed from the
# parts: dashboard, coder, kasm, litellm, hermes, grafana, infisical, notediscovery,
# anchor, drawio. A service whose name will not compose is left out rather than sent as
# an empty list item, and the line is empty when the zone itself is missing, which is
# LAN-only.
# Grafana (observability) and Infisical (secrets) are the only roles behind a compose
# profile, and this file reads no flag to hide them: domain.sh never opens .env, so the
# name is composed whether or not that profile is on. A stack that runs without one
# simply has no container behind that vhost, which is a plain 502; leaving the name out
# of HOMEPAGE_ALLOWED_HOSTS would be the worse failure, because homepage refuses an
# unlisted Host before anything answers.
# Globals:
#   STACK_DOMAIN_BASE, STACK_SUBDOMAIN_SUFFIX, STACK_ENV_LABEL, STACK_DASHBOARD_NAME,
#   STACK_CODER_NAME, STACK_KASM_NAME, STACK_LITELLM_NAME, STACK_HERMES_NAME,
#   STACK_GRAFANA_NAME, STACK_INFISICAL_NAME, STACK_NOTEDISCOVERY_NAME,
#   STACK_ANCHOR_NAME, STACK_DRAWIO_NAME
# Arguments:
#   None
# Outputs:
#   A comma-separated list of DNS names on stdout, possibly empty
# Returns:
#   0 always
public_hosts_default() {
  local keys=('' STACK_CODER_NAME STACK_KASM_NAME STACK_LITELLM_NAME STACK_HERMES_NAME
    STACK_GRAFANA_NAME STACK_INFISICAL_NAME STACK_NOTEDISCOVERY_NAME STACK_ANCHOR_NAME
    STACK_DRAWIO_NAME)
  local key name host out=""
  for key in "${keys[@]}"; do
    name="$(domain_part "${key:-STACK_DASHBOARD_NAME}" "$(domain_service_default "${key}")")" || continue
    host="$(public_host_for "${key}" "${name}")" || continue
    if [ -n "${out}" ]; then
      out="${out},${host}"
    else
      out="${host}"
    fi
  done
  printf '%s\n' "${out}"
}

# @function public_urls_default
# Print `key=value` lines for the ten derived origins a public deploy needs, one per
# line, in the order bootstrap writes them into .env. An origin whose name will not
# compose is emitted with an empty value, which is what clears the key and lets compose's
# LAN fallback apply.
# Globals:
#   STACK_DOMAIN_BASE, STACK_SUBDOMAIN_SUFFIX, STACK_ENV_LABEL, STACK_DASHBOARD_NAME,
#   STACK_CODER_NAME, STACK_KASM_NAME, STACK_LITELLM_NAME, STACK_HERMES_NAME,
#   STACK_GRAFANA_NAME, STACK_INFISICAL_NAME, STACK_NOTEDISCOVERY_NAME,
#   STACK_ANCHOR_NAME, STACK_DRAWIO_NAME
# Arguments:
#   None
# Outputs:
#   Lines shaped STACK_CODER_URL=https://coder-box.example.com on stdout
# Returns:
#   0 always
public_urls_default() {
  local pair key role host
  for pair in "STACK_DASHBOARD_URL:STACK_DASHBOARD_NAME" "STACK_CODER_URL:STACK_CODER_NAME" \
    "STACK_KASM_URL:STACK_KASM_NAME" "STACK_LITELLM_URL:STACK_LITELLM_NAME" \
    "STACK_HERMES_URL:STACK_HERMES_NAME" "STACK_GRAFANA_URL:STACK_GRAFANA_NAME" \
    "STACK_INFISICAL_URL:STACK_INFISICAL_NAME" "STACK_NOTEDISCOVERY_URL:STACK_NOTEDISCOVERY_NAME" \
    "STACK_ANCHOR_URL:STACK_ANCHOR_NAME" "STACK_DRAWIO_URL:STACK_DRAWIO_NAME"; do
    key="${pair%%:*}"
    role="${pair##*:}"
    host="$(public_host_for "${role}" "$(domain_service_default "${role}")")" || host=""
    printf '%s=%s\n' "${key}" "${host:+https://${host}}"
  done
  return 0
}

# @function render_public_router_conf
# Write the public router nginx config for the composed names by substituting the
# __EVO_HOST_*__ tokens in the template. The token set is exactly the ten vhosts the
# router answers, so a rendered file cannot gain or lose a service on its own. Writes
# nothing when a name will not compose or a token survived: half a vhost table would
# answer 421 for a name Traefik is forwarding, which is worse than no render at all.
# Globals:
#   STACK_DOMAIN_BASE, STACK_SUBDOMAIN_SUFFIX, STACK_ENV_LABEL, STACK_DASHBOARD_NAME,
#   STACK_CODER_NAME, STACK_KASM_NAME, STACK_LITELLM_NAME, STACK_HERMES_NAME,
#   STACK_GRAFANA_NAME, STACK_INFISICAL_NAME, STACK_NOTEDISCOVERY_NAME,
#   STACK_ANCHOR_NAME, STACK_DRAWIO_NAME
# Arguments:
#   $1 - path to the tokenized template
#   $2 - path to write
# Outputs:
#   The rendered config at $2, and a `warning:` line on stdout when it refused
# Returns:
#   0 when the file was written, 1 when the template is missing or a name is unusable
render_public_router_conf() {
  local template="$1" output="$2" body role token host tmp
  if [ -z "${template}" ] || [ ! -f "${template}" ]; then
    echo "warning: router template ${template:-<empty>} is missing, so the public router config was not rendered"
    return 1
  fi
  body="$(cat "${template}")"
  local roles=('dashboard:STACK_DASHBOARD_NAME' 'coder:STACK_CODER_NAME' 'kasm:STACK_KASM_NAME'
    'litellm:STACK_LITELLM_NAME' 'hermes:STACK_HERMES_NAME' 'grafana:STACK_GRAFANA_NAME'
    'infisical:STACK_INFISICAL_NAME' 'notediscovery:STACK_NOTEDISCOVERY_NAME'
    'anchor:STACK_ANCHOR_NAME' 'drawio:STACK_DRAWIO_NAME')
  for role in "${roles[@]}"; do
    token="__EVO_HOST_${role%%:*}__"
    token="$(printf '%s' "${token}" | tr '[:lower:]' '[:upper:]')"
    if ! host="$(public_host_for "${role##*:}" "$(domain_service_default "${role##*:}")")"; then
      echo "warning: cannot compose the ${role%%:*} public name, so the public router config was not rendered"
      return 1
    fi
    body="${body//"${token}"/${host}}"
  done
  # Check the directives, not the prose: this file's own header names the token set, and
  # a substring test over the whole body would read that comment as an unfinished render.
  if printf '%s\n' "${body}" |
    grep -qE '^[[:space:]]*server_name[[:space:]]+__EVO_HOST_[A-Z_]+__;'; then
    echo "warning: ${template} still holds an unsubstituted __EVO_HOST_*__ token, so the public router config was not rendered"
    return 1
  fi
  tmp="${output}.tmp.$$"
  if ! printf '%s\n' "${body}" >"${tmp}"; then
    rm -f "${tmp}"
    return 1
  fi
  mv -f "${tmp}" "${output}"
}

# @function export_public_names
# Export the thirteen naming keys from an env file into the process environment, so the
# composition above has parts to read: every function here reads the environment and
# nothing else, so the naming parts the operator put in the file have to travel there
# first. A key the process environment already sets is left untouched, which is the
# precedence prod-stack.sh states -- an operator's exported value wins over the file.
# Prints nothing and returns 0 whatever the file holds, because a caller reaches this
# before a renderer whose contract is silence.
# Globals:
#   STACK_DOMAIN_BASE, STACK_SUBDOMAIN_SUFFIX, STACK_ENV_LABEL, STACK_DASHBOARD_NAME,
#   STACK_CODER_NAME, STACK_KASM_NAME, STACK_LITELLM_NAME, STACK_HERMES_NAME,
#   STACK_GRAFANA_NAME, STACK_INFISICAL_NAME, STACK_NOTEDISCOVERY_NAME,
#   STACK_ANCHOR_NAME, STACK_DRAWIO_NAME -- set here, from $1 only where the process
#   environment does not already hold them
# Arguments:
#   $1 - path to the env file to read the keys from
# Outputs:
#   Nothing
# Returns:
#   0 always
export_public_names() {
  local env_src="${1:-}" key value
  [ -n "${env_src}" ] || return 0
  for key in STACK_DOMAIN_BASE STACK_SUBDOMAIN_SUFFIX STACK_ENV_LABEL \
    STACK_DASHBOARD_NAME STACK_CODER_NAME STACK_KASM_NAME STACK_LITELLM_NAME \
    STACK_HERMES_NAME STACK_GRAFANA_NAME STACK_INFISICAL_NAME \
    STACK_NOTEDISCOVERY_NAME STACK_ANCHOR_NAME STACK_DRAWIO_NAME; do
    if [[ -z ${!key+set} ]]; then
      value="$(env_get "${env_src}" "${key}")"
      if [[ -n ${value} ]]; then
        export "${key}=${value}"
      fi
    fi
  done
  return 0
}
