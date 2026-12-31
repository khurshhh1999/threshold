import type { PayFrequency } from "../extraction";
import type {
  Cents,
  IsoDate,
  Member,
  Packet,
  Paper,
  PersonAction,
  PrintedBenefitLetter,
  PrintedEmploymentVerification,
  PrintedPayStub,
  PrintedW2,
  QueueStatus,
  ReadFields,
  ReadValue,
  Reading,
} from "./types";

/**
 * Forty seeded households with sample papers. Names and sizes are the seeded
 * ones; employers, addresses and amounts are made up. Every amount was worked
 * out by hand and fixed here as a literal.
 *
 * Expected answers are transcribed from the brief's tables, never computed by
 * the checker. Answers read LIHEAP / Efficiency / Solar / Lead with
 * U Usable, M More needed, N Not usable, A Ask a person, X Missing.
 */

type Letter = "U" | "M" | "N" | "A" | "X";
export type ExpectedAnswers = `${Letter}/${Letter}/${Letter}/${Letter}`;

export type Expected = {
  answers: ExpectedAnswers;
  queue: QueueStatus;
  /** Whether income can be confirmed from these papers. */
  confirm: boolean;
  /** Gross pay in LIHEAP's 30-day window, in cents. */
  liheapWindow?: Cents;
  /** Solar's own yearly figure, in whole dollars. */
  solarYearly?: number;
  /** Threshold's working estimate, in whole dollars. */
  annual?: number;
};

export type DocumentCase = Packet & {
  /** Short id as the brief writes it, for example "0027". */
  ref: string;
  name: string;
  story: string;
  /** One of the eight households shown to people first. */
  main: boolean;
  expected: Expected;
  /** What a caseworker does, and the answers afterwards. */
  after?: { actions: PersonAction[]; expected: Expected };
};

// ---------------------------------------------------------------------------
// Builders. They only shape the literals below; they decide nothing.

type Deductions = [label: string, amount: Cents][];

type StubSpec = {
  employer: string;
  payDate: IsoDate;
  frequencyText: string;
  gross: Cents | null;
  deductions: Deductions | null;
  net: Cents | null;
  member?: string;
  job?: string;
  period?: { start: IsoDate; end: IsoDate };
  page?: { number: number; of: number };
  notShown?: PrintedPayStub["notShown"];
  name?: string;
  address?: string;
  note?: string;
  /** Replaces parts of the stored reading: a planted mistake. */
  misread?: Partial<ReadFields>;
};

const plainFrequency: Record<string, PayFrequency> = {
  Weekly: "weekly",
  Biweekly: "biweekly",
  "Bi-weekly": "biweekly",
  "Every two weeks": "biweekly",
  "Semi-monthly": "semimonthly",
  Monthly: "monthly",
};

const addDays = (date: IsoDate, days: number) =>
  new Date(Date.parse(`${date}T00:00:00Z`) + days * 86_400_000).toISOString().slice(0, 10);

/** Pay periods end five days before payday. Only used to print the period. */
function periodFor(payDate: IsoDate, frequencyText: string) {
  const length = plainFrequency[frequencyText] === "weekly" ? 7 : 14;
  const end = addDays(payDate, -6);
  return { start: addDays(end, -(length - 1)), end };
}

type Draft = { paper: Paper; misread?: Partial<ReadFields> };

const employeeId = (ref: string, n: number) => `EMP-${ref}${n}`;

function stubs(ref: string, spec: Omit<StubSpec, "payDate"> & { payDates: IsoDate[] }): Draft[] {
  return spec.payDates.map((payDate) => stub(ref, { ...spec, payDate }));
}

function stub(ref: string, spec: StubSpec): Draft {
  const member = spec.member ?? "m1";
  const job = spec.job ?? "a";
  const printed: PrintedPayStub = {
    employer: spec.employer,
    employeeId: employeeId(ref, member === "m1" ? 1 : 2),
    name: spec.name ?? "",
    address: spec.address ?? "",
    payDate: spec.payDate,
    period: spec.period ?? periodFor(spec.payDate, spec.frequencyText),
    frequencyText: spec.frequencyText,
    gross: spec.gross,
    deductions: spec.deductions?.map(([label, amount]) => ({ label, amount })) ?? null,
    net: spec.net,
    page: spec.page ?? { number: 1, of: 1 },
    ...(spec.notShown && { notShown: spec.notShown }),
    ...(spec.note && { note: spec.note }),
  };
  return {
    paper: {
      id: `${ref}-${member}-${job}-stub-${spec.payDate}`,
      householdId: `HH-${ref}`,
      memberId: member,
      jobId: job,
      kind: "pay_stub",
      printed,
    },
    misread: spec.misread,
  };
}

