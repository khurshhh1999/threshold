import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { seed, type Household } from "../engine";
import { caseByRef, documentCases, type DocumentCase } from "../documents/cases";
import { answerCodes, checkHousehold, type HouseholdCheck } from "../documents/check";
import { firstDayWithin, w2MayBePending } from "../documents/dates";
import { policy, sampleReviewDate } from "../documents/rules";
import { emptyState, queueRows } from "../documents/store";
import type { DocProgramId, IsoDate, ReadFields, ReadValue } from "../documents/types";
import { requestSignature } from "../documents/wording";

/**
 * The review date is an input. The same papers are checked on different dates
 * here, and every expected answer is written by hand from the rules.
 */

const households = seed();
const householdOf = (c: DocumentCase): Household => households.find((h) => h.id === c.householdId)!;
const copy = (ref: string): DocumentCase => structuredClone(caseByRef(ref)!);
const on = (c: DocumentCase, date: IsoDate) => checkHousehold(householdOf(c), c, date);
const program = (check: HouseholdCheck, id: DocProgramId) => check.programs.find((p) => p.program === id)!;
const lead = (check: HouseholdCheck) => program(check, "dc-lead-reduction");
const rv = <T>(value: T): ReadValue<T> => ({ value, evidence: String(value), confidence: 0.97 });

/** Adds a copy of one paper with some values replaced. */
function add(c: DocumentCase, index: number, fields: Partial<Record<keyof ReadFields, ReadValue<unknown>>>) {
  const id = `${c.papers[index].id}-copy-${c.papers.length}`;
  c.papers.push({ ...structuredClone(c.papers[index]), id });
  c.readings.push({
    paperId: id,
    source: "stored",
    fields: { ...structuredClone(c.readings[index].fields), ...fields } as ReadFields,
  });
}
function drop(c: DocumentCase, keep: (fields: ReadFields) => boolean) {
  c.readings = c.readings.filter((r) => keep(r.fields));
  c.papers = c.papers.filter((p) => c.readings.some((r) => r.paperId === p.id));
}

describe("the same household on two review dates", () => {
  it("0027: the 30-day window moves with the date, and so do the answers", () => {
    const c = copy("0027");
    const first = on(c, "2026-12-15");
    expect(first.reviewDate).toBe("2026-12-15");
    expect(answerCodes(first)).toBe("U/U/U/M");
    expect(first.liheapWindow).toEqual({ shown: true, cents: 368000, start: "2026-11-16", end: "2026-12-15" });

    // On 28 December the window is 29 November to 28 December, so 27 November is out and 25 December is due.
    const later = on(c, "2026-12-28");
    expect(later.reviewDate).toBe("2026-12-28");
    expect(firstDayWithin(policy.liheapWindowDays, "2026-12-28")).toBe("2026-11-29");
    expect(answerCodes(later)).toBe("M/U/U/M");
    expect(program(later, "dc-liheap").reason).toMatch(/^No usable stub for the payday on 25 Dec 2026\./);
    expect(later.liheapWindow.shown).toBe(false);
    expect(later.stillNeeded[0].text).toContain("the pay stub paid 25 Dec 2026, for LIHEAP");
  });

  it("0027: a stub paid 25 December is in the future on 15 December and recent on 28 December", () => {
    const c = copy("0027");
    add(c, 1, { payDate: rv("2026-12-25") });
    const early = on(c, "2026-12-15");
    expect(early.papers[2].checks.find((k) => k.id === "date")).toMatchObject({
      state: "failed",
      detail: expect.stringContaining("Dated 25 Dec 2026, after the review date of 15 Dec 2026."),
    });
    expect(early.queue).toBe("Needs a person");

    const later = on(c, "2026-12-28");
    expect(later.papers[2].checks.some((k) => k.id === "date")).toBe(false);
    expect(answerCodes(later)).toBe("U/U/U/M");
    expect(later.liheapWindow).toEqual({ shown: true, cents: 368000, start: "2026-11-29", end: "2026-12-28" });
    expect(later.queue).toBe("Ready to confirm");
  });

  it("a stub dated 20 December counts as recent on 28 December, not as dated in the future", () => {
    const c = copy("0027");
    drop(c, (f) => f.payDate?.value === "2026-12-11");
    c.readings[0].fields.payDate = rv("2026-12-20");
    expect(answerCodes(on(c, "2026-12-15"))).toBe("A/A/A/A");
    const later = on(c, "2026-12-28");
    expect(program(later, "dcseu-iq").answer).toBe("usable");
    expect(program(later, "dc-solar-for-all").answer).toBe("usable");
  });

  it("an approved request goes out of date when the dates in it move, and not otherwise", () => {
    const signature = (ref: string, d: IsoDate) => {
      const { stillNeeded } = on(copy(ref), d);
      expect(stillNeeded.length, ref).toBeGreaterThan(0);
      return requestSignature(stillNeeded);
    };
    // 0058's request names the window, so it changes with the day.
    expect(signature("0058", "2026-12-15")).not.toBe(signature("0058", "2026-12-16"));
    // 0027's names two paydays that are wanted on both days, so an approval of it still counts.
    expect(signature("0027", "2026-12-15")).toBe(signature("0027", "2026-12-16"));
  });
});

