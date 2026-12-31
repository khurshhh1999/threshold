import type { PayFrequency } from "../extraction";
import type { BenefitProgram, DocProgramId, IsoDate, PaperKind, PaperLabel, ValueField } from "./types";

/**
 * Document rules as data. The checker reads every outcome, age limit and
 * multiplier from here, so changing a rule changes the answer. Nothing below
 * has been confirmed by program staff.
 */

export const rulesVersion = "documents-2026-12-31.1";

/**
 * The review date of the made-up sample households, and of nothing else. The
 * checker takes the review date as an input and has no default. The samples
 * pass this one, so their answers never move.
 */
export const sampleReviewDate: IsoDate = "2026-12-15";
const checkedOn: IsoDate = "2026-12-15";

export type DocProgram = {
  id: DocProgramId;
  short: string;
  name: string;
  referenceOnly: boolean;
  note?: string;
};

export const docPrograms: DocProgram[] = [
  { id: "dc-liheap", short: "LIHEAP", name: "Energy Bill Assistance", referenceOnly: false },
  { id: "dcseu-iq", short: "Efficiency", name: "Income-Qualified Efficiency Upgrades", referenceOnly: false },
  { id: "dc-solar-for-all", short: "Solar", name: "Community Solar", referenceOnly: false },
  {
    id: "dc-lead-reduction",
    short: "Lead",
    name: "Lead Reduction",
    referenceOnly: true,
    note: "Not one of Threshold's six programs. Shown because it accepts W-2s.",
  },
];

/** Threshold programs with no document rules yet. Nothing is invented for them. */
export const programsWithoutRules = [
  { id: "utility-discount", short: "Bill discount", text: "No document rules added yet" },
  { id: "home-repair", short: "Home repair", text: "No document rules added yet" },
  { id: "dc-wap", short: "Weatherization", text: "No document rules added yet" },
] as const;

type Source = {
  sourceTitle: string;
  url: string;
  /** As precise as the source allows: a day, a month or a year. */
  sourceDate: string | null;
  /** Why there is no source date, when there isn't one. */
  sourceDateNote?: string;
  checkedOn: IsoDate;
  caveat?: string;
};

const sources = {
  liheapPlan: {
    sourceTitle: "DC LIHEAP detailed model plan, FY27",
    url: "https://doee.dc.gov/sites/default/files/dc/sites/doee/documents/DETAILED%20MODEL%20PLAN%20%28LIHEAP%29_10_01_2026-Final.pdf",
    sourceDate: "2026-10-01",
    checkedOn,
  },
  liheapFaq: {
    sourceTitle: "DC LIHEAP FAQ, FY25",
    url: "https://doee.dc.gov/sites/default/files/dc/sites/doee/service_content/attachments/LIHEAP%20FAQ%20FY%2025--10.1.24.pdf",
    sourceDate: "2024-10-01",
    checkedOn,
    caveat:
      "FY25 wording. The FAQ linked from DOEE's page on 30 Dec 2026 is an FY24 file with the same sentence. Confirm it still applies",
  },
  liheapZeroIncome: {
    sourceTitle: "DOEE Income Statement form (LIHEAP zero income)",
    url: "https://doee.dc.gov/sites/default/files/dc/sites/doee/documents/Zero%20Income%20form%20%28LIHEAP%29.pdf",
    sourceDate: null,
    sourceDateNote: "No date recorded for this form",
    checkedOn,
  },
  dcseu: {
    sourceTitle: "DCSEU: how to qualify",
    url: "https://www.dcseu.com/homeowners-renters/qualify",
    sourceDate: null,
    sourceDateNote: "Web page with no publication date recorded",
    checkedOn,
  },
  solar: {
    sourceTitle: "Solar for All income verification guidance",
    url: "https://doee.dc.gov/sites/default/files/dc/sites/ddoe/service_content/attachments/Solar%20for%20All%20-%20Income%20Verification%20Guidance_3.1_update%20FINAL.pdf",
    sourceDate: "2022-07",
    checkedOn,
    caveat: "July 2022 guidance, may have been replaced",
  },
  lead: {
    sourceTitle: "Lead Reduction Program income and asset documentation guide",
    url: "https://doee.dc.gov/sites/default/files/dc/sites/ddoe/service_content/attachments/LRP%20Income%20and%20Asset%20Documentation%20Guide.pdf",
    sourceDate: "2021",
    checkedOn,
    caveat: "2021 guide, confirm before use",
  },
} satisfies Record<string, Source>;

