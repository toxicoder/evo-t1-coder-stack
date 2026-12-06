#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## boot-log.bats -- hermetic coverage for templates/common/boot-log.lib.sh
#
# The library is the vocabulary every workspace boot body narrates with, and a Coder
# start log is the only thing it produces: nothing parses a boot log for correctness,
# so an operator's eye is the consumer and this suite is the only machine that checks
# the words. Every test drives the shipped file through a real shell and compares
# bytes -- the seven shapes, the three counters, the (+Ns) stamp. Nothing sleeps: the
# clock is a stubbed date(1) and the start of the run is BOOT_T0, so an elapsed second
# is arithmetic the test picked rather than one the calendar happened to hand over.
#
# Two behaviours are pinned because a body leans on them and neither is loud when it
# breaks: the library must never exit the caller (a body owns its own failure policy,
# and bodies run under set -eu), and a clock it cannot read must degrade to 0 instead
# of aborting a boot that was otherwise going fine.
#
# The seam with tests/bats/test_helper.bash is pinned too: bats_strip_boot_lines has
# to recognise exactly what the verbs print, or every other suite's "this body printed
# nothing" claim quietly starts comparing narration instead.
#
# No daemon, no network, no terraform. Every fixture is under BATS_TEST_TMPDIR.
# Usage: bazelisk test //tests:bats_boot_log_test   (from any cwd)

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

# Keep an inherited REPO_ROOT: tests/bats_runner.sh exports it, and under
# //tests:shell_coverage it names the instrumented mirror. Blanking it here would
# erase it before setup() ever reads it.
REPO_ROOT="${REPO_ROOT:-}"
BOOT_LIB=""
STUB_BIN=""

setup() {
  # Resolve the library the way every other suite does: through REPO_ROOT, which
  # tests/bats_runner.sh exports and tests/coverage/shell_cov.sh re-points at the
  # instrumented mirror. Deriving the root from this file's own location instead reads
  # the uninstrumented copy, and //tests:shell_coverage then reports all ten verbs as
  # never having run. The remaining candidates are for a bare
  # `bats tests/bats/boot-log.bats` with no runner in front of it.
  local candidate incoming="${REPO_ROOT:-}"
  REPO_ROOT=""
  for candidate in "${incoming}" "${TEST_SRCDIR:-}/_main" "$(bats_canonical_repo_root || true)"; do
    # The check is the library itself, not a repo marker: the mirror carries both, and a
    # candidate that cannot name the file is not the root this suite wants.
    if [[ -f ${candidate}/templates/common/boot-log.lib.sh ]]; then
      REPO_ROOT="${candidate}"
      break
    fi
  done
  [[ -n ${REPO_ROOT} ]] ||
    skip "cannot locate the checkout: REPO_ROOT is unset and no boot-log.lib.sh above the cwd"
  BOOT_LIB="${REPO_ROOT}/templates/common/boot-log.lib.sh"
  [ -f "${BOOT_LIB}" ] || skip "templates/common/boot-log.lib.sh is not in the tree"
  STUB_BIN="${BATS_TEST_TMPDIR}/bin"
  mkdir -p "${STUB_BIN}"
  # The driver inherits this shell's environment and the library reads BOOT_* straight
  # out of it, so one counter or BOOT_T0 left over from a neighbouring test would move
  # the exact numbers this suite compares.
  unset BOOT_NAME BOOT_STAGES BOOT_T0 BOOT_OK BOOT_WARN BOOT_FAIL BOOT_STUB_NOW
  unset EVO_CHOWN_LEDGER
  cd "${BATS_TEST_TMPDIR}" || return 1
}

# ------------------------------------------------------------------- the drivers

# stub_date <epoch|fail> -- put a date(1) in this test's bin/ that answers <epoch> on
# every call, or exits non-zero when <epoch> is `fail`. The drivers put that bin/ first
# on PATH, so an elapsed term is a number the test chose.
stub_date() {
  local epoch="${1:-}"
  [ -n "${epoch}" ] || { printf 'stub_date: <epoch|fail>\n' >&2; return 2; }
  if [ "${epoch}" = "fail" ]; then
    printf '%s\n' '#!/bin/sh' 'exit 1' >"${STUB_BIN}/date"
  else
    printf '%s\n' '#!/bin/sh' "printf '%s\\n' '${epoch}'" >"${STUB_BIN}/date"
  fi
  chmod 755 "${STUB_BIN}/date"
}

# stub_chown <ok|fail> -- put chown(8) and sudo(8) in this test's bin/, which the drivers
# already lead PATH with. The library reaches for `sudo chown` the moment it finds a
# directory it cannot write, and a suite that let the real pair run would leave this
# account owning things it never made. Both stubs append the path they were handed to
# $EVO_CHOWN_LEDGER, so a test can read exactly which components the walk touched. The
# `ok` stub then makes that directory writable, which is what a repair by a privileged
# agent amounts to here; `fail` refuses, which is what a boot with no privilege does.
stub_chown() {
  local mode="${1:-}"
  [ -n "${mode}" ] || { printf 'stub_chown: <ok|fail>\n' >&2; return 2; }
  printf '%s\n' '#!/bin/sh' 'exec "$@"' >"${STUB_BIN}/sudo"
  if [ "${mode}" = "ok" ]; then
    printf '%s\n' '#!/bin/sh' 'printf "%s\n" "$2" >>"${EVO_CHOWN_LEDGER}"' \
      'chmod u+rwx "$2"' 'exit 0' >"${STUB_BIN}/chown"
  else
    printf '%s\n' '#!/bin/sh' 'printf "%s\n" "$2" >>"${EVO_CHOWN_LEDGER}"' \
      'exit 1' >"${STUB_BIN}/chown"
  fi
  chmod 755 "${STUB_BIN}/sudo" "${STUB_BIN}/chown"
}

# write_home_fixture <mode> -- a throwaway HOME holding a ~/.grok a fresh container would
# have left behind: the mode the Docker daemon gives a bind mount's parent. `locked`
# removes this account's write bit, which is the shape a root-owned directory has from
# here. Returns the path on stdout.
write_home_fixture() {
  local mode="${1:-open}" home="${BATS_TEST_TMPDIR}/home"
  rm -rf "${home}"
  mkdir -p "${home}/.grok"
  if [ "${mode}" = "locked" ]; then
    chmod 555 "${home}/.grok"
  fi
  printf '%s\n' "${home}"
}

