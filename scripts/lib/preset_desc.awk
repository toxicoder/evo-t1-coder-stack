# ## preset_desc.awk — the preset description reader behind preset_desc_guard
# in scripts/push-template.sh
#
# Emits one tab-separated record per coder_workspace_preset block in a .tf file:
#   DESC\t<label>\t<name>\t<description>
#   SKIP\t<label>\t<name>\t
#   INTERP\t<label>\t<name>\t<description source>
#
# Usage (the .tf file is named in ARGV; the byte count and the 128-byte verdict
# stay in the shell, which reads the records with IFS=$'\t' read):
#   awk -f scripts/lib/preset_desc.awk "${f}"
#
# Invariants:
#   - A heredoc description cannot be measured from one line, so it is reported
#     as SKIP and left unchecked rather than guessed at.
#   - A description assembled with ${...} cannot be measured either: Coder
#     counts the string Terraform evaluates, not the source between the quotes,
#     so it is reported as INTERP and left unchecked rather than passed as
#     fitting. A lone $ that opens no interpolation stays checkable.
#   - Braces are counted on a copy of the line with every complete "..." span
#     removed first, so a brace that belongs to a string value moves the depth
#     neither way, and each line contributes the net of its opens over its
#     closes, so a closed block returns the depth to zero and the next preset
#     block in the same file opens a record of its own.
#   - name and description are read only at the preset's own depth, so a nested
#     block that carries either key cannot take the slot the guard measures.

BEGIN { depth = 0; label = ""; bname = ""; desc = ""; unchecked = ""; interp = "" }
function flush() {
  if (unchecked != "") printf "SKIP\t%s\t%s\t\n", label, bname
  else if (interp != "") printf "INTERP\t%s\t%s\t%s\n", label, bname, interp
  else if (desc != "") printf "DESC\t%s\t%s\t%s\n", label, bname, desc
  desc = ""; unchecked = ""; interp = ""
}
# Braces are counted on a copy of the line with every complete quoted span
# dropped first, so a brace inside a string value is not a brace the parser has
# to honour, and the line contributes its opens minus its closes: a self-closing
# line such as data "coder_provisioner" "me" {} is depth-neutral, and the block
# is over when that net balance reaches zero.
function net(s,   copy, o, c) { copy = s; gsub(/"[^"]*"/, "", copy); o = gsub(/{/, "", copy); c = gsub(/}/, "", copy); return o - c }
# The brace balance of whatever precedes `key` on the line: zero means the key
# sits in the preset block itself rather than inside a nested one.
function prefix_net(s, key,   at) { at = index(s, key); return (at > 0) ? net(substr(s, 1, at - 1)) : 0 }
depth == 0 {
  if (index($0, "\"coder_workspace_preset\"") > 0) {
    # Splitting on quotes: field 2 is the resource type, field 4 the block
    # label, with the text between the quotes as the odd-numbered fields.
    split($0, q, "\""); label = q[4]
    gsub(/^[ \t]+|[ \t]+$/, "", label)
    depth = net($0)
    bname = ""; desc = ""; unchecked = ""; interp = ""
  }
  next
}
{
  if ($0 ~ /^[ \t]*name[ \t]*=/ && bname == "" && depth == 1 && prefix_net($0, "name") == 0) {
    bname = $0; sub(/^[^=]*=[ \t]*/, "", bname); sub(/^"/, "", bname); sub(/"$/, "", bname)
  }
  if ($0 ~ /^[ \t]*description[ \t]*=/ && desc == "" && unchecked == "" && interp == "" && depth == 1 && prefix_net($0, "description") == 0) {
    value = $0; sub(/^[^=]*=[ \t]*/, "", value); sub(/^[ \t]*/, "", value)
    if (substr(value, 1, 2) == "<<") { unchecked = value }
    else {
      sub(/^"/, "", value); sub(/"$/, "", value)
      # ${...} is only a value once Terraform has evaluated it, so this source
      # text says nothing about the length Coder measures: hand the case to the
      # caller instead of judging it here.
      if (index(value, "${") > 0) { interp = value } else { desc = value }
    }
  }
  depth += net($0)
  if (depth <= 0) { flush(); depth = 0 }
}
END { if (depth > 0) flush() }
