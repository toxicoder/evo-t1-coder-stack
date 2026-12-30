#!/usr/bin/env bats
#
# ## seed-dev-env.bats - hermetic coverage for scripts/seed-dev-env.sh
#
# The contract pinned here: a contributor home is seeded from the same
# workspace templates startup uses, a marker-free config stays user-owned
# unless --force is set, --dry-run writes nothing and does not call gh, and
# no GitHub token is ever written into a seeded file. Every invocation passes
# --home under BATS_TEST_TMPDIR and points REPO_ROOT at a payload copy that
# is not this checkout, so notes_materialize cannot touch the real tree.
#
# The whole suite skips while scripts/seed-dev-env.sh is absent: a suite for
# a script that does not exist yet has no right to fail the gate.
#
# Usage: bazelisk test //tests:bats_seed_dev_env_test   (from any cwd)
# Safety: reads the template payloads and the script; writes only under the
# per-test scratch tree. git, when used, is real and only on that scratch.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
SCRIPT=""
SEED_ROOT=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  SCRIPT="${REPO_ROOT}/scripts/seed-dev-env.sh"
  if [ ! -f "${SCRIPT}" ]; then
    skip "scripts/seed-dev-env.sh is not in the tree"
  fi
  # CONTEXT7_API_KEY is a render input, not just a secret: a non-empty value keeps
  # the context7 lane in the rendered config. Clear it with the other pass-throughs
  # so the default-path assertions below see the keyless home.
  unset GH_TOKEN GITHUB_TOKEN CONTEXT7_API_KEY
  use_stubs gh
}

# payload_root — a checkout-shaped directory whose templates are this repo's,
# without this repo's .git, so a seed cannot materialize notes into the tree
# under test.
payload_root() {
  local dest
  dest="$(make_scratch)/repo"
  mkdir -p "${dest}"
  ln -s "${REPO_ROOT}/docker-compose.yml" "${dest}/docker-compose.yml"
  ln -s "${REPO_ROOT}/templates" "${dest}/templates"
  printf '%s' "${dest}"
}

# run_seed <home> [args...] — seed against an isolated payload root.
# SEED_ROOT is the payload root the invocation used.
run_seed() {
  local home="$1"
  shift
  SEED_ROOT="$(payload_root)"
  REPO_ROOT="${SEED_ROOT}" run bash "${SCRIPT}" --home "${home}" "$@"
}

# load_seed_api — pull every production function into this shell.
load_seed_api() {
  # shellcheck source=/dev/null
  source "${REPO_ROOT}/scripts/lib/common.sh"
  # shellcheck source=/dev/null
  source "${REPO_ROOT}/scripts/lib/config_seed.sh"
  # The seeder prices its `# fleet-width:` echo through the recipe lib, so the
  # function under test reaches fleet_stream_count by the same source the CLI uses.
  # shellcheck source=/dev/null
  source "${REPO_ROOT}/scripts/lib/spark_recipe.sh"
  # The two last-resort constants are the CLI's own, read off the script rather than
  # restated here, so a retune lands in the test in the same commit it lands in the CLI.
  DEFAULT_PARALLEL="$(sed -n 's/^DEFAULT_PARALLEL=\([1-9][0-9]*\)$/\1/p' "${SCRIPT}" |
    head -n 1)"
  DEFAULT_FLEET_WIDTH="$(sed -n 's/^DEFAULT_FLEET_WIDTH=\([1-9][0-9]*\)$/\1/p' "${SCRIPT}" |
    head -n 1)"
  # The two template-figure fallbacks likewise: the width and its ceiling are read
  # off templates/workspace/coder.tf, and these answer only such a run.
  DEFAULT_TEMPLATE_WIDTH="$(sed -n 's/^DEFAULT_TEMPLATE_WIDTH=\([1-9][0-9]*\)$/\1/p' "${SCRIPT}" |
    head -n 1)"
  DEFAULT_TEMPLATE_WIDTH_BOUND="$(
    sed -n 's/^DEFAULT_TEMPLATE_WIDTH_BOUND=\([1-9][0-9]*\)$/\1/p' "${SCRIPT}" | head -n 1
  )"
  # seed_render_grok_config looks up tftpl_strip_gates.awk next to SELF_DIR.
  SELF_DIR="${REPO_ROOT}/scripts"
  local name
  for name in \
    usage \
    resolve_repo_root \
    seed_read_template_number \
    seed_render_grok_config \
    seed_write_helpers \
    seed_write_notes_lib \
    seed_link_vscode_settings \
    seed_write_grok_config \
    seed_write_bashrc_path \
    seed_setup_git_credential \
    seed_install_git_hooks \
    seed_dev_env; do
    load_shell_function "${SCRIPT}" "${name}"
  done
}

# file_mode <path> — the permission bits, portable across GNU and BSD stat.
file_mode() {
  stat -c '%a' "$1" 2>/dev/null || stat -f '%OLp' "$1"
}

# assert_fixed <label> <path> <literal> — the file contains the literal text.
assert_fixed() {
  if ! grep -F -q -- "$3" "$2"; then
    printf 'FAIL: %s: %s lacks [%s]\n' "$1" "$2" "$3" >&2
    return 1
  fi
}

# assert_not_fixed <label> <path> <literal> — the file does not contain it.
assert_not_fixed() {
  if grep -F -q -- "$3" "$2"; then
    printf 'FAIL: %s: %s unexpectedly contains [%s]\n' "$1" "$2" "$3" >&2
    return 1
  fi
}

# assert_fixed_pair <label> <path> <above> <below> - <above> is the line printed
# directly above <below>. The fleet-width echo is read as the width's preceding
# line by both the boot advisory and //scripts:subagent-check, so two independent
# presences would pass a render that drifted the comment off the number.
assert_fixed_pair() {
  if ! grep -Fx -A1 -- "$3" "$2" | grep -Fx -- "$4" >/dev/null; then
    printf 'FAIL: %s: %s lacks [%s] on the line above [%s]\n' "$1" "$2" "$3" "$4" >&2
    return 1
  fi
}

# assert_settings_link <dest> <shared> — dest is a symlink to shared.
assert_settings_link() {
  if [ ! -L "$1" ]; then
    printf 'FAIL: not a symlink: %s\n' "$1" >&2
    return 1
  fi
  assert_eq "link target" "$2" "$(readlink "$1")"
}

# assert_grok_config_base <path> <litellm-url> -- what every rendered config
# promises, whichever optional lanes it declares. Both ownership spellings are
# pinned: the comment alone is not enough, because the CLI's settings writer
# drops comments and only the plain key survives that round trip.
assert_grok_config_base() {
  local file="$1" url="$2"
  assert_file_exists "config.toml" "${file}"
  assert_fixed "marker" "${file}" "managed-by: evo-t1-coder-stack"
  assert_fixed "toml marker" "${file}" "__evoT1Stack = true"
  assert_fixed "searxng" "${file}" "[mcp_servers.searxng]"
  assert_fixed "search url" "${file}" "SEARXNG_URL = \"http://host.docker.internal:8181\""
  assert_fixed "agent base url" "${file}" "base_url = \"${url}\""
  assert_fixed "default model" "${file}" 'default = "agent-turbo"'
  assert_fixed "affinity" "${file}" 'x-litellm-session-id" = "contributor"'
  assert_not_fixed "no if directive" "${file}" '%{if'
  assert_not_fixed "no endif directive" "${file}" '%{endif'
  assert_not_fixed "no github mcp" "${file}" '[mcp_servers.github]'
  assert_not_fixed "no ghp token" "${file}" 'ghp_'
  assert_not_fixed "no sk token" "${file}" 'sk-'
  assert_eq "config mode" "600" "$(file_mode "${file}")"
}

# assert_grok_config <path> <litellm-url> -- the contributor renderer contract
# for a home with no CONTEXT7_API_KEY: the docs lane stays dropped.
assert_grok_config() {
  local file="$1" url="$2"
  assert_grok_config_base "${file}" "${url}"
  assert_not_fixed "no context7 mcp" "${file}" '[mcp_servers.context7]'
}

# assert_grok_config_context7 <path> <home> -- the kept docs lane: declared, with
# its gate consumed, the key named but never valued, and the cache-proxy config
# path re-rooted under the seed home instead of the template's /home/coder.
assert_grok_config_context7() {
  local file="$1" home="$2"
  assert_fixed "context7 mcp" "${file}" '[mcp_servers.context7]'
  assert_fixed "context7 proxy binary" "${file}" \
    'command = "/opt/npm-global/bin/mcp-cache-proxy"'
  assert_fixed "context7 cache config" "${file}" \
    "args = [\"--config\", \"${home}/.grok/mcp-cache-proxy/config.json\"]"
  assert_fixed "context7 key unfolded" "${file}" \
    'env = { CONTEXT7_API_KEY = "$CONTEXT7_API_KEY" }'
  assert_not_fixed "no template home in the cache path" "${file}" \
    'args = ["--config", "/home/coder/.grok/mcp-cache-proxy/config.json"]'
  assert_not_fixed "doubled dollar not left behind" "${file}" '$${'
}

# assert_helpers <home> — both helpers exist, are executable, and unfolded.
assert_helpers() {
  local home="$1" helper
  for helper in grok-build-terminal vscode-terminal-tmux; do
    assert_file_exists "${helper}" "${home}/.grok/bin/${helper}"
    [ -x "${home}/.grok/bin/${helper}" ] || {
      printf 'FAIL: %s is not executable\n' "${helper}" >&2
      return 1
    }
    assert_fixed "unfolded folder" "${home}/.grok/bin/${helper}" '${folder}'
    assert_not_fixed "terraform dollar left doubled" "${home}/.grok/bin/${helper}" '$${folder}'
  done
}

# assert_contributor_home <home> <litellm-url> — the first-seed file set.
assert_contributor_home() {
  local home="$1" url="$2"
  assert_contains_file "tmux mouse" "${home}/.tmux.conf" 'set -g mouse off'
  assert_contains_file "tmux marker" "${home}/.tmux.conf" 'managed-by: evo-t1-coder-stack'
  assert_contains_file "settings marker" "${home}/.shared/vscode/settings.json" '__evoT1Stack'
  assert_fixed "settings url" "${home}/.shared/vscode/settings.json" "${url}"
  assert_file_exists "grok agents" "${home}/.grok/AGENTS.md"
  assert_file_exists "coder agents" "${home}/.coder/AGENTS.md"
  assert_file_exists "agents instructions" "${home}/.agents/INSTRUCTIONS.md"
  assert_file_exists "coder skill" "${home}/.coder/skills/grok-build-delegation/SKILL.md"
  assert_file_exists "agents skill" "${home}/.agents/skills/grok-build-delegation/SKILL.md"
  assert_file_exists "coder skill" "${home}/.coder/skills/ez-learn/SKILL.md"
  assert_file_exists "agents skill" "${home}/.agents/skills/ez-learn/SKILL.md"
  # ez-bazel-first belongs to the repository it converts, so a seeded home must
  # hold no copy of it at all: the global one advertised a Bazel gate to a session
  # working on a project that has none. Absence on its own would also pass a
  # manifest that merely lost the rows, so the retire list has to carry all six
  # paths -- that list is what turns a stack-owned leftover into one a reseed
  # deletes, and the marker guard that lets it is seed_retire_renamed() over the
  # states seed_target_owner() answers.
  local stale_target
  for stale_target in \
    '.coder/skills/ez-bazel-first/SKILL.md' \
    '.agents/skills/ez-bazel-first/SKILL.md' \
    '.coder/skills/ez-bazel-first/scripts/owned_files_check.py' \
    '.agents/skills/ez-bazel-first/scripts/owned_files_check.py' \
    '.coder/skills/ez-bazel-first/scripts/glob_budget.py' \
    '.agents/skills/ez-bazel-first/scripts/glob_budget.py'; do
    if [ -e "${home}/${stale_target}" ]; then
      printf 'FAIL: ez-bazel-first has no global home, %s/%s exists\n' \
        "${home}" "${stale_target}" >&2
      return 1
    fi
  done
  # shellcheck source=/dev/null
  source "${REPO_ROOT}/scripts/lib/config_seed.sh"
  local retired_lines
  retired_lines="$(seed_retired_targets)"
  [ "$(printf '%s\n' "${retired_lines}" | grep -c 'ez-bazel-first')" -eq 6 ] || {
    printf 'FAIL: seed_retired_targets does not carry the six global ez-bazel-first paths\n%s\n' \
      "${retired_lines}" >&2
    return 1
  }
  assert_file_exists "coder skill" "${home}/.coder/skills/ez-strong-types/SKILL.md"
  assert_file_exists "agents skill" "${home}/.agents/skills/ez-strong-types/SKILL.md"
  assert_file_exists "coder helper" \
    "${home}/.coder/skills/ez-strong-types/scripts/type_baseline.py"
  assert_file_exists "agents helper" \
    "${home}/.agents/skills/ez-strong-types/scripts/type_baseline.py"
  # The third repository-conversion command is a lone SKILL.md per home, like
  # the original trio: no helper to nest, but a missing twin is still a slash
  # command that silently does not exist for that consumer.
  assert_file_exists "coder skill" "${home}/.coder/skills/ez-trunk-based-repo/SKILL.md"
  assert_file_exists "agents skill" "${home}/.agents/skills/ez-trunk-based-repo/SKILL.md"
  assert_helpers "${home}"
  assert_contains_file "notes lib" "${home}/.grok/notes-setup.sh" 'managed-by: evo-t1-coder-stack'
  assert_grok_config "${home}/.grok/config.toml" "${url}"
  assert_settings_link "${home}/.local/share/code-server/User/settings.json" \
    "${home}/.shared/vscode/settings.json"
  assert_settings_link "${home}/.config/Code/User/settings.json" \
    "${home}/.shared/vscode/settings.json"
  assert_contains_file "bashrc path" "${home}/.bashrc" 'grok/bin'
}

