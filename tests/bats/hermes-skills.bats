#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## hermes-skills.bats - pin what the Hermes skills *tell the assistant to do*.
#
# hermes-config.bats guards the seed (file exists, frontmatter name matches). It
# cannot see a claim, so a skill that tells the host assistant to run
# `--flag=<nobody-parses-it>`, dial a port compose never published, or name a
# service that does not exist still passes that gate - and the assistant obeys
# the doc, not the tree. This suite reads the skill text as the source of the
# claim and the payload as the truth: compose service names, each stack CLI's own
# argument parser, published ports and container listeners, the read-only mounts,
# and litellm/config.yaml's model_name values and router_settings.
#
# Hermetic: reads files under REPO_ROOT only - no network, no docker, no live
# container. YAML parsing is optional the way the other suites treat PyYAML: skip.
#
# Usage: bazelisk test //tests:bats_hermes_skills_test   (from any cwd)
# Safety: reads hermes/skills/, docker-compose.yml, litellm/config.yaml,
#         searxng/settings.yml and scripts/*.sh; writes nothing.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
SKILLS=""
COMPOSE=""
LITELLM_CFG=""
SEARXNG_CFG=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  SKILLS="${REPO_ROOT}/hermes/skills"
  COMPOSE="${REPO_ROOT}/docker-compose.yml"
  LITELLM_CFG="${REPO_ROOT}/litellm/config.yaml"
  SEARXNG_CFG="${REPO_ROOT}/searxng/settings.yml"
  [[ -d "${SKILLS}" ]] || skip "hermes/skills is not reachable from ${REPO_ROOT}"
  [[ -f "${COMPOSE}" ]] || skip "docker-compose.yml is not reachable from ${REPO_ROOT}"
}

# --- payload readers -------------------------------------------------------

# hs_compose_services - print the top-level service names of docker-compose.yml.
hs_compose_services() {
  awk '
    /^services:/ { f = 1; next }
    f && /^[^[:space:]#]/ { exit }
    f && /^  [A-Za-z0-9_-]+:/ { name = $1; sub(/:$/, "", name); print name }
  ' "${COMPOSE}"
}

# hs_service_block <service> - print the lines of one top-level service block.
hs_service_block() {
  awk -v svc="$1" '
    /^services:/ { f = 1; next }
    f && /^[^[:space:]#]/ { exit }
    f && /^  [A-Za-z0-9_-]+:/ {
      name = $1; sub(/:$/, "", name)
      if (name == svc) { inblk = 1; next }
      if (inblk) { exit }
      next
    }
    inblk { print }
  ' "${COMPOSE}"
}

# hs_port_pairs <service> - print "host target" per published port mapping,
# resolving a `${VAR:-default}` host side down to its default. The split is on
# the LAST colon because the host side of `${CODER_HTTP_PORT:-3001}:3443`
# carries a colon of its own.
hs_port_pairs() {
  hs_service_block "$1" | awk '
    /^[[:space:]]*ports:/ { p = 1; next }
    p && /^[^[:space:]#-]/ { p = 0 }
    p && /^[[:space:]]*#/ { next }
    p && /^[[:space:]]*-[[:space:]]/ {
      line = $2; gsub(/"/, "", line)
      cut = 0
      for (i = length(line); i > 0; i--) { if (substr(line, i, 1) == ":") { cut = i; break } }
      if (cut == 0) next
      host = substr(line, 1, cut - 1); target = substr(line, cut + 1)
      sub(/^[$][{][A-Za-z_0-9]+:-/, "", host)
      sub(/[}]$/, "", host)
      print host, target
    }
  '
}

# hs_parser_flags <script> - print the long flags that script's own argument
# parser matches, taken from its case labels only (never its usage prose, which
# is documentation and can drift from the code).
hs_parser_flags() {
  grep -E '^[[:space:]]*(-[a-z][[:space:]]*\|[[:space:]]*)?--[a-z][a-z0-9-]*[[:space:]]*(=[^)]*)?\)' "$1" \
    | grep -oE -- '--[a-z][a-z0-9-]*' | sort -u
}

# hs_skill_cli_flags - print "<stem> --flag" for every long flag a skill passes
# after `//scripts:<stem> --`, which is the argv the assistant copies verbatim.
hs_skill_cli_flags() {
  grep -rhoE '//scripts:[a-z0-9-]+ +-- [^`]*' "${SKILLS}"/*/SKILL.md \
    | awk '{
        stem = $1; sub(/^\/\/scripts:/, "", stem)
        seen = 0
        for (i = 2; i <= NF; i++) {
          tok = $i
          if (tok == "--") { seen = 1; continue }
          if (!seen || tok ~ /^#/) break
          if (tok ~ /^--[a-z][a-z0-9-]*$/) { sub(/=.*/, "", tok); print stem, tok }
        }
      }'
}

