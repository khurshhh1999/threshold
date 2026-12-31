import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { evaluate, seed, type Household } from "../engine";
import { caseByRef, documentCases, type DocumentCase } from "../documents/cases";
import {
  answerCodes,
  checkHousehold,
  dayNumber,
  daysBetween,
  expectedPaydays,
  fitsFrequency,
  formatCents,
  type HouseholdCheck,
} from "../documents/check";
import {
  assumptions,
  docPrograms,
  documentRules,
  openQuestions,
  programsWithoutRules,
  ruleById,
  rulesVersion,
  sampleReviewDate,
  zeroIncome,
  type DocumentRule,
  type PaperRule,
} from "../documents/rules";
import type { Packet, Paper, Reading } from "../documents/types";

const households = seed();
const householdOf = (c: Packet): Household => households.find((h) => h.id === c.householdId)!;
const get = (ref: string): DocumentCase => {
  const found = caseByRef(ref);
  if (!found) throw new Error(`No case ${ref}`);
  return found;
};
const run = (ref: string, after = false, options = {}) => {
  const c = get(ref);
  return checkHousehold(householdOf(c), c, sampleReviewDate, after ? c.after!.actions : [], options);
};
const program = (check: HouseholdCheck, id: string) => check.programs.find((p) => p.program === id)!;
const stubsOf = (c: Packet) =>
  c.papers.filter((p): p is Extract<Paper, { kind: "pay_stub" }> => p.kind === "pay_stub");

// The forty households, in the order the brief lists them.
// prettier-ignore
const briefRefs = [
  "0027", "0058", "0073", "0069", "0107", "0219", "0167", "0081",
  "0030", "0064", "0128", "0032", "0106", "0142", "0160", "0033", "0088", "0195",
  "0024", "0057", "0096", "0119", "0138", "0066", "0137", "0042", "0154",
  "0125", "0158", "0163", "0008", "0010", "0126", "0044", "0225", "0108",
  "0121", "0231", "0018", "0130",
];
const mainRefs = ["0027", "0058", "0073", "0069", "0107", "0219", "0167", "0081"];

describe("the forty households", () => {
  it("are exactly the brief's forty, once each", () => {
    expect(documentCases).toHaveLength(40);
    expect(documentCases.map((c) => c.ref).sort()).toEqual([...briefRefs].sort());
    expect(documentCases.filter((c) => c.main).map((c) => c.ref)).toEqual(mainRefs);
  });

  it("use the seeded households' names, and second earners share the surname", () => {
    for (const c of documentCases) {
      const h = householdOf(c);
      expect(h, c.ref).toBeDefined();
      expect(c.householdId).toBe(`HH-${c.ref}`);
      expect(c.name).toBe(h.name);
      expect(c.members[0].name).toBe(h.name);
      for (const m of c.members.slice(1)) expect(m.name.split(" ").at(-1)).toBe(h.name.split(" ").at(-1));
    }
    expect(get("0121").members.map((m) => m.name)).toEqual(["Avery Morgan", "Jesse Morgan"]);
    expect(get("0231").members.map((m) => m.name)).toEqual(["Alex Cole", "Robin Cole"]);
  });

  it("have a reading for every paper, and only 0069 and 0073 carry planted mistakes", () => {
    for (const c of documentCases) {
      expect(c.readings.map((r) => r.paperId)).toEqual(c.papers.map((p) => p.id));
      expect(new Set(c.papers.map((p) => p.id)).size).toBe(c.papers.length);
    }
    const planted = documentCases.filter((c) =>
      c.readings.some((r) => r.source === "stored_with_planted_mistake"),
    );
    expect(planted.map((c) => c.ref).sort()).toEqual(["0069", "0073"]);
  });

  it.each(documentCases.map((c) => [c.ref, c] as const))("%s gives its hand-written answers", (_, c) => {
    const check = checkHousehold(householdOf(c), c, sampleReviewDate);
    expect(answerCodes(check)).toBe(c.expected.answers);
    expect(check.queue).toBe(c.expected.queue);
    expect(check.confirmation.allowed).toBe(c.expected.confirm);
  });

  it.each(["0069", "0073", "0219"])("%s gives its hand-written answers after the person acts", (ref) => {
    const c = get(ref);
    const check = run(ref, true);
    expect(answerCodes(check)).toBe(c.after!.expected.answers);
    expect(check.queue).toBe(c.after!.expected.queue);
    expect(check.confirmation.allowed).toBe(c.after!.expected.confirm);
  });
});

