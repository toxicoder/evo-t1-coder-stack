#!/usr/bin/env bats
#
# ## grok-profile.bats - the per-workspace Grok profile topology in both twins.
#
# The contract pinned here, read off the template text as data: `shared` mode shares
# only the three state concerns, each nested under /home/coder/.grok/ on its own
# owner-keyed volume, and never the whole CLI profile -- config.toml is a real
# per-workspace file. The old owner volume comes back exactly once, READ-ONLY, at
# /home/coder/.grok-legacy, so the boot can drain it but can never write into a volume
# a sibling workspace still owns; a writable legacy mount is a bug, not a fallback.
# `private` mode emits none of the four. Both themes and the approval mode are
# per-workspace mutable coder_parameters, and code-server's User/settings.json is a real
# file the stack writes, not a symlink onto the shared editor overlay.
#
# Every assertion loops over BOTH twins, because the two trees are independent payload
# copies and a fix that lands in one of them alone has to go red. The [ui] carry-over
# passes are not read as text but lifted out of the twin and EXECUTED over a render, so a
# fold that emits a second [ui] table, or leaves the render's own key sitting beside the
# operator's copy of it, is caught rather than grepped for; so is the probe that names the
# approval mode the boot drops. The [permission] note and the dropdown's option fields are
# byte-compared BETWEEN the twins, since nothing else compares them and they have split
# once already. The four operator pages that teach this behaviour are read as prose too:
# a claim there is one sentence naming the parameter, the seed variable and the shipped
# default, never a whole paragraph matched byte for byte. The whole suite
# skips while any template it reads is absent: a suite for a topology the tree does
# not ship has no right to fail the gate.
#
# Usage: bazelisk test //tests:bats_grok_profile_test   (from any cwd)
# Safety: reads the two template trees and the operator pages that teach this behaviour as
# data; runs awk and python3 over fixtures it builds itself; no terraform, no docker
# daemon, no network; writes nothing outside the per-test scratch tree.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
TEMPLATES=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  TEMPLATES="${REPO_ROOT}/templates"
  local twin f
  for twin in workspace devcontainer; do
    for f in main.tf coder.tf startup.sh.tftpl grok-config.toml.tftpl; do
      if [ ! -f "${TEMPLATES}/${twin}/${f}" ]; then
        skip "templates/${twin}/${f} is not in the tree"
      fi
    done
  done
}

# twin_file <twin> <file> - print one template payload's path.
twin_file() {
  printf '%s' "${TEMPLATES}/$1/$2"
}

# count_match <ere> <file> - print how many lines of <file> match the ERE (0 for none).
count_match() {
  local n
  n="$(grep -Ec -- "$1" "$2" 2>/dev/null || true)"
  printf '%s' "${n:-0}"
}

# require_line <label> <ere> <file> - fail naming <label> when no line matches.
require_line() {
  if ! grep -Eq -- "$2" "$3"; then
    printf 'FAIL: %s: no line in %s matches /%s/\n' "$1" "$3" "$2" >&2
    return 1
  fi
}

# require_absent <label> <ere> <file> - fail naming <label> when any line matches.
require_absent() {
  local n
  n="$(count_match "$2" "$3")"
  if [[ "${n}" != "0" ]]; then
    printf 'FAIL: %s: %s line(s) in %s match /%s/\n' "$1" "${n}" "$3" "$2" >&2
    return 1
  fi
}

# require_count <label> <want> <ere> <file> - fail unless exactly <want> lines match.
require_count() {
  local n
  n="$(count_match "$3" "$4")"
  if [[ "${n}" != "$2" ]]; then
    printf 'FAIL: %s: expected %s line(s) matching /%s/ in %s, found %s\n' \
      "$1" "$2" "$3" "$4" "${n}" >&2
    return 1
  fi
}

# require_fixed <label> <string> <file> - fail unless the literal <string> is present.
require_fixed() {
  if ! grep -Fq -- "$2" "$3"; then
    printf 'FAIL: %s: %s does not contain the line: %s\n' "$1" "$3" "$2" >&2
    return 1
  fi
}

# require_in <label> <ere> <text> - fail naming <label> when <text> holds no match.
require_in() {
  if ! printf '%s\n' "$3" | grep -Eq -- "$2"; then
    printf 'FAIL: %s: no line matches /%s/\n' "$1" "$2" >&2
    return 1
  fi
}

# hcl_block <header-ere> <file> - print the block whose header line matches <ere>, up to
# the first line that is a lone closing brace. The header is matched, not constructed, so
# the caller states the block it means in the file's own words.
hcl_block() {
  awk -v hdr="$1" '
    !f && $0 ~ hdr { f = 1 }
    f { print }
    f && /^\}[[:space:]]*$/ { exit }
  ' "$2"
}

# models_block <file> - the [subagents.models] table's own lines: from its header to the
# blank line that closes it, comments dropped so a rewording cannot pass or fail a claim
# about which keys are pinned and what each one rides.
models_block() {
  awk '
    /^\[subagents\.models\][[:space:]]*$/ { inm = 1; next }
    !inm { next }
    /^[[:space:]]*$/ { exit }
    /^[[:space:]]*#/ { next }
    { print }
  ' "$1"
}

# models_lane <file> <key> - print the value [subagents.models] gives <key>, quotes
# included, and nothing when the table carries no such key.
models_lane() {
  models_block "$1" | awk -v k="$2" '
    { eq = index($0, "=") }
    eq > 1 && substr($0, 1, eq - 1) == k " " {
      v = substr($0, eq + 1)
      sub(/^[[:space:]]+/, "", v)
      print v
      exit
    }
  '
}

# group_lane <file> <key>... - print the one lane every listed key rides, or fail naming
# the key that sits on another. A group is one knob because the rollback is one --var:
# two members on two variables cannot be moved back together.
group_lane() {
  local file="$1" key lane seen=""
  shift
  for key in "$@"; do
    lane="$(models_lane "${file}" "${key}")"
    if [[ -z "${lane}" ]]; then
      printf 'FAIL: %s: [subagents.models] gives %s no lane at all\n' "${file}" "${key}" >&2
      return 1
    fi
    if [[ -z "${seen}" ]]; then
      seen="${lane}"
    elif [[ "${lane}" != "${seen}" ]]; then
      printf 'FAIL: %s: %s rides [%s] while the group reads [%s]\n' \
        "${file}" "${key}" "${lane}" "${seen}" >&2
      return 1
    fi
  done
  printf '%s' "${seen}"
}

@test "grok_profile: neither twin mounts the whole .grok profile as one volume" {
  local twin mf
  for twin in workspace devcontainer; do
    mf="$(twin_file "${twin}" main.tf)"
    require_absent "whole-profile grok mount" 'container_path = "/home/coder/\.grok"' "${mf}" || return 1
  done
}

@test "grok_profile: the shared mounts come from one dynamic block gated on grok_profile_shared" {
  local twin mf
  for twin in workspace devcontainer; do
    mf="$(twin_file "${twin}" main.tf)"
    require_count "one dynamic volumes block" 1 '^[[:space:]]*dynamic "volumes" \{$' "${mf}" || return 1
    require_fixed "shared-mode gate" 'for_each = local.grok_profile_shared ? [' "${mf}" || return 1
    require_line "private mode emits none" '\] : \[\]$' "${mf}" || return 1
    require_count "container_path from the iterator" 1 'container_path[[:space:]]*= volumes\.value\.path' "${mf}" || return 1
    require_count "volume_name from the iterator" 1 'volume_name[[:space:]]*= volumes\.value\.name' "${mf}" || return 1
    require_count "read_only from the iterator" 1 'read_only[[:space:]]*= volumes\.value\.ro' "${mf}" || return 1
  done
}

@test "grok_profile: the three state concerns mount nested under .grok read-write" {
  local twin mf concern want
  for twin in workspace devcontainer; do
    mf="$(twin_file "${twin}" main.tf)"
    for concern in notes memory sessions; do
      want="{ path = \"/home/coder/.grok/${concern}\", name = local.grok_${concern}_volume, ro = false }"
      require_fixed "nested ${concern} container_path on its owner volume" "${want}" "${mf}" || return 1
    done
    require_count "three writable state mounts" 3 'ro = false' "${mf}" || return 1
    require_absent "state concern mounted read-only" \
      '\.grok/(notes|memory|sessions)", name = local\.grok_(notes|memory|sessions)_volume, ro = true' "${mf}" || return 1
  done
}

@test "grok_profile: the legacy owner volume mounts read-only as the one-time hoist source" {
  local twin mf
  for twin in workspace devcontainer; do
    mf="$(twin_file "${twin}" main.tf)"
    require_fixed "legacy hoist entry" \
      '{ path = "/home/coder/.grok-legacy", name = local.grok_profile_volume, ro = true }' "${mf}" || return 1
    require_count "read-only mounts in the block" 1 'ro = true' "${mf}" || return 1
    require_absent "writable legacy mount" '\.grok-legacy", name = local\.grok_profile_volume, ro = false' "${mf}" || return 1
  done
}

@test "grok_profile: the four volume names are owner-keyed locals, not declared resources" {
  local twin mf
  for twin in workspace devcontainer; do
    mf="$(twin_file "${twin}" main.tf)"
    require_line "notes volume local" 'grok_notes_volume[[:space:]]*=[[:space:]]*"grok-notes-\$\{data\.coder_workspace_owner\.me\.id\}"' "${mf}" || return 1
    require_line "memory volume local" 'grok_memory_volume[[:space:]]*=[[:space:]]*"grok-memory-\$\{data\.coder_workspace_owner\.me\.id\}"' "${mf}" || return 1
    require_line "sessions volume local" 'grok_sessions_volume[[:space:]]*=[[:space:]]*"grok-sessions-\$\{data\.coder_workspace_owner\.me\.id\}"' "${mf}" || return 1
    require_line "legacy volume local kept" 'grok_profile_volume[[:space:]]*=[[:space:]]*"grok-profile-\$\{data\.coder_workspace_owner\.me\.id\}"' "${mf}" || return 1
    require_absent "declared grok volume resource" 'resource "docker_volume" "grok_' "${mf}" || return 1
  done
}

@test "grok_profile: both themes are mutable coder_parameters over their variable defaults" {
  local twin mf cf body name
  for twin in workspace devcontainer; do
    mf="$(twin_file "${twin}" main.tf)"
    cf="$(twin_file "${twin}" coder.tf)"
    for name in grok_theme vscode_color_theme; do
      body="$(hcl_block "^data \"coder_parameter\" \"${name}\"" "${mf}")"
      if [[ -z "${body}" ]]; then
        printf 'FAIL: %s: no coder_parameter block for %s\n' "${mf}" "${name}" >&2
        return 1
      fi
      require_in "${name} is mutable" '^[[:space:]]*mutable[[:space:]]*=[[:space:]]*true' "${body}" || return 1
      require_in "${name} defaults to its variable" "^[[:space:]]*default[[:space:]]*=[[:space:]]*var\.${name}" "${body}" || return 1
      body="$(hcl_block "^variable \"${name}\"" "${cf}")"
      if [[ -z "${body}" ]]; then
        printf 'FAIL: %s: no variable block for %s\n' "${cf}" "${name}" >&2
        return 1
      fi
      require_in "${name} is a string variable" '^[[:space:]]*type[[:space:]]*=[[:space:]]*string' "${body}" || return 1
    done
    body="$(hcl_block '^variable "grok_theme"' "${cf}")"
    require_in "grok_theme default" '^[[:space:]]*default[[:space:]]*=[[:space:]]*"grokbuild"' "${body}" || return 1
    body="$(hcl_block '^variable "vscode_color_theme"' "${cf}")"
    require_in "vscode_color_theme default" '^[[:space:]]*default[[:space:]]*=[[:space:]]*"Default Dark Modern"' "${body}" || return 1
  done
}