# render_repo_body <dest> - the repository-tier seed body with its payload
# here-docs filled the way main.tf's interpolation fills them, written to
# <dest>/body.sh ready to run. The body takes the repository root from
# EVO_T1_WORKSPACE_ROOT, defaulting to the literal /home/coder/workspace, and
# the fixture points that variable at <dest>/workspace: writing into the real
# path would test the machine this test happens to run on, not the payload.
# The shipped default is pinned by the grep below, so a render that misses the
# variable fails here instead of seeding the machine.
render_repo_body() {
  local dest="$1" common="${REPO_ROOT}/templates/common"
  python3 - "${common}" "${dest}" <<'EVO_RENDER_REPO_BODY'
import pathlib
import sys

common, dest = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
body = (common / "stack-repo-skills.sh.tftpl").read_text()
# Terraform renders a template's `$${` as a literal `${` before it interpolates
# anything, and the body relies on that escape to keep its own shell braces out of
# the map. Undo it first, and through a sentinel, so a payload's own braces survive
# interpolation untouched exactly as they do on a real plan: leaving the escape in
# place hands sh `$$` (the pid) glued to a variable name, and every path it builds
# misses.
ESCAPED = "\x00terraform-escaped-brace\x00"
body = body.replace("$${", ESCAPED)
payloads = {
    "boot_log_lib": "boot-log.lib.sh",
    "ez_bazel_first_skill": "ez-bazel-first.SKILL.md",
    "ez_bazel_first_owned_files_check": "ez-bazel-first.owned_files_check.py",
    "ez_bazel_first_glob_budget": "ez-bazel-first.glob_budget.py",
    "stack_repo_commands_skill": "stack-repo-commands.SKILL.md",
}
for token, name in payloads.items():
    body = body.replace("${" + token + "}", (common / name).read_text().rstrip("\n"))
body = body.replace(ESCAPED, "${")
if "EVO_T1_WORKSPACE_ROOT:-/home/coder/workspace" not in body:
    sys.exit("FAIL: the body no longer defaults the repository root to /home/coder/workspace")
(dest / "body.sh").write_text(body)
EVO_RENDER_REPO_BODY
}

@test "seed-dev-env: ez-bazel-first seeds the repository tier and nowhere else" {
  # The one home this skill has left. alpha is a bzlmod repository, beta a git
  # folder with no Bazel module, gamma a Bazel repository whose SKILL.md someone
  # planted as a symlink -- the case cp must not follow.
  local scratch ws body
  scratch="$(make_scratch)"
  render_repo_body "${scratch}"
  body="${scratch}/body.sh"
  ws="${scratch}/workspace"
  mkdir -p "${ws}/alpha/.git" "${ws}/beta/.git" "${ws}/gamma/.git" "${ws}/delta/.git" \
    "${ws}/gamma/.grok/skills/ez-bazel-first" "${ws}/delta/.grok/skills/ez-bazel-first" \
    "${scratch}/home"
  : >"${ws}/alpha/MODULE.bazel"
  : >"${ws}/gamma/WORKSPACE"
  : >"${ws}/delta/MODULE.bazel"
  # A Bazel repository that already tracks its own copy of the runbook, marker and
  # all: the contract leaves a copy it does not own exactly as it found it.
  printf 'the repository wrote this runbook itself\n' \
    >"${ws}/delta/.grok/skills/ez-bazel-first/SKILL.md"
  printf 'the repository owns this file\n' >"${scratch}/planted.txt"
  ln -s "${scratch}/planted.txt" "${ws}/gamma/.grok/skills/ez-bazel-first/SKILL.md"

  run env HOME="${scratch}/home" TMPDIR="${scratch}" EVO_T1_WORKSPACE_ROOT="${ws}" sh "${body}"
  [ "${status}" -eq 0 ] || { printf '%s\n' "${output}" >&2; return 1; }

  # The Bazel repository gets the skill plus both helpers, nested under the skill
  # directory's own scripts/, and they are the payloads rather than placeholders.
  assert_contains_file "repo tier SKILL.md" \
    "${ws}/alpha/.grok/skills/ez-bazel-first/SKILL.md" 'name: ez-bazel-first'
  assert_contains_file "owned_files_check is the payload" \
    "${ws}/alpha/.grok/skills/ez-bazel-first/scripts/owned_files_check.py" 'def '
  assert_contains_file "glob_budget is the payload" \
    "${ws}/alpha/.grok/skills/ez-bazel-first/scripts/glob_budget.py" 'def '
  assert_match "the seed reports the copy" \
    'ok: ez-bazel-first SKILL.md into alpha' "${output}"

  # A git folder that names no Bazel module is skipped out loud, and nothing is
  # created under it -- not even the .grok directory.
  assert_match "the non-bazel folder is named" \
    'note: ez-bazel-first: beta is not a bazel repository, seeded nowhere' "${output}"
  [ ! -e "${ws}/beta/.grok" ] || {
    printf 'FAIL: the tier wrote into the non-bazel folder\n' >&2
    return 1
  }

  # A repository that tracks its own copy keeps it: the copy carries no stack
  # marker, so the body names it and writes nothing, which is the protection a
  # plain absence check used to give by accident and the contract now states.
  assert_match "the repository's own copy is named and spared" \
    "note: ez-bazel-first SKILL.md in delta is the repository's own" "${output}"
  assert_contains_file "the tracked runbook survived" \
    "${ws}/delta/.grok/skills/ez-bazel-first/SKILL.md" \
    'the repository wrote this runbook itself'

  # A planted link out of the checkout is refused, and counted: cp follows links,
  # so writing through one would replace a file this body does not own. A link
  # that resolves back into this checkout carries the note instead, which the
  # seeder's own suite covers. The count is what proves the guard reported
  # rather than quietly skipped.
  assert_match "the planted link is refused" \
    'warning: .*sits behind a symlink - left alone' "${output}"
  assert_match "the warning reaches the summary" \
    'summary: .*[1-9][0-9]* warnings, 0 failed' "${output}"
  assert_contains_file "the linked file is untouched" "${scratch}/planted.txt" \
    'the repository owns this file'

  # The reseed contract, per repository: the copy this body wrote carries the stack
  # marker, so the second boot compares it against the payload, finds it equal, and
  # writes nothing anywhere in the tier. A repository that tracked its own copy is
  # spared by the block above, and a drifted stack-owned copy would be refreshed --
  # which is why this run has to prove the unchanged case stays silent.
  local before="${scratch}/before.sha" after="${scratch}/after.sha"
  ( cd "${ws}" && find . -type f -exec sha256sum {} + | sort ) >"${before}"
  run env HOME="${scratch}/home" TMPDIR="${scratch}" EVO_T1_WORKSPACE_ROOT="${ws}" sh "${body}"
  [ "${status}" -eq 0 ] || { printf '%s\n' "${output}" >&2; return 1; }
  ( cd "${ws}" && find . -type f -exec sha256sum {} + | sort ) >"${after}"
  cmp -s "${before}" "${after}" || {
    printf 'FAIL: the second run wrote into the repository tier\n' >&2
    diff "${before}" "${after}" >&2
    return 1
  }
  assert_match "the second run finds the copy already current" \
    "ez-bazel-first SKILL.md in alpha already matches this build" "${output}"
}

@test "seed-dev-env: usage, an unknown option, and a bare --litellm-url" {
  run --separate-stderr bash "${SCRIPT}" --help
  [ "${status}" -eq 0 ]
  assert_match "help text" 'usage: bazelisk run //scripts:seed-dev-env --' "${output}"
  assert_match "pinned flags" '\[--home DIR\]' "${output}"

  run --separate-stderr bash "${SCRIPT}" -h
  [ "${status}" -eq 0 ]
  assert_match "short help" 'usage: bazelisk run //scripts:seed-dev-env --' "${output}"

  run --separate-stderr bash "${SCRIPT}" --bogus
  [ "${status}" -eq 1 ]
  assert_match "usage shown on a bad flag" 'usage: bazelisk run //scripts:seed-dev-env --' "${output}"
  assert_match "the bad flag is named" 'unknown option: --bogus' "${stderr}"

  run --separate-stderr bash "${SCRIPT}" --litellm-url
  [ "${status}" -eq 1 ]
  assert_match "missing url is a usage error" '--litellm-url needs a url' "${stderr}"
  assert_match "usage follows the missing url" 'usage: bazelisk run //scripts:seed-dev-env --' "${output}"

  load_shell_function "${SCRIPT}" usage
  run usage
  [ "${status}" -eq 0 ]
  assert_match "usage function" 'usage: bazelisk run //scripts:seed-dev-env --' "${output}"
}

@test "seed-dev-env: resolve_repo_root finds docker-compose.yml and rejects an unproven root" {
  load_shell_function "${SCRIPT}" resolve_repo_root

  local nowhere="${BATS_TEST_TMPDIR}/nowhere"
  local proven="${BATS_TEST_TMPDIR}/proven"
  mkdir -p "${nowhere}" "${proven}/scripts"
  printf 'x\n' >"${proven}/docker-compose.yml"

  REPO_ROOT=""
  GITHUB_WORKSPACE=""
  SELF_DIR="${nowhere}"
  cd "${nowhere}"

  run --separate-stderr resolve_repo_root
  [ "${status}" -eq 5 ]
  assert_match "an unresolvable root is reported" 'unresolvable repo root' "${stderr}"
  assert_match "the marker it wanted is named" 'need docker-compose.yml' "${stderr}"

  cd "${proven}"
  run --separate-stderr resolve_repo_root
  [ "${status}" -eq 0 ]
  assert_eq "the cwd marker is enough" "${proven}" "${output}"

  cd "${nowhere}"
  REPO_ROOT="${proven}"
  run --separate-stderr resolve_repo_root
  [ "${status}" -eq 0 ]
  assert_eq "an explicit REPO_ROOT wins" "${proven}" "${output}"

  REPO_ROOT=""
  SELF_DIR="${proven}/scripts"
  run --separate-stderr resolve_repo_root
  [ "${status}" -eq 0 ]
  assert_eq "the directory beside the script is enough" "${proven}/scripts/.." "${output}"
}

