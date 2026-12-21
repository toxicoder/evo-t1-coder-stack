#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## domain.bats -- hermetic coverage for scripts/lib/domain.sh.
#
# The library is the single place a public hostname is composed, so this suite
# pins the whole grammar: `<service>-<environment>-<suffix>.<base>`, always ONE
# label under the zone. Ten of these names are typed by nobody any more -- the
# operator sets a zone, a box label and a service prefix, and the router table,
# the HOMEPAGE_ALLOWED_HOSTS entries, the cert SANs and the ten STACK_*_URL keys
# all follow from what these functions print. A wrong character here becomes a
# 421 at the edge or a card that points at a name nothing answers, so the
# assertions are on exact strings rather than shapes.
#
# Two behaviours are pinned deliberately because they were found broken first:
# the zone-apex path (no service label) must survive `set -u`, and an unusable
# part must refuse loudly rather than compose a name nobody owns.
#
# No stubs are needed: nothing here touches the network, docker, or .env.
#
# Usage: bazelisk test //tests:bats_domain_test   (from any cwd)

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  if [ ! -f "${REPO_ROOT}/scripts/lib/domain.sh" ]; then
    skip "scripts/lib/domain.sh is not in the tree"
  fi
  cd "${BATS_TEST_TMPDIR}" || return 1
  # The parts come from the environment, so a key left over from the host shell
  # would silently change every expected name in this suite.
  unset STACK_DOMAIN_BASE STACK_SUBDOMAIN_SUFFIX STACK_ENV_LABEL
  unset STACK_CODER_NAME STACK_KASM_NAME STACK_LITELLM_NAME STACK_HERMES_NAME
  unset STACK_GRAFANA_NAME
  unset STACK_INFISICAL_NAME
  unset STACK_NOTEDISCOVERY_NAME STACK_ANCHOR_NAME STACK_DRAWIO_NAME
  unset STACK_DASHBOARD_NAME
  # domain.sh ships no zone and no suffix default, so this suite exports the example
  # zone every name is composed from; a checkout that names no zone composes none.
  export STACK_DOMAIN_BASE=example.com
  export STACK_SUBDOMAIN_SUFFIX=mybox
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/scripts/lib/domain.sh"
}

# ---------------------------------------------------------------- domain_part_value

@test "domain_part_value: lowercases, trims spaces and strips a trailing zone dot" {
  run domain_part_value "  MyBox-Case. "
  [ "${status}" -eq 0 ]
  [ "${output}" = "mybox-case" ]
}

@test "domain_part_value: a pasted URL is refused, not salvaged into a host" {
  # Guessing a domain out of `https://x/` would turn a typo into a live public name.
  # Refusal is what makes bootstrap say "composed no name" and stay LAN-only.
  run domain_part_value "https://Coder.Example.COM/"
  [ "${status}" -eq 1 ]
  [ "${output}" = "" ]
}

@test "domain_part_value: an empty part is legal and prints nothing" {
  run domain_part_value ""
  [ "${status}" -eq 0 ]
  [ "${output}" = "" ]
}

@test "domain_part_value: a part with a slash, a port or an underscore is refused" {
  run domain_part_value "bad/path"
  [ "${status}" -eq 1 ]
  run domain_part_value "box:8080"
  [ "${status}" -eq 1 ]
  run domain_part_value "bad_box"
  [ "${status}" -eq 1 ]
}

@test "domain_part_value: a part that strips away to nothing is refused, not empty" {
  # The empty case above is a legal "no part here". A value that carried characters and
  # then lost all of them to the leading/trailing dot-and-hyphen strip is a different
  # answer: the operator wrote something that is not a label, and reading it as empty
  # would compose the bare apex with nothing said.
  run domain_part_value "---"
  [ "${status}" -eq 1 ]
  run domain_part_value "."
  [ "${status}" -eq 1 ]
  run domain_part_value "-.-"
  [ "${status}" -eq 1 ]
  # Whitespace-only is still empty: the trim runs before the strip, so this stays legal.
  run domain_part_value "   "
  [ "${status}" -eq 0 ]
  [ "${output}" = "" ]
}

# ---------------------------------------------------------------------- domain_part

