#!/usr/bin/env bats
#
# ## tmux-fidelity.bats - terminal fidelity seeds: tmux config and editor terminal keys.
#
# Inside a tmux pane, copy and paste must feel like a native terminal, so the
# click belongs to the client: `mouse off` asks the outer terminal for no button
# at all (measured on the shipped tmux 3.4, an attach with the option on writes
# ESC[?1000h, ESC[?1002h and ESC[?1006h and an attach with it off writes none),
# which leaves the drag, the right click and the middle click with the client --
# copyOnSelection puts a client drag on the machine clipboard with no chord and
# middleClickBehavior makes middle-click paste everywhere, not only on Linux.
# tmux keeps no clipboard either: every binding that could move text into or out
# of a tmux buffer is unbound, so no tmux copy can overwrite what the client just
# put on the clipboard. The wheel is the one thing that pointer was doing: tmux
# paints in the alternate screen (ESC[?1049h either way), so the client holds no
# scrollback of its own, and the payload's answer is Prefix-[ for history with
# Prefix m as the switch that hands the pointer to tmux for a long scroll. That
# contract lives in the payload's own comments, so this suite pins those words as
# well as the options.
# The seed stage in templates/common/terminal-launchers.sh.tftpl honours the
# marker-line ownership contract (a marker-free ~/.tmux.conf is user-owned: leave it
# alone, print a warning), and lands ahead of both launchers that could start the tmux
# server which reads it. This suite extracts that seed
# block, runs it against a throwaway HOME, and pins the editor terminal keys both
# settings.json.tftpl twins must keep. It also pins the byte parity of every
# payload both main.tf twins feed into a quoted here-doc in a boot body:
# config_seed.sh seeds the same paths from the repo bytes, so a feed that
# chomps differently gives the same file two writers with different bytes.
#
# Three of the seeded options are the fixes `grok doctor` offers: set-clipboard for
# the one copy route that is left (an app inside a pane driving the machine
# clipboard over OSC 52), extended-keys, and the RGB terminal-features entry; the
# extkeys entry is the one Doctor leaves to the operator. Doctor's
# allow-passthrough fix ships on, at the value the fix writes: tmux forwards a
# DCS-wrapped pane sequence to the client only with it on (its FAQ has required it
# from 3.3, and the shipped 3.4 defaults to off by itself), and Grok's OSC 11
# theme read and its OSC 7501 program-status report both ride that route. The OSC
# 52 copy is not one of them -- it reaches a read-only client with passthrough off
# (measured on the shipped tmux 3.4) and set-clipboard carries it alone -- so
# Prefix p stays the per-window drop for a pane app that floods the screen with
# its own raw sequences. The same suite
# pins the two options that bound what the server pushes per tick: status-interval
# at the finest step the stock clock can show, and set-titles off. tmux rewrites 24-bit color down to what the attached client
# advertises, so a missing RGB entry washes a theme out in the browser while the
# app inside still emits truecolor. tmux only warns about an unknown option name
# and starts anyway, so when tmux is on PATH the suite also boots a scratch
# server on a private socket and reads back both the options and the key tables
# the payload's unbinds have to empty.
#
# Usage: bazelisk test //tests:bats_tmux_fidelity_test   (from any cwd)
# Safety: reads the template payloads, both startup twins and both main.tf
# twins; writes only under the per-test scratch tree.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
WS_STARTUP=""
DC_STARTUP=""
WS_SETTINGS=""
DC_SETTINGS=""
WS_MAIN=""
DC_MAIN=""
COMMON_TMUX=""
LAUNCHERS=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  WS_STARTUP="${REPO_ROOT}/templates/workspace/startup.sh.tftpl"
  DC_STARTUP="${REPO_ROOT}/templates/devcontainer/startup.sh.tftpl"
  WS_SETTINGS="${REPO_ROOT}/templates/workspace/settings.json.tftpl"
  DC_SETTINGS="${REPO_ROOT}/templates/devcontainer/settings.json.tftpl"
  WS_MAIN="${REPO_ROOT}/templates/workspace/main.tf"
  DC_MAIN="${REPO_ROOT}/templates/devcontainer/main.tf"
  COMMON_TMUX="${REPO_ROOT}/templates/common/tmux.conf"
  LAUNCHERS="${REPO_ROOT}/templates/common/terminal-launchers.sh.tftpl"
  local f
  for f in "${WS_STARTUP}" "${DC_STARTUP}" "${WS_SETTINGS}" "${DC_SETTINGS}" "${WS_MAIN}" "${DC_MAIN}" "${COMMON_TMUX}" "${LAUNCHERS}"; do
    [ -f "${f}" ] || skip "template payload missing: ${f}"
  done
}

# extract_tmux_guard <src> <dest> - copy the tmux ownership if/else/fi out of the
# coder_script body that carries it (the interpolated ${tmux_conf} heredoc plus the
# warning branch).
extract_tmux_guard() {
  awk '
    $0 ~ /^if \[ ! -f "\$HOME\/\.tmux\.conf" \] \\/ { start = 1 }
    start { print }
    start && $0 == "fi" { exit }
  ' "$1" >"$2"
  [ -s "$2" ] || {
    echo "seed guard missing from $1" >&2
    return 1
  }
}

# runnable_tmux_seed <dest> — the same guard, writing templates/common/tmux.conf
# the way templatefile interpolates ${tmux_conf} at apply.
runnable_tmux_seed() {
  {
    printf '%s\n' \
      'if [ ! -f "$HOME/.tmux.conf" ] \' \
      "   || grep -qs 'managed-by: evo-t1-coder-stack' \"\$HOME/.tmux.conf\"; then" \
      "  cat >\"\$HOME/.tmux.conf\" <<'TMUX_CONF_EOF'"
    cat "${COMMON_TMUX}"
    printf '%s\n' \
      'TMUX_CONF_EOF' \
      'else' \
      '  echo "WARNING: $HOME/.tmux.conf carries no evo-t1-coder-stack marker -" \' \
      '    "leaving it alone. Remove the marker line to keep your own tmux config." >&2' \
      'fi'
  } >"$1"
}

@test "tmux seed: the launchers body interpolates the common tmux.conf ahead of both launchers" {
  local a="${BATS_TEST_TMPDIR}/seed.sh" f seed_line launcher_line
  extract_tmux_guard "${LAUNCHERS}" "${a}"
  grep -Fq '${tmux_conf}' "${a}"
  # tmux reads this file once, at server start, so the seed has to precede the two
  # launchers that can start that server. One body with the seed first is what makes
  # that an ordering; two bodies leave it to whichever starts first.
  seed_line="$(grep -n "<<'TMUX_CONF_EOF'" "${LAUNCHERS}" | head -1 | cut -d: -f1)"
  launcher_line="$(grep -n 'cat >"\$HOME/\.grok/bin/' "${LAUNCHERS}" | head -1 | cut -d: -f1)"
  [ -n "${seed_line}" ] && [ -n "${launcher_line}" ] &&
    [ "${seed_line}" -lt "${launcher_line}" ] || {
    echo "the tmux seed does not precede the launchers: ${seed_line:-none} vs ${launcher_line:-none}" >&2
    return 1; }
  grep -Fc 'set -g mouse off' "${COMMON_TMUX}" | grep -qx 1
  grep -Fc 'set -g set-clipboard on' "${COMMON_TMUX}" | grep -qx 1
  # On, at the value the doctor fix writes: the wrapped form has to reach the
  # client for Grok's OSC 11 theme read and its OSC 7501 report, and the clipboard
  # survives either way (the live OSC 52 read below). Prefix p is the way back.
  grep -Fc 'set -g allow-passthrough on' "${COMMON_TMUX}" | grep -qx 1
  grep -Fc "bind-key p if-shell -F '#{==:#{allow-passthrough},on}'" "${COMMON_TMUX}" | grep -qx 1
  # Server option at the finest step the stock clock shows; -g leaves the shipped 15.
  grep -Fc 'set -g status-interval 60' "${COMMON_TMUX}" | grep -qx 1
  grep -Fc 'set -g set-titles off' "${COMMON_TMUX}" | grep -qx 1
  # Neither pruning option 3.4 carries can ship here: destroy-unattached on (and
  # exit-unattached) reaps an unattached session, which is the closed-tab rejoin
  # both launchers depend on.
  [ "$(grep -Ec '^[[:space:]]*set[[:space:]].*(destroy-unattached|exit-unattached)' "${COMMON_TMUX}")" = "0" ] || {
    echo "the payload ships a session-pruning option: $(grep -n -E '^[[:space:]]*set[[:space:]].*(destroy-unattached|exit-unattached)' "${COMMON_TMUX}")" >&2
    return 1; }
  grep -Fc "set -g extended-keys on" "${COMMON_TMUX}" | grep -qx 1
  grep -Fc "set -as terminal-features ',*:RGB'" "${COMMON_TMUX}" | grep -qx 1
  grep -Fc "set -as terminal-features 'xterm*:extkeys'" "${COMMON_TMUX}" | grep -qx 1
  grep -Fc 'setw -g mode-keys vi' "${COMMON_TMUX}" | grep -qx 1
  grep -Fc 'history-limit 100000' "${COMMON_TMUX}" | grep -qx 1
  grep -Fc 'set -g focus-events on' "${COMMON_TMUX}" | grep -qx 1
  grep -Fc 'set -s escape-time 10' "${COMMON_TMUX}" | grep -qx 1
  # Left at its default on purpose: options-table.c scopes it to the
  # smallest/manual window-size modes and the shipped default is latest, so all
  # it could do here is the resize behaviour tmux(1) calls poor for shells.
  [ "$(grep -Ec '^[[:space:]]*setw -g aggressive-resize' "${COMMON_TMUX}")" = "0" ] || {
    echo "the payload sets aggressive-resize, which is inert under window-size latest" >&2
    return 1; }
  # The drag release is unbound, not bound to a copy: one line, and no copy
  # command anywhere in the payload (the live table read below is what proves a
  # binding does not survive the unbinds).
  grep -Fc 'MouseDragEnd1Pane' "${COMMON_TMUX}" | grep -qx 1
  [ "$(grep -Ec -- 'send-keys -X copy-|append-selection' "${COMMON_TMUX}")" = "0" ] || {
    echo "the payload binds a tmux copy command: $(grep -n -- 'send-keys -X copy-\|append-selection' "${COMMON_TMUX}")" >&2
    return 1; }
  # The wheel switch: one prefix key hands the pointer to tmux so the wheel walks
  # history, the next hands the click back to the client.
  grep -Fc 'bind-key m set -g mouse' "${COMMON_TMUX}" | grep -qx 1
}

@test "tmux seed: the common payload stays interpolation-clean and only the body seeds it" {
  local f
  # Terraform interpolates ${ and %{ inside templatefile(). The payload file
  # must carry neither, or the seed text mutates at template build time.
  run grep -F '${' "${COMMON_TMUX}"
  [ "${status}" -ne 0 ] || { echo "live interpolation in templates/common/tmux.conf" >&2; return 1; }
  run grep -F '%{' "${COMMON_TMUX}"
  [ "${status}" -ne 0 ] || { echo "live directive in templates/common/tmux.conf" >&2; return 1; }
  grep -Fq '${tmux_conf}' "${LAUNCHERS}"
  assert_contains_file "warning branch" "${LAUNCHERS}" 'carries no evo-t1-coder-stack marker'
  # One seed, one bill: those bytes either left the startup argument or they did not.
  for f in "${WS_STARTUP}" "${DC_STARTUP}"; do
    if grep -Fq 'TMUX_CONF_EOF' "${f}"; then
      echo "${f} seeds ~/.tmux.conf again, so its execve argument still carries them" >&2
      return 1
    fi
  done
}

