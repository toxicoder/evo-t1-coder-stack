#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## host-state.bats - hermetic coverage for scripts/lib/host_state.sh.
#
# Three host leftovers this lib owns: a resolv.conf that only names Tailscale
# MagicDNS (git pull then dies with Could not resolve host: github.com), a
# Docker-created directory or root-owned file in Bazel's runfiles tree (the
# next bazelisk run dies creating prod-stack.runfiles on evo-t1.svg), and a host
# that ships no /etc/timezone or /etc/localtime while the coder service
# bind-mounts both read-only with create_host_path: false (compose up then dies
# mid-create with bind source path does not exist, which names no remedy). The
# last one gained a second half: Ubuntu 26.04 retires /etc/timezone outright, so
# host_timezone_bind_source grows a stack-owned stand-in and the pre-flight is
# left explaining only what no stand-in can cover.
#
# The fourth thing this lib speaks about is not a leftover it repairs but a promise
# it only reports: host_reboot_scheduled_report says out loud, before a bring-up,
# that systemd already has this box scheduled to go down, or that apt's unattended
# upgrade is allowed to reboot it. It never blocks, and it stays silent on a host
# that made neither promise.
#
# Usage: bazelisk test //tests:bats_host_state_test   (from any cwd)
# Safety: hermetic. Writes only under the per-test scratch; no daemon, no
# sudo, no real /etc/resolv.conf, no real /etc/timezone or /etc/localtime, no real
# ~/.local/state, no real /run/systemd/shutdown/scheduled and no real
# /etc/apt/apt.conf.d (every case that can read or grow one names a scratch tree).

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  # shellcheck source=/dev/null
  source "${REPO_ROOT}/scripts/lib/common.sh"
  # shellcheck source=/dev/null
  source "${REPO_ROOT}/scripts/lib/host_state.sh"
  unset SETUP_SKIP_DNS SETUP_DNS_DRY_RUN SETUP_DNS_OS SETUP_DNS_LOOKUP \
    SETUP_RESOLV_CONF SETUP_RESOLVED_DROPIN || true
  # The clock checks take their three paths from these, so a HOST_* the developer's
  # own shell happens to export must never point a case at a tree it never built.
  # STACK_TIMEZONE_SOURCE is what the stand-in exports and HOST_TIMEZONE_FALLBACK_DIR
  # is where it lands: a leaked source would have a case judge a stand-in another run
  # left behind, and a leaked fallback dir would write under the real ~/.local/state.
  unset HOST_TIMEZONE_FILE HOST_LOCALTIME_LINK HOST_ZONEINFO_DIR \
    STACK_TIMEZONE_SOURCE HOST_TIMEZONE_FALLBACK_DIR || true
  # Same reason for the two reboot seams: with no argument a report reads the pending
  # shutdown file and the apt conf dir these name, and a HOST_* the operator's own
  # shell exported would have a case judge the host instead of its scratch. Every
  # reboot case below still passes both paths explicitly.
  unset HOST_SHUTDOWN_SCHEDULED_FILE HOST_APT_CONF_DIR || true
}

@test "host_state: host_nameservers reads nameserver lines and skips comments" {
  local file="${BATS_TEST_TMPDIR}/resolv.conf"
  printf 'search example.test\nnameserver 100.100.100.100\n# nameserver 1.1.1.1\nnameserver 8.8.8.8\n' \
    >"${file}"

  run --separate-stderr host_nameservers "${file}"
  [ "${status}" -eq 0 ]
  assert_match "magicdns is listed" '^100\.100\.100\.100$' "${output}"
  assert_match "the public resolver is listed" '^8\.8\.8\.8$' "${output}"
  assert_not_match "a commented nameserver is ignored" '1\.1\.1\.1' "${output}"

  run --separate-stderr host_nameservers "${BATS_TEST_TMPDIR}/absent"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "host_state: host_dns_kind classifies MagicDNS-only from mixed" {
  local file="${BATS_TEST_TMPDIR}/resolv.conf"

  printf 'nameserver 100.100.100.100\nnameserver fd7a:115c:a1e0::53\n' >"${file}"
  run --separate-stderr host_dns_kind "${file}"
  assert_eq "only MagicDNS" 'magicdns-only' "${output}"

  printf 'nameserver 127.0.0.53\n' >"${file}"
  run --separate-stderr host_dns_kind "${file}"
  assert_eq "systemd stub" 'stub' "${output}"

  printf 'nameserver 100.100.100.100\nnameserver 1.1.1.1\n' >"${file}"
  run --separate-stderr host_dns_kind "${file}"
  assert_eq "MagicDNS plus a public resolver" 'mixed' "${output}"

  printf 'search lan\n' >"${file}"
  run --separate-stderr host_dns_kind "${file}"
  assert_eq "no nameserver line" 'empty' "${output}"

  printf 'nameserver 192.168.8.1\n' >"${file}"
  run --separate-stderr host_dns_kind "${file}"
  assert_eq "a LAN resolver" 'other' "${output}"
}

@test "host_state: host_can_resolve is overridable so a report never needs the network" {
  host_can_resolve() { return 1; } # shellcheck disable=SC2329
  run --separate-stderr host_can_resolve github.com
  [ "${status}" -eq 1 ]

  host_can_resolve() { return 0; } # shellcheck disable=SC2329
  run --separate-stderr host_can_resolve github.com
  [ "${status}" -eq 0 ]
}

@test "host_state: host_dns_report names MagicDNS when github.com does not resolve" {
  local file="${BATS_TEST_TMPDIR}/resolv.conf"
  printf 'nameserver 100.100.100.100\n' >"${file}"
  host_can_resolve() { return 1; } # shellcheck disable=SC2329

  run --separate-stderr host_dns_report "${file}" github.com
  [ "${status}" -eq 1 ]
  assert_match "the lookup failure is named" 'github.com did not resolve' "${output}"
  assert_match "Could not resolve host is quoted" 'Could not resolve host' "${output}"
  assert_match "MagicDNS is named" '100\.100\.100\.100' "${output}"
  assert_match "the repair command is named" 'tailscale set --accept-dns=false' "${output}"
  assert_match "setup-host --repair is named" 'setup-host.sh --repair' "${output}"

  host_can_resolve() { return 0; } # shellcheck disable=SC2329
  run --separate-stderr host_dns_report "${file}" github.com
  [ "${status}" -eq 0 ]
  assert_match "a working lookup is a one-liner" 'github.com resolves' "${output}"
}

@test "host_state: public_dns_servers prints the pair --repair installs" {
  run --separate-stderr public_dns_servers
  [ "${status}" -eq 0 ]
  assert_match "cloudflare" '^1\.1\.1\.1$' "${output}"
  assert_match "google" '^8\.8\.8\.8$' "${output}"
}

@test "host_state: resolved_dropin_body is a systemd-resolved [Resolve] fragment" {
  run --separate-stderr resolved_dropin_body
  [ "${status}" -eq 0 ]
  assert_match "section" '\[Resolve\]' "${output}"
  assert_match "DNS pair" 'DNS=1\.1\.1\.1 8\.8\.8\.8' "${output}"
  assert_match "FallbackDNS" 'FallbackDNS=8\.8\.4\.4 1\.0\.0\.1' "${output}"
  assert_match "names this repo" 'evo-t1-coder-stack' "${output}"
}

@test "host_state: host_has_public_nameserver ignores MagicDNS and the stub" {
  local file="${BATS_TEST_TMPDIR}/resolv.conf"

  printf 'nameserver 100.100.100.100\n' >"${file}"
  run --separate-stderr host_has_public_nameserver "${file}"
  [ "${status}" -eq 1 ]

  printf 'nameserver 127.0.0.53\n' >"${file}"
  run --separate-stderr host_has_public_nameserver "${file}"
  [ "${status}" -eq 1 ]

  printf 'nameserver 100.100.100.100\nnameserver 1.1.1.1\n' >"${file}"
  run --separate-stderr host_has_public_nameserver "${file}"
  [ "${status}" -eq 0 ]

  printf 'search lan\n' >"${file}"
  run --separate-stderr host_has_public_nameserver "${file}"
  [ "${status}" -eq 1 ]
}

@test "host_state: write_resolved_dropin writes the drop-in under a scratch path" {
  local dest="${BATS_TEST_TMPDIR}/resolved.conf.d/evo-t1-public-dns.conf"

  run --separate-stderr write_resolved_dropin "${dest}" 0
  [ "${status}" -eq 0 ]
  [ -f "${dest}" ]
  assert_match "path is named" 'evo-t1-public-dns.conf' "${output}"
  grep -q 'DNS=1.1.1.1 8.8.8.8' "${dest}"
  grep -q 'FallbackDNS=8.8.4.4 1.0.0.1' "${dest}"
}

@test "host_state: append_public_nameservers fills a regular MagicDNS-only file and skips a symlink" {
  local file="${BATS_TEST_TMPDIR}/resolv.conf"
  local real="${BATS_TEST_TMPDIR}/real-resolv.conf"
  local link="${BATS_TEST_TMPDIR}/link-resolv.conf"

  printf 'nameserver 100.100.100.100\n' >"${file}"
  run --separate-stderr append_public_nameservers "${file}" 0
  [ "${status}" -eq 0 ]
  assert_match "append is named" 'appended public nameservers' "${output}"
  grep -q 'nameserver 1.1.1.1' "${file}"
  grep -q 'nameserver 8.8.8.8' "${file}"

  run --separate-stderr append_public_nameservers "${file}" 0
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]

  printf 'nameserver 100.100.100.100\n' >"${real}"
  ln -s "${real}" "${link}"
  run --separate-stderr append_public_nameservers "${link}" 0
  [ "${status}" -eq 0 ]
  assert_not_match "symlink is not rewritten" '1\.1\.1\.1' "$(cat "${real}")"
}

