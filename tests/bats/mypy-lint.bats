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
# The exemptions are held to the same shape as the rule: mypy.ini may switch codes
# off per module, and every such section has to name a real file, list the codes it
# owes, carry the debt note above it, and keep the list at or below the count
# recorded below. A gap that is documented and counted can only shrink; one that
# is not, is how templates/common went unchecked while this gate printed its
# closing line.
#
# Usage: bazelisk test //tests:bats_mypy_lint_test   (from any cwd)
# Safety: reads the tree and runs mypy --version only; writes nothing outside the
# bats temp directory.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

# The ratchet: how many mypy.ini sections may carry disable_error_code. It moves
# down and never up, so lowering it is the reward for annotating a file.
EXEMPT_RATCHET_COUNT=4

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

# mypy_target_block -- the sh_test(name = "mypy") declaration, whole, so a runfiles
# claim is checked against the target that owes it and not against a group some
# sibling target in the same file happens to declare.
mypy_target_block() {
  awk '/^sh_test\(/ { buf = ""; inblk = 1 }
       inblk { buf = buf $0 ORS }
       inblk && /^\)/ {
         if (buf ~ /name = "mypy",/) { printf "%s", buf; exit }
         inblk = 0
       }' "${LINTS_BUILD}"
}

# exempt_sections -- print every [mypy-<module>] section that switches error codes
# off, one section name per line. That list is the ratchet.
exempt_sections() {
  awk '/^[[:space:]]*\[/ {
         section = $0
         gsub(/^[[:space:]]*\[|\][[:space:]]*$/, "", section)
         next
       }
       /^[[:space:]]*disable_error_code[[:space:]]*=/ {
         if (section != "" && !(section in seen)) {
           seen[section] = 1
           order[++count] = section
         }
       }
       END { for (i = 1; i <= count; i++) print order[i] }' "${MYPY_INI}"
}

# exempt_codes <section> -- print the code list that section switches off.
exempt_codes() {
  awk -v want="$1" '/^[[:space:]]*\[/ {
         section = $0
         gsub(/^[[:space:]]*\[|\][[:space:]]*$/, "", section)
         next
       }
       /^[[:space:]]*disable_error_code[[:space:]]*=/ && section == want {
         sub(/^[^=]*=[[:space:]]*/, "")
         gsub(/[[:space:]]/, "")
         print
       }' "${MYPY_INI}"
}

# debt_block <section> -- the run of comment lines sitting directly above a section
# header, which is the only place the debt note may live.
debt_block() {
  awk -v want="$1" '{ line[NR] = $0 }
       END {
         if (want == "") exit
         for (i = 1; i <= NR; i++) {
           head = line[i]
           gsub(/^[[:space:]]*\[|\][[:space:]]*$/, "", head)
           if (head == want) {
             for (j = i - 1; j >= 1 && line[j] ~ /^[[:space:]]*#/; j--) print line[j]
             exit
           }
         }
       }' "${MYPY_INI}"
}

# module_file_exists <dotted.name> -- a per-module section has to name a file that
# is really there, either in package form (a/b/c.py) or in the form the seeded
# helpers use, where the dash in the file name leaves the last dot inside it.
module_file_exists() {
  local mod="${1}" stem rest
  stem="${mod##*.}"
  rest="${mod%.*}"
  [ "${rest}" != "${mod}" ] || return 1
  [ -f "${REPO_ROOT}/$(printf '%s' "${mod}" | tr '.' '/').py" ] && return 0
  [ -f "${REPO_ROOT}/$(printf '%s' "${rest}" | tr '.' '/').${stem}.py" ]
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
  # section does. An unscoped disable would erase the rule for every file, so the
  # only legal home for disable_error_code is a [mypy-<module>] section, and the
  # three options that carry this repo's rule may never read False anywhere.
  local global_disable
  global_disable="$(awk '/^[[:space:]]*\[/ {
         section = $0
         gsub(/^[[:space:]]*\[|\][[:space:]]*$/, "", section)
         next
       }
       /^[[:space:]]*disable_error_code[[:space:]]*=/ && section == "mypy" { print NR ": " $0 }' "${MYPY_INI}")"
  if [ -n "${global_disable}" ]; then
    printf 'FAIL: disable_error_code in the global [mypy] section: %s\n' "${global_disable}" >&2
    return 1
  fi
  run grep -E '^[[:space:]]*(disallow_untyped_defs|disallow_any_explicit|check_untyped_defs)[[:space:]]*=[[:space:]]*False' "${MYPY_INI}"
  [ "${status}" -ne 0 ]
}

