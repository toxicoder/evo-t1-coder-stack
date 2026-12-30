variable "image" {
  type        = string
  description = "Default for the Workspace image dropdown. Build the golden image with bazelisk run //scripts:build-dev-image, or point this at a Coder base image; a custom value is injected into the dropdown as its own option."
  default     = "evo-t1-dev:latest"
}

variable "grok_default_model" {
  type        = string
  description = "Grok catalog key used for new sessions. The default `agent-turbo` rides the Turbo vLLM box, so the orchestrator session runs on the fastest long-context streams while the Spark aliases carry the subagent fan-out. The Qwen2.5-Coder weights on the Arc Ollama return tool calls as plain text, so keep this on a Spark or turbo alias; the Arc qwen2.5:7b (the `chat` alias) does emit structured tool calls and is a viable offline substitute."
  default     = "agent-turbo"
}

variable "model_front_door" {
  type        = string
  description = "Front door for this workspace's model traffic: litellm, switchyard, or switchyard-api."
  default     = "litellm"
}

variable "switchyard_url" {
  type        = string
  description = "Switchyard plugin proxy base URL reachable from the workspace (via the Docker host gateway)."
  default     = "http://host.docker.internal:4001/v1"
}

variable "switchyard_api_url" {
  type        = string
  description = "Switchyard API shim base URL reachable from the workspace (via the Docker host gateway)."
  default     = "http://host.docker.internal:4002/v1"
}

variable "grok_subagents_lane" {
  type        = string
  description = "Grok catalog key the writer subagents run on, rendered into [subagents.models] in the workspace's ~/.grok/config.toml for exactly four keys: `general-purpose` (the type a spawn gets when it names none, so every writer in a fan-out), `implementer`, `documenter` and `tester`. The read/search, planning and skeptic keys have their own variables below, so this one places the writers and nothing else. It decides placement only: the in-flight width comes from grok_subagent_max_concurrent, so this is the knob a workspace turns on to spread a fan-out over every box rather than queue it behind one. The default `agent-swarm` is the fan-out choice and one of the six pin-lifted Spark aliases (agent-swarm, agent-swarm-high, agent-swarm-low, agent-explore, agent-review, agent-swarm-fast): its LiteLLM session pin is off, so the least-busy picker places each request on the healthy box with the fewest in flight and a wave of writers fills every box instead of one box's streams. `agent` is the rollback that puts them back on the same pinned Spark lane as the parent session; it is one of the five pin-keeping aliases (agent, agent-low, agent-medium, agent-xhigh, agent-xhigh-fast), whose one session id resolves to one box for the life of the conversation, so the useful width there is that box's PARALLEL - the figure recipe_parallel in scripts/lib/spark_recipe.sh reads off the recipe scripts/spark-configure.sh writes."
  default     = "agent-swarm"
}

# The three role lanes. Each is its own --var so one role can be put back on the parent's
# lane without moving the others, which is the rollback an operator needs when a workspace
# is older than the LiteLLM config that registers the alias. Every default is a Spark alias
# in litellm/config.yaml, so no lane can drift onto a cloud endpoint from here.

variable "grok_explore_lane" {
  type        = string
  description = "Grok catalog key the read-only mappers run on, rendered into [subagents.models] for two keys: the built-in `explore` type and the seeded `explorer` definition. The default `agent-explore` is one of the six pin-lifted Spark aliases (agent-swarm, agent-swarm-high, agent-swarm-low, agent-explore, agent-review, agent-swarm-fast) and the read/search one of them: the same three boxes as `agent`, thinking baked to low, and no LiteLLM session pin, so the least-busy picker places a wave of one-shot mappers across the whole fleet rather than queueing them behind one box's streams - and the pin was never protecting anything here, because a mapper gets one turn and never re-reads its own prompt. `agent-low` is the rollback that keeps low with the pin back on, and `agent` sends mapping work at the parent's full depth; both are pin-keeping aliases (with agent-medium, agent-xhigh and agent-xhigh-fast), so a whole wave carries this workspace's one session id onto the single box that key reached and that box's PARALLEL - the figure recipe_parallel in scripts/lib/spark_recipe.sh reads off the recipe scripts/spark-configure.sh writes - is the useful width, past which mappers wait while the other boxes stay reachable and idle."
  default     = "agent-explore"
  validation {
    condition     = can(regex("^[a-z0-9._-]+$", var.grok_explore_lane))
    error_message = "grok_explore_lane must be a single Grok catalog key, for example agent-explore, agent-low or agent."
  }
}