# hs_skill_cli_subcommands - print "<stem> <word>" for the first word a skill
# puts after `//scripts:<stem> --`, when that word is a subcommand and not a flag
# or a `<placeholder>`.
hs_skill_cli_subcommands() {
  grep -rhoE '//scripts:[a-z0-9-]+ +-- [^`]*' "${SKILLS}"/*/SKILL.md \
    | awk '{
        stem = $1; sub(/^\/\/scripts:/, "", stem)
        seen = 0
        for (i = 2; i <= NF; i++) {
          tok = $i
          if (tok == "--") { seen = 1; continue }
          if (!seen || tok ~ /^[-<#]/) break
          print stem, tok
          break
        }
      }'
}

# hs_script_has_subcommand <script> <sub> - the dispatch really answers to <sub>:
# either a case label, or a compared variable (hermes-shell branches on MODE, and
# update-configs on mode, instead of a case label per mode).
hs_script_has_subcommand() {
  local pattern
  # shellcheck disable=SC2016  # ${VAR} is the literal text to match in the dispatch
  pattern='[${][A-Za-z_]+[}]?"?[[:space:]]*==?[[:space:]]*"'"${2}"'"'
  grep -Eq -- "^[[:space:]]*${2}\)" "$1" || grep -Eq -- "${pattern}" "$1"
}

# hs_skill_alias_row <alias> - print the model-routing table row whose first cell is
# exactly <alias>, or nothing when the table carries no such row. The backtick filter
# is what drops the header and the |---| separator row.
hs_skill_alias_row() {
  awk -v alias="${1}" '
    /^\|[[:space:]]*`/ {
      cell = $0
      sub(/^\|[[:space:]]*`/, "", cell)
      sub(/`.*$/, "", cell)
      if (cell == alias) { print }
    }
  ' "${SKILLS}/model-routing/SKILL.md"
}

# hs_door_verb_tiers <skill-dir> <cli> - the `verb=T<n>` pairs a skill's own
# examples carry for one door CLI. The tier comes from the trailing comment on the
# same line, which is what the assistant reads as the permission for that verb.
hs_door_verb_tiers() {
  awk -v cli="${2}" '
    index($0, "scripts/" cli ".sh\"") {
      verb = ""; tier = ""
      if (match($0, /scripts\/[a-z-]+\.sh" [a-z][a-z0-9-]*/)) {
        verb = substr($0, RSTART, RLENGTH); sub(/^scripts\/[a-z-]+\.sh" /, "", verb)
      }
      if (match($0, /#[[:space:]]*T[012]/)) { tier = substr($0, RSTART, RLENGTH); sub(/#[[:space:]]*/, "", tier) }
      if (verb != "" && tier != "") print verb "=" tier
    }
  ' "${SKILLS}/${1}/SKILL.md" | sort -u
}

# hs_door_stem_tiers <skill-dir> - the "<stem> <T<n>>" pairs the skill's tier
# bullets carry, one per line. The stems are the backticked allowlist names in
# each "- T1" / "- T2" bullet; a bullet wrapped over several lines is joined
# first. This is the skill's own per-stem tier claim, which hs_door_verb_tiers
# cannot see because it reads only the door-display lines.
hs_door_stem_tiers() {
  awk '
    function flush(   n, i, s) {
      if (tier == "") return
      n = split(buf, parts, "`")
      for (i = 2; i <= n; i += 2) {
        s = parts[i]
        gsub(/[^a-z-]/, "", s)
        if (s != "") print s, tier
      }
      tier = ""; buf = ""
    }
    /^- T1 / { flush(); tier = "T1"; buf = $0; next }
    /^- T2 / { flush(); tier = "T2"; buf = $0; next }
    tier != "" && /^-/ { flush(); next }
    tier != "" && /^[[:space:]]*$/ { flush(); next }
    tier != "" { buf = buf " " $0 }
    END { flush() }
  ' "${SKILLS}/${1}/SKILL.md" | sort
}

# --- 1. service names ------------------------------------------------------

@test "hermes skills: the compose service list evo-stack-ops names is the compose file's own set" {
  # The assistant enumerates and restarts by these names; a service the skill
  # invented sends `docker compose restart` nowhere, and a service the file
  # gained but the skill never learned stays invisible to the operator.
  local skill claimed actual missing extra
  skill="${SKILLS}/evo-stack-ops/SKILL.md"
  assert_file_exists "evo-stack-ops skill" "${skill}"
  # shellcheck disable=SC2016  # the backticks are the skill's own markup, not command substitution
  claimed="$(sed -n '/^Services:/,/\.$/p' "${skill}" | grep -oE '`[a-z0-9_-]+`' | tr -d '`' | sort -u)"
  actual="$(hs_compose_services | sort -u)"
  [[ -n ${claimed} ]] || { printf 'FAIL: no "Services:" list found in %s\n' "${skill}" >&2; return 1; }
  missing="$(comm -23 <(printf '%s\n' "${claimed}") <(printf '%s\n' "${actual}"))"
  extra="$(comm -13 <(printf '%s\n' "${claimed}") <(printf '%s\n' "${actual}"))"
  if [[ -n ${missing} || -n ${extra} ]]; then
    printf 'FAIL: service set drift vs %s\n  named by the skill but absent from compose: %s\n  in compose but not named: %s\n' \
      "${COMPOSE}" "${missing//$'\n'/ }" "${extra//$'\n'/ }" >&2
    return 1
  fi
}

# --- 2. CLI flags and subcommands -----------------------------------------

@test "hermes skills: every long flag shown after //scripts:<cli> -- is parsed by that script" {
  # These are the lines the assistant copies verbatim. A flag the parser does not
  # know is a `die "unknown option"` in front of the operator, or worse a silently
  # ignored switch on a command that then mutates something.
  local stem flag script known offenders=""
  while read -r stem flag; do
    [[ -n ${stem} && ${flag} == --* ]] || continue
    script="${REPO_ROOT}/scripts/${stem}.sh"
    if [[ ! -f ${script} ]]; then
      printf 'FAIL: skill invokes //scripts:%s but %s does not exist\n' "${stem}" "${script}" >&2
      return 1
    fi
    known="$(hs_parser_flags "${script}")"
    if ! grep -qxF -- "${flag}" <<<"${known}"; then
      offenders+="  //scripts:${stem} -- ... ${flag}"$'\n'
    fi
  done < <(hs_skill_cli_flags | sort -u)
  [[ -z ${offenders} ]] || { printf 'FAIL: flags no parser accepts:\n%s' "${offenders}" >&2; return 1; }
}

@test "hermes skills: the shared option set both stack CLIs claim is real, with the project names" {
  # evo-stack-ops promises `-p/--project-name`, `-f/--file`, `-e/--env-file` on
  # both, and says which compose project each drives. The wrong default project
  # is how a `down` meant for the dev sandbox lands on the stable stack.
  local stem script flag want
  for stem in prod-stack dev-stack; do
    script="${REPO_ROOT}/scripts/${stem}.sh"
    assert_file_exists "${stem} script" "${script}"
    for flag in --project-name --file --env-file; do
      if ! grep -qxF -- "${flag}" <<<"$(hs_parser_flags "${script}")"; then
        printf 'FAIL: %s parser has no %s, which evo-stack-ops claims both CLIs take\n' \
          "${script}" "${flag}" >&2
        return 1
      fi
    done
  done
  # shellcheck disable=SC2016  # literal backticks from the skill's prose
  assert_contains_file "both CLIs claimed" "${SKILLS}/evo-stack-ops/SKILL.md" \
    'Both take `-p/--project-name`'
  want="evo-t1-prod"
  assert_contains_file "prod-stack default project" "${REPO_ROOT}/scripts/prod-stack.sh" \
    "^PROJECT=\"${want}\"$"
  want="evo-t1-dev"
  assert_contains_file "dev-stack default project" "${REPO_ROOT}/scripts/dev-stack.sh" \
    "^PROJECT=\"${want}\"$"
}

@test "hermes skills: every subcommand they tell the assistant to run is dispatched by that CLI" {
  # `hermes-shell -- check` is the readiness report the skills lean on for every
  # triage; `update-configs -- workspace` is the re-materialize step. A word the
  # dispatcher does not know is a usage error at the moment of need.
  local stem word script offenders=""
  while read -r stem word; do
    [[ -n ${stem} && -n ${word} && ${word} != --* ]] || continue
    script="${REPO_ROOT}/scripts/${stem}.sh"
    [[ -f ${script} ]] || { printf 'FAIL: //scripts:%s has no %s\n' "${stem}" "${script}" >&2; return 1; }
    hs_script_has_subcommand "${script}" "${word}" || offenders+="  //scripts:${stem} -- ${word}"$'\n'
  done < <(hs_skill_cli_subcommands | sort -u)
  [[ -z ${offenders} ]] || { printf 'FAIL: subcommands no dispatcher answers:\n%s' "${offenders}" >&2; return 1; }
}

# --- 3. ports --------------------------------------------------------------

@test "hermes skills: the host ports they dial are published by compose on those services" {
  # model-routing sends the assistant to LiteLLM, host-diagnostics to search-check
  # and the router, and a port compose never published answers nothing while the
  # skill insists the service is up.
  local pair service host target
  for pair in "litellm 4000 4000" "searxng 8181 8181" "router 8080 8080"; do
    read -r service host target <<<"${pair}"
    if ! grep -qxF -- "${host} ${target}" <<<"$(hs_port_pairs "${service}")"; then
      printf 'FAIL: compose publishes no %s:%s -> %s for service %s; it publishes [%s]\n' \
        "${service}" "${host}" "${target}" "${service}" \
        "$(hs_port_pairs "${service}" | tr '\n' ' ')" >&2
      return 1
    fi
  done
  # The probe the skill shows needs the format SearXNG refuses without the key.
  assert_contains_file "the skill dials format=json" "${SKILLS}/model-routing/SKILL.md" \
    'http://searxng:8181/search\?.*format=json'
  assert_contains_file "settings.yml enables the json format" "${SEARXNG_CFG}" \
    '^[[:space:]]*-[[:space:]]*json[[:space:]]*$'
}

@test "hermes skills: Coder's two listeners are the ports the coder-workspace skill says" {
  # The skill routes the assistant to `http://coder:3000` over compose DNS and
  # calls the host's :3001 the TLS door. If the plain listener moved or 3001
  # stopped fronting TLS, every workspace-inspection command in that skill 404s.
  local block
  block="$(hs_service_block coder)"
  printf '%s' "${block}" | grep -Eq 'CODER_HTTP_ADDRESS: "0\.0\.0\.0:3000"' \
    || { printf 'FAIL: coder has no plain listener on container port 3000, which coder-workspace dials\n' >&2; return 1; }
  printf '%s' "${block}" | grep -Eq 'CODER_TLS_ADDRESS: "0\.0\.0\.0:3443"' \
    || { printf 'FAIL: coder TLS listener is not 3443, so the :3001 mapping fronting it is wrong\n' >&2; return 1; }
  grep -qxF -- "3001 3443" <<<"$(hs_port_pairs coder)" \
    || { printf 'FAIL: compose publishes no host 3001 -> 3443 for coder (the TLS door the skill names)\n' >&2; return 1; }
}

@test "hermes skills: Ollama stays unpublished on the Arc, as model-routing claims" {
  # The skill tells the assistant NOT to dial :11434 because the port is closed
  # to the host on purpose. If compose ever publishes it, that advice is a lie and
  # the Arc's model port is exposed on the LAN.
  local block
  assert_contains_file "the skill names 11434" "${SKILLS}/model-routing/SKILL.md" ':11434'
  block="$(hs_service_block ollama)"
  [[ -n ${block} ]] || { printf 'FAIL: no ollama service in %s\n' "${COMPOSE}" >&2; return 1; }
  if printf '%s\n' "${block}" | grep -Eq '^[[:space:]]*ports:'; then
    printf 'FAIL: ollama publishes ports, but model-routing says :11434 is unpublished on the Arc on purpose\n' >&2
    return 1
  fi
  printf '%s' "${block}" | grep -Eq 'OLLAMA_HOST: [^ ]*:11434' \
    || { printf 'FAIL: ollama does not bind 11434, so the compose-network URL the skill assumes is stale\n' >&2; return 1; }
}

# --- 4. paths and env ------------------------------------------------------

@test "hermes skills: the host paths and container paths they name are the mounts compose makes" {
  # The skills send the assistant to ${STACK_HOST_PATH:-/opt/stack}, the deploy
  # workspace, the read-only skills mount, and /opt/data. A path that is not a
  # mount is a directory the assistant writes into oblivion - or a checkout it
  # edits believing it is editing the running payload.
  local hermes
  assert_contains_file "checkout path in the skill" "${SKILLS}/evo-stack-ops/SKILL.md" \
    'STACK_HOST_PATH:-/opt/stack'
  assert_contains_file "deploy path in the skill" "${SKILLS}/deploy-from-github/SKILL.md" \
    'STACK_DEPLOY_PATH:-/opt/stack-deploy'
  assert_contains_file "checkout env default" "${COMPOSE}" \
    'STACK_HOST_PATH: \$\{STACK_HOST_PATH:-/opt/stack\}'
  assert_contains_file "deploy workspace mount" "${COMPOSE}" \
    '\$\{STACK_DEPLOY_PATH:-/opt/stack-deploy\}:\$\{STACK_DEPLOY_PATH:-/opt/stack-deploy\}'
  assert_contains_file "skills mounted read-only" "${COMPOSE}" \
    '\./hermes/skills:/opt/stack-skills:ro'
  hermes="$(hs_service_block hermes)"
  printf '%s' "${hermes}" | grep -Eq '^[[:space:]]*-[[:space:]]*hermes-data:/opt/data([[:space:]]|$)' \
    || { printf 'FAIL: hermes has no hermes-data volume at /opt/data, which the skills call the data door\n' >&2; return 1; }
}

@test "hermes skills: the payloads they forbid editing in place are bind-mounted read-only" {
  # Both skills say litellm/config.yaml and searxng/settings.yml are bind-mounted
  # from the checkout, so the fix is a commit plus a recreate. If a mount stops
  # being :ro, the assistant's in-container edit would win and silently diverge
  # from git.
  local pair service source
  for pair in "litellm ./litellm/config.yaml" "searxng ./searxng/settings.yml"; do
    read -r service source <<<"${pair}"
    assert_contains_file "${source} bind-mounted read-only into ${service}" \
      "${COMPOSE}" "^[[:space:]]*-[[:space:]]*${source}:[^:]+:ro[[:space:]]*$"
  done
  assert_contains_file "the skill forbids the hand edit" "${SKILLS}/model-routing/SKILL.md" \
    'bind-mounted from the checkout'
}

# --- 5. model aliases ------------------------------------------------------

@test "hermes skills: every alias in the model-routing table is a LiteLLM model_name" {
  # The table is the whole routing answer the assistant gives. `hermes config set
  # model.default agent-xhigh` against an alias LiteLLM never registered is a
  # gateway that answers nothing until someone re-reads this file.
  local names offenders="" want_alias table
  names="$(grep -E '^[[:space:]]*-[[:space:]]*model_name:' "${LITELLM_CFG}" \
    | sed -E 's/^[[:space:]]*-[[:space:]]*model_name:[[:space:]]*//' | sort -u)"
  [[ -n ${names} ]] || { printf 'FAIL: no model_name entries in %s\n' "${LITELLM_CFG}" >&2; return 1; }
  # shellcheck disable=SC2016  # the backticks delimit the alias cell of each table row
  table="$(grep -E '^\|[[:space:]]*`' "${SKILLS}/model-routing/SKILL.md" \
    | sed -E 's/^\|[[:space:]]*`([^`]+)`.*/\1/' | sort -u)"
  while read -r want_alias; do
    [[ -n ${want_alias} ]] || continue
    grep -qxF -- "${want_alias}" <<<"${names}" || offenders+="  ${want_alias}"$'\n'
  done <<<"${table}"
  [[ -z ${offenders} ]] \
    || { printf 'FAIL: model-routing advertises aliases LiteLLM does not serve:\n%s  served: %s\n' \
      "${offenders}" "$(tr '\n' ' ' <<<"${names}")" >&2; return 1; }
}

@test "hermes skills: the model-routing verbs are the ones the image honours" {
  # Both claims here were wrong once. `model.model` is dropped at load the moment the
  # block carries `default:` (hermes_cli/config.py:1797-1802), which is what a
  # persisted /model writes, so a skill that recommends it sends the assistant to a
  # verb that prints success and changes nothing. And `--provider <row>` does take its
  # row's `default_model` (hermes_cli/cli_init_mixin.py:263), so the old blanket "the
  # provider never picks the model" was wrong too, as was "no session can pick" a name
  # Hermes in fact soft-accepts. Measured on v0.22.5.
  local flat
  flat="$(tr '\n' ' ' <"${SKILLS}/model-routing/SKILL.md" | tr -s '[:space:]' ' ')"
  [[ ${flat} == *'hermes config set model.default'* ]] \
    || { printf 'FAIL: the skill names no durable model verb that survives a /model write\n' >&2; return 1; }
  [[ ${flat} == *'default_model'* ]] \
    || { printf 'FAIL: the skill never says --provider carries its row default_model\n' >&2; return 1; }
  local stale
  stale="$(grep -nE 'does not pick the model|no session can pick|a session cannot pick' \
    "${SKILLS}/model-routing/SKILL.md" || true)"
  [[ -z ${stale} ]] \
    || { printf 'FAIL: the skill states a model-selection claim the image disproves: %s\n' \
      "${stale}" >&2; return 1; }
}

@test "hermes skills: the agent-swarm row is a real row and the config routes it that way" {
  # The swarm row is the routing answer for a fan-out, and everything that makes it
  # worth a fifth group lives in router_settings rather than in the deployment. So
  # the row is checked as the claim (same boxes, real tool calls, no session pin,
  # two-step degradation) and model_group_affinity_config + fallbacks as the truth:
  # a row that promises an unpinned lane the config still pins is how a fan-out ends
  # up 15 conversations deep on one box.
  local row flat
  row="$(grep -E '^\|[[:space:]]*`agent-swarm`[[:space:]]*\|' "${SKILLS}/model-routing/SKILL.md")"
  [[ -n ${row} ]] \
    || { printf 'FAIL: model-routing table has no `agent-swarm` row, so the assistant never routes a fan-out\n' >&2; return 1; }
  # Same four columns as every other row (five pipes), and the same real tool calls.
  [[ "$(tr -cd '|' <<<"${row}" | wc -c)" -eq 5 ]] \
    || { printf 'FAIL: the agent-swarm row is not a four-column row: %s\n' "${row}" >&2; return 1; }
  [[ ${row} == *'real `tool_calls`'* ]] \
    || { printf 'FAIL: the agent-swarm row does not promise real tool_calls: %s\n' "${row}" >&2; return 1; }
  [[ ${row} == *'no session pin'* ]] \
    || { printf 'FAIL: the agent-swarm row does not name the pin being off: %s\n' "${row}" >&2; return 1; }
  # The notes carry the two facts the row cannot: the fan-out-versus-thread rule and
  # the deeper degradation hop. Flattened, because this prose is hard-wrapped.
  flat="$(tr '\n' ' ' <"${SKILLS}/model-routing/SKILL.md" | tr -s '[:space:]' ' ')"
  [[ ${flat} == *'a fan-out uses it and a long thread does not'* ]] \
    || { printf 'FAIL: the notes never say when to pick agent-swarm over agent\n' >&2; return 1; }
  [[ ${flat} == *'falls back to `agent` and only then to `coder`'* ]] \
    || { printf 'FAIL: the notes do not state agent-swarm two-step degradation\n' >&2; return 1; }
  python3 -c 'import yaml' >/dev/null 2>&1 || skip "PyYAML is not installed"
  python3 - "${LITELLM_CFG}" <<'PY'
import sys

import yaml

with open(sys.argv[1], encoding="utf-8") as handle:
    cfg = yaml.safe_load(handle)
router = cfg.get("router_settings") or {}

affinity = router.get("model_group_affinity_config") or {}
if affinity.get("agent-swarm") != []:
    sys.exit("FAIL: model_group_affinity_config gives agent-swarm %r, not the empty "
             "flag list the table promises for the fan-out lane"
             % (affinity.get("agent-swarm"),))
if affinity.get("agent-swarm-fast") != []:
    sys.exit("FAIL: model_group_affinity_config gives agent-swarm-fast %r, not the empty "
             "flag list the table promises for its fan-out twin"
             % (affinity.get("agent-swarm-fast"),))

def hop(alias):
    for item in router.get("fallbacks") or []:
        if isinstance(item, dict) and alias in item:
            return item[alias]
    return None

if hop("agent-swarm") != ["agent", "coder"]:
    sys.exit("FAIL: agent-swarm falls back to %r, not the agent-then-coder chain the "
             "notes state" % (hop("agent-swarm"),))
for sibling in ("agent", "agent-low", "agent-medium", "agent-xhigh"):
    if hop(sibling) != ["coder"]:
        sys.exit("FAIL: %s falls back to %r, so it is not the single hop the notes "
                 "contrast agent-swarm against" % (sibling, hop(sibling)))
for alias, want in (("agent-xhigh-fast", ["agent-xhigh", "coder"]),
                    ("agent-swarm-fast", ["agent-swarm", "coder"]),
                    ("compaction-fast", ["agent-low", "coder"])):
    if hop(alias) != want:
        sys.exit("FAIL: %s falls back to %r, not the %s chain the notes state"
                 % (alias, hop(alias), " -> ".join(want)))
PY
}

@test "hermes skills: the two fast-compaction rows teach the hop the proxy makes" {
  # The `*-fast` rows are the routing answer for a session that wants its conversation
  # summary answered cheaply, and none of what makes that hop happen is a client setting:
  # litellm/compaction_router.py moves the summary call before the router picks a box. So
  # the rows are read as the claim (their own group of three Sparks, xhigh baked, real
  # tool calls, the pin each parent has) and the notes plus the config as the truth. A
  # skill that told the operator to point the CLI at a summary model would be naming a
  # switch the Grok CLI does not have. The hop is family-matched: a Spark lane compacts on
  # compaction-spark and the two turbo lanes on compaction-turbo, so the table also claims
  # both target groups and the dense turbo lane that hops with its parent.
  local alias_name row flat
  for alias_name in agent-xhigh-fast agent-swarm-fast; do
    row="$(hs_skill_alias_row "${alias_name}" || true)"
    [[ -n ${row} ]] \
      || { printf 'FAIL: model-routing table has no `%s` row, so the assistant never routes a session onto a fast lane\n' "${alias_name}" >&2; return 1; }
    [[ "$(tr -cd '|' <<<"${row}" | wc -c)" -eq 5 ]] \
      || { printf 'FAIL: the %s row is not a four-column row: %s\n' "${alias_name}" "${row}" >&2; return 1; }
    [[ ${row} == *'real `tool_calls`'* ]] \
      || { printf 'FAIL: the %s row does not promise real tool_calls: %s\n' "${alias_name}" "${row}" >&2; return 1; }
    [[ ${row} == *'effort baked to `xhigh`'* ]] \
      || { printf 'FAIL: the %s row does not name the thinking level it bakes: %s\n' "${alias_name}" "${row}" >&2; return 1; }
    # The row names the Spark group without typing its box count: the count is
    # fleet_stream_count's to own, and the width scan below refuses it here too.
    [[ ${row} == *'same Spark boxes, own group'* ]] \
      || { printf 'FAIL: the %s row does not say it is its own group on the Sparks: %s\n' "${alias_name}" "${row}" >&2; return 1; }
  done
  # Only the swarm twin lifts the pin; the conversation twin keeps it, as its row says.
  row="$(hs_skill_alias_row agent-swarm-fast || true)"
  [[ ${row} == *'no session pin'* ]] \
    || { printf 'FAIL: the agent-swarm-fast row does not name the pin being off: %s\n' "${row}" >&2; return 1; }
  row="$(hs_skill_alias_row agent-xhigh-fast || true)"
  [[ ${row} != *'no session pin'* ]] \
    || { printf 'FAIL: the agent-xhigh-fast row advertises a lifted pin the config keeps: %s\n' "${row}" >&2; return 1; }
  # The Spark family target: its own group on the same boxes, at the level a summary is
  # billed at rather than the level the conversation bakes, with the pin the affinity map
  # lifts for it.
  row="$(hs_skill_alias_row compaction-spark || true)"
  [[ -n ${row} ]] \
    || { printf 'FAIL: model-routing table has no `compaction-spark` row, so the assistant never names the Spark family target\n' >&2; return 1; }
  [[ "$(tr -cd '|' <<<"${row}" | wc -c)" -eq 5 ]] \
    || { printf 'FAIL: the compaction-spark row is not a four-column row: %s\n' "${row}" >&2; return 1; }
  [[ ${row} == *'same Spark boxes, own group'* ]] \
    || { printf 'FAIL: the compaction-spark row does not say it is its own group on the Sparks: %s\n' "${row}" >&2; return 1; }
  [[ ${row} == *'effort baked to `low`'* ]] \
    || { printf 'FAIL: the compaction-spark row does not name the level it bakes: %s\n' "${row}" >&2; return 1; }
  [[ ${row} == *'no session pin'* ]] \
    || { printf 'FAIL: the compaction-spark row does not name the pin lift the config gives it: %s\n' "${row}" >&2; return 1; }
  # The dense turbo lane, and the group it compacts on: one box each, medium baked on the
  # lane and nothing baked on the summariser.
  row="$(hs_skill_alias_row deep-chat || true)"
  [[ -n ${row} ]] \
    || { printf 'FAIL: model-routing table has no `deep-chat` row, so the assistant never routes a conversation onto the dense turbo alias\n' >&2; return 1; }
  [[ "$(tr -cd '|' <<<"${row}" | wc -c)" -eq 5 ]] \
    || { printf 'FAIL: the deep-chat row is not a four-column row: %s\n' "${row}" >&2; return 1; }
  [[ ${row} == *'real `tool_calls`'* ]] \
    || { printf 'FAIL: the deep-chat row does not promise real tool_calls: %s\n' "${row}" >&2; return 1; }
  [[ ${row} == *'effort baked to `medium`'* ]] \
    || { printf 'FAIL: the deep-chat row does not name the level it bakes: %s\n' "${row}" >&2; return 1; }
  row="$(hs_skill_alias_row compaction-turbo || true)"
  [[ -n ${row} ]] \
    || { printf 'FAIL: model-routing table has no `compaction-turbo` row, so the assistant never names the turbo family target\n' >&2; return 1; }
  [[ ${row} == *'same turbo box, own group'* ]] \
    || { printf 'FAIL: the compaction-turbo row does not say it is its own group on the turbo box: %s\n' "${row}" >&2; return 1; }
  [[ ${row} == *'**plain text**'* ]] \
    || { printf 'FAIL: the compaction-turbo row does not carry the plain-text cell its group prescribes: %s\n' "${row}" >&2; return 1; }
  # The notes carry the things the row cannot: who makes the hop, which family each
  # lane lands on, that the client has no knob for it, that an oversized summary goes
  # to the Spark tier rather than being truncated, and what the Tool calls column
  # prescribes plus the one measured divergence from it. Flattened, because this
  # prose is hard-wrapped.
  flat="$(tr '\n' ' ' <"${SKILLS}/model-routing/SKILL.md" | tr -s '[:space:]' ' ')"
  [[ ${flat} == *'the LiteLLM proxy re-targets that one call to a family-matched compaction group'* ]] \
    || { printf 'FAIL: the notes never say the proxy is what moves the summary call\n' >&2; return 1; }
  [[ ${flat} == *'the Spark lanes compact on `compaction-spark`'* ]] \
    || { printf 'FAIL: the notes never say where a Spark lane compacts\n' >&2; return 1; }
  [[ ${flat} == *'the two turbo lanes on `compaction-turbo`'* ]] \
    || { printf 'FAIL: the notes never say where a turbo lane compacts\n' >&2; return 1; }
  [[ ${flat} == *'the Grok CLI has no compaction-model setting'* ]] \
    || { printf 'FAIL: the notes do not say the CLI carries no compaction-model setting\n' >&2; return 1; }
  [[ ${flat} == *'goes to `agent-low`'* ]] \
    || { printf 'FAIL: the notes never send an oversized summary to the Spark tier\n' >&2; return 1; }
  [[ ${flat} == *'262144-token window'* ]] \
    || { printf 'FAIL: the notes never say why the Spark tier is the one that can read it\n' >&2; return 1; }
  [[ ${flat} == *'The `Tool calls` column says what you may drive through the alias'* ]] \
    || { printf 'FAIL: the notes never say what the Tool calls column prescribes\n' >&2; return 1; }
  [[ ${flat} == *'a tools-enabled request to `compaction-turbo` came back `finish_reason: tool_calls`'* ]] \
    || { printf 'FAIL: the notes never record the measured turbo tool_calls divergence\n' >&2; return 1; }
  [[ ${flat} != *'stays on its Spark lane'* ]] \
    || { printf 'FAIL: the notes still describe the pre-tier stay-on-lane answer\n' >&2; return 1; }
  [[ ${flat} == *'`compaction-spark` -> `agent-low` -> `coder`'* ]] \
    || { printf 'FAIL: the notes never state the Spark summary group degradation hop\n' >&2; return 1; }
  [[ ${flat} == *'`compaction-fast` -> `agent-low` -> `coder`'* ]] \
    || { printf 'FAIL: the notes never state the summary lane degradation hop\n' >&2; return 1; }
  python3 -c 'import yaml' >/dev/null 2>&1 || skip "PyYAML is not installed"
  python3 - "${LITELLM_CFG}" <<'PY'
import sys

import yaml

with open(sys.argv[1], encoding="utf-8") as handle:
    cfg = yaml.safe_load(handle)

deployments = cfg.get("model_list") or []
router = cfg.get("router_settings") or {}

# The pinned twin must stay absent from the affinity map: that is how it keeps falling
# back to the global session pin, and what its row promises by not naming a lift.
affinity = router.get("model_group_affinity_config") or {}
if "agent-xhigh-fast" in affinity:
    sys.exit("FAIL: model_group_affinity_config names agent-xhigh-fast (%r), so the "
             "conversation twin lost the pin its row promises it keeps"
             % (affinity["agent-xhigh-fast"],))
# The Spark summary target lifts the pin from the summary side: the hop's call carries the
# session id, so a kept pin would send every summary of one workspace to the one box that
# answered its last one, and three deployments have to spread.
if affinity.get("compaction-spark") != []:
    sys.exit("FAIL: model_group_affinity_config gives compaction-spark %r, not the empty "
             "flag list its row promises" % (affinity.get("compaction-spark"),))

for group in ("agent-xhigh-fast", "agent-swarm-fast"):
    group_deps = [m for m in deployments if m.get("model_name") == group]
    if len(group_deps) != 3:
        sys.exit("FAIL: %s declares %d deployments, not the three Spark boxes the row "
                 "names" % (group, len(group_deps)))
    for dep in group_deps:
        params = dep.get("litellm_params") or {}
        if params.get("reasoning_effort") != "xhigh":
            sys.exit("FAIL: %s is not baked to xhigh: %r" % (group, params.get("model")))

# The Spark family target: the same three boxes as the lanes that hop to it, at low rather
# than at the level the conversation bakes, with the 262144 window the guard is measured
# against and no tool support, which is what its row claims.
spark_target = [m for m in deployments if m.get("model_name") == "compaction-spark"]
if len(spark_target) != 3:
    sys.exit("FAIL: litellm/config.yaml declares %d compaction-spark deployments, not the "
             "three Spark boxes its row names" % len(spark_target))
for dep in spark_target:
    params = dep.get("litellm_params") or {}
    info = dep.get("model_info") or {}
    if params.get("reasoning_effort") != "low":
        sys.exit("FAIL: compaction-spark is not baked to low: %r" % (params.get("model"),))
    if info.get("max_input_tokens") != 262144:
        sys.exit("FAIL: compaction-spark declares max_input_tokens %r, not the 262144 "
                 "window the notes quote for the guard" % (info.get("max_input_tokens"),))
    if params.get("supports_function_calling"):
        sys.exit("FAIL: compaction-spark declares tool support its row refuses")

# The turbo family target and the dense lane that hops with it: one deployment each on the
# vLLM box, the lane baked to medium and the summariser to no level at all, and no tool
# flags on the summariser, which is what its row's plain-text cell prescribes.
turbo_lane = [m for m in deployments if m.get("model_name") == "deep-chat"]
if len(turbo_lane) != 1:
    sys.exit("FAIL: litellm/config.yaml declares %d deep-chat deployments, not the one "
             "box its row names" % len(turbo_lane))
if (turbo_lane[0].get("litellm_params") or {}).get("reasoning_effort") != "medium":
    sys.exit("FAIL: deep-chat is not baked to medium: %r"
             % ((turbo_lane[0].get("litellm_params") or {}).get("model"),))
turbo_target = [m for m in deployments if m.get("model_name") == "compaction-turbo"]
if len(turbo_target) != 1:
    sys.exit("FAIL: litellm/config.yaml declares %d compaction-turbo deployments, not the "
             "one box its row names" % len(turbo_target))
if (turbo_target[0].get("litellm_params") or {}).get("reasoning_effort"):
    sys.exit("FAIL: compaction-turbo bakes a thinking level its row says it does not")
turbo_info = turbo_target[0].get("model_info") or {}
if turbo_info.get("supports_function_calling") or turbo_info.get("supports_tool_choice"):
    sys.exit("FAIL: compaction-turbo declares tool support its row refuses")

# The Arc summariser is no longer the default target, but the override still names it, so
# the row and the window the guard is measured against stay true.
# One Arc deployment, the same Ollama weights
# coder-fast serves, and the 32768-token window the "leave it on the Spark" guard is
# measured against.
target = [m for m in deployments if m.get("model_name") == "compaction-fast"]
if len(target) != 1:
    sys.exit("FAIL: litellm/config.yaml declares %d compaction-fast deployments, not the "
             "one Arc box the table names" % len(target))
params = target[0].get("litellm_params") or {}
info = target[0].get("model_info") or {}
if params.get("model") != "ollama_chat/qwen2.5-coder:14b":
    sys.exit("FAIL: compaction-fast serves %r, not the Arc coding weight the row names"
             % (params.get("model"),))
if params.get("api_base") != "http://ollama:11434":
    sys.exit("FAIL: compaction-fast has api_base %r, so the summary does not reach the "
             "Arc over the compose network" % (params.get("api_base"),))
if info.get("max_input_tokens") != 32768:
    sys.exit("FAIL: compaction-fast declares max_input_tokens %r, not the 32768 window "
             "the notes quote for the guard" % (info.get("max_input_tokens"),))

# Each family target carries the degradation hop the notes state beside it.
def hop(alias):
    for item in router.get("fallbacks") or []:
        if isinstance(item, dict) and alias in item:
            return item[alias]
    return None

for alias, want in (("compaction-spark", ["agent-low", "coder"]),
                    ("compaction-turbo", ["agent-low", "coder"]),
                    ("deep-chat", ["agent", "coder"])):
    if hop(alias) != want:
        sys.exit("FAIL: %s falls back to %r, not the %s chain the notes state"
                 % (alias, hop(alias), " -> ".join(want)))
PY
}

@test "hermes skills: the 32k context ceiling they quote is the coder lane's own config" {
  # "coder / coder-fast cap at 32k" is what makes the assistant refuse a long diff
  # instead of overflowing the model; agent's much larger window is the reason it
  # switches. Both numbers come from model_info, so they can drift silently.
  local block
  assert_contains_file "the skill quotes 32k" "${SKILLS}/model-routing/SKILL.md" 'cap at 32k context'
  # Both coder entries, so the slice runs to the alias that follows coder-fast.
  block="$(sed -n '/^[[:space:]]*-[[:space:]]*model_name:[[:space:]]*coder$/,/^[[:space:]]*-[[:space:]]*model_name:[[:space:]]*chat$/p' "${LITELLM_CFG}")"
  [[ "$(grep -c 'max_input_tokens: 32768' <<<"${block}")" -eq 2 ]] \
    || { printf 'FAIL: coder and coder-fast do not both declare max_input_tokens: 32768\n' >&2; return 1; }
  block="$(sed -n '/^[[:space:]]*-[[:space:]]*model_name:[[:space:]]*agent$/,/^[[:space:]]*-[[:space:]]*model_name:[[:space:]]*agent-low$/p' "${LITELLM_CFG}")"
  grep -Eq 'max_input_tokens: (1[0-9]{5}|2[0-9]{5}|[3-9][0-9]{5,})' <<<"${block}" \
    || { printf 'FAIL: the agent group does not declare a context window far above 32k\n' >&2; return 1; }
}

@test "hermes skills: no per-deployment cap in litellm/config.yaml, and the agent fallback is real" {
  # Both skills promise "nothing here gets a cap"; AGENTS.md forbids re-adding
  # rpm/tpm. The fallback claim is the one the assistant repeats when the Sparks
  # are dark, so it has to be the config's own router_settings.
  local caps
  caps="$(grep -vE '^[[:space:]]*#' "${LITELLM_CFG}" | grep -nE 'rpm|tpm|max_parallel_requests' || true)"
  [[ -z ${caps} ]] || { printf 'FAIL: per-deployment caps in %s, which the skills and AGENTS.md forbid:\n%s\n' \
    "${LITELLM_CFG}" "${caps}" >&2; return 1; }
  python3 -c 'import yaml' >/dev/null 2>&1 || skip "PyYAML is not installed"
  python3 - "${LITELLM_CFG}" <<'PY'
import sys

import yaml

with open(sys.argv[1], encoding="utf-8") as handle:
    cfg = yaml.safe_load(handle)
fallbacks = (cfg.get("router_settings") or {}).get("fallbacks") or []
agent = [list(item.keys())[0] for item in fallbacks if isinstance(item, dict) and "agent" in item]
if not agent:
    sys.exit("FAIL: router_settings.fallbacks maps no agent alias, which model-routing claims")
targets = next(item["agent"] for item in fallbacks if isinstance(item, dict) and "agent" in item)
if "coder" not in targets:
    sys.exit("FAIL: the agent alias falls back to %r, not coder as model-routing states" % (targets,))
PY
}

# --- 6. what the pinned image actually ships ------------------------------

# Read off the image this stack pinned before the bump (`docker run --rm
# --entrypoint /bin/bash nousresearch/hermes-agent:v0.22.5`, then `command -v
# <tool>`), not remembered: each of these answers MISSING there, while git, curl,
# rg, vmstat, df, du and the Docker CLI are present. The pin is v0.23.2 now and
# these answers are not re-read against it. `ollama` is left out because it is also
# a compose service name, and a skill naming the service is not naming a command.
HS_IMAGE_MISSING_TOOLS=(bazelisk jq sqlite3 sensors iotop sar)

@test "hermes skills: a file that names a tool the image lacks also says the image lacks it" {
  # The failure this pins is the one an operator sees: the assistant copies the
  # line, gets "command not found", and reports the box as broken. Saying the tool
  # is absent in the same file is what turns that into a hand-over instead.
  local tool file offenders=""
  for file in "${SKILLS}"/*/SKILL.md "${REPO_ROOT}/hermes/SOUL.md"; do
    [[ -f ${file} ]] || continue
    for tool in "${HS_IMAGE_MISSING_TOOLS[@]}"; do
      grep -qw -- "${tool}" "${file}" || continue
      # The admission is one sentence long: "no bazelisk, and no `jq`, `sqlite3`
      # ..." counts for every tool in the list, so the window runs to the first
      # full stop rather than to the next word.
      grep -qiEz 'no [^.]*'"${tool}" "${file}" \
        || offenders+="  ${file#"${REPO_ROOT}"/}: names ${tool}, never says the image has none"$'\n'
    done
  done
  [[ -z ${offenders} ]] \
    || { printf 'FAIL: skills that name a tool the pinned image does not ship:\n%s' "${offenders}" >&2; return 1; }
}

@test "hermes skills: the web lane they teach is the lane the seed configures" {
  # The skills are what the assistant reads when it decides how to look something
  # up. If the seed moves and the prose does not, the assistant is told one door
  # exists while the config opens another - and the difference is invisible until
  # a search leaves the box.
  local research="${SKILLS}/web-research/SKILL.md"
  assert_file_exists "web-research skill" "${research}"
  assert_contains_file "names the pin" "${research}" 'web\.search_backend: searxng'
  assert_contains_file "names the registering env" "${research}" 'SEARXNG_URL'
  assert_contains_file "names the extract gap" "${research}" 'web_extract'
  assert_contains_file "names the keyless switches" "${research}" 'keyless_fallback'

  # Naming a vendor to forbid it is documentation, which is what the seed's own
  # comment does. Handing one a route is not, so the skills get checked on the two
  # things that would actually send a query out: an endpoint and a backend value.
  # The glob is deliberate - under runfiles the skill files are symlinks, and a
  # recursive grep walks past a symlink it did not receive as an argument.
  local hosts backends
  hosts="$(grep -niE 'https?://[a-z0-9.-]*(exa|parallel|firecrawl|keenable|tavily|brave|perplexity|serpapi)' \
    "${SKILLS}"/*/SKILL.md || true)"
  [[ -z ${hosts} ]] \
    || { printf 'FAIL: a skill gives a web vendor an endpoint:\n%s\n' "${hosts}" >&2; return 1; }
  backends="$(grep -hoE 'search_backend:[[:space:]]*[a-z-]+' "${SKILLS}"/*/SKILL.md \
    | awk '{print $2}' | sort -u | tr '\n' ' ')"
  [[ "${backends}" == 'searxng ' ]] \
    || { printf 'FAIL: the skills set a web search backend other than searxng: [%s]\n' "${backends}" >&2; return 1; }
}

