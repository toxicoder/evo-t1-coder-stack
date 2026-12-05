#!/usr/bin/env bats
#
# ## mypy-lint.bats - the Python type gate is wired, aimed, and unreachable by Any
#
# //lints:mypy is the Python half of this repo's strong-types rule, and like the
# other lint runners it is only as good as its wiring: a runner that is not a
# member of //lints:all never runs in CI, a target list that names a deleted file
# checks nothing and still exits 0, and a profile that quietly loses
# disallow_any_explicit turns the one rule this gate exists to hold back. These
# tests pin all four failure modes from the artefacts themselves rather than
# trusting the runner's own stdout, which is the same shape //lints:shell and
# //lints:shfmt are trusted not to have.
#
# The runner is a lint tool wrapper, so check_tool is what decides skip-versus-
# fail; pinning that it is sourced keeps a local machine without mypy green and a
# CI run without it red, which is the contract every sibling runner has.
#
# Usage: bazelisk test //tests:bats_mypy_lint_test   (from any cwd)
# Safety: reads the tree and runs mypy --version only; writes nothing outside the
# bats temp directory.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
RUNNER=""
LINTS_BUILD=""
MYPY_INI=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  RUNNER="${REPO_ROOT}/lints/run_mypy.sh"
  LINTS_BUILD="${REPO_ROOT}/lints/BUILD.bazel"
  MYPY_INI="${REPO_ROOT}/mypy.ini"
  [ -f "${RUNNER}" ]
}

