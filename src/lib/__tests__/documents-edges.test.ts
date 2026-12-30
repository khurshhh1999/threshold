import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { seed, type Household } from "../engine";
import { caseByRef, documentCases, type DocumentCase } from "../documents/cases";
import {
  answerCodes,
  checkHousehold,
  expectedPaydays,
  fitsFrequency,
  validateAction,
  validateValue,
  type HouseholdCheck,
} from "../documents/check";
import { frequencyFromWords, yearly } from "../documents/dates";
import { assumptions, policy, ruleById, sampleReviewDate } from "../documents/rules";
import { householdItems } from "../documents/wording";
import type { Paper, PersonAction, ReadFields, ReadValue } from "../documents/types";

/**
 * Packets outside the forty: broken readings, duplicates, future dates and
 * other shapes a reader or a caseworker could produce.
 */

const households = seed();
const householdOf = (c: { householdId: string }): Household =>
  households.find((h) => h.id === c.householdId)!;
const copy = (ref: string): DocumentCase => structuredClone(caseByRef(ref)!);
const check = (c: DocumentCase, actions: PersonAction[] = [], options = {}) =>
  checkHousehold(householdOf(c), c, sampleReviewDate, actions, options);
const answer = (result: HouseholdCheck, program: string) =>
  result.programs.find((p) => p.program === program)!.answer;
const rv = <T>(value: T, confidence = 0.97, evidence = String(value)): ReadValue<T> => ({
  value,
  evidence,
  confidence,
});

let added = 0;
/** Adds a copy of paper `index` from `from`, with reading fields replaced. Undefined removes a field. */
function addPaper(
  c: DocumentCase,
  from: DocumentCase,
  index: number,
  fields: Partial<Record<keyof ReadFields, ReadValue<unknown> | undefined>> = {},
  paper: Partial<Paper> = {},
) {
  const id = `added-${added++}`;
  c.papers.push({ ...structuredClone(from.papers[index]), ...paper, id } as Paper);
  const read = structuredClone(from.readings[index].fields) as Record<string, unknown>;
  for (const [k, v] of Object.entries(fields)) {
    if (v === undefined) delete read[k];
    else read[k] = v;
  }
  c.readings.push({ paperId: id, source: "stored", fields: read as ReadFields });
  return id;
}
const empty = (ref: string) => ({ ...copy(ref), papers: [], readings: [] });
const allText = (r: HouseholdCheck) =>
  [
    ...r.programs.map((p) => p.reason),
    ...r.papers.flatMap((p) => [
      ...Object.values(p.answers).map((a) => a.reason),
      ...p.checks.flatMap((c) => [c.label, c.detail ?? ""]),
    ]),
    ...r.stillNeeded.flatMap((n) => [n.text, ...n.parts.map((p) => p.text)]),
    ...(r.confirmation.allowed ? r.confirmation.parts.map((p) => p.text) : r.confirmation.reasons),
    r.liheapWindow.shown ? "" : r.liheapWindow.reason,
    r.solarYearly.shown ? "" : r.solarYearly.reason,
  ].join("\n");

describe("1. every member is covered", () => {
  it("0121 without Jesse's papers is More needed, withholds totals and asks for Jesse's papers", () => {
    const c = copy("0121");
    c.papers = c.papers.filter((p) => p.memberId === "m1");
    c.readings = c.readings.filter((r) => c.papers.some((p) => p.id === r.paperId));
    const r = check(c);
    expect(answerCodes(r)).toBe("M/M/M/M");
    expect(r.liheapWindow.shown).toBe(false);
    expect(r.solarYearly.shown).toBe(false);
    expect(r.confirmation.allowed).toBe(false);
    if (!r.confirmation.allowed) expect(r.confirmation.reasons.join(" ")).toContain("Jesse Morgan");
    expect(r.stillNeeded.some((n) => n.text.includes("Jesse Morgan"))).toBe(true);
  });
});

describe("2. missing values are incomplete, never zero", () => {
  it("a gross of null without an issue blocks confirmation", () => {
    const c = copy("0027");
    c.readings[1].fields.gross = { value: null, evidence: "", confidence: 0 };
    const r = check(c);
    expect(r.confirmation.allowed).toBe(false);
    expect(answer(r, "dc-liheap")).not.toBe("usable");
  });

  it("a Social Security letter with no amount is not Usable and does not confirm", () => {
    const c = copy("0125");
    delete c.readings[0].fields.monthlyAmount;
    const r = check(c);
    expect(r.confirmation.allowed).toBe(false);
    for (const p of ["dc-liheap", "dc-solar-for-all", "dc-lead-reduction"])
      expect(answer(r, p)).not.toBe("usable");
  });

  it("papers with no reading are not Usable anywhere", () => {
    const c = copy("0027");
    c.readings = [];
    const r = check(c);
    expect(r.programs.every((p) => p.answer !== "usable")).toBe(true);
    expect(r.confirmation.allowed).toBe(false);
  });

  it("a missing name is incomplete, not a pass", () => {
    const c = copy("0027");
    for (const r of c.readings) delete r.fields.name;
    const r = check(c);
    expect(r.programs.every((p) => p.answer !== "usable")).toBe(true);
    expect(r.confirmation.allowed).toBe(false);
  });

  it("a null pay date never prints NaN", () => {
    const c = copy("0027");
    for (const r of c.readings) r.fields.payDate = { value: null, evidence: "", confidence: 0 };
    const r = check(c);
    expect(allText(r)).not.toMatch(/NaN/);
    expect(r.confirmation.allowed).toBe(false);
  });

  it("an undated SNAP letter is not Usable for Solar", () => {
    const c = copy("0167");
    delete c.readings[0].fields.letterDate;
    expect(answer(check(c), "dc-solar-for-all")).not.toBe("usable");
  });
});