# --- payload feed byte parity -------------------------------------------------
#
# Both main.tf twins hand the seeded payloads to a boot body, where a quoted
# here-doc writes each one into $HOME, and scripts/lib/config_seed.sh seeds some
# of the same paths straight from the repo bytes. Two writers, one file: the
# here-doc has to land those bytes exactly, so every feed chomps() and the
# template's own line break supplies the written file's single trailing newline.
#
# Most bodies ride the twin's own startup.sh.tftpl. The tmux seed and the two terminal
# launchers do not: they sit in coder_script "terminal_launchers", whose body is the
# shared templates/common/terminal-launchers.sh.tftpl, because the startup argument is
# the one execve that runs out of room and nothing at boot executes either launcher.

# feed_specs - one line per payload that reaches $HOME through a quoted
# here-doc: <main.tf variable> <payload basename> <here-doc tag> <body>. The body
# is `twin` for the twin's own startup.sh.tftpl and `launchers` for the common
# coder_script body, which both twins render from one file.
feed_specs() {
  printf '%s\n' \
    'tmux_conf tmux.conf TMUX_CONF_EOF launchers' \
    'notes_setup notes-setup.sh NOTES_SETUP_EOF twin' \
    'grok_build_terminal grok-build-terminal.sh GROK_BUILD_HELPER launchers' \
    'vscode_terminal_tmux vscode-terminal-tmux.sh TMUX_ATTACH_HELPER launchers' \
    'mcp_cache_proxy mcp-cache-proxy.json MCP_CACHE_PROXY_EOF twin'
}

# feed_src <twin startup> <body> - the template file main.tf renders for one feed.
feed_src() {
  case "${2}" in
    twin) printf '%s\n' "${1}" ;;
    launchers) printf '%s\n' "${REPO_ROOT}/templates/common/terminal-launchers.sh.tftpl" ;;
    *)
      echo "feed_specs: unknown body '${2}'" >&2
      return 1
      ;;
  esac
}

# render_feed <tftpl> <var> <value-file> <out> - the twin as templatefile()
# renders it for one feed: the ${var} line becomes the value's bytes followed by
# the template's own line break, so a value that still carries its trailing
# newline puts a blank line at the end of the here-doc body.
render_feed() {
  local src="$1" var="$2" value="$3" out="$4" ln
  ln=$(grep -nFx -- '${'"${var}"'}' "${src}" | head -1 | cut -d: -f1)
  [ -n "${ln}" ] || {
    echo "no \${${var}} interpolation in ${src}" >&2
    return 1
  }
  {
    head -n $((ln - 1)) "${src}"
    cat "${value}"
    printf '\n'
    tail -n +"$((ln + 1))" "${src}"
  } >"${out}"
}

# feed_rhs <main.tf> <var> - the right-hand side of one feed's assignment.
feed_rhs() {
  awk -v k="$2" '$1 == k {
    sub(/^[[:space:]]*[^=]*=[[:space:]]*/, "")
    print
    exit
  }' "$1"
}

# feed_value <main.tf> <var> <name> <out> - the bytes that twin actually passes
# for the feed, so the parity below follows main.tf: drop the chomp() there and
# the here-doc body it renders stops matching the repo copy.
feed_value() {
  local tf="$1" var="$2" name="$3" out="$4" rhs
  rhs="$(feed_rhs "${tf}" "${var}")"
  [ -n "${rhs}" ] || {
    echo "${tf}: no ${var} assignment" >&2
    return 1
  }
  if [ "${rhs}" = 'chomp(file("${path.module}/'"${name}"'"))' ]; then
    head -c -1 "${REPO_ROOT}/templates/common/${name}" >"${out}"
  else
    cat "${REPO_ROOT}/templates/common/${name}" >"${out}"
  fi
}

# heredoc_body <script> <tag> <out> - the bytes `cat >f <<'TAG' ... TAG` writes,
# carved the way extract_tmux_guard carves its region out of a twin.
heredoc_body() {
  local open="<<'$2'"
  awk -v open="${open}" -v tag="$2" '
    !seen && index($0, open) { seen = 1; next }
    seen && $0 == tag { exit }
    seen { print }
  ' "$1" >"$3"
  [ -s "$3" ] || {
    echo "no here-doc closed by ${2} in $1" >&2
    return 1
  }
}

# twin_name <path> - which twin a template came from, for scratch names and
# failure messages (both twins' startup files share a basename).
twin_name() {
  basename "$(dirname "$1")"
}

@test "payload feeds: both main.tf twins chomp every here-doc payload" {
  local tf var name tag where rhs want
  while read -r var name tag where; do
    want='chomp(file("${path.module}/'"${name}"'"))'
    for tf in "${WS_MAIN}" "${DC_MAIN}"; do
      # Exact match on the right-hand side: a feed that lost chomp(), grew a
      # second one, or reads a path nobody stages all fail here.
      rhs="$(feed_rhs "${tf}" "${var}")"
      [ "${rhs}" = "${want}" ] || {
        echo "${tf}: ${var} = ${rhs}, want ${want}" >&2
        return 1; }
    done
  done < <(feed_specs)
}

@test "payload feeds: the here-doc writes the repo bytes with one trailing newline" {
  local mains=("${WS_MAIN}" "${DC_MAIN}")
  local starts=("${WS_STARTUP}" "${DC_STARTUP}")
  local i twin var name tag where payload value rendered body src
  while read -r var name tag where; do
    payload="${REPO_ROOT}/templates/common/${name}"
    [ -f "${payload}" ] || { echo "payload missing: ${payload}" >&2; return 1; }
    # The parity claim is chomped payload plus the template's line break, and it
    # only lands the repo bytes while the repo copy ends on exactly one newline.
    [ "$(tail -c 1 "${payload}" | od -An -c | tr -d ' ')" = '\n' ] || {
      echo "${payload} does not end on a newline" >&2
      return 1; }
    [ "$(tail -c 2 "${payload}" | od -An -c | tr -d ' ')" != '\n\n' ] || {
      echo "${payload} ends on a blank line" >&2
      return 1; }
    # Each twin's script is rendered by its own main.tf: a twin that feeds
    # differently from its sibling seeds a different terminal for one hosting
    # mode, and one that stopped chomping lands the blank line here.
    for i in 0 1; do
      twin="$(twin_name "${starts[$i]}")"
      value="${BATS_TEST_TMPDIR}/${twin}-${var}.value"
      rendered="${BATS_TEST_TMPDIR}/${twin}-${var}.sh"
      body="${BATS_TEST_TMPDIR}/${twin}-${var}.body"
      feed_value "${mains[$i]}" "${var}" "${name}" "${value}"
      src="$(feed_src "${starts[$i]}" "${where}")"
      render_feed "${src}" "${var}" "${value}" "${rendered}"
      heredoc_body "${rendered}" "${tag}" "${body}"
      cmp -s "${body}" "${payload}" || {
        {
          echo "${twin} writes bytes that stray from ${payload}"
          echo "-- written tail --"
          tail -c 24 "${body}" | od -An -c
          echo "-- payload tail --"
          tail -c 24 "${payload}" | od -An -c
        } >&2
        return 1; }
    done
  done < <(feed_specs)
}

@test "payload feeds: an un-chomped feed would leave a blank line at EOF" {
  local f twin var name tag where payload rendered body src
  while read -r var name tag where; do
    payload="${REPO_ROOT}/templates/common/${name}"
    [ -f "${payload}" ] || { echo "payload missing: ${payload}" >&2; return 1; }
    for f in "${WS_STARTUP}" "${DC_STARTUP}"; do
      twin="$(twin_name "${f}")"
      rendered="${BATS_TEST_TMPDIR}/${twin}-${var}-raw.sh"
      body="${BATS_TEST_TMPDIR}/${twin}-${var}-raw.body"
      src="$(feed_src "${f}" "${where}")"
      render_feed "${src}" "${var}" "${payload}" "${rendered}"
      heredoc_body "${rendered}" "${tag}" "${body}"
      # The shape the twins shipped with before every feed chomped: the payload's
      # own newline plus the template's line break. Pinning it is what lets the
      # parity test above actually fail.
      [ "$(tail -c 2 "${body}" | od -An -c | tr -d ' ')" = '\n\n' ] || {
        echo "${twin} ${var}: an un-chomped body does not end on a blank line" >&2
        return 1; }
      ! cmp -s "${body}" "${payload}" || {
        echo "${twin} ${var}: an un-chomped feed still matches the repo bytes" >&2
        return 1; }
    done
  done < <(feed_specs)
}

@test "tmux seed: a fresh HOME receives the fidelity config verbatim" {
  local script="${BATS_TEST_TMPDIR}/seed.sh" home="${BATS_TEST_TMPDIR}/home"
  runnable_tmux_seed "${script}"
  mkdir -p "${home}"
  run env HOME="${home}" bash "${script}"
  [ "${status}" -eq 0 ]
  assert_contains_file "the client keeps the click" "${home}/.tmux.conf" '^set -g mouse off$'
  assert_contains_file "OSC 52 clipboard" "${home}/.tmux.conf" '^set -g set-clipboard on$'
  assert_contains_file "passthrough ships on" "${home}/.tmux.conf" '^set -g allow-passthrough on$'
  assert_contains_file "per-window passthrough switch" "${home}/.tmux.conf" '^bind-key p if-shell'
  assert_contains_file "status timer at the clock step" "${home}/.tmux.conf" '^set -g status-interval 60$'
  assert_contains_file "no client title churn" "${home}/.tmux.conf" '^set -g set-titles off$'
  assert_contains_file "extended keys" "${home}/.tmux.conf" '^set -g extended-keys on$'
  assert_contains_file "truecolor survives the multiplexer" "${home}/.tmux.conf" "^set -as terminal-features '\\,\\*:RGB'\$"
  assert_contains_file "extkeys for Shift+Enter" "${home}/.tmux.conf" "^set -as terminal-features 'xterm\\*:extkeys'\$"
  assert_contains_file "vi copy-mode" "${home}/.tmux.conf" '^setw -g mode-keys vi$'
  assert_contains_file "copy-mode still clears a selection" "${home}/.tmux.conf" 'Escape send-keys -X clear-selection'
  # Every route text used to take through a tmux buffer is an unbind, and no
  # copy or paste binding is left beside them.
  local key
  for key in Enter C-j y D A DoubleClick1Pane TripleClick1Pane MouseDrag1Pane MouseDragEnd1Pane; do
    assert_contains_file "copy-mode ${key} unbound" "${home}/.tmux.conf" \
      "^unbind-key -T copy-mode-vi ${key}\$"
  done
  assert_contains_file "prefix paste unbound" "${home}/.tmux.conf" "^unbind-key -T prefix '\\]'\$"
  assert_contains_file "buffer picker unbound" "${home}/.tmux.conf" '^unbind-key -T prefix =$'
  assert_contains_file "middle-click paste unbound" "${home}/.tmux.conf" '^unbind-key -T root MouseDown2Pane$'
  assert_not_match "no tmux copy command shipped" 'send-keys -X copy-' "$(cat "${home}/.tmux.conf")"
  assert_contains_file "wheel switch" "${home}/.tmux.conf" '^bind-key m set -g mouse'
  assert_contains_file "deeper history" "${home}/.tmux.conf" '^set -g history-limit 100000$'
  assert_contains_file "per-client focus" "${home}/.tmux.conf" '^set -g focus-events on$'
  assert_contains_file "key latency stays low" "${home}/.tmux.conf" '^set -s escape-time 10$'
  assert_contains_file "marker line shipped" "${home}/.tmux.conf" 'managed-by: evo-t1-coder-stack'
}