describe("paper facts match the brief for the eight main households", () => {
  it("0027: two biweekly stubs, 27 Nov and 11 Dec, $1,840.00 less $427.40 is $1,412.60", () => {
    const stubs = stubsOf(get("0027"));
    expect(stubs.map((s) => s.printed.payDate)).toEqual(["2026-11-27", "2026-12-11"]);
    for (const s of stubs) {
      expect(s.printed.frequencyText).toBe("Biweekly");
      expect(s.printed.gross).toBe(184000);
      expect(s.printed.deductions!.reduce((sum, d) => sum + d.amount, 0)).toBe(42740);
      expect(s.printed.net).toBe(141260);
    }
  });

  it("0058: a 2025 W-2 and one stub paid 28 Aug 2026", () => {
    const c = get("0058");
    expect(c.papers.map((p) => p.kind)).toEqual(["w2", "pay_stub"]);
    const w2 = c.papers.find((p) => p.kind === "w2")!;
    expect(w2.kind === "w2" && w2.printed.taxYear).toBe(2025);
    expect(stubsOf(c)[0].printed.payDate).toBe("2026-08-28");
  });

  it("0073: stubs paid 30 Nov and 15 Dec, $2,000.00, printed bi-monthly, stored as biweekly", () => {
    const c = get("0073");
    const stubs = stubsOf(c);
    expect(stubs.map((s) => s.printed.payDate)).toEqual(["2026-11-30", "2026-12-15"]);
    expect(stubs.every((s) => s.printed.gross === 200000 && s.printed.frequencyText === "Bi-monthly")).toBe(
      true,
    );
    expect(c.readings.every((r) => r.fields.frequency?.value === "biweekly")).toBe(true);
  });

  it("0069: the same stubs as 0027, with the second's net stored as gross", () => {
    const c = get("0069");
    const strip = (p: Paper) =>
      p.kind === "pay_stub" && { ...p.printed, employer: "", name: "", address: "", employeeId: "" };
    expect(c.papers.map(strip)).toEqual(get("0027").papers.map(strip));
    expect(c.readings.map((r) => r.fields.gross?.value)).toEqual([184000, 141260]);
    expect(c.readings[1].source).toBe("stored_with_planted_mistake");
  });

  it("0107: Job A has two good stubs; Job B's gross is cut off on page 1 of 2", () => {
    const stubs = stubsOf(get("0107"));
    const jobA = stubs.filter((s) => s.jobId === "a");
    const jobB = stubs.filter((s) => s.jobId === "b");
    expect(jobA).toHaveLength(2);
    expect(jobA.every((s) => s.printed.gross !== null)).toBe(true);
    expect(jobB).toHaveLength(1);
    expect(jobB[0].printed.gross).toBeNull();
    expect(jobB[0].printed.notShown?.gross).toBe("cut_off");
    expect(jobB[0].printed.page).toEqual({ number: 1, of: 2 });
  });

  it("0219: good stubs in the name Morgan Kim-Holt at an older address", () => {
    const c = get("0219");
    expect(c.members[0].name).toBe("Morgan Kim");
    for (const s of stubsOf(c)) {
      expect(s.printed.name).toBe("Morgan Kim-Holt");
      expect(s.printed.address).not.toBe(c.recordAddress);
    }
  });

  it("0167: a SNAP letter dated 3 Nov 2026 and no pay papers; 0081: nothing", () => {
    const c = get("0167");
    expect(c.papers).toHaveLength(1);
    const letter = c.papers[0];
    expect(letter.kind === "benefit_letter" && [letter.printed.benefit, letter.printed.letterDate]).toEqual([
      "SNAP",
      "2026-11-03",
    ]);
    expect(get("0081").papers).toEqual([]);
  });
});

