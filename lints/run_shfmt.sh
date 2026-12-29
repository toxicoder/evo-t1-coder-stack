#!/usr/bin/env bash
# Purpose: shfmt -d on first-party shell.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=check_tool.sh disable=SC1091
source "${SCRIPT_DIR}/check_tool.sh"
ROOT="$(bazel_checkout_root)"
check_tool shfmt "https://github.com/mvdan/sh"
cd "${ROOT}"

echo "Running shfmt -d..."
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
shfmt -d -s -i 2 -ci "${files[@]}"
echo "shfmt check passed."
