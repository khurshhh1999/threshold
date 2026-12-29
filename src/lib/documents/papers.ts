import type { PayFrequency } from "../extraction";
import {
  capitalise,
  dayNumber,
  fitsFrequency,
  formatCents,
  formatDate,
  formatDates,
  frequencyFromWords,
  frequencyWords,
  isFuture,
  isIsoDate,
  listWords,
  payFrequencies,
} from "./dates";
import { policy } from "./rules";
import {
  correctableFields,
  nameReasons,
  type BenefitProgram,
  type CheckId,
  type EffectiveValue,
  type IsoDate,
  type Packet,
  type Paper,
  type PaperCheck,
  type PaperResult,
  type PersonAction,
  type ReadFields,
  type ReadValue,
  type ValueField,
} from "./types";

/**
 * Step 1 of the checker: what each paper says once a caseworker's actions are
 * applied, and what is wrong with it. Text on a paper is only ever compared or
 * shown, never followed.
 */

// ---------------------------------------------------------------------------
// Validation, shared with any screen that takes a correction

const benefits: BenefitProgram[] = ["SNAP", "TANF", "SSI", "LIHEAP", "SOCIAL_SECURITY"];

export const fieldNames: Record<ValueField, string> = {
  employer: "the employer",
  name: "the name",
  address: "the address",
  payDate: "the pay date",
  period: "the pay period",
  gross: "the gross pay",
  deductions: "the deductions total",
  net: "the net pay",
  frequency: "the pay frequency",
  page: "the page number",
  taxYear: "the tax year",
  benefitProgram: "the benefit program",
  letterDate: "the letter date",
  benefitYear: "the benefit year",
  monthlyAmount: "the monthly amount",
  note: "the note",
};

const isWholeCents = (v: unknown): v is number => typeof v === "number" && Number.isSafeInteger(v);
const isYear = (v: unknown) => Number.isInteger(v) && (v as number) >= 1900 && (v as number) <= 2100;

/** Null when the value can stand for the field; otherwise what is wrong, in plain words. */
export function validateValue(field: ValueField, value: unknown): string | null {
  const what = capitalise(fieldNames[field] ?? "the value");
  switch (field) {
    case "gross":
    case "monthlyAmount":
      return isWholeCents(value) && value > 0 ? null : `${what} must be a whole number of cents above zero.`;
    case "deductions":
    case "net":
      return isWholeCents(value) && value >= 0
        ? null
        : `${what} must be a whole number of cents, zero or more.`;
    case "payDate":
    case "letterDate":
      return isIsoDate(value) ? null : `${what} must be a real date.`;
    case "taxYear":
    case "benefitYear":
      return isYear(value) ? null : `${what} must be a year.`;
    case "frequency":
      return payFrequencies.includes(value as PayFrequency) ? null : `${what} must be a known pay frequency.`;
    case "benefitProgram":
      return benefits.includes(value as BenefitProgram) ? null : `${what} must be a known benefit.`;
    case "page": {
      const p = value as { number?: unknown; of?: unknown } | null;
      const ok =
        !!p &&
        Number.isInteger(p.number) &&
        Number.isInteger(p.of) &&
        (p.number as number) >= 1 &&
        (p.number as number) <= (p.of as number);
      return ok ? null : `${what} must be a page of the paper.`;
    }
    case "period": {
      const p = value as { start?: unknown; end?: unknown } | null;
      return p && isIsoDate(p.start) && isIsoDate(p.end) && p.start <= p.end
        ? null
        : `${what} must run between two real dates.`;
    }
    default:
      return typeof value === "string" && value.trim() !== "" ? null : `${what} must be written out.`;
  }
}

/**
 * Null when a person's action can be applied to this packet; otherwise why
 * not, in words a screen can show. Invalid actions are ignored. `others` are
 * the other actions taken, so a corrected pay date counts.
 */