/**
 * Who a paper can come from, as a visit brief words it. A rule names one of
 * these in comesFrom, with a note of where that was taken from. Nothing is
 * guessed: a rule with no comesFrom is shown as "source not recorded".
 */
export const paperSources = {
  employer: "the employer",
  social_security_administration: "the Social Security Administration",
  household: "the household itself",
  doee: "the DC Department of Energy and Environment",
  worker_then_employer: "the worker, who fills in and signs the first page; the employer completes the second",
  dc_human_services: "the DC Department of Human Services, when it is a DC benefit",
  benefit_agency: "the agency that pays the benefit",
} as const;
export type PaperSourceId = keyof typeof paperSources;

type ComesFrom = { comesFrom: PaperSourceId; comesFromNote: string };

/**
 * Where each kind of paper comes from. "Threshold's own reading" means no
 * published document was quoted for it: it is simply what the paper is.
 * A rule that covers letters from more than one agency uses benefit_agency,
 * and benefitLetterSources below says which agency pays each benefit. "When
 * it is a DC benefit" is said because no program says whether another
 * state's SNAP or TANF letter counts. docs/DATA_SOURCES.md lists what was read.
 */
const from = {
  payStub: {
    comesFrom: "employer",
    comesFromNote: "Threshold's own reading: a pay stub is what an employer gives a worker for each payday.",
  },
  w2: {
    comesFrom: "employer",
    comesFromNote:
      "IRS General Instructions for Forms W-2 and W-3 (2026), cited in docs/DATA_SOURCES.md: employers give the W-2 to employees.",
  },
  employmentForm: {
    comesFrom: "worker_then_employer",
    comesFromNote:
      "Lead guide (2021) and DOEE's Employment Verification Form (July 2021): the worker fills in and signs the first page, and the employer completes the second.",
  },
  socialSecurity: {
    comesFrom: "social_security_administration",
    comesFromNote:
      "SSA FAQ KA-01717 (13 March 2024): the Social Security Administration issues the benefit verification letter, also called a proof of income or award letter.",
  },
  snapTanfSsi: {
    comesFrom: "benefit_agency",
    comesFromNote:
      "DHS's combined benefits application and District Direct proof of benefits guide (2023): DHS issues DC SNAP and TANF notices. SSA's SSI overview (2026) and FAQ KA-01717: SSA issues the SSI letter.",
  },
  snapTanfSsiLiheap: {
    comesFrom: "benefit_agency",
    comesFromNote:
      "DHS's combined application and District Direct guide (2023): DHS issues DC SNAP and TANF notices. SSA FAQ KA-01717 and SSI overview (2026): SSA issues the SSI letter. DOEE's LIHEAP page: DOEE alone processes LIHEAP.",
  },
  socialSecuritySsiTanf: {
    comesFrom: "benefit_agency",
    comesFromNote:
      "SSA FAQ KA-01717 and SSI overview (2026): SSA issues the letter for Social Security and SSI. DHS's combined application and District Direct guide (2023): DHS issues DC TANF notices. The Lead guide says only the authorizing agency.",
  },
  liheapLetter: {
    comesFrom: "doee",
    comesFromNote:
      "DOEE's LIHEAP page: DOEE alone takes and processes LIHEAP applications. No published page names the approval letter.",
  },
  zeroIncomeForm: {
    comesFrom: "household",
    comesFromNote: "This rule's own reason, from its cited source: the household signs or completes the form.",
  },
} satisfies Record<string, ComesFrom>;

/**
 * The letter asked for when pay dates fit no pay frequency. It is the
 * checker's own step, not a program rule, so its source is kept here.
 */
/**
 * Which agency pays each benefit, for a rule whose source is benefit_agency.
 * The visit brief looks the benefit of the letter it asks for up here, so a
 * SNAP letter names one agency and an SSI letter another under the same rule.
 */
export const benefitAgency: PaperSourceId = "benefit_agency";
export const benefitLetterSources: Record<BenefitProgram, PaperSourceId> = {
  SOCIAL_SECURITY: "social_security_administration",
  SSI: "social_security_administration",
  SNAP: "dc_human_services",
  TANF: "dc_human_services",
  LIHEAP: "doee",
};

