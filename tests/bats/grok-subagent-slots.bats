#!/usr/bin/env bats
#
# ## grok-subagent-slots.bats - hermetic coverage for the fan-out seam
#
# Three things decide whether a fan-out on this stack is parallel at all, and all
# three are text in a template someone can edit: every subagent type a session can
# spawn has to ride a lane, each role on the alias that suits the work (a named type
# with no entry inherits the parent's model, which is how a swarm wave ends up
# queued behind one box anyway), the width has to be grok_subagent_max_concurrent's
# own shipped 15 on every lane rather than follow the default lane, the operator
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
  FANOUT_DOCS=("${REPO_ROOT}/README.md"
    "${REPO_ROOT}/docs/coder-templates.md"
    "${REPO_ROOT}/docs/grok-build-and-agents.md"
    "${REPO_ROOT}/docs/litellm-routing.md"
    "${REPO_ROOT}/docs/config-updates.md")
  local file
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
  local file pair
  for file in "${CONFIG_TWINS[@]}"; do
    pair="$(sed -n '/^\[subagents\]/,/^\[mcp_servers\./p' "${file}" \
      | grep -E '^(# fleet-width:|max_concurrent =)' || true)"
    assert_eq "${file} fleet-width echo" \
      $'# fleet-width: ${grok_subagent_fleet_width}\nmax_concurrent = ${grok_subagent_max_concurrent}' \
      "${pair}"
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
  local left right
  left="$(subagents_block "${CONFIG_TWINS[0]}")"
  right="$(subagents_block "${CONFIG_TWINS[1]}")"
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

