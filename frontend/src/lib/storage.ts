import type { ChatMessage, ChatRole, HostStore, RootStore, SessionRecord } from "./types";

const STORAGE_KEY = "gac.store.v1";
const TOUR_KEY_PREFIX = "gac.tour.";
const MAX_RECENT_HOSTS = 8;

export type TourName = "connect" | "chat";

function emptyStore(): RootStore {
  return { version: 1, lastBaseUrl: null, recentBaseUrls: [], hosts: {} };
}

function emptyHost(): HostStore {
  return { activeSessionId: null, order: [], sessions: {}, chatPath: null };
}

// Two separate flags, not one: the connect-screen tour and the chat-screen tour point at
// elements that only exist on their own screen, so they're shown (and replayed) independently.
export function hasSeenTour(tour: TourName): boolean {
  if (typeof window === "undefined") return true;
  return window.localStorage.getItem(TOUR_KEY_PREFIX + tour) === "1";
}

export function markTourSeen(tour: TourName): void {
  if (typeof window === "undefined") return;
  window.localStorage.setItem(TOUR_KEY_PREFIX + tour, "1");
}

export function loadStore(): RootStore {
  if (typeof window === "undefined") return emptyStore();
  try {
    const raw = window.localStorage.getItem(STORAGE_KEY);
    if (!raw) return emptyStore();
    const parsed = JSON.parse(raw) as RootStore;
    if (parsed.version !== 1) return emptyStore();
    return parsed;
  } catch {
    return emptyStore();
  }
}

function saveStore(store: RootStore): void {
  if (typeof window === "undefined") return;
  window.localStorage.setItem(STORAGE_KEY, JSON.stringify(store));
}

function touchRecentHost(store: RootStore, baseUrl: string): void {
  store.lastBaseUrl = baseUrl;
  store.recentBaseUrls = [baseUrl, ...store.recentBaseUrls.filter((u) => u !== baseUrl)].slice(
    0,
    MAX_RECENT_HOSTS
  );
}

export function recordHostVisit(baseUrl: string): RootStore {
  const store = loadStore();
  touchRecentHost(store, baseUrl);
  if (!store.hosts[baseUrl]) store.hosts[baseUrl] = emptyHost();
  saveStore(store);
  return store;
}

export function getHost(store: RootStore, baseUrl: string): HostStore {
  return store.hosts[baseUrl] ?? emptyHost();
}

/** Remembers a non-default chat endpoint path for this host. Pass null to clear it back to
 * the default (/ws/chat) - used for the connect screen's optional "advanced" path field. */
export function setHostPath(baseUrl: string, path: string | null): RootStore {
  const store = loadStore();
  if (!store.hosts[baseUrl]) store.hosts[baseUrl] = emptyHost();
  store.hosts[baseUrl].chatPath = path;
  saveStore(store);
  return store;
}

function titleFromMessage(content: string): string {
  const oneLine = content.trim().replace(/\s+/g, " ");
  return oneLine.length > 42 ? `${oneLine.slice(0, 42)}…` : oneLine || "New session";
}

/** Registers a session id under a host, creating a fresh transcript if it's new, and marks it active. */
export function ensureSession(baseUrl: string, sessionId: string): RootStore {
  const store = loadStore();
  if (!store.hosts[baseUrl]) store.hosts[baseUrl] = emptyHost();
  const host = store.hosts[baseUrl];

  if (!host.sessions[sessionId]) {
    const now = Date.now();
    host.sessions[sessionId] = {
      id: sessionId,
      title: "New session",
      createdAt: now,
      updatedAt: now,
      messages: [],
      terminated: false,
    };
    host.order = [sessionId, ...host.order];
  }
  host.activeSessionId = sessionId;
  saveStore(store);
  return store;
}

/**
 * Called when the server hands back a session id that doesn't match what we asked it to resume
 * (the requested one expired, was deleted, or never existed). If the old session actually had a
 * completed exchange, its transcript is kept around (marked terminated) so the user can see what
 * was lost. If it never had one (e.g. "+ new session" was clicked but nothing was ever sent),
 * there was nothing real to lose, so it's dropped outright rather than shown as a misleading
 * "ended" session that never actually started.
 */
export function replaceDeadSession(baseUrl: string, deadSessionId: string, newSessionId: string): RootStore {
  const store = loadStore();
  const host = store.hosts[baseUrl] ?? emptyHost();
  store.hosts[baseUrl] = host;
  const deadSession = host.sessions[deadSessionId];
  if (deadSession && deadSession.messages.length > 0) {
    deadSession.terminated = true;
  } else if (deadSession) {
    delete host.sessions[deadSessionId];
    host.order = host.order.filter((id) => id !== deadSessionId);
  }
  saveStore(store);
  return ensureSession(baseUrl, newSessionId);
}

export function markSessionTerminated(baseUrl: string, sessionId: string): RootStore {
  const store = loadStore();
  const host = store.hosts[baseUrl];
  if (host?.sessions[sessionId]) {
    host.sessions[sessionId].terminated = true;
    saveStore(store);
  }
  return store;
}

export function setActiveSession(baseUrl: string, sessionId: string | null): RootStore {
  const store = loadStore();
  if (!store.hosts[baseUrl]) store.hosts[baseUrl] = emptyHost();
  store.hosts[baseUrl].activeSessionId = sessionId;
  if (sessionId) {
    const host = store.hosts[baseUrl];
    host.order = [sessionId, ...host.order.filter((id) => id !== sessionId)];
  }
  saveStore(store);
  return store;
}

export function appendMessage(
  baseUrl: string,
  sessionId: string,
  role: ChatRole,
  content: string
): RootStore {
  const store = loadStore();
  const host = store.hosts[baseUrl] ?? emptyHost();
  store.hosts[baseUrl] = host;
  const session = host.sessions[sessionId];
  if (!session) return store;

  const message: ChatMessage = {
    id: `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`,
    role,
    content,
    ts: Date.now(),
  };
  session.messages.push(message);
  session.updatedAt = message.ts;
  if (role === "user" && session.title === "New session") {
    session.title = titleFromMessage(content);
  }
  saveStore(store);
  return store;
}

export function deleteSession(baseUrl: string, sessionId: string): RootStore {
  const store = loadStore();
  const host = store.hosts[baseUrl];
  if (host) {
    delete host.sessions[sessionId];
    host.order = host.order.filter((id) => id !== sessionId);
    if (host.activeSessionId === sessionId) {
      host.activeSessionId = host.order[0] ?? null;
    }
  }
  saveStore(store);
  return store;
}

export function listSessions(host: HostStore): SessionRecord[] {
  return host.order.map((id) => host.sessions[id]).filter((s): s is SessionRecord => Boolean(s));
}
