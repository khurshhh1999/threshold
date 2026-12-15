"use client";
import { useEffect, useId, useRef, useState } from "react";
import { ChevronRight, ScanSearch, Undo2 } from "lucide-react";
import { DashboardButton } from "@/components/block/dashboard-shell";
import { frequencyWords } from "@/lib/documents/dates";
import { docPrograms, ruleById } from "@/lib/documents/rules";
import { validateValue } from "@/lib/documents/papers";
import type { ReadingLabel } from "@/lib/documents/store";
import {
  correctableFields,
  nameReasons,
  type NameReason,
  type Paper,
  type PaperCheck,
  type PaperResult,
  type ValueField,
} from "@/lib/documents/types";
import type { PayFrequency } from "@/lib/extraction";
import { AnswerTag, CheckTag } from "./answer";
import { dollarsToCents, fieldLabel, formatValue, isDateField, isMoneyField, isYearField, paperTitle } from "./format";
import type { Selection } from "./paper-viewer";
import { RuleDetail, SourceLine } from "./rule-source";

type Props = {
  paper: Paper;
  result: PaperResult;
  memberName: string;
  reading: ReadingLabel;
  /** Corrections kept for the stored reading while a live reading is shown. */
  setAside: string[];
  canAct: boolean;
  selection: Selection;
  onSelect: (s: Selection) => void;
  onCorrect: (field: ValueField, value: number | string) => string | null;
  onUndo: (field: ValueField) => string | null;
  onConfirmFrequency: (frequency: PayFrequency) => string | null;
  onAcceptName: (nameOnPaper: string, reason: NameReason) => string | null;
  onUndoFrequency: () => string | null;
  onUndoName: (nameOnPaper: string) => string | null;
  live: { busy: boolean; notice: string | null; canRead: boolean; onRead: () => void; onUseStored: () => void };
};

const order: ValueField[] = [
  "name",
  "address",
  "employer",
  "payDate",
  "period",
  "frequency",
  "gross",
  "deductions",
  "net",
  "page",
  "taxYear",
  "benefitProgram",
  "letterDate",
  "benefitYear",
  "monthlyAmount",
];

/** The open paper's values as read, the checks on them, and what each program makes of this paper. */
export default function PaperValues(props: Props) {
  const { paper, result, reading, canAct, live } = props;
  const fields = order.filter((f) => result.values[f]);
  // One pay frequency question per paper, under the first check that raises it.
  const firstFrequency = result.checks.find(
    (c) =>
      paper.kind === "pay_stub" &&
      (c.id === "frequency_wording" || c.id === "frequency_gaps") &&
      (c.state === "unconfirmed" || c.state === "failed"),
  )?.id;
  return (
    <section className="doc-col doc-values" aria-labelledby="doc-values-title">
      <div className="doc-col-head">
        <div>
          <h3 id="doc-values-title">{paperTitle(paper)}</h3>
          <p className="doc-hint">Filed under {props.memberName}</p>
          <p className="doc-reading-line">
            <span className={reading === "Stored reading" ? "doc-reading" : "doc-reading flagged"}>{reading}</span>
            {reading === "Stored reading with a planted mistake" && (
              <span className="doc-hint">This reading has a mistake put in on purpose, to show how checks catch it.</span>
            )}
            {reading === "Live reading" && (
              <span className="doc-hint">Read just now. Answers below use it, but it can&apos;t confirm income or approve a request.</span>
            )}
          </p>
        </div>
        {canAct && (
          <div className="doc-live">
            {reading === "Live reading" ? (
              <DashboardButton size="sm" variant="secondary" onClick={live.onUseStored}>
                Use the stored reading
              </DashboardButton>
            ) : (
              live.canRead && (
                <DashboardButton size="sm" variant="secondary" disabled={live.busy} onClick={live.onRead}>
                  <ScanSearch size={13} aria-hidden="true" />
                  {live.busy ? "Reading…" : "Read it live with Claude"}
                </DashboardButton>
              )
            )}
          </div>
        )}
      </div>
      {live.notice && (
        <p className="doc-note" role="status">
          {live.notice}
        </p>
      )}
      {props.setAside.length > 0 && (
        <p className="doc-note" role="status">
          Your correction to {props.setAside.join(" and ")} was made on the stored reading, so it isn&apos;t applied to
          the live reading. It comes back when you return to the stored reading.
        </p>
      )}

      <h4>What each program says about this paper</h4>
      <ul className="doc-paper-answers">
        {docPrograms.map((p) => {
          const a = result.answers[p.id];
          const rule = a.ruleIds[0];
          return (
            <li key={p.id}>
              <div className="doc-answer-row">
                <span className="doc-program-name">{p.short}</span>
                <AnswerTag answer={a.label} small />
              </div>
              <p>{a.reason}</p>
              {a.label === "not_usable" &&
                a.ruleIds.map((id) => <RuleQuote key={id} ruleId={id} />)}
              {rule && (
                <details className="doc-details">
                  <summary>
                    <ChevronRight size={12} aria-hidden="true" /> Rule and source
                  </summary>
                  {a.ruleIds.map((id) => (
                    <RuleDetail key={id} ruleId={id} />
                  ))}
                </details>
              )}
              {rule && <SourceLine ruleId={rule} />}
            </li>
          );
        })}
      </ul>

      <h4>Values read</h4>
      <p className="doc-hint">Pick a value to see where it is on the paper.</p>
      <ul className="doc-value-list">
        {fields.map((f) => (
          <ValueRow key={f} field={f} {...props} />
        ))}
      </ul>

      <h4>Checks</h4>
      <ul className="doc-check-list">
        {result.checks.map((c) => (
          <CheckRow key={c.id} check={c} frequencyForm={c.id === firstFrequency} {...props} />
        ))}
      </ul>
    </section>
  );
}

