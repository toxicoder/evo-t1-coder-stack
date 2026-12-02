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

# boot_lane_notes <twin> <profile> -- run one twin's two subagent advisories against a
# fixture profile and print only what the boot notes. The region runs from the
# fleet-width comment to the else that closes the stack-marker branch; the only
# templatefile escape inside it is the lane note's $${sub_writer_lane}, so unescaping
# that is the whole of what render would do here. boot_note is the suite's own stub, the
# same stand-in the clone-stage test above uses, so the assertion is on the exact text
# the body hands the boot logger.
boot_lane_notes() {
  local twin="$1" profile="$2" home stage runner out
  home="${BATS_TEST_TMPDIR}/home-${twin}"
  mkdir -p "${home}/.grok"
  printf '%s\n' "${profile}" >"${home}/.grok/config.toml"
  stage="${BATS_TEST_TMPDIR}/lane-advisory-${twin}.sh"
  awk '/# fleet-width advisory:/{on = 1} on && /^else$/{exit} on{print}' \
    "${REPO_ROOT}/templates/${twin}/startup.sh.tftpl" >"${stage}"
  [[ -s ${stage} ]] || {
    echo "templates/${twin}/startup.sh.tftpl: no fleet-width advisory to slice from" >&2
    return 1
  }
  runner="${BATS_TEST_TMPDIR}/lane-advisory-${twin}-run.sh"
  {
    printf '%s\n' '#!/usr/bin/env bash' 'set -u' \
      'boot_note() { printf "boot_note: %s\n" "$*"; }'
    sed 's/\$\${/${/g' "${stage}"
  } >"${runner}"
  run env HOME="${home}" bash "${runner}"
  [ "${status}" -eq 0 ] || {
    echo "templates/${twin}: the advisory region exited ${status}" >&2
    printf '%s\n' "${output}" >&2
    return 1
  }
  out="$(printf '%s\n' "${output}" | grep '^boot_note: ' || true)"
  printf '%s' "${out}"
}

@test "startup boot: a pinned writer pin prints the lane note in both twins" {
  local twin notes profile
  # plan and architect ride the same pinned alias on purpose: neither writes, so
  # neither may put the note on the boot log. Width equals fleet-width, so the only
  # note that can print is the lane one.
  profile=$'[subagents]\n# fleet-width: 15\nmax_concurrent = 15\nmax_depth = 2\n\n[subagents.models]\ngeneral-purpose = "agent"\nexplore = "agent-explore"\nplan = "agent"\narchitect = "agent"\nimplementer = "agent"\ndocumenter = "agent"\ntester = "agent"\nreviewer = "agent-review"'
  for twin in workspace devcontainer; do
    notes="$(boot_lane_notes "${twin}" "${profile}")"
    assert_eq "templates/${twin}: one lane note, in the checker's words" \
      "boot_note: subagent writers ride agent (session-pinned: one box's streams are the useful width) -- --var grok_subagents_lane=agent-swarm puts a fan-out on every box (docs/troubleshooting.md#only-about-4-subagents-run-at-once-though-subagents-max_concurrent-says-15---the-writers-are-on-a-pinned-lane)" \
      "${notes}"
  done
}

@test "startup boot: the swarm lane and an unreadable pin print nothing" {
  local twin notes
  for twin in workspace devcontainer; do
    # Every writer rides the pin-lifted lane while the planner keeps its pin: the
    # state the render writes, and the one that must stay silent.
    notes="$(boot_lane_notes "${twin}" $'[subagents]\n# fleet-width: 15\nmax_concurrent = 15\n\n[subagents.models]\ngeneral-purpose = "agent-swarm"\nexplore = "agent-explore"\nplan = "agent"\narchitect = "agent"\nimplementer = "agent-swarm"\ndocumenter = "agent-swarm"\ntester = "agent-swarm"\nreviewer = "agent-review"')"
    assert_eq "templates/${twin}: a pinned planner is not a pinned writer" '' "${notes}"
    # A profile that predates the render has no pins to read, and a note that guesses
    # at a lane is worse than the silence this must answer with.
    notes="$(boot_lane_notes "${twin}" $'[subagents]\n# fleet-width: 15\nmax_concurrent = 15\nmax_depth = 2')"
    assert_eq "templates/${twin}: no pins, no note" '' "${notes}"
    # The veto list is space-delimited, not a substring test: an alias that merely
    # starts like a pin-lifted one is not on that lane and has to say so.
    notes="$(boot_lane_notes "${twin}" $'[subagents]\n# fleet-width: 15\nmax_concurrent = 15\n\n[subagents.models]\ngeneral-purpose = "agent-swar"')"
    assert_match "templates/${twin}: a near-miss alias is not the swarm lane" \
      'subagent writers ride agent-swar \(session-pinned' "${notes}"
  done
}

@test "startup boot: the lane note mirrors the checker's own rule" {
  # The boot body keeps a copy of two of the checker's constants because no boot path
  # reaches the CLI. Copies are only safe while something proves they agree, so both
  # come out of scripts/subagent-check.sh here rather than being written down again.
  local chk="${REPO_ROOT}/scripts/subagent-check.sh" twin block unpinned
  [[ -f ${chk} ]] || skip "scripts/subagent-check.sh is not in this suite's data"
  unpinned="$(sed -nE 's/^UNPINNED_LANES="([^"]*)".*/\1/p' "${chk}")"
  [[ -n ${unpinned} ]] || {
    echo "scripts/subagent-check.sh no longer names UNPINNED_LANES, so the boot's veto" >&2
    echo "list has nothing to be held against - move the constant or drop this pin" >&2
    return 1
  }
  for twin in workspace devcontainer; do
    block="$(awk '/# pinned-writer-lane advisory:/{on = 1} on{print} on && /^  fi$/{exit}' \
      "${REPO_ROOT}/templates/${twin}/startup.sh.tftpl")"
    [[ -n ${block} ]] || {
      echo "templates/${twin}/startup.sh.tftpl carries no pinned-writer-lane advisory" >&2
      return 1
    }
    printf '%s\n' "${block}" | grep -Fq -- " ${unpinned} " || {
      echo "templates/${twin}: the boot vetoes a different lane list than the checker's" >&2
      echo "checker: ${unpinned}" >&2
      return 1
    }
    printf '%s\n' "${block}" | grep -Fq -- '--var grok_subagents_lane=agent-swarm puts a fan-out on every box' || {
      echo "templates/${twin}: the remedy line is no longer the checker's own wording" >&2
      return 1
    }
    # The boot reads one key, so it has to be the key the checker reports as the
    # writer a fan-out gets when it names no type.
    assert_contains_file "templates/${twin}: both read the default writer's key" \
      "${chk}" 'profile_role_lane general-purpose'
  done
}
