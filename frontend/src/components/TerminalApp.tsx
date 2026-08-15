"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import ReactMarkdown from "react-markdown";
import remarkGfm from "remark-gfm";
import { useChatSocket } from "@/lib/useChatSocket";
import {
  appendMessage,
  ensureSession,
  getHost,
  hasSeenTour,
  listSessions,
  loadStore,
  markSessionTerminated,
  markTourSeen,
  recordHostVisit,
  replaceDeadSession,
  setActiveSession,
  setHostPath,
} from "@/lib/storage";
import type { ConnectionStatus, RootStore } from "@/lib/types";
import type { TourStep } from "./Coachmark";
import { AdminPanel } from "./AdminPanel";
import { ConnectingScreen } from "./ConnectingScreen";
import { ConnectScreen } from "./ConnectScreen";
import { Ps1Prompt } from "./Ps1Prompt";
import { SessionSwitcher } from "./SessionSwitcher";
import { TerminalChrome } from "./TerminalChrome";
import { ThinkingIndicator } from "./ThinkingIndicator";
import { Tour } from "./Tour";

const DEFAULT_PATH = "/ws/chat";

const CONNECT_TOUR: TourStep[] = [
  {
    target: '[data-tour="local-button"]',
    title: "quick connect",
    body: 'click "local" to connect to the docker-compose stack instantly, no typing needed.',
  },
  {
    target: '[data-tour="target-input"]',
    title: "or enter a host",
    body: "type a bare hostname or a full url here, e.g. your load balancer's address.",
  },
  {
    target: '[data-tour="advanced-toggle"]',
    title: "custom endpoint path",
    body: "need a non-default path? open this, it defaults to /ws/chat.",
  },
];

const CHAT_TOUR: TourStep[] = [
  {
    target: '[data-tour="session-select"]',
    title: "sessions",
    body: "conversations are saved per host, in your browser. switch between them here.",
  },
  {
    target: '[data-tour="new-session-button"]',
    title: "new session",
    body: "start a fresh conversation.",
  },
  {
    target: '[data-tour="admin-button"]',
    title: "admin panel",
    body: "trigger a knowledge base ingest here, it uses its own endpoint and key.",
  },
  {
    target: '[data-tour="message-input"]',
    title: "chat",
    body: "type a message and hit enter.",
  },
];

interface ConnectParams {
  sessionId: string | null;
  key: number;
}

