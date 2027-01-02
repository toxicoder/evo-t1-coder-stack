#!/usr/bin/env bats
#
# ## startup-script-size.bats - the startup script has to fit in one execve argument.
#
# The Coder agent runs coder_agent.startup_script as `bash -c <body>`, so the whole
# rendered body travels as a single argument to execve(2). Linux caps one argument at
# MAX_ARG_STRLEN, 32 pages = 131072 bytes, and past that the fork fails outright: the
# agent logs `fork/exec /bin/bash: argument list too long` with exit_code=255 a few
# milliseconds in, the home directory is never seeded, and the workspace banner reads
# "A startup script has failed". Nothing in this repo bounded that, so the payload
# crept for six commits (104 KB, 117 KB, 127 KB, 128 KB, 129 KB, 130 KB) and one
# documentation commit crossed the wall at 135 KB and broke every workspace recreate.
#
# The body is not one file: main.tf composes it from startup.sh.tftpl plus every
# templates/common/ payload it inlines, so any edit to the rulebook, the skills, the
# tmux config, the notes seeder, or the Grok config moves this number. The suite sums
# exactly what main.tf passes and holds it under BOUND, which keeps the 4 KiB margin
# scripts/push-template.sh enforces below the ceiling the kernel measures. That margin
# is a reserve, not room for another documentation-sized payload: a payload of that
# size rides its own coder_script body, which the rulebook-escape test below pins.
#
# Under //tests:shell_coverage the suites run against the instrumented mirror, where
# every production .sh body carries a ledger statement and so weighs more than the
# file that ships. A budget on exec'd bytes has to be a budget on the shipping bytes,
# so every size measurement here resolves its tree through bats_source_repo_root and
# only the production functions it loads come from REPO_ROOT.
# It also pins the escape the stack uses when a payload outgrows the argument:
# GROK_BUILD_AGENTS.md, the largest of them, rides coder_script.agents_seed's own body,
# and the startup argument is held well under the budget so the rulebook can grow
# again without crossing a wall nobody sees until a workspace fails to boot.
#
# Usage: bazelisk test //tests:bats_startup_script_size_test   (from any cwd)
# Safety: reads the two template twins, their staged payloads, the push guard and its
# awk reader; writes nothing.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
MEASURE_ROOT=""

# The kernel's own limit, measured rather than recalled: see the ceiling test below.
readonly ARG_LIMIT=131072
# The budget the twins have to stay inside. 4 KiB of slack under the ceiling is about
# one documentation-sized commit, which is the point: a future addition trips this
# gate in review instead of tripping the agent on someone's workspace.
readonly BOUND=126976
# The margin the rulebook-escape test below holds under the wall. It is the same 4 KiB
# the budget above and scripts/push-template.sh carry, because that is the widest
# reserve the twins actually hold: 12 KiB, the figure this gate used to demand, was
# crossed by a 12-line comment added to the grok-config twins, which is how the claim
# it made about room for a documentation-sized payload was found to be false.
readonly WALL_RESERVE=4096

# Two trees, on purpose. REPO_ROOT is where the production shell this suite loads
# lives, which under //tests:shell_coverage is the instrumented mirror, so a function
# this suite runs still records its ledger mark. MEASURE_ROOT is where the payload
# bytes this suite counts lives, and that has to be the checkout that ships.
setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  MEASURE_ROOT="$(bats_source_repo_root)" || {
    printf 'EVO_COV_SOURCE_ROOT=%s names no checkout, so the byte gate cannot run\n' \
      "${EVO_COV_SOURCE_ROOT:-}" >&2
    return 1
  }
}

# Resolve one name main.tf stages under ${path.module}: the twin's own file when it
# keeps one, and the templates/common/ canonical copy otherwise.
resolve_payload() {
  local dir="$1" name="$2" resolved=""
  [ -f "${MEASURE_ROOT}/templates/${dir}/${name}" ] && resolved="${MEASURE_ROOT}/templates/${dir}/${name}"
  [ -n "${resolved}" ] || [ ! -f "${MEASURE_ROOT}/templates/common/${name}" ] || resolved="${MEASURE_ROOT}/templates/common/${name}"
  if [ -z "${resolved}" ]; then
    echo "${dir}: ${name} is inlined by main.tf and exists in neither the twin nor templates/common/" >&2
    return 1
  fi
  printf '%s\n' "${resolved}"
}

# The terraform keys one exec'd body interpolates, and the payload file each of them
# stages, as `key<TAB>name`, in the order main.tf writes them.
#
# The block is located by the attribute line the agent execs, the same two attributes
# scripts/lib/startup_size.awk reads, with the body's own name as the render target.
# Every exec'd body needs this, not just the startup script: the guard weighs each body
# against one bound, so a bound proved only against startup.sh.tftpl proves nothing
# about a coder_script body that grew past it.
#
# A name the block reads through ${path.module} is staged by that key, and a
# `key = local.NAME` entry is followed to the one file that local's own assignment
# renders, which is how the rendered VS Code settings join the total. The attribute line
# itself is skipped: `startup_script` and `script` name the argument the agent execs,
# they are not keys the template interpolates, and body_sources bills the render target
# beside them rather than counting it as a reference.
body_payload_keys() {
  local dir="$1" body="$2"
  local main="${MEASURE_ROOT}/templates/${dir}/main.tf"
  local block line key local_name name

  [ -f "${main}" ] || {
    echo "templates/${dir}/main.tf is gone" >&2
    return 1
  }
  block="$(sed -n "/^  \(startup_script\|script\) = templatefile(\"[^\"]*\/${body}\", {/,/^  })$/p" "${main}")"
  [ -n "${block}" ] || {
    echo "no startup_script/script = templatefile(...) block rendering ${body}" >&2
    echo "found in templates/${dir}/main.tf" >&2
    return 1
  }

  printf '%s\n' "${block}" | tail -n +2 | while IFS= read -r line; do
    key="$(printf '%s\n' "${line}" | sed -n 's/^[[:space:]]*\([A-Za-z_][A-Za-z0-9_]*\)[[:space:]]*=.*/\1/p')"
    [ -n "${key}" ] || continue
    local_name="$(printf '%s\n' "${line}" | sed -n 's/^[^=]*=[[:space:]]*local\.\([A-Za-z0-9_]*\).*/\1/p')"
    if [ -n "${local_name}" ]; then
      name="$(grep -oE "${local_name} = (template|)file\(\"\\\$\{path\.module\}/[A-Za-z0-9._-]+\"" "${main}" |
        grep -oE 'path\.module\}/[A-Za-z0-9._-]+' | sed -e 's|path\.module}/||' -e 's|"||' | head -1)"
    else
      name="$(printf '%s\n' "${line}" | grep -oE 'path\.module\}/[A-Za-z0-9._-]+' |
        sed -e 's|path\.module}/||' | head -1)"
    fi
    [ -n "${name}" ] || continue
    printf '%s\t%s\n' "${key}" "${name}"
  done
}

