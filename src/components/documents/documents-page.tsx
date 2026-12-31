"use client";
import { useMemo, useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { ExternalLink } from "lucide-react";
import type { Household } from "@/lib/engine";
import { access, queueRows, type Role } from "@/lib/documents/store";
import type { QueueStatus } from "@/lib/documents/types";
import { QueueTag } from "./answer";
import { useDocuments } from "./use-documents";
import W2Comparison from "./w2-comparison";
import "./documents.css";

export type DocumentsPageProps = { households: Household[]; role: Role; ready: boolean };

const filters: (QueueStatus | "all" | "start")[] = [
  "all",
  "start",
  "Ready to confirm",
  "Needs a person",
  "Request needed",
  "Done",
];
const filterLabel = (f: (typeof filters)[number]) =>
  f === "all" ? "All" : f === "start" ? "Eight to start with" : f;

/** /app/documents: the problem in one line, one W-2 four ways, then the forty-household queue. */
export default function DocumentsPage({ households, role, ready }: DocumentsPageProps) {
  const router = useRouter();
  const { state } = useDocuments();
  const [search, setSearch] = useState("");
  const [filter, setFilter] = useState<(typeof filters)[number]>("all");
  const who = access(role, ready);
  const rows = useMemo(() => (who.view ? queueRows(households, state) : []), [households, state, who.view]);

  if (!ready) return <div className="documents" aria-busy="true" />;
  if (!who.view)
    return (
      <div className="card">
        <h2>View unavailable</h2>
        <p>{who.reason}</p>
      </div>
    );

  const missing = households.filter((h) => h.income === null).length;
  const count = (f: (typeof filters)[number]) =>
    f === "all" ? rows.length : f === "start" ? rows.filter((r) => r.main).length : rows.filter((r) => r.queue === f).length;
  const q = search.trim().toLowerCase();
  const shown = rows.filter(
    (r) =>
      (filter === "all" || (filter === "start" ? r.main : r.queue === filter)) &&
      (!q || r.householdId.toLowerCase().includes(q) || r.ref.includes(q) || r.name.toLowerCase().includes(q)),
  );
  const w2Row = rows.find((r) => r.householdId === "HH-0058");

  return (
    <div className="documents">
      <div className="section-head">
        <div>
          <h2>Documents</h2>
          <p>
            {missing} households have no income on file, so most of their programs say needs info. Each program accepts
            different papers as proof of income.
          </p>
        </div>
      </div>
      {!who.act && who.reason && (
        <p className="doc-note" role="note">
          {who.reason}
        </p>
      )}

      <div className="doc-top">
        <W2Comparison check={w2Row?.check ?? null} />
        <section className="card doc-measure" aria-labelledby="doc-measure-title">
          <h3 id="doc-measure-title">How we&apos;d measure it</h3>
          <p className="doc-measure-state">No measurement yet</p>
          <ul>
            <li>Staff minutes per household</li>
            <li>Requests sent per household</li>
            <li>How often the app said Usable when an experienced reviewer disagreed</li>
          </ul>
          <p className="doc-hint">Nothing here has been measured. These are the three numbers a pilot would track.</p>
        </section>
      </div>

      <section className="card doc-agent" aria-labelledby="doc-agent-title">
        <div className="doc-agent-text">
          <h3 id="doc-agent-title">Also built as a Salesforce agent</h3>
          <p>
            The same document check runs inside Salesforce, where a caseworker can ask an Agentforce agent what a
            household still needs. Code decides, the agent talks, a person approves. Nothing is sent or submitted. The
            Salesforce page asks you to sign in.
          </p>
        </div>
        <div className="doc-agent-actions">
          <a href="https://github.com/khurshhh1999/threshold/tree/main/salesforce" target="_blank" rel="noreferrer">
            View code on GitHub <ExternalLink size={13} aria-hidden="true" />
            <span className="sr-only"> (opens in a new tab)</span>
          </a>
          <a
            href="https://orgfarm-3c53c14ca0-dev-ed.develop.lightning.force.com/lightning/o/Household_Packet__c/list"
            target="_blank"
            rel="noreferrer"
          >
            Open in Salesforce <ExternalLink size={13} aria-hidden="true" />
            <span className="sr-only"> (opens in a new tab)</span>
          </a>
        </div>
      </section>

      <h3 className="doc-queue-title" id="doc-queue-title">
        Households with sample papers
      </h3>
      <div className="toolbar doc-toolbar">
        <input
          type="search"
          aria-label="Search reference or name"
          placeholder="Search reference or name"
          value={search}
          onChange={(e) => setSearch(e.target.value)}
        />
        <div className="doc-filters" role="group" aria-label="Filter by status">
          {filters.map((f) => (
            <button key={f} type="button" aria-pressed={filter === f} onClick={() => setFilter(f)}>
              {filterLabel(f)} <span className="doc-count">{count(f)}</span>
            </button>
          ))}
        </div>
      </div>
      <p className="muted doc-shown" role="status">
        {shown.length} of {rows.length} households
      </p>
      <div className="table-wrap">
        <table aria-labelledby="doc-queue-title">
          <thead>
            <tr>
              <th scope="col">Ref</th>
              <th scope="col">Name</th>
              <th scope="col">Papers</th>
              <th scope="col">What&apos;s needed</th>
              <th scope="col">Status</th>
            </tr>
          </thead>
          <tbody>
            {shown.map((r) => (
              <tr key={r.householdId} onClick={() => router.push(`/app/households/${r.householdId}?tab=documents`)}>
                <td>
                  <Link
                    className="doc-ref"
                    href={`/app/households/${r.householdId}?tab=documents`}
                    onClick={(e) => e.stopPropagation()}
                  >
                    {r.householdId}
                  </Link>
                </td>
                <td>
                  {r.name}
                  {r.main && <span className="doc-story">{r.story}</span>}
                </td>
                <td className="doc-papers-cell">{r.paperKinds}</td>
                <td className="doc-needed-cell">{r.needed}</td>
                <td>
                  <QueueTag status={r.queue} />
                </td>
              </tr>
            ))}
            {!shown.length && (
              <tr className="static">
                <td colSpan={5} className="muted">
                  No households match.
                </td>
              </tr>
            )}
          </tbody>
        </table>
      </div>
    </div>
  );
}