export function TerminalApp() {
  const [mounted, setMounted] = useState(false);
  const [store, setStore] = useState<RootStore | null>(null);
  const [baseUrl, setBaseUrl] = useState<string | null>(null);
  const [path, setPath] = useState(DEFAULT_PATH);
  const [connectParams, setConnectParams] = useState<ConnectParams>({
    sessionId: null,
    key: 0,
  });
  const [currentSessionId, setCurrentSessionId] = useState<string | null>(null);
  const [status, setStatus] = useState<ConnectionStatus>("connecting");
  // Tracks whether *this* connection attempt has ever reached "open" - distinct from `status`,
  // since a mid-conversation reconnect (new session, session switch) also passes through
  // "connecting" but shouldn't re-show the full-screen connecting/error gate, only the very
  // first connection after a host change should.
  const [initialConnectDone, setInitialConnectDone] = useState(false);
  const [input, setInput] = useState("");
  const [awaitingResponse, setAwaitingResponse] = useState(false);
  const [banner, setBanner] = useState<string | null>(null);
  const [showAdmin, setShowAdmin] = useState(false);
  const [showConnectTour, setShowConnectTour] = useState(false);
  const [showChatTour, setShowChatTour] = useState(false);

  const bodyRef = useRef<HTMLDivElement | null>(null);

  function refreshStore() {
    setStore(loadStore());
  }

  function closeConnectTour() {
    markTourSeen("connect");
    setShowConnectTour(false);
  }

  function closeChatTour() {
    markTourSeen("chat");
    setShowChatTour(false);
  }

  function replayTour() {
    if (!baseUrl) setShowConnectTour(true);
    else setShowChatTour(true);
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
      setPath(host.chatPath || DEFAULT_PATH);
      setConnectParams({ sessionId: host.activeSessionId, key: Date.now() });
    }
    setMounted(true);
    if (!initial.lastBaseUrl && !hasSeenTour("connect")) {
      setShowConnectTour(true);
    }
  }, []);
  /* eslint-enable react-hooks/set-state-in-effect */

  // Fires once, the first time the connected chat view (not admin) is actually reached -
  // covers both a fresh manual connect and an auto-resumed session on return visits.
  /* eslint-disable react-hooks/set-state-in-effect -- one-time-per-flag tour trigger, guarded by hasSeenTour so it can't re-fire */
  useEffect(() => {
    if (baseUrl && initialConnectDone && !showAdmin && !hasSeenTour("chat")) {
      setShowChatTour(true);
    }
  }, [baseUrl, initialConnectDone, showAdmin]);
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
    path,
    connectParams.sessionId,
    connectParams.key,
    {
      onStatusChange: (next) => {
        setStatus(next);
        if (next === "open") setInitialConnectDone(true);
      },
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

  function handleConnect(url: string, chatPath: string) {
    const afterVisit = recordHostVisit(url);
    const nextStore =
      chatPath !== DEFAULT_PATH ? setHostPath(url, chatPath) : afterVisit;
    const nextHost = getHost(nextStore, url);
    setStore(nextStore);
    setBaseUrl(url);
    setPath(chatPath);
    setCurrentSessionId(null);
    setBanner(null);
    setInitialConnectDone(false);
    setConnectParams({ sessionId: nextHost.activeSessionId, key: Date.now() });
  }

  function handleRetryConnect() {
    setConnectParams((p) => ({ ...p, key: Date.now() }));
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
    setPath(DEFAULT_PATH);
    setCurrentSessionId(null);
    setBanner(null);
    setInitialConnectDone(false);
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

  const helpButton = (
    <button
      type="button"
      className="term-btn term-btn--icon"
      style={{ marginLeft: "0.5rem" }}
      onClick={replayTour}
      title="help"
      aria-label="help"
    >
      ?
    </button>
  );

  let screen: React.ReactNode;

  if (!mounted) {
    screen = <div className="term-shell" />;
  } else if (!baseUrl) {
    screen = (
      <ConnectScreen
        recentBaseUrls={store?.recentBaseUrls ?? []}
        onConnect={handleConnect}
        right={helpButton}
      />
    );
  } else if (!initialConnectDone && (status === "connecting" || status === "error")) {
    screen = (
      <ConnectingScreen
        target={`${baseUrl}${path}`}
        status={status}
        onRetry={handleRetryConnect}
        onChangeHost={handleChangeHost}
      />
    );
  } else {
    const activeSession = currentSessionId
      ? host?.sessions[currentSessionId]
      : undefined;
    const canSend = status === "open" && !!currentSessionId && !awaitingResponse;

    screen = (
      <div className="term-shell">
        <TerminalChrome
          title={`${baseUrl}${currentSessionId ? `  ::  session ${currentSessionId.slice(0, 8)}` : ""}`}
          status={status}
          tall
          onClose={handleChangeHost}
          right={
            <>
              {!showAdmin ? (
                <button
                  type="button"
                  className="term-btn"
                  style={{ marginLeft: "0.5rem" }}
                  onClick={() => setShowAdmin(true)}
                  data-tour="admin-button"
                >
                  admin
                </button>
              ) : null}
              {helpButton}
            </>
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

              <form className="term-inputrow" onSubmit={handleSubmit} data-tour="message-input">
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

  return (
    <>
      {screen}
      {showConnectTour ? <Tour steps={CONNECT_TOUR} onClose={closeConnectTour} /> : null}
      {showChatTour ? <Tour steps={CHAT_TOUR} onClose={closeChatTour} /> : null}
    </>
  );
}
