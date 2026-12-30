#!/usr/bin/env bash
# shellcheck shell=bash
#
# ## seed-dev-env.sh - seed a contributor home from the workspace templates (entry point).
#
# Materializes the same stack-owned Grok, editor, notes, tmux, and agent
# instruction files a Coder workspace writes at startup, into a laptop or CI
# home (and the devcontainer postCreate that calls this). Workspaces of this
# repo stay on the workspace template; this script does not rewrite those
# startup twins and it never talks to docker.
#
# What this script never does:
#   - write a secret, a GitHub token, or a PAT (gh auth setup-git is given
#     no token argument, and only when --devcontainer is set);
#   - overwrite a marker-free config unless --force says so (the helpers and
#     notes-setup.sh are the exception: startup rewrites those every boot);
#   - install the Grok CLI (the golden image already has /usr/local/bin/grok).
#
# Usage (Bazel is the entry point; every example is the whole command):
#   bazelisk run //scripts:seed-dev-env -- [--home DIR] [--litellm-url URL] [--context7-mcp] [--drawio-mcp] [--devcontainer] [--force] [--dry-run] [-h|--help]
#
# Options (accepted anywhere in argv):
#   --home <dir>         host directory shaped like a HOME tree (default $HOME).
#                        Created when absent. An existing non-directory is an error.
#   --litellm-url <url>  model-transport address rendered into settings.json
#                        and ~/.grok/config.toml (default
#                        http://host.docker.internal:4000/v1)
#   --context7-mcp       keep the [mcp_servers.context7] docs lane in
#                        ~/.grok/config.toml even with no CONTEXT7_API_KEY set.
#                        A non-empty CONTEXT7_API_KEY keeps that block on its
#                        own; with neither, it is dropped as the keyless default
#                        (the lane handshakes and answers keyless at the public
#                        rate limits, so this is a policy choice, not a broken
#                        lane -- that is what --context7-mcp is for).
#   --drawio-mcp         keep the [mcp_servers.drawio] diagram lane in
#                        ~/.grok/config.toml. That lane has no key of its own
#                        the way context7 has CONTEXT7_API_KEY, so the flag is
#                        its whole verdict: without it the block is dropped,
#                        which is the same default a keyless home takes.
#   --devcontainer       after a successful write, if GH_TOKEN or GITHUB_TOKEN
#                        is set and gh is on PATH, run `gh auth setup-git`
#                        (best effort). Does not write EVO_T1_DEVCONTAINER.
#   --force              re-materialize user-owned files too
#   --dry-run            report the plan, write nothing, do not call gh
#   -h, --help           print the usage and exit 0
#
# Exit codes: 0 when the seed finished (a missing gh or a missing git origin
# is a note, not a failure); 1 for a usage error or a --home path that exists
# and is not a directory; 5 when no repo root can be proven.

set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh disable=SC1091
source "${SELF_DIR}/lib/common.sh"
# shellcheck source=lib/config_seed.sh disable=SC1091
source "${SELF_DIR}/lib/config_seed.sh"
# recipe_parallel and fleet_stream_count price the `# fleet-width:` echo: the same
# two readers scripts/subagent-check.sh uses, so a home and a workspace are measured
# against one arithmetic rather than two remembered numbers.
# shellcheck source=lib/spark_recipe.sh disable=SC1091
source "${SELF_DIR}/lib/spark_recipe.sh"
# This CLI has no --json mode: a leftover JSON_MODE would send the report to stderr.
unset JSON_MODE

# The last resort for the two factors fleet_stream_count multiplies, used only when
# this run reaches no checkout to read them from -- the shape of the echo, never a
# fleet total an operator should trust. tests/bats/grok-subagent-slots.bats holds both
# numbers here against scripts/subagent-check.sh's own, so a retune that moves one
# file and not the other is a failing test rather than two homes that disagree.
# shellcheck disable=SC2034 # recipe_parallel reads both across the source line below
DEFAULT_PARALLEL=8
DEFAULT_FLEET_WIDTH=24

# The last resort for the two figures the workspace template owns about the width: the
# create-form default of grok_subagent_max_concurrent, and the ceiling its validation
# puts on that knob and on grok_swarm_width. Both belong to coder.tf, which
# seed_read_template_number reads, so these answer only a run that reaches no template
# at all -- and that run prints the owner's path beside the figure it fell back to, so a
# constant never reads as a measurement. tests/bats/seed-dev-env.bats holds both against
# the template's own text, so a retune there moves this pair in the same commit.
DEFAULT_TEMPLATE_WIDTH=24
DEFAULT_TEMPLATE_WIDTH_BOUND=64

