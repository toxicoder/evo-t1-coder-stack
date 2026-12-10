#!/usr/bin/env bats
#
# ## grok-subagent-slots.bats - hermetic coverage for the fan-out seam
#
# Three things decide whether a fan-out on this stack is parallel at all, and all
# three are text in a template someone can edit: every subagent type a session can
# spawn has to ride a lane, each role on the alias that suits the work (a named type
# with no entry inherits the parent's model, which is how a swarm wave ends up
# queued behind one box anyway), the width has to be grok_subagent_max_concurrent's
# own shipped 24 on every lane rather than follow the default lane, the operator
# docs have to keep teaching that rule, and the rulebook has to tell the parent to
# fill
# the slots it was
# given. Each is pinned for both template twins, and the seed body's own literals
# are pinned so a re-hardcoded default cannot sneak back in.
#
# Usage: bazelisk test //tests:bats_grok_subagent_slots_test   (from any cwd)
# Safety: reads the checkout only; writes nothing.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
CONFIG_TWINS=()
CODER_TWINS=()
MAIN_TWINS=()
FANOUT_DOCS=()
WIDTH_DOCS=()
PEAK_SCOPE_DOCS=()
RULEBOOK=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  CONFIG_TWINS=("${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl"
    "${REPO_ROOT}/templates/devcontainer/grok-config.toml.tftpl")
  CODER_TWINS=("${REPO_ROOT}/templates/workspace/coder.tf"
    "${REPO_ROOT}/templates/devcontainer/coder.tf")
  MAIN_TWINS=("${REPO_ROOT}/templates/workspace/main.tf"
    "${REPO_ROOT}/templates/devcontainer/main.tf")
  RULEBOOK="${REPO_ROOT}/templates/common/GROK_BUILD_AGENTS.md"
  # The three pages that teach the sweeper's fan-out notes, and so the only three that can
  # claim its peak measures one fan-out session. Named by hand like the rulebook: this is
  # one sentence on three pages, not a kind of file.
  PEAK_SCOPE_DOCS=("${RULEBOOK}"
    "${REPO_ROOT}/docs/grok-build-and-agents.md"
    "${REPO_ROOT}/docs/troubleshooting.md")
  FANOUT_DOCS=("${REPO_ROOT}/README.md"
    "${REPO_ROOT}/docs/coder-templates.md"
    "${REPO_ROOT}/docs/grok-build-and-agents.md"
    "${REPO_ROOT}/docs/litellm-routing.md"
    "${REPO_ROOT}/docs/config-updates.md")
  # The pages a width gets copied from: the operator front door, the two guides that
  # explain the lanes, the template reference whose variable table restates both widths,
  # the two runbooks an operator follows when a fleet misbehaves, the Hermes page that
  # documents the chat assistant's own lanes, the Hermes routing skill
  # a chat assistant reads, the proxy config's own comments, both coder.tf twins'
  # variable descriptions, and the operator CLI that compares every Spark box against
  # the recipe's streams figure. Every one of them is already in this suite's runfiles
  # through //:entry_docs, //docs:content, //:stack_data, and the //scripts:doc_sources
  # that _BATS_COMMON hands every suite.
  WIDTH_DOCS=("${REPO_ROOT}/README.md"
    "${REPO_ROOT}/docs/litellm-routing.md"
    "${REPO_ROOT}/docs/grok-build-and-agents.md"
    "${REPO_ROOT}/docs/config-updates.md"
    "${REPO_ROOT}/docs/coder-templates.md"
    "${REPO_ROOT}/docs/troubleshooting.md"
    # Named by hand beside the routing page, because this is the page the chat assistant's
    # own lanes are documented on and it taught the alias count the roster answers.
    "${REPO_ROOT}/docs/hermes.md"
    "${REPO_ROOT}/hermes/skills/model-routing/SKILL.md"
    "${REPO_ROOT}/litellm/config.yaml"
    "${REPO_ROOT}/templates/workspace/coder.tf"
    "${REPO_ROOT}/templates/devcontainer/coder.tf"
    # Named by hand like the rulebook, because it is one file rather than a kind: this is
    # the operator CLI that walks every Spark box and holds it to the recipe's streams
    # figure, so it is exactly where a box count gets typed out by someone who just read
    # a terminal.
    "${REPO_ROOT}/scripts/spark-verify.sh"
    # Named by hand like the rulebook, because it is one file rather than a kind: this
    # is the operator CLI that reads the rendered width and prices the profile against
    # it, so its own comments are where a retired figure or an outlived cap gets typed
    # out by someone who just read the code.
    "${REPO_ROOT}/scripts/subagent-check.sh")
  local file
  # The rest of the set is globbed rather than listed, because these are the files a
  # remembered figure gets written back into. Both main.tf twins and both grok-config
  # twins carry the fan-out sizing comment in their own prose, and templates/common holds
  # the skill seeds, role definitions, persona overlays, coder_script bodies, and the
  # workflow modules scripts/lib/config_seed.sh seeds into ~/.grok/workflows, that every
  # workspace boots with -- a figure copied into one of those is seeded into every
  # ~/.grok and outlives every operator page above. Globbing them means a third twin or a
  # twenty-second seed is scanned the day it lands, with no list here to update. The
  # rulebook is named by hand because it is one file rather than a kind, and the suite
  # already holds it in RULEBOOK.
  local seed_glob
  for seed_glob in '*/main.tf' '*/grok-config.toml.tftpl' 'common/*.SKILL.md' \
    'common/*.AGENT.md' 'common/*.PERSONA.toml' 'common/*.sh.tftpl' \
    'common/*.workflow.js' 'common/*.py'; do
    for file in "${REPO_ROOT}"/templates/${seed_glob}; do
      if [[ -e "${file}" ]]; then
        WIDTH_DOCS+=("${file}")
      fi
    done
  done
  WIDTH_DOCS+=("${RULEBOOK}")
  for file in "${CONFIG_TWINS[@]}" "${CODER_TWINS[@]}" "${MAIN_TWINS[@]}" "${RULEBOOK}"; do
    [ -f "${file}" ] || skip "no ${file} in the checkout"
  done
}

# subagents_block <file> - the rendered [subagents] and [subagents.models] text,
# comments dropped so a rewording cannot pass or fail a structural assertion.
subagents_block() {
  sed -n '/^\[subagents\]/,/^\[mcp_servers\./p' "$1" | grep -v '^#' | sed '/^$/d'
}

@test "subagents config: both twins take the width from the template variable" {
  local file block
  for file in "${CONFIG_TWINS[@]}"; do
    run grep -F 'max_concurrent = ${grok_subagent_max_concurrent}' "${file}"
    [ "${status}" -eq 0 ] || {
      echo "${file} hardcodes the fan-out width" >&2
      return 1
    }
    run grep -F 'limit_behavior = "queue"' "${file}"
    [ "${status}" -eq 0 ] || {
      echo "${file} fails a spawn that overflows the cap" >&2
      return 1
    }
    # sampling_limit is deliberately absent from the block: it defaults to
    # max_concurrent, and pinning both lets the two caps drift apart. Read the
    # comment-stripped block, since the prose explains the omission by naming it.
    block="$(subagents_block "${file}")"
    [[ "${block}" != *sampling_limit* ]] || {
      echo "${file} pins sampling_limit beside max_concurrent" >&2
      return 1
    }
  done
}

