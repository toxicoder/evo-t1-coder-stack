#!/usr/bin/env bats
#
# ## refresh-configs.bats - hermetic coverage for scripts/refresh-configs.sh
# and the config_seed plumbing it sources.
#
# The contract pinned here: the reseed list stays home-relative (no dev-only
# path is ever a reseed target), a marker-free config file is user-owned and
# survives a reseed unless --force names the tool's prerogative, the stack-owned
# seed a managed file is compared against carries the marker that makes it
# managed in the first place, a reseed renders the template payloads
# (dollar-brace unfolding, the LiteLLM URL, the carried API keys) and leaves JSON
# that still parses, --dry-run writes nothing, and no docker run helper container
# is ever started. Docker only
# ever resolves through the tool stub; --home points the whole flow at a
# scratch tree so no test needs a daemon. The LiteLLM address is never
# hardcoded either: --litellm-url (and the STACK_LITELLM_URL default) repoint
# a reseed at a stack environment that remapped LITELLM_PORT.
#
# The whole suite skips while scripts/refresh-configs.sh is absent: a suite
# for a script that does not exist yet has no right to fail the gate.
#
# Usage: bazelisk test //tests:bats_refresh_configs_test   (from any cwd)
# Safety: reads the template payloads and the two scripts; writes only under
# the per-test scratch tree.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
REFRESH=""
LIB=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  REFRESH="${REPO_ROOT}/scripts/refresh-configs.sh"
  LIB="${REPO_ROOT}/scripts/lib/config_seed.sh"
  if [ ! -f "${REFRESH}" ] || [ ! -f "${LIB}" ]; then
    skip "the refresh-configs script or its lib is not in the tree"
  fi
  use_stubs docker
}

# scratch_home <dir> - build a scratch tree shaped like a workspace HOME so a
# host --home run has real targets to reason about.
scratch_home() {
  mkdir -p "${1}/.shared/vscode" "${1}/.coder/skills/grok-build-delegation" \
    "${1}/.coder/skills/ez-learn" "${1}/.coder/skills/learn" "${1}/.agents/skills/learn" \
    "${1}/.coder/skills/ez-skillify" "${1}/.agents/skills/ez-skillify" \
    "${1}/.coder/skills/ez-create-skill" "${1}/.agents/skills/ez-create-skill" \
    "${1}/.coder/skills/ez-strong-types" "${1}/.agents/skills/ez-strong-types" \
    "${1}/.coder/skills/ez-trunk-based-repo" "${1}/.agents/skills/ez-trunk-based-repo" \
    "${1}/.coder/skills/ez-micro-plan" "${1}/.agents/skills/ez-micro-plan"
  # ez-strong-types and ez-micro-plan also carry helper scripts one level
  # deeper, under the skill directory's own scripts/. That nesting is left
  # uncreated on purpose: the reseed has to make the parent directory itself,
  # so a seeder that only ever mkdir'd one level down fails the
  # seed-what-is-absent test below. ez-trunk-based-repo is a lone SKILL.md,
  # like the original trio, so its directory above is all it needs.
  #
  # The global ez-bazel-first copy the earlier boot left behind, and the shape
  # it has to be left in for the retirement below to mean anything: all six
  # files still carry the stack marker, because seed_retire_renamed deletes only
  # a copy seed_target_owner() reads as managed. Plant them without
  # the marker and a retire that deletes nothing looks exactly like success.
  mkdir -p "${1}/.coder/skills/ez-bazel-first/scripts" \
    "${1}/.agents/skills/ez-bazel-first/scripts"
  local stale
  for stale in SKILL.md scripts/owned_files_check.py scripts/glob_budget.py; do
    printf -- '---\nname: ez-bazel-first\nmanaged-by: evo-t1-coder-stack\n' \
      >"${1}/.coder/skills/ez-bazel-first/${stale}"
    printf -- '---\nname: ez-bazel-first\nmanaged-by: evo-t1-coder-stack\n' \
      >"${1}/.agents/skills/ez-bazel-first/${stale}"
  done
  # What the stack left under /learn when the skill moved: the marker-carrying
  # copy is the stack's own and a reseed retires it, the marker-free one is
  # someone else's and survives every reseed.
  printf -- '---\nname: learn\n---\nmanaged-by: evo-t1-coder-stack\n' \
    >"${1}/.coder/skills/learn/SKILL.md"
  printf -- '---\nname: learn\n---\nwritten by hand\n' \
    >"${1}/.agents/skills/learn/SKILL.md"
  # The user's own tmux.conf: marker-free, and carrying a value the stack never
  # writes, so a reseed that clobbered it is visible below.
  printf 'set -g mouse on\n' >"${1}/.tmux.conf"
  printf '{\n  "__evoT1Stack": true,\n  "cline.apiKey": "SECRET-KEEP-ME",\n  "terminal.integrated.scrollback": 40000\n}\n' \
    >"${1}/.shared/vscode/settings.json"
}

@test "refresh-configs: --help and an unknown option both print the usage" {
  run --separate-stderr bash "${REFRESH}" --help
  [ "${status}" -eq 0 ]
  assert_match "help text" 'usage: bazelisk run //scripts:refresh-configs --' "${output}"

  run --separate-stderr bash "${REFRESH}" --bogus
  [ "${status}" -ne 0 ]
  assert_match "usage shown on a bad flag" 'usage: bazelisk run //scripts:refresh-configs --' "${output}"
  # The usage paths never consult the (stubbed) docker CLI.
  [ "$(stub_log_count docker)" -eq 0 ]
}

