"use client";

import { useCallback, useEffect, useRef } from "react";
import { wsChatUrl } from "./baseUrl";
import type { ConnectionStatus, ServerEvent } from "./types";

export interface ChatSocketHandlers {
  onSessionAssigned: (sessionId: string) => void;
  onToken: (content: string) => void;
  onDone: () => void;
  onRateLimited: () => void;
  onServerError: (message: string) => void;
  onStatusChange: (status: ConnectionStatus) => void;
  onSocketClosed: (code: number) => void;
}

/** How long to wait for a connection to open before giving up and reporting "error" - covers
 * a target that's routable but silently drops the connection (firewalled, wrong port on a
 * real host) rather than refusing it outright, which onclose alone wouldn't catch quickly. */
const CONNECT_TIMEOUT_MS = 8000;

/**
 * Owns exactly one WebSocket connection to the backend's /ws/chat endpoint. Reconnects whenever
 * baseUrl, path, requestedSessionId, or connectKey changes (connectKey lets the caller force a
 * fresh connection, e.g. "new session", even when requestedSessionId is null both times).
 *
 * Handlers are read from a ref so callers don't need to memoize them to avoid extra reconnects.
 */
export function useChatSocket(
  baseUrl: string | null,
  path: string,
  requestedSessionId: string | null,
  connectKey: number,
  handlers: ChatSocketHandlers
) {
  const wsRef = useRef<WebSocket | null>(null);
  const handlersRef = useRef(handlers);
  // Deferred to an effect (rather than assigned during render) so the latest-callback ref is
  // only ever mutated after commit, keeping the render phase pure.
  useEffect(() => {
    handlersRef.current = handlers;
  });

  useEffect(() => {
    if (!baseUrl) return;

    // React (Strict Mode, dev only) can mount → cleanup → mount this effect back to back for
    // the same render. Without this guard, the first WebSocket's still-in-flight open/message
    // events fire *after* cleanup already ran, racing the second connection and occasionally
    // winning, e.g. its "session" event overwrites the real one, making a session switch look
    // like it silently created a new session. Once cleanup runs, this instance is dead: nothing
    // it hears from the socket is allowed to reach React state again.
    let superseded = false;
    let openedOnce = false;

    handlersRef.current.onStatusChange("connecting");
    const ws = new WebSocket(wsChatUrl(baseUrl, path, requestedSessionId));
    wsRef.current = ws;

    const timeoutId = setTimeout(() => {
      if (superseded || openedOnce) return;
      handlersRef.current.onStatusChange("error");
      ws.close();
    }, CONNECT_TIMEOUT_MS);

    ws.onopen = () => {
      if (superseded) return;
      openedOnce = true;
      clearTimeout(timeoutId);
      handlersRef.current.onStatusChange("open");
    };

    ws.onmessage = (event: MessageEvent<string>) => {
      if (superseded) return;
      let data: ServerEvent;
      try {
        data = JSON.parse(event.data) as ServerEvent;
      } catch {
        return;
      }
      switch (data.type) {
        case "session":
          handlersRef.current.onSessionAssigned(data.session_id);
          break;
        case "token":
          handlersRef.current.onToken(data.content);
          break;
        case "done":
          handlersRef.current.onDone();
          break;
        case "rate_limited":
          handlersRef.current.onRateLimited();
          break;
        case "error":
          handlersRef.current.onServerError(data.message);
          break;
      }
    };

    ws.onclose = (event: CloseEvent) => {
      if (superseded) return;
      clearTimeout(timeoutId);
      handlersRef.current.onStatusChange(openedOnce ? "closed" : "error");
      handlersRef.current.onSocketClosed(event.code);
    };

    return () => {
      superseded = true;
      clearTimeout(timeoutId);
      ws.close();
      wsRef.current = null;
    };
  }, [baseUrl, path, requestedSessionId, connectKey]);

  const send = useCallback((text: string): boolean => {
    if (wsRef.current && wsRef.current.readyState === WebSocket.OPEN) {
      wsRef.current.send(text);
      return true;
    }
    return false;
  }, []);

  return { send };
}
