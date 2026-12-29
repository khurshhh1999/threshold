import {
  count,
  dayNumber,
  expectedPaydays,
  firstDayWithin,
  fitsFrequency,
  formatDate,
  formatDates,
  frequencyFromWords,
  listWords,
  payFrequencies,
  paydaysEndingAt,
  runEndingAtLatest,
  sameEmployer,
  yearOf,
} from "./dates";
import {
  benefitOf,
  counted,
  datedStub,
  describe,
  employerOf,
  fieldNames,
  isCurrent,
  stubDate,
  valueOf,
  type Working,
} from "./papers";
import { goodForm, plainView, ruleFor, settledFrequency, type Context } from "./labels";
import { chosenLetter, currentEmployer, people, type ProgramResult, type Source } from "./programs";
import { docPrograms, paperRule, ruleById, zeroIncome } from "./rules";
import type { PayFrequency } from "../extraction";
import type { DocProgramId, IsoDate, NeedItem, NeedPart, ZeroIncomeForm } from "./types";

/**
 * Step 4: what is still needed, one item per job or person, each part saying
 * which programs want it. Nothing is asked for a program that is already
 * Usable, or that a person can settle now.
 */

const LEAD: DocProgramId = "dc-lead-reduction";
const short = (id: DocProgramId) => docPrograms.find((p) => p.id === id)!.short;
const inOrder = (ids: Iterable<DocProgramId>) => {
  const set = new Set(ids);
  return docPrograms.map((p) => p.id).filter((id) => set.has(id));
};
const forPrograms = (ids: DocProgramId[]) => listWords(ids.map(short));
const sentence = (heading: string, parts: NeedPart[]) =>
  `${heading}: ${parts.map((p) => (p.programs.length ? `${p.text}, for ${forPrograms(p.programs)}` : p.text)).join("; ")}.`;

class Parts {
  private list: NeedPart[] = [];
  add(text: string, programs: Iterable<DocProgramId>, dates?: IsoDate[]) {
    const ids = inOrder(programs);
    if (!ids.length) return;
    const same = this.list.find((p) => p.text === text);
    if (same) same.programs = inOrder([...same.programs, ...ids]);
    else this.list.push({ text, programs: ids, ...(dates && { dates }) });
  }
  get all() {
    return this.list;
  }
}

/** The most paydays a window of `days` can hold at this frequency, so a request for that many stubs spans it. */
function span(frequency: PayFrequency, days: number) {
  if (frequency === "weekly" || frequency === "biweekly")
    return Math.floor((days - 1) / (frequency === "weekly" ? 7 : 14)) + 1;
  return { semimonthly: 3, monthly: 2, annual: 1 }[frequency];
}

/**
 * "a 2026 Social Security award letter", dated when a program wanting it limits
 * the letter's age. Early in a year that limit reaches back into last year, so
 * the year is then named only for a program whose rule asks for it.
 */
function socialSecurityLetter(ctx: Context, programs: DocProgramId[]) {
  const terms = programs.flatMap((p) => {
    const rule = ctx.rules.find(
      (r) =>
        r.role === "paper" &&
        r.program === p &&
        r.paper === "benefit_letter" &&
        !!r.benefits?.includes("SOCIAL_SECURITY") &&
        r.outcome === "accepted",
    );
    return rule?.role === "paper" ? [rule.terms] : [];
  });
  const days = terms.flatMap((t) => t.age?.bands.find((b) => b.label === "usable")?.withinDays ?? []);
  const year = yearOf(ctx.reviewDate);
  if (!days.length) return `a ${year} Social Security award letter`;
  const since = firstDayWithin(Math.min(...days), ctx.reviewDate);
  const yearMatters = yearOf(since) === year || terms.some((t) => t.calendarYear);
  return `a ${yearMatters ? `${year} ` : ""}Social Security award letter dated ${formatDate(since)} or later`;
}

/** Pay frequencies the job's pay dates and clear printed words both allow. */
function possibleFrequencies(source: Source) {
  const stubs = source.papers.filter((w) => w.paper.kind === "pay_stub" && counted(w));
  const dates = [...new Set(stubs.filter(datedStub).map((w) => stubDate(w)!))];
  const printed = stubs
    .map((w) => frequencyFromWords(w.values.frequency?.evidence ?? ""))
    .filter((f) => f && f !== "ambiguous");
  return payFrequencies.filter(
    (f) => (dates.length < 2 || fitsFrequency(dates, f)) && printed.every((p) => p === f),
  );
}

