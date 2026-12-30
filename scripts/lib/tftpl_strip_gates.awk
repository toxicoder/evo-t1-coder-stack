# ## tftpl_strip_gates.awk — the gate stripper behind seed_render_grok_config
# in scripts/seed-dev-env.sh
#
# Drops the Terraform-template gates a contributor seed never turns on, so the
# rendered ~/.grok/config.toml carries no %{ ... } directive at all.
#
# Usage (the .tftpl source is named in ARGV; the substitutions stay in the
# caller's sed):
#   awk -v keep_context7=1 -f scripts/lib/tftpl_strip_gates.awk "${src}" | sed ...
#
# keep_context7 carries the verdict for the [mcp_servers.context7] block. Only
# the literal 1 keeps it, and the seed passes that when the lane can actually
# run (CONTEXT7_API_KEY is in the environment, or --context7-mcp was asked
# for). Any other value, and no -v at all, drops the block whole, so a keyless
# laptop keeps the pre-flag behaviour.
#
# keep_drawio carries the same verdict for the [mcp_servers.drawio] block: only
# the literal 1 keeps it, and the seed passes that when --drawio-mcp was asked
# for. Any other value, and no -v at all, drops the block whole, so a home that
# never asked for the lane keeps the pre-flag behaviour.
#
# drop_notifications is the contributor seed's flag. Only the literal 1 acts,
# and then the [ui.notifications] table is skipped whole, along with any
# [ui.notifications.sub] sub-table under it, up to but not including the next
# line that opens a table. The header match takes the blanks TOML allows around
# the brackets and a trailing comment: a spelling the parser still reads as that
# header has to drop out here too. //scripts:seed-dev-env passes that 1, and it
# renders the workspace twin into a laptop home, where a native terminal answers
# the protocol query and reports focus, so a pinned method/condition pair there
# takes OSC 777 away from a Ghostty and fires the bell at the window being
# watched. Any other value, and no -v at all, keeps the table, which is what
# every Coder workspace render gets.
#
# Invariants:
#   - The github_mcp and grok_config_extra blocks are always dropped whole.
#   - The fleet-note gate resolves to its bare line: the note is a push-time
#     artifact a seeded home never carries, so the if, the parenthesized body,
#     and the else drop, and the bare line under the else is what the caller's
#     sed then substitutes the derived width into.
#   - The search_mcp block loses its own if/endif lines but keeps its body; a
#     kept context7_mcp or drawio_mcp block is handled exactly the same way.
#   - Every %{endif~} is consumed, so a kept block never leaves a directive
#     behind.
#   - The notification skip rides its own flag, not the gate skip: a line is
#     dropped for that reason only under drop_notifications=1, and a line
#     already swallowed by a dropped gate never reaches it. With the flag
#     unset the output is byte-identical to the flag-less run.
#   - The [ui] theme gate is NOT one of the gates this program knows. Its value
#     is a caller's choice, not a capability probe, so the caller resolves it:
#     seed_render_grok_config in scripts/seed-dev-env.sh pairs this program with
#     a two-branch sed that keeps whichever branch GROK_THEME names and deletes
#     the other along with its gate lines. That is why the theme gate survives
#     this pass with its %{if~} and %{else~} lines still in place.

BEGIN { skip = 0; drop_ns = 0 }
/%\{if github_mcp~\}/ { skip = 1; next }
/%\{if context7_mcp~\}/ {
  # Kept blocks behave like search_mcp: the gate line goes, the body stays.
  if (keep_context7 == "1") { next }
  skip = 1
  next
}
/%\{if drawio_mcp~\}/ {
  # Same verdict rule as context7_mcp above: the caller's flag is the whole
  # question, and a kept block is search_mcp's shape.
  if (keep_drawio == "1") { next }
  skip = 1
  next
}
/%\{if grok_config_extra != ""~\}/ { skip = 1; next }
/%\{if search_mcp~\}/ { next }
# The fleet-width note gate resolves to its bare line for a contributor seed:
# the note is a push-time artifact (push-template forwards it beside the
# derived width) and a seeded laptop home never carries one. The if line, the
# parenthesized body, and the else line drop; the bare line under the else is
# the one the caller's sed substitutes the derived width into.
/%\{if grok_fleet_note != ""~\}/ { fleet_else = 1; next }
fleet_else && /%\{else~\}/ { fleet_else = 0; next }
fleet_else { next }
/%\{endif~\}/ {
  if (skip) { skip = 0; next }
  next
}
skip { next }
# The contributor seed's notification drop, kept below the gate rules so a line
# a dropped gate already swallowed never reaches it. The header opens the skip
# and the next line that opens a table closes it without being eaten, so the
# table's keys, its comments, and the blank line it leaves go with it. Both
# patterns read a header the way the parser does: blanks around the brackets and
# a trailing comment are still that header.
drop_notifications == "1" &&
  /^[[:space:]]*\[[[:space:]]*ui\.notifications(\.[A-Za-z_]+)*[[:space:]]*\][[:space:]]*([#].*)?$/ {
    drop_ns = 1; next
  }
drop_ns && /^[[:space:]]*\[/ { drop_ns = 0 }
drop_ns { next }
{ print }
