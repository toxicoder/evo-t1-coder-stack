---
title: NOCA computer-use lane
description: "NVIDIA NOCA on the stack host: the host Go CLI, the OpenShell gateway as a host user service, the loopback router on 127.0.0.1:8090 wired to this stack's LiteLLM aliases, and the sandbox, vm, and task steps with the approvals and the audit reads that gate them."
tags: [noca, agents, sandbox, host, safety]
---

# NOCA computer-use lane

**What's on this page**

- What NOCA is, and where each piece runs: a host Go CLI, the OpenShell gateway as a
  host user service, a loopback model router, a sandboxed Python agent, and
  Multipass or BYOVM targets
- Installing `noca` on the stack host, from a release archive or from source
- The gateway lifecycle, and the destroy that waits for your confirmation
- Wiring the loopback router to this stack's LiteLLM with
  `bazelisk run //scripts:noca-check -- --print-wiring`
- The vision caveat: what a screenshot loop needs, and which stack alias does not
  give it
- The sandbox, vm, and task walkthrough: create, link, start, approve, audit, destroy
- The MCP option for the stack SearXNG lane, and the security notes
- Reference tables for the checks and the commands

**What this enables**

- Running a computer-use agent under its own gateway and its own router, with this
  stack as the only model transport it can reach
- Wiring two routes to aliases the stack already has - `noca/planning` to `agent` and
  `noca/general` to `agent-swarm` - without adding a LiteLLM alias
- Driving sandboxes and VMs from the host, with the approvals and the audit trail
  staying in your hands