@test "subagents config: both twins echo the fleet width on the line above the width" {
  # An explicit --var owns max_concurrent and lives in the Coder database, which no
  # agent inside a workspace can read or clear, so a width that outlived the
  # template that set it is invisible from here unless the ceiling the fleet was
  # built at rides in the same table. //scripts:subagent-check and the boot
  # advisory both read the two numbers as a pair, so that is the shape asserted:
  # the comment as the width's own preceding line, inside [subagents], once each.
  # A line parked anywhere else in the file is prose nothing compares.
  #
  # The comment renders in two shapes - bare when the derivation note is empty,
  # parenthetical when it is set - and the twins reach them by different template
  # syntax: the workspace twin switches between two lines with %{if}/%{else}, the
  # devcontainer twin appends the note inline. Both shapes and the note as a
  # rendered value are pinned per twin below; the bare line stays the note-empty
  # render, so the echo still precedes max_concurrent in what the file renders.
  local file pair expected
  for file in "${CONFIG_TWINS[@]}"; do
    pair="$(sed -n '/^\[subagents\]/,/^\[mcp_servers\./p' "${file}" \
      | grep -E '^(# fleet-width:|max_concurrent =)' || true)"
    case "${file}" in
      */templates/workspace/*)
        expected=$'# fleet-width: ${grok_subagent_fleet_width} (${grok_fleet_note})\n# fleet-width: ${grok_subagent_fleet_width}\nmax_concurrent = ${grok_subagent_max_concurrent}'
        ;;
      *)
        expected=$'# fleet-width: ${grok_subagent_fleet_width}${grok_fleet_note == "" ? "" : " (${grok_fleet_note})"}\nmax_concurrent = ${grok_subagent_max_concurrent}'
        ;;
    esac
    assert_eq "${file} fleet-width echo" "${expected}" "${pair}"
  done
}

@test "subagents config: every subagent type rides a lane, each role on its own" {
  # One knob per role, and no type left unpinned: a named type with no entry
  # inherits the parent's model, which is how a fleet ends up queued behind the
  # box that spawned it. The writers follow the fan-out knob; the readers, the
  # planner and the skeptic each have their own, so a cheap alias serves the
  # evidence-gathering half of a wave and a deep one serves the review.
  local file type var entry
  for file in "${CONFIG_TWINS[@]}"; do
    for entry in \
      'general-purpose ${grok_subagents_lane}' \
      'implementer ${grok_subagents_lane}' \
      'documenter ${grok_subagents_lane}' \
      'tester ${grok_subagents_lane}' \
      'explore ${grok_explore_lane}' \
      'explorer ${grok_explore_lane}' \
      'plan ${grok_plan_lane}' \
      'architect ${grok_plan_lane}' \
      'reviewer ${grok_review_lane}' \
      'security-auditor ${grok_review_lane}'; do
      read -r type var <<<"${entry}"
      run grep -F "${type} = \"${var}\"" "${file}"
      [ "${status}" -eq 0 ] || {
        echo "${file} leaves ${type} off ${var}" >&2
        return 1
      }
    done
    # And the derived half: the list above is a claim about which roles exist, so
    # a seventh definition added to templates/common/ slips past it unpinned and
    # inherits the parent's model - which is the exact failure the block exists to
    # prevent. Enumerate the definitions from the tree and require each one's own
    # line, so an unpinned role is a red gate rather than a fleet queued behind
    # the box that spawned it.
    local def stem
    for def in "${REPO_ROOT}"/templates/common/*.AGENT.md; do
      [ -e "${def}" ] || continue
      stem="$(basename "${def}" .AGENT.md)"
      run grep -E "^${stem} = \"\\\$\{grok_[a-z_]*lane\}\"" "${file}"
      [ "${status}" -eq 0 ] || {
        echo "${file} defines no [subagents.models] pin for the ${stem} role" >&2
        return 1
      }
    done
  done
}

@test "subagents config: the two twins agree on the block byte for byte" {
  # Template syntax is not rendered text: the workspace twin switches the
  # fleet-width echo's two shapes with %{if}/%{else} while the devcontainer twin
  # appends the note inline, so the directive-only lines are dropped beside the
  # comments and the comparison stays on what the two templates render.
  local left right
  left="$(subagents_block "${CONFIG_TWINS[0]}" | grep -v '^%{')"
  right="$(subagents_block "${CONFIG_TWINS[1]}" | grep -v '^%{')"
  assert_eq "twins agree on [subagents]" "${left}" "${right}"
}

@test "subagents config: both twins take the nesting depth from the template variable" {
  # The width caps one parent's own children; the depth says how far below it the
  # tree may grow. Both are rendered numbers, so neither may be a literal here:
  # a hardcoded depth is a knob the operator cannot turn back to 1.
  local file
  for file in "${CONFIG_TWINS[@]}"; do
    run grep -F 'max_depth = ${grok_subagent_max_depth}' "${file}"
    [ "${status}" -eq 0 ] || {
      echo "${file} hardcodes the nesting depth" >&2
      return 1
    }
  done
}

@test "subagents config: both twins let the parent steer a live child" {
  # Without this the only way to redirect a running child is to kill it and
  # respawn it, which throws away everything it had already gathered. Assert it
  # inside [features], where a dropped key would silently render as false.
  local file block
  for file in "${CONFIG_TWINS[@]}"; do
    block="$(awk '/^\[features\]/{f=1;next} /^\[/{f=0} f' "${file}")"
    [[ "${block}" == *'active_agent_messages = true'* ]] || {
      echo "${file} does not set active_agent_messages = true in [features]" >&2
      return 1
    }
  done
}

@test "subagent depth: both coder.tf twins declare it and bound it at 1..3" {
  # 1 is the no-nesting rollback, 2 is the shipped default that lets a child spawn
  # read-only mappers, 3 the operator's experiment ceiling - the same bounded-knob
  # shape the width variable uses. Assert inside the variable block: each twin
  # carries other default     = 2 lines a file-wide grep cannot tell apart.
  local file block
  for file in "${CODER_TWINS[@]}"; do
    block="$(awk '/^variable "grok_subagent_max_depth" \{/,/^\}/' "${file}")"
    [[ -n "${block}" ]] || {
      echo "${file} has no grok_subagent_max_depth variable, so the depth is a literal" >&2
      return 1
    }
    [[ "${block}" == *'default     = 2'* ]] || {
      echo "${file} does not ship depth 2, the depth that lets a child spawn mappers" >&2
      return 1
    }
    [[ "${block}" == *'var.grok_subagent_max_depth >= 1 && var.grok_subagent_max_depth <= 3'* ]] || {
      echo "${file} renders the depth without bounding it at 1..3" >&2
      return 1
    }
  done
}

@test "subagent width: both coder.tf twins ship the seed's own width and validate the override" {
  local file block seed shipped
  seed="${REPO_ROOT}/scripts/seed-dev-env.sh"
  fleet_source_ready "${seed}" || return 1
  shipped="$(seed_slots_default "${seed}")"
  [[ "${shipped}" =~ ^[1-9][0-9]*$ ]] || {
    echo "cannot derive the shipped session width from ${seed}" >&2
    return 1
  }
  for file in "${CODER_TWINS[@]}"; do
    # Assert inside the variable block: grok_swarm_width carries the identical
    # default     = 24 line two blocks above, so a file-wide grep cannot tell the
    # two apart and passes even when the width variable ships nothing.
    block="$(awk '/^variable "grok_subagent_max_concurrent" \{/,/^\}/' "${file}")"
    [[ -n "${block}" ]] || {
      echo "${file} has no grok_subagent_max_concurrent variable, so the width is a literal" >&2
      return 1
    }
    # The shipped figure, not null: the width is this variable's own number on every
    # lane. A null default tied it to grok_swarm_width, so an operator who shrank the
    # fleet's ceiling also narrowed every queue beside it. The figure is read off the
    # seed's own assignment rather than typed here, because the seed is the copy that
    # really reaches a rendered [subagents] table and a twin holding any other number
    # is the drift this comparison exists to catch -- a literal here would keep
    # agreeing with the old width after the render moved.
    require_session_width 'the twin width default' "${file}" \
      "$(tf_subagent_width_default "${file}")" "${shipped}" || return 1
    # The == null arm is the explicit-null opt-in: it is what makes passing null
    # legal, which is the one case that hands the width to grok_swarm_width. The
    # rest of the condition is the 1..64 bound on every explicit value.
    run grep -F 'var.grok_subagent_max_concurrent == null ||' "${file}"
    [ "${status}" -eq 0 ] || {
      echo "${file} lost the == null validation arm, so an explicit null cannot take the fleet ceiling" >&2
      return 1
    }
    # The 1..64 bound beside the null arm. width_message_figures_ok compares
    # the message to this condition, so a joint regression of both to the old
    # ceiling would pass that check; the condition itself is held here.
    run grep -F 'var.grok_subagent_max_concurrent >= 1 && var.grok_subagent_max_concurrent <= 64' "${file}"
    [ "${status}" -eq 0 ] || {
      echo "${file} lost the 1..64 bound on an explicit grok_subagent_max_concurrent, so the render accepts a width beyond the template's ceiling" >&2
      return 1
    }
    # The writer lane has to name the types it routes, or the description is the only
    # place a reader learns which four keys it moves. Asserted by key name rather than
    # by a quoted sentence: the prose is the template's to reword and the four keys are
    # the contract. The set is filtered out of the same L0 list the rendered block is
    # held to below, so the writers are named once in this file.
    local lane_block writer
    lane_block="$(awk '/^variable "grok_subagents_lane" \{/,/^\}/' "${file}")"
    [[ -n "${lane_block}" ]] || {
      echo "${file} has no grok_subagents_lane variable, so no writer has a lane" >&2
      return 1
    }
    while IFS= read -r writer; do
      [[ "${lane_block}" == *"${writer}"* ]] || {
        echo "${file} describes grok_subagents_lane without naming ${writer}, a type it routes" >&2
        return 1
      }
    done < <(printf '%s\n' "$(l0_pinned_pairs)" \
      | awk -v lane='${grok_subagents_lane}' '$2 == lane {print $1}')
    # Each role lane is a declared variable with its own default and its own
    # validator: the default is what makes the routing the shipped behaviour, and
    # the regex is what keeps a typo out of a rendered model id.
    local role
    for role in grok_explore_lane grok_plan_lane grok_review_lane; do
      run grep -F "variable \"${role}\"" "${file}"
      [ "${status}" -eq 0 ] || {
        echo "${file} has no ${role} variable, so the role cannot be rolled back alone" >&2
        return 1
      }
      run grep -F "can(regex(\"^[a-z0-9._-]+\$\", var.${role}))" "${file}"
      [ "${status}" -eq 0 ] || {
        echo "${file} renders ${role} without validating it is a model id" >&2
        return 1
      }
    done
  done
}

@test "subagents config: the role defaults are local Spark aliases" {
  # A role default is the routing most workspaces get, so it has to name a Spark
  # group in litellm/config.yaml. The agent- prefix pin is what keeps a cloud
  # model id from ever arriving in a rendered lane.
  local file
  for file in "${CODER_TWINS[@]}"; do
    run grep -F 'default     = "agent-explore"' "${file}"
    [ "${status}" -eq 0 ] || {
      echo "${file} has no agent-explore default for the reader lane" >&2
      return 1
    }
    run grep -F 'default     = "agent-review"' "${file}"
    [ "${status}" -eq 0 ] || {
      echo "${file} has no agent-review default for the skeptic lane" >&2
      return 1
    }
  done
}

@test "subagent lane: both coder.tf twins default the writers to the swarm lane" {
  # This default is the routing every workspace that passes no --var gets, and the
  # width is derived from it, so a re-hardcoded "agent" here quietly puts the whole
  # fleet behind one box again. Assert it inside the variable block: each twin
  # carries a grok_plan_lane default     = "agent" line that a file-wide grep
  # cannot tell apart from this one.
  #
  # Pin the two neighbours in the same pass. A blanket flip to agent-swarm would take
  # the session model and the planner with it, and only this test can see that it did:
  # the session model decides which lane the parent conversation runs on - the shipped
  # agent-turbo puts it on the Turbo vLLM box - and the planner stays pinned on purpose
  # because one planner steers every wave after it.
  local file block
  for file in "${CODER_TWINS[@]}"; do
    block="$(awk '/^variable "grok_subagents_lane" \{/,/^\}/' "${file}")"
    [[ "${block}" == *'default     = "agent-swarm"'* ]] || {
      echo "${file} does not default grok_subagents_lane to agent-swarm" >&2
      return 1
    }
    block="$(awk '/^variable "grok_default_model" \{/,/^\}/' "${file}")"
    [[ "${block}" == *'default     = "agent-turbo"'* ]] || {
      echo "${file} does not default grok_default_model to agent-turbo" >&2
      return 1
    }
    block="$(awk '/^variable "grok_plan_lane" \{/,/^\}/' "${file}")"
    [[ "${block}" == *'default     = "agent"'* ]] || {
      echo "${file} does not default grok_plan_lane to agent" >&2
      return 1
    }
  done
}

@test "subagent width: both main.tf twins keep the variable's ternary and ban the lane-tied width" {
  # The shipped 24 comes from the variable itself; this map passes it through on
  # every lane. The width used to follow the lane: 15 on agent-swarm, 4 on a pinned
  # one. That was right only while the lane was a workspace-wide decision, and it is
  # not: the agent-swarm model block is ungated, so a session whose default lane is
  # pinned can still name the swarm lane on any spawn. A config sized at one box's
  # PARALLEL then caps a swarm the user was one argument away from, which is the
  # failure this assertion now forbids. The : var.grok_swarm_width arm answers only a
  # caller that passes grok_subagent_max_concurrent = null on purpose, and an explicit
  # --var still overrides.
  local file
  for file in "${MAIN_TWINS[@]}"; do
    run grep -F 'var.grok_subagent_max_concurrent != null ? var.grok_subagent_max_concurrent' "${file}"
    [ "${status}" -eq 0 ] || {
      echo "${file} feeds the raw variable, so the operator override is dead" >&2
      return 1
    }
    run grep -F ': var.grok_swarm_width' "${file}"
    [ "${status}" -eq 0 ] || {
      echo "${file} lost the explicit-null arm that hands the width to the fleet's ceiling" >&2
      return 1
    }
    if grep -qF 'var.grok_subagents_lane == "agent-swarm" ? 15 : 4' "${file}"; then
      echo "${file} re-tied the width to the default lane, capping a swarm the user can still choose" >&2
      return 1
    fi
  done
}

@test "subagent width: both main.tf twins feed the fleet-width echo from the fleet" {
  # The token is a render input like every other one in this map: dropped, the
  # plan fails on an undefined variable; fed from the operator's override instead,
  # the two rendered numbers always agree and the pair diagnoses nothing. Assert it
  # inside the grok_config vars map, where a key aimed at another templatefile()
  # call would still leave the config rendering no fleet width.
  local file block
  for file in "${MAIN_TWINS[@]}"; do
    block="$(sed -n '/grok_config = templatefile(/,/^[[:space:]]*})/p' "${file}")"
    [[ "${block}" == *'grok_subagent_fleet_width = var.grok_swarm_width'* ]] || {
      echo "${file} does not feed the fleet-width echo from the fleet's own width" >&2
      return 1
    }
    [[ "${block}" != *'grok_subagent_fleet_width = var.grok_subagent_max_concurrent'* ]] || {
      echo "${file} feeds the echo the override, so width and fleet can never disagree" >&2
      return 1
    }
    # The note rides the same map: a push-derived note that never reaches the
    # render cannot parenthesize the width line, and the boot probe reads its
    # box count off that parenthetical, so the feed is the probe's own input.
    if ! printf '%s\n' "${block}" |
      grep -Eq 'grok_fleet_note[[:space:]]+=[[:space:]]+var\.grok_fleet_note'; then
      echo "${file} does not feed the fleet note from the operator's variable, so a push-derived note renders no parenthetical" >&2
      return 1
    fi
  done
}

@test "subagent depth: both main.tf twins pass it into the render" {
  # The variable is dead unless it reaches the same templatefile() vars map that
  # carries the width, so an operator --var that renders nothing is worse than no
  # knob at all.
  local file
  for file in "${MAIN_TWINS[@]}"; do
    run grep -F 'grok_subagent_max_depth = var.grok_subagent_max_depth' "${file}"
    [ "${status}" -eq 0 ] || {
      echo "${file} renders the config without the operator's depth" >&2
      return 1
    }
  done
}

@test "subagent width: both coder.tf twins declare the fleet width as a validated variable" {
  local file block
  for file in "${CODER_TWINS[@]}"; do
    block="$(awk '/^variable "grok_swarm_width" \{/,/^\}/' "${file}")"
    [[ -n "${block}" ]] || {
      echo "${file} has no grok_swarm_width variable, so the fleet width is a literal" >&2
      return 1
    }
    [[ "${block}" == *'default     = 24'* ]] || {
      echo "${file} does not default grok_swarm_width to the fleet's 24 streams" >&2
      return 1
    }
    [[ "${block}" == *'var.grok_swarm_width >= 1 && var.grok_swarm_width <= 64'* ]] || {
      echo "${file} renders grok_swarm_width without validating the count" >&2
      return 1
    }
    width_message_figures_ok "${file}" 'grok_swarm_width' || return 1
  done
}

@test "subagent width: both coder.tf twins declare the fleet note as a string with an empty default" {
  # The note rides the same render as the width: push-template forwards a derived
  # sentence into it, and the `# fleet-width:` line parenthesizes it when set. A
  # twin that dropped the variable, or typed a non-empty default, renders a note
  # no push can reach or never renders the bare shape; the empty default is what
  # keeps the bare line the note-less render.
  local file block
  for file in "${CODER_TWINS[@]}"; do
    block="$(awk '/^variable "grok_fleet_note" \{/,/^\}/' "${file}")"
    [[ -n "${block}" ]] || {
      echo "${file} has no grok_fleet_note variable, so the fleet-width note cannot be fed" >&2
      return 1
    }
    [[ "${block}" == *'type        = string'* ]] || {
      echo "${file} declares grok_fleet_note without a string type" >&2
      return 1
    }
    [[ "${block}" == *'default     = ""'* ]] || {
      echo "${file} does not default grok_fleet_note to empty, so the bare shape never renders" >&2
      return 1
    }
  done
}

@test "subagent width: neither twin's validation names a figure its own condition does not state" {
  # Both width variables used to carry the shipped figure inside their own error_message as
  # well as inside their default, and nothing compared the two, so retuning a default left
  # the sentence telling an operator a number the form no longer ships. Terraform gives a
  # validation no way to read its variable's default, so the fix is that the message owns no
  # such copy: the bound is the figure it may print, because the condition beside it states
  # that one too. Asserted for both width variables in both twins, each figure read off its
  # own block, so this suite holds no width of its own to agree with itself.
  local file
  for file in "${CODER_TWINS[@]}"; do
    width_message_figures_ok "${file}" 'grok_subagent_max_concurrent' || return 1
  done
}

@test "subagent width: a validation that quotes a figure its condition does not state is refused" {
  # The test above reads through three readers, and a reader that answers nothing reads
  # exactly like a clean file, so each side is shown on a scratch copy of the workspace twin
  # through those same readers. The copy has to read green before anything moves it, or a
  # red would only prove the fixture was broken; and every figure planted here is derived
  # out of the copy, never typed.
  local scratch copy name default bound
  scratch="$(make_scratch)"
  copy="${scratch}/coder.tf"
  name='grok_subagent_max_concurrent'
  cp "${REPO_ROOT}/templates/workspace/coder.tf" "${copy}" || return 1
  width_message_figures_ok "${copy}" "${name}" || return 1
  default="$(tf_variable_default "${copy}" "${name}")"
  [[ "${default}" =~ ^[1-9][0-9]*$ ]] || {
    echo "the copy ships no readable ${name} default to plant" >&2
    return 1
  }

  # The drift shape the twin shipped: the message names its own shipped default, which is
  # not one of the bounds its condition states.
  sed -i "/^variable \"${name}\" [{]/,/^}/ s/must be a whole number/must be ${default} (the shipped default), another whole number/" "${copy}"
  [[ "$(tf_variable_error_message "${copy}" "${name}")" == *"${default}"* ]] || {
    echo "the planted copy does not name ${default}, so the plant matched nothing" >&2
    return 1
  }
  if width_message_figures_ok "${copy}" "${name}"; then
    echo "a message that names its own shipped default ${default} still read as clean" >&2
    return 1
  fi

  # The same sentence gone stale the other way: the bound moves and the message keeps the
  # figures it was written with, so it no longer states what the condition enforces.
  cp "${REPO_ROOT}/templates/workspace/coder.tf" "${copy}" || return 1
  bound="$(tf_variable_bounds "${copy}" "${name}" | tail -n 1)"
  [[ "${bound}" =~ ^[1-9][0-9]*$ ]] || {
    echo "the copy states no upper bound to move" >&2
    return 1
  }
  sed -i "/^variable \"${name}\" [{]/,/^}/ s/<= ${bound}/<= $((bound + 1))/" "${copy}"
  [[ "$(tf_variable_bounds "${copy}" "${name}" | tail -n 1)" == "$((bound + 1))" ]] || {
    echo "the copy still states the bound ${bound}, so the move matched nothing" >&2
    return 1
  }
  if width_message_figures_ok "${copy}" "${name}"; then
    echo "a message still naming ${bound} after the bound moved read as clean" >&2
    return 1
  fi

  # And the case the fix buys: the default moves alone, the message keeps passing, because
  # it holds no copy of the figure that could go stale.
  cp "${REPO_ROOT}/templates/workspace/coder.tf" "${copy}" || return 1
  sed -i "/^variable \"${name}\" [{]/,/^}/ s/^\([[:space:]]*default[[:space:]]*=[[:space:]]*\)[1-9][0-9]*$/\1$((default + 1))/" "${copy}"
  [[ "$(tf_variable_default "${copy}" "${name}")" == "$((default + 1))" ]] || {
    echo "the copy still ships the default ${default}, so the retune matched nothing" >&2
    return 1
  }
  width_message_figures_ok "${copy}" "${name}" || {
    echo "retuning ${name}'s default alone made its message read as drift, so the message still carries the figure" >&2
    return 1
  }
}

@test "swarm lane: every generated config can reach agent-swarm whatever the default lane" {
  # The whole point of sizing every config at the fleet width. If the alias block
  # ever sits behind a %{if} gate, or the width is the only swarm-sized thing in
  # the file, then "the user can choose the swarm" is a sentence about a lane that
  # is not always there. Assert it in both twins and in the contributor seed.
  local file block
  for file in "${CONFIG_TWINS[@]}"; do
    run grep -F '[model."agent-swarm"]' "${file}"
    [ "${status}" -eq 0 ] || {
      echo "${file} has no agent-swarm alias block at all" >&2
      return 1
    }
    # Ungated: no %{if ...} may be OPEN at that header. Counting opens alone was
    # the first version of this check, and it failed any file whose leading tables
    # carry a balanced gate -- the [ui] theme block is one, and [ui] has to be the
    # first table in the file. The rule the comment states is "no %{if may open ...
    # without a matching endif before it", so the honest measure is opens minus
    # closes, and a file that opens the gate and never closes it is still caught.
    local opens closes
    opens="$(sed -n '1,/\[model\."agent-swarm"\]/p' "${file}" | grep -c '^%{if' || true)"
    closes="$(sed -n '1,/\[model\."agent-swarm"\]/p' "${file}" | grep -c '^%{endif' || true)"
    [ "$((opens - closes))" -eq 0 ] || {
      echo "${file} leaves $((opens - closes)) gate(s) open before [model.\"agent-swarm\"]; the swarm lane must always render" >&2
      return 1
    }
    run grep -F 'enabled = true' "${file}"
    [ "${status}" -eq 0 ] || {
      echo "${file} can ship with [subagents] disabled" >&2
      return 1
    }
  done
  # The seed renders the same template, so it has to carry the swarm alias in its
  # own default rather than drop it: an unpinned seed home would lose the lane.
  run grep -F 'GROK_SUBAGENTS_LANE:-agent-swarm' "${REPO_ROOT}/scripts/seed-dev-env.sh"
  [ "${status}" -eq 0 ] || {
    echo "seed-dev-env.sh no longer defaults a contributor home onto the swarm lane" >&2
    return 1
  }
}

@test "contributor seed: the lane and the width are variables with their own defaults" {
  local seed="${REPO_ROOT}/scripts/seed-dev-env.sh"
  [ -f "${seed}" ] || skip "no scripts/seed-dev-env.sh in the checkout"
  run grep -F 'GROK_SUBAGENTS_LANE' "${seed}"
  [ "${status}" -eq 0 ]
  run grep -F 'GROK_SUBAGENT_MAX_CONCURRENT' "${seed}"
  [ "${status}" -eq 0 ]
  # The width stays an overridable variable, and its own default is the figure the seed
  # ships: not a lane-conditional pinned width, and not GROK_SWARM_WIDTH, which a
  # contributor home could shrink alone. A home that sized itself at one box could not
  # run the swarm a session there can name on any spawn. The figure is read out of the
  # seed's own assignment rather than written down here, so a seed that moves the width
  # moves this assertion with it instead of leaving it agreeing with the old number.
  local shipped
  shipped="$(seed_slots_default "${seed}")"
  [[ "${shipped}" =~ ^[1-9][0-9]*$ ]] || {
    echo "cannot derive the shipped session width from ${seed}" >&2
    return 1
  }
  # The width stays an operator override, and the figure behind that override comes from
  # the template rather than from a copy the seeder keeps. Both halves are pinned: the
  # knob is still there, and the seam that fills it is the read of the owner's default.
  run grep -F 'slots="${GROK_SUBAGENT_MAX_CONCURRENT:-${width_default}}"' "${seed}"
  [ "${status}" -eq 0 ] || {
    echo "seed-dev-env.sh no longer defaults a contributor home to the width it derives" >&2
    return 1
  }
  run grep -F 'seed_read_template_number grok_subagent_max_concurrent default' "${seed}"
  [ "${status}" -eq 0 ] || {
    echo "seed-dev-env.sh no longer asks the workspace template for the width it ships" >&2
    return 1
  }
  # The seeder keeps one width of its own, for the run that reaches no checkout. It is a
  # second copy of the figure on the one path no render walks, so a template retune that
  # forgot it strands a contributor home behind the render in silence. Same witness, held
  # the same way.
  require_session_width "the seeder's last-resort width" "${seed}" \
    "$(seed_slots_fallback "${seed}")" "${shipped}" || return 1
  if grep -qF 'slots="4"' "${seed}"; then
    echo "seed-dev-env.sh re-introduced the pinned-lane width of 4" >&2
    return 1
  fi
  run grep -F 'GROK_EXPLORE_LANE' "${seed}"
  [ "${status}" -eq 0 ]
  run grep -F 'GROK_REVIEW_LANE' "${seed}"
  [ "${status}" -eq 0 ]
  # The two tokens must be substituted from those reads. A re-hardcoded literal
  # here is how a contributor home drifts from what a template --var renders.
  run grep -F "s|\\\${grok_subagents_lane}|\${lane}|g" "${seed}"
  [ "${status}" -eq 0 ] || {
    echo "seed-dev-env.sh no longer substitutes the lane from a variable" >&2
    return 1
  }
  run grep -F "s|\\\${grok_subagent_max_concurrent}|\${slots}|g" "${seed}"
  [ "${status}" -eq 0 ] || {
    echo "seed-dev-env.sh no longer substitutes the width from a variable" >&2
    return 1
  }
  # A contributor home gets the same role routing a workspace does, so the three
  # role tokens are substituted too.
  local role
  for role in grok_explore_lane grok_plan_lane grok_review_lane; do
    run grep -F "s|\\\${${role}}|" "${seed}"
    [ "${status}" -eq 0 ] || {
      echo "seed-dev-env.sh leaves \${${role}} unsubstituted" >&2
      return 1
    }
  done
}

@test "contributor seed: the nesting depth is a variable, not a literal" {
  local seed="${REPO_ROOT}/scripts/seed-dev-env.sh"
  [ -f "${seed}" ] || skip "no scripts/seed-dev-env.sh in the checkout"
  # The seed's own fallback is the shipped default, so a contributor home that
  # passes no env nests the way a workspace that passes no --var does.
  run grep -F 'GROK_SUBAGENT_MAX_DEPTH:-2' "${seed}"
  [ "${status}" -eq 0 ] || {
    echo "seed-dev-env.sh no longer defaults a contributor home to depth 2" >&2
    return 1
  }
  # And the token is substituted from that read, the way the width token is: a
  # re-hardcoded literal here is how a contributor home drifts from a render.
  run grep -F "s|\\\${grok_subagent_max_depth}|\${depth}|g" "${seed}"
  [ "${status}" -eq 0 ] || {
    echo "seed-dev-env.sh no longer substitutes the depth from a variable" >&2
    return 1
  }
}

@test "rulebook: the parent is told to fill the slots and to prove the wave" {
  local phrase
  for phrase in \
    '[subagents] max_concurrent' \
    'fill every slot' \
    'agent-swarm' \
    'plan_check.py .grok/plans/' \
    'ctx/L0.md' \
    'Promotion is your job' \
    'a task that wants more is two tasks' \
    'Mandatory independent review' \
    'Any wave of three or more independent children rides `agent-swarm`' \
    'ends with an independent skeptic on `agent-review`' \
    'wrote none of the change reviewed it'; do
    run grep -F -- "${phrase}" "${RULEBOOK}"
    [ "${status}" -eq 0 ] || {
      echo "the seed dropped: ${phrase}" >&2
      return 1
    }
  done
  # The negative pin is the point: the old literal cap is what kept a swarm
  # session at a quarter of the fleet it was given, and an agent obeys the
  # number it can see.
  run grep -F 'max 4 in-flight subagents' "${RULEBOOK}"
  [ "${status}" -ne 0 ] || {
    echo "the seed re-adopted a hard-coded in-flight cap" >&2
    return 1
  }
}

@test "rulebook: the parent is taught the tree budget and the review panel" {
  # The width caps one parent's own children; nothing in the file says what a child
  # that spawns costs the fleet, so an agent filling its slots can still over-admit
  # streams. And the review phase has to read as a wave dispatched in one turn, or
  # the parent queues its skeptics one at a time. Both are arithmetic the parent can
  # only obey if it can see it. And the file has to say which layer enforces which
  # half of the nesting rule: a parent that reads the tools list as the whole guard
  # will let a spawner ship a file, since `tester` keeps `write` for its test.
  local phrase
  for phrase in \
    '1 + spawns' \
    'sum the in-flight' \
    'at or below the fleet' \
    'panel of three angles sent in one turn' \
    'who may spawn at all' \
    'holds a spawner to shipping nothing' \
    'splits the angle into units' \
    'one per acceptance check for requirements' \
    're-runs itself what comes back broken' \
    'carries `spawns:` for the mappers it runs'; do
    run grep -F -- "${phrase}" "${RULEBOOK}"
    [ "${status}" -eq 0 ] || {
      echo "the seed dropped: ${phrase}" >&2
      return 1
    }
  done
}

# The checker's opening-wave rule is prose in two seeds before it is code in the checker.
# templates/common/ez-micro-plan.plan_check.py measures wave 1 against the plan's own
# producer count capped by the slots, with the `review:` panel out of both sides, and
# refuses two shapes: work that waited on nothing and stayed behind, and a wave that went
# out with every producer shipped while a task in it held more files than a micro task
# carries. A plan whose whole producer count sits below the session's slots is not
# refused, and its widths only print on stderr beside the cost line. A parent that read
# only a seed learns the retired blanket promise instead -- that the checker "refuses
# every wave narrower than the session's slots" -- and answers it by inventing a task to
# look busy, which is the failure both branches were cut to stop. So the wording is
# pinned in the two seeds a parent reads before wave 1, and every row is shown
# load-bearing by the perturbation that reopens exactly its own gap.

# @function width_rule_surfaces
# Print the parent-facing seeds that state the checker's opening-wave rule.
# Globals:
#   RULEBOOK
#   REPO_ROOT
# Arguments:
#   None
# Outputs:
#   One absolute path per line, on stdout
# Returns:
#   0
width_rule_surfaces() {
  printf '%s\n' "${RULEBOOK}" \
    "${REPO_ROOT}/templates/common/ez-micro-plan.SKILL.md"
}

# @function width_rule_flatten
# Print <file> as a single line with runs of whitespace squeezed, so a sentence the seed
# wraps across lines matches the same literal a reader would search for.
# Globals:
#   None
# Arguments:
#   $1 - the file to read
# Outputs:
#   The flattened text, on stdout
# Returns:
#   0 always, so an unreadable file answers empty and the caller's fleet_source_ready is
#   what reports a missing payload
width_rule_flatten() {
  tr '\n' ' ' <"${1}" 2>/dev/null | tr -s ' '
}

# @function width_rule_needle_rows
# Print the wording the opening-wave rule has to keep, one row per needle as
# <scope><TAB><needle><TAB><patch>. <scope> is both (every surface) or rulebook (the seed
# that carries the slot obligation and names the CLI the figure comes from). <patch> is
# the wording that reopens exactly that needle's gap: it stands in for the needle on a
# scratch copy and the same assertion has to go red there while every other needle still
# matches. No row types a fleet width, a box count, or a stream count -- this suite's own
# retired-width scan refuses a digit the seed does not name a reader for -- so the width
# is named by //scripts:subagent-check and the figures are the checker's own <n>-style
# placeholders.
# Globals:
#   None
# Arguments:
#   None
# Outputs:
#   One tab-separated row per needle, on stdout
# Returns:
#   0
width_rule_needle_rows() {
  printf '%s\t%s\t%s\n' both \
    "the plan's own producer count capped by the slots" \
    "the slots figure alone"
  printf '%s\t%s\t%s\n' both \
    "the \`review:\` panel counted on neither side" \
    "the \`review:\` panel counted on both sides"
  printf '%s\t%s\t%s\n' both \
    "waited on nothing and stayed behind" \
    "were dispatched last"
  printf '%s\t%s\t%s\n' both \
    "with every producer shipped" \
    "with the panel shipped"
  printf '%s\t%s\t%s\n' both \
    "more files than a micro task carries" \
    "more files than anyone minded"
  printf '%s\t%s\t%s\n' both \
    "one file per task is how the seats fill" \
    "a fatter task is how the seats fill"
  printf '%s\t%s\t%s\n' both \
    "producer count sits below the slots is not refused" \
    "producer count sits below the slots is refused"
  printf '%s\t%s\t%s\n' both \
    "as \`ready: <n> | wave: <w> | slots: <s>\` beside \`cost: <n> streams of <fleet>\`" \
    "on stdout and nowhere else"
  printf '%s\t%s\t%s\n' both \
    "nothing in it can fill the fleet" \
    "the fleet is always fillable"
  printf '%s\t%s\t%s\n' rulebook \
    "the \`slots\` figure \`bazelisk run //scripts:subagent-check\` prints" \
    "the figure you remember"
}

# @function width_rule_retired_rows
# Print the blanket promises the two-branch rule replaced, one per line. Each is the
# sentence a parent used to read and act on: it promises a refusal for every narrow wave,
# which is what asks for a filler task in a plan that genuinely is small.
# Globals:
#   None
# Arguments:
#   None
# Outputs:
#   One retired sentence fragment per line, on stdout
# Returns:
#   0
width_rule_retired_rows() {
  printf '%s\n' \
    "refuses every wave narrower than the session's slots" \
    "Every wave narrower than the session's slots is refused" \
    "an opening wave narrower than its ready set" \
    "refuses any wave whose task count stands below the slot count" \
    "refuses any wave whose task count is below the slot count" \
    "a wave under it is a refusal"
}

@test "opening wave: the seeds state both branches and the small-plan reading" {
  local file scope needle patch rows flat hits=0
  while IFS= read -r file; do
    fleet_source_ready "${file}" || return 1
    rows="$(width_rule_needle_rows)"
    while IFS=$'\t' read -r scope needle patch; do
      [[ -n "${needle}" ]] || continue
      [[ "${scope}" == both ||
        ( "${scope}" == rulebook && "${file}" == "${RULEBOOK}" ) ]] || continue
      hits=$((hits + 1))
      flat="$(width_rule_flatten "${file}")"
      [[ "${flat}" == *"${needle}"* ]] || {
        printf '%s lost the opening-wave wording: %s\n' "${file}" "${needle}" >&2
        return 1
      }
    done <<<"${rows}"
  done < <(width_rule_surfaces)
  (( hits > 0 )) || {
    echo "no needle row matched any surface, so this test proved nothing" >&2
    return 1
  }
}

@test "opening wave: every needle is load-bearing and its patch reopens only its own gap" {
  # Green first, then the patch, then red -- a red a broken fixture would also produce
  # proves nothing. And the other needles have to survive the patch: a rewrite that took
  # the whole paragraph out would pass a strip-only check while still claiming the rule is
  # taught.
  local scratch file scope needle patch rows flat perturbed other_scope other_needle
  scratch="$(make_scratch)"
  while IFS= read -r file; do
    fleet_source_ready "${file}" || return 1
    rows="$(width_rule_needle_rows)"
    while IFS=$'\t' read -r scope needle patch; do
      [[ -n "${needle}" ]] || continue
      [[ "${scope}" == both ||
        ( "${scope}" == rulebook && "${file}" == "${RULEBOOK}" ) ]] || continue
      local probe="${scratch}/${file##*/}"
      cp "${file}" "${probe}" || return 1
      flat="$(width_rule_flatten "${probe}")"
      [[ "${flat}" == *"${needle}"* ]] || {
        printf 'the copy of %s read red before the patch, so the red below would prove nothing: %s\n' \
          "${file}" "${needle}" >&2
        return 1
      }
      perturbed="${flat//${needle}/${patch}}"
      [[ "${perturbed}" != "${flat}" ]] || {
        printf 'the patch matched nothing in the copy of %s, so the needle is not the literal above: %s\n' \
          "${file}" "${needle}" >&2
        return 1
      }
      printf '%s\n' "${perturbed}" >"${probe}"
      flat="$(width_rule_flatten "${probe}")"
      [[ "${flat}" != *"${needle}"* ]] || {
        printf '%s still carries %s after the patch, so the pin matches something else\n' \
          "${file}" "${needle}" >&2
        return 1
      }
      while IFS=$'\t' read -r other_scope other_needle _; do
        [[ -n "${other_needle}" ]] || continue
        [[ "${other_needle}" != "${needle}" ]] || continue
        [[ "${other_scope}" == both ||
          ( "${other_scope}" == rulebook && "${file}" == "${RULEBOOK}" ) ]] || continue
        [[ "${flat}" == *"${other_needle}"* ]] || {
          printf 'the patch for %s also took out %s in the copy of %s, so those two gaps are one gap\n' \
            "${needle}" "${other_needle}" "${file}" >&2
          return 1
        }
      done <<<"${rows}"
    done <<<"${rows}"
  done < <(width_rule_surfaces)
}

