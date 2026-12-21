/**
 * ---
 * name: implement-reviewed
 * description: Map a change with parallel read-only explorers, implement it on the swarm lane, have a panel of three independent skeptics on agent-review try to disprove the result, then run one bounded fix round
 * when_to_use: When a change should land checked rather than trusted - survey, bounded diff, a skeptic that re-runs the producer's own proof command, one repair round. Without args.verify the writer names the proof and the skeptic challenges that choice.
 * phase: Map -- One read-only explorer per survey angle on agent-explore, the wave capped by args.limit (24 by default, from fleet_stream_count in scripts/lib/spark_recipe.sh); that stream count bounds how many streams the fleet holds at once, while the wave itself is min(slots, ready tasks) wide -- ready tasks is the ready set plan_check.py --ready returns, and slots is the ceiling that caps it, [subagents] max_concurrent in ~/.grok/config.toml, printed by bazelisk run //scripts:subagent-check
 * phase: Implement -- One writer lands the change on the swarm lane
 * phase: Verify -- A panel of three skeptics (requirements, proof, adversary) is dispatched together on agent-review and reports each claim kept or broken
 * phase: Fix -- One writer repairs the broken findings and the panel runs once more, capped at one round
 * ---
 */

// Local lanes only. Every model id here is an alias in litellm/config.yaml over the three
// Spark boxes: agent-explore is the read/search lane (thinking low, session pin lifted, so a
// wave spreads over every box), agent-swarm is the fan-out lane (xhigh, pin lifted), and
// agent-review is the skeptic lane (xhigh, pin lifted). A cloud id would not resolve on this
// box, and a name the catalog does not carry makes the agent fail, so check
// `grok inspect` after editing an alias.

