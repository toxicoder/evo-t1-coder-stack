# shellcheck shell=bash
#
# ## template-push.sh — push Coder template sources (sourced; never executed)
#
# The two Coder templates (`workspace`, `devcontainer`) travel to the
# server as tar streams on stdin, get confirmed through their versions list,
# and then carry their chat-agent routing hint and their autostop default via
# `templates edit`. push-template does both writes per template; the same
# plumbing shape reappears around the devcontainer flow. The primitives live
# here so the entry scripts keep their
# policy and log wording while the plumbing itself stays unit-testable in
# isolation.
#
# Invariants:
#   - Sourcing this file changes no shell options and no cwd. The functions run
#     with the CALLER's options: under `set -e -o pipefail` a failed tar or a
#     non-zero CLI exit surfaces to the caller as a failed command line, which
#     is exactly what the entry scripts count and report.
#   - What ships is a staging copy, never the template dir itself: the stack's
#     seed payloads (GROK_BUILD_AGENTS.md, vscode-alt.svg, notes-setup.sh,
#     tmux.conf, the two terminal helpers, the Coder Agents skill/instructions,
#     the ez- skill trio (ez-learn.SKILL.md, ez-skillify.SKILL.md,
#     ez-create-skill.SKILL.md) and their stack-skills.sh.tftpl seed body, the
#     reflect pair (reflect-and-evolve.SKILL.md
#     with its checklist and its session_signals.py helper,
#     reflect-and-evolve-repo.SKILL.md with its checklist) and their
#     stack-skills.sh.tftpl seed body -- the first member of that pair seeds from
#     its own reflect-seed.sh.tftpl body now, and that body's session sweeper rides
#     reflect-sweeper-seed.sh.tftpl of its own, because the shared argument passed the
#     one-argument ceiling -- the repository-command skills
#     (ez-bazel-first.SKILL.md with its two helpers, ez-strong-types.SKILL.md
#     with its one, stack-repo-commands.SKILL.md with none, and
#     ez-trunk-based-repo.SKILL.md with none) and their
#     stack-repo-skills.sh.tftpl seed body, the /ez-micro-plan planner
#     (ez-micro-plan.SKILL.md with its one helper) and its two seed bodies,
#     ez-micro-plan-seed.sh.tftpl and ez-micro-plan-check-seed.sh.tftpl, which
#     that family needs of its own because the four payloads above pass the
#     one-argument ceiling with them in,
#     trunk-refactor.SKILL.md and its
#     trunk-refactor-seed.sh.tftpl seed body, which that family needs of its own
#     because the five payloads together pass the one-argument ceiling, the fleet
#     suite (six agent
#     definitions *.AGENT.md, three persona overlays *.PERSONA.toml, four
#     parent-side skills *.SKILL.md) and its stack-fleet.sh.tftpl seed body, the
#     advisor suite (documenter.AGENT.md, documenter.SKILL.md, and the four
#     advisor runbooks performance-optimizer.SKILL.md, debugger.SKILL.md,
#     migrator.SKILL.md, ez-code-index.SKILL.md with its
#     ez-code-index.code_index.py helper) and its stack-advisors.sh.tftpl seed
#     body, the pattern suite (five independent multi-agent patterns,
#     builder-verifier.SKILL.md, parallel-lanes.SKILL.md, best-of-n.SKILL.md,
#     council-of-models.SKILL.md, team-of-reviewers.SKILL.md) and its
#     stack-patterns.sh.tftpl seed body, the four hook guards with their
#     manifest and deny list
#     (hooks.evo-t1-hooks.json, hooks.deny-patterns.txt, hooks.secret-guard.sh,
#     hooks.dangerous-command-guard.sh, hooks.post-edit-format.sh,
#     hooks.selective-test-runner.sh) and their stack-hooks.sh.tftpl seed body,
#     the boot-time zone stamp (boot-log.lib.sh, the tz-setup.sh.tftpl body, and
#     the tz.sh entry it installs), the terminal-launchers.sh.tftpl body that
#     lays those two terminal helpers, and the stack-workflows.sh.tftpl body with
#     the four workflow modules it inlines (debug-fix.workflow.js,
#     fleet-verify.workflow.js, implement-reviewed.workflow.js,
#     open-bugs.workflow.js),
#     mcp-cache-proxy.json, the agents-seed.sh.tftpl body that writes
#     ~/.grok/AGENTS.md from GROK_BUILD_AGENTS.md, the infisical-secrets.sh.tftpl
#     body that fetches the workspace's credentials at boot, and
#     gh-token-refresh.sh.tftpl, kept one level above
#     the template dirs under common/) ride along in every
#     staged copy, because that is where the server-side Terraform reads them
#     from.
#   - Symlinks are dereferenced (`tar -h`) so the archive holds regular files.
#     `bazelisk run` materializes templates as runfiles links into the execroot,
#     and Coder's provisioner unpacks the tar into an empty workdir that cannot
#     follow those host paths. A stored symlink therefore plans as "No
#     configuration files".
#   - No timeout cap on the push itself: a server-side Terraform plan+apply
#     legitimately takes minutes; capping it would fail correct pushes.
#   - Credentials travel in the environment (via `docker exec -e NAME` flags),
#     never in argv, where `ps` would show them.
#
# Usage (from an entry script, after `set -euo pipefail` and the repo-root `cd`):
#   # shellcheck source=lib/template-push.sh disable=SC1091
#   source "scripts/lib/template-push.sh"   # sources common.sh + coder_api.sh when needed
# The caller is expected to have resolved DOCKER_BIN, CODER_CONTAINER,
# CONTAINER_API_URL and session_token (defaults and knobs: scripts/lib/coder_api.sh).