@test "every mypy.ini exemption names one file, its own codes, and its debt" {
  # An exemption is only honest if it declares itself. Each section must be a
  # [mypy-<module>] section naming one real file (no wildcard: a pattern would
  # cover Python that does not exist yet), must list the codes it switches off, and
  # must carry a comment directly above it saying what the debt is and what retires
  # it. That is what makes the list reviewable instead of ambient.
  local -a secs=()
  local s codes block
  while IFS= read -r s; do
    [ -n "${s}" ] && secs+=("${s}")
  done < <(exempt_sections)
  [ "${#secs[@]}" -gt 0 ] || skip "no per-module exemption in mypy.ini to check"
  for s in "${secs[@]}"; do
    case "${s}" in
      mypy-*) ;;
      *) printf 'FAIL: exemption [%s] is not a [mypy-<module>] section\n' "${s}" >&2; return 1 ;;
    esac
    local mod="${s#mypy-}"
    case "${mod}" in
      *'*'*) printf 'FAIL: exemption [%s] uses a wildcard, so it would cover Python that does not exist yet\n' "${s}" >&2; return 1 ;;
    esac
    if ! module_file_exists "${mod}"; then
      printf 'FAIL: exemption [%s] names no .py file in the tree\n' "${s}" >&2
      return 1
    fi
    codes="$(exempt_codes "${s}")"
    [ -n "${codes}" ] || { printf 'FAIL: exemption [%s] lists no error code to switch off\n' "${s}" >&2; return 1; }
    block="$(debt_block "${s}")"
    if ! printf '%s\n' "${block}" | grep -q 'Debt:'; then
      printf 'FAIL: exemption [%s] has no "Debt:" comment naming what the file owes\n' "${s}" >&2
      return 1
    fi
    if ! printf '%s\n' "${block}" | grep -q 'Retires when:'; then
      printf 'FAIL: exemption [%s] has no "Retires when:" comment saying what deletes it\n' "${s}" >&2
      return 1
    fi
  done
}

