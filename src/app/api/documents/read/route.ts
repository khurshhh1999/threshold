import { NextResponse } from "next/server";
import { z } from "zod";
import { documentCases } from "@/lib/documents/cases";
import type { Paper } from "@/lib/documents/types";
import { loadPaperImage, readPaperWithClaude, type Fallback } from "@/server/documents";
import { clientIp, readCapped, sameOrigin } from "@/server/request";

export const maxDuration = 60;

// Only a prepared paper's id. Never an image, a path or free text.
const requestSchema = z.strictObject({
  paperId: z.string().min(1).max(100).regex(/^[A-Za-z0-9-]+$/),
});

const papers = new Map<string, Paper>(documentCases.flatMap((c) => c.papers.map((p) => [p.id, p])));

const notices: Record<Fallback | "no_picture", string> = {
  no_picture: "This paper's picture isn't available for a live reading. Showing the stored reading.",
  unavailable: "Live reading isn't available here. Showing the stored reading.",
  limit: "The live reading limit has been reached for now. Showing the stored reading.",
  bad_output: "The live reading didn't come back in a usable form. Showing the stored reading.",
  error: "The live reading didn't work this time. Showing the stored reading.",
};

const json = (body: unknown, status = 200) =>
  NextResponse.json(body, { status, headers: { "Cache-Control": "no-store" } });

export async function POST(request: Request) {
  if (!sameOrigin(request)) return json({ error: "Forbidden" }, 403);
  const body = await readCapped(request, 512);
  if (body === null) return json({ error: "Request too large" }, 413);
  let paperId: string;
  try {
    paperId = requestSchema.parse(JSON.parse(body)).paperId;
  } catch {
    return json({ error: "Invalid request" }, 400);
  }
  const paper = papers.get(paperId);
  if (!paper) return json({ error: "Not found" }, 404);

  // The file name comes from the matched record, never from the request.
  const png = await loadPaperImage(paper.id);
  if (!png) return json({ source: "stored", notice: notices.no_picture });
  const result = await readPaperWithClaude({ ip: clientIp(request), kind: paper.kind, png });
  if (result.ok) return json({ source: "live", fields: result.value });
  return json({ source: "stored", notice: notices[result.reason] });
}
