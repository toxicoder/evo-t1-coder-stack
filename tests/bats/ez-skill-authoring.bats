#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## ez-skill-authoring.bats - the shared seam of the stack's own Skills.
#
# The stack ships three user-invocable Skills: /ez-learn (mine many sessions and
# propose), /ez-skillify (capture the session that just worked) and
# /ez-create-skill (guided builder from a description). Each seeds into
# ~/.coder/skills/<name>/SKILL.md, the only path the Coder Agents chat agent
# reads, and into its ~/.agents/skills/<name>/SKILL.md twin, which is the Grok
# Build CLI's - absent-only, from one templates/common/stack-skills.sh.tftpl
# rendered by the coder_script "stack_skills" block in both main.tf twins. That
# body now carries five payloads and no more: the trio, reflect-and-evolve-repo's
# SKILL.md, and that runbook's checklist. The /reflect-and-evolve runbook left it
# for a body of its own -- templates/common/reflect-seed.sh.tftpl, rendered by
# coder_script "reflect_and_evolve" -- once the family became the widest payload
# set in the stack, so the heredoc count on the shared body reads off the four
# SKILL.md files it really seeds, and the moved runbook is pinned against its own
# body by the reflect seed tests below instead.
#
# The gate covers the fleet quartet as well: /feature-implementation,
# /skeptical-review, /security-audit and /bug-hunt, four more templates/common/
# payloads the same two consumers read off the same parser. They travel in a
# DIFFERENT coder_script, "stack_fleet", whose body is a templatefile() map with
# no here-doc, so they carry no TAGS row and never join the heredoc loops.
# What they share with the trio is the file format, so every SHAPE invariant
# below runs over all seven payloads, and only the delivery seam is split by
# list: KEYS against the stack_skills block, FLEET_KEYS against stack_fleet.
#
# The move out of startup.sh.tftpl is the reason this suite exists. main.tf
# inlines every payload into coder_agent.startup_script and the agent execs that
# body as one execve argument gated at 122880 bytes; each coder_script.script
# gets its own ceiling, which is what bought the headroom three payloads needed
# (docs/coder-templates.md#the-one-argument-ceiling). So the invariants worth a
# gate are the ones that make that escape hatch honest: the body is MEASURED
# (scripts/lib/startup_size.awk must emit a record for it and for each payload
# it inlines), the feeds are chomped and sit INSIDE the block (both byte readers
# credit a body only by the path.module names within it), the ~/.agents side is
# a cp of the managed ~/.coder copy rather than a second heredoc, and the trio's
# shared payload invariants hold for the two new files as well as for ez-learn.
#
# ez-learn's own content claims are pinned by tests/bats/ez-learn-skill.bats;
# this suite applies only the SHARED invariants across all seven files and owns
# the claims that belong to ez-skillify and ez-create-skill alone.
#
# Usage: bazelisk test //tests:bats_ez_skill_authoring_test   (from any cwd)
# Safety: reads templates/common/{ez-learn,ez-skillify,ez-create-skill,
# feature-implementation,skeptical-review,security-audit,bug-hunt,
# reflect-and-evolve,reflect-and-evolve-repo}.SKILL.md,
# templates/common/stack-skills.sh.tftpl, templates/common/stack-fleet.sh.tftpl,
# templates/common/reflect-seed.sh.tftpl,
# both main.tf twins, both startup.sh.tftpl twins, scripts/lib/config_seed.sh,
# scripts/lib/startup_size.awk, the root BUILD file, README.md/AGENTS.md and the
# docs tree. The reflect seed tests also render that one body and run it against a
# scratch HOME; everything they write lands under BATS_TEST_TMPDIR and nothing outside it.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
SEED=""
FLEET_SEED=""
REPO_SEED=""
TRUNK_SEED=""
REFLECT_SEED=""

# The trio, and the heredoc tag plus the main.tf map key each travels under.
SKILLS=(ez-learn ez-skillify ez-create-skill)
TAGS=(EZ_LEARN_SKILL_MD_EOF EZ_SKILLIFY_SKILL_MD_EOF EZ_CREATE_SKILL_SKILL_MD_EOF)
KEYS=(ez_learn_skill ez_skillify_skill ez_create_skill_skill)

# Every skill the shared body seeds a SKILL.md heredoc for. The trio works on this stack and
# the repo-side reflection runbook joined it, so the heredoc count below is read off THIS list
# rather than from a literal: a payload that joins the seed without joining the list is a red
# test, which is the only thing that keeps the count honest as the seed grows. The
# /reflect-and-evolve runbook is deliberately absent - it left this body for REFLECT_SEED, so
# its own heredoc count belongs to the reflect seed tests, not to this loop.
SEED_SKILLS=(ez-learn ez-skillify ez-create-skill reflect-and-evolve-repo)

# The fleet quartet: four parent-side runbooks seeded by coder_script
# "stack_fleet" from templates/common/stack-fleet.sh.tftpl. That body is a
# templatefile() + file() map, so there is no here-doc tag per payload and no
# TAGS row - the map key is the only seam they share with the trio's KEYS.
FLEET_SKILLS=(feature-implementation skeptical-review security-audit bug-hunt)
FLEET_KEYS=(feature_implementation_skill skeptical_review_skill security_audit_skill
  bug_hunt_skill)

# The reflection family: the runbook, the checklist its step 2 reads and the sweeper its
# step 1 runs. coder_script "reflect_and_evolve" seeds all three from
# templates/common/reflect-seed.sh.tftpl, a body of its own for the ceiling reason that
# body's header gives, so these three payloads are pinned against IT and never against
# SEED. Every list below is the same three payloads in the same order: the templates/common/
# file main.tf must read, the path it lands on under each skill home, the quoted here-doc
# tag that carries it, and the map key that must feed that tag.
REFLECT_PAYLOADS=(reflect-and-evolve.SKILL.md reflect-and-evolve.checklist.md
  reflect-and-evolve.session_signals.py)
REFLECT_TARGETS=(reflect-and-evolve/SKILL.md reflect-and-evolve/references/checklist.md
  reflect-and-evolve/scripts/session_signals.py)
REFLECT_TAGS=(REFLECT_AND_EVOLVE_SKILL_MD_EOF REFLECT_AND_EVOLVE_CHECKLIST_MD_EOF
  REFLECT_AND_EVOLVE_SESSION_SIGNALS_PY_EOF)
REFLECT_KEYS=(reflect_and_evolve_skill reflect_and_evolve_checklist
  reflect_and_evolve_session_signals)

# Every payload the shared shape invariants apply to: the trio plus the quartet.
ALL_SKILLS=("${SKILLS[@]}" "${FLEET_SKILLS[@]}")

# The three bodies that moved out of skills/<name>/SKILL.md into templates/common/, which is
# why the label guard below covers them even though the shape loops above do not: the repo-side
# runbook rides the stack seed, the reflection runbook rides its own seed body beside it, and
# trunk-refactor rides the repository seed; every target a payload prints is a command an
# operator is told to run.
TEMPLATED_SKILLS=(reflect-and-evolve reflect-and-evolve-repo trunk-refactor)

# What the tier-and-label guard walks: the seven shared-shape payloads plus the three moved
# bodies.
GUARD_SKILLS=("${ALL_SKILLS[@]}" "${TEMPLATED_SKILLS[@]}")

# The frontmatter keys Grok Build documents: the whole set a payload may carry.
DOC_KEYS=(name description when-to-use allowed-tools argument-hint user-invocable
  disable-model-invocation model effort license compatibility metadata)

# The frontmatter parser, held here so the test body reads as the claim and not
# as the YAML plumbing. Reads the payload on stdin, its registered name in
# argv[1]; exits non-zero with the reason on anything the CLI would reject.
FRONTMATTER_PROG='
import sys, yaml
name = sys.argv[1]
lines = sys.stdin.read().splitlines()
if not lines or lines[0].strip() != "---":
    sys.exit("FAIL: the frontmatter does not open with --- on line 1")
close = 0
for i in range(1, len(lines)):
    if lines[i].strip() == "---":
        close = i
        break
if close == 0:
    sys.exit("FAIL: no closing frontmatter fence")
try:
    data = yaml.safe_load("\n".join(lines[1:close]))
except yaml.YAMLError as exc:
    sys.exit("FAIL: the frontmatter is not valid YAML: %s" % exc)
if not isinstance(data, dict):
    sys.exit("FAIL: the frontmatter is not a mapping: %r" % (data,))
documented = set(("name", "description", "when-to-use", "allowed-tools",
                  "argument-hint", "user-invocable", "disable-model-invocation",
                  "model", "effort", "license", "compatibility", "metadata"))
unknown = sorted(set(data) - documented)
if unknown:
    sys.exit("FAIL: %s carries keys outside the documented set: %s"
             % (name, ", ".join(unknown)))
if data.get("name") != name:
    sys.exit("FAIL: %s: name must equal the file'"'"'s own stem, got %r"
             % (name, data.get("name")))
desc = data.get("description")
if not isinstance(desc, str) or not desc.strip():
    sys.exit("FAIL: %s: description must be a non-empty string, got %r" % (name, desc))
if "user-invocable" in data and data["user-invocable"] is not True:
    sys.exit("FAIL: %s: user-invocable must be absent or the boolean true, got %r"
             % (name, data["user-invocable"]))
'

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  SEED="${REPO_ROOT}/templates/common/stack-skills.sh.tftpl"
  FLEET_SEED="${REPO_ROOT}/templates/common/stack-fleet.sh.tftpl"
  REPO_SEED="${REPO_ROOT}/templates/common/stack-repo-skills.sh.tftpl"
  # The fifth seed body, and the reason this ladder is a ladder: /trunk-refactor
  # shares the repository tier with the family above and rides its own body only
  # because that family's map passed the single-argument ceiling.
  TRUNK_SEED="${REPO_ROOT}/templates/common/trunk-refactor-seed.sh.tftpl"
  # The reflection family's own body: the runbook, its checklist and its sweeper were cut
  # out of the shared body above for the same ceiling reason that gave /trunk-refactor its
  # own, so the three payloads below are measured against this file, not against SEED.
  REFLECT_SEED="${REPO_ROOT}/templates/common/reflect-seed.sh.tftpl"
  local f
  for f in "${SKILLS[@]}"; do
    [[ -f "${REPO_ROOT}/templates/common/${f}.SKILL.md" ]] ||
      skip "the ${f} payload is not reachable from ${REPO_ROOT}"
  done
  # The quartet is deliberately absent from that guard: a quartet payload that
  # stopped shipping is a defect the shape loops below have to report, not a
  # reason to skip the trio's own gates with it.
  [[ -f "${SEED}" &&
    -f "${REPO_ROOT}/templates/workspace/main.tf" &&
    -f "${REPO_ROOT}/templates/devcontainer/main.tf" &&
    -f "${REPO_ROOT}/templates/workspace/startup.sh.tftpl" &&
    -f "${REPO_ROOT}/templates/devcontainer/startup.sh.tftpl" ]] ||
    skip "the skill seed body or a template twin is not reachable from ${REPO_ROOT}"
}

# payload_path <skill> -- the staged payload for one skill of the trio or of the
# quartet; both lists name their file by stem under templates/common/.
payload_path() {
  printf '%s' "${REPO_ROOT}/templates/common/${1}.SKILL.md"
}

# payload_prose <path> - the payload with its newlines folded to single spaces,
# so a claim pinned here survives the prose rewrapping that markdown invites.
payload_prose() {
  tr '\n' ' ' <"${1}" | tr -s ' '
}

# hdoc_open - print the two characters that open a here-document. Built from two
# halves on purpose: bats' preprocessor reads that digraph inside a needle as the
# opener of a real here-document and swallows every line below it, so this suite
# pins the seed's quoted delimiters without ever spelling them out.
hdoc_open() {
  printf '%s%s' '<' '<'
}

# main_block <main.tf> <resource type> <resource name> - print one resource block,
# from its header to the brace that closes it at column zero.
main_block() {
  awk -v type="${2}" -v name="${3}" '
    $0 ~ "^resource \"" type "\" \"" name "\" \\{" { on = 1 }
    on { print }
    on && /^\}/ { exit }
  ' "${1}"
}

# ---------------------------------------------------------------------------
# The shared delivery seam.
# ---------------------------------------------------------------------------

@test "stack-skills seed: the body seeds all three skills into the coder home only while absent" {
  # Absent-only is the takeover contract: a file that exists belongs to the
  # user, so a boot must never write over one. Lose a guard and the next boot
  # silently rewrites whatever the operator wrote into ~/.coder/skills.
  # templates/common/ exists once and both twins consume it, so the body is
  # read once here while everything main.tf does with it is checked per twin.
  local i name
  for i in "${!SKILLS[@]}"; do
    name="${SKILLS[i]}"
    assert_contains_file "${name} coder guard" "${SEED}" \
      '^if \[ ! -f "\$HOME/\.coder/skills/'"${name}"'/SKILL\.md" \]; then$'
    assert_contains_file "${name} coder mkdir" "${SEED}" \
      'mkdir -p "\$HOME/\.coder/skills/'"${name}"'" 2>/dev/null'
    assert_contains_file "${name} coder cat" "${SEED}" \
      'cat >"\$HOME/\.coder/skills/'"${name}"'/SKILL\.md" '"$(hdoc_open)"
  done
}

@test "stack-skills seed: every payload arrives through a quoted heredoc whose tag closes alone" {
  # Two separate failures hide in these lines. An UNQUOTED delimiter lets the
  # shell expand the $-text every skill body is made of while the boot runs, so
  # the seeded file is not the payload. And a tag that is not exactly twice in
  # the file (opener + closer, the closer alone on its own line) means a heredoc
  # that never terminates: the boot swallows the rest of the body and the
  # workspace comes up with two skills and a truncated script.
  local i tag n
  for i in "${!TAGS[@]}"; do
    tag="${TAGS[i]}"
    n="$(grep -cF -- "${tag}" "${SEED}" || true)"
    assert_eq "${tag} appears exactly twice (opener + closer)" "2" "${n}"
    n="$(grep -cF -- "$(hdoc_open)'${tag}'" "${SEED}" || true)"
    assert_eq "${tag} opens quoted exactly once" "1" "${n}"
    n="$(grep -cFx -- "${tag}" "${SEED}" || true)"
    assert_eq "${tag} closes alone on its own line" "1" "${n}"
  done
}

