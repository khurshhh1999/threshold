"use client";
import { useEffect, useRef, useState, type MouseEvent } from "react";
import { evaluate, money, type Household } from "@/lib/engine";
import { formatDate } from "@/lib/documents/dates";
import { fieldNames } from "@/lib/documents/papers";
import { reviewDate } from "@/lib/documents/rules";
import {
  access,
  applyAction,
  approvalStatus,
  approveBlocked,
  approveRequest,
  caseFor,
  checkFor,
  clearLiveReading,
  confirmBlocked,
  confirmIncome,
  confirmationState,
  currentDocs,
  householdDocs,
  INCOME_CHANGED,
  logEntry,
  readingLabel,
  setAsideCorrections,
  setLiveReading,
  settledDetail,
  undoCorrection,
  undoSettled,
  undoneDetail,
  type ReadingLabel,
  type Role,
  type SettledQuestion,
} from "@/lib/documents/store";
import type { PersonAction, ReadFields, ValueField } from "@/lib/documents/types";
import { QueueTag } from "./answer";
import ConfirmPanel from "./confirm-panel";
import PaperValues from "./paper-values";
import PaperViewer, { type Selection } from "./paper-viewer";
import ProgramAnswers from "./program-answers";
import RequestPanel from "./request-panel";
import { useDocuments } from "./use-documents";
import "./documents.css";

export type HouseholdDocumentsProps = {
  household: Household;
  role: Role;
  /** False until the saved role has been read from this browser. */
  ready: boolean;
  update: (id: string, patch: Partial<Household>) => void;
  log: (action: string, entity: string, detail: string) => unknown;
};

