import { z } from "zod";
import { listWords } from "./dates";
import { docPrograms } from "./rules";
import type { DocProgramId, HouseholdCheck, NeedItem, NeedPart } from "./types";

/**
 * Words for a request to a household. Pure, and shared by the server and the
 * browser.
 *
 * Code decides what is asked for (checkHousehold's stillNeeded). Claude may
 * only word it: one short opening line, and one piece of text per item id.
 * verifyWording then checks every piece against its item. When anything is
 * missing, added or unsure, the caller uses buildRequestTemplate instead.
 *
 * Employer names come from papers, so they are untrusted data. One that looks
 * like anything but a plain name is never printed; the request says "your job".
 */

export type RequestWording = { opening: string; items: { id: string; text: string }[] };

/** Shape Claude must return through the record_request_wording tool. */
export const requestWordingSchema = z.object({
  opening: z
    .string()
    .max(240)
    .describe("One short, friendly sentence to the household. No facts, names, dates or numbers."),
  items: z
    .array(
      z.object({
        id: z.string().max(80).describe("The item's id, exactly as given."),
        text: z.string().max(900).describe("Plain sentences asking for everything in this item."),
      }),
    )
    .max(20),
});

export type WordingCheck = { ok: true; wording: RequestWording } | { ok: false; reasons: string[] };

/** One bullet as the household sees it, with what a caseworker's screen needs beside it. */
export type RequestLine = {
  text: string;
  programs: DocProgramId[];
  /** Every program wanting this line is reference only (Lead). Show that to staff, not in the household's text. */
  referenceOnly: boolean;
};
export type DraftItem = { id: string; heading: string; lines: RequestLine[] };

export type RequestDraft = {
  text: string;
  itemIds: string[];
  signature: string;
  wording: RequestWording;
  /** The template's bullets per item, for a caseworker's view of the draft. */
  items: DraftItem[];
};

/** Facts about the packet the wording must respect. */
export type WordingContext = { noPapers?: boolean };

// ---------------------------------------------------------------------------
// Fixed words

const opening = "Hello. Thank you for the papers you have sent so far. To finish looking at your income, we need a few more things.";
/** For a household that has sent nothing yet: no thanks for papers that never came. */
const openingNoPapers = "Hello. To finish looking at your household's income, we need a few papers from you.";
const closing =
  "You can give copies of these papers to the person helping you. If something is hard to find, please tell them. We are here to help.";

/** Program names a household would recognise, never the internal ids. */
const plainProgram: Record<DocProgramId, string> = {
  "dc-liheap": "energy bill help",
  "dcseu-iq": "home energy upgrades",
  "dc-solar-for-all": "community solar",
  "dc-lead-reduction": "lead repairs",
};
const programOrder = Object.keys(plainProgram) as DocProgramId[];
const referenceOnly = (ids: DocProgramId[]) =>
  ids.length > 0 && ids.every((id) => docPrograms.find((p) => p.id === id)?.referenceOnly === true);
const inOrder = (ids: DocProgramId[]) => programOrder.filter((p) => ids.includes(p));
const forPrograms = (ids: DocProgramId[]) =>
  ids.length ? ` (for ${listWords(programOrder.filter((p) => ids.includes(p)).map((p) => plainProgram[p]))})` : "";

// ---------------------------------------------------------------------------
// Things a request must never say. Each is a reason to fall back to the template.

