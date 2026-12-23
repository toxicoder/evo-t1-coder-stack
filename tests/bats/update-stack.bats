#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## update-stack.bats - hermetic coverage for scripts/update-stack.sh
#
# What this suite pins is the deploy contract, because that is the whole reason
# the target exists:
#
#   - the ORDER. The env reconcile lands before the template push (the templates
#     read their wiring out of the live .env), the env reconcile lands before the
#     containers are recreated (compose interpolates ${VAR} at parse time), and
#     the workspace reseed lands last, from the tree now deployed;
#   - the restart decision. A payload edit under litellm/, homepage/, searxng/
#     or hermes/ restarts exactly the services that mount it, because
#     `compose up -d` sees no config delta and would keep the old process; a
#     proxy/ edit instead recreates the router's services (`up -d
#     --force-recreate`), because the mounted conf is one file the renderer
#     replaces with mv -f, and a restart would leave the container on the old
#     inode; a change to docker-compose.yml or an env file stops the project
#     first, since `up -d` never removes an orphan; a docs-only pull restarts
#     nothing;
#   - the refusals. A dirty tree, a detached HEAD, and an unknown --stack value
#     stop the run before anything touches the network or a container.
#
# The siblings the script shells out to are replaced by recording fakes, so a
# green run proves which scripts ran with which argv. git is replaced by a shim
# whose answers a test sets (the shared tool_stubs/git cannot tell
# `rev-parse --abbrev-ref HEAD` from `rev-parse HEAD`, which is the one thing
# this script decides on), and docker resolves to tests/bats/tool_stubs/.
#
# Usage: bazelisk test //tests:bats_update_stack_test   (from any cwd)
#
# Safety: stub only. No daemon, no remote, no network, no volume.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
SCRIPT=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  SCRIPT="${REPO_ROOT}/scripts/update-stack.sh"
  if [ ! -f "${SCRIPT}" ]; then
    skip "scripts/update-stack.sh is not in the tree"
  fi
  use_stubs docker git
  export STUB_DOCKER_EXEC_RUN=0
  # The script warns when it sees a workspace vantage; these tests are not one.
  unset CODER_WORKSPACE_ID
  export SIBLING_LOG="${BATS_TEST_TMPDIR?}/siblings.log"
  : >"${SIBLING_LOG}"
}

# fake_root - print a throwaway checkout holding the script under test, the real
# scripts/lib/ it sources, the docker-compose.yml marker resolve_checkout
# proves, and recording fakes for every sibling it shells out to.
fake_root() {
  local root="${BATS_TEST_TMPDIR?}/root"
  local sibling
  mkdir -p "${root}/scripts/lib"
  : >"${root}/.env"
  : >"${root}/docker-compose.yml"
  cp "${SCRIPT}" "${root}/scripts/update-stack.sh"
  cp "${REPO_ROOT}/scripts/lib/"*.sh "${root}/scripts/lib/"
  for sibling in setup-host update-configs push-template refresh-configs \
    prod-stack dev-stack; do
    cat >"${root}/scripts/${sibling}.sh" <<EOF
#!/usr/bin/env bash
printf '%s | %s\n' '${sibling}' "\$*" >>"${SIBLING_LOG}"
exit 0
EOF
  done
  printf '%s' "${root}"
}

# git_shim - replace the git stub with one whose answers a test chooses. HEAD
# answers STUB_HEAD_BEFORE on its first call and STUB_HEAD_AFTER on every call
# after it, which is how a test makes a pull look like a pull.
git_shim() {
  cat >"${BATS_TEST_TMPDIR?}/bin/git" <<'SHIM'
#!/usr/bin/env bash
set -u
counter="${BATS_TEST_TMPDIR?}/head.count"
printf 'git %s\n' "$*" >>"${STUB_LOG}/git.log"
if [ "$#" -ge 3 ] && [ "$1" = "-C" ]; then shift 2; fi
case "${1:-}" in
  status)
    printf '%s\n' "${STUB_STATUS_OUT:-}" | grep -v '^$' || true
    ;;
  rev-parse)
    shift
    case "$*" in
      *--abbrev-ref*) printf '%s\n' "${STUB_BRANCH:-main}" ;;
      *)
        if [ -f "${counter}" ]; then
          printf '%s\n' "${STUB_HEAD_AFTER:-after1234567}"
        else
          printf 'x\n' >"${counter}"
          printf '%s\n' "${STUB_HEAD_BEFORE:-before1234567}"
        fi
        ;;
    esac
    ;;
  diff)
    printf '%s\n' "${STUB_DIFF_OUT:-}" | grep -v '^$' || true
    ;;
  pull)
    printf '%s\n' "${STUB_PULL_OUT:-Updating before1..after1}"
    exit "${STUB_PULL_RC:-0}"
    ;;
  checkout) exit "${STUB_CHECKOUT_RC:-0}" ;;
esac
exit 0
SHIM
  chmod 755 "${BATS_TEST_TMPDIR?}/bin/git"
}

# run_cli [env assignments...] -- run the CLI with every Bazel candidate cleared
# so the root it resolves is the fake one, and with no inherited re-exec state.
run_cli() {
  local -a extra=() argv=()
  while [ "$#" -gt 0 ]; do
    # An assignment is anything that starts with a name and an =; no flag or
    # flag value this CLI takes has an = in it.
    if [[ "$1" == [A-Za-z_][A-Za-z0-9_]*=* ]]; then
      extra+=("$1")
    else
      argv+=("$1")
    fi
    shift
  done
  run --separate-stderr env -C "${BATS_TEST_TMPDIR?}" REPO_ROOT= \
    BUILD_WORKSPACE_DIRECTORY= GITHUB_WORKSPACE= \
    EVO_T1_UPDATE_STACK_REEXEC= EVO_T1_UPDATE_STACK_CHANGED= \
    ${extra[@]+"${extra[@]}"} \
    bash "${ROOT_FAKE}/scripts/update-stack.sh" ${argv[@]+"${argv[@]}"}
}

ROOT_FAKE=""

# prepare [git-answers...] - build the fake checkout and the git shim, and export
# any STUB_* answers a test needs.
prepare() {
  ROOT_FAKE="$(fake_root)"
  git_shim
  while [ "$#" -gt 0 ]; do
    export "$1"
    shift
  done
}

# ── Pure decisions ───────────────────────────────────────────────────────────

load_fn() {
  # The functions under test report through the common.sh helpers, which the
  # production script sources; load one function and source the helpers it calls.
  # shellcheck source=/dev/null
  source "${REPO_ROOT}/scripts/lib/common.sh"
  load_shell_function "${REPO_ROOT}/$1" "$2"
}

@test "stack_project names the compose project of each flavour" {
  load_fn scripts/update-stack.sh stack_project
  STACK_FLAVOUR=prod
  assert_eq "prod project" "evo-t1-prod" "$(stack_project)"
  STACK_FLAVOUR=dev
  assert_eq "dev project" "evo-t1-dev" "$(stack_project)"
}

@test "stack_env_file gives only the dev project its own env file" {
  load_fn scripts/update-stack.sh stack_env_file
  ROOT_DIR="${BATS_TEST_TMPDIR?}"
  STACK_FLAVOUR=prod
  assert_eq "prod reads the compose .env" "" "$(stack_env_file)"
  : >"${ROOT_DIR}/dev-stack.env"
  STACK_FLAVOUR=dev
  assert_eq "dev takes dev-stack.env" "${ROOT_DIR}/dev-stack.env" "$(stack_env_file)"
  rm -f "${ROOT_DIR}/dev-stack.env"
  assert_eq "no file, no env-file arg" "" "$(stack_env_file)"
}

@test "services_for_path maps each payload directory to its own services" {
  load_fn scripts/update-stack.sh services_for_path
  assert_eq "litellm config" "litellm" "$(services_for_path litellm/config.yaml)"
  assert_eq "searxng settings" "searxng" "$(services_for_path searxng/settings.yml)"
  assert_eq "homepage yaml" "homepage" "$(services_for_path homepage/config/services.yaml)"
  assert_eq "proxy vhost" "router homepage-proxy" "$(services_for_path proxy/homepage.conf)"
  assert_eq "hermes payload" "hermes" "$(services_for_path hermes/config.yaml)"
  # The router and the homepage proxy both terminate TLS, and coder holds its
  # own copy of the cert, so a cert change reaches three services.
  assert_eq "certs" "router homepage-proxy coder" "$(services_for_path proxy/certs/coder.crt)"
  assert_eq "docs reach nothing" "" "$(services_for_path README.md)"
  assert_eq "scripts reach nothing" "" "$(services_for_path scripts/update-stack.sh)"
}