@test "grok_profile: grok_permission_mode is a mutable coder_parameter over the always-approve variable default" {
  local twin mf cf body
  for twin in workspace devcontainer; do
    mf="$(twin_file "${twin}" main.tf)"
    cf="$(twin_file "${twin}" coder.tf)"
    body="$(hcl_block '^data "coder_parameter" "grok_permission_mode"' "${mf}")"
    if [[ -z "${body}" ]]; then
      printf 'FAIL: %s: no coder_parameter block for grok_permission_mode\n' "${mf}" >&2
      return 1
    fi
    require_in "grok_permission_mode is a string parameter" '^[[:space:]]*type[[:space:]]*=[[:space:]]*"string"' "${body}" || return 1
    require_in "grok_permission_mode is mutable" '^[[:space:]]*mutable[[:space:]]*=[[:space:]]*true' "${body}" || return 1
    require_in "grok_permission_mode defaults to its variable" '^[[:space:]]*default[[:space:]]*=[[:space:]]*var\.grok_permission_mode' "${body}" || return 1
    require_line "the render receives the parameter" \
      'grok_permission_mode[[:space:]]*=[[:space:]]*data\.coder_parameter\.grok_permission_mode\.value' "${mf}" || return 1
    body="$(hcl_block '^variable "grok_permission_mode"' "${cf}")"
    if [[ -z "${body}" ]]; then
      printf 'FAIL: %s: no variable block for grok_permission_mode\n' "${cf}" >&2
      return 1
    fi
    require_in "grok_permission_mode is a string variable" '^[[:space:]]*type[[:space:]]*=[[:space:]]*string' "${body}" || return 1
    require_in "grok_permission_mode ships always-approve" '^[[:space:]]*default[[:space:]]*=[[:space:]]*"always-approve"' "${body}" || return 1
  done
}

@test "grok_profile: the grok_permission_mode parameter offers exactly the four accepted approval modes" {
  local twin mf body n mode
  for twin in workspace devcontainer; do
    mf="$(twin_file "${twin}" main.tf)"
    body="$(hcl_block '^data "coder_parameter" "grok_permission_mode"' "${mf}")"
    if [[ -z "${body}" ]]; then
      printf 'FAIL: %s: no coder_parameter block for grok_permission_mode\n' "${mf}" >&2
      return 1
    fi
    n="$(printf '%s\n' "${body}" | grep -Ec -- '^[[:space:]]*option \{$' || true)"
    if [[ "${n}" != "4" ]]; then
      printf 'FAIL: %s: the approval-mode dropdown has %s option block(s), expected 4\n' "${mf}" "${n}" >&2
      return 1
    fi
    for mode in default ask auto always-approve; do
      require_in "the dropdown offers ${mode}" \
        "^[[:space:]]*value[[:space:]]*=[[:space:]]*\"${mode}\"[[:space:]]*$" "${body}" || return 1
    done
  done
}

@test "grok_profile: the boot writes code-server settings as a real file, never a symlink" {
  local twin sf
  for twin in workspace devcontainer; do
    sf="$(twin_file "${twin}" startup.sh.tftpl)"
    require_absent "symlink onto the shared settings" 'ln -sfn[[:space:]]+"\$shared_settings"' "${sf}" || return 1
    require_absent "any symlink onto user settings" 'ln -s[[:space:]].*user_settings' "${sf}" || return 1
    # The payload is inlined once into the per-workspace temp, so the per-workspace
    # write is gated on that staging rather than carrying a heredoc of its own. The
    # argument is one execve, and a second inline copy of the same payload is the bytes
    # that pushed a live workspace past the kernel's ceiling.
    require_fixed "per-workspace settings written from the staged payload" \
      '[ "$settings_staged" = "1" ]' "${sf}" || return 1
    require_fixed "atomic real-file publish" 'mv -f "$user_settings_new" "$user_settings"' "${sf}" || return 1
    require_fixed "an operator symlink is left alone" '[ -L "$user_settings" ]' "${sf}" || return 1
  done
}

# lift_ui_fold <startup> <out> - write the [ui] carry-over awk PROGRAM out of the
# shipped twin into <out>. It is the single-quoted argument of the `awk -v ui=`
# call, whose shell line continuations end at the heredoc opener, so the joined
# text between the outer quotes is the program. Lifting it rather than retyping it
# is the point: rewrite the twin's fold and this is the text that gets executed.
lift_ui_fold() {
  awk '
    !s && /^[[:space:]]*awk -v ui=/ { s = 1; next }
    s {
      t = $0
      if (match(t, /<<.GROK_CONFIG_EOF./)) { t = substr(t, 1, RSTART - 1) }
      if (t ~ /[\\][[:space:]]*$/) { sub(/[[:space:]]*\\[[:space:]]*$/, "", t); buf = buf t }
      else { buf = buf t; fin = 1; exit }
    }
    END { if (!fin) exit 1; print buf }
  ' "$1" | sed -e "s/^[^']*'//" -e "s/'[^']*\$//" >"$2"
  [ -s "$2" ]
}

# lift_ui_strip <startup> <out> - write the [ui] STRIP awk PROGRAM out of the shipped
# twin into <out>: the single-quoted argument of the bare `awk` call that reads the
# operator's own file, whose shell continuation ends at the redirect. The strip and the
# fold are one mechanism, so both are lifted and run as the pair the twin ships.
lift_ui_strip() {
  awk '
    !s && /^[[:space:]]*awk / && index($0, "f=1;next") && index($0, "f=0}") { s = 1 }
    s {
      t = $0
      if (t ~ /[\\][[:space:]]*$/) { sub(/[[:space:]]*\\[[:space:]]*$/, "", t); buf = buf t; next }
      buf = buf t; fin = 1; exit
    }
    END { if (!fin) exit 1; print buf }
  ' "$1" | sed -e "s/^[^']*'//" -e "s/'[^']*\$//" >"$2"
  [ -s "$2" ]
}

# lift_ui_probe <startup> <out> - write the dropped-mode PROBE awk PROGRAM out of the
# shipped twin into <out>: the single-quoted argument of the `awk` call that reads the
# operator's [ui] table for the approval mode this boot is about to drop, so the boot
# note can name it. It is deliberately a different program from the strip pass - the
# probe tracks its own `u` flag and stops at the first match, the strip tracks `f` and
# keeps every surviving line - so it is lifted on its own shape and EXECUTED, never
# assumed to be the strip under another name.
lift_ui_probe() {
  awk '
    !s && index($0, "dropped_mode=\"$(awk ") && index($0, "u=1;next") && index($0, "u=0") { s = 1 }
    s {
      t = $0
      if (t ~ /[\\][[:space:]]*$/) { sub(/[[:space:]]*\\[[:space:]]*$/, "", t); buf = buf t; next }
      buf = buf t; fin = 1; exit
    }
    END { if (!fin) exit 1; print buf }
  ' "$1" | sed -e "s/^[^']*'//" -e "s/'[^']*\$//" >"$2"
  [ -s "$2" ]
}

# sentences <flat> - split flattened prose into one sentence per line, on the
# sentence-final punctuation this prose uses.
sentences() {
  printf '%s\n' "$1" | sed -E 's/([.!?])[[:space:]]+/\1\n/g'
}

# one_sentence_names <label> <flat> <ere>... - fail unless ONE sentence of the
# flattened <flat> prose matches every <ere>. The operator pages are hard-wrapped and
# get reworded, so a claim here is "some sentence says all of this at once", which a
# byte-for-byte paragraph match would break on the first edit that kept the meaning.
one_sentence_names() {
  local label="$1" text="$2"
  shift 2
  local -a wants=("$@")
  local part w ok
  while IFS= read -r part; do
    ok=1
    for w in "${wants[@]}"; do
      if ! printf '%s\n' "${part}" | grep -Eq -- "${w}"; then
        ok=0
        break
      fi
    done
    if [[ "${ok}" == "1" ]]; then
      return 0
    fi
  done < <(sentences "${text}")
  printf 'FAIL: %s: no single sentence names all of: %s\n' "${label}" "${wants[*]}" >&2
  return 1
}

# permission_note <config-twin> - the comment block the render ships above
# [permission]: from the sentence that opens the approval-mode story to the table it
# documents, which is the prose the two config twins have to agree on word for word.
permission_note() {
  awk '
    /^# The approval mode ships as a stack default/ { f = 1 }
    /^\[permission\][[:space:]]*$/ { exit }
    f { print }
  ' "$1"
}

# dropdown_fields <main.tf> - the option `name` and `description` lines of the
# approval-mode dropdown, in file order, comments and layout dropped so the twin that
# re-indents or re-comments the block still reads as the same four choices.
dropdown_fields() {
  hcl_block '^data "coder_parameter" "grok_permission_mode"' "$1" | awk '
    /^[[:space:]]*option \{[[:space:]]*$/ { i = 1; next }
    i && /^[[:space:]]*\}[[:space:]]*$/ { i = 0; next }
    i && /^[[:space:]]*(name|description)[[:space:]]*=/ { print }
  '
}

@test "grok_profile: the [ui] carry-over folds the operator keys into the render's own table" {
  # The render already opens one [ui] table, so the carry-over must fold the
  # operator's other [ui] keys INTO it. A fold that emits a table of its own is a
  # duplicate TOML table (tomllib: Cannot declare ('ui',) twice), which is the bug
  # this executes for. Both twins carry the same awk, so both are run.
  local twin sf dir keys render bare
  for twin in workspace devcontainer; do
    sf="$(twin_file "${twin}" startup.sh.tftpl)"
    dir="$(make_scratch)"
    if ! lift_ui_fold "${sf}" "${dir}/fold.awk"; then
      printf 'FAIL: %s: no [ui] carry-over awk to lift\n' "${sf}" >&2
      return 1
    fi
    keys="${dir}/keys"
    # The two keys here are ones the render never writes: the strip pass upstream
    # drops the render-owned keys from this fixture, and the case below executes
    # that for permission_mode, so the fold is proven on genuinely operator keys.
    printf '%s\n' 'remember_tool_approvals = true' 'banner = "keep me"' >"${keys}"
    # Case 1: the render owns [ui] with the theme, and a model table follows it.
    render="${dir}/render"
    printf '%s\n' '[ui]' 'theme = "grokbuild"' '' '[model."agent"]' \
      'reasoning_effort = "high"' >"${render}"
    awk -f "${dir}/fold.awk" -v ui="${keys}" <"${render}" >"${dir}/out"
    python3 -c 'import tomllib,sys; tomllib.load(open(sys.argv[1],"rb"))' "${dir}/out" || {
      printf 'FAIL: %s: the folded config is not valid TOML:\n%s\n' "${sf}" \
        "$(cat "${dir}/out")" >&2
      return 1
    }
    require_count "one [ui] table after the fold" 1 '^\[ui\][[:space:]]*$' "${dir}/out" || return 1
    require_fixed "the carried remember_tool_approvals survives a re-render" \
      'remember_tool_approvals = true' "${dir}/out" || return 1
    require_fixed "the carried banner survives a re-render" \
      'banner = "keep me"' "${dir}/out" || return 1
    require_fixed "the render keeps its own theme" \
      'theme = "grokbuild"' "${dir}/out" || return 1
    require_fixed "the model table the render carried is intact" \
      '[model."agent"]' "${dir}/out" || return 1
    # Case 2: a render with no [ui] at all - the carried keys need a table of
    # their own, appended below what the render did emit, and still one only.
    bare="${dir}/render-bare"
    printf '%s\n' '[model."agent"]' 'reasoning_effort = "high"' >"${bare}"
    awk -f "${dir}/fold.awk" -v ui="${keys}" <"${bare}" >"${dir}/out-bare"
    python3 -c 'import tomllib,sys; tomllib.load(open(sys.argv[1],"rb"))' "${dir}/out-bare" || {
      printf 'FAIL: %s: the appended [ui] table is not valid TOML:\n%s\n' "${sf}" \
        "$(cat "${dir}/out-bare")" >&2
      return 1
    }
    require_count "one [ui] table appended" 1 '^\[ui\][[:space:]]*$' "${dir}/out-bare" || return 1
    require_fixed "the appended table carries the operator key" \
      'remember_tool_approvals = true' "${dir}/out-bare" || return 1
    # Appended, not prepended: the [ui] table sits below the render's own table.
    if [[ "$(grep -n '^\[ui\][[:space:]]*$' "${dir}/out-bare" | cut -d: -f1)" -lt \
      "$(grep -n '^\[model\."agent"\]' "${dir}/out-bare" | cut -d: -f1)" ]]; then
      printf 'FAIL: %s: the [ui] table was prepended, not appended\n' "${sf}" >&2
      return 1
    fi
  done
}

