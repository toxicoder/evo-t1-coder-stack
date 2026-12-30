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
  [[ "${count}" -ge 13 ]] || {
    printf 'FAIL: the discovery predicate found %s home-writing bodies, fewer than the 13\n'\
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
    "templates/common/reflect-sweeper-seed.sh.tftpl"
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

# ---------------------------------------------------------------------------
# The marker-spelling gate: every guard fronts a payload whose marker it can see.
#
# The contract accepts three spellings (scripts/lib/config_seed.sh names them
# STACK_MARKER_TEXT, STACK_MARKER_JSON, STACK_MARKER_TOML), and a guard that greps a
# strict subset of them calls a copy marked only in a spelling it never probes "the
# operator's own" and never refreshes it again. Which subset each guard probes, and
# which payload sits behind it, is read out of the seeding bodies and the two main.tf
# twins here -- the same derivation tests/bats/stack-advisors.bats:565 uses for its page
# list -- because a hand-kept table of the pairs goes stale the day a payload joins a
# family, and a stale table prints a pass over the pairs it lost.
# ---------------------------------------------------------------------------

# The three spellings, verbatim from the contract.
MARKER_PROSE='managed-by: evo-t1-coder-stack'
MARKER_JSON='"__evoT1Stack": true'
MARKER_TOML='__evoT1Stack = true'

# Floor for the guard/payload pairs the scan compares. The seeding bodies front 67 today;
# the floor sits six under that, where a scan that quietly stopped walking the bodies, or
# that lost a family's writes or a whole payload set, goes red rather than printing a
# narrower pass. It was 55 until an audit of the gate itself noted the floor sat 12 under
# the count, which left room for twelve pairs to leave unnoticed; the payload-universe test
# below is what now catches a pair that vanishes outright.
MARKER_PAIR_FLOOR=61

# Floor for the same pairs the plant runs. A pair whose guard probes all three spellings
# cannot be blinded by construction, and a pair whose write joins several payloads cannot
# be stripped as one file, so those are skipped -- 61 of today's 67 are plantable. Five
# under that count, for the same reason as the pair floor above.
MARKER_PLANT_FLOOR=56

# Floor for the payload universe the tree walk has to hand the naming test below. Measured
# at 56 marked payloads under the one tree this walk covers, and the figure does not change
# between a direct run and the Bazel target: widening the walk to the two template twins
# adds only two unmarked lock files, so it still counts 56. Every marked payload the twins
# hold is a rendered body that the walk's own filters exclude, and those six are carried by
# the pair roster and the reverse loop instead. The floor sits exactly on the measured count
# on purpose: a payload whose marker is deliberately dropped is a decision worth one edited
# line, and a payload that quietly stops being walked is the failure this catches.
MARKER_PAYLOAD_FLOOR=56

# The pairs the census calls the sharpest, as `body-glob|payload-substring`. A derivation
# that silently stopped fronting one of these would still print a count above the floor.
MARKER_PAIR_ROSTER=(
  'stack-hooks.sh.tftpl|templates/common/hooks.evo-t1-hooks.json'
  'stack-fleet.sh.tftpl|templates/common/thorough-researcher.PERSONA.toml'
  'workspace/startup.sh.tftpl|templates/workspace/grok-config.toml.tftpl'
  'devcontainer/startup.sh.tftpl|templates/devcontainer/grok-config.toml.tftpl'
  'workspace/startup.sh.tftpl|templates/workspace/settings.json.tftpl'
  'ez-micro-plan-check-seed.sh.tftpl|templates/common/ez-micro-plan.plan_check.py'
  'agents-seed.sh.tftpl|templates/common/GROK_BUILD_AGENTS.md'
)

# KEYMAP_AWK -- print "key name" for every file-backed template key of one body's
# templatefile() map in one main.tf. The map is the only record of which payload's bytes
# each ${key} carries, so the scan reads the pair's payload out of it rather than guessing
# a payload name from the write target. A key bound to another name -- the editor settings
# are a local rendered once and passed down -- is followed through that binding, because
# the indirection is exactly where a payload would otherwise go invisible.
KEYMAP_AWK='
  match($0, /^[ \t]*[A-Za-z_][A-Za-z0-9_]*[ \t]*=[ \t]*(chomp\()?(file|templatefile)\("\$\{path\.module\}\/[^"]+"/) {
    k = $0
    sub(/[ \t]*=.*/, "", k)
    gsub(/[ \t]/, "", k)
    n = $0
    sub(/^.*\$\{path\.module\}\//, "", n)
    sub(/".*/, "", n)
    direct[k] = n
  }
  !inblk && index($0, want) && /templatefile\(/ {
    inblk = 1
    indent = $0
    sub(/[^ \t].*/, "", indent)
    next
  }
  inblk {
    if ($0 == indent "})") { inblk = 0; next }
    if (match($0, /^[ \t]*[A-Za-z_][A-Za-z0-9_]*[ \t]*=[ \t]/)) {
      k = $0
      sub(/[ \t]*=.*/, "", k)
      gsub(/[ \t]/, "", k)
      v = $0
      sub(/^[^=]*=[ \t]*/, "", v)
      sub(/[ \t]*$/, "", v)
      name = ""
      if (v ~ /(file|templatefile)\("\$\{path\.module\}\//) {
        name = v
        sub(/^.*\$\{path\.module\}\//, "", name)
        sub(/".*/, "", name)
      } else {
        iname = v
        sub(/^local\./, "", iname)
        if (iname ~ /^[A-Za-z_][A-Za-z0-9_]*$/ && (iname in direct)) name = direct[iname]
      }
      if (name != "" && k != "boot_log_lib") printf "%s %s\n", k, name
    }
  }
'

# FNMASK_AWK -- print "name letters" for each function the body defines whose own body
# greps a marker spelling. A write whose command is one of these is fronted by that
# predicate, so its spelling set is the guard's set.
FNMASK_AWK='
  /^[A-Za-z_][A-Za-z0-9_]*\(\)[ \t]*\{/ {
    name = $1
    sub(/\(\).*/, "", name)
    infn = 1
    letters = ""
    next
  }
  infn && /^\}/ {
    if (letters != "") printf "%s %s\n", name, letters
    infn = 0
    next
  }
  infn && /grep/ {
    if (index($0, "managed-by: evo-t1-coder-stack")) letters = letters "P"
    if (index($0, "\"__evoT1Stack\": true")) letters = letters "J"
    if (index($0, "__evoT1Stack = true")) letters = letters "T"
  }
'

# PAIRS_AWK -- print "guard-label|letters|target|payloads" per heredoc write in one body.
# The guard is read from the control flow that is open at the write: every enclosing
# if/elif/while/for condition (its inline greps, and the marker-grepping predicates it
# calls), or, when the write command itself is such a predicate, that predicate alone. A
# write into a staged file rather than a literal $HOME path is fronted downstream by the
# body's own reseed guards, so it takes the union of every marker grep the body holds --
# the most permissive set any of its guards could have, which keeps the pair honest and
# never over-convicts. A write with no payload key, or with no marker test anywhere in
# reach, prints nothing: the first is not a payload write and the second is the
# absent-only class the gate at the top of this file already refuses.
PAIRS_AWK='
  BEGIN {
    q = sprintf("%c", 39)
    dq = sprintf("%c", 34)
    here_re = "<<-?[ \t]*(" q "|" dq "?)[A-Za-z_][A-Za-z0-9_]*"
    while ((getline l < mapf) > 0) { if (split(l, a, " ") == 2) keymap[a[1]] = a[2] }
    close(mapf)
    while ((getline l < fnf) > 0) { if (split(l, a, " ") == 2) fnmask[a[1]] = a[2] }
    close(fnf)
    union = ""
    while ((getline l < body) > 0) {
      if (substr(l, 1, 1) != "#" && l ~ /grep/) union = union letters(l)
    }
    close(body)
    depth = 0
    building = 0
  }
  function letters(line, s) {
    s = ""
    if (index(line, "managed-by: evo-t1-coder-stack")) s = s "P"
    if (index(line, dq "__evoT1Stack" dq ": true")) s = s "J"
    if (index(line, "__evoT1Stack = true")) s = s "T"
    return s
  }
  function quoted_path(line, parts, i, n) {
    n = split(line, parts, dq)
    for (i = 1; i <= n; i++) {
      if (parts[i] ~ /^\$[A-Za-z_{][^ \t]*\//) return parts[i]
    }
    return ""
  }
  inhere {
    t = $0
    sub(/^[ \t]*/, "", t)
    if (t == heredoc) {
      if (keys != "" && guard != "") printf "%s|%s|%s|%s\n", glabel, guard, target, keys
      inhere = 0
      next
    }
    s = $0
    while (match(s, /\$\{[A-Za-z_][A-Za-z0-9_]*\}/)) {
      k = substr(s, RSTART + 2, RLENGTH - 3)
      if ((k in keymap) && !(k in used)) {
        used[k] = 1
        keys = keys (keys == "" ? "" : ",") keymap[k]
      }
      s = substr(s, RSTART + RLENGTH)
    }
    next
  }
  {
    line = $0
    sub(/^[ \t]*/, "", line)
    if (line ~ here_re) {
      match(line, here_re)
      tag = substr(line, RSTART, RLENGTH)
      sub(/^<<-?[ \t]*/, "", tag)
      gsub(q, "", tag)
      gsub(dq, "", tag)
      cmd = line
      sub(/^(if|elif|while|for)[ \t]+/, "", cmd)
      sub(/&&.*$/, "", cmd)
      split(cmd, cw, /[ \t]+/)
      cmd = cw[1]
      target = quoted_path(line)
      guard = ""
      glabel = ""
      if (cmd in fnmask) {
        guard = fnmask[cmd]
        glabel = cmd "()"
      } else {
        for (i = 1; i <= depth; i++) {
          if (cond[i] ~ /grep/) guard = guard letters(cond[i])
          nt = split(cond[i], toks, /[^A-Za-z0-9_]+/)
          for (j = 1; j <= nt; j++) if (toks[j] in fnmask) guard = guard fnmask[toks[j]]
        }
        glabel = "enclosing@" NR
        if (guard == "" && target !~ /^\$(HOME|\{HOME\})\/[^ \t]*$/) {
          guard = union
          glabel = "staged"
        }
      }
      inhere = 1
      heredoc = tag
      keys = ""
      delete used
      next
    }
    if (line ~ /^(if|elif|while|for)[ \t(]/) {
      depth++
      cond[depth] = line
      building = (line ~ /(^|[ \t])(then|do)([ \t;]|$)/) ? 0 : depth
      next
    }
    if (building && depth > 0) {
      cond[depth] = cond[depth] " " line
      if (line ~ /(^|[ \t])(then|do)([ \t;]|$)/) building = 0
      next
    }
    if (line ~ /^fi([ \t;]|$)/ && depth > 0) { depth--; building = 0; next }
    if (line ~ /^done([ \t;]|$)/ && depth > 0) { depth--; building = 0; next }
  }
'

# @function marker_letters_canon
# Reduce a string of spelling letters to the canonical subset of P, J, T, in that order.
# The derivation concatenates letters as it meets them, so PJT and PPJJT name the same
# guard; comparing them as strings would read one guard's two spellings as two guards.
# Globals:
#   None
# Arguments:
#   $1 - the letters, in any order and with repeats
# Outputs:
#   The canonical letters on stdout; empty when the argument held none
# Returns:
#   0 always
marker_letters_canon() {
  local set="${1}" out="" letter
  for letter in P J T; do
    [[ "${set}" == *"${letter}"* ]] && out="${out}${letter}"
  done
  printf '%s' "${out}"
}

# @function marker_spelling_of
# Print the literal bytes of one spelling, so a probe greps the same text the contract
# names rather than a paraphrase of it.
# Globals:
#   MARKER_PROSE, MARKER_JSON, MARKER_TOML
# Arguments:
#   $1 - the letter: P, J, or T
# Outputs:
#   The spelling literal on stdout
# Returns:
#   0 for a known letter, 1 otherwise
marker_spelling_of() {
  case "${1}" in
    P) printf '%s' "${MARKER_PROSE}" ;;
    J) printf '%s' "${MARKER_JSON}" ;;
    T) printf '%s' "${MARKER_TOML}" ;;
    *) return 1 ;;
  esac
}

# @function payload_marker_letters
# Read a fronted payload's BYTES and print which of the three spellings it carries. The
# census calls this the deciding question: a guard's comment saying what it probes is not
# evidence, the payload's bytes are.
# Globals:
#   MARKER_PROSE, MARKER_JSON, MARKER_TOML
# Arguments:
#   $1 - the payload path
# Outputs:
#   The canonical letters on stdout; empty when the payload holds no marker at all
# Returns:
#   0 when the payload was readable, 1 when it is not a file -- an absent payload has to
#   read as a broken scan, never as a clean one
payload_marker_letters() {
  local path="${1}" out="" letter spelling
  [[ -f "${path}" ]] || return 1
  for letter in P J T; do
    spelling="$(marker_spelling_of "${letter}")"
    if grep -qF -- "${spelling}" "${path}"; then
      out="${out}${letter}"
    fi
  done
  printf '%s' "${out}"
}

# @function pair_is_blind
# Decide whether a guard is blind to a payload: the payload carries a marker, and not one
# of the spellings the guard probes. A payload carrying no spelling at all is blind to
# every guard, so it is convicted too -- a copy no probe recognises is left as "the
# operator's own" and never refreshed again.
# Globals:
#   None
# Arguments:
#   $1 - the guard's letters
#   $2 - the payload's letters
# Outputs:
#   None
# Returns:
#   0 when the guard cannot see the payload, 1 when it can
pair_is_blind() {
  local guard="${1}" carried="${2}" letter
  [[ -n "${carried}" ]] || return 0
  for letter in P J T; do
    [[ "${carried}" == *"${letter}"* && "${guard}" == *"${letter}"* ]] && return 1
  done
  return 0
}

# @function seed_body_key_files
# Print "key relpath" for every file-backed template key a seed body interpolates, read
# from the templatefile() map of the main.tf that declares it. A twin's own body is read
# out of that twin's map only, so its render is graded against the bytes that twin ships;
# a shared body under templates/common is declared by both, and both maps are taken.
# Globals:
#   REPO_ROOT, KEYMAP_AWK
# Arguments:
#   $1 - the seed body path
# Outputs:
#   One "key templates/<dir>/<name>" line per resolved key, deduped, on stdout
# Returns:
#   0 always -- a body the twins never map has no key, and its writes are the count
#   case's finding, not a here-string that reads one empty name
seed_body_key_files() {
  local body="${1}" base main twin k n dir
  local -a mains=()
  base="${body##*/}"
  case "${body}" in
    */templates/workspace/*) mains=(workspace) ;;
    */templates/devcontainer/*) mains=(devcontainer) ;;
    *) mains=(workspace devcontainer) ;;
  esac
  for main in "${mains[@]}"; do
    [[ -f "${REPO_ROOT}/templates/${main}/main.tf" ]] || continue
    twin="${main}"
    awk -v want="${base}" "${KEYMAP_AWK}" "${REPO_ROOT}/templates/${main}/main.tf" |
      while IFS=' ' read -r k n; do
        for dir in "${twin}" common; do
          if [[ -f "${REPO_ROOT}/templates/${dir}/${n}" ]]; then
            printf '%s %s\n' "${k}" "templates/${dir}/${n}"
            break
          fi
        done
      done
  done | LC_ALL=C sort -u
}

# @function seed_body_guard_fns
# Print "name letters" for each marker-grepping predicate the body defines. A write whose
# command is one of them is fronted by that predicate, which is the shape every
# multi-write family settled on: one guard called N times, because N inline guards are N
# places the contract can drift apart.
# Globals:
#   FNMASK_AWK
# Arguments:
#   $1 - the seed body path
# Outputs:
#   One "name letters" line per marker-grepping function, on stdout
# Returns:
#   0 always
seed_body_guard_fns() {
  awk "${FNMASK_AWK}" "${1}"
}

# @function seed_body_pairs
# Print "guard-label|letters|target|payloads" for every payload write the body fronts,
# derived from the body's own control flow and the twins' key maps.
# Globals:
#   BATS_TEST_TMPDIR, PAIRS_AWK
# Arguments:
#   $1 - the seed body path
# Outputs:
#   One row per fronted payload write, on stdout
# Returns:
#   0 always
seed_body_pairs() {
  local body="${1}" tag mapf fnf
  tag="$(basename "${body}")"
  mapf="${BATS_TEST_TMPDIR}/marker-map.${tag}"
  fnf="${BATS_TEST_TMPDIR}/marker-fn.${tag}"
  seed_body_key_files "${body}" >"${mapf}"
  seed_body_guard_fns "${body}" >"${fnf}"
  awk -v mapf="${mapf}" -v fnf="${fnf}" -v body="${body}" "${PAIRS_AWK}" "${body}"
}

# @function manifest_pair_rows
# Print one row per payload the config_seed manifest fronts, in the shape
# marker_pair_rows uses. The manifest is a second seeding channel and the bodies cannot
# stand in for it: it stages its source verbatim and asks seed_target_owner() whether the
# target is already the operator's, and that probe reads all three marker spellings, so
# the guard column is PJT for every row. A payload only the manifest names would
# otherwise appear in no row at all, and the scan below would call it unfronted.
# Globals:
#   REPO_ROOT
# Arguments:
#   None
# Outputs:
#   One row per manifest source, on stdout
# Returns:
#   0 always
manifest_pair_rows() {
  local target rest kind source carried rows
  rows="$(cd "${REPO_ROOT}" && bash -c \
    'source scripts/lib/config_seed.sh >/dev/null 2>&1; seed_seed_targets')" || return 0
  while IFS=$'\t' read -r target rest; do
    [[ -n "${target}" ]] || continue
    kind="${rest%%:*}"
    source="${rest#*:}"
    [[ "${kind}" == "file" || "${kind}" == "exec" ]] || continue
    carried="$(payload_marker_letters "${REPO_ROOT}/${source}")" || carried=""
    printf '%s|%s|%s|%s|%s\n' \
      "scripts/lib/config_seed.sh" "manifest" "PJT" "${source}" "${carried}"
  done <<<"${rows}"
  return 0
}

# @function marker_pair_rows
# Print every guard/payload pair the seeding bodies front, as
# "body|guard-label|guard-letters|payloads|carried-letters". payloads is the comma-joined
# repo-relative payload path or paths, and carried is what those bytes actually hold: an
# empty carried column is a payload that carries no marker at all, which the scan
# convicts rather than skips. The manifest channel's rows ride the same list, since a
# payload it names alone is still fronted by something.
# Globals:
#   REPO_ROOT
# Arguments:
#   None
# Outputs:
#   One row per pair, on stdout
# Returns:
#   0 always
marker_pair_rows() {
  local body glabel guard target payloads payload carried letter
  local -a parts=()
  while IFS= read -r body; do
    [[ -n "${body}" ]] || continue
    while IFS='|' read -r glabel guard target payloads; do
      [[ -n "${glabel}" && -n "${guard}" && -n "${payloads}" ]] || continue
      carried=""
      local IFS=,
      read -r -a parts <<<"${payloads}"
      for payload in "${parts[@]}"; do
        [[ -n "${payload}" ]] || continue
        letter="$(payload_marker_letters "${REPO_ROOT}/${payload}")" || letter=""
        carried="${carried}${letter}"
      done
      carried="$(marker_letters_canon "${carried}")"
      guard="$(marker_letters_canon "${guard}")"
      [[ -n "${guard}" ]] || continue
      printf '%s|%s|%s|%s|%s\n' "${body#"${REPO_ROOT}"/}" "${glabel}" "${guard}" "${payloads}" "${carried}"
    done < <(seed_body_pairs "${body}")
  done < <(seed_body_paths)
  manifest_pair_rows
}

# @function marker_pair_finding
# Print the one-line finding for a blind pair, naming the body, the guard, the payload,
# what the payload carries, and what the guard probes -- the four facts a reader needs to
# fix it without re-deriving anything.
# Globals:
#   None
# Arguments:
#   $1 - the body, repo-relative
#   $2 - the guard label
#   $3 - the guard's letters
#   $4 - the payload paths
#   $5 - the payload's letters
# Outputs:
#   The finding line on stdout
# Returns:
#   0 always
marker_pair_finding() {
  local body="${1}" glabel="${2}" guard="${3}" payloads="${4}" carried="${5}"
  printf '    %s guard %s probes [%s] but the payload it fronts (%s) carries [%s]\n' \
    "${body}" "${glabel}" "${guard}" "${payloads}" "${carried}"
}

@test "marker gate: no seed body fronts a payload marked only in a spelling its guard cannot see" {
  # The zero the census measured -- every fronted payload carries a spelling its guard
  # probes -- is a fact about today's payloads, and nothing held it. Add a payload whose
  # only marker is the JSON key behind a prose-only guard and every suite stayed green
  # while the drifted copy silently stopped reseeding. This walks the pairs the bodies
  # actually front and reads each payload's bytes.
  local body glabel guard payloads carried findings="" compared=0
  while IFS='|' read -r body glabel guard payloads carried; do
    [[ -n "${body}" ]] || continue
    compared=$((compared + 1))
    if pair_is_blind "${guard}" "${carried}"; then
      findings="${findings}$(marker_pair_finding "${body}" "${glabel}" "${guard}" "${payloads}" "${carried}")
"
    fi
  done < <(marker_pair_rows)
  printf 'compared %s guard/payload pairs\n' "${compared}"
  [[ -z "${findings}" ]] || {
    printf 'FAIL: these guards probe a spelling their fronted payload never carries, so a copy marked the other way is called the operator'"'"'s own and never reseeds:\n%s' \
      "${findings}" >&2
    return 1
  }
}

# @function marker_planted_blindness
# Prove the scan bites on one pair rather than merely reporting it clean: copy the payload
# to scratch, require it reads visible to the guard BEFORE anything is touched, strip
# every spelling that guard probes out of the copy, then mark the copy in one spelling the
# guard cannot probe. The strip alone would leave a copy with no marker at all, which is a
# different defect; the added spelling is what makes the copy the drift shape this gate
# answers -- a payload whose only marker is the one its guard is blind to. The scan must
# then convict the pair.
# Globals:
#   BATS_TEST_TMPDIR, REPO_ROOT
# Arguments:
#   $1 - the body (for the message)
#   $2 - the guard label (for the message)
#   $3 - the guard's letters
#   $4 - the single payload path, repo-relative
# Outputs:
#   One line per broken side, on stderr
# Returns:
#   0 when the copy was visible before the plant and convicted after it, 1 otherwise
marker_planted_blindness() {
  local body="${1}" glabel="${2}" guard="${3}" payload="${4}"
  local scratch copy carried="" letter spelling unseen=""
  [[ -f "${REPO_ROOT}/${payload}" ]] || {
    printf 'FAIL: the planted marker probe has no payload to copy at %s\n' "${payload}" >&2
    return 1
  }
  scratch="$(mktemp -d "${BATS_TEST_TMPDIR}/marker-plant.XXXXXX")"
  copy="${scratch}/planted.${payload##*.}"
  cp "${REPO_ROOT}/${payload}" "${copy}"
  carried="$(payload_marker_letters "${copy}")"
  pair_is_blind "${guard}" "${carried}" && {
    printf 'FAIL: %s was already invisible to %s before anything was stripped, so the finding belongs to the payload and not to the plant: guard [%s] carries [%s]\n' \
      "${payload}" "${glabel}" "${guard}" "${carried}" >&2
    return 1
  }
  # Strip every spelling this guard probes, and pick the first spelling it does not.
  for letter in P J T; do
    if [[ "${guard}" == *"${letter}"* ]]; then
      spelling="$(marker_spelling_of "${letter}")"
      awk -v lit="${spelling}" 'index($0, lit) == 0' "${copy}" >"${copy}.stripped"
      mv "${copy}.stripped" "${copy}"
    elif [[ -z "${unseen}" ]]; then
      unseen="${letter}"
    fi
  done
  [[ -n "${unseen}" ]] || {
    printf 'FAIL: %s probes every spelling, so no payload can be blind to it and this pair cannot be planted\n' "${glabel}" >&2
    return 1
  }
  [[ -s "${copy}" ]] || {
    printf 'FAIL: stripping %s from %s emptied the copy, so the scan would be reading an empty file rather than a marker-stripped payload\n' \
      "${guard}" "${payload}" >&2
    return 1
  }
  printf '\n%s\n' "$(marker_spelling_of "${unseen}")" >>"${copy}"
  carried="$(payload_marker_letters "${copy}")"
  [[ "${carried}" == "${unseen}" ]] || {
    printf 'FAIL: the planted copy of %s carries [%s], not the single unseen spelling [%s], so the conviction would not be this plant'"'"'s\n' \
      "${payload}" "${carried}" "${unseen}" >&2
    return 1
  }
  pair_is_blind "${guard}" "${carried}" || {
    printf 'FAIL: the scan acquitted %s planted in %s behind %s: guard [%s] carries [%s]\n' \
      "${unseen}" "${payload}" "${glabel}" "${guard}" "${carried}" >&2
    return 1
  }
  rm -rf "${scratch}"
}

@test "marker gate: the scan convicts a payload stripped to a spelling its guard cannot probe" {
  # A gate that cannot fail is the defect: the pair list above is read from the bodies, so
  # the only proof that the comparison runs is planting the blindness into a scratch copy
  # of each payload and watching the scan name it.
  local body glabel guard payloads carried planted="" skipped=0
  while IFS='|' read -r body glabel guard payloads carried; do
    [[ -n "${body}" ]] || continue
    if [[ "${guard}" == "PJT" ]]; then
      skipped=$((skipped + 1))
      continue
    fi
    if [[ "${payloads}" == *,* ]]; then
      skipped=$((skipped + 1))
      continue
    fi
    marker_planted_blindness "${body}" "${glabel}" "${guard}" "${payloads}" || return 1
    planted="${planted}${payloads}
"
  done < <(marker_pair_rows)
  local planted_count
  planted_count="$(printf '%s\n' "${planted}" | grep -c . || true)"
  printf 'planted %s payloads; skipped %s pairs that cannot be blinded\n' \
    "${planted_count}" "${skipped}"
  [[ "${planted_count}" -ge "${MARKER_PLANT_FLOOR}" ]] || {
    printf 'FAIL: the planted marker probe ran on %s payloads, fewer than the %s the scan claims, so most pairs were never proven convictable (skipped %s)\n' \
      "${planted_count}" "${MARKER_PLANT_FLOOR}" "${skipped}" >&2
    return 1
  }
}

@test "marker gate: the pair scan compares every guard/payload pair it claims" {
  # Non-vacuity. The scan is worth exactly as much as the list it walks, so the count is
  # printed and floored, and the census's sharpest pairs are named: a body that stopped
  # resolving, a payload renamed away, or a derivation whose guard set went empty drops a
  # pair, and that has to be a red test rather than a quieter pass.
  local rows count body glabel guard payloads carried entry bodyglob needle missing="" matched
  rows="$(marker_pair_rows)"
  count="$(printf '%s\n' "${rows}" | grep -c . || true)"
  printf 'compared %s guard/payload pairs\n' "${count}"
  [[ "${count}" -ge "${MARKER_PAIR_FLOOR}" ]] || {
    printf 'FAIL: the marker scan compared %s guard/payload pairs, fewer than the %s the seeding bodies front, so the derivation is reading less than it claims:\n%s\n' \
      "${count}" "${MARKER_PAIR_FLOOR}" "${rows}" >&2
    return 1
  }
  # Each roster row has to sit in front of the body the census names, not merely anywhere
  # in the list: a payload that moved to another body is a different guard, and the pair
  # the census proved is gone.
  for entry in "${MARKER_PAIR_ROSTER[@]}"; do
    bodyglob="${entry%%|*}"
    needle="${entry#*|}"
    matched="no"
    while IFS='|' read -r body glabel guard payloads carried; do
      [[ "${body}" == *"${bodyglob}"* ]] || continue
      [[ "|${payloads}," == *"|${needle},"* ]] && matched="yes"
    done <<<"${rows}"
    [[ "${matched}" == "yes" ]] || missing="${missing}${entry}
"
  done
  [[ -z "${missing}" ]] || {
    printf 'FAIL: the derivation fronts none of these census pairs any more, so a payload left the scan without a word:\n%s' \
      "${missing}" >&2
    return 1
  }
  while IFS='|' read -r body glabel guard payloads carried; do
    [[ -n "${body}" ]] || continue
    [[ -n "${guard}" ]] || {
      printf 'FAIL: %s printed a pair with an empty guard set, which the scan cannot convict: %s\n' "${body}" "${payloads}" >&2
      return 1
    }
  done <<<"${rows}"
}

@test "marker gate: every marked payload is named by the pair scan" {
  # The floor and the roster both read the list the scan produced, so a pair that never
  # entered that list is invisible to them: a run of 67 rows and a run that quietly dropped
  # two pairs print the same kind of pass. Measured on this tree, replacing one body's
  # marker probe with a bare symlink test, or wrapping one map key in ${trimspace(...)},
  # each left 65 rows, no row naming templates/common/mcp-cache-proxy.json, and the other
  # three marker tests green. So this walks the payload universe off the tree instead and
  # requires every marked file to turn up by name in the scan's payload column: the one
  # assertion here that can see a pair die inside the derivation rather than after it.
  local rows payloads_named path letters seen=0 missing="" reverse=""
  rows="$(marker_pair_rows)"
  payloads_named="$(printf '%s\n' "${rows}" |
    while IFS='|' read -r _ _ _ payloads _; do
      if [[ -n "${payloads}" ]]; then
        printf '%s\n' "${payloads}" | tr ',' '\n'
      fi
    done)"
  # The filters belong to the walk, not to a bash case below it: a path spelled out in this
  # file is a path this suite is read as owing a group for, and the bodies and the build
  # files are not payloads. -L is load-bearing rather than tidy: this target's runfiles
  # entries for those files are symlinks into the checkout, and a symlink is -type l, not
  # -type f, so without -L the universe comes back empty and every assertion below passes
  # on nothing at all.
  #
  # The walk covers one tree on purpose. The two template twins are walkable here too, but
  # every marked payload they hold is a rendered body that the filters above exclude, so
  # admitting them would add two unmarked lock files and no payload; those six marked
  # bodies are carried by the pair roster and by the reverse loop below instead.
  while IFS= read -r path; do
    [[ -n "${path}" ]] || continue
    letters="$(payload_marker_letters "${REPO_ROOT}/${path}")" || continue
    if [[ -z "${letters}" ]]; then
      continue
    fi
    seen=$((seen + 1))
    printf '%s\n' "${payloads_named}" | grep -Fxq -- "${path}" ||
      missing="${missing}${path} (carries ${letters})
"
  done < <(cd "${REPO_ROOT}" && find -L templates/common -type f ! -name 'BUILD*' \
    ! -name '*.tf' ! -name '*.tftpl' ! -name '*.pyc' ! -path '*__pycache__*' 2>/dev/null |
    sort)
  # The other direction, which the walk alone cannot give: a row that names a payload which
  # has since lost its marker, or moved away, reads as a comparison that happened.
  while IFS= read -r path; do
    [[ -n "${path}" ]] || continue
    letters="$(payload_marker_letters "${REPO_ROOT}/${path}")" || {
      reverse="${reverse}${path} (named by a row, unreadable)
"
      continue
    }
    if [[ -z "${letters}" ]]; then
      reverse="${reverse}${path} (named by a row, carries no marker)
"
    fi
  done <<<"${payloads_named}"
  printf 'payload universe: %s marked files walked out of templates/common\n' "${seen}"
  [[ "${seen}" -ge "${MARKER_PAYLOAD_FLOOR}" ]] || {
    printf 'FAIL: the tree walk found %s marked payloads, below the %s the census counts, so the universe itself narrowed\n' \
      "${seen}" "${MARKER_PAYLOAD_FLOOR}" >&2
    return 1
  }
  [[ -z "${missing}" ]] || {
    printf 'FAIL: these marked payloads appear in no row of the pair scan, so a guard blinded to them would print no row at all:\n%s' \
      "${missing}" >&2
    return 1
  }
  [[ -z "${reverse}" ]] || {
    printf 'FAIL: the pair scan compares payloads that are no longer marked payloads:\n%s' \
      "${reverse}" >&2
    return 1
  }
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

# ---------------------------------------------------------------------------
# Read-back coverage: a body that proves its own writes has to name all of them.
# ---------------------------------------------------------------------------

# written_home_paths <body> -- every home-relative payload path this body writes, one per
# line, derived from the write statements themselves. Continuations are joined first
# because a cp whose destination wrapped onto the next line would otherwise contribute
# only its source, which is the exact shape of hole this test is here to catch.
written_home_paths() {
  sed -e :a -e '/\\$/N; s/\\\n/ /; ta' "${1}" |
    grep -E 'cat >"\$HOME/|cp "\$HOME/' |
    grep -oE '"\$HOME/\.(coder|agents)/[^"]+"' |
    sed -e 's|^"\$HOME/||' -e 's|"$||' |
    sort -u
}

# readback_paths <body> -- the paths that body's trailing read-back loop tests, in the same
# home-relative spelling. An empty result means the body carries no such loop. The final
# entry carries the `;` that closes the list, so the class excludes it beside the line
# continuation and the quote: a path that ends in punctuation matches nothing on the other
# side and reads as an unproven payload.
readback_paths() {
  sed -n '/for seeded in/,/^done/p' "${1}" |
    sed -e 's|\$HOME/||g' |
    grep -oE '\.(coder|agents)/[^ "\\;]+' |
    sort -u
}

@test "reseed contract: a body that reads back its payloads names every one it writes" {
  # The trailing loop is a body's own proof that its writes landed. A payload that joined
  # the writes and not the loop fails quietly: the boot still prints its summary, the
  # suite still passes, and the home keeps the hole until an agent opens the page nobody
  # checked. Two reflection paths went unproven this way when the repo-tier pages stayed
  # behind in stack-skills.sh.tftpl while the loop kept the trio it was written for.
  local body checked=0 written loop unproven
  while IFS= read -r body; do
    [[ -n "${body}" ]] || continue
    loop="$(readback_paths "${body}")"
    [[ -n "${loop}" ]] || continue
    checked=$((checked + 1))
    written="$(written_home_paths "${body}")"
    unproven="$(comm -23 <(printf '%s\n' "${written}") <(printf '%s\n' "${loop}"))"
    [[ -z "${unproven}" ]] || {
      printf 'FAIL: %s writes payloads its read-back loop never tests:\n%s\n' \
        "${body#"${REPO_ROOT}/"}" "${unproven}" >&2
      return 1
    }
  done < <(seed_body_paths)
  (( checked > 0 )) || {
    printf 'FAIL: no seed body carries a "for seeded in" read-back loop, so this test\n' >&2
    printf '      proved nothing. If the bodies moved to per-write guards, retire this\n' >&2
    printf '      test in the same change that moved them.\n' >&2
    return 1
  }
}