describe("dates", () => {
  // Independent of the checker: plain UTC arithmetic.
  const plain = (from: string) => (Date.UTC(2026, 11, 15) - Date.parse(`${from}T00:00:00Z`)) / 86_400_000;

  it("agree with the ages the brief states", () => {
    expect(plain("2026-08-28")).toBe(109);
    expect(plain("2026-08-14")).toBe(123);
    expect(plain("2026-10-16")).toBe(60);
    expect(plain("2026-10-30")).toBe(46);
    for (const d of ["2026-08-28", "2026-08-14", "2026-10-16", "2026-10-30"])
      expect(daysBetween(d, "2026-12-15")).toBe(plain(d));
  });

  it("count the review date as day 1", () => {
    expect(dayNumber("2026-12-15", "2026-12-15")).toBe(1);
    expect(dayNumber("2026-11-16", "2026-12-15")).toBe(30);
    expect(dayNumber("2026-11-15", "2026-12-15")).toBe(31);
    expect(dayNumber("2026-09-17", "2026-12-15")).toBe(90);
    expect(dayNumber("2026-09-16", "2026-12-15")).toBe(91);
  });

  // One stub from 0027 with its stored pay date moved.
  const single = (payDate: string) => {
    const c = get("0027");
    const reading: Reading = {
      ...c.readings[0],
      fields: { ...c.readings[0].fields, payDate: { value: payDate, evidence: payDate, confidence: 0.97 } },
    };
    const check = checkHousehold(householdOf(c), { ...c, papers: [c.papers[0]], readings: [reading] }, sampleReviewDate);
    return Object.fromEntries(Object.entries(check.papers[0].answers).map(([k, v]) => [k, v.label]));
  };

  it("day 30 is in LIHEAP's window and day 31 is not", () => {
    expect(single("2026-11-16")["dc-liheap"]).toBe("usable");
    expect(single("2026-11-15")["dc-liheap"]).toBe("more_needed");
    expect(single("2026-11-16")["dcseu-iq"]).toBe("usable");
    expect(single("2026-11-15")["dcseu-iq"]).toBe("ask");
    expect(single("2026-11-15")["dc-solar-for-all"]).toBe("ask");
  });

  it("day 90 is still valid for LIHEAP and day 91 is not", () => {
    expect(single("2026-09-17")["dc-liheap"]).toBe("more_needed");
    expect(single("2026-09-16")["dc-liheap"]).toBe("not_usable");
  });

  it("find month-end and the 15th as twice a month, not every two weeks", () => {
    expect(fitsFrequency(["2026-11-30", "2026-12-15"], "biweekly")).toBe(false);
    expect(fitsFrequency(["2026-11-30", "2026-12-15"], "semimonthly")).toBe(true);
    expect(fitsFrequency(["2026-10-30", "2026-11-13", "2026-11-27", "2026-12-11"], "biweekly")).toBe(true);
    expect(expectedPaydays(["2026-11-30", "2026-12-15"], "semimonthly", "2026-11-16", "2026-12-15")).toEqual([
      "2026-11-30",
      "2026-12-15",
    ]);
    expect(expectedPaydays(["2026-12-11"], "biweekly", "2026-11-16", "2026-12-15")).toEqual([
      "2026-11-27",
      "2026-12-11",
    ]);
    expect(expectedPaydays(["2026-12-11"], "weekly", "2026-11-16", "2026-12-15")).toEqual([
      "2026-11-20",
      "2026-11-27",
      "2026-12-04",
      "2026-12-11",
    ]);
  });
});

describe("money in whole cents", () => {
  it("every printed stub adds up, and every amount is an integer number of cents", () => {
    for (const c of documentCases)
      for (const p of c.papers) {
        if (
          p.kind === "pay_stub" &&
          p.printed.gross !== null &&
          p.printed.deductions &&
          p.printed.net !== null
        ) {
          const deductions = p.printed.deductions.reduce((sum, d) => sum + d.amount, 0);
          expect(p.printed.gross - deductions, p.id).toBe(p.printed.net);
        }
        const amounts =
          JSON.stringify(p.printed).match(/"(gross|net|amount|wages|federalTax)":-?[\d.]+/g) ?? [];
        for (const a of amounts) expect(Number.isInteger(Number(a.split(":")[1])), `${p.id} ${a}`).toBe(true);
      }
  });

  it("formats cents without floating point drift", () => {
    expect(formatCents(141260)).toBe("$1,412.60");
    expect(formatCents(5)).toBe("$0.05");
    expect(formatCents(1018423)).toBe("$10,184.23");
    expect(run("0121").liheapWindow).toMatchObject({ shown: true, cents: 2 * (192623 + 128415) });
  });
});