@test "config_seed: seed_seed_targets lists only home-relative reseed targets" {
  # shellcheck source=/dev/null
  source "${LIB}"
  local lines target
  lines="$(seed_seed_targets)"
  # Ninety-two reseed targets: the five non-skill targets, then grok-build-delegation,
  # ez-learn, ez-skillify and ez-create-skill as one SKILL.md per home (8), then the two
  # reflection runbooks as one SKILL.md per home (4) with the session sweeper under
  # scripts/ and each evidence checklist under references/ (6), then
  # ez-strong-types as a SKILL.md per home plus one helper per home (4),
  # then ez-trunk-based-repo as one SKILL.md per home (2) with no helper of its
  # own, then ez-micro-plan as a SKILL.md per home plus one helper per home (4),
  # then trunk-refactor as one SKILL.md per home (2), which carries none of its own,
  # then noca-ops as one SKILL.md per home (2), which carries none of its own,
  # then the seeded fleet: six agent definitions and three persona overlays into the
  # workspace's own ~/.grok profile (9), and the four fleet skills as one SKILL.md per
  # home (8). The fleet family carries no helper of its own, so nothing nests under it.
  # Then the two families this change adds: the four advisor skills as one SKILL.md
  # per home (8), ez-code-index as a SKILL.md per home plus its helper per home (4),
  # the documenter role as the one definition that rides with that skill (1), then
  # the five pattern skills as one SKILL.md per home (10), and the
  # hook family -- the manifest, the deny list, and the four guards the runner execs
  # (6), which the seeder has to carry as exec: rather than file:, as the two
  # launcher rows below do.
  # Then the workflow family: the four saved workflow modules the picker reads out of
  # ~/.grok/workflows (4), each a module the runner imports rather than execs.
  # Then the two boot-written home files this change adds: code-server's
  # per-workspace User settings.json, which is that same editor-settings payload
  # rendered a second time (1), and the context7 cache-proxy config the profile
  # seed writes under ~/.grok (1).
  # Then the three more boot-written home files: the notes library both startup twins
  # publish at ~/.grok/notes-setup.sh (1), and the two terminal launchers the shared
  # body writes under ~/.grok/bin and chmods +x (2) -- exec: rows, because a terminal
  # profile that execs a 644 launcher exits 127 on every tab.
  # Then the drawio skill the manifest seeds on its own, one row per skill home
  # (2): templates/common/drawio-diagrams.SKILL.md has no seed body, so the
  # manifest is the only thing that writes it.
  # The count is a claim about the manifest, so a target that quietly
  # disappears from config_seed.sh fails here before anything else notices.
  [ "$(printf '%s\n' "${lines}" | grep -c .)" -eq 94 ]
  # ~/.grok is per workspace now, so config.toml (the model list, the
  # session-affinity key, the Grok theme) is rendered by the workspace itself and
  # has no row here: a shared reseed of it is precisely what the per-workspace
  # profile removes. The same sentence closes seed_seed_targets()'s doc block.
  assert_not_match "config.toml is not a reseed target" '\.grok/config\.toml' "${lines}"
  # The rendered payload the reseed does carry is the editor settings, and the
  # only rendered target is workspace's settings.json.tftpl.
  assert_match "settings.json is a reseed target" '~/.shared/vscode/settings\.json' "${lines}"
  assert_match "the rendered payload is the editor settings" \
    'render:templates/workspace/settings\.json\.tftpl' "${lines}"
  # The five files a workspace boot writes into the home and no other list knows,
  # pinned row-for-row rather than by the total alone: the boot moves
  # code-server's User settings.json into place at
  # templates/workspace/startup.sh.tftpl:230 and publishes the notes library at
  # :166-171, both rewritten every start -- only the settings file spares a
  # symlink -- then writes the cache-proxy config at :344 and, from the shared
  # body in templates/common/terminal-launchers.sh.tftpl, both ~/.grok/bin
  # launchers. Those three go through stack_seed_wanted() and launcher_wanted(),
  # each of which refreshes a stack-marked copy in place and leaves a symlink or
  # the operator's marker-free file alone; none of the five is absent-only, so
  # this manifest is the only thing that
  # can put any one back after that boot ran. A row dropped here is a file no CLI
  # can repair, which the count alone would only catch by accident.
  assert_match "the code-server user settings are a reseed target" \
    $'~/.local/share/code-server/User/settings\.json\trender:templates/workspace/settings\.json\.tftpl' "${lines}"
  assert_match "the context7 cache-proxy config is a reseed target" \
    $'~/.grok/mcp-cache-proxy/config\.json\tfile:templates/common/mcp-cache-proxy\.json' "${lines}"
  assert_match "the notes library is a reseed target" \
    $'~/.grok/notes-setup\.sh\tfile:templates/common/notes-setup\.sh' "${lines}"
  assert_match "the grok terminal launcher is a reseed target" \
    $'~/.grok/bin/grok-build-terminal\texec:templates/common/grok-build-terminal\.sh' "${lines}"
  assert_match "the tmux attach launcher is a reseed target" \
    $'~/.grok/bin/vscode-terminal-tmux\texec:templates/common/vscode-terminal-tmux\.sh' "${lines}"
  # Home-relative targets keep dev-only paths (scripts/, tests/) out of any
  # workspace volume: an absolute target would put this script's trust
  # boundary in the wrong place.
  assert_not_match "no absolute paths" '^/' "${lines}"
  # Every payload reads from this repo's templates/ tree, in one of the three forms
  # the seeder knows. Anchored on the source column rather than grepping the
  # whole line, because a skill's own helper directory is a legitimate nested
  # target path (~/.coder/skills/ez-bazel-first/scripts/owned_files_check.py)
  # while a source of scripts/foo.sh or tests/foo.bats is not a payload at all.
  # exec: is the hook family's kind: the same bytes as file:, written with the
  # executable bit, because the runner starts those scripts directly.
  local bad_source="" source
  while IFS=$'\t' read -r target source; do
    [[ -n ${target} ]] || continue
    [[ ${source} == "file:templates/"* || ${source} == "render:templates/"* ||
       ${source} == "exec:templates/"* ]] ||
      bad_source="${target} -> ${source}"
  done <<<"${lines}"
  [ -z "${bad_source}" ] || fail "a reseed source reads outside templates/: ${bad_source}"
  # Payloads are repo files (file:) or rendered tftpl (render:). Heredoc
  # extraction (block:) is gone; tmux and the agent skill live under common/.
  assert_match "tmux from common" $'file:templates/common/tmux.conf' "${lines}"
  # Both ez-learn skill copies reseed from the one common payload: the chat agent
  # reads ~/.coder/skills/ and the Grok Build CLI reads ~/.agents/skills/, and
  # skill dedupe is first-match-wins, so the twins exist for the two consumers.
  # The ez- prefix keeps the name clear of the upstream built-in memory commands
  # and of the bundled platform skills the CLI would otherwise fetch.
  assert_match "ez-learn skill from common (coder)" \
    $'~/.coder/skills/ez-learn/SKILL.md\tfile:templates/common/ez-learn.SKILL.md' "${lines}"
  assert_match "ez-learn skill from common (agents)" \
    $'~/.agents/skills/ez-learn/SKILL.md\tfile:templates/common/ez-learn.SKILL.md' "${lines}"
  # The two authoring skills ride the same twins-for-two-consumers contract:
  # /ez-skillify and /ez-create-skill are user-invocable in both the chat agent
  # and the CLI, so each needs its own SKILL.md in each home.
  assert_match "ez-skillify skill from common (coder)" \
    $'~/.coder/skills/ez-skillify/SKILL.md\tfile:templates/common/ez-skillify.SKILL.md' "${lines}"
  assert_match "ez-skillify skill from common (agents)" \
    $'~/.agents/skills/ez-skillify/SKILL.md\tfile:templates/common/ez-skillify.SKILL.md' "${lines}"
  assert_match "ez-create-skill skill from common (coder)" \
    $'~/.coder/skills/ez-create-skill/SKILL.md\tfile:templates/common/ez-create-skill.SKILL.md' "${lines}"
  assert_match "ez-create-skill skill from common (agents)" \
    $'~/.agents/skills/ez-create-skill/SKILL.md\tfile:templates/common/ez-create-skill.SKILL.md' "${lines}"
  # ez-bazel-first has no row here any more. The skill converts a repository, so
  # stack-repo-skills.sh.tftpl seeds exactly one copy per Bazel repository into
  # <repo>/.grok/skills/ (templates/common/stack-repo-skills.sh.tftpl:161) and a
  # global copy would advertise a Bazel gate to a session working on a project
  # that has none. Both halves of that move are pinned: the six paths the earlier
  # boot left in the global homes are gone from the reseed list AND present on
  # the retire list. The first claim is worthless without the second -- a target
  # dropped from the manifest alone leaves the stack's own stale copy sitting
  # there forever, owned by nobody.
  local stale_target retired_lines
  retired_lines="$(seed_retired_targets)"
  for stale_target in \
    '~/.coder/skills/ez-bazel-first/SKILL.md' \
    '~/.agents/skills/ez-bazel-first/SKILL.md' \
    '~/.coder/skills/ez-bazel-first/scripts/owned_files_check.py' \
    '~/.agents/skills/ez-bazel-first/scripts/owned_files_check.py' \
    '~/.coder/skills/ez-bazel-first/scripts/glob_budget.py' \
    '~/.agents/skills/ez-bazel-first/scripts/glob_budget.py'; do
    if grep -qxF -- "${stale_target}" <<<"${lines}"; then
      fail "a retired global path is still a reseed target: ${stale_target}"
    fi
    grep -qxF -- "${stale_target}" <<<"${retired_lines}" ||
      fail "${stale_target} is not on the retire list, so nothing cleans it up"
  done
  # The retire list is eight rows: these six plus the two /learn copies. Pin the
  # skill's own share so a row trimmed from it is caught by name and not by the
  # total alone.
  [ "$(printf '%s\n' "${retired_lines}" | grep -c 'ez-bazel-first')" -eq 6 ]

  # The two command skills ship helper programs beside their SKILL.md, and those
  # sit one level deeper, in the skill directory's own scripts/. Both homes need
  # them: the chat agent runs the ~/.coder copy and the CLI runs the ~/.agents
  # copy, and a helper that only landed in one home is a command that half works.
  assert_match "ez-strong-types skill from common (coder)" \
    $'~/.coder/skills/ez-strong-types/SKILL.md\tfile:templates/common/ez-strong-types.SKILL.md' "${lines}"
  assert_match "ez-strong-types skill from common (agents)" \
    $'~/.agents/skills/ez-strong-types/SKILL.md\tfile:templates/common/ez-strong-types.SKILL.md' "${lines}"
  assert_match "ez-strong-types type_baseline from common (coder)" \
    $'~/.coder/skills/ez-strong-types/scripts/type_baseline.py\tfile:templates/common/ez-strong-types.type_baseline.py' "${lines}"
  assert_match "ez-strong-types type_baseline from common (agents)" \
    $'~/.agents/skills/ez-strong-types/scripts/type_baseline.py\tfile:templates/common/ez-strong-types.type_baseline.py' "${lines}"
  # The third repository-conversion command is a lone SKILL.md, with no helper
  # program under it, but it rides the same twins-for-two-consumers contract:
  # /ez-trunk-based-repo has to exist in the chat agent's home and in the CLI's.
  assert_match "ez-trunk-based-repo skill from common (coder)" \
    $'~/.coder/skills/ez-trunk-based-repo/SKILL.md\tfile:templates/common/ez-trunk-based-repo.SKILL.md' "${lines}"
  assert_match "ez-trunk-based-repo skill from common (agents)" \
    $'~/.agents/skills/ez-trunk-based-repo/SKILL.md\tfile:templates/common/ez-trunk-based-repo.SKILL.md' "${lines}"
  # The dispatch planner carries one helper, and it is the one the parent execs
  # before every wave, so a reseed that lands the SKILL.md and drops the checker
  # leaves a skill that teaches a command nothing can run.
  assert_match "ez-micro-plan skill from common (coder)" \
    $'~/.coder/skills/ez-micro-plan/SKILL.md\tfile:templates/common/ez-micro-plan.SKILL.md' "${lines}"
  assert_match "ez-micro-plan skill from common (agents)" \
    $'~/.agents/skills/ez-micro-plan/SKILL.md\tfile:templates/common/ez-micro-plan.SKILL.md' "${lines}"
  assert_match "ez-micro-plan plan_check from common (coder)" \
    $'~/.coder/skills/ez-micro-plan/scripts/plan_check.py\tfile:templates/common/ez-micro-plan.plan_check.py' "${lines}"
  assert_match "ez-micro-plan plan_check from common (agents)" \
    $'~/.agents/skills/ez-micro-plan/scripts/plan_check.py\tfile:templates/common/ez-micro-plan.plan_check.py' "${lines}"
  # Eight of the seventy-one are the nested rows under scripts/: the three skills that
  # carried a helper before the reflection runbooks arrived -- ez-strong-types,
  # ez-micro-plan and ez-code-index, one per home each -- plus the session sweeper of
  # /reflect-and-evolve in both homes. Counted separately from the total so a nested
  # target dropped from the manifest is caught even when the total is restored by some
  # unrelated target (a new lone SKILL.md pair must not move this number).
  # ez-bazel-first's four nested rows left with the skill.
  [ "$(printf '%s\n' "${lines}" | grep -c '/scripts/')" -eq 8 ]
  # And four sit under references/: the evidence checklist of each reflection runbook,
  # in both homes. Its own count because a references/ row is a different shape from a
  # scripts/ one, and a checklist dropped from the manifest must not hide behind the
  # sweeper rows above.
  [ "$(printf '%s\n' "${lines}" | grep -c '/references/')" -eq 4 ]
  assert_not_match "no block kind" $'\tblock:' "${lines}"
}

