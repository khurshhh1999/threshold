import { describe, expect, it } from "vitest";
import { evaluate, seed, type Household } from "../engine";
import { caseByRef, documentCases } from "../documents/cases";
import { answerCodes } from "../documents/check";
import {
  DOCUMENTS_KEY,
  access,
  applyAction,
  changedText,
  approvalStatus,
  approveBlocked,
  approveRequest,
  checkFor,
  clearLiveReading,
  confirmBlocked,
  confirmIncome,
  confirmPatch,
  confirmationState,
  FIGURE_CHANGED,
  eligibilityChanges,
  emptyState,
  householdDocs,
  localDay,
  logEntry,
  nextStatus,
  nextStep,
  parseState,
  queueRows,
  readingLabel,
  resetState,
  serialize,
  setAsideCorrections,
  setLiveReading,
  settledDetail,
  undoCorrection,
  undoSettled,
  undoneDetail,
  type DocumentsState,
} from "../documents/store";
import type { PersonAction } from "../documents/types";
import type { PayFrequency } from "../extraction";
import { buildRequestTemplate } from "../documents/wording";

const households = seed();
const household = (ref: string): Household => households.find((h) => h.id === `HH-${ref}`)!;
const packet = (ref: string) => caseByRef(ref)!;
const at = "2026-12-15T15:00:00.000Z";

function act(state: DocumentsState, ref: string, action: PersonAction, role = "caseworker") {
  return applyAction(state, role, household(ref), action);
}
const check = (state: DocumentsState, ref: string, h = household(ref)) =>
  checkFor(h, packet(ref), householdDocs(state, `HH-${ref}`));

describe("saved state", () => {
  it("uses its own storage key", () => {
    expect(DOCUMENTS_KEY).toBe("threshold-documents-v1");
  });

  it("starts empty from nothing, broken JSON, other shapes or another version", () => {
    for (const raw of [null, undefined, "", "{", "null", "[]", "42", '"x"', '{"version":2,"households":{}}', '{"households":{}}'])
      expect(parseState(raw)).toEqual(emptyState());
  });

  it("keeps good households and drops broken or unknown ones", () => {
    const raw = JSON.stringify({
      version: 1,
      households: {
        "HH-0069": {
          actions: [{ kind: "correct_value", paperId: "0069-m1-a-stub-2026-12-11", field: "gross", value: 184000 }],
          live: {},
        },
        "HH-0027": { actions: "not a list" },
        "HH-0001": { actions: [] },
        "HH-9999": { actions: [] },
        "../etc": { actions: [] },
      },
    });
    const state = parseState(raw);
    expect(Object.keys(state.households)).toEqual(["HH-0069"]);
    expect(state.households["HH-0069"].actions).toHaveLength(1);
  });

  it("drops actions and live readings that no longer apply", () => {
    const raw = JSON.stringify({
      version: 1,
      households: {
        "HH-0069": {
          actions: [
            { kind: "correct_value", paperId: "0027-m1-a-stub-2026-12-11", field: "gross", value: 184000 },
            { kind: "correct_value", paperId: "0069-m1-a-stub-2026-12-11", field: "name", value: "Someone" },
            { kind: "correct_value", paperId: "0069-m1-a-stub-2026-12-11", field: "gross", value: -5 },
            { kind: "approve_everything" },
            { kind: "correct_value", paperId: "0069-m1-a-stub-2026-12-11", field: "gross", value: 184000 },
          ],
          live: { "not-a-paper": { fields: {}, at }, "0069-m1-a-stub-2026-11-27": { fields: {}, at } },
        },
      },
    });
    const docs = parseState(raw).households["HH-0069"];
    expect(docs.actions).toEqual([
      { kind: "correct_value", paperId: "0069-m1-a-stub-2026-12-11", field: "gross", value: 184000 },
    ]);
    expect(Object.keys(docs.live)).toEqual(["0069-m1-a-stub-2026-11-27"]);
  });

  it("drops a household whose approval or confirmation is malformed", () => {
    const raw = JSON.stringify({
      version: 1,
      households: { "HH-0027": { actions: [], live: {}, confirmed: { annual: "lots", at, rulesVersion: "x", changes: [] } } },
    });
    expect(parseState(raw).households).toEqual({});
  });

  it("round-trips through storage text", () => {
    let state = emptyState();
    state = act(state, "0073", { kind: "confirm_frequency", memberId: "m1", jobId: "a", frequency: "semimonthly" }).state;
    expect(parseState(serialize(state))).toEqual(state);
  });

  it("reset gives the same empty state as a first visit", () => {
    let state = act(emptyState(), "0069", {
      kind: "correct_value",
      paperId: "0069-m1-a-stub-2026-12-11",
      field: "gross",
      value: 184000,
    }).state;
    expect(Object.keys(state.households)).toHaveLength(1);
    state = resetState();
    expect(state).toEqual(emptyState());
    expect(parseState(serialize(state))).toEqual(emptyState());
  });
});

