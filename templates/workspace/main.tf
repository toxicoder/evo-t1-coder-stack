terraform {
  required_providers {
    # Pinned to what .terraform.lock.hcl records, so a provider release cannot
    # break a rebuild. The coder provider 2.x requires a Coder server >= 2.18
    # (this stack runs v2.39.7).
    coder = {
      source  = "coder/coder"
      version = "~> 2.18"
    }
    docker = {
      source  = "kreuzwerker/docker"
      version = "~> 4.6"
    }
  }
}

variable "docker_socket" {
  default     = ""
  description = "(Optional) Docker socket URI"
  type        = string
}

provider "docker" {
  # Defaulting to null when the variable is an empty string lets us have an
  # optional variable without having to set our own default.
  host = var.docker_socket != "" ? var.docker_socket : null
}

data "coder_provisioner" "me" {}
data "coder_workspace" "me" {}
data "coder_workspace_owner" "me" {}

# GitHub auth for the whole stack is ONE Coder External Auth provider. The id
# is var.github_auth_id (default "github"): Coder CE v2.39 injects a managed
# GitHub App with that id when no CODER_EXTERNAL_AUTH_* keys are set. A custom
# OAuth app in coder.env uses its own id (commonly primary-github);
# push-template.sh forwards CODER_EXTERNAL_AUTH_0_ID so those account links
# keep working. `optional` is load-bearing: without it a plan against an owner
# who never connected a GitHub account fails outright instead of coming up
# without a credential, which is the ordinary case here. A minted token arrives
# in the agent environment below and is re-minted by
# coder_script.gh_token_refresh, because it expires long before the workspace
# does — and an owner who connected nothing gets no GitHub credential anywhere.
# Template *import* still requires this id to exist on the deployment even with
# optional = true, which is why the default matches the injected App.
data "coder_external_auth" "github" {
  id       = var.github_auth_id
  optional = true
}

# The image picker on the create form. The provider requires a parameter
# default to be one of the option values, so a custom --var image=<tag> is
# injected as its own option rather than being dropped (which would leave the
# form showing the golden image while the build used something else).
locals {
  image_choices = [
    {
      value       = "evo-t1-dev:latest"
      name        = "EVO-T1 golden image"
      description = "Pinned polyglot toolchain with pre-warmed uv/npm caches and the MCP servers baked in. Build it first: bazelisk run //scripts:build-dev-image."
    },
    {
      value       = "ubuntu:24.04"
      name        = "Ubuntu 24.04 (bare)"
      description = "Nothing preinstalled. The startup script still installs tmux and the Grok CLI, but expect a slow first start."
    },
  ]
  image_options = contains([for c in local.image_choices : c.value], var.image) ? local.image_choices : concat(
    local.image_choices,
    [{ value = var.image, name = "Custom (${var.image})", description = "Pushed with --var image." }],
  )

  # Same rule as image_options, same trick: the provider requires a parameter
  # default to be one of its options, so a custom --var grok_default_model=<key>
  # is added as its own option rather than dropped (which would leave the form
  # showing `agent` while the build used something else). The descriptions are the
  # ones the [model.*] blocks in grok-config.toml.tftpl carry, so the create form
  # says the same thing about each alias as the rendered config does.
  model_choices = [
    {
      value       = "agent"
      name        = "agent (DGX Spark TensorFold)"
      description = "Primary agent model; emits native tool_calls"
    },
    # Same Spark lane with the thinking level baked into the LiteLLM alias;
    # `agent` above takes the level per request instead. Descriptions stay the
    # ones the [model.*] blocks in grok-config.toml.tftpl carry.
    {
      value       = "agent-low"
      name        = "agent-low (Spark, thinking low)"
      description = "Spark agent lane; thinking baked to low in LiteLLM"
    },
    {
      value       = "agent-medium"
      name        = "agent-medium (Spark, thinking medium)"
      description = "Spark agent lane; thinking baked to medium in LiteLLM"
    },
    {
      value       = "agent-xhigh"
      name        = "agent-xhigh (Spark, thinking extra high)"
      description = "Spark agent lane; thinking baked to xhigh in LiteLLM"
    },
    # Same Spark lane and the same baked xhigh thinking; only the CLI's
    # conversation-summary call moves, and the proxy moves it, not the client.
    {
      value       = "agent-xhigh-fast"
      name        = "Agent (DGX Spark TensorFold, thinking extra high, fast compaction)"
      description = "Spark agent lane; thinking baked to xhigh, summary call served by compaction-spark"
    },
    # Same three Spark boxes, minus the session pin: the proxy places each
    # request on the least-busy box, so this is the lane a fan-out spreads over.
    {
      value       = "agent-swarm"
      name        = "agent-swarm (Spark, spread across all boxes)"
      description = "Spark agent lane; every request placed on the least-busy Spark"
    },
    {
      value       = "agent-swarm-fast"
      name        = "Agent swarm (all DGX Sparks, fast compaction)"
      description = "Spark agent lane; every request on the least-busy Spark, summary call on compaction-spark"
    },
    # The turbo vLLM box and the two EVO-X2 llama.cpp bench boxes: a third tier
    # beside Spark and Arc; the turbo box answers a 262144-token window, the
    # bench boxes keep the 131072, with native tool_calls on all three. Names and
    # descriptions are the ones the [model.*] blocks in grok-config.toml.tftpl
    # carry, so the dropdown row and the Grok catalog row say the same thing.
    # The bench entries name no model family on purpose: those boxes reply with
    # whichever GGUF is loaded. compaction-turbo and compaction-spark stay out
    # of this list exactly as they stay out of CHAT_MODEL_ROSTER in
    # scripts/coder-agents.sh: they are summarisation targets the LiteLLM
    # compaction router serves for EVO_T1_FAST_COMPACTION_TARGET, so a workspace
    # never starts a session on either.
    {
      value       = "agent-turbo"
      name        = "Agent (Turbo vLLM box, fast compaction)"
      description = "Turbo box agent lane; xhigh baked, summary call served by compaction-turbo"
    },
    {
      value       = "deep-chat"
      name        = "Deep chat (turbo vLLM, fast compaction)"
      description = "Turbo box chat lane; medium baked, summary call served by compaction-turbo"
    },
    {
      value       = "bench"
      name        = "Bench (EVO-X2 llama.cpp, either box)"
      description = "llama.cpp bench tier; answers with whichever GGUF is loaded"
    },
    {
      value       = "bench-1"
      name        = "Bench box 1 (EVO-X2 llama.cpp)"
      description = "llama.cpp bench tier, box 1; answers with the loaded GGUF"
    },
    {
      value       = "bench-2"
      name        = "Bench box 2 (EVO-X2 llama.cpp)"
      description = "llama.cpp bench tier, box 2; answers with the loaded GGUF"
    },
    {
      value       = "coder"
      name        = "coder (Arc iGPU)"
      description = "Arc fallback; completion-style on this runtime (no tool_calls)"
    },
    {
      value       = "coder-fast"
      name        = "coder-fast (Arc iGPU)"
      description = "Arc fallback; completion-style on this runtime (no tool_calls)"
    },
    {
      value       = "chat"
      name        = "chat (Arc iGPU)"
      description = "Arc chat fallback; returns real tool_calls on this runtime (measured)"
    },
    # The switchyard front door serves its one public group under this name and
    # rewrites the model to the candidate its profile picks; pair it with the
    # switchyard model_front_door choice, the only door that serves it.
    {
      value       = "switchyard"
      name        = "switchyard (Switchyard plugin proxy)"
      description = "The plugin-proxy door's public group; pair with the switchyard front door choice"
    },
  ]
  model_options = contains([for c in local.model_choices : c.value], var.grok_default_model) ? local.model_choices : concat(
    local.model_choices,
    [{ value = var.grok_default_model, name = "Custom (${var.grok_default_model})", description = "Pushed with --var grok_default_model." }],
  )

  # The folder a cloned repository lands in. Derived here *and* in
  # startup.sh.tftpl on purpose: this file only names the path, the script is
  # the side that runs git, and the two derivations must agree or the editor and
  # the terminal helpers point at a folder that was never cloned. Both do —
  # split on "/", drop empty segments (so a trailing slash is harmless), take
  # the last, drop a trailing ".git", map every character outside
  # [A-Za-z0-9._-] to "-", and fall back to "repo" when that leaves no leading
  # alphanumeric — which also keeps "../" out of a root-owned path the editor,
  # the web terminal and Grok Build all open on.
  repo_leaf = element(concat([""], compact(split("/", trimspace(data.coder_parameter.repo_url.value)))), -1)
  repo_stripped = replace(
    replace(local.repo_leaf, "\\.git$", ""),
    "[^A-Za-z0-9._-]", "-",
  )
  repo_folder = can(regex("^[A-Za-z0-9]", local.repo_stripped)) ? local.repo_stripped : "repo"
  # An empty field clones nothing and keeps every folder below on /home/coder.
  repo_set = trimspace(data.coder_parameter.repo_url.value) != ""

  # The folder the code-server window opens on. The inlined fork passes this
  # both as a positional argument to the binary (with --ignore-last-opened,
  # so a restored last workspace cannot win) and as the ?folder= query on
  # coder_app.url. coder_app in coder/coder 2.18 has no folder argument, and
  # path-based apps often drop the query before the browser sees it, so the
  # CLI argument is what pins the window. An empty Git repository field
  # clones nothing and keeps this on /home/coder.
  editor_folder = local.repo_set ? "/home/coder/workspace/${local.repo_folder}" : "/home/coder"

  # The per-workspace editor render. startup.sh.tftpl writes it to
  # code-server's User settings.json as a real file, then layers the per-owner
  # shared overlay from that volume on top of it so operator-entered keys win,
  # and re-asserts workbench.colorTheme from this render last so the shared file
  # cannot veto the workspace's own theme. The code-server module does not
  # receive this map: its own merge would rewrite the file on every start. The
  # LiteLLM key is not in the render — the script adds it from the agent
  # environment at seed time — so a template render never contains the key.
  # code-server never reads ~/.config/Code.
  vscode_settings = templatefile("${path.module}/settings.json.tftpl", {
    litellm_url        = local.litellm_url
    vscode_color_theme = data.coder_parameter.vscode_color_theme.value
  })

  # local.litellm_url is the proxy the create-form choice picks; the default keeps today's URL.
  front_door_urls = {
    "litellm"        = var.litellm_url
    "switchyard"     = var.switchyard_url
    "switchyard-api" = var.switchyard_api_url
  }
  litellm_url = local.front_door_urls[data.coder_parameter.model_front_door.value]
}

data "coder_parameter" "workspace_image" {
  name         = "workspace_image"
  display_name = "Workspace image"
  description  = "Base image for the dev container. The golden image is what the startup script's Grok and MCP setup was verified against."
  type         = "string"
  form_type    = "dropdown"
  # Fixed at create time: switching image means a rebuild anyway, and a mutable
  # dropdown invites someone swapping the golden image out from under the stack.
  mutable = false
  default = var.image
  order   = 1

  dynamic "option" {
    for_each = local.image_options
    content {
      name        = option.value.name
      value       = option.value.value
      description = option.value.description
    }
  }
}

# Docker-in-docker is opt-in because it costs a privileged container: the inner
# daemon mounts /var/lib/docker on its own volume and needs cgroup/namespace
# control the workspace itself never gets. Off by default so a normal workspace
# stays as unprivileged as it was before this existed.
data "coder_parameter" "dind" {
  name         = "dind"
  display_name = "Docker-in-docker"
  description  = "Provision a dedicated privileged docker:29.10.2-dind sidecar for this workspace, on a network private to it, and point DOCKER_HOST at that daemon. docker build, docker run and docker compose then work inside the workspace. The daemon image is never pulled by Terraform, so docker:29.10.2-dind must already exist in the host image store. Turn this on only when you actually need to build containers: privileged means the workspace can reach the host kernel."
  type         = "bool"
  # "radio" is only legal for a bool once options exist — the provider errors
  # with: "form_type" attribute="radio" is not supported for "type"="bool" when
  # options do not exist, choose one of [checkbox switch]. The option blocks
  # below are what make the yes/no wording possible; switch would work without
  # them but renders a bare on/off toggle with no description per choice.
  form_type = "radio"
  # Toggling this changes topology (a network, a volume and a second container
  # appear or vanish), so an in-place edit would leave a half-wired workspace.
  # A rebuild is the honest answer; the preset makes redoing it one click.
  mutable = false
  default = tostring(var.dind)
  order   = 2

  # Values must stay the literal strings "true"/"false": .value is always a
  # string, and the preset below has to set the same value to match.
  option {
    name        = "Yes"
    value       = "true"
    description = "Provision the privileged DinD sidecar and point DOCKER_HOST at it."
  }

  option {
    name        = "No"
    value       = "false"
    description = "No sidecar; the workspace sees no Docker daemon at all."
  }
}