# --- 7. the coding-agent door ----------------------------------------------

@test "hermes skills: the coding-agents state table is the states coder-sessions prints" {
  # state_word is the only place these words are made, and the skill is what tells
  # the assistant what each one means and what to say back. A sixth state added to
  # the script without a row here gets read as one of the states the assistant did
  # learn - the difference between "it is working" and "it is waiting on you".
  local cli skill states table offenders=""
  cli="${REPO_ROOT}/scripts/coder-sessions.sh"
  skill="${SKILLS}/coding-agents/SKILL.md"
  assert_file_exists "coder-sessions script" "${cli}"
  assert_file_exists "coding-agents skill" "${skill}"
  states="$(sed -n '/^state_word()/,/^}/p' "${cli}" \
    | sed -nE "s/.*printf '([a-z-]+)\\\\n'.*/\\1/p" | sort -u)"
  [[ -n ${states} ]] \
    || { printf 'FAIL: state_word in %s prints no state words; the extraction is stale\n' "${cli}" >&2; return 1; }
  # Only the state table, which is the one block whose first column is a state word.
  # The backtick pre-filter is what drops the header and the |---| separator row.
  table="$(sed -n '/^| state |/,/^$/p' "${skill}" \
    | grep -E '^\|[[:space:]]*`' \
    | sed -E 's/^\|[[:space:]]*`([^`]+)`.*/\1/' | sort -u)"
  [[ -n ${table} ]] \
    || { printf 'FAIL: no "| state |" table found in %s\n' "${skill}" >&2; return 1; }
  offenders="$(comm -3 <(printf '%s\n' "${states}") <(printf '%s\n' "${table}"))"
  [[ -z ${offenders} ]] \
    || { printf 'FAIL: state words out of step between %s and %s:\n  %s\n  script prints: %s\n  table names: %s\n' \
      "${cli}" "${skill}" "${offenders//$'\n'/ }" \
      "$(tr '\n' ' ' <<<"${states}")" "$(tr '\n' ' ' <<<"${table}")" >&2; return 1; }
}