@test "services_to_restart collapses a pull's paths into one unique service list" {
  load_fn scripts/update-stack.sh services_for_path
  load_fn scripts/update-stack.sh services_to_restart
  CHANGED_PATHS=$'litellm/config.yaml\nlitellm/models.yml\nREADME.md'
  assert_eq "one service twice is one service" "litellm" "$(services_to_restart)"
  CHANGED_PATHS=$'homepage/config/settings.yaml\nREADME.md'
  assert_eq "first order wins" "homepage" "$(services_to_restart)"
  CHANGED_PATHS=""
  assert_eq "nothing changed" "" "$(services_to_restart)"
}

@test "services_to_restart skips the services a proxy/ path maps to" {
  # refresh_router_conf force-recreates the router's services itself, so a
  # restart of them would be a second, weaker verb on the same containers.
  load_fn scripts/update-stack.sh services_for_path
  load_fn scripts/update-stack.sh services_to_restart
  CHANGED_PATHS=$'proxy/router.conf\nproxy/homepage.conf'
  assert_eq "proxy paths map to nothing" "" "$(services_to_restart)"
  CHANGED_PATHS=$'proxy/certs/coder.crt\nlitellm/config.yaml'
  assert_eq "a cert path adds nothing to the rest" "litellm" "$(services_to_restart)"
  CHANGED_PATHS=$'proxy/router.conf\nhomepage/config/settings.yaml'
  assert_eq "only the non-proxy service survives" "homepage" "$(services_to_restart)"
}

@test "changed_paths_match reports what the pull actually touched" {
  load_fn scripts/update-stack.sh changed_paths_match
  CHANGED_PATHS=$'docker-compose.yml\ndocs/index.md'
  changed_paths_match 'docker-compose.yml'
  changed_paths_match 'docs/*'
  ! changed_paths_match 'litellm/*'
  CHANGED_PATHS=""
  ! changed_paths_match 'docker-compose.yml'
}

@test "compose_cli falls back to docker-compose when docker has no compose plugin" {
  load_fn scripts/update-stack.sh compose_cli
  printf '#!/usr/bin/env bash\nexit 0\n' >"${BATS_TEST_TMPDIR?}/bin/docker-compose"
  chmod 755 "${BATS_TEST_TMPDIR?}/bin/docker-compose"
  docker() { return 1; }
  assert_eq "fallback" "docker-compose" "$(compose_cli)"
  docker() { return 0; }
  assert_eq "plugin" "docker compose" "$(compose_cli)"
}

@test "stack_compose stops in a dry run without calling compose" {
  load_fn scripts/update-stack.sh stack_compose
  ROOT_DIR="${BATS_TEST_TMPDIR?}"
  STACK_FLAVOUR=prod
  DRY_RUN=1
  local out
  out="$(stack_compose restart litellm)"
  assert_eq "no compose in a dry run" "" "$(stub_log docker)"
  assert_match "plans the call" 'would run compose restart litellm' "${out}"
}

@test "run_sibling reports a missing script and returns 1" {
  load_fn scripts/update-stack.sh run_sibling
  ROOT_DIR="${BATS_TEST_TMPDIR?}"
  DRY_RUN=0
  local rc=0
  run_sibling "nothing" "scripts/nope.sh" || rc=$?
  assert_eq "missing sibling fails the step" "1" "${rc}"
}

@test "run_sibling runs a sibling, counts it, and passes its argv through" {
  load_fn scripts/update-stack.sh run_sibling
  ROOT_DIR="${BATS_TEST_TMPDIR?}"
  DRY_RUN=0
  local argv="${BATS_TEST_TMPDIR?}/sibling-argv"
  mkdir -p "${ROOT_DIR}/scripts"
  cat >"${ROOT_DIR}/scripts/echo-sibling.sh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >"${argv}"
EOF
  local rc=0
  run_sibling "echo" "scripts/echo-sibling.sh" --apply --wait 5 || rc=$?
  assert_eq "sibling ran" "0" "${rc}"
  assert_eq "argv forwarded" "--apply --wait 5" "$(cat "${argv}")"
}

@test "recreate_needed asks for a stop only for compose and env files" {
  load_fn scripts/update-stack.sh changed_paths_match
  load_fn scripts/update-stack.sh recreate_needed
  CHANGED_PATHS='docker-compose.yml'
  recreate_needed
  CHANGED_PATHS='.env'
  recreate_needed
  CHANGED_PATHS='dev-stack.env'
  recreate_needed
  CHANGED_PATHS=$'litellm/config.yaml\nREADME.md'
  ! recreate_needed
  CHANGED_PATHS='proxy/router.conf'
  ! recreate_needed
}

@test "current_branch and head_revision read the tree git reports" {
  load_fn scripts/update-stack.sh current_branch
  load_fn scripts/update-stack.sh head_revision
  ROOT_FAKE="$(fake_root)"
  git_shim
  ROOT_DIR="${ROOT_FAKE}"
  export STUB_BRANCH='main' STUB_HEAD_BEFORE='deadbeef1234' STUB_LOG="${STUB_LOG}"
  assert_eq "branch" "main" "$(current_branch)"
  assert_eq "revision" "deadbeef1234" "$(head_revision)"
  export STUB_BRANCH='HEAD'
  assert_eq "detached prints no branch" "" "$(current_branch)"
}

@test "refuse_unsafe_checkout stops on a dirty tree and a detached HEAD" {
  load_fn scripts/update-stack.sh current_branch
  load_fn scripts/update-stack.sh refuse_unsafe_checkout
  ROOT_FAKE="$(fake_root)"
  git_shim
  ROOT_DIR="${ROOT_FAKE}"
  ALLOW_DIRTY=0
  DRY_RUN=0
  STUB_LOG="${STUB_LOG}"

  export STUB_STATUS_OUT=' M litellm/config.yaml' STUB_BRANCH='main'
  ! refuse_unsafe_checkout
  ALLOW_DIRTY=1
  refuse_unsafe_checkout
  ALLOW_DIRTY=0

  export STUB_STATUS_OUT='' STUB_BRANCH='HEAD'
  ! refuse_unsafe_checkout
  export STUB_BRANCH='main'
  refuse_unsafe_checkout
}

@test "pull_checkout records the move and the files it brought in" {
  load_fn scripts/update-stack.sh head_revision
  load_fn scripts/update-stack.sh pull_checkout
  ROOT_FAKE="$(fake_root)"
  git_shim
  ROOT_DIR="${ROOT_FAKE}"
  DRY_RUN=0
  STUB_LOG="${STUB_LOG}"
  export STUB_HEAD_BEFORE='before1234567' STUB_HEAD_AFTER='after1234567'
  export STUB_DIFF_OUT=$'litellm/config.yaml\ndocs/index.md'
  pull_checkout
  assert_eq "moved" "1" "${HEAD_MOVED}"
  assert_eq "files carried" $'litellm/config.yaml\ndocs/index.md' "${CHANGED_PATHS}"

  # A second call finds HEAD unchanged, which is the "already up to date" path.
  HEAD_MOVED=0
  CHANGED_PATHS=""
  pull_checkout
  assert_eq "no move" "0" "${HEAD_MOVED}"
  assert_eq "no files" "" "${CHANGED_PATHS}"

  export STUB_PULL_RC=1 STUB_PULL_OUT='fatal: no tracking information for the current branch'
  ! pull_checkout
}