@test "host_state: ensure_host_public_dns dry-run writes the drop-in and does not rewrite resolv.conf" {
  local file="${BATS_TEST_TMPDIR}/resolv.conf"
  local dropin="${BATS_TEST_TMPDIR}/resolved.conf.d/evo-t1-public-dns.conf"
  printf 'nameserver 100.100.100.100\n' >"${file}"

  export SETUP_DNS_OS=Linux SETUP_DNS_DRY_RUN=1 SETUP_DNS_LOOKUP=1
  unset SETUP_SKIP_DNS
  run --separate-stderr ensure_host_public_dns "${file}" "${dropin}" 0
  [ "${status}" -eq 0 ]
  [ -f "${dropin}" ]
  grep -q 'DNS=1.1.1.1 8.8.8.8' "${dropin}"
  assert_match "accept-dns is dry-run" 'would: tailscale set --accept-dns=false' "${output}"
  assert_match "resolved restart is dry-run" 'would: systemctl restart systemd-resolved' "${output}"
  assert_match "split-DNS is dry-run" 'would: resolvectl domain tailscale0 ts.net' "${output}"
  assert_not_match "resolv.conf is not appended in dry-run" 'appended public nameservers' "${output}"
  assert_not_match "MagicDNS stays the only NS" 'nameserver 1\.1\.1\.1' "$(cat "${file}")"
}

@test "host_state: ensure_host_public_dns skips Darwin and SETUP_SKIP_DNS" {
  local file="${BATS_TEST_TMPDIR}/resolv.conf"
  local dropin="${BATS_TEST_TMPDIR}/skip.d/evo-t1-public-dns.conf"
  printf 'nameserver 100.100.100.100\n' >"${file}"

  export SETUP_SKIP_DNS=1 SETUP_DNS_OS=Linux SETUP_DNS_DRY_RUN=1
  run --separate-stderr ensure_host_public_dns "${file}" "${dropin}" 0
  [ "${status}" -eq 0 ]
  [ ! -e "${dropin}" ]
  [ -z "${output}" ]

  unset SETUP_SKIP_DNS
  export SETUP_DNS_OS=Darwin SETUP_DNS_DRY_RUN=1 SETUP_DNS_LOOKUP=1
  run --separate-stderr ensure_host_public_dns "${file}" "${dropin}" 0
  [ "${status}" -eq 0 ]
  [ ! -e "${dropin}" ]
  assert_match "Darwin is a no-op" 'Linux-only' "${output}"
}

@test "host_state: ensure_host_public_dns skips a working stub resolver" {
  local file="${BATS_TEST_TMPDIR}/resolv.conf"
  local dropin="${BATS_TEST_TMPDIR}/stub.d/evo-t1-public-dns.conf"
  printf 'nameserver 127.0.0.53\n' >"${file}"

  export SETUP_DNS_OS=Linux SETUP_DNS_LOOKUP=1 SETUP_DNS_DRY_RUN=1
  unset SETUP_SKIP_DNS
  run --separate-stderr ensure_host_public_dns "${file}" "${dropin}" 0
  [ "${status}" -eq 0 ]
  [ ! -e "${dropin}" ]
  assert_match "no repair" 'public DNS repair not needed' "${output}"
}

@test "host_state: runfiles_relpath strips the runfiles prefix" {
  run --separate-stderr runfiles_relpath \
    /tmp/out/bin/scripts/prod-stack.runfiles/_main/homepage/assets/icons/evo-t1.svg \
    /tmp/checkout
  assert_eq "runfiles payload" 'homepage/assets/icons/evo-t1.svg' "${output}"

  run --separate-stderr runfiles_relpath \
    /home/coder/.cache/bazel/_bazel_coder/hash/execroot/_main/bazel-out/k8-fastbuild/bin/scripts/prod-stack.runfiles/_main/homepage/assets/icons/evo-t1.svg \
    /home/coder/code/toxicoder/evo-t1-coder-stack
  assert_eq "the host cache spelling" 'homepage/assets/icons/evo-t1.svg' "${output}"

  run --separate-stderr runfiles_relpath \
    /tmp/checkout/homepage/assets/icons/evo-t1.svg \
    /tmp/checkout
  assert_eq "checkout path" 'homepage/assets/icons/evo-t1.svg' "${output}"
}

@test "host_state: repair_stale_path removes a Docker-created directory sitting on a file" {
  local root path
  root="$(make_scratch)"
  mkdir -p "${root}/homepage/assets/icons"
  printf '<svg/>\n' >"${root}/homepage/assets/icons/evo-t1.svg"
  path="${root}/bazel-out/k8/bin/scripts/prod-stack.runfiles/_main/homepage/assets/icons/evo-t1.svg"
  mkdir -p "${path}"

  run --separate-stderr repair_stale_path "${root}" "${path}" 0
  [ "${status}" -eq 0 ]
  assert_match "the leftover directory is named" 'removed leftover directory' "${output}"
  [ ! -e "${path}" ]
  [ -f "${root}/homepage/assets/icons/evo-t1.svg" ]
}

@test "host_state: repair_stale_runfiles restores an unwritable runfiles payload" {
  local root path
  root="$(make_scratch)"
  mkdir -p "${root}/homepage/assets/icons"
  printf '<svg/>\n' >"${root}/homepage/assets/icons/evo-t1.svg"
  path="${root}/bazel-out/k8/bin/scripts/prod-stack.runfiles/_main/homepage/assets/icons/evo-t1.svg"
  mkdir -p "$(dirname "${path}")"
  printf '<svg/>\n' >"${path}"
  chmod a-w "${path}"

  run --separate-stderr stale_runfiles_paths "${root}"
  assert_match "the unwritable copy is listed" 'evo-t1.svg' "${output}"

  run --separate-stderr report_stale_runfiles "${root}"
  assert_match "the leftover is counted" 'leftover path' "${output}"
  assert_match "the repair command is named" 'setup-host.sh --repair' "${output}"

  run --separate-stderr repair_stale_runfiles "${root}" 0
  [ "${status}" -eq 0 ]
  [ -w "${path}" ]
}