if ! declare -f has_tool >/dev/null 2>&1; then
  # shellcheck source=lib/common.sh disable=SC1091
  source "${BASH_SOURCE[0]%/*}/common.sh"
fi
if ! declare -f coder_exec >/dev/null 2>&1; then
  # shellcheck source=lib/coder_api.sh disable=SC1091
  source "${BASH_SOURCE[0]%/*}/coder_api.sh"
fi

# UUID_RE — the version/workspace id shape. template_verify_active lifts the
# ACTIVE version's id out of table output with it; entry scripts that carry
# their own copy may keep it, the guard below only supplies a default.
if [ -z "${UUID_RE:-}" ]; then
  # Quoted literal: the {8}-style quantifiers survive literally, which the
  # ${VAR:-default} form would mangle (expansion ends inside the braces).
  UUID_RE='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'
fi

# template_push_one <name> <dir> [push-args...] - push <dir> as template
# <name>, but never <dir> itself: copy it into a throwaway staging dir, then
# overwrite every file of the stack's common payload dir (GROK_BUILD_AGENTS.md,
# vscode-alt.svg, notes-setup.sh, tmux.conf, grok-build-terminal.sh,
# vscode-terminal-tmux.sh, grok-build-delegation.SKILL.md, ez-learn.SKILL.md,
# ez-skillify.SKILL.md, ez-create-skill.SKILL.md, stack-skills.sh.tftpl,
# reflect-seed.sh.tftpl,
# ez-bazel-first.SKILL.md, ez-bazel-first.owned_files_check.py,
# ez-bazel-first.glob_budget.py, ez-strong-types.SKILL.md,
# ez-strong-types.type_baseline.py, ez-trunk-based-repo.SKILL.md,
# ez-micro-plan.SKILL.md, ez-micro-plan.plan_check.py,
# ez-micro-plan-seed.sh.tftpl, ez-micro-plan-check-seed.sh.tftpl,
# stack-repo-commands.SKILL.md,
# reflect-and-evolve.SKILL.md, reflect-and-evolve.session_signals.py,
# reflect-and-evolve.checklist.md, reflect-seed.sh.tftpl,
# reflect-sweeper-seed.sh.tftpl,
# reflect-and-evolve-repo.SKILL.md,
# reflect-and-evolve-repo.checklist.md, trunk-refactor.SKILL.md,
# trunk-refactor-seed.sh.tftpl,
# explorer.AGENT.md, architect.AGENT.md, implementer.AGENT.md, tester.AGENT.md,
# reviewer.AGENT.md, security-auditor.AGENT.md,
# thorough-researcher.PERSONA.toml, senior-implementer.PERSONA.toml,
# skeptical-reviewer.PERSONA.toml, feature-implementation.SKILL.md,
# skeptical-review.SKILL.md, security-audit.SKILL.md, bug-hunt.SKILL.md,
# documenter.AGENT.md, documenter.SKILL.md, performance-optimizer.SKILL.md,
# debugger.SKILL.md, migrator.SKILL.md, ez-code-index.SKILL.md,
# ez-code-index.code_index.py, builder-verifier.SKILL.md,
# parallel-lanes.SKILL.md, best-of-n.SKILL.md, council-of-models.SKILL.md,
# team-of-reviewers.SKILL.md, stack-advisors.sh.tftpl, stack-patterns.sh.tftpl,
# hooks.evo-t1-hooks.json, hooks.deny-patterns.txt, hooks.secret-guard.sh,
# hooks.dangerous-command-guard.sh, hooks.post-edit-format.sh,
# hooks.selective-test-runner.sh, stack-hooks.sh.tftpl,
# boot-log.lib.sh, tz-setup.sh.tftpl, tz.sh,
# stack-repo-skills.sh.tftpl, terminal-launchers.sh.tftpl, stack-fleet.sh.tftpl,
# stack-workflows.sh.tftpl (the coder_script "stack_workflows" body) with the four
# workflow modules it inlines (debug-fix.workflow.js, fleet-verify.workflow.js,
# implement-reviewed.workflow.js, open-bugs.workflow.js),
# coder-agents.md,
# mcp-cache-proxy.json, agents-seed.sh.tftpl (the coder_script "agents_seed" body) and
# gh-token-refresh.sh.tftpl and infisical-secrets.sh.tftpl (the
# coder_script "infisical_secrets" body), kept one level above the
# template dirs under common/) there with the common copies. Both templates'
# main.tf reads those payloads - seed text, notes library, tmux, helpers,
# agent skill/instructions and the gh-token-refresh body through file() /
# templatefile(), the editor icon with filebase64() - and the server resolves
# those references inside the pushed copy, which is why the copy must carry
# them.
# The staged tree then streams as the tar on stdin. .terraform/ is excluded:
# it is gitignored provider cache, and pushing it would put the plan's
# provider binaries into the version's Filestore row. Symlinks are dumped as
# their targets (`tar -h`): a runfiles tree is all links, and Coder unpacks
# the archive without following host paths, so a stored symlink plans as an
# empty Terraform directory. A missing payload is a hard stop - the push
# would die in the server's Terraform anyway; naming the missing file here
# costs the operator one line instead of a confused debugging session there.
# A run that never resolved CODER_CONTAINER (or a staging copy that lost a
# payload, or that still holds a symlink) stops the same way, before any CLI
# call. Trailing arguments are appended verbatim to the CLI
# line, so a caller's shared `--var` array passes through:
#   template_push_one "$name" "$dir" ${vars[@]+"${vars[@]}"}
# The token stays out of argv via -e NAME (value through the environment);
# stdin is the tar, which is why the exec runs with -i — no -t (no TTY) on
# either half, exactly the role compose's -T -i pair used to play.
# @function template_push_one
# Stage a template dir with the common payload copies, then push it as a tar.
# .terraform is excluded; symlinks are dereferenced into regular files; a
# staged copy always carries the payloads, and a payload missing from
# common/ (or an unresolved CODER_CONTAINER, or a leftover symlink) fails
# the push before the CLI runs.
# Globals:
#   DOCKER_BIN, CODER_CONTAINER, CONTAINER_API_URL, session_token
# Arguments:
#   $1 - template name; $2 - directory; remaining args pass to templates push
# Outputs:
#   The coder CLI's output; one error line per missing payload, missing
#   staged main.tf, or leftover symlink on stderr
# Returns:
#   The pipeline's status; 1 when the staging dir, a payload, a leftover
#   symlink, or the copy fails
template_push_one() {
  local name="$1" dir="$2"
  shift 2
  local stage="" common="" payload="" missing="" push_rc=0
  stage="$(mktemp -d)" || return 1
  if [ -z "${CODER_CONTAINER:-}" ]; then
    rm -rf "${stage}"
    printf 'error: %s: no coder container was resolved (CODER_CONTAINER is empty) - nothing was pushed\n' "${name}" >&2
    return 1
  fi
  common="$(dirname "${dir}")/common"
  for payload in \
    GROK_BUILD_AGENTS.md \
    vscode-alt.svg \
    notes-setup.sh \
    tmux.conf \
    grok-build-terminal.sh \
    vscode-terminal-tmux.sh \
    grok-build-delegation.SKILL.md \
    ez-learn.SKILL.md \
    ez-skillify.SKILL.md \
    ez-create-skill.SKILL.md \
    ez-bazel-first.SKILL.md \
    ez-bazel-first.owned_files_check.py \
    ez-bazel-first.glob_budget.py \
    ez-strong-types.SKILL.md \
    ez-strong-types.type_baseline.py \
    ez-trunk-based-repo.SKILL.md \
    ez-micro-plan.SKILL.md \
    ez-micro-plan.plan_check.py \
    stack-repo-commands.SKILL.md \
    reflect-and-evolve.SKILL.md \
    reflect-and-evolve.session_signals.py \
    reflect-and-evolve.checklist.md \
    reflect-and-evolve-repo.SKILL.md \
    reflect-and-evolve-repo.checklist.md \
    trunk-refactor.SKILL.md \
    noca-ops.SKILL.md \
    explorer.AGENT.md \
    architect.AGENT.md \
    implementer.AGENT.md \
    tester.AGENT.md \
    reviewer.AGENT.md \
    security-auditor.AGENT.md \
    thorough-researcher.PERSONA.toml \
    senior-implementer.PERSONA.toml \
    skeptical-reviewer.PERSONA.toml \
    feature-implementation.SKILL.md \
    skeptical-review.SKILL.md \
    security-audit.SKILL.md \
    bug-hunt.SKILL.md \
    documenter.SKILL.md \
    documenter.AGENT.md \
    performance-optimizer.SKILL.md \
    debugger.SKILL.md \
    migrator.SKILL.md \
    ez-code-index.SKILL.md \
    ez-code-index.code_index.py \
    builder-verifier.SKILL.md \
    parallel-lanes.SKILL.md \
    best-of-n.SKILL.md \
    council-of-models.SKILL.md \
    team-of-reviewers.SKILL.md \
    hooks.evo-t1-hooks.json \
    hooks.deny-patterns.txt \
    hooks.secret-guard.sh \
    hooks.dangerous-command-guard.sh \
    hooks.post-edit-format.sh \
    hooks.selective-test-runner.sh \
    coder-agents.md \
    mcp-cache-proxy.json \
    gh-token-refresh.sh.tftpl \
    infisical-secrets.sh.tftpl \
    agents-seed.sh.tftpl \
    stack-skills.sh.tftpl \
    reflect-seed.sh.tftpl \
    reflect-sweeper-seed.sh.tftpl \
    boot-log.lib.sh \
    tz-setup.sh.tftpl \
    tz.sh \
    terminal-launchers.sh.tftpl \
    stack-repo-skills.sh.tftpl \
    ez-micro-plan-seed.sh.tftpl \
    ez-micro-plan-check-seed.sh.tftpl \
    trunk-refactor-seed.sh.tftpl \
    noca-ops-seed.sh.tftpl \
    stack-advisors.sh.tftpl \
    stack-patterns.sh.tftpl \
    stack-hooks.sh.tftpl \
    stack-workflows.sh.tftpl \
    debug-fix.workflow.js \
    fleet-verify.workflow.js \
    implement-reviewed.workflow.js \
    open-bugs.workflow.js \
    stack-fleet.sh.tftpl; do
    if [ ! -f "${common}/${payload}" ]; then
      printf 'error: %s: %s/%s is missing - main.tf reads it from the pushed copy, so no push works without it\n' \
        "${name}" "${common}" "${payload}" >&2
      missing=1
    fi
  done
  if [ -n "${missing}" ]; then
    rm -rf "${stage}"
    return 1
  fi
  # The staging copy is built rather than streamed from the template dir
  # directly, so the common payload copies can be dropped in beside main.tf -
  # and they overwrite any same-named file the dir still carries: one source
  # of truth per payload, so the per-template twins cannot drift back apart.
  # -h dumps symlink targets as regular files: bazelisk run's runfiles tree
  # is links into the execroot, and Coder unpacks this tar in an empty
  # workdir that cannot follow those host paths (coder/coder#19310).
  if ! { tar -C "${dir}" --exclude=./.terraform -h -cf - . | tar -xf - -C "${stage}" &&
    cp -f "${common}"/* "${stage}/"; }; then
    rm -rf "${stage}"
    printf 'error: %s: could not stage %s (with %s) - nothing was pushed\n' \
      "${name}" "${dir}" "${common}" >&2
    return 1
  fi
  if [ ! -f "${stage}/main.tf" ]; then
    rm -rf "${stage}"
    printf 'error: %s: staged copy has no main.tf - nothing was pushed\n' "${name}" >&2
    return 1
  fi
  if [ -n "$(find "${stage}" -type l)" ]; then
    rm -rf "${stage}"
    printf 'error: %s: staged copy still contains a symlink - Coder unpacks the archive without following host runfiles links, so this would plan as an empty directory\n' \
      "${name}" >&2
    return 1
  fi
  # shellcheck disable=SC2086 # DOCKER_BIN may legitimately hold "sudo docker"
  tar -C "${stage}" -h -cf - . |
    CODER_URL="${CONTAINER_API_URL:-}" CODER_SESSION_TOKEN="${session_token:-}" \
      ${DOCKER_BIN} exec -i -e CODER_URL -e CODER_SESSION_TOKEN "${CODER_CONTAINER}" \
      coder templates push "${name}" --directory - --yes "$@"
  push_rc=$?
  rm -rf "${stage}"
  return "${push_rc}"
}

# template_verify_active <name> — confirm <name> reached an ACTIVE version: a
# push can exit 0 while leaving the template inactive (a failing Terraform run
# produces a version that is present but never activated), and an inactive
# template offers no workspace dropdown. Prints the active version's id on
# success; on failure prints the CLI output plus one error line to stderr and
# returns non-zero, leaving the caller to count failures.
# Table output, not -o json: the JSON form nests the whole TemplateVersion, so
# finding the active version's id would need a JSON parser this repo does not
# depend on. The active cell renders as the word "Active" (ANSI-wrapped, but
# contiguous), so the id is taken from that row; the header row carries the
# same word and no uuid.
# @function template_verify_active
# Print the ACTIVE version id of a template, or fail when there is none.
# Globals:
#   UUID_RE, coder_exec, CODER_CONTAINER
# Arguments:
#   $1 - template name
# Outputs:
#   The version id on stdout; the CLI dump and an error line on failure
# Returns:
#   0 when an active id is found; 1 otherwise
template_verify_active() {
  local name="$1" verify_rc=0 verify_out="" active_id=""
  verify_out="$(coder_exec templates versions list "${name}" --column id --column active 2>&1)" || verify_rc=$?
  if [ "${verify_rc}" != "0" ]; then
    printf '%s\n' "${verify_out}" >&2
    printf 'error: pushed %s but could not read its versions (exit %s) — inspect from the host: docker exec %s coder templates versions list %s\n' \
      "${name}" "${verify_rc}" "${CODER_CONTAINER:-}" "${name}" >&2
    return 1
  fi
  active_id="$(printf '%s\n' "${verify_out}" |
    grep -i active |
    grep -oE "${UUID_RE}" |
    sed -n '1p' || true)"
  if [ -z "${active_id}" ]; then
    printf '%s\n' "${verify_out}" >&2
    printf 'error: pushed %s but it has no active version — new workspaces cannot use it; inspect: docker exec %s coder templates versions list %s\n' \
      "${name}" "${CODER_CONTAINER:-}" "${name}" >&2
    return 1
  fi
  printf '%s' "${active_id}"
}

# template_set_description <name> <text> — send the routing hint the Coder
# Agents chat reads to pick a template (push has no --description flag, so the
# text travels on the template row; the same write the UI's editor makes).
# Advisory by design: prints nothing, returns non-zero on failure, and treats
# an empty <text> as a skip (return 0) — the caller owns the log wording.
# @function template_set_description
# Set a template description. An empty description is a skip.
# Globals:
#   coder_exec
# Arguments:
#   $1 - template name; $2 - description text
# Outputs:
#   None
# Returns:
#   0 on success or an empty description; the CLI's status otherwise
template_set_description() {
  if [ "$#" -lt 2 ] || [ -z "${2}" ]; then
    return 0
  fi
  coder_exec templates edit "${1}" --description "${2}" >/dev/null 2>&1
}

# template_set_autostop_off <name> — pin <name>'s autostop defaults OFF: a 0 default TTL
# and a 0 activity bump. Coder reads the template's default TTL ("Default autostop" in the
# UI) when it seeds a workspace, and that field defaults to 24 h — the same 24 h
# `coder templates create --default-ttl` carries. Non-nil is what gives a new workspace a
# stop deadline and pre-ticks the create form's "Enable Autostop" checkbox; pinned to 0
# there is no deadline and nothing to extend, so a workspace stays up until its owner
# stops it. `templates push` has no TTL flag, which makes this the only write that can
# move the value, and it is advisory like the description write: prints nothing, returns
# non-zero on failure, and leaves the log wording to the caller.
# @function template_set_autostop_off
# Set a template's default TTL and activity bump to 0, which leaves autostop disabled.
# Globals:
#   coder_exec
# Arguments:
#   $1 - template name
# Outputs:
#   None
# Returns:
#   0 on success; the CLI's status otherwise
template_set_autostop_off() {
  coder_exec templates edit "${1}" --default-ttl 0 --activity-bump 0 >/dev/null 2>&1
}