@test "tmux seed: a marker-free tmux.conf is user-owned and survives" {
  local script="${BATS_TEST_TMPDIR}/seed.sh" home="${BATS_TEST_TMPDIR}/home"
  runnable_tmux_seed "${script}"
  mkdir -p "${home}"
  # The operator's own file asks for the pointer tmux no longer takes, so the
  # stack default below is the value that proves a reseed happened.
  printf 'set -g mouse on\nset -g scrollback 200\n' >"${home}/.tmux.conf"
  run env HOME="${home}" bash "${script}"
  [ "${status}" -eq 0 ]
  # Left alone means byte-identical, and the operator is told why.
  assert_contains_file "user file untouched" "${home}/.tmux.conf" '^set -g mouse on$'
  assert_not_match "no reseed" 'set -g mouse off' "$(cat "${home}/.tmux.conf")"
  assert_match "warning names the marker" 'evo-t1-coder-stack marker' "${output}"
}

@test "tmux seed: a marked file is rewritten to the stack defaults" {
  local script="${BATS_TEST_TMPDIR}/seed.sh" home="${BATS_TEST_TMPDIR}/home"
  runnable_tmux_seed "${script}"
  mkdir -p "${home}"
  printf '# managed-by: evo-t1-coder-stack -- stale\nset -g mouse on\n' >"${home}/.tmux.conf"
  run env HOME="${home}" bash "${script}"
  [ "${status}" -eq 0 ]
  assert_contains_file "reseeded" "${home}/.tmux.conf" '^set -g mouse off$'
  assert_not_match "stale line gone" 'set -g mouse on' "$(cat "${home}/.tmux.conf")"
}

# Scratch tmux server for the live read-back test below; the file teardown
# reaps it when an assertion fails mid-test. TMUX_TMPDIR keeps the socket inside
# the per-test scratch tree, and the file itself comes off with the server
# because tmux leaves the socket behind after a clean shutdown.
SCRATCH_TMUX_SOCKET=""
SCRATCH_TMUX_TMPDIR=""

scratch_tmux_reap() {
  [ -n "${SCRATCH_TMUX_SOCKET}" ] || return 0
  local sock="${SCRATCH_TMUX_TMPDIR}/tmux-$(id -u)/${SCRATCH_TMUX_SOCKET}"
  tmux -L "${SCRATCH_TMUX_SOCKET}" kill-server >/dev/null 2>&1 || true
  [ -S "${sock}" ] && rm -f "${sock}"
  SCRATCH_TMUX_SOCKET=""
}

teardown() {
  scratch_tmux_reap
  attach_reap
}

@test "tmux seed: a live server holds the options grok doctor inspects" {
  command -v tmux >/dev/null 2>&1 || skip "tmux not on PATH (the golden image ships it)"
  local conf="${BATS_TEST_TMPDIR}/tmux.conf"
  cp "${COMMON_TMUX}" "${conf}"
  SCRATCH_TMUX_TMPDIR="${BATS_TEST_TMPDIR}"
  SCRATCH_TMUX_SOCKET="bats-tmux-fid-$$-${BATS_TEST_NUMBER}"
  export TMUX_TMPDIR="${SCRATCH_TMUX_TMPDIR}"
  run tmux -L "${SCRATCH_TMUX_SOCKET}" -f "${conf}" new-session -d -s fid -x 80 -y 24 'sleep 30'
  [ "${status}" -eq 0 ] || skip "cannot start a scratch tmux server: ${output}"
  # tmux only warns about an unknown option name and starts anyway, so a typo
  # is visible only in what the server ends up holding.
  run tmux -L "${SCRATCH_TMUX_SOCKET}" show-options -g mouse
  [ "${output}" = "mouse off" ]
  run tmux -L "${SCRATCH_TMUX_SOCKET}" show-options -g set-clipboard
  [ "${output}" = "set-clipboard on" ]
  run tmux -L "${SCRATCH_TMUX_SOCKET}" show-options -g focus-events
  [ "${output}" = "focus-events on" ]
  # Not a doctor option either: the seed's whole claim about sizing is that it
  # leaves this one alone, so the running server has to agree.
  run tmux -L "${SCRATCH_TMUX_SOCKET}" show-options -gw aggressive-resize
  [ "${output}" != "aggressive-resize on" ] || {
    echo "aggressive-resize came up on: inert under window-size latest, and tmux(1) calls it poor for shells" >&2
    return 1; }
  run tmux -L "${SCRATCH_TMUX_SOCKET}" show-options -wg allow-passthrough
  [ "${output}" = "allow-passthrough on" ] || {
    echo "passthrough is not on, so a DCS-wrapped OSC 11 read or an OSC 7501 report never reaches the client: ${output}" >&2
    return 1; }
  # Both of these are per-tick work the server does for every attached client, and
  # both are easy to ship into the wrong table: status-interval written -s is
  # dropped at config load and leaves the stock 15, and set-titles reads back -g.
  run tmux -L "${SCRATCH_TMUX_SOCKET}" show-options -g status-interval
  [ "${output}" = "status-interval 60" ] || {
    echo "status-interval did not take as a server option: ${output}" >&2
    return 1; }
  run tmux -L "${SCRATCH_TMUX_SOCKET}" show-options -g set-titles
  [ "${output}" = "set-titles off" ]
  # The one option that must stay at its default: a pruned session is the closed
  # tab's work gone, and the next tab has nothing to rejoin.
  run tmux -L "${SCRATCH_TMUX_SOCKET}" show-options -g destroy-unattached
  [ "${output}" = "destroy-unattached off" ] || {
    echo "destroy-unattached is not off: ${output}" >&2
    return 1; }
  run tmux -L "${SCRATCH_TMUX_SOCKET}" show-options -wg extended-keys
  [ "${output}" = "extended-keys on" ]
  run tmux -L "${SCRATCH_TMUX_SOCKET}" show-options -s terminal-features
  [[ "${output}" == *"*:RGB"* ]] || {
    echo "terminal-features carries no RGB entry: ${output}" >&2
    return 1
  }
  [[ "${output}" == *"xterm*:extkeys"* ]] || {
    echo "terminal-features carries no extkeys entry: ${output}" >&2
    return 1
  }
  # Not a doctor option, but the same proof shape: tmux 3.4 ships this at 500
  # and only accepts it as a server option, so a wrong scope or a typo leaves
  # the 500 in place and reads back wrong here.
  run tmux -L "${SCRATCH_TMUX_SOCKET}" show-options -s escape-time
  [ "${output}" = "escape-time 10" ]
  scratch_tmux_reap
}

@test "terminal keys: both settings twins carry the fidelity keys" {
  local f
  for f in "${WS_SETTINGS}" "${DC_SETTINGS}"; do
    # Browser-side memory: VS Code preallocates the xterm.js buffer from
    # scrollback, so the seed keeps it shallow and tmux history is the depth.
    assert_contains_file "bounded scrollback" "${f}" '"terminal.integrated.scrollback": 2000'
    assert_contains_file "steady cursor (no blink repaints)" "${f}" '"terminal.integrated.cursorBlinking": false'
    assert_contains_file "copy on select" "${f}" '"terminal.integrated.copyOnSelection": true'
    assert_contains_file "right-click copies" "${f}" '"terminal.integrated.rightClickBehavior": "copyPaste"'
    # The code-server registry defaults this to "default", which pastes on Linux
    # only; "paste" is the value that makes the middle click work everywhere.
    assert_contains_file "middle-click pastes" "${f}" '"terminal.integrated.middleClickBehavior": "paste"'
  done
}

@test "tmux seed: the payload tells the operator the client owns the click" {
  # Measured on the shipped tmux 3.4: an attach with `mouse on` writes
  # ESC[?1000h, ESC[?1002h and ESC[?1006h to the outer terminal and an attach
  # with it off writes none of them, so with the option off tmux never sees a
  # button and the client keeps the highlight-copy, the right-click paste and the
  # middle-click paste. ESC[?1049h goes out either way -- tmux paints in the
  # alternate screen -- which is why the payload names Prefix-[ and Prefix m
  # rather than promising a wheel over a pane.
  assert_contains_file "the client keeps the buttons" "${COMMON_TMUX}" '^set -g mouse off$'
  assert_contains_file "the measured mouse-on sentence" "${COMMON_TMUX}" 'mouse on'
  assert_contains_file "the wheel escape hatch" "${COMMON_TMUX}" 'Prefix m'
  assert_contains_file "the history route" "${COMMON_TMUX}" 'Prefix-\['
  assert_contains_file "the client holds no scrollback" "${COMMON_TMUX}" 'alternate screen'
  assert_contains_file "the buttons tmux asks for when on" "${COMMON_TMUX}" 'ESC\[\?1000h'
  assert_contains_file "the drag report" "${COMMON_TMUX}" 'ESC\[\?1002h'
  assert_contains_file "the SGR mouse report" "${COMMON_TMUX}" 'ESC\[\?1006h'
  assert_contains_file "the alternate screen report" "${COMMON_TMUX}" 'ESC\[\?1049h'
  # The one copy route left is the app's own, and set-clipboard alone carries it:
  # the payload has to say so, because that measurement is what keeps the copy out
  # of passthrough's way now that passthrough ships on for the wrapped kinds.
  assert_contains_file "an app still copies over OSC 52" "${COMMON_TMUX}" 'OSC 52'
  assert_contains_file "the clipboard route stays on" "${COMMON_TMUX}" 'set-clipboard on'
  assert_contains_file "passthrough ships on" "${COMMON_TMUX}" 'ships on here'
  assert_contains_file "the passthrough switch is Prefix p" "${COMMON_TMUX}" 'Prefix p'
  assert_contains_file "what passthrough carries" "${COMMON_TMUX}" 'DCS-wrapped'
  # The retired browser-copy claims stay out of the file an operator reads: tmux
  # binds no copy any more, so the payload must not teach a tmux-side copy route.
  local retired
  for retired in 'Shift and drag' 'copy-selection-and-cancel' 'begin-selection' \
    'navigator\.clipboard\.writeText' 'vscode#318254'; do
    if grep -Eq -- "${retired}" "${COMMON_TMUX}"; then
      echo "the payload again teaches a retired copy route: ${retired}" >&2
      return 1
    fi
  done
}

# boot_scratch <socket> <session> - a scratch server on the shipped payload.
boot_scratch() {
  local sock="$1" sess="$2" conf
  conf="${BATS_TEST_TMPDIR}/scratch-${sess}.conf"
  cp "${COMMON_TMUX}" "${conf}"
  SCRATCH_TMUX_TMPDIR="${BATS_TEST_TMPDIR}"
  SCRATCH_TMUX_SOCKET="${sock}"
  export TMUX_TMPDIR="${SCRATCH_TMUX_TMPDIR}"
  run tmux -L "${sock}" -f "${conf}" new-session -d -s "${sess}" -x 80 -y 24 'sleep 30'
  [ "${status}" -eq 0 ] || skip "cannot start a scratch tmux server: ${output}"
}