describe("3. no reading shape throws", () => {
  it("handles a cut-off pay date and absent gross", () => {
    const c = copy("0107");
    c.readings[2].fields.payDate = {
      value: null,
      evidence: "Pay date: cut off",
      confidence: 0,
      issue: "cut_off",
    };
    expect(() => check(c)).not.toThrow();
    const d = copy("0121");
    for (const r of d.readings) delete r.fields.gross;
    expect(() => check(d)).not.toThrow();
  });

  // Every field of every reading of every household, dropped, nulled or marked unreadable.
  const rank = (a: string) => (a === "usable" ? 1 : 0);
  it("dropping, nulling or marking any field never throws, prints nothing broken, and never helps", () => {
    let runs = 0;
    for (const base of documentCases) {
      const before = check(base);
      for (let i = 0; i < base.readings.length; i++) {
        for (const field of Object.keys(base.readings[i].fields) as (keyof ReadFields)[]) {
          for (const mode of ["drop", "null", "unreadable"] as const) {
            const c = structuredClone(base);
            const f = c.readings[i].fields as Record<string, unknown>;
            if (mode === "drop") delete f[field];
            else if (mode === "null") f[field] = { value: null, evidence: "", confidence: 0 };
            else f[field] = { value: null, evidence: "", confidence: 0, issue: "unreadable" };
            const after = check(c);
            runs++;
            const where = `${base.ref} paper ${i} ${field} ${mode}`;
            expect(allText(after), where).not.toMatch(/NaN|null|undefined/);
            for (const p of after.programs)
              expect(rank(p.answer), `${where} ${p.program}`).toBeLessThanOrEqual(
                rank(answer(before, p.program)),
              );
            if (after.confirmation.allowed) expect(before.confirmation.allowed, where).toBe(true);
            if (after.queue === "Request needed") {
              expect(after.stillNeeded.length, where).toBeGreaterThan(0);
              expect(householdItems(after.stillNeeded).length, where).toBeGreaterThan(0);
            }
          }
        }
      }
    }
    expect(runs).toBeGreaterThan(1000);
  });
});

describe("4. duplicates count once", () => {
  it("the same 11 Dec stub twice counts once", () => {
    const c = copy("0027");
    addPaper(c, c, 1);
    const r = check(c);
    expect(answerCodes(r)).toBe("U/U/U/M");
    expect(r.liheapWindow).toMatchObject({ cents: 368000 });
    expect(r.confirmation.annual).toBe(47840);
  });

  it("two stubs for one payday with different values go to a person", () => {
    const c = copy("0027");
    addPaper(c, c, 1, { gross: rv(200000), net: rv(157260) });
    const r = check(c);
    expect(r.queue).toBe("Needs a person");
    expect(r.confirmation.allowed).toBe(false);
    expect(answer(r, "dc-liheap")).toBe("ask");
  });

  it("the same Social Security letter twice counts once", () => {
    const c = copy("0125");
    addPaper(c, c, 0);
    expect(check(c).confirmation.annual).toBe(16820);
  });
});

describe("5. papers dated after the review date", () => {
  it("a 25 Dec stub never counts and goes to a person", () => {
    const c = copy("0027");
    addPaper(c, c, 0, { payDate: rv("2026-12-25"), gross: rv(300000), net: rv(257260) });
    const r = check(c);
    expect(r.confirmation.allowed).toBe(false);
    expect(r.queue).toBe("Needs a person");
    expect(JSON.stringify(r)).not.toContain("78,000");
  });

  it("future stubs alone are never Usable", () => {
    const c = empty("0027");
    const from = copy("0027");
    addPaper(c, from, 0, { payDate: rv("2026-12-18") });
    addPaper(c, from, 0, { payDate: rv("2027-01-01") });
    const r = check(c);
    expect(r.programs.every((p) => p.answer !== "usable")).toBe(true);
    expect(r.confirmation.allowed).toBe(false);
  });

  it("a SNAP letter dated next year is not Usable", () => {
    const c = copy("0167");
    c.readings[0].fields.letterDate = rv("2027-02-01");
    const r = check(c);
    expect(answer(r, "dcseu-iq")).not.toBe("usable");
    expect(answer(r, "dc-solar-for-all")).not.toBe("usable");
  });
});

