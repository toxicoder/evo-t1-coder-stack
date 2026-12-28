---
name: noca-ops
description: "Operate NVIDIA NOCA from this stack: run the noca-check CLI, wire the loopback router to the stack LiteLLM, and drive sandboxes, VMs, and tasks through the approval and audit steps. Use when asked to set up or operate NOCA, its gateway, its router wiring, or a NOCA sandbox, VM, or task."
---

<!-- managed-by: evo-t1-coder-stack -- stack-seeded. To take this copy over, edit it
     and delete this marker line: a marker-free file is user-owned, and the seeder
     leaves it alone unless you pass --force. Deleting the file is undone - the
     workspace boot writes it again whenever it is absent. -->

# NOCA operations

## What NOCA is, and when to use it

NOCA is the NVIDIA Open Computer Agent toolkit (github.com/NVIDIA/NOCA): a host Go
CLI named `noca`, an OpenShell gateway, a loopback model router, sandboxed Python
agents, and Multipass/BYOVM targets. It is experimental and Apache-2.0. Use it when
the work needs a computer-use agent running under its own gateway and router, wired
into this stack's model transport -- not as a replacement for the session's own
subagent fleet.

## Operating procedure

Work the steps in order; each one is read-only unless stated.

1. **Check the CLI.** `bazelisk run //scripts:noca-check` proves `noca` is on the
   CLI host and reports what it can see. Flags: `--json`, `--print-wiring`,
   `-h|--help`. `--print-wiring` prints the wiring commands below without requiring
   `noca` on PATH.
2. **Gateway.** `noca gateway status` -- confirm the gateway is up before anything
   else talks through it.
3. **Wiring.** Create the LiteLLM provider and the two routes (commands below).
   Verify with `noca router status`, `noca router provider list`,
   `noca router route list`, and `noca router probe <target>`.
4. **Sandbox.** `noca sandbox list` before any sandbox work; never destroy one
   without explicit operator confirmation (safety rules below).
5. **VM.** `noca vm list` for Multipass/BYOVM targets.
6. **Task.** Drive tasks with `noca task status`, `noca task events`, and
   `noca task logs`.
7. **Approvals.** A task that requests a privileged action waits for the operator's
   approval; do not self-approve.
8. **Audit.** `noca mcp list` and the task event/log reads are the audit trail:
   report what they showed, not what you expected.

## Stack seams

- LiteLLM is the sole model transport: the provider's base URL is
  `http://127.0.0.1:4000/v1` (host shell) and the auth key NAME is
  `LITELLM_MASTER_KEY`, referenced by env name only, never as a value.
- Local lanes only. The routes wire to the stack's own LiteLLM aliases:
  `noca/planning` -> `agent`, `noca/general` -> `agent-swarm`. No new LiteLLM
  alias is added, and no cloud model id belongs anywhere in this wiring.
- The NOCA router binds `127.0.0.1` only, on fixed port 8090, and advertises
  `http://host.openshell.internal:8090/v1` to sandboxes. It is loopback-only and
  is never LAN-proxied.

## Wiring commands

    bazelisk run //scripts:noca-check -- --print-wiring

    noca router provider create --name litellm --type openai --base-url http://127.0.0.1:4000/v1 --api-key-env LITELLM_MASTER_KEY
    noca router route add --alias noca/planning --provider litellm --model agent --timeout 120
    noca router route add --alias noca/general --provider litellm --model agent-swarm --timeout 60

## Safety rules

- No secret in any argv or committed file. The provider names the env key
  `LITELLM_MASTER_KEY`; its value never appears in a command, a route, a config
  file, or a commit.
- Never destroy a sandbox, a VM, or the gateway without explicit operator
  confirmation. Listing and status reads are free; teardown is the operator's act.
- The github MCP lane stays unregistered with NOCA. Do not run `noca mcp add` for
  it, and do not hand NOCA a GitHub token.

## MCP option

The stack SearXNG lane may be registered with `noca mcp add` only when
`searxng-mcp-server` exists on the CLI host: check for the binary first, and
register nothing when it is missing. No other MCP server is registered.
