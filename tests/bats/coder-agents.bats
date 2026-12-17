#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## coder-agents.bats — hermetic coverage for scripts/coder-agents.sh
#
# Hermetic by construction: docker, timeout, curl, psql and coder all resolve to
# the tests/bats/tool_stubs/ copies (use_stubs), and the script runs from a
# throwaway root built by fake_root with its own .env, so neither the checkout's
# real .env nor a live compose stack is consulted. The docker stub's `exec`
# passthrough (STUB_DOCKER_EXEC_RUN=1, the default) is what makes the
# in-container half of the chain testable: the exec'd binary resolves through the
# same shadowed PATH, so `… exec -i <container> curl …` lands on the curl stub.
#
# Seeding psql: tool_stubs/psql prints a fixed body, and the script only walks
# off the token mint when that body equals the api_keys id it just minted (which
# is random per run), so the chain cases swap in fixtures/coder-agents/psql-token
# — a psql that echoes the id back out of the statement, the way `returning id`
# answers on a real server.
#
# Usage: bazelisk test //tests:bats_coder_agents_test   (from any cwd)
#
# Safety: stub only. Nothing here needs a daemon, a database or a network.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  export STUB_LOG="${BATS_TEST_TMPDIR}/stub-logs"
  mkdir -p "${STUB_LOG}"
  use_stubs docker timeout curl psql coder
}

# fake_root [env-line...] — print a throwaway repo root holding the script under
# test, scripts/lib/ (the seam it sources after its own repo-root cd) and a
# private .env. Without that cd target the script would read the checkout's .env.
fake_root() {
  local root="${BATS_TEST_TMPDIR?}/root"
  mkdir -p "${root}/scripts/lib"
  : >"${root}/docker-compose.yml"
  if [ "$#" -gt 0 ]; then
    printf '%s\n' "$@" >"${root}/.env"
  else
    : >"${root}/.env"
  fi
  cp "${REPO_ROOT}/scripts/coder-agents.sh" "${root}/scripts/"
  cp "${REPO_ROOT}/scripts/lib/"*.sh "${root}/scripts/lib/"
  printf '%s' "${root}"
}