@test "the exemption list cannot grow past the count the ratchet records" {
  # Shrink is the only direction this number moves. A list that can grow is a gap
  # that re-opens itself one quiet section at a time, which is exactly how the
  # seeded skill helpers stayed unchecked while the gate reported success.
  local n
  n="$(exempt_sections | grep -c '[^[:space:]]' || true)"
  n="${n:-0}"
  if [ "${n}" -gt "${EXEMPT_RATCHET_COUNT}" ]; then
    printf 'FAIL: %s mypy.ini exemptions in use, the ratchet records %s. Annotate a file and delete its section; a new exemption needs its own plan.\n' "${n}" "${EXEMPT_RATCHET_COUNT}" >&2
    return 1
  fi
  if [ "${n}" -ne "${EXEMPT_RATCHET_COUNT}" ]; then
    printf 'note: %s of the %s recorded exemptions are in use, so lower EXEMPT_RATCHET_COUNT\n' "${n}" "${EXEMPT_RATCHET_COUNT}"
  fi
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

@test "the runner opens the seeded skill helpers under templates/common" {
  # The blind spot this change closes: the six .py programs the stack copies into a
  # workspace skill home sat in no runner target, so //:lint printed its closing
  # line over Python it had never read. An array entry, not a comment, is what
  # opens the root; the exemptions that keep it green are checked above.
  local t hit=0
  while IFS= read -r t; do
    [ "${t}" = "templates/common" ] && hit=1
    # The root opens either as the directory or as the typed files it holds, so the
    # claim is read off the runner's own array rather than one spelling; the census
    # test below walks the directory and counts what is still untyped.
    case "${t}" in
      templates/common/*.py) hit=1 ;;
    esac
  done < <(runner_targets)
  [ "${hit}" -eq 1 ] || { printf 'FAIL: templates/common is not an entry in the runner targets array\n' >&2; return 1; }
  assert_contains_file "the runner says where the exemptions live" "${RUNNER}" 'mypy.ini'
}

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
  # The second walk bills the same files against the sanctioned list as well, so a
  # file the array and that list both miss is named. tests/bats/fixtures stays out
  # of both, being scaffold payload typed in the repository
  # it is copied into. templates/common is covered as a directory, so a seventh
  # seeded helper is typed the day it lands.
  while IFS= read -r f; do
    rel="${f#"${REPO_ROOT}"/}"
    if git -C "${REPO_ROOT}" check-ignore -q -- "${rel}" 2>/dev/null; then
      continue
    fi
    case "${rel}" in
      scripts/lib/*.py|tests/bazel_deps.py|tests/extract_fn.py|tests/homepage_config_check.py|tests/owned_files_check.py|tests/coverage/*.py|tests/python/*.py|docs-site/scripts/gen_nav.py|docs-site/test_gen_nav.py|templates/common/*.py) ;;
      *) strays+=("${rel}") ;;
    esac
  done < <(find "${REPO_ROOT}/scripts" "${REPO_ROOT}/tests" "${REPO_ROOT}/docs-site" "${REPO_ROOT}/templates/common" \
              -name '*.py' -type f ! -path '*/tests/bats/*' ! -path '*/__pycache__/*' 2>/dev/null | sort)
  if [ "${#strays[@]}" -gt 0 ]; then
    printf 'FAIL: Python outside the //lints:mypy target list: %s\n' "${strays[*]}" >&2
    return 1
  fi
}

@test "the runner's array matches what //lints:mypy ships in runfiles" {
  # The BUILD comment says the list and the data edge are kept equal; this makes
  # the claim checkable instead of aspirational. Each array entry has to live
  # under one of the declared groups.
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
      switchyard-api/*) covered=1 ;;
      # The seeded helpers are typed as a directory, so :mypy has to declare the one
      # public group templates/common has. Without that label the sandboxed run
      # type-checks files it never shipped into its own tree. The claim is checked
      # inside sh_test(name = "mypy") alone: //templates/common:payload appears in
      # this file already, for the shell linters, and a whole-file grep would let
      # another target's data edge vouch for this one.
      # The seeded skill helpers ship whole through //templates/common:payload, the
      # same group //lints:mypy now carries: the body lays all of them down and the
      # runner names the typed ones, so shipping one without the others would leave
      # the completeness walk below reading a partial directory. The edge is read off
      # lints/BUILD.bazel here rather than taken on trust, and off the :mypy target's
      # own block rather than the whole file, because _LINT_SHELL_SOURCES spells the
      # same label and would keep a whole-file grep green with the data edge dropped.
      # The specific arm runs first, so the seeded helpers are billed against the
      # target that owes them; the general one covers any other templates/ entry.
      templates/common/*)
        if awk '/^sh_test\(/ { buf = "" } { buf = buf $0 ORS } /name = "mypy"/ { found = 1 } /^\)/ { if (found) { printf "%s", buf; exit } }' \
          "${LINTS_BUILD}" | grep -qF -- '"//templates/common:payload",'; then
          covered=1
        fi
        ;;
      templates/*)
        mypy_target_block | grep -q '//templates/common:payload' || {
          printf 'FAIL: target %s is under no declared data group; add "//templates/common:payload", to the data list of sh_test(name = "mypy") in lints/BUILD.bazel\n' "${t}" >&2
          return 1
        }
        covered=1 ;;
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

# any_in_code <file>... - ask the interpreter, not grep, whether the broad type
# reaches real code. Prints one "path:line: reason" per finding and exits 1 on any,
# including on a file the interpreter cannot parse (unjudgeable is not clean).
any_in_code() {
  python3 - "${@}" <<'PY'
"""Print every place the broad type reaches real code, then exit nonzero."""
import ast
import sys

TYPING_ROOTS = ("typing", "typing_extensions")
findings = []


def report(path, node, why):
    findings.append("%s:%s: %s" % (path, getattr(node, "lineno", 1), why))


for path in sys.argv[1:]:
    try:
        with open(path, encoding="utf-8") as handle:
            tree = ast.parse(handle.read(), filename=path)
    except (SyntaxError, ValueError, UnicodeDecodeError) as exc:
        findings.append("%s:1: unparsable by the interpreter, so Any cannot be ruled out: %s" % (path, exc))
        continue
    for node in ast.walk(tree):
        if isinstance(node, ast.ImportFrom):
            root = (node.module or "").split(".")[0]
            if root in TYPING_ROOTS:
                for alias in node.names:
                    if alias.name == "Any":
                        report(path, node, "imports Any from " + str(node.module))
        elif isinstance(node, ast.Import):
            for alias in node.names:
                if alias.name.split(".")[-1] == "Any":
                    report(path, node, "imports Any as " + (alias.asname or alias.name))
        elif isinstance(node, ast.Name) and node.id == "Any":
            report(path, node, "uses Any in code (annotation, return, cast, or bare reference)")
        elif isinstance(node, ast.Attribute) and node.attr == "Any":
            report(path, node, "reaches Any through an attribute")

for line in findings:
    print(line)
sys.exit(1 if findings else 0)
PY
}

@test "no first-party Python under the gate reaches for Any" {
  # mypy already refuses this; this is the second, independent look that keeps the
  # rule true even if the profile is edited. It reads the tree through the
  # interpreter rather than grep, because a text grep convicts Python this repo
  # carries as data rather than as code: tests/python/test_type_baseline_coverage.py
  # lines 76, 78, and 487 and tests/python/test_skill_helpers.py line 345 hold
  # broad-typed source inside string fixtures, so the seeded type_baseline census
  # has something real to count, and those strings are those tests' own assertions
  # and stay verbatim. ast sees only what the interpreter runs, so a string, a
  # comment, or a docstring that explains the rule cannot trip it, while an import,
  # an annotation, a return type, or a cast to Any always does.
  #
  # The set judged is the runner's own targets array rather than a second hand-copied
  # path list, so the guard covers exactly the Python //lints:mypy type-checks; the
  # copy it replaces had already drifted, missing tests/homepage_config_check.py,
  # tests/owned_files_check.py, and litellm/compaction_router.py.
  local t f
  local -a files=()
  while IFS= read -r t; do
    [ -n "${t}" ] || continue
    if [ -d "${REPO_ROOT}/${t}" ]; then
      while IFS= read -r f; do
        files+=("${f}")
      done < <(find "${REPO_ROOT}/${t}" -type f -name '*.py' ! -path '*/__pycache__/*' | sort)
    elif [ -f "${REPO_ROOT}/${t}" ]; then
      files+=("${REPO_ROOT}/${t}")
    fi
  done < <(runner_targets)
  [ "${#files[@]}" -ge 6 ] || { printf 'FAIL: the runner targets array names no Python to judge\n' >&2; return 1; }
  if ! any_in_code "${files[@]}"; then
    printf 'FAIL: the broad type appears in first-party Python the gate covers\n' >&2
    return 1
  fi
}

@test "mypy is either installed or the gate says so and skips" {
  if ! command -v mypy >/dev/null 2>&1; then
    skip "mypy is not on PATH; check_tool makes that a skip locally and a failure under CI=true"
  fi
  run mypy --version
  [ "${status}" -eq 0 ]
}
