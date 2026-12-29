import type { PayFrequency } from "../extraction";
import {
  capitalise,
  count,
  dayNumber,
  daysBetween,
  formatDate,
  frequencyWords,
  nearEmployer,
  runByFrequency,
  runEndingAtLatest,
  sameEmployer,
  w2MayBePending,
  yearOf,
} from "./dates";
import {
  benefitOf,
  blocking,
  counted,
  datedStub,
  describe,
  employerOf,
  paperDate,
  sameJob,
  stubDate,
  touches,
  touchesIncomplete,
  valueOf,
  type Working,
} from "./papers";
import { paperRule, policy, type DocumentRule, type PaperRule } from "./rules";
import type {
  CheckId,
  DocProgramId,
  IsoDate,
  Packet,
  Paper,
  PaperAnswer,
  PaperCheck,
  PaperLabel,
} from "./types";

/**
 * Step 2 of the checker: how each program labels each paper, read from the
 * rules. A View lets the program step ask "what if this held paper were fine,
 * or absent?" without changing anything.
 */

export type Context = {
  packet: Packet;
  rules: DocumentRule[];
  working: Working[];
  /** The date every age, window and year is counted from. */
  reviewDate: IsoDate;
  windowStart: IsoDate;
};

/** Papers to treat as if their held checks had passed, and papers to leave out. */
export type View = { assumeGood: Set<string>; excluded: Set<string> };
export const plainView = (): View => ({ assumeGood: new Set(), excluded: new Set() });

/** The rule a program applies to this paper, or null when the paper names no benefit it can be matched on. */
export function ruleFor(ctx: Context, w: Working, program: DocProgramId): PaperRule | null {
  if (w.paper.kind === "benefit_letter" && !benefitOf(w)) return null;
  return paperRule(program, w.paper.kind, benefitOf(w), ctx.rules);
}

/** The check that sends this paper to a person for this program, if any. */
export function holdFor(ctx: Context, w: Working, program: DocProgramId): PaperCheck | null {
  if (!counted(w)) return null;
  const rule = ruleFor(ctx, w, program);
  if (!rule) return w.result.checks.find(blocking) ?? null;
  if (rule.outcome === "not_used" || rule.outcome === "refused" || rule.outcome === "ask") return null;
  return w.result.checks.find((c) => blocking(c) && touches(c, rule.terms.uses)) ?? null;
}

/** Usable for counting toward Lead's terms: complete and not held for that program. */
function good(ctx: Context, w: Working, program: DocProgramId, view: View) {
  if (!counted(w) || view.excluded.has(w.paper.id)) return false;
  const rule = ruleFor(ctx, w, program);
  if (!rule) return false;
  if (w.result.checks.some((c) => touchesIncomplete(c, rule.terms.uses))) return false;
  if (w.result.checks.some((c) => c.id === "date" && blocking(c))) return false;
  return !holdFor(ctx, w, program) || view.assumeGood.has(w.paper.id);
}

/** The job's pay frequency when nothing about it is in doubt; otherwise null. */
export function settledFrequency(ctx: Context, paper: Paper): PayFrequency | null {
  const latest = ctx.working
    .filter((w) => datedStub(w) && sameJob(w.paper, paper))
    .sort((a, b) => stubDate(b)!.localeCompare(stubDate(a)!))[0];
  if (!latest) return null;
  const doubtful = latest.result.checks.some(
    (c) => c.fields.includes("frequency") && (blocking(c) || c.state === "incomplete"),
  );
  return doubtful ? null : valueOf(latest, "frequency");
}

/** Lead's run: good stubs from the newest stub's employer, in a row by the settled frequency. */
export function leadRun(ctx: Context, paper: Paper, program: DocProgramId, view: View) {
  const stubs = ctx.working
    .filter((w) => w.paper.kind === "pay_stub" && sameJob(w.paper, paper) && datedStub(w))
    .filter((w) => good(ctx, w, program, view))
    .sort((a, b) => stubDate(a)!.localeCompare(stubDate(b)!));
  const employer = stubs.length ? employerOf(stubs[stubs.length - 1]) : null;
  const dates = stubs.filter((w) => sameEmployer(employerOf(w), employer)).map((w) => stubDate(w)!);
  const frequency = settledFrequency(ctx, paper);
  const run = !dates.length ? 0 : frequency ? runByFrequency(dates, frequency) : runEndingAtLatest(dates);
  return { run, employer };
}

/**
 * The job's Employment Verification Form, when it is complete, unheld and
 * names the employer. `near` is a form naming an employer close to it but not the same.
 */