# How many times one key is interpolated in the .tftpl the body renders from. An
# occurrence counts only when no other `$` precedes it: `$${key}` is shell text the
# template renders literally, so those bytes are part of the argument rather than a
# reference to the payload, and they bill nothing.
ref_count() {
  local dir="$1" body="$2" key="$3"
  local tmpl all esc
  tmpl="$(resolve_payload "${dir}" "${body}")" || return 1
  all="$(grep -oF -- "\${${key}}" "${tmpl}" | wc -l)"
  esc="$(grep -oF -- "\$\${${key}}" "${tmpl}" | wc -l)"
  printf '%s\n' "$((all - esc))"
}

# The line numbers those references sit on, comma separated: a payload carried twice has
# to be named by where, or the failure leaves an author to hunt for the second copy.
ref_lines() {
  local dir="$1" body="$2" key="$3"
  local tmpl ln text all esc out=""
  tmpl="$(resolve_payload "${dir}" "${body}")" || return 1
  while read -r ln; do
    text="$(sed -n "${ln}p" "${tmpl}")"
    all="$(printf '%s\n' "${text}" | grep -oF -- "\${${key}}" | wc -l)"
    esc="$(printf '%s\n' "${text}" | grep -oF -- "\$\${${key}}" | wc -l)"
    [ $((all - esc)) -gt 0 ] || continue
    out="${out:+${out},}${ln}"
  done < <(grep -nF -- "\${${key}}" "${tmpl}" | cut -d: -f1)
  printf '%s\n' "${out}"
}

# One `<payload><TAB><key><TAB><occurrences><TAB><line numbers>` row per payload the body
# interpolates. Zero occurrences bills nothing: a key main.tf stages that the template
# never asks for is not in the argument.
body_ref_rows() {
  local dir="$1" body="$2"
  local keys key name n lines
  keys="$(body_payload_keys "${dir}" "${body}")" || return 1
  while IFS=$'\t' read -r key name; do
    [ -n "${key}" ] && [ -n "${name}" ] || continue
    n="$(ref_count "${dir}" "${body}" "${key}")" || return 1
    [ "${n}" -gt 0 ] || continue
    lines="$(ref_lines "${dir}" "${body}" "${key}")" || return 1
    printf '%s\t%s\t%s\t%s\n' "${name}" "${key}" "${n}" "${lines}"
  done <<<"${keys}"
}

# The payload files main.tf hands to bash for one exec'd body, one path per line and one
# line per BILLING: a payload the body interpolates twice travels twice in the argument,
# so it is listed twice, and a payload the body never asks for is not listed at all.
body_sources() {
  local dir="$1" body="${2:-startup.sh.tftpl}"
  local rows name n i
  # The render target is billed once and is never counted as a reference: the .tftpl's
  # own bytes are the argument whatever it interpolates.
  resolve_payload "${dir}" "${body}" || return 1
  rows="$(body_ref_rows "${dir}" "${body}")" || return 1
  while IFS=$'\t' read -r name _ n _; do
    [ -n "${name}" ] || continue
    i=0
    while [ "${i}" -lt "${n}" ]; do
      resolve_payload "${dir}" "${name}" || return 1
      i=$((i + 1))
    done
  done <<<"${rows}"
}

# Every body the agent execs for one twin, one name per line, derived by this suite
# from the two attributes main.tf writes them on. scripts/lib/startup_size.awk
# discovers the same set its own way, and the bracketing test below is where the two
# derivations are held against each other.
exec_bodies() {
  local dir="$1"
  local main="${MEASURE_ROOT}/templates/${dir}/main.tf"
  grep -oE '^  (startup_script|script) = templatefile\("[^"]*"' "${main}" |
    sed -e 's|.*/||' -e 's|"||' | sort -u
}

# Total bytes main.tf would hand to bash for one exec'd body of one twin, with the
# per-file table on stdout so a failure explains itself instead of just going red.
composed_bytes() {
  local dir="$1" body="${2:-startup.sh.tftpl}" total=0 f
  while read -r f; do
    [ -n "${f}" ] || continue
    local size
    size="$(wc -c < "${f}")"
    printf '  %7d %s\n' "${size}" "${f#"${MEASURE_ROOT}/"}"
    total=$((total + size))
  done < <(body_sources "${dir}" "${body}")
  printf '  %7d TOTAL %s\n' "${total}" "${body}"
  printf '%s\n' "${total}" > "${BATS_TEST_TMPDIR}/total-${dir}-${body}"
}

@test "startup budget: the ceiling is the kernel's own single-argument limit" {
  # Measure, do not recall: a no-op of exactly BOUND bytes has to exec, and one byte
  # over the documented ceiling must not. If this test goes red the platform moved, and
  # every number in this file needs re-measuring rather than re-guessing.
  local pad
  pad="$(head -c "${BOUND}" /dev/zero | tr '\0' 'a')"
  run bash -c ": '${pad}'"
  [ "${status}" -eq 0 ] || {
    echo "a ${BOUND}-byte script no longer execs: $(printf '%s\n' "${output}" | head -1)" >&2
    return 1
  }

  pad="$(head -c "$((ARG_LIMIT + 1))" /dev/zero | tr '\0' 'a')"
  run bash -c ": '${pad}'"
  [ "${status}" -ne 0 ] || {
    echo "an argument of $((ARG_LIMIT + 1)) bytes execed; the ceiling is not ${ARG_LIMIT}" >&2
    return 1
  }
  [[ "${output}" == *"Argument list too long"* ]]
}