export const frequencyLetter: ComesFrom = {
  comesFrom: "employer",
  comesFromNote: "Threshold's own reading: the checker asks for a letter from the employer stating how often they pay.",
};

/**
 * accepted: the paper counts when its terms are met.
 * more_needed: right kind, never enough on its own.
 * refused: published as not acceptable.
 * ask: not named in the published documents. Not listed is not refused.
 * supporting: needed alongside proof of income, never proof by itself.
 * not_used: this program does not look at this kind of paper.
 */
export type RuleOutcome = "accepted" | "more_needed" | "refused" | "ask" | "supporting" | "not_used";

export type RuleTerms = {
  /** Values the program reads from the paper. A failed check on any of them goes to a person. */
  uses: ValueField[];
  /**
   * Answer by age of the pay date or letter date, counting the review date as day 1.
   * `assumption` is set when the limit is Threshold's reading rather than published.
   */
  age?: { bands: { withinDays: number; label: PaperLabel }[]; otherwise: PaperLabel; assumption?: string };
  /** Every payday in the last N days needs a stub (LIHEAP). */
  windowDays?: number;
  /** Set when the window rule is Threshold's reading rather than published. */
  windowAssumption?: string;
  /** Pay periods per year the program publishes. Other frequencies get `otherwise`. */
  yearly?: { perYear: Partial<Record<PayFrequency, number>>; otherwise: PaperLabel };
  /** Stubs in a row needed from one job, and whether the Employment Verification Form must come too. */
  consecutive?: { min: number; needsForm: boolean };
  /** W-2s for the years before the review year, from one employer. See policy.w2IssueMonth for January. */
  pastYears?: { count: number; sameEmployer: boolean; needsForm: boolean };
  /** The statement must cover the review date's calendar year. */
  calendarYear?: boolean;
  /** The letter alone satisfies the program for the whole household. */
  coversHousehold?: boolean;
};

type RuleBase = Source & {
  id: string;
  program: DocProgramId;
  reason: string;
  quote?: string;
  section?: string;
  /** A published source that disagrees. Shown, never hidden. */
  conflict?: string;
  /** Other rules this answer also rests on, cited beside it. */
  alsoCites?: string[];
  /** Who the paper or form comes from. Left out when nothing recorded says, and then shown as not recorded. */
  comesFrom?: PaperSourceId;
  /** Where that was taken from. Set whenever comesFrom is. */
  comesFromNote?: string;
  confirmedByStaff: false;
};

export type PaperRule = RuleBase & {
  role: "paper";
  paper: PaperKind;
  /** For benefit letters: which letters this rule covers. */
  benefits?: BenefitProgram[];
  outcome: RuleOutcome;
  terms: RuleTerms;
};

export type CitationRule = RuleBase & { role: "citation" };

export type ZeroIncomeRule = RuleBase & { role: "zero_income"; form: string };

export type DocumentRule = PaperRule | CitationRule | ZeroIncomeRule;

const categorical: BenefitProgram[] = ["SNAP", "TANF", "SSI"];

/** Limits the checker applies across programs. Changing one here changes the answers. */
export const policy = {
  /** LIHEAP's window for gross pay, in days counting the review date as day 1. */
  liheapWindowDays: 30,
  /** LIHEAP: papers older than this don't count. */
  liheapValidDays: 90,
  /** Current income comes only from stubs paid within this many days (section 7). */
  currentDays: 30,
  /** A value read with less confidence than this goes to a person. */
  minConfidence: 0.6,
  /**
   * The last month of the year in which an employer may still issue last
   * year's W-2: 1 is January. Until it ends, a job with the two older years
   * and not last year's goes to a person. The programs publish nothing on this.
   */
  w2IssueMonth: 1,
} as const;
const { liheapWindowDays, liheapValidDays, currentDays } = policy;

const windowAssumption =
  "That every expected payday in the 30 days needs a stub is Threshold's assumption; the plan and FAQ don't say so.";
const letterAgeAssumption =
  "The 90-day limit for an award letter is Threshold's assumption, read from FAQ wording about a payroll stub or other proof.";

const leadQuote =
  "Most recent 4-6 consecutive paystubs, or W-2 forms for the past two years (only if with same employer)";