@test "seed-dev-env: --dry-run --home reports the plan and writes nothing" {
  local scratch home absent
  scratch="$(make_scratch)"
  home="${scratch}/home"
  mkdir -p "${home}"
  printf 'preexisting\n' >"${home}/keep.txt"
  local before_list="${scratch}/before.list" after_list="${scratch}/after.list"
  local before_sha="${scratch}/before.sha" after_sha="${scratch}/after.sha"
  (cd "${home}" && find . -print | sort) >"${before_list}"
  (cd "${home}" && find . -type f -exec sha256sum {} + | sort) >"${before_sha}"

  run_seed "${home}" --dry-run
  [ "${status}" -eq 0 ]
  assert_match "plan names a reseed" 'would re-materialize' "${output}"
  assert_match "helpers are part of the plan" 'grok-build-terminal: would re-materialize' "${output}"
  assert_match "notes lib is part of the plan" 'notes-setup.sh: would re-materialize' "${output}"
  assert_match "config is part of the plan" 'config.toml: would re-materialize' "${output}"
  [ "$(stub_log_count gh)" -eq 0 ]

  (cd "${home}" && find . -print | sort) >"${after_list}"
  (cd "${home}" && find . -type f -exec sha256sum {} + | sort) >"${after_sha}"
  cmp -s "${before_list}" "${after_list}"
  cmp -s "${before_sha}" "${after_sha}"

  absent="${scratch}/absent-home"
  run_seed "${absent}" --dry-run
  [ "${status}" -eq 0 ]
  [ ! -e "${absent}" ]
}

@test "seed-dev-env: a first seed into an empty home materializes the contributor set" {
  local scratch home
  scratch="$(make_scratch)"
  home="${scratch}/home"
  [ ! -e "${home}" ]

  run_seed "${home}"
  [ "${status}" -eq 0 ]
  [ -d "${home}" ]
  assert_contributor_home "${home}" "http://host.docker.internal:4000/v1"
  # No origin on the payload root: the library is copied, the clone is not touched.
  [ ! -e "${SEED_ROOT}/notes.md" ]
  assert_match "origin skip is a note" 'notes.md left unmaterialized' "${output}"

  run_seed "${home}"
  [ "${status}" -eq 0 ]
  [ "$(grep -c 'Grok Build CLI' "${home}/.bashrc")" -eq 1 ]
}

@test "seed-dev-env: --litellm-url is rendered into settings.json and config.toml" {
  local scratch home url
  scratch="$(make_scratch)"
  home="${scratch}/home"
  url="http://host.docker.internal:14000/v1"
  run_seed "${home}" --litellm-url "${url}"
  [ "${status}" -eq 0 ]
  assert_fixed "settings url" "${home}/.shared/vscode/settings.json" "${url}"
  assert_fixed "config url" "${home}/.grok/config.toml" "base_url = \"${url}\""
  assert_not_fixed "default port not baked in" "${home}/.grok/config.toml" "base_url = \"http://host.docker.internal:4000/v1\""
}

@test "seed-dev-env: a marker-free config.toml survives, and --force overwrites it" {
  local scratch home
  scratch="$(make_scratch)"
  home="${scratch}/home"
  mkdir -p "${home}/.grok"
  printf 'user = true\n' >"${home}/.grok/config.toml"

  run_seed "${home}"
  [ "${status}" -eq 0 ]
  assert_fixed "user config kept" "${home}/.grok/config.toml" 'user = true'
  assert_not_fixed "marker not added" "${home}/.grok/config.toml" 'managed-by: evo-t1-coder-stack'
  assert_not_fixed "toml marker not added" "${home}/.grok/config.toml" '__evoT1Stack = true'
  assert_match "config skip names --force" 'config.toml: user-owned, left alone \(--force overrides\)' "${output}"

  run_seed "${home}" --force
  [ "${status}" -eq 0 ]
  assert_match "force names the overwrite" 'OVERWRITTEN under --force' "${output}"
  assert_grok_config "${home}/.grok/config.toml" "http://host.docker.internal:4000/v1"
  assert_not_fixed "user body replaced" "${home}/.grok/config.toml" 'user = true'
}

@test "seed-dev-env: a comment-stripped config that keeps only the TOML key is still reseeded" {
  load_seed_api
  local scratch home dest
  scratch="$(make_scratch)"
  home="${scratch}/home"
  dest="${home}/.grok/config.toml"
  mkdir -p "${home}/.grok"
  # What `grok mcp add` leaves behind: that writer re-serializes the file and
  # drops every comment line, so the plain key is all that still says the stack
  # owns it. Such a file must not fall into the user-owned bucket.
  printf '%s\n' '__evoT1Stack = true' 'default = "old"' '' '[cli]' 'installer = "kept"' >"${dest}"

  run seed_write_grok_config "${home}" "${REPO_ROOT}" 0 0
  [ "${status}" -eq 0 ]
  assert_not_match "key-only config is not user-owned" 'user-owned, left alone' "${output}"
  assert_match "key-only config is reseeded" 'config.toml: re-materialized' "${output}"
  assert_fixed "cli carried" "${dest}" 'installer = "kept"'
  assert_not_fixed "old default dropped" "${dest}" 'default = "old"'
  assert_fixed "toml marker rewritten" "${dest}" '__evoT1Stack = true'
}

@test "seed-dev-env: a marker-free tmux.conf survives without --force" {
  local scratch home
  scratch="$(make_scratch)"
  home="${scratch}/home"
  mkdir -p "${home}"
  # A value the stack never writes, so the pair below cannot pass off a reseed.
  printf 'set -g mouse on\n' >"${home}/.tmux.conf"

  run_seed "${home}"
  [ "${status}" -eq 0 ]
  assert_fixed "user tmux kept" "${home}/.tmux.conf" 'set -g mouse on'
  assert_not_fixed "stack tmux not written" "${home}/.tmux.conf" 'managed-by: evo-t1-coder-stack'
  assert_match "tmux skip names --force" 'user-owned, left alone \(--force overrides\)' "${output}"
}

@test "seed-dev-env: seed_render_grok_config drops gated blocks and unfolds" {
  load_seed_api
  local scratch out
  scratch="$(make_scratch)"
  out="${scratch}/config.toml"
  GH_TOKEN='SECRETVAL-ghp_example-sk-leak' \
    seed_render_grok_config "${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl" "${out}"
  assert_grok_config "${out}" "http://host.docker.internal:4000/v1"
  assert_not_fixed "token value not rendered" "${out}" 'SECRETVAL'
  assert_not_fixed "doubled dollar not left behind" "${out}" '$${'
  assert_not_fixed "no shell default left in toml" "${out}" '${SEARXNG_URL'

  SEARXNG_URL='http://host.docker.internal:18181' \
    seed_render_grok_config "${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl" "${out}"
  assert_fixed "SEARXNG_URL env wins" "${out}" 'SEARXNG_URL = "http://host.docker.internal:18181"'
  assert_not_fixed "default search assignment dropped" "${out}" \
    'SEARXNG_URL = "http://host.docker.internal:8181"'
}

@test "seed-dev-env: a gate shape the stripper does not know aborts the seed loudly" {
  # The newest gate in the template is the one a future twin edit is likeliest
  # to re-spell. An else the stripper does not recognize eats the file from
  # that line on, so a seeded home loses its width and its whole [subagents]
  # table; a gate no rule knows keeps its directives, which a laptop parser
  # would meet. The render fails the seed on either drift rather than
  # shipping it.
  load_seed_api
  local scratch out tpl
  scratch="$(make_scratch)"
  out="${scratch}/config.toml"
  tpl="${scratch}/grok-config.toml.tftpl"

  # The truncated shape: the fleet gate's else carries no tilde, so the
  # strip's else rule never fires and everything from the if line on is eaten.
  printf '%s\n' \
    '[subagents]' \
    'enabled = true' \
    '%{if grok_fleet_note != ""~}' \
    '# fleet-width: ${grok_subagent_fleet_width} (${grok_fleet_note})' \
    '%{else}' \
    '# fleet-width: ${grok_subagent_fleet_width}' \
    '%{endif~}' \
    'max_concurrent = ${grok_subagent_max_concurrent}' >"${tpl}"
  if seed_render_grok_config "${tpl}" "${out}"; then
    echo "the mis-spelled gate seeded a config the strip truncated" >&2
    [ -f "${out}" ] && sed -n '1,20p' "${out}" >&2
    return 1
  fi
  [ ! -f "${out}" ] || {
    echo "the aborted seed left a partial config at ${out}" >&2
    return 1
  }

  # The leaked shape: the fleet gate strips clean, but a gate no rule knows
  # keeps its directives beside the width line the render must carry.
  printf '%s\n' \
    '[subagents]' \
    'enabled = true' \
    '%{if grok_fleet_note != ""~}' \
    '# fleet-width: ${grok_subagent_fleet_width} (${grok_fleet_note})' \
    '%{else~}' \
    '# fleet-width: ${grok_subagent_fleet_width}' \
    '%{endif~}' \
    '%{if unknown_gate~}' \
    'x = 1' \
    '%{endif~}' \
    'max_concurrent = ${grok_subagent_max_concurrent}' >"${tpl}"
  if seed_render_grok_config "${tpl}" "${out}"; then
    echo "the unrecognized gate seeded a config with its directives behind" >&2
    [ -f "${out}" ] && grep -n '%{' "${out}" >&2
    return 1
  fi
}