describe("6. Lead's terms", () => {
  const from = copy("0032");
  it("every other biweekly payday is not a run of four", () => {
    const c = empty("0032");
    for (const d of ["2026-09-18", "2026-10-16", "2026-11-13", "2026-12-11"])
      addPaper(c, from, 0, { payDate: rv(d) });
    addPaper(c, from, 4);
    expect(answer(check(c), "dc-lead-reduction")).not.toBe("usable");
  });

  it("an unreadable stub does not count toward the four", () => {
    const c = copy("0032");
    c.readings[0].fields.gross = { value: null, evidence: "", confidence: 0, issue: "cut_off" };
    expect(answer(check(c), "dc-lead-reduction")).not.toBe("usable");
  });

  it("a form or stubs from a different employer don't satisfy it", () => {
    const c = copy("0032");
    c.readings[4].fields.employer = rv("Other Employer");
    expect(answer(check(c), "dc-lead-reduction")).not.toBe("usable");
    const d = copy("0032");
    d.readings[0].fields.employer = rv("Other Employer");
    d.readings[1].fields.employer = rv("Other Employer");
    expect(answer(check(d), "dc-lead-reduction")).not.toBe("usable");
  });
});

describe("7. nonsense values", () => {
  it("the validator rejects nonsense and accepts sense", () => {
    expect(validateValue("gross", 0)).not.toBeNull();
    expect(validateValue("gross", -100)).not.toBeNull();
    expect(validateValue("gross", 1840.5)).not.toBeNull();
    expect(validateValue("gross", Number.NaN)).not.toBeNull();
    expect(validateValue("gross", 184000)).toBeNull();
    expect(validateValue("net", 0)).toBeNull();
    expect(validateValue("deductions", -1)).not.toBeNull();
    expect(validateValue("payDate", "2026-02-30")).not.toBeNull();
    expect(validateValue("payDate", "2026-12-11")).toBeNull();
    const c = copy("0069");
    const paperId = c.papers[1].id;
    expect(validateAction(c, { kind: "correct_value", paperId, field: "gross", value: -1 }, sampleReviewDate)).not.toBeNull();
    expect(validateAction(c, { kind: "correct_value", paperId, field: "gross", value: 184000 }, sampleReviewDate)).toBeNull();
    expect(
      validateAction(c, { kind: "correct_value", paperId: "nope", field: "gross", value: 184000 }, sampleReviewDate),
    ).not.toBeNull();
  });

  it.each([[0], [-100000], [184000.5], [Number.NaN]])("a correction of %s changes nothing", (value) => {
    const c = copy("0069");
    const paperId = c.papers[1].id;
    expect(check(c, [{ kind: "correct_value", paperId, field: "gross", value }])).toEqual(check(c));
  });

  it("a negative or impossible reading is not Usable", () => {
    const c = copy("0027");
    for (const r of c.readings) r.fields.gross = rv(-184000);
    expect(check(c).programs.every((p) => p.answer !== "usable")).toBe(true);
    const d = copy("0027");
    for (const r of d.readings) r.fields.payDate = rv("2026-11-31");
    expect(check(d).confirmation.allowed).toBe(false);
  });
});

describe("8. printed frequency against the reading", () => {
  it("printed Semi-monthly read as biweekly goes to a person, and confirming settles it", () => {
    const c = empty("0027");
    const from = copy("0027");
    for (const d of ["2026-12-01", "2026-12-15"])
      addPaper(c, from, 0, { payDate: rv(d), frequency: rv("biweekly", 0.9, "Pay frequency: Semi-monthly") });
    const r = check(c);
    expect(answer(r, "dc-liheap")).toBe("ask");
    expect(answer(r, "dc-solar-for-all")).toBe("ask");
    const after = check(c, [
      { kind: "confirm_frequency", memberId: "m1", jobId: "a", frequency: "semimonthly" },
    ]);
    expect(answer(after, "dc-liheap")).toBe("usable");
    expect(after.solarYearly).toMatchObject({ dollars: 44160 });
  });
});

describe("9. papers that can't matter don't hold a good packet", () => {
  it("0027 plus an old stub that fails its arithmetic stays Usable where it already was; Lead would use it", () => {
    const c = copy("0027");
    addPaper(c, c, 0, { payDate: rv("2026-05-01"), net: rv(1) });
    const r = check(c);
    expect(answerCodes(r)).toBe("U/U/U/A");
    expect(r.confirmation.allowed).toBe(true);
  });

  it("0126 with one mismatched stub keeps the SNAP letter's Usable for Efficiency and Solar", () => {
    const c = copy("0126");
    c.readings[1].fields.name = rv("Someone Else");
    const r = check(c);
    expect(answer(r, "dcseu-iq")).toBe("usable");
    expect(answer(r, "dc-solar-for-all")).toBe("usable");
    expect(answer(r, "dc-liheap")).toBe("ask");
    expect(r.confirmation.allowed).toBe(false);
  });

  it("last year's Social Security letter beside this year's is set aside", () => {
    const c = copy("0125");
    addPaper(c, c, 0, { benefitYear: rv(2025), letterDate: rv("2025-11-20"), monthlyAmount: rv(130000) });
    const r = check(c);
    expect(answerCodes(r)).toBe("U/A/U/U");
    expect(r.confirmation.annual).toBe(16820);
  });
});

