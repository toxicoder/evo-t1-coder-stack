#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## switchyard.bats -- hermetic pins for the Switchyard front-door payloads.
#
# switchyard/ is the C1 plugin-proxy image plus its two routing profiles;
# switchyard-api/ is the C2 embedded API shim. Neither payload is built here
# and no test touches the network: the suite pins what each payload must
# carry, so a later edit cannot drift it from the upstream example
# (github.com/NVIDIA-NeMo/Switchyard at the commit both Dockerfiles pin) that
# the C1 build copies.
#
# The pins:
#   (a) switchyard/Dockerfile stage 2 pins ghcr.io/berriai/litellm:v1.102.0
#       and carries --no-deps plus the PYTHONPATH env;
#   (b) the litellm.yaml of both profiles parses and lists exactly the two
#       candidates agent then agent-medium under one public group, with the
#       router plugin line and drop_params;
#   (c) both switchyard.toml parse with tomllib. The stage profile carries
#       algorithm/picker/confidence_threshold; the random profile carries the
#       algorithm/seed shape, because the upstream plugin loader's random
#       schema accepts algorithm, seed, and weights only and rejects unknown
#       keys -- picker/confidence_threshold there would fail the service at
#       startup, not just the test.
#   (d) the shim defines /health and /v1/chat/completions, references the
#       /decisions classifier path, and names the DECISION_MODEL seam with
#       its default alias;
#   (e) the requirements.txt of the shim pins fastapi, uvicorn, httpx, pydantic;
#   (f) both Dockerfiles pin the same upstream commit SHA in a comment.
#   (g) every catch tuple in the shim that covers httpx.HTTPError also covers
#       httpx.InvalidURL, so a malformed LITELLM_BASE_URL fails open (classifier)
#       or answers 502 (forward) instead of raising an uncaught 500.
#   (h) every candidate name the profiles and the shim forward is a model_name
#       the main LiteLLM door serves, so a rename on the main side fails here
#       instead of at request time.
#
# Usage: bash tests/bats_runner.sh switchyard.bats
# Safety: reads switchyard/, switchyard-api/, and litellm/config.yaml; writes nothing.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
C1_DOCKERFILE=""
C2_DOCKERFILE=""
APP=""
REQUIREMENTS=""
PROFILE_DIR=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root"
  C1_DOCKERFILE="${REPO_ROOT}/switchyard/Dockerfile"
  C2_DOCKERFILE="${REPO_ROOT}/switchyard-api/Dockerfile"
  APP="${REPO_ROOT}/switchyard-api/app.py"
  REQUIREMENTS="${REPO_ROOT}/switchyard-api/requirements.txt"
  PROFILE_DIR="${REPO_ROOT}/switchyard/profiles"
  [[ -f ${C1_DOCKERFILE} ]] || skip "switchyard/ payloads are not in the tree"
  [[ -f ${APP} ]] || skip "switchyard-api/ payloads are not in the tree"
}

@test "a: the plugin-proxy image pins litellm 1.102.0 and installs the wheel without deps" {
  grep -q 'FROM ghcr.io/berriai/litellm:v1.102.0' "${C1_DOCKERFILE}"
  grep -q -- '--no-deps' "${C1_DOCKERFILE}"
  grep -q 'ENV PYTHONPATH=/app/switchyard-plugin/src' "${C1_DOCKERFILE}"
}

@test "b: both profiles declare the two candidates in capable-first order" {
  python3 -c 'import yaml' >/dev/null 2>&1 || skip "PyYAML is not installed"
  run python3 -c '
import sys
import yaml

plugin_line = "switchyard_litellm.configuration.configured_plugin.ROUTING_PLUGIN"
for path in sys.argv[1:]:
    with open(path, encoding="utf-8") as handle:
        config = yaml.safe_load(handle)
    entries = config["model_list"]
    assert len(entries) == 2, f"{path}: expected exactly two entries, got {len(entries)}"
    groups = {entry["model_name"] for entry in entries}
    assert groups == {"switchyard"}, f"{path}: expected one public group, got {sorted(groups)}"
    models = [entry["litellm_params"]["model"] for entry in entries]
    assert models == ["agent", "agent-medium"], f"{path}: order drifted: {models}"
    for entry in entries:
        params = entry["litellm_params"]
        assert params["api_base"] == "http://litellm:4000/v1", f"{path}: {params}"
        assert params["api_key"] == "os.environ/LITELLM_MASTER_KEY", f"{path}: {params}"
    assert config["litellm_settings"]["drop_params"] is True, path
    assert plugin_line in config["router_settings"]["plugins"], path
' "${PROFILE_DIR}/stage/litellm.yaml" "${PROFILE_DIR}/random/litellm.yaml"
  [ "${status}" -eq 0 ] || { printf 'FAIL: a profile litellm.yaml drifted from the contract: %s\n' "${output}" >&2; return 1; }
}

@test "c: both routing tomls carry the algorithm shape the upstream loader accepts" {
  run python3 -c '
import sys
import tomllib

stage_path, random_path = sys.argv[1], sys.argv[2]

def load(path):
    with open(path, "rb") as handle:
        return tomllib.load(handle)

stage = load(stage_path)
assert stage["algorithm"] == "stage", stage_path
picker = stage["picker"]
assert picker in ("capable_first", "efficient_first"), f"{stage_path}: {picker!r}"
threshold = stage["confidence_threshold"]
assert isinstance(threshold, (int, float)) and 0.0 <= float(threshold) <= 1.0, stage_path

random_cfg = load(random_path)
assert random_cfg["algorithm"] == "random", random_path
assert "seed" in random_cfg, random_path
' "${PROFILE_DIR}/stage/switchyard.toml" "${PROFILE_DIR}/random/switchyard.toml"
  [ "${status}" -eq 0 ] || { printf 'FAIL: a routing toml drifted from the loader schema: %s\n' "${output}" >&2; return 1; }
}