export function goodForm(
  ctx: Context,
  paper: Paper,
  employer: string | null,
  program: DocProgramId,
  view: View,
) {
  const forms = ctx.working.filter(
    (w) =>
      w.paper.kind === "employment_verification" && sameJob(w.paper, paper) && good(ctx, w, program, view),
  );
  const form = forms.find((w) => !employer || sameEmployer(employerOf(w), employer));
  const near = form ? undefined : forms.find((w) => nearEmployer(employerOf(w), employer));
  return { form, near, otherEmployer: !form && !near && forms.length > 0 };
}

export function labelPaper(ctx: Context, w: Working, program: DocProgramId, view: View): PaperAnswer {
  if (w.copyOf)
    return {
      label: "not_used",
      reason: `A second copy of the ${describe(w.copyOf)}. It is counted once.`,
      ruleIds: [],
    };
  if (w.supersededBy)
    return {
      label: "not_used",
      reason: `The Social Security letter dated ${formatDate(valueOf(w.supersededBy, "letterDate"))} is used instead.`,
      ruleIds: [],
    };
  const assumed = view.assumeGood.has(w.paper.id);
  const rule = ruleFor(ctx, w, program);
  if (!rule) {
    const held = holdFor(ctx, w, program);
    if (held && !assumed)
      return {
        label: "ask",
        reason: held.detail ?? "A person checks this paper.",
        ruleIds: [],
        heldBy: held.id,
      };
    return {
      label: "more_needed",
      reason: "The letter's benefit program can't be read, so no rule applies yet.",
      ruleIds: [],
    };
  }
  const ruleIds = [rule.id, ...(rule.alsoCites ?? [])];
  const answer = (label: PaperLabel, reason: string, heldBy?: CheckId): PaperAnswer => ({
    label,
    reason,
    ruleIds,
    ...(heldBy && { heldBy }),
  });

  if (rule.outcome === "not_used") return answer("not_used", rule.reason);
  if (rule.outcome === "refused") return answer("not_usable", rule.reason);
  if (rule.outcome === "ask") return answer("ask", rule.reason);

  const held = holdFor(ctx, w, program);
  if (held && !assumed) return answer("ask", held.detail ?? "A person checks this paper.", held.id);
  if (rule.outcome === "supporting") return answer("supporting", rule.reason);
  if (rule.outcome === "more_needed") return answer("more_needed", rule.reason);
  return accepted(ctx, w, program, rule, view, answer);
}

