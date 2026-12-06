#!/usr/bin/env bats
#
# ## docs-alias.bats -- Pages alias for one git ref, and the README alias table.
#
# main and master are latest. Anything else collapses to one URL segment.
# An empty result or a ".." segment is refused.
#
# The second half holds the README master alias table to the proxy config, in both
# directions: every alias litellm/config.yaml declares needs a row, and no row may name
# an alias the config has dropped. The table is hand-written, so it is the pair that
# decides whether a new alias is documented -- an unset comparison here reads green while
# the table goes stale.
#
# Usage: bazelisk test //tests:bats_docs_alias_test
# Safety: reads scripts/ci/docs-alias.sh, README.md, litellm/config.yaml; writes nothing.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
SCRIPT=""
README=""
CONFIG=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  SCRIPT="${REPO_ROOT}/scripts/ci/docs-alias.sh"
  [[ -f ${SCRIPT} ]] || skip "scripts/ci/docs-alias.sh is not in the tree"
  README="${REPO_ROOT}/README.md"
  CONFIG="${REPO_ROOT}/litellm/config.yaml"
  # shellcheck source=/dev/null
  source "${REPO_ROOT}/scripts/lib/common.sh"
  load_shell_function "${SCRIPT}" docs_alias
}

# gate_payload <path> <label> -- refuse when a file the alias table gate reads never
# reached the runfiles. A skip would leave both directions below comparing against
# nothing and reading green, so this fails and names the map entry that carries the file.
gate_payload() {
  [[ -f ${1} ]] || {
    printf 'FAIL: %s is not in this suite runfiles: add %s to the "docs-alias.bats" entry of _SUITE_PAYLOAD in tests/BUILD.bazel\n' \
      "${1}" "${2}" >&2
    return 1
  }
}

# config_aliases <config> [<alias>] -- print every alias the proxy config declares, once
# each and sorted; with <alias>, print only that entry's line number instead. Only a
# `- model_name:` entry counts: the config also describes that key in prose, and a
# comment naming it must not be read as a declared alias.
config_aliases() {
  awk -v want="${2:-}" '
    /^[[:space:]]*-[[:space:]]+model_name:/ {
      alias = $0
      sub(/^[[:space:]]*-[[:space:]]+model_name:[[:space:]]*/, "", alias)
      sub(/[[:space:]].*$/, "", alias)
      if (want == "") { print alias; next }
      if (alias == want) { print NR; exit }
    }
  ' "${1}" | sort -u
}