# @function usage
# Print the flag list on stdout, so a typo prints something readable.
# Globals:
#   None
# Arguments:
#   None
# Outputs:
#   The usage block on stdout
# Returns:
#   0
usage() {
  cat <<'USAGE'
usage: bazelisk run //scripts:seed-dev-env -- [--home DIR] [--litellm-url URL] [--context7-mcp] [--drawio-mcp] [--devcontainer] [--force] [--dry-run] [-h|--help]

Seeds a contributor HOME (laptop, CI, or a devcontainer postCreate) from the
same templates Coder workspace startup uses: tmux, editor settings, Grok
AGENTS.md, the Coder and Grok agent instruction twins, the terminal helpers,
notes-setup.sh, and ~/.grok/config.toml. Files without the stack marker are
user-owned and stay untouched unless --force overrides that. The helpers and
notes-setup.sh are rewritten on every run, the way startup cats them.

Options: --home <dir> (default $HOME; created when absent), --litellm-url
<url> (model-transport address; default http://host.docker.internal:4000/v1),
--context7-mcp (keep the [mcp_servers.context7] cached docs lane in
~/.grok/config.toml; a non-empty CONTEXT7_API_KEY keeps it on its own, and
with neither the lane is dropped, which is the keyless-laptop default),
--drawio-mcp (keep the [mcp_servers.drawio] diagram lane in
~/.grok/config.toml; that lane has no key of its own, so the flag is the whole
verdict and without it the block is dropped),
--devcontainer (best-effort `gh auth setup-git` when a token is in the
environment and gh is on PATH; never writes the token), --force (overwrite
user-owned files too), --dry-run (report only; do not call gh), -h/--help.

Environment: GROK_THEME (default grokbuild) is the theme name written to
[ui] theme in ~/.grok/config.toml; the literal auto also emits
auto_dark_theme and auto_light_theme, the same rule the workspace template
renders. GROK_PERMISSION_MODE (default always-approve) is the approval mode
written to [ui] permission_mode; the accepted values are default, ask, auto
and always-approve, and anything else falls back to always-approve.

Examples (each line is the whole command, run from the repo root):
  bazelisk run //scripts:seed-dev-env -- --dry-run --home /tmp/contributor-home
  bazelisk run //scripts:seed-dev-env -- --home "${HOME}"
  bazelisk run //scripts:seed-dev-env -- --litellm-url http://host.docker.internal:14000/v1
  bazelisk run //scripts:seed-dev-env -- --devcontainer
USAGE
}

# @function resolve_repo_root
# Print the repo root this run should read payloads from: the first
# candidate that holds docker-compose.yml (the marker of a real checkout).
# Globals:
#   REPO_ROOT, GITHUB_WORKSPACE, SELF_DIR
# Arguments:
#   None
# Outputs:
#   The root on stdout, or one complaint line on stderr
# Returns:
#   The root on stdout; prints the complaint and returns 5 when none is proven
resolve_repo_root() {
  local -a candidates=()
  local candidate
  if [ -n "${REPO_ROOT:-}" ]; then
    candidates+=("${REPO_ROOT}")
  fi
  if [ -n "${GITHUB_WORKSPACE:-}" ]; then
    candidates+=("${GITHUB_WORKSPACE}")
  fi
  candidates+=("${PWD}")
  candidates+=("${SELF_DIR}/..")

  for candidate in "${candidates[@]}"; do
    if [ -f "${candidate}/docker-compose.yml" ]; then
      printf '%s\n' "${candidate}"
      return 0
    fi
  done
  printf 'error: unresolvable repo root: no proven checkout in %s (need docker-compose.yml)\n' \
    "${candidates[*]}" >&2
  return 5
}

# @function seed_read_template_number
# Print one number the workspace template owns about a fan-out variable: its shipped
# `default`, or the upper bound its `validation` condition allows. coder.tf is the
# owner of both figures -- the create-form variable there decides what every workspace
# gets -- so a contributor home that retyped either one diverged from the template the
# moment the template moved. Ask the owner instead of remembering.
# Only a line whose first token is `default` and only a `<=` inside a `condition`
# answer, because the descriptions in that file name other numbers as prose. An empty
# answer means this run reached no template or the template names no such figure, and
# the caller then says so beside the constant it falls back to.
# Globals:
#   REPO_ROOT_RESOLVED, TEMPLATE_TF (the coder.tf read under another path)
# Arguments:
#   $1 - the Terraform variable name, e.g. grok_subagent_max_concurrent
#   $2 - the field: default | max
# Outputs:
#   The number on stdout, nothing when the owner cannot answer
# Returns:
#   0, always
seed_read_template_number() {
  local name="${1:-}" field="${2:-}" tf="" block="" number=""
  tf="${TEMPLATE_TF:-${REPO_ROOT_RESOLVED:-}/templates/workspace/coder.tf}"
  [[ ${name} =~ ^[a-z_][a-z0-9_]*$ ]] || return 0
  [[ ${field} == "default" || ${field} == "max" ]] || return 0
  [ -n "${tf}" ] && [ -r "${tf}" ] || return 0
  block="$(awk -v varname="${name}" '
    $0 ~ "^variable \"" varname "\"[[:space:]]*\\{" { inblk = 1 }
    inblk { print }
    inblk && $0 ~ /^}/ { exit }
  ' "${tf}" 2>/dev/null)" || block=""
  [ -n "${block}" ] || return 0
  if [[ ${field} == "default" ]]; then
    number="$(printf '%s\n' "${block}" |
      sed -nE 's/^[[:space:]]*default[[:space:]]*=[[:space:]]*([1-9][0-9]*)[[:space:]]*$/\1/p' |
      head -n 1)" || number=""
  else
    number="$(printf '%s\n' "${block}" |
      grep -E '^[[:space:]]*condition' |
      grep -oE '<=[[:space:]]*[1-9][0-9]*' |
      head -n 1 |
      grep -oE '[1-9][0-9]*')" || number=""
  fi
  [[ ${number} =~ ^[1-9][0-9]*$ ]] || return 0
  printf '%s' "${number}"
}

