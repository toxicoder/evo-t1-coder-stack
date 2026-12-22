#!/usr/bin/env bash
#
# ## bootstrap.sh — first-boot prep for the EVO-T1 Coder stack
#
# Prepare the EVO-T1 Coder stack for first boot:
#   - create .env from .env.sample
#   - generate local secrets (replaces change-me-* placeholders)
#   - fill in CODER_ACCESS_URL with the LAN IP
#   - in public mode (STACK_PUBLIC_HOSTS=auto, or an explicit name list) derive the
#     public STACK_*_URL keys from the naming parts, render proxy/router.gen.conf from
#     proxy/router.conf.template, and carry those names in the Coder cert SANs
#   - point the Homepage dashboard at that same host and issue its TLS cert
#   - sanity-check Docker and the Arc 140T (/dev/dri)
#   - build the golden workspace image if it is missing, then push the template
#   - wire the Coder Agents chat agent with bazelisk run //scripts:coder-agents
#   - check the Spark fleet with bazelisk run //scripts:spark-configure and //scripts:spark-verify
#
# The last four are the steps a fresh clone used to have to be told about in the
# README. All run at the very end, after every fast check, so a broken box still
# fails quickly on the things that cost nothing to test. None is fatal: a build that
# cannot download, a template push with no Coder session yet, or a Spark that is
# switched off prints why and lets bootstrap finish its "Next steps" output, because
# bootstrap is idempotent and re-running it is the normal recovery path.
#
#   SKIP_DEV_IMAGE_BUILD=1 bazelisk run //scripts:bootstrap   # print-only, as before
#   SKIP_TEMPLATE_PUSH=1   bazelisk run //scripts:bootstrap   # no coder templates push
#   SKIP_CODER_AGENTS=1    bazelisk run //scripts:bootstrap   # no Coder Agents model wiring
#   SKIP_SPARKS=1          bazelisk run //scripts:bootstrap   # no Spark fleet check
#
# All four are read from the process environment only, never from .env — an .env that
# silently disables provisioning steps would be unreadable to debug.
#
# Arguments: `--check` (or `--check=true`) runs the read-only half on its own — the
# same probes and the same .env reads, then stops. Every write and every external
# step (cp .env.sample .env, the secret rotation, the cert issuing, the image build,
# the template push, the Agents wiring, the Spark fleet check) stays with the full
# run. Anything else in argv is refused: a flag that advertises itself as a dry run
# must never fall through to a provisioning run.
#
# Sibling scripts are addressed by absolute path under this script's own directory,
# never by a path relative to the cwd (docs/project-conventions.md §Scripts).

set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh disable=SC1091
source "${SELF_DIR}/lib/common.sh"
# This CLI has no --json mode: a leftover JSON_MODE would route every report
# line to stderr and leave stdout empty.
unset JSON_MODE

# The root is derived, never assumed: $REPO_ROOT or $GITHUB_WORKSPACE when either
# names a real checkout, otherwise this script's own directory's parent. Under
# `bazelisk run //scripts:bootstrap` that last one is the runfiles copy, which
# carries .env.sample, templates/ and images/ beside the script — and the probe
# below is what proves the choice, because a copy that lacks docker-compose.yml is
# not a checkout.
ROOT_DIR="${REPO_ROOT:-}"
if [ ! -f "${ROOT_DIR:-/nonexistent}/docker-compose.yml" ]; then
  ROOT_DIR="${GITHUB_WORKSPACE:-}"
fi
if [ ! -f "${ROOT_DIR:-/nonexistent}/docker-compose.yml" ]; then
  ROOT_DIR="${SELF_DIR}/.."
fi
if [ ! -f "${ROOT_DIR}/docker-compose.yml" ]; then
  die "bootstrap: no docker-compose.yml under ${ROOT_DIR} — run this from the repo root"
fi
cd "${ROOT_DIR}"

# shellcheck source=lib/bootstrap.sh disable=SC1091
source "scripts/lib/bootstrap.sh"
# shellcheck source=lib/domain.sh disable=SC1091
source "scripts/lib/domain.sh"
# shellcheck source=lib/spark.sh disable=SC1091
source "scripts/lib/spark.sh" # spark_openai_url: the /v1 URL compose will hand the proxy
# shellcheck source=lib/infisical.sh disable=SC1091
source "scripts/lib/infisical.sh" # infisical_managed_keys: the one managed-key inventory

check_only=0

for arg in "$@"; do
  case "${arg}" in
    --check | --check=true)
      check_only=1
      ;;
    -h | --help)
      cat <<'HELP'
usage: bazelisk run //scripts:bootstrap -- [--check]

Prepare the stack for first boot. --check reads the same inputs and writes
nothing: it reports the missing tools, the placeholder secrets, the missing
certs and the missing images, then stops.

  --check     read-only pass: report what is missing, change nothing
  -h, --help  this help

  SKIP_DEV_IMAGE_BUILD=1, SKIP_TEMPLATE_PUSH=1, SKIP_CODER_AGENTS=1 and
  SKIP_SPARKS=1 skip the four expensive steps of a full run.
HELP
      exit 0
      ;;
    *)
      die "bootstrap: unknown argument '${arg}' (try --help; --check writes nothing)"
      ;;
  esac
done

# The keys this script mints are data in infisical/managed-secrets.txt, read through
# infisical_managed_keys(), not a literal copied into this script twice. The vault's own
# credentials cannot come out of the vault, so the four INFISICAL_* keys join the list
# here and are minted locally whichever way the flag sits.
mint_keys=()
while IFS= read -r mint_key; do
  mint_keys+=("${mint_key}")