@test "stack-skills seed: each heredoc body is its own rendered interpolation" {
  # A heredoc that quietly stopped receiving its payload still has a legal
  # opener and closer, so the tag checks above pass vacuously: the file that
  # lands on disk would be empty and the slash command simply missing. Pin the
  # line right after each opener to the map key main.tf is required to fill.
  local i tag key after
  for i in "${!TAGS[@]}"; do
    tag="${TAGS[i]}"
    key="${KEYS[i]}"
    after="$(grep -A 1 -F -- "$(hdoc_open)'${tag}'" "${SEED}" | tail -n 1)"
    assert_eq "${tag} is fed by the payload interpolation" "\${${key}}" "${after}"
  done
}

@test "stack-skills seed: the .agents twin is a cp of the managed copy, never a second heredoc" {
  # The two homes are two consumers of ONE file. If the ~/.agents side grows its
  # own heredoc body the two drift the moment one is edited, and first-match-wins
  # dedupe decides which of the two the CLI actually runs. So the twin must be a
  # cp of the managed ~/.coder file, and the file must carry exactly one heredoc per
  # seeded skill, all on the coder side.
  local i name n
  n="$(grep -cE -- "$(hdoc_open)'[A-Z_]+_SKILL_MD_EOF'" "${SEED}" || true)"
  assert_eq "the body holds one quoted heredoc per seeded skill" \
    "${#SEED_SKILLS[@]}" "${n}"
  for i in "${!SEED_SKILLS[@]}"; do
    name="${SEED_SKILLS[i]}"
    assert_contains_file "${name} agents guard" "${SEED}" \
      '^if \[ ! -f "\$HOME/\.agents/skills/'"${name}"'/SKILL\.md" \]; then$'
    assert_contains_file "${name} agents mkdir" "${SEED}" \
      'mkdir -p "\$HOME/\.agents/skills/'"${name}"'" 2>/dev/null'
    assert_contains_file "${name} copies the managed coder copy" "${SEED}" \
      'cp "\$HOME/\.coder/skills/'"${name}"'/SKILL\.md" \\'
    assert_contains_file "${name} lands it in the agents home" "${SEED}" \
      '"\$HOME/\.agents/skills/'"${name}"'/SKILL\.md" 2>/dev/null'
    # No second body, in either spelling.
    n="$(grep -cF -- "cat >\"\$HOME/.agents/skills/" "${SEED}" || true)"
    assert_eq "${name} never gets its own heredoc on the agents side" "0" "${n}"
  done
}

@test "stack-skills seed: the file is a plain-ASCII POSIX sh coder_script body" {
  # Coder runs this body through sh, not bash, and the agent receives it as one
  # execve argument: a bashism is a script that dies at boot, and a stray CR or
  # non-ASCII byte reaches every workspace of both templates as mojibake that a
  # byte-wise comparison reads as a different file.
  local first stray n_cr
  first="$(head -n 1 "${SEED}")"
  assert_eq "it opens with a shebang" '#!/bin/sh' "${first}"

  stray="$(tr -d '\0-\177' <"${SEED}" | wc -c | tr -d ' ')"
  if [ "${stray}" -ne 0 ]; then
    printf 'FAIL: %s holds %s non-ASCII byte(s)\n' "${SEED}" "${stray}" >&2
    LC_ALL=C grep -n '[^ -~]' "${SEED}" >&2
    return 1
  fi
  n_cr="$(grep -c $'\r' "${SEED}" || true)"
  assert_eq "it carries no carriage return" "0" "${n_cr}"
}

@test "stack-skills seed: it never writes a skills file outside an absent guard" {
  # The whole takeover story rests on "absent-only": an unconditional > to a
  # skills path silently deletes an operator's edited skill at the next boot,
  # which is the one thing the marker contract says cannot happen. Walk the
  # body and refuse any redirect into a skills path that is not inside a guard.
  local bad
  bad="$(awk '
    /^if \[ ! -f "\$HOME\/\.(coder|agents)\/skills\// { guard = 1; next }
    /^fi$/ { guard = 0 }
    />.*\/skills\// && !guard { print NR ": " $0; bad = 1 }
    END { exit bad }
  ' "${SEED}")"
  if [ -n "${bad}" ]; then
    printf 'FAIL: %s writes a skills path with no absent-guard in front:\n%s' "${SEED}" "${bad}" >&2
    return 1
  fi
}

@test "stack-skills feed: both main.tf twins declare the script gated on the workspace start" {
  # A coder_script with no count runs on every plan and re-runs the seed; with
  # no run_on_start the trio only appears after a manual start, so a freshly
  # started workspace has no slash commands to find. A wrong agent_id sends the
  # script to an agent that does not exist and the apply fails.
  local twin block
  for twin in "${REPO_ROOT}/templates/workspace" "${REPO_ROOT}/templates/devcontainer"; do
    block="$(main_block "${twin}/main.tf" coder_script stack_skills)"
    [ -n "${block}" ] || {
      printf 'FAIL: %s has no coder_script "stack_skills" block\n' "${twin}/main.tf" >&2
      return 1; }
    assert_match "${twin} gates the seed on start_count" \
      'count[[:space:]]+=[[:space:]]+data\.coder_workspace\.me\.start_count' "${block}"
    assert_match "${twin} targets the main agent" \
      'agent_id[[:space:]]+=[[:space:]]+coder_agent\.main\.id' "${block}"
    assert_match "${twin} runs it on start" \
      'run_on_start[[:space:]]+=[[:space:]]+true' "${block}"
    assert_match "${twin} renders the shared seed body" \
      'script = templatefile\("\$\{path\.module\}/stack-skills\.sh\.tftpl"' "${block}"
  done
}

@test "stack-skills feed: the three payloads are chomped and live inside that block alone" {
  # Two load-bearing details. chomp: the heredoc closes on its own line, so a
  # trailing newline in the payload adds a blank line to every seeded SKILL.md
  # on every seed, and the marker comment drifts off the shape the parser and
  # these tests expect. In-block placement: both byte readers credit a body by
  # scanning its own block for path.module}/<name>", so a key moved behind a
  # local. indirection stops being counted - the payload becomes invisible to
  # the ceiling guard while still travelling in the argument.
  local twin block agent i key total
  for twin in "${REPO_ROOT}/templates/workspace" "${REPO_ROOT}/templates/devcontainer"; do
    block="$(main_block "${twin}/main.tf" coder_script stack_skills)"
    agent="$(main_block "${twin}/main.tf" coder_agent main)"
    for i in "${!KEYS[@]}"; do
      key="${KEYS[i]}"
      assert_match "${twin} chomps ${key} from its payload, inside the block" \
        "${key}[[:space:]]+=[[:space:]]+chomp\(file\(\"\\\$\{path\.module\}/[a-z-]+\.SKILL\.md\"\)\)" "${block}"
      # The map key must appear once in the whole file, and inside the block:
      # a copy left behind in the startup_script map ships the bytes twice and
      # spends the headroom this move was made to buy.
      total="$(grep -cF -- "${key}" "${twin}/main.tf" || true)"
      assert_eq "${twin} feeds ${key} exactly once, out of the startup map" "1" "${total}"
      if printf '%s' "${agent}" | grep -Fq -- "${key}"; then
        printf 'FAIL: %s still inlines %s into coder_agent.main startup_script\n' \
          "${twin}/main.tf" "${key}" >&2
        return 1
      fi
    done
  done
}

@test "stack-skills size: the new body is measured in both twins, not invisible to the guard" {
  # This is the guard that keeps the escape hatch honest. startup_size.awk is
  # what scripts/push-template.sh reads to refuse an argument past MAX_ARG_STRLEN
  # before the workspace ever boots; a body it does not emit a record for is a
  # body nobody measures, and it shows up as a workspace that fails to boot with
  # "A startup script has failed" instead of as a failed push.
  local twin out want tab
  tab="$(printf '\t')"
  [[ -f "${REPO_ROOT}/scripts/lib/startup_size.awk" ]] ||
    skip "startup_size.awk is not reachable under ${REPO_ROOT}/scripts/lib"
  for twin in "${REPO_ROOT}/templates/workspace" "${REPO_ROOT}/templates/devcontainer"; do
    out="$(awk -f "${REPO_ROOT}/scripts/lib/startup_size.awk" "${twin}/main.tf")"
    for want in stack-skills.sh.tftpl boot-log.lib.sh ez-learn.SKILL.md ez-skillify.SKILL.md \
      ez-create-skill.SKILL.md reflect-and-evolve-repo.SKILL.md \
      reflect-and-evolve-repo.checklist.md; do
      assert_match "${twin} measures ${want} inside the stack-skills body" \
        "^stack-skills\.sh\.tftpl${tab}${want}\$" "${out}"
    done
    # Seven records and no more: the body, the logger main.tf hands it, and the five
    # payloads it still carries. An eighth would be a payload this body feeds that the
    # seed no longer writes -- the reflection trio's bytes drifting back into the argument
    # this split exists to keep room in.
    assert_eq "${twin} emits exactly seven records for the stack-skills body" "7" \
      "$(printf '%s\n' "${out}" | grep -c "^stack-skills\.sh\.tftpl${tab}" || true)"
    # A body this reader cannot name is one it cannot size.
    assert_not_match "${twin} never reports the new body as unmeasurable" \
      "^stack-skills\.sh\.tftpl${tab}(HEREDOC|OTHER|CLASH)\$" "${out}"
  done
}

@test "stack-skills seams: config_seed names all six targets against the three payloads" {
  # refresh-configs reseeds from this list and the boot only writes absent files,
  # so a target missing here leaves a workspace with a stale or absent skill
  # after a stack update forever - and one home missing means the operator has
  # the command in the CLI and not in the chat, or the reverse.
  local lib="${REPO_ROOT}/scripts/lib/config_seed.sh"
  [ -f "${lib}" ] || skip "no config_seed lib under ${REPO_ROOT}/scripts/lib"
  local name
  for name in "${SKILLS[@]}"; do
    assert_contains_file "coder ${name} target" "${lib}" '~/\.coder/skills/'"${name}"'/SKILL\.md'
    assert_contains_file "agents ${name} target" "${lib}" '~/\.agents/skills/'"${name}"'/SKILL\.md'
    assert_contains_file "${name} payload source" "${lib}" \
      'file:templates/common/'"${name}"'\.SKILL\.md'
  done
  # Six lines, so neither home was added at the cost of the other.
  local n
  n="$(grep -cE "^[[:space:]]*'~/\.(coder|agents)/skills/ez-(learn|skillify|create-skill)/SKILL\.md" "${lib}" || true)"
  assert_eq "six skill targets, both homes per skill" "6" "${n}"
}

@test "stack-skills neighbours: both startup twins kept the delegation seed and the learn retirement" {
  # The move cut a block out of startup.sh.tftpl, and the two blocks that share
  # its front matter were never in scope. Losing the delegation seed unregisters
  # the orchestrator skill; losing the retirement loop leaves the old /learn copy
  # on the volume beside /ez-learn for the life of it.
  local twin
  for twin in "${REPO_ROOT}/templates/workspace" "${REPO_ROOT}/templates/devcontainer"; do
    assert_contains_file "the delegation seed guard survives" "${twin}/startup.sh.tftpl" \
      '^if \[ ! -f "\$HOME/\.coder/skills/grok-build-delegation/SKILL\.md" \]; then$'
    assert_contains_file "the delegation twin copy survives" "${twin}/startup.sh.tftpl" \
      'cp "\$HOME/\.coder/skills/grok-build-delegation/SKILL\.md"'
    assert_contains_file "the learn retirement loop survives" "${twin}/startup.sh.tftpl" \
      'for _d in "\$HOME/\.coder/skills/learn" "\$HOME/\.agents/skills/learn"; do'
    assert_contains_file "and it still asks the marker first" "${twin}/startup.sh.tftpl" \
      "grep -qF 'managed-by: evo-t1-coder-stack'"
  done
}

# ---------------------------------------------------------------------------
# Invariants every stack-authored payload shares: the trio and the quartet are
# one file format read by one parser, so nothing below is allowed to cover only
# three of the seven.
# ---------------------------------------------------------------------------

@test "payload: line 1 is the opening fence and the managed-by marker sits below the close" {
  # The parser drops a file whose first line is not exactly ---: an HTML comment
  # promoted to line 1 silently unregisters the slash command while the file
  # still looks fine to a reader. And the marker has to be provenance, not
  # structure - inside the frontmatter it would become a skill key nobody
  # documents and the seeder's ownership probe reads as content.
  local i f close marker
  for i in "${!ALL_SKILLS[@]}"; do
    f="$(payload_path "${ALL_SKILLS[i]}")"
    run head -n 1 "${f}"
    assert_eq "${ALL_SKILLS[i]} opens the frontmatter on line 1" "---" "${output}"

    close="$(awk 'NR > 1 && /^---[[:space:]]*$/ { print NR; exit }' "${f}")"
    [ -n "${close}" ] || {
      printf 'FAIL: no closing frontmatter fence in %s\n' "${f}" >&2
      return 1; }
    [ "${close}" -gt 2 ]

    marker="$(grep -nF 'managed-by: evo-t1-coder-stack' "${f}" | head -n 1 | cut -d: -f1)"
    [ -n "${marker}" ] || {
      printf 'FAIL: %s lost the managed-by marker\n' "${f}" >&2
      return 1; }
    [ "${marker}" -gt "${close}" ]
  done
}

@test "payload: the frontmatter parses with only the documented keys and the name is the file stem" {
  # This is what registers each slash name. A key outside the documented set is
  # drift the CLI ignores while looking like configuration, a name that stopped
  # matching the file's stem registers a command nobody calls by the path the
  # seed writes, and user-invocable: false unregisters the command the payload
  # exists to ship. PyYAML is optional the way py_helpers.bats treats it.
  python3 -c 'import yaml' >/dev/null 2>&1 || skip "PyYAML is not installed"
  local i f
  for i in "${!ALL_SKILLS[@]}"; do
    f="$(payload_path "${ALL_SKILLS[i]}")"
    python3 -c "${FRONTMATTER_PROG}" "${ALL_SKILLS[i]}" <"${f}"
  done
}

@test "payload: each of the seven stays plain ASCII with no CR" {
  # Every consumer reads these as text a shell or a parser parses: a curly quote
  # or an en dash survives into the seeded skill, reads as mojibake in the
  # terminal, and byte-wise comparisons treat it as a different file - which is
  # how a takeover edit becomes a diff that never matches.
  local i f stray
  for i in "${!ALL_SKILLS[@]}"; do
    f="$(payload_path "${ALL_SKILLS[i]}")"
    stray="$(tr -d '\0-\177' <"${f}" | wc -c | tr -d ' ')"
    if [ "${stray}" -ne 0 ]; then
      printf 'FAIL: %s holds %s non-ASCII byte(s)\n' "${f}" "${stray}" >&2
      LC_ALL=C grep -n '[^ -~]' "${f}" >&2
      return 1
    fi
    local n_cr
    n_cr="$(grep -c $'\r' "${f}" || true)"
    assert_eq "${ALL_SKILLS[i]} carries no carriage return" "0" "${n_cr}"
  done
}

@test "payload: the marker comment tells the truth about taking a copy over and hiding it" {
  # Deleting a seeded file gets it back: the body writes it whenever it is
  # absent, so the only takeover is an edit that drops the marker line. A
  # payload that says "delete this file" teaches an operator a deletion that the
  # next boot silently undoes - the exact advice that costs them an afternoon.
  # And an operator who wants the command gone needs [skills]/disabled, not rm.
  local i f n
  for i in "${!ALL_SKILLS[@]}"; do
    f="$(payload_path "${ALL_SKILLS[i]}")"
    n="$(grep -Eic -- 'delete[[:space:]]+this[[:space:]]+file' "${f}" || true)"
    assert_eq "${ALL_SKILLS[i]} never tells the reader to delete the file" "0" "${n}"
    assert_contains_file "${ALL_SKILLS[i]} keeps the seeder marker string" "${f}" \
      'managed-by: evo-t1-coder-stack'
    assert_contains_file "${ALL_SKILLS[i]} says ownership moves by marker deletion" "${f}" \
      'delete[^.]*marker'
    assert_contains_file "${ALL_SKILLS[i]} hiding names the skills table" "${f}" '\[skills\]'
    assert_contains_file "${ALL_SKILLS[i]} names the disabled knob" "${f}" \
      'disabled[[:space:]]*=[[:space:]]*\['
  done
}

@test "payload: the body names the tool that runs the commands it shows for both consumers" {
  # A command written inline in a skill body runs nothing: it reaches the model
  # as literal text. These payloads show indented command blocks, so the intro
  # has to name run_terminal_command for the CLI and execute for the Coder
  # Agents chat agent, or the model narrates the steps instead of running them
  # and the operator believes the workflow was performed.
  local i f
  for i in "${!ALL_SKILLS[@]}"; do
    f="$(payload_path "${ALL_SKILLS[i]}")"
    assert_contains_file "${ALL_SKILLS[i]} names the CLI terminal tool" "${f}" 'run_terminal_command'
    assert_contains_file "${ALL_SKILLS[i]} names the chat-side shell tool" "${f}" 'execute'
    assert_match "${ALL_SKILLS[i]} ties the two tools to the two consumers" \
      'run_terminal_command[^!]{0,120}execute|execute[^!]{0,120}run_terminal_command' \
      "$(payload_prose "${f}")"
  done
}

@test "payload: every skill names the two homes as a pair and disowns .grok/skills for the chat agent" {
  # The measured split: the CLI discovers from <repo_root>/.grok/skills/,
  # ~/.grok/skills/ and ~/.agents/skills/, while the chat agent reads ONLY
  # ~/.coder/skills/. A skill that names one home has a consumer that never sees
  # it, and a payload that recommends a .grok/skills copy without saying so
  # ships a skill the chat side cannot invoke. Naming .grok/skills is legal -
  # lying about who reads it is not.
  local i f n
  for i in "${!ALL_SKILLS[@]}"; do
    f="$(payload_path "${ALL_SKILLS[i]}")"
    assert_contains_file "${ALL_SKILLS[i]} names the CLI-side home" "${f}" \
      '~/\.agents/skills/<[A-Za-z0-9_.-]+>/SKILL\.md'
    assert_contains_file "${ALL_SKILLS[i]} names the chat-side twin" "${f}" \
      '~/\.coder/skills/<[A-Za-z0-9_.-]+>/SKILL\.md'

    if grep -qF -- '.grok/skills' "${f}"; then
      n="$(grep -F -- '.grok/skills' "${f}" |
        grep -Eic '[Cc]hat agent.*reads?.*(only|neither|never)([^[:alpha:]]|$)' || true)"
      if [ "${n}" -eq 0 ]; then
        printf 'FAIL: %s names a .grok/skills path without stating on that line that the\nCoder Agents chat agent does not read it - that consumer reads only ~/.coder/skills/.\n' \
          "${f}" >&2
        grep -nF -- '.grok/skills' "${f}" >&2
        return 1
      fi
    fi
  done
}

