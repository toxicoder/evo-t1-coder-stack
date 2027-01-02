#!/usr/bin/env bats
#
# ## awk.bats — unit coverage for the -f awk programs under scripts/lib
#
# Each program is run the way the shell function it backs runs it, against a
# fixture written under the bats temp directory: the shipped file is exercised,
# never a copy of its text.
#
# Usage: bazelisk test //tests:bats_awk_test   (from any cwd)
# Safety: no daemon, no network; writes only under the bats temp directory.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
AWK_LIB=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  AWK_LIB="${REPO_ROOT}/scripts/lib"
}

# ── scripts/lib/dockerfile_args.awk ─────────────────────────────────────────

@test "dockerfile_args: names mode lists every ARG name, continued lines included" {
  local dir="${BATS_TEST_TMPDIR}/df"
  mkdir -p "${dir}"
  printf '%s\n' \
    '# a comment that mentions ARG NOPE=0' \
    'ARG FOO=bar' \
    'ARG BAR=1 \' \
    '  BAZ=2' \
    'ARG TARGETARCH' >"${dir}/Dockerfile"

  run awk -f "${AWK_LIB}/dockerfile_args.awk" "${dir}/Dockerfile"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'FOO\nBAR\nBAZ\nTARGETARCH' ]

  # mode=names spelled out is the default, so it must answer identically.
  run awk -v mode=names -f "${AWK_LIB}/dockerfile_args.awk" "${dir}/Dockerfile"
  [ "${output}" = $'FOO\nBAR\nBAZ\nTARGETARCH' ]
}

@test "dockerfile_args: defaults mode prints KEY=value and omits a bare ARG" {
  local dir="${BATS_TEST_TMPDIR}/pins"
  mkdir -p "${dir}"
  printf '%s\n' \
    '# a comment that mentions ARG NOPE=0' \
    'ARG FOO=bar' \
    'ARG BAR=1 \' \
    '  BAZ=2' \
    'ARG TARGETARCH' >"${dir}/Dockerfile"

  run awk -v mode=defaults -f "${AWK_LIB}/dockerfile_args.awk" "${dir}/Dockerfile"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'FOO=bar\nBAR=1\nBAZ=2' ]
}

@test "dockerfile_args: names mode keeps only tokens whose name is the accepted character class" {
  local dir="${BATS_TEST_TMPDIR}/chars"
  mkdir -p "${dir}"
  # The class is [A-Z0-9_]+ with no anchor on the first character, so a digit may
  # lead; a lower-case letter, a hyphen or a dot ends the token and drops it.
  printf '%s\n' \
    'ARG lower=1' \
    'ARG Bad-Name=2' \
    'ARG dot.name=3' \
    'ARG 9LIVES=x' \
    'ARG _U_1=v' \
    'ARG OK=1' >"${dir}/Dockerfile"

  run awk -f "${AWK_LIB}/dockerfile_args.awk" "${dir}/Dockerfile"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'9LIVES\n_U_1\nOK' ]

  run awk -v mode=defaults -f "${AWK_LIB}/dockerfile_args.awk" "${dir}/Dockerfile"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'9LIVES=x\n_U_1=v\nOK=1' ]
}

@test "dockerfile_args: defaults mode trims the pair and prints an empty default" {
  local dir="${BATS_TEST_TMPDIR}/values"
  mkdir -p "${dir}"
  # defaults mode trims each side of the pair, so a padded name still reports;
  # names mode splits on = without trimming, so the same line has no valid name.
  printf '%s\n' 'ARG EMPTY=' 'ARG  SPACED = 1 ' 'ARG TAG=latest' >"${dir}/Dockerfile"

  run awk -v mode=defaults -f "${AWK_LIB}/dockerfile_args.awk" "${dir}/Dockerfile"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'EMPTY=\nSPACED= 1\nTAG=latest' ]

  run awk -f "${AWK_LIB}/dockerfile_args.awk" "${dir}/Dockerfile"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'EMPTY\nTAG' ]
}

@test "dockerfile_args: a tab separates ARG from its name just as a space does" {
  local dir="${BATS_TEST_TMPDIR}/tabs"
  mkdir -p "${dir}"
  printf '%b\n' 'ARG\tTABBED=2' 'ARG SPACED=3' >"${dir}/Dockerfile"

  run awk -f "${AWK_LIB}/dockerfile_args.awk" "${dir}/Dockerfile"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'TABBED\nSPACED' ]

  run awk -v mode=defaults -f "${AWK_LIB}/dockerfile_args.awk" "${dir}/Dockerfile"
  [ "${output}" = $'TABBED=2\nSPACED=3' ]
}

@test "dockerfile_args: only a leading ARG opens the block, so a passing mention is not an arg" {
  local dir="${BATS_TEST_TMPDIR}/lead"
  mkdir -p "${dir}"
  printf '%s\n' \
    'FROM scratch' \
    'RUN echo ARG NOPE=0' \
    '' \
    'ARG Z=9' >"${dir}/Dockerfile"

  run awk -f "${AWK_LIB}/dockerfile_args.awk" "${dir}/Dockerfile"
  [ "${status}" -eq 0 ]
  [ "${output}" = 'Z' ]

  run awk -v mode=defaults -f "${AWK_LIB}/dockerfile_args.awk" "${dir}/Dockerfile"
  [ "${output}" = 'Z=9' ]
}

@test "dockerfile_args: a comment inside a continued block is skipped without closing it" {
  local dir="${BATS_TEST_TMPDIR}/contcomment"
  mkdir -p "${dir}"
  printf '%s\n' 'ARG A=1 \' '  # NOT_AN_ARG=2' '  B=2' 'ARG C=3' >"${dir}/Dockerfile"

  run awk -f "${AWK_LIB}/dockerfile_args.awk" "${dir}/Dockerfile"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'A\nB\nC' ]
}

@test "dockerfile_args: blanks after the continuation backslash still continue the block" {
  local dir="${BATS_TEST_TMPDIR}/contspace"
  mkdir -p "${dir}"
  {
    printf '%s%s\n' 'ARG A=1 \' '  '
    printf '%s\n' '  B=2' 'ARG C=3\' 'ARG D=4'
  } >"${dir}/Dockerfile"

  run awk -f "${AWK_LIB}/dockerfile_args.awk" "${dir}/Dockerfile"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'A\nB\nC\nD' ]

  # The backslash glued to the value ends the block, so D opens one of its own.
  run awk -v mode=defaults -f "${AWK_LIB}/dockerfile_args.awk" "${dir}/Dockerfile"
  [ "${output}" = $'A=1\nB=2\nC=3\nD=4' ]
}

@test "dockerfile_args: an empty Dockerfile prints nothing in either mode" {
  local dir="${BATS_TEST_TMPDIR}/emptydf"
  mkdir -p "${dir}"
  : >"${dir}/Dockerfile"

  run awk -f "${AWK_LIB}/dockerfile_args.awk" "${dir}/Dockerfile"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]

  run awk -v mode=defaults -f "${AWK_LIB}/dockerfile_args.awk" "${dir}/Dockerfile"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

# ── scripts/lib/env_set_key.awk ─────────────────────────────────────────────

@test "env_set_key: rewrites the matching KEY= line and leaves the neighbours alone" {
  local f="${BATS_TEST_TMPDIR}/live.env"
  printf '%s\n' '# the token' 'KEY=change-me' 'PREFIX_KEY=nope' 'OTHER=keep' >"${f}"

  run env UCKEY=KEY UCVAL=keepme-secret awk -f "${AWK_LIB}/env_set_key.awk" "${f}"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'# the token\nKEY=keepme-secret\nPREFIX_KEY=nope\nOTHER=keep' ]

  # The value arrives through ENVIRON, so metacharacters are data: no shell
  # re-parse and no substitution escaping can touch them.
  run env UCKEY=KEY UCVAL='a$&b"c' awk -f "${AWK_LIB}/env_set_key.awk" "${f}"
  [ "${status}" -eq 0 ]
  printf '%s\n' "${output}" | grep -qxF 'KEY=a$&b"c'

  # A key the file never assigns is simply absent from the output.
  run env UCKEY=ABSENT UCVAL=x awk -f "${AWK_LIB}/env_set_key.awk" "${f}"
  [ "${output}" = $'# the token\nKEY=change-me\nPREFIX_KEY=nope\nOTHER=keep' ]
}