@test "tmux seed: a live server leaves no tmux copy route and binds the wheel switch" {
  command -v tmux >/dev/null 2>&1 || skip "tmux not on PATH (the golden image ships it)"
  boot_scratch "bats-keys-$$-${BATS_TEST_NUMBER}" keys
  local sock="${SCRATCH_TMUX_SOCKET}" key
  # list-keys repeats the table name on every line, so a pattern has to name the
  # command a binding runs, never a bare word the table itself contains.
  run tmux -L "${sock}" list-keys -T copy-mode-vi
  [[ "${output}" == *"clear-selection"* ]] || {
    echo "vi copy-mode cannot clear a selection: ${output}" >&2; return 1; }
  for key in MouseDrag1Pane MouseDragEnd1Pane DoubleClick1Pane TripleClick1Pane; do
    [[ "${output}" != *"${key}"* ]] || {
      echo "copy-mode-vi still binds ${key}: ${output}" >&2; return 1; }
  done
  if printf '%s\n' "${output}" | grep -Eq -- 'send-keys -X copy-|append-selection'; then
    {
      echo "a tmux copy command survives in copy-mode-vi:"
      printf '%s\n' "${output}" |
        grep -E -- 'send-keys -X copy-|append-selection' | sed 's/^/  /'
    } >&2
    return 1
  fi
  run tmux -L "${sock}" list-keys -T prefix
  # The pane menu still spells set-buffer and the buffer list still spells
  # list-buffers, so match the two commands the payload unbinds, not "buffer".
  if printf '%s\n' "${output}" | grep -Eq -- 'paste-buffer|choose-buffer'; then
    {
      echo "a tmux paste route survives in the prefix table:"
      printf '%s\n' "${output}" |
        grep -oE -- '[a-z-]*(paste-buffer|choose-buffer)[^ ]*' | sort -u | sed 's/^/  /'
    } >&2
    return 1
  fi
  # list-keys echoes the bound command back with `set` folded to its long name,
  # so match the option it flips rather than the spelling in the payload.
  [[ "${output}" == *"set -g mouse"* || "${output}" == *"set-option -g mouse"* ]] || {
    echo "Prefix m is not bound to the mouse switch: ${output}" >&2; return 1; }
  run tmux -L "${sock}" list-keys -T root
  [[ "${output}" != *"MouseDown2Pane"* ]] || {
    echo "the middle click still pastes a tmux buffer: ${output}" >&2; return 1; }
  run tmux -L "${sock}" show-options -g mouse
  [ "${output}" = "mouse off" ] || {
    echo "tmux took the pointer away from the client: ${output}" >&2; return 1; }
  run tmux -L "${sock}" show-options -g history-limit
  [ "${output}" = "history-limit 100000" ] || {
    echo "history-limit reads ${output}" >&2; return 1; }
  scratch_tmux_reap
}

@test "tmux seed: a live server sources the payload with no complaint" {
  command -v tmux >/dev/null 2>&1 || skip "tmux not on PATH (the golden image ships it)"
  boot_scratch "bats-parse-$$-${BATS_TEST_NUMBER}" parse
  # tmux only warns and carries on when it rejects a line, and booting with -f
  # hides even that. Sourcing the payload is what surfaces a bad option or flag,
  # which is how a bind-key with a flag tmux 3.4 does not know once vanished.
  run tmux -L "${SCRATCH_TMUX_SOCKET}" source-file "${COMMON_TMUX}"
  [ "${status}" -eq 0 ] || {
    echo "tmux rejected the payload: ${output}" >&2; return 1; }
  [[ "${output}" != *"unknown"* && "${output}" != *"invalid"* ]] || {
    echo "tmux complained while sourcing: ${output}" >&2; return 1; }
  # The seed runs on every boot, so a second source has to stay silent too:
  # unbind-key on a key tmux never bound is not an error on 3.4.
  run tmux -L "${SCRATCH_TMUX_SOCKET}" source-file "${COMMON_TMUX}"
  [ "${status}" -eq 0 ] || {
    echo "tmux rejected the payload on the second source: ${output}" >&2; return 1; }
  [[ -z "${output}" ]] || {
    echo "re-sourcing the payload complained: ${output}" >&2; return 1; }
  scratch_tmux_reap
}

@test "tmux seed: the bound mouse switch really flips the option" {
  command -v tmux >/dev/null 2>&1 || skip "tmux not on PATH (the golden image ships it)"
  boot_scratch "bats-switch-$$-${BATS_TEST_NUMBER}" switch
  local sock="${SCRATCH_TMUX_SOCKET}" bound cmd
  # The payload starts with the pointer on the client's side: one press hands the
  # wheel to tmux, the next hands the click back.
  run tmux -L "${sock}" show-options -g mouse
  [ "${output}" = "mouse off" ]
  # Run the bound command verbatim rather than a copy of it: list-keys is what a
  # pressed Prefix m hands to the command parser.
  bound="$(tmux -L "${sock}" list-keys -T prefix | sed -n 's/^[[:space:]]*bind-key[[:space:]]*-T prefix[[:space:]]*m[[:space:]]\{1,\}//p' | head -1)"
  [[ "${bound}" == *"set -g mouse"* || "${bound}" == *"set-option -g mouse"* ]] || {
    echo "Prefix m is bound to: ${bound}" >&2; return 1; }
  cmd="${BATS_TEST_TMPDIR}/bound-mouse.conf"
  # list-keys quotes the sub-command separator for the command prompt, where a
  # shell has already eaten one level of escaping; in a config file the escaped
  # form is one argument to the first command. Undo it so the line the binding
  # stores runs exactly as a pressed Prefix m runs it.
  printf '%s\n' "${bound//\\;/;}" >"${cmd}"
  run tmux -L "${sock}" source-file "${cmd}"
  [ "${status}" -eq 0 ] || {
    echo "the bound command failed to run: ${output}" >&2; return 1; }
  run tmux -L "${sock}" show-options -g mouse
  [ "${output}" = "mouse on" ] || {
    echo "the bound command left the option at: ${output}" >&2; return 1; }
  run tmux -L "${sock}" source-file "${cmd}"
  run tmux -L "${sock}" show-options -g mouse
  [ "${output}" = "mouse off" ] || {
    echo "the second run left the option at: ${output}" >&2; return 1; }
  scratch_tmux_reap
}

@test "tmux seed: a live server ships passthrough on and carries the window switch" {
  command -v tmux >/dev/null 2>&1 || skip "tmux not on PATH (the golden image ships it)"
  boot_scratch "bats-pt-$$-${BATS_TEST_NUMBER}" pt
  local sock="${SCRATCH_TMUX_SOCKET}" bound
  # The payload sets the option at server scope, which an untouched window carries
  # no local copy of, so the value reads -wg and only a pressed switch writes one.
  run tmux -L "${sock}" show-options -wg allow-passthrough
  [ "${output}" = "allow-passthrough on" ] || {
    echo "the payload did not ship passthrough on: ${output}" >&2; return 1; }
  # The route back has to be the line the payload binds, with both branches present:
  # a bind-key that tmux refuses to parse leaves the option stuck at off. A press
  # needs a tty for its client, which a sandboxed run has none of, so this reads the
  # table the running server built from the line.
  bound="$(tmux -L "${sock}" list-keys -T prefix | sed -n 's/^[[:space:]]*bind-key[[:space:]]*-T prefix[[:space:]]*p[[:space:]]\{1,\}//p' | head -1)"
  [[ "${bound}" == *"if-shell"* && "${bound}" == *"setw allow-passthrough off"* \
    && "${bound}" == *"setw allow-passthrough on"* ]] || {
    echo "Prefix p is bound to: ${bound}" >&2; return 1; }
  # And the switch is the only writer: the window inherits the on global rather than
  # carrying a value of its own out of the payload.
  run tmux -L "${sock}" show-options -t pt:0 -w allow-passthrough
  [ -z "${output}" ] || {
    echo "the window came up with its own passthrough value: ${output}" >&2; return 1; }
  scratch_tmux_reap
}

# The attach helper (the default "tmux" terminal profile) starts its own
# server on the default socket, so these tests isolate it by pointing
# TMUX_TMPDIR into the per-test scratch tree and clear TMUX, which would
# otherwise pin every tmux call to whoever's session the runner sits in.
# Cleanup starts with the server kill; killing the backgrounded job pids is
# unsafe under coverage instrumentation, where those pids may already refer to
# unrelated recycled processes, so the one sweep teardown adds matches a server
# by the scratch cwd in its own argv (see attach_reap).
ATTACH_TMPDIR=""
ATTACH_CWD=""

attach_reap() {
  [ -n "${ATTACH_TMPDIR}" ] || return 0
  # timeout(1) on the kill, not around it: a server caught in the session
  # teardown race answers no more commands, and an unbounded kill-server there
  # is what left bats alive for minutes after the last ok. The argv sweep below
  # is what actually reaps a server that will not answer.
  timeout -k 2 10 env -u TMUX TMUX_TMPDIR="${ATTACH_TMPDIR}" tmux kill-server >/dev/null 2>&1 || true
  # The server kill is not always the last word: a server bootstrapped by a
  # tab can still be coming up, and a server left alive keeps its tab client
  # attached, which holds the runner's output open and hangs bats after the
  # last ok. That server carries this test's own scratch cwd in its argv (the
  # -c of the create that started it), so the sweep can only ever reach a
  # server this test brought up.
  if [ -n "${ATTACH_CWD}" ]; then
    # Both patterns carry this test's own folder hash, which is the cksum of
    # this test's scratch cwd. The create's argv holds the cwd anyway; the
    # tab's attach does not, so it has to be matched by the session name, and
    # matching the bare `vscode-proj-` stem instead was a cross-run collision:
    # Bazel runs six copies of this file at once, and each copy's teardown
    # SIGKILLed the other five's tab clients mid-attach, which their helpers
    # read as a lost rejoin and answered by raising yet another session.
    # Killing a tmux client only ever ends that tab, never a pane, which is
    # what makes a sweep like this safe to run at all.
    local stem
    stem=$(printf '%s' "${ATTACH_CWD}" | cksum 2>/dev/null | awk '{print substr($1, 1, 6)}')
    if [ -n "${stem}" ]; then
      pkill -9 -f "vscode-proj-${stem}.*-c ${ATTACH_CWD}" >/dev/null 2>&1 || true
      pkill -9 -f "attach-session -t =vscode-proj-${stem}" >/dev/null 2>&1 || true
    fi
  fi
  ATTACH_TMPDIR=""
  ATTACH_CWD=""
}