# @function seed_render_grok_config
# Render grok-config.toml.tftpl for a contributor home with the contributor
# defaults fixed here (no Coder Terraform variables): github,
# grok_config_extra and [ui.notifications] dropped, search kept, context7 kept
# only with CONTEXT7_API_KEY or --context7-mcp, drawio only with --drawio-mcp.
# ${litellm_url} becomes STACK_LITELLM_URL, the affinity key is contributor, the
# cache-proxy path re-roots under the seed home, and each fan-out role ships on
# the alias its template variable defaults to: writers on agent-swarm, the
# planner on agent, readers on agent-explore, the skeptic on agent-review.
# Globals:
#   STACK_LITELLM_URL, SEARXNG_URL (default http://host.docker.internal:8181),
#   DRAWIO_URL (default http://host.docker.internal:8185), CONTEXT7_API_KEY (non-empty
#   keeps the context7 block), HOME (default $HOME), GROK_THEME (the [ui] theme name,
#   default grokbuild; the literal auto also emits the auto_dark_theme/auto_light_theme
#   pair, as the template's gate does), GROK_PERMISSION_MODE (the [ui] approval mode,
#   default always-approve), and the seven fan-out knobs GROK_SUBAGENTS_LANE,
#   GROK_EXPLORE_LANE, GROK_PLAN_LANE, GROK_REVIEW_LANE, GROK_SUBAGENT_MAX_CONCURRENT,
#   GROK_SWARM_WIDTH and GROK_SUBAGENT_MAX_DEPTH (1 off, 2 the default, 3 the ceiling).
#   An unusable value falls back, noted on stderr; the DEFAULT_* constants answer only
#   a run that reaches no checkout or no template, naming their owner instead.
# Arguments:
#   $1 - the grok-config.toml.tftpl source
#   $2 - the destination file to write
#   $3 - seed home; replaces the cache-proxy config path the template hardcodes
#        (default $HOME, then /home/coder, which is that literal)
#   $4, $5 - 1 each to keep the context7 and drawio blocks (default 0 each)
# Outputs:
#   The rendered file at $2; one note per refusal
# Returns:
#   0 when the destination is ready; 1 when the source is missing or the render failed
seed_render_grok_config() {
  local src="${1:-}" dest="${2:-}" rendered="" lbrace="" dollar='$' search=""
  local home="${3:-${HOME:-/home/coder}}" keep_ctx7="${4:-0}" keep7="0"
  local keep_drawio="${5:-0}"
  local proxy_lit="" proxy_path="" lane="" slots="" depth="" fleet_width=""
  local explore_lane="" plan_lane="" review_lane="" theme="" mode=""
  local -a theme_sed=()
  # The fan-out knobs. The width and both ceilings are read off the template's own
  # create-form variables in templates/workspace/coder.tf rather than typed here, and
  # the fleet ceiling is the one the width matches on every
  # lane, because agent-swarm is ungated in the rendered config and a session whose
  # default lane is pinned can still name it on any spawn. An operator who pins every
  # lane to one box lowers it here; GROK_SWARM_WIDTH feeds the `# fleet-width:` echo
  # alone, so a home narrowed there keeps the width. The depth is how far below the
  # parent a child may spawn, and a depth-2 child holds one of those streams too, so a
  # spawner is not free and the knob stops at 3. A value the sed could not take safely (a
  # model id is a bare token, the width and the depth are counts) falls back.
  lane="${GROK_SUBAGENTS_LANE:-agent-swarm}"
  if [[ ! ${lane} =~ ^[A-Za-z0-9._-]+$ ]]; then
    note "GROK_SUBAGENTS_LANE='${lane}' is not a model id - using agent-swarm"
    lane="agent-swarm"
  fi
  # The fleet's own width, rendered beside the session's width as `# fleet-width:` so a
  # home whose width came down from an older setting says so on its own face. Ranked, so
  # the number is never a remembered one: the operator's GROK_SWARM_WIDTH, then the
  # product fleet_stream_count derives from this checkout (the deployments the pin-lifted
  # alias places, times the PARALLEL each box serves), then DEFAULT_FLEET_WIDTH for a run
  # that reaches no checkout at all -- and that last path says so on the report rather
  # than letting the constant read as a measurement.
  # The ceiling is derived, never remembered: fleet_stream_count
  # (scripts/lib/spark_recipe.sh) prices it off the reachable checkout.
  local fleet_derived=""
  # shellcheck disable=SC2034 # recipe_parallel reads it across the source line above
  REPO_ROOT_RESOLVED="$(resolve_repo_root 2>/dev/null || true)"
  fleet_derived="$(fleet_stream_count)"
  if [[ ! ${fleet_derived} =~ ^[1-9][0-9]*$ ]]; then
    note "no reachable checkout to price the fleet on - the fleet-width echo uses ${DEFAULT_FLEET_WIDTH}"
    fleet_derived="${DEFAULT_FLEET_WIDTH}"
  fi
  # The width's own default and the two ceilings below belong to the template's
  # create-form variables, so they are read there instead of retyped here:
  # templates/workspace/coder.tf ships the `default` and the `validation` bound for
  # grok_subagent_max_concurrent, and the bound for grok_swarm_width. A home that
  # remembered either figure quietly diverged from every workspace the day the
  # template moved. A seeder constant answers only a run that reaches no template,
  # and that run names the owner's path beside the figure it fell back to.
  local tf_owner="${TEMPLATE_TF:-${REPO_ROOT_RESOLVED}/templates/workspace/coder.tf}"
  local width_default="" width_bound="" swarm_bound=""
  width_default="$(seed_read_template_number grok_subagent_max_concurrent default)"
  width_bound="$(seed_read_template_number grok_subagent_max_concurrent max)"
  swarm_bound="$(seed_read_template_number grok_swarm_width max)"
  if [[ ! ${width_default} =~ ^[1-9][0-9]*$ ]]; then
    note "no template default for grok_subagent_max_concurrent at ${tf_owner} - the width falls back to the seeder's own ${DEFAULT_TEMPLATE_WIDTH}"
    width_default="${DEFAULT_TEMPLATE_WIDTH}"
  fi
  if [[ ! ${width_bound} =~ ^[1-9][0-9]*$ ]]; then
    note "no template bound for grok_subagent_max_concurrent at ${tf_owner} - the ceiling falls back to the seeder's own ${DEFAULT_TEMPLATE_WIDTH_BOUND}"
    width_bound="${DEFAULT_TEMPLATE_WIDTH_BOUND}"
  fi
  if [[ ! ${swarm_bound} =~ ^[1-9][0-9]*$ ]]; then
    note "no template bound for grok_swarm_width at ${tf_owner} - the ceiling falls back to the seeder's own ${DEFAULT_TEMPLATE_WIDTH_BOUND}"
    swarm_bound="${DEFAULT_TEMPLATE_WIDTH_BOUND}"
  fi
  fleet_width="${GROK_SWARM_WIDTH:-${fleet_derived}}"
  if [[ ! ${fleet_width} =~ ^[1-9][0-9]*$ ]]; then
    note "GROK_SWARM_WIDTH='${fleet_width}' is not a count - using the fleet's own ${fleet_derived}"
    fleet_width="${fleet_derived}"
  elif ((fleet_width > swarm_bound)); then
    note "GROK_SWARM_WIDTH='${fleet_width}' is past the fleet's ceiling of ${swarm_bound} (${tf_owner}) - using ${swarm_bound}"
    fleet_width="${swarm_bound}"
  fi
  slots="${GROK_SUBAGENT_MAX_CONCURRENT:-${width_default}}"
  if [[ ! ${slots} =~ ^[1-9][0-9]*$ ]]; then
    note "GROK_SUBAGENT_MAX_CONCURRENT='${slots}' is not a count - using the template's width ${width_default} (${tf_owner})"
    slots="${width_default}"
  elif ((slots > width_bound)); then
    note "GROK_SUBAGENT_MAX_CONCURRENT='${slots}' is past the fleet's ceiling of ${width_bound} (${tf_owner}) - using ${width_bound}"
    slots="${width_bound}"
  fi
  depth="${GROK_SUBAGENT_MAX_DEPTH:-2}"
  if [[ ! ${depth} =~ ^[0-9]+$ ]]; then
    note "GROK_SUBAGENT_MAX_DEPTH='${depth}' is not a count - using the nesting default 2"
    depth="2"
  elif ((depth > 3)); then
    note "GROK_SUBAGENT_MAX_DEPTH='${depth}' is past the nesting ceiling - using 3"
    depth="3"
  elif ((depth < 1)); then
    note "GROK_SUBAGENT_MAX_DEPTH='${depth}' is below the nesting floor - using 1"
    depth="1"
  fi
  # The three role knobs, same defaults as the template variables in
  # templates/workspace/coder.tf, so a contributor home routes a reader, a
  # planner and a skeptic to the same aliases a workspace does. Each one is a
  # separate rollback: point it at a lane the proxy already reloads.
  explore_lane="${GROK_EXPLORE_LANE:-agent-explore}"
  if [[ ! ${explore_lane} =~ ^[A-Za-z0-9._-]+$ ]]; then
    note "GROK_EXPLORE_LANE='${explore_lane}' is not a model id - using agent-explore"
    explore_lane="agent-explore"
  fi
  plan_lane="${GROK_PLAN_LANE:-agent}"
  if [[ ! ${plan_lane} =~ ^[A-Za-z0-9._-]+$ ]]; then
    note "GROK_PLAN_LANE='${plan_lane}' is not a model id - using agent"
    plan_lane="agent"
  fi
  review_lane="${GROK_REVIEW_LANE:-agent-review}"
  if [[ ! ${review_lane} =~ ^[A-Za-z0-9._-]+$ ]]; then
    note "GROK_REVIEW_LANE='${review_lane}' is not a model id - using agent-review"
    review_lane="agent-review"
  fi
  # The Grok UI theme: the same [ui] theme key and the same default the
  # workspace template renders, so a laptop and a workspace agree by default.
  # The literal auto is the CLI's follow-the-system value, and the template
  # gates that CLI's own dark/light pair (groknight / grokday) behind it, so
  # the two rules below resolve the gate the way Terraform would: a fixed
  # theme drops the gated branch whole, auto keeps its body and drops both
  # directives with the empty else.
  theme="${GROK_THEME:-grokbuild}"
  if [[ ! ${theme} =~ ^[A-Za-z0-9._-]+$ ]]; then
    note "GROK_THEME='${theme}' is not a theme name - using grokbuild"
    theme="grokbuild"
  fi
  if [[ ${theme} == "auto" ]]; then
    theme_sed=(-e '/^%{if grok_theme == "auto"~}$/d' -e '/^%{else~}$/,/^$/d')
  else
    theme_sed=(-e '/^%{if grok_theme == "auto"~}$/,/^%{else~}$/d')
  fi
  # The Grok approval mode: the same [ui] permission_mode key and the same
  # default the workspace create form ships, so a laptop approves the way a
  # workspace does. The set is that form's own option list, nothing wider.
  mode="${GROK_PERMISSION_MODE:-always-approve}"
  if [[ ! ${mode} =~ ^(default|ask|auto|always-approve)$ ]]; then
    note "GROK_PERMISSION_MODE='${mode}' is not an approval mode - using always-approve"
    mode="always-approve"
  fi
  # Octal keeps a literal brace out of this file so extract_fn's brace scan
  # stays balanced. The sed below unfolds a doubled dollar into one.
  lbrace="$(printf '\173')"
  search="${SEARXNG_URL:-http://host.docker.internal:8181}"
  # The drawio lane's address, on the search lane's shape: the operator's knob
  # first, then the twin's own default. Without a substitution here the kept
  # block would carry the twin's ${drawio_url} interpolation into a laptop home,
  # where no Coder variable ever resolves it.
  drawio_url="${DRAWIO_URL:-http://host.docker.internal:8185}"
  # A sed replacement reads & as the matched text and | ends the expression, so an
  # operator URL carrying either would re-inject the placeholder into the rendered
  # home or fail the whole render. The guards below see only a surviving terraform
  # directive, so the escape has to happen here rather than in a check afterwards.
  search="$(printf '%s' "${search}" | sed -E 's/[\\&|]/\\&/g')"
  drawio_url="$(printf '%s' "${drawio_url}" | sed -E 's/[\\&|]/\\&/g')"
  if [[ -n ${CONTEXT7_API_KEY:-} || ${keep_ctx7} == "1" ]]; then
    keep7="1"
  fi
  proxy_lit="/home/coder/.grok/mcp-cache-proxy/config.json"
  proxy_path="${home}/.grok/mcp-cache-proxy/config.json"
  if [[ -z ${src} || -z ${dest} ]]; then
    note "seed_render_grok_config needs a source and a destination"
    return 1
  fi
  if [[ ! -f ${src} ]]; then
    note "no ${src} to render - skipped"
    return 1
  fi
  rendered="$(mktemp "${TMPDIR:-/tmp}/evoT1Grok.XXXXXX")" || {
    note "${src}: nowhere to stage the rendered grok config - skipped"
    return 1
  }
  # Drop the gated blocks a contributor seed does not turn on. A kept block
  # (always search, and context7 when keep7 is 1, and drawio when keep_drawio
  # is 1) loses its own if/endif lines but keeps its body. The drawio lane has
  # no key of its own the way context7 has CONTEXT7_API_KEY, so the flag is its
  # whole predicate. Every endif is consumed so a kept block does not leave a
  # directive behind. drop_notifications also drops the [ui.notifications]
  # table the workspace twin carries: this render lands in a laptop home, where
  # the human sits in a native terminal that answers the protocol query and
  # reports focus, so the pin a Coder workspace needs there is a downgrade here
  # (Ghostty loses OSC 777 and the bell fires at the window being watched).
  # The sed re-roots the cache-proxy config path, unfolds the doubled dollar the
  # kept context7 env line carries, and resolves the theme if/else to the branch
  # GROK_THEME names.
  # SELF_DIR is the entry's scripts/ dir; extracted-function tests set it too.
  if ! awk -v keep_context7="${keep7}" -v keep_drawio="${keep_drawio}" \
    -v drop_notifications=1 \
    -f "${SELF_DIR:-${REPO_ROOT}/scripts}/lib/tftpl_strip_gates.awk" "${src}" | sed \
      -e "s|\\\$\\\$${lbrace}|${dollar}${lbrace}|g" \
      -e "s|\${litellm_url}|${STACK_LITELLM_URL}|g" \
      -e 's|\${grok_default_model}|agent-turbo|g' \
      -e 's|\${workspace_affinity_key}|contributor|g' \
      -e "s|\${grok_subagents_lane}|${lane}|g" \
      -e "s|\${grok_explore_lane}|${explore_lane}|g" \
      -e "s|\${grok_plan_lane}|${plan_lane}|g" \
      -e "s|\${grok_review_lane}|${review_lane}|g" \
      -e "s|\${grok_subagent_max_concurrent}|${slots}|g" \
      -e "s|\${grok_subagent_fleet_width}|${fleet_width}|g" \
      -e "s|\${grok_subagent_max_depth}|${depth}|g" \
      -e "s|\${grok_theme}|${theme}|g" \
      "${theme_sed[@]}" \
      -e "s|\${grok_permission_mode}|${mode}|g" \
      -e "s|\${search_url}|${search}|g" \
      -e "s|\${drawio_url}|${drawio_url}|g" \
      -e "s|${proxy_lit}|${proxy_path}|g" \
      >"${rendered}"; then
    rm -f "${rendered}"
    note "${src}: rendering the grok config failed - skipped"
    return 1
  fi
  # The gate stripper only knows the gates it was written against: a gate shape it
  # does not recognize eats the render from that line on, and a gate it leaks
  # leaves its directives behind. Either leaves a seeded home worse than no seed,
  # so the render fails the seed instead of shipping: the width line the sed just
  # filled in must have survived the strip, and no terraform directive may reach
  # the laptop home's parser.
  if ! grep -q '^[[:space:]]*#[[:space:]]*fleet-width:' "${rendered}"; then
    rm -f "${rendered}"
    note "${src}: the fleet-width line did not survive the gate strip - skipped"
    return 1
  fi
  if grep -q "%${lbrace}" "${rendered}"; then
    rm -f "${rendered}"
    note "${src}: a terraform directive survived the gate strip - skipped"
    return 1
  fi
  mv "${rendered}" "${dest}"
  return 0
}

