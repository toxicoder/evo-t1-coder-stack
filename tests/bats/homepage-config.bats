#!/usr/bin/env bats
#
# ## homepage-config.bats - guardrails for the dashboard payload.
#
# `homepage/config/*.yaml` is bind-mounted into the dashboard file by file, and before
# this suite nothing in the repository read it: `//:validate` only proved the files
# parse, so a dashboard could be silently wrong - a card whose href names a compose
# service (a link only the container could follow), a layout row wider than the cards
# that fill it, a token compose never fills, a bookmark written as a mapping instead of
# the list of {abbr, href} the app reads (the tile then loads with a name and nothing
# else), a fifth customapi mapping the shipped bundle slices away, a local icon outside
# the one path the auth middleware exempts.
#
# tests/homepage_config_check.py is the rulebook; this suite proves three things about
# it: the shipped payload satisfies it, each rule still fires when its invariant is
# broken (a check that cannot fail guards nothing), and the search lane - the card, the
# header search box and the compose variable behind both - keeps the shape the
# dashboard needs. The observability lane is pinned the same way: five cards, one per
# bundle service, each badge pointed at that service's own health endpoint. The secrets
# bundle card is pinned too: one card under Host, its link a compose token, its badge the
# container's own root path over compose DNS. The two inference cards are pinned the same
# way: two cards in the Models row, their links and badges tokens, the five compose keys
# behind them, and an operator override key in front of each of those five. The two
# always-on notes groups are pinned the same way: three cards across Notes and Diagrams,
# each link a compose token, each badge the container's own health path over compose DNS,
# and each row exactly as wide as the cards it holds.
#
# Usage: bazelisk test //tests:bats_homepage_config_test   (from any cwd)
# Safety: reads homepage/config/*.yaml, docker-compose.yml and the checker; writes only
#         into BATS_TEST_TMPDIR.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
CHECKER=""
CONFIG_DIR=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  CHECKER="${REPO_ROOT}/tests/homepage_config_check.py"
  [[ -f "${CHECKER}" ]] || skip "tests/homepage_config_check.py is not in the tree"
  CONFIG_DIR="${REPO_ROOT}/homepage/config"
  [[ -d "${CONFIG_DIR}" ]] || skip "homepage/config is not reachable from ${REPO_ROOT}"
  python3 -c 'import yaml' >/dev/null 2>&1 || skip "PyYAML is not installed"
}

# scratch_tree - copy the payload into a scratch root and print its path, so a test can
# break exactly one invariant without touching the tree the other tests read.
#
# The -L is load-bearing: under Bazel the payload reaches runfiles as a symlink to the
# file in the working tree, `cp -r` copies the link rather than the bytes, and a mutation
# would then open the repository's own YAML through that link and rewrite it.
scratch_tree() {
  local root="${BATS_TEST_TMPDIR}/root"
  mkdir -p "${root}/homepage"
  cp -rL "${CONFIG_DIR}" "${root}/homepage/config"
  cp -L "${REPO_ROOT}/docker-compose.yml" "${root}/"
  printf '%s\n' "${root}"
}

# check_fires <root> <name> - the checker must fail, naming that check.
check_fires() {
  local out; out="$(findings "$1")"
  assert_match "the checker exits 1" "exit=1" "${out}"
  assert_match "the ${2} check fires" "${2}" "${out}"
}

# findings <root> - run the checker against a scratch root and print its exit code with
# its output, so one assert can name the check and another can insist it was a failure.
findings() {
  local out rc
  out="$(python3 "${CHECKER}" --root "$1" 2>&1)"
  rc=$?
  printf 'exit=%s\n%s\n' "${rc}" "${out}"
}

@test "the shipped payload satisfies every dashboard invariant" {
  run --separate-stderr python3 "${CHECKER}" --root "${REPO_ROOT}"
  assert_eq "clean payload" "0" "${status}"
  assert_match "reports zero findings" "summary: 0 findings" "${output}"
}

