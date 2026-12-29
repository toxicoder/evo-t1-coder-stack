#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## stack-advisors.bats - the four advisor skills and the documenter definition
# promise only what this stack can actually run.
#
# The family is five payloads in templates/common/: four runbooks (*.SKILL.md)
# that the coder_script "stack_advisors" body writes into
# ~/.coder/skills/<name>/SKILL.md with a cp twin in ~/.agents/skills/, and one
# role definition (documenter.AGENT.md) that becomes ~/.grok/agents/documenter.md.
# Nothing in a workspace checks any of it at boot. A payload dropped from the tree
# leaves the slash command undiscoverable while the sibling runbooks still read
# fine; a frontmatter that never closes swallows the body into the frontmatter, so
# the skill has no instructions at all; a model: naming a cloud id is read as
# configuration by the CLI and answered only when a parent spawns that role in
# the middle of a fan-out; a mcpInheritance that contradicts its own tools list
# gives a child an empty catalog for the tool its brief says to call; a
# Done-means list that drifted into adjectives turns the run's own gate into a
# claim nobody ran; and a payload grown past the byte headroom its coder_script
# body has to carry shows up as a failed boot, not as a failed push.
#
# Usage: bazelisk test //tests:bats_stack_advisors_test   (from any cwd)
# Safety: reads templates/common/{documenter,performance-optimizer,debugger,
# migrator}.SKILL.md and documenter.AGENT.md, plus the *.AGENT.md and
# *.SKILL.md listings of that directory. Writes nothing.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
MEASURE_ROOT=""
COMMON=""

# The four advisor runbooks, in the order the family's docs list them.
ADVISORS=(documenter performance-optimizer debugger migrator)

# The one role definition the family adds to the six fleet roles.
DEFINITION="documenter"

# The runbook pages the same coder_script "stack_advisors" body seeds beside the four
# advisor runbooks. They reach a workspace that has no Bazel in it exactly the way the
# four do, so the tier rule below reads them too. The floor is this family's own page
# count: fewer than that and the scan is reading less than it claims.
RUNBOOKS=(ez-code-index)

# The helper program that same body lays under the code-index runbook's scripts/ dir.
# It lands in the same skill homes, and the text it prints is what a session reads, so
# a `bazelisk run //scripts:...` living in it teaches a non-Bazel workspace the same
# impossible command a runbook would. Its payload name is the body's write line mapped
# as <skill-dir>.<basename>, which is this directory's convention for a helper.
RUNBOOK_HELPERS=(ez-code-index.code_index.py)

