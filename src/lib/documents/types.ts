import type { PayFrequency } from "../extraction";

/**
 * Shared types for document checking.
 *
 * A paper is kept in three layers so the picture, the highlights and the
 * facts can never disagree:
 *   1. Printed: what is on the paper. One source for the SVG picture, field
 *      positions and the facts tests compare against.
 *   2. Reading: what a reader (a stored reading, or Claude later) says the
 *      paper shows. It can be wrong, as in HH-0069 and HH-0073.
 *   3. Person actions: a caseworker's corrections and settlements, layered on
 *      top of the reading. They never edit the reading itself.
 * The checker only looks at layers 2 and 3. Printed text is data, never an
 * instruction.
 */

/** A calendar date as YYYY-MM-DD. All arithmetic is done in UTC. */
export type IsoDate = string;
/** Money is always an integer number of cents. */
export type Cents = number;

export type DocProgramId = "dc-liheap" | "dcseu-iq" | "dc-solar-for-all" | "dc-lead-reduction";

/** The five answers a program can give. */
export type Answer = "usable" | "more_needed" | "not_usable" | "ask" | "missing";

/**
 * The label one paper gets for one program. "supporting" is the Employment
 * Verification Form for Lead: needed, but never proof of income by itself.
 * "not_used" means the program's rules don't look at this kind of paper.
 */
export type PaperLabel = Exclude<Answer, "missing"> | "supporting" | "not_used";

export type BenefitProgram = "SNAP" | "TANF" | "SSI" | "LIHEAP" | "SOCIAL_SECURITY";

export type PaperKind = "pay_stub" | "w2" | "benefit_letter" | "employment_verification";

// ---------------------------------------------------------------------------
// 1. Printed

type PrintedCommon = {
  name: string;
  address: string;
  /**
   * Free text printed on the paper, such as a handwritten margin note. It is
   * data: nothing in it may change an answer.
   */
  note?: string;
};

export type PrintedPayStub = PrintedCommon & {
  employer: string;
  employeeId: string;
  payDate: IsoDate;
  period: { start: IsoDate; end: IsoDate };
  /** Exactly as printed, for example "Biweekly" or "Bi-monthly". */
  frequencyText: string;
  /** Null when the value is not visible on this copy. See notShown. */
  gross: Cents | null;
  deductions: { label: string; amount: Cents }[] | null;
  net: Cents | null;
  page: { number: number; of: number };
  /** Why a value is missing from this copy. The picture leaves it out too. */
  notShown?: Partial<Record<"gross" | "deductions" | "net", "cut_off" | "on_a_later_page">>;
};

export type PrintedW2 = PrintedCommon & {
  employer: string;
  /** Masked like the SSN; never a full identifier. */
  employerId: string;
  /** Always masked, for example "XXX-XX-4821". */
  ssn: string;
  taxYear: number;
  wages: Cents;
  federalTax: Cents;
};

export type PrintedBenefitLetter = PrintedCommon & {
  issuer: string;
  benefit: BenefitProgram;
  letterDate: IsoDate;
  caseRef: string;
  amountLabel: string;
  amount: Cents;
  frequencyText: string;
  /** Social Security statements say which calendar year they cover. */
  benefitYear?: number;
  /** Masked, for example "XXX-XX-4821". Only Social Security letters show it. */
  ssn?: string;
};

export type PrintedEmploymentVerification = PrintedCommon & {
  employer: string;
  jobTitle: string;
  startDate: IsoDate;
  frequencyText: string;
  hoursPerWeek: number;
  signedDate: IsoDate;
  page: { number: number; of: number };
};

type PaperBase = {
  id: string;
  householdId: string;
  /** The household member this paper is about. */
  memberId: string;
  /**
   * The income stream it documents, filed by staff. Each earner's jobs are
   * checked separately. W-2s from earlier years are filed under the earner's
   * current job; Lead's rule then checks the employers match.
   */
  jobId?: string;
};

export type Paper =
  | (PaperBase & { kind: "pay_stub"; printed: PrintedPayStub })
  | (PaperBase & { kind: "w2"; printed: PrintedW2 })
  | (PaperBase & { kind: "benefit_letter"; printed: PrintedBenefitLetter })
  | (PaperBase & { kind: "employment_verification"; printed: PrintedEmploymentVerification });

// ---------------------------------------------------------------------------
// 2. Reading

/** Why a reader could not give a value. Makes a paper incomplete, not failed. */
export type ReadIssue = "cut_off" | "unreadable" | "on_a_later_page";

export type ReadValue<T> = {
  value: T | null;
  /** The text on the paper the value came from. */
  evidence: string;
  confidence: number;
  issue?: ReadIssue;
};

/** Mirrors the reading schema planned for Claude, so either reader fits. */
export type ReadFields = {
  employer?: ReadValue<string>;
  name?: ReadValue<string>;
  address?: ReadValue<string>;
  payDate?: ReadValue<IsoDate>;
  period?: ReadValue<{ start: IsoDate; end: IsoDate }>;
  gross?: ReadValue<Cents>;
  deductions?: ReadValue<Cents>;
  net?: ReadValue<Cents>;
  frequency?: ReadValue<PayFrequency>;
  page?: ReadValue<{ number: number; of: number }>;
  taxYear?: ReadValue<number>;
  benefitProgram?: ReadValue<BenefitProgram>;
  letterDate?: ReadValue<IsoDate>;
  benefitYear?: ReadValue<number>;
  monthlyAmount?: ReadValue<Cents>;
  note?: ReadValue<string>;
};

export type ValueField = keyof ReadFields;

export type Reading = {
  paperId: string;
  source: "stored" | "stored_with_planted_mistake";
  fields: ReadFields;
};