# chat_roster - print the CHAT_MODEL_ROSTER rows scripts/coder-agents.sh declares,
# one per line as "alias<TAB>context_limit<TAB>display_name", in file order.
#
# The expectation is read out of the file under test rather than typed here. The
# dry-run once kept a hand-typed mirror of this list and drifted from --apply
# (six aliases planned, ten written) while the suite counted its own copy of that
# list and stayed green, so a count written in this file is exactly the thing that
# failed. Derived from the roster instead, an alias that joins it is asserted the
# moment it lands and a plan line for an alias the roster does not declare is a
# failure. The display column is the row's ${MODEL_*_DISPLAY} reference resolved
# against the same file's definitions - the picker text --apply puts in the create
# body - and a row that names a variable the script never defines is an error here
# rather than a plan line that silently prints an empty name.
chat_roster() {
  awk '
    /^MODEL_[A-Z0-9_]+_DISPLAY="/ {
      key = $0
      sub(/=".*$/, "", key)
      value = $0
      sub(/^[^"]*"/, "", value)
      sub(/"$/, "", value)
      display[key] = value
      next
    }
    /^CHAT_MODEL_ROSTER=\($/ { in_roster = 1; next }
    in_roster == 1 {
      if ($0 ~ /^\)$/) { in_roster = 0; next }
      row = $0
      sub(/^[[:space:]]*"/, "", row)
      sub(/"$/, "", row)
      columns = split(row, col, "|")
      if (columns < 3) {
        printf "chat_roster: roster row carries no display column: %s\n", row > "/dev/stderr"
        bad = 1
        next
      }
      name = col[3]
      if (name ~ /^\$\{.*\}$/) {
        sub(/^\$\{/, "", name)
        sub(/\}$/, "", name)
        if (!(name in display)) {
          printf "chat_roster: row %s names %s, which the script never defines\n", col[1], name > "/dev/stderr"
          bad = 1
          next
        }
        name = display[name]
      }
      if (name == "") {
        printf "chat_roster: row %s has no display name, so its picker row would carry none\n", col[1] > "/dev/stderr"
        bad = 1
        next
      }
      printf "%s\t%s\t%s\n", col[1], col[2], name
    }
    END { if (bad) exit 1 }
  ' "${REPO_ROOT}/scripts/coder-agents.sh"
}

# psql_token_variant — swap the copied psql stub for the fixture that answers the
# api_keys INSERT with its `returning id` value, so the run reaches the API phase.
psql_token_variant() {
  cp "${BATS_TEST_DIRNAME?}/fixtures/coder-agents/psql-token" "${BATS_TEST_TMPDIR?}/bin/psql"
  chmod 755 "${BATS_TEST_TMPDIR?}/bin/psql"
}

# running_stack — answer the daemon-wide `docker ps` probe with both services
# (the "service|container" shape stack_ps prints), and let the buildinfo probe
# answer too (an empty body with rc 0 is an "answered" probe).
running_stack() {
  export STUB_COMPOSE_PS=$'db|stack-db-1\ncoder|stack-coder-1'
  export STUB_COMPOSE_PS_RC=0
  export STUB_CURL_RC=0
}

# logs_absent <regex> [log-file...] - fail unless no argv log line matches.
# A bare `! grep` cannot fail a bats test, so the negation lives in the helper.
logs_absent() {
  local pattern="$1"
  shift
  local f scanned=0
  for f in "$@"; do
    [ -e "${f}" ] || continue
    scanned=1
    if grep -qE -- "${pattern}" "${f}"; then
      printf 'leak: %s matches /%s/\n' "${f}" "${pattern}" >&2
      return 1
    fi
  done
  [ "${scanned}" -eq 1 ]
}

@test "coder-agents: skips when no service is running (empty daemon ps body)" {
  root="$(fake_root)"
  export STUB_COMPOSE_PS=''
  run --separate-stderr bash "${root}/scripts/coder-agents.sh"
  [ "${status}" -eq 0 ]
  [ "${output}" = "skipped: the coder service is not running yet (start the stack with: bazelisk run //scripts:prod-stack -- up)" ]
  [ "$(stub_log_count psql)" -eq 0 ]
}

@test "coder-agents: skips when only db runs (the coder service is checked first)" {
  root="$(fake_root)"
  export STUB_COMPOSE_PS='db|stack-db-1'
  run --separate-stderr bash "${root}/scripts/coder-agents.sh"
  [ "${status}" -eq 0 ]
  [ "${output}" = "skipped: the coder service is not running yet (start the stack with: bazelisk run //scripts:prod-stack -- up)" ]
  [ "$(stub_log_count docker)" -eq 1 ]
}

@test "coder-agents: skips on a failed daemon ps probe (docker access, exit 22)" {
  root="$(fake_root)"
  export STUB_COMPOSE_PS='coder'
  export STUB_COMPOSE_PS_RC=22
  run --separate-stderr bash "${root}/scripts/coder-agents.sh"
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = "skipped: could not query the stack (coder) — this script needs docker access; run it with sudo, or add your user to the docker group" ]
  [ "$(stub_log_count psql)" -eq 0 ]
}

@test "coder-agents: --dry-run prints the intended end state and writes nothing" {
  root="$(fake_root)"
  running_stack
  run --separate-stderr bash "${root}/scripts/coder-agents.sh" --dry-run
  [ "${status}" -eq 0 ]
  # The plan's chat model rows are the roster and nothing else. The row count is
  # taken from the script (chat_roster), not written here: a typed count is how
  # this test passed over a dry-run that showed six aliases while --apply wrote
  # ten. One plan line per roster row, and no plan line for an alias the roster
  # does not declare.
  chat_roster >"${BATS_TEST_TMPDIR}/roster"
  local rows=0 line alias ctx display prefix suffix matched
  while IFS=$'\t' read -r alias ctx display; do
    rows=$((rows + 1))
    prefix="  ensure chat model config ${alias} (context_limit ${ctx}"
    suffix="; display_name \"${display}\")"
    matched=0
    for line in "${lines[@]}"; do
      if [[ "${line}" == "${prefix}"*"${suffix}" ]]; then
        matched=$((matched + 1))
      fi
    done
    if [ "${matched}" -ne 1 ]; then
      printf 'roster row %s: %d plan line(s) match [%s*%s]\n' \
        "${alias}" "${matched}" "${prefix}" "${suffix}" >&2
      return 1
    fi
  done <"${BATS_TEST_TMPDIR}/roster"
  [ "${rows}" -gt 0 ]
  [ "$(printf '%s\n' "${lines[@]}" | grep -c '^  ensure chat model config ')" -eq "${rows}" ]
  [[ ${lines[0]} == *"probing the Coder API"* ]]
  [ "${lines[1]}" = "dry run (no changes; apply with: bazelisk run //scripts:coder-agents -- --apply):" ]
  [[ ${output} == *"ensure chat model config agent-low"* ]]
  [[ ${output} == *"ensure chat model config agent-medium"* ]]
  [[ ${output} == *"ensure chat model config agent-xhigh"* ]]
  # The plan line carries the note and then the display name --apply sends, in
  # that order, so an operator reads the picker text before approving the write.
  [[ ${output} == *"ensure chat model config agent-swarm (context_limit 262144; registered for the picker only, no auxiliary lane is pinned to it; display_name \"agent-swarm (Spark, spread across all boxes)\")"* ]]
  [[ ${output} == *"pin model overrides general+explore -> agent"* ]]
  [[ ${output} == *"treat only the aliases with a healthy deployment as registerable"* ]]
  # The probes may read; nothing may be written: no token minted, no API call.
  [ "$(stub_log_count psql)" -eq 0 ]
  [ "$(stub_log_count coder)" -eq 0 ]
}

@test "coder-agents: the two new tiers are picker rows with their own window and name" {
  root="$(fake_root)"
  running_stack
  run --separate-stderr bash "${root}/scripts/coder-agents.sh" --dry-run
  [ "${status}" -eq 0 ]
  # The five rows the turbo box and the two EVO-X2 boxes ship: the pool plus
  # each box named one by one, with deep-chat as the turbo box's second alias
  # row. Each must be IN the roster (this is what a deleted row fails, by
  # name), each must carry its own box's window - the turbo box's 131072, the
  # bench trio's 131072 too - and each must reach the plan with its own picker
  # text. The plan line itself is checked for every row by the test above;
  # this one pins that these five exist at all.
  chat_roster >"${BATS_TEST_TMPDIR}/roster"
  local spec want ctx_want alias ctx display found
  for spec in "agent-turbo 131072" "deep-chat 131072" "bench 131072" "bench-1 131072" "bench-2 131072"; do
    want="${spec%% *}"
    ctx_want="${spec##* }"
    found=0
    while IFS=$'\t' read -r alias ctx display; do
      [ "${alias}" = "${want}" ] || continue
      found=1
      if [ "${ctx}" != "${ctx_want}" ]; then
        printf 'roster row %s carries context_limit %s, not the %s its box serves\n' \
          "${want}" "${ctx}" "${ctx_want}" >&2
        return 1
      fi
      if [ -z "${display}" ]; then
        printf 'roster row %s has an empty display name, so the picker row has no name\n' "${want}" >&2
        return 1
      fi
      [[ ${output} == *"ensure chat model config ${want} (context_limit ${ctx_want}"* ]]
      [[ ${output} == *"ensure chat model config ${want}"*"${display}"* ]]
    done <"${BATS_TEST_TMPDIR}/roster"
    if [ "${found}" -ne 1 ]; then
      printf 'CHAT_MODEL_ROSTER carries no %s row, so --dry-run plans no picker entry for it\n' "${want}" >&2
      return 1
    fi
  done
  # compaction-turbo is deliberately NOT a row here. It is the target an operator
  # aims EVO_T1_FAST_COMPACTION_TARGET at (litellm/compaction_router.py serves
  # it), a summarisation call the CLI makes - never a chat a person opens in the
  # dropdown. This is not an omission to complete later: a row for it would
  # register a model config nobody selects.
  [[ ${output} != *"compaction-turbo"* ]]
}

@test "coder-agents: a roster row with a stray separator is refused before any plan prints" {
  root="$(fake_root)"
  running_stack
  # Both paths split a row on the pipe, so a seventh column would slide every
  # later field into its neighbour's place: the plan would print a failure message
  # where the note belongs and --apply would die on an empty one. The script
  # weighs the separator count once, up front. The edit lands on the throwaway
  # copy fake_root built, never on the checkout.
  sed -i '/^  "bench-1|/ s/"$/|stray"/' "${root}/scripts/coder-agents.sh"
  if ! grep -qF -- '|stray"' "${root}/scripts/coder-agents.sh"; then
    printf 'the scratch edit did not land: CHAT_MODEL_ROSTER carries no row starting "bench-1|\n' >&2
    return 1
  fi
  run --separate-stderr bash "${root}/scripts/coder-agents.sh" --dry-run
  [ "${status}" -eq 1 ]
  # shellcheck disable=SC2154 # $stderr is set by `run --separate-stderr`
  [[ ${stderr} == "error: CHAT_MODEL_ROSTER row 'bench-1|"* ]]
  [[ ${stderr} == *"carries more than the six documented columns"* ]]
  [[ ${output} != *"ensure chat model config"* ]]
}

@test "coder-agents: an unknown flag is a usage error, not a skip" {
  root="$(fake_root)"
  running_stack
  run --separate-stderr bash "${root}/scripts/coder-agents.sh" --nonsense
  [ "${status}" -eq 1 ]
  # shellcheck disable=SC2154 # $stderr is set by `run --separate-stderr`
  [ "${stderr}" = "error: usage: bazelisk run //scripts:coder-agents -- [--dry-run|--apply] [--wait[=SECONDS]] (default: --apply)" ]
}

@test "coder-agents: an unanswered buildinfo probe is a hard failure (curl 22, empty body)" {
  root="$(fake_root)"
  running_stack
  export STUB_CURL_RC=22
  run --separate-stderr bash "${root}/scripts/coder-agents.sh"
  [ "${status}" -eq 1 ]
  # shellcheck disable=SC2154 # $stderr is set by `run --separate-stderr`
  [[ ${stderr} == "error: the Coder API at http://127.0.0.1:3000 is not answering inside the coder container ()"* ]]
  [[ ${stderr} == *"check: bazelisk run //scripts:prod-stack -- logs --tail 100 coder"* ]]
  # The probe is capped, and it reaches curl through the docker-exec passthrough.
  [ "$(stub_log_last timeout)" = "timeout -k 2 20 docker exec -i stack-coder-1 curl -fsS -m 5 http://127.0.0.1:3000/api/v2/buildinfo" ]
  [ "$(stub_log_last docker)" = "docker exec -i stack-coder-1 curl -fsS -m 5 http://127.0.0.1:3000/api/v2/buildinfo" ]
  [ "$(stub_log_last curl)" = "curl -fsS -m 5 http://127.0.0.1:3000/api/v2/buildinfo" ]
}

@test "coder-agents: a psql that refuses the statement is fatal, and quoted back" {
  root="$(fake_root)"
  running_stack
  export STUB_PSQL_RC=1
  run --separate-stderr bash "${root}/scripts/coder-agents.sh"
  [ "${status}" -eq 1 ]
  [[ ${stderr} == "error: could not clean up in db: psql: error: stub failure"* ]]
  [[ ${stderr} != *"could not mint an API token"* ]]
  [ "$(stub_log_count psql)" -eq 1 ]
}

@test "coder-agents: a psql that answers nothing skips (nobody has registered yet)" {
  root="$(fake_root)"
  running_stack
  run --separate-stderr bash "${root}/scripts/coder-agents.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} == *"skipped: no active Coder account with the site owner role"* ]]
  [[ ${output} == *"https://<host>:3001"* ]]
}

@test "coder-agents: --wait=1 still skips when nobody has registered" {
  root="$(fake_root)"
  running_stack
  run --separate-stderr bash "${root}/scripts/coder-agents.sh" --apply --wait=1
  [ "${status}" -eq 0 ]
  [[ ${output} == *"waiting up to 1s for the first Coder owner"* ]]
  [[ ${output} == *"skipped: no active Coder account with the site owner role"* ]]
  # The window is a poll, not a note: the db is asked again after the sleep. The
  # budget starts when the db first answers "no owner", so a slow buildinfo probe
  # or a slow first query cannot spend it before the first look.
  [ "$(grep -c 'returning id' "${STUB_LOG}/psql.log")" -ge 2 ]
}

@test "coder-agents: a second boundary between the budget reads cannot spend the wait window" {
  root="$(fake_root)"
  running_stack
  # The shape that cost a CI run: the clock crossed a second boundary between
  # the script's two reads in the first poll decision, so a budget taken from
  # the first read was already spent when the second read was compared, and
  # the seeder skipped without ever polling. The stubbed date answers T then
  # T+1, forcing that boundary; the db must still be asked again before the
  # skip.
  cat >"${BATS_TEST_TMPDIR}/bin/date" <<'EOF'
#!/usr/bin/env bash
set -u
d=/usr/bin/date
[ -x "${d}" ] || d=/bin/date
c="${STUB_LOG}/date.count"
n=0
[ -f "${c}" ] && n="$(cat "${c}")"
n=$((n + 1))
printf '%s\n' "${n}" >"${c}"
t="$(${d} +%s)"
if [ "${n}" = "1" ]; then
  printf '%s\n' "${t}"
else
  printf '%s\n' "$((t + 1))"
fi
EOF
  chmod 755 "${BATS_TEST_TMPDIR}/bin/date"
  run --separate-stderr bash "${root}/scripts/coder-agents.sh" --apply --wait=1
  [ "${status}" -eq 0 ]
  [[ ${output} == *"waiting up to 1s for the first Coder owner"* ]]
  [[ ${output} == *"skipped: no active Coder account with the site owner role"* ]]
  [ "$(grep -c 'returning id' "${STUB_LOG}/psql.log")" -ge 2 ]
}

@test "coder-agents: a query slower than the budget cannot spend the --wait window" {
  root="$(fake_root)"
  running_stack
  # The shape that made the run above flake: a db that answers later than the
  # whole budget used to leave the seeder skipping with no note and no poll.
  export STUB_PSQL_DELAY=2
  run --separate-stderr bash "${root}/scripts/coder-agents.sh" --apply --wait=1
  [ "${status}" -eq 0 ]
  [[ ${output} == *"waiting up to 1s for the first Coder owner"* ]]
  [[ ${output} == *"skipped: no active Coder account with the site owner role"* ]]
}

@test "coder-agents: --wait with a non-numeric budget is a usage error" {
  root="$(fake_root)"
  running_stack
  run --separate-stderr bash "${root}/scripts/coder-agents.sh" --wait=abc
  [ "${status}" -eq 1 ]
  # shellcheck disable=SC2154 # $stderr is set by `run --separate-stderr`
  [ "${stderr}" = "error: usage: bazelisk run //scripts:coder-agents -- [--dry-run|--apply] [--wait[=SECONDS]] (default: --apply)" ]
}

@test "coder-agents: an answered psql still needs the id back (40-hex echo != id)" {
  root="$(fake_root)"
  running_stack
  export STUB_PSQL_OUT='019f373a604c62bd16ebc7776660fb1e83214a34'
  run --separate-stderr bash "${root}/scripts/coder-agents.sh"
  [ "${status}" -eq 1 ]
  [[ ${stderr} == *"could not mint an API token in coder.api_keys (exit 0)"* ]]
  # The statement travels as one -c argument, token_name and scopes included.
  [[ "$(stub_log psql)" == *"'{coder:all}'::api_key_scope[]"* ]]
  [[ "$(stub_log psql)" == *"and (rbac_roles && '{owner,template-admin}'::text[])"* ]]
  [ "$(stub_log_last psql)" = "psql -U coder -d coder -v ON_ERROR_STOP=1 -q -c delete from api_keys where token_name = 'stack-coder-agents';" ]
}

@test "coder-agents: the minted token never reaches argv, on either side of the seam" {
  root="$(fake_root)"
  running_stack
  psql_token_variant
  run --separate-stderr bash "${root}/scripts/coder-agents.sh"
  [ "${status}" -eq 1 ]
  # The mint succeeded (the fixture answered) and the API phase ran through the
  # docker-exec chain, so this is the run that could have leaked the token.
  [[ ${output} == *"creating AI provider litellm (base_url http://litellm:4000/v1)"* ]]
  # Host-side argv is what the seam is responsible for: the docker-exec line
  # names CODER_SESSION_TOKEN without its value. (Under the exec passthrough the
  # in-container `sh -c` runs on the host, so curl.log does see the expanded
  # header — that mirrors the container-side argv, not the host's.)
  grep -Fq -- '-e CODER_SESSION_TOKEN' "${STUB_LOG}/docker.log"
  logs_absent 'CODER_SESSION_TOKEN=' "${STUB_LOG}/docker.log"
  logs_absent '[0-9a-f]{10}-[0-9a-f]{22}' "${STUB_LOG}/docker.log"
  # Three psql statements: drop the stale token, mint a fresh one, drop it again.
  [ "$(grep -c '^psql ' "${STUB_LOG}/psql.log")" -eq 3 ]
  [ "$(stub_log_last psql)" = "psql -U coder -d coder -v ON_ERROR_STOP=1 -q -c delete from api_keys where token_name = 'stack-coder-agents';" ]
}

@test "coder-agents: an already-configured provider is left untouched (API answers)" {
  root="$(fake_root)"
  running_stack
  psql_token_variant
  printf '%s' '{"name":"litellm","name":"litellm","base_url":"http://litellm:4000/v1","masked":"ch...lm","id":"11111111-2222-4333-8444-555555555555"}' \
    >"${BATS_TEST_TMPDIR}/providers.json"
  export STUB_CURL_OUT="${BATS_TEST_TMPDIR}/providers.json"
  run --separate-stderr bash "${root}/scripts/coder-agents.sh"
  [ "${status}" -eq 1 ]
  [[ ${output} == *"provider litellm: already configured (left untouched)"* ]]
  [[ ${output} == *"creating model config agent (context_limit 262144, default)"* ]]
  [[ ${stderr} == *"no chat model config could be registered or found"* ]]
  # api_read reaches curl INSIDE the coder container, capped, and the exec line
  # carries only the NAME of the token variable (never its value). The run stops
  # at the model-config sweep, so it never reaches the per-lane model override.
  grep -Fq -- '/api/experimental/chats/model-configs' "${STUB_LOG}/curl.log"
  logs_absent '/api/experimental/chats/config/model-override/general' "${STUB_LOG}/curl.log"
  grep -Fq -- '-e CODER_SESSION_TOKEN' "${STUB_LOG}/docker.log"
  logs_absent 'CODER_SESSION_TOKEN=|[0-9a-f]{10}-[0-9a-f]{22}' "${STUB_LOG}/docker.log"
}

# write_map FILE needle body [needle body...] — build a STUB_CURL_OUT_MAP so one
# run can be answered endpoint by endpoint. Order matters: the first needle that
# appears in the argv wins, so a longer path must be listed before its prefix.
write_map() {
  local map="$1"
  shift
  : >"${map}"
  while [ "$#" -gt 1 ]; do
    printf '%s\t%s\n' "$1" "$2" >>"${map}"
    shift 2
  done
}

@test "coder-agents: an unhealthy alias is not registered and never takes a pin" {
  root="$(fake_root)"
  running_stack
  psql_token_variant
  local agent_uuid="11111111-1111-4111-8111-111111111111"
  printf '%s' '{"name":"litellm","name":"litellm","base_url":"http://litellm:4000/v1","masked":"ch...lm","id":"11111111-2222-4333-8444-555555555555"}' \
    >"${BATS_TEST_TMPDIR}/providers.json"
  printf '%s' '{"configs":[{"id":"'"${agent_uuid}"'","model":"agent","enabled":true,"is_default":true,"context_limit":262144}]}' \
    >"${BATS_TEST_TMPDIR}/configs.json"
  write_map "${BATS_TEST_TMPDIR}/map" \
    '/api/v2/ai/providers' "${BATS_TEST_TMPDIR}/providers.json" \
    '/api/experimental/chats/model-configs' "${BATS_TEST_TMPDIR}/configs.json" \
    'model-override/' '{"model_config_id":""}' \
    'system-prompt' '{"system_prompt":"grok-build-delegation skill, then review its diff"}'
  export STUB_CURL_OUT_MAP="${BATS_TEST_TMPDIR}/map"
  # The Spark lane answers and the Arc chat alias does not — the state this box
  # is actually in when qwen2.5:7b has never been pulled.
  export CODER_AGENTS_LIVE_ALIASES='agent agent-low agent-medium agent-xhigh'
  run --separate-stderr bash "${root}/scripts/coder-agents.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} == *"healthy aliases: agent agent-low agent-medium agent-xhigh"* ]]
  [[ ${output} == *"model config agent: already present (left untouched)"* ]]
  [[ ${output} == *"model config chat: skipped"* ]]
  [[ ${output} == *"compaction and title_generation go to agent"* ]]
  [[ ${output} == *"lane compaction: pinned to model config agent"* ]]
  [[ ${output} == *"lane title_generation: pinned to model config agent"* ]]
  [[ ${output} == *"system prompt: already carries the stack addendum"* ]]
  # The dead alias may never be POSTed, and the run may not report a clean pass.
  logs_absent '"model":"chat"' "${STUB_LOG}/curl.log"
  [[ ${output} == *"summary: "* ]]
  [[ ${output} != *"0 warnings"* ]]
}

@test "coder-agents: a dead pin on a helper lane is moved on the next run" {
  root="$(fake_root)"
  running_stack
  psql_token_variant
  local agent_uuid="11111111-1111-4111-8111-111111111111"
  local chat_uuid="22222222-2222-4222-8222-222222222222"
  printf '%s' '{"name":"litellm","name":"litellm","base_url":"http://litellm:4000/v1","masked":"ch...lm","id":"11111111-2222-4333-8444-555555555555"}' \
    >"${BATS_TEST_TMPDIR}/providers.json"
  printf '%s' '{"configs":[{"id":"'"${agent_uuid}"'","model":"agent","enabled":true,"is_default":true,"context_limit":262144},{"id":"'"${chat_uuid}"'","model":"chat","enabled":true,"is_default":false,"context_limit":32768}]}' \
    >"${BATS_TEST_TMPDIR}/configs.json"
  write_map "${BATS_TEST_TMPDIR}/map" \
    '/api/v2/ai/providers' "${BATS_TEST_TMPDIR}/providers.json" \
    '/api/experimental/chats/model-configs' "${BATS_TEST_TMPDIR}/configs.json" \
    'model-override/compaction' "{\"model_config_id\":\"${chat_uuid}\"}" \
    'model-override/' '{"model_config_id":""}' \
    'system-prompt' '{"system_prompt":"grok-build-delegation skill, then review its diff"}'
  export STUB_CURL_OUT_MAP="${BATS_TEST_TMPDIR}/map"
  export CODER_AGENTS_LIVE_ALIASES='agent agent-low agent-medium agent-xhigh'
  run --separate-stderr bash "${root}/scripts/coder-agents.sh"
  [ "${status}" -eq 0 ]
  # compaction was left pinned to the Arc chat config by an earlier run; that
  # config is now unhealthy, and the old check called it "the admin's choice".
  [[ ${output} == *"lane compaction: was pinned to a model config whose alias LiteLLM reports unhealthy"* ]]
  [[ ${output} == *"lane compaction: pinned to model config agent"* ]]
  [[ ${output} == *"lane general: unset, pinning"* ]]
}

@test "coder-agents: a real master key never reaches argv or the output" {  root="$(fake_root 'LITELLM_MASTER_KEY=sk-test-secret-0123456789abcdef')"
  running_stack
  psql_token_variant
  run --separate-stderr bash "${root}/scripts/coder-agents.sh"
  [ "${status}" -eq 1 ]
  [[ ${output} == *"creating AI provider litellm (base_url http://litellm:4000/v1)"* ]]
  [[ ${stderr} != *"sk-test-secret-0123456789abcdef"* ]]
  # The provider body (with the key inside it) travels on stdin, not on argv.
  logs_absent 'sk-test-secret-0123456789abcdef' "${STUB_LOG}"/*.log
  logs_absent 'CODER_SESSION_TOKEN=' "${STUB_LOG}"/*.log
}

@test "coder-agents: the empty .env key falls back to the compose placeholder" {
  root="$(fake_root)"
  running_stack
  psql_token_variant
  run --separate-stderr bash "${root}/scripts/coder-agents.sh"
  [ "${status}" -eq 1 ]
  [[ ${output} == *"note: LITELLM_MASTER_KEY is empty in .env — using the compose interpolation default"* ]]
  [[ ${output} == *"listing AI providers at http://127.0.0.1:3000 (up to 20s)"* ]]
  [[ ${output} == *"creating AI provider litellm (base_url http://litellm:4000/v1)"* ]]
  logs_absent 'change-me-litellm' "${STUB_LOG}"/*.log
  # api_read is capped with --kill-after; without -k, docker exec -i under
  # bazelisk run waits forever on the open stdin pipe.
  [[ "$(stub_log timeout)" == *"timeout -k 2 20 docker exec -i"* ]]
}

@test "coder-agents: CODER_AGENTS_USER narrows the mint, and a bad name is fatal" {
  root="$(fake_root)"
  running_stack
  run --separate-stderr env CODER_AGENTS_USER='a b' bash "${root}/scripts/coder-agents.sh"
  [ "${status}" -eq 1 ]
  [[ ${stderr} == "error: CODER_AGENTS_USER='a b' is not a valid Coder username"* ]]

  root="$(fake_root)"
  running_stack
  psql_token_variant
  run --separate-stderr env CODER_AGENTS_USER='someone' bash "${root}/scripts/coder-agents.sh"
  [ "${status}" -eq 1 ]
  [[ "$(stub_log psql)" == *"and username = 'someone'"* ]]
}

# ── What the write path actually sends ──────────────────────────────────────
# The cases above assert on the log lines the script prints, which is how the
# model-override PUT shipped for weeks with the alias glued onto the front of
# its model_config_id ("agent 11111111-…"): the log line names the label, the
# server saw an unparsable uuid, and every stub answered 0 regardless of the
# body. These three drive STUB_CURL_LOG_BODY=1 and read what was sent.

# provider_json <file> — a provider list whose id is NOT the first uuid in the
# reply. created_by sits ahead of it on purpose: the extraction used to take
# whichever uuid came first, so this body is the regression fixture for reading
# the provider's own uuid out of a response that carries several.
provider_json() {
  printf '%s' '{"name":"litellm","name":"litellm","created_by":"99999999-9999-4999-8999-999999999999","base_url":"http://litellm:4000/v1","masked":"ch...lm","id":"11111111-2222-4333-8444-555555555555"}' \
    >"${1}"
}

@test "coder-agents: -h prints the usage block and touches nothing" {
  root="$(fake_root)"
  running_stack
  run --separate-stderr bash "${root}/scripts/coder-agents.sh" -h
  [ "${status}" -eq 0 ]
  [[ ${output} == *"usage: bazelisk run //scripts:coder-agents -- [--dry-run|--apply]"* ]]
  # The overrides belong here, not only in the header comment an operator has
  # to already know to go and read.
  [[ ${output} == *"CODER_AGENTS_LIVE_ALIASES"* ]]
  [[ ${output} == *"SKIP_CODER_AGENTS"* ]]
  [[ ${output} == *"compaction"* ]]
  [ "$(stub_log_count docker)" -eq 0 ]
  [ "$(stub_log_count psql)" -eq 0 ]
  [ "$(stub_log_count curl)" -eq 0 ]

  root="$(fake_root)"
  running_stack
  run --separate-stderr bash "${root}/scripts/coder-agents.sh" --help
  [ "${status}" -eq 0 ]
  [[ ${output} == *"usage: bazelisk run //scripts:coder-agents"* ]]
}

@test "coder-agents: every model-override PUT body is a bare uuid" {
  root="$(fake_root)"
  running_stack
  psql_token_variant
  local agent_uuid="11111111-1111-4111-8111-111111111111"
  provider_json "${BATS_TEST_TMPDIR}/providers.json"
  printf '%s' '{"configs":[{"id":"'"${agent_uuid}"'","model":"agent","enabled":true,"is_default":true,"context_limit":262144}]}' \
    >"${BATS_TEST_TMPDIR}/configs.json"
  write_map "${BATS_TEST_TMPDIR}/map" \
    '/api/v2/ai/providers' "${BATS_TEST_TMPDIR}/providers.json" \
    '/api/experimental/chats/model-configs' "${BATS_TEST_TMPDIR}/configs.json" \
    'model-override/' '{"model_config_id":""}' \
    'system-prompt' '{"system_prompt":"grok-build-delegation skill, then review its diff"}'
  export STUB_CURL_OUT_MAP="${BATS_TEST_TMPDIR}/map"
  export STUB_CURL_LOG_BODY=1
  export CODER_AGENTS_LIVE_ALIASES='agent agent-low agent-medium agent-xhigh'
  run --separate-stderr bash "${root}/scripts/coder-agents.sh"
  [ "${status}" -eq 0 ]
  [ -f "${STUB_LOG}/curl-in.log" ]
  # Exact equality is the point: an alias glued on the front, a trailing space,
  # or a provider uuid in place of the config uuid all fail this.
  local pins=0 line url body
  while IFS=$'\t' read -r url body; do
    case "${url}" in
      */model-override/*)
        pins=$((pins + 1))
        if [ "${body}" != "{\"model_config_id\":\"${agent_uuid}\"}" ]; then
          printf 'lane %s got body [%s]\n' "${url##*/}" "${body}" >&2
          return 1
        fi
        ;;
    esac
  done <"${STUB_LOG}/curl-in.log"
  [ "${pins}" -eq 4 ]
}

# The fan-out lane `agent-swarm` is the one alias this script registers and never
# pins: the control-plane chat is a single conversation, so the least-busy spread
# buys it nothing (the Model pins comment in the script says why). Both halves of
# that choice have to hold, so both are asserted here: the create POST must carry
# the alias, and the dead-pin sweep must still recognise the swarm config's uuid.
@test "coder-agents: the fan-out lane registers with its window and takes no pin" {
  root="$(fake_root)"
  running_stack
  psql_token_variant
  local swarm_uuid="44444444-4444-4444-8444-444444444444"
  local agent_uuid="11111111-1111-4111-8111-111111111111"
  provider_json "${BATS_TEST_TMPDIR}/providers.json"
  export STUB_CURL_OUT="${BATS_TEST_TMPDIR}/providers.json"
  export STUB_CURL_LOG_BODY=1
  export CODER_AGENTS_LIVE_ALIASES='agent agent-low agent-medium agent-xhigh agent-swarm'
  run --separate-stderr bash "${root}/scripts/coder-agents.sh"
  # Nothing reads back after the create, so the run still stops at the pins.
  [ "${status}" -eq 1 ]
  [[ ${output} == *"creating model config agent-swarm (context_limit 262144)"* ]]
  local url body seen=0 want
  while IFS=$'\t' read -r url body; do
    case "${body}" in
      *'"model":"agent-swarm"'*)
        seen=1
        # The display name is the contract's Coder form name verbatim, the window
        # is the Spark one (not the Arc 32768), and only `agent` may be default.
        for want in \
          '"display_name":"agent-swarm (Spark, spread across all boxes)"' \
          '"context_limit":262144' '"is_default":false'; do
          if ! printf '%s' "${body}" | grep -qF -- "${want}"; then
            printf 'agent-swarm create body lacks %s: %s\n' "${want}" "${body}" >&2
            return 1
          fi
        done
        ;;
    esac
  done <"${STUB_LOG}/curl-in.log"
  [ "${seen}" -eq 1 ]

  # Second half: the swarm row exists and its alias has gone unhealthy, while the
  # general lane still points at it. That pin must move: if agent_swarm_id were
  # missing from stack_config_ids/dead_config_ids it would read as "a model config
  # this script did not create" and the dead pin would be permanent.
  root="$(fake_root)"
  running_stack
  psql_token_variant
  provider_json "${BATS_TEST_TMPDIR}/providers.json"
  printf '%s' '{"configs":[{"id":"'"${agent_uuid}"'","model":"agent","enabled":true,"is_default":true,"context_limit":262144},{"id":"'"${swarm_uuid}"'","model":"agent-swarm","enabled":true,"is_default":false,"context_limit":262144}]}' \
    >"${BATS_TEST_TMPDIR}/configs.json"
  write_map "${BATS_TEST_TMPDIR}/map" \
    '/api/v2/ai/providers' "${BATS_TEST_TMPDIR}/providers.json" \
    '/api/experimental/chats/model-configs' "${BATS_TEST_TMPDIR}/configs.json" \
    'model-override/general' "{\"model_config_id\":\"${swarm_uuid}\"}" \
    'model-override/' '{"model_config_id":""}' \
    'system-prompt' '{"system_prompt":"grok-build-delegation skill, then review its diff"}'
  export STUB_CURL_OUT_MAP="${BATS_TEST_TMPDIR}/map"
  export CODER_AGENTS_LIVE_ALIASES='agent agent-low agent-medium agent-xhigh'
  run --separate-stderr bash "${root}/scripts/coder-agents.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} == *"model config agent-swarm: already present (left untouched)"* ]]
  [[ ${output} == *"lane general: was pinned to a model config whose alias LiteLLM reports unhealthy"* ]]
  [[ ${output} == *"lane general: pinned to model config agent (live tool-capable alias)"* ]]
  # Registered, never pinned: every one of the four lanes got a PUT, and each one
  # points at the pinned agent config; the walk-down goes agent, never swarm.
  local pins=0
  while IFS=$'\t' read -r url body; do
    case "${url}" in
      */model-override/*)
        pins=$((pins + 1))
        if [ "${body}" != "{\"model_config_id\":\"${agent_uuid}\"}" ]; then
          printf 'lane %s got body [%s]\n' "${url##*/}" "${body}" >&2
          return 1
        fi
        ;;
    esac
  done <"${STUB_LOG}/curl-in.log"
  [ "${pins}" -eq 4 ]
  logs_absent "${swarm_uuid}" "${STUB_LOG}/curl-in.log"
}