@test "host_state: report_stale_runfiles is quiet when nothing is leftover" {
  local root
  root="$(make_scratch)"
  mkdir -p "${root}/homepage" "${root}/proxy"

  run --separate-stderr report_stale_runfiles "${root}"
  [ "${status}" -eq 0 ]
  assert_match "a clean tree is a note" 'no leftover payload' "${output}"

  run --separate-stderr repair_stale_runfiles "${root}" 0
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

# The coder service bind-mounts /etc/timezone and /etc/localtime read-only with
# create_host_path: false, so a host that ships neither gets a refused create mid-up
# naming no remedy. These cases pin the five functions that replace that daemon line:
# compose_binds_host_path decides whether a compose file asks for the bind at all,
# host_clock_zone_name reads the zone the host already answers (timezone file first,
# the localtime link second, the order templates/common/tz.sh walks),
# host_clock_zone_shape_ok judges a zone name the stack is about to WRITE where there
# is no source left to cross-check it against, host_timezone_bind_source grows the
# stand-in for the /etc/timezone Ubuntu 26.04 retires, and host_clock_files_report
# names the path and the one host command that is safe to paste.

@test "host_state: compose_binds_host_path answers for the two bind spellings only" {
  # This predicate is what keeps the clock check out of a bring-up it has nothing to
  # say about, so it has to fire on exactly the two ways compose writes a bind source
  # and on nothing else. A target: record names the CONTAINER side, and a commented-out
  # mount is not a mount: neither asks the daemon to bind a host path, and a check that
  # read either one as a bind would refuse a create nobody asked for.
  local compose="${BATS_TEST_TMPDIR}/compose.yml"
  local want="${BATS_TEST_TMPDIR}/etc/timezone"

  printf '    volumes:\n      - type: bind\n        source: %s\n        target: /etc/timezone\n        read_only: true\n' \
    "${want}" >"${compose}"
  run --separate-stderr compose_binds_host_path "${compose}" "${want}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
  [ -z "${stderr}" ]

  printf '    volumes:\n      - %s:/etc/timezone:ro\n' "${want}" >"${compose}"
  run --separate-stderr compose_binds_host_path "${compose}" "${want}"
  [ "${status}" -eq 0 ]

  printf '    volumes:\n      - type: bind\n        target: %s\n' "${want}" >"${compose}"
  run --separate-stderr compose_binds_host_path "${compose}" "${want}"
  [ "${status}" -eq 1 ]
  [ -z "${output}" ]

  printf '# - %s:/etc/timezone:ro\n' "${want}" >"${compose}"
  run --separate-stderr compose_binds_host_path "${compose}" "${want}"
  [ "${status}" -eq 1 ]

  # The host side sitting behind someone else's mount in a trailing comment is still
  # only a comment; the cut at ` #` is what keeps it out of the comparison.
  printf '      - /srv/other:/etc/timezone:ro # bind %s\n' "${want}" >"${compose}"
  run --separate-stderr compose_binds_host_path "${compose}" "${want}"
  [ "${status}" -eq 1 ]
}

@test "host_state: compose_binds_host_path resolves a \${VAR:-default} source the way compose does" {
  # The shipped coder bind is spelled `source: ${STACK_TIMEZONE_SOURCE:-/etc/timezone}`,
  # and compose resolves that from the environment it was handed. A parser that stopped
  # at the first colon saw `${STACK_TIMEZONE_SOURCE` and called the one bind this check
  # exists for "not bound", so the pre-flight went silent on exactly the host that was
  # about to be refused. Compose has three answers for that spelling and the parser has
  # to agree with all three: the variable unset, set, and set to empty.
  local compose="${BATS_TEST_TMPDIR}/compose.yml"
  local want="${BATS_TEST_TMPDIR}/etc/timezone"
  local other="${BATS_TEST_TMPDIR}/etc/other-timezone"

  unset TZ_FILE STACK_TIMEZONE_SOURCE
  printf '        source: ${TZ_FILE:-%s}\n' "${want}" >"${compose}"
  run --separate-stderr compose_binds_host_path "${compose}" "${want}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
  [ -z "${stderr}" ]

  # Set and non-empty: compose uses the value, so the default is no longer a bind.
  export TZ_FILE="${other}"
  run --separate-stderr compose_binds_host_path "${compose}" "${other}"
  [ "${status}" -eq 0 ]
  run --separate-stderr compose_binds_host_path "${compose}" "${want}"
  [ "${status}" -eq 1 ]

  # Set but empty is compose's third answer, and it is the default, not the empty string.
  TZ_FILE=""
  run --separate-stderr compose_binds_host_path "${compose}" "${want}"
  [ "${status}" -eq 0 ]
  unset TZ_FILE

  # The shipped spelling both ways: with no stand-in exported this run, the bind is the
  # plain host path a hand-run `docker compose up` always got; with one exported by
  # host_timezone_bind_source, it is the stand-in.
  printf '        source: ${STACK_TIMEZONE_SOURCE:-%s}\n' "${want}" >"${compose}"
  run --separate-stderr compose_binds_host_path "${compose}" "${want}"
  [ "${status}" -eq 0 ]
  export STACK_TIMEZONE_SOURCE="${other}"
  run --separate-stderr compose_binds_host_path "${compose}" "${other}"
  [ "${status}" -eq 0 ]
  run --separate-stderr compose_binds_host_path "${compose}" "${want}"
  [ "${status}" -eq 1 ]
  unset STACK_TIMEZONE_SOURCE

  # A default that is not absolute resolves to something that is still not a bind of any
  # host path, so the absolute filter runs after the interpolation, not before it.
  printf '        source: ${TZ_FILE:-timezone}\n' >"${compose}"
  run --separate-stderr compose_binds_host_path "${compose}" "${want}"
  [ "${status}" -eq 1 ]
  export TZ_FILE="${want}"
  run --separate-stderr compose_binds_host_path "${compose}" "${want}"
  [ "${status}" -eq 0 ]
  unset TZ_FILE
}

@test "host_state: compose_binds_host_path refuses a source it cannot resolve" {
  # The one interpolation that stays unresolvable is the bare one: with no `:-` there is
  # no default in the file and no answer this shell may invent, so `${VAR}` stays itself
  # and answering 1 is what stops the pre-flight blocking a bring-up over a spelling only
  # compose and the daemon can read -- even when the caller's environment does name that
  # variable. A named volume's host side is a volume name, not a path, and a compose file
  # this shell cannot read is no evidence about the daemon either.
  local compose="${BATS_TEST_TMPDIR}/compose.yml"
  local want="${BATS_TEST_TMPDIR}/etc/timezone"

  printf '        source: ${TZ_FILE}\n' >"${compose}"
  run --separate-stderr compose_binds_host_path "${compose}" "${want}"
  [ "${status}" -eq 1 ]
  export TZ_FILE="${want}"
  run --separate-stderr compose_binds_host_path "${compose}" "${want}"
  [ "${status}" -eq 1 ]
  unset TZ_FILE

  # A named volume is not a bind of either clock path: its host side is a volume name,
  # so the clock check has to stay out of a bring-up whose only volumes are `coder-home`
  # and the like. Adding the real bind beside it is what flips the answer.
  printf '    volumes:\n      - coder-home:/home/coder\n' >"${compose}"
  run --separate-stderr compose_binds_host_path "${compose}" "${want}"
  [ "${status}" -eq 1 ]
  printf '      - %s:/etc/localtime:ro\n' "${want}" >>"${compose}"
  run --separate-stderr compose_binds_host_path "${compose}" "${want}"
  [ "${status}" -eq 0 ]

  run --separate-stderr compose_binds_host_path "${BATS_TEST_TMPDIR}/absent.yml" "${want}"
  [ "${status}" -eq 1 ]
  run --separate-stderr compose_binds_host_path "" "${want}"
  [ "${status}" -eq 1 ]
  run --separate-stderr compose_binds_host_path "${compose}" ""
  [ "${status}" -eq 1 ]

  : >"${compose}"
  chmod 000 "${compose}"
  if [[ -r ${compose} ]]; then
    skip "this runtime reads a 000 file, so no unreadable compose file can be built here"
  fi
  run --separate-stderr compose_binds_host_path "${compose}" "${want}"
  [ "${status}" -eq 1 ]
}

@test "host_state: host_clock_files_report is silent when both clock sources exist" {
  # Silence is the whole contract on a healthy host: a pre-flight that narrates every
  # up trains the operator to ignore the one line that means compose will refuse.
  local zi="${BATS_TEST_TMPDIR}/usr/share/zoneinfo"
  local tz="${BATS_TEST_TMPDIR}/etc/timezone"
  local link="${BATS_TEST_TMPDIR}/etc/localtime"
  local compose="${BATS_TEST_TMPDIR}/compose.yml"

  mkdir -p "${zi}/America" "$(dirname "${tz}")"
  printf 'TZif2\n' >"${zi}/America/Chicago"
  printf 'America/Chicago\n' >"${tz}"
  ln -s "${zi}/America/Chicago" "${link}"
  printf 'services:\n  coder:\n    volumes:\n      - type: bind\n        source: %s\n      - type: bind\n        source: %s\n' \
    "${tz}" "${link}" >"${compose}"

  run --separate-stderr host_clock_files_report "${compose}" "${tz}" "${link}" "${zi}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
  [ -z "${stderr}" ]
}

@test "host_state: host_clock_files_report prints the tee that grows a missing timezone file" {
  # This is the case the check exists for (Fedora, Arch, an alpine-based host): the
  # daemon's bind source path does not exist line lands mid-up and names no fix, so
  # the pre-flight has to name both the path and the exact printf | tee that works,
  # carrying the zone the host's own localtime link already answers.
  local zi="${BATS_TEST_TMPDIR}/usr/share/zoneinfo"
  local tz="${BATS_TEST_TMPDIR}/etc/timezone"
  local link="${BATS_TEST_TMPDIR}/etc/localtime"
  local fix_line closing

  mkdir -p "${zi}/America" "$(dirname "${tz}")"
  printf 'TZif2\n' >"${zi}/America/Chicago"
  ln -s "${zi}/America/Chicago" "${link}"

  run --separate-stderr host_clock_files_report "" "${tz}" "${link}" "${zi}"
  [ "${status}" -eq 1 ]
  assert_match "the error names the refused create" \
    'does not exist on this host, and the coder service bind-mounts it read-only with create_host_path: false, so docker compose will refuse the create' \
    "${stderr}"
  [[ "${stderr}" == *"error: ${tz} does not exist on this host"* ]]
  assert_not_match "a file that exists is not complained about" 'etc/localtime' "${stderr}"

  # The closing note retires the route this check used to hand out. Ubuntu 26.04's
  # tzdata postinst deletes the file and dpkg-reconfigure no longer writes it, so an
  # operator who ran it came back with no file and the same daemon line; naming the
  # zone for the bring-up is the remedy that needs no root.
  closing="$(grep -F 'is a Debian convention current releases retire' <<<"${output}" | head -n 1)"
  assert_eq "the closing note retires dpkg-reconfigure and offers the stand-in" \
    "note: ${tz} is a Debian convention current releases retire; sudo dpkg-reconfigure tzdata will not bring it back. Either tee the line above as root, or name the zone for the bring-up (TZ=<zone> in the env file, or a host clock that answers one) and the runner grows the stand-in itself." \
    "${closing}"

  fix_line="$(grep -F 'Fix on the host:' <<<"${output}" | head -n 1)"
  assert_eq "the write line carries the zone the link names" \
    "note: Fix on the host: printf '%s\\n' America/Chicago | sudo tee ${tz} >/dev/null" \
    "${fix_line}"
}

@test "host_state: host_clock_files_report skips a path the compose file never binds" {
  # A custom compose file that mounts neither clock path must not be blocked by a host
  # with no /etc/timezone: the question is what compose will actually be told to bind,
  # so a target: record and a commented-out mount that only MENTION the path keep the
  # check out of the bring-up (a bare grep would have called both a bind).
  local zi="${BATS_TEST_TMPDIR}/usr/share/zoneinfo"
  local tz="${BATS_TEST_TMPDIR}/etc/timezone"
  local link="${BATS_TEST_TMPDIR}/etc/localtime"
  local compose="${BATS_TEST_TMPDIR}/compose.yml"

  mkdir -p "${zi}/America" "$(dirname "${tz}")"
  printf 'TZif2\n' >"${zi}/America/Chicago"
  ln -s "${zi}/America/Chicago" "${link}"
  printf 'services:\n  coder:\n    volumes:\n      # - %s:/etc/timezone:ro (host has no such file)\n      - type: bind\n        target: %s\n        read_only: true\n' \
    "${tz}" "${tz}" >"${compose}"

  run --separate-stderr host_clock_files_report "${compose}" "${tz}" "${link}" "${zi}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
  [ -z "${stderr}" ]

  # The same scratch, once the file spells a real bind source: the silence above was
  # the bind parser saying nobody asked for this path, not the check deciding the host
  # is fine.
  printf '      - type: bind\n        source: %s\n' "${tz}" >>"${compose}"
  run --separate-stderr host_clock_files_report "${compose}" "${tz}" "${link}" "${zi}"
  [ "${status}" -eq 1 ]
  [[ "${stderr}" == *"error: ${tz} does not exist on this host"* ]]

  # A compose file this shell cannot read is compose's own problem, not a host clock
  # problem: compose cannot read it either and its error is the one the operator needs,
  # so the pre-flight prints nothing rather than sending them off to fix tzdata for a
  # bring-up that never started (a hand-removed -f file included).
  run --separate-stderr host_clock_files_report "${BATS_TEST_TMPDIR}/no-such-compose.yml" \
    "${tz}" "${link}" "${zi}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
  [ -z "${stderr}" ]
}

@test "host_state: host_clock_files_report orders the leftover removal before the write" {
  # The short KEY:TARGET:ro form left a root-owned DIRECTORY at the path on a host
  # that had no such file, and that leftover outlives compose down and misleads the
  # next dpkg-reconfigure tzdata. Telling the operator to tee over a directory they
  # were never told to remove is a second failure they have to diagnose alone.
  local zi="${BATS_TEST_TMPDIR}/usr/share/zoneinfo"
  local tz="${BATS_TEST_TMPDIR}/etc/timezone"
  local link="${BATS_TEST_TMPDIR}/etc/localtime"
  local rm_line fix_line rm_at=0 fix_at=0 i=0 line

  mkdir -p "${zi}/America" "${tz}" "$(dirname "${link}")"
  printf 'TZif2\n' >"${zi}/America/Chicago"
  ln -s "${zi}/America/Chicago" "${link}"

  run --separate-stderr host_clock_files_report "" "${tz}" "${link}" "${zi}"
  [ "${status}" -eq 1 ]
  assert_match "the error says what sits there" \
    'is a directory, which is what the short KEY:TARGET:ro form leaves behind on a host that had no such file' \
    "${stderr}"

  rm_line="$(grep -F 'Remove the leftover first:' <<<"${output}" | head -n 1)"
  fix_line="$(grep -F 'Fix on the host:' <<<"${output}" | head -n 1)"
  assert_eq "the removal names the leftover" "note: Remove the leftover first: sudo rm -rf ${tz}" "${rm_line}"
  assert_eq "the write line still carries the zone" \
    "note: Fix on the host: printf '%s\\n' America/Chicago | sudo tee ${tz} >/dev/null" \
    "${fix_line}"

  while IFS= read -r line; do
    i=$((i + 1))
    if [[ ${line} == *"Remove the leftover first:"* ]]; then rm_at=${i}; fi
    if [[ ${line} == *"Fix on the host:"* ]]; then fix_at=${i}; fi
  done <<<"${output}"
  [ "${rm_at}" -gt 0 ]
  [ "${fix_at}" -gt 0 ]
  [ "${rm_at}" -lt "${fix_at}" ]
}

@test "host_state: host_clock_files_report answers for both paths and prints no link at a placeholder" {
  # A tzdata-less image has neither file and nothing on the box to read a zone from, so
  # the report has to answer for both paths in one pass rather than make the operator
  # run the up twice. And it must NOT hand out `sudo ln -sfn <tree>/Area/City`: that
  # link is dangling, glibc answers UTC for a dangling /etc/localtime, and a silently
  # UTC container is the exact clock failure this seam exists to keep off the stack.
  # The tee line keeps Area/City as the prompt docs/coder-templates.md uses it, because
  # the workspace resolver re-validates that file's contents; the link path gets told
  # what it needs instead of a command that would make things worse.
  local zi="${BATS_TEST_TMPDIR}/usr/share/zoneinfo"
  local tz="${BATS_TEST_TMPDIR}/etc/timezone"
  local link="${BATS_TEST_TMPDIR}/etc/localtime"
  local tz_fix lt_note lt_closing

  mkdir -p "${zi}" "$(dirname "${tz}")"

  run --separate-stderr host_clock_files_report "" "${tz}" "${link}" "${zi}"
  [ "${status}" -eq 1 ]
  [ "$(grep -c '^error: ' <<<"${stderr}")" -eq 2 ]
  [[ "${stderr}" == *"error: ${tz} does not exist on this host"* ]]
  [[ "${stderr}" == *"error: ${link} does not exist on this host"* ]]

  tz_fix="$(grep -F "| sudo tee ${tz} >/dev/null" <<<"${output}" | head -n 1)"
  lt_note="$(grep -F 'needs a link at a real file under' <<<"${output}" | head -n 1)"
  assert_eq "the timezone fix carries the placeholder zone" \
    "note: Fix on the host: printf '%s\\n' Area/City | sudo tee ${tz} >/dev/null" \
    "${tz_fix}"
  assert_eq "the link path is told what it needs, not handed a dead link" \
    "note: ${link} needs a link at a real file under ${zi}; sudo timedatectl set-timezone Area/City writes one." \
    "${lt_note}"
  assert_not_match "no paste-able link at a zone nobody named" 'ln -sfn' "${output}"

  # Both closing notes speak in the one pass, so the operator gets the whole remedy
  # without running the up twice: timedatectl for the link (it refuses a zone it cannot
  # resolve, so it cannot leave the dangling link glibc reads as UTC), and the env-file
  # pin for the file. And the claim this suite used to pin to exactly one occurrence is
  # gone outright -- dpkg-reconfigure no longer grows either path on a current release,
  # so following it ended the run back at the daemon line it started at.
  lt_closing="$(grep -F 'mounts the host' <<<"${output}" | head -n 1)"
  assert_eq "the closing note sends the link to timedatectl and the env file" \
    "note: The coder service mounts the host's own clock: sudo timedatectl set-timezone Area/City repoints ${link}, and TZ=<zone> in the env file pins the zone the containers get." \
    "${lt_closing}"
  [ "$(grep -c 'dpkg-reconfigure tzdata writes both files' <<<"${output}" || true)" -eq 0 ]
}

@test "host_state: host_clock_zone_name rejects a POSIX rule string and a name outside the tree" {
  # The zone in the fix line has to be a zone. A hand-edited timezone file can carry a
  # POSIX rule string (TZ="EST5EDT"), and there is no zoneinfo/EST5EDT to link at, so
  # with no tree to ask the answer must be nothing. With a tree, only a real file in it
  # counts -- including a single-segment zone, which a plain name test would drop.
  # The timezone file is asked first and the link second, the order
  # templates/common/tz.sh walks, so both orders are pinned here.
  local zi="${BATS_TEST_TMPDIR}/usr/share/zoneinfo"
  local tz="${BATS_TEST_TMPDIR}/etc/timezone"
  local link="${BATS_TEST_TMPDIR}/etc/localtime"

  mkdir -p "$(dirname "${tz}")"
  printf 'EST5EDT\n' >"${tz}"
  run --separate-stderr host_clock_zone_name "${tz}" "${link}" "${BATS_TEST_TMPDIR}/no-zoneinfo"
  [ "${status}" -eq 1 ]
  [ -z "${output}" ]

  mkdir -p "${zi}/America"
  printf 'TZif2\n' >"${zi}/UTC"
  printf 'TZif2\n' >"${zi}/America/Chicago"
  printf 'Mars/Olympus_Mons\n' >"${tz}"
  run --separate-stderr host_clock_zone_name "${tz}" "${link}" "${zi}"
  [ "${status}" -eq 1 ]
  [ -z "${output}" ]

  printf 'UTC\n' >"${tz}"
  run --separate-stderr host_clock_zone_name "${tz}" "${link}" "${zi}"
  [ "${status}" -eq 0 ]
  assert_eq "a single-segment zone in the tree is accepted" 'UTC' "${output}"

  # With no tree to ask, a multi-segment name is still trusted (it reads as a zoneinfo
  # path), which is what lets the fix line name a real zone on a cut-down host.
  printf 'America/Denver\n' >"${tz}"
  run --separate-stderr host_clock_zone_name "${tz}" "${link}" "${BATS_TEST_TMPDIR}/no-zoneinfo"
  [ "${status}" -eq 0 ]
  assert_eq "a multi-segment name needs no tree" 'America/Denver' "${output}"

  # The file first, the link second: a box whose tzdata postinst wrote the file is told
  # the zone it was configured to run, not wherever a stale link happens to point.
  printf 'America/Chicago\n' >"${tz}"
  ln -s "${zi}/UTC" "${link}"
  run --separate-stderr host_clock_zone_name "${tz}" "${link}" "${zi}"
  [ "${status}" -eq 0 ]
  assert_eq "the timezone file outranks the link" 'America/Chicago' "${output}"

  # And an empty timezone file falls through to the link rather than answering nothing.
  : >"${tz}"
  run --separate-stderr host_clock_zone_name "${tz}" "${link}" "${zi}"
  [ "${status}" -eq 0 ]
  assert_eq "an empty file falls through to the link" 'UTC' "${output}"
}

@test "host_state: host_clock_files_report names a gone symlink target and only links at a real zone" {
  # A dangling /etc/localtime is neither "missing" nor "a directory", and the operator
  # who deleted the tzdata package needs to be told the link is what broke. It also has
  # to earn its own remedy line: the ln -sfn line appears only when the resolved zone
  # names a real file under the tree, because the other half of the time there is no
  # such file to link at and a paste-able command would only create a second dangling
  # link (glibc reads that as UTC).
  local zi="${BATS_TEST_TMPDIR}/usr/share/zoneinfo"
  local tz="${BATS_TEST_TMPDIR}/etc/timezone"
  local link="${BATS_TEST_TMPDIR}/etc/localtime"
  local note_line fix_line lt_closing

  mkdir -p "${zi}/America" "$(dirname "${tz}")"
  printf 'TZif2\n' >"${zi}/America/Chicago"
  # A rule string in the file: it is not a zone, so the box has nothing to name and the
  # dangling link is the only thing under discussion.
  printf 'EST5EDT\n' >"${tz}"
  ln -s "${zi}/America/Nowhere" "${link}"

  run --separate-stderr host_clock_files_report "" "${tz}" "${link}" "${zi}"
  [ "${status}" -eq 1 ]
  [ "$(grep -c '^error: ' <<<"${stderr}")" -eq 1 ]
  assert_match "the error names the gone target" \
    'is a symlink whose target is gone, and the coder service bind-mounts it read-only with create_host_path: false, so docker compose will refuse the create' \
    "${stderr}"
  [[ "${stderr}" == *"error: ${link} is a symlink whose target is gone"* ]]
  assert_not_match "the gone link is never called a missing file" \
    "error: ${link} does not exist on this host" "${stderr}"
  assert_match "no zone readable, so no link line" 'needs a link at a real file under' "${output}"
  assert_not_match "no ln -sfn without a real zone file" 'ln -sfn' "${output}"

  note_line="$(grep -F 'needs a link at a real file under' <<<"${output}" | head -n 1)"
  assert_eq "the note names the path and the tree to look in" \
    "note: ${link} needs a link at a real file under ${zi}; sudo timedatectl set-timezone Area/City writes one." \
    "${note_line}"
  # And the closing note for a bad localtime names the two things the host can still do
  # without a file nobody ships: repoint the link, or pin TZ for the bring-up.
  lt_closing="$(grep -F 'mounts the host' <<<"${output}" | head -n 1)"
  assert_eq "the closing note repoints the link and pins the zone" \
    "note: The coder service mounts the host's own clock: sudo timedatectl set-timezone Area/City repoints ${link}, and TZ=<zone> in the env file pins the zone the containers get." \
    "${lt_closing}"
  assert_not_match "the retired tzdata claim is gone from the report" \
    'dpkg-reconfigure tzdata writes both files' "${output}"

  # Now the same broken link with a zone this host can actually name: the paste-able
  # ln -sfn line is the right advice and has to come back.
  printf 'America/Chicago\n' >"${tz}"
  run --separate-stderr host_clock_files_report "" "${tz}" "${link}" "${zi}"
  [ "${status}" -eq 1 ]
  [[ "${stderr}" == *"error: ${link} is a symlink whose target is gone"* ]]
  fix_line="$(grep -F 'Fix on the host:' <<<"${output}" | head -n 1)"
  assert_eq "a real zone earns the link command" \
    "note: Fix on the host: sudo ln -sfn ${zi}/America/Chicago ${link}" \
    "${fix_line}"
}

@test "host_state: host_clock_files_report links localtime into the caller's zoneinfo dir" {
  # The remedy has to point at the tree the caller named, not at a hardcoded
  # /usr/share/zoneinfo: on a host that keeps the tree elsewhere, the printed link
  # would land on nothing and the operator would still be stuck at the same daemon line.
  # This is also the positive half of the rule that the ln -sfn line appears only for a
  # zone that names a real file under that tree.
  local zi="${BATS_TEST_TMPDIR}/tzdata/usr/share/zoneinfo"
  local tz="${BATS_TEST_TMPDIR}/etc/timezone"
  local link="${BATS_TEST_TMPDIR}/etc/localtime"
  local fix_line

  mkdir -p "${zi}/America" "$(dirname "${tz}")"
  printf 'TZif2\n' >"${zi}/America/Denver"
  printf 'America/Denver\n' >"${tz}"

  run --separate-stderr host_clock_files_report "" "${tz}" "${link}" "${zi}"
  [ "${status}" -eq 1 ]
  [[ "${stderr}" == *"error: ${link} does not exist on this host"* ]]
  assert_not_match "the file that exists is not complained about" 'etc/timezone does not exist' "${stderr}"

  fix_line="$(grep -F 'Fix on the host:' <<<"${output}" | head -n 1)"
  assert_eq "the link targets the caller's tree and the zone it holds" \
    "note: Fix on the host: sudo ln -sfn ${zi}/America/Denver ${link}" \
    "${fix_line}"
}

@test "host_state: the clock helpers take their paths from the HOST_* seams" {
  # The three HOST_* variables are how an operator points the check at another root and
  # how these cases aim it at a scratch tree. setup() clears them, so this is the one
  # case that sets them, to prove the defaults come from the environment and not /etc.
  local zi="${BATS_TEST_TMPDIR}/usr/share/zoneinfo"
  local tz="${BATS_TEST_TMPDIR}/etc/timezone"
  local link="${BATS_TEST_TMPDIR}/etc/localtime"
  local fix_line

  mkdir -p "${zi}/Europe" "$(dirname "${tz}")"
  printf 'TZif2\n' >"${zi}/Europe/Berlin"
  printf 'Europe/Berlin\n' >"${tz}"
  ln -s "${zi}/Europe/Berlin" "${link}"
  export HOST_TIMEZONE_FILE="${tz}" HOST_LOCALTIME_LINK="${link}" HOST_ZONEINFO_DIR="${zi}"

  run --separate-stderr host_clock_zone_name
  [ "${status}" -eq 0 ]
  assert_eq "no argument still reads the seam" 'Europe/Berlin' "${output}"

  run --separate-stderr host_clock_files_report
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
  [ -z "${stderr}" ]

  rm -f "${tz}"
  run --separate-stderr host_clock_files_report
  [ "${status}" -eq 1 ]
  [[ "${stderr}" == *"error: ${tz} does not exist on this host"* ]]
  assert_not_match "the real /etc path is never named" 'tee /etc/timezone' "${output}"

  fix_line="$(grep -F 'Fix on the host:' <<<"${output}" | head -n 1)"
  assert_eq "the fix line names the seam path and the zone the seam link holds" \
    "note: Fix on the host: printf '%s\\n' Europe/Berlin | sudo tee ${tz} >/dev/null" \
    "${fix_line}"
}

@test "host_state: host_clock_files_report speaks once when both seams name one path" {
  # An operator who points both HOST_* overrides at one file (a chroot probe, a container
  # that only carries /etc/localtime) describes ONE bind, not two. Answering twice would
  # print the same error and the same fix twice and read as two things to repair.
  local zi="${BATS_TEST_TMPDIR}/usr/share/zoneinfo"
  local one="${BATS_TEST_TMPDIR}/etc/localtime"
  local err_count fix_count fix_line

  mkdir -p "${zi}" "$(dirname "${one}")"

  run --separate-stderr host_clock_files_report "" "${one}" "${one}" "${zi}"
  [ "${status}" -eq 1 ]
  err_count="$(grep -c '^error: ' <<<"${stderr}" || true)"
  fix_count="$(grep -c 'Fix on the host:' <<<"${output}" || true)"
  assert_eq "one error line for one bind" "1" "${err_count}"
  assert_eq "one fix line for one bind" "1" "${fix_count}"
  [[ "${stderr}" == *"error: ${one} does not exist on this host"* ]]

  # The timezone pass is the one that spoke, so the advice is the tee that grows a file
  # the resolver re-reads -- which is also what proves the second pass was skipped
  # rather than both passes printing an identical pair of lines.
  fix_line="$(grep -F 'Fix on the host:' <<<"${output}" | head -n 1)"
  assert_eq "the surviving line is the write, not a link" \
    "note: Fix on the host: printf '%s\\n' Area/City | sudo tee ${one} >/dev/null" \
    "${fix_line}"
  assert_not_match "no second path diagnosis" 'needs a link at a real file under' "${output}"

  # Same once it is the Docker-made directory: one error, one removal, one write.
  mkdir -p "${one}"
  run --separate-stderr host_clock_files_report "" "${one}" "${one}" "${zi}"
  [ "${status}" -eq 1 ]
  assert_eq "still one error line" "1" "$(grep -c '^error: ' <<<"${stderr}" || true)"
  assert_eq "one removal" "1" "$(grep -c 'Remove the leftover first:' <<<"${output}" || true)"
  assert_eq "one write" "1" "$(grep -c 'Fix on the host:' <<<"${output}" || true)"
}

@test "host_state: host_clock_zone_shape_ok judges the shape and never the tree" {
  # This is the check on what the stack is about to write, where the caller holds a name
  # and has no source left to cross-check it against, so it judges shape alone and stays
  # silent either way: a name this host cannot resolve still passes here and is refused by
  # the caller that looks in the tree. The accepted class is wider than Area/City on
  # purpose -- single segments, +/- offsets, underscores -- and that width is what the
  # second block pins, because it is also why host_clock_zone_name cannot use shape alone
  # to tell UTC from a POSIX rule string.
  local good

  for good in America/Chicago UTC Etc/UTC America/New_York Etc/GMT+8 A_B/C-D; do
    run --separate-stderr host_clock_zone_shape_ok "${good}"
    [ "${status}" -eq 0 ]
    [ -z "${output}" ]
    [ -z "${stderr}" ]
  done

  # Single-segment alnum names are shape-valid, offsets included: the character class
  # carries + and -, so a POSIX rule string passes the shape test and only the zoneinfo
  # tree can drop it.
  for good in EST5EDT UTC+8; do
    run --separate-stderr host_clock_zone_shape_ok "${good}"
    [ "${status}" -eq 0 ]
  done

  local bad
  for bad in "" "/etc/timezone" "/UTC" "./x" "a//b" "a/" "America/New.York" "a b"; do
    run --separate-stderr host_clock_zone_shape_ok "${bad}"
    [ "${status}" -eq 1 ]
    [ -z "${output}" ]
    [ -z "${stderr}" ]
  done
}

@test "host_state: host_timezone_bind_source leaves a host that ships the file as it was" {
  # A host that still has the file must not notice this function ran: the operator's own
  # STACK_TIMEZONE_SOURCE survives untouched (so compose keeps interpolating what they
  # set, not a path this run never needed), nothing lands in the state dir, and the run
  # is silent, because a pre-flight that narrates every up trains the operator to ignore
  # the one line that means compose will refuse the create.
  local tz="${BATS_TEST_TMPDIR}/etc/timezone"
  local state="${BATS_TEST_TMPDIR}/state"

  mkdir -p "$(dirname "${tz}")"
  printf 'America/Chicago\n' >"${tz}"
  export STACK_TIMEZONE_SOURCE="/kept/as-is"

  run --separate-stderr host_timezone_bind_source "${tz}" "America/Chicago" "${state}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
  [ -z "${stderr}" ]
  [ ! -e "${state}" ]

  # `run` keeps an export in its own subshell, so the untouched claim is made against
  # this shell's environment, which is where a written stand-in would have landed.
  host_timezone_bind_source "${tz}" "America/Chicago" "${state}" >/dev/null 2>&1
  assert_eq "a host that serves the file never overrides the operator's value" \
    "/kept/as-is" "${STACK_TIMEZONE_SOURCE:-}"
}

@test "host_state: host_timezone_bind_source grows the stand-in and exports it for compose" {
  # Ubuntu 26.04's tzdata postinst deletes the file and nothing writes it again, so this
  # is the current-LTS shape: no file, a healthy localtime link, and a stack-owned
  # stand-in holding the zone, read by the shipped
  # `source: ${STACK_TIMEZONE_SOURCE:-/etc/timezone}` at the same container target. One
  # note line tells the operator how to retire it; stderr stays empty because nothing
  # here is a failure.
  local zi="${BATS_TEST_TMPDIR}/usr/share/zoneinfo"
  local tz="${BATS_TEST_TMPDIR}/etc/timezone"
  local link="${BATS_TEST_TMPDIR}/etc/localtime"
  local state="${BATS_TEST_TMPDIR}/state"
  local standin="${state}/timezone"
  local note_line rc=0

  mkdir -p "${zi}/America" "$(dirname "${tz}")"
  printf 'TZif2\n' >"${zi}/America/Chicago"
  ln -s "${zi}/America/Chicago" "${link}"
  export HOST_LOCALTIME_LINK="${link}" HOST_ZONEINFO_DIR="${zi}"

  run --separate-stderr host_timezone_bind_source "${tz}" "America/Chicago" "${state}"
  [ "${status}" -eq 0 ]
  [ -z "${stderr}" ]
  assert_eq "exactly one note line" "1" "$(grep -c '^note: ' <<<"${output}" || true)"
  note_line="$(grep -F 'is absent on this host' <<<"${output}" | head -n 1)"
  assert_eq "the note names both paths, the zone, and the way to retire the stand-in" \
    "note: ${tz} is absent on this host (Ubuntu 26.04 and Debian trixie retire it), so the coder service reads 'America/Chicago' from ${standin} instead. To retire the stand-in: printf '%s\\n' America/Chicago | sudo tee ${tz} >/dev/null" \
    "${note_line}"

  # Exactly the zone and one newline: the resolver in the container reads one line and
  # trusts it, so neither a blank nor a trailing space may ride along.
  assert_eq "the stand-in holds the zone" 'America/Chicago' "$(cat "${standin}")"
  assert_eq "the stand-in is the zone and one newline" "16" "$(wc -c <"${standin}" | tr -d ' ')"
  # Write-then-move: the finished file is the only thing left in the directory, so a
  # crashed run cannot leave a half-written .tmp for the next one to read.
  assert_eq "no .tmp survives beside the stand-in" "${standin}" \
    "$(find "${state}" -mindepth 1 -print)"

  # The export is what compose interpolates, so this shell's environment has to be the
  # one that changed; the `run` above kept its own.
  host_timezone_bind_source "${tz}" "America/Chicago" "${state}" >/dev/null 2>&1 || rc=$?
  [ "${rc}" -eq 0 ]
  assert_eq "the bind source is exported for the compose interpolation" \
    "${standin}" "${STACK_TIMEZONE_SOURCE:-}"
}

@test "host_state: host_timezone_bind_source takes the pin first and the host clock after" {
  # The pin wins when it is a usable name, because compose hands that same string to the
  # service as TZ and the file the resolver reads has to agree with it -- even when this
  # host would have answered something else, and even when the tree holds no such file.
  # An unusable pin (empty, or not shaped like a zone) has to fall through to the host's
  # own clock rather than write a nonsense name the resolver would only reject.
  local zi="${BATS_TEST_TMPDIR}/usr/share/zoneinfo"
  local tz="${BATS_TEST_TMPDIR}/etc/timezone"
  local link="${BATS_TEST_TMPDIR}/etc/localtime"
  local state="${BATS_TEST_TMPDIR}/state"
  local unusable

  mkdir -p "${zi}/Europe" "$(dirname "${tz}")"
  printf 'TZif2\n' >"${zi}/Europe/Berlin"
  ln -s "${zi}/Europe/Berlin" "${link}"
  export HOST_LOCALTIME_LINK="${link}" HOST_ZONEINFO_DIR="${zi}"

  run --separate-stderr host_timezone_bind_source "${tz}" "America/Chicago" "${state}"
  [ "${status}" -eq 0 ]
  assert_eq "a usable pin outranks the host's own zone" 'America/Chicago' "$(cat "${state}/timezone")"

  for unusable in "" " " "/etc/timezone" "a//b" "Not A Zone" "New.York"; do
    rm -rf "${state}"
    run --separate-stderr host_timezone_bind_source "${tz}" "${unusable}" "${state}"
    [ "${status}" -eq 0 ]
    assert_eq "the unusable pin [${unusable}] falls through to the host clock" \
      'Europe/Berlin' "$(cat "${state}/timezone")"
  done
}

@test "host_state: host_timezone_bind_source refuses a host that names no zone" {
  # A host that cannot name a zone is left exactly as it was, for the same reason the
  # leftover directory is: an empty stand-in would move the UTC bug inside the container,
  # which is the one thing this seam exists to prevent. Nothing is created at all, not
  # even the state directory, so the report later has the untouched host to explain -- and
  # STACK_TIMEZONE_SOURCE stays unset so compose falls through to the plain host path and
  # meets the daemon's loud refusal rather than a file that was never written.
  local tz="${BATS_TEST_TMPDIR}/etc/timezone"
  local state="${BATS_TEST_TMPDIR}/state"

  mkdir -p "$(dirname "${tz}")"
  export HOST_LOCALTIME_LINK="${BATS_TEST_TMPDIR}/etc/no-such-link"
  export HOST_ZONEINFO_DIR="${BATS_TEST_TMPDIR}/no-zoneinfo"

  run --separate-stderr host_timezone_bind_source "${tz}" "" "${state}"
  [ "${status}" -eq 1 ]
  [ -z "${output}" ]
  [ -z "${stderr}" ]
  [ ! -e "${state}" ]

  # An unusable pin runs into the same wall.
  run --separate-stderr host_timezone_bind_source "${tz}" "/etc/timezone" "${state}"
  [ "${status}" -eq 1 ]
  [ ! -e "${state}" ]

  host_timezone_bind_source "${tz}" "" "${state}" >/dev/null 2>&1 || true
  [ -z "${STACK_TIMEZONE_SOURCE:-}" ]
}

@test "host_state: host_timezone_bind_source leaves an occupied path for the report to name" {
  # Only an absent path is filled. The root-owned DIRECTORY the old KEY:TARGET:ro short
  # form used to create, a link pointing at nothing, and a file this user cannot read all
  # need a human with sudo to clear, and a stand-in that made the bring-up succeed would
  # bury the evidence host_clock_files_report has to print. Each answers 1 and writes
  # nothing, so the state directory never appears.
  local tz="${BATS_TEST_TMPDIR}/etc/timezone"
  local state="${BATS_TEST_TMPDIR}/state"

  mkdir -p "$(dirname "${tz}")"
  mkdir -p "${tz}"
  run --separate-stderr host_timezone_bind_source "${tz}" "America/Chicago" "${state}"
  [ "${status}" -eq 1 ]
  [ -z "${output}" ]
  [ -z "${stderr}" ]
  [ ! -e "${state}" ]
  rmdir "${tz}"

  ln -s "${BATS_TEST_TMPDIR}/gone" "${tz}"
  run --separate-stderr host_timezone_bind_source "${tz}" "America/Chicago" "${state}"
  [ "${status}" -eq 1 ]
  [ -z "${output}" ]
  [ ! -e "${state}" ]
  rm -f "${tz}"

  printf 'America/Chicago\n' >"${tz}"
  chmod 000 "${tz}"
  if [[ -r ${tz} ]]; then
    chmod 644 "${tz}"
    skip "this runtime reads a 000 file, so no unreadable timezone file can be built here"
  fi
  run --separate-stderr host_timezone_bind_source "${tz}" "America/Chicago" "${state}"
  [ "${status}" -eq 1 ]
  [ -z "${output}" ]
  [ ! -e "${state}" ]
  chmod 644 "${tz}"
}

@test "host_state: host_timezone_bind_source warns when the stand-in has nowhere to go" {
  # Both write failures answer 1 with a warning naming what they could not touch: a state
  # dir that cannot be created (something else already sits at that path) and one that
  # cannot be written. Neither invents a partial stand-in -- the bring-up falls through to
  # the loud daemon refusal instead, which is the answer an operator can act on.
  local zi="${BATS_TEST_TMPDIR}/usr/share/zoneinfo"
  local tz="${BATS_TEST_TMPDIR}/etc/timezone"
  local blocked="${BATS_TEST_TMPDIR}/blocked"
  local sealed="${BATS_TEST_TMPDIR}/sealed"
  local warn_line

  mkdir -p "${zi}" "$(dirname "${tz}")"
  printf 'TZif2\n' >"${zi}/UTC"

  printf 'not a directory\n' >"${blocked}"
  run --separate-stderr host_timezone_bind_source "${tz}" "UTC" "${blocked}"
  [ "${status}" -eq 1 ]
  warn_line="$(grep -F 'warning: cannot create' <<<"${output}" | head -n 1)"
  assert_eq "the create failure names the directory" \
    "warning: cannot create ${blocked} to stand in for the missing ${tz}" "${warn_line}"
  [ ! -e "${blocked}/timezone" ]

  # The directory exists but this user cannot write it: mkdir -p succeeds and the
  # write-then-move is what fails, so the .tmp the subshell could not create has to be
  # cleaned up as well as the stand-in never appearing.
  mkdir -p "${sealed}"
  chmod a-w "${sealed}"
  if [[ -w ${sealed} ]]; then
    chmod 755 "${sealed}"
    skip "this runtime writes into a chmod a-w directory, so no sealed state dir can be built here"
  fi
  run --separate-stderr host_timezone_bind_source "${tz}" "UTC" "${sealed}"
  [ "${status}" -eq 1 ]
  assert_match "the write failure names the stand-in" \
    "warning: cannot write ${sealed}/timezone to stand in for the missing ${tz}" "${output}"
  [ ! -e "${sealed}/timezone" ]
  [ ! -e "${sealed}/timezone.tmp" ]
  chmod 755 "${sealed}"
}

@test "host_state: host_timezone_bind_source resolves its state dir in one order" {
  # Three ways to say where the stand-in lives, and the order is the contract: the
  # argument wins (how a suite or an operator aims one run at one tree), then
  # HOST_TIMEZONE_FALLBACK_DIR, then XDG_STATE_HOME. Only the winner is written to --
  # a case that also grew a file under a loser would pass while writing into a tree its
  # operator never named. The trailing slash on XDG_STATE_HOME is trimmed, so the path
  # reads xdg/evo-t1-coder-stack and not xdg//evo-t1-coder-stack.
  local zi="${BATS_TEST_TMPDIR}/usr/share/zoneinfo"
  local tz="${BATS_TEST_TMPDIR}/etc/timezone"
  local by_arg="${BATS_TEST_TMPDIR}/by-arg"
  local by_env="${BATS_TEST_TMPDIR}/by-env"
  local xdg="${BATS_TEST_TMPDIR}/xdg/"
  local note_line

  mkdir -p "${zi}" "$(dirname "${tz}")"
  printf 'TZif2\n' >"${zi}/UTC"

  export HOST_TIMEZONE_FALLBACK_DIR="${by_env}" XDG_STATE_HOME="${xdg}"
  run --separate-stderr host_timezone_bind_source "${tz}" "UTC" "${by_arg}"
  [ "${status}" -eq 0 ]
  assert_eq "the argument outranks both defaults" 'UTC' "$(cat "${by_arg}/timezone")"
  [ ! -e "${by_env}" ]
  [ ! -e "${xdg}" ]

  run --separate-stderr host_timezone_bind_source "${tz}" "UTC"
  [ "${status}" -eq 0 ]
  assert_eq "the env var outranks XDG_STATE_HOME" 'UTC' "$(cat "${by_env}/timezone")"
  [ ! -e "${xdg}" ]

  unset HOST_TIMEZONE_FALLBACK_DIR
  run --separate-stderr host_timezone_bind_source "${tz}" "UTC"
  [ "${status}" -eq 0 ]
  note_line="$(grep -F 'is absent on this host' <<<"${output}" | head -n 1)"
  [[ "${note_line}" == *"/xdg/evo-t1-coder-stack/timezone instead"* ]]
  assert_eq "XDG_STATE_HOME keeps the stack's own subdirectory" 'UTC' \
    "$(cat "${xdg%/}/evo-t1-coder-stack/timezone")"
}

@test "host_state: host_timezone_bind_source falls back to \$HOME/.local/state with no XDG_STATE_HOME" {
  # The last rung under nothing named is the XDG default state path below $HOME. It is
  # pinned against a scratch HOME on purpose: a case that let this land in the real
  # ~/.local/state would leave a stack-owned timezone file behind on every gate run.
  local zi="${BATS_TEST_TMPDIR}/usr/share/zoneinfo"
  local tz="${BATS_TEST_TMPDIR}/etc/timezone"
  local home="${BATS_TEST_TMPDIR}/home"
  local expected

  mkdir -p "${zi}" "$(dirname "${tz}")"
  printf 'TZif2\n' >"${zi}/UTC"
  unset HOST_TIMEZONE_FALLBACK_DIR XDG_STATE_HOME
  export HOME="${home}"

  run --separate-stderr host_timezone_bind_source "${tz}" "UTC"
  [ "${status}" -eq 0 ]
  expected="${home}/.local/state/evo-t1-coder-stack/timezone"
  assert_eq "the default state dir sits under HOME" 'UTC' "$(cat "${expected}")"
  [[ "${output}" == *"${expected} instead"* ]]
}

@test "host_state: host_clock_files_report takes its timezone path from the seam, then the stand-in" {
  # With no $2 the path comes from HOST_TIMEZONE_FILE, then STACK_TIMEZONE_SOURCE (the
  # stand-in host_timezone_bind_source just exported, which is now what the bind actually
  # mounts), then /etc/timezone. The order is what keeps the pre-flight asking about the
  # source compose will really mount: check the wrong one and it either refuses a
  # bring-up that has a valid source or blesses one whose source is gone -- and it never
  # reads the real /etc path to an operator who aimed both seams elsewhere.
  local zi="${BATS_TEST_TMPDIR}/usr/share/zoneinfo"
  local host_tz="${BATS_TEST_TMPDIR}/host/host-timezone"
  local standin="${BATS_TEST_TMPDIR}/state/timezone"
  local link="${BATS_TEST_TMPDIR}/host/host-localtime"

  mkdir -p "${zi}/Asia" "$(dirname "${host_tz}")" "$(dirname "${standin}")"
  printf 'TZif2\n' >"${zi}/Asia/Tokyo"
  printf 'Asia/Tokyo\n' >"${standin}"
  ln -s "${zi}/Asia/Tokyo" "${link}"
  export HOST_LOCALTIME_LINK="${link}" HOST_ZONEINFO_DIR="${zi}"

  # The stand-in is the source now, and it is healthy: silence, where a report still
  # looking at /etc/timezone would have refused the create.
  export STACK_TIMEZONE_SOURCE="${standin}"
  run --separate-stderr host_clock_files_report
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
  [ -z "${stderr}" ]

  # The seam outranks the stand-in: an operator who named their own path is answered
  # about that path, and the stand-in compose is not mounting stays out of it.
  export HOST_TIMEZONE_FILE="${host_tz}"
  run --separate-stderr host_clock_files_report
  [ "${status}" -eq 1 ]
  [[ "${stderr}" == *"error: ${host_tz} does not exist on this host"* ]]
  [[ "${stderr}" != *"${standin}"* ]]
  assert_not_match "the real /etc path is never named" '/etc/timezone' "${stderr}"

  # Seam unset and only the stand-in named: THAT path is the one complained about,
  # because it is the one compose was told to bind.
  unset HOST_TIMEZONE_FILE
  rm -f "${standin}"
  run --separate-stderr host_clock_files_report
  [ "${status}" -eq 1 ]
  [[ "${stderr}" == *"error: ${standin} does not exist on this host"* ]]
  assert_not_match "the real /etc path is still never named" '/etc/timezone' "${stderr}"
  assert_not_match "the report never preaches the retired route" \
    'dpkg-reconfigure tzdata writes both files' "${output}"
}

# --- host_reboot_scheduled_report ------------------------------------------------
# A box that is already promised to go down takes a bring-up, and any agent session
# attached to it, down with it, and nothing in a compose file says so. logind parks a
# pending shutdown in one file under /run (USEC=, MONOTONIC=, WARN_WALL=, MODE=) and
# apt reboots on its own once an operator opts the unattended upgrade into it. This
# report is advice: it prints a section when it finds either promise and prints
# nothing at all on a host that made neither, and it returns 0 whatever it found,
# because "this host keeps rebooting" is exactly the host an operator may want to
# bring the stack back up on. Every case hands both paths over explicitly, so the
# real /run/systemd/shutdown/scheduled and the real /etc/apt/apt.conf.d never decide
# an answer here.

@test "host_state: host_reboot_scheduled_report is silent on a host that promised neither" {
  # Silence is the whole contract on a healthy host, and it has to be total: this
  # runs on every single bring-up, so a section printed for no reason is noise the
  # operator learns to skip - and the one line that would matter then goes unread.
  local scheduled="${BATS_TEST_TMPDIR}/run/systemd/shutdown/scheduled"
  local apt="${BATS_TEST_TMPDIR}/etc/apt/apt.conf.d"
  mkdir -p "${apt}"

  run --separate-stderr host_reboot_scheduled_report "${scheduled}" "${apt}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
  [ -z "${stderr}" ]
}

@test "host_state: host_reboot_scheduled_report names a pending reboot and the command that cancels it" {
  # The case the tripwire exists for: an updater ran 'shutdown -r +30', nobody said
  # so, and the box went down mid-session. The mode, the file it read, and the undo
  # all have to be in the report, and the run still has to answer 0.
  local scheduled="${BATS_TEST_TMPDIR}/run/systemd/shutdown/scheduled"
  local apt="${BATS_TEST_TMPDIR}/etc/apt/apt.conf.d"
  mkdir -p "$(dirname "${scheduled}")" "${apt}"
  printf 'USEC=1767225600000000\nMONOTONIC=42949672960\nWARN_WALL=1\nMODE=reboot\n' >"${scheduled}"

  run --separate-stderr host_reboot_scheduled_report "${scheduled}" "${apt}"
  [ "${status}" -eq 0 ]
  assert_match "the section is printed" '^== Host reboot ==$' "${output}"
  assert_eq "exactly one section" "1" \
    "$(grep -c -e '^== Host reboot ==$' <<<"${output}" || true)"
  assert_match "the warning names the pending reboot" \
    '^warning: systemd has this box scheduled to reboot' "${output}"
  assert_match "the warning names the file it read" "\\(${scheduled}\\)" "${output}"
  assert_match "the note names the undo" "sudo shutdown --cancel" "${output}"
}

@test "host_state: host_reboot_scheduled_report reads the mode instead of calling every promise a reboot" {
  # MODE is what logind writes, and it also says halt, poweroff and kexec. A report
  # that hardcoded 'reboot' would tell an operator to cancel a shutdown that is not
  # coming, and hide the one that is.
  local scheduled="${BATS_TEST_TMPDIR}/run/systemd/shutdown/scheduled"
  local apt="${BATS_TEST_TMPDIR}/etc/apt/apt.conf.d"
  mkdir -p "$(dirname "${scheduled}")" "${apt}"
  printf 'USEC=1767225600000000\nMODE=halt\n' >"${scheduled}"

  run --separate-stderr host_reboot_scheduled_report "${scheduled}" "${apt}"
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"scheduled to halt"* ]]
  assert_not_match "the mode was read, not assumed" 'scheduled to reboot' "${output}"
  assert_match "the note still names the undo" "sudo shutdown --cancel" "${output}"
}

