# Contributing

## Issues

- For bugs, paste `docker compose ps` and the relevant log excerpt -
  `bazelisk run //scripts:prod-stack -- logs --tail 100 <service>` prints it for the
  stable stack, `bazelisk run //scripts:dev-stack -- logs --tail 100 <service>` for the
  dev one - plus the non-secret parts of your `.env`.
- For hardware questions, state the machine: this stack targets the GMKtec
  EVO-T1 (Ultra 9 285H / Arc 140T / 96 GB DDR5). IPEX-LLM behavior varies
  between Intel iGPUs.

## Branching

Trunk-based, GitHub-Flow shaped; **`docs/branching.md` is the rule of record** and
carries the full rules, the branch protection setup, and the GitHub Environment
detail. This page keeps only the summary:

- `main` is the only long-lived branch, and it stays green and deployable: `main`
  is what a machine is built from, so a merge to `main` is by definition deployable
  to the stack host, which is also why a hotfix branches from `main` and lands on
  `main` first.
- Cut a short-lived branch per change from the current tip of `main`: `feat/...`,
  `fix/...`, `refactor/...` (also `docs/...`, `test/...`, `chore/...`, `ci/...`),
  and delete it the moment it merges. `fix/...` means a defect that is already on
  `main`.
- Integrate by pull request into `main` and nowhere else. There are no environment
  branches - no `dev`, `staging`, `prod`, `uat` or `development` to merge forward
  through.
- `development`, `staging` and `production` are GitHub *Environments*, not branches:
  every environment deploys *from* `main` (or from a tag cut on `main`), and
  `production` stays restricted to `main` (or to tags cut on it) with required
  reviewers. Nothing in this repo declares an environment or a deploy job today.
- Branch protection on `main` requires a pull request before a push, and the Bazel
  status checks to pass before the merge button unlocks - the same commands CI
  runs, with `--config=ci`, inside the golden image. The gate table below lists
  them.

## How to develop

One Linux golden image (`images/dev/Dockerfile`, pins in
`images/dev/tool-versions.env`) is the contributor and test runtime on macOS, Linux
and GitHub - the same image the Coder workspaces boot. Pick either path; you
install nothing:

- **Contributor dev container.** Open the checkout in VS Code (or a compatible
  editor) with Dev Containers and *Reopen in Container*.

  - `.devcontainer/devcontainer.json` builds `../images/dev/Dockerfile` and pulls
    BuildKit's layer cache from the image CI publishes, runs as `coder`, sets
    `EVO_T1_DEVCONTAINER=1`, mounts the docker socket, and keeps Bazel's disk,
    repository and output caches plus the package-manager download caches in named
    volumes so a rebuild does not repay a cold cache.
  - Its `postCreateCommand` runs `bash .devcontainer/library-scripts/configure.sh create`,
    which writes that cache seam into `~/.bazelrc`, materializes the Grok config,
    editor settings, notes, tmux and helpers from the templates Coder uses
    (`scripts/seed-dev-env.sh`), installs the `.githooks`, then starts a detached
    warm-up (`//:test-fast` and the docs-site `npm ci`) you can ignore. Then run
    the commands below unchanged.
  - When you change the container config or the image, keep `.devcontainer/` in the
    same PR: `AGENTS.md` names what each kind of change owes it, and
    `bazelisk test //tests:bats_contributor_devcontainer_test` proves it.
- **`test-in-image`.** From a machine that is not that container:

  - `bazelisk run //scripts:test-in-image --` docker-runs `evo-t1-dev:latest` and
    runs the same suites inside it - the fastest way to reproduce a CI failure.
  - Build the tag first with `bazelisk run //scripts:build-dev-image` if your
    daemon lacks it.

### What CI runs

CI builds that same image with buildx and the Actions cache and docker-runs the
fast gate (`//:test-fast` + `//:lint` in one invocation), the ownership audit,
`//:validate`, the full `//:test-all` and the docs-site Node checks inside it, so
the local and the merge-time run are the same run. The Bazel repository and disk
caches persist between runs under `EVO_T1_BAZEL_CACHE` / `EVO_T1_BAZEL_DISK_CACHE`,
each in its own `actions/cache` pair.