# Empty by default: a workspace that names no repository is exactly what this
# template used to be — editor, web terminal and Grok Build all on /home/coder.
# Mutable because switching repository clones a folder and reopens the editor;
# unlike the DinD toggle that changes no topology, so no rebuild is needed.
data "coder_parameter" "repo_url" {
  name         = "repo_url"
  display_name = "Git repository"
  description  = "Optional clone URL. The repository is cloned once into /home/coder/workspace/<repo-name>: on create, and on a later start only while that folder holds no .git yet, so a start never pulls over work you have there — pull by hand when you want to. When this is filled the editor, the terminal and Grok Build all open and run on that folder. Leave it empty for a home-directory workspace."
  type         = "string"
  form_type    = "input"
  mutable      = true
  default      = var.repo_url
  order        = 3
}

# Immutable in place, like the DinD toggle: which mode a workspace is in decides
# whether the nested ~/.grok mount exists at all, so an in-place edit would change
# the mount topology under a running workspace. The default comes from the template
# variable so an operator can flip the whole stack with --var grok_profile_mode on
# push, exactly like the image and DinD defaults above.
# The opt-in escape hatch for the service-and-the-library-it-uses case: extra
# repositories cloned into sibling folders beside the primary clone, so nothing
# about the editor, the terminals or the dev container changes shape. Empty by
# default — one repository per workspace is the default this stack wants — and
# the list arrives comma- or newline-separated, which is why the startup script
# splits on both.
data "coder_parameter" "additional_repos" {
  name         = "additional_repos"
  display_name = "Git repositories (additional)"
  description  = "Optional repositories to clone BESIDE the one named above, one URL per line or comma-separated. Each lands in its own folder next to the primary clone and is cloned once, exactly like the primary one — a folder that already holds a .git is skipped on later starts, never pulled on. No credential is consulted for them that the primary clone would not have gotten. Leave it empty for the single-repository workspace, which is the common case."
  type         = "string"
  form_type    = "textarea"
  mutable      = true
  default      = ""
  order        = 4
}

data "coder_parameter" "grok_profile_mode" {
  name         = "grok_profile_mode"
  display_name = "Grok profile"
  description  = "Which parts of this workspace's ~/.grok are shared with the owner's other workspaces. Shared = notes, memory and sessions ride one per-user volume each, so they survive a rebuild and are the same in every workspace this owner owns, while config.toml stays a per-workspace file rendered from the template (a hand edit to it lasts until this workspace restarts, and touches no other workspace). Private = no per-user volume at all, so the notes, the memory and the sessions are this workspace's alone and die with it. Changing this needs a rebuild: the nested mounts either exist or they do not."
  type         = "string"
  # Same reason as the DinD toggle: the choice is the mount topology, and a
  # mutable field would let someone pull the mount out from under a running agent.
  form_type = "dropdown"
  mutable   = false
  default   = var.grok_profile_mode
  order     = 5

  # Only these two spellings mean anything; anything else reads as private, which
  # is the safe half of the mistake (it leaks nothing, it just costs sharing).
  option {
    name        = "Shared (one profile per user)"
    value       = "shared"
    description = "Notes, memory and sessions ride one per-user volume each, so they survive a rebuild and match across this owner's workspaces. config.toml is per workspace: each render writes its own file, so no workspace re-renders another's."
  }

  option {
    name        = "Private (this workspace only)"
    value       = "private"
    description = "No per-user volume at all: the notes, the memory and the sessions are this workspace's alone, independent of the owner's other workspaces, and die with the workspace."
  }
}

# The default model per workspace, which the create form could not express before
# (it was a stack-wide variable). It differs observably per workspace now that
# config.toml is rendered onto the workspace's own home volume; before, a shared
# profile volume meant one file served all of the owner's workspaces and whoever
# started last re-rendered it for everyone. Options follow the aliases in
# grok-config.toml.tftpl, and local.model_options keeps the provider's
# default-must-be-an-option rule true for a custom --var grok_default_model.
data "coder_parameter" "grok_default_model" {
  name         = "grok_default_model"
  display_name = "Grok default model"
  description  = "The model alias new Grok Build sessions in this workspace start on. Written into the rendered ~/.grok/config.toml as [models] default. The Spark vLLM, turbo vLLM, and EVO-X2 llama.cpp aliases all return a real tool_calls array on their own runtime (measured per box); the Arc aliases answer tool calls as plain text, so they suit chat and summarisation."
  type         = "string"
  form_type    = "dropdown"
  # Fixed at create time for the same reason as the profile mode: the file that
  # carries it is rewritten on start, so this is the only honest seam, and a
  # silent model swap under a running workspace is not worth one dropdown.
  mutable = false
  default = var.grok_default_model
  order   = 6

  dynamic "option" {
    for_each = local.model_options
    content {
      name        = option.value.name
      value       = option.value.value
      description = option.value.description
    }
  }
}

# The front door for this workspace's model traffic: which proxy its rendered
# litellm_url points at. Same seam as the grok_default_model dropdown above -
# fixed at create time, because the URLs it selects are rendered on start.
data "coder_parameter" "model_front_door" {
  name         = "model_front_door"
  display_name = "Model front door"
  description  = "Which proxy this workspace's model traffic addresses. The choice selects the base URL the rendered ~/.grok/config.toml and the editor settings carry as the LiteLLM endpoint: litellm is today's URL, switchyard the plugin proxy, switchyard-api the API shim."
  type         = "string"
  form_type    = "dropdown"
  mutable      = false
  default      = var.model_front_door
  order        = 11

  option {
    name        = "LiteLLM (default)"
    value       = "litellm"
    description = "Today's URL: the stack's LiteLLM proxy, the transport every workspace has used so far."
  }

  option {
    name        = "Switchyard plugin proxy"
    value       = "switchyard"
    description = "The Switchyard plugin proxy, reachable from the workspace via the Docker host gateway; serves one public group under the name switchyard, so pair it with the switchyard model choice."
  }

  option {
    name        = "Switchyard API shim"
    value       = "switchyard-api"
    description = "The Switchyard API shim, reachable from the workspace via the Docker host gateway."
  }
}

# Trusted, not validated: appended verbatim into a file the CLI reads, by the same
# argument that makes repo_url a free-text field (see above) — whoever fills this in
# already holds a shell in that container, so nothing gained by restricting it.
data "coder_parameter" "grok_config_extra" {
  name         = "grok_config_extra"
  display_name = "Grok config extras"
  description  = "Free-form TOML appended verbatim to the rendered ~/.grok/config.toml, under its own comment header. Use it for per-workspace keys the managed block does not set — an extra [mcp_servers.*] entry, a permission deny list, a different subagent cap. This trusts whoever fills it in, exactly like the Git repository field above: this workspace's owner already holds a shell in that container. Leave it empty unless needed; empty renders nothing at all."
  type         = "string"
  # Mutable because it writes one text file, not topology: no rebuild has to
  # happen to take a key back out again, and restart re-renders the whole file.
  form_type = "textarea"
  mutable   = true
  default   = ""
  order     = 7
}

# Both themes are per workspace, which is the point of rendering config.toml onto
# the workspace's own home volume: two workspaces can now disagree about the one
# setting a person changes on a whim. Mutable because each writes one text file
# and nothing about topology, so a restart re-renders it with no rebuild.
data "coder_parameter" "grok_theme" {
  name         = "grok_theme"
  display_name = "Grok theme"
  description  = "The Grok Build CLI colour theme for this workspace, written into the rendered ~/.grok/config.toml as [ui] theme. Free-form: any theme name the CLI accepts, or 'auto' to follow the terminal and render the light and dark pair below. Applies on the next start, and it is this workspace's own setting - the owner's other workspaces keep theirs."
  type         = "string"
  form_type    = "textarea"
  mutable      = true
  default      = var.grok_theme
  order        = 8
}

# The approval mode is a per-workspace answer, the same way the two themes are:
# one text file, re-rendered on every start, so it is mutable with no rebuild.
# The stack default is always-approve because an agent that stops to ask before
# each tool call cannot run a fleet unattended, and this workspace's owner
# already holds a shell in that container. What relaxes is prompting, not the
# guardrails: the [permission] deny list the template ships still outranks every
# allow rule in every mode, so a prompting mode buys back the prompt and a
# non-prompting mode does not buy back the dotenv reads or the rm -rf form.
data "coder_parameter" "grok_permission_mode" {
  name         = "grok_permission_mode"
  display_name = "Grok approval mode"
  description  = "How much this workspace's Grok Build sessions stop and ask before they act, written into the rendered ~/.grok/config.toml as [ui] permission_mode. The stack ships always-approve so an unattended agent is not blocked on a question nobody is watching; the three prompting modes are here for a workspace you sit with. Applies on the next start, and it is this workspace's own setting - the owner's other workspaces keep theirs."
  type         = "string"
  form_type    = "dropdown"
  mutable      = true
  default      = var.grok_permission_mode
  order        = 10

  # These are the four values the [ui] permission_mode key documents, and the
  # seed refuses anything else, so the dropdown is the only place a mode is
  # chosen rather than a free-text field that can be mistyped. The CLI's own
  # --permission-mode flag spells more modes than these four; one of those
  # belongs in the operator's [ui] block by hand, and the boot says so when the
  # carry-over drops it, since the render owns the key either way.
  option {
    name        = "CLI default"
    value       = "default"
    description = "No stack opinion: the CLI applies its own built-in approval policy, which does prompt. Pick this to opt out of the stack default entirely."
  }

  option {
    name        = "Ask (prompts before a tool runs)"
    value       = "ask"
    description = "The prompting end of the set: a tool call waits for a person. Right for a workspace you watch rather than one that runs unattended."
  }

  option {
    name        = "Auto (prompts only where unsure)"
    value       = "auto"
    description = "Between the two: the CLI prompts less than ask and more than always-approve. Use it when the stack default is too loose and ask is too slow."
  }

  option {
    name        = "Always approve (stack default)"
    value       = "always-approve"
    description = "The product name for bypassPermissions: ordinary prompts are skipped, so a tool call runs the moment the agent asks for it, the [permission] deny list still refuses secrets and destructive rm here as in every mode, and the ask list still holds the sensitive shell commands for the operator."
  }
}

data "coder_parameter" "vscode_color_theme" {
  name         = "vscode_color_theme"
  display_name = "Editor colour theme"
  description  = "The workbench colour theme for this workspace's code-server, written into its User settings.json as workbench.colorTheme. Free-form: any theme label the editor has installed, 'Default Dark Modern' included. The per-workspace value wins over the shared editor-settings overlay, so a key entered in another workspace cannot veto it. Applies on the next start, and it is this workspace's own setting."
  type         = "string"
  form_type    = "textarea"
  mutable      = true
  default      = var.vscode_color_theme
  order        = 9
}

# "input" is the form_type a number parameter takes. coder_parameter has no
# condition validation and cannot cross-reference another parameter, so the
# range lives in the nested min/max/error block below - the only range check
# the provider runs for a form field. The cap itself lands on the container's
# memory attribute, beside restart in docker_container.workspace.
data "coder_parameter" "workspace_memory_gib" {
  name         = "workspace_memory_gib"
  display_name = "Memory cap (GiB)"
  description  = "The hard ceiling on this workspace's RAM, in gibibytes. It is a cap and not a reservation: the container may use anything below it and shares the rest of the box with every other workspace and the host's services, and it is OOM-killed when it crosses. 32 GiB is the default because this box carries 96 GiB and also runs the inference stack; lower it to keep a busy neighbour alive, raise it for a workspace that needs more than the default ceiling."
  type         = "number"
  form_type    = "input"
  default      = tostring(var.workspace_memory_gib)
  mutable      = true
  order        = 12

  validation {
    min   = 1
    max   = 256
    error = "The memory cap must be between 1 and 256 GiB."
  }
}

