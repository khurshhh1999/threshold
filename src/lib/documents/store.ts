import { z } from "zod";
import { evaluate, money, programs as thresholdPrograms, type Household, type Outcome } from "../engine";
import { payFrequencies } from "../extraction";
import { documentCases, type DocumentCase } from "./cases";
import { checkHousehold, validateAction } from "./check";
import { fieldNames } from "./papers";
import { rulesVersion, sampleReviewDate } from "./rules";
import { nameReasons, type HouseholdCheck, type Packet, type PersonAction, type ReadFields, type ValueField } from "./types";
import { householdItems, requestSignature } from "./wording";

/**
 * Saved document state for this browser, under its own storage key, and the
 * pure rules for changing it. The screens call these functions; nothing here
 * touches the browser, so every rule can be tested.
 *
 * What is saved per household: a caseworker's actions, any live readings, an
 * approved request and a confirmed income. Answers are never saved; they are
 * worked out again by the checker each time. Every household here is a sample,
 * so every check uses the samples' review date, never today.
 */

export const DOCUMENTS_KEY = "threshold-documents-v1";
export const STATE_VERSION = 1;

export type Role = "caseworker" | "program_admin" | "auditor" | string;

// ---------------------------------------------------------------------------
// Shapes

const issue = z.enum(["cut_off", "unreadable", "on_a_later_page"]);
const readValue = z.object({
  value: z.unknown(),
  evidence: z.string().max(400),
  confidence: z.number().min(0).max(1),
  issue: issue.optional(),
});
const fieldKeys = Object.keys(fieldNames) as ValueField[];
const readFields = z.object(
  Object.fromEntries(fieldKeys.map((k) => [k, readValue.optional()])) as Record<
    ValueField,
    z.ZodOptional<typeof readValue>
  >,
);

const id = z.string().min(1).max(100);
const actionSchema = z.discriminatedUnion("kind", [
  z.object({
    kind: z.literal("correct_value"),
    paperId: id,
    field: z.string().max(40),
    value: z.union([z.number(), z.string().max(200)]),
  }),
  z.object({
    kind: z.literal("confirm_frequency"),
    memberId: id,
    jobId: id,
    frequency: z.enum(payFrequencies),
  }),
  z.object({
    kind: z.literal("accept_name"),
    memberId: id,
    nameOnPaper: z.string().max(120),
    reason: z.enum(nameReasons),
  }),
]);

const when = z.string().max(40);
const approvalSchema = z.object({
  signature: z.string().max(80),
  itemIds: z.array(z.string().max(80)).max(30),
  text: z.string().max(12000),
  source: z.enum(["template", "claude"]),
  at: when,
  rulesVersion: z.string().max(60),
});
const changeSchema = z.object({
  program: z.string().max(60),
  from: z.string().max(20),
  to: z.string().max(20),
});
const confirmedSchema = z.object({
  annual: z.number().int().positive(),
  at: when,
  rulesVersion: z.string().max(60),
  changes: z.array(changeSchema).max(10),
});
const liveSchema = z.object({ fields: readFields, at: when });
const householdSchema = z.object({
  // Each action and live reading is checked on its own below, so one bad entry doesn't lose the rest.
  actions: z.array(z.unknown()).max(60).default([]),
  live: z.record(z.string(), z.unknown()).default({}),
  approved: approvalSchema.optional(),
  confirmed: confirmedSchema.optional(),
});

export type Approval = z.infer<typeof approvalSchema>;
export type Confirmed = z.infer<typeof confirmedSchema>;
export type EligibilityChange = z.infer<typeof changeSchema>;
export type HouseholdDocs = {
  actions: PersonAction[];
  live: Record<string, { fields: ReadFields; at: string }>;
  approved?: Approval;
  confirmed?: Confirmed;
};
export type DocumentsState = { version: typeof STATE_VERSION; households: Record<string, HouseholdDocs> };

export const emptyState = (): DocumentsState => ({ version: STATE_VERSION, households: {} });
export const emptyHousehold = (): HouseholdDocs => ({ actions: [], live: {} });

