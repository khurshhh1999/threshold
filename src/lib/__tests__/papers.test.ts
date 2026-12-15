import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import positionsJson from "../../data/generated/paper-positions.json";
import { documentCases } from "../documents/cases";
import { paperImageSrc, positionFor, printedValues, type PaperPositions } from "../documents/positions";
import { renderPaper, stubLayoutFor, stubLayouts } from "../documents/templates";
import type { Paper, ValueField } from "../documents/types";

const positions = positionsJson as Record<string, PaperPositions>;
const papersDir = join(process.cwd(), "public/papers");
const papers: Paper[] = documentCases.flatMap((c) => c.papers);
const readings = documentCases.flatMap((c) => c.readings);
const pictures = new Map(papers.map((p) => [p.id, renderPaper(p)]));
const byId = (id: string) => papers.find((p) => p.id === id)!;

const jobB = "0107-m1-b-stub-2026-12-11";

// Formats written here, apart from the templates, so the test does not repeat them.
const dollars = (cents: number) =>
  (cents / 100).toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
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
function dateForms(iso: string) {
  const [y, m, d] = iso.split("-").map(Number);
  const mm = String(m).padStart(2, "0");
  const dd = String(d).padStart(2, "0");
  return [iso, `${mm}/${dd}/${y}`, `${months[m - 1]} ${d}, ${y}`, `${months[m - 1].slice(0, 3)} ${d}, ${y}`];
}

/** The words a person sees in an SVG: the content of its text elements. */
function svgWords(svg: string) {
  return [...svg.matchAll(/<text[^>]*>([^<]*)<\/text>/g)]
    .map((m) =>
      m[1]
        .replace(/&lt;/g, "<")
        .replace(/&gt;/g, ">")
        .replace(/&quot;/g, '"')
        .replace(/&apos;/g, "'")
        .replace(/&amp;/g, "&"),
    )
    .join("\n");
}

type Chunk = { type: string; length: number };
function pngChunks(file: Buffer) {
  const chunks: Chunk[] = [];
  let at = 8;
  while (at < file.length) {
    const length = file.readUInt32BE(at);
    chunks.push({ type: file.toString("latin1", at + 4, at + 8), length });
    at += 12 + length;
  }
  return chunks;
}