# The four picker-only rows are registered the same way agent-swarm is: the plan
# promises them, so the create body has to carry what the plan line showed. The
# window and the picker text both come from chat_roster, so this asserts what
# scripts/coder-agents.sh declares rather than what this file remembers.
@test "coder-agents: each new picker row is created with the roster's window and name" {
  root="$(fake_root)"
  running_stack
  psql_token_variant
  provider_json "${BATS_TEST_TMPDIR}/providers.json"
  export STUB_CURL_OUT="${BATS_TEST_TMPDIR}/providers.json"
  export STUB_CURL_LOG_BODY=1
  # Every alias live, so the health gate lets all eleven rows through. Nothing reads
  # back after the create, so the run still stops at the pins.
  export CODER_AGENTS_LIVE_ALIASES='agent agent-low agent-medium agent-xhigh agent-swarm agent-turbo deep-chat bench bench-1 bench-2 chat'
  run --separate-stderr bash "${root}/scripts/coder-agents.sh"
  [ "${status}" -eq 1 ]
  [[ ${stderr} == *"no chat model config could be registered or found"* ]]
  [ -f "${STUB_LOG}/curl-in.log" ]
  chat_roster >"${BATS_TEST_TMPDIR}/roster"
  local url body alias ctx display want seen seen_list=" "
  while IFS=$'\t' read -r alias ctx display; do
    case "${alias}" in
      agent-turbo | bench | bench-1 | bench-2 | deep-chat) ;;
      *) continue ;;
    esac
    seen_list+="${alias} "
    seen=0
    while IFS=$'\t' read -r url body; do
      case "${body}" in
        *'"model":"'"${alias}"'",'*)
          seen=1
          # Only `agent` may take the default, and the row must POST the window
          # and the picker text the plan line showed the operator.
          for want in \
            "\"display_name\":\"${display}\"" \
            "\"context_limit\":${ctx}" '"is_default":false'; do
            if ! printf '%s' "${body}" | grep -qF -- "${want}"; then
              printf '%s create body lacks %s: %s\n' "${alias}" "${want}" "${body}" >&2
              return 1
            fi
          done
          ;;
      esac
    done <"${STUB_LOG}/curl-in.log"
    if [ "${seen}" -ne 1 ]; then
      printf 'no create POST for %s\n' "${alias}" >&2
      return 1
    fi
  done <"${BATS_TEST_TMPDIR}/roster"
  # The roster drives this loop, so a row that left it would take its POST with
  # it and leave nothing to check: name the five, or their absence passes.
  for want in agent-turbo bench bench-1 bench-2 deep-chat; do
    case "${seen_list}" in
      *" ${want} "*) ;;
      *)
        printf 'CHAT_MODEL_ROSTER carries no %s row, so --apply registers no picker entry for it\n' "${want}" >&2
        return 1
        ;;
    esac
  done
  # compaction-turbo and compaction-spark stay out of CHAT_MODEL_ROSTER on
  # purpose: they are what EVO_T1_FAST_COMPACTION_TARGET aims the LiteLLM
  # compaction router at, summarisation calls the CLI makes, not chats anybody
  # selects in the dropdown. A POST for either would mean somebody "completed"
  # the roster.
  logs_absent 'compaction-turbo' "${STUB_LOG}/curl-in.log"
  logs_absent 'compaction-spark' "${STUB_LOG}/curl-in.log"
}