@test "startup budget: the workspace twin fits in one execve argument" {
  composed_bytes workspace
  local total
  total="$(cat "${BATS_TEST_TMPDIR}/total-workspace-startup.sh.tftpl")"
  [ -n "${total}" ] || return 1
  if [ "${total}" -gt "${BOUND}" ]; then
    echo "templates/workspace startup_script composes to ${total} bytes; the budget is ${BOUND}" >&2
    echo "the agent execs it as one argument and bash dies with E2BIG past ${ARG_LIMIT};" >&2
    echo "move rationale comments out of startup.sh.tftpl into docs/coder-templates.md," >&2
    echo "or move a payload out of the argument entirely (see docs/coder-templates.md)." >&2
    return 1
  fi
  [ "${total}" -lt "${ARG_LIMIT}" ]
}

@test "startup budget: the devcontainer twin fits in one execve argument" {
  composed_bytes devcontainer
  local total
  total="$(cat "${BATS_TEST_TMPDIR}/total-devcontainer-startup.sh.tftpl")"
  [ -n "${total}" ] || return 1
  if [ "${total}" -gt "${BOUND}" ]; then
    echo "templates/devcontainer startup_script composes to ${total} bytes; the budget is ${BOUND}" >&2
    echo "the agent execs it as one argument and bash dies with E2BIG past ${ARG_LIMIT};" >&2
    echo "move rationale comments out of startup.sh.tftpl into docs/coder-templates.md," >&2
    echo "or move a payload out of the argument entirely (see docs/coder-templates.md)." >&2
    return 1
  fi
  [ "${total}" -lt "${ARG_LIMIT}" ]
}

@test "startup budget: no exec'd body inlines one payload twice" {
  # A body that interpolates one payload twice carries those bytes twice in the same
  # argument, and the two size tests above only catch it when the duplicate happens to
  # be large enough to cross the bound. That is not hypothetical: both twins referenced
  # vscode_settings twice, so the workspace argument measured 133825 bytes, 2753 past the
  # 131072-byte wall, while this suite's own table - which collected the payload names
  # through `sort -u` - billed that file once and reported 126725 against a 126976
  # budget. Green suite, dead workspace: the agent logged `fork/exec /bin/bash: argument
  # list too long` and the lifecycle went to start_error. So the references are counted
  # here rather than the names - every exec'd body of every twin, no payload interpolated
  # more than once, and the failure names the body, the key, the payload and the lines
  # the copies are read from.
  local dir body rows dupes name n rname rkey rcount rlines p
  for dir in workspace devcontainer; do
    while read -r body; do
      [ -n "${body}" ] || continue
      rows="$(body_ref_rows "${dir}" "${body}")" || return 1
      dupes=""
      # Counted per payload, and in occurrences rather than in rows: two keys staging the
      # same file break the argument exactly the way one key read twice does, and a row
      # carries the count of its own key rather than one row per copy of it.
      while read -r name; do
        n=0
        while IFS=$'\t' read -r rname rkey rcount rlines; do
          [ "${rname}" = "${name}" ] || continue
          n=$((n + rcount))
        done <<<"${rows}"
        [ "${n}" -gt 1 ] || continue
        while IFS=$'\t' read -r rname rkey rcount rlines; do
          [ "${rname}" = "${name}" ] || continue
          p="$(resolve_payload "${dir}" "${rname}")" || return 1
          dupes="${dupes}  ${body} inlines ${p#"${MEASURE_ROOT}/"} ${n} times, ${rkey} at lines ${rlines}"$'\n'
        done <<<"${rows}"
      done < <(printf '%s\n' "${rows}" | cut -f1 | sort -u)
      [ -z "${dupes}" ] || {
        echo "${dir}: one exec'd body interpolates a payload more than once, so its bytes" >&2
        echo "travel twice in the single argument the agent execs:" >&2
        printf '%s' "${dupes}" >&2
        echo "bash dies with E2BIG past ${ARG_LIMIT} the moment the duplicate is large enough;" >&2
        echo "give the second copy a coder_script body of its own (docs/coder-templates.md)." >&2
        return 1
      }
    done < <(exec_bodies "${dir}")
  done
}

@test "startup budget: the fleet probe rides the startup body it was measured in" {
  # The drift probe is advisory and fail-open, but its bytes ride the startup body
  # the agent execs, so the gate that weighs that body has to see the call it is
  # protecting: a twin that lost the guarded call lost the probe, and the probe's
  # own growth has to stay inside the bound the size tests above hold.
  local dir sf n_calls n_write n_probe total
  for dir in workspace devcontainer; do
    sf="${MEASURE_ROOT}/templates/${dir}/startup.sh.tftpl"
    [ -f "${sf}" ] || {
      echo "${sf} is gone" >&2
      return 1
    }
    # The single guarded call: the probe never fails a boot, so the call has to be
    # the `|| true` form, and exactly one of them.
    n_calls="$(grep -cxF 'fleet_probe || true' "${sf}")"
    [ "${n_calls}" -eq 1 ] || {
      echo "${sf} carries ${n_calls} guarded fleet_probe calls, expected 1" >&2
      return 1
    }
    # After the config write: the probe reads the config.toml this boot
    # re-materialized, so a call above the write would probe the previous boot's
    # file.
    n_write="$(grep -nF 'boot_ok "config.toml re-materialized with the stack markers"' "${sf}" | cut -d: -f1)"
    n_probe="$(grep -nxF 'fleet_probe || true' "${sf}" | cut -d: -f1)"
    [ -n "${n_write}" ] && [ -n "${n_probe}" ] || {
      echo "${sf} has no config-write marker or no fleet_probe call to place it after" >&2
      return 1
    }
    [ "${n_probe}" -gt "${n_write}" ] || {
      echo "${sf} calls fleet_probe at line ${n_probe}, above the config write at ${n_write}" >&2
      return 1
    }
    # And the body that carries it still composes under the bound.
    composed_bytes "${dir}" >/dev/null
    total="$(cat "${BATS_TEST_TMPDIR}/total-${dir}-startup.sh.tftpl")"
    [ -n "${total}" ] || return 1
    [ "${total}" -le "${BOUND}" ] || {
      echo "templates/${dir} startup_script composes to ${total} bytes with the fleet probe; the budget is ${BOUND}" >&2
      return 1
    }
  done
}