@test "payload: every bazel label a skill cites still resolves, and only the stack tier owes one" {
  # These payloads tell an operator to run what they print. A label the tree
  # stopped declaring is a dead end in the first minute, and the only way to
  # catch it before a user does is to resolve every citation against the tree:
  # the root BUILD file carries the //:labels and scripts/<stem>.sh carries the
  # CLI targets, which are the two places a target can come from here.
  #
  # Two tiers, and the seed body that delivers a payload decides which one it is -
  # this file names no tier list of its own. The trio comes off
  # templates/common/stack-skills.sh.tftpl and works ON this stack, so it names
  # this stack's own CLIs and is answerable for them. The quartet comes off
  # stack-fleet.sh.tftpl and is seeded into every workspace of every repository, so
  # no target this repo declares can be its requirement: a runbook that demanded
  # //:test-fast was a runbook that only worked in one repository. What the general
  # tier owes instead is a way to a gate - it either tells the reader where a
  # repository keeps its own, or it spells the label as a placeholder the reader
  # fills in. Never one fixed label as THE gate.
  #
  # A third tier, same rule as the general one: a payload off
  # templates/common/stack-repo-skills.sh.tftpl is staged once here and copied into each
  # repository's own .grok/skills/, so this repo's targets are not its requirement either.
  # It owes the same thing - a way to the reader's own gate, or a placeholder label - and it
  # never owes a label this repo happens to declare.
  [[ -f "${REPO_ROOT}/BUILD.bazel" ]] ||
    skip "the root BUILD file is not in this suite's runfiles (//:bazel_files)"

  local i name f tokens resolvable token stem label bad missing required tier prose
  for i in "${!GUARD_SKILLS[@]}"; do
    name="${GUARD_SKILLS[i]}"
    f="$(payload_path "${name}")"
    if grep -qF -- "${name}/SKILL.md" "${SEED}"; then
      tier=stack
    elif grep -qF -- "${name}/SKILL.md" "${FLEET_SEED}"; then
      tier=general
    elif grep -qF -- "${name}/SKILL.md" "${REPO_SEED}"; then
      tier=repository
    elif grep -qF -- "${name}/SKILL.md" "${TRUNK_SEED}"; then
      tier=repository
    elif grep -qF -- "${name}/SKILL.md" "${REFLECT_SEED}"; then
      # The reflection runbook works ON this stack -- it reflects on this stack's own
      # sessions and edits this stack's seeds -- so it owes this stack's targets the same
      # way the trio does, even though it rides a body of its own.
      tier=stack
    else
      printf 'FAIL: %s is seeded by none of %s, %s, %s, %s or %s, so its tier cannot be read off the tree\n' \
        "${f}" "${SEED}" "${FLEET_SEED}" "${REPO_SEED}" "${TRUNK_SEED}" "${REFLECT_SEED}" >&2
      return 1
    fi

    # The guard rejects a // preceded by a colon or a word char, so an https://
    # URL is not mistaken for a label, and the class carries <> so the generic
    # //scripts:<stem> spelling survives capture.
    tokens="$(grep -oE '(^|[^:/A-Za-z])//([A-Za-z0-9_.-]*):([A-Za-z0-9_.<>-]+)' "${f}" |
      grep -oE '//[A-Za-z0-9_.-]*:[A-Za-z0-9_.<>-]+' | sort -u)"

    case "${tier}" in
      stack)
        # The stack tier is answerable for the targets it exists to drive: the loop
        # below would otherwise pass vacuously on a payload that had quietly dropped
        # every one of them.
        if [ -z "${tokens}" ]; then
          printf 'FAIL: %s is a stack-tier skill and cites no bazel target at all\n' "${f}" >&2
          return 1
        fi
        case "${name}" in
          ez-skillify)
            required="$(printf '%s\n' //:test-fast //scripts:mcp-check //scripts:refresh-configs | sort -u)" ;;
          ez-create-skill)
            required="$(printf '%s\n' //scripts:refresh-configs | sort -u)" ;;
          *)
            required="$(printf '%s\n' //:test-fast | sort -u)" ;;
        esac
        ;;
      general | repository)
        # Nothing this repo declares can be this payload's requirement, so it has to
        # leave the reader holding a gate they can reach: an instruction naming where
        # a repository keeps its own (its CI workflow, Makefile, package.json scripts,
        # or a bazelisk query that reads them out of BUILD files), or a command whose
        # label carries a placeholder. Either is honest; "run the gate" with neither
        # is the sentence that made these runbooks unusable outside this repo.
        prose="$(payload_prose "${f}")"
        if printf '%s\n' "${prose}" | grep -Eiq -- \
          'discover[^.]{0,140}(gate|command|target|test)|read[^.]{0,140}(BUILD\.bazel|package\.json|Makefile|CI workflow)|(repo|repository).s own (gate|test|lint|command)|CI workflow|Makefile|package\.json|bazelisk query'; then
          required=""
        elif [ -z "${tokens}" ]; then
          printf 'FAIL: %s is seeded %s-tier but says nothing about how the reader finds this repository'"'"'s own gate, and prints no command either\n' \
            "${f}" "${tier}" >&2
          return 1
        else
          case "${tokens}" in
            *'<'*)
              required="" ;;
            *)
              printf 'FAIL: %s is seeded %s-tier and states %sas its gate with neither a discovery instruction nor a placeholder label the reader fills in\n' \
                "${f}" "${tier}" "$(printf '%s ' "${tokens}")" >&2
              return 1 ;;
          esac
        fi
        ;;
    esac

    if [ -n "${required}" ]; then
      missing="$(comm -23 <(printf '%s\n' "${required}") <(printf '%s\n' "${tokens}"))"
      if [ -n "${missing}" ]; then
        printf 'FAIL: %s no longer cites: %s\n' "${f}" "$(printf '%s ' "${missing}")" >&2
        return 1
      fi
    fi

    # //scripts:<stem> and //tests:bats_<stem>_test are the payloads' generic
    # spellings for a CLI target and for one bats target, so they are pinned as
    # citations, not resolved as labels. Anything else that reaches the case
    # below has to name a real target in one of the two places it can come from.
    resolvable="$(printf '%s\n' "${tokens}" | grep -v '<' || true)"
    bad=""
    for token in ${resolvable}; do
      case "${token}" in
        //scripts:*)
          stem="${token#//scripts:}"
          [[ -f "${REPO_ROOT}/scripts/${stem}.sh" ]] ||
            bad="${bad}${token} (no scripts/${stem}.sh in the tree)"$'\n'
          ;;
        //:*)
          label="${token#//}"
          label="${label#:}"
          # The closing quote is part of the needle: name = "lint" must not be
          # satisfied by a longer target name beside it.
          grep -qF -- "name = \"${label}\"" "${REPO_ROOT}/BUILD.bazel" ||
            bad="${bad}${token} (no name = \"${label}\" in the root BUILD file)"$'\n'
          ;;
        *)
          bad="${bad}${token} (neither a root label nor a //scripts CLI)"$'\n'
          ;;
      esac
    done
    if [ -n "${bad}" ]; then
      printf 'FAIL: %s cites a target that does not resolve:\n%s' "${f}" "${bad}" >&2
      return 1
    fi

    # A cited target has to travel in the runnable form, not as a bare mention:
    # `bazelisk test` / `bazelisk run` is what makes it a step an agent runs. A
    # general-tier payload that names no label owes no such line - it owes the
    # discovery instruction checked above instead.
    if [ -n "${tokens}" ]; then
      assert_contains_file "${ALL_SKILLS[i]} shows the labels as commands to run" "${f}" \
        'bazelisk (test|run) //'
    fi
  done
}

@test "payload: every doc a skill points at is still in the checkout" {
  # A skill that cites a doc which no longer exists sends the reader looking for
  # an answer nobody wrote. Citations resolve at the repo root or under docs/,
  # and only there. README.md and AGENTS.md travel with this suite through
  # //:entry_docs, so a root that resolved above always carries them: a missing
  # one is the citation breaking, not the runfiles being thin.
  [[ -f "${REPO_ROOT}/README.md" ]] || {
    printf 'FAIL: README.md is not reachable from %s - the runfiles lost //:entry_docs\n' \
      "${REPO_ROOT}" >&2
    return 1; }
  [[ -f "${REPO_ROOT}/AGENTS.md" ]] || {
    printf 'FAIL: AGENTS.md is not reachable from %s - the runfiles lost //:entry_docs\n' \
      "${REPO_ROOT}" >&2
    return 1; }

  local i f cited name path unresolved want missing total=0 count
  for i in "${!ALL_SKILLS[@]}"; do
    f="$(payload_path "${ALL_SKILLS[i]}")"
    # Two segments at most, so a config path or a notes path is not mistaken for
    # a doc citation; SKILL.md is the artifact every skill writes and MEMORY.md is
    # the memory file /ez-learn maintains upstream, so neither is a doc here.
    cited="$(grep -oE '[A-Za-z0-9._/-]+\.md' "${f}" |
      grep -E '^([A-Za-z0-9._-]+|docs/[A-Za-z0-9._-]+)\.md$' |
      grep -vxE 'SKILL\.md|MEMORY\.md' | sed 's|^docs/||' | sort -u)"
    count="$(printf '%s\n' "${cited}" | grep -c . || true)"
    total=$((total + ${count:-0}))

    case "${ALL_SKILLS[i]}" in
      ez-create-skill) want="$(printf '%s\n' grok-build-and-agents.md | sort -u)" ;;
      feature-implementation)
        # The rule it tells the parent to obey before the first edit.
        want="$(printf '%s\n' branching.md | sort -u)" ;;
      *) want="" ;;
    esac
    missing="$(comm -23 <(printf '%s\n' "${want}") <(printf '%s\n' "${cited}"))"
    if [ -n "${missing}" ]; then
      printf 'FAIL: %s no longer points at: %s\n' "${f}" "$(printf '%s ' "${missing}")" >&2
      return 1
    fi

    unresolved=""
    for name in ${cited}; do
      path="${REPO_ROOT}/${name}"
      [[ -f "${path}" ]] || path="${REPO_ROOT}/docs/${name}"
      [[ -f "${path}" ]] || unresolved="${unresolved}${name}"$'\n'
    done
    if [ -n "${unresolved}" ]; then
      printf 'FAIL: %s cites a doc that is in neither the root nor docs/:\n%s' \
        "${f}" "${unresolved}" >&2
      return 1
    fi
  done
  # Non-vacuity: the payloads have to point at the docs tree at all, or the loop
  # above passes on a set of payloads that had quietly stopped citing anything.
  [ "${total}" -gt 0 ] || {
    printf 'FAIL: none of the seven payloads cites a doc any more\n' >&2
    return 1; }
}