@test "the checker refuses a tree with no payload instead of reporting it clean" {
  local root="${BATS_TEST_TMPDIR}/empty"
  mkdir -p "${root}"
  run --separate-stderr python3 "${CHECKER}" --root "${root}"
  assert_eq "refused" "1" "${status}"
  assert_match "names the missing file" "error: missing:" "${output}"
}

@test "an undeclared HOMEPAGE_VAR token is a finding" {
  local root; root="$(scratch_tree)"
  sed -i 's/HOMEPAGE_VAR_SEARCH_URL/HOMEPAGE_VAR_BOGUS_URL/' "${root}/homepage/config/services.yaml"
  check_fires "${root}" token-declared
}

@test "a HOMEPAGE_VAR key no config file uses is a finding" {
  local root; root="$(scratch_tree)"
  sed -i 's/^      HOMEPAGE_VAR_AGENT_URL:/      HOMEPAGE_VAR_AGENT_URL_ORPHAN:/' "${root}/docker-compose.yml"
  check_fires "${root}" token-used
}

@test "a group with no layout entry is a finding" {
  local root; root="$(scratch_tree)"
  sed -i 's/^- Host:/- Boxes:/' "${root}/homepage/config/services.yaml"
  check_fires "${root}" layout-group
}

@test "a layout row whose columns do not match its cards is a finding" {
  local root; root="$(scratch_tree)"
  python3 - "${root}/homepage/config/services.yaml" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
extra = (
    "    - Second-ollama:\n"
    "        icon: mdi-chip\n"
    "        description: an extra card that makes the row wider than columns says\n"
    "        siteMonitor: http://ollama:11434/api/version\n\n"
)
open(path, "w", encoding="utf-8").write(text.replace("    # Ollama has no href on purpose:", extra + "    # Ollama has no href on purpose:", 1))
PY
  check_fires "${root}" row-columns
}

@test "an href that names a compose service is a finding" {
  local root; root="$(scratch_tree)"
  sed -i 's|href: "{{HOMEPAGE_VAR_KASM_URL}}"|href: http://kasm:4443/|' "${root}/homepage/config/services.yaml"
  check_fires "${root}" href-browser
}

@test "a probe that hard-codes an address literal is a finding" {
  local root; root="$(scratch_tree)"
  sed -i 's|siteMonitor: http://searxng:8181/healthz|siteMonitor: http://192.168.4.20:8181/healthz|' "${root}/homepage/config/services.yaml"
  check_fires "${root}" monitor-network
}

# The Spark boxes are off-stack, so compose DNS cannot reach them and a hostname
# written into docker-compose.yml names a machine nobody owns. Each box is named
# once, by SPARKn_HOST in .env, and compose composes every URL from it.
@test "a Spark URL that names a host in compose is a finding" {
  local root; root="$(scratch_tree)"
  sed -i 's|^      HOMEPAGE_VAR_SPARK1_HEALTH: .*|      HOMEPAGE_VAR_SPARK1_HEALTH: ${SPARK1_HEALTH_URL:-http://spark-off.example:8888/health}|' "${root}/docker-compose.yml"
  check_fires "${root}" spark-host
}

@test "a Spark URL whose fallback is an address literal is a finding" {
  local root; root="$(scratch_tree)"
  sed -i 's|^      HOMEPAGE_VAR_AGENT_HEALTH: .*|      HOMEPAGE_VAR_AGENT_HEALTH: ${AGENT_MODEL_URL:-http://192.168.4.20:8888/v1/models}|' "${root}/docker-compose.yml"
  check_fires "${root}" spark-host
}

