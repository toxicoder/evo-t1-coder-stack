#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## workspace.bats — hermetic coverage for scripts/lib/workspace.sh and
# scripts/new-workspace.sh.
#
# git is a per-test fake. docker, timeout, and coder are the shared stubs.
# Nothing here clones a remote or talks to a daemon.
#
# Usage: bazelisk test //tests:bats_workspace_test   (from any cwd)

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""

fake_git() {
  local bin="${BATS_TEST_TMPDIR?}/bin"
  mkdir -p "${bin}"
  cat >"${bin}/git" <<'FAKE_GIT'
#!/usr/bin/env bash
set -u
if [ -n "${STUB_LOG:-}" ]; then printf 'git %s\n' "$*" >>"${STUB_LOG}/git.log"; fi
shift 2
case "$*" in
  *clone*)
    if [ "${STUB_GIT_CLONE_RC:-0}" != 0 ]; then
      printf '%s\n' "${STUB_GIT_CLONE_ERR:-fatal: stub refused clone}" >&2
      exit "${STUB_GIT_CLONE_RC}"
    fi
    exit 0
    ;;
  *ls-tree*)
    if [ -n "${STUB_GIT_TREE_OUT:-}" ]; then printf '%s\n' "${STUB_GIT_TREE_OUT}"; fi
    exit "${STUB_GIT_TREE_RC:-0}"
    ;;
esac
exit 0
FAKE_GIT
  chmod 755 "${bin}/git"
}

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  export STUB_LOG="${BATS_TEST_TMPDIR}/stub-logs"
  mkdir -p "${STUB_LOG}"
  use_stubs docker timeout coder
  fake_git
}

source_libs() {
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/scripts/lib/common.sh"
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/scripts/lib/workspace.sh"
}

@test "workspace: sanitize_leaf lowercases, dashes, collapses, and trims" {
  source_libs
  [ "$(sanitize_leaf "ImageSharp")" = "imagesharp" ]
  [ "$(sanitize_leaf "Foo--Bar")" = "foo-bar" ]
  [ "$(sanitize_leaf "_foo_")" = "foo" ]
  [ "$(sanitize_leaf "a.b")" = "a-b" ]
  got="$(sanitize_leaf "Ünïcode")"
  assert_match "sanitized" '^[a-z0-9-]*$' "${got}"
}

