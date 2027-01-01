# ## startup_size.awk - the composed-body reader behind startup_size_guard
# in scripts/push-template.sh
#
# The Coder agent execs coder_agent.startup_script, and every coder_script.script, as
# `bash -c <body>`, so each body travels as one argument to execve(2). Linux caps a
# single argument at MAX_ARG_STRLEN, 32 pages = 131072 bytes; past it the fork fails
# with E2BIG, the home directory never seeds, and the workspace banner reads "A startup
# script has failed". main.tf composes each body from one .tftpl plus the payloads it
# inlines, so the number that decides whether a workspace boots is a composed total.
#
# Emits one tab-separated record per inlining found in one main.tf:
#   <body>\t<payload name>    the body renders from that .tftpl and inlines the file,
#                             once per occurrence of its key in that .tftpl
#   <body>\tHEREDOC           the body is a heredoc, whose length this cannot measure
#   <body>\tOTHER             the body is neither a templatefile() nor a heredoc
#   <body>\tCLASH             two bodies render templates of the same name, so this
#                             reader cannot tell their arguments apart
#
# <body> is the basename of the .tftpl the body renders from, which is what tells two
# coder_script bodies apart. For the two unmeasurable kinds it is the label of the
# enclosing resource, of any resource type, or "?" when no resource line precedes the
# assignment.
#
# Usage (the main.tf is named in ARGV; the path resolution, the byte count and the
# verdict stay in the shell, which reads the records with IFS=$'\t' read):
#   awk -f scripts/lib/startup_size.awk "${main}"
# The occurrence count comes off the .tftpl each body renders from, read back from
# beside that main.tf, which is why the reader needs no argument but the file itself.
#
# Invariants:
#   - A payload inlined twice is printed twice, because its bytes travel twice. The
#     caller sums per body, so an argument that carries the same file twice is charged
#     for it twice.
#   - A keyed payload is printed once per occurrence of its `${key}` in the body's own
#     .tftpl, which is the number of times its bytes travel. main.tf names each key
#     once, so a key the template interpolates twice would otherwise be billed once
#     while the argument carries it twice. An occurrence preceded by another `$` is
#     `$${key}`, the escaped form: shell text inside the template rather than a
#     terraform reference, so it does not count, and a key the template never names
#     bills nothing. The template is the file this reader resolves the body from, read
#     beside the main.tf it was handed - the twin's own directory first, then
#     templates/common/ - and a body whose template is in neither has nothing to count
#     against, so it bills nothing.
#   - The template a body renders from arrives as a record of its own, since its bytes
#     occupy the argument as much as any payload it inlines.
#   - The block runs from `^  (startup_script|script) = templatefile(` to the next line
#     that is exactly `  })`. A coder_script body closes at two spaces, so a nested
#     templatefile() inside the startup map, which closes at four, cannot end it early.
#     A call that closes on its own line has no argument map and therefore no such
#     terminator: it is billed as the one line it is, because scanning on to the next
#     `  })` would bill the following resource's payloads to it.
#   - A `key = local.NAME` entry credits the one file that local's own assignment reads,
#     and stops there. Recursing into that file's block would count bytes the
#     independent parser in tests/bats/startup-script-size.bats does not, and the two
#     have to agree; no local's template inlines anything today.
#   - Bodies are recognised at exactly two spaces, which is terraform fmt output. A body
#     written at any other indent is invisible to this reader rather than reported, so
#     the twins have to stay formatted: scripts/validate.sh runs `terraform fmt -check`
#     over both of them, and skips that check only where terraform is absent.

BEGIN { res = "?" }

{ L[NR] = $0 }

END {
  i = 1
  while (i <= NR) {
    # Any resource header, not just coder_script: a body always sits inside one, and
    # remembering only coder_script would stamp an unmeasurable coder_agent body with
    # the name of whichever coder_script was read last.
    if (L[i] ~ /^resource "[A-Za-z0-9_-]+" "/) {
      res = L[i]
      sub(/^resource "[^"]*" "/, "", res)
      sub(/".*$/, "", res)
      i++
      continue
    }
    if (L[i] ~ /^  (startup_script|script) = templatefile\(/) {
      body = tmpl_of(L[i])
      if (body == "") {
        i++
        continue
      }
      # The body key is the template basename, so two bodies rendered from templates of
      # the same name would be summed as one argument. That over-counts rather than
      # under-counts, but it measures neither body honestly, so say so and let the
      # caller refuse instead of reporting a number nobody can act on.
      if (body in seenres) {
        print body "\tCLASH"
      }
      seenres[body] = res
      # The entries queued for this body, from here until the flush below.
      nfirst = nent + 1
      # A call that closes on its own line carries no argument map, so there is no
      # `  })` to stop at. Scanning on regardless would run past the resource and bill
      # the *next* body's inlined payloads to this one, which under-counts the next
      # body and over-counts this one, and neither number can be acted on.
      if (L[i] ~ /\)[[:space:]]*$/) {
        collect(L[i], body)
        emit_locals(L[i], body)
        flush(body)
        i++
        continue
      }
      j = i
      while (j <= NR && L[j] !~ /^  \}\)$/) {
        collect(L[j], body)
        emit_locals(L[j], body)
        j++
      }
      flush(body)
      i = j + 1
      continue
    }
    if (L[i] ~ /^  (startup_script|script) = <</) {
      print res "\tHEREDOC"
      # Step over the heredoc body. Leaving it in the top-level scan would read its
      # contents as template source, and a line that happens to look like an assignment
      # would bill bytes to a body that never carried them.
      delim = L[i]
      sub(/^  (startup_script|script) = <</, "", delim)
      sub(/^[-]?["']?/, "", delim)
      sub(/[[:space:]]+$/, "", delim)
      i++
      while (i <= NR && L[i] !~ ("^[[:space:]]*" delim "[[:space:]]*$")) {
        i++
      }
      i++
      continue
    }
    if (L[i] ~ /^  (startup_script|script) = /) {
      print res "\tOTHER"
      i++
      continue
    }
    i++
  }
}

