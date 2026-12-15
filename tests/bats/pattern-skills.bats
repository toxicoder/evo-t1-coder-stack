#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## pattern-skills.bats - the five multi-agent pattern skills and the body that
# seeds them promise only what this stack can actually run.
#
# The family is five payloads in templates/common/ - builder-verifier,
# parallel-lanes, best-of-n, council-of-models and team-of-reviewers, each an
# independent slash command - interpolated by the coder_script "stack_patterns"
# body in templates/common/stack-patterns.sh.tftpl into ~/.coder/skills/<stem>/
# SKILL.md with a cp twin in ~/.agents/skills/. The body is registered in both
# main.tf twins, named per home in the config_seed manifest, and staged by the
# template push. Nothing in a workspace checks any of it at boot. A payload
# dropped from the tree leaves the slash command undiscoverable while the sibling
# skills still read fine; a map key renamed on one side of the body-and-twin seam
# is a render that fills a home with a hole where the payload was; a manifest row
# whose .agents twin precedes its .coder row, or whose file: target drifted, seeds
# the wrong bytes into a home that missed a boot; and a payload dropped from the
# push loop breaks every template push with a message that names the missing file
# and nothing else.
#
# The push-template suite keeps its own copy of the push library's payload list and
# diffs it against the script, so that suite guards the mirror and this one pins the
# library.
#
# Usage: bazelisk test //tests:bats_pattern_skills_test   (from any cwd)
# Safety: reads templates/common/{builder-verifier,parallel-lanes,best-of-n,
# council-of-models,team-of-reviewers}.SKILL.md and stack-patterns.sh.tftpl, both
# main.tf twins, and scripts/lib/{config_seed.sh,template-push.sh}. Writes nothing.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
COMMON=""
SEED=""
PUSH=""
CONFIG_SEED=""
WORKSPACE_TF=""
DEVCONTAINER_TF=""

# The five pattern stems, in the order the family's docs list them. Each is one
# independent slash command, one *.SKILL.md payload, and one row pair in the
# manifest.
STEMS=(builder-verifier parallel-lanes best-of-n council-of-models team-of-reviewers)

# skill_path <stem> -- the payload for one pattern skill.
skill_path() {
  printf '%s' "${COMMON}/${1}.SKILL.md"
}

# map_key <stem> -- the templatefile key the stem travels under in the body and both
# twins: the stem with its dashes folded to underscores, suffixed _skill. Derived
# from the stem rather than typed, so a renamed stem is a red test, not a stale key.
map_key() {
  printf '%s_skill' "$(printf '%s' "${1}" | tr '-' '_')"
}

# hdoc_tag <stem> -- the here-doc delimiter the payload is interpolated between: the
# stem upper-cased, its dashes folded to underscores, suffixed _SKILL_MD_EOF.
hdoc_tag() {
  printf '%s_SKILL_MD_EOF' \
    "$(printf '%s' "${1}" | tr '[:lower:]' '[:upper:]' | tr '-' '_')"
}

# main_block <main.tf> -- the coder_script "stack_patterns" resource block, from its
# header to the brace that closes it at column zero.
main_block() {
  awk '
    $0 ~ /^resource "coder_script" "stack_patterns" \{/ { on = 1 }
    on { print }
    on && /^\}/ { exit }
  ' "${1}"
}

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" ||
    skip "cannot locate the repo root (no docker-compose.yml marker)"
  COMMON="${REPO_ROOT}/templates/common"
  SEED="${COMMON}/stack-patterns.sh.tftpl"
  PUSH="${REPO_ROOT}/scripts/lib/template-push.sh"
  CONFIG_SEED="${REPO_ROOT}/scripts/lib/config_seed.sh"
  WORKSPACE_TF="${REPO_ROOT}/templates/workspace/main.tf"
  DEVCONTAINER_TF="${REPO_ROOT}/templates/devcontainer/main.tf"
}

# ---------------------------------------------------------------------------
# The five payloads exist and carry the marker the boot's reseed probe reads.
# ---------------------------------------------------------------------------

@test "patterns: the five payloads ship, none empty, and each carries the managed-by marker" {
  # The marker is what stack_seed_wanted in the body greps for: a payload that lost
  # it is a copy the boot will not refresh, and an empty payload seeds a home with a
  # skill that has no instructions.
  local stem f
  for stem in "${STEMS[@]}"; do
    f="$(skill_path "${stem}")"
    assert_file_exists "${stem} skill payload" "${f}"
    [ -s "${f}" ] || fail "${stem} skill payload is empty"
    grep -qF 'managed-by: evo-t1-coder-stack' "${f}" ||
      fail "${stem} skill payload lost the managed-by marker - the boot stops refreshing this copy"
  done
}

# ---------------------------------------------------------------------------
# The seed body.
# ---------------------------------------------------------------------------

@test "body: the seed body exists, is POSIX sh, and names the five map keys" {
  assert_file_exists "the stack_patterns seed body" "${SEED}"
  run head -n 1 "${SEED}"
  assert_eq "the body opens with the POSIX sh shebang" "#!/bin/sh" "${output}"
  grep -qxF 'set -u' "${SEED}" || fail "the body does not run under set -u"
  local stem key
  for stem in "${STEMS[@]}"; do
    key="$(map_key "${stem}")"
    grep -qF "\${${key}}" "${SEED}" ||
      fail "the body never interpolates \${${key}}, so the ${stem} payload has nowhere to be written"
  done
}