@test "hermes skills: the coding-agents door names the real script path and its verbs" {
  # The assistant copies the invocation verbatim from a container that has no
  # bazelisk, so the mounted-checkout path and the verb list are the whole door.
  local skill="${SKILLS}/coding-agents/SKILL.md"
  assert_contains_file "reaches the CLI through the mounted checkout" "${skill}" \
    'STACK_HOST_PATH:-/opt/stack\}/scripts/coder-sessions\.sh'
  # The three verbs that change something, named as such: the skill has to tell the
  # assistant which commands are safe to run on its own and which need the yes.
  assert_contains_file "names the mutating verbs" "${skill}" \
    'Mutating verbs are `send`, `launch`, and `stop`'
  # Every verb the skill demonstrates in its own examples must be a real subcommand;
  # the section-2 test only sees the //scripts: form, and this file mostly shows the
  # bash form, which is the one used from inside the container.
  local verb offenders=""
  for verb in list show tail send launch stop watch check; do
    grep -qF -- "bash \"\$CS\" ${verb}" "${skill}" \
      || offenders+="  ${verb}"$'\n'
    hs_script_has_subcommand "${REPO_ROOT}/scripts/coder-sessions.sh" "${verb}" \
      || offenders+="  ${verb} is not dispatched"$'\n'
  done
  [[ -z ${offenders} ]] \
    || { printf 'FAIL: coding-agents verbs not both shown and dispatched:\n%s' "${offenders}" >&2; return 1; }
}