@test "grok_profile: the carry-over strips the operator's permission_mode so the render keeps the only copy" {
  # The render owns [ui] permission_mode now, so an operator file that still carries
  # a value of its own must have it dropped by the strip pass: two lines for one key
  # in one table is invalid TOML (tomllib rejects the duplicate outright), and that
  # is exactly what a re-render of a hand-edited config used to produce. Both shipped
  # passes run here over a fixture - strip over the operator's file, fold over a
  # render that already carries the key - so the alternation, not just its text, is
  # what gets checked.
  local twin sf dir op keys render out
  for twin in workspace devcontainer; do
    sf="$(twin_file "${twin}" startup.sh.tftpl)"
    dir="$(make_scratch)"
    if ! lift_ui_strip "${sf}" "${dir}/strip.awk"; then
      printf 'FAIL: %s: no [ui] strip awk to lift\n' "${sf}" >&2
      return 1
    fi
    if ! lift_ui_fold "${sf}" "${dir}/fold.awk"; then
      printf 'FAIL: %s: no [ui] carry-over awk to lift\n' "${sf}" >&2
      return 1
    fi
    op="${dir}/operator"
    printf '%s\n' '[ui]' 'theme = "groknight"' 'permission_mode = "ask"' \
      'banner = "keep me"' '[models]' 'agent = "agent"' >"${op}"
    keys="${dir}/keys"
    awk -f "${dir}/strip.awk" "${op}" >"${keys}"
    render="${dir}/render"
    printf '%s\n' '[ui]' 'theme = "grokbuild"' 'permission_mode = "always-approve"' \
      '' '[models]' 'agent = "agent"' >"${render}"
    out="${dir}/out"
    awk -f "${dir}/fold.awk" -v ui="${keys}" <"${render}" >"${out}"
    require_count "one permission_mode line in the merged config" 1 \
      '^[[:space:]]*permission_mode[[:space:]]*=' "${out}" || return 1
    require_count "one [ui] table in the merged config" 1 '^\[ui\][[:space:]]*$' "${out}" || return 1
    require_fixed "the render's own approval mode wins" \
      'permission_mode = "always-approve"' "${out}" || return 1
    require_absent "the operator's approval mode is stripped" \
      'permission_mode = "ask"' "${out}" || return 1
    require_fixed "an unrelated operator [ui] key is kept" \
      'banner = "keep me"' "${out}" || return 1
    python3 -c 'import tomllib,sys; tomllib.load(open(sys.argv[1],"rb"))' "${out}" || {
      printf 'FAIL: %s: the merged config is not valid TOML:\n%s\n' "${sf}" \
        "$(cat "${out}")" >&2
      return 1
    }
  done
}

@test "grok_profile: stage 6 warns only when the dropped mode differs from the render's own" {
  # The render always writes permission_mode = "${grok_permission_mode}", so a file
  # that carried that same value loses nothing when the render replaces it: the
  # warning is earned by a different mode. The guard therefore compares the dropped
  # value against the parameter the render is about to write, and that comparison
  # resolves only if the templatefile map that renders the startup body declares the
  # parameter - both halves are pinned, per twin.
  local twin sf mf dir assign mode out
  for twin in workspace devcontainer; do
    sf="$(twin_file "${twin}" startup.sh.tftpl)"
    mf="$(twin_file "${twin}" main.tf)"
    require_count "one guard comparing the dropped mode against the render's" 1 \
      '\[ -n "\$dropped_mode" \] && \[ "\$dropped_mode" != "\$\{grok_permission_mode\}" \]; then' "${sf}" || return 1
    require_count "the startup body's map declares the permission mode parameter" 1 \
      '^[[:space:]]*grok_permission_mode = data\.coder_parameter\.grok_permission_mode\.value$' "${mf}" || return 1
    # The comparison is only as good as its capture: lift the assignment
    # verbatim and eval it against a fixture config, so the dropped value
    # comes back bare - quoted, it would never equal the render's own mode
    # and the warning would fire on every restart with nothing dropped.
    dir="$(make_scratch)"
    assign="$(sed -n '/dropped_mode="\$(awk/,/2>\/dev\/null)/p' "${sf}")"
    if [ -z "${assign}" ]; then
      printf 'FAIL: %s: no dropped_mode assignment to lift\n' "${sf}" >&2
      return 1
    fi
    mkdir -p "${dir}/.grok"
    for mode in always-approve ask; do
      printf '[ui]\npermission_mode = "%s"\n[models]\nagent = "agent"\n' "${mode}" >"${dir}/.grok/config.toml"
      out="$(
        HOME="${dir}"
        eval "${assign}"
        printf '%s' "${dropped_mode}"
      )"
      if [[ "${out}" != "${mode}" ]]; then
        printf 'FAIL: %s: the dropped-mode capture answers %q for mode %q\n' "${sf}" "${out}" "${mode}" >&2
        return 1
      fi
    done
  done
}

@test "grok_profile: the config template emits one [ui] table carrying the theme parameter" {
  local twin tf first
  for twin in workspace devcontainer; do
    tf="$(twin_file "${twin}" grok-config.toml.tftpl)"
    require_count "exactly one [ui] table" 1 '^\[ui\][[:space:]]*$' "${tf}" || return 1
    first="$(awk '/^\[ui\][[:space:]]*$/{inui=1; next} /^\[/{inui=0} inui && NF {print; exit}' "${tf}")"
    if [[ "${first}" != 'theme = "${grok_theme}"' ]]; then
      printf 'FAIL: %s: the [ui] table opens with [%s], not [theme = "${grok_theme}"]\n' "${tf}" "${first}" >&2
      return 1
    fi
  done
}

@test "grok_profile: the config templates pin the 73728 output budget on the eleven Spark lanes and the switchyard door entry" {
  # 73728 is the output budget the eleven Spark lanes carry, and the two turbo
  # lanes also declare the box's 262144-token window (its measured
  # max_model_len) with the same 73728 output budget. Each of the eleven Spark
  # blocks is read per-block, and the figure's count is exactly fourteen: the
  # eleven Spark blocks plus the switchyard door entry, whose winner is one of
  # the two Spark candidates and so rides the same budget, plus the two turbo
  # lanes. A twin that leaves any one lane at the old 65536, parks the figure
  # in a bench or Arc block, or adds a fifteenth, goes red on its own.
  local twin tf block lane hdr
  for twin in workspace devcontainer; do
    tf="$(twin_file "${twin}" grok-config.toml.tftpl)"
    for lane in agent agent-low agent-medium agent-xhigh agent-swarm agent-swarm-high \
      agent-swarm-low agent-explore agent-review agent-xhigh-fast agent-swarm-fast; do
      hdr="[model.\"${lane}\"]"
      block="$(awk -v hdr="${hdr}" 'index($0, hdr) == 1 {inlane=1; next} /^\[model\./{inlane=0} inlane' "${tf}")"
      require_in "lane ${lane} carries the 73728 output budget" \
        '^max_completion_tokens = 73728$' "${block}" || return 1
    done
    require_count "the 73728 figure lands in the eleven Spark blocks, the switchyard door entry, and the two turbo lanes" 14 \
      '^max_completion_tokens = 73728$' "${tf}" || return 1
    for lane in agent-turbo deep-chat; do
      block="$(awk -v hdr="[model.\"${lane}\"]" 'index($0, hdr) == 1 {inturbo=1; next} /^\[model\./{inturbo=0} inturbo' "${tf}")"
      require_in "lane ${lane} declares the turbo box's 262144 window" \
        '^context_window = 262144$' "${block}" || return 1
      require_in "lane ${lane} carries the turbo 73728 output budget" \
        '^max_completion_tokens = 73728$' "${block}" || return 1
    done
  done
}

