import { money } from "../engine";
import type { PayFrequency } from "../extraction";
import {
  capitalise,
  daysBetween,
  employerKey,
  expectedPaydays,
  formatCents,
  formatDate,
  formatDates,
  frequencyWords,
  isFuture,
  listWords,
  periodsPerYear,
  yearly,
  yearOf,
} from "./dates";
import {
  article,
  benefitNames,
  benefitOf,
  blocking,
  counted,
  datedStub,
  describe,
  employerOf,
  isCurrent,
  stubDate,
  touches,
  valueOf,
  type Working,
} from "./papers";
import { newestLetter } from "./crosschecks";
import { labelPaper, plainView, ruleFor, type Context, type View } from "./labels";
import { paperRule, policy, zeroIncome } from "./rules";
import type {
  Answer,
  Cents,
  Confirmation,
  DocProgramId,
  HouseholdCheck,
  IncomePart,
  PaperAnswer,
  ProgramAnswer,
  ValueField,
} from "./types";

/**
 * Step 3 of the checker: one answer per program from the paper labels, then
 * income confirmation and each program's own figure.
 */

// ---------------------------------------------------------------------------
// Income sources: a job, a person's Social Security, or a benefit paid with an amount

export type Source = {
  key: string;
  memberId: string;
  jobId?: string;
  kind: "job" | "social_security" | "benefit";
  papers: Working[];
};

export function incomeSources(working: Working[]): Source[] {
  const sources = new Map<string, Source>();
  for (const w of working) {
    if (!counted(w)) continue;
    const benefit = benefitOf(w);
    if (
      w.paper.kind === "benefit_letter" &&
      benefit !== "SOCIAL_SECURITY" &&
      benefit !== "SSI" &&
      benefit !== "TANF"
    )
      continue;
    const kind: Source["kind"] =
      w.paper.kind !== "benefit_letter"
        ? "job"
        : benefit === "SOCIAL_SECURITY"
          ? "social_security"
          : "benefit";
    const key =
      kind === "job"
        ? `${w.paper.memberId}:${w.paper.jobId ?? "job"}`
        : `${w.paper.memberId}:${kind}:${benefit}`;
    const source = sources.get(key) ?? {
      key,
      memberId: w.paper.memberId,
      ...(kind === "job" && w.paper.jobId && { jobId: w.paper.jobId }),
      kind,
      papers: [],
    };
    source.papers.push(w);
    sources.set(key, source);
  }
  // A job documented only by the Employment Verification Form shows no income yet.
  return [...sources.values()].filter((s) =>
    s.papers.some((w) => w.paper.kind !== "employment_verification"),
  );
}

/** Everyone the papers must cover: the people listed with them, and anyone a paper is filed under. */
export function people(ctx: Context, sources: Source[]) {
  const ids = [...new Set([...ctx.packet.members.map((m) => m.id), ...sources.map((s) => s.memberId)])];
  return ids.map((id) => ({
    id,
    name: ctx.packet.members.find((m) => m.id === id)?.name ?? "a person not listed",
  }));
}

/** The job's employer now: newest stub, else the form, else the latest W-2. */
export function currentEmployer(source: Source) {
  const named = source.papers.filter((w) => employerOf(w));
  const latest =
    named.filter((w) => w.paper.kind === "pay_stub" && datedStub(w)).sort(latestFirst)[0] ??
    named.find((w) => w.paper.kind === "employment_verification") ??
    named
      .filter((w) => w.paper.kind === "w2")
      .sort((a, b) => (valueOf(b, "taxYear") ?? 0) - (valueOf(a, "taxYear") ?? 0))[0] ??
    named[0];
  return latest ? employerOf(latest) : null;
}

export const latestFirst = (a: Working, b: Working) => (stubDate(b) ?? "").localeCompare(stubDate(a) ?? "");

/** The pay frequency as read from the job's newest dated stub. */
export function jobFrequency(source: Source): PayFrequency | null {
  const latest = source.papers.filter(datedStub).sort(latestFirst)[0];
  return latest ? valueOf(latest, "frequency") : null;
}