@test "coder-agents: a run that reads every id global never aborts on an unset one" {
  root="$(fake_root)"
  running_stack
  psql_token_variant
  provider_json "${BATS_TEST_TMPDIR}/providers.json"
  # All eleven rows already exist, so each roster row writes its id global and the
  # pin sweep runs: dead_config_ids and stack_config_ids each name the six id
  # globals by hand, and under set -euo pipefail one of them left unset by the
  # roster loop aborts the run with "unbound variable" instead of reporting a
  # lane. agent is the unhealthy one, so that sweep actually reads them all.
  local agent_uuid="11111111-1111-4111-8111-111111111111"
  local chat_uuid="22222222-2222-4222-8222-222222222222"
  printf '%s' '{"configs":[{"id":"'"${agent_uuid}"'","model":"agent","enabled":true,"is_default":true,"context_limit":262144},{"id":"'"${chat_uuid}"'","model":"chat","enabled":true,"is_default":false,"context_limit":32768}]}' \
    >"${BATS_TEST_TMPDIR}/configs.json"
  write_map "${BATS_TEST_TMPDIR}/map" \
    '/api/v2/ai/providers' "${BATS_TEST_TMPDIR}/providers.json" \
    '/api/experimental/chats/model-configs' "${BATS_TEST_TMPDIR}/configs.json" \
    'model-override/general' "{\"model_config_id\":\"${agent_uuid}\"}" \
    'model-override/' '{"model_config_id":""}' \
    'system-prompt' '{"system_prompt":"grok-build-delegation skill, then review its diff"}'
  export STUB_CURL_OUT_MAP="${BATS_TEST_TMPDIR}/map"
  export CODER_AGENTS_LIVE_ALIASES='agent-low agent-medium agent-xhigh agent-swarm chat'
  run --separate-stderr bash "${root}/scripts/coder-agents.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} == *"lane general: was pinned to a model config whose alias LiteLLM reports unhealthy"* ]]
  # The abort this pins has a distinctive shape; a lane left unpinned is a
  # different failure and the assertions above already cover it.
  [[ ${stderr} != *"unbound variable"* ]]
  [[ ${output} != *"unbound variable"* ]]
}