@test "checkout_branch switches only when the tree is elsewhere" {
  load_fn scripts/update-stack.sh current_branch
  load_fn scripts/update-stack.sh checkout_branch
  ROOT_FAKE="$(fake_root)"
  git_shim
  ROOT_DIR="${ROOT_FAKE}"
  DRY_RUN=0
  STUB_LOG="${STUB_LOG}"
  TARGET_BRANCH='main'
  export STUB_BRANCH='main'
  checkout_branch
  assert_eq "no switch needed" "" "$(grep ' checkout ' <<<"$(stub_log git)" || true)"

  TARGET_BRANCH='release'
  DRY_RUN=1
  checkout_branch
  assert_eq "a dry run does not switch" "" "$(grep ' checkout ' <<<"$(stub_log git)" || true)"
}

@test "carry_deploy_state restores what the pull learned before the hop" {
  load_fn scripts/update-stack.sh carry_deploy_state
  local carry="${BATS_TEST_TMPDIR?}/carried"
  printf '%s\n' 'litellm/config.yaml' >"${carry}"
  REENTERED_FROM='after1234567'
  CARRIED_PATHS="${carry}"
  HEAD_MOVED=0
  CHANGED_PATHS=""
  carry_deploy_state
  assert_eq "still reports the move" "1" "${HEAD_MOVED}"
  assert_eq "knows the commit" "after1234567" "${PULLED_TO}"
  assert_eq "file list restored" "litellm/config.yaml" "${CHANGED_PATHS}"
  assert_file_not_exists "carry file consumed" "${carry}"

  # Without a re-entry there is nothing to restore.
  REENTERED_FROM=""
  CHANGED_PATHS=""
  carry_deploy_state
  assert_eq "untouched" "" "${CHANGED_PATHS}"
}

@test "reexec_after_pull stays put when there is nothing to re-enter" {
  load_fn scripts/update-stack.sh reexec_after_pull
  SELF_DIR="${BATS_TEST_TMPDIR?}"
  DRY_RUN=0
  # Nothing moved, so no hop.
  HEAD_MOVED=0
  REENTERED_FROM=""
  reexec_after_pull
  # Already re-entered, so never a second hop (this is what stops a loop).
  HEAD_MOVED=1
  REENTERED_FROM='after1234567'
  reexec_after_pull
  # A checkout that lost the script falls back to the loaded copy with a warning.
  REENTERED_FROM=""
  reexec_after_pull
}

@test "the deploy steps exist as named functions" {
  # converge_stack and restart_changed_services are driven by every full CLI run
  # above; this pins that the sequence stays split into those two steps.
  local body fn
  body="$(cat "${SCRIPT}")"
  for fn in converge_stack restart_changed_services; do
    assert_match "defines ${fn}" "^${fn}\(\) \{" "${body}"
  done
}

# ── Refusals ─────────────────────────────────────────────────────────────────

@test "a dirty tree is refused before anything reaches git pull" {
  prepare
  run_cli STUB_STATUS_OUT=' M litellm/config.yaml'
  [ "${status}" -eq 1 ]
  assert_match "names the cause" 'uncommitted changes' "${stderr}"
  assert_match "offers the way past" '--allow-dirty' "${stderr}"
  assert_eq "no step ran" "" "$(cat "${SIBLING_LOG}")"
  assert_eq "no pull happened" "" "$(grep 'pull --ff-only' <<<"$(stub_log git)" || true)"
}

@test "--allow-dirty deploys a tree with uncommitted changes" {
  prepare
  run_cli --allow-dirty STUB_STATUS_OUT=' M local-edit.sh' STUB_DIFF_OUT='README.md'
  [ "${status}" -eq 0 ]
  assert_match "still pushed templates" 'push-template \|' "$(cat "${SIBLING_LOG}")"
}

@test "a detached HEAD is refused, since there is no branch to fast-forward" {
  prepare
  run_cli STUB_BRANCH='HEAD'
  [ "${status}" -eq 1 ]
  assert_match "names the cause" 'detached' "${stderr}"
  assert_eq "no step ran" "" "$(cat "${SIBLING_LOG}")"
}

@test "a failed pull names the repair for a host that cannot resolve github.com" {
  prepare
  run_cli STUB_PULL_RC=1 \
    STUB_PULL_OUT='fatal: unable to access: Could not resolve host: github.com'
  [ "${status}" -eq 1 ]
  assert_match "points at the DNS repair" 'setup-host.sh --repair' "${stderr}"
  assert_eq "no step ran" "" "$(cat "${SIBLING_LOG}")"
}

@test "a diverged pull says to reconcile by hand" {
  prepare
  run_cli STUB_PULL_RC=1 \
    STUB_PULL_OUT='fatal: Not possible to fast-forward, aborting.'
  [ "${status}" -eq 1 ]
  assert_match "says reconcile" 'diverged' "${stderr}"
}

@test "--stack names only prod or dev" {
  prepare
  run_cli --stack staging
  [ "${status}" -eq 2 ]
  assert_match "names the two" 'prod or dev' "${stderr}"
}

@test "an unknown option and a bare word are usage errors" {
  prepare
  run_cli --nope
  [ "${status}" -eq 1 ]
  assert_match "unknown option" 'unknown option' "${stderr}"
  run_cli deploy
  [ "${status}" -eq 1 ]
  assert_match "bare word refused" 'not an option' "${stderr}"
}

@test "--help prints the usage and exits 0" {
  prepare
  run_cli --help
  [ "${status}" -eq 0 ]
  assert_match "usage line" 'usage: bazelisk run //scripts:update-stack' "${output}"
  assert_match "documents the image pull" '--pull-images' "${output}"
}

# ── The sequence ─────────────────────────────────────────────────────────────

@test "a clean run applies the steps in the order that makes them work" {
  prepare STUB_DIFF_OUT='README.md'
  run_cli
  [ "${status}" -eq 0 ]

  # Each step must follow the one it depends on, so compare line positions.
  local env_at up_at push_at reseed_at
  env_at="$(grep -n 'update-configs | env' "${SIBLING_LOG}" | cut -d: -f1)"
  up_at="$(grep -n 'prod-stack | up' "${SIBLING_LOG}" | cut -d: -f1)"
  push_at="$(grep -n 'push-template |' "${SIBLING_LOG}" | cut -d: -f1)"
  reseed_at="$(grep -n 'refresh-configs |' "${SIBLING_LOG}" | cut -d: -f1)"
  [ "${env_at}" -lt "${up_at}" ]
  [ "${env_at}" -lt "${push_at}" ]
  [ "${push_at}" -lt "${reseed_at}" ]

  # The whole sequence runs exactly once, not once per re-entered process.
  assert_eq "one sequence" \
    "$(printf 'setup-host\nupdate-configs\nprod-stack\npush-template\nrefresh-configs\nprod-stack')" \
    "$(grep -oE '^[a-z-]+ \|' "${SIBLING_LOG}" | tr -d ' |')"

  # The env pass runs non-interactively, so the target can never hang on a prompt.
  assert_match "env pass never prompts" 'update-configs \| env --non-interactive' "$(cat "${SIBLING_LOG}")"
  assert_match "summary closes the run" 'summary: .*0 failed' "${output}"
}

@test "--dry-run plans every step and touches nothing" {
  prepare
  run_cli --dry-run
  [ "${status}" -eq 0 ]
  assert_match "plans the pull" 'would run git pull --ff-only' "${output}"
  assert_match "plans the push" 'would run bash scripts/push-template.sh' "${output}"
  assert_match "plans the reseed" 'would run bash scripts/refresh-configs.sh' "${output}"
  assert_eq "nothing executed" "" "$(cat "${SIBLING_LOG}")"
  assert_eq "no compose call" "0" "$(stub_log_count docker)"
}

@test "--skip-* flags drop exactly their own step" {
  prepare STUB_DIFF_OUT='README.md'
  run_cli --skip-pull --skip-repair --skip-configs --skip-templates --skip-workspaces
  [ "${status}" -eq 0 ]
  assert_eq "only the stack ran" "prod-stack" \
    "$(grep -oE '^[a-z-]+' "${SIBLING_LOG}" | sort -u | tr '\n' ' ' | sed 's/ $//')"
}

@test "SKIP_TEMPLATE_PUSH=1 drops the template push" {
  prepare STUB_DIFF_OUT='README.md'
  export SKIP_TEMPLATE_PUSH=1
  run_cli
  [ "${status}" -eq 0 ]
  assert_eq "no push" "" "$(grep -c 'push-template |' "${SIBLING_LOG}" | grep -v '^0$' || true)"
}