@test "grok_profile: every model window keeps its completion budget inside the auto-compact bound" {
  # The CLI auto-compacts once a session reaches auto_compact_threshold_percent of a
  # lane's context_window, so that slice plus the lane's completion budget has to fit
  # the window itself, or the session is against the window's own limit before
  # compaction can fire. The threshold is read from the [session] table of the same
  # file, never restated here, so the bound follows a future edit. Every [model."]
  # block that declares a window is checked; a block that declares no completion
  # budget is skipped by name, not absorbed silently. Leading whitespace is allowed
  # on both the parser and the reconciliation count, so an indented window line is
  # seen by each or missed by both rather than bounded by neither.
  local twin tf thr out rc nskipped nchecked nwin
  for twin in workspace devcontainer; do
    tf="$(twin_file "${twin}" grok-config.toml.tftpl)"
    # The bound is only as good as the threshold: [session] must carry an integer
    # auto_compact_threshold_percent, or every per-block check below is meaningless.
    thr="$(awk '
      /^\[session\][[:space:]]*$/ { ins = 1; next }
      /^\[/ { ins = 0 }
      ins && /^auto_compact_threshold_percent[[:space:]]*=[[:space:]]*[0-9]+[[:space:]]*$/ {
        sub(/^[^=]*=[[:space:]]*/, "")
        sub(/[[:space:]]*$/, "")
        print
        exit
      }
    ' "${tf}")"
    if [[ -z "${thr}" ]]; then
      printf 'FAIL: %s: [session] carries no integer auto_compact_threshold_percent\n' "${tf}" >&2
      return 1
    fi
    # Bats runs a test body under errexit, so a bare failing assignment would abort
    # the test before the rc branch below could run. The `|| rc=$?` keeps that branch
    # live instead of leaving it as code that looks like a guard and never fires.
    rc=0
    out="$(awk -v thr="${thr}" '
      function check() {
        if (win == "" || name == "") return
        if (bud == "") {
          printf "note: %s skipped: declares context_window = %s and no max_completion_tokens\n", name, win
          skipped++
          return
        }
        checked++
        bound = int(thr * win / 100) + bud
        # `win` arrives as a plain string from sub() on $0, and awk compares a number
        # against a plain string as strings, so a window of 32768 against a bound of
        # 102937 would read "102937" > "32768" as false. The `+ 0` is what makes this
        # the number comparison the bound needs.
        if (bound > win + 0) {
          printf "FAIL: %s: threshold %s%% of window %s (%s) + max_completion_tokens %s = %s, past the window\n", name, thr, win, int(thr * win / 100), bud, bound > "/dev/stderr"
          bad = 1
        }
      }
      /^\[/ { check(); name = $0; win = ""; bud = ""; next }
      /^[[:space:]]*context_window[[:space:]]*=[[:space:]]*[0-9]+[[:space:]]*$/ {
        v = $0; sub(/^[^=]*=[[:space:]]*/, "", v); sub(/[[:space:]]*$/, "", v); win = v; next
      }
      /^[[:space:]]*max_completion_tokens[[:space:]]*=[[:space:]]*[0-9]+[[:space:]]*$/ {
        v = $0; sub(/^[^=]*=[[:space:]]*/, "", v); sub(/[[:space:]]*$/, "", v); bud = v; next
      }
      END {
        check()
        printf "summary: %s: %d block(s) checked at threshold %s%%, %d skipped (window declared, no completion budget)\n", FILENAME, checked, thr, skipped
        exit bad
      }
    ' "${tf}")" || rc=$?
    [ -n "${out}" ] && printf '%s\n' "${out}"
    if [[ "${rc}" != "0" ]]; then
      return 1
    fi
    # The skip is a visible fact, not silence, but it is not required to exist. A
    # future edit that gives every windowed block a completion budget is an
    # improvement, and a gate that failed on it would punish the fix. What has to
    # hold is that at least one block was actually checked, and that every window
    # line in the file was accounted for by the check below.
    nskipped="$(printf '%s\n' "${out}" | grep -c '^note:' || true)"
    nchecked="$(printf '%s\n' "${out}" | sed -n 's/^summary: [^:]*: \([0-9]*\) block.*/\1/p')"
    if [[ -z "${nchecked}" ]]; then
      printf 'FAIL: %s: the bound check emitted no summary line\n' "${tf}" >&2
      return 1
    fi
    if [[ "${nchecked}" -lt 1 ]]; then
      printf 'FAIL: %s: the bound check covered no block at threshold %s\n' "${tf}" "${thr}" >&2
      return 1
    fi
    # Every window line in the file belongs to a checked or skipped block: a window
    # the check never saw is a window the bound never covered.
    nwin="$(count_match '^[[:space:]]*context_window' "${tf}")"
    if [[ "$((nskipped + nchecked))" != "${nwin}" ]]; then
      printf 'FAIL: %s: %s window line(s) but %s checked + %s skipped\n' \
        "${tf}" "${nwin}" "${nchecked}" "${nskipped}" >&2
      return 1
    fi
  done
}

@test "grok_profile: the config template's one [ui] table also emits the permission_mode parameter" {
  local twin tf ui first
  for twin in workspace devcontainer; do
    tf="$(twin_file "${twin}" grok-config.toml.tftpl)"
    require_count "one permission_mode line in the whole template" 1 \
      '^[[:space:]]*permission_mode[[:space:]]*=' "${tf}" || return 1
    ui="$(awk '/^\[ui\][[:space:]]*$/{inui=1; next} /^\[/{inui=0} inui' "${tf}")"
    require_in "permission_mode takes the parameter" \
      '^[[:space:]]*permission_mode[[:space:]]*=[[:space:]]*"\$\{grok_permission_mode\}"[[:space:]]*$' "${ui}" || return 1
    first="$(printf '%s\n' "${ui}" | awk 'NF {print; exit}')"
    if [[ "${first}" != 'theme = "${grok_theme}"' ]]; then
      printf 'FAIL: %s: the [ui] table opens with [%s], not [theme = "${grok_theme}"]\n' "${tf}" "${first}" >&2
      return 1
    fi
  done
}

@test "grok_profile: both config twins pin the same [ui.notifications] table" {
  # Both twins render into a Coder workspace, where the terminal is code-server's
  # xterm.js behind tmux, which Grok reads as unknown because tmux rewrites
  # TERM_PROGRAM, and an unknown terminal gets BEL with focus tracking unavailable
  # (~/.grok/docs/user-guide/05-configuration.md:510-524): "bel" names the protocol
  # the operator already gets, and with no focus report "always" is the only
  # condition a notification can fire under. The contributor home is the one place
  # the table must not land -- scripts/seed-dev-env.sh:471 renders the workspace
  # twin into a laptop whose native terminal answers the protocol query and
  # reports focus, so that render drops the block. The one-[ui]-table and
  # theme-first rules are pinned by the two tests above; the counts below
  # re-assert them for each twin, since a duplicated header is a TOML parse error.
  local twin tf notif keys want pm ni
  want=""
  for twin in workspace devcontainer; do
    tf="$(twin_file "${twin}" grok-config.toml.tftpl)"
    require_count "one [ui] table in the ${twin} twin" 1 '^\[ui\][[:space:]]*$' "${tf}" || return 1
    require_count "one permission_mode line in the ${twin} twin" 1 \
      '^[[:space:]]*permission_mode[[:space:]]*=' "${tf}" || return 1
    require_count "one [ui.notifications] table in the ${twin} twin" 1 \
      '^\[ui\.notifications\][[:space:]]*$' "${tf}" || return 1
    notif="$(awk '/^\[ui\.notifications\][[:space:]]*$/{inn=1; next} /^\[/{inn=0} inn' "${tf}")"
    require_in "${twin} twin: method takes bel" \
      '^[[:space:]]*method[[:space:]]*=[[:space:]]*"bel"[[:space:]]*$' "${notif}" || return 1
    require_in "${twin} twin: condition takes always" \
      '^[[:space:]]*condition[[:space:]]*=[[:space:]]*"always"[[:space:]]*$' "${notif}" || return 1
    # The table has to sit below every bare [ui] key: the operator carry-over in
    # templates/workspace/startup.sh.tftpl folds an operator's own [ui] keys in right
    # after the [ui] header and stops at the next [, so a sub-table header sitting
    # above permission_mode would make that merged file invalid TOML.
    pm="$(grep -nE '^[[:space:]]*permission_mode[[:space:]]*=' "${tf}" | cut -d: -f1)"
    ni="$(grep -nE '^\[ui\.notifications\][[:space:]]*$' "${tf}" | cut -d: -f1)"
    if [[ -z "${pm}" || -z "${ni}" || "${ni}" -le "${pm}" ]]; then
      printf 'FAIL: %s: [ui.notifications] opens at line %s, not below the permission_mode line at %s\n' \
        "${tf}" "${ni}" "${pm}" >&2
      return 1
    fi
    # One decision in two files that must not drift: the header plus both key lines,
    # with comments and blanks dropped, are byte-identical between the twins.
    keys="$(awk '/^\[ui\.notifications\][[:space:]]*$/{print; inn=1; next} /^\[/{inn=0} inn && NF && $0 !~ /^[[:space:]]*#/' "${tf}")"
    if [[ -z "${want}" ]]; then
      want="${keys}"
    elif [[ "${keys}" != "${want}" ]]; then
      printf 'FAIL: the [ui.notifications] table is not identical in both twins:\nworkspace:\n%s\n%s:\n%s\n' \
        "${want}" "${twin}" "${keys}" >&2
      return 1
    fi
  done
}

@test "grok_profile: the fleet-width echo renders both shapes with the note as a token" {
  # The [subagents] table echoes the fleet's ceiling beside max_concurrent in two
  # shapes - bare when the derivation note is empty, parenthetical when it is set -
  # and the note is what push-template forwards beside the width, so it enters the
  # render only as ${grok_fleet_note}. A sentence baked into the template would
  # outlive the push that derived it, the same failure a literal width has, and the
  # bare shape has to stay reachable whenever the note is empty.
  local twin tf grp
  for twin in workspace devcontainer; do
    tf="$(twin_file "${twin}" grok-config.toml.tftpl)"
    # The echo carries the fleet's width as a token and never a figure of its own.
    require_line "${twin} twin echoes the fleet width as a token" \
      '^# fleet-width: [$][{]grok_subagent_fleet_width[}]' "${tf}" || return 1
    require_absent "${twin} twin's fleet-width echo never restates a figure" \
      '^# fleet-width: .*[0-9]' "${tf}" || return 1
    # The parenthetical shape is reachable, and its parentheses carry the note
    # token and nothing else.
    require_line "${twin} twin's echo can carry the note" \
      '^# fleet-width: .*[$][{]grok_fleet_note[}]' "${tf}" || return 1
    while IFS= read -r grp; do
      [ -n "${grp}" ] || continue
      [ "${grp}" = '(${grok_fleet_note})' ] || {
        printf 'FAIL: %s: the fleet-width echo parenthesizes [%s], not the note token\n' \
          "${tf}" "${grp}" >&2
        return 1
      }
    done < <(grep -E '^# fleet-width:' "${tf}" | grep -oE '\([^)]*\)' || true)
    # The bare shape: each twin's %{else} line is the bare form itself, so an
    # empty note still renders the bare line.
    require_count "${twin} twin ships the bare fleet-width line" 1 \
      '^# fleet-width: [$][{]grok_subagent_fleet_width[}]$' "${tf}" || return 1
  done
}

@test "grok_profile: both config twins pin all ten routed definition keys" {
  # spawn_subagent routes on subagent_type, and that value is the key the CLI matches in
  # [subagents.models] -- so a key absent from this table rides the parent's own model,
  # which on a pinned lane is one box's queue and silent about it. Each key the fleet
  # routes on therefore has to sit in both twins on the --var its group reads, and the
  # table holds exactly those ten: a definition seeded without a pin shows up in the
  # count, not as a wave nobody placed.
  local twin tf block pair key var n
  for twin in workspace devcontainer; do
    tf="$(twin_file "${twin}" grok-config.toml.tftpl)"
    require_count "one [subagents.models] table in the ${twin} twin" 1 \
      '^\[subagents\.models\][[:space:]]*$' "${tf}" || return 1
    block="$(models_block "${tf}")"
    for pair in \
      'general-purpose grok_subagents_lane' 'implementer grok_subagents_lane' \
      'documenter grok_subagents_lane' 'tester grok_subagents_lane' \
      'explore grok_explore_lane' 'explorer grok_explore_lane' \
      'plan grok_plan_lane' 'architect grok_plan_lane' \
      'reviewer grok_review_lane' 'security-auditor grok_review_lane'; do
      key="${pair%% *}"; var="${pair##* }"
      require_in "${twin} twin: ${key} rides ${var}" \
        "^${key}[[:space:]]*=[[:space:]]*\"[$][{]${var}[}][\"]" "${block}" || return 1
    done
    n="$(printf '%s\n' "${block}" | grep -c . || true)"
    if [[ "${n}" != "10" ]]; then
      printf 'FAIL: %s: [subagents.models] carries %s pin(s), expected the 10 routed keys:\n%s\n' \
        "${tf}" "${n}" "${block}" >&2
      return 1
    fi
  done
}

@test "grok_profile: the pins themselves carry the placement meaning in both config twins" {
  # The width's own comment sits four lines above this table, so whoever greps the rendered
  # file for what a pin costs used to land on bare key/value lines. The note has to sit
  # inside [subagents.models], name the lane the writers ride and what a session-pinned lane
  # costs, and point the fleet's width at its source instead of repeating a figure: a
  # comment that carries the number becomes the copy nobody re-derives.
  local twin tf claim note
  for twin in workspace devcontainer; do
    tf="$(twin_file "${twin}" grok-config.toml.tftpl)"
    note="$(awk '/^\[subagents\.models\][[:space:]]*$/{f=1;next} /^[[:space:]]*#/{if(f)print;next} f{exit}' "${tf}")"
    if [ -z "${note}" ]; then
      printf 'FAIL: %s: [subagents.models] opens with no note at all\n' "${tf}" >&2
      return 1
    fi
    for claim in 'grok_subagents_lane' 'one box' 'PARALLEL' 'scripts/spark-configure.sh'; do
      if ! printf '%s\n' "${note}" | grep -qF -- "${claim}"; then
        printf 'FAIL: %s: the [subagents.models] note never names %s\n%s\n' \
          "${tf}" "${claim}" "${note}" >&2
        return 1
      fi
    done
    if printf '%s\n' "${note}" | grep -qE '[0-9]'; then
      printf 'FAIL: %s: the [subagents.models] note restates a fleet figure as a literal\n%s\n' \
        "${tf}" "${note}" >&2
      return 1
    fi
    if printf '%s\n' "${note}" | grep -qE '^#[[:space:]]*fleet-width:'; then
      printf 'FAIL: %s: the [subagents.models] note shadows the fleet-width echo the boot and //scripts:subagent-check read\n' \
        "${tf}" >&2
      return 1
    fi
  done
}

@test "grok_profile: the four writer keys move on one lane variable in both config twins" {
  # The writers are the group that queues behind the parent when nothing pins them, so the
  # claim is not that each has a lane but that all four share one knob: turning
  # grok_subagents_lane back to a pinned alias has to take the whole write fan-out with it.
  # Read out of the table rather than restated, so rewiring one writer is the failure.
  local twin tf lane
  for twin in workspace devcontainer; do
    tf="$(twin_file "${twin}" grok-config.toml.tftpl)"
    lane="$(group_lane "${tf}" general-purpose implementer documenter tester)" || return 1
    case "${lane}" in
      '"${grok_'*'_lane}"') ;;
      *)
        printf 'FAIL: %s: the writers share [%s], which names no lane variable\n' \
          "${tf}" "${lane}" >&2
        return 1
        ;;
    esac
  done
}

