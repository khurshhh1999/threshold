import { annualize, type PayFrequency } from "../extraction";
import type { Cents, IsoDate } from "./types";

/**
 * Calendar days in UTC, money in integer cents, and pay schedules. Pure.
 * Ages are counted from the review date the caller passes. There is no default,
 * so a check can never fall back to a fixed date or to today without saying so.
 */

// ---------------------------------------------------------------------------
// Dates

const DAY = 86_400_000;
const time = (date: IsoDate) => Date.parse(`${date}T00:00:00Z`);
const iso = (ms: number): IsoDate => new Date(ms).toISOString().slice(0, 10);

/** A real calendar date written as YYYY-MM-DD. */
export function isIsoDate(value: unknown): value is IsoDate {
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const ms = time(value);
  return Number.isFinite(ms) && iso(ms) === value;
}

export const addDays = (date: IsoDate, days: number) => iso(time(date) + days * DAY);

/** Plain difference, as shown to people: 28 Aug is 109 days before 15 Dec. */
export const daysBetween = (from: IsoDate, to: IsoDate) => Math.round((time(to) - time(from)) / DAY);

/** Inclusive day count, with the review date as day 1: 16 Nov is day 30 on 15 Dec. */
export const dayNumber = (date: IsoDate, review: IsoDate) => daysBetween(date, review) + 1;

/** The first date inside a limit of `days`, counting the review date as day 1. */
export const firstDayWithin = (days: number, review: IsoDate) => addDays(review, -(days - 1));

export const isFuture = (date: IsoDate, review: IsoDate) => date > review;

/** The calendar year of a date. Social Security letters and W-2s are read against the review date's. */
export const yearOf = (date: IsoDate) => Number(date.slice(0, 4));
const monthOf = (date: IsoDate) => Number(date.slice(5, 7));

/**
 * True while an employer may still have to issue last year's W-2, so its
 * absence proves nothing. `issueMonth` is the last month they have to do it.
 */
export const w2MayBePending = (review: IsoDate, issueMonth: number) => monthOf(review) <= issueMonth;

const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

/** "11 Dec 2026". Never prints a broken value: anything else reads as an unreadable date. */
export function formatDate(date: IsoDate | null | undefined) {
  if (!isIsoDate(date)) return "an unreadable date";
  const [y, m, d] = date.split("-").map(Number);
  return `${d} ${months[m - 1]} ${y}`;
}

/** "30 Oct and 13 Nov 2026": the year once when every date shares it. */
export function formatDates(dates: IsoDate[]) {
  const sorted = [...dates].sort();
  const oneYear = new Set(sorted.map((d) => d.slice(0, 4))).size === 1;
  const shown = sorted.map((d, i) =>
    oneYear && i < sorted.length - 1 ? formatDate(d).replace(/ \d{4}$/, "") : formatDate(d),
  );
  return listWords(shown);
}

export const listWords = (items: string[]) =>
  items.length <= 1 ? (items[0] ?? "") : `${items.slice(0, -1).join(", ")} and ${items.at(-1)}`;

// ---------------------------------------------------------------------------
// Money

export function formatCents(cents: Cents) {
  if (!Number.isFinite(cents)) return "an unreadable amount";
  const whole = Math.round(cents);
  return (
    (whole < 0 ? "-$" : "$") +
    Math.floor(Math.abs(whole) / 100).toLocaleString("en-US") +
    "." +
    String(Math.abs(whole) % 100).padStart(2, "0")
  );
}

/** annualize() takes dollars and returns whole dollars. */
export const yearly = (cents: Cents, frequency: PayFrequency) => annualize(cents / 100, frequency);
/** Pay periods per year, from the same table annualize() uses. */
export const periodsPerYear = (frequency: PayFrequency) => annualize(1, frequency);

// ---------------------------------------------------------------------------
// Words

export const frequencyWords: Record<PayFrequency, string> = {
  weekly: "weekly",
  biweekly: "every two weeks",
  semimonthly: "twice a month",
  monthly: "monthly",
  annual: "yearly",
};
export const payFrequencies = Object.keys(frequencyWords) as PayFrequency[];

const numberWords = ["no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"];
export const count = (n: number) => numberWords[n] ?? String(n);
export const capitalise = (s: string) => s.charAt(0).toUpperCase() + s.slice(1);

const weekdays = "(monday|tuesday|wednesday|thursday|friday|saturday|sunday)";

