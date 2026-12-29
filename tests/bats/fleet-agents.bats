#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## fleet-agents.bats - the fleet family's own wiring gate.
#
# The suite is thirteen payloads in templates/common/ and one coder_script that
# carries them: six agent definitions (*.AGENT.md) that become ~/.grok/agents/,
# three persona overlays (*.PERSONA.toml) that become ~/.grok/personas/, and four
# parent-side skills (*.SKILL.md) that become a SKILL.md in each of the two skill
# homes. All thirteen are interpolated into templates/common/stack-fleet.sh.tftpl
# by the coder_script "stack_fleet" block in both main.tf twins, listed in
# scripts/lib/template-push.sh's payload loop, and named per home in
# seed_seed_targets() in scripts/lib/config_seed.sh. The repo tier reaches the
# same bytes through symlinks under .grok/agents/, .grok/personas/ and
# .grok/skills/.
#
# Each of those seams fails silently. A frontmatter key the CLI does not document
# is read as nothing; a model: value that names a cloud id or an alias
# litellm/config.yaml never serves fails only when a parent spawns that role; a
# persona whose TOML does not parse is not an error at boot, the persona is just
# absent from the catalog; a payload dropped from the push loop breaks every
# template push with a message that names the missing file and nothing else; a
# home path dropped from seed_seed_targets leaves a workspace that missed a boot
# permanently short of that file; and a payload whose interpolation key stops
# being measured by scripts/lib/startup_size.awk rides the execve argument while
# the ceiling guard cannot see it, which surfaces as "A startup script has
# failed" instead of as a failed push.
#
# The four skills' own file format, their main.tf feed and their per-payload
# measurement are also pinned by tests/bats/ez-skill-authoring.bats, whose
# FLEET_SKILLS list covers the quartet. Nothing here re-states a claim that
# belongs to that suite: the shape of a SKILL.md is not re-checked here, and the
# two-home write is checked here because that suite's two-home loop covers only
# the ez- trio. The nine definitions and overlays are covered in full: no other
# gate opens them.
#
# Usage: bazelisk test //tests:bats_fleet_agents_test   (from any cwd)
# Safety: reads templates/common/{*.AGENT.md,*.PERSONA.toml, the four fleet
# SKILL.md,stack-fleet.sh.tftpl}, both main.tf twins,
# scripts/lib/{template-push.sh,config_seed.sh,startup_size.awk}, the LiteLLM
# config, and the repo-tier links under .grok/. The derived-width scan reads every
# template/common payload -- every *.SKILL.md, *.AGENT.md, *.PERSONA.toml,
# *.sh.tftpl, *.py and *.js plus the rulebook -- because a width re-hardcoded into any
# seeded file reaches a home tree the same way a definition does, and the Python helpers
# and the workflow bodies were the two kinds the scan never opened while the rulebook's
# own prose was policed. The constant those helpers carry is pinned against its two
# owners by a test below, which reads the template that owns it,
# templates/workspace/coder.tf, by name. The headless scans at the foot read
# templates/common/grok-build-delegation.SKILL.md by name, since it is the one seeded file
# that dispatches work through a second process rather than through spawn_subagent. The
# rulebook reference contract
# at the foot of the file scans the whole of templates/common/, since a pointer
# into the seed is only as good as the seed section it names and the shell
# guard's header carries one the same way a definition does. Its line-number table
# also opens the two documents the role files still cite by number -- the repo's
# AGENTS.md and .grok/rules/trunk-feature-flags.md -- so both have to ride this
# suite's runfiles, the first through //:entry_docs. Writes nothing.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
COMMON=""
SEED=""
PUSH=""
CONFIG_SEED=""
LITELLM=""
SIZE_AWK=""
# The two grok-config twins: the same block rendered into both a workspace's and a
# contributor's ~/.grok/config.toml, so a pin that exists in one and not the other is
# a role that routes in one tree and rides the parent's model in the other.
CONFIG_TWINS=()

# The six definitions, in the order the rulebook lists them, with the map key and
# the here-doc tag each one travels under in the fleet body.
AGENTS=(explorer architect implementer tester reviewer security-auditor)
AGENT_KEYS=(explorer_agent architect_agent implementer_agent tester_agent
  reviewer_agent security_auditor_agent)
AGENT_TAGS=(EXPLORER_AGENT_EOF ARCHITECT_AGENT_EOF IMPLEMENTER_AGENT_EOF
  TESTER_AGENT_EOF REVIEWER_AGENT_EOF SECURITY_AUDITOR_AGENT_EOF)

# The three overlays. The file stem IS the persona name: file-based personas are
# discovered by file name (16-subagents.md), so a renamed file is a renamed
# persona, not a renamed field.
PERSONAS=(thorough-researcher senior-implementer skeptical-reviewer)
PERSONA_KEYS=(thorough_researcher_persona senior_implementer_persona
  skeptical_reviewer_persona)
PERSONA_TAGS=(THOROUGH_RESEARCHER_PERSONA_EOF SENIOR_IMPLEMENTER_PERSONA_EOF
  SKEPTICAL_REVIEWER_PERSONA_EOF)

# The four parent-side skills.
SKILLS=(feature-implementation skeptical-review security-audit bug-hunt)
SKILL_KEYS=(feature_implementation_skill skeptical_review_skill
  security_audit_skill bug_hunt_skill)

# The five pattern skills. They ride the stack_patterns body and its chomp(file())
# map rather than the fleet body's key table, so they keep their own array: the
# fleet loops never see them, and the repo tier gates their links in a loop of
# their own.
PATTERN_SKILLS=(builder-verifier parallel-lanes best-of-n council-of-models
  team-of-reviewers)

# The whole local roster, which is the alias table litellm/config.yaml serves.
# There is no cloud transport in this stack, so a value outside this list is
# either a typo or a regression to a provider the routing arithmetic has no box
# for (docs/litellm-routing.md).
LOCAL_ROSTER=(agent agent-low agent-medium agent-xhigh agent-xhigh-fast
  agent-swarm agent-swarm-fast agent-swarm-high agent-swarm-low agent-explore
  agent-review coder coder-fast chat compaction-spark deep-chat)

# The four families the rendered [subagents.models] block is built from, each with
# the one --var its lane comes from and the profile keys that ride it. Every family
# pairs a built-in type with the seeded definitions that share its knob, so a writer
# and general-purpose can never end up on two lanes and one wave on two boxes:
# general-purpose with the writers (it is what an unrouted spawn lands on), explore
# with the mapper, plan with the planner, and the two skeptics together.
FAMILIES=(writers mappers planners skeptics)
FAMILY_VARS=('${grok_subagents_lane}' '${grok_explore_lane}' '${grok_plan_lane}'
  '${grok_review_lane}')
FAMILY_KEYS=("general-purpose implementer documenter tester" "explore explorer"
  "plan architect" "reviewer security-auditor")

# The definitions that carry no write tool, per the contract in the run brief. tools:
# is the enforcement of "read-only" -- the body only claims it -- so the four are read
# from the frontmatter, and the two tool names that change the tree are the claim.
# run_terminal_command stays off this list on purpose: a mapper runs git diff and a
# tester runs its done: through it, while neither can land a change.
NO_WRITE_ROLES=(explorer architect reviewer security-auditor)
WRITE_TOOLS=(write search_replace)

# The definitions that bound a wave in their own body -- the spawners -- derived from the
# payloads rather than typed here. A role may launch a child because its own frontmatter
# tools name spawn_subagent, which is the list the CLI enforces, so the set has to follow
# that key: a roster kept by hand is a memory of it, and this one had already lost the
# documenter while the test below counted it. setup() fills it from the template directory.
# These are the bodies that carry a width sentence, so they are what the derived-source
# assertion below has to bite on: a scan that only forbids a number passes while saying nothing.
SPAWNER_ROLES=()

