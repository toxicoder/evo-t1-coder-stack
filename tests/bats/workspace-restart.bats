#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## workspace-restart.bats - the workspace container comes back with the daemon.
#
# The stack host rebooted unattended and `docker ps -a` afterwards read as a split
# boot: every coder-*-dind-sidecar was Up (healthy) and every coder-<owner>-<name>
# workspace was Exited (255) - five of them, dead until the operator started each
# container by hand. Nothing in the gate noticed, because nothing in the gate had
# ever opened those two lines of the twins.
#
# The cause is one missing argument. The DinD sidecar resource in both twins declares
# restart = "unless-stopped"; resource "docker_container" "workspace" declared nothing,
# and Docker's default for a container that says nothing is "no", so the daemon came
# back, pulled the sidecar with it, and left the workspace sitting on the disk. The
# asymmetry is also why this reads as a Coder bug rather than a stack bug: Coder's own
# stop reaches count = 0 and destroys the container, which no restart policy can
# resurrect, so unless-stopped costs nothing on the paths Coder controls and buys the
# whole reboot case on the one path it does not - the daemon and the host.
#
# Every assertion below reads the resource block, never the file. restart =
# "unless-stopped" already sits in this same main.tf for the sidecar, so a file-wide
# grep passes with the workspace block empty - the exact hole this suite exists to
# close, and the case that mutates a scratch copy is what proves the block range, and
# not the grep, is doing the work.
#
# Usage: bazelisk test //tests:bats_workspace_restart_test   (from any cwd)
# Safety: no network, no docker, no daemon. The only files read are the two twins'
#         main.tf, and every mutated copy lands under BATS_TEST_TMPDIR.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  local twin
  for twin in workspace devcontainer; do
    [[ -f ${REPO_ROOT}/templates/${twin}/main.tf ]] ||
      skip "templates/${twin}/main.tf is not in the tree"
  done
}

# twin_tf <twin> - print the twin's main.tf, the only file this suite reads.
twin_tf() {
  local tf="${REPO_ROOT}/templates/$1/main.tf"
  [[ -f ${tf} ]] || { printf 'no main.tf for twin %s\n' "$1" >&2; return 1; }
  printf '%s\n' "${tf}"
}

# container_block <twin> <resource> [<file>] - print one docker_container resource of
# that twin, from its opening line to the first brace at column 0. The range is the
# whole point: the sidecar resource of the same file already carries the policy this
# suite pins, so an assertion over the file cannot tell a pinned workspace from an
# unpinned one. The optional <file> points the same extractor at a scratch copy, which
# is how the mutation case proves the range is what does the work.
container_block() {
  local twin="$1" res="$2" tf="${3:-}"
  [[ -n ${tf} ]] || { tf="$(twin_tf "${twin}")" || return 1; }
  sed -n "/^resource \"docker_container\" \"${res}\" {/,/^}/p" "${tf}"
}

# container_block_count <twin> <resource> [<file>] - how often that resource is
# declared, so a range that matched nothing and a twin that grew a second resource of
# the same name are both visible to the cases rather than silently averaged.
container_block_count() {
  local twin="$1" res="$2" tf="${3:-}"
  [[ -n ${tf} ]] || { tf="$(twin_tf "${twin}")" || return 1; }
  grep -c "^resource \"docker_container\" \"${res}\" {" "${tf}" || true
}

# block_policy <block> - print the restart policy one resource block declares, or
# nothing when it declares none. A bare quoted string is the only accepted shape: an
# argument that reads from a variable is not the policy the reboot evidence names, so
# it answers here the same as no argument at all.
block_policy() {
  local block="$1"
  sed -nE 's/^[[:space:]]*restart[[:space:]]*=[[:space:]]*"([^"]*)"[[:space:]]*$/\1/p' <<<"${block}"
}