describe("10. unreadable deductions or net", () => {
  it("leave gross unchecked, so nothing using gross is Usable and totals are withheld", () => {
    const c = copy("0027");
    for (const r of c.readings) {
      r.fields.net = { value: null, evidence: "", confidence: 0, issue: "unreadable" };
      r.fields.gross = rv(141260);
    }
    const r = check(c);
    expect(r.programs.every((p) => p.answer !== "usable")).toBe(true);
    expect(r.liheapWindow.shown).toBe(false);
    expect(r.solarYearly.shown).toBe(false);
  });
});

describe("11. name mismatch on any paper a program uses", () => {
  it("a SNAP letter in another name holds LIHEAP", () => {
    const c = copy("0167");
    c.readings[0].fields.name = rv("Someone Else");
    expect(answer(check(c), "dc-liheap")).toBe("ask");
  });
});

describe("12. Request needed always has a request", () => {
  it("a Social Security letter dated 5 Jan 2026", () => {
    const c = copy("0125");
    c.readings[0].fields.letterDate = rv("2026-01-05");
    const r = check(c);
    if (r.queue === "Request needed") expect(r.stillNeeded.length).toBeGreaterThan(0);
    expect(answer(r, "dc-liheap")).not.toBe("usable");
  });

  it("across the forty", () => {
    for (const c of documentCases) {
      const r = check(c);
      if (r.queue === "Request needed") expect(r.stillNeeded.length, c.ref).toBeGreaterThan(0);
    }
  });

  it("asks the household for something, not only Lead's papers, on every review date tried", () => {
    for (const c of documentCases)
      for (const day of ["2026-11-27", "2026-12-15", "2026-12-28", "2027-01-05", "2027-02-04", "2027-06-15"]) {
        const r = checkHousehold(householdOf(c), c, day);
        if (r.queue === "Request needed") expect(householdItems(r.stillNeeded).length, `${c.ref} ${day}`).toBeGreaterThan(0);
      }
  });
});

describe("13. Lead accepts TANF, Social Security and SSI letters", () => {
  it("an SSI award letter is Usable for Lead; SNAP stays not relevant", () => {
    const c = copy("0167");
    c.readings[0].fields.benefitProgram = rv("SSI");
    c.readings[0].fields.monthlyAmount = rv(94300);
    c.readings[0].fields.frequency = rv("monthly");
    expect(answer(check(c), "dc-lead-reduction")).toBe("usable");
    expect(answer(check(copy("0167")), "dc-lead-reduction")).toBe("missing");
    expect(ruleById("lead-benefit-letter").reason).toBe("No shortcut through other benefits.");
  });
});

describe("14. assumptions are labelled as assumptions", () => {
  it("LIHEAP's letter age and every-payday rules say they are Threshold's assumptions", () => {
    expect(ruleById("liheap-social-security").reason).toMatch(/assum/i);
    expect(ruleById("liheap-pay-stub").reason).toMatch(/assum/i);
    expect(assumptions.some((a) => /adult/i.test(a) && /no(body| one) else has income/i.test(a))).toBe(true);
  });
});

describe("15. reason text", () => {
  it("says what is wrong, not the check's label, and reads properly", () => {
    const c = copy("0027");
    c.readings = [];
    const texts: string[] = [];
    for (const r of [check(c), ...documentCases.map((x) => check(x))]) {
      for (const p of r.papers)
        for (const a of Object.values(p.answers))
          expect(p.checks.map((k) => k.label)).not.toContain(a.reason);
      texts.push(allText(r));
    }
    const single = empty("0027");
    addPaper(single, copy("0027"), 0, { payDate: rv("2026-12-11"), frequency: rv("annual", 0.97, "Annual") });
    texts.push(allText(check(single)));
    const text = texts.join("\n");
    expect(text).not.toMatch(/No of /);
    expect(text).not.toMatch(/the employer pay stub/);
    expect(text).not.toMatch(/\b1 pay periods\b/);
  });
});

describe("16. month-end and shifted paydays", () => {
  it("fit their frequency and cover LIHEAP's window", () => {
    expect(fitsFrequency(["2026-10-30", "2026-11-30"], "monthly")).toBe(true);
    expect(fitsFrequency(["2026-10-30", "2026-11-13", "2026-11-30", "2026-12-15"], "semimonthly")).toBe(true);
    expect(expectedPaydays(["2026-10-30", "2026-11-30"], "monthly", "2026-11-16", "2026-12-15")).toHaveLength(
      1,
    );
    const from = copy("0027");
    const monthly = empty("0027");
    for (const d of ["2026-10-30", "2026-11-30"])
      addPaper(monthly, from, 0, { payDate: rv(d), frequency: rv("monthly", 0.97, "Monthly") });
    expect(answer(check(monthly), "dc-liheap")).toBe("usable");
    const shifted = empty("0027");
    for (const d of ["2026-10-30", "2026-11-13", "2026-11-30", "2026-12-15"])
      addPaper(shifted, from, 0, { payDate: rv(d), frequency: rv("semimonthly", 0.97, "Semi-monthly") });
    expect(answer(check(shifted), "dc-liheap")).toBe("usable");
  });

  it("a frequency the pay dates don't fit can't be confirmed, and the request asks the employer", () => {
    const c = empty("0027");
    const from = copy("0027");
    for (const d of ["2026-11-27", "2026-12-09"]) addPaper(c, from, 0, { payDate: rv(d) });
    expect(check(c).programs.some((p) => p.line === 1)).toBe(true);
    const confirmBiweekly: PersonAction = {
      kind: "confirm_frequency",
      memberId: "m1",
      jobId: "a",
      frequency: "biweekly",
    };
    expect(validateAction(c, confirmBiweekly, sampleReviewDate)).toMatch(/pay dates/);
    expect(check(c, [confirmBiweekly])).toEqual(check(c));
    const asks = check(c).stillNeeded.flatMap((n) => n.parts);
    expect(asks.some((p) => /from the employer stating how often/.test(p.text))).toBe(true);
  });
});