@test "grok_profile: the skeptic pair moves on a lane the writers do not share" {
  # The independent-review phase is the one place the stack wants maximum thinking for
  # every reviewer in a wave, so its pair needs its own knob: if reviewer and
  # security-auditor rode the writers variable, making a wave of writers cheaper would
  # quietly thin the review too, and the pair has to stay together for the same rollback
  # reason the writers do.
  local twin tf skeptics writers
  for twin in workspace devcontainer; do
    tf="$(twin_file "${twin}" grok-config.toml.tftpl)"
    skeptics="$(group_lane "${tf}" reviewer security-auditor)" || return 1
    writers="$(group_lane "${tf}" general-purpose implementer documenter tester)" || return 1
    if [[ "${skeptics}" == "${writers}" ]]; then
      printf 'FAIL: %s: the skeptics ride the writers lane [%s], so no knob sets the review alone\n' \
        "${tf}" "${skeptics}" >&2
      return 1
    fi
  done
}

@test "grok_profile: the mapper pair moves on a lane of its own in both config twins" {
  # A wave of read-only mappers is the traffic that gains most from spreading, which is why
  # it rolls back on its own; it has to be a third variable, not the writers' and not the
  # skeptics', or one knob moves the whole fleet and the per-role rollback is gone.
  local twin tf mappers writers skeptics
  for twin in workspace devcontainer; do
    tf="$(twin_file "${twin}" grok-config.toml.tftpl)"
    mappers="$(group_lane "${tf}" explore explorer)" || return 1
    writers="$(group_lane "${tf}" general-purpose implementer documenter tester)" || return 1
    skeptics="$(group_lane "${tf}" reviewer security-auditor)" || return 1
    if [[ "${mappers}" == "${writers}" || "${mappers}" == "${skeptics}" ]]; then
      printf 'FAIL: %s: the mappers ride [%s], which another group already reads\n' \
        "${tf}" "${mappers}" >&2
      return 1
    fi
  done
}

@test "grok_profile: each twin renders to a config the CLI's own parser accepts" {
  # The boot prints its ok: line without ever parsing what it wrote, and the one
  # render that does parse (tests/bats/seed-dev-env.bats) drops this table first,
  # so the two keys this seed pins were the two nobody asked a parser about. Run
  # the gate stripper the contributor seed runs, with its drop flag left off --
  # that is the render a Coder workspace gets -- resolve the theme gate the way
  # the caller does, give the two numeric slots a number, and hand the file over.
  local twin tf out
  python3 -c 'import tomllib' >/dev/null 2>&1 ||
    skip "tomllib is not available (needs Python 3.11+)"
  for twin in workspace devcontainer; do
    tf="$(twin_file "${twin}" grok-config.toml.tftpl)"
    out="$(make_scratch)/config.toml"
    if ! awk -f "${REPO_ROOT}/scripts/lib/tftpl_strip_gates.awk" "${tf}" |
      sed -e '/^%{/d' \
        -e 's|${grok_subagent_max_concurrent}|5|g' \
        -e 's|${grok_subagent_max_depth}|2|g' >"${out}"; then
      printf 'FAIL: %s: the stripper failed on the twin\n' "${tf}" >&2
      return 1
    fi
    # A render that quietly lost the table would parse just as well, so the file
    # has to still carry it before the parser is allowed to bless it.
    require_count "one [ui.notifications] table in the ${twin} render" 1 \
      '^\[ui\.notifications\][[:space:]]*$' "${out}" || return 1
    python3 -c 'import tomllib,sys; tomllib.load(open(sys.argv[1],"rb"))' "${out}" || {
      printf 'FAIL: %s: the shipped config is not valid TOML, [ui] reads:\n%s\n' \
        "${tf}" "$(grep -n -A8 '^\[ui\]' "${out}")" >&2
      return 1
    }
  done
}

# require_page <file> - fail naming the payload groups that have to ship an operator
# page this suite reads. A missing page is a failure, not a skip: a suite that skips
# reads identical to one that passes.
require_page() {
  if [ ! -f "$1" ]; then
    printf 'FAIL: %s is not in the runfiles: add //:entry_docs and //docs:content to this suite'\''s _SUITE_PAYLOAD entry\n' "$1" >&2
    return 1
  fi
}

# flat_prose <file> - the page as one line. This prose is hard-wrapped, and a claim
# that runs across source lines is invisible to a per-line grep.
flat_prose() {
  tr '\n' ' ' <"$1" | tr -s ' '
}

@test "grok_profile: the operator pages teach the approval mode as a stack default the create form answers" {
  # Nothing else in the gate opens these four pages, which is how four of them kept
  # teaching a retired width rule after main.tf moved (see FANOUT_DOCS in
  # tests/bats/grok-subagent-slots.bats). Pin the substance only: each page names the
  # create-form parameter, names the shipped default, and ties the parameter to what it
  # renders, in one sentence.
  local -a pages=(
    "${REPO_ROOT}/docs/grok-build-and-agents.md"
    "${REPO_ROOT}/docs/config-updates.md"
    "${REPO_ROOT}/docs/coder-templates.md"
    "${REPO_ROOT}/AGENTS.md"
  )
  local -a seed_pages=(
    "${REPO_ROOT}/docs/grok-build-and-agents.md"
    "${REPO_ROOT}/docs/config-updates.md"
    "${REPO_ROOT}/AGENTS.md"
  )
  local file flat page
  # README.md and AGENTS.md both travel with this suite through //:entry_docs, so a
  # page that resolves above always carries the two root docs: a missing one is the
  # runfiles losing the group, not a page being renamed. README is reached for that
  # reachability alone - it documents no [ui] key today, so the approval-mode claims
  # below belong to the four pages that actually teach the mode.
  [[ -f "${REPO_ROOT}/README.md" ]] || {
    printf 'FAIL: README.md is not reachable from %s - the runfiles lost //:entry_docs\n' \
      "${REPO_ROOT}" >&2
    return 1
  }
  for file in "${pages[@]}"; do
    require_page "${file}" || return 1
    page="$(basename "${file}")"
    flat="$(flat_prose "${file}")"
    require_in "${page} names the create-form parameter" 'grok_permission_mode' "${flat}" || return 1
    require_in "${page} names the shipped default" 'always-approve' "${flat}" || return 1
    one_sentence_names "${page}: the parameter is tied to what it renders" "${flat}" \
      'grok_permission_mode' '(permission_mode|approval mode)' || return 1
  done
  # The seed variable is the contributor's half of the same choice, so every page that
  # documents the contributor seed has to name it beside the create-form parameter it
  # mirrors. coder-templates.md is not one of them: it documents create-form fields and
  # names no seed variable, GROK_THEME included.
  for file in "${seed_pages[@]}"; do
    require_page "${file}" || return 1
    page="$(basename "${file}")"
    flat="$(flat_prose "${file}")"
    require_in "${page} names the seed variable" 'GROK_PERMISSION_MODE' "${flat}" || return 1
    one_sentence_names "${page}: the create form and the seed are one choice" "${flat}" \
      'grok_permission_mode' 'GROK_PERMISSION_MODE' || return 1
  done
}

@test "grok_profile: AGENTS.md ties the approval mode to its seed variable the way it ties the theme" {
  # The rulebook already states the theme seam as "the create-form parameter, and the
  # seed takes the same choice". The approval mode has to be stated the same way, or an
  # operator reading only AGENTS.md never learns GROK_PERMISSION_MODE exists. The theme
  # sentence is asserted first so the shape below cannot pass on an empty page.
  local agents flat
  agents="${REPO_ROOT}/AGENTS.md"
  require_page "${agents}" || return 1
  flat="$(flat_prose "${agents}")"
  one_sentence_names "the theme tie AGENTS.md already makes" "${flat}" \
    'grok_theme' 'GROK_THEME' || return 1
  one_sentence_names "the approval-mode tie, in that same shape" "${flat}" \
    'grok_permission_mode' 'GROK_PERMISSION_MODE' 'always-approve' || return 1
}

@test "grok_profile: the boot names the [ui] permission_mode it drops from the file it replaces" {
  # The render owns the key now, so an operator's own value disappears at the next
  # start. Silence is how a workspace starts prompting, or stops prompting, with nobody
  # able to say why, so the twin lifts the value out of the file it is replacing and
  # warns with it. The probe is its own awk program, not the strip pass, so it is
  # lifted and EXECUTED over the fixtures rather than grepped for.
  local twin sf dir probe seen lines
  for twin in workspace devcontainer; do
    sf="$(twin_file "${twin}" startup.sh.tftpl)"
    require_line "the boot captures the mode it is about to drop" 'dropped_mode="\$\(' "${sf}" || return 1
    require_line "the note fires only when a value was actually dropped" \
      '\[\[? -n "\$dropped_mode" \]\]?' "${sf}" || return 1
    require_line "the boot note names the key and the value it dropped" \
      'boot_warn.*permission_mode.*\$dropped_mode' "${sf}" || return 1
    dir="$(make_scratch)"
    if ! lift_ui_probe "${sf}" "${dir}/probe.awk"; then
      printf 'FAIL: %s: no dropped-mode awk to lift\n' "${sf}" >&2
      return 1
    fi
    probe="${dir}/probe.awk"
    # An [ui] table that carries a mode: the boot has one value to name, and it names
    # the one that was written. The program prints the right-hand side as the file has
    # it, quotes included, so what the console shows is what the operator wrote.
    printf '%s\n' '[ui]' 'theme = "groknight"' 'permission_mode = "ask"' \
      'banner = "keep me"' >"${dir}/has-mode"
    seen="$(awk -f "${probe}" "${dir}/has-mode")"
    lines="$(printf '%s\n' "${seen}" | grep -c . || true)"
    if [[ "${seen//\"/}" != "ask" || "${lines}" != "1" ]]; then
      printf 'FAIL: %s: the probe printed [%s] for a fixture whose [ui] carries permission_mode = "ask"\n' \
        "${sf}" "${seen}" >&2
      return 1
    fi
    # No [ui] table at all: nothing was dropped, so the boot stays quiet.
    printf '%s\n' '[models]' 'agent = "agent"' >"${dir}/no-table"
    seen="$(awk -f "${probe}" "${dir}/no-table")"
    if [[ -n "${seen}" ]]; then
      printf 'FAIL: %s: the probe printed [%s] for a file with no [ui] table\n' "${sf}" "${seen}" >&2
      return 1
    fi
    # An [ui] table with no approval mode: the other keys are not a dropped mode.
    printf '%s\n' '[ui]' 'theme = "groknight"' 'banner = "keep me"' >"${dir}/no-mode"
    seen="$(awk -f "${probe}" "${dir}/no-mode")"
    if [[ -n "${seen}" ]]; then
      printf 'FAIL: %s: the probe printed [%s] for an [ui] table with no permission_mode\n' \
        "${sf}" "${seen}" >&2
      return 1
    fi
  done
}