describe("paper pictures", () => {
  it("has one PNG per paper, sized like its positions entry", () => {
    for (const paper of papers) {
      const file = readFileSync(join(papersDir, `${paper.id}.png`));
      expect([...file.subarray(0, 8)]).toEqual([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
      expect(file.toString("latin1", 12, 16)).toBe("IHDR");
      const entry = positions[paper.id];
      expect(entry, paper.id).toBeDefined();
      expect({ width: file.readUInt32BE(16), height: file.readUInt32BE(20) }).toEqual({
        width: entry.width,
        height: entry.height,
      });
      expect(paperImageSrc(paper.id)).toBe(`/papers/${paper.id}.png`);
    }
  });

  it("has no orphan pictures or positions", () => {
    const ids = new Set(papers.map((p) => p.id));
    expect(ids.size).toBe(papers.length);
    expect(readdirSync(papersDir).sort()).toEqual([...ids].map((id) => `${id}.png`).sort());
    expect(Object.keys(positions).sort()).toEqual([...ids].sort());
  });

  it("carries no text or metadata chunks in any PNG", () => {
    // pHYs is the pixel density, nine bytes of numbers; text chunks (tEXt, iTXt, zTXt) and eXIf are refused.
    const allowed = new Set(["IHDR", "pHYs", "PLTE", "tRNS", "IDAT", "IEND"]);
    for (const paper of papers) {
      const chunks = pngChunks(readFileSync(join(papersDir, `${paper.id}.png`)));
      expect(
        chunks.filter((c) => !allowed.has(c.type)),
        paper.id,
      ).toEqual([]);
    }
  });

  it("keeps every box inside its picture", () => {
    for (const [id, entry] of Object.entries(positions)) {
      for (const [field, b] of Object.entries(entry.fields)) {
        const where = `${id} ${field}`;
        expect(b.w, where).toBeGreaterThan(0);
        expect(b.h, where).toBeGreaterThan(0);
        expect(b.x, where).toBeGreaterThanOrEqual(0);
        expect(b.y, where).toBeGreaterThanOrEqual(0);
        expect(b.x + b.w, where).toBeLessThanOrEqual(entry.width);
        expect(b.y + b.h, where).toBeLessThanOrEqual(entry.height);
      }
    }
  });

  it("matches what the templates draw now, so picture and data cannot drift", () => {
    for (const paper of papers) {
      const picture = pictures.get(paper.id)!;
      expect({ width: picture.width, height: picture.height, fields: picture.fields }, paper.id).toEqual(
        positions[paper.id],
      );
    }
  });

  it("gives a position to every printed value and every value the checker reads", () => {
    for (const paper of papers) {
      const boxes = positions[paper.id].fields;
      expect(Object.keys(boxes).sort(), paper.id).toEqual(Object.keys(printedValues(paper)).sort());
    }
    for (const reading of readings) {
      const boxes = positions[reading.paperId].fields;
      for (const [field, read] of Object.entries(reading.fields)) {
        if (read.value === null) continue;
        expect(boxes[field as ValueField], `${reading.paperId} ${field}`).toBeDefined();
      }
    }
  });

  it("leaves hidden values out: 0107 Job B has no gross or deductions and is cropped", () => {
    const paper = byId(jobB);
    expect(paper.kind === "pay_stub" && paper.printed.notShown).toEqual({
      gross: "cut_off",
      deductions: "on_a_later_page",
    });
    const entry = positions[jobB];
    expect(entry.fields.gross).toBeUndefined();
    expect(entry.fields.deductions).toBeUndefined();
    expect(entry.fields.net).toBeDefined();
    expect(entry.fields.page).toBeDefined();
    const picture = pictures.get(jobB)!;
    expect(picture.crop).not.toBeNull();
    expect(entry.width).toBeLessThan(picture.page.width);
    expect(svgWords(picture.svg).toLowerCase()).toContain("page 1 of 2");
    // Every value a reader cannot see is out of the picture, and the mark is in it.
    expect(picture.mark.x + picture.mark.w).toBeLessThanOrEqual(entry.width);
    // Hidden values have no position, even when asked for directly.
    expect(positionFor(jobB, "gross")).toBeNull();
    expect(positionFor(jobB, "deductions")).toBeNull();
  });

  it("prints every value and the sample mark in the SVG", () => {
    for (const paper of papers) {
      const picture = pictures.get(paper.id)!;
      const text = svgWords(picture.svg);
      const lower = text.toLowerCase();
      const has = (...forms: string[]) => forms.some((f) => text.includes(f));
      const where = paper.id;
      expect(text, where).toContain("SAMPLE, SYNTHETIC");
      for (const part of paper.printed.address.split(", ").slice(0, 1)) expect(text, where).toContain(part);
      expect(text, where).toContain(paper.printed.name);
      const p = paper.printed;
      if ("employer" in p) expect(text, where).toContain(p.employer);
      if ("frequencyText" in p) expect(text, where).toContain(p.frequencyText);
      if ("page" in p) expect(lower, where).toContain(`page ${p.page.number} of ${p.page.of}`);
      switch (paper.kind) {
        case "pay_stub": {
          const s = paper.printed;
          expect(has(...dateForms(s.payDate)), where).toBe(true);
          expect(has(...dateForms(s.period.start)), where).toBe(true);
          expect(has(...dateForms(s.period.end)), where).toBe(true);
          for (const cents of [s.gross, s.net])
            if (cents !== null) expect(text, where).toContain(dollars(cents));
          if (s.deductions) {
            for (const d of s.deductions) expect(text, where).toContain(dollars(d.amount));
            expect(text, where).toContain(dollars(s.deductions.reduce((sum, d) => sum + d.amount, 0)));
          }
          break;
        }
        case "w2":
          expect(text, where).toContain(String(paper.printed.taxYear));
          expect(text, where).toContain(dollars(paper.printed.wages));
          expect(text, where).toContain(paper.printed.ssn);
          break;
        case "benefit_letter": {
          const l = paper.printed;
          expect(has(...dateForms(l.letterDate)), where).toBe(true);
          expect(text, where).toContain(dollars(l.amount));
          expect(text, where).toContain(l.benefit === "SOCIAL_SECURITY" ? "Social Security" : l.benefit);
          if (l.benefitYear) expect(text, where).toContain(String(l.benefitYear));
          break;
        }
        case "employment_verification":
          expect(has(...dateForms(paper.printed.signedDate)), where).toBe(true);
          expect(text.toLowerCase(), where).toContain("signature");
          break;
      }
    }
  });

  it("never prints a full Social Security number", () => {
    const full = /\b\d{3}-\d{2}-\d{4}\b/;
    for (const picture of pictures.values()) {
      expect(full.test(picture.svg), picture.paperId).toBe(false);
      for (const masked of picture.svg.match(/\b[0-9X]{3}-[0-9X]{2}-\d{4}\b/g) ?? []) {
        expect(masked).toMatch(/^XXX-XX-\d{4}$/);
      }
    }
  });

  it("escapes data in the SVG", () => {
    const paper = structuredClone(byId("0027-m1-a-stub-2026-12-11"));
    if (paper.kind !== "pay_stub") throw new Error("expected a stub");
    paper.printed.employer = `Larkspur & "Sons" <Linen>`;
    const svg = renderPaper(paper).svg;
    expect(svg).toContain("Larkspur &amp; &quot;Sons&quot; &lt;Linen&gt;");
    expect(svg).not.toContain("<Linen>");
  });

  it("uses at least three pay stub layouts, chosen by employer", () => {
    const seen = new Map<string, string>();
    for (const paper of papers) {
      if (paper.kind !== "pay_stub") continue;
      const layout = pictures.get(paper.id)!.layout;
      expect(layout).toBe(stubLayoutFor(paper.printed.employer));
      expect(seen.get(paper.printed.employer) ?? layout).toBe(layout);
      seen.set(paper.printed.employer, layout);
    }
    expect(new Set(seen.values())).toEqual(new Set(stubLayouts));
    expect(stubLayouts.length).toBeGreaterThanOrEqual(3);
  });
});

describe("positionFor", () => {
  const clean = "0027-m1-a-stub-2026-12-11";

  it("returns the printed box when the value matches", () => {
    const boxes = positions[clean].fields;
    expect(positionFor(clean, "gross")).toEqual(boxes.gross);
    expect(positionFor(clean, "gross", 184000)).toEqual(boxes.gross);
    expect(positionFor(clean, "net", 141260)).toEqual(boxes.net);
    expect(positionFor(clean, "payDate", "2026-12-11")).toEqual(boxes.payDate);
    expect(positionFor(clean, "frequency", "biweekly")).toEqual(boxes.frequency);
    expect(positionFor(clean, "period", { start: "2026-11-22", end: "2026-12-05" })).toEqual(boxes.period);
    expect(positionFor(clean, "page", { number: 1, of: 1 })).toEqual(boxes.page);
  });

  it("points at the field a misread value came from (0069: net read as gross)", () => {
    const id = "0069-m1-a-stub-2026-12-11";
    expect(positionFor(id, "gross", 141260)).toEqual(positions[id].fields.net);
    expect(positionFor(id, "gross", 184000)).toEqual(positions[id].fields.gross);
  });

  it("returns null when the value is not on the paper", () => {
    expect(positionFor(clean, "gross", 184001)).toBeNull();
    expect(positionFor(clean, "gross", null)).toBeNull();
    expect(positionFor("no-such-paper", "gross")).toBeNull();
    expect(positionFor(clean, "taxYear")).toBeNull();
    // 0073 prints "Bi-monthly"; a reading of "biweekly" is not what it says.
    const trap = "0073-m1-a-stub-2026-12-15";
    expect(positionFor(trap, "frequency", "biweekly")).toBeNull();
    expect(positionFor(trap, "frequency", "Bi-monthly")).toEqual(positions[trap].fields.frequency);
    // 0219 prints a longer name than the record.
    const name = "0219-m1-a-stub-2026-12-11";
    expect(positionFor(name, "name", "Morgan Kim")).toBeNull();
    expect(positionFor(name, "name", "Morgan Kim-Holt")).toEqual(positions[name].fields.name);
  });

  it("finds 0107 Job B's net but never a gross", () => {
    expect(positionFor(jobB, "net", 64218)).toEqual(positions[jobB].fields.net);
    expect(positionFor(jobB, "gross", 64218)).toEqual(positions[jobB].fields.net);
    expect(positionFor(jobB, "gross", 146500)).toBeNull();
  });
});