TIER_PAGE_FLOOR=$((${#ADVISORS[@]} + ${#RUNBOOKS[@]} + ${#RUNBOOK_HELPERS[@]}))

# The whole *.AGENT.md set the directory has to hold: the six fleet roles, which
# tests/bats/fleet-agents.bats opens in full, plus this family's seventh. Only the
# directory-level set is claimed here, never the six definitions' contents.
AGENT_SET=(architect documenter explorer implementer reviewer security-auditor tester)

# The *.SKILL.md baseline: the twelve that shipped before this family, plus these
# four. Every one has to stay in the directory; names other suites own (the
# repo-skill roster) may join it, which is why this is a floor and not a count.
SKILL_SET=(bug-hunt debugger documenter ez-bazel-first ez-create-skill ez-learn
  ez-micro-plan ez-skillify ez-strong-types ez-trunk-based-repo
  feature-implementation grok-build-delegation migrator performance-optimizer
  security-audit skeptical-review)

# The only model ids this stack can serve: the local alias table in
# litellm/config.yaml, with no cloud transport behind it (docs/litellm-routing.md).
# The advisor family routes over three of them; the roster is the served set, so a
# lane the config gains joins it here too.
LOCAL_ROSTER=(agent agent-explore agent-review agent-swarm agent-swarm-fast
  agent-swarm-high agent-swarm-low agent-low agent-medium agent-xhigh
  agent-xhigh-fast)

# The id prefixes a cloud provider answers to. One of them anywhere in a payload
# claims a box this stack cannot reach.
CLOUD_TOKENS=(gpt- claude gemini mistral ollama/ openai/ anthropic)

# The two tool names that make an MCP catalog worth rendering at all
# (~/.grok/docs/user-guide/16-subagents.md): a definition whose tools name neither
# has nothing to inherit.
MCP_TOOLS=(search_tool use_tool)

# Per-payload and family byte ceilings. Each skill is interpolated into a
# coder_script body that is exec'd, so one payload over 12 KiB is one argument
# past MAX_ARG_STRLEN; the family total is the room the four leave the rest of that
# body inside the same ceiling.
SKILL_BYTE_LIMIT=12288
FAMILY_BYTE_LIMIT=40960

# skill_path <stem> -- the runbook for one advisor.
skill_path() {
  printf '%s' "${COMMON}/${1}.SKILL.md"
}

# definition_path -- the payload for the role definition.
definition_path() {
  printf '%s' "${COMMON}/${DEFINITION}.AGENT.md"
}

# family_paths -- all five payloads, one per line.
family_paths() {
  local name
  for name in "${ADVISORS[@]}"; do
    printf '%s\n' "$(skill_path "${name}")"
  done
  printf '%s\n' "$(definition_path)"
}

# count_suffix <ext> -- how many payload files of one extension the directory
# holds. -e rather than -type f: under a Bazel runfiles tree every payload is a
# symlink into the source, and a type test reads the link, not the file.
count_suffix() {
  local n=0 candidate
  for candidate in "${COMMON}"/*."${1}"; do
    [[ -e "${candidate}" ]] && n=$((n + 1))
  done
  printf '%s' "${n}"
}

# dir_stems <ext> -- the stems of that extension's files, sorted, one per line.
dir_stems() {
  local candidate
  for candidate in "${COMMON}"/*."${1}"; do
    [[ -e "${candidate}" ]] || continue
    basename "${candidate}" ".${1}"
  done | LC_ALL=C sort
}

# is_local_alias <value> -- is this model id one of the lanes above.
is_local_alias() {
  local name
  for name in "${LOCAL_ROSTER[@]}"; do
    [ "${name}" = "${1}" ] && return 0
  done
  return 1
}

# The Done-means parser. Reads one runbook; argv[2] picks the claim so each test
# reports the failure it asked about. A Done-means section is the run's own gate,
# so it has to be the last section and it has to hold something someone can run:
# commands written in markdown code, which is an inline backtick span or an
# indented block, and prose is neither. The block test requires a blank line
# before it, because that is what separates a code block from a wrapped list item
# -- without it every continued bullet reads as a command.
DONE_PROG='
import re, sys
path = sys.argv[1]
mode = sys.argv[2]
text = open(path, encoding="utf-8", errors="surrogateescape").read()
lines = text.splitlines()
heads = [i for i, line in enumerate(lines) if line.startswith("## ")]
if not heads:
    sys.exit("FAIL: %s has no level-2 heading, so it has no Done means section" % path)
last = heads[-1]
if lines[last].strip() != "## Done means":
    sys.exit("FAIL: %s ends with %r, not with its ## Done means section"
             % (path, lines[last].strip()))
if mode == "heading":
    sys.exit(0)
candidates = []
in_block = False
previous_blank = True
for line in lines[last + 1:]:
    if not line.strip():
        previous_blank = True
        in_block = False
        continue
    indented = line.startswith("    ") or line.startswith("\t")
    if indented and (previous_blank or in_block):
        in_block = True
        candidates.append(line.strip())
    else:
        in_block = False
        candidates.extend(span.strip() for span in re.findall(r"`([^`]+)`", line))
    previous_blank = False
if not candidates:
    sys.exit("FAIL: %s: its Done means section holds no backticked span and no "
             "indented command block, so nothing in it is something anyone ran" % path)
def is_command(text):
    text = text.split("#")[0].strip()
    # A runbook that discovers its gate cannot print a command it has not found
    # yet: what it owes the reader is the placeholder they replace with the one they
    # discovered. That is a command someone runs, not an adjective, so it counts.
    placeholder = re.match(r"^<([^<>]+)>$", text)
    if placeholder and re.search(r"gate|test|lint|check|command", placeholder.group(1)):
        return True
    if not re.match(r"^[a-z][a-z0-9_.-]*(\s|$)", text):
        return False
    if len(text.split()) < 2:
        return False
    return bool(re.search(r"(/|--\w|<[^>]+>|\.(sh|py|bazel|md)\b)", text))
if not [c for c in candidates if is_command(c)]:
    sys.exit("FAIL: %s: its Done means section states no command, only prose; its "
             "code spans and block lines were: %s" % (path, " | ".join(candidates[:4])))
'

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" ||
    skip "cannot locate the repo root (no docker-compose.yml marker)"
  # The byte gates count the shipping file, not an instrumented mirror of it.
  MEASURE_ROOT="$(bats_source_repo_root)" ||
    skip "cannot locate the source checkout the payload bytes come from"
  COMMON="${REPO_ROOT}/templates/common"
}

# ---------------------------------------------------------------------------
# The five payloads, and the set the directory holds.
# ---------------------------------------------------------------------------

# render_advisors <out> -- the seed body rendered for execution. Each payload becomes one
# line naming its key, so an assertion about which file holds which body is also a check
# that the body writes each key to the path the manifest names. The boot logger comes from
# bats_render_tftpl, which splices the real templates/common/boot-log.lib.sh and refuses a
# caller that tries to pass its own: a stubbed library defines no verbs, the body has no
# set -e, and the run "passes" while proving nothing. The same helper fails the render when
# the body gains a key this list does not name, which is what kept this suite honest.
render_advisors() {
  local out="${1}"
  bats_render_tftpl "${COMMON}/stack-advisors.sh.tftpl" "${out}" \
    documenter_skill="SEEDED documenter_skill" \
    documenter_agent="SEEDED documenter_agent" \
    performance_optimizer_skill="SEEDED performance_optimizer_skill" \
    debugger_skill="SEEDED debugger_skill" \
    migrator_skill="SEEDED migrator_skill" \
    ez_code_index_skill="SEEDED ez_code_index_skill" \
    ez_code_index_py="SEEDED ez_code_index_py"
}

@test "advisors seed: one render fills both homes and the agents copy is a cp of the managed one" {
  local home rendered key
  home="${BATS_TEST_TMPDIR}/home"
  rendered="${BATS_TEST_TMPDIR}/advisors.sh"
  mkdir -p "${home}"
  render_advisors "${rendered}"

  run env HOME="${home}" sh "${rendered}"
  [ "${status}" -eq 0 ] || { printf 'the advisor body exited %s: %s\n' "${status}" "${output}" >&2; return 1; }
  # Silence is a claim about what the BODY printed. The logger's framing, its per-file
  # ok:/note: lines and its closing summary are the boot log an operator reads and always
  # appear, so they are stripped first; warning: and error: deliberately survive the strip,
  # which keeps this a real claim - a first install with something to complain about still
  # goes red here.
  local printed
  printed="$(printf '%s\n' "${output}" | bats_strip_boot_lines)"
  [ -z "${printed}" ] || { printf 'a healthy first install printed %s\n' "${printed}" >&2; return 1; }
  # And the narration is really there: a body that went silent through the whole install
  # would satisfy every check above and leave an operator with a start log that says
  # nothing about how far the boot got.
  printf '%s\n' "${output}" | grep -q '^== stack advisors: start ==$' || {
    printf 'the seed never opened its log, so a boot that stalled looks like a clean one\n' >&2
    return 1; }
  printf '%s\n' "${output}" | grep -qE '^summary: [0-9]+ ok, 0 warnings, 0 failed ' || {
    printf 'the seed never closed its log with a clean summary: %s\n' "${output}" >&2
    return 1; }

  for key in documenter performance-optimizer debugger migrator ez-code-index; do
    assert_file_exists "the managed copy of ${key}" "${home}/.coder/skills/${key}/SKILL.md"
    assert_file_exists "the CLI copy of ${key}" "${home}/.agents/skills/${key}/SKILL.md"
    cmp -s "${home}/.coder/skills/${key}/SKILL.md" "${home}/.agents/skills/${key}/SKILL.md" || {
      printf 'the two homes disagree about %s, so first-match-wins decides which one runs\n' "${key}" >&2
      return 1; }
  done
  assert_file_exists "the role the skill dispatches" "${home}/.grok/agents/documenter.md"
  assert_file_exists "the indexer helper beside its skill" \
    "${home}/.coder/skills/ez-code-index/scripts/code_index.py"
  assert_file_exists "the helper's twin" \
    "${home}/.agents/skills/ez-code-index/scripts/code_index.py"
  grep -q 'SEEDED ez_code_index_py' "${home}/.coder/skills/ez-code-index/scripts/code_index.py" || {
    printf 'the helper landed somewhere other than the scripts/ subdir its skill names\n' >&2
    return 1; }

  # Second start: absent-only means nothing written and nothing printed.
  local before after
  before="$(find "${home}/.coder" "${home}/.agents" "${home}/.grok" -type f -exec cksum {} \; | sort)"
  run env HOME="${home}" sh "${rendered}"
  [ "${status}" -eq 0 ] || { printf 'the second start exited %s\n' "${status}" >&2; return 1; }
  # Same claim as the first install, over the same strip: absent-only means the body added
  # nothing of its own to the second start, while still telling the operator it ran.
  printed="$(printf '%s\n' "${output}" | bats_strip_boot_lines)"
  [ -z "${printed}" ] || { printf 'the second start printed %s\n' "${printed}" >&2; return 1; }
  after="$(find "${home}/.coder" "${home}/.agents" "${home}/.grok" -type f -exec cksum {} \; | sort)"
  [ "${before}" = "${after}" ] || { printf 'the second start rewrote files it does not own\n' >&2; return 1; }
}

@test "advisors seed: a planted symlink stops that one write, loudly, and the rest still install" {
  # cat and cp both follow a link, so without the refusal in writable() a planted link at
  # a payload path -- or at the directory above it -- would have the boot replace a file
  # this body does not own. That is the failure this guards, and it has to be visible: a
  # skill that quietly failed to install is invisible until someone asks it for advice.
  local home rendered victim
  home="${BATS_TEST_TMPDIR}/home"
  rendered="${BATS_TEST_TMPDIR}/advisors.sh"
  mkdir -p "${home}/victim" "${home}/victimdir"
  render_advisors "${rendered}"

  victim="${home}/victim/SKILL.md"
  printf 'a file this body does not own\n' >"${victim}"
  mkdir -p "${home}/.coder/skills/documenter" "${home}/.agents/skills/documenter"
  ln -s "${victim}" "${home}/.agents/skills/documenter/SKILL.md"
  ln -s "${home}/victimdir" "${home}/.coder/skills/debugger"

  run env HOME="${home}" sh "${rendered}"
  [ "${status}" -eq 0 ] || { printf 'a refused write must not fail the boot: exit %s %s\n' "${status}" "${output}" >&2; return 1; }
  grep -q 'does not own' "${victim}" || {
    printf 'a planted link was written through: %s\n' "$(cat "${victim}")" >&2
    return 1; }
  [ ! -e "${home}/victimdir/SKILL.md" ] || {
    printf 'a linked skill directory was written through\n' >&2
    return 1; }
  printf '%s\n' "${output}" | grep -q 'warning:' || {
    printf 'a refused write passed without a word: %s\n' "${output}" >&2
    return 1; }
  printf '%s\n' "${output}" | grep -q 'documenter/SKILL.md' || {
    printf 'the warning did not name the path it refused: %s\n' "${output}" >&2
    return 1; }
  printf '%s\n' "${output}" | grep -q 'debugger/SKILL.md' || {
    printf 'a write refused through its directory went unmentioned: %s\n' "${output}" >&2
    return 1; }

  # The refusal is one file deep, not the whole family.
  local key
  for key in performance-optimizer migrator ez-code-index; do
    assert_file_exists "${key} still installed" "${home}/.coder/skills/${key}/SKILL.md"
    assert_file_exists "${key} twin still installed" "${home}/.agents/skills/${key}/SKILL.md"
  done
  assert_file_exists "the documenter skill still installed" "${home}/.coder/skills/documenter/SKILL.md"
}

@test "advisors: all five payloads ship and none is empty" {
  # A payload that vanished leaves a slash command nobody can invoke and a role no
  # parent can spawn, while every sibling file still reads perfectly -- the only
  # symptom is a command that is simply not there. An empty one is worse than an
  # absent one: discovery finds it and the child gets no brief.
  local path
  while IFS= read -r path; do
    assert_file_exists "the payload is in the tree" "${path}"
    [ -s "${path}" ] || {
      printf 'FAIL: %s exists but is empty - the seeded copy carries no body\n' \
        "${path}" >&2
      return 1; }
  done < <(family_paths)
}

@test "advisors: the *.AGENT.md set is exact and the four skills joined the skill family" {
  # For the definition the claim is the exact set, not presence: an eighth
  # *.AGENT.md nobody registered is a role that reaches no workspace, and a
  # vanished one leaves a home path nothing fills. The skills are the opposite --
  # only these four are this family's, and the directory holds rosters other suites
  # own (tests/bats/ez-repo-skill-authoring.bats:56-72), so the claim here is that
  # the four joined and nothing that shipped before went missing.
  local name actual expected n
  assert_eq "templates/common holds exactly seven *.AGENT.md" "7" "$(count_suffix AGENT.md)"
  actual="$(dir_stems AGENT.md)"
  expected="$(printf '%s\n' "${AGENT_SET[@]}" | LC_ALL=C sort)"
  if [ "${actual}" != "${expected}" ]; then
    printf 'FAIL: %s holds a different *.AGENT.md set than the seven the fleet and this family ship:\n' \
      "${COMMON}" >&2
    diff <(printf '%s\n' "${expected}") <(printf '%s\n' "${actual}") >&2
    return 1
  fi

  for name in "${SKILL_SET[@]}"; do
    [[ -e "${COMMON}/${name}.SKILL.md" ]] || {
      printf 'FAIL: %s lost %s.SKILL.md - a runbook that stopped shipping leaves its slash command undiscoverable\n' \
        "${COMMON}" "${name}" >&2
      return 1; }
  done
  n="$(count_suffix SKILL.md)"
  [ "${n}" -ge "${#SKILL_SET[@]}" ] || {
    printf 'FAIL: %s holds %s *.SKILL.md, fewer than the %s the stack ships\n' \
      "${COMMON}" "${n}" "${#SKILL_SET[@]}" >&2
    return 1; }
}

@test "advisors: each opens its frontmatter on line 1 and closes it above the marker" {
  # A file whose first line is not --- has no frontmatter at all, so the CLI
  # registers neither the skill nor the role while the file reads fine. And the
  # marker is provenance, not structure: above line 1 it is never read, and inside
  # the frontmatter it becomes an undocumented key -- while the seeder's own probe
  # greps for that string and stops refreshing a copy that lost it.
  local path close marker
  while IFS= read -r path; do
    run head -n 1 "${path}"
    assert_eq "$(basename "${path}") opens the frontmatter on line 1" "---" "${output}"

    close="$(awk 'NR > 2 && /^---[[:space:]]*$/ { print NR; exit }' "${path}")"
    [ -n "${close}" ] || {
      printf 'FAIL: %s never closes its frontmatter - the body below is parsed as frontmatter\n' \
        "${path}" >&2
      return 1; }

    marker="$(grep -nF 'managed-by: evo-t1-coder-stack' "${path}" | head -n 1 | cut -d: -f1)"
    [ -n "${marker}" ] || {
      printf 'FAIL: %s lost the managed-by marker - the boot stops refreshing this copy\n' \
        "${path}" >&2
      return 1; }
    [ "${marker}" -gt "${close}" ] || {
      printf 'FAIL: %s carries the managed-by marker at line %s, inside the frontmatter that closes at %s\n' \
        "${path}" "${marker}" "${close}" >&2
      return 1; }
  done < <(family_paths)
}

# ---------------------------------------------------------------------------
# The cloud-model gate: nothing in this family may name a box the proxy cannot
# reach. LiteLLM over the three Spark boxes is the only transport here.
# ---------------------------------------------------------------------------

@test "advisors: no payload names a cloud model id" {
  # The most important claim in this suite. An id the alias table does not serve
  # is not a boot failure: the spawn simply dies, mid-fan-out, in whatever run was
  # counting on that lane. Scanned as fixed strings, case-sensitively: model ids
  # are lower-case, and the reserved CLAUDE_PROJECT_DIR environment variable names
  # a path, never a model.
  local path token n
  while IFS= read -r path; do
    for token in "${CLOUD_TOKENS[@]}"; do
      n="$(grep -cF -- "${token}" "${path}" || true)"
      assert_eq "$(basename "${path}") names no ${token} model id" "0" "${n}"
    done
  done < <(family_paths)
}

@test "documenter definition: every model line is a local lane" {
  # Checked per line rather than by one grep, because a second model: added later
  # -- in a frontmatter mapping, or in a tools example the CLI still reads -- is
  # exactly the line that would slip past a whole-file scan for agent-swarm.
  local path value n_model_lines
  path="$(definition_path)"
  n_model_lines="$(grep -cE '^[[:space:]]*model:' "${path}" || true)"
  [ "${n_model_lines}" -ge 1 ] || {
    printf 'FAIL: %s declares no model: line, so the role inherits whatever the spawner defaults to\n' \
      "${path}" >&2
    return 1; }

  while IFS= read -r value; do
    is_local_alias "${value}" || {
      printf 'FAIL: %s declares model: %s, which is not one of the local lanes: %s\n' \
        "${path}" "${value}" "${LOCAL_ROSTER[*]}" >&2
      return 1; }
  done < <(sed -nE 's/^[[:space:]]*model:[[:space:]]*//p' "${path}")
}

@test "documenter definition: it rides agent-swarm, names its tools, and inherits no MCP catalog" {
  # Three keys that have to agree. agent-swarm is the fan-out lane a writer wave
  # rides (a pinned definition holds one box and deepens the proxy queue); an empty
  # tools list is a role with no instruments at all; and mcpInheritance: none is
  # the honest answer for a tools list that names neither search_tool nor use_tool,
  # because an inherited catalog would render nothing and cost a render.
  local path tools named value
  path="$(definition_path)"
  assert_contains_file "documenter.AGENT.md rides the fan-out lane" "${path}" \
    '^model:[[:space:]]*agent-swarm$'
  assert_contains_file "documenter.AGENT.md declares a tools list" "${path}" \
    '^tools:[[:space:]]*[^[:space:]]'
  assert_contains_file "documenter.AGENT.md inherits no MCP catalog" "${path}" \
    '^mcpInheritance:[[:space:]]*none$'

  tools="$(sed -nE 's/^tools:[[:space:]]*//p' "${path}" | head -n 1)"
  local IFS=,
  read -r -a named <<<"$(printf '%s' "${tools}" | tr -d '[:space:]')"
  [ "${#named[@]}" -ge 1 ] || {
    printf 'FAIL: %s names no tool in its tools list: [%s]\n' "${path}" "${tools}" >&2
    return 1; }
  for value in "${named[@]}"; do
    [[ "${value}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || {
      printf 'FAIL: %s lists a tool name that is not an identifier: %s\n' \
        "${path}" "${value}" >&2
      return 1; }
  done

  local mcp
  for mcp in "${MCP_TOOLS[@]}"; do
    assert_not_match "documenter.AGENT.md names no MCP tool, so none is right" \
      "(^|,)${mcp}(,|$)" "${tools// /}"
  done
}

# ---------------------------------------------------------------------------
# The lanes each runbook rides.
# ---------------------------------------------------------------------------

@test "advisor skills: each names the three lanes it rides" {
  # Every runbook fans out over the same three: a mapper, a writer wave, and an
  # independent skeptic. A runbook that stopped naming one has quietly moved that
  # lane onto the pinned default, which holds a box and deepens the queue -- and no
  # boot complains, because a lane name is prose to the CLI.
  local name path lane
  for name in "${ADVISORS[@]}"; do
    path="$(skill_path "${name}")"
    for lane in agent-explore agent-swarm agent-review; do
      assert_contains_file "${name}.SKILL.md names ${lane}" "${path}" "${lane}"
    done
  done
}

@test "advisor skills: each lane is named for the role it carries" {
  # Presence alone is satisfied by the roster line every runbook opens with, which
  # is prose about aliases. The claim that matters is the pairing: explore maps,
  # swarm writes, review doubts. reviewer is not an accepted role word here, because
  # the lane name itself contains review and would match on every line.
  local name path lane lines role_re
  for name in "${ADVISORS[@]}"; do
    path="$(skill_path "${name}")"
    for lane in agent-explore agent-swarm agent-review; do
      case "${lane}" in
        agent-explore) role_re='map|read-only' ;;
        agent-swarm) role_re='writer|fan-out|spreads' ;;
        agent-review) role_re='skeptic|independent' ;;
      esac
      lines="$(grep -nF -- "${lane}" "${path}" || true)"
      printf '%s\n' "${lines}" | grep -Eiq -- "${role_re}" || {
        printf 'FAIL: %s names %s but never for its role (expected a line matching /%s/)\n' \
          "${path}" "${lane}" "${role_re}" >&2
        return 1; }
    done
  done
}

# ---------------------------------------------------------------------------
# The Done-means section: the run's own gate, written as commands.
# ---------------------------------------------------------------------------

@test "advisor skills: each ends with its Done means section" {
  # Last, not merely present. A section that stopped being the closing one means
  # someone appended work after the gate, and the run ends on that instead of on
  # the checklist the whole runbook was written to satisfy.
  local name
  for name in "${ADVISORS[@]}"; do
    python3 -c "${DONE_PROG}" "$(skill_path "${name}")" heading
  done
}

@test "advisor skills: each Done means section carries a command, not an adjective" {
  # The section is what the parent reads as done, so an item has to be something
  # someone ran. A section of adjectives passes a read-through and ships a run that
  # verified nothing -- which is the failure this family exists to prevent.
  #
  # The command may be a <placeholder>: these four are seeded into every workspace,
  # so the gate they owe is the one the reader discovers in their own repository,
  # and a runbook cannot print a command it has not found yet.
  local name
  for name in "${ADVISORS[@]}"; do
    python3 -c "${DONE_PROG}" "$(skill_path "${name}")" command
  done
}

@test "advisor skills: no runbook hands the reader this repository's targets as its gate" {
  # Same tier rule as tests/bats/ez-skill-authoring.bats: an advisor runbook may
  # name bazelisk query as ONE way to read a gate out of a repository, but a runbook
  # that prints `bazelisk test //:something` as the gate teaches a session in a
  # non-Bazel project to run a command that cannot exist there.
  local name hits
  for name in "${ADVISORS[@]}"; do
    hits="$(grep -nE 'bazelisk (test|run) //' "$(skill_path "${name}")" || true)"
    [ -z "${hits}" ] || {
      printf 'FAIL: %s states a bazel target as a command to run; the family is seeded into every workspace, so it has to tell the reader how to discover the repository gate:\n%s\n' \
        "$(skill_path "${name}")" "${hits}" >&2
      return 1; }
  done
}

# @function advisors_body_pages
# Print one path per page the coder_script "stack_advisors" body seeds into a skill home,
# as templates/common/<skill-dir>.<basename>, sorted and deduped: the four advisor
# runbooks, the code-index runbook, and the code-index helper program the body writes
# into that skill's scripts/ dir. The list is read out of the body's own
# `cat >"$HOME/.coder/skills/<dir>/<basename>"` lines rather than kept by hand, because
# the claim the tier scan makes is about what that body seeds: a page added there joins
# the scan with no edit here, and a page renamed away is the count case below refusing
# the drop instead of the scan silently opening one less file. The one mapping, the
# payload name this directory uses for a helper, is what lets a runbook and its program
# be derived by the same read.
# Globals:
#   COMMON
# Arguments:
#   None
# Outputs:
#   One payload path per seeded page, on stdout
# Returns:
#   0 always, so a body that lays no page is the count case's finding, not a here-string
#   that reads one empty name
advisors_body_pages() {
  local rel dir base
  grep -oE 'cat >"\$HOME/\.coder/skills/[^"]+"' \
    "${COMMON}/stack-advisors.sh.tftpl" |
    sed -E 's#^cat >"\$HOME/\.coder/skills/##; s#"$##' |
    LC_ALL=C sort -u |
    while IFS= read -r rel; do
      dir="${rel%%/*}"
      base="${rel##*/}"
      printf '%s\n' "${COMMON}/${dir}.${base}"
    done
}

# @function tier_illegal_lines
# Print one "<file>:<line>: <text>" line per line of one payload that states a Bazel
# target as a command to run. This is the tier rule tests/bats/ez-skill-authoring.bats
# applies to the skill family, lifted out of the advisor loop so one scan covers every
# page the seeding body lays, the code-index runbook included: that page is written into
# the same skill homes, and a `bazelisk run //scripts:...` sitting in it teaches a session
# in a non-Bazel project to run a command that cannot exist there.
# Globals:
#   None
# Arguments:
#   $1 - the payload to scan
# Outputs:
#   One offence line per hit, on stdout; a missing payload is a FAIL line on stderr
# Returns:
#   0 when the scan ran, 1 when there was no payload to read -- an absent page has to
#   read as a broken scan, never as a clean one
tier_illegal_lines() {
  local file="${1}"
  [[ -f "${file}" ]] || {
    printf 'FAIL: the tier scan has no page to read at %s\n' "${file}" >&2
    return 1
  }
  grep -nE 'bazelisk (test|run) //' "${file}" | sed "s|^|${file}:|" || true
}

# @function tier_planted_finding
# Prove the tier scan still bites on one page rather than merely reporting it clean. Copy
# the page to scratch, require the copy reads clean before anything is added, append
# <plant> as the copy's own sentence, and require the scan prints that sentence with the
# copy's path and its line. The page in the tree is only ever read, and a copy that
# refused something before the plant is a failure rather than a head start, because then
# the finding belongs to the payload and not to this probe.
# Globals:
#   BATS_TEST_TMPDIR
# Arguments:
#   $1 - the page to copy into scratch
#   $2 - the illegal form to plant as the copy's own prose
# Outputs:
#   One line per broken side, on stderr
# Returns:
#   0 when the copy was clean before the plant and convicted by path and line after it,
#   1 otherwise
tier_planted_finding() {
  local file="${1}" plant="${2}" scratch probe hits last comment=""
  [[ -f "${file}" ]] || {
    printf 'FAIL: the planted tier probe has no page to copy at %s\n' "${file}" >&2
    return 1
  }
  # The copy keeps the page's own extension, so a helper program is probed as the program
  # it is and a runbook as the prose it is.
  scratch="$(mktemp -d "${BATS_TEST_TMPDIR}/tier.XXXXXX")"
  probe="${scratch}/planted-tier.${file##*.}"
  cp "${file}" "${probe}"
  # A page with no final newline would weld the plant onto its own last sentence and move
  # the finding off the line this function has to name.
  [[ -z "$(tail -c 1 "${probe}")" ]] || printf '\n' >>"${probe}"

  hits="$(tier_illegal_lines "${probe}")"
  [[ -z "${hits}" ]] || {
    printf 'FAIL: %s was refused before anything was planted, so the finding is the page and not the plant: %s\n' \
      "${file}" "${hits}" >&2
    return 1
  }

  # A blank line and a neutral sentence stand between the page and the plant, so the plant
  # never inherits an exemption from the page's own last line. A .py page takes the plant as
  # a comment and has to still compile afterwards, so the finding is one line the scan read
  # and not a syntax error this probe wrote into the copy.
  [[ "${file}" == *.py ]] && comment="# "
  printf '\n%sGate it by running %s and reading its verdict.\n' "${comment}" "${plant}" >>"${probe}"
  if [[ "${file}" == *.py ]]; then
    python3 -m py_compile "${probe}" >/dev/null 2>&1 || {
      printf 'FAIL: the planted copy %s no longer compiles, so the tier finding would be this probe breaking the helper rather than the scan reading a line of it\n' "${probe}" >&2
      return 1
    }
  fi
  last="$(wc -l <"${probe}")"
  last="${last//[[:space:]]/}"
  hits="$(tier_illegal_lines "${probe}")"
  [[ "${hits}" == "${probe}:${last}:"*"${plant}"* ]] || {
    printf 'FAIL: the tier scan did not convict the planted %s at %s:%s; it printed: %s\n' \
      "${plant}" "${probe}" "${last}" "${hits}" >&2
    return 1
  }
}

@test "advisor skills: the tier scan reads every page the seeding body lays" {
  # Non-vacuity. The case below is only as wide as the list it walks, and a list kept by
  # hand goes stale the day a page is renamed: the scan opens one fewer file and still
  # prints a pass, which is how the code-index runbook sat unconvicted while four
  # runbooks were read every run. So this case pins the list against both the body that
  # seeds it and the family it is documented to hold.
  local pages count path stem missing
  pages="$(advisors_body_pages)"
  count="$(printf '%s\n' "${pages}" | grep -c . || true)"
  [ "${count}" -ge "${TIER_PAGE_FLOOR}" ] || {
    printf 'FAIL: the seeding body lays %s skill pages, fewer than the %s this family holds, so the tier scan is reading less than it claims:\n%s\n' \
      "${count}" "${TIER_PAGE_FLOOR}" "${pages}" >&2
    return 1; }

  for stem in "${ADVISORS[@]}" "${RUNBOOKS[@]}"; do
    printf '%s\n' "${pages}" | grep -qx -- "$(skill_path "${stem}")" || {
      printf 'FAIL: the seeding body lays no page for %s, so the tier scan cannot see %s.SKILL.md any more; the body is %s\n' \
        "${stem}" "${stem}" "${COMMON}/stack-advisors.sh.tftpl" >&2
      return 1; }
  done

  # The helper program too: a body that stopped writing it into the skill home would
  # otherwise take that page out of the scan without a word.
  for helper in "${RUNBOOK_HELPERS[@]}"; do
    printf '%s\n' "${pages}" | grep -qx -- "${COMMON}/${helper}" || {
      printf 'FAIL: the seeding body lays no page for %s, so the tier scan cannot see that helper any more; the body is %s\n' \
        "${helper}" "${COMMON}/stack-advisors.sh.tftpl" >&2
      return 1; }
  done

  # A page the body names but the tree does not hold is a scan reading nothing, so every
  # derived path has to be a page with bytes in it.
  missing=""
  while IFS= read -r path; do
    [[ -s "${path}" ]] || missing="${missing}${path}"$'\n'
  done <<<"${pages}"
  [ -z "${missing}" ] || {
    printf 'FAIL: the seeding body lays these pages but they are absent or empty, so the tier scan would read nothing from them:\n%s' \
      "${missing}" >&2
    return 1; }
}

@test "advisor skills: no page the seeding body lays hands the reader this repository's targets as its gate" {
  # The widened tier rule: the four advisor runbooks and every runbook page the same body
  # seeds, in one scan. A page added to the body joins this case on its own; the case
  # above is what stops the joining from being silently skipped.
  local path hits scanned=0
  while IFS= read -r path; do
    hits="$(tier_illegal_lines "${path}")" || return 1
    [ -z "${hits}" ] || {
      printf 'FAIL: %s states a bazel target as a command to run; the family is seeded into every workspace, so it has to tell the reader how to discover the repository gate:\n%s\n' \
        "${path}" "${hits}" >&2
      return 1; }
    scanned=$((scanned + 1))
  done <<<"$(advisors_body_pages)"
  [ "${scanned}" -ge "${TIER_PAGE_FLOOR}" ] || {
    printf 'FAIL: the tier scan read %s pages, fewer than the %s the seeding body lays\n' \
      "${scanned}" "${TIER_PAGE_FLOOR}" >&2
    return 1; }
}

@test "advisor skills: the tier scan convicts a planted target on every page it claims" {
  # The gate that cannot fail is the defect this case guards: the tier rule claimed the
  # family and walked four files, so the illegal form lived in the runbook page the same
  # body seeds until a sibling deleted it by hand. Planting it in a scratch copy of each
  # page is what makes "the scan reads this page" a fact rather than an intention.
  local path planted=0
  while IFS= read -r path; do
    tier_planted_finding "${path}" 'bazelisk run //scripts:subagent-check' || return 1
    planted=$((planted + 1))
  done <<<"$(advisors_body_pages)"
  [ "${planted}" -ge "${TIER_PAGE_FLOOR}" ] || {
    printf 'FAIL: the planted-conviction probe ran on %s pages, fewer than the %s the scan claims\n' \
      "${planted}" "${TIER_PAGE_FLOOR}" >&2
    return 1; }
}

# ---------------------------------------------------------------------------
# Bytes: the family has to fit the body that carries it, and stay plain ASCII.
# ---------------------------------------------------------------------------

@test "advisors: each of the five is pure ASCII" {
  # Every consumer reads these as text a parser reads: a curly quote or an en dash
  # survives into the seeded file, reads as mojibake in the child's system prompt,
  # and breaks the byte-wise comparison a takeover edit depends on. The bracket
  # range is the printable set, so a stray tab or CR is a failure too.
  local path stray
  while IFS= read -r path; do
    stray="$(LC_ALL=C grep -n '[^ -~]' "${path}" || true)"
    [ -z "${stray}" ] || {
      printf 'FAIL: %s holds a non-ASCII or control byte:\n%s\n' "${path}" "${stray}" >&2
      return 1; }
  done < <(family_paths)
}

@test "advisor skills: each stays under the 12 KiB the coder_script body allows" {
  # Each runbook is interpolated into a script body the agent tunnel exec's, so one
  # payload past this ceiling is one argument past MAX_ARG_STRLEN: the workspace
  # fails to boot with "A startup script has failed" instead of failing a push.
  local name size
  for name in "${ADVISORS[@]}"; do
    size="$(wc -c <"${MEASURE_ROOT}/templates/common/${name}.SKILL.md" | tr -d ' ')"
    [ "${size}" -lt "${SKILL_BYTE_LIMIT}" ] || {
      printf 'FAIL: %s/%s.SKILL.md is %s bytes, at or past the %s byte per-payload ceiling\n' \
        "${MEASURE_ROOT}/templates/common" "${name}" "${size}" "${SKILL_BYTE_LIMIT}" >&2
      return 1; }
  done
}

@test "advisor skills: the four together stay under the 40 KiB the family allows" {
  # The per-payload ceiling says none of them is oversized; this says the four do
  # not collectively eat the room the rest of the body needs inside the same
  # argument. Four files at 11 KiB each pass the test above and still overflow it.
  local name total size
  total=0
  for name in "${ADVISORS[@]}"; do
    size="$(wc -c <"${MEASURE_ROOT}/templates/common/${name}.SKILL.md" | tr -d ' ')"
    total=$((total + size))
  done
  [ "${total}" -lt "${FAMILY_BYTE_LIMIT}" ] || {
    printf 'FAIL: the four advisor skills together hold %s bytes, at or past the %s byte family ceiling\n' \
      "${total}" "${FAMILY_BYTE_LIMIT}" >&2
    return 1; }
}