@test "config_seed: seed_target_owner tells managed from user from absent" {
  # shellcheck source=/dev/null
  source "${LIB}"
  local scratch state
  scratch="$(make_scratch)"
  state="$(seed_target_owner "" "${scratch}/absent.conf")"
  [ "${state}" = "absent" ]
  # Same bytes as the managed copy below: the marker alone decides the owner.
  printf 'set -g mouse on\n' >"${scratch}/user.conf"
  state="$(seed_target_owner "" "${scratch}/user.conf")"
  [ "${state}" = "user" ]
  printf '# managed-by: evo-t1-coder-stack\nset -g mouse on\n' >"${scratch}/managed.conf"
  state="$(seed_target_owner "" "${scratch}/managed.conf")"
  [ "${state}" = "managed" ]
  printf '{"__evoT1Stack": true}\n' >"${scratch}/json.conf"
  state="$(seed_target_owner "" "${scratch}/json.conf")"
  [ "${state}" = "managed" ]
}

@test "config_seed: a config.toml whose comments the CLI deleted still reads as managed" {
  # The regression this pins. `grok mcp add` persists its own settings by
  # parsing ~/.grok/config.toml and writing it back, and that round trip
  # deletes every comment line -- no human involved. When only the comment
  # marker and the JSON key were known, the file silently became user-owned,
  # refresh-configs stopped reseeding it, and mcp-check reported the stack had
  # abandoned it. The plain TOML key survives the same write, so it alone has
  # to read as managed.
  # shellcheck source=/dev/null
  source "${LIB}"
  local scratch state
  scratch="$(make_scratch)"
  printf 'model = "agent"\n[mcp_servers.searxng]\nenabled = true\n__evoT1Stack = true\n' \
    >"${scratch}/config.toml"
  # No comment line left to match: this is the post-rewrite shape, not a
  # hypothetical one.
  [ "$(grep -c '#' "${scratch}/config.toml")" -eq 0 ]
  state="$(seed_target_owner "" "${scratch}/config.toml")"
  [ "${state}" = "managed" ]
}