# The clamp is deliberately not in this block: coder_parameter cannot
# cross-reference another parameter, so a reservation at or above the cap is
# clamped to one gibibyte below it on the container attribute, by the min()
# beside memory_reservation.
data "coder_parameter" "workspace_memory_reservation_gib" {
  name         = "workspace_memory_reservation_gib"
  display_name = "Memory reservation (GiB)"
  description  = "How much of this workspace's RAM the kernel protects first under memory pressure, in gibibytes. 0, the default, dedicates nothing. Above 0 the container's pages are the last reclaimed, so an idle workspace with a reservation still keeps its share while the unreserved ones give theirs up. It is best-effort protection and not a guarantee: Docker cannot reach the cgroup memory.min limit, so no value here promises dedicated RAM. Keep it below the cap; a value at or above it is clamped to one gibibyte under."
  type         = "number"
  form_type    = "input"
  default      = tostring(var.workspace_memory_reservation_gib)
  mutable      = true
  order        = 13

  validation {
    min   = 0
    max   = 256
    error = "The memory reservation must be between 0 and 256 GiB."
  }
}

# Presets collapse the create form to one click. Keys here are parameter *names*
# (display_name is UI-only and would be ignored).
data "coder_workspace_preset" "ai_workspace" {
  name        = "AI workspace"
  description = "Golden image with the Grok Build terminal, MCP servers and LiteLLM wiring."
  default     = true

  parameters = {
    (data.coder_parameter.workspace_image.name) = "evo-t1-dev:latest"
  }
}

data "coder_workspace_preset" "minimal" {
  name        = "Minimal shell"
  description = "Bare Ubuntu for when the golden image is being rebuilt."

  parameters = {
    (data.coder_parameter.workspace_image.name) = "ubuntu:24.04"
  }
}

# Separate from ai_workspace rather than a variant of it: this preset exists to
# be picked when someone wants to build containers, and it turns on a privileged
# sidecar, so it should be its own visible choice, not a default.
data "coder_workspace_preset" "dind_workspace" {
  name        = "AI workspace + DinD"
  description = "Golden image plus a privileged docker:29.10.2-dind sidecar, for workspaces that build or run containers themselves."

  parameters = {
    (data.coder_parameter.workspace_image.name) = "evo-t1-dev:latest"
    (data.coder_parameter.dind.name)            = "true"
  }
}

# Not a variant of ai_workspace. This one is for the first minutes of a brand new
# project, where there is no repository to point repo_url at yet: this stack rides
# along as an additional repo, which is what puts scripts/new-repo.sh inside the
# workspace beside the project being started. The scaffold itself is not vendored
# here: that CLI clones it from its own repository at run time, so the preset carries
# no copy of it and cannot go stale. DinD is
# on because a project that ships a container should not need its workspace
# rebuilt to build one, and dind is immutable after create.
data "coder_workspace_preset" "new_project" {
  name        = "New project (scaffold ready)"
  description = "Golden image plus this stack, so the scaffold CLI can render a new repo from ezrepo."

  parameters = {
    (data.coder_parameter.workspace_image.name)  = "evo-t1-dev:latest"
    (data.coder_parameter.dind.name)             = "true"
    (data.coder_parameter.additional_repos.name) = var.stack_repo_url
  }
}

resource "coder_agent" "main" {
  arch = data.coder_provisioner.me.arch
  os   = "linux"

  # Without this a failed container hangs the workspace until the provider
  # default; a wrong image tag or a broken init script is otherwise invisible.
  connection_timeout = 300

  # Gate login on the setup stages finishing, so nobody lands in a half-built
  # home directory with no Grok CLI or VS Code settings.
  startup_script_behavior = "blocking"

  # Agent-bar buttons. These are driven here, not by any CODER_*IDE* server
  # flag (no such flag family exists in v2.39). display_apps.vscode is the
  # desktop helper: a locally installed VS Code plus the coder.coder-remote
  # extension. The in-browser editor is the separate code-server app below.
  # web_terminal stays off on purpose: the built-in terminal is hardwired to
  # open in coder_agent.dir, which is unset here and therefore /home/coder,
  # and the custom coder_app below replaces it with one that opens on the
  # cloned repository instead. That is the documented replace pattern (set the
  # display_apps key false and add a command-type coder_app); leaving this on
  # would only add a second terminal button that lands on the home folder.
  display_apps {
    vscode                 = true
    vscode_insiders        = false
    web_terminal           = false
    ssh_helper             = true
    port_forwarding_helper = true
  }

  # Native threshold alerts. A full /home/coder volume is the realistic failure
  # mode on a single-disk box, and volume monitoring surfaces it in the UI.
  resources_monitoring {
    memory {
      enabled   = true
      threshold = 90
    }
    volume {
      enabled   = true
      path      = "/home/coder"
      threshold = 85
    }
  }

  # Live resource gauges on the workspace page, sampled agent-side by
  # `coder stat` at CODER_AGENT_STATS_REFRESH_INTERVAL (30s default). The
  # --host variants read the host, which on this box is also the inference
  # host, so they are the useful ones for deciding when to stop a workspace.
  dynamic "metadata" {
    for_each = [
      { key = "0_cpu_usage", display_name = "CPU Usage", script = "coder stat cpu --host" },
      { key = "1_mem_usage", display_name = "Memory Usage", script = "coder stat mem --host" },
      { key = "2_disk_usage", display_name = "Disk Usage", script = "coder stat disk --path /home/coder" },
      { key = "3_cpu_core_usage", display_name = "CPU Core Usage", script = "coder stat cpu --host" },
      { key = "4_swap_usage", display_name = "Swap Usage", script = "awk '/SwapTotal/{t=$2} /SwapFree/{f=$2} END{if(t>0) printf \"%.0f%% used (%d/%dMB)\", (t-f)*100/t, (t-f)/1024, t/1024; else print \"none\"}' /proc/meminfo" },
      { key = "5_load_average", display_name = "Load Average", script = "awk '{print $1\", \"$2\", \"$3}' /proc/loadavg" },
    ]
    content {
      key          = metadata.value.key
      display_name = metadata.value.display_name
      script       = metadata.value.script
      interval     = 30
      timeout      = 5
    }
  }

  # The agent execs this body as `bash -c <body>`, so the rendered text travels as one
  # execve argument, and Linux refuses a single argument past MAX_ARG_STRLEN (32 pages,
  # 131072 bytes). Past that the fork dies with "argument list too long" (E2BIG), exit
  # 255, milliseconds in: the agent is up, the home directory is never seeded, and the
  # banner reads "A startup script has failed". Everything inlined below counts against
  # that one argument - the rulebook, the delegation skill, the notes seeder, the
  # rendered Grok config and the editor settings - which is why startup.sh.tftpl keeps
  # short comments and docs/coder-templates.md carries the rationale.
  # //tests:bats_startup_script_size_test fails past 126976 bytes; when it goes red, move
  # prose to the docs rather than raising the bound.
  startup_script = templatefile("${path.module}/startup.sh.tftpl", {
    boot_log_lib = chomp(file("${path.module}/boot-log.lib.sh"))
    # Every key of the inner map is an interpolation grok-config.toml.tftpl has to
    # resolve, so every one is declared together. github_mcp, search_mcp and
    # context7_mcp are *boolean* gates in there - each only decides whether its
    # [mcp_servers.*] block appears - and no token is part of the decision: no
    # credential bytes are ever interpolated into the rendered script or into
    # config.toml, which only ever names GH_TOKEN, CONTEXT7_API_KEY and XAI_API_KEY
    # and lets the CLI expand those references from the agent environment.
    # workspace_affinity_key is the per-workspace LiteLLM session-affinity key,
    # rendered into the [models] extra_headers. search_mcp gates the searxng MCP
    # stdio block and search_url carries the SearXNG base URL that block dials,
    # which is where the host's published port (8181 by default, higher on a dev
    # stack) reaches the rendered config. context7_mcp gates the cached context7
    # stdio block; its key travels only through the agent environment below.
    grok_config = templatefile("${path.module}/grok-config.toml.tftpl", {
      litellm_url        = local.litellm_url
      grok_default_model = data.coder_parameter.grok_default_model.value
      grok_config_extra  = data.coder_parameter.grok_config_extra.value
      # The per-workspace theme, rendered as the one [ui] table the template
      # owns. It is a coder_parameter rather than a --var for the same reason
      # the editor theme is one: a person changes a theme on a whim, per
      # workspace, and the file it lands in is re-rendered on every start. The
      # approval mode below travels the same route into that same table, and the
      # startup render strips it from the operator's copy of [ui] with the theme
      # keys, because one table carrying the key twice is not valid TOML.
      grok_theme             = data.coder_parameter.grok_theme.value
      grok_permission_mode   = data.coder_parameter.grok_permission_mode.value
      github_mcp             = var.github_mcp
      workspace_affinity_key = "ws-${data.coder_workspace.me.id}"
      search_mcp             = var.search_mcp
      search_url             = var.searxng_url
      context7_mcp           = var.context7_mcp
      drawio_mcp             = var.drawio_mcp
      drawio_url             = var.drawio_url

      # The fan-out knobs: --var only, no coder_parameter, so a workspace
      # opts into the swarm lane without the form's option-membership rule. The
      # width is one number for both lanes rather than derived from the lane: only
      # the unpinned lane spreads a fan-out over several boxes, so the width is the
      # variable's own default: the PARALLEL= key that scripts/spark-configure.sh
      # writes, read back by recipe_parallel in scripts/lib/spark_recipe.sh, times the
      # agent-swarm-spark- deployments in litellm/config.yaml; that product is what
      # bazelisk run //scripts:subagent-check prints. It holds on every lane:
      # agent-swarm is ungated below, a
      # pinned-default session can still name it on any spawn, and sizing the session
      # at one box's PARALLEL would cap a swarm the user had only to ask for. An
      # explicit --var wins, which is how an operator who pins every lane narrows the
      # queue to that box's PARALLEL; null hands it to grok_swarm_width, the fleet's.
      # The three role lanes ride their own aliases (litellm/config.yaml) so a
      # wave of mappers and a wave of reviewers reach every box while the
      # writers still follow grok_subagents_lane; see [subagents.models].
      grok_subagents_lane          = var.grok_subagents_lane
      grok_subagent_max_concurrent = var.grok_subagent_max_concurrent != null ? var.grok_subagent_max_concurrent : var.grok_swarm_width
      # The fleet ceiling rendered beside the width as `# fleet-width:`. It stays a
      # separate number on purpose: an explicit grok_subagent_max_concurrent is an
      # operator's own setting and is never overridden, so the pair is what turns a
      # width that outlived the template which set it into a visible mismatch.
      grok_subagent_fleet_width = var.grok_swarm_width
      grok_fleet_note           = var.grok_fleet_note
      grok_explore_lane         = var.grok_explore_lane
      grok_plan_lane            = var.grok_plan_lane
      grok_review_lane          = var.grok_review_lane
      # How deep a subagent tree may nest; rendered into [subagents] max_depth.
      grok_subagent_max_depth = var.grok_subagent_max_depth
    })
    # The per-repo notes library, interpolated verbatim into the quoted heredoc
    # that writes ~/.grok/notes-setup.sh in startup.sh.tftpl. One copy under
    # templates/common/ again, staged beside this file the same way. Chomped
    # like every feed below: the here-doc closer sits on its own line, so an
    # un-chomped payload leaves a blank line at the end of the sourced file.
    notes_setup = chomp(file("${path.module}/notes-setup.sh"))
    # The Coder Agents skill/instructions and the mcp-cache-proxy JSON: one copy under
    # templates/common/, staged beside this file the same way GROK_BUILD_AGENTS.md is.
    # Every feed here lands in a quoted here-doc whose closer sits on its own line, so
    # every feed chomps: the template's own line break is the written file's only
    # trailing newline, which is what the repo copy carries.
    grok_build_delegation_skill = chomp(file("${path.module}/grok-build-delegation.SKILL.md"))
    coder_agents                = chomp(file("${path.module}/coder-agents.md"))
    mcp_cache_proxy             = chomp(file("${path.module}/mcp-cache-proxy.json"))
    # Injected verbatim into the script, which is safe enough: this is the
    # workspace creator's own input and they already hold a shell in this
    # container. The script quotes it anyway so a URL with spaces survives.
    repo_url = data.coder_parameter.repo_url.value
    # The same two separators, for the same reason: delivered verbatim, quoted by
    # the script, and split there. Empty means one repository, which is the default.
    additional_repos = data.coder_parameter.additional_repos.value
    # Rendered settings seed, inserted verbatim into a quoted heredoc. Already
    # resolved, so VS Code $${workspaceFolder} values inside it are not
    # interpolated again here. No key bytes: the script fills those from
    # LITELLM_API_KEY when it copies the file in.
    vscode_settings = local.vscode_settings
    # Gates the ~/.bashrc hook that sources the vault's agent.env. A stack with the
    # flag off gets no hook line at all rather than an inert one, so a subsystem the
    # operator never turned on leaves a file the operator owns completely alone.
    infisical_hook = var.infisical_enabled
    # The [ui] permission_mode the render is about to write. Stage 6 warns when
    # the operator's copy of config.toml carried a different mode, and stays
    # silent when it carried the same value the render owns.
    grok_permission_mode = data.coder_parameter.grok_permission_mode.value
  })

  # These environment variables allow you to make Git commits right away
  # after creating a workspace. They take precedence over ~/.gitconfig.
  env = merge({
    # The container's clock, resolved here, on the host that runs the provisioner.
    # Three sources in order: var.tz, the IANA zone pinned when this template was
    # pushed (scripts/push-template.sh forwards it from TZ in the stack's .env),
    # then the host's /etc/timezone, which compose bind-mounts into the coder
    # server container read-only for this read, then Etc/UTC. try() is there
    # because an image that ships no /etc/timezone makes that file() read fail
    # outright rather than answer empty; try() answers "" for it, and coalesce
    # skips an empty string, so the read falls through to Etc/UTC. The agent
    # inherits the answer as TZ, which is source 1 of the probe coder_script
    # "tz_setup" runs -- without it the probe would read the workspace image's own
    # /etc/timezone and answer the baked default instead of the host's.
    TZ = coalesce(var.tz, try(trimspace(file("/etc/timezone")), ""), "Etc/UTC")

    GIT_AUTHOR_NAME     = coalesce(data.coder_workspace_owner.me.full_name, data.coder_workspace_owner.me.name)
    GIT_AUTHOR_EMAIL    = "${data.coder_workspace_owner.me.email}"
    GIT_COMMITTER_NAME  = coalesce(data.coder_workspace_owner.me.full_name, data.coder_workspace_owner.me.name)
    GIT_COMMITTER_EMAIL = "${data.coder_workspace_owner.me.email}"
    # The Grok config references this by name (env_key) so the key never lands
    # in a rendered file in the workspace.
    LITELLM_API_KEY  = var.litellm_key
    LITELLM_BASE_URL = local.litellm_url
    # Local model aliases, for shell prompts, Makefiles and CI overrides. Read
    # from the create-form dropdown, so it always agrees with the [models] default
    # the startup script renders.
    GROK_DEFAULT_MODEL = data.coder_parameter.grok_default_model.value
    # Non-secret: the External Auth provider id this workspace mints from.
    # scripts/github-auth.sh and in-workspace `coder external-auth` calls read
    # it; default is Coder's injected GitHub App (`github`).
    CODER_GITHUB_AUTH_ID = var.github_auth_id
    # The stack's self-hosted search lane, in the shape search-check.sh reads it
    # ($SEARXNG_URL, defaulting to 127.0.0.1:8181 when unset) and in the shape the
    # gated [mcp_servers.searxng] block dials; one variable feeds both, so the
    # probe and the lane can never disagree about the address.
    SEARXNG_URL = var.searxng_url
    # The stack's self-hosted drawio instance, in the shape the gated
    # [mcp_servers.drawio.env] block renders (DRAWIO_BASE_URL) and the shape the
    # MCP lane report reads; one variable feeds both, so the rendered block and
    # the report can never disagree about the port.
    DRAWIO_BASE_URL = var.drawio_url
    # The MCP tool-result cap. The CLI documents [mcp] max_output_bytes in
    # config.toml but the pinned build reports that table as an unrecognized
    # config key and applies nothing, so the cap rides the env var the CLI does
    # honour. 40000 keeps one full 25-result searxng answer off the 20000-byte
    # default that governs otherwise.
    GROK_MAX_MCP_OUTPUT_BYTES = "40000"
    # The compaction summary's wall-clock budget. The CLI ships it at 300 s and
    # exposes it only as this env var plus a remote-settings key
    # (compaction_wall_clock_budget_secs, read in
    # crates/codegen/xai-grok-shell/src/util/config/resolve/compaction.rs, which
    # also names GROK_COMPACTION_WALL_CLOCK_SECS); no TOML table takes it, so it
    # rides the env like the MCP cap above. Verified honoured on 1.0.70: setting
    # it to 1 makes /compact fail with "exceeded wall-clock budget 1s".
    #
    # 1200 matches the proxy's request_timeout, the only live bound on this
    # path. inference_idle_timeout_secs (1800 s in both grok-config twins) does
    # not reach the summary call, as the comment above that key records, so it
    # gates nothing here. 300 s does not fit the work the CLI asks for: the
    # summary call inherits the session lane's max_completion_tokens (73728 on the
    # Spark lanes, 73728 on the turbo lanes, measured on the wire as max_tokens),
    # and a full-length summary of a 200k-token history used the whole former 32768
    # budget and streamed for roughly 1090 s on a Spark; at that rate the 73728
    # budget streams for roughly 2452 s, past the proxy's 1200 s request_timeout, so a
    # summary that wants the full budget ends with the stream, not the budget.
    # The wall-clock budget is applied only after the response returns -- it
    # never aborts a call in flight -- so at 300 s the only thing it did was
    # discard a summary that had already arrived and make the session generate
    # it again from zero.
    GROK_COMPACTION_WALL_CLOCK_SECS = "1200"
    # No CODER_AGENT_EXP_* overrides on purpose (verified against the v2.36.6
    # binary + its agentcontextconfig source) (re-prove on v2.39.7 at bring-up):
    # these keys REPLACE the agent's discovery defaults rather than appending
    # to them, and the defaults are
    # exactly what the stack seeds — the instruction file AGENTS.md under
    # ~/.coder plus the working dir, and skills under ~/.coder/skills plus a
    # working-dir-relative .agents/skills. The agent's working dir here is
    # /home/coder, so even the cwd-relative entry resolves inside the home
    # volume this stack manages, and a workspace that later clones a repo
    # carrying project-scoped instruction or skill files is discovered with
    # no change here. The files themselves are written by startup.sh.tftpl
    # on every boot: seeded when absent and refreshed while the copy still carries
    # the stack marker, so a hand-edited copy that dropped it survives restarts.
    },
    # Only present when DinD is on: a DOCKER_HOST that pointed at a daemon that
    # does not exist would make every docker command in the workspace fail with
    # a confusing connection error instead of the plain "command not found".
    local.dind_enabled ? { DOCKER_HOST = local.dind_host } : {},
    # Minted per owner by the External Auth provider above, and only when that
    # owner connected a GitHub account: with no connection this map is empty and
    # the workspace gets exactly the environment it had before any of this
    # existed. When present the pair travels as environment variables, like
    # LITELLM_API_KEY above — the startup script seeds the gh/git credential
    # helper from it, and the refresh script below additionally stores each
    # minted token in the workspace's own gh auth store (0600, per workspace)
    # for shells that start outside the agent environment, so `git push` and
    # `gh pr create` work with the token never copied into a
    # template variable or a rendered file, and the rendered config.toml only ever
    # references GH_TOKEN by name.
    length(data.coder_external_auth.github.access_token) > 0 ? { GH_TOKEN = data.coder_external_auth.github.access_token, GITHUB_TOKEN = data.coder_external_auth.github.access_token } : {},
    # Only present when the template variable is non-empty: the rendered
    # config.toml names CONTEXT7_API_KEY, it never carries the value, and the CLI
    # expands that reference from the agent environment at run time.
    length(var.context7_api_key) > 0 ? { CONTEXT7_API_KEY = var.context7_api_key } : {},
    # Only present when the template variable is non-empty: the rendered
    # config.toml names XAI_API_KEY, it never carries the value, and the CLI
    # expands that reference from the agent environment at run time. The
    # hosted grok-web-search model authenticates with it for web_search only.
    length(var.xai_api_key) > 0 ? { XAI_API_KEY = var.xai_api_key } : {},
    # The vault's address and the identifiers the boot fetch needs, added as one map
    # and only when the flag is on. With infisical_enabled false - the shipped default,
    # matching the stack-wide INFISICAL_ENABLED - the agent environment carries no
    # INFISICAL_* key at all, coder_script.infisical_secrets' guard exits on its first
    # lines, and a workspace whose stack never adopted Infisical cannot tell the
    # difference. The credential pair rides here for the reason every credential in
    # this file rides here rather than being interpolated into a script body: rendered
    # coder_script bodies are stored on the server as text, so a value inside one would
    # sit in Coder's database in plain sight, while an agent-env value is rendered per
    # start and never written to disk.
    var.infisical_enabled ? {
      INFISICAL_DOMAIN              = var.infisical_url,
      INFISICAL_PROJECT_ID          = var.infisical_project_id,
      INFISICAL_MACHINE_IDENTITY_ID = var.infisical_machine_identity_id,
      INFISICAL_ENVIRONMENT         = var.infisical_environment,
      # The second gate, read by the boot body itself so the rendered script stays
      # one text for every workspace. Stringified because a coder_agent env value
      # has to be a string, and the body compares it against the literal "true".
      INFISICAL_PULL_ON_START            = var.infisical_pull_on_start ? "true" : "false",
      INFISICAL_UNIVERSAL_AUTH_CLIENT_ID = var.infisical_client_id,
      # Named separately from the map above so the one sensitive variable is legible
      # on its own. The push side forwards it only when non-empty, so an unset secret
      # arrives empty here; the boot body's six-name guard reads it as unconfigured.
      INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET = var.infisical_client_secret,
    } : {},
  )
}