describe("W-2s early in the year (Lead: the past two years)", () => {
  // 0024 has W-2s for 2024 and 2025 from one employer, and the Employment Verification Form.
  const question =
    "The rule asks for W-2s for the past two years. No 2026 W-2 is here, and employers have until the end of January to issue it. A person decides which years count.";

  it("are enough on 15 December, go to a person in January, and are short of a year by mid-year", () => {
    expect(lead(on(copy("0024"), "2026-12-15")).answer).toBe("usable");
    for (const d of ["2027-01-01", "2027-01-05", "2027-01-31"]) {
      expect(lead(on(copy("0024"), d)), d).toMatchObject({ answer: "ask", line: 4, reason: question });
    }
    for (const d of ["2027-02-01", "2027-06-15"]) {
      expect(lead(on(copy("0024"), d)), d).toMatchObject({
        answer: "more_needed",
        reason: "A W-2 for 2026 is also needed.",
      });
    }
  });

  it("settle Lead in January once last year's W-2 is here", () => {
    const c = copy("0024");
    add(c, 1, { taxYear: rv(2026) });
    expect(lead(on(c, "2027-01-05")).answer).toBe("usable");
    expect(lead(on(c, "2027-06-15")).answer).toBe("usable");
  });

  it("ask only for a year that is needed whichever way the rule is read", () => {
    const c = copy("0024");
    drop(c, (f) => f.taxYear?.value !== 2025);
    expect(lead(on(c, "2027-01-05"))).toMatchObject({
      answer: "more_needed",
      reason: "A W-2 for 2025 is also needed.",
    });
  });

  it("are one short with only one older year, whichever years count", () => {
    const c = copy("0024");
    drop(c, (f) => f.taxYear?.value !== 2024);
    expect(lead(on(c, "2026-12-15")).reason).toBe("A W-2 for 2024 is also needed.");
    expect(lead(on(c, "2027-01-05"))).toMatchObject({
      answer: "more_needed",
      line: 3,
      reason: "One more W-2 is needed, whichever years count: 2026 and 2025, or 2025 and 2024.",
    });
    expect(lead(on(c, "2027-02-01")).reason).toBe("A W-2 for 2026 is also needed.");
  });

  it("are two short when the only one here is older still", () => {
    const c = copy("0024");
    drop(c, (f) => f.taxYear?.value !== 2024);
    c.readings.find((r) => r.fields.taxYear)!.fields.taxYear = rv(2023);
    expect(lead(on(c, "2027-01-05"))).toMatchObject({
      answer: "more_needed",
      reason: "Two more W-2s are needed, whichever years count: 2026 and 2025, or 2025 and 2024.",
    });
  });

  it("need a clear copy when a year can't be read, and don't say which year is missing", () => {
    const unread = { value: null, evidence: "Tax year: unreadable", confidence: 0, issue: "unreadable" } as const;
    // The unreadable one instead of 2025, instead of 2024, and beside both.
    for (const year of [2025, 2024, null]) {
      const c = copy("0024");
      if (year === null) add(c, 1, { taxYear: unread });
      else c.readings.find((r) => r.fields.taxYear?.value === year)!.fields.taxYear = unread;
      const check = on(c, "2027-01-05");
      expect(lead(check), String(year)).toMatchObject({ answer: "more_needed", line: 3 });
      const reasons = check.papers
        .filter((p) => p.paperId.includes("-w2-"))
        .map((p) => p.answers["dc-lead-reduction"].reason);
      expect(reasons.join(" "), String(year)).not.toMatch(/No 2026 W-2 is here|A person decides/);
      expect(reasons, String(year)).toContain(
        "A W-2 for this job has no readable tax year. A clear copy is needed to tell which years are here.",
      );
    }
  });

  it("are short of the form, or of one employer, whichever years count", () => {
    const noForm = copy("0024");
    drop(noForm, (f) => !!f.taxYear);
    expect(lead(on(noForm, "2027-01-05"))).toMatchObject({
      answer: "more_needed",
      reason: "No Employment Verification Form.",
    });
    const twoEmployers = copy("0024");
    twoEmployers.readings.find((r) => r.fields.taxYear?.value === 2024)!.fields.employer = rv("Juniper Row Laundry");
    expect(lead(on(twoEmployers, "2027-01-05"))).toMatchObject({
      answer: "more_needed",
      reason: "The 2025 and 2024 W-2s are from different employers, so one more is needed, whichever years count.",
    });
  });

  it("change Lead's answer only: not the queue, and the request never asks for a W-2", () => {
    const january = on(copy("0024"), "2027-01-05");
    expect(january.queue).toBe("Request needed");
    const items = (d: IsoDate) => on(copy("0024"), d).stillNeeded;
    for (const d of ["2027-01-05", "2027-02-01", "2027-06-15"]) {
      const text = JSON.stringify(items(d));
      expect(text, d).toContain("four in a row");
      expect(text, d).not.toContain("W-2");
    }
  });

  it("don't say last year's W-2 is missing when it is here and can't be used yet", () => {
    const c = copy("0024");
    add(c, 1, { taxYear: rv(2026), name: rv("Someone Else") });
    const answer = lead(on(c, "2027-01-05"));
    expect(answer).toMatchObject({ answer: "ask", line: 1 });
    expect(answer.reason).not.toContain("No 2026 W-2 is here");
  });

  it("keep the question in view when the same job is also short of stubs", () => {
    const c = copy("0024");
    const stub = structuredClone(caseByRef("0027")!);
    c.papers.push({ ...stub.papers[1], memberId: "m1", jobId: c.papers[0].jobId } as DocumentCase["papers"][number]);
    c.readings.push(stub.readings[1]);
    c.readings.at(-1)!.fields.name = c.readings[0].fields.name;
    c.readings.at(-1)!.fields.employer = c.readings[0].fields.employer;
    expect(lead(on(c, "2027-01-05"))).toMatchObject({ answer: "ask", reason: question });
    expect(lead(on(c, "2027-06-15")).answer).toBe("more_needed");
  });

  it("don't change what the other programs say about a W-2", () => {
    for (const d of ["2026-12-15", "2027-01-05", "2027-06-15"]) {
      const check = on(copy("0024"), d);
      expect(program(check, "dc-liheap").answer, d).toBe("ask");
      expect(program(check, "dcseu-iq").answer, d).toBe("not_usable");
      expect(program(check, "dc-solar-for-all").answer, d).toBe("ask");
    }
  });

  it("use the stored month, January", () => {
    expect(policy.w2IssueMonth).toBe(1);
    expect(w2MayBePending("2027-01-31", policy.w2IssueMonth)).toBe(true);
    expect(w2MayBePending("2027-02-01", policy.w2IssueMonth)).toBe(false);
    expect(w2MayBePending("2026-12-31", policy.w2IssueMonth)).toBe(false);
  });
});