@test "config_seed: the container probe call carries all three markers as argv words" {
  # The container branch reaches the probe through
  # `docker exec -i <name> sh -c <probe> ... <path> <markers...>`, and the
  # marker texts are separate argv words rather than text folded into the
  # script body. A marker the caller forgets to pass is a marker the workspace
  # never honors, which is exactly how the CLI-dropped-comment bug returned
  # "user" for a config.toml the stack still owned. The docker stub records the
  # exact argv, so this pins what the far-end probe is handed.
  # shellcheck source=/dev/null
  source "${LIB}"
  local scratch logged
  scratch="$(make_scratch)"
  printf 'model = "agent"\n__evoT1Stack = true\n' >"${scratch}/config.toml"
  seed_target_owner "coder-demo-abc" "${scratch}/config.toml" >/dev/null
  logged="$(stub_log docker)"
  assert_match "the probe ran under docker exec" 'exec -i coder-demo-abc sh -c ' "${logged}"
  assert_match "path then the three markers, each its own argv word" \
    "${scratch}/config.toml managed-by: evo-t1-coder-stack \"__evoT1Stack\": true __evoT1Stack = true\$" \
    "${logged}"
}

@test "markers: every file that spells a stack marker spells it as config_seed.sh does" {
  # Ownership is decided by grep -F against these strings, in the lib and in
  # both startup twins alike, so one drifted space in any payload turns a
  # stack-owned file into a user-owned one nothing reseeds. The three canonical
  # spellings are read out of the lib rather than restated here, so the lib
  # stays the only place that spells them out.
  local lib="${REPO_ROOT}/scripts/lib/config_seed.sh"
  local text json toml f bad
  text="$(sed -n "s/^STACK_MARKER_TEXT='\(.*\)'$/\1/p" "${lib}" | tail -n 1)"
  json="$(sed -n "s/^STACK_MARKER_JSON='\(.*\)'$/\1/p" "${lib}" | tail -n 1)"
  toml="$(sed -n "s/^STACK_MARKER_TOML='\(.*\)'$/\1/p" "${lib}" | tail -n 1)"
  [ -n "${text}" ] && [ -n "${json}" ] && [ -n "${toml}" ] ||
    fail "config_seed.sh no longer defines the three marker constants"

  for f in scripts/lib/config_seed.sh scripts/mcp-check.sh \
    templates/workspace/startup.sh.tftpl templates/devcontainer/startup.sh.tftpl \
    templates/workspace/grok-config.toml.tftpl templates/devcontainer/grok-config.toml.tftpl; do
    assert_file_exists "${f} is in the tree" "${REPO_ROOT}/${f}"
    if ! grep -qF -- "${text}" "${REPO_ROOT}/${f}"; then
      fail "${f}: spells no comment marker; expected '${text}'"
    fi
    # Each key form is matched loosely, then required to equal the constant:
    # a missing space or a renamed key is a different string to grep -F.
    bad="$(grep -oE '"__evoT1Stack"[[:space:]]*:[[:space:]]*[A-Za-z0-9_]*' "${REPO_ROOT}/${f}" |
      grep -vxF -- "${json}" || true)"
    [ -z "${bad}" ] || fail "${f}: spells the JSON marker '${bad}', not '${json}'"
    bad="$(grep -oE '__evoT1Stack[[:space:]]*=[[:space:]]*[A-Za-z0-9_]*' "${REPO_ROOT}/${f}" |
      grep -vxF -- "${toml}" || true)"
    [ -z "${bad}" ] || fail "${f}: spells the TOML marker '${bad}', not '${toml}'"
    bad="$(grep -oE 'managed-by:[[:space:]]*[A-Za-z0-9_-]+' "${REPO_ROOT}/${f}" |
      grep -vxF -- "${text}" || true)"
    [ -z "${bad}" ] || fail "${f}: spells the comment marker '${bad}', not '${text}'"
  done
}