@test "d: the shim defines the chat and health routes, the classifier path, and the Decision alias" {
  run python3 -c '
import ast
import sys

path = sys.argv[1]
source = open(path, encoding="utf-8").read()
tree = ast.parse(source)
routes = set()
for node in ast.walk(tree):
    if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
        continue
    for deco in node.decorator_list:
        if (
            isinstance(deco, ast.Call)
            and isinstance(deco.func, ast.Attribute)
            and isinstance(deco.func.value, ast.Name)
            and deco.func.value.id == "app"
            and deco.args
            and isinstance(deco.args[0], ast.Constant)
        ):
            routes.add((deco.func.attr, deco.args[0].value))
assert ("post", "/v1/chat/completions") in routes, sorted(routes)
assert ("get", "/health") in routes, sorted(routes)
assert "/decisions" in source, "the shim does not reference the /decisions classifier path"
assert "DECISION_MODEL" in source, "the shim does not name the DECISION_MODEL seam"
assert "nemotron-3.5-decision-8b" in source, "the shim does not carry the default Decision alias"
' "${APP}"
  [ "${status}" -eq 0 ] || { printf 'FAIL: the shim lost a route or the classifier path: %s\n' "${output}" >&2; return 1; }
}

@test "e: the shim requirements pin all four runtime packages" {
  for package in fastapi uvicorn httpx pydantic; do
    grep -q "^${package}==" "${REQUIREMENTS}" || {
      printf 'FAIL: %s: missing a pin for %s\n' "${REQUIREMENTS}" "${package}" >&2
      return 1
    }
  done
}

@test "f: both dockerfiles pin the same upstream commit in a comment" {
  c1_shas="$(grep -E '^#' "${C1_DOCKERFILE}" | grep -oE '[0-9a-f]{40}' | sort -u)"
  c2_shas="$(grep -E '^#' "${C2_DOCKERFILE}" | grep -oE '[0-9a-f]{40}' | sort -u)"
  [ "$(wc -l <<<"${c1_shas}")" -eq 1 ] || { printf 'FAIL: C1 pins are not one SHA: %s\n' "${c1_shas}" >&2; return 1; }
  [ "$(wc -l <<<"${c2_shas}")" -eq 1 ] || { printf 'FAIL: C2 pins are not one SHA: %s\n' "${c2_shas}" >&2; return 1; }
  [[ ${c1_shas} =~ ^[0-9a-f]{40}$ ]] || { printf 'FAIL: C1 pin is not a 40-hex SHA: %s\n' "${c1_shas}" >&2; return 1; }
  [ "${c1_shas}" = "${c2_shas}" ] || { printf 'FAIL: pins differ: %s vs %s\n' "${c1_shas}" "${c2_shas}" >&2; return 1; }
}

@test "g: every httpx catch tuple in the shim carries InvalidURL beside HTTPError" {
  run python3 -c '
import ast
import sys

path = sys.argv[1]
source = open(path, encoding="utf-8").read()
tree = ast.parse(source)

def caught(node):
    if node.type is None:
        return set()
    return {sub.attr for sub in ast.walk(node.type) if isinstance(sub, ast.Attribute)}

handlers = [caught(node) for node in ast.walk(tree) if isinstance(node, ast.ExceptHandler)]
http_handlers = [names for names in handlers if "HTTPError" in names]
assert http_handlers, "the shim no longer catches httpx.HTTPError"
for names in http_handlers:
    assert "InvalidURL" in names, f"an httpx catch tuple lost InvalidURL: {sorted(names)}"
' "${APP}"
  [ "${status}" -eq 0 ] || { printf 'FAIL: the shim would 500 on a malformed URL: %s\n' "${output}" >&2; return 1; }
}

@test "h: every forwarded candidate is a model_name the main door serves" {
  local config="${REPO_ROOT}/litellm/config.yaml"
  # Not a skip: litellm/config.yaml rides the stem's data edge as //litellm:config,
  # and a run that could not see it would report the tie as green.
  [[ -f "${config}" ]] || {
    echo "litellm/config.yaml is not reachable from ${REPO_ROOT}" >&2
    return 1
  }
  local served
  served="$(sed -n 's/^[[:space:]]*-[[:space:]]*model_name:[[:space:]]*//p' "${config}" | sed -e 's/[[:space:]]*$//')"
  [[ -n "${served}" ]] || { echo "no model_name entries found in litellm/config.yaml" >&2; return 1; }
  local candidates
  candidates="$(
    {
      grep -Eh '^[[:space:]]+model: ' "${PROFILE_DIR}/stage/litellm.yaml" "${PROFILE_DIR}/random/litellm.yaml"
      python3 -c '
import sys
import tomllib

with open(sys.argv[1], "rb") as handle:
    print("\n".join(tomllib.load(handle)["candidates"]))
' "${REPO_ROOT}/switchyard-api/switchyard.toml"
    } | sed -e 's/^[[:space:]]*model:[[:space:]]*//' -e 's/[[:space:]]*$//'
  )"
  [[ -n "${candidates}" ]] || { echo "no candidate names found in the profiles or the shim toml" >&2; return 1; }
  local candidate
  while IFS= read -r candidate; do
    printf '%s\n' "${served}" | grep -Fxq "${candidate}" || {
      printf 'FAIL: %s is not served by the main door (served: %s)\n' "${candidate}" "$(printf '%s\n' "${served}" | sort | tr '\n' ' ')" >&2
      return 1
    }
  done <<< "${candidates}"
}