@test "startup budget: both twins say the limit out loud where the script is composed" {
  local dir
  for dir in workspace devcontainer; do
    grep -qiE 'argument list too long|MAX_ARG_STRLEN|131072' \
      "${MEASURE_ROOT}/templates/${dir}/main.tf" || {
      echo "templates/${dir}/main.tf never names the exec limit, so the next author" >&2
      echo "grows startup.sh.tftpl blind and finds the ceiling on a live workspace" >&2
      return 1
    }
  done
}

@test "startup budget: the budget is not just below the wall, it has slack" {
  # A bound that sits one byte under the ceiling passes right up to the moment it stops
  # protecting anyone, so assert the margin exists rather than trusting the constant.
  [ $((ARG_LIMIT - BOUND)) -ge 4096 ] || {
    echo "the budget leaves only $((ARG_LIMIT - BOUND)) bytes of slack" >&2
    return 1
  }
}

# --- the push-time guard, checked against the parser above ----------------------
#
# scripts/push-template.sh refuses a template whose exec'd bodies compose past the
# budget, before it ever talks to Coder. That guard parses main.tf a second time, in
# scripts/lib/startup_size.awk, so the two parsers have to be held together or one of
# them rots quietly: the suite would stay green while the gate that protects an operator
# measures something else entirely.

load_production_guard() {
  load_shell_function "${REPO_ROOT}/scripts/lib/common.sh" log
  load_shell_function "${REPO_ROOT}/scripts/lib/common.sh" err
  load_shell_function "${REPO_ROOT}/scripts/lib/common.sh" warn
  load_shell_function "${REPO_ROOT}/scripts/lib/common.sh" die
  # The guard reads its awk parser from SELF_DIR and the canonical seed tree from the
  # root the script resolved, because that is all the production script has: nothing in
  # scripts/ sets REPO_ROOT. Hand it both explicitly so this suite measures the same
  # checkout it points `dir` at, and never a cwd it happens to be sitting in. `root`
  # picks which copy of a templates/common/ payload the guard weighs, so it carries the
  # shipping tree: under the mirror the instrumented copies would price the harness.
  # The function itself still loads from REPO_ROOT, which is where its ledger mark lands.
  SELF_DIR="${REPO_ROOT}/scripts"
  root="${MEASURE_ROOT}"
  load_shell_function "${REPO_ROOT}/scripts/push-template.sh" startup_size_guard
}

@test "startup budget: the push guard counts the bytes this suite counts" {
  load_production_guard
  local dir body n biggest suite_bodies guard_bodies
  for dir in workspace devcontainer; do
    # Both parsers have to agree on WHICH bodies exist before their byte counts mean
    # anything: a guard that quietly stopped reading one resource would still pass a
    # bracket placed on the bodies it happens to look at.
    suite_bodies="$(exec_bodies "${dir}" | sort -u)"
    guard_bodies="$(awk -f "${REPO_ROOT}/scripts/lib/startup_size.awk" \
      "${MEASURE_ROOT}/templates/${dir}/main.tf" | cut -f1 | sort -u)"
    [ "${suite_bodies}" = "${guard_bodies}" ] || {
      echo "${dir}: this suite and scripts/lib/startup_size.awk disagree on the exec'd bodies" >&2
      diff <(printf '%s\n' "${suite_bodies}") <(printf '%s\n' "${guard_bodies}") >&2
      return 1
    }

    # The bracket sits on the largest body, which no longer has to be the startup
    # script: every coder_script body is its own execve, one bound is weighed against
    # all of them, and a bound taken from a body that is not the biggest is refused for
    # bytes this suite never measured. Measuring all of them is also what keeps a
    # payload that only one parser can see from hiding in a body nobody bracketed.
    biggest=0
    while read -r body; do
      [ -n "${body}" ] || continue
      composed_bytes "${dir}" "${body}" >/dev/null
      n="$(cat "${BATS_TEST_TMPDIR}/total-${dir}-${body}")"
      [ -n "${n}" ] || return 1
      [ "${n}" -le "${biggest}" ] || biggest="${n}"
    done <<<"${suite_bodies}"

    # Two probes bracket the guard's own number exactly: a budget equal to this suite's
    # largest total has to pass, and one byte lower has to fail. Together they say both
    # parsers counted the same bytes, without the guard needing a mode that prints its
    # total. The upper probe runs at zero distance from the bound, which is also the
    # distance at which the guard warns instead of refusing: warn is loaded above so
    # this exercises that branch with the real helper instead of a missing command.
    export STARTUP_SIZE_BOUND="${biggest}"
    run startup_size_guard "${MEASURE_ROOT}/templates/${dir}"
    [ "${status}" -eq 0 ] || {
      echo "${dir}: the guard refused what this suite measured at ${biggest} bytes" >&2
      printf '%s\n' "${output}" >&2
      return 1
    }
    export STARTUP_SIZE_BOUND=$((biggest - 1))
    run startup_size_guard "${MEASURE_ROOT}/templates/${dir}"
    unset STARTUP_SIZE_BOUND
    [ "${status}" -eq 1 ] || {
      echo "${dir}: the guard accepted ${biggest} bytes under a budget of $((biggest - 1))," >&2
      echo "so its parser counts fewer bytes than this suite's" >&2
      return 1
    }
  done
}

@test "startup budget: every body the agent execs fits, coder_script bodies included" {
  load_production_guard
  local dir bodies
  for dir in workspace devcontainer; do
    # The startup script is not the whole story: each coder_script body is its own
    # execve and gets its own ceiling. At the shipped budget every body has to pass.
    export STARTUP_SIZE_BOUND="${BOUND}"
    run startup_size_guard "${MEASURE_ROOT}/templates/${dir}"
    unset STARTUP_SIZE_BOUND
    [ "${status}" -eq 0 ] || {
      echo "${dir}: a body crossed the ${BOUND}-byte budget" >&2
      printf '%s\n' "${output}" >&2
      return 1
    }
    # And the pass has to mean more than one body, or this test would still pass if the
    # guard had silently stopped looking at anything but the startup script.
    bodies="$(awk -f "${REPO_ROOT}/scripts/lib/startup_size.awk" \
      "${MEASURE_ROOT}/templates/${dir}/main.tf" | cut -f1 | sort -u | grep -cv '^startup\.sh\.tftpl$')"
    [ "${bodies}" -gt 0 ] || {
      echo "${dir}: no coder_script body was measured, so the pass proved nothing" >&2
      return 1
    }
  done
}