@test "opening wave: the retired blanket promise is gone from both seeds" {
  local file flat retired
  while IFS= read -r file; do
    fleet_source_ready "${file}" || return 1
    flat="$(width_rule_flatten "${file}")"
    while IFS= read -r retired; do
      [[ -n "${retired}" ]] || continue
      [[ "${flat}" != *"${retired}"* ]] || {
        printf '%s re-adopted the blanket promise: %s\n' "${file}" "${retired}" >&2
        printf 'wave 1 is refused in two shapes and a plan with fewer producers than seats is not refused at all; say so, do not restore the promise\n' >&2
        return 1
      }
    done <<<"$(width_rule_retired_rows)"
  done < <(width_rule_surfaces)
}

@test "opening wave: replanting one retired promise turns that pin red" {
  # The absence test above reads like any file that was never opened, so each retired
  # sentence is written back into a scratch copy of each seed and the same absence check
  # has to refuse it there.
  local scratch file flat retired
  scratch="$(make_scratch)"
  while IFS= read -r file; do
    fleet_source_ready "${file}" || return 1
    while IFS= read -r retired; do
      [[ -n "${retired}" ]] || continue
      local probe="${scratch}/${file##*/}"
      cp "${file}" "${probe}" || return 1
      flat="$(width_rule_flatten "${probe}")"
      [[ "${flat}" != *"${retired}"* ]] || {
        printf 'the copy of %s already carried the retired promise before the replant: %s\n' \
          "${file}" "${retired}" >&2
        return 1
      }
      printf '%s %s\n' "${flat}" "${retired}" >"${probe}"
      flat="$(width_rule_flatten "${probe}")"
      [[ "${flat}" == *"${retired}"* ]] || {
        printf 'the replanted promise did not land in the copy of %s, so the absence check above reads nothing: %s\n' \
          "${file}" "${retired}" >&2
        return 1
      }
    done <<<"$(width_rule_retired_rows)"
  done < <(width_rule_surfaces)
}

@test "micro-plan skill: the seed names a checker that exists in the payload" {
  local skill="${REPO_ROOT}/templates/common/ez-micro-plan.SKILL.md"
  local checker="${REPO_ROOT}/templates/common/ez-micro-plan.plan_check.py"
  [ -f "${skill}" ] || skip "no ez-micro-plan.SKILL.md payload in the checkout"
  [ -f "${checker}" ] || {
    echo "ez-micro-plan.SKILL.md is seeded without its checker" >&2
    return 1
  }
  run grep -F 'ez-micro-plan/scripts/plan_check.py' "${skill}"
  [ "${status}" -eq 0 ] || {
    echo "the skill names a checker path the seed does not write" >&2
    return 1
  }
  # The format the checker parses and the format the skill teaches have to be the
  # same document: every section heading the checker requires is in the body.
  local section
  for section in '## Goal' '## Dispatch' '## Lanes' '## Tasks' '## Ledger'; do
    run grep -F -- "${section}" "${skill}"
    [ "${status}" -eq 0 ] || {
      echo "the skill stopped teaching ${section}" >&2
      return 1
    }
  done
  run grep -F 'ez-micro-plan v1' "${skill}"
  [ "${status}" -eq 0 ]
  run grep -F 'ez-micro-plan v1' "${checker}"
  [ "${status}" -eq 0 ]
}