# --- 8. the three doors -----------------------------------------------------

@test "hermes skills: each door skill names its own CLI as the way through" {
  # A prohibition is only obeyable when the skill says where the act goes instead.
  # These three lines are the doors: the lifecycle CLI for a workspace, the
  # allowlisted runner for a stack mutation, and the sessions CLI for a session.
  assert_contains_file "the lifecycle door" "${SKILLS}/coder-workspace/SKILL.md" \
    'Every workspace lifecycle act goes through `scripts/workspace-ops\.sh`'
  assert_contains_file "the runner door" "${SKILLS}/evo-stack-ops/SKILL.md" \
    'Every stack mutation from this container goes through `scripts/host-ops\.sh`'
  assert_contains_file "the sessions door" "${SKILLS}/coding-agents/SKILL.md" \
    'scripts/coder-sessions\.sh'
}

@test "hermes skills: the dead-end prohibitions are gone from all three skills" {
  # What these lines used to say was that the act belonged somewhere else and the
  # assistant had no way to reach it: the Coder UI, with no CLI named anywhere in
  # the sentence. A prohibition with no door behind it is the one an assistant
  # works around, so each dead-end phrase has to be absent from every skill.
  local skill dead_ends
  for skill in coder-workspace evo-stack-ops coding-agents; do
    dead_ends="$(grep -nE 'Do not create workspaces by hand|Creation happens in the Coder UI|Coder UI|bypasses Coder.s provisioning|That is Coder.s job' \
      "${SKILLS}/${skill}/SKILL.md" || true)"
    [ -z "${dead_ends}" ] ||
      fail "${skill}/SKILL.md still carries a dead-end prohibition:$(printf '\n%s' "${dead_ends}")"
  done
}