@test "env_set_key: every assignment of the key is rewritten, in order, not just the first" {
  local f="${BATS_TEST_TMPDIR}/repeat.env"
  printf '%s\n' 'KEY=a' 'X=1' 'KEY=b' >"${f}"

  run env UCKEY=KEY UCVAL=NEW awk -f "${AWK_LIB}/env_set_key.awk" "${f}"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'KEY=NEW\nX=1\nKEY=NEW' ]
}

@test "env_set_key: a key that only prefixes the line is not the key" {
  local f="${BATS_TEST_TMPDIR}/prefix.env"
  printf '%s\n' 'KEY=a' 'KEYWORD=keep' >"${f}"

  # "KE" is a prefix of the key name, so no line starts with "KE=".
  run env UCKEY=KE UCVAL=x awk -f "${AWK_LIB}/env_set_key.awk" "${f}"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'KEY=a\nKEYWORD=keep' ]
}

@test "env_set_key: a name with no = is not an assignment" {
  local f="${BATS_TEST_TMPDIR}/bare.env"
  printf '%s\n' 'KEY' 'KEY=a' >"${f}"

  run env UCKEY=KEY UCVAL=v awk -f "${AWK_LIB}/env_set_key.awk" "${f}"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'KEY\nKEY=v' ]
}

@test "env_set_key: an unset UCKEY rewrites only a line that already opens with =" {
  local f="${BATS_TEST_TMPDIR}/nokey.env"
  printf '%s\n' 'FOO=1' '=weird' 'BAR=2' >"${f}"

  # An empty UCKEY makes the needle just "=", so an anonymous line is the only
  # one whose column-1 prefix matches; ordinary assignments pass through.
  run env -u UCKEY -u UCVAL awk -f "${AWK_LIB}/env_set_key.awk" "${f}"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'FOO=1\n=\nBAR=2' ]
}

@test "env_set_key: an unset UCVAL writes the key with an empty value" {
  local f="${BATS_TEST_TMPDIR}/noval.env"
  printf '%s\n' 'FOO=1' 'BAR=2' >"${f}"

  run env -u UCVAL UCKEY=FOO awk -f "${AWK_LIB}/env_set_key.awk" "${f}"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'FOO=\nBAR=2' ]
}

@test "env_set_key: a value holding a newline is data, so it splits the line" {
  local f="${BATS_TEST_TMPDIR}/newline.env"
  printf '%s\n' 'KEY=a' 'X=1' >"${f}"

  run env UCKEY=KEY UCVAL=$'one\ntwo' awk -f "${AWK_LIB}/env_set_key.awk" "${f}"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'KEY=one\ntwo\nX=1' ]
}

@test "env_set_key: a CRLF file keeps its CRs on every line but the one rewritten" {
  local f="${BATS_TEST_TMPDIR}/crlf.env"
  printf '%b\n' 'KEY=a\r' 'X=1\r' >"${f}"

  # The match is on the KEY= prefix, so the CR that rode the old value goes with
  # it; the neighbours keep theirs.
  run env UCKEY=KEY UCVAL=NEW awk -f "${AWK_LIB}/env_set_key.awk" "${f}"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'KEY=NEW\nX=1\r' ]
}

@test "env_set_key: an empty file yields no output" {
  local f="${BATS_TEST_TMPDIR}/empty.env"
  : >"${f}"

  run env UCKEY=KEY UCVAL=v awk -f "${AWK_LIB}/env_set_key.awk" "${f}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

# ── scripts/lib/key_comment.awk ─────────────────────────────────────────────

@test "key_comment: prints the comment block that touches the key and nothing else" {
  local f="${BATS_TEST_TMPDIR}/twin.example"
  printf '%s\n' \
    '# An explanation.' \
    '# A second line.' \
    '' \
    '# The key explained.' \
    '# Its second line.' \
    'SOLO_KEY=one' \
    'SOLO2=two' \
    '# A comment for the key below.' \
    'THREE=3' >"${f}"

  run awk -v want=SOLO_KEY -f "${AWK_LIB}/key_comment.awk" "${f}"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'# The key explained.\n# Its second line.' ]

  # The gap above SOLO2 means it carries no explanation of its own, and
  # scanning stopped at its line, so neither block around it leaks in.
  run awk -v want=SOLO2 -f "${AWK_LIB}/key_comment.awk" "${f}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "key_comment: with no want= the first line that opens with = ends the scan" {
  local f="${BATS_TEST_TMPDIR}/nowant"
  printf '%s\n' '# lead' '=stray' '# after' 'K=1' >"${f}"

  # want defaults to empty, so the needle is "=" and only an anonymous line
  # matches it at column 1.
  run awk -f "${AWK_LIB}/key_comment.awk" "${f}"
  [ "${status}" -eq 0 ]
  [ "${output}" = '# lead' ]
}

@test "key_comment: a key the file never assigns leaves the last run standing" {
  local f="${BATS_TEST_TMPDIR}/nokey"
  printf '%s\n' '# first block' '' '# tail block' >"${f}"

  # Nothing ever exits the scan, so the run still open at EOF is the answer.
  run awk -v want=GONE -f "${AWK_LIB}/key_comment.awk" "${f}"
  [ "${status}" -eq 0 ]
  [ "${output}" = '# tail block' ]
}

@test "key_comment: a comment above a longer-named key does not leak to the shorter one" {
  local f="${BATS_TEST_TMPDIR}/longer"
  printf '%s\n' '# belongs to KEY2' 'KEY2=v' 'KEY=1' >"${f}"

  # "KEY2=v" does not begin with "KEY=", so it is just a non-comment line and it
  # resets the run before the real key is reached.
  run awk -v want=KEY -f "${AWK_LIB}/key_comment.awk" "${f}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "key_comment: a key on the first line ends the scan before any comment is kept" {
  local f="${BATS_TEST_TMPDIR}/first"
  printf '%s\n' 'KEY=1' '# below the key' >"${f}"

  run awk -v want=KEY -f "${AWK_LIB}/key_comment.awk" "${f}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "key_comment: a CRLF key line still ends the scan" {
  local f="${BATS_TEST_TMPDIR}/crlf"
  printf '%b\n' 'KEY=1\r' '# below\r' >"${f}"

  # The CR rides the value, so the "KEY=" prefix match is unaffected.
  run awk -v want=KEY -f "${AWK_LIB}/key_comment.awk" "${f}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "key_comment: a non-comment line between block and key empties the answer" {
  local f="${BATS_TEST_TMPDIR}/between"
  printf '%s\n' '# b1' 'OTHER=1' '# b2' 'KEY=1' >"${f}"

  run awk -v want=KEY -f "${AWK_LIB}/key_comment.awk" "${f}"
  [ "${status}" -eq 0 ]
  [ "${output}" = '# b2' ]
}

@test "key_comment: an empty file prints nothing" {
  local f="${BATS_TEST_TMPDIR}/emptyblock"
  : >"${f}"

  run awk -v want=KEY -f "${AWK_LIB}/key_comment.awk" "${f}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

# ── scripts/lib/tftpl_strip_gates.awk ───────────────────────────────────────

# strip_gates_fixture <path> -- one gated block per lane, in the shipped gate
# spelling, so the three keep/drop tests below read the same source.
strip_gates_fixture() {
  printf '%s\n' \
    'top = true' \
    '%{if github_mcp~}' \
    '[mcp_servers.github]' \
    'url = "https://api.githubcopilot.com/mcp/"' \
    '%{endif~}' \
    '%{if context7_mcp~}' \
    '[mcp_servers.context7]' \
    'command = "mcp-cache-proxy"' \
    '%{endif~}' \
    '%{if search_mcp~}' \
    '[mcp_servers.searxng]' \
    'command = "searxng"' \
    '%{endif~}' \
    'footer = 1' \
    '%{if grok_config_extra != ""~}' \
    '${grok_config_extra}' \
    '%{endif~}' >"$1"
}

@test "tftpl_strip_gates: with no keep_context7 the github and context7 blocks go and the search body stays" {
  local src="${BATS_TEST_TMPDIR}/config.toml.tftpl"
  strip_gates_fixture "${src}"

  run awk -f "${AWK_LIB}/tftpl_strip_gates.awk" "${src}"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'top = true\n[mcp_servers.searxng]\ncommand = "searxng"\nfooter = 1' ]
  # Every directive is consumed, kept block or not.
  [[ "${output}" != *'%{'* ]]
}

