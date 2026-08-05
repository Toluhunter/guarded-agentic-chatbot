"use client";

import { useState } from "react";
import { normalizeBaseUrl } from "@/lib/baseUrl";
import { TerminalChrome } from "./TerminalChrome";

export function ConnectScreen({
  recentBaseUrls,
  onConnect,
}: {
  recentBaseUrls: string[];
  onConnect: (baseUrl: string) => void;
}) {
  const [value, setValue] = useState("");
  const [error, setError] = useState<string | null>(null);

  function submit(raw: string) {
    const result = normalizeBaseUrl(raw);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    setError(null);
    onConnect(result.value);
  }

  return (
    <div className="term-shell">
      <TerminalChrome title="guarded-agentic-chatbot: connect">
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
            enter the base url of the AI system to connect (e.g. ws://localhost:8000, or your
            load balancer&apos;s address)
          </div>

          <div className="connect-inputline">
            <span className="term-prompt">target&gt;</span>
            <input
              className="term-input"
              autoFocus
              value={value}
              onChange={(e) => setValue(e.target.value)}
              placeholder="ws://localhost:8000"
              spellCheck={false}
              autoComplete="off"
            />
          </div>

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
