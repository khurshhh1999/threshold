"use client";
import { useEffect, useRef, useState } from "react";
import { Lock } from "lucide-react";
import { DashboardButton, DashboardConfirmDialog } from "@/components/block/dashboard-shell";
import { formatDate } from "@/lib/documents/dates";
import { money, type Household } from "@/lib/engine";
import { changeText, localDay, nextStatus, type HouseholdDocs } from "@/lib/documents/store";
import type { HouseholdCheck } from "@/lib/documents/types";

type Props = {
  household: Household;
  check: HouseholdCheck;
  docs: HouseholdDocs;
  /** Why it can't be confirmed now; empty when it can. */
  blocked: string[];
  canAct: boolean;
  /** Saves the figure the caseworker agreed to; returns why not, or null. */
  onConfirm: (shown: number) => string | null;
};

/**
 * Confirming income. The figure is the checker's: the sum shown is the sum
 * saved. Eligibility is then worked out again by Threshold's existing rules.
 */
export default function ConfirmPanel({ household, check, docs, blocked, canAct, onConfirm }: Props) {
  // The figure in the dialog is the figure confirmed: kept from when the dialog opened.
  const [shown, setShown] = useState<number | null>(null);
  const [error, setError] = useState<string | null>(null);
  const c = check.confirmation;
  const open = shown !== null;
  // Confirming replaces the button that had focus, so focus moves to the panel that says what was saved.
  const panel = useRef<HTMLElement>(null);
  const justConfirmed = useRef(false);
  const locked = !!docs.confirmed;
  useEffect(() => {
    if (!locked || !justConfirmed.current) return;
    justConfirmed.current = false;
    // After the closing dialog has tried to return focus to the button that is gone.
    const t = setTimeout(() => panel.current?.focus(), 250);
    return () => clearTimeout(t);
  }, [locked]);

  if (docs.confirmed) {
    const changes = docs.confirmed.changes;
    return (
      <section ref={panel} id="doc-confirm" tabIndex={-1} className="card doc-panel" aria-labelledby="doc-confirm-title">
        <h3 id="doc-confirm-title">Income confirmed</h3>
        <p className="doc-done" role="status">
          <Lock size={13} aria-hidden="true" /> {money(docs.confirmed.annual)} a year, confirmed on{" "}
          {formatDate(localDay(docs.confirmed.at))} and saved to the household&apos;s facts with its source. Changes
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
    <section id="doc-confirm" tabIndex={-1} className="card doc-panel" aria-labelledby="doc-confirm-title">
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
              <DashboardButton
                variant="primary"
                size="md"
                disabled={blocked.length > 0}
                onClick={() => {
                  setError(null);
                  setShown(c.annual);
                }}
              >
                Confirm income
              </DashboardButton>
            </div>
          )}
          {error && (
            <p className="doc-error" role="alert">
              {error}
            </p>
          )}
          <DashboardConfirmDialog
            open={open}
            onOpenChange={(o) => {
              if (!o) setShown(null);
            }}
            title={`Confirm ${money(shown ?? c.annual)} as this household's annual income?`}
            description={
              <span className="documents-dialog">
                This saves the income, its source and &quot;verified&quot; to the household&apos;s facts.{" "}
                {nextStatus(household.status) !== household.status
                  ? "The stage moves to docs verified. "
                  : "The stage stays as it is. "}
                Eligibility is worked out again. Changes to these papers are then locked. A confirmed income can only be
                cleared here with Reset data in Settings.
              </span>
            }
            confirmLabel="Confirm income"
            onConfirm={() => {
              const figure = shown;
              setShown(null);
              if (figure === null) return;
              const e = onConfirm(figure);
              justConfirmed.current = !e;
              setError(e);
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