@test "domain_part: an unset variable falls back to the caller's default" {
  run domain_part STACK_CODER_NAME coder
  [ "${status}" -eq 0 ]
  [ "${output}" = "coder" ]
}

@test "domain_part: the environment wins over the default" {
  STACK_CODER_NAME=coder2 run domain_part STACK_CODER_NAME coder
  [ "${status}" -eq 0 ]
  [ "${output}" = "coder2" ]
}

@test "domain_part: an unusable value is refused rather than sanitized into a name" {
  STACK_DOMAIN_BASE="not a domain!" run domain_part STACK_DOMAIN_BASE example.com
  [ "${status}" -eq 1 ]
  [ "${output}" = "" ]
}

# ----------------------------------------------------------- domain_service_default

@test "domain_service_default: the nine services carry their shipped prefixes" {
  run domain_service_default STACK_CODER_NAME
  [ "${output}" = "coder" ]
  run domain_service_default STACK_KASM_NAME
  [ "${output}" = "kasm" ]
  run domain_service_default STACK_LITELLM_NAME
  [ "${output}" = "litellm" ]
  run domain_service_default STACK_HERMES_NAME
  [ "${output}" = "hermes" ]
  # Grafana is the observability bundle's only public face; the metrics backends stay
  # unexposed, so there is deliberately no STACK_PROMETHEUS_NAME or similar key here.
  run domain_service_default STACK_GRAFANA_NAME
  [ "${status}" -eq 0 ]
  [ "${output}" = "grafana" ]
  # Infisical is the other role behind a compose profile (secrets), and like grafana it
  # carries a shipped prefix: domain.sh composes its name whether or not that profile is
  # on, so a secrets-less deploy just has no container behind the vhost.
  run domain_service_default STACK_INFISICAL_NAME
  [ "${status}" -eq 0 ]
  [ "${output}" = "infisical" ]
  # The three always-on services carry a shipped prefix of their own too; none of them
  # rides a compose profile, so domain.sh composes their names unconditionally.
  run domain_service_default STACK_NOTEDISCOVERY_NAME
  [ "${status}" -eq 0 ]
  [ "${output}" = "notediscovery" ]
  run domain_service_default STACK_ANCHOR_NAME
  [ "${status}" -eq 0 ]
  [ "${output}" = "anchor" ]
  run domain_service_default STACK_DRAWIO_NAME
  [ "${status}" -eq 0 ]
  [ "${output}" = "drawio" ]
}

@test "domain_service_default: the dashboard and an unknown key have no label" {
  run domain_service_default STACK_DASHBOARD_NAME
  [ "${status}" -eq 0 ]
  [ "${output}" = "" ]
  run domain_service_default STACK_NOT_A_SERVICE
  [ "${status}" -eq 0 ]
  [ "${output}" = "" ]
}

# --------------------------------------------------------------- public_host_for

@test "public_host_for: the shipped defaults compose the documented names" {
  run public_host_for STACK_CODER_NAME coder
  [ "${status}" -eq 0 ]
  [ "${output}" = "coder-mybox.example.com" ]
  run public_host_for STACK_HERMES_NAME hermes
  [ "${status}" -eq 0 ]
  [ "${output}" = "hermes-mybox.example.com" ]
  run public_host_for STACK_GRAFANA_NAME grafana
  [ "${status}" -eq 0 ]
  [ "${output}" = "grafana-mybox.example.com" ]
}

@test "public_host_for: an environment label goes AFTER the service, keeping the prefix first" {
  # Order matters twice over: classify_public_entry routes an entry by its service
  # prefix, and a wildcard cert only covers one label under the zone.
  export STACK_ENV_LABEL=dev
  run public_host_for STACK_CODER_NAME coder
  [ "${status}" -eq 0 ]
  [ "${output}" = "coder-dev-mybox.example.com" ]
  run public_host_for STACK_GRAFANA_NAME grafana
  [ "${status}" -eq 0 ]
  [ "${output}" = "grafana-dev-mybox.example.com" ]
}

@test "public_host_for: an empty service label yields the zone apex" {
  run public_host_for STACK_DASHBOARD_NAME ""
  [ "${status}" -eq 0 ]
  [ "${output}" = "mybox.example.com" ]
}