@test "tftpl_strip_gates: keep_context7=1 keeps that body the way search_mcp is kept" {
  local src="${BATS_TEST_TMPDIR}/keep7.tftpl"
  printf '%s\n' \
    'top = true' \
    '%{if github_mcp~}' \
    '[mcp_servers.github]' \
    '%{endif~}' \
    '%{if context7_mcp~}' \
    '[mcp_servers.context7]' \
    'command = "mcp-cache-proxy"' \
    'env = { CONTEXT7_API_KEY = "$CONTEXT7_API_KEY" }' \
    '%{endif~}' \
    '%{if search_mcp~}' \
    '[mcp_servers.searxng]' \
    '%{endif~}' >"${src}"

  run awk -v keep_context7=1 -f "${AWK_LIB}/tftpl_strip_gates.awk" "${src}"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'top = true\n[mcp_servers.context7]\ncommand = "mcp-cache-proxy"\nenv = { CONTEXT7_API_KEY = "$CONTEXT7_API_KEY" }\n[mcp_servers.searxng]' ]
  # Kept block, and still no directive anywhere.
  [[ "${output}" != *'%{'* ]]
  [[ "${output}" != *'mcp_servers.github'* ]]
}

@test "tftpl_strip_gates: keep_context7 only keeps the block for the literal 1" {
  local src="${BATS_TEST_TMPDIR}/keep7off.tftpl"
  printf '%s\n' \
    'top = true' \
    '%{if context7_mcp~}' \
    '[mcp_servers.context7]' \
    '%{endif~}' \
    'footer = 1' >"${src}"

  local value
  for value in 0 yes true ''; do
    run awk -v keep_context7="${value}" -f "${AWK_LIB}/tftpl_strip_gates.awk" "${src}"
    [ "${status}" -eq 0 ]
    [ "${output}" = $'top = true\nfooter = 1' ]
  done
}

@test "tftpl_strip_gates: keep_context7=1 keeps the context7 body and drops only its directives" {
  local src="${BATS_TEST_TMPDIR}/keep.tftpl"
  strip_gates_fixture "${src}"

  run awk -v keep_context7=1 -f "${AWK_LIB}/tftpl_strip_gates.awk" "${src}"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'top = true\n[mcp_servers.context7]\ncommand = "mcp-cache-proxy"\n[mcp_servers.searxng]\ncommand = "searxng"\nfooter = 1' ]
  # The kept block is handled exactly like search_mcp: gate lines gone, body
  # verbatim, and github still dropped whole.
  [[ "${output}" != *'%{'* ]]
  [[ "${output}" != *'mcp_servers.github'* ]]
  [[ "${output}" != *'grok_config_extra'* ]]
}

@test "tftpl_strip_gates: a keep_context7 that is not the literal 1 drops the block" {
  local src="${BATS_TEST_TMPDIR}/keepfail.tftpl"
  local value dropped
  strip_gates_fixture "${src}"
  dropped=$'top = true\n[mcp_servers.searxng]\ncommand = "searxng"\nfooter = 1'

  # Only "1" keeps the lane, so a keyless home cannot keep it by accident.
  for value in 0 00 1.0 1x yes true ''; do
    run awk -v keep_context7="${value}" -f "${AWK_LIB}/tftpl_strip_gates.awk" "${src}"
    [ "${status}" -eq 0 ]
    if [ "${output}" != "${dropped}" ]; then
      printf 'FAIL: keep_context7=%s kept something: [%s]\n' "${value}" "${output}" >&2
      return 1
    fi
  done
}

@test "tftpl_strip_gates: keep_drawio=1 keeps that body the way search_mcp is kept" {
  local src="${BATS_TEST_TMPDIR}/keepdrawio.tftpl"
  printf '%s\n' \
    'top = true' \
    '%{if github_mcp~}' \
    '[mcp_servers.github]' \
    '%{endif~}' \
    '%{if context7_mcp~}' \
    '[mcp_servers.context7]' \
    '%{endif~}' \
    '%{if drawio_mcp~}' \
    '[mcp_servers.drawio]' \
    'command = "/opt/npm-global/bin/drawio-mcp"' \
    'enabled = true' \
    '' \
    '[mcp_servers.drawio.env]' \
    'DRAWIO_BASE_URL = "${drawio_url}"' \
    '%{endif~}' \
    '%{if search_mcp~}' \
    '[mcp_servers.searxng]' \
    '%{endif~}' >"${src}"

  # The drawio verdict is its own flag: with only keep_drawio set the context7
  # block still goes, so neither lane keeps itself on the other lane's answer.
  run awk -v keep_drawio=1 -f "${AWK_LIB}/tftpl_strip_gates.awk" "${src}"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'top = true\n[mcp_servers.drawio]\ncommand = "/opt/npm-global/bin/drawio-mcp"\nenabled = true\n\n[mcp_servers.drawio.env]\nDRAWIO_BASE_URL = "${drawio_url}"\n[mcp_servers.searxng]' ]
  # Kept block, and still no directive anywhere.
  [[ "${output}" != *'%{'* ]]
  [[ "${output}" != *'mcp_servers.github'* ]]
  [[ "${output}" != *'mcp_servers.context7'* ]]
}

@test "tftpl_strip_gates: a drawio gate with no keep_drawio drops the block whole" {
  local src="${BATS_TEST_TMPDIR}/drawioleak.tftpl"
  printf '%s\n' \
    'top = true' \
    '%{if drawio_mcp~}' \
    '[mcp_servers.drawio]' \
    'command = "/opt/npm-global/bin/drawio-mcp"' \
    '%{endif~}' \
    'footer = 1' >"${src}"

  # The leak a known gate closes: an unrecognised %{if~} line falls through to
  # the final print while its %{endif~} is still consumed, so the seeded config
  # carries the directive and the body it opened with nothing to close it.
  run awk -f "${AWK_LIB}/tftpl_strip_gates.awk" "${src}"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'top = true\nfooter = 1' ]
  [[ "${output}" != *'%{'* ]]
  [[ "${output}" != *'mcp_servers.drawio'* ]]
}

@test "tftpl_strip_gates: keep_drawio only keeps the block for the literal 1" {
  local src="${BATS_TEST_TMPDIR}/keepdrawioff.tftpl"
  printf '%s\n' \
    'top = true' \
    '%{if drawio_mcp~}' \
    '[mcp_servers.drawio]' \
    '%{endif~}' \
    'footer = 1' >"${src}"

  # Only "1" keeps the lane, so a home that never asked for it cannot keep it by
  # accident: every other spelling drops the block and leaves no directive.
  local value
  for value in 0 00 1.0 1x yes true ''; do
    run awk -v keep_drawio="${value}" -f "${AWK_LIB}/tftpl_strip_gates.awk" "${src}"
    [ "${status}" -eq 0 ]
    [ "${output}" = $'top = true\nfooter = 1' ]
  done
}

@test "tftpl_strip_gates: a directive that is not the shipped spelling is content" {
  local src="${BATS_TEST_TMPDIR}/nearmiss.tftpl"
  printf '%s\n' \
    'a' \
    '%{ endif }' \
    '%{if grok_config_extra != "" }' \
    '${grok_config_extra}' \
    'b' >"${src}"

  # No trailing ~, so neither the endif rule nor the extra gate matches and both
  # lines are ordinary text.
  run awk -f "${AWK_LIB}/tftpl_strip_gates.awk" "${src}"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'a\n%{ endif }\n%{if grok_config_extra != "" }\n${grok_config_extra}\nb' ]
}

@test "tftpl_strip_gates: an unknown gate stays and only its endif is consumed" {
  local src="${BATS_TEST_TMPDIR}/unknown.tftpl"
  printf '%s\n' '%{if other_mcp~}' 'body' '%{endif~}' 'tail' >"${src}"

  run awk -f "${AWK_LIB}/tftpl_strip_gates.awk" "${src}"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'%{if other_mcp~}\nbody\ntail' ]
}

@test "tftpl_strip_gates: the ui theme gate is left for the caller to resolve" {
  local src="${BATS_TEST_TMPDIR}/theme.tftpl"
  printf '%s\n' \
    '[ui]' \
    'theme = "${grok_theme}"' \
    '%{if grok_theme == "auto"~}' \
    'auto_dark_theme = "groknight"' \
    'auto_light_theme = "grokday"' \
    '' \
    '%{else~}' \
    '' \
    '%{endif~}' \
    '[models]' >"${src}"

  # The theme is a per-workspace parameter, not a capability probe, so no -v here
  # could name the right branch: this program has to leave both gate lines in
  # place for seed_render_grok_config's two-branch sed to resolve. Teaching it one
  # branch is the drift that would silently ship the other theme to every home.
  run awk -f "${AWK_LIB}/tftpl_strip_gates.awk" "${src}"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'[ui]\ntheme = "${grok_theme}"\n%{if grok_theme == "auto"~}\nauto_dark_theme = "groknight"\nauto_light_theme = "grokday"\n\n%{else~}\n\n[models]' ]
}

