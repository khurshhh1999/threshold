import positionsData from "../../data/generated/paper-positions.json";
import { documentCases } from "./cases";
import { frequencyFromWords } from "./dates";
import type { Paper, ValueField } from "./types";

/**
 * Where each value sits on a paper's picture, in image pixels. Written by
 * `pnpm papers:build` from the same templates that draw the PNGs in
 * public/papers, so a box always matches the picture it is drawn on.
 */

export type FieldBox = { x: number; y: number; w: number; h: number };
export type PaperPositions = { width: number; height: number; fields: Partial<Record<ValueField, FieldBox>> };

const positions = positionsData as Record<string, PaperPositions>;
const papers = new Map<string, Paper>(documentCases.flatMap((c) => c.papers.map((p) => [p.id, p] as const)));

/** Picture of a paper, as served from public/papers. */
export const paperImageSrc = (paperId: string) => `/papers/${encodeURIComponent(paperId)}.png`;

/** Picture size and every value's box, or null for an unknown paper. */
export const paperPositions = (paperId: string): PaperPositions | null => positions[paperId] ?? null;

/**
 * The values printed on a paper, in the same shape a reading gives them.
 * Values the copy does not show (cut off, or on a later page) are left out.
 */
export function printedValues(paper: Paper): Partial<Record<ValueField, unknown>> {
  const p = paper.printed;
  const values: Partial<Record<ValueField, unknown>> = { name: p.name, address: p.address };
  switch (paper.kind) {
    case "pay_stub": {
      const s = paper.printed;
      Object.assign(values, {
        employer: s.employer,
        payDate: s.payDate,
        period: s.period,
        frequency: s.frequencyText,
        page: s.page,
      });
      if (s.gross !== null) values.gross = s.gross;
      if (s.deductions !== null) values.deductions = s.deductions.reduce((sum, d) => sum + d.amount, 0);
      if (s.net !== null) values.net = s.net;
      break;
    }
    case "w2":
      Object.assign(values, {
        employer: paper.printed.employer,
        taxYear: paper.printed.taxYear,
        gross: paper.printed.wages,
      });
      break;
    case "benefit_letter": {
      const l = paper.printed;
      Object.assign(values, {
        benefitProgram: l.benefit,
        letterDate: l.letterDate,
        frequency: l.frequencyText,
      });
      if (l.frequencyText === "Monthly") values.monthlyAmount = l.amount;
      if (l.benefitYear !== undefined) values.benefitYear = l.benefitYear;
      break;
    }
    case "employment_verification":
      Object.assign(values, {
        employer: paper.printed.employer,
        frequency: paper.printed.frequencyText,
        page: paper.printed.page,
      });
      break;
  }
  if (p.note) values.note = p.note;
  return values;
}

const words = (v: string) => v.trim().replace(/\s+/g, " ").toLowerCase();

/** Whether a value from a reading is what the paper prints for a field. */
function sameValue(field: ValueField, printed: unknown, value: unknown): boolean {
  if (printed === undefined || value === null || value === undefined) return false;
  if (field === "frequency" && typeof printed === "string" && typeof value === "string") {
    // The paper prints words; a reading may give the words or the plain frequency they name.
    const named = frequencyFromWords(printed);
    return words(value) === words(printed) || (named !== null && named !== "ambiguous" && value === named);
  }
  if (typeof printed === "string") return typeof value === "string" && words(value) === words(printed);
  if (typeof printed === "number") return value === printed;
  if (typeof printed === "object" && typeof value === "object") {
    const a = printed as Record<string, unknown>;
    const b = value as Record<string, unknown>;
    const keys = Object.keys(a);
    return keys.length === Object.keys(b).length && keys.every((k) => a[k] === b[k]);
  }
  return false;
}

/**
 * The box to highlight for a field on a paper's picture.
 *
 * With no value, the box of what is printed for that field. With a value from
 * a reading, the box only if the paper prints that value for the field, or
 * else the box of another field that prints it (a net pay read as the gross
 * points at the net pay). Otherwise null: the position is not found, and
 * nothing is pointed at.
 */
export function positionFor(paperId: string, field: ValueField, value?: unknown): FieldBox | null {
  const paper = papers.get(paperId);
  const boxes = positions[paperId]?.fields;
  if (!paper || !boxes) return null;
  if (value === undefined) return boxes[field] ?? null;
  const printed = printedValues(paper);
  if (sameValue(field, printed[field], value)) return boxes[field] ?? null;
  for (const [other, shown] of Object.entries(printed) as [ValueField, unknown][]) {
    if (other !== field && sameValue(other, shown, value) && boxes[other]) return boxes[other];
  }
  return null;
}