export function windowPaydays(ctx: Context, source: Source, excluded = new Set<string>()) {
  const frequency = jobFrequency(source);
  const dates = source.papers
    .filter((w) => datedStub(w) && !excluded.has(w.paper.id))
    .map((w) => stubDate(w)!);
  if (!frequency || !dates.length) return null;
  return expectedPaydays(dates, frequency, ctx.windowStart, ctx.reviewDate);
}

// ---------------------------------------------------------------------------
// Program answers

type Labels = Map<string, PaperAnswer>;

function labelsFor(ctx: Context, program: DocProgramId, view: View): Labels {
  return new Map(ctx.working.map((w) => [w.paper.id, labelPaper(ctx, w, program, view)]));
}

function covers(ctx: Context, program: DocProgramId, source: Source, labels: Labels, excluded: Set<string>) {
  const usable = source.papers.filter(
    (w) => !excluded.has(w.paper.id) && labels.get(w.paper.id)?.label === "usable",
  );
  if (!usable.length) return false;
  if (source.kind !== "job") return true;
  // A current stub, or one whose date can't be read, keeps the job open while it can't be read in full.
  const unreadCurrent = source.papers.some(
    (w) =>
      w.paper.kind === "pay_stub" &&
      counted(w) &&
      (isCurrent(w) || !stubDate(w)) &&
      !excluded.has(w.paper.id) &&
      labels.get(w.paper.id)?.label === "more_needed" &&
      w.result.checks.some((c) => c.state === "incomplete"),
  );
  if (unreadCurrent) return false;
  const windowDays = paperRule(program, "pay_stub", null, ctx.rules).terms.windowDays;
  if (!windowDays) return true;
  const expected = windowPaydays(ctx, source, excluded);
  const paid = new Set(usable.filter((w) => w.paper.kind === "pay_stub").map(stubDate));
  return !!expected?.length && expected.every((d) => paid.has(d));
}

function householdLetter(ctx: Context, program: DocProgramId, labels: Labels, excluded: Set<string>) {
  return ctx.working.find((w) => {
    if (excluded.has(w.paper.id) || labels.get(w.paper.id)?.label !== "usable") return false;
    return !!ruleFor(ctx, w, program)?.terms.coversHousehold;
  });
}

