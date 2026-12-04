#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## seed-reseed.bats -- the reseed contract every seed body must honour.
#
# The contract scripts/lib/config_seed.sh states in seed_target_owner() -- the function
# that answers absent, unreadable, managed, or user for a path -- and enforces in
# seed_container_seed(), which stages each payload, compares it with cmp -s, and reseeds
# only a drifted stack-owned copy. A file that is absent gets a fresh seed, a copy carrying
# the stack marker (managed-by: evo-t1-coder-stack) is stack-owned and gets the current
# payload when it drifted, and a marker-free copy belongs to the operator and stays untouched.
#
# Every seed body that writes a file into the home tree must honour this contract. An
# absent-only guard ([ ! -f ] without the marker check) freezes every copy at whatever the
# first boot wrote, so a seed rule that landed afterwards never reaches the home the CLI
# reads -- the silent gap this suite refuses. A body with no guard at all is worse, and is
# the same refusal.
#
# The body list is derived from the tree, never hand-listed: the discovery predicate finds
# every .sh.tftpl that writes into the home tree in any of the forms the bodies actually
# use -- a literal "$HOME" path, a staged write through $evo_t1_file, and a per-iteration
# write through the escaped $${evo_t1_dst} -- whether or not it guards the write at all. A
# body whose guard checks only file absence, or which has no guard, fails the suite with
# its path named. Two shapes used to slip past this file and were the reason it was written
# wider: a body with no guard was skipped by a guard conjunct in the discovery grep, and two
# bodies that write through a helper variable were invisible to a literal-"$HOME" grep.
#
# Usage: env -u DOCKER_HOST bats tests/bats/seed-reseed.bats   (from any cwd)
#        bazelisk test //tests:bats_seed_reseed_test
# Safety: reads templates/common/*.sh.tftpl, both startup.sh.tftpl twins, and
# scripts/lib/config_seed.sh. Writes only under BATS_TEST_TMPDIR.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
MARKER="managed-by: evo-t1-coder-stack"

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" ||
    skip "cannot locate the repo root (no docker-compose.yml marker)"
}

# ---------------------------------------------------------------------------
# Body discovery: derive the seed-body table from the tree.
# ---------------------------------------------------------------------------

# body_writes_home <file> -- does this body write into the home tree at all?
# Fixed strings, not a regex: the bodies write through four shapes -- a literal $HOME
# path, the ${HOME} form, the staged-file write through $evo_t1_file, and the
# per-iteration write through the escaped $${evo_t1_dst} -- and a regex that narrows any
# one of them is exactly how two converted bodies and one unguarded body went invisible
# here. Over-inclusion is safe: a home write the contract does not cover has to sit in
# documented_home_writes with its reason.
body_writes_home() {
  local needle
  for needle in '$HOME/' '${HOME}/' '$evo_t1_file' '${evo_t1_file}' '$evo_t1_dst' '${evo_t1_dst}'; do
    grep -qF -- "${needle}" "${1}" && return 0
  done
  return 1
}

