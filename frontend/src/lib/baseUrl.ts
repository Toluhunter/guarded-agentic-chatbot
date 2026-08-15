/**
 * Normalizes and validates a user-entered base URL for the chatbot's WebSocket endpoint.
 * Accepts bare host:port (assumes ws://), or an explicit ws://, wss://, http://, https:// URL
 * (http(s) is translated to the matching ws(s) scheme, since people paste in the load
 * balancer's plain URL without thinking about the scheme).
 */
export function normalizeBaseUrl(input: string): { ok: true; value: string } | { ok: false; error: string } {
  const trimmed = input.trim().replace(/\/+$/, "");
  if (!trimmed) {
    return { ok: false, error: "Enter a base URL, e.g. ws://localhost:8000" };
  }

  const withScheme = /^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//.test(trimmed) ? trimmed : `ws://${trimmed}`;

  let url: URL;
  try {
    url = new URL(withScheme);
  } catch {
    return { ok: false, error: "That doesn't look like a valid URL" };
  }

  if (url.protocol === "http:") url.protocol = "ws:";
  else if (url.protocol === "https:") url.protocol = "wss:";

  if (url.protocol !== "ws:" && url.protocol !== "wss:") {
    return { ok: false, error: "URL must use ws://, wss://, http://, or https://" };
  }

  if (!url.hostname) {
    return { ok: false, error: "Missing host" };
  }

  // Any path here is dropped, not kept - the dedicated path field owns that job now, so
  // there's exactly one place path composition happens instead of two competing ones.
  const value = `${url.protocol}//${url.host}`;
  return { ok: true, value };
}

/** Normalizes the optional chat endpoint path field. Always succeeds: blank means "use the
 * default", anything else gets a leading slash and no trailing one. */
export function normalizePath(input: string): string {
  const trimmed = input.trim();
  if (!trimmed) return "/ws/chat";
  const withSlash = trimmed.startsWith("/") ? trimmed : `/${trimmed}`;
  const cleaned = withSlash.replace(/\/+$/, "");
  return cleaned || "/ws/chat";
}

export function httpBaseUrl(baseUrl: string): string {
  const httpScheme = baseUrl.startsWith("wss://") ? "https://" : "http://";
  const rest = baseUrl.replace(/^wss?:\/\//, "");
  return `${httpScheme}${rest}`;
}

export function httpHealthUrl(baseUrl: string): string {
  return `${httpBaseUrl(baseUrl)}/health`;
}

/**
 * Normalizes a user-entered admin endpoint URL. Unlike normalizeBaseUrl, this stays http(s) -
 * the admin API isn't a WebSocket, and on a real deployment it's a different host entirely
 * (the ssm-tunnel.sh admin tunnel), not the same one the chat connection uses.
 */
export function normalizeAdminUrl(input: string): { ok: true; value: string } | { ok: false; error: string } {
  const trimmed = input.trim().replace(/\/+$/, "");
  if (!trimmed) {
    return { ok: false, error: "Enter the admin endpoint, e.g. http://localhost:8000" };
  }

  const withScheme = /^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//.test(trimmed) ? trimmed : `http://${trimmed}`;

  let url: URL;
  try {
    url = new URL(withScheme);
  } catch {
    return { ok: false, error: "That doesn't look like a valid URL" };
  }

  if (url.protocol !== "http:" && url.protocol !== "https:") {
    return { ok: false, error: "URL must use http:// or https://" };
  }

  const value = `${url.protocol}//${url.host}${url.pathname === "/" ? "" : url.pathname}`;
  return { ok: true, value };
}

export function wsChatUrl(baseUrl: string, path: string, sessionId: string | null): string {
  const qs = sessionId ? `?session_id=${encodeURIComponent(sessionId)}` : "";
  return `${baseUrl}${path}${qs}`;
}