/** Lines 2 to 6 of the brief's answer, from labels already given. */
function answerFromLabels(
  ctx: Context,
  program: DocProgramId,
  sources: Source[],
  labels: Labels,
  excluded: Set<string>,
): ProgramAnswer {
  const papers = ctx.working.filter((w) => !excluded.has(w.paper.id));
  const labelOf = (w: Working) => labels.get(w.paper.id)!.label;
  const relevant = papers.filter((w) => labelOf(w) !== "not_used");
  const proof = relevant.filter((w) => labelOf(w) !== "supporting");
  const ruleIds = [...new Set(papers.flatMap((w) => labels.get(w.paper.id)!.ruleIds))];
  const result = (
    answer: Answer,
    line: ProgramAnswer["line"],
    reason: string,
    ids = ruleIds,
  ): ProgramAnswer => ({
    program,
    answer,
    line,
    reason,
    ruleIds: ids,
  });

  const letter = householdLetter(ctx, program, labels, excluded);
  if (letter) {
    const b = benefitOf(letter);
    return result("usable", 2, `The ${b ? benefitNames[b] : "benefit"} letter is accepted on its own.`);
  }
  const everyone = people(ctx, sources);
  const withoutPapers = everyone.filter((p) => !sources.some((s) => s.memberId === p.id));
  // An SSI or TANF letter is income only to a program that accepts it as proof of income.
  const required = sources.filter(
    (s) => s.kind !== "benefit" || s.papers.some((w) => ruleFor(ctx, w, program)?.outcome === "accepted"),
  );
  const uncovered = required.filter((s) => !covers(ctx, program, s, labels, excluded));
  if (required.length && !uncovered.length && !withoutPapers.length)
    return result(
      "usable",
      2,
      required.length > 1
        ? "Accepted papers cover every earner and job."
        : "Accepted papers cover the household's income.",
    );

  // A question the published rule leaves open could settle its job, so what another paper lacks doesn't hide it.
  const open = uncovered.flatMap((s) => s.papers).find((w) => labels.get(w.paper.id)?.ruleOpen);
  if (open) return result("ask", 4, labels.get(open.paper.id)!.reason);

  if (proof.some((w) => labelOf(w) === "usable" || labelOf(w) === "more_needed")) {
    const stubRule = paperRule(program, "pay_stub", null, ctx.rules);
    // A job with usable stubs but a payday missing from the window: say which, and that the rule is assumed.
    if (stubRule.terms.windowDays)
      for (const s of uncovered) {
        if (s.kind !== "job" || !s.papers.some((w) => labelOf(w) === "usable" && w.paper.kind === "pay_stub"))
          continue;
        const paid = new Set(s.papers.filter((w) => labelOf(w) === "usable").map(stubDate));
        const gaps = (windowPaydays(ctx, s, excluded) ?? []).filter((d) => !paid.has(d));
        const unread = s.papers.find(
          (w) => w.paper.kind === "pay_stub" && labelOf(w) === "more_needed" && isCurrent(w),
        );
        if (gaps.length && !unread)
          return result(
            "more_needed",
            3,
            `No usable stub for the payday on ${formatDates(gaps)}. ${stubRule.terms.windowAssumption ?? ""}`.trim(),
          );
      }
    const first =
      uncovered
        .flatMap((s) => s.papers)
        .find((w) => !excluded.has(w.paper.id) && labelOf(w) === "more_needed") ??
      proof.find((w) => labelOf(w) === "more_needed");
    const fallback = withoutPapers.length
      ? `No income papers for ${withoutPapers.map((p) => p.name).join(" or ")}.`
      : stubRule.terms.windowDays
        ? `Not every payday from ${formatDate(ctx.windowStart)} to ${formatDate(ctx.reviewDate)} has a usable stub. ${stubRule.terms.windowAssumption ?? ""}`.trim()
        : "Not every earner and job is covered yet.";
    return result("more_needed", 3, first ? labels.get(first.paper.id)!.reason : fallback);
  }
  const ask = proof.find((w) => labelOf(w) === "ask");
  if (ask) return result("ask", 4, labels.get(ask.paper.id)!.reason);
  if (proof.length) return result("not_usable", 5, labels.get(proof[0].paper.id)!.reason);

  const zero = zeroIncome[program];
  const stubRule = paperRule(program, "pay_stub", null, ctx.rules);
  return result("missing", 6, "Nothing this program accepts was given.", [
    ...new Set([...ruleIds, stubRule.id, ...(zero.ruleId ? [zero.ruleId] : [])]),
  ]);
}

/**
 * Line 1. Held papers are judged together: if the program is Usable without
 * them, they are set aside; otherwise each one the program would use goes to
 * a person. A held stub that may be the newest pay (current, undated or
 * future-dated), or a clash between copies, always goes to a person unless a
 * household letter settles the program.
 */
export function answerProgram(ctx: Context, program: DocProgramId, sources: Source[]) {
  const labels = labelsFor(ctx, program, plainView());
  const held = ctx.working.filter((w) => labels.get(w.paper.id)?.heldBy);
  const heldIds = new Set(held.map((w) => w.paper.id));
  const without = held.length
    ? answerFromLabels(
        ctx,
        program,
        sources,
        labelsFor(ctx, program, { assumeGood: new Set(), excluded: heldIds }),
        heldIds,
      )
    : null;
  const ifGood = labelsFor(ctx, program, { assumeGood: heldIds, excluded: new Set() });
  const letter = householdLetter(ctx, program, labels, heldIds);
  const newestPay = (w: Working) => {
    if (w.result.checks.some((c) => blocking(c) && (c.id === "date" || c.id === "same_payday"))) return true;
    const d = stubDate(w);
    return w.paper.kind === "pay_stub" && (!d || isFuture(d, w.reviewDate) || isCurrent(w));
  };
  const mattering = letter
    ? []
    : held.filter(
        (w) => newestPay(w) || (without?.answer !== "usable" && ifGood.get(w.paper.id)!.label !== "not_used"),
      );
  const setAside = held.filter((w) => !mattering.includes(w));
  for (const w of setAside) {
    const was = labels.get(w.paper.id)!;
    labels.set(w.paper.id, {
      label: "not_used",
      reason: `Set aside for this program: it can't change the answer. ${was.reason}`.trim(),
      ruleIds: was.ruleIds,
    });
  }

  const answer: ProgramAnswer = mattering.length
    ? {
        program,
        answer: "ask",
        line: 1,
        reason: labels.get(mattering[0].paper.id)!.reason,
        ruleIds: [...new Set(ctx.working.flatMap((w) => labels.get(w.paper.id)!.ruleIds))],
      }
    : answerFromLabels(ctx, program, sources, labels, new Set(setAside.map((w) => w.paper.id)));
  return { answer, labels, covers: (s: Source) => covers(ctx, program, s, labels, new Set()) };
}

