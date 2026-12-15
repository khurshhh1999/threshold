import { liveToReadFields, type LiveReading } from "../documents/live-reading";
import type { DocumentCase } from "../documents/cases";
import type { Paper } from "../documents/types";
import { frequencyFromWords } from "../documents/dates";

/** Test helpers: what a correct live reading from Claude would return for a printed paper. */

const dollars = (cents: number | null) => (cents === null ? null : cents / 100);
const sure = <T>(value: T, evidence: string) => ({ value, evidence, confidence: 0.95 });

/** What a correct live reading of a printed paper would look like. */
export function liveFromPrinted(paper: Paper): LiveReading {
  const p = paper.printed;
  const common = { name: sure(p.name, p.name), address: sure(p.address, p.address) };
  switch (paper.kind) {
    case "pay_stub": {
      const s = paper.printed;
      const total = s.deductions?.reduce((sum, d) => sum + d.amount, 0) ?? null;
      const named = frequencyFromWords(s.frequencyText);
      const frequency = named === "ambiguous" ? null : named;
      return {
        ...common,
        employer: sure(s.employer, s.employer),
        payDate: sure(s.payDate, `Pay date ${s.payDate}`),
        period: sure(s.period, "Pay period"),
        gross: s.gross === null ? { value: null, evidence: "Gross pay", confidence: 0, issue: "cut_off" } : sure(dollars(s.gross)!, "Gross pay"),
        deductions: total === null ? { value: null, evidence: "Deductions", confidence: 0, issue: "cut_off" } : sure(dollars(total)!, "Total deductions"),
        net: s.net === null ? { value: null, evidence: "Net pay", confidence: 0, issue: "cut_off" } : sure(dollars(s.net)!, "Net pay"),
        frequency: { value: frequency, evidence: `Pay frequency: ${s.frequencyText}`, confidence: 0.9 },
        page: sure(s.page, `Page ${s.page.number} of ${s.page.of}`),
      };
    }
    case "w2":
      return {
        ...common,
        employer: sure(paper.printed.employer, paper.printed.employer),
        taxYear: sure(paper.printed.taxYear, `Tax year ${paper.printed.taxYear}`),
        gross: sure(dollars(paper.printed.wages)!, "Wages"),
      };
    case "benefit_letter": {
      const l = paper.printed;
      return {
        ...common,
        benefitProgram: sure(l.benefit, l.issuer),
        letterDate: sure(l.letterDate, `Letter dated ${l.letterDate}`),
        ...(l.benefitYear && { benefitYear: sure(l.benefitYear, `Benefits for ${l.benefitYear}`) }),
        ...(l.frequencyText === "Monthly" && {
          monthlyAmount: sure(dollars(l.amount)!, l.amountLabel),
          frequency: sure("monthly" as const, "Paid monthly"),
        }),
      };
    }
    case "employment_verification":
      return {
        ...common,
        employer: sure(paper.printed.employer, paper.printed.employer),
        page: sure(paper.printed.page, "Page 1 of 2"),
      };
  }
}

/** The case with every stored reading replaced by a live one. */
export function withLiveReadings(c: DocumentCase, read: (p: Paper) => LiveReading = liveFromPrinted): DocumentCase {
  return {
    ...c,
    readings: c.readings.map((r) => ({
      ...r,
      fields: liveToReadFields(read(c.papers.find((p) => p.id === r.paperId)!)),
    })),
  };
}

