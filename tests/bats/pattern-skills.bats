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
# main.tf twins, and scripts/lib/{config_seed.sh,template-push.sh}. Writes only
# into the test tmpdir.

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
  local stem count coder_line agents_line coder_row agents_row tab
  tab="$(printf '\t')"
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
    # The manifest's consumer splits on a literal tab: a row joined by a space passes
    # every check above, seeds nothing, and fails no test.
    [[ "${coder_row}" == *"~/.coder/skills/${stem}/SKILL.md${tab}file:templates/common/${stem}.SKILL.md"* ]] ||
      fail "${stem}: the ~/.coder row is not tab-joined to its file: target, so the manifest's tab split drops it"
    [[ "${agents_row}" == *"~/.agents/skills/${stem}/SKILL.md${tab}file:templates/common/${stem}.SKILL.md"* ]] ||
      fail "${stem}: the ~/.agents row is not tab-joined to its file: target, so the manifest's tab split drops it"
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

# ---------------------------------------------------------------------------
# The seed body, rendered and run against a scratch home.
# ---------------------------------------------------------------------------

# render_patterns <dest> -- render the stack_patterns body the way the boot does.
# The boot logger comes from bats_render_tftpl, which splices the real
# templates/common/boot-log.lib.sh and refuses a caller that tries to pass its
# own: a stubbed library defines no verbs, the body has no set -e, and the run
# "passes" while proving nothing. The helper fails the render when the body gains
# a key this list does not name, which is what keeps this suite honest.
render_patterns() {
  local out="${1}"
  bats_render_tftpl "${COMMON}/stack-patterns.sh.tftpl" "${out}" \
    builder_verifier_skill="SEEDED builder_verifier_skill" \
    parallel_lanes_skill="SEEDED parallel_lanes_skill" \
    best_of_n_skill="SEEDED best_of_n_skill" \
    council_of_models_skill="SEEDED council_of_models_skill" \
    team_of_reviewers_skill="SEEDED team_of_reviewers_skill"
}

@test "seed: one render fills both homes and the agents copy is a cp of the managed one" {
  local home rendered stem printed2
  home="${BATS_TEST_TMPDIR}/home"
  rendered="${BATS_TEST_TMPDIR}/patterns.sh"
  mkdir -p "${home}"
  render_patterns "${rendered}"

  run env HOME="${home}" sh "${rendered}"
  [ "${status}" -eq 0 ] || { printf 'the pattern body exited %s: %s\n' "${status}" "${output}" >&2; return 1; }
  # Silence is a claim about what the BODY printed. The logger's framing, its
  # per-file ok:/note: lines and its closing summary are the boot log an operator
  # reads and always appear, so they are stripped first; warning: and error:
  # deliberately survive the strip, which keeps this a real claim.
  printed2="$(printf '%s\n' "${output}" | bats_strip_boot_lines)"
  [ -z "${printed2}" ] || { printf 'a healthy first install printed %s\n' "${printed2}" >&2; return 1; }
  # And the narration is really there: a body that went silent through the whole
  # install would satisfy every check above and leave an operator with a start
  # log that says nothing about how far the boot got.
  printf '%s\n' "${output}" | grep -q '^== stack patterns: start ==$' || {
    printf 'the seed never opened its log, so a boot that stalled looks like a clean one\n' >&2
    return 1; }
  printf '%s\n' "${output}" | grep -qE '^summary: [0-9]+ ok, 0 warnings, 0 failed ' || {
    printf 'the seed never closed its log with a clean summary: %s\n' "${output}" >&2
    return 1; }

  for stem in "${STEMS[@]}"; do
    assert_file_exists "the managed copy of ${stem}" "${home}/.coder/skills/${stem}/SKILL.md"
    assert_file_exists "the CLI copy of ${stem}" "${home}/.agents/skills/${stem}/SKILL.md"
    cmp -s "${home}/.coder/skills/${stem}/SKILL.md" "${home}/.agents/skills/${stem}/SKILL.md" || {
      printf 'the two homes disagree about %s, so first-match-wins decides which one runs\n' "${stem}" >&2
      return 1; }
    grep -qF "SEEDED $(map_key "${stem}")" "${home}/.coder/skills/${stem}/SKILL.md" ||
      fail "${stem}: the seeded copy is not the payload its map key carries"
  done

  # Second start: the seeded copies carry no managed-by marker, so the reseed
  # contract leaves them alone and the body must not touch a single byte.
  local before after
  before="$(find "${home}/.coder" "${home}/.agents" -type f -exec cksum {} \; | sort)"
  run env HOME="${home}" sh "${rendered}"
  [ "${status}" -eq 0 ] || { printf 'the second start exited %s\n' "${status}" >&2; return 1; }
  printed2="$(printf '%s\n' "${output}" | bats_strip_boot_lines)"
  [ -z "${printed2}" ] || { printf 'the second start printed %s\n' "${printed2}" >&2; return 1; }
  after="$(find "${home}/.coder" "${home}/.agents" -type f -exec cksum {} \; | sort)"
  [ "${before}" = "${after}" ] || { printf 'the second start rewrote files it does not own\n' >&2; return 1; }
}

@test "seed: a blocked coder write warns in both homes instead of printing ok" {
  # A regular file where the skills directory must be: the mkdir fails, the write
  # cannot land, and the twin has no source to copy. Both must say so.
  local home rendered printed2
  home="${BATS_TEST_TMPDIR}/home"
  rendered="${BATS_TEST_TMPDIR}/patterns.sh"
  mkdir -p "${home}"
  render_patterns "${rendered}"
  mkdir -p "${home}/.coder/skills"
  touch "${home}/.coder/skills/best-of-n"

  run env HOME="${home}" sh "${rendered}"
  [ "${status}" -eq 0 ] || { printf 'the body exited %s on a blocked write: %s\n' "${status}" "${output}" >&2; return 1; }
  printf '%s\n' "${output}" | grep -qF 'warning: best-of-n SKILL.md did not land in the coder skills home' || {
    printf 'the blocked write printed no warning in the coder home: %s\n' "${output}" >&2
    return 1; }
  printf '%s\n' "${output}" | grep -qF 'warning: best-of-n twin did not land in the agents skills home' || {
    printf 'the missing source left no twin warning: %s\n' "${output}" >&2
    return 1; }
  printf '%s\n' "${output}" | grep -qE '^summary: [0-9]+ ok, [1-9][0-9]* warnings, 0 failed ' || {
    printf 'the summary swallowed the warnings: %s\n' "${output}" >&2
    return 1; }
  [ ! -e "${home}/.coder/skills/best-of-n/SKILL.md" ] ||
    fail "the write landed somewhere it was not meant to"
  [ ! -e "${home}/.agents/skills/best-of-n/SKILL.md" ] ||
    fail "the twin landed without its source"
}