# ---------------------------------------------------------------------------
# The quartet's own seam: how four more payloads reach the two homes.
# ---------------------------------------------------------------------------

@test "fleet payloads: the quartet names the local lanes, its own slash form, and the depth-1 spawn rule" {
  # These four are parent-side runbooks: they tell the reader to fan children
  # out, so the three lanes that decide WHERE a fan-out lands (agent-swarm for
  # independent writers, agent-explore for pure mapping, agent-review for the
  # mandatory independent pass) have to be named by every one of them, and no
  # cloud id may appear anywhere - the aliases in litellm/config.yaml are the
  # only transport this stack has. And a depth-1 child may spawn spawn_subagent
  # for read-only mappers only, and only when it ships no file of its own, so a
  # payload that let a child fan out writers would teach a call the tools lists
  # never grant it.
  local i f name prose n
  for i in "${!FLEET_SKILLS[@]}"; do
    name="${FLEET_SKILLS[i]}"
    f="$(payload_path "${name}")"
    prose="$(payload_prose "${f}")"

    n="$(grep -Eic -- 'grok-|claude-|gpt-|gemini-|llama-|mistral-' "${f}" || true)"
    assert_eq "${name} names no cloud model id" "0" "${n}"
    assert_contains_file "${name} names the fan-out lane" "${f}" 'agent-swarm'
    assert_contains_file "${name} names the mapping lane" "${f}" 'agent-explore'
    assert_contains_file "${name} names the review lane" "${f}" 'agent-review'
    assert_match "${name} says a depth-1 child may spawn the read-only mappers" \
      'depth-1 child may spawn .spawn_subagent.' "${prose}"
    assert_match "${name} states its own slash form with its argument" \
      "/${name} <" "${prose}"
    assert_match "${name} hands the split to /ez-micro-plan" '/ez-micro-plan' "${prose}"
  done
}

@test "fleet-skills feed: both twins feed the quartet into the stack_fleet body alone, chomped" {
  # Same two failures the trio pins: a key moved behind a local. stops being
  # counted by either byte reader, so the payload rides the argument while the
  # ceiling guard cannot see it; and a copy left in the coder_agent.main
  # startup_script map ships the bytes twice, spending the headroom the separate
  # coder_script was cut to buy. chomp, because the seeded file must not grow a
  # trailing blank line that drifts the marker off the shape these tests parse.
  local twin block agent i key name total
  for twin in "${REPO_ROOT}/templates/workspace" "${REPO_ROOT}/templates/devcontainer"; do
    block="$(main_block "${twin}/main.tf" coder_script stack_fleet)"
    [ -n "${block}" ] || {
      printf 'FAIL: %s has no coder_script "stack_fleet" block\n' "${twin}/main.tf" >&2
      return 1; }
    assert_match "${twin} renders the quartet from the shared fleet body" \
      'script = templatefile\("\$\{path\.module\}/stack-fleet\.sh\.tftpl"' "${block}"
    agent="$(main_block "${twin}/main.tf" coder_agent main)"
    for i in "${!FLEET_KEYS[@]}"; do
      key="${FLEET_KEYS[i]}"
      name="${FLEET_SKILLS[i]}"
      assert_match "${twin} chomps ${key} from its payload, inside the block" \
        "${key}[[:space:]]+=[[:space:]]+chomp\(file\(\"\\\$\{path\.module\}/${name}\.SKILL\.md\"\)\)" "${block}"
      total="$(grep -cF -- "${key}" "${twin}/main.tf" || true)"
      assert_eq "${twin} feeds ${key} exactly once, out of the startup map" "1" "${total}"
      if printf '%s' "${agent}" | grep -Fq -- "${key}"; then
        printf 'FAIL: %s still inlines %s into coder_agent.main startup_script\n' \
          "${twin}/main.tf" "${key}" >&2
        return 1
      fi
    done
  done
}

@test "fleet-skills size: the quartet is measured inside the stack_fleet body in both twins" {
  # The guard that keeps the escape hatch honest, for the second body: a payload
  # startup_size.awk emits no record for is a payload nobody sizes, and it shows
  # up as a workspace that fails to boot with "A startup script has failed"
  # rather than as a failed push.
  local twin out name tab
  tab="$(printf '\t')"
  [[ -f "${REPO_ROOT}/scripts/lib/startup_size.awk" ]] ||
    skip "startup_size.awk is not reachable under ${REPO_ROOT}/scripts/lib"
  for twin in "${REPO_ROOT}/templates/workspace" "${REPO_ROOT}/templates/devcontainer"; do
    out="$(awk -f "${REPO_ROOT}/scripts/lib/startup_size.awk" "${twin}/main.tf")"
    for name in "${FLEET_SKILLS[@]}"; do
      assert_match "${twin} measures ${name} inside the stack_fleet body" \
        "^stack-fleet\.sh\.tftpl${tab}${name}\.SKILL\.md\$" "${out}"
    done
    assert_not_match "${twin} never reports the fleet body as unmeasurable" \
      "^stack-fleet\.sh\.tftpl${tab}(HEREDOC|OTHER|CLASH)\$" "${out}"
  done
}

@test "fleet-skills seed: each quartet payload reaches the fleet body as its map key, once" {
  # The interpolation is the fleet's heredoc: a key main.tf fills that the body
  # never renders ships an empty SKILL.md while the bytes still travel in the
  # argument, so the size guard stays green and the slash command is simply
  # gone. Twice, and the payload spends the headroom twice.
  [[ -f "${FLEET_SEED}" ]] ||
    skip "the stack_fleet seed body is not reachable at ${FLEET_SEED}"
  local i key n
  for i in "${!FLEET_KEYS[@]}"; do
    key="${FLEET_KEYS[i]}"
    assert_contains_file "${key} is rendered by the fleet body" "${FLEET_SEED}" \
      "\\\$\{${key}\}"
    n="$(grep -cF -- "\${${key}}" "${FLEET_SEED}" || true)"
    assert_eq "${key} is rendered exactly once by the fleet body" "1" "${n}"
  done
}

# ---------------------------------------------------------------------------
# The reflection family's own seam: the three payloads that left the shared body
# for a coder_script of their own. Same invariants the bodies above pin, read off
# REFLECT_SEED, because a payload nobody seeds is a slash command that is simply
# gone and a home copy that never appears on a fresh workspace.
# ---------------------------------------------------------------------------

# reflect_run_seed <home> -- render the reflection body the way templatefile() does and
# run it as the boot runs it, with HOME at <home>. The three payloads arrive as markers
# rather than as their bytes: what these tests drive is the CLAIM the body prints, and a
# payload that rendered empty would make an ok: false for a reason this body does not
# own. bats_render_tftpl splices in the real templates/common/boot-log.lib.sh and refuses
# a caller that passes its own, so the assertions below read the narration the operator
# reads rather than a stubbed word.
reflect_run_seed() {
  local home="${1}" rendered="${BATS_TEST_TMPDIR}/reflect-seed.sh"
  bats_render_tftpl "${REFLECT_SEED}" "${rendered}" \
    reflect_and_evolve_skill="SEEDED reflect_and_evolve_skill" \
    reflect_and_evolve_checklist="SEEDED reflect_and_evolve_checklist" \
    reflect_and_evolve_session_signals="SEEDED reflect_and_evolve_session_signals" ||
    return 1
  run env HOME="${home}" sh "${rendered}"
}

@test "reflect seed: a home it cannot write closes at zero ok, not at the files it skipped" {
  # The lie this pins. Only the mkdir runs with its errors quieted -- the cat keeps its
  # stderr, which is where a refused write belongs -- so a home this boot cannot write
  # leaves all six files absent, and before the read-back guard the body still counted
  # the three coder writes and closed its log at 'summary: 3 ok': a start log that
  # reports three files it never wrote is what an operator trusts and what costs a day
  # later. HOME is a regular file here so every write fails the same way for any uid: the
  # redirect has no directory to create the file in, and chmod-based fixtures would not
  # bite for root.
  [[ -f "${REFLECT_SEED}" ]] ||
    skip "the reflection seed body is not reachable at ${REFLECT_SEED}"
  local home last n_ok n_warn
  home="${BATS_TEST_TMPDIR}/not-a-home"
  printf 'not a directory\n' >"${home}"
  reflect_run_seed "${home}" || fail "the reflection body could not be rendered"
  [[ "${status}" -eq 0 ]] ||
    fail "an unwritable home took the boot down (status ${status}): ${output}"
  n_ok="$(printf '%s\n' "${output}" | grep -c '^ok: ' || true)"
  assert_eq "a boot that landed nothing claims no write" "0" "${n_ok}"
  n_warn="$(printf '%s\n' "${output}" | grep -c '^warning: ' || true)"
  assert_eq "each of the six writes that landed nothing is a warning" "6" "${n_warn}"
  last="$(printf '%s\n' "${output}" | tail -n 1)"
  assert_match "the summary counts no ok and the six warnings it owes" \
    '^summary: 0 ok, 6 warnings, 0 failed \([+][0-9]+s, reflection runbook\)$' "${last}"
  assert_not_match "the summary never counts a write it did not make" \
    '^summary: [1-9][0-9]* ok' "${output}"
}

@test "reflect seed: each ok names bytes that are really there, and a second run claims none" {
  # The other half of the same claim: the read-back may not turn a healthy boot into a
  # run that says nothing. The first pass owes six ok:, each backed by a file that exists
  # and holds bytes, and an agents twin that cmp matches against the managed copy it came
  # from. The second pass owes silence: the absent-only guard turns every write into a
  # note, so re-running the body must neither claim a write nor complain.
  [[ -f "${REFLECT_SEED}" ]] ||
    skip "the reflection seed body is not reachable at ${REFLECT_SEED}"
  local home i coder agents last
  home="${BATS_TEST_TMPDIR}/home"
  mkdir -p "${home}"
  reflect_run_seed "${home}" || fail "the reflection body could not be rendered"
  [[ "${status}" -eq 0 ]] ||
    fail "a writable home took the boot down (status ${status}): ${output}"
  last="$(printf '%s\n' "${output}" | tail -n 1)"
  assert_match "a first install claims all six writes" \
    '^summary: 6 ok, 0 warnings, 0 failed \([+][0-9]+s, reflection runbook\)$' "${last}"
  for i in "${!REFLECT_TARGETS[@]}"; do
    coder="${home}/.coder/skills/${REFLECT_TARGETS[i]}"
    agents="${home}/.agents/skills/${REFLECT_TARGETS[i]}"
    assert_file_exists "the coder copy of ${REFLECT_TARGETS[i]} is on disk" "${coder}"
    [[ -s "${coder}" ]] || fail "the body claimed ok: for an empty ${REFLECT_TARGETS[i]}"
    assert_file_exists "the agents twin of ${REFLECT_TARGETS[i]} is on disk" "${agents}"
    cmp -s "${coder}" "${agents}" ||
      fail "the body claimed the twin of ${REFLECT_TARGETS[i]} without its bytes"
  done
  reflect_run_seed "${home}" || fail "the second render failed"
  [[ "${status}" -eq 0 ]] ||
    fail "a second run on a seeded home took the boot down (status ${status}): ${output}"
  assert_eq "a second run claims no write" "0" \
    "$(printf '%s\n' "${output}" | grep -c '^ok: ' || true)"
  assert_eq "a second run has nothing to complain about" "0" \
    "$(printf '%s\n' "${output}" | grep -c '^warning: ' || true)"
  assert_eq "a second run notes each copy it left alone" "6" \
    "$(printf '%s\n' "${output}" | grep -c '^note: ' || true)"
  last="$(printf '%s\n' "${output}" | tail -n 1)"
  assert_match "a second run closes at zero of everything" \
    '^summary: 0 ok, 0 warnings, 0 failed \([+][0-9]+s, reflection runbook\)$' "${last}"
}

@test "reflect seed: a target that pre-exists as a directory is never claimed as written" {
  # -s is true for a DIRECTORY: a directory's st_size is the block size, 4096, so the
  # read-back that asked only for bytes claimed a write over a path the cat could not
  # open. With all three coder targets sitting as directories the boot printed three
  # 'Is a directory' errors, three ok: lines, and closed at 'summary: 3 ok, 3 warnings'
  # for three files that did not exist on disk. The claim needs a regular file too.
  [[ -f "${REFLECT_SEED}" ]] ||
    skip "the reflection seed body is not reachable at ${REFLECT_SEED}"
  local home last
  home="${BATS_TEST_TMPDIR}/dir-home"
  mkdir -p "${home}/.coder/skills/reflect-and-evolve/SKILL.md" \
    "${home}/.coder/skills/reflect-and-evolve/scripts/session_signals.py" \
    "${home}/.coder/skills/reflect-and-evolve/references/checklist.md"
  reflect_run_seed "${home}" || fail "the reflection body could not be rendered"
  [[ "${status}" -eq 0 ]] ||
    fail "a directory in a file's place took the boot down (status ${status}): ${output}"
  assert_eq "a directory is not a write, so the boot claims none" "0" \
    "$(printf '%s\n' "${output}" | grep -c '^ok: ' || true)"
  assert_not_match "no ok: names a payload this home holds as a directory" \
    '^ok: .*(SKILL\.md|session_signals\.py|checklist\.md)' "${output}"
  last="$(printf '%s\n' "${output}" | tail -n 1)"
  assert_match "the summary counts all six writes that landed nothing" \
    '^summary: 0 ok, 6 warnings, 0 failed \([+][0-9]+s, reflection runbook\)$' "${last}"
}

