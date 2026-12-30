---
name: drawio-diagrams
description: "Draw diagrams through the stack's drawio MCP lane: write draw.io XML, CSV or Mermaid, hand the operator a link at the LAN instance compose already runs, and keep the diagram itself as a file in the repository. Use when asked for an architecture, flow, sequence, ER, network, or org diagram."
---

<!-- managed-by: evo-t1-coder-stack -- stack-seeded. To take this copy over, edit it
     and delete this marker line: a marker-free file is user-owned, and the seeder
     leaves it alone unless you pass --force. Deleting the file is undone - the
     workspace boot writes it again whenever it is absent. -->

# Draw.io diagrams

## What the lane is, and the one fact that shapes everything below

One MCP server named `drawio`, declared in this workspace's `~/.grok/config.toml`
and baked into the golden image: npm `@drawio/mcp` at the exact pin
`DRAWIO_MCP_VERSION=1.15.5` (`images/dev/tool-versions.env:102`), installed at
`/opt/npm-global/bin/drawio-mcp` and symlinked to `/usr/local/bin/drawio-mcp`
(`images/dev/Dockerfile:408`, `:611`). Launching it by absolute path is what
keeps the first boot off the npm registry, so never reach for `npx` here. It is
a stdio server with no database, no history and no upload step. The editor it
drives is the stack's own `jgraph/drawio:33.0.7` service
(`docker-compose.yml:896-913`), which has no volume and no login; the dashboard
card says the same in one line, "diagrams stored in the user's browser or their
own cloud, nothing on this box" (`homepage/config/services.yaml:651-653`).

So nothing you make is kept anywhere. A link is not a copy, and a tab you close
loses the diagram. Two habits follow, and they are the whole skill: you keep the
diagram as a file, and you never present a link as storage.

## The tools

They reach you as `drawio__<tool>`; the profile's allowlist carries a
`MCPTool(drawio__*)` entry beside the searxng and context7 ones
(`templates/workspace/grok-config.toml.tftpl:1005-1006`).

| tool | takes | gives back |
| - | - | - |
| `open_drawio_xml` | `content` (draw.io XML); optional `lightbox`, `dark`, `postLayout: "elk"`, `direction`, `routing: "libavoid"` | the link, as the first line of the result |
| `open_drawio_csv` | `content` (CSV) | the link, diagram in a `#create=` fragment |
| `open_drawio_mermaid` | `content` (Mermaid syntax) | the link, also `#create=` |
| `get_drawio_reference` | `format: "xml"` or `"mermaid"` | the package's full generation reference |
| `search_shapes` | `query` (space-separated keywords), `limit` (default 10, max 50) | ready-to-use style strings from the ~10,000 shape library |
| `create_drawio_file` | `path` (must end in `.drawio`, its folder must exist), `content`, the same layout options | writes a NEW file; it never replaces one |
| `list_pages` | `path` | `[{index, id, name, approxSizeBytes}]` for every page |
| `get_page` | `path`, `page` | that page's `mxGraphModel` XML |
| `set_page` | `path`, `page`, `content` | replaces that one page; the others stay untouched |

`get_editor_selection` is absent on purpose. It is advertised only when
`DRAWIO_LIVE_EDITOR=on`, and this stack does not set that key, so a tool call
naming it fails rather than returning an empty selection.

Call `get_drawio_reference` with `format: "xml"` once per session before your
first diagram, and read what it returns: it carries the edge routing, container,
layer and metadata rules this file only summarises. For a Mermaid diagram, the
same call with `format: "mermaid"` is the reference to read instead.

## The XML you write

The rules below are the package's own condensed reference (`shared/xml-essentials.md`
in `jgraph/drawio-mcp`, the file the `open_drawio_xml` description summarises).
Write to them and the diagram renders; improvise the geometry and it does not.

- Skeleton, one page: `<mxGraphModel adaptiveColors="auto"><root><mxCell id="0"/>`
  `<mxCell id="1" parent="0"/>` then your cells `</root></mxGraphModel>`. Every id
  unique. No XML comments anywhere.
- Vertex: `<mxCell id="a" value="Label" style="rounded=1;whiteSpace=wrap;html=1;"`
  `vertex="1" parent="1"><mxGeometry x="40" y="40" width="140" height="60"`
  `as="geometry"/></mxCell>`.
- Edge: `<mxCell id="e1" style="edgeStyle=orthogonalEdgeStyle;rounded=1;html=1;"`
  `edge="1" source="a" target="b" parent="1"><mxGeometry relative="1"`
  `as="geometry"/></mxCell>`. Never self-closing, and no waypoints or
  `exitX`/`entryX`: the editor files an edge at the nearest common ancestor of
  its terminals, so `parent="1"` on every edge is correct even inside containers.
- Labels: `html=1` in every style, HTML escaped inside `value`
  (`&lt;b&gt;Name&lt;/b&gt;&lt;br&gt;detail`), and a line break is `<br>`, never
  a newline character.
- Grid instead of layout math: `x = col*180 + 40`, `y = row*120 + 40`, one node
  per cell, 140x60 boxes and 140x80 diamonds.
- Shapes: `rhombus` for a decision, `ellipse`, `shape=cylinder3` for a database,
  `text` for a caption.
