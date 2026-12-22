#!/usr/bin/env bats
#
# ## coder-apps.bats — guardrails for the buttons Coder renders above an agent.
#
# Pins the two facts the troubleshooting and public-access pages describe. The
# editor button's icon is a private SVG inlined as a data URI, because Coder
# serves /icon/ only from its own bundled set and that set has no
# vscode-alt.svg; the same local also feeds coder_script.code_server, so
# dropping it moves the editor button and the script row together. The data
# URL has to stay at or under 256 characters: Coder v2.39 stores
# workspace_apps.icon as varchar(256), and a longer value fails templates
# push with pq: value too long for type character varying(256). The proxied
# editor app rides the path form (/@<owner>/<ws>.<agent>/apps/<slug>) on the coder
# hostname: subdomain stays false because nothing on this box publishes a
# wildcard origin, and share stays owner, so a working <service>-name subdomain
# never proves a failing app link worked. The bar otherwise carries only the
# terminal and the two GitHub buttons; the guard below keeps deleted host-service
# buttons from creeping back.
#
# Usage: bazelisk test //tests:bats_coder_apps_test   (from any cwd)
# Safety: reads templates/workspace/main.tf, templates/devcontainer/main.tf,
# both startup.sh.tftpl twins and templates/common/vscode-alt.svg; writes
# nothing to the repo. The folder-derivation case also evaluates the shipped
# locals in a scratch terraform console (no init, no provider) and skips when
# terraform is not on PATH.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
TEMPLATE_TWINS=()
CS_TFTPL_TWINS=()

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  TEMPLATE_TWINS=()
  CS_TFTPL_TWINS=()
  local tpl
  for tpl in "${REPO_ROOT}/templates/workspace/main.tf" "${REPO_ROOT}/templates/devcontainer/main.tf"; do
    [[ -f "${tpl}" ]] || skip "template payload is not reachable from ${REPO_ROOT}"
    TEMPLATE_TWINS+=("${tpl}")
  done
  for tpl in "${REPO_ROOT}/templates/workspace/code-server.sh.tftpl" "${REPO_ROOT}/templates/devcontainer/code-server.sh.tftpl"; do
    [[ -f "${tpl}" ]] || skip "code-server payload is not reachable from ${REPO_ROOT}"
    CS_TFTPL_TWINS+=("${tpl}")
  done
}

# Print the body of one coder_app block from one main.tf. An absent resource
# prints nothing, so every caller has to assert on the length as well as on the
# contents: a rename would otherwise read as a pass.
app_block() {
  sed -n "/^resource \"coder_app\" \"$2\" {/,/^}/p" "$1"
}

# Print code-server.sh.tftpl the way templatefile + Coder's agent parse it:
# templatefile interpolates ${editor_folder} / ${settings_b64} /
# ${code_server_version} and the only string escape is $${ → ${. Coder then
# runs that body as bash -c, so a two-dollar $$((waited + 1)) expands $$ to
# the PID.
hcl_code_server_script() {
  sed -e 's/\${editor_folder}/\/home\/coder\/workspace\/demo/g' \
    -e 's/\${settings_b64}//g' \
    -e 's/\${code_server_version}/9.9.9/g' \
    -e 's/\$\${/${/g' \
    "$1"
}

# Print the code_server_version local of one main.tf twin, bare (the release
# string the twin pins), or nothing when the twin stopped pinning the editor.
# The version itself belongs to the one literal the pin test below names.
code_server_pin() {
  grep -oE 'code_server_version[[:space:]]*=[[:space:]]*"[0-9]+\.[0-9]+\.[0-9]+"' "$1" |
    head -n 1 | sed -E 's/.*"([0-9.]+)".*/\1/'
}

@test "icon: both twins build the editor icon from the common SVG copy" {
  # filebase64() reads beside main.tf, so the icon only resolves while
  # templates/common/vscode-alt.svg exists and push-template stages it there.
  [ -f "${REPO_ROOT}/templates/common/vscode-alt.svg" ]
  for tpl in "${TEMPLATE_TWINS[@]}"; do
    run grep -F 'vscode_alt_icon = "data:image/svg+xml;base64,${filebase64("${path.module}/vscode-alt.svg")}"' "${tpl}"
    [ "${status}" -eq 0 ]
  done
}