@test "seed-dev-env: the fan-out width ships its own 24 and the fleet key only echoes" {
  load_seed_api
  local scratch out tpl notes
  scratch="$(make_scratch)"
  out="${scratch}/config.toml"
  tpl="${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl"

  # The shipped default puts the writers on the unpinned swarm lane, so the width
  # is the fleet's rather than one box's, and reads each role's own alias: a
  # reader on the cheap lane, a planner on the parent's, a skeptic on the deep
  # one. A fan-out that left the writers on the parent's model would queue behind
  # one box.
  seed_render_grok_config "${tpl}" "${out}"
  assert_fixed "default writers on the swarm lane" "${out}" 'general-purpose = "agent-swarm"'
  assert_fixed "default implementers on the swarm lane" "${out}" 'implementer = "agent-swarm"'
  assert_fixed "default testers on the swarm lane" "${out}" 'tester = "agent-swarm"'
  assert_fixed "explore lane" "${out}" 'explore = "agent-explore"'
  assert_fixed "explorer agent lane" "${out}" 'explorer = "agent-explore"'
  assert_fixed "plan lane" "${out}" 'plan = "agent"'
  assert_fixed "architect agent lane" "${out}" 'architect = "agent"'
  assert_fixed "reviewer lane" "${out}" 'reviewer = "agent-review"'
  assert_fixed "security-auditor lane" "${out}" 'security-auditor = "agent-review"'
  assert_fixed "width takes the fleet width" "${out}" 'max_concurrent = 24'
  # The ceiling the fleet was built at is echoed on the width's own line, so the
  # two numbers a reader compares are the two numbers on the file's face.
  assert_fixed_pair "fleet width echoed above the width" "${out}" \
    '# fleet-width: 24' 'max_concurrent = 24'
  # Every token the template carries must be substituted here, or a contributor
  # home gets a literal ${...} where a model id belongs.
  assert_not_fixed "no unsubstituted template token" "${out}" '${grok_'

  # Naming the lane by hand is the path a template --var takes, so it has to render
  # exactly what the default gives: three Spark boxes at PARALLEL 8 each is the
  # width that keeps the fleet busy, and each reader, planner and skeptic stays on
  # its own alias.
  GROK_SUBAGENTS_LANE='agent-swarm' seed_render_grok_config "${tpl}" "${out}"
  assert_fixed "swarm lane for the writers" "${out}" 'general-purpose = "agent-swarm"'
  assert_fixed "swarm lane for the implementers" "${out}" 'implementer = "agent-swarm"'
  assert_fixed "reader lane survives the writer lane" "${out}" 'explore = "agent-explore"'
  assert_fixed "skeptic lane survives the writer lane" "${out}" 'reviewer = "agent-review"'
  assert_fixed "swarm width" "${out}" 'max_concurrent = 24'

  # Each role knob is its own rollback, so a proxy that has not reloaded the new
  # aliases can be stepped around one role at a time.
  GROK_EXPLORE_LANE='agent-low' GROK_PLAN_LANE='agent-medium' \
    GROK_REVIEW_LANE='agent-xhigh' seed_render_grok_config "${tpl}" "${out}"
  assert_fixed "explore lane override" "${out}" 'explore = "agent-low"'
  assert_fixed "plan lane override" "${out}" 'plan = "agent-medium"'
  assert_fixed "architect follows the plan lane" "${out}" 'architect = "agent-medium"'
  assert_fixed "review lane override" "${out}" 'reviewer = "agent-xhigh"'
  assert_fixed "auditor follows the review lane" "${out}" 'security-auditor = "agent-xhigh"'
  assert_fixed "writer lane untouched by the role overrides" "${out}" 'general-purpose = "agent-swarm"'

  # An explicit width wins over the derivation in both directions. The number has to
  # differ from both derived widths: asserting 24 here is also what the lane derives on
  # its own, so that case would survive an override that never fired.
  GROK_SUBAGENTS_LANE='agent-swarm' GROK_SUBAGENT_MAX_CONCURRENT='11' \
    seed_render_grok_config "${tpl}" "${out}"
  assert_fixed "explicit width wins on the swarm lane" "${out}" 'max_concurrent = 11'
  GROK_SUBAGENTS_LANE='agent' GROK_SUBAGENT_MAX_CONCURRENT='2' \
    seed_render_grok_config "${tpl}" "${out}"
  assert_fixed "explicit width wins on a pinned lane" "${out}" 'max_concurrent = 2'
  # The mismatch is the case the echo exists for: an override that outlived the
  # template which set it has to stay legible against the fleet's 24.
  assert_fixed_pair "the echo keeps the fleet's 24 under an override" "${out}" \
    '# fleet-width: 24' 'max_concurrent = 2'

  # The rollback lane pins the writers to one box; it does not narrow the fleet's
  # width. agent-swarm is ungated in the render, so a session whose default lane is
  # pinned can still name it on any spawn, and sizing the session at one box's
  # PARALLEL would cap a swarm the contributor had only to ask for. The narrow
  # queue is the explicit knob two cases above, not a side effect of the lane.
  GROK_SUBAGENTS_LANE='agent' seed_render_grok_config "${tpl}" "${out}"
  assert_fixed "pinned lane for the writers" "${out}" 'general-purpose = "agent"'
  assert_fixed "pinned lane stays swarm-sized" "${out}" 'max_concurrent = 24'

  # GROK_SWARM_WIDTH is the fleet's own ceiling: it renders the `# fleet-width:`
  # line beside the width and nothing else, because the width ships its own 24.
  # The 7 is what catches a seeder that still derived the width from this key --
  # every other case in this file renders 24 either way.
  GROK_SWARM_WIDTH='7' seed_render_grok_config "${tpl}" "${out}"
  assert_fixed "the fleet width key leaves the width alone" "${out}" 'max_concurrent = 24'
  # And it moves the echo with it: an echo hard-coded to 24 passes every case
  # above, so this is the one that proves the token is substituted, not written.
  assert_fixed_pair "the echo follows the fleet width key" "${out}" \
    '# fleet-width: 7' 'max_concurrent = 24'

  # The two knobs are independent, which is what the pair is for: the explicit
  # width owns max_concurrent while the fleet key keeps echoing the ceiling the
  # fleet was built at, so a hand-narrowed home still says so on its own face.
  # Neither number is the shipped 24, so neither line passes by default.
  GROK_SWARM_WIDTH='7' GROK_SUBAGENT_MAX_CONCURRENT='11' \
    seed_render_grok_config "${tpl}" "${out}"
  assert_fixed "the explicit width owns the width" "${out}" 'max_concurrent = 11'
  assert_fixed_pair "the echo follows the fleet under an explicit width" "${out}" \
    '# fleet-width: 7' 'max_concurrent = 11'

  # A value sed could not substitute safely is refused out loud, and the width
  # still comes out of the lane rather than rendering a broken TOML integer.
  notes="$(GROK_SUBAGENTS_LANE='bad lane|pipe' GROK_SUBAGENT_MAX_CONCURRENT='many' \
    seed_render_grok_config "${tpl}" "${out}" 2>&1)"
  assert_match "lane refused" 'is not a model id' "${notes}"
  assert_match "width refused" 'is not a count' "${notes}"
  assert_fixed "lane fell back" "${out}" 'general-purpose = "agent-swarm"'
  assert_fixed "width fell back with the lane" "${out}" 'max_concurrent = 24'

  # The same refusal guards each role knob, so one bad value cannot render a
  # model id the proxy has never heard of.
  notes="$(GROK_EXPLORE_LANE='two words' GROK_PLAN_LANE='a|b' GROK_REVIEW_LANE=' ' \
    seed_render_grok_config "${tpl}" "${out}" 2>&1)"
  assert_match "explore lane refused" 'GROK_EXPLORE_LANE' "${notes}"
  assert_match "plan lane refused" 'GROK_PLAN_LANE' "${notes}"
  assert_match "review lane refused" 'GROK_REVIEW_LANE' "${notes}"
  seed_render_grok_config "${tpl}" "${out}" >/dev/null 2>&1
  assert_fixed "explore lane fell back" "${out}" 'explore = "agent-explore"'
  assert_fixed "plan lane fell back" "${out}" 'plan = "agent"'
  assert_fixed "review lane fell back" "${out}" 'reviewer = "agent-review"'

  # The ceiling is the fleet's, so an absurd width is clamped where it is stated.
  notes="$(GROK_SUBAGENT_MAX_CONCURRENT='9999' \
    seed_render_grok_config "${tpl}" "${out}" 2>&1)"
  assert_match "width clamped" 'past the fleet' "${notes}"
  assert_fixed "clamped width" "${out}" 'max_concurrent = 64'
}

@test "seed-dev-env: the fleet-width echo is derived when a fleet is reachable" {
  # The seeder used to type the ceiling into the render. It now asks
  # fleet_stream_count -- the deployments the pin-lifted alias places, times each
  # box's PARALLEL -- so a fleet that grows moves a contributor home's echo with it.
  # Two boxes at PARALLEL 3 is 6, a number no copy of this file ships, which is what
  # makes the assertion prove derivation rather than agreement with a remembered 24.
  load_seed_api
  local real scratch root out recipe notes
  real="${REPO_ROOT}"
  scratch="$(make_scratch)"
  out="${scratch}/config.toml"
  root="${scratch}/fleet"
  mkdir -p "${root}/litellm" "${root}/scripts"
  : >"${root}/docker-compose.yml"
  printf 'model_list:\n' >"${root}/litellm/config.yaml"
  printf '  - model_name: x\n    litellm_params:\n      id: agent-swarm-spark-a\n' \
    >>"${root}/litellm/config.yaml"
  printf '  - model_name: y\n    litellm_params:\n      id: agent-swarm-spark-b\n' \
    >>"${root}/litellm/config.yaml"
  printf 'keys="PARALLEL=3 CONTEXT=262144"\n' >"${scratch}/recipe.sh"

  REPO_ROOT="${root}" LITELLM_CONFIG="${root}/litellm/config.yaml" \
    SPARK_RECIPE="${scratch}/recipe.sh" \
    seed_render_grok_config "${real}/templates/workspace/grok-config.toml.tftpl" "${out}"
  assert_fixed_pair "the echo is the derived product" "${out}" \
    '# fleet-width: 6' 'max_concurrent = 24'

  # The operator's own knob still outranks the derivation, which is the whole point
  # of a rank: a shared fleet is narrowed by the person who shares it.
  REPO_ROOT="${root}" LITELLM_CONFIG="${root}/litellm/config.yaml" \
    SPARK_RECIPE="${scratch}/recipe.sh" GROK_SWARM_WIDTH='7' \
    seed_render_grok_config "${real}/templates/workspace/grok-config.toml.tftpl" "${out}"
  assert_fixed_pair "the named width wins over the derived one" "${out}" \
    '# fleet-width: 7' 'max_concurrent = 24'

  # And a fleet that cannot be read says so instead of silently printing the
  # constant: the note is what tells an operator the number on the file's face is a
  # shape, not a measurement.
  notes="$(REPO_ROOT="${scratch}/nowhere" LITELLM_CONFIG="${scratch}/nowhere/config.yaml" \
    SPARK_RECIPE="${scratch}/nowhere/recipe.sh" \
    seed_render_grok_config "${real}/templates/workspace/grok-config.toml.tftpl" "${out}" 2>&1)"
  assert_match "an unreachable fleet is named out loud" \
    'no reachable checkout to price the fleet on' "${notes}"
  assert_fixed "and the echo still lands, on the documented constant" "${out}" \
    "# fleet-width: ${DEFAULT_FLEET_WIDTH}"
}

@test "seed-dev-env: the nesting depth takes the env unless the env says otherwise" {
  load_seed_api
  local scratch out tpl notes
  scratch="$(make_scratch)"
  out="${scratch}/config.toml"
  tpl="${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl"

  # The shipped default nests one level under the parent, which is what lets a
  # child fan out read-only mappers of its own instead of paying a parent round
  # trip. A home that never sets the env has to land there, not on 1.
  seed_render_grok_config "${tpl}" "${out}"
  assert_fixed "default depth" "${out}" 'max_depth = 2'

  # 1 is the rollback, and the value deliberately differs from the default: an
  # override asserted at the number it already renders proves nothing.
  GROK_SUBAGENT_MAX_DEPTH='1' seed_render_grok_config "${tpl}" "${out}"
  assert_fixed "explicit depth wins" "${out}" 'max_depth = 1'

  # The ceiling is where the knob is read, so a typo renders a tree the fleet can
  # pay for rather than a runaway one. A depth-2 child holds a stream too.
  notes="$(GROK_SUBAGENT_MAX_DEPTH='9' seed_render_grok_config "${tpl}" "${out}" 2>&1)"
  assert_match "depth clamped" 'GROK_SUBAGENT_MAX_DEPTH.*past the nesting ceiling' "${notes}"
  assert_fixed "clamped depth" "${out}" 'max_depth = 3'

  # A value sed could not substitute safely is refused out loud, and the render
  # keeps the shipped depth rather than emitting a broken TOML integer.
  notes="$(GROK_SUBAGENT_MAX_DEPTH='many' seed_render_grok_config "${tpl}" "${out}" 2>&1)"
  assert_match "depth refused" 'GROK_SUBAGENT_MAX_DEPTH.*is not a count' "${notes}"
  assert_fixed "depth fell back with the note" "${out}" 'max_depth = 2'
}

@test "seed-dev-env: the ui theme takes the env and auto renders the CLI's pair" {
  load_seed_api
  local scratch out tpl notes
  scratch="$(make_scratch)"
  out="${scratch}/config.toml"
  tpl="${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl"

  # The template gates the CLI's dark/light pair behind the literal auto, so the
  # seed resolves that gate with its own two-branch sed. A fixed name is one line
  # and nothing else, so the gated body has to leave with both directives; the
  # name asserted is one the default is not, so this cannot pass by ignoring env.
  GROK_THEME='nord' seed_render_grok_config "${tpl}" "${out}"
  assert_fixed "fixed theme" "${out}" 'theme = "nord"'
  assert_not_fixed "gated pair dropped" "${out}" 'auto_dark_theme'
  assert_not_fixed "no directive left by the fixed branch" "${out}" '%{'

  # auto is the CLI's follow-the-appearance value and the pair only works
  # alongside it, so there the body stays and only the gate lines go.
  GROK_THEME='auto' seed_render_grok_config "${tpl}" "${out}"
  assert_fixed "auto theme" "${out}" 'theme = "auto"'
  assert_fixed "the dark half of the pair" "${out}" 'auto_dark_theme = "groknight"'
  assert_fixed "the light half of the pair" "${out}" 'auto_light_theme = "grokday"'
  assert_not_fixed "no directive left by the auto branch" "${out}" '%{'

  # The no-env render has to land on the coder_parameter default, so a laptop
  # with nothing set agrees with a workspace created off the form's default.
  seed_render_grok_config "${tpl}" "${out}"
  assert_fixed "default theme" "${out}" 'theme = "grokbuild"'

  # A value sed could not substitute safely is refused out loud, and the render
  # keeps the shipped theme rather than writing prose into the TOML.
  notes="$(GROK_THEME='two words' seed_render_grok_config "${tpl}" "${out}" 2>&1)"
  assert_match "theme refused" "GROK_THEME='two words' is not a theme name" "${notes}"
  assert_fixed "theme fell back with the note" "${out}" 'theme = "grokbuild"'
  assert_not_fixed "refused value never reaches the file" "${out}" 'two words'
}