# @function seed_write_helpers
# Rewrite the two terminal helpers startup cats on every boot. They carry no
# ownership marker. Copied from templates/common/ (the same files startup
# interpolates via file()). --dry-run reports and writes nothing.
# Globals:
#   None
# Arguments:
#   $1 - home directory
#   $2 - repo root (payload source)
#   $3 - 1 to report without writing (default 0)
# Outputs:
#   One line per helper; one note when a payload file is missing
# Returns:
#   0, always
seed_write_helpers() {
  local home="${1:-}" root="${2:-}" preview="${3:-0}"
  local src="" name="" path=""
  for name in grok-build-terminal vscode-terminal-tmux; do
    src="${root}/templates/common/${name}.sh"
    path="${home}/.grok/bin/${name}"
    if [[ ! -f ${src} ]]; then
      note "no ${src} to copy - skipped"
      continue
    fi
    if [[ ${preview} == "1" ]]; then
      printf '  .grok/bin/%s: would re-materialize\n' "${name}"
      continue
    fi
    mkdir -p "${home}/.grok/bin"
    if ! cp "${src}" "${path}"; then
      note "could not write ${path} - skipped"
      rm -f "${path}"
      continue
    fi
    chmod +x "${path}"
    printf '  .grok/bin/%s: re-materialized\n' "${name}"
  done
  return 0
}