@test "icon: the inlined data URL fits Coder's varchar(256) workspace_apps.icon column" {
  # filebase64() emits unwrapped standard base64 (4*ceil(n/3)); the prefix
  # data:image/svg+xml;base64, is 26 characters. A 5 KB SVG produced a ~7 k
  # character URL and died at insert agent app.
  local svg="${REPO_ROOT}/templates/common/vscode-alt.svg" bytes url_len
  [ -f "${svg}" ]
  bytes="$(wc -c <"${svg}")"
  bytes="${bytes//[!0-9]/}"
  url_len=$((4 * ((bytes + 2) / 3) + 26))
  [ "${url_len}" -le 256 ]
}

@test "icon: the editor button keeps its icon, not just the script row" {
  # coder_app and coder_script each carry an icon. Losing the one on
  # coder_app.code_server moves the editor button back to Coder's default
  # glyph while the script row keeps the SVG, which reads as a theme change.
  local tpl block
  for tpl in "${TEMPLATE_TWINS[@]}"; do
    block="$(app_block "${tpl}" code_server)"
    [ -n "${block}" ]
    printf '%s\n' "${block}" | grep -qE 'icon[[:space:]]*=[[:space:]]*local\.vscode_alt_icon'
  done
}

@test "app lane: the proxied apps stay on the path form" {
  # subdomain=true needs a wildcard origin, and this stack sets none, so
  # flipping it moves the app off the coder name instead of onto a subdomain.
  # code_server is the only app the agent still proxies: the host services that
  # used to sit here are gone (see the deletion guard below).
  local tpl app block
  for tpl in "${TEMPLATE_TWINS[@]}"; do
    for app in code_server; do
      block="$(app_block "${tpl}" "${app}")"
      [ -n "${block}" ]
      printf '%s\n' "${block}" | grep -qE 'subdomain[[:space:]]*=[[:space:]]*false'
      printf '%s\n' "${block}" | grep -qE 'share[[:space:]]*=[[:space:]]*"owner"'
    done
  done
}

@test "github: both twins declare External Auth via var.github_auth_id" {
  # Coder CE injects a GitHub App whose id is "github" when coder.env is
  # absent. Hardcoding primary-github made templates push fail at activation
  # with "external auth provider primary-github is not configured".
  local tpl refresh
  refresh="${REPO_ROOT}/templates/common/gh-token-refresh.sh.tftpl"
  [ -f "${refresh}" ]
  for tpl in "${TEMPLATE_TWINS[@]}"; do
    grep -Fq 'id       = var.github_auth_id' "${tpl}"
    # The cadence is pinned because git reads the gh auth store (the credential
    # helper clears the injected pair, which goes stale about an hour after the
    # workspace starts). The minted token lives about an hour, so a refresh
    # slower than that leaves every push dying on the password-auth message for
    # the rest of the window; the 6-hour cadence that shipped did exactly that.
    grep -Fq 'cron    = "0 */20 * * * *"' "${tpl}"
    grep -Fq 'CODER_GITHUB_AUTH_ID = var.github_auth_id' "${tpl}"
    grep -Fq 'gh-token-refresh.sh.tftpl' "${tpl}"
  done
  grep -Fq "coder external-auth access-token '\${github_auth_id}'" "${refresh}"
  if grep -E 'id[[:space:]]*=[[:space:]]*"primary-github"' "${TEMPLATE_TWINS[@]}"; then
    return 1
  fi
}

@test "github: both twins surface a GitHub reauth button on the workspace page" {
  # Coder v2.39 serves connect/reauth at /external-auth/<id>. That page
  # needs the user's Coder browser session (OAuth redirect or device
  # flow), so the app is external and opens access_url, with the id the
  # templates already declare. A hardcoded /external-auth/github would
  # miss a custom OAuth app in coder.env. share is mutually exclusive
  # with external. The empty-token refresh note points at this button.
  local tpl block
  for tpl in "${TEMPLATE_TWINS[@]}"; do
    block="$(app_block "${tpl}" github_reauth)"
    [ -n "${block}" ]
    printf '%s\n' "${block}" | grep -qE 'display_name[[:space:]]*=[[:space:]]*"GitHub reauth"'
    printf '%s\n' "${block}" | grep -qE 'slug[[:space:]]*=[[:space:]]*"github-reauth"'
    printf '%s\n' "${block}" | grep -qE 'external[[:space:]]*=[[:space:]]*true'
    printf '%s\n' "${block}" | grep -qE 'open_in[[:space:]]*=[[:space:]]*"slim-window"'
    printf '%s\n' "${block}" | grep -qE 'icon[[:space:]]*=[[:space:]]*"/icon/github.svg"'
    printf '%s\n' "${block}" | grep -qF 'url          = "${data.coder_workspace.me.access_url}/external-auth/${var.github_auth_id}"'
    printf '%s\n' "${block}" | grep -qE 'order[[:space:]]*=[[:space:]]*7'
    if printf '%s\n' "${block}" | grep -qE 'share[[:space:]]*='; then
      return 1
    fi
    grep -Fq 'click GitHub reauth on this workspace in the Coder UI' \
      "${REPO_ROOT}/templates/common/gh-token-refresh.sh.tftpl"
  done
}