export type ProgramResult = ReturnType<typeof answerProgram>;

// ---------------------------------------------------------------------------
// Income confirmation (section 7)

/** Values confirmation reads. A failed or incomplete check on any of them blocks it. */
const confirmFields: ValueField[] = [
  "name",
  "employer",
  "gross",
  "deductions",
  "net",
  "payDate",
  "frequency",
  "monthlyAmount",
  "benefitYear",
  "letterDate",
];

export function incomePart(
  memberId: string,
  source: string,
  amount: Cents,
  frequency: PayFrequency,
): IncomePart {
  const periods = periodsPerYear(frequency);
  const annual = yearly(amount, frequency);
  const unit = frequency === "monthly" ? "month" : frequency === "annual" ? "year" : "pay period";
  return {
    memberId,
    source,
    amount,
    frequency,
    periods,
    annual,
    text: `${formatCents(amount)} x ${periods} ${unit}${periods === 1 ? "" : "s"} = ${money(annual)}`,
  };
}

const letterReason = (w: Working) => {
  const b = benefitOf(w);
  const name = b ? benefitNames[b] : "benefit";
  return `${article(name)} ${name} letter shows a benefit, not current income.`;
};

/** The Social Security letter a person's income comes from: the newest for the review year dated on or before the review date. */
export function chosenLetter(source: Source) {
  return newestLetter(
    source.papers.filter((w) => {
      const d = valueOf(w, "letterDate");
      return !!d && !isFuture(d, w.reviewDate);
    }),
  );
}