# @function spawner_roles
# Print one role stem per line, for every templates/common/*.AGENT.md whose frontmatter
# tools name spawn_subagent. The read stops at the closing fence, so a sentence in a body
# cannot mint a spawner, and AGENT_FM_PROG pins tools to one comma list, so the comma split
# here reads the same value the CLI does.
spawner_roles() {
  local f name
  for f in "${COMMON}"/*.AGENT.md; do
    [[ -e "${f}" ]] || continue
    name="$(basename "${f}" .AGENT.md)"
    awk -v role="${name}" '
      NR == 1 && $0 !~ /^---[[:space:]]*$/ { exit }
      /^---[[:space:]]*$/ { fence++; if (fence == 2) exit; next }
      fence == 1 && $0 ~ /^tools:/ {
        gsub(/,/, " ")
        for (i = 1; i <= NF; i++) {
          gsub(/^[[:space:]]+|[[:space:]]+$/, "", $i)
          if ($i == "spawn_subagent") { print role; exit }
        }
      }
    ' "${f}"
  done
}

# The definition parser: structure only. Reads the payload on stdin, its stem in
# argv[1]. The six frontmatter keys are pinned as the exact set inside the parser:
# they are what the subagent guide documents, and a key outside them is
# configuration the CLI reads as nothing while it looks like configuration to the
# next reader of the file.
AGENT_FM_PROG='
import sys, yaml
stem = sys.argv[1]
path = "%s.AGENT.md" % stem
lines = sys.stdin.read().splitlines()
if not lines or lines[0].strip() != "---":
    sys.exit("FAIL: %s does not open its frontmatter with --- on line 1" % path)
close = 0
for i in range(1, len(lines)):
    if lines[i].strip() == "---":
        close = i
        break
if close == 0:
    sys.exit("FAIL: %s has no closing frontmatter fence" % path)
try:
    data = yaml.safe_load("\n".join(lines[1:close]))
except yaml.YAMLError as exc:
    sys.exit("FAIL: %s frontmatter is not valid YAML: %s" % (path, exc))
if not isinstance(data, dict):
    sys.exit("FAIL: %s frontmatter is not a mapping: %r" % (path, data))
allowed = set(("name", "description", "model", "tools", "permissionMode",
               "mcpInheritance"))
extra = sorted(set(data) - allowed)
if extra:
    sys.exit("FAIL: %s carries keys outside the documented six: %s"
             % (path, ", ".join(extra)))
absent = sorted(allowed - set(data))
if absent:
    sys.exit("FAIL: %s is missing documented key(s): %s" % (path, ", ".join(absent)))
if data.get("name") != stem:
    sys.exit("FAIL: %s: name must equal the file'"'"'s own stem %r, got %r"
             % (path, stem, data.get("name")))
desc = data.get("description")
if not isinstance(desc, str) or not desc.strip():
    sys.exit("FAIL: %s: description must be a non-empty string, got %r" % (path, desc))
tools = data.get("tools")
if not isinstance(tools, str) or not tools.strip():
    sys.exit("FAIL: %s: tools must be a non-empty comma list, got %r" % (path, tools))
named = [t.strip() for t in tools.split(",") if t.strip()]
if not named:
    sys.exit("FAIL: %s: tools lists no tool name" % path)
if any(not t.replace("_", "").isalnum() for t in named):
    sys.exit("FAIL: %s: tools carries a name that is not an identifier: %r" % (path, tools))
'

# The definition value parser: the two keys whose value domain the guide fixes,
# plus the one cross-rule the payloads themselves state -- a definition whose
# tools name no MCP tool has nothing to inherit, so it must say none.
AGENT_VALUES_PROG='
import sys, yaml
stem = sys.argv[1]
path = "%s.AGENT.md" % stem
lines = sys.stdin.read().splitlines()
close = 0
for i in range(1, len(lines)):
    if lines[i].strip() == "---":
        close = i
        break
if close == 0:
    sys.exit("FAIL: %s has no closing frontmatter fence" % path)
data = yaml.safe_load("\n".join(lines[1:close]))
modes = set(("default", "auto", "plan", "bypassPermissions"))
mode = data.get("permissionMode")
if mode not in modes:
    sys.exit("FAIL: %s: permissionMode %r is outside the documented set (%s)"
             % (path, mode, ", ".join(sorted(modes))))
inherit = data.get("mcpInheritance")
if isinstance(inherit, str):
    if inherit not in ("all", "none"):
        sys.exit("FAIL: %s: mcpInheritance %r must be all or none" % (path, inherit))
elif isinstance(inherit, dict):
    if len(inherit) != 1 or sorted(inherit)[0] not in ("named", "except"):
        sys.exit("FAIL: %s: mapping mcpInheritance must carry one of named/except, got %r"
                 % (path, inherit))
else:
    sys.exit("FAIL: %s: mcpInheritance must be a scalar or a mapping, got %r"
             % (path, inherit))
tools = [t.strip() for t in str(data.get("tools")).split(",") if t.strip()]
mcp = [t for t in tools if t in ("search_tool", "use_tool")]
if not mcp and inherit != "none":
    sys.exit("FAIL: %s: tools names no MCP tool, so mcpInheritance must be none, got %r"
             % (path, inherit))
if mcp and inherit == "none":
    sys.exit("FAIL: %s: tools names %s but mcpInheritance is none, so those calls can never "
             "resolve" % (path, ", ".join(mcp)))
'

# The spawn parser: which side of the leaf/spawner split a definition sits on.
# The tools list is the enforcement -- the prose in the rulebook only explains it
# -- so membership of spawn_subagent is read here rather than guessed from a
# sentence in the body.
AGENT_SPAWN_PROG='
import sys, yaml
stem = sys.argv[1]
path = "%s.AGENT.md" % stem
want = sys.argv[2] == "yes"
lines = sys.stdin.read().splitlines()
close = 0
for i in range(1, len(lines)):
    if lines[i].strip() == "---":
        close = i
        break
if close == 0:
    sys.exit("FAIL: %s has no closing frontmatter fence" % path)
data = yaml.safe_load("\n".join(lines[1:close]))
tools = [t.strip() for t in str(data.get("tools")).split(",") if t.strip()]
have = "spawn_subagent" in tools
if have and not want:
    sys.exit("FAIL: %s: tools names spawn_subagent, so this leaf role could recurse "
             "into a depth-2 wave" % path)
if want and not have:
    sys.exit("FAIL: %s: tools omits spawn_subagent, so this skeptic role cannot fan "
             "out read-only mappers" % path)
'

# The write parser: which side of the read-only split a definition sits on, read
# from the same tools list as the spawn claim above because tools: is what the CLI
# enforces. The list is passed in rather than hard-coded here so the two sides of
# the split are stated once, at the top of the file, beside the role lists.
AGENT_WRITE_PROG='
import sys, yaml
stem = sys.argv[1]
path = "%s.AGENT.md" % stem
want = sys.argv[2] == "yes"
write_tools = set(sys.argv[3].split(","))
lines = sys.stdin.read().splitlines()
close = 0
for i in range(1, len(lines)):
    if lines[i].strip() == "---":
        close = i
        break
if close == 0:
    sys.exit("FAIL: %s has no closing frontmatter fence" % path)
data = yaml.safe_load("\n".join(lines[1:close]))
tools = [t.strip() for t in str(data.get("tools")).split(",") if t.strip()]
named = sorted(t for t in tools if t in write_tools)
if named and not want:
    sys.exit("FAIL: %s: tools names %s, so this read-only role could change the tree "
             "its report only describes" % (path, ", ".join(named)))
if want and not named:
    sys.exit("FAIL: %s: tools names none of %s, so this writer role could not land the "
             "slice it exists for" % (path, ", ".join(sorted(write_tools))))
'

# The model parser: the definition's model: has to be both a local alias and a
# group the proxy actually serves. A typo here is not a boot failure -- the child
# simply never spawns, with the error surfacing in whoever tried to fan out.
AGENT_MODEL_PROG='
import sys, yaml
stem = sys.argv[1]
path = "%s.AGENT.md" % stem
roster = set(sys.argv[2].split(","))
lines = sys.stdin.read().splitlines()
close = 0
for i in range(1, len(lines)):
    if lines[i].strip() == "---":
        close = i
        break
if close == 0:
    sys.exit("FAIL: %s has no closing frontmatter fence" % path)
data = yaml.safe_load("\n".join(lines[1:close]))
model = data.get("model")
if not isinstance(model, str) or not model.strip():
    sys.exit("FAIL: %s: model must be a non-empty string, got %r" % (path, model))
if model not in roster:
    sys.exit("FAIL: %s: model %r is not one of the local aliases %s"
             % (path, model, ", ".join(sorted(roster))))
served = {e.get("model_name") for e in yaml.safe_load(open(sys.argv[3]))["model_list"]}
if model not in served:
    sys.exit("FAIL: %s: model %r is not a model_name: the proxy serves (%s)"
             % (path, model, ", ".join(sorted(str(s) for s in served))))
'

# The lane parser: both halves of the routing seam, read from one payload. model: is
# the fallback the CLI uses when no pin matches the type; the [subagents.models] key
# named by the subagent_type value is what actually routes the spawn, so a definition
# whose own key is absent rides the parent's model and a wide wave queues behind the
# box that spawned it -- quiet, and paid for in wall clock. Both twins are asked: the
# block is the same bytes in each, and a key added to one and not the other is the
# drift the twin rule exists to refuse.
AGENT_LANE_PROG='
import sys, yaml
stem = sys.argv[1]
path = "%s.AGENT.md" % stem
roster = set(sys.argv[2].split(","))
family = sys.argv[3]
litellm = sys.argv[4]
want = sys.argv[5]
twins = sys.argv[6:]
lines = sys.stdin.read().splitlines()
close = 0
for i in range(1, len(lines)):
    if lines[i].strip() == "---":
        close = i
        break
if close == 0:
    sys.exit("FAIL: %s has no closing frontmatter fence" % path)
data = yaml.safe_load("\n".join(lines[1:close]))
model = data.get("model")
if not isinstance(model, str) or not model.strip():
    sys.exit("FAIL: %s: model must be a non-empty string, got %r" % (path, model))
if model not in roster:
    sys.exit("FAIL: %s: model %r is not one of the local aliases %s"
             % (path, model, ", ".join(sorted(roster))))
served = {e.get("model_name") for e in yaml.safe_load(open(litellm))["model_list"]}
if model not in served:
    sys.exit("FAIL: %s: model %r is not a model_name the proxy serves (%s)"
             % (path, model, ", ".join(sorted(str(s) for s in served))))

def pins(text):
    # The [subagents.models] entries of a grok-config twin as key -> value. Read as
    # text, not parsed as TOML: the values are Terraform interpolations the boot
    # substitutes later, so the "${...}" form IS the shipping byte.
    rows, on = {}, False
    for line in text.splitlines():
        if line.strip() == "[subagents.models]":
            on = True
            continue
        if not on:
            continue
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        if stripped.startswith("[") or "=" not in stripped:
            break
        key, _, value = stripped.partition("=")
        rows[key.strip()] = value.strip().strip("\"")
    return rows

for twin in twins:
    got = pins(open(twin).read())
    if stem not in got:
        sys.exit("FAIL: %s: %s carries no [subagents.models] key for the %s role, so it "
                 "rides the parent'"'"'s own model instead of its %s lane"
                 % (path, twin, stem, family))
    if got[stem] != want:
        sys.exit("FAIL: %s: %s pins %s to %r, but the %s family rides %r"
                 % (path, twin, stem, got[stem], family, want))
'

# The overlay parser. A persona file that does not parse is not a boot error --
# the persona is silently absent from the catalog -- so this is the only place
# that claim is checked. A persona is an overlay: it shapes tone and output and
# never names tools, which belong to the agent definition it layers onto.
PERSONA_PROG='
import sys, tomllib
stem = sys.argv[1]
path = "%s.PERSONA.toml" % stem
try:
    data = tomllib.load(sys.stdin.buffer)
except Exception as exc:
    sys.exit("FAIL: %s does not parse as TOML: %s" % (path, exc))
if not isinstance(data, dict):
    sys.exit("FAIL: %s is not a TOML table at top level: %r" % (path, data))
allowed = set(("instructions", "instructions_file", "description", "inputs",
               "outputs", "model", "reasoning_effort", "default_isolation"))
extra = sorted(set(data) - allowed)
if extra:
    sys.exit("FAIL: %s carries fields outside the documented set: %s"
             % (path, ", ".join(extra)))
if "tools" in data:
    sys.exit("FAIL: %s names tools, which an overlay must never do -- the agent "
             "definition owns them" % path)
for field in ("description", "instructions"):
    value = data.get(field)
    if not isinstance(value, str) or not value.strip():
        sys.exit("FAIL: %s: %s must be a non-empty string, got %r" % (path, field, value))
if "model" in data and data["model"] not in set(sys.argv[2].split(",")):
    sys.exit("FAIL: %s: model %r is not a local alias" % (path, data["model"]))
if "default_isolation" in data and data["default_isolation"] not in ("none", "worktree"):
    sys.exit("FAIL: %s: default_isolation %r must be none or worktree"
             % (path, data["default_isolation"]))
for field in ("inputs", "outputs"):
    for row in data.get(field, []):
        if not isinstance(row, dict) or not row.get("name"):
            sys.exit("FAIL: %s: %s carries an entry with no name: %r" % (path, field, row))
'

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" ||
    skip "cannot locate the repo root (no docker-compose.yml marker)"
  COMMON="${REPO_ROOT}/templates/common"
  # Derived from the payloads on every run, never remembered here: the spawners are the
  # definitions whose own frontmatter tools name spawn_subagent.
  SPAWNER_ROLES=()
  local spawner
  while IFS= read -r spawner; do
    if [[ -n "${spawner}" ]]; then
      SPAWNER_ROLES+=("${spawner}")
    fi
  done < <(spawner_roles)
  SEED="${COMMON}/stack-fleet.sh.tftpl"
  PUSH="${REPO_ROOT}/scripts/lib/template-push.sh"
  CONFIG_SEED="${REPO_ROOT}/scripts/lib/config_seed.sh"
  LITELLM="${REPO_ROOT}/litellm/config.yaml"
  SIZE_AWK="${REPO_ROOT}/scripts/lib/startup_size.awk"
  CONFIG_TWINS=("${REPO_ROOT}/templates/devcontainer/grok-config.toml.tftpl"
    "${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl")
}

# definition_path <stem> -- the payload for one agent definition.
definition_path() {
  printf '%s' "${COMMON}/${1}.AGENT.md"
}

# overlay_path <stem> -- the payload for one persona overlay.
overlay_path() {
  printf '%s' "${COMMON}/${1}.PERSONA.toml"
}

# skill_path <stem> -- the payload for one fleet skill.
skill_path() {
  printf '%s' "${COMMON}/${1}.SKILL.md"
}

# roster_csv -- the local alias roster as one comma string, for the parsers.
roster_csv() {
  local out="" name
  for name in "${LOCAL_ROSTER[@]}"; do
    out="${out:+${out},}${name}"
  done
  printf '%s' "${out}"
}

# write_tools_csv -- the tool names that change the tree, as one comma string, for
# the write parser.
write_tools_csv() {
  local out="" name
  for name in "${WRITE_TOOLS[@]}"; do
    out="${out:+${out},}${name}"
  done
  printf '%s' "${out}"
}

# hdoc_open -- the two characters that open a here-document, built from halves:
# bats' preprocessor reads that digraph in a needle as the opener of a real
# here-document and swallows every line below it.
hdoc_open() {
  printf '%s%s' '<' '<'
}

# main_block <main.tf> <resource type> <resource name> -- one resource block, from
# its header to the brace that closes it at column zero.
main_block() {
  awk -v type="${2}" -v name="${3}" '
    $0 ~ "^resource \"" type "\" \"" name "\" \\{" { on = 1 }
    on { print }
    on && /^\}/ { exit }
  ' "${1}"
}

# subagents_models_block <grok-config twin> -- the [subagents.models] table's own
# key = "value" lines, comments and blanks folded away, ending at the next table. The
# two lines above the block are prose, and a rewording of them must not move an
# assertion, so the prose is dropped and the entries are what the assertions read.
subagents_models_block() {
  awk '
    /^[[:space:]]*\[subagents\.models\][[:space:]]*$/ { on = 1; next }
    on && /^[a-z][a-z0-9_-]*[[:space:]]*=/ { print }
    on && /^[[:space:]]*\[/ { exit }
  ' "${1}"
}

# push_payload_list -- the file names in the payload-presence loop of the push
# lib, one per line, with the continuations and the indent folded. A comment
# naming a payload is not a push, so the loop is extracted rather than the whole
# file grepped.
push_payload_list() {
  awk '
    /for payload in/ { on = 1; next }
    on {
      last = ($0 ~ /; do/)
      gsub(/; do[[:space:]]*$/, "")
      gsub(/[[:space:]]*\\[[:space:]]*$/, "")
      gsub(/^[[:space:]]+/, "")
      gsub(/[[:space:]]+$/, "")
      print
      if (last) { exit }
    }
  ' "${PUSH}"
}

# fleet_body_keys -- the payload keys the workspace twin passes to the fleet body, read
# out of the coder_script "stack_fleet" block itself rather than restated here. The
# boot_log_lib key is dropped: filling it is bats_render_tftpl's job, and it refuses a
# caller that names it. Derived from the block because a key renamed on one side of the
# seam has to be a red render, not a body that seeds a file with a hole where its payload
# was -- which is why the caller below still compares this against a spelled-out set.
fleet_body_keys() {
  main_block "${REPO_ROOT}/templates/workspace/main.tf" coder_script stack_fleet |
    awk '/^[[:space:]]*[a-z_][a-z0-9_]*[[:space:]]*=[[:space:]]*chomp\(file\(/ {
           if ($1 != "boot_log_lib") { print $1 }
         }' |
    sort -u
}

# count_suffix <ext> -- how many payload files of one extension the shared
# template directory holds. -e rather than a -type f test: under a Bazel runfiles
# tree every payload is a symlink into the source, and a type test reads the link
# itself rather than the file it names.
count_suffix() {
  local n=0 candidate
  for candidate in "${COMMON}"/*."${1}"; do
    [[ -e "${candidate}" ]] && n=$((n + 1))
  done
  printf '%s' "${n}"
}

# ---------------------------------------------------------------------------
# The thirteen payloads exist, and the tree holds exactly that set.
# ---------------------------------------------------------------------------

@test "fleet payloads: six definitions, three overlays and four skills ship, and the set is exact" {
  # The count is the claim, not just the set: a payload that was renamed or
  # added without being wired into the push loop, the seed list, or the fleet body
  # is invisible to every boot, and a payload that vanished leaves a home path
  # that nothing fills. The docs name six and three, so six and three is what
  # the fleet family has to hold. The directory carries one more definition than
  # the fleet owns: documenter is the advisor family's, seeded by
  # stack-advisors.sh.tftpl beside the skill that dispatches it, so the whole-tree
  # count is seven and the fleet's own list stays six.
  local i name

  for i in "${!AGENTS[@]}"; do
    name="${AGENTS[i]}"
    assert_file_exists "${name} definition" "$(definition_path "${name}")"
  done
  for i in "${!PERSONAS[@]}"; do
    name="${PERSONAS[i]}"
    assert_file_exists "${name} overlay" "$(overlay_path "${name}")"
  done
  for i in "${!SKILLS[@]}"; do
    name="${SKILLS[i]}"
    assert_file_exists "${name} skill" "$(skill_path "${name}")"
  done

  assert_eq "templates/common holds exactly seven *.AGENT.md (the fleet's six plus the advisor's documenter)" "7" "$(count_suffix AGENT.md)"
  assert_eq "templates/common holds exactly three *.PERSONA.toml" "3" "$(count_suffix PERSONA.toml)"

  [[ -f "${SEED}" ]] || {
    printf 'FAIL: %s is missing - it is the coder_script "stack_fleet" body that carries all thirteen payloads\n' \
      "${SEED}" >&2
    return 1; }
}

# ---------------------------------------------------------------------------
# The six agent definitions.
# ---------------------------------------------------------------------------

@test "definitions: line 1 opens the frontmatter, a fence closes it, and the marker sits below the close" {
  # A file whose first line is not --- has no frontmatter at all, so the type is
  # unregistered while the file reads fine. And the marker is provenance, not
  # structure: inside the frontmatter it becomes an undocumented key, and above
  # line 1 it stops being read at all. The seeder's marker probe reads the same
  # string, so a definition that lost it is a copy the boot will not refresh.
  local i f name close marker
  for i in "${!AGENTS[@]}"; do
    name="${AGENTS[i]}"
    f="$(definition_path "${name}")"

    run head -n 1 "${f}"
    assert_eq "${name}.AGENT.md opens the frontmatter on line 1" "---" "${output}"

    close="$(awk 'NR > 2 && /^---[[:space:]]*$/ { print NR; exit }' "${f}")"
    [ -n "${close}" ] || {
      printf 'FAIL: %s has no closing frontmatter fence below line 2\n' "${f}" >&2
      return 1; }

    marker="$(grep -nF 'managed-by: evo-t1-coder-stack' "${f}" | head -n 1 | cut -d: -f1)"
    [ -n "${marker}" ] || {
      printf 'FAIL: %s lost the managed-by marker - the boot stops refreshing this copy\n' \
        "${f}" >&2
      return 1; }
    [ "${marker}" -gt "${close}" ] || {
      printf 'FAIL: %s carries the managed-by marker at line %s, inside the frontmatter that closes at %s\n' \
        "${f}" "${marker}" "${close}" >&2
      return 1; }
  done
}

@test "definitions: the frontmatter carries exactly the six documented keys and name is the file stem" {
  # name is what the parent types and what the seed's file name has to match, so a
  # definition whose name drifted registers a role nobody spawns under the path
  # the boot writes. A key outside the six is read as nothing by the CLI.
  python3 -c 'import yaml' >/dev/null 2>&1 || skip "PyYAML is not installed"
  local i
  for i in "${!AGENTS[@]}"; do
    python3 -c "${AGENT_FM_PROG}" "${AGENTS[i]}" <"$(definition_path "${AGENTS[i]}")"
  done
}

@test "definitions: permissionMode and mcpInheritance stay in the documented domain and agree with tools" {
  # permissionMode has four documented values; a fifth is a string the CLI does
  # not recognise and the child runs in whatever mode it falls back to. The
  # cross-rule is the one every payload states in its own comment: an inherited
  # MCP catalog is empty when tools names no MCP tool, so naming none is the
  # honest answer -- and the reverse, tools naming search_tool with mcpInheritance
  # none, is a definition whose stated job cannot be performed.
  python3 -c 'import yaml' >/dev/null 2>&1 || skip "PyYAML is not installed"
  local i
  for i in "${!AGENTS[@]}"; do
    python3 -c "${AGENT_VALUES_PROG}" "${AGENTS[i]}" <"$(definition_path "${AGENTS[i]}")"
  done
}

@test "definitions: the four roles that may ship a child name spawn_subagent, and the three leaves do not" {
  # This split is what makes a depth-2 wave safe: a mapper or a writer that
  # cannot spawn cannot recurse, so everything below the parent stays read-only
  # and the tree budget is the only thing a spawner pays for. The tools list is
  # the enforcement, so the claim is read from the frontmatter rather than from a
  # sentence in the body, and the three leaves are checked over the seven payloads
  # the template directory holds -- the documenter is counted as a spawner beside
  # the three skeptics, because its runbook sends it over every documentation
  # surface for the text a change made wrong, and a role that cannot launch a
  # reader has no way to pay for that sweep. It reaches readers only: the body
  # pins its children to read-only mappers that ship no file, and the documents
  # stay its own writing.
  python3 -c 'import yaml' >/dev/null 2>&1 || skip "PyYAML is not installed"
  local spawners=(tester reviewer security-auditor documenter)
  local leaves=(explorer architect implementer)
  local i
  for i in "${!spawners[@]}"; do
    python3 -c "${AGENT_SPAWN_PROG}" "${spawners[i]}" yes \
      <"$(definition_path "${spawners[i]}")"
  done
  for i in "${!leaves[@]}"; do
    python3 -c "${AGENT_SPAWN_PROG}" "${leaves[i]}" no \
      <"$(definition_path "${leaves[i]}")"
  done
}

@test "definitions: every model is a local alias the proxy actually serves" {
  # Two failures in one line. An id outside the roster is a cloud model, and this
  # stack has no cloud transport (LiteLLM is the sole one). An alias that
  # litellm/config.yaml stopped serving is a typo or a deleted group, and it does
  # not fail at boot: the spawn simply fails, in the middle of someone's fan-out.
  python3 -c 'import yaml' >/dev/null 2>&1 || skip "PyYAML is not installed"
  [[ -f "${LITELLM}" ]] || {
    printf 'FAIL: %s is not in this suite runfiles - the runfiles lost //litellm:config\n' \
      "${LITELLM}" >&2
    return 1; }
  local i
  for i in "${!AGENTS[@]}"; do
    python3 -c "${AGENT_MODEL_PROG}" "${AGENTS[i]}" "$(roster_csv)" "${LITELLM}" \
      <"$(definition_path "${AGENTS[i]}")"
  done
}

@test "definitions: every role key rides its family lane in both config twins" {
  # The block is what routes a spawn: subagent_type is matched against these keys, so
  # a role whose key is absent rides the parent's own model and a wave of it queues
  # behind one box, silently -- the measured cost of that is a fan-out that took ~330 s
  # a tool call and never finished. Each family is one --var, and each family pairs the
  # built-in type with the definitions beside it, because a writer pinned away from
  # general-purpose splits one wave over two lanes. The config side of this seam -- that
  # both twins carry these entries byte for byte -- belongs to the test in
  # tests/bats/grok-subagent-slots.bats that puts every subagent type on its own lane;
  # what belongs here is that the entries are exactly the ten the contract names, so a
  # key left behind by a renamed role stops reading like coverage.
  local i key var family twin expected got
  local -a keys all_keys=()
  for i in "${!FAMILIES[@]}"; do
    family="${FAMILIES[i]}"
    var="${FAMILY_VARS[i]}"
    read -r -a keys <<<"${FAMILY_KEYS[i]}"
    for key in "${keys[@]}"; do
      all_keys+=("${key}")
      for twin in "${CONFIG_TWINS[@]}"; do
        [[ -f "${twin}" ]] || {
          printf 'FAIL: %s is not in this suite runfiles - the runfiles lost //:templates_payload\n' \
            "${twin}" >&2
          return 1; }
        subagents_models_block "${twin}" | grep -qxF -- "${key} = \"${var}\"" || {
          printf 'FAIL: %s leaves %s off %s, so a %s spawn rides some other lane\n' \
            "${twin}" "${key}" "${var}" "${family}" >&2
          return 1; }
      done
    done
  done

  expected="$(printf '%s\n' "${all_keys[@]}" | sort)"
  for twin in "${CONFIG_TWINS[@]}"; do
    got="$(subagents_models_block "${twin}" | sed -nE 's/^([^ =]+)[[:space:]]*=.*$/\1/p' |
      sort)"
    assert_eq "$(basename "${twin}") pins exactly the ten [subagents.models] keys" \
      "${expected}" "${got}"
  done
}

@test "definitions: every definition carries a served model and its own family pin" {
  # Both halves from one payload, for every definition the tree holds rather than the
  # fleet's six: model: is the alias the CLI falls back to and the [subagents.models]
  # key named by the type is what routes the child, so a definition that satisfies only
  # one of the two still fails someone's wave. The alias half repeats the loop above for
  # the six on purpose -- this test is the pair, not either half -- and it is the whole
  # claim for the seventh: tests/bats/stack-advisors.bats:412 checks the documenter's
  # model against the roster and :440 against the literal agent-swarm, and neither asks
  # litellm/config.yaml whether the proxy still serves it. A definition no family claims
  # is the other silent failure: an eighth role that ships unpinned.
  python3 -c 'import yaml' >/dev/null 2>&1 || skip "PyYAML is not installed"
  [[ -f "${LITELLM}" ]] || {
    printf 'FAIL: %s is not in this suite runfiles - the runfiles lost //litellm:config\n' \
      "${LITELLM}" >&2
    return 1; }
  local i f stem family var scanned=0
  local -a keys
  for f in "${COMMON}"/*.AGENT.md; do
    [[ -e "${f}" ]] || continue
    stem="$(basename "${f}" .AGENT.md)"
    scanned=$((scanned + 1))
    family=""
    var=""
    for i in "${!FAMILIES[@]}"; do
      read -r -a keys <<<"${FAMILY_KEYS[i]}"
      if [[ " ${keys[*]} " == *" ${stem} "* ]]; then
        family="${FAMILIES[i]}"
        var="${FAMILY_VARS[i]}"
      fi
    done
    [[ -n "${family}" ]] || {
      printf 'FAIL: %s is a definition no family claims, so nothing pins the lane it rides\n' \
        "${f}" >&2
      return 1; }
    python3 -c "${AGENT_LANE_PROG}" "${stem}" "$(roster_csv)" "${family}" "${LITELLM}" \
      "${var}" "${CONFIG_TWINS[@]}" <"${f}"
  done
  (( scanned > 0 )) || {
    printf 'FAIL: %s held no *.AGENT.md, so this scan proved nothing\n' "${COMMON}" >&2
    return 1; }
}

@test "definitions: the four no-write roles name no write tool and every other one names one" {
  # tools: is the enforcement of the read-only claim -- the body only says it -- so the
  # four are read from the frontmatter, and a mapper or skeptic that grew write could
  # land the change its report is supposed to describe. The spawners and leaves are
  # already pinned over these same seven payloads by the test above that names
  # spawn_subagent, so only the write half is added here. The other side of the split
  # is checked with the same parser: a definition outside the four that lost its write
  # tool would make the four pass vacuously.
  python3 -c 'import yaml' >/dev/null 2>&1 || skip "PyYAML is not installed"
  local i f name want
  for i in "${!NO_WRITE_ROLES[@]}"; do
    name="${NO_WRITE_ROLES[i]}"
    [[ -e "$(definition_path "${name}")" ]] || {
      printf 'FAIL: %s is one of the four read-only roles and its payload is gone\n' \
        "${name}" >&2
      return 1; }
    python3 -c "${AGENT_WRITE_PROG}" "${name}" no "$(write_tools_csv)" \
      <"$(definition_path "${name}")"
  done
  for f in "${COMMON}"/*.AGENT.md; do
    [[ -e "${f}" ]] || continue
    name="$(basename "${f}" .AGENT.md)"
    want="yes"
    for i in "${!NO_WRITE_ROLES[@]}"; do
      [[ "${NO_WRITE_ROLES[i]}" == "${name}" ]] && want="no"
    done
    [[ "${want}" == "yes" ]] || continue
    python3 -c "${AGENT_WRITE_PROG}" "${name}" yes "$(write_tools_csv)" <"${f}"
  done
}

# @function body_width_offences
# Print one "<file>:<line>: <text>" line per line of a payload's own body that states a
# derived fleet figure: the per-box PARALLEL written as a number, or a 4, 5, 8, 15, or 24
# standing as a count of streams, widths, slots, boxes, or subagents. A payload opens
# frontmatter when its very first line is a bare ---; that block is the CLI's own
# metadata, the text after its closer is the body, and a payload with no such opener --
# every persona overlay and every coder_script body -- is all body. A figure is legal when
# the same line points at the authority that computes it, which is the one exemption and
# is unchanged here. The figure has to quantify a width noun because these payloads are
# full of digits that mean something else: "## Step 4 -- the escape-hatch ladder", "a box
# too noisy to separate 5 percent from jitter", and "cost: 6 streams of 24" are a heading,
# a timing floor, and one figure priced against another, not a body asserting the fleet's
# size, and a scan that read those as widths would be answered by deleting the scan.
# Globals:
#   None
# Arguments:
#   $1 - the payload to read
# Outputs:
#   One offence line per figure that names no source, on stdout
# Returns:
#   0 always, so a scan that found nothing is never mistaken for a failure
body_width_offences() {
  awk -v file="${1}" '
    BEGIN { body = 0; fm = 0 }
    FNR == 1 { if ($0 ~ /^---[[:space:]]*$/) { fm = 1; next } body = 1 }
    fm && !body && /^---[[:space:]]*$/ { body = 1; next }
    body &&
      ((($0 ~ /(`PARALLEL`|PARALLEL)[[:space:]]*[(:=]?[[:space:]]*[0-9]+/)) ||
       (($0 ~ /(^|[^A-Za-z0-9])(4|5|8|15|24)[[:space:]]+(streams?|widths?|slots?|boxes?|subagents?)/) ||
        (($0 ~ /(streams?|widths?|parallel|concurrent|ceiling|queue|count)[[:space:]]*[=:][[:space:]]*(4|5|8|15|24)([^A-Za-z0-9]|$)/) ||
         ($0 ~ /(width|cap|ceiling)[[:space:]]+of[[:space:]]+(4|5|8|15|24)([^A-Za-z0-9]|$)/)))) {
        if ($0 !~ /spark_recipe\.sh|subagent-check|fleet-width/) {
          printf "%s:%d: %s\n", file, NR, $0
        }
      }
    END {
      if (fm && !body) {
        printf "%s:1: frontmatter opens and never closes, so no body of this payload was read\n", file
      }
    }
  ' "${1}"
}

# @function body_width_planted_finding
# Prove the scan above still bites on a payload kind it only reached by widening its glob.
# Copy <file> to scratch, require the copy reads clean, append <plant> as the copy's own
# last sentence, and require the scan prints it with its file and its line. The copy is
# scanned and never the payload, so the two runs differ by exactly the planted sentence;
# and a copy that already refused something before the plant was refused for a reason this
# function did not create, which is why that is a failure rather than a head start.
# Globals:
#   None
# Arguments:
#   $1 - the payload to copy into scratch
#   $2 - the sentence to plant as the copy's own prose
# Outputs:
#   One line per broken side, on stderr
# Returns:
#   0 when the copy is clean before the plant and refused by path and line after it, 1
#   otherwise
body_width_planted_finding() {
  local file="${1}" plant="${2}" scratch probe hits last
  [[ -f "${file}" ]] || {
    printf 'FAIL: the planted-body-width probe has no payload to copy at %s\n' "${file}" >&2
    return 1
  }
  scratch="$(mktemp -d "${BATS_TEST_TMPDIR}/body-width.XXXXXX")"
  probe="${scratch}/planted-body-width"
  cp "${file}" "${probe}"
  # A payload with no final newline would weld the plant onto its own last sentence and
  # move the finding off the line this function has to name.
  [[ -z "$(tail -c 1 "${probe}")" ]] || printf '\n' >>"${probe}"

  hits="$(body_width_offences "${probe}")"
  [[ -z "${hits}" ]] || {
    printf 'FAIL: %s was refused before anything was planted, so the finding is the payload and not the plant: %s\n' \
      "${file}" "${hits}" >&2
    return 1
  }

  # A blank line and a neutral sentence stand between the payload and the plant, so the
  # plant never inherits an exemption from the payload's own last line.
  printf '\nSo %s, the body said.\n' "${plant}" >>"${probe}"
  last="$(wc -l <"${probe}")"
  last="${last//[[:space:]]/}"
  hits="$(body_width_offences "${probe}")"
  [[ "${hits}" == "${probe}:${last}:"*"${plant}"* ]] || {
    printf 'FAIL: the plant in a copy of %s was not refused by path and line: %s\n' \
      "${file}" "${hits}" >&2
    return 1
  }
}

@test "definitions: no body states a bare stream cap; it names the derived source instead" {
  # Both fleet figures are derived: the per-box count is the PARALLEL the host recipe
  # writes, read back through recipe_parallel in scripts/lib/spark_recipe.sh, and the
  # fleet total is that times the box count, echoed as the `# fleet-width:` line in the
  # rendered profile and weighed by bazelisk run //scripts:subagent-check. A body that
  # types 5, 15, or a width of 4 keeps a second copy of a number the fleet changes under
  # it -- which is how a rulebook ends up asserting a cap its own recipe denies -- so the
  # figure is refused unless the same line points at the authority instead. A figure that
  # survives in a body is the finding this test exists to print with its path:line.
  #
  # The set is the whole seeded family, not the definitions alone: the skill seeds, the
  # persona overlays, and the coder_script bodies reach a home tree through the same
  # stack_fleet and stack_* seeds the definitions do, so a width re-hardcoded into one of
  # them is a claim every workspace on this stack boots with. The rulebook is the file that
  # most often carried one, and it is one file rather than a kind, so it is named.
  local f hits
  local n_agent=0 n_skill=0 n_persona=0 n_body=0 n_seed=0 n_py=0 n_js=0
  for f in "${COMMON}"/*.AGENT.md "${COMMON}"/*.SKILL.md "${COMMON}"/*.PERSONA.toml \
    "${COMMON}"/*.sh.tftpl "${COMMON}/GROK_BUILD_AGENTS.md" "${COMMON}"/*.py "${COMMON}"/*.js; do
    [[ -e "${f}" ]] || continue
    case "${f}" in
      "${COMMON}/GROK_BUILD_AGENTS.md") n_seed=$((n_seed + 1)) ;;
      "${COMMON}"/*.AGENT.md) n_agent=$((n_agent + 1)) ;;
      "${COMMON}"/*.SKILL.md) n_skill=$((n_skill + 1)) ;;
      "${COMMON}"/*.PERSONA.toml) n_persona=$((n_persona + 1)) ;;
      "${COMMON}"/*.sh.tftpl) n_body=$((n_body + 1)) ;;
      "${COMMON}"/*.py) n_py=$((n_py + 1)) ;;
      "${COMMON}"/*.js) n_js=$((n_js + 1)) ;;
    esac
    hits="$(body_width_offences "${f}")"
    if [[ -n "${hits}" ]]; then
      printf 'FAIL: a seeded payload restates a derived stream figure instead of naming its source:\n%s\n' \
        "${hits}" >&2
      return 1
    fi
  done
  # Each kind answers for itself. *.AGENT.md was the only glob this scan ever walked, so a
  # tree that shipped the definitions and lost every seed would have left the widened set
  # reading exactly as green as the narrow one did, and one total count would let four
  # empty kinds ride on the fifth. The two code kinds count too: a scan that silently read
  # no .py and no .js is the blind spot that let a helper restate the fleet's width.
  (( n_seed == 1 && n_agent > 0 && n_skill > 0 && n_persona > 0 && n_body > 0 && n_py > 0 && n_js > 0 )) || {
    printf 'FAIL: %s held rulebook=%s AGENT.md=%s SKILL.md=%s PERSONA.toml=%s sh.tftpl=%s py=%s js=%s, so this scan would be vacuous\n' \
      "${COMMON}" "${n_seed}" "${n_agent}" "${n_skill}" "${n_persona}" "${n_body}" \
      "${n_py}" "${n_js}" >&2
    return 1
  }
}

@test "definitions: a planted stream cap is refused in every payload kind the scan reached" {
  # The widening above is a claim about files, and a claim about files is worth what its
  # fixture makes it. One payload of each newly reached kind is copied, planted with the
  # remembered figure in its own voice, and put back through body_width_offences; the same
  # copy without the plant has to read clean, or the finding belongs to the payload and
  # the scan has proved nothing about the figure it is supposed to refuse.
  local payload
  for payload in "${COMMON}/GROK_BUILD_AGENTS.md" \
    "${COMMON}/skeptical-review.SKILL.md" \
    "${COMMON}/tester.AGENT.md" \
    "${COMMON}/thorough-researcher.PERSONA.toml" \
    "${COMMON}/stack-fleet.sh.tftpl" \
    "${COMMON}/ez-micro-plan.plan_check.py" \
    "${COMMON}/fleet-verify.workflow.js"; do
    body_width_planted_finding "${payload}" \
      'the fleet runs 24 streams across the three boxes with PARALLEL(8)' || return 1
  done
}

@test "helpers: the width fallback the Python helpers carry agrees with both its owners" {
  # The other half of the widened scan, and the half it cannot do: a figure sitting in
  # `SLOTS_DEFAULT = 15` quantifies nothing, so no noun-bearing pattern convicts on it, and
  # a constant that only a comment vouches for keeps agreeing with the number it was
  # copied from. It is legal the way scripts/seed-dev-env.sh's DEFAULT_TEMPLATE_WIDTH pair
  # is legal -- it answers only a run that reaches no owner, it prints that owner's path
  # beside the figure, and a test holds it there. Both owners are read here rather than
  # remembered: the create-form default of grok_subagent_max_concurrent in
  # templates/workspace/coder.tf, and the fallback ez-micro-plan.plan_check.py ships for
  # the same missing-profile case.
  local signals checker coder_tf want f from_signals from_checker
  signals="${COMMON}/reflect-and-evolve.session_signals.py"
  checker="${COMMON}/ez-micro-plan.plan_check.py"
  coder_tf="${REPO_ROOT}/templates/workspace/coder.tf"
  for f in "${signals}" "${checker}" "${coder_tf}"; do
    [[ -e "${f}" ]] || {
      printf 'FAIL: the width-fallback pin has no file to read at %s\n' "${f}" >&2
      return 1; }
  done
  # The default inside the variable block that declares it, so a `default =` belonging to
  # another variable cannot answer for this one.
  want="$(sed -n -E '/^variable "grok_subagent_max_concurrent"[[:space:]]*\{/,/^\}/p' "${coder_tf}" | sed -n -E 's/^[[:space:]]*default[[:space:]]*=[[:space:]]*([0-9]+).*$/\1/p' | head -n 1)"
  [[ -n "${want}" ]] || {
    printf 'FAIL: %s states no default for grok_subagent_max_concurrent, so this pin proved nothing\n' \
      "${coder_tf}" >&2
    return 1; }
  from_signals="$(sed -n -E 's/^SLOTS_DEFAULT[[:space:]]*=[[:space:]]*([0-9]+).*$/\1/p' \
    "${signals}" | head -n 1)"
  from_checker="$(sed -n -E 's/^SLOTS_DEFAULT[[:space:]]*=[[:space:]]*([0-9]+).*$/\1/p' \
    "${checker}" | head -n 1)"
  [[ -n "${from_signals}" && -n "${from_checker}" ]] || {
    printf 'FAIL: no SLOTS_DEFAULT read from %s (%s) or %s (%s)\n' \
      "${signals}" "${from_signals}" "${checker}" "${from_checker}" >&2
    return 1; }
  [[ "${from_signals}" == "${want}" ]] || {
    printf 'FAIL: %s falls back to %s, but %s renders %s into [subagents] max_concurrent\n' \
      "${signals}" "${from_signals}" "${coder_tf}" "${want}" >&2
    return 1; }
  [[ "${from_signals}" == "${from_checker}" ]] || {
    printf 'FAIL: the two shipped width fallbacks disagree: %s says %s, %s says %s\n' \
      "${signals}" "${from_signals}" "${checker}" "${from_checker}" >&2
    return 1; }
  # And the habit that makes a fallback traceable rather than a second opinion.
  grep -qF -- 'templates/workspace/coder.tf' "${signals}" || {
    printf 'FAIL: %s falls back to a width without naming its owner beside the figure\n' \
      "${signals}" >&2
    return 1; }
}

@test "definitions: each spawner body points at the authority for the width it bounds" {
  # The other half of the claim above, and the half that keeps it honest. A scan that
  # only forbids a number passes while the body says nothing about the fleet at all, so
  # the bodies that bound a wave -- the derived spawners, the only ones with a width
  # sentence -- have to name where the figure comes from: recipe_parallel in
  # scripts/lib/spark_recipe.sh, the `# fleet-width:` echo in the rendered profile, or
  # bazelisk run //scripts:subagent-check. The roles with no width sentence are not
  # asked, and a spawner that dropped its sentence is the failure this catches.
  local i name f body n
  for i in "${!SPAWNER_ROLES[@]}"; do
    name="${SPAWNER_ROLES[i]}"
    f="$(definition_path "${name}")"
    [[ -e "${f}" ]] || {
      printf 'FAIL: %s is a spawner and its payload is gone\n' "${name}" >&2
      return 1; }
    body="$(awk 'NR > 1 && /^---[[:space:]]*$/ && !b { b = 1; next } b' "${f}")"
    n="$(printf '%s' "${body}" | grep -Eic -- 'spark_recipe\.sh|subagent-check|fleet-width' || true)"
    [ "${n}" -ge 1 ] || {
      printf 'FAIL: %s bounds a wave and names none of scripts/lib/spark_recipe.sh, the # fleet-width: line, or bazelisk run //scripts:subagent-check\n' \
        "${f}" >&2
      return 1; }
    n="$(printf '%s' "${body}" | grep -Eic -- 'stream|width|fleet' || true)"
    [ "${n}" -ge 1 ] || {
      printf 'FAIL: %s names a width source but never speaks of the fleet width, so the pair above proves nothing\n' \
        "${f}" >&2
      return 1; }
  done
}

# @function wave_pair_offences
# Print one line per ceiling a seeded page bounds a wave against and never names, and
# nothing when the page either stays out of the business of bounding a wave or prices one
# on both ceilings. $1 is the page to read; $2 is "yes" for a page that owes the pair
# whatever it talks about, which is every role definition and the rulebook. The greps are
# deliberately factored out of the test below so the plant test can drive the same
# classification the gate runs, rather than a paraphrase of it that can drift.
wave_pair_offences() {
  local f="$1" require_pair="${2:-no}" body seat fleet para wave
  if [[ ! -e "${f}" ]]; then
    printf '%s: the named page is missing, so the scan saw nothing\n' "${f}"
    return 0
  fi
  # Two shapes reach here and each needs its own guard, because both fail the same way:
  # a strip that scores 0 on every side passes every arm without reading a line. A page
  # that opens a frontmatter block owes a body after it; a page with none (the rulebook)
  # is scanned whole. The block opener is matched with its trailing space tolerated,
  # because `--- ` on line one is the same block and the stricter match skipped it.
  if [[ "$(head -n 1 "${f}")" =~ ^---[[:space:]]*$ ]]; then
    body="$(awk 'NR > 1 && /^---[[:space:]]*$/ && !b { b = 1; next } b' "${f}")"
    if [[ -z "${body//[[:space:]]/}" ]]; then
      printf '%s: opens a frontmatter block and carries no body after it\n' "${f}"
      return 0
    fi
  else
    body="$(cat "${f}")"
    if [[ -z "${body//[[:space:]]/}" ]]; then
      printf '%s: holds nothing to scan\n' "${f}"
      return 0
    fi
  fi
  seat="$(printf '%s' "${body}" | grep -Eic -- 'slot[ _]ceiling|max_concurrent|sampling_limit' || true)"
  # `the width` and a bare `fleet:` are out on purpose: they match prose that names no
  # figure, and a page could satisfy the gate with "the width of the diff".
  fleet="$(printf '%s' "${body}" | grep -Eic -- "fleet-width|fleet's width|fleet stream|streams of|stream total|recipe_parallel|spark_recipe|-> the width" || true)"
  # The recipe's per-box key is its own spelling, so it is asked for case sensitively:
  # folded, the token reads the prose word "parallel" and charges a page with pricing a
  # wave on streams when it only said two reviewers ran side by side.
  para="$(printf '%s' "${body}" | grep -Ec -- 'PARALLEL' || true)"
  fleet=$((fleet + para))
  wave="$(printf '%s' "${body}" | grep -Eic -- 'wave|fan[- _]out|dispatch|spawn_subagent' || true)"
  if [[ "${seat}" -ge 1 && "${fleet}" -lt 1 ]]; then
    printf '%s: quotes the seat ceiling %s times and never names the fleet stream count\n' \
      "${f}" "${seat}"
  fi
  if [[ "${fleet}" -ge 1 && "${seat}" -lt 1 ]]; then
    printf '%s: names the fleet stream count %s times and never the seat ceiling\n' \
      "${f}" "${fleet}"
  fi
  # The third arm is what closes the hole the first two leave: a page can drop its whole
  # width pair and score 0/0, which the pair above reads as compliant. Measured, deleting
  # implementer.AGENT.md's width bullet outright left that page at 0/0/0 and the two arms
  # above called it compliant, because the bullet carried the page's only wave words too.
  # So a role definition or the rulebook owes the pair unconditionally, and a skill page
  # owes it as soon as it talks about waves at all.
  if [[ "${require_pair}" == "yes" && ( "${seat}" -lt 1 || "${fleet}" -lt 1 ) ]] ||
    [[ "${require_pair}" != "yes" && "${wave}" -ge 1 &&
      ( "${seat}" -lt 1 || "${fleet}" -lt 1 ) ]]; then
    local missing="one" subject="a page that bounds a wave ${wave} times"
    if [[ "${seat}" -lt 1 && "${fleet}" -lt 1 ]]; then
      missing="neither"
    fi
    if [[ "${require_pair}" == "yes" ]]; then
      subject="a seeded role or the rulebook"
    fi
    printf '%s: %s names %s of the two ceilings\n' \
      "${f}" "${subject}" "${missing}"
  fi
}

# The floors for the scan below, in the shape every other vacuity floor in this file takes:
# a count of what the walk opened, compared against what the tree really holds. Measured
# today: the role arm opens eight pages (the seven *.AGENT.md the fleet and the advisor seed
# plus the rulebook) and the skill arm opens twenty-one *.SKILL.md and two *.checklist.md,
# the checklists joined because the reflection checklist bounded a wave on the seat ceiling
# alone and no glob reached it. Each floor sits one page below that, because this is a floor
# against a vacuous walk, not a census to keep current --
# an unrelated page landing beside either family must not redden the gate, while a glob that
# matches nothing (a rename, a moved templates/common, a runfiles walk that returns zero)
# must not be able to pass it by opening no page at all.
PAIR_SCAN_ROLE_FLOOR=7
PAIR_SCAN_SKILL_FLOOR=20

@test "definitions: every seeded page that bounds a wave names both ceilings" {
  # The spawner gate above asks the pair of the roles that launch children of their own
  # and leaves the rest, which is the blind spot: a leaf body that tells its child to
  # quote `slot ceiling = <n>` still sends that figure into the parent's report, and a
  # parent reading one ceiling splits the next wave too narrow. Measured before this test
  # existed, implementer.AGENT.md was the only body with a seat figure and no fleet
  # figure, at seat=3/fleet=0 against seat>=2/fleet>=2 for every other quoting body. All
  # three arms are asked of every page in both seeded families plus the rulebook, scanned
  # off the directory rather than a hand-typed roster, because a hand-typed roster has
  # already lost the documenter once. Offences accumulate so one run names every page that
  # slipped, not just the first.
  local f line
  local -a offences=()
  local n_role=0 n_skill=0
  for f in "${COMMON}"/*.AGENT.md "${COMMON}"/GROK_BUILD_AGENTS.md; do
    [[ -e "${f}" ]] || continue
    n_role=$((n_role + 1))
    while IFS= read -r line; do
      [[ -n "${line}" ]] && offences+=("${line}")
    done < <(wave_pair_offences "${f}" yes)
  done
  for f in "${COMMON}"/*.SKILL.md "${COMMON}"/*.checklist.md; do
    [[ -e "${f}" ]] || continue
    n_skill=$((n_skill + 1))
    while IFS= read -r line; do
      [[ -n "${line}" ]] && offences+=("${line}")
    done < <(wave_pair_offences "${f}" no)
  done
  # Counted per arm, not in one total, for the reason the widened scans in this file give
  # for counting each kind on its own: one number here would let an arm that matched
  # nothing hide behind the pages the other arm opened.
  (( n_role >= PAIR_SCAN_ROLE_FLOOR && n_skill >= PAIR_SCAN_SKILL_FLOOR )) || {
    printf 'FAIL: %s held role pages=%s skill pages=%s against the floors %s and %s, so this scan would be vacuous\n' \
      "${COMMON}" "${n_role}" "${n_skill}" "${PAIR_SCAN_ROLE_FLOOR}" "${PAIR_SCAN_SKILL_FLOOR}" >&2
    return 1; }
  if [[ "${#offences[@]}" -gt 0 ]]; then
    for line in "${offences[@]}"; do
      printf 'FAIL: %s\n' "${line}" >&2
    done
    return 1
  fi
}

@test "definitions: the pair gate convicts a page that lost its width pair entirely" {
  # This file's own convention: a gate ships with the plant that proves it bites, because
  # a gate that only ever sees a compliant tree has never been shown to be able to fail.
  # The plant is the failure the two original arms cannot see -- every figure line gone,
  # the page still talking about waves -- which is exactly how a width bullet is lost in
  # practice: someone rewrites the paragraph and the pair goes with it.
  local src f offences kept
  src="${COMMON}/implementer.AGENT.md"
  assert_file_exists "the implementer definition is seeded" "${src}"
  f="${BATS_TEST_TMPDIR}/implementer.AGENT.md"
  grep -vE 'max_concurrent|sampling_limit|slot ceiling|PARALLEL|recipe_parallel|spark_recipe|streams of|stream total|fleet stream|fleet-width|-> the width' \
    "${src}" >"${f}"
  # The plant is run twice over: as the role it is, where the unconditional arm must catch
  # it even with every wave word gone, and as a skill page, where only the wave words can
  # convict -- so the plant that still talks about waves proves the second of those.
  offences="$(wave_pair_offences "${f}" yes)"
  [ -n "${offences}" ] || {
    printf 'FAIL: a page stripped of every width figure still passed the pair gate\n' >&2
    return 1
  }
  printf '%s\n' "${offences}" | grep -q -- 'neither of the two ceilings' || {
    printf 'FAIL: a role stripped of every width figure was not convicted by the unconditional arm:\n%s\n' \
      "${offences}" >&2
    return 1
  }
  kept="$(grep -Eic -- 'wave|fan[- _]out|dispatch|spawn_subagent' <"${f}" || true)"
  # The witness for the arm below. It is the only thing that exercises the wave-word arm of
  # the pair gate, and it runs behind a guard, so an edit that made `kept` zero -- a narrower
  # plant filter, a reworded role body -- would have deleted that half of this test while the
  # run stayed green. The arm records its own entry and the record is what is asserted, so a
  # guard narrowed any other way answers here too. The plant is a body that bounds a wave
  # with its figures stripped, so a copy holding no wave word is the plant having been cut
  # too deep, never the arm having passed.
  local ran_wave_arm=0
  if [[ "${kept}" -ge 1 ]]; then
    ran_wave_arm=1
    offences="$(wave_pair_offences "${f}" no)"
    printf '%s\n' "${offences}" | grep -q -- 'neither of the two ceilings' || {
      printf 'FAIL: a wave-talking page stripped of every width figure passed the wave arm:\n%s\n' \
        "${offences}" >&2
      return 1
    }
  fi
  [ "${ran_wave_arm}" -eq 1 ] || {
    printf 'FAIL: the plant kept no wave word (kept=%s), so the skill-page arm never ran and the wave arm of the pair gate went untested\n' \
      "${kept}" >&2
    return 1
  }
}

# tail_pipeline_offences <file> - print one line per `2>&1 |` recipe the file teaches.
# A pipeline reports the status of its LAST command, so a failing run piped to tail exits
# 0 and reads as a pass. The pattern wants a `|` that is not the second half of `||`, so
# a `2>&1 ||` guard is no recipe. Measured three times on this stack: an invented tally
# matcher read nine clean rows over a red suite, a backgrounded gate's tail masked its
# exit code,
# and a CI poller read a filter that matched nothing as success. The seeded pages taught
# the same shape as a recipe until this scan landed, on five pages and six lines.
TAIL_SCAN_PAGE_FLOOR=28

tail_pipeline_offences() {
  local file="${1}"
  [[ -e "${file}" ]] || return 0
  grep -nE '2>&1[[:space:]]*\|[^|]' "${file}" || true
}

@test "seeded pages: no runbook recipe pipes the run into tail as its verdict" {
  # The class, not the roster: the recorded defects were six lines on five pages - four
  # piped to tail, one to a grep pipeline, one to head. Any `2>&1 |` recipe in
  # seeded prose is a run whose own verdict is swallowed by its output pipe. The scan
  # walks the directory rather than a hand-typed roster, because a hand-typed roster has
  # already lost pages in this file's history, and offences accumulate so one run names
  # every page that slipped, not just the first.
  local f line
  local -a offences=()
  local n_pages=0
  for f in "${COMMON}"/*.SKILL.md "${COMMON}"/*.AGENT.md "${COMMON}"/*.checklist.md \
    "${COMMON}/GROK_BUILD_AGENTS.md"; do
    [[ -e "${f}" ]] || continue
    n_pages=$((n_pages + 1))
    while IFS= read -r line; do
      [[ -n "${line}" ]] && offences+=("${f}:${line}")
    done < <(tail_pipeline_offences "${f}")
  done
  (( n_pages >= TAIL_SCAN_PAGE_FLOOR )) || {
    printf 'FAIL: the tail-pipeline scan held %s pages against the floor %s, so it would be vacuous\n' \
      "${n_pages}" "${TAIL_SCAN_PAGE_FLOOR}" >&2
    return 1
  }
  if [[ "${#offences[@]}" -gt 0 ]]; then
    for line in "${offences[@]}"; do
      printf 'FAIL: %s\n' "${line}" >&2
    done
    return 1
  fi
}

@test "seeded pages: the tail-pipeline scan convicts a page that re-plants the recipe" {
  # The non-vacuity half in this file's own shape: the scan above passes on the current
  # tree because the six recipes were rewritten, and a scan that has never convicted the
  # defect it exists for will not convict the next one either. The plant is the recorded
  # recipe itself, re-appended to a copy of a seeded page, beside a `2>&1 ||` guard that is
  # the one shape the scan must not convict: the scan has to name the recipe alone.
  local src f offences n_offences
  src="${COMMON}/reviewer.AGENT.md"
  assert_file_exists "a seeded role page exists to plant on" "${src}"
  f="${BATS_TEST_TMPDIR}/planted.AGENT.md"
  cat "${src}" >"${f}"
  printf '    <the reported command> 2>&1 | tail -20\n' >>"${f}"
  printf '    guard: probe >/dev/null 2>&1 || exit 1\n' >>"${f}"
  offences="$(tail_pipeline_offences "${f}")"
  [ -n "${offences}" ] || {
    printf 'FAIL: a page re-planted with the piped-tail recipe passed the scan\n' >&2
    return 1
  }
  printf '%s\n' "${offences}" | grep -qF '2>&1 | tail' || {
    printf 'FAIL: the planted line was not convicted with its own text:\n%s\n' "${offences}" >&2
    return 1
  }
  n_offences="$(printf '%s\n' "${offences}" | wc -l)"
  [ "${n_offences}" -eq 1 ] || {
    printf 'FAIL: the scan named %s lines where only the planted recipe should stand (the guard is convicted or a stray line matched):\n%s\n' \
      "${n_offences}" "${offences}" >&2
    return 1
  }
}

@test "definitions: the pair scan's page floors are floors and not zeroes" {
  # The floors above are themselves two numbers someone can defuse, and zeroing either one
  # returns the scan to the exact vacuous pass it was written to refuse -- which is the same
  # failure the counted scans in this file guard by printing what they counted. So the floors
  # answer for themselves here: each has to guard at least one page, and each has to sit at
  # or below what the directory actually holds under the scan's own filters, because a floor
  # above the real count is a gate that reddens on an unrelated page and a floor at zero is a
  # gate that measures nothing. The walk is the scan's own, globs and -e filter included, so
  # this test cannot pass by agreeing with a count no longer taken the same way.
  local f n_role=0 n_skill=0
  for f in "${COMMON}"/*.AGENT.md "${COMMON}"/GROK_BUILD_AGENTS.md; do
    [[ -e "${f}" ]] && n_role=$((n_role + 1))
  done
  for f in "${COMMON}"/*.SKILL.md "${COMMON}"/*.checklist.md; do
    [[ -e "${f}" ]] && n_skill=$((n_skill + 1))
  done
  [ "${PAIR_SCAN_ROLE_FLOOR}" -ge 1 ] || {
    printf 'FAIL: PAIR_SCAN_ROLE_FLOOR=%s guards no page at all, so the role arm can walk nothing and still pass\n' \
      "${PAIR_SCAN_ROLE_FLOOR}" >&2
    return 1; }
  [ "${PAIR_SCAN_SKILL_FLOOR}" -ge 1 ] || {
    printf 'FAIL: PAIR_SCAN_SKILL_FLOOR=%s guards no page at all, so the skill arm can walk nothing and still pass\n' \
      "${PAIR_SCAN_SKILL_FLOOR}" >&2
    return 1; }
  [ "${PAIR_SCAN_ROLE_FLOOR}" -le "${n_role}" ] || {
    printf 'FAIL: PAIR_SCAN_ROLE_FLOOR=%s names more role pages than %s holds, which is %s\n' \
      "${PAIR_SCAN_ROLE_FLOOR}" "${COMMON}" "${n_role}" >&2
    return 1; }
  [ "${PAIR_SCAN_SKILL_FLOOR}" -le "${n_skill}" ] || {
    printf 'FAIL: PAIR_SCAN_SKILL_FLOOR=%s names more skill pages than %s holds, which is %s\n' \
      "${PAIR_SCAN_SKILL_FLOOR}" "${COMMON}" "${n_skill}" >&2
    return 1; }
}

# @function refill_duty_offences
# Print one line per refill-duty figure a payload's own body leaves out, and nothing when it
# states them all. The rulebook puts one duty on every role that may launch a child: when a
# child lands, the freed slot is refilled in that same turn from a fresh
# `plan_check.py --ready` run. Each figure is asked for by what it says rather than by one
# phrasing, so a body that rewords the sentence still answers -- the duty exists at all
# (`refill`), what it restores (`slot`), the event that frees it (a child landing), the run
# the next wave is read from (`plan_check.py`, `--ready`), and the figure that run recomputes
# (`cost:`, the ready set, or the streams total). A body that only says to dispatch the next
# task carries none of them, and a spawner that never states it leaves the freed slot to habit.
refill_duty_offences() {
  local f="${1}" body
  if [[ ! -e "${f}" ]]; then
    printf '%s: the payload is gone, so no spawner duty can be read from it\n' "${f}"
    return 0
  fi
  body="$(awk 'NR > 1 && /^---[[:space:]]*$/ && !b { b = 1; next } b' "${f}")"
  printf '%s' "${body}" | grep -qEi -- 'refill' ||
    printf '%s: states no refill duty for the wave it launches\n' "${f}"
  printf '%s' "${body}" | grep -qEi -- 'slot' ||
    printf '%s: names no slot as what the refill restores\n' "${f}"
  printf '%s' "${body}" | grep -qEi -- 'land(s|ing|ed)?([^a-zA-Z]|$)' ||
    printf '%s: never says what frees the slot, since no landing of a child appears in the body\n' \
      "${f}"
  printf '%s' "${body}" | grep -qE -- 'plan_check\.py' ||
    printf '%s: does not name the plan_check.py run the refill reads\n' "${f}"
  printf '%s' "${body}" | grep -qE -e '--ready' ||
    printf '%s: names plan_check.py but never the --ready run that recomputes the set\n' "${f}"
  printf '%s' "${body}" | grep -qEi -- 'ready set|cost:|streams of' ||
    printf '%s: gives no figure the re-run recomputes, so the re-run proves nothing\n' "${f}"
}

# @function refill_duty_stripped_finding
# Prove refill_duty_offences bites: copy <file>, show the copy reads clean before anything is
# touched, then delete the whole body bullet that carries the duty and show the copy is
# refused. A checker that convicts nothing makes every spawner's duty sentence a claim nobody
# tested, which is the same hole the remembered roster was.
refill_duty_stripped_finding() {
  local file="${1}" scratch probe hits range start end
  if [[ ! -e "${file}" ]]; then
    printf 'FAIL: no payload to plant at %s\n' "${file}" >&2
    return 1
  fi
  scratch="$(mktemp -d "${BATS_TEST_TMPDIR}/refill-duty.XXXXXX")"
  probe="${scratch}/stripped-refill-duty"
  cp "${file}" "${probe}"
  hits="$(refill_duty_offences "${probe}")"
  if [[ -n "${hits}" ]]; then
    printf 'FAIL: %s was refused before anything was stripped, so the finding is the payload and not the strip: %s\n' \
      "${file}" "${hits}" >&2
    return 1
  fi
  # The bullet, not just the line: a duty split across a wrapped sentence leaves its tail
  # behind, and a tail that still answers four of the six figures hides whether the first
  # figure was ever load-bearing.
  range="$(awk '
    NR > 1 && /^---[[:space:]]*$/ && !b { b = 1; next }
    !b { next }
    /^- / { bullets[++n] = NR }
    tolower($0) ~ /refill/ && ref == 0 { ref = NR }
    END {
      if (ref == 0) exit 3
      start = 1
      for (i = 1; i <= n; i++) if (bullets[i] <= ref) start = bullets[i]
      end = 0
      for (i = 1; i <= n; i++) if (bullets[i] > ref) { end = bullets[i] - 1; break }
      if (end == 0) end = NR
      print start, end
    }' "${probe}")" || {
    printf 'FAIL: %s carries no body bullet naming a refill, so the strip had nothing to remove\n' \
      "${file}" >&2
    return 1
  }
  read -r start end <<<"${range}"
  sed -i "${start},${end}d" "${probe}"
  hits="$(refill_duty_offences "${probe}")"
  if [[ -z "${hits}" ]]; then
    printf 'FAIL: a copy of %s stripped of its refill bullet read clean, so the check convicts nothing\n' \
      "${file}" >&2
    return 1
  fi
  if [[ "${hits}" != *"refill"* ]]; then
    printf 'FAIL: the stripped copy of %s was refused for the wrong reason: %s\n' "${file}" "${hits}" >&2
    return 1
  fi
}

@test "definitions: the spawner set is derived from each role's own tools block" {
  # This set used to be typed into this file, and it had already drifted: it named three of
  # the four roles whose frontmatter names spawn_subagent, because the documenter joined the
  # family and the roster here did not. The set now comes from the payloads, so the question
  # left open is whether the read works -- an empty or half set would leave every spawner
  # assertion in this file quietly true. The want side is read with a different instrument,
  # grep over the comma-split tools line, so a scan that matched nothing cannot pass by
  # agreeing with itself.
  local f name want seen i fm
  if [ "${#SPAWNER_ROLES[@]}" -eq 0 ]; then
    printf 'FAIL: no definition in %s was derived as a spawner, so every spawner assertion here is vacuous\n' \
      "${COMMON}" >&2
    return 1
  fi
  for f in "${COMMON}"/*.AGENT.md; do
    [[ -e "${f}" ]] || continue
    name="$(basename "${f}" .AGENT.md)"
    fm="$(sed -n '2,/^---[[:space:]]*$/p' "${f}" | tr ',' '\n' |
      sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
    want="no"
    if printf '%s\n' "${fm}" | grep -qx -- 'spawn_subagent'; then
      want="yes"
    fi
    seen="no"
    for i in "${!SPAWNER_ROLES[@]}"; do
      if [[ "${SPAWNER_ROLES[i]}" == "${name}" ]]; then
        seen="yes"
      fi
    done
    if [[ "${seen}" != "${want}" ]]; then
      printf 'FAIL: %s names spawn_subagent=%s and sits in SPAWNER_ROLES=%s; the set has to come from the tools block, not from a roster kept here\n' \
        "${f}" "${want}" "${seen}" >&2
      return 1
    fi
  done
}

@test "definitions: every role the tools block says may spawn states the refill duty" {
  # The rulebook states the refill duty once, in the parent's own Act Mode section, and the
  # dispatcher and delegation skills carry it; a role definition that prices a wave and stays
  # silent about the freed slot leaves the child to fill it from the wave it read before wave
  # 1, which is the under-fill the checker refuses in a plan. Membership is the derived set,
  # so a role that gains spawn_subagent answers for this sentence without anyone remembering
  # to add it to a list.
  local name f hits
  for name in "${SPAWNER_ROLES[@]}"; do
    f="$(definition_path "${name}")"
    if [[ ! -e "${f}" ]]; then
      printf 'FAIL: %s is a derived spawner and its payload is gone\n' "${name}" >&2
      return 1
    fi
    hits="$(refill_duty_offences "${f}")"
    if [[ -n "${hits}" ]]; then
      printf 'FAIL: %s may launch a child and never states the refill duty the rulebook puts on it:\n%s\n' \
        "${f}" "${hits}" >&2
      return 1
    fi
  done
}

@test "definitions: a spawner body stripped of its refill bullet is refused" {
  # The non-vacuity half: one definition that already states the duty is copied, the bullet is
  # removed from the copy, and the copy has to answer for it. Both the pre-existing pattern and
  # the definition that only just gained the sentence are planted, so neither the old prose nor
  # the new one is trusted on its own word.
  refill_duty_stripped_finding "$(definition_path reviewer)" || return 1
  refill_duty_stripped_finding "$(definition_path documenter)" || return 1
}

# @function standing_reserve_offences
# Print one line per figure the standing-reserve rule leaves out of a payload's own body,
# and nothing when it states them all. The rulebook puts a second duty beside the refill:
# the seat that stays free while a `needs:` dependency is still in flight is filled from a
# standing reserve of read-only audit tasks written into the plan before wave 1 -- a census
# of the surfaces the change ships, a check that every quoted figure still matches what the
# program prints, and a re-measure of a number some earlier task quoted without measuring.
# Each figure is asked for by what it says rather than by one phrasing, so a surface that
# rewords the sentence still answers. A body that only says to fill the slots carries none
# of them, which is the state the run this rule answers to shipped in: seats idle while a
# waiter held the next wave, and no standing work to put in the seat.
# Globals:
#   None
# Arguments:
#   $1 - the payload to read
# Outputs:
#   One offence line per missing figure, on stdout
# Returns:
#   0 always, so a scan that found nothing is never mistaken for a failure
standing_reserve_offences() {
  local f="${1}" body kinds
  if [[ ! -e "${f}" ]]; then
    printf '%s: the payload is gone, so no reserve duty can be read from it\n' "${f}"
    return 0
  fi
  # Frontmatter is the CLI's own metadata and no prose a reader follows -- the reading
  # refill_duty_offences makes, widened to a payload that opens no frontmatter at all,
  # because the rulebook has none and a scan requiring a closer would read it as empty.
  body="$(awk 'FNR == 1 && /^---[[:space:]]*$/ { fm = 1; next }
               fm && /^---[[:space:]]*$/ { fm = 0; next }
               !fm' "${f}")"
  printf '%s' "${body}" | grep -qEi -- 'standing reserve' ||
    printf '%s: names no standing reserve for the seat its refill duty cannot fill\n' "${f}"
  printf '%s' "${body}" | grep -qEi -- 'in flight|waiter|blocked on a .needs' ||
    printf '%s: never names the dependency still in flight, so the idle seat reads as the ready-task miss it is not\n' \
      "${f}"
  printf '%s' "${body}" | grep -qEi -- 'before wave 1' ||
    printf '%s: does not put the reserve in the plan before wave 1, so the first idle seat finds nothing to hand out\n' \
      "${f}"
  kinds=0
  if printf '%s' "${body}" | grep -qEi -- 'census|inventor(y|ies) of'; then
    kinds=$((kinds + 1))
  fi
  if printf '%s' "${body}" | grep -qEi -- 'what the program prints'; then
    kinds=$((kinds + 1))
  fi
  if printf '%s' "${body}" | grep -qEi -- 're-measure|without measuring'; then
    kinds=$((kinds + 1))
  fi
  [ "${kinds}" -ge 2 ] ||
    printf '%s: names no audit the reserve is made of, so it fills a seat with anything\n' "${f}"
  printf '%s' "${body}" | grep -qEi -- 'read-only' ||
    printf '%s: never says the reserve is read-only, which is the whole reason it may run beside a writer\n' \
      "${f}"
  printf '%s' "${body}" | grep -qEi -- 'conflict gate' ||
    printf '%s: does not keep the reserve clear of the conflict gate, so a seat-filling task could own a path\n' \
      "${f}"
  printf '%s' "${body}" | grep -qEi -- 'live writer|live child' ||
    printf '%s: never says the reserve races no live writer\n' "${f}"
}

# @function standing_reserve_stripped_finding
# Prove standing_reserve_offences bites: copy <file>, show the copy reads clean before
# anything is touched, then delete the whole blank-line-delimited block that carries the
# reserve -- the bullet or paragraph naming it and its audits -- and show the copy is
# refused for it. The block goes, not the one line: the duty wraps, and a tail that still
# answers five of the seven figures hides whether the first was ever load-bearing. A check
# that convicts nothing leaves the reserve sentence a claim nobody tested.
# Globals:
#   None
# Arguments:
#   $1 - the payload to copy into scratch and strip
# Outputs:
#   One line per broken side, on stderr
# Returns:
#   0 when the copy read clean before the strip and was refused for the reserve after it
standing_reserve_stripped_finding() {
  local file="${1}" scratch probe hits stripped before after
  [[ -f "${file}" ]] || {
    printf 'FAIL: no payload to plant the standing reserve into at %s\n' "${file}" >&2
    return 1; }
  scratch="$(mktemp -d "${BATS_TEST_TMPDIR}/standing-reserve.XXXXXX")"
  # The copy keeps its source's file name: a scan that decides it is reading the rulebook
  # from that name would otherwise read the copy as an ordinary seed.
  probe="${scratch}/${file##*/}"
  cp "${file}" "${probe}"
  hits="$(standing_reserve_offences "${probe}")"
  [[ -z "${hits}" ]] || {
    printf 'FAIL: %s was refused before anything was stripped, so the finding is the payload and not the strip: %s\n' \
      "${file}" "${hits}" >&2
    return 1; }
  stripped="${scratch}/stripped"
  awk '
    { lines[NR] = $0 }
    END {
      hit = 0
      for (i = 1; i <= NR; i++) {
        if (tolower(lines[i]) ~ /standing reserve/) { hit = i; break }
      }
      if (hit == 0) exit 3
      start = hit
      while (start > 1 && lines[start - 1] !~ /^[[:space:]]*$/) start--
      stop = hit
      while (stop < NR && lines[stop + 1] !~ /^[[:space:]]*$/) stop++
      for (i = 1; i <= NR; i++) if (i < start || i > stop) print lines[i]
    }' "${probe}" >"${stripped}" || {
    printf 'FAIL: %s carries no block naming a standing reserve, so the strip had nothing to remove\n' \
      "${file}" >&2
    return 1; }
  before="$(wc -l <"${probe}" | tr -d ' ')"
  after="$(wc -l <"${stripped}" | tr -d ' ')"
  [ "${after}" -lt "${before}" ] || {
    printf 'FAIL: stripping the reserve block from a copy of %s removed no line, so the strip proved nothing\n' \
      "${file}" >&2
    return 1; }
  hits="$(standing_reserve_offences "${stripped}")"
  if [[ -z "${hits}" ]]; then
    printf 'FAIL: a copy of %s stripped of its standing-reserve block read clean, so the check convicts nothing\n' \
      "${file}" >&2
    return 1
  fi
  if [[ "${hits}" != *"reserve"* ]]; then
    printf 'FAIL: the stripped copy of %s was refused for the wrong reason: %s\n' "${file}" "${hits}" >&2
    return 1
  fi
}