@test "workspace: leaf_of_url drops the query, the fragment, and .git" {
  source_libs
  [ "$(leaf_of_url "https://github.com/foo/bar.git")" = "bar" ]
  [ "$(leaf_of_url "https://github.com/foo/bar?x=1")" = "bar" ]
  [ "$(leaf_of_url "https://github.com/foo/bar#code")" = "bar" ]
  [ "$(leaf_of_url "/srv/repos/my-tool")" = "my-tool" ]
}

@test "workspace: name_from_url starts with a letter and stays within 40 characters" {
  source_libs
  [ "$(name_from_url "https://github.com/foo/bar.git")" = "bar" ]
  [ "$(name_from_url "")" = "repo" ]
  [ "$(name_from_url "https://example.com/123-tools")" = "x123-tools" ]
  long="$(name_from_url "https://example.com/abcdefghijklmnopqrstuvwxyz0123456789abcdef")"
  [ "${#long}" -le 40 ]
  assert_match "leading letter" '^[a-z]' "${long}"
}

@test "workspace: clone_folder_of_url keeps the case the template will clone into" {
  source_libs
  [ "$(clone_folder_of_url "https://github.com/foo/ImageSharp.git")" = "ImageSharp" ]
  [ "$(name_from_url "https://github.com/foo/ImageSharp.git")" = "imagesharp" ]
  [ "$(clone_folder_of_url "/srv/repos/my_tool")" = "my_tool" ]
  [ "$(clone_folder_of_url "https://example.com/.hidden")" = "repo" ]
}

@test "workspace: probe_repo recognises a dev container and reports a miss as 3" {
  source_libs
  work="$(make_scratch)"
  export STUB_GIT_TREE_OUT=".devcontainer/devcontainer.json"
  rc=0
  probe_repo "${work}" "https://example.com/x/y.git" "${work}/repo" || rc=$?
  [ "${rc}" -eq 0 ]
  export STUB_GIT_TREE_OUT="README.md"
  rc=0
  probe_repo "${work}" "https://example.com/x/y.git" "${work}/repo" || rc=$?
  [ "${rc}" -eq 3 ]
}

@test "workspace: probe_repo returns 1 on a failed clone and 2 on a failed listing" {
  source_libs
  work="$(make_scratch)"
  export STUB_GIT_CLONE_RC=128
  rc=0
  probe_repo "${work}" "https://example.com/x/y.git" "${work}/repo" || rc=$?
  [ "${rc}" -eq 1 ]
  assert_match "clone flags" 'clone --quiet --depth 1 --no-checkout' "$(stub_log_last git)"
  assert_contains_file "probe.err" "${work}/probe.err" "stub refused clone"
  unset STUB_GIT_CLONE_RC
  export STUB_GIT_TREE_RC=1
  rc=0
  probe_repo "${work}" "https://example.com/x/y.git" "${work}/repo" || rc=$?
  [ "${rc}" -eq 2 ]
}

@test "workspace: probe_repo returns 0 for every dev container shape when the sentinel is absent" {
  source_libs
  work="$(make_scratch)"
  # Only .devcontainer/devcontainer.json, no sentinel — the ordinary foreign-repo case.
  export STUB_GIT_TREE_OUT=".devcontainer/devcontainer.json"
  rc=0
  probe_repo "${work}" "https://example.com/x/y.git" "${work}/repo" || rc=$?
  [ "${rc}" -eq 0 ]
  export STUB_GIT_TREE_OUT=$'README.md\n.github/devcontainers/devcontainer.json\nsrc/main.sh'
  rc=0
  probe_repo "${work}" "https://example.com/x/y.git" "${work}/repo" || rc=$?
  [ "${rc}" -eq 0 ]
  export STUB_GIT_TREE_OUT=$'README.md\ndevcontainer.yml'
  rc=0
  probe_repo "${work}" "https://example.com/x/y.git" "${work}/repo" || rc=$?
  [ "${rc}" -eq 0 ]
}

@test "workspace: probe_repo returns 3 when the contributor-env sentinel outranks the dev container" {
  source_libs
  work="$(make_scratch)"
  # This repo's own listing: the sentinel is tracked beside a real devcontainer.json.
  export STUB_GIT_TREE_OUT=$'README.md\n.devcontainer/contributor-env\n.devcontainer/devcontainer.json'
  rc=0
  probe_repo "${work}" "https://example.com/x/y.git" "${work}/repo" || rc=$?
  [ "${rc}" -eq 3 ]
  # The sentinel alone is still a miss.
  export STUB_GIT_TREE_OUT=".devcontainer/contributor-env"
  rc=0
  probe_repo "${work}" "https://example.com/x/y.git" "${work}/repo" || rc=$?
  [ "${rc}" -eq 3 ]
  # A sentinel below the repo root outranks it the same way.
  export STUB_GIT_TREE_OUT=$'pkg/.devcontainer/contributor-env\n.devcontainer/devcontainer.json'
  rc=0
  probe_repo "${work}" "https://example.com/x/y.git" "${work}/repo" || rc=$?
  [ "${rc}" -eq 3 ]
  # The name is anchored: a file merely starting with the sentinel name is not one.
  export STUB_GIT_TREE_OUT=".devcontainer/contributor-env-template"
  rc=0
  probe_repo "${work}" "https://example.com/x/y.git" "${work}/repo" || rc=$?
  [ "${rc}" -eq 0 ]
}

@test "repo: .devcontainer ships both devcontainer.json and the contributor-env sentinel" {
  # probe_repo's miss depends on the tracked sentinel, so a deleted sentinel must
  # not pass unnoticed. It is only visible here while the suite's data carries
  # .devcontainer/** (//:stack_data in the root BUILD.bazel).
  local dc="${REPO_ROOT}/.devcontainer"
  [[ -d ${dc} ]] || skip ".devcontainer/** is not in this suite's data; add it to //:stack_data so the sentinel cannot vanish unnoticed"
  [[ -f ${dc}/devcontainer.json ]]
  [[ -f ${dc}/contributor-env ]]
}

@test "new-workspace.sh: --dry-run stays on workspace for a repo shipping the sentinel" {
  export STUB_GIT_TREE_OUT=$'README.md\n.devcontainer/contributor-env\n.devcontainer/devcontainer.json'
  run --separate-stderr bash "${REPO_ROOT}/scripts/new-workspace.sh" --dry-run https://github.com/foo/evo-t1-coder-stack.git
  [ "${status}" -eq 0 ]
  assert_match "probe" '^probe:    no dev container found$' "${output}"
  assert_match "template" '^template: workspace$' "${output}"
}

@test "new-workspace.sh: --help prints the flag list and creates nothing" {
  run --separate-stderr bash "${REPO_ROOT}/scripts/new-workspace.sh" --help
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = "usage: bazelisk run //scripts:new-workspace -- [options] <git-url> [workspace-name]" ]
  assert_match "dry-run" '--dry-run' "${output}"
  [ "$(stub_log_count git)" -eq 0 ]
  [ "$(stub_log_count coder)" -eq 0 ]
}

@test "new-workspace.sh: --dry-run picks devcontainer when a dev container is tracked" {
  export STUB_GIT_TREE_OUT=".devcontainer/devcontainer.json"
  run --separate-stderr bash "${REPO_ROOT}/scripts/new-workspace.sh" --dry-run https://github.com/foo/ImageSharp.git
  [ "${status}" -eq 0 ]
  assert_match "probe" '^probe:    dev container found$' "${output}"
  assert_match "template" '^template: devcontainer$' "${output}"
  assert_match "name" '^name:     imagesharp$' "${output}"
  assert_match "clone folder" '/srv/coder-devcontainers/<workspace-id>/ImageSharp ' "${output}"
  [ "$(stub_log_count coder)" -eq 0 ]
}

@test "new-workspace.sh: --dry-run picks workspace when nothing is tracked" {
  export STUB_GIT_TREE_OUT="README.md"
  run --separate-stderr bash "${REPO_ROOT}/scripts/new-workspace.sh" --dry-run /srv/repos/my_tool
  [ "${status}" -eq 0 ]
  assert_match "probe" '^probe:    no dev container found$' "${output}"
  assert_match "template" '^template: workspace$' "${output}"
  assert_match "name" '^name:     my-tool$' "${output}"
  assert_match "clone folder" '/home/coder/workspace/my_tool ' "${output}"
  assert_match "would run" 'would run:' "${output}"
}

@test "new-workspace.sh: --devcontainer on a plain repo forces use_devcontainer=false" {
  export STUB_GIT_TREE_OUT="README.md"
  run --separate-stderr bash "${REPO_ROOT}/scripts/new-workspace.sh" --dry-run --devcontainer https://example.com/org/tool.git
  [ "${status}" -eq 0 ]
  assert_match "template" '^template: devcontainer$' "${output}"
  assert_match "toggle" 'use_devcontainer=false' "${output}"
}

@test "new-workspace.sh: --dind passes dind=true on the workspace template" {
  export STUB_GIT_TREE_OUT="README.md"
  run --separate-stderr bash "${REPO_ROOT}/scripts/new-workspace.sh" --dry-run --dind https://example.com/org/tool.git
  [ "${status}" -eq 0 ]
  assert_match "template" '^template: workspace$' "${output}"
  assert_match "dind" 'dind=true' "${output}"
}

@test "new-workspace.sh: a failed probe still picks workspace and quotes the error" {
  export STUB_GIT_CLONE_RC=128
  run --separate-stderr bash "${REPO_ROOT}/scripts/new-workspace.sh" --dry-run https://github.com/foo/bar.git
  [ "${status}" -eq 0 ]
  assert_match "failed" 'git said: "fatal: stub refused clone"' "${output}"
  assert_match "template" '^template: workspace$' "${output}"
}

@test "new-workspace.sh: a real create goes to the coder stub and the temp tree is removed" {
  work_parent="$(make_scratch)"
  export TMPDIR="${work_parent}"
  export STUB_GIT_TREE_OUT="README.md"
  run --separate-stderr bash "${REPO_ROOT}/scripts/new-workspace.sh" https://github.com/foo/ImageSharp.git
  [ "${status}" -eq 0 ]
  assert_match "create" 'coder create -t workspace' "${output}"
  assert_match "started" '^started imagesharp from template workspace$' "${output}"
  [ "$(stub_log_count coder)" -eq 1 ]
  [ -z "$(ls -A "${work_parent}")" ]
}

@test "new-workspace.sh: --additional-repos joins a comma list, trimming the spaces" {
  export STUB_GIT_TREE_OUT="README.md"
  run --separate-stderr bash "${REPO_ROOT}/scripts/new-workspace.sh" --dry-run \
    --additional-repos " https://github.com/foo/lib.git , https://github.com/foo/tool.git " \
    https://github.com/foo/app.git
  [ "${status}" -eq 0 ]
  assert_match "also line" '^also: +https://github.com/foo/lib.git,https://github.com/foo/tool.git ' "${output}"
  assert_match "joined list" 'parameter additional_repos=https://github.com/foo/lib.git,https://github.com/foo/tool.git' "${output}"
  assert_match "primary repo" 'parameter repo_url=https://github.com/foo/app.git' "${output}"
}

@test "new-workspace.sh: --additional-repos accepts a newline list as the same one string" {
  export STUB_GIT_TREE_OUT="README.md"
  run --separate-stderr bash "${REPO_ROOT}/scripts/new-workspace.sh" --dry-run \
    --additional-repos $'https://github.com/foo/lib.git\nhttps://github.com/foo/tool.git' \
    https://github.com/foo/app.git
  [ "${status}" -eq 0 ]
  assert_match "joined list" 'additional_repos=https://github.com/foo/lib.git,https://github.com/foo/tool.git' "${output}"
}

@test "new-workspace.sh: an empty --additional-repos keeps the single-repo default" {
  export STUB_GIT_TREE_OUT="README.md"
  run --separate-stderr bash "${REPO_ROOT}/scripts/new-workspace.sh" --dry-run \
    --additional-repos "" https://github.com/foo/app.git
  [ "${status}" -eq 0 ]
  # No list means no parameter: the create line carries repo_url and nothing else
  # beside use-parameter-defaults, and the probe clone still runs (clone + ls-tree).
  assert_not_match "no extras" 'additional_repos=' "${output}"
  assert_match "primary repo" 'parameter repo_url=https://github.com/foo/app.git' "${output}"
  [ "$(stub_log_count git)" -eq 2 ]
  assert_match "bare clone" 'clone --quiet --depth 1 --no-checkout' "$(stub_log git)"
}

@test "new-workspace.sh: a named repo is always passed as repo_url and clones to the documented path" {
  # Both coder.tf twins default repo_url to the empty string, so this CLI is the
  # only thing that names the repository for a create made here: drop the
  # parameter and the workspace boots on /home/coder with no clone at all. The
  # two templates document their own target (docs/coder-templates.md:1059) and
  # the leaf keeps the case git clones into.
  export STUB_GIT_TREE_OUT=".devcontainer/devcontainer.json"
  run --separate-stderr bash "${REPO_ROOT}/scripts/new-workspace.sh" --dry-run https://github.com/foo/ImageSharp.git
  [ "${status}" -eq 0 ]
  assert_match "repo_url parameter" 'parameter repo_url=https://github\.com/foo/ImageSharp\.git' "${output}"
  assert_match "devcontainer clone path" '/srv/coder-devcontainers/<workspace-id>/ImageSharp' "${output}"

  export STUB_GIT_TREE_OUT="README.md"
  run --separate-stderr bash "${REPO_ROOT}/scripts/new-workspace.sh" --dry-run https://github.com/foo/ImageSharp.git
  [ "${status}" -eq 0 ]
  assert_match "repo_url parameter" 'parameter repo_url=https://github\.com/foo/ImageSharp\.git' "${output}"
  assert_match "workspace clone path" '/home/coder/workspace/ImageSharp' "${output}"
}

@test "new-workspace.sh: --additional-repos with no value of its own is an error" {
  export STUB_GIT_TREE_OUT="README.md"
  run --separate-stderr bash "${REPO_ROOT}/scripts/new-workspace.sh" --dry-run \
    https://github.com/foo/app.git --additional-repos
  [ "${status}" -ne 0 ]
  # `die` reports on stderr (scripts/lib/common.sh), and `run --separate-stderr`
  # keeps stderr out of $output — so the error text is read from $stderr here.
  assert_match "usage" 'needs one or more git URLs' "${stderr}"
  [ "$(stub_log_count git)" -eq 0 ]
}

@test "startup render: an empty repository name performs no git clone" {
  # Both coder.tf twins default repo_url to "", so the create form starts blank
  # and that empty field is what a fresh workspace actually boots on. Drive the
  # clone stage instead of reading it: render it the way templatefile() would
  # (the primary if closes at column 0, so the first unindented fi ends the
  # slice), hand it the suite's logging git, and count what git saw. The two
  # run_clone lines prove the slice carries both clones, so the zero below
  # answers the empty-field guard rather than an empty render. The additional
  # list is nested inside that guard, so it stays uncloned too.
  local tpl stage runner
  tpl="${REPO_ROOT}/templates/workspace/startup.sh.tftpl"
  [[ -f ${tpl} ]] || skip "workspace startup template is absent"
  stage="${BATS_TEST_TMPDIR}/clone-stage.sh"
  # shellcheck disable=SC2016
  awk -v url='' -v extra='https://github.com/foo/lib.git' '
    index($0, "repo_url_raw=\"$(cat <<") == 1 { on = 1 }
    on && $0 == "${repo_url}" { print url; next }
    on && $0 == "${additional_repos}" { print extra; next }
    on { print }
    on && $0 == "fi" { exit }
  ' "${tpl}" >"${stage}"
  [[ -s ${stage} ]] || { echo "${tpl}: the render produced nothing" >&2; return 1; }
  # grep -F, not assert_contains_file: the pattern carries a literal "$repo_url_raw"
  # and that helper hands its needle to grep as a regular expression.
  run grep -F 'run_clone clone -- "$repo_url_raw" "$target"' "${stage}"
  [ "${status}" -eq 0 ]
  run grep -F 'run_clone clone -- "$extra_url" "$extra_target"' "${stage}"
  [ "${status}" -eq 0 ]

  # The boot helpers and set -u live above this slice in the real script; the
  # no-ops stand in so the stage runs alone.
  runner="${BATS_TEST_TMPDIR}/clone-stage-run.sh"
  {
    printf '%s\n' 'set -u' 'boot_phase() { :; }' 'boot_ok() { :; }' \
      'boot_note() { :; }' 'boot_err() { :; }' 'notes_materialize() { :; }'
    cat "${stage}"
  } >"${runner}"
  PATH="${BATS_TEST_TMPDIR}/bin:${PATH}" bash "${runner}"
  [ "$(stub_log_count git)" -eq 0 ]
}

@test "startup render: the writer-lane advisory names the alias the config pins" {
  # The boot says out loud what profile_table and is_unpinned_lane in
  # scripts/subagent-check.sh judge: writer pins that name a session-pinned alias put
  # a whole fan-out behind one box's streams. Slice the block out of each twin - both
  # are independent payload copies, so each is driven rather than grepped once - along
  # with the sub_prog reader it depends on, and answer from a fixture config so no
  # alias is ever copied into the twin itself.
  local twin tpl runner cfg
  for twin in workspace devcontainer; do
    tpl="${REPO_ROOT}/templates/${twin}/startup.sh.tftpl"
    [[ -f ${tpl} ]] || skip "templates/${twin}/startup.sh.tftpl is absent"
    # Both twins carry both sentences of the note, and neither may lose one silently.
    # grep -F, not assert_contains_file: the needles carry $, ( and ).
    run grep -F -e 'boot_note "subagent writers ride $sub_pinned (session-pinned: one box' "${tpl}"
    [ "${status}" -eq 0 ]
    run grep -F -e '--var grok_subagents_lane=agent-swarm puts a fan-out on every box (docs/troubleshooting.md#the-writer-roles-ride-a-session-pinned-lane)"' "${tpl}"
    [ "${status}" -eq 0 ]

    runner="${BATS_TEST_TMPDIR}/${twin}-lane-advisory.sh"
    {
      printf '%s\n' 'set -u' 'boot_note() { printf "note: %s\n" "$*"; }'
      grep -m1 '^  sub_prog=' "${tpl}"
      awk '/# writer-lane advisory:/{on=1} on{print} on && $0=="  fi"{exit}' "${tpl}"
    } >"${runner}"

    cfg="${BATS_TEST_TMPDIR}/${twin}-home/.grok"
    mkdir -p "${cfg}"

    # Every writer key on a session-pinned alias: the note, naming the alias the file
    # carries rather than one this suite remembers.
    printf '%s\n' '[subagents]' 'max_concurrent = 15' '' '[subagents.models]' \
      'general-purpose = "agent"' 'implementer = "agent"' 'documenter = "agent"' \
      'tester = "agent"' >"${cfg}/config.toml"
    run env HOME="${BATS_TEST_TMPDIR}/${twin}-home" bash "${runner}"
    [ "${status}" -eq 0 ]
    assert_match "${twin}: a fully pinned writer set is named" \
      'note: subagent writers ride agent \(session-pinned: one box.s streams are the useful width\) -- --var grok_subagents_lane=agent-swarm puts a fan-out on every box' \
      "${output}"

    # The shipped swarm lane places a wave on every box, so the boot stays quiet.
    printf '%s\n' '[subagents.models]' 'general-purpose = "agent-swarm"' \
      'implementer = "agent-swarm"' 'documenter = "agent-swarm"' \
      'tester = "agent-swarm"' >"${cfg}/config.toml"
    run env HOME="${BATS_TEST_TMPDIR}/${twin}-home" bash "${runner}"
    [ "${status}" -eq 0 ]
    [ -z "${output}" ]

    # One writer left on a pinned alias while the rest spread is the split the CLI
    # grades; the boot prints nothing for it, so a note here stays an advisory.
    printf '%s\n' '[subagents.models]' 'general-purpose = "agent-swarm"' \
      'implementer = "agent"' >"${cfg}/config.toml"
    run env HOME="${BATS_TEST_TMPDIR}/${twin}-home" bash "${runner}"
    [ "${status}" -eq 0 ]
    [ -z "${output}" ]

    # No pins at all is the unkeyed state, which has its own finding in the CLI, and
    # a boot note that named no alias would read as a lane nobody chose.
    printf '%s\n' '[subagents]' 'max_concurrent = 15' >"${cfg}/config.toml"
    run env HOME="${BATS_TEST_TMPDIR}/${twin}-home" bash "${runner}"
    [ "${status}" -eq 0 ]
    [ -z "${output}" ]
  done
}

@test "startup render: the boot advisory's lifted list is the CLI's UNPINNED_LANES" {
  # One question is judged from three independent copies of the same answer: the CLI
  # grades a writer pin against UNPINNED_LANES, and each startup twin's boot advisory
  # grades it against its own lifted=" ... " list. A lane added to one copy and not the
  # others leaves the CLI calling it pin-lifted while the boot calls it session-pinned,
  # and nothing goes red. Both sides are read here as data, so no alias is retyped and
  # the two copies cannot drift apart unnoticed. Comparing each twin against the CLI in
  # both directions also proves the twins match each other. All three sources are
  # mandatory, so an absent one fails instead of skipping: bats reports a skip as `ok`,
  # so a skip here would leave this guard green while it checked nothing.
  local cli tpl cli_lanes lifted twin a drift
  cli="${REPO_ROOT}/scripts/subagent-check.sh"
  [[ -f ${cli} ]] || { printf 'scripts/subagent-check.sh is absent\n' >&2; return 1; }
  cli_lanes="$(sed -n 's/^UNPINNED_LANES="\([^"]*\)"$/\1/p' "${cli}")"
  if [ -z "${cli_lanes}" ]; then
    printf 'no UNPINNED_LANES="..." assignment in %s\n' "${cli}" >&2
    return 1
  fi
  read -r -a cli_arr <<<"${cli_lanes}"
  if [ "${#cli_arr[@]}" -eq 0 ]; then
    printf '%s: UNPINNED_LANES names no lane\n' "${cli}" >&2
    return 1
  fi

  drift=""
  for twin in workspace devcontainer; do
    tpl="${REPO_ROOT}/templates/${twin}/startup.sh.tftpl"
    [[ -f ${tpl} ]] || { printf 'templates/%s/startup.sh.tftpl is absent\n' "${twin}" >&2; return 1; }
    lifted="$(sed -n 's/.*BEGIN{lifted="\([^"]*\)".*/\1/p' "${tpl}")"
    if [ -z "${lifted}" ]; then
      printf 'no BEGIN{lifted=" ... "} list in the boot advisory at %s\n' "${tpl}" >&2
      return 1
    fi
    read -r -a twin_arr <<<"${lifted}"
    if [ "${#twin_arr[@]}" -eq 0 ]; then
      printf '%s: the boot advisory lifted list names no lane\n' "${tpl}" >&2
      return 1
    fi
    # Both directions: the CLI's lanes the twin lost, and the twin's lanes the CLI
    # never heard of. The padded forms make this a whole-alias match, so agent-swarm
    # cannot satisfy the check for agent-swarm-fast.
    for a in "${cli_arr[@]}"; do
      case " ${lifted} " in
        *" ${a} "*) ;;
        *) drift="${drift}templates/${twin}/startup.sh.tftpl is missing ${a}, which scripts/subagent-check.sh lists
" ;;
      esac
    done
    for a in "${twin_arr[@]}"; do
      case " ${cli_lanes} " in
        *" ${a} "*) ;;
        *) drift="${drift}templates/${twin}/startup.sh.tftpl lists ${a}, which scripts/subagent-check.sh does not
" ;;
      esac
    done
    [ "${#twin_arr[@]}" -eq "${#cli_arr[@]}" ] ||
      drift="${drift}templates/${twin}/startup.sh.tftpl counts ${#twin_arr[@]} lanes against the CLI's ${#cli_arr[@]}
"
  done

  if [ -n "${drift}" ]; then
    printf 'the boot advisory and the CLI disagree about which lanes are pin-lifted:\n%s' "${drift}" >&2
    printf 'fix both copies together: UNPINNED_LANES in scripts/subagent-check.sh and lifted=" ... " in templates/workspace/startup.sh.tftpl and templates/devcontainer/startup.sh.tftpl\n' >&2
    return 1
  fi
}
