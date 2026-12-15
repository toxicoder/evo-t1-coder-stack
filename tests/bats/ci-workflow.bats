#!/usr/bin/env bats
#
# ## ci-workflow.bats — CI runs the golden image, not a runner toolchain.
#
# The merge gate is images/dev/Dockerfile, run through scripts/test-in-image.sh
# as the host uid:gid. These tests lock that shape so a later change cannot
# slip back to an inlined docker run, jobs.*.container, actions/setup-node, or
# ./.github/actions/setup-bazel on the bazel/docs jobs.
#
# Usage: bazelisk test //tests:bats_ci_workflow_test   (from any cwd)
# Safety: reads .github/workflows/ci.yml; writes nothing.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
CI_YML=""

# ci_workflow_root — print the checkout that holds .github/workflows/ci.yml.
# Bazel runfiles may only carry the files //:ci_workflows lists, so walk from
# the runfiles copy to the real checkout the way ci-lint-tools.bats does.
ci_workflow_root() {
  local candidate real dir
  for candidate in "${TEST_SRCDIR:-}/_main" "${REPO_ROOT:-}" "$(bats_canonical_repo_root || true)"; do
    if [ -n "${candidate}" ] && [ -f "${candidate}/.github/workflows/ci.yml" ]; then
      printf '%s' "${candidate}"
      return 0
    fi
    if [ -n "${candidate}" ] && [ -f "${candidate}/docker-compose.yml" ]; then
      real="$(readlink -f "${candidate}/docker-compose.yml" 2>/dev/null ||
        realpath "${candidate}/docker-compose.yml" 2>/dev/null ||
        printf '%s' "${candidate}/docker-compose.yml")"
      dir="$(cd "$(dirname "${real}")" && pwd)"
      if [ -f "${dir}/.github/workflows/ci.yml" ]; then
        printf '%s' "${dir}"
        return 0
      fi
    fi
  done
  dir="$(cd "${BATS_TEST_DIRNAME}" && pwd)"
  while [ -n "${dir}" ] && [ "${dir}" != "/" ]; do
    if [ -f "${dir}/.github/workflows/ci.yml" ]; then
      printf '%s' "${dir}"
      return 0
    fi
    dir="$(dirname "${dir}")"
  done
  return 1
}

# ci_refute_line <label> <regex> — fail when ci.yml has a matching line.
ci_refute_line() {
  if grep -Eq -- "$2" "${CI_YML}"; then
    printf 'FAIL: %s: %s matches /%s/\n' "$1" "${CI_YML}" "$2" >&2
    return 1
  fi
}

setup() {
  REPO_ROOT="$(ci_workflow_root)" || skip "cannot locate .github/workflows/ci.yml"
  CI_YML="${REPO_ROOT}/.github/workflows/ci.yml"
  [[ -f ${CI_YML} ]] || skip "ci.yml is not in the tree"
}

@test "ci workflow: both jobs run the gates through test-in-image in the golden image" {
  assert_contains_file "buildx" "${CI_YML}" 'docker/setup-buildx-action'
  assert_contains_file "build context" "${CI_YML}" 'context: images/dev'
  assert_contains_file "dockerfile" "${CI_YML}" 'file: images/dev/Dockerfile'
  assert_contains_file "local tag" "${CI_YML}" 'evo-t1-dev:latest'
  assert_contains_file "gates via test-in-image" "${CI_YML}" '\./scripts/test-in-image\.sh'
  # One invocation names both suites, so every target in them shares one server,
  # one analysis and one --jobs width; the manual filter is inert for the suites'
  # non-manual members, which is the shape scripts/pre-commit.sh runs locally.
  assert_contains_file "fast gate, one call" "${CI_YML}" \
    'test //:test-fast //:lint --config=ci --test_tag_filters=manual'
  assert_contains_file "validate inner" "${CI_YML}" 'VALIDATE_INNER=1 \./scripts/test-in-image\.sh -- run //:validate'
  assert_contains_file "docs typecheck and unit" "${CI_YML}" '//docs-site:typecheck //docs-site:unit --test_tag_filters=manual'
  assert_contains_file "docs nav test" "${CI_YML}" '//docs-site:nav_test'
  assert_contains_file "docs nav check" "${CI_YML}" '//docs-site:npm -- run nav:check'
  # The full gate has to run on GitHub too, not only in the pre-push hook, or a
  # contributor who skipped the hook (git push --no-verify) lands an unverified
  # tree on main.
  assert_contains_file "full gate" "${CI_YML}" 'test //:test-all --config=ci'
  ci_refute_line "inline docker run" 'docker run'
  ci_refute_line "inline npm ci" 'npm ci --legacy-peer-deps'
  ci_refute_line "test-fast runs as its own call" '-- test //:test-fast --config=ci'
  ci_refute_line "nav_test is not manual-filtered" 'nav_test.*test_tag_filters'
  assert_contains_file "packages write" "${CI_YML}" 'packages: write'

  local image_script="${REPO_ROOT}/scripts/test-in-image.sh"
  [[ -f ${image_script} ]] || skip "scripts/test-in-image.sh is not in the tree"
  assert_contains_file "docker run" "${image_script}" 'docker run --rm'
  assert_contains_file "host user" "${image_script}" '--user'
  assert_contains_file "USER env for Bazel" "${image_script}" '-e "USER='
  assert_contains_file "CI passed through" "${image_script}" '-e CI'
  assert_contains_file "add-host" "${image_script}" '--add-host=host.docker.internal:host-gateway'

  local deploy="${REPO_ROOT}/.github/workflows/deploy-docs.yml"
  [[ -f ${deploy} ]] || skip "deploy-docs.yml is not in the tree"
  assert_contains_file "docs alias script" "${deploy}" 'scripts/ci/docs-alias\.sh'
}