@test "dispatch seeds: the rulebook and both dispatching skills state the standing reserve" {
  # The refill duty has a ready task to put in the freed seat; this is the other half, and
  # the one no surface carried until now: a slot that sits free while a `needs:` dependency
  # is still in flight, which is what a dependency-ordered plan hits at every level below
  # the first. The three surfaces that hand a wave out answer for it -- the rulebook, the
  # planner, and the runbook -- and each is read as its own body, so a seed that only names
  # the duty in frontmatter or only says to fill the slots is refused here rather than
  # believed. Every surface is counted: a checkout that lost one of the three would leave
  # this scan reading exactly as green as the wide one.
  local -a surfaces=(
    "${COMMON}/GROK_BUILD_AGENTS.md"
    "${COMMON}/ez-micro-plan.SKILL.md"
    "${COMMON}/feature-implementation.SKILL.md"
  )
  local f hits all="" read=0
  for f in "${surfaces[@]}"; do
    [[ -e "${f}" ]] || {
      printf 'FAIL: %s is one of the surfaces that dispatches a wave and it is gone\n' "${f}" >&2
      return 1; }
    read=$((read + 1))
    hits="$(standing_reserve_offences "${f}")"
    [[ -z "${hits}" ]] || all+="${hits}"$'\n'
  done
  [ "${read}" -eq "${#surfaces[@]}" ] || {
    printf 'FAIL: only %s of the %s dispatching surfaces were read, so this scan is vacuous\n' \
      "${read}" "${#surfaces[@]}" >&2
    return 1; }
  [[ -z "${all}" ]] || {
    printf 'FAIL: a dispatching seed leaves the seat that idles behind a dependency unfilled:\n%s' \
      "${all}" >&2
    return 1; }
}