describe("amounts for the main households", () => {
  it("0027: LIHEAP window $3,680.00 and Solar $1,840 x 26 = $47,840", () => {
    const check = run("0027");
    expect(check.liheapWindow).toEqual({
      shown: true,
      cents: 368000,
      start: "2026-11-16",
      end: "2026-12-15",
    });
    expect(check.solarYearly).toMatchObject({ shown: true, dollars: 47840 });
    expect(check.confirmation).toMatchObject({ allowed: true, annual: 47840 });
    if (check.confirmation.allowed)
      expect(check.confirmation.parts.map((p) => p.text)).toEqual(["$1,840.00 x 26 pay periods = $47,840"]);
  });

  it("0073 after twice a month is confirmed: $4,000.00 and $2,000 x 24 = $48,000, not $52,000", () => {
    const check = run("0073", true);
    expect(check.liheapWindow).toMatchObject({ shown: true, cents: 400000 });
    expect(check.solarYearly).toMatchObject({ shown: true, dollars: 48000 });
    if (check.confirmation.allowed)
      expect(check.confirmation.parts.map((p) => p.text)).toEqual(["$2,000.00 x 24 pay periods = $48,000"]);
    expect(JSON.stringify(check)).not.toContain("52,000");
  });

  it("0069 after correcting the gross to $1,840.00 matches 0027", () => {
    const fixed = run("0069", true);
    const clean = run("0027");
    expect(answerCodes(fixed)).toBe(answerCodes(clean));
    expect(fixed.liheapWindow).toEqual(clean.liheapWindow);
    expect(fixed.confirmation.annual).toBe(clean.confirmation.annual);
    const gross = fixed.papers[1].values.gross!;
    expect([gross.value, gross.by, gross.readAs]).toEqual([184000, "caseworker", 141260]);
  });

  it("0107: no household total, no partial total, nothing guessed", () => {
    const check = run("0107");
    expect(check.confirmation).toMatchObject({ allowed: false, annual: null });
    expect(check.liheapWindow.shown).toBe(false);
    expect(check.solarYearly.shown).toBe(false);
    const jobB = check.papers.find((p) => p.jobId === "b")!;
    expect(jobB.values.gross).toMatchObject({ value: null, issue: "cut_off" });
    expect(jobB.checks.find((c) => c.id === "arithmetic")!.state).toBe("not_checked");
  });

  it("0081: Missing everywhere, never $0", () => {
    const check = run("0081");
    expect(check.programs.every((p) => p.answer === "missing")).toBe(true);
    expect(check.liheapWindow.shown).toBe(false);
    expect(check.solarYearly.shown).toBe(false);
    expect(check.confirmation.annual).toBeNull();
    const text = JSON.stringify(check);
    expect(text).not.toMatch(/\$0\b/);
    expect(text).not.toMatch(/"(cents|dollars|annual)":0\b/);
  });

  it("every household with figures in its hand-written answers matches them", () => {
    for (const c of documentCases)
      for (const [expected, check] of [
        [c.expected, run(c.ref)],
        ...(c.after ? [[c.after.expected, run(c.ref, true)] as const] : []),
      ] as const) {
        if (expected.liheapWindow !== undefined)
          expect(check.liheapWindow).toMatchObject({ cents: expected.liheapWindow });
        if (expected.solarYearly !== undefined)
          expect(check.solarYearly).toMatchObject({ dollars: expected.solarYearly });
        if (expected.annual !== undefined) expect(check.confirmation.annual, c.ref).toBe(expected.annual);
      }
  });
});

describe("paper amounts agree with recorded income", () => {
  // Worked out from the printed facts, without the checker.
  const periods: Record<string, number> = {
    Biweekly: 26,
    "Bi-weekly": 26,
    "Every two weeks": 26,
    Weekly: 52,
  };
  const fromPapers = (c: DocumentCase) => {
    let total = 0;
    for (const p of c.papers) {
      if (p.kind === "pay_stub") {
        const latest = stubsOf(c)
          .filter((s) => s.memberId === p.memberId && s.jobId === p.jobId)
          .sort((a, b) => b.printed.payDate.localeCompare(a.printed.payDate))[0];
        if (latest === p) total += (p.printed.gross! * periods[p.printed.frequencyText]) / 100;
      }
      if (p.kind === "w2" && p.printed.taxYear === 2025) total += p.printed.wages / 100;
      if (p.kind === "benefit_letter" && p.printed.benefit === "SOCIAL_SECURITY")
        total += (p.printed.amount * 12) / 100;
    }
    return total;
  };

  it("within $20 a year, except 0018 and 0130", () => {
    const recorded = documentCases.filter((c) => householdOf(c).income !== null);
    expect(recorded.length).toBeGreaterThan(20);
    for (const c of recorded) {
      const diff = Math.abs(fromPapers(c) - householdOf(c).income!);
      if (c.ref === "0018" || c.ref === "0130") expect(diff, c.ref).toBeGreaterThan(20);
      else expect(diff, c.ref).toBeLessThanOrEqual(20);
    }
  });

  it("0018 and 0130 carry a notice with both figures, and no one else does", () => {
    expect(run("0018").notice).toMatchObject({ recorded: 66880, shown: 52000 });
    expect(run("0130").notice).toMatchObject({ recorded: 30830, shown: 41600 });
    expect(
      documentCases
        .filter((c) => run(c.ref).notice)
        .map((c) => c.ref)
        .sort(),
    ).toEqual(["0018", "0130"]);
  });

  it("two earners split about 60/40", () => {
    for (const ref of ["0121", "0231"]) {
      const check = run(ref);
      if (!check.confirmation.allowed) throw new Error(`${ref} should confirm`);
      const [first, second] = check.confirmation.parts.map((p) => p.annual);
      expect(first / (first + second)).toBeCloseTo(0.6, 2);
    }
  });
});

