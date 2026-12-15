import {
  employerKey,
  fitsFrequency,
  formatDate,
  formatDates,
  frequencyWords,
  isFuture,
  plainWords,
} from "./dates";
import {
  benefitOf,
  blocking,
  counted,
  datedStub,
  paperDate,
  sameJob,
  stubDate,
  valueOf,
  type Working,
} from "./papers";
import { policy, reviewDate } from "./rules";
import type { PaperCheck, ReadValue, ValueField } from "./types";

/** The review year: Social Security letters and W-2s are read against it. */
const reviewYear = Number(reviewDate.slice(0, 4));

/** How good a copy is: fewer held or unreadable values first, then the surest reading, then a fixed order. */
function betterCopy(a: Working, b: Working) {
  const trouble = (w: Working) =>
    w.result.checks.filter((c) => blocking(c) || c.state === "incomplete").length;
  const surest = (w: Working) =>
    Math.min(1, ...Object.values(w.values).map((r) => (r && r.value !== null ? r.confidence : 0)));
  return trouble(a) - trouble(b) || surest(b) - surest(a) || a.paper.id.localeCompare(b.paper.id);
}

/**
 * Checks that compare papers: copies and clashes for one payday or letter,
 * one stub filed under two jobs, the Social Security letter to use, and pay
 * dates against the pay frequency.
 */
export function crossChecks(working: Working[]) {
  // A value two copies can disagree on: readable, and read with confidence.
  const readable = (w: Working, f: ValueField) => {
    const read = w.values[f] as ReadValue<unknown> | undefined;
    if (!read || read.value === null || read.confidence < policy.minConfidence) return null;
    const v = read.value;
    if (f === "employer") return employerKey(v as string);
    return typeof v === "string" ? plainWords(v) : JSON.stringify(v);
  };
  const clashCheck = (detail: string): PaperCheck => ({
    id: "same_payday",
    label: "One paper for each payday",
    fields: ["payDate", "letterDate", "gross", "monthlyAmount"],
    state: "failed",
    detail,
  });
  const byKey = (papers: Working[], key: (w: Working) => string | null) => {
    const groups = new Map<string, Working[]>();
    for (const w of papers) {
      const k = key(w);
      if (k) groups.set(k, [...(groups.get(k) ?? []), w]);
    }
    return [...groups.values()].filter((g) => g.length > 1);
  };
  // Copies of one paper: two readable values that differ are a clash; otherwise the best copy is used.
  const copies = (groups: Working[][], fields: ValueField[], what: string) => {
    for (const same of groups) {
      const clash = fields.some(
        (f) => new Set(same.map((w) => readable(w, f)).filter((v) => v !== null)).size > 1,
      );
      if (clash) {
        for (const w of same)
          w.result.checks.push(
            clashCheck(
              `${what} ${formatDate(paperDate(w))} show different values. A person checks which is right.`,
            ),
          );
        continue;
      }
      const [best, ...rest] = [...same].sort(betterCopy);
      for (const w of rest) w.copyOf = best;
    }
  };

  const stubs = working.filter((w) => w.paper.kind === "pay_stub");
  copies(
    byKey(stubs, (w) => (stubDate(w) ? `${w.paper.memberId}|${w.paper.jobId}|${stubDate(w)}` : null)),
    ["gross", "deductions", "net", "frequency", "employer", "name"],
    "Two pay stubs from this job dated",
  );
  // The same stub filed under two jobs would be counted twice.
  for (const same of byKey(stubs.filter(counted), (w) => {
    const values = ["payDate", "employer", "gross", "deductions", "net"].map((f) =>
      readable(w, f as ValueField),
    );
    return values.includes(null) ? null : `${w.paper.memberId}|${values.join("|")}`;
  })) {
    if (new Set(same.map((w) => w.paper.jobId)).size < 2) continue;
    for (const w of same)
      w.result.checks.push(
        clashCheck(
          `The same pay stub, paid ${formatDate(stubDate(w))}, is filed under two jobs. A person checks which job it belongs to.`,
        ),
      );
  }

  const letters = working.filter((w) => w.paper.kind === "benefit_letter");
  copies(
    byKey(letters, (w) => {
      const d = valueOf(w, "letterDate");
      return d && benefitOf(w) ? `${w.paper.memberId}|${benefitOf(w)}|${d}` : null;
    }),
    ["monthlyAmount", "benefitYear", "frequency", "name"],
    "Two letters for this benefit dated",
  );

  // One Social Security letter per person: the newest for the review year, dated on or before the review date.
  const members = new Set(letters.map((w) => w.paper.memberId));
  for (const member of members) {
    const dated = letters.filter((w) => {
      const d = valueOf(w, "letterDate");
      return (
        w.paper.memberId === member && benefitOf(w) === "SOCIAL_SECURITY" && counted(w) && !!d && !isFuture(d)
      );
    });
    const chosen = newestLetter(dated);
    if (!chosen) continue;
    for (const w of dated)
      if (valueOf(w, "letterDate") !== valueOf(chosen, "letterDate")) w.supersededBy = chosen;
  }

  // Pay dates against the pay frequency, per job.
  for (const w of stubs) {
    if (!counted(w)) continue;
    const frequency = valueOf(w, "frequency");
    const dates = [
      ...new Set(stubs.filter((s) => datedStub(s) && sameJob(s.paper, w.paper)).map((s) => stubDate(s)!)),
    ].sort();
    const gaps = {
      id: "frequency_gaps",
      label: "Pay frequency fits the gaps between pay dates",
      fields: ["frequency"] as ValueField[],
    } as const;
    w.result.checks.push(
      frequency === null
        ? { ...gaps, state: "not_checked", detail: "The pay frequency wasn't read." }
        : dates.length < 2
          ? { ...gaps, state: "not_checked", detail: "Only one pay date, so there are no gaps to compare." }
          : fitsFrequency(dates, frequency)
            ? {
                ...gaps,
                state: "passed",
                detail: `Paid ${frequencyWords[frequency]} on ${formatDates(dates)}`,
              }
            : {
                ...gaps,
                state: "failed",
                detail: `Read as paid ${frequencyWords[frequency]}, but the pay dates ${formatDates(dates)} don't fit that. A person confirms the pay frequency.`,
              },
    );
  }
}

/** The Social Security letter to use: the newest for the review year, else the newest. Ties go to a fixed order. */
export function newestLetter(letters: Working[]) {
  const forYear = letters.filter((w) => valueOf(w, "benefitYear") === reviewYear);
  return [...(forYear.length ? forYear : letters)].sort(
    (a, b) =>
      (valueOf(b, "letterDate") ?? "").localeCompare(valueOf(a, "letterDate") ?? "") ||
      a.paper.id.localeCompare(b.paper.id),
  )[0];
}