const cases = new Map(documentCases.map((c) => [c.householdId, c]));
export const caseFor = (householdId: string): DocumentCase | undefined => cases.get(householdId);

// ---------------------------------------------------------------------------
// Parsing saved data. Anything old, broken or about papers that don't exist is dropped, never trusted.

/** One household's saved entry, or null when it can't be used. Actions that no longer apply are dropped. */
export function parseHousehold(householdId: string, input: unknown): HouseholdDocs | null {
  const packet = caseFor(householdId);
  if (!packet) return null;
  const parsed = householdSchema.safeParse(input);
  if (!parsed.success) return null;
  const { actions: raw, live: rawLive, approved, confirmed } = parsed.data;
  const shaped = raw.flatMap((a) => {
    const r = actionSchema.safeParse(a);
    return r.success ? [r.data as PersonAction] : [];
  });
  const actions = shaped.filter((a) => validateAction(packet, a, sampleReviewDate, shaped) === null);
  const live: HouseholdDocs["live"] = {};
  for (const [paperId, entry] of Object.entries(rawLive)) {
    const r = liveSchema.safeParse(entry);
    if (r.success && packet.papers.some((p) => p.id === paperId))
      live[paperId] = r.data as HouseholdDocs["live"][string];
  }
  return {
    actions,
    live,
    ...(approved && { approved }),
    ...(confirmed && { confirmed }),
  };
}

/** The whole saved state from its stored text. Never throws. */
export function parseState(raw: string | null | undefined): DocumentsState {
  if (!raw) return emptyState();
  let data: unknown;
  try {
    data = JSON.parse(raw);
  } catch {
    return emptyState();
  }
  const shape = z
    .object({ version: z.literal(STATE_VERSION), households: z.record(z.string(), z.unknown()) })
    .safeParse(data);
  // A different version is older or newer than this code understands: start again rather than guess.
  if (!shape.success) return emptyState();
  const households: DocumentsState["households"] = {};
  for (const [hid, entry] of Object.entries(shape.data.households)) {
    const parsed = parseHousehold(hid, entry);
    if (parsed) households[hid] = parsed;
  }
  return { version: STATE_VERSION, households };
}

export const serialize = (state: DocumentsState) => JSON.stringify(state);

export const householdDocs = (state: DocumentsState, householdId: string): HouseholdDocs =>
  state.households[householdId] ?? emptyHousehold();

const withHousehold = (state: DocumentsState, householdId: string, next: HouseholdDocs): DocumentsState => ({
  ...state,
  households: { ...state.households, [householdId]: next },
});

// ---------------------------------------------------------------------------
// Who can do what

export type Access = { view: boolean; act: boolean; reason: string | null };

/**
 * Caseworkers act. Program admins see papers and answers but change nothing.
 * Auditors never see papers, because papers carry names their view masks.
 * Until the saved role has loaded, nobody sees anything.
 */
export function access(role: Role, ready = true): Access {
  if (!ready) return { view: false, act: false, reason: "Loading your role." };
  if (role === "caseworker") return { view: true, act: true, reason: null };
  if (role === "program_admin")
    return {
      view: true,
      act: false,
      reason:
        "Program admins can see papers and answers. Only a caseworker can correct values, settle questions, approve a request or confirm income.",
    };
  return {
    view: false,
    act: false,
    reason: "Auditors can't open papers, because papers show names that the auditor view masks.",
  };
}

// ---------------------------------------------------------------------------
// Readings and the check

/** Corrections are made against one reading. While a live reading is shown, corrections to that paper are set aside. */
export function setAsideCorrections(docs: HouseholdDocs) {
  return docs.actions.filter((a) => a.kind === "correct_value" && docs.live[a.paperId]);
}

export function activeActions(docs: HouseholdDocs): PersonAction[] {
  return docs.actions.filter((a) => !(a.kind === "correct_value" && docs.live[a.paperId]));
}

/** The packet with any live reading in place of the stored one. */
export function packetWithReadings(packet: Packet, docs: HouseholdDocs): Packet {
  if (!Object.keys(docs.live).length) return packet;
  return {
    ...packet,
    readings: packet.readings.map((r) =>
      docs.live[r.paperId] ? { paperId: r.paperId, source: "stored" as const, fields: docs.live[r.paperId].fields } : r,
    ),
  };
}