@test "ci workflow: both jobs carry the Bazel repository and disk caches between runs" {
  # The gate container is throwaway, so without this every job re-downloads every
  # external archive from GitHub's release endpoint. That endpoint answers 504 for a
  # slice of requests, and one 504 aborts Bazel's analysis, which makes a red run luck.
  # The disk cache rides beside it under its own key: the action outputs are what
  # the next run would otherwise re-execute, and the disk cache self-invalidates
  # by action-input digest, so a restore-keys hit cannot serve a stale action.
  assert_contains_file "cache restore" "${CI_YML}" 'uses: actions/cache/restore@v'
  assert_contains_file "cache save" "${CI_YML}" 'uses: actions/cache/save@v'
  assert_contains_file "the gate is told where the cache is" "${CI_YML}" \
    'export EVO_T1_BAZEL_CACHE="\$\{RUNNER_TEMP\}/bazel-repo-cache"'
  assert_contains_file "the gate is told where the disk cache is" "${CI_YML}" \
    'export EVO_T1_BAZEL_DISK_CACHE="\$\{RUNNER_TEMP\}/bazel-disk-cache"'
  assert_contains_file "the cache steps name the runner temp dir" "${CI_YML}" \
    'path: \$\{\{ runner\.temp \}\}/bazel-repo-cache'
  assert_contains_file "the disk cache steps name the runner temp dir" "${CI_YML}" \
    'path: \$\{\{ runner\.temp \}\}/bazel-disk-cache'
  assert_contains_file "the key follows the module files" "${CI_YML}" \
    'hashFiles..MODULE\.bazel., .MODULE\.bazel\.lock., ..bazelrc.'
  assert_contains_file "the disk key is a sibling of the repo key" "${CI_YML}" 'key: bazel-disk-'
  assert_contains_file "a new key still starts warm" "${CI_YML}" 'restore-keys'
  # Both jobs, not just the first, and both caches per job: the docs job is the one
  # whose //docs-site targets pull rules_python, the archive whose 504 was deciding
  # that job on its own.
  [ "$(grep -c 'uses: actions/cache/restore@v' "${CI_YML}")" -eq 4 ] || {
    echo "a job is missing a cache restore" >&2
    return 1
  }
  [ "$(grep -c 'uses: actions/cache/save@v' "${CI_YML}")" -eq 4 ] || {
    echo "a job is missing a cache save" >&2
    return 1
  }
  # A red gate still fetched archives and executed actions the next run would
  # otherwise pay for again.
  [ "$(grep -B1 'uses: actions/cache/save@v' "${CI_YML}" | grep -c 'if: always()')" -eq 4 ] || {
    echo "a cache save is missing if: always()" >&2
    return 1
  }

  # Every step that runs the gate has to export both variables in its own run block:
  # a gate step that forgets one runs that cache uncached, which is the silent
  # failure this whole change exists to prevent. RUNNER_TEMP and runner.temp name
  # the same directory.
  local uncached
  uncached="$(
    awk '
      function flush() { if (gate && !(repo && disk)) print name; gate = 0; repo = 0; disk = 0 }
      /^ *#/ { next }
      /^      - / { flush(); name = $0; sub(/^ +[-] /, "", name); next }
      /test-in-image\.sh/ { gate = 1 }
      /export EVO_T1_BAZEL_CACHE=/ { repo = 1 }
      /export EVO_T1_BAZEL_DISK_CACHE=/ { disk = 1 }
      END { flush() }
    ' "${CI_YML}"
  )"
  [ -z "${uncached}" ] || {
    printf 'gate steps with no cache export: %s\n' "${uncached}" >&2
    return 1
  }
  [ "$(grep -c 'export EVO_T1_BAZEL_CACHE=' "${CI_YML}")" -eq 3 ] || {
    echo "each of the three gate steps should export the repository cache dir" >&2
    return 1
  }
  [ "$(grep -c 'export EVO_T1_BAZEL_DISK_CACHE=' "${CI_YML}")" -eq 3 ] || {
    echo "each of the three gate steps should export the disk cache dir" >&2
    return 1
  }

  local image_script="${REPO_ROOT}/scripts/test-in-image.sh"
  [[ -f ${image_script} ]] || skip "scripts/test-in-image.sh is not in the tree"
  assert_contains_file "the cache is mounted" "${image_script}" 'cache_mount=\(-v '
  assert_contains_file "the disk cache has its own mount" "${image_script}" \
    '\-v "\$\{disk_dir\}:\$\{disk_cache_path\}"'
  # The path is pinned by an option, not left to .bazelrc's ~, which the server expands
  # from its own user.home for a uid the image passwd file does not list.
  assert_contains_file "the same path is given to Bazel" "${image_script}" \
    '--repository_cache=\$\{repo_cache_path\}'
  assert_contains_file "the disk path is pinned by an option" "${image_script}" \
    '--disk_cache=\$\{disk_cache_path\}'
}