export function validateAction(
  packet: Packet,
  action: PersonAction,
  reviewDate: IsoDate,
  others: PersonAction[] = [],
): string | null {
  switch (action?.kind) {
    case "correct_value": {
      const paper = packet.papers.find((p) => p.id === action.paperId);
      if (!paper) return "That paper isn't in this household's papers.";
      const allowed: readonly ValueField[] = correctableFields[paper.kind];
      if (!allowed.includes(action.field))
        return `${capitalise(fieldNames[action.field] ?? "That value")} can't be corrected on this paper.`;
      return validateValue(action.field, action.value);
    }
    case "confirm_frequency": {
      if (!packet.papers.some((p) => p.memberId === action.memberId && p.jobId === action.jobId))
        return "No papers for that job.";
      const invalid = validateValue("frequency", action.frequency);
      if (invalid) return invalid;
      // A confirmation settles unclear wording or a doubtful reading. It can't overrule the pay dates or clear printed words.
      const { dates, printed } = payFacts(packet, action.memberId, action.jobId, reviewDate, others);
      const words = frequencyWords[action.frequency];
      if (dates.length > 1 && !fitsFrequency(dates, action.frequency))
        return `The pay dates ${formatDates(dates)} don't fit being paid ${words}. Ask the employer how often they pay.`;
      const clash = printed.find((p) => p.named !== action.frequency);
      if (clash)
        return `The stub prints "${clash.text}", which isn't paid ${words}. Ask the employer how often they pay.`;
      return null;
    }
    case "accept_name": {
      if (!packet.members.some((m) => m.id === action.memberId))
        return "That person isn't in this household.";
      if (!nameReasons.includes(action.reason)) return "Choose one of the listed reasons.";
      return validateValue("name", action.nameOnPaper);
    }
    default:
      return "Unknown action.";
  }
}

/** A job's pay dates on or before the review date, and the pay frequencies its stubs print clearly. */
export function payFacts(
  packet: Packet,
  memberId: string,
  jobId: string | undefined,
  reviewDate: IsoDate,
  actions: PersonAction[],
) {
  const corrections = actions.filter((a) => a.kind === "correct_value" && validateAction(packet, a, reviewDate) === null);
  const dates = new Set<string>();
  const printed: { text: string; named: PayFrequency }[] = [];
  for (const paper of packet.papers) {
    if (paper.kind !== "pay_stub" || paper.memberId !== memberId || paper.jobId !== jobId) continue;
    const fields = packet.readings.find((r) => r.paperId === paper.id)?.fields;
    const { values } = effectiveValues(paper, fields, corrections);
    const d = valueOf({ values }, "payDate");
    if (d && !isFuture(d, reviewDate)) dates.add(d);
    const text = values.frequency?.evidence ?? "";
    const named = frequencyFromWords(text);
    if (named && named !== "ambiguous") printed.push({ text, named });
  }
  return { dates: [...dates].sort(), printed };
}

// ---------------------------------------------------------------------------
// Working state for one paper

export type Working = {
  paper: Paper;
  /** The date this check counts ages and windows from. The same for every paper in one check. */
  reviewDate: IsoDate;
  /** Values as used: corrections applied, impossible and unreadable values set to null. */
  values: ReadFields;
  result: PaperResult;
  /** Set when this paper is a second copy of another. It is counted once. */
  copyOf?: Working;
  /** Set when a newer Social Security letter for the same person is used instead. */
  supersededBy?: Working;
};

/** Read a value whatever shape the stored reading has. */
export function valueOf<K extends ValueField>(w: Pick<Working, "values">, field: K) {
  const read = w.values[field] as ReadValue<NonNullable<ReadFields[K]>["value"]> | undefined;
  return (read?.value ?? null) as NonNullable<ReadFields[K]>["value"] | null;
}

export const sameText = (a: string, b: string) =>
  a.trim().replace(/\s+/g, " ").toLowerCase() === b.trim().replace(/\s+/g, " ").toLowerCase();

export const blocking = (c: PaperCheck) => c.state === "failed" || c.state === "unconfirmed";
/** Checks that hold the whole paper, whichever values a program reads. */
const wholePaper: CheckId[] = ["date", "same_payday"];
export const touches = (c: PaperCheck, uses: Iterable<ValueField>) => {
  const set = new Set(uses);
  return wholePaper.includes(c.id) || c.fields.some((f) => set.has(f));
};
export const touchesIncomplete = (c: PaperCheck, uses: Iterable<ValueField>) =>
  c.state === "incomplete" && (c.id === "pages" || c.fields.includes("page") || touches(c, uses));

export const benefitOf = (w: Working) =>
  w.paper.kind === "benefit_letter" ? valueOf(w, "benefitProgram") : null;