variable "grok_plan_lane" {
  type        = string
  description = "Grok catalog key the planner runs on, rendered into [subagents.models] for two keys: the built-in `plan` type and the seeded `architect` definition. This is the one lane that ships pinned on purpose: a planner is one conversation that re-reads what it just read and whose answer steers every wave after it, so stickiness and depth both pay where placement by the least-busy picker - what any of the six pin-lifted aliases (agent-swarm, agent-swarm-high, agent-swarm-low, agent-explore, agent-review, agent-swarm-fast) would buy - would only re-prefill the same history on another box. The default `agent` is a pin-keeping alias (with agent-low, agent-medium, agent-xhigh and agent-xhigh-fast), so the planner and its parent resolve to one box for the life of the conversation and the width that matters there is that box's PARALLEL, the figure recipe_parallel in scripts/lib/spark_recipe.sh reads off the recipe scripts/spark-configure.sh writes. Set `agent-medium` to trade depth for turnaround on a busy fleet, or `agent-xhigh` for more of it; both keep the pin, so neither turns a planner into fan-out traffic."
  default     = "agent"
  validation {
    condition     = can(regex("^[a-z0-9._-]+$", var.grok_plan_lane))
    error_message = "grok_plan_lane must be a single Grok catalog key, for example agent, agent-medium or agent-xhigh."
  }
}

variable "grok_review_lane" {
  type        = string
  description = "Grok catalog key the skeptical roles run on - `reviewer` and `security-auditor` in [subagents.models], the two seeded definitions the mandatory independent-review phase of a multi-file change runs as, which is where that phase gets its thinking level. The default `agent-review` is one of the six pin-lifted Spark aliases (agent-swarm, agent-swarm-high, agent-swarm-low, agent-explore, agent-review, agent-swarm-fast): it bakes xhigh and drops the LiteLLM session pin, so the least-busy picker spreads a wave of reviewers over every box and each one thinks as hard as the parent session it reports to. `agent-xhigh`, `agent` and `agent-medium` are the pin-keeping alternatives (with agent-low and agent-xhigh-fast): the whole panel then carries one session id onto the single box that key reached, and that box's PARALLEL - the figure recipe_parallel in scripts/lib/spark_recipe.sh reads off the recipe scripts/spark-configure.sh writes - is the useful width. This is also the single seam for the cost of the phase: set `agent-medium` here and the alias in litellm/config.yaml to make reviews cheaper without touching the writers, the mappers or the planner."
  default     = "agent-review"
  validation {
    condition     = can(regex("^[a-z0-9._-]+$", var.grok_review_lane))
    error_message = "grok_review_lane must be a single Grok catalog key, for example agent-review, agent-xhigh or agent."
  }
}

variable "grok_swarm_width" {
  type        = number
  description = "The fleet's own fan-out width, and the ceiling rendered as the `# fleet-width:` line beside [subagents] max_concurrent, which is also the width a workspace gets when it sets grok_subagent_max_concurrent = null on purpose. The shipped default is the fleet's own stream count, the number of full-length streams the whole fleet can hold at once: the figure recipe_parallel in scripts/lib/spark_recipe.sh reads off the recipe scripts/spark-configure.sh writes, times the box count, as bazelisk run //scripts:subagent-check reports it. It is the default rather than a lane-conditional 4 because `agent-swarm` is always selectable - the alias block ships ungated in grok-config.toml.tftpl, and a session on a pinned default lane can still name it on any spawn - so a config that sized itself at one box's PARALLEL would cap a swarm the user had only to ask for. An operator who pins every lane to one box and wants the narrower queue sets grok_subagent_max_concurrent explicitly."
  default     = 24
  validation {
    condition     = var.grok_swarm_width >= 1 && var.grok_swarm_width <= 64
    error_message = "grok_swarm_width must be a whole number between 1 and 64; the fleet's stream total is not restated here - read one box's PARALLEL from recipe_parallel in scripts/lib/spark_recipe.sh and the fleet's count from bazelisk run //scripts:subagent-check; above that count a width deepens LiteLLM's queue rather than buying capacity."
  }
}