/** "both pages of the pay stub paid 11 Dec 2026, with the gross pay readable". */
function copyText(w: Working) {
  const page = valueOf(w, "page");
  const undated = w.paper.kind === "pay_stub" && !stubDate(w);
  const what = undated ? "pay stub whose pay date can't be read" : describe(w, false);
  const lead =
    page && page.number < page.of
      ? `${page.of === 2 ? "both" : `all ${page.of}`} pages of the ${what}`
      : `a clear copy of the ${what}`;
  const complete = w.result.checks.find((c) => c.id === "complete");
  const unread = (complete?.fields ?? []).filter(
    (f) => f !== "page" && valueOf(w, f) === null && !(undated && f === "payDate"),
  );
  return unread.length ? `${lead}, with ${listWords(unread.map((f) => fieldNames[f]))} readable` : lead;
}

function jobItem(
  ctx: Context,
  source: Source,
  wants: DocProgramId[],
  results: Record<DocProgramId, ProgramResult>,
) {
  const parts = new Parts();
  // With no current stub, the item's sentence asks for stubs once for every program; the parts keep the split.
  let stubsWanted: string | null = null;
  let householdStubsWanted: string | undefined;
  const stubTexts = new Set<string>();
  const window = `from ${formatDate(ctx.windowStart)} to ${formatDate(ctx.reviewDate)}`;
  const stubRule = (p: DocProgramId) => paperRule(p, "pay_stub", null, ctx.rules);
  const W = wants.filter((p) => stubRule(p).terms.windowDays);
  const R = wants.filter((p) => stubRule(p).terms.consecutive);
  const C = wants.filter((p) => !W.includes(p) && !R.includes(p));
  const minRun = R.length ? stubRule(R[0]).terms.consecutive!.min : 0;
  const present = source.papers.filter(datedStub).sort((a, b) => stubDate(a)!.localeCompare(stubDate(b)!));
  const current = present.some(isCurrent);
  const label = (p: DocProgramId, w: Working) => results[p].labels.get(w.paper.id)?.label;
  const incomplete = (w: Working) => w.result.checks.some((c) => c.state === "incomplete");

  // Dates each program wants from this job, where they can be worked out.
  const wanted = new Map<DocProgramId, Set<IsoDate>>();
  const want = (p: DocProgramId, d: IsoDate) => wanted.set(p, new Set([...(wanted.get(p) ?? []), d]));
  const presentDates = present.map((w) => stubDate(w)!);
  // Dates are named only from a pay frequency nobody doubts.
  const frequency = settledFrequency(ctx, source.papers[0].paper);
  const have = new Map<DocProgramId, IsoDate[]>();

  if (current) {
    for (const p of W) {
      if (!frequency) {
        parts.add(`a pay stub for every payday ${window}`, [p]);
        continue;
      }
      for (const d of expectedPaydays(presentDates, frequency, ctx.windowStart, ctx.reviewDate)) want(p, d);
    }
    for (const p of C) {
      const latest = present.filter(isCurrent).at(-1);
      if (latest) want(p, stubDate(latest)!);
    }
    for (const p of R) {
      const latest = present.at(-1)!;
      const dates = present
        .filter((w) => sameEmployer(employerOf(w), employerOf(latest)))
        .map((w) => stubDate(w)!);
      // Stubs from another employer don't fill Lead's run.
      have.set(p, dates);
      if (frequency) for (const d of paydaysEndingAt(dates, frequency, stubDate(latest)!, minRun)) want(p, d);
      else {
        const run = runEndingAtLatest(dates);
        for (const d of dates.slice(-run)) want(p, d);
        if (run < minRun)
          parts.add(
            `${count(minRun - run)} more pay stub${minRun - run === 1 ? "" : "s"} in a row before the one paid ${formatDate(dates.at(-run))}`,
            [p],
          );
      }
    }

    // Stubs that are here but can't be read in full.
    for (const w of source.papers.filter((x) => counted(x) && x.paper.kind !== "employment_verification")) {
      if (!incomplete(w)) continue;
      const d = stubDate(w);
      const programs = wants.filter((p) => {
        if (label(p, w) !== "more_needed") return false;
        if (w.paper.kind !== "pay_stub" || !d) return true;
        return wanted.get(p)?.has(d) ?? false;
      });
      parts.add(copyText(w), programs);
    }

    // Paydays with no stub at all, grouped by the programs that want them.
    const missing = new Map<IsoDate, DocProgramId[]>();
    for (const [p, dates] of wanted)
      for (const d of dates)
        if (!(have.get(p) ?? presentDates).includes(d))
          missing.set(d, inOrder([...(missing.get(d) ?? []), p]));
    const groups = new Map<string, IsoDate[]>();
    for (const [d, ps] of missing) groups.set(ps.join(","), [...(groups.get(ps.join(",")) ?? []), d]);
    const ordered = [...groups.entries()].sort((a, b) =>
      [...b[1]]
        .sort()
        .at(-1)!
        .localeCompare([...a[1]].sort().at(-1)!),
    );
    for (const [key, dates] of ordered) {
      const ps = key.split(",") as DocProgramId[];
      const sorted = [...dates].sort();
      const text =
        sorted.length === 1
          ? `the pay stub paid ${formatDate(sorted[0])}`
          : ps.length === 1 && ps[0] === LEAD
            ? `${count(sorted.length)} more pay stubs in a row, paid ${formatDates(sorted)}`
            : `the pay stubs paid ${formatDates(sorted)}`;
      parts.add(text, ps, sorted);
    }
  } else {
    // No current stub: the schedule since the last one isn't known, so no dates are named.
    const since = `paid on or after ${formatDate(ctx.windowStart)}`;
    const stubs = (text: string, programs: DocProgramId[]) => {
      stubTexts.add(text);
      parts.add(text, programs);
    };
    if (W.length) stubs(`a pay stub for every payday ${window}`, W);
    if (C.length) stubs(`the most recent pay stub, ${since}`, C);
    if (R.length) stubs(`the ${count(minRun)} most recent pay stubs in a row`, R);
    // One line for the household: enough recent stubs in a row for every program, and never fewer than one needs.
    const windowDays = W.length ? stubRule(W[0]).terms.windowDays! : 0;
    const n = Math.max(R.length ? minRun : 0, W.length && frequency ? span(frequency, windowDays) : 0, 1);
    const dated = W.length || C.length;
    stubsWanted =
      W.length && !frequency
        ? `a pay stub for every payday ${window}${R.length ? `, and the ones before them to make ${count(minRun)} in a row` : ""}`
        : n === 1
          ? `the most recent pay stub${dated ? `, ${since}` : ""}`
          : `the ${count(n)} most recent pay stubs in a row${dated ? `, the newest ${since}` : ""}`;
    const real = (ids: DocProgramId[]) => ids.filter((id) => !docPrograms.find((p) => p.id === id)!.referenceOnly);
    const rw = real(W), rr = real(R), rc = real(C);
    const run = rr.length ? stubRule(rr[0]).terms.consecutive!.min : 0;
    const needed = Math.max(run, rw.length && frequency ? span(frequency, windowDays) : 0, 1);
    const recent = rw.length || rc.length;
    householdStubsWanted = rw.length && !frequency
      ? `a pay stub for every payday ${window}${rr.length ? `, and the ones before them to make ${count(run)} in a row` : ""}`
      : needed === 1 ? `the most recent pay stub${recent ? `, ${since}` : ""}`
      : `the ${count(needed)} most recent pay stubs in a row${recent ? `, the newest ${since}` : ""}`;
    for (const w of source.papers.filter((x) => counted(x) && x.paper.kind === "w2" && incomplete(x)))
      parts.add(
        copyText(w),
        wants.filter((p) => label(p, w) === "more_needed"),
      );
  }

  // Lead's Employment Verification Form.
  if (wants.includes(LEAD)) {
    const formRule = paperRule(LEAD, "employment_verification", null, ctx.rules);
    const needsForm =
      stubRule(LEAD).terms.consecutive?.needsForm ||
      paperRule(LEAD, "w2", null, ctx.rules).terms.pastYears?.needsForm;
    const employer = currentEmployer(source);
    const { form, near, otherEmployer } = goodForm(ctx, source.papers[0].paper, employer, LEAD, plainView());
    const anyForm = source.papers.some((w) => w.paper.kind === "employment_verification" && counted(w));
    // A form naming a close match is for a person to check, not to send again.
    if (formRule.outcome === "supporting" && needsForm && !form && !near)
      parts.add(
        otherEmployer
          ? "the first page of the Employment Verification Form, filled in by this employer"
          : anyForm
            ? "a clear copy of the first page of the Employment Verification Form"
            : "the first page of the Employment Verification Form",
        [LEAD],
      );
  }

  if (!parts.all.length) return null;
  const person = people(ctx, [source]).find((p) => p.id === source.memberId)!;
  const heading =
    currentEmployer(source) ?? `${person.name}, job ${(source.jobId ?? "").toUpperCase() || "A"}`;
  const asked = [
    ...(stubsWanted ? [stubsWanted] : []),
    ...parts.all.filter((p) => !stubTexts.has(p.text)).map((p) => p.text),
  ];
  const item: NeedItem = {
    ...(householdStubsWanted && { householdStubsWanted }),
    id: `job-${source.key}`,
    kind: "pay_stubs",
    text: stubsWanted
      ? `${heading}: ${asked.length > 1 ? `${asked.slice(0, -1).join(", ")}, and ${asked.at(-1)}` : asked[0]}.`
      : sentence(heading, parts.all),
    programs: inOrder(parts.all.flatMap((p) => p.programs)),
    parts: parts.all,
    memberId: source.memberId,
    ...(source.jobId && { jobId: source.jobId }),
  };
  return item;
}