@test "seed-dev-env: the approval mode ships always-approve when the env is unset" {
  load_seed_api
  local scratch out tpl
  scratch="$(make_scratch)"
  out="${scratch}/config.toml"
  tpl="${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl"

  # The key is unconditional in the twin, so a home that never names a mode has
  # to land on the value the create form ships, not on whatever the CLI guesses.
  seed_render_grok_config "${tpl}" "${out}"
  assert_fixed "default mode" "${out}" 'permission_mode = "always-approve"'

  # A placeholder the sed chain does not name survives verbatim, and a bare
  # ${...} is not a TOML value. The twin names the key in prose too, so the
  # assertion pins the whole placeholder, dollar and braces included.
  assert_not_fixed "placeholder substituted" "${out}" '${grok_permission_mode}'
}

@test "seed-dev-env: the approval mode takes the env" {
  load_seed_api
  local scratch out tpl
  scratch="$(make_scratch)"
  out="${scratch}/config.toml"
  tpl="${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl"

  # auto is in the accepted set and is not the shipped default, so this cannot
  # pass by ignoring the env the way the default asserted at the default could.
  GROK_PERMISSION_MODE='auto' seed_render_grok_config "${tpl}" "${out}"
  assert_fixed "explicit mode wins" "${out}" 'permission_mode = "auto"'
}

@test "seed-dev-env: the approval mode accepts exactly the create form's four values" {
  load_seed_api
  local scratch out tpl notes mode
  scratch="$(make_scratch)"
  out="${scratch}/config.toml"
  tpl="${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl"

  # The guard's set is that form's own option list. A name dropped from the
  # alternation falls back here in silence while the form still offers it, so
  # each of the four renders and has to arrive unrefused.
  for mode in default ask auto always-approve; do
    notes="$(GROK_PERMISSION_MODE="${mode}" seed_render_grok_config "${tpl}" "${out}" 2>&1)"
    assert_not_match "${mode} accepted" 'is not an approval mode' "${notes}"
    assert_fixed "mode ${mode}" "${out}" "permission_mode = \"${mode}\""
  done
}

@test "seed-dev-env: an approval mode outside the set is refused and the default stands" {
  load_seed_api
  local scratch out tpl notes
  scratch="$(make_scratch)"
  out="${scratch}/config.toml"
  tpl="${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl"

  # Same shape as every other knob here: the refusal is a note, never a die, and
  # the render keeps the shipped mode. The value starts with an accepted one, so
  # a guard whose anchor slipped would let it through and fail here instead.
  notes="$(GROK_PERMISSION_MODE='auto-approved' seed_render_grok_config "${tpl}" "${out}" 2>&1)"
  assert_match "mode refused" \
    "GROK_PERMISSION_MODE='auto-approved' is not an approval mode - using always-approve" "${notes}"
  assert_fixed "mode fell back with the note" "${out}" 'permission_mode = "always-approve"'
  assert_not_fixed "refused value never reaches the file" "${out}" 'auto-approved'
}

@test "seed-dev-env: the config the approval mode lands in is valid TOML" {
  load_seed_api
  python3 -c 'import tomllib' >/dev/null 2>&1 || skip "tomllib is not available (needs Python 3.11+)"
  local scratch out tpl
  scratch="$(make_scratch)"
  out="${scratch}/config.toml"
  tpl="${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl"

  # The seed owns the [ui] table outright, so a mode that arrived unquoted or a
  # directive left behind is a config the CLI silently reads none of. The
  # cheapest catch is the parser that reader uses.
  seed_render_grok_config "${tpl}" "${out}"
  python3 -c 'import tomllib,sys; tomllib.load(open(sys.argv[1],"rb"))' "${out}" || {
    printf 'FAIL: %s: the rendered config is not valid TOML, [ui] reads:\n%s\n' \
      "${tpl}" "$(grep -n -A3 '^\[ui\]' "${out}")" >&2
    return 1
  }
}

@test "seed-dev-env: the contributor render drops the [ui.notifications] table the workspace pins" {
  load_seed_api
  local scratch out tpl
  scratch="$(make_scratch)"
  out="${scratch}/config.toml"
  tpl="${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl"

  # The twin ships the table because a workspace's terminal is code-server's
  # xterm.js behind tmux, where nothing reaches the outer emulator. A contributor
  # home is the opposite: a native terminal answers the protocol query and
  # reports focus, so the pin there takes OSC 777 away from a Ghostty and rings
  # the window being watched. The strip is the one difference this render may
  # make to the [ui] region.
  seed_render_grok_config "${tpl}" "${out}"
  assert_not_fixed "no pinned method" "${out}" 'method = "bel"'
  assert_not_fixed "no pinned condition" "${out}" 'condition = "always"'
  # Anchored on the line start, because the [ui] comment above the table names
  # it in prose and that sentence survives by design.
  if grep -q '^\[ui\.notifications' "${out}"; then
    printf 'FAIL: %s: the contributor render kept the pinned table:\n%s\n' \
      "${out}" "$(grep -n '^\[ui\.notifications' "${out}")" >&2
    return 1
  fi

  # And the two keys the seed owns outright must survive the same pass, or the
  # contributor home loses its theme and its approval mode with the table.
  assert_fixed "theme survives" "${out}" 'theme = "grokbuild"'
  assert_fixed "approval mode survives" "${out}" 'permission_mode = "always-approve"'
  assert_not_fixed "no directive left behind" "${out}" '%{'
}

@test "seed-dev-env: the context7 lane is kept when a key or --context7-mcp says so" {
  load_seed_api
  local scratch home out tpl
  scratch="$(make_scratch)"
  home="${scratch}/home"
  out="${scratch}/config.toml"
  tpl="${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl"

  # No key and no verdict: the keyless home keeps the context7-free file it
  # shipped with before the lane could be kept.
  seed_render_grok_config "${tpl}" "${out}" "${home}" 0
  assert_not_fixed "keyless home drops context7" "${out}" '[mcp_servers.context7]'

  # A key in the environment keeps the lane on its own, and the key stays a
  # reference the CLI expands from the agent environment.
  CONTEXT7_API_KEY='ctx7sk-SECRETVALUE-not-rendered' \
    seed_render_grok_config "${tpl}" "${out}" "${home}" 0
  assert_fixed "a key keeps the lane" "${out}" '[mcp_servers.context7]'
  assert_fixed "the proxy launches by absolute path" "${out}" \
    'command = "/opt/npm-global/bin/mcp-cache-proxy"'
  assert_fixed "the key stays a reference" "${out}" \
    'env = { CONTEXT7_API_KEY = "${CONTEXT7_API_KEY}" }'
  assert_fixed "the cache config is re-rooted at the seed home" "${out}" \
    "args = [\"--config\", \"${home}/.grok/mcp-cache-proxy/config.json\"]"
  assert_not_fixed "the key value never reaches the file" "${out}" 'SECRETVALUE'
  assert_not_fixed "no doubled dollar left behind" "${out}" '$${'
  assert_not_fixed "no if directive" "${out}" '%{if'
  assert_not_fixed "no endif directive" "${out}" '%{endif'
  assert_not_fixed "github stays dropped" "${out}" '[mcp_servers.github]'

  # The explicit verdict keeps it for a home that will get its key later.
  seed_render_grok_config "${tpl}" "${out}" "${home}" 1
  assert_fixed "the verdict keeps the lane with no key" "${out}" '[mcp_servers.context7]'

  # End to end through the CLI, the flag is what carries that verdict.
  run_seed "${home}" --context7-mcp
  [ "${status}" -eq 0 ]
  assert_fixed "the flag reaches the render" "${home}/.grok/config.toml" \
    '[mcp_servers.context7]'
  assert_not_fixed "the flag alone still drops github" "${home}/.grok/config.toml" \
    '[mcp_servers.github]'
}

@test "seed-dev-env: the drawio lane is kept only when --drawio-mcp says so" {
  load_seed_api
  local scratch home out root tpl fresh
  scratch="$(make_scratch)"
  home="${scratch}/home"
  out="${scratch}/config.toml"

  # A fixture root rather than this checkout's twin: what this pins is the
  # caller's half of the lane, the verdict the CLI hands the stripper. The body
  # is the pinned block verbatim, gate lines included, so the assertion is about
  # the flag and not about the twin's prose.
  root="${scratch}/repo"
  mkdir -p "${root}/templates/workspace"
  tpl="${root}/templates/workspace/grok-config.toml.tftpl"
  printf '%s\n' \
    '[subagents]' \
    '# fleet-width: ${grok_subagent_fleet_width}' \
    'max_concurrent = ${grok_subagent_max_concurrent}' \
    '%{if drawio_mcp~}' \
    '[mcp_servers.drawio]' \
    'command = "/opt/npm-global/bin/drawio-mcp"' \
    'enabled = true' \
    '' \
    '[mcp_servers.drawio.env]' \
    'DRAWIO_BASE_URL = "${drawio_url}"' \
    'DRAWIO_ICON_SERVICE_URL = "off"' \
    'DRAWIO_BROWSER = "off"' \
    '%{endif~}' >"${tpl}"

  # No verdict: the block goes whole, gate lines and body alike, so a home that
  # never asked for the lane keeps the file it shipped with before the lane.
  seed_render_grok_config "${tpl}" "${out}" "${home}" 0
  assert_not_fixed "no verdict drops the lane" "${out}" '[mcp_servers.drawio]'
  assert_not_fixed "and its env table" "${out}" 'DRAWIO_BASE_URL'
  assert_not_fixed "no if directive" "${out}" '%{if'
  assert_not_fixed "no endif directive" "${out}" '%{endif'

  # The verdict keeps the body and loses only the gate lines.
  seed_render_grok_config "${tpl}" "${out}" "${home}" 0 1
  assert_fixed "the verdict keeps the lane" "${out}" '[mcp_servers.drawio]'
  assert_fixed "the binary launches by absolute path" "${out}" \
    'command = "/opt/npm-global/bin/drawio-mcp"'
  assert_fixed "the icon supplement is off" "${out}" 'DRAWIO_ICON_SERVICE_URL = "off"'
  assert_fixed "the browser spawn is off" "${out}" 'DRAWIO_BROWSER = "off"'
  assert_not_fixed "no if directive survives" "${out}" '%{if'
  assert_not_fixed "no endif directive survives" "${out}" '%{endif'
  # A kept block is still a parser's input, not a grep's: the rendered file has
  # to load, or the CLI reads none of it.
  python3 -c 'import tomllib,sys; tomllib.load(open(sys.argv[1],"rb"))' "${out}"
  # The kept block is the one place a terraform interpolation could survive into
  # a laptop home, where no Coder variable resolves it. The sed fills it on the
  # search lane's shape, so what lands is an address and not ${drawio_url}.
  assert_fixed "the drawio url is substituted" "${out}" \
    'DRAWIO_BASE_URL = "http://host.docker.internal:8185"'
  assert_not_fixed "no interpolation left in the render" "${out}" '${'

  # The operator's knob wins over the twin's default, the way SEARXNG_URL does.
  DRAWIO_URL='http://host.docker.internal:18185' \
    seed_render_grok_config "${tpl}" "${out}" "${home}" 0 1
  assert_fixed "DRAWIO_URL env wins" "${out}" \
    'DRAWIO_BASE_URL = "http://host.docker.internal:18185"'

  # An ampersand is an ordinary URL character, and inside a sed replacement it means
  # the text the expression matched. Unescaped, it hands ${drawio_url} straight back
  # into the rendered home - the one thing the substitution exists to prevent - and
  # neither guard below can see a surviving ${.
  DRAWIO_URL='http://host.docker.internal:18185/?a=1&b=2' \
    seed_render_grok_config "${tpl}" "${out}" "${home}" 0 1
  assert_fixed "an ampersand in the url survives substitution" "${out}" \
    'DRAWIO_BASE_URL = "http://host.docker.internal:18185/?a=1&b=2"'
  assert_not_fixed "and no placeholder rides back in with it" "${out}" '${drawio_url'

  # The two lanes are separate predicates: a context7 verdict keeps no drawio.
  seed_render_grok_config "${tpl}" "${out}" "${home}" 1 0
  assert_not_fixed "a context7 verdict keeps no drawio" "${out}" '[mcp_servers.drawio]'

  # The verdict reaches the writer through its own parameter, which is the seam
  # seed_dev_env feeds and the CLI reaches through main.
  seed_write_grok_config "${home}" "${root}" 0 0 0 1
  assert_fixed "the writer carries the verdict" "${home}/.grok/config.toml" \
    '[mcp_servers.drawio]'
  assert_not_fixed "the written block carries no interpolation" \
    "${home}/.grok/config.toml" '${'

  # End to end through the CLI on a fresh home: the flag has to parse and the
  # render has to survive it. The block is not asserted here, because this
  # checkout's twin does not carry it yet; the two assertions above are what the
  # flag decides.
  fresh="${scratch}/fresh"
  run_seed "${fresh}" --drawio-mcp
  [ "${status}" -eq 0 ]
  assert_file_exists "the flag did not break the render" "${fresh}/.grok/config.toml"
  assert_not_fixed "no directive left behind" "${fresh}/.grok/config.toml" '%{'
  assert_not_fixed "no drawio interpolation reached the home" \
    "${fresh}/.grok/config.toml" '${drawio_url'
}