# tmpl_of - the basename inside templatefile("${path.module}/NAME"), or "" when the
# line carries no such path.
function tmpl_of(line) {
  if (match(line, /\$\{path\.module\}\/[A-Za-z0-9._-]+"/)) {
    s = substr(line, RSTART, RLENGTH)
    sub(/^\$\{path\.module\}\//, "", s)
    sub(/"$/, "", s)
    return s
  }
  return ""
}

# collect - every ${path.module}/NAME quoted on this line, queued under the key it
# assigns.
function collect(line, body) {
  add_paths(line, body, key_of(line))
}

# add_paths - every ${path.module}/NAME this line quotes, under the key the caller
# holds for it. The key is passed in rather than read off the line because a
# `key = local.NAME` entry is billed under the map's key, not the one the local's own
# assignment writes.
function add_paths(line, body, key,   n, parts, k, t) {
  n = split(line, parts, "\"")
  for (k = 1; k <= n; k++) {
    if (parts[k] ~ /^\$\{path\.module\}\/[A-Za-z0-9._-]+$/) {
      t = parts[k]
      sub(/^\$\{path\.module\}\//, "", t)
      ekey[++nent] = key
      efile[nent] = t
    }
  }
}

# key_of - the map key a line of an argument map assigns, "" when it assigns none. The
# `  startup_script = templatefile(` line is the body's own template, whose bytes are
# in the argument whether or not the template names it, so it carries no key and is
# billed once by flush.
function key_of(line,   s) {
  if (line ~ /^  (startup_script|script) = /) {
    return ""
  }
  s = line
  sub(/^[[:space:]]*/, "", s)
  sub(/[[:space:]]*=.*$/, "", s)
  if (index(line, "=") > 0 && s ~ /^[A-Za-z_][A-Za-z0-9_]*$/) {
    return s
  }
  return ""
}

# flush - bill everything queued since nfirst for the body just read: an entry with no
# key once, and a keyed entry once per occurrence of its ${key} in that body's template.
function flush(body,   k, c, n) {
  for (k = nfirst; k <= nent; k++) {
    if (ekey[k] == "") {
      print body "\t" efile[k]
      continue
    }
    c = count_refs(body_src(body), ekey[k])
    for (n = 1; n <= c; n++) {
      print body "\t" efile[k]
    }
  }
}

# dir_of - the directory part of a path as it was named on the command line, "." when
# the path names no directory. FILENAME is what locates the body's own .tftpl, which
# sits beside the main.tf this reader was handed.
function dir_of(p,   n, parts, k, out) {
  n = split(p, parts, "/")
  out = ""
  for (k = 1; k < n; k++) {
    if (out == "" && parts[k] != "") {
      out = parts[k]
    } else {
      out = out "/" parts[k]
    }
  }
  return (out == "" ? (substr(p, 1, 1) == "/" ? "/" : ".") : out)
}

# body_src - the whole text of the .tftpl a body renders from, read once per name and
# cached: the twin's own directory wins, then templates/common/ beside it, the same
# order the caller resolves a payload in. A name in neither reads as "", so a body
# whose template cannot be found has nothing to count references in.
function body_src(body,   d, cand, line, txt, k) {
  if (body in bsrc) {
    return bsrc[body]
  }
  txt = ""
  d = dir_of(FILENAME)
  for (k = 1; k <= 2 && txt == ""; k++) {
    cand = (k == 1 ? d "/" body : dir_of(d) "/common/" body)
    while ((getline line < cand) > 0) {
      txt = txt line "\n"
    }
    close(cand)
  }
  bsrc[body] = txt
  return txt
}

# count_refs - how many times the body's template interpolates ${key}: one per
# occurrence of the literal, and an occurrence preceded by another `$` is the escaped
# `$${key}` form, shell text inside the template rather than a reference to it.
function count_refs(text, key,   s, at, n) {
  n = 0
  s = text
  while ((at = index(s, "${" key "}")) > 0) {
    if (at == 1 || substr(s, at - 1, 1) != "$") {
      n++
    }
    s = substr(s, at + length(key) + 3)
  }
  return n
}

# emit_locals - a `key = local.NAME` entry means the body carries whatever that local
# holds, so credit the single file the local's own assignment reads, under the map's
# own key. A `locals` entry sits at two spaces under terraform fmt; that form wins
# when the file has one, so a same-named key deeper in some other map cannot shadow the
# real local.
function emit_locals(line, body,   k, tok, key) {
  if (!match(line, /=[[:space:]]*local\.[A-Za-z0-9_]+/)) {
    return
  }
  tok = substr(line, RSTART, RLENGTH)
  sub(/.*local\./, "", tok)
  key = key_of(line)
  for (k = 1; k <= NR; k++) {
    if (L[k] ~ ("^  " tok "[[:space:]]*=") && L[k] ~ /path\.module/) {
      add_paths(L[k], body, key)
      return
    }
  }
  for (k = 1; k <= NR; k++) {
    if (L[k] ~ ("^[[:space:]]*" tok "[[:space:]]*=") && L[k] ~ /path\.module/) {
      add_paths(L[k], body, key)
      return
    }
  }
}
