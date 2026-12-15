import { ExternalLink } from "lucide-react";
import { formatDate } from "@/lib/documents/dates";
import { ruleById, type DocumentRule } from "@/lib/documents/rules";

const months = [
  "January",
  "February",
  "March",
  "April",
  "May",
  "June",
  "July",
  "August",
  "September",
  "October",
  "November",
  "December",
];

/** A source date as precise as the source allows: a day, a month or a year. */
export function sourceDate(rule: Pick<DocumentRule, "sourceDate" | "sourceDateNote">) {
  const d = rule.sourceDate;
  if (!d) return rule.sourceDateNote ?? "No date recorded";
  if (/^\d{4}-\d{2}-\d{2}$/.test(d)) return formatDate(d);
  if (/^\d{4}-\d{2}$/.test(d)) return `${months[Number(d.slice(5)) - 1]} ${d.slice(0, 4)}`;
  return d;
}

/** Short source line: title and date, linked. */
export function SourceLine({ ruleId }: { ruleId: string }) {
  const rule = ruleById(ruleId);
  return (
    <span className="doc-source-line">
      <a href={rule.url} target="_blank" rel="noreferrer">
        {rule.sourceTitle}
        {rule.section ? `, section ${rule.section}` : ""}
        <ExternalLink size={11} aria-hidden="true" />
        <span className="sr-only"> (opens in a new tab)</span>
      </a>{" "}
      · {sourceDate(rule)}
    </span>
  );
}

/** Everything behind an answer: the rule, its quote, the source and its dates, caveats and conflicts. */
export function RuleDetail({ ruleId }: { ruleId: string }) {
  const rule = ruleById(ruleId);
  return (
    <div className="doc-rule">
      <p>{rule.reason}</p>
      {rule.quote && (
        <blockquote>
          <span className="sr-only">Quote from the source: </span>“{rule.quote}”
        </blockquote>
      )}
      <dl>
        <div>
          <dt>Source</dt>
          <dd>
            <a href={rule.url} target="_blank" rel="noreferrer">
              {rule.sourceTitle}
              {rule.section ? `, section ${rule.section}` : ""}
              <ExternalLink size={11} aria-hidden="true" />
              <span className="sr-only"> (opens in a new tab)</span>
            </a>
          </dd>
        </div>
        <div>
          <dt>Source date</dt>
          <dd>{sourceDate(rule)}</dd>
        </div>
        <div>
          <dt>Checked</dt>
          <dd>{formatDate(rule.checkedOn)}</dd>
        </div>
        <div>
          <dt>Confirmed by program staff</dt>
          <dd>No</dd>
        </div>
      </dl>
      {rule.caveat && <p className="doc-caveat">Caveat: {rule.caveat}</p>}
      {rule.conflict && <p className="doc-conflict">Conflict: {rule.conflict}</p>}
      <p className="doc-rule-id">Rule {rule.id}</p>
    </div>
  );
}