@test "hermes skills: the lifecycle door shows verbs the CLI dispatches, each tiered" {
  local skill="${SKILLS}/coder-workspace/SKILL.md" cli="${REPO_ROOT}/scripts/workspace-ops.sh"
  assert_file_exists "the lifecycle CLI" "${cli}"
  # The verbs are shown in the skill and answered by the CLI. A verb the skill
  # demonstrates but the CLI does not dispatch is a command the assistant is told
  # to run and that answers a usage error.
  local verb offenders=""
  for verb in list show auth-check create start stop delete; do
    grep -qF -- "bash \"\$STACK_HOST_PATH/scripts/workspace-ops.sh\" ${verb}" "${skill}" \
      || offenders+="  ${verb} is not shown"$'\n'
    hs_script_has_subcommand "${cli}" "${verb}" || offenders+="  ${verb} is not dispatched"$'\n'
  done
  [[ -z ${offenders} ]] \
    || { printf 'FAIL: lifecycle verbs not both shown and dispatched:\n%s' "${offenders}" >&2; return 1; }
  # The tier column is the permission. T0 is free, T1 waits on the approval card,
  # T2 waits on the operator naming it - so delete is the one verb that carries it.
  assert_eq "the lifecycle door's verb tiers" \
    'auth-check=T0
create=T1
delete=T2
list=T0
show=T0
start=T1
stop=T1' "$(hs_door_verb_tiers coder-workspace workspace-ops)"
}