/** The household's Documents tab: papers, values and checks, program answers, then a request or income confirmation. */
export default function HouseholdDocuments({ household, role, ready, update, log }: HouseholdDocumentsProps) {
  const { state, change } = useDocuments();
  const [paperId, setPaperId] = useState<string | null>(null);
  const [selection, setSelection] = useState<Selection>(null);
  const [live, setLive] = useState<{ busy: string | null; notice: Record<string, string> }>({ busy: null, notice: {} });
  const confirming = useRef(false);
  // The role now, for answers that arrive after a switch: a live reading is saved and logged only under it.
  const current = useRef({ role, ready });
  useEffect(() => {
    current.current = { role, ready };
  }, [role, ready]);

  const who = access(role, ready);
  // Nothing about the papers renders until the role is known, so an auditor never sees a flash of them.
  if (!ready) return <div className="documents" aria-busy="true" />;
  if (!who.view)
    return (
      <div className="documents">
        <div className="card">
          <h3>Papers unavailable</h3>
          <p className="muted">{who.reason}</p>
        </div>
      </div>
    );

  const packet = caseFor(household.id);
  if (!packet)
    return (
      <div className="documents">
        <div className="card doc-empty">
          <h3>Documents</h3>
          <p className="muted">No sample papers for this household.</p>
        </div>
      </div>
    );

  const saved = householdDocs(state, household.id);
  const confirmation = confirmationState(saved, household);
  // A confirmation the household no longer holds doesn't lock anything.
  const docs = currentDocs(saved, household);
  const check = checkFor(household, packet, docs);
  const approval = approvalStatus(docs, check);
  const locked = !!docs.confirmed;
  const canAct = who.act && !locked;
  const labels: Record<string, ReadingLabel> = Object.fromEntries(
    packet.papers.map((p) => [p.id, readingLabel(packet, docs, p.id)]),
  );
  const openId = paperId && packet.papers.some((p) => p.id === paperId) ? paperId : (packet.papers[0]?.id ?? null);
  const paper = packet.papers.find((p) => p.id === openId) ?? null;
  const result = check.papers.find((r) => r.paperId === openId) ?? null;
  const memberName = (id: string) => packet.members.find((m) => m.id === id)?.name ?? "someone not listed";

  // Every handler checks the role again: hiding a button is not the only guard.
  const act = (action: PersonAction): string | null => {
    if (!access(role, ready).act) return access(role, ready).reason;
    const { error } = change((s) => applyAction(s, role, household, action));
    if (error) return error;
    const entry =
      action.kind === "correct_value"
        ? logEntry("value_corrected", {
            householdId: household.id,
            paperId: action.paperId,
            field: action.field,
            value: action.value,
          })
        : logEntry("question_settled", {
            householdId: household.id,
            ...(action.kind === "confirm_frequency"
              ? {}
              : { paperId: packet.papers.find((p) => p.memberId === action.memberId)?.id }),
            detail: settledDetail(action),
          });
    void log(entry.action, entry.entity, entry.detail);
    return null;
  };

  const undo = (question: SettledQuestion): string | null => {
    if (!access(role, ready).act) return access(role, ready).reason;
    const { error } = change((s) => undoSettled(s, role, household, question));
    if (!error) {
      const e = logEntry(question.kind === "confirm_frequency" ? "frequency_undone" : "name_undone", {
        householdId: household.id,
        detail: undoneDetail(question),
      });
      void log(e.action, e.entity, e.detail);
    }
    return error;
  };

  const readLive = async (id: string) => {
    if (!access(role, ready).act || live.busy) return;
    setLive((l) => ({ ...l, busy: id }));
    let notice: string | null = null;
    try {
      const response = await fetch("/api/documents/read", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ paperId: id }),
      });
      const data = (await response.json()) as { source?: string; fields?: ReadFields; notice?: string; error?: string };
      const now = current.current;
      if (!access(now.role, now.ready).act) {
        // The role changed while the paper was being read: nothing is saved or logged under the old role.
        notice = "Your role changed while the paper was being read, so the reading wasn't kept.";
      } else if (response.ok && data.source === "live" && data.fields) {
        const { error } = change((s) =>
          setLiveReading(s, now.role, household, id, data.fields!, new Date().toISOString()),
        );
        notice = error;
        if (!error) {
          const e = logEntry("paper_read", { householdId: household.id, paperId: id, detail: "live reading" });
          void log(e.action, e.entity, e.detail);
        }
      } else {
        notice = data.notice ?? "The live reading didn't work this time. Showing the stored reading.";
        const e = logEntry("paper_read", {
          householdId: household.id,
          paperId: id,
          detail: "live reading unavailable, stored reading kept",
        });
        void log(e.action, e.entity, e.detail);
      }
    } catch {
      notice = "The live reading didn't work this time. Showing the stored reading.";
    }
    setLive((l) => {
      const next = { ...l.notice };
      if (notice) next[id] = notice;
      else delete next[id];
      return { busy: null, notice: next };
    });
  };

  /** `shown` is the figure the caseworker agreed to in the dialog. */
  const onConfirm = (shown: number): string | null => {
    if (!access(role, ready).act) return access(role, ready).reason;
    if (confirming.current) return null;
    confirming.current = true;
    const result = change((s) => confirmIncome(s, role, household, new Date().toISOString(), shown));
    if (result.error || !result.patch) {
      confirming.current = false;
      return result.error;
    }
    update(household.id, result.patch);
    const e = logEntry("income_confirmed", {
      householdId: household.id,
      annual: result.patch.income as number,
      papers: check.papers.length,
    });
    void log(e.action, e.entity, e.detail);
    return null;
  };

  const confirmReasons = who.act
    ? confirmBlocked(docs, check, role)
    : check.confirmation.allowed
      ? []
      : check.confirmation.reasons;
  const approveReason = who.act ? approveBlocked(docs, check, role) : null;
  const caseInfo = caseFor(household.id)!;
  const showRequest = check.stillNeeded.length > 0 && !locked;
  const next = nextStep({
    act: who.act,
    locked,
    live: Object.keys(docs.live).length > 0,
    canConfirm: check.confirmation.allowed && !confirmReasons.length,
    annual: check.confirmation.annual,
    request: showRequest,
    approval,
  });

  return (
    <div className="documents doc-household">
      <div className="doc-summary">
        <div>
          <h2 className="doc-title">Papers and program answers</h2>
          {next && (
            <p className="doc-next">
              <b>Next step:</b> {next.text}
              {next.target && (
                <>
                  {" "}
                  <a href={`#${next.target}`} onClick={(e) => jumpTo(e, next.target!)}>
                    {next.link}
                  </a>
                </>
              )}
            </p>
          )}
          <p className="doc-hint">
            {caseInfo.main ? `Sample case: ${caseInfo.story}. ` : ""}Review date {formatDate(reviewDate)}. Rules version{" "}
            <code>{check.rulesVersion}</code>. Nothing here has been confirmed by program staff.
          </p>
        </div>
        <QueueTag status={check.queue} />
      </div>
      {!who.act && who.reason && (
        <p className="doc-note" role="note">
          {who.reason}
        </p>
      )}
      {locked && (
        <p className="doc-note" role="note">
          Income is confirmed, so values and questions on these papers are locked.
        </p>
      )}
      {confirmation === "changed" && saved.confirmed && (
        <p className="doc-warning" role="status">
          {INCOME_CHANGED} {money(saved.confirmed.annual)} was confirmed on{" "}
          {formatDate(saved.confirmed.at.slice(0, 10))}, but the household now holds{" "}
          {household.income === null ? "no income" : money(household.income)}. The papers are unlocked, and income can
          be confirmed again.
        </p>
      )}

      <div className="doc-grid">
        {packet.papers.length ? (
          <PaperViewer
            papers={packet.papers}
            results={check.papers}
            labels={labels}
            selectedId={openId}
            onSelect={(id) => {
              setPaperId(id);
              setSelection(null);
            }}
            field={selection}
          />
        ) : (
          <section className="doc-col doc-papers" aria-labelledby="doc-papers-title">
            <h3 id="doc-papers-title">Papers</h3>
            <p className="doc-hint">No papers have been given. Nothing is shown as $0: income is missing, not zero.</p>
          </section>
        )}
        {paper && result ? (
          <PaperValues
            paper={paper}
            result={result}
            memberName={memberName(paper.memberId)}
            reading={labels[paper.id]}
            setAside={setAsideCorrections(docs)
              .filter((a) => a.kind === "correct_value" && a.paperId === paper.id)
              .map((a) => (a.kind === "correct_value" ? fieldNames[a.field as ValueField] : ""))}
            canAct={canAct}
            selection={selection}
            onSelect={setSelection}
            onCorrect={(field, value) =>
              act({ kind: "correct_value", paperId: paper.id, field: field as never, value })
            }
            onUndo={(field) => {
              if (!access(role, ready).act) return access(role, ready).reason;
              const { error } = change((s) => undoCorrection(s, role, household, paper.id, field));
              if (!error) {
                const e = logEntry("correction_undone", { householdId: household.id, paperId: paper.id, field });
                void log(e.action, e.entity, e.detail);
              }
              return error;
            }}
            onConfirmFrequency={(frequency) =>
              act({ kind: "confirm_frequency", memberId: paper.memberId, jobId: paper.jobId ?? "", frequency })
            }
            onAcceptName={(nameOnPaper, reason) =>
              act({ kind: "accept_name", memberId: paper.memberId, nameOnPaper, reason })
            }
            onUndoFrequency={() =>
              undo({ kind: "confirm_frequency", memberId: paper.memberId, jobId: paper.jobId ?? "" })
            }
            onUndoName={(nameOnPaper) => undo({ kind: "accept_name", memberId: paper.memberId, nameOnPaper })}
            live={{
              busy: live.busy === paper.id,
              notice: live.notice[paper.id] ?? null,
              canRead: canAct,
              onRead: () => void readLive(paper.id),
              onUseStored: () => {
                change((s) => clearLiveReading(s, role, household, paper.id));
              },
            }}
          />
        ) : (
          <section className="doc-col doc-values" aria-label="Values and checks">
            <h3>Values and checks</h3>
            <p className="doc-hint">There are no papers to read.</p>
          </section>
        )}
        <ProgramAnswers
          check={check}
          papers={packet.papers}
          eligibility={evaluate(household)}
          confirmed={locked}
        />
      </div>

      <div className="doc-bottom">
        <ConfirmPanel
          household={household}
          check={check}
          docs={docs}
          blocked={confirmReasons}
          canAct={who.act}
          onConfirm={onConfirm}
        />
        {showRequest && (
          <RequestPanel
            householdId={household.id}
            check={check}
            docs={docs}
            approval={approval}
            blocked={approveReason}
            canAct={who.act}
            onApprove={(draft) => {
              if (!access(role, ready).act) return access(role, ready).reason;
              const { error } = change((s) => approveRequest(s, role, household, draft, new Date().toISOString()));
              if (!error) {
                const e = logEntry("request_approved", {
                  householdId: household.id,
                  count: draft.itemIds.length,
                  source: draft.source,
                });
                void log(e.action, e.entity, e.detail);
              }
              return error;
            }}
          />
        )}
      </div>
    </div>
  );
}