@test "dispatch seeds: a body stripped of its standing-reserve block is refused" {
  # The non-vacuity half, in the shape the refill plant uses: each surface that states the
  # duty is copied, the block is removed from the copy, and the copy has to answer for it.
  # All three are planted, because a check tuned to one file's wrapping can read clean
  # against the other two.
  standing_reserve_stripped_finding "${COMMON}/GROK_BUILD_AGENTS.md" || return 1
  standing_reserve_stripped_finding "${COMMON}/ez-micro-plan.SKILL.md" || return 1
  standing_reserve_stripped_finding "${COMMON}/feature-implementation.SKILL.md" || return 1
}

# @function orchestrator_posture_offences
# Print one line per figure the super-orchestrator posture leaves out of a payload's own
# body, and nothing when it states them all. The default session lane is the Turbo box,
# the lane that holds roughly one stream at a time with the parent's own conversation
# being that stream, so the duty beside the lane is the posture that follows from it:
# plan first, delegate every stage that can be delegated, monitor the wave while it runs,
# and keep every slot filled until nothing is ready. The phrasing figures are asked with
# the alternations this file uses, the posture name, the alias and the writer role names
# are asked by the identifier itself, and the mapping and planning stages are asked as a
# role-and-lane pair on one line, so a surface that rewords the sentence still answers.
# A body that only names the lane carries none of the duties, which is the state the
# posture answers to: a default lane with no manager beside it, so the stages that could
# have ridden the fleet get ground through in the parent one by one.
# Globals:
#   None
# Arguments:
#   $1 - the payload to read
# Outputs:
#   One offence line per missing figure, on stdout
# Returns:
#   0 always, so a scan that found nothing is never mistaken for a failure
orchestrator_posture_offences() {
  local f="${1}" body stage
  if [[ ! -e "${f}" ]]; then
    printf '%s: the payload is gone, so no super-orchestrator posture can be read from it\n' "${f}"
    return 0
  fi
  # Frontmatter is the CLI's own metadata and no prose a reader follows -- the reading
  # standing_reserve_offences makes, widened to a payload that opens no frontmatter at
  # all, because the rulebook has none and a scan requiring a closer would read it as
  # empty.
  body="$(awk 'FNR == 1 && /^---[[:space:]]*$/ { fm = 1; next }
               fm && /^---[[:space:]]*$/ { fm = 0; next }
               !fm' "${f}")"
  printf '%s' "${body}" | grep -qEi -- 'super-orchestrator' ||
    printf '%s: names no super-orchestrator for the default session lane, so the posture is absent\n' "${f}"
  printf '%s' "${body}" | grep -qEi -- 'agent-turbo' ||
    printf '%s: never names the lane the posture pins to, so the duty floats off the Turbo box\n' "${f}"
  printf '%s' "${body}" | grep -qEi -- 'keep every slot filled|fill every slot|slots full' ||
    printf '%s: does not keep every slot filled, so the wave thins itself\n' "${f}"
  printf '%s' "${body}" | grep -qEi -- 'steer a child that drifts|send_subagent_message' ||
    printf '%s: never steers a child that drifts, so a late correction pays for the re-run\n' "${f}"
  printf '%s' "${body}" | grep -qEi -- 'kill a wedged|kill wedged' ||
    printf '%s: does not kill a wedged worker, so a dead stream holds its seat\n' "${f}"
  for stage in implementer tester documenter; do
    printf '%s' "${body}" | grep -qE -- "subagent_type: \"${stage}\"" ||
      printf '%s: never sends the %s stage out to its role, so it stays ground in the parent\n' "${f}" "${stage}"
  done
  printf '%s' "${body}" | grep -qE -- 'subagent_type: "explorer".*agent-explore' ||
    printf '%s: never sends the mapping stage out to its lane, so the surface stays ground in the parent\n' "${f}"
  printf '%s' "${body}" | grep -qE -- 'subagent_type: "architect".*planner lane' ||
    printf '%s: never sends the planning stage out to its lane, so the approach settles in the parent\n' "${f}"
}

# @function orchestrator_posture_stripped_finding
# Prove orchestrator_posture_offences bites: copy <file>, show the copy reads clean before
# anything is touched, then delete the whole blank-line-delimited block that carries the
# posture -- the bullets naming the super-orchestrator and its duties -- and show the copy
# is refused for it. The block goes, not the one line: the duty wraps, and a tail that
# still answers most of the figures hides whether the first was ever load-bearing. A
# check that convicts nothing leaves the posture a claim nobody tested.
# Globals:
#   None
# Arguments:
#   $1 - the payload to copy into scratch and strip
# Outputs:
#   One line per broken side, on stderr
# Returns:
#   0 when the copy read clean before the strip and was refused for the posture after it
orchestrator_posture_stripped_finding() {
  local file="${1}" scratch probe hits stripped before after
  [[ -f "${file}" ]] || {
    printf 'FAIL: no payload to plant the super-orchestrator posture into at %s\n' "${file}" >&2
    return 1; }
  scratch="$(mktemp -d "${BATS_TEST_TMPDIR}/orchestrator-posture.XXXXXX")"
  # The copy keeps its source's file name: a scan that decides it is reading the rulebook
  # from that name would otherwise read the copy as an ordinary seed.
  probe="${scratch}/${file##*/}"
  cp "${file}" "${probe}"
  hits="$(orchestrator_posture_offences "${probe}")"
  [[ -z "${hits}" ]] || {
    printf 'FAIL: %s was refused before anything was stripped, so the finding is the payload and not the strip: %s\n' \
      "${file}" "${hits}" >&2
    return 1; }
  stripped="${scratch}/stripped"
  awk '
    { lines[NR] = $0 }
    END {
      hit = 0
      for (i = 1; i <= NR; i++) {
        if (tolower(lines[i]) ~ /super-orchestrator/) { hit = i; break }
      }
      if (hit == 0) exit 3
      start = hit
      while (start > 1 && lines[start - 1] !~ /^[[:space:]]*$/) start--
      stop = hit
      while (stop < NR && lines[stop + 1] !~ /^[[:space:]]*$/) stop++
      for (i = 1; i <= NR; i++) if (i < start || i > stop) print lines[i]
    }' "${probe}" >"${stripped}" || {
    printf 'FAIL: %s carries no block naming a super-orchestrator, so the strip had nothing to remove\n' \
      "${file}" >&2
    return 1; }
  before="$(wc -l <"${probe}" | tr -d ' ')"
  after="$(wc -l <"${stripped}" | tr -d ' ')"
  [ "${after}" -lt "${before}" ] || {
    printf 'FAIL: stripping the posture block from a copy of %s removed no line, so the strip proved nothing\n' \
      "${file}" >&2
    return 1; }
  hits="$(orchestrator_posture_offences "${stripped}")"
  if [[ -z "${hits}" ]]; then
    printf 'FAIL: a copy of %s stripped of its super-orchestrator block read clean, so the check convicts nothing\n' \
      "${file}" >&2
    return 1
  fi
  if [[ "${hits}" != *"orchestrator"* ]]; then
    printf 'FAIL: the stripped copy of %s was refused for the wrong reason: %s\n' "${file}" "${hits}" >&2
    return 1
  fi
}

@test "dispatch seeds: the rulebook states the super-orchestrator posture for the default lane" {
  # The default session lane is the Turbo box, which holds roughly one stream at a time,
  # the parent's own conversation being that stream. The duty beside the lane is the
  # posture: plan first, delegate every stage that can be delegated, monitor the wave,
  # and keep every slot filled until nothing is ready, with a stage-to-role map that
  # sends each one out rather than grinding it in the parent. The rulebook is the
  # surface a workspace reads on every start, so a seed that names the lane without the
  # duty is refused here rather than believed.
  local f hits
  f="${COMMON}/GROK_BUILD_AGENTS.md"
  [[ -e "${f}" ]] || {
    printf 'FAIL: %s is the surface a workspace reads for the posture and it is gone\n' "${f}" >&2
    return 1; }
  hits="$(orchestrator_posture_offences "${f}")"
  [[ -z "${hits}" ]] || {
    printf 'FAIL: the rulebook leaves the super-orchestrator posture incomplete:\n%s' "${hits}" >&2
    return 1; }
}

@test "dispatch seeds: a rulebook stripped of its super-orchestrator block is refused" {
  # The non-vacuity half, in the shape the standing-reserve plant uses: the rulebook is
  # copied, the block that carries the posture is removed from the copy, and the copy
  # has to answer for it. A scan that reads clean against the stripped copy would convict
  # nothing, and the posture would be a claim nobody tested.
  orchestrator_posture_stripped_finding "${COMMON}/GROK_BUILD_AGENTS.md" || return 1
}

# @function doc_stage_offences
# Print one line per figure the documentation-stage duty leaves out of a payload's own
# body, and nothing when it states them all. A change that ships documentation sends the
# documentation out the same way as the code: a documenter on the writer lane, one writer
# per doc file, in its own wave, one wave before the panel, because the panel reads the
# landed prose. The heading and the role identifier are asked by the identifier itself;
# the other two figures carry the alternations this file uses, so a surface that rewords
# the sentence still answers. A body that keeps the prose in the parent carries none of
# the figures, which is the state the duty answers to: the code and the tests rode the
# fan-out while the documentation waited on the one stream the parent held.
# Globals:
#   None
# Arguments:
#   $1 - the payload to read
# Outputs:
#   One offence line per missing figure, on stdout
# Returns:
#   0 always, so a scan that found nothing is never mistaken for a failure
doc_stage_offences() {
  local f="${1}" body
  if [[ ! -e "${f}" ]]; then
    printf '%s: the payload is gone, so no documentation-stage duty can be read from it\n' "${f}"
    return 0
  fi
  # Frontmatter is the CLI's own metadata and no prose a reader follows -- the reading
  # standing_reserve_offences makes, widened to a payload that opens no frontmatter at
  # all, because the rulebook has none and a scan requiring a closer would read it as
  # empty.
  body="$(awk 'FNR == 1 && /^---[[:space:]]*$/ { fm = 1; next }
               fm && /^---[[:space:]]*$/ { fm = 0; next }
               !fm' "${f}")"
  printf '%s' "${body}" | grep -qEi -- 'documentation stage is a stage' ||
    printf '%s: never says the documentation stage is a stage, so the prose stays in the parent\n' "${f}"
  printf '%s' "${body}" | grep -qE -- 'subagent_type: "documenter"' ||
    printf '%s: does not send the documentation out as a documenter, so the stage has no role to ride\n' "${f}"
  printf '%s' "${body}" | grep -qEi -- 'one writer per doc file|each doc file its own writer' ||
    printf '%s: does not give each doc file its own writer, so two writers can hold one page\n' "${f}"
  printf '%s' "${body}" | grep -qEi -- 'one wave before the panel|ahead of the panel' ||
    printf '%s: never orders the doc wave against the panel, so the prose can land after its reader\n' "${f}"
}

# @function doc_stage_stripped_finding
# Prove doc_stage_offences bites: copy <file>, show the copy reads clean before anything
# is touched, then delete the section that carries the documentation-stage heading and
# its duty -- the heading block and the paragraph block after it -- and show the copy is
# refused for it. The section goes, not the one line: the duty wraps, and a tail that
# still answers three of the four figures hides whether the first was ever load-bearing.
# A check that convicts nothing leaves the doc-stage sentence a claim nobody tested.
# Globals:
#   None
# Arguments:
#   $1 - the payload to copy into scratch and strip
# Outputs:
#   One line per broken side, on stderr
# Returns:
#   0 when the copy read clean before the strip and was refused for the doc stage after it
doc_stage_stripped_finding() {
  local file="${1}" scratch probe hits stripped before after
  [[ -f "${file}" ]] || {
    printf 'FAIL: no payload to plant the documentation-stage duty into at %s\n' "${file}" >&2
    return 1; }
  scratch="$(mktemp -d "${BATS_TEST_TMPDIR}/doc-stage.XXXXXX")"
  probe="${scratch}/${file##*/}"
  cp "${file}" "${probe}"
  hits="$(doc_stage_offences "${probe}")"
  [[ -z "${hits}" ]] || {
    printf 'FAIL: %s was refused before anything was stripped, so the finding is the payload and not the strip: %s\n' \
      "${file}" "${hits}" >&2
    return 1; }
  stripped="${scratch}/stripped"
  awk '
    { lines[NR] = $0 }
    END {
      hit = 0
      for (i = 1; i <= NR; i++) {
        if (tolower(lines[i]) ~ /documentation stage is a stage/) { hit = i; break }
      }
      if (hit == 0) exit 3
      start = hit
      while (start > 1 && lines[start - 1] !~ /^[[:space:]]*$/) start--
      stop = hit
      while (stop < NR && lines[stop + 1] !~ /^[[:space:]]*$/) stop++
      # The heading and its duty are two blocks a blank line apart: when the hit is the
      # heading alone, remove the blank line and the paragraph block after it as well,
      # so the section goes rather than the heading.
      if (stop == hit && stop < NR && lines[stop + 1] ~ /^[[:space:]]*$/) {
        j = stop + 2
        while (j <= NR && lines[j] !~ /^[[:space:]]*$/) j++
        stop = j - 1
      }
      for (i = 1; i <= NR; i++) if (i < start || i > stop) print lines[i]
    }' "${probe}" >"${stripped}" || {
    printf 'FAIL: %s carries no section naming the documentation stage, so the strip had nothing to remove\n' \
      "${file}" >&2
    return 1; }
  before="$(wc -l <"${probe}" | tr -d ' ')"
  after="$(wc -l <"${stripped}" | tr -d ' ')"
  [ "${after}" -lt "${before}" ] || {
    printf 'FAIL: stripping the documentation-stage section from a copy of %s removed no line, so the strip proved nothing\n' \
      "${file}" >&2
    return 1; }
  hits="$(doc_stage_offences "${stripped}")"
  if [[ -z "${hits}" ]]; then
    printf 'FAIL: a copy of %s stripped of its documentation-stage section read clean, so the check convicts nothing\n' \
      "${file}" >&2
    return 1
  fi
  if [[ "${hits}" != *"documentation stage"* ]]; then
    printf 'FAIL: the stripped copy of %s was refused for the wrong reason: %s\n' "${file}" "${hits}" >&2
    return 1
  fi
}

@test "dispatch seeds: the runbook states the documentation stage is a stage" {
  # The code and the tests ride the fan-out, and the panel reads the landed change; the
  # documentation is a stage of the same shape, a documenter on the writer lane, one
  # writer per doc file, in its own wave before the panel. The runbook is the surface
  # that drives the waves, so a seed that keeps the prose in the parent is refused here
  # rather than believed.
  local f hits
  f="${COMMON}/feature-implementation.SKILL.md"
  [[ -e "${f}" ]] || {
    printf 'FAIL: %s is the surface that drives the waves and it is gone\n' "${f}" >&2
    return 1; }
  hits="$(doc_stage_offences "${f}")"
  [[ -z "${hits}" ]] || {
    printf 'FAIL: the runbook keeps the documentation stage in the parent:\n%s' "${hits}" >&2
    return 1; }
}

@test "dispatch seeds: a runbook stripped of its documentation-stage section is refused" {
  # The non-vacuity half: the skill is copied, the section that carries the
  # documentation-stage heading and its duty is removed from the copy, and the copy has
  # to answer for it.
  doc_stage_stripped_finding "${COMMON}/feature-implementation.SKILL.md" || return 1
}

@test "fleet payloads: no definition, overlay or skill names a cloud model id" {
  # The prefix set is the family of ids a cloud provider answers to. One of them
  # anywhere in a payload -- frontmatter, prose, or an example -- is a claim that
  # this stack can reach a box it cannot reach, and the alias table is the only
  # transport here.
  local i name f n
  for i in "${!AGENTS[@]}"; do
    name="${AGENTS[i]}"
    f="$(definition_path "${name}")"
    n="$(grep -Eic -- 'grok-|claude-|gpt-|gemini-|llama-|mistral-' "${f}" || true)"
    assert_eq "${name}.AGENT.md names no cloud model id" "0" "${n}"
  done
  for i in "${!PERSONAS[@]}"; do
    name="${PERSONAS[i]}"
    f="$(overlay_path "${name}")"
    n="$(grep -Eic -- 'grok-|claude-|gpt-|gemini-|llama-|mistral-' "${f}" || true)"
    assert_eq "${name}.PERSONA.toml names no cloud model id" "0" "${n}"
  done
  for i in "${!SKILLS[@]}"; do
    name="${SKILLS[i]}"
    f="$(skill_path "${name}")"
    n="$(grep -Eic -- 'grok-|claude-|gpt-|gemini-|llama-|mistral-' "${f}" || true)"
    assert_eq "${name}.SKILL.md names no cloud model id" "0" "${n}"
  done
}

@test "fleet payloads: the nine definitions and overlays stay plain ASCII with no CR" {
  # Every consumer reads these as text a parser reads: a curly quote or an en dash
  # survives into the seeded file, reads as mojibake in the child's system prompt,
  # and byte-wise comparisons treat the file as different, which is how a takeover
  # edit becomes a diff that never matches. The quartet's copy of this claim lives
  # in the skill-authoring suite, which owns those four as SKILL.md files.
  local i f name stray n_cr
  for i in "${!AGENTS[@]}"; do
    name="${AGENTS[i]}"
    f="$(definition_path "${name}")"
    stray="$(tr -d '\0-\177' <"${f}" | wc -c | tr -d ' ')"
    if [ "${stray}" -ne 0 ]; then
      printf 'FAIL: %s holds %s non-ASCII byte(s)\n' "${f}" "${stray}" >&2
      LC_ALL=C grep -n '[^ -~]' "${f}" >&2
      return 1
    fi
    n_cr="$(grep -c $'\r' "${f}" || true)"
    assert_eq "${name}.AGENT.md carries no carriage return" "0" "${n_cr}"
  done
  for i in "${!PERSONAS[@]}"; do
    name="${PERSONAS[i]}"
    f="$(overlay_path "${name}")"
    stray="$(tr -d '\0-\177' <"${f}" | wc -c | tr -d ' ')"
    if [ "${stray}" -ne 0 ]; then
      printf 'FAIL: %s holds %s non-ASCII byte(s)\n' "${f}" "${stray}" >&2
      LC_ALL=C grep -n '[^ -~]' "${f}" >&2
      return 1
    fi
    n_cr="$(grep -c $'\r' "${f}" || true)"
    assert_eq "${name}.PERSONA.toml carries no carriage return" "0" "${n_cr}"
  done
}

# ---------------------------------------------------------------------------
# The three persona overlays.
# ---------------------------------------------------------------------------

@test "overlays: each parses as TOML and carries description and instructions" {
  # A persona file that does not parse is not an error anyone sees: the persona is
  # simply absent from the catalog, so the overlay silently stops shaping the role
  # it was written for. description and instructions are the two fields the
  # catalog and the injected system-reminder are built from.
  python3 -c 'import tomllib' >/dev/null 2>&1 || skip "tomllib is not available (needs Python 3.11+)"
  local i
  for i in "${!PERSONAS[@]}"; do
    python3 -c "${PERSONA_PROG}" "${PERSONAS[i]}" "$(roster_csv)" \
      <"$(overlay_path "${PERSONAS[i]}")"
  done
}

@test "overlays: each carries the marker and stays an overlay, never naming tools" {
  # The marker is what makes ~/.grok/personas/<name>.toml stack-owned, so the
  # start refreshes it and refresh-configs will rewrite it; without the line the
  # file is treated as the operator's own and drifts forever. And an overlay that
  # names tools fights the agent definition it layers onto, which the guide says
  # owns both model and tools -- the three payloads each say so in their own header.
  local i name f n
  for i in "${!PERSONAS[@]}"; do
    name="${PERSONAS[i]}"
    f="$(overlay_path "${name}")"
    assert_contains_file "${name}.PERSONA.toml keeps the seeder marker string" "${f}" \
      'managed-by: evo-t1-coder-stack'
    n="$(grep -Ec '^[[:space:]]*tools[[:space:]]*=' "${f}" || true)"
    assert_eq "${name}.PERSONA.toml declares no top-level tools field" "0" "${n}"
    assert_contains_file "${name}.PERSONA.toml says it is an overlay, not a definition" "${f}" \
      '[Oo]verlay'
  done
}

# assert_link_to <link> <payload> <label> -- the repo-tier link resolves, is aimed
# at the payload it claims, and carries its bytes.
#
# Two checks, because the two failures differ. -e follows the link, so a dangling
# one is caught; readlink -f says WHERE it landed. Under a runfiles tree the link
# chain walks out to the real checkout, so the destination is matched on its
# templates/common/<name> tail rather than on an absolute path -- an absolute
# comparison would test Bazel's materialisation, not the link. cmp then proves the
# bytes are the payload's, which is what a link to the wrong sibling would break.
assert_link_to() {
  local link="${1}" payload="${2}" label="${3}" target
  [[ -e "${link}" ]] || {
    printf 'FAIL: %s does not resolve - the repo tier cannot discover it\n' "${link}" >&2
    return 1; }
  target="$(readlink -f "${link}")"
  case "${target}" in
    */templates/common/"${label}") ;;
    *)
      printf 'FAIL: %s resolves to %s, not to the templates/common/%s payload\n' \
        "${link}" "${target}" "${label}" >&2
      return 1 ;;
  esac
  cmp -s "${link}" "${payload}" || {
    printf 'FAIL: %s does not carry the bytes of %s\n' "${link}" "${payload}" >&2
    return 1; }
}