@test "--stack dev drives the dev project and its own env file" {
  # A payload change, so a restart actually reaches compose and the project
  # name and env file the restart carries can be observed.
  prepare STUB_DIFF_OUT='litellm/config.yaml'
  : >"${ROOT_FAKE}/dev-stack.env"
  run_cli --stack dev
  [ "${status}" -eq 0 ]
  assert_match "dev runner" 'dev-stack \| up' "$(cat "${SIBLING_LOG}")"
  assert_eq "prod runner untouched" "" "$(grep 'prod-stack |' "${SIBLING_LOG}" || true)"
  # The restart goes to compose carrying the dev project name and its env file.
  assert_match "dev project" '-p evo-t1-dev' "$(stub_log docker)"
  assert_match "dev env file" "--env-file ${ROOT_FAKE}/dev-stack.env" "$(stub_log docker)"
  # OBSERVABILITY_ENABLED is unset here and the fake .env files carry no key, so
  # the restart must address the profile-gated bundle the same way `up` did:
  # --profile sits after the project and env file and before -f, on every verb.
  assert_match "profile before the compose file" \
    '-p evo-t1-dev --env-file .*/dev-stack\.env --profile observability -f .*/docker-compose\.yml restart litellm' \
    "$(stub_log docker)"
}

@test "--stack dev leaves the profile out when OBSERVABILITY_ENABLED=false" {
  # The off path has to be byte-identical to the pre-bundle argv: a deployment
  # that switched the bundle off must not have compose reach for a profile it
  # never brought up, and must not pay an empty argument either.
  prepare STUB_DIFF_OUT='litellm/config.yaml'
  : >"${ROOT_FAKE}/dev-stack.env"
  export OBSERVABILITY_ENABLED=false
  run_cli --stack dev
  [ "${status}" -eq 0 ]
  assert_match "dev restart still addressed the project" \
    '-p evo-t1-dev --env-file .*/dev-stack\.env -f .*/docker-compose\.yml restart litellm' \
    "$(stub_log docker)"
  assert_not_match "no profile word reaches compose" 'observability' "$(stub_log docker)"
  unset OBSERVABILITY_ENABLED
}

@test "--stack dev takes the secrets profile into the restart only when INFISICAL_ENABLED is truthy" {
  # The third runner of the same seam: stack_compose (scripts/update-stack.sh:449)
  # appends what compose_infisical_args prints (scripts/lib/infisical.sh:329)
  # after the observability words and before -f, so a restart addresses the three
  # vault services with the flag that brought them up. A payload change drives the
  # verb, so each case rebuilds the checkout, clears the compose log so the four
  # answers cannot leak into one another, and drops the git shim's HEAD counter:
  # that counter is what makes only the first rev-parse HEAD of a test answer
  # STUB_HEAD_BEFORE, and a pull that moves no HEAD populates no CHANGED_PATHS,
  # which would leave the case with no restart line to read at all.
  prepare STUB_DIFF_OUT='litellm/config.yaml'
  : >"${ROOT_FAKE}/dev-stack.env"
  : >"${STUB_LOG}/docker.log"
  rm -f "${BATS_TEST_TMPDIR?}/head.count"
  run_cli INFISICAL_ENABLED=false --stack dev
  [ "${status}" -eq 0 ]
  assert_not_match "off: no profile word reaches compose" 'secrets' "$(stub_log docker)"

  prepare STUB_DIFF_OUT='litellm/config.yaml'
  : >"${ROOT_FAKE}/dev-stack.env"
  : >"${STUB_LOG}/docker.log"
  rm -f "${BATS_TEST_TMPDIR?}/head.count"
  run_cli INFISICAL_ENABLED=true --stack dev
  [ "${status}" -eq 0 ]
  assert_match "on: the four profile words reach compose in order" \
    '-p evo-t1-dev --env-file .*/dev-stack\.env --profile observability --profile secrets -f .*/docker-compose\.yml restart litellm$' \
    "$(stub_log docker)"

  # Unset is the shipped default and it means OFF here, the deliberate asymmetry
  # with the two cases above, where an unset OBSERVABILITY_ENABLED answers ON. One
  # restart line carries --profile observability and no secrets word at all.
  prepare STUB_DIFF_OUT='litellm/config.yaml'
  : >"${ROOT_FAKE}/dev-stack.env"
  : >"${STUB_LOG}/docker.log"
  rm -f "${BATS_TEST_TMPDIR?}/head.count"
  unset INFISICAL_ENABLED
  run_cli --stack dev
  [ "${status}" -eq 0 ]
  assert_match "unset: the bundle is addressed without the vault" \
    '-p evo-t1-dev --env-file .*/dev-stack\.env --profile observability -f .*/docker-compose\.yml restart litellm$' \
    "$(stub_log docker)"
  assert_not_match "unset: no secrets word reaches compose" 'secrets' "$(stub_log docker)"

  # Only truthy's four spellings count, so a typo in the file keeps the vault out.
  prepare STUB_DIFF_OUT='litellm/config.yaml'
  : >"${ROOT_FAKE}/dev-stack.env"
  : >"${STUB_LOG}/docker.log"
  rm -f "${BATS_TEST_TMPDIR?}/head.count"
  run_cli INFISICAL_ENABLED=maybe --stack dev
  [ "${status}" -eq 0 ]
  assert_not_match "junk: treated as off" 'secrets' "$(stub_log docker)"
}

# --- the vault feeds the env file the deploy brings up from ---------------------
# The deploy is the seam that makes the vault the source of record: after the
# pull/plan phases and before the sibling recreates the containers, it refreshes
# the env file compose interpolates, so a credential rotated in Infisical lands in
# this deploy instead of waiting for a human to run the pull verb. What is pinned
# here is the call the deploy makes - the fetch itself is pinned in
# infisical_lib.bats - so the seam the fake checkout copies in is replaced by one
# that records and cannot reach a vault.

# vault_lib - rewrite the copied seam in the fake checkout so it sources the real
# lib (which keeps infisical_enabled, the flag's one reader, and
# compose_infisical_args) and redefines only infisical_pull. Each call appends
# "pull | <env-file>" to $VAULT_PULL_LOG and answers $VAULT_RC.
vault_lib() {
  cat >"${ROOT_FAKE}/scripts/lib/infisical.sh" <<'SHIM'
#!/usr/bin/env bash
# shellcheck source=/dev/null
source "${VAULT_REAL_LIB}"
infisical_pull() {
  printf 'pull | %s\n' "${1:-}" >>"${VAULT_PULL_LOG}"
  return "${VAULT_RC:-0}"
}
SHIM
}

# vault_prepare [git-answers...] - the fake checkout, the git shim, and the vault
# seam wired to a log of its own.
vault_prepare() {
  prepare "$@"
  : >"${VAULT_PULL_LOG}"
  vault_lib
}

@test "the deploy leaves the vault fetch to the bring-up and never dials the vault twice" {
  # The fetch has to land immediately before compose interpolates the env file, and
  # the sibling's `up` is the step that sits there - it performs the pull itself, which
  # dev-stack.bats and prod-stack.bats each pin. This deploy pulling as well dialled the
  # vault twice per run and printed the same outage warning twice, so what is pinned
  # here is the absence: the deploy makes no fetch of its own, and the bring-up still
  # happens. The stable stack names no env file, so the file in play is the .env beside
  # the compose file.
  export VAULT_REAL_LIB="${REPO_ROOT}/scripts/lib/infisical.sh"
  export VAULT_PULL_LOG="${BATS_TEST_TMPDIR?}/pulls.log"
  vault_prepare STUB_DIFF_OUT='README.md'
  run_cli INFISICAL_ENABLED=true
  [ "${status}" -eq 0 ]
  assert_match "the bring-up still ran" 'prod-stack \| up' "$(cat "${SIBLING_LOG}")"
  assert_eq "the deploy made no pull of its own" "0" \
    "$(grep -c -e '^pull | ' "${VAULT_PULL_LOG}" || true)"
  assert_not_match "and printed no fetch phase of its own" 'vault: refreshing' "${output}"

  # A dry run never reaches the sibling, so the plan is where the operator learns the
  # bring-up will refresh the file first.
  : >"${VAULT_PULL_LOG}"
  rm -f "${BATS_TEST_TMPDIR?}/head.count"
  run_cli INFISICAL_ENABLED=true --dry-run
  [ "${status}" -eq 0 ]
  assert_match "the dry run names the refresh it will not perform" \
    'would refresh .* from Infisical' "${output}"
  assert_eq "and a plan pulls nothing" "0" "$(grep -c -e '^pull | ' "${VAULT_PULL_LOG}" || true)"
}