export function confirm(
  ctx: Context,
  sources: Source[],
  programs: ProgramResult[],
): { confirmation: Confirmation; byPerson: boolean } {
  const reasons: string[] = [];
  const parts: IncomePart[] = [];
  const used: Working[] = [];
  let byPerson = false;
  const blocked = (why: string, person = false) => {
    reasons.push(why);
    if (person) byPerson = true;
  };
  const income = sources.filter((s) => s.kind !== "benefit");
  const letters = ctx.working.filter((w) => w.paper.kind === "benefit_letter" && counted(w));

  if (!income.length) {
    for (const l of letters) blocked(letterReason(l));
    if (!letters.length) blocked("No income papers yet.");
  } else
    for (const person of people(ctx, sources)) {
      if (income.some((s) => s.memberId === person.id)) continue;
      const theirs = letters.filter((l) => l.paper.memberId === person.id);
      for (const l of theirs) blocked(letterReason(l));
      if (!theirs.length) blocked(`No income papers for ${person.name}.`);
    }

  const checkPaper = (w: Working, where: string, employer: string | null) => {
    for (const c of w.result.checks) {
      if (!touches(c, confirmFields) && c.id !== "pages") continue;
      if (c.id === "name" && blocking(c))
        blocked(
          `The name on the ${w.paper.kind === "pay_stub" ? `${employer ? `${employer} ` : ""}pay stubs` : describe(w)} differs from the record.`,
          true,
        );
      else if (c.fields.includes("frequency") && blocking(c) && w.paper.kind === "pay_stub")
        blocked(`The ${employer ? `${employer} ` : ""}pay frequency needs a person to confirm it.`, true);
      else if (blocking(c)) blocked(`${capitalise(where)}: ${c.detail}`, true);
      else if (c.state === "incomplete") blocked(`${capitalise(where)}: ${c.detail}.`);
    }
  };

  for (const source of income) {
    // Papers dated after the review date never count and always go to a person.
    for (const w of source.papers)
      for (const c of w.result.checks)
        if (c.id === "date" && blocking(c)) blocked(`${capitalise(describe(w))}: ${c.detail}`, true);

    if (source.kind === "social_security") {
      const letter = chosenLetter(source);
      if (!letter) {
        if (!source.papers.some((w) => w.result.checks.some((c) => c.id === "date")))
          blocked("The Social Security letter's date can't be read.");
        continue;
      }
      checkPaper(letter, describe(letter), null);
      const year = valueOf(letter, "benefitYear");
      const monthly = valueOf(letter, "monthlyAmount");
      // Only a monthly amount is multiplied by twelve. Read as anything else, a person looks.
      const letterFrequency = valueOf(letter, "frequency");
      if (monthly !== null && letterFrequency !== null && letterFrequency !== "monthly")
        blocked(
          `The Social Security letter was read as paid ${frequencyWords[letterFrequency]}, not monthly. A person checks the letter.`,
          true,
        );
      // A letter with no readable date might be the newer one.
      for (const w of source.papers)
        if (!valueOf(w, "letterDate") && valueOf(w, "monthlyAmount") !== monthly)
          blocked(
            "A Social Security letter with no readable date shows a different amount. A person checks which letter is current.",
            true,
          );
      if (year !== null && year !== yearOf(ctx.reviewDate))
        blocked(`The Social Security letter is for ${year}, not ${yearOf(ctx.reviewDate)}.`);
      if (monthly !== null && year !== null && letterFrequency === "monthly")
        parts.push(incomePart(source.memberId, "Social Security", monthly, "monthly"));
      used.push(letter);
      continue;
    }

    // A stub whose date can't be read might be the newest, so income waits for it.
    for (const w of source.papers.filter((x) => x.paper.kind === "pay_stub" && counted(x) && !stubDate(x)))
      checkPaper(w, describe(w), employerOf(w));
    // Current income comes only from stubs paid within the current-days limit.
    const current = source.papers.filter(isCurrent).sort(latestFirst);
    if (!current.length) {
      if (source.papers.some((w) => w.paper.kind === "w2"))
        blocked("A W-2 shows past pay, not current income.");
      const newest = source.papers.filter(datedStub).sort(latestFirst)[0];
      if (newest)
        blocked(
          `The newest ${describe(newest).replace(/ paid .*$/, "")} is ${daysBetween(stubDate(newest)!, ctx.reviewDate)} days old. Current income needs a stub paid in the last ${policy.currentDays} days.`,
        );
      else if (!source.papers.some((w) => w.paper.kind === "w2"))
        blocked(`No current pay stub${currentEmployer(source) ? ` from ${currentEmployer(source)}` : ""}.`);
      continue;
    }
    for (const w of current) checkPaper(w, describe(w), employerOf(w));
    const employers = [...new Map(current.map((w) => [employerKey(employerOf(w)), employerOf(w)])).entries()]
      .filter(([key]) => key)
      .map(([, name]) => name!);
    if (employers.length > 1)
      blocked(
        `Current pay stubs filed under one job name different employers: ${listWords(employers)}. A person checks them.`,
        true,
      );
    const latest = current[0];
    const gross = valueOf(latest, "gross");
    const frequency = valueOf(latest, "frequency");
    const employer = employerOf(latest);
    if (gross !== null && frequency && employer)
      parts.push(incomePart(source.memberId, employer, gross, frequency));
    used.push(...current);
  }

  if (!reasons.length && parts.length < income.length)
    blocked("Not every source of income shows an amount and how often it is paid.");
  if (!reasons.length) {
    const because = programs.some(
      (p) => p.answer.answer === "usable" && used.some((w) => p.labels.get(w.paper.id)?.label === "usable"),
    );
    if (!because) blocked("No program's answer is Usable because of these papers.");
  }
  const annual = parts.reduce((sum, p) => sum + p.annual, 0);
  if (!reasons.length && !(annual > 0)) blocked("These papers show no income to confirm.");
  if (reasons.length)
    return { confirmation: { allowed: false, reasons: [...new Set(reasons)], annual: null }, byPerson };
  const left = [
    ...new Set(sources.filter((s) => s.kind === "benefit").flatMap((s) => s.papers.map(benefitOf))),
  ].filter((b) => b !== null);
  const notes = left.length
    ? [
        `${listWords(left.map((b) => benefitNames[b]))} income is not in this total. The estimate counts pay and Social Security only.`,
      ]
    : [];
  return {
    confirmation: {
      allowed: true,
      parts,
      annual,
      label: "Threshold's working estimate. Only Solar publishes this method.",
      ...(notes.length && { notes }),
    },
    byPerson,
  };
}