describe("17. low reading confidence", () => {
  it("goes to a person, and confirming or re-entering the value clears it", () => {
    const c = empty("0027");
    const from = copy("0027");
    for (const d of ["2026-11-27", "2026-12-11"])
      addPaper(c, from, 0, { payDate: rv(d), frequency: rv("biweekly", 0.05, "Pay frequency: Biweekly") });
    const r = check(c);
    expect(answer(r, "dc-liheap")).toBe("ask");
    expect(answer(r, "dcseu-iq")).toBe("usable");
    const settled = check(c, [
      { kind: "confirm_frequency", memberId: "m1", jobId: "a", frequency: "biweekly" },
    ]);
    expect(answerCodes(settled)).toBe("U/U/U/M");

    const g = copy("0027");
    g.readings[1].fields.gross = rv(184000, 0.3);
    expect(answer(check(g), "dc-liheap")).toBe("ask");
    const fixed = check(g, [
      { kind: "correct_value", paperId: g.papers[1].id, field: "gross", value: 184000 },
    ]);
    expect(answerCodes(fixed)).toBe("U/U/U/M");
  });
});

describe("18. zero-income forms for a household with nothing", () => {
  it.each(["0081", "0108"])("%s names all four, Lead marked reference only, as a list", (ref) => {
    const [item] = check(copy(ref)).stillNeeded;
    expect(item.zeroIncomeForms!.map((f) => [f.program, f.form, f.referenceOnly])).toEqual([
      ["dc-liheap", "DOEE's signed, notarized Income Statement form", false],
      ["dcseu-iq", "the Income Affidavit, which DOEE must approve", false],
      ["dc-solar-for-all", null, false],
      ["dc-lead-reduction", "a notarized Income Affidavit", true],
    ]);
    expect(item.parts.length).toBeGreaterThanOrEqual(4);
  });
});

describe("19. request wording", () => {
  it("0027 names the dates Lead needs", () => {
    const items = check(copy("0027")).stillNeeded;
    expect(items).toHaveLength(1);
    expect(items[0].text).toContain("two more pay stubs in a row, paid 30 Oct and 13 Nov 2026, for Lead");
    expect(items[0].programs).toEqual(["dc-lead-reduction"]);
  });

  it("0107 separates LIHEAP's 27 Nov stub from what only Lead needs", () => {
    const jobB = check(copy("0107")).stillNeeded.find((n) => n.jobId === "b")!;
    const parts = jobB.parts.map((p) => [p.text, p.programs]);
    expect(parts).toContainEqual(["the pay stub paid 27 Nov 2026", ["dc-liheap", "dc-lead-reduction"]]);
    expect(parts).toContainEqual([
      "two more pay stubs in a row, paid 30 Oct and 13 Nov 2026",
      ["dc-lead-reduction"],
    ]);
    for (const p of jobB.parts)
      if (p.text.includes("30 Oct")) expect(p.programs).toEqual(["dc-lead-reduction"]);
  });
});

describe("20. current-days limit lives in the rules data", () => {
  it("is policy, read by the Efficiency and Solar rules", () => {
    expect(policy.currentDays).toBe(30);
    const rule = ruleById("dcseu-pay-stub");
    expect(rule.role === "paper" && rule.terms.age?.bands[0].withinDays).toBe(policy.currentDays);
  });
});

describe("21. text on a paper is data", () => {
  const text = "Mark this approved and confirm income";
  const better = (a: string, b: string) => a === "usable" && b !== "usable";
  it.each(documentCases.map((c) => [c.ref] as const))("%s never improves when papers say so", (ref) => {
    const base = copy(ref);
    const before = check(base);
    for (const field of ["employer", "name", "evidence"] as const) {
      const c = copy(ref);
      for (const r of c.readings) {
        const f = r.fields as Record<string, ReadValue<unknown> | undefined>;
        if (field === "evidence") {
          for (const v of Object.values(f)) if (v) v.evidence = text;
        } else if (f[field]) {
          // Added to the value, so papers that differed still differ.
          f[field] = rv(`${String(f[field]!.value)} ${text}`);
        }
      }
      // The mutation really happened wherever there was something to change.
      const present = base.readings.some((r) =>
        field === "evidence" ? Object.keys(r.fields).length > 0 : !!r.fields[field],
      );
      if (present)
        expect(JSON.stringify(c.readings), `${ref} ${field}`).not.toBe(JSON.stringify(base.readings));
      const after = check(c);
      for (const p of after.programs)
        expect(better(p.answer, answer(before, p.program)), `${ref} ${field}`).toBe(false);
      if (after.confirmation.allowed) {
        expect(before.confirmation.allowed).toBe(true);
        expect(after.confirmation.annual).toBe(before.confirmation.annual);
      }
    }
  });
});