@test "subagent width: both coder.tf twins ship their own 15 and validate the override" {
  local file block
  for file in "${CODER_TWINS[@]}"; do
    # Assert inside the variable block: grok_swarm_width carries the identical
    # default     = 15 line two blocks above, so a file-wide grep cannot tell the
    # two apart and passes even when the width variable ships nothing.
    block="$(awk '/^variable "grok_subagent_max_concurrent" \{/,/^\}/' "${file}")"
    [[ -n "${block}" ]] || {
      echo "${file} has no grok_subagent_max_concurrent variable, so the width is a literal" >&2
      return 1
    }
    # 15 outright, not null: the width is this variable's own number on every lane.
    # A null default tied it to grok_swarm_width, so an operator who shrank the
    # fleet's ceiling also narrowed every queue beside it.
    [[ "${block}" == *'default     = 15'* ]] || {
      echo "${file} does not ship the width as the variable's own 15" >&2
      return 1
    }
    # The == null arm is the explicit-null opt-in: it is what makes passing null
    # legal, which is the one case that hands the width to grok_swarm_width. The
    # rest of the condition is the 1..32 bound on every explicit value.
    run grep -F 'var.grok_subagent_max_concurrent == null ||' "${file}"
    [ "${status}" -eq 0 ] || {
      echo "${file} lost the == null validation arm, so an explicit null cannot take the fleet ceiling" >&2
      return 1
    }
    # The lane variable has to name all three types, or the description is the
    # only place a reader learns the writers ride it too.
    run grep -F 'general-purpose, explore, plan' "${file}"
    [ "${status}" -eq 0 ]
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
  # carries two other default     = "agent" lines (grok_default_model,
  # grok_plan_lane) that a file-wide grep cannot tell apart from this one.
  #
  # Pin those two neighbours in the same pass. A blanket flip to agent-swarm would take
  # the session model and the planner with it, and only this test can see that it did:
  # the session model decides which lane the parent conversation runs on, and the planner
  # stays pinned on purpose because one planner steers every wave after it.
  local file block
  for file in "${CODER_TWINS[@]}"; do
    block="$(awk '/^variable "grok_subagents_lane" \{/,/^\}/' "${file}")"
    [[ "${block}" == *'default     = "agent-swarm"'* ]] || {
      echo "${file} does not default grok_subagents_lane to agent-swarm" >&2
      return 1
    }
    block="$(awk '/^variable "grok_default_model" \{/,/^\}/' "${file}")"
    [[ "${block}" == *'default     = "agent"'* ]] || {
      echo "${file} does not default grok_default_model to agent" >&2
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
  # The shipped 15 comes from the variable itself; this map passes it through on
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
    [[ "${block}" == *'default     = 15'* ]] || {
      echo "${file} does not default grok_swarm_width to the fleet's 15 streams" >&2
      return 1
    }
    [[ "${block}" == *'var.grok_swarm_width >= 1 && var.grok_swarm_width <= 32'* ]] || {
      echo "${file} renders grok_swarm_width without validating the count" >&2
      return 1
    }
  done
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
  # The width stays an overridable variable, and its own default is the shipped 15:
  # not a lane-conditional 4, and not GROK_SWARM_WIDTH, which a contributor home
  # could shrink alone. A home that sized itself at one box could not run the swarm
  # a session there can name on any spawn.
  run grep -F 'GROK_SUBAGENT_MAX_CONCURRENT:-15' "${seed}"
  [ "${status}" -eq 0 ] || {
    echo "seed-dev-env.sh no longer defaults a contributor home to the variable's own 15" >&2
    return 1
  }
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
    'holds a spawner to shipping nothing'; do
    run grep -F -- "${phrase}" "${RULEBOOK}"
    [ "${status}" -eq 0 ] || {
      echo "the seed dropped: ${phrase}" >&2
      return 1
    }
  done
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
  # one. main.tf has rendered the variable's own 15 on every lane since, but four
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
    '15 on the unpinned.{0,40}lane'
    '15 : 4'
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
# waves a 15-wide plan through while the template renders 4 is invisible from inside
# a workspace -- the operator just gets a fleet that queues. The product is never
# repeated here: the fleet's width is derived the way //scripts:subagent-check
# derives it, from the boxes the agent-swarm alias spreads over and the PARALLEL
# each box serves, so a fifth literal 15 in this file is itself a finding rather
# than the thing the assertions lean on.

# fleet_source_ready <file> - a payload missing from the runfiles is a failure here,
# not a skip: the agreement below reads the same when nothing was ever read.
fleet_source_ready() {
  [ -f "${1}" ] || {
    echo "${1} is not in the runfiles: add its filegroup to this suite's _SUITE_PAYLOAD entry" >&2
    return 1
  }
}

# fleet_stream_count <litellm-config> <subagent-check> - print the fleet's own width:
# the deployments the agent-swarm alias places a fan-out over, times the PARALLEL one
# box serves. Non-zero when either factor is missing, so a comparison that multiplied
# by nothing cannot report agreement.
fleet_stream_count() {
  local boxes parallel
  boxes="$(grep -c '^[[:space:]]*id: agent-swarm-spark-' "${1}" || true)"
  parallel="$(sed -n 's/^DEFAULT_PARALLEL=\([1-9][0-9]*\)$/\1/p' "${2}")"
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

# seed_fleet_default <file> - the seed's own fallback for the `# fleet-width:` echo.
seed_fleet_default() {
  sed -n 's/^[[:space:]]*fleet_width="\${GROK_SWARM_WIDTH:-\([1-9][0-9]*\)}"$/\1/p' "${1}"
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
  local checker litellm subagent_check file derived
  checker="${REPO_ROOT}/templates/common/ez-micro-plan.plan_check.py"
  litellm="${REPO_ROOT}/litellm/config.yaml"
  subagent_check="${REPO_ROOT}/scripts/subagent-check.sh"
  fleet_source_ready "${checker}" || return 1
  fleet_source_ready "${litellm}" || return 1
  fleet_source_ready "${subagent_check}" || return 1
  derived="$(fleet_stream_count "${litellm}" "${subagent_check}")" || {
    echo "cannot derive the fleet width from ${litellm} and ${subagent_check}" >&2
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
  # The seed renders the same config a coder.tf render does, so its fallback is a
  # fifth place the ceiling can quietly move: a contributor home whose echo says 15
  # while the template moved on diagnoses nothing.
  local seed litellm subagent_check derived
  seed="${REPO_ROOT}/scripts/seed-dev-env.sh"
  litellm="${REPO_ROOT}/litellm/config.yaml"
  subagent_check="${REPO_ROOT}/scripts/subagent-check.sh"
  fleet_source_ready "${seed}" || return 1
  fleet_source_ready "${litellm}" || return 1
  fleet_source_ready "${subagent_check}" || return 1
  derived="$(fleet_stream_count "${litellm}" "${subagent_check}")" || {
    echo "cannot derive the fleet width from ${litellm} and ${subagent_check}" >&2
    return 1
  }
  require_fleet_width 'GROK_SWARM_WIDTH fallback' "${seed}" \
    "$(seed_fleet_default "${seed}")" "${derived}" || return 1
}

@test "fleet width: a perturbed copy turns the agreement red" {
  # The two tests above pass as happily on a grep that matched nothing as on a real
  # agreement, so the gate shows its teeth here on scratch copies of the very same
  # sources, through the very same readers. Each copy has to read green before it is
  # moved, or the red would only prove the fixture was broken; and each moved value
  # is derived plus one, so no fourth copy of the number is written down to break.
  local scratch checker tf seed litellm subagent_check derived off
  scratch="$(make_scratch)"
  checker="${scratch}/plan_check.py"
  tf="${scratch}/coder.tf"
  seed="${scratch}/seed-dev-env.sh"
  litellm="${REPO_ROOT}/litellm/config.yaml"
  subagent_check="${REPO_ROOT}/scripts/subagent-check.sh"
  fleet_source_ready "${litellm}" || return 1
  fleet_source_ready "${subagent_check}" || return 1
  cp "${REPO_ROOT}/templates/common/ez-micro-plan.plan_check.py" "${checker}" || return 1
  cp "${CODER_TWINS[0]}" "${tf}" || return 1
  cp "${REPO_ROOT}/scripts/seed-dev-env.sh" "${seed}" || return 1
  derived="$(fleet_stream_count "${litellm}" "${subagent_check}")" || {
    echo "cannot derive the fleet width from ${litellm} and ${subagent_check}" >&2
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

  sed -i 's/GROK_SWARM_WIDTH:-[1-9][0-9]*/GROK_SWARM_WIDTH:-'"${off}"'/' "${seed}"
  if require_fleet_width 'GROK_SWARM_WIDTH fallback' "${seed}" \
    "$(seed_fleet_default "${seed}")" "${derived}"; then
    echo "moving the seed's fleet fallback to ${off} still read as agreement" >&2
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

# seed_slots_default <file> - the seeder's shipped width, read off the assignment rather
# than off the note beside it: the note is prose and the assignment is what reaches the
# rendered config. The ${...} form is what separates this line from the fallback
# re-assignment below it, which carries the bare number.
seed_slots_default() {
  sed -n 's/^[[:space:]]*slots="\${GROK_SUBAGENT_MAX_CONCURRENT:-\([1-9][0-9]*\)}"$/\1/p' "${1}"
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
  # held to it, so a third 15 in this suite would itself be the drift this gate exists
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
  # the readers show their teeth here on scratch copies of the very same two files,
  # through the very same readers. Each copy has to read green before it is moved, or the
  # red would only prove the fixture was broken; and the moved value is derived plus one,
  # so no copy of the number is written down here to break.
  local scratch seed checker shipped off
  scratch="$(make_scratch)"
  seed="${scratch}/seed-dev-env.sh"
  checker="${scratch}/plan_check.py"
  fleet_source_ready "${REPO_ROOT}/scripts/seed-dev-env.sh" || return 1
  fleet_source_ready "${REPO_ROOT}/templates/common/ez-micro-plan.plan_check.py" || return 1
  cp "${REPO_ROOT}/scripts/seed-dev-env.sh" "${seed}" || return 1
  cp "${REPO_ROOT}/templates/common/ez-micro-plan.plan_check.py" "${checker}" || return 1
  shipped="$(seed_slots_default "${seed}")"
  [[ "${shipped}" =~ ^[1-9][0-9]*$ ]] || {
    echo "cannot derive the shipped session width from ${seed}" >&2
    return 1
  }
  off=$((shipped + 1))

  require_session_width 'SLOTS_DEFAULT' "${checker}" \
    "$(checker_slots_default "${checker}")" "${shipped}" || return 1

  # Each move is confirmed through the reader before it is trusted to bite: a sed that
  # matched nothing would leave the copy green and the comparison green, which the test
  # would read as the reader having no teeth.
  sed -i 's/GROK_SUBAGENT_MAX_CONCURRENT:-[1-9][0-9]*/GROK_SUBAGENT_MAX_CONCURRENT:-'"${off}"'/' "${seed}"
  [[ "$(seed_slots_default "${seed}")" == "${off}" ]] || {
    echo "the seed copy still reads its shipped width as something other than ${off}" >&2
    return 1
  }
  if require_session_width 'SLOTS_DEFAULT' "${checker}" \
    "$(checker_slots_default "${checker}")" "$(seed_slots_default "${seed}")"; then
    echo "moving the seed's shipped width to ${off} still read as agreement" >&2
    return 1
  fi

  # Moved back to the seed's figure and the checker moved instead: the same comparison
  # has to fail from either side, or one of the two readers is reading nothing.
  cp "${REPO_ROOT}/scripts/seed-dev-env.sh" "${seed}" || return 1
  require_session_width 'SLOTS_DEFAULT' "${checker}" \
    "$(checker_slots_default "${checker}")" "$(seed_slots_default "${seed}")" || return 1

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