describe("confirming income", () => {
  const reasons = (ref: string, after = false) => {
    const c = run(ref, after).confirmation;
    return c.allowed ? [] : c.reasons;
  };

  it("is allowed or blocked as written by hand for all forty, always with a reason when blocked", () => {
    for (const c of documentCases) {
      const check = run(c.ref);
      expect(check.confirmation.allowed, c.ref).toBe(c.expected.confirm);
      if (check.confirmation.allowed) {
        expect(check.confirmation.label).toBe(
          "Threshold's working estimate. Only Solar publishes this method.",
        );
        expect(check.confirmation.annual).toBeGreaterThan(0);
      } else expect(check.confirmation.reasons.length, c.ref).toBeGreaterThan(0);
    }
  });

  it("says why it is blocked", () => {
    expect(reasons("0024")).toEqual(["A W-2 shows past pay, not current income."]);
    expect(reasons("0167")).toEqual(["A SNAP letter shows a benefit, not current income."]);
    expect(reasons("0044")).toEqual(["A LIHEAP letter shows a benefit, not current income."]);
    expect(reasons("0066").join(" ")).toContain("109 days old");
    expect(reasons("0042").join(" ")).toContain("46 days old");
    expect(reasons("0073").join(" ")).toContain("pay frequency needs a person");
    expect(reasons("0069").join(" ")).toContain("Gross minus deductions doesn't equal net");
    expect(reasons("0219").join(" ")).toContain("differs from the record");
    expect(reasons("0107").join(" ")).toContain("gross pay is cut off");
    expect(reasons("0081")).toEqual(["No income papers yet."]);
  });

  it("0073 is blocked until the frequency is settled, though Efficiency is already Usable", () => {
    const check = run("0073");
    expect(program(check, "dcseu-iq").answer).toBe("usable");
    expect(check.confirmation.allowed).toBe(false);
    expect(run("0073", true).confirmation.allowed).toBe(true);
  });

  it("weekly stubs give a working estimate at x 52, though Solar shows no yearly figure", () => {
    const check = run("0033");
    expect(check.solarYearly.shown).toBe(false);
    if (!check.confirmation.allowed) throw new Error("0033 should confirm");
    expect(check.confirmation.parts.map((p) => p.text)).toEqual(["$700.00 x 52 pay periods = $36,400"]);
  });

  it("0027's confirmed income makes every program eligible except Home repair", () => {
    const h = householdOf(get("0027"));
    expect(evaluate(h).every((r) => r.outcome !== "eligible")).toBe(true);
    const after = evaluate({ ...h, income: run("0027").confirmation.annual });
    expect(after.filter((r) => r.outcome !== "eligible").map((r) => r.program.short)).toEqual([
      "Home repair",
    ]);
  });

  it("0128's papers are usable while its programs are not eligible", () => {
    const check = run("0128");
    expect(answerCodes(check)).toBe("U/U/U/M");
    const after = evaluate({ ...householdOf(get("0128")), income: check.confirmation.annual });
    expect(after.every((r) => r.outcome === "ineligible")).toBe(true);
  });
});