variable "grok_subagent_max_concurrent" {
  type        = number
  description = "How many subagents one session may have in flight, rendered into [subagents] max_concurrent in the workspace's ~/.grok/config.toml. Ships the fleet's own stream count outright, the number of full-length streams the whole fleet can hold at once: the figure recipe_parallel in scripts/lib/spark_recipe.sh reads off the recipe scripts/spark-configure.sh writes, times the box count, as bazelisk run //scripts:subagent-check reports it - so the width is this variable's own number and tracks no other knob. Set a smaller number to narrow the queue, which is what an operator who pins every lane to one box does to hold the session at that box's PARALLEL; set it to null to hand the width back to grok_swarm_width, the fleet's own ceiling. The 1..64 validation accepts any explicit value, and above that count a number deepens LiteLLM's queue rather than buying capacity. Only the unpinned agent-swarm lane spreads a fan-out over more than one box."
  default     = 24
  validation {
    condition     = var.grok_subagent_max_concurrent == null || (var.grok_subagent_max_concurrent >= 1 && var.grok_subagent_max_concurrent <= 64)
    error_message = "grok_subagent_max_concurrent must be a whole number between 1 and 64, or null to take grok_swarm_width, the fleet's width."
  }
}

variable "grok_fleet_note" {
  type        = string
  description = "Derivation note push-template forwards beside the fleet width, rendered in the `# fleet-width:` line's parentheses when set; empty keeps the bare line."
  default     = ""
}

variable "grok_subagent_max_depth" {
  type        = number
  description = "How deep a Grok Build subagent tree may go, rendered into [subagents] max_depth in the workspace's ~/.grok/config.toml. 1 is no nesting: only the top-level session spawns, which is the behaviour every workspace shipped before this knob and the rollback. 2 is the shipped default - a child may spawn read-only mappers of its own, so a reviewer scopes out its own evidence instead of handing the request back to the parent and waiting a round trip. 3 is the operator's experiment ceiling. Every depth-2 child holds one of the fleet's full-length streams - the count recipe_parallel in scripts/lib/spark_recipe.sh reads off the recipe scripts/spark-configure.sh writes, times the box count, as bazelisk run //scripts:subagent-check reports it - so a spawner is not free, and the ez-micro-plan checker counts 1 + spawns for each task against that total."
  default     = 2
  validation {
    condition     = var.grok_subagent_max_depth >= 1 && var.grok_subagent_max_depth <= 3
    error_message = "grok_subagent_max_depth must be a whole number between 1 and 3; 1 keeps nesting off the way it was, and 3 is the operator's experiment ceiling."
  }
}

variable "litellm_url" {
  type        = string
  description = "LiteLLM proxy base URL reachable from the workspace (via the Docker host gateway)."
  default     = "http://host.docker.internal:4000/v1"
}

variable "litellm_key" {
  type        = string
  description = "LiteLLM master key handed to the workspace as LITELLM_API_KEY for Grok Build, Cline and Roo."
  default     = ""
  sensitive   = true
}

variable "coder_agent_url" {
  type        = string
  description = "URL workspace agents dial to reach the Coder server. Defaults to the plain listener via the Docker host gateway so agents stay on-box even when CODER_ACCESS_URL is a public hostname behind the reverse proxy; a public URL would hairpin agent traffic through Cloudflare and Authelia, which rejects token-only requests. Empty string keeps the provider-rendered access URL, which is only correct on a dev box whose access URL is directly routable from workspaces."
  default     = "http://host.docker.internal:3002"
}

# The agent's TZ has to arrive as a variable because HCL cannot read the
# provisioner's own environment: scripts/push-template.sh forwards TZ from the
# stack's .env as --var tz= when that key is non-empty, and passes no --var at all
# when it is empty or absent, so this default stands and the host decides.
# The validation is the other half of that seam. A mistyped zone passes
# terraform validate and push-template.sh logs it as passed, and
# templates/common/tz.sh then refuses it at boot, so every workspace quietly
# follows the host while this template carries a dead pin. The rule below is the
# one that probe applies (tz_candidate_ok there), run here instead so a bad pin
# is the push that fails: the shape always, then the name as a file under
# /usr/share/zoneinfo, and that file only when the tree is there to check
# against -- Etc/UTC stands in for the directory, because HCL has no isdir and
# fileexists() is not one -- so a plan from a tzdata-less box still answers on
# shape alone. Empty stays legal: it is the value that means follow the host.
variable "tz" {
  type        = string
  description = "Optional IANA zone name pinned for every workspace started from this template, for example America/New_York. Empty follows the host: the coder server mounts the host's /etc/timezone read-only and the provisioner reads it here. scripts/push-template.sh forwards this from TZ in the stack's .env at push time, so changing it means re-pushing the templates."
  default     = ""
  validation {
    condition     = var.tz == "" || (can(regex("^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)+$", var.tz)) && (fileexists("/usr/share/zoneinfo/${var.tz}") || !fileexists("/usr/share/zoneinfo/Etc/UTC")))
    error_message = "tz must be empty, which follows the host, or an IANA zone name the tzdata tree carries, such as America/New_York: two or more runs of letters, digits, underscore, plus and hyphen joined by slashes, naming a file under /usr/share/zoneinfo. templates/common/tz.sh refuses anything else, so a slash-free name, a POSIX rule string like EST5EDT, or a name no zoneinfo file backs would be a pin no workspace ever applies."
  }
}