# notif_fixture <path> -- the [ui.notifications] shape the workspace twin ships,
# with a comment block, a sub-table, and the blank lines a TOML reader ignores.
notif_fixture() {
  printf '%s\n' \
    '[ui]' \
    'theme = "grokbuild"' \
    'permission_mode = "always-approve"' \
    '' \
    '[ui.notifications]' \
    '# why the workspace pins it' \
    'method = "bel"' \
    'condition = "always"' \
    '' \
    '[ui.notifications.profiles]' \
    'work = "bel"' \
    '' \
    '[models]' \
    'agent = "agent"' >"$1"
}

@test "tftpl_strip_gates: drop_notifications=1 drops the table to the next header and stops there" {
  local src="${BATS_TEST_TMPDIR}/notif.tftpl"
  notif_fixture "${src}"

  # The header opens the skip and the next line starting with [ closes it
  # without being eaten, so the table's comments, its sub-table, and the blank
  # lines around it all go while [models] and the [ui] keys stay.
  run awk -v drop_notifications=1 -f "${AWK_LIB}/tftpl_strip_gates.awk" "${src}"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'[ui]\ntheme = "grokbuild"\npermission_mode = "always-approve"\n\n[models]\nagent = "agent"' ]
  [[ "${output}" != *'ui.notifications'* ]]
  [[ "${output}" != *'method = "bel"'* ]]

  # The header regex is anchored and specific: a table whose name merely starts
  # with ui.notifications is content, not the table, so it stays.
  printf '%s\n' 'a = 1' '[ui.notificationsExtra]' 'b = 2' >"${src}"
  run awk -v drop_notifications=1 -f "${AWK_LIB}/tftpl_strip_gates.awk" "${src}"
  [ "${output}" = $'a = 1\n[ui.notificationsExtra]\nb = 2' ]
}

@test "tftpl_strip_gates: a header the parser still reads as that table drops too" {
  # TOML ignores the blanks around the brackets and reads a trailing # as a
  # comment, so all four spellings declare the same table. A match narrower than
  # the parser is how method = "bel" reaches a laptop home carrying `auto`.
  local src="${BATS_TEST_TMPDIR}/notifspell.tftpl" spelling
  for spelling in '[ui.notifications] # pinned by the stack' \
    '  [ui.notifications]' '[ ui.notifications ]' '[ ui.notifications ] # spaced'; do
    printf '%s\n' '[ui]' 'theme = "grokbuild"' "${spelling}" 'method = "bel"' \
      '[models]' 'agent = "agent"' >"${src}"
    run awk -v drop_notifications=1 -f "${AWK_LIB}/tftpl_strip_gates.awk" "${src}"
    [ "${status}" -eq 0 ]
    if [[ "${output}" == *'ui.notifications'* || "${output}" == *'method = "bel"'* ]]; then
      printf 'FAIL: the flag kept a table whose header reads %s:\n%s\n' \
        "${spelling}" "${output}" >&2
      return 1
    fi
    [ "${output}" = $'[ui]\ntheme = "grokbuild"\n[models]\nagent = "agent"' ]
  done
}

@test "tftpl_strip_gates: drop_notifications unset or not the literal 1 keeps every byte" {
  local src="${BATS_TEST_TMPDIR}/notifkeep.tftpl" value expected
  notif_fixture "${src}"
  expected="$(cat "${src}")"

  # The workspace renders get the table, so the flag's absence has to be the
  # whole file unchanged -- not just the header surviving.
  run awk -f "${AWK_LIB}/tftpl_strip_gates.awk" "${src}"
  [ "${status}" -eq 0 ]
  [ "${output}" = "${expected}" ]

  for value in 0 yes '' 11; do
    run awk -v drop_notifications="${value}" -f "${AWK_LIB}/tftpl_strip_gates.awk" "${src}"
    [ "${status}" -eq 0 ]
    [ "${output}" = "${expected}" ]
  done
}

@test "tftpl_strip_gates: an endif with no open gate is consumed silently" {
  local src="${BATS_TEST_TMPDIR}/orphan.tftpl"
  printf '%s\n' '%{endif~}' 'only' >"${src}"

  run awk -f "${AWK_LIB}/tftpl_strip_gates.awk" "${src}"
  [ "${status}" -eq 0 ]
  [ "${output}" = 'only' ]
}

@test "tftpl_strip_gates: a dropped block with no endif swallows the rest of the file" {
  local src="${BATS_TEST_TMPDIR}/unterminated.tftpl"
  printf '%s\n' 'head' '%{if github_mcp~}' 'x' 'y' 'tail' >"${src}"

  # skip is never cleared, which is the guard that makes an unterminated gate
  # fail closed rather than emit the block.
  run awk -f "${AWK_LIB}/tftpl_strip_gates.awk" "${src}"
  [ "${status}" -eq 0 ]
  [ "${output}" = 'head' ]
}

@test "tftpl_strip_gates: a gate nested in a kept block is dropped to its own endif" {
  local src="${BATS_TEST_TMPDIR}/nested.tftpl"
  printf '%s\n' \
    '%{if search_mcp~}' 'a' '%{if github_mcp~}' 'b' '%{endif~}' 'c' '%{endif~}' >"${src}"

  run awk -f "${AWK_LIB}/tftpl_strip_gates.awk" "${src}"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'a\nc' ]
}

@test "tftpl_strip_gates: the first endif of a dropped pair ends the skip" {
  local src="${BATS_TEST_TMPDIR}/pair.tftpl"
  printf '%s\n' \
    '%{if github_mcp~}' 'x' '%{if context7_mcp~}' 'y' '%{endif~}' 'z' '%{endif~}' >"${src}"

  # One skip flag, so the inner endif closes the outer skip and z survives: the
  # seed templates never nest the dropped gates, which is what keeps this safe.
  run awk -f "${AWK_LIB}/tftpl_strip_gates.awk" "${src}"
  [ "${status}" -eq 0 ]
  [ "${output}" = 'z' ]
}

@test "tftpl_strip_gates: an empty source produces no output" {
  local src="${BATS_TEST_TMPDIR}/empty.tftpl"
  : >"${src}"

  run awk -f "${AWK_LIB}/tftpl_strip_gates.awk" "${src}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

# ── scripts/lib/preset_desc.awk ─────────────────────────────────────────────

# preset_records <file.tf> — split the program's tab-separated records the way
# preset_desc_guard splits them and print one kind:label:name:value per line, so
# the record shape is part of what the test below asserts.
preset_records() {
  local kind label name value
  while IFS=$'\t' read -r kind label name value; do
    case "${kind}" in
      DESC) printf '%s:%s:%s:%s\n' "${kind}" "${label}" "${name}" "${value}" ;;
      SKIP) printf '%s:%s:%s\n' "${kind}" "${label}" "${name}" ;;
      # A `${...}` description is measured by Coder from the string Terraform
      # evaluates, so the program reports it rather than the source length it can
      # see. The source travels in the fourth field for the push-time note.
      INTERP) printf '%s:%s:%s:%s\n' "${kind}" "${label}" "${name}" "${value}" ;;
      *) fail "unexpected record kind: ${kind}" ;;
    esac
  done < <(awk -f "${AWK_LIB}/preset_desc.awk" "$1")
}

@test "preset_desc: a quoted description comes back DESC and a heredoc comes back SKIP" {
  local dir="${BATS_TEST_TMPDIR}/tpl"
  mkdir -p "${dir}"
  # One preset per file, which is how the guard drives the program: it runs it
  # once per .tf file, so each fixture states its own case.
  printf '%s\n' \
    'data "coder_workspace_preset" "quick" {' \
    '  name        = "fast"' \
    '  description = "Small preset"' \
    '  parameters = {' \
    '    (data.coder_parameter.workspace_image.name) = "evo-t1-dev:latest"' \
    '  }' \
    '}' >"${dir}/quick.tf"
  printf '%s\n' \
    'data "coder_workspace_preset" "long" {' \
    '  name = "wide"' \
    '  description = <<-EOT' \
    '    A description spread over' \
    '    more than one line' \
    '  EOT' \
    '}' >"${dir}/wide.tf"

  run preset_records "${dir}/quick.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = "DESC:quick:fast:Small preset" ]

  # A heredoc cannot be measured from one line, so it is reported unchecked.
  run preset_records "${dir}/wide.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = "SKIP:long:wide" ]
}