@test "coder-agents: a model-config POST names the provider uuid, not the first uuid in the reply" {
  root="$(fake_root)"
  running_stack
  psql_token_variant
  provider_json "${BATS_TEST_TMPDIR}/providers.json"
  export STUB_CURL_OUT="${BATS_TEST_TMPDIR}/providers.json"
  export STUB_CURL_LOG_BODY=1
  run --separate-stderr bash "${root}/scripts/coder-agents.sh"
  # Nothing reads back after the create, so the run still stops at the pins.
  [ "${status}" -eq 1 ]
  grep -qF -- '"model":"agent"' "${STUB_LOG}/curl-in.log"
  # created_by is a decoy uuid placed ahead of id in the provider reply.
  grep -qF -- '"ai_provider_id":"11111111-2222-4333-8444-555555555555"' "${STUB_LOG}/curl-in.log"
  logs_absent '99999999-9999-4999-8999-999999999999' "${STUB_LOG}/curl-in.log"
  grep -qF -- '"context_limit":262144' "${STUB_LOG}/curl-in.log"
  grep -qF -- '"is_default":true' "${STUB_LOG}/curl-in.log"
}

@test "coder-agents: a dark Spark lane registers the Arc chat alias as the default" {
  root="$(fake_root)"
  running_stack
  psql_token_variant
  provider_json "${BATS_TEST_TMPDIR}/providers.json"
  export STUB_CURL_OUT="${BATS_TEST_TMPDIR}/providers.json"
  export STUB_CURL_LOG_BODY=1
  # Only the Arc lane answers, which is the state of a box whose qwen2.5:7b
  # weights were never pulled while Spark is down too.
  export CODER_AGENTS_LIVE_ALIASES='chat'
  run --separate-stderr bash "${root}/scripts/coder-agents.sh"
  [[ ${output} == *"model config agent: skipped"* ]]
  [[ ${output} == *"the deployment default is the Arc chat alias"* ]]
  [[ ${output} == *"creating model config chat (context_limit 32768, default)"* ]]
  # The create that carries the default flag is the whole fix: hardcoded to
  # agent, this run left the deployment with no default at all and a chat that
  # errors on the first send.
  local line url body seen=0
  while IFS=$'\t' read -r url body; do
    case "${body}" in
      *'"model":"chat"'*)
        seen=1
        if ! printf '%s' "${body}" | grep -qF -- '"is_default":true'; then
          printf 'chat create body: %s\n' "${body}" >&2
          return 1
        fi
        ;;
    esac
  done <"${STUB_LOG}/curl-in.log"
  [ "${seen}" -eq 1 ]
  # The Spark aliases stay unregistered, so nothing POSTs them.
  logs_absent '"model":"agent"' "${STUB_LOG}/curl-in.log"
}