variable "dind" {
  type        = bool
  description = "Default for the docker-in-docker toggle. When on, the workspace gets a dedicated privileged docker:29.10.2-dind sidecar on a network private to that workspace, plus DOCKER_HOST pointed at it, so docker build, docker run and docker compose work inside. The sidecar runs privileged, so keep this off unless someone is actually testing container builds; the daemon image is never pulled by Terraform, so docker:29.10.2-dind must already be in the host's local image store (docker pull docker:29.10.2-dind)."
  default     = false
}

# Optional create-form default for the Git repository field, not a mandate: an
# empty value clones nothing and leaves the editor on /home/coder, which is what
# this template did before the field existed. scripts/push-template.sh passes
# --var repo_url= to *every* template from a shared vars array, so this variable
# has to exist here too or a push with REPO_URL set dies on an undeclared
# variable.
variable "repo_url" {
  type        = string
  description = "Optional default for the Git repository field. A non-empty value is cloned on the first workspace start into /home/coder/workspace/<repo-name>, and that folder is the one code-server opens. The clone runs as the workspace user and consults whatever HTTPS credential it finds there (a credential helper, ~/.git-credentials, or the external-auth account connected in Coder — which must also GRANT the repo, or the fetch is refused). A Dockerfile or toolchain in the cloned repo executes as that same workspace user, so only point this at repositories you trust."
  default     = ""
}

# The canonical URL of this stack's own repository. It exists as a variable rather
# than a literal in the preset so a fork that hosts the stack elsewhere gets a
# "New project" preset that clones its own stack, not the upstream one. The
# scaffold preset passes it as additional_repos, which is how scripts/new-repo.sh
# reaches a fresh workspace. The scaffold that CLI renders is cloned from its own
# repository at run time, so no copy of it rides along in this repo.
variable "stack_repo_url" {
  type        = string
  description = "Git URL of this stack's repository, cloned as an additional repo by the New project preset so the scaffold CLI is available."
  default     = "https://github.com/toxicoder/evo-t1-coder-stack"
}

# Was `variable "grok_profile_share"` (a bool) until the per-workspace mode needed
# to say *which* layout a workspace gets, not just whether a shared volume exists.
# It stays a plain string with exactly those two values because
# scripts/push-template.sh may forward it with `--var grok_profile_mode`, and a
# create-form dropdown can only offer options the pushed default actually has.
variable "grok_profile_mode" {
  type        = string
  description = "How a workspace gets its ~/.grok. 'shared' = the three per-user Grok state volumes (grok-notes-<owner-id>, grok-memory-<owner-id>, grok-sessions-<owner-id>) mount at ~/.grok/notes, ~/.grok/memory and ~/.grok/sessions inside this workspace's own home volume, so notes, memory and session logs are written once per user and read by every workspace this user owns. Everything else the CLI keeps in ~/.grok (config.toml, the MCP caches, skills, a self-installed CLI) belongs to this workspace alone and survives a rebuild of it. The pre-split whole-profile volume grok-profile-<owner-id> comes back read-only at ~/.grok-legacy so the first start after the split can copy out what it held. 'private' = none of those mounts, so this workspace starts with an empty ~/.grok and its notes, memory and session logs die with it. Per-user, not host-wide, in shared mode: the volume names are keyed by owner id, so another user's workspaces never see them. The mount covers the workspace container only - a dev container built on the DinD sidecar keeps its own home either way. Changing the mode changes the mount topology, so it needs a workspace rebuild."
  default     = "shared"
}