@test "the Spark cards and the LiteLLM deployments read one hostname per box" {
  # Pinned because the cards once defaulted to a spark-<n>.lan literal that no
  # operator's .env agreed with: configure the boxes and the cards went stale.
  local compose; compose="$(cat "${REPO_ROOT}/docker-compose.yml")"
  assert_match "box 1 agent deployment" 'SPARK1_OPENAI_URL: \$\{SPARK1_OPENAI_URL:-http://\$\{SPARK1_HOST' "${compose}"
  assert_match "box 1 health card" 'HOMEPAGE_VAR_SPARK1_HEALTH: \$\{SPARK1_HEALTH_URL:-http://\$\{SPARK1_HOST' "${compose}"
  assert_match "agent card rides box 2 host" 'HOMEPAGE_VAR_AGENT_HEALTH: \$\{AGENT_MODEL_URL:-http://\$\{SPARK2_HOST' "${compose}"
  assert_match "box 2 agent deployment reads box 2 host" 'SPARK2_OPENAI_URL: \$\{SPARK2_OPENAI_URL:-http://\$\{SPARK2_HOST' "${compose}"
  assert_not_match "no LAN hostname left in compose" 'spark-[123]\.lan' "${compose}"
}

@test "a block widget with more mappings than the bundle renders is a finding" {
  local root; root="$(scratch_tree)"
  python3 - "${root}/homepage/config/services.yaml" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
extra = "".join(f"              - field: extra_{i}\n                label: Extra {i}\n" for i in range(6))
open(path, "w", encoding="utf-8").write(text.replace("              - field: version\n                label: Version\n", extra, 1))
PY
  check_fires "${root}" block-mappings
}

@test "a bookmark written as a bare mapping is a finding" {
  local root; root="$(scratch_tree)"
  python3 - "${root}/homepage/config/bookmarks.yaml" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
broken_shape = "        - abbr: HP\n          href: https://gethomepage.dev/"
open(path, "w", encoding="utf-8").write(text.replace(broken_shape, "        abbr: HP\n        href: https://gethomepage.dev/", 1))
PY
  check_fires "${root}" bookmark-shape
}

@test "a local icon outside the exempt /icons/ path is a finding" {
  local root; root="$(scratch_tree)"
  sed -i 's|icon: /icons/evo-t1.svg|icon: /images/evo-t1.svg|' "${root}/homepage/config/widgets.yaml"
  check_fires "${root}" icon-path
}

@test "a custom search provider without an open query url is a finding" {
  local root; root="$(scratch_tree)"
  sed -i 's|url: "{{HOMEPAGE_VAR_SEARCH_URL}}/search?q="|url: "{{HOMEPAGE_VAR_SEARCH_URL}}/search"|' "${root}/homepage/config/widgets.yaml"
  check_fires "${root}" search-url
}

# The search lane is one feature in three files: the card, the header search box, and the
# compose variable both read. Pin the seam, because a rename in any one of the three
# leaves the dashboard with a dead link or an unrendered token.
@test "the search lane card probes the instance over the compose network" {
  local services; services="$(cat "${CONFIG_DIR}/services.yaml")"
  assert_match "health probe" "siteMonitor: http://searxng:8181/healthz" "${services}"
  assert_match "config read" "url: http://searxng:8181/config" "${services}"
  assert_match "browser link rides the token" 'href: "{{HOMEPAGE_VAR_SEARCH_URL}}"' "${services}"
}

@test "the header search and the Search card share one compose variable" {
  local widgets compose
  widgets="$(cat "${CONFIG_DIR}/widgets.yaml")"
  compose="$(cat "${REPO_ROOT}/docker-compose.yml")"
  assert_match "box url" 'url: "\{\{HOMEPAGE_VAR_SEARCH_URL\}\}/search\?q="' "${widgets}"
  assert_match "compose declares it" 'HOMEPAGE_VAR_SEARCH_URL: \$\{STACK_SEARCH_URL' "${compose}"
}

@test "the header search box asks the box's own instance, not a public engine" {
  # Comment lines are dropped: the prose right above the widget documents how to hand the
  # box back to a public engine, and naming that engine there is not the box using one.
  local widgets; widgets="$(grep -v '^[[:space:]]*#' "${CONFIG_DIR}/widgets.yaml")"
  assert_match "custom provider" "provider: custom" "${widgets}"
  assert_not_match "no duckduckgo" 'provider: duckduckgo' "${widgets}"
  assert_not_match "no google" 'provider: google' "${widgets}"
}

