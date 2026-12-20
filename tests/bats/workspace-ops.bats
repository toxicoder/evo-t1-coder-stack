#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## workspace-ops.bats - the workspace lifecycle CLI, driven hermetically.
#
# scripts/workspace-ops.sh lists, shows, creates, starts, stops, deletes and
# auth-checks this stack's Coder workspaces, authenticating every call with a
# short-lived token minted straight from Coder's database. This suite pins the
# parts that would otherwise only be proved on a live stack:
#
#   - the exit-code contract stays 0/1/2/5 across every verb;
#   - the mint never touches a real database: the psql stub answers the insert
#     with the key id the CLI itself generated, and the row is deleted on EXIT;
#   - --dry-run prints the exact command and the mint shape and changes nothing;
#   - delete without --yes refuses with 2 before any docker call;
#   - --json keeps stdout to the one document with the prose on stderr.
#
# Usage: bazelisk test //tests:bats_workspace_ops_test   (from any cwd)
# Safety: drives docker/psql/coder through per-test stubs only; reads the
# checkout's scripts/workspace-ops.sh; writes nothing outside a scratch directory.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
SCRIPT=""
SCRATCH=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no checkout marker)"
  SCRIPT="${REPO_ROOT}/scripts/workspace-ops.sh"
  if [ ! -f "${SCRIPT}" ]; then
    skip "scripts/workspace-ops.sh is not in the tree"
  fi
  SCRATCH="$(make_scratch)"
  # A shell inside a workspace or dev container changes what the daemon probes see.
  # Unset both so the suite is not reading this machine.
  unset CODER_WORKSPACE_ID EVO_T1_DEVCONTAINER
  use_stubs docker timeout || skip "the docker and timeout stubs are not in the tree"
  write_psql_stub
  write_coder_stub
  # A neutral, fully-running stack: coder and db up, one workspace visible,
  # whoami answering the site owner.
  export STUB_DOCKER_RC=0
  export STUB_COMPOSE_PS=$'coder|coder-abc\ndb|db-xyz'
  export STUB_COMPOSE_PS_RC=0
  export STUB_CODER_LIST='[{"name":"myrepo","owner_name":"alice","template_name":"workspace","latest_build":{"status":"running"},"outdated":false}]'
  export STUB_CODER_WHOAMI='owner@example.test'
}

# write_psql_stub shadows the real psql inside the docker stub's exec
# passthrough. The mint's insert carries a key id this run generated; the stub
# echoes that id back so the CLI's RETURNING check passes without any database.
# STUB_PSQL_REPLY selects the failure shapes: "empty" (no account matches) and
# "mismatch" (the database answers something else); STUB_PSQL_RC makes the
# client fail.
write_psql_stub() {
  mkdir -p "${BATS_TEST_TMPDIR}/bin"
  cat >"${BATS_TEST_TMPDIR}/bin/psql" <<'PSQL'
#!/usr/bin/env bash
set -u
if [ -n "${STUB_LOG:-}" ]; then
  printf 'psql %s\n' "$*" >>"${STUB_LOG}/psql.log"
fi
sql=""
if [ "$#" -ge 1 ]; then
  sql="${@: -1}"
fi
if printf '%s' "${sql}" | grep -qF 'returning'; then
  case "${STUB_PSQL_REPLY:-echo}" in
    empty) ;;
    mismatch) printf 'deadbeefca' ;;
    *) printf '%s' "${sql}" | sed -nE "s/.*select '([0-9a-f]{10})',.*/\1/p" | head -1 ;;
  esac
fi
if [ "${STUB_PSQL_RC:-0}" != "0" ]; then
  printf 'psql: error: stub failure\n' >&2
fi
exit "${STUB_PSQL_RC:-0}"
PSQL
  chmod 755 "${BATS_TEST_TMPDIR}/bin/psql"
}