@test "preset_desc: an interpolated description comes back INTERP, and a lone dollar still measures" {
  local dir="${BATS_TEST_TMPDIR}/interp"
  mkdir -p "${dir}"
  # The defect this record kind exists for: the guard counted the bytes between the
  # quotes, so a description assembled from an expression passed a check Coder runs
  # against the evaluated string. Reporting it as DESC would be a silent pass, and
  # a template like that plans clean, so nothing else would ever say so.
  printf '%s\n' \
    'data "coder_workspace_preset" "dyn" {' \
    '  name        = "dynamic"' \
    '  description = "Choose a preset: ${local.blurb}"' \
    '}' >"${dir}/dyn.tf"
  # A dollar that is not an interpolation is ordinary text and stays measurable:
  # refusing it would leave every price-shaped description unchecked for nothing.
  printf '%s\n' \
    'data "coder_workspace_preset" "cash" {' \
    '  name        = "dollar"' \
    '  description = "Saves $5 a day"' \
    '}' >"${dir}/cash.tf"

  run preset_records "${dir}/dyn.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = 'INTERP:dyn:dynamic:Choose a preset: ${local.blurb}' ]

  run preset_records "${dir}/cash.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = 'DESC:cash:dollar:Saves $5 a day' ]
}

@test "preset_desc: a block still open at EOF is flushed there" {
  local dir="${BATS_TEST_TMPDIR}/unterminated"
  mkdir -p "${dir}"
  printf '%s\n' \
    'data "coder_workspace_preset" "un" {' \
    '  name = "n1"' \
    '  description = "d1"' >"${dir}/un.tf"

  run preset_records "${dir}/un.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = "DESC:un:n1:d1" ]
}

@test "preset_desc: a block with neither name nor description reports no record" {
  local dir="${BATS_TEST_TMPDIR}/barer"
  mkdir -p "${dir}"
  printf '%s\n' \
    'data "coder_workspace_preset" "bare" {' \
    '  parameters = {' \
    '    (data.coder_parameter.workspace_image.name) = "img"' \
    '  }' \
    '}' >"${dir}/bare.tf"

  # Nothing measurable was seen, so flush() prints neither DESC nor SKIP.
  run preset_records "${dir}/bare.tf"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "preset_desc: a name with no description is not a record either" {
  local dir="${BATS_TEST_TMPDIR}/nameonly"
  mkdir -p "${dir}"
  printf '%s\n' \
    'data "coder_workspace_preset" "n" {' \
    '  name = "only-name"' \
    '}' >"${dir}/n.tf"

  run preset_records "${dir}/n.tf"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "preset_desc: a description with no name is reported with an empty name field" {
  local dir="${BATS_TEST_TMPDIR}/desconly"
  mkdir -p "${dir}"
  printf '%s\n' \
    'data "coder_workspace_preset" "d" {' \
    '  description = "only desc"' \
    '}' >"${dir}/d.tf"

  # Compared as raw bytes: IFS-tab read would collapse the empty name field and
  # the caller could not tell "no name" from "no description".
  run awk -f "${AWK_LIB}/preset_desc.awk" "${dir}/d.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'DESC\td\t\tonly desc' ]
}

@test "preset_desc: the first name and the first description win a repeated assignment" {
  local dir="${BATS_TEST_TMPDIR}/repeat"
  mkdir -p "${dir}"
  printf '%s\n' \
    'data "coder_workspace_preset" "r" {' \
    '  name = "first"' \
    '  name = "second"' \
    '  description = "d1"' \
    '  description = "d2"' \
    '}' >"${dir}/r.tf"

  run preset_records "${dir}/r.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = "DESC:r:first:d1" ]
}

@test "preset_desc: a quoted description after a heredoc is ignored, the record stays SKIP" {
  local dir="${BATS_TEST_TMPDIR}/heredocfirst"
  mkdir -p "${dir}"
  printf '%s\n' \
    'data "coder_workspace_preset" "h" {' \
    '  name = "n"' \
    '  description = <<EOT' \
    '    plain heredoc' \
    '  EOT' \
    '  description = "too late"' \
    '}' >"${dir}/h.tf"

  # Once a description is flagged unchecked the guard stops looking, so the
  # heredoc verdict cannot be overwritten by a later one-line value.
  run preset_records "${dir}/h.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = "SKIP:h:n" ]
}

@test "preset_desc: a resource block that is not a preset is skipped entirely" {
  local dir="${BATS_TEST_TMPDIR}/notpreset"
  mkdir -p "${dir}"
  printf '%s\n' \
    'data "coder_parameter" "notpreset" {' \
    '  name = "nope"' \
    '  description = "must not be read"' \
    '}' \
    'data "coder_workspace_preset" "p" {' \
    '  name = "pn"' \
    '  description = "pd"' \
    '}' >"${dir}/p.tf"

  run preset_records "${dir}/p.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = "DESC:p:pn:pd" ]
}

@test "preset_desc: a brace inside the quoted value still yields one record" {
  local dir="${BATS_TEST_TMPDIR}/brace"
  mkdir -p "${dir}"
  printf '%s\n' \
    'data "coder_workspace_preset" "q" {' \
    '  name = "n1"' \
    '  description = "a } brace"' \
    '}' \
    '}' >"${dir}/q.tf"

  run preset_records "${dir}/q.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = "DESC:q:n1:a } brace" ]
}

@test "preset_desc: two presets in one file report both, in the order they appear" {
  local dir="${BATS_TEST_TMPDIR}/two"
  mkdir -p "${dir}"
  printf '%s\n' \
    'data "coder_workspace_preset" "two" {' \
    '  name = "a"' \
    '  description = "da"' \
    '}' \
    'data "coder_workspace_preset" "one" {' \
    '  name = "b"' \
    '  description = "db"' \
    '}' >"${dir}/two.tf"

  # Each line contributes its opens minus its closes, so the brace that closes
  # the first block returns the depth to zero and the second header opens a
  # block of its own: the guard is shown every preset a .tf file holds.
  run preset_records "${dir}/two.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'DESC:two:a:da\nDESC:one:b:db' ]
}

@test "preset_desc: a self-closing block before or inside a preset does not hold it open" {
  local dir="${BATS_TEST_TMPDIR}/selfclose"
  mkdir -p "${dir}"
  printf '%s\n' \
    'data "coder_provisioner" "me" {}' \
    'data "coder_workspace_preset" "first" {' \
    '  name = "a"' \
    '  labels = {}' \
    '  description = "da"' \
    '}' \
    'data "coder_workspace_preset" "second" {' \
    '  name = "b"' \
    '  description = "db"' \
    '}' >"${dir}/selfclose.tf"

  # The one-line {} block is the shape that made the old counter climb: it added
  # two to a depth that never came back down, so the close never fired and only
  # the first preset of a file was ever read. Its opens and closes now net to
  # nothing, so both blocks report whether that line sits above or inside one.
  run preset_records "${dir}/selfclose.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'DESC:first:a:da\nDESC:second:b:db' ]
}

@test "preset_desc: the second preset of a file is reported, heredoc form included" {
  local dir="${BATS_TEST_TMPDIR}/second"
  mkdir -p "${dir}"
  printf '%s\n' \
    'data "coder_workspace_preset" "first" {' \
    '  name = "a"' \
    '  description = "da"' \
    '}' \
    'data "coder_workspace_preset" "second" {' \
    '  name = "b"' \
    '  description = <<-EOT' \
    '    a description over two lines' \
    '  EOT' \
    '}' >"${dir}/second.tf"

  # The over-long description the guard exists for can sit in any block of the
  # file, so the record for a block after the first has to reach the guard too:
  # the heredoc here is reported SKIP, not lost with its own block.
  run preset_records "${dir}/second.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'DESC:first:a:da\nSKIP:second:b' ]
}

@test "preset_desc: a brace inside the value neither closes the block nor holds it open" {
  local dir="${BATS_TEST_TMPDIR}/brace-value"
  mkdir -p "${dir}"
  # Counting a brace wherever it appears, the opening brace in this prose leaves
  # the block permanently open, so every preset after it goes unmeasured and the
  # over-long description the guard exists for slips through in silence.
  printf '%s\n' \
    'data "coder_workspace_preset" "opener" {' \
    '  name        = "a"' \
    '  description = "a brace { inside the prose"' \
    '}' \
    'data "coder_workspace_preset" "next" {' \
    '  name        = "b"' \
    '  description = "the one the guard actually needs to measure"' \
    '}' >"${dir}/open-brace.tf"
  run preset_records "${dir}/open-brace.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'DESC:opener:a:a brace { inside the prose\nDESC:next:b:the one the guard actually needs to measure' ]

  # The mirror case: the closing brace in a nested quoted label ends the block
  # early, and because the parser reads nothing at depth 0 the preset's own
  # description, still to come, is never captured at all.
  printf '%s\n' \
    'data "coder_workspace_preset" "closer" {' \
    '  name        = "a"' \
    '  parameters  = { label = "a } b" }' \
    '  description = "the description that must still be measured"' \
    '}' \
    'data "coder_workspace_preset" "later" {' \
    '  name        = "b"' \
    '  description = "short"' \
    '}' >"${dir}/close-brace.tf"
  run preset_records "${dir}/close-brace.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'DESC:closer:a:the description that must still be measured\nDESC:later:b:short' ]
}

@test "preset_desc: a nested block's own name and description cannot take the slot" {
  local dir="${BATS_TEST_TMPDIR}/nested-key"
  mkdir -p "${dir}"
  printf '%s\n' \
    'data "coder_workspace_preset" "nested" {' \
    '  parameters = {' \
    '    name        = "wrong"' \
    '    description = "tiny"' \
    '  }' \
    '  name        = "right"' \
    '  description = "the description Coder will measure against its limit"' \
    '}' \
    'data "coder_workspace_preset" "sameline" {' \
    '  parameters = { description = "also wrong" }' \
    '  name        = "second"' \
    '  description = "measured from the preset block itself"' \
    '}' >"${dir}/nested-key.tf"

  # The first description line the parser met used to win wherever it sat, so a
  # nested key handed the guard a short string and the preset's real, possibly
  # over-long, description went unmeasured. Only the block's own depth counts.
  run preset_records "${dir}/nested-key.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'DESC:nested:right:the description Coder will measure against its limit\nDESC:sameline:second:measured from the preset block itself' ]
}

@test "preset_desc: tab-indented and tight assignments both parse" {
  local dir="${BATS_TEST_TMPDIR}/indent"
  mkdir -p "${dir}"
  printf '%s\n' 'data "coder_workspace_preset" "t" {' >"${dir}/t.tf"
  printf '%b\n' '\tname = "tabname"' '\tdescription = "tabdesc"' '}' >>"${dir}/t.tf"
  printf '%s\n' 'data "coder_workspace_preset" "s" {' '  name="tight"' '  description="tight desc"' '}' \
    >"${dir}/s.tf"

  run preset_records "${dir}/t.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = "DESC:t:tabname:tabdesc" ]

  run preset_records "${dir}/s.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = "DESC:s:tight:tight desc" ]
}

@test "preset_desc: an equals sign inside the value survives" {
  local dir="${BATS_TEST_TMPDIR}/equals"
  mkdir -p "${dir}"
  printf '%s\n' \
    'data "coder_workspace_preset" "e" {' \
    '  name = "n"' \
    '  description = "k=v"' \
    '}' >"${dir}/e.tf"

  # Only the first = splits the assignment, so the value keeps its own.
  run preset_records "${dir}/e.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = "DESC:e:n:k=v" ]
}

@test "preset_desc: an empty .tf file reports nothing" {
  local dir="${BATS_TEST_TMPDIR}/emptytf"
  mkdir -p "${dir}"
  : >"${dir}/empty.tf"

  run preset_records "${dir}/empty.tf"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

# ── scripts/lib/suspended_engines.awk ───────────────────────────────────────
#
# This reader is the only thing that turns a SearXNG reply's
# "unresponsive_engines" key into the words an operator acts on, so the shapes
# it has to survive are the shapes SearXNG has actually shipped. Silence is a
# real answer here: it means "this reply blames no engine".

# body_write <name> <content> - one reply body under the temp dir.
body_write() {
  printf '%s\n' "$2" >"${BATS_TEST_TMPDIR}/$1"
  printf '%s' "${BATS_TEST_TMPDIR}/$1"
}

@test "suspended_engines: the list-of-lists shape gives one name and reason per line" {
  local body
  body="$(body_write lol.json '{"results":[],"unresponsive_engines":[["brave","too many requests"],["duckduckgo","CAPTCHA"]]}')"

  run awk -f "${AWK_LIB}/suspended_engines.awk" "${body}"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'brave\ttoo many requests\nduckduckgo\tcaptcha' ]
}

@test "suspended_engines: the map shape reads the same as the list shape" {
  # SearXNG has shipped both encodings for this key. Pairing the raw split
  # indices instead of the quoted strings is the bug this test exists for: it
  # reads the commas and colons as reasons.
  local body
  body="$(body_write map.json '{"results":[],"unresponsive_engines":{"bing":"HTTP error 429"}}')"

  run awk -f "${AWK_LIB}/suspended_engines.awk" "${body}"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'bing\thttp error 429' ]
}