/**
 * Puts keyboard focus on an element after the next render, for when the
 * control that had focus goes away (a form closes, a question is settled).
 */
function useFocusAfter<T extends HTMLElement>() {
  const target = useRef<T>(null);
  const pending = useRef(false);
  useEffect(() => {
    if (!pending.current) return;
    pending.current = false;
    target.current?.focus();
  });
  const later = () => {
    pending.current = true;
  };
  return [target, later] as const;
}

/** A refusal shows its published words, not only a summary. */
function RuleQuote({ ruleId }: { ruleId: string }) {
  const rule = ruleById(ruleId);
  if (!rule.quote) return null;
  return <blockquote className="doc-inline-quote">“{rule.quote}”</blockquote>;
}

function ValueRow({ field, ...props }: Props & { field: ValueField }) {
  const { paper, result, canAct, selection, onSelect } = props;
  const v = result.values[field]!;
  // Corrections belong to the stored reading. A live reading is for comparing, not correcting.
  const correctable =
    props.reading !== "Live reading" && (correctableFields[paper.kind] as readonly ValueField[]).includes(field);
  const [editing, setEditing] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const picked = selection?.field === field;
  // On a pay stub the frequency is never corrected, only confirmed as a settled question for the job.
  const settledFrequency = field === "frequency" && paper.kind === "pay_stub" && v.by === "caseworker";
  // Cancelling or saving returns focus to Correct; an undo, whose button goes away, to the value itself.
  const [backRef, focusBackLater] = useFocusAfter<HTMLButtonElement>();
  const [correctRef, focusCorrectLater] = useFocusAfter<HTMLButtonElement>();
  return (
    <li className={picked ? "picked" : undefined}>
      <button
        ref={backRef}
        type="button"
        className="doc-value-button"
        aria-pressed={picked}
        onClick={() => onSelect(
            picked ? null : {
                  field,
                  value: v.value,
                  live: props.reading === "Live reading" && v.by !== "caseworker",
                  byCaseworker: v.by === "caseworker",
                },
          )}
      >
        <span className="doc-value-name">{fieldLabel(field)}</span>
        <strong>{formatValue(field, v.value)}</strong>
        <span className="doc-value-how">
          {settledFrequency
            ? `Confirmed by a caseworker. Read as ${formatValue(field, v.readAs)}.`
            : v.by === "caseworker"
            ? `Corrected by a caseworker. Read as ${formatValue(field, v.readAs)}.`
            : v.issue
              ? v.issue === "cut_off"
                ? "Cut off on this copy"
                : v.issue === "on_a_later_page"
                  ? "On a later page"
                  : "Can't be read"
              : `Confidence ${Math.round(v.confidence * 100)}%`}
        </span>
      </button>
      {canAct && (correctable || v.by === "caseworker") && (
        <div className="doc-value-actions">
          {correctable && !editing && (
            <button ref={correctRef} type="button" className="doc-link-button" onClick={() => setEditing(true)}>
              Correct
            </button>
          )}
          {settledFrequency ? (
            <button
              type="button"
              className="doc-link-button"
              onClick={() => {
                const e = props.onUndoFrequency();
                setError(e);
                if (!e) focusBackLater();
              }}
            >
              <Undo2 size={12} aria-hidden="true" /> Undo pay frequency
            </button>
          ) : (
            v.by === "caseworker" && (
              <button
                type="button"
                className="doc-link-button"
                onClick={() => {
                  const e = props.onUndo(field);
                  setError(e);
                  if (!e) focusBackLater();
                }}
              >
                <Undo2 size={12} aria-hidden="true" /> Undo correction
              </button>
            )
          )}
        </div>
      )}
      {editing && (
        <CorrectForm
          field={field}
          onCancel={() => {
            setEditing(false);
            setError(null);
            focusCorrectLater();
          }}
          onSave={(value) => {
            const e = props.onCorrect(field, value);
            setError(e);
            if (!e) {
              setEditing(false);
              focusCorrectLater();
            }
          }}
          error={error}
        />
      )}
      {!editing && error && (
        <p className="doc-error" role="alert">
          {error}
        </p>
      )}
    </li>
  );
}