# write_coder_stub shadows the coder CLI inside the docker stub's exec
# passthrough: whoami, list and the mutating verbs answer from STUB_* knobs,
# and every call records whether CODER_SESSION_TOKEN arrived in the
# "<10 hex>-<22 hex>" shape the mint builds.
write_coder_stub() {
  mkdir -p "${BATS_TEST_TMPDIR}/bin"
  cat >"${BATS_TEST_TMPDIR}/bin/coder" <<'CODER'
#!/usr/bin/env bash
set -u
if [ -n "${STUB_LOG:-}" ]; then
  printf 'coder %s\n' "$*" >>"${STUB_LOG}/coder.log"
  if [[ "${CODER_SESSION_TOKEN:-}" =~ ^[0-9a-f]{10}-[0-9a-f]{22}$ ]]; then
    printf 'shaped\n' >>"${STUB_LOG}/token_env"
  else
    printf 'unshaped\n' >>"${STUB_LOG}/token_env"
  fi
fi
case "${1:-}" in
  whoami)
    if [ "${STUB_CODER_WHOAMI_RC:-0}" != "0" ]; then
      printf 'error: the session token was not accepted\n' >&2
      exit "${STUB_CODER_WHOAMI_RC}"
    fi
    printf '%s\n' "${STUB_CODER_WHOAMI:-owner@example.test}"
    ;;
  list)
    body="${STUB_CODER_LIST:-}"
    if [ -n "${body}" ]; then
      if [ -f "${body}" ]; then
        cat "${body}"
      else
        printf '%s\n' "${body}"
      fi
    fi
    exit "${STUB_CODER_LIST_RC:-0}"
    ;;
  *)
    if [ -n "${STUB_CODER_OUT:-}" ]; then
      printf '%s\n' "${STUB_CODER_OUT}"
    fi
    exit "${STUB_CODER_WRITE_RC:-0}"
    ;;
esac
CODER
  chmod 755 "${BATS_TEST_TMPDIR}/bin/coder"
}

# source_cli loads the whole script: the verbs call their helpers by name and
# the lib twin defines them, so loading one file at a time would leave the
# call chain unfinished.
source_cli() {
  # shellcheck source=/dev/null
  source "${SCRIPT}"
}

@test "workspace-ops: --help prints the verbs, the tiers and the exit codes" {
  run bash "${SCRIPT}" --help
  [ "${status}" = 0 ]
  [[ "${output}" == *"usage: bazelisk run //scripts:workspace-ops"* ]]
  [[ "${output}" == *"Verbs:"* ]]
  [[ "${output}" == *"delete WORKSPACE --yes"* ]]
  [[ "${output}" == *"Tiers:"* ]]
  [[ "${output}" == *"Exit codes: 0 = verb ran or dry run"* ]]
  [[ "${output}" == *'bash "$STACK_HOST_PATH/scripts/workspace-ops.sh" list'* ]]
}

@test "workspace-ops: an unknown subcommand exits 2" {
  run bash "${SCRIPT}" frobnicate
  [ "${status}" = 2 ]
  [[ "${output}" == *"unknown subcommand 'frobnicate'"* ]]
}

@test "workspace-ops: no verb exits 2" {
  run bash "${SCRIPT}"
  [ "${status}" = 2 ]
  [[ "${output}" == *"a verb is required"* ]]
}

@test "workspace-ops: an unknown option exits 2" {
  run bash "${SCRIPT}" --bogus list
  [ "${status}" = 2 ]
  [[ "${output}" == *"unknown option '--bogus'"* ]]
}

@test "workspace-ops: --as validates the username before anything runs" {
  run bash "${SCRIPT}" --as 'bad user' list
  [ "${status}" = 2 ]
  [[ "${output}" == *"--as wants a Coder username"* ]]
  run bash "${SCRIPT}" --as
  [ "${status}" = 2 ]
  [[ "${output}" == *"--as needs a username"* ]]
  [ ! -f "${STUB_LOG}/docker.log" ]
}

@test "workspace-ops: a bad AS_USER from the env never reaches the mint" {
  # parse_args only guards the --as argv word; an exported AS_USER skips it, so the
  # mint validates at its point of use and refuses before the insert.
  export AS_USER="bad'user"
  run bash "${SCRIPT}" list
  [ "${status}" = 1 ]
  [[ "${output}" == *"AS_USER wants a Coder username"* ]]
  [[ "${output}" == *"letters, digits, '.', '_', '@', '-'"* ]]
  # The mint never lands: no insert reaches psql, and the verb aborts before coder.
  if [ -f "${STUB_LOG}/psql.log" ]; then
    ! grep -qF 'insert into api_keys' "${STUB_LOG}/psql.log"
  fi
  [ ! -f "${STUB_LOG}/coder.log" ]
}