# @function seed_write_notes_lib
# Copy templates/common/notes-setup.sh to ~/.grok/notes-setup.sh (always
# rewritten; the file is stack-owned). When not a dry-run, source that copy
# with HOME pointed at the target home and, if the repo has an origin, call
# notes_materialize. A missing origin is a note, not a failure.
# Globals:
#   HOME (set to the target home before the library is sourced)
# Arguments:
#   $1 - home directory
#   $2 - repo root (payload source and the clone notes_materialize may touch)
#   $3 - 1 to report without writing (default 0)
# Outputs:
#   One decision line; one note when origin is absent or the library will not source
# Returns:
#   0, always
seed_write_notes_lib() {
  local home="${1:-}" root="${2:-}" preview="${3:-0}"
  local src="" dest="" origin="" ceiling=""
  src="${root}/templates/common/notes-setup.sh"
  dest="${home}/.grok/notes-setup.sh"
  if [[ ! -f ${src} ]]; then
    note "no ${src} to copy - skipped"
    return 0
  fi
  if [[ ${preview} == "1" ]]; then
    printf '  .grok/notes-setup.sh: would re-materialize\n'
    return 0
  fi
  mkdir -p "${home}/.grok"
  cp "${src}" "${dest}"
  printf '  .grok/notes-setup.sh: re-materialized\n'
  HOME="${home}"
  export HOME
  # shellcheck disable=SC1090
  if ! source "${dest}"; then
    note "could not source ${dest} - notes left unmaterialized"
    return 0
  fi
  # Stop git walking into a parent checkout. A payload directory that merely
  # lives inside another repo is not that repo, and must not inherit its origin.
  ceiling="$(cd "$(dirname "${root}")" && pwd -P)"
  if origin="$(GIT_CEILING_DIRECTORIES="${ceiling}" git -C "${root}" remote get-url origin 2>/dev/null)"; then
    GIT_CEILING_DIRECTORIES="${ceiling}" notes_materialize "${root}" "${origin}" || true
  else
    note "no git origin on ${root} - notes.md left unmaterialized"
  fi
  return 0
}

