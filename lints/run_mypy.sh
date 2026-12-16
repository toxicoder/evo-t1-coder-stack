#!/usr/bin/env bash
# Purpose: Type-check the first-party Python under the repo's strict mypy profile.
#
# The profile lives in mypy.ini at the repo root: --strict plus
# disallow_any_explicit and disallow_any_generics, which is this repo's strong-
# types rule for Python. A broad type is the thing the annotations exist to
# remove, so an explicit `Any` fails the gate the same way a missing one does.
#
# The binary comes from the golden dev image (images/dev/Dockerfile installs the
# MYPY_VERSION pin from images/dev/tool-versions.env), and check_tool keeps a
# developer machine without mypy running this as a skip rather than a failure,
# the way the shellcheck and shfmt runners do. Under CI=true or
# REQUIRE_LINT_TOOLS=1 a missing mypy is an error.
#
# The list below is the first-party Python this repo ships or gates on. It is
# kept equal, entry for entry, to the data edge on :mypy in lints/BUILD.bazel:
# a runner that scans a directory the target never declared passes in a normal
# checkout and loses its honesty under a sandboxed run. tests/bazel_deps.py
# re-derives nothing about this list, so the comment is the only thing holding
# the two together — change one side, change the other.
#
# docs-site/scripts/gen_nav.py and docs-site/test_gen_nav.py are named rather
# than globbed because scripts/ under docs-site also holds .mjs and .sh runners
# that are not Python and are covered by //docs-site:typecheck and //lints:shell.
# tests/bats/fixtures/ is excluded on purpose: those .py files are scaffold
# payload that gets copied into a brand-new repository and are typed and tested
# there, not here.
#
# litellm/compaction_router.py is named by file rather than by directory for the same
# reason the two docs-site files are: litellm/ ships exactly one .py -- the proxy
# callback compose bind-mounts beside the config -- and a directory entry would type
# whatever a later change drops next to it without this list saying so.
#
# templates/common is the one directory entry that is not first-party-run-in-repo
# Python: it is the six seeded skill helpers this stack copies into a workspace
# skill home, and they are typed as the set they ship as. The root sat in no
# runner target, so none of the six were ever type-checked while the gate still
# printed its closing line; opening it found 200 errors in four of them. Those
# four are exempted by name in mypy.ini under the documented debt ratchet -- each
# [mypy-...] section names only the codes that file owes and the comment above it
# says what retires it, and tests/bats/mypy-lint.bats refuses an exemption without
# that comment and refuses a list that grows past the count pinned there. Two of
# the six (ez-code-index.code_index.py, reflect-and-evolve.session_signals.py) are
# clean under the profile today, so they are gated from this change onward.
#
# The data edge that entry owes :mypy is //templates/common:payload, the only
# public group in that package (it globs the whole tree, .py included): add it to
# the data list of sh_test(name = "mypy") in lints/BUILD.bazel, or the runfiles
# under a sandboxed run no longer equal the list below.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=check_tool.sh disable=SC1091
source "${SCRIPT_DIR}/check_tool.sh"
ROOT="$(bazel_checkout_root)"
check_tool mypy "uv tool install mypy (pin: MYPY_VERSION in images/dev/tool-versions.env)"
cd "${ROOT}"

echo "Running mypy..."
mypy --version
targets=(
  scripts/lib
  tests/bazel_deps.py
  tests/extract_fn.py
  tests/homepage_config_check.py
  tests/owned_files_check.py
  tests/coverage
  tests/python
  docs-site/scripts/gen_nav.py
  docs-site/test_gen_nav.py
  litellm/compaction_router.py
  # The seeded skill helpers are Python the workspace runs and no gate looked at
  # until now: tests/bats/mypy-lint.bats walks this directory and refuses a file
  # that joins neither list below, so the four still untyped helpers are named
  # debt rather than silence.
  templates/common/ez-code-index.code_index.py
  templates/common/reflect-and-evolve.session_signals.py
  switchyard-api/app.py
)
# The cache goes outside the checkout: a gate that leaves a cache directory
# behind is one a developer then has to reason about when it is stale, and this
# tree is small enough that a cold run costs about a second.
mypy --config-file mypy.ini --cache-dir "${TMPDIR:-/tmp}/evo-t1-mypy-cache" "${targets[@]}"
echo "Python type lint step finished."