@test "startup budget: the rulebook rides its own measured body, not the startup argument" {
  # GROK_BUILD_AGENTS.md is the largest payload the twins inline, and it grows every
  # time a policy is taught to the agent. Riding startup.sh.tftpl it left the
  # devcontainer twin 196 bytes of headroom, so the next instruction could not land;
  # riding coder_script.agents_seed it has a body, and therefore a ceiling, of its
  # own. Both halves are pinned: the reader has to bill the payload to the new body
  # (a body it cannot name is a body nobody sizes), and the startup total has to be
  # free of it, with the room the wall actually leaves - and that room is a reserve,
  # not a payload-sized space, as the gate at the foot of this test now says.
  local twin out tab dir total
  tab="$(printf '\t')"
  for twin in "${MEASURE_ROOT}/templates/workspace" "${MEASURE_ROOT}/templates/devcontainer"; do
    out="$(awk -f "${REPO_ROOT}/scripts/lib/startup_size.awk" "${twin}/main.tf")"
    assert_match "${twin} bills the rulebook to its own body" \
      "^agents-seed\.sh\.tftpl${tab}GROK_BUILD_AGENTS\.md\$" "${out}"
    assert_not_match "${twin} never reports the rulebook body as unmeasurable" \
      "^agents-seed\.sh\.tftpl${tab}(HEREDOC|OTHER|CLASH)\$" "${out}"
  done
  for dir in workspace devcontainer; do
    # The reserve is the margin this file's own budget and scripts/push-template.sh
    # already carry, so one retune cannot leave this gate guarding a number no other
    # gate enforces.
    [ "$((ARG_LIMIT - WALL_RESERVE))" -eq "${BOUND}" ] || {
      echo "WALL_RESERVE no longer equals the ${BOUND}-byte budget above" >&2
      return 1
    }
    composed_bytes "${dir}"
    total="$(cat "${BATS_TEST_TMPDIR}/total-${dir}-startup.sh.tftpl")"
    [ -n "${total}" ] || return 1
    # Measured against the wall test 1 measures rather than against this file's own
    # budget: the kernel refuses a single argument past the 131072 pinned above, and
    # the earlier 16 KiB reserve was a taste number set while the twin was far
    # smaller. What this gate no longer claims is the sentence it used to carry - that
    # a whole documentation-sized payload still fits under the wall. It does not:
    # measured with scripts/lib/startup_size.awk, the two twins sit 10045 and 9162 bytes
    # under that wall, and the 12 KiB this line reserved was already crossed by
    # a 12-line comment added to the grok-config twins. The room for a payload of that
    # size is the agents_seed body pinned above, not this argument, and that escape is
    # what the first half of this test exists to prove. How far either twin sits under
    # that wall is what scripts/push-template.sh warns with, against that twin's own
    # main.tf, so no composed total is copied here - that body still grows.
    if [ "${total}" -gt "$((ARG_LIMIT - WALL_RESERVE))" ]; then
      echo "templates/${dir}: the startup argument still weighs ${total} bytes" >&2
      echo "with only $((ARG_LIMIT - total)) bytes under the ${ARG_LIMIT}-byte wall:" >&2
      echo "no documentation-sized payload fits in that room - move rationale prose" >&2
      echo "to docs/coder-templates.md, or a payload to its own coder_script body" >&2
      return 1
    fi
  done
}

@test "startup budget: the dispatch planner's checker rides its own measured body" {
  # The planner family inlined two payloads into one body, and the checker's bytes alone
  # put that body past BOUND. The fix is the agents_seed escape, not a trim: the checker
  # moved to coder_script.ez_micro_plan_check and so bought its own ceiling. All three
  # halves are pinned here, on both twins - the reader bills the checker to the new body,
  # it still bills the skill to the planner body, and the planner body carries no checker
  # bytes at all. A body the reader cannot bill is a body nobody sizes, so both names
  # have to come back measurable rather than merely present.
  local twin out tab
  tab="$(printf '\t')"
  for twin in "${MEASURE_ROOT}/templates/workspace" "${MEASURE_ROOT}/templates/devcontainer"; do
    out="$(awk -f "${REPO_ROOT}/scripts/lib/startup_size.awk" "${twin}/main.tf")"
    assert_match "${twin} bills the checker to its own body" \
      "^ez-micro-plan-check-seed\.sh\.tftpl${tab}ez-micro-plan\.plan_check\.py\$" "${out}"
    assert_match "${twin} still bills the planner skill to the planner body" \
      "^ez-micro-plan-seed\.sh\.tftpl${tab}ez-micro-plan\.SKILL\.md\$" "${out}"
    assert_not_match "${twin} never carries the checker in the planner body again" \
      "^ez-micro-plan-seed\.sh\.tftpl${tab}ez-micro-plan\.plan_check\.py\$" "${out}"
    assert_not_match "${twin} measures both planner bodies rather than calling one opaque" \
      "^ez-micro-plan(-check)?\.sh\.tftpl${tab}(HEREDOC|OTHER|CLASH)\$" "${out}"
    assert_not_match "${twin} never collides the two planner body names" \
      "^ez-micro-plan(-check)?-seed\.sh\.tftpl${tab}CLASH\$" "${out}"
  done
}