# runner_targets - print the `targets` array entries, one per line, quotes out.
runner_targets() {
  awk '/^targets=\(/ { inside = 1; next }
       inside && /^\)/ { exit }
       inside && /^[[:space:]]*#/ { next }
       inside && NF { gsub(/^[[:space:]]*|["[:space:]]*$/, ""); print }' "${RUNNER}"
}

# runner_covers <path> - 0 when the runner's own array names <path> or a directory above it.
# The completeness claim is read off the array rather than a second list spelled here, so
# a file the gate starts checking stops looking like a stray the moment it is checked.
runner_covers() {
  local rel="${1}"
  while [ -n "${rel}" ] && [ "${rel}" != "." ]; do
    if runner_targets | grep -qxF -- "${rel}"; then
      return 0
    fi
    if [[ "${rel}" != */* ]]; then
      break
    fi
    rel="${rel%/*}"
  done
  return 1
}

# untyped_seeded_helpers - the seeded helpers still outside the type gate, one per line.
# Debt, recorded rather than hidden. The repo's own mypy profile reports 78 findings in
# ez-micro-plan.plan_check.py, 16 in ez-bazel-first.owned_files_check.py, 8 in
# ez-strong-types.type_baseline.py, and 4 in ez-bazel-first.glob_budget.py; each one
# retires with the chore: that annotates it and moves its path into the runner's array.
untyped_seeded_helpers() {
  printf '%s\n' \
    templates/common/ez-bazel-first.glob_budget.py \
    templates/common/ez-bazel-first.owned_files_check.py \
    templates/common/ez-micro-plan.plan_check.py \
    templates/common/ez-strong-types.type_baseline.py
}

# -- the profile is the rule -------------------------------------------------

@test "mypy.ini is the strict profile, named option by option" {
  assert_contains_file "untyped defs are refused" "${MYPY_INI}" 'disallow_untyped_defs = True'
  assert_contains_file "half-annotated defs are refused" "${MYPY_INI}" 'disallow_incomplete_defs = True'
  assert_contains_file "untyped calls are refused" "${MYPY_INI}" 'disallow_untyped_calls = True'
  assert_contains_file "bodies of unannotated functions are checked" "${MYPY_INI}" 'check_untyped_defs = True'
  assert_contains_file "a returned Any is a warning" "${MYPY_INI}" 'warn_return_any = True'
  assert_contains_file "a stale ignore is an error" "${MYPY_INI}" 'warn_unused_ignores = True'
  assert_contains_file "an implicit Optional is an error" "${MYPY_INI}" 'no_implicit_optional = True'
}

@test "mypy.ini refuses the broad type in both directions" {
  # The two options this repo adds on top of --strict. They are the whole point of
  # the gate, so a change here is a change to the rule and must be deliberate.
  assert_contains_file "an explicit Any is an error" "${MYPY_INI}" 'disallow_any_explicit = True'
  assert_contains_file "a bare generic is an error" "${MYPY_INI}" 'disallow_any_generics = True'
}

@test "mypy.ini relaxes nothing wholesale" {
  # A follow-up that wants an exemption takes it per module, the way the [mypy-yaml.*]
  # section does. An unscoped disable would erase the rule for every file.
  run grep -E '^[[:space:]]*disable_error_code[[:space:]]*=' "${MYPY_INI}"
  [ "${status}" -ne 0 ]
  run grep -E '^[[:space:]]*(disallow_untyped_defs|disallow_any_explicit|check_untyped_defs)[[:space:]]*=[[:space:]]*False' "${MYPY_INI}"
  [ "${status}" -ne 0 ]
}

# -- the gate is reachable from CI -------------------------------------------

@test "lints:all lists :mypy so //:lint and //:test-all reach it" {
  # :all is the single place a lint runner joins //:lint, //:test-all, and the
  # `--test_tag_filters=manual` run in the bazel job of ci.yml.
  local block
  block="$(awk '/^test_suite\(/ { buf = "" } { buf = buf $0 ORS } /name = "all"/ { found = 1 } /^\)/ { if (found) { printf "%s", buf; exit } }' "${LINTS_BUILD}")"
  assert_contains_file ":all lists :mypy" "${LINTS_BUILD}" '":mypy",'
  [ -n "${block}" ]
}

@test "the :mypy target carries the runner, the profile, and the Python it checks" {
  assert_contains_file "the runner is the source" "${LINTS_BUILD}" 'src = "run_mypy.sh"'
  assert_contains_file "the profile is in runfiles" "${LINTS_BUILD}" '//:mypy_config'
  assert_contains_file "the scripts Python is in runfiles" "${LINTS_BUILD}" '//scripts:py_programs'
  assert_contains_file "the tests Python is in runfiles" "${LINTS_BUILD}" '//tests:python_sources'
  assert_contains_file "the docs-site Python is in runfiles" "${LINTS_BUILD}" '//docs-site:python_sources'
}

@test "the :mypy target is tagged like its siblings so the manual filter keeps it" {
  assert_contains_file "lint tag" "${LINTS_BUILD}" '"lint",'
  assert_contains_file "manual tag" "${LINTS_BUILD}" '"manual",'
  assert_contains_file "no-sandbox tag" "${LINTS_BUILD}" '"no-sandbox",'
  # The tool-name tag is what --test_tag_filters= can select a single runner by.
  assert_contains_file "the runner is selectable by tool name" "${LINTS_BUILD}" '"mypy",'
}

@test "run_mypy.sh is declared to the shell linters that scan lints/" {
  # run_shellcheck.sh and run_shfmt.sh find every .sh under lints/, so a runner
  # missing from _LINT_SHELL_SOURCES is linted in a normal checkout and skipped
  # under a sandboxed run.
  assert_contains_file "the runner joins the lint source list" "${LINTS_BUILD}" '"run_mypy.sh",'
}

@test "the runner probes for its host tool the way its siblings do" {
  assert_contains_file "it sources the tool probe" "${RUNNER}" 'source .*check_tool\.sh'
  assert_contains_file "it requires mypy through check_tool" "${RUNNER}" 'check_tool mypy'
  assert_contains_file "it resolves the checkout root itself" "${RUNNER}" 'bazel_checkout_root'
  assert_contains_file "it reads the repo profile, not a flag soup" "${RUNNER}" '--config-file mypy.ini'
}

# -- the target list aims at real, complete coverage -------------------------

@test "every target the runner names exists in the tree" {
  # The failure this pins: a file renamed, the array left alone, and a gate that
  # still prints its closing line and exits 0 over nothing.
  local t
  local -a found=()
  while IFS= read -r t; do
    [ -n "${t}" ] || continue
    [ -e "${REPO_ROOT}/${t}" ] || { printf 'FAIL: runner target %s does not exist\n' "${t}" >&2; return 1; }
    found+=("${t}")
  done < <(runner_targets)
  [ "${#found[@]}" -ge 6 ]
}

@test "the runner covers every first-party Python file and claims no stray one" {
  # Completeness, the other direction: a new .py that lands outside the runner's
  # list is unchecked Python that looks gated. tests/bats/fixtures is the one
  # sanctioned exclusion - that tree is scaffold payload typed in the repository
  # it is copied into - and so is anything git ignores, because a local
  # `npm install` under docs-site drags vendored Python into the walk that the
  # gate's own runfiles never ship.
  local f rel
  local -a strays=()
  while IFS= read -r f; do
    rel="${f#"${REPO_ROOT}"/}"
    if git -C "${REPO_ROOT}" check-ignore -q -- "${rel}" 2>/dev/null; then
      continue
    fi
    if ! runner_covers "${rel}"; then
      strays+=("${rel}")
    fi
  done < <(find "${REPO_ROOT}/scripts" "${REPO_ROOT}/tests" "${REPO_ROOT}/docs-site" \
              -name '*.py' -type f ! -path '*/tests/bats/*' ! -path '*/__pycache__/*' 2>/dev/null | sort)
  if [ "${#strays[@]}" -gt 0 ]; then
    printf 'FAIL: Python outside the //lints:mypy target list: %s\n' "${strays[*]}" >&2
    return 1
  fi
}

@test "the runner's array matches what //lints:mypy ships in runfiles" {
  # The BUILD comment says the list and the data edge are kept equal; this makes
  # the claim checkable instead of aspirational. Each array entry has to live
  # under one of the five declared groups.
  local t covered
  while IFS= read -r t; do
    [ -n "${t}" ] || continue
    covered=0
    case "${t}" in
      scripts/*) [ -d "${REPO_ROOT}/scripts/lib" ] && covered=1 ;;
      tests/*) covered=1 ;;
      docs-site/*) covered=1 ;;
      # The proxy callback is typed by name and not by directory: //litellm:config
      # is the payload pair the compose file bind-mounts, so the runner owes nobody
      # the YAML beside the one module it opens.
      litellm/*) covered=1 ;;
      # The seeded skill helpers ship whole through //templates/common:payload, the
      # same group //lints:mypy now carries: the body lays all of them down and the
      # runner names the typed ones, so shipping one without the others would leave
      # the completeness walk below reading a partial directory. The edge is read off
      # lints/BUILD.bazel here rather than taken on trust, and off the :mypy target's
      # own block rather than the whole file, because _LINT_SHELL_SOURCES spells the
      # same label and would keep a whole-file grep green with the data edge dropped.
      templates/common/*)
        if awk '/^sh_test\(/ { buf = "" } { buf = buf $0 ORS } /name = "mypy"/ { found = 1 } /^\)/ { if (found) { printf "%s", buf; exit } }' \
          "${LINTS_BUILD}" | grep -qF -- '"//templates/common:payload",'; then
          covered=1
        fi
        ;;
    esac
    [ "${covered}" -eq 1 ] || { printf 'FAIL: target %s is under no declared data group\n' "${t}" >&2; return 1; }
  done < <(runner_targets)
}

# -- the rule holds on the code, not just the config -------------------------

@test "no seeded skill helper hides from the type gate" {
  # The blind spot this pins: templates/common holds the Python a workspace actually
  # runs -- the reflection sweeper, the planner's checker, the code indexer -- and the
  # completeness assertion above walks scripts, tests and docs-site only, so a helper
  # could grow a thousand lines and no gate would ever read them. Every file in that
  # directory has to be either checked by the runner or named here as debt with the
  # error count it owes, which is what turns "nobody looked" into a number that has to
  # go down. An empty debt list is the goal; a new helper absent from both lists is a
  # failure, and so is a debt row whose file has since gone clean.
  local f rel
  local -a strays=() walked=() stale=() gone=()
  while IFS= read -r f; do
    rel="${f#"${REPO_ROOT}"/}"
    walked+=("${rel}")
    if ! runner_targets | grep -qxF -- "${rel}" \
      && ! untyped_seeded_helpers | grep -qxF -- "${rel}"; then
      strays+=("${rel}")
    fi
  done < <(find -L "${REPO_ROOT}/templates/common" -name '*.py' -type f 2>/dev/null | sort)
  # The walk itself has to be real: //templates/common:payload is this suite's declared
  # read, and a group that stopped shipping the helpers would turn every assertion
  # below into a pass over an empty list.
  if [ "${#walked[@]}" -eq 0 ]; then
    printf 'FAIL: templates/common holds no .py under the runfiles, so the walk proved nothing\n' >&2
    return 1
  fi
  if [ "${#strays[@]}" -gt 0 ]; then
    printf 'FAIL: seeded helper under no type gate and unlisted as debt: %s\n' \
      "${strays[*]}" >&2
    return 1
  fi
  # Two ways a debt row goes stale, and both have to fail: the runner taking the file
  # over (the list then overstates the work left), and the file going away (the list
  # then names something nobody can go and finish).
  while IFS= read -r rel; do
    if runner_targets | grep -qxF -- "${rel}"; then
      stale+=("${rel}")
    fi
    if [ ! -e "${REPO_ROOT}/${rel}" ]; then
      gone+=("${rel}")
    fi
  done < <(untyped_seeded_helpers)
  if [ "${#stale[@]}" -gt 0 ]; then
    printf 'FAIL: listed as untyped debt but already checked by the runner: %s\n' \
      "${stale[*]}" >&2
    return 1
  fi
  if [ "${#gone[@]}" -gt 0 ]; then
    printf 'FAIL: listed as untyped debt but no longer in the tree: %s\n' "${gone[*]}" >&2
    return 1
  fi
}

@test "no first-party Python under the gate reaches for Any" {
  # mypy already refuses this; the grep is the second, independent look that keeps
  # the rule true even if the profile is edited. `Any` in a comment or a docstring
  # explaining the rule is fine, so only import and annotation positions count.
  run grep -rnE '(^|[^A-Za-z0-9_.])(from typing import[^#]*\bAny\b|import[^#]*\bAny\b|:[[:space:]]*Any\b|->[[:space:]]*Any\b|cast\([[:space:]]*Any\b)' \
    "${REPO_ROOT}/scripts/lib" \
    "${REPO_ROOT}/tests/bazel_deps.py" \
    "${REPO_ROOT}/tests/extract_fn.py" \
    "${REPO_ROOT}/tests/coverage" \
    "${REPO_ROOT}/tests/python" \
    "${REPO_ROOT}/docs-site/scripts/gen_nav.py" \
    "${REPO_ROOT}/docs-site/test_gen_nav.py" \
    --include='*.py'
  [ "${status}" -ne 0 ]
}

@test "mypy is either installed or the gate says so and skips" {
  if ! command -v mypy >/dev/null 2>&1; then
    skip "mypy is not on PATH; check_tool makes that a skip locally and a failure under CI=true"
  fi
  run mypy --version
  [ "${status}" -eq 0 ]
}
