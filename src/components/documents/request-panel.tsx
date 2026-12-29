"use client";
import { useState } from "react";
import { Sparkles } from "lucide-react";
import { DashboardButton } from "@/components/block/dashboard-shell";
import { formatDate } from "@/lib/documents/dates";
import { docPrograms } from "@/lib/documents/rules";
import { localDay, type ApprovalStatus, type HouseholdDocs } from "@/lib/documents/store";
import type { HouseholdCheck } from "@/lib/documents/types";
import { buildRequestTemplate } from "@/lib/documents/wording";

type Draft = { signature: string; itemIds: string[]; text: string; source: "template" | "claude" };

type Props = {
  householdId: string;
  check: HouseholdCheck;
  docs: HouseholdDocs;
  approval: ApprovalStatus;
  /** Why approving isn't possible now, or null. */
  blocked: string | null;
  canAct: boolean;
  onApprove: (draft: Draft) => string | null;
};

const shortName = (id: string) => docPrograms.find((p) => p.id === id)?.short ?? id;

/**
 * One request for everything still needed. Code builds the list and the
 * template; Claude may word it, and that wording is used only while it
 * matches exactly what is needed now. Approving saves it and sends nothing.
 */
export default function RequestPanel({ householdId, check, docs, approval, blocked, canAct, onApprove }: Props) {
  const template = buildRequestTemplate(check);
  const [worded, setWorded] = useState<{ text: string; signature: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  // Claude's wording counts only while it was made for exactly these items.
  const useClaude = !!worded && worded.signature === template.signature;
  const text = useClaude ? worded!.text : template.text;
  const stale = !!worded && !useClaude;
  const lines = template.items.flatMap((i) => i.lines.filter((l) => l.programs.length));
  const leadOnly = lines.length > 0 && lines.every((l) => l.referenceOnly);

  const word = async () => {
    setBusy(true);
    setMessage(null);
    try {
      const response = await fetch("/api/documents/request", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ householdId }),
      });
      const data = (await response.json()) as { source?: string; text?: string; signature?: string };
      if (!response.ok || typeof data.text !== "string" || typeof data.signature !== "string") {
        setMessage("Wording with Claude didn't work this time. The template is kept.");
      } else if (data.source !== "claude") {
        setMessage("Claude's wording isn't available here, or didn't pass the checks. The template is kept.");
      } else if (data.signature !== template.signature) {
        setMessage(
          "Claude worded the request for the papers as first read. Your changes since then changed what is needed, so the template is kept.",
        );
      } else {
        setWorded({ text: data.text, signature: data.signature });
        setMessage("Worded by Claude, then checked by code: every item is there and nothing was added.");
      }
    } catch {
      setMessage("Wording with Claude didn't work this time. The template is kept.");
    } finally {
      setBusy(false);
    }
  };

  return (
    <section id="doc-request" tabIndex={-1} className="card doc-panel" aria-labelledby="doc-request-title">
      <div className="doc-panel-head">
        <div>
          <h3 id="doc-request-title">Request for the household</h3>
          <p className="doc-hint">
            One request for everything still needed. Lines marked reference only are for Lead Reduction, which is not
            one of Threshold&apos;s six programs.
          </p>
        </div>
        {canAct && !leadOnly && approval !== "current" && !docs.confirmed && (
          <DashboardButton size="sm" variant="secondary" disabled={busy} onClick={word}>
            <Sparkles size={13} aria-hidden="true" />
            {busy ? "Wording…" : "Word it with Claude"}
          </DashboardButton>
        )}
      </div>

      {leadOnly && (
        <p className="doc-note" role="note">
          Only Lead Reduction, which is reference only, still wants more papers. Threshold&apos;s own programs don&apos;t
          need this request. Nothing needs to be asked of the household.
        </p>
      )}
      {approval === "current" && docs.approved && (
        <p className="doc-done" role="status">
          Request approved on {formatDate(localDay(docs.approved.at))}. Nothing has been sent.
        </p>
      )}
      {approval === "stale" && docs.approved && (
        <p className="doc-warning" role="status">
          A request was approved on {formatDate(localDay(docs.approved.at))}, but what is needed has changed since
          then. That approval no longer counts. Check the new draft below.
        </p>
      )}
      {stale && (
        <p className="doc-note" role="status">
          The wording from Claude was for an earlier list. What is needed has changed, so the template is shown.
        </p>
      )}
      {message && !stale && (
        <p className="doc-note" role="status">
          {message}
        </p>
      )}

      <ol className="doc-request-items">
        {template.items.map((item) => (
          <li key={item.id}>
            <strong>{item.heading}</strong>
            <ul>
              {item.lines.map((line, i) => (
                <li key={i}>
                  {line.text}
                  {line.referenceOnly && (
                    <span className="doc-reference-tag" title={`Only ${line.programs.map(shortName).join(", ")} asks for this`}>
                      Reference only
                    </span>
                  )}
                </li>
              ))}
            </ul>
          </li>
        ))}
      </ol>

      <details className="doc-details">
        <summary>Text the household would get ({useClaude ? "worded by Claude" : "template"})</summary>
        <div className="doc-request-text">{text}</div>
      </details>

      <div className="doc-panel-actions">
        {canAct ? (
          <DashboardButton
            variant="primary"
            size="md"
            disabled={!!blocked}
            onClick={() =>
              setError(
                onApprove({
                  signature: template.signature,
                  itemIds: template.itemIds,
                  text,
                  source: useClaude ? "claude" : "template",
                }),
              )
            }
          >
            Approve request
          </DashboardButton>
        ) : null}
        <p className="doc-hint">
          {blocked && approval !== "current" ? blocked + " " : ""}Approving saves the request. Nothing is sent from
          Threshold.
        </p>
      </div>
      {error && (
        <p className="doc-error" role="alert">
          {error}
        </p>
      )}
    </section>
  );
}