@test "coder-agents: an admin's second provider key survives when ours is stored" {
  root="$(fake_root)"
  running_stack
  psql_token_variant
  # Two stored keys: ours (matching the placeholder's mask) and one an admin
  # added in the UI. The patch replaces the whole set, so firing on the mere
  # presence of the second key used to delete an admin's key on every re-run.
  printf '%s' '{"name":"litellm","name":"litellm","base_url":"http://litellm:4000/v1","api_keys":[{"masked":"ch...lm"},{"masked":"ad...in"}],"id":"11111111-2222-4333-8444-555555555555"}' \
    >"${BATS_TEST_TMPDIR}/providers.json"
  export STUB_CURL_OUT="${BATS_TEST_TMPDIR}/providers.json"
  run --separate-stderr bash "${root}/scripts/coder-agents.sh"
  [[ ${output} == *"provider litellm: already configured (left untouched)"* ]]
  [[ ${output} != *"drift in"* ]]
  logs_absent 'PATCH' "${STUB_LOG}/curl.log"
}

@test "coder-agents: a rotated master key is detected by mask and re-patched" {
  root="$(fake_root 'LITELLM_MASTER_KEY=sk-live-key-0123456789abcdef')"
  running_stack
  psql_token_variant
  # The stored mask is the OLD key's; the .env key masks differently, so the
  # only signal available is that the wanted mask is missing from the set.
  printf '%s' '{"name":"litellm","name":"litellm","base_url":"http://litellm:4000/v1","api_keys":[{"masked":"ol...ey"}],"id":"11111111-2222-4333-8444-555555555555"}' \
    >"${BATS_TEST_TMPDIR}/providers.json"
  export STUB_CURL_OUT="${BATS_TEST_TMPDIR}/providers.json"
  run --separate-stderr bash "${root}/scripts/coder-agents.sh"
  [[ ${output} == *"provider litellm: drift in api_keys, patching"* ]]
  grep -qF -- '-X PATCH' "${STUB_LOG}/curl.log"
  [[ ${stderr} != *"sk-live-key-0123456789abcdef"* ]]
  [[ ${output} != *"sk-live-key-0123456789abcdef"* ]]
}