done < <(infisical_managed_keys)
if [ "${#mint_keys[@]}" = 0 ]; then
  die "bootstrap: infisical/managed-secrets.txt yielded no managed key to mint"
fi
mint_keys+=(INFISICAL_DB_PASSWORD INFISICAL_ENCRYPTION_KEY INFISICAL_AUTH_SECRET INFISICAL_ADMIN_PASSWORD)

if [ "${check_only}" = "1" ]; then
  section "Check"
  log "bootstrap --check: read-only pass. Nothing below is written, built or pushed."
  section "Tools"
  printf 'tools:'
  for probe_tool in docker openssl terraform git; do
    if command -v "${probe_tool}" >/dev/null 2>&1; then
      printf ' %s=present' "${probe_tool}"
    else
      printf ' %s=missing' "${probe_tool}"
    fi
  done
  printf '\n'
  section "Compose"
  if command -v docker >/dev/null 2>&1; then
    if docker compose version >/dev/null 2>&1; then
      log "compose: docker compose answers, so a full run would reach the daemon"
    else
      log "compose: the docker compose plugin is not available — a full run would stop here"
    fi
  else
    log "compose: docker is not on PATH, so a full run would stop here"
  fi

  section "Env"
  if [ ! -f .env ]; then
    log ".env: missing — a full run would create it from .env.sample"
  else
    log "secrets (key names only, never values):"
    for probe_key in "${mint_keys[@]}"; do
      if grep -q "^${probe_key}=change-me" .env; then
        log "  ${probe_key}: still a change-me placeholder — a full run would replace it"
      fi
    done
    log "hosts: CODER_ACCESS_URL=$(env_get .env CODER_ACCESS_URL)"
    log "       STACK_LAN_HOST=$(env_get .env STACK_LAN_HOST)"
    log "       STACK_PUBLIC_HOSTS=$(env_get .env STACK_PUBLIC_HOSTS)"
  fi

  section "Certs"
  for cert_pair in proxy/certs/homepage.crt proxy/certs/coder.crt; do
    if [ -f "${cert_pair}" ] && [ -f "${cert_pair%.crt}.key" ]; then
      log "certs: ${cert_pair} and its key are present"
    else
      log "certs: ${cert_pair} is missing — a full run would issue it (openssl needed)"
    fi
  done

  section "GPU"
  if [ -e /dev/dri ]; then
    log "gpu: /dev/dri is present"
  else
    log "gpu: no /dev/dri — the IPEX-LLM Ollama service needs the Arc 140T"
  fi

  if command -v docker >/dev/null 2>&1; then
    section "Image"
    # Read .env only when it exists: `env_get` on an absent file would hand a
    # failing sed to a pipe, and `set -o pipefail` would end this run there.
    check_image=""
    if [ -f .env ]; then
      check_image="$(env_get .env DEV_IMAGE)"
    fi
    check_image="${check_image:-evo-t1-dev:latest}"
    if docker image inspect "${check_image}" >/dev/null 2>&1; then
      log "image: ${check_image} is in the local image store"
    else
      log "image: ${check_image} is not built — a full run would build it"
    fi
    check_dind="$(dind_image_ref "${ROOT_DIR}/templates/workspace/main.tf")"
    if docker image inspect "${check_dind}" >/dev/null 2>&1; then
      log "image: ${check_dind} is in the local image store"
    else
      log "image: ${check_dind} is not pulled — a full run would pull it"
    fi
  fi

  log "skipped by --check: the template push, the Coder Agents wiring and the Spark"
  log "fleet check, exactly as a full run would run them. Nothing was written."
  ok "check"
  summary
  exit 0
fi

section "Tools"
command -v docker >/dev/null 2>&1 || die "docker not found on PATH"
docker compose version >/dev/null 2>&1 || die "docker compose plugin not available"

section "Env"
if [ ! -f .env ]; then
  cp .env.sample .env
  log "created .env from .env.sample"
fi

# A .env written before a variable existed would leave the variable unset, so
# compose falls back to its inline default (a change-me placeholder) and nothing
# warns. Append anything missing before the secret rotation below can see it.
if [ -f .env.sample ]; then
  while IFS= read -r sample_line; do
    case "${sample_line}" in
      '' | \#*) continue ;;
    esac
    var="${sample_line%%=*}"
    if ! grep -q "^${var}=" .env; then
      printf '%s\n' "${sample_line}" >>.env
      log "added ${var} to .env"
    fi
  done < <(grep -E '^[A-Z0-9_]+=' .env.sample)
fi

# Only replace values still carrying the sample placeholder. With the flag on the value
# goes to the vault first and only into .env once Infisical has accepted it, so a dead
# Infisical cannot leave .env holding a secret the vault does not have; the key then
# keeps its placeholder and a re-run picks it up, which is the recovery path this script
# is built around. With the flag off this is exactly the local mint it always was.
vault_mint_file=""
if infisical_enabled .env; then
  infisical_mktemp "${TMPDIR:-/tmp}/bootstrap-mint" ||
    die "bootstrap: cannot make a mode-600 temp to hand Infisical the minted value"
  vault_mint_file="${INFISICAL_MKTEMP}"
fi

for var in "${mint_keys[@]}"; do
  if grep -q "^${var}=change-me" .env; then
    if [ -z "${vault_mint_file}" ]; then
      set_secret "$var"
      continue
    fi
    mint_value="$(gen_secret_for "$var")"
    printf '%s' "${mint_value}" >"${vault_mint_file}"
    if infisical_secret_set "${var}" "${vault_mint_file}" .env; then
      sed_inplace "s|^${var}=.*|${var}=${mint_value}|" .env
      echo "generated ${var}"
    else
      warn "${var} did not reach Infisical; its change-me placeholder stays in .env"
    fi
  fi