- Containers: `swimlane;startSize=24;` for a titled one, `group;` for an
  invisible one; children set `parent="<id>"` with coordinates relative to it.
  An edge's parent is the innermost container holding both of its ends, else `1`.

A multi-page file is an `<mxfile>` with one `<diagram>` per page; a single page
is one bare `<mxGraphModel>`. `create_drawio_file` and `get_page`/`set_page`
accept both, and address a page by zero-based index, exact name, or the id
`list_pages` returned.

## What leaves this box, and what does not

The diagram itself does not leave as an upload. The server compresses it and
puts it in the URL fragment - `#R` for XML, `#create=` for Mermaid and CSV - and
draw.io rebuilds it in the browser. What does leave, and why each is configured
the way it is:

- `DRAWIO_BASE_URL` is the LAN instance, rendered from `DRAWIO_PORT` by
  `scripts/push-template.sh:763-772` (`http://host.docker.internal:8185` on the
  default port). The compiled-in default is `https://app.diagrams.net/`, which
  is off this stack. This key steers where the browser opens. It stops no egress.
- `DRAWIO_ICON_SERVICE_URL = "off"` skips the icon supplement inside
  `search_shapes`, the one outbound call that carries content: the query text.
  `off`, `none`, `0` and `false` all resolve to no icon service.
- `DRAWIO_BROWSER = "off"` suppresses the browser spawn, which is right for a
  headless session. The link still comes back as the first line of the result,
  so you keep something to hand the operator.
- Residual egress, documented and NOT overridden: `viewer.diagrams.net` (the
  libavoid bundle at install, the ELK bundle on the first `postLayout: "elk"`),
  `cdn.jsdelivr.net/gh/jgraph/drawio-mcp@main` (the shape index, on the first
  `search_shapes`), and `icons.diagrams.net` (the query text, which the key
  above turns off). The first two have no `off` sentinel: a non-http value is
  read as a local file path and the package ships no such file, so overriding
  them breaks a tool instead of closing a call. Do not try.
- `search_shapes` is also the only tool that can bake `https://app.diagrams.net/`
  into an `image=` style, and it has no env override. Prefer the built-in
  shapes. When a diagram genuinely needs an `image=` style, say so in your reply
  rather than letting the operator find it in the XML.

No telemetry, no analytics and no update check ship in the package, and there is
no auth concept in it at all - do not go looking for a token to set, and never
put one in a diagram.

Never put a credential, a token, an internal hostname or address, or a customer
name into diagram text. The link is a string an operator pastes into a browser
or a chat window, and the diagram rides inside it.

## Keep the diagram where it can be reviewed

For anything the operator will look at twice, write the file:

    create_drawio_file(path="docs/architecture.drawio", content="<mxGraphModel>...")

Then change it with `get_page` and `set_page` rather than rewriting the whole
file, and `list_pages` first when the file has more than one page. Pages are
saved uncompressed, the way draw.io saves them, so the file diffs cleanly in git
- which is the reason to prefer a committed `.drawio` over a link in a commit
message. The path has to be absolute or relative to the folder the server runs
in, its parent folder has to exist, and an existing file is refused, not
overwritten.

Answer the ask you were given: "show me the diagram" is the XML in your reply
plus the link; "save it with the project" is the file plus its path.

## How an operator views a diagram

- LAN, the default: `http://<stack host>:8185`. `DRAWIO_PORT` (`.env.example:1241`)
  is the host port compose publishes (`docker-compose.yml:909`).
- Public: `STACK_DRAWIO_URL` (`.env.example:1268`), which `scripts/bootstrap.sh:494-496`
  writes when `STACK_PUBLIC_HOSTS` names drawio (`:384`). The public name itself
  is composed by `scripts/lib/domain.sh:274` from `STACK_DRAWIO_NAME`
  (`.env.example:1254`, default `drawio`) and rides the router on `:8080`
  (`proxy/router.conf:353-369`).
- The dashboard carries the card (`homepage/config/services.yaml:648-654`), with
  `http://drawio:8080/` as its badge.
- There is no login upstream of it. The router edge is the front door, so name
  that before you point an operator at the public address.

## Proving the lane, and parking it

`bazelisk run //scripts:mcp-check` judges every declared lane, this one included
(`scripts/mcp-check.sh:126` names drawio in its default lane list, and
`scripts/lib/mcp_lane_report.py:78` is the entry that reads `DRAWIO_BASE_URL` as
this lane's key). Run it from a workspace whose config was rendered after the
lane landed: a workspace that booted earlier reports the block as not declared,
which is a stale profile rather than a broken stack. A restart is the fix and
`refresh-configs` is not - `~/.grok/config.toml` is deliberately absent from the
reseed set (`scripts/lib/config_seed.sh:85-87`), because it renders per
workspace and a shared reseed of it is what the per-workspace profile removes.

Park the lane with `DRAWIO_MCP=false` in the stack's `.env` (`.env.example:148`)
and re-push: `scripts/push-template.sh:749-751` relays it to
`--var drawio_mcp=false`, and the `[mcp_servers.drawio]` block then renders
nowhere. When the tools are not declared, do not retry them and do not launch a
server of your own: say the lane is parked and name the key that parks it.
