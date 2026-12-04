#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## seed-reseed.bats -- the reseed contract every seed body must honour.
#
# The contract scripts/lib/config_seed.sh:564-570 states and enforces with cmp -s at
# :643: a file that is absent gets a fresh seed, a copy carrying the stack marker
# (managed-by: evo-t1-coder-stack) is stack-owned and gets the current payload when
# it drifted, and a marker-free copy belongs to the operator and stays untouched.
#
# Every seed body that writes a file into $HOME under a guard must honour this
# contract. An absent-only guard ([ ! -f ] without the marker check) freezes every
# copy at whatever the first boot wrote, so a seed rule that landed afterwards never
# reaches the home the CLI reads -- the silent gap this suite refuses.
#
# The body list is derived from the tree, never hand-listed: the glob finds every
# .sh.tftpl that writes into $HOME under a guard, and a body whose guard checks only
# file absence without the marker fails the suite with its path named. The next body
# that lands absent-only is caught without anyone editing this file.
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

# seed_body_paths -- print every .sh.tftpl that writes into $HOME under a guard.
# These are the seed bodies the reseed contract applies to.
seed_body_paths() {
  local f
  for f in "${REPO_ROOT}"/templates/common/*.sh.tftpl \
           "${REPO_ROOT}"/templates/workspace/startup.sh.tftpl \
           "${REPO_ROOT}"/templates/devcontainer/startup.sh.tftpl; do
    [[ -f "${f}" ]] || continue
    # A seed body writes into $HOME AND has a file-existence guard.
    if grep -q 'cat >"\$HOME\|cat >"$HOME\|cp .*\$HOME\|cp .*"\$HOME\|>"\$HOME\|>"$HOME' "${f}" &&
       grep -qE '\[ ! -f |\[ -f |grep.*-.*f |stack_seed_wanted|seed_coder|seed_twin|evo_t1_seed_wanted|evo_t1_repo_writable' "${f}"; then
      printf '%s\n' "${f}"
    fi
  done
}

# guard_uses_marker <body> -- does this body's guard check for the stack marker?
# Returns 0 if the body honours the reseed contract (grep for managed-by or
# __evoT1Stack in a guard context), 1 if it is absent-only.
guard_uses_marker() {
  local body="${1}"
  grep -qE "grep.*-.*s.*'${MARKER}'|grep.*-.*s.*\"${MARKER}\"|grep.*-.*s.*'__evoT1Stack'|grep.*-.*q.*${MARKER}|grep.*-.*q.*__evoT1Stack|grep.*-.*qs.*managed-by" "${body}"
}

# absent_only_bodies -- print seed bodies whose guard is absent-only.
absent_only_bodies() {
  local body
  for body in $(seed_body_paths); do
    [[ -n "${body}" ]] || continue
    if ! guard_uses_marker "${body}"; then
      printf '%s\n' "${body}"
    fi
  done
}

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

@test "reseed contract: every seed body guards with the marker, not file absence alone" {
  # The suite's primary claim: the next body that lands absent-only is caught here
  # without editing this file. A body that writes into $HOME under [ ! -f ] without
  # checking the marker froze every copy at the first boot and could never repair
  # drift -- which is the failure config_seed.sh:564-570 was written to prevent.
  local violations="" body
  while IFS= read -r body; do
    [[ -n "${body}" ]] || continue
    violations="${violations}${body}
"
  done < <(absent_only_bodies)
  if [[ -n "${violations}" ]]; then
    printf 'FAIL: these seed bodies guard writes with [ ! -f ] alone and never check the stack marker -- they must honour the reseed contract (config_seed.sh:564-570):\n%s' \
      "${violations}" >&2
    return 1
  fi
}

@test "reseed contract: the seed-body glob is not empty" {
  # A vacuous glob proves nothing: if the detection broke, the gate above passes
  # while checking no body at all.
  local count
  count="$(seed_body_paths | wc -l | tr -d ' ')"
  [[ "${count}" -ge 6 ]] || {
    printf 'FAIL: the seed-body glob found %s bodies, fewer than the 6 the reseed\n'\
'contract covers, so the detection is broken:\n%s\n' \
      "${count}" "$(seed_body_paths)" >&2
    return 1
  }
}

@test "reseed contract: the contract-honouring set includes the bodies this change moved" {
  # The six named bodies plus the startup twins were just moved from absent-only to
  # the contract; if any vanished from the contract set the glob or the marker
  # detection broke, and the gate above would pass vacuously.
  local -a expected=(
    "templates/common/stack-skills.sh.tftpl"
    "templates/common/trunk-refactor-seed.sh.tftpl"
    "templates/common/reflect-seed.sh.tftpl"
    "templates/common/stack-fleet.sh.tftpl"
    "templates/common/stack-repo-skills.sh.tftpl"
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
      printf 'FAIL: %s overwrote the operator-owned %s -- the body must spare a marker-free file (config_seed.sh:564-570)\n' "${body}" "${target}" >&2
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
      printf 'FAIL: %s left the stale marker-carrying %s untouched -- the body must reseed a drifted stack-owned copy (config_seed.sh:564-570)\n' "${body}" "${target}" >&2
      return 1
    fi
    tested=$((tested + 1))
  done
  [[ "${tested}" -ge 1 ]] || {
    printf 'FAIL: no contract body had a testable literal target path\n' >&2
    return 1
  }
}