@test "the published docs site keeps the bookmark shape the app reads" {
  local entry; entry="$(grep -A 2 'Docs site' "${CONFIG_DIR}/bookmarks.yaml")"
  assert_match "docs site url" "toxicoder.github.io/evo-t1-coder-stack/latest/" "${entry}"
  assert_match "abbr list form" "- abbr: DOC" "${entry}"
}

# observability_cards - one `title|href|siteMonitor` line per card of the Observability
# group. Read through YAML rather than with grep because the two URL spaces are only a
# rule when they stay attached to the same card, and because a card that drifted into
# another group would otherwise still answer for the group's coverage.
observability_cards() {
  python3 - "${CONFIG_DIR}/services.yaml" <<'PY'
import sys

import yaml

with open(sys.argv[1], encoding="utf-8") as handle:
    document = yaml.safe_load(handle) or []
for entry in document:
    for name, cards in (entry or {}).items():
        if name != "Observability":
            continue
        for card in cards or []:
            for title, fields in (card or {}).items():
                body = fields or {}
                print(f"{title}|{body.get('href', '')}|{body.get('siteMonitor', '')}")
PY
}

# The observability bundle is one flag (OBSERVABILITY_ENABLED) over five containers that
# compose starts under `profiles: ["observability"]`. The dashboard is the only liveness
# read this stack has for Loki, Tempo and Mimir - those images are distroless, so they
# carry no in-container healthcheck - which makes the exact probe path of each card worth
# pinning, not just the presence of a badge.
@test "each observability card probes its own service over the compose network" {
  local cards; cards="$(observability_cards)"
  assert_eq "one card per bundle service" "5" "$(printf '%s\n' "${cards}" | grep -c .)"
  assert_match "grafana badge" '^Grafana[|].*[|]http://grafana:3000/api/health$' "${cards}"
  assert_match "prometheus badge" '^Prometheus[|].*[|]http://prometheus:9090/-/healthy$' "${cards}"
  assert_match "loki badge" '^Loki[|].*[|]http://loki:3100/ready$' "${cards}"
  assert_match "tempo badge" '^Tempo[|].*[|]http://tempo:3200/ready$' "${cards}"
  assert_match "mimir badge" '^Mimir[|].*[|]http://mimir:8080/ready$' "${cards}"
}

@test "every observability href is a browser token and every probe is compose DNS" {
  local cards hrefs monitors
  cards="$(observability_cards)"
  hrefs="$(printf '%s\n' "${cards}" | cut -d'|' -f2)"
  monitors="$(printf '%s\n' "${cards}" | cut -d'|' -f3)"
  # The stores are unpublished and the browser cannot resolve a service name, so a card
  # with a literal href is either a dead link or the LAN baked into git.
  assert_not_match "no href carries a URL literal" "https?://" "${hrefs}"
  # The braces go in character classes: grep reads an unescaped `{` as the start of an
  # interval and `\{` as one too, so a bare token pattern is an "Unmatched \{" error.
  assert_eq "every href rides a HOMEPAGE_VAR token" "5" "$(printf '%s\n' "${hrefs}" | grep -c '^[{][{]HOMEPAGE_VAR_')"
  assert_match "grafana opens the hub" '^[{][{]HOMEPAGE_VAR_GRAFANA_URL[}][}]/d/evo-home/evo-t1-home$' "${hrefs}"
  # The three query stores ship no UI, so their cards ride Grafana Explore pinned to
  # each datasource.
  assert_eq "three cards open grafana explore" "3" "$(printf '%s\n' "${hrefs}" | grep -c '^[{][{]HOMEPAGE_VAR_GRAFANA_URL[}][}]/explore?left=')"
  for ds in prometheus loki tempo; do
    assert_match "the explore card names ${ds}" "%22datasource%22%3A%22${ds}%22" "${hrefs}"
  done
  assert_not_match "no probe bakes a loopback or LAN address" 'https?://(localhost|127\.|192\.168\.|10\.|172\.)' "${monitors}"
}