export default async function implementReviewed(args) {
  const goal = args?.goal ?? args?.query ?? "the change described in the current session";
  const question = args?.question ?? "where this is implemented, and what tests or gates cover it";
  const proof = args?.verify ?? "";
  // The map wave is as wide as the angles this run carries, capped by the caller's `limit`.
  // That cap defaults to the fleet's stream count: the Spark box count times the per-box
  // PARALLEL that recipe_parallel in scripts/lib/spark_recipe.sh reads off the recipe. That
  // stream count bounds how many streams the fleet holds at once, while the wave itself is
  // `min(slots, ready tasks)` wide: `ready tasks` is the ready set `plan_check.py --ready`
  // returns, and `slots` is the ceiling that caps it -- `[subagents] max_concurrent` in
  // `~/.grok/config.toml`, printed by `bazelisk run //scripts:subagent-check`. A workflow
  // cannot read the repo, so the stream count ships as the literal below -- the shipped
  // default the gate proves -- so a run nobody parameterised fills the fleet, not two seats.
  const limit = Number.isFinite(Number(args?.limit))
    ? Math.max(1, Math.floor(Number(args?.limit)))
    : 24;
  const angles = (Array.isArray(args?.angles) && args.angles.length
    ? args.angles.map((angle) => String(angle))
    : ["where it lives in the code", "how it is tested and gated"]
  ).slice(0, limit);
  const gaps = [];

  // An agent that did not finish is reported as unchecked, never dropped.
  const said = (reply, who) => {
    if (reply.status === "completed") return reply.text;
    gaps.push(`- [unchecked] ${who} did not finish: ${reply.status}`);
    return null;
  };
  const findingLine = (f) => `- [${f.status}] ${f.claim} (${f.evidence})`;
  const checkedOf = (report) =>
    report.status === "completed" && report.structured
      ? report.structured
      : { verdict: "unchecked", findings: [{ claim: "the skeptic did not return a verdict", status: "unchecked", evidence: report.status }] };

  const notes = await Promise.all(
    angles.map((angle, i) =>
      host
        .agent(
          `Read-only survey. Answer this for the change below: ${question}\n\nThe change: ${goal}\n\n` +
            `Your angle is ${angle}; another explorer takes a different one, so stay on yours. Report ` +
            `numbered claims, each with its file path and line. Cite path:line for every claim, say what ` +
            `you could not confirm, and write nothing.`,
          { label: `Map/angle-${i + 1}`, readonly: true, model: "agent-explore" },
        )
        .wait(),
    ),
  );
  const answers = notes.map((note, i) => said(note, `survey angle ${i + 1} (${angles[i]})`));
  const found = answers.filter(Boolean).join("\n\n---\n\n");

  const build = await host
    .agent(
      `Land this change, keeping the diff to exactly what the request asks for and matching the style ` +
        `of the files you touch: ${goal}\n\nWhat the survey found:\n\n${found}\n\n` +
        (proof
          ? `Prove it with this command and quote its output: ${proof}`
          : `Name the one command that proves this change, run it, and quote its output.`) +
        `\n\nReport the files you changed.`,
      { label: "Implement/change", model: "agent-swarm" },
    )
    .wait();
  const buildText = said(build, "implementer") ?? "(the implementer did not finish)";

  const schema = {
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
  };

  // No proof command was pinned, so the skeptic is told to challenge the one the writer chose.
  const challenge = proof
    ? ""
    : "Nobody was given the proof command, so the producer chose it - challenge that choice and run a stronger one. ";

  // The independent pass is a panel: three angles dispatched in one turn and awaited
  // together, so the wall-clock cost stays one skeptic while three attack surfaces get covered.
  const skepticAngles = [
    { name: "requirements", focus: "every acceptance check the request stated or implied, each one reported kept, broken, or unchecked" },
    { name: "proof", focus: "the command the producer says proves the change - re-run it and report whether the artifact backs what the report claims" },
    { name: "adversary", focus: "ways to break it: regressions, edge and error states, and the path a feature flag takes when it is off" },
  ];

  // One verdict for the panel: any member that breaks it breaks the run, a mixed member keeps it mixed.
  const panelOf = (reports) => {
    const panels = reports.map(checkedOf);
    const verdict = panels.some((panel) => panel.verdict === "broken")
      ? "broken"
      : panels.some((panel) => panel.verdict === "mixed")
        ? "mixed"
        : panels.every((panel) => panel.verdict === "kept")
          ? "kept"
          : "unchecked";
    return { verdict, findings: panels.flatMap((panel) => panel.findings) };
  };

  const askPanel = (text, extra, suffix) =>
    Promise.all(
      skepticAngles.map((skeptic) =>
        host
          .agent(
            `Independent skeptical review. You wrote none of this. Try to disprove the result of: ${goal}\n\n` +
              `The producer reported:\n\n${text}\n\nRe-run the command the producer says proves the change - ` +
              `do not trust the report. Check the diff (` + "`git diff`" + `) for anything the request did not ` +
              `ask for. ${extra}Your angle is ${skeptic.name}: ${skeptic.focus}. The other skeptics on this ` +
              `panel cover the rest, so stay on yours. Speed the angle: if your tools include spawn_subagent, ` +
              `fan its units out to read-only mappers (one per unit - one per acceptance check, per command to ` +
              `re-run, per surface to break - three as the floor) and verify each mapper's report before you ` +
              `file a finding; if you cannot spawn, run the units yourself; the mappers run at depth 1 from the ` +
              `parent when the angle's harness withholds spawn_subagent - 2026-12-21 measurement, probe session ` +
              `01a29a1a-62c8-7890-a4a0-e31c061de033. Default position: the claim is wrong until the ` +
              `artifact proves it. Report each claim kept, broken, or unchecked with path:line and the ` +
              `command you ran. Write nothing.`,
            { label: `Verify/${skeptic.name}${suffix}`, readonly: true, model: "agent-review", schema },
          )
          .wait(),
      ),
    );

  let checked = panelOf(await askPanel(buildText, challenge, ""));
  let fixNote = "not needed";

  if (checked.verdict === "broken") {
    const list = checked.findings.filter((f) => f.status !== "kept").map(findingLine).join("\n");
    const repair = await host
      .agent(
        `The skeptic panel broke this change. Repair only what it lists, touching nothing else: ` +
          `${goal}\n\nBroken findings:\n\n${list}\n\nRe-run the proof command and quote its output. ` +
          `Report the files you changed.`,
        { label: "Fix/broken-findings", model: "agent-swarm" },
      )
      .wait();
    fixNote = "used once, capped at one round";
    const repairText = said(repair, "fixer") ?? "(the fixer did not finish)";
    checked = panelOf(await askPanel(repairText, "", "-round-2"));
    if (checked.verdict === "broken") fixNote = "used once, still broken, capped at one round";
  }

  const broken = checked.findings.filter((f) => f.status !== "kept");
  return [
    `verdict: ${checked.verdict}`,
    `broken or unchecked: ${broken.length + gaps.length}`,
    `fix round: ${fixNote}`,
    ...broken.map(findingLine),
    ...gaps,
  ].join("\n");
}

// Canonical source: templates/common/implement-reviewed.workflow.js in evo-t1-coder-stack -- change the seed
// there and re-materialize this copy; editing the copy in a home invites restoration.
// managed-by: evo-t1-coder-stack
