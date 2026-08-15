# Frontend: terminal test console

A small Next.js app for exercising the `/ws/chat` WebSocket endpoint by hand, instead of
`wscat`, plus an admin panel for triggering `/admin/ingest` without curl. Terminal-styled
(Iceland font, CRT-green scrollback), asks for the target base URL on first load, and remembers
sessions locally per base URL so you can pick up where you left off. A guided walkthrough
(the "?" button in the titlebar, also shown automatically on first run) covers all of this
interactively.

## Running

Via the repo's `docker-compose.yml` (recommended, hot reload, no local Node install needed):

```bash
docker compose up frontend
```

Open http://localhost:3100 (mapped from the container's 3000; host 3000 is commonly already
taken by some other local Next.js project). Source is bind-mounted, so edits under `src/` reload
immediately; `node_modules`/`.next` stay inside the container as anonymous volumes so a
host-installed `node_modules` (different OS/arch than the container's Alpine/musl image) never
shadows the one `npm ci` installed at build time.

Or standalone, without Docker:

```bash
npm install
npm run dev   # http://localhost:3000
```

Either way, connect once the page loads: click "local" for the docker-compose stack's `app`
service (`ws://localhost:9999`), or enter a host yourself (`localhost:8000` if you're running
the backend directly, or a real deployment's address). A bad host shows a spinner while it
tries, then a clear error with a retry, it never hangs silently. Need a non-default endpoint
path? Open "advanced" on the connect screen, it defaults to `/ws/chat` and is remembered per
host.

**Testing the production build**: `Dockerfile`'s default (non-`dev`) target is a separate,
minimal multi-stage build: `npm run build` with Next's standalone output, copied into a bare
`node:22-alpine` runner with no dev dependencies. `docker compose` always targets `dev`; to try
the production image instead:

```bash
docker build -t guarded-agentic-chatbot-frontend ./frontend
docker run --rm -p 3100:3000 guarded-agentic-chatbot-frontend
```

## How it works

- **Chat talks to `/ws/chat`**, reading the same query-string `session_id` resume convention the
  backend already implements. Session lists and transcripts live in the browser's `localStorage`,
  not on the server (the backend has no endpoint to list or fetch past sessions).
- **Scoping**: everything is namespaced under the base URL you connect to, so sessions against
  `ws://localhost:9999` don't show up when you point the console at a different host.
- **Resume logic**: switching back to an older session reconnects with `?session_id=<id>`. If the
  server no longer recognizes that id (expired, or deleted after repeated guardrail trips), it
  hands back a new one, the console detects the mismatch, marks the old session dead in the
  switcher, and starts fresh under the new id.
- **Connection states**: `connecting` / `open` / `closed` / `error`. The first connection
  attempt after a host change shows a full-screen spinner (`ConnectingScreen.tsx`), with an
  8-second timeout in case a target is routable but silently drops the connection instead of
  refusing it outright. Reconnects during an active session (new session, session switch) only
  update the small titlebar status LED, not the full screen, that's reserved for the case where
  the user doesn't yet know whether the host they entered actually works.
- **Guided walkthrough** (`src/components/Coachmark.tsx`, `Tour.tsx`): coach marks that spot
  the real button or field in question, not a generic modal. Split into a connect-screen tour
  and a chat-screen tour, since each points at elements that only exist on its own screen. The
  connect tour runs once on first load; the chat tour runs once on first successful connection.
  Each has its own "seen" flag in `localStorage`, and the "?" titlebar button replays whichever
  tour matches the screen you're on.
- **Admin panel** (`src/components/AdminPanel.tsx`, click "admin" in the titlebar): a separate
  endpoint field plus the `ADMIN_API_KEY` value, independent of the chat connection, since on a
  real deployment `/admin/*` only exists behind the bastion tunnel (`ssm-tunnel.sh admin`), a
  different host than the public chat endpoint. Neither the endpoint nor the key is persisted to
  `localStorage`, unlike chat sessions, admin actions are rare and there's no reason to keep a
  bearer credential sitting in browser storage between visits.

See `src/lib/storage.ts` for the storage schema and `src/lib/useChatSocket.ts` for the WebSocket
protocol handling.