@test "host_state: host_reboot_scheduled_report renders a numeric USEC as the instant it names" {
  # USEC is microseconds since the epoch. The rendered wall clock is what tells an
  # operator whether they have an hour or a week, so the unit is pinned here: read
  # the same digits as seconds or as nanoseconds and this line no longer answers.
  if ! date -d "@0" '+%Y-%m-%d' >/dev/null 2>&1; then
    skip "this runtime's date has no -d, so there is no wall clock to render"
  fi
  local scheduled="${BATS_TEST_TMPDIR}/run/systemd/shutdown/scheduled"
  local apt="${BATS_TEST_TMPDIR}/etc/apt/apt.conf.d"
  local when line
  mkdir -p "$(dirname "${scheduled}")" "${apt}"
  printf 'USEC=1767225600000000\nMONOTONIC=42949672960\nMODE=reboot\n' >"${scheduled}"
  when="$(date -d '@1767225600' '+%Y-%m-%d %H:%M:%S %Z')"

  run --separate-stderr host_reboot_scheduled_report "${scheduled}" "${apt}"
  [ "${status}" -eq 0 ]
  line="$(grep -F 'systemd has this box scheduled' <<<"${output}" | head -n 1)"
  assert_eq "the warning carries the instant USEC names" \
    "warning: systemd has this box scheduled to reboot at ${when} (${scheduled})" \
    "${line}"
}