export const employerOf = (w: Working) => valueOf(w, "employer");
export const stubDate = (w: Working) => (w.paper.kind === "pay_stub" ? valueOf(w, "payDate") : null);
export const paperDate = (w: Working) =>
  w.paper.kind === "pay_stub"
    ? valueOf(w, "payDate")
    : w.paper.kind === "benefit_letter"
      ? valueOf(w, "letterDate")
      : null;
export const sameJob = (a: Paper, b: Paper) => a.memberId === b.memberId && a.jobId === b.jobId;
/** Counted: not a second copy and not replaced by a newer letter. */
export const counted = (w: Working) => !w.copyOf && !w.supersededBy;
/** A stub with a real pay date on or before the review date. */
export const datedStub = (w: Working) => {
  const d = stubDate(w);
  return w.paper.kind === "pay_stub" && counted(w) && !!d && !isFuture(d, w.reviewDate);
};
export const isCurrent = (w: Working) =>
  datedStub(w) && dayNumber(stubDate(w)!, w.reviewDate) <= policy.currentDays;

export const benefitNames: Record<BenefitProgram, string> = {
  SNAP: "SNAP",
  TANF: "TANF",
  SSI: "SSI",
  LIHEAP: "LIHEAP",
  SOCIAL_SECURITY: "Social Security",
};
/** "A SNAP letter", "An SSI letter". */
export const article = (benefitName: string) => (benefitName === "SSI" ? "An" : "A");

/** "Larkspur Linen Service pay stub paid 11 Dec 2026", without broken words when values are missing. */
export function describe(w: Working, withEmployer = true): string {
  const employer = withEmployer ? employerOf(w) : null;
  const by = employer ? `${employer} ` : "";
  switch (w.paper.kind) {
    case "pay_stub": {
      const d = stubDate(w);
      return `${by}pay stub ${d ? `paid ${formatDate(d)}` : "with no readable pay date"}`;
    }
    case "w2": {
      const year = valueOf(w, "taxYear");
      return `${by}W-2${year ? ` for ${year}` : ""}`;
    }
    case "employment_verification":
      return `${by}Employment Verification Form`;
    case "benefit_letter": {
      const b = benefitOf(w);
      const d = valueOf(w, "letterDate");
      return `${b ? `${benefitNames[b]} ` : "benefit "}letter${d ? ` dated ${formatDate(d)}` : ""}`;
    }
  }
}

// ---------------------------------------------------------------------------
// Values as used

/** Values each paper must show before any program or the income figure can rely on it. */
export function requiredFields(paper: Paper, values: ReadFields): ValueField[] {
  switch (paper.kind) {
    case "pay_stub":
      return ["name", "employer", "payDate", "gross", "deductions", "net", "frequency"];
    case "w2":
      return ["name", "employer", "taxYear", "gross"];
    case "employment_verification":
      return ["name", "employer"];
    case "benefit_letter": {
      const base: ValueField[] = ["name", "benefitProgram", "letterDate"];
      const benefit = values.benefitProgram?.value;
      if (benefit === "SOCIAL_SECURITY") return [...base, "monthlyAmount", "frequency", "benefitYear"];
      if (benefit === "SSI" || benefit === "TANF") return [...base, "monthlyAmount", "frequency"];
      return base;
    }
  }
}

export function effectiveValues(paper: Paper, fields: ReadFields | undefined, actions: PersonAction[]) {
  const values: ReadFields = {};
  const shown: PaperResult["values"] = {};
  const invalid: ValueField[] = [];
  const source = (fields ?? {}) as Record<string, ReadValue<unknown> | undefined>;
  const set = (key: ValueField, read: ReadValue<unknown>) =>
    ((values as Record<string, ReadValue<unknown>>)[key] = read);

  for (const key of Object.keys(fieldNames) as ValueField[]) {
    const read = source[key];
    // A printed note is data. It is never used, so it is left out entirely.
    if (key === "note" || !read || typeof read !== "object") continue;
    shown[key] = { ...read, by: "reader" };
    set(key, { ...read });
  }
  for (const action of actions) {
    if (action.kind === "correct_value" && action.paperId === paper.id) {
      const before = source[action.field];
      const read = { value: action.value, evidence: before?.evidence ?? "", confidence: 1 };
      set(action.field, read);
      shown[action.field] = { ...read, by: "caseworker", readAs: before?.value ?? null };
    }
    if (
      action.kind === "confirm_frequency" &&
      paper.kind === "pay_stub" &&
      action.memberId === paper.memberId &&
      action.jobId === paper.jobId
    ) {
      const before = source.frequency;
      const read = { value: action.frequency, evidence: before?.evidence ?? "", confidence: 1 };
      set("frequency", read);
      shown.frequency = { ...read, by: "caseworker", readAs: before?.value ?? null } as EffectiveValue;
    }
  }
  // Unreadable, blank and impossible values are never used.
  for (const [key, read] of Object.entries(values) as [ValueField, ReadValue<unknown>][]) {
    const v = read.value;
    if (read.issue || v === null || v === undefined) set(key, { ...read, value: null });
    else if (typeof v === "string" && !v.trim()) set(key, { ...read, value: null });
    else if (validateValue(key, v)) {
      invalid.push(key);
      set(key, { ...read, value: null });
    }
  }
  return { values, shown, invalid };
}