# block_restart_lines <block> - print every restart assignment in a block, in any
# shape, so a duplicated or half-edited argument is counted instead of trusted.
block_restart_lines() {
  local block="$1"
  grep -E '^[[:space:]]*restart[[:space:]]*=' <<<"${block}" || true
}

# strip_workspace_restart <twin> <dest> - copy the twin's main.tf and delete the
# restart argument from the workspace resource only. The sidecar keeps its own, so the
# mutated file still answers a file-wide grep for the policy with exactly the line a
# suite that grepped the file would have settled for.
strip_workspace_restart() {
  local twin="$1" dest="$2" tf
  tf="$(twin_tf "${twin}")" || return 1
  sed '/^resource "docker_container" "workspace" {/,/^}/ {/^[[:space:]]*restart[[:space:]]*=/d}' \
    "${tf}" >"${dest}"
}

@test "twins: the workspace container block itself carries restart = \"unless-stopped\"" {
  # The anchor lines are read first because they are what makes this an assertion about
  # the workspace container and not about whatever block the range happened to land on:
  # the sidecar names itself from a local and sets no hostname at all.
  local twin block policy
  for twin in workspace devcontainer; do
    [ "$(container_block_count "${twin}" workspace)" -eq 1 ] ||
      fail "templates/${twin}/main.tf does not declare exactly one docker_container \"workspace\""
    block="$(container_block "${twin}" workspace)"
    [[ -n ${block} ]] ||
      fail "templates/${twin}/main.tf: the range found no docker_container \"workspace\" block to read"
    [[ ${block} == *'hostname = data.coder_workspace.me.name'* ]] ||
      fail "templates/${twin}: the extracted docker_container \"workspace\" block carries no hostname line, so it is not the container that hosts the workspace"
    policy="$(block_policy "${block}")"
    [ "${policy}" = "unless-stopped" ] ||
      fail "templates/${twin}: docker_container \"workspace\" declares restart=${policy:-<nothing>}; Docker's own default is no, so a daemon or host reboot leaves it Exited (255) while its sidecar comes back healthy"
  done
}

@test "twins: the workspace block declares restart exactly once" {
  # HCL keeps the last of two same-named arguments, so a block that grew a second
  # restart under a later comment would plan to the one nobody meant.
  local twin lines count
  for twin in workspace devcontainer; do
    lines="$(block_restart_lines "$(container_block "${twin}" workspace)")"
    count="$(printf '%s\n' "${lines}" | sed '/^[[:space:]]*$/d' | wc -l | tr -d ' ')"
    [ "${count}" -eq 1 ] ||
      fail "templates/${twin}: docker_container \"workspace\" declares restart ${count} times, not once: $(printf '%s' "${lines}" | tr '\n' '|')"
  done
}

@test "twins: the workspace and its sidecar agree on one policy, so a reboot cannot boot half the pair" {
  # The measured boot was exactly this pair disagreeing: the sidecar Up (healthy), the
  # workspace Exited (255). Pinning the workspace to the literal string alone would let
  # the sidecar drift to a different policy and reproduce the same split boot from the
  # other side, so the two blocks are pinned against each other as well as against the
  # value the evidence names.
  local twin ws side
  for twin in workspace devcontainer; do
    ws="$(block_policy "$(container_block "${twin}" workspace)")"
    side="$(block_policy "$(container_block "${twin}" dind)")"
    [ -n "${side}" ] ||
      fail "templates/${twin}: docker_container \"dind\" no longer declares a restart policy, so there is nothing for the workspace to agree with"
    [ "${ws}" = "${side}" ] ||
      fail "templates/${twin}: docker_container \"workspace\" says restart=${ws:-<nothing>} and its sidecar says ${side}; that is the split-brain boot - the daemon returns with the sidecar and the editor stays down"
    [ "${ws}" = "unless-stopped" ] ||
      fail "templates/${twin}: neither the workspace nor the sidecar carries unless-stopped (workspace=${ws:-<nothing>} sidecar=${side}); a plain restart policy that a stopped workspace cannot outlive is what Coder's count = 0 still gives, so this pair has to ride the sidecar's value"
  done
}

