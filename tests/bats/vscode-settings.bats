#!/usr/bin/env bats
#
# ## vscode-settings.bats — the shared code-server User settings seed.
#
# The desktop settings dump is adapted for this stack and checked in. The
# seed must stay free of desktop paths and secrets, both template copies must
# stay byte-identical, and the startup twins each copy it once onto the
# per-owner volume, while the dev-container template's code-server fork
# merges it into the dev container's private copy only while the toggle is on.
# The startup script's two merge branches (jq, then the python3 fallback) are
# lifted out of the shipped twin and executed over one fixture, so the two
# implementations of the precedence are held to the same result. The stage-5
# block that stages that payload is lifted out of both twins and run too, since
# counting the inlines says nothing about whether either destination is written.
# Running it with one destination blocked proves the two writes stay independent:
# the payload is staged in the home, outside both directories.
#
# Usage: bazelisk test //tests:bats_vscode_settings_test   (from any cwd)
# Safety: reads the two template dirs; writes only inside the per-test scratch
# tree, which is where the two merge branches are executed.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
}

# lift_jq_merge <startup> - print the jq program of the shipped merge branch,
# which is the single-quoted argument on the line running `jq -s`. Lifting it
# instead of retyping it is the point: a rewrite of the twin is what runs here.
lift_jq_merge() {
  local line q
  q="'"
  line="$(grep -F '(.[0] * .[1])' "$1" | head -n 1)"
  [ -n "${line}" ] || return 1
  line="${line#*"$q"}"
  line="${line%%"$q"*}"
  [ -n "${line}" ] || return 1
  printf '%s' "${line}"
}

# lift_python_merge <startup> - print the source of the shipped python3 fallback,
# which is the single-quoted -c argument of the SETTINGS_OUT= line. That line is
# the merge, not the SETTINGS_PATH seed check further up the script. The program
# carries no single quote of its own, so the outer pair is unambiguous.
lift_python_merge() {
  local line q
  q="'"
  line="$(grep -F 'SETTINGS_OUT=' "$1" | grep -F "python3 -c '" | head -n 1)"
  [ -n "${line}" ] || return 1
  line="${line#*python3 -c }"
  line="${line#*"$q"}"
  line="${line%%"$q"*}"
  [ -n "${line}" ] || return 1
  printf '%s' "${line}"
}

# lift_editor_stage <startup> - print the whole shipped stage-5 block, from its
# boot_stage line up to the line before the Grok Build config stage. The two
# destinations, the single inlined payload and the symlink refusal all live inside
# that range, and only running it proves the staged shape writes them.
lift_editor_stage() {
  local block
  block="$(awk '/^boot_stage 5 "editor settings"$/{f=1} /^# --- Grok Build config/{f=0} f' "$1")"
  [ -n "${block}" ] || return 1
  printf '%s' "${block}"
}

# stage5_harness <dest> <payload> <startup> - write that block into <dest> as a script
# that runs on its own: the boot logger's narration and the shipped reseed predicate
# (templates/workspace/startup.sh.tftpl:83, mirrored rather than approximated) in
# front of it, the render's $${ escape unfolded back into a shell expansion, and the
# body's one ${vscode_settings} interpolation replaced by the bytes of <payload>.
# The block itself is lifted and never rewritten.
stage5_harness() {
  local dest="${1:-}" payload="${2:-}" startup="${3:-}" body
  [ -n "${dest}" ] && [ -f "${payload}" ] && [ -f "${startup}" ] || return 1
  body="$(lift_editor_stage "${startup}")" || return 1
  cat >"${dest}" <<'VSCODE_STAGE5_STUBS'
boot_stage() { :; }
boot_ok() { printf 'ok: %s\n' "$*"; }
boot_warn() { printf 'warning: %s\n' "$*"; }
boot_note() { printf 'note: %s\n' "$*"; }
boot_err() { printf 'error: %s\n' "$*"; }
stack_seed_wanted() {
  if [ -L "$1" ]; then
    boot_warn "refusing to write: $1 is a symlink"
  elif [ -f "$1" ] && ! grep -qs 'managed-by: evo-t1-coder-stack' "$1" \
    && ! grep -qs '"__evoT1Stack": true' "$1"; then
    boot_note "$1 carries no evo-t1-coder-stack marker"
  else
    return 0
  fi
  return 1
}
VSCODE_STAGE5_STUBS
  sed 's/\$\${/${/g' <<<"${body}" \
    | awk -v marker='${vscode_settings}' -v f="${payload}" '
        $0 == marker { while ((getline line < f) > 0) print line; close(f); next }
        { print }' >>"${dest}"
  # A marker left standing means the splice missed and the body would heredoc
  # literal Terraform text into the fixture.
  if grep -qxF '${vscode_settings}' "${dest}"; then
    return 1
  fi
}