@test "host_state: host_reboot_scheduled_report still reports the mode when USEC renders no time" {
  # Three shapes with no usable instant: junk where the digits should be, no USEC
  # line at all, and a date that refuses the value it is handed. An operator who is
  # not told the mode is worse off than one told the mode without the hour, and none
  # of the three is a reason to print nothing or to die on the parse.
  local scheduled="${BATS_TEST_TMPDIR}/run/systemd/shutdown/scheduled"
  local apt="${BATS_TEST_TMPDIR}/etc/apt/apt.conf.d"
  local no_date="${BATS_TEST_TMPDIR}/date-refuses"
  local line saved_path
  mkdir -p "$(dirname "${scheduled}")" "${apt}" "${no_date}"
  printf '%s\n' '#!/usr/bin/env bash' 'exit 1' >"${no_date}/date"
  chmod 755 "${no_date}/date"

  printf 'USEC=soon\nMODE=poweroff\n' >"${scheduled}"
  run --separate-stderr host_reboot_scheduled_report "${scheduled}" "${apt}"
  [ "${status}" -eq 0 ]
  line="$(grep -F 'systemd has this box scheduled' <<<"${output}" | head -n 1)"
  assert_eq "junk USEC: the mode, no time" \
    "warning: systemd has this box scheduled to poweroff (${scheduled})" "${line}"

  printf 'MONOTONIC=42949672960\nMODE=poweroff\n' >"${scheduled}"
  run --separate-stderr host_reboot_scheduled_report "${scheduled}" "${apt}"
  [ "${status}" -eq 0 ]
  line="$(grep -F 'systemd has this box scheduled' <<<"${output}" | head -n 1)"
  assert_eq "no USEC line: the mode, no time" \
    "warning: systemd has this box scheduled to poweroff (${scheduled})" "${line}"

  # Digits that the host's own date cannot turn into a time: the || true on that
  # substitution is what keeps this a mode-only line instead of an empty report.
  printf 'USEC=1767225600000000\nMODE=kexec\n' >"${scheduled}"
  saved_path="${PATH}"
  PATH="${no_date}:${PATH}"
  run --separate-stderr host_reboot_scheduled_report "${scheduled}" "${apt}"
  PATH="${saved_path}"
  [ "${status}" -eq 0 ]
  line="$(grep -F 'systemd has this box scheduled' <<<"${output}" | head -n 1)"
  assert_eq "date refuses the instant: the mode, no time, no crash" \
    "warning: systemd has this box scheduled to kexec (${scheduled})" "${line}"
  [ -z "${stderr}" ]
}