export const documentRules: DocumentRule[] = [
  // LIHEAP ------------------------------------------------------------------
  {
    ...sources.liheapPlan,
    id: "liheap-pay-stub",
    ...from.payStub,
    role: "paper",
    program: "dc-liheap",
    paper: "pay_stub",
    outcome: "accepted",
    section: "17.4",
    reason:
      "Pay stubs are ticked in the plan's list, and papers older than 90 days don't count. Threshold assumes every payday in the last 30 days needs a stub; that is not published.",
    terms: {
      uses: ["name", "gross", "payDate", "frequency"],
      age: {
        bands: [
          { withinDays: liheapWindowDays, label: "usable" },
          { withinDays: liheapValidDays, label: "more_needed" },
        ],
        otherwise: "not_usable",
      },
      windowDays: liheapWindowDays,
      windowAssumption,
    },
    alsoCites: ["liheap-period"],
    confirmedByStaff: false,
  },
  {
    ...sources.liheapFaq,
    id: "liheap-period",
    role: "citation",
    program: "dc-liheap",
    reason: "Income is the gross pay for the last 30 days, on papers from the last 90 days.",
    quote: "current gross income for the last 30 days and is valid within the last 90 days.",
    confirmedByStaff: false,
  },
  {
    ...sources.liheapPlan,
    id: "liheap-w2",
    ...from.w2,
    role: "paper",
    program: "dc-liheap",
    paper: "w2",
    outcome: "ask",
    section: "17.4",
    reason: "W-2s aren't named in the plan's list and tax statements are not ticked. A person decides.",
    terms: { uses: [] },
    confirmedByStaff: false,
  },
  {
    ...sources.liheapPlan,
    id: "liheap-social-security",
    ...from.socialSecurity,
    role: "paper",
    program: "dc-liheap",
    paper: "benefit_letter",
    benefits: ["SOCIAL_SECURITY"],
    outcome: "accepted",
    section: "17.4",
    reason:
      "Social Security award letters are ticked in the plan's list. Threshold assumes the letter must be from the last 90 days, reading the FAQ's wording about a payroll stub or other proof; that is not published for letters.",
    terms: {
      uses: ["name", "monthlyAmount", "letterDate"],
      age: {
        bands: [{ withinDays: liheapValidDays, label: "usable" }],
        otherwise: "not_usable",
        assumption: letterAgeAssumption,
      },
    },
    alsoCites: ["liheap-period"],
    confirmedByStaff: false,
  },
  {
    ...sources.liheapPlan,
    id: "liheap-categorical",
    ...from.snapTanfSsi,
    role: "paper",
    program: "dc-liheap",
    paper: "benefit_letter",
    benefits: categorical,
    outcome: "more_needed",
    section: "1.4a",
    reason:
      "SNAP, TANF or SSI settles income eligibility but not the paperwork. Income papers are still needed.",
    quote:
      "Categorical eligibility is used only to confirm income eligibility and does not alter benefit levels, documentation standards, or processing requirements.",
    terms: { uses: ["name", "benefitProgram"] },
    confirmedByStaff: false,
  },
  {
    ...sources.liheapPlan,
    id: "liheap-own-letter",
    ...from.liheapLetter,
    role: "paper",
    program: "dc-liheap",
    paper: "benefit_letter",
    benefits: ["LIHEAP"],
    outcome: "not_used",
    section: "17.4",
    reason: "A past LIHEAP letter is not one of the plan's income papers.",
    terms: { uses: [] },
    confirmedByStaff: false,
  },
  {
    ...sources.liheapPlan,
    id: "liheap-employment-form",
    ...from.employmentForm,
    role: "paper",
    program: "dc-liheap",
    paper: "employment_verification",
    outcome: "not_used",
    section: "17.4",
    reason:
      "The Employment Verification Form supports pay papers for Lead Reduction. It is not proof of income.",
    terms: { uses: [] },
    confirmedByStaff: false,
  },
  {
    ...sources.liheapZeroIncome,
    id: "liheap-zero-income",
    ...from.zeroIncomeForm,
    role: "zero_income",
    program: "dc-liheap",
    form: "DOEE's signed, notarized Income Statement form",
    reason: "A household with no income signs DOEE's Income Statement form before a notary.",
    confirmedByStaff: false,
  },

  // Efficiency (DCSEU) ------------------------------------------------------
  {
    ...sources.dcseu,
    id: "dcseu-pay-stub",
    ...from.payStub,
    comesFromNote:
      "DCSEU qualification page, Proof of Income Lookup: a pay stub is a document an employer gives an employee.",
    caveat:
      "DCSEU's FY2026 application asks for proof of income from within the past year. The 30 days here is Threshold's stricter reading",
    role: "paper",
    program: "dcseu-iq",
    paper: "pay_stub",
    outcome: "accepted",
    reason:
      "Pay stubs are accepted for every earner. The page doesn't say how recent, so paid in the last 30 days counts as current and older goes to a person.",
    terms: {
      uses: ["name", "gross", "payDate"],
      age: { bands: [{ withinDays: currentDays, label: "usable" }], otherwise: "ask" },
    },
    confirmedByStaff: false,
  },
  {
    ...sources.dcseu,
    id: "dcseu-w2",
    ...from.w2,
    role: "paper",
    program: "dcseu-iq",
    paper: "w2",
    outcome: "refused",
    reason: "DCSEU does not accept W-2s as proof of income.",
    quote:
      "1040s and 1099s are only acceptable documents for proof of self-employment income. All other tax documents, including W2s are not acceptable for proof of income.",
    terms: { uses: [] },
    confirmedByStaff: false,
  },
  {
    ...sources.dcseu,
    id: "dcseu-benefit-letter",
    ...from.snapTanfSsiLiheap,
    caveat:
      "DCSEU's FY2026 application asks for a letter dated on or after 1 October 2024. No date is checked here; a person checks it against the current form",
    role: "paper",
    program: "dcseu-iq",
    paper: "benefit_letter",
    benefits: [...categorical, "LIHEAP"],
    outcome: "accepted",
    reason: "A certification letter for SNAP, TANF, SSI, LIHEAP or another listed program is accepted.",
    terms: { uses: ["name", "benefitProgram"], coversHousehold: true },
    confirmedByStaff: false,
  },
  {
    ...sources.dcseu,
    id: "dcseu-social-security",
    ...from.socialSecurity,
    caveat: "The page also accepts form SSA-1099 for Social Security benefits. That form is not a kind of paper here",
    role: "paper",
    program: "dcseu-iq",
    paper: "benefit_letter",
    benefits: ["SOCIAL_SECURITY"],
    outcome: "ask",
    reason:
      "Social Security income is listed under account statements. An award letter isn't named, so a person decides.",
    terms: { uses: [] },
    confirmedByStaff: false,
  },
  {
    ...sources.dcseu,
    id: "dcseu-employment-form",
    ...from.employmentForm,
    role: "paper",
    program: "dcseu-iq",
    paper: "employment_verification",
    outcome: "not_used",
    reason:
      "The Employment Verification Form supports pay papers for Lead Reduction. It is not proof of income.",
    terms: { uses: [] },
    confirmedByStaff: false,
  },
  {
    ...sources.dcseu,
    id: "dcseu-zero-income",
    ...from.zeroIncomeForm,
    role: "zero_income",
    program: "dcseu-iq",
    form: "the Income Affidavit, which DOEE must approve",
    reason: "A household with no income completes the Income Affidavit. DOEE must approve it.",
    confirmedByStaff: false,
  },

  // Solar for All -------------------------------------------------------------
  {
    ...sources.solar,
    id: "solar-pay-stub",
    ...from.payStub,
    role: "paper",
    program: "dc-solar-for-all",
    paper: "pay_stub",
    outcome: "accepted",
    reason:
      "A current pay stub. The gross is multiplied by 26 or 24 by pay period. Weekly and monthly pay have no published method, so a person decides.",
    quote:
      "will multiply the gross total amount on the paycheck/paystub by 26 or 24, depending on the length of the pay period.",
    terms: {
      uses: ["name", "gross", "payDate", "frequency"],
      age: { bands: [{ withinDays: currentDays, label: "usable" }], otherwise: "ask" },
      yearly: { perYear: { biweekly: 26, semimonthly: 24 }, otherwise: "ask" },
    },
    confirmedByStaff: false,
  },
  {
    ...sources.solar,
    id: "solar-social-security",
    ...from.socialSecurity,
    role: "paper",
    program: "dc-solar-for-all",
    paper: "benefit_letter",
    benefits: ["SOCIAL_SECURITY"],
    outcome: "accepted",
    reason:
      "A Social Security statement from the current calendar year. The gross monthly amount is multiplied by 12.",
    terms: {
      uses: ["name", "monthlyAmount", "benefitYear"],
      calendarYear: true,
      yearly: { perYear: { monthly: 12 }, otherwise: "ask" },
    },
    confirmedByStaff: false,
  },
  {
    ...sources.solar,
    id: "solar-benefit-letter",
    ...from.snapTanfSsiLiheap,
    caveat:
      "July 2022 guidance, may have been replaced. It says DOEE checks current LIHEAP households itself, so a LIHEAP letter may not be needed",
    role: "paper",
    program: "dc-solar-for-all",
    paper: "benefit_letter",
    benefits: [...categorical, "LIHEAP"],
    outcome: "accepted",
    reason: "Proof of SNAP, TANF, SSI or LIHEAP from the past year is enough without pay papers.",
    terms: {
      uses: ["name", "benefitProgram", "letterDate"],
      age: { bands: [{ withinDays: 365, label: "usable" }], otherwise: "not_usable" },
      coversHousehold: true,
    },
    confirmedByStaff: false,
  },
  {
    ...sources.solar,
    id: "solar-w2",
    ...from.w2,
    role: "paper",
    program: "dc-solar-for-all",
    paper: "w2",
    outcome: "ask",
    reason: "W-2s are not listed. A person decides.",
    conflict: "DCSEU's page also covers Solar for All and refuses W-2s.",
    terms: { uses: [] },
    confirmedByStaff: false,
  },
  {
    ...sources.solar,
    id: "solar-employment-form",
    ...from.employmentForm,
    role: "paper",
    program: "dc-solar-for-all",
    paper: "employment_verification",
    outcome: "not_used",
    reason:
      "The Employment Verification Form supports pay papers for Lead Reduction. It is not proof of income.",
    terms: { uses: [] },
    confirmedByStaff: false,
  },

  // Lead Reduction (reference only) -------------------------------------------
  {
    ...sources.lead,
    id: "lead-pay-stub",
    ...from.payStub,
    role: "paper",
    program: "dc-lead-reduction",
    paper: "pay_stub",
    outcome: "accepted",
    reason:
      "Four to six pay stubs in a row from each job, with the first page of the Employment Verification Form.",
    quote: leadQuote,
    terms: { uses: ["name", "employer", "gross", "payDate"], consecutive: { min: 4, needsForm: true } },
    confirmedByStaff: false,
  },
  {
    ...sources.lead,
    id: "lead-w2",
    ...from.w2,
    role: "paper",
    program: "dc-lead-reduction",
    paper: "w2",
    outcome: "accepted",
    reason:
      "W-2s for the past two years from the same employer, with the first page of the Employment Verification Form.",
    quote: leadQuote,
    terms: {
      uses: ["name", "gross", "taxYear", "employer"],
      pastYears: { count: 2, sameEmployer: true, needsForm: true },
    },
    confirmedByStaff: false,
  },
  {
    ...sources.lead,
    id: "lead-employment-form",
    ...from.employmentForm,
    caveat:
      "2021 guide, confirm before use. DOEE's Lead page carries a note that this form may no longer be in use",
    role: "paper",
    program: "dc-lead-reduction",
    paper: "employment_verification",
    outcome: "supporting",
    reason:
      "The first page of the Employment Verification Form goes with pay stubs or W-2s. It is not proof of income by itself.",
    terms: { uses: ["name", "employer"] },
    confirmedByStaff: false,
  },
  {
    ...sources.lead,
    id: "lead-award-letter",
    ...from.socialSecuritySsiTanf,
    role: "paper",
    program: "dc-lead-reduction",
    paper: "benefit_letter",
    benefits: ["SOCIAL_SECURITY", "SSI", "TANF"],
    outcome: "accepted",
    reason:
      "The guide lists Social Security, SSI and TANF letters as proof of unearned income when they show the gross amount and how often it is paid.",
    terms: { uses: ["name", "monthlyAmount", "frequency"] },
    confirmedByStaff: false,
  },
  {
    ...sources.lead,
    id: "lead-benefit-letter",
    role: "paper",
    program: "dc-lead-reduction",
    paper: "benefit_letter",
    benefits: ["SNAP", "LIHEAP"],
    outcome: "not_used",
    reason: "No shortcut through other benefits.",
    terms: { uses: [] },
    confirmedByStaff: false,
  },
  {
    ...sources.lead,
    id: "lead-zero-income",
    ...from.zeroIncomeForm,
    role: "zero_income",
    program: "dc-lead-reduction",
    form: "a notarized Income Affidavit",
    reason: "A household with no income signs an Income Affidavit before a notary.",
    confirmedByStaff: false,
  },
];