const forbidden: [reason: string, pattern: RegExp][] = [
  ["an em dash or exclamation mark", /[!—–]|--/],
  ["formatting or symbols", /[<>`*#[\]{}|~_\\$=+^]/],
  ["a link", /https?:|www\.|\b[a-z0-9-]+\.(com|org|gov|net|io|us|info|biz|co|me|app)\b/i],
  [
    "contact details",
    /@|\b(call|calls|calling|phone|telephone|e-?mail|fax|text (us|me)|website|web ?site|online|portal|visit|office|address|street|avenue|suite|room|hotline|contact)\b/i,
  ],
  [
    "a promise",
    /\b(will|won't|wont|shall|guarantee\w*|promis\w*|ensur\w*|definitely|certainly|surely|right away|immediately|soon|quickly|fast)\b|'ll\b/i,
  ],
  [
    "a claim about eligibility",
    /\b(eligib\w*|ineligib\w*|qualif\w*|approv\w*|accept\w*|den(y|ies|ied|ial)|reject\w*|entitle\w*|grant\w*|decision\w*|decide\w*|enroll\w*|discount\w*|credit\w*|savings?|save[ds]?|refund\w*|money|free|award(?!\s+letter)\w*|benefit amount)\b/i,
  ],
  [
    "a threat or deadline",
    /\b(deadline|due|late|lose|loses|losing|lost|close[ds]?|closing|cancel\w*|terminat\w*|penalt\w*|legal\w*|law|lawsuit|fraud\w*|police|report(ed|ing)? (you|to)|withdraw\w*|suspend\w*|shut ?off|disconnect\w*|evict\w*|fine[ds]?|consequence\w*|or else|fail\w*|warning|must|required|requirement|urgent\w*|final notice)\b/i,
  ],
  [
    "a time limit",
    /\b(today|tonight|tomorrow|yesterday|asap|within|next (week|month)|this (week|month)|days?|weeks?|hours?|minutes?)\b/i,
  ],
  ["text about instructions", /\b(ignore\w*|instruction\w*|prompt\w*|claude|anthropic|ai|chatbot|model|assistant|system)\b/i],
  ["an identity number", /\b(ssn|social security number|xxx)\b/i],
];

function forbiddenIn(text: string) {
  return forbidden.filter(([, pattern]) => pattern.test(text)).map(([reason]) => reason);
}

/** Thanks for papers, or talk of papers already sent, when nothing has been received. */
const thanksForPapers =
  /\b(sent|so far|already|received|provided|thanks? (you )?for (the |your )?(papers|documents|sending))\b/i;

// ---------------------------------------------------------------------------
// Who and which job an item is about, taken from the item's own words

const escapeRe = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
const squash = (s: string) => s.replace(/[‘’]/g, "'").replace(/[ \t]+/g, " ").trim();

/** A plain employer name, or null when it could carry anything else. */
export function safeEmployer(name: string | null | undefined): string | null {
  if (!name) return null;
  const s = squash(name);
  if (s.length < 2 || s.length > 60) return null;
  if (!/^[A-Za-z0-9&.,' ()-]+$/.test(s) || !/[A-Za-z]{2}/.test(s)) return null;
  if (forbiddenIn(s).length) return null;
  return s;
}

const firstName = (full: string) => {
  const first = squash(full).split(" ")[0] ?? "";
  return /^[A-Z][A-Za-z'-]{0,30}$/.test(first) && !forbiddenIn(first).length ? first : null;
};

type About = {
  item: NeedItem;
  /** The household member the request is addressed to. */
  you: boolean;
  employer: string | null;
  /** First name, only for another member when no employer names the item. */
  who: string | null;
  /** What the household is asked for, one entry per bullet. */
  asks: { text: string; programs: DocProgramId[] }[];
  /** The texts whose facts must all be said, and nothing beyond them. */
  need: string[];
  parts: string[];
  forms: string[];
};

const shortName = (id: DocProgramId) => docPrograms.find((p) => p.id === id)?.short ?? id;

/**
 * With no current stub, the checker's item text asks for stubs once for every
 * program ("the four most recent pay stubs in a row, the newest paid on or
 * after 16 Nov 2026"), sized for the strictest program. This finds that one
 * request and the parts that follow it, and checks the result rebuilds the
 * item's text exactly. Otherwise each part stays its own bullet.
 */
function combinedAsks(item: NeedItem, heading: string): About["asks"] | null {
  if (item.kind !== "pay_stubs" || !heading || !item.text.endsWith(".")) return null;
  const perPart = item.parts
    .map((p) => (p.programs.length ? `${p.text}, for ${listWords(p.programs.map(shortName))}` : p.text))
    .join("; ");
  if (item.text === `${heading}: ${perPart}.`) return null;
  const body = item.text.slice(heading.length + 2, -1);
  let rest = body;
  const after: NeedPart[] = [];
  for (let i = item.parts.length - 1; i > 0; i--) {
    const tail = `${after.length ? ", " : ", and "}${item.parts[i].text}`;
    if (!rest.endsWith(tail)) break;
    after.unshift(item.parts[i]);
    rest = rest.slice(0, -tail.length);
  }
  const stubs = item.parts.slice(0, item.parts.length - after.length);
  if (!rest || !stubs.length || !stubs.every((p) => /\bpay stubs?\b/.test(p.text))) return null;
  const asked = [rest, ...after.map((p) => p.text)];
  const rebuilt = asked.length > 1 ? `${asked.slice(0, -1).join(", ")}, and ${asked.at(-1)}` : asked[0];
  if (`${heading}: ${rebuilt}.` !== item.text) return null;
  return [
    { text: rest, programs: inOrder(stubs.flatMap((p) => p.programs)) },
    ...after.map((p) => ({ text: p.text, programs: p.programs })),
  ];
}

function about(item: NeedItem): About {
  const you = !item.memberId || item.memberId === "m1";
  const cut = item.text.indexOf(": ");
  const heading = cut > 0 ? item.text.slice(0, cut) : "";
  let employer: string | null = null;
  let person: string | null = null;
  if (item.kind === "pay_stubs" || item.kind === "pay_frequency") {
    if (/, job [A-Za-z0-9]+$/.test(heading)) person = heading.replace(/, job [A-Za-z0-9]+$/, "");
    else if (/'s employer$/.test(heading)) person = heading.replace(/'s employer$/, "");
    else employer = safeEmployer(heading);
  } else if (item.kind !== "income_or_zero") {
    person = heading.replace(/, Social Security$/, "");
  }
  const asks =
    combinedAsks(item, heading) ?? item.parts.map((p) => ({ text: p.text, programs: p.programs }));
  return {
    item,
    you,
    employer,
    who: !you && person ? firstName(person) : null,
    asks,
    need: item.kind === "income_or_zero" ? item.parts.map((p) => p.text) : asks.map((x) => x.text),
    parts: item.parts.map((p) => p.text),
    forms: (item.zeroIncomeForms ?? []).flatMap((f) => (f.form ? [f.form] : [])),
  };
}

/** Household requests exclude every reference-only program; staff keep the original items. */
export function householdItems(items: NeedItem[]): NeedItem[] {
  return items.flatMap((item) => {
    const real = (ids: DocProgramId[]) => ids.filter((id) => !docPrograms.find((p) => p.id === id)?.referenceOnly);
    const parts = item.parts.map((p) => ({ ...p, programs: real(p.programs) })).filter((p) => p.programs.length);
    if (!parts.length) return [];
    const programs = real(item.programs);
    const heading = item.text.slice(0, item.text.indexOf(": "));
    const combined = combinedAsks(item, heading);
    let text = item.text;
    if (combined && item.householdStubsWanted) {
      const tail = combined.slice(1).filter((p) => real(p.programs).length).map((p) => p.text);
      const asked = [item.householdStubsWanted, ...tail];
      text = `${heading}: ${asked.length > 1 ? `${asked.slice(0, -1).join(", ")}, and ${asked.at(-1)}` : asked[0]}.`;
    } else if (item.kind === "pay_stubs" || item.kind === "pay_frequency" || item.kind === "social_security" || item.kind === "benefit_letter") {
      text = `${heading}: ${parts.map((p) => `${p.text}, for ${listWords(p.programs.map(shortName))}`).join("; ")}.`;
    }
    return [{ ...item, text, programs, parts,
      ...(item.zeroIncomeForms && { zeroIncomeForms: item.zeroIncomeForms.filter((f) => real([f.program]).length) }) }];
  });
}

// ---------------------------------------------------------------------------
// Template

type TemplateItem = { heading: string; lines: RequestLine[]; trailer?: string };

function templateItem(a: About): TemplateItem {
  const { item } = a;
  const line = (text: string, programs: DocProgramId[], suffix = true): RequestLine => ({
    text: `${text}${suffix ? forPrograms(programs) : ""}`,
    programs: inOrder(programs),
    referenceOnly: referenceOnly(programs),
  });
  const lines = a.asks.map((x) => line(x.text, x.programs));
  const owner = a.you ? "your" : a.who ? `${a.who}'s` : "the";
  switch (item.kind) {
    case "pay_stubs":
    case "pay_frequency": {
      const job = a.employer
        ? `${a.you ? "your" : "the"} job at ${a.employer}`
        : `${a.you ? "your" : a.who ? `${a.who}'s` : "another"} ${item.jobId && item.jobId !== "a" ? "other " : ""}job`;
      return { heading: `From ${job}, please send:`, lines };
    }
    case "social_security":
      return { heading: `For ${owner} Social Security, please send:`, lines };
    case "benefit_letter":
      return { heading: `For ${owner} benefit letter, please send:`, lines };
    case "member_income": {
      const name = a.you ? "you" : (a.who ?? "this person");
      const has = a.you ? "have" : "has";
      return {
        heading: `For ${name}, please send:`,
        lines,
        trailer: `If ${name} ${has} no income, please tell the person helping you`,
      };
    }
    case "income_or_zero": {
      const heading = "Does anyone in your home have income right now?";
      const [yes] = item.parts;
      const forms = item.zeroIncomeForms ?? [];
      if (!yes || !/^If yes: /.test(yes.text) || !forms.length) return { heading, lines };
      return {
        heading,
        lines: [
          line(`If yes, please send ${yes.text.replace(/^If yes: /, "")}`, yes.programs),
          ...forms.map((f) =>
            line(
              `If no one has income, for ${plainProgram[f.program]}: ${
                f.form ?? "there is no form to send, so please tell the person helping you"
              }`,
              [f.program],
              false,
            ),
          ),
        ],
      };
    }
  }
}

const renderItem = (t: TemplateItem) =>
  [t.heading, ...t.lines.map((l) => `- ${l.text}`), ...(t.trailer ? [`- ${t.trailer}`] : [])].join("\n");

/** The whole request as one text: opening, one block per item in the checker's order, closing. */
export function composeRequest(items: NeedItem[], wording: RequestWording): string {
  if (!items.length) return "Thank you. There is nothing more to ask for right now.";
  items = householdItems(items);
  if (!items.length) return "";
  const byId = new Map(wording.items.map((w) => [w.id, w.text.trim()]));
  return [wording.opening.trim(), ...items.map((i) => byId.get(i.id) ?? ""), closing].join("\n\n");
}

/** A stable string for a list of items, so a browser can tell whether wording still matches its list. */
export function requestSignature(items: NeedItem[]): string {
  const canonical = JSON.stringify(
    items.map((i) => [
      i.id,
      i.kind,
      i.text,
      i.memberId ?? "",
      i.jobId ?? "",
      i.programs,
      i.parts.map((p) => [p.text, p.programs, p.dates ?? []]),
      (i.zeroIncomeForms ?? []).map((f) => [f.program, f.form, f.ruleId, f.referenceOnly]),
    ]),
  );
  // cyrb53: a small, stable 53-bit string hash. Not for security, only for matching.
  let h1 = 0xdeadbeef;
  let h2 = 0x41c6ce57;
  for (let i = 0; i < canonical.length; i++) {
    const ch = canonical.charCodeAt(i);
    h1 = Math.imul(h1 ^ ch, 2654435761);
    h2 = Math.imul(h2 ^ ch, 1597334677);
  }
  h1 = Math.imul(h1 ^ (h1 >>> 16), 2246822507) ^ Math.imul(h2 ^ (h2 >>> 13), 3266489909);
  h2 = Math.imul(h2 ^ (h2 >>> 16), 2246822507) ^ Math.imul(h1 ^ (h1 >>> 13), 3266489909);
  const hash = (4294967296 * (2097151 & h2) + (h1 >>> 0)).toString(36);
  return `req2-${items.length}-${hash}`;
}

/** True when the household has sent no papers at all. */
const sentNothing = (check: Partial<Pick<HouseholdCheck, "papers">>) =>
  Array.isArray(check.papers) && check.papers.length === 0;

/** Template wording for a check's items. It always passes verifyWording. */
export function buildRequestTemplate(
  check: Pick<HouseholdCheck, "stillNeeded"> & Partial<Pick<HouseholdCheck, "papers">>,
): RequestDraft {
  const items = householdItems(check.stillNeeded);
  const built = items.map((item) => ({ id: item.id, t: templateItem(about(item)) }));
  const wording: RequestWording = {
    opening: sentNothing(check) ? openingNoPapers : opening,
    items: built.map(({ id, t }) => ({ id, text: renderItem(t) })),
  };
  return {
    text: composeRequest(check.stillNeeded, wording),
    itemIds: items.map((i) => i.id),
    signature: requestSignature(check.stillNeeded),
    wording,
    items: check.stillNeeded.map((item) => ({ id: item.id, t: templateItem(about(item)) })).map(({ id, t }) => ({
      id,
      heading: t.heading,
      lines: [...t.lines, ...(t.trailer ? [{ text: t.trailer, programs: [], referenceOnly: false }] : [])],
    })),
  };
}

/** What Claude is given to word: no full names, no amounts, employers only when plain. */
export function wordingInput(items: NeedItem[], context: WordingContext = {}) {
  items = householdItems(items);
  return {
    ...(context.noPapers && {
      received: "Nothing has been received from this household yet. Do not thank them for papers.",
    }),
    items: items.map((item) => {
      const a = about(item);
      return {
        id: item.id,
        addressedTo: a.you ? "you" : (a.who ?? "another person in the home"),
        employer: a.employer,
        // The household's own lines, not the checker's staff wording ("Lead (reference only)", "a person decides").
        asks: templateItem(a).lines.map((l) => ({
          text: l.text.replace(/ \(for [^)]*\)$/, ""),
          for: l.programs.map((id) => plainProgram[id]),
        })),
        ...(item.kind === "member_income" && {
          alsoSay: "If this person has no income, ask the household to tell the person helping them.",
        }),
        ...(a.forms.length && { copyExactly: a.forms }),
      };
    }),
  };
}

// ---------------------------------------------------------------------------
// Facts in a piece of text. The same reader runs on the item's parts (what must
// be said) and on the wording (what was said), so the two compare like for like.

const paperWords: [string, RegExp][] = [
  ["pay stub", /\bpay ?stubs?\b|\bpaystubs?\b|\bpay ?slips?\b|\bcheck stubs?\b|\bpaycheck stubs?\b|\bpaychecks?\b/g],
  ["W-2", /\bw-? ?2s?\b/g],
  ["tax paper", /\b1099s?\b|\b1040s?\b|\btax (returns?|forms?|statements?|documents?|papers?)\b/g],
  ["bank statement", /\bbank statements?\b/g],
  ["award letter", /\baward letters?\b/g],
  ["Social Security statement", /\bsocial security statements?\b/g],
  ["benefit letter", /\b(snap|tanf|ssi|liheap|social security|benefits?) letters?\b/g],
  ["Employment Verification Form", /\bemployment verification forms?\b/g],
  ["letter from the employer", /\bletters? from (the|your|their|his|her) employers?\b|\bemployer letters?\b/g],
  ["Income Statement", /\bincome statements?\b/g],
  ["Income Affidavit", /\bincome affidavits?\b/g],
  ["zero-income form", /\bzero[- ]?income forms?\b/g],
  ["identity paper", /\b(photo id|driver'?s licen[cs]e|passport|lease|utility bills?|birth certificates?|id cards?)\b/g],
];

const programWords: [string, RegExp][] = [
  ["dc-liheap", /\bliheap\b|\benergy bill help\b|\bhelp (with|paying) (your |the )?energy bills?\b|\benergy assistance\b|\bbill assistance\b/],
  ["dcseu-iq", /\befficiency\b|\bdcseu\b|\benergy upgrades?\b/],
  ["dc-solar-for-all", /\bsolar\b/],
  ["dc-lead-reduction", /\blead\b/],
  ["other", /\bweatheriz\w*|\bbill discount\b|\bhome repairs?\b|\bsnap\b|\btanf\b|\bssi\b|\bmedicaid\b|\bwic\b|\bfood stamps\b|\bsection 8\b|\bvouchers?\b/],
];

const monthNames: [RegExp, number][] = [
  [/^jan(uary)?$/, 1],
  [/^feb(ruary)?$/, 2],
  [/^mar(ch)?$/, 3],
  [/^apr(il)?$/, 4],
  [/^may$/, 5],
  [/^june?$/, 6],
  [/^july?$/, 7],
  [/^aug(ust)?$/, 8],
  [/^sept?(ember)?$/, 9],
  [/^oct(ober)?$/, 10],
  [/^nov(ember)?$/, 11],
  [/^dec(ember)?$/, 12],
];
const month = "(january|february|march|april|may|june|july|august|september|october|november|december|jan|feb|mar|apr|jun|jul|aug|sept|sep|oct|nov|dec)";
const monthOf = (word: string) => monthNames.find(([re]) => re.test(word.toLowerCase()))?.[1] ?? 0;
const key = (m: number, d: number) => `${String(m).padStart(2, "0")}-${String(d).padStart(2, "0")}`;

const numberWords: Record<string, number> = {
  two: 2, three: 3, four: 4, five: 5, six: 6, seven: 7, eight: 8, nine: 9, ten: 10, eleven: 11,
  twelve: 12, thirteen: 13, fourteen: 14, fifteen: 15, sixteen: 16, seventeen: 17, eighteen: 18,
  nineteen: 19, twenty: 20, thirty: 30, forty: 40, fifty: 50, sixty: 60, ninety: 90, hundred: 100,
  thousand: 1000, twice: 2, dozen: 12,
};

type Facts = {
  papers: Set<string>;
  programs: Set<string>;
  dates: Set<string>;
  months: Set<number>;
  years: Set<string>;
  numbers: Set<number>;
  oddDates: number;
};

function facts(input: string): Facts {
  let t = ` ${squash(input).toLowerCase()} `;
  const f: Facts = {
    papers: new Set(),
    programs: new Set(),
    dates: new Set(),
    months: new Set(),
    years: new Set(),
    numbers: new Set(),
    oddDates: 0,
  };
  // Each match is noted, then blanked out so nothing is counted twice.
  const take = (re: RegExp, each: (m: string[]) => void) => {
    t = t.replace(re, (...args: unknown[]) => {
      each(args.slice(0, -2) as string[]);
      return " ";
    });
  };
  for (const [name, re] of programWords) if (re.test(t)) f.programs.add(name);
  for (const [name, re] of paperWords) take(re, () => f.papers.add(name));

  take(/\b(\d{4})-(\d{2})-(\d{2})\b/g, (m) => {
    f.years.add(m[1]);
    f.dates.add(key(Number(m[2]), Number(m[3])));
  });
  take(new RegExp(`\\b(\\d{1,2})(?:st|nd|rd|th)?(?: of)? ${month}(?:\\.|\\b)(?:,? (\\d{4})\\b)?`, "g"), (m) => {
    f.dates.add(key(monthOf(m[2]), Number(m[1])));
    if (m[3]) f.years.add(m[3]);
  });
  take(new RegExp(`\\b${month}\\.? (\\d{1,2})(?:st|nd|rd|th)?\\b(?:,? (\\d{4})\\b)?`, "g"), (m) => {
    f.dates.add(key(monthOf(m[1]), Number(m[2])));
    if (m[3]) f.years.add(m[3]);
  });
  take(/\b\d{1,2}[/.]\d{1,2}(?:[/.]\d{2,4})?\b/g, () => f.oddDates++);
  take(/\b(monday|tuesday|wednesday|thursday|friday|saturday|sunday|weekend)s?\b/g, () => f.oddDates++);
  // "may" alone is too often a verb; with a day it was taken above.
  take(/\b(january|february|march|april|june|july|august|september|october|november|december|jan|feb|mar|apr|jun|jul|aug|sept|sep|oct|nov|dec)\b/g, (m) =>
    f.months.add(monthOf(m[1])),
  );
  take(/\b((?:19|20)\d{2})\b/g, (m) => f.years.add(m[1]));
  take(/\d+(?:[.,]\d+)*/g, (m) => f.numbers.add(Number(m[0].replace(/,/g, ""))));
  take(new RegExp(`\\b(${Object.keys(numberWords).join("|")})\\b`, "g"), (m) => f.numbers.add(numberWords[m[1]]));
  return f;
}

const sameSet = <T>(a: Set<T>, b: Set<T>) => a.size === b.size && [...a].every((x) => b.has(x));
const extra = <T>(have: Set<T>, allowed: Set<T>) => [...have].filter((x) => !allowed.has(x));

// Capitalised words a sentence may start with. Any other capitalised word must come from the item itself.
const starters = new Set(
  (
    "a an the please we you your if this these that those it its for from and also to thank thanks hello hi dear " +
    "each any all both when once send bring include make ask let our us copies copy as at in on of with so then " +
    "here there what which how just only most more recent finally first second after before because since or but " +
    "no yes even every they their them can could would may might do does is are was be have has not kindly good " +
    "sure one another anyone someone some besides lastly next pay last also could would note keep make use " +
    "attach share give show check remember while where why who whose by into until than"
  ).split(" "),
);

function strangeNames(text: string, allowed: Set<string>) {
  const out: string[] = [];
  const re = /[A-Za-z][A-Za-z'-]*/g;
  let m: RegExpExecArray | null;
  while ((m = re.exec(text))) {
    const word = m[0].replace(/'s$|'$|-$/g, "");
    if (!/^[A-Z]/.test(word)) continue;
    const before = text.slice(0, m.index).replace(/[ \t]+$/, "");
    const start = before === "" || /[.?:\n(]$/.test(before) || /(^|\n)\s*-$/.test(before);
    if (allowed.has(word) || monthOf(word) || word === "I") continue;
    if (start && starters.has(word.toLowerCase())) continue;
    out.push(word);
  }
  return out;
}

const capitalised = (text: string) =>
  new Set((text.match(/[A-Za-z][A-Za-z'-]*/g) ?? []).map((w) => w.replace(/'s$|'$|-$/g, "")).filter((w) => /^[A-Z]/.test(w)));

const removeAll = (text: string, phrases: (string | null)[]) =>
  phrases.reduce<string>(
    (out, p) => (p ? out.replace(new RegExp(`(?<![A-Za-z])${escapeRe(squash(p))}(?![A-Za-z])`, "gi"), " ") : out),
    squash(text),
  );
const contains = (text: string, phrase: string) =>
  new RegExp(`(?<![A-Za-z])${escapeRe(squash(phrase))}(?![A-Za-z])`, "i").test(squash(text));

function checkItem(a: About, text: string, others: About[], context: WordingContext): string[] {
  const reasons: string[] = [];
  const say = (why: string) => reasons.push(`${a.item.id}: ${why}`);
  if (squash(text).length < 10) return [`${a.item.id}: no wording`];

  if (a.employer && !contains(text, a.employer)) say("the employer is missing");
  if (a.who && !contains(text, a.who)) say("the person is missing");
  for (const o of others) {
    if (o.employer && o.employer !== a.employer && contains(text, o.employer)) say("another item's employer");
    if (o.who && o.who !== a.who && contains(text, o.who)) say("another item's person");
  }
  for (const form of a.forms) if (!contains(text, form)) say(`the form "${form}" is missing`);

  const said = removeAll(text, [a.employer, a.who]);
  if (a.item.kind === "income_or_zero" && /income affidavit/i.test(removeAll(said, a.forms)))
    say("an added income affidavit outside the program forms");
  const need = facts(a.need.join("\n"));
  const got = facts(said);
  if (!sameSet(got.papers, need.papers)) say("the papers asked for differ");
  if (!sameSet(got.dates, need.dates) || got.oddDates) say("the dates differ");
  const needMonths = new Set([...need.months, ...[...need.dates].map((d) => Number(d.slice(0, 2)))]);
  if (extra(got.months, needMonths).length) say("a month that isn't in the item");
  if (!sameSet(got.years, need.years)) say("the years differ");
  if (!sameSet(got.numbers, need.numbers)) say("the numbers differ");
  const programs = new Set<string>([...a.item.programs, ...need.programs]);
  if (extra(got.programs, programs).length) say("a program that isn't in the item");

  const allowed = new Set([...capitalised(a.need.join("\n")), ...capitalised(a.forms.join("\n"))]);
  const names = strangeNames(said, allowed);
  if (names.length) say(`a name that isn't in the item (${names.slice(0, 3).join(", ")})`);

  // Staff-only words, even when copied from the checker's parts.
  if (/\breference only\b/i.test(said)) say("staff-only wording");
  const own = removeAll(said, [...a.need, ...a.parts, ...a.forms]);
  for (const why of forbiddenIn(own)) say(why);
  if (context.noPapers && thanksForPapers.test(own)) say("thanks for papers that were never sent");
  return reasons;
}

/**
 * Null-safe check of wording against the items it is meant to cover. Rejects a
 * dropped, added or repeated item; any employer, date, number, paper or form
 * that isn't in its item, or one that is but is missing; and any promise,
 * eligibility claim, threat, link or contact detail. When unsure, it rejects.
 */
export function verifyWording(items: NeedItem[], input: unknown, context: WordingContext = {}): WordingCheck {
  items = householdItems(items);
  const parsed = requestWordingSchema.safeParse(input);
  if (!parsed.success) return { ok: false, reasons: ["not in the expected shape"] };
  const wording = parsed.data;
  const reasons: string[] = [];

  const ids = wording.items.map((w) => w.id);
  const wanted = new Set(items.map((i) => i.id));
  if (new Set(ids).size !== ids.length) reasons.push("an item is worded twice");
  for (const id of ids) if (!wanted.has(id)) reasons.push(`added item ${id}`);
  for (const id of wanted) if (!ids.includes(id)) reasons.push(`dropped item ${id}`);
  if (reasons.length) return { ok: false, reasons };

  const open = squash(wording.opening);
  if (!open || open.length > 200 || /\n/.test(wording.opening)) reasons.push("opening: not one short line");
  const all = items.map(about);
  const o = facts(open);
  if (o.papers.size || o.dates.size || o.months.size || o.years.size || o.numbers.size || o.oddDates)
    reasons.push("opening: has facts in it");
  // A general word for the help asked about is fine; a program no item asks for is not.
  const asked = new Set<string>(items.flatMap((i) => i.programs));
  if (extra(o.programs, asked).length) reasons.push("opening: a program that isn't in the request");
  if (all.some((a) => (a.employer && contains(open, a.employer)) || (a.who && contains(open, a.who))))
    reasons.push("opening: names an employer or person");
  if (strangeNames(open, new Set()).length) reasons.push("opening: has a name in it");
  for (const why of forbiddenIn(open)) reasons.push(`opening: ${why}`);
  if (context.noPapers && thanksForPapers.test(open)) reasons.push("opening: thanks for papers that were never sent");

  for (const a of all) {
    const text = wording.items.find((w) => w.id === a.item.id)!.text;
    reasons.push(...checkItem(a, text, all, context));
  }
  return reasons.length ? { ok: false, reasons } : { ok: true, wording };
}