@test "ci workflow: no Actions container key and no runner toolchain installers" {
  ci_refute_line "jobs container key" '^[[:space:]]+container:'
  ci_refute_line "setup-bazel composite" 'uses: \./\.github/actions/setup-bazel'
  ci_refute_line "setup-node" 'uses: actions/setup-node'
  ci_refute_line "install-lint-tools" 'install-lint-tools\.sh'
}

@test "ci workflow: GHCR publish is main-only and only the bazel job pushes" {
  assert_contains_file "login gated to main push" "${CI_YML}" \
    "if: github.event_name == 'push' && github.ref == 'refs/heads/main'"
  if ! grep -Fq 'push: ${{ github.event_name == '\''push'\'' && github.ref == '\''refs/heads/main'\'' }}' "${CI_YML}"; then
    printf 'FAIL: bazel job push expression missing from %s\n' "${CI_YML}" >&2
    return 1
  fi
  assert_contains_file "docs job never pushes" "${CI_YML}" 'push: false'
  # login-action appears once (bazel job); docs job loads the cache hit only.
  local logins
  logins="$(grep -c 'docker/login-action' "${CI_YML}")"
  [ "${logins}" -eq 1 ]
}

@test "ci workflow: the publishing build names only the GHCR ref" {
  # build-push-action pushes EVERY tag it is handed once push is true, so a bare
  # evo-t1-dev:latest in the list makes buildx authorize against
  # auth.docker.io for library/evo-t1-dev, fail with 401 on a job that carries no
  # Docker Hub credential, and lose an already-built image. That is what kept
  # every push to main red, and it only shows on main because a PR never pushes.
  ci_refute_line "folded tags list" '^[[:space:]]+tags:[[:space:]]*\|[[:space:]]*$'
  ci_refute_line "bare tag as a tags list entry" '^[[:space:]]+evo-t1-dev:latest[[:space:]]*$'
  assert_contains_file "published ref is the ghcr tag" "${CI_YML}" \
    'tags: ghcr\.io/\$\{\{ github\.repository \}\}/evo-t1-dev:latest'
  # The bare golden tag still has to exist for the gates, scripts/test-in-image.sh
  # and the rest of the repo, so the job names it itself after the load.
  assert_contains_file "gate runner is handed the bare tag" "${CI_YML}" \
    'docker tag "ghcr\.io/\$\{\{ github\.repository \}\}/evo-t1-dev:latest" evo-t1-dev:latest'
  # The docs job loads only, so it may keep building under the bare tag.
  assert_contains_file "docs job builds the bare tag locally" "${CI_YML}" \
    '^[[:space:]]+tags: evo-t1-dev:latest$'
}

@test "ci workflow: a pull request based on a stack branch still gets the gate" {
  # `pull_request.branches` filters on the BASE, not the head. With only `main`
  # listed there, the stacked pull request docs/branching.md tells you to open -
  # one whose base is its parent branch - ran no gate whatsoever. Measured on a
  # real stack of three: the two main-based pulls each collected bazel and docs,
  # and the stacked one collected only the docs deploy its branch push earned
  # from deploy-docs.yml, for twenty minutes and more. The prefixes below are the
  # branch names branching.md sanctions, so every sanctioned base is gated while
  # anything outside the convention still costs no runner time.
  local block prefix
  block="$(awk '/^  pull_request:/{f=1;next} f&&/^  [A-Za-z]/{f=0} f' "${CI_YML}")"
  [[ -n "${block}" ]] || { echo "${CI_YML}: no pull_request trigger block" >&2; return 1; }

  if ! grep -Eq '^[[:space:]]+-[[:space:]]+main[[:space:]]*$' <<<"${block}"; then
    echo "the pull_request trigger no longer names main" >&2
    return 1
  fi
  for prefix in feat fix refactor docs test chore ci; do
    if ! grep -Eq "^[[:space:]]+-[[:space:]]+\"${prefix}/\*\*\"[[:space:]]*$" <<<"${block}"; then
      echo "the pull_request trigger no longer gates ${prefix}/** bases" >&2
      return 1
    fi
  done
}