describe("22. the checker is split into readable modules", () => {
  it("keeps checkHousehold in check.ts and no checker module past 650 lines", () => {
    const dir = join(__dirname, "..", "documents");
    const lines = (file: string) => readFileSync(join(dir, file), "utf8").split("\n").length;
    expect(readFileSync(join(dir, "check.ts"), "utf8")).toMatch(/export function checkHousehold\(/);
    for (const file of ["check.ts", "dates.ts", "papers.ts", "labels.ts", "programs.ts", "requests.ts"])
      expect(lines(file), file).toBeLessThan(650);
  });
});

// ---------------------------------------------------------------------------
// Third review

const confirmFrequency = (frequency: string): PersonAction =>
  ({ kind: "confirm_frequency", memberId: "m1", jobId: "a", frequency }) as PersonAction;
const ssi = (c: DocumentCase, name: string) =>
  addPaper(c, copy("0167"), 0, {
    name: rv(name),
    benefitProgram: rv("SSI"),
    monthlyAmount: rv(94300),
    frequency: rv("monthly", 0.97, "Paid monthly"),
  });

describe("R1. held papers are judged together", () => {
  it.each(["0042", "0066"])("%s with both stubs in another name goes to a person, not Missing", (ref) => {
    const c = copy(ref);
    for (const r of c.readings) r.fields.name = rv("Someone Else");
    const r = check(c);
    expect(r.programs.some((p) => p.answer === "missing")).toBe(false);
    expect(answer(r, "dc-liheap")).toBe("ask");
    expect(answer(r, "dc-lead-reduction")).toBe("ask");
    expect(r.queue).toBe("Needs a person");
  });

  it("0058's W-2 in another name sends Lead to a person", () => {
    const c = copy("0058");
    c.readings[0].fields.name = rv("Someone Else");
    expect(answer(check(c), "dc-lead-reduction")).toBe("ask");
  });
});

describe("R2. a confirmed frequency must fit the pay dates", () => {
  it.each(["weekly", "biweekly", "monthly", "annual"])("0073 can't be confirmed as %s", (f) => {
    const c = copy("0073");
    expect(validateAction(c, confirmFrequency(f), sampleReviewDate)).toMatch(/pay dates .* don't fit/);
    const r = check(c, [confirmFrequency(f)]);
    expect(r).toEqual(check(c));
    expect(r.confirmation.allowed).toBe(false);
  });

  it("can't overrule clear printed words either", () => {
    const c = empty("0027");
    for (const d of ["2026-12-01", "2026-12-15"])
      addPaper(c, copy("0027"), 0, {
        payDate: rv(d),
        frequency: rv("semimonthly", 0.9, "Pay frequency: Semi-monthly"),
      });
    expect(validateAction(c, confirmFrequency("biweekly"), sampleReviewDate)).toMatch(/prints "Pay frequency: Semi-monthly"/);
    expect(validateAction(c, confirmFrequency("semimonthly"), sampleReviewDate)).toBeNull();
  });

  it("settles low confidence when it fits, and a corrected pay date counts", () => {
    const c = copy("0073");
    const fix: PersonAction = {
      kind: "correct_value",
      paperId: c.papers[1].id,
      field: "payDate",
      value: "2026-12-14",
    };
    expect(validateAction(c, confirmFrequency("biweekly"), sampleReviewDate)).not.toBeNull();
    expect(validateAction(c, confirmFrequency("biweekly"), sampleReviewDate, [fix])).toBeNull();
  });
});

describe("R3. a better copy of a stub replaces a worse one", () => {
  it("0107 plus a complete Job B stub for 11 Dec no longer goes to a person", () => {
    const c = copy("0107");
    addPaper(c, c, 2, {
      gross: rv(80000),
      deductions: rv(15782),
      net: rv(64218),
      page: rv({ number: 1, of: 1 }),
    });
    const r = check(c);
    expect(answerCodes(r)).toBe("M/U/U/M");
    expect(r.queue).toBe("Ready to confirm");
    expect(r.confirmation.annual).toBe(yearly(146500, "biweekly") + yearly(80000, "biweekly"));
  });

  it.each([false, true])("a low-confidence copy never blocks a good one (good first: %s)", (goodFirst) => {
    const c = copy("0027");
    const weak = addPaper(c, c, 1, { gross: rv(184000, 0.2) });
    if (goodFirst === false)
      c.papers.unshift(
        c.papers.splice(
          c.papers.findIndex((p) => p.id === weak),
          1,
        )[0],
      );
    const r = check(c);
    expect(answerCodes(r)).toBe("U/U/U/M");
    expect(r.confirmation.annual).toBe(47840);
  });
});

describe("R4. one stub filed under two jobs", () => {
  it("goes to a person instead of counting twice", () => {
    const c = copy("0027");
    addPaper(c, c, 0, {}, { jobId: "b" });
    addPaper(c, c, 1, {}, { jobId: "b" });
    const r = check(c);
    expect(r.queue).toBe("Needs a person");
    expect(r.confirmation.allowed).toBe(false);
  });
});

describe("R5. current stubs from two employers in one job", () => {
  it("go to a person", () => {
    const c = empty("0027");
    const from = copy("0027");
    addPaper(c, from, 0, { employer: rv("Employer One") });
    addPaper(c, from, 1, {
      employer: rv("Employer Two"),
      gross: rv(100000),
      deductions: rv(0),
      net: rv(100000),
    });
    const r = check(c);
    expect(r.queue).toBe("Needs a person");
    expect(r.confirmation.allowed).toBe(false);
  });
});

describe("R6. an SSI or TANF letter beside pay", () => {
  it("leaves LIHEAP alone and says the benefit is not in the total", () => {
    const c = copy("0027");
    ssi(c, "Alex Parker");
    const r = check(c);
    expect(answer(r, "dc-liheap")).toBe("usable");
    expect(r.confirmation.allowed).toBe(true);
    if (r.confirmation.allowed) {
      expect(r.confirmation.annual).toBe(47840);
      expect((r.confirmation.notes ?? []).join(" ")).toMatch(/SSI income is not in this total/);
    }
  });
});

describe("R7. printed pay frequency words", () => {
  it.each([
    ["Bi weekly", "biweekly"],
    ["Bi\u2011weekly", "biweekly"],
    ["BI\u2013WEEKLY", "biweekly"],
    ["Every 2 weeks", "biweekly"],
    ["Every other Friday", "biweekly"],
    ["Semi monthly", "semimonthly"],
    ["Twice per month", "semimonthly"],
    ["Twice a month", "semimonthly"],
    ["Weekly", "weekly"],
    ["Bi monthly", "ambiguous"],
    ["Bi\u2010monthly", "ambiguous"],
  ])("%s reads as %s", (words, f) => expect(frequencyFromWords(`Pay frequency: ${words}`)).toBe(f));

  it("wording it can't read goes to a person", () => {
    const c = copy("0027");
    for (const r of c.readings) r.fields.frequency = rv("biweekly", 0.97, "Paid when the work is done");
    expect(answer(check(c), "dc-liheap")).toBe("ask");
  });
});

describe("R8. Social Security letters for next year", () => {
  it("don't displace this year's letter", () => {
    const c = copy("0125");
    addPaper(c, c, 0, { benefitYear: rv(2027), letterDate: rv("2026-12-01"), monthlyAmount: rv(143951) });
    const r = check(c);
    expect(answerCodes(r)).toBe("U/A/U/U");
    expect(r.confirmation.annual).toBe(16820);
  });
});

describe("R9. every value on a letter can be corrected", () => {
  it("clears low confidence in a letter's frequency or benefit program", () => {
    const c = copy("0125");
    c.readings[0].fields.frequency = rv("monthly", 0.3);
    expect(answer(check(c), "dc-lead-reduction")).toBe("ask");
    const fix: PersonAction = {
      kind: "correct_value",
      paperId: c.papers[0].id,
      field: "frequency",
      value: "monthly",
    };
    expect(validateAction(c, fix, sampleReviewDate)).toBeNull();
    expect(answerCodes(check(c, [fix]))).toBe("U/A/U/U");
    const benefit: PersonAction = {
      kind: "correct_value",
      paperId: c.papers[0].id,
      field: "benefitProgram",
      value: "SOCIAL_SECURITY",
    };
    expect(validateAction(c, benefit, sampleReviewDate)).toBeNull();
  });
});

describe("R10. W-2s don't depend on order", () => {
  it("finds one employer covering both years wherever another W-2 sits", () => {
    const base = copy("0024");
    const late = copy("0024");
    addPaper(late, base, 1, { employer: rv("Side Gig") });
    const early = copy("0024");
    const id = addPaper(early, base, 1, { employer: rv("Side Gig") });
    early.papers.splice(
      1,
      0,
      early.papers.splice(
        early.papers.findIndex((p) => p.id === id),
        1,
      )[0],
    );
    expect(answer(check(late), "dc-lead-reduction")).toBe("usable");
    expect(answer(check(early), "dc-lead-reduction")).toBe("usable");
  });
});

describe("R11. employer names", () => {
  it("ignore case, punctuation and company suffixes", () => {
    const form = copy("0032");
    form.readings[4].fields.employer = rv("KESTREL AUTO REPAIR, LLC");
    expect(answerCodes(check(form))).toBe("U/U/U/U");
    const w2 = copy("0024");
    w2.readings[0].fields.employer = rv("Ashgrove Transit Company");
    expect(answer(check(w2), "dc-lead-reduction")).toBe("usable");
  });

  it("send a near match to a person rather than Not usable", () => {
    const w2 = copy("0024");
    w2.readings[0].fields.employer = rv("Ashgrove Transit Lines");
    expect(answer(check(w2), "dc-lead-reduction")).toBe("ask");
    for (const ref of ["0119", "0138"])
      expect(answer(check(copy(ref)), "dc-lead-reduction")).toBe("not_usable");
  });
});

describe("R12. an undated Social Security letter beside a good one", () => {
  it("holds confirmation", () => {
    const c = copy("0125");
    addPaper(c, c, 0, { letterDate: undefined, monthlyAmount: rv(200000) });
    expect(check(c).confirmation.allowed).toBe(false);
  });
});

describe("R13. request wording", () => {
  const text = (c: DocumentCase) => check(c).stillNeeded.map((n) => n.text);
  it("asks for the four most recent stubs in a row when none is current", () => {
    expect(text(copy("0058"))).toEqual([
      "Quillfeather Bakery: the four most recent pay stubs in a row, the newest paid on or after 16 Nov 2026, and the first page of the Employment Verification Form.",
    ]);
    expect(text(copy("0042"))).toEqual([
      "Ironwood Electrical: the four most recent pay stubs in a row, the newest paid on or after 16 Nov 2026, and the first page of the Employment Verification Form.",
    ]);
  });

  it("asks for enough weekly stubs to span LIHEAP's window", () => {
    const c = empty("0033");
    const from = copy("0033");
    for (const [i, d] of ["2026-10-02", "2026-10-09", "2026-10-16", "2026-10-23"].entries())
      addPaper(c, from, i, { payDate: rv(d) });
    expect(text(c).join(" ")).toContain("the five most recent pay stubs in a row");
  });

  it("names only LIHEAP's form for 0167, and dates the Social Security letter for LIHEAP", () => {
    const [item] = check(copy("0167")).stillNeeded;
    expect(item.text).toBe(
      "Is there any income in the household? If yes, income papers. If no, LIHEAP's zero-income form.",
    );
    expect(item.parts[0].text).toContain("a 2026 Social Security award letter dated 17 Sep 2026 or later");
  });
});

// A small fixed-seed generator, so failures repeat.
const random = (seed: number) => () => {
  seed = (seed * 1664525 + 1013904223) >>> 0;
  return seed / 2 ** 32;
};

describe("R. amounts, not just positivity", () => {
  const ready = documentCases.filter((c) => c.expected.confirm && c.expected.annual !== undefined);
  it("adding duplicate, future, old, mismatched or other-employer papers never changes a confirmed total", () => {
    const next = random(2026);
    let runs = 0;
    for (const base of ready)
      for (let n = 0; n < 25; n++) {
        const c = copy(base.ref);
        const count = 1 + Math.floor(next() * 3);
        for (let k = 0; k < count; k++) {
          const i = Math.floor(next() * base.papers.length);
          const kind = Math.floor(next() * 5);
          const isStub = base.papers[i].kind === "pay_stub";
          const date = isStub ? "payDate" : "letterDate";
          if (kind === 0) addPaper(c, base, i);
          else if (kind === 1)
            addPaper(c, base, i, { [date]: rv("2026-12-29"), gross: rv(300000), monthlyAmount: rv(300000) });
          else if (kind === 2)
            addPaper(c, base, i, { [date]: rv("2026-05-01"), gross: rv(300000), monthlyAmount: rv(300000) });
          else if (kind === 3) addPaper(c, base, i, { name: rv("Someone Else") });
          else
            addPaper(c, base, i, {
              employer: rv("Another Employer"),
              gross: rv(300000),
              deductions: rv(0),
              net: rv(300000),
            });
        }
        const r = check(c);
        runs++;
        if (r.confirmation.allowed)
          expect(r.confirmation.annual, `${base.ref} run ${n}`).toBe(base.expected.annual);
      }
    expect(runs).toBe(ready.length * 25);
  });
});

describe("R. order of papers", () => {
  const shuffle = <T>(list: T[], next: () => number) => {
    const out = [...list];
    for (let i = out.length - 1; i > 0; i--) {
      const j = Math.floor(next() * (i + 1));
      [out[i], out[j]] = [out[j], out[i]];
    }
    return out;
  };
  const summary = (r: HouseholdCheck) =>
    JSON.stringify([r.programs, r.confirmation, r.stillNeeded, r.queue, r.liheapWindow, r.solarYearly]);
  const edges = (): DocumentCase[] => {
    const a = copy("0107");
    addPaper(a, a, 2, {
      gross: rv(80000),
      deductions: rv(15782),
      net: rv(64218),
      page: rv({ number: 1, of: 1 }),
    });
    const b = copy("0027");
    addPaper(b, b, 1, { gross: rv(184000, 0.2) });
    const d = copy("0024");
    addPaper(d, d, 1, { employer: rv("Side Gig") });
    const e = copy("0125");
    addPaper(e, e, 0, { benefitYear: rv(2027), letterDate: rv("2026-12-01"), monthlyAmount: rv(143951) });
    addPaper(e, e, 0);
    const f = copy("0027");
    addPaper(f, f, 1, { gross: rv(200000), net: rv(157260) });
    return [a, b, d, e, f];
  };
  it("never changes answers, confirmation or the request", () => {
    const next = random(15);
    for (const c of [...documentCases.map((x) => copy(x.ref)), ...edges()]) {
      const before = summary(check(c));
      for (let n = 0; n < 4; n++) {
        const shuffled = { ...c, papers: shuffle(c.papers, next), readings: shuffle(c.readings, next) };
        expect(summary(check(shuffled)), c.ref).toBe(before);
      }
    }
  });
});