@test "suspended_engines: the Suspended prefix is dropped so the caller can dedupe" {
  # "Suspended: too many requests" and "too many requests" are the same park,
  # and the caller pools them with sort -u.
  local body
  body="$(body_write susp.json '{"results":[],"unresponsive_engines":[["brave","Suspended: too many requests"]]}')"

  run awk -f "${AWK_LIB}/suspended_engines.awk" "${body}"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'brave\ttoo many requests' ]
}

@test "suspended_engines: every entry of a long list is read, not just the first" {
  # Cutting the value at the first "]" instead of "]]" drops everything after
  # the first inner list, which would silently under-report the park.
  local body
  body="$(body_write three.json '{"results":[],"unresponsive_engines":[["a","x"],["b","y"],["c","z"]]}')"

  run awk -f "${AWK_LIB}/suspended_engines.awk" "${body}"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'a\tx\nb\ty\nc\tz' ]
}

@test "suspended_engines: an empty list or map answers nothing" {
  local body
  body="$(body_write emptyl.json '{"results":[{"url":"http://a"}],"unresponsive_engines":[]}')"
  run awk -f "${AWK_LIB}/suspended_engines.awk" "${body}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]

  body="$(body_write emptym.json '{"results":[],"unresponsive_engines":{}}')"
  run awk -f "${AWK_LIB}/suspended_engines.awk" "${body}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "suspended_engines: a body that is not an envelope answers nothing" {
  # A proxy error page or a truncated body must read as "no engine blamed", not
  # as a parse failure and not as a fabricated engine.
  local body
  body="$(body_write html.html '<html><body>Bad Gateway</body></html>')"
  run awk -f "${AWK_LIB}/suspended_engines.awk" "${body}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]

  body="$(body_write absent.json '{"results":[{"url":"http://a"}]}')"
  run awk -f "${AWK_LIB}/suspended_engines.awk" "${body}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]

  run awk -f "${AWK_LIB}/suspended_engines.awk" /dev/null
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "suspended_engines: a pretty-printed body across lines still reads" {
  # curl writes the body verbatim and SearXNG may indent it, so the reader
  # joins the input rather than matching line by line.
  local dir="${BATS_TEST_TMPDIR}/pretty"
  mkdir -p "${dir}"
  printf '%s\n' '{"results": [],' '  "unresponsive_engines": [' '    ["mojeek", "Timed out"]' '  ]}' >"${dir}/pretty.json"

  run awk -f "${AWK_LIB}/suspended_engines.awk" "${dir}/pretty.json"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'mojeek\ttimed out' ]
}

# ── scripts/lib/startup_size.awk ────────────────────────────────────────────
#
# This reader is the count startup_size_guard in scripts/push-template.sh sums,
# and every body it reports short is a workspace that dies at its own banner
# with "A startup script has failed" once the composed argument passes the
# kernel's per-argument cap. The fixtures are synthetic, one behaviour each: the
# shipped main.tf files are long enough that a regression measured over them
# would not say which rule broke.

