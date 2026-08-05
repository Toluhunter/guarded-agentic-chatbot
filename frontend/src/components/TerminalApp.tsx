"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import ReactMarkdown from "react-markdown";
import remarkGfm from "remark-gfm";
import { useChatSocket } from "@/lib/useChatSocket";
import {
  appendMessage,
  ensureSession,
  getHost,
  listSessions,
  loadStore,
  markSessionTerminated,
  recordHostVisit,
  replaceDeadSession,
  setActiveSession,
} from "@/lib/storage";
import type { ConnectionStatus, RootStore } from "@/lib/types";
import { AdminPanel } from "./AdminPanel";
import { ConnectScreen } from "./ConnectScreen";
import { Ps1Prompt } from "./Ps1Prompt";
import { SessionSwitcher } from "./SessionSwitcher";
import { TerminalChrome } from "./TerminalChrome";
import { ThinkingIndicator } from "./ThinkingIndicator";

interface ConnectParams {
  sessionId: string | null;
  key: number;
}

export function TerminalApp() {
  const [mounted, setMounted] = useState(false);
  const [store, setStore] = useState<RootStore | null>(null);
  const [baseUrl, setBaseUrl] = useState<string | null>(null);
  const [connectParams, setConnectParams] = useState<ConnectParams>({
    sessionId: null,
    key: 0,
  });
  const [currentSessionId, setCurrentSessionId] = useState<string | null>(null);
  const [status, setStatus] = useState<ConnectionStatus>("connecting");
  const [input, setInput] = useState("");
  const [awaitingResponse, setAwaitingResponse] = useState(false);
  const [banner, setBanner] = useState<string | null>(null);
  const [showAdmin, setShowAdmin] = useState(false);

  const bodyRef = useRef<HTMLDivElement | null>(null);

  function refreshStore() {
    setStore(loadStore());
  }

  // Client-only hydration from localStorage: auto-resumes the last host + its last active
  // session, if any. Deliberately a one-time effect (not computed during render) so the server
  // render and first client render both show nothing, avoiding a hydration mismatch against
  // localStorage, which doesn't exist on the server.
  /* eslint-disable react-hooks/set-state-in-effect -- intentional one-time client bootstrap, see comment above */
  useEffect(() => {
    const initial = loadStore();
    setStore(initial);
    if (initial.lastBaseUrl) {
      const host = getHost(initial, initial.lastBaseUrl);
      setBaseUrl(initial.lastBaseUrl);
      setConnectParams({ sessionId: host.activeSessionId, key: Date.now() });
    }
    setMounted(true);
  }, []);
  /* eslint-enable react-hooks/set-state-in-effect */

  const host = useMemo(
    () => (store && baseUrl ? getHost(store, baseUrl) : null),
    [store, baseUrl],
  );
  const sessions = useMemo(() => (host ? listSessions(host) : []), [host]);

  useEffect(() => {
    bodyRef.current?.scrollTo({ top: bodyRef.current.scrollHeight });
  }, [host, currentSessionId]);

  const { send } = useChatSocket(
    baseUrl,
    connectParams.sessionId,
    connectParams.key,
    {
      onStatusChange: setStatus,
      onSessionAssigned: (sessionId) => {
        if (!baseUrl) return;
        if (connectParams.sessionId && connectParams.sessionId !== sessionId) {
          replaceDeadSession(baseUrl, connectParams.sessionId, sessionId);
        } else {
          ensureSession(baseUrl, sessionId);
        }
        setCurrentSessionId(sessionId);
        setBanner(null);
        refreshStore();
      },
      onToken: (content) => {
        if (!baseUrl || !currentSessionId) return;
        appendMessage(baseUrl, currentSessionId, "assistant", content);
        refreshStore();
      },
      onDone: () => setAwaitingResponse(false),
      onRateLimited: () => {
        setBanner("rate limit hit, server is closing this connection.");
        setAwaitingResponse(false);
      },
      onServerError: (message) => {
        setBanner(message);
        setAwaitingResponse(false);
      },
      onSocketClosed: (code) => {
        setAwaitingResponse(false);
        if (code === 4403 && baseUrl && currentSessionId) {
          markSessionTerminated(baseUrl, currentSessionId);
          setBanner(
            "session ended by the server after repeated blocked messages.",
          );
          refreshStore();
        }
      },
    },
  );

  function handleConnect(url: string) {
    const next = recordHostVisit(url);
    const nextHost = getHost(next, url);
    setStore(next);
    setBaseUrl(url);
    setCurrentSessionId(null);
    setBanner(null);
    setConnectParams({ sessionId: nextHost.activeSessionId, key: Date.now() });
  }

  function handleNewSession() {
    setCurrentSessionId(null);
    setBanner(null);
    setConnectParams({ sessionId: null, key: Date.now() });
  }

  function handleSelectSession(sessionId: string) {
    if (!baseUrl || sessionId === currentSessionId) return;
    setActiveSession(baseUrl, sessionId);
    setCurrentSessionId(null);
    setBanner(null);
    setConnectParams({ sessionId, key: Date.now() });
    refreshStore();
  }

  function handleChangeHost() {
    setBaseUrl(null);
    setCurrentSessionId(null);
    setBanner(null);
    setConnectParams({ sessionId: null, key: 0 });
  }

  function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    const text = input.trim();
    if (
      !text ||
      !baseUrl ||
      !currentSessionId ||
      awaitingResponse ||
      status !== "open"
    )
      return;
    const ok = send(text);
    if (!ok) return;
    appendMessage(baseUrl, currentSessionId, "user", text);
    refreshStore();
    setAwaitingResponse(true);
    setInput("");
  }

  if (!mounted) {
    return <div className="term-shell" />;
  }

  if (!baseUrl) {
    return (
      <ConnectScreen
        recentBaseUrls={store?.recentBaseUrls ?? []}
        onConnect={handleConnect}
      />
    );
  }

  const activeSession = currentSessionId
    ? host?.sessions[currentSessionId]
    : undefined;
  const canSend = status === "open" && !!currentSessionId && !awaitingResponse;

  return (
    <div className="term-shell">
      <TerminalChrome
        title={`${baseUrl}${currentSessionId ? `  ::  session ${currentSessionId.slice(0, 8)}` : ""}`}
        status={status}
        tall
        onClose={handleChangeHost}
        right={
          !showAdmin ? (
            <button
              type="button"
              className="term-btn"
              style={{ marginLeft: "0.5rem" }}
              onClick={() => setShowAdmin(true)}
            >
              admin
            </button>
          ) : undefined
        }
      >
        {showAdmin ? (
          <AdminPanel baseUrl={baseUrl} onClose={() => setShowAdmin(false)} />
        ) : (
          <>
            <SessionSwitcher
              sessions={sessions}
              activeSessionId={currentSessionId}
              onSelect={handleSelectSession}
              onNewSession={handleNewSession}
              onChangeHost={handleChangeHost}
            />

            <div className="term-body" ref={bodyRef}>
              <div className="term-line term-line--system">
                connected to {baseUrl}. type a message and hit enter.
              </div>
              {activeSession?.messages.map((message) => (
                <div key={message.id} className="term-line">
                  {message.role === "user" ? (
                    <>
                      <Ps1Prompt as="you" />{" "}
                      <span className="term-msg-user">{message.content}</span>
                    </>
                  ) : message.role === "assistant" ? (
                    <>
                      <Ps1Prompt as="bot" />
                      <div className="markdown-body">
                        <ReactMarkdown remarkPlugins={[remarkGfm]}>
                          {message.content}
                        </ReactMarkdown>
                      </div>
                    </>
                  ) : (
                    <span className="term-line--system">{message.content}</span>
                  )}
                </div>
              ))}
              {awaitingResponse ? <ThinkingIndicator /> : null}
              {banner ? (
                <div className="term-line term-line--error">! {banner}</div>
              ) : null}
            </div>

            <form className="term-inputrow" onSubmit={handleSubmit}>
              <Ps1Prompt as="you" />
              <input
                className="term-input"
                value={input}
                onChange={(e) => setInput(e.target.value)}
                placeholder={
                  canSend ? "say something…" : "waiting for connection…"
                }
                disabled={!canSend}
                autoFocus
                spellCheck={false}
                autoComplete="off"
              />
              <button
                type="submit"
                className="term-btn term-btn--callout"
                disabled={!canSend || !input.trim()}
              >
                send
              </button>
            </form>
          </>
        )}
      </TerminalChrome>
    </div>
  );
}