# Public install URL of Coder CE's injected GitHub App (slug `coder`).
# maybeAppendDefaultGithubExternalAuthProvider sets Type/ClientID/DeviceFlow
# only, so /external-auth/github renders "You must install the GitHub App to
# clone private repositories" as unlinked plaintext (AppInstallationsURL is
# still set, which is what flips that warning on). Workspace buttons and the
# refresh notes use this URL instead of a coder.env AppInstallURL key: any
# CODER_EXTERNAL_AUTH_0_* suppresses the injected App, and an empty one
# crash-loops coder.
locals {
  coder_github_app_install_url = "https://github.com/apps/coder/installations/new"
}

# What keeps the pair above from going stale. Coder mints a per-host token that
# expires in about an hour, the agent environment is rendered once per start, and
# a workspace that stays up for a day would otherwise spend most of it holding a
# dead credential — so the same call that VS Code's remote git helper makes runs
# here on start and every six hours. `coder external-auth access-token` answers
# with a live token on stdout (refreshing it server-side first) or with the
# re-authentication URL and exit 1, which is why the `|| true` and the empty
# check are there: a workspace whose owner connected no account must do nothing,
# quietly, rather than light up its script log four times a day.
resource "coder_script" "gh_token_refresh" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Refresh GitHub token for gh"
  icon         = "/icon/github.svg"
  run_on_start = true
  # The minted token lives about an hour, and git now reads the gh auth store
  # (the credential helper clears the injected pair, which goes stale the hour
  # the workspace starts), so the store has to stay inside that lifetime. A
  # store past it makes every push die on `Password authentication is not
  # supported for Git operations.` for the rest of the window, which is what a
  # 6-hour cron left in place for most of the day. 20 minutes keeps a margin
  # under the hour; the script does nothing when no account is connected.
  # Coder uses 6-field cron (seconds minutes hours day month dow); the Unix
  # 5-field form `0 */20 * * *` warns at plan time. logout + login + setup-git
  # plus GitHub's token validate can exceed a 30s cap.
  cron    = "0 */20 * * * *"
  timeout = 60

  script = templatefile("${path.module}/gh-token-refresh.sh.tftpl", {
    boot_log_lib                 = chomp(file("${path.module}/boot-log.lib.sh"))
    github_auth_id               = var.github_auth_id
    coder_github_app_install_url = local.coder_github_app_install_url
  })
}