@test "markers: the dispatch checker's seed carries the marker, so a stale copy is refreshed and an operator's is not" {
  # The fleet docs name ~/.agents/skills/ez-micro-plan/scripts/plan_check.py as the
  # command every parent runs, and the boot body that lays it
  # (templates/common/ez-micro-plan-check-seed.sh.tftpl) decides what it may overwrite by
  # the same marker contract this reseed decides by. Both decisions rest on bytes the
  # seed itself ships: if templates/common/ez-micro-plan.plan_check.py ever lost its
  # marker line, every copy in every home would read as user-owned and nothing would
  # refresh the fleet's own dispatch gate again. So the classifier runs over the seed
  # first, then over a scratch home planted both ways -- and the marker-free half is the
  # non-vacuity side of the managed half, because a loop that rewrote everything blindly
  # would satisfy the first three assertions and clobber the file this contract exists to
  # leave alone.
  # shellcheck source=/dev/null
  source "${LIB}"
  local seed d target
  seed="${REPO_ROOT}/templates/common/ez-micro-plan.plan_check.py"
  assert_file_exists "the checker the two homes are copied from is in the tree" "${seed}"
  assert_eq "the seed reads as stack-owned to the classifier both seams share" \
    "managed" "$(seed_target_owner "" "${seed}")"

  local scratch
  scratch="$(make_scratch)"
  scratch_home "${scratch}/home"
  for d in .coder .agents; do
    mkdir -p "${scratch}/home/${d}/skills/ez-micro-plan/scripts"
    printf '# managed-by: evo-t1-coder-stack\nprint("the build this workspace booted with")\n' \
      >"${scratch}/home/${d}/skills/ez-micro-plan/scripts/plan_check.py"
  done
  run bash "${REFRESH}" --home "${scratch}/home"
  [ "${status}" -eq 0 ] || { printf 'the reseed exited %s: %s\n' "${status}" "${output}" >&2; return 1; }
  for d in .coder .agents; do
    assert_match "the reseed reports re-materializing the ${d} checker" \
      "${d}/skills/ez-micro-plan/scripts/plan_check\.py: re-materialized" "${output}"
    target="${scratch}/home/${d}/skills/ez-micro-plan/scripts/plan_check.py"
    cmp -s "${target}" "${seed}" || {
      printf 'FAIL: the %s checker is not byte-identical to the seed\n' "${d}" >&2
      return 1; }
  done

  # The same two paths, marker stripped, are somebody else's program now.
  for d in .coder .agents; do
    target="${scratch}/home/${d}/skills/ez-micro-plan/scripts/plan_check.py"
    printf 'print("the operator wrote this checker")\n' >"${target}"
  done
  run bash "${REFRESH}" --home "${scratch}/home"
  [ "${status}" -eq 0 ] || { printf 'the reseed exited %s on a user-owned checker: %s\n' "${status}" "${output}" >&2; return 1; }
  for d in .coder .agents; do
    assert_match "the reseed spares the ${d} checker and says why" \
      "${d}/skills/ez-micro-plan/scripts/plan_check\.py: user - user-owned, left alone" "${output}"
    assert_contains_file "the ${d} operator's checker is still its own bytes" \
      "${scratch}/home/${d}/skills/ez-micro-plan/scripts/plan_check.py" \
      'the operator wrote this checker'
  done
}

@test "config_seed: seed_key_value and seed_render_settings carry API keys" {
  # shellcheck source=/dev/null
  source "${LIB}"
  local scratch out
  scratch="$(make_scratch)"
  local sample='{"cline.apiKey": "sk-from-boot"}'
  local value
  value="$(seed_key_value "${sample}" cline.apiKey)"
  [ "${value}" = "sk-from-boot" ]

  out="${scratch}/rendered.json"
  printf '%s\n' '{"cline.apiKey": "sk-from-boot", "roo.openaiApiKey": "sk-from-boot"}' >"${scratch}/current.json"
  seed_render_settings "${REPO_ROOT}/templates/workspace/settings.json.tftpl" "${out}" "${scratch}/current.json"
  assert_contains_file "url rendered" "${out}" 'host.docker.internal:4000/v1'
  # The theme is the second render seam: a reseed has no coder_parameter to read,
  # so it lands that parameter's own default rather than a token left in the file.
  assert_contains_file "theme rendered" "${out}" '"workbench.colorTheme": "Default Dark Modern"'
  assert_not_match "theme token substituted" 'vscode_color_theme' "$(cat "${out}")"
  assert_contains_file "key carried" "${out}" 'sk-from-boot'
  assert_not_match "dollar-brace unfolded" '\$\$\{' "$(cat "${out}")"
  python3 -c 'import json,sys; json.load(sys.stdin)' <"${out}"
}

@test "refresh-configs: --dry-run --home reports the plan and writes nothing" {
  local scratch
  scratch="$(make_scratch)"
  scratch_home "${scratch}/home"
  local before="${scratch}/before.sha"
  ( cd "${scratch}/home" && find . -type f -exec sha256sum {} + | sort ) >"${before}"

  run bash "${REFRESH}" --dry-run --home "${scratch}/home"
  [ "${status}" -eq 0 ]
  assert_match "user file named" 'left alone \(--force overrides\)' "${output}"
  assert_match "drift reported" 'would re-materialize' "${output}"

  local after="${scratch}/after.sha"
  ( cd "${scratch}/home" && find . -type f -exec sha256sum {} + | sort ) >"${after}"
  cmp -s "${before}" "${after}"
}