describe("who can act", () => {
  it("caseworkers act, program admins view, auditors see nothing, and nobody sees anything before the role loads", () => {
    expect(access("caseworker")).toMatchObject({ view: true, act: true });
    expect(access("program_admin")).toMatchObject({ view: true, act: false });
    expect(access("auditor")).toMatchObject({ view: false, act: false });
    expect(access("someone_else")).toMatchObject({ view: false, act: false });
    expect(access("caseworker", false)).toMatchObject({ view: false, act: false });
    expect(access("program_admin").reason).toMatch(/Only a caseworker/);
    expect(access("auditor").reason).toMatch(/names/);
  });

  it("refuses every change from a program admin or an auditor, inside the handlers too", () => {
    const fix: PersonAction = { kind: "correct_value", paperId: "0069-m1-a-stub-2026-12-11", field: "gross", value: 184000 };
    const h = household("0027");
    for (const role of ["program_admin", "auditor"]) {
      const state = emptyState();
      expect(act(state, "0069", fix, role)).toMatchObject({ state, error: expect.any(String) });
      expect(undoCorrection(state, role, household("0069"), fix.paperId, "gross").state).toBe(state);
      expect(setLiveReading(state, role, household("0069"), fix.paperId, {}, at).state).toBe(state);
      expect(confirmIncome(state, role, h, at, 47840)).toMatchObject({ state, patch: null });
      const draft = buildRequestTemplate(check(state, "0058"));
      expect(
        approveRequest(state, role, household("0058"), { ...draft, source: "template" }, at).state,
      ).toBe(state);
    }
  });

  it("has no sample papers for the other two hundred households", () => {
    const refs = new Set(documentCases.map((c) => c.householdId));
    const others = households.filter((h) => !refs.has(h.id));
    expect(others).toHaveLength(200);
    expect(act(emptyState(), others[0].id.slice(3), { kind: "confirm_frequency", memberId: "m1", jobId: "a", frequency: "weekly" }).error).toBe(
      "No sample papers for this household.",
    );
  });
});

