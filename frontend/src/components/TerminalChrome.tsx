"use client";

import { useState, type ReactNode } from "react";
import type { ConnectionStatus } from "@/lib/types";

function statusLabel(status: ConnectionStatus): string {
  switch (status) {
    case "open":
      return "connected";
    case "connecting":
      return "connecting…";
    case "closed":
      return "disconnected";
    case "error":
      return "connection failed";
  }
}

export function StatusLed({ status }: { status: ConnectionStatus }) {
  return (
    <span className="term-status">
      <span className={`status-led status-led--${status}`} />
      {statusLabel(status)}
    </span>
  );
}

export function TerminalChrome({
  title,
  status,
  right,
  tall,
  onClose,
  children,
}: {
  title: string;
  status?: ConnectionStatus;
  right?: ReactNode;
  tall?: boolean;
  /** Wired to the red dot. Omit where there's nothing meaningful to close (e.g. the connect
   * screen), the dot renders disabled rather than doing nothing silently. */
  onClose?: () => void;
  children: ReactNode;
}) {
  const [minimized, setMinimized] = useState(false);
  const [maximized, setMaximized] = useState(false);

  return (
    <div
      className={`term-window${tall && !minimized ? " term-window--tall" : ""}${
        maximized ? " term-window--maximized" : ""
      }`}
    >
      <div className="term-titlebar">
        <span className="term-dots">
          <button
            type="button"
            className="term-dot term-dot--red"
            title="close"
            aria-label="close"
            onClick={onClose}
            disabled={!onClose}
          />
          <button
            type="button"
            className="term-dot term-dot--amber"
            title={minimized ? "restore" : "minimize"}
            aria-label={minimized ? "restore" : "minimize"}
            onClick={() => setMinimized((m) => !m)}
          />
          <button
            type="button"
            className="term-dot term-dot--green"
            title={maximized ? "restore" : "maximize"}
            aria-label={maximized ? "restore" : "maximize"}
            onClick={() => setMaximized((m) => !m)}
          />
        </span>
        <span className="term-title">{title}</span>
        {status ? <StatusLed status={status} /> : null}
        {right}
      </div>
      {minimized ? null : children}
    </div>
  );
}
