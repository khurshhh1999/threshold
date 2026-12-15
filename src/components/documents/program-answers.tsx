import { ChevronRight } from "lucide-react";
import { formatCents, formatDate } from "@/lib/documents/dates";
import { benefitNames } from "@/lib/documents/papers";
import { docPrograms, programsWithoutRules } from "@/lib/documents/rules";
import type { BenefitProgram, HouseholdCheck, Paper } from "@/lib/documents/types";
import { categoricalBenefits, type Result } from "@/lib/engine";
import { AnswerTag, EligibilityBadge } from "./answer";
import { RuleDetail, SourceLine } from "./rule-source";

type Props = {
  check: HouseholdCheck;
  papers: Paper[];
  eligibility: Result[];
  confirmed: boolean;
};

/**
 * One answer per program from the checker, beside Threshold's existing
 * eligibility badge. They answer different questions, so they are labelled
 * apart: "Papers" is whether the papers count as evidence, "Eligibility" is
 * whether the household meets the program's rules.
 */
export default function ProgramAnswers({ check, papers, eligibility, confirmed }: Props) {
  const outcome = (id: string) => eligibility.find((r) => r.program.id === id)?.outcome;
  return (
    <section className="doc-col doc-programs" aria-labelledby="doc-programs-title">
      <h3 id="doc-programs-title">Program answers</h3>
      <p className="doc-hint">
        <b>Papers</b> says whether the papers count as evidence. <b>Eligibility</b> is Threshold&apos;s existing rules
        result. A household can have usable papers and still not be eligible.
      </p>
      <ul className="doc-program-list">
        {docPrograms.map((p) => {
          const a = check.programs.find((x) => x.program === p.id)!;
          const o = p.referenceOnly ? undefined : outcome(p.id);
          const note = o === "needs_info" ? benefitNote(check, papers, p.id, a.answer, confirmed) : null;
          return (
            <li key={p.id} className={p.referenceOnly ? "reference" : undefined}>
              <div className="doc-program-head">
                <h4>
                  {p.short}
                  <span className="doc-program-full">{p.name}</span>
                </h4>
              </div>
              <div className="doc-program-tags">
                <span className="doc-papers-tag">
                  <span className="doc-eligibility-label">Papers</span>
                  <AnswerTag answer={a.answer} />
                </span>
                {o && <EligibilityBadge outcome={o} />}
              </div>
              {p.note && <p className="doc-reference-note">{p.note}</p>}
              <p className="doc-reason">{a.reason}</p>
              {p.id === "dc-liheap" && check.liheapWindow.shown && (
                <p className="doc-figure">
                  Gross pay from {formatDate(check.liheapWindow.start)} to {formatDate(check.liheapWindow.end)}:{" "}
                  <b>{formatCents(check.liheapWindow.cents)}</b>. LIHEAP looks at 30 days, not a yearly figure.
                </p>
              )}
              {p.id === "dc-solar-for-all" && check.solarYearly.shown && (
                <p className="doc-figure">
                  Solar&apos;s published method: <b>{check.solarYearly.parts.map((x) => x.text).join(" + ")}</b>
                </p>
              )}
              {note && <p className="doc-note">{note}</p>}
              {a.ruleIds[0] && <SourceLine ruleId={a.ruleIds[0]} />}
              {a.ruleIds.length > 0 && (
                <details className="doc-details">
                  <summary>
                    <ChevronRight size={12} aria-hidden="true" /> Rule, quote and source
                  </summary>
                  {a.ruleIds.map((id) => (
                    <RuleDetail key={id} ruleId={id} />
                  ))}
                </details>
              )}
            </li>
          );
        })}
        {programsWithoutRules.map((p) => {
          const o = outcome(p.id);
          return (
            <li key={p.id} className="no-rules">
              <div className="doc-program-head">
                <h4>{p.short}</h4>
              </div>
              <div className="doc-program-tags">
                <span className="doc-papers-tag">
                  <span className="doc-eligibility-label">Papers</span>
                  <span className="doc-no-rules">{p.text}</span>
                </span>
                {o && <EligibilityBadge outcome={o} />}
              </div>
            </li>
          );
        })}
      </ul>
      {check.onRecord.length > 0 && (
        <div className="doc-on-record">
          <h4>Benefits on the household record</h4>
          <ul>
            {check.onRecord.map((b) => (
              <li key={b.benefit}>
                {b.benefit.replaceAll("_", " ")}: {b.text}
              </li>
            ))}
          </ul>
        </div>
      )}
    </section>
  );
}

/**
 * When a benefit letter is accepted as a paper but the existing badge still
 * says "needs info", say why plainly: the paper counts, and Threshold's
 * eligibility rules don't yet count that benefit by itself.
 */
function benefitNote(
  check: HouseholdCheck,
  papers: Paper[],
  program: string,
  answer: string,
  confirmed: boolean,
): string | null {
  const letters = check.papers.filter((r) => {
    const label = r.answers[program as keyof typeof r.answers]?.label;
    return r.kind === "benefit_letter" && (label === "usable" || label === "more_needed");
  });
  const benefits = [
    ...new Set(
      letters
        .map((r) => papers.find((p) => p.id === r.paperId))
        .flatMap((p) => (p?.kind === "benefit_letter" ? [p.printed.benefit] : [])),
    ),
    // Only benefits the existing rules never count. Others are read from the household record.
  ].filter(
    (b): b is BenefitProgram =>
      b !== "SOCIAL_SECURITY" && !(categoricalBenefits as readonly string[]).includes(b),
  );
  if (benefits.length) {
    const names = benefits.map((b) => benefitNames[b]).join(" or ");
    return answer === "usable"
      ? `The ${names} letter is accepted as a paper. Threshold's eligibility rules don't yet count ${names} by itself, so eligibility still says needs info.`
      : `Threshold's eligibility rules don't yet count ${names} by itself, so eligibility still says needs info.`;
  }
  if (answer === "usable" && !confirmed) return "Eligibility updates when a caseworker confirms income below.";
  return null;
}
