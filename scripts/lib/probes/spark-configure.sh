#!/bin/sh
# shellcheck shell=sh
#
# ## probes/spark-configure.sh — Print one Spark's qwen4-tensorfold unit facts and serve-dir recipe facts as key=value lines for one ssh round trip (POSIX probe; run with sh, never sourced by the remote)

# @function say
# Print one key=value line on the remote probe host.
# Globals:
#   None
# Arguments:
#   $1 - line to print
# Outputs:
#   The line on stdout
# Returns:
#   0
say() {
  printf '%s\n' "$1"
}
# SERVE_DIR is what the configure script sends for this box; RECIPE_DIR is the
# legacy name (the sandbox test still sets it), kept as the fallback only.
serve_root="${SERVE_DIR:-${RECIPE_DIR:-/nonexistent}}"
if [ -d "${serve_root}" ]; then
  serve_state=present
else
  serve_state=missing
fi
# The unit's state is a fact, never a gate: a box without a user session bus
# prints nothing, and the reader falls back to unmeasured instead of a guess.
unit_active="$(systemctl --user is-active "${UNIT:-qwen4-tensorfold}" 2>/dev/null || true)"
# The engine's aliveness is this box's own health port; with no curl the line
# stays out and the reader reports unmeasured, so a box without curl is never
# read as "engine down".
if command -v curl >/dev/null 2>&1; then
  if curl -s -o /dev/null -m 5 "http://127.0.0.1:${PORT:-8888}/health" 2>/dev/null; then
    engine_alive=present
  else
    engine_alive=missing
  fi
fi
if [ -d /dev/dri ]; then
  dri=present
else
  dri=missing
fi
disk_kb="$(df -Pbk / 2>/dev/null | tail -n 1 | awk '{print $4}')"
[ -n "${disk_kb}" ] || disk_kb=0
disk_gib="$(awk -v kb="${disk_kb}" 'BEGIN { printf "%.1f", kb / 1048576 }')"
mem_gib="$(awk '/MemAvailable/ { printf "%.1f", $2 / 1048576 }' /proc/meminfo 2>/dev/null)"
[ -n "${mem_gib}" ] || mem_gib=0
keys="PARALLEL CONTEXT PORT PROFILE SERVED_NAME SERVE_DIR UNIT"
say "serve_dir=${serve_state}"
# clone= is the legacy spelling of the same serve-dir fact, and a test still
# reads it, so both lines carry the same state.
say "clone=${serve_state}"
say "serve_root=${serve_root}"
say "unit_active=${unit_active}"
if [ -n "${engine_alive:-}" ]; then
  say "engine_alive=${engine_alive}"
fi
say "dri=${dri}"
say "disk_free_gib=${disk_gib}"
say "mem_free_gib=${mem_gib}"
if [ -f "${serve_root}/.env" ]; then
  say "env_file=present"
else
  say "env_file=missing"
fi
for key in $keys; do
  # Read the files as text, never source them: this body runs under `sh` on the
  # box, where one bad line in a hand-edited .env would abort the whole probe,
  # and the reason the repo's own env_get reads with sed instead of sourcing is
  # the same. The value keeps its quotes: want_value on the workstation reads
  # the same KEY=value syntax raw, so a quoted entry drifts against an unquoted
  # want instead of silently normalizing to it.
  value=""
  for recipe_file in "${serve_root}/scripts/config.sh" "${serve_root}/.env"; do
    if [ -f "${recipe_file}" ]; then
      found="$(sed -n "s|^${key}=||p" "${recipe_file}" 2>/dev/null | tail -n 1)"
      if [ -n "${found}" ]; then
        value="${found}"
      fi
    fi
  done
  [ -n "${value}" ] || value=NOTSET
  say "recipe.${key}=${value}"
done
say report_end