@test "settings: the two settings.json.tftpl copies are byte-identical" {
  local a="${REPO_ROOT}/templates/workspace/settings.json.tftpl"
  local b="${REPO_ROOT}/templates/devcontainer/settings.json.tftpl"
  [[ -f "${a}" && -f "${b}" ]]
  cmp -s "${a}" "${b}"
}

@test "settings: the seed is JSON once Terraform escapes are unfolded" {
  local seed="${REPO_ROOT}/templates/workspace/settings.json.tftpl"
  # $${workspaceFolder} is how the tftpl emits a VS Code substitution.
  # ${litellm_url} is a real Terraform interpolation and stays as text here.
  local unfolded
  unfolded="$(sed 's/\$\${/${/g' "${seed}")"
  printf '%s' "${unfolded}" | python3 -c 'import json,sys; json.load(sys.stdin)'
}

@test "settings: shell-integration decorations are off, because tmux swallows their marks" {
  local seed="${REPO_ROOT}/templates/workspace/settings.json.tftpl"
  # The decorations are drawn from OSC 133 "command started / finished" marks, and an
  # unwrapped OSC reaches no tmux client under any allow-passthrough value (measured in
  # the tmux seed's own reasoning): tmux drops them on the floor. So for the default
  # tmux profile xterm.js pays the per-line decoration pass to render nothing. The key
  # is global in VS Code, which is the honest trade here: a plain shell loses a gutter
  # marker, the tmux profile that every workspace opens by default stops repainting.
  assert_contains_file "no decoration pass for marks that never arrive" "${seed}" \
    '"terminal.integrated.shellIntegration.decorationsEnabled": "none"'
}

@test "settings: no desktop paths, personal words, or API key in the seed" {
  local seed="${REPO_ROOT}/templates/workspace/settings.json.tftpl"
  local banned
  for banned in \
    '/Users/' \
    'homebrew' \
    'parallels' \
    'kilo-code' \
    'toxicoder' \
    '/home/vscode' \
    'continue.continue' \
    'app.kilo.ai' \
    'prlctl' \
    'litellm_key' \
    'profiles.osx' \
    'spark0'; do
    run grep -F "${banned}" "${seed}"
    [ "${status}" -ne 0 ] || { echo "banned string ${banned} is in the seed" >&2; return 1; }
  done
}

@test "settings: coder terminal profiles and the LiteLLM endpoint stay" {
  local seed="${REPO_ROOT}/templates/workspace/settings.json.tftpl"
  local need
  for need in \
    'grok-build-terminal' \
    'vscode-terminal-tmux' \
    '${litellm_url}' \
    '"terminal.integrated.defaultProfile.linux": "tmux"' \
    '"python.defaultInterpreterPath": "/usr/bin/python3"' \
    '"chat.disableAIFeatures": true' \
    '"workbench.colorTheme": "${vscode_color_theme}"' \
    '$${workspaceFolder}'; do
    run grep -F "${need}" "${seed}"
    [ "${status}" -eq 0 ] || { echo "missing ${need} in the seed" >&2; return 1; }
  done
}