# @function seed_link_vscode_settings
# Point code-server and VS Code at the shared settings.json. A regular file
# already at either path is moved aside to settings.json.pre-shared once, then
# replaced with a symlink. --dry-run reports and writes nothing.
# Globals:
#   None
# Arguments:
#   $1 - home directory
#   $2 - 1 to report without writing (default 0)
# Outputs:
#   One line per link, or one note when the shared file is absent
# Returns:
#   0, always
seed_link_vscode_settings() {
  local home="${1:-}" preview="${2:-0}"
  local shared="" dest=""
  shared="${home}/.shared/vscode/settings.json"
  if [[ ${preview} == "1" ]]; then
    printf '  .local/share/code-server/User/settings.json: would link\n'
    printf '  .config/Code/User/settings.json: would link\n'
    return 0
  fi
  if [[ ! -f ${shared} ]]; then
    note "no ${shared} to link editor settings to - skipped"
    return 0
  fi
  mkdir -p "${home}/.local/share/code-server/User" "${home}/.config/Code/User"
  for dest in \
    "${home}/.local/share/code-server/User/settings.json" \
    "${home}/.config/Code/User/settings.json"; do
    if [[ -e ${dest} && ! -L ${dest} ]]; then
      mv "${dest}" "${dest}.pre-shared"
    fi
    ln -sfn "${shared}" "${dest}"
  done
  printf '  editor settings: linked to .shared/vscode/settings.json\n'
  return 0
}

