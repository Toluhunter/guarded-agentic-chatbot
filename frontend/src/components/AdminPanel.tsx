"use client";

import { useState } from "react";
import { httpBaseUrl, normalizeAdminUrl } from "@/lib/baseUrl";

type IngestResult = { status: string; chunk_count: number };
type Session = { adminUrl: string; apiKey: string };

export function AdminPanel({ baseUrl, onClose }: { baseUrl: string; onClose: () => void }) {
  // Deliberately not persisted to localStorage (unlike chat sessions) - admin actions are rare,
  // no reason to keep a bearer credential sitting in browser storage between visits.
  const [session, setSession] = useState<Session | null>(null);
  // Prefilled with the chat connection's own host as a convenience default - correct as-is for
  // local dev (same host serves both), but on a real deployment /admin/* only exists behind
  // ssm-tunnel.sh admin, a different host entirely, so this is editable, not assumed.
  const [adminUrlInput, setAdminUrlInput] = useState(() => httpBaseUrl(baseUrl));
  const [keyInput, setKeyInput] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [result, setResult] = useState<IngestResult | null>(null);

  function handleUseKey(e: React.FormEvent) {
    e.preventDefault();
    if (!keyInput.trim()) return;
    const normalized = normalizeAdminUrl(adminUrlInput);
    if (!normalized.ok) {
      setError(normalized.error);
      return;
    }
    setError(null);
    setSession({ adminUrl: normalized.value, apiKey: keyInput.trim() });
  }

  async function handleIngest(force: boolean) {
    if (!session) return;
    setBusy(true);
    setError(null);
    setResult(null);
    try {
      const resp = await fetch(`${session.adminUrl}/admin/ingest?force=${force}`, {
        method: "POST",
        headers: { Authorization: `Bearer ${session.apiKey}` },
      });
      if (resp.status === 401) {
        setError("wrong key");
        setSession(null);
        return;
      }
      if (!resp.ok) {
        setError(`ingest failed (${resp.status})`);
        return;
      }
      setResult(await resp.json());
    } catch {
      setError("couldn't reach the server");
    } finally {
      setBusy(false);
    }
  }

  if (!session) {
    return (
      <div className="term-body">
        <form className="connect-form" onSubmit={handleUseKey}>
          <div className="term-line term-line--system">admin access</div>

          <div className="connect-inputline">
            <span className="term-prompt">endpoint&gt;</span>
            <input
              className="term-input"
              autoFocus
              value={adminUrlInput}
              onChange={(e) => setAdminUrlInput(e.target.value)}
              placeholder="http://localhost:8000"
              spellCheck={false}
              autoComplete="off"
            />
          </div>
          <div className="connect-inputline">
            <span className="term-prompt">key&gt;</span>
            <input
              className="term-input"
              type="password"
              value={keyInput}
              onChange={(e) => setKeyInput(e.target.value)}
              spellCheck={false}
              autoComplete="off"
            />
          </div>

          {error ? <div className="term-line connect-error">error: {error}</div> : null}

          <div style={{ display: "flex", gap: "0.5rem" }}>
            <button type="submit" className="term-btn term-btn--callout" disabled={!keyInput.trim()}>
              use key
            </button>
            <button type="button" className="term-btn" onClick={onClose}>
              back to chat
            </button>
          </div>
        </form>
      </div>
    );
  }

  return (
    <div className="term-body">
      <div className="term-line term-line--system">
        connected to {session.adminUrl}. trigger a knowledge base ingest:
      </div>

      <div style={{ display: "flex", gap: "0.5rem", margin: "0.5rem 0" }}>
        <button
          type="button"
          className="term-btn term-btn--callout"
          onClick={() => handleIngest(false)}
          disabled={busy}
        >
          ingest
        </button>
        <button type="button" className="term-btn" onClick={() => handleIngest(true)} disabled={busy}>
          force re-ingest
        </button>
        <button type="button" className="term-btn" onClick={onClose} style={{ marginLeft: "auto" }}>
          back to chat
        </button>
      </div>

      {busy ? <div className="term-line term-line--system">working…</div> : null}
      {error ? <div className="term-line connect-error">error: {error}</div> : null}
      {result ? (
        <div className="term-line term-line--system">
          {result.status}: {result.chunk_count} chunks
        </div>
      ) : null}
    </div>
  );
}