@test "settings: the client-load tuning keys land in both copies" {
  local a b f need n unfolded val
  a="${REPO_ROOT}/templates/workspace/settings.json.tftpl"
  b="${REPO_ROOT}/templates/devcontainer/settings.json.tftpl"
  for f in "${a}" "${b}"; do
    for need in \
      '"workbench.editor.limit.enabled": true' \
      '"workbench.editor.limit.value": 20' \
      '"workbench.editor.limit.excludeDirty": true' \
      '"editor.accessibilitySupport": "off"' \
      '"**/node_modules": true'; do
      run grep -F "${need}" "${f}"
      [ "${status}" -eq 0 ] || { echo "missing ${need} in ${f}" >&2; return 1; }
    done
    # The bazel glob is the one spelling both exclude objects share, so presence
    # alone cannot say which object holds it: the watcher and the search each
    # carry it once, so the count is two.
    n="$(grep -c -F '"**/bazel-*/**": true' "${f}")"
    [ "${n}" -eq 2 ] || { echo "the bazel glob is missing from one exclude object in ${f}" >&2; return 1; }
    # The [markdown] override already carries the ambiguousCharacters spelling,
    # so a text pin cannot tell the root default from it; the seed is read as
    # JSON and the root key checked directly.
    unfolded="$(sed 's/\$\${/${/g' "${f}")"
    val="$(printf '%s' "${unfolded}" | jq -r '."editor.unicodeHighlight.ambiguousCharacters"')"
    [ "${val}" = "false" ] || { echo "root editor.unicodeHighlight.ambiguousCharacters is ${val} in ${f}" >&2; return 1; }
  done
}

@test "settings: sticky scroll, bracket colorization, and git decorations are off in both copies" {
  local a b f need
  a="${REPO_ROOT}/templates/workspace/settings.json.tftpl"
  b="${REPO_ROOT}/templates/devcontainer/settings.json.tftpl"
  for f in "${a}" "${b}"; do
    for need in \
      '"editor.stickyScroll.enabled": false' \
      '"editor.bracketPairColorization.enabled": false' \
      '"editor.guides.bracketPairs": false' \
      '"git.decorations.enabled": false'; do
      run grep -F "${need}" "${f}"
      [ "${status}" -eq 0 ] || { echo "missing ${need} in ${f}" >&2; return 1; }
    done
  done
}

@test "settings: the model list names every alias the Grok config catalogues" {
  # The editor's model picker reads this array; it has to carry the Spark lane,
  # its three baked-thinking aliases, the unpinned swarm alias and both
  # fast-compaction twins, the turbo pair (agent-turbo and its conversational
  # twin deep-chat), the bench tiers, alongside the Arc fallbacks, or the
  # extensions offer aliases the rendered ~/.grok/config.toml does not define.
  # It is the same fifteen the workspace create form offers in
  # local.model_choices; the form's sixteenth entry, `switchyard`, is the
  # plugin-proxy door's public group name, so it stays out of the picker with
  # `agent-explore`, `agent-review`, `compaction-turbo` and `compaction-spark`,
  # being door- or router-selected, and with `agent-swarm-high` and
  # `agent-swarm-low`, being subagent lanes the push picks with
  # `--var grok_subagents_lane` rather than a session choosing.
  # `high` is baked now, but only by `agent-swarm-high`: the picker still
  # omits it, because the two child lanes are not session choices.
  local a b f need unfolded models
  a="${REPO_ROOT}/templates/workspace/settings.json.tftpl"
  b="${REPO_ROOT}/templates/devcontainer/settings.json.tftpl"
  for need in \
    '"agent"' '"agent-low"' '"agent-medium"' '"agent-xhigh"' '"agent-xhigh-fast"' \
    '"agent-swarm"' '"agent-swarm-fast"' \
    '"agent-turbo"' '"deep-chat"' '"bench"' '"bench-1"' '"bench-2"' \
    '"coder"' '"coder-fast"' '"chat"'; do
    run grep -F "${need}" "${a}"
    [ "${status}" -eq 0 ] || { echo "missing ${need} in ${a}" >&2; return 1; }
  done
  # The swarm aliases are the only ones that reach all three Spark boxes, so a
  # twin that lost either cannot fan a workspace out at all.
  for f in "${a}" "${b}"; do
    for need in '"agent-swarm"' '"agent-swarm-fast"'; do
      run grep -F "${need}" "${f}"
      [ "${status}" -eq 0 ] || { echo "missing ${need} in ${f}" >&2; return 1; }
    done
  done
  run grep -F '"agent-high"' "${a}"
  [ "${status}" -ne 0 ] || { echo "agent-high is not an alias this runtime bakes" >&2; return 1; }
  # Same array, both copies, in the pinned order.
  unfolded="$(sed 's/\$\${/${/g' "${a}")"
  models="$(printf '%s' "${unfolded}" | python3 -c \
    'import json,sys; print(" ".join(json.load(sys.stdin)["__evoT1StackModels"]))')"
  assert_eq "the seed's picker lists the fifteen session aliases, in order" \
    "agent agent-low agent-medium agent-xhigh agent-xhigh-fast agent-swarm agent-swarm-fast agent-turbo deep-chat bench bench-1 bench-2 coder coder-fast chat" "${models}"
  cmp -s "${a}" "${b}"
  # The keys that make the editor open on the folder the script pins: no
  # restored window, no startup editor.
  for need in '"window.restoreWindows": "none"' '"workbench.startupEditor": "none"'; do
    run grep -F "${need}" "${a}"
    [ "${status}" -eq 0 ] || { echo "missing ${need} in the seed" >&2; return 1; }
  done
}

@test "settings: both startups seed once and both mains mount the shared volume" {
  local startup main
  for startup in \
    "${REPO_ROOT}/templates/workspace/startup.sh.tftpl" \
    "${REPO_ROOT}/templates/devcontainer/startup.sh.tftpl"; do
    run grep -F 'shared_settings="$HOME/.shared/vscode/settings.json"' "${startup}"
    [ "${status}" -eq 0 ]
    # One shared predicate guards all six stack-owned writes; pin the call with
    # its target, not the old bare absent-file test.
    run grep -F 'if stack_seed_wanted "$shared_settings"; then' "${startup}"
    [ "${status}" -eq 0 ]
    # Empty named volumes are root:root 755; chown before the first write, and
    # do not run jq/python against a file the cat never created.
    run grep -F '$SUDO chown -R "$home_owner" "$HOME/.shared" "$HOME/.grok"' "${startup}"
    [ "${status}" -eq 0 ]
    # The payload is inlined once into the staged temp and cat'd to the shared volume,
    # so jq and python never run against a file the cat failed to create.
    run grep -F 'cat "$user_settings_new" >"$shared_settings"' "${startup}"
    [ "${status}" -eq 0 ]
    # Exactly one inline of that payload. This body is one execve argument, so a second
    # heredoc of the same payload is duplicate bytes against its ceiling, and the closing
    # marker line is what counts the inlines: one here, two if a copy comes back. A live
    # workspace died with E2BIG on the two-copy shape.
    run grep -cxF 'VSCODE_SETTINGS_EOF' "${startup}"
    [ "${output}" = "1" ] || {
      echo "${startup} inlines the settings payload ${output} times; the body is one" >&2
      echo "execve argument, and a second copy is the bytes that broke a live boot" >&2
      return 1
    }
    run grep -F 'the vscode-settings volume is not writable' "${startup}"
    [ "${status}" -eq 0 ]
    # The stack creates no symlink any more: settings.json is a real per-workspace
    # file staged in a temp and moved into place, and an operator symlink is left be.
    run grep -F 'ln -sfn "$shared_settings" "$user_settings"' "${startup}"
    [ "${status}" -ne 0 ] || { echo "${startup} still symlinks settings.json onto the shared volume" >&2; return 1; }
    run grep -F '$${user_settings}.pre-shared' "${startup}"
    [ "${status}" -ne 0 ] || { echo "${startup} still archives the real file on every boot" >&2; return 1; }
    run grep -F 'if [ -L "$user_settings" ]; then' "${startup}"
    [ "${status}" -eq 0 ]
    run grep -F 'the stack leaves it alone' "${startup}"
    [ "${status}" -eq 0 ]
    # Staged in the home, beside neither destination. A name derived from $user_settings
    # would put the temp inside the User directory, where an unwritable directory blocks
    # the shared write beside it; a bare mktemp would put it in TMPDIR, on another
    # filesystem, where the publish stops being a rename and a TMPDIR this boot cannot
    # write seeds nothing. Both shapes are refused below.
    run grep -F 'user_settings_new="$HOME/.staged-editor-settings.$$.tmp"' "${startup}"
    [ "${status}" -eq 0 ] || {
      echo "${startup} does not stage the payload in the home" >&2; return 1
    }
    run grep -F 'user_settings_new="$${user_settings}.tmp"' "${startup}"
    [ "${status}" -ne 0 ] || {
      echo "${startup} stages inside the User settings directory again" >&2; return 1
    }
    run grep -F 'user_settings_new="$(mktemp)"' "${startup}"
    [ "${status}" -ne 0 ] || {
      echo "${startup} stages through mktemp again, off the destination filesystem" >&2
      return 1
    }
    run grep -F 'mv -f "$user_settings_new" "$user_settings"' "${startup}"
    [ "${status}" -eq 0 ]
    # The python3 fallback is reached only when jq is absent, so its seam is
    # pinned here and its behaviour is executed by the merge test below.
    run grep -F 'SETTINGS_BASE="$user_settings_new" SETTINGS_OVERLAY="$shared_settings"' "${startup}"
    [ "${status}" -eq 0 ]
    run grep -F 'SETTINGS_OUT="$${user_settings_new}.m"' "${startup}"
    [ "${status}" -eq 0 ]
    # The theme re-assert on the jq path; the python path's own re-assert is
    # proved behaviourally, so a rewrite of that lambda cannot slip past.
    run grep -F '"workbench.colorTheme": (.[0]["workbench.colorTheme"]' "${startup}"
    [ "${status}" -eq 0 ]
    run grep -F '$${LITELLM_API_KEY:-}' "${startup}"
    [ "${status}" -eq 0 ]
  done
  for main in \
    "${REPO_ROOT}/templates/workspace/main.tf" \
    "${REPO_ROOT}/templates/devcontainer/main.tf"; do
    run grep -F 'vscode-settings-${data.coder_workspace_owner.me.id}' "${main}"
    [ "${status}" -eq 0 ]
    run grep -F 'container_path = "/home/coder/.shared/vscode"' "${main}"
    [ "${status}" -eq 0 ]
    run grep -F 'litellm_key = var.litellm_key' "${main}"
    [ "${status}" -ne 0 ]
  done
}

@test "settings: both merge branches execute to one deep merge with the render's theme last" {
  # The jq path and the python3 fallback are two independent implementations of
  # one precedence, and only one of them runs on any given boot. So both programs
  # are lifted out of the shipped workspace twin and EXECUTED over the same
  # fixture, then held to the same object: the render's theme wins over the
  # overlay's, the overlay wins inside a nested object, a key either side holds
  # alone survives, and neither path may flatten the nested object.
  local startup dir jq_prog py_prog base overlay jq_out py_out jq_canon py_canon f
  startup="${REPO_ROOT}/templates/workspace/startup.sh.tftpl"
  dir="$(make_scratch)"
  if ! jq_prog="$(lift_jq_merge "${startup}")"; then
    echo "no jq merge branch to lift out of ${startup}" >&2
    return 1
  fi
  if ! py_prog="$(lift_python_merge "${startup}")"; then
    echo "no python3 merge branch to lift out of ${startup}" >&2
    return 1
  fi
  base="${dir}/base.json"
  overlay="${dir}/overlay.json"
  cat >"${base}" <<'SETTINGS_BASE_JSON'
{"workbench.colorTheme": "Grokked", "workbench.colorCustomizations": {"editor.background": "#111111", "statusBar.background": "#222222"}, "operator.kept": 1}
SETTINGS_BASE_JSON
  cat >"${overlay}" <<'SETTINGS_OVERLAY_JSON'
{"workbench.colorTheme": "Monokai", "workbench.colorCustomizations": {"editor.background": "#999999"}, "operator.added": 2}
SETTINGS_OVERLAY_JSON
  jq_out="${dir}/jq.json"
  py_out="${dir}/python.json"
  jq -s "${jq_prog}" "${base}" "${overlay}" >"${jq_out}"
  SETTINGS_BASE="${base}" SETTINGS_OVERLAY="${overlay}" SETTINGS_OUT="${py_out}" \
    python3 -c "${py_prog}"
  [ -s "${py_out}" ] || { echo "the python3 branch wrote nothing to ${py_out}" >&2; return 1; }
  # One object from both paths. A shallow {**b,**o} fallback fails here first.
  jq_canon="$(jq -S -c . "${jq_out}")"
  py_canon="$(jq -S -c . "${py_out}")"
  [ "${jq_canon}" = "${py_canon}" ] || {
    echo "the two merge branches disagree:"
    echo "  jq     ${jq_canon}" >&2
    echo "  python ${py_canon}" >&2
    return 1
  }
  # Each precedence rule, checked on both paths. jq reads a dotted key as a path,
  # so every one of these is quoted as a single key.
  for f in "${jq_out}" "${py_out}"; do
    [ "$(jq -r '."workbench.colorTheme"' "${f}")" = "Grokked" ] || {
      echo "${f}: the shared overlay vetoed this workspace's own theme" >&2
      return 1
    }
    [ "$(jq -r '."workbench.colorCustomizations"."editor.background"' "${f}")" = "#999999" ] || {
      echo "${f}: the overlay did not win inside workbench.colorCustomizations" >&2
      return 1
    }
    [ "$(jq -r '."workbench.colorCustomizations"."statusBar.background"' "${f}")" = "#222222" ] || {
      echo "${f}: the merge flattened the nested object" >&2
      return 1
    }
    [ "$(jq -r '."operator.added"' "${f}")" = "2" ] || {
      echo "${f}: an overlay-only key was dropped" >&2
      return 1
    }
    [ "$(jq -r '."operator.kept"' "${f}")" = "1" ] || {
      echo "${f}: a render-only key was dropped" >&2
      return 1
    }
  done
}

@test "settings: stage 5 executes out of both twins and lands the payload twice" {
  # The pins above count the inlines and the merge test below runs the two programs.
  # This runs the block's own control flow out of BOTH twins: the staged file is what
  # reaches each destination, so a body that dropped the cat to one of them is red.
  local startup home outside_dir script payload shared user outside f mode
  for startup in \
    "${REPO_ROOT}/templates/workspace/startup.sh.tftpl" \
    "${REPO_ROOT}/templates/devcontainer/startup.sh.tftpl"; do
    home="$(make_scratch)"
    outside_dir="$(make_scratch)"
    payload="${home}/payload.json"
    cat >"${payload}" <<'VSCODE_STAGE5_FIXTURE'
{"workbench.colorTheme": "Grokked", "workbench.editor.limit.value": 20, "operator.seeded": true}
VSCODE_STAGE5_FIXTURE
    if ! stage5_harness "${home}/stage5.sh" "${payload}" "${startup}"; then
      echo "no runnable stage-5 block to build out of ${startup}" >&2
      return 1
    fi
    script="${home}/stage5.sh"
    shared="${home}/.shared/vscode/settings.json"
    user="${home}/.local/share/code-server/User/settings.json"
    run env -u LITELLM_API_KEY HOME="${home}" bash -u "${script}"
    [ "${status}" -eq 0 ] || { echo "stage 5 of ${startup} exited ${status}: ${output}" >&2; return 1; }
    # The publish's success line has to appear on a healthy home. Without this the suite
    # stays green with the guard's condition deleted: every other assertion here reads
    # the destinations, and only the failure test below reads the words.
    printf '%s' "${output}" | grep -q 'the code-server user settings refreshed' || {
      echo "${startup}: a healthy publish reported nothing (${output})" >&2
      return 1
    }
    for f in "${shared}" "${user}"; do
      [ -f "${f}" ] || { echo "${startup}: ${f} was never written" >&2; return 1; }
      mode="$(stat -c %a "${f}")"
      jq -e . "${f}" >/dev/null 2>&1 || { echo "${startup}: ${f} is not JSON" >&2; return 1; }
      [ "${mode}" = "600" ] || { echo "${startup}: ${f} is ${mode}, not 600" >&2; return 1; }
    done
    # The user file is the payload folded with the shared overlay, and jq rewrites the
    # formatting on the way through, so it is held to the fixture as one JSON object.
    [ "$(jq -S -c . "${user}")" = "$(jq -S -c . "${payload}")" ] || {
      echo "${startup}: the user settings are not the inlined payload" >&2
      return 1
    }
    # The staged file is moved, never left: no scratch beside either destination.
    [ -z "$(find "${home}" -name '*.tmp' -print -quit)" ] || {
      echo "${startup}: a .tmp file was left behind" >&2
      return 1
    }
    # Second run: a symlink where the user settings belong is the operator's own, and
    # the block has to leave it pointing at the file outside this tree.
    outside="${outside_dir}/outside.json"
    printf '{"operator.outside": true}\n' >"${outside}"
    rm -f "${user}"
    ln -s "${outside}" "${user}"
    run env -u LITELLM_API_KEY HOME="${home}" bash -u "${script}"
    [ "${status}" -eq 0 ] || { echo "the symlink run of ${startup} exited ${status}: ${output}" >&2; return 1; }
    [ "$(readlink "${user}")" = "${outside}" ] || { echo "${startup}: the stack replaced the operator's symlink" >&2; return 1; }
    [ "$(cat "${user}")" = "$(cat "${outside}")" ] || { echo "${startup}: the symlink no longer resolves to the operator's file" >&2; return 1; }
    [ -z "$(find "${home}" -name '*.tmp' -print -quit)" ] || {
      echo "${startup}: the symlink run left a .tmp behind" >&2
      return 1
    }
  done
}

@test "settings: an unwritable User directory does not block the shared seed" {
  # The two destinations are independent. A staged file named after the user settings
  # path would sit inside the User directory, so an unwritable directory there would
  # fail the staging and take the shared write down with it. This blocks exactly that
  # directory and holds the shared seed to landing anyway.
  local probe startup home run_dir payload shared
  probe="$(make_scratch)"
  chmod a-w "${probe}"
  if : >"${probe}/probe" 2>/dev/null; then
    chmod u+w "${probe}"
    skip "this sandbox writes into an a-w directory, so the block would prove nothing"
  fi
  chmod u+w "${probe}"

  for startup in \
    "${REPO_ROOT}/templates/workspace/startup.sh.tftpl" \
    "${REPO_ROOT}/templates/devcontainer/startup.sh.tftpl"; do
    home="$(make_scratch)"
    run_dir="$(make_scratch)"
    payload="${run_dir}/payload.json"
    # The theme key is what keeps the merge program from emitting nothing: its final
    # term is `// empty`, and X + empty produces no output at all, so a payload
    # without it would leave the user settings at zero bytes while the block reported
    # success. The shipped seed carries the key; the fixture has to as well.
    printf '{"workbench.colorTheme": "Grokked", "operator.seeded": true}\n' >"${payload}"
    if ! stage5_harness "${run_dir}/stage5.sh" "${payload}" "${startup}"; then
      echo "no runnable stage-5 block to build out of ${startup}" >&2
      return 1
    fi
    # Pre-created and blocked, so the block's own mkdir -p finds it already there.
    mkdir -p "${home}/.local/share/code-server/User"
    chmod a-w "${home}/.local/share/code-server/User"
    run env -u LITELLM_API_KEY HOME="${home}" bash -u "${run_dir}/stage5.sh"
    chmod u+w "${home}/.local/share/code-server/User"

    shared="${home}/.shared/vscode/settings.json"
    [ -f "${shared}" ] || {
      echo "${startup}: an unwritable User directory blocked the shared seed (${output})" >&2
      return 1
    }
    [ "$(jq -e '."operator.seeded"' "${shared}")" = "true" ] || {
      echo "${startup}: the shared seed is not the inlined payload" >&2
      return 1
    }
  done
}

@test "settings: a TMPDIR this boot cannot write costs neither destination" {
  # The staged file is staged in the home, so the block never consults TMPDIR. A bare
  # mktemp would have: an assignment from a failing mktemp yields an empty name under
  # this file's set -u, the heredoc then writes to an empty path, and both destinations
  # go unseeded while the block blames the vscode-settings volume for it.
  local startup home run_dir payload shared user
  for startup in \
    "${REPO_ROOT}/templates/workspace/startup.sh.tftpl" \
    "${REPO_ROOT}/templates/devcontainer/startup.sh.tftpl"; do
    home="$(make_scratch)"
    run_dir="$(make_scratch)"
    payload="${run_dir}/payload.json"
    printf '{"workbench.colorTheme": "Grokked", "operator.seeded": true}\n' >"${payload}"
    if ! stage5_harness "${run_dir}/stage5.sh" "${payload}" "${startup}"; then
      echo "no runnable stage-5 block to build out of ${startup}" >&2
      return 1
    fi
    run env -u LITELLM_API_KEY HOME="${home}" TMPDIR="${run_dir}/no-such-tmpdir" \
      bash -u "${run_dir}/stage5.sh"

    shared="${home}/.shared/vscode/settings.json"
    user="${home}/.local/share/code-server/User/settings.json"
    [ -s "${shared}" ] || {
      echo "${startup}: a broken TMPDIR blocked the shared seed (${output})" >&2
      return 1
    }
    [ -s "${user}" ] || {
      echo "${startup}: a broken TMPDIR blocked the user settings (${output})" >&2
      return 1
    }
    [ "$(jq -e '."operator.seeded"' "${user}")" = "true" ] || {
      echo "${startup}: the user settings are not the inlined payload" >&2
      return 1
    }
  done
}

@test "settings: a failed publish reports the failure and leaves no staged file" {
  # The publish is the last write and the only one that can fail on a directory this
  # block has already written through. While it went unchecked a failed mv still
  # printed the success line and left the staged file behind, and the merge above it
  # has already pulled the shared overlay's keys into that file, so what survived was
  # the overlay's content at the umask mode rather than a copy of an inert payload.
  # Staging inside the User directory failed the staging instead and left nothing, so
  # this blocks the directory and holds the block to reporting and cleaning up.
  local probe startup home run_dir payload staged
  probe="$(make_scratch)"
  chmod a-w "${probe}"
  if : >"${probe}/probe" 2>/dev/null; then
    chmod u+w "${probe}"
    skip "this sandbox writes into an a-w directory, so the block would prove nothing"
  fi
  chmod u+w "${probe}"

  for startup in \
    "${REPO_ROOT}/templates/workspace/startup.sh.tftpl" \
    "${REPO_ROOT}/templates/devcontainer/startup.sh.tftpl"; do
    home="$(make_scratch)"
    run_dir="$(make_scratch)"
    payload="${run_dir}/payload.json"
    printf '{"workbench.colorTheme": "Grokked", "operator.seeded": true}\n' >"${payload}"
    if ! stage5_harness "${run_dir}/stage5.sh" "${payload}" "${startup}"; then
      echo "no runnable stage-5 block to build out of ${startup}" >&2
      return 1
    fi
    # Pre-created and blocked, so the staging lands in the home and only the publish
    # into this directory can fail.
    mkdir -p "${home}/.local/share/code-server/User"
    chmod a-w "${home}/.local/share/code-server/User"
    run env -u LITELLM_API_KEY HOME="${home}" bash -u "${run_dir}/stage5.sh"
    chmod u+w "${home}/.local/share/code-server/User"

    if printf '%s' "${output}" | grep -q 'the code-server user settings refreshed'; then
      echo "${startup}: a failed publish still reported success (${output})" >&2
      return 1
    fi
    printf '%s' "${output}" | grep -q 'could not publish' || {
      echo "${startup}: a failed publish reported nothing (${output})" >&2
      return 1
    }
    # The shared seed is the one write that must still have landed: the failure is
    # scoped to the publish, and a block that took the shared write down with it would
    # pass the two checks above while seeding nothing.
    [ -f "${home}/.shared/vscode/settings.json" ] || {
      echo "${startup}: the failed publish took the shared seed down with it" >&2
      return 1
    }
    staged="$(find "${home}" -maxdepth 1 -name '.staged-editor-settings.*' -print -quit)"
    [ -z "${staged}" ] || {
      echo "${startup}: the failed publish left ${staged} behind" >&2
      return 1
    }
  done
}

@test "settings: workspace template does not hand the seed to the inlined code-server fork" {
  local main="${REPO_ROOT}/templates/workspace/main.tf"
  # The fork carries a seed (if any) in its script's SETTINGS_B64 line;
  # the workspace fork has none, because the startup script writes the real
  # settings.json there (render, then overlay, then the template's theme).
  run grep -F 'SETTINGS_B64' "${main}"
  [ "${status}" -ne 0 ]
  run grep -F 'machine_settings' "${main}"
  [ "${status}" -ne 0 ]
}

@test "settings: devcontainer merges the seed only while the dev container is on" {
  local main="${REPO_ROOT}/templates/devcontainer/main.tf"
  local cs="${REPO_ROOT}/templates/devcontainer/code-server.sh.tftpl"
  # The seed rides in templatefile's settings_b64, empty (so the shell
  # skips the whole seed/merge block) when the toggle is off.
  run grep -F 'settings_b64' "${main}"
  [ "${status}" -eq 0 ]
  run grep -F 'base64encode(jsonencode(local.vscode_module_settings))' "${main}"
  [ "${status}" -eq 0 ]
  run grep -F "SETTINGS_B64='\${settings_b64}'" "${cs}"
  [ "${status}" -eq 0 ]
  run grep -F 'machine_settings' "${main}"
  [ "${status}" -ne 0 ]
}