# run_attach_helper <tmpdir> <cwd> — background the payload under a pty, the
# same shape VS Code uses (bash -lc exec helper), script supplying the tty.
run_attach_helper() {
  local tmpdir="$1" cwd="$2" helper
  helper="${REPO_ROOT}/templates/common/vscode-terminal-tmux.sh"
  # EVO_TAB_X=1 runs each tab under `bash -x` with its trace in the test's
  # tmpdir, and the rejoin assertions below dump those traces when they fail.
  # It costs nothing when unset, and it is the only thing that ever told an
  # operator which branch the helper took: a lost rejoin looks identical from
  # the outside whether the scan misread the server, a control call failed, or
  # something SIGKILLed the client halfway through the attach.
  local xflag="" tablog="/dev/null"
  if [ -n "${EVO_TAB_X:-}" ]; then
    xflag="-x "
    TAB_LOG_N=$((${TAB_LOG_N:-0} + 1))
    tablog="${tmpdir}/tablog.${TAB_LOG_N}"
  fi
  ATTACH_TMPDIR="${tmpdir}"
  ATTACH_CWD="${cwd}"
  # setsid --fork puts the tab in its own session, reparented to init: it is
  # then neither a job the runner waits on nor a holder of the runner's
  # output pipe, which is how a tab that outlived its test used to stall bats
  # after the last ok.
  #
  # That is not enough on its own. bats reads this test's output from a pipe,
  # and every descriptor above 0-2 is inherited across the exec, so a tab that
  # lives on while its tmux client is stuck keeps the write end of that pipe
  # open and bats waits forever -- it prints the last ok and never exits, which
  # is how this suite outlived the 300s test timeout under parallel runs.
  # Redirecting 0-2 (below) does not touch the pipe; closing the descriptors
  # above it does, and leaves a wedged tab as the orphan it should have been.
  # bash, unlike sh, treats closing an unopened descriptor as harmless, and
  # this runs in the bats shell, so the loop cannot abort the exec.
  (
    local fd
    for fd in $(seq 3 64); do
      # shellcheck disable=SC2294
      eval "exec ${fd}>&-" 2>/dev/null
    done
    exec setsid --fork env -u TMUX -C "${cwd}" TERM=xterm-256color TMUX_TMPDIR="${tmpdir}" \
      script -qec "bash ${xflag}'${helper}'" "${tablog}" >/dev/null 2>&1
  )
}

# dump_tablogs <tmpdir> - print what each tab's helper decided, when the traces
# were asked for (EVO_TAB_X=1) and an assertion is about to fail anyway.
dump_tablogs() {
  local tl
  for tl in "${1}"/tablog.*; do
    [ -f "${tl}" ] || continue
    echo "--- $(basename "${tl}") ---"
    grep -E 'scan=|scan_ok|existing=|name=|tmux_q|new-session|attach-session|has-session|Killed|error' "${tl}" 2>/dev/null | tail -30
  done
}

# attach_wait <tmpdir> <want-sessions|-> <want-clients> - poll until the server
# reports both counts (pass "-" for a count that is the thing under test) or the
# budget runs out.
# A server caught in the session teardown race stops answering any command, so
# the budget here is a wall-clock deadline with a per-call timeout and a bail
# once the server has really gone quiet: a stalled server is a failed test, not
# a slow one, and an unbounded poll is how this suite once sat past the 300s
# test timeout waiting on a server that was never going to answer.
#
# A slow server is a retry and a dead one is a verdict, and the two used to be
# the same thing here: an empty read counted as a miss whether tmux had refused
# the connection or `timeout` had given up on it, so six suites running at once
# on one CPU could bail out early, and the caller would then reopen a tab
# against a session it only thought was free. Hence the 124 test and the longer
# per-call budget.
attach_wait() {
  local tmpdir="$1" want_sessions="$2" want_clients="$3"
  local deadline=$((SECONDS + 60)) misses=0 s c rs rc
  while [ "${SECONDS}" -lt "${deadline}" ]; do
    s=$(timeout -k 2 10 env -u TMUX TMUX_TMPDIR="${tmpdir}" tmux list-sessions 2>/dev/null) && rs=0 || rs="${?}"
    c=$(timeout -k 2 10 env -u TMUX TMUX_TMPDIR="${tmpdir}" tmux list-clients 2>/dev/null) && rc=0 || rc="${?}"
    if [ "${rs}" != 0 ] && [ "${rs}" != 124 ] &&
      [ "${rc}" != 0 ] && [ "${rc}" != 124 ]; then
      misses=$((misses + 1))
      [ "${misses}" -ge 5 ] && return 1
    else
      misses=0
      {
        [ "${want_sessions}" = "-" ] ||
          [ "$(printf '%s\n' "${s}" | grep -c .)" = "${want_sessions}" ]
      } &&
        [ "$(printf '%s\n' "${c}" | grep -c .)" = "${want_clients}" ] &&
        return 0
    fi
    sleep 0.25
  done
  return 1
}

# attach_wait_clients <tmpdir> <want-clients> - poll on the client count alone,
# for the case where the session count is the thing under test.
attach_wait_clients() {
  attach_wait "$1" "-" "$2"
}

@test "attach helper: concurrent tabs own one session each, a closed tab rejoins" {
  command -v tmux >/dev/null 2>&1 || skip "tmux not on PATH (the golden image ships it)"
  command -v script >/dev/null 2>&1 || skip "script(1) not on PATH"
  env -C / true 2>/dev/null || skip "env lacks -C"
  local helper="${REPO_ROOT}/templates/common/vscode-terminal-tmux.sh"
  [ -f "${helper}" ] || skip "attach payload missing"
  local work="${BATS_TEST_TMPDIR}/proj"
  mkdir -p "${work}"
  ATTACH_TMPDIR="${BATS_TEST_TMPDIR}/tmux-sockets"
  mkdir -p "${ATTACH_TMPDIR}"
  local names i
  TXA() { timeout -k 2 10 env -u TMUX TMUX_TMPDIR="${ATTACH_TMPDIR}" tmux "$@"; }

  # Bring the server up here rather than letting the first tab do it. The tab
  # that bootstraps the server is the one case where tmux 3.4 can take the
  # session down with the tab (see the note in the payload), so asserting a
  # rejoin against that session is a coin flip under instrumentation. The
  # warm-up stays for the whole test to keep the server out of exit-empty, and
  # its name carries the stem so the teardown sweep still recognises the
  # server it forked, while the helper's own folder-prefix scan skips it.
  TXA new-session -d -s vscode-proj-warmup -c "${work}" >/dev/null 2>&1
  attach_wait "${ATTACH_TMPDIR}" 1 0 || {
    echo "the scratch server never came up" >&2; return 1; }

  run_attach_helper "${ATTACH_TMPDIR}" "${work}"
  attach_wait "${ATTACH_TMPDIR}" 2 1 || {
    echo "the first terminal never brought up a session" >&2; return 1; }

  # A second terminal beside a live one must not mirror it.
  run_attach_helper "${ATTACH_TMPDIR}" "${work}"
  attach_wait "${ATTACH_TMPDIR}" 3 2 || {
    echo "the second terminal mirrored the first instead of taking its own session" >&2; return 1; }
  names=$(TXA list-sessions -F '#{session_name}' | grep '^vscode-proj-' | grep -vx 'vscode-proj-warmup' | sort)
  [[ "${names}" == vscode-proj-* ]] || {
    echo "session names stray from the folder stem: ${names}" >&2; return 1; }
  # list-sessions is creation order and the sort puts the base name (the
  # folder cksum) before any numbered sibling, so the first line is the base.
  local base n
  base=$(printf '%s\n' "${names}" | head -n 1)
  for n in ${names}; do
    [[ "${n}" == "${base}" || "${n}" == "${base}"-[0-9]* ]] || {
      echo "session ${n} is not the base ${base} or a numbered sibling" >&2; return 1; }
  done
  [ "$(TXA list-sessions -F '#{session_attached} #{session_name}' | grep ' vscode-proj-' | grep -v ' vscode-proj-warmup' | awk '{print $1}' | sort -u | tr -d '\n')" = "1" ] || {
    echo "a session carries two clients (a mirror): $(TXA list-sessions)" >&2; return 1; }

  # Closing a tab leaves its session unattached; the next terminal walks back
  # into it (no new session is born, the client count returns to two). The
  # tab closes through the server rather than by killing the pty wrapper's
  # pid: under coverage instrumentation the job pid is not the client
  # process, and killing the wrong recycled pid is how this test once wiped
  # its own scratch server.
  TXA detach-client -s "${base}" || {
    echo "the scratch server would not close the tab" >&2; return 1; }
  attach_wait_clients "${ATTACH_TMPDIR}" 1 || {
    {
      echo "the closed tab left the wrong client count, so the reopen below"
      echo "would be scanning a folder whose sessions are all still watched:"
      TXA list-sessions -F '  #{session_attached} #{session_name}'
    } >&2
    return 1; }
  # tmux 3.4 sometimes takes a session down with the client that was its last,
  # which is the loss the payload absorbs rather than handing the operator a
  # dead tab, so the surviving count here is the folder's pair or, when the
  # race was lost, the sibling alone.
  local live
  live=$(TXA list-sessions 2>/dev/null | wc -l)
  [ "${live}" = "3" ] || [ "${live}" = "2" ] || {
    echo "unexpected session count after the close: ${live}" >&2; return 1; }

  run_attach_helper "${ATTACH_TMPDIR}" "${work}"
  if [ "${live}" = "3" ] &&
    ! attach_wait "${ATTACH_TMPDIR}" 3 2; then
    {
      echo "reopening did not rejoin the detached session"
      TXA list-sessions 2>&1 | sed 's/^/  session: /'
      TXA list-clients -F 'client: #{session_name} #{window_name}' 2>&1 | sed 's/^/  /'
      TXA list-panes -a -F 'pane: #{session_name} dead=#{pane_dead}#{pane_dead_status} cmd=#{pane_current_command}' 2>&1 | sed 's/^/  /'
      dump_tablogs "${ATTACH_TMPDIR}"
    } >&2
    return 1
  elif [ "${live}" = "2" ] &&
    ! attach_wait_clients "${ATTACH_TMPDIR}" 2; then
    {
      echo "the reopen left the tab without a terminal of its own"
      TXA list-sessions 2>&1 | sed 's/^/  session: /'
      TXA list-clients -F 'client: #{session_name}' 2>&1 | sed 's/^/  /'
    } >&2
    return 1
  fi
  # Whatever survived the close, two live tabs must mean two clients and no
  # session watched twice.
  [ "$(TXA list-sessions -F '#{session_attached} #{session_name}' | grep ' vscode-proj-' | grep -v ' vscode-proj-warmup' | awk '{print $1}' | sort -u | tr -d '\n')" = "1" ] || {
    echo "the reopen mirrored a live session: $(TXA list-sessions)" >&2; return 1; }
  [ -z "$(TXA list-panes -a -F '#{pane_dead}' | grep -v '^0$')" ] || {
    echo "the reopen left a dead pane: $(TXA list-panes -a)" >&2; return 1; }
  TXA kill-server 2>/dev/null || true
}

@test "attach helper: every session target uses tmux's exact-match prefix" {
  local helper="${REPO_ROOT}/templates/common/vscode-terminal-tmux.sh"
  [ -f "${helper}" ] || skip "attach payload missing"
  # A bare target also matches any session whose name starts with it, so a
  # name whose session is gone answers from a numbered sibling. Here that
  # reads as "this one is free" and walks a new tab into a live pane as a
  # second client -- the mirror the numbering exists to prevent.
  [ "$(grep -Ec 'attach-session -t "=' "${helper}")" -ge 2 ] || {
    echo "both attaches must address their session exactly" >&2; return 1; }
  [ "$(grep -Ec 'has-session -t "=' "${helper}")" -ge 2 ] || {
    echo "both existence probes must address their session exactly" >&2; return 1; }
  [ "$(grep -Ec 'attach-session -t "[^=]' "${helper}")" = "0" ] || {
    echo "a bare attach-session target survives: $(grep -En 'attach-session -t "[^=]' "${helper}")" >&2
    return 1; }
  [ "$(grep -Ec 'has-session -t "[^=]' "${helper}")" = "0" ] || {
    echo "a bare has-session target survives: $(grep -En 'has-session -t "[^=]' "${helper}")" >&2
    return 1; }
}