/** What each program asks of a household with no income. Solar publishes nothing. */
export const zeroIncome: Record<DocProgramId, { ruleId: string } | { ruleId: null; note: string }> = {
  "dc-liheap": { ruleId: "liheap-zero-income" },
  "dcseu-iq": { ruleId: "dcseu-zero-income" },
  "dc-solar-for-all": { ruleId: null, note: "Solar's guidance names no zero-income form. A person decides." },
  "dc-lead-reduction": { ruleId: "lead-zero-income" },
};

/**
 * What an application packet holds, and in what order. A packet is a prepared
 * draft for a person to review, correct and submit themselves. Each line names
 * a kind the Salesforce code knows how to fill from stored data. A kind with
 * no stored source is left blank and listed for a person.
 *
 * household_ref, member_names, record_address: the household record.
 * income_papers, benefit_letters: one group of lines per paper the checker
 *   calls usable or supporting for the program, with the values that
 *   program's rule reads from it.
 * checker_answer, liheap_window_gross, solar_yearly: the checker's own answer
 *   and figures, shown as the checker's.
 * household_size, income_figure, other_income: nothing stored, always blank.
 */
export type PacketLineKind =
  | "checker_answer"
  | "household_ref"
  | "member_names"
  | "household_size"
  | "record_address"
  | "income_papers"
  | "liheap_window_gross"
  | "solar_yearly"
  | "income_figure"
  | "other_income"
  | "benefit_letters";