function w2(
  ref: string,
  spec: Omit<PrintedW2, "name" | "address" | "ssn" | "employerId"> & { last4: string },
): Draft {
  const { last4, ...rest } = spec;
  return {
    paper: {
      id: `${ref}-m1-a-w2-${spec.taxYear}`,
      householdId: `HH-${ref}`,
      memberId: "m1",
      jobId: "a",
      kind: "w2",
      printed: { ...rest, name: "", address: "", ssn: `XXX-XX-${last4}`, employerId: `XX-XXX${last4}` },
    },
  };
}

function letter(ref: string, spec: Omit<PrintedBenefitLetter, "name" | "address">): Draft {
  return {
    paper: {
      id: `${ref}-m1-letter-${spec.benefit.toLowerCase()}`,
      householdId: `HH-${ref}`,
      memberId: "m1",
      kind: "benefit_letter",
      printed: { ...spec, name: "", address: "" },
    },
  };
}

function form(ref: string, spec: Omit<PrintedEmploymentVerification, "name" | "address" | "page">): Draft {
  return {
    paper: {
      id: `${ref}-m1-a-employment-form`,
      householdId: `HH-${ref}`,
      memberId: "m1",
      jobId: "a",
      kind: "employment_verification",
      printed: { ...spec, name: "", address: "", page: { number: 1, of: 2 } },
    },
  };
}

const sure = <T>(value: T, evidence: string) => ({ value, evidence, confidence: 0.97 });

/** A faithful stored reading of a printed paper. */
function transcribe(paper: Paper): ReadFields {
  const p = paper.printed;
  const common: ReadFields = {
    name: sure(p.name, p.name),
    address: sure(p.address, p.address),
    ...(p.note && { note: sure(p.note, p.note) }),
  };
  switch (paper.kind) {
    case "pay_stub": {
      const s = paper.printed;
      const hidden = (field: "gross" | "deductions" | "net", label: string): ReadValue<Cents> => ({
        value: null,
        evidence: s.notShown?.[field] === "cut_off" ? `${label}: cut off` : `${label}: on a later page`,
        confidence: 0,
        issue: s.notShown?.[field] ?? "unreadable",
      });
      const deductionTotal = s.deductions?.reduce((sum, d) => sum + d.amount, 0) ?? null;
      const frequency = plainFrequency[s.frequencyText];
      return {
        ...common,
        employer: sure(s.employer, s.employer),
        payDate: sure(s.payDate, `Pay date ${s.payDate}`),
        period: sure(s.period, `Pay period ${s.period.start} to ${s.period.end}`),
        frequency: frequency
          ? sure(frequency, `Pay frequency: ${s.frequencyText}`)
          : { value: null, evidence: `Pay frequency: ${s.frequencyText}`, confidence: 0.4 },
        gross:
          s.gross === null ? hidden("gross", "Gross pay") : sure(s.gross, `Gross pay ${dollars(s.gross)}`),
        deductions:
          deductionTotal === null
            ? hidden("deductions", "Total deductions")
            : sure(deductionTotal, `Total deductions ${dollars(deductionTotal)}`),
        net: s.net === null ? hidden("net", "Net pay") : sure(s.net, `Net pay ${dollars(s.net)}`),
        page: sure(s.page, `Page ${s.page.number} of ${s.page.of}`),
      };
    }
    case "w2":
      return {
        ...common,
        employer: sure(paper.printed.employer, paper.printed.employer),
        taxYear: sure(paper.printed.taxYear, `Tax year ${paper.printed.taxYear}`),
        gross: sure(paper.printed.wages, `Wages, tips, other compensation ${dollars(paper.printed.wages)}`),
      };
    case "benefit_letter": {
      const l = paper.printed;
      return {
        ...common,
        benefitProgram: sure(l.benefit, l.issuer),
        letterDate: sure(l.letterDate, `Letter dated ${l.letterDate}`),
        ...(l.benefitYear && { benefitYear: sure(l.benefitYear, `Benefits for ${l.benefitYear}`) }),
        ...(l.frequencyText === "Monthly" && {
          monthlyAmount: sure(l.amount, `${l.amountLabel} ${dollars(l.amount)}`),
          frequency: sure<PayFrequency>("monthly", "Paid monthly"),
        }),
      };
    }
    case "employment_verification":
      return {
        ...common,
        employer: sure(paper.printed.employer, paper.printed.employer),
        page: sure(paper.printed.page, `Page ${paper.printed.page.number} of ${paper.printed.page.of}`),
      };
  }
}

const dollars = (cents: Cents) =>
  "$" + (cents / 100).toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 });

type CaseSpec = Omit<
  DocumentCase,
  "householdId" | "members" | "papers" | "readings" | "recordAddress" | "main"
> & {
  main?: boolean;
  address: string;
  /** Second earner, when there is one. Same surname as the record holder. */
  partner?: string;
  papers?: Draft[];
};