@test "reflect seed: a warning names every payload that is sitting as a directory" {
  # The other half of the same run: a boot that claims nothing still has to say which
  # file it could not land, or the operator reads six bare warnings and hunts for the
  # path in a start log that never names one.
  [[ -f "${REFLECT_SEED}" ]] ||
    skip "the reflection seed body is not reachable at ${REFLECT_SEED}"
  local home i name
  home="${BATS_TEST_TMPDIR}/dir-home-named"
  mkdir -p "${home}/.coder/skills/reflect-and-evolve/SKILL.md" \
    "${home}/.coder/skills/reflect-and-evolve/scripts/session_signals.py" \
    "${home}/.coder/skills/reflect-and-evolve/references/checklist.md"
  reflect_run_seed "${home}" || fail "the reflection body could not be rendered"
  for i in "${!REFLECT_TARGETS[@]}"; do
    name="$(basename "${REFLECT_TARGETS[i]}")"
    name="${name//[.]/\\.}"
    assert_match "a warning names ${REFLECT_TARGETS[i]} as the file that did not land" \
      "^warning: .*${name} did not land in the coder skills home$" "${output}"
  done
}

@test "reflect seed: each coder read-back requires a regular file, not merely bytes" {
  # The byte test alone cannot tell a file from a directory, so the claim is pinned in
  # the body as well as driven against a directory fixture above: every managed copy is
  # read back as a regular file AND as holding bytes.
  [[ -f "${REFLECT_SEED}" ]] ||
    skip "the reflection seed body is not reachable at ${REFLECT_SEED}"
  local i target n
  for i in "${!REFLECT_TARGETS[@]}"; do
    target="${REFLECT_TARGETS[i]//[.]/\\.}"
    assert_contains_file "reflect ${REFLECT_TARGETS[i]} read-back asks for a regular file" \
      "${REFLECT_SEED}" \
      '^  if \[ -f "\$HOME/\.coder/skills/'"${target}"'" \] &&$'
    assert_contains_file "reflect ${REFLECT_TARGETS[i]} read-back still asks for bytes" \
      "${REFLECT_SEED}" \
      '^    \[ -s "\$HOME/\.coder/skills/'"${target}"'" \]; then$'
  done
  n="$(grep -cE '^  if \[ -s "\$HOME/\.coder/skills/[^"]*" \]; then$' "${REFLECT_SEED}" || true)"
  assert_eq "no coder write is read back by bytes alone" "0" "${n}"
}

@test "reflect seed: a zero-byte sweeper is rewritten, not left alone as the operator's own" {
  # A boot killed mid-write leaves a 0-byte file, and `[ ! -f ]` called that present: the
  # next boot printed 'note: ... left alone, the operator's own' and closed at
  # 'summary: 4 ok, 0 warnings, 0 failed' with the sweeper still empty. The runbook's step
  # 1 then execs that file and gets nothing at all with exit 0, which is how a silently
  # dead reflection runbook reads. No bytes is absent for a file this seed owns.
  [[ -f "${REFLECT_SEED}" ]] ||
    skip "the reflection seed body is not reachable at ${REFLECT_SEED}"
  local home coder agents last
  home="${BATS_TEST_TMPDIR}/zero-sweeper"
  mkdir -p "${home}/.coder/skills/reflect-and-evolve/scripts" \
    "${home}/.agents/skills/reflect-and-evolve/scripts"
  : >"${home}/.coder/skills/reflect-and-evolve/scripts/session_signals.py"
  : >"${home}/.agents/skills/reflect-and-evolve/scripts/session_signals.py"
  reflect_run_seed "${home}" || fail "the reflection body could not be rendered"
  [[ "${status}" -eq 0 ]] ||
    fail "an empty sweeper took the boot down (status ${status}): ${output}"
  last="$(printf '%s\n' "${output}" | tail -n 1)"
  assert_match "the boot repairs both empty copies and claims all six writes" \
    '^summary: 6 ok, 0 warnings, 0 failed \([+][0-9]+s, reflection runbook\)$' "${last}"
  coder="${home}/.coder/skills/reflect-and-evolve/scripts/session_signals.py"
  agents="${home}/.agents/skills/reflect-and-evolve/scripts/session_signals.py"
  [[ -s "${coder}" ]] || fail "the boot left the coder sweeper at zero bytes"
  [[ -s "${agents}" ]] || fail "the boot left the agents sweeper at zero bytes"
  cmp -s "${coder}" "${agents}" ||
    fail "the sweeper twin was claimed without the managed copy's bytes"
  assert_eq "an empty file is never called the operator's own" "0" \
    "$(printf '%s\n' "${output}" | grep -c 'left alone' || true)"
}

@test "reflect seed: six zero-byte files are repaired in every position, not just the sweeper" {
  # The same guard on all six paths: the runbook and the checklist are as empty after a
  # killed boot as the sweeper, and a chat agent that reads a 0-byte SKILL.md reports the
  # skill as missing rather than as broken.
  [[ -f "${REFLECT_SEED}" ]] ||
    skip "the reflection seed body is not reachable at ${REFLECT_SEED}"
  local home i coder agents
  home="${BATS_TEST_TMPDIR}/zero-all"
  for i in "${!REFLECT_TARGETS[@]}"; do
    mkdir -p "$(dirname "${home}/.coder/skills/${REFLECT_TARGETS[i]}")" \
      "$(dirname "${home}/.agents/skills/${REFLECT_TARGETS[i]}")"
    : >"${home}/.coder/skills/${REFLECT_TARGETS[i]}"
    : >"${home}/.agents/skills/${REFLECT_TARGETS[i]}"
  done
  reflect_run_seed "${home}" || fail "the reflection body could not be rendered"
  assert_match "every empty copy is written again" \
    '^summary: 6 ok, 0 warnings, 0 failed \([+][0-9]+s, reflection runbook\)$' \
    "$(printf '%s\n' "${output}" | tail -n 1)"
  for i in "${!REFLECT_TARGETS[@]}"; do
    coder="${home}/.coder/skills/${REFLECT_TARGETS[i]}"
    agents="${home}/.agents/skills/${REFLECT_TARGETS[i]}"
    [[ -s "${coder}" ]] || fail "${REFLECT_TARGETS[i]} is still empty in the coder home"
    [[ -s "${agents}" ]] || fail "${REFLECT_TARGETS[i]} is still empty in the agents home"
  done
}

@test "reflect seed: an empty twin is re-copied while the managed copy is left alone" {
  # The twin side of the guard, isolated: the managed copy carries bytes, so it is the
  # operator's own and must not be rewritten, while the 0-byte twin is a write that never
  # landed and owes exactly one ok:.
  [[ -f "${REFLECT_SEED}" ]] ||
    skip "the reflection seed body is not reachable at ${REFLECT_SEED}"
  local home coder agents last
  home="${BATS_TEST_TMPDIR}/zero-twin"
  mkdir -p "${home}"
  reflect_run_seed "${home}" || fail "the reflection body could not be rendered"
  coder="${home}/.coder/skills/reflect-and-evolve/references/checklist.md"
  agents="${home}/.agents/skills/reflect-and-evolve/references/checklist.md"
  : >"${agents}"
  reflect_run_seed "${home}" || fail "the second render failed"
  last="$(printf '%s\n' "${output}" | tail -n 1)"
  assert_match "one empty twin is the one write this run claims" \
    '^summary: 1 ok, 0 warnings, 0 failed \([+][0-9]+s, reflection runbook\)$' "${last}"
  cmp -s "${coder}" "${agents}" ||
    fail "the empty twin came back without the managed copy's bytes"
  assert_eq "the copy that holds bytes is left alone, not rewritten" "1" \
    "$(printf '%s\n' "${output}" | grep -c 'checklist\.md left alone, the coder copy' || true)"
}

@test "reflect seed: a runbook the operator edited comes back untouched" {
  # The half that keeps the no-bytes fix from over-reaching: content is the operator's
  # own, however unlike the payload it reads, and a boot that rewrote it would silently
  # delete a season of the operator's own reflections.
  [[ -f "${REFLECT_SEED}" ]] ||
    skip "the reflection seed body is not reachable at ${REFLECT_SEED}"
  local home coder mine last
  home="${BATS_TEST_TMPDIR}/operator-home"
  mkdir -p "${home}"
  reflect_run_seed "${home}" || fail "the reflection body could not be rendered"
  coder="${home}/.coder/skills/reflect-and-evolve/SKILL.md"
  mine="${BATS_TEST_TMPDIR}/operator-runbook.md"
  printf '# my own runbook\n\noperator text, nothing like the payload\n' >"${mine}"
  cp "${mine}" "${coder}"
  reflect_run_seed "${home}" || fail "the second render failed"
  [[ "${status}" -eq 0 ]] ||
    fail "an edited runbook took the boot down (status ${status}): ${output}"
  cmp -s "${mine}" "${coder}" ||
    fail "the boot wrote over the operator's own runbook"
  assert_not_match "the seeded payload is not restored behind the operator's back" \
    'SEEDED reflect_and_evolve_skill' "$(cat "${coder}")"
  last="$(printf '%s\n' "${output}" | tail -n 1)"
  assert_match "a home with content in it claims no write" \
    '^summary: 0 ok, 0 warnings, 0 failed \([+][0-9]+s, reflection runbook\)$' "${last}"
  assert_eq "the boot says whose runbook it left alone" "1" \
    "$(printf '%s\n' "${output}" | grep -c 'SKILL\.md left alone, the coder copy' || true)"
}

@test "reflect seed: an agents twin the operator edited is theirs too" {
  # The same ceiling on the twin side: rewriting a 0-byte twin is the fix, rewriting a
  # twin that carries the operator's bytes would be the bug, so the guard has to read
  # bytes before it copies over a twin it did not land itself.
  [[ -f "${REFLECT_SEED}" ]] ||
    skip "the reflection seed body is not reachable at ${REFLECT_SEED}"
  local home agents mine last
  home="${BATS_TEST_TMPDIR}/operator-twin"
  mkdir -p "${home}"
  reflect_run_seed "${home}" || fail "the reflection body could not be rendered"
  agents="${home}/.agents/skills/reflect-and-evolve/scripts/session_signals.py"
  mine="${BATS_TEST_TMPDIR}/operator-sweeper.py"
  printf '# operator sweeper\nprint("mine")\n' >"${mine}"
  cp "${mine}" "${agents}"
  reflect_run_seed "${home}" || fail "the second render failed"
  cmp -s "${mine}" "${agents}" ||
    fail "the boot wrote over the operator's own twin"
  assert_not_match "the managed payload is not copied back over the twin" \
    'SEEDED reflect_and_evolve_session_signals' "$(cat "${agents}")"
  last="$(printf '%s\n' "${output}" | tail -n 1)"
  assert_match "a twin with content is left alone, not copied" \
    '^summary: 0 ok, 0 warnings, 0 failed \([+][0-9]+s, reflection runbook\)$' "${last}"
}

# The four plants an adversary drive put under this body, each reproduced in a scratch
# home: a managed path handed to the boot as a link. cat and cp both follow a link and so
# do -f, -s and cmp, so every one of these printed ok: (or the note that stands in for it)
# while the bytes landed outside the two skill homes this body owns. The refusal is one
# counted error: per arm, ahead of any -f/-s test, mirroring the "%s is a symlink" refusal
# the sweeper makes at a session file it is handed as a link.

@test "reflect seed: a coder target aimed at a foreign file is refused, not written through" {
  # The planted link, aimed at a file outside both homes that holds no bytes. The guard
  # that asked -f and -s first read that empty file as a write that never landed and
  # rewrote it: the boot printed 'ok: reflect-and-evolve SKILL.md written into the coder
  # skills home', closed at 'summary: 6 ok, 0 warnings, 0 failed', and the file this body
  # does not own grew to the size of the runbook.
  [[ -f "${REFLECT_SEED}" ]] ||
    skip "the reflection seed body is not reachable at ${REFLECT_SEED}"
  local home outside last
  home="${BATS_TEST_TMPDIR}/link-zero"
  outside="${BATS_TEST_TMPDIR}/victim-zero.md"
  mkdir -p "${home}/.coder/skills/reflect-and-evolve"
  : >"${outside}"
  ln -s "${outside}" "${home}/.coder/skills/reflect-and-evolve/SKILL.md"
  reflect_run_seed "${home}" || fail "the reflection body could not be rendered"
  [[ "${status}" -eq 0 ]] ||
    fail "a refused write must not take the boot down (status ${status}): ${output}"
  [[ ! -s "${outside}" ]] ||
    fail "the body wrote through a planted link: ${outside} holds $(wc -c <"${outside}") bytes"
  assert_not_match "the coder write is not claimed over a link" \
    '^ok: reflect-and-evolve SKILL\.md written into the coder skills home' "${output}"
  assert_not_match "and no twin is claimed out of a managed copy that is a link" \
    '^ok: reflect-and-evolve twin copied into the agents skills home' "${output}"
  assert_match "the refusal says the path is a symlink" \
    '^error: reflect-and-evolve SKILL\.md in the coder skills home is a symlink' "${output}"
  last="$(printf '%s\n' "${output}" | tail -n 1)"
  assert_match "the summary counts both refusals this plant earns" \
    '^summary: 4 ok, 0 warnings, 2 failed \([+][0-9]+s, reflection runbook\)$' "${last}"
}

@test "reflect seed: a dangling link at a coder target creates nothing outside the homes" {
  # Same plant with nothing at the other end: -f and -s both answered absent, so the guard
  # ran and the cat CREATED the file the link named. A payload landing outside the home is
  # the whole finding here, so the file has to still be absent afterwards.
  [[ -f "${REFLECT_SEED}" ]] ||
    skip "the reflection seed body is not reachable at ${REFLECT_SEED}"
  local home outside last
  home="${BATS_TEST_TMPDIR}/link-dangling"
  outside="${BATS_TEST_TMPDIR}/victim-dangling.md"
  mkdir -p "${home}/.coder/skills/reflect-and-evolve/references"
  ln -s "${outside}" "${home}/.coder/skills/reflect-and-evolve/references/checklist.md"
  reflect_run_seed "${home}" || fail "the reflection body could not be rendered"
  [[ "${status}" -eq 0 ]] ||
    fail "a dangling link took the boot down (status ${status}): ${output}"
  [[ ! -e "${outside}" ]] ||
    fail "a dangling link was written through: ${outside} holds $(wc -c <"${outside}") bytes"
  assert_not_match "the checklist write is not claimed over a dangling link" \
    '^ok: reflect-and-evolve checklist\.md written into the coder skills home' "${output}"
  assert_not_match "and neither is its twin" \
    '^ok: reflect-and-evolve checklist\.md twin copied into the agents skills home' "${output}"
  assert_match "the refusal names the checklist it refused to land" \
    '^error: reflect-and-evolve checklist\.md in the coder skills home is a symlink' "${output}"
  last="$(printf '%s\n' "${output}" | tail -n 1)"
  assert_match "the summary counts both refusals this plant earns" \
    '^summary: 4 ok, 0 warnings, 2 failed \([+][0-9]+s, reflection runbook\)$' "${last}"
}