done

# Match the placeholder under either scheme: .env.sample ships https://, but an
# .env written while the sample still said http:// carries the old form.
if grep -qE "CODER_ACCESS_URL=https?://YOUR_LAN_IP" .env; then
  lan_ip="$(hostname -I 2>/dev/null | awk '{print $1}' || true)"
  if [ -z "${lan_ip}" ]; then
    # macOS fallback: first non-loopback interface
    lan_ip="$(ipconfig getifaddr en0 2>/dev/null || true)"
  fi
  if [ -n "${lan_ip}" ]; then
    # Rewrite the host token only, so the scheme the sample carries survives.
    sed_inplace "s|://YOUR_LAN_IP|://${lan_ip}|" .env
    access_url="$(sed -n 's|^CODER_ACCESS_URL=||p' .env | tail -n 1)"
    log "set CODER_ACCESS_URL=${access_url}"
  else
    warn "could not detect a LAN IP; edit CODER_ACCESS_URL in .env"
  fi
fi

# Installs that ran before this have a live CODER_ACCESS_URL=http://<ip>:3001
# line, and plain HTTP is not a secure context, so the browser never exposes
# crypto.randomUUID and the console dies on a blank TemplateBuilderPage. Coder
# serves TLS itself (CODER_TLS_* in compose), so lift any leftover http:// value.
if grep -q "^CODER_ACCESS_URL=http://" .env; then
  sed_inplace "s|^CODER_ACCESS_URL=http://|CODER_ACCESS_URL=https://|" .env
  log "upgraded CODER_ACCESS_URL to https:// (browsers need a secure context for the console)"
fi

# The dashboard links to Coder/LiteLLM/Kasm and validates its Host header
# against one address, so derive STACK_LAN_HOST from CODER_ACCESS_URL rather
# than detecting a second time and risking a split-brain host.
coder_access_url="$(sed -n 's|^CODER_ACCESS_URL=||p' .env | tail -n 1)"
lan_host="$(printf '%s' "${coder_access_url}" |
  sed -E 's|^https?://||; s|[:/].*$||')"
if [ -n "${lan_host}" ] && [ "${lan_host}" != "YOUR_LAN_IP" ]; then
  if ! grep -q "^STACK_LAN_HOST=" .env; then
    printf '\n# Host the browser uses to reach the Homepage dashboard.\nSTACK_LAN_HOST=\n' >>.env
  fi
  if ! grep -q "^STACK_LAN_HOST=." .env; then
    sed_inplace "s|^STACK_LAN_HOST=.*|STACK_LAN_HOST=${lan_host}|" .env
    log "set STACK_LAN_HOST=${lan_host}"
  fi
fi

# bootstrap-managed keys are created on first use and never removed, so one
# upsert covers both "older .env predates this key" and "value changed": write
# only when it actually differs, which keeps a repeat run silent.
# --- Public mode -----------------------------------------------------------
# STACK_PUBLIC_HOSTS lists the names the main Traefik on another machine holds
# TLS for; it forwards plain HTTP to this box's router container
# (proxy/router.conf, published as STACK_PROXY_HTTP_PORT, default 8080) with the
# Host header intact, so that header is what homepage validates against
# HOMEPAGE_ALLOWED_HOSTS and what the Coder cert SANs below have to carry.
# Compose appends the raw key to the allow list itself, so bootstrap only has to
# derive the per-service origins.
#
# Entries are DNS names separated by commas, not URLs: only spaces and CRs are
# trimmed, and anything that cannot be a DNS name is dropped with a warning
# rather than pasted into an https:// value. An empty value means LAN-only mode
# and every derived key below is cleared, so compose keeps its LAN fallbacks.
#
# The list is parsed once into an array: the cert check below re-walks it, and a
# second sed of .env there could disagree with what was just written to it.
#
# Order matters: this runs after STACK_LAN_HOST was taken from the LAN form of
# CODER_ACCESS_URL, because the CODER_ACCESS_URL upgrade below replaces it with
# the public name and the LAN cert must still get the LAN IP.
public_entries=()
public_dashboard_url=""
public_coder_url=""
public_kasm_url=""
public_litellm_url=""
public_hermes_url=""
public_grafana_url=""
public_infisical_url=""
public_notediscovery_url=""
public_anchor_url=""
public_drawio_url=""
# STACK_PUBLIC_HOSTS has three states: empty is LAN-only, a comma-separated list is
# used verbatim, and `auto` composes the ten names from the naming parts in .env
# (STACK_DOMAIN_BASE, STACK_SUBDOMAIN_SUFFIX, STACK_ENV_LABEL and the per-service
# *_NAME keys). resolve_auto_public_hosts owns the auto path and the sentinel
# bookkeeping: it lifts the parts out of the file, exports them for lib/domain.sh,
# resolves the list, and leaves the other two states exactly as it found them. The four
# variables it writes are declared here so this file reads as the owner of them.
file_public_hosts=""
raw_public_hosts=""
public_hosts_mode=""
public_hosts_are_auto=0
resolve_auto_public_hosts .env