@test "fan-out docs: no operator doc re-ties the width to the default lane" {
  # The width used to follow grok_subagents_lane: 15 on agent-swarm, 4 on a pinned
  # one. main.tf has rendered the variable's own 24 on every lane since, but four
  # operator docs kept teaching the old rule because nothing read them -- the stale
  # terraform ternary was still printed verbatim in the agents guide. This refuses
  # the retired wording and requires grok_swarm_width to be named -- the fleet's own
  # ceiling, and the width only for a caller that passes null on purpose -- so the
  # prose cannot drift from main.tf again unnoticed.
  local file flat pattern
  local -a banned=(
    'width.{0,60}follows? the (lane|writers)'
    'width.{0,60}(deriv[ey]|derived|derives|derivation|taken|comes|set).{0,15}(from|by|off) the lane'
    'asks the lane'
    '4 on a pinned (one|lane)'
    '(15|24) on the unpinned.{0,40}lane'
    '(15|24) : 4'
    'stays at 4'
    'where 4 comes from'
  )
  for file in "${FANOUT_DOCS[@]}"; do
    # A missing page is a failure here, not a skip: the setup probe skips the
    # whole file, and a suite that skips reads identical to one that passes.
    [ -f "${file}" ] || {
      echo "${file} is not in the runfiles: add its filegroup to this suite's _SUITE_PAYLOAD entry" >&2
      return 1
    }
    # Match sentences, not lines. This prose is hard-wrapped, and the stale
    # sentence this gate was written for ran across three source lines, so a
    # per-line grep walked straight past it and reported the page clean.
    flat="$(tr '\n' ' ' <"${file}" | tr -s ' ')"
    # A sentence that calls itself history, or denies the retired rule, may keep
    # the old wording. The gate exists to stop the current rule being wrong, not
    # to forbid documenting what was retired or stating the negative.
    flat="$(printf '%s' "${flat}" \
      | sed -E "s/[^.]*\b(retired|used to|no longer|historical|formerly|does not|doesn't|never|independent of)\b[^.]*\.//Ig")"
    for pattern in "${banned[@]}"; do
      if printf '%s' "${flat}" | grep -qiE -- "${pattern}"; then
        echo "${file} still teaches the retired width rule (${pattern})" >&2
        printf '%s' "${flat}" | grep -oiE -- ".{0,50}${pattern}.{0,50}" | head -1 >&2
        return 1
      fi
    done
    run grep -F 'grok_swarm_width' "${file}"
    [ "${status}" -eq 0 ] || {
      echo "${file} never names grok_swarm_width, the fleet's own ceiling and the width only on an explicit null" >&2
      return 1
    }
  done
}

# The four hand-maintained copies of the fleet's width: FLEET_DEFAULT in the plan
# checker, grok_swarm_width's default in each coder.tf twin, and the seed's
# GROK_SWARM_WIDTH fallback. Nothing reads one from another, so a checker that still
# waves a 24-wide plan through while the template renders 4 is invisible from inside
# a workspace -- the operator just gets a fleet that queues. The product is never
# repeated here: the fleet's width is derived the way //scripts:subagent-check
# derives it, from the boxes the agent-swarm alias spreads over and the PARALLEL
# each box serves, so a fifth literal 24 in this file is itself a finding rather
# than the thing the assertions lean on.

# fleet_source_ready <file> - a payload missing from the runfiles is a failure here,
# not a skip: the agreement below reads the same when nothing was ever read.
fleet_source_ready() {
  [ -f "${1}" ] || {
    echo "${1} is not in the runfiles: add its filegroup to this suite's _SUITE_PAYLOAD entry" >&2
    return 1
  }
}

# @function swarm_deployment_count
# Print how many deployments the pin-lifted agent-swarm alias places a fan-out over:
# the same `id: agent-swarm-spark-*` list scripts/lib/spark_recipe.sh's
# fleet_stream_count multiplies the recipe's PARALLEL by. Counted here as its own
# reader so a fleet row can name the box factor it priced against, and so the recipe's
# own host list has an independent figure to be held to.
# Globals:
#   None
# Arguments:
#   $1 - the proxy config holding the deployment list
# Outputs:
#   The count on stdout, zero when the config names no such deployment
# Returns:
#   0 always, so a list with nothing in it reads as a count and not as a failure
swarm_deployment_count() {
  grep -c '^[[:space:]]*id: agent-swarm-spark-' "${1}" || true
}

# @function fleet_stream_count
# Print the fleet's own width: the deployments the agent-swarm alias places a fan-out
# over, times the PARALLEL one box serves. Both factors are the ones production prices
# the fleet on -- recipe_parallel, sourced out of scripts/lib/spark_recipe.sh, answers
# the per-box figure off the recipe scripts/spark-configure.sh writes with --apply, and
# swarm_deployment_count counts the deployments that same reader multiplies it by -- so
# a recipe that retunes a box or a proxy config that loses a deployment moves every
# fleet row below together, not the single row that happened to open that file. No
# per-box figure is read off a CLI's own fallback: DEFAULT_PARALLEL is what a caller
# answers for a recipe it cannot reach, and a suite agreeing with a remembered figure
# is the gate this replaces. Non-zero when either factor is missing, so a comparison
# that multiplied by nothing cannot report agreement.
# Globals:
#   None
# Arguments:
#   $1 - the checkout whose scripts/lib/spark_recipe.sh is sourced
#   $2 - the proxy config holding the deployment list (optional: <repo-root>/litellm/config.yaml)
#   $3 - the recipe holding the PARALLEL one box serves (optional: <repo-root>/scripts/spark-configure.sh)
# Outputs:
#   The product on stdout
# Returns:
#   0 when both factors read, 1 when either factor is missing
fleet_stream_count() {
  local repo_root="${1}"
  local config="${2:-${1}/litellm/config.yaml}"
  local recipe="${3:-${1}/scripts/spark-configure.sh}"
  local boxes parallel
  boxes="$(swarm_deployment_count "${config}")"
  parallel="$(spark_recipe_parallel "${repo_root}" "${recipe}" || true)"
  [[ "${boxes}" =~ ^[1-9][0-9]*$ ]] || return 1
  [[ "${parallel}" =~ ^[1-9][0-9]*$ ]] || return 1
  printf '%s' "$((boxes * parallel))"
}

# checker_fleet_default <file> - the ceiling the dispatch check bills a wave against.
checker_fleet_default() {
  sed -n 's/^FLEET_DEFAULT[[:space:]]*=[[:space:]]*\([1-9][0-9]*\)[[:space:]]*$/\1/p' "${1}"
}

# tf_swarm_width_default <file> - the default inside the grok_swarm_width variable
# block. Read inside the block for the same reason the width test above is: the
# grok_subagent_max_concurrent block below carries an identical default line, and a
# file-wide grep cannot tell the two apart.
tf_swarm_width_default() {
  awk '/^variable "grok_swarm_width" \{/,/^\}/' "${1}" \
    | sed -n 's/^[[:space:]]*default[[:space:]]*=[[:space:]]*\([1-9][0-9]*\)[[:space:]]*$/\1/p'
}

# seed_fleet_default <file> - the seed's last resort for the `# fleet-width:` echo: the
# constant it prints once no checkout is reachable to derive the fleet from. The echo
# itself now comes from fleet_stream_count, so this is the one remembered figure left.
seed_fleet_default() {
  sed -n 's/^DEFAULT_FLEET_WIDTH=\([1-9][0-9]*\)$/\1/p' "${1}"
}

# seed_parallel_default <file> / cli_parallel_default <file> - the per-box figure each
# reader answers with when the recipe is unreachable. Two CLIs name it, and a home and a
# verdict that price a pinned lane on different per-box figures disagree in silence.
seed_parallel_default() {
  sed -n 's/^DEFAULT_PARALLEL=\([1-9][0-9]*\)$/\1/p' "${1}" | head -n 1
}

# require_fleet_width <what> <file> <value> <derived> - one copy against the fleet's
# own arithmetic. A copy that parsed to nothing fails rather than agreeing: the whole
# value of this gate is that a grep which matched nothing never reads as a match.
require_fleet_width() {
  local what="${1}" file="${2}" value="${3}" derived="${4}"
  [[ "${value}" =~ ^[1-9][0-9]*$ ]] || {
    echo "${file}: no ${what} line to read" >&2
    return 1
  }
  [[ "${value}" == "${derived}" ]] || {
    echo "${file}: ${what} is ${value}, not the fleet's ${derived} streams" >&2
    return 1
  }
}

@test "fleet width: the checker's ceiling is both twins' swarm width and the fleet's own arithmetic" {
  # Three copies, one number: the checker approves waves, the template renders the
  # cap, and the operator only sees the queue. Each is compared against the derived
  # product rather than a literal, so the three agree with each other by passing
  # through the same arithmetic //scripts:subagent-check already does.
  local checker litellm spark lib file derived
  checker="${REPO_ROOT}/templates/common/ez-micro-plan.plan_check.py"
  litellm="${REPO_ROOT}/litellm/config.yaml"
  spark="${REPO_ROOT}/scripts/spark-configure.sh"
  lib="${REPO_ROOT}/scripts/lib/spark_recipe.sh"
  fleet_source_ready "${checker}" || return 1
  fleet_source_ready "${litellm}" || return 1
  fleet_source_ready "${spark}" || return 1
  fleet_source_ready "${lib}" || return 1
  derived="$(fleet_stream_count "${REPO_ROOT}")" || {
    echo "cannot derive the fleet width from ${litellm}'s deployments and ${spark}'s recipe PARALLEL" >&2
    return 1
  }
  require_fleet_width 'FLEET_DEFAULT' "${checker}" \
    "$(checker_fleet_default "${checker}")" "${derived}" || return 1
  for file in "${CODER_TWINS[@]}"; do
    require_fleet_width "grok_swarm_width default" "${file}" \
      "$(tf_swarm_width_default "${file}")" "${derived}" || return 1
  done
}

@test "fleet width: the contributor seed's fleet default is that same ceiling" {
  # The seed no longer remembers the ceiling: it asks fleet_stream_count, the same
  # product //scripts:subagent-check prices a width against. What is left remembered is
  # the last resort -- the constant a run that reaches no checkout prints, and the
  # per-box figure behind it -- and each has to be the fleet's own number or the
  # fallback reads to a contributor as a measurement of a fleet that is not there.
  local seed litellm spark lib subagent_check derived
  seed="${REPO_ROOT}/scripts/seed-dev-env.sh"
  litellm="${REPO_ROOT}/litellm/config.yaml"
  spark="${REPO_ROOT}/scripts/spark-configure.sh"
  lib="${REPO_ROOT}/scripts/lib/spark_recipe.sh"
  subagent_check="${REPO_ROOT}/scripts/subagent-check.sh"
  fleet_source_ready "${seed}" || return 1
  fleet_source_ready "${litellm}" || return 1
  fleet_source_ready "${spark}" || return 1
  fleet_source_ready "${lib}" || return 1
  fleet_source_ready "${subagent_check}" || return 1
  derived="$(fleet_stream_count "${REPO_ROOT}")" || {
    echo "cannot derive the fleet width from ${litellm}'s deployments and ${spark}'s recipe PARALLEL" >&2
    return 1
  }
  require_fleet_width 'GROK_SWARM_WIDTH fallback' "${seed}" \
    "$(seed_fleet_default "${seed}")" "${derived}" || return 1
  local seed_parallel cli_parallel
  seed_parallel="$(seed_parallel_default "${seed}")"
  cli_parallel="$(seed_parallel_default "${subagent_check}")"
  [[ "${seed_parallel}" =~ ^[1-9][0-9]*$ ]] || {
    echo "${seed}: no DEFAULT_PARALLEL line to read" >&2
    return 1
  }
  assert_eq "the seeder and the checker price a box on the same figure" \
    "${cli_parallel}" "${seed_parallel}"
}

@test "fleet width: a perturbed copy turns the agreement red" {
  # The two tests above pass as happily on a grep that matched nothing as on a real
  # agreement, so the gate shows its teeth here on scratch copies of the very same
  # sources, through the very same readers. Each copy has to read green before it is
  # moved, or the red would only prove the fixture was broken; and each moved value
  # is derived plus one, so no fourth copy of the number is written down to break.
  local scratch checker tf seed litellm spark lib recipe_copy config_copy derived off
  scratch="$(make_scratch)"
  checker="${scratch}/plan_check.py"
  tf="${scratch}/coder.tf"
  seed="${scratch}/seed-dev-env.sh"
  litellm="${REPO_ROOT}/litellm/config.yaml"
  spark="${REPO_ROOT}/scripts/spark-configure.sh"
  lib="${REPO_ROOT}/scripts/lib/spark_recipe.sh"
  recipe_copy="${scratch}/spark-configure.sh"
  config_copy="${scratch}/config.yaml"
  fleet_source_ready "${litellm}" || return 1
  fleet_source_ready "${spark}" || return 1
  fleet_source_ready "${lib}" || return 1
  cp "${REPO_ROOT}/templates/common/ez-micro-plan.plan_check.py" "${checker}" || return 1
  cp "${CODER_TWINS[0]}" "${tf}" || return 1
  cp "${REPO_ROOT}/scripts/seed-dev-env.sh" "${seed}" || return 1
  derived="$(fleet_stream_count "${REPO_ROOT}")" || {
    echo "cannot derive the fleet width from ${litellm}'s deployments and ${spark}'s recipe PARALLEL" >&2
    return 1
  }
  off=$((derived + 1))

  require_fleet_width 'FLEET_DEFAULT' "${checker}" \
    "$(checker_fleet_default "${checker}")" "${derived}" || return 1
  require_fleet_width "grok_swarm_width default" "${tf}" \
    "$(tf_swarm_width_default "${tf}")" "${derived}" || return 1
  require_fleet_width 'GROK_SWARM_WIDTH fallback' "${seed}" \
    "$(seed_fleet_default "${seed}")" "${derived}" || return 1

  sed -i 's/^FLEET_DEFAULT[[:space:]]*=[[:space:]]*[1-9][0-9]*$/FLEET_DEFAULT = '"${off}"'/' "${checker}"
  if require_fleet_width 'FLEET_DEFAULT' "${checker}" \
    "$(checker_fleet_default "${checker}")" "${derived}"; then
    echo "moving FLEET_DEFAULT to ${off} still read as agreement" >&2
    return 1
  fi

  # Perturbed inside its own block: an editor that reaches the other variable's
  # identical default line has to leave this reader alone, or the reader is not
  # reading the fleet's number at all.
  # Brackets around the braces: GNU sed reads \{ and \} as interval delimiters and
  # refuses the address, exactly as the tftpl helper in test_helper.bash documents.
  sed -i '/^variable "grok_swarm_width" [{]/,/^[}]/ s/^\([[:space:]]*default[[:space:]]*=\)[[:space:]]*[1-9][0-9]*$/\1     '"${off}"'/' "${tf}"
  if require_fleet_width "grok_swarm_width default" "${tf}" \
    "$(tf_swarm_width_default "${tf}")" "${derived}"; then
    echo "moving the swarm width default to ${off} still read as agreement" >&2
    return 1
  fi

  sed -i 's/^DEFAULT_FLEET_WIDTH=[1-9][0-9]*$/DEFAULT_FLEET_WIDTH='"${off}"'/' "${seed}"
  if require_fleet_width 'GROK_SWARM_WIDTH fallback' "${seed}" \
    "$(seed_fleet_default "${seed}")" "${derived}"; then
    echo "moving the seed's fleet fallback to ${off} still read as agreement" >&2
    return 1
  fi

  # The product's own two factors get the same treatment as the three copies above,
  # because they are what the product is: moved one at a time in a scratch copy of the
  # file that holds them, read back through the very reader that row consults, and the
  # product has to move with them. A derived width nobody could move is the same
  # remembered literal wearing a function's clothes, and every row above would be
  # agreeing with it in name only.
  local parallel last_id
  parallel="$(spark_recipe_parallel "${REPO_ROOT}" || true)"
  [[ "${parallel}" =~ ^[1-9][0-9]*$ ]] || {
    echo "cannot read the per-box PARALLEL from ${spark} through recipe_parallel" >&2
    return 1
  }
  cp "${spark}" "${recipe_copy}" || return 1
  sed -i 's/^keys="PARALLEL=[1-9][0-9]* /keys="PARALLEL='"$((parallel + 1))"' /' "${recipe_copy}"
  [[ "$(spark_recipe_parallel "${REPO_ROOT}" "${recipe_copy}")" == "$((parallel + 1))" ]] || {
    echo "moving the recipe's PARALLEL did not move what recipe_parallel answers" >&2
    return 1
  }
  if [[ "$(fleet_stream_count "${REPO_ROOT}" "${litellm}" "${recipe_copy}")" == "${derived}" ]]; then
    echo "a recipe serving one more stream a box still priced the fleet at ${derived}" >&2
    return 1
  fi

  last_id="$(grep '^[[:space:]]*id: agent-swarm-spark-' "${litellm}" | tail -n 1)"
  [[ -n "${last_id}" ]] || {
    echo "${litellm} names no agent-swarm deployment to remove" >&2
    return 1
  }
  grep -v -F -x -- "${last_id}" "${litellm}" >"${config_copy}" || return 1
  if [[ "$(fleet_stream_count "${REPO_ROOT}" "${config_copy}" "${spark}")" == "${derived}" ]]; then
    echo "a swarm alias one deployment shorter still priced the fleet at ${derived}" >&2
    return 1
  fi
}

# The session's own width, which is a different number from the fleet's: the ceiling one
# parent may hold children against. Two hand-maintained copies decide it -- the
# contributor seeder's GROK_SUBAGENT_MAX_CONCURRENT fallback, which is what a contributor
# home and a stack-rendered workspace both boot with, and the plan checker's SLOTS_DEFAULT,
# which is what the checker measures a plan against when no rendered profile answers.
# Neither reads the other. FLEET_DEFAULT has a test that drags it back to its source and
# SLOTS_DEFAULT had none, so the one width a plan is actually dispatched against was a
# remembered literal: a checker still billing waves to the width it recalls contradicts
# nothing, and an operator who narrowed the seeder's shipped width gets a plan waved
# through at a width no session there can fill. The seeder is the witness because it is
# the copy that really renders into [subagents] max_concurrent, and the checker is the
# copy that only ever compares against it.

# checker_slots_default <file> - the width the checker falls back to when the rendered
# profile named neither [subagents] key. Anchored to the column like checker_fleet_default,
# so the comment above the constant that quotes the same number cannot read as the
# assignment itself.
checker_slots_default() {
  sed -n 's/^SLOTS_DEFAULT[[:space:]]*=[[:space:]]*\([1-9][0-9]*\)[[:space:]]*$/\1/p' "${1}"
}

# seed_slots_default <seed> [tf] - the width the seeder ships. The seeder no longer
# remembers this figure: it asks the workspace template for
# grok_subagent_max_concurrent's create-form default, so the witness moved with the fact
# and this read follows the path the seeder itself names on its tf_owner line. A seeder
# that stops asking the owner, or stops naming where it asked, answers nothing and every
# caller refuses rather than agreeing with nothing. The optional second argument points
# the read at a scratch copy of the template, which is how the teeth test moves the width
# without editing the checkout.
seed_slots_default() {
  local seed="${1}" tf="${2:-}" owner=""
  [[ -r "${seed}" ]] || return 0
  if [[ -z "${tf}" ]]; then
    owner="$(sed -n \
      's|^[[:space:]]*local tf_owner=.*RESOLVED\}/\(templates/.*\)}"$|\1|p' \
      "${seed}" |
      head -n 1)" || owner=""
    [[ -n "${owner}" ]] || return 0
    tf="${REPO_ROOT}/${owner}"
  fi
  tf_subagent_width_default "${tf}"
}

# tf_subagent_width_default <file> - the width a coder.tf twin ships for the session's
# own ceiling, read inside the grok_subagent_max_concurrent block: the neighbouring
# grok_swarm_width block carries the identical default line, and a file-wide grep
# cannot tell the two variables apart.
tf_subagent_width_default() {
  awk '/^variable "grok_subagent_max_concurrent" \{/,/^\}/' "${1}" \
    | sed -n 's/^[[:space:]]*default[[:space:]]*=[[:space:]]*\([1-9][0-9]*\)[[:space:]]*$/\1/p'
}

# tf_variable_default <file> <variable> - the number a coder.tf variable block ships as its
# own default, read inside that block alone for the same reason as the reader above.
tf_variable_default() {
  sed -n "/^variable \"${2}\" [{]/,/^}/p" "${1}" \
    | sed -n 's/^[[:space:]]*default[[:space:]]*=[[:space:]]*\([1-9][0-9]*\)[[:space:]]*$/\1/p'
}

# tf_variable_error_message <file> <variable> - the error_message that block's validation
# carries, with the quotes off.
tf_variable_error_message() {
  sed -n "/^variable \"${2}\" [{]/,/^}/p" "${1}" \
    | sed -n 's/^[[:space:]]*error_message[[:space:]]*=[[:space:]]*"\(.*\)"[[:space:]]*$/\1/p'
}

# tf_variable_bounds <file> <variable> - the figures that block's own condition states, one
# per line. They are the only numbers its message may print: the condition is what enforces
# a bound, so a figure the condition does not state can only have come off the default line.
tf_variable_bounds() {
  sed -n "/^variable \"${2}\" [{]/,/^}/p" "${1}" \
    | sed -n 's/^[[:space:]]*condition[[:space:]]*=[[:space:]]*\(.*\)[[:space:]]*$/\1/p' \
    | grep -oE '[0-9]+' || true
}

# width_message_figures_ok <file> <variable> - 0 when every figure the block's error_message
# prints is one its own condition states, 1 with the offending figure on stderr otherwise.
# Terraform cannot reference a variable's own default from inside that variable's validation,
# so any other figure the message names is a hand-typed copy of it: the default line is the
# one a retune moves, and the sentence keeps telling the operator a width the form no longer
# ships. The condition beside it is the copy the validation does share, so that is what the
# message is held to.
width_message_figures_ok() {
  local file="${1}" name="${2}" message bounds figure
  message="$(tf_variable_error_message "${file}" "${name}")"
  [[ -n "${message}" ]] || {
    echo "${file}: ${name} has no validation error_message to hold to its condition" >&2
    return 1
  }
  bounds="$(tf_variable_bounds "${file}" "${name}")"
  [[ -n "${bounds}" ]] || {
    echo "${file}: ${name} states no bound for its message to agree with" >&2
    return 1
  }
  while IFS= read -r figure; do
    [[ -n "${figure}" ]] || continue
    if ! printf '%s\n' "${bounds}" | grep -qx -- "${figure}"; then
      echo "${file}: ${name}'s error_message names ${figure}, a figure its own condition never states; a validation cannot reference the default line, so that copy is the drift" >&2
      return 1
    fi
  done < <(printf '%s\n' "${message}" | grep -oE '[0-9]+' || true)
  return 0
}

# seed_slots_fallback <file> - the width the seeder hands itself when it reaches no
# checkout to ask. It sat on the not-a-count re-assignment while the seeder remembered a
# width of its own; now the template owns the real figure, this is the seeder's
# last-resort constant, and holding it to the owner's number is what makes a template
# retune that left the constant behind a failing test rather than a contributor home that
# quietly sizes itself another way.
seed_slots_fallback() {
  sed -n 's/^DEFAULT_TEMPLATE_WIDTH[[:space:]]*=[[:space:]]*\([1-9][0-9]*\)[[:space:]]*$/\1/p' "${1}"
}

# session_width_literal_lines <file> - print the lines that price the session's own
# width off a figure typed into the suite rather than read out of the copy that ships
# it. A typed figure is a second truth: when a render or a seed moves the width the
# assertion keeps comparing the old number with itself and still reports agreement,
# which is the silent half of the drift the fleet width's own scan refuses. A line
# naming one of the readers above, or sitting beside the text that names the fleet's
# own variable, the depth default, or a retired figure, is the file quoting a source
# rather than remembering one.
session_width_literal_lines() {
  local file="${1}"
  local -a banned=(
    'GROK_SUBAGENT_MAX_CONCURRENT:-[1-9]'
    'SLOTS_DEFAULT[[:space:]]*=[[:space:]]*[1-9]'
    "== \*'default[[:space:]]*=[[:space:]]*[1-9]"
  )
  local exempt='seed_slots_default|checker_slots_default|tf_subagent_width_default|seed_slots_fallback|require_session_width|grok_swarm_width|grok_subagent_max_depth|depth|retired|pinned-lane'
  local pattern line n from ctx
  for pattern in "${banned[@]}"; do
    while IFS= read -r line; do
      [[ "${line}" == *:* ]] || continue
      n="${line%%:*}"
      from=1
      if [ "${n}" -gt 2 ]; then
        from=$((n - 2))
      fi
      ctx="$(sed -n "${from},$((n + 2))p" "${file}")"
      if printf '%s\n' "${ctx}" | grep -qE -- "${exempt}"; then
        continue
      fi
      printf '%s:%s:%s\n' "${file}" "${n}" "${line#*:}"
    done < <(grep -nE -- "${pattern}" "${file}" || true)
  done
  return 0
}

# require_session_width <what> <file> <value> <shipped> - one copy of the session's width
# against the figure the seeder ships. Same rule as require_fleet_width: a copy that
# parsed to nothing fails rather than agreeing, because a grep that matched nothing reads
# exactly like a match.
require_session_width() {
  local what="${1}" file="${2}" value="${3}" shipped="${4}"
  [[ "${value}" =~ ^[1-9][0-9]*$ ]] || {
    echo "${file}: no ${what} line to read" >&2
    return 1
  }
  [[ "${value}" == "${shipped}" ]] || {
    echo "${file}: ${what} is ${value}, not the seed's shipped width ${shipped}" >&2
    return 1
  }
}

@test "subagent width: the checker's slots fallback is the seed's shipped width" {
  # Two sides, both read out of the files that hold them. The figure is never written
  # down here: the seeder's own fallback is the witness and the checker's constant is
  # held to it, so a third 24 in this suite would itself be the drift this gate exists
  # to catch. Where the seeder's line cannot be read the test refuses instead of passing
  # -- agreeing with nothing is not agreement.
  local seed checker shipped
  seed="${REPO_ROOT}/scripts/seed-dev-env.sh"
  checker="${REPO_ROOT}/templates/common/ez-micro-plan.plan_check.py"
  fleet_source_ready "${seed}" || return 1
  fleet_source_ready "${checker}" || return 1
  shipped="$(seed_slots_default "${seed}")"
  [[ "${shipped}" =~ ^[1-9][0-9]*$ ]] || {
    echo "cannot derive the shipped session width from ${seed}" >&2
    return 1
  }
  require_session_width 'SLOTS_DEFAULT' "${checker}" \
    "$(checker_slots_default "${checker}")" "${shipped}" || return 1
}

@test "subagent width: a perturbed slots copy turns the agreement red" {
  # The test above is as happy on a grep that matched nothing as on a real agreement, so
  # the readers show their teeth here on scratch copies of the very same three files,
  # through the very same readers. Each copy has to read green before it is moved, or the
  # red would only prove the fixture was broken; and the moved value is derived plus one,
  # so no copy of the number is written down here to break.
  local scratch seed checker owner shipped off
  scratch="$(make_scratch)"
  seed="${scratch}/seed-dev-env.sh"
  checker="${scratch}/plan_check.py"
  owner="${scratch}/coder.tf"
  fleet_source_ready "${REPO_ROOT}/scripts/seed-dev-env.sh" || return 1
  fleet_source_ready "${REPO_ROOT}/templates/common/ez-micro-plan.plan_check.py" || return 1
  fleet_source_ready "${REPO_ROOT}/templates/workspace/coder.tf" || return 1
  cp "${REPO_ROOT}/scripts/seed-dev-env.sh" "${seed}" || return 1
  cp "${REPO_ROOT}/templates/common/ez-micro-plan.plan_check.py" "${checker}" || return 1
  cp "${REPO_ROOT}/templates/workspace/coder.tf" "${owner}" || return 1
  shipped="$(seed_slots_default "${seed}")"
  [[ "${shipped}" =~ ^[1-9][0-9]*$ ]] || {
    echo "cannot derive the shipped session width from ${seed}" >&2
    return 1
  }
  off=$((shipped + 1))

  require_session_width 'SLOTS_DEFAULT' "${checker}" \
    "$(checker_slots_default "${checker}")" "${shipped}" || return 1
  require_session_width "the seeder's last-resort width" "${seed}" \
    "$(seed_slots_fallback "${seed}")" "${shipped}" || return 1

  # Each move is confirmed through the reader before it is trusted to bite: a sed that
  # matched nothing would leave the copy green and the comparison green, which the test
  # would read as the reader having no teeth. The template owns the width now, so the copy
  # that moves is the template copy the seeder's own read is pointed at.
  sed -i '/^variable "grok_subagent_max_concurrent" [{]/,/^[{]$/ s/^\([[:space:]]*default[[:space:]]*=[[:space:]]*\)[1-9][0-9]*$/\1'"${off}"'/' "${owner}"
  [[ "$(seed_slots_default "${seed}" "${owner}")" == "${off}" ]] || {
    echo "the owner copy still ships the width as something other than ${off}" >&2
    return 1
  }
  if require_session_width 'SLOTS_DEFAULT' "${checker}" \
    "$(checker_slots_default "${checker}")" "$(seed_slots_default "${seed}" "${owner}")"; then
    echo "moving the owner's width to ${off} still read as agreement" >&2
    return 1
  fi
  # The seeder's last-resort constant is the third copy of the figure, and a render that
  # moved without it has to read as disagreement from this side as well.
  if require_session_width "the seeder's last-resort width" "${seed}" \
    "$(seed_slots_fallback "${seed}")" "${off}"; then
    echo "the seeder still agreed with an owner width of ${off}" >&2
    return 1
  fi

  # Back to the owner's figure, and the checker moved instead: the same comparison has to
  # fail from either side, or one of the two readers is reading nothing.
  cp "${REPO_ROOT}/templates/workspace/coder.tf" "${owner}" || return 1
  require_session_width 'SLOTS_DEFAULT' "${checker}" \
    "$(checker_slots_default "${checker}")" "$(seed_slots_default "${seed}" "${owner}")" || return 1

  sed -i 's/^SLOTS_DEFAULT[[:space:]]*=[[:space:]]*[1-9][0-9]*$/SLOTS_DEFAULT = '"${off}"'/' "${checker}"
  [[ "$(checker_slots_default "${checker}")" == "${off}" ]] || {
    echo "the checker copy still reads SLOTS_DEFAULT as something other than ${off}" >&2
    return 1
  }
  if require_session_width 'SLOTS_DEFAULT' "${checker}" \
    "$(checker_slots_default "${checker}")" "$(seed_slots_default "${seed}")"; then
    echo "moving SLOTS_DEFAULT to ${off} still read as agreement" >&2
    return 1
  fi
}