@test "host_state: host_reboot_scheduled_report contributes nothing for a pending file that names no MODE" {
  # USEC, MONOTONIC and WARN_WALL sit in the same file and none of them promises
  # anything: only the MODE line is the promise, so a file without it stays quiet
  # rather than announcing a shutdown whose kind is unknown.
  local scheduled="${BATS_TEST_TMPDIR}/run/systemd/shutdown/scheduled"
  local apt="${BATS_TEST_TMPDIR}/etc/apt/apt.conf.d"
  mkdir -p "$(dirname "${scheduled}")" "${apt}"
  printf 'USEC=1767225600000000\nMONOTONIC=42949672960\nWARN_WALL=1\n' >"${scheduled}"

  run --separate-stderr host_reboot_scheduled_report "${scheduled}" "${apt}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
  [ -z "${stderr}" ]
}

@test "host_state: host_reboot_scheduled_report stays silent when the pending path is a directory" {
  # /run/systemd/shutdown/scheduled is not ours, and anything that leaves a directory
  # there has to read as 'no promise', not as a report of its own. -r alone is true of
  # a directory, and reading from one makes the shell itself print the complaint
  # ahead of anything this function says, so the -f test plus the cat subshell are
  # what keep the section clean: silence, and no raw error line in either stream.
  local pending_dir="${BATS_TEST_TMPDIR}/run/systemd/shutdown/scheduled"
  local apt="${BATS_TEST_TMPDIR}/etc/apt/apt.conf.d"
  mkdir -p "${pending_dir}" "${apt}"

  run --separate-stderr host_reboot_scheduled_report "${pending_dir}" "${apt}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
  [ -z "${stderr}" ]
  assert_not_match "no raw shell error reaches the report" 'read error' "${output}${stderr}"
  assert_not_match "and no read complaint at all" 'Is a directory' "${output}${stderr}"
}