@test "the deploy with the vault flag off fetches nothing and says nothing about it" {
  # Off is the shipped default and the deploy is byte-identical to the one that
  # predates the vault: no call, no phase line, no vault-named line at all. The
  # endpoint rows of the status report are not this branch - they print whatever the
  # flag says - so the assertions name the fetch.
  export VAULT_REAL_LIB="${REPO_ROOT}/scripts/lib/infisical.sh"
  export VAULT_PULL_LOG="${BATS_TEST_TMPDIR?}/pulls.log"
  vault_prepare STUB_DIFF_OUT='README.md'

  unset INFISICAL_ENABLED
  run_cli
  [ "${status}" -eq 0 ]
  assert_eq "unset: no pull" "0" "$(grep -c -e '^pull | ' "${VAULT_PULL_LOG}" || true)"
  assert_not_match "unset: no phase line" 'vault' "${output}"
  assert_not_match "unset: no vault warning" 'not refreshed from Infisical' "${output}"
  assert_match "unset: the bring-up still ran" 'prod-stack \| up' "$(cat "${SIBLING_LOG}")"

  : >"${VAULT_PULL_LOG}"
  rm -f "${BATS_TEST_TMPDIR?}/head.count"
  run_cli INFISICAL_ENABLED=false
  [ "${status}" -eq 0 ]
  assert_eq "false: no pull" "0" "$(grep -c -e '^pull | ' "${VAULT_PULL_LOG}" || true)"
  assert_not_match "false: no phase line" 'vault' "${output}"
  assert_match "false: the bring-up still ran" 'prod-stack \| up' "$(cat "${SIBLING_LOG}")"
}

@test "an unreachable vault does not stop the deploy" {
  # A deploy that cannot reach its vault still deploys the code it pulled: the env
  # file keeps the credentials it already has. The operator-facing warning that says
  # so, and the retry command it names, belong to the bring-up that owns the fetch
  # (pinned in dev-stack.bats and prod-stack.bats) - this deploy is the caller, so
  # what is pinned here is that a vault failure neither makes a second attempt nor
  # adds a warning of its own nor costs the operator the deploy.
  export VAULT_REAL_LIB="${REPO_ROOT}/scripts/lib/infisical.sh"
  export VAULT_PULL_LOG="${BATS_TEST_TMPDIR?}/pulls.log"
  vault_prepare STUB_DIFF_OUT='README.md'
  run_cli INFISICAL_ENABLED=true VAULT_RC=1
  [ "${status}" -eq 0 ]
  assert_eq "no attempt of its own to retry" "0" "$(grep -c -e '^pull | ' "${VAULT_PULL_LOG}" || true)"
  assert_not_match "and no second copy of the bring-up's warning" \
    'not refreshed from Infisical' "${output}"
  assert_match "the bring-up still ran" 'prod-stack \| up' "$(cat "${SIBLING_LOG}")"
}

@test "a dry run plans the vault refresh and writes nothing" {
  # --dry-run promises a plan, and the refresh writes the env file. The fetch itself
  # sits in the bring-up, which a plan never reaches, so the deploy's whole duty here
  # is to tell the operator the file will be refreshed before compose interpolates it.
  export VAULT_REAL_LIB="${REPO_ROOT}/scripts/lib/infisical.sh"
  export VAULT_PULL_LOG="${BATS_TEST_TMPDIR?}/pulls.log"
  vault_prepare STUB_DIFF_OUT='README.md'
  run_cli INFISICAL_ENABLED=true --dry-run
  [ "${status}" -eq 0 ]
  assert_eq "nothing pulled" "0" "$(grep -c -e '^pull | ' "${VAULT_PULL_LOG}" || true)"
  assert_match "the plan names it" '^note: dry run: would refresh .*/\.env from Infisical' "${output}"
}

@test "--litellm-url is forwarded to the workspace reseed" {
  prepare STUB_DIFF_OUT='README.md'
  run_cli --litellm-url 'http://host.docker.internal:4100/v1'
  [ "${status}" -eq 0 ]
  assert_match "forwarded" \
    'refresh-configs \| --litellm-url http://host.docker.internal:4100/v1' \
    "$(cat "${SIBLING_LOG}")"
}

# ── The restart decision ─────────────────────────────────────────────────────

@test "a payload change restarts exactly the services that mount it" {
  prepare STUB_DIFF_OUT=$'litellm/config.yaml\nREADME.md'
  run_cli
  [ "${status}" -eq 0 ]
  assert_match "litellm restarted" 'restart litellm' "$(stub_log docker)"
  assert_eq "nothing else restarted" "" \
    "$(grep -E 'restart (homepage-proxy|coder|searxng|homepage|router|hermes)' <<<"$(stub_log docker)" || true)"
  # A payload-only change never stops the project.
  assert_eq "no down" "" "$(grep 'prod-stack | down' "${SIBLING_LOG}" || true)"
}

@test "a proxy cert change recreates the router, the homepage proxy, and coder" {
  prepare STUB_DIFF_OUT='proxy/certs/coder.crt'
  run_cli
  [ "${status}" -eq 0 ]
  local log
  log="$(stub_log docker)"
  assert_match "router" 'up -d --force-recreate router' "${log}"
  assert_match "homepage proxy" 'up -d --force-recreate homepage-proxy' "${log}"
  assert_match "coder" 'up -d --force-recreate coder' "${log}"
  # A restart of the same services would be the old, weaker verb: the mounted
  # conf is one file the renderer replaces with mv -f, which pins the inode.
  assert_not_match "and none was restarted" 'restart router' "${log}"
  assert_not_match "nor the homepage proxy" 'restart homepage-proxy' "${log}"
  assert_not_match "nor coder" 'restart coder' "${log}"
}

@test "a docs-only pull restarts nothing" {
  prepare STUB_DIFF_OUT=$'README.md\ndocs/index.md'
  run_cli
  [ "${status}" -eq 0 ]
  assert_match "says so" 'nothing to restart' "${output}"
  assert_eq "compose never called" "0" "$(stub_log_count docker)"
}

@test "a changed compose file comes up from a stopped project" {
  prepare STUB_DIFF_OUT='docker-compose.yml'
  run_cli
  [ "${status}" -eq 0 ]
  local down_at up_at
  down_at="$(grep -n 'prod-stack | down' "${SIBLING_LOG}" | cut -d: -f1)"
  up_at="$(grep -n 'prod-stack | up' "${SIBLING_LOG}" | cut -d: -f1)"
  [ "${down_at}" -lt "${up_at}" ]
}

@test "a changed env file also comes up from a stopped project" {
  prepare STUB_DIFF_OUT='.env'
  run_cli
  [ "${status}" -eq 0 ]
  assert_match "stopped first" 'prod-stack \| down' "$(cat "${SIBLING_LOG}")"
}

@test "--restart stops the project even when the pull changed no payload" {
  prepare STUB_DIFF_OUT='README.md'
  run_cli --restart
  [ "${status}" -eq 0 ]
  assert_match "stopped first" 'prod-stack \| down' "$(cat "${SIBLING_LOG}")"
}

@test "--no-restart converges with up alone" {
  prepare STUB_DIFF_OUT=$'litellm/config.yaml\nproxy/router.conf'
  run_cli --no-restart
  [ "${status}" -eq 0 ]
  assert_eq "compose never called" "0" "$(stub_log_count docker)"
  assert_match "still converged" 'prod-stack \| up' "$(cat "${SIBLING_LOG}")"
}

@test "--pull-images asks compose for the pinned tags, and only when asked" {
  prepare STUB_DIFF_OUT='README.md'
  run_cli
  [ "${status}" -eq 0 ]
  assert_eq "no pull by default" "" "$(grep -- ' pull' <<<"$(stub_log docker)" || true)"

  prepare STUB_DIFF_OUT='README.md'
  run_cli --pull-images
  [ "${status}" -eq 0 ]
  assert_match "pull requested" 'pull --quiet' "$(stub_log docker)"
}