@test "github: both twins surface Install GitHub App for the injected Coder App" {
  # The injected provider omits AppInstallURL, so /external-auth/github
  # prints the empty-installations warning as unlinked plaintext. This
  # button is the clickable install path for slug coder. count is the
  # github_auth_id template variable (preview-safe), not start_count.
  # A custom OAuth id hides it; that slug is not coder.
  local tpl block
  for tpl in "${TEMPLATE_TWINS[@]}"; do
    grep -Fq 'coder_github_app_install_url = "https://github.com/apps/coder/installations/new"' "${tpl}"
    block="$(app_block "${tpl}" github_app_install)"
    [ -n "${block}" ]
    printf '%s\n' "${block}" | grep -qE 'count[[:space:]]*=[[:space:]]*var.github_auth_id == "github" \? 1 : 0'
    printf '%s\n' "${block}" | grep -qE 'display_name[[:space:]]*=[[:space:]]*"Install GitHub App"'
    printf '%s\n' "${block}" | grep -qE 'slug[[:space:]]*=[[:space:]]*"github-app-install"'
    printf '%s\n' "${block}" | grep -qE 'external[[:space:]]*=[[:space:]]*true'
    printf '%s\n' "${block}" | grep -qE 'open_in[[:space:]]*=[[:space:]]*"tab"'
    printf '%s\n' "${block}" | grep -qE 'icon[[:space:]]*=[[:space:]]*"/icon/github.svg"'
    printf '%s\n' "${block}" | grep -qE 'url[[:space:]]*=[[:space:]]*local.coder_github_app_install_url'
    printf '%s\n' "${block}" | grep -qE 'order[[:space:]]*=[[:space:]]*8'
    if printf '%s\n' "${block}" | grep -qE 'share[[:space:]]*='; then
      return 1
    fi
    if printf '%s\n' "${block}" | grep -q start_count; then
      echo "${tpl} coder_app.github_app_install still uses start_count" >&2
      return 1
    fi
  done
}

@test "github: both twins write the gh auth store with the env pair cleared" {
  # gh_token_refresh inherits GH_TOKEN/GITHUB_TOKEN from the agent, and
  # `gh auth login --with-token` refuses while those names are set. The
  # old swallowed-stderr note ("the minted token is valid but gh would
  # not take it") hid that. Unset, logout, --git-protocol https, then
  # login; on failure print gh's stderr (token redacted) and the App
  # install URL.
  local tpl refresh
  refresh="${REPO_ROOT}/templates/common/gh-token-refresh.sh.tftpl"
  [ -f "${refresh}" ]
  for tpl in "${TEMPLATE_TWINS[@]}"; do
    grep -Fq 'gh-token-refresh.sh.tftpl' "${tpl}"
  done
  grep -Fq 'unset GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN' "${refresh}"
  grep -Fq 'gh auth logout --hostname github.com' "${refresh}"
  grep -Fq 'gh auth login --hostname github.com --git-protocol https --with-token' "${refresh}"
  grep -Fq 'gh auth setup-git' "${refresh}"
  grep -Fq 'gh would not store the minted GitHub token' "${refresh}"
  grep -Fq 'GH_TOKEN= GITHUB_TOKEN= gh auth status' "${refresh}"
  grep -Fq 'click Install GitHub App on this workspace' "${refresh}"
  if grep -Fq 'the minted token is valid but gh would not take it' "${refresh}"; then
    echo "${refresh} still swallows gh auth login stderr" >&2
    return 1
  fi
}