@test "host_state: host_reboot_scheduled_report is silent about a pending file it cannot read" {
  # A file this shell may not open proves no promise: it cannot be parsed, so nothing
  # is claimed. A raw cat or read complaint would be the operator's own permissions
  # problem leaking into a bring-up report.
  local scheduled="${BATS_TEST_TMPDIR}/run/systemd/shutdown/scheduled"
  local apt="${BATS_TEST_TMPDIR}/etc/apt/apt.conf.d"
  mkdir -p "$(dirname "${scheduled}")" "${apt}"
  printf 'USEC=1767225600000000\nMODE=reboot\n' >"${scheduled}"
  chmod 000 "${scheduled}"
  if [[ -r ${scheduled} ]]; then
    skip "this runtime reads a 000 file, so no unreadable pending file can be built here"
  fi

  run --separate-stderr host_reboot_scheduled_report "${scheduled}" "${apt}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
  [ -z "${stderr}" ]
}

@test "host_state: host_reboot_scheduled_report fires on an apt conf that lets the unattended upgrade reboot" {
  # The other door, and the one the reboot this branch was cut for came through: an
  # operator who set Automatic-Reboot "true" gets the box back up on its own after a
  # package run, stack included. The warning has to name the file that opted in,
  # because that is the file they have to edit.
  local scheduled="${BATS_TEST_TMPDIR}/run/systemd/shutdown/scheduled"
  local apt="${BATS_TEST_TMPDIR}/etc/apt/apt.conf.d"
  local line
  mkdir -p "${apt}"
  printf 'Unattended-Upgrade::Remove-Unused-Dependencies "false";\nUnattended-Upgrade::Automatic-Reboot "true";\n' \
    >"${apt}/50unattended-upgrades"

  run --separate-stderr host_reboot_scheduled_report "${scheduled}" "${apt}"
  [ "${status}" -eq 0 ]
  assert_match "the section is printed" '^== Host reboot ==$' "${output}"
  line="$(grep -F 'unattended upgrade is allowed to reboot' <<<"${output}" | head -n 1)"
  assert_eq "one warning naming the file that opted in" \
    'warning: apt'"'"'s unattended upgrade is allowed to reboot this box when it finishes (50unattended-upgrades sets Unattended-Upgrade::Automatic-Reboot "true")' \
    "${line}"
  assert_match "the note names the undo" "sudo shutdown --cancel" "${output}"
}