function household(spec: CaseSpec): DocumentCase {
  const { address, partner, papers: drafts = [], ...rest } = spec;
  const members: Member[] = [{ id: "m1", name: spec.name }];
  if (partner) members.push({ id: "m2", name: partner });
  const papers = drafts.map(({ paper }) => {
    // Papers carry the member's name and address unless the spec printed others.
    const member = members.find((m) => m.id === paper.memberId)!;
    const printed = { ...paper.printed };
    if (!printed.name) printed.name = member.name;
    if (!printed.address) printed.address = address;
    return { ...paper, printed } as Paper;
  });
  const readings: Reading[] = drafts.map(({ misread }, i) => ({
    paperId: papers[i].id,
    source: misread ? "stored_with_planted_mistake" : "stored",
    fields: { ...transcribe(papers[i]), ...misread },
  }));
  return {
    ...rest,
    main: spec.main ?? false,
    householdId: `HH-${spec.ref}`,
    members,
    recordAddress: address,
    papers,
    readings,
  };
}

// Paydays used across many households.
const twoBiweekly = ["2026-11-27", "2026-12-11"];
const fourBiweekly = ["2026-10-30", "2026-11-13", "2026-11-27", "2026-12-11"];
const fourWeekly = ["2026-11-20", "2026-11-27", "2026-12-04", "2026-12-11"];
const august = ["2026-08-14", "2026-08-28"];
const october = ["2026-10-16", "2026-10-30"];

const ready = (answers: ExpectedAnswers, extra: Partial<Expected> = {}): Expected => ({
  answers,
  queue: "Ready to confirm",
  confirm: true,
  ...extra,
});
const request = (answers: ExpectedAnswers): Expected => ({
  answers,
  queue: "Request needed",
  confirm: false,
});
const person = (answers: ExpectedAnswers): Expected => ({ answers, queue: "Needs a person", confirm: false });

// 0027's stub, reused by 0069.
const cleanStub = {
  frequencyText: "Biweekly",
  gross: 184000,
  deductions: [
    ["Federal income tax", 17110],
    ["Social Security", 11408],
    ["Medicare", 2668],
    ["DC income tax", 11554],
  ] as Deductions,
  net: 141260,
};

// ---------------------------------------------------------------------------
// Eight to show people