@test "github: both twins default github_auth_id to Coder's injected App id" {
  local tf
  for tf in "${REPO_ROOT}/templates/workspace/coder.tf" "${REPO_ROOT}/templates/devcontainer/coder.tf"; do
    [ -f "${tf}" ]
    grep -Fq 'variable "github_auth_id"' "${tf}"
    sed -n '/variable "github_auth_id"/,/^}/p' "${tf}" | grep -Fq 'default     = "github"'
  done
}

@test "app lane: neither twin offers a LiteLLM or Coder button" {
  # The agent bar carries only what a workspace needs from inside it: the
  # editor, the terminal, and the two GitHub paths. The model proxy is a host
  # service the workspace reaches through the front-door-resolved local
  # litellm_url, and the Coder UI is the page the bar is already on, so both
  # buttons were dead weight. The proxy address stays visible as the
  # coder_metadata litellm tile, which is what an operator actually reads.
  # Deleting the resources has
  # to stay a deletion: a re-added block, or one of the two slugs reused,
  # fails here.
  local tpl app
  for tpl in "${TEMPLATE_TWINS[@]}"; do
    for app in litellm coder_ui; do
      if [ -n "$(app_block "${tpl}" "${app}")" ]; then
        echo "${tpl} declares coder_app.${app} again" >&2
        return 1
      fi
    done
    if grep -Eq 'slug[[:space:]]*=[[:space:]]*"(litellm|coder)"' "${tpl}"; then
      echo "${tpl} reuses the litellm or coder app slug" >&2
      return 1
    fi
    if grep -Fq 'host.docker.internal:4000' "${tpl}"; then
      echo "${tpl} dials the LiteLLM proxy from a coder_app again" >&2
      return 1
    fi
    # The address still has to reach the operator, as a metadata tile.
    sed -n '/^resource "coder_metadata" "workspace_info" {/,/^}/p' "${tpl}" |
      grep -Fq 'value = local.litellm_url'
  done
}

@test "front door: both twins declare the model_front_door dropdown" {
  # The declaration block is the only place the three front-door choices
  # exist; the resolution maps and the consumer seam ride elsewhere. If a
  # twin loses the declaration, the create form silently loses the dropdown
  # and only the default option survives.
  local tpl block value
  for tpl in "${TEMPLATE_TWINS[@]}"; do
    block="$(sed -n '/^data "coder_parameter" "model_front_door" {/,/^}/p' "${tpl}")"
    [ -n "${block}" ]
    printf '%s\n' "${block}" | grep -Fq 'form_type    = "dropdown"'
    printf '%s\n' "${block}" | grep -Fq 'mutable      = false'
    printf '%s\n' "${block}" | grep -Fq 'default      = var.model_front_door'
    printf '%s\n' "${block}" | grep -Fq 'order        = 11'
    for value in litellm switchyard switchyard-api; do
      printf '%s\n' "${block}" | grep -Fq "value       = \"${value}\""
    done
  done
}

@test "app lane: coder_app resources are not gated on start_count" {
  # coder/preview warns "Unexpanded count argument on block coder_app.*" when
  # count is start_count: that value is not expanded at workspace-create
  # preview, so the parser assumes 1. Apps should exist while the workspace
  # is stopped. Scripts, metadata and the container stay gated.
  local tpl app block
  for tpl in "${TEMPLATE_TWINS[@]}"; do
    for app in code_server web_terminal github_reauth github_app_install; do
      block="$(app_block "${tpl}" "${app}")"
      [ -n "${block}" ]
      if printf '%s\n' "${block}" | grep -q start_count; then
        echo "${tpl} coder_app.${app} still uses start_count" >&2
        return 1
      fi
    done
  done
}

@test "editor: both twins pass editor_folder to code-server as a CLI argument" {
  # Path-based coder_app URLs drop the ?folder= query before the browser
  # sees it, and without --ignore-last-opened the last restored workspace
  # (often /home/coder) wins. The binary has to receive the folder itself.
  local tf cs ws
  for tf in "${TEMPLATE_TWINS[@]}"; do
    grep -Fq 'folder=${urlencode(local.editor_folder)}' "${tf}"
    grep -Fq 'code-server.sh.tftpl' "${tf}"
  done
  for cs in "${CS_TFTPL_TWINS[@]}"; do
    grep -Fq 'FOLDER="${editor_folder}"' "${cs}"
    grep -Fq -- '--ignore-last-opened "$${FOLDER}"' "${cs}"
  done
  ws="${REPO_ROOT}/templates/workspace/main.tf"
  grep -Fq -- 'editor_folder = local.repo_set ? "/home/coder/workspace/${local.repo_folder}" : "/home/coder"' "${ws}"
}