@test "refresh-configs: a reseed seeds what is absent and spares what the user owns" {
  local scratch
  scratch="$(make_scratch)"
  scratch_home "${scratch}/home"
  run bash "${REFRESH}" --home "${scratch}/home"
  [ "${status}" -eq 0 ]
  # The marker-free tmux.conf is user-owned and stays byte-identical: its own
  # mouse on survives, where the stack default the reseed would write is off.
  assert_match "user tmux.conf untouched" 'mouse on' "$(cat "${scratch}/home/.tmux.conf")"
  # The managed settings.json was re-rendered from the repo template...
  assert_contains_file "fresh scrollback" "${scratch}/home/.shared/vscode/settings.json" '"terminal.integrated.scrollback": 2000'
  # ...and it kept the key the workspace was handed on its first boot.
  assert_contains_file "key carried" "${scratch}/home/.shared/vscode/settings.json" 'SECRET-KEEP-ME'
  # Absent targets get seeded, twins included.
  assert_file_exists "agents twin" "${scratch}/home/.agents/INSTRUCTIONS.md"
  assert_file_exists "coder skill" "${scratch}/home/.coder/skills/grok-build-delegation/SKILL.md"
  assert_file_exists "coder skill" "${scratch}/home/.coder/skills/ez-learn/SKILL.md"
  assert_file_exists "agents skill" "${scratch}/home/.agents/skills/ez-learn/SKILL.md"
  # Each new skill seeds in both homes: an absent twin means that consumer's
  # slash-command silently never exists, so name every target, not one per skill.
  assert_file_exists "coder skill" "${scratch}/home/.coder/skills/ez-skillify/SKILL.md"
  assert_file_exists "agents skill" "${scratch}/home/.agents/skills/ez-skillify/SKILL.md"
  assert_file_exists "coder skill" "${scratch}/home/.coder/skills/ez-create-skill/SKILL.md"
  assert_file_exists "agents skill" "${scratch}/home/.agents/skills/ez-create-skill/SKILL.md"
  # The stack's own stale global ez-bazel-first copies are gone, all six of them.
  # The fixture planted each with the marker on, which is what makes this a claim
  # rather than a silence: seed_retire_renamed deletes only a copy that reads as
  # managed by seed_target_owner(), so a retire run against a marker-free
  # file would leave it in place and print nothing. The skill has exactly one home
  # now -- the repository tier stack-repo-skills.sh.tftpl writes -- so every global
  # path the earlier boot created has to be named here and in the log.
  local stale_target
  for stale_target in \
    '.coder/skills/ez-bazel-first/SKILL.md' \
    '.agents/skills/ez-bazel-first/SKILL.md' \
    '.coder/skills/ez-bazel-first/scripts/owned_files_check.py' \
    '.agents/skills/ez-bazel-first/scripts/owned_files_check.py' \
    '.coder/skills/ez-bazel-first/scripts/glob_budget.py' \
    '.agents/skills/ez-bazel-first/scripts/glob_budget.py'; do
    assert_file_not_exists "stale global copy retired" "${scratch}/home/${stale_target}"
    assert_match "the reseed reports retiring it" "${stale_target}: retired" "${output}"
  done
  assert_file_exists "coder skill" "${scratch}/home/.coder/skills/ez-strong-types/SKILL.md"
  assert_file_exists "agents skill" "${scratch}/home/.agents/skills/ez-strong-types/SKILL.md"
  assert_file_exists "coder nested helper" \
    "${scratch}/home/.coder/skills/ez-strong-types/scripts/type_baseline.py"
  assert_file_exists "agents nested helper" \
    "${scratch}/home/.agents/skills/ez-strong-types/scripts/type_baseline.py"
  # A seeded helper is the payload, not an empty placeholder: the command's
  # behaviour depends on this program being there and being itself. (The
  # ez-bazel-first helpers are gone from this home, so their payload bytes are
  # proven where the skill actually lands -- the repository tier, in
  # tests/bats/seed-dev-env.bats.)
  assert_contains_file "type_baseline is the repo payload" \
    "${scratch}/home/.agents/skills/ez-strong-types/scripts/type_baseline.py" 'def '
  # The third conversion command has no helper, so both homes getting their own
  # SKILL.md is the whole claim, and the copy has to be the trunk payload.
  assert_file_exists "coder skill" "${scratch}/home/.coder/skills/ez-trunk-based-repo/SKILL.md"
  assert_file_exists "agents skill" "${scratch}/home/.agents/skills/ez-trunk-based-repo/SKILL.md"
  assert_contains_file "trunk skill is the repo payload" \
    "${scratch}/home/.coder/skills/ez-trunk-based-repo/SKILL.md" '^name: ez-trunk-based-repo$'
  assert_contains_file "trunk skill carries the stack marker" \
    "${scratch}/home/.agents/skills/ez-trunk-based-repo/SKILL.md" 'managed-by: evo-t1-coder-stack'
  # The copy the stack seeded under /learn before the rename goes, because it
  # still carries the marker; the marker-free one is whoever's it is, and it
  # stays.
  assert_file_not_exists "retired managed copy" \
    "${scratch}/home/.coder/skills/learn/SKILL.md"
  assert_file_exists "retired user copy spared" \
    "${scratch}/home/.agents/skills/learn/SKILL.md"
  # Every docker call that ran was an exec through the stub or none at all:
  # this tool must never spawn a helper container.
  run grep -E 'docker (run|cp)' <<<"$(stub_log docker)"
  [ "${status}" -ne 0 ]
}

@test "refresh-configs: --force re-materializes a marker-free file too" {
  local scratch
  scratch="$(make_scratch)"
  scratch_home "${scratch}/home"
  run bash "${REFRESH}" --force --home "${scratch}/home"
  [ "${status}" -eq 0 ]
  assert_match "user file replaced under force" 'OVERWRITTEN under --force' "${output}"
  assert_contains_file "tmux.conf reseeded" "${scratch}/home/.tmux.conf" 'set -g mouse off'
}