# The workspace's own copy of the stack's credentials, pulled from the self-hosted
# vault on start. It is its own coder_script rather than another paragraph of
# startup_script for the reason every family here has one: each script body is a
# separate execve with its own single-argument ceiling. With the flag off - the shipped
# default, matching the stack-wide INFISICAL_ENABLED - the resource is absent outright,
# so a stack that never adopted Infisical renders no script, no boot log line, and no
# agent-env key.
#
# The body declares no Terraform variable of its own; boot_log_lib is the one key it
# renders with, the boot logger's text, so its progress reaches the agent log the same
# way every other body's does,
# which is the point: the rendered text is identical for every workspace, and Coder
# stores a rendered script body as text on the server, so nothing secret may be
# interpolated into it. Every input arrives through the agent environment above.
resource "coder_script" "infisical_secrets" {
  count        = var.infisical_enabled ? data.coder_workspace.me.start_count : 0
  agent_id     = coder_agent.main.id
  display_name = "Fetch stack secrets from Infisical"
  icon         = "/icon/code.svg"
  run_on_start = true

  # Universal Auth login plus a dotenv export over the host-gateway route. The realistic
  # slow case is a vault container still coming up, and a fetch that misses is not
  # fatal: agent.env keeps whatever the last start wrote and the workspace boots.
  timeout = 120

  script = templatefile("${path.module}/infisical-secrets.sh.tftpl", {
    boot_log_lib = chomp(file("${path.module}/boot-log.lib.sh"))
  })
}

# The Grok Build rulebook, seeded by a body of its own for the reason the skill trio has
# one: every coder_script.script is a separate execve with its own single-argument
# ceiling, and this payload is the largest the template inlines, so the rulebook had no
# room left to grow inside the startup argument. The body rewrites a copy that still
# carries the stack marker and leaves a marker-free one to its owner.
# docs/coder-templates.md#the-one-argument-ceiling.
resource "coder_script" "agents_seed" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Seed the Grok Build rulebook"
  icon         = "/icon/code.svg"
  run_on_start = true

  # Inlined here, not through a local: the size readers credit a body by the
  # path.module names inside its own block.
  script = templatefile("${path.module}/agents-seed.sh.tftpl", {
    boot_log_lib      = chomp(file("${path.module}/boot-log.lib.sh"))
    grok_build_agents = chomp(file("${path.module}/GROK_BUILD_AGENTS.md"))
  })
}

# The stack's four skill commands, with the checklist the repository-conversion runbook
# shells out to, seeded by their own body rather than by the startup script: every
# coder_script.script is a separate execve with its own single-argument ceiling, which is
# what keeps the payloads above inside the budget. The body writes each absent skill into
# ~/.coder/skills (the Coder Agents chat) and copies the twin into ~/.agents/skills (the
# Grok Build CLI). docs/coder-templates.md#the-one-argument-ceiling.
resource "coder_script" "stack_skills" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Seed the stack skill commands"
  icon         = "/icon/code.svg"
  run_on_start = true

  # Inlined here, not through a local: the size readers credit a body by the
  # path.module names inside its own block.
  script = templatefile("${path.module}/stack-skills.sh.tftpl", {
    boot_log_lib                      = chomp(file("${path.module}/boot-log.lib.sh"))
    ez_learn_skill                    = chomp(file("${path.module}/ez-learn.SKILL.md"))
    ez_skillify_skill                 = chomp(file("${path.module}/ez-skillify.SKILL.md"))
    ez_create_skill_skill             = chomp(file("${path.module}/ez-create-skill.SKILL.md"))
    reflect_and_evolve_repo_skill     = chomp(file("${path.module}/reflect-and-evolve-repo.SKILL.md"))
    reflect_and_evolve_repo_checklist = chomp(file("${path.module}/reflect-and-evolve-repo.checklist.md"))
  })
}

# The reflection runbook and its working checklist, in a body of their own for the reason
# every other wide family has one: each coder_script.script is a separate execve with its
# own single-argument ceiling, and this family -- one runbook, one checklist, and the
# python sweeper that rides its own body below -- is what pushed the shared seed body past
# every other one. The family moved out rather than the bound moving. No composed size is
# copied in here, because these payloads change with any edit to the runbook:
# scripts/lib/startup_size.awk against this main.tf is what bills a body against the files
# it inlines, and tests/bats/startup-script-size.bats holds the bound.
# docs/coder-templates.md#the-one-argument-ceiling.
resource "coder_script" "reflect_and_evolve" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Seed the reflection runbook"
  icon         = "/icon/code.svg"
  run_on_start = true

  # Inlined here, not through a local: the size readers credit a body by the
  # path.module names inside its own block.
  script = templatefile("${path.module}/reflect-seed.sh.tftpl", {
    boot_log_lib                 = chomp(file("${path.module}/boot-log.lib.sh"))
    reflect_and_evolve_skill     = chomp(file("${path.module}/reflect-and-evolve.SKILL.md"))
    reflect_and_evolve_checklist = chomp(file("${path.module}/reflect-and-evolve.checklist.md"))
  })
}

# The family's session sweeper rides a body of its own for the reason the planner's
# readiness checker and the rulebook each ride one: the agent execs each body as one
# argument, Linux caps one argument at 131072 bytes, and this tree's gate holds every
# exec'd body to 126976. The sweeper is one python program that reads every session on the
# box, and it is wide enough that the three payloads together compose past that bound, so a
# second resource is what buys the family a second ceiling rather than a trim of the helper.
# It seeds only the sweeper, under scripts/ in both homes, and proves that one payload in
# both of them; the runbook and its checklist stay in the body above, and neither body waits
# on the other because coder_script bodies are not ordered against each other. Same
# ownership rule and the same two homes. No figure is copied here on purpose: those payloads
# change with any edit to the helper, so scripts/lib/startup_size.awk against this twin's own
# main.tf is what bills a body against the files it inlines, and
# //tests:bats_startup_script_size_test holds the bound.
resource "coder_script" "reflect_and_evolve_sweeper" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Seed the reflection session sweeper"
  icon         = "/icon/code.svg"
  run_on_start = true

  # Inlined here, not through a local: the size readers credit a body by the
  # path.module names inside its own block.
  script = templatefile("${path.module}/reflect-sweeper-seed.sh.tftpl", {
    boot_log_lib                       = chomp(file("${path.module}/boot-log.lib.sh"))
    reflect_and_evolve_session_signals = chomp(file("${path.module}/reflect-and-evolve.session_signals.py"))
  })
}

# The two terminal launcher scripts and the tmux config they run under, in a body of
# their own for the reason the skill seeds have one: every coder_script.script is a
# separate execve with its own ceiling, and coder_agent.startup_script is the argument
# that runs out. Nothing at boot runs either launcher -- the code-server terminal profile
# is the only consumer -- so this body landing after the startup script is not a race
# anyone can see, and the body seeds ~/.tmux.conf as its first stage, so no launcher can
# exist before the file tmux reads at server start. Every feed here lands in a quoted
# here-doc whose closer sits on its own line, so every feed chomps: the template's own
# line break is the written file's only trailing newline, which is what the repo copy -
# and the config_seed.sh reseed of ~/.tmux.conf - carries.
resource "coder_script" "terminal_launchers" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Seed the terminal launchers"
  icon         = "/icon/code.svg"
  run_on_start = true

  # Inlined here, not through a local: the size readers credit a body by the
  # path.module names inside its own block.
  script = templatefile("${path.module}/terminal-launchers.sh.tftpl", {
    boot_log_lib         = chomp(file("${path.module}/boot-log.lib.sh"))
    grok_build_terminal  = chomp(file("${path.module}/grok-build-terminal.sh"))
    tmux_conf            = chomp(file("${path.module}/tmux.conf"))
    vscode_terminal_tmux = chomp(file("${path.module}/vscode-terminal-tmux.sh"))
  })
}

# The repository-refactoring commands, in a body of their own for the same reason the
# authoring trio has one: every coder_script.script is a separate execve with its own
# single-argument ceiling, and this family carries python helpers beside its SKILL.md
# rather than shipping a single file each. Same ownership rule - seed when absent, refresh on marker drift, spare a marker-free copy - and the same two homes.
resource "coder_script" "stack_repo_skills" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Seed the repository refactoring commands"
  icon         = "/icon/code.svg"
  run_on_start = true

  # Inlined here, not through a local: the size readers credit a body by the
  # path.module names inside its own block.
  script = templatefile("${path.module}/stack-repo-skills.sh.tftpl", {
    boot_log_lib                     = chomp(file("${path.module}/boot-log.lib.sh"))
    ez_bazel_first_skill             = chomp(file("${path.module}/ez-bazel-first.SKILL.md"))
    ez_bazel_first_owned_files_check = chomp(file("${path.module}/ez-bazel-first.owned_files_check.py"))
    ez_bazel_first_glob_budget       = chomp(file("${path.module}/ez-bazel-first.glob_budget.py"))
    ez_strong_types_skill            = chomp(file("${path.module}/ez-strong-types.SKILL.md"))
    ez_strong_types_type_baseline    = chomp(file("${path.module}/ez-strong-types.type_baseline.py"))
    ez_trunk_based_repo_skill        = chomp(file("${path.module}/ez-trunk-based-repo.SKILL.md"))
    stack_repo_commands_skill        = chomp(file("${path.module}/stack-repo-commands.SKILL.md"))
  })
}

# The /ez-micro-plan planner seeds in a body of its own for one reason: the agent execs
# each body as one argument, Linux caps one argument at 131072 bytes, and this tree's gate
# holds every exec'd body to 126976 -- the same budget startup.sh.tftpl is weighed against
# above. The planner's two payloads (ez-micro-plan.SKILL.md and
# ez-micro-plan.plan_check.py) are heavy enough that folding them into the shared
# repository-skills body above carries that body past the bound, so a second resource is
# what buys a second ceiling. No figure is copied here on purpose: those two payloads
# change with any edit to the skill or the checker, which makes a hand-kept number stale
# the moment it is written. scripts/lib/startup_size.awk, run against this twin's own
# main.tf, bills each exec'd body against the files it inlines;
# //tests:bats_startup_script_size_test holds the bound and prints no figure on a green
# run, so it is not where a figure comes from. Same ownership rule - seed when absent, refresh on marker drift, spare a marker-free copy - and the same two homes.
resource "coder_script" "ez_micro_plan_command" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Seed the dispatch planner"
  icon         = "/icon/code.svg"
  run_on_start = true

  # Inlined here, not through a local: the size readers credit a body by the
  # path.module names inside its own block.
  script = templatefile("${path.module}/ez-micro-plan-seed.sh.tftpl", {
    boot_log_lib        = chomp(file("${path.module}/boot-log.lib.sh"))
    ez_micro_plan_skill = chomp(file("${path.module}/ez-micro-plan.SKILL.md"))
  })
}

# The planner's readiness checker rides a body of its own for the reason the planner
# itself, and the rulebook above, each ride one: the agent execs each body as one
# argument, Linux caps one argument at 131072 bytes, and this tree's gate holds every
# exec'd body to 126976. The checker is on its own larger than the room the body above
# has left once the planner skill and the interpolated library are billed, so it buys a
# second ceiling the way coder_script "agents_seed" did rather than by trimming content
# out of the skill. It seeds only the checker, under scripts/ in both homes; the skill
# stays where it is and neither body waits on the other. Same ownership rule - seed when
# absent, refresh on marker drift, spare a marker-free copy - and the same two homes.
resource "coder_script" "ez_micro_plan_check" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Seed the dispatch readiness checker"
  icon         = "/icon/code.svg"
  run_on_start = true

  # Inlined here, not through a local: the size readers credit a body by the
  # path.module names inside its own block.
  script = templatefile("${path.module}/ez-micro-plan-check-seed.sh.tftpl", {
    boot_log_lib             = chomp(file("${path.module}/boot-log.lib.sh"))
    ez_micro_plan_plan_check = chomp(file("${path.module}/ez-micro-plan.plan_check.py"))
  })
}

# /trunk-refactor seeds in a body of its own for one reason: the two payloads above
# (ez-micro-plan.SKILL.md and ez-micro-plan.plan_check.py) compose past the single-argument
# ceiling the agent execs a body under, and a second resource is what buys a second ceiling.
# Same ownership rule - seed when absent, refresh on marker drift, spare a marker-free copy - and the same two homes.
resource "coder_script" "trunk_refactor_command" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Seed the repository conversion command"
  icon         = "/icon/code.svg"
  run_on_start = true

  # Inlined here, not through a local: the size readers credit a body by the
  # path.module names inside its own block.
  script = templatefile("${path.module}/trunk-refactor-seed.sh.tftpl", {
    boot_log_lib         = chomp(file("${path.module}/boot-log.lib.sh"))
    trunk_refactor_skill = chomp(file("${path.module}/trunk-refactor.SKILL.md"))
  })
}