# write_driver <dest> <line...> -- a boot body this suite owns: strict mode, the stub
# bin first on PATH, then the shipped library sourced the way main.tf splices it, then
# the caller's lines. `set -eu` is what the bodies run under, so a verb that fails or
# calls exit takes the driver down with it and the test goes red.
write_driver() {
  local dest="${1:-}"
  [ -n "${dest}" ] || { printf 'write_driver: <dest> <line...>\n' >&2; return 2; }
  shift
  {
    printf '%s\n' 'set -eu'
    printf '%s\n' "PATH=${STUB_BIN}:\$PATH" 'export PATH'
    printf '%s\n' ". \"${BOOT_LIB}\""
    printf '%s\n' "$@"
  } >"${dest}"
}

# write_scripted_shapes <dest> -- the one run every shape test compares against: each
# verb called once, in the order a body reaches for them. Every text is quoted because
# a verb reads exactly one argument; the one-arg test below pins what an unquoted text
# costs.
write_scripted_shapes() {
  write_driver "${1:-}" \
    'boot_begin demo 2' \
    "boot_stage 1 'clone the tree'" \
    "boot_phase 'fetching the tree'" \
    "boot_ok 'tools installed'" \
    "boot_warn 'cache cold'" \
    "boot_note 'second attempt'" \
    "boot_err 'npm exited 1'" \
    'boot_summary'
}

# write_expected_shapes -- the bytes that run owes: seven lines out, one of them on
# stderr, every stamp at zero because the clock is nailed to BOOT_T0.
write_expected_shapes() {
  cat >"${BATS_TEST_TMPDIR}/expected.out" <<'EOF'
== demo: start ==
== demo: stage 1/2: clone the tree == (+0s)
-> fetching the tree (+0s)
ok: tools installed
warning: cache cold
note: second attempt
summary: 1 ok, 1 warnings, 1 failed (+0s, demo)
EOF
  printf '%s\n' 'error: npm exited 1' >"${BATS_TEST_TMPDIR}/expected.err"
}

# drive_shapes <shell> -- run the scripted boot under <shell> and cmp both streams
# against the expected files. A non-zero driver trips bats' errexit, which is the
# exit-code half of the check; the byte comparison is the half that proves the shapes.
drive_shapes() {
  local shell="${1:?}" body="${BATS_TEST_TMPDIR}/body.sh"
  stub_date 1700000000
  write_scripted_shapes "${body}"
  write_expected_shapes
  "${shell}" "${body}" >"${BATS_TEST_TMPDIR}/out" 2>"${BATS_TEST_TMPDIR}/err"
  cmp "${BATS_TEST_TMPDIR}/out" "${BATS_TEST_TMPDIR}/expected.out"
  cmp "${BATS_TEST_TMPDIR}/err" "${BATS_TEST_TMPDIR}/expected.err"
}

# ------------------------------------------------------------------ the shapes

@test "verbs: the scripted boot prints the seven shapes byte for byte" {
  drive_shapes bash
  # error: goes to stderr and nowhere near stdout, so the two counts are the proof.
  [ "$(wc -l <"${BATS_TEST_TMPDIR}/out" | tr -d ' ')" -eq 7 ]
  [ "$(wc -l <"${BATS_TEST_TMPDIR}/err" | tr -d ' ')" -eq 1 ]
}

@test "verbs: the text arrives verbatim, so a body can name a secret and the library never reads a value" {
  # The library prints what it is handed and nothing else: no expansion, no lookup. A
  # body that holds a token prints the word the body chose, which is the whole of its
  # secret policy.
  stub_date 1700000000
  local body="${BATS_TEST_TMPDIR}/verbatim.sh"
  write_driver "${body}" \
    "boot_phase '\$HOME \${BOOT_NOT_A_KEY}'" \
    'boot_ok "-n not a printf flag"' \
    'boot_note --'
  run --separate-stderr sh "${body}"
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = '-> $HOME ${BOOT_NOT_A_KEY} (+0s)' ]
  [ "${lines[1]}" = 'ok: -n not a printf flag' ]
  [ "${lines[2]}" = 'note: --' ]
}

@test "verbs: one call is one line and takes one argument, so an unquoted text loses its tail" {
  # Two halves of the same seam, both invisible in the log when they break. One line per
  # call: the Coder budget is one 1 MiB stream shared by every body on the agent and the
  # uploader drops the NEWEST lines, so a verb that printed twice per call is what makes
  # the end of a boot vanish. One argument: a body that writes `boot_stage 1 clone the
  # whole tree` keeps only `clone`, which is the trap a body writer hits first.
  stub_date 1700000000
  local body="${BATS_TEST_TMPDIR}/oneline.sh"
  write_driver "${body}" \
    'boot_begin demo 2 extra' \
    'boot_stage 1 clone the whole tree' \
    'boot_ok a b c' \
    'boot_summary'
  run --separate-stderr sh "${body}"
  [ "${status}" -eq 0 ]
  [ "${#lines[@]}" -eq 4 ]
  [ "${lines[0]}" = "== demo: start ==" ]
  [ "${lines[1]}" = "== demo: stage 1/2: clone == (+0s)" ]
  [ "${lines[2]}" = "ok: a" ]
  [ "${lines[3]}" = "summary: 1 ok, 0 warnings, 0 failed (+0s, demo)" ]
}

# -------------------------------------------------------------------- counters

@test "counters: three ok, two warn and one err close as 3 ok, 2 warnings, 1 failed" {
  stub_date 1700000000
  local body="${BATS_TEST_TMPDIR}/count.sh"
  write_driver "${body}" \
    'boot_begin demo 1' \
    'boot_ok one' 'boot_ok two' 'boot_ok three' \
    'boot_warn soft' 'boot_warn softer' \
    'boot_note commentary' \
    'boot_err hard' \
    'boot_summary'
  run --separate-stderr sh "${body}"
  [ "${status}" -eq 0 ]
  [ "${lines[${#lines[@]} - 1]}" = "summary: 3 ok, 2 warnings, 1 failed (+0s, demo)" ]
  [ "${stderr}" = "error: hard" ]
}

