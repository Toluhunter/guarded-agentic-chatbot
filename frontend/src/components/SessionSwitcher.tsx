"use client";

import type { SessionRecord } from "@/lib/types";

export function SessionSwitcher({
  sessions,
  activeSessionId,
  onSelect,
  onNewSession,
  onChangeHost,
}: {
  sessions: SessionRecord[];
  activeSessionId: string | null;
  onSelect: (sessionId: string) => void;
  onNewSession: () => void;
  onChangeHost: () => void;
}) {
  return (
    <div className="session-bar">
      <select
        className="term-select"
        data-tour="session-select"
        value={activeSessionId ?? ""}
        onChange={(e) => {
          if (e.target.value) onSelect(e.target.value);
        }}
        title={
          sessions.find((s) => s.id === activeSessionId)?.terminated
            ? "this session was ended by the server"
            : undefined
        }
      >
        {sessions.length === 0 ? <option value="">no sessions yet</option> : null}
        {sessions.map((session) => (
          <option key={session.id} value={session.id} disabled={session.terminated}>
            {session.title}
            {session.terminated ? " (ended, unresumable)" : ""}
          </option>
        ))}
      </select>
      <button
        type="button"
        className="term-btn term-btn--callout term-btn--icon"
        onClick={onNewSession}
        title="new session"
        aria-label="new session"
        data-tour="new-session-button"
      >
        +
      </button>
      <button
        type="button"
        className="term-btn term-btn--callout"
        style={{ marginLeft: "auto" }}
        onClick={onChangeHost}
      >
        change host
      </button>
    </div>
  );
}