@test "editor: both twins pin the code-server release the installer fetches" {
  # code-server.dev/install.sh follows upstream `latest` unless it gets
  # --version, so an unreviewed release used to reach every new workspace with
  # no commit in this repo. One code_server_version local per twin names the
  # release, the twin's templatefile call hands it down, and the two twins have
  # to agree: they are the same editor, so a bump that lands in one twin only
  # ships workspaces two different versions depending on the template.
  local tf cs pin first=""
  for tf in "${TEMPLATE_TWINS[@]}"; do
    pin="$(code_server_pin "${tf}")"
    [ -n "${pin}" ] || { echo "${tf}: no code_server_version local, so the editor floats to latest" >&2; return 1; }
    if [ -z "${first}" ]; then
      first="${pin}"
    elif [ "${pin}" != "${first}" ]; then
      echo "${tf}: code_server_version ${pin} drifts from the other twin (${first})" >&2
      return 1
    fi
    grep -Fq 'code_server_version = local.code_server_version' "${tf}" || {
      echo "${tf}: the code-server script never receives local.code_server_version" >&2
      return 1
    }
  done
  for cs in "${CS_TFTPL_TWINS[@]}"; do
    grep -Fq 'CS_VERSION="${code_server_version}"' "${cs}" || {
      echo "${cs}: CS_VERSION is not the code_server_version templatefile variable" >&2
      return 1
    }
    grep -Fq -- '--version="$${CS_VERSION}"' "${cs}" || {
      echo "${cs}: the installer runs without --version, so the pin is decorative" >&2
      return 1
    }
  done
}

@test "editor: both twins carry the release this suite names, not just each other" {
  # Parity is not a pin. Revert both twins to an older release in one commit and
  # every comparison above still passes, because each one reads the version back
  # out of the file it is checking. The literal below is the only place this suite
  # states what the editor ships, so a bump has to move the twins and this line
  # together, and a downgrade or a silent float back to latest fails here by name.
  local tf pin want="4.151.0"
  for tf in "${TEMPLATE_TWINS[@]}"; do
    pin="$(code_server_pin "${tf}")"
    [ "${pin}" = "${want}" ] || {
      echo "${tf}: code_server_version is '${pin:-none}', this stack ships ${want}" >&2
      return 1
    }
    grep -Fq "code_server_version = \"${want}\"" "${tf}" || {
      echo "${tf}: no literal code_server_version = \"${want}\" local" >&2
      return 1
    }
  done
}

@test "editor: no twin calls the code-server installer unpinned" {
  # The line, not just the flag somewhere in the file: a second installer call
  # that lost its --version would fetch latest and overwrite the pinned copy.
  local cs line
  for cs in "${CS_TFTPL_TWINS[@]}"; do
    line="$(grep -n 'code-server\.dev/install\.sh' "${cs}" || true)"
    [ -n "${line}" ] || { echo "${cs}: the installer call is gone" >&2; return 1; }
    if printf '%s\n' "${line}" | grep -vq -- '--version='; then
      echo "${cs}: an installer call carries no --version:" >&2
      printf '%s\n' "${line}" >&2
      return 1
    fi
  done
}

@test "editor: the workspace reuse test names the pinned version, so a bump lands" {
  # The workspace twin keeps the editor on the home volume and skipped the
  # install whenever bin/code-server existed. That path is a symlink to the
  # LAST release installed, so a volume that once held an older copy kept
  # serving it after a pin bump: the pin moved and the editor did not. The
  # guard has to name the versioned directory the installer unpacks, and the
  # dev-container twin keeps its unconditional fetch because both toggle modes
  # rebuild the container that hosts the editor.
  local ws dc
  ws="${REPO_ROOT}/templates/workspace/code-server.sh.tftpl"
  dc="${REPO_ROOT}/templates/devcontainer/code-server.sh.tftpl"
  grep -Fq 'if [ ! -x "$${PREFIX}/lib/code-server-$${CS_VERSION}/bin/code-server" ]; then' "${ws}" || {
    echo "${ws}: the reuse test does not name the pinned release" >&2
    return 1
  }
  if grep -Fq 'if [ ! -x "$${CS_BIN}" ]; then' "${ws}"; then
    echo "${ws}: the reuse test is back on the bin/code-server symlink" >&2
    return 1
  fi
  grep -Fq 'lib/code-server-$${CS_VERSION}' "${ws}" || {
    echo "${ws}: no versioned install path" >&2
    return 1
  }
  if grep -Fq 'if [ ! -x' "${dc}"; then
    echo "${dc}: this twin rebuilds its container, so it must always install the pin" >&2
    return 1
  fi
}