@test "counters: boot_begin zeroes what an earlier run raised" {
  # A body that re-begins owes a clean slate: the summary is read as the cost of the
  # run it closes, not of everything the shell has done since the container started.
  stub_date 1700000000
  local body="${BATS_TEST_TMPDIR}/rebegin.sh"
  write_driver "${body}" \
    'boot_begin first 1' 'boot_ok a' 'boot_warn b' 'boot_err c' \
    'boot_begin demo 3' \
    'boot_summary'
  run --separate-stderr sh "${body}"
  [ "${status}" -eq 0 ]
  [ "${lines[${#lines[@]} - 1]}" = "summary: 0 ok, 0 warnings, 0 failed (+0s, demo)" ]
}

# ----------------------------------------------------------------------- clock

@test "clock: at t0 every stamp reads (+0s)" {
  stub_date 1700000000
  local body="${BATS_TEST_TMPDIR}/t0.sh"
  write_driver "${body}" \
    'boot_begin demo 2' 'boot_stage 1 clone' 'boot_phase fetch' 'boot_summary'
  run --separate-stderr bash "${body}"
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = "== demo: start ==" ]
  [ "${lines[1]}" = "== demo: stage 1/2: clone == (+0s)" ]
  [ "${lines[2]}" = "-> fetch (+0s)" ]
  [ "${lines[3]}" = "summary: 0 ok, 0 warnings, 0 failed (+0s, demo)" ]
}

@test "clock: the stamp grows when BOOT_T0 moves, so (+Ns) is elapsed and not decoration" {
  # One fixed clock, one moved start: 1700000042 - 1700000000 = 42 is the arithmetic
  # under test, so the suite pins the subtraction instead of racing a wall clock.
  stub_date 1700000042
  local body="${BATS_TEST_TMPDIR}/later.sh"
  write_driver "${body}" \
    'boot_begin demo 2' \
    'BOOT_T0=1700000000' \
    'boot_stage 1 clone' 'boot_phase fetch' 'boot_summary'
  run --separate-stderr bash "${body}"
  [ "${status}" -eq 0 ]
  [ "${lines[1]}" = "== demo: stage 1/2: clone == (+42s)" ]
  [ "${lines[2]}" = "-> fetch (+42s)" ]
  [ "${lines[3]}" = "summary: 0 ok, 0 warnings, 0 failed (+42s, demo)" ]
}

@test "clock: an exported BOOT_T0 is what the verbs measure from, before any boot_begin" {
  stub_date 1700000042
  local body="${BATS_TEST_TMPDIR}/envt0.sh"
  write_driver "${body}" 'boot_phase fetch' 'boot_summary'
  export BOOT_T0=1700000000
  run --separate-stderr sh "${body}"
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = "-> fetch (+42s)" ]
  [ "${lines[1]}" = "summary: 0 ok, 0 warnings, 0 failed (+42s, boot)" ]
}

@test "clock: a date(1) that fails degrades the stamp to 0 and the boot keeps printing" {
  # The bodies run under set -eu, so the `|| printf 0` behind every date call is what
  # keeps a box with a broken clock from dying mid-boot over a number.
  stub_date fail
  local body="${BATS_TEST_TMPDIR}/noclock.sh"
  write_driver "${body}" \
    'boot_begin demo 2' 'boot_stage 1 clone' 'boot_phase fetch' 'boot_ok a' 'boot_summary'
  run --separate-stderr sh "${body}"
  [ "${status}" -eq 0 ] || fail "the unreadable clock aborted the boot (status ${status})"
  [ "${lines[0]}" = "== demo: start ==" ]
  [ "${lines[1]}" = "== demo: stage 1/2: clone == (+0s)" ]
  [ "${lines[2]}" = "-> fetch (+0s)" ]
  [ "${lines[3]}" = "ok: a" ]
  [ "${lines[4]}" = "summary: 1 ok, 0 warnings, 0 failed (+0s, demo)" ]
  [ "${stderr}" = "" ]
}

# ------------------------------------------------------------------- primitives

@test "primitives: _boot_say is the one print -- one call, one line, no option parsing" {
  # Every verb funnels through this printf, so its two promises are the verbs' promises:
  # one line per call (the 1 MiB agent-log budget is shared by every body) and a format
  # operand that never starts with '-', which is why a text of '-n' or '--' arrives as
  # the word the body chose rather than eating an argument.
  stub_date 1700000000
  local body="${BATS_TEST_TMPDIR}/say.sh" out="${BATS_TEST_TMPDIR}/say.out"
  write_driver "${body}" \
    '_boot_say' \
    '_boot_say one' \
    '_boot_say three words here' \
    '_boot_say -n not a printf flag' \
    '_boot_say --'
  cat >"${BATS_TEST_TMPDIR}/say.expected" <<'EOF'

one
three words here
-n not a printf flag
--
EOF
  bash "${body}" >"${out}"
  cmp "${out}" "${BATS_TEST_TMPDIR}/say.expected"
  [ "$(wc -l <"${out}" | tr -d ' ')" -eq 5 ]
}

@test "primitives: _boot_t reads 0 before boot_begin and the chosen delta after it" {
  # The two branches of one line: BOOT_T0 unset falls back to _boot_now, so a verb that
  # runs before the clock starts prints (+0s) instead of the whole epoch, and once
  # BOOT_T0 exists the same line is the subtraction the (+Ns) stamp is made of.
  stub_date 1700000042
  local body="${BATS_TEST_TMPDIR}/t.sh"
  write_driver "${body}" \
    'printf "%s\n" "$(_boot_t)"' \
    'boot_begin demo 1' \
    'printf "%s\n" "$(_boot_t)"' \
    'BOOT_T0=1700000000' \
    'printf "%s\n" "$(_boot_t)"'
  run --separate-stderr bash "${body}"
  [ "${status}" -eq 0 ]
  # boot_begin prints its own frame between the two reads, so the three numbers are
  # lines 0, 2 and 3 of the run.
  [ "${lines[0]}" = "0" ]
  [ "${lines[1]}" = "== demo: start ==" ]
  [ "${lines[2]}" = "0" ]
  [ "${lines[3]}" = "42" ]
}