function socialSecurityItem(
  ctx: Context,
  source: Source,
  wants: DocProgramId[],
  results: Record<DocProgramId, ProgramResult>,
) {
  const parts = new Parts();
  const letter = chosenLetter(source);
  if (!letter)
    for (const w of source.papers)
      if (w.result.checks.some((c) => c.state === "incomplete")) parts.add(copyText(w), wants);
  if (letter)
    for (const p of wants) {
      const rule = ruleFor(ctx, letter, p);
      if (!rule || rule.outcome !== "accepted") continue;
      const label = results[p].labels.get(letter.paper.id)?.label;
      if (label === "usable") continue;
      if (
        letter.result.checks.some(
          (c) => c.state === "incomplete" && c.fields.some((f) => rule.terms.uses.includes(f)),
        )
      )
        parts.add(copyText(letter), [p]);
      const date = valueOf(letter, "letterDate");
      const usableDays = rule.terms.age?.bands.find((b) => b.label === "usable")?.withinDays;
      if (usableDays && date && dayNumber(date, ctx.reviewDate) > usableDays)
        parts.add(
          `a Social Security award letter dated on or after ${formatDate(firstDayWithin(usableDays, ctx.reviewDate))}`,
          [p],
        );
      const year = yearOf(ctx.reviewDate);
      if (rule.terms.calendarYear && valueOf(letter, "benefitYear") !== year)
        parts.add(`a Social Security statement for ${year}`, [p]);
    }
  if (!parts.all.length) return null;
  const person = people(ctx, [source]).find((p) => p.id === source.memberId)!;
  const item: NeedItem = {
    id: `ss-${source.key}`,
    kind: "social_security",
    text: sentence(`${person.name}, Social Security`, parts.all),
    programs: inOrder(parts.all.flatMap((p) => p.programs)),
    parts: parts.all,
    memberId: source.memberId,
  };
  return item;
}