// ---------------------------------------------------------------------------
// Checks on one paper

const issueWords = {
  cut_off: "is cut off",
  unreadable: "can't be read",
  on_a_later_page: "is on a later page",
};

export function paperChecks(
  paper: Paper,
  values: ReadFields,
  invalid: ValueField[],
  packet: Packet,
  reviewDate: IsoDate,
  actions: PersonAction[],
): PaperCheck[] {
  const checks: PaperCheck[] = [];
  const w = { values };
  const member = packet.members.find((m) => m.id === paper.memberId);
  const readName = valueOf(w, "name");
  const nameAccepted = (name: string) =>
    actions.find(
      (a) => a.kind === "accept_name" && a.memberId === paper.memberId && sameText(a.nameOnPaper, name),
    );

  if (readName !== null) {
    if (!member)
      checks.push({
        id: "name",
        label: "Name matches the household member",
        fields: ["name"],
        state: "failed",
        detail: "The paper is filed under someone who isn't listed with the household's papers.",
      });
    else {
      const differences: NonNullable<PaperCheck["differences"]> = [];
      if (!sameText(readName, member.name))
        differences.push({ label: "Name", onPaper: readName, onRecord: member.name });
      const readAddress = valueOf(w, "address");
      if (differences.length && readAddress && !sameText(readAddress, packet.recordAddress))
        differences.push({ label: "Address", onPaper: readAddress, onRecord: packet.recordAddress });
      const accepted = nameAccepted(readName);
      checks.push({
        id: "name",
        label: "Name matches the household member",
        fields: ["name"],
        state: !differences.length ? "passed" : accepted ? "settled" : "failed",
        ...(differences.length && {
          detail:
            accepted?.kind === "accept_name"
              ? `Accepted by a caseworker: ${accepted.reason}`
              : "The name differs from the record.",
          differences,
        }),
      });
    }
  }

  // Required values that are missing, and any value the paper hides.
  const required = requiredFields(paper, values);
  const missing = (Object.keys(fieldNames) as ValueField[]).filter((k) => {
    if (k === "note" || invalid.includes(k)) return false;
    const read = values[k];
    return read?.issue ? true : required.includes(k) && valueOf(w, k) === null;
  });
  if (missing.length) {
    const unchecked =
      paper.kind === "pay_stub" &&
      (missing.includes("deductions") || missing.includes("net")) &&
      !missing.includes("gross");
    const words = missing.map((k) => {
      const issue = values[k]?.issue;
      return `${fieldNames[k]} ${issue ? issueWords[issue] : "wasn't read"}`;
    });
    checks.push({
      id: "complete",
      label: "Every value can be read",
      fields: unchecked ? [...missing, "gross"] : missing,
      state: "incomplete",
      detail:
        capitalise(words.join("; ")) + (unchecked ? ", so the gross pay can't be checked against it" : ""),
    });
  }

  if (invalid.length) {
    const arithmetic = paper.kind === "pay_stub" && invalid.some((k) => k === "deductions" || k === "net");
    checks.push({
      id: "valid",
      label: "Every value is possible",
      fields: arithmetic && !invalid.includes("gross") ? [...invalid, "gross"] : invalid,
      state: "failed",
      detail: `${capitalise(listWords(invalid.map((k) => fieldNames[k])))} as read ${invalid.length > 1 ? "aren't" : "isn't"} possible. A person enters ${invalid.length > 1 ? "them" : "it"} from the paper.`,
    });
  }

  // Values the reader wasn't sure of.
  const unsure = required.filter((k) => {
    const read = values[k];
    if (!read || read.value === null || read.confidence >= policy.minConfidence) return false;
    return !(k === "name" && readName !== null && nameAccepted(readName));
  });
  if (unsure.length)
    checks.push({
      id: "confidence",
      label: "Every value was read with confidence",
      fields: unsure,
      state: "unconfirmed",
      detail: `The reader wasn't sure of ${listWords(unsure.map((k) => fieldNames[k]))}. A person checks it against the paper.`,
    });

  // Dates after the review date.
  const date =
    paper.kind === "pay_stub"
      ? valueOf(w, "payDate")
      : paper.kind === "benefit_letter"
        ? valueOf(w, "letterDate")
        : null;
  const taxYear = paper.kind === "w2" ? valueOf(w, "taxYear") : null;
  if ((date && isFuture(date, reviewDate)) || (taxYear && taxYear > Number(reviewDate.slice(0, 4))))
    checks.push({
      id: "date",
      label: "Dated on or before the review date",
      fields: paper.kind === "w2" ? ["taxYear"] : paper.kind === "pay_stub" ? ["payDate"] : ["letterDate"],
      state: "failed",
      detail: date
        ? `Dated ${formatDate(date)}, after the review date of ${formatDate(reviewDate)}. A person checks it, and it doesn't count toward any total.`
        : `The W-2 is for ${taxYear}, after the review date. A person checks it.`,
    });

  if (paper.kind !== "pay_stub") return checks;

  const page = valueOf(w, "page");
  if (page && page.number < page.of)
    checks.push({
      id: "pages",
      label: "Every page is here",
      fields: ["page"],
      state: "incomplete",
      detail: `Only page ${page.number} of ${page.of} is here`,
    });

  const gross = valueOf(w, "gross");
  const deductions = valueOf(w, "deductions");
  const net = valueOf(w, "net");
  const arithmetic = { id: "arithmetic", label: "Gross minus deductions equals net" } as const;
  checks.push(
    gross === null || deductions === null || net === null
      ? {
          ...arithmetic,
          fields: ["gross", "deductions", "net"],
          state: "not_checked",
          detail: "A value is missing, so gross minus deductions can't be checked.",
        }
      : {
          ...arithmetic,
          fields: ["gross", "deductions", "net"],
          state: gross - deductions === net ? "passed" : "failed",
          detail:
            gross - deductions === net
              ? `${formatCents(gross)} - ${formatCents(deductions)} = ${formatCents(net)}`
              : `Gross minus deductions doesn't equal net. ${formatCents(gross)} - ${formatCents(deductions)} = ${formatCents(gross - deductions)}, but net is ${formatCents(net)}.`,
        },
  );

  const frequency = valueOf(w, "frequency");
  const settled = actions.some(
    (a) => a.kind === "confirm_frequency" && a.memberId === paper.memberId && a.jobId === paper.jobId,
  );
  const wording = (values.frequency?.evidence ?? "").trim();
  const named = wording ? frequencyFromWords(wording) : null;
  const wordingCheck = {
    id: "frequency_wording",
    label: "Printed pay frequency agrees with the reading",
    fields: ["frequency"] as ValueField[],
  } as const;
  const unclear =
    named === "ambiguous"
      ? `"${wording}" can mean twice a month or every two months. A person confirms it.`
      : `The paper says "${wording}", which doesn't name a pay frequency. A person confirms it.`;
  checks.push(
    frequency === null
      ? { ...wordingCheck, state: "not_checked", detail: "The pay frequency wasn't read." }
      : !wording
        ? {
            ...wordingCheck,
            state: "not_checked",
            detail: "No printed pay frequency was read, so the reading is used as is.",
          }
        : named && named !== "ambiguous"
          ? named === frequency
            ? { ...wordingCheck, state: "passed" }
            : {
                ...wordingCheck,
                state: "failed",
                detail: `The paper says "${wording}", but it was read as paid ${frequencyWords[frequency]}. A person confirms it.`,
              }
          : settled
            ? { ...wordingCheck, state: "settled", detail: "Confirmed by a caseworker." }
            : { ...wordingCheck, state: "unconfirmed", detail: unclear },
  );
  return checks;
}