@test "editor: both twins create the folder and wait out the clone before launching" {
  # The clone runs in the agent's startup script while this script starts
  # beside it, so a first boot can hand code-server a folder that does not
  # exist yet — VS Code answers that with "Workspace does not exist" and
  # restores the last window (/home/coder) instead of the clone. The script
  # mkdirs the folder so the path always resolves, then polls for the clone's
  # .git for at most 60 s, returning as soon as it lands. Both steps have to
  # sit between the FOLDER assignment and the launch line, and /home/coder has
  # to stay exempt: nothing clones there, so waiting on it would only delay
  # the editor by the whole timeout.
  local tpl l_folder l_mkdir l_wait l_guard l_launch
  for tpl in "${CS_TFTPL_TWINS[@]}"; do
    grep -Fq 'mkdir -p -- "$${FOLDER}"' "${tpl}"
    grep -Fq 'if [ "$${FOLDER}" != "/home/coder" ]; then' "${tpl}"
    grep -Fq 'while [ ! -e "$${FOLDER}/.git" ] && [ "$${waited}" -lt 60 ]; do' "${tpl}"
    # templatefile interpolates ${...}. $$(( is two dollars, and Coder's
    # agent runs this body as bash -c, which expands $$ to the PID then
    # dies on the leftover (( : "syntax error near unexpected token '('".
    grep -Fq 'waited=$((waited + 1))' "${tpl}"
    if grep -Fq 'waited=$$((waited + 1))' "${tpl}"; then
      echo "${tpl}: wait-loop increment is two HCL-literal dollars; Coder bash -c expands them to the PID" >&2
      return 1
    fi
    # Order matters as much as presence: waiting after the launch is a no-op.
    l_folder="$(grep -n -F 'FOLDER="${editor_folder}"' "${tpl}" | head -n 1 | cut -d: -f1)"
    l_mkdir="$(grep -n -F 'mkdir -p -- "$${FOLDER}"' "${tpl}" | head -n 1 | cut -d: -f1)"
    l_wait="$(grep -n -F 'while [ ! -e "$${FOLDER}/.git" ]' "${tpl}" | head -n 1 | cut -d: -f1)"
    l_guard="$(grep -n -F 'if [ "$${FOLDER}" != "/home/coder" ]; then' "${tpl}" | head -n 1 | cut -d: -f1)"
    l_launch="$(grep -n -F -- '--ignore-last-opened "$${FOLDER}"' "${tpl}" | head -n 1 | cut -d: -f1)"
    for l in "${l_folder}" "${l_mkdir}" "${l_wait}" "${l_guard}" "${l_launch}"; do
      [ -n "${l}" ] || { echo "${tpl}: missing a line of the code-server launch" >&2; return 1; }
    done
    if [[ ! "${l_mkdir}" -gt "${l_folder}" || ! "${l_mkdir}" -lt "${l_launch}" ]]; then
      echo "${tpl}: the mkdir is not between the FOLDER assignment and the launch" >&2
      return 1
    fi
    if [[ ! "${l_guard}" -gt "${l_folder}" || ! "${l_wait}" -gt "${l_guard}" || ! "${l_wait}" -lt "${l_launch}" ]]; then
      echo "${tpl}: the .git wait is not between the FOLDER assignment and the launch" >&2
      return 1
    fi
  done
}

@test "editor: the rendered code-server script is valid bash -c input" {
  # Coder's agent runs coder_script bodies as bash -c (agentssh CreateCommand).
  # HCL leaves $$(( as two dollars, and that is a syntax error on the wait
  # loop: the echo before it still prints, then bash dies on the leftover ((.
  local tpl script
  for tpl in "${CS_TFTPL_TWINS[@]}"; do
    script="$(hcl_code_server_script "${tpl}")"
    [ -n "${script}" ] || { echo "${tpl}: empty code-server script" >&2; return 1; }
    printf '%s\n' "${script}" | grep -Fq 'waited=$((waited + 1))' || {
      echo "${tpl}: rendered script lost the one-dollar increment" >&2
      return 1
    }
    if printf '%s\n' "${script}" | grep -Fq 'waited=$$((waited + 1))'; then
      echo "${tpl}: rendered script still has two-dollar arithmetic" >&2
      return 1
    fi
    if ! printf '%s\n' "${script}" | bash -n; then
      echo "${tpl}: rendered code-server script is not valid bash" >&2
      return 1
    fi
  done
}