while IFS= read -r entry; do
  [ -n "${entry}" ] || continue
  # Dashboard is the fallback: the bare zone apex or a `dashboard-` name, i.e.
  # anything without a service prefix. Each service matches its prefix joined by
  # HYPHEN or DOT. The hyphenated form is the one to use — a wildcard cert at the
  # public edge covers exactly one label, so the dotted two-label form has no
  # cert and the browser aborts the handshake before Traefik is reached. The
  # dotted patterns stay so an .env written before the rename still classifies
  # each entry, rather than every name falling through to the dashboard branch
  # and last-one-win. classify_public_entry owns that case table.
  read -r kind role url < <(classify_public_entry "${entry}")
  case "${kind}" in
    skip)
      if [ "${role}" = "url" ]; then
        warn "skipping '${entry}' in STACK_PUBLIC_HOSTS — entries are DNS names, not URLs"
      else
        warn "skipping '${entry}' in STACK_PUBLIC_HOSTS — entries are DNS names"
      fi
      continue
      ;;
  esac
  case "${role}" in
    coder) public_coder_url="${url}" ;;
    kasm) public_kasm_url="${url}" ;;
    litellm) public_litellm_url="${url}" ;;
    hermes) public_hermes_url="${url}" ;;
    # Grafana is the observability bundle's only public face: Prometheus, Loki, Tempo
    # and Mimir get no vhost at all (SECURITY.md keeps the metrics backends off the LAN),
    # so nothing routes for them here and a name that claims otherwise falls to the
    # dashboard branch, which is where an unknown prefix belongs.
    grafana) public_grafana_url="${url}" ;;
    infisical) public_infisical_url="${url}" ;;
    notediscovery) public_notediscovery_url="${url}" ;;
    anchor) public_anchor_url="${url}" ;;
    drawio) public_drawio_url="${url}" ;;
    *) public_dashboard_url="${url}" ;;
  esac
  public_entries+=("${entry}")
done < <(printf '%s\n' "${raw_public_hosts}" | tr -d '\r' | tr ',' '\n' |
  sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')

# join the accepted entries back into one comma-separated value, so the list
# written to .env is exactly the list the cert SANs below are built from.
public_hosts=""
for entry in ${public_entries[@]+"${public_entries[@]}"}; do
  if [ -n "${public_hosts}" ]; then
    public_hosts="${public_hosts},${entry}"
  else
    public_hosts="${entry}"
  fi
done

# compose interpolates the raw value into HOMEPAGE_ALLOWED_HOSTS, so store the
# accepted list back; a file that was already written cleanly never differs and
# this branch stays silent. The comparison is against what the FILE held rather than
# the working value, because under `auto` the file holds the sentinel and the resolved
# list has to replace it.
if [ -n "${raw_public_hosts}" ] && [ "${file_public_hosts}" != "${public_hosts}" ]; then
  upsert_env STACK_PUBLIC_HOSTS "${public_hosts}"
elif [ "${public_hosts_are_auto}" != "1" ] &&
  [ "$(printf '%s' "${file_public_hosts}" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')" = "auto" ]; then
  # `auto` was asked for and nothing composed. Leaving the sentinel would hand compose
  # the literal word inside HOMEPAGE_ALLOWED_HOSTS, so clear it and let the LAN
  # fallbacks apply; the warning above already names the part to fix.
  upsert_env STACK_PUBLIC_HOSTS ""
fi

# Records the derivation, and clears itself on the explicit-list and LAN-only paths so
# a stale `auto` cannot keep re-deriving names the operator has since pinned by hand.
upsert_env STACK_PUBLIC_HOSTS_MODE "${public_hosts_mode}"

# The names above go into HOMEPAGE_ALLOWED_HOSTS and the cert SANs no matter what
# nginx holds, so a host that was renamed in .env but never added to the router's
# vhost table would survive bootstrap and only show up as a 421 after the
# recreate. That table is rendered here rather than hand-edited:
# proxy/router.conf.template carries the ten blocks with __EVO_HOST_*__ tokens and the
# composed names fill them. The check then runs against the file compose will actually
# mount, which STACK_ROUTER_CONF picks — an empty value leaves compose on the
# checked-in proxy/router.conf.
router_conf="proxy/router.conf"
if [ "${public_hosts_are_auto}" = "1" ] && [ -n "${public_hosts}" ] &&
  render_public_router_conf "proxy/router.conf.template" "proxy/router.gen.conf"; then
  upsert_env STACK_ROUTER_CONF "router.gen.conf"
  router_conf="proxy/router.gen.conf"
  log "rendered proxy/router.gen.conf for the public names"
else
  # LAN-only, or names pinned by hand in STACK_PUBLIC_HOSTS: the composed names are not
  # what this stack should serve, so compose stays on the checked-in conf and the check
  # below reports any pinned name its vhosts do not cover.
  upsert_env STACK_ROUTER_CONF ""
  if [ "${public_hosts_are_auto}" = "1" ] && [ -n "${public_hosts}" ]; then
    warn "the public router config was not rendered, so compose keeps mounting proxy/router.conf and its vhosts may not match STACK_PUBLIC_HOSTS"
  fi
fi
if [ -n "${public_hosts}" ]; then
  warn_missing_router_hosts "${router_conf}" ${public_entries[@]+"${public_entries[@]}"}
fi

# The self-signed pair below still serves the LAN origin, so public mode needs
# the LAN IP as well as the DNS names. STACK_LAN_HOST may legitimately be empty
# on a first run, or hold a public name someone copied from CODER_ACCESS_URL
# (which this block is about to rewrite); neither can go into an IP: SAN, so
# re-detect here and let the existing LAN block own the value otherwise.
env_lan_host="$(sed -n 's|^STACK_LAN_HOST=||p' .env | tail -n 1)"
if [ -n "${public_hosts}" ]; then
  case ",${public_hosts}," in
    ",${env_lan_host},"*) env_lan_host="" ;;
  esac
  if [ -z "${env_lan_host}" ]; then
    lan_ip="$(hostname -I 2>/dev/null | awk '{print $1}' || true)"
    if [ -z "${lan_ip}" ]; then
      # macOS fallback: first non-loopback interface
      lan_ip="$(ipconfig getifaddr en0 2>/dev/null || true)"
    fi
    if [ -n "${lan_ip}" ]; then
      upsert_env STACK_LAN_HOST "${lan_ip}"
    else
      warn "STACK_PUBLIC_HOSTS is set but no LAN IP was detected — set STACK_LAN_HOST in .env so the Coder cert keeps an IP SAN."
    fi
  fi