@test "host_state: host_reboot_scheduled_report ignores the commented opt-in the shipped conf carries" {
  # The exact line from the /etc/apt/apt.conf.d/50unattended-upgrades that ships:
  # commented out with //, because Ubuntu does not opt a host into a reboot. A matcher
  # that reads the key without the comment guard warns on every Ubuntu box, which is
  # how an advisory check loses its right to be read. The two commented neighbours
  # below are the sloppier matcher's trap: -WithUsers "true" is one .* away.
  local scheduled="${BATS_TEST_TMPDIR}/run/systemd/shutdown/scheduled"
  local apt="${BATS_TEST_TMPDIR}/etc/apt/apt.conf.d"
  mkdir -p "${apt}"
  printf '//Unattended-Upgrade::Automatic-Reboot "true";\n//Unattended-Upgrade::Automatic-Reboot-WithUsers "true";\n//Unattended-Upgrade::Automatic-Reboot-Time "02:00";\n' \
    >"${apt}/50unattended-upgrades"

  run --separate-stderr host_reboot_scheduled_report "${scheduled}" "${apt}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
  [ -z "${stderr}" ]
}

@test "host_state: host_reboot_scheduled_report is silent about a commented false, a missing apt dir and an empty one" {
  # Three more shapes that must not print: the same commented key carrying "false"
  # (the line above it in the shipped file, so a matcher that stopped at the key would
  # fire), a host with no unattended-upgrades installed at all, and a directory that
  # exists but holds nothing.
  local scheduled="${BATS_TEST_TMPDIR}/run/systemd/shutdown/scheduled"
  local apt="${BATS_TEST_TMPDIR}/etc/apt/apt.conf.d"
  mkdir -p "${apt}"
  printf '//Unattended-Upgrade::Automatic-Reboot "false";\n' >"${apt}/50unattended-upgrades"

  run --separate-stderr host_reboot_scheduled_report "${scheduled}" "${apt}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
  [ -z "${stderr}" ]

  rm -rf "${apt}"
  run --separate-stderr host_reboot_scheduled_report "${scheduled}" "${apt}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
  [ -z "${stderr}" ]

  mkdir -p "${apt}"
  run --separate-stderr host_reboot_scheduled_report "${scheduled}" "${apt}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
  [ -z "${stderr}" ]
}

@test "host_state: host_reboot_scheduled_report reports both promises and answers 0 anyway" {
  # It is advice, never a gate: two findings print two warnings, the summary stays
  # the caller's, and the return is 0 so no bring-up is refused by a host that merely
  # has a reboot queued. The systemd line leads and the apt line follows, one per
  # finding, so an operator can tell which door to close.
  local scheduled="${BATS_TEST_TMPDIR}/run/systemd/shutdown/scheduled"
  local apt="${BATS_TEST_TMPDIR}/etc/apt/apt.conf.d"
  mkdir -p "$(dirname "${scheduled}")" "${apt}"
  printf 'USEC=1767225600000000\nMODE=reboot\n' >"${scheduled}"
  printf 'Unattended-Upgrade::Automatic-Reboot "true";\n' >"${apt}/50unattended-upgrades"

  run --separate-stderr host_reboot_scheduled_report "${scheduled}" "${apt}"
  [ "${status}" -eq 0 ]
  assert_eq "one warning per promise" "2" \
    "$(grep -c -e '^warning: ' <<<"${output}" || true)"
  [[ "${output}" == *"systemd has this box scheduled"* ]]
  [[ "${output}" == *"unattended upgrade is allowed to reboot"* ]]
  assert_match "the note closes the section" "sudo shutdown --cancel" "${output}"
}
