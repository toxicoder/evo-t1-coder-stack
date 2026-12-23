#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## workspace-memory.bats - the create form's two memory fields reach the container.
#
# Two fields cap and reserve a workspace container's RAM, and each one lands in three
# places per twin: a variable in coder.tf that seeds the default, a coder_parameter in
# main.tf that renders the form field, and an argument on docker_container.workspace that
# reads it. A link missing from the middle is silent in every direction - a variable with
# no parameter behind it renders no field at all, a parameter nobody reads caps nothing,
# and a container argument that drops the GiB -> MiB multiplier caps the workspace at a
# third of a megabyte instead of 32 GiB, because the docker provider takes MiB and
# multiplies by 1024 * 1024 on its way to the Docker API. That * 1024 is the whole
# conversion and the one figure here that must not be improvised.
#
# Every assertion below reads a block, never the file. Each main.tf holds two
# docker_container resources, and the two coder_parameter blocks that name these fields
# live in the same file the container lives in, so a file-wide grep stays green for a twin
# whose container never reads them - which is the whole defect. The case that mutates a
# scratch copy is what proves the block ranges, and not the greps, are doing the work.
#
# Usage: bazelisk test //tests:bats_workspace_memory_test   (from any cwd)
# Safety: no network, no docker, no terraform, no daemon. The only files read are the two
#         twins' main.tf and coder.tf; every mutated copy lands under BATS_TEST_TMPDIR.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  local twin f
  for twin in workspace devcontainer; do
    for f in main.tf coder.tf; do
      [[ -f "${REPO_ROOT}/templates/${twin}/${f}" ]] ||
        skip "templates/${twin}/${f} is not in the tree"
    done
  done
}

# twin_file <twin> <file> - print one template payload's path, the only files this suite
# opens.
twin_file() {
  printf '%s\n' "${REPO_ROOT}/templates/$1/$2"
}

# memory_fields - one line per memory field: name, create-form order, validation minimum,
# and the variable default it seeds. The cap is order 12 with a 1 GiB floor and a 32 GiB
# default; the reservation is order 13, may be 0 because 0 dedicates nothing, and defaults
# to 0. Both top out at 256, which the cases assert rather than this list.
memory_fields() {
  printf '%s\n' \
    "workspace_memory_gib 12 1 32" \
    "workspace_memory_reservation_gib 13 0 0"
}

# block <header-ere> <file> - print the block whose header line matches <header-ere>, up
# to the first brace at column 0. The header is matched in the file's own words rather
# than constructed, and a nested validation block closes at an indent, so the range ends
# on the outer brace and not the first one it meets.
block() {
  awk -v hdr="$1" '
    !f && $0 ~ hdr { f = 1 }
    f { print }
    f && /^\}[[:space:]]*$/ { exit }
  ' "$2"
}

# container_block <twin> <resource> [<file>] - print one docker_container resource of that
# twin, opening line to the first brace at column 0. The range is the whole point: the
# dind sidecar is the other resource of the same file, so an assertion over the file
# cannot tell a wired workspace from an unwired one. The optional <file> points the same
# extractor at a scratch copy, which is how the mutation case proves the range does the
# work and not a grep.
container_block() {
  local twin="$1" res="$2" tf="${3:-}"
  [[ -n ${tf} ]] || tf="$(twin_file "${twin}" main.tf)"
  sed -n "/^resource \"docker_container\" \"${res}\" {/,/^}/p" "${tf}"
}

# resource_count <twin> <resource> [<file>] - how often that resource is declared, so a
# range that matched nothing and a twin that grew a second resource of the same name are
# both visible to the cases instead of silently averaged.
resource_count() {
  local twin="$1" res="$2" tf="${3:-}"
  [[ -n ${tf} ]] || tf="$(twin_file "${twin}" main.tf)"
  grep -c "^resource \"docker_container\" \"${res}\" {" "${tf}" || true
}

# hcl_count <header-ere> <file> - how often a block header matches, for the same reason.
hcl_count() {
  grep -cE "$1" "$2" || true
}

# attr <block> <key> - print what <block> assigns to <key>, every assignment, and nothing
# when it assigns none.
attr() {
  sed -nE "s/^[[:space:]]*$2[[:space:]]*=[[:space:]]*(.*)\$/\1/p" <<<"$1"
}