@test "extractor: a workspace block stripped of restart reads as absent although the file still answers a grep" {
  # The trap this suite was written for. The sidecar carries restart = "unless-stopped"
  # in the same main.tf, so a suite that grepped the file called the shipped twin green
  # right up to the reboot. Here the same file, mutated under BATS_TEST_TMPDIR, has to
  # read as absent through the block extractor - and the mutation has to stay surgical,
  # or the case proves nothing beyond itself.
  local twin tf mut ws side
  for twin in workspace devcontainer; do
    tf="$(twin_tf "${twin}")"
    mut="${BATS_TEST_TMPDIR}/${twin}-no-workspace-restart.tf"
    strip_workspace_restart "${twin}" "${mut}"
    if cmp -s "${tf}" "${mut}"; then
      fail "the scratch mutation of templates/${twin}/main.tf deleted nothing; the range is not reaching the restart argument it claims to strip"
    fi
    grep -qE '^[[:space:]]*restart[[:space:]]*=[[:space:]]*"unless-stopped"$' "${mut}" ||
      fail "templates/${twin}: the mutated copy lost the sidecar's policy too; a mutation that strips both proves nothing about the workspace block"
    ws="$(block_policy "$(container_block "${twin}" workspace "${mut}")")"
    [ -z "${ws}" ] ||
      fail "templates/${twin}: the extractor still read restart=${ws} out of a workspace block whose restart line this case deleted; the range is not scoped to the resource"
    side="$(block_policy "$(container_block "${twin}" dind "${mut}")")"
    [ "${side}" = "unless-stopped" ] ||
      fail "templates/${twin}: the sidecar block lost its policy in the copy, so the comparison this case makes is not the one the shipped file makes"
    [ "${ws}" != "${side}" ] ||
      fail "templates/${twin}: the agreement check still passes with the workspace argument deleted, so it would not catch the regression it is here for"
  done
}

@test "shipped files: each pin reads its own twin's main.tf, and the anchors tell the two containers apart" {
  # Two guards on the extractor itself. The path: a suite that drifted onto a fixture,
  # or onto the other twin's copy, would pin bytes nobody ships. The anchor: the sidecar
  # is the block that carried this policy before the workspace ever did, so if the anchor
  # matched it too, every case above would stay green against a twin whose workspace
  # block says nothing.
  local twin tf ws side
  for twin in workspace devcontainer; do
    tf="$(twin_tf "${twin}")" || fail "templates/${twin}/main.tf is not in the tree"
    [[ ${tf} == "${REPO_ROOT}/templates/${twin}/main.tf" ]] ||
      fail "the ${twin} pin read ${tf}, not the twin's own shipped main.tf"
    [[ -s ${tf} ]] || fail "${tf} is empty"
    ws="$(container_block "${twin}" workspace)"
    side="$(container_block "${twin}" dind)"
    [ "$(container_block_count "${twin}" dind)" -eq 1 ] ||
      fail "templates/${twin}/main.tf does not declare exactly one docker_container \"dind\" to compare against"
    [[ -n ${side} ]] ||
      fail "templates/${twin}: the range found no docker_container \"dind\" block to compare against"
    [ "${ws}" != "${side}" ] ||
      fail "templates/${twin}: the two ranges handed back the same block, so nothing here compares the workspace to its sidecar"
    [[ ${ws} == *'hostname = data.coder_workspace.me.name'* ]] ||
      fail "templates/${twin}: the workspace block no longer carries the anchor the pins read"
    [[ ${side} != *'hostname = data.coder_workspace.me.name'* ]] ||
      fail "templates/${twin}: the sidecar block now carries the workspace anchor, so a pin that read the wrong block would not notice"
  done
}