@test "subagent width: the suite prices the session's width only from a read" {
  # Every figure this suite compares the session's width against lives in
  # scripts/seed-dev-env.sh, templates/common/ez-micro-plan.plan_check.py, or a coder.tf
  # twin, and comes back through one of the readers above. Anywhere the suite types the
  # figure instead, a seed or a render that moves the width leaves the assertion
  # comparing the old number with itself and still reporting agreement -- the silent
  # half of the drift, which no failing comparison can catch later.
  local offenders
  offenders="$(session_width_literal_lines "${BATS_TEST_FILENAME}")"
  [[ -z "${offenders}" ]] || {
    echo "this suite types the session's own width where a reader should answer it; use seed_slots_default, seed_slots_fallback, checker_slots_default, or tf_subagent_width_default" >&2
    printf '%s\n' "${offenders}" >&2
    return 1
  }
}

@test "subagent width: a planted width figure in the suite is refused" {
  # A scan that matched nothing at all reads exactly like a clean file, so the shapes it
  # refuses are planted one each into a scratch copy of this very file and have to come
  # back convicted. Each plant is built from the derived witness, so the figure is not
  # written down in this suite even to prove the gate refuses it.
  local scratch copy seed shipped before after
  scratch="$(make_scratch)"
  copy="${scratch}/planted.bats"
  seed="${REPO_ROOT}/scripts/seed-dev-env.sh"
  fleet_source_ready "${BATS_TEST_FILENAME}" || return 1
  fleet_source_ready "${seed}" || return 1
  cp "${BATS_TEST_FILENAME}" "${copy}" || return 1
  shipped="$(seed_slots_default "${seed}")"
  [[ "${shipped}" =~ ^[1-9][0-9]*$ ]] || {
    echo "cannot derive the shipped session width from ${seed}" >&2
    return 1
  }
  before="$(session_width_literal_lines "${copy}" | wc -l)"
  {
    printf '\n'
    printf '@test "planted shapes" {\n'
    printf "  run grep -F 'GROK_SUBAGENT_MAX_CONCURRENT:-%s' \"\${seed}\"\n" "${shipped}"
    printf "  [[ \"\${block}\" == *'default     = %s'* ]]\n" "${shipped}"
    printf '  SLOTS_DEFAULT=%s\n' "${shipped}"
    printf '%s\n' '}'
  } >>"${copy}"
  after="$(session_width_literal_lines "${copy}" | wc -l)"
  [ "${after}" -eq "$((before + 3))" ] || {
    printf 'planting three typed width figures moved the scan from %s to %s, so one of the shapes is invisible\n' \
      "${before}" "${after}" >&2
    session_width_literal_lines "${copy}" >&2
    return 1
  }
}

# The two figures the rendered [subagents] table carries, and the two vocabularies that
# name the same definitions on both sides of the seam. Nothing below writes a per-box or
# fleet-wide number down: the per-box figure is answered by scripts/lib/spark_recipe.sh's
# recipe_parallel, which reads the recipe scripts/spark-configure.sh both documents and
# writes onto a box with --apply, and the box count is the agent-swarm deployment list in
# litellm/config.yaml that same reader multiplies it by -- the two sources production
# prices a wave on, with the recipe's own host list pinned to the deployment count below
# so the two cannot answer "how many boxes" apart. The role list is read out of the
# rendered block, so a definition added to the template has to show up in the plan
# checker too rather than ride the parent's model unnoticed.

# spark_recipe_parallel <repo-root> [<recipe>] - the PARALLEL one box serves, answered by
# recipe_parallel itself, sourced out of scripts/lib/spark_recipe.sh: the one reader of
# that figure, which scripts/subagent-check.sh and scripts/spark-verify.sh both call, so
# this suite prices a wave off the bytes the operator CLIs price it off rather than off a
# second copy of its sed. <recipe> points that reader at a copy of the recipe; the reader
# itself always comes from the checkout named by <repo-root>. DEFAULT_PARALLEL stays empty
# on purpose: that fallback is a caller's answer for a recipe it cannot reach, and a suite
# reading a remembered figure would be agreeing with itself. The source runs in a subshell
# because spark_recipe.sh defines a fleet_stream_count of its own, and the suite's reader
# of that name has to outlive the call.
spark_recipe_parallel() {
  local repo_root="${1}"
  local recipe="${2:-${1}/scripts/spark-configure.sh}"
  (
    SPARK_RECIPE="${recipe}"
    REPO_ROOT_RESOLVED="${repo_root}"
    DEFAULT_PARALLEL=""
    # shellcheck source=/dev/null
    source "${repo_root}/scripts/lib/spark_recipe.sh"
    recipe_parallel
  )
}

# spark_box_count <spark-configure> - how many boxes the fleet check names when the
# operator gives it no host and .env names none: the shipped host list, so the count is
# the fleet's size rather than however many addresses one operator's .env fills in.
spark_box_count() {
  sed -n 's/^[[:space:]]*hosts=(\([^)]*\))$/\1/p' "${1}" \
    | awk '{ n = gsub(/"[^"]*"/, "&"); if (n > max) max = n } END { print max + 0 }'
}

# tf_variable_block <coder.tf> <variable> - the variable's own declaration, braces
# included. Every default below is read inside it: the twins carry several identical
# default lines in neighbouring variables and a file-wide grep cannot tell them apart.
tf_variable_block() {
  awk -v name="${2}" '
    index($0, "variable \"" name "\" {") == 1 { f = 1 }
    f { print }
    f && /^\}/ { f = 0 }
  ' "${1}"
}

# tf_variable_int_default <coder.tf> <variable> - the bare integer that block ships.
tf_variable_int_default() {
  tf_variable_block "${1}" "${2}" \
    | sed -n 's/^[[:space:]]*default[[:space:]]*=[[:space:]]*\([1-9][0-9]*\)[[:space:]]*$/\1/p'
}

# tf_variable_alias_default <coder.tf> <variable> - the quoted default a lane variable
# ships, which is the alias the lane renders to when the operator passes no --var.
tf_variable_alias_default() {
  tf_variable_block "${1}" "${2}" \
    | sed -n 's/^[[:space:]]*default[[:space:]]*=[[:space:]]*"\([^"]*\)"[[:space:]]*$/\1/p'
}

# config_fleet_width_token <twin> - the token the "# fleet-width:" echo renders, read off
# that comment line itself: the ceiling is legible from inside a workspace only because
# that line sits beside max_concurrent, so the token it carries is the one main.tf has to
# feed from the fleet's own variable. The echo renders in two shapes - bare, and the
# parenthetical carrying the derivation note - so the token is read off the leading
# `${token}` of either and the tail after it is dropped rather than required.
config_fleet_width_token() {
  sed -n 's/^# fleet-width: \${\([a-z_]*\)}.*$/\1/p' "${1}" | head -n 1
}

