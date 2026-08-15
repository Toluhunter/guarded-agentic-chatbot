"use client";

import type { ConnectionStatus } from "@/lib/types";
import { Spinner } from "./Spinner";
import { TerminalChrome } from "./TerminalChrome";

export function ConnectingScreen({
  target,
  status,
  onRetry,
  onChangeHost,
}: {
  target: string;
  status: ConnectionStatus;
  onRetry: () => void;
  onChangeHost: () => void;
}) {
  return (
    <div className="term-shell">
      <TerminalChrome title={target} status={status} onClose={onChangeHost}>
        <div className="connecting-screen">
          {status === "error" ? (
            <>
              <div className="term-line term-line--error">
                ! couldn&apos;t connect to {target}
              </div>
              <div className="term-line term-line--system">
                check the host is right and reachable, then try again.
              </div>
              <div className="connecting-actions">
                <button type="button" className="term-btn term-btn--callout" onClick={onRetry}>
                  try again
                </button>
                <button type="button" className="term-btn" onClick={onChangeHost}>
                  change host
                </button>
              </div>
            </>
          ) : (
            <>
              <div className="connecting-spinner-row">
                <Spinner />
                <span className="term-line term-line--system">connecting to {target}…</span>
              </div>
              <div className="connecting-actions">
                <button type="button" className="term-btn" onClick={onChangeHost}>
                  cancel
                </button>
              </div>
            </>
          )}
        </div>
      </TerminalChrome>
    </div>
  );
}