# ── The pull ─────────────────────────────────────────────────────────────────

# ── The router conf refresh ──────────────────────────────────────────────────

@test "refresh_router_conf is silent when no proxy path changed" {
  load_fn scripts/update-stack.sh changed_paths_match
  load_fn scripts/update-stack.sh stack_env_file
  load_fn scripts/update-stack.sh refresh_router_conf
  RESTART_MODE=auto
  DRY_RUN=0
  CHANGED_PATHS=$'litellm/config.yaml\ndocs/index.md'
  run refresh_router_conf
  [ "${status}" -eq 0 ]
  assert_eq "nothing printed" "" "${output}"

  # --no-restart skips the whole step even when a proxy path changed, the way
  # restart_changed_services does.
  CHANGED_PATHS='proxy/router.conf.template'
  RESTART_MODE=never
  run refresh_router_conf
  [ "${status}" -eq 0 ]
  assert_eq "and stays silent in never mode" "" "${output}"
}

@test "refresh_router_conf says why it re-renders nothing for the checked-in conf" {
  load_fn scripts/update-stack.sh changed_paths_match
  load_fn scripts/update-stack.sh services_for_path
  load_fn scripts/update-stack.sh stack_env_file
  load_fn scripts/update-stack.sh refresh_router_conf
  ROOT_DIR="${BATS_TEST_TMPDIR?}"
  STACK_FLAVOUR=prod
  RESTART_MODE=auto
  DRY_RUN=1
  CHANGED_PATHS='proxy/router.conf.template'
  : >"${ROOT_DIR}/.env"

  run refresh_router_conf
  [ "${status}" -eq 0 ]
  assert_match "the unset case names the checked-in conf git already updated" \
    'STACK_ROUTER_CONF is unset: the mounted conf is the checked-in proxy/router.conf, which git already updated; nothing to re-render' \
    "${output}"
  assert_not_match "and plans no render" 'render_public_router_conf' "${output}"
  assert_match "the recreate half is still planned" \
    'would run compose up -d --force-recreate router homepage-proxy' "${output}"

  # An explicit checked-in name is the same story with a different note.
  printf 'STACK_ROUTER_CONF=router.conf\n' >"${ROOT_DIR}/.env"
  run refresh_router_conf
  [ "${status}" -eq 0 ]
  assert_match "the named checked-in conf says so" \
    'STACK_ROUTER_CONF=router.conf is not the rendered conf; nothing to re-render' \
    "${output}"
}

@test "an exported STACK_ROUTER_CONF wins over the env file" {
  # Compose interpolates the key from the shell environment before the env file,
  # so the step reads them in that order too: the exported value decides which
  # conf gets re-rendered, and the file's value must not override it.
  load_fn scripts/update-stack.sh changed_paths_match
  load_fn scripts/update-stack.sh services_for_path
  load_fn scripts/update-stack.sh stack_env_file
  load_fn scripts/update-stack.sh refresh_router_conf
  ROOT_DIR="${BATS_TEST_TMPDIR?}"
  STACK_FLAVOUR=prod
  RESTART_MODE=auto
  DRY_RUN=1
  CHANGED_PATHS='proxy/router.conf.template'
  printf 'STACK_ROUTER_CONF=router.gen.conf\n' >"${ROOT_DIR}/.env"

  STACK_ROUTER_CONF=router.conf
  run refresh_router_conf
  [ "${status}" -eq 0 ]
  assert_match "the exported value decides" \
    'STACK_ROUTER_CONF=router.conf is not the rendered conf; nothing to re-render' \
    "${output}"
  assert_not_match "and the file's value does not plan a render" \
    'render_public_router_conf' "${output}"
  unset STACK_ROUTER_CONF
}

@test "a pull that changed the template re-renders the mounted conf with the template's bytes" {
  prepare STUB_DIFF_OUT='proxy/router.conf.template'
  mkdir -p "${ROOT_FAKE}/proxy"
  # The stale render: the upstream the 502 bug left the box dialling.
  printf 'server hermes:9119;\n' >"${ROOT_FAKE}/proxy/router.gen.conf"
  # A fixture template whose upstream differs from the stale render, so the
  # assertion below proves the re-render happened and not a copy. The naming
  # keys are what the renderer composes the ten vhost names from.
  printf 'server hermes:9120;\n' >"${ROOT_FAKE}/proxy/router.conf.template"
  cat >>"${ROOT_FAKE}/.env" <<'EOF'
STACK_DOMAIN_BASE=example.com
STACK_SUBDOMAIN_SUFFIX=evo
STACK_ENV_LABEL=prod
STACK_DASHBOARD_NAME=home
STACK_CODER_NAME=coder
STACK_KASM_NAME=kasm
STACK_LITELLM_NAME=litellm
STACK_HERMES_NAME=hermes
STACK_GRAFANA_NAME=grafana
STACK_INFISICAL_NAME=infisical
STACK_NOTEDISCOVERY_NAME=notediscovery
STACK_ANCHOR_NAME=anchor
STACK_DRAWIO_NAME=drawio
STACK_ROUTER_CONF=router.gen.conf
EOF
  run_cli
  [ "${status}" -eq 0 ]
  assert_match "says it re-rendered" 're-rendered proxy/router.gen.conf' "${output}"
  local conf
  conf="$(cat "${ROOT_FAKE}/proxy/router.gen.conf")"
  assert_eq "the mounted conf carries the template's current line" \
    'server hermes:9120;' "${conf}"
  assert_not_match "and the stale upstream is gone" '9119' "${conf}"
}

@test "router_conf_stale proves drift by rendering the template and comparing structures" {
  # The helper composes public names through domain.sh and renders the template to
  # a scratch file, so source that library and load the helper, then point it at a
  # fixture conf and template. The probe prints nothing and returns 0 only when the
  # mounted conf's structure differs from what the template renders now.
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/scripts/lib/domain.sh"
  load_fn scripts/update-stack.sh router_conf_stale
  ROOT_DIR="${BATS_TEST_TMPDIR?}"
  mkdir -p "${ROOT_DIR}/proxy"
  cat >"${ROOT_DIR}/.env" <<'EOF'
STACK_DOMAIN_BASE=example.com
STACK_SUBDOMAIN_SUFFIX=evo
STACK_ENV_LABEL=prod
STACK_DASHBOARD_NAME=home
STACK_CODER_NAME=coder
STACK_KASM_NAME=kasm
STACK_LITELLM_NAME=litellm
STACK_HERMES_NAME=hermes
STACK_GRAFANA_NAME=grafana
STACK_INFISICAL_NAME=infisical
STACK_NOTEDISCOVERY_NAME=notediscovery
STACK_ANCHOR_NAME=anchor
STACK_DRAWIO_NAME=drawio
EOF
  printf 'server hermes:9120;\n' >"${ROOT_DIR}/proxy/router.conf.template"

  # Stale: the mounted conf still carries the pre-migration upstream.
  printf 'server hermes:9119;\n' >"${ROOT_DIR}/proxy/router.gen.conf"
  run router_conf_stale "${ROOT_DIR}/.env"
  [ "${status}" -eq 0 ]
  assert_eq "the probe prints nothing" "" "${output}"

  # Healthy: the conf now carries exactly what the template renders, so the bytes
  # match and there is nothing stale to heal.
  printf 'server hermes:9120;\n' >"${ROOT_DIR}/proxy/router.gen.conf"
  run router_conf_stale "${ROOT_DIR}/.env"
  [ "${status}" -eq 1 ]

  # Nothing to compare: a conf that is not there is not proof of drift.
  rm -f "${ROOT_DIR}/proxy/router.gen.conf"
  run router_conf_stale "${ROOT_DIR}/.env"
  [ "${status}" -eq 1 ]
}

