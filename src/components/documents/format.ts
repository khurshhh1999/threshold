import { formatCents, formatDate, frequencyWords } from "@/lib/documents/dates";
import { benefitNames, fieldNames } from "@/lib/documents/papers";
import type { BenefitProgram, Paper, ValueField } from "@/lib/documents/types";
import type { PayFrequency } from "@/lib/extraction";

const money: ValueField[] = ["gross", "deductions", "net", "monthlyAmount"];
const dates: ValueField[] = ["payDate", "letterDate"];

/** Field names as a column heading: "Gross pay". */
export const fieldLabel = (field: ValueField) => {
  const words = (fieldNames[field] ?? field).replace(/^the /, "");
  return words.charAt(0).toUpperCase() + words.slice(1);
};

/** A value as a caseworker reads it. Never prints a broken value. */
export function formatValue(field: ValueField, value: unknown): string {
  if (value === null || value === undefined || value === "") return "Not read";
  if (money.includes(field)) return typeof value === "number" ? formatCents(value) : "Not possible";
  if (dates.includes(field)) return typeof value === "string" ? formatDate(value) : "Not possible";
  if (field === "frequency")
    return typeof value === "string" && value in frequencyWords
      ? frequencyWords[value as PayFrequency].replace(/^./, (c) => c.toUpperCase())
      : String(value);
  if (field === "benefitProgram") return benefitNames[value as BenefitProgram] ?? String(value);
  if (field === "period" && typeof value === "object") {
    const p = value as { start?: string; end?: string };
    return `${formatDate(p.start)} to ${formatDate(p.end)}`;
  }
  if (field === "page" && typeof value === "object") {
    const p = value as { number?: number; of?: number };
    return `Page ${p.number} of ${p.of}`;
  }
  return String(value);
}

export const kindLabel: Record<Paper["kind"], string> = {
  pay_stub: "Pay stub",
  w2: "W-2 wage statement",
  benefit_letter: "Benefit letter",
  employment_verification: "Employment Verification Form",
};

/** "Pay stub, paid 11 Dec 2026", from what the paper prints. */
export function paperTitle(paper: Paper): string {
  switch (paper.kind) {
    case "pay_stub":
      return `Pay stub, paid ${formatDate(paper.printed.payDate)}`;
    case "w2":
      return `W-2 for ${paper.printed.taxYear}`;
    case "benefit_letter":
      return `${benefitNames[paper.printed.benefit]} letter, ${formatDate(paper.printed.letterDate)}`;
    case "employment_verification":
      return "Employment Verification Form";
  }
}

export function paperSubtitle(paper: Paper): string {
  switch (paper.kind) {
    case "pay_stub":
    case "w2":
    case "employment_verification":
      return paper.printed.employer;
    case "benefit_letter":
      return paper.printed.issuer;
  }
}

/** Alt text for a paper's picture. Says what it is, never that it is genuine. */
export function paperAlt(paper: Paper): string {
  return `Picture of a made-up paper: ${paperTitle(paper)}, from ${paperSubtitle(paper)}. Marked SAMPLE, SYNTHETIC.`;
}

/** Dollars typed by a person, as whole cents, or null when it isn't an amount. */
export function dollarsToCents(text: string): number | null {
  const t = text.trim().replace(/[$,\s]/g, "");
  if (!/^\d+(\.\d{1,2})?$/.test(t)) return null;
  const [whole, part = ""] = t.split(".");
  return Number(whole) * 100 + Number(part.padEnd(2, "0"));
}

export const isMoneyField = (f: ValueField) => money.includes(f);
export const isDateField = (f: ValueField) => dates.includes(f);
export const isYearField = (f: ValueField) => f === "taxYear" || f === "benefitYear";