@test "refresh-configs: discovery names coder- containers and skips the sidecar" {
  # The daemon never exists here; docker resolves through the stub, which
  # replays this exact ps output and refuses every exec (exec runs canned,
  # not passed through, so nothing touches a real filesystem).
  export STUB_COMPOSE_PS='coder-demo-abc
random-x
coder-ws2-dind-sidecar'
  run bash "${REFRESH}" --dry-run --container-root "${BATS_TEST_TMPDIR}/nowhere"
  [ "${status}" -eq 0 ]
  assert_match "workspace container addressed" 'coder-demo-abc' "$(stub_log docker)"
  assert_not_match "sidecar not addressed" 'dind-sidecar' "$(stub_log docker)"
  assert_not_match "foreign container not addressed" 'random-x' "$(stub_log docker)"
}

@test "refresh-configs: --json keeps stdout machine-readable JSON" {
  local scratch
  scratch="$(make_scratch)"
  scratch_home "${scratch}/home"
  run --separate-stderr bash "${REFRESH}" --json --home "${scratch}/home"
  [ "${status}" -eq 0 ]
  # The one-line JSON object sits on stdout; prose went to stderr.
  grep -m1 '^{' <<<"${output}" >"${scratch}/out.json"
  python3 -c '
import json, sys
d = json.load(sys.stdin)
assert d["dry_run"] is False and d["force"] is False, d
# The ninety-four reseed targets, plus the seven stale stack-owned copies this
# home was planted with and the reseed retired: the /learn copy (its ~/.agents
# twin is user-owned, so it earns no entry) and the six global ez-bazel-first
# files the earlier boot left behind. Every target earns exactly one entry, the
# user-owned tmux.conf included, so this count is the size of the manifest read
# back through the JSON channel: a target dropped from config_seed.sh drops an
# entry and fails here, and so does a retire list row that stops reporting.
assert len(d["entries"]) == 101, [e["target"] for e in d["entries"]]
# A seeded entry names its target home-relative but already stripped the tilde
# (the seeder prints the path it rooted at the home), while a retired entry
# keeps the ~/ spelling it is listed under. Check the nested helpers and the
# newest skill by the name the reseed reports, in both homes: the count above
# catches a target that vanished, this catches one traded for another.
targets = [e["target"] for e in d["entries"]]
for want in [".coder/skills/ez-strong-types/scripts/type_baseline.py",
             ".agents/skills/ez-strong-types/scripts/type_baseline.py",
             ".coder/skills/ez-trunk-based-repo/SKILL.md",
             ".agents/skills/ez-trunk-based-repo/SKILL.md",
             ".coder/skills/ez-micro-plan/SKILL.md",
             ".agents/skills/ez-micro-plan/SKILL.md",
             ".coder/skills/ez-micro-plan/scripts/plan_check.py",
             ".agents/skills/ez-micro-plan/scripts/plan_check.py",
             ".coder/skills/skeptical-review/SKILL.md",
             ".agents/skills/skeptical-review/SKILL.md",
             ".coder/skills/reflect-and-evolve/SKILL.md",
             ".agents/skills/reflect-and-evolve/SKILL.md",
             ".coder/skills/reflect-and-evolve/scripts/session_signals.py",
             ".agents/skills/reflect-and-evolve/scripts/session_signals.py",
             ".coder/skills/reflect-and-evolve/references/checklist.md",
             ".coder/skills/reflect-and-evolve-repo/SKILL.md",
             ".agents/skills/reflect-and-evolve-repo/SKILL.md",
             ".coder/skills/reflect-and-evolve-repo/references/checklist.md",
             ".coder/skills/trunk-refactor/SKILL.md",
             ".agents/skills/trunk-refactor/SKILL.md",
             ".coder/skills/noca-ops/SKILL.md",
             ".agents/skills/noca-ops/SKILL.md",
             ".coder/skills/builder-verifier/SKILL.md",
             ".agents/skills/builder-verifier/SKILL.md",
             ".coder/skills/parallel-lanes/SKILL.md",
             ".agents/skills/parallel-lanes/SKILL.md",
             ".coder/skills/best-of-n/SKILL.md",
             ".agents/skills/best-of-n/SKILL.md",
             ".coder/skills/council-of-models/SKILL.md",
             ".agents/skills/council-of-models/SKILL.md",
             ".coder/skills/team-of-reviewers/SKILL.md",
             ".agents/skills/team-of-reviewers/SKILL.md",
             ".local/share/code-server/User/settings.json",
             ".grok/mcp-cache-proxy/config.json",
             ".grok/notes-setup.sh",
             ".grok/bin/grok-build-terminal",
             ".grok/bin/vscode-terminal-tmux",
             ".grok/agents/reviewer.md",
             ".grok/personas/skeptical-reviewer.toml"]:
    assert want in targets, (want, targets)
# ez-bazel-first has no seeded entry in either home any more: it reaches a
# repository through the repo tier, not the global skill homes. Only the retire
# channel may still name it.
seeded = [e for e in d["entries"] if not e["action"].startswith("retired")]
assert not [e["target"] for e in seeded if "ez-bazel-first" in e["target"]], seeded
retired = [e for e in d["entries"] if e["action"].startswith("retired")]
# Seven retired entries, each kept stack-owned by the marker the fixture planted:
# the /learn copy and all six ez-bazel-first paths, both homes, helpers included.
# A retire row here is the only record that the cleanup ran against a file the
# stack owned -- a marker-free copy earns no entry at all, which is the point.
assert sorted(e["target"] for e in retired) == sorted([
    "~/.coder/skills/learn/SKILL.md",
    "~/.coder/skills/ez-bazel-first/SKILL.md",
    "~/.agents/skills/ez-bazel-first/SKILL.md",
    "~/.coder/skills/ez-bazel-first/scripts/owned_files_check.py",
    "~/.agents/skills/ez-bazel-first/scripts/owned_files_check.py",
    "~/.coder/skills/ez-bazel-first/scripts/glob_budget.py",
    "~/.agents/skills/ez-bazel-first/scripts/glob_budget.py",
]), retired
# The marker-free copy is user-owned, so it earns no entry at all.
assert not [e for e in d["entries"] if e["target"] == "~/.agents/skills/learn/SKILL.md"], d
' <"${scratch}/out.json"
}