export type PacketSection = { title: string; lines: { kind: PacketLineKind; label: string }[] };
export type PacketOrder = { orderNote: string; sections: PacketSection[] };

/**
 * The order of the lines, and where it came from. LIHEAP and Efficiency
 * follow the topics of a published application, named in the note and listed
 * in docs/DATA_SOURCES.md. Solar keeps Threshold's own order, because DOEE
 * links no current Solar for All application. Only the order is taken from a
 * form. Section titles, labels and numbering are Threshold's own words, and
 * nothing of a form's text or layout is copied. Do not change an order to
 * follow a form without citing the form.
 */
const line = {
  answer: { kind: "checker_answer", label: "Answer on the papers" },
  ref: { kind: "household_ref", label: "Household reference" },
  names: { kind: "member_names", label: "Name of a person listed with the papers" },
  size: { kind: "household_size", label: "Number of people in the home" },
  address: { kind: "record_address", label: "Home address" },
  papers: { kind: "income_papers", label: "Income paper" },
  letters: { kind: "benefit_letters", label: "Benefit letter" },
  other: { kind: "other_income", label: "Other income in the home, or a statement that there is none" },
  liheapGross: { kind: "liheap_window_gross", label: "Gross pay in LIHEAP's 30-day window, the checker's figure" },
  figure: { kind: "income_figure", label: "Income figure for the form" },
  solarYearly: { kind: "solar_yearly", label: "Yearly figure by Solar's own method, the checker's figure" },
} satisfies Record<string, { kind: PacketLineKind; label: string }>;