# subagents_token <twin> <key> - the token a [subagents] key renders from, and nothing
# when the key ships a literal: a width that stopped reading a template variable has no
# token to trace, and the caller fails rather than comparing an empty string.
subagents_token() {
  awk -v key="${2}" '
    /^\[subagents\]/ { f = 1; next }
    /^\[/ { f = 0 }
    f && index($0, key " = ${") == 1 {
      line = $0
      sub(/^.*\$\{/, "", line)
      sub(/\}.*$/, "", line)
      print line
    }
  ' "${1}"
}

# main_feed_var <main.tf> <token> - the variable that token is fed from, read inside the
# grok_config vars map so a same-named key aimed at another templatefile() call cannot
# answer for the render.
main_feed_var() {
  sed -n '/grok_config = templatefile(/,/^[[:space:]]*})/p' "${1}" \
    | sed -n "s/^[[:space:]]*${2}[[:space:]]*=[[:space:]]*var\.\([a-z0-9_]*\)/\1/p" | head -n 1
}

# models_pairs <twin> - the [subagents.models] pins as sorted "key ${variable}" pairs:
# every key the block actually routes, and the lane variable it shares with its family.
# A key aimed at anything but a lane token drops out, so one pinned to a literal alias
# shows up as a missing pair rather than as a pin.
models_pairs() {
  awk '/^\[subagents\.models\]/{f=1;next} /^\[/{f=0} f' "${1}" \
    | sed -nE 's/^([A-Za-z0-9._-]+)[[:space:]]*=[[:space:]]*"\$\{(grok_[a-z_]*lane)\}"[[:space:]]*$/\1 ${\2}/p' \
    | LC_ALL=C sort
}

# l0_pinned_pairs - the pins L0 states, one key and its family's lane variable per line.
# The block is held to this set whole, so a key parked on another family's lane, or a key
# no L0 family claims, is red rather than merely unlisted.
l0_pinned_pairs() {
  printf '%s\n' \
    'general-purpose ${grok_subagents_lane}' \
    'implementer ${grok_subagents_lane}' \
    'documenter ${grok_subagents_lane}' \
    'tester ${grok_subagents_lane}' \
    'explore ${grok_explore_lane}' \
    'explorer ${grok_explore_lane}' \
    'plan ${grok_plan_lane}' \
    'architect ${grok_plan_lane}' \
    'reviewer ${grok_review_lane}' \
    'security-auditor ${grok_review_lane}' \
    | LC_ALL=C sort
}

# models_keys <twin> - the keys of that block alone, sorted: the vocabulary the rendered
# config can actually route.
models_keys() {
  models_pairs "${1}" | awk '{print $1}' | LC_ALL=C sort -u
}

# litellm_aliases <config> - every model_name the proxy defines, so a lane default is
# checked against the set rather than against a remembered alias.
litellm_aliases() {
  sed -n 's/^[[:space:]]*-[[:space:]]*model_name:[[:space:]]*\([^[:space:]]*\)[[:space:]]*$/\1/p' "${1}" \
    | LC_ALL=C sort -u
}

# checker_roles <plan_check.py> - the ROLES tuple as a sorted list, read by name so the
# checker may regroup it or rewrap it across lines. Anchored at column 0, so neither
# READ_ONLY_ROLES nor WRITER_ROLES answers in its place.
checker_roles() {
  awk '/^ROLES[[:space:]]*=[[:space:]]*\(/{f=1} f{print} f&&/\)/{exit}' "${1}" \
    | { grep -o '"[^"]*"' || true; } \
    | tr -d '"' \
    | LC_ALL=C sort
}

@test "subagents config: the width and the fleet-width echo both trace to the Spark recipe" {
  # Both numbers the table renders are terraform defaults an operator can retune alone,
  # so neither is the fleet's figure unless something drags it back to the files that
  # decide it. L0 names those: scripts/spark-configure.sh, whose recipe line the box
  # config carries -- read through recipe_parallel, which this suite sources rather than
  # copies -- and litellm/config.yaml, whose agent-swarm deployments say how many boxes a
  # fan-out spreads over. The recipe's own host list is held to that deployment count
  # here, so the fleet carries one box count rather than two that can answer apart. The
  # echo is traced one step further than the width, because its whole diagnostic value is
  # that it renders the fleet's ceiling while max_concurrent renders the session's: it
  # has to arrive from the variable the render treats as the fleet's own.
  local i cfg tf main litellm spark lib token feed derived host_boxes config_boxes
  litellm="${REPO_ROOT}/litellm/config.yaml"
  spark="${REPO_ROOT}/scripts/spark-configure.sh"
  lib="${REPO_ROOT}/scripts/lib/spark_recipe.sh"
  fleet_source_ready "${litellm}" || return 1
  fleet_source_ready "${spark}" || return 1
  fleet_source_ready "${lib}" || return 1
  derived="$(fleet_stream_count "${REPO_ROOT}" || true)"
  [[ "${derived}" =~ ^[1-9][0-9]*$ ]] || {
    echo "cannot derive the fleet count from ${litellm}'s deployments and ${spark}'s recipe PARALLEL" >&2
    return 1
  }
  host_boxes="$(spark_box_count "${spark}" || true)"
  config_boxes="$(swarm_deployment_count "${litellm}")"
  [[ "${host_boxes}" == "${config_boxes}" ]] || {
    echo "${spark} ships ${host_boxes} hosts while ${litellm} defines ${config_boxes} agent-swarm deployments: the fleet has one box count, not two" >&2
    return 1
  }
  for i in "${!CONFIG_TWINS[@]}"; do
    cfg="${CONFIG_TWINS[i]}"
    tf="${CODER_TWINS[i]}"
    main="${MAIN_TWINS[i]}"
    token="$(config_fleet_width_token "${cfg}" || true)"
    [[ -n "${token}" ]] || {
      echo "${cfg} renders no token on its # fleet-width: line" >&2
      return 1
    }
    feed="$(main_feed_var "${main}" "${token}" || true)"
    [[ -n "${feed}" ]] || {
      echo "${main} feeds the fleet-width token \${${token}} from no variable" >&2
      return 1
    }
    # The chain has to end at the variable that means the fleet. Fed from anything else
    # -- the operator's override, or a second copy of the same number -- the echo agrees
    # with the width forever and the pair diagnoses nothing.
    [[ "${feed}" == "grok_swarm_width" ]] || {
      echo "${main} feeds the fleet-width echo from ${feed}, not from the fleet's own grok_swarm_width" >&2
      return 1
    }
    require_fleet_width "${feed} default, behind the fleet-width echo" "${tf}" \
      "$(tf_variable_int_default "${tf}" "${feed}" || true)" "${derived}" || return 1
    # The width beside it is the number a wave is actually capped at, so a config
    # narrower than the fleet silently clips a swarm the session can still name on any
    # spawn -- and this reads the token out of the table rather than trusting the key.
    token="$(subagents_token "${cfg}" max_concurrent || true)"
    [[ -n "${token}" ]] || {
      echo "${cfg} ships max_concurrent as a literal instead of a token" >&2
      return 1
    }
    require_fleet_width "${token} default" "${tf}" \
      "$(tf_variable_int_default "${tf}" "${token}" || true)" "${derived}" || return 1
  done
}

@test "subagent width: the checker and the seed are priced at what the twins ship" {
  # Two files that never render a config still bill a fleet against this width: the plan
  # checker measures a wave against SLOTS_DEFAULT when no rendered profile answers, and
  # the contributor seeder substitutes its own fallback into the very same table. Both
  # are held here to the figure the twin's own token resolves to, which is the one that
  # reaches a session. A checker that recalls a width nothing ships contradicts nothing
  # on its own, and a seed that drifted only shows up as a home that cannot fill its slots.
  local i cfg tf token shipped seed checker
  seed="${REPO_ROOT}/scripts/seed-dev-env.sh"
  checker="${REPO_ROOT}/templates/common/ez-micro-plan.plan_check.py"
  fleet_source_ready "${seed}" || return 1
  fleet_source_ready "${checker}" || return 1
  for i in "${!CONFIG_TWINS[@]}"; do
    cfg="${CONFIG_TWINS[i]}"
    tf="${CODER_TWINS[i]}"
    token="$(subagents_token "${cfg}" max_concurrent || true)"
    [[ -n "${token}" ]] || {
      echo "${cfg} ships max_concurrent as a literal, so the twin prices nothing" >&2
      return 1
    }
    shipped="$(tf_variable_int_default "${tf}" "${token}" || true)"
    [[ "${shipped}" =~ ^[1-9][0-9]*$ ]] || {
      echo "${tf} ships no default for ${token}, so the twin prices nothing" >&2
      return 1
    }
    require_session_width 'GROK_SUBAGENT_MAX_CONCURRENT fallback' "${seed}" \
      "$(seed_slots_default "${seed}" || true)" "${shipped}" || return 1
    require_session_width 'SLOTS_DEFAULT' "${checker}" \
      "$(checker_slots_default "${checker}" || true)" "${shipped}" || return 1
  done
}

@test "subagents models: both twins name every L0 key and every lane default is an alias" {
  # The keys are the subagent_type values a spawn can pass and the block is matched on, so
  # the set is the routing: a key missing here inherits the parent's model, and a key
  # parked on the wrong family's lane quietly moves a whole class of work onto one box.
  # Comparing the whole sorted set rather than grepping each pair means an eleventh key no
  # family claims is red too. And a lane default that names no alias in the proxy's own
  # model_list is a workspace that fails its first spawn on an unknown model id.
  local i cfg tf litellm aliases pairs vars lane n var
  litellm="${REPO_ROOT}/litellm/config.yaml"
  fleet_source_ready "${litellm}" || return 1
  aliases="$(litellm_aliases "${litellm}" || true)"
  [[ -n "${aliases}" ]] || {
    echo "${litellm} defines no model_name to match a lane default against" >&2
    return 1
  }
  for i in "${!CONFIG_TWINS[@]}"; do
    cfg="${CONFIG_TWINS[i]}"
    tf="${CODER_TWINS[i]}"
    pairs="$(models_pairs "${cfg}" || true)"
    assert_eq "${cfg} [subagents.models] pins" "$(l0_pinned_pairs)" "${pairs}"
    # The four lanes are what make the four families roll back alone; a fifth variable in
    # the block is a knob with no --var behind it, and a third is two families fused.
    # The pairs carry the token as the render spells it; the coder.tf lookup wants the
    # bare variable name.
    vars="$(printf '%s\n' "${pairs}" | awk '{gsub(/[${}]/, "", $2); print $2}' | LC_ALL=C sort -u)"
    n="$(printf '%s\n' "${vars}" | grep -c . || true)"
    [ "${n}" -eq 4 ] || {
      echo "${cfg} routes its pins over ${n} lane variables, not the four L0 names" >&2
      return 1
    }
    while IFS= read -r var; do
      [ -n "${var}" ] || continue
      lane="$(tf_variable_alias_default "${tf}" "${var}" || true)"
      [[ -n "${lane}" ]] || {
        echo "${tf} ships no default for ${var}, so the lane renders empty" >&2
        return 1
      }
      printf '%s\n' "${aliases}" | grep -qxF -- "${lane}" || {
        echo "${tf} defaults ${var} to ${lane}, which ${litellm} defines no model_name for" >&2
        return 1
      }
    done <<<"${vars}"
  done
}

@test "micro-plan skill: the checker accepts exactly the roles the twins pin" {
  # The task role is the subagent_type the spawn passes, which is the key the block above
  # is matched on, so the two lists are one list. A definition added to the render and not
  # to the checker lets a plan name a role the checker waves through and the router never
  # placed; one added to the checker and not the render names a role whose spawns inherit
  # the parent's model. Read out of the twin rather than listed again here, so the render
  # stays the authority on how many definitions there are.
  local checker cfg keys roles
  checker="${REPO_ROOT}/templates/common/ez-micro-plan.plan_check.py"
  fleet_source_ready "${checker}" || return 1
  roles="$(checker_roles "${checker}" || true)"
  [[ -n "${roles}" ]] || {
    echo "${checker} names no ROLES tuple, so it accepts nothing and agrees with nothing" >&2
    return 1
  }
  for cfg in "${CONFIG_TWINS[@]}"; do
    keys="$(models_keys "${cfg}" || true)"
    [[ -n "${keys}" ]] || {
      echo "${cfg} pins no [subagents.models] key to compare against" >&2
      return 1
    }
    assert_eq "${cfg} and the checker accept the same roles" "${keys}" "${roles}"
  done
}

# The remembered widths and box counts the operator pages used to carry beside the
# derived one.
# The fleet's serveable width is one product - the deployments the swarm alias places a
# wave over, times the PARALLEL one box serves - and scripts/lib/spark_recipe.sh answers
# it, so no page restates 5, 8, 15 or 24 by hand: a page that does re-ties the fleet to a box
# count someone re-provisions, and this scan is the only thing left that reads those
# pages. A line may still quote a figure when it names who computes it, which is the
# single exemption below, and nothing else.

# @function retired_width_rows
# Print the retired fleet widths, one per line, as <name><TAB><ERE><TAB><sample>. The
# ERE is what the scan matches; the sample is the sentence a probe writes to prove that
# ERE bites. Each ERE refuses the decoy beside it rather than leaning on the exemption:
# PARALLEL=8, the recipe's own form, and 115 subagents, a width nobody means, both stay
# legal because the pattern does not reach them.
# Globals:
#   None
# Arguments:
#   None
# Outputs:
#   One tab-separated row per retired form, on stdout
# Returns:
#   0
retired_width_rows() {
  printf '%s\t%s\t%s\n' 'spark-boxes-times-parallel' \
    '3[[:space:]]+Spark[[:space:]]+boxes[[:space:]]+(x|\*)[[:space:]]+PARALLEL[[:space:]]*\(?(5|8)\)?([^0-9]|$)' \
    '3 Spark boxes x PARALLEL 5'
  printf '%s\t%s\t%s\n' 'parallel-in-parens' \
    'PARALLEL[[:space:]]*\(?(5|8)\)?([^0-9]|$)' \
    'PARALLEL (5)'
  printf '%s\t%s\t%s\n' 'fleets-15-streams' \
    'fleet[^.0-9]{0,25}(15|24)[[:space:]]+streams' \
    'the fleet runs 15 streams'
  printf '%s\t%s\t%s\n' 'all-15-streams' \
    'all[[:space:]]+(15|24)[[:space:]]+streams' \
    'all 15 streams'
  printf '%s\t%s\t%s\n' 'fifteen-streams' \
    '(fifteen|twenty-four)[[:space:]]+streams' \
    'fifteen streams'
  printf '%s\t%s\t%s\n' 'fifteen-wide-subagents' \
    '(^|[^0-9])(15|24)[[:space:]]+subagents' \
    '15 subagents'
  printf '%s\t%s\t%s\n' 'across-the-15-slots' \
    'across[[:space:]]+the[[:space:]]+(15|24)[[:space:]]+slots' \
    'across the 15 slots'
  # The forms that hid behind a rewording rather than a missing file: a figure dressed
  # up as a shipped default, a session described by its width, the product named as the
  # fleet itself, the per-box width given as a default, and the box count typed out
  # without its x PARALLEL tail. Each still honours the one exemption above.
  printf '%s\t%s\t%s\n' 'fleet-figure-by-default' \
    '(fleet|wave|limit|stream|plan)[^.0-9]{0,25}(15|24)[[:space:]]+by[[:space:]]+default' \
    'the wave caps at 15 by default'
  printf '%s\t%s\t%s\n' 'fifteen-wide-session' \
    '(^|[^0-9A-Za-z])(15|24)[[:space:]]*-wide[[:space:]]+session' \
    'a 15-wide session'
  printf '%s\t%s\t%s\n' 'fifteen-is-the-fleet' \
    '[0-9]+[[:space:]]+is[[:space:]]+the[[:space:]]+fleet' \
    'that 15 is the fleet width'
  printf '%s\t%s\t%s\n' 'parallel-box-defaulted' \
    'PARALLEL[^0-9]{0,15}[0-9]+[[:space:]]+by[[:space:]]+default' \
    'one box PARALLEL - 5 by default'
  printf '%s\t%s\t%s\n' 'spark-boxes-typed' \
    '(^|[^0-9])3[[:space:]]+Spark[[:space:]]+boxes' \
    'all 3 Spark boxes'
  # The roster figures beside the width figures: how many Spark groups and deployments
  # exist, how many fallback entries that roster makes, and whether a lane is one of N
  # aliases. fleet_stream_count multiplies the deployment count by recipe_parallel, and
  # both are read off the deployment ids in litellm/config.yaml, so a page that types one
  # of these re-ties the fleet to a roster someone re-provisions. The bare total form --
  # a heading of "the N Spark aliases" and a sentence of "there are N Spark aliases in
  # all" -- is the same defect, and the row below reaches it: it was held back only while
  # the front door still carried that sentence, whose page now names the file that
  # registers the aliases and the CLI that reports them instead.
  printf '%s\t%s\t%s\n' 'spark-groups-typed' \
    '(^|[^0-9A-Za-z])(nine|ten|[1-9][0-9]?)[[:space:]]+Spark[[:space:]]+(groups|deployments)([^0-9]|$)' \
    'the nine Spark groups'
  printf '%s\t%s\t%s\n' 'pinless-alias-membership' \
    'one of the (nine|ten|[1-9][0-9]?)[[:space:]]+Spark[[:space:]]+aliases([^0-9]|$)' \
    'one of the nine Spark aliases'
  printf '%s\t%s\t%s\n' 'fallback-entry-count' \
    'fallbacks?:[^.0-9]{0,15}(ten|eleven|[1-9][0-9]?)[[:space:]]+entries([^0-9]|$)' \
    '`fallbacks:` is ten entries'
  # The bare total, the form that hides in a heading as easily as in a sentence: the
  # membership row above needs its "one of the", so a page that simply announces how many
  # aliases the roster holds slipped past it. The alias set is whatever model_name appears
  # in litellm/config.yaml, and scripts/subagent-check.sh reads those deployments to price
  # a wave, so the total is an output rather than a fact to write down.
  printf '%s\t%s\t%s\n' 'bare-total-alias-count' \
    '(^|[^0-9A-Za-z])(nine|ten|[1-9][0-9]?)[[:space:]]+Spark[[:space:]]+aliases([^0-9]|$)' \
    'There are nine Spark aliases in all'
  # The cap form: the ceiling the template puts on the width parameter, retired with
  # the 32 it used to be. A page or a comment that still teaches the old ceiling tells
  # an operator the knob stops where it no longer does. The 32k context window is the
  # decoy beside it, and the k tail is what the pattern refuses.
  printf '%s\t%s\t%s\n' 'stale-cap-32' \
    '(cap|capped|caps)[^.0-9]{0,12}32([^0-9kK]|$)' \
    'the template caps it at 32'
}

# @function retired_width_reader_re
# Print the one exemption as an ERE. A line that names where a figure comes from may
# quote it: the recipe's own reader and the file it sits in, the CLI that prices a wave
# against it, the plan checker's constant, and the ceiling line the seed writes are the
# six things that compute the width, so a page that prints the figure while pointing at
# one of them still tells the operator who owns it.
# Globals:
#   None
# Arguments:
#   None
# Outputs:
#   The ERE, on stdout, with no trailing newline
# Returns:
#   0
retired_width_reader_re() {
  printf '%s' \
    'recipe_parallel|scripts/lib/spark_recipe\.sh|//scripts:subagent-check|fleet_stream_count|FLEET_DEFAULT|# fleet-width:'
}

# @function retired_width_offences
# Print one "<file>:<line>: <text>" line per line of <file> that matches <pattern> with
# no reader in sight. A match is legal when that line, or the line directly above it,
# matches retired_width_reader_re: the figure is then a restatement that says where it
# came from. The verdict is the output, so an unreadable file answers empty and the
# caller checks the file is there before trusting a clean run.
# Globals:
#   None
# Arguments:
#   $1 - the file to read
#   $2 - the ERE a line must match to be a retired figure
# Outputs:
#   One offence line per un-readered match, on stdout
# Returns:
#   0 always, so a grep that matched nothing is never mistaken for a failure
retired_width_offences() {
  local file="${1}" pattern="${2}" reader_re hits hit lineno text window
  reader_re="$(retired_width_reader_re)"
  hits="$(grep -niE -- "${pattern}" "${file}" 2>/dev/null || true)"
  [[ -n "${hits}" ]] || return 0
  while IFS= read -r hit; do
    [[ -n "${hit}" ]] || continue
    lineno="${hit%%:*}"
    text="${hit#*:}"
    if [[ "${lineno}" -gt 1 ]]; then
      window="$(sed -n "$((lineno - 1)),${lineno}p" "${file}")"
    else
      window="$(sed -n '1p' "${file}")"
    fi
    if printf '%s\n' "${window}" | grep -qE -- "${reader_re}"; then
      continue
    fi
    printf '%s:%s: %s\n' "${file}" "${lineno}" "${text}"
  done <<<"${hits}"
}

# @function retired_width_case
# Assert every side of the one exemption for one retired form, named by its
# retired_width_rows row. The sample sentence on its own is an offence, and the scan has
# to print it with its file and its line; the same sentence with a reader on its own
# line, and with a reader on the line above, is legal prose the scan has to walk past;
# and a reader two lines up has to leave the offence standing, or the window the rule
# describes is really the whole page.
# Globals:
#   None
# Arguments:
#   $1 - the row name retired_width_rows prints
# Outputs:
#   One line per broken side, on stderr
# Returns:
#   0 when every side holds, 1 otherwise
retired_width_case() {
  local name="${1}" row pattern sample scratch probe offences
  row="$(retired_width_rows | awk -F '\t' -v want="${name}" '$1 == want { print; exit }')"
  [[ -n "${row}" ]] || {
    echo "retired_width_rows prints no row named ${name}" >&2
    return 1
  }
  IFS=$'\t' read -r name pattern sample <<<"${row}"
  scratch="$(make_scratch)"
  probe="${scratch}/retired-width.md"

  printf 'A fan-out fills the boxes it was given.\nSo %s, the page said.\n' "${sample}" >"${probe}"
  offences="$(retired_width_offences "${probe}" "${pattern}")"
  [[ -n "${offences}" ]] || {
    echo "${name}: the scan walked past [${sample}] with no reader on or above it" >&2
    return 1
  }
  [[ "${offences}" == "${probe}:2:"*"${sample}"* ]] || {
    echo "${name}: the finding does not name file, line, and text: ${offences}" >&2
    return 1
  }

  printf 'A fan-out fills the boxes it was given.\nSo %s, named by fleet_stream_count.\n' \
    "${sample}" >"${probe}"
  offences="$(retired_width_offences "${probe}" "${pattern}")"
  [[ -z "${offences}" ]] || {
    echo "${name}: the scan refused a line that names its reader: ${offences}" >&2
    return 1
  }

  printf '<!-- %s -->\nSo %s, under the line that says so.\n' \
    '# fleet-width: the ceiling comes from the fleet' "${sample}" >"${probe}"
  offences="$(retired_width_offences "${probe}" "${pattern}")"
  [[ -z "${offences}" ]] || {
    echo "${name}: the scan refused a line whose reader sits directly above it: ${offences}" >&2
    return 1
  }

  printf '<!-- %s -->\nA fan-out fills the boxes it was given.\nSo %s, two lines down.\n' \
    '# fleet-width: the ceiling comes from the fleet' "${sample}" >"${probe}"
  offences="$(retired_width_offences "${probe}" "${pattern}")"
  [[ -n "${offences}" ]] || {
    echo "${name}: the scan excused a reader two lines above the figure, so the window is wider than one line" >&2
    return 1
  }
}

# @function retired_width_planted_finding
# Prove the scan still bites on a payload it only reaches by globbing. Copy <file> to
# scratch, require the copy reads clean under every retired_width_rows row, append
# <plant> as the file's own last sentence, and require the scan now prints it with its
# file, its line, and at least one row name. The copy is what is scanned, never the
# payload, so the shipped bytes and the planted bytes differ by exactly the one sentence;
# and a copy that refused something before the plant was refused for a reason this
# function has nothing to do with, which is why that case is a failure rather than a
# head start.
# Globals:
#   None
# Arguments:
#   $1 - the payload to copy into scratch
#   $2 - the sentence to plant as the copy's own prose
# Outputs:
#   One row name per row the plant tripped, on stdout; one line per broken side, on stderr
# Returns:
#   0 when the copy is clean before the plant and refused by name after it, 1 otherwise
retired_width_planted_finding() {
  local file="${1}" plant="${2}" scratch probe row name pattern sample offences
  local last seen=0
  [[ -f "${file}" ]] || {
    echo "the planted-offence probe has no payload to copy at ${file}" >&2
    return 1
  }
  scratch="$(make_scratch)"
  probe="${scratch}/planted-offence"
  cp "${file}" "${probe}"
  # A payload with no final newline would weld the plant onto the payload's own last
  # sentence and put the finding on the wrong line, so the copy always ends clean.
  [[ -z "$(tail -c 1 "${probe}")" ]] || printf '\n' >>"${probe}"

  while IFS= read -r row; do
    [[ -n "${row}" ]] || continue
    IFS=$'\t' read -r name pattern sample <<<"${row}"
    offences="$(retired_width_offences "${probe}" "${pattern}")"
    [[ -z "${offences}" ]] || {
      printf '%s: %s was refused before anything was planted, so the finding is the payload and not the plant: %s\n' \
        "${name}" "${file}" "${offences}" >&2
      return 1
    }
  done <<<"$(retired_width_rows)"

  # A blank line and a neutral sentence stand between the payload and the plant: the
  # exemption window is one line, so a payload whose own last line named a reader would
  # otherwise excuse the plant and leave this reporting a scan that works.
  printf '\nA fan-out fills the boxes it was given.\nSo %s, the seed said.\n' "${plant}" >>"${probe}"
  last="$(wc -l <"${probe}")"
  last="${last//[[:space:]]/}"

  while IFS= read -r row; do
    [[ -n "${row}" ]] || continue
    IFS=$'\t' read -r name pattern sample <<<"${row}"
    offences="$(retired_width_offences "${probe}" "${pattern}")"
    [[ -n "${offences}" ]] || continue
    seen=$((seen + 1))
    printf '%s\n' "${name}"
    [[ "${offences}" == "${probe}:${last}:"*"${plant}"* ]] || {
      printf '%s: the plant in a copy of %s was refused without naming file, line, and text: %s\n' \
        "${name}" "${file}" "${offences}" >&2
      return 1
    }
  done <<<"$(retired_width_rows)"

  (( seen > 0 )) || {
    printf 'no row of retired_width_rows refused [%s] planted in a copy of %s\n' \
      "${plant}" "${file}" >&2
    return 1
  }
}

@test "retired fleet width: the boxes-times-PARALLEL sentence is refused and its reader is legal" {
  retired_width_case 'spark-boxes-times-parallel'
}

@test "retired fleet width: the PARALLEL (5) restatement is refused and its reader is legal" {
  retired_width_case 'parallel-in-parens'
}

@test "retired fleet width: the fleet's 15 streams is refused and its reader is legal" {
  retired_width_case 'fleets-15-streams'
}

@test "retired fleet width: all 15 streams is refused and its reader is legal" {
  retired_width_case 'all-15-streams'
}

@test "retired fleet width: fifteen streams is refused and its reader is legal" {
  retired_width_case 'fifteen-streams'
}

@test "retired fleet width: 15 subagents is refused and its reader is legal" {
  retired_width_case 'fifteen-wide-subagents'
}

@test "retired fleet width: across the 15 slots is refused and its reader is legal" {
  retired_width_case 'across-the-15-slots'
}

@test "retired fleet width: a 15 quoted as a default is refused and its reader is legal" {
  retired_width_case 'fleet-figure-by-default'
}

@test "retired fleet width: a 15-wide session is refused and its reader is legal" {
  retired_width_case 'fifteen-wide-session'
}

@test "retired fleet width: 15 named as the fleet is refused and its reader is legal" {
  retired_width_case 'fifteen-is-the-fleet'
}

@test "retired fleet width: a stale 32 cap is refused and its reader is legal" {
  retired_width_case 'stale-cap-32'
}

@test "retired fleet width: a PARALLEL quoted as 5 by default is refused and its reader is legal" {
  retired_width_case 'parallel-box-defaulted'
}

@test "retired fleet width: the 3 Spark boxes typed bare is refused and its reader is legal" {
  retired_width_case 'spark-boxes-typed'
}

@test "retired fleet width: the N Spark groups restatement is refused and its reader is legal" {
  retired_width_case 'spark-groups-typed'
}

@test "retired fleet width: one of the N Spark aliases is refused and its reader is legal" {
  retired_width_case 'pinless-alias-membership'
}

@test "retired fleet width: the fallbacks entry count is refused and its reader is legal" {
  retired_width_case 'fallback-entry-count'
}

@test "retired fleet width: the N Spark aliases bare total is refused and its reader is legal" {
  retired_width_case 'bare-total-alias-count'
}

@test "retired fleet width: the current 24/8 fleet sentence is refused by the scan" {
  # The 24/8 arms are the same gate aimed at the width the fleet now answers, so the
  # plant that proved the 15/5 arms has to bite the new ones too: the same payload,
  # the same helper, the figure the recipe now returns.
  local rows
  rows="$(retired_width_planted_finding "${RULEBOOK}" \
    'the fleet runs 24 streams across the three boxes with PARALLEL(8)')" || return 1
  [[ -n "${rows}" ]] || {
    printf 'FAIL: the 24-form plant tripped no row of retired_width_rows, so the generalized arms are dead\n' >&2
    return 1
  }
}

@test "retired fleet width: a planted figure is refused in every payload kind the scan newly reached" {
  # The scan above is only as good as the set it walks, and most of that set now arrives
  # by glob, so each kind is proved on its own: one real payload copied to scratch, one
  # remembered figure planted into the copy, the same retired_width_offences run over both.
  # A copy that stays clean with the figure in it is a kind the widened set reads in name
  # only -- which is exactly the state the gate was in before, when a re-hardcoded 24 in
  # the rulebook or a seed passed every gate in the repository. The twins are here too
  # because their sizing comment carried the product until the recipe answered it.
  local payload rows
  for payload in "${RULEBOOK}" \
    "${REPO_ROOT}/templates/common/ez-micro-plan.SKILL.md" \
    "${REPO_ROOT}/templates/common/reviewer.AGENT.md" \
    "${REPO_ROOT}/templates/common/skeptical-reviewer.PERSONA.toml" \
    "${REPO_ROOT}/templates/common/stack-fleet.sh.tftpl" \
    "${REPO_ROOT}/templates/common/fleet-verify.workflow.js" \
    "${REPO_ROOT}/templates/common/ez-micro-plan.plan_check.py" \
    "${REPO_ROOT}/templates/workspace/main.tf" \
    "${REPO_ROOT}/templates/devcontainer/main.tf" \
    "${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl" \
    "${REPO_ROOT}/templates/devcontainer/grok-config.toml.tftpl"; do
    fleet_source_ready "${payload}" || return 1
    rows="$(retired_width_planted_finding "${payload}" \
      'the fleet runs 15 streams across the three boxes with PARALLEL(5)')" || return 1
    [[ -n "${rows}" ]] || {
      printf 'the plant in a copy of %s tripped no row of retired_width_rows, so that kind is scanned in name only\n' \
        "${payload}" >&2
      return 1
    }
  done
}

@test "retired fleet width: no page or seed a width is copied from restates one without naming its reader" {
  # These are the pages an operator or a chat assistant copies a width out of, the
  # template descriptions a create form shows, and the payloads every workspace boots
  # with -- both main.tf twins, both grok-config twins, the rulebook, and everything under
  # templates/common the seed bodies lay into a home tree. The figures they used to carry
  # came from a box count read once, in a sentence, by hand; the recipe answers that
  # product now, so a page that writes the number down again is the commit that quietly
  # re-ties the fleet to three boxes. A page that quotes a figure while naming what
  # computes it is not that commit, so it stays legal -- and this reads the whole set, not
  # the four pages the width-rule test above walks, because the troubleshooting page and
  # the Hermes skill taught the old numbers too and no other gate opens them.
  local file row name pattern sample offences offence
  for file in "${WIDTH_DOCS[@]}"; do
    fleet_source_ready "${file}" || return 1
    while IFS= read -r row; do
      [[ -n "${row}" ]] || continue
      IFS=$'\t' read -r name pattern sample <<<"${row}"
      offences="$(retired_width_offences "${file}" "${pattern}")"
      if [[ -n "${offences}" ]]; then
        # One line per finding, each carrying the row that caught it alongside the
        # path:line the scan already prints, so the reader gets a pointer into
        # retired_width_rows rather than a count of lines that went bad.
        while IFS= read -r offence; do
          printf '%s: %s\n' "${name}" "${offence}" >&2
        done <<<"${offences}"
        echo "${name}: ${file} restates a fleet width the recipe computes; name recipe_parallel, scripts/lib/spark_recipe.sh, fleet_stream_count, FLEET_DEFAULT, //scripts:subagent-check, or # fleet-width: on that line or the one above" >&2
        return 1
      fi
    done <<<"$(retired_width_rows)"
  done
  # The globbed half is the half that was missing, so it is guarded on its own: a
  # templates/common tree that never reached the runfiles would leave the loop above
  # reading only the operator pages, and every seed would pass unread. One total count
  # would let four empty kinds ride on the fifth, so each kind answers for itself.
  local n_skill=0 n_agent=0 n_persona=0 n_body=0 n_workflow=0 n_seed=0 n_py=0
  for file in "${WIDTH_DOCS[@]}"; do
    case "${file}" in
      "${RULEBOOK}") n_seed=$((n_seed + 1)) ;;
      "${REPO_ROOT}"/templates/common/*.SKILL.md) n_skill=$((n_skill + 1)) ;;
      "${REPO_ROOT}"/templates/common/*.AGENT.md) n_agent=$((n_agent + 1)) ;;
      "${REPO_ROOT}"/templates/common/*.PERSONA.toml) n_persona=$((n_persona + 1)) ;;
      "${REPO_ROOT}"/templates/common/*.sh.tftpl) n_body=$((n_body + 1)) ;;
      "${REPO_ROOT}"/templates/common/*.workflow.js) n_workflow=$((n_workflow + 1)) ;;
      "${REPO_ROOT}"/templates/common/*.py) n_py=$((n_py + 1)) ;;
    esac
  done
  (( n_seed == 1 && n_skill > 0 && n_agent > 0 && n_persona > 0 && n_body > 0 && n_workflow > 0 && n_py > 0 )) || {
    printf 'FAIL: the scanned set held rulebook=%s SKILL.md=%s AGENT.md=%s PERSONA.toml=%s sh.tftpl=%s workflow.js=%s py=%s of %s, so the seeded half of this scan would be vacuous\n' \
      "${n_seed}" "${n_skill}" "${n_agent}" "${n_persona}" "${n_body}" "${n_workflow}" \
      "${n_py}" \
      "${REPO_ROOT}/templates/common" >&2
    return 1
  }
}

# @function workflow_ceiling_re
# Print the ERE that reads a fleet ceiling typed into a seeded workflow module: a name
# that says width bound to the bare figure, that figure as an object property, the tail
# of the ternary the four modules use for their limit default, and the coalesce form.
# Each is a number someone wrote down after reading a terminal, and scripts/lib/
# spark_recipe.sh answers it.
# Globals:
#   None
# Arguments:
#   None
# Outputs:
#   The ERE, on stdout, with no trailing newline
# Returns:
#   0
workflow_ceiling_re() {
  printf '%s' \
    '(^|[^0-9A-Za-z_])(((const|let|var)[[:space:]]+[A-Za-z_$]*(fleet|stream|width|ceiling|limit|parallel|box|slot|concurren)[A-Za-z0-9_$]*[[:space:]]*=[^;]{0,40}[^0-9A-Za-z_](15|24)([^0-9]|$))|([A-Za-z_$]*(fleet|stream|width|ceiling|limit|parallel|slots?|boxes)[A-Za-z0-9_$]*[[:space:]]*:[[:space:]]*(15|24)([^0-9]|$))|(:[[:space:]]*(15|24)[[:space:]]*;)|(([?][?]|[|][|])[[:space:]]*(15|24)([^0-9]|$)))'
}

# @function workflow_ceiling_offences
# Print one "<file>:<line>: <text>" line per line of <file> that types a fleet ceiling
# (workflow_ceiling_re) with nothing in sight saying what computes it. A match is legal
# when that same line names a reader of retired_width_reader_re, or when the statement it
# sits in does: a workflow puts its ternary default on a line of its own, so the sentence
# that names the reader is the comment block written directly above the statement. The
# window closes at a blank line or at the terminator of the statement before it, so a
# reader parked over an unrelated statement does not excuse the figure, and it is capped
# at 15 lines for the same reason. The verdict is the output, so an unreadable file
# answers empty and the caller checks the file is there before trusting a clean run.
# Globals:
#   None
# Arguments:
#   $1 - the file to read
# Outputs:
#   One offence line per un-readered ceiling, on stdout
# Returns:
#   0 always, so a grep that matched nothing is never mistaken for a failure
workflow_ceiling_offences() {
  local file="${1}" ceiling_re reader_re hits hit lineno text window start prev n
  [[ -f "${file}" ]] || return 0
  ceiling_re="$(workflow_ceiling_re)"
  reader_re="$(retired_width_reader_re)"
  hits="$(grep -niE -- "${ceiling_re}" "${file}" 2>/dev/null || true)"
  [[ -n "${hits}" ]] || return 0
  while IFS= read -r hit; do
    [[ -n "${hit}" ]] || continue
    lineno="${hit%%:*}"
    text="${hit#*:}"
    if printf '%s\n' "${text}" | grep -qE -- "${reader_re}"; then
      continue
    fi
    start="${lineno}"
    n=0
    while (( start > 1 && n < 15 )); do
      prev="$(sed -n "$((start - 1))p" "${file}")"
      prev="${prev#"${prev%%[![:space:]]*}"}"
      prev="${prev%"${prev##*[![:space:]]}"}"
      [[ -n "${prev}" ]] || break
      case "${prev}" in
        *";" | "}" | "{" | "*/") break ;;
      esac
      start=$((start - 1))
      n=$((n + 1))
    done
    window="$(sed -n "${start},${lineno}p" "${file}")"
    if printf '%s\n' "${window}" | grep -qE -- "${reader_re}"; then
      continue
    fi
    printf '%s:%s: %s\n' "${file}" "${lineno}" "${text}"
  done <<<"${hits}"
}