export type ReadingLabel = "Stored reading" | "Stored reading with a planted mistake" | "Live reading";

export function readingLabel(packet: Packet, docs: HouseholdDocs, paperId: string): ReadingLabel {
  if (docs.live[paperId]) return "Live reading";
  return packet.readings.find((r) => r.paperId === paperId)?.source === "stored_with_planted_mistake"
    ? "Stored reading with a planted mistake"
    : "Stored reading";
}

export type ConfirmationState = "none" | "valid" | "changed";

/**
 * A confirmed income counts only while the household still holds it: the same
 * figure, saved with the caseworker-confirmed source. Anything else, for
 * example an older copy of the household saved over it from another tab,
 * means the saved income has changed since it was confirmed.
 */
export function confirmationState(docs: HouseholdDocs, household: Household): ConfirmationState {
  if (!docs.confirmed) return "none";
  return household.income === docs.confirmed.annual && household.provenance?.income?.source === CONFIRMED_SOURCE
    ? "valid"
    : "changed";
}

/** What this browser holds for a household, without a confirmation that no longer matches the household. */
export function currentDocs(docs: HouseholdDocs, household: Household): HouseholdDocs {
  if (confirmationState(docs, household) !== "changed") return docs;
  const rest = { ...docs };
  delete rest.confirmed;
  return rest;
}

const docsFor = (state: DocumentsState, household: Household) =>
  currentDocs(householdDocs(state, household.id), household);

export type ApprovalStatus = "none" | "current" | "stale";

/** An approval counts only while what is needed is exactly what was approved. */
export function approvalStatus(docs: HouseholdDocs, check: Pick<HouseholdCheck, "stillNeeded">): ApprovalStatus {
  if (!docs.approved) return "none";
  return docs.approved.signature === requestSignature(check.stillNeeded) ? "current" : "stale";
}

/** Run the checker on what this browser holds for one household. */
export function checkFor(household: Household, packet: Packet, saved: HouseholdDocs): HouseholdCheck {
  const docs = currentDocs(saved, household);
  const shown = packetWithReadings(packet, docs);
  const actions = activeActions(docs);
  const first = checkHousehold(household, shown, sampleReviewDate, actions);
  // An approved request finishes a household only when the request was all that was left to do.
  const requested = first.queue === "Request needed" && approvalStatus(docs, first) === "current";
  const done = !!docs.confirmed || requested;
  return done ? checkHousehold(household, shown, sampleReviewDate, actions, { done: true }) : first;
}

// ---------------------------------------------------------------------------
// Actions. Each returns the next state, or the same state and a reason when it can't apply.

export type ActionResult = { state: DocumentsState; error: string | null };
const refuse = (state: DocumentsState, error: string): ActionResult => ({ state, error });

function canChange(state: DocumentsState, role: Role, household: Household): string | null {
  const who = access(role);
  if (!who.act) return who.reason ?? "This role can't change papers.";
  if (!caseFor(household.id)) return "No sample papers for this household.";
  if (docsFor(state, household).confirmed) return "Income is already confirmed for this household.";
  return null;
}

/** Correct a value, confirm a pay frequency or accept a name. A newer choice replaces an older one for the same thing. */
export function applyAction(
  state: DocumentsState,
  role: Role,
  household: Household,
  action: PersonAction,
): ActionResult {
  const blocked = canChange(state, role, household);
  if (blocked) return refuse(state, blocked);
  const householdId = household.id;
  const packet = caseFor(householdId)!;
  const docs = householdDocs(state, householdId);
  if (action.kind === "correct_value" && docs.live[action.paperId])
    return refuse(state, "Return to the stored reading before correcting this paper.");
  const same = (a: PersonAction) =>
    a.kind === action.kind &&
    (a.kind === "correct_value" && action.kind === "correct_value"
      ? a.paperId === action.paperId && a.field === action.field
      : a.kind === "confirm_frequency" && action.kind === "confirm_frequency"
        ? a.memberId === action.memberId && a.jobId === action.jobId
        : a.kind === "accept_name" && action.kind === "accept_name"
          ? a.memberId === action.memberId && a.nameOnPaper === action.nameOnPaper
          : false);
  const others = docs.actions.filter((a) => !same(a));
  const invalid = validateAction(packet, action, sampleReviewDate, others);
  if (invalid) return refuse(state, invalid);
  return { state: withHousehold(state, householdId, { ...docs, actions: [...others, action] }), error: null };
}

