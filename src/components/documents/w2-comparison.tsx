import Link from "next/link";
import { ArrowRight } from "lucide-react";
import type { Household } from "@/lib/engine";
import { docPrograms, ruleById } from "@/lib/documents/rules";
import type { HouseholdCheck } from "@/lib/documents/types";
import { AnswerTag } from "./answer";
import { sourceDate } from "./rule-source";

/**
 * One sample W-2 and what four programs make of it, straight from the
 * checker's labels for HH-0058's W-2. Each answer carries its source and date.
 */
export default function W2Comparison({ check, household }: { check: HouseholdCheck | null; household?: Household }) {
  const w2 = check?.papers.find((p) => p.kind === "w2");
  if (!check || !w2) return null;
  return (
    <section className="card doc-w2" aria-labelledby="doc-w2-title">
      <div className="doc-panel-head">
        <div>
          <h3 id="doc-w2-title">One W-2, four answers</h3>
          <p className="doc-hint">
            The same 2025 W-2 from {household?.id ?? check.householdId}, checked against each program&apos;s published
            papers list.
          </p>
        </div>
        <Link className="doc-open-link" href={`/app/households/${check.householdId}?tab=documents`}>
          Open {check.householdId} <ArrowRight size={13} aria-hidden="true" />
        </Link>
      </div>
      <ul className="doc-w2-list">
        {docPrograms.map((p) => {
          const a = w2.answers[p.id];
          const rule = ruleById(a.ruleIds[0]);
          return (
            <li key={p.id}>
              <div className="doc-answer-row">
                <span className="doc-program-name">
                  {p.short}
                  {p.referenceOnly && <span className="doc-reference-tag">Reference only</span>}
                </span>
                <AnswerTag answer={a.label} small />
              </div>
              {p.note && <p className="doc-reference-note">{p.note}</p>}
              <p>{a.reason}</p>
              {rule.quote && a.label === "not_usable" && <blockquote className="doc-inline-quote">“{rule.quote}”</blockquote>}
              <p className="doc-source-line">
                <a href={rule.url} target="_blank" rel="noreferrer">
                  {rule.sourceTitle}
                  <span className="sr-only"> (opens in a new tab)</span>
                </a>{" "}
                · {sourceDate(rule)}
                {rule.caveat ? ` · ${rule.caveat}` : ""}
              </p>
              {rule.conflict && <p className="doc-conflict">Conflict: {rule.conflict}</p>}
            </li>
          );
        })}
      </ul>
    </section>
  );
}