@test "the observability group is a layout row as wide as the cards it holds" {
  local block count
  count="$(observability_cards | grep -c .)"
  # Scoped to the group's own entry: `style: row` also appears under Coder and Models,
  # so matching the whole file would pass without the Observability key saying it.
  block="$(grep -A 4 '^  Observability:' "${CONFIG_DIR}/settings.yaml")"
  assert_match "the group has a layout entry" '^  Observability:$' "${block}"
  assert_match "it renders as one band" '^    style: row$' "${block}"
  assert_match "the row is as wide as the cards" "^    columns: ${count}$" "${block}"
  # Order is the reading order: the bundle band belongs with the stack's own services,
  # after Host, and ahead of the bookmark groups.
  assert_eq "it follows the Host group" "ok" \
    "$(awk -F: '/^  Host:/{host=$1} /^  Observability:/{obs=$1} END{print (obs>host && obs!="")?"ok":"Observability must follow Host in settings.yaml"}' "${CONFIG_DIR}/settings.yaml")"
  assert_eq "it follows the Host group in the payload" "ok" \
    "$(awk -F: '/^- Host:/{host=$1} /^- Observability:/{obs=$1} END{print (obs>host && obs!="")?"ok":"Observability must follow Host in services.yaml"}' "${CONFIG_DIR}/services.yaml")"
}

# The one href token and the one compose key are one seam in two files: rename either
# side and the card renders the literal token (contract: STACK_GRAFANA_URL is the key
# compose fills it from). The Prometheus, Loki and Tempo cards ride the same token, so a
# second observability key is dead weight the payload checker flags.
@test "the observability cards and compose share the HOMEPAGE_VAR key" {
  # Scoped to the line: the assertion messages carry the matched text, and the
  # whole compose file would bury them.
  local compose; compose="$(grep -E '^[[:space:]]+HOMEPAGE_VAR_GRAFANA_URL:' "${REPO_ROOT}/docker-compose.yml" || true)"
  assert_match "compose declares the grafana link" 'HOMEPAGE_VAR_GRAFANA_URL: \$\{STACK_GRAFANA_URL' "${compose}"
  assert_not_match "no second observability token rides compose" 'HOMEPAGE_VAR_PROMETHEUS_URL' "$(cat "${REPO_ROOT}/docker-compose.yml")"
}

# The secrets card is the same seam in two files: the token compose fills from
# STACK_INFISICAL_URL and the badge that has to stay on compose DNS. Pinned because the
# checker cannot catch the failure this card is closest to: a siteMonitor copied from the
# href passes monitor-network (it rejects address literals, not a public name) and leaves
# the dashboard probing its own published port instead of the container.
@test "the Infisical card links by token and probes the container over the compose network" {
  local services compose
  services="$(cat "${CONFIG_DIR}/services.yaml")"
  # Scoped to the one line, for the reason the pair above gives.
  compose="$(grep -E '^[[:space:]]+HOMEPAGE_VAR_INFISICAL_URL:' "${REPO_ROOT}/docker-compose.yml" || true)"
  assert_match "browser link rides the token" 'href: "{{HOMEPAGE_VAR_INFISICAL_URL}}"' "${services}"
  assert_match "badge is the container root" "siteMonitor: http://infisical:8080/" "${services}"
  assert_match "compose declares the link" 'HOMEPAGE_VAR_INFISICAL_URL: \$\{STACK_INFISICAL_URL' "${compose}"
}

# The hermes card is the same seam: the token compose fills from the public URL with a
# LAN fallback, and the badge that has to stay on the container's own Webapp status
# endpoint over compose DNS. /api/status answers unauthenticated, which is why the card
# uses it as its badge (services.yaml says so beside the card).
@test "the hermes card links by token and probes the Webapp over the compose network" {
  local services compose
  services="$(cat "${CONFIG_DIR}/services.yaml")"
  compose="$(grep -E '^[[:space:]]+HOMEPAGE_VAR_HERMES_URL:' "${REPO_ROOT}/docker-compose.yml" || true)"
  assert_match "browser link rides the token" 'href: "{{HOMEPAGE_VAR_HERMES_URL}}"' "${services}"
  assert_match "badge is the Webapp status endpoint" "siteMonitor: http://hermes:9120/api/status" "${services}"
  assert_match "compose declares the link" 'HOMEPAGE_VAR_HERMES_URL: \$\{STACK_HERMES_URL:-.*\$\{HERMES_WEBAPP_PORT:-9120\}\}' "${compose}"
}

