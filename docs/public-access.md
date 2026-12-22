---
title: Public subdomains
description: Serving the same ten services on public names over real TLS, additively, with the LAN shape left intact.
tags: [public, tls, traefik, authelia, hermes, operate]
---

# Public subdomains

**What's on this page**

- The naming keys at a glance: compose key, URL key, and composed name per service
- The path a public request takes, from the browser to the container
- The naming rule, and what `auto` composes from the parts you set
- What `bootstrap.sh` changes when the names are set
- The Traefik file-provider config the other box needs, pasted as-is
- Checking the other machine (including the Hermes WebSocket), Authelia, and the two follow-ups left by hand

**What this enables**

- Exposing the stack without breaking the LAN routes anyone at home uses
- Telling a router problem apart from an Authelia problem when a name fails
- Putting the ten routers on the Traefik box without guessing its timeouts

The default shape is LAN-only.

`STACK_PUBLIC_HOSTS=auto` additionally serves the same ten services on public names over
real TLS, each name composed from the parts you set once. It is purely additive: every LAN
route keeps working.

The five services that arrived after the original names (dashboard, Coder, Kasm, LiteLLM,
Hermes) are Grafana, Infisical and the three always-on ones - NoteDiscovery, Anchor and
drawio. The observability backends behind Grafana (Prometheus, Loki, Tempo, Mimir) stay
unexposed, because [SECURITY.md](https://github.com/toxicoder/evo-t1-coder-stack/blob/main/SECURITY.md)
keeps metrics and logs off the LAN, let alone the WAN.

## Naming keys at a glance

The grammar is `[<service>-][<environment>-][<suffix>-]<base>`, always one label under
the zone: the operator sets the parts, never the composed strings. Every component but
the base is optional, and an empty one is dropped rather than left behind as a stray
hyphen. The parts:

| Key | Default | What it does |
| --- | --- | --- |
| `STACK_DOMAIN_BASE` | none: required | the zone the edge terminates TLS for; empty composes no public name and the stack stays LAN-only |
| `STACK_SUBDOMAIN_SUFFIX` | none: optional | this box's label, shared by every name; empty composes `<service>.<base>` |
| `STACK_ENV_LABEL` | empty for the stable stack; `dev` for a dev stack | goes on every name, **after** the service prefix |
| `STACK_PUBLIC_HOSTS` | empty (LAN-only) | `auto` composes the ten names; a comma-separated list is used verbatim |
| `STACK_PUBLIC_HOSTS_MODE` | empty unless the names were derived | `auto` records that the names are derived; leave it empty or the key keeps re-deriving |

Per service, the compose key, the URL key `bootstrap` fills, and the name the parts
compose. These are the example parts, `STACK_DOMAIN_BASE=example.com` and
`STACK_SUBDOMAIN_SUFFIX=mybox`; the zone and suffix are yours, so read the right-hand
column as a shape rather than a value:

| Service | Compose key (default) | URL key | Composed public name |
| --- | --- | --- | --- |
| Dashboard | `STACK_DASHBOARD_NAME` (empty: apex of what is left) | `STACK_DASHBOARD_URL` | `mybox.example.com` |
| Coder | `STACK_CODER_NAME` (`coder`) | `STACK_CODER_URL` | `coder-mybox.example.com` |
| Kasm | `STACK_KASM_NAME` (`kasm`) | `STACK_KASM_URL` | `kasm-mybox.example.com` |
| LiteLLM | `STACK_LITELLM_NAME` (`litellm`) | `STACK_LITELLM_URL` | `litellm-mybox.example.com` |
| Hermes | `STACK_HERMES_NAME` (`hermes`) | `STACK_HERMES_URL` | `hermes-mybox.example.com` |
| Grafana | `STACK_GRAFANA_NAME` (`grafana`) | `STACK_GRAFANA_URL` | `grafana-mybox.example.com` |
| Infisical | `STACK_INFISICAL_NAME` (`infisical`) | `STACK_INFISICAL_URL` | `infisical-mybox.example.com` |
| NoteDiscovery | `STACK_NOTEDISCOVERY_NAME` (`notediscovery`) | `STACK_NOTEDISCOVERY_URL` | `notediscovery-mybox.example.com` |
| Anchor | `STACK_ANCHOR_NAME` (`anchor`) | `STACK_ANCHOR_URL` | `anchor-mybox.example.com` |
| drawio | `STACK_DRAWIO_NAME` (`drawio`) | `STACK_DRAWIO_URL` | `drawio-mybox.example.com` |

The compose profiles, the flags, and the full derivation are in
[Getting the naming right](#getting-the-naming-right) and
[What `bootstrap` changes when the names are set](#what-bootstrap-changes-when-the-names-are-set).

## The path a public request takes

```text
browser
  |
  v
Cloudflare (orange-cloud proxy; WebSockets on by default)
  |
  v
Traefik (the other LAN server) -- TLS terminates here on *.example.com; Authelia middleware
  | plain HTTP, original Host header preserved
  v
nginx `router` sidecar (this box: the conf STACK_ROUTER_CONF names, published on :8080)
  | picks one upstream from the Host header
  v
the service container (homepage:3000 / coder:3000 / kasm:4443 / litellm:4000 /
  hermes:9120 / grafana:3000)
```

- TLS terminates at Traefik. The `router` sidecar holds no certificate.
- Cloudflare proxies the name (orange cloud) in front of Traefik. WebSockets are on
  there by default, which is what the Hermes Chat tab needs.
- The router's whole job is picking an upstream from the Host header, and an unmatched
  Host answers `421` rather than a guess, so a mistyped or rewritten Host fails loudly
  instead of landing in the wrong service. A rewritten Host matches no server block
  here, so it also arrives as `421`.
- Kasm is the only hop that speaks TLS to its origin. `proxy_ssl_verify` is off there
  because the certificate is the one Kasm's installer generates and reissues. Hermes,
  like Homepage, Coder and LiteLLM, is plain HTTP at the origin (`http://hermes:9120`).
- Nothing in this path replaces the LAN routes: `https://<lan-ip>/` still serves the
  dashboard on the self-signed cert, `https://<lan-ip>:3001` still serves Coder's
  own TLS listener, and `http://<STACK_LAN_HOST>:9120` still serves Hermes.
- A workspace **app** link (the **VS Code Web** button is the only app this stack still
  proxies) rides the coder row of that table. `coder_app.code_server` sets
  `subdomain = false`, so its URL keeps the `/@<owner>/<ws>.<agent>/apps/<slug>` path
  form and goes to `coder:3000` on its way to the editor on `localhost:13337` inside the
  workspace. A 502 on that link is an app-lane failure and `litellm-mybox.` took
  no part in it.
- Every `location` adds `X-Evo-Proxy` with the upstream name, and `always` is what
  makes it survive a 502. Read it beside `X-Coder-Request-Id`, which Coder's own proxy
  sets on an answered request: neither header means the request stopped at Traefik or
  Cloudflare, and `421` means the Host header matched no server block here.

## The composed names

These are what the example parts compose. The operator sets the parts, not these
strings: the grammar is `[<service>-][<environment>-][<suffix>-]<base>`, always ONE
label under the zone.

| Name | Router upstream |
|---|---|
| `mybox.example.com` | `homepage:3000` |
| `coder-mybox.example.com` | `coder:3000` - plain listener |
| `coder-dev-mybox.example.com` | `coder:3000` - the dev stack's own name |
| `kasm-mybox.example.com` | `https://kasm:4443` (`proxy_ssl_verify off`) |
| `litellm-mybox.example.com` | `litellm:4000` |
| `hermes-mybox.example.com` | `hermes:9120` |
| `grafana-mybox.example.com` | `grafana:3000` - the observability UI |
| `infisical-mybox.example.com` | `infisical:8080` - the vault, up only with `INFISICAL_ENABLED` |
| `notediscovery-mybox.example.com` | `notediscovery:8000` - the notes service |
| `anchor-mybox.example.com` | `anchor:3000` |
| `drawio-mybox.example.com` | `drawio:8080` - plain HTTP face |

The dev row is what `bazelisk run //scripts:dev-stack -- up` composes for the
`evo-t1-dev` project: that command applies `STACK_ENV_LABEL=dev` when neither the shell
nor the env file already sets a label, and only for that project, so
`--project-name evo-t1-review` gets none.

A label goes on every name, so that stack's dashboard is `dev-mybox.example.com`
too, and all ten need their own Traefik routers (see below).

`bazelisk run //scripts:prod-stack -- up` never invents a label.

Hermes is the same additive hop as the other four. Traefik forwards
`http://<this-box-lan-ip>:8080` with the original Host, and the router sends that
Host to `http://hermes:9120`.

The LAN URL `http://<STACK_LAN_HOST>:9120` stays. HTTP basic auth on the Webapp stays
too; Authelia is the extra public gate. See [hermes.md](hermes.md).

## Getting the naming right

### The parts that compose a name

`scripts/lib/domain.sh` owns the grammar and every part is normalized before it is
joined, so a value copied out of a browser bar cannot leak into an origin or a
`server_name`. The keys, what each one defaults to, and the composed names are the
tables under [Naming keys at a glance](#naming-keys-at-a-glance); the behavior worth
knowing:

- The nine `STACK_*_NAME` keys are the service prefixes. `STACK_GRAFANA_NAME`
  names the observability UI only: the metrics backends it fronts get no key of
  their own, and stay unexposed. `STACK_DASHBOARD_NAME` is empty by default,
  which puts the dashboard on the apex of whatever is left: the suffix when one is
  set, the bare zone when there is none.
- `STACK_INFISICAL_NAME` is one of the two prefixes behind a compose
  profile - `STACK_GRAFANA_NAME` is the other, whose `grafana` service sits under
  `profiles: ["observability"]`. The three newest prefixes are the opposite case:
  `notediscovery`, `anchor` and `drawio` sit under no compose profile, so all three are up
  whenever the stack is, and all three names compose.
  - The vault's three containers start only under `profiles: ["secrets"]`, which
    `INFISICAL_ENABLED` (off as shipped) selects, so a stack with the flag off has no vault
    behind that name and answers `502`.
  - `domain.sh` reads no flag for either of them, so both names still compose and still
    reach `HOMEPAGE_ALLOWED_HOSTS`, which is the safer half of that trade.
  - The router sends it to `http://infisical:8080` - the container port, not the published
    one - and the mapping is `${INFISICAL_PORT:-8182}:8080`, published plainly rather than
    loopback-bound for the same host-gateway reason the search lane gives for `:8181`.
- `STACK_ENV_LABEL` is empty for the stable stack and sits **after** the service prefix.
  Two reasons: the one-label rule below rules the dotted form out anyway, and
  `classify_public_entry` in `scripts/lib/bootstrap.sh` routes an entry by its service
  prefix, so `coder-dev-box.example.com` is Coder while `dev-coder-box.example.com`
  falls through to the dashboard.
- `STACK_DOMAIN_BASE` is required and `STACK_SUBDOMAIN_SUFFIX` is not. Neither ships a
  default, so `domain.sh` composes nothing from a checkout that names no zone and the
  stack stays LAN-only, which is a handled path rather than a broken one. The suffix is
  the part an operator most often leaves empty, and both shapes are first class: the join
  drops every empty part, so nothing leaves a stray hyphen behind. The table under this
  list is what each shape composes.
- **A zone-less-suffix deploy needs its own certificate for the apex.** The dashboard is
  the one name that lands on the bare apex when the suffix is empty, and a `*.<base>`
  wildcard covers exactly one label, so `*.example.com` matches `coder.example.com` and
  does NOT match `example.com` itself. With a suffix the same dashboard is
  `mybox.example.com`, one label under the zone, and the wildcard covers it. The
  `ERR_SSL_VERSION_OR_CIPHER_MISMATCH` the dotted form below produces is the same one
  label rule read from the other side: an apex name fails its handshake for want of a
  certificate, not for want of a route.
- The shape is load-bearing: each name is **one label under the zone**, and each service
  prefix joins it with a **hyphen**. A wildcard certificate covers exactly one label, so
  the dotted two-label form (`coder.mybox.`) has no certificate at the public edge:
  the browser aborts with `ERR_SSL_VERSION_OR_CIPHER_MISMATCH` and Traefik never sees the
  request. Measured on this box - `coder-mybox.example.com` completes the handshake
  with the zone's `*.example.com` cert, while the dotted form fails with a TLS alert 40
  and presents no certificate at all.

The two shapes side by side. Both rows are what `public_hosts_default` prints for those
parts, composed rather than quoted. The middle column is the dashboard, and it is the one
name that lands on the bare apex in the lower row:

| Parts set | Dashboard | Coder | Coder on a dev stack |
| --- | --- | --- | --- |
| `example.com` + suffix `mybox` | `mybox.example.com` | `coder-mybox.example.com` | `coder-dev-mybox.example.com` |
| `example.com`, suffix empty | `example.com` | `coder.example.com` | `coder-dev.example.com` |

### The three states of `STACK_PUBLIC_HOSTS`

`STACK_PUBLIC_HOSTS` has three states, and only the middle one composes:

- empty is LAN-only;
- `auto` composes the ten names from the parts above;
- a comma-separated list is used verbatim, which is how you pin a name by hand (leave
  `STACK_PUBLIC_HOSTS_MODE` empty, or that key keeps re-deriving).

A part that cannot be a DNS label composes nothing: that service is left out of the list
rather than sent as an empty entry, and a missing zone keeps the whole stack LAN-only.

## What `bootstrap` changes when the names are set

`bazelisk run //scripts:bootstrap` derives:

- `STACK_DASHBOARD_URL`, which compose feeds to `HOMEPAGE_EXTERNAL_URL` so NextAuth
  builds its redirects and Secure cookie from the public origin;
- `STACK_CODER_URL` / `STACK_KASM_URL` / `STACK_LITELLM_URL` / `STACK_HERMES_URL` /
  `STACK_GRAFANA_URL`, the card `href`s. A `hermes-*` or `hermes.*` entry is what fills
  `STACK_HERMES_URL`. Compose copies that value into `HERMES_WEBAPP_PUBLIC_URL`, which
  the Webapp reads through the seed's `public_url` ref - the Host and Origin the Chat
  tab checks. The same prefix rule fills `STACK_GRAFANA_URL`
  from a `grafana-*` or `grafana.*` entry, and compose copies that into
  `HOMEPAGE_VAR_GRAFANA_URL`, the observability card's `href`;
- `STACK_INFISICAL_URL`, from a `infisical-*` or `infisical.*` entry, the vault card's
  `href`. Its badge reads down while `INFISICAL_ENABLED` is off, which is the flag
  saying so rather than a broken link;
- `STACK_NOTEDISCOVERY_URL` / `STACK_ANCHOR_URL` / `STACK_DRAWIO_URL`, from a
  `notediscovery-*`, `anchor-*` or `drawio-*` entry, the three cards' `href`s. None of the
  three sits behind a compose profile, so unlike the Grafana and Infisical cards there is
  no flag here that reads a badge down for a stack that never started the service;
- an upgraded `CODER_ACCESS_URL` (the public coder name);
- an extended `HOMEPAGE_ALLOWED_HOSTS` - homepage validates the incoming Host against
  that exact-match list, so an unlisted name fails its host check;
- a Coder certificate whose DNS SANs now carry the public names alongside the existing
  ones. The LAN cert keeps working; in public mode the browser never sees it, since
  Traefik presents real ones;
- `STACK_PUBLIC_HOSTS_MODE=auto`, which records that the names are derived. Under `auto`
  the parts are the source of truth and `STACK_PUBLIC_HOSTS` is output only, so a list
  edited by hand there is ignored and bootstrap prints a `note:` naming the key to
  clear. It clears itself on the LAN-only and explicit-list paths;
- the router's vhost table, whose token set is exactly the ten vhosts it answers
  (`__EVO_HOST_INFISICAL__`, `__EVO_HOST_NOTEDISCOVERY__`, `__EVO_HOST_ANCHOR__` and
  `__EVO_HOST_DRAWIO__` among them: a name that will not compose refuses the render
  rather than writing half a table): `proxy/router.conf.template` is rendered into
  `proxy/router.gen.conf` (gitignored) and `STACK_ROUTER_CONF=router.gen.conf` is
  written, because compose mounts `./proxy/${STACK_ROUTER_CONF:-router.conf}`.

  The `warn_missing_router_hosts` check runs against that rendered file, so a name the
  table does not answer is reported before the recreate rather than as a `421` after
  it.

Set the naming parts in `.env` and put `auto` in `STACK_PUBLIC_HOSTS` (`.env.sample`
documents every part and shows the explicit-list shape beside it), and in
`dev-stack.env` too when a dev stack runs beside the stable one.

Then re-run `bootstrap` and recreate the stack you switched. The commands are in the
[README](https://github.com/toxicoder/evo-t1-coder-stack/blob/main/README.md#public-subdomains-optional).

## Traefik configuration

### The file to drop in

Nothing in this repo configures Traefik. This is the file the other box needs: drop it
in the directory that box's `providers.file.directory` watches and Traefik picks it up
without a restart.

The shape below is the one Traefik v2 and v3 both read; the entryPoint name, the
certificate and the middleware name have to match what that box already defines, so treat
those three as the values to align, not as new requirements.

```yaml
# evo-t1.yml -- file-provider dynamic config for the EVO-T1 stack.
# Replace <this-box-lan-ip> with the LAN address of this box.
http:
  routers:
    evo-t1-dashboard:
      rule: "Host(`mybox.example.com`)"
      entryPoints: [websecure]
      service: evo-t1-router
      middlewares: [authelia@file]
      tls: {}
    evo-t1-coder:
      rule: "Host(`coder-mybox.example.com`)"
      entryPoints: [websecure]
      service: evo-t1-router
      middlewares: [authelia@file]
      tls: {}
    evo-t1-kasm:
      rule: "Host(`kasm-mybox.example.com`)"
      entryPoints: [websecure]
      service: evo-t1-router
      middlewares: [authelia@file]
      tls: {}
    evo-t1-litellm:
      rule: "Host(`litellm-mybox.example.com`)"
      entryPoints: [websecure]
      service: evo-t1-router
      # No Authelia on this one, on purpose: LiteLLM authenticates from the
      # Authorization header, and header-carried API traffic cannot pass an
      # interactive sign-in. LITELLM_MASTER_KEY is the credential here.
      tls: {}
    evo-t1-hermes:
      rule: "Host(`hermes-mybox.example.com`)"
      entryPoints: [websecure]
      service: evo-t1-router
      middlewares: [authelia@file]
      tls: {}
    evo-t1-grafana:
      rule: "Host(`grafana-mybox.example.com`)"
      entryPoints: [websecure]
      service: evo-t1-router
      # Grafana answers its own login form, so it gets the interactive policy the
      # dashboard and Coder get rather than the LiteLLM bypass. The admin password is a
      # second gate, not a substitute for this one: the name serves the metrics bundle.
      middlewares: [authelia@file]
      tls: {}
    evo-t1-infisical:
      rule: "Host(`infisical-mybox.example.com`)"
      entryPoints: [websecure]
      service: evo-t1-router
      # The vault signs its own login, so it gets the interactive policy the dashboard
      # and Coder get. The flag is the other gate: with INFISICAL_ENABLED off the
      # profile never starts and this router serves a 502 from this box's vhost table.
      middlewares: [authelia@file]
      tls: {}
    evo-t1-notediscovery:
      rule: "Host(`notediscovery-mybox.example.com`)"
      entryPoints: [websecure]
      service: evo-t1-router
      # NoteDiscovery's own login is on as shipped, so it gets the interactive policy the
      # dashboard and Coder get. The password is a second gate, not a substitute.
      middlewares: [authelia@file]
      tls: {}
    evo-t1-anchor:
      rule: "Host(`anchor-mybox.example.com`)"
      entryPoints: [websecure]
      service: evo-t1-router
      # Anchor carries an account per user and its signup is locked to review as
      # shipped, so it gets the interactive policy the dashboard and Coder get.
      middlewares: [authelia@file]
      tls: {}
    evo-t1-drawio:
      rule: "Host(`drawio-mybox.example.com`)"
      entryPoints: [websecure]
      service: evo-t1-router
      # drawio ships no login of its own, so on this router Authelia is not a second gate
      # but the only one: drop the middleware and the public name reaches the editor.
      middlewares: [authelia@file]
      tls: {}

  services:
    evo-t1-router:
      loadBalancer:
        # One backend for all ten names: the nginx `router` sidecar on this box,
        # which picks the upstream from the Host header. Never :9120, :3001 or
        # :4000 -- a router aimed at a container port skips this box's vhost
        # table and its Host header entirely.
        servers:
          - url: "http://<this-box-lan-ip>:8080"
        passHostHeader: true
        serversTransport: evo-t1-long

  serversTransports:
    evo-t1-long:
      forwardingTimeouts:
        # 0 = never cut a request off waiting for upstream response headers,
        # which is what a slow first token from LiteLLM needs.
        responseHeaderTimeout: "0s"
        # One transport for every name at Kasm's floor; see the timeouts below.
        idleConnTimeout: "3600s"
```

### The lines that have to match

- `passHostHeader: true` is the line that makes this work at all. Without it Traefik
  sends the upstream URL's host, no `server_name` matches, and this box answers `421`.
- **A published dev stack needs its own routers here.** The `dev-stack.env` behind
  `bazelisk run //scripts:dev-stack` moves every published port by 10000 (the recipe is
  in the
  [README](https://github.com/toxicoder/evo-t1-coder-stack/blob/main/README.md#give-the-dev-stack-its-own-ports)),
  so that stack's `router` answers on `18080` (`STACK_PROXY_HTTP_PORT` default 8080) and
  its names carry the environment label
  (`coder-dev-mybox.example.com`).
  - A dev name is a different `Host` rule and a different backend port: add a router per
    dev name to the file above aimed at `http://<this-box-lan-ip>:18080`, and the DNS
    records for those names have to exist too, or the browser fails before this box is
    ever asked.
- `authelia@file` is a placeholder for the Authelia middleware that box already
  declares. Name it exactly as that box names it - a middleware created by labels is
  `authelia@docker`, and a name Traefik cannot resolve fails the router rather than
  serving it unauthenticated. Every name carries it except LiteLLM, which must not: it
  authenticates from the `Authorization` header. drawio is the one name with no login of
  its own upstream, so on that router Authelia is not a second gate but the only one.
- `tls: {}` means "serve whatever certificate matches the SNI", which is the zone's
  `*.example.com` pair. Add `tls: { certResolver: <name> }` if that box issues through
  an ACME resolver instead. SNI has to be the public name itself - the wildcard covers
  exactly one label, which is why the hyphenated one-label form is the only one that
  handshakes.

### Timeouts and WebSockets

- **WebSockets need nothing here.** Traefik forwards `Upgrade` and `Connection`
  as-is; there is no `protocol: websocket` to set and no middleware to add. The Hermes
  Chat tab's `/api/pty` and `/api/ws` open on that alone. They fail only when
  something in between drops the upgrade, and Cloudflare has WebSockets on by
  default, so the usual suspect is an Authelia middleware configured to buffer.
- **Timeouts.** `proxy/router.conf` on this box already holds per-service read
  timeouts - dashboard 60s, coder, hermes, grafana and infisical 300s, LiteLLM 600s,
  Kasm 3600s - so Traefik must not be the shorter link. One transport for all ten at
  `3600s` is the simple choice because Kasm needs that floor anyway.
  - To cap each tier separately, declare one `loadBalancer` service per tier, each
    pointing at the same `http://<this-box-lan-ip>:8080` with `passHostHeader: true` and
    its own transport (`evo-t1-coder` / `evo-t1-hermes` / `evo-t1-grafana` /
    `evo-t1-infisical` at `300s`, `evo-t1-litellm` at `600s`, `evo-t1-kasm` at `3600s`),
    and point each router at its own service.
  - If a session dies at about a minute with the page still loaded, check the
    client-facing side too: an entryPoint's `transport.respondingTimeouts.readTimeout`
    (default 60s) and `idleTimeout` (default 180s) apply to the browser-to-Traefik hop.

### What stays LAN-only

- SearXNG is deliberately absent. It stays LAN-only on `:8181`, which is where the
  workspaces reach it through `host.docker.internal`; putting it behind Traefik would
  expose a search box that has no authentication of its own.

## Checking the other machine

This repo cannot verify any of it; check it on the Traefik box.

1. A router per name pointing at `http://<this-box-lan-ip>:8080`, including
   `hermes-mybox.example.com` and `grafana-mybox.example.com`. That backend
   is `:8080` with the original Host, the same as the other names - not `:9120` and not
   `:3005`. A router aimed at a container port skips this
   box's vhost. The file in [Traefik configuration](#traefik-configuration) is that
   config; diff what the box runs against it.
2. The original Host header preserved - a rewritten one comes back as `421`.
3. Any authentication as the Traefik router's middleware. Authelia already fronts
   `hermes-mybox.example.com` (the name 302s), the same interactive policy as
   the homepage and Coder names, and `grafana-mybox.example.com` belongs behind
   that same policy: Grafana is an interactive login, not an API endpoint, and the name
   fronts the metrics bundle.
     - The sidecar forwards what it receives and authenticates nothing, so a name whose
       router skips the auth middleware reaches its container the same way the LAN does.
     - The app path is behind that policy like the rest of its name, so an expired session
       surfaces there too.
4. DNS records for all ten names, each one label deep and Cloudflare-proxied (orange
   cloud). WebSockets are on there by default. A missing record shows up as a DNS
   error, a rewritten Host as `421`. Homepage, Coder, Kasm and LiteLLM resolve
   that way and complete the TLS handshake, checked from this box; the Hermes
   name is the same zone and the same proxy. The Grafana, Infisical, NoteDiscovery,
   Anchor and drawio records are new with their names and have not been measured from
   this box, so check them there.
5. WebSocket `Upgrade` forwarded by Traefik and Authelia on the Hermes router. The
   Chat tab uses `/api/pty` and `/api/ws`, and Hermes sends a keepalive every 20
   seconds. A proxy that drops `Upgrade` loads the page and then fails the tab.

## Authelia

- `https://mybox.example.com/`, `coder-mybox.example.com`,
  `kasm-mybox.example.com`, `hermes-mybox.example.com`,
  `grafana-mybox.example.com` and `infisical-mybox.example.com` 302 to
  `https://authelia.example.com/`. Homepage, Coder, Kasm, Hermes, Grafana and Infisical
  are interactive sessions, and the Hermes policy is already in place.
  - Covering a newly named host is an Authelia-side config choice; nothing here adds or
    requires a policy, so the Grafana, Infisical, NoteDiscovery, Anchor and drawio
    policies are the ones this box cannot assume exist.
  - Hermes is not an API bypass: it stays behind that interactive policy, and after
    Authelia it asks for its own HTTP basic auth. Both prompts on the public URL are
    expected.
  - Grafana and Infisical are the same shape: Authelia first, then each one's own login.
- Put LiteLLM behind it and every client breaks: LiteLLM authenticates from the
  `Authorization` header, and header-carried API traffic cannot pass an interactive
  sign-in. Either leave `litellm-mybox` outside any policy or add an explicit
  bypass - and then `LITELLM_MASTER_KEY` is the only credential in front of an
  endpoint that went from LAN-only to reachable WAN-wide (see
  [SECURITY.md](https://github.com/toxicoder/evo-t1-coder-stack/blob/main/SECURITY.md)).
- The redirect rule is Accept-shaped, and that is what makes a dead session read as a
  bad password inside a gated app. An HTML navigation gets a followable `302` to the
  sign-in page; an XHR whose `Accept` names JSON - Kasm's `POST /api/authenticate` is
  the measured one - gets a bare `401` that only carries that same
  `Location: https://authelia.example.com/?rd=...&rm=POST` in a header no XHR follows,
  and Kasm renders any `401` from `/api/authenticate` as invalid credentials. The
  `no-store` the kasm vhost sets on `/` and `/index.html` in `proxy/router.conf` is what
  makes a plain reload recover: each load revalidates through Authelia, so the dead
  session becomes that followable `302` instead of a cached page posting into it.
  Hashed bundles and fonts keep their long cache.
- A browser fetches a PWA manifest without cookies, so
  `kasm-mybox.example.com/api/basemanifest/manifest.webmanifest` is challenged on
  every load, signed in or not: Authelia 302s it to its own sign-in page, the answer
  comes back cross-origin with no `Access-Control-Allow-Origin`, and the console shows a
  CORS error. Cosmetic, and it costs only the install prompt. A bypass rule on the
  Authelia side for that exact path (plus the `/img/` icons if the install prompt is
  wanted) is an Authelia-side choice like every other one here, and nothing in this repo
  requires it.
- Workspace agents never reach Authelia either way. The template rewrites the agent URL
  to `http://host.docker.internal:3002`, the plain listener published through
  `CODER_AGENT_TUNNEL_PORT`, so agent traffic stays on the box.

## Two follow-ups, both by hand

1. Workspaces created before public mode existed need a template re-push plus a
   restart, to pick up the template's `coder_agent_url` variable (default
   `http://host.docker.internal:3002`). That variable is what keeps agents dialing the
   local plain listener whatever the access URL says.
2. Kasm stores its connection endpoints in its own setup database (first-boot wizard or
   admin UI), so the endpoint has to change there too or streams keep dialing the LAN
   address.