@test "refresh-configs: against a named container every call is an exec, never a run" {
  # With exec passed through, the seed script runs ON THE HOST against the
  # --container-root tree the stub hands it, so this pins the whole
  # docker-exec plumbing shape the real daemon would see.
  export STUB_COMPOSE_PS='coder-demo-abc'
  local scratch
  scratch="$(make_scratch)"
  mkdir -p "${scratch}/root/.shared/vscode"
  printf 'set -g mouse on\n' >"${scratch}/root/.tmux.conf"
  run bash "${REFRESH}" --container coder-demo-abc --container-root "${scratch}/root"
  [ "${status}" -eq 0 ]
  assert_match "execs were issued" 'exec -i coder-demo-abc' "$(stub_log docker)"
  assert_not_match "no helper container spawned" 'docker run' "$(stub_log docker)"
  assert_not_match "no docker cp used" 'docker cp' "$(stub_log docker)"
  # seed_container_exec and seed_target_owner ran their probe scripts, and
  # seed_container_seed drove the whole reseed list through them.
  [ "$(stub_log_count docker)" -gt 0 ]
}

@test "config_seed: the container probe answers about the path it was handed" {
  # One `docker exec -i <name> sh -c <script> sh <args...>` puts the caller's
  # "sh" in the script's argv0 slot, which is what makes the probe's own $1 the
  # path. A second "sh" anywhere in that chain shifts the probe by one, and
  # seed-owner.sh then reports who owns a file called "sh" in the container's
  # working directory: every target reads absent, so a reseed overwrites the
  # user-owned files it exists to leave alone. The argv log cannot see that --
  # the call is well-formed either way -- so the answer is what gets asserted.
  # shellcheck source=/dev/null
  source "${LIB}"
  local scratch state
  scratch="$(make_scratch)"
  printf -- '---\nname: demo\nmanaged-by: evo-t1-coder-stack\n' >"${scratch}/managed.md"
  printf 'written by hand\n' >"${scratch}/user.md"

  state="$(seed_target_owner "coder-demo-abc" "${scratch}/managed.md")"
  [ "${state}" = "managed" ] || {
    printf 'a marker-carrying file read as %s, which is what a probe reading its\n' "${state}" >&2
    printf 'own argv0 answers when no file named "sh" is there\n' >&2
    return 1; }
  state="$(seed_target_owner "coder-demo-abc" "${scratch}/user.md")"
  [ "${state}" = "user" ] || { printf 'a marker-free file read as %s\n' "${state}" >&2; return 1; }
  state="$(seed_target_owner "coder-demo-abc" "${scratch}/absent.md")"
  [ "${state}" = "absent" ] || { printf 'a missing file read as %s\n' "${state}" >&2; return 1; }
}

@test "refresh-configs: a container reseed writes each payload to its own path" {
  # The test above proves the call was made; this proves the far end understood
  # it. A probe whose $1 is the argv0 word reads and writes a file named "sh" in
  # the working directory, so the payload bytes never reach ~/.grok/hooks/bin/
  # while the CLI still prints a verb for it. The run is given its own cwd so
  # the litter a shifted probe makes is something this test can see and name.
  export STUB_COMPOSE_PS='coder-demo-abc'
  local scratch cwd hook litter
  scratch="$(make_scratch)"
  cwd="${scratch}/cwd"
  mkdir -p "${cwd}" "${scratch}/root/.shared/vscode"
  printf 'set -g mouse on\n' >"${scratch}/root/.tmux.conf"
  run env -C "${cwd}" bash "${REFRESH}" --container coder-demo-abc \
    --container-root "${scratch}/root"
  [ "${status}" -eq 0 ] || {
    printf 'the container reseed exited %s: %s\n' "${status}" "${output}" >&2
    return 1; }

  hook="${scratch}/root/.grok/hooks/bin/secret-guard.sh"
  assert_file_exists "the guard the runner execs" "${hook}"
  grep -q 'managed-by: evo-t1-coder-stack' "${hook}" || {
    printf 'the guard that landed carries no marker\n' >&2
    return 1; }
  [ "$(stat -c '%a' "${hook}")" = "755" ] || {
    printf 'the exec: payload landed as mode %s; the runner starts it directly\n' \
      "$(stat -c '%a' "${hook}")" >&2
    return 1; }

  litter="$(find "${cwd}" -mindepth 1 2>/dev/null | sort | tr '\n' ' ')"
  [ -z "${litter}" ] || {
    printf 'the container exec wrote into its working directory: %s\n' "${litter}" >&2
    return 1; }
}

@test "refresh-configs: --litellm-url renders the url this stack environment publishes" {
  local scratch
  scratch="$(make_scratch)"
  scratch_home "${scratch}/home"
  # A dev stack that remapped LITELLM_PORT has to reseed a settings.json
  # pointing at ITS LiteLLM: 4000 is stable's port, so a hardcoded default
  # would repoint the workspace at the other stack environment.
  run --separate-stderr bash "${REFRESH}" --litellm-url http://host.docker.internal:14000/v1 --home "${scratch}/home"
  [ "${status}" -eq 0 ]
  assert_contains_file "remapped url rendered" "${scratch}/home/.shared/vscode/settings.json" ':14000/v1'
  assert_not_match "stable url absent" ':4000/v1' "$(cat "${scratch}/home/.shared/vscode/settings.json")"
}

@test "refresh-configs: STACK_LITELLM_URL from the environment repoints the reseed too" {
  local scratch
  scratch="$(make_scratch)"
  scratch_home "${scratch}/home"
  run --separate-stderr env STACK_LITELLM_URL=http://host.docker.internal:14000/v1 bash "${REFRESH}" --home "${scratch}/home"
  [ "${status}" -eq 0 ]
  assert_contains_file "env url rendered" "${scratch}/home/.shared/vscode/settings.json" ':14000/v1'
}

@test "refresh-configs: --litellm-url without a value is a usage error" {
  run --separate-stderr bash "${REFRESH}" --litellm-url
  [ "${status}" -ne 0 ]
  assert_match "usage shown on a valueless flag" 'usage: bazelisk run //scripts:refresh-configs --' "${output}"
  assert_match "flag named on stderr" 'litellm-url needs a url' "${stderr}"
}