# ---------------------------------------------------------------------------
# The repo tier: how the CLI in this checkout sees the same eighteen files.
# ---------------------------------------------------------------------------

@test "repo tier: every .grok entry resolves to the templates/common payload it names" {
  # The repo tier is how this checkout's own CLI discovers the roles, and it is a
  # symlink, so two failures are possible and both are silent: a dangling link
  # leaves the role or slash command undiscoverable while the payload reads fine,
  # and a link that points at the wrong payload makes the repo run bytes that are
  # not the ones the boot seeds.
  local i name link
  for i in "${!AGENTS[@]}"; do
    name="${AGENTS[i]}"
    link="${REPO_ROOT}/.grok/agents/${name}.md"
    assert_link_to "${link}" "$(definition_path "${name}")" "${name}.AGENT.md"
  done

  for i in "${!PERSONAS[@]}"; do
    name="${PERSONAS[i]}"
    link="${REPO_ROOT}/.grok/personas/${name}.toml"
    assert_link_to "${link}" "$(overlay_path "${name}")" "${name}.PERSONA.toml"
  done

  for i in "${!SKILLS[@]}"; do
    name="${SKILLS[i]}"
    link="${REPO_ROOT}/.grok/skills/${name}/SKILL.md"
    assert_link_to "${link}" "$(skill_path "${name}")" "${name}.SKILL.md"
  done

  for i in "${!PATTERN_SKILLS[@]}"; do
    name="${PATTERN_SKILLS[i]}"
    link="${REPO_ROOT}/.grok/skills/${name}/SKILL.md"
    assert_link_to "${link}" "$(skill_path "${name}")" "${name}.SKILL.md"
  done
}

# ---------------------------------------------------------------------------
# The seed body: how the thirteen reach a workspace's homes.
# ---------------------------------------------------------------------------

@test "fleet seed: each definition reaches ~/.grok/agents, marker-aware, fed by its own heredoc" {
  # Three failures in one block. An unconditional write overwrites a role the
  # operator edited; the marker guard is what makes ~/.grok/agents stack-owned
  # without that cost. An UNQUOTED heredoc delimiter expands the $-text every
  # definition body is made of while the boot runs, so the seeded file is not the
  # payload. And a tag that is not exactly twice leaves a heredoc that never
  # closes, swallowing the rest of the body: the workspace boots with the roles
  # that came first and nothing after.
  [[ -f "${SEED}" ]] || {
    printf 'FAIL: the fleet seed body is missing at %s\n' "${SEED}" >&2
    return 1; }
  local i name tag n after
  for i in "${!AGENTS[@]}"; do
    name="${AGENTS[i]}"
    tag="${AGENT_TAGS[i]}"
    assert_contains_file "${name} absent-or-marker guard" "${SEED}" \
      '^if ! \[ -L "\$HOME/\.grok/agents/'"${name}"'\.md" \][[:space:]]*\\$'
    assert_contains_file "${name} guard asks the marker first" "${SEED}" \
      "grep -qs 'managed-by: evo-t1-coder-stack' \"\\\$HOME/\.grok/agents/${name}\.md\""
    assert_contains_file "${name} agents dir is made writable" "${SEED}" \
      'boot_ensure_dir "\$HOME/\.grok/agents"'
    assert_contains_file "${name} is written into the agents home" "${SEED}" \
      'cat >"\$HOME/\.grok/agents/'"${name}"'\.md" '"$(hdoc_open)"

    n="$(grep -cF -- "${tag}" "${SEED}" || true)"
    assert_eq "${tag} appears exactly twice (opener + closer)" "2" "${n}"
    n="$(grep -cF -- "$(hdoc_open)'${tag}'" "${SEED}" || true)"
    assert_eq "${tag} opens quoted exactly once" "1" "${n}"
    n="$(grep -cFx -- "${tag}" "${SEED}" || true)"
    assert_eq "${tag} closes alone on its own line" "1" "${n}"

    # The line right after the opener is the interpolation: a heredoc that lost
    # its feed still has a legal opener and closer, so the three counts above pass
    # vacuously while the seeded file is empty and the role is simply gone.
    after="$(grep -A 1 -F -- "$(hdoc_open)'${tag}'" "${SEED}" | tail -n 1)"
    assert_eq "${tag} is fed by its payload interpolation" \
      "\${${AGENT_KEYS[i]}}" "${after}"
  done
}

@test "fleet seed: each overlay reaches ~/.grok/personas, marker-aware, fed by its own heredoc" {
  # Same three failures as the definitions, on the other home: a write with no
  # marker guard silently rewrites an operator's own persona, an unquoted
  # delimiter expands the body, and an unclosed tag truncates the script. The
  # guard and the heredoc cannot be inferred from the definition loop above: a
  # persona block that lost its marker test is absent-only, which is the wrong
  # contract for this home: a stale overlay shapes its role forever.
  [[ -f "${SEED}" ]] || {
    printf 'FAIL: the fleet seed body is missing at %s\n' "${SEED}" >&2
    return 1; }
  local i name tag n after
  for i in "${!PERSONAS[@]}"; do
    name="${PERSONAS[i]}"
    tag="${PERSONA_TAGS[i]}"
    assert_contains_file "${name} absent-or-marker guard" "${SEED}" \
      '^if ! \[ -L "\$HOME/\.grok/personas/'"${name}"'\.toml" \][[:space:]]*\\$'
    assert_contains_file "${name} guard asks the marker first" "${SEED}" \
      "grep -qs 'managed-by: evo-t1-coder-stack' \"\\\$HOME/\.grok/personas/${name}\.toml\""
    assert_contains_file "${name} personas dir is made writable" "${SEED}" \
      'boot_ensure_dir "\$HOME/\.grok/personas"'
    assert_contains_file "${name} is written into the personas home" "${SEED}" \
      'cat >"\$HOME/\.grok/personas/'"${name}"'\.toml" '"$(hdoc_open)"

    n="$(grep -cF -- "${tag}" "${SEED}" || true)"
    assert_eq "${tag} appears exactly twice (opener + closer)" "2" "${n}"
    n="$(grep -cF -- "$(hdoc_open)'${tag}'" "${SEED}" || true)"
    assert_eq "${tag} opens quoted exactly once" "1" "${n}"
    n="$(grep -cFx -- "${tag}" "${SEED}" || true)"
    assert_eq "${tag} closes alone on its own line" "1" "${n}"

    after="$(grep -A 1 -F -- "$(hdoc_open)'${tag}'" "${SEED}" | tail -n 1)"
    assert_eq "${tag} is fed by its payload interpolation" \
      "\${${PERSONA_KEYS[i]}}" "${after}"
  done
}

@test "fleet seed: each skill reaches both homes marker-aware, and the agents copy is a cp, never a second body" {
  # The two skill homes are two consumers of ONE file: the Coder Agents chat reads
  # ~/.coder/skills/ and the Grok Build CLI reads ~/.agents/skills/. If the
  # ~/.agents side grew its own heredoc the two drift the moment one is edited,
  # and first-match-wins discovery decides which one the CLI actually runs. Both
  # writes ride the same marker contract as the two homes above, through the one
  # guard this body declares: an absent-only test there is what kept a workspace on
  # the seed of its first boot, and the boot that proves it is the test after this.
  [[ -f "${SEED}" ]] || {
    printf 'FAIL: the fleet seed body is missing at %s\n' "${SEED}" >&2
    return 1; }
  local i name n
  # One guard for all eight writes: eight copies of the three-line contract would be the
  # cheaper edit and the heavier body, and this is the one body that has to fit in a
  # single execve argument.
  assert_contains_file "the skill contract sits in one function" "${SEED}" \
    '^seed_skill_target\(\) {$'
  assert_contains_file "the skill guard refuses a symlinked destination" "${SEED}" \
    'boot_warn "refusing to write: \$1 is a symlink"'
  assert_contains_file "the skill guard asks the marker" "${SEED}" \
    "grep -qs 'managed-by: evo-t1-coder-stack' \"\\\$1\""
  assert_contains_file "the skill guard leaves a marker-free copy to its owner" "${SEED}" \
    'left alone \(the operator.s own\)"'
  assert_contains_file "the skill guard refuses a twin whose managed source is gone" "${SEED}" \
    'left alone \(no managed source\)"'
  assert_contains_file "the one guard makes the parent dir for all eight writes" "${SEED}" \
    'mkdir -p "\$(\(dirname "\$1"\))" 2>/dev/null'

  for i in "${!SKILLS[@]}"; do
    name="${SKILLS[i]}"
    assert_contains_file "${name} coder write runs under the contract" "${SEED}" \
      '^if seed_skill_target "\$HOME/\.coder/skills/'"${name}"'/SKILL\.md"; then$'
    assert_contains_file "${name} coder cat" "${SEED}" \
      'cat >"\$HOME/\.coder/skills/'"${name}"'/SKILL\.md" '"$(hdoc_open)"
    assert_contains_file "${name} agents write names its managed source" "${SEED}" \
      '^if seed_skill_target "\$HOME/\.agents/skills/'"${name}"'/SKILL\.md" \\$'
    assert_contains_file "${name} names the coder copy as that source" "${SEED}" \
      '^  "\$HOME/\.coder/skills/'"${name}"'/SKILL\.md"; then$'
    assert_contains_file "${name} copies the managed coder copy" "${SEED}" \
      'cp "\$HOME/\.coder/skills/'"${name}"'/SKILL\.md" \\'
    assert_contains_file "${name} lands it in the agents home" "${SEED}" \
      '"\$HOME/\.agents/skills/'"${name}"'/SKILL\.md" 2>/dev/null'

    n="$(grep -cF -- "cat >\"\$HOME/.agents/skills/" "${SEED}" || true)"
    assert_eq "${name} never gets its own heredoc on the agents side" "0" "${n}"
    # The regression this block exists for: a skill write that fell back to bare
    # existence reads absent-only and freezes that runbook for the life of the box.
    n="$(grep -cE -- '^ *&& \[ ! -f "\$HOME/\.(coder|agents)/skills/' "${SEED}" || true)"
    assert_eq "${name} never falls back to an absent-only guard" "0" "${n}"
  done
}

@test "fleet seed: a stale marker copy is reseeded and the operator's own skill survives" {
  # The defect, pinned where it is the only thing that can be seen: eight absent-only
  # guards let a workspace that booted once run November's feature-implementation,
  # skeptical-review, security-audit and bug-hunt however many fixes landed on main, and
  # every static grep over the body stayed green doing it. So this home is rendered and
  # booted, with one operator-owned pair planted in both skill homes and one stale
  # stack-owned pair beside it: the first has to survive byte for byte, the second go.
  local home rendered i log
  home="$(mktemp -d "${BATS_TEST_TMPDIR}/marker-home.XXXXXX")"
  rendered="${BATS_TEST_TMPDIR}/rendered-fleet-marker.sh"
  local -a pairs=()
  for i in "${!AGENT_KEYS[@]}"; do
    pairs+=("${AGENT_KEYS[i]}=fleet-payload-${AGENT_KEYS[i]}")
  done
  for i in "${!PERSONA_KEYS[@]}"; do
    pairs+=("${PERSONA_KEYS[i]}=fleet-payload-${PERSONA_KEYS[i]}")
  done
  for i in "${!SKILL_KEYS[@]}"; do
    pairs+=("${SKILL_KEYS[i]}=fleet-payload-${SKILL_KEYS[i]}")
  done
  bats_render_tftpl "${SEED}" "${rendered}" "${pairs[@]}" || {
    printf 'FAIL: the fleet body did not render from the keys the twin passes\n' >&2
    return 1; }

  mkdir -p "${home}/.coder/skills/bug-hunt" "${home}/.agents/skills/bug-hunt" \
    "${home}/.coder/skills/security-audit" "${home}/.agents/skills/security-audit"
  # Marker deleted: the operator took this runbook over, in both homes.
  printf -- '---\nname: bug-hunt\n---\nthe operator rewrote this runbook\n' \
    >"${home}/.coder/skills/bug-hunt/SKILL.md"
  cp "${home}/.coder/skills/bug-hunt/SKILL.md" "${home}/.agents/skills/bug-hunt/SKILL.md"
  # Marker intact but stale: the stack's own copy, predating every fix since.
  printf -- '---\nname: security-audit\n---\n<!-- managed-by: evo-t1-coder-stack -->\nthe stale seeded text\n' \
    >"${home}/.coder/skills/security-audit/SKILL.md"
  cp "${home}/.coder/skills/security-audit/SKILL.md" \
    "${home}/.agents/skills/security-audit/SKILL.md"

  log="$(HOME="${home}" sh "${rendered}" 2>&1)" || {
    printf 'FAIL: the fleet body failed a home holding operator and stale skill copies: %s\n' \
      "${log}" >&2
    return 1; }

  assert_contains_file "the operator's coder copy survives the boot" \
    "${home}/.coder/skills/bug-hunt/SKILL.md" 'the operator rewrote this runbook'
  assert_contains_file "its agents twin survives the boot too" \
    "${home}/.agents/skills/bug-hunt/SKILL.md" 'the operator rewrote this runbook'
  # Silent is not enough: an operator whose file is kept has to read that fact off the
  # boot log, the way a refusal is narrated.
  printf '%s\n' "${log}" | grep -q \
    '\.coder/skills/bug-hunt/SKILL\.md left alone (the operator.s own)' || {
    printf 'FAIL: the boot wrote no note about leaving the operator copy alone: %s\n' \
      "${log}" >&2
    return 1; }

  assert_contains_file "the stale coder copy is reseeded" \
    "${home}/.coder/skills/security-audit/SKILL.md" 'fleet-payload-security_audit_skill'
  assert_contains_file "the stale agents twin is re-copied from it" \
    "${home}/.agents/skills/security-audit/SKILL.md" 'fleet-payload-security_audit_skill'
  if grep -qF -- 'the stale seeded text' "${home}/.coder/skills/security-audit/SKILL.md"; then
    printf 'FAIL: the stale marker-carrying coder copy survived the boot\n' >&2
    return 1
  fi
  # The twin stays a cp of the managed copy, so the two homes hold one version -- the
  # frozen pair T214 counted across this box is what an absent-only guard lets stand.
  cmp -s "${home}/.coder/skills/security-audit/SKILL.md" \
    "${home}/.agents/skills/security-audit/SKILL.md" || {
    printf 'FAIL: the agents twin no longer matches the managed coder copy\n' >&2
    return 1; }
}

@test "fleet seed: the body holds thirteen quoted heredocs and renders each map key exactly once" {
  # Thirteen is the family's size, so a fourteenth body means a payload someone
  # seeded without telling this gate, and a twelfth means a role stopped reaching
  # a workspace while main.tf still ships its bytes. And a key the body renders
  # twice spends the execve headroom twice for one file, which is the ceiling this
  # separate coder_script was cut to buy.
  [[ -f "${SEED}" ]] || {
    printf 'FAIL: the fleet seed body is missing at %s\n' "${SEED}" >&2
    return 1; }
  # Counted by occurrence, not by line: a key rendered twice on one line is the
  # same double spend of the execve headroom as one rendered on two.
  local n key i
  n="$(grep -oE -- "$(hdoc_open)'[A-Z_]+_EOF'" "${SEED}" | wc -l | tr -d ' ')"
  assert_eq "the fleet body holds exactly thirteen quoted heredocs" "13" "${n}"

  for i in "${!AGENT_KEYS[@]}"; do
    key="${AGENT_KEYS[i]}"
    n="$(grep -oF -- "\${${key}}" "${SEED}" | wc -l | tr -d ' ')"
    assert_eq "${key} is rendered exactly once by the fleet body" "1" "${n}"
  done
  for i in "${!PERSONA_KEYS[@]}"; do
    key="${PERSONA_KEYS[i]}"
    n="$(grep -oF -- "\${${key}}" "${SEED}" | wc -l | tr -d ' ')"
    assert_eq "${key} is rendered exactly once by the fleet body" "1" "${n}"
  done
  for i in "${!SKILL_KEYS[@]}"; do
    key="${SKILL_KEYS[i]}"
    n="$(grep -oF -- "\${${key}}" "${SEED}" | wc -l | tr -d ' ')"
    assert_eq "${key} is rendered exactly once by the fleet body" "1" "${n}"
  done
}

# ---------------------------------------------------------------------------
# Registration: the three lists a payload has to appear in, or it does not ship.
# ---------------------------------------------------------------------------

@test "fleet seed: a planted symlink is refused and no write lands outside the four homes" {
  # The marker guard reads the file a managed path points at, so a link planted at
  # ~/.grok/agents/explorer.md aimed the body's cat at whatever it named: a link to the
  # operator's own ~/.grok/AGENTS.md satisfied the marker test and got that file
  # replaced. The guard now refuses a symlinked destination, and one symlinked root
  # stops the body before its first write. Rendered, not grepped: this is behaviour.
  local home rendered
  home="$(mktemp -d "${BATS_TEST_TMPDIR}/symlink-home.XXXXXX")"
  rendered="${BATS_TEST_TMPDIR}/rendered-fleet.sh"

  # Rendered by the shared seam, over the twin's own key list. A catch-all that turns
  # every ${name} into filler text is what made this test green while proving nothing:
  # it named no key, so a rename on either side of the seam went unnoticed, and the
  # helper splices the shipped boot logger, so the verbs below are the real ones and a
  # boot that narrated nothing at all cannot pass.
  #
  # The thirteen are spelled out on purpose and compared against what the block carries:
  # deriving the expected set from the same block the render reads would let a dropped
  # key drop out of the assertion too. The values stay inert single tokens -- the guards
  # are what is under test, and the payload bytes only have to be non-empty for the
  # here-docs to close.
  local key i want have n log quiet rootlog rootquiet stage
  want="$(printf '%s\n' "${AGENT_KEYS[@]}" "${PERSONA_KEYS[@]}" "${SKILL_KEYS[@]}" | sort -u)"
  have="$(fleet_body_keys)"
  [ "${have}" = "${want}" ] || {
    printf 'FAIL: templates/workspace/main.tf and this suite disagree on the fleet body keys: the block passes [%s], the thirteen payloads are [%s]\n' \
      "$(printf '%s' "${have}" | tr '\n' ' ')" "$(printf '%s' "${want}" | tr '\n' ' ')" >&2
    return 1; }
  n="$(printf '%s\n' "${have}" | grep -c . || true)"
  assert_eq "the workspace twin passes thirteen payload keys beside the boot logger" "13" "${n}"
  main_block "${REPO_ROOT}/templates/workspace/main.tf" coder_script stack_fleet |
    grep -q '^[[:space:]]*boot_log_lib[[:space:]]*=[[:space:]]*chomp(file(' || {
    printf 'FAIL: %s no longer feeds boot_log_lib to the fleet body, so the render cannot splice the shipped logger into it\n' \
      "${REPO_ROOT}/templates/workspace/main.tf" >&2
    return 1; }

  local -a pairs=()
  for i in "${!AGENT_KEYS[@]}"; do
    key="${AGENT_KEYS[i]}"
    pairs+=("${key}=fleet-payload-${key}")
  done
  for i in "${!PERSONA_KEYS[@]}"; do
    key="${PERSONA_KEYS[i]}"
    pairs+=("${key}=fleet-payload-${key}")
  done
  for i in "${!SKILL_KEYS[@]}"; do
    key="${SKILL_KEYS[i]}"
    pairs+=("${key}=fleet-payload-${key}")
  done
  bats_render_tftpl "${SEED}" "${rendered}" "${pairs[@]}" || {
    printf 'FAIL: the fleet body did not render from the keys the twin passes\n' >&2
    return 1; }
  # The loop variable has to come back as shell text. A fold that leaves $${, or leaves
  # anything beside it, makes the test read a path that can never exist, so every symlink
  # guard in the body stops guarding while the run still exits 0.
  assert_contains_file "the planted-root guard renders as a real shell expansion" "${rendered}" \
    '^  if \[ -L "\$\{evo_t1_root\}" \]; then$'
  if grep -qF -- '$${' "${rendered}"; then
    printf 'FAIL: %s still carries a double-dollar escape, so the guard tests the wrong path\n' \
      "${rendered}" >&2
    return 1
  fi
  [ -s "${rendered}" ] || {
    printf 'FAIL: the fleet body rendered to nothing at %s\n' "${rendered}" >&2
    return 1; }

  mkdir -p "${home}/.grok/agents" "${home}/.coder/skills/bug-hunt" "${home}/.agents/skills"
  printf 'managed-by: evo-t1-coder-stack\nthe operator wrote this rulebook\n' \
    >"${home}/.grok/AGENTS.md"
  ln -s "${home}/.grok/AGENTS.md" "${home}/.grok/agents/explorer.md"
  # A dangling link passes a bare [ ! -f ], so cat would create the target instead.
  ln -s "${home}/outside/SKILL.md" "${home}/.coder/skills/bug-hunt/SKILL.md"

  # Captured, not discarded: the body ends in an exit 0 of its own, so the log is the
  # only place the suite can see whether the boot narrated itself and how far it got.
  log="$(HOME="${home}" sh "${rendered}" 2>&1)" || {
    printf 'FAIL: the fleet body failed a home with two planted links: %s\n' "${log}" >&2
    return 1; }
  printf '%s\n' "${log}" | grep -q '^== stack fleet: start ==$' || {
    printf 'FAIL: the fleet body never opened its log, so a boot that stalled is indistinguishable from a clean one\n' >&2
    return 1; }
  # Four stages, because this home plants two links and stops nothing: a body that bailed
  # at the first guard would still print the start line and still exit 0.
  stage="$(printf '%s\n' "${log}" | grep -c '^== stack fleet: stage [0-9]*/4: ' || true)"
  assert_eq "the run opened every stage the fleet body declares" "4" "${stage}"

  # Fifteen writes and one refusal is the claim, not a count read back off the log: one
  # for the four roots, five role definitions (the planted link at explorer.md is
  # refused), three overlays, and six of the eight skill writes -- the ~/.coder bug-hunt
  # copy is the dangling link this home plants, so it is refused out loud as the warning,
  # and its ~/.agents twin is the write that stands down for want of a managed source.
  # Zero failed is the half a presence check cannot see: a soft failure anywhere in the
  # run lands in these three numbers and nowhere else.
  printf '%s\n' "${log}" | grep -q '^summary: 15 ok, 1 warnings, 0 failed ' || {
    printf 'FAIL: the fleet body did not close with the fifteen writes this home expects: %s\n' \
      "$(printf '%s\n' "${log}" | grep '^summary:' || true)" >&2
    return 1; }
  # And the logger is the only thing that spoke: mkdir and cp keep their stderr to
  # themselves, so anything the verbs did not print is the shell complaining beside the
  # narration, which is how a write that failed for the wrong reason used to look clean.
  # One line the strip keeps on purpose belongs to this home: the planted dangling link at
  # bug-hunt's ~/.coder copy is refused out loud, which is the whole point of a refusal.
  # Anything else beside the narration is still the shell complaining.
  quiet="$(printf '%s\n' "${log}" \
    | grep -v '^warning: refusing to write: .* is a symlink$' \
    | bats_strip_boot_lines || true)"
  [ -z "${quiet}" ] || {
    printf 'FAIL: the fleet body printed beside its own narration: %s\n' "${quiet}" >&2
    return 1; }

  assert_contains_file "the rulebook the link aimed at is untouched" \
    "${home}/.grok/AGENTS.md" 'the operator wrote this rulebook'
  [ -L "${home}/.grok/agents/explorer.md" ] || {
    printf 'FAIL: the planted link at explorer.md was replaced by a real file\n' >&2
    return 1; }
  [ ! -e "${home}/outside/SKILL.md" ] || {
    printf 'FAIL: the dangling link wrote its target at %s\n' \
      "${home}/outside/SKILL.md" >&2
    return 1; }
  # The refusals are per path: the body still seeds the roles and skills nobody
  # sabotaged. bug-hunt earns no twin here, because its ~/.coder source is the link the
  # body refused to write through, and cp copies from a file that was never created.
  assert_file_exists "an unsabotaged role still lands" \
    "${home}/.grok/agents/architect.md"
  assert_file_exists "an unsabotaged skill lands in both homes" \
    "${home}/.coder/skills/feature-implementation/SKILL.md"
  assert_file_exists "its twin too" \
    "${home}/.agents/skills/feature-implementation/SKILL.md"

  # One symlinked root would aim every write at a directory outside the four homes.
  local rooty
  rooty="$(mktemp -d "${BATS_TEST_TMPDIR}/symlink-root.XXXXXX")"
  mkdir -p "${rooty}/.grok" "${rooty}/elsewhere" "${rooty}/.coder/skills" \
    "${rooty}/.agents/skills"
  ln -s "${rooty}/elsewhere" "${rooty}/.grok/agents"
  rootlog="$(HOME="${rooty}" sh "${rendered}" 2>&1)" || {
    printf 'FAIL: a symlinked root is refused and the boot continues; it exited non-zero: %s\n' \
      "${rootlog}" >&2
    return 1; }
  # The refusal has to be visible. A guard that stops the writes and says nothing leaves
  # the operator with four empty homes and a start log that reports success.
  printf '%s\n' "${rootlog}" | grep -q 'refusing to write: .* is a symlink' || {
    printf 'FAIL: the symlinked agents root was refused in silence: %s\n' "${rootlog}" >&2
    return 1; }
  # The bail is the other half of that claim, and the log is where it shows: one stage
  # opened, and a summary that counts nothing written. A guard that complained and then
  # carried on seeding the other three homes would read the same in the file system only
  # after this run, and would have said nothing here.
  stage="$(printf '%s\n' "${rootlog}" | grep -c '^== stack fleet: stage [0-9]*/4: ' || true)"
  assert_eq "the symlinked root stops the run in its first stage" "1" "${stage}"
  printf '%s\n' "${rootlog}" | grep -q '^summary: 0 ok, 1 warnings, 0 failed ' || {
    printf 'FAIL: the symlinked-root run did not close with the one refusal and no writes it owes: %s\n' \
      "$(printf '%s\n' "${rootlog}" | grep '^summary:' || true)" >&2
    return 1; }
  # Stripped of the narration, the refusal is all the body said -- warning: is the one
  # verb this helper suite lets through the strip, so a silent-refusal path that starts
  # complaining, or one that stops complaining, is a red test either way.
  rootquiet="$(printf '%s\n' "${rootlog}" | bats_strip_boot_lines || true)"
  assert_eq "the symlinked-root run said nothing but its refusal" \
    "warning: refusing to write: ${rooty}/.grok/agents is a symlink" "${rootquiet}"
  [ -z "$(ls -A "${rooty}/elsewhere")" ] || {
    printf 'FAIL: a symlinked agents root let writes into %s: %s\n' \
      "${rooty}/elsewhere" "$(ls -A "${rooty}/elsewhere")" >&2
    return 1; }
}