@test "body: the five here-doc delimiters match the five stems" {
  # The delimiter is quoted so no shell text inside a payload is expanded; the tag is
  # the stem's own upper-cased, underscored form, so a stem that drifted from its tag
  # is a payload written under the wrong delimiter.
  local stem tag
  for stem in "${STEMS[@]}"; do
    tag="$(hdoc_tag "${stem}")"
    grep -qF "<<'${tag}'" "${SEED}" ||
      fail "the body never opens a quoted here-doc tagged ${tag} for ${stem}"
  done
}

# ---------------------------------------------------------------------------
# The two main.tf twins.
# ---------------------------------------------------------------------------

@test "twins: both main.tf register stack_patterns with the five chomped keys plus boot_log_lib" {
  local twin name block chomps i stem key
  for twin in "${WORKSPACE_TF}" "${DEVCONTAINER_TF}"; do
    name="$(basename "$(dirname "${twin}")")"
    assert_file_exists "${name} main.tf" "${twin}"
    block="$(main_block "${twin}")"
    [ -n "${block}" ] || fail "${twin} holds no coder_script stack_patterns block"
    [[ "${block}" == *'stack-patterns.sh.tftpl'* ]] ||
      fail "${twin} stack_patterns does not templatefile stack-patterns.sh.tftpl"
    [[ "${block}" == *'boot_log_lib'* ]] ||
      fail "${twin} stack_patterns never fills boot_log_lib"
    chomps="$(printf '%s\n' "${block}" | grep -cF 'chomp(file(')"
    assert_eq "${name} stack_patterns chomps exactly six payloads" "6" "${chomps}"
    for i in "${!STEMS[@]}"; do
      stem="${STEMS[i]}"
      key="$(map_key "${stem}")"
      printf '%s\n' "${block}" | grep -Eq "${key}.*${stem}\.SKILL\.md" ||
        fail "${twin} never binds ${key} to chomp(file(.../${stem}.SKILL.md))"
    done
  done
}

# ---------------------------------------------------------------------------
# The config_seed manifest.
# ---------------------------------------------------------------------------

@test "manifest: exactly ten pattern rows, .coder before .agents per stem, and the right file: target" {
  local stem count coder_line agents_line coder_row agents_row
  count="$(grep -cE 'file:templates/common/(builder-verifier|parallel-lanes|best-of-n|council-of-models|team-of-reviewers)\.SKILL\.md' "${CONFIG_SEED}")"
  assert_eq "config_seed.sh names exactly ten pattern-skill payloads" "10" "${count}"
  for stem in "${STEMS[@]}"; do
    coder_line="$(grep -nF "~/.coder/skills/${stem}/SKILL.md" "${CONFIG_SEED}" | head -n1 | cut -d: -f1)"
    agents_line="$(grep -nF "~/.agents/skills/${stem}/SKILL.md" "${CONFIG_SEED}" | head -n1 | cut -d: -f1)"
    [ -n "${coder_line}" ] || fail "the manifest has no ~/.coder row for ${stem}"
    [ -n "${agents_line}" ] || fail "the manifest has no ~/.agents row for ${stem}"
    [ "${coder_line}" -lt "${agents_line}" ] ||
      fail "${stem}: the ~/.coder row (line ${coder_line}) must precede its ~/.agents twin (line ${agents_line})"
    coder_row="$(sed -n "${coder_line}p" "${CONFIG_SEED}")"
    agents_row="$(sed -n "${agents_line}p" "${CONFIG_SEED}")"
    [[ "${coder_row}" == *"~/.coder/skills/${stem}/SKILL.md"* ]] ||
      fail "${stem}: the ~/.coder row does not name the coder skills home"
    [[ "${coder_row}" == *"file:templates/common/${stem}.SKILL.md"* ]] ||
      fail "${stem}: the ~/.coder row does not point at the templates/common payload"
    [[ "${agents_row}" == *"~/.agents/skills/${stem}/SKILL.md"* ]] ||
      fail "${stem}: the ~/.agents row does not name the agents skills home"
    [[ "${agents_row}" == *"file:templates/common/${stem}.SKILL.md"* ]] ||
      fail "${stem}: the ~/.agents row does not point at the templates/common payload"
  done
}

# ---------------------------------------------------------------------------
# The template push.
# ---------------------------------------------------------------------------

@test "push: the template-push payload list stages the five payloads plus the seed body" {
  # The payload-presence loop of the push lib, continuations and indent folded. A
  # payload the loop omits is refused by every real template push, and the mirror the
  # push-template suite keeps against this list is guarded by that suite, not here.
  local list name
  list="$(sed -n '/^  for payload in/,/; do$/p' "${PUSH}" |
    sed -e 's/^  for payload in//' -e 's/; do$//' -e 's/\\$//' \
      -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | grep -v '^$')"
  [ -n "${list}" ] || fail "the payload loop in scripts/lib/template-push.sh reads as empty"
  for name in "${STEMS[@]}"; do
    printf '%s\n' "${list}" | grep -qxF "${name}.SKILL.md" ||
      fail "template-push.sh never stages ${name}.SKILL.md"
  done
  printf '%s\n' "${list}" | grep -qxF "stack-patterns.sh.tftpl" ||
    fail "template-push.sh never stages stack-patterns.sh.tftpl"
}