/** Lead is reference only, so it has no packet. */
export const packetOrders: Record<DocProgramId, PacketOrder | null> = {
  "dc-liheap": {
    orderNote:
      "Sections follow the topics of DOEE's LIHEAP and Utility Discount paper application (file dated 20 January 2026), in Threshold's own words and numbering. The form's utilities and signature parts are not in this packet, and the online application was not read.",
    sections: [
      { title: "The checker's answer", lines: [line.answer] },
      { title: "About the applicant", lines: [line.ref, line.names] },
      { title: "About the home", lines: [line.address] },
      {
        title: "Everyone in the home and their income",
        lines: [line.size, line.papers, line.letters, line.liheapGross, line.other],
      },
    ],
  },
  "dcseu-iq": {
    orderNote:
      "Sections follow the topics of DCSEU's Fiscal Year 2026 application for home electrification and Solar for All (file dated 3 December 2025), in Threshold's own words and numbering. No Fiscal Year 2027 form was found, so check the current form.",
    sections: [
      { title: "The checker's answer", lines: [line.answer] },
      { title: "The customer and the home", lines: [line.ref, line.names, line.address] },
      { title: "Income check by benefit letter", lines: [line.letters] },
      { title: "Income check by household income", lines: [line.size, line.papers, line.figure, line.other] },
    ],
  },
  "dc-solar-for-all": {
    orderNote:
      "Threshold's own order, not the program's form. DOEE links no current Solar for All application. Benefit letters come before income papers because DOEE's July 2022 guidance checks them first.",
    sections: [
      { title: "The checker's answer", lines: [line.answer] },
      { title: "Who lives in the home", lines: [line.ref, line.names, line.size] },
      { title: "Address", lines: [line.address] },
      { title: "Benefit letters", lines: [line.letters] },
      { title: "Each earner's income papers", lines: [line.papers, line.solarYearly] },
      { title: "Other income or a no-income statement", lines: [line.other] },
    ],
  },
  "dc-lead-reduction": null,
};
export const openQuestions = [
  "Do LIHEAP's 30-day and 90-day rules still apply for FY27?",
  "Is the July 2022 Solar guidance still in force?",
  "Does SNAP alone qualify a household for weatherization?",
  "Does DCSEU accept a Social Security award letter?",
  "Who owns each rule and reviews it when a program changes?",
  "Is there a current DOEE Solar for All application, or does enrolment run only through the LIHEAP and DCSEU forms?",
  "Is Lead's Employment Verification Form still in use?",
] as const;