@test "attach helper: one bounded snapshot decides which session to reuse" {
  local helper="${REPO_ROOT}/templates/common/vscode-terminal-tmux.sh"
  [ -f "${helper}" ] || skip "attach payload missing"
  # Three separate queries answered three questions about the same decision, so
  # a tab attaching in between could make a busy session look free, and a scan
  # that timed out answered with no lines at all -- indistinguishable from a
  # folder with no sessions, which orphaned an idle session and raised a second
  # one beside it. The helper now reads the list once, bounded, and reads the
  # exit status to tell a failed scan from an empty one.
  [ "$(grep -Ec 'tmux_q list-sessions' "${helper}")" = "1" ] || {
    echo "the reuse decision must come from one list-sessions snapshot: $(grep -En 'list-sessions' "${helper}")" >&2
    return 1; }
  grep -Eq 'scan_ok=1' "${helper}" || {
    echo "the scan result is not checked, so a timeout reads as no sessions" >&2; return 1; }
  grep -Eq 'attempt.*-lt 2' "${helper}" || {
    echo "the scan retry is not bounded" >&2; return 1; }
}

@test "attach helper: a dead session's name cannot be borrowed by a live sibling" {
  command -v tmux >/dev/null 2>&1 || skip "tmux not on PATH (the golden image ships it)"
  command -v script >/dev/null 2>&1 || skip "script(1) not on PATH"
  env -C / true 2>/dev/null || skip "env lacks -C"
  local helper="${REPO_ROOT}/templates/common/vscode-terminal-tmux.sh"
  [ -f "${helper}" ] || skip "attach payload missing"
  local work="${BATS_TEST_TMPDIR}/proj"
  mkdir -p "${work}"
  ATTACH_TMPDIR="${BATS_TEST_TMPDIR}/tmux-sockets"
  mkdir -p "${ATTACH_TMPDIR}"
  local base i
  TXA() { timeout -k 2 10 env -u TMUX TMUX_TMPDIR="${ATTACH_TMPDIR}" tmux "$@"; }

  # Warm the server up first, for the reason spelled out in the test above.
  TXA new-session -d -s vscode-proj-warmup -c "${work}" >/dev/null 2>&1
  attach_wait "${ATTACH_TMPDIR}" 1 0 || {
    echo "the scratch server never came up" >&2; return 1; }

  run_attach_helper "${ATTACH_TMPDIR}" "${work}"
  attach_wait "${ATTACH_TMPDIR}" 2 1 || {
    echo "the first terminal never brought up a session" >&2; return 1; }
  run_attach_helper "${ATTACH_TMPDIR}" "${work}"
  attach_wait "${ATTACH_TMPDIR}" 3 2 || {
    echo "the second terminal mirrored the first" >&2; return 1; }
  base=$(TXA list-sessions -F '#{session_name}' | grep '^vscode-proj-' | grep -vx 'vscode-proj-warmup' | head -n 1)

  # Destroy the base session outright, which is what tmux 3.4 does to a
  # session under a losing rejoin race, and leave its sibling attached. The
  # dead name still resolves by prefix from the sibling, so a reopen that
  # trusts a bare target joins the live pane instead of starting its own.
  TXA kill-session -t "=${base}" || {
    echo "the scratch server would not destroy the session" >&2; return 1; }
  attach_wait "${ATTACH_TMPDIR}" 2 1 || {
    {
      echo "the sibling did not come through the kill attached and alone, so the"
      echo "reopen below could read it as free and put a second client on it:"
      TXA list-sessions -F '  #{session_attached} #{session_name}'
    } >&2
    return 1; }
  [ "$(TXA list-sessions 2>/dev/null | wc -l)" = "2" ] || {
    echo "the base session outlived its kill" >&2; return 1; }

  run_attach_helper "${ATTACH_TMPDIR}" "${work}"
  if ! attach_wait "${ATTACH_TMPDIR}" 3 2; then
    {
      echo "the reopen did not bring up a terminal of its own"
      TXA list-sessions 2>&1 | sed 's/^/  session: /'
      TXA list-clients -F 'client: #{session_name}' 2>&1 | sed 's/^/  /'
      dump_tablogs "${ATTACH_TMPDIR}"
    } >&2
    return 1
  fi
  [ "$(TXA list-sessions -F '#{session_attached} #{session_name}' | grep ' vscode-proj-' | grep -v ' vscode-proj-warmup' | awk '{print $1}' | sort -u | tr -d '\n')" = "1" ] || {
    echo "the reopen mirrored the live sibling: $(TXA list-sessions)" >&2; return 1; }
  [ -z "$(TXA list-panes -a -F '#{pane_dead}' | grep -v '^0$')" ] || {
    echo "the reopen left a dead pane: $(TXA list-panes -a)" >&2; return 1; }
  TXA kill-server 2>/dev/null || true
}

# The Grok Build profile (the "Grok Build" terminal profile) runs the agent
# inside one tmux session per repository, so a second tab is a second pair of
# eyes on the same pane rather than a second agent run. Two things follow that
# the attach helper's tests do not cover: the session has to survive the tab
# that created it (that tab is the one that brings the server up, and the pane
# it carries is a running agent), and the clients that stop draining their pty
# have to stop counting. Both are asserted against a scratch server here, with
# HOME and PATH isolated so the payload's own ~/.grok/bin/grok cannot shadow the
# stub the pane-command test hands it.
GROK_HELPER=""

grok_helper_path() {
  GROK_HELPER="${REPO_ROOT}/templates/common/grok-build-terminal.sh"
  [ -f "${GROK_HELPER}" ] || skip "attach payload missing: ${GROK_HELPER}"
}

# run_grok_helper <tmpdir> <cwd> <label> [stale-grace] [bin-dir]
# The same shape as run_attach_helper -- a pty from script(1), its own session
# from setsid --fork, and the runner's inherited descriptors closed so a tab
# that outlives the test cannot hold bats's output pipe open.
run_grok_helper() {
  local tmpdir="$1" cwd="$2" label="$3" grace="${4:-3600}" bindir="${5:-}"
  local path="${PATH}"
  [ -n "${bindir}" ] && path="${bindir}:${PATH}"
  # `default` as the grace leaves the variable out of the environment entirely,
  # which is the only way to drive the shipped default rather than the override.
  # It has to be an env option ahead of the assignments, not another operand.
  local grace_env=()
  local grace_set=("EVO_TMUX_STALE_AFTER=${grace}")
  if [ "${grace}" = "default" ]; then
    grace_env=("-u" "EVO_TMUX_STALE_AFTER")
    grace_set=()
  fi
  (
    local fd
    for fd in $(seq 3 64); do
      # shellcheck disable=SC2294
      eval "exec ${fd}>&-" 2>/dev/null
    done
    exec setsid --fork env -u TMUX "${grace_env[@]}" -C "${cwd}" TERM=xterm-256color TMUX_TMPDIR="${tmpdir}" \
      HOME="${tmpdir}/home" PATH="${path}" "${grace_set[@]}" \
      script -qec "bash '${GROK_HELPER}'" "${tmpdir}/grok-ts.${label}" >/dev/null 2>&1
  )
}

# grok_wait <tmpdir> <want-sessions> <want-clients> - poll the server this
# family of tests brings up, on the same budget attach_wait uses.
grok_wait() {
  local tmpdir="$1" want_sessions="$2" want_clients="$3"
  local deadline=$((SECONDS + 60)) s c
  while [ "${SECONDS}" -lt "${deadline}" ]; do
    s=$(timeout -k 2 10 env -u TMUX TMUX_TMPDIR="${tmpdir}" tmux list-sessions 2>/dev/null) || s=""
    c=$(timeout -k 2 10 env -u TMUX TMUX_TMPDIR="${tmpdir}" tmux list-clients 2>/dev/null) || c=""
    if [ "$(printf '%s\n' "${s}" | grep -c .)" = "${want_sessions}" ] &&
      [ "$(printf '%s\n' "${c}" | grep -c .)" = "${want_clients}" ]; then
      return 0
    fi
    sleep 0.25
  done
  return 1
}

# --- the no-progress client sweep ---------------------------------------------
#
# The sweep both launchers carry detaches a client that has stopped taking any
# bytes at all while its session keeps producing them, so these tests need a
# client that genuinely does not read its socket, a client that genuinely does,
# and a pane that keeps writing. All three are built for real here against a
# `tmux -f /dev/null` scratch server.

@test "attach helper: a client that stopped draining stops holding its session busy" {
  command -v tmux >/dev/null 2>&1 || skip "tmux not on PATH (the golden image ships it)"
  command -v script >/dev/null 2>&1 || skip "script(1) not on PATH"
  env -C / true 2>/dev/null || skip "env lacks -C"
  local helper="${REPO_ROOT}/templates/common/vscode-terminal-tmux.sh"
  [ -f "${helper}" ] || skip "attach payload missing"
  local work="${BATS_TEST_TMPDIR}/proj"
  mkdir -p "${work}"
  ATTACH_TMPDIR="${BATS_TEST_TMPDIR}/tmux-sockets"
  mkdir -p "${ATTACH_TMPDIR}"
  local ttys before
  TXA() { timeout -k 2 10 env -u TMUX TMUX_TMPDIR="${ATTACH_TMPDIR}" tmux "$@"; }
  TXA new-session -d -s vscode-proj-warmup -c "${work}" >/dev/null 2>&1
  attach_wait "${ATTACH_TMPDIR}" 1 0 || {
    echo "the scratch server never came up" >&2; return 1; }

  # Two tabs, each with its own session, both of them live: a grace that no
  # client here can reach has to leave both of them alone, or the sweep would
  # be closing the terminal the operator is looking at.
  export EVO_TMUX_STALE_AFTER=3600
  run_attach_helper "${ATTACH_TMPDIR}" "${work}"
  attach_wait "${ATTACH_TMPDIR}" 2 1 || {
    echo "the first terminal never brought up a session" >&2; return 1; }
  run_attach_helper "${ATTACH_TMPDIR}" "${work}"
  attach_wait "${ATTACH_TMPDIR}" 3 2 || {
    echo "the second terminal mirrored the first instead of taking its own session" >&2; return 1; }

  # Now the state a closed or backgrounded browser tab leaves behind: the
  # clients are still attached and still hold session_attached at 1, and that
  # number is the whole reuse decision, so without the sweep the next terminal
  # reads "watched" and raises a fourth session beside two nobody is looking
  # at. Measured on this workspace's live server, 7 of 9 clients were in
  # exactly that state, having drained 0 bytes over a 4 s window of output.
  # The sleep is what ages the two clients past the one-second grace below;
  # client_activity is written when the client attaches and does not move with
  # the output a pane produces, so without it they would still read as fresh.
  ttys=$(TXA list-clients -F '#{client_tty}' | grep -v '^$' | tr '\n' ' ')
  before=$(TXA list-sessions | grep -c .)
  sleep 2
  export EVO_TMUX_STALE_AFTER=1
  run_attach_helper "${ATTACH_TMPDIR}" "${work}"
  attach_wait "${ATTACH_TMPDIR}" 3 1 || {
    {
      echo "the sweep left the folder's sessions watched, so the tab could not reclaim one"
      TXA list-sessions -F '  #{session_name} attached=#{session_attached}'
      TXA list-clients -F '  client tty=#{client_tty} sess=#{session_name}'
    } >&2
    return 1; }
  # The reclaimed tab is the only client, and no fourth session was born.
  [ "$(TXA list-sessions | grep -c .)" = "${before}" ] || {
    echo "a stale client still pushed the tab into raising a new session: $(TXA list-sessions)" >&2
    return 1; }
  local t
  for t in ${ttys}; do
    [ -z "$(TXA list-clients -F '#{client_tty}' | grep -Fx "${t}")" ] || {
      echo "the client on ${t} survived the sweep" >&2; return 1; }
  done
  TXA kill-server 2>/dev/null || true
}