NOCA is the NVIDIA Open Computer Agent toolkit
(https://github.com/NVIDIA/NOCA): a host Go CLI named `noca`, an OpenShell v0.1.4
gateway, a loopback model router, sandboxed Python agents, and Multipass or BYOVM
targets. It is experimental, and Apache-2.0.

It is a second computer-use lane, not a replacement for the session's own subagent
fleet. Use it when the work needs an agent that drives a machine under its own
gateway and router; use the session lanes when the work is edits in a checkout.

The stack seeds a `noca-ops` skill for both agents - the Grok Build seed and the
Hermes skill at `hermes/skills/noca-ops/SKILL.md`. Both carry the wiring facts below
and the same safety rules, so an agent asked to operate NOCA reads the same page a
human would.

Related:

- [litellm-routing.md](litellm-routing.md) (the aliases the routes point at)
- [hermes.md](hermes.md) (the host assistant, and the skills it loads)
- [troubleshooting.md](troubleshooting.md) (the stack's error index)

## Quick actions

| Task | Command | When |
|---|---|---|
| Is `noca` on this host? | `bazelisk run //scripts:noca-check` | the first thing to run, and the read-only sweep after that |
| Print the wiring commands | `bazelisk run //scripts:noca-check -- --print-wiring` | on any host, `noca` present or not |
| Machine-readable sweep | `bazelisk run //scripts:noca-check -- --json` | when a script reads the answer |
| Is the gateway up? | `noca gateway status` | before anything talks through it |
| What is wired? | `noca router route list` | after the wiring below |

`bazelisk run //scripts:noca-check` takes `--json`, `--print-wiring`, and
`-h|--help`. `--print-wiring` prints the wiring commands without requiring `noca` on
PATH, so the wiring is readable on the host before the binary is installed.

## Where each piece runs

| Piece | Where it runs | Notes |
|---|---|---|
| `noca` | the stack host | the Go CLI; every verb on this page runs from a host shell |
| OpenShell v0.1.4 gateway | the stack host, as a user service | not a compose service: `docker compose` neither starts nor stops it |
| model router | the stack host, loopback | fixed port 8090, bound to `127.0.0.1` only |
| Python agent | inside a sandbox | reaches the router at `http://host.openshell.internal:8090/v1` |
| targets | Multipass, or a BYOVM over SSH | `noca vm list` shows what this host has |

## Install on the stack host

You run this, on the stack host, as your own user. The stack ships no installer for
`noca` and adds no wrapper around it.

**No release archive may exist yet.** Public-release approval is pending, so a GitHub
Release carrying `noca_<version>_<os>_<arch>.tar.gz` and its `checksums.txt` may not
be published. Until it is, the from-source path is the stated one.

From source, today:

```sh
# the stack host: clone the upstream repository and build the noca binary with the
# Go toolchain, following the build instructions the repository itself ships
git clone https://github.com/NVIDIA/NOCA.git
```

The build commands are upstream's and this page does not repeat them, because the
release layout is not settled. Put the resulting `noca` binary somewhere on your host
shell's PATH.

From a release archive, once one exists:

```sh
# the stack host, in the directory holding both files from the same release
sha256sum noca_<version>_<os>_<arch>.tar.gz
grep noca_ checksums.txt
```

The two digests have to match before you unpack anything. Then put the binary on
PATH the same way.

Never pipe a downloaded installer into a shell. There is no `curl ... | sh` step in
this lane, and there should not be one added to it.

## Gateway lifecycle

| Task | Command | When |
|---|---|---|
| Start it | `noca gateway start` | once per boot, or after a stop |
| Is it up? | `noca gateway status` | before anything talks through it |
| Stop it | `noca gateway stop` | when the lane is idle and you want it down |
| Destroy it | `noca gateway destroy` | only with your confirmation: it takes the gateway and its state with it |

The gateway is a host user service, so nothing in `docker compose` restarts it and
nothing in the stack's own CLIs stops it. `noca gateway status` is the only proof it
is up.

## Wire the router to LiteLLM

Print the wiring, then run what it printed:

```sh
bazelisk run //scripts:noca-check -- --print-wiring
```

The commands it prints are the provider and the two routes:

```sh
noca router provider create --name litellm --type openai --base-url http://127.0.0.1:4000/v1 --api-key-env LITELLM_MASTER_KEY
noca router route add --alias noca/planning --provider litellm --model agent --timeout 120
noca router route add --alias noca/general --provider litellm --model agent-swarm --timeout 60
```

Read the seams in those three lines before you run them:

- The provider is `openai`-typed and points at the stack's own LiteLLM at
  `http://127.0.0.1:4000/v1`, as seen from the host shell. LiteLLM stays the sole
  model transport for this lane.
- The key is named, never given: `--api-key-env LITELLM_MASTER_KEY` names the
  environment variable the provider reads. Its value appears in no command, no
  route, no config file, and no commit.
- The two routes point at aliases the stack already has. No new LiteLLM alias is
  added, and no cloud model id belongs in this wiring.

Then prove it took:

```sh
noca router status
noca router provider list
noca router route list
noca router probe <target>
```

The router binds `127.0.0.1` on fixed port 8090 and advertises
`http://host.openshell.internal:8090/v1` to the sandboxes. It is loopback-only and
is never LAN-proxied; no proxy rule and no public name belongs in front of it.

## Vision: read a screenshot, or do not

Stated plainly, because it is the caveat that stops a first run:

- No alias in `litellm/config.yaml` declares vision capability. `noca/planning` and
  `noca/general` resolve to `agent` and `agent-swarm`, and neither is a vision model
  on this stack.
- A NOCA loop that reads screenshots needs a vision-capable model. Wire one
  deliberately - your own provider and your own route alias - or keep the task to
  steps that do not look at a screen.
- `noca router probe <target>` is the operator step that proves which model answers
  before you send a task through it. Run it; do not assume the route is enough.

## Sandbox, vm, and a task

Work the steps in order. Each is read-only unless the step says otherwise.

1. `bazelisk run //scripts:noca-check` - the CLI is on PATH and the sweep is clean.
2. `noca gateway status` - the gateway is up.
3. Wire the router (the section above), then `noca router route list`.
4. `noca vm list` - the Multipass and BYOVM targets this host has.
5. `noca sandbox list` - what already exists, before you create anything.
6. Create the sandbox and link it to a target. These are the upstream CLI's verbs and
   this page names no flags for them: run the CLI's own help on the host for the
   exact spelling. Never destroy a sandbox, a vm, or the gateway you did not create
   in this session.
7. Start the task, and keep the id it prints.
8. Follow it with `noca task status <id>`, `noca task events <id>`, and
   `noca task logs <id>`.
9. Approvals stay on the host and in your hands. A task that requests a privileged
   action waits for you; nobody approves on your behalf, and an agent that offers to
   self-approve is wrong.
10. Audit: the event and log reads, plus `noca mcp list`, are the trail. Report what
    they showed, not what you expected them to show.
11. Teardown, each with your confirmation first: `noca sandbox destroy`,
    `noca vm destroy`, `noca gateway destroy`.

## The MCP option: the stack SearXNG lane

`noca mcp add` registers an MCP server with NOCA. Register the stack's SearXNG lane
only when `searxng-mcp-server` exists on the CLI host: look for the binary first,
and register nothing when it is missing. `noca mcp list` shows what is registered.

The github MCP lane stays unregistered. Do not run `noca mcp add` for it, and do not
hand NOCA a GitHub token. Web research for this lane stays on the stack SearXNG.

## Security notes

- The router is loopback-only, on fixed port 8090, and never LAN-proxied. A sandbox
  reaches it at `http://host.openshell.internal:8090/v1`; nothing off the host does.
- Approvals are host-owned. A NOCA task waits for you on the host; there is no path
  in this lane that lets an agent approve its own privileged action.
- No secret in argv. The provider takes the key by environment variable name
  (`--api-key-env LITELLM_MASTER_KEY`), and the value is never typed, pasted,
  committed, or printed. Name the key; the operator CLI that owns the value prints
  it.
- `bazelisk run //scripts:noca-check` is a read. Its `--json` form is for scripts
  that read the answer, and it changes nothing on the host.

## Commands

| Task | Command | When |
|---|---|---|
| Host health sweep | `bazelisk run //scripts:noca-check` | first, and after any change |
| The same, for a script | `bazelisk run //scripts:noca-check -- --json` | when a program reads the answer |
| The wiring commands | `bazelisk run //scripts:noca-check -- --print-wiring` | before install, or on another host |
| Help | `bazelisk run //scripts:noca-check -- --help` | when a flag is not clear |
| CLI version | `noca version` | after install |
| Gateway state | `noca gateway status` | before anything talks through it |
| Router state | `noca router status` | after wiring |
| List routes | `noca router route list` | after wiring |
| List providers | `noca router provider list` | after wiring |
| Prove a route answers | `noca router probe <target>` | before a task, and after any rewire |
| List sandboxes | `noca sandbox list` | before any sandbox work |
| List targets | `noca vm list` | before linking a sandbox |
| List MCP servers | `noca mcp list` | the audit trail of what NOCA may reach |
| Task state | `noca task status <id>` | while a task runs |
| Task events | `noca task events <id>` | the audit trail of one task |
| Task logs | `noca task logs <id>` | when an event says something went wrong |
| Stop the gateway | `noca gateway stop` | when the lane is idle |
| Destroy a sandbox | `noca sandbox destroy` | with your confirmation |
| Destroy a target | `noca vm destroy` | with your confirmation |
| Destroy the gateway | `noca gateway destroy` | with your confirmation |
| Register the SearXNG lane | `noca mcp add` | only when `searxng-mcp-server` is on the host |
