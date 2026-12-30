---
title: Troubleshooting
description: "Symptom-first list of what breaks on this box: the error string, the cause, the recipe, and what the fix costs."
tags: [troubleshooting, operate, errors]
---

# Troubleshooting

**What's on this page**

- Stack bring-up: bootstrap, ports, containers that refuse to start
- The model lane: Spark boxes, LiteLLM, and the agent backends (the selectable front-door options live in [litellm-routing.md](litellm-routing.md))
- Workspaces: startup, the golden image, Grok Build (`/ez-learn`, MCP), the toolchain
- Docker-in-Docker, Terraform, and the host `coder` CLI
- Editor, credentials, the clone, UI logins, and the public names (`421`, Chat `4403`, Traefik)
- The secrets vault: the bring-up refresh, the workspace boot fetch's notes, and what it refuses to publish
- The observability bundle: a card that reads down, a scrape with no targets, a collector with nothing to ship

**What this enables**

- Starting from the error text you actually saw and landing on one command
- Knowing the cost of a fix before running it, including what it destroys

Deep, symptom-first list. The operational `dev-stack`/`prod-stack`, `search-check` and
`spark-verify` targets are described in [README.md](https://github.com/toxicoder/evo-t1-coder-stack/blob/main/README.md) and
[project-conventions.md](project-conventions.md). The NOCA computer-use lane has its own
surface: `bazelisk run //scripts:noca-check` is its read-only health sweep, and
[noca.md](noca.md) owns the install, wiring, and gateway steps this list does not repeat.

Each fence below is one copy-paste action. A heading quotes the error string where there
is one, so start with `grep -n` on the text you saw.

Placeholders:

- `<wsid>` is a workspace id and `<ws>` a workspace name.
- The workspace container is `coder-<owner>-<ws>` (so `coder-demo-playground`); the
  `<wsid>` form names the DinD pieces around it - the sidecar `coder-<wsid>-dind-sidecar`,
  on the network `coder-<wsid>-dind`, with its own `coder-<wsid>-dind-lib` volume.
- What runs "from the stack host" needs a shell there: inside a workspace `docker`
  addresses that workspace's own private daemon through `DOCKER_HOST=tcp://dind:2375`, so
  a `docker inspect` aimed at the stack's `coder` or `router` container and run from
  inside a workspace queries the wrong daemon and answers `no such container`.
- `bazelisk run //scripts:...` also runs from the checkout.

## Symptom index

One row per entry, in page order; the **Entry** column jumps to the heading that answers it.

| Symptom | Cause | Entry |
|---|---|---|
| `not a directory: Are you trying to mount a directory onto a file` | missing compose bind-mount source | [the entry](#not-a-directory-are-you-trying-to-mount-a-directory-onto-a-file---missing-compose-bind-mount-source) |
| `bind source path does not exist: /etc/timezone` | the host ships no clock file | [the entry](#bind-source-path-does-not-exist-etctimezone---the-host-ships-no-clock-file) |
| `== Host reboot ==` and `systemd has this box scheduled to reboot` | something already promised this host a reboot | [the entry](#-host-reboot--and-systemd-has-this-box-scheduled-to-reboot---something-already-promised-this-host-a-reboot) |
| `FileAccessException` / `Permission denied` on `homepage/assets/icons/evo-t1.svg` | leftover runfiles bind-mount | [the entry](#fileaccessexception--permission-denied-on-homepageassetsiconsevo-t1svg---leftover-runfiles-bind-mount) |
| `error: .../.env not found` from `bazelisk run //scripts:dashboard-password` | the runfiles copy has no working `.env` | [the entry](#error-env-not-found-from-bazelisk-run-scriptsdashboard-password---the-runfiles-copy-has-no-working-env) |
| `Could not resolve host: github.com` | Tailscale MagicDNS is the only nameserver | [the entry](#could-not-resolve-host-githubcom---tailscale-magicdns-is-the-only-nameserver) |
| `./.env: line 188: qwen2.5-coder:14b: command not found` from `bazelisk run //scripts:pull-models` | the model list was being parsed as shell | [the entry](#env-line-188-qwen25-coder14b-command-not-found-from-bazelisk-run-scriptspull-models---the-model-list-was-being-parsed-as-shell) |
| How do I know the IPEX-LLM server came up? | look for `runners=[ipex_llm]` | [the entry](#how-do-i-know-the-ipex-llm-server-came-up---look-for-runnersipexllm) |
| Grok agent mode makes no tool calls (it narrates and stops) | an Arc alias served it | [the entry](#grok-agent-mode-makes-no-tool-calls-it-narrates-and-stops---an-arc-alias-served-it) |
| The TensorFold log is full of warnings, or `resumed at 0` | read the line shapes first | [the entry](#the-tensorfold-log-is-full-of-warnings-or-resumed-at-0---read-the-line-shapes-first) |
| A Spark box is powered off and still getting traffic | cooldown cannot see a refused connection, the health filter can | [the entry](#a-spark-box-is-powered-off-and-still-getting-traffic---cooldown-cannot-see-a-refused-connection-the-health-filter-can) |
| Sessions log `compact failed: exceeded wall-clock budget 300s (runaway generation)` | a compaction stream that never sent a token, bought three times | [the entry](#sessions-log-compact-failed-exceeded-wall-clock-budget-300s-runaway-generation---a-compaction-stream-that-never-sent-a-token-bought-three-times) |
| A summary on `agent-xhigh-fast`, `agent-swarm-fast`, `agent-turbo` or `deep-chat` still takes minutes | the fast-compaction hop did not fire | [the entry](#a-summary-on-agent-xhigh-fast-agent-swarm-fast-agent-turbo-or-deep-chat-still-takes-minutes---the-fast-compaction-hop-did-not-fire) |
| `Response truncated: The model hit its output limit.` on the turbo lane | the declared window is wider than the box's real one | [the entry](#response-truncated-the-model-hit-its-output-limit-on-the-turbo-lane---the-declared-window-is-wider-than-the-boxs-real-one) |
| Coder Agents chat refuses every prompt, or its model dropdown is empty | no model config | [the entry](#coder-agents-chat-refuses-every-prompt-or-its-model-dropdown-is-empty---no-model-config) |
| Coder Agents offers a model that errors, or a chat never gets a title | an alias with no healthy deployment | [the entry](#coder-agents-offers-a-model-that-errors-or-a-chat-never-gets-a-title---an-alias-with-no-healthy-deployment) |
| Workspace cannot reach LiteLLM | `CODER_ACCESS_URL`, or `host.docker.internal` | [the entry](#workspace-cannot-reach-litellm---coderaccessurl-or-hostdockerinternal) |
| Search never answers (or answers empty) | split the hosted lane from the self-hosted lane | [the entry](#search-never-answers-or-answers-empty---split-the-hosted-lane-from-the-self-hosted-lane) |
| Context7 or GitHub tools missing in Grok Build | parked MCP block, or a handshake with nothing to authenticate | [the entry](#context7-or-github-tools-missing-in-grok-build---parked-mcp-block-or-a-handshake-with-nothing-to-authenticate) |
| A workspace app link answers `Bad Gateway` | find who answered | [the entry](#a-workspace-app-link-answers-bad-gateway---find-who-answered) |
| A workspace request fails at the front door with an unknown model name | the door and the model choice must pair | [the entry](#a-workspace-request-fails-at-the-front-door-with-an-unknown-model-name---the-door-and-the-model-choice-must-pair) |
| Workspace stuck in *starting* | startup is blocking | [the entry](#workspace-stuck-in-starting---startup-is-blocking) |
| How do I read the workspace start log? | the body header, the last stage line, and the truncated tail | [the entry](#how-do-i-read-the-workspace-start-log---the-body-header-the-last-stage-line-and-the-truncated-tail) |
| Image missing tools, or the build aborts mid-layer | `curl: (22)` | [the entry](#image-missing-tools-or-the-build-aborts-mid-layer---curl-22) |
| `grok` -> `command not found` inside a workspace | the CLI was never installed | [the entry](#grok---command-not-found-inside-a-workspace---the-cli-was-never-installed) |
| A stack skill command missing from Grok Build on code-server web | the stack's own seed is what provides it | [the entry](#a-stack-skill-command-missing-from-grok-build-on-code-server-web---the-stacks-own-seed-is-what-provides-it) |
| A pattern skill's `SKILL.md` is absent or stale after a workspace start | the reseed contract, or a push older than the family | [the entry](#a-pattern-skills-skillmd-is-absent-or-stale-after-a-workspace-start---the-reseed-contract-or-a-push-older-than-the-family) |
| `grok doctor` flags `voice.no-input-device` or `terminal.limited-color` | a headless container, and where you ran the command | [the entry](#grok-doctor-flags-voiceno-input-device-or-terminallimited-color---a-headless-container-and-where-you-ran-the-command) |
| `The terminal process "/bin/bash '-lc', 'exec "$HOME/.grok/bin/grok-build-terminal"'" terminated with exit code: 1` | something closed the tmux session under the tab | [the entry](#the-terminal-process-binbash--lc-exec-homegrokbingrok-build-terminal-terminated-with-exit-code-1---something-closed-the-tmux-session-under-the-tab) |
| `dangerous-command-guard` refuses a scratch cleanup | the recursive-delete family, and the two shapes that pass | [the entry](#dangerous-command-guard-refuses-a-scratch-cleanup---the-recursive-delete-family-and-the-two-shapes-that-pass) |
| `The terminal process "/bin/bash '-lc', 'exec "$HOME/.grok/bin/vscode-terminal-tmux"'" terminated with exit code: 127` | the launcher was never written | [the entry](#the-terminal-process-binbash--lc-exec-homegrokbinvscode-terminal-tmux-terminated-with-exit-code-127---the-launcher-was-never-written) |
| `docker` -> `command not found` inside a workspace | an older image, or the wrong preset | [the entry](#docker---command-not-found-inside-a-workspace---an-older-image-or-the-wrong-preset) |
| `Permission denied` / `jq: error: Could not open file` on `~/.shared/vscode/settings.json` | empty named volume is root-owned | [the entry](#permission-denied--jq-error-could-not-open-file-on-sharedvscodesettingsjson---empty-named-volume-is-root-owned) |
| Grok profile missing in a fresh workspace | startup already finished, so read the log | [the entry](#grok-profile-missing-in-a-fresh-workspace---startup-already-finished-so-read-the-log) |
| `E325: ATTENTION / Found a swap file by the name "~/.grok/.config.toml.swp"` | a vim the last workspace stop killed | [the entry](#e325-attention--found-a-swap-file-by-the-name-grokconfigtomlswp---a-vim-the-last-workspace-stop-killed) |
| The rendered width is below fleet-width, or the effective width sits below the seat ceiling | a pinned writer lane, or `grok_subagent_max_concurrent` set below the fleet's ceiling | [the entry](#the-rendered-width-is-below-fleet-width) |
| `Cannot connect to the Docker daemon at tcp://dind:2375` | the sidecar, or DinD off | [the entry](#cannot-connect-to-the-docker-daemon-at-tcpdind2375---the-sidecar-or-dind-off) |
| `did not find docker image 'docker:29.10.2-dind'` | plan-time failure, not runtime | [the entry](#did-not-find-docker-image-docker29102-dind---plan-time-failure-not-runtime) |
| `lookup registry.terraform.io on 127.0.0.11:53: server misbehaving` from `push-template` | coder cannot reach the Terraform registry | [the entry](#lookup-registryterraformio-on-127001153-server-misbehaving-from-push-template---coder-cannot-reach-the-terraform-registry) |
| `pq: value too long for type character varying(256)` from `push-template` | editor icon data URL | [the entry](#pq-value-too-long-for-type-character-varying256-from-push-template---editor-icon-data-url) |
| `Error: No configuration files` from `push-template` | runfiles symlinks in the tar | [the entry](#error-no-configuration-files-from-push-template---runfiles-symlinks-in-the-tar) |
| `REPO_ROOT: unbound variable` from `push-template` | the size guard read an ambient root | [the entry](#reporoot-unbound-variable-from-push-template---the-size-guard-read-an-ambient-root) |
| `.terraform.lock.hcl is missing` | a note, not a failure | [the entry](#terraformlockhcl-is-missing---a-note-not-a-failure) |
| `unexpected non-JSON response "text/html; charset=utf-8"` | Authelia answered the CLI | [the entry](#unexpected-non-json-response-texthtml-charsetutf-8---authelia-answered-the-cli) |
| `installed terraform version newer than expected` | harmless | [the entry](#installed-terraform-version-newer-than-expected---harmless) |
| `Unexpanded count argument on block "coder_app.github_app_install"` | apps were gated on start_count | [the entry](#unexpanded-count-argument-on-block-coderappgithubappinstall---apps-were-gated-on-startcount) |
| `bash: -c: line 32: syntax error near unexpected token '('` after "Running code-server in the background" | HCL `$$((` in the editor wait loop | [the entry](#bash--c-line-32-syntax-error-near-unexpected-token--after-running-code-server-in-the-background---hcl--in-the-editor-wait-loop) |
| A template push stops in "Detecting persistent resources" with `vars map does not contain key` | a body used the one-dollar brace form for a shell variable | [the entry](#a-template-push-stops-in-detecting-persistent-resources-with-vars-map-does-not-contain-key---a-body-used-the-one-dollar-brace-form-for-a-shell-variable) |
| VS Code Web opens `/home/coder` instead of the cloned repository | last workspace won | [the entry](#vs-code-web-opens-homecoder-instead-of-the-cloned-repository---last-workspace-won) |
| Browser editor (code-server) stays unhealthy | check these three, in order | [the entry](#browser-editor-code-server-stays-unhealthy---check-these-three-in-order) |
| A copy from an app inside a tmux pane never reaches the laptop clipboard in VS Code Web | the browser build drops OSC 52 | [the entry](#a-copy-from-an-app-inside-a-tmux-pane-never-reaches-the-laptop-clipboard-in-vs-code-web---the-browser-build-drops-osc-52) |
| Copy and paste both do nothing in VS Code Web | the page is not a secure context | [the entry](#copy-and-paste-both-do-nothing-in-vs-code-web---the-page-is-not-a-secure-context) |
| VS Code Web tab in Chrome creeps to gigabytes, or freezes now and then | every tab was another mirror of one pane | [the entry](#vs-code-web-tab-in-chrome-creeps-to-gigabytes-or-freezes-now-and-then---every-tab-was-another-mirror-of-one-pane) |
| GitHub token expired, or the workspace has no GitHub account | GitHub reauth | [the entry](#github-token-expired-or-the-workspace-has-no-github-account---github-reauth) |
| gh_token_refresh says gh would not store the minted token | the refresh script inherits the injected `GH_TOKEN`/`GITHUB_TOKEN` pair, and `gh auth login --with-token` refuses stdin while those names are set | [the entry](#ghtokenrefresh-says-gh-would-not-store-the-minted-token) |
| Private-repo clone or push denied while a credential is present | the grant, not the format | [the entry](#private-repo-clone-or-push-denied-while-a-credential-is-present---the-grant-not-the-format) |
| `gh` answers `Bad credentials` | the stale env pair, not the store | [the entry](#gh-answers-bad-credentials---the-stale-env-pair-not-the-store) |
| `gh: command not found` inside a workspace | the helper needs gh | [the entry](#gh-command-not-found-inside-a-workspace---the-helper-needs-gh) |
| `the env file was not refreshed from Infisical` | the vault did not answer the bring-up refresh | [the entry](#the-env-file-was-not-refreshed-from-infisical---the-vault-did-not-answer-the-bring-up-refresh) |
| `infisical: vault not configured for this stack` | the boot fetch ran with an empty name on the agent environment | [the entry](#infisical-vault-not-configured-for-this-stack---the-boot-fetch-ran-with-an-empty-name-on-the-agent-environment) |
| `infisical: pull-on-start is off (INFISICAL_PULL_ON_START)` | this boot never dials the vault, which is the shipped state | [the entry](#infisical-pull-on-start-is-off-infisicalpullonstart---this-boot-never-dials-the-vault-which-is-the-shipped-state) |
| `infisical: refused to publish <home>/.infisical/agent.env; the staged file names a shell-control variable` | the belt fired, not the filter | [the entry](#infisical-refused-to-publish-homeinfisicalagentenv-the-staged-file-names-a-shell-control-variable---the-belt-fired-not-the-filter) |
| `infisical: skipped a secret whose value spans more than one line` | the vault holds a multi-line secret | [the entry](#infisical-skipped-a-secret-whose-value-spans-more-than-one-line---the-vault-holds-a-multi-line-secret) |
| `Refusing to bind dashboard to 0.0.0.0` | empty Hermes basic-auth env | [the entry](#refusing-to-bind-dashboard-to-0000---empty-hermes-basic-auth-env) |
| Public `hermes-mybox` answers `421` | no vhost, a rewritten Host, or Traefik aimed past the router | [the entry](#public-hermes-mybox-answers-421---no-vhost-a-rewritten-host-or-traefik-aimed-past-the-router) |
| Public `hermes-mybox` answers `502` with `Connection refused` | a stale rendered conf, a sidecar that never saw the new file, or a volume copy with no `webapp:` block | [the entry](#public-hermes-mybox-answers-502-with-connection-refused---a-stale-rendered-conf-a-sidecar-that-never-saw-the-new-file-or-a-volume-copy-with-no-webapp-block) |
| Chat tab never connects, or the socket closes `4403` | public URL, trusted proxies, or a dropped Upgrade | [the entry](#chat-tab-never-connects-or-the-socket-closes-4403---public-url-trusted-proxies-or-a-dropped-upgrade) |
| Kasm wizard gone after install | expected | [the entry](#kasm-wizard-gone-after-install---expected) |
| Kasm login says `invalid username or password` with the right password | Authelia answered the XHR | [the entry](#kasm-login-says-invalid-username-or-password-with-the-right-password---authelia-answered-the-xhr) |
| Kasm login console noise: manifest CORS, the OTS font error, the user-info logs | harmless | [the entry](#kasm-login-console-noise-manifest-cors-the-ots-font-error-the-user-info-logs---harmless) |
| Coder login problems | the admin account, and `CODER_ACCESS_URL` | [the entry](#coder-login-problems---the-admin-account-and-coderaccessurl) |
| An Observability card reads DOWN while the container is up | the badge probes an endpoint, not a process | [the entry](#an-observability-card-reads-down-while-the-container-is-up---the-badge-probes-an-endpoint-not-a-process) |
| Prometheus shows no target for a service | the scrape list, the `/metrics` path, or the bearer | [the entry](#prometheus-shows-no-target-for-a-service---the-scrape-list-the-metrics-path-or-the-bearer) |
| Grafana's dashboard page logs a quotas `501` and `skipping rendering` | two separate upstream lines, one of them closed here | [the entry](#grafanas-dashboard-page-logs-a-quotas-501-and-skipping-rendering---two-separate-upstream-lines-one-of-them-closed-here) |
| Grafana's datasource tests green but the panel is empty | the Mimir query path, then the tenancy header | [the entry](#grafanas-datasource-tests-green-but-the-panel-is-empty---the-mimir-query-path-then-the-tenancy-header) |
| Alloy ships no logs and Loki stays empty | the host's log root is not `STACK_DOCKER_LOG_DIR` | [the entry](#alloy-ships-no-logs-and-loki-stays-empty---the-hosts-log-root-is-not-stackdockerlogdir) |
| The traces dashboard is empty and Tempo logs a 404 once a minute | Prometheus has no write receiver | [the entry](#the-traces-dashboard-is-empty-and-tempo-logs-a-404-once-a-minute---prometheus-has-no-write-receiver) |
| Public `grafana-mybox` answers `421` | the name composed, the container did not | [the entry](#public-grafana-mybox-answers-421---the-name-composed-the-container-did-not) |
| `dev-stack status` says `running`, never `healthy` | those four images have no shell | [the entry](#dev-stack-status-says-running-never-healthy---those-four-images-have-no-shell) |
| The six never come up after setting the flag | which env file that project reads | [the entry](#the-six-never-come-up-after-setting-the-flag---which-env-file-that-project-reads) |

## Expected, not failures

These messages are notes, not faults: the stack prints them on purpose, and each
entry explains why. Check here before you debug.

| Message | Why it is expected | Entry |
|---|---|---|
| `.terraform.lock.hcl is missing` | `push-template` ships the directory without a lockfile; the push goes ahead either way | [the entry](#terraformlockhcl-is-missing---a-note-not-a-failure) |
| `installed terraform version newer than expected` | an upstream pin: the Coder image ships its own provisioner, and builds still succeed | [the entry](#installed-terraform-version-newer-than-expected---harmless) |
| `infisical: pull-on-start is off (INFISICAL_PULL_ON_START)` | the shipped state: the boot keeps the credentials it already has and never dials the vault | [the entry](#infisical-pull-on-start-is-off-infisicalpullonstart---this-boot-never-dials-the-vault-which-is-the-shipped-state) |
| Kasm wizard gone after install | the wizard only listens on `:3000` at first boot; after install, use `:4443` | [the entry](#kasm-wizard-gone-after-install---expected) |
| Kasm login console noise: manifest CORS, the OTS font error, the user-info logs | three lines beside the Kasm 401 that mean nothing; none of them is a proxy fault | [the entry](#kasm-login-console-noise-manifest-cors-the-ots-font-error-the-user-info-logs---harmless) |
| `dev-stack status` says `running`, never `healthy` | those four images are distroless - no shell, no `wget`, no `curl` - so `running` is the best state they can report | [the entry](#dev-stack-status-says-running-never-healthy---those-four-images-have-no-shell) |

## Stack bring-up

### `not a directory: Are you trying to mount a directory onto a file` -> missing compose bind-mount source

Cause: `docker compose` resolved `./proxy/homepage.conf` (or another file bind
mount) next to a compose file that did not have that file. Under `bazelisk run`
that file used to be the runfiles copy, which only holds `//:stack_data`.

Docker then created a directory at the source path and failed mounting it onto
nginx's `/etc/nginx/conf.d/default.conf`, which is a file in the image.

Fix: `homepage/**` and `proxy/*.conf` belong in `//:stack_data`, and the stack
runners prefer `BUILD_WORKSPACE_DIRECTORY` (the real checkout) so relative
mounts and bootstrap-issued `proxy/certs/` resolve there. Re-run from the stack
host:

```sh
bazelisk run //scripts:prod-stack -- up
```

The same command with `dev-stack` brings the dev project up. A leftover
`homepage-proxy` container from the failed create is recreated on that `up`.

A failed bind from an older runfiles compose file can also leave a **directory**
(or a root-owned file) at `homepage/assets/icons/evo-t1.svg` inside
`bazel-out/.../prod-stack.runfiles`. The next `bazelisk run` then dies before
the stack script starts; that spelling has its own heading below.

### `bind source path does not exist: /etc/timezone` -> the host ships no clock file

Cause: the `coder` service bind-mounts the host's `/etc/timezone` and
`/etc/localtime` read-only, and this host has no `/etc/timezone` to hand over.
That file is a Debian-derivative convention current releases retire: a Fedora,
Arch, or alpine-based host carries only `/etc/localtime`, and on Ubuntu 26.04
the tzdata postinst deletes the file as "Removing now unused /etc/timezone"
(`/var/lib/dpkg/info/tzdata.postinst:18-22`, gated at `:57-72` to an upgrade
from Debian trixie or older, from Ubuntu 25.10 "questing" or older, or from
tzdata earlier than 2025c-2). Nothing writes it back on that release - not that
postinst, not `tzdata.config`, not `dpkg-reconfigure tzdata`, which runs the
postinst as `configure <version>` (`/usr/sbin/dpkg-reconfigure:111-112`) and so
rewrites only the `/etc/localtime` symlink. Ask with
`ls -l /etc/timezone /etc/localtime`; that says which of the two is missing.

Both binds are there so `file("/etc/timezone")` in both `templates/*/main.tf`
reads the machine under the container and every workspace's agent env `TZ`
resolves from it, and each carries `bind: {create_host_path: false}` so a host
that ships neither gets a refused create instead of a root-owned **directory**
Docker invented at that path - on the host as well as in the container, where it
outlives `compose down` and misleads anything that later reads the host clock
off that path.

Fix: `bazelisk run //scripts:prod-stack -- up`, and the same `dev-stack` verb,
ask that question before the vault is dialed or compose runs, and need nothing
from you when the path is simply absent and the host still knows its own zone.
`host_timezone_bind_source` (`scripts/lib/host_state.sh`) takes the zone from
the `TZ=<zone>` pin in the env file when there is one - it is the same string
compose hands the service as `TZ` - and otherwise off the `/etc/localtime`
symlink, writes it into a one-line stack-owned file, and exports
`STACK_TIMEZONE_SOURCE` for the bind to read through
`source: ${STACK_TIMEZONE_SOURCE:-/etc/timezone}`. The container target is
unchanged, so `file("/etc/timezone")` still reads one zone name. That file is
named `timezone` and sits at `$HOST_TIMEZONE_FALLBACK_DIR`, else
`${XDG_STATE_HOME%/}/evo-t1-coder-stack`, else
`~/.local/state/evo-t1-coder-stack`.

So `TZ` in the env file does rescue a host that lacks the file: it is what the
stand-in is written from. Set it, re-run the same `up`.

What still refuses, and loudly, is what a stand-in would only disguise: the
path held by the root-owned **directory** the old short-form bind left behind,
a `/etc/localtime` whose target is gone, or a host that names no zone anywhere.
`host_clock_files_report` (`scripts/lib/host_state.sh`) says which of the three
before compose starts, `up` stops there with `compose up refused: ...`, and the
notes print the host remedy - the `sudo tee` line below for the missing file,
and `sudo timedatectl set-timezone Area/City` where a link is wanted, because
that command refuses a zone it cannot resolve while a hand-made `ln` at an
unverified name leaves a dangling `/etc/localtime`, and glibc answers UTC for
that. Writing the real file is the optional way to retire the stand-in, and it
is one line as root, ahead of the re-run:

```sh
printf '%s\n' America/Chicago | sudo tee /etc/timezone >/dev/null
bazelisk run //scripts:prod-stack -- up
```

The zone in that line is the one the check read off the host, so your run names
your own; a host whose clock config answers nothing prints `Area/City` there and
you substitute the real name. The `sudo ln -sfn` line for `/etc/localtime`
appears only when that zone names a real file under `/usr/share/zoneinfo`. A
host whose own clock is wrong is the `timedatectl` case instead: it repoints
`/etc/localtime`, and on this release it writes no `/etc/timezone`.

If `ls` showed a directory rather than nothing, that is the leftover of the old
short-form bind, and no stand-in is written over it: `sudo rm -rf /etc/timezone`
first, then write the file. A hand-run `docker compose up` still answers with the
daemon line this heading quotes, because outside the runners
`STACK_TIMEZONE_SOURCE` is unset and that bind names the real `/etc/timezone`.
That is deliberate: the daemon is the backstop for anyone who bypasses the
runners, and it is why `create_host_path: false` stays.

### `== Host reboot ==` and `systemd has this box scheduled to reboot` -> something already promised this host a reboot

Cause: `up` asks one question the compose file cannot answer, because the answer is not
in any file the stack owns. Two doors let a box running this stack be taken down from
under a bring-up or an agent session, and `host_reboot_scheduled_report`
(`scripts/lib/host_state.sh`) names whichever is open before compose runs:

- a pending scheduled shutdown, read from `/run/systemd/shutdown/scheduled` - the file
  `shutdown -r +30` and any GUI "restart later" leave behind;
- `Unattended-Upgrade::Automatic-Reboot "true";` **uncommented** in
  `/etc/apt/apt.conf.d`, which lets apt's unattended run reboot when it finishes. The
  shipped `50unattended-upgrades` carries that line commented with `//`, which is why the
  matcher ignores it.

The check is advice, never a refusal, and it prints nothing on a host that has promised
neither. Refusing `up` would be backwards: bringing the stack back is exactly what you
want to do on a box that has been rebooting.

To see the same thing by hand:

```sh
ls -l /run/systemd/shutdown/scheduled            # absent means nothing is pending
systemd-inhibit --list                           # who is holding shutdown and sleep
grep -rn Automatic-Reboot /etc/apt/apt.conf.d/   # // lines are the default, not a door
```

Cancel a pending one with `sudo shutdown --cancel`, and make the apt answer explicit so a
refreshed `50unattended-upgrades` cannot change it under you:

```sh
printf 'Unattended-Upgrade::Automatic-Reboot "false";\n' |
  sudo tee /etc/apt/apt.conf.d/99-no-autoreboot
```

**Neither of those closes the door this host actually came down through.** On
2026-11-29 a mybox boot lasted 18 minutes: `AptDaemon: CommitPackages() was
called` took ~200 packages (`systemd`, `udev`, `docker-ce`, `containerd.io`, `tailscale`),
and `systemd-logind: The system will reboot now!` fired 15 minutes later.
`unattended-upgrades` was not the actor - its `Automatic-Reboot` is commented out - and
`gnome-software` is not installed. The packages went in through **aptdaemon**, driven from
a desktop session, and `update-notifier` is the installed piece that drives it. logind
does not record who scheduled the reboot, so that attribution rests on AptDaemon's own
log line plus the fact that it is the only updater with a live session path.

Three levers, least to most firm, all reversible:

```sh
# 1. Stop the desktop notifier nagging, and the two timers that feed it.
gsettings set com.ubuntu.update-notifier no-show-notifications true
sudo systemctl disable --now update-notifier-download.timer update-notifier-motd.timer

# 2. Take PackageKit's unattended path away.
sudo systemctl mask packagekit.service packagekit-offline-update.service

# 3. Stop booting the desktop session that owns the whole update path. This box boots
#    graphical.target; Kasm already serves the browser desktop, so nothing in the stack
#    needs a local GNOME. Reverse it with `sudo systemctl set-default graphical.target`.
sudo systemctl set-default multi-user.target
```

Confirm what you are giving up before lever 3: `update-notifier` is a dependency of
`ubuntu-desktop-minimal`, and `aptdaemon` of `language-selector-gnome`, so prefer masking
over removing packages. `scripts/setup-host.sh` does not touch any of this - it is host
policy, and the operator's call.

### `FileAccessException` / `Permission denied` on `homepage/assets/icons/evo-t1.svg` -> leftover runfiles bind-mount

Cause: an older `bazelisk run` used the runfiles copy of `docker-compose.yml`, so
compose mounted `./homepage/assets/icons` from `bazel-out`. Docker then created a
directory where `evo-t1.svg` belongs, or the homepage container chowned those
files to root.

Bazel cannot recreate `prod-stack.runfiles` over that leftover,
and the stack script never starts, so a repair inside `prod-stack` cannot help.

Fix: recover from a shell, then re-run. `--repair` uses sudo when chmod is not
enough:

```sh
bash scripts/setup-host.sh --repair
bazelisk run //scripts:prod-stack -- up
```

`bazelisk run //scripts:prod-stack -- up` is the command that pair recovers with; the
`make prod-stack-up` (and `make stack-up`) shims run `--repair` before calling that same
target. Bare `bash scripts/setup-host.sh` repairs leftovers and then installs any missing
host tools. `bash scripts/setup-host.sh --check` lists leftover paths without writing.

### `error: .../.env not found` from `bazelisk run //scripts:dashboard-password` -> the runfiles copy has no working `.env`

Cause: an older target ran the runfiles copy of the script, so `$(dirname "$0")/..`
was the runfiles tree, and that tree ships only `//:stack_data`. The working `.env`
is untracked, so it exists only in the checkout, and the rotation reported a missing
file on a host that had one.

The path in the message tells the two apart: a
`bazel-out/.../dashboard-password.runfiles/...` path is this entry.

The same bug had:

- `pull-models` pulling its default list instead of the checkout's `OLLAMA_MODELS`
- `coder-agents` provisioning the compose placeholder `LITELLM_MASTER_KEY` instead of the
  checkout's
- `spark-configure` / `spark-verify` writing `sparks/` output into a tree Bazel
  recreates

Fix: those six CLIs (`dashboard-password`, `pull-models`, `coder-agents`,
`spark-verify`, `spark-configure`, `build-dev-image`) resolve the checkout with
`resolve_checkout` (`scripts/lib/common.sh`) before they read or write anything, so
they honour `REPO_ROOT` and the `BUILD_WORKSPACE_DIRECTORY` that `bazel run` names.

When nothing proves out - no candidate holds `docker-compose.yml` outside a
`bazel-out/`, `bazel-bin/`, `execroot/`, or `*.runfiles` tree - the run exits `5` with one
`error: unresolvable repo root: ...` line instead of half-running against a copy. Re-run
from the stack host:

```sh
bazelisk run //scripts:dashboard-password
```

The `first boot? run bazelisk run //scripts:bootstrap to create it` hint alongside it
means the checkout has no `.env` at all: that is the bootstrap path.

`DASHBOARD_ENV_FILE` points the rotation at another file and exists for test harnesses;
there is deliberately no flag for it, because a flag that names a file this CLI
overwrites is one mistype away.

### `Could not resolve host: github.com` -> Tailscale MagicDNS is the only nameserver

Cause: `/etc/resolv.conf` names only Tailscale MagicDNS (`100.100.100.100`).
Docker's iptables, and Kasm's privileged nested dockerd, can make that stub
unreachable.

When it is, **every** lookup dies, including `github.com`, so
`git pull` over HTTPS fails. This is host DNS, not GitHub auth.

On Linux, `bash scripts/setup-host.sh --repair`:

- writes `/etc/systemd/resolved.conf.d/evo-t1-public-dns.conf` (`DNS=1.1.1.1 8.8.8.8`)
- runs `sudo tailscale set --accept-dns=false`
- keeps MagicDNS for `ts.net` via `resolvectl` split-DNS

`--check` still writes nothing.

A checkout that does not yet contain that `--repair` (the usual case: `git pull`
is already failing) needs the same commands by hand, then pull:

```sh
sudo tailscale set --accept-dns=false
sudo mkdir -p /etc/systemd/resolved.conf.d
printf '[Resolve]\nDNS=1.1.1.1 8.8.8.8\nFallbackDNS=8.8.4.4 1.0.0.1\n' | sudo tee /etc/systemd/resolved.conf.d/evo-t1-public-dns.conf
sudo systemctl restart systemd-resolved
git pull
bash scripts/setup-host.sh --repair
```

`--check` prints which nameservers are in play and whether `github.com` resolves.

Other ways to keep a public resolver: add `1.1.1.1` / `8.8.8.8` as a global
nameserver in the Tailscale admin DNS page.

The same MagicDNS-only resolver is what makes Terraform inside the `coder`
container SERVFAIL `registry.terraform.io` (`127.0.0.11:53: server misbehaving`).

That spelling lives under "Terraform and the host `coder` CLI" below. Compose
pins public resolvers on `coder` so a template push does not wait on this host
fix.

## Model lane: Spark, LiteLLM, the agent backends

### `./.env: line 188: qwen2.5-coder:14b: command not found` from `bazelisk run //scripts:pull-models` -> the model list was being parsed as shell

Cause: that target used to read `.env` with `. ./.env`, so the shell parsed the
operator's file as code. An unquoted value that holds a space is a variable
prefix followed by a COMMAND, and `set -e` ended the run on that line before a
single pull:

```sh
OLLAMA_MODELS=qwen2.5-coder:32b qwen2.5-coder:14b
```

The word the shell says it cannot find is the second tag.

The same read would also have executed anything written on a line of its own in that
file, and it exported every other key there (`LITELLM_MASTER_KEY` included) into the
environment of the `docker exec` calls.

Fix: the target now reads the one key it needs through `env_get`
(`scripts/lib/common.sh`), which takes the line as text. Quoted and unquoted
values behave the same, and nothing else in `.env` reaches the pull.

A value that is not a model tag - a stray `;`, a leftover quote, a trailing comment - is
refused by name before the daemon is asked and before any of the ~35 GB
download starts:

```sh
bazelisk run //scripts:pull-models
```

### How do I know the IPEX-LLM server came up? -> look for `runners=[ipex_llm]`

- The `ollama` service is IPEX-LLM on the Arc 140T, not Ollama from a registry.
- `runners=[ipex_llm]` in its logs is that GPU backend confirming itself.

Stable stack (`prod-stack` addresses the `evo-t1-prod` project by default; name
`--project-name evo-t1-coder-stack` to read a stack brought up by hand under the
checkout folder's own project name):

```sh
bazelisk run //scripts:prod-stack -- logs --follow --tail 200 ollama
```

The same command aimed at the dev stack, so with `dev-stack` and its default
project name (`evo-t1-dev`):

```sh
bazelisk run //scripts:dev-stack -- logs --tail 200 ollama
```

- Flags are accepted before or after `logs`; `--project-name` and `--tail` move either
  way. Only `logs` takes trailing service names, and here that trailing word is the
  service to read.

### Grok agent mode makes no tool calls (it narrates and stops) -> an Arc alias served it

Cause: no Spark box was reachable, so the Arc answered, and the Arc path returns tool
calls as plain text.

#### Prove which backend answered

- Look at the dashboard's **Agent backend** card first: its per-box widgets go to error
  state while `agent` still answers.
- Probe that endpoint. The card reads the same URL: `AGENT_MODEL_URL` from `.env` when
  it is set, and otherwise box 2 composed from `SPARK2_HOST` plus `SPARK_HTTP_PORT`,
  which is what `spark-verify` prints as `spark2_openai` in its `--json` facts:

```sh
curl -sS "${AGENT_MODEL_URL:-http://${SPARK2_HOST:-localhost}:${SPARK_HTTP_PORT:-8888}/v1/models}" | head -c 200
```

- Check the whole fleet at once, from the checkout. `spark-verify.sh` takes `--json`
  and `--no-tests`; `--no-tests` skips the recipe's own probes (a 195k-token needle plus
  a 1/2/4/5-client sweep, minutes per box) and leaves the quick read-only check:

```sh
bazelisk run //scripts:spark-verify -- --no-tests
```

- Its host list comes from `SPARK_HOSTS` in the process environment, then the
  `SPARKn_HOST` keys in `.env`, then the host part of `SPARKn_OPENAI_URL` - in that
  order, which is why the default run needs no arguments. With none of them set it
  falls back to the placeholders `.env.sample` ships, `spark-1.lan spark-2.lan
  spark-3.lan`, which do not resolve.

  - Export `SPARK_HOSTS="host1 host2 ..."` only to check a fleet that `.env` does not
    name.
  - A `SPARKn_OLLAMA_URL` left over in `.env` from the era when a Spark box served Ollama
    is no longer read, so the box it names is simply absent from the fleet; the run
    reports that itself with a `warning:` line that names the key and the host, and the
    fix is to name the box with `SPARKn_HOST` or `SPARKn_OPENAI_URL`, or drop the key.
  - A host that does not answer is a skip, not a failure.

#### Pick a fix

Fix, one of these:

- Bring the TensorFold server up on the box. `<host>` is what `.env` names, and `--apply`
  writes the per-host override file that server runs:

```sh
bazelisk run //scripts:spark-configure -- <host> --apply
```

- Repoint `SPARK1_OPENAI_URL`, `SPARK2_OPENAI_URL` and `SPARK3_OPENAI_URL` in `.env`
  at a tool-capable OpenAI-compatible endpoint, then restart the proxy so it re-reads
  them. The stack runners have no `restart` subcommand, so this one stays a direct
  compose call:

```sh
docker compose -p evo-t1-coder-stack -f docker-compose.yml restart litellm
```

- Either way keep `SPARK_n_API_KEY` non-empty: `SPARK_1_API_KEY`, `SPARK_2_API_KEY`,
  `SPARK_3_API_KEY`. An empty key fails every request inside the proxy before it ever
  reaches the box.
- The `agent` -> `coder` fallback keeps chat answering while a Spark is down, which is
  exactly when tools disappear.

### The TensorFold log is full of warnings, or `resumed at 0` -> read the line shapes first

The server on each Spark box logs four shapes, and three of them are this stack's own
traffic rather than anything wrong with the box.

Read the shape before you reach for the box.

#### The four line shapes

- `[tensorfold] done chatcmpl-... prompt=58 ... effort=xhigh tokens=16 finish=length`
  followed by `warning: a reply reached max_tokens while still thinking, so its content
  is empty`: that is the LiteLLM proxy's health check, not a user.

  At the pinned tag the
  proxy sends the deployment's whole `litellm_params` through a real `acompletion`, so
  the lane's baked `reasoning_effort` rides along, and it asks for the default
  `health_check_max_tokens` of 16. A thinking reply cannot finish its reasoning in 16
  tokens, so it returns empty content and the server warns about it. The reply is a
  healthy 200 and the deployment stays in the pool.

- `info: prompt cache: 80693 tokens, resumed at 79747, kept 1; 12 states, 6289 MiB and
  0 MiB spare of 6465 MiB (hits ..., evicted ...)`: the box is out of prompt-cache room.
  `resumed at N` is how much of the prompt it did not have to recompute, so a healthy
  conversation logs a number just under `tokens`. `resumed at 0` means it recomputed the
  whole prompt: something evicted that conversation's state. Watch `evicted` and the
  state count rather than any one line.

- `[tensorfold] ended chatcmpl-... reason=client-left prompt=... after=Ns`: whoever asked
  hung up. A tiny prompt abandoned at around 81 s was a health check the proxy
  abandoned on its own probe budget; a huge prompt abandoned at around 400 s is a
  client with its own timeout, and it re-prefills from zero if it retries.

#### What evicts the prompt cache on this box

Two things on this stack cause the evictions, and both are tuned here rather than on the
box:

- Probe cadence. `health_check_interval`, `health_check_concurrency` and
  `health_check_staleness_threshold` in `litellm/config.yaml` decide how often every
  Spark deployment gets a real generation, and they ship at `120`, `2`, and `900` --
  where the interval used to sit at LiteLLM's own default of 300 s.

  - 120 s is the floor the measurement allows, not a taste: at 30 s across five
    deployments a round was putting more probes on a box than user requests, and each one
    took a prompt-cache state from a conversation.
  - A probe is a real completion -- the deployment's whole `litellm_params` through
    `acompletion` at the default `health_check_max_tokens` of 16 -- and the four probes
    queued behind a long turn were dropped by the proxy's own health-check timeout at
    about 81 s, which is the same `reason=client-left` shape as the line above.
  - The cap itself is 60 s (`HEALTH_CHECK_TIMEOUT_SECONDS`, `constants.py:1557`), read per
    deployment (`health_check.py:530`), so the queue in front of the probe is the plain
    reading of the gap between that cap and the 81 s the log shows - the drop time is what
    was seen, the queue is inference.
  - A box merely busy enough to stall a 16-token probe past that drop is what keeps the
    floor here: `health_check_ignore_transient_errors: true` is what now stops one slow
    408 or 429 probe from also pulling that box off the fleet for a cycle
    (`proxy_server.py:3971-3974`, `:4002-4006`), but the probes still cost a
    prompt-cache state each, so nothing goes lower.
  - Read the period as one sweep *plus* the interval, not as the interval: the loop sleeps
    after a sweep finishes, and a sweep is the 38 deployments that did not opt out through
    the concurrency-2 gate. If the warnings come back every few seconds, that interval is
    the first key to look at.
  - What the filter those probes feed actually excludes, and what to check when it stops
    excluding, is under `A Spark box is powered off and still getting traffic`
    below.

- The 195k needle. `//scripts:spark-verify` runs the recipe's `needle.py --length 195000`
  as the window proof, and a 195k prompt the server has never seen is the largest single
  eviction on the box. It now skips itself while `/health` reports `live.connections`
  above zero, so it does not land on a box that is serving:

```sh
bazelisk run //scripts:spark-verify -- 10.0.0.5            # needle waits for a quiet box
bazelisk run //scripts:spark-verify -- --needle 10.0.0.5   # force it: the box goes quiet first
```

  The window is still read passively on every run without the needle, from the server's
  own startup lines (`context_pairs` and `startup_estimate` in the report), so a box
  quietly rebuilt with a shorter window is still visible; the needle is the active
  confirmation of it.

  `--no-tests` skips all four recipe probes for a quick read-only
  pass, and that is what `//scripts:bootstrap` runs.

### A Spark box is powered off and still getting traffic -> cooldown cannot see a refused connection, the health filter can

#### Why a cooldown cannot fire here

Cause: the exclusion people reach for for this is the one that cannot fire on the failure
a down box actually raises. `_is_cooldown_required` returns False the moment the exception
text contains `APIConnectionError` (`litellm/router_utils/cooldown_handlers.py:223`,
`ignored_strings`).

All three of these surface as that exception:

- a closed port
- a dead engine process
- a TensorFold box that refuses with the status-less `NoRoom` value

So no `allowed_fails` number and no `cooldown_time` cools a box that is simply gone --
which is why `litellm/config.yaml` ships no `allowed_fails` key at all, and why
`cooldown_time: 60` is there for the other failure: a box that answers HTTP and returns
real 5xx.

#### What is measured here, and what is read from code

Say which half of this entry is measured.

The half that is: with
`enable_health_check_routing: true` a box that answered HTTP 500 to client traffic
received zero client requests in the sample window, against several with the flag
removed and `allowed_fails: 40` / `cooldown_time: 5` restored - zero against
several, from a throwaway three-box harness that a reviewer re-ran with its own
containers.

The refused-connection half, which is what this entry is named for, is
read out of the two code paths above rather than measured: the harness's
`docker stop` phase cannot show anything, because a stopped container logs nothing
in either arm.

#### The health filter needs both halves running

What pulls a down box out is the health filter, and it needs both halves of it running:

- `enable_health_check_routing: true` in `general_settings`. Without it,
  `_async_filter_health_check_unhealthy_deployments` (`router.py:14137`) is a no-op at
  `router.py:14153`, and `async_get_available_deployment` (`router.py:13041`) hands
  least-busy the whole list.
- A live probe loop: `background_health_checks: true` plus `health_check_interval` above
  zero.

  - An interval that is unset or 0 returns from the loop before it starts
    (`proxy_server.py:4071`) and starves the state the filter reads.
  - A router-wide `allowed_fails_policy` with `background_health_check_model_groups`
    unset switches the filter off a third time (`router.py:14161`), which is why no such
    policy sits in this config.

#### Why least-busy prefers the dead box

That is also why the picker needed the filter at all. `least-busy` raises its in-flight
counter before the call and gives it back on the failure hook, and `_least_busy` returns
the FIRST deployment at the minimum (`router_strategy/least_busy.py:83`, `:120`, `:129`,
`:143`), so a box that refuses everything sits at zero and an unfiltered least-busy
prefers it over a healthy box.

"Off but still getting traffic" is the expected shape of
routing with the filter off, not a bug to chase on the box.

#### Confirm it in this order

- Who does the router hold right now? `GET /health` with the master key answers it, and
  because `background_health_checks: true` ships here the handler returns the cached
  probe results (`_health_endpoints.py:1218`) rather than firing a fresh generation at
  every deployment -- an operator's read of this endpoint costs the fleet nothing.

  - Each entry carries `model_id`, which is the per-box deployment id the config names
    (`agent-spark-1`, `agent-swarm-spark-2`, ...), plus `api_base` and
    `exception_status`, and the payload totals them as `healthy_count` /
    `unhealthy_count`.
  - Narrow one box with `?model_id=agent-spark-2` or one lane with `?model=agent-swarm`.

  On the stack host, with the `LITELLM_MASTER_KEY` the container itself runs with:

```sh
curl -s -H "Authorization: Bearer $LITELLM_MASTER_KEY" \
  http://127.0.0.1:4000/health | python3 -c 'import json,sys; d=json.load(sys.stdin); print("healthy", d.get("healthy_count"), "unhealthy", d.get("unhealthy_count")); [print(" ", e.get("model_id"), e.get("api_base"), e.get("exception_status")) for e in d.get("unhealthy_endpoints", [])]'
```

  A box you know is off sitting in `unhealthy_endpoints` while its two siblings are in
  `healthy_endpoints` is the filter doing its job. It in `healthy_endpoints` too is
  most often the loop not running -- read the two `general_settings` keys above before
  you read the box.

  One innocent case is a restart or a redeploy of the proxy: no Redis is configured for
  this proxy, so the marks live in one process
  (`router_utils/health_state_cache.py:32-36`) and every restart clears them until the
  first sweep finishes, with nothing logged on the filter's fail-open exits.

  Right after a deploy `healthy_endpoints` can list a box you know is off; read
  `/health` again a cycle later before you conclude anything.

- Is the process itself answering? `/health/liveliness` needs no key at all
  (`_health_endpoints.py:1938`), which is what the compose `healthcheck:` dials. `/health`
  is behind `user_api_key_auth` (`_health_endpoints.py:1110`), so it needs the master key
  and is not a liveness probe.

- Do not read the proxy log for this. The probe loop writes its own lines through
  `verbose_proxy_logger`, so the sweep and the cooldowns it takes are DEBUG-level and a
  healthy-looking log proves nothing.

  - The one line that does reach the default level is
    `background_health_check_cycle_duration_exceeded_interval`
    (`proxy_server.py:4212-4214`), a WARNING that fires when one sweep alone outruns
    `health_check_interval` -- it appeared in a measurement run with the interval at 15
    s.
  - Nothing in this repo measures the sweep at the shipped 120 s, so read the line as
    arithmetic rather than a settled all-clear: the sweep covers the 38 deployments that
    did not opt out, pushed through the concurrency-2 gate, so roughly 16 sequential
    rounds, and a mean probe over about 8 s crosses the interval.
  - Treat it as a reason to raise the interval, not to chase the box. What 120 s does buy
    is that cycles cannot stack: the sleep sits after the sweep (`proxy_server.py:4234`)
    and concurrency 2 is a hard cap.

  `bazelisk run //scripts:prod-stack -- logs --tail 200 litellm | grep -i 'cycle_duration_exceeded'`
  is the grep worth typing; the loop's own lines need the proxy started with
  `--detailed_debug`.

- `/v1/models` is not the read people try first: it lists the 20 model *aliases*, not the
  deployments under them, so a box that has been filtered out is invisible there and the
  alias still appears.

- Is the filter still believing its state, or has it failed open? It returns the whole
  candidate list when the state is missing, when it is older than
  `health_check_staleness_threshold`, or when filtering would leave nothing to route to.

  - That threshold is the fail-open window: at the shipped `900` s a deployment that drops
    out of the probe list altogether -- renamed, or removed from the config while the
    proxy keeps running -- is believed dead for at most 15 minutes and then takes traffic
    again.
  - The vendor default is 600 s whatever the interval says, because it is computed from a
    constant (`router.py:993`), so the two keys move together or the filter fails open
    before the next sweep.

#### Separate a sick proxy from a sick box

Then separate a sick proxy from a sick box, because each has its own fix.

The `litellm` service carries a compose `healthcheck:` that dials the proxy's own
unprotected `/health/liveliness` with the image's interpreter -- the image ships no
`curl` and no `wget` -- every 30 s, with `retries: 3` and a `start_period: 60s` that
covers the config import and the 47 deployments built before uvicorn binds:

```sh
bazelisk run //scripts:prod-stack -- status
docker compose -p evo-t1-coder-stack -f docker-compose.yml ps litellm
docker inspect --format '{{.State.Health.Status}}' \
  "$(docker compose -p evo-t1-coder-stack -f docker-compose.yml ps -q litellm)"
```

- `note:` the daemon restarts a container that *exits*, and not one that goes unhealthy.
  `restart: unless-stopped` is what recovers a crashed proxy; the probe buys visibility
  (`(unhealthy)` in `status` and in `ps`, the last three probes in `docker inspect`, the
  event Alloy ships to Loki) and a `service_healthy` wait nothing here takes -- `hermes`
  deliberately keeps `condition: service_started`, because compose waits indefinitely for
  a healthy condition and a probe that stops passing would hold the host assistant down
  with the proxy.
- `ok:` liveliness answering `I'm alive!` with no container `unhealthy` anywhere means the
  proxy is fine and the reads above are the ones to believe.

  A box that answers `/v1/models` on its own port is still not a box the router will use,
  and that distinction is what `//scripts:spark-verify` settles, from the stack host:

```sh
bazelisk run //scripts:spark-verify -- 10.0.0.5
```

#### Recovery

Recovery needs no operator action once the box answers again: the next green probe
overwrites the mark with `is_healthy: True` (`health_check.py:683`), and the same
loop is what notices, so a box that comes back on its own is eligible again inside
roughly one sweep plus `health_check_interval`.

Eligible is the precise word: the
cooldown entry that same loop wrote for the box has to expire on its own
(`cooldown_time`), and every failing cycle re-arms it, so the first turn back can
still land on another box.

What an operator does do is fix the box -- power,
the TensorFold server, `bazelisk run //scripts:spark-configure -- <host> --apply` -- or,
when the container is the sick half, restart it so it re-reads the config:

```sh
docker compose -p evo-t1-coder-stack -f docker-compose.yml restart litellm
```

While every Spark is unreachable the `agent` group hops to `coder` on the Arc, which is
why a fleet that answers at all can still be answering badly; see the fallback chain in
`docs/litellm-routing.md`.

### Sessions log `compact failed: exceeded wall-clock budget 300s (runaway generation)` -> a compaction stream that never sent a token, bought three times

Cause: the auto-compaction summary hung before its first token and nothing abandoned it.

The CLI's 300 s wall-clock budget does not abort a call in flight - it is evaluated only
after the response returns - so at 300 s its entire effect was to reject a summary that
had already streamed in and make the session generate it again.

Meanwhile the proxy
re-dispatched every hung attempt to the same session-pinned Spark box, so one hang cost
up to three `request_timeout` periods. Both halves are fixed here.

#### Prove the recurrence first

- Prove recurrence before you touch anything. The events are in each session's
  `updates.jsonl`, so one pass over the store counts attempts against outcomes. The
  store rides the owner's `grok-sessions-<owner-id>` volume (`shared` mode), so run
  it where the sessions are (inside a workspace), and leave the `~/.grok/sessions`
  path %-escaped as the CLI wrote it:

```sh
grep -rho --include=updates.jsonl \
  '"sessionUpdate":[[:space:]]*"auto_compact_[a-z]*"' ~/.grok/sessions |
  sort | uniq -c
```

  Read `auto_compact_failed` against `auto_compact_started`: failures climbing day over
  day, or a started event with no matching finish, is the recurrence this entry answers.
  The store's own counts move with every run and with every owner's volume, so read them
  from the two commands above rather than trusting a tally this page carried once - what
  this entry pins is the shape of the fault, not the count.

- Which sessions, worst first, with the same `head` cap so a busy store stays readable:

```sh
grep -rc --include=updates.jsonl \
  '"sessionUpdate":[[:space:]]*"auto_compact_failed"' ~/.grok/sessions |
  awk -F: '$NF+0 > 0 {print $NF, $0}' | sort -rn | head -5
```

#### What the measurements showed

Each link in the chain, measured:

- Auto-compaction always fired at about 75 per cent of the 262144-token window, the
  setting in force when this was measured: all 124 `auto_compact_started` events carried
  `tokens_used` between 196,636 and 214,585. Both template twins now ship
  `[session] auto_compact_threshold_percent` at 70, so a future sweep measures the
  events firing at a lower point than this.
- The summary call rides the **session model**, the `agent*` thinking family, and
  inherits its output ceiling: captured on the wire as `max_tokens: 32768` when this was
  measured, alongside 25 tool schemas and the workspace's `x-litellm-session-id` affinity
  header. The Spark and turbo lanes now carry `max_completion_tokens = 73728`, so a capture
  today shows that figure instead.
  `[models] session_summary` is **not** that lane - it serves titles and the session
  recap.
- In every one of the 79 wall-clock failures no first token ever arrived. Successful
  compactions do stream: their `elapsed_ms` spans 107 s to 1915 s, and 18 of the 36 ran
  past 300 s, which is the summary the budget was discarding.
- Nothing on the client aborts the hang. `signals.json` reports `inferenceIdleTimeouts`
  at 0 or 1 across the failing sessions, and no hung call was ever cut off at the idle
  deadline, so `inference_idle_timeout_secs` (then 1200 s) is not on this path.
  - The key
  now ships at 1800 s in both template twins, which does not put it on this path either:
  the CLI still does not apply it to compaction. Reproduced directly: with an upstream
  held open and no byte sent, the CLI was still waiting at 3000 s.
- The only live bound was the proxy's `request_timeout: 1200`, multiplied by every
  attempt. Observed failure durations were 1366 s, about 2400 s and 3465 s - the deadline
  honoured once, twice and three times.
- Those re-dispatches came from this repo's own config. At the pinned tag
  `ghcr.io/berriai/litellm:v1.114.2` a stream that dies before its first chunk raises
  `MidStreamFallbackError`, which subclasses `ServiceUnavailableError`
  (`litellm/exceptions.py:1114` at that tag), and `get_num_retries_from_retry_policy` walks the
  exception MRO most-specific first, so it lands on `ServiceUnavailableErrorRetries` and
  never reaches `DefaultRetries`.
  - A hung request never cools the box either: cooldown
  hard-excludes any exception whose string contains `APIConnectionError`, and
  `_deployment_ids_to_skip_on_retry` only skips deployments that answered a non-retryable
  int status code.
  - Under the workspace-wide `x-litellm-session-id` pin every attempt
  therefore returned to the same saturated box.

#### Land the fix

What the fix changed, and how to land it:

```sh
grep -n 'ServiceUnavailableErrorRetries\|DefaultRetries' litellm/config.yaml
```

- `ServiceUnavailableErrorRetries` is 0, not 2, on each of the eleven Spark lanes
  (`agent`, `agent-low`, `agent-medium`, `agent-xhigh`, `agent-swarm`,
  `agent-swarm-high`, `agent-swarm-low`, `agent-explore`, `agent-review`,
  `agent-xhigh-fast`, `agent-swarm-fast`): one attempt for a dead stream,
  so a hung request is bounded at 1200 s instead of up to 3465 s.

  `DefaultRetries: 2` is untouched on purpose - TensorFold's `NoRoom` refusal arrives as
  `APIConnectionError`, which is absent from `_RETRIES_BY_EXCEPTION_TYPE`, so that walk
  falls through to `DefaultRetries` and keeps its two attempts. The proxy reads the file
  at boot:

```sh
docker compose -p evo-t1-coder-stack -f docker-compose.yml restart litellm
```

- Both `templates/*/main.tf` twins carry `GROK_COMPACTION_WALL_CLOCK_SECS = "1200"` in
  the agent `env` merge, next to `GROK_MAX_MCP_OUTPUT_BYTES`.
  - The CLI reads that budget
  from the environment only (resolver
  `crates/codegen/xai-grok-shell/src/util/config/resolve/compaction.rs`, remote-settings
  key `compaction_wall_clock_budget_secs`); no TOML table accepts it, so a line pasted
  into `grok-config.toml` is silently ignored, the same trap `[mcp] max_output_bytes`
  already documents.
  - It is honoured: setting it to `1` makes `/compact` fail with
  `exceeded wall-clock budget 1s`.
  - Push, then stop and start the workspace so the new
  agent env lands:

```sh
bazelisk run //scripts:push-template
```

#### What the fix leaves alone

What it deliberately does not do:

- It does not stop the upstream from hanging. It stops the hang being bought three times,
  and stops a finished summary being thrown away.
- `TimeoutErrorRetries: 0` would not help: the hang never becomes a `litellm.Timeout`.
- `ServiceUnavailableErrorRetries` is the only one of the two that can be zeroed; zeroing
  `DefaultRetries` breaks the `NoRoom` contract above.
- The lever, now pulled: `[session] auto_compact_threshold_percent` ships at 70 in both
  template twins, so auto-compaction fires near 183,500 tokens rather than the 197k-214k
  these events measured, and the ~200k-token summary input shrinks with it. The store
  shows no size threshold separating failure from success - the successes reach the same
  197k-214k range - so this is a load reduction, not a proven cure. Re-run the first
  command above to measure whether the ratio moved.

### A summary on `agent-xhigh-fast`, `agent-swarm-fast`, `agent-turbo` or `deep-chat` still takes minutes -> the fast-compaction hop did not fire

Cause: the hop is a proxy behaviour, not a client one, and it needs four things true in the
same moment. With any one of them false the summary stays on the box the session is on
exactly as it did before the hop existed - the 107 s to 1915 s measured above - and that
is the slow path, not a fault.

The Grok Build CLI has no compaction-model key, so there is nothing
client-side to point elsewhere: the alias the session started on is the whole decision, and
`[models] session_summary` is still not the compaction lane (see the entry above).

The decision lives in `litellm/compaction_router.py`, and the five `EVO_T1_FAST_COMPACTION*`
knobs named below are read there and nowhere else.

#### Read the proxy's own line first

Start with the proxy's own line for the call:

```sh
bazelisk run //scripts:prod-stack -- logs --tail 200 litellm | grep -m3 'compaction router:'
```

`compaction router: moved a summary call from agent-xhigh-fast to compaction-spark` is the
hop firing, once per summary, onto the tier it landed on: `EVO_T1_FAST_COMPACTION_TARGET`
when it names a group, otherwise the arriving lane's own family - `compaction-spark` for
a Spark lane, `compaction-turbo` for a turbo lane, each degrading to `agent-low` then
`coder` when its own group is down - or `EVO_T1_FAST_COMPACTION_SPARK_TARGET` for one
above the guard (default `agent-low`).

#### When no line appears at all

No line at all is one of these:

- **Not a compaction lane.** The hop is armed by the alias alone, so a session on
  `agent`, `agent-xhigh` or `agent-swarm` compacts on Spark by design, and a lane the
  family map holds no entry for - the Arc and bench groups - stays where it was sent.
  The groups allowed to hop are `EVO_T1_FAST_COMPACTION_LANES`, default
  `agent-xhigh-fast,agent-swarm-fast,agent-turbo,deep-chat`.
- **The kill switch.** `EVO_T1_FAST_COMPACTION` ships on, and `0`, `false`, `off` or `no`
  stops the hop on every lane at once.
  - A value that is none of those and none of `1`,
  `true`, `on`, `yes` also leaves it off, with one
  `compaction router: EVO_T1_FAST_COMPACTION=... is neither on nor off` warning per
  distinct value: a typo'd off is read as off.

  - Compose gives each of the five keys its
  default in `docker-compose.yml`, and the value in force is the one interpolated from the
  env file when the container was created, so a stack that was already up when someone set
  the key is still running the old one. Clear the key (or set it back to `1`) and recreate:
  a `restart` keeps the old environment.

```sh
bazelisk run //scripts:prod-stack -- up
```

- **Not the summary call.** The CLI appends its instruction as the last turn, and the hook
  reads it there: one of the two asks the CLI sends, from a `user` or `system` role, in a
  turn no longer than the instruction itself. It does not read the system prompt, which
  rides every turn of the session, so a rulebook that quotes the sentence cannot move an
  ordinary turn.
  - A request that merely mentions one of the two asks is not a compaction
  call and stays on its lane.
- **Too big for its tier, and the Spark tier was blanked.** The estimate covers the whole
  request, the tool schemas included, and charges a base64 payload and a non-ASCII reply at
  their own denser rates rather than the prose rate; anything above
  `EVO_T1_FAST_COMPACTION_INPUT_LIMIT` (default 24000) goes to
  `EVO_T1_FAST_COMPACTION_SPARK_TARGET` (default `agent-low`) instead: a model answers
  inside the window it declares, and Ollama would clamp an oversized input rather than
  fail it.
  - Raising that key does not push the guard past a group's own window: the fork takes
  the smaller of the key and the `max_input_tokens` the target group declares in
  `litellm/config.yaml`, so with `EVO_T1_FAST_COMPACTION_TARGET` blank - `compaction-spark`
  and `compaction-turbo` both declare 262144, above the key -
  `EVO_T1_FAST_COMPACTION_INPUT_LIMIT=100000` becomes the guard
  with no fork, while naming `compaction-fast`, which declares 32768, still forks at
  32768 and logs one
  `compaction router: EVO_T1_FAST_COMPACTION_INPUT_LIMIT=100000 is above the 32768 tokens
  config.yaml declares for 'compaction-fast'; forking at the declared window instead`.
  - A target group that declares no `max_input_tokens` at all leaves the key whole, and says
  so once with `compaction router: 'compaction-fast' declares no max_input_tokens in
  config.yaml; forking at EVO_T1_FAST_COMPACTION_INPUT_LIMIT alone` - that line is the
  signal to go declare the window, because it is the one state where the fork can still
  hand an oversized summary to a model that reads it clamped.
  - A shipped auto-compaction arrives near 183,500 tokens on either family's lane, so the
  Spark tier answers it either way. Blank that key, or name the lane the call arrived on,
  and an oversized summary stays on its lane at the lane's own
  thinking level - the pre-hop behaviour, and the one case where the 107 s to 1915 s above
  is the documented limit of the feature.
  - A summary that comes back short of the history it should cover has one remaining path
  that explains it: with all three Sparks cooled, the fallback chains end at `coder` -
  `agent-low: ["coder"]` for the oversized tier, and the same for the pair's own chains -
  and that Arc group answers from an input Ollama clamps down to its 32k window.
  - That is every Spark
  lane's standing last resort rather than a defect of the hop, and
  `bazelisk run //scripts:prod-stack -- logs --tail 200 litellm` carries the health lines for
  that window - the `fallbacks:` block of `litellm/config.yaml` is the map it followed.
  - Blanking works only because compose passes that key as `${VAR-default}`: the colon form
  substitutes its default for an empty value too, and the parked tier comes back.
- **The tier names a group nobody declared.** Neither target is validated by LiteLLM, so the
  hook checks both against the `model_name:` entries in `litellm/config.yaml` and refuses a
  name that is not among them, with one `compaction router: target ... is no model group in
  config.yaml` warning per call. A typo there therefore looks like a hop that never fires
  rather than a summary that hard-fails. `grep -E '^  - model_name: ' litellm/config.yaml` is
  the list of legal answers for both keys.

#### When it moved but stayed slow

A summary that moved and still came back slowly is the fallback rather than the hop: each
fast lane degrades to the lane it is the twin of (`agent-xhigh-fast` to `agent-xhigh`,
`agent-swarm-fast` to `agent-swarm`), and a twin is not in the lane list, so a session that
lost its own group to a cooldown takes its summary back to a Spark with it. That is the
alias-health case further down this page.

### `Response truncated: The model hit its output limit.` on the turbo lane -> the declared window is wider than the box's real one

Cause: the vLLM box behind `agent-turbo` is still serving `max_model_len: 131072`, and the
declaration reads 262144. `litellm/config.yaml` declares
`max_input_tokens: 262144` for `agent-turbo`, and the workspace template renders
`context_window = 262144` and `max_completion_tokens = 73728` for that lane, a prompt
budget of 262144 minus 73728, 188,416. vLLM clamps prompt plus completion to the window the
server actually started with, so a prompt that fits the declaration and overruns the stale
box leaves the box no room to finish, and the response ends with `finish_reason: length`,
which the CLI reports as the truncation line above. The session that hits it is the one
pinned to `agent-turbo`: a pinned parent holds its conversation on this box, and its
context is the one that grows.

The mismatch is closed, and the agreement is what stops the truncation. The declaration and
the box agree at 262144: auto-compaction fires near 183,500, 0.70 of the declared window,
while the box clamps the prompt at 188,416, and 183,500 plus the 73728 completion budget is
257,228, under the 262144 the box serves. The summary leaves before the clamp is reached.

Measured 2026-12-21 on the stack host, across the restart that closed it, and on the weights
that box served then, `Qwen3.8-27B-NVFP4`: the block below is a transcript of those runs and
not of the checkpoint the box serves now, and the `model` string in both `status` lines is
that id, which `//scripts:bench` reads off the box's own `/v1/models` rather than out of any
config (`scripts/bench.sh:18`). Each command is its own invocation and prints its own counters,
so both halves are recorded separately:

```text
before, bazelisk run //scripts:bench -- status:
  ok: box turbo UP -- alias agent-turbo, model /models/Qwen3.8-27B-NVFP4, ctx 131072, /v1/models 200, /health 200
  summary: 3 ok, 0 warnings, 0 failed
before, bazelisk run //scripts:bench -- verify turbo:
  error: box turbo: agent-turbo declares max_input_tokens 262144 and the box reports a window of 131072 -- a prompt between the two routes here and comes back truncated rather than refused
  summary: 1 ok, 0 warnings, 1 failed
after, bazelisk run //scripts:bench -- status:
  ok: box turbo UP -- alias agent-turbo, model /models/Qwen3.8-27B-NVFP4, ctx 262144, /v1/models 200, /health 200
  summary: 3 ok, 0 warnings, 0 failed
after, bazelisk run //scripts:bench -- verify turbo:
  ok: box turbo: agent-turbo declares 262144 tokens and the box reports the same window
  summary: 2 ok, 0 warnings, 0 failed
```

Nothing in the config changed between the two: the restart is what moved the window the box
reports from 131072 to 262144. A box still serving the shorter window answers UP in `status`
and fails `verify`, so `verify turbo` is the half of the pair that settles the question.
The window the rule is about did not move with the checkpoint: the box serves
`Qwen4-35B-A3B-NVFP4` at the same 262144
(`github.com/toxicoder/proxmox-lxc-qwen-rtx5090`), so what changed on the swap is the `model`
string `status` prints, not the window `verify` compares.

#### Why auto-compaction does not catch it

Auto-compaction keys to the declared window and never reads the box, so it cannot see a
mismatch between the two. The 70 per cent guard arrives near 183,500 tokens, 0.70 of the
262144 declaration, far above what a box still serving 131072 can take: a conversation
pinned to this lane is truncated at the box's clamp long before compaction fires, which is
the shape the original report measured. Matching the declaration to the short window instead
drags that threshold down with it, to near 91750 on a 131072 declaration, which is what
made the lane compact so early. Raise the box instead and both halves meet at 262144.

#### Prove the mismatch first

`bazelisk run //scripts:bench -- verify turbo` compares the window the config declares for
the alias against the window the box reports through its own `/v1/models` answer. With both
at 262144 it passes:

```text
ok: box turbo: agent-turbo declares 262144 tokens and the box reports the same window
```

A box still below the declaration reports the mismatch this entry names:

```text
error: box turbo: agent-turbo declares max_input_tokens 262144 and the box reports a
       window of 131072 -- a prompt between the two routes here and comes back truncated
       rather than refused
```

`bazelisk run //scripts:bench -- status` prints the box's figure passively as `ctx 262144`
on the `box turbo UP` line, and that measurement is the authority every declaration here is
checked against. "Between the two routes" is the exact state the error names: a prompt large
enough to reach the box, small enough that the declaration lets the request through, so it
is served clamped instead of refused.

#### The fix that landed: declare the window the box is required to serve

The declaration reads the window the box is required to serve, 262144. The figure moved
twice before this change re-declared it: `9bb6d647` ("fix: declare the turbo box's measured
131072-token window") matched it to the shorter window the box then measured, `2b1de91a`
and PR #249 raised it to 262144, and `e5ffc3ce` ("fix: declare the turbo lanes' measured
131072-token window") reverted that raise, leaving the lanes at the measured 131072.
Every file that carries a turbo-family window moves with it, so a future re-declare works
from this list, in the three groups that drift differently.

The declarations, which are what changes what a session may send:

- `litellm/config.yaml` -- `max_input_tokens` for the `agent-turbo`, `deep-chat`, and
  `compaction-turbo` groups
- `templates/workspace/grok-config.toml.tftpl` and
  `templates/devcontainer/grok-config.toml.tftpl` -- `context_window` for the
  `[model."agent-turbo"]` and `[model."deep-chat"]` blocks
- `scripts/coder-agents.sh` -- the `agent-turbo` and `deep-chat` rows of
  `CHAT_MODEL_ROSTER`
- `.env.example` and `.env.sample` -- the `EVO_T1_FAST_COMPACTION_INPUT_LIMIT` pairing,
  98304 of the 262,144 window, which leaves 163,840 free for the reply and the next turn

The pins, which go red on their own when a declaration drifts:

- `tests/bats/litellm-config.bats`, `tests/bats/grok-profile.bats`,
  `tests/bats/coder-agents.bats`, `tests/bats/bench.bats`, and
  `tests/python/test_compaction_router.py`

The prose, which drifts silently because nothing reads it:

- `README.md`, `docs/litellm-routing.md`, `docs/config-updates.md`,
  `docs/coder-templates.md`, `docs/grok-build-and-agents.md`, this page, and
  `hermes/skills/model-routing/SKILL.md`, plus the create-form comments in
  `templates/workspace/main.tf` and `templates/devcontainer/main.tf`

Then apply the re-declare and prove both halves. The pins answer for themselves:
`bazelisk test //:test-fast`. The box answers for the declaration:
`bazelisk run //scripts:bench -- verify turbo`. The prose has no gate, so sweep it by hand.
The sweep is a starting list, not a work list: most of its hits are Spark contrasts, the
historical cause above, or the restart path below, and the ones to act on are the few that
state a turbo window as the current figure.

    grep -rni '262144' --include='*.md' --include='*.tftpl' . | grep -i turbo

The turbo family now carries the same window every other lane declares: 262144, its
auto-compaction near 183,500, and a prompt budget of 262144 minus the 73728 completion
budget, 188,416. A declaration matched down to a shorter box window gives the lane that
box's clamp and its own lower threshold in exchange, which is the trade the measurements
above record.

#### Recovering a box still at 131072: restart it at 262144

The turbo box is a separate vLLM machine this repository's scripts do not manage, so a
restart is an operator action on that box, and the declaration already reads 262144. A box
still serving `--max-model-len 131072` is the stale state this entry describes, and the
restart is what brings it back to the window every declaration here is checked against.
Change only the window flag and leave every other serving argument as it is:

1. Read the running command so the flag is changed in place, not guessed:
   `ps -eo pid,args | grep '[v]llm serve'`
2. Restart the server with `--max-model-len 262144` in place of the shorter value, keeping
   the served model, the port, and every other flag.
3. Confirm the box reports the wider window: `bazelisk run //scripts:bench -- status`
   should read `ctx 262144` on the `box turbo UP` line.
4. Raise any file still carrying the shorter figure, in every file listed above, then
   confirm the pair agrees: `bazelisk run //scripts:bench -- verify turbo` reads

   ```text
   ok: box turbo: agent-turbo declares 262144 tokens and the box reports the same window
   ```

With the box at 262144 the prompt budget is 262144 minus 73728, 188,416, so auto-compaction
near 183,500 fires before the ceiling and the truncation cannot recur. The risk is the
box's GPU and KV-cache headroom: a longer window holds more cached state per live stream,
so watch the box for eviction or OOM under a full fan-out after the restart.

### Coder Agents chat refuses every prompt, or its model dropdown is empty -> no model config

Cause: that chat has no model config on this deployment, so there is nothing to route to.

#### Run the seeder

- First run this to see the plan, then run it again without the flag to apply it:

```sh
bazelisk run //scripts:coder-agents -- --dry-run
```

```sh
bazelisk run //scripts:coder-agents -- --apply
```

- After a `stack up`, the seeder that runs it in the background keeps its output in
  `${TMPDIR:-/tmp}/coder-agents-seeder.log` (the `note:` line names the path). A chat
  that never got wired usually means that file holds a `skipped:` line: no coder
  container yet, no db container, or nobody had registered when the stack came up.
  Re-run the command above once the stack is up and somebody has signed in.

- It skips while the coder or db container is down, or nobody has registered yet, and
  re-running it repairs a provider that drifted and moves a model pin whose alias has
  since gone unhealthy.

#### Read the closing warnings

- The closing summary counts the auxiliary lanes that carry a pin. A `warning:` naming a
  lane means that lane falls back to Coder's own pick, and `title_generation` and
  `compaction` are the two an operator notices first: conversations stop getting titles,
  then a long one stops at the compaction threshold. Re-run `--apply` once the alias
  behind that lane answers.

- A `warning:` that a stored model config is disabled, is not the default, or compacts
  against the wrong window names a row this script found already in place. It reads
  before it writes and this surface has no PATCH, so the correction is the one click in
  Admin -> Experiments -> Agent Chat the line names.

A chat that starts but narrates instead of calling tools is the no-Spark case above.

### Coder Agents offers a model that errors, or a chat never gets a title -> an alias with no healthy deployment

Cause: the LiteLLM alias behind that model has no deployment the router will use. The
Arc aliases (`chat`, `coder`, `coder-fast`) go unhealthy the moment their weights are
not in the IPEX-LLM container, which answers `model "..." not found, try pulling it
first`, and the Spark `agent` aliases go unhealthy when no box answers.

```sh
bazelisk run //scripts:prod-stack -- logs --tail 200 litellm
```

```sh
bazelisk run //scripts:pull-models
```

- `//scripts:coder-agents` reads that same health view before it registers anything, so
  once the weights are back, re-running it registers the alias and takes the
  `compaction` / `title_generation` pins off it. A `warning:` line names the alias it
  refused to register, and the closing `summary:` counts the warnings, so a run that
  quietly wired half the model list is visible.
- Titles that never appear and a long chat that dies at its context budget are the
  helper lanes pointing at a dead alias. Re-running the script moves them.

### Workspace cannot reach LiteLLM -> `CODER_ACCESS_URL`, or `host.docker.internal`

One lane reaches that port: a process inside the workspace. The two reads that matter
are the probe from inside the workspace and the liveliness probe from the stack host,
and those share nothing but the destination.

- The **model lane**: a process inside the workspace dials
  `http://host.docker.internal:4000/v1` directly. `host.docker.internal` is the docker
  bridge gateway (`172.17.0.1`), compose publishes the proxy's container port 4000 on
  host port 4000, and nothing between the two authenticates. `LITELLM_BASE_URL` and the
  coding CLIs use this lane.
- The **agent bar** keeps `:4000` off its own path: the workspace page's `litellm` tile
  is `coder_metadata` text (`value = var.litellm_url`), a read-out rather than a
  `coder_app`, so `litellm-mybox.` is never consulted here. Health-check the
  proxy with `curl http://host.docker.internal:4000/health/liveliness` on the stack
  host. The app lane under `A workspace app link answers Bad Gateway` below is the
  **VS Code Web** editor link and stays on 13337 inside the workspace.

The checks that apply:

- `CODER_ACCESS_URL` must be an `https://` URL: a LAN IP, or the public coder name in
  public mode. Never `localhost` and never `127.0.0.1`.
- The workspace container must resolve `host.docker.internal`; the model lane reaches
  LiteLLM through that host gateway, and so does `LITELLM_BASE_URL`.
- Agent traffic ignores that URL and dials `host.docker.internal:3002`; see the
  `coder_agent_url` template variable.

### Search never answers (or answers empty) -> split the hosted lane from the self-hosted lane

The stack carries two search lanes. The native `web_search` tool is on by
default: the render sets `disable_web_search = false`, and the `web_search`
role dials the hosted `grok-web-search` model (grok-4.6 at api.x.ai). The
self-hosted SearXNG MCP stdio server is the fallback lane, declared by
default (`search_mcp` defaults to true). Measured 2026-10-25, the local
transport refuses the tool type - LiteLLM's `agent` group answers
`tools of type 'web_search' are not supported: this server runs function
tools only` (HTTP 400) before anything is fetched - which is why the role
reaches the hosted endpoint.

An agent that spends a turn on a native search call and comes back with an
auth error is running with XAI_API_KEY missing from the agent environment, or
holding a wrong or revoked key.
Split the failure by lane first:

- native lane answers an auth error: set `XAI_API_KEY` in the stack `.env`
  (it travels as the sensitive `xai_api_key` template variable) and
  re-push, or sign in to a grok session; the searxng lane keeps answering
  meanwhile
- searxng answers empty or silent: run the probes below

#### Prove the lane with two probes

Two probes split a SearXNG
fault in half:

- `bazelisk run //scripts:search-check` (or `scripts/search-check.sh` from a shell that
  can reach the host gateway) dials the service directly. It reads `$SEARXNG_URL`
  before its `http://127.0.0.1:8181` default, and every workspace's agent env carries
  that key, so a workspace-side probe needs no `--url`.
  - It separates engines that
  answered, engines that were unresponsive, and an empty result page, and it names
  each engine the instance has parked together with the reason the backend gave
  (`parked by its backend: google: access denied`.
  - A park expires after
  `search.suspended_times` in `searxng/settings.yml`, so re-run before writing an
  engine off. `--json` adds `engines_parked` for a dashboard to trend.
- An agent whose searches come back empty while the service answers 200 is nearly
  always parked engines rather than a broken deployment: the general-purpose engines
  are the ones the public backends bot-wall first. The same query without an
  `engines` pin usually still returns results, which is why the guidance in
  `~/.grok/AGENTS.md` tells an agent to leave the engine choice to the instance.
- `grok mcp doctor searxng` inside the workspace probes the MCP hop. A healthy
  search-check plus a failed handshake points at the server, the URL or the port.
- `bazelisk run //scripts:mcp-check` covers both hops plus the config side in one
  pass: the declared lanes, whether each `command=` binary is there, whether
  `~/.grok/config.toml` is still stack-managed, whether the lane's credential is
  set, whether the search lane returns results for a plain lookup rather than just
  an HTTP 200, and each server's handshake.
  - A missing binary prints the exact
  `npm i -g --prefix /opt/npm-global` command that puts it back.

The native lane does not depend on this service, so run these probes before touching
anything else.

A service that answers but a server that will not handshake is the MCP hop; a
server that cannot launch at all usually means no
`/opt/npm-global/bin/searxng-mcp-server`, and that binary is baked into the golden
image - an image that predates it needs a rebuild and a workspace recreate, not a
config edit.

#### Park the lanes

Park the native tool with `disable_web_search = true` in both template
twins and a re-push; while the key reads `true`, nothing dials the hosted
model, and the self-hosted lane (default on) answers alone. Park the
self-hosted lane with `search_mcp = false` on the next template push
(`SEARCH_MCP=false` in `.env` applies it to every new workspace) when a
session should have no search tool at all. With both lanes parked a
session has no search tool.

### Context7 or GitHub tools missing in Grok Build -> parked MCP block, or a handshake with nothing to authenticate

The four MCP servers (`github`, `context7`, `searxng`, `drawio`) ship by default, so a
lane missing from a session has one of three shapes: the block absent from the rendered
config, the `command=` binary absent from the golden image, or the credential absent.
The drawio lane never reaches the third shape: it has no credential and no auth
concept, and the only thing the check asks of it beyond the block is its `command=`
(`scripts/lib/mcp_lane_report.py:78`).

#### Start with mcp-check

Run `bazelisk run //scripts:mcp-check` first - it reports the declared lanes, their
binaries, their credentials and their handshake in one pass, and it names which shape
you are in (an undeclared lane is a failure, a missing binary a warning).

`grok mcp doctor` inside the workspace lists the declared servers and their handshake.

#### A park is not a defect

A *park* is deliberate and looks like this: `GITHUB_MCP=false` / `CONTEXT7_MCP=false` /
`SEARCH_MCP=false` / `DRAWIO_MCP=false` in `.env` (relayed by `push-template.sh`) or
`--var github_mcp=false` / `--var context7_mcp=false` / `--var search_mcp=false` /
`--var drawio_mcp=false` on a template push. With none of those set, a missing block
is a defect, not a park. `.env.example` ships `DRAWIO_MCP=` empty, and empty is on:
the push only says anything when the value is exactly `false`
(`scripts/push-template.sh:749-752`).

#### The shapes, one by one

- A missing `[mcp_servers.github]` or `[mcp_servers.context7]` in
  `~/.grok/config.toml` means the last push passed `--var ...=false`, or the
  workspace started from an older template, or the file carries no stack marker at all
  (next bullet).
  - No sibling can blank it: `~/.grok/config.toml` is this workspace's own
  file, so an absent block is this workspace's own render, not another workspace's.
  Clear the gate and re-push, then re-materialize the file and restart the workspace so
  the managed `config.toml` re-renders.
  - Two routes re-materialize it:
  `bazelisk run //scripts:refresh-configs -- --container coder-<owner>-<ws>` from the
  stack host, for a running workspace container, and
  `bazelisk run //scripts:seed-dev-env -- --home <dir>` for a host home (a laptop, CI,
  or the contributor container).
- A declared server whose `command=` the box cannot find is image drift: the
  templates declare a binary the running image never got, because it predates the
  npm bake in `images/dev/Dockerfile`.
  - Rebuild `evo-t1-dev` and recreate the
  workspace, or install the pinned package into the running box (`npm i -g --prefix
  /opt/npm-global searxng-mcp-server@<pin>`, the pins live in
  `images/dev/tool-versions.env`).
- The drawio lane carries one more cause of a lost block, and it is the one a workspace
  hits first: `bazelisk run //scripts:mcp-check` requires the lane by default now
  (`DEFAULT_LANES="searxng,context7,drawio"`, `scripts/mcp-check.sh:126`), so a
  workspace whose profile was rendered before the lane landed reports the block as
  missing. Measured 2026-12-30 on a workspace that predates the bake, where the run
  reported `error: drawio: declared not declared in <profile> - the default render
  declares it, so a push passed its gate false or the template is old`, with no remedy
  after it.
  - The remedy is a workspace restart, not `refresh-configs`. That CLI re-materializes
    the stack's managed files - `~/.grok/AGENTS.md` and the rest of the reseed set -
    and `~/.grok/config.toml` is absent from that set by design, because it renders
    per workspace (`scripts/lib/config_seed.sh:85-88`,
    `scripts/refresh-configs.sh:6-8`). The startup script is the only thing that
    re-renders it, so stop and start the workspace on a template version that carries
    the lane.
  - A restart alone is not enough on an image that predates the bake: the rendered
    block names `/opt/npm-global/bin/drawio-mcp`, and the check prints no remedy for
    a missing drawio block while that binary is absent (`scripts/mcp-check.sh:275-280`),
    which makes it the image drift above rather than a lost block.
  - On a host home - a laptop, CI, or the contributor container - the re-materialize
    route is `bazelisk run //scripts:seed-dev-env`, and that render drops
    `[mcp_servers.drawio]` unless the run carries `--drawio-mcp`: the lane has no key
    of its own the way context7 has `CONTEXT7_API_KEY`, so the flag is the whole
    verdict (`scripts/seed-dev-env.sh:111-113`, `:217`).
- A declared drawio server whose `command=` the box cannot find is the same image
  drift one package later: the block names `/opt/npm-global/bin/drawio-mcp`, and an
  image built before `DRAWIO_MCP_VERSION` was pinned never got it
  (`images/dev/tool-versions.env:102`, pin `1.15.5`).
  - Rebuild `evo-t1-dev` and recreate the workspace, or install the pinned package
    into the running box (`npm i -g --prefix /opt/npm-global @drawio/mcp@<pin>`). The
    check prints that exact command when the binary is the thing missing.
- A drawio lane parked on purpose is indistinguishable from a lost block from inside
  the workspace: read `.env` on the stack host for `DRAWIO_MCP=false`, or the last
  push's `--var drawio_mcp=false`.
- A drawio lane that answers but opens no browser is not broken. The rendered block
  sets `DRAWIO_BROWSER = "off"`, which suppresses the `xdg-open` spawn, and
  `open_drawio_xml` still returns the full URL as the first line of its result, so
  hand that URL to the operator. `DRAWIO_ICON_SERVICE_URL = "off"` is the other
  sentinel and it only drops the icon call inside `search_shapes`
  (`templates/workspace/grok-config.toml.tftpl:896-898`).
- A `~/.grok/config.toml` carrying neither the `managed-by: evo-t1-coder-stack` line
  nor the `__evoT1Stack = true` key is a file the stack stopped managing, so neither
  the startup script nor the seed writes it again and its default lanes never arrive.
  The usual cause is not a hand edit: `grok mcp add` persists its own settings by
  rewriting that file and deletes every comment line, which used to revoke stack
  ownership by itself.
  - The TOML key is what survives that write, so a config rendered
  by the current templates keeps its marker through `grok mcp add`. Take the file
  over deliberately by removing both lines. To give it back: delete the file and
  restart the workspace, or re-materialize it with
  `bazelisk run //scripts:seed-dev-env -- --force`.
- A declared github server that fails handshake: the owner has not connected
  GitHub External Auth, so `$GH_TOKEN` is empty. Use the **GitHub reauth** app,
  then start a new Grok session.
- A declared context7 server: an empty `CONTEXT7_API_KEY` is the shipped default and
  does *not* fail the handshake. With no value the server sends no `Authorization`
  header, so it handshakes and answers at the public rate limit, and only private
  libraries are out of reach. A key in `.env` plus a re-push fills the env. When a
  context7 handshake really fails the key is not the cause: run
  `bazelisk run //scripts:mcp-check` and it says which of the block, the binary, the
  cache config or the handshake is not OK.
- No `web_fetch` either, and that is not a misconfiguration: `features.web_fetch` is
  on, but on a non-xAI model endpoint that tool runs only through
  `toolset.web_fetch.proxy_endpoint` and this stack sets none. Route a URL already in
  hand to `searxng`'s `fetch_content`, anything else on the web to the `searxng`
  `search` tool, and a library, framework, CLI or setup question to `context7`
  (`resolve-library-id` first, then `query-docs` on that id).
- Discover live tool names with `search_tool`, then call `use_tool` with that
  schema. Do not hardcode MCP tool names from memory.

### A workspace app link answers `Bad Gateway` -> find who answered

The **VS Code Web** button is the one app this stack still proxies: its URL is
`/@<owner>/<ws>.<agent>/apps/code-server` on the coder hostname, because
`coder_app.code_server` sets `subdomain = false`. So a failing app link is an
app-lane failure, and a 200 from `litellm-mybox.` is not evidence about it.

#### Two hops can answer 502

Two hops can answer 502 on that path: this box's nginx, when `coder:3000` will not
resolve or connect, and Coder's own Go proxy, whose `ReverseProxy` ErrorHandler
fires when the app upstream answers nothing. Two reads tell them apart, both from
the stack host:

```sh
docker logs --tail 400 coder | grep -i 'failed to proxy request to application'
```

```sh
docker logs --tail 200 router | grep -Ei 'error|502|upstream'
```

#### What each read means

- A hit in the first means Coder tried the upstream and gave up, so the fault sits on
  this box: check the devcontainer or workspace container first, then `DOCKER_HOST`.
- `X-Coder-Request-Id` on the response, beside `X-Coder-Build-Version`, means Coder's
  own Go proxy answered, so Traefik and Cloudflare let the request through and the
  fault sits behind them. Nothing on this box sets `Via` or `CF-RAY`.
- `X-Evo-Proxy` names the `server_name` that matched here: `coder`, `litellm`, `kasm`,
  `homepage` or `hermes`. Its absence means the request never reached this box's nginx.
- Neither header, and a `Server: cloudflare` with a `cf-ray` instead: Traefik or
  Cloudflare answered, and there is nothing on this box to read.

#### Replay it from inside the workspace

To take the same reading from inside the workspace, replay the path on `:8080`, the
published `router` port. That reaches `coder:3000` through the sidecar while
bypassing Traefik, Authelia and the WAN, so a reply there that differs from the
browser's `https://` URL names the cloud hops.

```sh
curl -sS --noproxy '*' -o /dev/null -w 'litellm %{http_code} %{content_type}\n' \
  http://host.docker.internal:4000/health/liveliness
```

```sh
curl -sS --noproxy '*' -o /dev/null -D - -H 'Host: coder-mybox.example.com' \
  http://host.docker.internal:8080/@<owner>/<ws>.main/apps/code-server
```

`--noproxy '*'` matters: with a proxy set in the environment curl hands the name to the
proxy instead of resolving it, and `000` or a 5xx then describes the proxy.

#### What each reply means

- `000` on the first probe means nothing listened on 4000. A `200 application/json`
  means LiteLLM answered, so the model lane is healthy and the app lane failed
  somewhere else.
- `000` on the second probe means the private lane is down as well, so the public
  failure is not a cloud-side one. `421` means the Host header matched no
  `server_name` here, which is what a rewritten Host looks like. `STACK_ROUTER_CONF`
  in `.env` names the conf those `server_name` lines live in; the vhost side of it is
  in [UI and logins](#ui-and-logins).
- A `404` is what this stack answers for an unknown app slug or an agent that is not
  Connected; the agent is the text after the first `.` in `<ws>.<agent>`.
- Signed into Authelia with the link still failing puts the fault behind Authelia: the
  app path is gated by the same policy as the rest of the coder name.

### A workspace request fails at the front door with an unknown model name -> the door and the model choice must pair

Cause: each front door serves a different set of model names. The main LiteLLM door
serves its twenty unprefixed aliases; the switchyard door serves one public group
under the name `switchyard` and rewrites the model to the candidate its profile
picks, so it serves no alias of its own. The `switchyard` model choice through the
main door, or any alias through the switchyard door, reaches a door with no row for
the name, and the request fails there before any backend answers.

Fix: pick the door and the model together on the create form - the `switchyard`
front door with the `switchyard` model choice, the main door with one of its own
aliases. The switchyard-api door scores the candidates and rewrites the model to
the winner, so any model choice works through it.

## Workspaces: startup, images, the toolchain inside them

### Workspace stuck in *starting* -> startup is blocking

- `startup_script` is blocking by design, so a failure there surfaces as a **failed**
  build with the reason in the workspace startup log. The container is not marked
  healthy until the toolchain is staged.

```sh
coder logs <workspace>
```

### How do I read the workspace start log? -> the body header, the last stage line, and the truncated tail

#### Where the log is

- Where it is: open the workspace in the Coder UI and read its start log, and from a host
  shell the same text is `coder logs <workspace>`. The agent's `startup_script` output is the
  body of that log, and each `coder_script` prints under the name Coder labels it with -
  **Seed the Grok Build rulebook**, **Seed the fleet agents, personas and skills**, **Fetch
  stack secrets from Infisical**, and the rest, which are the `display_name` values at
  `templates/workspace/main.tf:731-1015`.

#### The shapes every body prints

- Every body speaks the same shapes (`templates/common/boot-log.lib.sh`, handed to each body
  as the `boot_log_lib` key of its `templatefile()` map):

```text
== <body>: start ==
== <body>: stage i/N: <title> == (+Ns)
-> <phase> (+Ns)
ok: <what landed>
warning: <what did not, and what the boot did instead>
note: <commentary that decides nothing>
error: <what failed>                                          (stderr)
summary: N ok, W warnings, F failed (+Ns, <body>)
```

#### Which body, and which stage

- Which body failed: the `== <body>: start ==` header names it, and that name is
  `boot_begin`'s first argument rather than the file's. The twelve in the shipped `workspace`
  twin are `workspace startup` (`templates/workspace/startup.sh.tftpl:19`), `code-server`,
  `agents seed`, `stack skills`, `repo skills`, `stack fleet`, `stack advisors`,
  `stack patterns`, `stack hooks`, `terminal launchers`, `github token refresh`, and
  `infisical secrets`; `devcontainer` adds `dind bootstrap`.
- Which stage it died in: the last `== <body>: stage i/N: <title> ==` line above the failure.
  On every path that got past its header a body's final act is `boot_summary`, so a body that
  printed a header and no closing `summary:` never reached the end of its own script - it died
  in the stage that line names, or Coder stopped it at the script's `timeout`.
  - The startup
  body's nine stage titles (`workspace startup`
  stages 1-9, `templates/workspace/startup.sh.tftpl:36-572`) are the map for anything about
  tmux, the CLI, the shell profile, the skills and the notes library, the editor settings,
  the Grok profile, ownership and the git credentials, the repositories, or the session archive.
- The one case where a body prints nothing at all and nothing is wrong: the vault body leaves
  before it opens its run when the image carries no `infisical` binary
  (`templates/common/infisical-secrets.sh.tftpl:15`), which is silent by design because the
  vault is optional.

#### When the log stops mid-boot

- A log that stops mid-boot is a spent budget, not lost scrollback. One agent's whole stream -
  `startup_script` plus every `coder_script` on it - is 1 MiB, a Postgres check on
  `workspace_agents.logs_length`
  ([dump.sql, v2.39.7](https://github.com/coder/coder/blob/v2.39.7/coderd/database/dump.sql#L2996)).
  - When it fills the agent's uploader drops the NEWEST lines
  ([`codersdk/agentsdk/logs.go`](https://github.com/coder/coder/blob/v2.39.7/codersdk/agentsdk/logs.go),
  `maxBytesQueued = 1048576`, the `log queue full; truncating new logs` path), and once the
  server answers `LogLimitExceeded: true` nothing further is uploaded.
  - So the head of the boot
  survives and the tail is what you lost: read from the top, and treat a body whose `summary:`
  is missing at the bottom of the log as unproven rather than as a failure - it may have
  finished after the budget ran out.
- Nothing raises that budget from here, and the loud fix is the wrong one: `coder_agent` in the
  provider this stack pins (`~> 2.18`, locked 2.18.0 in
  `templates/workspace/.terraform.lock.hcl`) takes no log-size argument, `terraform plan`
  answering `An argument named "log_buffer_size" is not expected here.`, and the agent-side
  constant is not read from the environment. The bound and the
  about-40-lines-per-body writing rule it forces are in
  [coder-templates.md](coder-templates.md#the-boot-log-each-body-prints).

### Image missing tools, or the build aborts mid-layer -> `curl: (22)`

- Cause: a pinned download returned an error. The layer prints `curl: (22)` and stops
  rather than shipping a partial image.
- Fix: check that version in `images/dev/tool-versions.env` against the upstream
  release, then rebuild the image.

### `grok` -> `command not found` inside a workspace -> the CLI was never installed

Cause: that container started before the CLI was baked into the image, or its
start-time download failed.

- Both of these answer nothing in that case; the first is the one to type:

```sh
bash -lc 'command -v grok'
```

- The same probe in the other spelling: `test -x ~/.grok/bin/grok`.
- `/tmp/coder-startup-script.log` holds exactly one `curl: (28)` line when the
  start-time download was what failed.
- One-off fix, from the stack host:

```sh
docker exec -u coder -i <workspace-container> sh -c 'curl -fsSL --http1.1 --retry 3 --retry-all-errors --retry-delay 3 --connect-timeout 15 --max-time 240 https://x.ai/cli/install.sh | bash'
```

- Then open a new terminal; `PATH` there already includes `~/.grok/bin`.
- Permanent fix: rebuild the image and the workspace, which then starts from the
  image's own copy. See the next two entries for the command.

### A stack skill command missing from Grok Build on code-server web -> the stack's own seed is what provides it

Covers all six stack-shipped skill commands: `/ez-learn`, `/ez-skillify`,
`/ez-create-skill`, `/ez-bazel-first`, `/ez-strong-types` and `/ez-trunk-based-repo`.

The diagnosis and the commands below are identical for each one; only the name changes, so read
`<name>` as whichever of the six you are chasing. The last three are the
repository-conversion family and ride `coder_script.stack_repo_skills` rather than
`coder_script.stack_skills`, so a missing one of those points at that body's log.

#### Why there is no upstream to miss

Cause: no published source names an upstream `/learn`, so there is none to miss. The
`xai-org/grok-build` built-in command table, all 240 pages of docs.x.ai, every
first-party changelog under `x.ai/cli/changelogs/`, and the public
`xai-org/plugin-marketplace` catalog all carry zero occurrences of it, so there is no
published copy to vendor in.

The memory family
`/ez-learn` copies (`/flush`, `/dream`, `/remember`, `/memory`) is a different case:
those are upstream commands the CLI ships itself - `/flush`, `/dream` and `/memory` are
*built-in* registry entries gated behind cross-session memory, which is off by default
here, and `/remember` is a pager command with no such gate.

The CLI does download its
bundled platform skills at runtime (`GROK_SKILLS_BASE_URL`, `cli-chat-proxy.grok.com`)
and that route needs an x.ai sign-in: from a workspace `api.x.ai` answers 404 and
`cli-chat-proxy.grok.com`
answers 401 anonymously, and a session started with `--sandbox off` still leaves
`~/.grok/bundled/` uncreated. LiteLLM is the sole model transport here, there is no
x.ai credential, and the fetch never runs.

So each slash command this stack ships is its
own seed, written at workspace start by `coder_script.stack_skills` into
`~/.coder/skills/<name>/SKILL.md` with a twin copy at
`~/.agents/skills/<name>/SKILL.md`, and a missing command means that seed is
missing, not that the image is stale.

Each carries its own `ez-` name to stay clear of
the upstream names: a user-scope skill overrides a same-named bundled one, so a seed
named `create-skill` would hide the CLI's bundled platform skill of that name on any
CLI that does sign in.

```sh
bash -lc 'command -v grok; grok --version'
grok inspect --json | grep -n '<name>'
ls ~/.grok/bundled/skills 2>/dev/null
ls ~/.agents/skills/<name>/SKILL.md ~/.coder/skills/<name>/SKILL.md
ls -d ~/.coder/skills/learn ~/.agents/skills/learn 2>/dev/null
```

#### Read the probes

- An entry for `<name>` with `userInvocable: true` in the `grok inspect --json` output is
  the pass condition: the slash command exists on that CLI, and the **Grok Build**
  terminal profile shows it because that profile execs the same binary.

#### When the seed never landed

- No `<name>` entry and both `ls` paths missing: the seed never landed, which means the
  workspace booted from templates pushed before the seed existed. Re-push the templates
  and restart the workspace, or reseed into the running container from the stack host:
  `bazelisk run //scripts:refresh-configs -- --container coder-<owner>-<ws>`.
- One of the six missing from both homes while the others landed points at the one body
  that seeds it: `coder_script.stack_skills` carries the authoring trio and
  `coder_script.stack_repo_skills` carries the repository-conversion family. That script's
  own log is where its seed body ran or failed, and the body is silent on a healthy
  workspace, so an empty log with a missing file means the body did not run at all
  (restart the workspace and
  read that script's log).
  - The trio moved out of `startup.sh.tftpl` into that one body, so
  a startup-script log that says nothing no longer covers it. A `SKILL.md` that is present
  while its `scripts/*.py` helper is missing is the same story on the helper's own absent
  guard: the family seeds six payloads, each guarded on its own path.

#### When the file is present but the command is not

- Both `ls` paths present but no `<name>` entry: the loader dropped the file. Frontmatter
  must start on line 1, so anything above the opening `---` silently kills the skill.
- A `learn` directory still listed by the last `ls` is a copy someone took over: the boot
  and the reseed delete that path only while it still carries the stack marker, and a
  marker-free file is user-owned, so it stays.
  - A marker-carrying leftover is retired on
  the next boot or reseed, and that removal only finishes the rename: no published source
  names an upstream `/learn` for the name to free.

#### Keep your own copy, or give the file back

- A file you deleted or edited on purpose is not a fault. To keep your own version,
  edit it and delete the `managed-by: evo-t1-coder-stack` marker line: a marker-free
  file is user-owned, and the seeder leaves it alone unless you pass `--force`.
  - A deletion is undone - the workspace boot writes the file again whenever it is absent,
  and `refresh-configs` re-seeds an absent target, so the next boot restores the
  stack's copy. Copy the payload back from `templates/common/<name>.SKILL.md` to give
  the file back to the stack.
- `ls ~/.grok/bundled/skills` printing nothing is the expected answer, not a symptom:
  without the sign-in there is no bundled cache at all, on any version.
  - Because a
  user-scope skill overrides a same-named bundled one, and the built-in memory names are
  the CLI's, this stack's seeds deliberately carry `ez-` names;
  - the boot and the reseed
  retire a marker-carrying `skills/learn/SKILL.md` that predates the rename rather
  than relying on you to delete it, since deleting a seeded copy would not retire the
  old command name anyway - the boot and the reseed write it again.
  - What works: keep a
  marker-free local copy only if you also stop the stack from seeding it, or disable
  the lane with `disabled = ["<name>"]` under `[skills]` in `~/.grok/config.toml`.
- `command -v grok` answering `~/.grok/bin/grok` is the normal answer, not a leftover
  installer copy: the workspace `PATH` lists `~/.grok/bin` before `/usr/local/bin`, and
  that entry is a symlink into `~/.grok/downloads/`, which holds one file per downloaded
  release and is where `grok update` installs - so moving it aside does not outlast the
  next self-update.
  - Compare `command -v grok` and both `--version` outputs
  (`~/.grok/bin/grok --version`, `/usr/local/bin/grok --version`) against `GROK_VERSION`
  in `images/dev/tool-versions.env`: the profile copy follows `grok update`, the image
  copy follows the pin.
  - Neither copy gates the three seeded commands, and the two
  disagreeing is never on
  its own a reason to rebuild the image.
- A golden image that predates a pin bump reports an older `/usr/local/bin/grok` than
  `GROK_VERSION` (1.0.116 at the time of writing), and rebuilding `images/dev`
  (`bazelisk run //scripts:build-dev-image`) is the CLI upgrade path - but the seeded skill commands
  work on either CLI, so this symptom alone never justifies an image rebuild.
- Pin notes and the seeding contract: [grok-build-and-agents.md](grok-build-and-agents.md).

### A pattern skill's `SKILL.md` is absent or stale after a workspace start -> the reseed contract, or a push older than the family

Covers the five pattern skills -- `builder-verifier`, `parallel-lanes`, `best-of-n`,
`council-of-models` and `team-of-reviewers`, each an independent slash command -- seeded
into `~/.coder/skills/<stem>/SKILL.md` with a cp twin at
`~/.agents/skills/<stem>/SKILL.md`. The family is laid by `coder_script "stack_patterns"`
(`templates/common/stack-patterns.sh.tftpl`, the **Seed the pattern skills** body) at
every workspace start, so a missing or stale file there means the body skipped that path,
or the body was not in the templates the workspace booted from.

#### The reseed contract decides, and the start log says which answer ran

The body seeds on the contract every other family here ships
(`templates/common/stack-patterns.sh.tftpl:17-27`):

- absent gets this boot's bytes;
- a copy carrying the `managed-by: evo-t1-coder-stack` marker is stack-owned and gets
  the current payload again, so a marker-carrying copy cannot go stale across boots;
- a marker-free copy is user-owned and stays untouched;
- a symlink is refused as well -- the `-L` test runs first, because grep reads a marker
  straight through a planted link -- and the skipped path is named in the start log with
  a `note:` line: `<stem> SKILL.md left alone, a link or the operator's own coder copy`,
  or `agents copy` for the twin.

Read the start log first (`coder logs <workspace>`): the `== stack patterns: start ==`
header names the body, and the lines under it -- `ok:` for each path written, `note:`
for each left alone, `warning:` for a twin that did not land -- are the verdict for each
stem in each home.

#### Fix what the contract left alone

- No `stack patterns` header in the log at all: the workspace booted from templates
  pushed before the family existed, so the body never ran. Re-push the templates
  (`bazelisk run //scripts:push-template`) and restart the workspace -- a restart alone
  is enough when the push already carried the family -- or reseed into the running
  container from the stack host:
  `bazelisk run //scripts:refresh-configs -- --container coder-<owner>-<ws>` -- the
  same two remedies the six-command entry above names.
- A `note:` line naming a path: the file is a link or a marker-free copy, and the boot
  left it alone on purpose. Restore the `managed-by: evo-t1-coder-stack` marker line or
  delete the local file, and the next boot or reseed writes the stack's bytes over the
  absent or marker-carrying path. A running container can also be reseeded without a
  restart, from a host shell: `bazelisk run //scripts:update-configs -- workspace`;
  `--force` on either reseed CLI materializes a user-owned copy too.
- The same five stems in both homes are rows of the reseed manifest
  (`scripts/lib/config_seed.sh:211-220`), the list the reseed CLIs write from, so a
  host-side reseed lands the bytes a boot would.

### `grok doctor` flags `voice.no-input-device` or `terminal.limited-color` -> a headless container, and where you ran the command

Cause: both are properties of the environment. Neither points at a workspace that
needs repair, and neither is fixable from inside the container.

```sh
ls /dev/snd /proc/asound 2>&1 | head       # both absent: no capture device exists
echo "NO_COLOR=[${NO_COLOR-unset}]"         # set inside an agent tool command only
```

- `voice.no-input-device`: the container has no microphone and no recorder on
  PATH. The probe checks for a recorder binary, so installing `alsa-utils` makes
  Doctor answer `available` with nothing to record from; the image ships no
  recorder and the finding stays. The PulseAudio route that would make capture
  real: the voice bullet in [grok-build-and-agents.md](grok-build-and-agents.md).
- `terminal.limited-color`: a tool command spawned by a running Grok session
  inherits `NO_COLOR=1`. Rerun `grok doctor` from the terminal itself and the
  report reads `color truecolor` with `themes all`.
- A tmux finding that survives a reseed of `~/.tmux.conf` is a reload gap: a
  client reads `terminal-features` when it attaches. Run `tmux source-file
  ~/.tmux.conf`, detach, reattach, then `tmux display -p '#{client_termfeatures}'`
  and expect `RGB` and `extkeys` in the list.
- `terminal.ssh-wrap` asks to be run on the workstation you type `ssh` on:
  `grok doctor fix ssh-wrap` there. Nothing a workspace installs satisfies it.

### `The terminal process "/bin/bash '-lc', 'exec "$HOME/.grok/bin/grok-build-terminal"'" terminated with exit code: 1` -> something closed the tmux session under the tab

- Cause: the profile asks tmux questions before it hands the tab to anything, and tmux
  exits 1 whenever it refuses.

  When a running agent meets it, the usual cause is the
  agent's own cleanup sweep - `tmux kill-server`, `tmux kill-session`, `pkill -f tmux` -
  closing the session the agent is typing in.

  The tab's process is that session's
  client, so the command takes the agent, its tool call and the in-flight reply down
  together.
- Other refusals answer with the same exit code: `sessions should be nested with care`
  (a `TMUX` the tab inherited), `open terminal failed: not a terminal`, and `-c <dir>`
  naming a directory that is gone.
- What the seed does about it, in the payload itself: the profile creates its session
  detached and attaches in a second call, so the tab that brings the server up is not
  the one whose close can take a running agent with it.
  - Every control call is bounded
  by `timeout`.
  - A create or attach that still fails lands the tab in a plain login
  shell rather than in VS Code's terminated-process message.

  So the message above names
  tmux itself failing, not the profile's logic. Confirm with:

```sh
tmux ls                                         # what survived
tmux new-session -d -s probe && tmux attach -t probe; echo "exit=$?"   # replay the shape
```

- What the stack does about it: both config twins deny the self-teardown family, so an
  agent's `kill-server`, `kill-session` or `pkill*tmux` is refused before it runs. The
  `[permission]` bullets in [grok-build-and-agents.md](grok-build-and-agents.md) carry
  the whole list and what an agent uses instead.
- Reaching a shell once the sessions are gone: the profile does it for you now, and the
  **bash** profile in the terminal dropdown remains the route that no helper mediates.
  Then reseed from a host shell (`bazelisk run //scripts:update-configs -- workspace`)
  and restart the workspace, which is what re-renders its `~/.grok/config.toml`.

### `dangerous-command-guard` refuses a scratch cleanup -> the recursive-delete family, and the two shapes that pass

- Cause: the shell tools are watched by a PreToolUse guard, named on the
  `Bash|run_terminal_command` matcher in `templates/common/hooks.evo-t1-hooks.json:12`, and
  it refuses a command its list names. The reason quotes the file and the line of the rule
  that matched, and the delete family names the shape to use instead:

```text
dangerous-command-guard: command matched /home/coder/.grok/hooks/bin/deny-patterns.txt line 35: rm -rf[[:space:]]+(-[a-zA-Z]+[[:space:]]+)*[^[:space:]]*\*. Remedy: clean scratch with find <dir> -type f -delete or a per-path rm -f
```

  The list is the rule, not the script. `templates/common/hooks.deny-patterns.txt` is the
  payload `coder_script "stack_hooks"` (`templates/workspace/main.tf:1348`) writes to
  `~/.grok/hooks/bin/deny-patterns.txt` on every start
  (`templates/common/stack-hooks.sh.tftpl:169`), and a guard that cannot read its list
  allows the call rather than wedging the session
  (`templates/common/hooks.dangerous-command-guard.sh:63-64`).
- The boundary, measured against the list as it ships: a recursive flag on `rm` is refused
  whichever way it is written - globbed (`rm -rf <dir>/*`, line 35), bare (`rm -rf <dir>`,
  line 44), split or reversed (`rm -r -f`, `rm -fr`, line 44), or long (`--recursive`, line
  45; `--no-preserve-root`, line 46) - and a `-delete` sweep is refused when it is rooted at
  `/` (line 47), at `$HOME` or `~` (line 48), or at `.` (line 55). The remedy travels with
  its section, so a rule outside the delete family prints the reason alone.
- The two shapes that pass, and the only two the remedy names:

```sh
find /tmp/scratch -type f -delete                  # name the scratch directory, never `.`
rm -f /tmp/scratch/run.log /tmp/scratch/out.json   # per-path rm -f, no -r anywhere
```

- Reading the list without tripping it: the guard matches the whole command string, quotes
  included (`templates/common/hooks.deny-patterns.txt:20-23`), so a probe that spells a rule
  out loud is itself a denied call - four such calls landed while this entry was written,
  and one was caught by a rule that had nothing to do with the rule being read, the
  `.grok/` removal rule rather than the delete family. Bracket the pattern so the text the
  rule sees is not the text you meant:

```sh
grep -n '[r]m -rf' ~/.grok/hooks/bin/deny-patterns.txt   # the rule text, and no denial
```

- Two edges before you trust a clean run. The match is case-sensitive and byte-wise
  (`LC_ALL=C`, `templates/common/hooks.deny-patterns.txt:19-20`), so a lower-case rule does
  not see an upper-case command. And the home rule reads the variable, not the quote in
  front of it: `find "$HOME" -type f -delete` matched nothing and was allowed, while
  `find $HOME -type f -delete` and `find ~/scratch -type f -delete` were both refused at
  line 48. The allowed shape is a hole in the list, not a sanctioned cleanup.
- Why the deny is this wide, and what an agent reaches for instead:
  [grok-build-and-agents.md](grok-build-and-agents.md#why-the-recursive-delete-deny-catches-benign-cleanups).

### `The terminal process "/bin/bash '-lc', 'exec "$HOME/.grok/bin/vscode-terminal-tmux"'" terminated with exit code: 127` -> the launcher was never written

- 127 is the shell saying the file it was told to exec is not there. Both editor terminal
  profiles exec a launcher under `~/.grok/bin`, and `coder_script "terminal_launchers"`
  (`templates/common/terminal-launchers.sh.tftpl`) is what writes those two files - each
  one only while it is the stack's to write. A path with nothing at it is written; a copy
  carrying any of the stack marker spellings is refreshed; a marker-free copy is named once
  in the start log and kept exactly as the operator left it, and a launcher behind a
  symlink is refused out loud rather than written through.

  The profile, `tmux` and the tab are all fine; the file is missing.

  The same message naming
  `grok-build-terminal` is this same fault in the other profile, and the one naming
  neither is [the exit code 1 case above](#the-terminal-process-binbash--lc-exec-homegrokbingrok-build-terminal-terminated-with-exit-code-1---something-closed-the-tmux-session-under-the-tab),
  where the file exists and tmux refuses.

#### Why the file is missing

- Cause: the three per-owner Grok volumes mount *under* `~/.grok` - `grok-notes-<owner-id>`
  at `~/.grok/notes`, with the memory and sessions pair beside it - and the Docker daemon
  creates a bind mount's target path as `root:root` 755. Whenever those mount points are
  new, `~/.grok` arrives owned by root and the workspace user cannot create anything in
  it.

  This is the same daemon behaviour the
  [`~/.shared/vscode/settings.json` entry](#permission-denied--jq-error-could-not-open-file-on-sharedvscodesettingsjson---empty-named-volume-is-root-owned)
  covers one directory over.

#### Why the repair missed

- Why the repair missed: the startup script does chown `~/.grok` to the home owner, and
  nothing orders that before this body. On Coder v2.39 the startup script and every
  `run_on_start` body fan out in one concurrent errgroup - ten bodies launched inside the
  same millisecond in the start log - so the seeds run first and meet a directory they
  cannot write.

  They then said nothing about it: `mkdir -p ... 2>/dev/null` swallowed the
  refusal, `cat >` failed, and the run printed `ok:` for each launcher and closed at
  `summary: 2 ok, 0 warnings, 0 failed`.

#### Read the start log first

- Read the start log before touching the profile. The same boot takes the rest of the
  `~/.grok` family with it, because those bodies raced the same chown: `~/.grok/AGENTS.md`,
  `~/.grok/agents/`, `~/.grok/personas/` and `~/.grok/hooks/`. An affected workspace is
  missing all of them at once, which is how to tell this from one payload that drifted.

#### What the seed does now

- What the seed does about it now: each body that writes under `~/.grok` asks for its own
  directory through `boot_ensure_dir` (`templates/common/boot-log.lib.sh`), which creates
  it and takes back the ownership of each component that is not this boot's to write, and
  the launcher body reads its two files back and prints `error:` naming the 127 when one
  did not land or lost its execute bit.

  A boot that cannot write now says so in its own summary line.
- A launcher that is the operator's own announces itself instead of being overwritten:
  `note: /home/coder/.grok/bin/<name> is the operator's own - left alone`, or
  `warning: <path> sits behind a symlink - left alone` for a planted link. That line is the
  whole story, because nothing writes that path again - an absent path is the only one the
  body always writes - so a tab still exiting 127 after it is running a file somebody took
  over. Deleting it, or reseeding with `--force`, brings the stack's copy back.
- Confirm with:

```sh
ls -l ~/.grok/bin                                          # both launchers, both +x
test -f ~/.grok/AGENTS.md && echo rulebook || echo "rulebook missing too"
```

Then look at the `== terminal launchers: start ==` run in the workspace start log and
read its `summary:` line: a green `2 ok, 0 warnings, 0 failed` with no files is the old
template, and `3 failed` with two `error:` lines is a boot that still cannot write.

#### Fix it

- Fix: push the templates from the stack host and restart the workspace - the bodies are
  template text, so a workspace on an older template version keeps the race.

```sh
bazelisk run //scripts:push-template   # stack host
coder restart <workspace>
```

- To bring one workspace back while the restart waits, re-materialize the two files: both
  are rows in the reseed list `scripts/lib/config_seed.sh` prints, and they are `exec:` rows
  rather than `file:` rows, so the execute bit travels with the payload - a `file:` row
  would land `644` and every tab would exit 127 again. Two routes, as elsewhere on this
  page:
  `bazelisk run //scripts:refresh-configs -- --container coder-<owner>-<ws>` from the
  stack host, for a running workspace container, and
  `bazelisk run //scripts:seed-dev-env -- --home <dir>` for a host home (a laptop, CI, or
  the contributor container). Either takes `--dry-run` to print what it would touch, and
  either reports a marker-free launcher as user-owned and skips it unless `--force` says
  otherwise. The **bash** profile in the terminal dropdown stays the route no helper
  mediates.

### `docker` -> `command not found` inside a workspace -> an older image, or the wrong preset

- Cause: that container was built from an image predating the Docker client toolchain,
  or from the bare-Ubuntu *Minimal shell* preset.
- Rebuild the image, then rebuild the workspace; the image is fixed at create time.

```sh
bazelisk run //scripts:build-dev-image
```

### `Permission denied` / `jq: error: Could not open file` on `~/.shared/vscode/settings.json` -> empty named volume is root-owned

Cause: Docker creates an empty named volume as `root:root` 755. The
`vscode-settings-<owner-id>` volume is empty on first use (the image has no
files there to copy in), so `coder` cannot write `settings.json`.

`jq` and
`python` then fail because the file was never created.

`already cloned, skipping`
on the next line is informational: the clone already exists.

Fix: the template chowns that volume (and the three per-owner state volumes `shared`
mode mounts under `~/.grok`) to the home owner before the seed, and skips
`jq`/`python` when the write fails. Push the templates and restart the workspace;
there is nothing to delete.

```sh
bazelisk run //scripts:push-template
coder restart <workspace>
```

### Grok profile missing in a fresh workspace -> startup already finished, so read the log

- `startup_script` is blocking, so it finished before the agent reported ready and
  before code-server started. Check the workspace agent logs first.
- Then run `bash -lc 'command -v grok'`. A workspace on a current image answers
  `/usr/local/bin/grok`, so an empty answer means the CLI is missing, not the profile.

### `E325: ATTENTION / Found a swap file by the name "~/.grok/.config.toml.swp"` -> a vim the last workspace stop killed

- `~/.grok/config.toml` is a real file on this workspace's own home volume, so a swap
  file outlives a stop of that workspace and nothing else.

  The usual history is:
  someone opened the config in vim, the workspace was stopped with the editor still
  up, and the swap is now asking about a session whose container no longer exists.
- Read the prompt's own lines before choosing. `modified: no` means it holds no
  unsaved work.
  - The `host name` names the container whose vim wrote it, and each
  workspace renders its own `config.toml` now, so a name that is not this
  workspace's means the swap predates that split - it is left over from when
  `~/.grok` was one whole-profile per-owner volume, which a current boot mounts
  read-only at `~/.grok-legacy` for the one-time state copy and reads nowhere else.
  - A name that is this workspace's own is the ordinary case: the home volume outlives
  every stop and recreate.
- `(D)elete it` is the right answer for an orphan. Do not pick `(R)ecover`: every start
  re-renders `config.toml` from `grok-config.toml.tftpl`, so recovery would restore bytes
  the stack is going to replace regardless.
- A current workspace clears these at boot by itself. `grok_sweep_config_swaps` in the
  `agents-seed.sh.tftpl` body moves a swap of that name into `~/.grok/stale-swaps/` once
  nothing in the container holds it open and it is over an hour old. The boot log prints
  the archived name, and `vim -r` on that path gets the bytes back for a month.
  - The files
  in there are named `sweep-...orphan...` and only those names are ever pruned, so a file
  you put in that directory yourself stays.
  - Two reasons the sweep may stay silent, both
  worth checking before you blame it: the config lost its stack marker, since the sweep
  deliberately stands down on an unmanaged config (`grep -cE
  'managed-by: evo-t1-coder-stack|__evoT1Stack = true' ~/.grok/config.toml` answers it, and
  either spelling is enough; `grok mcp add` rewriting the file is the usual cause, and
  `bazelisk run //scripts:seed-dev-env -- --force` is the fix), or the workspace predates
  the body, which a `bazelisk run //scripts:push-template` and one restart settles.
- The reason the prompt keeps coming back is that the file is being hand-edited at all.
  This workspace re-renders its own copy on every start, so an edit made there survives
  until that workspace restarts and touches no other workspace - no sibling's boot
  overwrites it any more.

  The keys live in the template instead (`grok_subagent_max_concurrent`,
  `grok_subagents_lane`, and `grok_config_extra`), and the swap side is covered under
  [the stale editor swap files](coder-templates.md#stale-editor-swap-files).

### The rendered width is below fleet-width

This section merges the five subagent-width entries into one fault family. Read them in
order: what the rendered width is and where its number can sit, how a pinned writer lane
caps the effective width at one box's `PARALLEL`, how the checker prices a fan-out against
both figures, and which workspaces still render a narrow width.

- The profile carries two numbers and the gap between them is the diagnosis:

```sh
grep -A4 '^\[subagents\]' ~/.grok/config.toml
```

  `# fleet-width:` is the fleet's own ceiling, `max_concurrent` this session's cap
  (`templates/workspace/grok-config.toml.tftpl:443-444`, devcontainer twin
  `templates/devcontainer/grok-config.toml.tftpl:438-439`). They stay two lines rather
  than one number because they answer to two variables: `max_concurrent` is the variable's
  own shipped 24, which an explicit `--var` owns and never moves the ceiling. `24` over `4`
  is this entry; `24` over `24` is
  [the pinned-lane entry below](#only-the-parallel-streams-of-one-box-run-at-once-though-subagents-max_concurrent-says-its-shipped-default---the-writers-are-on-a-pinned-lane).

#### Nothing in this repo renders a 4

- Nothing in this repo renders a `4`. Both twins ship the width as the variable's own
  literal `24`, so the `: var.grok_swarm_width` arm of
  `grok_subagent_max_concurrent = var.grok_subagent_max_concurrent != null ? var.grok_subagent_max_concurrent : var.grok_swarm_width`
  (`templates/workspace/main.tf:639`, `templates/devcontainer/main.tf:661`) answers only a
  caller that passes null on purpose.

  The ceiling beside it is that same `grok_swarm_width`,
  on its own line (`templates/workspace/main.tf:644`). Measured:
  `terraform apply` with the shipped defaults prints `24`, and the same run with
  `-var grok_subagent_max_concurrent=4` prints `4`.

  So a rendered `4` is a number somebody
  set, and a `4` still there is one that outlived what set it.

#### Where the number can sit

- It sits on the template and nowhere else, and a push is the only way to move it.
  `grok_subagents_lane` and `grok_subagent_max_concurrent` are plain Terraform `variable`
  blocks (`templates/workspace/coder.tf:13` and `:64`, same in the devcontainer twin
  `templates/devcontainer/coder.tf`), not `coder_parameter` blocks, and `--parameter` is
  documented for `coder_parameter` fields: `coder start --parameter`,
  `coder update --parameter`, and the Variables tab have nothing to bind to here, so a
  command that offers one of those sets nothing and still exits 0.

  The one form that works is the push: `coder templates push --var
  grok_subagent_max_concurrent=<n>`, or `--var grok_subagents_lane=<alias>` for the lane,
  on the template name. This repo's own front door for that push is
  `bazelisk run //scripts:push-template` (`scripts/push-template.sh`), which passes no
  fan-out `--var` of its own - its only `grok_*` one is `grok_profile_mode`
  (`scripts/push-template.sh:528`) - so re-pushing through it clears a width somebody
  pinned by raw push back to the variable's own shipped `24`, not to the fleet's derived
  number.

  - A value read here is a template version's value, so **an existing workspace does not
    pick a pushed lane or width up from the push alone**: push, then build that workspace
    on the new template version (`coder update <owner>/<workspace>`, or the dashboard's
    Update button), then start it, because the start re-renders `config.toml` from the
    version the workspace's current build points at. One left on the old version prints
    the old number every start, which is how a value pushed for one experiment months ago
    still caps a fan-out today. A workspace created after the push needs no step at all.

#### Read it from inside the workspace

- One command reads both numbers and names the case, from inside the workspace:

```sh
bazelisk run //scripts:subagent-check
```

  Its verdict for this fault (`scripts/subagent-check.sh`):

```text
warning: max_concurrent = <n> is below the fleet width <fleet>
note: a rendered width below fleet-width is a value that outlived its template - on the stack host: coder start <workspace> --parameter grok_subagent_max_concurrent=<fleet> starts it wide once, and coder update <workspace> --parameter ... or the Variables tab keeps it there; if the number is the template version's own default, //scripts:push-template re-pushes it without one, since that script passes no fan-out width of its own. Re-run this check after the restart - the number moving is the proof.
```

  <!-- Editor note: nameless cites that give only a line number into scripts/subagent-check.sh and name no function are outside the cite gate in tests/bats/subagent-check.bats, which harvests only (`<fn>`, `...:<N>`) pairs - re-derive each with grep -n after any insert above it. -->
  The note prints two orders because the check cannot tell, from inside the container,
  which template version holds the number: every version's values live in the Coder
  database on the host and none of them answers the agent token. Read its
  `coder start ... --parameter ...` and "Variables tab" half as the CLI's own wording
  (`scripts/subagent-check.sh:1576`), not as this page's advice - the width is a
  `variable` block, so that half binds to nothing. The order that moves the number is the
  one the first half names: `bazelisk run //scripts:push-template`, or a raw
  `coder templates push --var grok_subagent_max_concurrent=<n>`, and then a build of that
  workspace on the pushed template version. The second run of the check is what settles
  it, which is why the note asks for it.

  That comparison runs against two figures now, not one. `# fleet-width:` is the fleet as
  of the push that wrote it, and `fleet_stream_count` in `scripts/lib/spark_recipe.sh` -
  the `id: agent-swarm-spark-` deployments in `litellm/config.yaml` times the `PARALLEL`
  that `recipe_parallel` reads off the recipe - is the fleet there today. When the two
  disagree the comment is the stale one, and the width is priced against the measured
  figure instead:

```text
error: the '# fleet-width:' this render wrote is stale: it says <declared> but the fleet's own width is <derived> (swarm deployments x PARALLEL) - max_concurrent = <n> is priced against the comment, not against the fleet there is now - a render that claims more streams than the fleet holds admits a wave nobody serves
note: a fleet-width comment that outlived the fleet comes from the template, not the workspace: //scripts:push-template re-pushes it with the fleet width the recipe and the deployments state today, and coder update <workspace> --parameter grok_subagent_max_concurrent=<derived> brings the width itself to the fleet there is. Re-run this check after the restart - the comment moving is the proof.
```

  Which way the two lean decides both the words and the severity. A comment claiming FEWER
  streams than the fleet holds is the documented fleet-shrink - fewer `SPARKn_HOST` entries
  in the environment, which the derived count follows while the pushed comment cannot - and
  it is safe to run, so its tail says so and it stays a warning whoever owns the file:

```text
warning: the '# fleet-width:' this render wrote is stale: it says <declared> but the fleet's own width is <derived> (swarm deployments x PARALLEL) - max_concurrent = <n> is priced against the comment, not against the fleet there is now - claiming fewer streams than the fleet holds queues nothing, so this stays a warning whoever owns the file, but the fan-out is narrower than the fleet could carry
```

  `stale_fleet_width_finding` (`scripts/subagent-check.sh:1296`) is the one body both
  channels call, so the sweep and a single run cannot grade one stale render two ways, and
  it grades the two directions apart. The over-claiming comment is graded the way every
  other render-owned key is graded: an `error:` counted in the summary, and a run that
  exits 1, on a profile the stack marker claims, and the same sentence as a `warning:` in
  a profile no marker claims. The conservative one is a `warning:` in either file, because
  a fan-out narrower than the fleet could carry is nobody's fault. A pair that agrees is no
  longer an ok on its own - that
  agreement used to be the verdict that certified a shrunken fleet as the shipped state.
  The refresh is the template, not the workspace, because both numbers are written at push
  time: the comment from `var.grok_swarm_width` and the width from the same push's
  `grok_subagent_max_concurrent`. `bazelisk run //scripts:push-template` re-renders the
  comment from the fleet the recipe and the deployments state today, a raw `coder templates
  push --var grok_subagent_max_concurrent=<derived>` sets the width to that same fleet, and
  the workspace needs a build on that template version before its profile says so. A count
  that cannot be read is not a disagreement: with no second opinion the render's own line
  stands and this claim is not made, and the run says which figure it could not get.
  `fleet_width_is_derivable` (`scripts/subagent-check.sh:1255`) is the guard that abstains,
  and it abstains on two states: a `--parallel` the operator typed, which is a figure the
  fleet was never asked to agree to, and a per-box count that came from the fallback default
  because no recipe was reachable, which is an assumption rather than a measurement. Neither
  convicts a comment:

```text
note: the '# fleet-width:' line says 24 and the deployments on this host would make it 16, but the two are not compared here: no recipe was reachable, so the per-box figure is 8 by fallback and not a measurement - the render's own line stands as the fleet's width
note: the '# fleet-width:' line says 24 and the deployments on this host would make it 24, but the two are not compared here: --parallel supplied the per-box figure, which is a number this run was told rather than one the fleet states - the render's own line stands as the fleet's width
```

  #### The near-misses read differently

  These read differently on purpose.

  - A profile whose `[subagents]` table
  is simply absent answers `warning: no 'max_concurrent' line - this profile has no
  [subagents] table; restart the workspace to re-materialize`, and a restart is the
  right order there.
  - A table that lost only its width line answers `warning: the
  [subagents] table carries no 'max_concurrent' line - a hand edit, which no restart
  undoes`, because the render writes that line and a file the render still owns
  never loses it on its own.
  - A profile that answers `warning: no '# fleet-width:'
  line above max_concurrent - this profile predates it; restart the workspace to
  re-materialize` has no ceiling to compare against yet, so that one is a restart
  too - but that answer is only for a comment the render never wrote at all. A
  `# fleet-width:` line that sits there and carries no number is a comment somebody
  wrote, and it is judged the way a comment that disagrees with the fleet is:
  `error: the '# fleet-width:' this render wrote carries no width this CLI can read
  (the line above max_concurrent is that comment and names no number) - the fleet's
  own width is <derived> (swarm deployments x PARALLEL)`, an `error:` under the stack
  marker and the same sentence as a `warning:` in a profile no marker claims, because
  nothing in the file can be shown to be the conservative kind. Its remedy is the
  template re-push the finding's own note names, not the restart order this CLI
  prints for the missing line.
  - A cap that is present and is not a width is no near-miss: `0`, a negative, and a
  quoted value each admit no subagent at all, so the run fails and says the comparison
  was refused rather than skipped - `error: the cap this session is given is not a width
  it can use: 'max_concurrent' = <raw> - only a positive integer admits a subagent, ...
  so the width-vs-fleet comparison is refused here rather than silently skipped (the
  fleet width it would have been judged against is <fleet>)`, from `unusable_cap_finding`
  (`scripts/subagent-check.sh:1354`). It used to be one warning that returned before the
  comparison, which is how a session that could spawn nothing closed a run clean.
  - `[subagents] enabled` off voids the width verdict rather than narrowing it, so the ok
  that certifies a wide session with nothing able to spawn is never printed:
  `error: enabled = false in [subagents] switches subagents off, so nothing spawns and the
  fan-out this CLI prices does not exist, and max_concurrent = <n> is no width any session
  gets while the key is off - both twins render enabled = true above the fleet-width echo,
  so a restart re-materializes the line and only a hand edit leaves it otherwise`, graded
  the same render-owned way (a `warning:` in a file no marker claims), from
  `subagents_off_finding` (`scripts/subagent-check.sh:1380`). The two phases after it say
  what they are no longer judging: `-> the lanes` prints `no writer rides any lane and the
  aliases the block pins place nothing`, and `-> the depth` prints `max_depth and
  limit_behavior judge nothing - there is no child to bound`. `-> the ceiling` says nothing
  of the sort: it still quotes the ceiling, with
  ` - [subagents] enabled switches the fan-out off, so that ceiling admits no spawn today`
  appended, and skips only the pin split - an alias no role can be placed on is neither
  spread nor pinned, and `-> the lanes` has already said so once. An unusable cap is answered
  before this, because that is the line to fix before the key means anything.

  #### The phases, and what each one answers

  The single-profile report is one `->` line per question under one
  `== subagent slots ==` section, and each line is printed by its own body in
  `scripts/subagent-check.sh`. Read the phase line before the verdict under it: the
  profile, the width, the wave, the lanes, and the depth answer five different questions,
  and only the width prices one. `-> the ceiling` is the sixth line and the one an
  operator of a narrow fleet reads first, because it answers this page's own question:
  the width the machine really gives a fan-out (the smaller of
  `[subagents] max_concurrent` and `sampling_limit`, the cap a spawn actually queues
  behind), which writer roles the pin holds to a single box, and where the measured peak
  of this machine's fan-outs is
  printed. It is documented beside that question rather than with the five whose verdicts
  this entry quotes line by line, under
  `### A fleet run fans out narrower than its slots -> the checker refuses it and the
  sweeper measures the peak`. `--all` prints none of these lines - its own contract is one
  `-> <workspace> (<container>)` line and exactly one verdict per workspace container
  (`sweep_workspaces`, `scripts/subagent-check.sh:2543`).

  - `-> the profile` (`check_profile`, `scripts/subagent-check.sh:1101`) asks only whether
    there is a file to judge and whether the render still owns it, and it is the only
    phase that can end the run: with nothing to read the run closes at the summary and
    the other four never print. Its four answers, in the check's own words:

```text
error: no profile at <path>
error: <path> is not readable by this user - fix its mode, a restart cannot
ok: stack-managed (the startup render still owns this file)
error: <path> carries neither stack marker
```

    in that order `scripts/subagent-check.sh:1104`, `:1112`, `:1117`, `:1120`. The unreadable
    file is said once here on purpose: every reader below swallows its EACCES and answers
    "absent", which would otherwise print a restart order for a file a restart cannot
    reach.

  - `-> the width` (`check_width`, `scripts/subagent-check.sh:1426`) is the phase that
    prices the session, and it prices it on one number rather than two: `session_width`
    (`scripts/subagent-check.sh:1143`) returns the smaller of `max_concurrent` and
    `sampling_limit` together with the key that number came from, so the verdict is about
    the cap a spawn really queues behind rather than about whichever key a hand edit left
    largest. Its verdicts are the ones this entry quotes above.

  - `-> the wave` (`check_wave`, `scripts/subagent-check.sh`) is the only reading taken
    while a wave is still running: `live_session_count` counts the `summary.json` files
    under the store beside the profile that were written inside a freshness window
    (`LIVE_WINDOW_SECONDS`, 120 s by default), the worktree stores included, and prints
    `live ~<n> of <slots>`. It is a proxy and says so on its own line -- the store keeps
    no parent link beyond `session_kind`, so the count covers this parent, another session
    of the same owner, and a worktree copy alike, and a wave that finished before the
    window reads as idle. A narrow count is a `warning:`, never a failure.

  - `-> the lanes` is one phase line (`check_lanes`, `scripts/subagent-check.sh:1690`)
    with three readers under it, each answering for its own set of the ten routed types,
    so one phase line can carry the writers' verdict and then a finding for a family the
    writers say nothing about. `check_family_lanes`
    (`scripts/subagent-check.sh:1841`) judges the mappers (`explore`, `explorer`) and the
    skeptics (`reviewer`, `security-auditor`), each against its own `--var`, and prints
    nothing when a family already rides pin-lifted aliases; the planners (`plan`,
    `architect`) are not judged at all, because `--var grok_plan_lane` pins that family to
    the parent's alias on purpose. `check_pins` (`scripts/subagent-check.sh:1881`) is the
    key half: a routed type the block never names rides the parent's own model, which is
    an error for the writer and skeptic families and a warning for the mapper and planner
    families - the two whose members ride the parent on some profiles by design - and
    each finding is followed by the `--var` that owns that family:

```text
error: [subagents.models] never pins <role> - an unkeyed type rides the parent's own model, so one box's PARALLEL <n> is its width
note: --var grok_review_lane=<alias> pins <family roles>
```

    the finding at `scripts/subagent-check.sh:1908` and its `warning:` twin at `:1912`,
    the note at `:1918` with the alias read and at `:1920` without it; the writers' own
    pair, `every writer role rides it: <roles>` and the `--var grok_subagents_lane`
    remedy, are at `:1753` and `:1754`.

  - `-> the depth` (`check_depth`, `scripts/subagent-check.sh:2004`) reads the two keys
    the width path never consults - whether a child may spawn at all, and whether an
    over-wide wave is held or refused - so a profile that reads as healthy on the width
    can still be one where no child can run a mapper of its own. An absent key is a
    finding here rather than a pass, graded by who owns the file, because the render
    writes both lines; a readable ceiling comes back as its own note, `max_depth = <n> (a
    depth-2 child holds a fleet stream too)` (`scripts/subagent-check.sh:2051`).

  - `-> the ceiling` (`check_ceiling`, `scripts/subagent-check.sh:2106`) answers this
    machine's half of the width question and judges nothing: every line it prints is a
    `note:`, so no summary counter moves and the findings stay with the four phases above.
    The number is the one `session_width` returns - the smaller of `max_concurrent` and
    `sampling_limit`, the same resolver the width phase prices on and the one
    `ez-micro-plan`'s checker follows, so all three quote one figure - and the line names
    the key it came from and why:

```text
note: slot ceiling = <n>, read off <key> (sampling_limit is absent, so it defaults to this same figure)
note: no slot ceiling to quote - [subagents] states no positive integer in either max_concurrent or sampling_limit
```

    the first wherever a cap reads as a positive integer and the second where neither key
    does; the parenthetical changes with what the profile carries (both caps agreeing, both
    caps with the smaller counting, or one key absent), and
    `[subagents] enabled = false` appends
    ` - [subagents] enabled switches the fan-out off, so that ceiling admits no spawn today`
    to the first line rather than suppressing it. The pin split is one note, and it is the
    line that says which roles a wave can place on more than one box:

```text
note: writer pins: <roles> (<alias>) ride a pin-lifted alias, so a wave spreads over every box; <roles> (<alias>) ride a session-pinned alias or no key at all, which queues them behind one box
```

    either side reads `none` when nothing lands there, a role the block never keys is named
    `(no key: the parent's own model)`, and the whole note is skipped while the fan-out is
    off or the profile has no `[subagents.models]` table - `-> the lanes` says that once.
    The phase then refuses to invent a measurement and names the command that holds one:

```text
note: the measured peak lives in the reflection sweeper, not in this run: python3 ~/.agents/skills/reflect-and-evolve/scripts/session_signals.py --repo . prints two fan-out lines, and the gated note: fan-out children: one carries it, beside the lanes the child sessions rode; the bare note: fan-out: line closes every run and carries no peak
```

    so the peak of a real wave is read from that sweeper and never off a config file.

  #### The whole surface, for a script or CI

  The whole surface, for a script or a CI step that wants the answer rather than the prose
  (`--help` prints the flags and the phase prose; the `sections`, `exit`, and
  `--json keys` lines below are this page's summary of what each of those prints):

```text
bazelisk run //scripts:subagent-check -- [--config PATH] [--parallel N] [--json] [--strict]
bazelisk run //scripts:subagent-check -- --all [--json] [--strict]

  --config PATH   the profile to read; default $HOME/.grok/config.toml, which is the one
                  this workspace's own render owns
  --parallel N    the streams one box serves, what a pinned lane is measured against;
                  default 5, the PARALLEL recipe default in scripts/spark-configure.sh
  --json          one flat object on stdout and nothing else, for a machine to read
  --strict        a warning is a failure, so a fleet-shaped check can gate a pipeline
  --all           the fleet sweep: every workspace container on the daemon, which makes it
                  a stack-host run, and the one flag --config cannot be paired with

  sections        == subagent slots ==, then -> the profile, -> the width, -> the wave,
                  -> the lanes, -> the depth, -> the ceiling, closing with
                  summary: N ok, W warnings, F failed
                  --all prints one section instead, == subagent width sweep ==, then one
                  -> <workspace> (<container>) line and one verdict per workspace
  exit            0 with nothing failed, 1 with a failure (or a warning under --strict),
                  2 on a usage error such as an unknown flag, a non-numeric --parallel,
                  or --all paired with --config
  --json keys     the seventeen keys finish prints (scripts/subagent-check.sh:503), in
                  the order the object prints them:
                  config, marker, max_concurrent, sampling_limit, fleet_width,
                  fleet_width_derived, writers_lane, writers_roles, pinned,
                  pinned_ceiling, max_depth, limit_behavior, slot_ceiling, verdict, ok,
                  warnings, failed
                  max_concurrent and sampling_limit are the two caps the profile states
                  and the width verdict is priced on the smaller; sampling_limit is null
                  when the key is absent, which is what both twins render and the only
                  state in which it defaults to max_concurrent
                  slot_ceiling is the smaller of those two that -> the ceiling prints, so
                  it follows whichever key is the binding cap rather than only
                  max_concurrent, it is null exactly where that phase has no number to
                  quote, and an off fan-out still reads a ceiling rather than a null
                  fleet_width is the '# fleet-width:' comment this render wrote, or the
                  sidecar beside the profile where the CLI already stripped that comment,
                  and fleet_width_derived is what fleet_stream_count in
                  scripts/lib/spark_recipe.sh measures now - the swarm deployments in
                  litellm/config.yaml times the PARALLEL recipe_parallel reads - so the
                  pair disagreeing is the stale render; that key is null wherever the
                  count cannot be reached (a factor unreadable, or a run that refused the
                  comparison), which leaves the run no second opinion and no stale-render
                  claim to make
                  writers_lane is general-purpose's own alias and writers_roles names all
                  four writer roles with what each rides, in the order the render pins
                  them ("general-purpose=agent-swarm,implementer=agent"), with an unkeyed
                  role carried as "none"; both are null on a profile whose enabled key
                  switches the fan-out off, because the lanes phase places nothing there
                  pinned is the writers' placement - true when they ride a session-pinned
                  alias or no key at all, false when every one of them rides a pin-lifted
                  alias - and is null on that same off path; pinned_ceiling carries the
                  one box's PARALLEL that placement is bounded by, and is null wherever
                  the writers spread or were never measured
                  max_depth and limit_behavior read back what the profile states, and
                  both are null when the key is absent or the fan-out is off; a value
                  that is not usable comes back as the file's own text, so null always
                  means the render never wrote the line
                  verdict is ok, warning, or error; ok, warnings, and failed are the same
                  three counts the summary line closes with
                  --all --json prints one flat object per workspace instead, the nine
                  keys sweep_workspaces prints (scripts/subagent-check.sh:2554), in the
                  order the row prints them: workspace, owner, container,
                  running, max_concurrent, fleet_width, fleet_width_derived, verdict,
                  remedy. workspace, owner and container name the row the daemon listed,
                  owner coming from that container's coder.owner label; running is the
                  daemon's own flag; max_concurrent is the width read off that container's
                  own profile and fleet_width the '# fleet-width:' comment it carries - or
                  the sidecar beside it where that comment is gone - so the pair
                  disagreeing is that row's stale render; fleet_width_derived is
                  what fleet_stream_count in scripts/lib/spark_recipe.sh measures on this
                  host now, the same figure the single-profile object carries; verdict is
                  ok, warning, or error, and is the very word the width phase graded that
                  row's finding with, so a sweep row and a single run of the same profile
                  cannot read differently; remedy is the coder update command the row
                  assembles (scripts/subagent-check.sh:2184, :2376) and it is printed as the
                  CLI writes it, so it carries --parameter - a flag that binds to a
                  coder_parameter field and reaches neither grok_subagents_lane nor
                  grok_subagent_max_concurrent, both of which are variable blocks
                  (templates/workspace/coder.tf:13, :64). The command that moves either one
                  is coder templates push --var <name>=<value>, and the workspace then needs
                  a build on that template version. A width or a running flag the sweep
                  could not
                  read is null, and so is fleet_width_derived wherever this run could not
                  count the fleet - an unreadable LITELLM_CONFIG, a config that names no
                  id: agent-swarm-spark- deployment, or a row the width phase sent away
                  before it derived anything (an unusable cap, the fan-out switched off, a
                  table with no max_concurrent line, a digit run too long to be a width) -
                  and so is remedy whenever the sweep
                  has no command to name - a
                  workspace that needs nothing, a stopped one, and a below-width one whose
                  coder.owner label is empty
```

#### The same finding arrives at every start

- The same finding arrives by itself at every start, and the boot now repairs it instead of
  only reporting it: the profile stage of the boot compares the two numbers right after
  re-materializing the config (`boot_stage 6 "the Grok Build profile"`,
  `templates/workspace/startup.sh.tftpl:220`, the two numbers extracted at
  `:268-269`, the comparison at `:273` and the repair at `:274-289`, same lines in
  the devcontainer twin), and when `max_concurrent` sits below
  the `# fleet-width:` echo this same render just wrote, it rewrites that one line to the
  echo. The rewrite goes through a temp file, so a boot that cannot finish leaves the file
  it was given intact, and the warning it prints through `boot_warn`
  (`templates/common/boot-log.lib.sh:45`) is the repair having happened:

```text
warning: subagents width <w> was below the fleet's <f> this render echoes - boot rewrote max_concurrent to <f>; a deliberately narrow width sets both grok_subagent_max_concurrent and grok_swarm_width (docs/troubleshooting.md#the-rendered-width-is-below-fleet-width)
```

  A deliberately narrow width is legal, and the convention the line names is the pair: both
  `grok_subagent_max_concurrent` and `grok_swarm_width` are set in the same push. When the
  rewrite cannot happen the value stays as the file had it, and the boot says so rather than
  claiming a repair it did not make:

```text
warning: subagents width <w> is below the fleet's <f> and boot could not rewrite the stack-owned file - a value that outlived its template (docs/troubleshooting.md#the-rendered-width-is-below-fleet-width)
```

  The echo is also what the CLI removes: at session start the CLI strips every comment
  from config.toml, so `# fleet-width:` is gone from every out-of-boot reader of a live
  workspace. Boot parks the same figure in `~/.grok/.fleet-width`, a sibling of the
  profile the CLI never touches, and `subagent-check` falls back to that sidecar when the
  echo is gone - only where the echo is gone, and never over a present one. The
  "predates it" warning now means neither the echo nor the sidecar exists.

  Where a sidecar lives is where its profile lives: a `--config` run prices the profile
  it names against the sidecar beside that profile, so the sidecar in the caller's own
  home is out of that price, and the sweep reads each container's own sidecar through
  the same `docker exec` shape the profile read runs in. The reader takes the first line
  it can price - a sidecar that ever accumulated more than one echo answers with one
  integer - and a sidecar nobody can read is the same state as an absent one, with the
  reader's stderr staying off the report.

- Remedy, from the stack host, in this order:

```sh
bazelisk run //scripts:push-template    # stack host; no fan-out --var, so the re-push takes
                                        # the variable's own shipped 24
coder update <owner>/<workspace>        # a new build on the template version just pushed
coder start <workspace>                 # that start re-renders config.toml from it
```

  The first of those three steps is also where a stale checkout is caught, and it refuses
  rather than deploys: a push carries the bytes this checkout holds and nothing on the
  server records which commit they came from, so
  `template_freshness_guard` (`scripts/push-template.sh:357`, called once at `:415` before a
  root-equivalent token is minted) measures the checkout against `origin/main` and dies on
  the one state it measured:

```text
error: template push refused - this checkout is <N> commits behind origin/main, so the push would deploy stale template bytes (a stuck subagent width in a workspace is what that looks like from the inside). Pull first (git pull --ff-only) or run bazelisk run //scripts:update-stack, which pulls before it pushes; ALLOW_STALE_TEMPLATE_PUSH=1 pushes these bytes anyway.
```

  `ALLOW_STALE_TEMPLATE_PUSH=1` is an escape and not a clearance: it turns that refusal into
  a warning and lets the stale bytes through on the record.

```text
warning: ALLOW_STALE_TEMPLATE_PUSH=1 - pushing <N> commits behind origin/main
```

  A checkout the guard could measure always records what it is, in both directions, because
  an ahead-of-main push deploys commits `main` does not have yet either:

```text
note: template push provenance: <sha> on <branch>, <N> behind and <M> ahead of origin/main
warning: this checkout is <N> commits ahead of origin/main - the push deploys commits main does not have yet
```

  Every way of not knowing is a pass with a note instead of a verdict - no `git` on PATH, a
  root that is not a git checkout, no `origin` remote, a `git fetch origin` that fails or
  does not answer inside `PROBE_TIMEOUT` (`scripts/push-template.sh:105`), an `origin/main`
  that does not resolve - and each of those notes ends with
  `pushing without a freshness verdict`. A behind/ahead count the git answers with something
  other than a number is a zero rather than a refusal, so a figure the guard cannot read
  never blocks the push it was meant to guard.

  To set a width rather than clear one, name it on that same push: `coder templates push
  --var grok_subagent_max_concurrent=<n>`, or `--var grok_subagents_lane=<alias>` for the
  lane. There is no workspace-level form of either name - both are `variable` blocks
  (`templates/workspace/coder.tf:13`, `:64`), while `coder start --parameter`,
  `coder update --parameter`, and the Variables tab act only on `coder_parameter` fields -
  so a `--parameter` line run against this fault changes nothing and reports success.

  An existing workspace picks a pushed value up only once it is built on the template
  version that carries it, which is what the middle command above is for; a workspace
  created after the push needs no such step. A restart on its own is never the fix: the
  start re-renders `config.toml` from the version the current build already points at.

  That `24` is the variable's own shipped default, and the shipped recipe makes it the
  fleet's ceiling too - the `id: agent-swarm-spark-` deployments in `litellm/config.yaml`
  times the `PARALLEL` that `recipe_parallel` in `scripts/lib/spark_recipe.sh` reads off
  the recipe `scripts/spark-configure.sh` writes, which is the product
  `fleet_stream_count` in `scripts/lib/spark_recipe.sh` prints - so the two numbers agree
  only while nobody shrinks the fleet. `--var grok_swarm_width` on the
  push moves the ceiling line alone now, so set `grok_subagent_max_concurrent` in the same
  push, or a session sized for the old ceiling meets `NoRoom` on a smaller fleet.

- A width under the ceiling is not always a fault: it is the queue an operator sets on
  purpose for a session whose writers ride a pinned lane, where one box's `PARALLEL` is the
  useful width. The check no longer prints the same warning either way. On a profile the
  stack marker claims, a writer set with every key in `[subagents.models]` naming a
  session-pinned alias is an `error:` counted in the summary, and the run exits 1, because
  the render's own `grok_subagents_lane` default is the pin-lifted alias and a width past
  one box's streams cannot be reached on it: `writers ride <alias> (session-pinned: one
  box's PARALLEL <n> is the useful width) - max_concurrent = <n> cannot be reached: every
  writer key names a session-pinned alias, so the writer set queues behind the one box that
  session id resolves to` (`pinned_family_finding`, `scripts/subagent-check.sh:1619`). The
  same writer set in a file no marker claims stays the `warning:` it was, and so does any
  width inside one box's streams - the file's owner and the number together pick the line.
  So the question is what all four writer roles name under `[subagents.models]`, not what
  `general-purpose` alone names, and `--json` prints that per-role answer as
  `writers_roles`.

- The opposite reading is the one this default creates. Drop a shared fleet with
  `--var grok_swarm_width=10` and the width stays the variable's own `24`, so the profile
  carries `10` over `24` and the check answers
  `max_concurrent = <n> is above the fleet width <fleet> - past the fleet's streams the
  extra spawns queue in LiteLLM` - a `warning:` of its own, counted in the summary and
  printed as a warning row by the sweep, an `error:` under `--strict`
  (`over_fleet_finding`, `scripts/subagent-check.sh:1186`). It used to be a note counted
  among the ok rows, which is how a workspace wider than every stream the fleet held came
  to close a sweep clean.
  - The fleet still has to hold the wave: past its streams
  the box refuses the spawn with `NoRoom`
  ([litellm-routing.md](litellm-routing.md#when-a-box-answers-noroom)), so the two knobs
  move together and the width is the half that keeps a fan-out inside the fleet.

#### Only the `PARALLEL` streams of one box run at once though `[subagents] max_concurrent` says its shipped default -> the writers are on a pinned lane

- That width is `grok_subagent_max_concurrent`'s own shipped `default`
  (`templates/workspace/coder.tf:67`), which only an explicit `--var` moves, and
  `bazelisk run //scripts:subagent-check` prints the live figure in its `-> the ceiling`
  phase - read it there rather than trusting this page to keep it current.

- Read both halves of the rendered config, not just the width:

```sh
grep -A4 '^\[subagents\]' ~/.grok/config.toml
grep -A10 '^\[subagents.models\]' ~/.grok/config.toml
```

##### What the two numbers mean

- That first block prints two numbers now: the fleet's own ceiling as `# fleet-width:`,
  above this session's cap as `max_concurrent`
  (`templates/workspace/grok-config.toml.tftpl:443-444`, devcontainer twin
  `templates/devcontainer/grok-config.toml.tftpl:438-439`).

  `24` over `24` is this entry -
  the number is right and the placement is not. `24` over `4` is a different fault, where
  the width itself was set, and
  [the rendered-width entry](#the-rendered-width-is-below-fleet-width)
  is the one that answers it.

  So is the third reading this default creates, `10` over `24`:
  the ceiling shrunk by an operator's `--var grok_swarm_width`, under a width that kept the
  variable's own shipped `24`.

##### Why a pinned lane caps you at one box's `PARALLEL`

- `max_concurrent` is how many a session may have in flight. `[subagents.models]` is
  where each type's traffic goes, and a writer pinned to `agent` carries the workspace's
  own `x-litellm-session-id`, so the whole fan-out lands on the one Spark box that key
  resolves to. That box admits `PARALLEL` full-length streams and the parent session
  holds one of them, which is why the useful width there is one box's `PARALLEL` less
  one, no matter what the number above it says.

  Read both factors instead of trusting this page to keep them current:
  `recipe_parallel` in `scripts/lib/spark_recipe.sh` is the one reader of the
  `keys="PARALLEL=<n> ...` line `scripts/spark-configure.sh` documents and writes onto a
  box with `--apply`, and the box count is the `id: agent-swarm-spark-` deployments in
  `litellm/config.yaml` that the pin-lifted swarm alias places a wave over. The fleet's
  stream count is one times the other, which is what `fleet_stream_count` in
  `scripts/subagent-check.sh` prints; no file here writes either figure down again, and
  the current per-box figure is what `bazelisk run //scripts:subagent-check` prints under
  its `-> the lanes` phase, so read the number there rather than copying it from here.

  The rest queue:
  `limit_behavior = "queue"` holds the overflow rather than failing the spawn.

- The command that says which lane this session's writer pins put your children on is
  the check itself:

```sh
bazelisk run //scripts:subagent-check
```

  Its `-> the lanes` phase pairs each writer role with the alias it rides, and answers
  `writers ride <alias> (session-pinned: one box's PARALLEL <n> is the useful width)`
  for a role left on a pin-kept alias or on no key in `[subagents.models]` at all, and
  `writers ride agent-swarm (unpinned: least-busy spreads over every box)` when the pins
  place them well. On the pinned path the check prints the remedy itself, and it is the
  one that works: move the fan-out to the unpinned alias with
  `--var grok_subagents_lane=agent-swarm` on the push, then restart
  ([which producer wrote the lane](#which-producer-wrote-the-lane) is the half that
  says who set the value in the first place).

  The same rule judges the mapper and skeptic families now, each against its own `--var`
  (`grok_explore_lane`, `grok_review_lane`) and through the one body the writers answer to
  (`pinned_family_finding`, `scripts/subagent-check.sh:1619`): a family with every key
  present and every alias naming a session-pinned alias is drift the render cannot write,
  so it is an `error:` on a profile the stack marker claims once the width sits past one
  box's streams, and a `warning:` in a file no marker claims or a width inside them. The
  remedy names the family's own variable - `--var grok_explore_lane=agent-explore puts a
  mapper wave on every box`. A family that already rides pin-lifted aliases prints nothing,
  and the planners are not judged at all: `--var grok_plan_lane` pins that family to the
  parent's alias on purpose.

##### The depth, and what it costs

- Read those same four lines for the depth, because the block now prints `max_depth`
  beside `max_concurrent` (`templates/workspace/grok-config.toml.tftpl:444-445`), rendered
  from the `grok_subagent_max_depth` variable whose default is 2. At 2 a child spawns
  read-only mappers of its own, so a wave can be wider than the parent's own `slots`, and
  each in-flight child holds one of the fleet's streams - the box count times `PARALLEL`
  read above: a parent sums `1 + spawns` per task and keeps that total at or below the
  fleet's stream count, because a stream past that count is refused by the box with
  `NoRoom`.

  At 1 nothing nests, which is the rollback.

##### The review panel queues too

- A review panel that arrives one at a time is the same queueing. The panel is three
  skeptics dispatched in one turn - requirements, proof, adversary - each on
  `agent-review`, each owning no file, each running read-only mappers - one per unit of its
  angle, three per angle as the floor and as many more as the tree budget leaves free, and
  all of them want the fleet's streams at once.

  While writers are still in flight the
  panel waits behind them, so dispatch it once the writers have landed.
- `GROK_SUBAGENTS_MAX_DEPTH` in the agent environment outranks what `config.toml` says, so
  a workspace that nests differently from its rendered config is carrying that key;
  `env | grep GROK_SUBAGENTS` names it.
- The shipped default puts the writers on the unpinned `agent-swarm` lane, where the
  least-busy picker spreads them over every box, and the fleet's real width is that box
  count times `PARALLEL` - both read above, neither written down here. Four keys come
  from that one variable: `general-purpose`, `implementer`, `documenter`, `tester`.

  If those read `agent`, the template was pushed
  with `--var grok_subagents_lane=agent`, which is the documented rollback to one box.

##### Which producer wrote the lane

- First work out which producer wrote the file, because there are two and they take the
  lane from different places:

```sh
grep -m1 'x-litellm-session-id' ~/.grok/config.toml
```

  - A `ws-...` value means Terraform rendered it;
  - `contributor` means
  `bazelisk run //scripts:seed-dev-env` did, and that path takes the lane from the
  `GROK_SUBAGENTS_LANE` environment variable (`scripts/seed-dev-env.sh`), defaulting to
  `agent-swarm`, the width from `GROK_SUBAGENT_MAX_CONCURRENT`
  (`scripts/seed-dev-env.sh:193`, the variable's own shipped `24`), and the ceiling from
  `GROK_SWARM_WIDTH` (`scripts/seed-dev-env.sh:185`), so a contributor home carries the same
  two numbers.
- On the Terraform path, no dotenv key, no CLI flag, and no `//scripts:push-template`
  passthrough names that variable, so it was set by a raw
  `coder templates push --var grok_subagents_lane=...`. Undo it the same way from the
  stack host, or by re-pushing once the default in `templates/*/coder.tf` is
  `agent-swarm`:

```sh
bazelisk run //scripts:push-template    # stack host; takes the coder.tf defaults
coder restart <workspace>
```

- Restarting is not optional: the value is baked into the agent's startup script at push
  time, and `update-configs` deliberately never re-copies `config.toml`.
  See [litellm-routing.md](litellm-routing.md) and
  [the fan-out seam](grok-build-and-agents.md#the-fan-out-seam).


#### The writer roles ride a session-pinned lane

- The second half of the boot advisory is a placement verdict, not a width verdict, and the
  boot body prints its own shorter copy; `-> the lanes` below gives the check's longer one.
  The boot's width repair ([the rendered-width entry](#the-rendered-width-is-below-fleet-width))
  touches the width only - it rewrites `[subagents] max_concurrent` and never
  `[subagents.models]` - so a pinned writer lane keeps its `boot_note`
  (`templates/workspace/startup.sh.tftpl:296`, the advisory at `:290-297`; the devcontainer
  twin carries the same advisory at `:290-297`) and the re-push remedy this section names:

```text
subagent writers ride <alias> (session-pinned: one box's streams are the useful width) -- --var grok_subagents_lane=agent-swarm puts a fan-out on every box
```

  The symptom is a fan-out that never leaves one box: every child the parent launched does
  start, the first few make tool calls, and the rest sit in LiteLLM's queue while the box
  this session's id resolves to fills its own streams. Nothing errors and nothing is
  refused - `limit_behavior = "queue"` holds the overflow rather than failing the spawn -
  so the wave runs at the pace of a serial pass while the width above it still reads as
  wide as ever. That gap, a healthy width over a pinned lane, is what this entry is for; a
  width that is itself too small is already answered by
  [the rendered-width entry](#the-rendered-width-is-below-fleet-width).

##### A pin and a width sit in two different tables

- Read both halves of the rendered config, because the two numbers and the placement come
  from two tables that answer to two different variables:

```sh
grep -A4 '^\[subagents\]' ~/.grok/config.toml
grep -A10 '^\[subagents.models\]' ~/.grok/config.toml
```

  - The `[subagents]` table is the width: `max_concurrent`, with the fleet's own ceiling on
    the `# fleet-width:` comment above it. Both twins render it from
    `grok_subagent_max_concurrent`, whose null arm falls back to `grok_swarm_width`
    (`templates/workspace/main.tf`, devcontainer twin `templates/devcontainer/main.tf`).
  - The `[subagents.models]` table is the placement: one key per subagent type, naming the
    alias its traffic rides. An alias that keeps the workspace's `x-litellm-session-id`
    sends every child carrying that key to the one Spark box that id resolves to; a
    pin-lifted alias is instead placed by the least-busy picker over the whole fleet. Which
    aliases do which is `litellm/config.yaml`'s and the twins' business, and
    [litellm-routing.md](litellm-routing.md) keeps that table.
  - The four writer keys - `general-purpose`, `implementer`, `documenter`, `tester` - all
    take their alias from one template variable, `grok_subagents_lane`
    (`templates/workspace/grok-config.toml.tftpl`, twin
    `templates/devcontainer/grok-config.toml.tftpl`), so a single value moves the whole
    fan-out onto one box or off it. That is why the note names one parameter and not four.

##### The check that proves the verdict

- The command that says which lane this session's writer keys put your children on is the
  check itself, and it runs from inside the workspace:

```sh
bazelisk run //scripts:subagent-check
```

  Its `-> the lanes` phase (`check_lanes`, `scripts/subagent-check.sh`) prints one verdict
  for the writer set. These are the sentences it can print, in the check's own words:

```text
ok: writers ride <alias> (unpinned: least-busy spreads over every box)
warning: writers ride <alias> (session-pinned: one box's PARALLEL <n> is the useful width)
warning: writers ride the parent's model (session-pinned: one box's PARALLEL <n> is the useful width)
warning: writers split across lanes: <listing> - <roles> ride a pinned alias or no key at all, so one box's PARALLEL <n> is their width
```

  The first is the shipped state and asks for nothing. The second is the boot note's case:
  every writer key is present and names a session-pinned alias. The third is a writer type
  with no key at all in `[subagents.models]`, which leaves it on the parent's own model and
  that model's pin. The fourth is the half-spread render - the state that reads as healthy
  while part of the wave queues - and it names which roles sit on which alias.

  Every pinned path is followed by the remedy in the check's own words:

```text
note: --var grok_subagents_lane=agent-swarm puts a fan-out on every box -- agent-swarm is what templates/workspace/coder.tf and its templates/devcontainer/coder.tf twin already default that --var to, so the move is a re-push that carries it: on the stack host, coder templates push <template> --directory templates/workspace --yes --var grok_subagents_lane=agent-swarm, or bazelisk run //scripts:push-template, which passes no lane of its own and so re-pushes that coder.tf default; then build the workspace on that template version and restart it, because the value is baked into the startup script at push time.
```

  And when the profile carries the stack marker, every writer key names a session-pinned
  alias, and the session's own width sits past one box's streams, the same clause arrives as
  a failure that takes the width back instead (`pinned_family_finding`, which prices on the
  smaller of `max_concurrent` and `sampling_limit` and names that key in its own line):

```text
error: <clause> - <key> = <width> cannot be reached: every writer key names a session-pinned alias, so the writer set queues behind the one box that session id resolves to; --var grok_subagents_lane=agent-swarm puts a fan-out on every box, and agent-swarm is what the render writes by default
```

##### The one parameter that lifts it

- One push moves all four writer keys, because one variable owns them:

```sh
bazelisk run //scripts:push-template    # stack host; takes the coder.tf defaults
coder update <owner>/<workspace>
coder restart <workspace>
```

  A raw `coder templates push --var grok_subagents_lane=agent-swarm <template>` does the
  same from the stack host, and a re-push through this repo's own front door clears a lane
  somebody pinned by raw push, since that script passes no fan-out lane of its own. The push
  alone changes nothing for a running workspace: the lane is baked into the agent's startup
  script at push time, so the workspace has to build on the new template version and then
  start, and `update-configs` deliberately never re-copies `config.toml`.
  [Which producer wrote the lane](#which-producer-wrote-the-lane) is the half that names who
  set the value, including the contributor home's `GROK_SUBAGENTS_LANE`
  (`scripts/seed-dev-env.sh`).

- While the lane stays pinned, one box's streams are the useful width, and the check reads
  both factors rather than this page holding either figure: `recipe_parallel` in
  `scripts/lib/spark_recipe.sh` is the one reader of the `keys="PARALLEL=<n> ...` line
  `scripts/spark-configure.sh` documents and writes onto a box with `--apply`, the box count
  is the `id: agent-swarm-spark-` deployments in `litellm/config.yaml` that a pin-lifted
  alias places a wave over, and `fleet_stream_count` in that same library multiplies the two
  into the fleet's stream count. A wave wider than the box you are pinned to buys queue
  depth rather than throughput, so widen the lane before widening the wave - and
  [the pinned-lane entry above](#only-the-parallel-streams-of-one-box-run-at-once-though-subagents-max_concurrent-says-its-shipped-default---the-writers-are-on-a-pinned-lane)
  is the read on what the same pin costs a review panel and a nested mapper.


#### A fleet run fans out narrower than its slots -> the checker refuses it and the sweeper measures the peak

- Symptom: a fleet run that lands one or two children at a time while the profile's
  `[subagents]` block reads wider, and nothing in the session's own output says so - the
  wave goes out, the boxes idle, and the run closes at roughly the wall-clock of a serial
  pass. The width the profile states is not the evidence; two readings are, and neither is
  a number an operator remembers. The dispatcher's own checker refuses a plan that left
  seats empty with work still ready to send, and the reflection sweeper prints the widest
  fan-out this machine has actually managed.

- What to run before the fleet goes out -- the dispatch gate the `ez-micro-plan` skill
  ships, whose canonical seed is `templates/common/ez-micro-plan.plan_check.py`. Inside a
  checkout that carries that file, run THAT copy, because the one under `~/.agents/skills`
  is whatever the workspace booted with and a rule landed after that boot is invisible to
  the gate deciding your wave -- every run opens stderr with `note: checker <path>
  (<n> lines)`, and names the checkout's copy when it is not the file that answered:

```text
python3 templates/common/ez-micro-plan.plan_check.py .grok/plans/<slug>/plan.md --ready
```

  Outside a checkout the booted copy at
  `~/.agents/skills/ez-micro-plan/scripts/plan_check.py` is the fallback, and it enforces
  only the rules that existed when the workspace booted.

- What the refusal means, when it will not print the wave:

```text
wave 1 is <n> tasks wide against <slots> slots; the fleet idles, so split the coarse tasks further, or say why in `narrow waves ok:`
```

  - `<slots>` is not the plan's own figure. The checker reads the session's real ceiling
    off the rendered profile - the smaller of `[subagents] max_concurrent` and
    `[subagents] sampling_limit`, which is what `session_width` in
    `scripts/subagent-check.sh` answers with - so a plan cannot pass the rule by writing a
    narrower `slots:` for itself, and a `slots:` above that ceiling is refused outright,
    because an over-admitted stream is refused by the box rather than queued.

  - The fix is the split, and the two dials are the work and the children: cut the coarse
    task until the wave fills the seats, or hand a task `spawns:` and let it fan out
    read-only mappers of its own. An under-wide opening wave idles the fleet for the whole
    run, which is why the gate refuses it rather than letting it run.

  - A wave that is narrow for a real reason owes that reason in words, and only words
    clear it: a `narrow: <reason>` line on the task or on the wave, or the plan-level
    `narrow waves ok:` in `## Dispatch`, whose value is a sentence rather than a switch. A
    bare `narrow:` with nothing after the colon names no reason and the refusal stands.
    Those two forms answer every narrow-wave refusal in this list except the fat-tail one
    at the end of it, and that one names what it does answer to.

  - A later level of the `needs:` graph prints the same sentence with its own wave number
    in it, and there a narrow level is often right - the graph genuinely runs one task deep
    - so that one is answered with the reason rather than a re-cut.

  - One shape is the fleet being used rather than a split left coarse, and the checker
    says so in its own words instead of asking for a wider wave: `the wave already pays
    every stream the fleet holds, so say why in \`narrow waves ok:\``. A wave bounded that
    way spent the last stream the boxes hold, so no finer split can buy it another seat,
    and a rule that pushed anyway is how a plan ends up inventing a task to look busy.

  - The one shape that waiver does not reach is the fat tail, and it prints its own
    refusal: the wave shipped every producer the plan holds, seats still sat empty, and a
    task inside it owns more paths than a micro task carries. That wave is not small, it is
    fat - one child is holding files other children could have taken at the same time - and
    the author of the packed `owns:` is the author of the sentence that would excuse it, so
    `fat_tail_waived` reads the excuse only from a named `## Waiver` section, and only when
    that section carries both its keys.

```text
wave 1 is <n> tasks wide against <slots> slots with every producer shipped, and <ids> own more than the 3 files a micro task carries; split the fat task one file per child and the seats fill, or say why in `## Waiver` with the `instrument:` that says the fleet was already busy
```

  - `instrument:` is the half the plan cannot assert its way past: it names the
    measurement that says the fleet was already busy, and only the four held in
    `NARROW_WAIVER_INSTRUMENTS` answer - `cost-line` (the `cost: <n> streams of <fleet>`
    line `--ready` writes), `ready-line` (the `ready: | wave: | slots:` line that same run
    writes), `subagent-check` (`session_width` in `scripts/subagent-check.sh`, whose
    ceiling the `<slots>` bullet above reads), and `subagents-table` (the `[subagents]`
    table of the rendered profile). A name outside those four is a claim about the fleet
    with no figure behind it, and `narrow_waiver_instrument` answers by listing them.

  - Four waiver shapes will not clear the fat tail, and each is a shape a plan reaches
    for first: the plan-level `narrow waves ok:` in `## Dispatch` (that key is read only
    by `narrow_waves_waived`, so it clears every other refusal here and nothing in this
    one); the same two bullets written into `## Goal`, which is prose no reader consults;
    the same two keys under a `### Waiver` heading inside `## Tasks`, which
    `split_sections` - keying on `## ` - hands to the task parser instead of the waiver
    reader; and the fat task's own `narrow:` line, which `fat_tail_waived` refuses by
    name, because the child that took the empty seats cannot write the note that excused
    taking them. That reason belongs in `## Waiver` or on a task that is not fat.

  - An incomplete waiver says which half it is missing: `## Waiver` waives the fat wave
    but states no reason when only the instrument is there, and names no instrument the
    checker can re-run when only the reason is. Splitting the fat task one file per child
    is still the fix - the waiver is what an operator writes when a measurement says the
    boxes were busy already.

- What to run for a run that already went out narrow, or for a width no transcript
  settles: the reflection sweeper
  `~/.agents/skills/reflect-and-evolve/scripts/session_signals.py` - the session sweeper
  step 1 of the `reflect-and-evolve` runbook runs - prints two fan-out notes and keeps each
  on its own prefix. The table-closing one counts how much of the sweep fanned out and prints
  on every run, a zero included, with its `lanes:` tail only when something dispatched; the
  dispatch-width one is the note whose tail settles whether the lanes were used at all, and it
  prints only when the store holds fan-out evidence at all:

```text
note: fan-out: <n> of <m> sessions read spawned a subagent[; lanes: <alias> x<count>[, ...][; <k> more lanes folded]
note: fan-out children: <n> of <total> sessions called spawn_subagent; child sessions on lanes: <alias>=<count>[, ...][, +<k> more (<m> sessions)]; peak <p> of <slots> slots[; sweep widened with <w> worktree child session[s]]
```

  - Each optional part carries a finding of its own. The mix names at most six lanes
    (`LANE_MAX` in `templates/common/reflect-and-evolve.session_signals.py`), busiest
    first, and the fold entry carries the session count the suppressed aliases hold -
    whether a hidden lane matters is a question only that count answers. `<total>` counts
    only the sessions the sweep could judge, so a directory it skipped or a session aged out
    of the window cannot hold the dispatch rate down. The widening tail prints only when the
    sweep folded in children the store filed under their worktrees, which is what tells a
    widened sweep apart from a store that always held that many - and a store the operator
    declares by hand folds in the same way, so its sessions reach the peak exactly as an
    auto-folded worktree child's do.

  - The flag that widens the sweep by hand is `--store <path>`, repeatable, taking a store
    directory or its escaped name under `sessions/`. It is for children a scratch
    `git worktree add` filed where the profile's own worktrees root cannot reach. A value that
    lands on no directory is refused rather than ignored: one `error:` line naming that value
    and exit 2, because a sweep that quietly dropped the path would price the fleet by the
    sessions it failed to locate. Each store that did resolve is claimed by a second note,
    printed immediately after the `note: fan-out children:` line:
    `note: sweep declared <k> store[s] adding <s> session[s] - the peak above folds them`.

  - Which half of that resolution failed is in the line itself, and `<sessions dir>` is the
    root the sweep looked under, so one `error:` names both the value it was given and where it
    went looking. `--store <value> names no session store under <sessions dir>` is a value that
    is not a directory, an empty value included - there is nothing to resolve, so the run stops
    before it sweeps anything. `--store <value> holds no session directory under <sessions dir>`
    is a directory that resolves and then holds no session directory, a session directory being
    one that holds a `summary.json` or a `signals.json`. That second one is the likelier of the
    two and the quieter to type: the path exists, and it is the worktree root, the home
    directory, or the parent of the store rather than the store itself.

  - Either refusal costs the whole run - exit 2, no `== session signals ==` table, and no
    `note: fan-out children:` line, with the `summary:` closing on that single `error:`. The
    table-closing note is the one fan-out note that still prints, and it prints at zero:
    `note: fan-out: 0 of 0 sessions read spawned a subagent`. Nothing printing on the children
    prefix is the point: a path declared by hand that resolves nowhere is where those child
    sessions would have been, so the sweep cannot tell a fleet that never fanned out from a
    mistyped path, and a table narrowed to the stores that did answer would print a peak nobody
    measured. That is the very miss `--store` exists to close - an invisible fleet under-prices
    the wave that ran - so a declared path reaching nowhere takes the run down with it rather
    than quietly shrinking the denominator. Correct the value and re-run; drop the flag instead
    and the fan-out line that comes back prices only what the profile could reach on its own.

  - `peak <p>` is the largest number of recorded child sessions live at the same instant
    anywhere the sweep read - store-wide, not per-parent. The store keeps no parent link for a
    child beyond `session_kind`, and `peak_children` in
    `templates/common/reflect-and-evolve.session_signals.py` folds every child window the
    sweep holds into one pass and the sweeper groups no window by spawner, so the digit prices what this
    machine did, not what a plan intended, and never the width of a single wave.
    A peak near the ceiling says the wave filled the session and the split was already
    fine; a peak far under it says the wave was never wide, which is the split's fault and
    not the fleet's. No digits print when the store holds no fan-out evidence, so a missing
    line means nothing was measured rather than nothing happened.

  - Quote the peak beside a ceiling and never on its own. Compare it with what
    `-> the ceiling` - the phase this change adds to `scripts/subagent-check.sh` - prints,
    which is the smaller of the two caps, and with the `<slots>` the fan-out line itself
    carries, which is `[subagents] max_concurrent`: the two figures part company the moment
    a profile carries a `sampling_limit`, and the lower of them is the cap a spawn really
    queues behind.

- The other reason a wide wave crowds one box is the pin rather than the plan: a wave of
  writers whose every `[subagents.models]` writer key names a session-pinned alias is
  placed on the single box that alias resolves to, however wide `slots:` reads. `-> the
  ceiling` names which writer roles ride a session-pinned alias, `-> the lanes` carries the
  per-role verdict with the `--var` that owns it, and the remedy is the one this page
  already carries - the `### The writer roles ride a session-pinned lane` entry and its
  `#### The one parameter that lifts it`.

- A script that trends this rather than reading the prose: the checker's `--json` object
  carries `slots_source` and `slots_configured`, so a machine can see which key the
  session's ceiling came from, and `bazelisk run //scripts:subagent-check -- --json`
  carries `max_concurrent`, `sampling_limit`, `slot_ceiling`, `pinned`, and `writers_roles`
  beside the fleet's own pair - `slot_ceiling` is the smaller of the two caps, the same
  figure `-> the ceiling` prints.


#### Which of my workspaces still render a narrow width -> the fleet sweep names them

- Everything above answers for one workspace, because the check reads one
  `~/.grok/config.toml` and that file is that workspace's own. The stored parameter is
  per workspace too, so a stack that drifted under the old default is one page to open per
  workspace. `--all` walks them from the stack host instead:

```sh
bazelisk run //scripts:subagent-check -- --all
```

  It enumerates every container labelled `coder.workspace_id` on the daemon (the DinD
  sidecar carries that label as well and is left out), reads each container's rendered
  profile, and prints the width verdict for it beside the one `coder update` line that
  clears the stored value.

  Enumeration is one `docker ps -a` on that label, cut into four
  tab-separated columns - workspace, owner, container, state - and a row is judged only when
  it is exactly those four columns, the workspace, container and state each say something,
  and no one of the four runs past 255 characters (`scripts/subagent-check.sh:2566-2567`). A
  field that long is no Coder name, and a container whose state nobody read is neither the
  running one nor the stopped one, so exec-ing into it would print a verdict built on
  nothing.

  The owner column alone is exempt from the say-something test, and on purpose: a
  container whose `coder.owner` label is absent is still a workspace whose width deserves a
  verdict, and it is the missing-label case below. It still has to be a column and still has
  to be under 255 characters.

  Like `//scripts:branch-hygiene` it reports and never
  writes: it starts nothing, stops nothing, rewrites nothing, and runs no `coder` command,
  and the one thing it does to a running container is `docker exec` a read-only `cat` of the
  profile that workspace's own boot already rendered. The report and the commands it prints
  are the deliverable, and you run those yourself, on the host.

  Reading one profile needs no
  docker-facing library either: `--config` never loads `scripts/lib/coder_api.sh`, which the
  `--all` branch sources for itself (`scripts/subagent-check.sh:3069-3072`) to get `stack_timeout`
  and `DOCKER_BIN`.

```text
== subagent width sweep ==
-> evo (coder-alice-evo)
warning: max_concurrent = 4 is below the fleet width 24
note: coder update alice/evo --parameter grok_subagent_max_concurrent=24
-> self (coder-alice-self)
ok: max_concurrent = 24, the fleet's own width
summary: 1 ok, 1 warnings, 0 failed
```

##### A row the sweep cannot use

- A row the sweep cannot use says so at the foot of the report instead of vanishing out of
  it. Nothing is printed for the row itself - no `->` phase line, no exec, no verdict,
  nothing counted in the summary - but the sweep counts what the daemon named and what it
  judged out of that same one `docker ps` answer, and prints the difference when there is
  one (`scripts/subagent-check.sh:2693`):

```text
note: 1 of the 3 rows this daemon listed were not judged - a DinD sidecar row is expected among them, and anything else is a row that was not four usable columns
```

  and, when the daemon named rows and not one of them was usable
  (`scripts/subagent-check.sh:2570`):

```text
note: the daemon listed 2 row(s), none of which was a workspace this sweep could judge
```

  Both counts come off the one call, so a second `docker ps` seeing a slightly different
  fleet cannot turn an honest report into an arithmetic accident.

  The answer the counters
  read is the daemon's stdout and nothing more: its stderr goes straight to the terminal,
  so the reason a daemon refused is heard while a CLI or `sudo docker` notice is never
  tallied as a container this sweep failed to judge.

  This note is the whole
  reason the sweep keeps the daemon's raw answer rather than filtering inside the call:
  before it, one stray tab inside a `coder.workspace_name` label was enough to drop that
  workspace out of the report with nothing said about it, and `summary: 1 ok, 0 warnings, 0
  failed` read as a healthy fleet that simply had no third workspace.

  The DinD sidecar row is
  excluded from the listed count as well as from the verdicts, so a host running one sidecar
  per workspace never sees this note; a daemon holding nothing but sidecars closes with
  `note: no workspace containers on this daemon - nothing to sweep` and `summary: 0 ok, 0
  warnings, 0 failed`, exit 0, exactly like an empty one.

  Under `--json` the note rides
  stderr with the rest of the prose, so stdout stays the per-workspace objects alone.

##### What it judges, and what a stopped container gives you

- What it judges is the rendered profile of the running workspaces: it execs into the
  container and reads the file that workspace's agent actually boots with, not what the
  template would render on the next start. A stopped container has nothing to exec into,
  so it cannot be read and is reported as such rather than guessed at:
  `warning: coder-alice-evo is stopped (exited) - its profile is unreachable and its width
  comes from the stored parameter`.

  - That warning is the whole of what a stopped workspace
  gets: no `note:` remedy line follows it, and under `--json` that workspace's `remedy` is
  `null`, because the sweep has read no number to fill the command with.

  - What clears a
  width that has sat stale for weeks is the push every other offender takes. The sweep
  prints `coder update <owner>/<workspace> --parameter grok_subagent_max_concurrent=<n>`
  because that is the string it assembles (`scripts/subagent-check.sh:2184`), and you
  compose the `<n>` yourself - the width you want that workspace to boot with, the
  variable's own shipped `24` unless you shrank the fleet on purpose, and neither that
  number nor the `# fleet-width:` beside it is readable through a stopped container. But
  that printed line updates nothing: the width is a `variable` block, not a
  `coder_parameter`. Run `coder templates push --var grok_subagent_max_concurrent=<n>`
  (or `bazelisk run //scripts:push-template` to take the `coder.tf` default back), then
  build that workspace on the pushed template version. Start it and the next sweep reads
  the profile and prints its own line for you.

  - A running container that carries no `coder.owner` label is the other case where the sweep
  hands you the command: `coder update /<workspace> --parameter ...` is not a target, and a
  command that cannot run is worse than none, so it prints the flag it knows and leaves the
  target to you, and the JSON channel carries `"remedy":null` for the same reason:
  `note: no coder.owner label on <container> - run coder update <owner>/<workspace> --parameter grok_subagent_max_concurrent=<n>`
  There you compose the owner rather than the number - the profile was read, so `<n>` is
  already filled with the `# fleet-width:` it carries.

##### The sweep judges the writer lane too, and names the re-push that lifts it

- Width is only half of a rendered profile. `judge_lanes` runs each container's
  `[subagents.models]` through the same bodies the single-profile `-> the lanes` phase
  answers with - `family_lane_finding` for the aliases and `check_pins` for the keys - so
  the two channels cannot call one profile healthy and the other a fault.
  `sweep_lane_severity` carries the finding's word up to the row's verdict, so an error
  lands in the summary and the exit code, and under `--json` the row carries
  `"verdict":"error"` beside the same remedy the prose prints.

  What this row exists to catch is the state the width verdict used to close on an `ok`
  while every writer queued behind one box: a file the stack marker claims whose writer keys
  still name a session-pinned alias once the width sits past one box's `PARALLEL`.

```text
error: writers ride agent (general-purpose implementer documenter tester) - general-purpose
       implementer documenter tester ride a session-pinned alias, so one box's PARALLEL <n> is
       their width - max_concurrent = <n> cannot be reached: every writer key names a
       session-pinned alias, so the writer set queues behind the one box that session id
       resolves to; --var grok_subagents_lane=agent-swarm puts a fan-out on every box, and
       agent-swarm is what the render writes by default
note: coder templates push <template> --directory templates/workspace --yes --var
      grok_subagents_lane=agent-swarm, then build alice/pinned on that template version and
      restart it
```

  The row fails and the sweep exits 1. The reads a single run already gives ride the same
  bodies onto the sweep, each kept apart from the others on purpose:

  - A deliberate rollback - the same pinned alias under a width inside one box's streams -
    is a `warning:`, not a failure. The profile can live with the pin, and the row warns
    exactly as a single run of the same file warns.
  - A render carrying neither stack marker is refused by the marker line before this row
    speaks, so the lane verdict stays silent: one defect, one restart order, never a pair.
  - A render that wrote `[subagents]` but never wrote `[subagents.models]` gets one warning -
    `no [subagents.models] table in <container> - the render never wrote the lane pins, so
    every subagent rides the parent's own model; restart the workspace to re-materialize` -
    and a profile with no `[subagents]` table at all is `judge_width`'s missing-render
    finding, not this row's, because the restart that re-materializes both is already owed.
  - The render's own state - every writer on a pin-lifted alias - prints nothing, and the row
    keeps the width verdict and the count the summary gave it.

  The remedy is the re-push that lifts the pin, and the sequence that proves it is the one
  [which producer wrote the lane](#which-producer-wrote-the-lane) names. A build of the
  workspace on the pushed template version stands between the push and the restart, because
  the lane is a `variable` block rendered at push time and a restart on the old version
  re-applies the pin:

```sh
bazelisk run //scripts:push-template             # stack host; carries the coder.tf default
coder update <owner>/<workspace>                 # a new build on the template version just pushed
coder restart <workspace>                        # the value is baked into the startup script
bazelisk run //scripts:subagent-check -- --all   # the row must come back clean
```

##### Why the fan-out spreads and the parent stays pinned

- The remedy lifts the pin on the fan-out only, and that is the trade this stack made, not
  an oversight left in the render. A session-pinned parent keeps its `x-litellm-session-id`
  on one box, so its prompt cache stays warm across turns: the `resumed at N` line in the
  box's log is that cache hitting, and a long conversation re-prefilled from zero is the
  eviction
  [what evicts the prompt cache on this box](#what-evicts-the-prompt-cache-on-this-box)
  counts. The planner is pinned for the same reason - it re-reads what it just read, and its
  answer steers every wave after it.

  What the pin costs is concurrency: a pinned family queues behind the one box that session
  id resolves to, and that box admits only `PARALLEL` full-length streams. The fan-out -
  writers, mappers and skeptics, many short streams that share no conversation prefix - is
  therefore placed on the pin-lifted alias, where the least-busy picker spreads it over every
  box. Max concurrency is the top priority, and the cache is kept exactly where it pays: the
  long-lived conversation, not the wave.

##### Two verdicts for a profile it could not read

- Two verdicts cover a running container whose profile the sweep could not get at, and both
  are kept apart from the missing-render warning on purpose. `docker exec` passes `cat`'s
  status through, so a status is evidence about the file only when nothing else produced it:

  - `warning: <container> did not answer within <n>s - the sweep cannot read its profile`
    is the cap biting: the exec had not returned when `PROBE_TIMEOUT` cut it off, which is
    `timeout(1)`'s 124, or 137 once the kill landed. The container is up and hung.
  - `warning: <container> could not be read (docker exec returned <rc>) - its profile says nothing`
    is the exec itself failing for a reason that is not a missing file and not the timeout:
    any status outside 0, 1, 2, 124 and 137 lands here.
    - Some of those are docker refusing
    the exec (`126`), and `127` is as likely to be the in-container `sh` not finding `cat`
    as it is docker - the read is `docker exec -- <container> sh -c 'cat "${HOME:-/home/coder}/.grok/config.toml" 2>/dev/null' sh`
    (`scripts/subagent-check.sh:2263-2265`), so a container whose image has no `cat` answers
    through this same branch. What stays out of it is 1 and 2, which are `cat`'s own answer
    rather than the exec's.
    - The `--` before the container name is load-bearing: that name is
    a label value the sweep never chose, and one that parses as a `docker exec` flag would
    have docker read a different container while the sweep went on attributing that profile
    to the workspace it was actually sweeping.

  Neither is what 1 and 2 mean - the exec ran and the file was genuinely absent:
  `warning: no profile at /home/coder/.grok/config.toml in <container> - the boot render has not run`.
  Call a hung or refused exec a missing render and the operator restarts a workspace whose
  boot ran fine.

##### A width that is not a comparable number

- A width that is not a number the shell can compare gets its own verdict rather than the
  missing-line one. A `max_concurrent`, or a `# fleet-width:`, carrying a digit run too long
  to hold is unreadable and incomparable: bash errors on the numeric test and both the
  below-width and the above-width comparison fall through, which would report a corrupted
  file as the shipped state.

  For a profile carrying `max_concurrent = 99999999999999999999`
  under `# fleet-width: 24` the sweep prints this, and `--config` on the same bytes prints
  the identical line (`scripts/subagent-check.sh:2398` in the sweep, `:1521` in the
  single-profile check):

```text
warning: max_concurrent = 99999999999999999999 against fleet-width = 24 is not a width this stack can mean (the parameter is capped at 64)
```

  It counts as the row's one warning and both JSON fields come back `null`, because there is
  no number left to report.

  This is a fix to the sweep's wording and not to the finding: the
  branch used to clear the field and fall through into the missing-line verdict the
  single-profile check quotes above, printing `the [subagents] table carries no
  'max_concurrent' line - a hand edit, which no restart undoes` for a line that was present
  and correct, while `--config` on the very same file said it was an un-comparable width.

  One profile, two stories, and neither one the fault in the file - which is how a session gets
  burned:
  - the operator hand-edits a render that needed no edit
  - restarts a workspace whose boot runs fine
  - follows the sweep's "no restart undoes it" and rules out the one action
    that would have helped.

  The two paths now say the same thing, so one read of either is
  enough to act on.

##### Clear the stored parameter

- The number to clear is the one the workspace's template version carries. Every start
  re-renders `config.toml` from that version, so a restart on its own re-applies the same
  number; what moves it is `bazelisk run //scripts:push-template` - which sends no fan-out
  `--var`, so a re-push takes the `coder.tf` default - or a raw `coder templates push --var
  grok_subagent_max_concurrent=<n>`, followed by a build of that workspace on the pushed
  version. `coder update <owner>/<workspace> --parameter ...` and the Variables tab bind to
  a `coder_parameter` field and there is none for this width
  (`templates/workspace/coder.tf:64`). The sweep prints that `--parameter` line per offender
  with the owner and the `# fleet-width:` it read off that profile already filled in, which
  is why reading the fleet is the part worth scripting and the push is the part you run by
  hand.

##### Where it refuses to run

- It runs on the stack host and refuses everywhere else, because a workspace's `docker`
  addresses its own sidecar (see the preamble at the top of this page):

  - inside a workspace, or in the contributor container, where `CODER_WORKSPACE_ID` or
    `EVO_T1_DEVCONTAINER` is set: `error: subagent-check --all is a stack-host run: this
    shell's docker addresses its own sidecar`;
  - paired with `--config`, which names one path and so contradicts a sweep:
    `error: --all judges every workspace, not one path`, with the usage block on stderr and
    exit 2;
  - with no `docker` on PATH: `error: cannot list workspace containers - the docker CLI is
    not on this host`. A daemon that will not answer is
    `error: cannot list containers - is the docker daemon reachable from this host?`;
  - with `docker` on PATH but no `timeout` beside it: `error: cannot bound any daemon call -
    timeout(1) is not on this host`, exit 1, with no `== subagent width sweep ==` heading
    above it because `host_guard` still runs ahead of the section. Every daemon call is
    wrapped by `stack_timeout`, which calls `timeout(1)` unconditionally
    (`scripts/lib/coder_api.sh:63-66`), so a host missing that one binary failed every call
    with `command not found` and the sweep blamed the daemon for what was a missing coreutils
    (`scripts/subagent-check.sh:2546`);
  - with a `PROBE_TIMEOUT` carrying anything but digits - a word, a decimal, a leading
    space: `error: PROBE_TIMEOUT='<value>' is not a whole number of seconds`. That cap bounds every
    docker call through `timeout(1)`, which refuses to start on a non-numeric one, so the
    sweep checks it before it asks the daemon anything and prints this instead of letting a
    failed `timeout` read as an unreachable daemon.
    - An empty value never reaches that check:
    `scripts/lib/coder_api.sh:43` is `PROBE_TIMEOUT="${PROBE_TIMEOUT:-20}"`, and `:-`
    substitutes on empty as well as unset, so an empty cap silently takes the library default
    of 20 seconds and the sweep runs;
  - with a `PROBE_TIMEOUT` that is all digits and zero, which is every form of it (`0`, `00`,
    `000`): `error: PROBE_TIMEOUT='0' sets no cap: timeout(1) reads 0 as unlimited`. Zero
    clears the arm above and `timeout(1)` reads it as no limit at all, the opposite of a cap,
    so the sweep dies before any docker call: exit 1, nothing on stdout, no
    `== subagent width sweep ==` heading, because the guard runs ahead of the section
    (`scripts/subagent-check.sh:2198`);
  - a host carrying no workspace containers is not a fault:
    `note: no workspace containers on this daemon - nothing to sweep`, closing with
    `summary: 0 ok, 0 warnings, 0 failed`, exit 0.

## Docker-in-docker

### `Cannot connect to the Docker daemon at tcp://dind:2375` -> the sidecar, or DinD off

Cause: the sidecar is unhealthy, its image was never pulled, or the workspace was
created with DinD off.

- `DOCKER_HOST` is injected per template, not per toggle. `templates/workspace` sets
  it only while the toggle is on; `templates/devcontainer` sets it always, because
  that template always provisions the sidecar and the `devcontainer` CLI has to
  reach its daemon either way.

  So a set `DOCKER_HOST` tells you the template; the
  *docker-in-docker* metadata tile tells you the state (the devcontainer template
  always reads `on (tcp://dind:2375)`, the workspace one reads `off` when unset).
- Three separate reads, from the stack host. The first prints `unhealthy` rather than
  an error when the daemon fails its own probe, and `no such container` when the
  workspace has no sidecar at all:

```sh
docker inspect --format '{{.State.Health.Status}}' coder-<wsid>-dind-sidecar
```

```sh
docker logs --tail 100 coder-<wsid>-dind-sidecar
```

```sh
docker pull docker:29.10.2-dind
```

- That probe only asks whether the daemon answers `docker version`. It says nothing
  about the workspace that used to reach it.

### `did not find docker image 'docker:29.10.2-dind'` -> plan-time failure, not runtime

- Cause: that image is not in the host's local image store, and Terraform never pulls
  it. The `docker_image` data source only inspects the store, and the devcontainer
  template reads it ungated (`templates/devcontainer/main.tf:1789-1791`); the
  workspace template gates the same lookup on `count = local.dind_enabled ? 1 : 0`
  (`templates/workspace/main.tf:1684-1687`), with the toggle defaulting to off
  (`templates/workspace/coder.tf:151-155`).
- So the workspace build fails at **plan** time, before anything is created, and it
  prints in the workspace's build log rather than anywhere inside the workspace.
- A dind tag bump is the usual trigger. It leaves the host store one tag behind, and
  the routine update path had no way to close that: `update-stack` never runs
  `scripts/bootstrap.sh` - it refreshes the router conf itself now
  (`refresh_router_conf`, `scripts/update-stack.sh:775`), but a conf refresh is
  not a bootstrap run - its host step is `setup-host.sh --repair`
  (`scripts/update-stack.sh:1076`) and its template step is `push-template.sh`
  (`scripts/update-stack.sh:1100`) - and bootstrap was the only other place that
  pulled.
- Fix (automatic): re-run the push. `push-template` resolves the refs the templates it
  is about to push pin, and pulls each one the host store lacks in its `Preflight`
  section, so a bump recovers on its own:

```sh
bazelisk run //scripts:update-stack
```

  The pull is not fatal. When it fails the push warns, naming every selected
  template whose `main.tf` pins that ref and the `docker pull` to retry, and carries
  on to the plan that then fails with the error above.
- Fix (manual): the `docker pull` above, then re-run the push.
- Fix (avoid it): turn DinD off for that workspace. That clears only the workspace
  template, whose lookup is gated on the toggle; `devcontainer` has no such toggle
  and reads the image either way.

## Terraform and the host `coder` CLI

### `lookup registry.terraform.io on 127.0.0.11:53: server misbehaving` from `push-template` -> coder cannot reach the Terraform registry

- Symptom: `bazelisk run //scripts:push-template` queues, then dies during
  "Initializing Terraform Directory". `workspace` cannot list versions for
  `coder/coder` and `kreuzwerker/docker` on `registry.terraform.io`;
  `devcontainer` cannot fetch `module "devcontainers_cli"` from
  `registry.coder.com`.

  Both lookups fail with
  `dial tcp: lookup ... on 127.0.0.11:53: server misbehaving`. Coder itself
  stays up; `bazelisk run //scripts:prod-stack -- logs coder` repeats the same Terraform
  lines.
- Cause: provisionerd runs `terraform init` inside the `coder` container.
  Docker's embedded DNS (`127.0.0.11`) forwards names it does not know to
  the host resolver.

  When that resolver is Tailscale MagicDNS only, or
  Docker/Kasm iptables has made `100.100.100.100` unreachable from a
  container, every public lookup SERVFAILs.

  The host CLI is fine; only the
  provisioner job dies.

  The lockfile reuse lines (`Reusing previous version
  from the dependency lock file`) do not skip the registry: Terraform still
  fetches the discovery document.
- Fix: `docker-compose.yml` sets `dns: [1.1.1.1, 8.8.8.8]` on the `coder`
  service (embedded DNS still answers `db` and other compose names). Both
  templates pin the same resolvers on the workspace and DinD containers so
  a later `git clone` of `github.com` does not hit the same SERVFAIL.

  Recreate
  `coder` so the new upstreams apply, then push:

```sh
bazelisk run //scripts:prod-stack -- up
bazelisk run //scripts:push-template
```

Host `git pull` still needs a public resolver beside MagicDNS when the host
itself is MagicDNS-only (heading above; `setup-host --repair` on Linux).
Existing workspaces pick up the container DNS on the next start after this
template version is active.

### `pq: value too long for type character varying(256)` from `push-template` -> editor icon data URL

- Symptom: `coder templates push` plans, then dies during "Cleaning Up" with
  `internal provisionerserver error: execute transaction: insert resource: insert
  agent app: upsert app: pq: value too long for type character varying(256)`.

  Coder logs `coder_app's id was unexpectedly empty` and then that Postgres error
  at `inserting template import job resource`.
- Cause: both templates inline `templates/common/vscode-alt.svg` as a
  `data:image/svg+xml;base64` URL on `coder_app.code_server`. Coder v2.39 stores
  `workspace_apps.icon` as `varchar(256)`. A multi-kilobyte SVG produces a data
  URL thousands of characters long, and the insert fails.

  The provisioner
  reports it at `insert agent app: upsert app`.
- Fix: the SVG is a compact ribbon whose data URL fits the column, and
  `push-template` rejects a too-large copy locally before talking to the server.
  Pull this commit onto the stack host and re-run:

```sh
bazelisk run //scripts:push-template
```

### `Error: No configuration files` from `push-template` -> runfiles symlinks in the tar

- Symptom: both templates fail during "Detecting persistent resources" with
  `Terraform initialized in an empty directory!` / `Error: No configuration files`.
  Coder logs `unpacking source archive  size_bytes=30720` (tens of KB, not the
  ~120 KB of real `.tf` / `.tftpl` contents).
- Cause: `bazelisk run` executes from the runfiles tree, where `templates/**` are
  symlinks into the execroot. A tar that stores those links unpacks in the
  provisioner as dangling paths, so Terraform sees no `.tf` files.

  The two
  `templates/common/` payloads still land (copied with `cp`, which follows
  links), which is why the archive is small rather than empty.
- Fix: `push-template` now prefers `BUILD_WORKSPACE_DIRECTORY` (the live
  checkout) and stages with `tar -h` so the archive holds regular files. Pull
  this commit onto the stack host and re-run:

```sh
bazelisk run //scripts:push-template
```

### `REPO_ROOT: unbound variable` from `push-template` -> the size guard read an ambient root

- Symptom: `bazelisk run //scripts:push-template` prints `== Preflight ==` and
  `== Variables ==`, then aborts inside `== Templates ==` with
  `push-template.sh: line 740: REPO_ROOT: unbound variable` and never prints a
  `summary:` line. Nothing was pushed.
- Cause: `startup_size_guard` looks up a payload the twin does not keep beside its
  own `main.tf` under `templates/common/`, and it did that by reading an ambient
  `REPO_ROOT`. Nothing in `scripts/` ever sets that variable: the checkout is the
  `root` the script resolved and `cd`'d into at startup.

  Under the script's own
  `set -u` the read aborts the run.

  It only fires for a template that inlines a
  canonical payload, which is why a twin carrying its own copy never showed it.
- Fix: the guard measures against the resolved `root`, and a parser it cannot open
  is now a hard stop rather than a silent "everything fits". Pull this commit onto
  the stack host and re-run:

```sh
bazelisk run //scripts:push-template
```

### `.terraform.lock.hcl is missing` -> a note, not a failure

- `bazelisk run //scripts:push-template` prints it because no lockfile is committed
  under `templates/`, and Coder pushes the directory without one.
- Pin provider versions locally only if you want to, per template directory. The push
  goes ahead either way, and `workspace` and `devcontainer` are the two names:

```sh
terraform -chdir=templates/<name> init -backend=false
```

### `unexpected non-JSON response "text/html; charset=utf-8"` -> Authelia answered the CLI

The usual wrapper is `Failed to check server "https://..." for first user, is the URL
correct and is coder accessible from your browser?`

- Cause: the CLI is talking to a public subdomain, and Authelia answers its API calls
  with the sign-in page.
- This is not a broken credential. It happens with a valid token too, because Authelia
  gates every route.
- Fix: point the CLI at the container's loopback listener, `http://127.0.0.1:3000`,
  which nothing can gate. See "Coder workspace templates" in README.md.
- `CODER_ACCESS_URL` itself stays the public name: browsers need it, and only CLI
  traffic should not use it.

### `installed terraform version newer than expected` -> harmless

- Cause: an upstream pin. The Coder image ships its own provisioner binary at
  `/usr/local/bin/terraform` (1.15.5 in `coder:v2.36.6`) and Coder caps the version it
  was tested against.
- `coder server` logs it; the host `coder` CLI does not.
- Builds still succeed, so verify with a workspace build before acting on it. Nothing
  in this repo's compose file sets the provisioner's Terraform.

## Editor, credentials, the clone

### `Unexpanded count argument on block "coder_app.github_app_install"` -> apps were gated on start_count

Cause: `coder/preview` warns when a `coder_app` `count` is not expanded at
workspace-create preview. `start_count` is that value.

The default is then
assumed to be 1.

The only `coder_app` carrying a `count` today is
`coder_app.github_app_install`, and it counts on `github_auth_id`, which the
preview does expand.

Fix: `coder_app` resources are not gated on `start_count` (scripts, metadata
and the container still are). Push the templates; new creates stop showing the
warning. Existing workspaces pick it up on the next update to the new template
version.

```sh
bazelisk run //scripts:push-template
```

### `bash: -c: line 32: syntax error near unexpected token '('` after "Running code-server in the background" -> HCL `$$((` in the editor wait loop

Cause: Coder runs every `coder_script` as `bash -c`. HCL heredocs in `main.tf` only
escape `$${name}` to `${name}`; `$$((` is two literal dollars. The editor wait loop
then becomes `waited=<pid>((waited + 1))`, which is the syntax error. The echo
before the loop still prints.

`already cloned, skipping` on the next line is the
concurrent clone stage, not the failure.

Fix: the increment is `waited=$((waited + 1))` (one dollar). Push the templates and
restart so the editor script relaunches.

```sh
bazelisk run //scripts:push-template
coder restart <workspace>
```

### A template push stops in "Detecting persistent resources" with `vars map does not contain key` -> a body used the one-dollar brace form for a shell variable

Cause: `templatefile()` reads a single-dollar brace reference anywhere in a
`coder_script` body as an interpolation - inside a shell comment or a `for` loop
as readily as in a command - and the plan then asks the caller's map for a key
`main.tf` never declares. Both twins fail at once, because both render the same
body from `templates/common/`:

```text
Error: Invalid function argument
  on main.tf line 753, in resource "coder_script" "stack_fleet":
Invalid value for "vars" parameter: vars map does not contain key
"evo_t1_root", referenced at ./stack-fleet.sh.tftpl:32,14-25.
```

The message names the body and the position, which is the whole diagnosis: line
32 there is `if [ -L "${evo_t1_root}" ]; then`, a shell loop variable.

Fix: write the shell variable through the double-dollar escape, which renders
back to the literal `${name}` in the emitted script. The unbraced form (`$name`)
needs no escape. The gate that refuses the one-dollar form is
`//tests:bats_tftpl_interpolation_test`; name the offending body and line with:

```sh
python3 scripts/lib/tftpl_interpolation.py templates --strict
```

### VS Code Web opens `/home/coder` instead of the cloned repository -> last workspace won

Cause: path-based Coder apps drop the `?folder=` query before the browser sees
it, and code-server restores the last opened workspace (often `/home/coder`).
The clone itself is fine (`already cloned, skipping` is not a failure).

Fix: the inlined fork starts code-server with `--ignore-last-opened` and the
clone folder as a positional argument (`/home/coder/workspace/<repo>` on the
`workspace` template). Push the templates and restart so the editor process
relaunches.

```sh
bazelisk run //scripts:push-template
coder restart <workspace>
```

### Browser editor (code-server) stays unhealthy -> check these three, in order

- Check 1: the code-server install script's log is green in the workspace's Scripts/Log
  tab.
- Check 2: this answers from inside the workspace:

```sh
curl -fsS localhost:13337/healthz
```

- Check 3: the browser is on `https://` with a trusted cert. Plain `http://` is an
  insecure context, which is what breaks `crypto.randomUUID()`; see "Public subdomains
  (optional)" in README.md.

On `devcontainer`:

- The dev container must build first, and that needs `.devcontainer/devcontainer.json`
  in the cloned repository.
- A repo that ships none wants the **Plain clone** preset, or the dev-container toggle
  set to **No** at create time. Either one runs code-server on the plain workspace
  container and opens the clone there.
- `bazelisk run //scripts:new-workspace` decides that for you, per repo:

```sh
bazelisk run //scripts:new-workspace -- <git-url>
```

### A copy from an app inside a tmux pane never reaches the laptop clipboard in VS Code Web -> the browser build drops OSC 52

Cause: an app inside the pane - vim's `+` register, anything that emits OSC 52 -
pushes its copy out through the pane, `set-clipboard on` forwards it, and
code-server's terminal hands the escape to nobody. `allow-passthrough` is no part of
that route, whichever way it is set: the seed ships it on now, and the escape arrived
in the measurement that predates that decision - on the shipped tmux 3.4 with a
read-only client attached, OSC 52 reached that client with `allow-passthrough off`
and reached nowhere with `set-clipboard off`.

There is no setting for it: no OSC 52 key was registered in the 4.145.0 build
that was inspected, and that reading has not been repeated on the 4.151.0 the
templates pin now - treat it as a 4.145.0 measurement, not as a claim about the
current build. Upstream
[microsoft/vscode#318254](https://github.com/microsoft/vscode/issues/318254) is
open with two unmerged fixes.

Over ssh from Ghostty, kitty, WezTerm or iTerm2 the
same copy lands, which puts the drop in the browser and not in tmux.

```sh
tmux show-options -g mouse           # off: the client keeps the click, so a drag is yours
tmux show-options -g set-clipboard   # on: the tmux end of the pane app's OSC 52 route
tmux show-options -gw allow-passthrough # on: what the seed ships, so a wrapped pane sequence leaves the server
tmux show-options -w  allow-passthrough # this window's own value: Prefix p gives one window off
```

The symptom `allow-passthrough` does own is a TUI that starts painting garbage or
flickering after a while: with it on, a visible pane ships its raw DCS-wrapped
sequences straight out to the terminal, unrendered and unbudgeted, so whatever the
pane's program emits lands in the stream every repaint is painted from. The seed
ships it on - that is what carries Grok's own OSC 11 theme query and its OSC 7501
program-status report out through tmux - so this is the symptom `Prefix p` exists
for. Press it in the window that runs the app to drop those sequences there alone,
and read it back with the command above. Neither value changes the symptom this entry
answers.

When the flicker is not passthrough, read the counter tmux keeps for it. Upstream
[`tty.c` at 3.4](https://github.com/tmux/tmux/blob/3.4/tty.c#L210-L247) drops the
bytes it has queued for a client as soon as that client's own fd cannot drain about
eight screens of them (`tty_block_maybe`, `TTY_BLOCK_START = 1 + sx*sy*8`), and when
the queue later falls back below the stop threshold the same file forces a whole
screen redraw. Output is cut mid-escape-sequence, then repainted: a screen that
stalls, jumps and flashes. Nothing in tmux says so out loud - the only reaction in
that code path is a `log_debug` - and `#{client_discarded}` is the byte count of
what it threw away:

```sh
tmux list-clients -F '#{client_tty} #{session_name} written=#{client_written} discarded=#{client_discarded}'
```

A client that keeps up sits at `discarded=0` forever; this workspace's own long-lived
TUI client measured `written=240312137 discarded=51272122`, which is the flicker
counted. The thresholds are compile-time macros computed from the client's geometry,
so no tmux option raises them - the levers are the ones the seed already takes, each
one a smaller stream per client: `mouse off`, `status-interval 60`, `set-titles off`,
`allow-passthrough` off in that window (`Prefix p`, since the seed ships it on), one
pane per visible terminal. A client already deep in the
cycle does not recover from the inside: close that tab and open another, and the new
client starts at zero.

Fix: there is nothing to turn on in tmux.

- Copy the text the way the rest of the tab
does - a plain drag is the client's own highlight, because tmux asks for no mouse
reporting (measured on the shipped tmux 3.4: an attach with `mouse on` writes
`ESC[?1000h`, `ESC[?1002h` and `ESC[?1006h` to the client, one with it off writes
none)
- the settings seed's `terminal.integrated.copyOnSelection: true` puts
that highlight on the machine clipboard with no chord (the headless harness
recorded `navigator.clipboard.writeText` firing on a client selection, before
this switch - that pass ran on 4.145.0 and has not been repeated on the 4.151.0
the templates pin now).

Right-click pastes
it back (`terminal.integrated.rightClickBehavior: "copyPaste"` pastes when nothing
is selected) and middle-click pastes it too (`middleClickBehavior` pinned to
`"paste"`.

tmux keeps no buffer of its own, so `Prefix-]` is unbound and there is
no `tmux show-buffer` to read: the machine clipboard is the only clipboard here.

`Prefix m` is the wheel switch, not a copy route: one press hands the wheel to tmux
for a long scroll, the next hands it back.

Paste is `Ctrl+Shift+V` or right-click in
a bash terminal and a tmux pane alike, and `Ctrl+V` is not a paste on a secure
origin (the pane gets the `\x16` byte).

Both directions, and what a pane app may
still do over ssh, are in
[Copy and paste between a tmux pane and the machine you type on](grok-build-and-agents.md#copy-and-paste-between-a-tmux-pane-and-the-machine-you-type-on).

- Output already scrolled off the screen: `Prefix-[` is a viewer, not a copier -
  walk up with `k`, `PPage` or `Ctrl-u` until the line is painted on the screen,
  select it with a client drag, then `q`. A selection made *inside* copy-mode is
  inert: every copy binding in `copy-mode-vi` is unbound, so nothing ends it.
- Copy and paste both dead, in both directions, a drag included: read the next
  entry. This one is a pane-app-only symptom, and a broken origin breaks the
  editor's own chords too.
- `history-limit` reads 100000 but a pane still forgets old output: tmux applies
  the option when the pane is created, so that pane keeps the limit it was born
  with. Open a new pane, or restart the server with `tmux kill-server`.

### Copy and paste both do nothing in VS Code Web -> the page is not a secure context

Cause: the browser exposes `navigator.clipboard` to a secure context only, and
Coder's LAN door is plain HTTP by default (`CODER_ACCESS_URL` is the LAN
address).

Opened that way the editor has no clipboard API to call, so
right-click paste stops with VS Code's own toast - "This browser doesn't support
the clipboard.readText API needed to trigger a paste, try Ctrl+V instead." - and
`Ctrl+Shift+V` only works at all through the browser's native paste event.

A Clipboard site permission that was once denied does the same damage on an https
origin, and there VS Code answers `NotAllowedError: Read permission denied`.

```js
// In the editor tab's own devtools console:
window.isSecureContext            // false: the browser withheld the clipboard API
typeof navigator.clipboard        // "undefined" on http, "object" on https
```

Fix: open the editor on the TLS public name (the `coder-<host>.<domain>` door
Traefik holds a real certificate for) rather than `http://<LAN-address>`, and
give the site Clipboard permission - Chrome: the lock icon in the address bar,
Site settings, Clipboard, Allow.

The templates are not the variable here: both
doors serve the same payload, so a workspace that pastes on one URL and does not
on the other is an origin problem.

What still works on plain HTTP: copy with a
drag - the selection is the client's own, since tmux asks for no mouse reporting,
and `copyOnSelection`'s `document.execCommand('copy')` fallback really lands - and
paste with `Ctrl+V`, the browser's own paste event - which is exactly what VS Code's
toast tells you to do.

### VS Code Web tab in Chrome creeps to gigabytes, or freezes now and then -> every tab was another mirror of one pane

Cause: each client attached to a tmux session is a full xterm.js in its own
Chrome tab re-parsing the same stream, each holding a line-slot array sized
from `terminal.integrated.scrollback`, and each taking its own copy of the
rendered stream out of the server - 16 mirrors of one pane pulled 78.7 MB
through an 8 s window in which a single mirror pulled 4.9 MB.

The server
renders the pane once, so a mirror is paid for in the tab rather than in server
CPU: those same 16 moved the server only from 420 ms to 630 ms.

A client
activating or resizing repaints the window's other clients as well.

#### The clients that are no longer being read

All of that applies to a client actually being read.

Measured on this
workspace, 7 of 9 attached clients received 0 bytes over a 4 s window in which
the pane produced 12858, because code-server's pty host keeps the pty open
after the browser side of the tab goes away and nothing drains it any more;
tmux stops feeding a client it cannot write to, which is why 15 such clients
against the same flooding pane took the server only from 450 ms to 730 ms.

What
a ghost really costs is the reuse decision. It holds `session_attached` at 1,
and that is the number the attach helper reads, so the folder pays a whole new
session - another pane, another xterm.js, another history - for every later
tab.

Count the clients against the panes, and count what each one is taking in:

```sh
tmux list-clients
tmux list-sessions -F '#{session_name} attached=#{session_attached}'
# twice, a few seconds apart, while a pane is producing output: a client whose
# written count never moves has stopped being a viewer
tmux list-clients -F '#{client_activity} #{client_written} #{client_tty} #{session_name}'
```

More clients than you have visible terminals means the tabs are mirrors, and a
client whose `#{client_written}` stands still while its pane is busy is a tab
whose browser side is already gone.

#### The fix: one pane per visible terminal

Fix: the seed keeps one pane per visible terminal, and both launchers sweep their own
sessions for a client that has reported no activity past a 6 h grace before they read
`session_attached` - `EVO_TMUX_STALE_AFTER` (seconds) moves the
number. tmux 3.4 only lets you detach by the client's tty path
(`detach-client -t /dev/pts/N`): it refuses a pid with `can't find client` and
has no `kill-client`.

`vscode-terminal-tmux`
reattaches a folder's session only while nothing is attached to it, and opens a
numbered sibling (`vscode-<folder>-<hash>-2`, `-3`, ...) beside live ones, so an
extra tab is a new pane rather than a mirror. Every session target in that
helper carries tmux's `=` exact-match prefix, because a bare name is also
answered by any session starting with it - once `foo` is closed, `foo-2` would
otherwise answer for it and put a second client on a live pane.

And when tmux
3.4 does take a session down under a tab that is reopening it, the helper raises
a fresh one rather than letting the tab exit with it.

The settings seed drops
`terminal.integrated.scrollback` to 2000 - the browser keeps a short viewport
and tmux's `history-limit 100000` behind `Prefix-[` holds the deep history - and
turns `cursorBlinking` off, and `templates/common/tmux.conf` sets
`set -s escape-time 10` and `set -g focus-events on`.

The first is the freeze:
- 3.4 holds back any Escape it reads for 500 ms to decide whether a sequence
follows, so Alt and the arrow keys feel like dropped input and a focus-in can
wait that long - twice, with `set-timing` - before tmux repaints.
- Upstream cut the default to 10 ms in 3.5, and 0 - the value vim guides suggest - is the
one to avoid: measured on this build, a throttled tab that delivers Esc and the next
character more than 10 ms apart loses its Alt chords, and 0 makes that far
likelier.

`focus-events` is what gives tmux a focused client to work with at
all. `aggressive-resize` stays at its default on purpose: its own entry in
`options-table.c` scopes it to the `smallest` and `manual` `window-size` modes,
the shipped default is `latest`, and tmux(1) calls it "poor for interactive
programs such as shells".

Both files reseed on the next start only while they
still carry the stack marker, so delete either one you edited by hand.

#### Before debugging a setting that will not take

Before
debugging a setting that will not take: tmux reads `~/.tmux.conf` and then
`$XDG_CONFIG_HOME/tmux/tmux.conf` and `~/.config/tmux/tmux.conf`, last file read
wins, so either of those quietly outranks everything the seed writes.
`focus-events` is read when a client attaches, so the tabs need to be gone for
it to land: close them all after the restart and reopen one per pane.

```sh
bazelisk run //scripts:push-template
coder restart <workspace>
```

- If a tab keeps dying on you and you want to know whether the pane's shell
  exited or tmux took the session down under the tab, run `tmux set -w
  remain-on-exit on` in it first: the pane then stays on screen with its exit
  status in `#{pane_dead_status}` instead of vanishing, which is what the
  [tmux FAQ](https://github.com/tmux/tmux/wiki/FAQ) recommends for exactly this
  question. Turn it back off afterwards - a dead pane is not yours to keep.

- Residual: a tab you hide rather than close keeps its xterm instance alive and
  still buffers whatever the pane prints, and nothing in the stack caps that.
  Neither does tmux: 3.4 has no per-client output limit, and an ordinary
  attached client that stops draining its pty is never dropped (measured here:
  one stayed attached past 15 minutes while the server kept serving commands).

  - The only "too far behind" disconnect is in control mode, behind a hardcoded
  300 s age in `control.c`, which a VS Code tab never uses.

  - [microsoft/vscode#327437](https://github.com/microsoft/vscode/issues/327437)
  is open (a heap snapshot showed ~38 live terminals holding ~80 MB of a 484 MB
  renderer heap) and
  [coder/code-server#6413](https://github.com/coder/code-server/discussions/6413)
  reports browser-tab RAM reaching several GB with a continuous-output terminal
  left running after the tab is closed; neither has a maintainer mitigation.

  - Closing the tab is the mitigation, and the numbered sessions are what make the
  live set match the tabs you can see.

### GitHub token expired, or the workspace has no GitHub account -> GitHub reauth

- What you see: `git push` answers `remote: Invalid username or token. Password
  authentication is not supported for Git operations.`, or `gh auth status` calls the
  token invalid. An expired token and a never-connected account read the same from that
  message, so ask which one you have before you touch either.

```sh
bazelisk run //scripts:github-auth -- check [repo-url]
```

#### Read the verdict

- What its answers mean here:

  - `REJECTED` beside `env token (GITHUB_TOKEN/GH_TOKEN)` is an
  expired mint (401 refuses the credential itself, which is what an hour-old injected
  copy is)
  - `NO GitHub credential in the chain slot` means nothing is connected and
  nothing can be minted
  - `PUSH-READY` means the credential is fine and you want
  [the push-denied entry](#private-repo-clone-or-push-denied-while-a-credential-is-present---the-grant-not-the-format)
  instead.
- The one command, whichever of the two it was:

```sh
bazelisk run //scripts:github-auth -- fix [repo-url]
```

  Inside a workspace it repairs that workspace; on the stack host `fix <container>
  [repo-url]` names the one workspace it repairs, and a host run with no container is
  refused for exactly that reason.

  It mints a live token through Coder external-auth (the
  injected pair is never trusted, because it is the frozen copy that expired), writes the
  gh auth store, points git's `github.com` and `gist.github.com` credential helper at that
  store through a form that clears the env pair first, then re-runs the write probe and
  prints the verdict again, so it proves itself.

  It is idempotent and it never prints a
  token.

#### When a human owes the three clicks

- When nothing can be minted AND the store is empty its line begins `HANDOFF` and names
  the three clicks below. That line is the boundary: no command run in that workspace can
  do them.

#### Connect the account, then restart

- On the workspace page, click **GitHub reauth**. Coder opens `/external-auth/<id>`
  (device flow for the injected App, OAuth for a custom app in `coder.env`). If the
  page says you are already authenticated, click **Reauthenticate**.
- If that page says "You must install the GitHub App to clone private repositories"
  and lists no accounts, the device-flow login already succeeded. Click **Install
  GitHub App** on the workspace (or open
  [github.com/apps/coder/installations/new](https://github.com/apps/coder/installations/new)),
  grant the private repos, then restart.

  Coder's injected provider omits
  `AppInstallURL`, so the warning on `/external-auth/github` is unlinked plaintext.
- Restart the workspace afterwards so `GH_TOKEN` and the gh auth store match the new
  grant. `fix` makes git push work without the restart; the injected pair itself only
  changes when the workspace restarts or `gh_token_refresh` next runs.
- Existing workspaces pick up the buttons after `bazelisk run //scripts:push-template`
  and a workspace update to the new template version.
- How the credential is assembled, and what every slot in that report is, is one page:
  [GitHub credentials for a workspace](coder-templates.md#github-credentials-for-a-workspace).

### gh_token_refresh says gh would not store the minted token

- What you see, in that `coder_script`'s log, is its own two lines:

```text
gh would not store the minted GitHub token.
next: inside the workspace run: GH_TOKEN= GITHUB_TOKEN= gh auth status
```

#### Why the store stays empty

- Cause: the refresh script inherits `GH_TOKEN`/`GITHUB_TOKEN` from the agent, and
  `gh auth login --with-token` refuses stdin while those names are set (`The value of the
  GH_TOKEN environment variable is being used for authentication`).

  Current templates
  unset the pair, log out, then log in with `--git-protocol https`, and print gh's
  stderr (token redacted) if that still fails - which is the line above.
- The one command does the same three steps and then proves them:

```sh
bazelisk run //scripts:github-auth -- fix [repo-url]
```

#### Prove the store

- Then read the store with the pair cleared, because `gh auth status` on its own reports
  the env pair rather than what is stored:

```sh
env -u GH_TOKEN -u GITHUB_TOKEN gh auth status
```

- What each answer means:

  - A store that now holds a token means git is repaired and the
  refresh script keeps it fresh (start, then every 20 minutes).
  - `gh refused the token, so the
  store is unchanged` means the credential is revoked or the account disconnected, so run
  `check` to see what github.com says about it, then take the clicks from
  [the reauth entry](#github-token-expired-or-the-workspace-has-no-github-account---github-reauth).
  - `cannot install the credential helper - gh is not installed` is
  [the gh-not-installed entry](#gh-command-not-found-inside-a-workspace---the-helper-needs-gh).
- `HANDOFF` means there is no credential anywhere in reach: click **GitHub reauth**,
  finish device-code login, install the Coder GitHub App if the reauth page says to, and
  restart.

  Those clicks are in
  [the reauth entry](#github-token-expired-or-the-workspace-has-no-github-account---github-reauth),
  and the script's own note on a workspace with no connected account points at the same
  two buttons.

### Private-repo clone or push denied while a credential is present -> the grant, not the format

- What you see is one of:

  - `remote: Invalid username or token. Password authentication is
  not supported for Git operations.`
  - `remote: Repository not found.`
  - `fatal:
  Authentication failed for 'https://github.com/...'`
  - `fatal: could not read Username
  for 'https://github.com'`

  None of them names the token or its age, and the first is
  what a refused token plus a silent askpass looks like, not anything to do with
  passwords.
- The one command, run where the push was attempted, naming the repository:

```sh
bazelisk run //scripts:github-auth -- check [container] [repo-url] [--source=<slot>]
```

  It does not ask "is there a credential" and it does not trust the environment: it runs
  git's own configured helper the way git runs it, takes the password that would go on the
  wire, and probes THAT credential against the endpoint `git push` negotiates through -
  one GET of `<repo>.git/info/refs?service=git-receive-pack`.

  A read-only credential
  prints REFUSED-GRANT, never a pass; a healthy-but-shadowed one prints `push would FAIL`,
  never `ok`. Inside a workspace (or the contributor devcontainer) it runs SELF mode with
  no docker and prints one `self:` line per credential; on the stack host it enumerates
  the labeled workspace containers, or probes a named container alone.

  Flags may go before
  or after the positionals, and a path below `owner/repo` is refused rather than probed.
- The repair is also one command, and every `push would FAIL` line names it:

```sh
bazelisk run //scripts:github-auth -- fix [container] [repo-url]
```

#### Read the report by its last line

- Read the report by its last line, then by these. `git would send this credential
  (source: <slots>)` is the credential a real push uses, in git's consult order; the same
  token held by several slots is named once, as one credential with several names.

  A plain
  `credential present (source: <slots>)` is a credential that exists and that git never
  reaches.

#### The most misread line

- `[shadowed: the credential above outranks this slot, ...]` is the most misread line in
  the report: the credential under it is healthy and git will not use it while the env
  pair stands.

  `env -u GH_TOKEN -u GITHUB_TOKEN <command>` makes git or gh use that slot
  for one command; `fix` makes it permanent for git. See
  [the Bad credentials entry](#gh-answers-bad-credentials---the-stale-env-pair-not-the-store).
- `NO GitHub credential in the <slot> slot (git will prompt and be refused)` means there
  is nothing to send, so the account comes first:
  [the reauth entry](#github-token-expired-or-the-workspace-has-no-github-account---github-reauth).

#### Why a silent askpass turns this into a password error

- The note line, `note: GIT_ASKPASS is set but answers no credential, which is what turns
  a refused token into "Password authentication is not supported for Git operations."; a
  working credential helper makes it moot`, is the second half of the story.

  The agent env
  exports `GIT_ASKPASS` pointing at the `coder` binary the agent staged under
  `/tmp/coder.<rand>/`, and in a measured workspace that binary answered every prompt, and
  `coder gitaskpass` itself, with `unrecognized subcommand` and no output, so git got no
  answer at all and fell through to prompting.

  Clearing `GH_TOKEN`/`GITHUB_TOKEN` helps
  only while the helper answers; with a silent helper it changes nothing.
- `push would WORK (the credential git consults writes <repo>)` and `push would FAIL` are
  the lines to gate on, keyed to the credential git would really send; `check` exits
  non-zero on FAIL so a script or an agent can refuse to push on it.

#### The verdicts, and what each one costs you

- `PUSH-READY` (200 advertising refs): a push would negotiate. If the push still fails,
  the credential is not the failing thing.
- `REFUSED-GRANT` (403): that credential authenticates and every write to the repo is
  denied, which is the push 403.
- `NOT VISIBLE` (404): a private repo hidden from it answers 404, and so does an absent
  one; clone and push would both fail.
- `REJECTED` (401): github.com refused the credential itself, as it refuses an expired or
  revoked token - the fate of the injected pair about an hour after start. `fix` re-mints.
- `no useful answer`: github.com gave nothing useful (offline? probe again). A 200 that
  does not advertise refs is this verdict too: a push is not proven.

#### Which slot you probed

- `--source=chain` (the default) probes every credential that could answer for that
  repository; `--source=env`, `--source=gh` or `--source=mint` answers one slot and says
  beside the answer that git and gh consult the env pair first.

#### Reads prove nothing

- Reads prove nothing about push, so nothing here asks a read question: a public repo
  answers a read for any authenticated caller, so a credential that READS a repo can still
  be refused every WRITE to it. Go to the GitHub side only after the report says
  REFUSED-GRANT or NOT VISIBLE.
- The grant behind the credential - the GitHub App installation that the External Auth
  provider (id `github` by default) minted its token from - has to include the repository
  the workspace clones or pushes: GitHub -> Settings -> Applications -> `<app>` ->
  **Configure** -> Repository access.
- An empty [github.com/settings/apps](https://github.com/settings/apps) page is the usual
  surprise here: it means no App is installed under your account, so there is no
  **Configure** link to click and nothing to grant, while the provider itself stays
  configured and keeps minting tokens that authenticate.

  Install Coder's App from the
  workspace **Install GitHub App** button, or at
  [github.com/apps/coder/installations/new](https://github.com/apps/coder/installations/new),
  grant the repo, then restart. A private repository is never visible to a credential
  that was never granted it.
- Then check the URL scheme, which no probe can fix: that credential covers
  `https://github.com/...` remotes only, so a `git@github.com:` or `ssh://` URL gets
  neither helper nor askpass token and needs an SSH key you placed yourself, which this
  stack provisions nowhere.
- Then check **how** the credential is sent, because the two GitHub endpoints disagree
  about the scheme. `api.github.com` and `gh` accept `Authorization: Bearer <token>`. The
  git data endpoint refuses it: one token answered `/user` with `200` and
  `<repo>.git/info/refs?service=git-receive-pack` with `401` plus
  `remote: invalid credentials` while the token rode a bearer header. git has to send it
  as **Basic** auth with the token as the password.

  The username text is not checked
  (measured on Coder v2.36.6: `toxicoder`, `x-access-token`, `somebody-else` and `octocat`
  each returned `200`), but an empty username or an empty password is refused, and the
  empty password is what produces the misleading `Invalid username or token. Password
  authentication is not supported for Git operations.`
- Do not hand-roll a credential helper. Both shortcuts people reach for - an askpass
  script of their own, a hand-written `credential.helper` line - are wrong the same way:
  they fight the credential-helper precedence that `fix` repairs, and they put a live
  token where `ps` could read it, while the line that names the real cause was one
  `check` away.

  `fix` is idempotent, keeps every token off
  argv and out of any file it creates, and repairs the helper plus the store it reads.

#### Install your own credential, if the report earned it

- Your own credential stays gated on the report: install one only after `check` has
  answered `REFUSED-GRANT`, `NOT VISIBLE` or `REJECTED`. No verdict short of those
  justifies a pasted token, and the repo rule is that a workspace's GitHub credential
  comes from the External Auth provider alone. From the stack host (it drives `docker
  exec`, so it has no SELF path), on stdin:

```sh
bazelisk run //scripts:github-auth -- auth <container> - < PAT
```

  It installs that credential into that one workspace's gh auth store and then
  re-installs the env-proof helper that `gh auth setup-git` would otherwise leave behind,
  since that helper goes straight back to echoing a stale env pair over the token just
  pasted.

  A PAT is never typed as an argument: argv is readable through `ps` and the
  token lands in shell history. Pipe it in (`echo "$TOKEN" | bazelisk run
  //scripts:github-auth -- auth <container> -`) or run `auth <container>` alone and
  answer the hidden prompt. In the line above, `-` is the only argument after the
  container and `< PAT` is a shell redirect, not an argument.

  It REPLACES the per-start
  minted credential for that workspace, and while the account stays connected the next
  `gh_token_refresh` run rewrites the store, so treat a pasted PAT as a stand-in and
  rotate or remove it in GitHub -> Applications when the work ends.
- Full usage, verdict kinds and both argument orders:
  `bazelisk run //scripts:github-auth -- -h`.

### `gh` answers `Bad credentials` -> the stale env pair, not the store

- What you see, inside a workspace: `gh api /user`, `gh pr create` or `gh repo view`
  answers `Bad credentials` (HTTP 401) while the same command on the stack host works, and
  `gh auth status` still insists you are logged in. This is the most frequent GitHub
  failure here.
- Cause: Coder injects `GH_TOKEN`/`GITHUB_TOKEN` into the agent environment when the
  workspace starts.

  That GitHub App user-to-server token expires about an hour later and
  the injected copy is never refreshed for the life of the workspace. `gh` consults that
  pair before it reads its own auth store, so it sends the dead token while the store
  beside it, re-minted by the `gh_token_refresh` coder_script, is healthy and unreachable.
- The answer for every `gh` call, for as long as that workspace lives:

```sh
env -u GH_TOKEN -u GITHUB_TOKEN gh <args>
```

  No process can rewrite another process's environment, so the stale pair stays in the
  environment until the workspace restarts; the prefix is the permanent form, not a
  workaround you graduate from.
- `git` needs no prefix once `fix` has run, because the helper it installs clears the pair
  itself:

```sh
bazelisk run //scripts:github-auth -- fix [repo-url]
```

- You read the right line when `check` marks the healthy stored credential
  `[shadowed: ...]`: that label is this entry. If the credential `check` says `git would
  send` is the env token and it answers `REJECTED`, `fix` is the repair; if it answers
  `REFUSED-GRANT`, it is a grant and the clicks are in
  [the push-denied entry](#private-repo-clone-or-push-denied-while-a-credential-is-present---the-grant-not-the-format).

### `gh: command not found` inside a workspace -> the helper needs gh

- What you see is `gh: command not found`, or `fix` refusing with `cannot install the
  credential helper - gh is not installed in this environment; install gh (apt install gh,
  or the pinned copy the golden image ships) and run this again`. `check` reports the same
  hole honestly: with no gh there is no `gh stored login` slot to read, and a chain with
  nothing else in it prints `NO GitHub credential`.
- Why it blocks the repair rather than just the CLI: the helper `fix` installs is
  `gh auth git-credential` wrapped in `env -u GH_TOKEN -u GITHUB_TOKEN ...`, and the
  credential it points git at is the gh auth store. With no `gh` binary there is no
  env-proof helper to install and no store to write, so `fix` refuses and says so instead
  of leaving a half-repaired `~/.gitconfig` behind.
- Install gh, then run `fix` again. The golden image ships a pinned copy (`gh 2.108.0`,
  from the release tarball, at `/usr/local/bin/gh`); apt's `gh` is 2.45 and predates
  subcommands the agent experience uses, so the durable fix is the image, not the distro
  package.

  Rebuild the image, then rebuild the workspace: the image is fixed at create
  time.

```sh
bazelisk run //scripts:build-dev-image
```

- Whether you are looking at a missing tool or a missing credential, `check` is what tells
  them apart: a missing binary shows up as a slot that cannot answer, a missing grant
  shows up as `REFUSED-GRANT`.

## Secrets vault (Infisical)

None of this appears on a stack that never adopted the vault: every line below needs
`INFISICAL_ENABLED` truthy in `.env`, and a verb that needs the vault answers `note:
<verb> refused: INFISICAL_ENABLED is off. Set INFISICAL_ENABLED=true in .env to adopt the
vault, then re-run.` (`scripts/infisical.sh:230`). The flag, the twelve managed keys, the
three containers and the operator CLI are
[operate/secrets.md](operate/secrets.md); what is here is the text you actually see when
something in that path does not answer.

### `the env file was not refreshed from Infisical` -> the vault did not answer the bring-up refresh

- What you see is one warning between `-> vault: refreshing the env file from Infisical`
  and `-> compose up`, printed by `scripts/dev-stack.sh:681` and its prod twin
  `scripts/prod-stack.sh:657` (`${vault_env}` there is the env file that project reads, so
  the checkout's `.env` on a default run):

```text
warning: the env file was not refreshed from Infisical; <checkout>/.env keeps the credentials it already has - retry with bazelisk run //scripts:infisical -- pull
```

#### Why the refresh is best-effort

- Cause: that refresh is best-effort on purpose. With the flag on, `up` pulls the managed
  keys into the very file compose is about to interpolate
  (`scripts/dev-stack.sh:677-683`), and a vault that cannot be reached must not hold the
  stack down - so a failed pull costs one warning and the bring-up continues on the
  credentials the file already held.

  The reason sits directly above it
  (`scripts/lib/infisical.sh:984-992`):

  - `error: the Infisical export failed; <file> is
  untouched` when the CLI could not reach the vault
  - `warning: the Infisical export
  produced an empty file; <file> is untouched` when it answered with nothing
  - `note: the pull was refused before it ran; <file> keeps the values it has`
  when a required key is still empty.
- Nothing is broken yet and nothing repairs itself by waiting: the stack is up, on values
  the vault may no longer hold. Ask the vault and the inventory first - `check` is a
  diagnostic and always exits `0`:

```sh
bazelisk run //scripts:infisical -- check
```

- Each answer is one line:

  - `note: <KEY> is empty; set it in <file> before this verb can
  reach the vault` per key that is not filled (`scripts/infisical.sh:215`)
  - `note: no Infisical CLI installed; run: bazelisk run //scripts:infisical -- install-cli`
  when the binary is what is missing (`scripts/infisical.sh:346`)
  - `warning: the
  machine identity could not exchange a token; check the client id and secret, and that
  the vault answers` when the vault is there but will not authenticate the identity
  (`scripts/infisical.sh:361`)

  Then retry the pull and bring the stack up again, because
  compose reads the file only when it recreates a container
  (`scripts/infisical.sh:527`):

```sh
bazelisk run //scripts:infisical -- pull
bazelisk run //scripts:prod-stack -- up
```

### `infisical: vault not configured for this stack` -> the boot fetch ran with an empty name on the agent environment

- The line is in the workspace start log, in the script Coder labels **Fetch stack secrets
  from Infisical** (`templates/workspace/main.tf:723`, same body in the devcontainer twin
  at `templates/devcontainer/main.tf:774`):

```text
infisical: vault not configured for this stack. These six names arrive on the coder_agent environment - INFISICAL_DOMAIN, INFISICAL_PROJECT_ID, INFISICAL_MACHINE_IDENTITY_ID, INFISICAL_ENVIRONMENT, INFISICAL_UNIVERSAL_AUTH_CLIENT_ID and INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET - and the push composes INFISICAL_DOMAIN itself, from INFISICAL_PORT, so the name missing here is one of the other five: each is read from the key of the same spelling in the stack host's .env, and one that is empty or still spells change-me is skipped rather than sent: set it there and re-run bazelisk run //scripts:push-template.
```

#### Why the name never arrived

- Cause: the body's first gate, `templates/common/infisical-secrets.sh.tftpl:14-20` - any
  one of those six empty on the agent environment prints this and exits `0`, so the
  workspace boots with no vault secrets and nothing else complains.

  The resource exists at
  all only while `infisical_enabled` is true (`templates/workspace/main.tf:721`), so this
  is not the flag being off; it is one value that never arrived.

  The push forwards each of
  the five read-side values only when `.env` carries something real - `env_get_forwardable` drops an
  empty value and one still spelling `change-me*` (`scripts/push-template.sh:198-205`, the five
  forwards at `:696-730`) - and the template variable then keeps its own empty default
  (`templates/workspace/coder.tf:223-227`), which hands the boot body a key that is
  present and empty.

#### Fill the five read-side keys

- Fix it on the stack host: fill the five read-side keys (`INFISICAL_PROJECT_ID`,
  `INFISICAL_MACHINE_IDENTITY_ID`, `INFISICAL_ENVIRONMENT`,
  `INFISICAL_UNIVERSAL_AUTH_CLIENT_ID`, `INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET`) in
  `.env`. The sixth name, `INFISICAL_DOMAIN`, is the one the push composes, so it is
  empty only when the flag itself is off; `INFISICAL_URL` is the host CLI's own origin
  and reaches no workspace. Then read back what still counts as empty and push the
  template again:

```sh
bazelisk run //scripts:infisical -- check
bazelisk run //scripts:push-template
```

- Then restart the workspace. The six are agent environment values Coder renders per start
  (`templates/workspace/main.tf:549`, `:639-653`) and the body is `run_on_start` (`:837-842`),
  so a running workspace keeps the empty set until it starts again.

#### What the push log does not prove

- The push prints only the key each value came from, never the value
  (`scripts/push-template.sh:712-716`), so a CI log that shows
  `infisical_project_id passed from INFISICAL_PROJECT_ID in .env (value not shown)` proves
  the key was read, not that it was right. `check` is the read that answers.

  The instance
  URL is the one vault value the log does print, because the push composes it rather than
  forwarding it: a workspace is handed `http://host.docker.internal:<INFISICAL_PORT>`
  (`scripts/push-template.sh:668-677`), never the host's own `INFISICAL_URL`.

### `infisical: pull-on-start is off (INFISICAL_PULL_ON_START)` -> this boot never dials the vault, which is the shipped state

- Same script, one line, and it is a note rather than a fault:

```text
infisical: pull-on-start is off (INFISICAL_PULL_ON_START), so this boot keeps the credentials it already has. Run bazelisk run //scripts:infisical -- pull on the stack host to load them now, or set the key to true to fetch at every start.
```

#### Why the boot never dials the vault

- Cause: the body's second gate, `templates/common/infisical-secrets.sh.tftpl:27-30`.

  Each twin declares `infisical_pull_on_start` with `default = false`
  (`templates/workspace/coder.tf:330-334`, `templates/devcontainer/coder.tf:312-316`), and
  the push forwards
  `--var infisical_pull_on_start=true` only when `.env` carries a truthy
  `INFISICAL_PULL_ON_START` *under* a truthy `INFISICAL_ENABLED`
  (`scripts/push-template.sh:652`, `:684-687`), so an adopted vault still ships a boot that never
  waits on the network.

  That off is the safe side of a real trade: a fetch that reaches the
  vault is a fetch bounded by the script's own `timeout = 120`
  (`templates/workspace/main.tf:730`), and the exit is `0` either way because no secret
  manager gets to fail a workspace start.
- What the boot keeps is whatever `~/.infisical/agent.env` an earlier start wrote, which on
  a workspace that has never pulled is nothing at all. To load the credentials now, on the
  stack host:

```sh
bazelisk run //scripts:infisical -- pull
```

- That writes the stack's env file, not the workspace's. For the workspace's own copy, set
  `INFISICAL_PULL_ON_START=true` in `.env`, re-push, and restart - every later start then
  fetches, and the note stops printing:

```sh
bazelisk run //scripts:push-template
```

### `infisical: refused to publish <home>/.infisical/agent.env; the staged file names a shell-control variable` -> the belt fired, not the filter

- The line is the workspace's, from the same script, and the path is that home directory
  (`templates/common/infisical-secrets.sh.tftpl:238-243`):

```text
infisical: refused to publish /home/coder/.infisical/agent.env; the staged file names a shell-control variable. Nothing was written and no secret value is shown.
```

- Cause: after the publish loop the body reads the staged file once more against one
  alternation built from its own deny list, and a match deletes the staged file, prints
  that, and exits `0` - it refuses rather than correcting, and the `agent.env` an earlier
  boot wrote stays exactly as it was.

  That is why the workspace keeps working, and why the
  line names neither a key nor a value.
- This is the belt, not the filter. The loop already drops every deny-listed name before a
  line is staged (`templates/common/infisical-secrets.sh.tftpl:181-189`), compared
  upper-cased so `BASH_ENV`, `bash_env` and `Bash_Env` fall in one arm, and the body's own
  comment reserves the second pass for a filter that regressed or a staged file edited by
  hand (`templates/common/infisical-secrets.sh.tftpl:219-229`).

  A vault key that is simply
  on that list is therefore *not* this entry: it disappears from `agent.env` with no line
  at all, which is the quiet path.
- Cost of the refusal is one refresh - unlike the loop's filter, which would have cost the
  workspace an `unset PATH HOME IFS` line had the body appended one instead
  (`templates/common/infisical-secrets.sh.tftpl:225-229`). Clear whatever wrote to the
  staged file, prove the vault answers from the stack host, and restart the workspace to
  run the fetch again:

```sh
bazelisk run //scripts:infisical -- check
```

### `infisical: skipped a secret whose value spans more than one line` -> the vault holds a multi-line secret

- One line per boot, whatever the number of such secrets, and it names neither the key nor
  the value (`templates/common/infisical-secrets.sh.tftpl:200-204`):

```text
infisical: skipped a secret whose value spans more than one line; only single-line secrets are published.
```

- Cause: the body publishes single-line values only
  (`templates/common/infisical-secrets.sh.tftpl:190-209`). A value that opens a single
  quote without closing it on the same line is a multi-line secret - a PEM, say - and its
  continuation lines would be republished as keys of their own, which corrupts the value
  and puts secret bytes into key names.

  So the whole entry goes, including every line up
  to the one that closes the quote (`:146-153`). The vault stores such a value happily;
  only the workspace publish drops it, and the host-side pull of the twelve managed keys
  is a different path that never passes through this loop
  (`scripts/lib/infisical.sh:958-1017`).
- Nothing prints which key, on purpose, so the shape to look for is the secret you added
  most recently that is not one line - a private key or a certificate. Either store it as
  one line (base64 of the PEM is the usual form) or keep it host-side, then restart the
  workspace to fetch again.
- The drop is a stated boundary rather than a bug: see the **No multi-line value reaches a
  workspace** bullet in [operate/secrets.md](operate/secrets.md).

## UI and logins

### `Refusing to bind dashboard to 0.0.0.0` -> empty Hermes basic-auth env

Cause: Hermes refuses a non-loopback bind when no `DashboardAuthProvider` is
registered (measured at v0.22.5). The bundled basic-auth plugin skips
registration when the password is empty. Compose interpolation
`${HERMES_DASHBOARD_PASSWORD:-}` (empty default) did that after a pull that
added the Hermes keys: `.env` never gained them, so `prod-stack up` without
`bootstrap` / `update-configs` crash-looped the gateway. The logs repeat
"no auth providers are registered" and do not mention `plugins.disabled`.

Fix: compose interpolation defaults now match `.env.sample`
(`change-me-hermes` / `change-me-hermes-secret`). Recreate the service:

```sh
bazelisk run //scripts:prod-stack -- up
```

The browser door is the Webapp (`webapp.enabled`), which the gateway serves on
:9120 behind this triple: the refusal above is this door's bind. It ships on
in the seed, so a closed one is an operator edit rather than a default, and
the audit flags it:

```sh
bazelisk run //scripts:hermes-doctor -- --check webapp-door
```

It reads the seed and the volume copy of `hermes/config.yaml`, plus the
container's own environment, and never prints a value.

Sign-in is `HERMES_DASHBOARD_USER` / `HERMES_DASHBOARD_PASSWORD` from `.env`
(default `admin` / `change-me-hermes` until bootstrap rotates the
placeholders). To fill missing keys and replace those placeholders:

```sh
bazelisk run //scripts:bootstrap --
bazelisk run //scripts:prod-stack -- up
```

`HERMES_DASHBOARD_INSECURE` is a no-op. Logs:
`bazelisk run //scripts:prod-stack -- logs hermes`.

The Chat tab is a PTY over WebSocket on the same port. Approvals render as
cards there; a mutating command that seems to hang is waiting for the card.
Seeded `approvals.mode` is `manual` - never `off`. `hermes-init` must exit 0
before `hermes` starts. If the gateway loops on a missing `config.yaml`, the
named volume was not seeded: run
`bazelisk run //scripts:hermes-bootstrap -- --help` and recreate. Full
access / mounts / socket-risk notes: [hermes.md](hermes.md).

The assistant also opens in your own terminal with
`bazelisk run //scripts:hermes-shell`. When you cannot tell whether the agent,
its volume, or the model lane is the broken part, start with the readiness
report - it launches nothing and names each blocker (daemon, container state,
seeded volume, model key set or still a placeholder, LiteLLM
`/health/liveliness`):

```sh
bazelisk run //scripts:hermes-shell -- check
```

### Public `hermes-mybox` answers `421` -> no vhost, a rewritten Host, or Traefik aimed past the router

Cause: this box's `router` answers `421` when the Host matches no `server_name`.
The hermes vhost is not typed by hand: `STACK_ROUTER_CONF` in `.env` names the conf
compose mounts (`proxy/router.gen.conf`, which bootstrap renders from
`proxy/router.conf.template`, or the checked-in `proxy/router.conf` while that key is
empty), and every `server_name` in it is composed from the naming parts.

Under
`STACK_PUBLIC_HOSTS=auto` a missing or mistyped part is what produces a name nothing
answers.

Traefik pointed at `:9120` never hits that file. A rewritten Host also
misses every block.

#### Replay it from a workspace

The public backend is the same hop as the other names. Replay it from a
workspace, which reaches the published router and skips Cloudflare, Traefik and
Authelia:

```sh
curl -sS --noproxy '*' -o /dev/null -D - -H 'Host: hermes-mybox.example.com' \
  http://host.docker.internal:8080/
```

#### What each answer means

- `421` means this box has no vhost for that Host. `STACK_ROUTER_CONF` in `.env` is
  what tells you which conf compose actually mounted, so read that file's
  `server_name` lines first, then recreate `router` so it picks up the one that
  lists `server_name hermes-mybox.example.com`.
- Anything else means the router matched (Hermes basic auth is `401` until you
  send credentials). A `421` only on the public URL, with this probe succeeding,
  is a rewritten Host or a Traefik backend that is not `:8080`.

#### Fix the part, not the rendered conf

- Under `auto` both sides come from the same parts, so a `421` on a name nobody
  recognises is a part problem, not a router problem: an empty `STACK_DOMAIN_BASE`
  composes nothing (the stack stays LAN-only) and a mistyped `STACK_SUBDOMAIN_SUFFIX`
  or `STACK_ENV_LABEL` composes a name no vhost, no DNS and no certificate serves.
  - Read the composed list back from `STACK_PUBLIC_HOSTS` in `.env`, fix the part, and
  re-run `bazelisk run //scripts:bootstrap`, then recreate.
  - Editing the rendered
  `proxy/router.gen.conf` instead only survives until the next re-render from
  the parts: the next `bazelisk run //scripts:bootstrap`, or a `bazelisk run
  //scripts:update-stack` whose pull changed a `proxy/` path or whose drift re-check
  finds the mounted conf differing from the template's render in structure, with
  public names compared aside (`refresh_router_conf`, `scripts/update-stack.sh:775`).
- A part carrying an extra dot is the other failure this table cannot catch: the
  composed name sits more than one label under the zone, the wildcard does not cover
  it, and the browser aborts with `ERR_SSL_VERSION_OR_CIPHER_MISMATCH` before Traefik
  is ever reached, so no `421` is ever printed.
- `STACK_PUBLIC_HOSTS` does not create the vhost. It is what bootstrap writes
  into `STACK_HERMES_URL` / `HERMES_WEBAPP_PUBLIC_URL` for the Webapp.
  `bootstrap` now also warns when a name in that list is missing from the
  conf it mounts.
- The paste-ready Traefik file (one backend at `:8080`, `passHostHeader: true`,
  Authelia on the four interactive names, LiteLLM without Authelia) is in
  [public-access.md#traefik-configuration](public-access.md#traefik-configuration).

### Public `hermes-mybox` answers `502` with `Connection refused` -> a stale rendered conf, a sidecar that never saw the new file, or a volume copy with no `webapp:` block

Symptom: the public name answers `502`, and the router log carries a refused dial
with an upstream port nothing listens on:

```sh
bazelisk run //scripts:prod-stack -- logs router
```

```text
connect() failed (111: Connection refused) while connecting to upstream,
upstream: "http://172.18.0.23:9119/", host: "hermes-<box>.<zone>"
```

Read the upstream port; it is what tells the two causes apart. `:9119` is the
deprecated standalone dashboard's (`HERMES_DASHBOARD`), which is no longer started
(`hermes/config.yaml:245-246`); the browser door is the Webapp's, on `:9120`
(`hermes/config.yaml:250`, and `proxy/router.conf.template:214`, which sets
`$hermes_upstream` to `http://hermes:9120`). A router still dialling the old port
is that migration not applied to the conf compose mounted - not a dead Hermes
container.

`:9120` on that same line means the router is dialling the right door and nothing
is listening behind it. The gateway reads the `config.yaml` in the volume, not the
one in the checkout, and `hermes-init` copies that file into the volume only when
it is missing (`scripts/hermes-bootstrap.sh:13`). A box that ran the stack before
the `webapp:` block shipped keeps a volume copy with no such block: the pull
starts the new image on the old file, the gateway logs `Messaging platforms + cron
scheduler`, binds nothing on `:9120`, and the browser door is a refused dial out
of a container that is otherwise healthy.

#### Prove it from a workspace

Replay the path on the published `:8080` (or your `STACK_PROXY_HTTP_PORT`), the
replay the `Bad Gateway` triage and the Kasm entry both use to split this box's
router from the hops in front of it:

```sh
curl -sS --noproxy '*' -o /dev/null -D - \
  -H 'Host: hermes-mybox.example.com' http://host.docker.internal:8080/
```

`X-Evo-Proxy: hermes` names the vhost that matched
(`proxy/router.conf.template:224`), so the router found the block and this is not
the `421` entry above, which is a missing vhost. A `401` is the healthy answer -
Hermes basic auth challenges until you send credentials - so a `502` carrying the
header is the upstream dial failing, and the port in the log says which conf is
still mounted. `STACK_ROUTER_CONF` in `.env` names it, as the `421` entry reads.

#### Cause

- compose mounts `./proxy/${STACK_ROUTER_CONF:-router.conf}` as one file
  read-only (`docker-compose.yml:1032`). On a public-auto box that name is the
  gitignored `proxy/router.gen.conf`, the render `render_public_router_conf`
  (`scripts/lib/domain.sh:264`) writes from `proxy/router.conf.template`; a pull
  that changed the template leaves the mounted conf on the pre-pull bytes.
- A single-file bind mount pins the inode, and the renderer replaces the file
  with `mv -f` (`scripts/lib/domain.sh:296`), so even a fresh render stays
  invisible to the running router until the sidecar is recreated.
- The volume holds a `config.yaml` that predates the `webapp:` block, which is
  the `:9120` case above. The seeder is copy-once: `hermes-init` runs
  `scripts/hermes-bootstrap.sh --in-container` and writes `config.yaml` and
  `SOUL.md` only where they are missing, so a pull that changed
  `hermes/config.yaml` (`webapp.enabled` to `true`, `host: 0.0.0.0`, `port: 9120`,
  `hermes/config.yaml:241-251`) reaches a fresh volume and no existing one.
- A stale container IP is not a cause either: the vhost carries
  `resolver 127.0.0.11 valid=10s ipv6=off` beside the variable `proxy_pass`
  (`proxy/router.conf.template:213` and `:215`), so nginx re-resolves `hermes`
  every ten seconds and a recreated container's new address cannot hold the
  `502` open.

#### Remedy

- `bazelisk run //scripts:update-stack` closes both in one run: it re-renders the
  mounted conf when the pull changed a `proxy/` path or when the conf on disk has
  drifted in structure from what `proxy/router.conf.template` renders now - the drift
  re-check (`router_conf_stale`) weighs structure with public names aside and is what
  heals a conf that went stale before any later pull would touch `proxy/` again (`refresh_router_conf`,
  `scripts/update-stack.sh:775`) - and a `proxy/` path comes up with
  `up -d --force-recreate` (`scripts/update-stack.sh:879`) where every other
  payload path still gets a `restart` (`scripts/update-stack.sh:925`).
- On a box that must be fixed by hand: `bazelisk run //scripts:bootstrap`
  re-renders from the parts, then recreate `router` so the mount resolves the
  new file - the same recreate the `421` entry above names.
- On the `:9120` case the conf is right and the volume is not, so the repair is a
  reseed and then a recreate:

```sh
bazelisk run //scripts:hermes-bootstrap -- --data <mount> --force --cwd /absolute/path/to/checkout
```

  `<mount>` is the host directory of the `hermes-data` volume, which
  `bazelisk run //scripts:hermes-shell -- check` prints as `data volume: <mount>
  (seeded)` (`scripts/hermes-shell.sh:490`), and `--cwd` names the checkout when
  the shell running the reseed carries no `STACK_HOST_PATH`. `--force` re-seeds
  both files the seeder owns, `config.yaml` and `SOUL.md`
  (`scripts/hermes-bootstrap.sh:91`), so a persona edit that lives only in the
  volume is overwritten by the checkout's copy; keep it somewhere else first.
  Recreate `hermes`
  after it: the seeder writes files and starts nothing, so the gateway has to come
  up on the new file before it binds `:9120`.
  `bazelisk run //scripts:hermes-doctor -- --check webapp-door` names the absent
  block on the way in and the open door on the way out, and
  `bazelisk run //scripts:hermes-doctor -- --check seed-drift` reads the same gap
  as one line of byte difference between the volume copy and the seed.

Every public name rides the same mounted conf; the Grafana `421` entry below
carries the same staleness check for its name.

### Chat tab never connects, or the socket closes `4403` -> public URL, trusted proxies, or a dropped Upgrade

Cause: the Chat tab is a WebSocket on `/api/pty` and `/api/ws`. Hermes sends a
keepalive every 20 seconds. Close code `4403` is the Host / Origin / peer guard.

- `HERMES_WEBAPP_PUBLIC_URL` has to be the public origin. Bootstrap writes
  `STACK_HERMES_URL` from a `hermes-*` or `hermes.*` entry, and compose copies
  that into `HERMES_WEBAPP_PUBLIC_URL`; compose always sets it, empty on LAN.
  The seed's `${HERMES_WEBAPP_PUBLIC_URL}` ref expands against the container
  env at gateway boot, so recreate the container after bootstrap to apply it.
- The seed sets `dashboard.trusted_proxies` to `["172.16.0.0/12"]`, shared with
  the Webapp, so Hermes honours `X-Forwarded-Proto` (Secure cookie and `wss`).
  A `hermes-data` volume from before that seed keeps the old file until you
  reseed. `<mount>` is the host directory of that volume:

```sh
bazelisk run //scripts:hermes-bootstrap -- --data <mount> --force
```

  `hermes config set` on `dashboard.trusted_proxies` is the in-container
  alternative. `HERMES_WEBAPP_PUBLIC_URL` does not need that reseed.
- Traefik and Authelia have to pass `Upgrade`. Cloudflare's orange-cloud proxy
  has WebSockets on by default. A page that loads and a Chat tab that dies is
  this hop, not the basic-auth provider.

The `0.0.0.0` bind refusal above is a different failure: empty basic-auth env,
not this public path. Full notes: [hermes.md](hermes.md).

### Kasm wizard gone after install -> expected

- The wizard only listens on `:3000` at first boot; after install, use `:4443`.
- Reset Kasm by removing the `kasm-data` volume, which destroys all Kasm config. Stop
  the stack first, and use the name your stack owns: `evo-t1-coder-stack_kasm-data` for
  the stable stack, `evo-t1-dev_kasm-data` for the dev one.

### Kasm login says `invalid username or password` with the right password -> Authelia answered the XHR

Cause: the sign-in POST to `/api/authenticate` never reached Kasm. With an expired or
absent Authelia session, the forward-auth on the Traefik box answers that request, and
Kasm's front end renders *any* 401 from that endpoint as
`auth.login-failed-invalid-credentials-description`, so a correct password reads as a
wrong one.

Read the 401 before you touch a credential. Authelia, session dead, XHR `Accept`,
answers a bare 401 with the sign-in page:

```text
HTTP/2 401
content-type: text/html; charset=utf-8
location: https://authelia.example.com/?rd=...api%2Fauthenticate&rm=POST
body: <a href="https://authelia.example.com/?rd=...">401 Unauthorized</a>
```

Kasm's own 401, for a credential that really is wrong, is JSON, and it answers the same
35-byte body to junk credentials and to any `Origin`:

```text
HTTP/1.1 401
Content-Type: application/json
{"error_message": "Access Denied!"}
```

- The HTML 401 with a `location` is Authelia's and is not a credential failure. Authelia
  issues a followable redirect only for an HTML `Accept` (a plain POST gets `303` plus
  `location`, an HTML `GET` a `302`), so the XHR cannot bounce itself to the sign-in page
  and the SPA just reports invalid credentials.
- A cached login document is what makes that unrecoverable. Kasm's nginx sends the
  document with `ETag`, an `Expires` about 4h out, and two `Cache-Control` headers
  (`max-age=14400` and `private`), so a refresh re-renders the login SPA from the tab's
  own cache without touching the network; the session stays dead underneath it and every
  attempt meets the bare 401 again.
- Fix (landed): the Kasm vhost in `proxy/router.conf` pins the two document paths to
  `no-store`, so each load revalidates through Authelia and an expired session surfaces
  as the sign-in redirect it should have been. The hashed bundles and fonts keep their
  long cache:

```nginx
map $uri $kasm_doc_cache_control {
    default        "";
    /              "no-store";
    /index.html    "no-store";
}

add_header Cache-Control           $kasm_doc_cache_control always;
```

- Triage: reload the page. Reaching the Authelia sign-in page means the session was the
  problem and the fix is doing its job. Signing in fresh and then meeting the JSON 401
  above is a real Kasm credential problem: the wizard users are `admin@kasm.local` and
  `user@kasm.local`, a reset goes through the Kasm admin UI, and removing the
  `kasm-data` volume is the documented last resort under
  [Kasm wizard gone after install -> expected](#kasm-wizard-gone-after-install---expected).
- A tab that was already stuck holds the pre-fix document, so hard-reload it once
  (`Ctrl-Shift-R`, or `Cmd-Shift-R` on macOS); an ordinary reload is enough from then
  on.
- To split this box's router from the two hops in front of it, replay the path on the
  published `:8080` (or your `STACK_PROXY_HTTP_PORT`) the way the `Bad Gateway` triage
  above does:

```sh
curl -sS --noproxy '*' -o /dev/null -D - \
  -H 'Host: kasm-mybox.example.com' http://host.docker.internal:8080/
```

  `X-Evo-Proxy: kasm` names the vhost that matched here, and the reply carries the
  `no-store` above once the `router` sidecar runs this conf: compose mounts
  `./proxy/${STACK_ROUTER_CONF:-router.conf}` read-only, so the sidecar has to be
  recreated to pick the file up, and on a public-auto box -- where that name is the
  gitignored `router.gen.conf` -- the render from the template has to be applied
  first: `bazelisk run //scripts:bootstrap` does it by hand, and `bazelisk run
  //scripts:update-stack` now does it in the same run that recreates the sidecar
  (`refresh_router_conf`, `scripts/update-stack.sh:775`). That probe bypasses Traefik
  and Authelia, so a reply there
  that differs from the browser's `https://` URL puts the fault on the cloud hops rather
  than here. The Traefik and Authelia files are not in this repo, so read
  [public-access.md](public-access.md#traefik-configuration) for them.

### Kasm login console noise: manifest CORS, the OTS font error, the user-info logs -> harmless

Three lines that sit beside the 401 above and mean nothing. None of them is a proxy
fault: replay the curl above from a workspace once per path -- substitute each path for
the `/` -- and each answers `200` at the router hop alone.

- `Access to manifest ... has been blocked by CORS policy`, redirected from
  `/api/basemanifest/manifest.webmanifest`. Cause: the document links
  `<link id="manifest-link" rel="manifest" href="api/basemanifest/manifest.webmanifest">`,
  and a browser fetches a manifest without cookies, so Authelia always challenges it with
  a 302 to `https://authelia.example.com/?rd=...manifest.webmanifest&rm=GET`, which is
  cross-origin and carries no `Access-Control-Allow-Origin`. Harmless: it costs the PWA
  install prompt and nothing else. Optional cure: a bypass rule on the Authelia side for
  that exact path on the kasm host, plus the `/img/` icons if the install prompt is
  wanted. That config lives on the Traefik box and this repo only documents it; see
  [public-access.md](public-access.md#authelia).
- `Failed to decode downloaded font` with
  `OTS parsing error: invalid sfntVersion: 1702391919`. Cause: `index.css` references
  root-relative hashed font urls (`1949a82d17027134836d.woff?s3g3t9` and its siblings),
  and those paths answer `200` with a ~100-byte webpack asset-module stub instead of a
  font, for example
  `export default __webpack_public_path__ + "./fonts/notification.c392cd33d9d9de730f9d5c95e42b7c84.woff";`.
  `expo`, the first four bytes of that stub, is `0x6578706F` = 1702391919, exactly the
  `sfntVersion` the console rejects. The real font is one level down under `/fonts/`,
  same hash, served as `font/woff` with the `wOFF` magic. Harmless: it is a
  `linuxserver/kasm` build artifact whose bytes are identical at the origin, and the LAN
  route to `https://<host>:4443` reaches Kasm with no proxy in the path and shows the
  same errors with neither the router nor Authelia involved.
- `Cannot parse user info. No user info stored` and `Success: https://<kasm-name>/`.
  Cause: Kasm's own front end. The first is the login page reading storage before any
  user info exists; the second is the service-worker registration success log. Harmless,
  nothing to fix.

### Coder login problems -> the admin account, and `CODER_ACCESS_URL`

- The first registered account is the site admin.
- If the UI is unreachable, check that `CODER_ACCESS_URL` matches the address you are
  browsing from: the LAN IP by default, or the public coder name in public mode.

## Observability

The ten profile-gated services (`prometheus`, `mimir`, `loki`, `tempo`, `grafana`,
`alloy`, `node_exporter`, `cadvisor`, `blackbox_exporter`, `alertmanager`) fail quietly,
because a monitoring stack that stopped collecting still answers
`/ready`. The shape of every entry below is the same: the read path (Grafana) and the
write path (Prometheus -> Mimir, Alloy -> Loki) are separate, so decide which side is
empty before you touch either. What each piece is for and where its config lives is in
[observability.md](observability.md).

### An Observability card reads DOWN while the container is up -> the badge probes an endpoint, not a process

Cause: the card's `siteMonitor` is a specific path (`/api/health`, `/-/healthy`,
`/ready`), and "the container exists" says nothing about that path answering. Four of the
six containers are distroless, so nothing inside them can be asked; the log is the only
interrogation available.

```sh
bazelisk run //scripts:prod-stack -- status
bazelisk run //scripts:prod-stack -- logs --tail 200 loki
```

Use the name that failed, and `dev-stack` for the dev project. A service that restarts
into the same failure has usually been handed a config file it rejects -
`observability/loki/loki.yml` and its three siblings are bind-mounted read-only, so the
file in the checkout is the file that failed, and `git diff` names what changed.

The other cause is that the service genuinely is not ready: Mimir, Loki and Tempo report
`/ready` only once their ingester is, so a badge that goes down under load is a real
signal, not a stale card.

### Prometheus shows no target for a service -> the scrape list, the `/metrics` path, or the bearer

Cause: "no target" and "one target, `down`" are different faults. Check which one you
have from the stack host:

```sh
curl -s http://127.0.0.1:9090/api/v1/targets
```

- **Absent from the list entirely**: the job is not in
  `observability/prometheus/prometheus.yml`. Add it there and let the collector read it
  again: that file arrives through a bind mount, which follows the *path*, so the edit is
  already inside the container and only the running process is behind it.
  - Restarting the
  service picks it up, and `POST /-/reload` answers 200 on this one
  (`--web.enable-lifecycle`, `docker-compose.yml:854`) without dropping the scrape loop's
  in-flight state.
  - A recreate is what you need when the mount line or another compose
  setting changed, not for an edit to a file that is already mounted.
- **Present and `down`**: the app is not answering on the name Prometheus dials. The
  scrapes are compose-DNS (`coder:2112`, `litellm:4000`), not the host mappings - a
  `curl 127.0.0.1:2112` that works from the host proves only that the port mapping is
  fine.
- **`litellm` alone is `down` with a 401**: the scrape sends the master key as a bearer
  token that it reads from a file, `/etc/prometheus-secrets/litellm_token`
  (`observability/prometheus/prometheus.yml`), which Compose writes from
  `LITELLM_MASTER_KEY` when it creates the container.

  - Measured on v3.16.0, the collector
  expands environment variables under `global.external_labels` - they come back filled
  in at `/api/v1/status/config` - and nowhere a credential could hide: a scrape target
  address and an `authorization` block send the written text back verbatim, so a value
  it could not substitute is rejected.

  - That file is the one credential in the bundle a rotate can strand, and it
  behaves the opposite way from the bind mounts above: it is a Compose `configs` entry,
  and Compose writes those when it *creates* the container.

  - Measured with the compose
  this repo ships, `up -d` after a rotate prints `Running`, keeps the same container and
  the same `com.docker.compose.config-hash`, and the file inside still holds the old key;
  a `restart` matches it.

  - The recreate that works names the service -
  `docker compose -p evo-t1-prod --profile observability -f docker-compose.yml up -d
  --force-recreate prometheus`, the invocation `prod-stack` itself prints with the
  recreate added, since `prod-stack up` passes no flags through.

  - The response body names the fault: LiteLLM answers a
  missing bearer with "Malformed API Key passed in", and a wrong one with
  `No connected db.` - which is an auth failure at v1.114.2, not a database complaint
  (this bundle runs LiteLLM with no DB at all).

  - `bazelisk run //scripts:observability-check`
  prints that target's `lastError`, so it names the 401 without a `docker logs` read.

### Grafana's dashboard page logs a quotas `501` and `skipping rendering` -> two separate upstream lines, one of them closed here

Cause: both show up in the browser console on every dashboard page, and only one of
them means anything.

#### The quotas 501 from the unified-storage resource server

- `GET /apis/quotas.grafana.app/v0alpha1/namespaces/default/usage?group=dashboard.grafana.app&resource=dashboards`
  answering `501 (Not Implemented)` is upstream grafana/grafana#136271: with
  `unified_storage.overrides_path` unset the resource server's quota service is nil and
  refuses the call, while the browse-dashboards view fires it on every page load.
  - This bundle closes it by pointing Grafana at
  `observability/grafana/unified-storage/overrides.yml`
  through `GF_UNIFIED_STORAGE_OVERRIDES_PATH`, so the call answers `200`. The file sets
  no limit; its presence is the whole fix, and what the endpoint then reports is
  Grafana's own default - `{"usage":0,"limit":1000}` for both dashboards and folders on
  `grafana/grafana:13.4.0`.

  - No cap is known to take effect there: four plausible shapes
  written under `overrides:` left that 1000 untouched, and three other shapes stop the
  container at boot, so the file's own header says to prove a limit on the pinned image
  before committing one.

  - If the `501` is back, the bind or the variable went missing -
  and the knob cuts both ways: pointed at a path that is not there, Grafana does not
  fall back to the 501, it exits 1 with `Error: overrides file does not exist`
  (measured on 13.3.1), and `restart: unless-stopped` loops it.

  - A missing bind source
  makes that shape on its own, since Docker mounts a directory where the file should
  be, so a checkout that never got `observability/grafana/unified-storage/overrides.yml`
  costs the whole dashboard rather than one console line.

#### The skipping rendering console line

- `DashboardScenePage.tsx:171 skipping rendering` is a leftover `console.log` in
  Grafana's own bundle (`public/app/features/dashboard-scene/pages/DashboardScenePage.tsx`,
  read out of the pinned image's source map). It prints when the page declines to render
  for one pass because the route's dashboard uid changed under it, which is the normal
  path for any navigation between dashboards and for a trip to or from Home.

  It carries
  no diagnostic value, shares no cause with the `501`, and keeps printing after that one
  is fixed. Nothing in this stack can silence it, and nothing needs to.

So a console that shows only `skipping rendering` is a healthy Grafana, and a panel that
is empty is not this line's fault - take the datasource path below.

### Grafana's datasource tests green but the panel is empty -> the Mimir query path, then the tenancy header

Cause: the `mimir` datasource is `http://mimir:8080/prometheus`, and that suffix is
Mimir's Prometheus-compatible query namespace - not its root and not its write endpoint.

`/api/v1` on its own is the write-side namespace and answers 404 to a `query_range`, so a
datasource pointed there still reads green in the UI and returns nothing in a panel. That
URL is the single most common cause of this symptom.

Work it in this order:

1. Run the same query in Explore against the `prometheus` datasource and then the `mimir`
   one, over the same range. Data in one and not the other is a write-path fault, not a
   dashboard fault.
2. Data in `prometheus` and none in `mimir`: read what the write did.

   ```sh
   bazelisk run //scripts:prod-stack -- logs --tail 200 prometheus
   ```

   A refused or failing `remote_write` (target `http://mimir:8080/api/v1/push`) shows up
   here, and an ingester that refuses a block shows up in
   `bazelisk run //scripts:prod-stack -- logs --tail 200 mimir`.
3. Nothing anywhere: the scrape is the fault, so take the target entry above.
4. Only then look at tenancy. Mimir is multi-tenant by design and keeps tenancy on until
   a config says otherwise; once it is on, every read and every write must carry an
   `X-Scope-OrgID` header or be refused.

   This stack turns it off with
   `multitenancy_enabled: false` in `observability/mimir/mimir.yml`, so the provisioned
   datasource sends no tenancy header and the compose network is the trust boundary. A
   query that starts insisting on a header means that file changed, not that the data went
   missing - and re-enabling tenancy is a change to the `remote_write` credentials as
   well, not just to Grafana.

The shipped datasources carry fixed UIDs (`prometheus`, `mimir`, `loki`, `tempo`) that
every shipped dashboard references, so a datasource you rebuilt by hand in the UI is a
datasource no panel will ever query. Diff anything suspicious against
`observability/grafana/provisioning/datasources/stack.yaml`: that file is the record of
what the working config is.

### Alloy ships no logs and Loki stays empty -> the host's log root is not `STACK_DOCKER_LOG_DIR`

Cause: the only host path in the bundle is
`${STACK_DOCKER_LOG_DIR:-/var/lib/docker/containers}`, mounted read-only into Alloy. If
the daemon writes its json-file logs somewhere else, Alloy tails an empty directory and
Loki's badge stays green, because `/ready` reports the store, not the supply.

Check the source path on the stack host, where the daemon actually is (inside a workspace
`docker` addresses that workspace's own sidecar, so the answer you get is about the wrong
daemon):

```sh
ls /var/lib/docker/containers | head
```

No `*-json.log` files there means the daemon has a different `--data-root`. Rootless
Docker is the usual case - it keeps them under the user's own state directory
(`~/.local/share/docker/containers`) - and a daemon started with an explicit
`--data-root` is the other. Name the real one in the env file that belongs to that stack
and recreate the service:

```sh
bazelisk run //scripts:prod-stack -- up
```

#### The second cause: the logging driver

The second cause is the logging driver: a container not using `json-file` has no such
file to tail, so its logs are missing from Loki while every other service's arrive. The
collector's own log names which files it opened:

```sh
bazelisk run //scripts:prod-stack -- logs --tail 200 alloy
```

### The traces dashboard is empty and Tempo logs a 404 once a minute -> Prometheus has no write receiver

Cause: Tempo's metrics_generator does not expose span-metrics for Prometheus to scrape.
It computes them and `remote_write`s them to `http://prometheus:9090/api/v1/write`, and
Prometheus answers that with `404 remote write receiver needs to be enabled with
--web.enable-remote-write-receiver` until the flag is on. The service is healthy either
way, so the only visible symptom is a tracing dashboard with no series and a Tempo log
that repeats `msg="non-recoverable error" ... failedSampleCount` once a flush interval.

```sh
bazelisk run //scripts:prod-stack -- logs --tail 200 tempo | grep -m3 'remote_name'
```

The flag is on the Prometheus command in `docker-compose.yml`. Confirm it survived, then
confirm the series arrived:

```sh
grep -c enable-remote-write-receiver docker-compose.yml
curl -sG http://127.0.0.1:9090/api/v1/series --data-urlencode 'match[]={__name__=~"traces_.*"}'
```

An empty `data` with the flag present and no Tempo error means nothing is producing spans
yet. Grafana is the one shipped client (`GF_TRACING_ENABLED`), so drive a few requests
through the Grafana API and check again; a `traces_spanmetrics_calls_total` series with a
`service_name` is the proof the whole path works.

### Public `grafana-mybox` answers `421` -> the name composed, the container did not

Cause: the same `421` the Hermes entry above describes - this box's `router` answers it
when the Host matches no `server_name` - with one extra way to reach it that the other
five names do not have. `scripts/lib/domain.sh` composes the Grafana name from the naming
parts and reads no flag, so `bootstrap` writes the vhost and `STACK_GRAFANA_URL` even when
`OBSERVABILITY_ENABLED=false`. The router then has a correct `server_name` with nothing
behind it, and the browser gets a `502` from Traefik or a `421` if the Host was rewritten
before it arrived.

Work it in this order:

1. Is the container there at all? A name with no container is the flag, not the router.

   ```sh
   bazelisk run //scripts:prod-stack -- status
   ```

2. Does the router carry the vhost? `STACK_ROUTER_CONF` in `.env` decides which conf
   compose mounts, so a rendered `proxy/router.gen.conf` that predates the Grafana naming
   has no `grafana` block in it. Re-run `bazelisk run //scripts:bootstrap` and compare.
3. Is Traefik aimed at the router and not at `:3005`? The public path is
   Traefik -> router `:8080` -> `grafana:3000`; a backend that points straight at the
   container never reads the vhost file and Grafana answers with its own 404.
4. Is Grafana behind a login you have not supplied? `GF_AUTH_ANONYMOUS_ENABLED` is `false`
   in this stack, so an unauthenticated probe is redirected to `/login` and a monitoring
   check that treats a redirect as a failure reports the UI as down.

### `dev-stack status` says `running`, never `healthy` -> those four images have no shell

Cause: by design. Only `prometheus` and `grafana` declare a healthcheck, because
`grafana/mimir`, `grafana/loki`, `grafana/tempo` and `grafana/alloy` are distroless -
no shell, no `wget`, no `curl` - so any command a healthcheck ran would fail in the image
rather than on the service. `running` is the best state those four can report, and adding
a healthcheck to one of them is not the fix for an anxious operator.

Prove liveness the way the stack does: the **Observability** cards on the dashboard
(`http://loki:3100/ready`, `http://tempo:3200/ready`, `http://mimir:8080/ready` over
compose DNS), or a datasource's *Test* button in Grafana. Those three publish no host
port, so there is no host-side curl to fall back to, and `docker compose exec` cannot
help either - there is nothing to exec into. The container log is the last word:

```sh
bazelisk run //scripts:prod-stack -- logs --tail 200 mimir
```

### The six never come up after setting the flag -> which env file that project reads

Cause: `OBSERVABILITY_ENABLED` is read from the environment the compose command runs
with, and each project reads a different file. `dev-stack` passes `--env-file
dev-stack.env` when that file sits beside the compose file, so a dev run never sees
`.env`; `prod-stack` names no env file unless `-e` does, and compose then reads `.env`
beside the compose file. Setting the key in the wrong one changes nothing.

```sh
bazelisk run //scripts:dev-stack -- status
bazelisk run //scripts:prod-stack -- status
```

Ten rows when the profile is selected, none when it is not. With the flag off the five
**Observability** cards on the dashboard read `down` together, which is the honest signal
rather than a card bug: the badge reports what each endpoint answers, and the flag is the
reason none of them answer. Then:

- A value of `false`, `0`, `no` or `off` turns the bundle off; anything else turns it on.
  One helper decides, `compose_observability_args` in `scripts/lib/common.sh`, so the
  runners (`dev-stack`, `prod-stack`, `update-stack`) cannot disagree with each other.
- A hand-typed `docker compose ... up -d` selects no profile at all, flag or not -
  profiles are per command, which is exactly what the runners add. A service the profile
  did create also keeps running after the flag goes off until you stop it.
- Both paths parse or the build fails: `bazelisk run //scripts:validate` runs
  `docker compose config -q` once plain and once with `--profile observability`.
- Turning the flag on needs the payload tree, not just the flag: the six bind mounts read
  `observability/**`, so a checkout that has `docker-compose.yml` ahead of the
  `observability/` directory (a partial pull) fails mounting, the same failure shape as
  the missing bind-mount source at the top of this page.
