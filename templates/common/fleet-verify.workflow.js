/**
 * ---
 * name: fleet-verify
 * description: Map a change with parallel read-only explorers, implement it on the swarm lane, then have a panel of three independent skeptics on agent-review try to disprove the result
 * when_to_use: When one request needs a survey of the code, an edit, and an independent check that the edit actually holds - and you want the three phases placed on the local Spark lanes the stack pins rather than left on the session model.
 * phase: Map -- One read-only explorer per survey angle on agent-explore, the wave capped by args.limit (24 by default, three Spark boxes times the per-box PARALLEL of 8, from fleet_stream_count in scripts/lib/spark_recipe.sh, which bounds the streams the fleet can hold) and sent min(slots, ready tasks) wide, [subagents] max_concurrent in ~/.grok/config.toml capping the seats
 * phase: Implement -- One writer lands the change on the swarm lane
 * phase: Verify -- A panel of three skeptics (requirements, proof, adversary) is dispatched together on agent-review and reports each claim kept or broken
 * ---
 */

// Local lanes only. Every model id here is an alias in litellm/config.yaml over the three
// Spark boxes: agent-explore is the read/search lane (thinking low, session pin lifted, so a
// wave spreads over every box), agent-swarm is the fan-out lane (xhigh, pin lifted), and
// agent-review is the skeptic lane (xhigh, pin lifted). A cloud id would not resolve on this
// box, and a name the catalog does not carry makes the agent fail, so check
// `grok inspect` after editing an alias.

export default async function fleetVerify(args) {
  const goal = args?.query ?? args?.goal ?? "the change described in the current session";
  const question = args?.question ?? "where this is implemented, and what tests or gates cover it";
  // The map wave is as wide as the angles this run carries, capped by the caller's `limit`.
  // That cap is the fleet's stream count -- the Spark box count times the per-box PARALLEL
  // that recipe_parallel in scripts/lib/spark_recipe.sh reads off the recipe -- and it
  // bounds how many streams the fleet can hold, while the wave itself is min(slots, ready
  // tasks) wide: the ready tasks come from the ready set plan_check.py --ready returns, and
  // slots is the ceiling that caps them, [subagents] max_concurrent in
  // ~/.grok/config.toml, which bazelisk run //scripts:subagent-check prints. A workflow
  // cannot read the repo, so the figure ships as the literal
  // default the gate proves -- so a run nobody parameterised fills the fleet's streams, the
  // seat ceiling above still capping how many of them go out at once.
  const limit = Number.isFinite(Number(args?.limit))
    ? Math.max(1, Math.floor(Number(args?.limit)))
    : 24;
  const angles = (Array.isArray(args?.angles) && args.angles.length
    ? args.angles.map((angle) => String(angle))
    : ["where it lives in the code", "how it is tested and gated"]
  ).slice(0, limit);

  const notes = await Promise.all(
    angles.map((angle, i) =>
      host
        .agent(
          `Read-only survey. In this repository, find what matters for: ${goal}. Report ${angle}, ` +
            `as numbered claims, each with its file path and line. Cite path:line for every claim, ` +
            `say what you could not confirm, and write nothing.`,
          { label: `Map/angle-${i + 1}`, readonly: true, model: "agent-explore" },
        )
        .wait(),
    ),
  );

  const found = notes
    .filter((note) => note.status === "completed")
    .map((note) => note.text)
    .join("\n\n---\n\n");

  const build = await host
    .agent(
      `Land this change, keeping the diff as small as the request allows and matching the style of ` +
        `the files you touch: ${goal}\n\nWhat the survey found:\n\n${found}\n\n` +
        `Report the files you changed and the exact command that proves the change, with its output.`,
      { label: "Implement/change", model: "agent-swarm" },
    )
    .wait();

  // The independent pass is a panel: three angles dispatched in one turn and awaited
  // together, so the wall-clock cost stays one skeptic while three attack surfaces get covered.
  const skepticAngles = [
    { name: "requirements", focus: "every acceptance check the request stated or implied, each one reported kept or broken" },
    { name: "proof", focus: "the command the producer says proves the change - re-run it and report whether the artifact backs what the report claims" },
    { name: "adversary", focus: "ways to break it: regressions, edge and error states, and the path a feature flag takes when it is off" },
  ];

  const reports = await Promise.all(
    skepticAngles.map((skeptic) =>
      host
        .agent(
          `Independent skeptical review. You wrote none of this. Try to disprove the result of: ${goal}\n\n` +
            `The producer reported:\n\n${build.status === "completed" ? build.text : "(the implementer did not finish)"}\n\n` +
            `Your angle is ${skeptic.name}: ${skeptic.focus}. The other skeptics on this panel cover the ` +
            `rest, so stay on yours. Re-run the command the producer says proves the change - do not trust ` +
            `the report. Check the diff (` + "`git diff`" + `) for anything the request did not ask for. ` +
            `Speed the angle: if your tools include spawn_subagent, fan its units out to read-only mappers ` +
            `(one per unit - one per acceptance check, per command to re-run, per surface to break - three as ` +
            `the floor) and verify each mapper's report before you file a finding; if you cannot spawn, run the ` +
            `units yourself; the mappers run at depth 1 from the parent when the angle's harness withholds ` +
            `spawn_subagent - 2026-12-21 measurement, probe session 01a29a1a-62c8-7890-a4a0-e31c061de033. ` +
            `Default position: the claim is wrong until the artifact proves it. Report each claim kept or ` +
            `broken with path:line and the command you ran. Write nothing.`,
          {
            label: `Verify/${skeptic.name}`,
            readonly: true,
            model: "agent-review",
            schema: {
              type: "object",
              properties: {
                verdict: { type: "string", enum: ["kept", "broken", "mixed"] },
                findings: {
                  type: "array",
                  items: {
                    type: "object",
                    properties: {
                      claim: { type: "string" },
                      status: { type: "string", enum: ["kept", "broken", "unchecked"] },
                      evidence: { type: "string" },
                    },
                    required: ["claim", "status", "evidence"],
                  },
                },
              },
              required: ["verdict", "findings"],
            },
          },
        )
        .wait(),
    ),
  );

  // A panel member that did not finish is reported as unchecked, never dropped.
  const panels = reports.map((report, i) =>
    report.status === "completed" && report.structured
      ? report.structured
      : { verdict: "unchecked", findings: [{ claim: `the ${skepticAngles[i].name} skeptic did not return a verdict`, status: "unchecked", evidence: report.status }] },
  );
  const verdict = panels.some((panel) => panel.verdict === "broken")
    ? "broken"
    : panels.some((panel) => panel.verdict === "mixed")
      ? "mixed"
      : panels.every((panel) => panel.verdict === "kept")
        ? "kept"
        : "unchecked";
  const findings = panels.flatMap((panel) => panel.findings);

  const broken = findings.filter((f) => f.status !== "kept");
  const lines = [`verdict: ${verdict}`, `broken or unchecked: ${broken.length}`];
  for (const f of broken) {
    lines.push(`- [${f.status}] ${f.claim} (${f.evidence})`);
  }
  return lines.join("\n");
}

// Canonical source: templates/common/fleet-verify.workflow.js in evo-t1-coder-stack -- change the seed
// there and re-materialize this copy; editing the copy in a home invites restoration.
// managed-by: evo-t1-coder-stack