@test "grok_profile: the two config twins ship the same [permission] approval-mode note" {
  # The twins are independent payload copies and this change already split them once,
  # so the paragraph that explains the approval mode is compared byte for byte instead
  # of being grepped in each twin on its own. The non-empty and content probes come
  # first: a paragraph neither twin ships would compare identical.
  local dir ws dc
  dir="$(make_scratch)"
  ws="${dir}/workspace-note"
  dc="${dir}/devcontainer-note"
  permission_note "$(twin_file workspace grok-config.toml.tftpl)" >"${ws}"
  permission_note "$(twin_file devcontainer grok-config.toml.tftpl)" >"${dc}"
  if [ ! -s "${ws}" ]; then
    printf 'FAIL: %s ships no "The approval mode ships as a stack default" paragraph\n' \
      "$(twin_file workspace grok-config.toml.tftpl)" >&2
    return 1
  fi
  require_line "the note documents the key the render owns" 'permission_mode' "${ws}" || return 1
  require_line "the note names the shipped default" 'always-approve' "${ws}" || return 1
  if ! diff -u "${ws}" "${dc}" >&2; then
    printf 'FAIL: the [permission] approval-mode note is not identical in the two config twins\n' >&2
    return 1
  fi
}

@test "grok_profile: the two main.tf twins offer the same four approval modes" {
  # Four option blocks per twin, already pinned for their values elsewhere; what no
  # test did was check that a label or a description written into one twin's dropdown
  # is the label the other twin offers. Same fields, same order, or it goes red.
  local dir ws dc n pair
  dir="$(make_scratch)"
  ws="${dir}/workspace-options"
  dc="${dir}/devcontainer-options"
  dropdown_fields "$(twin_file workspace main.tf)" >"${ws}"
  dropdown_fields "$(twin_file devcontainer main.tf)" >"${dc}"
  for pair in "${ws}:workspace" "${dc}:devcontainer"; do
    n="$(grep -c . "${pair%:*}" || true)"
    if [[ "${n}" != "8" ]]; then
      printf 'FAIL: %s: the approval-mode dropdown exposes %s option field(s), expected 8 (4 options x name + description)\n' \
        "$(twin_file "${pair#*:}" main.tf)" "${n}" >&2
      return 1
    fi
  done
  if ! diff -u "${ws}" "${dc}" >&2; then
    printf 'FAIL: the two main.tf twins do not offer the same option names and descriptions\n' >&2
    return 1
  fi
}

# width_repair_hunk <startup> - the fleet-width advisory and the width repair under it,
# lifted out of the shipped twin: from the comment that opens the advisory to the first
# line that closes a two-space `if`. The gate, the awk and both warning strings are one
# mechanism, so the bytes that run at boot are the bytes this suite executes.
width_repair_hunk() {
  awk '/^  # fleet-width advisory/ { f = 1 } f { print } f && /^  fi$/ { exit }' "$1"
}

# width_repair_block <startup> - the repair alone, the same lift from the comment that
# opens it, so the block can be compared BETWEEN the twins the way the [ui] and
# approval-mode blocks already are.
width_repair_block() {
  awk '/^  # width repair:/ { f = 1 } f { print } f && /^  fi$/ { exit }' "$1"
}

# boot_width_repair <startup> <scratch> - run that hunk with <scratch> as both $HOME and
# $TMPDIR, over <scratch>/.grok/config.toml, and print what the boot log carries.
# boot_warn is stubbed to the one line the real one prints
# (templates/common/boot-log.lib.sh owns the prefix and its own suite proves it), so the
# assertion is the line a workspace operator would read; TMPDIR goes with HOME so the
# rewrite's temp file is the one this suite can see.
boot_width_repair() {
  local driver="${BATS_TEST_TMPDIR}/width-repair.sh"
  {
    printf 'boot_warn() { printf "warning: %%s\\n" "$1"; }\n'
    width_repair_hunk "$1"
  } >"${driver}"
  TMPDIR="$2" HOME="$2" bash "${driver}"
}

@test "grok_profile: the boot rewrites a width its own render left below the fleet-width echo" {
  # `# fleet-width: 15` beside `max_concurrent = 4` is the stuck width: the number
  # outlived the template that set it, and every boot since re-materialized the same
  # file and kept it. The repair answers the render's own echo, so the hunk runs here
  # over fixtures and the file it leaves is the assertion, not the block's text.
  local twin sf home want out
  for twin in workspace devcontainer; do
    sf="$(twin_file "${twin}" startup.sh.tftpl)"

    # The repair itself: the width becomes the figure the same render echoes, and
    # every other byte of the file is the byte that went in.
    home="${BATS_TEST_TMPDIR}/${twin}-repaired"
    mkdir -p "${home}/.grok"
    printf '%s\n' '# managed-by: evo-t1-coder-stack' '[subagents]' 'enabled = true' \
      '# fleet-width: 15' 'max_concurrent = 4' '' '[subagents.models]' \
      'general-purpose = "agent-swarm"' >"${home}/.grok/config.toml"
    printf '%s\n' '# managed-by: evo-t1-coder-stack' '[subagents]' 'enabled = true' \
      '# fleet-width: 15' 'max_concurrent = 15' '' '[subagents.models]' \
      'general-purpose = "agent-swarm"' >"${home}/want"
    out="$(boot_width_repair "${sf}" "${home}")"
    if ! diff -u "${home}/want" "${home}/.grok/config.toml" >&2; then
      printf 'FAIL: %s: the repaired config is not the fixture with its one width changed\n' \
        "${sf}" >&2
      return 1
    fi
    want="warning: subagents width 4 was below the fleet's 15 this render echoes - boot rewrote max_concurrent to 15; a deliberately narrow width sets both grok_subagent_max_concurrent and grok_swarm_width (docs/troubleshooting.md#the-rendered-width-is-below-fleet-width)"
    if [[ "${out}" != "${want}" ]]; then
      printf 'FAIL: %s: the repaired boot printed [%s], not the one warning it owes\n' \
        "${sf}" "${out}" >&2
      return 1
    fi

    # The repair's twin obligation: the CLI strips the echo from the profile at
    # session start, so the same figure parks beside it in the sidecar, in the
    # echo's own comment form, for every out-of-boot reader of the width.
    if [ ! -f "${home}/.grok/.fleet-width" ]; then
      printf 'FAIL: %s: the repaired boot parked no fleet-width sidecar\n' "${sf}" >&2
      return 1
    fi
    if [[ "$(cat "${home}/.grok/.fleet-width")" != '# fleet-width: 15' ]]; then
      printf 'FAIL: %s: the parked sidecar is [%s], not the echo it carries\n' \
        "${sf}" "$(cat "${home}/.grok/.fleet-width")" >&2
      return 1
    fi

    # The two-shape render: the template now appends the derivation note in
    # parentheses when one is set, and the repair has to read the leading integer
    # off that line too - the width is still the figure the echo carries, and the
    # file is still the fixture with its one width changed.
    home="${BATS_TEST_TMPDIR}/${twin}-parenthetical"
    mkdir -p "${home}/.grok"
    printf '%s\n' '# managed-by: evo-t1-coder-stack' '[subagents]' 'enabled = true' \
      '# fleet-width: 15 (3 boxes x PARALLEL 8)' 'max_concurrent = 4' '' '[subagents.models]' \
      'general-purpose = "agent-swarm"' >"${home}/.grok/config.toml"
    printf '%s\n' '# managed-by: evo-t1-coder-stack' '[subagents]' 'enabled = true' \
      '# fleet-width: 15 (3 boxes x PARALLEL 8)' 'max_concurrent = 15' '' '[subagents.models]' \
      'general-purpose = "agent-swarm"' >"${home}/want"
    out="$(boot_width_repair "${sf}" "${home}")"
    if ! diff -u "${home}/want" "${home}/.grok/config.toml" >&2; then
      printf 'FAIL: %s: the parenthetical echo did not repair to its own width\n' \
        "${sf}" >&2
      return 1
    fi
    if [[ "${out}" != "${want}" ]]; then
      printf 'FAIL: %s: the parenthetical repair printed [%s], not the one warning it owes\n' \
        "${sf}" "${out}" >&2
      return 1
    fi

    # Bonus: the old parse also tolerated a trailing comment after the figure, and
    # the leading-integer read keeps that form feeding the repair.
    home="${BATS_TEST_TMPDIR}/${twin}-trailing"
    mkdir -p "${home}/.grok"
    printf '%s\n' '[subagents]' '# fleet-width: 15 # a comment after the figure' \
      'max_concurrent = 4' >"${home}/.grok/config.toml"
    out="$(boot_width_repair "${sf}" "${home}")"
    require_fixed "the trailing-comment form still feeds the repair" \
      'max_concurrent = 15' "${home}/.grok/config.toml" || return 1
    require_in "and still warns" '^warning: subagents width 4 was below' "${out}" || return 1

    # The CLI reads the first width of the table, so the first is the one rewritten:
    # a duplicate below it is a second number nobody reads, and healing that one would
    # leave the stuck width in place while the boot claimed the repair ran.
    home="${BATS_TEST_TMPDIR}/${twin}-dup"
    mkdir -p "${home}/.grok"
    printf '%s\n' '[subagents]' '# fleet-width: 15' 'max_concurrent = 4' \
      'max_concurrent = 8' >"${home}/.grok/config.toml"
    out="$(boot_width_repair "${sf}" "${home}")"
    require_count "the first width of the table is the one rewritten" 1 \
      '^max_concurrent = 15$' "${home}/.grok/config.toml" || return 1
    require_fixed "the duplicate under it is left as it was" \
      'max_concurrent = 8' "${home}/.grok/config.toml" || return 1
    require_in "the warning names the width the CLI would have read" \
      '^warning: subagents width 4 was below' "${out}" || return 1

    # A comment after the header is still that header: sub_prog normalizes it away, and
    # the repair's own table selection has to normalize it the same way or the two
    # passes read two different tables and the warning names a width it never fixed.
    home="${BATS_TEST_TMPDIR}/${twin}-commented"
    mkdir -p "${home}/.grok"
    printf '%s\n' '[subagents] # grouped under the header comment' \
      '# fleet-width: 15' 'max_concurrent = 4' >"${home}/.grok/config.toml"
    out="$(boot_width_repair "${sf}" "${home}")"
    require_fixed "a commented header still selects the table" \
      'max_concurrent = 15' "${home}/.grok/config.toml" || return 1
    require_in "and still warns" '^warning: subagents width 4 was below' "${out}" || return 1

    # The sidecar's own contract, in the one state it does not repair: a healthy
    # render (the width already at the echo) still parks the figure, silently, and
    # a render that never wrote the echo line parks nothing, so the reader falls
    # back to the sidecar only where a boot actually wrote one.
    home="${BATS_TEST_TMPDIR}/${twin}-sidecar"
    mkdir -p "${home}/.grok"
    printf '%s\n' '# managed-by: evo-t1-coder-stack' '[subagents]' 'enabled = true' \
      '# fleet-width: 15' 'max_concurrent = 15' >"${home}/.grok/config.toml"
    out="$(boot_width_repair "${sf}" "${home}")"
    if [ ! -f "${home}/.grok/.fleet-width" ]; then
      printf 'FAIL: %s: the healthy render parked no fleet-width sidecar\n' "${sf}" >&2
      return 1
    fi
    if [[ "$(cat "${home}/.grok/.fleet-width")" != '# fleet-width: 15' ]]; then
      printf 'FAIL: %s: the parked sidecar is [%s], not the echo it carries\n' \
        "${sf}" "$(cat "${home}/.grok/.fleet-width")" >&2
      return 1
    fi
    if [ -n "${out}" ]; then
      printf 'FAIL: %s: the sidecar write is silent, got [%s]\n' "${sf}" "${out}" >&2
      return 1
    fi

    home="${BATS_TEST_TMPDIR}/${twin}-sidecar-absent"
    mkdir -p "${home}/.grok"
    printf '%s\n' '# managed-by: evo-t1-coder-stack' '[subagents]' 'enabled = true' \
      'max_concurrent = 15' >"${home}/.grok/config.toml"
    out="$(boot_width_repair "${sf}" "${home}")"
    if [ -e "${home}/.grok/.fleet-width" ]; then
      printf 'FAIL: %s: a render without the echo parked a sidecar anyway\n' "${sf}" >&2
      return 1
    fi
    if [ -n "${out}" ]; then
      printf 'FAIL: %s: a render without the echo prints nothing, got [%s]\n' \
        "${sf}" "${out}" >&2
      return 1
    fi
  done
}

# fleet_probe_block <startup> - the drift probe alone, lifted out of the shipped
# twin: from the function opener to the first line that closes it. The template
# spells a literal dollar as a doubled one, so the lift unescapes it the way the
# render does, and the bytes that run at boot are the bytes this suite executes.
fleet_probe_block() {
  awk '/^fleet_probe\(\) \{/ { f = 1 } f { print } f && /^\}/ { exit }' "$1" |
    sed 's|\$\$|$|g'
}

# boot_fleet_probe <startup> <scratch> <body-file|- > <curl-rc> <key|- > - run
# the lifted probe with <scratch> as $HOME over the config the test laid there,
# with curl stubbed to answer from <body-file> or to exit <curl-rc>, and print
# the boot line the probe leaves. A key of - unsets LITELLM_API_KEY for the
# no-key path; the base URL is a stub, since the curl it builds never reaches
# the network.
boot_fleet_probe() {
  local driver="${BATS_TEST_TMPDIR}/fleet-probe.sh"
  {
    printf 'boot_note() { printf "note: %%s\\n" "$1"; }\n'
    printf 'boot_warn() { printf "warning: %%s\\n" "$1"; }\n'
    printf 'curl() { if [ -f "${FLEET_PROBE_BODY:-}" ]; then cat "${FLEET_PROBE_BODY}"; else exit "${FLEET_PROBE_RC:-7}"; fi; }\n'
    fleet_probe_block "$1"
    printf 'fleet_probe\n'
  } >"${driver}"
  if [ "${5:-}" = "-" ]; then
    (
      unset LITELLM_API_KEY
      HOME="$2" FLEET_PROBE_BODY="${3}" FLEET_PROBE_RC="${4}" \
        LITELLM_BASE_URL='http://stub.example' bash "${driver}"
    )
  else
    (
      HOME="$2" FLEET_PROBE_BODY="${3}" FLEET_PROBE_RC="${4}" \
        LITELLM_BASE_URL='http://stub.example' LITELLM_API_KEY='probe-key' \
        bash "${driver}"
    )
  fi
}

# expect_probe <label> <want-line|-> <startup> <home> <body> <curl-rc> <key> -
# run the probe once and hold it to the fail-open contract as a pair: the one
# boot line it owes (nothing, where the line is -) and a clean exit.
expect_probe() {
  local label="$1" want="$2" sf="$3" home="$4" out
  if ! out="$(boot_fleet_probe "${sf}" "${home}" "${5}" "${6}" "${7}")"; then
    printf 'FAIL: %s: the probe did not exit clean\n' "${label}" >&2
    return 1
  fi
  if [[ "${want}" = "-" ]]; then
    [[ -z "${out}" ]] || {
      printf 'FAIL: %s: printed [%s], owed nothing\n' "${label}" "${out}" >&2
      return 1
    }
  elif [[ "${out}" != "${want}" ]]; then
    printf 'FAIL: %s: printed [%s], owed [%s]\n' "${label}" "${out}" "${want}" >&2
    return 1
  fi
  return 0
}

@test "grok_profile: the boot probe prices the live fleet against the baked note" {
  # The push bakes the box count into the fleet-width line's parenthetical, and
  # the probe is the one boot line that says when the fleet moved since: it
  # counts the agent-swarm-spark- deployments the proxy serves and compares the
  # count to the baked figure. Fail-open is the contract, so every path answers
  # one boot line and a clean exit, and the bytes that run at boot are the bytes
  # this suite executes off the twin.
  local twin sf block home body5 body3 junk
  for twin in workspace devcontainer; do
    sf="$(twin_file "${twin}" startup.sh.tftpl)"
    block="$(fleet_probe_block "${sf}")"
    require_in "the endpoint is the one that carries deployment identities" \
      '/v1/model/info' "${block}" || return 1
    require_in "the predicate is the swarm deployment's own identity" \
      'agent-swarm-spark-' "${block}" || return 1

    home="${BATS_TEST_TMPDIR}/${twin}-probe"
    mkdir -p "${home}/.grok"
    printf '%s\n' '[subagents]' 'enabled = true' \
      '# fleet-width: 24 (3 boxes x PARALLEL 8)' 'max_concurrent = 15' \
      >"${home}/.grok/config.toml"
    body5="${BATS_TEST_TMPDIR}/${twin}-live5.json"
    body3="${BATS_TEST_TMPDIR}/${twin}-live3.json"
    junk="${BATS_TEST_TMPDIR}/${twin}-junk"
    printf '%s\n' '{"data":[' \
      '{"model_info":{"id":"agent-swarm-spark-0"}},' \
      '{"model_info":{"id":"agent-swarm-spark-1"}},' \
      '{"model_info":{"id":"agent-swarm-spark-2"}},' \
      '{"model_info":{"id":"agent-swarm-spark-3"}},' \
      '{"model_info":{"id":"agent-swarm-spark-4"}}' \
      ']}' >"${body5}"
    printf '%s\n' '{"data":[' \
      '{"model_info":{"id":"agent-swarm-spark-0"}},' \
      '{"model_info":{"id":"agent-swarm-spark-1"}},' \
      '{"model_info":{"id":"agent-swarm-spark-2"}},' \
      '{"model_info":{"id":"other-model"}}' \
      ']}' >"${body3}"
    printf 'not json\n' >"${junk}"

    expect_probe "drift says so on one warning line" \
      'warning: fleet moved since push: baked 3 (3 boxes x PARALLEL 8), live 5 boxes - re-push the template and restart (host: bazelisk run //scripts:push-template)' \
      "${sf}" "${home}" "${body5}" 0 probe-key || return 1
    expect_probe "a match prints nothing" \
      '-' "${sf}" "${home}" "${body3}" 0 probe-key || return 1
    expect_probe "no key skips on one note line" \
      'note: fleet probe skipped (no key)' "${sf}" "${home}" "-" 7 - || return 1
    expect_probe "an unreachable proxy skips on one note line" \
      'note: fleet probe skipped (proxy unreachable)' \
      "${sf}" "${home}" "-" 7 probe-key || return 1
    expect_probe "an unparseable reply skips on one note line" \
      'note: fleet probe skipped (cannot parse reply)' \
      "${sf}" "${home}" "${junk}" 0 probe-key || return 1
  done
}

@test "grok_profile: the boot's width repair keeps a CRLF profile's line endings" {
  # An operator who edited the profile on a Windows host hands the boot a file whose
  # lines end in CRLF, and the repair emits a line of its own: the byte that closes it
  # has to be the byte the line it replaces closed with, or the healed file carries a
  # lone LF among CRLF lines. The shape is the one tests/bats/subagent-check.bats:3378
  # already feeds the advisory, and what is asserted here is the byte, not the text.
  local twin sf home out want n
  for twin in workspace devcontainer; do
    sf="$(twin_file "${twin}" startup.sh.tftpl)"
    home="${BATS_TEST_TMPDIR}/${twin}-crlf"
    mkdir -p "${home}/.grok"
    printf '# managed-by: evo-t1-coder-stack\r\n[subagents]\r\n# fleet-width: 15\r\nmax_concurrent = 4\r\n' \
      >"${home}/.grok/config.toml"
    printf '# managed-by: evo-t1-coder-stack\r\n[subagents]\r\n# fleet-width: 15\r\nmax_concurrent = 15\r\n' \
      >"${home}/want"
    out="$(boot_width_repair "${sf}" "${home}")"
    want="warning: subagents width 4 was below the fleet's 15 this render echoes - boot rewrote max_concurrent to 15; a deliberately narrow width sets both grok_subagent_max_concurrent and grok_swarm_width (docs/troubleshooting.md#the-rendered-width-is-below-fleet-width)"
    if [[ "${out}" != "${want}" ]]; then
      printf 'FAIL: %s: the CRLF repair printed [%s], not the one warning it owes\n' \
        "${sf}" "${out}" >&2
      return 1
    fi
    # Byte for byte: every CRLF still CRLF, and the one line that changed still closes
    # the way it opened. A lone-LF rewrite fails the cmp and reads 0 on the count.
    if ! cmp -s "${home}/want" "${home}/.grok/config.toml"; then
      printf 'FAIL: %s: the repaired CRLF profile is not the fixture with only its width changed, byte for byte\n' \
        "${sf}" >&2
      return 1
    fi
    n="$(count_match $'max_concurrent = 15\r' "${home}/.grok/config.toml")"
    if [[ "${n}" != "1" ]]; then
      printf 'FAIL: %s: %s line(s) of the repaired profile end in CR, expected 1\n' \
        "${sf}" "${n}" >&2
      return 1
    fi
  done
}

@test "grok_profile: the boot leaves a width at or above the fleet-width echo alone" {
  # Only a width BELOW the echo is repaired. Equal is the render agreeing with itself;
  # above is a wide width, which deepens the queue by choice and is the CLI's
  # commentary rather than the boot's. Both come out byte-for-byte unchanged and
  # silent, so the repair cannot quietly widen a wave an operator narrowed.
  local twin sf home out pair width fleet
  for twin in workspace devcontainer; do
    sf="$(twin_file "${twin}" startup.sh.tftpl)"
    for pair in '15 15' '20 15' '4 4'; do
      width="${pair%% *}"; fleet="${pair##* }"
      home="${BATS_TEST_TMPDIR}/${twin}-${width}-${fleet}"
      mkdir -p "${home}/.grok"
      printf '%s\n' '[subagents]' "# fleet-width: ${fleet}" \
        "max_concurrent = ${width}" >"${home}/.grok/config.toml"
      out="$(boot_width_repair "${sf}" "${home}")"
      if [[ -n "${out}" ]]; then
        printf 'FAIL: %s: width %s under echo %s printed [%s], and only a narrow width speaks\n' \
          "${sf}" "${width}" "${fleet}" "${out}" >&2
        return 1
      fi
      require_count "width ${width} under echo ${fleet} is left as it was" 1 \
        "^max_concurrent = ${width}\$" "${home}/.grok/config.toml" || return 1
    done
  done
}

@test "grok_profile: both startup twins carry the byte-identical width-repair block" {
  # The twins are independent payload copies everywhere except in a hunk one fault has
  # to answer the same way in both, and the width is one of those hunks: a boot that
  # healed the workspace twin and only warned in the devcontainer one would leave a
  # workspace stuck at a width the other had fixed. Byte-compared, and pinned to the
  # seam it sits on: below the file this boot re-materialized, above the writer-lane
  # advisory that reads the same table.
  local dir twin sf want n_materialized n_repair n_lanes
  dir="$(make_scratch)"
  want=""
  for twin in workspace devcontainer; do
    sf="$(twin_file "${twin}" startup.sh.tftpl)"
    width_repair_block "${sf}" >"${dir}/${twin}-repair"
    if [ ! -s "${dir}/${twin}-repair" ]; then
      printf 'FAIL: %s ships no "# width repair" block\n' "${sf}" >&2
      return 1
    fi
    require_fixed "the rewrite goes through a temp file" 'mktemp' "${dir}/${twin}-repair" || return 1
    require_fixed "the temp file is published by mv" \
      'mv "$sub_fixed" "$HOME/.grok/config.toml"' "${dir}/${twin}-repair" || return 1
    require_fixed "the published file keeps the mode the render gave it" \
      'chmod 600 "$HOME/.grok/config.toml"' "${dir}/${twin}-repair" || return 1
    require_absent "the advisory's note is replaced, not kept beside the repair" \
      'boot_note' "${dir}/${twin}-repair" || return 1
    if [ -z "${want}" ]; then
      want="$(cat "${dir}/${twin}-repair")"
    elif [[ "$(cat "${dir}/${twin}-repair")" != "${want}" ]]; then
      printf 'FAIL: the width-repair block is not identical in the two startup twins:\n%s:\n%s\n%s:\n%s\n' \
        "${TEMPLATES}/workspace/startup.sh.tftpl" "${want}" "${sf}" \
        "$(cat "${dir}/${twin}-repair")" >&2
      return 1
    fi
    # The repair answers a file this boot just wrote, so it has to sit under the
    # re-materialization and above the advisory that follows it.
    n_materialized="$(grep -nF 'boot_ok "config.toml re-materialized with the stack markers"' "${sf}" | cut -d: -f1)"
    n_repair="$(grep -nF '  # width repair:' "${sf}" | cut -d: -f1)"
    n_lanes="$(grep -nF 'writer-lane advisory' "${sf}" | cut -d: -f1)"
    if [[ -z "${n_materialized}" || -z "${n_repair}" || -z "${n_lanes}" ]]; then
      printf 'FAIL: %s: the re-materialization, the repair, or the writer-lane advisory is missing\n' \
        "${sf}" >&2
      return 1
    fi
    if [[ "${n_repair}" -le "${n_materialized}" || "${n_repair}" -ge "${n_lanes}" ]]; then
      printf 'FAIL: %s: the repair at line %s does not sit between the file re-materialized at %s and the writer-lane advisory at %s\n' \
        "${sf}" "${n_repair}" "${n_materialized}" "${n_lanes}" >&2
      return 1
    fi
  done
}

# table_slice <ere> <file> - the table whose header line matches the anchored <ere>,
# from that header through the first lone `]` that closes it. [permission] states its
# rules as TOML arrays rather than as blocks, so the closing bracket is the table's own
# edge; the header is matched in the file's words, the way hcl_block matches a block
# header, and never reconstructed.
table_slice() {
  awk -v hdr="$1" '
    !f && $0 ~ hdr { f = 1 }
    f { print }
    f && /^\][[:space:]]*$/ { exit }
  ' "$2"
}