describe("Social Security letters across a new year", () => {
  // 0125 has one letter dated 6 Nov 2026 that covers 2026.
  it("a 2026 letter stops counting for Solar on 1 January, and LIHEAP still counts days", () => {
    expect(answerCodes(on(copy("0125"), "2026-12-31"))).toBe("U/A/U/U");
    for (const d of ["2027-01-01", "2027-01-05"]) {
      const check = on(copy("0125"), d);
      expect(answerCodes(check), d).toBe("U/A/N/U");
      expect(program(check, "dc-solar-for-all").reason).toBe("The statement covers 2026, not 2027.");
      expect(check.stillNeeded.map((i) => i.parts.map((p) => p.text)).flat()).toContain(
        "a Social Security statement for 2027",
      );
      expect(check.confirmation).toMatchObject({
        allowed: false,
        reasons: ["The Social Security letter is for 2026, not 2027."],
      });
    }
    // 6 November is day 90 on 3 February.
    expect(program(on(copy("0125"), "2027-02-03"), "dc-liheap").answer).toBe("usable");
    expect(program(on(copy("0125"), "2027-02-04"), "dc-liheap").answer).toBe("not_usable");
    expect(answerCodes(on(copy("0125"), "2027-06-15"))).toBe("N/A/N/U");
  });

  it("the new year's letter, dated in December, counts in January", () => {
    const c = copy("0125");
    add(c, 0, { letterDate: rv("2026-12-10"), benefitYear: rv(2027) });
    const check = on(c, "2027-01-05");
    expect(answerCodes(check)).toBe("U/A/U/U");
    expect(check.confirmation.allowed).toBe(true);
  });

  it("a request names the year only for a program that asks for it", () => {
    const wanted = (ref: string, d: IsoDate) => on(copy(ref), d).stillNeeded[0].parts[0].text;
    // 0167 has a SNAP letter, so only LIHEAP asks. 0081 has no papers, so Solar asks too.
    expect(wanted("0167", "2026-12-15")).toMatch(/or a 2026 Social Security award letter dated 17 Sep 2026 or later$/);
    expect(wanted("0167", "2027-01-05")).toMatch(/or a Social Security award letter dated 8 Oct 2026 or later$/);
    expect(wanted("0081", "2027-01-05")).toMatch(/or a 2027 Social Security award letter dated 8 Oct 2026 or later$/);
    expect(wanted("0167", "2027-06-15")).toMatch(/or a 2027 Social Security award letter dated 18 Mar 2027 or later$/);
  });
});

describe("the sample households never move", () => {
  it("are all checked as of 15 December 2026", () => {
    expect(sampleReviewDate).toBe("2026-12-15");
    const rows = queueRows(households, emptyState());
    expect(rows).toHaveLength(documentCases.length);
    for (const row of rows) expect(row.check.reviewDate).toBe("2026-12-15");
  });

  it("no checker module reads today's date or the samples' date", () => {
    const dir = join(__dirname, "..", "documents");
    for (const file of readdirSync(dir)) {
      const text = readFileSync(join(dir, file), "utf8");
      expect(text, file).not.toMatch(/Date\.now|new Date\(\)/);
      if (!["rules.ts", "store.ts"].includes(file)) expect(text, file).not.toContain("sampleReviewDate");
    }
  });
});