# readme_alias_rows <readme> [<alias>] -- print the master alias table first column, in
# file order and with its backticks stripped; with <alias>, print only that row line
# number. The table is the one whose header names Alias, and it ends at the first line
# after it that does not open with a pipe, so no other table on the page is read.
readme_alias_rows() {
  awk -v want="${2:-}" '
    /^[|][[:space:]]*Alias[[:space:]]*[|]/ { in_table = 1; next }
    !in_table { next }
    /^[|][[:space:]|-]+$/ { next }
    /^[|]/ {
      split($0, cells, "|")
      alias = cells[2]
      gsub(/[`[:space:]]/, "", alias)
      if (want == "") { if (alias != "") print alias; next }
      if (alias == want) { print NR; exit }
      next
    }
    { in_table = 0 }
  ' "${1}"
}

# planted_readme_copy <readme> <dest> <ghost> -- copy the page and append one row for
# <ghost> inside the master table. The row goes before the line that ends the table, so
# it lands in the table rather than below it, where the reader would never see it.
planted_readme_copy() {
  awk -v ghost="${3}" '
    /^[|][[:space:]]*Alias[[:space:]]*[|]/ { in_table = 1 }
    in_table && !/^[|]/ {
      print "| `" ghost "` | planted weights | planted box | no |"
      in_table = 0
    }
    { print }
  ' "${1}" >"${2}"
}

@test "docs_alias: main and master publish as latest" {
  run --separate-stderr docs_alias main
  [ "${status}" -eq 0 ]
  [ "${output}" = "latest" ]

  run --separate-stderr docs_alias master
  [ "${status}" -eq 0 ]
  [ "${output}" = "latest" ]
}

@test "docs_alias: a feature ref collapses unsafe characters to one segment" {
  run --separate-stderr docs_alias feat/foo
  [ "${status}" -eq 0 ]
  [ "${output}" = "feat-foo" ]

  run --separate-stderr docs_alias "feat/foo bar"
  [ "${status}" -eq 0 ]
  [ "${output}" = "feat-foo-bar" ]
}

@test "docs_alias: an empty, dot-dot, or emptied alias is refused" {
  run --separate-stderr docs_alias ""
  [ "${status}" -ne 0 ]
  assert_match "empty ref" 'unusable alias' "${stderr}"

  run --separate-stderr docs_alias ".."
  [ "${status}" -ne 0 ]
  assert_match "dot-dot ref" 'unusable alias' "${stderr}"

  run --separate-stderr docs_alias "///"
  [ "${status}" -ne 0 ]
  assert_match "sanitized empty" 'unusable alias' "${stderr}"
}

@test "docs_alias: the script prints the alias and exits with the function status" {
  run --separate-stderr bash "${SCRIPT}" feat/foo
  [ "${status}" -eq 0 ]
  [ "${output}" = "feat-foo" ]

  run --separate-stderr bash "${SCRIPT}" ".."
  [ "${status}" -ne 0 ]
  assert_match "script refusal" 'unusable alias' "${stderr}"
}

@test "README alias table: the page carries exactly one table and it has rows" {
  gate_payload "${README}" "//:entry_docs"
  gate_payload "${CONFIG}" "//litellm:config"

  local headers
  headers="$(grep -c '^[|][[:space:]]*Alias[[:space:]]*[|]' "${README}" || true)"
  [ "${headers}" -eq 1 ] || {
    printf 'FAIL: README.md carries %s "Alias" table headers, not exactly one, so the gate cannot say which table answers to litellm/config.yaml\n' \
      "${headers}" >&2
    return 1
  }

  local rows
  rows="$(readme_alias_rows "${README}" | wc -l | tr -d '[:space:]')"
  [ "${rows}" -gt 0 ] || {
    printf 'FAIL: readme_alias_rows found no row in the README.md master alias table, so both directions below would compare against nothing\n' >&2
    return 1
  }
}

@test "README alias table: every alias the proxy declares has a row" {
  gate_payload "${README}" "//:entry_docs"
  gate_payload "${CONFIG}" "//litellm:config"

  local missing alias line
  missing="$(comm -23 <(config_aliases "${CONFIG}") <(readme_alias_rows "${README}" | sort -u))"
  [[ -z ${missing} ]] || {
    while IFS= read -r alias; do
      [[ -n ${alias} ]] || continue
      line="$(config_aliases "${CONFIG}" "${alias}")"
      printf 'FAIL: litellm/config.yaml:%s declares alias %s and the README.md master alias table has no row for it\n' \
        "${line:-?}" "${alias}" >&2
    done <<<"${missing}"
    return 1
  }
}

@test "README alias table: no row names an alias the proxy dropped" {
  gate_payload "${README}" "//:entry_docs"
  gate_payload "${CONFIG}" "//litellm:config"

  local drift alias line
  drift="$(comm -13 <(config_aliases "${CONFIG}") <(readme_alias_rows "${README}" | sort -u))"
  [[ -z ${drift} ]] || {
    while IFS= read -r alias; do
      [[ -n ${alias} ]] || continue
      line="$(readme_alias_rows "${README}" "${alias}")"
      printf 'FAIL: README.md:%s keeps a master alias table row for %s, which litellm/config.yaml no longer declares\n' \
        "${line:-?}" "${alias}" >&2
    done <<<"${drift}"
    return 1
  }
}

@test "README alias table: a row deleted from a scratch copy comes back named" {
  gate_payload "${README}" "//:entry_docs"
  gate_payload "${CONFIG}" "//litellm:config"

  # Membership of README.md in this gate is not proof the reader reaches it, so the row
  # goes into a copy the shipped bytes never see and has to come back convicted by name.
  local scratch copy victim line missing
  scratch="$(make_scratch)"
  copy="${scratch}/README.md"
  cp "${README}" "${copy}"
  [[ -z "$(comm -23 <(config_aliases "${CONFIG}") <(readme_alias_rows "${copy}" | sort -u))" ]] || {
    printf 'FAIL: the README.md copy is already missing a declared alias, so a red here belongs to the payload and not to the plant\n' >&2
    return 1
  }

  victim="$(readme_alias_rows "${copy}" | tail -n 1)"
  [[ -n ${victim} ]] || {
    printf 'FAIL: the master alias table has no row to delete, so there is nothing to plant\n' >&2
    return 1
  }
  line="$(readme_alias_rows "${copy}" "${victim}")"
  [[ -n ${line} ]] || {
    printf 'FAIL: readme_alias_rows cannot name the line of its own row for %s\n' "${victim}" >&2
    return 1
  }
  sed -i "${line}d" "${copy}"

  missing="$(comm -23 <(config_aliases "${CONFIG}") <(readme_alias_rows "${copy}" | sort -u))"
  [ "${missing}" = "${victim}" ] || {
    printf 'FAIL: deleting the row for %s (README.md:%s) from a scratch copy reported [%s], so the table is not what the forward check reads\n' \
      "${victim}" "${line}" "${missing}" >&2
    return 1
  }
}

@test "README alias table: a planted row for an undeclared alias comes back named" {
  gate_payload "${README}" "//:entry_docs"
  gate_payload "${CONFIG}" "//litellm:config"

  local scratch copy ghost drift
  ghost="agent-planted-no-such-alias"
  scratch="$(make_scratch)"
  copy="${scratch}/README.md"
  planted_readme_copy "${README}" "${copy}" "${ghost}"

  # The plant has to land inside the table: a row below it would be invisible to the
  # reader and the check would pass for the wrong reason.
  [[ -n "$(readme_alias_rows "${copy}" "${ghost}")" ]] || {
    printf 'FAIL: the planted row for %s did not land inside the master alias table, so the reverse check never saw it\n' \
      "${ghost}" >&2
    return 1
  }

  drift="$(comm -13 <(config_aliases "${CONFIG}") <(readme_alias_rows "${copy}" | sort -u))"
  [ "${drift}" = "${ghost}" ] || {
    printf 'FAIL: the planted row for %s reported drift [%s], so the reverse check does not read the table it claims to\n' \
      "${ghost}" "${drift}" >&2
    return 1
  }
}