@test "editor: the clone stage pre-creates its target so the editor can open it early" {
  # The startup script owns the clone and the code-server script races it; the
  # folder has to exist on the clone side too, and be owned by the user git
  # runs as, or the editor opens an empty tree that the clone can never fill.
  local startup l_mkdir l_clone
  for startup in \
    "${REPO_ROOT}/templates/workspace/startup.sh.tftpl" \
    "${REPO_ROOT}/templates/devcontainer/startup.sh.tftpl"; do
    grep -Fq 'mkdir -p -- "$target"' "${startup}"
    # The folder a root agent creates stays writable for the workspace user's
    # git only if it is chowned alongside the parent.
    grep -Fq 'chown "$clone_owner" "$target" 2>/dev/null || true' "${startup}"
    # Creating the target must not turn the "not a git repository" guard into
    # a permanent skip: it tests for content, not just existence.
    grep -Fq '[ -e "$target" ] && [ -n "$(ls -A -- "$target" 2>/dev/null)" ]' "${startup}"
    # And the clone still runs.
    grep -Fq 'run_clone clone -- "$repo_url_raw" "$target"' "${startup}"
    # The mkdir has to precede the clone, or it saves the editor nothing.
    l_mkdir="$(grep -n -F 'mkdir -p -- "$target"' "${startup}" | head -n 1 | cut -d: -f1)"
    l_clone="$(grep -n -F 'run_clone clone -- "$repo_url_raw" "$target"' "${startup}" | head -n 1 | cut -d: -f1)"
    [ -n "${l_mkdir}" ] && [ -n "${l_clone}" ]
    if [[ ! "${l_mkdir}" -lt "${l_clone}" ]]; then
      echo "${startup}: the target mkdir runs after the clone" >&2
      return 1
    fi
  done
}

@test "editor: neither twin points coder_agent.dir at the clone folder" {
  # The agent chdirs into its dir before startup.sh runs, so a dir naming the
  # not-yet-cloned folder fails the agent itself — the clone would never start
  # and the editor would have nothing to open. The folder belongs to the
  # editor app and its script; the agent stays on the (unset) home dir, which
  # is also why display_apps keeps the built-in web_terminal off.
  local tpl block
  for tpl in "${TEMPLATE_TWINS[@]}"; do
    block="$(sed -n '/^resource "coder_agent" "main" {/,/^}/p' "${tpl}")"
    [ -n "${block}" ]
    if printf '%s\n' "${block}" | grep -qE '^[[:space:]]*dir[[:space:]]*='; then
      echo "${tpl}: coder_agent.main sets dir; the agent would fail before the clone" >&2
      return 1
    fi
  done
}

# Print the repo_leaf / repo_stripped / repo_folder locals of one main.tf twin,
# with the coder data reference rewritten to a plain variable: the shipped
# bytes, dedented into a locals block this file can evaluate.
repo_fold_exprs() {
  sed -n '/^[[:space:]]*repo_leaf = /,/^[[:space:]]*repo_folder = /p' "$1" |
    sed -e 's/^[[:space:]]*//' -e 's/data[.]coder_parameter[.]repo_url[.]value/var.url/g'
}

# Print the clone stage's own leaf/folder derivation from one startup twin,
# dedented so it evals at top level: the shell ground truth the editor folder
# has to agree with.
clone_fold_lines() {
  sed -n '/repo_leaf="/,/|| repo_folder="repo"/p' "$1" | sed -e 's/^[[:space:]]*//'
}

# Evaluate one HCL expression the way workspace-tz.bats evaluates its TZ chain:
# terraform console from a scratch directory, no init and no provider, the
# expression on stdin. stderr rides along because an unknown function is the
# error this case is hunting for.
tf_console() {
  local dir="$1" expr="$2"
  shift 2
  ( cd "${dir}" && printf '%s\n' "${expr}" | terraform console "$@" 2>&1 )
}