/** Take back a correction. Only before income is confirmed. */
export function undoCorrection(
  state: DocumentsState,
  role: Role,
  household: Household,
  paperId: string,
  field: string,
): ActionResult {
  return removeActions(
    state,
    role,
    household,
    (a) => a.kind === "correct_value" && a.paperId === paperId && a.field === field,
    "There is no correction to undo.",
  );
}

export type SettledQuestion =
  | { kind: "confirm_frequency"; memberId: string; jobId: string }
  | { kind: "accept_name"; memberId: string; nameOnPaper: string };

const sameName = (a: string, b: string) => a.trim().toLowerCase() === b.trim().toLowerCase();

/** Take back a confirmed pay frequency or an accepted name. Only before income is confirmed. */
export function undoSettled(
  state: DocumentsState,
  role: Role,
  household: Household,
  question: SettledQuestion,
): ActionResult {
  return question.kind === "confirm_frequency"
    ? removeActions(
        state,
        role,
        household,
        (a) => a.kind === "confirm_frequency" && a.memberId === question.memberId && a.jobId === question.jobId,
        "There is no confirmed pay frequency to undo.",
      )
    : removeActions(
        state,
        role,
        household,
        (a) =>
          a.kind === "accept_name" && a.memberId === question.memberId && sameName(a.nameOnPaper, question.nameOnPaper),
        "There is no accepted name to undo.",
      );
}

function removeActions(
  state: DocumentsState,
  role: Role,
  household: Household,
  matches: (a: PersonAction) => boolean,
  nothing: string,
): ActionResult {
  const blocked = canChange(state, role, household);
  if (blocked) return refuse(state, blocked);
  const packet = caseFor(household.id)!;
  const docs = householdDocs(state, household.id);
  const kept = docs.actions.filter((a) => !matches(a));
  if (kept.length === docs.actions.length) return refuse(state, nothing);
  // Anything that leaned on what was taken back is dropped too, as it would be when the saved data is read again.
  const actions = kept.filter((a) => validateAction(packet, a, sampleReviewDate, kept) === null);
  return { state: withHousehold(state, household.id, { ...docs, actions }), error: null };
}

export function setLiveReading(
  state: DocumentsState,
  role: Role,
  household: Household,
  paperId: string,
  fields: ReadFields,
  at: string,
): ActionResult {
  const blocked = canChange(state, role, household);
  if (blocked) return refuse(state, blocked);
  const householdId = household.id;
  if (!caseFor(householdId)!.papers.some((p) => p.id === paperId)) return refuse(state, "Unknown paper.");
  const parsed = readFields.safeParse(fields);
  if (!parsed.success) return refuse(state, "The live reading wasn't in a usable form.");
  const docs = householdDocs(state, householdId);
  return {
    state: withHousehold(state, householdId, {
      ...docs,
      live: { ...docs.live, [paperId]: { fields: parsed.data as ReadFields, at } },
    }),
    error: null,
  };
}

export function clearLiveReading(state: DocumentsState, role: Role, household: Household, paperId: string): ActionResult {
  const blocked = canChange(state, role, household);
  if (blocked) return refuse(state, blocked);
  const householdId = household.id;
  const docs = householdDocs(state, householdId);
  if (!docs.live[paperId]) return { state, error: null };
  const live = { ...docs.live };
  delete live[paperId];
  return { state: withHousehold(state, householdId, { ...docs, live }), error: null };
}