export function stillNeeded(
  ctx: Context,
  sources: Source[],
  results: Record<DocProgramId, ProgramResult>,
): NeedItem[] {
  const items: NeedItem[] = [];
  const noPapers = !ctx.working.length;
  // Lead is reference only: it joins once the household has given something Lead looks at, or nothing at all.
  const leadInPlay = ctx.working.some((w) => {
    if (!counted(w)) return false;
    const outcome = ruleFor(ctx, w, LEAD)?.outcome;
    return outcome === "accepted" || outcome === "supporting" || outcome === "more_needed";
  });
  // Programs a person can settle now (line 1) need nothing sent.
  const needy = docPrograms
    .map((p) => results[p.id].answer)
    .filter((a) => a.answer !== "usable" && a.line !== 1)
    .filter((a) => a.program !== LEAD || leadInPlay || noPapers)
    .map((a) => a.program);
  const window = `from ${formatDate(ctx.windowStart)} to ${formatDate(ctx.reviewDate)}`;
  const income = sources.filter((s) => s.kind !== "benefit");

  // Pay dates and printed words that fit no pay frequency: only the employer can say how often they pay.
  for (const source of income) {
    if (source.kind !== "job" || possibleFrequencies(source).length) continue;
    const programs = docPrograms
      .map((p) => results[p.id].answer)
      .filter((a) => a.answer !== "usable" && (a.program !== LEAD || leadInPlay))
      .map((a) => a.program);
    if (!programs.length) continue;
    const parts: NeedPart[] = [
      { text: "a letter from the employer stating how often they are paid", programs },
    ];
    const person = people(ctx, [source]).find((p) => p.id === source.memberId)!;
    items.push({
      id: `frequency-${source.key}`,
      kind: "pay_frequency",
      text: sentence(currentEmployer(source) ?? `${person.name}'s employer`, parts),
      programs,
      parts,
      memberId: source.memberId,
      ...(source.jobId && { jobId: source.jobId }),
    });
  }
  if (!needy.length) return items;

  // Benefit letters that can't be read in full.
  for (const w of ctx.working) {
    if (w.paper.kind !== "benefit_letter" || !counted(w) || benefitOf(w) === "SOCIAL_SECURITY") continue;
    const programs = needy.filter((p) => {
      const rule = ruleFor(ctx, w, p);
      if (!rule) return true;
      return (
        rule.outcome === "accepted" &&
        w.result.checks.some(
          (c) => c.state === "incomplete" && c.fields.some((f) => rule.terms.uses.includes(f)),
        )
      );
    });
    if (!programs.length) continue;
    const person = people(ctx, sources).find((p) => p.id === w.paper.memberId)!;
    const parts: NeedPart[] = [{ text: copyText(w), programs }];
    items.push({
      id: `letter-${w.paper.id}`,
      kind: "benefit_letter",
      text: sentence(person.name, parts),
      programs,
      parts,
      memberId: w.paper.memberId,
    });
  }

  if (!income.length) {
    const forms: ZeroIncomeForm[] = needy.map((program) => {
      const zero = zeroIncome[program];
      const referenceOnly = docPrograms.find((p) => p.id === program)!.referenceOnly;
      if (zero.ruleId === null) return { program, form: null, ruleId: null, referenceOnly, note: zero.note };
      const rule = ruleById(zero.ruleId, ctx.rules);
      return {
        program,
        form: rule.role === "zero_income" ? rule.form : null,
        ruleId: zero.ruleId,
        referenceOnly,
      };
    });
    const parts: NeedPart[] = [
      {
        text: `If yes: a pay stub for every payday ${window}, or ${socialSecurityLetter(ctx, needy)}`,
        programs: needy,
      },
      ...forms.map((f) => ({
        text: `If no, for ${short(f.program)}${f.referenceOnly ? " (reference only)" : ""}: ${f.form ?? "no published form, so a person decides"}`,
        programs: [f.program],
      })),
    ];
    items.push({
      id: "income-or-zero",
      kind: "income_or_zero",
      text: `Is there any income in the household? If yes, income papers. If no, ${
        forms.length > 1
          ? "each program's zero-income form"
          : forms[0].form
            ? `${short(forms[0].program)}'s zero-income form`
            : "a person confirms it with the household"
      }.`,
      programs: needy,
      parts,
      zeroIncomeForms: forms,
    });
    return items;
  }

  for (const person of people(ctx, sources)) {
    if (income.some((s) => s.memberId === person.id)) continue;
    const theirs = sources.filter((s) => s.memberId === person.id);
    const programs = needy.filter((p) => !theirs.some((s) => results[p].covers(s)));
    if (!programs.length) continue;
    const parts: NeedPart[] = [
      { text: `a pay stub for every payday ${window}, or ${socialSecurityLetter(ctx, programs)}`, programs },
    ];
    items.push({
      id: `person-${person.id}`,
      kind: "member_income",
      text: `${sentence(person.name, parts)} If ${person.name} has no income, a person confirms it with the household.`,
      programs,
      parts,
      memberId: person.id,
    });
  }

  for (const source of income) {
    const wants = needy.filter((p) => !results[p].covers(source));
    if (!wants.length) continue;
    const item =
      source.kind === "job"
        ? jobItem(ctx, source, wants, results)
        : socialSecurityItem(ctx, source, wants, results);
    if (item) items.push(item);
  }
  return items;
}