@test "workspace-ops: list prints every workspace the minted identity can see" {
  run bash "${SCRIPT}" list
  [ "${status}" = 0 ]
  [[ "${output}" == *"myrepo  [alice]  workspace  running"* ]]
  [[ "${output}" == *"ok: workspace list"* ]]
  [[ "${output}" == *"the access URL for a workspace lives in the host .env"* ]]
  # The mint ran: an insert scoped coder:all, and the row deleted on the way out.
  grep -qF 'insert into api_keys' "${STUB_LOG}/psql.log"
  grep -qF "'{coder:all}'" "${STUB_LOG}/psql.log"
  grep -qF 'returning id;' "${STUB_LOG}/psql.log"
  # The token name is unique per run (stack-workspace-ops-<pid>), so a concurrent
  # run's pre-clean cannot delete a live token this run still needs.
  [[ "$(stub_log_last psql)" =~ delete\ from\ api_keys\ where\ token_name\ =\ \'stack-workspace-ops-[0-9]+\' ]]
  # The coder CLI saw the minted token through the environment, never argv.
  [[ "$(stub_log_last coder)" == "coder list --output json" ]]
  [ "$(grep -c '^shaped$' "${STUB_LOG}/token_env")" -ge 1 ]
  [ "$(grep -c '^unshaped$' "${STUB_LOG}/token_env")" = 0 ]
}

@test "workspace-ops: list with zero workspaces says so" {
  export STUB_CODER_LIST=''
  run bash "${SCRIPT}" list
  [ "${status}" = 0 ]
  [[ "${output}" == *"no workspaces are visible to the minted identity"* ]]
  [[ "${output}" == *"create one with: create <name>"* ]]
  [[ "${output}" == *"ok: 0 workspaces"* ]]
}

@test "workspace-ops: list marks an outdated workspace" {
  export STUB_CODER_LIST='[{"name":"oldrepo","owner_name":"alice","template_name":"workspace","latest_build":{"status":"stopped"},"outdated":true},{"name":"myrepo","owner_name":"alice","template_name":"workspace","latest_build":{"status":"running"},"outdated":false}]'
  run bash "${SCRIPT}" list
  [ "${status}" = 0 ]
  [[ "${output}" == *"oldrepo  [alice]  workspace  stopped  (outdated)"* ]]
  [[ "${output}" == *"myrepo  [alice]  workspace  running"* ]]
}

@test "workspace-ops: list --json keeps stdout to a bare array" {
  run --separate-stderr bash "${SCRIPT}" --json list
  [ "${status}" = 0 ]
  printf '%s' "${output}" >"${SCRATCH}/list.json"
  python3 - "${SCRATCH}/list.json" <<'PY'
import json, sys
rows = json.load(open(sys.argv[1]))
assert len(rows) == 1, rows
row = rows[0]
assert row["name"] == "myrepo", row
assert row["owner"] == "alice", row
assert row["template"] == "workspace", row
assert row["status"] == "running", row
assert row["outdated"] is False, row
assert row["urls"] == [], row
PY
  [[ "${stderr}" == *"ok: workspace list"* ]]
}

@test "workspace-ops: show prints one workspace" {
  run bash "${SCRIPT}" show myrepo
  [ "${status}" = 0 ]
  [[ "${output}" == *"name:     myrepo"* ]]
  [[ "${output}" == *"owner:    alice"* ]]
  [[ "${output}" == *"template: workspace"* ]]
  [[ "${output}" == *"status:   running"* ]]
  [[ "${output}" == *"outdated: false"* ]]
  [[ "${output}" == *"ok: show myrepo"* ]]
}

@test "workspace-ops: show resolves the owner/name pair" {
  run bash "${SCRIPT}" show alice/myrepo
  [ "${status}" = 0 ]
  [[ "${output}" == *"ok: show alice/myrepo"* ]]
}

@test "workspace-ops: show of a missing workspace exits 1" {
  run bash "${SCRIPT}" show nosuch
  [ "${status}" = 1 ]
  [[ "${output}" == *"no workspace named 'nosuch' is visible to the minted identity"* ]]
  [[ "${output}" == *"run 'list' for what is visible"* ]]
}

@test "workspace-ops: show without a name exits 2" {
  run bash "${SCRIPT}" show
  [ "${status}" = 2 ]
  [[ "${output}" == *"show needs a workspace name"* ]]
}

@test "workspace-ops: show --json keeps stdout to a bare object" {
  run --separate-stderr bash "${SCRIPT}" --json show myrepo
  [ "${status}" = 0 ]
  printf '%s' "${output}" >"${SCRATCH}/show.json"
  python3 - "${SCRATCH}/show.json" <<'PY'
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc["name"] == "myrepo", doc
assert doc["owner"] == "alice", doc
assert doc["urls"] == [], doc
PY
}

@test "workspace-ops: create drives coder create inside the container" {
  export STUB_CODER_OUT='build queued in the background'
  run bash "${SCRIPT}" create --template devcontainer --param k=v myrepo
  [ "${status}" = 0 ]
  [[ "${output}" == *"build queued in the background"* ]]
  [[ "${output}" == *"ok: created myrepo"* ]]
  [[ "$(stub_log_last coder)" == *"create -t devcontainer --parameter k=v --use-parameter-defaults --yes --no-wait myrepo"* ]]
  [ "$(grep -c '^shaped$' "${STUB_LOG}/token_env")" -ge 1 ]
}

@test "workspace-ops: a failed create exits 1" {
  export STUB_CODER_WRITE_RC=1
  run bash "${SCRIPT}" create myrepo
  [ "${status}" = 1 ]
  [[ "${output}" == *"coder create failed (exit 1)"* ]]
}

@test "workspace-ops: create rejects bad arguments with 2" {
  run bash "${SCRIPT}" create 9bad
  [ "${status}" = 2 ]
  [[ "${output}" == *"must start with a letter"* ]]
  run bash "${SCRIPT}" create one two
  [ "${status}" = 2 ]
  [[ "${output}" == *"create takes one workspace name"* ]]
  run bash "${SCRIPT}" create --param novalue myrepo
  [ "${status}" = 2 ]
  [[ "${output}" == *"--param wants k=v"* ]]
  run bash "${SCRIPT}" create --param 'bad key=v' myrepo
  [ "${status}" = 2 ]
  [[ "${output}" == *"--param key must be letters, digits"* ]]
  run bash "${SCRIPT}" create --bogus myrepo
  [ "${status}" = 2 ]
  [[ "${output}" == *"create does not take '--bogus'"* ]]
  run bash "${SCRIPT}" create
  [ "${status}" = 2 ]
  [[ "${output}" == *"create needs a workspace name"* ]]
}

@test "workspace-ops: create --dry-run prints the plan and changes nothing" {
  run bash "${SCRIPT}" --dry-run create --template devcontainer --param k=v myrepo
  [ "${status}" = 0 ]
  [[ "${output}" == *"dry run: would mint a stack-workspace-ops-"*[0-9]*" session token (10 min, identity <site owner>) and run:"* ]]
  [[ "${output}" == *"coder create -t devcontainer --parameter k=v --use-parameter-defaults --yes --no-wait myrepo"* ]]
  [[ "${output}" == *"ok: dry run: nothing created"* ]]
  # The probes ran (the daemon is real to the plan), nothing was minted or run.
  [ -f "${STUB_LOG}/docker.log" ]
  [ ! -f "${STUB_LOG}/coder.log" ]
  [ ! -f "${STUB_LOG}/psql.log" ]
}

@test "workspace-ops: start and stop drive the coder CLI" {
  run bash "${SCRIPT}" start myrepo
  [ "${status}" = 0 ]
  [[ "${output}" == *"ok: started myrepo"* ]]
  [[ "$(stub_log_last coder)" == "coder start myrepo --yes --no-wait" ]]
  run bash "${SCRIPT}" stop myrepo
  [ "${status}" = 0 ]
  [[ "${output}" == *"ok: stopped myrepo"* ]]
  [[ "$(stub_log_last coder)" == "coder stop myrepo --yes" ]]
}

@test "workspace-ops: start --dry-run and stop --dry-run change nothing" {
  run bash "${SCRIPT}" --dry-run start myrepo
  [ "${status}" = 0 ]
  [[ "${output}" == *"coder start myrepo --yes --no-wait"* ]]
  [[ "${output}" == *"dry run: nothing started"* ]]
  [ ! -f "${STUB_LOG}/coder.log" ]
  [ ! -f "${STUB_LOG}/psql.log" ]
  run bash "${SCRIPT}" --dry-run stop myrepo
  [ "${status}" = 0 ]
  [[ "${output}" == *"coder stop myrepo --yes"* ]]
  [[ "${output}" == *"dry run: nothing stopped"* ]]
  [ ! -f "${STUB_LOG}/coder.log" ]
  [ ! -f "${STUB_LOG}/psql.log" ]
}

@test "workspace-ops: start and stop without a name exit 2" {
  run bash "${SCRIPT}" start
  [ "${status}" = 2 ]
  [[ "${output}" == *"start needs a workspace name"* ]]
  run bash "${SCRIPT}" stop
  [ "${status}" = 2 ]
  [[ "${output}" == *"stop needs a workspace name"* ]]
}

@test "workspace-ops: a failed stop exits 1" {
  export STUB_CODER_WRITE_RC=1
  run bash "${SCRIPT}" stop myrepo
  [ "${status}" = 1 ]
  [[ "${output}" == *"coder stop failed (exit 1)"* ]]
}

@test "workspace-ops: delete without --yes refuses with 2 and touches nothing" {
  run bash "${SCRIPT}" delete myrepo
  [ "${status}" = 2 ]
  [[ "${output}" == *"delete needs --yes to confirm"* ]]
  [[ "${output}" == *"cannot be undone"* ]]
  [ ! -f "${STUB_LOG}/docker.log" ]
  [ ! -f "${STUB_LOG}/coder.log" ]
  [ ! -f "${STUB_LOG}/psql.log" ]
}

@test "workspace-ops: delete --yes names the blast radius and runs" {
  run bash "${SCRIPT}" delete myrepo --yes
  [ "${status}" = 0 ]
  [[ "${output}" == *"this will run:"* ]]
  [[ "${output}" == *"coder delete myrepo --yes"* ]]
  [[ "${output}" == *"blast radius"* ]]
  [[ "${output}" == *"cannot be undone"* ]]
  [[ "${output}" == *"ok: deleted myrepo"* ]]
  [[ "$(stub_log_last coder)" == "coder delete myrepo --yes" ]]
}

@test "workspace-ops: delete rejects bad arguments with 2" {
  run bash "${SCRIPT}" delete one two
  [ "${status}" = 2 ]
  [[ "${output}" == *"delete takes one workspace name"* ]]
  run bash "${SCRIPT}" delete --bogus
  [ "${status}" = 2 ]
  [[ "${output}" == *"delete does not take '--bogus'"* ]]
  run bash "${SCRIPT}" delete --yes
  [ "${status}" = 2 ]
  [[ "${output}" == *"delete needs a workspace name"* ]]
}

@test "workspace-ops: delete --dry-run prints the plan and changes nothing" {
  run bash "${SCRIPT}" --dry-run delete myrepo --yes
  [ "${status}" = 0 ]
  [[ "${output}" == *"this will run:"* ]]
  [[ "${output}" == *"cannot be undone"* ]]
  [[ "${output}" == *"ok: dry run: nothing deleted"* ]]
  [ -f "${STUB_LOG}/docker.log" ]
  [ ! -f "${STUB_LOG}/coder.log" ]
  [ ! -f "${STUB_LOG}/psql.log" ]
}

@test "workspace-ops: --json keeps the state verbs' stdout to the one object" {
  export STUB_CODER_OUT='build queued in the background'
  run --separate-stderr bash "${SCRIPT}" --json create myrepo
  [ "${status}" = 0 ]
  printf '%s' "${output}" >"${SCRATCH}/create.json"
  python3 - "${SCRATCH}/create.json" <<'PY'
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc == {"verb": "create", "name": "myrepo", "ok": True}, doc
PY
  [[ "${stderr}" == *"build queued in the background"* ]]
  run --separate-stderr bash "${SCRIPT}" --json start myrepo
  [ "${status}" = 0 ]
  printf '%s' "${output}" >"${SCRATCH}/start.json"
  python3 - "${SCRATCH}/start.json" <<'PY'
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc == {"verb": "start", "name": "myrepo", "ok": True}, doc
PY
  run --separate-stderr bash "${SCRIPT}" --json stop myrepo
  [ "${status}" = 0 ]
  printf '%s' "${output}" >"${SCRATCH}/stop.json"
  python3 - "${SCRATCH}/stop.json" <<'PY'
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc == {"verb": "stop", "name": "myrepo", "ok": True}, doc
PY
  run --separate-stderr bash "${SCRIPT}" --json delete myrepo --yes
  [ "${status}" = 0 ]
  printf '%s' "${output}" >"${SCRATCH}/delete.json"
  python3 - "${SCRATCH}/delete.json" <<'PY'
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc == {"verb": "delete", "name": "myrepo", "ok": True}, doc
PY
}

@test "workspace-ops: the exit-code contract spans 0, 1, 2 and 5" {
  run bash "${SCRIPT}" list
  [ "${status}" = 0 ]
  run bash "${SCRIPT}" show nosuch
  [ "${status}" = 1 ]
  run bash "${SCRIPT}" frobnicate
  [ "${status}" = 2 ]
  export STUB_DOCKER_RC=1
  run bash "${SCRIPT}" list
  [ "${status}" = 5 ]
}

@test "workspace-ops: a daemon that does not answer exits 5" {
  export STUB_DOCKER_RC=1
  run bash "${SCRIPT}" list
  [ "${status}" = 5 ]
  [[ "${output}" == *"the Docker daemon does not answer"* ]]
}

@test "workspace-ops: an unqueryable stack exits 5" {
  export STUB_COMPOSE_PS_RC=1
  run bash "${SCRIPT}" list
  [ "${status}" = 5 ]
  [[ "${output}" == *"could not query the stack"* ]]
}

@test "workspace-ops: a missing coder or db service exits 1" {
  export STUB_COMPOSE_PS='db|db-xyz'
  run bash "${SCRIPT}" list
  [ "${status}" = 1 ]
  [[ "${output}" == *"the coder service is not running"* ]]
  export STUB_COMPOSE_PS='coder|coder-abc'
  run bash "${SCRIPT}" list
  [ "${status}" = 1 ]
  [[ "${output}" == *"the db service is not running"* ]]
}

@test "workspace-ops: an unreadable workspace list exits 1" {
  export STUB_CODER_LIST_RC=1
  run bash "${SCRIPT}" list
  [ "${status}" = 1 ]
  [[ "${output}" == *"coder list failed (exit 1)"* ]]
  unset STUB_CODER_LIST_RC
  export STUB_CODER_LIST='not-json'
  run bash "${SCRIPT}" list
  [ "${status}" = 1 ]
  [[ "${output}" == *"could not parse the workspace list that coder returned"* ]]
}

@test "workspace-ops: a mint that cannot land exits 1 and says why" {
  export STUB_PSQL_RC=1
  run bash "${SCRIPT}" list
  [ "${status}" = 1 ]
  [[ "${output}" == *"could not clean up in db"* ]]
  export STUB_PSQL_RC=0
  export STUB_PSQL_REPLY=empty
  run bash "${SCRIPT}" list
  [ "${status}" = 1 ]
  [[ "${output}" == *"no active Coder account with the site owner role"* ]]
  export STUB_PSQL_REPLY=mismatch
  run bash "${SCRIPT}" list
  [ "${status}" = 1 ]
  [[ "${output}" == *"could not mint a session token in coder.api_keys"* ]]
}

@test "workspace-ops: --as mints the token as the named account" {
  run bash "${SCRIPT}" --as alice list
  [ "${status}" = 0 ]
  grep -qF "username = 'alice'" "${STUB_LOG}/psql.log"
  export STUB_PSQL_REPLY=empty
  run bash "${SCRIPT}" --as alice list
  [ "${status}" = 1 ]
  [[ "${output}" == *"alice is not an active human Coder account"* ]]
}

@test "workspace-ops: auth-check proves the minted token" {
  run bash "${SCRIPT}" auth-check
  [ "${status}" = 0 ]
  [[ "${output}" == *"the minted token is accepted"* ]]
  [[ "${output}" == *"owner@example.test"* ]]
  run bash "${SCRIPT}" auth-check myrepo
  [ "${status}" = 0 ]
  [[ "${output}" == *"workspace myrepo is visible: alice/myrepo on workspace, status running"* ]]
  run bash "${SCRIPT}" auth-check nosuch
  [ "${status}" = 1 ]
  [[ "${output}" == *"the token is accepted but no workspace named 'nosuch' is visible to it"* ]]
  export STUB_CODER_WHOAMI_RC=1
  run bash "${SCRIPT}" auth-check
  [ "${status}" = 1 ]
  [[ "${output}" == *"the minted token was rejected by http://127.0.0.1:3000"* ]]
}

@test "workspace-ops: auth-check --json keeps stdout to the one object" {
  run --separate-stderr bash "${SCRIPT}" --json auth-check
  [ "${status}" = 0 ]
  printf '%s' "${output}" >"${SCRATCH}/auth.json"
  python3 - "${SCRATCH}/auth.json" <<'PY'
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc == {"ok": True, "identity": "owner@example.test", "workspace": None}, doc
PY
}

@test "workspace-ops: json_string and row_json render exact documents" {
  source_cli
  [ "$(workspace_ops_json_string $'tab\there')" = '"tab here"' ]
  [ "$(workspace_ops_json_string 'back\slash')" = '"back\\slash"' ]
  [ "$(workspace_ops_json_string 'quote"here')" = '"quote\"here"' ]
  local line=$'myrepo\talice\tworkspace\trunning\tfalse'
  [ "$(workspace_ops_row_json "${line}")" = '{"name":"myrepo","owner":"alice","template":"workspace","status":"running","outdated":false,"urls":[]}' ]
  # An out-of-vocabulary outdated flag falls back to false.
  line=$'old\tbob\tt\tstopped\tmaybe'
  [ "$(workspace_ops_row_json "${line}")" = '{"name":"old","owner":"bob","template":"t","status":"stopped","outdated":false,"urls":[]}' ]
}

@test "workspace-ops: find_row matches whole fields and owner/name pairs" {
  source_cli
  WORKSPACE_OPS_ROWS=$'myrepo\talice\tworkspace\trunning\tfalse\napi\tbob\tt\tstopped\ttrue'
  [ "$(workspace_ops_find_row myrepo)" = $'myrepo\talice\tworkspace\trunning\tfalse' ]
  [ "$(workspace_ops_find_row alice/myrepo)" = $'myrepo\talice\tworkspace\trunning\tfalse' ]
  [ "$(workspace_ops_find_row api)" = $'api\tbob\tt\tstopped\ttrue' ]
  if workspace_ops_find_row ap; then
    printf 'a prefix must not resolve\n' >&2
    return 1
  fi
  if workspace_ops_find_row alice/api; then
    printf 'a wrong owner pair must not resolve\n' >&2
    return 1
  fi
  if workspace_ops_find_row nosuch; then
    printf 'a missing workspace must answer 1\n' >&2
    return 1
  fi
}

@test "workspace-ops: cleanup_token deletes the row and never fails the caller" {
  source_cli
  # psql_sql refuses to exec at nothing: the db container must be resolved first.
  DB_CONTAINER=db-xyz
  workspace_ops_cleanup_token
  # Sourced in this shell, so TOKEN_NAME carries this shell's PID exactly.
  [[ "$(stub_log_last psql)" == *"delete from api_keys where token_name = 'stack-workspace-ops-$$'"* ]]
  export STUB_PSQL_RC=1
  local rc=0
  workspace_ops_cleanup_token || rc=$?
  [ "${rc}" = 0 ]
}

@test "workspace-ops: daemon_check answers the daemon, the DinD note and 5" {
  source_cli
  workspace_ops_daemon_check
  export CODER_WORKSPACE_ID=ws-1
  local out rc=0
  out="$(workspace_ops_daemon_check 2>&1)" || rc=$?
  [ "${rc}" = 0 ]
  [[ "${out}" == *"DinD sidecar"* ]]
  unset CODER_WORKSPACE_ID
  export STUB_DOCKER_RC=1
  rc=0
  workspace_ops_daemon_check || rc=$?
  [ "${rc}" = 5 ]
}

@test "workspace-ops: resolve_containers finds both services and names the missing one" {
  source_cli
  workspace_ops_resolve_containers
  [ "${CODER_CONTAINER}" = coder-abc ]
  [ "${DB_CONTAINER}" = db-xyz ]
  local rc=0 out
  export STUB_COMPOSE_PS='db|db-xyz'
  out="$(workspace_ops_resolve_containers 2>&1)" || rc=$?
  [ "${rc}" = 1 ]
  [[ "${out}" == *"the coder service is not running"* ]]
  export STUB_COMPOSE_PS='coder|coder-abc'
  rc=0
  out="$(workspace_ops_resolve_containers 2>&1)" || rc=$?
  [ "${rc}" = 1 ]
  [[ "${out}" == *"the db service is not running"* ]]
  export STUB_COMPOSE_PS_RC=1
  rc=0
  out="$(workspace_ops_resolve_containers 2>&1)" || rc=$?
  [ "${rc}" = 5 ]
  [[ "${out}" == *"could not query the stack"* ]]
}

@test "workspace-ops: fetch_rows parses the list and reports unreadable ones" {
  source_cli
  CODER_CONTAINER=coder-abc
  DB_CONTAINER=db-xyz
  workspace_ops_fetch_rows
  [ "${WORKSPACE_OPS_ROWS}" = $'myrepo\talice\tworkspace\trunning\tfalse' ]
  local rc=0
  export STUB_CODER_LIST_RC=1
  workspace_ops_fetch_rows || rc=$?
  [ "${rc}" = 1 ]
  unset STUB_CODER_LIST_RC
  export STUB_CODER_LIST='not-json'
  rc=0
  workspace_ops_fetch_rows || rc=$?
  [ "${rc}" = 1 ]
  export STUB_CODER_LIST=''
  rc=0
  workspace_ops_fetch_rows || rc=$?
  [ "${rc}" = 0 ]
  [ -z "${WORKSPACE_OPS_ROWS}" ]
}

@test "workspace-ops: coder_run streams to stdout, or to stderr under --json" {
  source_cli
  CODER_CONTAINER=coder-abc
  [ "$(workspace_ops_coder_run whoami)" = 'owner@example.test' ]
  export JSON_MODE=1
  run --separate-stderr workspace_ops_coder_run whoami
  [ "${status}" = 0 ]
  [ -z "${output}" ]
  [[ "${stderr}" == *"owner@example.test"* ]]
  unset JSON_MODE
  export STUB_CODER_WHOAMI_RC=2
  local rc=0
  workspace_ops_coder_run whoami || rc=$?
  [ "${rc}" = 2 ]
}

@test "workspace-ops: mint_token builds the session token and logs the insert" {
  source_cli
  DB_CONTAINER=db-xyz
  workspace_ops_mint_token
  [[ "${session_token}" =~ ^[0-9a-f]{10}-[0-9a-f]{22}$ ]]
  grep -qF 'insert into api_keys' "${STUB_LOG}/psql.log"
  grep -qF "'{coder:all}'" "${STUB_LOG}/psql.log"
  grep -qF 'returning id;' "${STUB_LOG}/psql.log"
}

@test "workspace-ops: every verb is callable directly and keeps its exit contract" {
  source_cli
  export STUB_CODER_OUT='build queued in the background'
  run workspace_ops_verb_list
  [ "${status}" = 0 ]
  [[ "${output}" == *"myrepo  [alice]  workspace  running"* ]]
  run workspace_ops_verb_show myrepo
  [ "${status}" = 0 ]
  run workspace_ops_verb_show
  [ "${status}" = 2 ]
  [[ "${output}" == *"show needs a workspace name"* ]]
  run workspace_ops_verb_show nosuch
  [ "${status}" = 1 ]
  run workspace_ops_verb_create myrepo
  [ "${status}" = 0 ]
  [[ "${output}" == *"build queued in the background"* ]]
  run workspace_ops_verb_start myrepo
  [ "${status}" = 0 ]
  run workspace_ops_verb_start
  [ "${status}" = 2 ]
  run workspace_ops_verb_stop myrepo
  [ "${status}" = 0 ]
  run workspace_ops_verb_stop
  [ "${status}" = 2 ]
  run workspace_ops_verb_delete myrepo
  [ "${status}" = 2 ]
  [[ "${output}" == *"delete needs --yes to confirm"* ]]
  run workspace_ops_verb_delete
  [ "${status}" = 2 ]
  run workspace_ops_verb_delete myrepo --yes
  [ "${status}" = 0 ]
  [[ "${output}" == *"ok: deleted myrepo"* ]]
  run workspace_ops_verb_auth_check
  [ "${status}" = 0 ]
  run workspace_ops_verb_auth_check myrepo
  [ "${status}" = 0 ]
  run workspace_ops_verb_auth_check nosuch
  [ "${status}" = 1 ]
  [ "$(grep -c '^shaped$' "${STUB_LOG}/token_env")" -ge 6 ]
}