export const assumptions = [
  "Ages, windows and years are counted from the household's review date. Every sample household uses 15 December 2026, so its 30-day window is 16 November to 15 December, inclusive. Both date tests use the pay date.",
  "Lead's guide asks for W-2s for the past two years and doesn't say which years count in January, when last year's W-2 may not exist yet. Until the end of January, if the two years before last year are here and last year's is not, a person decides which years count.",
  "Solar's guidance asks for a Social Security statement from the current calendar year. That is read as the year the letter covers, not the year it is dated.",
  "LIHEAP's 30 days are covered when every expected payday in the window has a stub. The plan and FAQ don't say this.",
  "LIHEAP's 90-day limit is FAQ wording about a payroll stub or other proof. Applying it to Social Security award letters is Threshold's reading.",
  "The LIHEAP plan asks for income documentation for all adult household members. Threshold records household size but not ages, so a person must confirm that no one else has income.",
  "Every person listed with the papers needs their own income papers before any total is shown.",
  "Papers dated after the review date, two different stubs for one payday, a printed pay frequency that disagrees with the reading, and values read with confidence below 0.6 all go to a person.",
  "A copy of the same stub or letter is counted once. Of several Social Security letters for one person, only the newest is used.",
  "A paper with a problem holds a program only when it could change that program's answer. A current pay stub always could.",
  "Twice-a-month and monthly pay may move to the weekday before a weekend payday, and month-end pay may fall on the 28th to the 31st.",
  "Efficiency and Solar don't say how recent a stub must be. Paid in the last 30 days counts as current; older goes to a person. DCSEU's FY2026 application asks only for proof from within the past year.",
  "A name mismatch always goes to a person. That's caution, not a published rule.",
  "Days are counted with the review date as day 1, so on 15 December, 16 November is day 30 and 17 September is day 90.",
  "Efficiency and Solar need one current stub from each job.",
  "Lead's guide gives no age for its most recent stubs, so Lead does not age them. Stubs are in a row when they fall on consecutive paydays of the job's pay frequency. While the frequency is unsettled, stubs are in a row when no gap is longer than one and a half times the shortest.",
  "With only one pay date, the printed pay frequency can't be compared with the gaps, so it is used as read.",
  "A Social Security letter counts as one month's gross toward LIHEAP's 30 days.",
] as const;

export function ruleById(id: string, rules: DocumentRule[] = documentRules) {
  const rule = rules.find((r) => r.id === id);
  if (!rule) throw new Error(`Unknown document rule ${id}`);
  return rule;
}

export function paperRule(
  program: DocProgramId,
  paper: PaperKind,
  benefit: BenefitProgram | null,
  rules: DocumentRule[] = documentRules,
): PaperRule {
  const found = rules.find(
    (r): r is PaperRule =>
      r.role === "paper" &&
      r.program === program &&
      r.paper === paper &&
      (paper !== "benefit_letter" || (!!benefit && !!r.benefits?.includes(benefit))),
  );
  if (!found) throw new Error(`No ${program} rule for ${paper}${benefit ? ` (${benefit})` : ""}`);
  return found;
}