@test "editor: both twins derive the folder the clone stage lands" {
  # The clone stage writes into <home>/workspace/<leaf> with the .git suffix
  # and the special characters gone, and code-server waits up to 60 s for
  # <editor_folder>/.git before it warns and opens an empty folder. The two
  # derivations are independent (HCL locals vs shell pipeline), so the HCL one
  # used to render a constant: concat(compact(split(...)), [""]) always ended
  # in "", element(..., -1) was "" for every non-empty URL, and every
  # workspace's editor waited on the "repo" fallback while the clone landed
  # the real name. The leaf is asserted for every URL shape; the folder only
  # where the sanitization is semantics-neutral, because a gate terraform
  # whose replace() is a literal substring leaves the .git suffix in place
  # even though a real terraform strips it.
  command -v terraform >/dev/null 2>&1 || skip "terraform is not on PATH"
  local tf cs exprs dir url leaf_hcl leaf_sh folder_hcl folder_sh
  for tf in "${TEMPLATE_TWINS[@]}"; do
    exprs="$(repo_fold_exprs "${tf}")"
    [ -n "${exprs}" ] || {
      echo "${tf}: no repo_leaf..repo_folder block found, so nothing is derivable" >&2
      return 1
    }
    [[ ${exprs} == *"var.url"* ]] || {
      echo "${tf}: the folder locals no longer read the repo_url value, so this evaluation is aimed at the wrong source" >&2
      return 1
    }
    dir="${BATS_TEST_TMPDIR}/fold-$(basename "$(dirname "${tf}")")"
    mkdir -p "${dir}"
    {
      printf 'variable "url" {\n  type = string\n}\n\nlocals {\n'
      printf '%s\n' "${exprs}"
      printf '}\n'
    } > "${dir}/fold.tf"
    # The twin's clone stage, for the same URL shapes: main.tf and its
    # startup.sh.tftpl are siblings in each template directory.
    cs="${tf%main.tf}startup.sh.tftpl"
    [ -f "${cs}" ] || {
      echo "${cs}: not reachable, so the shell side of the agreement cannot be lifted" >&2
      return 1
    }
    for url in \
      "https://github.com/org/evo-t1-coder-stack.git" \
      "  https://example.com/a b/  " \
      "https://github.com/owner/ezrepo" \
      "https://example.com/padded  " \
      ""
    do
      run tf_console "${dir}" "local.repo_leaf" -var "url=${url}"
      [ "${status}" -eq 0 ] || {
        echo "${tf}: repo_leaf does not evaluate for url='${url}' (exit ${status}): ${output}" >&2
        return 1
      }
      leaf_hcl="${lines[0]//\"/}"
      (
        repo_url_raw="${url}"
        eval "$(clone_fold_lines "${cs}")"
        printf '%s\n' "${repo_leaf}" "${repo_folder}"
      ) > "${dir}/shell-fold"
      leaf_sh="$(sed -n 1p "${dir}/shell-fold")"
      folder_sh="$(sed -n 2p "${dir}/shell-fold")"
      if [[ "${leaf_hcl}" != "${leaf_sh}" ]]; then
        echo "${tf}: repo_leaf answers '${leaf_hcl}' for url='${url}' while the clone stage lands '${leaf_sh}'" >&2
        return 1
      fi
      # The folder agrees only where both sanitizers are no-ops for this URL:
      # no .git suffix, no special character, or the empty-URL fallback both
      # sides share. The .git strip and the character fold are regex-only and
      # a literal-replace terraform evaluates them as no-ops.
      if [[ -z "${url//[ .]/}" ]] || { [[ ${leaf_hcl} != *".git" ]] && [[ ${leaf_hcl} =~ ^[A-Za-z0-9._-]+$ ]]; }; then
        run tf_console "${dir}" "local.repo_folder" -var "url=${url}"
        [ "${status}" -eq 0 ] || {
          echo "${tf}: repo_folder does not evaluate for url='${url}' (exit ${status}): ${output}" >&2
          return 1
        }
        folder_hcl="${lines[0]//\"/}"
        if [[ "${folder_hcl}" != "${folder_sh}" ]]; then
          echo "${tf}: repo_folder answers '${folder_hcl}' for url='${url}' while the clone stage lands '${folder_sh}'" >&2
          return 1
        fi
      fi
    done
  done
}
