terraform {
  required_providers {
    # Pinned to what .terraform.lock.hcl records, so a provider release cannot
    # break a rebuild. The coder provider 2.x requires a Coder server >= 2.18
    # (this stack runs v2.39.7); coder_devcontainer itself needs >= 2.21.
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

# The create form asks two questions: which repository to open, and whether to
# build that repository's dev container. The repo, not this repo, decides the
# toolchain — its .devcontainer/devcontainer.json (and the Dockerfile or image
# that file names) is built and started by the Coder agent through
# @devcontainers/cli, which is what the question below decides.
data "coder_parameter" "repo_url" {
  name         = "repo_url"
  display_name = "Git repository"
  description  = "Clone URL of the repository to open. With the dev-container toggle below on it must contain .devcontainer/devcontainer.json, otherwise the build fails and the workspace comes up without an editor; with the toggle off any repository works and the editor opens the clone directly. The clone runs as the workspace user and consults whatever HTTPS credential it finds (a credential helper, ~/.git-credentials, or the external-auth account connected in Coder — which must also GRANT the repo, or the fetch is refused). Everything the repo builds runs on this workspace's privileged docker:29.10.2-dind sidecar, so a Dockerfile in the repo is root-equivalent on the stack host: only point this at repositories you trust."
  type         = "string"
  form_type    = "input"
  # Mutable: switching repository is a re-clone plus a devcontainer build, not a
  # different topology, so it does not cost a rebuild the way templates/workspace's DinD
  # toggle does.
  mutable = true
  default = var.repo_url
  order   = 1
}

# The opt-in escape hatch for the service-and-the-library-it-uses case: extra
# repositories cloned into sibling folders BESIDE the primary clone, inside the
# same devcontainer bind, so neither the build context nor the folder the editor
# opens on moves. Empty by default — one repository per workspace is the default
# this stack wants — and the list arrives comma- or newline-separated, which is
# why the startup script splits on both.
data "coder_parameter" "additional_repos" {
  name         = "additional_repos"
  display_name = "Git repositories (additional)"
  description  = "Optional repositories to clone BESIDE the one named above, one URL per line or comma-separated. Each lands in its own folder next to the primary clone inside the same bind mount and is cloned once — a folder that already holds a .git is skipped on later starts, never pulled on. No credential is consulted for them that the primary clone would not have gotten. Leave it empty for the single-repository workspace, which is the common case."
  type         = "string"
  form_type    = "textarea"
  mutable      = true
  default      = ""
  order        = 3
}

# The second question: whether to attempt the devcontainer build at all. Without
# it there was no answer for a repository that ships no devcontainer.json — the
# build fails, and because code-server hangs off the dev-container sub-agent,
# such a workspace got no editor and no terminal profile at all.
data "coder_parameter" "use_devcontainer" {
  name         = "use_devcontainer"
  display_name = "Build repo's dev container"
  description  = "Build the repository's own .devcontainer/devcontainer.json on the DinD sidecar and run code-server inside the result. That file is mandatory for this to work: without it the build fails and no dev container, hence no editor, ever appears. Choose No for a repository without one and the editor and Grok run on the plain workspace container instead."
  type         = "bool"
  # Same reason templates/workspace gives for its dind toggle: "radio" is only legal for a
  # bool once options exist, and the options are what put wording on each choice
  # (a switch would render a bare on/off toggle with no description).
  form_type = "radio"
  # Off means the dev container never exists, which is a different topology, not
  # an edit — one container instead of two, and the editor on the other side of
  # that line. Fixed at create time for the same reason templates/workspace rebuilds.
  mutable = false
  default = "true"
  order   = 2

  # Values must stay the literal strings "true"/"false": .value is always a
  # string, and the preset below has to set the same value to match.
  option {
    name        = "Yes"
    value       = "true"
    description = "Build the dev container from the repository's own devcontainer.json and run code-server inside it. Requires the repository to contain that file, otherwise the build fails and the editor never appears — for repositories without one, choose No."
  }

  option {
    name        = "No"
    value       = "false"
    description = "Skip the build: code-server and Grok run on the plain workspace container, opened on the cloned folder."
  }
}

# The two Grok-config knobs, per workspace. Both exist because the stack-wide
# answer used to be the only answer: the ~/.grok mount was all-or-nothing for
# every workspace a user owns, and the model alias was frozen in the template.
# Neither is a topology question, so unlike the toggle above these two cost a
# rebuild for a different reason — see each block below.

# Which ~/.grok this workspace gets. Immutable for the same reason the dev-container
# toggle is: in one mode the nested mount exists and in the other it does not, so
# an in-place edit would change the container's mount topology under a running
# agent. The default comes from the template variable, so an operator can flip the
# whole stack with `--var grok_profile_mode` on a push.
data "coder_parameter" "grok_profile_mode" {
  name         = "grok_profile_mode"
  display_name = "Grok profile"
  description  = "Which parts of this workspace's ~/.grok are shared with the owner's other workspaces. Shared = notes, memory and sessions ride one per-user volume each, so they survive a rebuild and are the same in every workspace this owner owns, while config.toml stays a per-workspace file rendered from the template (a hand edit to it lasts until this workspace restarts, and touches no other workspace). Private = no per-user volume at all, so the notes, the memory and the sessions are this workspace's alone and die with it. Changing this needs a rebuild: the nested mounts either exist or they do not."
  type         = "string"
  # "dropdown", not a text field, because only these two spellings mean anything;
  # anything else reads as private, which is the safe half of the mistake (it
  # leaks nothing, it just costs sharing).
  form_type = "dropdown"
  mutable   = false
  default   = var.grok_profile_mode
  order     = 4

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

# The model alias, which the create form could not express before (it was a
# stack-wide variable, and a per-workspace one only made sense once the profile
# could be private). It differs observably per workspace now that config.toml is
# rendered onto the workspace's own home volume; before, a shared profile volume
# meant one file served all of the owner's workspaces and whoever started last
# re-rendered it for everyone. The options are the aliases grok-config.toml.tftpl declares, and
# local.model_options below keeps the provider's default-must-be-an-option rule
# true for a custom `--var grok_default_model`.
data "coder_parameter" "grok_default_model" {
  name         = "grok_default_model"
  display_name = "Grok default model"
  description  = "The model alias new Grok Build sessions in this workspace start on. Written into the rendered ~/.grok/config.toml as [models] default, and into the workspace environment as GROK_DEFAULT_MODEL. The Spark vLLM, turbo vLLM, and EVO-X2 llama.cpp aliases all return a real tool_calls array on their own runtime (measured per box); the Arc aliases answer tool calls as plain text, so they suit chat and summarisation."
  type         = "string"
  form_type    = "dropdown"
  # Fixed at create time for the same reason as the profile mode: the file that
  # carries the alias is rewritten on every start, so this dropdown is the only
  # honest seam, and a silent model swap under a running workspace is not worth it.
  mutable = false
  default = var.grok_default_model
  order   = 5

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
# already holds a shell in that container, so nothing is gained by restricting it.
data "coder_parameter" "grok_config_extra" {
  name         = "grok_config_extra"
  display_name = "Grok config extras"
  description  = "Free-form TOML appended verbatim to the rendered ~/.grok/config.toml, under its own comment header. Use it for per-workspace keys the managed block does not set — an extra [mcp_servers.*] entry, a permission deny list, a different subagent cap. This trusts whoever fills it in, exactly like the Git repository field above: this workspace's owner already holds a shell in that container. Leave it empty unless needed; empty renders nothing at all."
  type         = "string"
  # Mutable because it writes one text file, not topology: no rebuild has to
  # happen to take a key back out again, and a restart re-renders the whole file.
  form_type = "textarea"
  mutable   = true
  default   = ""
  order     = 6
}

# Both themes are per workspace, which is the point of rendering config.toml onto
# the workspace's own home volume: two workspaces can now disagree about the one
# setting a person changes on a whim. Mutable because each writes one text file
# and nothing about topology, so a restart re-renders it with no rebuild. Same
# pair as templates/workspace's, so the two templates offer the same form.
data "coder_parameter" "grok_theme" {
  name         = "grok_theme"
  display_name = "Grok theme"
  description  = "The Grok Build CLI colour theme for this workspace, written into the rendered ~/.grok/config.toml as [ui] theme. Free-form: any theme name the CLI accepts, or 'auto' to follow the terminal and render the light and dark pair below. Applies on the next start, and it is this workspace's own setting - the owner's other workspaces keep theirs."
  type         = "string"
  form_type    = "textarea"
  mutable      = true
  default      = var.grok_theme
  order        = 7
}

# The approval mode becomes a create-form field so it stops being a per-user call
# made in the terminal after the first prompt: the render writes [ui]
# permission_mode on every start, so the stack ships the default and a person
# disagrees per workspace. Mutable because it writes one text file and nothing
# about topology, so a restart re-renders it with no rebuild.
data "coder_parameter" "grok_permission_mode" {
  name         = "grok_permission_mode"
  display_name = "Grok approval mode"
  description  = "How much this workspace's Grok Build sessions stop and ask before they act, written into the rendered ~/.grok/config.toml as [ui] permission_mode. The stack ships always-approve so an unattended agent is not blocked on a question nobody is watching; the three prompting modes are here for a workspace you sit with. Applies on the next start, and it is this workspace's own setting - the owner's other workspaces keep theirs."
  type         = "string"
  # "dropdown", not a text field: these are the four values the [ui]
  # permission_mode key documents, the seed refuses anything else, and a typo
  # here would render a mode nothing recognises. The CLI's own --permission-mode
  # flag spells more modes than these four; one of those belongs in the
  # operator's [ui] block by hand, and the boot says so when the carry-over
  # drops it, since the render owns the key either way.
  form_type = "dropdown"
  mutable   = true
  default   = var.grok_permission_mode
  order     = 10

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
  order        = 8
}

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

# One preset per answer to the second question, so the default repository never
# has to be typed and the no-devcontainer path is one click too. Keys are
# parameter *names* (display_name is UI-only and would be ignored); an unset key
# keeps the parameter's own default, which is why only plain_clone names the
# toggle — the three parameters above are deliberately not pinned here, so a
# preset never silently picks a Grok profile or a model for the person clicking it.
data "coder_workspace_preset" "devcontainer_default" {
  name        = "Devcontainer default"
  description = "Build the dev container of the repository you name, on the DinD sidecar. No repository is preselected."
  default     = true

  parameters = {
    (data.coder_parameter.use_devcontainer.name) = "true"
  }
}

# The same repository, for a repository that brings no devcontainer.json of its
# own (and for anyone who wants the editor on the plain container regardless).
data "coder_workspace_preset" "plain_clone" {
  name        = "Plain clone"
  description = "Open the editor on the repository you name in the plain container; no dev container build. No repository is preselected."
  default     = false

  parameters = {
    (data.coder_parameter.use_devcontainer.name) = "false"
  }
}

# Sibling of plain_clone, for the case where the repository does not exist yet.
# The scaffold is not vendored in this stack: scripts/new-repo.sh clones it from its
# own repository at run time, so the stack riding along as an additional repo is all
# the workspace needs to render a new project. use_devcontainer stays true because a
# new project is exactly when its own .devcontainer/ should be built, not skipped.
data "coder_workspace_preset" "new_project" {
  name        = "New project (scaffold ready)"
  description = "Dev container plus this stack, so the scaffold CLI can render a new repo from ezrepo."

  parameters = {
    (data.coder_parameter.additional_repos.name) = var.stack_repo_url
    (data.coder_parameter.use_devcontainer.name) = "true"
  }
}

# The create form's model dropdown needs one option per alias, and the provider
# rejects a parameter whose default is not among its options. Same rule and same
# trick as templates/workspace's image_options: a custom `--var grok_default_model=<key>`
# becomes an option of its own instead of being dropped, which would otherwise
# either fail the plan or leave the form showing `agent` while the build used
# something else. The descriptions are the ones the [model.*] blocks in
# grok-config.toml.tftpl carry, so the form says what the config says.
locals {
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
      description = "Fast Arc fallback; completion-style on this runtime (no tool_calls)"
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

  # local.litellm_url is the proxy the create-form choice picks; the default keeps today's URL.
  front_door_urls = {
    "litellm"        = var.litellm_url
    "switchyard"     = var.switchyard_url
    "switchyard-api" = var.switchyard_api_url
  }
  litellm_url = local.front_door_urls[data.coder_parameter.model_front_door.value]
}

locals {
  # THE load-bearing trick of this template. The devcontainer CLI always
  # bind-mounts the workspace folder into the dev container it creates, and a
  # bind mount's source is resolved by the daemon that runs the container — here
  # that is the DinD sidecar, not the daemon that runs the workspace. So the
  # clone must live at a path that exists *inside the sidecar* too, at the exact
  # same path, or the build fails with "bind source path does not exist".
  # A host_path bind of one directory into both containers is what achieves
  # that; named volumes cannot, because a volume is a daemon-local object and
  # does not cross from the workspace's daemon to the sidecar's.
  dc_host_dir = "/srv/coder-devcontainers/${data.coder_workspace.me.id}"

  # Folder name the clone lands in. Derived here for coder_devcontainer's
  # workspace_folder and re-derived in shell by startup.sh.tftpl, which is the
  # one that actually runs git — the two derivations must agree or the agent
  # looks for a devcontainer.json in a folder that was never cloned. Both do:
  # split on "/", drop empty segments (so a trailing slash is harmless), take
  # the last one, drop a trailing ".git", and map every character outside
  # [A-Za-z0-9._-] to "-" (which also keeps "../" out of a root-owned bind).
  repo_leaf = element(concat([""], compact(split("/", trimspace(data.coder_parameter.repo_url.value)))), -1)
  repo_stripped = replace(
    replace(local.repo_leaf, "\\.git$", ""),
    "[^A-Za-z0-9._-]", "-",
  )
  repo_folder = can(regex("^[A-Za-z0-9]", local.repo_stripped)) ? local.repo_stripped : "repo"

  # Where the clone lives as a path OUTSIDE the dev container: the host bind
  # directory plus the derived folder name. This is how the devcontainer CLI
  # and the Docker daemons name the folder — coder_devcontainer.workspace_folder
  # reads the clone's .devcontainer/devcontainer.json from this path, the bind
  # source a daemon has to resolve is this path, and the Web Terminal button's
  # `cd` lands here, because that terminal runs on the workspace container
  # where the /srv bind makes it real in both toggle modes.
  project_folder = "${local.dc_host_dir}/${local.repo_folder}"

  # True when the create form named a repository at all. With no URL nothing
  # is cloned anywhere (the startup script's clone chain stays out on an empty
  # URL), so the editor and the terminals stay on the home folder — the rule
  # templates/workspace spells out for its twin parameter ("an empty field
  # clones nothing and keeps every folder below on /home/coder").
  repo_set = trimspace(data.coder_parameter.repo_url.value) != ""

  # The folder the code-server window opens on, spelled for the environment
  # that hosts code-server. A ?folder= that resolves to nothing is VS Code's
  # "Workspace does not exist. Please select another workspace to open."
  # dialog, which is what one host-side path for both modes caused. The
  # inlined fork also passes this as a positional CLI argument with
  # --ignore-last-opened, because path-based apps often drop the query
  # before the browser sees it.
  # dev-container mode runs code-server inside the dev container (the module
  # takes the dev-container sub-agent as its agent), where the devcontainer
  # CLI bind-mounts the clone at /workspaces/<repo-name> and gives the
  # sub-agent that same path as its working dir — the default mount target; a
  # repo that pins its own workspaceMount to another target is the case this
  # default misses, and only that file could say where the clone lands.
  # Plain mode runs code-server on the workspace container, where the /srv
  # bind carries the clone at project_folder (line above) and that path is
  # real. With no repository named, nothing was cloned anywhere and the
  # window opens on /home/coder.
  editor_folder = local.repo_set ? (local.use_dc ? "/workspaces/${local.repo_folder}" : local.project_folder) : "/home/coder"

  # Only the exact string "true" builds a dev container, per templates/workspace's
  # dind_enabled rule: a stray or misspelled value errs towards the cheaper
  # topology. The plain_clone preset below is what hands in "false".
  use_dc = data.coder_parameter.use_devcontainer.value == "true"

  # The VS Code settings seed. startup.sh.tftpl copies it onto the per-owner
  # shared volume the first time that file is absent, then points code-server's
  # User settings at it. Plain mode does not hand this map to the code-server
  # module: its merge replaces that symlink on every start. Dev-container mode
  # still does, because that container never mounts the shared volume. The
  # LiteLLM key is not in the seed — the script adds it from the agent
  # environment at seed time, and the module map below adds it only for the
  # dev-container editor — so a template render of the file never contains the
  # key. code-server never reads ~/.config/Code.
  vscode_settings = templatefile("${path.module}/settings.json.tftpl", {
    litellm_url        = local.litellm_url
    vscode_color_theme = data.coder_parameter.vscode_color_theme.value
  })
  # Key added only when one was supplied, so an empty variable does not write
  # a blank secret into the dev-container editor. The conditional stays on
  # strings so the two branches have one type, then a single jsondecode.
  # Plain mode never uses this map; the startup script fills the shared file
  # from the environment.
  vscode_module_settings = jsondecode(var.litellm_key == "" ? local.vscode_settings : jsonencode(merge(jsondecode(local.vscode_settings), {
    "cline.apiKey"     = var.litellm_key
    "roo.openaiApiKey" = var.litellm_key
  })))

  # DinD topology. Same shape as templates/workspace's opt-in version, minus the toggle:
  # the daemon is always on here, because a devcontainer workspace is useless
  # without one and a plain-mode workspace still wants a daemon its own `docker`
  # commands and the devcontainer CLI can reach.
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

resource "coder_agent" "main" {
  arch = data.coder_provisioner.me.arch
  os   = "linux"

  # Without this a failed container hangs the workspace until the provider
  # default; a wrong image tag or a broken init script is otherwise invisible.
  connection_timeout = 300

  # Gate login on the setup stages finishing, so nobody lands in a half-built
  # home directory with no Grok CLI or VS Code settings — and, in this
  # template, so the clone has landed before the agent starts the dev container.
  startup_script_behavior = "blocking"

  # Agent-bar buttons. These are driven here, not by any CODER_*IDE* server
  # flag (no such flag family exists in v2.39). display_apps.vscode is the
  # desktop helper: a locally installed VS Code plus the coder.coder-remote
  # extension. The in-browser editor is the code-server app attached to the
  # dev-container sub-agent below. web_terminal stays off on purpose: the
  # built-in terminal hardwires to coder_agent.dir, which is unset here and
  # therefore /home/coder, and the custom coder_app below replaces it with one
  # that opens on the clone (same path, shared bind, in both toggle modes) —
  # the documented replace pattern.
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
  # short comments and docs/coder-templates.md carries the rationale. This twin carries
  # more stage prose than templates/workspace and crossed the ceiling first.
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
      # The per-workspace theme and approval mode, rendered as the one [ui] table
      # the template owns: the theme (plus the auto pair it expands to), then
      # permission_mode. A coder_parameter rather than a --var for the same
      # reason the editor theme is one: a person changes these on a whim, per
      # workspace, and the file they land in is re-rendered on every start.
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
    # the script, and split there. Empty means one repository, which is the
    # default, and the extras never become the folder the editor opens on.
    additional_repos = data.coder_parameter.additional_repos.value
    dc_dir           = local.dc_host_dir
    # Rendered settings seed, inserted verbatim into a quoted heredoc. Already
    # resolved, so VS Code $${workspaceFolder} values inside it are not
    # interpolated again here. No key bytes: the script fills those from
    # LITELLM_API_KEY when it copies the file in, and the dev-container editor
    # gets its copy from the module `settings` input below.
    vscode_settings = local.vscode_settings
    # What the clone preflight in the script has to say about a repo that ships
    # no devcontainer.json: a fallback it chose, or a build that will now fail.
    build_devcontainer = local.use_dc ? "yes" : "no"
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
    # The same alias the rendered config.toml puts in [models] default, for shell
    # prompts, Makefiles and CI overrides. Both read the create-form parameter, so
    # inside one workspace the two cannot disagree — what a *shared* profile volume
    # can still do is carry another workspace's alias, see startup.sh.tftpl.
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
    # it again from zero. Kept identical to
    # templates/workspace/main.tf, which carries the same key.
    GROK_COMPACTION_WALL_CLOCK_SECS = "1200"
    # Unconditional, unlike templates/workspace's conditional injection: the devcontainer
    # CLI must talk to the sidecar's daemon, and the agent merges manifest env into
    # the shell environment it uses for that invocation (agent.go wires
    # agentssh.CommandEnv into the containers API), so both `devcontainer` and a
    # user's `docker` reach tcp://dind:2375 rather than a socket the workspace
    # never had. That holds in either mode: the toggle only decides whether the
    # CLI is driven at all, and a plain-mode workspace still gets a daemon for its
    # own docker commands. Pointing DOCKER_HOST at a daemon that does not exist is
    # not a risk here: this template always provisions the sidecar.
    DOCKER_HOST = local.dind_host
    # Same trio-less config as templates/workspace/main.tf, same verification (v2.36.6
    # binary + its agentcontextconfig source) (re-prove on v2.39.7 at bring-up):
    # the keys REPLACE the discovery defaults (~/.coder + the file AGENTS.md;
    # ~/.coder/skills + a
    # working-dir-relative .agents/skills) rather than appending to them, so
    # unset keys keep every default path alive. Two facts make the defaults
    # the right choice here specifically: the dev container's working dir is
    # the cloned folder under /srv/coder-devcontainers/..., where the
    # cwd-relative entry would resolve inside the clone rather than beside
    # the seeded copies; and a dev container built on the sidecar carries
    # its own home and never mounts /home/coder, so no /home/coder-rooted
    # path — seeded or declared — is visible inside one anyway. The seeds
    # live in the main agent's /home/coder (startup.sh.tftpl), where both
    # the chat agent's workspace-context read and the plain-mode tools find
    # them through exactly the default paths.
    },
    # An empty token adds NEITHER key, so a workspace that declares no GitHub
    # credential gets exactly the environment it got before. When present the
    # token travels as an environment variable, like LITELLM_API_KEY above:
    # startup.sh.tftpl seeds the gh/git credential helper from it, and the
    # refresh script below stores each minted token in the workspace's own gh
    # auth store (0600) for shells outside the agent environment, so `git push`
    # and `gh pr create` can work with the token never written to a git-tracked
    # or rendered file, and the rendered config.toml only names GH_TOKEN by name. Scope, stated because this repo verifies
    # neither half of it: the pair lands on the *agent's* environment, which is
    # what the workspace's shells, run_on_start scripts and coder_exec/SSH
    # sessions inherit, and `coder_devcontainer.repo` below sets no env of its
    # own — so nothing here claims that a dev container built on the sidecar
    # receives either key. Both the env pair and the ~/.grok mount stop at the
    # workspace container's edge; what happens inside a built dev container is
    # whatever its own devcontainer.json asks for.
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
  # under the hour; the script does nothing when no account is connected. Runs
  # beside dind_bootstrap, not behind it: this credential path needs no daemon.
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

# Ordering guard, not a starter. The agent runs every run_on_start script — the
# startup_script alias included — concurrently, and only afterwards calls
# containerAPI.Start() and creates the dev containers (agent.go: ExecuteStartScripts
# first, createDevcontainer after). So waiting for the daemon here is what keeps
# `devcontainer up` from racing a sidecar that has not opened 2375 yet; nothing
# here starts a devcontainer, coder_devcontainer.repo owns that, and only when
# use_devcontainer is on. Kept unconditional: with the toggle off this probe is
# still the only proof that the daemon the workspace's own docker commands point
# at is answering.
resource "coder_script" "dind_bootstrap" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "Start Docker-in-Docker daemon check"
  icon         = "/icon/docker.svg"
  run_on_start = true
  # Backstop for a docker CLI that hangs rather than fails (a socket that accepts
  # but never answers); the retry loop below is what normally bounds this.
  timeout = 180

  script = templatefile("${path.module}/dind-bootstrap.sh.tftpl", {
    boot_log_lib = chomp(file("${path.module}/boot-log.lib.sh"))
    dind_host    = local.dind_host
    dind_sidecar = local.dind_sidecar
  })
}

# @devcontainers/cli is what the agent drives to build coder_devcontainer.repo;
# the golden image does not ship it. This module is a run_on_start script on
# the parent agent. Coder runs every run_on_start script (this one, the clone in
# startup_script, and dind_bootstrap) before it creates the dev containers, which
# is what makes the CLI install early enough for the build. The sidecar wait in
# dind_bootstrap still has to stay ahead of that build because `devcontainer up`
# talks to DOCKER_HOST = tcp://dind:2375. Gated on use_dc: with the toggle off
# there is no build to run, and nothing may talk to the sidecar's daemon at all.
module "devcontainers_cli" {
  count    = local.use_dc ? data.coder_workspace.me.start_count : 0
  source   = "registry.coder.com/coder/devcontainers-cli/coder"
  version  = "~> 1.0"
  agent_id = coder_agent.main.id
}

# The Coder built-in: the agent drives @devcontainers/cli against this folder
# during startup and exposes the result as a devcontainer sub-agent with its own
# terminal and apps. count matches the agent's lifecycle so a stopped workspace
# has nothing left to autostart, and rides on the same toggle. With the toggle on
# but no devcontainer.json anywhere in the repo the CLI still errors — there is
# nothing for it to build — which is what startup.sh.tftpl's preflight now warns
# about before the build is attempted.
resource "coder_devcontainer" "repo" {
  count    = local.use_dc ? data.coder_workspace.me.start_count : 0
  agent_id = coder_agent.main.id
  # No config_path: let the CLI find .devcontainer/devcontainer.json itself, so a
  # repo that uses the other legal locations (docker-compose.yml, .devcontainer/)
  # behaves the same as it does in VS Code.
  workspace_folder = local.project_folder
}

# In-browser VS Code (Coder's code-server fork) on port 13337, on the cloned
# folder in either mode, spelled the way the environment hosting it reads it
# (editor_folder, in the app URL's ?folder= query and as a CLI argument): /workspaces/<repo-name>
# inside the dev container when the toggle is on,
# /srv/coder-devcontainers/<ws-id>/<repo-name> on the plain workspace
# container when it is off, /home/coder when no repository was named. A
# ?folder= that resolves to nothing in the environment hosting the code-server
# process opens "Workspace does not exist. Please select another workspace to
# open." on every connect, and that process runs inside the dev container
# with the toggle on - the host-side spelling of the clone folder does not
# exist in there, which is why one path cannot serve both modes. That hosting
# split is the whole point of the toggle - the editor hung off the
# dev-container sub-agent alone, so a repo that ships no devcontainer.json
# got no dev container, hence no sub-agent, hence no editor and no terminal
# profile at all. coder_devcontainer.repo is count-gated on use_dc AND
# start_count, so the tuple is empty on a stopped workspace even when the
# toggle is on (template import's ephemeral plan is that case, and use_dc
# defaults to true). Apps stay ungated so they remain on the stopped page;
# a use_dc ? repo[0].subagent_id ternary then fails with "Invalid index
# ... empty tuple". local.code_server_agent_id is concat+splat: the
# sub-agent when that resource exists, the parent agent otherwise.
# Attaching any app/script/env to the
# dev-container sub-agent makes the dev container terraform-managed: a
# repo's own customizations.coder.apps are then ignored (displayApps still
# apply). display_apps.vscode on the parent agent is only the desktop helper.
#
# The two resources below are an inline fork of
# registry.coder.com/coder/code-server/coder (its ~> 1.0 line), the twin of
# the same fork in templates/workspace/main.tf: the module hardcodes
# /icon/code.svg and has no icon input, so the stack's own
# templates/common/vscode-alt.svg travels as a data: URL (the local below
# says why the file has to travel, and why it has to stay small:
# workspace_apps.icon is varchar(256) on Coder v2.39), the editor binary
# is installed fresh into /tmp/code-server on every start because both
# modes rebuild the
# container that hosts the editor (a persistent prefix would hold nothing),
# and no machine settings are passed, so a machine-scoped copy cannot
# override the user file anywhere.
#
# The settings seed travels the same way the module carried it, for the same
# reason: plain mode (toggle off) hosts code-server where startup.sh.tftpl
# symlinks User settings at the shared volume, so the ternary inside the
# script hands the shell an empty string there - merging on every start
# would break that symlink. Dev-container mode hosts code-server inside the
# repo's container, which does not mount the shared volume and has no other
# way to see it, so the seed is seeded - or merged over the container's
# private copy, when one survived a start-to-start rebuild and jq is there
# to merge with - on each start. That copy is not the shared file: edits
# inside the dev container are replaced on the next start, and edits to the
# shared file do not flow in.

locals {
  # One private icon, inlined because Coder serves /icon/ only from its
  # bundled set, where no vscode-alt.svg exists. Keep the SVG compact: the
  # resulting data URL has to fit workspace_apps.icon (varchar(256)).
  vscode_alt_icon = "data:image/svg+xml;base64,${filebase64("${path.module}/vscode-alt.svg")}"

  # Sub-agent when coder_devcontainer.repo exists (toggle on AND started);
  # parent agent when the tuple is empty (toggle off, or stopped). concat
  # of the splat never indexes [0] of an empty tuple, which is what the
  # use_dc ? repo[0].subagent_id ternary did during the stop plan.
  code_server_agent_id = concat(coder_devcontainer.repo[*].subagent_id, [coder_agent.main.id])[0]

  # The code-server release this workspace runs, pinned because the upstream
  # installer otherwise follows `latest` and a release nobody reviewed would
  # reach every new workspace with no commit in this repo. Upstream tags carry
  # a v prefix the installer adds itself, so this is the bare number. Same
  # value as the workspace twin (both twins move together; the coder-apps
  # suite fails a drift). Nothing to clean up on a bump: this copy installs
  # into /tmp of a container that is rebuilt on every start.
  code_server_version = "4.151.0"
}

resource "coder_script" "code_server" {
  count        = data.coder_workspace.me.start_count
  agent_id     = local.code_server_agent_id
  display_name = "code-server"
  icon         = local.vscode_alt_icon

  # The folder has to reach the binary as well as the app URL: coder_app
  # in coder/coder 2.18 has no `folder` argument, so the ?folder= query in
  # the URL below is one pin, and the CLI argument plus --ignore-last-opened
  # is the other. Both spell the path the hosting environment reads
  # (editor_folder).

  script = templatefile("${path.module}/code-server.sh.tftpl", {
    boot_log_lib        = chomp(file("${path.module}/boot-log.lib.sh"))
    editor_folder       = local.editor_folder
    settings_b64        = local.use_dc ? base64encode(jsonencode(local.vscode_module_settings)) : ""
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
  agent_id = local.code_server_agent_id
  slug     = "code-server"

  url          = "http://localhost:13337/?folder=${urlencode(local.editor_folder)}"
  display_name = "VS Code Web"
  icon         = local.vscode_alt_icon

  # No CODER_WILDCARD_ACCESS_URL on this box, so subdomain routing is
  # unavailable.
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

# The agent-bar terminal button, replacing the built-in one (display_apps
# .web_terminal stays off because it hardwires to coder_agent.dir = /home/coder
# here, and this app takes its slot in the bar). A command-type coder_app opens
# a terminal running its command, so the clone folder is pinned inside the
# command: coder_app in coder/coder 2.18 has no `folder` argument. The clone
# lives on the shared bind in BOTH toggle modes, so this button lands on the
# repository either way: inside the dev container's build context when the
# toggle is on, on the plain workspace container when it is off. `cd` is
# best-effort (`2>/dev/null;`) because with && a failed clone would leave the
# button starting a dead terminal instead of a shell someone can fix the clone
# from. Spelled out against `terraform validate` only.
resource "coder_app" "web_terminal" {
  agent_id     = coder_agent.main.id
  slug         = "web-terminal"
  display_name = "Web Terminal"
  icon         = "/icon/terminal.svg"
  command      = "cd ${local.project_folder} 2>/dev/null; exec /bin/bash -l"
  order        = 6
}

# One-click GitHub connect/reauth on the workspace page: Coder v2.39's
# /external-auth/<id> page (device flow or OAuth, plus a Reauthenticate
# control when the account is already linked). external = true so it
# opens in the user's Coder browser session; the id is var.github_auth_id
# so a custom OAuth app in coder.env still hits the provider the
# templates declare. Stays on the main agent: a broken GitHub grant can
# fail the clone that the devcontainer subagent needs, so the button has
# to remain reachable when that subagent never starts. After reconnecting,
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
    value = var.image
  }

  item {
    key   = "repo"
    value = data.coder_parameter.repo_url.value
  }

  # Not indexed off coder_devcontainer.repo[0] — that resource is absent when the
  # dev-container toggle is off, and the folder exists either way.
  item {
    key   = "devcontainer folder"
    value = local.project_folder
  }

  item {
    key   = "litellm"
    value = local.litellm_url
  }

  # Which state shape this workspace got: the three per-owner state volumes, or
  # none of them and a ~/.grok that dies with the workspace. config.toml is per
  # workspace either way, so this names the state directories, not the config.
  # Named on the page because the two are otherwise indistinguishable outside.
  item {
    key   = "grok profile"
    value = data.coder_parameter.grok_profile_mode.value
  }

  # The alias this workspace's config.toml is rendered with. The render is this
  # workspace's own now, so the tile states what the file actually carries.
  item {
    key   = "grok default model"
    value = data.coder_parameter.grok_default_model.value
  }

  # The two themes, both this workspace's own. The page is the only place to read
  # what a workspace was started with, since neither lands anywhere the console
  # can already show.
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

  # Same redaction stance as the litellm key item below: this says only whether a
  # credential exists, never what it is, and `sensitive` keeps even that
  # "set"/"none" answer masked. There is nothing more to show — the token never
  # reaches a rendered file, only its name does.
  item {
    key       = "github token"
    value     = data.coder_external_auth.github.access_token != "" ? "set" : "none"
    sensitive = true
  }

  # Which of the two modes this workspace got — the only place the create form's
  # second answer is still readable after create.
  item {
    key   = "devcontainer"
    value = local.use_dc ? "on (built on ${local.dind_alias} sidecar)" : "off (plain workspace container)"
  }

  # Always on in this template, so the item states which daemon is reachable:
  # with the toggle off that daemon is still there for the workspace's own docker
  # commands, it just has no dev container build to serve.
  item {
    key   = "docker-in-docker"
    value = "on (${local.dind_host})"
  }

  item {
    key       = "litellm key"
    value     = var.litellm_key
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

# Inspects the local image store and never pulls, which is what this stack wants
# (see scripts/build-dev-image.sh: a registry pull at workspace-create time is
# untestable on a LAN box with no internet). Chosen over the docker_image
# resource with keep_locally, which pulls on a miss *mid-apply* and would leave
# a half-built workspace behind; this fails at plan time, before anything is
# created, with "did not find docker image 'docker:29.10.2-dind'". Counter that
# with: docker pull docker:29.10.2-dind
data "docker_image" "dind" {
  name = local.dind_image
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

# The inner daemon's image store. Without this every workspace start re-builds
# the repo's dev image from scratch, which is the slowest part of a devcontainer
# workspace. Not gated on start_count, so it survives a stop and is reused by
# the next start; it is torn down only when the workspace is deleted.
resource "docker_volume" "dind_store" {
  name = local.dind_store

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
# namespace control (it came up as storage-driver=overlayfs on cgroupv2=2 here),
# and the repo's own Dockerfile is what builds on it — which is why the create
# form warns about trusting the repository. Gated on start_count exactly like the
# workspace container, so a stopped workspace leaves no privileged daemon.
resource "docker_container" "dind" {
  count = data.coder_workspace.me.start_count
  name  = local.dind_sidecar
  # The data source's id, not the tag: create_docker_container pulls whenever a
  # tag is not already resolvable, so passing the sha256 id is what keeps the
  # "never pulls" promise of the data source all the way through apply.
  image      = data.docker_image.dind.id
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
    volume_name    = docker_volume.dind_store.name
    read_only      = false
  }

  # Same host bind as the workspace container below, at the same container path:
  # this is what lets the daemon resolve the bind source the devcontainer CLI
  # asks it to mount (see locals.dc_host_dir). The directory does not have to
  # exist on the host beforehand — Docker creates a missing bind source itself,
  # root-owned; startup.sh.tftpl chowns it for the workspace user.
  volumes {
    container_path = local.dc_host_dir
    host_path      = local.dc_host_dir
    read_only      = false
  }

  # The alias, not the image's own "docker" hostname: Docker's embedded DNS
  # answers for network aliases and container names, so linking by hostname
  # failed here with "lookup docker on 127.0.0.11:53: server misbehaving".
  networks_advanced {
    name    = docker_network.dind.name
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

# Three state directories of the Grok Build profile per *user*, mounted into every
# workspace that user owns, instead of one ~/.grok per workspace that dies on a
# rebuild - but only in `shared` mode, which the grok_profile_mode parameter above
# decides. `private` gives that workspace no per-user mount at all, so its whole
# ~/.grok is a plain folder on its own home volume and dies with it, and renders a
# container that is byte-for-byte the shape this template had before the profile
# volume existed.
#
# `shared` shares state, not configuration. Notes, memory and sessions are work
# product a person wants visible from whichever workspace they are in, so each
# rides its own per-owner volume. config.toml is the opposite: it is rendered per
# workspace from the template, so a workspace that rewrites it must not rewrite its
# siblings', and ~/.grok itself is deliberately not mounted.
#
# Same shape as templates/workspace's either way: each volume is referenced by plain
# string name and never declared as a docker_volume resource, so Docker creates it on
# the first container start that names it, and a workspace stop never has to unmount
# a volume another of the same user's workspaces still holds open.
locals {
  # Anything but "shared" — "private" included — means no extra volumes entry at
  # all, so the planned container is byte-identical to the pre-profile-volume
  # shape. lower() + trimspace() so a form value typed as "Shared " still reads as
  # shared instead of quietly provisioning private.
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
  # profile. The mount is on the workspace container only; a dev container
  # built on the sidecar keeps its own home and does not see this volume.
  vscode_settings_volume = "vscode-settings-${data.coder_workspace_owner.me.id}"
}

resource "docker_container" "workspace" {
  count = data.coder_workspace.me.start_count

  # var.image, not a dropdown: with the dev-container toggle on, the workspace
  # container is only the launcher and the clone target, and the editor's real
  # environment is whatever the repo's devcontainer.json builds on the sidecar.
  # With the toggle off this container hosts the editor itself, so the golden
  # image is what the editor runs on — either way it still has to ship the
  # docker client, git, tmux and the Grok CLI.
  image    = var.image
  name     = "coder-${data.coder_workspace_owner.me.name}-${lower(data.coder_workspace.me.name)}"
  hostname = data.coder_workspace.me.name
  # Docker's own default is "no", and the sidecar below already says otherwise, so a
  # daemon or host restart used to leave the sidecars running and this container sitting
  # Exited (255) until a person started it by hand. unless-stopped is the same policy the
  # sidecar carries: it restarts the workspace with the daemon, and a workspace the
  # operator stopped stays stopped - coder's own stop reaches count = 0 and destroys the
  # container, which no restart policy can resurrect.
  restart = "unless-stopped"

  # Memory cap and reservation, both GiB converted to MiB by hand: the docker
  # provider multiplies by 1024 * 1024 on its way to the Docker API, so * 1024
  # is the whole conversion. min() keeps the reservation a GiB under the cap,
  # because memory.low at or above memory.max is contradictory.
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

  # The identical bind the sidecar got above, so the devcontainer CLI and the
  # daemon agree on where the workspace folder lives. Writeable on both sides:
  # the clone happens in the workspace, the dev container bind-mounts it back.
  volumes {
    container_path = local.dc_host_dir
    host_path      = local.dc_host_dir
    read_only      = false
  }

  # Rides alongside the two above rather than replacing either: each path below
  # is resolved *inside* the home volume's mount, so Docker covers just those
  # three with the owner's per-concern volumes and the CLI's state directories
  # are shared live by every workspace this user owns, while everything else
  # under .grok - config.toml above all - stays on this workspace's own home
  # volume. Only in `shared` mode: in `private` mode .grok is entirely a plain
  # folder on the home volume, and either way the mounts are on the workspace
  # container, never on a dev container built on the sidecar, which has always
  # had its own home. Gated on local.grok_profile_shared because an empty
  # for_each emits no volumes entry at all - in private mode the planned
  # container is exactly the pre-profile shape.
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
  # that render, so an API key entered in any workspace reaches every one of
  # them while a per-workspace setting stays put. A dev container built on the
  # sidecar does not get this mount - named volumes do not cross to that daemon
  # - so its editor is seeded by the code-server module instead. Read-write on
  # purpose: that is where the editor writes operator-entered keys.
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
  # stack with, at the same container path the workspace container above mounts
  # it at. //scripts:grafana-agent-token mints it on the stack host, and this bind
  # is the only way in: the token is a host file, so no named volume would carry
  # it, and the mint's own --owner coder is what makes the 0600 file readable by
  # this container's user. Read-only both ways on purpose - the workspace consumes
  # the credential and never rotates it, which stays the operator's act on the
  # host. A host that never ran the mint gets an empty root-owned directory here,
  # and //scripts:observability-query answers with its own "no token" line rather
  # than a 401, so the absence is legible.
  volumes {
    container_path = "/var/lib/evo-t1-observability"
    host_path      = "/var/lib/evo-t1-observability"
    read_only      = true
  }

  # Only the sidecar reference matters: it makes Terraform attach the daemon to
  # the network before starting the workspace, so `dind` already resolves in the
  # embedded DNS the moment someone types a docker command. The daemon's own
  # health is reported by its healthcheck and re-proved at startup by
  # coder_script.dind_bootstrap, which is what `devcontainer up` waits behind.
  depends_on = [docker_container.dind]

  # Both attachments have to be listed: once a networks_advanced block appears
  # the provider stops letting network_mode alone do the attaching, so bridge is
  # spelled out next to the DinD network rather than assumed. Verified against
  # the host daemon: bridge + a second network both attach, and the host-gateway
  # entry above still lands in /etc/hosts.
  networks_advanced {
    name = "bridge"
  }

  networks_advanced {
    name = docker_network.dind.name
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