# ── coder_api.sh (moved from lib.bats; keep these assertions) ──────────────

source_libs() {
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/scripts/lib/common.sh"
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/scripts/lib/coder_api.sh"
}

source_coder_api() {
  # coder_api.sh alone, for the tests below that call `skip` as a guard:
  # common.sh defines its own `skip` (print + exit 0), which would shadow the
  # bats builtin and turn a guarded skip into a hard failure.
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/scripts/lib/coder_api.sh"
}

@test "coder_api: psql_sql builds a capped -i exec and merges psql's stderr" {
  source_libs
  export DB_CONTAINER=stack-db-1
  run --separate-stderr psql_sql "SELECT 1;"
  [ "${status}" -eq 0 ]
  [[ "$(stub_log_last timeout)" == "timeout -k 2 20 docker exec -i stack-db-1 psql "* ]]
  [[ "$(stub_log_last psql)" == *"ON_ERROR_STOP=1 -q -c SELECT 1;"* ]]

  export STUB_PSQL_RC=1
  run --separate-stderr psql_sql "SELECT 1;"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"psql: error: stub failure"* ]]
}

@test "coder_api: psql_query prints only the trimmed single-column value" {
  source_libs
  export DB_CONTAINER=stack-db-1
  export STUB_PSQL_OUT=" 1 "
  v="$(psql_query "select id from users limit 1;")"
  [ "${v}" = "1" ]
  [[ "$(stub_log_last psql)" == *" -q -tAc select id from users limit 1;"* ]]
}