@test "primitives: with no date(1) on PATH _boot_t still answers 0 and the boot keeps printing" {
  # The comment on _boot_t promises 0 "before it or without date(1)". A box with no
  # date(1) at all is a different path from a date(1) that exits non-zero: here the
  # lookup itself fails, under set -eu, and a boot that dies over a number is a boot
  # lost. Nothing but builtins runs after PATH narrows to the empty stub bin.
  local body="${BATS_TEST_TMPDIR}/nodate.sh"
  write_driver "${body}" \
    "PATH='${STUB_BIN}'" \
    'export PATH' \
    'printf "%s\n" "$(_boot_t)"' \
    'boot_begin demo 1' \
    'boot_stage 1 work' \
    'boot_ok a' \
    'boot_summary'
  run --separate-stderr sh "${body}"
  [ "${status}" -eq 0 ] || fail "a missing date(1) aborted the boot (status ${status})"
  [ "${lines[0]}" = "0" ]
  [ "${lines[1]}" = "== demo: start ==" ]
  [ "${lines[2]}" = "== demo: stage 1/1: work == (+0s)" ]
  [ "${lines[3]}" = "ok: a" ]
  [ "${lines[4]}" = "summary: 1 ok, 0 warnings, 0 failed (+0s, demo)" ]
  [ "${stderr}" = "" ]
}

# ---------------------------------------------------------------------- set -u

@test "set -u: every verb runs clean with no prior state and prints its fallbacks" {
  # Nothing above the source line has run: no boot_begin, no counters, no name. Exact
  # equality is the proof -- an unbound read under set -u aborts the driver, truncates
  # stdout, and every comparison below goes red.
  stub_date 1700000000
  local body="${BATS_TEST_TMPDIR}/cold.sh"
  write_driver "${body}" \
    'boot_stage 2 deep' 'boot_phase fetch' 'boot_ok a' 'boot_warn b' \
    'boot_note c' 'boot_err d' 'boot_summary'
  run --separate-stderr sh "${body}"
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = "== boot: stage 2/?: deep == (+0s)" ]
  [ "${lines[1]}" = "-> fetch (+0s)" ]
  [ "${lines[2]}" = "ok: a" ]
  [ "${lines[3]}" = "warning: b" ]
  [ "${lines[4]}" = "note: c" ]
  [ "${lines[5]}" = "summary: 1 ok, 1 warnings, 1 failed (+0s, boot)" ]
  [ "${stderr}" = "error: d" ]
}

@test "set -u: boot_summary before any boot_begin prints zeros instead of dying" {
  stub_date 1700000000
  local body="${BATS_TEST_TMPDIR}/orphan-summary.sh"
  write_driver "${body}" 'boot_summary'
  run --separate-stderr sh "${body}"
  [ "${status}" -eq 0 ]
  [ "${output}" = "summary: 0 ok, 0 warnings, 0 failed (+0s, boot)" ]
}

# ----------------------------------------------------------------------- POSIX

@test "POSIX: sh parses the library and prints the same bytes as bash" {
  sh -n "${BOOT_LIB}"
  drive_shapes sh
}

@test "POSIX: dash parses the library and prints the same bytes as bash" {
  command -v dash >/dev/null 2>&1 ||
    skip "dash is not on PATH; the sh run above is the only POSIX shell this box has"
  dash -n "${BOOT_LIB}"
  drive_shapes dash
}

@test "the library never exits the caller: the body reaches its own last line and its own status" {
  # Every boot body sources this file and owns its own failure policy. A verb that
  # called exit, or left a status the caller could not override, would silently end
  # half a boot and still look like the body's own decision.
  stub_date 1700000000
  local body="${BATS_TEST_TMPDIR}/survive.sh" shell
  write_driver "${body}" \
    'boot_begin demo 1' 'boot_stage 1 work' 'boot_phase fetch' 'boot_ok a' \
    'boot_warn b' 'boot_note c' 'boot_err d' 'boot_summary' \
    'printf "caller-alive\n"' \
    'exit 7'
  for shell in bash sh; do
    run --separate-stderr "${shell}" "${body}"
    [ "${status}" -eq 7 ] || fail "${shell}: the library took the exit status (${status}, expected 7)"
    [ "${lines[${#lines[@]} - 1]}" = "caller-alive" ] ||
      fail "${shell}: the body never reached its own last line"
    [ "${stderr}" = "error: d" ]
  done
}

# ------------------------------------------------------------------- the seams

@test "the strip seam: bats_strip_boot_lines reduces the run to what a silent body must not print" {
  # The other suites claim their body printed nothing by stripping this narration first.
  # If a verb's shape drifts away from the strip pattern, those claims start comparing
  # the narration and stay green while doing it, so the pair is pinned from both sides:
  # the frame, the ok: and note: lines, and the summary must all fall out, while
  # warning: and error: deliberately survive.
  drive_shapes bash
  cat "${BATS_TEST_TMPDIR}/out" "${BATS_TEST_TMPDIR}/err" >"${BATS_TEST_TMPDIR}/all"
  bats_strip_boot_lines "${BATS_TEST_TMPDIR}/all" >"${BATS_TEST_TMPDIR}/stripped"
  printf '%s\n' 'warning: cache cold' 'error: npm exited 1' >"${BATS_TEST_TMPDIR}/expected.stripped"
  cmp "${BATS_TEST_TMPDIR}/stripped" "${BATS_TEST_TMPDIR}/expected.stripped"
}

@test "the splice: a body that interpolates the library gets one copy and runs it under sh" {
  # Terraform hands a body the library by splicing ${boot_log_lib}, and the suites take
  # the same route through bats_render_tftpl. This drives a scratch body of the shape
  # L0 prescribes -- set -u, the splice, then the verbs -- rather than any writer's file.
  stub_date 1700000000
  local tpl="${BATS_TEST_TMPDIR}/body.tftpl" rendered="${BATS_TEST_TMPDIR}/rendered.sh"
  cat >"${tpl}" <<'EOF'
set -eu
${boot_log_lib}
boot_begin fixture 1
boot_stage 1 drive
boot_ok done
boot_summary
EOF
  bats_render_tftpl "${tpl}" "${rendered}"
  [ "$(grep -c '^boot_begin()' "${rendered}")" -eq 1 ] ||
    fail "the splice pasted the library more than once"
  PATH="${STUB_BIN}:${PATH}" sh "${rendered}" >"${BATS_TEST_TMPDIR}/out" 2>"${BATS_TEST_TMPDIR}/err"
  cat >"${BATS_TEST_TMPDIR}/expected.out" <<'EOF'
== fixture: start ==
== fixture: stage 1/1: drive == (+0s)
ok: done
summary: 1 ok, 0 warnings, 0 failed (+0s, fixture)
EOF
  cmp "${BATS_TEST_TMPDIR}/out" "${BATS_TEST_TMPDIR}/expected.out"
  if [ -s "${BATS_TEST_TMPDIR}/err" ]; then
    fail "the spliced body wrote to stderr: $(cat "${BATS_TEST_TMPDIR}/err")"
  fi
}

