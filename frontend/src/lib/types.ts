export type ChatRole = "user" | "assistant" | "system";

export interface ChatMessage {
  id: string;
  role: ChatRole;
  content: string;
  ts: number;
}

export interface SessionRecord {
  id: string;
  title: string;
  createdAt: number;
  updatedAt: number;
  messages: ChatMessage[];
  /** Set once the server has told us this session id no longer resumes (expired, deleted, or
   * locked out after repeated injection attempts) so the switcher can flag it as dead. */
  terminated: boolean;
}

export interface HostStore {
  activeSessionId: string | null;
  /** Session ids, most-recently-active first. */
  order: string[];
  sessions: Record<string, SessionRecord>;
  /** Custom chat endpoint path for this host, null = use the default (/ws/chat). */
  chatPath: string | null;
}

export interface RootStore {
  version: 1;
  lastBaseUrl: string | null;
  /** Base URLs used before, most-recent first, for the connect screen's quick-pick list. */
  recentBaseUrls: string[];
  hosts: Record<string, HostStore>;
}

export type ServerEvent =
  | { type: "session"; session_id: string }
  | { type: "token"; content: string }
  | { type: "done" }
  | { type: "rate_limited" }
  | { type: "error"; message: string };

/** "error" means this connection attempt never opened at all (wrong host, refused, timed
 * out) - distinct from "closed", which means it was open and then disconnected. */
export type ConnectionStatus = "connecting" | "open" | "closed" | "error";