@test "reflect seed: an agents twin aimed outside is refused before the cp" {
  # The twin side, which the read-back could never catch: cp follows the link and cmp
  # follows it right after, so a cp that landed the managed bytes outside satisfied cmp
  # exactly as an honest twin does and the boot printed 'ok: ... twin copied'. The twin is
  # planted over one the first pass landed, so the managed copy this one copies from is a
  # regular file and only the destination is linked.
  [[ -f "${REFLECT_SEED}" ]] ||
    skip "the reflection seed body is not reachable at ${REFLECT_SEED}"
  local home outside last
  home="${BATS_TEST_TMPDIR}/link-twin"
  outside="${BATS_TEST_TMPDIR}/victim-twin.py"
  mkdir -p "${home}"
  reflect_run_seed "${home}" || fail "the reflection body could not be rendered"
  [[ "${status}" -eq 0 ]] ||
    fail "a first install failed (status ${status}): ${output}"
  rm -f "${home}/.agents/skills/reflect-and-evolve/scripts/session_signals.py"
  ln -s "${outside}" "${home}/.agents/skills/reflect-and-evolve/scripts/session_signals.py"
  reflect_run_seed "${home}" || fail "the second render failed"
  [[ "${status}" -eq 0 ]] ||
    fail "a refused twin took the boot down (status ${status}): ${output}"
  [[ ! -e "${outside}" ]] ||
    fail "the cp wrote through the twin link: ${outside} holds $(wc -c <"${outside}") bytes"
  assert_not_match "the twin is not claimed over a link cmp cannot see through" \
    '^ok: session_signals\.py twin copied into the agents skills home' "${output}"
  assert_match "the refusal names the twin it did not copy" \
    '^error: session_signals\.py twin, or the coder copy behind it, is a symlink' "${output}"
  last="$(printf '%s\n' "${output}" | tail -n 1)"
  assert_match "the summary counts the one refusal, the five notes claim nothing" \
    '^summary: 0 ok, 0 warnings, 1 failed \([+][0-9]+s, reflection runbook\)$' "${last}"
}

@test "reflect seed: a link to a foreign file is never the operator's own copy" {
  # The note that lied. -f and -s both answered through the link, so the guard called the
  # path content the operator wrote and printed 'note: ... left alone, the coder copy is
  # the operator's own' while no regular file for that payload existed in the home at all.
  # Nothing this body manages can arrive as a link, so a link is never the operator's own.
  [[ -f "${REFLECT_SEED}" ]] ||
    skip "the reflection seed body is not reachable at ${REFLECT_SEED}"
  local home outside last
  home="${BATS_TEST_TMPDIR}/link-foreign"
  outside="${BATS_TEST_TMPDIR}/victim-foreign.md"
  mkdir -p "${home}/.coder/skills/reflect-and-evolve"
  printf 'a file this body does not own\n' >"${outside}"
  ln -s "${outside}" "${home}/.coder/skills/reflect-and-evolve/SKILL.md"
  reflect_run_seed "${home}" || fail "the reflection body could not be rendered"
  [[ "${status}" -eq 0 ]] ||
    fail "a foreign file behind a link took the boot down (status ${status}): ${output}"
  [[ "$(cat "${outside}")" == 'a file this body does not own' ]] ||
    fail "the body wrote through a planted link: ${outside} holds $(cat "${outside}")"
  [[ -L "${home}/.coder/skills/reflect-and-evolve/SKILL.md" ]] ||
    fail "the boot replaced the planted link instead of leaving it as it found it"
  assert_not_match "a link is not content the operator wrote" \
    'SKILL\.md left alone, the coder copy is the operator.s own' "${output}"
  assert_not_match "and the payload is not claimed as written beside it" \
    '^ok: reflect-and-evolve SKILL\.md written into the coder skills home' "${output}"
  assert_match "the refusal names the link" \
    '^error: reflect-and-evolve SKILL\.md in the coder skills home is a symlink' "${output}"
  last="$(printf '%s\n' "${output}" | tail -n 1)"
  assert_match "the summary counts both refusals this plant earns" \
    '^summary: 4 ok, 0 warnings, 2 failed \([+][0-9]+s, reflection runbook\)$' "${last}"
}

# The plants one level up: a linked DIRECTORY above a managed file. -L asks the last
# element and nothing else, so each of these four walked past the leaf guards, let mkdir -p
# create the tree at the far end of the link, and closed at 'summary: 6 ok, 0 warnings,
# 0 failed' with every payload sitting outside the two homes this body owns. link_free
# walks every component below $HOME and refuses the shallowest link it finds, which is the
# one component the operator has to repair.

@test "reflect seed: a linked home dot-coder lays no byte beside the link it refused" {
  # ~/.coder itself handed to the boot as a link: all three coder writes and all three
  # twins went through it, and the far end of the link came back holding the runbook, the
  # checklist and the sweeper this workspace was supposed to own.
  [[ -f "${REFLECT_SEED}" ]] ||
    skip "the reflection seed body is not reachable at ${REFLECT_SEED}"
  local home outside last
  home="${BATS_TEST_TMPDIR}/link-coder"
  outside="${BATS_TEST_TMPDIR}/outside-coder"
  mkdir -p "${home}" "${outside}"
  ln -s "${outside}" "${home}/.coder"
  reflect_run_seed "${home}" || fail "the reflection body could not be rendered"
  [[ "${status}" -eq 0 ]] ||
    fail "a linked home directory took the boot down (status ${status}): ${output}"
  assert_eq "nothing was created at the far end of the link" "" \
    "$(find "${outside}" -mindepth 1 -print -quit)"
  assert_eq "and this home holds no payload either" "0" \
    "$(find "${home}" -type f 2>/dev/null | wc -l | tr -d ' ')"
  assert_not_match "no coder write is claimed through the link" \
    '^ok: .*(SKILL\.md|session_signals\.py|checklist\.md) written into the coder skills home' \
    "${output}"
  assert_not_match "and no twin is claimed out of a home that is one link" \
    '^ok: .*twin copied into the agents skills home' "${output}"
  assert_match "the refusal names the linked component, not the file it guards" \
    '^error: .*/\.coder is a symlink; nothing is written through it$' "${output}"
  last="$(printf '%s\n' "${output}" | tail -n 1)"
  assert_match "the summary counts the one refusal the walk made" \
    '^summary: 0 ok, 0 warnings, 1 failed \([+][0-9]+s, reflection runbook\)$' "${last}"
}

@test "reflect seed: a linked coder skills dir is refused before the first mkdir" {
  # ~/.coder/skills as a link, one level deeper and the same escape: the leaf guards ask
  # their own last element, so nothing between here and a payload was ever lstat'd. The
  # mkdir is what made the tree at the far end, so it has to stay unmade.
  [[ -f "${REFLECT_SEED}" ]] ||
    skip "the reflection seed body is not reachable at ${REFLECT_SEED}"
  local home outside last
  home="${BATS_TEST_TMPDIR}/link-coder-skills"
  outside="${BATS_TEST_TMPDIR}/outside-coder-skills"
  mkdir -p "${home}/.coder" "${outside}"
  ln -s "${outside}" "${home}/.coder/skills"
  reflect_run_seed "${home}" || fail "the reflection body could not be rendered"
  [[ "${status}" -eq 0 ]] ||
    fail "a linked skills dir took the boot down (status ${status}): ${output}"
  assert_eq "no mkdir ran through the link" "" \
    "$(find "${outside}" -mindepth 1 -print -quit)"
  assert_not_match "no coder arm claims a write through the link" \
    '^ok: .* written into the coder skills home' "${output}"
  assert_not_match "and no twin arm either" \
    '^ok: .*twin copied into the agents skills home' "${output}"
  assert_match "the refusal names skills as the linked component" \
    '^error: .*/\.coder/skills is a symlink; nothing is written through it$' "${output}"
  last="$(printf '%s\n' "${output}" | tail -n 1)"
  assert_match "the summary counts the one refusal the walk made" \
    '^summary: 0 ok, 0 warnings, 1 failed \([+][0-9]+s, reflection runbook\)$' "${last}"
}

@test "reflect seed: a linked agents home seeds the chat home and copies through nothing" {
  # The CLI home alone: the three coder writes are honest and have to land, so the walk
  # must refuse the twin stage and nothing before it. A cp that went through this link
  # passed cmp as cleanly as an honest twin, which is how the CLI home came to run whatever
  # the link named while the log read 'summary: 6 ok'.
  [[ -f "${REFLECT_SEED}" ]] ||
    skip "the reflection seed body is not reachable at ${REFLECT_SEED}"
  local home outside last
  home="${BATS_TEST_TMPDIR}/link-agents"
  outside="${BATS_TEST_TMPDIR}/outside-agents"
  mkdir -p "${home}" "${outside}"
  ln -s "${outside}" "${home}/.agents"
  reflect_run_seed "${home}" || fail "the reflection body could not be rendered"
  [[ "${status}" -eq 0 ]] ||
    fail "a linked agents home took the boot down (status ${status}): ${output}"
  assert_eq "no twin was copied to the far end of the link" "" \
    "$(find "${outside}" -mindepth 1 -print -quit)"
  assert_not_match "no twin is claimed for a destination behind the link" \
    '^ok: .*twin copied into the agents skills home' "${output}"
  assert_eq "the coder home seeded regardless" "3" \
    "$(printf '%s\n' "${output}" | grep -c '^ok: .* written into the coder skills home$' || true)"
  assert_match "the refusal names the linked component" \
    '^error: .*/\.agents is a symlink; nothing is written through it$' "${output}"
  last="$(printf '%s\n' "${output}" | tail -n 1)"
  assert_match "the summary claims the three writes it made and counts the refusal" \
    '^summary: 3 ok, 0 warnings, 1 failed \([+][0-9]+s, reflection runbook\)$' "${last}"
}

@test "reflect seed: a linked scripts dir is refused over a foreign sweeper behind it" {
  # The component the leaf guards cannot reach at all: only the two nested dirs sit below
  # reflect-and-evolve, and a link at one of them aimed at a file of the attacker's own
  # made the twin cp read THAT file into the CLI home and cmp agree with it. The walk
  # covers the nested dirs, so neither the payload nor the foreign bytes move.
  [[ -f "${REFLECT_SEED}" ]] ||
    skip "the reflection seed body is not reachable at ${REFLECT_SEED}"
  local home outside foreign last
  home="${BATS_TEST_TMPDIR}/link-scripts"
  outside="${BATS_TEST_TMPDIR}/outside-scripts"
  foreign="${outside}/scripts/session_signals.py"
  mkdir -p "${home}/.coder/skills/reflect-and-evolve" "${outside}/scripts"
  printf 'a sweeper this body does not own\n' >"${foreign}"
  ln -s "${outside}/scripts" "${home}/.coder/skills/reflect-and-evolve/scripts"
  reflect_run_seed "${home}" || fail "the reflection body could not be rendered"
  [[ "${status}" -eq 0 ]] ||
    fail "a linked scripts dir took the boot down (status ${status}): ${output}"
  [[ "$(cat "${foreign}")" == 'a sweeper this body does not own' ]] ||
    fail "the body wrote through the planted link: ${foreign} holds $(cat "${foreign}")"
  assert_eq "the far end holds only the plant" "2" \
    "$(find "${outside}" -mindepth 1 | wc -l | tr -d ' ')"
  assert_not_match "the sweeper write is not claimed through the link" \
    '^ok: session_signals\.py written into the coder skills home' "${output}"
  assert_not_match "and no twin copied the foreign bytes into the CLI home" \
    '^ok: session_signals\.py twin copied into the agents skills home' "${output}"
  assert_match "the refusal names the nested dir as the linked component" \
    '^error: .*/reflect-and-evolve/scripts is a symlink; nothing is written through it$' \
    "${output}"
  last="$(printf '%s\n' "${output}" | tail -n 1)"
  assert_match "the summary counts the one refusal the walk made" \
    '^summary: 0 ok, 0 warnings, 1 failed \([+][0-9]+s, reflection runbook\)$' "${last}"
}

@test "reflect seed: both stages walk their managed path before they write anything" {
  # The shape of the walk, pinned where the leaf refusals above are pinned: one helper,
  # called once per stage, each call bailing the body with its own summary rather than
  # writing past a link. $HOME is where the walk stops -- the seed does not own the agent's
  # home, and the boot log lib writes under it.
  [[ -f "${REFLECT_SEED}" ]] ||
    skip "the reflection seed body is not reachable at ${REFLECT_SEED}"
  local n
  n="$(grep -cE '^link_free\(\) \{$' "${REFLECT_SEED}" || true)"
  assert_eq "one helper walks the managed path" "1" "${n}"
  assert_contains_file "the walk lstats each component and counts the refusal" "${REFLECT_SEED}" \
    '^      \[ -L "\$_lf_d" \] && \{$'
  assert_contains_file "the walk refuses through boot_err" "${REFLECT_SEED}" \
    '^        boot_err "\$_lf_d is a symlink; nothing is written through it"$'
  assert_contains_file "the walk climbs one component at a time" "${REFLECT_SEED}" \
    '^      _lf_d="\$\$\{_lf_d%/\*\}"$'
  assert_contains_file "and it stops at the home it does not own" "${REFLECT_SEED}" \
    '^    while \[ "\$_lf_d" != "\$HOME" \]; do$'
  for n in coder agents; do
    assert_contains_file "the ${n} stage walks its nested dirs" "${REFLECT_SEED}" \
      '^if ! link_free "\$HOME/\.('"${n}"')/skills/reflect-and-evolve/scripts" \\$'
    assert_contains_file "and both of them before the first write" "${REFLECT_SEED}" \
      '^  "\$HOME/\.('"${n}"')/skills/reflect-and-evolve/references"; then$'
  done
  n="$(grep -cE '^  boot_summary$' "${REFLECT_SEED}" || true)"
  assert_eq "each walk closes the log it opened" "2" "${n}"
  n="$(grep -cE '^  exit 0$' "${REFLECT_SEED}" || true)"
  assert_eq "and each leaves the boot running" "2" "${n}"
}