@test "seed-dev-env: seed_write_helpers unfolds terraform dollars and dry-run writes nothing" {
  load_seed_api
  local scratch home
  scratch="$(make_scratch)"
  home="${scratch}/home"
  mkdir -p "${home}"

  run seed_write_helpers "${home}" "${REPO_ROOT}" 1
  [ "${status}" -eq 0 ]
  assert_match "dry-run helper" 'would re-materialize' "${output}"
  [ ! -e "${home}/.grok" ]

  seed_write_helpers "${home}" "${REPO_ROOT}" 0
  assert_helpers "${home}"
}

@test "seed-dev-env: seed_write_notes_lib copies the library and materializes only with an origin" {
  load_seed_api
  local scratch home root
  scratch="$(make_scratch)"
  home="${scratch}/home"
  mkdir -p "${home}"
  root="$(payload_root)"

  run seed_write_notes_lib "${home}" "${root}" 1
  [ "${status}" -eq 0 ]
  assert_match "dry-run notes" 'would re-materialize' "${output}"
  [ ! -e "${home}/.grok/notes-setup.sh" ]

  seed_write_notes_lib "${home}" "${root}" 0
  assert_contains_file "copied marker" "${home}/.grok/notes-setup.sh" 'managed-by: evo-t1-coder-stack'
  [ ! -e "${root}/notes.md" ]

  git -C "${root}" init -q
  git -C "${root}" remote add origin "https://github.com/acme/notes-demo.git"
  seed_write_notes_lib "${home}" "${root}" 0
  assert_file_exists "clone notes" "${root}/notes.md"
  assert_fixed "stub landed" "${root}/notes.md" 'Private scratch notes'
  # The hardened contract: a clone nobody has written into earns no canonical
  # copy at all, so a stub can never replace real notes on the volume.
  [ ! -e "${home}/.grok/notes/github.com/acme/notes-demo/notes.md" ]

  # Real content back-syncs on the next pass.
  printf 'real seed-time notes\n' >"${root}/notes.md"
  seed_write_notes_lib "${home}" "${root}" 0
  assert_fixed "canonical notes" \
    "${home}/.grok/notes/github.com/acme/notes-demo/notes.md" 'real seed-time notes'
}

@test "seed-dev-env: seed_link_vscode_settings moves a regular file aside and links both editors" {
  load_seed_api
  local scratch home shared
  scratch="$(make_scratch)"
  home="${scratch}/home"
  shared="${home}/.shared/vscode/settings.json"
  mkdir -p "${home}/.shared/vscode" \
    "${home}/.local/share/code-server/User" \
    "${home}/.config/Code/User"
  printf '{ "shared": true }\n' >"${shared}"
  printf 'OLD-CODE-SERVER\n' >"${home}/.local/share/code-server/User/settings.json"
  printf 'OLD-CODE\n' >"${home}/.config/Code/User/settings.json"

  run seed_link_vscode_settings "${home}" 1
  [ "${status}" -eq 0 ]
  assert_match "dry-run link" 'would link' "${output}"
  assert_fixed "dry-run left the regular file" \
    "${home}/.local/share/code-server/User/settings.json" 'OLD-CODE-SERVER'
  [ ! -L "${home}/.local/share/code-server/User/settings.json" ]

  seed_link_vscode_settings "${home}" 0
  assert_settings_link "${home}/.local/share/code-server/User/settings.json" "${shared}"
  assert_settings_link "${home}/.config/Code/User/settings.json" "${shared}"
  assert_fixed "code-server aside" \
    "${home}/.local/share/code-server/User/settings.json.pre-shared" 'OLD-CODE-SERVER'
  assert_fixed "code aside" \
    "${home}/.config/Code/User/settings.json.pre-shared" 'OLD-CODE'
}

@test "seed-dev-env: seed_write_grok_config carries [cli] and honors the marker" {
  load_seed_api
  local scratch home dest
  scratch="$(make_scratch)"
  home="${scratch}/home"
  dest="${home}/.grok/config.toml"
  mkdir -p "${home}/.grok"
  printf '%s\n' '# managed-by: evo-t1-coder-stack' 'default = "old"' '' '[cli]' 'installer = "kept"' >"${dest}"

  seed_write_grok_config "${home}" "${REPO_ROOT}" 0 0
  assert_grok_config "${dest}" "http://host.docker.internal:4000/v1"
  assert_fixed "cli carried" "${dest}" 'installer = "kept"'
  assert_not_fixed "old default dropped" "${dest}" 'default = "old"'

  local fresh="${scratch}/fresh"
  mkdir -p "${fresh}"
  run seed_write_grok_config "${fresh}" "${REPO_ROOT}" 1 0
  [ "${status}" -eq 0 ]
  assert_match "dry-run config" 'would re-materialize' "${output}"
  [ ! -e "${fresh}/.grok/config.toml" ]
}

@test "seed-dev-env: seed_write_bashrc_path appends once and dry-run writes nothing" {
  load_seed_api
  local scratch home
  scratch="$(make_scratch)"
  home="${scratch}/home"
  mkdir -p "${home}"

  run seed_write_bashrc_path "${home}" 1
  [ "${status}" -eq 0 ]
  assert_match "dry-run bashrc" 'would append the grok bin PATH' "${output}"
  [ ! -e "${home}/.bashrc" ]

  seed_write_bashrc_path "${home}" 0
  assert_fixed "path line" "${home}/.bashrc" 'export PATH="$HOME/.grok/bin:$PATH"'
  seed_write_bashrc_path "${home}" 0
  [ "$(grep -c 'Grok Build CLI' "${home}/.bashrc")" -eq 1 ]
}

@test "seed-dev-env: seed_setup_git_credential calls gh only for a devcontainer with a token" {
  load_seed_api
  local home
  home="$(make_scratch)/home"
  mkdir -p "${home}"

  GH_TOKEN='SECRETVAL' seed_setup_git_credential "${home}" 0 0
  [ "$(stub_log_count gh)" -eq 0 ]

  GH_TOKEN='SECRETVAL' seed_setup_git_credential "${home}" 1 1
  [ "$(stub_log_count gh)" -eq 0 ]

  seed_setup_git_credential "${home}" 1 0
  [ "$(stub_log_count gh)" -eq 0 ]

  GH_TOKEN='SECRETVAL' seed_setup_git_credential "${home}" 1 0
  assert_match "setup-git argv" 'auth setup-git' "$(stub_log gh)"
  assert_not_match "token not in argv" 'SECRETVAL' "$(stub_log gh)"
  assert_eq "gh saw the target home" "${home}" "${HOME}"

  GITHUB_TOKEN='SECRETVAL' GH_TOKEN='' seed_setup_git_credential "${home}" 1 0
  [ "$(stub_log_count gh)" -eq 2 ]

  export STUB_GH_RC=1
  GH_TOKEN='SECRETVAL' run seed_setup_git_credential "${home}" 1 0
  [ "${status}" -eq 0 ]
  assert_match "failure is a note" 'gh auth setup-git failed - continuing' "${output}"
}

@test "seed-dev-env: seed_dev_env seeds one home tree and refuses a non-directory" {
  load_seed_api
  local scratch home root
  scratch="$(make_scratch)"
  home="${scratch}/home"
  root="$(payload_root)"
  seed_dev_env "${home}" "${root}" 0 0
  assert_contributor_home "${home}" "http://host.docker.internal:4000/v1"

  local notdir="${scratch}/notdir"
  printf 'x\n' >"${notdir}"
  run seed_dev_env "${notdir}" "${root}" 0 0
  [ "${status}" -eq 1 ]
  assert_match "non-directory home" 'not a directory' "${output}"
}

@test "seed-dev-env: --devcontainer calls gh auth setup-git, and dry-run does not" {
  local scratch home
  scratch="$(make_scratch)"
  home="${scratch}/home"

  GH_TOKEN='SECRETVAL-ghp_example-sk-leak' run_seed "${home}" --devcontainer
  [ "${status}" -eq 0 ]
  assert_match "setup-git ran" 'auth setup-git' "$(stub_log gh)"
  assert_not_match "token not an argument" 'SECRETVAL' "$(stub_log gh)"
  assert_contributor_home "${home}" "http://host.docker.internal:4000/v1"
  assert_not_fixed "token absent from config" "${home}/.grok/config.toml" 'SECRETVAL'
  assert_not_fixed "token absent from settings" "${home}/.shared/vscode/settings.json" 'SECRETVAL'
  assert_not_fixed "token absent from grok helper" "${home}/.grok/bin/grok-build-terminal" 'SECRETVAL'
  assert_not_fixed "token absent from tmux helper" "${home}/.grok/bin/vscode-terminal-tmux" 'SECRETVAL'
  assert_not_fixed "ghp absent from config" "${home}/.grok/config.toml" 'ghp_'
  assert_not_fixed "sk absent from config" "${home}/.grok/config.toml" 'sk-'

  local home2="${scratch}/home-dry"
  mkdir -p "${home2}"
  GH_TOKEN='SECRETVAL' run_seed "${home2}" --devcontainer --dry-run
  [ "${status}" -eq 0 ]
  # The earlier call logged one gh line; this dry-run must not add another.
  [ "$(stub_log_count gh)" -eq 1 ]
  assert_match "dry-run says it skipped gh" 'not calling gh auth setup-git' "${output}"
}

@test "seed-dev-env: without --devcontainer gh is not called even when GH_TOKEN is set" {
  local scratch home
  scratch="$(make_scratch)"
  home="${scratch}/home"
  GH_TOKEN='SECRETVAL-ghp_example-sk-leak' run_seed "${home}"
  [ "${status}" -eq 0 ]
  [ "$(stub_log_count gh)" -eq 0 ]
  assert_not_fixed "no token in config" "${home}/.grok/config.toml" 'SECRETVAL'
  assert_not_fixed "no ghp in settings" "${home}/.shared/vscode/settings.json" 'ghp_'
  assert_not_fixed "no sk in helper" "${home}/.grok/bin/grok-build-terminal" 'sk-'
}

@test "seed-dev-env: --devcontainer without gh on PATH notes and continues" {
  local scratch home saved
  scratch="$(make_scratch)"
  home="${scratch}/home"
  saved="${PATH}"
  PATH="/usr/bin:/bin"
  GH_TOKEN='SECRETVAL' run_seed "${home}" --devcontainer
  PATH="${saved}"
  [ "${status}" -eq 0 ]
  assert_match "missing gh is a note" 'gh is not on PATH - skipping gh auth setup-git' "${output}"
  assert_file_exists "seed still finished" "${home}/.tmux.conf"
  [ "$(stub_log_count gh)" -eq 0 ]
}

@test "seed-dev-env: a --home path that is not a directory is an error" {
  local scratch notdir
  scratch="$(make_scratch)"
  notdir="${scratch}/notdir"
  printf 'x\n' >"${notdir}"
  run_seed "${notdir}"
  [ "${status}" -eq 1 ]
  assert_match "die names the path" 'not a directory' "${output}"
}