describe("the caseworker's flows", () => {
  it("0069: correcting the gross makes it match 0027, and an undo puts it back", () => {
    expect(answerCodes(check(emptyState(), "0069"))).toBe("A/A/A/A");
    const fix = act(emptyState(), "0069", packet("0069").after!.actions[0]);
    expect(fix.error).toBeNull();
    const after = check(fix.state, "0069");
    expect(answerCodes(after)).toBe("U/U/U/M");
    expect(after.confirmation).toMatchObject({ allowed: true, annual: 47840 });
    const undone = undoCorrection(fix.state, "caseworker", household("0069"), "0069-m1-a-stub-2026-12-11", "gross");
    expect(answerCodes(check(undone.state, "0069"))).toBe("A/A/A/A");
  });

  it("0069: an impossible correction is refused with the validator's words", () => {
    const bad = act(emptyState(), "0069", {
      kind: "correct_value",
      paperId: "0069-m1-a-stub-2026-12-11",
      field: "gross",
      value: 0,
    });
    expect(bad.error).toBe("The gross pay must be a whole number of cents above zero.");
    expect(bad.state).toEqual(emptyState());
  });

  it("0073: every two weeks is refused, twice a month settles it at $48,000", () => {
    const wrong = act(emptyState(), "0073", { kind: "confirm_frequency", memberId: "m1", jobId: "a", frequency: "biweekly" });
    expect(wrong.error).toMatch(/don't fit being paid every two weeks/);
    expect(answerCodes(check(emptyState(), "0073"))).toBe("A/U/A/M");
    const right = act(emptyState(), "0073", packet("0073").after!.actions[0]);
    const after = check(right.state, "0073");
    expect(answerCodes(after)).toBe("U/U/U/M");
    expect(after.confirmation).toMatchObject({ allowed: true, annual: 48000 });
  });

  it("0219: accepting the name with a fixed reason makes the papers usable", () => {
    expect(answerCodes(check(emptyState(), "0219"))).toBe("A/A/A/A");
    const bad = act(emptyState(), "0219", {
      kind: "accept_name",
      memberId: "m1",
      nameOnPaper: "Morgan Kim-Holt",
      reason: "Looks fine to me" as never,
    });
    expect(bad.error).toBe("Choose one of the listed reasons.");
    const ok = act(emptyState(), "0219", packet("0219").after!.actions[0]);
    expect(answerCodes(check(ok.state, "0219"))).toBe("U/U/U/M");
  });

  it("a newer choice replaces an older one for the same value", () => {
    let state = act(emptyState(), "0069", { kind: "correct_value", paperId: "0069-m1-a-stub-2026-12-11", field: "gross", value: 100 }).state;
    state = act(state, "0069", { kind: "correct_value", paperId: "0069-m1-a-stub-2026-12-11", field: "gross", value: 184000 }).state;
    expect(householdDocs(state, "HH-0069").actions).toHaveLength(1);
    expect(answerCodes(check(state, "0069"))).toBe("U/U/U/M");
  });
});

describe("live readings", () => {
  const paperId = "0069-m1-a-stub-2026-12-11";
  const fix: PersonAction = { kind: "correct_value", paperId, field: "gross", value: 184000 };

  it("set aside corrections made on the stored reading, and can't confirm or approve", () => {
    let state = act(emptyState(), "0069", fix).state;
    const stored = packet("0069").readings.find((r) => r.paperId === paperId)!.fields;
    const live = setLiveReading(state, "caseworker", household("0069"), paperId, { ...stored, gross: { value: 184000, evidence: "Gross pay $1,840.00", confidence: 0.95 } }, at);
    expect(live.error).toBeNull();
    state = live.state;
    const docs = householdDocs(state, "HH-0069");
    expect(readingLabel(packet("0069"), docs, paperId)).toBe("Live reading");
    expect(setAsideCorrections(docs)).toEqual([fix]);
    const c = check(state, "0069");
    expect(answerCodes(c)).toBe("U/U/U/M");
    expect(confirmBlocked(docs, c, "caseworker")[0]).toMatch(/live reading/);
    expect(confirmIncome(state, "caseworker", household("0069"), at, 47840).patch).toBeNull();
    expect(act(state, "0069", fix).error).toMatch(/stored reading/);
    const back = clearLiveReading(state, "caseworker", household("0069"), paperId).state;
    expect(readingLabel(packet("0069"), householdDocs(back, "HH-0069"), paperId)).toBe(
      "Stored reading with a planted mistake",
    );
    expect(setAsideCorrections(householdDocs(back, "HH-0069"))).toEqual([]);
  });

  it("refuses a live reading that isn't in the reading shape", () => {
    const r = setLiveReading(emptyState(), "caseworker", household("0069"), paperId, { gross: { value: 1 } } as never, at);
    expect(r.error).toMatch(/usable form/);
  });

  it("stored readings are labelled, with 0069 and 0073 as planted mistakes", () => {
    const docs = householdDocs(emptyState(), "HH-0027");
    expect(readingLabel(packet("0027"), docs, packet("0027").papers[0].id)).toBe("Stored reading");
    expect(readingLabel(packet("0073"), docs, packet("0073").papers[0].id)).toBe(
      "Stored reading with a planted mistake",
    );
  });
});

describe("approving a request", () => {
  it("saves the draft, sends nothing, and stops counting when what is needed changes", () => {
    const h = household("0058");
    const draft = buildRequestTemplate(check(emptyState(), "0058"));
    const approved = approveRequest(emptyState(), "caseworker", h, { ...draft, source: "template" }, at);
    expect(approved.error).toBeNull();
    let state = approved.state;
    expect(approvalStatus(householdDocs(state, "HH-0058"), check(state, "0058"))).toBe("current");
    expect(check(state, "0058").queue).toBe("Done");
    expect(approveBlocked(householdDocs(state, "HH-0058"), check(state, "0058"), "caseworker")).toMatch(/already approved/);

    state = act(state, "0058", { kind: "correct_value", paperId: "0058-m1-a-stub-2026-08-28", field: "payDate", value: "2026-12-11" }).state;
    expect(approvalStatus(householdDocs(state, "HH-0058"), check(state, "0058"))).toBe("stale");
    expect(check(state, "0058").queue).not.toBe("Done");
  });

  it("refuses a draft made for a different list", () => {
    const draft = buildRequestTemplate(check(emptyState(), "0058"));
    const r = approveRequest(emptyState(), "caseworker", household("0058"), { ...draft, signature: "req1-1-other", source: "claude" }, at);
    expect(r.error).toMatch(/no longer matches/);
  });
});

describe("confirming income", () => {
  it("moves status forward only from not contacted or screened", () => {
    expect(nextStatus("not_contacted")).toBe("docs_verified");
    expect(nextStatus("screened")).toBe("docs_verified");
    for (const s of ["docs_verified", "submitted", "approved", "active"]) expect(nextStatus(s)).toBe(s);
  });

  it("0027: saves $47,840 with its source and verified, and every program but Home repair becomes eligible", () => {
    const h = household("0027");
    expect(h.status).toBe("screened");
    const result = confirmIncome(emptyState(), "caseworker", h, at, 47840);
    expect(result.error).toBeNull();
    expect(result.patch).toMatchObject({
      income: 47840,
      verified: true,
      status: "docs_verified",
      provenance: { income: { source: "caseworker_confirmed", confidence: 1 } },
    });
    const after = evaluate({ ...h, ...result.patch });
    for (const r of after) expect(r.outcome).toBe(r.program.id === "home-repair" ? "ineligible" : "eligible");
    expect(result.changes.map((c) => `${c.program}: ${c.from} to ${c.to}`)).toContain("LIHEAP: needs info to eligible");
    expect(householdDocs(result.state, "HH-0027").confirmed).toMatchObject({ annual: 47840, changes: result.changes });
  });

  it("0128: papers usable, every program ineligible", () => {
    const h = household("0128");
    const c = check(emptyState(), "0128");
    expect(answerCodes(c)).toBe("U/U/U/M");
    const patch = confirmPatch(h, c)!;
    expect(evaluate({ ...h, ...patch }).every((r) => r.outcome === "ineligible")).toBe(true);
    expect(patch.status).toBeUndefined();
  });

  it("does nothing the second time", () => {
    const h = household("0027");
    const first = confirmIncome(emptyState(), "caseworker", h, at, 47840);
    const second = confirmIncome(first.state, "caseworker", { ...h, ...first.patch }, at, 47840);
    expect(second.patch).toBeNull();
    expect(second.state).toBe(first.state);
    expect(second.error).toMatch(/already confirmed/);
  });

  it("locks the papers after confirming", () => {
    const first = confirmIncome(emptyState(), "caseworker", household("0027"), at, 47840);
    const confirmed = { ...household("0027"), ...first.patch };
    const later = applyAction(first.state, "caseworker", confirmed, { kind: "correct_value", paperId: "0027-m1-a-stub-2026-12-11", field: "gross", value: 100 });
    expect(later.error).toMatch(/already confirmed/);
  });

  it("is refused while anything is unresolved, with the checker's reasons", () => {
    for (const ref of ["0058", "0069", "0073", "0107", "0167", "0081", "0219"]) {
      const r = confirmIncome(emptyState(), "caseworker", household(ref), at, 47840);
      expect(r.patch, ref).toBeNull();
      expect(r.error, ref).toBeTruthy();
    }
  });

  it("reports eligibility changes in Threshold's program order", () => {
    const h = household("0027");
    expect(eligibilityChanges(h, { ...h, income: 47840 }).map((c) => c.program)).toEqual([
      "LIHEAP",
      "Bill discount",
      "Weatherization",
      "Efficiency",
      "Solar",
    ]);
  });
});

describe("activity entries", () => {
  it("carry the rules version and ids, and never a name, address, employer or document text", () => {
    for (const c of documentCases) {
      const h = household(c.ref);
      const banned = [
        h.name,
        ...c.members.map((m) => m.name),
        c.recordAddress,
        ...c.papers.flatMap((p) => [p.printed.name, p.printed.address, "employer" in p.printed ? p.printed.employer : ""]),
      ].filter(Boolean);
      const entries = [
        logEntry("paper_read", { householdId: c.householdId, paperId: c.papers[0]?.id, detail: "live reading" }),
        logEntry("value_corrected", { householdId: c.householdId, paperId: c.papers[0]?.id, field: "employer", value: c.papers[0] && "employer" in c.papers[0].printed ? c.papers[0].printed.employer : "x" }),
        logEntry("request_approved", { householdId: c.householdId, count: 2, source: "template" }),
        logEntry("income_confirmed", { householdId: c.householdId, annual: 47840, papers: c.papers.length }),
        ...(c.after?.actions ?? []).map((a) =>
          logEntry("question_settled", { householdId: c.householdId, detail: settledDetail(a) }),
        ),
      ];
      const c2 = check(emptyState(), c.ref);
      const patch = confirmPatch(h, c2);
      const text = entries.map((e) => `${e.action} ${e.detail}`).join("\n") + (patch ? JSON.stringify(patch) : "");
      for (const e of entries) {
        expect(e.detail).toContain("rules documents-");
        expect(e.entity).toBe(c.householdId);
        expect(e.action).toMatch(/^documents\./);
      }
      for (const b of banned) expect(text, `${c.ref}: ${b}`).not.toContain(b);
    }
  });
});

describe("the queue", () => {
  it("lists all forty, the eight main households first, with real counts", () => {
    const rows = queueRows(households, emptyState());
    expect(rows).toHaveLength(40);
    expect(rows.slice(0, 8).every((r) => r.main)).toBe(true);
    const counts = new Map<string, number>();
    for (const r of rows) counts.set(r.queue, (counts.get(r.queue) ?? 0) + 1);
    expect([...counts.values()].reduce((a, b) => a + b, 0)).toBe(40);
    expect(counts.get("Done") ?? 0).toBe(0);
    expect(rows.find((r) => r.ref === "0027")).toMatchObject({ queue: "Ready to confirm", needed: "Confirm income" });
  });

  it("shows a confirmed household as Done", () => {
    const first = confirmIncome(emptyState(), "caseworker", household("0027"), at, 47840);
    const saved = households.map((h) => (h.id === "HH-0027" ? { ...h, ...first.patch } : h));
    const rows = queueRows(saved, first.state);
    expect(rows.find((r) => r.ref === "0027")).toMatchObject({ queue: "Done", needed: "Income confirmed" });
  });

  it("stops counting a confirmation once the saved income has changed", () => {
    const first = confirmIncome(emptyState(), "caseworker", household("0027"), at, 47840);
    // An older copy of the household, saved over the confirmed one from another tab.
    const rows = queueRows(households, first.state);
    expect(rows.find((r) => r.ref === "0027")).toMatchObject({
      queue: "Ready to confirm",
      needed: "The saved income has changed since it was confirmed. Confirm it again.",
    });
  });
});

describe("a confirmation the household no longer holds", () => {
  const h = household("0027");
  const first = confirmIncome(emptyState(), "caseworker", h, at, 47840);
  const confirmed = { ...h, ...first.patch } as Household;

  it("counts while the household holds the same figure with the confirmed source", () => {
    const docs = householdDocs(first.state, "HH-0027");
    expect(confirmationState(docs, confirmed)).toBe("valid");
    expect(check(first.state, "0027", confirmed).queue).toBe("Done");
  });

  it("stops counting when an older copy of the household is saved over it, and can be confirmed again", () => {
    const docs = householdDocs(first.state, "HH-0027");
    // Income missing again, as a stale tab would save it.
    expect(confirmationState(docs, h)).toBe("changed");
    // The same figure without the confirmed source doesn't count either.
    expect(confirmationState(docs, { ...confirmed, provenance: {} })).toBe("changed");
    expect(confirmationState(docs, { ...confirmed, income: 40000 })).toBe("changed");
    expect(check(first.state, "0027", h).queue).toBe("Ready to confirm");
    expect(confirmBlocked(householdDocs(emptyState(), "HH-0027"), check(first.state, "0027", h), "caseworker")).toEqual([]);
    // Unlocked: values can change again.
    expect(act(first.state, "0027", { kind: "correct_value", paperId: "0027-m1-a-stub-2026-12-11", field: "gross", value: 184000 }).error).toBeNull();
    const again = confirmIncome(first.state, "caseworker", h, at, 47840);
    expect(again.error).toBeNull();
    expect(again.patch).toMatchObject({ income: 47840, provenance: { income: { source: "caseworker_confirmed" } } });
  });
});

describe("confirming what was on screen", () => {
  it("refuses when the figure shown differs from the figure worked out now", () => {
    const r = confirmIncome(emptyState(), "caseworker", household("0027"), at, 48000);
    expect(r).toMatchObject({ patch: null, error: FIGURE_CHANGED });
    expect(r.state).toEqual(emptyState());
  });
});

describe("taking back a settled question", () => {
  it("0073: undoing the confirmed pay frequency puts the question back", () => {
    const right = act(emptyState(), "0073", packet("0073").after!.actions[0]);
    expect(answerCodes(check(right.state, "0073"))).toBe("U/U/U/M");
    const q = { kind: "confirm_frequency" as const, memberId: "m1", jobId: "a" };
    const undone = undoSettled(right.state, "caseworker", household("0073"), q);
    expect(undone.error).toBeNull();
    expect(householdDocs(undone.state, "HH-0073").actions).toEqual([]);
    expect(answerCodes(check(undone.state, "0073"))).toBe("A/U/A/M");
    expect(undoSettled(undone.state, "caseworker", household("0073"), q).error).toMatch(/no confirmed pay frequency/);
    expect(undoneDetail(q)).toBe("pay frequency undone for m1/a");
  });

  it("0219: undoing an accepted name puts the papers back with a person", () => {
    const ok = act(emptyState(), "0219", packet("0219").after!.actions[0]);
    const accepted = packet("0219").after!.actions[0];
    if (accepted.kind !== "accept_name") throw new Error("expected a name");
    const q = { kind: "accept_name" as const, memberId: accepted.memberId, nameOnPaper: accepted.nameOnPaper };
    const undone = undoSettled(ok.state, "caseworker", household("0219"), q);
    expect(undone.error).toBeNull();
    expect(answerCodes(check(undone.state, "0219"))).toBe("A/A/A/A");
    expect(undoneDetail(q)).toBe(`name acceptance undone for ${accepted.memberId}`);
    expect(undoneDetail(q)).not.toContain(accepted.nameOnPaper);
  });

  it("is refused for other roles and after income is confirmed", () => {
    const right = act(emptyState(), "0073", packet("0073").after!.actions[0]);
    const q = { kind: "confirm_frequency" as const, memberId: "m1", jobId: "a" };
    for (const role of ["program_admin", "auditor"])
      expect(undoSettled(right.state, role, household("0073"), q).state).toBe(right.state);
    const done = confirmIncome(right.state, "caseworker", household("0073"), at, 48000);
    expect(done.error).toBeNull();
    const saved = { ...household("0073"), ...done.patch } as Household;
    expect(undoSettled(done.state, "caseworker", saved, q).error).toMatch(/already confirmed/);
  });
});

describe("a Social Security letter's frequency", () => {
  const withFrequency = (f: PayFrequency | null) => {
    const c = structuredClone(caseByRef("0125")!);
    for (const r of c.readings)
      if (r.fields.monthlyAmount)
        r.fields.frequency = f ? { value: f, evidence: `Paid ${f}`, confidence: 0.97 } : undefined;
    return checkFor(household("0125"), c, householdDocs(emptyState(), "HH-0125"));
  };

  it("confirms a monthly amount at twelve a year", () => {
    expect(withFrequency("monthly").confirmation).toMatchObject({ allowed: true, annual: 16820 });
  });

  it.each(["weekly", "annual", "biweekly"] as const)("goes to a person when read as %s", (f) => {
    const r = withFrequency(f);
    if (r.confirmation.allowed) throw new Error("expected a refusal");
    expect(r.confirmation.reasons.join(" ")).toMatch(/not monthly/);
    expect(r.queue).toBe("Needs a person");
  });

  it("doesn't confirm when the frequency can't be read", () => {
    expect(withFrequency(null).confirmation.allowed).toBe(false);
  });
});

describe("next step", () => {
  const step = (ref: string) => {
    const c = check(emptyState(), ref);
    return nextStep({
      act: true,
      locked: false,
      live: false,
      canConfirm: c.confirmation.allowed,
      annual: c.confirmation.annual,
      person: c.queue === "Needs a person",
      request: c.stillNeeded.length > 0,
      approval: "none",
    })!;
  };

  it("agrees with the queue for all forty households", () => {
    const starts = {
      "Ready to confirm": "Confirm $",
      "Request needed": "Check and approve the request",
      "Needs a person": "Settle what needs a person",
    } as Record<string, string>;
    for (const c of documentCases) expect(step(c.ref).text, c.ref).toContain(starts[check(emptyState(), c.ref).queue]);
  });

  it("0073 settles the pay frequency before asking for Lead's papers", () => {
    expect(step("0073").target).toBe("doc-confirm");
  });
});

describe("approval and what is left", () => {
  const approve = (state: DocumentsState, ref: string) => {
    const draft = buildRequestTemplate(check(state, ref));
    const r = approveRequest(
      state,
      "caseworker",
      household(ref),
      { signature: draft.signature, itemIds: draft.itemIds, text: draft.text, source: "template" },
      at,
    );
    expect(r.error, ref).toBeNull();
    return r.state;
  };

  it("an approved request finishes a household only when the request was what was left", () => {
    for (const c of documentCases) {
      const before = check(emptyState(), c.ref);
      if (!buildRequestTemplate(before).itemIds.length) {
        expect(approveBlocked(householdDocs(emptyState(), household(c.ref).id), before, "caseworker")).not.toBeNull();
        continue;
      }
      const after = check(approve(emptyState(), c.ref), c.ref).queue;
      expect(after, c.ref).toBe(before.queue === "Request needed" ? "Done" : before.queue);
    }
  });

  it("0027 refuses a Lead-only request and stays ready to confirm", () => {
    const state = emptyState();
    const draft = buildRequestTemplate(check(state, "0027"));
    const result = approveRequest(state, "caseworker", household("0027"), {signature: draft.signature, itemIds: draft.itemIds, text: draft.text, source: "template"}, at);
    expect(result.error).toContain("Lead is reference only");
    expect(result.state).toEqual(state);
    expect(queueRows(households, state).find((r) => r.ref === "0027")).toMatchObject({
      queue: "Ready to confirm",
      needed: "Confirm income",
    });
  });
});

describe("a changed confirmation and local dates", () => {
  it("says the confirmation is gone, not that the same figure changed", () => {
    expect(changedText(52230, 52230)).not.toContain("but the household now holds");
    expect(changedText(47840, null)).toContain("the household now holds no income");
    expect(changedText(47840, 50000)).toContain("the household now holds $50,000");
  });

  it("shows the local day, not the UTC day", () => {
    const evening = new Date(2026, 11, 15, 23, 30);
    expect(localDay(evening.toISOString())).toBe("2026-12-15");
    const early = new Date(2026, 11, 15, 0, 30);
    expect(localDay(early.toISOString())).toBe("2026-12-15");
  });
});