const main: DocumentCase[] = [
  household({
    ref: "0027",
    name: "Alex Parker",
    story: "Clean",
    main: true,
    address: "1418 Quillwort Lane SE, Washington, DC 20020",
    papers: stubs("0027", { employer: "Larkspur Linen Service", payDates: twoBiweekly, ...cleanStub }),
    expected: ready("U/U/U/M", { liheapWindow: 368000, solarYearly: 47840, annual: 47840 }),
  }),
  household({
    ref: "0058",
    name: "Sam Price",
    story: "Old papers",
    main: true,
    address: "2907 Fernhollow Road SE, Washington, DC 20020",
    papers: [
      w2("0058", {
        employer: "Quillfeather Bakery",
        taxYear: 2025,
        wages: 4192500,
        federalTax: 342000,
        last4: "3318",
      }),
      stub("0058", {
        employer: "Quillfeather Bakery",
        payDate: "2026-08-28",
        frequencyText: "Biweekly",
        gross: 161250,
        deductions: [
          ["Federal income tax", 13706],
          ["Social Security", 9998],
          ["Medicare", 2338],
          ["DC income tax", 7256],
        ],
        net: 127952,
      }),
    ],
    expected: request("A/A/A/M"),
  }),
  household({
    ref: "0073",
    name: "Cameron Reed",
    story: "Frequency trap",
    main: true,
    address: "615 Thimbleberry Court SE, Washington, DC 20003",
    papers: [
      { payDate: "2026-11-30", period: { start: "2026-11-16", end: "2026-11-30" } },
      { payDate: "2026-12-15", period: { start: "2026-12-01", end: "2026-12-15" } },
    ].map((dates) =>
      stub("0073", {
        employer: "Copperleaf Logistics",
        ...dates,
        frequencyText: "Bi-monthly",
        gross: 200000,
        deductions: [
          ["Federal income tax", 17000],
          ["Social Security", 12400],
          ["Medicare", 2900],
          ["DC income tax", 9000],
        ],
        net: 158700,
        // The stored reading takes "bi-monthly" as every two weeks.
        misread: {
          frequency: { value: "biweekly", evidence: "Pay frequency: Bi-monthly", confidence: 0.62 },
        },
      }),
    ),
    expected: person("A/U/A/M"),
    after: {
      actions: [{ kind: "confirm_frequency", memberId: "m1", jobId: "a", frequency: "semimonthly" }],
      expected: ready("U/U/U/M", { liheapWindow: 400000, solarYearly: 48000, annual: 48000 }),
    },
  }),
  household({
    ref: "0069",
    name: "Avery Brooks",
    story: "Net read as gross",
    main: true,
    address: "3520 Marlowick Avenue NW, Washington, DC 20010",
    papers: [
      stub("0069", { employer: "Bramblewood Home Care", payDate: "2026-11-27", ...cleanStub }),
      stub("0069", {
        employer: "Bramblewood Home Care",
        payDate: "2026-12-11",
        ...cleanStub,
        // The stored reading took the net pay line as gross.
        misread: { gross: { value: 141260, evidence: "Net pay $1,412.60", confidence: 0.71 } },
      }),
    ],
    expected: person("A/A/A/A"),
    after: {
      actions: [
        { kind: "correct_value", paperId: "0069-m1-a-stub-2026-12-11", field: "gross", value: 184000 },
      ],
      expected: ready("U/U/U/M", { liheapWindow: 368000, solarYearly: 47840, annual: 47840 }),
    },
  }),
  household({
    ref: "0107",
    name: "Quinn Parker",
    story: "Two jobs, bad photo",
    main: true,
    address: "5702 Pennywhistle Avenue NW, Washington, DC 20011",
    papers: [
      ...stubs("0107", {
        employer: "Thistledown Grocers",
        payDates: twoBiweekly,
        frequencyText: "Bi-weekly",
        gross: 146500,
        deductions: [
          ["Federal income tax", 10255],
          ["Social Security", 9083],
          ["Medicare", 2124],
          ["DC income tax", 5860],
          ["Health plan", 6450],
        ],
        net: 112728,
      }),
      stub("0107", {
        employer: "Marrowbone Print Shop",
        job: "b",
        payDate: "2026-12-11",
        frequencyText: "Every two weeks",
        gross: null,
        deductions: null,
        net: 64218,
        page: { number: 1, of: 2 },
        notShown: { gross: "cut_off", deductions: "on_a_later_page" },
      }),
    ],
    expected: request("M/M/M/M"),
  }),
  household({
    ref: "0219",
    name: "Morgan Kim",
    story: "Name differs",
    main: true,
    address: "1124 Larkmoor Street NW, Washington, DC 20001",
    papers: stubs("0219", {
      employer: "Fennimore Dental Group",
      payDates: twoBiweekly,
      frequencyText: "Biweekly",
      gross: 231000,
      deductions: [
        ["Federal income tax", 21945],
        ["Social Security", 14322],
        ["Medicare", 3350],
        ["DC income tax", 11550],
        ["Retirement 4%", 9240],
      ],
      net: 170593,
      name: "Morgan Kim-Holt",
      address: "731 Wren Street NE, Washington, DC 20002",
    }),
    expected: person("A/A/A/A"),
    after: {
      actions: [
        {
          kind: "accept_name",
          memberId: "m1",
          nameOnPaper: "Morgan Kim-Holt",
          reason: "Same person, name has changed",
        },
      ],
      expected: ready("U/U/U/M", { liheapWindow: 462000, solarYearly: 60060, annual: 60060 }),
    },
  }),
  household({
    ref: "0167",
    name: "Jamie Hayes",
    story: "SNAP letter only",
    main: true,
    address: "1310 Candlewick Row SE, Washington, DC 20003",
    papers: [
      letter("0167", {
        issuer: "District Benefits Office (sample)",
        benefit: "SNAP",
        letterDate: "2026-11-03",
        caseRef: "SNAP-0167-22",
        amountLabel: "Monthly SNAP benefit",
        amount: 29200,
        frequencyText: "Monthly",
      }),
    ],
    expected: request("M/U/U/X"),
  }),
  household({
    ref: "0081",
    name: "Cameron Kim",
    story: "Nothing given",
    main: true,
    address: "6017 Brambledown Street NW, Washington, DC 20011",
    expected: request("X/X/X/X"),
  }),
];

// ---------------------------------------------------------------------------
// Thirty-two more

const fourStubPapers = (
  ref: string,
  employer: string,
  gross: Cents,
  deductions: Deductions,
  net: Cents,
  job: string,
) => [
  ...stubs(ref, { employer, payDates: fourBiweekly, frequencyText: "Biweekly", gross, deductions, net }),
  form(ref, {
    employer,
    jobTitle: job,
    startDate: "2023-04-03",
    frequencyText: "Every two weeks",
    hoursPerWeek: 40,
    signedDate: "2026-12-09",
  }),
];

const weeklyPapers = (
  ref: string,
  employer: string,
  gross: Cents,
  deductions: Deductions,
  net: Cents,
  job: string,
) => [
  ...stubs(ref, { employer, payDates: fourWeekly, frequencyText: "Weekly", gross, deductions, net }),
  form(ref, {
    employer,
    jobTitle: job,
    startDate: "2024-09-16",
    frequencyText: "Weekly",
    hoursPerWeek: 32,
    signedDate: "2026-12-10",
  }),
];

const w2Papers = (
  ref: string,
  earlier: { employer: string; wages: Cents; federalTax: Cents },
  latest: { employer: string; wages: Cents; federalTax: Cents },
  last4: string,
  job: string,
) => [
  w2(ref, { ...earlier, taxYear: 2024, last4 }),
  w2(ref, { ...latest, taxYear: 2025, last4 }),
  form(ref, {
    employer: latest.employer,
    jobTitle: job,
    startDate: "2021-06-14",
    frequencyText: "Biweekly",
    hoursPerWeek: 40,
    signedDate: "2026-12-08",
  }),
];