@test "seed-dev-env: git hooks are armed only for a devcontainer checkout" {
  local root home
  root="$(make_scratch)"
  home="$(make_scratch)"
  command -v git >/dev/null 2>&1 || skip "git is not installed"
  # Loaded after the skip guard: common.sh defines its own skip.
  load_seed_api
  git init -q "${root}"
  mkdir -p "${root}/.githooks"
  printf '#!/usr/bin/env bash\n' >"${root}/.githooks/pre-commit"
  printf '#!/usr/bin/env bash\n' >"${root}/.githooks/pre-push"
  chmod 644 "${root}/.githooks/pre-commit" "${root}/.githooks/pre-push"

  # Not a devcontainer seed: a laptop or CI home keeps its own git config.
  seed_install_git_hooks "${root}" 0 0
  assert_eq "no hooksPath without --devcontainer" "" \
    "$(git -C "${root}" config --get core.hooksPath 2>/dev/null || true)"

  # Dry run reports and changes nothing.
  run seed_install_git_hooks "${root}" 1 1
  [ "${status}" -eq 0 ]
  assert_match "dry-run note" 'dry-run: not setting core.hooksPath' "${output}"
  assert_eq "dry-run wrote nothing" "" \
    "$(git -C "${root}" config --get core.hooksPath 2>/dev/null || true)"

  # The real arm sets the path and makes the hooks executable, because git skips
  # a hook it cannot run.
  run seed_install_git_hooks "${root}" 1 0
  [ "${status}" -eq 0 ]
  assert_eq "hooksPath armed" ".githooks" \
    "$(git -C "${root}" config --get core.hooksPath 2>/dev/null || true)"
  [ -x "${root}/.githooks/pre-commit" ] || fail "pre-commit left non-executable"
  [ -x "${root}/.githooks/pre-push" ] || fail "pre-push left non-executable"
}

@test "seed-dev-env: a root without .githooks or .git is a silent note, not a failure" {
  load_seed_api
  local root
  root="$(make_scratch)"

  # No .githooks at all: nothing to arm, and no noise.
  run seed_install_git_hooks "${root}" 1 0
  [ "${status}" -eq 0 ]
  assert_not_match "no note for a repo without hooks" 'git hooks' "${output}"

  # Hooks present but the root is not a checkout: say so, still succeed.
  mkdir -p "${root}/.githooks"
  : >"${root}/.githooks/pre-commit"
  : >"${root}/.githooks/pre-push"
  run seed_install_git_hooks "${root}" 1 0
  [ "${status}" -eq 0 ]
  assert_match "names the non-checkout" 'not a git checkout' "${output}"
}

@test "seed-dev-env: the contributor postCreate asks for the same lanes a workspace gets" {
  local dc="${REPO_ROOT}/.devcontainer/devcontainer.json"
  [ -f "${dc}" ] || skip "no contributor devcontainer in this tree"

  # The dev container is the laptop/CI twin of a workspace, and a workspace gets
  # the context7 docs lane by default. Without the flag the home is seeded
  # context7-free unless the environment happens to carry a key, which is how a
  # contributor ends up with a lane their workspaces have. postCreate runs one
  # idempotent setup script rather than the seeder directly, so follow that hop
  # and assert on the line that actually invokes it.
  local post_create invoked
  post_create="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("postCreateCommand",""))' "${dc}")"
  [ -n "${post_create}" ] || fail "postCreateCommand is absent from devcontainer.json"
  invoked="$(printf '%s\n' "${post_create}" | grep -o '[^[:space:]]*\.sh' | head -1)"
  [ -n "${invoked}" ] || fail "postCreateCommand names no script: ${post_create}"
  invoked="${invoked#./}"
  [ -f "${REPO_ROOT}/${invoked}" ] || fail "postCreateCommand runs a missing script: ${invoked}"

  run grep -o 'seed-dev-env\.sh[^"]*' "${REPO_ROOT}/${invoked}"
  [ "${status}" -eq 0 ]
  assert_match "postCreate seeds the home" 'seed-dev-env\.sh' "${output}"
  assert_match "as a devcontainer" '\-\-devcontainer' "${output}"
  assert_match "with the docs lane kept" '\-\-context7-mcp' "${output}"
}

@test "seed-dev-env: stack-repo-commands seeds only the clone that carries the sentinel" {
  # The tier the rulebook points at instead of filling: only a checkout of the stack
  # repository itself owns the formatter target, the Bazel graph reader and the commit
  # hook, so the sentinel that one clone tracks is the whole gate. plain is a git
  # folder with no sentinel, stackrepo the same folder carrying it.
  local scratch ws body out rc
  scratch="$(make_scratch)"
  render_repo_body "${scratch}"
  body="${scratch}/body.sh"
  ws="${scratch}/workspace"
  mkdir -p "${ws}/plain/.git" "${ws}/stackrepo/.git" "${scratch}/home"
  : >"${ws}/stackrepo/.evo-t1-stack-repo"

  run env "HOME=${scratch}/home" "EVO_T1_WORKSPACE_ROOT=${ws}" bash "${body}"
  rc="${status}"
  out="${output}"
  assert_eq "the body exits 0" "0" "${rc}"

  assert_file_exists "the sentinel clone got the recipe sheet" \
    "${ws}/stackrepo/.grok/skills/stack-repo-commands/SKILL.md"
  assert_contains_file "and it is the managed payload, marker and all" \
    "${ws}/stackrepo/.grok/skills/stack-repo-commands/SKILL.md" \
    'managed-by: evo-t1-coder-stack'
  assert_eq "the clone without the sentinel got nothing anywhere" "0" \
    "$(find "${ws}/plain" -path '*/.grok/*' -type f | wc -l | tr -d ' ')"

  # Absent-only: a copy the clone tracks itself survives the next boot untouched.
  printf 'the repository owns this copy\n' >"${ws}/stackrepo/.grok/skills/stack-repo-commands/SKILL.md"
  run env "HOME=${scratch}/home" "EVO_T1_WORKSPACE_ROOT=${ws}" bash "${body}"
  assert_eq "a second boot exits 0" "0" "${status}"
  assert_contains_file "the repository's own copy is left alone" \
    "${ws}/stackrepo/.grok/skills/stack-repo-commands/SKILL.md" \
    'the repository owns this copy'
  printf '%s\n' "${out}" | grep -qF -- "stack-repo-commands SKILL.md into" || {
    printf 'FAIL: the boot log never named the copy it wrote:\n%s\n' "${out}" >&2; return 1; }
}

# @function lane_key_set
# Print the [subagents.models] keys one lane variable of the seeder lands in, one key
# per line. The sets are disjoint on purpose: each lane is its own rollback, so
# stepping the writers around a proxy that has not reloaded an alias must not move the
# reader, the planner or the skeptic with them. Both spellings of each role are listed
# because a spawn can name either the built-in or the .grok/agents/ definition.
# Globals:
#   None
# Arguments:
#   $1 - writer | mapper | skeptic | planner
# Outputs:
#   One [subagents.models] key per line on stdout
# Returns:
#   0 for a named set; 1 for any other name, with the name printed
lane_key_set() {
  case "${1:-}" in
    writer) printf '%s\n' general-purpose implementer documenter tester ;;
    mapper) printf '%s\n' explore explorer ;;
    skeptic) printf '%s\n' reviewer security-auditor ;;
    planner) printf '%s\n' plan architect ;;
    *)
      printf 'FAIL: lane_key_set: unknown lane set [%s]\n' "${1:-}" >&2
      return 1
      ;;
  esac
}

# @function lane_key_value
# Print the alias <key> carries in the rendered [subagents.models] table, unquoted. An
# absent key prints nothing, and the caller fails on the empty string: a key that
# silently left the table rides the parent's own model, which is the one thing this
# block was added to prevent.
# Globals:
#   None
# Arguments:
#   $1 - the rendered config.toml
#   $2 - the [subagents.models] key
# Outputs:
#   The alias on stdout, or nothing when the key is absent
# Returns:
#   0 always, so an absent key is an assertion the caller reads rather than a status
lane_key_value() {
  sed -n 's/^[[:space:]]*'"${2}"'[[:space:]]*=[[:space:]]*"\([^"]*\)"[[:space:]]*$/\1/p' "${1}" |
    head -n 1
}

# @function served_model_aliases
# Print every alias the proxy actually serves, one per line, read off the model_name
# rows of the checked-in litellm config. A lane default that is not in this list is a
# model id no deployment answers, so the seeder's regex guard cannot catch it and only
# this cross-check can.
# Globals:
#   None
# Arguments:
#   $1 - path to litellm/config.yaml
# Outputs:
#   Each distinct model_name on stdout
# Returns:
#   0 always; an unreadable or alias-free file prints nothing and the caller fails
served_model_aliases() {
  sed -n \
    's/^[[:space:]]*-[[:space:]]*model_name:[[:space:]]*\([^[:space:]]*\)[[:space:]]*$/\1/p' \
    "${1}" 2>/dev/null | sort -u
}

@test "seed-dev-env: the writer lane default is the pin-lifted fan-out alias" {
  # This is the default that decides whether a session fans out at all: the four
  # writer roles are what a wave of parallel children pays for, and a session-pinned
  # alias here admits the whole wave to one box's streams. The twins in coder.tf carry
  # the same default and //tests:bats_grok_subagent_slots_test pins them; nothing but
  # the four tests below pins this seeder, which is the other path to a ~/.grok
  # /config.toml (a contributor laptop and every CI session come through here).
  load_seed_api
  local scratch out tpl key
  scratch="$(make_scratch)"
  out="${scratch}/config.toml"
  tpl="${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl"

  # The seeder's own default expression, so a one-word retune is caught at the line
  # that made it rather than only in the render that followed.
  assert_fixed "the writer lane default expression" "${SCRIPT}" \
    'lane="${GROK_SUBAGENTS_LANE:-agent-swarm}"'

  seed_render_grok_config "${tpl}" "${out}"
  while IFS= read -r key; do
    assert_eq "default writer lane for ${key}" "agent-swarm" \
      "$(lane_key_value "${out}" "${key}")"
  done < <(lane_key_set writer)

  # The aliases that keep a session on the box its parent conversation sits on: the
  # pinned parent model, the three baked-thinking aliases that keep that pin, and the
  # fast-compaction twin of the parent's lane. Stated, not implied -- those five read
  # like lane names, and only the pin-lifted aliases spread a wave, so a fallback onto
  # any of them here is the regression this test exists to refuse.
  local -a pin_keeping_aliases=(agent agent-low agent-medium agent-xhigh agent-xhigh-fast)
  local alias
  while IFS= read -r key; do
    for alias in "${pin_keeping_aliases[@]}"; do
      if [ "$(lane_key_value "${out}" "${key}")" = "${alias}" ]; then
        printf 'FAIL: %s: the %s role defaults to the pinned alias %s, so a wave of writers queues behind one box - restore the writer lane default in %s to the pin-lifted fan-out alias and keep the pin for the parent conversation only\n' \
          "${key}" "${key}" "${alias}" "${SCRIPT}" >&2
        return 1
      fi
    done
  done < <(lane_key_set writer)
}

@test "seed-dev-env: every lane default names an alias the proxy serves" {
  # Each lane default is a model id the CLI hands straight to the proxy, and the
  # seeder's guard only asks whether it looks like a token -- so agent-explore spelled
  # agent-explorer, or an alias retired from litellm/config.yaml, renders a TOML that
  # parses, seeds clean, and fails every spawn of that role at runtime. Cross-check all
  # eleven keys against the model_name rows the proxy actually serves.
  load_seed_api
  local scratch out tpl set key value aliases litellm_config
  scratch="$(make_scratch)"
  out="${scratch}/config.toml"
  tpl="${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl"
  litellm_config="${REPO_ROOT}/litellm/config.yaml"
  [ -f "${litellm_config}" ] || skip "no litellm/config.yaml in this tree"

  aliases="$(served_model_aliases "${litellm_config}")"
  [ -n "${aliases}" ] || fail "no model_name row read from ${litellm_config}"

  seed_render_grok_config "${tpl}" "${out}"
  for set in writer mapper skeptic planner; do
    while IFS= read -r key; do
      value="$(lane_key_value "${out}" "${key}")"
      if [ -z "${value}" ]; then
        printf 'FAIL: %s: %s has no [%s] key, so that role rides the parent model instead of the %s lane - restore the key in %s\n' \
          "${set}" "${out}" "${key}" "${set}" "${tpl}" >&2
        return 1
      fi
      if ! printf '%s\n' "${aliases}" | grep -Fxq -- "${value}"; then
        printf 'FAIL: %s: the %s lane default [%s] is no model_name in %s - point the default in %s at an alias the proxy serves, or add that alias to litellm/config.yaml\n' \
          "${key}" "${set}" "${value}" "${litellm_config}" "${SCRIPT}" >&2
        return 1
      fi
    done < <(lane_key_set "${set}")
  done
}