// ---------------------------------------------------------------------------
// Each program's own figure

export function liheapWindow(
  ctx: Context,
  result: ProgramResult,
  sources: Source[],
): HouseholdCheck["liheapWindow"] {
  if (result.answer.answer !== "usable")
    return { shown: false, reason: `LIHEAP is not Usable yet: ${result.answer.reason}` };
  let cents = 0;
  for (const source of sources) {
    const usable = source.papers.filter((w) => result.labels.get(w.paper.id)?.label === "usable");
    if (source.kind === "job")
      for (const w of usable) {
        if (w.paper.kind === "pay_stub") cents += valueOf(w, "gross") ?? 0;
      }
    // A Social Security letter counts as one month's gross, once per person.
    else if (source.kind === "social_security") {
      const letter = chosenLetter({ ...source, papers: usable });
      cents += (letter && valueOf(letter, "monthlyAmount")) ?? 0;
    }
  }
  if (!(cents > 0)) return { shown: false, reason: "These papers show no gross pay in LIHEAP's window." };
  return { shown: true, cents, start: ctx.windowStart, end: ctx.reviewDate };
}

export function solarYearly(
  ctx: Context,
  result: ProgramResult,
  sources: Source[],
): HouseholdCheck["solarYearly"] {
  if (result.answer.answer !== "usable")
    return { shown: false, reason: `Solar is not Usable: ${result.answer.reason}` };
  const program: DocProgramId = "dc-solar-for-all";
  const parts: IncomePart[] = [];
  for (const source of sources) {
    const usable = source.papers.filter((w) => result.labels.get(w.paper.id)?.label === "usable");
    const latest =
      source.kind === "social_security"
        ? chosenLetter({ ...source, papers: usable })
        : usable.sort(latestFirst)[0];
    if (!latest) break;
    const rule = ruleFor(ctx, latest, program);
    const stub = latest.paper.kind === "pay_stub";
    const read = valueOf(latest, "frequency");
    // A letter's amount counts only as a monthly amount.
    const frequency: PayFrequency | null = stub ? read : read === "monthly" ? "monthly" : null;
    const amount = stub ? valueOf(latest, "gross") : valueOf(latest, "monthlyAmount");
    // The rule decides whether a frequency has a published multiplier; annualize() applies it.
    if (
      !rule ||
      !frequency ||
      amount === null ||
      rule.terms.yearly?.perYear[frequency] !== periodsPerYear(frequency)
    )
      break;
    parts.push(
      incomePart(
        source.memberId,
        stub ? (employerOf(latest) ?? "Pay") : "Social Security",
        amount,
        frequency,
      ),
    );
  }
  const everyone = people(ctx, sources).every((p) => sources.some((s) => s.memberId === p.id));
  if (!sources.length || parts.length < sources.length || !everyone) {
    const letter = householdLetter(ctx, program, result.labels, new Set());
    const b = letter && benefitOf(letter);
    return {
      shown: false,
      reason: b
        ? `Solar accepts the ${benefitNames[b]} letter without pay papers, so there is no yearly figure.`
        : "Not every earner has a paper Solar can turn into a yearly figure.",
    };
  }
  return { shown: true, dollars: parts.reduce((s, p) => s + p.annual, 0), parts };
}