/** Why a request can't be approved now, or null. A live reading never approves anything. */
export function approveBlocked(docs: HouseholdDocs, check: HouseholdCheck, role: Role): string | null {
  const who = access(role);
  if (!who.act) return who.reason;
  if (docs.confirmed) return "Income is already confirmed for this household.";
  if (Object.keys(docs.live).length)
    return "A live reading is on screen. Return to the stored reading to approve a request.";
  if (!check.stillNeeded.length) return "Nothing is needed from the household right now.";
  if (!householdItems(check.stillNeeded).length) return "Nothing is needed from the household right now. Lead is reference only.";
  if (approvalStatus(docs, check) === "current") return "This request is already approved.";
  return null;
}

export function approveRequest(
  state: DocumentsState,
  role: Role,
  household: Household,
  draft: { signature: string; itemIds: string[]; text: string; source: "template" | "claude" },
  at: string,
): ActionResult {
  const packet = caseFor(household.id);
  if (!packet) return refuse(state, "No sample papers for this household.");
  const saved = householdDocs(state, household.id);
  const docs = currentDocs(saved, household);
  const check = checkFor(household, packet, docs);
  const blocked = approveBlocked(docs, check, role);
  if (blocked) return refuse(state, blocked);
  if (draft.signature !== requestSignature(check.stillNeeded))
    return refuse(state, "The draft no longer matches what is needed. Look at the new draft first.");
  return {
    state: withHousehold(state, household.id, { ...saved, approved: { ...draft, at, rulesVersion } }),
    error: null,
  };
}

// ---------------------------------------------------------------------------
// Confirming income

/** Why income can't be confirmed now: the checker's reasons and the screen's own. Empty when it can. */
export function confirmBlocked(docs: HouseholdDocs, check: HouseholdCheck, role: Role): string[] {
  const who = access(role);
  if (!who.act) return [who.reason ?? "This role can't confirm income."];
  if (docs.confirmed) return ["Income is already confirmed for this household."];
  if (Object.keys(docs.live).length)
    return ["A live reading is on screen. Income is confirmed only from the stored reading and your own checks."];
  return check.confirmation.allowed ? [] : check.confirmation.reasons;
}

const forwardFrom = ["not_contacted", "screened"];
/** Status moves to docs verified only from not contacted or screened. Never backwards. */
export const nextStatus = (status: string) => (forwardFrom.includes(status) ? "docs_verified" : status);

export const CONFIRMED_SOURCE = "caseworker_confirmed";

/** The patch saved through update(). No names, no document text: update() logs it. */
export function confirmPatch(household: Household, check: HouseholdCheck): Partial<Household> | null {
  if (!check.confirmation.allowed) return null;
  const sum = check.confirmation.parts.map((p) => p.text).join(" + ");
  const kinds = [
    ...new Set(
      check.papers
        .filter((p) => p.kind === "pay_stub" || p.kind === "benefit_letter")
        .map((p) => (p.kind === "pay_stub" ? "pay stubs" : "Social Security letter")),
    ),
  ];
  const patch: Partial<Household> = {
    income: check.confirmation.annual,
    verified: true,
    provenance: {
      ...household.provenance,
      income: {
        source: CONFIRMED_SOURCE,
        confidence: 1,
        evidence: `Confirmed by a caseworker from ${kinds.join(" and ")}, document rules ${check.rulesVersion}: ${sum}`,
      },
    },
  };
  const status = nextStatus(household.status);
  if (status !== household.status) patch.status = status;
  return patch;
}

const outcomeWords: Record<Outcome, string> = {
  eligible: "eligible",
  ineligible: "ineligible",
  needs_info: "needs info",
  deferred: "deferred",
};

/** Programs whose eligibility changes, in Threshold's order. */
export function eligibilityChanges(before: Household, after: Household): EligibilityChange[] {
  const was = evaluate(before);
  const now = evaluate(after);
  return thresholdPrograms.flatMap((p) => {
    const a = was.find((r) => r.program.id === p.id)!.outcome;
    const b = now.find((r) => r.program.id === p.id)!.outcome;
    return a === b ? [] : [{ program: p.short, from: outcomeWords[a], to: outcomeWords[b] }];
  });
}

export const changeText = (c: EligibilityChange) => `${c.program}: ${c.from} to ${c.to}`;