# /noca-ops seeds in a body of its own for the same reason /trunk-refactor does: the agent
# execs every coder_script body as one argument under the single-argument ceiling, and a
# second resource is what buys a second ceiling. Same ownership rule - seed when absent,
# refresh on marker drift, spare a marker-free copy - and the same two homes.
resource "coder_script" "noca_ops_command" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Seed the NOCA operations command"
  icon         = "/icon/code.svg"
  run_on_start = true

  # Inlined here, not through a local: the size readers credit a body by the
  # path.module names inside its own block.
  script = templatefile("${path.module}/noca-ops-seed.sh.tftpl", {
    boot_log_lib   = chomp(file("${path.module}/boot-log.lib.sh"))
    noca_ops_skill = chomp(file("${path.module}/noca-ops.SKILL.md"))
  })
}

# The fleet suite: the six agent definitions, the three persona overlays and the four
# parent-side skills, in a body of their own for the same reason every other family has one
# -- each coder_script.script is a separate execve with its own single-argument ceiling.
# The contract splits by what the copy carries, and the split is deliberate: a copy a person
# has edited carries no marker and is left alone, while one the stack owns is
# rewritten on every start for as long as it carries the marker, the way ~/.grok/AGENTS.md
# is. A stale role definition is worth refreshing for, because it silently changes how every
# child in every workspace behaves.
resource "coder_script" "stack_fleet" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Seed the fleet agents, personas and skills"
  icon         = "/icon/code.svg"
  run_on_start = true

  # Inlined here, not through a local: the size readers credit a body by the
  # path.module names inside its own block.
  script = templatefile("${path.module}/stack-fleet.sh.tftpl", {
    boot_log_lib                 = chomp(file("${path.module}/boot-log.lib.sh"))
    explorer_agent               = chomp(file("${path.module}/explorer.AGENT.md"))
    architect_agent              = chomp(file("${path.module}/architect.AGENT.md"))
    implementer_agent            = chomp(file("${path.module}/implementer.AGENT.md"))
    tester_agent                 = chomp(file("${path.module}/tester.AGENT.md"))
    reviewer_agent               = chomp(file("${path.module}/reviewer.AGENT.md"))
    security_auditor_agent       = chomp(file("${path.module}/security-auditor.AGENT.md"))
    thorough_researcher_persona  = chomp(file("${path.module}/thorough-researcher.PERSONA.toml"))
    senior_implementer_persona   = chomp(file("${path.module}/senior-implementer.PERSONA.toml"))
    skeptical_reviewer_persona   = chomp(file("${path.module}/skeptical-reviewer.PERSONA.toml"))
    feature_implementation_skill = chomp(file("${path.module}/feature-implementation.SKILL.md"))
    skeptical_review_skill       = chomp(file("${path.module}/skeptical-review.SKILL.md"))
    security_audit_skill         = chomp(file("${path.module}/security-audit.SKILL.md"))
    bug_hunt_skill               = chomp(file("${path.module}/bug-hunt.SKILL.md"))
  })
}

# The four advisor commands and the code-index skill, in a body of their own for the same
# reason every family has one: each coder_script.script is a separate execve with its own
# single-argument ceiling, and these six payloads together would push the fleet body past
# it. The documenter role definition rides with the skill that dispatches it, so a start
# either has both or has neither. Same ownership rule - seed when absent, refresh on marker drift, spare a marker-free copy - and the same two homes.
resource "coder_script" "stack_advisors" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Seed the advisor commands and the code index"
  icon         = "/icon/code.svg"
  run_on_start = true

  # Inlined here, not through a local: the size readers credit a body by the
  # path.module names inside its own block.
  script = templatefile("${path.module}/stack-advisors.sh.tftpl", {
    boot_log_lib                = chomp(file("${path.module}/boot-log.lib.sh"))
    documenter_skill            = chomp(file("${path.module}/documenter.SKILL.md"))
    documenter_agent            = chomp(file("${path.module}/documenter.AGENT.md"))
    performance_optimizer_skill = chomp(file("${path.module}/performance-optimizer.SKILL.md"))
    debugger_skill              = chomp(file("${path.module}/debugger.SKILL.md"))
    migrator_skill              = chomp(file("${path.module}/migrator.SKILL.md"))
    ez_code_index_skill         = chomp(file("${path.module}/ez-code-index.SKILL.md"))
    ez_code_index_py            = chomp(file("${path.module}/ez-code-index.code_index.py"))
  })
}

# The five multi-agent pattern skills, in a body of their own for the same reason every
# family has one: each coder_script.script is a separate execve with its own
# single-argument ceiling. Same ownership rule - seed when absent, refresh on marker
# drift, spare a marker-free copy - and the same two homes.
resource "coder_script" "stack_patterns" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Seed the pattern skills"
  icon         = "/icon/code.svg"
  run_on_start = true

  # Inlined here, not through a local: the size readers credit a body by the
  # path.module names inside its own block.
  script = templatefile("${path.module}/stack-patterns.sh.tftpl", {
    boot_log_lib            = chomp(file("${path.module}/boot-log.lib.sh"))
    builder_verifier_skill  = chomp(file("${path.module}/builder-verifier.SKILL.md"))
    parallel_lanes_skill    = chomp(file("${path.module}/parallel-lanes.SKILL.md"))
    best_of_n_skill         = chomp(file("${path.module}/best-of-n.SKILL.md"))
    council_of_models_skill = chomp(file("${path.module}/council-of-models.SKILL.md"))
    team_of_reviewers_skill = chomp(file("${path.module}/team-of-reviewers.SKILL.md"))
  })
}

# The container's clock, in a body of its own for the reason every family here has one:
# each coder_script.script is a separate execve with its own single-argument ceiling,
# and coder_agent.startup_script is the argument that runs out
# (docs/coder-templates.md#the-one-argument-ceiling). Coder starts every run_on_start
# body in one concurrent errgroup and sets the workspace ready only after all of them
# return, so moving the stage out costs no ordering: the zone still lands before ready.
resource "coder_script" "tz_setup" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Set the workspace timezone from the host"
  icon         = "/icon/code.svg"
  run_on_start = true
  timeout      = 60

  # Inlined here, not through a local: the size readers credit a body by the
  # path.module names inside its own block.
  script = templatefile("${path.module}/tz-setup.sh.tftpl", {
    boot_log_lib = chomp(file("${path.module}/boot-log.lib.sh"))
    tz_probe     = chomp(file("${path.module}/tz.sh"))
  })
}

# The guard family under ~/.grok/hooks/, seeded by its own body for the same ceiling
# reason. Marker-aware like every other seed family, and with the sharpest stake: a
# hook decides what a session may run and what it may write, so a copy that drifted from
# the seed is a silent behaviour change and gets the current text on every start. The
# scripts are written executable, because the runner starts them directly out of the
# manifest. docs/grok-build-and-agents.md#hooks.
resource "coder_script" "stack_hooks" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Seed the guard hooks"
  icon         = "/icon/code.svg"
  run_on_start = true

  # Inlined here, not through a local: the size readers credit a body by the
  # path.module names inside its own block.
  script = templatefile("${path.module}/stack-hooks.sh.tftpl", {
    boot_log_lib               = chomp(file("${path.module}/boot-log.lib.sh"))
    evo_t1_hooks_json          = chomp(file("${path.module}/hooks.evo-t1-hooks.json"))
    secret_guard_sh            = chomp(file("${path.module}/hooks.secret-guard.sh"))
    dangerous_command_guard_sh = chomp(file("${path.module}/hooks.dangerous-command-guard.sh"))
    post_edit_format_sh        = chomp(file("${path.module}/hooks.post-edit-format.sh"))
    selective_test_runner_sh   = chomp(file("${path.module}/hooks.selective-test-runner.sh"))
    deny_patterns_txt          = chomp(file("${path.module}/hooks.deny-patterns.txt"))
  })
}

# The three general-purpose workflows, seeded into the USER tier at ~/.grok/workflows/ by
# its own body for the same ceiling reason. The repo's own .grok/workflows/ is not enough:
# Grok reads project workflows only out of the trusted clone's own tree, so a workspace
# that cloned some other repository never sees them, while $GROK_HOME/workflows is read in
# every folder. Marker-aware like the hooks above and for the same reason - a workflow is a
# program a session invokes by name, so a copy that drifted from the seed is a silent
# behaviour change. docs/grok-build-and-agents.md#the-seeded-workflow-tier.
resource "coder_script" "stack_workflows" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Seed the saved workflows"
  icon         = "/icon/code.svg"
  run_on_start = true

  # Inlined here, not through a local: the size readers credit a body by the
  # path.module names inside its own block.
  script = templatefile("${path.module}/stack-workflows.sh.tftpl", {
    boot_log_lib                = chomp(file("${path.module}/boot-log.lib.sh"))
    debug_fix_workflow          = chomp(file("${path.module}/debug-fix.workflow.js"))
    fleet_verify_workflow       = chomp(file("${path.module}/fleet-verify.workflow.js"))
    implement_reviewed_workflow = chomp(file("${path.module}/implement-reviewed.workflow.js"))
    open_bugs_workflow          = chomp(file("${path.module}/open-bugs.workflow.js"))
  })
}

# In-browser VS Code (Coder's code-server fork) on port 13337. display_apps.vscode
# above is only the desktop helper; the two resources below install the binary
# into the home volume and expose it as a path-based coder_app.
#
# They are an inline fork of registry.coder.com/coder/code-server/coder (its
# ~> 1.0 line). Forked because the module hardcodes /icon/code.svg on its
# script row and its app button and has no icon input, while this stack ships
# its own icon: templates/common/vscode-alt.svg, staged beside main.tf by
# push-template exactly like GROK_BUILD_AGENTS.md and read back through the
# local below. Coder resolves an icon either against its bundled icon set or
# through a full https:/data: URL, and vscode-alt.svg is not bundled, hence
# the data URL. workspace_apps.icon is varchar(256) on Coder v2.39, so the
# SVG has to stay small enough that this URL fits; a larger file fails
# templates push with pq: value too long for type character varying(256).
# Forking also removes a module download from every terraform init: with
# the module the registry answered every template build, and an unpinned
# release there could rewrite this workspace's editor without a commit in
# this repo.
#
# The fork keeps the behaviour this stack actually used and drops the rest:
# reuse the installed copy instead of re-downloading on every start (the
# module's use_cached = true), no extension list, no machine settings, no
# .code-workspace handling. User settings stay out on purpose: anything
# merging into
# ~/.local/share/code-server/User/settings.json on every start would `mv` a
# private copy over the symlink startup.sh.tftpl maintains onto the shared
# volume, and machine-scoped settings could override the shared user file the
# same way. code-server never reads ~/.config/Code.

locals {
  # One private icon, inlined because Coder serves /icon/ only from its
  # bundled set, where no vscode-alt.svg exists. Keep the SVG compact: the
  # resulting data URL has to fit workspace_apps.icon (varchar(256)).
  vscode_alt_icon = "data:image/svg+xml;base64,${filebase64("${path.module}/vscode-alt.svg")}"

  # The code-server release this workspace runs, pinned because the upstream
  # installer otherwise follows `latest` and a release nobody reviewed would
  # reach every new workspace with no commit in this repo. Upstream tags carry
  # a v prefix the installer adds itself, so this is the bare number. Bump it
  # here and in the devcontainer twin (both twins move together; the coder-apps
  # suite fails a drift), then restart the workspaces: the install guard in
  # code-server.sh.tftpl is versioned, so an older copy already on the home
  # volume does not hold the pin. Each bump leaves its predecessor under
  # ~/.local/share/code-server/lib/code-server-<version>/ on that volume.
  code_server_version = "4.151.0"
}

resource "coder_script" "code_server" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "code-server"
  icon         = local.vscode_alt_icon

  script = templatefile("${path.module}/code-server.sh.tftpl", {
    boot_log_lib        = chomp(file("${path.module}/boot-log.lib.sh"))
    editor_folder       = local.editor_folder
    code_server_version = local.code_server_version
  })

  run_on_start = true
}