# ------------------------------------------------- the wiring in both twins

# The list of narrating bodies is read out of the two main.tf files, never typed here: a
# body main.tf stops handing the library to drops out of these claims on its own, and a
# body wired in next week joins them without anyone editing a test. The awk walks each
# twin, remembers the templatefile() path it is inside of, and reports the path whenever a
# boot_log_lib key appears in the map that follows it.
boot_body_list() {
  local want="${1:-}" tf_override="${2:-}" flavor tf name cand dir
  for flavor in workspace devcontainer; do
    [ -z "${want}" ] || [ "${flavor}" = "${want}" ] || continue
    # The second argument points this read at some other copy of a twin, which is what lets
    # the tamper pair below drive the shipped check against a scratch main.tf. Every other
    # caller leaves it empty and reads the file the tree ships.
    tf="${tf_override:-${REPO_ROOT}/templates/${flavor}/main.tf}"
    [ -f "${tf}" ] || continue
    awk '
      match($0, /templatefile\( *"[^"]+"/) {
        s = substr($0, RSTART, RLENGTH)
        sub(/.*\//, "", s)
        gsub(/"/, "", s)
        last = s
      }
      /^[[:space:]]*boot_log_lib[[:space:]]*=/ { if (last != "") print last }
    ' "${tf}" | while IFS= read -r name; do
      for dir in "${REPO_ROOT}/templates/${flavor}" "${REPO_ROOT}/templates/common"; do
        cand="${dir}/${name}"
        if [ -f "${cand}" ]; then
          printf '%s\n' "${cand}"
          break
        fi
      done
    done
  done | sort -u
}

# The sentinel the walk in boot_wiring_assert prints for a templatefile() whose path is not
# a literal string, which no name-by-name comparison can resolve.
BOOT_WIRING_UNNAMED='<templatefile with no literal path>'

# boot_body_path <flavor> <name> -- resolve one templatefile() basename the way
# boot_body_list resolves them: the twin's own directory first, then the shared one. Prints
# the path, or returns 1 when no such body is in the tree.
boot_body_path() {
  local flavor="${1:-}" name="${2:-}" dir cand
  for dir in "${REPO_ROOT}/templates/${flavor}" "${REPO_ROOT}/templates/common"; do
    cand="${dir}/${name}"
    [ -f "${cand}" ] || continue
    printf '%s\n' "${cand}"
    return 0
  done
  return 1
}

# boot_wiring_assert <flavor> [tf] -- the wiring claim for one twin, as a callable check.
#
# Two independent reads of the same main.tf have to name the same set of bodies. The first
# is boot_body_list, which keys on the boot_log_lib handoff and so cannot see a body that
# lost it. The second is the block walk below, which keys on the attribute that hands a
# rendered script to the agent -- script or run inside a coder_script, startup_script inside
# the coder_agent -- and so names the body whether or not the key is there. Comparing them
# for equality is what replaces the floors this check supersedes: those were 12 and 13
# against the 15 and 16 the tree actually ships, so three bodies could lose the handoff from
# either twin, and a fourth from the devcontainer twin, with //:test-fast still green.
#
# Nothing here is a number anyone has to remember: a body wired in next week raises the bar
# on its own, a body that loses its key is red and named on stderr, and a derivation that
# reads nothing is red rather than quietly equal to an empty handoff list. The walk also
# counts the script each coder_script block renders, because a block left with none has its
# key hung by the handoff read on whichever templatefile() the file last mentioned, and the
# two sides agree on the wrong name that way.
#
# One shape this cannot see: a body handed the library through an attribute other than
# script, run, or startup_script is reported as rendered by nothing. That is a loud failure
# asking the reader to name the new attribute in the walk below, not a silent pass.
boot_wiring_assert() {
  local flavor="${1:-}"
  # Declared after flavor: local creates every name it lists before it assigns any of them,
  # so a default that reads flavor has to wait for it.
  local tf="${2:-${REPO_ROOT}/templates/${flavor}/main.tf}"
  local given="${BATS_TEST_TMPDIR}/given-${flavor}" expect="${BATS_TEST_TMPDIR}/expect-${flavor}"
  local name path bad=0
  if [ ! -f "${tf}" ]; then
    printf 'no main.tf for the %s twin to read at %s\n' "${flavor}" "${tf}" >&2
    return 1
  fi
  boot_body_list "${flavor}" "${tf}" >"${given}"
  : >"${expect}"
  while IFS= read -r name; do
    [ -n "${name}" ] || continue
    case "${name}" in
      '@@'*)
        printf 'templates/%s/main.tf: %s\n' "${flavor}" "${name#'@@'}" >&2
        bad=1
        continue
        ;;
    esac
    if [ "${name}" = "${BOOT_WIRING_UNNAMED}" ]; then
      printf 'templates/%s/main.tf renders a body through a templatefile() with no literal path, which neither side of this check can name\n' "${flavor}" >&2
      bad=1
      continue
    fi
    if path="$(boot_body_path "${flavor}" "${name}")"; then
      printf '%s\n' "${path}" >>"${expect}"
    else
      printf 'templates/%s/main.tf renders %s, which is no file under templates/%s or templates/common\n' \
        "${flavor}" "${name}" "${flavor}" >&2
      bad=1
    fi
  done < <(awk '
    function path_of(line,    s) {
      if (match(line, /templatefile\( *"[^"]*"/) == 0) return ""
      s = substr(line, RSTART, RLENGTH)
      sub(/^templatefile\( *"/, "", s)
      sub(/^.*\//, "", s)
      gsub(/"/, "", s)
      return s
    }
    # A resource line at column zero owns everything below it until the next one, so a
    # script = templatefile() belongs to the coder_script that declares it instead of to
    # whichever templatefile() the file last mentioned -- which is how the walk above can
    # hang a key on the wrong body when one block nests a second templatefile().
    /^resource[ \t]+"coder_script"[ \t]+"/ {
      rtype = "coder_script"
      rname = $0
      sub(/^resource[ \t]+"coder_script"[ \t]+"/, "", rname)
      sub(/".*$/, "", rname)
      scripts[rname] = 0
      next
    }
    /^resource[ \t]+"/ {
      rtype = $0
      sub(/^resource[ \t]+"/, "", rtype)
      sub(/".*$/, "", rtype)
      rname = ""
      next
    }
    rtype == "coder_script" && /^[ \t]*(script|run)[ \t]*=[ \t]*templatefile\(/ {
      name = path_of($0)
      if (rname != "") scripts[rname]++
      print (name == "" ? unnamed : name)
      next
    }
    rtype == "coder_agent" && /^[ \t]*startup_script[ \t]*=[ \t]*templatefile\(/ {
      name = path_of($0)
      print (name == "" ? unnamed : name)
      next
    }
    # One coder_script is one narrating body: a block that renders no script leaves its
    # boot_log_lib key hanging on whatever templatefile() the file last mentioned, which is
    # the mis-attribution this whole walk exists to refuse. @@ keeps these off the name list.
    END {
      for (block in scripts) {
        if (scripts[block] != 1) {
          printf "@@coder_script \"%s\" renders %d templatefile() scripts, so nothing here can say which body it narrates\n",
            block, scripts[block]
        }
      }
    }
  ' unnamed="${BOOT_WIRING_UNNAMED}" "${tf}" | sort -u)
  if [ ! -s "${expect}" ]; then
    printf 'the block walk over templates/%s/main.tf named no body at all, so it cannot vouch for that twin\n' "${flavor}" >&2
    return 1
  fi
  while IFS= read -r path; do
    [ -n "${path}" ] || continue
    if ! grep -qxF -- "${path}" "${expect}"; then
      printf 'templates/%s/main.tf hands boot_log_lib to %s, which no coder_script script and no coder_agent startup_script renders\n' \
        "${flavor}" "${path#"${REPO_ROOT}/"}" >&2
      bad=1
    fi
  done <"${given}"
  while IFS= read -r path; do
    [ -n "${path}" ] || continue
    if ! grep -qxF -- "${path}" "${given}"; then
      printf 'templates/%s/main.tf renders %s but never hands it boot_log_lib, so that body boots in silence\n' \
        "${flavor}" "${path#"${REPO_ROOT}/"}" >&2
      bad=1
    fi
  done <"${expect}"
  [ "${bad}" -eq 0 ]
}

@test "wiring: every body main.tf gives boot_log_lib to interpolates it exactly once" {
  # A body that reads ${boot_log_lib} twice pastes the library twice and the second
  # definition wins, which is invisible until a verb changes under one of the two copies.
  # A body that stopped referencing it still receives the key and prints nothing: the
  # start log reads as a clean boot that did nothing.
  local bodies="${BATS_TEST_TMPDIR}/bodies" f refs
  # Each twin is checked on its own, and not against one shared number: a key dropped from
  # the workspace copy of a body the devcontainer also declares would leave the union intact
  # and quietly un-narrate half the fleet. The bar is not a count either. It is the set of
  # bodies that same main.tf renders -- every coder_script's script (startup.sh.tftpl, which
  # the agent runs as its startup_script, included) -- so a body wired in next week raises
  # it by itself and a body that loses its boot_log_lib key is red and named, with no comment
  # here for anyone to forget to update. The floors this replaced were 12 and 13 against the
  # 15 and 16 the tree ships, which is exactly how a third of the fleet could go silent in
  # green; boot_wiring_assert is the pair of reads that cannot both be wrong that way.
  local twin
  for twin in workspace devcontainer; do
    boot_wiring_assert "${twin}" ||
      fail "templates/${twin}/main.tf and the bodies it hands boot_log_lib to no longer name the same set"
  done
  boot_body_list >"${bodies}"
  while IFS= read -r f; do
    refs="$(grep -c '^\${boot_log_lib}$' "${f}")"
    [ "${refs}" -eq 1 ] || {
      printf '%s interpolates the library on %s lines\n' "${f#"${REPO_ROOT}/"}" "${refs}" >&2
      return 1
    }
    # A body carrying its own copy of a verb is the failure this whole test exists to
    # catch: it renders, it parses, it narrates, and it silently diverges the day the
    # shipped library gains a verb or fixes a counter. A definition sitting under a
    # command -v test is not that: it is a fallback for a suite that extracts one
    # function out of the body and runs it without the verbs (agents-seed's swap sweep,
    # tests/bats/config-swap-sweep.bats), and in the real boot the library is already
    # there so the fallback never fires. Anything unguarded is a private copy.
    awk -v name="${f#"${REPO_ROOT}/"}" '
      { line[NR] = $0 }
      match($0, /^[[:space:]]*_?boot_(say|t|begin|stage|phase|ok|warn|note|err|summary)[[:space:]]*\(\)[[:space:]]*\{/) {
        s = substr($0, RSTART, RLENGTH)
        verb = s
        gsub(/[^a-z_]/, "", verb)
        guarded = 0
        for (i = NR - 1; i >= 1 && i >= NR - 3; i--) {
          if (line[i] ~ "command -v " verb "( |$|>)") { guarded = 1; break }
        }
        if (!guarded) { printf "%s:%d defines %s with no command -v guard\n", name, NR, verb; bad = 1 }
      }
      END { exit bad }
    ' "${f}" || return 1
  done <"${bodies}"
}

@test "wiring: the untouched tree passes the check the tamper below is driven by" {
  # The green half of the pair, and the only thing standing between the red below and a
  # check that simply fails on everything. It calls boot_wiring_assert exactly the way the
  # test above does, so a check gone blind on the shipped tree is caught here rather than
  # hiding behind a tamper that would have gone red either way.
  local twin out
  for twin in workspace devcontainer; do
    out="$(boot_wiring_assert "${twin}" 2>&1)" || {
      printf '%s\n' "${out}" >&2
      fail "the untouched templates/${twin}/main.tf failed its own wiring check"
    }
    [ -z "${out}" ] || {
      printf '%s\n' "${out}" >&2
      fail "the untouched templates/${twin}/main.tf passed with a complaint still to report"
    }
  done
}

@test "wiring: one boot_log_lib key dropped from a twin is red and names that body" {
  # The exact failure the hand-kept floors missed: they floored the workspace twin at 12 and
  # the devcontainer twin at 13 while both main.tf files shipped 15 and 16, so a body could
  # stop receiving the library and //:test-fast stayed green. Nothing here changes but one
  # scratch copy of one twin's main.tf -- that twin's tz_setup block, minus the single line
  # that hands its body the library -- and it goes through the same boot_wiring_assert the
  # untouched tree passes one test up.
  local victim=tz-setup.sh.tftpl
  local src="${REPO_ROOT}/templates/workspace/main.tf"
  local tf="${BATS_TEST_TMPDIR}/tampered-main.tf"
  local out rc=0 changed blamed
  awk -v want="${victim}" '
    !hit && seen && /^[[:space:]]*boot_log_lib[[:space:]]*=/ { hit = 1; next }
    !hit && index($0, want) { seen = 1 }
    { print }
  ' "${src}" >"${tf}"
  # A tamper that never landed is the other way this pair goes quietly green, so the diff is
  # read back: one line gone, and that line the boot_log_lib handoff and nothing else.
  changed="$(diff "${src}" "${tf}" | grep -cE '^[<>]' || true)"
  blamed="$(diff "${src}" "${tf}" | grep -cE '^< [[:space:]]*boot_log_lib[[:space:]]*=' || true)"
  if [ "${changed}" -ne 1 ] || [ "${blamed}" -ne 1 ]; then
    printf 'the scratch copy changed %s lines and %s of them were a boot_log_lib handoff\n' \
      "${changed}" "${blamed}" >&2
    fail "the ${victim} boot_log_lib key was not removed cleanly, so this proves nothing"
  fi
  out="$(boot_wiring_assert workspace "${tf}" 2>&1)" || rc=$?
  if [ "${rc}" -eq 0 ]; then
    printf '%s\n' "${out}" >&2
    fail "a twin that stopped handing boot_log_lib to ${victim} passed the wiring check"
  fi
  printf '%s\n' "${out}" >&2
  [[ "${out}" == *"${victim}"* ]] ||
    fail "the failure went red without naming ${victim}: ${out}"
  [[ "${out}" == *"never hands it boot_log_lib"* ]] ||
    fail "the failure did not say which seam broke: ${out}"
  # The matched half: the identical call against the file the scratch copy came from is
  # green, so the red above is the missing key and not the scratch copy or the twin.
  out="$(boot_wiring_assert workspace "${src}" 2>&1)" || {
    printf '%s\n' "${out}" >&2
    fail "the untouched workspace twin failed the very check the scratch copy failed"
  }
}

@test "wiring: no body floods the agent log, which is one 1 MiB budget shared by them all" {
  # Coder caps each workspace agent's logs at 1048576 bytes and drops the newest lines
  # past it (coderd max_logs_length; codersdk/agentsdk/logs.go maxBytesQueued), and every
  # boot body on that agent draws from the same budget. The acceptance rule is about 40
  # narrated lines per body; the busiest shipped body, the devcontainer startup twin,
  # measures 52 verb call sites and its workspace twin 50, and both gained two when the
  # reseed contract gave the guard they share a boot_warn and a boot_note, so the cap is
  # that measured 52 plus a small allowance for the stage a later change legitimately
  # adds -- the way the timezone stage later became coder_script "tz_setup" and now
  # carries its own 5 call sites. The twenty bodies boot_body_list returns make 392 verb
  # calls between them today: the fifteen both twins hand the library to out of
  # templates/common, counted once, plus the two the workspace twin owns and the three the
  # devcontainer twin owns. The fleet total is the tripwire on the aggregate: at a
  # pessimistic 120 bytes a line those 392 calls are 47040 bytes, about a twentieth of the
  # ceiling, and the 450 the cap allows -- the measured sum plus two calls for every body,
  # rounded up -- stays a small fraction of it. It exists so the sum cannot drift upward
  # while every member looks fine on its own.
  #
  # What this cannot see: it counts call SITES, so a verb reached from a loop prints once
  # per iteration and bills for one (stack-advisors' writable() warns once per refused
  # path this way). That blind spot is closed at the other end -- the suites that execute a
  # body read its own summary line back (tests/bats/stack-advisors.bats:240 demands
  # "summary: N ok, 0 warnings, 0 failed" from a real run), so a loop that suddenly emits
  # hundreds of lines shows up there as a count nobody expected.
  local bodies="${BATS_TEST_TMPDIR}/budget" f calls total=0
  local per_body=54 fleet_total=450
  boot_body_list >"${bodies}"
  while IFS= read -r f; do
    calls="$(grep -cE '^[[:space:]]*(boot_begin|boot_stage|boot_phase|boot_ok|boot_warn|boot_note|boot_err|boot_summary)([[:space:]]|$)' "${f}")"
    if [ "${calls}" -gt "${per_body}" ]; then
      printf '%s makes %s verb calls, over the %s a boot should spend\n' \
        "${f#"${REPO_ROOT}/"}" "${calls}" "${per_body}" >&2
      return 1
    fi
    total=$((total + calls))
  done <"${bodies}"
  if [ "${total}" -gt "${fleet_total}" ]; then
    printf 'the boot bodies make %s verb calls in total, over the %s the shared log budget allows\n' \
      "${total}" "${fleet_total}" >&2
    return 1
  fi
}

# --------------------------------------------------------------- boot_ensure_dir
#
# The workspace home carries the per-owner Grok volumes as bind mounts under ~/.grok, and
# the Docker daemon creates a bind mount's target path as root, so ~/.grok arrives
# root-owned on any boot where those mount points are new. The startup script repairs that
# ownership, and Coder v2.36 starts it in the same concurrent errgroup as every
# run_on_start body, so a body that writes under $HOME can reach a directory it cannot
# write. That is the whole reason this verb exists, and these tests drive exactly that
# shape: a ~/.grok the boot cannot write, with chown(8) and sudo(8) stubbed so the repair
# is observed rather than performed.

@test "boot_ensure_dir: a missing directory is created under an open HOME and nothing is printed" {
  # The common case owes silence: a body calls this on every boot, and a verb that
  # narrated success would spend the shared 1 MiB agent log on directories that were
  # already fine. Only a failure earns a line.
  stub_date 1700000000
  local home body
  home="$(write_home_fixture open)"
  body="${BATS_TEST_TMPDIR}/ensure-open.sh"
  write_driver "${body}" \
    "HOME='${home}'" \
    'if boot_ensure_dir "$HOME/.grok/bin"; then printf "rc=0\n"; else printf "rc=1\n"; fi'
  run --separate-stderr sh "${body}"
  [ "${status}" -eq 0 ]
  [ "${output}" = "rc=0" ]
  [ -d "${home}/.grok/bin" ]
  [ "${stderr}" = "" ]
}

@test "boot_ensure_dir: a directory that is not ours to write is taken back, then the leaf is made" {
  # The fault itself. ~/.grok arrives not writable, so mkdir cannot enter it; the walk
  # has to repair that component and only that component, and the leaf still has to
  # appear afterwards. The ledger is the proof of which path was touched.
  stub_date 1700000000
  stub_chown ok
  local home body shell
  home="$(write_home_fixture locked)"
  export EVO_CHOWN_LEDGER="${BATS_TEST_TMPDIR}/chown.log"
  for shell in bash sh; do
    body="${BATS_TEST_TMPDIR}/ensure-repair-${shell}.sh"
    write_driver "${body}" \
      "HOME='${home}'" \
      'if boot_ensure_dir "$HOME/.grok/bin"; then printf "rc=0\n"; else printf "rc=1\n"; fi'
    run --separate-stderr "${shell}" "${body}"
    [ "${status}" -eq 0 ] || fail "${shell}: the repair aborted the boot (status ${status})"
    [ "${output}" = "rc=0" ] || fail "${shell}: the call did not return 0: ${output}"
    [ -d "${home}/.grok/bin" ] || fail "${shell}: the leaf was never created"
    [ "$(cat "${EVO_CHOWN_LEDGER}")" = "${home}/.grok" ] ||
      fail "${shell}: the walk repaired $(tr '\n' ',' <"${EVO_CHOWN_LEDGER}")"
    rm -f "${EVO_CHOWN_LEDGER}"
    rmdir "${home}/.grok/bin"
    chmod 555 "${home}/.grok"
  done
}

@test "boot_ensure_dir: the walk stops below HOME, which a seed has no business repairing" {
  # HOME is the workspace user's own directory and a recursive chown from here would
  # reach into the mounted volumes sitting beside the target. One repaired path, and it
  # is the deepest one that exists and cannot be written.
  stub_date 1700000000
  stub_chown ok
  local home body
  home="$(write_home_fixture locked)"
  export EVO_CHOWN_LEDGER="${BATS_TEST_TMPDIR}/chown.log"
  body="${BATS_TEST_TMPDIR}/ensure-scope.sh"
  write_driver "${body}" \
    "HOME='${home}'" \
    'if boot_ensure_dir "$HOME/.grok/hooks/bin"; then printf "rc=0\n"; else printf "rc=1\n"; fi'
  run --separate-stderr sh "${body}"
  [ "${status}" -eq 0 ]
  [ "$(cat "${EVO_CHOWN_LEDGER}")" = "${home}/.grok" ]
  [ "$(wc -l <"${EVO_CHOWN_LEDGER}" | tr -d ' ')" -eq 1 ]
}

@test "boot_ensure_dir: a directory that stays unwritable is named on stderr and counted as a failure" {
  # The half that made the 127 so expensive. A body that cannot write its directory has
  # to say so, because the alternative is an ok: about a file that never landed and a
  # summary that closes at 0 failed. The caller reads the 1 back and refuses its own
  # claim; the error: line is what the operator sees in the start log.
  stub_date 1700000000
  stub_chown fail
  local home body
  home="$(write_home_fixture locked)"
  export EVO_CHOWN_LEDGER="${BATS_TEST_TMPDIR}/chown.log"
  body="${BATS_TEST_TMPDIR}/ensure-denied.sh"
  write_driver "${body}" \
    'boot_begin demo 1' \
    "HOME='${home}'" \
    'if boot_ensure_dir "$HOME/.grok/bin"; then printf "rc=0\n"; else printf "rc=1\n"; fi' \
    'boot_summary'
  run --separate-stderr sh "${body}"
  [ "${status}" -eq 0 ] || fail "a refused directory took the boot down (status ${status})"
  [ "${lines[0]}" = "== demo: start ==" ]
  [ "${lines[1]}" = "rc=1" ]
  [ "${stderr}" = "error: ${home}/.grok/bin is not writable by this boot; whatever it should hold is missing" ]
  [ "${lines[${#lines[@]} - 1]}" = "summary: 0 ok, 0 warnings, 1 failed (+0s, demo)" ]
  [ ! -e "${home}/.grok/bin" ]
}

@test "boot_ensure_dir: no path and no HOME each report themselves and return 1" {
  # Both are a caller bug, and under set -u an unbound read of HOME would be a silent
  # death instead of a line the operator can act on.
  stub_date 1700000000
  local body
  body="${BATS_TEST_TMPDIR}/ensure-nopath.sh"
  write_driver "${body}" \
    'if boot_ensure_dir ""; then printf "rc=0\n"; else printf "rc=1\n"; fi'
  run --separate-stderr sh "${body}"
  [ "${status}" -eq 0 ]
  [ "${output}" = "rc=1" ]
  [ "${stderr}" = "error: boot_ensure_dir: called with no path" ]

  body="${BATS_TEST_TMPDIR}/ensure-nohome.sh"
  write_driver "${body}" \
    "HOME=''" \
    'if boot_ensure_dir "whatever"; then printf "rc=0\n"; else printf "rc=1\n"; fi'
  run --separate-stderr sh "${body}"
  [ "${status}" -eq 0 ] || fail "an empty HOME aborted the boot (status ${status})"
  [ "${output}" = "rc=1" ]
  [ "${stderr}" = "error: boot_ensure_dir: no HOME, so whatever has no owner to restore" ]
}

@test "boot_ensure_dir: a target outside HOME is made without any repair being attempted" {
  # The walk is a HOME-relative one. A path outside it gets the mkdir and nothing else,
  # so a body can seed somewhere else in the container without the helper guessing an
  # owner for it.
  stub_date 1700000000
  stub_chown ok
  local home outside body
  home="$(write_home_fixture open)"
  outside="${BATS_TEST_TMPDIR}/elsewhere/deep"
  export EVO_CHOWN_LEDGER="${BATS_TEST_TMPDIR}/chown.log"
  body="${BATS_TEST_TMPDIR}/ensure-outside.sh"
  write_driver "${body}" \
    "HOME='${home}'" \
    "if boot_ensure_dir '${outside}'; then printf \"rc=0\n\"; else printf \"rc=1\n\"; fi"
  run --separate-stderr sh "${body}"
  [ "${status}" -eq 0 ]
  [ "${output}" = "rc=0" ]
  [ -d "${outside}" ]
  [ ! -e "${EVO_CHOWN_LEDGER}" ]
}