# @function workflow_ceiling_side
# Write <body> to a scratch .js probe and scan it with workflow_ceiling_offences, then
# hold the answer to <want>: "offence" means a finding has to come back naming the file,
# the line, and the figure itself; "clean" means the scan has to walk past it.
# Globals:
#   None
# Arguments:
#   $1 - the probe's own text
#   $2 - "offence" or "clean"
# Outputs:
#   One line per broken side, on stderr
# Returns:
#   0 when the scan answered as expected, 1 otherwise
workflow_ceiling_side() {
  local body="${1}" want="${2}" scratch probe offences
  scratch="$(make_scratch)"
  probe="${scratch}/fleet-ceiling.js"
  printf '%s\n' "${body}" >"${probe}"
  offences="$(workflow_ceiling_offences "${probe}")"
  if [[ "${want}" == "offence" ]]; then
    [[ -n "${offences}" ]] || {
      printf 'the scan walked past a typed fleet ceiling with no reader in its statement: %s\n' \
        "${body}" >&2
      return 1
    }
    [[ "${offences}" == "${probe}:"*":"*"15"* || "${offences}" == "${probe}:"*":"*"24"* ]] || {
      printf 'the finding does not name file, line, and text: %s\n' "${offences}" >&2
      return 1
    }
    return 0
  fi
  [[ -z "${offences}" ]] || {
    printf 'the scan refused a ceiling that names its reader: %s\n' "${offences}" >&2
    return 1
  }
}

# @function workflow_ceiling_case
# Assert every side of the seeded-module ceiling rule, the way retired_width_case does for
# one prose row. The four modules ship their cap as the tail of a ternary on a line of its
# own under a comment block that names the recipe, so that shape is legal prose the scan
# has to walk past -- refusing it would refuse the bytes the seed ships. A bare bound
# ceiling names nothing and is a finding, the same line naming fleet_stream_count is not,
# and a reader parked above a blank line is no longer part of the statement, so the
# finding has to stand.
# Globals:
#   None
# Arguments:
#   None
# Outputs:
#   One line per broken side, on stderr
# Returns:
#   0 when every side holds, 1 otherwise
workflow_ceiling_case() {
  local reader='# the cap is the fleet stream count, from fleet_stream_count in scripts/lib/spark_recipe.sh'
  workflow_ceiling_side 'const fleetCeiling = 15;' 'offence' || return 1
  workflow_ceiling_side 'const fleetCeiling = 15; // from fleet_stream_count' 'clean' || return 1
  workflow_ceiling_side 'const fleetCeiling = 24;' 'offence' || return 1
  workflow_ceiling_side 'const fleetCeiling = 24; // from fleet_stream_count' 'clean' || return 1
  workflow_ceiling_side "${reader}
const limit = Number.isFinite(Number(args?.limit))
  ? Math.max(1, Math.floor(Number(args?.limit)))
  : 15;" 'clean' || return 1
  workflow_ceiling_side "${reader}
const limit = Number.isFinite(Number(args?.limit))
  ? Math.max(1, Math.floor(Number(args?.limit)))
  : 24;" 'clean' || return 1
  workflow_ceiling_side "${reader}

const limit = Number.isFinite(Number(args?.limit))
  ? Math.max(1, Math.floor(Number(args?.limit)))
  : 15;" 'offence' || return 1
  workflow_ceiling_side 'const angles = list.slice(0, limit);' 'clean' || return 1
}

@test "retired fleet width: the Spark verifier CLI is one of the pages the scan reads" {
  # The hand-listed half of the set is a list, so it rots quietly: this is the one CLI
  # that walks every Spark box and holds it to the recipe's streams figure, and a box
  # count written into its own prose is a figure every operator then reads off a terminal.
  local file found=1
  for file in "${WIDTH_DOCS[@]}"; do
    if [[ "${file}" == "${REPO_ROOT}/scripts/spark-verify.sh" ]]; then
      found=0
    fi
  done
  (( found == 0 )) || {
    printf 'FAIL: scripts/spark-verify.sh is not in WIDTH_DOCS, so a box count typed into the CLI that checks every Spark box against the recipe is never scanned; add it to the hand-listed set in setup()\n' >&2
    return 1
  }
  fleet_source_ready "${REPO_ROOT}/scripts/spark-verify.sh" || return 1
}

@test "retired fleet width: both main.tf twins and both grok-config twins are pages the scan reads" {
  # The other half of the set arrives by glob, and the glob skips a path it cannot see
  # instead of failing, so a renamed directory would drop these four silently and the
  # remembered box-times-streams product typed back into one of their sizing comments
  # would pass every gate in the repository. These are the twins a lane change rewrites
  # the fan-out sizing prose in, so membership is asserted by name the way the verifier
  # CLI's is rather than trusted to the wildcard still matching.
  local file wanted found
  for wanted in "${MAIN_TWINS[@]}" "${CONFIG_TWINS[@]}"; do
    found=1
    for file in "${WIDTH_DOCS[@]}"; do
      if [[ "${file}" == "${wanted}" ]]; then
        found=0
      fi
    done
    (( found == 0 )) || {
      printf 'FAIL: %s is not in WIDTH_DOCS, so a fleet width typed into that twin stays green; the glob in setup() stopped matching it\n' \
        "${wanted#"${REPO_ROOT}/"}" >&2
      return 1
    }
    fleet_source_ready "${wanted}" || return 1
  done
}

@test "retired fleet width: a planted figure is refused in the Spark verifier's own prose" {
  # Membership in the set is not proof the scan bites there, so the same plant the other
  # payload kinds carry goes into a copy of this CLI and has to come back convicted.
  local rows
  fleet_source_ready "${REPO_ROOT}/scripts/spark-verify.sh" || return 1
  rows="$(retired_width_planted_finding "${REPO_ROOT}/scripts/spark-verify.sh" \
    'the fleet runs 15 streams across the three boxes with PARALLEL(5)')" || return 1
  [[ -n "${rows}" ]] || {
    printf 'FAIL: the plant in a copy of scripts/spark-verify.sh tripped no row of retired_width_rows, so that CLI is scanned in name only\n' >&2
    return 1
  }
}

@test "retired fleet width: the Hermes page is one of the pages the scan reads" {
  # The routing page is in the list and the Hermes page was not, so a count typed into the
  # page that documents the chat assistant's own lanes stayed green forever. Membership is
  # asserted by name, the way the verifier CLI's is, rather than trusted to a list nobody
  # re-reads.
  local file found=1
  for file in "${WIDTH_DOCS[@]}"; do
    if [[ "${file}" == "${REPO_ROOT}/docs/hermes.md" ]]; then
      found=0
    fi
  done
  (( found == 0 )) || {
    printf 'FAIL: docs/hermes.md is not in WIDTH_DOCS, so a roster count typed into the Hermes page is never scanned; add it to the hand-listed set in setup()\n' >&2
    return 1
  }
  fleet_source_ready "${REPO_ROOT}/docs/hermes.md" || return 1
}

@test "retired fleet width: a planted roster figure is refused in both docs pages it missed" {
  # Membership is not proof the scan bites: each page is copied to scratch, required clean
  # under every row first, then carries one remembered roster sentence that has to come
  # back convicted by name, with its file and its line.
  local page rows
  for page in "${REPO_ROOT}/docs/hermes.md" "${REPO_ROOT}/docs/litellm-routing.md"; do
    fleet_source_ready "${page}" || return 1
    rows="$(retired_width_planted_finding "${page}" \
      'the page names nine Spark groups, one of the nine Spark aliases, and fallbacks: is ten entries')" || return 1
    [[ -n "${rows}" ]] || {
      printf 'FAIL: the plant in a copy of %s tripped no row of retired_width_rows, so that page is scanned in name only\n' \
        "${page#"${REPO_ROOT}/"}" >&2
      return 1
    }
  done
}

@test "retired fleet width: the bare alias total planted in a copy of the front door comes back" {
  # The bare-total form was read out of README.md, the first page hand-listed into
  # WIDTH_DOCS, and no plant had ever been driven through that copy: membership in the
  # list is not proof the row reaches the page, so the retired sentence goes into a copy
  # the shipped bytes never see and has to come back named by the row that owns it.
  local rows
  fleet_source_ready "${REPO_ROOT}/README.md" || return 1
  rows="$(retired_width_planted_finding "${REPO_ROOT}/README.md" \
    'there are nine Spark aliases in all')" || return 1
  [[ "${rows}" == *bare-total-alias-count* ]] || {
    printf 'FAIL: the bare alias total planted in a copy of README.md tripped no bare-total-alias-count row, so the front door is scanned in name only\n' >&2
    return 1
  }
}

@test "retired fleet width: no seeded workflow module types a fleet ceiling without naming its reader" {
  # A workflow cannot read the repo, so the fleet ceiling is the one figure these modules
  # carry as a literal -- and a literal is a number someone retyped. The exemption is the
  # suite's own retired_width_reader_re: a ceiling whose line, or whose statement, names
  # what derives it stays legal.
  local file offence offences n=0
  for file in "${REPO_ROOT}"/templates/common/*.workflow.js; do
    [[ -e "${file}" ]] || continue
    n=$((n + 1))
    fleet_source_ready "${file}" || return 1
    offences="$(workflow_ceiling_offences "${file}")"
    if [[ -n "${offences}" ]]; then
      while IFS= read -r offence; do
        printf '%s\n' "${offence}" >&2
      done <<<"${offences}"
      printf 'FAIL: %s types the fleet ceiling as a bare number; name fleet_stream_count, recipe_parallel, scripts/lib/spark_recipe.sh, FLEET_DEFAULT, //scripts:subagent-check, or # fleet-width: on that line or in the comment block above its statement\n' \
        "${file}" >&2
      return 1
    fi
  done
  (( n > 0 )) || {
    printf 'FAIL: no templates/common/*.workflow.js in the checkout, so the seeded ceiling scan is vacuous\n' >&2
    return 1
  }
}

@test "retired fleet width: the seeded workflow ceiling is refused bare and legal with its reader named" {
  workflow_ceiling_case
}

# The one sentence every parent-facing surface has to carry beside its slot and width
# guidance: //scripts:subagent-check reports a writer set whose every alias is
# session-pinned as a failure, and a parent that reads that report as a cap instead of a
# remedy under-fans the fleet -- measured, two worker children died on one box's queue in
# a session that accepted the cap. Matched on flattened text, because this prose is
# hard-wrapped and the sentence spans source lines.
PINNED_LANE_ADVICE='When `bazelisk run //scripts:subagent-check` reports the writers riding a session-pinned lane, a wide wave names the pin-lifted fan-out alias `agent-swarm` on each child rather than accept the one-box cap, because the pin keeps every child queued on one box while only the unpinned alias lets the least-busy picker spread a wave over the fleet.'

# pinned_lane_surfaces - the three seeded documents a parent reads before wave 1.
pinned_lane_surfaces() {
  printf '%s\n' "${RULEBOOK}" \
    "${REPO_ROOT}/templates/common/ez-micro-plan.SKILL.md" \
    "${REPO_ROOT}/templates/common/feature-implementation.SKILL.md"
}

@test "pinned lane: every parent-facing surface tells the parent to name the fan-out alias" {
  # The checker's pinned-writer failure line is the trigger; the rulebook holds the
  # slot obligation, and the two skills hold the dispatch and the width rule, so the
  # remedy has to sit in all three or a session that read only one still queues.
  local file flat
  while IFS= read -r file; do
    fleet_source_ready "${file}" || return 1
    flat="$(tr '\n' ' ' <"${file}" | tr -s ' ')"
    [[ "${flat}" == *"${PINNED_LANE_ADVICE}"* ]] || {
      echo "${file} never tells the parent to name the pin-lifted fan-out alias when the checker reports the writers riding a session-pinned lane" >&2
      return 1
    }
  done < <(pinned_lane_surfaces)
}

@test "pinned lane: a surface stripped of that sentence turns the pin red" {
  # Three greps over three files read exactly like three files that were never opened,
  # so each surface is shown on a scratch copy through the same flattened read: green
  # first, then the sentence removed, then red. A copy that stays clean with the
  # sentence gone is a pin that pins nothing.
  local scratch file probe flat stripped
  scratch="$(make_scratch)"
  while IFS= read -r file; do
    fleet_source_ready "${file}" || return 1
    # The copy keeps its source's file name: the rulebook is named into these scans by
    # name rather than by glob, and a renamed copy would skip that half of the set.
    probe="${scratch}/${file##*/}"
    cp "${file}" "${probe}" || return 1
    flat="$(tr '\n' ' ' <"${probe}" | tr -s ' ')"
    [[ "${flat}" == *"${PINNED_LANE_ADVICE}"* ]] || {
      echo "the copy of ${file} read red before anything was stripped, so the red below would prove nothing" >&2
      return 1
    }
    stripped="${flat//${PINNED_LANE_ADVICE}/}"
    [[ "${stripped}" != "${flat}" ]] || {
      echo "the strip matched nothing in the copy of ${file}, so the sentence is not the literal above" >&2
      return 1
    }
    printf '%s\n' "${stripped}" >"${probe}"
    flat="$(tr '\n' ' ' <"${probe}" | tr -s ' ')"
    [[ "${flat}" != *"${PINNED_LANE_ADVICE}"* ]] || {
      echo "${file} still carries the sentence after the strip, so the pin matches something else" >&2
      return 1
    }
  done < <(pinned_lane_surfaces)
}