function accepted(
  ctx: Context,
  w: Working,
  program: DocProgramId,
  rule: PaperRule,
  view: View,
  answer: (label: PaperLabel, reason: string) => PaperAnswer,
): PaperAnswer {
  const nearForm = (form: Working, employer: string | null) =>
    answer(
      "ask",
      `The Employment Verification Form names ${employerOf(form)}, close to ${employer} but not the same. A person checks it is the same employer.`,
    );
  const { terms } = rule;
  const incomplete = w.result.checks.find((c) => touchesIncomplete(c, terms.uses));
  const date = paperDate(w);

  if (terms.age) {
    if (!date) return answer("more_needed", incomplete ? `${incomplete.detail}.` : "The date can't be read.");
    const n = dayNumber(date, ctx.reviewDate);
    const band = terms.age.bands.find((b) => n <= b.withinDays);
    const label = band?.label ?? terms.age.otherwise;
    if (label !== "usable") {
      const what = w.paper.kind === "pay_stub" ? "Pay stub paid" : "Dated";
      const limit = band
        ? `outside the last ${terms.windowDays ?? terms.age.bands[0].withinDays} days`
        : `older than ${terms.age.bands.at(-1)!.withinDays} days`;
      const note = terms.age.assumption ? ` ${terms.age.assumption}` : "";
      return answer(
        label,
        `${what} ${formatDate(date)}, ${daysBetween(date, ctx.reviewDate)} days ago: ${limit}.${note}`,
      );
    }
  }
  if (incomplete) return answer("more_needed", `${incomplete.detail}.`);

  if (terms.calendarYear) {
    const year = valueOf(w, "benefitYear");
    const reviewYear = yearOf(ctx.reviewDate);
    if (year !== reviewYear)
      return answer(
        "not_usable",
        year === null
          ? "The statement doesn't say which year it covers."
          : `The statement covers ${year}, not ${reviewYear}.`,
      );
  }

  if (terms.yearly && w.paper.kind === "pay_stub") {
    const frequency = valueOf(w, "frequency");
    if (!frequency || !terms.yearly.perYear[frequency])
      return answer(
        terms.yearly.otherwise,
        `Paid ${frequency ? frequencyWords[frequency] : "on an unknown schedule"}. The guidance has no method for this pay frequency.`,
      );
  }

  if (terms.consecutive) {
    const { run, employer } = leadRun(ctx, w.paper, program, view);
    const { form, near, otherEmployer } = goodForm(ctx, w.paper, employer, program, view);
    const min = terms.consecutive.min;
    if (terms.consecutive.needsForm && near && run >= min) return nearForm(near, employer);
    const short = [
      run < min &&
        (run === 0
          ? `no usable pay stubs in a row yet, of the ${count(min)} needed`
          : `${count(run)} of ${count(min)} pay stubs in a row`),
      terms.consecutive.needsForm &&
        !form &&
        (otherEmployer
          ? "the Employment Verification Form names a different employer"
          : "no Employment Verification Form"),
    ].filter(Boolean);
    if (short.length) return answer("more_needed", `${capitalise(short.join(", and "))}.`);
  }

  if (terms.pastYears) {
    const jobW2s = ctx.working.filter((x) => x.paper.kind === "w2" && sameJob(x.paper, w.paper));
    const w2s = jobW2s.filter((x) => good(ctx, x, program, view));
    const forYear = (y: number) => w2s.filter((x) => valueOf(x, "taxYear") === y);
    const lastYear = yearOf(ctx.reviewDate) - 1;
    let years = Array.from({ length: terms.pastYears.count }, (_, i) => lastYear - i);
    // Early in the year last year's W-2 may not exist yet, and the published rule doesn't say which years count then.
    const open =
      w2MayBePending(ctx.reviewDate, policy.w2IssueMonth) &&
      !jobW2s.some((x) => valueOf(x, "taxYear") === lastYear);
    if (open) {
      if (jobW2s.some((x) => !x.copyOf && valueOf(x, "taxYear") === null))
        return answer(
          "more_needed",
          "A W-2 for this job has no readable tax year. A clear copy is needed to tell which years are here.",
        );
      const older = years.map((y) => y - 1);
      const missing = years.slice(1).filter((y) => !forYear(y).length);
      if (!forYear(older.at(-1)!).length) {
        const n = missing.length + 1;
        return answer(
          "more_needed",
          `${capitalise(count(n))} more ${n === 1 ? "W-2 is" : "W-2s are"} needed, whichever years count: ${years.join(" and ")}, or ${older.join(" and ")}.`,
        );
      }
      if (missing.length) return answer("more_needed", `A W-2 for ${missing.join(" and ")} is also needed.`);
      // The older years are all here. They still have to pass the checks below before a person is asked.
      years = older;
    }
    const missingYears = years.filter((y) => !forYear(y).length);
    if (missingYears.length)
      return answer("more_needed", `A W-2 for ${missingYears.join(" and ")} is also needed.`);
    // Any one employer with a W-2 for every year, whatever else is here.
    const employer = terms.pastYears.sameEmployer
      ? forYear(years[0])
          .map(employerOf)
          .find((e) => years.every((y) => forYear(y).some((x) => sameEmployer(employerOf(x), e))))
      : employerOf(forYear(years[0])[0]);
    if (terms.pastYears.sameEmployer && !employer) {
      const close = forYear(years[0]).find((a) =>
        years.slice(1).every((y) => forYear(y).some((b) => nearEmployer(employerOf(a), employerOf(b)))),
      );
      if (close)
        return answer(
          "ask",
          `The ${years.join(" and ")} W-2s name employers that are close but not the same. A person checks they are one employer.`,
        );
      if (open)
        return answer(
          "more_needed",
          `The ${years.join(" and ")} W-2s are from different employers, so one more is needed, whichever years count.`,
        );
      return answer("not_usable", `The ${years.join(" and ")} W-2s are from different employers.`);
    }
    const { form, near, otherEmployer } = goodForm(ctx, w.paper, employer ?? null, program, view);
    if (terms.pastYears.needsForm && !form && near) return nearForm(near, employer ?? null);
    if (terms.pastYears.needsForm && !form)
      return answer(
        "more_needed",
        otherEmployer
          ? "The Employment Verification Form names a different employer."
          : "No Employment Verification Form.",
      );
    if (open)
      return {
        ...answer(
          "ask",
          `The rule asks for W-2s for the past ${count(years.length)} years. No ${lastYear} W-2 is here, and employers have until the end of January to issue it. A person decides which years count.`,
        ),
        ruleOpen: true,
      };
  }

  return answer("usable", rule.reason);
}