# Both themes are a per-workspace create-form choice, so two workspaces this
# user owns may look different: each value lands in that workspace's own
# ~/.grok/config.toml and its own editor settings.
variable "grok_theme" {
  type        = string
  description = "Grok Build theme name, rendered as [ui] theme in this workspace's ~/.grok/config.toml. Free text: the create form offers no list and the CLI resolves the name when it starts. The literal value auto is the one the render treats specially, emitting the CLI's auto_dark_theme and auto_light_theme pair instead of a fixed theme."
  default     = "grokbuild"
}

# The approval mode used to be left to each person, which meant a fleet stalled on
# a prompt nobody was watching. It ships as a stack default instead: what relaxes
# is ordinary prompting, not the guardrails, because the deny rules and the ask
# rules on shell commands still hold under always-approve. An operator who wants
# the prompts back answers the create form with one of the three prompting
# values, per workspace.
variable "grok_permission_mode" {
  type        = string
  description = "Grok Build permission mode, rendered as [ui] permission_mode in this workspace's ~/.grok/config.toml. One of 'default', 'ask', 'auto' or 'always-approve': the first three prompt to some degree, 'default' leaving the policy to the CLI, 'ask' prompting before a tool runs and 'auto' prompting less; 'always-approve' is the product name for bypassPermissions and skips ordinary prompts. The stack defaults to always-approve so an unattended agent keeps working through a tool call that would otherwise wait on a question, and the [permission] lists the template ships still hold in every mode: the allow list approves ordinary work by rule so a mode switch does not bring the prompts back, the deny list refuses the secrets and destructive forms, and the ask list waits for the operator on the sensitive shell commands."
  default     = "always-approve"
}

variable "vscode_color_theme" {
  type        = string
  description = "workbench.colorTheme written into this workspace's code-server user settings. Free text: the name has to match a theme the editor actually has installed, and the create form offers no list."
  default     = "Default Dark Modern"
}

# There is deliberately no GitHub *token* variable in this file. A workspace's
# GitHub credential comes from the Coder External Auth provider named by
# github_auth_id (see the data source in main.tf), which mints a short-lived
# per-host token for the workspace owner's own connected account — nothing
# long-lived is declared here, pushed with the template, or written to a file.
# The id is not a credential: Coder CE v2.39 injects a managed GitHub App whose
# id is "github" when coder.env is absent; a custom OAuth app in coder.env keeps
# its own CODER_EXTERNAL_AUTH_0_ID, which push-template.sh forwards here so
# existing account links keep working.
variable "github_auth_id" {
  type        = string
  description = "Coder External Auth provider id the template declares. Default matches Coder's injected GitHub App (id github) so a deploy with no coder.env can push. When coder.env sets CODER_EXTERNAL_AUTH_0_ID, push-template.sh forwards that value."
  default     = "github"
}

# Declaring the github MCP server is not enough for it to be usable, and a server
# that cannot handshake is dead weight in every session, so this switch decides
# on its own whether the [mcp_servers.github] block is rendered. It is on by
# default, because the GitHub lane is what most sessions here want. With no
# GitHub account connected the block still appears and pays one failed handshake
# per session, which is the cheaper failure: no credential exists to leak.
variable "github_mcp" {
  type        = bool
  description = "When true (the default), the rendered ~/.grok/config.toml declares the github MCP HTTP server, which is how Grok Build gets its GitHub tools. It authenticates with the $GH_TOKEN reference the agent environment fills from the External Auth provider, so with no provider linked — or no GitHub account connected by the workspace owner — the server has nothing to authenticate with and Grok Build loses its GitHub tools. Set GITHUB_MCP=false in the stack's env file and re-push to drop the block everywhere."
  default     = true
}

# The self-hosted SearXNG lane reaches Grok Build as an MCP stdio server: the
# searxng-mcp-server package is pinned in the golden image and needs to be told
# which instance to dial. Like github_mcp and context7_mcp this switch is on by
# default: search is the one lane every session may want, and nothing else in the
# box answers it.
variable "search_mcp" {
  type        = bool
  description = "When true (the default), the rendered ~/.grok/config.toml declares the searxng MCP stdio server, which is how Grok Build gets its search lane. Set SEARCH_MCP=false in the stack's env file and re-push to drop the block everywhere."
  default     = true
}