/** Printed words in one form: lower case, every kind of hyphen and dash read as a space, spaces collapsed. */
export const plainWords = (words: string) =>
  words
    .toLowerCase()
    .replace(/[.'\u2019]/g, "")
    .replace(/[^a-z0-9]+/g, " ")
    .trim();

/**
 * The pay frequency printed words name, "ambiguous" for bi-monthly (twice a
 * month or every two months), or null when the words name none.
 */
export function frequencyFromWords(words: string): PayFrequency | "ambiguous" | null {
  const w = plainWords(words);
  if (/\bbi ?monthly\b/.test(w)) return "ambiguous";
  if (
    /\bsemi ?monthly\b|\btwice (a|per|each|every) month\b|\btwice monthly\b|\b(2x|2 times) (a |per )?month(ly)?\b/.test(
      w,
    )
  )
    return "semimonthly";
  if (
    new RegExp(
      `\\bbi ?weekly\\b|\\bevery (two|2) weeks\\b|\\bevery other (week|${weekdays})\\b|\\bfortnightly\\b`,
    ).test(w)
  )
    return "biweekly";
  if (new RegExp(`\\bweekly\\b|\\bevery week\\b|\\bonce (a|per) week\\b|\\bevery ${weekdays}\\b`).test(w))
    return "weekly";
  if (/\bmonthly\b|\bevery month\b|\bonce (a|per) month\b/.test(w)) return "monthly";
  if (/\bannual(ly)?\b|\byearly\b|\bonce (a|per) year\b/.test(w)) return "annual";
  return null;
}

// ---------------------------------------------------------------------------
// Pay schedules

const ymd = (date: IsoDate) => date.split("-").map(Number) as [number, number, number];
const lastDayOf = (y: number, m: number) => new Date(Date.UTC(y, m, 0)).getUTCDate();
const monthIndex = (date: IsoDate) => ymd(date)[0] * 12 + ymd(date)[1] - 1;
const pad = (n: number) => String(n).padStart(2, "0");

/**
 * Payday for nominal day `day` in a month: the day itself (or the month's last
 * day when shorter), and the weekday before it when that falls on a weekend.
 */
function payday(y: number, m: number, day: number) {
  const plain: IsoDate = `${y}-${pad(m)}-${pad(Math.min(day, lastDayOf(y, m)))}`;
  const weekday = new Date(time(plain)).getUTCDay();
  const shifted = weekday === 6 ? addDays(plain, -1) : weekday === 0 ? addDays(plain, -2) : plain;
  return { plain, shifted };
}

/** How a date fits nominal day `day`: 2 on the day, 1 moved before a weekend, 0 not at all. */
function fit(date: IsoDate, day: number) {
  const [y, m] = ymd(date);
  // A payday moved back a few days can land in the month before.
  const next = m === 12 ? [y + 1, 1] : [y, m + 1];
  for (const [yy, mm] of [[y, m], next]) {
    const p = payday(yy, mm, day);
    if (date === p.plain) return 2;
    if (date === p.shifted) return 1;
  }
  return 0;
}

type Schedule = { days: number[]; shifts: boolean };

/** The nominal paydays of a month that best explain the dates, or null if none do. */
function monthSchedule(dates: IsoDate[], frequency: "monthly" | "semimonthly"): Schedule | null {
  const sets: number[][] = [];
  if (frequency === "monthly") for (let d = 1; d <= 31; d++) sets.push([d]);
  else for (let a = 1; a <= 31; a++) for (let b = a + 13; b <= Math.min(31, a + 17); b++) sets.push([a, b]);
  let best: { set: number[]; score: number; shifts: boolean } | null = null;
  for (const set of sets) {
    let score = 0;
    let shifts = false;
    let ok = true;
    for (const date of dates) {
      const f = Math.max(...set.map((d) => fit(date, d)));
      if (!f) {
        ok = false;
        break;
      }
      score += f;
      if (f === 1) shifts = true;
    }
    if (ok && (!best || score > best.score)) best = { set, score, shifts };
  }
  return best && { days: best.set, shifts: best.shifts };
}

/** True when every pay date fits the frequency. Needs two dates. */
export function fitsFrequency(dates: IsoDate[], frequency: PayFrequency) {
  const sorted = [...new Set(dates)].filter(isIsoDate).sort();
  const gaps = sorted.slice(1).map((d, i) => daysBetween(sorted[i], d));
  switch (frequency) {
    case "weekly":
      return gaps.every((g) => g > 0 && g % 7 === 0);
    case "biweekly":
      return gaps.every((g) => g > 0 && g % 14 === 0);
    case "semimonthly":
      return !!monthSchedule(sorted, "semimonthly");
    case "monthly": {
      const indexes = sorted.map(monthIndex);
      return new Set(indexes).size === indexes.length && !!monthSchedule(sorted, "monthly");
    }
    case "annual":
      return gaps.every((g) => g >= 365 && g <= 366);
  }
}

/** Paydays the frequency and known pay dates imply between start and end, inclusive. */
export function expectedPaydays(dates: IsoDate[], frequency: PayFrequency, start: IsoDate, end: IsoDate) {
  const sorted = [...new Set(dates)].filter(isIsoDate).sort();
  if (!sorted.length || !isIsoDate(start) || !isIsoDate(end) || start > end) return [];
  if (frequency === "weekly" || frequency === "biweekly") {
    const step = frequency === "weekly" ? 7 : 14;
    const anchor = sorted[sorted.length - 1];
    const first = Math.ceil(daysBetween(anchor, start) / step);
    const last = Math.floor(daysBetween(anchor, end) / step);
    return Array.from({ length: Math.max(0, last - first + 1) }, (_, i) =>
      addDays(anchor, (first + i) * step),
    );
  }
  if (frequency === "annual") return [];
  const schedule = monthSchedule(sorted, frequency) ?? fallbackSchedule(sorted, frequency);
  const out = new Set<IsoDate>();
  for (let index = monthIndex(start) - 1; index <= monthIndex(end) + 1; index++) {
    const y = Math.floor(index / 12);
    const m = (index % 12) + 1;
    for (const day of schedule.days) {
      const p = payday(y, m, day);
      const date = schedule.shifts ? p.shifted : p.plain;
      if (date >= start && date <= end) out.add(date);
    }
  }
  return [...out].sort();
}

/** When no schedule fits: the latest date's day, and for twice a month the day half a month away. */
function fallbackSchedule(sorted: IsoDate[], frequency: "monthly" | "semimonthly"): Schedule {
  const day = ymd(sorted[sorted.length - 1])[2];
  if (frequency === "monthly") return { days: [day], shifts: false };
  return { days: day <= 15 ? [day, Math.min(31, day + 15)] : [day - 15, day], shifts: false };
}

/** The `n` paydays of the schedule ending at `latest`, oldest first. */
export function paydaysEndingAt(dates: IsoDate[], frequency: PayFrequency, latest: IsoDate, n: number) {
  if (frequency === "annual" || n <= 0) return [];
  const span = { weekly: 7, biweekly: 14, semimonthly: 16, monthly: 31 }[frequency] * (n + 1);
  const all = expectedPaydays([...dates, latest], frequency, addDays(latest, -span), latest);
  return all.slice(-n);
}

/** How many stubs fall on consecutive paydays of the schedule, ending at the latest one. */
export function runByFrequency(dates: IsoDate[], frequency: PayFrequency) {
  const sorted = [...new Set(dates)].filter(isIsoDate).sort();
  if (!sorted.length || frequency === "annual") return Math.min(sorted.length, 1);
  const latest = sorted[sorted.length - 1];
  const given = new Set(sorted);
  const walk = paydaysEndingAt(sorted, frequency, latest, sorted.length).reverse();
  let run = 0;
  for (const d of walk) {
    if (!given.has(d)) break;
    run++;
  }
  return Math.max(run, 1);
}

/** When the frequency is unsettled: a gap over 1.5 times the shortest breaks the run. */
export function runEndingAtLatest(dates: IsoDate[]) {
  const sorted = [...new Set(dates)].filter(isIsoDate).sort();
  if (sorted.length < 2) return sorted.length;
  const gaps = sorted.slice(1).map((d, i) => daysBetween(sorted[i], d));
  const shortest = Math.min(...gaps);
  let run = 1;
  for (let i = gaps.length - 1; i >= 0 && gaps[i] <= shortest * 1.5; i--) run++;
  return run;
}

// ---------------------------------------------------------------------------
// Employer names

const suffixes = new Set([
  "co",
  "company",
  "inc",
  "incorporated",
  "llc",
  "corp",
  "corporation",
  "ltd",
  "limited",
]);

/** An employer name in one form: case, punctuation and company suffixes (Co, Inc, LLC) ignored. */
export function employerKey(name: string | null) {
  if (!name) return null;
  const words = plainWords(name.replace(/&/g, " and ")).split(" ");
  while (words.length > 1 && suffixes.has(words.at(-1)!)) words.pop();
  return words.join(" ") || null;
}
export const sameEmployer = (a: string | null, b: string | null) =>
  !!employerKey(a) && employerKey(a) === employerKey(b);

function editDistance(a: string, b: string) {
  let row = Array.from({ length: b.length + 1 }, (_, i) => i);
  for (let i = 1; i <= a.length; i++) {
    const next = [i];
    for (let j = 1; j <= b.length; j++)
      next[j] = Math.min(row[j] + 1, next[j - 1] + 1, row[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1));
    row = next;
  }
  return row[b.length];
}

/** Different names that could be the same employer: the same first word, or a slip of a letter or two. */
export function nearEmployer(a: string | null, b: string | null) {
  const x = employerKey(a);
  const y = employerKey(b);
  if (!x || !y || x === y) return false;
  return x.split(" ")[0] === y.split(" ")[0] || editDistance(x, y) <= 2;
}