@test "startup budget: the reflection family rides its own measured body" {
  # The authoring body inlined eight payloads, and the reflection family's bytes alone put
  # it past BOUND. The fix is the agents_seed escape, not a trim: the family moved out to
  # coder_script.reflect_and_evolve (the runbook and its working checklist) and to
  # coder_script.reflect_and_evolve_sweeper (the python session sweeper), one payload per
  # body, the way the planner's checker bought its own ceiling. The repo-tier runbook and
  # its checklist stay with the authoring trio, which is main's shape. Every half is pinned
  # here, on both twins - each family payload is billed to the one body that carries it and
  # to no other, each body emits a record of its own so the guard weighs its bytes at all,
  # the trio and the repo-tier pair stay on the authoring body, and no family payload that
  # moved rides it too. A body the reader cannot bill is a body nobody sizes, so both names
  # have to come back measurable rather than merely present.
  local twin out tab payload
  tab="$(printf '\t')"
  for twin in "${MEASURE_ROOT}/templates/workspace" "${MEASURE_ROOT}/templates/devcontainer"; do
    out="$(awk -f "${REPO_ROOT}/scripts/lib/startup_size.awk" "${twin}/main.tf")"
    # The bytes of the body itself travel in the argument beside every payload it inlines,
    # so a split that left one half unrecorded would under-count it and still look billed.
    assert_match "${twin} measures the runbook body's own bytes" \
      "^reflect-seed\.sh\.tftpl${tab}reflect-seed\.sh\.tftpl\$" "${out}"
    assert_match "${twin} measures the sweeper body's own bytes" \
      "^reflect-sweeper-seed\.sh\.tftpl${tab}reflect-sweeper-seed\.sh\.tftpl\$" "${out}"
    for payload in reflect-and-evolve\.SKILL\.md reflect-and-evolve\.checklist\.md; do
      assert_match "${twin} bills ${payload} to the runbook body" \
        "^reflect-seed\.sh\.tftpl${tab}${payload}\$" "${out}"
      assert_not_match "${twin} never carries ${payload} in the sweeper body" \
        "^reflect-sweeper-seed\.sh\.tftpl${tab}${payload}\$" "${out}"
    done
    assert_match "${twin} bills the sweeper to its own body" \
      "^reflect-sweeper-seed\.sh\.tftpl${tab}reflect-and-evolve\.session_signals\.py\$" "${out}"
    assert_not_match "${twin} never carries the sweeper in the runbook body" \
      "^reflect-seed\.sh\.tftpl${tab}reflect-and-evolve\.session_signals\.py\$" "${out}"
    for payload in ez-learn\.SKILL\.md ez-skillify\.SKILL\.md ez-create-skill\.SKILL\.md \
      reflect-and-evolve-repo\.SKILL\.md reflect-and-evolve-repo\.checklist\.md; do
      assert_match "${twin} still bills ${payload} to the authoring body" \
        "^stack-skills\.sh\.tftpl${tab}${payload}\$" "${out}"
      assert_not_match "${twin} never carries ${payload} in either reflection body" \
        "^reflect(-sweeper)?-seed\.sh\.tftpl${tab}${payload}\$" "${out}"
    done
    # Narrowed to what moved out: reflect-and-evolve-repo.* belongs to the authoring body,
    # so the refusal names the runbook, its checklist and the sweeper by their own names.
    assert_not_match "${twin} never carries a reflection payload in the authoring body" \
      "^stack-skills\.sh\.tftpl${tab}reflect-and-evolve\.(SKILL\.md|checklist\.md|session_signals\.py)\$" "${out}"
    assert_not_match "${twin} measures every family body rather than calling one opaque" \
      "^(stack-skills|reflect-seed|reflect-sweeper-seed)\.sh\.tftpl${tab}(HEREDOC|OTHER|CLASH)\$" "${out}"
    assert_not_match "${twin} never collides the family body names" \
      "^(stack-skills|reflect-seed|reflect-sweeper-seed)\.sh\.tftpl${tab}CLASH\$" "${out}"
  done
}

@test "startup budget: a body planted over the bound in a scratch twin is convicted" {
  # Every shipped body sitting under BOUND proves the gate only if the same guard refuses
  # a body that is not. A body of the shipped set can be missed by both parsers and still
  # read green, so the proof is a planted crossing, and the planting has to be readable:
  # the guard stops at its first refusal, so the scratch twin carries the two planner
  # bodies, the authoring body, and both halves of the split-off reflection family - plus
  # nothing but the oversized plant. All six then have to be in the set the reader measures,
  # and the one name in the refusal has to be the plant - which says at once that every real
  # body ahead of it was weighed and came in under the bound.
  local base planted out body
  base="$(make_scratch)"
  mkdir -p "${base}/templates/workspace"
  planted="${base}/templates/workspace/planted.sh.tftpl"
  # The plant interpolates the payload it stages: a body is billed one copy of each
  # payload per occurrence of its key in this file, so a plant that named no key would
  # bill only its own bytes and sit under the bound it is here to cross.
  {
    printf '${boot_log_lib}'
    head -c 123000 /dev/zero | tr '\0' 'x'
  } >"${planted}"
  # The shipped bodies as the twins compose them, plant excepted; their payloads resolve
  # through the shipping tree the guard is pointed at, so only the plant differs.
  cat >"${base}/templates/workspace/main.tf" <<'TF'
resource "coder_script" "ez_micro_plan_command" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Seed the dispatch planner"
  icon         = "/icon/code.svg"
  run_on_start = true

  script = templatefile("${path.module}/ez-micro-plan-seed.sh.tftpl", {
    boot_log_lib        = chomp(file("${path.module}/boot-log.lib.sh"))
    ez_micro_plan_skill = chomp(file("${path.module}/ez-micro-plan.SKILL.md"))
  })
}

resource "coder_script" "ez_micro_plan_check" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Seed the dispatch readiness checker"
  icon         = "/icon/code.svg"
  run_on_start = true

  script = templatefile("${path.module}/ez-micro-plan-check-seed.sh.tftpl", {
    boot_log_lib             = chomp(file("${path.module}/boot-log.lib.sh"))
    ez_micro_plan_plan_check = chomp(file("${path.module}/ez-micro-plan.plan_check.py"))
  })
}

resource "coder_script" "stack_skills" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Seed the stack skill commands"
  icon         = "/icon/code.svg"
  run_on_start = true

  script = templatefile("${path.module}/stack-skills.sh.tftpl", {
    boot_log_lib                      = chomp(file("${path.module}/boot-log.lib.sh"))
    ez_learn_skill                    = chomp(file("${path.module}/ez-learn.SKILL.md"))
    ez_skillify_skill                 = chomp(file("${path.module}/ez-skillify.SKILL.md"))
    ez_create_skill_skill             = chomp(file("${path.module}/ez-create-skill.SKILL.md"))
    reflect_and_evolve_repo_skill     = chomp(file("${path.module}/reflect-and-evolve-repo.SKILL.md"))
    reflect_and_evolve_repo_checklist = chomp(file("${path.module}/reflect-and-evolve-repo.checklist.md"))
  })
}