fi

# A missing entry leaves its key empty rather than half-derived, which is exactly
# the LAN fallback compose wants; the same upsert then clears a value left over
# from an earlier public run whose name has since been dropped.
upsert_env STACK_DASHBOARD_URL "${public_dashboard_url}"
upsert_env STACK_CODER_URL "${public_coder_url}"
upsert_env STACK_KASM_URL "${public_kasm_url}"
upsert_env STACK_LITELLM_URL "${public_litellm_url}"
upsert_env STACK_HERMES_URL "${public_hermes_url}"
# Compose feeds this to the dashboard's Grafana card (HOMEPAGE_VAR_GRAFANA_URL), so an
# empty value here is what keeps that card on its LAN fallback rather than on a
# half-composed public origin. Grafana's own GF_SERVER_ROOT_URL reads the separate
# GRAFANA_URL key, which stays operator-set the way the other LAN ports are.
upsert_env STACK_GRAFANA_URL "${public_grafana_url}"
# Compose feeds this to the Infisical card (HOMEPAGE_VAR_INFISICAL_URL), so an empty
# value here keeps that card on its LAN fallback rather than a half-composed origin.
upsert_env STACK_INFISICAL_URL "${public_infisical_url}"
# The notediscovery container reads this as SHARE_PUBLIC_ORIGIN for its share links;
# the dashboard card rides HOMEPAGE_VAR_NOTEDISCOVERY_URL.
upsert_env STACK_NOTEDISCOVERY_URL "${public_notediscovery_url}"
# The anchor container reads this as APP_URL; the dashboard card rides
# HOMEPAGE_VAR_ANCHOR_URL.
upsert_env STACK_ANCHOR_URL "${public_anchor_url}"
# The drawio container reads this as DRAWIO_SERVER_URL (the trailing slash is part of
# the contract); the dashboard card rides HOMEPAGE_VAR_DRAWIO_URL.
upsert_env STACK_DRAWIO_URL "${public_drawio_url}"

# Coder builds every workspace link and the `coder login` target from
# CODER_ACCESS_URL, so the public name is the whole point of public mode: the
# browser gets a real certificate on a secure context and the TemplateBuilderPage
# works without trusting the self-signed LAN cert at all. Workspace agents keep
# reaching the plain listener through host.docker.internal:${CODER_AGENT_TUNNEL_PORT:-3002}
# (see the compose port and the template rewrite), not through this URL.
# It is written only while a coder entry exists: clearing STACK_PUBLIC_HOSTS
# drops Coder back on whatever the file says, so the value someone set by hand
# for LAN-only use is never guessed at here.
if [ -n "${public_coder_url}" ]; then
  upsert_env CODER_ACCESS_URL "${public_coder_url}"
fi

# homepage-proxy serves TLS from proxy/certs/ and exits if the pair is missing,
# so issue it here. Re-issue when the address changes (new DHCP lease, or a
# hand-edited CODER_ACCESS_URL): a cert whose SAN no longer matches the host the
# browser uses turns into an unavoidable certificate warning.
stack_lan_host="$(sed -n 's|^STACK_LAN_HOST=||p' .env | tail -n 1)"
section "Certs"
mkdir -p proxy/certs
cert_file="proxy/certs/homepage.crt"
key_file="proxy/certs/homepage.key"
cert_needs_issue=0
if [ ! -f "${cert_file}" ] || [ ! -f "${key_file}" ]; then
  cert_needs_issue=1
elif ! openssl x509 -in "${cert_file}" -noout -text 2>/dev/null |
  grep -q "IP Address:${stack_lan_host}"; then
  cert_needs_issue=1
fi
if [ "${cert_needs_issue}" = "1" ] && [ -n "${stack_lan_host}" ]; then
  phase "issue the dashboard cert"
  openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 825 \
    -subj "/CN=${stack_lan_host}" \
    -addext "subjectAltName=IP:${stack_lan_host},DNS:localhost,DNS:homepage" \
    -keyout "${key_file}" -out "${cert_file}" 2>/dev/null
  chmod 600 "${key_file}"
  log "issued self-signed dashboard cert for ${stack_lan_host} (browsers warn once — expected on a LAN IP)"
elif [ -z "${stack_lan_host}" ]; then
  warn "no LAN host resolved, so no dashboard cert was issued — homepage-proxy will fail to start until STACK_LAN_HOST is set in .env."
fi

# The coder container terminates TLS itself (CODER_TLS_* in compose) and mounts
# this pair read-only at /etc/coder/certs; it exits if the pair is missing. The
# SAN carries coder and host.docker.internal because the compose health check
# and the workspace agents both reach the server through the host gateway, not
# through the LAN IP the browser uses. In public mode it also carries every
# STACK_PUBLIC_HOSTS name: Traefik terminates TLS for those, but anything that
# dials this origin directly (the agent tunnel's host.docker.internal hop, a
# hand-written /etc/hosts entry) gets the self-signed pair and checks it.
cert_file="proxy/certs/coder.crt"
key_file="proxy/certs/coder.key"
cert_needs_issue=0
if [ ! -f "${cert_file}" ] || [ ! -f "${key_file}" ]; then
  cert_needs_issue=1
elif ! openssl x509 -in "${cert_file}" -noout -text 2>/dev/null |
  grep -q "IP Address:${stack_lan_host}"; then
  cert_needs_issue=1