@test "seed-dev-env: a malformed writer lane falls back to the fan-out alias and says so" {
  # A refused value is a note, never a die, so the only thing that separates this path
  # from a silent one is the note itself. Assert its exact shipped text -- including the
  # alias it names -- so neither the note nor its fallback can be dropped or retuned
  # without a red test, and so a fallback quietly moved onto a pinned alias fails here
  # rather than quietly costing every CI session its fan-out.
  load_seed_api
  local scratch out tpl notes
  scratch="$(make_scratch)"
  out="${scratch}/config.toml"
  tpl="${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl"

  notes="$(GROK_SUBAGENTS_LANE='two words' seed_render_grok_config "${tpl}" "${out}" 2>&1)"
  assert_match "the note names the bad value and the alias it fell back to" \
    "GROK_SUBAGENTS_LANE='two words' is not a model id - using agent-swarm" "${notes}"
  # The same text read off the script: the note lives there, and a render that fell
  # back silently while the note line was deleted would pass the check above.
  assert_fixed "the note is the seeder's own line" "${SCRIPT}" \
    "is not a model id - using agent-swarm"
  assert_fixed "the guard's own fallback is the fan-out alias" "${SCRIPT}" \
    'lane="agent-swarm"'

  assert_fixed "the fallback lands in the render" "${out}" \
    'general-purpose = "agent-swarm"'
  assert_not_fixed "the refused value never reaches the render" "${out}" 'two words'
}

@test "seed-dev-env: each lane variable lands in its own key set and moves nothing else" {
  # The four knobs are four rollbacks, and the disjoint key sets are what make that
  # true: naming one has to reach its own roles and no others, so an operator who steps
  # one role around a proxy that has not reloaded its aliases does not reroute the
  # reader, the planner and the skeptic with it. Each set is asserted at a value no
  # other set takes, so a key that followed the wrong variable fails rather than
  # agreeing by coincidence.
  load_seed_api
  local scratch out tpl set key value
  scratch="$(make_scratch)"
  out="${scratch}/config.toml"
  tpl="${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl"

  local -a sets=(writer mapper planner skeptic)
  local -a lane_values=(agent-swarm agent-low agent-medium agent-xhigh)
  local -a lane_envs=(GROK_SUBAGENTS_LANE GROK_EXPLORE_LANE GROK_PLAN_LANE GROK_REVIEW_LANE)
  local -a lane_defaults=(agent-swarm agent-explore agent agent-review)

  # Every lane named at once, each set held to its own value.
  export GROK_SUBAGENTS_LANE="${lane_values[0]}" GROK_EXPLORE_LANE="${lane_values[1]}" \
    GROK_PLAN_LANE="${lane_values[2]}" GROK_REVIEW_LANE="${lane_values[3]}"
  seed_render_grok_config "${tpl}" "${out}"
  local i
  for i in 0 1 2 3; do
    while IFS= read -r key; do
      assert_eq "${lane_envs[i]} into ${key}" "${lane_values[i]}" \
        "$(lane_key_value "${out}" "${key}")"
    done < <(lane_key_set "${sets[i]}")
  done

  # One role rolled back on its own: the writers come off the fan-out lane, and the
  # other three sets have to stay exactly where the defaults put them. Their defaults
  # are asserted here rather than the override values above, so a set that had followed
  # the writer lane in the render above would have to fail this pass too.
  unset GROK_EXPLORE_LANE GROK_PLAN_LANE GROK_REVIEW_LANE
  export GROK_SUBAGENTS_LANE="agent"
  seed_render_grok_config "${tpl}" "${out}"
  for i in 0 1 2 3; do
    if [ "${i}" -eq 0 ]; then
      value="agent"
    else
      value="${lane_defaults[i]}"
    fi
    while IFS= read -r key; do
      assert_eq "solo ${lane_envs[0]} rollback leaves ${key} on its ${sets[i]} lane" \
        "${value}" "$(lane_key_value "${out}" "${key}")"
    done < <(lane_key_set "${sets[i]}")
  done

  # And the reverse: with nothing named at all, each set lands on its own default,
  # which is what a contributor who never sets the env gets.
  unset GROK_SUBAGENTS_LANE
  seed_render_grok_config "${tpl}" "${out}"
  for i in 0 1 2 3; do
    while IFS= read -r key; do
      assert_eq "default ${sets[i]} lane for ${key}" "${lane_defaults[i]}" \
        "$(lane_key_value "${out}" "${key}")"
    done < <(lane_key_set "${sets[i]}")
  done
}

@test "seed-dev-env: the width and its ceiling come from the template that owns them" {
  # The seeder used to type 15 and 32 into the render, so a contributor home printed a
  # width and a bound nobody had read, and stayed silently wrong the day coder.tf
  # moved. Both figures now come from the template's own create-form variable through
  # seed_read_template_number, so a fixture whose owner says 9 under a bound of 12 has
  # to render 9 and clamp at 12 -- neither of which a remembered 15/32 can pass.
  load_seed_api
  local real scratch root fixture out notes
  real="${REPO_ROOT}"
  scratch="$(make_scratch)"
  root="${scratch}/owned"
  mkdir -p "${root}/templates/workspace"
  : >"${root}/docker-compose.yml"
  fixture="${root}/templates/workspace/coder.tf"
  cat >"${fixture}" <<'TF'
variable "grok_swarm_width" {
  type        = number
  description = "The fleet ceiling. The prose ships 20 and allows up to 7."
  default     = 9
  validation {
    condition     = var.grok_swarm_width >= 1 && var.grok_swarm_width <= 12
    error_message = "grok_swarm_width must be a whole number between 1 and 7."
  }
}

variable "grok_subagent_max_concurrent" {
  type        = number
  description = "In-flight subagents. The prose ships 20 and allows up to 7."
  default     = 9
  validation {
    condition     = var.grok_subagent_max_concurrent == null || (var.grok_subagent_max_concurrent >= 1 && var.grok_subagent_max_concurrent <= 12)
    error_message = "grok_subagent_max_concurrent must be 20 or a number between 1 and 7."
  }
}
TF

  # The reader itself, on the owner's own block: the prose numbers that name other
  # figures in the same variable answer nothing, only the assignment and the bound do.
  local REPO_ROOT_RESOLVED="${root}" TEMPLATE_TF=""
  assert_eq "the owner's default" "9" \
    "$(seed_read_template_number grok_subagent_max_concurrent default)"
  assert_eq "the owner's bound" "12" \
    "$(seed_read_template_number grok_subagent_max_concurrent max)"
  assert_eq "each variable carries its own bound" "12" \
    "$(seed_read_template_number grok_swarm_width max)"
  assert_eq "an unknown variable answers nothing" "" \
    "$(seed_read_template_number grok_no_such_knob default)"
  assert_eq "an unknown field answers nothing" "" \
    "$(seed_read_template_number grok_swarm_width nonsense)"
  REPO_ROOT_RESOLVED="${scratch}/nowhere"
  assert_eq "an owner this run cannot read answers nothing" "" \
    "$(seed_read_template_number grok_subagent_max_concurrent default)"

  # The render takes the owner's figure: 9 is neither the remembered 15 nor any number
  # this file ships, so only a read can produce it.
  out="${scratch}/config.toml"
  TEMPLATE_TF="${fixture}" REPO_ROOT="${root}" \
    seed_render_grok_config "${real}/templates/workspace/grok-config.toml.tftpl" "${out}"
  assert_fixed "the width is the owner's 9" "${out}" 'max_concurrent = 9'
  assert_not_fixed "no remembered width survives" "${out}" 'max_concurrent = 15'

  # An absurd width clamps on the owner's bound, and the note carries that bound and
  # the owner's path, so a reader can go check the file the number came from.
  notes="$(TEMPLATE_TF="${fixture}" REPO_ROOT="${root}" GROK_SUBAGENT_MAX_CONCURRENT='99' \
    seed_render_grok_config "${real}/templates/workspace/grok-config.toml.tftpl" "${out}" 2>&1)"
  assert_fixed "the clamp lands on the owner's 12" "${out}" 'max_concurrent = 12'
  assert_match "the clamp names its bound" "is past the fleet's ceiling of 12" "${notes}"
  assert_match "the clamp names the owner" "templates/workspace/coder.tf" "${notes}"
  assert_match "and prints the value it writes" "using 12" "${notes}"

  # A value the render could not take falls back to the owner's default, and says which
  # owner it fell back from rather than quoting a shipped constant.
  notes="$(TEMPLATE_TF="${fixture}" REPO_ROOT="${root}" GROK_SUBAGENT_MAX_CONCURRENT='many' \
    seed_render_grok_config "${real}/templates/workspace/grok-config.toml.tftpl" "${out}" 2>&1)"
  assert_fixed "the fallback is the owner's 9" "${out}" 'max_concurrent = 9'
  assert_match "the fallback names its owner" "the template's width 9" "${notes}"

  # The fleet key is clamped by its own variable's bound, read from the same file.
  notes="$(TEMPLATE_TF="${fixture}" REPO_ROOT="${root}" GROK_SWARM_WIDTH='99' \
    seed_render_grok_config "${real}/templates/workspace/grok-config.toml.tftpl" "${out}" 2>&1)"
  assert_match "the fleet key clamps on its own bound" \
    "is past the fleet's ceiling of 12" "${notes}"

  # No readable owner is a stated condition, never a silent constant: the run prints
  # the path it tried beside the figure it fell back to.
  notes="$(TEMPLATE_TF="${scratch}/gone.tf" REPO_ROOT="${root}" \
    seed_render_grok_config "${real}/templates/workspace/grok-config.toml.tftpl" "${out}" 2>&1)"
  assert_match "the missing owner is named" "gone.tf" "${notes}"
  assert_match "with the constant it fell back to" \
    "the width falls back to the seeder's own ${DEFAULT_TEMPLATE_WIDTH}" "${notes}"
  assert_fixed "and the width still lands" "${out}" "max_concurrent = ${DEFAULT_TEMPLATE_WIDTH}"
}

@test "seed-dev-env: every verbatim seeded payload carries the marker that makes it reseedable" {
  # seed_target_owner classifies an existing copy by its marker alone: without one it answers
  # user, and the seeder leaves a drifted file exactly as it is unless the operator reaches for
  # --force. A payload mapped below as file: but shipped marker-free is therefore a copy no reseed
  # can ever repair, which is the defect the session sweeper and the four workflows shipped with.
  # The list is read out of the manifest rather than kept by hand, so the next mapped payload is
  # covered the moment it is added.
  local lib="${REPO_ROOT}/scripts/lib/config_seed.sh"
  [[ -f "${lib}" ]] || {
    echo "scripts/lib/config_seed.sh is missing" >&2
    return 1
  }
  local srcs="" src missing="" counted=0
  srcs="$(grep -E "'~/.+" "${lib}" | sed -n 's/.*	file:\([^'"'"' ]*\).*/\1/p' | sort -u)"
  while IFS= read -r src; do
    [[ -n "${src}" ]] || continue
    counted=$((counted + 1))
    if [[ ! -f "${REPO_ROOT}/${src}" ]]; then
      missing+="  ${src}: mapped as file: but not in the tree"$'\n'
    elif ! grep -q -e 'managed-by: evo-t1-coder-stack' -e '"__evoT1Stack": true' \
      -e '__evoT1Stack = true' "${REPO_ROOT}/${src}"; then
      missing+="  ${src}: no stack marker, so a seeded copy stays user-owned forever"$'\n'
    fi
  done <<<"${srcs}"
  [[ -z "${missing}" ]] || {
    printf 'a file: seed target carries no stack marker and cannot be reseeded:\n%s' \
      "${missing}" >&2
    return 1
  }
  # A manifest that yielded nothing means the parse broke, not that every payload is clean.
  ((counted > 20)) || {
    echo "the manifest yielded ${counted} file: targets, too few to trust the sweep" >&2
    return 1
  }
}