# notes_diagram_cards - one `group|title|href|siteMonitor` line per card of the Notes
# and Diagrams groups, read through YAML for the reason the observability helper above
# gives: a card that drifted into another group must not answer for this lane's coverage.
notes_diagram_cards() {
  python3 - "${CONFIG_DIR}/services.yaml" <<'PY'
import sys

import yaml

wanted = {"Notes", "Diagrams"}

with open(sys.argv[1], encoding="utf-8") as handle:
    document = yaml.safe_load(handle) or []
for entry in document:
    for name, cards in (entry or {}).items():
        if name not in wanted:
            continue
        for card in cards or []:
            for title, fields in (card or {}).items():
                body = fields or {}
                print(f"{name}|{title}|{body.get('href', '')}|{body.get('siteMonitor', '')}")
PY
}

# The two always-on notes groups are the same seam in three files as every lane above:
# the token compose fills from STACK_<SVC>_URL, the card that links with it, and the
# badge that stays on compose DNS. drawio carries no health route of its own - the
# image's HEALTHCHECK requests "/" on its listening port - so its badge is the
# container root, the shape the Infisical card gives.
@test "each notes and diagram card probes its own service over the compose network" {
  local cards; cards="$(notes_diagram_cards)"
  assert_eq "two notes cards" "2" "$(printf '%s\n' "${cards}" | grep -c '^Notes[|]')"
  assert_eq "one diagram card" "1" "$(printf '%s\n' "${cards}" | grep -c '^Diagrams[|]')"
  assert_match "notediscovery badge" '^Notes[|]NoteDiscovery[|].*[|]http://notediscovery:8000/health$' "${cards}"
  assert_match "anchor badge" '^Notes[|]Anchor[|].*[|]http://anchor:3000/api/health$' "${cards}"
  assert_match "drawio badge is the container root" '^Diagrams[|]drawio[|].*[|]http://drawio:8080/$' "${cards}"
}

@test "every notes and diagram href is a browser token and compose declares the three link keys" {
  local cards hrefs monitors compose
  cards="$(notes_diagram_cards)"
  hrefs="$(printf '%s\n' "${cards}" | cut -d'|' -f3)"
  monitors="$(printf '%s\n' "${cards}" | cut -d'|' -f4)"
  assert_eq "every href rides a HOMEPAGE_VAR token" "3" "$(printf '%s\n' "${hrefs}" | grep -c '^[{][{]HOMEPAGE_VAR_')"
  assert_not_match "no probe bakes a loopback or LAN address" 'https?://(localhost|127\.|192\.168\.|10\.|172\.)' "${monitors}"
  # Scoped to the three link lines, for the reason the grafana token test above gives.
  compose="$(grep -E '^[[:space:]]+HOMEPAGE_VAR_(NOTEDISCOVERY|ANCHOR|DRAWIO)_URL:' "${REPO_ROOT}/docker-compose.yml" || true)"
  assert_eq "compose declares all three tokens" "3" "$(printf '%s\n' "${compose}" | grep -c .)"
  assert_match "notediscovery link reads its stack key" 'HOMEPAGE_VAR_NOTEDISCOVERY_URL: \$\{STACK_NOTEDISCOVERY_URL' "${compose}"
  assert_match "anchor link reads its stack key" 'HOMEPAGE_VAR_ANCHOR_URL: \$\{STACK_ANCHOR_URL' "${compose}"
  assert_match "drawio link reads its stack key" 'HOMEPAGE_VAR_DRAWIO_URL: \$\{STACK_DRAWIO_URL' "${compose}"
}

