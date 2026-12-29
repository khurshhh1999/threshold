import { NextResponse } from "next/server";
import { z } from "zod";
import { seed, type Household } from "@/lib/engine";
import { documentCases } from "@/lib/documents/cases";
import { checkHousehold } from "@/lib/documents/check";
import { sampleReviewDate } from "@/lib/documents/rules";
import { buildRequestTemplate, composeRequest } from "@/lib/documents/wording";
import { wordRequestWithClaude } from "@/server/documents";
import { clientIp, readCapped, sameOrigin } from "@/server/request";

export const maxDuration = 60;

// Only a household's id. The list is worked out here from stored data.
const requestSchema = z.strictObject({
  householdId: z.string().regex(/^HH-\d{4}$/),
});

const cases = new Map(documentCases.map((c) => [c.householdId, c]));
let households: Map<string, Household> | null = null;
const householdById = (id: string) => {
  households ??= new Map(seed().map((h) => [h.id, h]));
  return households.get(id);
};

const json = (body: unknown, status = 200) =>
  NextResponse.json(body, { status, headers: { "Cache-Control": "no-store" } });

export async function POST(request: Request) {
  if (!sameOrigin(request)) return json({ error: "Forbidden" }, 403);
  const body = await readCapped(request, 512);
  if (body === null) return json({ error: "Request too large" }, 413);
  let householdId: string;
  try {
    householdId = requestSchema.parse(JSON.parse(body)).householdId;
  } catch {
    return json({ error: "Invalid request" }, 400);
  }
  const packet = cases.get(householdId);
  const household = householdById(householdId);
  if (!packet || !household) return json({ error: "Not found" }, 404);

  // Code builds the list. No caseworker actions: the route accepts only an id.
  const check = checkHousehold(household, packet, sampleReviewDate);
  const template = buildRequestTemplate(check);
  const { itemIds, signature } = template;
  if (!check.stillNeeded.length) return json({ source: "template", text: template.text, itemIds, signature });

  const worded = await wordRequestWithClaude({
    ip: clientIp(request),
    items: check.stillNeeded,
    noPapers: packet.papers.length === 0,
  });
  if (worded.ok)
    return json({ source: "claude", text: composeRequest(check.stillNeeded, worded.value), itemIds, signature });
  return json({ source: "template", text: template.text, itemIds, signature });
}