fi
# Same bug class one step later: a cert issued before public mode, or before a
# name was added to the list, has no SAN for a name the browser uses, and the
# handshake fails there with no way to click through. Re-issue when any entry is
# missing from the existing pair.
if [ "${cert_needs_issue}" = "0" ]; then
  for entry in ${public_entries[@]+"${public_entries[@]}"}; do
    if ! openssl x509 -in "${cert_file}" -noout -text 2>/dev/null |
      grep -q "DNS:${entry}"; then
      cert_needs_issue=1
      break
    fi
  done
fi
if [ "${cert_needs_issue}" = "1" ] && [ -n "${stack_lan_host}" ]; then
  coder_san_dns=""
  for entry in ${public_entries[@]+"${public_entries[@]}"}; do
    coder_san_dns="${coder_san_dns},DNS:${entry}"
  done
  phase "issue the Coder cert"
  openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 825 \
    -subj "/CN=${stack_lan_host}" \
    -addext "subjectAltName=IP:${stack_lan_host},DNS:localhost,DNS:coder,DNS:host.docker.internal${coder_san_dns}" \
    -keyout "${key_file}" -out "${cert_file}" 2>/dev/null
  chmod 600 "${key_file}"
  log "issued self-signed Coder cert for ${stack_lan_host}${public_hosts:+ and ${public_hosts}} (browsers warn once — expected on a LAN IP)"
elif [ -z "${stack_lan_host}" ]; then
  warn "no LAN host resolved, so no Coder cert was issued — the coder TLS listener will not start until STACK_LAN_HOST is set in .env."
fi

section "GPU"
if [ ! -e /dev/dri ]; then
  warn "/dev/dri not found — the IPEX-LLM Ollama service needs the Arc 140T (EVO-T1 hardware)."
fi

# The coder container runs as uid 1000 and needs the host docker group GID to
# reach the mounted socket; the group name does not exist inside the image.
docker_gid="$(getent group docker 2>/dev/null | cut -d: -f3 || true)"
if [ -n "${docker_gid}" ]; then
  if grep -q "^DOCKER_GID=" .env; then
    sed_inplace "s|^DOCKER_GID=.*|DOCKER_GID=${docker_gid}|" .env
  else
    printf '\n# GID of the host docker group, for the coder container socket access.\nDOCKER_GID=%s\n' "${docker_gid}" >>.env
  fi
  log "set DOCKER_GID=${docker_gid}"
else
  warn "could not detect the docker group GID; set DOCKER_GID in .env if workspace creation fails with 'Cannot connect to the Docker daemon'."
fi

# Hermes bind-mounts this checkout at the same host path so `docker compose`
# through the mounted socket resolves bind sources on the daemon. Refresh on a
# moved clone, but never write a path that does not hold this compose file.
# Compose mounts whatever the key names, so a value that points at no checkout
# leaves the assistant operating an empty directory while every container-level
# check still reads healthy: measured on a live box the key said /opt/stack
# while the running container had been created from the compose fallback, so
# the next recreate would have mounted an empty /opt/stack over the checkout.
host_path="$(stack_host_path)"
if [ ! -f "${host_path}/docker-compose.yml" ]; then
  warn "STACK_HOST_PATH left as it was: ${host_path} holds no docker-compose.yml. Run this from the stack checkout, or set the key by hand to its absolute path."
else
  upsert_env STACK_HOST_PATH "${host_path}"
fi

# The assistant's deploy workspace, bind-mounted at the same path so a compose project
# the assistant writes resolves its bind sources on the daemon. An operator who moved
# it keeps their path: this fills the key when it is blank and never rewrites one.
deploy_path="$(env_get .env STACK_DEPLOY_PATH)"
upsert_env STACK_DEPLOY_PATH "${deploy_path:-/opt/stack-deploy}"

# hermes-init chowns /opt/data to this pair so the gateway can reopen the
# seed after s6 drops privileges. Refresh on every run, matching DOCKER_GID.
ids="$(host_user_ids)"
upsert_env HERMES_UID "${ids%%:*}"
upsert_env HERMES_GID "${ids##*:}"

# Agent mode (Grok Build, Cline, Roo) needs structured tool calls, and the Arc
# Qwen2.5-Coder weights cannot produce them: they return the call as plain text
# with finish_reason "stop". The Spark-backed `agent` alias (one alias, one
# deployment per Spark) does work, so probe the boxes here rather than letting
# the first agent session fail silently.
# (The Arc `chat` alias — qwen2.5:7b — does emit real tool calls, so it is the
# offline substitute when no Spark answers.)
probe_agent_endpoint "SPARK1_OPENAI_URL" "$(spark_openai_url .env 1 || true)"
probe_agent_endpoint "SPARK2_OPENAI_URL" "$(spark_openai_url .env 2 || true)"
probe_agent_endpoint "SPARK3_OPENAI_URL" "$(spark_openai_url .env 3 || true)"

# ── Golden workspace image ───────────────────────────────────────────────────
# The workspace template's default image is built locally, not pulled: the Coder
# docker provider resolves it from the host image store. A workspace created without
# it fails with an opaque Docker Hub pull error, so build it here instead of leaving
# it as a README instruction someone has to notice.
#
# Last, and after every fast check above, because a cold build pulls several GB and
# takes many minutes — anything cheaper should have already failed loudly. A failure
# stays advisory: bootstrap is the script you re-run to recover, so aborting here
# would cost the "Next steps" output below.
section "Image"
dev_image="$(env_get .env DEV_IMAGE)"
dev_image="${dev_image:-evo-t1-dev:latest}"
if docker image inspect "${dev_image}" >/dev/null 2>&1; then
  log "workspace image ${dev_image} is present ($(docker image inspect --format '{{.Size}}' "${dev_image}" | awk '{printf "%.0f MB", $1/1024/1024}'))"
