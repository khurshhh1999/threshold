import { assumptions, openQuestions, rulesVersion } from "@/lib/documents/rules";

/** Shown on Programs & rules: what the document rules don't settle, and what Threshold assumes meanwhile. */
export default function OpenQuestions() {
  return (
    <div className="grid2">
      <section className="card" aria-labelledby="doc-open-questions">
        <h3 id="doc-open-questions">Open questions on document rules</h3>
        <p className="muted">For program staff to answer. Until then, the answers in Documents rest on published sources only.</p>
        <ol style={{ margin: "12px 0 0", paddingLeft: 20, fontSize: 13, lineHeight: 1.6, listStyle: "decimal" }}>
          {openQuestions.map((q) => (
            <li key={q}>{q}</li>
          ))}
        </ol>
      </section>
      <section className="card" aria-labelledby="doc-assumptions">
        <h3 id="doc-assumptions">Assumptions in the document check</h3>
        <p className="muted">Threshold&apos;s own readings, not published rules. Rules version {rulesVersion}.</p>
        <details style={{ marginTop: 12, fontSize: 13 }}>
          <summary style={{ cursor: "pointer", fontWeight: 600, color: "#245b3d" }}>
            Show all {assumptions.length} assumptions
          </summary>
          <ul style={{ margin: "8px 0 0", paddingLeft: 20, lineHeight: 1.6, listStyle: "disc" }}>
            {assumptions.map((a) => (
              <li key={a}>{a}</li>
            ))}
          </ul>
        </details>
      </section>
    </div>
  );
}
