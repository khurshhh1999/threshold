"use client";
import { useCallback, useSyncExternalStore } from "react";
import {
  DOCUMENTS_KEY,
  emptyState,
  parseState,
  serialize,
  type DocumentsState,
} from "@/lib/documents/store";

/**
 * Saved document state, read from this browser's storage. The server render
 * and the first browser render both see an empty state, so there is no
 * hydration mismatch; the saved state arrives on the next render.
 */

const listeners = new Set<() => void>();
const serverState = emptyState();
let cache: { raw: string | null; state: DocumentsState } = { raw: null, state: emptyState() };

function readRaw(): string | null {
  try {
    return localStorage.getItem(DOCUMENTS_KEY);
  } catch {
    return null;
  }
}

function snapshot(): DocumentsState {
  const raw = readRaw();
  if (raw !== cache.raw) cache = { raw, state: parseState(raw) };
  return cache.state;
}

function subscribe(listener: () => void) {
  listeners.add(listener);
  const onStorage = (e: StorageEvent) => {
    if (e.key === null || e.key === DOCUMENTS_KEY) listener();
  };
  window.addEventListener("storage", onStorage);
  return () => {
    listeners.delete(listener);
    window.removeEventListener("storage", onStorage);
  };
}

function write(next: DocumentsState) {
  const raw = serialize(next);
  try {
    localStorage.setItem(DOCUMENTS_KEY, raw);
  } catch {}
  cache = { raw, state: next };
  for (const l of listeners) l();
}

/** Clears saved document state. Settings' "Reset data" calls this. */
export function resetDocumentState() {
  try {
    localStorage.removeItem(DOCUMENTS_KEY);
  } catch {}
  cache = { raw: null, state: emptyState() };
  for (const l of listeners) l();
}

export function useDocuments() {
  const state = useSyncExternalStore(subscribe, snapshot, () => serverState);
  /** Apply a pure change to the latest saved state. Returns whatever the change returns. */
  const change = useCallback(<T extends { state: DocumentsState }>(fn: (current: DocumentsState) => T): T => {
    const result = fn(snapshot());
    if (result.state !== snapshot()) write(result.state);
    return result;
  }, []);
  return { state, change };
}