# table_end_line <ere> <file> - the line number of the lone `]` that closes the table
# <ere> opens, and nothing when the table is absent.
table_end_line() {
  awk -v hdr="$1" '
    !f && $0 ~ hdr { f = 1 }
    f && /^\][[:space:]]*$/ { print NR; exit }
  ' "$2"
}

# line_of <ere> <file> - the line number of the first line matching <ere>, and nothing
# when no line does.
line_of() {
  grep -En -- "$1" "$2" | cut -d: -f1 | head -1
}

# lift_cli_carry_over <startup> <out> - write the CLI-owned-tables carry-over awk
# PROGRAM out of the shipped twin into <out>: the single-quoted argument of the `awk`
# call that copies the operator's [cli], [marketplace] and [privacy] tables across from
# the file this boot replaces. Lifted rather than retyped for the same reason the [ui]
# passes above are lifted - rewrite the alternation and this is the text that runs.
lift_cli_carry_over() {
  awk '
    !s && /^[[:space:]]*awk / && index($0, "f=1;print;next") { s = 1 }
    s {
      t = $0
      if (t ~ /[\\][[:space:]]*$/) { sub(/[[:space:]]*\\[[:space:]]*$/, "", t); buf = buf t; next }
      buf = buf t; fin = 1; exit
    }
    END { if (!fin) exit 1; print buf }
  ' "$1" | sed -e "s/^[^']*'//" -e "s/'[^']*\$//" >"$2"
  [ -s "$2" ]
}