function CorrectForm({
  field,
  onCancel,
  onSave,
  error,
}: {
  field: ValueField;
  onCancel: () => void;
  onSave: (value: number | string) => void;
  error: string | null;
}) {
  const id = useId();
  const [text, setText] = useState("");
  const [local, setLocal] = useState<string | null>(null);
  const money = isMoneyField(field);
  const date = isDateField(field);
  const year = isYearField(field);
  const submit = () => {
    let value: number | string | null = text.trim();
    if (money) value = dollarsToCents(text);
    else if (year) value = /^\d{4}$/.test(text.trim()) ? Number(text.trim()) : null;
    const message =
      value === null
        ? money
          ? `${fieldLabel(field)} must be an amount in dollars and cents, for example 1840.00.`
          : `${fieldLabel(field)} must be a year, for example 2025.`
        : validateValue(field, value);
    setLocal(message);
    if (!message && value !== null) onSave(value);
  };
  const shown = local ?? error;
  return (
    <form
      className="doc-correct"
      onSubmit={(e) => {
        e.preventDefault();
        submit();
      }}
    >
      <label htmlFor={id}>
        Correct {fieldLabel(field).toLowerCase()}, as printed on the paper
        {money ? " (dollars)" : ""}
      </label>
      <div className="doc-correct-row">
        <input
          id={id}
          type={date ? "date" : "text"}
          inputMode={money ? "decimal" : year ? "numeric" : undefined}
          value={text}
          onChange={(e) => setText(e.target.value)}
          aria-invalid={!!shown}
          aria-describedby={shown ? id + "-error" : undefined}
          autoFocus
        />
        <DashboardButton type="submit" size="sm" variant="primary">
          Save correction
        </DashboardButton>
        <DashboardButton size="sm" variant="ghost" onClick={onCancel}>
          Cancel
        </DashboardButton>
      </div>
      {shown && (
        <p className="doc-error" id={id + "-error"} role="alert">
          {shown}
        </p>
      )}
    </form>
  );
}