# Apps are not gated on start_count. coder/preview warns "Unexpanded count
# argument on block coder_app.*" when count is start_count: that value is
# not expanded at workspace-create preview, so the parser assumes 1. Apps
# should also stay on the page while the workspace is stopped. Scripts,
# metadata and the container stay gated.
resource "coder_app" "code_server" {
  agent_id = coder_agent.main.id
  slug     = "code-server"

  # Not just where the file tree starts: VS Code opens every new terminal with
  # cwd = this folder, and the Grok Build and tmux terminal profiles in
  # startup.sh.tftpl key their tmux session name and their `grok --cwd` off
  # that cwd. Move the folder and the editor's terminals and the Grok agent
  # move with it; leave it on /home/coder and they all keep working from the
  # home folder. coder_app in coder/coder 2.18 has no `folder` argument, so
  # the folder rides in the URL as ?folder= and as a CLI argument on the
  # binary (see the script above).

  url          = "http://localhost:13337/?folder=${urlencode(local.editor_folder)}"
  display_name = "VS Code Web"
  icon         = local.vscode_alt_icon

  # No CODER_WILDCARD_ACCESS_URL on this box, so subdomain routing is not
  # available: the editor is proxied on the path-based access URL.
  subdomain = false
  share     = "owner"

  # The agent bar shows this as "VS Code Web" (display_name; the static
  # "VS Code Desktop" helper from display_apps keeps its own label, so the two
  # editor buttons read differently now) and sorts it before GitHub reauth (7)
  # and Install GitHub App (8) (lowest order first; static helper buttons are
  # not reorderable per Coder's resource-ordering docs).
  order   = 5
  open_in = "tab"

  healthcheck {
    url       = "http://localhost:13337/healthz"
    interval  = 5
    threshold = 6
  }
}

# The agent-bar terminal button, replacing the built-in one (which stays off in
# display_apps above because it hardwires to coder_agent.dir = /home/coder).
# coder_app in coder/coder 2.18 has no `folder` argument — terraform validate
# rejects one with `An argument named "folder" is not expected here` — so the
# folder is pinned inside `command` instead: a command-type coder_app opens a
# terminal running that command, and this one lands the shell on the cloned
# repository when there is one, or on /home/coder when there is not. The `cd`
# is best-effort (`2>/dev/null;`): with && a failed clone would leave the only
# terminal button starting a shell in /home/coder and one in a dead folder, and
# a workspace whose clone failed still needs a working terminal to fix it from.
# Verified against `terraform validate` only — the shell-semantics behaviour
# needs one try in a real workspace.
resource "coder_app" "web_terminal" {
  agent_id     = coder_agent.main.id
  slug         = "web-terminal"
  display_name = "Web Terminal"
  icon         = "/icon/terminal.svg"
  command      = "cd ${local.editor_folder} 2>/dev/null; exec /bin/bash -l"
  order        = 6
}

# One-click GitHub connect/reauth on the workspace page: Coder v2.39's
# /external-auth/<id> page (device flow or OAuth, plus a Reauthenticate
# control when the account is already linked). external = true so it
# opens in the user's Coder browser session; the id is var.github_auth_id
# so a custom OAuth app in coder.env still hits the provider the
# templates declare. Stays on the main agent so a failed clone still
# leaves the button on the same bar as the terminal. After reconnecting,
# restart the workspace (or wait for gh_token_refresh) so GH_TOKEN and the
# gh auth store match the new grant. GIT_ASKPASS can mint live without that
# where the helper answers prompts; docs/troubleshooting.md covers the case
# where it stays silent and git ships an empty credential.
# Device-flow login is not the App install: an already-authenticated visit
# to this URL with zero installations prints Coder's empty-installations
# warning. Install GitHub App (order 8) is the clickable path for that.
resource "coder_app" "github_reauth" {
  agent_id     = coder_agent.main.id
  slug         = "github-reauth"
  display_name = "GitHub reauth"
  icon         = "/icon/github.svg"
  external     = true
  open_in      = "slim-window"
  url          = "${data.coder_workspace.me.access_url}/external-auth/${var.github_auth_id}"
  order        = 7
}

# The injected GitHub App's empty-installations page has no Install link
# (no AppInstallURL) and the large Install button also needs
# viewDeploymentConfig. This workspace button is the clickable install
# path for slug `coder`. Hidden when github_auth_id is a custom OAuth
# app (that slug is not coder). count is the template variable, not
# start_count, so workspace-create preview expands it.
resource "coder_app" "github_app_install" {
  count        = var.github_auth_id == "github" ? 1 : 0
  agent_id     = coder_agent.main.id
  slug         = "github-app-install"
  display_name = "Install GitHub App"
  icon         = "/icon/github.svg"
  external     = true
  open_in      = "tab"
  url          = local.coder_github_app_install_url
  order        = 8
}

resource "coder_metadata" "workspace_info" {
  count       = data.coder_workspace.me.start_count
  resource_id = coder_agent.main.id

  item {
    key   = "image"
    value = data.coder_parameter.workspace_image.value
  }

  # Which repository this workspace opened, and on an empty field say so, rather
  # than leaving a blank tile that reads like a failure.
  item {
    key   = "repo"
    value = local.repo_set ? data.coder_parameter.repo_url.value : "none"
  }

  item {
    key   = "litellm"
    value = local.litellm_url
  }

  item {
    key   = "grok default model"
    value = data.coder_parameter.grok_default_model.value
  }

  # Which ~/.grok topology this workspace got: `shared` means it mounts the
  # owner's three state volumes, `private` means it mounts none of them and the
  # whole ~/.grok dies with the workspace. config.toml is per workspace either
  # way, so this line is about the state directories, not the config. Without it
  # the two look identical on the page.
  item {
    key   = "grok profile"
    value = data.coder_parameter.grok_profile_mode.value
  }

  # The two themes, side by side with the rest of the per-workspace look. Each is
  # this workspace's own: the page is the only place to read what a workspace was
  # started with, since neither lands anywhere the console can already show.
  item {
    key   = "grok theme"
    value = data.coder_parameter.grok_theme.value
  }

  item {
    key   = "editor theme"
    value = data.coder_parameter.vscode_color_theme.value
  }

  # The approval mode is this workspace's own answer as well, and it is the one
  # here that decides whether the agent asks before it runs a command, so the
  # page is where to read it rather than infer it from behaviour.
  item {
    key   = "grok approval mode"
    value = data.coder_parameter.grok_permission_mode.value
  }

  # Which topology this workspace actually got. Without it the only way to tell
  # is running `docker version` inside the workspace and reading the failure.
  item {
    key   = "docker-in-docker"
    value = local.dind_enabled ? "on (${local.dind_host})" : "off"
  }

  item {
    key       = "litellm key"
    value     = var.litellm_key
    sensitive = true
  }

  # Same redaction stance as the two items above, for the same reason: this says
  # only whether a credential exists, never what it is, and `sensitive` keeps even
  # that "set"/"none" answer masked in the UI. There is nothing more to show —
  # the token never reaches the rendered config.toml, only its name does.
  item {
    key       = "github token"
    value     = data.coder_external_auth.github.access_token != "" ? "set" : "none"
    sensitive = true
  }
}

resource "docker_volume" "home" {
  name = "coder-${data.coder_workspace.me.id}-home"

  # Protect the volume from being deleted due to changes in attributes.
  lifecycle {
    ignore_changes = all
  }

  # Add labels in Docker to keep track of orphan resources.
  labels {
    label = "coder.owner"
    value = data.coder_workspace_owner.me.name
  }

  labels {
    label = "coder.owner_id"
    value = data.coder_workspace_owner.me.id
  }

  labels {
    label = "coder.workspace_id"
    value = data.coder_workspace.me.id
  }

  labels {
    label = "coder.workspace_name"
    value = lower(data.coder_workspace.me.name)
  }
}

# DinD topology, all count-gated so a workspace that leaves the toggle off
# provisions exactly what it provisioned before this feature existed.
locals {
  # Only the exact string "true" enables it. Erring towards disabled is
  # deliberate: what the gate protects is a privileged container.
  dind_enabled = data.coder_parameter.dind.value == "true"

  dind_image = "docker:29.10.2-dind"
  dind_alias = "dind"
  dind_host  = "tcp://${local.dind_alias}:2375"
  # Same shape as docker_volume.home's name: coder- prefix plus the workspace id.
  dind_network = "coder-${data.coder_workspace.me.id}-dind"
  # Separate from the network name so `docker volume ls` reads unambiguously.
  dind_store   = "coder-${data.coder_workspace.me.id}-dind-lib"
  dind_sidecar = "coder-${data.coder_workspace.me.id}-dind-sidecar"
  # Public resolvers Docker's embedded DNS forwards to for names it does
  # not know. The container resolv.conf still names 127.0.0.11, so
  # network aliases (`dind`) and extra_hosts (`host.docker.internal`)
  # keep working. Host MagicDNS-only resolv.conf is what made terraform
  # init inside coder SERVFAIL registry.terraform.io, and the same
  # lookup fails github.com from a workspace. Do not list MagicDNS here.
  container_dns = ["1.1.1.1", "8.8.8.8"]
}

# Inspects the local image store and never pulls, which is what this stack wants
# (see scripts/build-dev-image.sh: a registry pull at workspace-create time is
# untestable on a LAN box with no internet). Chosen over the docker_image
# resource with keep_locally, which pulls on a miss *mid-apply* and would leave
# a half-built workspace behind; this fails at plan time, before anything is
# created, with "did not find docker image 'docker:29.10.2-dind'". Counter that
# with: docker pull docker:29.10.2-dind
data "docker_image" "dind" {
  count = local.dind_enabled ? 1 : 0
  name  = local.dind_image
}

# Per-workspace, not shared: two workspaces on one network could reach each
# other's daemon and therefore each other's builds.
#
# `internal` stays false (the provider default). An internal network gets no
# gateway route, so the host-gateway entry on the workspace container below
# would resolve but not answer — verified from a workspace-style container on a
# plain bridge network, where host.docker.internal resolves to the bridge
# gateway and the Coder server's plain listener on 3002 accepts the connection.
# Making this internal would strand the agent and the workspace would never
# become ready.
resource "docker_network" "dind" {
  count  = local.dind_enabled ? 1 : 0
  name   = local.dind_network
  driver = "bridge"

  labels {
    label = "coder.owner"
    value = data.coder_workspace_owner.me.name
  }

  labels {
    label = "coder.owner_id"
    value = data.coder_workspace_owner.me.id
  }

  labels {
    label = "coder.workspace_id"
    value = data.coder_workspace.me.id
  }

  labels {
    label = "coder.workspace_name"
    value = lower(data.coder_workspace.me.name)
  }
}

# The inner daemon's image store. Without this every workspace start re-pulls
# every image the builds used, which defeats the point on a slow link.
# Not gated on start_count, so it survives a stop and is reused by the next
# start; it is torn down only when the workspace is deleted or rebuilt with
# DinD off.
resource "docker_volume" "dind_store" {
  count = local.dind_enabled ? 1 : 0
  name  = local.dind_store

  # Same protection as docker_volume.home: a rebuild must never lose the store.
  lifecycle {
    ignore_changes = all
  }

  labels {
    label = "coder.owner"
    value = data.coder_workspace_owner.me.name
  }

  labels {
    label = "coder.owner_id"
    value = data.coder_workspace_owner.me.id
  }

  labels {
    label = "coder.workspace_id"
    value = data.coder_workspace.me.id
  }

  labels {
    label = "coder.workspace_name"
    value = lower(data.coder_workspace.me.name)
  }
}

# Privileged by necessity: the inner daemon needs mount, cgroup and network
# namespace control (it came up as storage-driver=overlayfs on cgroupv2=2 here).
# Gated on start_count as well as the toggle, exactly like the workspace
# container, so a stopped workspace leaves no privileged daemon running.
resource "docker_container" "dind" {
  count = local.dind_enabled ? data.coder_workspace.me.start_count : 0
  name  = local.dind_sidecar
  # The data source's id, not the tag: create_docker_container pulls whenever a
  # tag is not already resolvable, so passing the sha256 id is what keeps the
  # "never pulls" promise of the data source all the way through apply.
  image      = data.docker_image.dind[0].id
  privileged = true

  # A private cgroup namespace keeps the inner daemon's view of /sys/fs/cgroup
  # consistent with what it sees as its own cgroup; host would let it read the
  # whole host hierarchy.
  cgroupns_mode = "private"
  restart       = "unless-stopped"

  # Must be the EMPTY value, not a size: DOCKER_TLS_CERTDIR="" is what makes the
  # entrypoint skip TLS and serve plain tcp://0.0.0.0:2375. DOCKER_TLS_CERTSIZE=0
  # does not do this — the daemon then listens on 2376 with TLS only and the
  # client fails with "Cannot connect to the Docker daemon at tcp://dind:2375".
  # Docker logs a deprecation warning about unauthenticated TCP; that is
  # acceptable because 2375 is reachable only from this workspace's network.
  env = ["DOCKER_TLS_CERTDIR="]

  # The provider takes MBs here despite the Docker API taking bytes: 1024
  # lands as HostConfig.ShmSize = 1073741824 (1 GiB), which inner builds want.
  shm_size = 1024

  volumes {
    container_path = "/var/lib/docker"
    volume_name    = docker_volume.dind_store[0].name
    read_only      = false
  }

  # The alias, not the image's own "docker" hostname: Docker's embedded DNS
  # answers for network aliases and container names, so linking by hostname
  # failed here with "lookup docker on 127.0.0.11:53: server misbehaving".
  networks_advanced {
    name    = docker_network.dind[0].name
    aliases = [local.dind_alias]
  }

  dns = local.container_dns

  healthcheck {
    test         = ["CMD-SHELL", "docker version >/dev/null 2>&1 || exit 1"]
    interval     = "15s"
    timeout      = "5s"
    start_period = "10s"
    retries      = 5
  }

  labels {
    label = "coder.owner"
    value = data.coder_workspace_owner.me.name
  }

  labels {
    label = "coder.owner_id"
    value = data.coder_workspace_owner.me.id
  }

  labels {
    label = "coder.workspace_id"
    value = data.coder_workspace.me.id
  }

  labels {
    label = "coder.workspace_name"
    value = lower(data.coder_workspace.me.name)
  }
}