@test "the notes and diagram groups are rows between Host and Observability" {
  local block
  block="$(grep -A 4 '^  Notes:' "${CONFIG_DIR}/settings.yaml")"
  assert_match "the Notes group has a layout entry" '^  Notes:$' "${block}"
  assert_match "it renders as one band" '^    style: row$' "${block}"
  assert_match "its row is as wide as its two cards" '^    columns: 2$' "${block}"
  block="$(grep -A 4 '^  Diagrams:' "${CONFIG_DIR}/settings.yaml")"
  assert_match "the Diagrams group has a layout entry" '^  Diagrams:$' "${block}"
  assert_match "it renders as one band" '^    style: row$' "${block}"
  assert_match "its row is as wide as its one card" '^    columns: 1$' "${block}"
  # Placement is the reading order: the two groups sit between Host and Observability
  # in both files, the way the observability band's own placement test pins it.
  assert_eq "Notes and Diagrams sit between Host and Observability in settings.yaml" "ok" \
    "$(awk '/^  Host:/{host=NR} /^  Notes:/{notes=NR} /^  Diagrams:/{diagrams=NR} /^  Observability:/{obs=NR} END{print (host<notes && notes<diagrams && diagrams<obs)?"ok":"Notes and Diagrams must sit between Host and Observability in settings.yaml"}' "${CONFIG_DIR}/settings.yaml")"
  assert_eq "the groups sit between Host and Observability in the payload" "ok" \
    "$(awk '/^- Host:/{host=NR} /^- Notes:/{notes=NR} /^- Diagrams:/{diagrams=NR} /^- Observability:/{obs=NR} END{print (host<notes && notes<diagrams && diagrams<obs)?"ok":"Notes and Diagrams must sit between Host and Observability in services.yaml"}' "${CONFIG_DIR}/services.yaml")"
}

# inference_cards - one `group|title|href|siteMonitor` line per inference card, read
# through YAML for the reason the observability helper above gives: a card that drifted
# into another group must not answer for this lane's coverage.
inference_cards() {
  python3 - "${CONFIG_DIR}/services.yaml" <<'PY'
import sys

import yaml

wanted = {"Turbo", "Bench llama.cpp"}

with open(sys.argv[1], encoding="utf-8") as handle:
    document = yaml.safe_load(handle) or []
for entry in document:
    for name, cards in (entry or {}).items():
        for card in cards or []:
            for title, fields in (card or {}).items():
                if title in wanted:
                    body = fields or {}
                    print(f"{name}|{title}|{body.get('href', '')}|{body.get('siteMonitor', '')}")
PY
}

# The two new inference tiers are one seam across two files: the five HOMEPAGE_VAR_* keys
# compose fills and the two cards that read them. Pinned the way the search,
# observability and secrets lanes are, because a rename on either side leaves a card
# rendering the literal token, and because the served-model row is the line an operator
# reads after swapping a GGUF by hand on a bench box.
@test "the inference cards sit in the Models row on the five compose tokens" {
  local cards hrefs monitors services compose
  cards="$(inference_cards)"
  assert_eq "one card per new tier" "2" "$(printf '%s\n' "${cards}" | grep -c .)"
  assert_eq "both cards join the Models band" "2" "$(printf '%s\n' "${cards}" | grep -c '^Models[|]')"
  hrefs="$(printf '%s\n' "${cards}" | cut -d'|' -f3)"
  monitors="$(printf '%s\n' "${cards}" | cut -d'|' -f4)"
  assert_eq "every href rides a HOMEPAGE_VAR token" "2" "$(printf '%s\n' "${hrefs}" | grep -c '^[{][{]HOMEPAGE_VAR_')"
  assert_eq "every badge rides a HOMEPAGE_VAR token" "2" "$(printf '%s\n' "${monitors}" | grep -c '^[{][{]HOMEPAGE_VAR_')"
  # The boxes are off-stack, so compose DNS cannot name them and both URL spaces ride the
  # LAN address the token carries - which is what makes a baked literal the bug to catch.
  assert_not_match "no inference card bakes an address" 'https?://(localhost|127\.|192\.168\.|10\.|172\.)' "${cards}"
  services="$(cat "${CONFIG_DIR}/services.yaml")"
  # Each model row hangs off the token the card links with, so the pair moves together.
  assert_match "turbo model row reads /v1/models" 'url: "{{HOMEPAGE_VAR_TURBO_URL}}/v1/models"' "${services}"
  assert_match "bench model row reads /v1/models" 'url: "{{HOMEPAGE_VAR_EVOX2_URL}}/v1/models"' "${services}"
  assert_match "bench box 1 liveness row" 'url: "{{HOMEPAGE_VAR_EVOX2_1_HEALTH}}"' "${services}"
  assert_match "bench box 2 liveness row" 'url: "{{HOMEPAGE_VAR_EVOX2_2_HEALTH}}"' "${services}"
  compose="$(grep -E '^[[:space:]]+HOMEPAGE_VAR_(TURBO|EVOX2)[A-Z0-9_]*:' "${REPO_ROOT}/docker-compose.yml" || true)"
  assert_eq "compose declares all five tokens" "5" "$(printf '%s\n' "${compose}" | grep -c .)"
}