resource "coder_script" "reflect_and_evolve" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Seed the reflection runbook"
  icon         = "/icon/code.svg"
  run_on_start = true

  script = templatefile("${path.module}/reflect-seed.sh.tftpl", {
    boot_log_lib                 = chomp(file("${path.module}/boot-log.lib.sh"))
    reflect_and_evolve_skill     = chomp(file("${path.module}/reflect-and-evolve.SKILL.md"))
    reflect_and_evolve_checklist = chomp(file("${path.module}/reflect-and-evolve.checklist.md"))
  })
}

resource "coder_script" "reflect_and_evolve_sweeper" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Seed the reflection session sweeper"
  icon         = "/icon/code.svg"
  run_on_start = true

  script = templatefile("${path.module}/reflect-sweeper-seed.sh.tftpl", {
    boot_log_lib                       = chomp(file("${path.module}/boot-log.lib.sh"))
    reflect_and_evolve_session_signals = chomp(file("${path.module}/reflect-and-evolve.session_signals.py"))
  })
}

resource "coder_script" "planted" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Planted oversized body"
  icon         = "/icon/code.svg"
  run_on_start = true

  script = templatefile("${path.module}/planted.sh.tftpl", {
    boot_log_lib = chomp(file("${path.module}/boot-log.lib.sh"))
  })
}
TF
  out="$(awk -f "${REPO_ROOT}/scripts/lib/startup_size.awk" \
    "${base}/templates/workspace/main.tf" | cut -f1 | sort -u)"
  for body in ez-micro-plan-seed.sh.tftpl ez-micro-plan-check-seed.sh.tftpl \
    stack-skills.sh.tftpl reflect-seed.sh.tftpl reflect-sweeper-seed.sh.tftpl \
    planted.sh.tftpl; do
    printf '%s\n' "${out}" | grep -qx "${body}" || {
      echo "the reader does not measure ${body}, so the bound never weighs it" >&2
      printf '%s\n' "${out}" >&2
      return 1
    }
  done

  load_production_guard
  export STARTUP_SIZE_BOUND="${BOUND}"
  run startup_size_guard "${base}/templates/workspace"
  unset STARTUP_SIZE_BOUND
  [ "${status}" -ne 0 ] || {
    echo "the guard accepted a scratch twin whose planted body composes past ${BOUND}" >&2
    printf '%s\n' "${output}" >&2
    return 1
  }
  [[ "${output}" == *"planted.sh.tftpl"* ]] || {
    echo "the guard refused, but not for the planted body, so it convicted something else" >&2
    printf '%s\n' "${output}" >&2
    return 1
  }
  # The refusal stopped at the plant, so the bodies ahead of it were weighed and passed.
  # Say it in the failure text rather than assuming it.
  if printf '%s\n' "${output}" | grep -q 'error:.*\(ez-micro-plan\|stack-skills\|reflect-seed\|reflect-sweeper-seed\)'; then
    echo "the guard refused a shipped body, so a split did not clear the bound:" >&2
    printf '%s\n' "${output}" >&2
    return 1
  fi
}

@test "startup budget: a body whose templatefile call closes on one line bills only itself" {
  # The reader ends a body's block at the line that is exactly `  })`. A call written
  # as `script = templatefile("...", {})` has no such line, and scanning past it read
  # the *next* resource's inlined payloads as this body's - the size guard then charged
  # one argument for bytes it never carried and left the following body unmeasured,
  # which is the failure that ships a workspace that dies with E2BIG at boot. Driven on
  # a fixture rather than the twins, so the contract is on the record even while the
  # real main.tf happens to hold no call of this shape.
  # Both templates are planted beside the main.tf, because the reader counts a payload's
  # occurrences in the .tftpl the body renders from and a body whose template it cannot
  # find has nothing to count against: without these two files the follower's payload
  # would bill nothing and this fixture would prove the reader bills nothing at all.
  printf 'echo one-line\n' >"${BATS_TEST_TMPDIR}/one-liner.sh.tftpl"
  printf 'book="${book}"\n' >"${BATS_TEST_TMPDIR}/follower.sh.tftpl"
  local fixture out tab
  tab="$(printf '\t')"
  fixture="${BATS_TEST_TMPDIR}/main.tf"
  cat >"${fixture}" <<'EOF'
resource "coder_script" "one_liner" {
  agent_id     = coder_agent.main.id
  display_name = "One-liner"
  script = templatefile("${path.module}/one-liner.sh.tftpl", {})
}

resource "coder_script" "follower" {
  agent_id     = coder_agent.main.id
  display_name = "Follower"
  script = templatefile("${path.module}/follower.sh.tftpl", {
    book = chomp(file("${path.module}/FOLLOWER_BOOK.md"))
  })
}
EOF
  out="$(awk -f "${REPO_ROOT}/scripts/lib/startup_size.awk" "${fixture}")"
  assert_match "the one-line body is measured, and against its own template only" \
    "^one-liner\.sh\.tftpl${tab}one-liner\.sh\.tftpl\$" "${out}"
  assert_not_match "the one-line body never carries the follower's payload" \
    "^one-liner\.sh\.tftpl${tab}FOLLOWER_BOOK\.md\$" "${out}"
  assert_not_match "the one-line body is never called unmeasurable" \
    "^one-liner\.sh\.tftpl${tab}(HEREDOC|OTHER|CLASH)\$" "${out}"
  # The follower keeps what is actually its own, which is the half that proves the scan
  # stopped rather than the half that proves it started.
  assert_match "the following body still bills the payload it inlines" \
    "^follower\.sh\.tftpl${tab}FOLLOWER_BOOK\.md\$" "${out}"
}