@test "coder_api: coder_exec keeps the session token out of argv" {
  source_libs
  export CONTAINER_API_URL="http://coder:3002/api/private"
  export session_token="kid-secret"
  export CODER_CONTAINER=stack-coder-1
  run --separate-stderr coder_exec whoami
  [ "${status}" -eq 0 ]
  [ "$(stub_log_last docker)" = "docker exec -i -e CODER_URL -e CODER_SESSION_TOKEN stack-coder-1 coder whoami" ]
  [[ "$(stub_log_last docker)" != *kid-secret* ]]
}

@test "coder_api: stack_timeout prefixes GNU --kill-after so docker exec cannot pin bazelisk run" {
  source_coder_api
  run --separate-stderr stack_timeout 20 docker ps --format '{{.Names}}'
  [ "${status}" -eq 0 ]
  [ "$(stub_log_last timeout)" = "timeout -k 2 20 docker ps --format {{.Names}}" ]
}

@test "coder_api: DOCKER_BIN override (two words) still execs through timeout" {
  source_libs
  printf '#!/usr/bin/env bash\nshift\nexec docker "$@"\n' > "${BATS_TEST_TMPDIR}/bin/fakebin"
  chmod 755 "${BATS_TEST_TMPDIR}/bin/fakebin"
  DOCKER_BIN="fakebin docker"
  export DB_CONTAINER=stack-db-1
  run --separate-stderr psql_sql "SELECT 1;"
  [ "${status}" -eq 0 ]
  [[ "$(stub_log_last docker)" == "docker exec -i stack-db-1 psql "* ]]
}

@test "coder_api: stack_ps asks the whole daemon and names no compose project" {
  source_coder_api
  run --separate-stderr stack_ps
  [ "${status}" -eq 0 ]
  # The probe must never resolve a compose project: no call may carry the
  # word "compose" as a subcommand (a project-resolved probe is exactly the
  # bug this seam exists to kill). The label KEY com.docker.compose.service
  # is allowed to appear — it is data, not addressing.
  [[ "$(stub_log_last docker)" == "docker ps --format "* ]]
  [[ "$(stub_log_last docker)" != *"docker compose "* ]]
  [[ "$(stub_log_last timeout)" == "timeout -k 2 20 docker ps --format "* ]]
}

@test "coder_api: stack_container picks the oldest container and matches whole fields" {
  source_coder_api
  # `docker ps` lists newest first, so a LATER line is the OLDER container:
  # with the dev stack up beside the stable one, the last match is the stable
  # service's copy, and that is the one every caller here means to address.
  local body='litellm|evo-t1-dev-litellm-1
coder|evo-t1-dev-coder-1
coder|evo-t1-coder-stack-coder-1'
  [ "$(stack_container "${body}" coder)" = "evo-t1-coder-stack-coder-1" ]
  # Whole-field matching on the LABEL column, never on names: a container
  # whose label merely contains the wanted service must not answer for it.
  local body2='xdb|other-db-1
coder|stack-coder-1'
  [ -z "$(stack_container "${body2}" db)" ]
  [ -z "$(stack_container "${body2}" xdbx)" ]
  [ -z "$(stack_container "" coder)" ]
}

@test "coder_api: stack_compose_target splits the project and file that built a container" {
  source_coder_api
  # A fake DOCKER_BIN replays whatever the two labels hold, so this pins the
  # contract dashboard-password.sh splits on: a real compose container answers
  # "project|file"; a docker-run container (or Coder-built workspace box,
  # hand-labelled) answers "|" with BOTH sides empty — and callers must treat
  # that as "cannot tell", never guess a project.
  printf '%s\n' '#!/usr/bin/env bash' 'printf '"'"'%s\n'"'"' "${FAKE_LABELS-}"' >"${BATS_TEST_TMPDIR}/bin/fakedocker"
  chmod 755 "${BATS_TEST_TMPDIR}/bin/fakedocker"
  DOCKER_BIN=fakedocker
  export FAKE_LABELS='evo-t1-coder-stack|/home/alx/stack/docker-compose.yml'
  target="$(stack_compose_target stack-coder-1)"
  [ "${target%%|*}" = "evo-t1-coder-stack" ]
  [ "${target#*|}" = "/home/alx/stack/docker-compose.yml" ]
  export FAKE_LABELS='|'
  target="$(stack_compose_target dev-coder)"
  [ -z "${target%%|*}" ]
  [ -z "${target#*|}" ]
}

@test "coder_api: discovery crosses compose-project boundaries (live daemon)" {
  source_coder_api
  if [ -z "$(real_bin docker)" ] || [ -z "$(real_bin timeout)" ]; then
    skip "docker and timeout(1) must both be on PATH for this integration-tier test"
  fi
  # Integration tier: drop the stub bin from PATH so the seam talks to the
  # real daemon. The cwd plays no role any more — that is the point.
  local stripped
  stripped="$(printf '%s' "${PATH}" | tr ':' '\n' | grep -vxF "${BATS_TEST_TMPDIR?}/bin" | paste -sd: -)"
  PATH="${stripped}"
  if ! docker info >/dev/null 2>&1; then
    skip "no reachable docker daemon"
  fi
  if ! docker image inspect alpine:3.20 >/dev/null 2>&1; then
    skip "alpine:3.20 is not in the local image store"
  fi
  # One throwaway container, labelled as if compose-managed but belonging to
  # NO compose project resolvable from this cwd: a project-scoped probe would
  # answer "nothing running" here, while the daemon-wide probe must not.
  local probe="bats-cross-proj-$$"
  docker rm -f "${probe}" >/dev/null 2>&1 || true
  if ! docker run -d --rm --name "${probe}" -l com.docker.compose.service=coder alpine:3.20 sleep 30 >/dev/null 2>&1; then
    skip "could not start a throwaway container on this daemon"
  fi
  local body=""
  if ! body="$(stack_ps)"; then
    docker rm -f "${probe}" >/dev/null 2>&1 || true
    skip "docker ps refused to answer"
  fi
  [[ "${body}" == *"coder|${probe}"* ]]
  [ "$(stack_container "${body}" coder)" = "${probe}" ]
  docker rm -f "${probe}" >/dev/null 2>&1
}