elif [ -n "${SKIP_DEV_IMAGE_BUILD:-}" ]; then
  note "workspace image ${dev_image} is not built yet (SKIP_DEV_IMAGE_BUILD is set) — run bazelisk run //scripts:build-dev-image before creating a workspace."
else
  log "building workspace image ${dev_image} — several GB of downloads, this takes a few minutes ..."
  phase "build ${dev_image}"
  build_rc=0
  DEV_IMAGE_TAG="${dev_image}" bash "${ROOT_DIR}/scripts/build-dev-image.sh" || build_rc=$?
  if [ "${build_rc}" != "0" ]; then
    # Almost always a pinned upstream download that failed or no internet; the build
    # script already printed the layer that stopped.
    warn "the workspace image ${dev_image} did not build (exit ${build_rc}) — workspaces cannot start until it exists. Retry with: bazelisk run //scripts:build-dev-image"
  fi
fi

# The DinD sidecar's daemon image is resolved from the host store by
# `data "docker_image"` in templates/workspace/main.tf and templates/devcontainer/main.tf, which never pull — that is the
# behaviour that keeps a LAN box with no internet from hanging mid-apply, so the
# pull has to happen here instead. Without it, enabling the toggle on a fresh box
# fails the plan with "did not find docker image 'docker:29.10.2-dind'". Advisory
# on failure: DinD is opt-in, so an offline box still gets a working stack.
DIND_IMAGE="$(dind_image_ref templates/workspace/main.tf)"
# The inspect here is for the wording only: the helper stays silent so a test can
# drive it with a fake docker, and this branch is what tells "was already there"
# from "was just pulled".
if docker image inspect "${DIND_IMAGE}" >/dev/null 2>&1; then
  log "docker-in-docker image ${DIND_IMAGE} is present"
else
  log "pulling docker-in-docker image ${DIND_IMAGE} ..."
  phase "pull ${DIND_IMAGE}"
  if ensure_dind_image "${DIND_IMAGE}"; then
    log "pulled ${DIND_IMAGE}"
  else
    warn "${DIND_IMAGE} did not pull — workspaces with docker-in-docker enabled will fail to build until it is in the local image store (retry: docker pull ${DIND_IMAGE})."
  fi
fi

# ── Template push ────────────────────────────────────────────────────────────
# Non-fatal by design: the push needs a running coder container, docker access and
# at least one registered account, none of which a fresh clone has, and
# push-template.sh exits 0 with a one-line reason when it cannot run. It needs no
# host coder CLI and no `coder login`: it drives the CLI inside the coder container
# over loopback, and it pushes both templates, workspace first. A non-zero here
# means at least one of those pushes was attempted and failed.
section "Templates"
if [ -n "${SKIP_TEMPLATE_PUSH:-}" ]; then
  note "template push skipped (SKIP_TEMPLATE_PUSH is set) — run bazelisk run //scripts:push-template after registering an account."
else
  push_rc=0
  phase "push templates"
  bash "${ROOT_DIR}/scripts/push-template.sh" || push_rc=$?
  if [ "${push_rc}" != "0" ]; then
    warn "template push failed (exit ${push_rc}) — retry the failed one with: bazelisk run //scripts:push-template -- [name]"
  fi
fi

# ── Coder Agents wiring ──────────────────────────────────────────────────────
# The control-plane chat agent cannot answer a single prompt until the deployment
# has a chat model config, and its subagent lanes (general/explore/compaction/
# title_generation) default to nothing once pinned lanes are wanted.
# scripts/coder-agents.sh writes all of that through the server API — the
# `litellm` provider, the `agent` + thinking + `chat` model configs, the four
# lane pins, and the system-prompt addendum that teaches delegation to the Grok
# Build CLI. It
# mints its own short-lived admin token from Postgres (like push-template.sh),
# skips cleanly while the stack is down or nobody has registered yet, and reuses
# what is already wired, so this step is safe to re-run beside the push above.
section "Agents"
if [ -n "${SKIP_CODER_AGENTS:-}" ]; then
  note "Coder Agents wiring skipped (SKIP_CODER_AGENTS is set) — run bazelisk run //scripts:coder-agents -- --apply after the stack is up."
else
  agents_rc=0
  phase "wire Coder Agents"
  bash "${ROOT_DIR}/scripts/coder-agents.sh" --apply || agents_rc=$?
  if [ "${agents_rc}" != "0" ]; then
    warn "the Coder Agents wiring did not complete (exit ${agents_rc}) — check with: bazelisk run //scripts:coder-agents -- --dry-run (once the stack is up), then re-run bazelisk run //scripts:coder-agents -- --apply."
  fi
fi

