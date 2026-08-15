"use client";

import { useState, type ReactNode } from "react";
import { normalizeBaseUrl, normalizePath } from "@/lib/baseUrl";
import { TerminalChrome } from "./TerminalChrome";

const LOCAL_URL = "ws://localhost:9999";

export function ConnectScreen({
  recentBaseUrls,
  onConnect,
  right,
}: {
  recentBaseUrls: string[];
  onConnect: (baseUrl: string, path: string) => void;
  right?: ReactNode;
}) {
  const [value, setValue] = useState("");
  const [pathValue, setPathValue] = useState("");
  const [showAdvanced, setShowAdvanced] = useState(false);
  const [error, setError] = useState<string | null>(null);

  function submit(raw: string, rawPath = pathValue) {
    const result = normalizeBaseUrl(raw);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    setError(null);
    onConnect(result.value, normalizePath(rawPath));
  }

  return (
    <div className="term-shell">
      <TerminalChrome title="guarded-agentic-chatbot: connect" right={right}>
        <form
          className="connect-form"
          onSubmit={(e) => {
            e.preventDefault();
            submit(value);
          }}
        >
          <div className="term-line term-line--system">
            guarded-agentic-chatbot test console
            <br />
            enter the target host to connect (e.g. localhost:8000, or your load balancer&apos;s
            address)
          </div>

          <button
            type="button"
            className="term-btn term-btn--callout"
            style={{ alignSelf: "flex-start" }}
            onClick={() => submit(LOCAL_URL)}
            title="connect to the docker compose stack's app service"
            data-tour="local-button"
          >
            local ({LOCAL_URL.replace("ws://", "")})
          </button>

          <div className="connect-inputline" data-tour="target-input">
            <span className="term-prompt">target&gt;</span>
            <input
              className="term-input"
              autoFocus
              value={value}
              onChange={(e) => setValue(e.target.value)}
              placeholder="localhost:8000"
              spellCheck={false}
              autoComplete="off"
            />
          </div>

          <button
            type="button"
            className="advanced-toggle"
            onClick={() => setShowAdvanced((s) => !s)}
            aria-expanded={showAdvanced}
            data-tour="advanced-toggle"
          >
            {showAdvanced ? "▾" : "▸"} advanced
          </button>

          {showAdvanced ? (
            <div className="connect-inputline">
              <span className="term-prompt">path&gt;</span>
              <input
                className="term-input"
                value={pathValue}
                onChange={(e) => setPathValue(e.target.value)}
                placeholder="/ws/chat"
                spellCheck={false}
                autoComplete="off"
              />
            </div>
          ) : null}

          {error ? <div className="term-line connect-error">error: {error}</div> : null}

          <button
            type="submit"
            className="term-btn term-btn--callout"
            style={{ alignSelf: "flex-start" }}
          >
            connect
          </button>

          {recentBaseUrls.length > 0 ? (
            <>
              <div className="connect-label">recent:</div>
              <div className="recent-list">
                {recentBaseUrls.map((url) => (
                  <button
                    key={url}
                    type="button"
                    className="recent-item"
                    onClick={() => submit(url)}
                  >
                    $ connect {url}
                  </button>
                ))}
              </div>
            </>
          ) : null}
        </form>
      </TerminalChrome>
    </div>
  );
}