@test "public_host_for: the apex path survives set -u with no service label" {
  # The regression this pins: `service` was only assigned when a key was passed, so
  # the dashboard branch read an unbound variable under the entry scripts' set -u
  # and the dashboard silently vanished from every derived list.
  run bash -c 'set -u; source "$1/scripts/lib/domain.sh"; public_host_for STACK_DASHBOARD_NAME ""' \
    _ "${REPO_ROOT}"
  [ "${status}" -eq 0 ]
  [ "${output}" = "mybox.example.com" ]
}

@test "public_host_for: base, suffix and the service label are all operator-controlled" {
  export STACK_DOMAIN_BASE=example.com
  export STACK_SUBDOMAIN_SUFFIX=BOX-01
  export STACK_CODER_NAME=cdr
  run public_host_for STACK_CODER_NAME coder
  [ "${status}" -eq 0 ]
  [ "${output}" = "cdr-box-01.example.com" ]
}

@test "public_host_for: an unusable part prints nothing and returns non-zero" {
  export STACK_DOMAIN_BASE="http://wrong/x"
  run public_host_for STACK_CODER_NAME coder
  [ "${status}" -eq 1 ]
  [ "${output}" = "" ]
}

@test "public_host_for: an unusable suffix is refused, not joined" {
  # A suffix that cannot be a DNS label is refused rather than pasted into an origin,
  # a certificate SAN or a server_name; a junk value must never compose a name.
  export STACK_SUBDOMAIN_SUFFIX="bad suffix!"
  run public_host_for STACK_CODER_NAME coder
  [ "${status}" -eq 1 ]
  [ "${output}" = "" ]
}

@test "public_host_for: a suffix that normalizes to no label is refused, not read as empty" {
  # `---` and `.` carry characters but strip away to nothing. Reading them as "no suffix"
  # would silently compose the bare apex, the one name a `*.<base>` wildcard does not
  # cover, so the refusal is the honest answer: nothing composes and the caller stays on
  # its LAN default. Only a genuinely empty or whitespace-only value means "no suffix".
  local junk
  for junk in "---" "." "-.-" "..." "-"; do
    export STACK_SUBDOMAIN_SUFFIX="${junk}"
    run public_host_for STACK_CODER_NAME coder
    [ "${status}" -eq 1 ]
    [ "${output}" = "" ]
  done
}

@test "public_host_for: a whitespace-only suffix is empty, not junk" {
  # The two cases above are the seam this pins from the other side: spaces trim away
  # before normalization, so this is the optional-suffix path and not a refusal.
  export STACK_SUBDOMAIN_SUFFIX="   "
  run public_host_for STACK_CODER_NAME coder
  [ "${status}" -eq 0 ]
  [ "${output}" = "coder.example.com" ]
}

@test "public_host_for: an empty suffix is dropped, not refused, and leaves no stray hyphen" {
  # The suffix is optional: empty composes <service>.<base>, and the dropped part must
  # not leave a hyphen behind as in `coder-.example.com`.
  export STACK_SUBDOMAIN_SUFFIX=""
  run public_host_for STACK_CODER_NAME coder
  [ "${status}" -eq 0 ]
  [ "${output}" = "coder.example.com" ]
  assert_not_match "no stray hyphen" "coder-\." "${output}"
}

@test "public_host_for: an unset suffix composes the same name" {
  unset STACK_SUBDOMAIN_SUFFIX
  run public_host_for STACK_CODER_NAME coder
  [ "${status}" -eq 0 ]
  [ "${output}" = "coder.example.com" ]
}

@test "public_host_for: the bare apex is reached when service, label and suffix are all empty" {
  # With no service, environment label or suffix the name is the bare zone itself.
  unset STACK_SUBDOMAIN_SUFFIX STACK_ENV_LABEL
  run public_host_for STACK_DASHBOARD_NAME ""
  [ "${status}" -eq 0 ]
  [ "${output}" = "example.com" ]
}

# ------------------------------------------------------------ public_hosts_default

