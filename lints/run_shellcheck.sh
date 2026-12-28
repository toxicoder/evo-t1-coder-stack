#!/usr/bin/env bash
# Purpose: ShellCheck first-party shell at warning severity.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=check_tool.sh disable=SC1091
source "${SCRIPT_DIR}/check_tool.sh"
ROOT="$(bazel_checkout_root)"
check_tool shellcheck "apt install shellcheck"
cd "${ROOT}"

echo "Running shellcheck..."
shellcheck --version
# templates/common holds the payloads the templates inline and source, and docs holds
# the docs operator CLI, so both are first-party shell too. .devcontainer holds the
# contributor container's postCreate scripts, which run on every laptop and so are
# held to the same lint as the CLIs. bazel_checkout_root lands
# on the real checkout, which is where fix.sh, the templates and these payloads live.
scan_dirs=(scripts lints tests .github templates/common docs .devcontainer pair voice)
files=()
while IFS= read -r -d '' file; do
  files+=("${file}")
done < <(find "${scan_dirs[@]}" -name '*.sh' -type f \
  ! -path '*/tool_stubs/*' -print0)
files+=("${ROOT}/fix.sh")
printf '%s\0' "${files[@]}" | xargs -0 -P "$(nproc)" -n 10 shellcheck -x --severity=warning # xargs exits 123 when any run fails, so a dirty tree still fails the test
echo "Shell lint step finished."