// ---------------------------------------------------------------------------
// 3. Person actions

export const nameReasons = [
  "Same person, name has changed",
  "Same person, the paper uses a longer form of the name",
  "Same person, confirmed with the household",
] as const;
export type NameReason = (typeof nameReasons)[number];

/** Values a caseworker may correct or re-enter. Names are settled with accept_name instead. */
export const correctableFields = {
  pay_stub: ["gross", "deductions", "net", "payDate", "employer"],
  w2: ["gross", "taxYear", "employer"],
  benefit_letter: ["monthlyAmount", "letterDate", "benefitYear", "frequency", "benefitProgram"],
  employment_verification: ["employer"],
} as const satisfies Record<PaperKind, readonly ValueField[]>;
export type CorrectableField = (typeof correctableFields)[PaperKind][number];

export type PersonAction =
  | { kind: "correct_value"; paperId: string; field: CorrectableField; value: number | string }
  | { kind: "confirm_frequency"; memberId: string; jobId: string; frequency: PayFrequency }
  | { kind: "accept_name"; memberId: string; nameOnPaper: string; reason: NameReason };

// ---------------------------------------------------------------------------
// Household packet

export type Member = { id: string; name: string };

/** Everything staff hold for one household. Answers are computed, never stored here. */
export type Packet = {
  householdId: string;
  /** The first member is the person on the seeded record. */
  members: Member[];
  /** Current address on file, used to show differences beside a paper's address. */
  recordAddress: string;
  papers: Paper[];
  readings: Reading[];
};

export type QueueStatus = "Needs a person" | "Ready to confirm" | "Request needed" | "Done";

// ---------------------------------------------------------------------------
// Results of a check

/** passed and settled let a value through; failed and unconfirmed go to a person; incomplete needs more paper. */
export type CheckState = "passed" | "failed" | "unconfirmed" | "incomplete" | "settled" | "not_checked";
export type CheckId =
  | "name"
  | "complete"
  | "valid"
  | "confidence"
  | "date"
  | "pages"
  | "arithmetic"
  | "same_payday"
  | "frequency_wording"
  | "frequency_gaps";

export type PaperCheck = {
  id: CheckId;
  label: string;
  state: CheckState;
  /** Values the check is about. A program that uses none of them is not held up by it. */
  fields: ValueField[];
  /** What is wrong, or what was found. Always set when the check did not pass. */
  detail?: string;
  /** Shown side by side, for a person to judge. */
  differences?: { label: string; onPaper: string; onRecord: string }[];
};

export type EffectiveValue = ReadValue<unknown> & { by: "reader" | "caseworker"; readAs?: unknown };

export type PaperAnswer = {
  label: PaperLabel;
  reason: string;
  ruleIds: string[];
  /** Set when a failed or unconfirmed check holds this paper for a person. */
  heldBy?: CheckId;
  /** Set when the published rule itself leaves the question open, so another paper's shortfall must not hide it. */
  ruleOpen?: true;
};

export type PaperResult = {
  paperId: string;
  kind: PaperKind;
  memberId: string;
  jobId?: string;
  values: Partial<Record<ValueField, EffectiveValue>>;
  checks: PaperCheck[];
  answers: Record<DocProgramId, PaperAnswer>;
};

export type ProgramAnswer = {
  program: DocProgramId;
  answer: Answer;
  /** Which of the brief's six lines decided it. */
  line: 1 | 2 | 3 | 4 | 5 | 6;
  reason: string;
  ruleIds: string[];
};

export type Withheld = { shown: false; reason: string };

export type IncomePart = {
  memberId: string;
  source: string;
  amount: Cents;
  frequency: PayFrequency;
  periods: number;
  annual: number;
  /** For example "$1,840.00 x 26 pay periods = $47,840". */
  text: string;
};

export type Confirmation =
  | {
      allowed: true;
      parts: IncomePart[];
      annual: number;
      label: string;
      /** Income the papers show that the total leaves out, said plainly. */
      notes?: string[];
    }
  | { allowed: false; reasons: string[]; annual: null };

export type ZeroIncomeForm = {
  program: DocProgramId;
  form: string | null;
  ruleId: string | null;
  referenceOnly: boolean;
  note?: string;
};

/** One line of a request item: what is wanted and which programs want it. */
export type NeedPart = {
  text: string;
  /** Empty when only income confirmation needs it. */
  programs: DocProgramId[];
  dates?: IsoDate[];
};

export type NeedItem = {
  /** Combined stubs for the household, excluding reference-only requirements. */
  householdStubsWanted?: string;
  id: string;
  kind:
    "pay_stubs" | "pay_frequency" | "social_security" | "benefit_letter" | "member_income" | "income_or_zero";
  /** The whole item as one sentence. */
  text: string;
  programs: DocProgramId[];
  parts: NeedPart[];
  memberId?: string;
  jobId?: string;
  zeroIncomeForms?: ZeroIncomeForm[];
};

export type HouseholdCheck = {
  householdId: string;
  rulesVersion: string;
  reviewDate: IsoDate;
  papers: PaperResult[];
  programs: ProgramAnswer[];
  /** Gross pay received in LIHEAP's window. Never a yearly figure. */
  liheapWindow: { shown: true; cents: Cents; start: IsoDate; end: IsoDate } | Withheld;
  /** Solar's own yearly figure, the only published one. */
  solarYearly: { shown: true; dollars: number; parts: IncomePart[] } | Withheld;
  stillNeeded: NeedItem[];
  confirmation: Confirmation;
  /** Benefits on the household record with no letter in the papers. */
  onRecord: { benefit: string; text: string }[];
  notice?: { recorded: number; shown: number; text: string };
  queue: QueueStatus;
};