function CheckRow({ check, frequencyForm, ...props }: Props & { check: PaperCheck; frequencyForm: boolean }) {
  const { canAct } = props;
  const needsName = check.id === "name" && check.state === "failed" && !!check.differences?.length;
  const acceptedName =
    check.id === "name" && check.state === "settled"
      ? check.differences?.find((d) => d.label === "Name")?.onPaper
      : undefined;
  const needsFrequency = frequencyForm;
  // Once a question is settled its form goes away, so focus moves to the check that now shows the answer.
  const [rowRef, focusRowLater] = useFocusAfter<HTMLLIElement>();
  const [error, setError] = useState<string | null>(null);
  const settled = (e: string | null) => {
    if (!e) focusRowLater();
    return e;
  };
  return (
    <li ref={rowRef} tabIndex={-1}>
      <div className="doc-answer-row">
        <span>{check.label}</span>
        <CheckTag state={check.state} />
      </div>
      {check.detail && <p>{check.detail}</p>}
      {check.differences && check.differences.length > 0 && (
        <div className="doc-compare" role="group" aria-label="Differences between the paper and the record">
          <table>
            <thead>
              <tr>
                <th scope="col"></th>
                <th scope="col">On the paper</th>
                <th scope="col">On the record</th>
              </tr>
            </thead>
            <tbody>
              {check.differences.map((d) => (
                <tr key={d.label} className="static">
                  <th scope="row">{d.label}</th>
                  <td>{d.onPaper}</td>
                  <td>{d.onRecord}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      {needsName && canAct && (
        <AcceptName
          check={check}
          {...props}
          onAcceptName={(name, reason) => settled(props.onAcceptName(name, reason))}
        />
      )}
      {needsFrequency && canAct && (
        <ConfirmFrequency {...props} onConfirmFrequency={(f) => settled(props.onConfirmFrequency(f))} />
      )}
      {acceptedName && canAct && (
        <div className="doc-value-actions">
          <button
            type="button"
            className="doc-link-button"
            onClick={() => {
              const e = props.onUndoName(acceptedName);
              setError(e);
              if (!e) focusRowLater();
            }}
          >
            <Undo2 size={12} aria-hidden="true" /> Undo name acceptance
          </button>
        </div>
      )}
      {error && (
        <p className="doc-error" role="alert">
          {error}
        </p>
      )}
    </li>
  );
}

function AcceptName({ check, onAcceptName }: Props & { check: PaperCheck }) {
  const [reason, setReason] = useState<NameReason | "">("");
  const [error, setError] = useState<string | null>(null);
  const name = check.differences!.find((d) => d.label === "Name")?.onPaper;
  const group = useId();
  if (!name) return null;
  return (
    <form
      className="doc-settle"
      onSubmit={(e) => {
        e.preventDefault();
        if (!reason) return setError("Choose a reason.");
        setError(onAcceptName(name, reason));
      }}
    >
      <fieldset>
        <legend>Is this the same person? Choose why.</legend>
        {nameReasons.map((r) => (
          <label key={r}>
            <input type="radio" name={group} value={r} checked={reason === r} onChange={() => setReason(r)} />
            {r}
          </label>
        ))}
      </fieldset>
      <p className="doc-hint">
        If it isn&apos;t the same person, don&apos;t accept it. The papers stay with a person to decide. Your reason is
        recorded in Activity.
      </p>
      <DashboardButton type="submit" size="sm" variant="primary">
        Accept the name on the paper
      </DashboardButton>
      {error && (
        <p className="doc-error" role="alert">
          {error}
        </p>
      )}
    </form>
  );
}

const choices: PayFrequency[] = ["weekly", "biweekly", "semimonthly", "monthly"];

function ConfirmFrequency({ onConfirmFrequency }: Props) {
  const [frequency, setFrequency] = useState<PayFrequency | "">("");
  const [error, setError] = useState<string | null>(null);
  const group = useId();
  return (
    <form
      className="doc-settle"
      onSubmit={(e) => {
        e.preventDefault();
        if (!frequency) return setError("Choose how often this job pays.");
        setError(onConfirmFrequency(frequency));
      }}
    >
      <fieldset>
        <legend>How often does this job pay? Check the pay dates and the printed words.</legend>
        {choices.map((f) => (
          <label key={f}>
            <input
              type="radio"
              name={group}
              value={f}
              checked={frequency === f}
              onChange={() => setFrequency(f)}
            />
            {frequencyWords[f].replace(/^./, (c) => c.toUpperCase())}
          </label>
        ))}
      </fieldset>
      <DashboardButton type="submit" size="sm" variant="primary">
        Confirm pay frequency
      </DashboardButton>
      {error && (
        <p className="doc-error" role="alert">
          {error}
        </p>
      )}
    </form>
  );
}