A native `bazelisk test` on macOS is a convenience, not a merge path (BSD versus
GNU userland). `docs/contribute/devcontainer.md` is the full page;
`bash scripts/setup-host.sh` stays the **stack host** bootstrap and is not part of
this path.

The repo's `.devcontainer/contributor-env` sentinel is what keeps a Coder workspace
of *this* repo on the `workspace` template - do not copy it into another repository.

## Run the gate

| Gate | Command | When | Green means |
|---|---|---|---|
| Fast loop | `bazelisk test //:test-fast` | while working | every suite passes |
| Lint | `bazelisk test //:lint --test_tag_filters=manual` | while working | no lint violations |
| Validate | `bazelisk run //:validate` | before you open | the fast loop plus the extra checks below |
| Full gate | `bazelisk test //:test-all` | before the PR opens | the npm-backed docs gates and the two measured coverage targets join the fast loop |
| Pre-commit | `bazelisk run //scripts:pre-commit` | on demand | the CI gate, one step earlier, on your machine |

Bazelisk is the ingress: validate locally in the contributor container or through
`bazelisk run //scripts:test-in-image --`.

```sh
bazelisk test //:test-fast
bazelisk test //:lint --test_tag_filters=manual
bazelisk run //:validate
```

Those three are the fast loop you run while working. Before you open a pull
request, run the whole set, which adds the npm-backed docs gates and the two
measured coverage targets to the three above:

```sh
bazelisk test //:test-all
```

and run it the way CI does when your host is not the contributor container:

```sh
bazelisk run //scripts:test-in-image -- -- test //:test-all
```

You should not have to remember any of it. Install the shipped hooks once and the
checks run themselves:

```sh
bazelisk run //scripts:install-hooks     # sets core.hooksPath=.githooks
bazelisk run //scripts:install-hooks -- --check
```

- `.githooks/pre-commit` then runs the hermetic three on every commit, and
  `.githooks/pre-push` runs `//:test-all` before anything reaches GitHub, where CI
  runs the same set again.
- `//:test-all` is the gate a PR is reviewed against; git's own `--no-verify` is
  the only way around it, and it skips the check on your side only.

`//:validate` runs the suite above and then:

```sh
docker compose config -q
cmp .env.sample .env.example            # .env.example is a copy — keep them identical
terraform -chdir=templates/workspace fmt -check
terraform -chdir=templates/devcontainer fmt -check
python3 -c "import yaml,glob; [yaml.safe_load(open(f)) for f in glob.glob('homepage/config/*.yaml')+['litellm/config.yaml']]"
```

`terraform validate` still needs a local init with the provider cache; run it when
a template changes. Shell functions need a `# @function` block and a Bats test
(`docs/project-conventions.md`).

## Pull requests

- Keep diffs small and focused; keep the architecture (Coder + LiteLLM +
  IPEX-LLM Ollama + Kasm) unless the change needs a real reason to diverge.
- No model weights, no `.env`, no real passwords / API keys / LAN IPs in any file.
- No CI that downloads models: this repo has no pipeline that pulls
  multi-gigabyte weights.

### Test on the stacks before you open

- Test a stack-affecting change on the **dev stack** before opening the PR:
  `bazelisk run //scripts:dev-stack -- up` (README "Two stacks on one box"). It is
  a second compose project with its own name, volumes and host ports, so the
  stable instance keeps running while you test.

  - `--project-name evo-t1-coder-stack` addresses the production one instead, and
    `dev-stack` then names no env file, leaving that run on the `.env` beside the
    compose file.
- Test against the **stable** stack with `bazelisk run //scripts:prod-stack -- up`,
  which addresses the `evo-t1-prod` project by default (`PROD_PROJECT` on the
  `make` shim, or `--project-name`, names another; `evo-t1-coder-stack` is the
  project a stable stack brought up by hand lives under).

  - With both stacks up, the container-level CLIs (`pull-models`, `push-template`,
    `coder-agents`, `dashboard-password`) address the oldest matching container, so
    stop the dev stack first when a check has to run against it.