@test "reflect seed: the body seeds all three payloads into the coder home only while absent" {
  # The same takeover contract as the shared body: a file that exists WITH bytes belongs
  # to the operator, so a boot must never write over one, and the second line of each
  # guard is what keeps a 0-byte file out of that protection. The sweeper and the
  # checklist land in a subdirectory of the skill, so the mkdir is what makes each write
  # possible.
  [[ -f "${REFLECT_SEED}" ]] ||
    skip "the reflection seed body is not reachable at ${REFLECT_SEED}"
  local i target dir
  for i in "${!REFLECT_TARGETS[@]}"; do
    target="${REFLECT_TARGETS[i]//[.]/\\.}"
    dir="$(dirname "${REFLECT_TARGETS[i]}")"
    dir="${dir//[.]/\\.}"
    # A planted link is refused ahead of both absence tests: -f and -s follow it, so a
    # guard that asked them first could write the payload through the link or call a
    # foreign file the operator's own.
    assert_contains_file "reflect ${REFLECT_TARGETS[i]} coder link refusal" "${REFLECT_SEED}" \
      '^if \[ -L "\$HOME/\.coder/skills/'"${target}"'" \]; then$'
    assert_contains_file "reflect ${REFLECT_TARGETS[i]} coder guard" "${REFLECT_SEED}" \
      '^elif \[ ! -f "\$HOME/\.coder/skills/'"${target}"'" \] \|\|$'
    # No bytes is absent too: a 0-byte file is what a boot killed mid-write leaves, and
    # the operator cannot have authored it, so the guard asks for bytes before it calls
    # the copy the operator's own.
    assert_contains_file "reflect ${REFLECT_TARGETS[i]} coder guard reads no bytes as absent" \
      "${REFLECT_SEED}" \
      '^  \[ ! -s "\$HOME/\.coder/skills/'"${target}"'" \]; then$'
    assert_contains_file "reflect ${REFLECT_TARGETS[i]} coder mkdir" "${REFLECT_SEED}" \
      'mkdir -p "\$HOME/\.coder/skills/'"${dir}"'" 2>/dev/null'
    assert_contains_file "reflect ${REFLECT_TARGETS[i]} coder cat" "${REFLECT_SEED}" \
      'cat >"\$HOME/\.coder/skills/'"${target}"'" '"$(hdoc_open)"
  done
}

@test "reflect seed: every payload arrives through a quoted heredoc whose tag closes alone" {
  # The two failures the shared body pins, for the three that moved. An UNQUOTED
  # delimiter lets the shell expand the $-text the runbook is made of while the boot
  # runs, so the seeded file is not the payload; and a tag that is not exactly twice in
  # the file is a heredoc that never terminates, so the boot swallows the rest of the
  # body and the workspace comes up with a truncated script. And a heredoc that stopped
  # receiving its payload still has a legal opener and closer, so each one is pinned to
  # the map key main.tf is required to fill, or the file that lands is empty.
  [[ -f "${REFLECT_SEED}" ]] ||
    skip "the reflection seed body is not reachable at ${REFLECT_SEED}"
  local i tag key n after
  n="$(grep -cE -- "$(hdoc_open)'[A-Z_]+_EOF'" "${REFLECT_SEED}" || true)"
  assert_eq "the body holds one quoted heredoc per reflection payload" \
    "${#REFLECT_TAGS[@]}" "${n}"
  for i in "${!REFLECT_TAGS[@]}"; do
    tag="${REFLECT_TAGS[i]}"
    key="${REFLECT_KEYS[i]}"
    n="$(grep -cF -- "${tag}" "${REFLECT_SEED}" || true)"
    assert_eq "${tag} appears exactly twice (opener + closer)" "2" "${n}"
    n="$(grep -cF -- "$(hdoc_open)'${tag}'" "${REFLECT_SEED}" || true)"
    assert_eq "${tag} opens quoted exactly once" "1" "${n}"
    n="$(grep -cFx -- "${tag}" "${REFLECT_SEED}" || true)"
    assert_eq "${tag} closes alone on its own line" "1" "${n}"
    after="$(grep -A 1 -F -- "$(hdoc_open)'${tag}'" "${REFLECT_SEED}" | tail -n 1)"
    assert_eq "${tag} is fed by the payload interpolation" "\${${key}}" "${after}"
  done
}