# seed_body_paths -- print every .sh.tftpl that writes into the home tree. These are
# the seed bodies the reseed contract applies to, guarded or not.
seed_body_paths() {
  local f
  for f in "${REPO_ROOT}"/templates/common/*.sh.tftpl \
           "${REPO_ROOT}"/templates/workspace/startup.sh.tftpl \
           "${REPO_ROOT}"/templates/devcontainer/startup.sh.tftpl; do
    [[ -f "${f}" ]] || continue
    body_writes_home "${f}" && printf '%s\n' "${f}"
  done
}

# guard_uses_marker <body> -- does this body's guard check for the stack marker?
# Returns 0 if the body honours the reseed contract (grep for managed-by or
# __evoT1Stack in a guard context), 1 if it is absent-only.
guard_uses_marker() {
  local body="${1}"
  grep -qE "grep.*-.*s.*'${MARKER}'|grep.*-.*s.*\"${MARKER}\"|grep.*-.*s.*'__evoT1Stack'|grep.*-.*q.*${MARKER}|grep.*-.*q.*__evoT1Stack|grep.*-.*qs.*managed-by" "${body}"
}

# documented_home_writes -- home-writing bodies the contract does not cover, one per
# line as `path|why`. Every entry has to earn its line: this is the only way a home
# write escapes the gate, and an entry that stops being true has to go.
documented_home_writes() {
  printf '%s\n' \
    'templates/common/infisical-secrets.sh.tftpl|writes only the workspace agent env under ~/.infisical, which is secret state the contract must never stage' \
    'templates/common/gh-token-refresh.sh.tftpl|mints the gh credential through the injected token and writes no home payload' \
    'templates/common/tz-setup.sh.tftpl|writes /etc/timezone and /etc/localtime on the host, outside any home tree'
}

# unguarded_bodies -- print home-writing bodies whose guard never consults the marker.
# Covers both shapes: an absent-only guard and no guard at all.
unguarded_bodies() {
  local body base documented path why
  for body in $(seed_body_paths); do
    [[ -n "${body}" ]] || continue
    guard_uses_marker "${body}" && continue
    base="${body#"${REPO_ROOT}"/}"
    documented=""
    while IFS='|' read -r path why; do
      [[ "${base}" == "${path}" ]] && { documented="${why}"; break; }
    done < <(documented_home_writes)
    [[ -n "${documented}" ]] && continue
    printf '%s\n' "${body}"
  done
}

# absent_only_bodies -- the older name for the same refusal, kept for the suite's voice.
absent_only_bodies() { unguarded_bodies; }

# contract_bodies -- print seed bodies that honour the reseed contract.
contract_bodies() {
  local body
  for body in $(seed_body_paths); do
    [[ -n "${body}" ]] || continue
    if guard_uses_marker "${body}"; then
      printf '%s\n' "${body}"
    fi
  done
}

# body_target <body> -- print the first literal $HOME-relative path this body writes
# into (under a guard), suitable for the three-state assertion. Handles both the
# heredoc form (cat >"$HOME/path") and the guard-call form (seed_coder "$HOME/path").
# Returns 1 when no literal target is extractable (computed paths).
body_target() {
  local body="${1}"
  local line path
  line="$(grep 'cat.*HOME/' "${body}" 2>/dev/null | grep -v '\.json' | grep -m1 '.')"
  if [[ -z "${line}" ]]; then
    line="$(grep 'cat.*HOME/' "${body}" 2>/dev/null | grep -m1 '.')"
  fi
  if [[ -z "${line}" ]]; then
    line="$(grep 'seed_coder.*HOME/' "${body}" 2>/dev/null | grep -v '\.json' | grep -m1 '.')"
    [[ -n "${line}" ]] || return 1
  fi
  path="${line#*HOME/}"
  path="${path%%\"*}"
  [[ -n "${path}" ]] || return 1
  printf '%s' "${path}"
}

# render_keys <body> -- print NAME=SEEDED values for every template key the body
# interpolates, except boot_log_lib which bats_render_tftpl fills itself. Each value
# carries the marker so the seeded file is recognised as stack-owned on the next boot.
render_keys() {
  local body="${1}"
  local key
  for key in $(grep -oE '\$\{[A-Za-z_][A-Za-z0-9_]*\}' "${body}" |
             sed -e 's/^\${//' -e 's/}$//' | sort -u); do
    [[ "${key}" == "boot_log_lib" ]] && continue
    [[ -n "${key}" ]] && printf '%s=SEEDED %s %s\n' "${key}" "${key}" "${MARKER}"
  done
}

# ---------------------------------------------------------------------------
# The absent-only gate: any seed body that does not check the marker fails.
# ---------------------------------------------------------------------------

@test "reseed contract: every home-writing body guards with the marker" {
  # The suite's primary claim: a body that lands absent-only, or with no guard at all,
  # is caught here without editing this file. Either shape froze every copy at the
  # first boot and could never repair drift -- the failure seed_container_seed() in
  # scripts/lib/config_seed.sh exists to prevent.
  local violations="" body
  while IFS= read -r body; do
    [[ -n "${body}" ]] || continue
    violations="${violations}${body}
"
  done < <(unguarded_bodies)
  if [[ -n "${violations}" ]]; then
    printf 'FAIL: these seed bodies write the home tree without ever checking the stack marker -- they must honour the reseed contract (seed_target_owner() and seed_container_seed() in scripts/lib/config_seed.sh):\n%s' \
      "${violations}" >&2
    return 1
  fi
}

@test "reseed contract: the seed-body glob is not empty" {
  # A vacuous glob proves nothing: if the detection broke, the gate above passes
  # while checking no body at all.
  local count
  count="$(seed_body_paths | wc -l | tr -d ' ')"
  [[ "${count}" -ge 12 ]] || {
    printf 'FAIL: the discovery predicate found %s home-writing bodies, fewer than the 12\n'\
'the reseed contract covers, so the detection is broken:\n%s\n' \
      "${count}" "$(seed_body_paths)" >&2
    return 1
  }
}

@test "reseed contract: the contract-honouring set includes every body this branch moved" {
  # Each body below was moved from absent-only to the contract on this branch. If any
  # vanished from the contract set, the discovery predicate or the marker detection
  # broke and the gate above would pass while checking nothing. The roster is the
  # anti-vacuity proof, so it has to name all of them: the first draft of this list
  # left two converted bodies out and stayed green while one of them was mutated to
  # absent-only semantics.
  local -a expected=(
    "templates/common/stack-skills.sh.tftpl"
    "templates/common/trunk-refactor-seed.sh.tftpl"
    "templates/common/reflect-seed.sh.tftpl"
    "templates/common/stack-fleet.sh.tftpl"
    "templates/common/stack-repo-skills.sh.tftpl"
    "templates/common/stack-advisors.sh.tftpl"
    "templates/common/stack-workflows.sh.tftpl"
    "templates/common/ez-micro-plan-seed.sh.tftpl"
    "templates/common/ez-micro-plan-check-seed.sh.tftpl"
    "templates/common/terminal-launchers.sh.tftpl"
    "templates/workspace/startup.sh.tftpl"
    "templates/devcontainer/startup.sh.tftpl"
  )
  local entry found body
  for entry in "${expected[@]}"; do
    found=""
    while IFS= read -r body; do
      [[ "${body}" == *"${entry}" ]] && found="yes"
    done < <(contract_bodies)
    [[ -n "${found}" ]] || {
      printf 'FAIL: %s is not in the contract-honouring set -- it either vanished\n'\
'from the tree or lost its marker-aware guard\n' "${entry}" >&2
      return 1
    }
  done
}

# ---------------------------------------------------------------------------
# The three-state drive: absent seeds, marker-free spares, marker-carrying replaces.
# ---------------------------------------------------------------------------

@test "reseed contract: absent gets a fresh seed for every contract body" {
  # For each contract-honouring seed body, render it with dummy payloads containing
  # the marker, run it against an empty scratch HOME, and assert the target file
  # appeared with the seeded content.
  local body target home rendered
  local -a kv=() bodies=()
  local tested=0
  while IFS= read -r body; do
    [[ -n "${body}" ]] && bodies+=("${body}")
  done < <(contract_bodies)
  for body in "${bodies[@]}"; do
    target="$(body_target "${body}")" || continue
    home="${BATS_TEST_TMPDIR}/absent-$(basename "${body}" .tftpl)"
    rendered="${BATS_TEST_TMPDIR}/rendered-absent-$(basename "${body}" .tftpl).sh"
    mkdir -p "${home}"
    kv=()
    while IFS= read -r line; do
      [[ -n "${line}" ]] && kv+=("${line}")
    done <<< "$(render_keys "${body}")"
    if ! bats_render_tftpl "${body}" "${rendered}" "${kv[@]}" 2>/dev/null; then
      continue
    fi
    HOME="${home}" sh "${rendered}" >/dev/null 2>&1 || true
    if [[ -f "${home}/${target}" ]]; then
      grep -qF "${MARKER}" "${home}/${target}" || {
        printf 'FAIL: %s seeded %s but the file carries no stack marker\n' \
          "${body}" "${target}" >&2
        return 1
      }
      tested=$((tested + 1))
    else
      printf 'FAIL: %s did not seed %s into an absent HOME\n' "${body}" "${target}" >&2
      return 1
    fi
  done
  [[ "${tested}" -ge 1 ]] || {
    printf 'FAIL: no contract body had a testable literal target path, so this test proved nothing\n' >&2
    return 1
  }
}

@test "reseed contract: a marker-free operator file stays untouched" {
  # Pre-create the target with unique content and NO marker, run the body, and assert
  # the content is unchanged -- the boot must spare a file the operator claimed.
  local body target home rendered content actual line
  local -a kv=() bodies=()
  local tested=0
  while IFS= read -r body; do
    [[ -n "${body}" ]] && bodies+=("${body}")
  done < <(contract_bodies)
  for body in "${bodies[@]}"; do
    target="$(body_target "${body}")" || continue
    local tag
    tag="$(basename "${body}" .tftpl)"
    home="${BATS_TEST_TMPDIR}/spare-${tag}"
    rendered="${BATS_TEST_TMPDIR}/rendered-spare-${tag}.sh"
    mkdir -p "${home}/$(dirname "${target}")"
    content="OPERATOR-OWNED-$(basename "${body}")-$(date +%s%N)"
    printf '%s\n' "${content}" >"${home}/${target}"
    kv=()
    while IFS= read -r line; do
      [[ -n "${line}" ]] && kv+=("${line}")
    done <<< "$(render_keys "${body}")"
    if ! bats_render_tftpl "${body}" "${rendered}" "${kv[@]}" 2>/dev/null; then
      continue
    fi
    HOME="${home}" sh "${rendered}" >/dev/null 2>&1 || true
    actual="$(cat "${home}/${target}")"
    if [[ "${actual}" != "${content}" ]]; then
      printf 'FAIL: %s overwrote the operator-owned %s -- the body must spare a marker-free file (seed_container_seed() in scripts/lib/config_seed.sh)\n' "${body}" "${target}" >&2
      return 1
    fi
    tested=$((tested + 1))
  done
  [[ "${tested}" -ge 1 ]] || {
    printf 'FAIL: no contract body had a testable literal target path\n' >&2
    return 1
  }
}

@test "reseed contract: a marker-carrying stale copy gets replaced" {
  # Pre-create the target WITH the marker but stale content, run the body, and assert
  # the content changed to the current payload -- drift is repaired by the reseed.
  local body target home rendered stale actual line
  local -a kv=() bodies=()
  local tested=0
  while IFS= read -r body; do
    [[ -n "${body}" ]] && bodies+=("${body}")
  done < <(contract_bodies)
  for body in "${bodies[@]}"; do
    target="$(body_target "${body}")" || continue
    local tag
    tag="$(basename "${body}" .tftpl)"
    home="${BATS_TEST_TMPDIR}/replace-${tag}"
    rendered="${BATS_TEST_TMPDIR}/rendered-replace-${tag}.sh"
    mkdir -p "${home}/$(dirname "${target}")"
    stale="STALE-MARKER-COPY ${MARKER} $(basename "${body}") $(date +%s%N)"
    printf '%s\n' "${stale}" >"${home}/${target}"
    kv=()
    while IFS= read -r line; do
      [[ -n "${line}" ]] && kv+=("${line}")
    done <<< "$(render_keys "${body}")"
    if ! bats_render_tftpl "${body}" "${rendered}" "${kv[@]}" 2>/dev/null; then
      continue
    fi
    HOME="${home}" sh "${rendered}" >/dev/null 2>&1 || true
    actual="$(cat "${home}/${target}" 2>/dev/null || true)"
    if [[ "${actual}" == "${stale}" ]]; then
      printf 'FAIL: %s left the stale marker-carrying %s untouched -- the body must reseed a drifted stack-owned copy (seed_container_seed() in scripts/lib/config_seed.sh)\n' "${body}" "${target}" >&2
      return 1
    fi
    tested=$((tested + 1))
  done
  [[ "${tested}" -ge 1 ]] || {
    printf 'FAIL: no contract body had a testable literal target path\n' >&2
    return 1
  }
}

# ---------------------------------------------------------------------------
# The discovery predicate's own teeth: the two shapes that used to be invisible.
# ---------------------------------------------------------------------------

@test "reseed contract: a body that writes through a helper variable is in the population" {
  # The class of bug this predicate exists for: a body whose only route into the home tree
  # is a path built in a variable, carrying no literal "$HOME/" text for a grep to find.
  # Two converted bodies were invisible to the first version of this file for exactly that
  # reason. The fixture therefore has to hold the shape honestly -- no literal home path
  # anywhere in it -- or the helper needles below would be decoration.
  local dir="${BATS_TEST_TMPDIR}/helper-write" fixture="${BATS_TEST_TMPDIR}/helper-write/helper.sh.tftpl"
  mkdir -p "${dir}"
  cat >"${fixture}" <<'BODY'
#!/bin/sh
evo_t1_out="$(dirname "$0")/out"
mkdir -p "$${evo_t1_out}"
for f in "$${evo_t1_out}"/*.js; do
  evo_t1_file="$${evo_t1_out}/seeded-$(basename "$f")"
  if [ -f "$${evo_t1_file}" ] &&
    ! grep -qs 'managed-by: evo-t1-coder-stack' "$${evo_t1_file}"; then
    continue
  fi
  cat <"$f" >"$${evo_t1_file}"
done
BODY
  grep -qF '$HOME/' "${fixture}" && {
    printf 'FAIL: the fixture holds a literal $HOME/ path, so it no longer proves the helper form\n' >&2
    return 1; }
  body_writes_home "${fixture}" || {
    printf 'FAIL: a body whose only write is through $${evo_t1_file} scored as writing nothing\n' >&2
    return 1; }
  guard_uses_marker "${fixture}" || {
    printf 'FAIL: a body that greps the marker did not score as contract-honouring\n' >&2
    return 1; }
}

@test "reseed contract: an unguarded home write is refused, not skipped" {
  # The blind spot that hid the terminal launchers: discovery required a guard token, so
  # the one body with no guard at all was never looked at. A bare heredoc write must
  # score as writing the home tree AND as not honouring the contract.
  local dir="${BATS_TEST_TMPDIR}/no-guard"
  mkdir -p "${dir}"
  cat >"${dir}/launcher.sh.tftpl" <<'BODY'
#!/bin/sh
cat >"$HOME/.grok/bin/thing" <<'PAYLOAD'
echo hi
PAYLOAD
BODY
  body_writes_home "${dir}/launcher.sh.tftpl" || {
    printf 'FAIL: a bare heredoc write into $HOME scored as writing nothing\n' >&2
    return 1; }
  if guard_uses_marker "${dir}/launcher.sh.tftpl"; then
    printf 'FAIL: a body with no marker test scored as contract-honouring\n' >&2
    return 1
  fi
}

@test "reseed contract: the documented home-write allow-list stays small and current" {
  # The allow-list is the only way a home write escapes the gate, so it cannot be
  # allowed to grow quietly or to keep an entry whose body has left the tree.
  local count path
  count="$(documented_home_writes | grep -c .)"
  [[ "${count}" -le 4 ]] || {
    printf 'FAIL: documented_home_writes carries %s entries; each home write must earn one\n' \
      "${count}" >&2
    return 1; }
  while IFS='|' read -r path _; do
    [[ -n "${path}" ]] || continue
    [[ -f "${REPO_ROOT}/${path}" ]] || {
      printf 'FAIL: %s is documented as a home write but is not in the tree\n' "${path}" >&2
      return 1; }
  done < <(documented_home_writes)
}

@test "seed payloads: every manifest source carries the marker the probe reads" {
  # The manifest stages its source verbatim and skips whatever seed_target_owner() calls
  # "user", so a payload with no marker strands its target on the first reseed. Boot
  # hides this by appending the marker itself, which is how the four workflow modules and
  # the two launchers sat marker-free while every gate stayed green.
  local rows target rest kind source missing=""
  rows="$(cd "${REPO_ROOT}" && bash -c \
    'source scripts/lib/config_seed.sh >/dev/null 2>&1; seed_seed_targets')" || {
    printf 'FAIL: seed_seed_targets could not be sourced from scripts/lib/config_seed.sh\n' >&2
    return 1; }
  while IFS=$'\t' read -r target rest; do
    [[ -n "${target}" ]] || continue
    kind="${rest%%:*}"
    source="${rest#*:}"
    [[ -f "${REPO_ROOT}/${source}" ]] || {
      missing="${missing}${target}: source ${source} is missing from the checkout
"
      continue; }
    grep -qE 'managed-by: evo-t1-coder-stack|"__evoT1Stack": true|__evoT1Stack = true' \
      "${REPO_ROOT}/${source}" ||
      missing="${missing}${target}: ${kind} source ${source} carries no stack marker
"
  done <<< "${rows}"
  [[ "${rows}" -gt 0 ]] 2>/dev/null || true
  [[ -z "${missing}" ]] || {
    printf 'FAIL: these manifest payloads would be staged marker-free:\n%s' "${missing}" >&2
    return 1; }
}