@test "public_hosts_default: the ten names come out dashboard-first" {
  run public_hosts_default
  [ "${status}" -eq 0 ]
  [ "${output}" = "mybox.example.com,coder-mybox.example.com,kasm-mybox.example.com,litellm-mybox.example.com,hermes-mybox.example.com,grafana-mybox.example.com,infisical-mybox.example.com,notediscovery-mybox.example.com,anchor-mybox.example.com,drawio-mybox.example.com" ]
}

@test "public_hosts_default: an environment label reaches all ten names" {
  export STACK_ENV_LABEL=dev
  run public_hosts_default
  [ "${output}" = "dev-mybox.example.com,coder-dev-mybox.example.com,kasm-dev-mybox.example.com,litellm-dev-mybox.example.com,hermes-dev-mybox.example.com,grafana-dev-mybox.example.com,infisical-dev-mybox.example.com,notediscovery-dev-mybox.example.com,anchor-dev-mybox.example.com,drawio-dev-mybox.example.com" ]
}

@test "public_hosts_default: a single broken service is skipped, the rest survive" {
  export STACK_KASM_NAME="bad name"
  run public_hosts_default
  [ "${status}" -eq 0 ]
  assert_not_match "the broken service is left out" "kasm" "${output}"
  assert_match "coder survives" "coder-mybox\.example\.com" "${output}"
  assert_match "hermes survives" "hermes-mybox\.example\.com" "${output}"
  assert_match "grafana survives" "grafana-mybox\.example\.com" "${output}"
  # A skipped service must not leave an empty list item behind.
  assert_not_match "no empty list item" ",," "${output}"
}

@test "public_hosts_default: a broken zone yields an empty line, which is LAN-only" {
  export STACK_DOMAIN_BASE="still not a domain"
  run public_hosts_default
  [ "${status}" -eq 0 ]
  [ "${output}" = "" ]
}

@test "public_hosts_default: an unusable grafana name costs only the grafana name" {
  # Grafana rides the observability compose profile, so a bad STACK_GRAFANA_NAME has to
  # drop that one name and leave the names the stack has always served. The alternative
  # would be a typo in one optional key taking Coder and Kasm off the public edge.
  export STACK_GRAFANA_NAME="graf ana!"
  run public_hosts_default
  [ "${status}" -eq 0 ]
  assert_not_match "grafana is left out" "grafana-mybox" "${output}"
  assert_match "coder survives" "coder-mybox\.example\.com" "${output}"
  assert_match "hermes survives" "hermes-mybox\.example\.com" "${output}"
  assert_not_match "no empty list item" ",," "${output}"
}

# -------------------------------------------------------------- public_urls_default

@test "public_urls_default: ten origins in the order bootstrap writes them" {
  run public_urls_default
  [ "${status}" -eq 0 ]
  [ "${#lines[@]}" -eq 10 ]
  [ "${lines[0]}" = "STACK_DASHBOARD_URL=https://mybox.example.com" ]
  [ "${lines[1]}" = "STACK_CODER_URL=https://coder-mybox.example.com" ]
  [ "${lines[2]}" = "STACK_KASM_URL=https://kasm-mybox.example.com" ]
  [ "${lines[3]}" = "STACK_LITELLM_URL=https://litellm-mybox.example.com" ]
  [ "${lines[4]}" = "STACK_HERMES_URL=https://hermes-mybox.example.com" ]
  [ "${lines[5]}" = "STACK_GRAFANA_URL=https://grafana-mybox.example.com" ]
  [ "${lines[6]}" = "STACK_INFISICAL_URL=https://infisical-mybox.example.com" ]
  [ "${lines[7]}" = "STACK_NOTEDISCOVERY_URL=https://notediscovery-mybox.example.com" ]
  [ "${lines[8]}" = "STACK_ANCHOR_URL=https://anchor-mybox.example.com" ]
  [ "${lines[9]}" = "STACK_DRAWIO_URL=https://drawio-mybox.example.com" ]
}

@test "public_urls_default: a name that will not compose is written empty, clearing the key" {
  # An empty value is what lets compose fall back to its LAN default, so the key has
  # to be present with nothing after the equals sign.
  export STACK_HERMES_NAME="nope!"
  run public_urls_default
  [ "${status}" -eq 0 ]
  [ "${lines[4]}" = "STACK_HERMES_URL=" ]
  [ "${lines[1]}" = "STACK_CODER_URL=https://coder-mybox.example.com" ]
}