@test "reflect seed: each twin is a cp of the managed coder copy, never a second heredoc" {
  # Two homes, two consumers, ONE file per payload: the ~/.coder copy is what the Coder
  # Agents chat reads and the ~/.agents copy what the Grok Build CLI reads. A second
  # body on the agents side drifts the moment one copy is edited, and first-match-wins
  # dedupe then decides which of the two the CLI actually runs.
  [[ -f "${REFLECT_SEED}" ]] ||
    skip "the reflection seed body is not reachable at ${REFLECT_SEED}"
  local i target dir n
  for i in "${!REFLECT_TARGETS[@]}"; do
    target="${REFLECT_TARGETS[i]//[.]/\\.}"
    dir="$(dirname "${REFLECT_TARGETS[i]}")"
    dir="${dir//[.]/\\.}"
    assert_contains_file "reflect ${REFLECT_TARGETS[i]} agents link refusal" "${REFLECT_SEED}" \
      '^if \[ -L "\$HOME/\.agents/skills/'"${target}"'" \] \|\|$'
    # The twin is a cp of the managed copy, so a managed copy that is itself a link is
    # refused with it: cp and cmp both follow it, and the CLI home would run whatever the
    # link names while the log claimed the copy had landed.
    assert_contains_file "reflect ${REFLECT_TARGETS[i]} coder source link refusal" "${REFLECT_SEED}" \
      '^  \[ -L "\$HOME/\.coder/skills/'"${target}"'" \]; then$'
    assert_contains_file "reflect ${REFLECT_TARGETS[i]} agents guard" "${REFLECT_SEED}" \
      '^elif \[ ! -f "\$HOME/\.agents/skills/'"${target}"'" \] \|\|$'
    assert_contains_file "reflect ${REFLECT_TARGETS[i]} agents guard reads no bytes as absent" \
      "${REFLECT_SEED}" \
      '^  \[ ! -s "\$HOME/\.agents/skills/'"${target}"'" \]; then$'
    assert_contains_file "reflect ${REFLECT_TARGETS[i]} agents mkdir" "${REFLECT_SEED}" \
      'mkdir -p "\$HOME/\.agents/skills/'"${dir}"'" 2>/dev/null'
    assert_contains_file "reflect ${REFLECT_TARGETS[i]} copies the managed coder copy" "${REFLECT_SEED}" \
      'cp "\$HOME/\.coder/skills/'"${target}"'" \\'
    assert_contains_file "reflect ${REFLECT_TARGETS[i]} lands it in the agents home" "${REFLECT_SEED}" \
      '"\$HOME/\.agents/skills/'"${target}"'" 2>/dev/null'
    # No second body, in either spelling.
    n="$(grep -cF -- "cat >\"\$HOME/.agents/skills/" "${REFLECT_SEED}" || true)"
    assert_eq "${REFLECT_TARGETS[i]} never gets its own heredoc on the agents side" "0" "${n}"
  done
  # Six guards, one per write, and an else branch on each that says so in the boot log:
  # the cp runs with its errors quieted, so a seed that did nothing has to be readable
  # as a note rather than as a silence.
  n="$(grep -cE '^elif \[ ! -f "\$HOME/\.(coder|agents)/skills/' "${REFLECT_SEED}" || true)"
  assert_eq "both copies of every payload sit behind their own absent guard" \
    "$((2 * ${#REFLECT_TARGETS[@]}))" "${n}"
  # And ahead of each of those six, one link refusal, counted through boot_err rather
  # than printed and forgotten: a body that refused a write it was asked to make has to
  # close with that write failed.
  n="$(grep -cE '^if \[ -L "\$HOME/\.(coder|agents)/skills/' "${REFLECT_SEED}" || true)"
  assert_eq "both copies of every payload are refused as a link" \
    "$((2 * ${#REFLECT_TARGETS[@]}))" "${n}"
  n="$(grep -cE '^  boot_err "[^"]*is a symlink; nothing is (written|copied) through it"$' \
    "${REFLECT_SEED}" || true)"
  assert_eq "every link refusal is one counted error:" \
    "$((2 * ${#REFLECT_TARGETS[@]}))" "${n}"
  n="$(grep -cE 'boot_note "[^"]*left alone, the coder copy is the operator' "${REFLECT_SEED}" || true)"
  assert_eq "every coder write says the operator's copy is left alone" \
    "${#REFLECT_TARGETS[@]}" "${n}"
  n="$(grep -cE 'boot_note "[^"]*left alone, the agents copy is the operator' "${REFLECT_SEED}" || true)"
  assert_eq "every twin says the same about the agents copy" \
    "${#REFLECT_TARGETS[@]}" "${n}"
}

@test "reflect seed: the file is a plain-ASCII POSIX sh coder_script body" {
  # Coder runs this body through sh, not bash, and the agent receives it as one execve
  # argument: a bashism is a script that dies at boot, and a stray CR or non-ASCII byte
  # reaches every workspace of both templates as mojibake a byte-wise comparison reads as
  # a different file.
  [[ -f "${REFLECT_SEED}" ]] ||
    skip "the reflection seed body is not reachable at ${REFLECT_SEED}"
  local first stray n_cr
  first="$(head -n 1 "${REFLECT_SEED}")"
  assert_eq "it opens with a shebang" '#!/bin/sh' "${first}"

  stray="$(tr -d '\0-\177' <"${REFLECT_SEED}" | wc -c | tr -d ' ')"
  if [ "${stray}" -ne 0 ]; then
    printf 'FAIL: %s holds %s non-ASCII byte(s)\n' "${REFLECT_SEED}" "${stray}" >&2
    LC_ALL=C grep -n '[^ -~]' "${REFLECT_SEED}" >&2
    return 1
  fi
  n_cr="$(grep -c $'\r' "${REFLECT_SEED}" || true)"
  assert_eq "it carries no carriage return" "0" "${n_cr}"
}

@test "reflect feed: both main.tf twins declare the script gated on the workspace start" {
  # A coder_script with no count runs on every plan and re-runs the seed; with no
  # run_on_start the runbook only appears after a manual start, so a freshly started
  # workspace has no /reflect-and-evolve to find. A wrong agent_id sends the script to an
  # agent that does not exist and the apply fails.
  local twin block
  for twin in "${REPO_ROOT}/templates/workspace" "${REPO_ROOT}/templates/devcontainer"; do
    block="$(main_block "${twin}/main.tf" coder_script reflect_and_evolve)"
    [ -n "${block}" ] || {
      printf 'FAIL: %s has no coder_script "reflect_and_evolve" block\n' "${twin}/main.tf" >&2
      return 1; }
    assert_eq "${twin} declares the block exactly once" "1" \
      "$(grep -cF -- 'coder_script" "reflect_and_evolve"' "${twin}/main.tf" || true)"
    assert_match "${twin} gates the seed on start_count" \
      'count[[:space:]]+=[[:space:]]+data\.coder_workspace\.me\.start_count' "${block}"
    assert_match "${twin} targets the main agent" \
      'agent_id[[:space:]]+=[[:space:]]+coder_agent\.main\.id' "${block}"
    assert_match "${twin} names the runbook it seeds" \
      'display_name[[:space:]]+=[[:space:]]+"Seed the reflection runbook"' "${block}"
    assert_match "${twin} gives it the code icon" \
      'icon[[:space:]]+=[[:space:]]+"/icon/code\.svg"' "${block}"
    assert_match "${twin} runs it on start" \
      'run_on_start[[:space:]]+=[[:space:]]+true' "${block}"
    assert_match "${twin} renders the reflection seed body" \
      'script = templatefile\("\$\{path\.module\}/reflect-seed\.sh\.tftpl"' "${block}"
  done
}

@test "reflect feed: the three payloads are chomped and live inside that block alone" {
  # Same two failures the trio and the quartet pin. chomp: the heredoc closes on its own
  # line, so a trailing newline in a payload adds a blank line to the seeded file and
  # drifts the marker off the shape the parser and these tests expect. In-block placement:
  # both byte readers credit a body only by the path.module names within it, so a key
  # moved behind a local. stops being counted and the payload rides the argument invisible
  # to the ceiling guard. And a key that appears twice ships the bytes twice, spending the
  # headroom this very split was cut to buy.
  local twin block agent i key payload total
  for twin in "${REPO_ROOT}/templates/workspace" "${REPO_ROOT}/templates/devcontainer"; do
    block="$(main_block "${twin}/main.tf" coder_script reflect_and_evolve)"
    agent="$(main_block "${twin}/main.tf" coder_agent main)"
    for i in "${!REFLECT_KEYS[@]}"; do
      key="${REFLECT_KEYS[i]}"
      payload="${REFLECT_PAYLOADS[i]//[.]/\\.}"
      assert_match "${twin} chomps ${key} from its payload, inside the block" \
        "${key}[[:space:]]+=[[:space:]]+chomp\(file\(\"\\\$\{path\.module\}/${payload}\"\)\)" "${block}"
      total="$(grep -cF -- "${key}" "${twin}/main.tf" || true)"
      assert_eq "${twin} feeds ${key} exactly once, out of the startup map" "1" "${total}"
      if printf '%s' "${agent}" | grep -Fq -- "${key}"; then
        printf 'FAIL: %s still inlines %s into coder_agent.main startup_script\n' \
          "${twin}/main.tf" "${key}" >&2
        return 1
      fi
    done
  done
}

@test "reflect size: the new body is measured in both twins, and none of it rode the shared body" {
  # The guard that keeps the escape hatch honest, for the third body: a body or payload
  # startup_size.awk emits no record for is one nobody sizes, and that shows up as a
  # workspace that fails to boot rather than as a refused push. The second half is the
  # move itself: a payload that travelled BOTH bodies spends its bytes twice and puts the
  # shared body back over the ceiling this split exists to stay under.
  local twin out want tab
  tab="$(printf '\t')"
  [[ -f "${REPO_ROOT}/scripts/lib/startup_size.awk" ]] ||
    skip "startup_size.awk is not reachable under ${REPO_ROOT}/scripts/lib"
  for twin in "${REPO_ROOT}/templates/workspace" "${REPO_ROOT}/templates/devcontainer"; do
    out="$(awk -f "${REPO_ROOT}/scripts/lib/startup_size.awk" "${twin}/main.tf")"
    for want in reflect-seed.sh.tftpl boot-log.lib.sh "${REFLECT_PAYLOADS[@]}"; do
      assert_match "${twin} measures ${want} inside the reflect body" \
        "^reflect-seed\.sh\.tftpl${tab}${want//./\\.}\$" "${out}"
    done
    # Five records and no more: the body, the logger main.tf hands it, the three payloads.
    assert_eq "${twin} emits exactly five records for the reflect body" "5" \
      "$(printf '%s\n' "${out}" | grep -c "^reflect-seed\.sh\.tftpl${tab}" || true)"
    # A body this reader cannot name is one it cannot size.
    assert_not_match "${twin} never reports the new body as unmeasurable" \
      "^reflect-seed\.sh\.tftpl${tab}(HEREDOC|OTHER|CLASH)\$" "${out}"
    # The family left the shared body it was cut out of, in both spellings.
    for want in "${REFLECT_PAYLOADS[@]}" "${REFLECT_KEYS[@]}"; do
      assert_eq "the shared body never mentions ${want}" "0" \
        "$(grep -cF -- "${want}" "${SEED}" || true)"
    done
    # And nothing of it drifted back into the agent's own startup argument.
    for want in "${REFLECT_PAYLOADS[@]}" "${REFLECT_KEYS[@]}"; do
      assert_eq "${twin}/startup.sh.tftpl never mentions ${want}" "0" \
        "$(grep -cF -- "${want}" "${twin}/startup.sh.tftpl" || true)"
    done
  done
}

# ---------------------------------------------------------------------------
# /ez-skillify's own claims.
# ---------------------------------------------------------------------------

@test "ez-skillify: it gates on the run having succeeded and hands a failed gate to /ez-create-skill" {
  # Capturing a flaky session hands the next session a recipe to fail by, which
  # is worse than no skill at all. The gate has to be explicit and the fallback
  # has to be the sibling that authors from a description instead.
  local f prose
  f="$(payload_path ez-skillify)"
  prose="$(payload_prose "${f}")"
  assert_match "the four answers are required" 'All four answers have to be yes' "${prose}"
  assert_match "answer one is that it succeeded" 'It succeeded' "${prose}"
  assert_match "a no answer names which one and routes to the sibling" \
    'name which one and hand the user to ./ez-create-skill' "${prose}"
  assert_match "it refuses a flaky run outright" 'Never capture a flaky run' "${prose}"
}

@test "ez-skillify: it reconstructs the goal, the ordered steps, the corrections and the edge cases" {
  # The transcript is the source of truth and these four are what makes a
  # captured procedure worth more than a blank prompt. Drop the corrections and
  # the file loses the lines the user paid for with their own retry loops; drop
  # the ordering and the steps run in an order that never worked.
  local f prose
  f="$(payload_path ez-skillify)"
  prose="$(payload_prose "${f}")"
  assert_match "the goal comes from the user's own first words" \
    "The goal, in the user's own first words" "${prose}"
  assert_match "the ordered steps that worked" 'The ordered steps that worked' "${prose}"
  assert_match "every correction the user made" 'Every correction the user made' "${prose}"
  assert_match "the edge cases and dead ends" 'The edge cases that came up' "${prose}"
}

@test "ez-skillify: the command that PROVED the run worked becomes the new skill's success criterion" {
  # Without a runnable check the captured skill has no definition of done, and
  # "it looked right" is exactly how a flaky run got captured as a procedure in
  # the first place. The proof must be a command the future agent can run.
  local f prose
  f="$(payload_path ez-skillify)"
  prose="$(payload_prose "${f}")"
  assert_match "it asks for the command that proved the run" \
    'one command or check that PROVED it worked' "${prose}"
  assert_match "that command becomes the success criterion" 'success criterion' "${prose}"
  assert_match "it must be a command the future agent can run" \
    'a command the future agent can run itself' "${prose}"
  assert_match "it rejects a look of approval as proof" 'never "it looked right"' "${prose}"
}

@test "ez-skillify: it generalizes one-off specifics into parameters" {
  # A skill keyed to tonight's branch name or ticket id is a commit message, not
  # a workflow: the next caller has nothing to fill in and the file is dead on
  # arrival. The constraints that still hold have to survive the same pass.
  local f prose
  f="$(payload_path ez-skillify)"
  prose="$(payload_prose "${f}")"
  assert_match "it has a generalize step" '## Step 3 -- generalize it' "${prose}"
  assert_match "one-off specifics become parameters" \
    'into parameters the next caller fills in' "${prose}"
  assert_match "the constraints that still hold are kept" \
    'Keep every constraint that still holds next time' "${prose}"
}

@test "ez-skillify: it asks before writing anything" {
  # The description is what the model matches on and the name is what the whole
  # tree has to agree on; writing first means the operator reviews a file they
  # did not approve and a slash name they did not choose.
  local f prose
  f="$(payload_path ez-skillify)"
  prose="$(payload_prose "${f}")"
  assert_match "the name, scope and triggers are confirmed first" \
    'confirm name, scope and triggers with the user' "${prose}"
  assert_match "description and when-to-use go up for approval BEFORE any write" \
    'show both for approval BEFORE writing anything' "${prose}"
}

@test "ez-skillify: it writes both homes in one mkdir" {
  # One home means one blind consumer: the chat agent reads only
  # ~/.coder/skills/, the CLI reads ~/.agents/skills/. The instruction has to
  # create both in the same breath, or the operator ships half a skill.
  local f prose
  f="$(payload_path ez-skillify)"
  prose="$(payload_prose "${f}")"
  assert_match "both homes are created together" \
    'mkdir -p "\$HOME/\.agents/skills/<name>" "\$HOME/\.coder/skills/<name>"' "${prose}"
  assert_match "it says the pair is not optional" 'the pair is not optional' "${prose}"
}

@test "ez-skillify: it refuses to write over a marker-carrying stack-owned copy" {
  # A file that still carries the managed-by marker is stack-owned: the boot
  # rewrites it whenever it is absent, so writing over it is a change that
  # vanishes at the next start and an operator who loses real work.
  local f prose
  f="$(payload_path ez-skillify)"
  prose="$(payload_prose "${f}")"
  assert_match "it refuses a marker-carrying home copy" \
    'Never write a skill over a home copy that still carries the stack marker' "${prose}"
  assert_match "and sends the fix to the seed, not the home" \
    'templates/common/' "${prose}"
}

@test "ez-skillify: it forbids capturing a secret or an .env value into the skill body" {
  # The transcript a skillify runs on is full of the command lines that printed
  # a token. A captured skill is written into a home directory and often into
  # git, so one copied value is a committed credential.
  local f prose
  f="$(payload_path ez-skillify)"
  prose="$(payload_prose "${f}")"
  assert_match "it forbids capturing a secret" 'Never capture a secret' "${prose}"
  assert_match "it names the key instead of printing it" 'instead of printing it' "${prose}"
}

@test "ez-skillify: it verifies with grok inspect --json and reads source and userInvocable" {
  # Discovery sees the file, not what the model composed: a skill that was never
  # written, or written into the wrong home, still reads perfectly. The JSON
  # report is the only thing that proves both homes were found and that the
  # slash menu will actually list it.
  local f prose
  f="$(payload_path ez-skillify)"
  prose="$(payload_prose "${f}")"
  assert_match "it runs the JSON inspector" 'grok inspect --json' "${prose}"
  assert_match "it reads the source path" "prints each skill's \`source\` and \`userInvocable\`" "${prose}"
  assert_match "it asks for a source line for BOTH homes" \
    'source` line shows for BOTH homes' "${prose}"
  assert_match "it checks userInvocable is true" '`userInvocable` is true' "${prose}"
}

@test "ez-skillify: it says a skill is not a memory" {
  # Without the line the operator files durable facts in a skill body, where
  # nothing but this command will ever read them: facts belong to /remember.
  local f prose
  f="$(payload_path ez-skillify)"
  prose="$(payload_prose "${f}")"
  assert_match "a skill is not a memory" 'A skill is not a memory' "${prose}"
  assert_match "durable facts go to the memory command" '/remember' "${prose}"
}

# ---------------------------------------------------------------------------
# /ez-create-skill's own claims.
# ---------------------------------------------------------------------------

@test "ez-create-skill: it walks the five documented steps in order" {
  # The steps are the product: drop draft-and-approve and it writes unapproved
  # text, drop verify and it reports a skill that was never discovered. Order
  # matters too - structure before frontmatter, verification last.
  local f prose i
  f="$(payload_path ez-create-skill)"
  prose="$(payload_prose "${f}")"
  local -a titles=("1 -- gather" "2 -- draft" "3 -- create the structure" "4 -- write" "5 -- verify")
  for i in "${titles[@]}"; do
    assert_match "it carries Step ${i}" "## Step ${i}" "${prose}"
  done
  assert_match "the steps stay in the documented order" \
    '## Step 1 -- gather.*## Step 2 -- draft.*## Step 3 -- create the structure.*## Step 4 -- write.*## Step 5 -- verify' \
    "${prose}"
}

@test "ez-create-skill: it states the name rule the CLI enforces" {
  # A name outside the rule is the one mistake that cannot be fixed by editing
  # the file: the bad name is already the slash command, the directory, and in
  # some cases the qualified scope the skill is reachable under. The payload has
  # to state the rule before the operator types anything.
  local f prose
  f="$(payload_path ez-create-skill)"
  prose="$(payload_prose "${f}")"
  assert_match "lowercase letters, digits and hyphens" \
    'lowercase letters, digits and hyphens' "${prose}"
  assert_match "2-64 characters" '2-64 characters' "${prose}"
  assert_match "starting and ending with a letter or a digit" \
    'starting and ending with a letter' "${prose}"
  assert_match "spaces and underscores normalize to hyphens" \
    'normalize to hyphens' "${prose}"
}

@test "ez-create-skill: it presents the description for approval BEFORE writing" {
  # The description drives automatic invocation, so text the operator never read
  # is a skill that either never fires or fires on the wrong prompt - and it is
  # the one field a later edit rarely revisits.
  local f prose
  f="$(payload_path ez-create-skill)"
  prose="$(payload_prose "${f}")"
  assert_match "both fields go up for approval before any write" \
    'wait for approval or edits before touching disk' "${prose}"
  assert_match "it shows both of them" 'Show BOTH' "${prose}"
}

@test "ez-create-skill: its key table names exactly the documented key set" {
  # The table is the whole frontmatter contract this command teaches. A key that
  # silently disappears teaches people to omit it; a key nobody documents teaches
  # them to write configuration the CLI ignores. Both directions are drift, so
  # the table has to equal the documented set, not merely overlap it.
  local f table want got
  f="$(payload_path ez-create-skill)"
  table="$(grep -oE '^\| `[a-z-]+` \|' "${f}" | tr -d '|` ' | sort -u)"
  [ -n "${table}" ] || {
    printf 'FAIL: %s has no frontmatter key table to teach from\n' "${f}" >&2
    return 1; }
  want="$(printf '%s\n' "${DOC_KEYS[@]}" | sort -u)"
  assert_eq "the table names exactly the documented keys" "${want}" "${table}"
  got="$(printf '%s' "${table}" | tr '\n' ' ')"
  assert_match "the table is introduced as the only documented set" \
    'only documented keys' "$(payload_prose "${f}")"
}

@test "ez-create-skill: it explains the collision cost and the qualified scope:name form" {
  # A contested bare name is not an error, so nothing else tells the operator
  # their skill is now reachable only as scope:name. Without the explanation they
  # type /name forever and conclude the feature is broken.
  local f prose
  f="$(payload_path ez-create-skill)"
  prose="$(payload_prose "${f}")"
  assert_match "the built-in keeps the bare name" 'built-in keeps the bare name' "${prose}"
  assert_match "the loser is pushed to its qualified scope:name form" \
    'qualified .scope:name. form' "${prose}"
  assert_match "grok inspect is what tags the collision" \
    'collides with /x -> scope:x' "${prose}"
  assert_match "the fix is checked before writing" 'Check the name is free BEFORE writing' "${prose}"
}

@test "ez-create-skill: it names the [skills] knobs an operator reaches for when a skill is missing" {
  # "It is not showing up" is the question this payload answers or loses the
  # reader on. paths / ignore / disabled are the three levers under [skills]; if
  # the payload drops one, the operator edits the wrong one or reinstalls.
  local f prose
  f="$(payload_path ez-create-skill)"
  prose="$(payload_prose "${f}")"
  assert_match "the knobs live under [skills]" '\[skills\]' "${prose}"
  assert_match "it names paths, ignore and disabled together" \
    '.paths. scans an extra directory, .ignore. hides a skill entirely, .disabled. keeps it listed but inactive' \
    "${prose}"
}

@test "ez-create-skill: it points at the two-home rule and at grok inspect for verification" {
  # The stack rule, not a suggestion: a user-scope skill that should work on both
  # consumers ships twice. And discovery is disk state, so the only proof is what
  # the inspector resolved, not what the model wrote.
  local f prose
  f="$(payload_path ez-create-skill)"
  prose="$(payload_prose "${f}")"
  assert_match "it states the stack's two-home rule" "The stack's rule" "${prose}"
  assert_match "both homes ship or the chat agent has a blind consumer" \
    'one home means one blind consumer' "${prose}"
  assert_match "it verifies with the inspector" 'grok inspect --json' "${prose}"
  assert_match "the report covers the source path and userInvocable" \
    'the .source. path and .userInvocable.' "${prose}"
}

@test "ez-skillify and ez-create-skill: the trio names its siblings and splits by evidence" {
  # Three slash commands that overlap in the menu are three ways to do the wrong
  # one. What separates them is the evidence each starts from, and only the
  # payloads can say so: /ez-skillify captures the run that worked, /ez-learn
  # turns a session into durable memory, this builds from a description.
  local f prose
  f="$(payload_path ez-create-skill)"
  prose="$(payload_prose "${f}")"
  assert_match "it names /ez-skillify" '/ez-skillify' "${prose}"
  assert_match "it names /ez-learn" '/ez-learn' "${prose}"
  assert_match "and states the division of labour" 'The trio splits by evidence' "${prose}"

  f="$(payload_path ez-skillify)"
  prose="$(payload_prose "${f}")"
  assert_match "skillify names its sibling for the failed gate" '/ez-create-skill' "${prose}"
}