@test "grok_profile: both config twins ask for every rule that loses work or leaves the machine" {
  # The ask list is the human-in-the-loop seam: these rules prompt even under
  # always-approve, so an entry that drifts out of the table stops prompting and the
  # command runs unattended. Each is pinned as the quoted rule the table holds - fixed
  # string, the quotes and the trailing comma included - so a comment that happens to
  # name the command cannot stand in for the rule, and no argument here is read as a
  # regex.
  local -a asks=(
    'Bash(git reset --hard*)'
    'Bash(git clean -*)'
    'Bash(git branch -D*)'
    'Bash(git push --delete*)'
    'Bash(git push *main)'
    'Bash(git push *master)'
    'Bash(git tag -d*)'
    'Bash(gh pr merge*)'
    'Bash(gh run cancel*)'
    'Bash(sudo *)'
    'Bash(docker volume rm*)'
    'Bash(docker system prune*)'
  )
  local twin cf dir table entry
  for twin in workspace devcontainer; do
    cf="$(twin_file "${twin}" grok-config.toml.tftpl)"
    dir="$(make_scratch)"
    table="${dir}/${twin}-ask"
    table_slice '^ask = \[$' "${cf}" >"${table}"
    if [ ! -s "${table}" ]; then
      printf 'FAIL: %s ships no ask = [ ... ] table\n' "${cf}" >&2
      return 1
    fi
    for entry in "${asks[@]}"; do
      require_fixed "${twin} asks for ${entry}" "\"${entry}\"," "${table}" || return 1
    done
  done
}

@test "grok_profile: the ask table sits between the deny and allow tables in both config twins" {
  # The three arrays are one precedence chain and the CLI reads them in the order the
  # file states them, so an ask rule moved above the deny table it depends on is not a
  # reordering, it is a rule that no longer answers. Pinned by line number: the deny
  # table's closing bracket, then the ask table's own two edges, then the allow open.
  local twin cf deny_close ask_open ask_close allow_open
  for twin in workspace devcontainer; do
    cf="$(twin_file "${twin}" grok-config.toml.tftpl)"
    deny_close="$(table_end_line '^deny = \[$' "${cf}")"
    ask_open="$(line_of '^ask = \[$' "${cf}")"
    ask_close="$(table_end_line '^ask = \[$' "${cf}")"
    allow_open="$(line_of '^allow = \[$' "${cf}")"
    if [[ -z "${deny_close}" || -z "${ask_open}" || -z "${ask_close}" || -z "${allow_open}" ]]; then
      printf 'FAIL: %s: the deny, ask, or allow table is missing (deny close %s, ask %s-%s, allow open %s)\n' \
        "${cf}" "${deny_close}" "${ask_open}" "${ask_close}" "${allow_open}" >&2
      return 1
    fi
    if [[ "${deny_close}" -ge "${ask_open}" || "${ask_open}" -ge "${ask_close}" || "${ask_close}" -ge "${allow_open}" ]]; then
      printf 'FAIL: %s: the ask table at %s-%s does not sit between the deny close at %s and the allow open at %s\n' \
        "${cf}" "${ask_open}" "${ask_close}" "${deny_close}" "${allow_open}" >&2
      return 1
    fi
  done
}

@test "grok_profile: both config twins deny the five shapes that reach a shared branch unreviewed" {
  # deny outranks ask and outranks allow, so these five are the only ones that still
  # refuse under always-approve: the rewrite paths, the forced refspec pushes, and the
  # force flags in trailing position, the order a refspec push uses. An entry that
  # leaves the deny table moves to the operator's discretion, which is a policy change
  # and not a formatting one. Pinned as the quoted rules the table holds.
  local -a denies=(
    'Bash(git push -f*)'
    'Bash(git push --force*)'
    'Bash(git push --force-with-lease*)'
    'Bash(git push * --force*)'
    'Bash(git push * +*)'
  )
  local twin cf dir table entry
  for twin in workspace devcontainer; do
    cf="$(twin_file "${twin}" grok-config.toml.tftpl)"
    dir="$(make_scratch)"
    table="${dir}/${twin}-deny"
    table_slice '^deny = \[$' "${cf}" >"${table}"
    if [ ! -s "${table}" ]; then
      printf 'FAIL: %s ships no deny = [ ... ] table\n' "${cf}" >&2
      return 1
    fi
    for entry in "${denies[@]}"; do
      require_fixed "${twin} denies ${entry}" "\"${entry}\"," "${table}" || return 1
    done
  done
}

@test "grok_profile: the carry-over keeps the operator's [privacy] ack across a re-render" {
  # [privacy] rides the CLI-owned carry-over beside [cli] and [marketplace], and the ack
  # is the whole reason it is named there: a table the carry-over does not name is
  # dropped when this boot replaces the file, so the opt-out banner returns and asks
  # again. The pass is lifted out of the twin and EXECUTED over a fixture carrying all
  # three owned tables and one unowned one, so the alternation is proven rather than
  # grepped for - an [privacy] that survives by falling out of the pattern instead of
  # being named in it goes red here.
  local twin sf dir op out
  for twin in workspace devcontainer; do
    sf="$(twin_file "${twin}" startup.sh.tftpl)"
    dir="$(make_scratch)"
    if ! lift_cli_carry_over "${sf}" "${dir}/carry.awk"; then
      printf 'FAIL: %s: no CLI-owned-tables carry-over awk to lift\n' "${sf}" >&2
      return 1
    fi
    op="${dir}/operator"
    printf '%s\n' '[cli]' 'default_model = "agent"' '' '[marketplace]' 'enabled = true' '' \
      '[privacy]' 'privacy_banner_acked = true' '' '[foo]' 'unowned = true' >"${op}"
    out="${dir}/carried"
    awk -f "${dir}/carry.awk" "${op}" >"${out}"
    require_fixed "the [cli] table rides across" '[cli]' "${out}" || return 1
    require_fixed "the [marketplace] table rides across" '[marketplace]' "${out}" || return 1
    require_fixed "the [privacy] table rides across" '[privacy]' "${out}" || return 1
    require_fixed "the carried ack survives a re-render" 'privacy_banner_acked = true' "${out}" || return 1
    require_absent "the unowned [foo] table is dropped" '^\[foo\]' "${out}" || return 1
    require_absent "the dropped table's own key goes with it" 'unowned = true' "${out}" || return 1
    python3 -c 'import tomllib,sys; tomllib.load(open(sys.argv[1],"rb"))' "${out}" || {
      printf 'FAIL: %s: the carried tables are not valid TOML:\n%s\n' "${sf}" "$(cat "${out}")" >&2
      return 1
    }
  done
}

@test "grok_profile: both config twins point the ask seam at the page that documents it" {
  # The comment above [permission] explains the mode; the pointer line is where an
  # operator reading the rendered config goes to read the precedence itself. Both twins
  # are independent payload copies, so a pointer added to one alone leaves the other
  # answering with a question.
  local twin cf
  for twin in workspace devcontainer; do
    cf="$(twin_file "${twin}" grok-config.toml.tftpl)"
    require_fixed "${twin} points at the ask-seam page" \
      '# The ask seam and the deny/ask/allow precedence are documented in docs/coder-templates.md.' \
      "${cf}" || return 1
  done
}

@test "grok_profile: docs/coder-templates.md states the ask precedence both twins point at" {
  # The pointer above is only true if the page it names carries the three claims: that an
  # ask rule on a shell command prompts under always-approve, that the other ask rules
  # do not, and the order the three tables answer in. Pinned as the sentences
  # themselves, so a rewrite that keeps the meaning but drops the seam's name is a doc
  # edit this suite makes visible.
  local page
  page="${REPO_ROOT}/docs/coder-templates.md"
  require_page "${page}" || return 1
  require_fixed "the page states that a shell-command ask rule prompts under always-approve" \
    'An ask rule on a shell command prompts even under always-approve' "${page}" || return 1
  require_fixed "the page states that the other ask rules do not prompt under always-approve" \
    'Other, non-shell ask rules do not prompt under always-approve' "${page}" || return 1
  require_fixed "the page states the order deny, ask, allow answer in" \
    'deny outranks ask, and ask outranks allow' "${page}" || return 1
}