@test "public_urls_default: an unusable grafana name clears only STACK_GRAFANA_URL" {
  # The observability profile is optional, so Grafana failing to compose must not take
  # the other origins with it; and the key still has to be written empty so a value left
  # over from an earlier public run cannot keep pointing the card at a dead name.
  export STACK_GRAFANA_NAME="graf ana!"
  run public_urls_default
  [ "${status}" -eq 0 ]
  [ "${#lines[@]}" -eq 10 ]
  [ "${lines[5]}" = "STACK_GRAFANA_URL=" ]
  [ "${lines[4]}" = "STACK_HERMES_URL=https://hermes-mybox.example.com" ]
}

# -------------------------------------------------------- render_public_router_conf

@test "render_public_router_conf: the shipped defaults fill every vhost" {
  export STACK_ENV_LABEL=dev
  render_public_router_conf "${REPO_ROOT}/proxy/router.conf.template" "${BATS_TEST_TMPDIR}/router.conf"
  [ -f "${BATS_TEST_TMPDIR}/router.conf" ]
  for name in dev-mybox.example.com coder-dev-mybox.example.com \
    kasm-dev-mybox.example.com litellm-dev-mybox.example.com \
    hermes-dev-mybox.example.com grafana-dev-mybox.example.com \
    infisical-dev-mybox.example.com notediscovery-dev-mybox.example.com \
    anchor-dev-mybox.example.com drawio-dev-mybox.example.com; do
    grep -qF -- "server_name ${name};" "${BATS_TEST_TMPDIR}/router.conf" ||
      fail "rendered router conf is missing server_name ${name};"
  done
}

@test "render_public_router_conf: an unusable grafana name refuses the whole table" {
  # All-or-nothing is the point: a vhost table that omits Grafana answers 421 for a Host
  # Traefik is still forwarding, which reads as an edge bug rather than a bad naming key.
  export STACK_GRAFANA_NAME="graf ana!"
  run render_public_router_conf "${REPO_ROOT}/proxy/router.conf.template" "${BATS_TEST_TMPDIR}/router.conf"
  [ "${status}" -ne 0 ]
  [ ! -e "${BATS_TEST_TMPDIR}/router.conf" ]
  assert_match "it names the service it could not compose" "grafana" "${output}"
  assert_match "it says why" "^warning:" "${output}"
}

@test "render_public_router_conf: nothing is written when a part is unusable" {
  export STACK_DOMAIN_BASE="nope / nope"
  run render_public_router_conf "${REPO_ROOT}/proxy/router.conf.template" "${BATS_TEST_TMPDIR}/router.conf"
  [ "${status}" -ne 0 ]
  [ ! -e "${BATS_TEST_TMPDIR}/router.conf" ]
  assert_match "it says why" "^warning:" "${output}"
}

@test "render_public_router_conf: a missing template is a warning, not a silent pass" {
  run render_public_router_conf "${BATS_TEST_TMPDIR}/absent.template" "${BATS_TEST_TMPDIR}/router.conf"
  [ "${status}" -ne 0 ]
  assert_match "it says why" "^warning:" "${output}"
  [ ! -e "${BATS_TEST_TMPDIR}/router.conf" ]
}

@test "render_public_router_conf: the template and the shipped default conf cannot drift" {
  # proxy/router.conf is this template rendered under the example zone (base plus
  # suffix, no environment label), and it is what compose mounts when STACK_ROUTER_CONF
  # is empty. If the two diverge, a LAN-only deploy serves a vhost table that no longer
  # matches the naming rules.
  export STACK_DOMAIN_BASE=example.com
  export STACK_SUBDOMAIN_SUFFIX=mybox
  unset STACK_ENV_LABEL
  render_public_router_conf "${REPO_ROOT}/proxy/router.conf.template" "${BATS_TEST_TMPDIR}/router.conf"
  run cmp "${REPO_ROOT}/proxy/router.conf" "${BATS_TEST_TMPDIR}/router.conf"
  [ "${status}" -eq 0 ]
}