# The SearXNG base URL as the workspace reaches it: through the host gateway, at
# the port the compose file publishes (8181 by default; a dev stack that remapped
# STACK_SEARCH_PORT gets its own port through push-template.sh). The package's
# compiled-in default (localhost:8888) names nothing that exists on this box, so
# the URL is always supplied.
variable "searxng_url" {
  type        = string
  description = "Base URL of the self-hosted SearXNG instance the rendered search lane dials, e.g. http://host.docker.internal:8181."
  default     = "http://host.docker.internal:8181"
}

# The drawio lane rides the same two-knob shape as the search lane: a boolean
# that defaults on and parks with DRAWIO_MCP=false, plus the address its
# rendered block dials. push-template.sh relays the flag and draws the port from
# DRAWIO_PORT, so a dev stack that remapped it pushes a config that opens the
# port it actually has.
variable "drawio_mcp" {
  type        = bool
  description = "When true (the default), the rendered ~/.grok/config.toml declares the drawio MCP stdio server (@drawio/mcp), which is how Grok Build gets its diagram lane. Set DRAWIO_MCP=false in the stack's env file and re-push to drop the block everywhere."
  default     = true
}

# The drawio base URL, on the same route searxng_url takes: through the host
# gateway, at the port the compose file publishes (8185 by default). The package
# never fetches this address - it concatenates it into a URL and hands that to a
# browser - but its compiled-in default (https://app.diagrams.net/) is off the
# stack, so the LAN address is always supplied.
variable "drawio_url" {
  type        = string
  description = "Base URL of the self-hosted drawio instance the rendered diagram lane opens, e.g. http://host.docker.internal:8185."
  default     = "http://host.docker.internal:8185"
}

# Cached Context7 MCP is network-dependent and wants a CONTEXT7_API_KEY, so this
# switch decides on its own whether the [mcp_servers.context7] block is rendered.
# It is on by default like the other three: the key is optional, and a true value
# with an empty key still renders the block and pays one failed handshake per
# session, which is the cheaper failure next to a workspace with no docs lane.
variable "context7_mcp" {
  type        = bool
  description = "When true (the default), the rendered ~/.grok/config.toml declares the cached context7 MCP stdio server (mcp-cache-proxy wrapping the official @upstash/context7-mcp). It authenticates with the $CONTEXT7_API_KEY reference the agent environment fills from var.context7_api_key, so with no key the server has nothing to authenticate with. Set CONTEXT7_MCP=false in the stack's env file and re-push to drop the block everywhere."
  default     = true
}

# The Context7 API key. Sensitive: never printed, never interpolated into
# config.toml or startup.sh. Empty default means the agent env omits the key.
variable "context7_api_key" {
  type        = string
  description = "Context7 API key handed to the workspace as CONTEXT7_API_KEY when non-empty. The rendered config.toml only names the variable."
  default     = ""
  sensitive   = true
}

# The xAI key the hosted grok-web-search model authenticates with. Sensitive:
# never printed, never interpolated into config.toml or startup.sh. Empty
# default means the agent env omits the key and the web_search role falls back
# to a signed-in session on the xAI-host base_url.
variable "xai_api_key" {
  type        = string
  description = "xAI API key handed to the workspace as XAI_API_KEY when non-empty. The rendered config.toml only names the variable."
  default     = ""
  sensitive   = true
}

# Self-hosted Infisical is the source of record for the stack's credentials, and this
# switch is the one seam that turns the workspace-side fetch on. It is off by default,
# like the stack-wide INFISICAL_ENABLED flag: with false the boot fetch exits 0 without
# acting and the agent environment carries no INFISICAL_* key at all.
variable "infisical_enabled" {
  type        = bool
  description = "When true, the workspace boot fetches its credentials from the self-hosted Infisical instance named by infisical_url. Default false leaves the fetch disabled: the boot script exits without acting and the agent environment omits every INFISICAL_* key, so the workspace keeps the credentials the agent env already carries."
  default     = false
}

# The instance the boot fetch dials. The Infisical CLI needs the domain on every call or
# it dials Infisical Cloud, so an empty value disables the fetch instead of guessing one.
variable "infisical_url" {
  type        = string
  description = "Base URL of the self-hosted Infisical instance the workspace dials, e.g. http://host.docker.internal:8182, handed to it as INFISICAL_DOMAIN. Empty default means the workspace boot fetch stays disabled rather than dialing Infisical Cloud."
  default     = ""
}