@test "hermes skills: the runner door shows verbs the CLI dispatches, each tiered" {
  local cli="${REPO_ROOT}/scripts/host-ops.sh"
  assert_file_exists "the runner CLI" "${cli}"
  local verb offenders=""
  for verb in check list run; do
    grep -qF -- "bash \"\$STACK_HOST_PATH/scripts/host-ops.sh\" ${verb}" \
      "${SKILLS}/evo-stack-ops/SKILL.md" || offenders+="  ${verb} is not shown"$'\n'
    hs_script_has_subcommand "${cli}" "${verb}" || offenders+="  ${verb} is not dispatched"$'\n'
  done
  [[ -z ${offenders} ]] \
    || { printf 'FAIL: runner verbs not both shown and dispatched:\n%s' "${offenders}" >&2; return 1; }
  # `run` is tiered by the stem: one that mutates no stack state is T1 (an
  # approval card), one that does mutate is T2 (the operator names it). `check`
  # and `list` stay T0. The skill's door display carries one `run` line per tier,
  # so the helper emits both.
  assert_eq "the runner door's verb tiers" \
    'check=T0
list=T0
run=T1
run=T2' "$(hs_door_verb_tiers evo-stack-ops host-ops)"
}

@test "hermes skills: the runner door's stem tiers are the allowlist's" {
  local lib="${REPO_ROOT}/scripts/lib/host_ops.sh"
  # The skill teaches which stems are T1 and which are T2; the allowlist is the
  # source of truth that `run` and `--help` are built from. A stem the skill
  # tiers wrong sends the assistant past the approval card for a mutating act,
  # or to wait for the operator to name one that mutates nothing. The door pin
  # above reads only the verb lines; this reads the tier bullets.
  local skill_tiers allowlist_tiers
  skill_tiers="$(hs_door_stem_tiers evo-stack-ops)"
  allowlist_tiers="$(awk -F'|' '/^[[:space:]]*"[a-z-]+\|T[12]\|/ { s = $1; sub(/^[[:space:]]*"/, "", s); print s, $2 }' "${lib}" | sort)"
  [[ -n ${skill_tiers} ]] || fail "the evo-stack-ops skill carries no T1/T2 stem bullets"
  [[ -n ${allowlist_tiers} ]] || fail "the host-ops allowlist parsed to no stems"
  assert_eq "the skill's stem tiers are the allowlist's" \
    "${allowlist_tiers}" "${skill_tiers}"
}

@test "hermes skills: the no-static-token rule stands and now names a door" {
  # The one prohibition this run kept. A Coder API token is still never the way
  # in - the Docker daemon is the seam, and a chat turn never mints the
  # root-equivalent credential. What changed is that the line no longer ends at
  # the refusal: it sends the question to workspace-ops, which reaches Coder
  # through the same daemon seams on an ephemeral DB-minted session token.
  local skill="${SKILLS}/coding-agents/SKILL.md"
  assert_contains_file "the rule stands" "${skill}" \
    'Do not reach for a Coder API token, and never make a direct Coder HTTP call'
  assert_contains_file "and it names the door the question goes to" "${skill}" \
    'workspace-ops reaches Coder through the same daemon seams with an ephemeral'
  assert_contains_file "whose credential is gone on the way out" "${skill}" \
    'DB-minted session token that is deleted on the way out'
  # The old sentence ended at the refusal and offered nothing behind it.
  run grep -F 'Do not reach for a Coder API token. This CLI deliberately' "${skill}"
  [ "${status}" -ne 0 ]
}