@test "startup budget: the guard carries this suite's numbers and runs on every push" {
  local src="${REPO_ROOT}/scripts/push-template.sh"
  # The two constants live in the guard and in this file. Pinned by text so drift is a
  # red test here rather than a gate that quietly stops matching the kernel.
  grep -Fq "STARTUP_SIZE_BOUND:-${BOUND}}" "${src}" || {
    echo "the push guard's budget is no longer ${BOUND}" >&2
    return 1
  }
  grep -Fq "STARTUP_ARG_LIMIT:-${ARG_LIMIT}}" "${src}" || {
    echo "the push guard no longer names the ${ARG_LIMIT}-byte ceiling" >&2
    return 1
  }
  # A guard nobody calls protects nothing, and the per-template loop is the only caller.
  grep -Fq 'startup_size_guard "${dir}"' "${src}" || {
    echo "startup_size_guard is defined but never called from the push loop" >&2
    return 1
  }
}

# --- the shipping tree, which is the only tree a byte budget means --------------
#
# //tests:shell_coverage points REPO_ROOT at tests/coverage/instrument.py's mirror so
# the functions this suite loads record a ledger mark. Every .sh in that mirror carries
# a statement no shipped file has, so a budget read from the mirror prices the harness.
# The suite has to take its bytes from the checkout the mirror was built from.

@test "startup budget: the harness hands the byte gate a shipping tree" {
  # Two legs hold this up: bats_runner.sh moves REPO_ROOT to the mirror, and
  # shell_cov.sh names the checkout beside it for this suite to read. The helper that
  # offers it is the one setup() already calls, so a missing one fails every test here
  # on its own. Drop a leg and the budget silently starts counting instrumented bytes.
  grep -Fq 'REPO_ROOT="${EVO_COV_MIRROR}"' "${REPO_ROOT}/tests/bats_runner.sh" || {
    echo "bats_runner.sh no longer redirects REPO_ROOT to the mirror, so the byte" >&2
    echo "gate needs no shipping tree and EVO_COV_SOURCE_ROOT should go with it" >&2
    return 1
  }
  grep -Fq 'export EVO_COV_SOURCE_ROOT=' "${REPO_ROOT}/tests/coverage/shell_cov.sh" || {
    echo "shell_cov.sh exports the mirror but stopped naming the checkout it came from," >&2
    echo "so the byte gate would measure instrumented copies" >&2
    return 1
  }
}

@test "startup budget: the gate refuses a source root that is no checkout" {
  # Falling back to bats_canonical_repo_root here would hand the suite the mirror and
  # a green run over the wrong bytes, so a broken handoff has to be loud.
  local saved="${EVO_COV_SOURCE_ROOT:-}"
  EVO_COV_SOURCE_ROOT="$(make_scratch)"
  run bats_source_repo_root
  local rc="${status}"
  if [ -n "${saved}" ]; then
    EVO_COV_SOURCE_ROOT="${saved}"
  else
    unset EVO_COV_SOURCE_ROOT
  fi
  [ "${rc}" -ne 0 ] || {
    echo "bats_source_repo_root accepted a directory that is no checkout" >&2
    return 1
  }
  [[ "${output}" == *"holds no docker-compose.yml"* ]]
}

@test "startup budget: under the mirror the budget counts shipping bytes" {
  local base repo mirror total mirror_total want
  base="$(make_scratch)"
  repo="${base}/repo"
  mirror="${base}/mirror"
  mkdir -p "${repo}/templates/workspace" "${repo}/templates/common" "${repo}/tests/bats"
  : >"${repo}/docker-compose.yml"
  # A payload with two function bodies and enough bulk that the harness's statement is
  # a measurable share of it rather than a rounding error.
  {
    printf 'note() {\n'
    head -c 4096 /dev/zero | tr '\0' 'x'
    printf '\n}\nseed() {\n  : done\n}\n'
  } >"${repo}/templates/common/notes.sh"
  # The body interpolates the payload it stages, so the comparison below is between the
  # two copies of an argument that really carries notes.sh rather than of one that does
  # not: a key the template never names bills nothing.
  printf 'notes="${notes_setup}"\n' >"${repo}/templates/workspace/startup.sh.tftpl"
  cat >"${repo}/templates/workspace/main.tf" <<'TF'
resource "coder_agent" "main" {
  startup_script = templatefile("${path.module}/startup.sh.tftpl", {
    notes_setup = file("${path.module}/notes.sh")
  })
}
TF
  mkdir -p "${mirror}"
  run python3 "${REPO_ROOT}/tests/coverage/instrument.py" --root "${repo}" --out "${mirror}"
  [ "${status}" -eq 0 ] || {
    echo "instrument.py could not build the fixture mirror" >&2
    printf '%s\n' "${output}" >&2
    return 1
  }
  [ -f "${mirror}/templates/common/notes.sh" ] || {
    echo "the fixture mirror left templates/common/notes.sh alone, so it proves nothing" >&2
    return 1
  }
  [ "$(wc -c <"${mirror}/templates/common/notes.sh")" -gt \
    "$(wc -c <"${repo}/templates/common/notes.sh")" ] || {
    echo "instrumenting the fixture did not grow notes.sh; the comparison below is vacuous" >&2
    return 1
  }

  EVO_COV_SOURCE_ROOT="${repo}"
  MEASURE_ROOT="$(bats_source_repo_root)" || {
    echo "bats_source_repo_root refused the checkout the mirror came from" >&2
    return 1
  }
  [ "${MEASURE_ROOT}" = "${repo}" ] || {
    echo "bats_source_repo_root answered ${MEASURE_ROOT} with the handoff set" >&2
    return 1
  }
  composed_bytes workspace
  total="$(cat "${BATS_TEST_TMPDIR}/total-workspace-startup.sh.tftpl")"
  want=$(( $(wc -c <"${repo}/templates/workspace/startup.sh.tftpl") +
    $(wc -c <"${repo}/templates/common/notes.sh") ))
  [ "${total}" -eq "${want}" ] || {
    echo "with the handoff set the gate counted ${total} bytes, expected the shipping ${want}" >&2
    return 1
  }

  # The same call against the mirror has to read larger, which is the whole reason the
  # handoff exists.
  MEASURE_ROOT="${mirror}"
  composed_bytes workspace
  mirror_total="$(cat "${BATS_TEST_TMPDIR}/total-workspace-startup.sh.tftpl")"
  [ "${mirror_total}" -gt "${total}" ] || {
    echo "the mirror measured ${mirror_total} against the shipping ${total};" >&2
    echo "the gate would have budgeted instrumented bytes" >&2
    return 1
  }
}

