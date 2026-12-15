import { z } from "zod";
import { payFrequencies, type PayFrequency } from "../extraction";
import { frequencyFromWords } from "./dates";
import type { BenefitProgram, Cents, ReadFields, ReadIssue, ReadValue } from "./types";

/**
 * What Claude returns when it reads one prepared paper, and a pure mapping to
 * the checker's ReadFields. This schema is separate from Intake's extraction
 * schema so neither can change the other.
 *
 * Claude only reads. Amounts arrive in dollars and become whole cents here.
 * Nothing in this file decides whether a paper is usable or a household is
 * eligible; the checker does that from these fields, exactly as it does for a
 * stored reading. A printed note is never read into the result, so text on a
 * paper can't reach the checker.
 */

const issues = ["cut_off", "unreadable", "on_a_later_page"] as const satisfies readonly ReadIssue[];
const benefitPrograms = [
  "SNAP",
  "TANF",
  "SSI",
  "LIHEAP",
  "SOCIAL_SECURITY",
] as const satisfies readonly BenefitProgram[];

const isoDate = z.string().regex(/^\d{4}-\d{2}-\d{2}$/);
const maxDollars = 1_000_000;

const read = <T extends z.ZodTypeAny>(value: T, describe: string) =>
  z
    .object({
      value: value.nullable(),
      evidence: z
        .string()
        .max(160)
        .describe("Up to 12 words copied exactly from the paper, where the value was read."),
      confidence: z.number().min(0).max(1),
      issue: z
        .enum(issues)
        .optional()
        .describe("Only when the value can't be read: cut off, unreadable, or on a later page."),
    })
    .describe(describe)
    .optional();

const dollars = z.number().min(0).max(maxDollars);

/** Shape Claude must return through the record_paper_reading tool. Omit a field the paper doesn't have. */
export const liveReadingSchema = z.object({
  employer: read(z.string().max(120), "Employer name as printed."),
  name: read(z.string().max(80), "The person's name as printed."),
  address: read(z.string().max(160), "The person's address as printed."),
  payDate: read(isoDate, "Pay date, as YYYY-MM-DD."),
  period: read(z.object({ start: isoDate, end: isoDate }), "Pay period start and end, as YYYY-MM-DD."),
  gross: read(dollars, "Gross pay for this pay period, in dollars, for example 1840.00."),
  deductions: read(dollars, "Total of all deductions for this pay period, in dollars."),
  net: read(dollars, "Net pay for this pay period, in dollars."),
  frequency: read(
    z.enum(payFrequencies),
    "How often the person is paid. Evidence must be the printed words exactly, for example " +
      "'Pay frequency: Biweekly'. If the words could mean more than one frequency, such as " +
      "'Bi-monthly', set value to null and still copy the words into evidence.",
  ),
  page: read(
    z.object({ number: z.number().int().min(1).max(20), of: z.number().int().min(1).max(20) }),
    "Which page this is and how many pages there are, as printed.",
  ),
  taxYear: read(z.number().int().min(1900).max(2100), "Tax year on a wage statement."),
  benefitProgram: read(z.enum(benefitPrograms), "The benefit a letter is about."),
  letterDate: read(isoDate, "The date printed on a letter, as YYYY-MM-DD."),
  benefitYear: read(z.number().int().min(1900).max(2100), "The calendar year a benefit statement covers."),
  monthlyAmount: read(dollars, "Monthly benefit amount in dollars."),
});
export type LiveReading = z.infer<typeof liveReadingSchema>;

/**
 * Dollars to whole cents, or null when the number can't stand for money:
 * negative, too large, not finite, or with more than two decimal places.
 */
export function dollarsToCents(value: unknown): Cents | null {
  if (typeof value !== "number" || !Number.isFinite(value) || value < 0 || value > maxDollars) return null;
  const cents = Math.round(value * 100);
  // 1840.1 * 100 is 184010.00000000003; anything further off had a third decimal.
  if (Math.abs(value * 100 - cents) > 1e-6) return null;
  return Number.isSafeInteger(cents) ? cents : null;
}

const clamp = (n: number) => (Number.isFinite(n) ? Math.min(1, Math.max(0, n)) : 0);
const tidy = (text: string) => text.replace(/\s+/g, " ").trim().slice(0, 160);

type Raw<T> = { value: T | null; evidence: string; confidence: number; issue?: ReadIssue };

/** One field, with the value dropped whenever the reader says it can't be read. */
function field<T, U>(raw: Raw<T> | undefined, convert: (value: T) => U | null): ReadValue<U> | undefined {
  if (!raw) return undefined;
  const evidence = tidy(raw.evidence);
  const confidence = clamp(raw.confidence);
  if (raw.issue) return { value: null, evidence, confidence, issue: raw.issue };
  if (raw.value === null) return { value: null, evidence, confidence };
  const value = convert(raw.value);
  // A value that can't be converted safely is treated as unreadable, never guessed.
  if (value === null) return { value: null, evidence, confidence: Math.min(confidence, 0.4), issue: "unreadable" };
  return { value, evidence, confidence };
}

const text = (v: string) => (v.trim() ? v.replace(/\s+/g, " ").trim() : null);
const same = <T>(v: T) => v;

/**
 * Printed pay frequency. The checker compares the printed words in evidence
 * with the value, so the words are kept as given. Words that could mean more
 * than one frequency ("bi-monthly") never become a value, whatever Claude said.
 */
function frequency(raw: LiveReading["frequency"]): ReadValue<PayFrequency> | undefined {
  const out = field(raw, same);
  if (!out || out.issue) return out;
  if (frequencyFromWords(out.evidence) === "ambiguous")
    return { value: null, evidence: out.evidence, confidence: Math.min(out.confidence, 0.4) };
  return out;
}

/** Pure mapping from Claude's reading to the checker's fields. */
export function liveToReadFields(live: LiveReading): ReadFields {
  const out: ReadFields = {
    employer: field(live.employer, text),
    name: field(live.name, text),
    address: field(live.address, text),
    payDate: field(live.payDate, same),
    period: field(live.period, (p) => ({ start: p.start, end: p.end })),
    gross: field(live.gross, dollarsToCents),
    deductions: field(live.deductions, dollarsToCents),
    net: field(live.net, dollarsToCents),
    frequency: frequency(live.frequency),
    page: field(live.page, (p) => ({ number: p.number, of: p.of })),
    taxYear: field(live.taxYear, same),
    benefitProgram: field(live.benefitProgram, same),
    letterDate: field(live.letterDate, same),
    benefitYear: field(live.benefitYear, same),
    monthlyAmount: field(live.monthlyAmount, dollarsToCents),
  };
  for (const key of Object.keys(out) as (keyof ReadFields)[]) if (out[key] === undefined) delete out[key];
  return out;
}

/** Parse anything Claude sent and map it, or null when it doesn't match the schema. */
export function parseLiveReading(input: unknown): ReadFields | null {
  const parsed = liveReadingSchema.safeParse(input);
  return parsed.success ? liveToReadFields(parsed.data) : null;
}