export type ConfirmResult = {
  state: DocumentsState;
  error: string | null;
  /** Null when nothing should be saved, for example a second click. */
  patch: Partial<Household> | null;
  changes: EligibilityChange[];
};

export const FIGURE_CHANGED =
  "The income figure changed after it was shown, so nothing was saved. Check the new figure and confirm again.";

/**
 * Confirm income once. `shown` is the annual figure the caseworker saw and
 * agreed to: if the checker's figure is different now, nothing is saved.
 * A second call, or a call that isn't allowed, changes nothing.
 */
export function confirmIncome(
  state: DocumentsState,
  role: Role,
  household: Household,
  at: string,
  shown: number,
): ConfirmResult {
  const packet = caseFor(household.id);
  const none = (error: string): ConfirmResult => ({ state, error, patch: null, changes: [] });
  if (!packet) return none("No sample papers for this household.");
  const docs = docsFor(state, household);
  const check = checkFor(household, packet, docs);
  const blocked = confirmBlocked(docs, check, role);
  if (blocked.length) return none(blocked[0]);
  if (check.confirmation.annual !== shown) return none(FIGURE_CHANGED);
  const patch = confirmPatch(household, check)!;
  const changes = eligibilityChanges(household, { ...household, ...patch });
  const confirmed: Confirmed = { annual: patch.income as number, at, rulesVersion, changes };
  return { state: withHousehold(state, household.id, { ...docs, confirmed }), error: null, patch, changes };
}

// ---------------------------------------------------------------------------
// Activity entries. Ids, field names, fixed reasons and numbers only.

export type LogKind =
  | "paper_read"
  | "value_corrected"
  | "correction_undone"
  | "question_settled"
  | "frequency_undone"
  | "name_undone"
  | "request_approved"
  | "income_confirmed";

export function logEntry(
  kind: LogKind,
  facts: {
    householdId: string;
    paperId?: string;
    field?: string;
    value?: number | string;
    detail?: string;
    count?: number;
    papers?: number;
    annual?: number;
    source?: string;
  },
): { action: string; entity: string; detail: string } {
  const parts = [`rules ${rulesVersion}`, `household ${facts.householdId}`];
  if (facts.paperId) parts.push(`paper ${facts.paperId}`);
  if (facts.field) parts.push(`field ${facts.field}`);
  // Numbers only: a corrected employer or name is document text and stays out.
  if (typeof facts.value === "number") parts.push(`value ${facts.value}`);
  if (facts.detail) parts.push(facts.detail);
  if (facts.source) parts.push(`source ${facts.source}`);
  if (facts.count !== undefined) parts.push(`items ${facts.count}`);
  if (facts.papers !== undefined) parts.push(`papers ${facts.papers}`);
  if (facts.annual !== undefined) parts.push(`annual ${facts.annual}`);
  return { action: `documents.${kind}`, entity: facts.householdId, detail: parts.join("; ") };
}

/** A log line for a settled question. Fixed words only. */
export function settledDetail(action: PersonAction): string {
  switch (action.kind) {
    case "confirm_frequency":
      return `pay frequency ${action.frequency} for ${action.memberId}/${action.jobId}`;
    case "accept_name":
      return `name accepted for ${action.memberId}: ${action.reason}`;
    default:
      return "value corrected";
  }
}

/** A log line for taking a settled question back. Fixed words only: never the name itself. */
export function undoneDetail(question: SettledQuestion): string {
  return question.kind === "confirm_frequency"
    ? `pay frequency undone for ${question.memberId}/${question.jobId}`
    : `name acceptance undone for ${question.memberId}`;
}

// ---------------------------------------------------------------------------
// The queue

export type QueueRow = {
  householdId: string;
  ref: string;
  name: string;
  story: string;
  main: boolean;
  papers: number;
  paperKinds: string;
  needed: string;
  queue: HouseholdCheck["queue"];
  check: HouseholdCheck;
};

const kindWords: Record<string, string> = {
  pay_stub: "pay stub",
  w2: "W-2",
  benefit_letter: "benefit letter",
  employment_verification: "employment form",
};