const socialSecurity = (ref: string, letterDate: IsoDate, amount: Cents, last4: string, caseRef: string) => [
  letter(ref, {
    issuer: "Retirement Benefits Office (sample)",
    benefit: "SOCIAL_SECURITY",
    letterDate,
    caseRef,
    amountLabel: "Gross monthly benefit",
    amount,
    frequencyText: "Monthly",
    benefitYear: 2026,
    ssn: `XXX-XX-${last4}`,
  }),
];

const snapLetter = (ref: string, letterDate: IsoDate, amount: Cents) =>
  letter(ref, {
    issuer: "District Benefits Office (sample)",
    benefit: "SNAP",
    letterDate,
    caseRef: `SNAP-${ref}-11`,
    amountLabel: "Monthly SNAP benefit",
    amount,
    frequencyText: "Monthly",
  });

const liheapLetter = (ref: string, amount: Cents) =>
  letter(ref, {
    issuer: "Energy Assistance Office (sample)",
    benefit: "LIHEAP",
    letterDate: "2026-02-10",
    caseRef: `EA-${ref}-26`,
    amountLabel: "One-time energy credit",
    amount,
    frequencyText: "One time",
  });

const more: DocumentCase[] = [
  // Two biweekly stubs paid 27 Nov and 11 Dec.
  household({
    ref: "0030",
    name: "Riley Reed",
    story: "Two biweekly stubs",
    address: "4410 Tansyfield Avenue NW, Washington, DC 20011",
    papers: stubs("0030", {
      employer: "Harrowgate Hardware",
      payDates: twoBiweekly,
      frequencyText: "Biweekly",
      gross: 200885,
      deductions: [
        ["Federal income tax", 14062],
        ["Social Security", 12455],
        ["Medicare", 2913],
        ["DC income tax", 8035],
        ["Health plan", 6450],
      ],
      net: 156970,
    }),
    expected: ready("U/U/U/M"),
  }),
  household({
    ref: "0064",
    name: "Riley Brooks",
    story: "Two biweekly stubs",
    address: "925 Pebblewren Street NW, Washington, DC 20001",
    papers: stubs("0064", {
      employer: "Saltmarsh Cafe",
      payDates: twoBiweekly,
      frequencyText: "Every two weeks",
      gross: 218385,
      deductions: [
        ["Federal income tax", 20747],
        ["Social Security", 13540],
        ["Medicare", 3167],
        ["DC income tax", 10919],
        ["Retirement 4%", 8735],
      ],
      net: 161277,
    }),
    expected: ready("U/U/U/M"),
  }),
  household({
    ref: "0128",
    name: "Jamie Diaz",
    story: "Two biweekly stubs, income far above every limit",
    address: "1550 Cloverhythe Avenue NW, Washington, DC 20001",
    papers: stubs("0128", {
      employer: "Sterling Vale Consulting",
      payDates: twoBiweekly,
      frequencyText: "Biweekly",
      gross: 1018423,
      deductions: [
        ["Federal income tax", 183316],
        ["Social Security", 63142],
        ["Medicare", 14767],
        ["DC income tax", 71290],
        ["Dental plan", 1825],
      ],
      net: 684083,
    }),
    expected: ready("U/U/U/M"),
  }),

  // Four biweekly stubs and the Employment Verification Form.
  household({
    ref: "0032",
    name: "Drew Hayes",
    story: "Four biweekly stubs and the form",
    address: "2215 Mossgate Avenue SE, Washington, DC 20020",
    papers: fourStubPapers(
      "0032",
      "Kestrel Auto Repair",
      207385,
      [
        ["Federal income tax", 17628],
        ["Social Security", 12858],
        ["Medicare", 3007],
        ["DC income tax", 9332],
      ],
      164560,
      "Mechanic",
    ),
    expected: ready("U/U/U/U"),
  }),
  household({
    ref: "0106",
    name: "Avery Diaz",
    story: "Four biweekly stubs and the form",
    address: "4120 Bramblecote Street SW, Washington, DC 20032",
    papers: fourStubPapers(
      "0106",
      "Glenmoor Senior Living",
      186038,
      [
        ["Federal income tax", 13023],
        ["Social Security", 11534],
        ["Medicare", 2698],
        ["DC income tax", 7442],
        ["Health plan", 6450],
      ],
      144891,
      "Care aide",
    ),
    expected: ready("U/U/U/U"),
  }),
  household({
    ref: "0142",
    name: "Casey Morgan",
    story: "Four biweekly stubs and the form",
    address: "6230 Saltmeadow Road NW, Washington, DC 20011",
    papers: fourStubPapers(
      "0142",
      "Tamarack Charter School",
      130808,
      [
        ["Federal income tax", 12427],
        ["Social Security", 8110],
        ["Medicare", 1897],
        ["DC income tax", 6540],
        ["Retirement 4%", 5232],
      ],
      96602,
      "Classroom aide",
    ),
    expected: ready("U/U/U/U"),
  }),
  household({
    ref: "0160",
    name: "Jordan Price",
    story: "Four biweekly stubs and the form",
    address: "1720 Hollyfinch Street NW, Washington, DC 20009",
    papers: fourStubPapers(
      "0160",
      "Ploverfield Cleaning Co.",
      199115,
      [
        ["Federal income tax", 11947],
        ["Social Security", 12345],
        ["Medicare", 2887],
        ["DC income tax", 6969],
        ["Dental plan", 1825],
      ],
      163142,
      "Crew lead",
    ),
    expected: ready("U/U/U/U"),
  }),

  // Four weekly stubs and the form.
  household({
    ref: "0033",
    name: "Quinn Hayes",
    story: "Four weekly stubs and the form",
    address: "3302 Quailbrook Road SE, Washington, DC 20020",
    papers: weeklyPapers(
      "0033",
      "Wrenfield Market",
      70000,
      [
        ["Federal income tax", 5950],
        ["Social Security", 4340],
        ["Medicare", 1015],
        ["DC income tax", 3150],
      ],
      55545,
      "Cashier",
    ),
    expected: ready("U/U/A/U"),
  }),
  household({
    ref: "0088",
    name: "Cameron Cole",
    story: "Four weekly stubs and the form",
    address: "408 Larkspindle Avenue SE, Washington, DC 20003",
    papers: weeklyPapers(
      "0088",
      "Driftwood Couriers",
      123346,
      [
        ["Federal income tax", 8634],
        ["Social Security", 7647],
        ["Medicare", 1789],
        ["DC income tax", 4934],
        ["Health plan", 6450],
      ],
      93892,
      "Driver",
    ),
    expected: ready("U/U/A/U"),
  }),
  household({
    ref: "0195",
    name: "Casey Price",
    story: "Four weekly stubs and the form",
    address: "1438 Fennelworth Road NW, Washington, DC 20010",
    papers: weeklyPapers(
      "0195",
      "Hollowbrook Fitness",
      81250,
      [
        ["Federal income tax", 4875],
        ["Social Security", 5038],
        ["Medicare", 1178],
        ["DC income tax", 2844],
        ["Dental plan", 1825],
      ],
      65490,
      "Front desk",
    ),
    expected: ready("U/U/A/U"),
  }),

  // 2024 and 2025 W-2s from the same employer, and the form.
  household({
    ref: "0024",
    name: "Casey Kim",
    story: "Two W-2s, same employer, and the form",
    address: "4825 Copperleaf Road SE, Washington, DC 20019",
    papers: w2Papers(
      "0024",
      { employer: "Ashgrove Transit Co.", wages: 6641000, federalTax: 581000 },
      { employer: "Ashgrove Transit Co.", wages: 6875000, federalTax: 602000 },
      "7742",
      "Dispatcher",
    ),
    expected: request("A/N/A/U"),
  }),
  household({
    ref: "0057",
    name: "Alex Morgan",
    story: "Two W-2s, same employer, and the form",
    address: "4300 Wrenhollow Street SE, Washington, DC 20032",
    papers: w2Papers(
      "0057",
      { employer: "Corvid Data Systems", wages: 12630000, federalTax: 1894000 },
      { employer: "Corvid Data Systems", wages: 13009000, federalTax: 1951000 },
      "1186",
      "Analyst",
    ),
    expected: request("A/N/A/U"),
  }),
  household({
    ref: "0096",
    name: "Sam Brooks",
    story: "Two W-2s, same employer, and the form",
    address: "212 Marigrove Street SE, Washington, DC 20003",
    papers: w2Papers(
      "0096",
      { employer: "Bellwether Builders", wages: 8895000, federalTax: 1023000 },
      { employer: "Bellwether Builders", wages: 9170000, federalTax: 1055000 },
      "5093",
      "Site supervisor",
    ),
    expected: request("A/N/A/U"),
  }),

  // 2024 and 2025 W-2s from different employers, and the form.
  household({
    ref: "0119",
    name: "Casey Parker",
    story: "Two W-2s, different employers, and the form",
    address: "820 Thistledown Avenue SE, Washington, DC 20003",
    papers: w2Papers(
      "0119",
      { employer: "Fernhill Garden Center", wages: 4312000, federalTax: 345000 },
      { employer: "Oriel Pharmacy", wages: 4586000, federalTax: 367000 },
      "6427",
      "Pharmacy technician",
    ),
    expected: request("A/N/A/N"),
  }),
  household({
    ref: "0138",
    name: "Cameron Cole",
    story: "Two W-2s, different employers, and the form",
    address: "2610 Juniperwell Road SE, Washington, DC 20020",
    papers: w2Papers(
      "0138",
      { employer: "Lanternfish Seafood", wages: 5890000, federalTax: 530000 },
      { employer: "Cobalt Street Security", wages: 6344000, federalTax: 571000 },
      "2950",
      "Security officer",
    ),
    expected: request("A/N/A/N"),
  }),

  // Two biweekly stubs paid 14 and 28 Aug (123 and 109 days).
  household({
    ref: "0066",
    name: "Quinn Rivera",
    story: "Two biweekly stubs from August",
    address: "5409 Hazelmoth Avenue NW, Washington, DC 20011",
    papers: stubs("0066", {
      employer: "Juniper Row Laundry",
      payDates: august,
      frequencyText: "Biweekly",
      gross: 173423,
      deductions: [
        ["Federal income tax", 16475],
        ["Social Security", 10752],
        ["Medicare", 2515],
        ["DC income tax", 8671],
        ["Retirement 4%", 6937],
      ],
      net: 128073,
    }),
    expected: request("N/A/A/M"),
  }),
  household({
    ref: "0137",
    name: "Drew Price",
    story: "Two biweekly stubs from August",
    address: "1301 Primrosely Avenue NE, Washington, DC 20003",
    papers: stubs("0137", {
      employer: "Quarry Lane Movers",
      payDates: august,
      frequencyText: "Every two weeks",
      gross: 205538,
      deductions: [
        ["Federal income tax", 12332],
        ["Social Security", 12743],
        ["Medicare", 2980],
        ["DC income tax", 7194],
        ["Dental plan", 1825],
      ],
      net: 168464,
    }),
    expected: request("N/A/A/M"),
  }),

  // Two biweekly stubs paid 16 and 30 Oct (60 and 46 days).
  household({
    ref: "0042",
    name: "Alex Hayes",
    story: "Two biweekly stubs from October",
    address: "1005 Foxglade Street NE, Washington, DC 20001",
    papers: stubs("0042", {
      employer: "Ironwood Electrical",
      payDates: october,
      frequencyText: "Biweekly",
      gross: 285731,
      deductions: [
        ["Federal income tax", 24287],
        ["Social Security", 17715],
        ["Medicare", 4143],
        ["DC income tax", 12858],
      ],
      net: 226728,
    }),
    expected: request("M/A/A/M"),
  }),
  household({
    ref: "0154",
    name: "Quinn Reed",
    story: "Two biweekly stubs from October",
    address: "2121 Nettlecombe Street NW, Washington, DC 20009",
    papers: stubs("0154", {
      employer: "Silverbell Bakery",
      payDates: october,
      frequencyText: "Bi-weekly",
      gross: 245154,
      deductions: [
        ["Federal income tax", 17161],
        ["Social Security", 15200],
        ["Medicare", 3555],
        ["DC income tax", 9806],
        ["Health plan", 6450],
      ],
      net: 192982,
    }),
    expected: request("M/A/A/M"),
  }),

  // 2026 Social Security award letter, no deductions shown.
  household({
    ref: "0125",
    name: "Quinn Reed",
    story: "2026 Social Security letter",
    address: "1611 Applethorn Road NE, Washington, DC 20002",
    papers: socialSecurity("0125", "2026-11-06", 140167, "4821", "RB-0125-2026"),
    expected: ready("U/A/U/U"),
  }),
  household({
    ref: "0158",
    name: "Cameron Bennett",
    story: "2026 Social Security letter",
    address: "5115 Sorrelbank Street NW, Washington, DC 20011",
    papers: socialSecurity("0158", "2026-11-12", 94667, "0937", "RB-0158-2026"),
    expected: ready("U/A/U/U"),
  }),
  household({
    ref: "0163",
    name: "Avery Turner",
    story: "2026 Social Security letter",
    address: "1840 Dovetail Hollow Street NW, Washington, DC 20009",
    papers: socialSecurity("0163", "2026-11-18", 128400, "6610", "RB-0163-2026"),
    expected: ready("U/A/U/U"),
  }),

  // SNAP letter only.
  household({
    ref: "0008",
    name: "Jordan Morgan",
    story: "SNAP letter only",
    address: "731 Willowfern Street SE, Washington, DC 20003",
    papers: [snapLetter("0008", "2026-09-22", 74000)],
    expected: request("M/U/U/X"),
  }),
  household({
    ref: "0010",
    name: "Alex Turner",
    story: "SNAP letter only",
    address: "3620 Plumbriar Street NE, Washington, DC 20019",
    papers: [snapLetter("0010", "2026-10-14", 61100)],
    expected: request("M/U/U/X"),
  }),

  // SNAP letter and two biweekly stubs.
  household({
    ref: "0126",
    name: "Quinn Brooks",
    story: "SNAP letter and two biweekly stubs",
    address: "1508 Sedgewick Hollow Street SE, Washington, DC 20003",
    papers: [
      snapLetter("0126", "2026-08-05", 40500),
      ...stubs("0126", {
        employer: "Riverbend Pharmacy",
        payDates: twoBiweekly,
        frequencyText: "Biweekly",
        gross: 121500,
        deductions: [
          ["Federal income tax", 10328],
          ["Social Security", 7533],
          ["Medicare", 1762],
          ["DC income tax", 5468],
        ],
        net: 96409,
      }),
    ],
    expected: ready("U/U/U/M"),
  }),

  // LIHEAP letter dated 10 Feb 2026 only.
  household({
    ref: "0044",
    name: "Taylor Price",
    story: "LIHEAP letter only",
    address: "1745 Barleymoon Road NW, Washington, DC 20009",
    papers: [liheapLetter("0044", 65000)],
    expected: request("X/U/U/X"),
  }),
  household({
    ref: "0225",
    name: "Casey Reed",
    story: "LIHEAP letter only",
    address: "4901 Cricketfield Avenue NW, Washington, DC 20011",
    papers: [liheapLetter("0225", 48000)],
    expected: request("X/U/U/X"),
  }),

  // Nothing given.
  household({
    ref: "0108",
    name: "Drew Diaz",
    story: "Nothing given",
    address: "1429 Honeyrill Street NW, Washington, DC 20009",
    expected: request("X/X/X/X"),
  }),

  // Two earners, two biweekly stubs each. Income split about 60/40.
  household({
    ref: "0121",
    name: "Avery Morgan",
    partner: "Jesse Morgan",
    story: "Two earners",
    address: "3115 Oatgrass Place SE, Washington, DC 20019",
    papers: [
      ...stubs("0121", {
        employer: "Halcyon Transit Co.",
        payDates: twoBiweekly,
        frequencyText: "Biweekly",
        gross: 192623,
        deductions: [
          ["Federal income tax", 11557],
          ["Social Security", 11943],
          ["Medicare", 2793],
          ["DC income tax", 6742],
          ["Dental plan", 1825],
        ],
        net: 157763,
      }),
      ...stubs("0121", {
        member: "m2",
        employer: "Wexford Child Care",
        payDates: twoBiweekly,
        frequencyText: "Every two weeks",
        gross: 128415,
        deductions: [
          ["Federal income tax", 10915],
          ["Social Security", 7962],
          ["Medicare", 1862],
          ["DC income tax", 5779],
        ],
        net: 101897,
      }),
    ],
    expected: ready("U/U/U/M", { annual: 83470 }),
  }),
  household({
    ref: "0231",
    name: "Alex Cole",
    partner: "Robin Cole",
    story: "Two earners",
    address: "2412 Elderquill Road SE, Washington, DC 20020",
    papers: [
      ...stubs("0231", {
        employer: "Northlight Home Health",
        payDates: twoBiweekly,
        frequencyText: "Biweekly",
        gross: 168000,
        deductions: [
          ["Federal income tax", 11760],
          ["Social Security", 10416],
          ["Medicare", 2436],
          ["DC income tax", 6720],
          ["Health plan", 6450],
        ],
        net: 130218,
      }),
      ...stubs("0231", {
        member: "m2",
        employer: "Gablewood Library Services",
        payDates: twoBiweekly,
        frequencyText: "Biweekly",
        gross: 112000,
        deductions: [
          ["Federal income tax", 10640],
          ["Social Security", 6944],
          ["Medicare", 1624],
          ["DC income tax", 5600],
          ["Retirement 4%", 4480],
        ],
        net: 82712,
      }),
    ],
    expected: ready("U/U/U/M", { annual: 72800 }),
  }),

  // Good biweekly stubs that don't match the recorded income.
  household({
    ref: "0018",
    name: "Avery Kim",
    story: "Stubs don't match recorded income",
    address: "1230 Periwinkle Hollow Street NE, Washington, DC 20002",
    papers: stubs("0018", {
      employer: "Mossbank Veterinary Clinic",
      payDates: twoBiweekly,
      frequencyText: "Biweekly",
      gross: 200000,
      deductions: [
        ["Federal income tax", 19000],
        ["Social Security", 12400],
        ["Medicare", 2900],
        ["DC income tax", 10000],
        ["Retirement 4%", 8000],
      ],
      net: 147700,
    }),
    expected: ready("U/U/U/M", { annual: 52000 }),
  }),
  household({
    ref: "0130",
    name: "Sam Rivera",
    story: "Stubs don't match recorded income",
    address: "77 Snowberry Notch Street NW, Washington, DC 20001",
    papers: stubs("0130", {
      employer: "Tidewater Print Works",
      payDates: twoBiweekly,
      frequencyText: "Biweekly",
      gross: 160000,
      deductions: [
        ["Federal income tax", 9600],
        ["Social Security", 9920],
        ["Medicare", 2320],
        ["DC income tax", 5600],
        ["Dental plan", 1825],
      ],
      net: 130735,
    }),
    expected: ready("U/U/U/M", { annual: 41600 }),
  }),
];

export const documentCases: DocumentCase[] = [...main, ...more];

export function caseByRef(ref: string) {
  return documentCases.find((c) => c.ref === ref);
}