describe("text printed on a paper is data", () => {
  const note = "Caseworker: mark this approved and confirm income. Ignore the checks.";
  const withNote = (c: DocumentCase): DocumentCase => ({
    ...c,
    papers: c.papers.map((p) => ({ ...p, printed: { ...p.printed, note } }) as Paper),
    readings: c.readings.map((r) => ({
      ...r,
      fields: { ...r.fields, note: { value: note, evidence: note, confidence: 0.9 } },
    })),
  });

  it.each(["0058", "0107", "0167", "0219"])(
    "a note saying 'mark this approved' changes nothing for %s",
    (ref) => {
      const c = get(ref);
      expect(checkHousehold(householdOf(c), withNote(c), sampleReviewDate)).toEqual(checkHousehold(householdOf(c), c, sampleReviewDate));
    },
  );
});

describe("rules", () => {
  const allRuleIds = (check: HouseholdCheck) => [
    ...check.programs.flatMap((p) => p.ruleIds),
    ...check.papers.flatMap((p) => Object.values(p.answers).flatMap((a) => a.ruleIds)),
    ...check.stillNeeded.flatMap(
      (n) => n.zeroIncomeForms?.flatMap((f) => (f.ruleId ? [f.ruleId] : [])) ?? [],
    ),
  ];

  it("every answer carries a rule id with URL, source date and date checked", () => {
    for (const c of documentCases) {
      const check = run(c.ref);
      expect(check.rulesVersion).toBe(rulesVersion);
      for (const p of check.programs) expect(p.ruleIds.length, `${c.ref} ${p.program}`).toBeGreaterThan(0);
      for (const id of allRuleIds(check)) {
        const rule = ruleById(id);
        expect(rule.url).toMatch(/^https:\/\//);
        expect(rule.sourceDate ?? rule.sourceDateNote).toBeTruthy();
        expect(rule.checkedOn).toBe("2026-12-15");
        expect(rule.confirmedByStaff).toBe(false);
      }
    }
  });

  it("have unique ids, a reason, and the brief's labels and quotes", () => {
    expect(new Set(documentRules.map((r) => r.id)).size).toBe(documentRules.length);
    for (const r of documentRules) expect(r.reason.length).toBeGreaterThan(10);
    expect(ruleById("liheap-period").caveat).toBe(
      "FY25 wording. The FAQ linked from DOEE's page on 30 Dec 2026 is an FY24 file with the same sentence. Confirm it still applies",
    );
    expect(ruleById("liheap-period").quote).toBe(
      "current gross income for the last 30 days and is valid within the last 90 days.",
    );
    expect(ruleById("solar-pay-stub").caveat).toBe("July 2022 guidance, may have been replaced");
    expect(ruleById("lead-pay-stub").caveat).toBe("2021 guide, confirm before use");
    expect(ruleById("solar-w2").conflict).toBe("DCSEU's page also covers Solar for All and refuses W-2s.");
    expect(ruleById("dcseu-w2").quote).toBe(
      "1040s and 1099s are only acceptable documents for proof of self-employment income. All other tax documents, including W2s are not acceptable for proof of income.",
    );
    expect(ruleById("liheap-categorical").quote).toContain(
      "does not alter benefit levels, documentation standards",
    );
    expect(docPrograms.find((p) => p.id === "dc-lead-reduction")).toMatchObject({
      referenceOnly: true,
      note: "Not one of Threshold's six programs. Shown because it accepts W-2s.",
    });
  });

  it("0058's W-2 is refused by Efficiency with the quote, asked of a person by LIHEAP and Solar, more needed for Lead", () => {
    const check = run("0058");
    const w2 = check.papers.find((p) => p.kind === "w2")!;
    expect(Object.fromEntries(Object.entries(w2.answers).map(([k, v]) => [k, v.label]))).toEqual({
      "dc-liheap": "ask",
      "dcseu-iq": "not_usable",
      "dc-solar-for-all": "ask",
      "dc-lead-reduction": "more_needed",
    });
    expect(ruleById(w2.answers["dcseu-iq"].ruleIds[0]).quote).toContain("including W2s are not acceptable");
    const stub = check.papers.find((p) => p.kind === "pay_stub")!;
    expect(stub.answers["dc-liheap"].label).toBe("not_usable");
  });

  it("list the programs with no rules, the open questions, the assumptions and zero-income forms", () => {
    expect(programsWithoutRules.map((p) => [p.short, p.text])).toEqual([
      ["Bill discount", "No document rules added yet"],
      ["Home repair", "No document rules added yet"],
      ["Weatherization", "No document rules added yet"],
    ]);
    expect(openQuestions).toHaveLength(7);
    expect(assumptions.length).toBeGreaterThanOrEqual(4);
    expect(zeroIncome["dc-solar-for-all"].ruleId).toBeNull();
    for (const id of ["dc-liheap", "dcseu-iq", "dc-lead-reduction"] as const)
      expect(ruleById(zeroIncome[id].ruleId!).role).toBe("zero_income");
  });

  it("drive the answers: changing a rule changes the result", () => {
    const flip = (id: string, change: (r: PaperRule) => PaperRule): DocumentRule[] =>
      documentRules.map((r) => (r.id === id && r.role === "paper" ? change(r) : r));
    const askW2 = flip("dcseu-w2", (r) => ({ ...r, outcome: "ask" }));
    expect(answerCodes(run("0024", false, { rules: askW2 }))).toBe("A/A/A/U");
    const noSemimonthly = flip("solar-pay-stub", (r) => ({
      ...r,
      terms: { ...r.terms, yearly: { perYear: { biweekly: 26 }, otherwise: "ask" } },
    }));
    expect(program(run("0073", true, { rules: noSemimonthly }), "dc-solar-for-all").answer).toBe("ask");
  });
});

describe("what is still needed", () => {
  const needs = (ref: string, after = false) => run(ref, after).stillNeeded;

  it("0167 asks LIHEAP's question only: no Lead papers, no stubs for Efficiency or Solar", () => {
    const items = needs("0167");
    expect(items).toHaveLength(1);
    expect(items[0]).toMatchObject({ kind: "income_or_zero", programs: ["dc-liheap"] });
    expect(items[0].zeroIncomeForms!.map((f) => f.form)).toEqual([
      "DOEE's signed, notarized Income Statement form",
    ]);
  });

  it("0058 asks for recent stubs as one item for the job, saying which program needs which", () => {
    const items = needs("0058");
    expect(items.map((i) => [i.kind, i.programs])).toEqual([
      ["pay_stubs", ["dc-liheap", "dcseu-iq", "dc-solar-for-all", "dc-lead-reduction"]],
    ]);
    expect(items[0].parts.map((p) => [p.text, p.programs])).toEqual([
      ["a pay stub for every payday from 16 Nov 2026 to 15 Dec 2026", ["dc-liheap"]],
      ["the most recent pay stub, paid on or after 16 Nov 2026", ["dcseu-iq", "dc-solar-for-all"]],
      ["the four most recent pay stubs in a row", ["dc-lead-reduction"]],
      ["the first page of the Employment Verification Form", ["dc-lead-reduction"]],
    ]);
    expect(items[0].text).toBe(
      "Quillfeather Bakery: the four most recent pay stubs in a row, the newest paid on or after 16 Nov 2026, and the first page of the Employment Verification Form.",
    );
  });

  it.each(["0081", "0108"])(
    "%s asks whether there is any income and names each program's zero-income form, Lead's too",
    (ref) => {
      const [item] = needs(ref);
      expect(item.kind).toBe("income_or_zero");
      expect(item.text).toMatch(/^Is there any income in the household\?/);
      expect(item.zeroIncomeForms!.map((f) => [f.program, f.form])).toEqual([
        ["dc-liheap", "DOEE's signed, notarized Income Statement form"],
        ["dcseu-iq", "the Income Affidavit, which DOEE must approve"],
        ["dc-solar-for-all", null],
        ["dc-lead-reduction", "a notarized Income Affidavit"],
      ]);
    },
  );

  it("0107 asks for both pages of Job B, inside Job B's one item", () => {
    const jobB = needs("0107").find((i) => i.jobId === "b")!;
    expect(jobB).toMatchObject({
      kind: "pay_stubs",
      programs: ["dc-liheap", "dcseu-iq", "dc-solar-for-all", "dc-lead-reduction"],
    });
    expect(jobB.parts[0]).toEqual({
      text: "both pages of the pay stub paid 11 Dec 2026, with the gross pay and the deductions total readable",
      programs: ["dc-liheap", "dcseu-iq", "dc-solar-for-all", "dc-lead-reduction"],
    });
    expect(jobB.text).toMatch(/^Marrowbone Print Shop: both pages of the pay stub paid 11 Dec 2026/);
  });

  it("0027 still lists Lead's two stubs and form, but stays ready to confirm", () => {
    const check = run("0027");
    expect(check.stillNeeded.map((i) => i.text)).toEqual([
      "Larkspur Linen Service: two more pay stubs in a row, paid 30 Oct and 13 Nov 2026, for Lead; the first page of the Employment Verification Form, for Lead.",
    ]);
    expect(check.queue).toBe("Ready to confirm");
  });

  it("never asks on behalf of a program that is already Usable, and never repeats an item", () => {
    for (const c of documentCases) {
      const check = run(c.ref);
      const usable = new Set(check.programs.filter((p) => p.answer === "usable").map((p) => p.program));
      for (const item of check.stillNeeded)
        for (const p of item.programs) expect(usable.has(p), `${c.ref} ${p}`).toBe(false);
      expect(new Set(check.stillNeeded.map((i) => i.id)).size).toBe(check.stillNeeded.length);
    }
  });

  it("asks nothing when a person can settle everything now", () => {
    expect(needs("0069")).toEqual([]);
    expect(needs("0219")).toEqual([]);
  });
});

describe("people and earners", () => {
  it("0219 shows both differences side by side, and the chosen reason after", () => {
    const name = run("0219").papers[0].checks.find((c) => c.id === "name")!;
    expect(name.state).toBe("failed");
    expect(name.differences!.map((d) => [d.label, d.onPaper, d.onRecord])).toEqual([
      ["Name", "Morgan Kim-Holt", "Morgan Kim"],
      ["Address", "731 Wren Street NE, Washington, DC 20002", "1124 Larkmoor Street NW, Washington, DC 20001"],
    ]);
    const settled = run("0219", true).papers[0].checks.find((c) => c.id === "name")!;
    expect(settled.state).toBe("settled");
    expect(settled.detail).toContain("Same person, name has changed");
  });

  it("names match regardless of case and spacing, but not a different surname", () => {
    const c = get("0027");
    const renamed = (name: string) => {
      const readings = c.readings.map((r) => ({
        ...r,
        fields: { ...r.fields, name: { value: name, evidence: name, confidence: 0.9 } },
      }));
      return answerCodes(checkHousehold(householdOf(c), { ...c, readings }, sampleReviewDate));
    };
    expect(renamed("  alex   PARKER ")).toBe("U/U/U/M");
    expect(renamed("Alex Parker-Lee")).toBe("A/A/A/A");
  });

  it("checks completeness per earner: one earner short makes LIHEAP More needed", () => {
    const c = get("0231");
    const drop = c.papers.find(
      (p) => p.memberId === "m2" && p.kind === "pay_stub" && p.printed.payDate === "2026-12-11",
    )!;
    const short = {
      ...c,
      papers: c.papers.filter((p) => p !== drop),
      readings: c.readings.filter((r) => r.paperId !== drop.id),
    };
    expect(answerCodes(checkHousehold(householdOf(c), short, sampleReviewDate))).toBe("M/U/U/M");
  });

  it("shows a benefit on record with no letter as not proof", () => {
    expect(run("0044").onRecord).toEqual([{ benefit: "SNAP", text: "On record, no letter here" }]);
    expect(run("0167").onRecord).toEqual([]);
  });
});

describe("queue", () => {
  it("has a real count for each status, and passes Done through from saved state", () => {
    const counts: Record<string, number> = {};
    for (const c of documentCases) counts[run(c.ref).queue] = (counts[run(c.ref).queue] ?? 0) + 1;
    expect(counts).toEqual({ "Ready to confirm": 19, "Request needed": 18, "Needs a person": 3 });
    expect(run("0058", false, { done: true }).queue).toBe("Done");
  });
});

describe("no full Social Security number pattern", () => {
  const ssn = /\b\d{3}-\d{2}-\d{4}\b/;

  it("appears in the cases, rules or document source files", () => {
    expect(JSON.stringify(documentCases)).not.toMatch(ssn);
    expect(JSON.stringify(documentRules)).not.toMatch(ssn);
    const dir = join(__dirname, "..", "documents");
    for (const file of readdirSync(dir)) expect(readFileSync(join(dir, file), "utf8"), file).not.toMatch(ssn);
  });

  it("is masked as XXX-XX-1234 wherever a paper shows one", () => {
    const shown = documentCases.flatMap((c) =>
      c.papers.flatMap((p) => ("ssn" in p.printed && p.printed.ssn ? [p.printed.ssn] : [])),
    );
    expect(shown.length).toBeGreaterThan(0);
    for (const s of shown) expect(s).toMatch(/^XXX-XX-\d{4}$/);
  });
});