@test "grok build helper: a missing tmux still opens a shell" {
  grok_helper_path
  # Everything the payload runs before it asks for tmux, and no tmux. stdin is
  # a pipe, so the login shell the payload falls back to reads its command from
  # there and leaves when the pipe closes -- which is what makes this a
  # foreground assertion instead of a tab that has to be reaped.
  local stub="${BATS_TEST_TMPDIR}/stub"
  mkdir -p "${stub}" "${BATS_TEST_TMPDIR}/home"
  local t src
  for t in basename cksum od tr cut awk; do
    src=$(command -v "${t}" 2>/dev/null) || continue
    ln -s "${src}" "${stub}/${t}"
  done
  local runner="${BATS_TEST_TMPDIR}/run-fallback.sh"
  printf '%s\n' \
    'printf "echo EVO_FALLBACK_OK\n" | /bin/bash "$1"' \
    >"${runner}"
  run env -i PATH="${stub}" HOME="${BATS_TEST_TMPDIR}/home" \
    /bin/bash "${runner}" "${GROK_HELPER}"
  [ "${status}" -eq 0 ] || {
    echo "the payload exited ${status} instead of handing over a shell: ${output}" >&2
    return 1; }
  [[ "${output}" == *EVO_FALLBACK_OK* ]] || {
    echo "no login shell on the no-tmux path: ${output}" >&2; return 1; }
}

@test "grok build helper: the agent runs as the pane command with its path whole" {
  command -v tmux >/dev/null 2>&1 || skip "tmux not on PATH (the golden image ships it)"
  command -v script >/dev/null 2>&1 || skip "script(1) not on PATH"
  env -C / true 2>/dev/null || skip "env lacks -C"
  grok_helper_path
  # A path with a space is the whole point of the folder name here: tmux takes
  # new-session's trailing shell-command as one string and hands it to /bin/sh,
  # so a root passed as loose argv words reaches the agent as two arguments.
  local work="${BATS_TEST_TMPDIR}/a repo with space"
  mkdir -p "${work}"
  local tmpdir="${BATS_TEST_TMPDIR}/tmux-sockets" bin argv
  mkdir -p "${tmpdir}/home" "${tmpdir}/bin"
  bin="${tmpdir}/bin"
  argv="${tmpdir}/grok-argv.txt"
  printf '%s\n' \
    '#!/bin/bash' \
    'printf "%s\n" "$@" >'"${argv}" \
    'exec sleep 300' >"${bin}/grok"
  chmod +x "${bin}/grok"
  ATTACH_TMPDIR="${tmpdir}"
  local
  TXA() { timeout -k 2 10 env -u TMUX TMUX_TMPDIR="${tmpdir}" tmux "$@"; }

  run_grok_helper "${tmpdir}" "${work}" 1 3600 "${bin}"
  grok_wait "${tmpdir}" 1 1 || {
    {
      echo "the first Grok Build tab did not bring up its session"
      TXA list-sessions 2>&1 | sed 's/^/  session: /'
      [ -f "${tmpdir}/grok-ts.1" ] && tail -5 "${tmpdir}/grok-ts.1" | sed 's/^/  tab: /'
    } >&2
    return 1; }

  # The agent got its root as one argument.
  local waited=0
  while [ ! -s "${argv}" ] && [ "${waited}" -lt 40 ]; do
    sleep 0.25; waited=$((waited + 1))
  done
  [ -s "${argv}" ] || {
    echo "the stub agent never ran; pane_start_command is: $(TXA list-panes -a -F '#{pane_start_command}')" >&2
    return 1; }
  [ "$(grep -c . "${argv}")" = "2" ] || {
    echo "the agent got $(grep -c . "${argv}") arguments, not --cwd and the root:"
    sed 's/^/  arg: /' "${argv}" >&2
    return 1; }
  [ "$(sed -n '2p' "${argv}")" = "${work}" ] || {
    echo "the root arrived split: [$(sed -n '2p' "${argv}")] wanted [${work}]" >&2
    return 1; }

  # And a second tab is a second viewer of the one agent run, not a second
  # agent: same session, two clients.
  run_grok_helper "${tmpdir}" "${work}" 2 3600 "${bin}"
  grok_wait "${tmpdir}" 1 2 || {
    {
      echo "the second tab did not join the running agent's session"
      TXA list-sessions -F '  #{session_name} attached=#{session_attached}'
    } >&2
    return 1; }
  TXA kill-server 2>/dev/null || true
}

@test "grok build helper: clients that stopped draining are detached on the way in" {
  command -v tmux >/dev/null 2>&1 || skip "tmux not on PATH (the golden image ships it)"
  command -v script >/dev/null 2>&1 || skip "script(1) not on PATH"
  env -C / true 2>/dev/null || skip "env lacks -C"
  grok_helper_path
  local work="${BATS_TEST_TMPDIR}/gbats-proj"
  mkdir -p "${work}"
  local tmpdir="${BATS_TEST_TMPDIR}/tmux-sockets" bin
  mkdir -p "${tmpdir}/home" "${tmpdir}/bin"
  bin="${tmpdir}/bin"
  printf '%s\n' '#!/bin/bash' 'exec sleep 300' >"${bin}/grok"
  chmod +x "${bin}/grok"
  ATTACH_TMPDIR="${tmpdir}"
  local
  TXA() { timeout -k 2 10 env -u TMUX TMUX_TMPDIR="${tmpdir}" tmux "$@"; }

  run_grok_helper "${tmpdir}" "${work}" 1 3600 "${bin}"
  grok_wait "${tmpdir}" 1 1 || { echo "no first tab" >&2; return 1; }
  run_grok_helper "${tmpdir}" "${work}" 2 3600 "${bin}"
  grok_wait "${tmpdir}" 1 2 || { echo "no second tab" >&2; return 1; }
  # Both viewers are now past a one-second grace, which is the shape of a tab
  # whose browser side went away while code-server kept its pty open.
  sleep 2
  run_grok_helper "${tmpdir}" "${work}" 3 1 "${bin}"
  grok_wait "${tmpdir}" 1 1 || {
    {
      echo "the new tab did not end up as the only client"
      TXA list-clients -F '  client tty=#{client_tty} act=#{client_activity}'
    } >&2
    return 1; }
  # One agent run still, and the pane never died on the way.
  [ "$(TXA list-sessions | grep -c .)" = "1" ] || {
    echo "the sweep took the session with the clients: $(TXA list-sessions)" >&2; return 1; }
  [ -z "$(TXA list-panes -a -F '#{pane_dead}' | grep -v '^0$')" ] || {
    echo "the sweep left a dead pane: $(TXA list-panes -a)" >&2; return 1; }
  TXA kill-server 2>/dev/null || true
}

# --- the launcher body against a HOME it cannot write -------------------------
#
# settings.json points both terminal profiles at `exec "$HOME/.grok/bin/<launcher>"`, so
# a launcher that never landed is a tab that dies with "The terminal process ...
# terminated with exit code: 127" and says nothing about why. The body writes those two
# files, and it writes them into ~/.grok -- the directory the Docker daemon leaves
# root-owned whenever the per-owner Grok volume mount points under it are new. The
# startup script that repairs that ownership starts in the same concurrent errgroup as
# this body, so the body meets the locked directory. These two tests drive the rendered
# body against exactly that, with chown(8) and sudo(8) stubbed so the repair is observed
# rather than actually performed on this account.

# launchers_stub <ok|fail> -- a bin/ with sudo and chown; `ok` makes the directory it is
# handed writable, `fail` refuses the way an unprivileged boot does.
launchers_stub() {
  local mode="${1:-}" bin="${BATS_TEST_TMPDIR}/stub-bin"
  mkdir -p "${bin}"
  printf '%s\n' '#!/bin/sh' 'exec "$@"' >"${bin}/sudo"
  if [ "${mode}" = "ok" ]; then
    printf '%s\n' '#!/bin/sh' 'chmod u+rwx "$2"' 'exit 0' >"${bin}/chown"
  else
    printf '%s\n' '#!/bin/sh' 'exit 1' >"${bin}/chown"
  fi
  chmod 755 "${bin}/sudo" "${bin}/chown"
  printf '%s\n' "${bin}"
}

# launchers_body <home> -- render the shipped body the way main.tf does and hand back its
# path; the three payloads go in as markers, since byte parity is the suite's other tests.
launchers_body() {
  local home="${1:-}" rendered="${BATS_TEST_TMPDIR}/launchers.sh"
  [ -n "${home}" ] || { echo "launchers_body: <home>" >&2; return 1; }
  rm -rf "${home}"
  mkdir -p "${home}/.grok"
  chmod 555 "${home}/.grok"
  bats_render_tftpl \
    "${REPO_ROOT}/templates/common/terminal-launchers.sh.tftpl" \
    "${rendered}" \
    grok_build_terminal=EVO_GROK_LAUNCHER_MARKER \
    tmux_conf=EVO_TMUX_CONF_MARKER \
    vscode_terminal_tmux=EVO_TMUX_LAUNCHER_MARKER || return 1
  printf '%s\n' "${rendered}"
}

@test "terminal launchers: a locked ~/.grok still receives both launchers" {
  local home bin body
  home="${BATS_TEST_TMPDIR}/home"
  body="$(launchers_body "${home}")" || return 1
  bin="$(launchers_stub ok)" || return 1
  run env PATH="${bin}:${PATH}" HOME="${home}" sh "${body}"
  [ "${status}" -eq 0 ] || {
    echo "the body exited ${status}: ${output}" >&2; return 1; }
  printf '%s\n' "${output}" |
    grep -q '^summary: 2 ok, 0 warnings, 0 failed ' || {
    echo "the launchers did not both land: ${output}" >&2; return 1; }
  local f
  for f in grok-build-terminal vscode-terminal-tmux; do
    [ -x "${home}/.grok/bin/${f}" ] || {
      echo "~/.grok/bin/${f} is not executable" >&2; return 1; }
    grep -q 'EVO_' "${home}/.grok/bin/${f}" || {
      echo "~/.grok/bin/${f} holds no payload bytes" >&2; return 1; }
  done
}

@test "terminal launchers: a launcher that cannot land is an error: line, not a green summary" {
  # The regression this pins is the silence: before the body checked its own output, this
  # same run printed "ok: vscode-terminal-tmux is in place" twice and closed at
  # "summary: 2 ok, 0 warnings, 0 failed" while writing nothing, and the operator found
  # out from a terminal that would not open.
  local home bin body
  home="${BATS_TEST_TMPDIR}/home"
  body="$(launchers_body "${home}")" || return 1
  bin="$(launchers_stub fail)" || return 1
  run env PATH="${bin}:${PATH}" HOME="${home}" sh "${body}"
  # Three failures, one per thing the boot was refused: the directory, then each of the
  # two files that could not be written into it.
  printf '%s\n' "${output}" |
    grep -q '^summary: 0 ok, 0 warnings, 3 failed ' || {
    echo "the failed writes went uncounted: ${output}" >&2; return 1; }
  local f
  for f in grok-build-terminal vscode-terminal-tmux; do
    printf '%s\n' "${output}" |
      grep -q "error: .*${f} did not land" || {
      echo "no error: named the missing ${f}: ${output}" >&2; return 1; }
    printf '%s\n' "${output}" | grep -q "${f}.*exits 127" || {
      echo "the ${f} failure never said what the operator sees: ${output}" >&2; return 1; }
    [ ! -e "${home}/.grok/bin/${f}" ] || {
      echo "${f} landed in a directory the boot was refused" >&2; return 1; }
  done
}