# @function seed_write_grok_config
# Write ~/.grok/config.toml when it is absent or still stack-owned: either
# marker spelling counts, because the CLI's own settings writer drops comments
# and only the plain TOML key survives that round trip. A file carrying
# neither is left alone unless --force is set. An existing [cli] table is
# carried forward the way startup does. The written file is mode 600.
# Globals:
#   STACK_MARKER_TEXT, STACK_MARKER_TOML (both from lib/config_seed.sh),
#   STACK_LITELLM_URL, CONTEXT7_API_KEY (the last two read through
#   seed_render_grok_config)
# Arguments:
#   $1 - home directory
#   $2 - repo root
#   $3 - 1 to report without writing (default 0)
#   $4 - 1 to overwrite a user-owned file (default 0)
#   $5 - 1 to keep the context7 lane even with no CONTEXT7_API_KEY set
#        (default 0)
#   $6 - 1 to keep the drawio lane (default 0)
# Outputs:
#   One decision line; one note when the render fails
# Returns:
#   0, always
seed_write_grok_config() {
  local home="${1:-}" root="${2:-}" preview="${3:-0}" force="${4:-0}"
  local context7="${5:-0}" drawio="${6:-0}"
  local src="" dest="" state="absent" staged="" cli_block="" forced=""
  src="${root}/templates/workspace/grok-config.toml.tftpl"
  dest="${home}/.grok/config.toml"
  if [[ ${force} == "1" ]]; then
    forced=" (forced)"
  fi
  if [[ -e ${dest} ]]; then
    if grep -qF -e "${STACK_MARKER_TEXT}" -e "${STACK_MARKER_TOML}" "${dest}" 2>/dev/null; then
      state="managed"
    else
      state="user"
    fi
  fi
  if [[ ${state} == "user" && ${force} != "1" ]]; then
    printf '  .grok/config.toml: user-owned, left alone (--force overrides)\n'
    return 0
  fi
  if [[ ${preview} == "1" ]]; then
    printf '  .grok/config.toml: would re-materialize%s\n' "${forced}"
    return 0
  fi
  staged="$(mktemp "${TMPDIR:-/tmp}/evoT1Grok.XXXXXX")"
  cli_block="$(mktemp "${TMPDIR:-/tmp}/evoT1Cli.XXXXXX")"
  if ! seed_render_grok_config "${src}" "${staged}" "${home}" "${context7}" "${drawio}"; then
    rm -f "${staged}" "${cli_block}"
    return 0
  fi
  if [[ -f ${dest} ]]; then
    awk '/^\[cli\][[:space:]]*$/{f=1;print;next} /^\[/{f=0} f' \
      "${dest}" >"${cli_block}" 2>/dev/null || : >"${cli_block}"
  else
    : >"${cli_block}"
  fi
  mkdir -p "${home}/.grok"
  {
    cat "${staged}"
    if [[ -s ${cli_block} ]]; then
      printf '\n'
      cat "${cli_block}"
    fi
  } >"${dest}"
  chmod 600 "${dest}"
  rm -f "${staged}" "${cli_block}"
  if [[ ${state} == "absent" ]]; then
    printf '  .grok/config.toml: seeded\n'
  elif [[ ${state} == "user" ]]; then
    printf '  .grok/config.toml: OVERWRITTEN under --force\n'
  else
    printf '  .grok/config.toml: re-materialized%s\n' "${forced}"
  fi
  return 0
}

# @function seed_write_bashrc_path
# Append the Grok bin PATH line to ~/.bashrc when that file does not already
# name grok/bin. An absent bashrc is created empty first. --dry-run reports
# and writes nothing. This does not install the Grok CLI.
# Globals:
#   None
# Arguments:
#   $1 - home directory
#   $2 - 1 to report without writing (default 0)
# Outputs:
#   One decision line, or one note when .bashrc is not a regular file
# Returns:
#   0, always
seed_write_bashrc_path() {
  local home="${1:-}" preview="${2:-0}"
  local rc=""
  rc="${home}/.bashrc"
  if [[ ${preview} == "1" ]]; then
    if [[ -f ${rc} ]] && grep -q 'grok/bin' "${rc}"; then
      printf '  .bashrc: already names grok/bin\n'
    else
      printf '  .bashrc: would append the grok bin PATH\n'
    fi
    return 0
  fi
  if [[ ! -e ${rc} ]]; then
    : >"${rc}"
  elif [[ ! -f ${rc} ]]; then
    note ".bashrc is not a regular file - skipped"
    return 0
  fi
  if grep -q 'grok/bin' "${rc}"; then
    printf '  .bashrc: already names grok/bin\n'
    return 0
  fi
  printf '\n# Grok Build CLI\nexport PATH="$HOME/.grok/bin:$PATH"\n' >>"${rc}"
  printf '  .bashrc: grok bin PATH appended\n'
  return 0
}

# @function seed_setup_git_credential
# Best-effort `gh auth setup-git` for --devcontainer, and only when GH_TOKEN
# or GITHUB_TOKEN is set. The token is never passed in argv and never written
# by this function. A missing gh, a dry-run, or a failing gh is a note (or a
# silent no-op); the seed still succeeds. HOME is pointed at the target home
# so gh does not edit some other home's gitconfig.
# Globals:
#   GH_TOKEN, GITHUB_TOKEN, HOME
# Arguments:
#   $1 - home directory gh should treat as HOME
#   $2 - 1 when --devcontainer was set (default 0)
#   $3 - 1 to report without calling gh (default 0)
# Outputs:
#   One note when a call is skipped or gh fails; nothing on the no-op paths
# Returns:
#   0, always
seed_setup_git_credential() {
  local home="${1:-}" devcontainer="${2:-0}" preview="${3:-0}"
  if [[ ${devcontainer} != "1" ]]; then
    return 0
  fi
  if [[ -z ${GH_TOKEN:-}${GITHUB_TOKEN:-} ]]; then
    return 0
  fi
  if [[ ${preview} == "1" ]]; then
    note "dry-run: not calling gh auth setup-git"
    return 0
  fi
  if ! has_tool gh; then
    note "gh is not on PATH - skipping gh auth setup-git"
    return 0
  fi
  if [[ -n ${home} ]]; then
    HOME="${home}"
    export HOME
  fi
  if ! gh auth setup-git; then
    note "gh auth setup-git failed - continuing"
  fi
  return 0
}