# attr_count <block> <key> - how many lines <block> assigns to <key>, so a duplicated or
# half-edited argument is counted rather than its first line trusted. HCL keeps the last
# of two same-named arguments, which is the one nobody meant.
attr_count() {
  grep -cE "^[[:space:]]*$2[[:space:]]*=" <<<"$1" || true
}

# nested <block> <name> - print one nested block named <name> inside <block>, header line
# and closing brace included.
nested() {
  sed -n "/^[[:space:]]*$2[[:space:]]*{/,/^[[:space:]]*}[[:space:]]*$/p" <<<"$1"
}

# squeezed <text> - collapse every run of whitespace to one space and trim both ends, so
# an assertion compares the expression and not the alignment padding around `=`.
squeezed() {
  sed -E 's/[[:space:]]+/ /g; s/^ //; s/ $//' <<<"$1"
}

# require_attr <block> <key> <expected> <label> - fail naming <label> unless <block>
# assigns <key> exactly once and the squeezed value is <expected>.
require_attr() {
  local count got
  count="$(attr_count "$1" "$2")"
  got="$(squeezed "$(attr "$1" "$2")")"
  if [ "${count}" -ne 1 ] || [ "${got}" != "$3" ]; then
    printf 'FAIL: %s: assigned %s time(s) the value %s; expected once, the value %s\n' \
      "$4" "${count:-0}" "${got:-<nothing>}" "$3" >&2
    return 1
  fi
}

# require_in <label> <ere> <text> - fail naming <label> when <text> holds no line matching
# <ere>.
require_in() {
  if ! printf '%s\n' "$3" | grep -Eq -- "$2"; then
    printf 'FAIL: %s: no line matches /%s/\n' "$1" "$2" >&2
    return 1
  fi
}

# strip_container_memory <twin> <dest> - copy the twin's main.tf and delete both memory
# arguments from the workspace resource only. The two coder_parameter blocks that name the
# fields sit earlier in the same file and stay untouched, so the mutated copy still answers
# a file-wide grep for the form with everything a suite that grepped the file would have
# settled for.
strip_container_memory() {
  local twin="$1" dest="$2" tf
  tf="$(twin_file "${twin}" main.tf)"
  sed -e '/^resource "docker_container" "workspace" {/,/^}/ {
    /^[[:space:]]*memory[[:space:]]*=/d
    /^[[:space:]]*memory_reservation[[:space:]]*=/d
  }' "${tf}" >"${dest}"
}

@test "twins: both memory fields reach the create form as mutable number parameters" {
  # coder_parameter.value is a String in the provider schema, so the default reaches the
  # variable through tostring() and the container reads it back through tonumber().
  local twin mf name order low seeded body count
  for twin in workspace devcontainer; do
    mf="$(twin_file "${twin}" main.tf)"
    while read -r name order low seeded; do
      count="$(hcl_count "^data \"coder_parameter\" \"${name}\"" "${mf}")"
      [ "${count}" -eq 1 ] ||
        fail "templates/${twin}/main.tf declares coder_parameter ${name} ${count} times, not once"
      body="$(block "^data \"coder_parameter\" \"${name}\"" "${mf}")"
      require_attr "${body}" type '"number"' "${twin}: ${name} type" || return 1
      require_attr "${body}" form_type '"input"' "${twin}: ${name} form_type" || return 1
      require_attr "${body}" mutable 'true' "${twin}: ${name} mutable" || return 1
      require_attr "${body}" default "tostring(var.${name})" "${twin}: ${name} default" || return 1
      require_attr "${body}" order "${order}" "${twin}: ${name} order" || return 1
    done <<<"$(memory_fields)"
  done
}

@test "twins: each memory parameter pins its own range in the nested validation block" {
  # coder_parameter has no condition attribute and cannot cross-reference another
  # parameter, so this nested block is the only range check the provider runs for a form
  # field. The clamp between the two fields is not here: it lives on the container.
  local twin mf name order low seeded body val
  for twin in workspace devcontainer; do
    mf="$(twin_file "${twin}" main.tf)"
    while read -r name order low seeded; do
      body="$(block "^data \"coder_parameter\" \"${name}\"" "${mf}")"
      [[ -n ${body} ]] ||
        fail "templates/${twin}/main.tf: no coder_parameter block for ${name} to read a range out of"
      val="$(nested "${body}" validation)"
      [[ -n ${val} ]] ||
        fail "templates/${twin}: coder_parameter ${name} carries no nested validation block, so nothing checks the field before it reaches the container"
      require_in "${twin}: ${name} minimum" "^[[:space:]]*min[[:space:]]*=[[:space:]]*${low}\$" "${val}" || return 1
      require_in "${twin}: ${name} maximum" '^[[:space:]]*max[[:space:]]*=[[:space:]]*256$' "${val}" || return 1
      require_in "${twin}: ${name} error text" '^[[:space:]]*error[[:space:]]*=[[:space:]]*"[^"]+"' "${val}" || return 1
    done <<<"$(memory_fields)"
  done
}