# Three parts of the Grok Build profile per *user*, mounted into every workspace
# that user owns, instead of one ~/.grok per workspace that dies on a rebuild -
# but only in `shared` mode: the grok_profile_mode parameter above decides.
# `private` gives that workspace no owner-volume mount at all, and its whole
# ~/.grok is then a plain folder on its own home volume, which dies with it.
#
# `shared` shares state, not configuration. Notes, memory and sessions are work
# product a person wants visible from whichever workspace they are in, so they
# ride one per-owner volume each. config.toml is the opposite: it is rendered
# per workspace from the template, and a workspace that rewrites it must not
# rewrite its siblings'. So ~/.grok itself is deliberately NOT mounted, and the
# file lands on this workspace's own home volume.
#
# None of these volumes is declared as a docker_volume resource. A declared
# volume would be one resource per workspace, which is the opposite of sharing,
# and a workspace stop would then have to unmount a volume another of the same
# user's workspaces still holds open ("volume is in use"). Referencing them by
# plain string name means Docker creates each on the first container start that
# names it and reuses it afterwards.
locals {
  # Anything but "shared" - "private" included - means no extra volumes entry at
  # all, so the container spec is byte-identical to what it was before the
  # profile volume existed. lower() + trimspace() so a form value typed as
  # "Shared " still reads as shared instead of silently provisioning private.
  grok_profile_shared = lower(trimspace(data.coder_parameter.grok_profile_mode.value)) == "shared"
  # Keyed by owner id, not by workspace id: that is the whole privacy boundary.
  # One volume per concern rather than one over all of ~/.grok, so a workspace
  # that overwrites its own config.toml cannot reach another workspace's.
  grok_notes_volume    = "grok-notes-${data.coder_workspace_owner.me.id}"
  grok_memory_volume   = "grok-memory-${data.coder_workspace_owner.me.id}"
  grok_sessions_volume = "grok-sessions-${data.coder_workspace_owner.me.id}"
  # The name of the mount this template used to put over all of ~/.grok. It is
  # no longer mounted read-write: it is the one-time source the notes hoist
  # reads (see notes_hoist_legacy in templates/common/notes-setup.sh), mounted
  # read-only at /home/coder/.grok-legacy. Existing owners therefore keep their
  # notes, memory and sessions across the upgrade instead of finding an empty
  # directory. A later `chore:` drops this name and the legacy mount with it,
  # once no workspace in the field still has state only in the old volume.
  grok_profile_volume = "grok-profile-${data.coder_workspace_owner.me.id}"
  # Editor settings, same sharing rule and the same reason this is not a
  # docker_volume resource: one volume per owner, created on first use, and a
  # workspace stop must not try to unmount a volume another workspace holds.
  # Not gated on grok_profile_mode — these are editor preferences, not the CLI
  # profile, and every workspace this owner has is supposed to share them.
  vscode_settings_volume = "vscode-settings-${data.coder_workspace_owner.me.id}"
}

resource "docker_container" "workspace" {
  count = data.coder_workspace.me.start_count

  # The dropdown decides the image; var.image only seeds its default, so the
  # rendered container always matches what the create form showed.
  image    = data.coder_parameter.workspace_image.value
  name     = "coder-${data.coder_workspace_owner.me.name}-${lower(data.coder_workspace.me.name)}"
  hostname = data.coder_workspace.me.name
  # Docker's own default is "no", and the sidecar below already says otherwise, so a
  # daemon or host restart used to leave the sidecars running and this container sitting
  # Exited (255) until a person started it by hand. unless-stopped is the same policy the
  # sidecar carries: it restarts the workspace with the daemon, and a workspace the
  # operator stopped stays stopped - coder's own stop reaches count = 0 and destroys the
  # container, which no restart policy can resurrect.
  restart = "unless-stopped"

  # The provider takes MiB here and multiplies by 1024 * 1024 on its way to the
  # Docker API, so GiB to MiB is * 1024: the default 32 lands as
  # HostConfig.Memory = 34359738368 (32 GiB), the container's cgroup v2
  # memory.max. The cap is a ceiling, not a reservation: a workspace below it
  # shares RAM freely with every other workspace and the host's services, and
  # one that crosses it is OOM-killed.
  #
  # The reservation lands the same way as cgroup v2 memory.low: 8 would land as
  # HostConfig.MemoryReservation = 8589934592 (8 GiB). Under reclaim pressure
  # the unreserved containers give their pages up first, so this is
  # best-effort protection, not a guarantee - Docker cannot reach memory.min.
  # The min() keeps the reservation strictly under the cap, because memory.low
  # at or above memory.max is contradictory; 0, the default, dedicates nothing.
  memory             = tonumber(data.coder_parameter.workspace_memory_gib.value) * 1024
  memory_reservation = min(tonumber(data.coder_parameter.workspace_memory_reservation_gib.value), tonumber(data.coder_parameter.workspace_memory_gib.value) - 1) * 1024

  # Two rewrites, both load-bearing, on the provider-rendered init script:
  # the inner one points a loopback access URL at the Docker host gateway, and
  # the outer one swaps a public access URL (CODER_ACCESS_URL behind Traefik
  # and Authelia) for the plain listener on that gateway. Without the second,
  # agents hairpin through Cloudflare and Authelia, which rejects their
  # token-only requests; the Coder server has no agent-facing URL setting, so
  # this is the only seam. Skipped when var.coder_agent_url is empty.
  entrypoint = ["sh", "-c", var.coder_agent_url == "" ? replace(coder_agent.main.init_script, "/localhost|127\\.0\\.0\\.1/", "host.docker.internal") : replace(replace(coder_agent.main.init_script, "/localhost|127\\.0\\.0\\.1/", "host.docker.internal"), data.coder_workspace.me.access_url, var.coder_agent_url)]

  env = [
    "CODER_AGENT_TOKEN=${coder_agent.main.token}",
  ]

  host {
    host = "host.docker.internal"
    ip   = "host-gateway"
  }

  dns = local.container_dns

  volumes {
    container_path = "/home/coder"
    volume_name    = docker_volume.home.name
    read_only      = false
  }

  # Nested inside the mount above, not instead of it: Docker resolves the
  # /home/coder volume first and then covers each path below with its own volume,
  # so the three state directories are shared live by every workspace that user
  # owns while everything else under .grok - config.toml above all - stays on
  # this workspace's own home volume. Only in `shared` mode; in `private` mode
  # .grok is entirely a plain folder on the home volume. Gated on
  # local.grok_profile_shared because an empty for_each emits no volumes entry at
  # all - with the mode off the planned container is exactly the pre-profile shape.
  #
  # The fourth entry is the upgrade path, not a live mount: the volume that used
  # to cover all of .grok comes back read-only at .grok-legacy so the boot's
  # one-time hoist can read what an owner already had. A read-only mount cannot
  # write back, so the hoist copies out and never in. A later `chore:` deletes
  # this entry once no workspace in the field holds state only in that volume.
  dynamic "volumes" {
    for_each = local.grok_profile_shared ? [
      { path = "/home/coder/.grok/notes", name = local.grok_notes_volume, ro = false },
      { path = "/home/coder/.grok/memory", name = local.grok_memory_volume, ro = false },
      { path = "/home/coder/.grok/sessions", name = local.grok_sessions_volume, ro = false },
      { path = "/home/coder/.grok-legacy", name = local.grok_profile_volume, ro = true },
    ] : []
    content {
      container_path = volumes.value.path
      volume_name    = volumes.value.name
      read_only      = volumes.value.ro
    }
  }

  # Nested the same way as the .grok paths above: the home volume is mounted
  # first, then this covers /home/coder/.shared/vscode with the owner's one
  # settings volume. It is now the shared OVERLAY, not the file the editor
  # opens: startup.sh.tftpl seeds it once, then renders code-server's User
  # settings.json as a real per-workspace file and layers this overlay on top of
  # that render, so an API key entered in any workspace - or from the host, by
  # mounting vscode-settings-<owner-id> - reaches every workspace, while a
  # per-workspace setting stays in the workspace that set it. Read-write on
  # purpose, because that is where the editor writes operator-entered keys.
  volumes {
    container_path = "/home/coder/.shared/vscode"
    volume_name    = local.vscode_settings_volume
    read_only      = false
  }

  # A secondary, long-term archive of every workspace's Grok sessions, one host-wide
  # volume that all of this daemon's workspaces mount together. Like the per-owner
  # volumes above it is a plain string name rather than a docker_volume resource, so
  # Docker creates it on the first container start that names it and reuses it
  # afterwards. startup.sh.tftpl mirrors ~/.grok/sessions into it in the background,
  # under a per-workspace path. Nothing reads it back: the Grok CLI, the agent rulebook,
  # and Coder's session management all stay pointed at ~/.grok/sessions, and the hooks
  # deny list refuses any agent command that names this path. It sits outside ~/.grok
  # on purpose, so the live session tree the CLI owns is untouched by its existence.
  volumes {
    container_path = "/var/lib/grok-session-archive"
    volume_name    = "grok-session-archive"
    read_only      = false
  }

  # The read-only Grafana credential the coding agents query the observability
  # stack with. //scripts:grafana-agent-token mints it on the stack host at
  # /var/lib/evo-t1-observability/grafana-query-token, and this bind is the only
  # way a workspace container can read it: the token is a host file, so no named
  # volume would carry it, and the mint's own --owner coder is what makes the 0600
  # file readable by this container's user. Read-only both ways on purpose - the
  # workspace consumes the credential and never rotates it, which stays the
  # operator's act on the host. A host that never ran the mint gets an empty
  # root-owned directory here, and //scripts:observability-query answers with its
  # own "no token" line rather than a 401, so the absence is legible.
  volumes {
    container_path = "/var/lib/evo-t1-observability"
    host_path      = "/var/lib/evo-t1-observability"
    read_only      = true
  }

  # Only the sidecar reference matters: it makes Terraform attach the daemon to
  # the network before starting the workspace, so `dind` already resolves in the
  # embedded DNS the moment someone types a docker command. The reference is to
  # a count-gated resource, so it is an empty list — and a no-op — when DinD is
  # off. The daemon's own health is reported by its healthcheck instead of
  # gating startup; nothing in startup.sh.tftpl talks to Docker.
  depends_on = [docker_container.dind]

  # Left empty when DinD is off, which leaves network_mode = "bridge" (the
  # provider default) as the only attachment — i.e. today's behaviour, and a
  # byte-identical plan. Once a networks_advanced block appears the provider
  # stops letting network_mode alone do the attaching, so bridge has to be
  # listed explicitly next to the DinD network rather than assumed. Verified
  # against the host daemon: bridge + a second network both attach, and the
  # host-gateway entry above still lands in /etc/hosts.
  dynamic "networks_advanced" {
    for_each = local.dind_enabled ? [1] : []
    content {
      name = "bridge"
    }
  }

  dynamic "networks_advanced" {
    for_each = local.dind_enabled ? [1] : []
    content {
      name = docker_network.dind[0].name
    }
  }

  # Add labels in Docker to keep track of orphan resources.
  labels {
    label = "coder.owner"
    value = data.coder_workspace_owner.me.name
  }

  labels {
    label = "coder.owner_id"
    value = data.coder_workspace_owner.me.id
  }

  labels {
    label = "coder.workspace_id"
    value = data.coder_workspace.me.id
  }

  labels {
    label = "coder.workspace_name"
    value = data.coder_workspace.me.name
  }
}