# startup_size_records <main.tf> - split the program's tab-separated records the
# way startup_size_guard splits them and print one body:name per line, so the
# record shape is part of what the tests below assert.
startup_size_records() {
  local body name extra
  while IFS=$'\t' read -r body name extra; do
    # The guard reads each record into exactly two variables, so an empty field
    # or a third one is a record it would charge to the wrong body in silence.
    if [ -z "${body}" ] || [ -z "${name}" ] || [ -n "${extra}" ]; then
      fail "unexpected record shape: [${body}] [${name}] [${extra}]"
    fi
    printf '%s:%s\n' "${body}" "${name}"
  done < <(awk -f "${AWK_LIB}/startup_size.awk" "$1")
}

@test "startup_size: a templatefile body reports itself, then each payload it inlines" {
  local dir="${BATS_TEST_TMPDIR}/self"
  mkdir -p "${dir}"
  printf '%s\n' \
    'resource "coder_agent" "dev" {' \
    '  startup_script = templatefile("${path.module}/startup.sh.tftpl", {' \
    '    rationale = file("${path.module}/rationale.md")' \
    '    helper    = "${path.module}/helper.sh"' \
    '  })' \
    '}' >"${dir}/main.tf"

  # A keyed payload bills once per ${key} the body's own template interpolates, so the
  # fixture tree is real: with no startup.sh.tftpl on disk there is nothing to count
  # against, and both payloads bill nothing.
  printf '%s\n' \
    '#!/usr/bin/env bash' \
    'cat "${rationale}"' \
    '. "${helper}"' >"${dir}/startup.sh.tftpl"

  # The template leads its own list on purpose: the bytes of startup.sh.tftpl sit
  # in the execve argument beside every payload it renders, so the budget has to
  # pay for them as well. A map entry with no path (the agent_label lines the
  # real files carry) contributes nothing, which is why none is listed here.
  run startup_size_records "${dir}/main.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'startup.sh.tftpl:startup.sh.tftpl\nstartup.sh.tftpl:rationale.md\nstartup.sh.tftpl:helper.sh' ]
}

@test "startup_size: two coder_script bodies each get their own records" {
  local dir="${BATS_TEST_TMPDIR}/bodies"
  mkdir -p "${dir}"
  printf '%s\n' \
    'resource "coder_script" "alpha" {' \
    '  script = templatefile("${path.module}/alpha.sh.tftpl", {' \
    '    one = file("${path.module}/one.md")' \
    '  })' \
    '}' \
    'resource "coder_script" "beta" {' \
    '  script = templatefile("${path.module}/beta.sh.tftpl", {' \
    '    two = file("${path.module}/two.md")' \
    '  })' \
    '}' >"${dir}/main.tf"

  # Each body is billed against its own template, so each carries the one key its map
  # stages: a template that never interpolates a key bills that payload nothing.
  printf '%s\n' 'cat "${one}"' >"${dir}/alpha.sh.tftpl"
  printf '%s\n' 'cat "${two}"' >"${dir}/beta.sh.tftpl"

  # This per-body split is the reason the program exists at all: the agent execs
  # each body as its own bash -c argument, so each has its own ceiling. One fat
  # body must not soak up the budget of the thin one listed after it, and no
  # payload may be credited to the neighbour instead.
  run startup_size_records "${dir}/main.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'alpha.sh.tftpl:alpha.sh.tftpl\nalpha.sh.tftpl:one.md\nbeta.sh.tftpl:beta.sh.tftpl\nbeta.sh.tftpl:two.md' ]
}

@test "startup_size: a nested templatefile closing at four spaces does not end the outer body" {
  local dir="${BATS_TEST_TMPDIR}/nested"
  mkdir -p "${dir}"
  printf '%s\n' \
    'resource "coder_agent" "dev" {' \
    '  startup_script = templatefile("${path.module}/startup.sh.tftpl", {' \
    '    agent_label = "dev"' \
    '    grok_config = templatefile("${path.module}/grok-config.toml.tftpl", {' \
    '      model = "gpt"' \
    '    })' \
    '    late_payload = file("${path.module}/late.md")' \
    '  })' \
    '}' >"${dir}/main.tf"

  # The nested file is a payload of the outer map, never a body of its own, so the one
  # template that decides the count is the outer one: it interpolates both keys.
  printf '%s\n' \
    'cat "${grok_config}"' \
    'cat "${late_payload}"' >"${dir}/startup.sh.tftpl"

  # The map's own two-space closer is the only thing allowed to end the block. A
  # nested templatefile() inside the startup map closes at four spaces, so that
  # line is just another entry of the outer map. Were it honoured, the payload
  # listed after it would leave the argument uncounted, and an under-count is the
  # failure that ships a workspace too big to boot.
  run startup_size_records "${dir}/main.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'startup.sh.tftpl:startup.sh.tftpl\nstartup.sh.tftpl:grok-config.toml.tftpl\nstartup.sh.tftpl:late.md' ]
}

@test "startup_size: a payload inlined by two variables is reported twice" {
  local dir="${BATS_TEST_TMPDIR}/twice"
  mkdir -p "${dir}"
  printf '%s\n' \
    'resource "coder_agent" "dev" {' \
    '  startup_script = templatefile("${path.module}/startup.sh.tftpl", {' \
    '    agents_md   = file("${path.module}/GROK_BUILD_AGENTS.md")' \
    '    agents_copy = chomp(file("${path.module}/GROK_BUILD_AGENTS.md"))' \
    '  })' \
    '}' >"${dir}/main.tf"

  # The two entries interpolate on two separate lines, which is the shape the reader
  # bills per use: the template names both keys, so GROK_BUILD_AGENTS.md is printed
  # twice, once for each line that renders it.
  printf '%s\n' \
    'cat "${agents_md}"' \
    'cat "${agents_copy}"' >"${dir}/startup.sh.tftpl"

  # Deduplicating here would understate the argument: the same bytes are rendered
  # into two map entries, so they cross execve(2) twice and the guard sums what it
  # is handed, once per record.
  run startup_size_records "${dir}/main.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'startup.sh.tftpl:startup.sh.tftpl\nstartup.sh.tftpl:GROK_BUILD_AGENTS.md\nstartup.sh.tftpl:GROK_BUILD_AGENTS.md' ]
}

@test "startup_size: a key the template interpolates twice bills its payload twice" {
  local dir="${BATS_TEST_TMPDIR}/one-key-twice"
  mkdir -p "${dir}"
  printf '%s\n' \
    'resource "coder_script" "settings" {' \
    '  script = templatefile("${path.module}/settings.sh.tftpl", {' \
    '    user_settings_new = file("${path.module}/user-settings.json")' \
    '  })' \
    '}' >"${dir}/main.tf"

  # The argument map names this key once, so the template is the only record that the
  # bytes travel twice: main.tf bills one entry while execve(2) carries the file twice.
  printf '%s\n' \
    '#!/usr/bin/env bash' \
    'cat "${user_settings_new}"' \
    '. "${user_settings_new}"' >"${dir}/settings.sh.tftpl"

  # Unlike the fixture above, one map entry renders one file twice, so a count taken
  # off main.tf charges those bytes once while execve(2) carries them twice, and the
  # guard waves a body that is over the cap by the difference.
  run startup_size_records "${dir}/main.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'settings.sh.tftpl:settings.sh.tftpl\nsettings.sh.tftpl:user-settings.json\nsettings.sh.tftpl:user-settings.json' ]
}

@test "startup_size: an escaped occurrence is shell text and bills nothing" {
  local dir="${BATS_TEST_TMPDIR}/escaped-key"
  mkdir -p "${dir}"
  printf '%s\n' \
    'resource "coder_script" "settings" {' \
    '  script = templatefile("${path.module}/settings.sh.tftpl", {' \
    '    user_settings_new = file("${path.module}/user-settings.json")' \
    '  })' \
    '}' >"${dir}/main.tf"

  # The shape both shipped twins actually hold: the merge temp is written $${key}, which
  # terraform leaves as shell text instead of interpolating, so the payload never
  # reaches the argument. Both templates carry that form five times apiece and no bare
  # ${user_settings_new} at all.
  printf '%s\n' \
    '#!/usr/bin/env bash' \
    'out="$${user_settings_new}.m"' \
    'mv -f "$${user_settings_new}.m" "$${user_settings_new}"' \
    'rm -f "$${user_settings_new}.m"' >"${dir}/settings.sh.tftpl"

  # The body travels; the keyed payload does not. A parser that billed the map entry
  # instead of the occurrences would charge a file the render never carries.
  run startup_size_records "${dir}/main.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = "settings.sh.tftpl:settings.sh.tftpl" ]
}