@test "twins: the two variables are numeric and seed the defaults the form ships with" {
  # The variable default is what a create form opens on: 32 GiB of ceiling on this 96 GiB
  # box, and 0 for the reservation, which dedicates nothing.
  local twin cf name order low seeded body val
  for twin in workspace devcontainer; do
    cf="$(twin_file "${twin}" coder.tf)"
    while read -r name order low seeded; do
      body="$(block "^variable \"${name}\"" "${cf}")"
      [[ -n ${body} ]] ||
        fail "templates/${twin}/coder.tf declares no variable ${name} for coder_parameter ${name} to default from"
      require_attr "${body}" type 'number' "${twin}: ${name} variable type" || return 1
      require_attr "${body}" default "${seeded}" "${twin}: ${name} variable default" || return 1
      val="$(nested "${body}" validation)"
      [[ -n ${val} ]] ||
        fail "templates/${twin}/coder.tf: variable ${name} carries no validation block, so a hand-set value escapes the range the form enforces"
      require_in "${twin}: ${name} condition floor" "^[[:space:]]*condition[[:space:]]*=.*var\\.${name}[[:space:]]*>=[[:space:]]*${low}" "${val}" || return 1
      require_in "${twin}: ${name} condition ceiling" "^[[:space:]]*condition[[:space:]]*=.*var\\.${name}[[:space:]]*<=[[:space:]]*256\$" "${val}" || return 1
    done <<<"$(memory_fields)"
  done
}

@test "twins: docker_container.workspace reads both fields and converts GiB to MiB by * 1024" {
  # The block range is read first because it is what makes this an assertion about the
  # workspace container: the dind sidecar is the other docker_container of the same file.
  local twin blk
  for twin in workspace devcontainer; do
    [ "$(resource_count "${twin}" workspace)" -eq 1 ] ||
      fail "templates/${twin}/main.tf does not declare exactly one docker_container \"workspace\""
    blk="$(container_block "${twin}" workspace)"
    [[ -n ${blk} ]] ||
      fail "templates/${twin}/main.tf: the range found no docker_container \"workspace\" block to read"
    [[ ${blk} == *'hostname = data.coder_workspace.me.name'* ]] ||
      fail "templates/${twin}: the extracted block carries no hostname line, so it is not the container that hosts the workspace"
    require_attr "${blk}" memory 'tonumber(data.coder_parameter.workspace_memory_gib.value) * 1024' "${twin}: the cap argument" || return 1
    require_attr "${blk}" memory_reservation 'min(tonumber(data.coder_parameter.workspace_memory_reservation_gib.value), tonumber(data.coder_parameter.workspace_memory_gib.value) - 1) * 1024' "${twin}: the reservation argument" || return 1
  done
}