@test "a naming key the env file lost reads as no proof, not drift" {
  # The false heal: the mounted conf was rendered while STACK_CODER_NAME was set,
  # and the probe's env file has since lost it, so the render now composes the
  # fallback coder name. A byte comparison would read the differing name as proof
  # of drift and overwrite a healthy conf with defaults; the normalized comparison
  # weighs structure, which a naming change does not move, and stays silent.
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/scripts/lib/domain.sh"
  load_fn scripts/update-stack.sh router_conf_stale
  ROOT_DIR="${BATS_TEST_TMPDIR?}"
  mkdir -p "${ROOT_DIR}/proxy"
  cat >"${ROOT_DIR}/.env" <<'EOF'
STACK_DOMAIN_BASE=example.com
STACK_SUBDOMAIN_SUFFIX=evo
STACK_ENV_LABEL=prod
STACK_HERMES_NAME=hermes
STACK_ROUTER_CONF=router.gen.conf
EOF
  printf 'server_name __EVO_HOST_CODER__;\nserver_name __EVO_HOST_HERMES__;\n' >"${ROOT_DIR}/proxy/router.conf.template"
  # The healthy conf, rendered while STACK_CODER_NAME=coderbox was set.
  printf 'server_name coderbox-prod-evo.example.com;\nserver_name hermes-prod-evo.example.com;\n' >"${ROOT_DIR}/proxy/router.gen.conf"
  run router_conf_stale "${ROOT_DIR}/.env"
  [ "${status}" -eq 1 ]
  assert_eq "the probe prints nothing" "" "${output}"

  # The same comparison still proves a template change: a directive the mounted
  # conf does not carry is structure the render now has, so the probe reads it.
  printf 'server_name __EVO_HOST_CODER__;\nserver_name __EVO_HOST_HERMES__;\nproxy_read_timeout 9s;\n' >"${ROOT_DIR}/proxy/router.conf.template"
  run router_conf_stale "${ROOT_DIR}/.env"
  [ "${status}" -eq 0 ]
}

@test "every router template name token sits on a server_name line" {
  # The staleness probe normalizes every server_name value out before comparing,
  # which is sound only while the render's env-dependent bytes are all names: a
  # token on any other directive - or trailing a server_name line's semicolon -
  # would survive the normalization, and a probe whose env file lost a naming
  # key would read its fallback as proof of drift and heal a healthy conf. This
  # test is the gate behind that claim: it runs the probe's own normalization
  # regex over the shipped template and fails when a concrete token survives
  # it; the prose glob in the header is not a concrete token, so the [A-Z]
  # class skips it.
  local stray
  stray="$(sed -E 's/^([[:space:]]*server_name[[:space:]]+)[^;]+;/\1<name>;/' \
    "${REPO_ROOT}/proxy/router.conf.template" | grep -n '__EVO_HOST_[A-Z]' || true)"
  assert_eq "no name token survives the probe's normalization" "" "${stray}"
}

@test "a stale mounted conf re-renders and recreates even when the pull moved no proxy path" {
  # The 502 case: the conf went stale on a pull this step did not re-render, and no
  # later pull is guaranteed to touch proxy/ again. A docs-only diff leaves
  # CHANGED_PATHS with no proxy path, so the pull gate is silent; the staleness
  # re-check is what re-renders and recreates the mount.
  prepare STUB_DIFF_OUT='README.md'
  mkdir -p "${ROOT_FAKE}/proxy"
  # The stale render: the upstream the 502 bug left the box dialling.
  printf 'server hermes:9119;\n' >"${ROOT_FAKE}/proxy/router.gen.conf"
  # A fixture template whose upstream differs, so a re-render is provable.
  printf 'server hermes:9120;\n' >"${ROOT_FAKE}/proxy/router.conf.template"
  cat >>"${ROOT_FAKE}/.env" <<'EOF'
STACK_DOMAIN_BASE=example.com
STACK_SUBDOMAIN_SUFFIX=evo
STACK_ENV_LABEL=prod
STACK_DASHBOARD_NAME=home
STACK_CODER_NAME=coder
STACK_KASM_NAME=kasm
STACK_LITELLM_NAME=litellm
STACK_HERMES_NAME=hermes
STACK_GRAFANA_NAME=grafana
STACK_INFISICAL_NAME=infisical
STACK_NOTEDISCOVERY_NAME=notediscovery
STACK_ANCHOR_NAME=anchor
STACK_DRAWIO_NAME=drawio
STACK_ROUTER_CONF=router.gen.conf
EOF
  run_cli
  [ "${status}" -eq 0 ]
  assert_match "says it re-rendered" 're-rendered proxy/router.gen.conf' "${output}"
  local conf
  conf="$(cat "${ROOT_FAKE}/proxy/router.gen.conf")"
  assert_eq "the mounted conf carries the template's current line" \
    'server hermes:9120;' "${conf}"
  assert_not_match "and the stale upstream is gone" '9119' "${conf}"
  local log
  log="$(stub_log docker)"
  assert_match "router recreated" 'up -d --force-recreate router' "${log}"
  assert_match "homepage proxy recreated" 'up -d --force-recreate homepage-proxy' "${log}"
}

@test "a healthy mounted conf is left alone when the pull moved no proxy path" {
  # The fix must not re-render on every refresh: when the mounted conf already
  # matches what the template renders, a docs-only pull recreates nothing.
  prepare STUB_DIFF_OUT='README.md'
  mkdir -p "${ROOT_FAKE}/proxy"
  # Both files carry the current line, so the staleness re-check finds no drift.
  printf 'server hermes:9120;\n' >"${ROOT_FAKE}/proxy/router.gen.conf"
  printf 'server hermes:9120;\n' >"${ROOT_FAKE}/proxy/router.conf.template"
  cat >>"${ROOT_FAKE}/.env" <<'EOF'
STACK_DOMAIN_BASE=example.com
STACK_SUBDOMAIN_SUFFIX=evo
STACK_ENV_LABEL=prod
STACK_DASHBOARD_NAME=home
STACK_CODER_NAME=coder
STACK_KASM_NAME=kasm
STACK_LITELLM_NAME=litellm
STACK_HERMES_NAME=hermes
STACK_GRAFANA_NAME=grafana
STACK_INFISICAL_NAME=infisical
STACK_NOTEDISCOVERY_NAME=notediscovery
STACK_ANCHOR_NAME=anchor
STACK_DRAWIO_NAME=drawio
STACK_ROUTER_CONF=router.gen.conf
EOF
  run_cli
  [ "${status}" -eq 0 ]
  assert_not_match "no re-render of a healthy conf" 're-rendered proxy/router.gen.conf' "${output}"
  local log
  log="$(stub_log docker)"
  assert_not_match "and no recreate" 'force-recreate' "${log}"
}

@test "a render that cannot complete is recorded, not passed silently" {
  # Missing template: the step names the path it cannot re-render from, and it
  # is a fail_item the summary counts, because the end state is the same as a
  # renderer refusal - the conf on disk is not the template's. The services are
  # still recreated, on the conf already on disk.
  prepare STUB_DIFF_OUT='proxy/router.conf.template'
  printf 'STACK_ROUTER_CONF=router.gen.conf\n' >"${ROOT_FAKE}/.env"
  run_cli
  [ "${status}" -eq 1 ]
  local out
  out="$(printf '%s\n%s' "${output}" "${stderr}")"
  assert_match "names the missing template" 'proxy/router.conf.template is missing from' "${out}"
  assert_not_match "and never claims a render" 're-rendered proxy/router.gen.conf' "${out}"

  # A surviving __EVO_HOST_*__ token: the renderer refuses, its warning is
  # forwarded, and the step is a fail_item the summary counts.
  prepare STUB_DIFF_OUT='proxy/router.conf.template'
  mkdir -p "${ROOT_FAKE}/proxy"
  printf 'server_name __EVO_HOST_GHOST__;\n' >"${ROOT_FAKE}/proxy/router.conf.template"
  cat >>"${ROOT_FAKE}/.env" <<'EOF'
STACK_DOMAIN_BASE=example.com
STACK_SUBDOMAIN_SUFFIX=evo
STACK_ENV_LABEL=prod
STACK_DASHBOARD_NAME=home
STACK_CODER_NAME=coder
STACK_KASM_NAME=kasm
STACK_LITELLM_NAME=litellm
STACK_HERMES_NAME=hermes
STACK_GRAFANA_NAME=grafana
STACK_INFISICAL_NAME=infisical
STACK_NOTEDISCOVERY_NAME=notediscovery
STACK_ANCHOR_NAME=anchor
STACK_DRAWIO_NAME=drawio
STACK_ROUTER_CONF=router.gen.conf
EOF
  # The git shim's HEAD counter persists across the two runs in this test: drop
  # it so the second pull moves HEAD again and carries CHANGED_PATHS, the way
  # the vault cases above already do.
  rm -f "${BATS_TEST_TMPDIR?}/head.count"
  run_cli
  [ "${status}" -eq 1 ]
  out="$(printf '%s\n%s' "${output}" "${stderr}")"
  assert_match "the renderer's refusal is forwarded" \
    'still holds an unsubstituted __EVO_HOST_\*__ token' "${out}"
  assert_match "the step is a counted failure" \
    'rendering proxy/router.gen.conf from proxy/router.conf.template did not complete [(]exit 1[)]' \
    "${out}"
  assert_match "the summary counts it" 'summary: .*1 failed' "${output}"
}

