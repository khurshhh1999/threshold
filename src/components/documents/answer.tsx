import {
  CircleCheck,
  CircleDashed,
  CirclePlus,
  CircleX,
  Minus,
  Paperclip,
  UserRound,
} from "lucide-react";
import type { Answer, CheckState, PaperLabel } from "@/lib/documents/types";
import type { QueueStatus } from "@/lib/documents/types";

/** Every answer has an icon, a colour and a word, so none rests on colour alone. */
const answers: Record<PaperLabel | Answer, { word: string; tone: string; Icon: typeof CircleCheck }> = {
  usable: { word: "Usable", tone: "usable", Icon: CircleCheck },
  more_needed: { word: "More needed", tone: "more", Icon: CirclePlus },
  not_usable: { word: "Not usable", tone: "not-usable", Icon: CircleX },
  ask: { word: "Ask a person", tone: "ask", Icon: UserRound },
  missing: { word: "Missing", tone: "missing", Icon: CircleDashed },
  supporting: { word: "Supports other papers", tone: "missing", Icon: Paperclip },
  not_used: { word: "Not used", tone: "missing", Icon: Minus },
};

export function answerWord(a: PaperLabel | Answer) {
  return answers[a].word;
}

export function AnswerTag({ answer, small = false }: { answer: PaperLabel | Answer; small?: boolean }) {
  const { word, tone, Icon } = answers[answer];
  return (
    <span className={`doc-answer ${tone}${small ? " small" : ""}`}>
      <Icon size={small ? 12 : 14} aria-hidden="true" />
      {word}
    </span>
  );
}

const checks: Record<CheckState, { word: string; tone: string; Icon: typeof CircleCheck }> = {
  passed: { word: "Passed", tone: "usable", Icon: CircleCheck },
  settled: { word: "Settled by a caseworker", tone: "usable", Icon: CircleCheck },
  failed: { word: "Failed", tone: "not-usable", Icon: CircleX },
  unconfirmed: { word: "Needs a person", tone: "ask", Icon: UserRound },
  incomplete: { word: "Incomplete", tone: "more", Icon: CircleDashed },
  not_checked: { word: "Not checked", tone: "missing", Icon: Minus },
};

export function CheckTag({ state }: { state: CheckState }) {
  const { word, tone, Icon } = checks[state];
  return (
    <span className={`doc-answer small ${tone}`}>
      <Icon size={12} aria-hidden="true" />
      {word}
    </span>
  );
}

const queueTones: Record<QueueStatus, { tone: string; Icon: typeof CircleCheck }> = {
  "Ready to confirm": { tone: "usable", Icon: CircleCheck },
  "Needs a person": { tone: "ask", Icon: UserRound },
  "Request needed": { tone: "more", Icon: CirclePlus },
  Done: { tone: "missing", Icon: CircleCheck },
};

export function QueueTag({ status }: { status: QueueStatus }) {
  const { tone, Icon } = queueTones[status];
  return (
    <span className={`doc-answer small ${tone}`}>
      <Icon size={12} aria-hidden="true" />
      {status}
    </span>
  );
}

/** Threshold's existing eligibility badge, labelled so it can't be read as a paper answer. */
export function EligibilityBadge({ outcome }: { outcome: string }) {
  return (
    <span className="doc-eligibility">
      <span className="doc-eligibility-label">Eligibility</span>
      <span className={"badge " + outcome}>{outcome.replaceAll("_", " ")}</span>
    </span>
  );
}