@test "startup_size: a heredoc body reports HEREDOC under its resource label" {
  local dir="${BATS_TEST_TMPDIR}/heredoc"
  mkdir -p "${dir}"
  printf '%s\n' \
    'resource "coder_script" "seed" {' \
    '  script = <<EOF' \
    'echo seeded' \
    'EOF' \
    '}' >"${dir}/main.tf"

  # A heredoc has no length any line reader can know, so it is named rather than
  # measured and the guard turns it into a note instead of a verdict. The body
  # lines are deliberately not scanned: one that looked like an assignment must
  # not invent a second record for a body that already reported itself.
  run startup_size_records "${dir}/main.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = "seed:HEREDOC" ]
}

@test "startup_size: a body that is neither templatefile nor heredoc reports OTHER" {
  local dir="${BATS_TEST_TMPDIR}/other"
  mkdir -p "${dir}"
  printf '%s\n' \
    'resource "coder_script" "plain" {' \
    '  script = local.body_from_var' \
    '}' \
    'resource "coder_script" "lit" {' \
    '  script = "echo hi"' \
    '}' >"${dir}/main.tf"

  # A local or a literal is a string this reader cannot resolve to bytes; calling
  # it OTHER keeps it a note rather than a silent zero-length body.
  run startup_size_records "${dir}/main.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'plain:OTHER\nlit:OTHER' ]

  # With no coder_script line above it there is no label to name the body by, so
  # the record says "?" instead of dropping the body and its note with it.
  printf '%s\n' '  startup_script = "bare"' >"${dir}/labelless.tf"
  run startup_size_records "${dir}/labelless.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = "?:OTHER" ]
}

@test "startup_size: a local.NAME entry credits the one file that local reads" {
  local dir="${BATS_TEST_TMPDIR}/locals"
  mkdir -p "${dir}"
  printf '%s\n' \
    'resource "coder_agent" "dev" {' \
    '  startup_script = templatefile("${path.module}/startup.sh.tftpl", {' \
    '    vscode_settings = local.vscode_settings' \
    '    noise           = local.no_path_local' \
    '  })' \
    '}' \
    'locals {' \
    '  vscode_settings = templatefile("${path.module}/settings.json.tftpl", {' \
    '    theme = "dark"' \
    '  })' \
    '  no_path_local = "just a string"' \
    '}' >"${dir}/main.tf"

  # The credit is billed under the map's own key, so the key the template interpolates
  # is the map's, not the local's: startup.sh.tftpl asks for ${vscode_settings}.
  printf '%s\n' 'cat "${vscode_settings}"' >"${dir}/startup.sh.tftpl"

  # The map entry says the body carries whatever that local holds, so the file the
  # local reads is charged to the body even though the map names no path itself.
  # The search stops at the first assignment and does not recurse into the local's
  # own block: the independent parser in tests/bats/startup-script-size.bats stops
  # there too, and the two have to agree. The second local names no
  # ${path.module} path, so it contributes nothing.
  run startup_size_records "${dir}/main.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'startup.sh.tftpl:startup.sh.tftpl\nstartup.sh.tftpl:settings.json.tftpl' ]
}

@test "startup_size: a templatefile with no path.module path reports nothing" {
  local dir="${BATS_TEST_TMPDIR}/nopath"
  mkdir -p "${dir}"
  printf '%s\n' \
    'resource "coder_script" "baremod" {' \
    '  script = templatefile("${path.module}", {' \
    '    payload = file("${path.module}/inside.md")' \
    '  })' \
    '}' \
    'resource "coder_script" "fromvar" {' \
    '  script = templatefile(var.body_path, {' \
    '    payload = file("${path.module}/inside2.md")' \
    '  })' \
    '}' >"${dir}/main.tf"

  # A body whose template cannot be named cannot be measured, so the whole block is
  # skipped rather than guessed at: "${path.module}" alone has no basename, and a
  # templatefile() driven by a variable names no file at all. Emitting the entries
  # under a fabricated body would charge those bytes to a file the guard then goes
  # looking for and dies on.
  run startup_size_records "${dir}/main.tf"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "startup_size: a block with no two-space closer runs to EOF and over-reports" {
  local dir="${BATS_TEST_TMPDIR}/runaway"
  mkdir -p "${dir}"
  printf '%s\n' \
    'resource "coder_script" "broken" {' \
    '  script = templatefile("${path.module}/broken.sh.tftpl", {' \
    '    a = file("${path.module}/a.md")' \
    '    })' \
    '}' \
    'resource "coder_script" "neighbour" {' \
    '  script = templatefile("${path.module}/neighbour.sh.tftpl", {' \
    '    b = file("${path.module}/b.md")' \
    '  })' \
    '}' >"${dir}/main.tf"

  # Both keys are counted against the broken body's own template, since that is the one
  # body the neighbour's records were charged to: ${a} and ${b} each render once there.
  printf '%s\n' \
    'cat "${a}"' \
    'cat "${b}"' >"${dir}/broken.sh.tftpl"

  # Pin the two-space boundary from the other side: this first block mis-indents its
  # closer to four spaces, so nothing ends it until the neighbour's own two-space
  # `})`, and the neighbour's template and payload land on the broken body. That is
  # the direction the reader is meant to fail in. A malformed block that stopped
  # early would drop those bytes and the guard would wave the template through;
  # over-reporting charges them to a body, keeps the total honest, and the note
  # lands somewhere a reviewer will look.
  run startup_size_records "${dir}/main.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'broken.sh.tftpl:broken.sh.tftpl\nbroken.sh.tftpl:a.md\nbroken.sh.tftpl:neighbour.sh.tftpl\nbroken.sh.tftpl:b.md' ]
}

@test "startup_size: two bodies rendered from same-named templates report CLASH" {
  local dir="${BATS_TEST_TMPDIR}/clash"
  mkdir -p "${dir}"
  printf '%s\n' \
    'resource "coder_script" "one" {' \
    '  script = templatefile("${path.module}/same.sh.tftpl", {' \
    '    a = file("${path.module}/a.md")' \
    '  })' \
    '}' \
    'resource "coder_script" "two" {' \
    '  script = templatefile("${path.module}/same.sh.tftpl", {' \
    '    b = file("${path.module}/b.md")' \
    '  })' \
    '}' >"${dir}/main.tf"

  # The body key is the template basename, so both bodies key on same.sh.tftpl and the
  # guard would sum two separate execve arguments into one total. That over-counts, but
  # it measures neither body honestly, so the reader names the collision and the caller
  # refuses the push rather than reporting a number nobody can act on.
  run startup_size_records "${dir}/main.tf"
  [ "${status}" -eq 0 ]
  [ "$(printf '%s\n' "${output}" | grep -c '^same\.sh\.tftpl:CLASH$')" -eq 1 ] || {
    printf 'FAIL: no CLASH record for the colliding body, got:\n%s\n' "${output}" >&2
    return 1
  }
}

@test "startup_size: a heredoc body is stepped over rather than re-scanned" {
  local dir="${BATS_TEST_TMPDIR}/heredoc-scan"
  mkdir -p "${dir}"
  printf '%s\n' \
    'resource "coder_script" "h" {' \
    '  script = <<EOF' \
    'echo one' \
    '  script = templatefile("${path.module}/ghost.tftpl", {})' \
    'EOF' \
    '}' >"${dir}/main.tf"

  # The line inside the heredoc only looks like a body assignment. Stepping to the
  # delimiter is what keeps it out of the top-level scan: charging ghost.tftpl to a body
  # that never carried it would inflate a total and refuse a template that boots.
  run startup_size_records "${dir}/main.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = "h:HEREDOC" ]
}

@test "startup_size: an unmeasurable body takes its label from any resource type" {
  local dir="${BATS_TEST_TMPDIR}/label-any-resource"
  mkdir -p "${dir}"
  printf '%s\n' \
    'resource "coder_script" "seed" {' \
    '  script = templatefile("${path.module}/seed.sh.tftpl", {})' \
    '  })' \
    '}' \
    'resource "coder_agent" "dev" {' \
    '  startup_script = "echo hi"' \
    '}' >"${dir}/main.tf"

  # Tracking only coder_script headers would stamp this coder_agent body with "seed",
  # the last coder_script read, and a note about it would point a reviewer at the wrong
  # resource. Any resource header updates the label, so the body is named by where it
  # actually sits.
  run startup_size_records "${dir}/main.tf"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'seed.sh.tftpl:seed.sh.tftpl\ndev:OTHER' ]
}