@test "a proxy path recreates its services one call each while a payload path still restarts" {
  prepare STUB_DIFF_OUT=$'proxy/homepage.conf\nlitellm/config.yaml'
  run_cli
  [ "${status}" -eq 0 ]
  local log
  log="$(stub_log docker)"
  # The proxy half: one up -d --force-recreate per mapped service, never one
  # multi-service call, because a restart cannot make a replaced single-file
  # mount land.
  assert_match "router recreated" 'up -d --force-recreate router' "${log}"
  assert_match "homepage proxy recreated" 'up -d --force-recreate homepage-proxy' "${log}"
  assert_eq "two recreate calls, one service each" "2" \
    "$(grep -c -e 'up -d --force-recreate' <<<"${log}")"
  assert_not_match "and no multi-service recreate" 'force-recreate router homepage-proxy' "${log}"
  # The payload half keeps the restart verb.
  assert_match "litellm still restarts" 'restart litellm' "${log}"
  assert_not_match "the proxy services were not restarted" 'restart router' "${log}"
  assert_not_match "nor the homepage proxy" 'restart homepage-proxy' "${log}"
}

@test "DRY_RUN=1 plans both halves of the router conf step and mutates nothing" {
  load_fn scripts/update-stack.sh changed_paths_match
  load_fn scripts/update-stack.sh services_for_path
  load_fn scripts/update-stack.sh stack_env_file
  load_fn scripts/update-stack.sh refresh_router_conf
  ROOT_DIR="${BATS_TEST_TMPDIR?}"
  mkdir -p "${ROOT_DIR}/proxy"
  STACK_FLAVOUR=prod
  RESTART_MODE=auto
  DRY_RUN=1
  CHANGED_PATHS='proxy/router.conf.template'
  printf 'STACK_ROUTER_CONF=router.gen.conf\n' >"${ROOT_DIR}/.env"
  printf 'server hermes:9119;\n' >"${ROOT_DIR}/proxy/router.gen.conf"
  printf 'server hermes:9120;\n' >"${ROOT_DIR}/proxy/router.conf.template"

  run refresh_router_conf
  [ "${status}" -eq 0 ]
  assert_match "plans the render" \
    'would run render_public_router_conf proxy/router.conf.template proxy/router.gen.conf' \
    "${output}"
  assert_match "plans the recreate" \
    'would run compose up -d --force-recreate router homepage-proxy' "${output}"
  assert_eq "the mounted conf is untouched" 'server hermes:9119;' \
    "$(cat "${ROOT_DIR}/proxy/router.gen.conf")"
}

@test "a pull that moved HEAD re-enters the updated checkout exactly once" {
  prepare STUB_DIFF_OUT=$'litellm/config.yaml\nREADME.md'
  run_cli
  [ "${status}" -eq 0 ]
  assert_match "reports the move" 'updated before1 to after1' "${output}"
  assert_match "re-enters" 're-enter the updated checkout' "${output}"
  assert_match "says where it landed" 're-entered the updated checkout at after12' "${output}"
  # One hop only: the pull ran once across both processes.
  assert_eq "one pull" "1" "$(grep -c 'pull --ff-only' <<<"$(stub_log git)")"
  # The file list crossed the hop, which is what makes the restart still fire.
  assert_match "restart survived the hop" 'restart litellm' "$(stub_log docker)"
}

@test "an unchanged HEAD does not re-enter and reports nothing to deploy" {
  prepare STUB_HEAD_AFTER='before1234567'
  run_cli
  [ "${status}" -eq 0 ]
  assert_match "up to date" 'already up to date' "${output}"
  assert_match "nothing to deploy" 'nothing to deploy' "${output}"
  assert_eq "no re-entry" "" "$(grep 're-enter the updated checkout' <<<"${output}" || true)"
}

@test "--skip-pull deploys the tree as it stands with no git traffic" {
  prepare
  run_cli --skip-pull
  [ "${status}" -eq 0 ]
  assert_match "says so" 'skipping the pull' "${output}"
  assert_eq "no git calls" "0" "$(stub_log_count git)"
  assert_match "still converged" 'prod-stack \| up' "$(cat "${SIBLING_LOG}")"
}

@test "--branch switches only when the checkout is not already there" {
  prepare STUB_DIFF_OUT='README.md' STUB_BRANCH='main'
  run_cli --branch main
  [ "${status}" -eq 0 ]
  assert_match "already there" 'already on main' "${output}"
  assert_eq "no checkout call" "" "$(grep 'checkout' <<<"$(stub_log git)" || true)"

  prepare STUB_DIFF_OUT='README.md' STUB_BRANCH='main'
  run_cli --branch release
  [ "${status}" -eq 0 ]
  assert_match "switched" 'checkout release' "$(stub_log git)"
}

# ── Failure handling ─────────────────────────────────────────────────────────

@test "one failing step is recorded and the rest of the run still happens" {
  prepare STUB_DIFF_OUT='README.md'
  cat >"${ROOT_FAKE}/scripts/push-template.sh" <<'EOF'
#!/usr/bin/env bash
printf 'push-template | %s\n' "$*" >>"${SIBLING_LOG}"
exit 1
EOF
  run_cli
  [ "${status}" -eq 1 ]
  assert_match "counts one failure" 'summary: .*1 failed' "${output}"
  assert_match "quotes the retry" 'bazelisk run //scripts:push-template' "${stderr}"
  # The steps after the failed one still ran, which is what the summary claims.
  assert_match "reseed still ran" 'refresh-configs |' "$(cat "${SIBLING_LOG}")"
  assert_match "status still ran" 'prod-stack | status' "$(cat "${SIBLING_LOG}")"
}

@test "a sibling missing from the checkout fails the run" {
  prepare STUB_DIFF_OUT='README.md'
  rm -f "${ROOT_FAKE}/scripts/push-template.sh"
  run_cli
  [ "${status}" -eq 1 ]
  assert_match "names the missing file" 'push-template.sh is missing' "${stderr}"
}

@test "a tree that is not a checkout exits 5 before any step" {
  local root="${BATS_TEST_TMPDIR?}/unproven"
  mkdir -p "${root}/scripts/lib"
  cp "${SCRIPT}" "${root}/scripts/"
  cp "${REPO_ROOT}/scripts/lib/"*.sh "${root}/scripts/lib/"
  run --separate-stderr env -C "${BATS_TEST_TMPDIR?}" REPO_ROOT= \
    BUILD_WORKSPACE_DIRECTORY= GITHUB_WORKSPACE= \
    EVO_T1_UPDATE_STACK_REEXEC= EVO_T1_UPDATE_STACK_CHANGED= \
    bash "${root}/scripts/update-stack.sh"
  [ "${status}" -eq 5 ]
  assert_eq "no step ran" "" "$(cat "${SIBLING_LOG}")"
}

@test "inside a workspace the run warns about the daemon it is addressing" {
  prepare STUB_DIFF_OUT='README.md'
  export CODER_WORKSPACE_ID='9d62a19c-d5b1-4a0d'
  run_cli
  [ "${status}" -eq 0 ]
  assert_match "warns about the vantage" 'inside a Coder workspace' "${output}"
  assert_match "counts the warning" '1 warnings' "${output}"
}
