"use client";
import { useState } from "react";
import { Lock } from "lucide-react";
import { DashboardButton, DashboardConfirmDialog } from "@/components/block/dashboard-shell";
import { formatDate } from "@/lib/documents/dates";
import { money, type Household } from "@/lib/engine";
import { changeText, nextStatus, type HouseholdDocs } from "@/lib/documents/store";
import type { HouseholdCheck } from "@/lib/documents/types";

type Props = {
  household: Household;
  check: HouseholdCheck;
  docs: HouseholdDocs;
  /** Why it can't be confirmed now; empty when it can. */
  blocked: string[];
  canAct: boolean;
  onConfirm: () => void;
};

/**
 * Confirming income. The figure is the checker's: the sum shown is the sum
 * saved. Eligibility is then worked out again by Threshold's existing rules.
 */
export default function ConfirmPanel({ household, check, docs, blocked, canAct, onConfirm }: Props) {
  const [open, setOpen] = useState(false);
  const c = check.confirmation;

  if (docs.confirmed) {
    const changes = docs.confirmed.changes;
    return (
      <section className="card doc-panel" aria-labelledby="doc-confirm-title">
        <h3 id="doc-confirm-title">Income confirmed</h3>
        <p className="doc-done" role="status">
          <Lock size={13} aria-hidden="true" /> {money(docs.confirmed.annual)} a year, confirmed on{" "}
          {formatDate(docs.confirmed.at.slice(0, 10))} and saved to the household&apos;s facts with its source. Changes
          to these papers are locked.
        </p>
        <h4>What changed in eligibility</h4>
        {changes.length ? (
          <ul className="doc-changes">
            {changes.map((x) => (
              <li key={x.program}>{changeText(x)}</li>
            ))}
          </ul>
        ) : (
          <p className="doc-hint">No program&apos;s eligibility changed.</p>
        )}
      </section>
    );
  }

  return (
    <section className="card doc-panel" aria-labelledby="doc-confirm-title">
      <div className="doc-panel-head">
        <div>
          <h3 id="doc-confirm-title">Confirm income</h3>
          <p className="doc-hint">Only from current pay stubs or a 2026 Social Security letter, never from a W-2 or a benefit letter.</p>
        </div>
      </div>
      {c.allowed ? (
        <>
          <ul className="doc-sum">
            {c.parts.map((p, i) => (
              <li key={i}>{p.text}</li>
            ))}
          </ul>
          <p className="doc-total">
            Annual income: <strong>{money(c.annual)}</strong>
          </p>
          <p className="doc-hint">{c.label}</p>
          {c.notes?.map((n) => (
            <p key={n} className="doc-note">
              {n}
            </p>
          ))}
          {check.notice && (
            <p className="doc-warning" role="status">
              {check.notice.text} Confirming replaces the recorded figure with {money(check.notice.shown)}.
            </p>
          )}
          {blocked.length > 0 && (
            <ul className="doc-reasons">
              {blocked.map((r) => (
                <li key={r}>{r}</li>
              ))}
            </ul>
          )}
          {canAct && (
            <div className="doc-panel-actions">
              <DashboardButton variant="primary" size="md" disabled={blocked.length > 0} onClick={() => setOpen(true)}>
                Confirm income
              </DashboardButton>
            </div>
          )}
          <DashboardConfirmDialog
            open={open}
            onOpenChange={setOpen}
            title={`Confirm ${money(c.annual)} as this household's annual income?`}
            description={
              <span className="documents-dialog">
                This saves the income, its source and &quot;verified&quot; to the household&apos;s facts.{" "}
                {nextStatus(household.status) !== household.status
                  ? "The stage moves to docs verified. "
                  : "The stage stays as it is. "}
                Eligibility is worked out again. Changes to these papers are then locked.
              </span>
            }
            confirmLabel="Confirm income"
            onConfirm={() => {
              setOpen(false);
              onConfirm();
            }}
          />
        </>
      ) : (
        <>
          <p className="doc-hint">Income can&apos;t be confirmed from these papers yet:</p>
          <ul className="doc-reasons">
            {blocked.map((r) => (
              <li key={r}>{r}</li>
            ))}
          </ul>
        </>
      )}
    </section>
  );
}