# ── Spark fleet ──────────────────────────────────────────────────────────────
# The optional DGX Spark boxes all serve the same Qwen4-35B-A3B weights, served as
# `qwen4-35b-a3b-nvfp4`, behind one `agent` model group whose session pins ride on
# top of `least-busy`, so they have to agree on everything that changes an answer:
# same model id, same PARALLEL stream count, same context window, same KV dtype.
# A box that differs keeps receiving traffic and answers with a
# degraded or wrong completion, and because LiteLLM v1.114.2 builds its Router with
# ignore_invalid_deployments forced to True, a box serving a model id that is spelled
# even one character differently is dropped from the model group at boot — after which
# it answers curl perfectly well while the proxy reports "No deployments available".
# Hence two scripts: spark-configure.sh asserts what each box is set up to run and
# writes sparks/<host>.env with --apply, spark-verify.sh proves the fleet still agrees
# with itself.
#
# Advisory for the same reason as the two steps above: a Spark that is switched off, has
# no server on it, or is not an ssh target from this box is a "not yet" state, so an
# unreachable host prints why and bootstrap still finishes. Hosts come from SPARK_HOSTS
# in the process environment when set; with nothing set both scripts derive the fleet's
# addresses from the SPARK*_URL keys in .env (host part of each), so a .env that names
# real boxes gets those boxes checked instead of being told to retype them. A .env
# still on the shipped spark-<n>.lan placeholders checks those names anyway — they do
# not resolve, so they skip as a "not yet" state rather than failing.
# --no-tests keeps the recipe's own probes — a
# 195k-token needle plus a 1/2/4/5-client bench sweep, minutes per box — out of a
# bootstrap run; re-run bazelisk run //scripts:spark-verify (without --no-tests) to get them back.
section "Spark"
if [ -n "${SKIP_SPARKS:-}" ]; then
  note "Spark fleet check skipped (SKIP_SPARKS is set) — run bazelisk run //scripts:spark-verify -- --no-tests to check the boxes."
else
  spark_rc=0
  phase "check Spark config"
  bash "${ROOT_DIR}/scripts/spark-configure.sh" || spark_rc=$?
  if [ "${spark_rc}" != "0" ]; then
    warn "the Spark config check did not complete (exit ${spark_rc}) — no sparks/<host>.env was written. Name the boxes with SPARK_HOSTS and check SPARK_SSH_USER, then re-run bazelisk run //scripts:spark-configure."
  fi
  verify_rc=0
  phase "verify Spark fleet"
  bash "${ROOT_DIR}/scripts/spark-verify.sh" --no-tests || verify_rc=$?
  if [ "${verify_rc}" != "0" ]; then
    warn "the Spark fleet check failed (exit ${verify_rc}) — one of three things: a box is DOWN (an address someone wrote down that answers nothing, and not one you accounted for with --expect-down), a reachable box disagrees with its peers, or its model id is spelled differently from the one litellm/config.yaml declares. A DOWN box is the case failover exists for, and the proxy is what pulls it out of rotation: the health filter behind enable_health_check_routing in litellm/config.yaml, not cooldown, which ignores APIConnectionError. Re-run bazelisk run //scripts:spark-verify -- --no-tests for the per-box detail and the proxy's /health/readiness for what the router currently believes, and bazelisk run //scripts:spark-configure -- --apply <host> to write a model-id fix."
  fi
fi

log ""
log "Next steps:"
log "  1. bazelisk run //scripts:build-dev-image   # one-time polyglot workspace image (re-run if the build above failed)"
log "  2. bazelisk run //scripts:prod-stack -- up"
# Public mode wins for the browser-facing steps: those names resolve from
# anywhere and Traefik serves them a real certificate, so printing the LAN form
# would send remote users to an address their machine cannot reach.
coder_reach_url="${public_coder_url:-https://<host>:3001}"
dash_reach_url="${public_dashboard_url:-https://${stack_lan_host:-<host>}}"
litellm_port="$(env_get .env LITELLM_PORT)"
litellm_reach_url="${public_litellm_url:-http://${stack_lan_host:-<host>}:${litellm_port:-4000}}"
log "  3. Open ${coder_reach_url} and register the first account (it becomes the site admin)"
log "  4. bazelisk run //scripts:push-template   # re-run after step 3 if the push above skipped (image=${dev_image})"
log "  5. bazelisk run //scripts:pull-models   # pulls the OLLAMA_MODELS listed in .env"
log "  6. bazelisk run //scripts:coder-agents -- --apply   # wires the control-plane chat agent (LiteLLM provider + thinking models + pins + system prompt). prod-stack/dev-stack up also start this with --wait after compose is up, so registering the first account is enough; re-run --apply if you skipped that."
log '  7. bazelisk run //scripts:spark-verify -- --no-tests   # read-only Spark fleet check (checks the hosts named by the SPARK*_URL keys in .env; SPARK_HOSTS="host1 host2 ..." overrides that; drop --no-tests for the 195k/bench sweep, which holds the needle off a box that has requests running unless you pass --needle)'
log "  8. Kasm first boot: http://<host>:3000 (wizard), then http://<host>:4443 (UI)"
log "  9. Dashboard: ${dash_reach_url}/ (login password: the HOMEPAGE_AUTH_PASSWORD line in .env, never printed here — bazelisk run //scripts:dashboard-password rotates it)"
log " 10. LiteLLM: ${litellm_reach_url}/health — the transport every agent routes through; bazelisk run //scripts:dev-stack -- status reports on the whole stack at once"
hermes_port="$(env_get .env HERMES_WEBAPP_PORT)"
hermes_reach_url="${public_hermes_url:-http://${stack_lan_host:-<host>}:${hermes_port:-9120}}"
log " 11. Hermes: ${hermes_reach_url} — on-device host assistant (basic auth is HERMES_DASHBOARD_USER / HERMES_DASHBOARD_PASSWORD in .env, never printed here). Docs: docs/hermes.md"
grafana_port="$(env_get .env GRAFANA_PORT)"
grafana_reach_url="${public_grafana_url:-http://${stack_lan_host:-<host>}:${grafana_port:-3005}}"
log " 12. Grafana: ${grafana_reach_url} - the observability bundle's UI (admin is GRAFANA_ADMIN_USER / GRAFANA_ADMIN_PASSWORD in .env, never printed here). It and its four backends come up only under the observability profile, so a stack started with OBSERVABILITY_ENABLED=false answers nothing here."
ok "bootstrap"
summary "bazelisk run //scripts:prod-stack -- up"