@test "registration: the push lib's payload loop lists all thirteen" {
  # main.tf reads every one of these from the copy pushed beside it, so a name
  # missing here fails every template push with an error that names the file --
  # and a name that only ever appeared in the file's own comment block would pass a
  # whole-file grep while the push still died. Hence the loop, not the file.
  [[ -f "${PUSH}" ]] || {
    printf 'FAIL: the push lib is missing at %s\n' "${PUSH}" >&2
    return 1; }
  local i name listed
  listed="$(push_payload_list)"
  [ -n "${listed}" ] || {
    printf 'FAIL: no payload loop was found in %s - the extraction, not the list, is broken\n' \
      "${PUSH}" >&2
    return 1; }
  for i in "${!AGENTS[@]}"; do
    name="${AGENTS[i]}.AGENT.md"
    printf '%s\n' "${listed}" | grep -Fxq -- "${name}" || {
      printf 'FAIL: %s does not push %s\n' "${PUSH}" "${name}" >&2
      return 1; }
  done
  for i in "${!PERSONAS[@]}"; do
    name="${PERSONAS[i]}.PERSONA.toml"
    printf '%s\n' "${listed}" | grep -Fxq -- "${name}" || {
      printf 'FAIL: %s does not push %s\n' "${PUSH}" "${name}" >&2
      return 1; }
  done
  for i in "${!SKILLS[@]}"; do
    name="${SKILLS[i]}.SKILL.md"
    printf '%s\n' "${listed}" | grep -Fxq -- "${name}" || {
      printf 'FAIL: %s does not push %s\n' "${PUSH}" "${name}" >&2
      return 1; }
  done
  printf '%s\n' "${listed}" | grep -Fxq -- "stack-fleet.sh.tftpl" || {
    printf 'FAIL: %s does not push the fleet seed body itself\n' "${PUSH}" >&2
    return 1; }
}

@test "registration: config_seed names every home path against its payload, seventeen rows in all" {
  # refresh-configs reseeds from this list and the boot writes only what is absent,
  # so a row dropped here leaves a host tree, or a workspace that missed a boot,
  # permanently short of that file. Seventeen is six definitions plus three
  # overlays plus two skill homes times four: a home dropped for one skill is the
  # failure the count catches, which is what the per-row check alone cannot see.
  [[ -f "${CONFIG_SEED}" ]] || {
    printf 'FAIL: the seed lib is missing at %s\n' "${CONFIG_SEED}" >&2
    return 1; }
  # The real function is driven, not a copy of its text: a row that lost its
  # trailing backslash swallows the closing brace, and that is as fatal as the row
  # itself, so the extraction failing is reported as the malformed list it is.
  if ! load_shell_function "${CONFIG_SEED}" seed_seed_targets; then
    printf 'FAIL: seed_seed_targets in %s cannot be extracted and evaluated - its printf list is malformed, most likely a row that lost its trailing backslash\n' \
      "${CONFIG_SEED}" >&2
    return 1
  fi
  local i name targets n tab
  tab="$(printf '\t')"
  targets="$(seed_seed_targets)"
  [ -n "${targets}" ] || {
    printf 'FAIL: seed_seed_targets in %s printed nothing\n' "${CONFIG_SEED}" >&2
    return 1; }

  for i in "${!AGENTS[@]}"; do
    name="${AGENTS[i]}"
    assert_match "~/.grok/agents/${name}.md maps to its payload" \
      "~/\.grok/agents/${name}\.md${tab}file:templates/common/${name}\.AGENT\.md" "${targets}"
  done
  for i in "${!PERSONAS[@]}"; do
    name="${PERSONAS[i]}"
    assert_match "~/.grok/personas/${name}.toml maps to its payload" \
      "~/\.grok/personas/${name}\.toml${tab}file:templates/common/${name}\.PERSONA\.toml" "${targets}"
  done
  for i in "${!SKILLS[@]}"; do
    name="${SKILLS[i]}"
    assert_match "~/.coder/skills/${name}/SKILL.md maps to its payload" \
      "~/\.coder/skills/${name}/SKILL\.md${tab}file:templates/common/${name}\.SKILL\.md" "${targets}"
    assert_match "~/.agents/skills/${name}/SKILL.md maps to its payload" \
      "~/\.agents/skills/${name}/SKILL\.md${tab}file:templates/common/${name}\.SKILL\.md" "${targets}"
  done

  n="$(printf '%s\n' "${targets}" |
    grep -cE "^~/\.grok/(agents|personas)/|~/\.(coder|agents)/skills/(feature-implementation|skeptical-review|security-audit|bug-hunt)/SKILL\.md" || true)"
  assert_eq "the fleet family carries eighteen seed rows (six fleet agents, the advisor's documenter, three overlays, four skill pairs)" "18" "${n}"
}

@test "registration: both main.tf twins feed all thirteen keys, chomped, into the stack_fleet block" {
  # chomp, because the heredoc closes on its own line and a trailing newline in a
  # payload grows a blank line in every seeded file and drifts the marker off the
  # shape the seeder probes. In-block placement, because both byte readers credit a
  # body only by the path.module names inside it: a key moved behind a local.
  # stops being counted and the payload rides the argument unseen. Exactly once,
  # because a copy left in the coder_agent.main startup map ships the bytes twice.
  local twin block agent i key name total
  for twin in "${REPO_ROOT}/templates/workspace" "${REPO_ROOT}/templates/devcontainer"; do
    block="$(main_block "${twin}/main.tf" coder_script stack_fleet)"
    [ -n "${block}" ] || {
      printf 'FAIL: %s has no coder_script "stack_fleet" block\n' "${twin}/main.tf" >&2
      return 1; }
    assert_match "${twin}/main.tf renders the fleet family from the shared body" \
      'script = templatefile\("\$\{path\.module\}/stack-fleet\.sh\.tftpl"' "${block}"
    agent="$(main_block "${twin}/main.tf" coder_agent main)"

    for i in "${!AGENTS[@]}"; do
      name="${AGENTS[i]}"
      key="${AGENT_KEYS[i]}"
      assert_match "${twin}/main.tf chomps ${key} from its definition, inside the block" \
        "${key}[[:space:]]+=[[:space:]]+chomp\(file\(\"\\\$\{path\.module\}/${name}\.AGENT\.md\"\)\)" "${block}"
      total="$(grep -cF -- "${key}" "${twin}/main.tf" || true)"
      assert_eq "${twin}/main.tf feeds ${key} exactly once, out of the startup map" "1" "${total}"
      if printf '%s' "${agent}" | grep -Fq -- "${key}"; then
        printf 'FAIL: %s still inlines %s into coder_agent.main startup_script\n' \
          "${twin}/main.tf" "${key}" >&2
        return 1
      fi
    done

    for i in "${!PERSONAS[@]}"; do
      name="${PERSONAS[i]}"
      key="${PERSONA_KEYS[i]}"
      assert_match "${twin}/main.tf chomps ${key} from its overlay, inside the block" \
        "${key}[[:space:]]+=[[:space:]]+chomp\(file\(\"\\\$\{path\.module\}/${name}\.PERSONA\.toml\"\)\)" "${block}"
      total="$(grep -cF -- "${key}" "${twin}/main.tf" || true)"
      assert_eq "${twin}/main.tf feeds ${key} exactly once, out of the startup map" "1" "${total}"
      if printf '%s' "${agent}" | grep -Fq -- "${key}"; then
        printf 'FAIL: %s still inlines %s into coder_agent.main startup_script\n' \
          "${twin}/main.tf" "${key}" >&2
        return 1
      fi
    done

    for i in "${!SKILLS[@]}"; do
      name="${SKILLS[i]}"
      key="${SKILL_KEYS[i]}"
      assert_match "${twin}/main.tf chomps ${key} from its skill, inside the block" \
        "${key}[[:space:]]+=[[:space:]]+chomp\(file\(\"\\\$\{path\.module\}/${name}\.SKILL\.md\"\)\)" "${block}"
      total="$(grep -cF -- "${key}" "${twin}/main.tf" || true)"
      assert_eq "${twin}/main.tf feeds ${key} exactly once, out of the startup map" "1" "${total}"
      if printf '%s' "${agent}" | grep -Fq -- "${key}"; then
        printf 'FAIL: %s still inlines %s into coder_agent.main startup_script\n' \
          "${twin}/main.tf" "${key}" >&2
        return 1
      fi
    done
  done
}

@test "registration: the size guard measures all thirteen payloads inside the fleet body" {
  # The guard that keeps the escape hatch honest. startup_size.awk is what
  # scripts/push-template.sh reads to refuse an argument past MAX_ARG_STRLEN
  # before a workspace ever boots; a payload it emits no record for is a payload
  # nobody sizes, and it shows up as a workspace that fails to boot with "A startup
  # script has failed" instead of as a failed push. The fleet body inlines thirteen
  # files on top of the two families already at their own ceiling, so this is the
  # record that has to survive any later edit.
  local twin out name tab
  tab="$(printf '\t')"
  [[ -f "${SIZE_AWK}" ]] || {
    printf 'FAIL: startup_size.awk is not reachable at %s\n' "${SIZE_AWK}" >&2
    return 1; }
  for twin in "${REPO_ROOT}/templates/workspace" "${REPO_ROOT}/templates/devcontainer"; do
    out="$(awk -f "${SIZE_AWK}" "${twin}/main.tf")"
    for name in "${AGENTS[@]}"; do
      assert_match "${twin}/main.tf measures ${name} inside the fleet body" \
        "^stack-fleet\.sh\.tftpl${tab}${name}\.AGENT\.md\$" "${out}"
    done
    for name in "${PERSONAS[@]}"; do
      assert_match "${twin}/main.tf measures ${name} inside the fleet body" \
        "^stack-fleet\.sh\.tftpl${tab}${name}\.PERSONA\.toml\$" "${out}"
    done
    for name in "${SKILLS[@]}"; do
      assert_match "${twin}/main.tf measures ${name} inside the fleet body" \
        "^stack-fleet\.sh\.tftpl${tab}${name}\.SKILL\.md\$" "${out}"
    done
    # A payload this reader reports under a placeholder is one it could not name,
    # which is the same as not measuring it.
    assert_not_match "${twin}/main.tf never reports the fleet body as unmeasurable" \
      "^stack-fleet\.sh\.tftpl${tab}(HEREDOC|OTHER|CLASH)\$" "${out}"
  done
}


# ---------------------------------------------------------------------------
# The rulebook reference contract.
#
# The payloads in templates/common/ are the only text the boot ships beside the
# rulebook seed, and they inherit their two hardest invariants -- pure ASCII and
# the dotenv boundary -- by pointing into it. A numeric pointer into a document
# that grows is a rot risk, and this one had rotted: of the 21 line-number cites
# these tests replace, 16 had slid onto unrelated paragraphs, including all
# eight "write in pure ASCII" pointers, which had landed inside the Edit
# Conflict Gate. A child that follows such a pointer reads a rule about
# something else, and the invariant goes unenforced at the one place it was
# told to check it. The surviving form names a section, which a later insertion
# cannot move.
#
# These three take the whole directory rather than the thirteen files this suite
# otherwise owns: the seed is shared by both families and by the hooks, so a
# pointer is only as good as the seed section it names wherever it is written.
# A payload another suite owns can therefore redden this file, which is the
# point -- the contract is the seed's, not any one family's.
#
# Every scan here enumerates with find and -type l rather than grepping
# recursively. Under hermetic runfiles each payload is a symlink into the output
# base, and a recursive grep walks straight past every one of them: the whole
# directory then matches nothing and the test passes while checking nothing.
# ---------------------------------------------------------------------------

# CITE_DENY -- the spellings of a line-number pointer this contract refuses.
# This is a deny-list of the forms actually observed, not a proof of
# completeness: a novel prose spelling is an extension to this list, added the
# same way the two the review panel proved were added here.
CITE_DENY=(
  'GROK_BUILD_AGENTS\.md[^A-Za-z0-9]{0,4}[0-9]'
  'GROK_BUILD_AGENTS\.md[^A-Za-z0-9]{0,4}[Ll]ine[[:space:]]*[0-9]'
  'GROK_BUILD_AGENTS\.md[^A-Za-z0-9]{0,4}[Ll][0-9]'
)