type Step = { text: string; target?: string; link?: string };

/** One line under the title: what to do now, and a link to the panel where it's done. */
function nextStep(o: {
  act: boolean;
  locked: boolean;
  live: boolean;
  canConfirm: boolean;
  annual: number | null;
  request: boolean;
  approval: "none" | "current" | "stale";
}): Step | null {
  if (!o.act) return null;
  if (o.locked) return { text: "None. Income is confirmed and these papers are locked." };
  if (o.live)
    return { text: "Return to the stored reading. A live reading can't confirm income or approve a request." };
  if (o.canConfirm && o.annual !== null)
    return { text: `Confirm ${money(o.annual)} as the annual income.`, target: "doc-confirm", link: "Go to Confirm income" };
  if (o.request && o.approval === "current")
    return { text: "Wait for the papers. The request is approved; nothing has been sent.", target: "doc-request", link: "See the request" };
  if (o.request)
    return {
      text: o.approval === "stale" ? "Approve the updated request for papers." : "Check and approve the request for papers.",
      target: "doc-request",
      link: "Go to the request",
    };
  return { text: "Settle what needs a person, listed under Confirm income.", target: "doc-confirm", link: "See what's left" };
}

/** Move to a panel and put keyboard focus on it, without changing the address. */
function jumpTo(e: MouseEvent<HTMLAnchorElement>, id: string) {
  const el = document.getElementById(id);
  if (!el) return;
  e.preventDefault();
  el.focus();
  el.scrollIntoView({
    block: "start",
    behavior: window.matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth",
  });
}