# @function seed_install_git_hooks
# Point this checkout's git hooks at .githooks, so a contributor container gets
# the commit and push gates without anyone remembering to install them. Scoped to
# --devcontainer for the same reason gh auth setup-git is: a laptop or CI home is
# not a place to change someone's git config unasked. Best-effort and idempotent;
# a missing git, a bare (non-checkout) root, or a failing git config is a note and
# the seed still succeeds.
# Globals:
#   None
# Arguments:
#   $1 - repository root to configure
#   $2 - 1 when --devcontainer was set (default 0)
#   $3 - 1 to report without calling git (default 0)
# Outputs:
#   One phase or note line; nothing on the no-op paths
# Returns:
#   0, always
seed_install_git_hooks() {
  local root="${1:-}" devcontainer="${2:-0}" preview="${3:-0}"
  if [[ ${devcontainer} != "1" ]]; then
    return 0
  fi
  if [[ -z ${root} || ! -d ${root}/.githooks ]]; then
    return 0
  fi
  if [[ ! -d ${root}/.git ]]; then
    note "${root} is not a git checkout - skipping the git hooks"
    return 0
  fi
  if [[ ${preview} == "1" ]]; then
    note "dry-run: not setting core.hooksPath"
    return 0
  fi
  if ! has_tool git; then
    note "git is not on PATH - skipping core.hooksPath"
    return 0
  fi
  # git skips a hook it cannot execute, and a contents-API checkout carries the
  # hooks as 100644, so the mode bit is set here as well as by //scripts:install-hooks.
  if ! chmod 755 "${root}/.githooks/pre-commit" "${root}/.githooks/pre-push" 2>/dev/null; then
    note "could not make .githooks executable - skipping core.hooksPath"
    return 0
  fi
  if ! git -C "${root}" config core.hooksPath .githooks; then
    note "git config core.hooksPath failed - continuing"
  fi
  return 0
}

# @function seed_dev_env
# Seed one home tree: the shared reseed set, then the contributor extras
# (helpers, notes library, editor symlinks, grok config, bashrc PATH).
# Globals:
#   None (callees read STACK_LITELLM_URL, CONTEXT7_API_KEY and the marker texts)
# Arguments:
#   $1 - home directory
#   $2 - repo root
#   $3 - 1 to report without writing (default 0)
#   $4 - 1 to overwrite user-owned files (default 0)
#   $5 - 1 to keep the context7 lane with no CONTEXT7_API_KEY set (default 0)
#   $6 - 1 to keep the drawio lane (default 0)
# Outputs:
#   The reseed report on stdout
# Returns:
#   0 when the home was seeded or reported; 1 when home or root is unusable
seed_dev_env() {
  local home="${1:-}" root="${2:-}" preview="${3:-0}" force="${4:-0}"
  local context7="${5:-0}" drawio="${6:-0}"
  local stage=""
  if [[ -z ${home} || -z ${root} ]]; then
    err "seed_dev_env needs a home directory and a repo root"
    return 1
  fi
  if [[ -e ${home} && ! -d ${home} ]]; then
    err "--home ${home} exists and is not a directory"
    return 1
  fi
  # A dry-run must not create the home either: "write nothing" includes the
  # directory itself. The real seed creates it so a first boot has somewhere
  # to land.
  if [[ ${preview} != "1" ]]; then
    mkdir -p -- "${home}"
  fi
  section "contributor home"
  log "--- ${home} (contributor home) ---"
  stage="$(mktemp -d "${TMPDIR:-/tmp}/evoT1Seed.XXXXXX")"
  phase "writing helpers, notes, and editor links"
  seed_container_seed "" "${home}" "${root}" "${stage}" "${preview}" "${force}"
  seed_write_helpers "${home}" "${root}" "${preview}"
  seed_write_notes_lib "${home}" "${root}" "${preview}"
  seed_link_vscode_settings "${home}" "${preview}"
  phase "rendering grok config"
  seed_write_grok_config "${home}" "${root}" "${preview}" "${force}" "${context7}" "${drawio}"
  phase "writing bashrc PATH"
  seed_write_bashrc_path "${home}" "${preview}"
  rm -rf "${stage}"
  if [[ ${preview} == "1" ]]; then
    ok "planned contributor home ${home}"
  else
    ok "contributor home ${home}"
  fi
  return 0
}

# @function main
# Parse argv and seed one contributor home from this checkout.
# Globals:
#   STACK_LITELLM_URL (a --litellm-url argv wins over the default carried
#   from lib/config_seed.sh and is assigned before the seed)
# Arguments:
#   "$@" - the argv documented in the file header
# Outputs:
#   The seed report on stdout
# Returns:
#   0 when the seed finished; 1 on a usage error or a non-directory --home;
#   5 when no repo root can be proven
main() {
  local home="${HOME:-}"
  local devcontainer=0
  local preview=0
  local force=0
  local context7=0 drawio=0
  local root=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --dry-run) preview=1 ;;
      --force) force=1 ;;
      --devcontainer) devcontainer=1 ;;
      --context7-mcp) context7=1 ;;
      --drawio-mcp) drawio=1 ;;
      --home)
        if [[ $# -lt 2 ]]; then
          err "--home needs a directory"
          usage
          exit 1
        fi
        home="$2"
        shift
        ;;
      --litellm-url)
        if [[ $# -lt 2 ]]; then
          err "--litellm-url needs a url"
          usage
          exit 1
        fi
        # shellcheck disable=SC2034 # seed_render_settings and seed_render_grok_config read it
        STACK_LITELLM_URL="$2"
        shift
        ;;
      -h | --help)
        usage
        exit 0
        ;;
      --*)
        err "unknown option: $1"
        usage
        exit 1
        ;;
      *)
        err "unexpected argument: $1"
        usage
        exit 1
        ;;
    esac
    shift
  done

  root="$(resolve_repo_root)" || exit 5

  if [[ -z ${home} ]]; then
    err "--home needs a directory"
    usage
    exit 1
  fi
  if [[ -e ${home} && ! -d ${home} ]]; then
    die "--home ${home} exists and is not a directory"
  fi

  seed_dev_env "${home}" "${root}" "${preview}" "${force}" "${context7}" "${drawio}" || exit 1
  seed_setup_git_credential "${home}" "${devcontainer}" "${preview}"
  seed_install_git_hooks "${root}" "${devcontainer}" "${preview}"
  summary
  return 0
}

main "$@"