@test "rulebook: no payload points into the seed by line number" {
  # The numeral is the form that rotted; naming the section is the stable one.
  # Refusing it is what stops a later edit from reintroducing a pointer that
  # reads correctly on the day it is written and wrong by the next insertion.
  # Historical task reports under .grok/plans/ keep their line numbers on
  # purpose -- they record what a commit did -- and are not payloads.
  local hits="" pattern file
  local -a files=()
  while IFS= read -r file; do
    files+=("${file}")
  done < <(find "${COMMON}" -maxdepth 1 \( -type f -o -type l \) | sort)
  # An empty scan is a silent pass, which is the failure mode this whole section
  # exists to refuse, so say what was actually looked at.
  (( ${#files[@]} > 0 )) || {
    printf 'FAIL: %s yielded no payload files, so this scan proved nothing\n' "${COMMON}" >&2
    return 1; }
  for pattern in "${CITE_DENY[@]}"; do
    hits+="$(grep -nE "${pattern}" -- "${files[@]}" 2>/dev/null || true)"
  done
  if [[ -n "${hits}" ]]; then
    printf 'FAIL: a payload cites the seed by line number; cite its section title instead:\n%s\n' \
      "${hits}" >&2
    return 1
  fi
}

@test "rulebook: every seed section a payload cites still exists" {
  # The other half of the rule above. A section title is stable only while the
  # heading is, so renaming one silently unpoints every payload that named it,
  # which is the same loss a drifted line number was.
  local seed="${COMMON}/GROK_BUILD_AGENTS.md" cited missing=0
  [[ -f "${seed}" ]] || {
    printf 'FAIL: the seed is not reachable at %s\n' "${seed}" >&2
    return 1; }
  local -a files=()
  while IFS= read -r file; do
    files+=("${file}")
  done < <(find "${COMMON}" -maxdepth 1 \( -type f -o -type l \) | sort)
  local -a cited_titles=()
  while IFS= read -r cited; do
    [[ -n "${cited}" ]] || continue
    cited_titles+=("${cited}")
  done < <(grep -hoE 'GROK_BUILD_AGENTS\.md`, *"[^"]+"' -- "${files[@]}" 2>/dev/null |
    sed -E 's/.*"([^"]+)"$/\1/' | sort -u)
  # Citing nothing is the vacuous pass this test exists to refuse.
  (( ${#cited_titles[@]} > 0 )) || {
    printf 'FAIL: no payload cites a seed section at all, so this test proves nothing\n' >&2
    return 1; }
  for cited in "${cited_titles[@]}"; do
    if ! grep -qx "# ${cited}" "${seed}"; then
      printf 'FAIL: a payload cites seed section "%s" and the seed has no "# %s" header\n' \
        "${cited}" "${cited}" >&2
      missing=1
    fi
  done
  return "${missing}"
}

@test "rulebook: the seed's roster names every agent definition that ships" {
  # The seed introduced its roster as "the six definitions those pins name"
  # while seven shipped and the config pinned all seven, so a parent choosing a
  # role from the rulebook never learned the advisor family's `documenter`
  # existed. That roster is the only place the choice gets made, so it has to
  # enumerate the payloads rather than a remembered count.
  #
  # Scoped to the roster sentence itself, not the seed and not even the whole
  # section. A wider grep is satisfied by a backticked role name anywhere it
  # happens to sit: `tester`, `reviewer`, and `security-auditor` occur in the
  # section's own role table and again under "# Delegation and verification", so
  # deleting the roster outright left those three green while the other four
  # failed. The sentence is the roster; that is what has to name them.
  local seed="${COMMON}/GROK_BUILD_AGENTS.md" file stem missing=0
  local -a stems_seen=()
  [[ -f "${seed}" ]] || {
    printf 'FAIL: the seed is not reachable at %s\n' "${seed}" >&2
    return 1; }
  local roster
  roster="$(awk '/definitions those pins/{f=1} f{print} /role on its lane/{f=0}' "${seed}")"
  [[ -n "${roster}" ]] || {
    printf 'FAIL: no roster sentence matched "definitions those pins" in %s\n' "${seed}" >&2
    return 1; }
  while IFS= read -r file; do
    stem="$(basename "${file}" .AGENT.md)"
    stems_seen+=("${stem}")
    if ! printf '%s\n' "${roster}" | grep -q "\`${stem}\`"; then
      printf 'FAIL: %s ships as a definition but the seed roster sentence never names it\n' \
        "${stem}" >&2
      missing=1
    fi
  done < <(find "${COMMON}" -maxdepth 1 -name '*.AGENT.md' | sort)
  (( ${#stems_seen[@]} >= 7 )) || {
    printf 'FAIL: only %s definitions were found under %s, so the roster check proved nothing\n' \
      "${#stems_seen[@]}" "${COMMON}" >&2
    return 1; }
  # The count word is the prose this defect actually lived in, so it is pinned
  # too rather than left for the next reader to notice out of step.
  local -a words=(zero one two three four five six seven eight nine ten eleven twelve)
  local want="${words[${#stems_seen[@]}]-}"
  [[ -n "${want}" ]] || {
    printf 'FAIL: no number word for %s definitions\n' "${#stems_seen[@]}" >&2
    return 1; }
  if ! printf '%s\n' "${roster}" | grep -qE "The ${want} definitions those pins"; then
    printf 'FAIL: %s definitions ship, but the roster does not read "The %s definitions those pins"\n' \
      "${#stems_seen[@]}" "${want}" >&2
    missing=1
  fi
  return "${missing}"
}

# Every repo document a role definition cites, each as
# "<role payload>|<doc path>|<section title>|<phrase>". The section title is the form
# this contract survives in: a numeral says where to look on the day it is written and
# a heading says where the rule lives while the document keeps growing, which is why
# the scan below refuses the numeric form outright. The phrase is a word of the very
# sentence that cites it, and it is what makes a bare heading checkable: it has to sit
# inside the named section and inside the citing paragraph, so a heading that outlives
# the rule beneath it turns this suite red instead of leaving a child to read a
# paragraph about something else.
# "Done Means" is the cached-pass sentence tester points at; "GitHub auth" and
# "Secrets, gates, and scope" are the no-token-in-a-committed-file rule in the seed and
# in the non-negotiables, both cited by the Secrets hunt; and "One front door" is the
# sole-transport sentence the Egress hunt points at.
ROLE_DOC_CITES=(
  'templates/common/tester.AGENT.md|templates/common/GROK_BUILD_AGENTS.md|Done Means|cached pass'
  'templates/common/security-auditor.AGENT.md|templates/common/GROK_BUILD_AGENTS.md|GitHub auth|token'
  'templates/common/security-auditor.AGENT.md|.grok/rules/trunk-feature-flags.md|Secrets, gates, and scope|committed file'
  'templates/common/security-auditor.AGENT.md|docs/litellm-routing.md|One front door|one base URL'
)

# The definitions this contract reads: all seven, so a numeric cite cannot arrive
# beside the set unannounced, and a payload can leave the table only by dropping its
# pointer with it.
CITED_ROLES=(architect documenter explorer implementer reviewer security-auditor tester)

# @function role_line_cites
# Print one "<role label>|<citing line>|<target>:<line>" row per repo-relative
# line-number citation in one role definition, in file order. A citation is a path
# ending in a document extension followed by a colon and digits. The text read is the
# body -- everything after the closing frontmatter fence, the same reading
# body_width_offences makes -- so frontmatter comments are not treated as prose a
# child follows, and a target rooted at ~ is skipped: that is the CLI's own guide,
# versioned outside the checkout, and it moves on its own schedule.
# Globals:
#   None
# Arguments:
#   $1 - the label to print for the payload (its repo-relative path)
#   $2 - the payload to read
# Outputs:
#   One row per citation, on stdout
# Returns:
#   0 always, so a scan that found nothing is never mistaken for a failure
role_line_cites() {
  awk -v file="${1}" '
    BEGIN { body = 0; fm = 0 }
    FNR == 1 { if ($0 ~ /^---[[:space:]]*$/) { fm = 1; next } body = 1 }
    fm && !body && /^---[[:space:]]*$/ { body = 1; next }
    body {
      rest = $0
      while (match(rest, "[~A-Za-z0-9_./-]+\\.(md|sh|py|toml|yaml|yml|bats):[0-9]+")) {
        cite = substr(rest, RSTART, RLENGTH)
        rest = substr(rest, RSTART + RLENGTH)
        if (cite ~ /^~/) { continue }
        printf "%s|%d|%s\n", file, FNR, cite
      }
    }
  ' "${2}"
}

@test "rulebook: no role definition cites a repo document by line number" {
  # The section above refuses a numeric pointer into the rulebook seed, because a
  # section title does not move and a numeral does. These payloads were the last place
  # the refused form survived: three of the four pointers this contract replaced had
  # already slid -- onto the GitHub-auth session count, onto a coverage heading, and
  # onto a flag rule about owner and expiry -- and each told a child to go read a rule
  # about something else. A numeral is also unfalsifiable until a child follows it,
  # which is the wrong place to find out. The durable form is the heading named in
  # ROLE_DOC_CITES, and the test after this one is what keeps it honest.
  local role payload row rl rrline rspec missing=0
  local -a found=()
  for role in "${CITED_ROLES[@]}"; do
    payload="$(definition_path "${role}")"
    [[ -s "${payload}" ]] || {
      printf 'FAIL: the %s definition is not reachable at %s, so this scan proved nothing\n' \
        "${role}" "${payload}" >&2
      return 1; }
    while IFS= read -r row; do
      [[ -n "${row}" ]] && found+=("${row}")
    done < <(role_line_cites "templates/common/${role}.AGENT.md" "${payload}")
  done
  if (( ${#found[@]} > 0 )); then
    for row in "${found[@]}"; do
      IFS='|' read -r rl rrline rspec <<<"${row}"
      printf 'FAIL: %s line %s cites %s by number; name the section that holds the rule\n' \
        "${rl}" "${rrline}" "${rspec}" >&2
    done
    missing=1
  fi
  return "${missing}"
}

# @function role_section_body
# Print the body of one section of a markdown document: every line after the heading
# whose text matches, up to the next heading at that heading's own level or higher, so
# the subsections beneath a "##" heading belong to it. A title the document does not
# carry prints nothing.
# Globals:
#   None
# Arguments:
#   $1 - the document to read
#   $2 - the section title, matched against the heading text exactly
# Outputs:
#   The section body, on stdout
# Returns:
#   0 always, so a scan that found nothing is never mistaken for a failure
role_section_body() {
  awk -v want="${2}" '
    BEGIN { inside = 0; keep = 0 }
    $0 ~ /^#+ / {
      level = 0; rest = $0
      while (substr(rest, 1, 1) == "#") { level++; rest = substr(rest, 2) }
      title = rest
      sub(/^[[:space:]]+/, "", title)
      sub(/[[:space:]]+$/, "", title)
      if (!inside) {
        if (title == want) { inside = 1; keep = level }
        next
      }
      if (level <= keep) { inside = 0 }
      next
    }
    inside { print }
  ' "${1}"
}

# @function citing_paragraph
# Print the whole paragraph one line of a document sits in, blank-line delimited, so a
# wrapped bullet is read as the sentence it is rather than the single line the pointer
# happened to land on.
# Globals:
#   None
# Arguments:
#   $1 - the document to read
#   $2 - the 1-based line the pointer sits on
# Outputs:
#   The paragraph, its lines joined with single spaces, on stdout
# Returns:
#   0 always
citing_paragraph() {
  awk -v n="${2}" '
    { rows[NR] = $0 }
    END {
      first = n
      last = n
      while (first > 1 && rows[first - 1] !~ /^[[:space:]]*$/) { first-- }
      while (last < NR && rows[last + 1] !~ /^[[:space:]]*$/) { last++ }
      out = ""
      for (i = first; i <= last; i++) { out = out (i > first ? " " : "") rows[i] }
      print out
    }
  ' "${1}"
}

@test "rulebook: every repo section a role definition cites still holds its rule" {
  # The other half of the contract. A heading that outlives the rule beneath it is as
  # useless as a numeral that slid, so each declared row is read three ways: the payload
  # carries the citation in its exact "<path>", "<section>" spelling, the named section
  # exists in the named document and still holds the phrase, and the phrase is a
  # sentence of the citing paragraph. A pointer that was deleted, a heading that was
  # renamed, and a rule rewritten past its phrase each fail here rather than in the
  # child's session, which is the only place they used to be found.
  local row drole ddoc dsect dphrase payload cite lineno para hit
  local -a lines=()
  (( ${#ROLE_DOC_CITES[@]} > 0 )) || {
    printf 'FAIL: ROLE_DOC_CITES is empty, so this scan proves nothing\n' >&2
    return 1; }
  for row in "${ROLE_DOC_CITES[@]}"; do
    IFS='|' read -r drole ddoc dsect dphrase <<<"${row}"
    payload="${REPO_ROOT}/${drole}"
    [[ -f "${REPO_ROOT}/${ddoc}" ]] || {
      printf 'FAIL: %s cites %s and that document is not in this suite runfiles\n' \
        "${drole}" "${ddoc}" >&2
      return 1; }
    cite="${ddoc}\`, \"${dsect}"
    # The flattened payload, so a re-wrap of the citation across two lines is never
    # mistaken for a deleted pointer.
    tr '\n' ' ' <"${payload}" | grep -qF -- "${cite}" || {
      printf 'FAIL: %s carries no (%s, "%s") citation, so its ROLE_DOC_CITES row is stale\n' \
        "${drole}" "${ddoc}" "${dsect}" >&2
      return 1; }
    lines=()
    while IFS= read -r lineno; do
      [[ -n "${lineno}" ]] && lines+=("${lineno}")
    done < <(grep -nF -- "${ddoc}" "${payload}" | cut -d: -f1)
    (( ${#lines[@]} > 0 )) || {
      printf 'FAIL: %s never names %s, so its ROLE_DOC_CITES row is stale\n' \
        "${drole}" "${ddoc}" >&2
      return 1; }
    grep -qE "^#+ ${dsect}[[:space:]]*$" -- "${REPO_ROOT}/${ddoc}" || {
      printf 'FAIL: %s cites %s section "%s" and that document has no such heading\n' \
        "${drole}" "${ddoc}" "${dsect}" >&2
      return 1; }
    role_section_body "${REPO_ROOT}/${ddoc}" "${dsect}" |
      grep -qiF -- "${dphrase}" || {
      printf 'FAIL: the phrase "%s" is no longer in %s section "%s", so the pointer points at a heading and nothing else\n' \
        "${dphrase}" "${ddoc}" "${dsect}" >&2
      return 1; }
    hit=0
    for lineno in "${lines[@]}"; do
      para="$(citing_paragraph "${payload}" "${lineno}")"
      if printf '%s' "${para}" | grep -qiF -- "${dphrase}"; then
        hit=1
      fi
    done
    (( hit == 1 )) || {
      printf 'FAIL: the phrase "%s" pinned to %s is no sentence of any paragraph of %s that names it, so it pins nothing\n' \
        "${dphrase}" "${ddoc}" "${drole}" >&2
      return 1; }
  done
}

# ---------------------------------------------------------------------------
# The routing-wording contract.
#
# A subagent's lane is decided by the `subagent_type` value its spawn passes:
# [subagents.models] in the rendered ~/.grok/config.toml is matched on that value
# alone, so a seeded instruction that asks for a child and names no type lands that
# child on `general-purpose` and on whatever the operators pinned that key to -- not
# on the lane the sentence meant. Five seeds carried such an instruction and four
# more said the child rides "the parent's own lane", which is true only while that
# key happens to hold the parent's model; the operators pin it with its own
# variable. The three scans below are what keeps that wording from coming back: a
# dispatch instruction that names no type, a `subagent_type` value that is a
# built-in type name rather than one of the seven seeded definitions, and the
# retired attribution used as the destination of an unnamed spawn.
#
# GROK_BUILD_AGENTS.md is out of both globs and named into all three scans by hand.
# The rulebook is the prose a reader follows most, so the type enum, the retired
# attribution and the dispatch orders are refused there too; the rulebook scans at
# the foot of this suite read it for its citations and its roster enumeration, never
# for its routing wording, which is what left it unguarded. The dispatch scan spares
# eight sentences of it, and spares them by the book rather than by the sentence:
# RULEBOOK_SPAWN_RULE below is the one line that tells the reader to name a type on
# every spawn, so an order inside the book routes without repeating the parameter --
# and the two tests that own that exemption turn the suite red the moment the book
# stops stating the rule.
# ---------------------------------------------------------------------------

# The seven seeded definitions, which are the only legal `subagent_type` values.
# There is no `explore`, `plan` or `general-purpose` definition to pin: those are
# built-in type names, and the third is what an unnamed spawn falls back to.
SEEDED_TYPES=(explorer architect implementer documenter tester reviewer security-auditor)

# The book-level routing rule, stated once in the rulebook for the whole book rather
# than per sentence: it is the sentence that makes an order like "Spawn a wave's
# children in one turn." route a child, because the book has already told the reader
# to name a type on every spawn. unnamed_dispatch_offences grants the rulebook its
# exemption only on a book that states this rule as one of its own instruction units
# (seed_states_spawn_rule), so a future edit that deletes it, or leaves it behind as
# a string quoted inside some other sentence, turns the eight dispatch orders of the
# book back into offences -- which the suite asserts rather than hopes. Matched as an
# ERE anchored to the head of a unit, so the rule survives a rewording that keeps
# "Every spawn ... names `subagent_type`" as its own instruction and dies on one that
# drops either half or buries it inside a longer sentence.
RULEBOOK_SPAWN_RULE='Every spawn[^.]*names `subagent_type`'

# @function seed_instruction_units
# Print the instruction units of one seeded payload, one per line, as
# "<file>:<line>\t<sentence>". A payload whose very first line is a bare --- opens
# frontmatter -- the CLI's own metadata, not prose a reader follows -- and the text
# after its closer is the body, the same reading body_width_offences makes. The body
# is then cut into instructions: a blank line, a heading, a list item, a table row, a
# quote or a fence opens a new unit, a line that ends the sentence it wrapped does
# too, and a joined unit splits again at every ". ", "! " or "? ", so one instruction
# is one sentence. The sentence is the unit the routing contract is written in: a
# type named in one sentence routes no child another sentence asked for.
# Globals:
#   None
# Arguments:
#   $1 - the payload to read
# Outputs:
#   One "<file>:<line>\t<sentence>" line per instruction, on stdout
# Returns:
#   0 always, so a payload that holds no instruction is never read as a failure
seed_instruction_units() {
  awk -v file="${1}" '
    function sentence(text, base,   k, ln) {
      if (text == "") return
      ln = flines[1]
      for (k = 1; k <= nl; k++)
        if (lstart[k] <= base) ln = flines[k]
      printf "%s:%d\t%s\n", file, ln, text
    }
    function flush(   rest, base, cut, c, p, skip, piece) {
      if (buf == "") return
      rest = buf
      base = 1
      while (length(rest) > 0) {
        # The earliest ". ", "! " or "? " ends the sentence. index, not match, so
        # nothing here disturbs the RSTART a caller reads back.
        cut = 0
        for (c = 1; c <= 3; c++) {
          p = index(rest, substr(".!?", c, 1) " ")
          if (p > 0 && (cut == 0 || p < cut)) cut = p
        }
        if (cut == 0) {
          sentence(rest, base)
          break
        }
        piece = substr(rest, 1, cut)
        sentence(piece, base)
        skip = cut + 1
        while (substr(rest, skip + 1, 1) == " ") skip++
        base += skip
        rest = substr(rest, skip + 1)
      }
      buf = ""
      nl = 0
    }
    BEGIN { fm = 0; body = 0; buf = ""; nl = 0 }
    FNR == 1 { if ($0 ~ /^---[[:space:]]*$/) { fm = 1; next } body = 1 }
    fm && !body && /^---[[:space:]]*$/ { body = 1; next }
    !body { next }
    /^[[:space:]]*$/ { flush(); next }
    /^[[:space:]]*([-*][[:space:]]|#+|```|\||>)/ { flush() }
    {
      line = $0
      sub(/^[[:space:]]*[-*][[:space:]]+/, "", line)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
      if (line == "") next
      if (buf == "") { buf = line; nl = 1; lstart[1] = 1; flines[1] = FNR }
      else { nl++; lstart[nl] = length(buf) + 2; flines[nl] = FNR; buf = buf " " line }
      if (line ~ /[.?!:]$/) flush()
    }
    END { flush() }
  ' "${1}"
}

# @function seed_states_spawn_rule
# Say whether a payload states the book-level every-spawn rule as one of its own
# instructions. The match has to sit at the head of a unit the file's own
# seed_instruction_units pass cut out of the body -- the cutter strips a leading "- "
# or "* " and the anchor tolerates one all the same -- because the exemption is a
# standing rule the book states, not a string that happens to appear in it. A book
# that only quotes the rule to disown it, as `Never write "Every spawn names
# `subagent_type`" as a bare instruction; it means nothing on its own`, states no
# rule and keeps no exemption.
#
# Position is deliberately not checked: the rule routes the whole book, the reader
# looks it up rather than reading top to bottom, and as shipped the book states it at
# templates/common/GROK_BUILD_AGENTS.md:192 with six of the eight dispatch orders
# above it (18, 63, 77, 163, 177, 181), so requiring the rule to precede the orders
# would refuse the book as it ships. The whole-body reading is kept, and the repeal
# is what the anchor refuses; the moved-below case is asserted to stay exempt.
# Globals:
#   RULEBOOK_SPAWN_RULE
# Arguments:
#   $1 - the payload to read
# Outputs:
#   None
# Returns:
#   0 when an instruction unit opens with the rule, 1 when none does
seed_states_spawn_rule() {
  seed_instruction_units "${1}" |
    awk -F'\t' -v re="^([-*] )?${RULEBOOK_SPAWN_RULE}" '
      { if ($2 ~ re) { found = 1; exit } }
      END { exit !found }
    '
}

# @function unnamed_dispatch_offences
# Print one "<file>:<line>\t<instruction>" line per instruction of a payload that
# orders the reader to put a child on a lane while naming no `subagent_type` in that
# same instruction. The dispatch verb set is narrow and closed -- spawn, dispatch,
# delegate, send, fan out, in the imperative or third-person forms -- and it has to
# be a verb: the word ends there (so `spawner` and `dispatchable` are not verbs), it
# is not inside a code span (so the plan key `spawns:` is not one), it is not one
# member of a comma series ("you decompose, dispatch, merge, and verify"), and no
# subordinator opens its clause ("before you dispatch a mapper child" presumes the
# dispatch rather than ordering it). The verb has to govern a child noun -- child,
# children, mapper, mappers, wave, waves -- within 44 characters of itself, in the
# same clause, with no coordinator or subject between, which is what tells an order
# to run mappers from a sentence that merely reports what a spawn does. Two
# exemptions close it: the instruction names `subagent_type`, which is the thing
# asked for, and the sentence states permission rather than an order ("A depth-1
# child may spawn `spawn_subagent` for read-only mappers only"), the capability form
# every spawner body opens with.
#
# A third exemption belongs to a whole file rather than to one sentence, and only
# the caller may ask for it by passing "rulebook": the seeded rulebook orders waves
# in eight sentences that name no type, and they route by the book-level rule at
# RULEBOOK_SPAWN_RULE, which tells the reader to name a type on every spawn. The
# caller's word does not grant it -- the payload has to carry the rulebook's own name
# AND state that rule as one of its own instruction units, which is what
# seed_states_spawn_rule asks -- so a copy that lost the line, or kept it only as a
# string quoted inside some other sentence, is scanned like any other seed, and no
# skill can claim the book's latitude by asking for it.
# Globals:
#   RULEBOOK_SPAWN_RULE (read by seed_states_spawn_rule)
# Arguments:
#   $1 - the payload to read
#   $2 - optional; "rulebook" to read $1 as the seeded rulebook, "seed" (the default)
#        to read it as an ordinary payload with no book-level exemption
# Outputs:
#   One offence line per unnamed dispatch instruction, on stdout
# Returns:
#   0 always, so a scan that found nothing is never mistaken for a failure
unnamed_dispatch_offences() {
  local payload="${1}" as="${2:-seed}" exempt=0
  if [[ "${as}" == "rulebook" && "${payload}" == */GROK_BUILD_AGENTS.md ]] &&
    seed_states_spawn_rule "${payload}"; then
    exempt=1
  fi
  seed_instruction_units "${payload}" | awk -F'\t' -v exempt="${exempt}" '
    BEGIN {
      verbs = "spawn|spawns|spawned|spawning|dispatch|dispatches|dispatched|" \
        "dispatching|delegate|delegates|delegated|delegating|send|sends|sending|fan out|fans out"
      nouns = "children|child|mappers|mapper|waves|wave"
      stop_words = "and but that which who it this there so is was were because"
      subord = "^(before|after|when|whenever|while|if|unless|that|which|who|since|" \
        "so|because|once|as)[^a-z]"
      window = 44
      capwindow = 30
    }
    function mask(text,   out, i, ch, incode) {
      out = ""
      incode = 0
      for (i = 1; i <= length(text); i++) {
        ch = substr(text, i, 1)
        if (ch == "`") { incode = !incode; out = out " "; continue }
        out = out (incode ? " " : ch)
      }
      return out
    }
    function clause_head(text, vpos,   t, i, ch, start) {
      t = substr(text, 1, vpos - 1)
      start = 0
      for (i = length(t); i >= 1; i--) {
        ch = substr(t, i, 1)
        if (ch == "," || ch == ";" || ch == ":") { start = i; break }
      }
      return substr(text, start + 1, 24)
    }
    function governed(mid,   w, n) {
      n = split(stop_words, stop, " ")
      for (w = 1; w <= n; w++)
        if (index(mid, " " stop[w] " ") > 0) return 0
      return 1
    }
    {
      instruction = $2
      low = mask(tolower(instruction))
      rest = low
      off = 1
      hit = 0
      while (match(rest, verbs)) {
        vpos = off + RSTART - 1
        vlen = RLENGTH
        vend = vpos + vlen
        off = vend
        rest = substr(low, off)
        # A verb that runs on into a letter is a noun (`spawner`, `dispatchable`),
        # and a verb followed by a comma is one member of a series, not an order.
        if (substr(low, vend, 1) ~ /[a-z,]/) continue
        win = substr(low, vpos, window + 8)
        cut = 0
        for (c = 1; c <= 5; c++) {
          p = index(win, substr(".!?:;", c, 1))
          if (p > 0 && (cut == 0 || p < cut)) cut = p
        }
        if (cut == 0) cut = length(win) + 1
        npos = 0
        if (match(substr(win, 1, cut - 1), nouns)) npos = RSTART
        if (npos < 1 || npos > window) continue
        if (!governed(substr(win, vlen + 1, npos - vlen - 1))) continue
        # "before you dispatch a mapper child" presumes the dispatch rather than
        # ordering it: a clause a subordinator opens is a report, not an order.
        if (clause_head(low, vpos) ~ subord) continue
        hit = 1
        break
      }
      if (!hit) next
      # The book routes its own orders: found, then spared, by the book-level rule.
      if (exempt == 1) next
      if (instruction ~ /subagent_type/) next
      low = tolower(instruction)
      if (match(low, /(^|[^a-z])(may|can|cannot|could|might)[^a-z]/)) {
        cap = RSTART
        if (match(substr(low, cap), /spawn/) && RSTART <= capwindow) next
      }
      printf "%s\t%s\n", $1, instruction
    }
  '
}

# @function spawn_type_offences
# Print one "<file>:<line>\t<instruction>" line per instruction of a payload that
# gives `subagent_type` a value outside the seven seeded definitions. Only an
# assignment counts: the parameter name has to be followed by a colon or an equals
# sign and then the value, so the prose that discusses the `subagent_type` key, or
# the ez-micro-plan checker that still accepts the built-ins as a plan `role:`, is
# not a value and is not refused. A value is legal when it names one of the seven
# definitions and nothing else; `explore`, `plan` and `general-purpose` are built-in
# type names with no definition behind them, and a spawn that passes one is matched
# against no pin.
# Globals:
#   SEEDED_TYPES
# Arguments:
#   $1 - the payload to read
# Outputs:
#   One offence line per value that names no seeded definition, on stdout
# Returns:
#   0 always, so a scan that found nothing is never mistaken for a failure
spawn_type_offences() {
  local names
  names="$(printf '%s\n' "${SEEDED_TYPES[@]}")"
  seed_instruction_units "${1}" |
    awk -F'\t' -v legal="${names}" '
      BEGIN { n = split(legal, names, "\n") }
      function seeded(value,   i) {
        for (i = 1; i <= n; i++)
          if (names[i] == value) return 1
        return 0
      }
      {
        low = tolower($2)
        rest = low
        off = 1
        while (match(rest, /subagent_type/)) {
          vpos = off + RSTART - 1
          vlen = RLENGTH
          tail = substr(low, vpos + vlen, 40)
          i = 1
          ch = substr(tail, 1, 1)
          assigns = 0
          while (ch == " " || ch == ":" || ch == "=" || ch == "`" || ch == "\"" || ch == "\047") {
            if (ch == ":" || ch == "=") assigns = 1
            i++
            ch = substr(tail, i, 1)
          }
          value = ""
          while (ch ~ /[a-z-]/) {
            value = value ch
            i++
            ch = substr(tail, i, 1)
          }
          if (assigns && value != "" && !seeded(value)) {
            printf "%s\t%s\n", $1, $2
            break
          }
          off = vpos + 13
          rest = substr(low, off)
        }
      }
    '
}

# @function parent_lane_offences
# Print one "<file>:<line>\t<instruction>" line per instruction that puts an unnamed
# spawn on "the parent's own lane" (or "the parent's lane") without also naming the
# key whose pin actually routes it. That attribution is only true while
# `general-purpose` happens to hold the parent's model, and the operators pin it with
# its own variable, so the sentence hides where a lost type really sends the child.
# The correct statement -- the one every seed now carries -- names that key and its
# pin, so an instruction that does both is not refused.
# Globals:
#   None
# Arguments:
#   $1 - the payload to read
# Outputs:
#   One offence line per retired attribution that names no pin, on stdout
# Returns:
#   0 always, so a scan that found nothing is never mistaken for a failure
parent_lane_offences() {
  seed_instruction_units "${1}" | awk -F'\t' '
    {
      low = tolower($2)
      if (low !~ /parent.s own lane/ && low !~ /parent.s lane/) next
      if (low ~ /general-purpose/ && low ~ /pin/) next
      printf "%s\t%s\n", $1, $2
    }
  '
}

# @function seed_prose_planted
# Prove one prose scan bites, or spares, on a sentence planted into a copy. Copy
# <file> to scratch, require the copy reads clean before anything is planted -- a
# copy that already offended is refused for a reason this function did not create --
# then append <plant> as the copy's own last sentence and run <scan> again. "refused"
# asks for the plant to come back by path and line; "clean" asks for the copy to stay
# silent, which is the half that keeps a scan from passing by refusing everything.
# Globals:
#   None
# Arguments:
#   $1 - the scan function to run
#   $2 - the payload to copy into scratch
#   $3 - the sentence to plant
#   $4 - refused or clean
#   $5 - optional; the role handed to <scan>, so a scan that reads its payload as the
#        rulebook reads the copy as one too
# Outputs:
#   One line per broken side, on stderr
# Returns:
#   0 when the copy behaved as asked, 1 otherwise
seed_prose_planted() {
  local scan="${1}" file="${2}" plant="${3}" expect="${4}" as="${5:-}"
  local scratch probe hits last want
  local -a role=()
  [[ -n "${as}" ]] && role=("${as}")
  [[ -f "${file}" ]] || {
    printf 'FAIL: no payload to copy for the %s probe at %s\n' "${scan}" "${file}" >&2
    return 1; }
  scratch="$(mktemp -d "${BATS_TEST_TMPDIR}/seed-prose.XXXXXX")"
  # The copy keeps its source's file name: a scan that decides it is reading the
  # rulebook from that name would otherwise scan the copy as an ordinary seed.
  probe="${scratch}/${file##*/}"
  cp "${file}" "${probe}"
  # A payload with no final newline would weld the plant onto its own last sentence
  # and move the finding off the line this function has to name.
  [[ -z "$(tail -c 1 "${probe}")" ]] || printf '\n' >>"${probe}"
  hits="$("${scan}" "${probe}" ${role[@]+"${role[@]}"})"
  [[ -z "${hits}" ]] || {
    printf 'FAIL: %s was refused by %s before anything was planted, so the finding is the payload and not the plant: %s\n' \
      "${file}" "${scan}" "${hits}" >&2
    return 1; }
  printf '\n%s\n' "${plant}" >>"${probe}"
  hits="$("${scan}" "${probe}" ${role[@]+"${role[@]}"})"
  if [[ "${expect}" == "refused" ]]; then
    last="$(wc -l <"${probe}")"
    last="${last//[[:space:]]/}"
    want="${probe}:${last}"$'\t'
    [[ "${hits}" == "${want}"* && "${hits}" == *"${plant}"* ]] || {
      printf 'FAIL: the plant in a copy of %s was not refused by %s with its path and line: %s\n' \
        "${file}" "${scan}" "${hits}" >&2
      return 1; }
  else
    [[ -z "${hits}" ]] || {
      printf 'FAIL: the legal plant in a copy of %s was refused by %s: %s\n' \
        "${file}" "${scan}" "${hits}" >&2
      return 1; }
  fi
}

@test "seed prose: every dispatch instruction names the type on the same instruction" {
  # The five seeds this scan exists for told the reader to "spawn one child per
  # hypothesis" and left the role to the prompt text, which is no routing at all:
  # the child is a `general-purpose` one and the pin on that key decides its lane.
  # Naming the value on the instruction that asks for the child is the whole fix, so
  # that is the only thing asked here -- and the capability sentence every spawner
  # body opens with stays legal, because it states what a child may do rather than
  # ordering a wave. The rulebook is in the set now, read as the book: its eight
  # dispatch orders are genuine and route by the book-level rule the scan checks for,
  # so a book that stopped stating that rule answers here with all eight.
  local f hits all="" role
  local n_agent=0 n_skill=0 n_rulebook=0
  for f in "${COMMON}"/*.AGENT.md "${COMMON}"/*.SKILL.md "${COMMON}/GROK_BUILD_AGENTS.md"; do
    [[ -e "${f}" ]] || continue
    role="seed"
    case "${f}" in
      "${COMMON}/GROK_BUILD_AGENTS.md")
        n_rulebook=$((n_rulebook + 1))
        role="rulebook"
        ;;
      "${COMMON}"/*.AGENT.md) n_agent=$((n_agent + 1)) ;;
      "${COMMON}"/*.SKILL.md) n_skill=$((n_skill + 1)) ;;
    esac
    hits="$(unnamed_dispatch_offences "${f}" "${role}")"
    [[ -z "${hits}" ]] || all+="${hits}"$'\n'
  done
  # All three kinds answer for themselves: a tree that shipped the definitions and
  # lost every skill, or a set that quietly dropped the book, would leave this scan
  # reading exactly as green as the wide one.
  ((n_agent > 0 && n_skill > 0 && n_rulebook > 0)) || {
    printf 'FAIL: %s held AGENT.md=%s SKILL.md=%s rulebook=%s, so this scan would be vacuous\n' \
      "${COMMON}" "${n_agent}" "${n_skill}" "${n_rulebook}" >&2
    return 1; }
  [[ -z "${all}" ]] || {
    printf 'FAIL: a seeded instruction asks for a child and names no subagent_type on the same instruction:\n%s' \
      "${all}" >&2
    return 1; }
}

@test "seed prose: the dispatch scan bites on an order and spares the capability line" {
  # The two sides of the claim above, on copies. The order form is the sentence the
  # fix commits removed; the capability form is the one the same bodies still open
  # with, and a scan that refused it would be answered by deleting the scan.
  local payload="${COMMON}/skeptical-review.SKILL.md"
  seed_prose_planted unnamed_dispatch_offences "${payload}" \
    'Then spawn one child per hypothesis, each with its own question.' refused || return 1
  seed_prose_planted unnamed_dispatch_offences "${payload}" \
    'Spawn one read-only child per area and take back path:line for each.' refused || return 1
  seed_prose_planted unnamed_dispatch_offences "${payload}" \
    'A depth-1 child may spawn `spawn_subagent` for read-only mappers only, and only when it ships no file of its own.' clean || return 1
  seed_prose_planted unnamed_dispatch_offences "${payload}" \
    'A session shows that it spawned and never how many children went out at once.' clean || return 1
}

@test "seed prose: no seed hands subagent_type a value with no definition behind it" {
  # The enum the spawn tool takes is exactly the seven seeded definitions, and
  # [subagents.models] is matched on that value alone. `explore`, `plan` and
  # `general-purpose` are built-in type names with no seeded body to pin, so a seed
  # that hands the parameter one teaches a wave that rides no lane anyone set --
  # which is what one of them said, as `subagent_type: "explore"`, until recently.
  # The rulebook is in this set as well: it is the file the reader of a spawn
  # instruction actually follows, and it sat outside the globs.
  local f hits all=""
  local n_agent=0 n_skill=0 n_rulebook=0
  for f in "${COMMON}"/*.AGENT.md "${COMMON}"/*.SKILL.md "${COMMON}/GROK_BUILD_AGENTS.md"; do
    [[ -e "${f}" ]] || continue
    if [[ "${f}" == *.AGENT.md ]]; then
      n_agent=$((n_agent + 1))
    elif [[ "${f}" == *.SKILL.md ]]; then
      n_skill=$((n_skill + 1))
    else
      n_rulebook=$((n_rulebook + 1))
    fi
    hits="$(spawn_type_offences "${f}")"
    [[ -z "${hits}" ]] || all+="${hits}"$'\n'
  done
  ((n_agent > 0 && n_skill > 0 && n_rulebook > 0)) || {
    printf 'FAIL: %s held AGENT.md=%s SKILL.md=%s rulebook=%s, so this scan would be vacuous\n' \
      "${COMMON}" "${n_agent}" "${n_skill}" "${n_rulebook}" >&2
    return 1; }
  [[ -z "${all}" ]] || {
    printf 'FAIL: a seed gives subagent_type a value that names none of the seven definitions (%s):\n%s' \
      "${SEEDED_TYPES[*]}" "${all}" >&2
    return 1; }
}

@test "seed prose: the type scan bites on each built-in name and spares the seven" {
  # The three built-ins are refused wherever they sit as a value, and every legal
  # value is clean on the same copy -- a scan that refused them all would pass the
  # first half while teaching nobody the enum.
  local payload="${COMMON}/skeptical-review.SKILL.md" built
  for built in explore plan general-purpose; do
    seed_prose_planted spawn_type_offences "${payload}" \
      "Dispatch it with \`subagent_type: \"${built}\"\`." refused || return 1
  done
  for built in "${SEEDED_TYPES[@]}"; do
    seed_prose_planted spawn_type_offences "${payload}" \
      "Dispatch it with \`subagent_type: \"${built}\"\`." clean || return 1
  done
  seed_prose_planted spawn_type_offences "${payload}" \
    'Name `subagent_type` on every spawn, and the `subagent_type` key is what the pin matches.' clean || return 1
}

@test "seed prose: no seed sends an unnamed spawn to the parent's own lane" {
  # Four seeds said an unnamed spawn rides "the parent's own lane", which is true
  # only while `general-purpose` happens to hold the parent's model; the operators
  # pin that key with its own variable, so the sentence named the wrong destination
  # for the one failure the whole contract exists to prevent. The correct statement
  # names that key's pin, so an instruction that does both reads clean. The rulebook
  # is in this set too -- it is where an unnamed spawn is described most often.
  local f hits all=""
  local n_agent=0 n_skill=0 n_rulebook=0
  for f in "${COMMON}"/*.AGENT.md "${COMMON}"/*.SKILL.md "${COMMON}/GROK_BUILD_AGENTS.md"; do
    [[ -e "${f}" ]] || continue
    if [[ "${f}" == *.AGENT.md ]]; then
      n_agent=$((n_agent + 1))
    elif [[ "${f}" == *.SKILL.md ]]; then
      n_skill=$((n_skill + 1))
    else
      n_rulebook=$((n_rulebook + 1))
    fi
    hits="$(parent_lane_offences "${f}")"
    [[ -z "${hits}" ]] || all+="${hits}"$'\n'
  done
  ((n_agent > 0 && n_skill > 0 && n_rulebook > 0)) || {
    printf 'FAIL: %s held AGENT.md=%s SKILL.md=%s rulebook=%s, so this scan would be vacuous\n' \
      "${COMMON}" "${n_agent}" "${n_skill}" "${n_rulebook}" >&2
    return 1; }
  [[ -z "${all}" ]] || {
    printf 'FAIL: a seed sends an unnamed spawn to the parent'"'"'s own lane and names no pin that routes it:\n%s' \
      "${all}" >&2
    return 1; }
}

@test "seed prose: the lane scan bites on the retired attribution and spares the pin" {
  # The retired sentence, planted on a copy, has to come back with its path and
  # line; the corrected one, which names the key and its pin, has to stay silent.
  # Without the second half the first is satisfied by a scan that refuses the word
  # "parent" outright.
  local payload="${COMMON}/skeptical-review.SKILL.md"
  seed_prose_planted parent_lane_offences "${payload}" \
    'An unnamed spawn lands a `general-purpose` child on the parent'"'"'s own lane.' refused || return 1
  seed_prose_planted parent_lane_offences "${payload}" \
    'A wave that names none is a wave of `general-purpose` children queued behind the parent'"'"'s lane.' refused || return 1
  seed_prose_planted parent_lane_offences "${payload}" \
    'An unnamed spawn lands a `general-purpose` child on that key'"'"'s own pin.' clean || return 1
}

@test "seed prose: the type scan bites on an illegal value planted into the rulebook" {
  # The rulebook sat outside both globs, so `subagent_type: "explore"` written into
  # the file a reader follows most was read by no scan at all -- the suite stayed
  # green while the scan run over that same file named the line. Planting into a
  # copy is what proves the file is in the set now: the copy has to come back clean
  # first, then refuse the plant with its path and line.
  local rulebook="${COMMON}/GROK_BUILD_AGENTS.md"
  seed_prose_planted spawn_type_offences "${rulebook}" \
    'Dispatch it with `subagent_type: "explore"`.' refused || return 1
  seed_prose_planted spawn_type_offences "${rulebook}" \
    'Dispatch it with `subagent_type: "general-purpose"`.' refused || return 1
}

@test "seed prose: the lane scan bites on the retired attribution planted into the rulebook" {
  # The same hole on the other widened scan: the retired attribution is the wording
  # the rulebook has the most room to re-adopt, because it is where the unnamed spawn
  # is explained at length. It has to come back red from a copy of that file.
  local rulebook="${COMMON}/GROK_BUILD_AGENTS.md"
  seed_prose_planted parent_lane_offences "${rulebook}" \
    'An unnamed spawn lands a `general-purpose` child on the parent'"'"'s own lane.' refused || return 1
  seed_prose_planted parent_lane_offences "${rulebook}" \
    'A child that named no type rides the parent'"'"'s lane.' refused || return 1
}

@test "seed prose: the rulebook reads clean under all three widened scans" {
  # Widening three scans onto a file nobody scanned before is a claim about that
  # file, and this is the claim: as shipped it offends none of them -- the dispatch
  # scan included, which reads the book under its book-level exemption. The legal
  # form of each plant stays silent on a copy too, so no scan is passing the test
  # above by refusing anything that mentions a type or a parent.
  local rulebook="${COMMON}/GROK_BUILD_AGENTS.md" hits
  [[ -f "${rulebook}" ]] || {
    printf 'FAIL: no rulebook at %s to scan\n' "${rulebook}" >&2
    return 1; }
  hits="$(unnamed_dispatch_offences "${rulebook}" rulebook)"
  [[ -z "${hits}" ]] || {
    printf 'FAIL: the rulebook'"'"'s dispatch orders do not read clean under the book-level exemption:\n%s' \
      "${hits}" >&2
    return 1; }
  hits="$(spawn_type_offences "${rulebook}")"
  [[ -z "${hits}" ]] || {
    printf 'FAIL: the rulebook gives subagent_type a value that names none of the seven definitions (%s):\n%s' \
      "${SEEDED_TYPES[*]}" "${hits}" >&2
    return 1; }
  hits="$(parent_lane_offences "${rulebook}")"
  [[ -z "${hits}" ]] || {
    printf 'FAIL: the rulebook sends an unnamed spawn to the parent'"'"'s own lane and names no pin that routes it:\n%s' \
      "${hits}" >&2
    return 1; }
  seed_prose_planted spawn_type_offences "${rulebook}" \
    'Dispatch it with `subagent_type: "implementer"`.' clean || return 1
  seed_prose_planted parent_lane_offences "${rulebook}" \
    'An unnamed spawn lands a `general-purpose` child on that key'"'"'s own pin.' clean || return 1
}

@test "seed prose: the dispatch scan spares the same order in a copy of the rulebook" {
  # The book's half of the exemption, on a copy. Both sentences are orders this scan
  # refuses out of a skill -- the first is the one the fix commits removed from the
  # five seeds, and it still comes back red from skeptical-review.SKILL.md above --
  # and both stay silent in a copy of the rulebook, which has told the reader once
  # and for all to name a type on every spawn. The latitude is the book's and not the
  # copy's: that same copy read as an ordinary seed answers for its own plant.
  local rulebook="${COMMON}/GROK_BUILD_AGENTS.md"
  local scratch probe last hits plant
  seed_prose_planted unnamed_dispatch_offences "${rulebook}" \
    'Then spawn one child per hypothesis, each with its own question.' clean rulebook || return 1
  seed_prose_planted unnamed_dispatch_offences "${rulebook}" \
    'Dispatch one mapper child per open question.' clean rulebook || return 1
  scratch="$(mktemp -d "${BATS_TEST_TMPDIR}/rulebook-as-seed.XXXXXX")"
  probe="${scratch}/${rulebook##*/}"
  cp "${rulebook}" "${probe}"
  [[ -z "$(tail -c 1 "${probe}")" ]] || printf '\n' >>"${probe}"
  plant='Then spawn one child per hypothesis, each with its own question.'
  printf '\n%s\n' "${plant}" >>"${probe}"
  last="$(wc -l <"${probe}")"
  last="${last//[[:space:]]/}"
  hits="$(unnamed_dispatch_offences "${probe}" seed)"
  [[ "${hits}" == *$'\n'"${probe}:${last}"$'\t'* ]] || {
    printf 'FAIL: the same copy read as an ordinary seed did not answer for its own plant at %s:%s, so the latitude is the file'"'"'s and not the book'"'"'s: %s\n' \
      "${probe}" "${last}" "${hits}" >&2
    return 1; }
}

@test "seed prose: the rulebook's dispatch exemption rests on its book-level every-spawn rule" {
  # The exemption above is worth nothing unless it can be lost. As shipped the
  # exempted reading of the book is silent and the unexempted reading is not -- that
  # is what makes the eight orders the exemption's, and not the scan simply finding
  # nothing. Delete the one line that states the rule from a copy and the exempted
  # reading becomes the unexempted one, sentence for sentence, and a nameless order
  # planted into that copy comes back by path and line the way it does from a seed.
  local rulebook="${COMMON}/GROK_BUILD_AGENTS.md"
  local scratch stripped spared bare stripped_hits kept plant want last
  local bare_instructions stripped_instructions
  [[ -f "${rulebook}" ]] || {
    printf 'FAIL: no rulebook at %s to scan\n' "${rulebook}" >&2
    return 1; }
  spared="$(unnamed_dispatch_offences "${rulebook}" rulebook)"
  [[ -z "${spared}" ]] || {
    printf 'FAIL: the rulebook asks for a child and names no subagent_type with its book-level rule in place:\n%s' \
      "${spared}" >&2
    return 1; }
  # The counter this test would rather not need: a book with no dispatch order to
  # spare makes the equality below true for the wrong reason.
  bare="$(unnamed_dispatch_offences "${rulebook}" seed)"
  [[ -n "${bare}" ]] || {
    printf 'FAIL: the rulebook holds no unnamed dispatch order under the unexempted reading, so the exemption below spares nothing and proves nothing\n' >&2
    return 1; }
  kept="$(grep -cE -- "${RULEBOOK_SPAWN_RULE}" "${rulebook}" || true)"
  ((kept == 1)) || {
    printf 'FAIL: %s states the book-level every-spawn rule (%s) %s times, not once, so this test cannot delete it cleanly\n' \
      "${rulebook}" "${RULEBOOK_SPAWN_RULE}" "${kept}" >&2
    return 1; }
  scratch="$(mktemp -d "${BATS_TEST_TMPDIR}/rulebook-rule.XXXXXX")"
  stripped="${scratch}/${rulebook##*/}"
  grep -vE -- "${RULEBOOK_SPAWN_RULE}" "${rulebook}" >"${stripped}"
  kept="$(grep -cE -- "${RULEBOOK_SPAWN_RULE}" "${stripped}" || true)"
  ((kept == 0)) || {
    printf 'FAIL: the book-level every-spawn rule survived the strip in %s\n' "${stripped}" >&2
    return 1; }
  stripped_hits="$(unnamed_dispatch_offences "${stripped}" rulebook)"
  bare_instructions="$(printf '%s\n' "${bare}" | cut -f2-)"
  stripped_instructions="$(printf '%s\n' "${stripped_hits}" | cut -f2-)"
  [[ "${stripped_instructions}" == "${bare_instructions}" ]] || {
    printf 'FAIL: deleting the book-level rule did not reinstate exactly the orders it spares.\nwith the rule:\n%s\nwithout it:\n%s\n' \
      "${bare}" "${stripped_hits}" >&2
    return 1; }
  plant='Spawn a wave'"'"'s children in one turn.'
  [[ -z "$(tail -c 1 "${stripped}")" ]] || printf '\n' >>"${stripped}"
  printf '\n%s\n' "${plant}" >>"${stripped}"
  last="$(wc -l <"${stripped}")"
  last="${last//[[:space:]]/}"
  want="${stripped}:${last}"$'\t'"${plant}"
  stripped_hits="$(unnamed_dispatch_offences "${stripped}" rulebook)"
  [[ "${stripped_hits}" == *"${want}"* ]] || {
    printf 'FAIL: a nameless order planted into a copy of the rulebook that lost its book-level rule was not refused by path and line: %s\n' \
      "${stripped_hits}" >&2
    return 1; }
}

@test "seed prose: a rulebook that only quotes the every-spawn rule keeps no exemption" {
  # The exemption is a rule the book states, not a string the book happens to carry.
  # Take the one line that states it out of a copy and put a sentence back that names
  # the rule only to disown it: the copy still contains the rule as a substring, so a
  # scan that read the exemption that way goes on sparing all eight nameless orders.
  # The copy has to answer for them instead, order for order, exactly as the copy with
  # nothing in the rule's place does.
  local rulebook="${COMMON}/GROK_BUILD_AGENTS.md"
  local scratch repealed plant kept spared bare
  [[ -f "${rulebook}" ]] || {
    printf 'FAIL: no rulebook at %s to scan\n' "${rulebook}" >&2
    return 1; }
  plant='Never write "Every spawn names `subagent_type`" as a bare instruction; it means nothing on its own'
  scratch="$(mktemp -d "${BATS_TEST_TMPDIR}/rulebook-repeal.XXXXXX")"
  repealed="${scratch}/${rulebook##*/}"
  grep -vE -- "${RULEBOOK_SPAWN_RULE}" "${rulebook}" >"${repealed}"
  kept="$(grep -cE -- "${RULEBOOK_SPAWN_RULE}" "${repealed}" || true)"
  ((kept == 0)) || {
    printf 'FAIL: the book-level every-spawn rule survived the strip in %s, so the repeal below is not a repeal\n' "${repealed}" >&2
    return 1; }
  [[ -z "$(tail -c 1 "${repealed}")" ]] || printf '\n' >>"${repealed}"
  printf '\n%s\n' "${plant}" >>"${repealed}"
  # The counter that keeps this a test of the reading and not of the plant: the
  # repealed book does carry the rule as text, which is the whole reason a substring
  # check was the wrong predicate.
  grep -qE -- "${RULEBOOK_SPAWN_RULE}" "${repealed}" || {
    printf 'FAIL: the repeal plant did not land in %s, so this copy never carried the rule as a string and proves nothing\n' "${repealed}" >&2
    return 1; }
  ! seed_states_spawn_rule "${repealed}" || {
    printf 'FAIL: a book that quotes the every-spawn rule only to disown it still states it as an instruction: %s\n' "${plant}" >&2
    return 1; }
  bare="$(unnamed_dispatch_offences "${rulebook}" seed)"
  [[ -n "${bare}" ]] || {
    printf 'FAIL: the rulebook holds no unnamed dispatch order under the unexempted reading, so this repeal spares nothing and proves nothing\n' >&2
    return 1; }
  spared="$(unnamed_dispatch_offences "${repealed}" rulebook)"
  [[ "$(printf '%s\n' "${spared}" | cut -f2-)" == "$(printf '%s\n' "${bare}" | cut -f2-)" ]] || {
    printf 'FAIL: a rulebook that repealed its every-spawn rule did not answer for the orders it licenses.\nrepealed book:\n%s\nunexempted book:\n%s\n' \
      "${spared}" "${bare}" >&2
    return 1; }
}

@test "seed prose: the every-spawn rule routes the orders stated above it as well" {
  # The position decision, written down so nobody reverses it silently: the book-level
  # rule is a standing rule the reader looks up, not a line the orders follow, so where
  # the book states it is nobody's business -- and as shipped it states it at
  # templates/common/GROK_BUILD_AGENTS.md:192 with six of the eight orders above it
  # (18, 63, 77, 163, 177, 181), which a precedence rule would refuse outright. Lift
  # the rule out and put it back beneath every order: the book still reads clean, and
  # the same copy read as an ordinary seed still answers for all eight, so it is the
  # exemption doing the work and not an empty scan.
  local rulebook="${COMMON}/GROK_BUILD_AGENTS.md"
  local scratch moved rule_line rule_at last_order spared bare
  [[ -f "${rulebook}" ]] || {
    printf 'FAIL: no rulebook at %s to scan\n' "${rulebook}" >&2
    return 1; }
  rule_line="$(grep -E -- "${RULEBOOK_SPAWN_RULE}" "${rulebook}" || true)"
  [[ -n "${rule_line}" ]] || {
    printf 'FAIL: %s states no book-level every-spawn rule (%s) to move\n' "${rulebook}" "${RULEBOOK_SPAWN_RULE}" >&2
    return 1; }
  scratch="$(mktemp -d "${BATS_TEST_TMPDIR}/rulebook-moved.XXXXXX")"
  moved="${scratch}/${rulebook##*/}"
  grep -vE -- "${RULEBOOK_SPAWN_RULE}" "${rulebook}" >"${moved}"
  [[ -z "$(tail -c 1 "${moved}")" ]] || printf '\n' >>"${moved}"
  printf '\n%s\n' "${rule_line}" >>"${moved}"
  seed_states_spawn_rule "${moved}" || {
    printf 'FAIL: the every-spawn rule restated at the foot of the book is no longer one of its instructions, so this test cannot speak to position: %s\n' "${rule_line}" >&2
    return 1; }
  bare="$(unnamed_dispatch_offences "${moved}" seed)"
  [[ -n "${bare}" ]] || {
    printf 'FAIL: the copy with the rule moved to its foot holds no unnamed dispatch order under the unexempted reading, so this test spares nothing and proves nothing\n' >&2
    return 1; }
  # That the rule really moved, rather than sitting where it shipped: it has to land
  # below the last order it is being asked to license.
  last_order="$(printf '%s\n' "${bare}" | cut -f1 | sed 's/.*://' | sort -n | tail -1)"
  rule_at="$(grep -nE -- "${RULEBOOK_SPAWN_RULE}" "${moved}" | cut -d: -f1 | head -1 || true)"
  ((rule_at > last_order)) || {
    printf 'FAIL: the every-spawn rule sits at %s, not below the last nameless order at %s, so this is not the moved-below case\n' \
      "${moved}:${rule_at}" "${moved}:${last_order}" >&2
    return 1; }
  spared="$(unnamed_dispatch_offences "${moved}" rulebook)"
  [[ -z "${spared}" ]] || {
    printf 'FAIL: the book-level every-spawn rule stated below the orders it licenses did not spare them:\n%s' \
      "${spared}" >&2
    return 1; }
}

# ---------------------------------------------------------------------------
# The headless path in templates/common/grok-build-delegation.SKILL.md.
#
# That skill is the one seeded file that puts work on a lane without going through
# spawn_subagent: it hands the reader a `grok -p` command to run in a shell. The three
# prose scans above reach its sentences the same way they reach every other *.SKILL.md,
# so what belongs here is the two things only that file has to carry -- the ceiling on
# how many of those processes a session may run at once, and the type the run's own
# children have to be given -- plus the figure it must never remember for itself.
# ---------------------------------------------------------------------------

# @function headless_instructions
# Print the instruction units of one payload that order the reader to run the headless
# form `grok -p`, as "<file>:<line>\t<sentence>", in the same reading seed_instruction_units
# makes of every other seed. Two things narrow the set. A line indented four columns is the
# invocation itself -- a command, which carries flags and no prose obligation -- so it is
# dropped by its line number before anything is matched. And the form has to be ordered, not
# merely named: a launch verb (run, start, launch, in the imperative or third person) has to
# sit within forty characters ahead of it, which is the window shape
# unnamed_dispatch_offences uses for a verb governing its noun. That window is what tells
# the sentence that hands the command over from one that only mentions the form to warn
# about it -- this skill's own rule about a synchronous foreground `grok -p` dying mid-run
# quotes the form and starts nothing.
# Globals:
#   None
# Arguments:
#   $1 - the payload to read
# Outputs:
#   One "<file>:<line>\t<sentence>" line per headless instruction, on stdout
# Returns:
#   0 always, so a payload that orders no headless run is never read as a failure
headless_instructions() {
  local payload="${1}" indented
  indented="$(awk '/^    / { print NR }' "${payload}")"
  seed_instruction_units "${payload}" | awk -F'\t' -v skip="${indented}" '
    BEGIN {
      n = split(skip, rows, "\n")
      for (i = 1; i <= n; i++)
        if (rows[i] != "") ind[rows[i]] = 1
    }
    function ordered(text,   low, head) {
      low = tolower(text)
      if (!match(low, /grok[[:space:]]*-[[:space:]]*p([^a-z]|$)/)) return 0
      if (RSTART <= 1) return 0
      head = substr(low, 1, RSTART - 1)
      if (length(head) > 40) head = substr(head, length(head) - 39, 40)
      return (head ~ /(^|[^a-z])(run|runs|running|start|starts|starting|launch|launches|launching)([^a-z]|$)/)
    }
    {
      where = $1
      sub(/^.*:/, "", where)
      if (where in ind) next
      if (ordered($2)) print
    }
  '
}

# @function headless_offences
# Print one "<file>:<line>\t<instruction>" line per headless instruction of a payload that
# names neither half of what the second process owes. The width half is the ceiling on how
# many of those processes one session runs at once -- it is the session's own free slots,
# and the sentence has to say so in one of the two forms the fleet derives that figure in
# (`free slot`/`free slots`, or the `max_concurrent` key it is stored under). The type half
# is `subagent_type`: the headless run is a session of its own, and a brief that never
# names a type leaves its children `general-purpose` ones riding whichever pin that key
# holds. Both halves are asked on the one instruction, because a width stated in some
# other sentence caps no process this sentence started, and this skill's headless process
# holds a lane the in-session fleet already owns.
# Globals:
#   None
# Arguments:
#   $1 - the payload to read
# Outputs:
#   One offence line per headless instruction missing its width or its type, on stdout
# Returns:
#   0 always, so a scan that found nothing is never mistaken for a failure
headless_offences() {
  headless_instructions "${1}" | awk -F'\t' '
    {
      if ($2 !~ /subagent_type/) {
        printf "%s\t%s\n", $1, $2
        next
      }
      low = tolower($2)
      if (low ~ /free slots?/ || low ~ /max_concurrent/) next
      printf "%s\t%s\n", $1, $2
    }
  '
}

# @function headless_slot_literal_offences
# Print one "<file>:<line>\t<text>" line per line of a payload's own body that types a
# count of the things this file could only be remembering: an integer standing before
# "slot(s)", "process(es)", "lane(s)", "stream(s)" or "subagent(s)", or after one of them
# behind an equals or a colon, or a "no more than <n>" of anything. Both fleet figures are
# derived -- the per-box count from the host recipe, the total from that times the boxes --
# so an integer a seed writes down beside those nouns is a second copy of a number the
# fleet changes under it, which is how a skill comes to order a wave its own profile
# refuses. The one exemption is the suite's own: a line that names what computes the
# figure may quote it. The body reading is the one body_width_offences makes, so a
# frontmatter the CLI reads as metadata is no prose.
# Globals:
#   None
# Arguments:
#   $1 - the payload to read
# Outputs:
#   One offence line per remembered figure, on stdout
# Returns:
#   0 always, so a scan that found nothing is never mistaken for a failure
headless_slot_literal_offences() {
  awk -v file="${1}" '
    BEGIN { body = 0; fm = 0 }
    FNR == 1 { if ($0 ~ /^---[[:space:]]*$/) { fm = 1; next } body = 1 }
    fm && !body && /^---[[:space:]]*$/ { body = 1; next }
    body &&
      ((($0 ~ /(^|[^A-Za-z0-9])[0-9]+[[:space:]]+(slots?|processes|process|lanes?|streams?|subagents?)([^A-Za-z0-9]|$)/) ||
       ($0 ~ /(slots?|processes|lanes?|streams?|subagents?)[[:space:]]*[=:][[:space:]]*[0-9]+([^A-Za-z0-9]|$)/) ||
       ($0 ~ /no[[:space:]]+more[[:space:]]+than[[:space:]]+[0-9]+([^0-9]|$)/))) {
        if ($0 !~ /spark_recipe\.sh|subagent-check|fleet-width|recipe_parallel/) {
          printf "%s:%d\t%s\n", file, NR, $0
        }
      }
    END {
      if (fm && !body) {
        printf "%s:1\tfrontmatter opens and never closes, so no body of this payload was read\n", file
      }
    }
  ' "${1}"
}

@test "delegation skill: the headless instruction names its width and the type its children carry" {
  # The audit's two gaps in one file: it handed the reader `grok -p` and never said how
  # many of them a session may run at once, and it named the `subagent_type` field while
  # never saying what a value decides or that an unnamed child is a `general-purpose` one.
  # Both belong on the sentence that starts the process, so that is the sentence asked --
  # and the counter is the part that keeps this from passing by asking nothing: a file that
  # dropped the headless instruction along with its ceiling leaves asked at zero.
  local skill hits asked
  skill="${COMMON}/grok-build-delegation.SKILL.md"
  [[ -f "${skill}" ]] || {
    printf 'FAIL: no delegation skill at %s to scan\n' "${skill}" >&2
    return 1; }
  asked="$(headless_instructions "${skill}" | wc -l | tr -d ' ')"
  ((asked > 0)) || {
    printf 'FAIL: %s orders no headless `grok -p` run outside its command block, so the two halves below were never asked of anything\n' \
      "${skill}" >&2
    return 1; }
  hits="$(headless_offences "${skill}")"
  [[ -z "${hits}" ]] || {
    printf 'FAIL: a headless instruction of the delegation skill states no width or names no subagent_type:\n%s' \
      "${hits}" >&2
    return 1; }
}

@test "delegation skill: the headless scan bites on an unbounded run and spares the bounded one" {
  # The three red sides and the green one, on copies. The first plant is the command with
  # nothing on it; the second names the width and forgets the type; the third names the
  # type and forgets the width -- each is half a fix, and a scan that only asked for one
  # half would pass all three. The legal form is the shipped sentence, and it has to stay
  # silent, or the scan is refusing the word "grok" rather than the missing pair.
  local skill="${COMMON}/grok-build-delegation.SKILL.md"
  seed_prose_planted headless_offences "${skill}" \
    'Then start another `grok -p` for the slice nobody took, and poll it later.' refused || return 1
  seed_prose_planted headless_offences "${skill}" \
    'Run no more `grok -p` processes at once than the session has free slots, then poll them.' refused || return 1
  seed_prose_planted headless_offences "${skill}" \
    'Name the `subagent_type` each child the brief calls for, then start the `grok -p`.' refused || return 1
  seed_prose_planted headless_offences "${skill}" \
    'Run no more `grok -p` at once than the session has free slots, the figure `bazelisk run //scripts:subagent-check` prints as `max_concurrent`, and name the `subagent_type` each child needs.' clean || return 1
}

@test "delegation skill: it holds no remembered slot or fleet figure of its own" {
  # The width this file now points at is computed twice over -- the per-box count the host
  # recipe writes, and that times the boxes -- and neither answer belongs typed into a
  # skill a workspace boots with. The count is the guard here as much as the scan: the file
  # is short and mostly digits-free, so a scan that read no body at all would report the
  # same silence this reports.
  local skill hits lines
  skill="${COMMON}/grok-build-delegation.SKILL.md"
  [[ -f "${skill}" ]] || {
    printf 'FAIL: no delegation skill at %s to scan\n' "${skill}" >&2
    return 1; }
  lines="$(awk 'END { print NR }' "${skill}")"
  ((lines > 20)) || {
    printf 'FAIL: %s is %s lines long, so this scan is reading a stub and proves nothing\n' \
      "${skill}" "${lines}" >&2
    return 1; }
  hits="$(headless_slot_literal_offences "${skill}")"
  [[ -z "${hits}" ]] || {
    printf 'FAIL: the delegation skill remembers a fleet or slot figure instead of naming what computes it:\n%s' \
      "${hits}" >&2
    return 1; }
}

@test "delegation skill: the slot-literal scan bites on a planted figure and spares its source" {
  # Both sides on a copy, the way the widened width scan proves itself: a remembered
  # `9 slots` and a remembered `24 subagents` have to come back with the copy's path and
  # line, and a figure on a line that names the CLI printing it has to stay legal --
  # otherwise the scan passes by refusing every digit, which is how a width gate gets
  # deleted rather than fixed.
  local skill="${COMMON}/grok-build-delegation.SKILL.md"
  seed_prose_planted headless_slot_literal_offences "${skill}" \
    'So the session runs 9 slots of headless work at a time.' refused || return 1
  seed_prose_planted headless_slot_literal_offences "${skill}" \
    'A wave of 24 subagents fits the boxes it was given.' refused || return 1
  seed_prose_planted headless_slot_literal_offences "${skill}" \
    'So the session runs 15 slots, as the # fleet-width: line the render writes says.' clean || return 1
}