function summariseKinds(packet: Packet) {
  const counts = new Map<string, number>();
  for (const p of packet.papers) counts.set(p.kind, (counts.get(p.kind) ?? 0) + 1);
  if (!counts.size) return "None";
  return [...counts.entries()].map(([k, n]) => `${n} ${kindWords[k]}${n > 1 ? "s" : ""}`).join(", ");
}

export const INCOME_CHANGED = "The saved income has changed since it was confirmed.";

/** Why the papers are unlocked again: what was confirmed against what the household holds now. */
export function changedText(confirmed: number, held: number | null) {
  if (held === confirmed)
    return `The confirmation of ${money(confirmed)} is no longer saved on the household, though the figure is the same.`;
  return `${INCOME_CHANGED} ${money(confirmed)} was confirmed, but the household now holds ${held === null ? "no income" : money(held)}.`;
}

/** The day a saved moment fell on where the caseworker is, as YYYY-MM-DD. */
export function localDay(at: string) {
  const d = new Date(at);
  const two = (n: number) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())}`;
}

/** What the queue says is needed: one short line from the checker's own results. */
export function neededLine(check: HouseholdCheck, docs: HouseholdDocs, changed = false): string {
  if (docs.confirmed) return "Income confirmed";
  if (changed && check.queue === "Ready to confirm") return `${INCOME_CHANGED} Confirm it again.`;
  if (changed) return INCOME_CHANGED;
  if (check.queue === "Done") return "Request approved. Nothing has been sent.";
  if (check.queue === "Ready to confirm") return "Confirm income";
  if (check.queue === "Needs a person") {
    const line1 = check.programs.find((p) => p.line === 1 || p.answer === "ask");
    return line1 ? line1.reason : (check.confirmation.allowed ? "A person decides" : check.confirmation.reasons[0]);
  }
  // Lead Reduction is reference only, so an item one of Threshold's programs needs comes first.
  const first =
    check.stillNeeded.find((i) => i.programs.some((p) => p !== "dc-lead-reduction")) ?? check.stillNeeded[0];
  if (!first) return "A person decides";
  return check.stillNeeded.length > 1 ? `${first.text} (and ${check.stillNeeded.length - 1} more)` : first.text;
}

export function queueRows(households: Household[], state: DocumentsState): QueueRow[] {
  const byId = new Map(households.map((h) => [h.id, h]));
  const rows: QueueRow[] = [];
  for (const c of documentCases) {
    const h = byId.get(c.householdId);
    if (!h) continue;
    const saved = householdDocs(state, c.householdId);
    const docs = currentDocs(saved, h);
    const check = checkFor(h, c, docs);
    rows.push({
      householdId: c.householdId,
      ref: c.ref,
      name: h.name,
      story: c.story,
      main: c.main,
      papers: c.papers.length,
      paperKinds: summariseKinds(c),
      needed: neededLine(check, docs, confirmationState(saved, h) === "changed"),
      queue: check.queue,
      check,
    });
  }
  // The eight to show people come first, then the rest in reference order.
  return rows.sort((a, b) => Number(b.main) - Number(a.main) || a.ref.localeCompare(b.ref));
}

export type Step = { text: string; target?: string; link?: string };

/** One line under the title: what to do now, and a link to the panel where it's done. */
export function nextStep(o: {
  act: boolean;
  locked: boolean;
  live: boolean;
  canConfirm: boolean;
  annual: number | null;
  /** The queue says a person has to settle something first. */
  person: boolean;
  request: boolean;
  approval: "none" | "current" | "stale";
}): Step | null {
  if (!o.act) return null;
  if (o.locked) return { text: "None. Income is confirmed and these papers are locked." };
  if (o.live)
    return { text: "Return to the stored reading. A live reading can't confirm income or approve a request." };
  if (o.canConfirm && o.annual !== null)
    return { text: `Confirm ${money(o.annual)} as the annual income.`, target: "doc-confirm", link: "Go to Confirm income" };
  if (o.person)
    return { text: "Settle what needs a person, listed under Confirm income.", target: "doc-confirm", link: "See what's left" };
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

/** Clearing data: the same empty state a first visit has. */
export const resetState = emptyState;