# --- the launcher body against a HOME that already holds launchers -------------
#
# Both files used to be written with a bare `cat >`, so a workspace kept whatever the
# first boot landed forever and a launcher an operator wrote by hand was clobbered on the
# next boot: nothing on the tree could reseed either one. The body now asks the same
# three-state contract scripts/lib/config_seed.sh enforces -- absent seeds, a copy
# carrying the stack marker is this build's to refresh, a marker-free copy is the
# operator's and stays exactly as found -- and both payloads carry the marker comment the
# probe reads, which the feed-parity tests above pin down to the byte the here-doc writes.
#
# Every test below boots twice where it needs to: the first boot is what creates
# ~/.grok/bin, since ~/.grok itself arrives 555 the way a fresh per-owner Grok volume
# mount leaves it, so the directory only exists after a boot that was allowed to make it.

# launchers_boot <home> <body> -- one boot of the rendered body, with the chown stub that
# lets the locked ~/.grok take its bin/. The boot's log lands in BOOT_OUT.
launchers_boot() {
  local home="${1:-}" body="${2:-}" bin
  [ -n "${home}" ] && [ -n "${body}" ] || {
    echo "launchers_boot: <home> <body>" >&2
    return 1
  }
  bin="$(launchers_stub ok)" || return 1
  run env PATH="${bin}:${PATH}" HOME="${home}" sh "${body}"
  BOOT_OUT="${output}"
  [ "${status}" -eq 0 ] || {
    echo "the body exited ${status}: ${output}" >&2
    return 1
  }
}

# launchers_write <home> <content> -- put <content> in both launchers by hand, executable,
# the way an operator who edited their own tab would leave them.
launchers_write() {
  local home="${1:-}" content="${2:-}" f
  [ -d "${home}/.grok/bin" ] || {
    echo "launchers_write: no ${home}/.grok/bin - boot once before writing into it" >&2
    return 1
  }
  for f in grok-build-terminal vscode-terminal-tmux; do
    printf '%s\n' "${content}" >"${home}/.grok/bin/${f}" || return 1
    chmod 755 "${home}/.grok/bin/${f}" || return 1
  done
}

# launchers_payload <name> -- the payload bytes launchers_body renders for one launcher.
launchers_payload() {
  case "${1:-}" in
    grok-build-terminal) printf 'EVO_GROK_LAUNCHER_MARKER\n' ;;
    vscode-terminal-tmux) printf 'EVO_TMUX_LAUNCHER_MARKER\n' ;;
    *)
      echo "launchers_payload: unknown launcher '${1:-}'" >&2
      return 1
      ;;
  esac
}

@test "terminal launchers: a fresh HOME receives both launchers, nothing spared" {
  # The absent leg of the contract: with nothing under ~/.grok/bin the guard has to get
  # out of the way and land both files, because a tab whose launcher is missing is an
  # exit 127 with nothing in the log to say so.
  local home body f
  home="${BATS_TEST_TMPDIR}/home-absent"
  body="$(launchers_body "${home}")" || return 1
  launchers_boot "${home}" "${body}" || return 1
  printf '%s\n' "${BOOT_OUT}" |
    grep -q '^summary: 2 ok, 0 warnings, 0 failed ' || {
    echo "an absent HOME did not receive both launchers: ${BOOT_OUT}" >&2; return 1; }
  for f in grok-build-terminal vscode-terminal-tmux; do
    [ -x "${home}/.grok/bin/${f}" ] || {
      echo "~/.grok/bin/${f} is not executable, so its profile exits 127" >&2; return 1; }
    launchers_payload "${f}" >"${BATS_TEST_TMPDIR}/${f}.want" || return 1
    cmp -s "${BATS_TEST_TMPDIR}/${f}.want" "${home}/.grok/bin/${f}" || {
      echo "~/.grok/bin/${f} holds [$(cat "${home}/.grok/bin/${f}")], want the payload" >&2
      return 1; }
  done
  # Nothing was there to spare, so the guard must not have talked about one.
  if printf '%s\n' "${BOOT_OUT}" | grep -q "^note: .* is the operator's own"; then
    echo "an absent HOME was read as operator-owned: ${BOOT_OUT}" >&2
    return 1
  fi
}

@test "terminal launchers: a marker-carrying stale copy is rewritten with the payload" {
  # The reseed leg, and the whole point of the marker: this is the boot that used to keep
  # the first-boot copy and leave a launcher a later change fixed unrepaired on the tree
  # the terminal profile actually execs.
  local home body f stale
  home="${BATS_TEST_TMPDIR}/home-stale"
  body="$(launchers_body "${home}")" || return 1
  launchers_boot "${home}" "${body}" || return 1
  stale="# managed-by: evo-t1-coder-stack -- stale$(date +%s%N)
exec /bin/bash -c 'echo THE-STALE-LAUNCHER'"
  launchers_write "${home}" "${stale}" || return 1
  launchers_boot "${home}" "${body}" || return 1
  printf '%s\n' "${BOOT_OUT}" |
    grep -q '^summary: 2 ok, 0 warnings, 0 failed ' || {
    echo "the reseed did not land both launchers: ${BOOT_OUT}" >&2; return 1; }
  for f in grok-build-terminal vscode-terminal-tmux; do
    launchers_payload "${f}" >"${BATS_TEST_TMPDIR}/${f}.want" || return 1
    cmp -s "${BATS_TEST_TMPDIR}/${f}.want" "${home}/.grok/bin/${f}" || {
      echo "~/.grok/bin/${f} still holds the stale copy: [$(cat "${home}/.grok/bin/${f}")]" >&2
      return 1; }
    if grep -q 'THE-STALE-LAUNCHER' "${home}/.grok/bin/${f}"; then
      echo "the stale ${f} survived the reseed" >&2
      return 1
    fi
  done
}

@test "terminal launchers: the JSON and TOML marker spellings are stack-owned too" {
  # A payload managed under either structured spelling is this build's to refresh: the
  # probe that reads only the prose comment would freeze such a copy at its first bytes,
  # which is the same silent gap for a file whose home is a JSON or TOML document.
  local home body
  home="${BATS_TEST_TMPDIR}/home-structured"
  body="$(launchers_body "${home}")" || return 1
  launchers_boot "${home}" "${body}" || return 1
  printf '%s\n' '{ "__evoT1Stack": true, "stale": 1 }' \
    >"${home}/.grok/bin/grok-build-terminal" || return 1
  printf '%s\n' '__evoT1Stack = true # stale' \
    >"${home}/.grok/bin/vscode-terminal-tmux" || return 1
  chmod 755 "${home}"/.grok/bin/grok-build-terminal \
    "${home}"/.grok/bin/vscode-terminal-tmux || return 1
  launchers_boot "${home}" "${body}" || return 1
  if printf '%s\n' "${BOOT_OUT}" | grep -q "^note: .* is the operator's own"; then
    echo "a structured-marker copy was read as the operator's own: ${BOOT_OUT}" >&2
    return 1
  fi
  local f
  for f in grok-build-terminal vscode-terminal-tmux; do
    launchers_payload "${f}" >"${BATS_TEST_TMPDIR}/${f}.want" || return 1
    cmp -s "${BATS_TEST_TMPDIR}/${f}.want" "${home}/.grok/bin/${f}" || {
      echo "~/.grok/bin/${f} kept a structured-marker copy: [$(cat "${home}/.grok/bin/${f}")]" >&2
      return 1; }
  done
}

@test "terminal launchers: a marker-free launcher an operator wrote survives exactly" {
  # The other half of the contract, and the half a bare `cat >` got wrong in the other
  # direction: an operator who wrote their own tab launcher keeps it byte for byte, on the
  # same inode, and is told once why the boot walked past it.
  local home body f mine want
  home="${BATS_TEST_TMPDIR}/home-operator"
  body="$(launchers_body "${home}")" || return 1
  launchers_boot "${home}" "${body}" || return 1
  mine="#!/bin/bash
# MY OWN LAUNCHER $(date +%s%N)
exec /bin/bash -l"
  launchers_write "${home}" "${mine}" || return 1
  local -a inodes=()
  for f in grok-build-terminal vscode-terminal-tmux; do
    inodes+=("$(stat -c '%i' "${home}/.grok/bin/${f}")")
  done
  launchers_boot "${home}" "${body}" || return 1
  for f in grok-build-terminal vscode-terminal-tmux; do
    printf '%s\n' "${mine}" >"${BATS_TEST_TMPDIR}/${f}.keep"
    cmp "${BATS_TEST_TMPDIR}/${f}.keep" "${home}/.grok/bin/${f}" || {
      echo "the boot rewrote the operator's own ${f}" >&2; return 1; }
    want="${mine}"
    [ "$(cat "${home}/.grok/bin/${f}")" = "${want}" ] || {
      echo "the operator's ${f} strayed from what it was handed" >&2; return 1; }
  done
  # Same inode means no rewrite happened at all, not even one that landed the same bytes.
  [ "$(stat -c '%i' "${home}/.grok/bin/grok-build-terminal")" = "${inodes[0]}" ] || {
    echo "grok-build-terminal was replaced on disk, not left alone" >&2; return 1; }
  [ "$(stat -c '%i' "${home}/.grok/bin/vscode-terminal-tmux")" = "${inodes[1]}" ] || {
    echo "vscode-terminal-tmux was replaced on disk, not left alone" >&2; return 1; }
  # The refusal is said, once per file, and it is a note rather than a failure: the boot
  # did the right thing and the tab still opens.
  [ "$(printf '%s\n' "${BOOT_OUT}" |
    grep -c "^note: .* is the operator's own - left alone")" = "2" ] || {
    echo "the boot did not say twice what it left alone: ${BOOT_OUT}" >&2; return 1; }
  printf '%s\n' "${BOOT_OUT}" |
    grep -q '^summary: 2 ok, 0 warnings, 0 failed ' || {
    echo "sparing the operator's launchers counted as a failure: ${BOOT_OUT}" >&2; return 1; }
}

@test "terminal launchers: both payloads carry the marker the probe reads" {
  # Without the comment in the payload no boot ever recognises its own bytes again, so the
  # guard below it is dead code and every copy freezes at the first boot. The feed-parity
  # tests above pin that the here-doc writes these exact bytes, which is what makes this
  # the proof a fresh boot's launcher is reseedable.
  local name f
  for name in grok-build-terminal.sh vscode-terminal-tmux.sh; do
    f="${REPO_ROOT}/templates/common/${name}"
    [ -f "${f}" ] || { echo "payload missing: ${f}" >&2; return 1; }
    [ "$(head -1 "${f}")" = '#!/bin/bash' ] || {
      echo "${f} line 1 is [$(head -1 "${f}")], want the shebang the profile execs" >&2
      return 1; }
    sed -n '1,2p' "${f}" | grep -qx '# managed-by: evo-t1-coder-stack' || {
      echo "${f} carries no marker comment in its first two lines, so no boot may reseed it" >&2
      return 1; }
  done
}