@test "rulebook: the gate a fleet run drives is the copy inside the tree it is testing" {
  # Measured this stack's own fleet run: the parent drove its width gate out of
  # ~/.agents/skills/ez-micro-plan/scripts/plan_check.py -- the copy the workspace BOOTED
  # with -- while the seed under test in the same checkout had grown past it by more than
  # a thousand lines. Every "0 errors" that gate printed came from a program that never
  # enforced the rules the branch was writing, and nothing in the rulebook told the parent
  # the two could differ. The clause is the fix; these are the words it has to keep.
  local phrase
  for phrase in \
    'the copy that answers from the tree you are changing' \
    'whatever this workspace booted with' \
    'which copy ran has stopped being a gate'; do
    run grep -F -- "${phrase}" "${RULEBOOK}"
    [ "${status}" -eq 0 ] || {
      echo "the seed dropped: ${phrase}" >&2
      return 1
    }
  done
  # Non-vacuous side: the rulebook must not settle for the materialized path alone, which
  # is the sentence that sent the run down the stale copy in the first place.
  run grep -F '~/.agents/skills/ez-micro-plan/scripts/plan_check.py' "${RULEBOOK}"
  [ "${status}" -eq 0 ] || {
    echo "the seed no longer names the stale copy, so the clause names no path to avoid" >&2
    return 1
  }
}

# The one checker a shipped page may tell a reader to run: the in-tree seed, which is
# the copy that enforces the rules the branch is writing. The materialized path below
# is the copy this workspace BOOTED with, and it enforces only what existed at boot.
CHECKER_IN_TREE="templates/common/ez-micro-plan.plan_check.py"
CHECKER_BOOTED="~/.agents/skills/ez-micro-plan/scripts/plan_check.py"
# Words that mark a mention of the booted path as the fallback it is rather than as the
# copy to drive. A page may name the stale path all it likes while it says so.
CHECKER_BOOTED_MARK='boot|fallback|stale'

# @function checker_census_pages
# Print the shipped pages that tell someone which plan_check.py to run: the four
# delegated-role definitions, the two advisor skills, the operator front door, and the
# two guides a fleet run reads before it drives a dispatch gate. Twelve sites used to
# name the booted copy; the tree was corrected to name the in-tree seed, and these are
# the pages that correction has to survive in.
# Globals:
#   REPO_ROOT - the checkout under test
# Arguments:
#   None
# Outputs:
#   One absolute page path per line, on stdout
# Returns:
#   0
checker_census_pages() {
  printf '%s\n' \
    "${REPO_ROOT}/templates/common/architect.AGENT.md" \
    "${REPO_ROOT}/templates/common/reviewer.AGENT.md" \
    "${REPO_ROOT}/templates/common/security-auditor.AGENT.md" \
    "${REPO_ROOT}/templates/common/tester.AGENT.md" \
    "${REPO_ROOT}/templates/common/ez-strong-types.SKILL.md" \
    "${REPO_ROOT}/templates/common/performance-optimizer.SKILL.md" \
    "${REPO_ROOT}/README.md" \
    "${REPO_ROOT}/docs/troubleshooting.md" \
    "${REPO_ROOT}/docs/grok-build-and-agents.md"
}

# @function checker_booted_offences
# Print one "<file>:<line>: <text>" line per line of <file> that names the booted checker
# (CHECKER_BOOTED) in a sentence that does not mark it as the booted or fallback copy.
# This prose is hard-wrapped, so the unit read is the blank-line-delimited block the hit
# sits in, which is how one sentence reaches across three source lines. A list block is
# read together with the paragraph that introduces it, because a seeded-path inventory
# states what each path is once, above the items, and item text is a bare path.
# Globals:
#   CHECKER_BOOTED - the booted checker path
#   CHECKER_BOOTED_MARK - ERE of the words that mark a mention as the fallback
# Arguments:
#   $1 - the file to read
# Outputs:
#   One offence line per unmarked booted-path mention, on stdout
# Returns:
#   0 always, so a grep that matched nothing is never mistaken for a failure
checker_booted_offences() {
  local file="${1}"
  [[ -f "${file}" ]] || return 0
  awk -v path="${CHECKER_BOOTED}" -v mark="${CHECKER_BOOTED_MARK}" -v fname="${file}" '
    { line[NR] = $0 }
    END {
      for (i = 1; i <= NR; i++) {
        if (index(line[i], path) == 0) continue
        lo = i
        while (lo > 1 && line[lo - 1] != "") lo--
        hi = i
        while (hi < NR && line[hi + 1] != "") hi++
        legal = 0
        for (j = lo; j <= hi; j++) {
          if (tolower(line[j]) ~ mark) legal = 1
        }
        if (!legal && lo < i) {
          listed = 1
          for (j = lo; j <= hi; j++) {
            if (line[j] !~ /^[ \t]*([0-9]+[.)]|[-*+])[ \t]/ && line[j] !~ /^[ \t]+[^ \t]/) listed = 0
          }
          if (listed) {
            p = lo - 1
            while (p > 0 && line[p] == "") p--
            blo = p
            while (blo > 1 && line[blo - 1] != "") blo--
            for (j = blo; j <= p; j++) {
              if (tolower(line[j]) ~ mark) legal = 1
            }
          }
        }
        if (!legal) printf "%s:%d: %s\n", fname, i, line[i]
      }
    }
  ' "${file}"
}

# @function checker_census_offences
# Print every checker-path offence in <file>: a page that names a plan_check.py at all
# without naming the in-tree seed alongside it, plus every unmarked booted-path mention
# (checker_booted_offences). Empty output means the page is clean, so the caller has to
# know the page was readable before trusting it.
# Globals:
#   CHECKER_IN_TREE - the in-tree checker path every page has to name
# Arguments:
#   $1 - the file to read
# Outputs:
#   Offence lines on stdout, each carrying file:line
# Returns:
#   0 always
checker_census_offences() {
  local file="${1}"
  [[ -f "${file}" ]] || return 0
  if grep -qF -- 'plan_check.py' "${file}" && ! grep -qF -- "${CHECKER_IN_TREE}" "${file}"; then
    printf '%s:1: names a plan_check.py but never names %s, so the reader is left on the copy this workspace booted with\n' \
      "${file}" "${CHECKER_IN_TREE}"
  fi
  checker_booted_offences "${file}"
}

@test "checker path: every shipped page names the in-tree checker and marks the booted copy" {
  # Measured on this stack's own fleet run: twelve shipped sites told the reader to run
  # ~/.agents/skills/ez-micro-plan/scripts/plan_check.py -- the copy the workspace BOOTED
  # with, enforcing only the rules that existed at boot -- while the seed under test in the
  # same checkout had grown past it by more than a thousand lines. The tree now names
  # templates/common/ez-micro-plan.plan_check.py, and nothing but this census stops those
  # sites reverting one rewording at a time. A page is free to name the booted path while
  # it says which copy that is; a page that hands it over as the gate is the regression.
  local file rows offence scanned=0
  while IFS= read -r file; do
    [[ -n "${file}" ]] || continue
    fleet_source_ready "${file}" || return 1
    scanned=$((scanned + 1))
    rows="$(checker_census_offences "${file}")"
    if [[ -n "${rows}" ]]; then
      while IFS= read -r offence; do
        printf '%s\n' "${offence}" >&2
      done <<<"${rows}"
      echo "${file}: name ${CHECKER_IN_TREE} on some line of the page, and mark every mention of ${CHECKER_BOOTED} as the booted or fallback copy" >&2
      return 1
    fi
  done < <(checker_census_pages)
  (( scanned == 9 )) || {
    printf 'FAIL: the checker-path census read %s of 9 pages, so it would convict nothing\n' \
      "${scanned}" >&2
    return 1
  }
}

@test "checker path: a page handed back to the booted copy turns the census red" {
  # Nine greps over nine files read exactly like nine files nobody opened, so each page is
  # shown through the same scan twice on a scratch copy: the in-tree name replaced by the
  # booted path, then a bare booted-path command planted in its own paragraph. A page that
  # stays clean under either plant is a page the census above only pretends to read.
  local scratch file probe rows
  scratch="$(mktemp -d "${BATS_TEST_TMPDIR}/checker-census.XXXXXX")" || return 1
  while IFS= read -r file; do
    [[ -n "${file}" ]] || continue
    fleet_source_ready "${file}" || return 1
    probe="${scratch}/${file##*/}"
    cp "${file}" "${probe}" || return 1
    sed "s|${CHECKER_IN_TREE}|${CHECKER_BOOTED}|g" "${probe}" >"${probe}.swapped" || return 1
    mv "${probe}.swapped" "${probe}" || return 1
    grep -qF -- "${CHECKER_BOOTED}" "${probe}" || {
      printf 'the swap planted no booted path in the copy of %s, so the red below would prove nothing\n' \
        "${file}" >&2
      return 1
    }
    rows="$(checker_census_offences "${probe}")"
    [[ -n "${rows}" ]] || {
      printf 'a copy of %s stripped of %s and handed the booted path tripped no census row\n' \
        "${file}" "${CHECKER_IN_TREE}" >&2
      return 1
    }
    cp "${file}" "${probe}" || return 1
    printf '\n    python3 %s .grok/plans/slug/plan.md --ready\n' "${CHECKER_BOOTED}" >>"${probe}" || return 1
    rows="$(checker_booted_offences "${probe}")"
    [[ -n "${rows}" ]] || {
      printf 'a bare booted-path command appended to a copy of %s tripped no booted-path row\n' \
        "${file}" >&2
      return 1
    }
    printf '%s\n' "${rows}" | grep -qF -- "${CHECKER_BOOTED}" || {
      printf 'the row the plant in %s tripped does not carry the booted path it convicts\n' \
        "${file}" >&2
      return 1
    }
  done < <(checker_census_pages)
}

# The sweeper's peak is one store-wide figure: the session store keeps no parent link for
# a child beyond session_kind, so no reading of it can describe a single fan-out. Both
# pages used to claim the peak measured "any one fan-out session", which is the over-claim
# that sent a parent reading a fleet-wide digit as the width of its own wave.

# @function peak_scope_retired_rows
# Print one "<label><TAB><ERE>" row per claim about peak <p> that the store cannot
# support: each is the sweeper's figure described as measuring one fan-out session. The
# pages owe the store-wide reading instead, and no other needle in this suite reads that
# sentence, so it is pinned here.
# Globals:
#   None
# Arguments:
#   None
# Outputs:
#   One row per line, on stdout
# Returns:
#   0
peak_scope_retired_rows() {
  printf '%s\t%s\n' \
    'any one fan-out session' 'any[[:space:]]+one[[:space:]]+fan-out[[:space:]]+session' \
    'inside any one fan-out session' 'inside[[:space:]]+any[[:space:]]+one[[:space:]]+fan-out[[:space:]]+session' \
    'peak scoped to one fan-out session, any shape' 'one[[:space:]]+fan-out[[:space:]]+session'
}

# @function peak_scope_kept_rows
# Print one "<label><TAB><literal>" row per store-wide phrase the pages have to keep: the
# scope claim, the reason it is store-wide, and the sweeper's own grouping limit. Each is
# load-bearing, so the retired half above is not the only half with teeth.
# Globals:
#   None
# Arguments:
#   None
# Outputs:
#   One row per line, on stdout
# Returns:
#   0
peak_scope_kept_rows() {
  printf '%s\t%s\n' \
    'the store-wide scope' 'store-wide, not per-parent' \
    'the absent parent link' 'keeps no parent link for a child beyond `session_kind`' \
    'no grouping by spawner' 'sweeper groups no window by spawner'
}

# @function peak_scope_flat
# Print <file> flattened to one line with runs of space folded, so a sentence survives the
# hard wrap these pages are written at. The verdict is the output, so an unreadable file
# answers empty and the caller checks the file is there before trusting a clean run.
# Globals:
#   None
# Arguments:
#   $1 - the file to read
# Outputs:
#   The flattened page, on stdout
# Returns:
#   0
peak_scope_flat() {
  tr '\n' ' ' <"${1}" | tr -s ' '
}

# @function peak_scope_retired_offences
# Print one line per retired one-fan-out-session claim present in <file>, each carrying
# the row that caught it and a path:line where one exists. The claim runs across source
# lines in the wrapped page, so the flattened text is what is matched and a hit with no
# single-line match is still an offence, labelled as wrapped.
# Globals:
#   None
# Arguments:
#   $1 - the file to read
# Outputs:
#   Offence lines on stdout
# Returns:
#   0 always
peak_scope_retired_offences() {
  local file="${1}" flat row label ere hits
  [[ -f "${file}" ]] || return 0
  flat="$(peak_scope_flat "${file}")"
  while IFS= read -r row; do
    [[ -n "${row}" ]] || continue
    IFS=$'\t' read -r label ere <<<"${row}"
    if printf '%s' "${flat}" | grep -qiE -- "${ere}"; then
      hits="$(grep -niE -- "${ere}" "${file}" 2>/dev/null | head -3 || true)"
      if [[ -n "${hits}" ]]; then
        while IFS= read -r hit; do
          printf '%s:%s: %s\n' "${file}" "${hit%%:*}" "${label}"
        done <<<"${hits}"
      else
        printf '%s: %s (wrapped across source lines)\n' "${file}" "${label}"
      fi
    fi
  done <<<"$(peak_scope_retired_rows)"
}

# @function peak_scope_kept_offences
# Print one line per store-wide phrase missing from <file>, each carrying the row that
# looked for it.
# Globals:
#   None
# Arguments:
#   $1 - the file to read
# Outputs:
#   Offence lines on stdout
# Returns:
#   0 always
peak_scope_kept_offences() {
  local file="${1}" flat row label literal
  [[ -f "${file}" ]] || return 0
  flat="$(peak_scope_flat "${file}")"
  while IFS= read -r row; do
    [[ -n "${row}" ]] || continue
    IFS=$'\t' read -r label literal <<<"${row}"
    [[ "${flat}" == *"${literal}"* ]] || printf '%s: %s: dropped "%s"\n' "${file}" "${label}" "${literal}"
  done <<<"$(peak_scope_kept_rows)"
}

@test "peak scope: every page keeps peak store-wide and never scope it to one fan-out" {
  # `peak <p> of <slots>` is the largest number of recorded child sessions live at one
  # instant across everything the sweep read. The store holds no parent link for a child
  # beyond session_kind, so a sentence that reads that digit as the width of one
  # fan-out session states something no stored field can answer -- and it is the sentence
  # that sent a parent comparing its own wave against a fleet-wide peak. Only the two
  # pages that teach the line are scanned, because only they carry it.
  local file rows scanned=0
  for file in "${PEAK_SCOPE_DOCS[@]}"; do
    fleet_source_ready "${file}" || return 1
    scanned=$((scanned + 1))
    rows="$(peak_scope_retired_offences "${file}")"
    if [[ -n "${rows}" ]]; then
      printf '%s\n' "${rows}" >&2
      echo "${file}: peak <p> is store-wide; the store keeps no parent link for a child beyond session_kind, so do not describe it as one fan-out session's width" >&2
      return 1
    fi
    rows="$(peak_scope_kept_offences "${file}")"
    if [[ -n "${rows}" ]]; then
      printf '%s\n' "${rows}" >&2
      echo "${file}: the store-wide reading of peak <p> has to stay in the page that teaches the line" >&2
      return 1
    fi
  done
  # The floor is the list itself: a page the loop skipped is a page this pin never read, so
  # a hand-added page that never reached the scan would leave the count short and the verdict
  # empty. Deriving it here is what lets setup() gain a third or fourth page without a second
  # edit in the loop's tail.
  (( scanned == ${#PEAK_SCOPE_DOCS[@]} )) || {
    printf 'FAIL: the peak-scope pin read %s of %s pages, so it would convict nothing\n' \
      "${scanned}" "${#PEAK_SCOPE_DOCS[@]}" >&2
    return 1
  }
}

@test "peak scope: replanting the one-session claim, or dropping the store-wide one, turns the pin red" {
  # Two greps over a hand-named page list read exactly like pages nobody opened, so each is
  # shown through both halves of the scan on a scratch copy: green first, then the store-wide
  # clause replaced by the retired claim, then the claim alone deleted. A copy that stays
  # clean under either patch is a pin that pins nothing.
  local scratch file probe flat before retired_literal
  scratch="$(mktemp -d "${BATS_TEST_TMPDIR}/peak-scope.XXXXXX")" || return 1
  retired_literal='store-wide, not per-parent'
  for file in "${PEAK_SCOPE_DOCS[@]}"; do
    fleet_source_ready "${file}" || return 1
    probe="${scratch}/${file##*/}"
    cp "${file}" "${probe}" || return 1
    flat="$(peak_scope_flat "${probe}")"
    [[ "${flat}" == *"${retired_literal}"* ]] || {
      printf 'the copy of %s read red before anything was planted, so the red below would prove nothing\n' \
        "${file}" >&2
      return 1
    }
    # Plant the retired claim by replacing the store-wide clause with it: the same patch
    # reopens both gaps at once, so each half is shown on its own copy.
    before="${probe}.claim"
    printf '%s\n' "${flat//${retired_literal}/measured inside any one fan-out session}" >"${before}" || return 1
    [[ -n "$(peak_scope_retired_offences "${before}")" ]] || {
      printf 'a copy of %s that reads peak as measured inside any one fan-out session tripped no retired row\n' \
        "${file}" >&2
      return 1
    }
    [[ -n "$(peak_scope_kept_offences "${before}")" ]] || {
      printf 'a copy of %s stripped of "%s" tripped no kept row, so the store-wide clause is pinned in name only\n' \
        "${file}" "${retired_literal}" >&2
      return 1
    }
    # And the deletion side: a page that simply loses the sentence has to fail the kept
    # half even with no retired claim planted.
    before="${probe}.dropped"
    printf '%s\n' "${flat//${retired_literal}/}" >"${before}" || return 1
    [[ "${flat}" != "$(peak_scope_flat "${before}")" ]] || {
      printf 'the strip matched nothing in the copy of %s, so the clause is not the literal above\n' \
        "${file}" >&2
      return 1
    }
    [[ -z "$(peak_scope_retired_offences "${before}")" ]] || {
      printf 'the plain deletion copy of %s tripped a retired row, so the retired half fires on something other than the claim\n' \
        "${file}" >&2
      return 1
    }
    [[ -n "$(peak_scope_kept_offences "${before}")" ]] || {
      printf 'a copy of %s with "%s" deleted tripped no kept row\n' "${file}" "${retired_literal}" >&2
      return 1
    }
  done
}
