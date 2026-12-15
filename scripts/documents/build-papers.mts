/**
 * Draws every sample paper as a PNG and writes each value's position.
 *
 *   pnpm papers:build            PNGs in public/papers, positions in src/data/generated
 *   pnpm papers:build --measure  re-measure the fonts into templates.ts first
 *
 * Text boxes come from measured font metrics. After drawing, every value is
 * rendered on its own and its real ink is checked against its box, so a box
 * that does not fit its text stops the build.
 */
import { mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import sharp from "sharp";
import { documentCases } from "../../src/lib/documents/cases";
import {
  BOX_PAD,
  FIRST_CHAR,
  LAST_CHAR,
  fontFaces,
  renderPaper,
  type Box,
  type FontKey,
  type FontMetrics,
} from "../../src/lib/documents/templates";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const templatesFile = join(root, "src/lib/documents/templates.ts");
const outDir = join(root, "public/papers");
const positionsFile = join(root, "src/data/generated/paper-positions.json");

/** A pixel counts as ink above this coverage, when measuring and when checking. */
const INK = 0.25;
/** How far real ink may sit from a computed edge, in pixels. */
const TOLERANCE = 1.5;

type Raster = { data: Buffer; width: number; height: number; channels: number };

async function rasterise(svg: string): Promise<Raster> {
  const { data, info } = await sharp(Buffer.from(svg))
    .greyscale()
    .raw()
    .toBuffer({ resolveWithObject: true });
  return { data, width: info.width, height: info.height, channels: info.channels };
}

const coverage = (r: Raster, x: number, y: number) => (255 - r.data[(y * r.width + x) * r.channels]) / 255;

/** Ink bounds inside a band of rows, as pixel edges. */
function inkBounds(r: Raster, top: number, bottom: number) {
  let left = Infinity;
  let right = -Infinity;
  let first = Infinity;
  let last = -Infinity;
  for (let y = top; y < bottom; y++) {
    for (let x = 0; x < r.width; x++) {
      if (coverage(r, x, y) > INK) {
        if (x < left) left = x;
        if (x + 1 > right) right = x + 1;
        if (y < first) first = y;
        if (y + 1 > last) last = y + 1;
      }
    }
  }
  return left === Infinity ? null : { left, right, top: first, bottom: last };
}

// ---------------------------------------------------------------------------
// Measuring

const SIZE = 200;
const LINE = 300;
const BASE = 200;
const X0 = 40;
const CANVAS = 900;
const PER_SVG = 100;

const xml = (s: string) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");

/** Renders each string on its own line and hands back the raster and its line count. */
async function renderLines(
  strings: string[],
  font: FontKey,
  each: (r: Raster, line: number, index: number) => void,
) {
  const face = fontFaces[font];
  for (let i = 0; i < strings.length; i += PER_SVG) {
    const chunk = strings.slice(i, i + PER_SVG);
    const height = chunk.length * LINE;
    const texts = chunk
      .map((s, j) => `<text x="${X0}" y="${j * LINE + BASE}" xml:space="preserve">${xml(s)}</text>`)
      .join("");
    const svg =
      `<svg xmlns="http://www.w3.org/2000/svg" width="${CANVAS}" height="${height}">` +
      `<rect width="${CANVAS}" height="${height}" fill="#fff"/>` +
      `<g font-family="${face.family}" font-weight="${face.weight}" font-style="${face.style}" font-size="${SIZE}" fill="#000">` +
      `${texts}</g></svg>`;
    const r = await rasterise(svg);
    chunk.forEach((_, j) => each(r, j, i + j));
  }
}

/** Right edge of the ink on a line, with the last column's coverage as the fraction. */
function rightEdge(r: Raster, line: number) {
  for (let x = r.width - 1; x >= 0; x--) {
    let max = 0;
    for (let y = line * LINE; y < (line + 1) * LINE; y++) max = Math.max(max, coverage(r, x, y));
    if (max > 0.02) return x + max;
  }
  throw new Error("No ink on line");
}

async function measureFont(font: FontKey): Promise<FontMetrics> {
  const chars: string[] = [];
  for (let c = FIRST_CHAR; c <= LAST_CHAR; c++) chars.push(String.fromCharCode(c));
  // A bar after each run marks where the run's advance ends.
  const widths = async (runs: string[]) => {
    const out: number[] = [];
    await renderLines(
      runs.map((s) => `${s}|`),
      font,
      (r, line, i) => (out[i] = rightEdge(r, line)),
    );
    return out;
  };
  const [bar] = await widths([""]);
  const adv = (await widths(chars)).map((edge) => (edge - bar) / SIZE);

  const ink: (number[] | null)[] = [];
  await renderLines(chars, font, (r, line, i) => {
    const b = inkBounds(r, line * LINE, (line + 1) * LINE);
    ink[i] = b
      ? [b.left - X0, b.right - X0, line * LINE + BASE - b.top, b.bottom - (line * LINE + BASE)].map((v) =>
          Math.round((v / SIZE) * 1000),
        )
      : null;
  });

  const pairs = chars.flatMap((a) => chars.map((b) => a + b));
  const pairWidths = await widths(pairs);
  const kern: [string, number][] = [];
  pairs.forEach((pair, i) => {
    const k = (pairWidths[i] - bar) / SIZE - adv[chars.indexOf(pair[0])] - adv[chars.indexOf(pair[1])];
    if (Math.abs(k) >= 0.004) kern.push([pair, Math.round(k * 10000)]);
  });
  return { adv: adv.map((v) => Math.round(v * 10000)), ink, kern };
}

async function measure() {
  const lines: string[] = [];
  for (const font of Object.keys(fontFaces) as FontKey[]) {
    const started = Date.now();
    const m = await measureFont(font);
    console.log(`measured ${font}: ${m.kern.length} kerning pairs, ${Date.now() - started} ms`);
    lines.push(`  ${font}: ${JSON.stringify(m)},`);
  }
  const source = readFileSync(templatesFile, "utf8");
  const start = source.indexOf("// BEGIN FONT METRICS");
  const end = source.indexOf("// END FONT METRICS");
  if (start < 0 || end < 0) throw new Error("Metrics markers not found in templates.ts");
  const header = source.slice(start, source.indexOf("\n", start) + 1);
  const block =
    header +
    `// prettier-ignore\nexport const FONT_METRICS: Record<FontKey, FontMetrics> | null = {\n${lines.join("\n")}\n};\n`;
  writeFileSync(templatesFile, source.slice(0, start) + block + source.slice(end));
  console.log("wrote font metrics to templates.ts; run again without --measure to draw the papers");
}

// ---------------------------------------------------------------------------
// Drawing

const blackText = (svg: string) => svg.replace(/ fill="[^"]*"/g, ' fill="#000000"');

/** Renders one value alone and checks its ink against the computed box. */
async function checkInk(width: number, height: number, fragment: string, expected: Box) {
  const svg =
    `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}">` +
    `<rect width="${width}" height="${height}" fill="#fff"/>${blackText(fragment)}</svg>`;
  const r = await rasterise(svg);
  const found = inkBounds(r, 0, r.height);
  if (!found) throw new Error("no ink");
  const diffs = [
    found.left - expected.x,
    found.top - expected.y,
    found.right - (expected.x + expected.w),
    found.bottom - (expected.y + expected.h),
  ];
  return Math.max(...diffs.map(Math.abs));
}

async function draw() {
  mkdirSync(outDir, { recursive: true });
  mkdirSync(dirname(positionsFile), { recursive: true });
  const papers = documentCases.flatMap((c) => c.papers);
  const positions: Record<string, { width: number; height: number; fields: Record<string, Box> }> = {};
  const wanted = new Set<string>();
  const layouts: Record<string, number> = {};
  let total = 0;
  let largest = { id: "", bytes: 0 };
  let worst = { id: "", field: "", off: 0 };

  for (const paper of papers) {
    const picture = renderPaper(paper);
    layouts[picture.layout] = (layouts[picture.layout] ?? 0) + 1;

    for (const [field, box] of Object.entries(picture.ink)) {
      const off = await checkInk(
        picture.page.width,
        picture.page.height,
        picture.fieldSvg[field as never]!,
        box,
      );
      if (off > worst.off) worst = { id: paper.id, field, off };
      if (off > TOLERANCE) {
        throw new Error(`${paper.id}: ink of ${field} is ${off.toFixed(2)}px from its measured box`);
      }
    }
    for (const box of Object.values(picture.fields)) {
      const m = picture.mark;
      const apart = box.x >= m.x + m.w || m.x >= box.x + box.w || box.y >= m.y + m.h || m.y >= box.y + box.h;
      if (!apart) throw new Error(`${paper.id}: the sample mark overlaps a value`);
    }

    let image = sharp(Buffer.from(picture.svg));
    if (picture.crop) {
      // Render the whole page first, then cut it, so nothing outside the crop survives.
      const full = await image.png().toBuffer();
      const { x, y, w, h } = picture.crop;
      image = sharp(full).extract({ left: x, top: y, width: w, height: h });
    }
    const png = await image
      .png({ palette: true, colours: 16, dither: 0.4, compressionLevel: 9, effort: 10 })
      .toBuffer({ resolveWithObject: true });
    if (png.info.width !== picture.width || png.info.height !== picture.height) {
      throw new Error(
        `${paper.id}: picture is ${png.info.width}x${png.info.height}, expected ${picture.width}x${picture.height}`,
      );
    }
    const file = `${paper.id}.png`;
    wanted.add(file);
    writeFileSync(join(outDir, file), png.data);
    total += png.data.length;
    if (png.data.length > largest.bytes) largest = { id: paper.id, bytes: png.data.length };
    positions[paper.id] = {
      width: picture.width,
      height: picture.height,
      fields: picture.fields as Record<string, Box>,
    };
  }

  for (const file of readdirSync(outDir)) {
    if (!wanted.has(file)) {
      rmSync(join(outDir, file));
      console.log(`removed ${file}`);
    }
  }
  writeFileSync(positionsFile, JSON.stringify(positions, null, 2) + "\n");

  const kb = (n: number) => `${(n / 1024).toFixed(1)} KB`;
  console.log(`drew ${papers.length} papers: ${JSON.stringify(layouts)}`);
  console.log(
    `total ${kb(total)}, average ${kb(total / papers.length)}, largest ${largest.id} ${kb(largest.bytes)}`,
  );
  console.log(
    `boxes padded by ${BOX_PAD}px; worst ink edge ${worst.off.toFixed(2)}px (${worst.id} ${worst.field})`,
  );
}

if (process.argv.includes("--measure")) await measure();
else await draw();
