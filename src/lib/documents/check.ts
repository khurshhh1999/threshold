import { money, type Household } from "../engine";
import { firstDayWithin } from "./dates";
import { crossChecks } from "./crosschecks";
import { benefitOf, effectiveValues, paperChecks, validateAction, type Working } from "./papers";
import type { Context } from "./labels";
import {
  answerProgram,
  confirm,
  incomeSources,
  liheapWindow,
  solarYearly,
  type ProgramResult,
} from "./programs";
import { stillNeeded } from "./requests";
import { householdItems } from "./wording";
import {
  docPrograms,
  documentRules,
  paperRule,
  policy,
  rulesVersion,
  type DocumentRule,
} from "./rules";
import type {
  Answer,
  DocProgramId,
  HouseholdCheck,
  IsoDate,
  Packet,
  PaperAnswer,
  PersonAction,
  QueueStatus,
} from "./types";

/**
 * The document checker. Pure: the same packet, date, actions and rules give
 * the same result. The review date is an input too: every age, window and year
 * is counted from it. It reads the stored reading plus a caseworker's actions,
 * never the printed paper, and never anything a paper's text asks for.
 *
 *   papers.ts    values and checks for each paper, and validation
 *   labels.ts    how each program labels each paper
 *   programs.ts  one answer per program, income confirmation, program figures
 *   requests.ts  what is still needed
 *   dates.ts     dates, money and pay schedules
 */

export {
  addDays,
  dayNumber,
  daysBetween,
  expectedPaydays,
  fitsFrequency,
  formatCents,
  formatDate,
  runEndingAtLatest,
} from "./dates";
export { validateAction, validateValue } from "./papers";
export type {
  CheckId,
  CheckState,
  Confirmation,
  EffectiveValue,
  HouseholdCheck,
  IncomePart,
  NeedItem,
  NeedPart,
  PaperAnswer,
  PaperCheck,
  PaperResult,
  ProgramAnswer,
  Withheld,
  ZeroIncomeForm,
} from "./types";

export type CheckOptions = {
  rules?: DocumentRule[];
  /** Saved state: income confirmed or request approved. */
  done?: boolean;
};

export function checkHousehold(
  household: Household,
  packet: Packet,
  reviewDate: IsoDate,
  actions: PersonAction[] = [],
  options: CheckOptions = {},
): HouseholdCheck {
  const rules = options.rules ?? documentRules;
  // An action that can't apply to this packet changes nothing.
  const valid = actions.filter((a) => validateAction(packet, a, reviewDate, actions) === null);
  const windowDays =
    paperRule("dc-liheap", "pay_stub", null, rules).terms.windowDays ?? policy.liheapWindowDays;

  // Papers are worked through in a fixed order, so the order they were given in never changes a result.
  const ordered = [...packet.papers].sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
  const working: Working[] = ordered.map((paper) => {
    const reading = packet.readings.find((r) => r.paperId === paper.id);
    const { values, shown, invalid } = effectiveValues(paper, reading?.fields, valid);
    return {
      paper,
      reviewDate,
      values,
      result: {
        paperId: paper.id,
        kind: paper.kind,
        memberId: paper.memberId,
        ...(paper.jobId && { jobId: paper.jobId }),
        values: shown,
        checks: paperChecks(paper, values, invalid, packet, reviewDate, valid),
        answers: {} as Record<DocProgramId, PaperAnswer>,
      },
    };
  });
  crossChecks(working);

  const ctx: Context = { packet, rules, working, reviewDate, windowStart: firstDayWithin(windowDays, reviewDate) };
  const sources = incomeSources(working);
  const results = Object.fromEntries(
    docPrograms.map((p) => [p.id, answerProgram(ctx, p.id, sources)]),
  ) as Record<DocProgramId, ProgramResult>;
  for (const w of working)
    for (const p of docPrograms) w.result.answers[p.id] = results[p.id].labels.get(w.paper.id)!;
  const programs = docPrograms.map((p) => results[p.id].answer);
  const { confirmation, byPerson } = confirm(ctx, sources, Object.values(results));

  const onRecord = household.benefits
    .filter((b) => !working.some((w) => w.paper.kind === "benefit_letter" && benefitOf(w) === b))
    .map((benefit) => ({ benefit, text: "On record, no letter here" }));

  const notice =
    confirmation.allowed && household.income !== null && Math.abs(confirmation.annual - household.income) > 20
      ? {
          recorded: household.income,
          shown: confirmation.annual,
          text: `Recorded income ${money(household.income)} doesn't match the ${money(confirmation.annual)} these papers show.`,
        }
      : undefined;

  const needed = stillNeeded(ctx, sources, results);
  const needsPerson = programs.some((p) => p.line === 1) || byPerson;
  let queue: QueueStatus = options.done
    ? "Done"
    : needsPerson
      ? "Needs a person"
      : confirmation.allowed
        ? "Ready to confirm"
        : "Request needed";
  // Nothing to ask the household for and nothing to confirm: a person has to look. Lead's own list is staff reference only.
  if (queue === "Request needed" && !householdItems(needed).length) queue = "Needs a person";

  return {
    householdId: packet.householdId,
    rulesVersion,
    reviewDate,
    papers: packet.papers.map((p) => working.find((w) => w.paper === p)!.result),
    programs,
    liheapWindow: liheapWindow(ctx, results["dc-liheap"], sources),
    solarYearly: solarYearly(ctx, results["dc-solar-for-all"], sources),
    stillNeeded: needed,
    confirmation,
    onRecord,
    ...(notice && { notice }),
    queue,
  };
}

/** Answers as the brief writes them: LIHEAP / Efficiency / Solar / Lead. */
export function answerCodes(check: HouseholdCheck) {
  const code: Record<Answer, string> = {
    usable: "U",
    more_needed: "M",
    not_usable: "N",
    ask: "A",
    missing: "X",
  };
  return docPrograms.map((p) => code[check.programs.find((x) => x.program === p.id)!.answer]).join("/");
}