# inference_token_contracts - one space-separated `token key composed-default` row per
# inference token. Each of the five has to read an operator key of its own, not merely be
# composed: both tiers are off-stack and plain http by default, so a box someone serves
# over https behind a proxy keeps a card whose link and served-model row name an address
# nobody can reach. The three _HEALTH keys always had an override; the two card-link keys
# had none, which left the router retargetable and the card not. The default is pinned
# beside the key because an override that quietly moved the default is a second bug the
# dashboard cannot show, and because a _URL default that grew a path would make the card
# ask for /v1/models/v1/models.
inference_token_contracts() {
  printf '%s\n' \
    'HOMEPAGE_VAR_TURBO_URL TURBO_URL http://${TURBO_HOST:-}:${TURBO_PORT:-8000}' \
    'HOMEPAGE_VAR_TURBO_HEALTH TURBO_HEALTH_URL http://${TURBO_HOST:-}:${TURBO_PORT:-8000}/health' \
    'HOMEPAGE_VAR_EVOX2_URL EVOX2_URL http://${EVOX2_1_HOST:-}:${EVOX2_PORT:-8080}' \
    'HOMEPAGE_VAR_EVOX2_1_HEALTH EVOX2_1_HEALTH_URL http://${EVOX2_1_HOST:-}:${EVOX2_PORT:-8080}/health' \
    'HOMEPAGE_VAR_EVOX2_2_HEALTH EVOX2_2_HEALTH_URL http://${EVOX2_2_HOST:-}:${EVOX2_PORT:-8080}/health'
}

# tokens_have_overrides <compose-file> - refuse (return 1, naming the token) unless every
# inference token reads its named key over exactly the default above.
tokens_have_overrides() {
  local file="$1" line token key default want
  while read -r token key default; do
    [ -n "${token}" ] || continue
    line="$(grep -E "^[[:space:]]+${token}:" "${file}" || true)"
    line="${line#"${line%%[![:space:]]*}"}"
    [ -n "${line}" ] || {
      echo "${token} is not declared in ${file}" >&2
      return 1
    }
    want="${token}: "'${'"${key}:-${default}}"
    [ "${line}" = "${want}" ] || {
      echo "${token} does not read ${key} over its composed default" >&2
      echo "  want: ${want}" >&2
      echo "  have: ${line}" >&2
      return 1
    }
  done < <(inference_token_contracts)
}

@test "every inference token has an operator override of its own" {
  tokens_have_overrides "${REPO_ROOT}/docker-compose.yml"
}

@test "a card-link token composed with no override key is refused" {
  local root compose
  root="$(scratch_tree)"
  compose="${root}/docker-compose.yml"
  # The exact shape this check exists to catch: the box root written straight into the
  # token, so the card follows TURBO_HOST and nothing else can move it.
  sed -i -E 's|^([[:space:]]+HOMEPAGE_VAR_TURBO_URL:).*|\1 http://${TURBO_HOST:-}:${TURBO_PORT:-8000}|' \
    "${compose}"
  run tokens_have_overrides "${compose}"
  assert_eq "the check refuses it" "1" "${status}"
  assert_match "names the token it refused" "HOMEPAGE_VAR_TURBO_URL" "${output}"
}