@test "twins: the two twins carry the same two arguments and the same wording, and the sidecar carries neither" {
  # The twins are independent payload copies, so a fix that lands in one of them alone has
  # to go red. The sidecar is the guard on the range itself: a cap parked on the dind
  # container would fight the workspace one, and a suite that read the wrong block would
  # stay green.
  local twin blk cap reservation field
  local -a caps reservations labels descriptions
  caps=()
  reservations=()
  labels=()
  descriptions=()
  for twin in workspace devcontainer; do
    blk="$(container_block "${twin}" workspace)"
    [[ -n ${blk} ]] ||
      fail "templates/${twin}/main.tf: the range found no docker_container \"workspace\" block to compare"
    cap="$(squeezed "$(attr "${blk}" memory)")"
    reservation="$(squeezed "$(attr "${blk}" memory_reservation)")"
    [[ -n ${cap} && -n ${reservation} ]] ||
      fail "templates/${twin}: docker_container \"workspace\" carries no memory argument to compare against the other twin"
    caps+=("${cap}")
    reservations+=("${reservation}")
    [ "$(resource_count "${twin}" dind)" -eq 1 ] ||
      fail "templates/${twin}/main.tf does not declare exactly one docker_container \"dind\" to compare against"
    blk="$(container_block "${twin}" dind)"
    [ "$(attr_count "${blk}" memory)" -eq 0 ] ||
      fail "templates/${twin}: docker_container \"dind\" carries a memory argument; the cap belongs to the workspace container, and a second one on the sidecar would bound the box instead of the workspace"
    [ "$(attr_count "${blk}" memory_reservation)" -eq 0 ] ||
      fail "templates/${twin}: docker_container \"dind\" carries a memory_reservation argument beside the workspace container's own"
    # The wording is the part of the seam nothing else reads. The two blocks are independent
    # payload copies, so a description or display_name edited in one twin alone leaves every
    # other assertion green while the two forms ask the operator different questions.
    for field in workspace_memory_gib workspace_memory_reservation_gib; do
      blk="$(block "^data \"coder_parameter\" \"${field}\"" "$(twin_file "${twin}" main.tf)")"
      [[ -n ${blk} ]] ||
        fail "templates/${twin}/main.tf: no coder_parameter block for ${field} to compare its wording against the other twin"
      labels+=("$(squeezed "$(attr "${blk}" display_name)")")
      descriptions+=("$(squeezed "$(attr "${blk}" description)")")
    done
  done
  [ "${#caps[@]}" -eq 2 ] ||
    fail "the loop read ${#caps[@]} of the two twins, so there is nothing to compare against"
  [ "${caps[0]}" = "${caps[1]}" ] ||
    fail "the two twins disagree on the cap argument: memory = ${caps[0]} in one and ${caps[1]} in the other"
  [ "${reservations[0]}" = "${reservations[1]}" ] ||
    fail "the two twins disagree on the reservation argument: memory_reservation = ${reservations[0]} in one and ${reservations[1]} in the other"
  [ "${#labels[@]}" -eq 4 ] ||
    fail "the loop read ${#labels[@]} of the four display names, two per twin, so there is nothing to compare against"
  [ "${labels[0]}" = "${labels[2]}" ] ||
    fail "the two twins disagree on the display_name of the cap: ${labels[0]} in one and ${labels[2]} in the other"
  [ "${labels[1]}" = "${labels[3]}" ] ||
    fail "the two twins disagree on the display_name of the reservation: ${labels[1]} in one and ${labels[3]} in the other"
  [ "${descriptions[0]}" = "${descriptions[2]}" ] ||
    fail "the two twins disagree on the description of the cap, so the two forms explain the same field differently"
  [ "${descriptions[1]}" = "${descriptions[3]}" ] ||
    fail "the two twins disagree on the description of the reservation, so the two forms explain the same field differently"
}

@test "extractor: a container block stripped of the arguments still answers a file-wide grep for the fields" {
  # The trap this suite was written for. The two coder_parameter blocks name these fields
  # in the same main.tf the container lives in, so a suite that grepped the file called a
  # twin wired right up to the day an operator picked a cap and the container ignored it.
  # Here the same file, mutated under BATS_TEST_TMPDIR, has to read as absent through the
  # block extractor - and the mutation has to stay surgical, or the case proves nothing
  # beyond itself.
  local twin tf mut blk
  for twin in workspace devcontainer; do
    tf="$(twin_file "${twin}" main.tf)"
    mut="${BATS_TEST_TMPDIR}/${twin}-no-container-memory.tf"
    strip_container_memory "${twin}" "${mut}"
    if cmp -s "${tf}" "${mut}"; then
      fail "the scratch mutation of templates/${twin}/main.tf deleted nothing; the range is not reaching the arguments it claims to strip"
    fi
    blk="$(container_block "${twin}" workspace "${mut}")"
    [ -z "$(attr "${blk}" memory)" ] ||
      fail "templates/${twin}: the extractor still read a cap out of a container block whose argument this case deleted; the range is not scoped to the resource"
    [ -z "$(attr "${blk}" memory_reservation)" ] ||
      fail "templates/${twin}: the extractor still read a reservation out of a container block whose argument this case deleted; the range is not scoped to the resource"
    grep -q '^data "coder_parameter" "workspace_memory_gib"' "${mut}" ||
      fail "templates/${twin}: the mutated copy lost the cap parameter too; a mutation that strips the form as well proves nothing about the container block"
    grep -q '^data "coder_parameter" "workspace_memory_reservation_gib"' "${mut}" ||
      fail "templates/${twin}: the mutated copy lost the reservation parameter too; a mutation that strips the form as well proves nothing about the container block"
  done
}