### One repository per workspace

- A workspace takes ONE repository by default. `--additional-repos` on
  `//scripts:new-workspace` (and the `additional_repos` template parameter it
  fills) exists for the case where a workspace genuinely needs siblings beside the
  primary clone; a change that adds another repository to a workspace without
  being asked for is a defect, not a convenience.

## Coverage

Two targets measure coverage instead of assuming it, and both are members of
`//:test-all`, so a pull request cannot land with either red:

```sh
bazelisk test //tests:shell_coverage   # every production shell function executed?
bazelisk test //tests:py_coverage      # every Python statement and branch?
bazelisk test //docs-site:unit_coverage # every docs-site function, and >=95% lines?
```

`//tests:shell_coverage` runs the whole Bats suite against an instrumented mirror
of the production shell (`tests/coverage/instrument.py`) and lists every function
whose body never ran. The replay runs the suites in parallel (`EVO_BATS_JOBS`,
default `nproc`), so its wall time scales with the runner's core count.

It exists because `//tests:shell_inventory` can only prove a function NAME appears
somewhere under `tests/` - a name inside a stub, a fixture or a quoted grep pattern
satisfies that gate while the function is never called. Write the test that
actually calls it.

`//tests:py_coverage` needs coverage.py, which is pinned in
`images/dev/tool-versions.env` and baked into the golden image; on a machine
without it the target says so and points at `//scripts:test-in-image`.

`//docs-site:unit_coverage` needs `docs-site/node_modules`, which the npm runner
installs on demand.

## Changing version pins

`images/dev/tool-versions.env` is the single source of truth for the workspace
image. `scripts/build-dev-image.sh` refuses to build if a pin has no matching
`ARG` in `images/dev/Dockerfile`, so add both sides of a new pin together.

| Pin | Where it lives | Gotcha |
|---|---|---|
| Docker client trio: `DOCKER_CLI_VERSION`, `BUILDX_VERSION`, `COMPOSE_VERSION` | `images/dev/tool-versions.env` | Two upstream spellings in one layer: download.docker.com and compose name their assets `x86_64`/`aarch64`, buildx uses `amd64`/`arm64`. The Dockerfile normalises `TARGETARCH` into both, so check each asset list rather than reusing one spelling across the three URLs - a wrong one is a 404 that aborts the layer, not a value you can spot in `docker --version` output. |
| Go tool pins | `images/dev/tool-versions.env` | `go install` wants the version as a suffix of the full package path (`.../cmd/protoc-gen-go@v1.36.12`); `module@version/cmd/tool` is rejected as a disallowed version string. |
| `DOCKER_CLI_VERSION` + the dind sidecar | `images/dev/tool-versions.env`, plus the `dind_image` tag in `templates/workspace/main.tf` and `templates/devcontainer/main.tf` | Same engine line as the per-workspace `docker:29.10.2-dind` sidecar: bump the two together. |

- Confirm the upstream asset exists before you commit a new version. A wrong
  download URL now fails the build (`curl -f`), which is the point - earlier
  revisions of the Dockerfile could swallow a 404 mid-`&&`-chain and ship an image
  with tools quietly missing, so keep every fetch `-fsSL --fail` and keep the
  version-print smoke checks at the end of each layer.
- GitHub release URLs are inconsistent about the leading `v` in the tag versus the
  asset name. Check the release's asset list rather than guessing:
  `gh release view <tag> -R <owner>/<repo>`.
- The Docker client layer must stay **client-only**. The smoke checks end with
  `test ! -x /usr/local/bin/dockerd` (plus `containerd`, `runc`, `docker-proxy`)
  because the static tarball ships all of them and unpacking it wholesale passes
  every positive check while putting a daemon in the image. The daemon belongs to
  the per-workspace `docker:29.10.2-dind` sidecar; keep those `test ! -x` guards
  when touching that layer.
- After editing pins, `bazelisk run //scripts:build-dev-image` and then
  `docker image inspect evo-t1-dev:latest` - the script proves the tag is in the
  local store, which is what the Coder docker provider needs to avoid a pull.
