"use client";
import { useState } from "react";
import { ExternalLink, ImageOff } from "lucide-react";
import { paperImageSrc, paperPositions, positionFor } from "@/lib/documents/positions";
import type { Paper, PaperResult, ValueField } from "@/lib/documents/types";
import type { ReadingLabel } from "@/lib/documents/store";
import { fieldLabel, kindLabel, paperAlt, paperSubtitle, paperTitle } from "./format";

type Props = {
  papers: Paper[];
  results: PaperResult[];
  labels: Record<string, ReadingLabel>;
  selectedId: string | null;
  onSelect: (paperId: string) => void;
  field: Selection;
};

/** The value a caseworker picked: which field, and the value as read or corrected. */
export type Selection = { field: ValueField; value: unknown; live?: boolean; byCaseworker?: boolean } | null;

/** The list of papers, and the picture of the one that is open. Only the open paper's picture is loaded. */
export default function PaperViewer({ papers, results, labels, selectedId, onSelect, field }: Props) {
  const selected = papers.find((p) => p.id === selectedId) ?? null;
  return (
    <section className="doc-col doc-papers" aria-labelledby="doc-papers-title">
      <h3 id="doc-papers-title">Papers</h3>
      <ul className="doc-paper-list">
        {papers.map((p) => {
          const r = results.find((x) => x.paperId === p.id);
          const problems = r?.checks.filter((c) => c.state === "failed" || c.state === "unconfirmed").length ?? 0;
          return (
            <li key={p.id}>
              <button
                type="button"
                className="doc-paper-button"
                aria-pressed={p.id === selectedId}
                onClick={() => onSelect(p.id)}
              >
                <span className="doc-paper-kind">{kindLabel[p.kind]}</span>
                <strong>{paperTitle(p)}</strong>
                <span className="doc-paper-sub">{paperSubtitle(p)}</span>
                <span className="doc-paper-meta">
                  <span className={labels[p.id] === "Stored reading" ? "doc-reading" : "doc-reading flagged"}>
                    {labels[p.id]}
                  </span>
                  {problems > 0 && (
                    <span className="doc-reading flagged">
                      {problems} {problems === 1 ? "check needs" : "checks need"} a person
                    </span>
                  )}
                </span>
              </button>
            </li>
          );
        })}
      </ul>
      {selected && <Picture key={selected.id} paper={selected} field={field} />}
    </section>
  );
}

function Picture({ paper, field: selection }: { paper: Paper; field: Selection }) {
  const field = selection?.field ?? null;
  const [failed, setFailed] = useState(false);
  const size = paperPositions(paper.id);
  // Stored readings and caseworker values point at where the field is printed.
  // A live reading's value is matched against the paper; if nothing prints it, there is no box.
  const box = selection
    ? selection.live
      ? positionFor(paper.id, selection.field, selection.value ?? undefined)
      : positionFor(paper.id, selection.field)
    : null;
  // For a stored reading, say when the value read is not what this line prints: a planted mistake shows up here.
  const readBox =
    selection && !selection.live && !selection.byCaseworker && box && selection.value !== null && selection.value !== undefined
      ? positionFor(paper.id, selection.field, selection.value)
      : box;
  const mismatch = !!box && readBox !== box && (readBox === null || readBox.x !== box.x || readBox.y !== box.y);
  return (
    <figure className="doc-picture">
      <figcaption>
        <span className="doc-sample">SAMPLE, SYNTHETIC</span>
        <span>Made-up paper for this demo. Not a real document.</span>
      </figcaption>
      {failed || !size ? (
        <div className="doc-no-picture" role="status">
          <ImageOff size={18} aria-hidden="true" />
          The picture of this paper isn&apos;t available. Its values and checks are still shown.
        </div>
      ) : (
        <div className="doc-picture-frame">
          {/* eslint-disable-next-line @next/next/no-img-element -- a small static PNG, loaded only when this paper is open */}
          <img
            src={paperImageSrc(paper.id)}
            alt={paperAlt(paper)}
            width={size.width}
            height={size.height}
            loading="lazy"
            decoding="async"
            onError={() => setFailed(true)}
          />
          {box && (
            <span
              className="doc-highlight"
              aria-hidden="true"
              style={{
                left: `${(box.x / size.width) * 100}%`,
                top: `${(box.y / size.height) * 100}%`,
                width: `${(box.w / size.width) * 100}%`,
                height: `${(box.h / size.height) * 100}%`,
              }}
            />
          )}
        </div>
      )}
      {!failed && size && (
        <div className="doc-picture-foot">
          <p className="doc-position" role="status">
            {field
              ? box
                ? mismatch
                  ? `Highlighted where ${fieldLabel(field).toLowerCase()} is printed. The value read is not what this line shows.`
                  : `Highlighted: ${fieldLabel(field).toLowerCase()}.`
                : `${fieldLabel(field)}: position not found on this paper.`
              : "Pick a value to highlight it here."}
          </p>
          <a className="doc-full-size" href={paperImageSrc(paper.id)} target="_blank" rel="noreferrer">
            Open full size <ExternalLink size={11} aria-hidden="true" />
            <span className="sr-only"> (opens in a new tab)</span>
          </a>
        </div>
      )}
    </figure>
  );
}