# The project the secrets are read from. Not a credential, but no read works without it,
# so an empty value disables the fetch the way an empty URL does.
variable "infisical_project_id" {
  type        = string
  description = "Infisical project id the workspace boot reads its secrets from, handed to it as INFISICAL_PROJECT_ID. Empty default means the workspace boot fetch stays disabled."
  default     = ""
}

# The Universal Auth principal the boot authenticates as -- the id, never the token.
variable "infisical_machine_identity_id" {
  type        = string
  description = "Infisical machine identity id the workspace authenticates as, handed to it as INFISICAL_MACHINE_IDENTITY_ID. Empty default means the workspace boot fetch stays disabled."
  default     = ""
}

# The client id pairs with the secret below. It identifies the machine identity but
# cannot authenticate alone, so it is not marked sensitive.
variable "infisical_client_id" {
  type        = string
  description = "Universal Auth client id the workspace boots with, handed to it as INFISICAL_UNIVERSAL_AUTH_CLIENT_ID. Empty default means the workspace boot fetch stays disabled."
  default     = ""
}

# The Universal Auth client secret. Sensitive: never printed, never interpolated into
# the rendered boot script -- that body only names the environment variable, and this
# value reaches the workspace through the agent env.
variable "infisical_client_secret" {
  type        = string
  description = "Universal Auth client secret the workspace boots with, handed to it as INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET when non-empty. The rendered boot script only names the variable. Empty default means the workspace boot fetch stays disabled."
  default     = ""
  sensitive   = true
}

# Which Infisical environment the fetch reads. The stack keeps one, so this rarely
# moves; it is a variable because the CLI takes --env on every read and a fork with
# another environment slug has no default that fits it.
variable "infisical_environment" {
  type        = string
  description = "Infisical environment name the workspace boot reads, handed to it as INFISICAL_ENVIRONMENT. Defaults to prod; set it to the slug of another environment in the project. An empty value means the workspace boot fetch stays disabled."
  default     = "prod"
}

# The second gate, under infisical_enabled. The first decides whether the vault is
# part of this workspace at all; this one decides whether a workspace start waits
# on it. A boot fetch is bounded by coder_script's 120s timeout, so an unreachable
# vault is a slow start, and an operator adopting the vault usually wants to run one
# `pull` by hand and watch the keys settle before every start depends on the round
# trip. Off by default for exactly that reason. Handed to the boot script as
# INFISICAL_PULL_ON_START so the rendered script text stays identical either way.
variable "infisical_pull_on_start" {
  type        = bool
  description = "When true, the workspace boot fetch pulls the managed keys on its own start, in no promised order with the startup script. Default false keeps the coder_script present but idle: it logs that the gate is off and exits 0, so a workspace never waits on Infisical being up. Has no effect while infisical_enabled is false."
  default     = false
}

# The two memory fields of the create form. These variables only seed the
# coder_parameter defaults in main.tf; the container reads the parameter
# values, so the form is where a workspace actually picks its cap and its
# reservation.
variable "workspace_memory_gib" {
  type        = number
  description = "Default for the workspace memory cap field, in gibibytes. The cap is a ceiling on the container, not a reservation: it lands as the container's cgroup memory.max limit, so a workspace below it shares RAM freely with every other workspace and with the host's own services, and one that crosses it is OOM-killed. 32 GiB on this 96 GiB box leaves room for the inference stack beside it; raise it for a workspace that legitimately needs more."
  default     = 32
  validation {
    condition     = var.workspace_memory_gib >= 1 && var.workspace_memory_gib <= 256
    error_message = "workspace_memory_gib must be between 1 and 256."
  }
}

variable "workspace_memory_reservation_gib" {
  type        = number
  description = "Default for the workspace memory reservation field, in gibibytes, and 0 dedicates nothing. It lands as the container's cgroup memory.low limit: under memory pressure the kernel reclaims the unreserved containers first, so a reserved workspace keeps its pages while the others give theirs up. It is best-effort protection, not a guarantee - Docker cannot reach memory.min - and a value at or above the cap is clamped to one gibibyte below it."
  default     = 0
  validation {
    condition     = var.workspace_memory_reservation_gib >= 0 && var.workspace_memory_reservation_gib <= 256
    error_message = "workspace_memory_reservation_gib must be between 0 and 256."
  }
}
