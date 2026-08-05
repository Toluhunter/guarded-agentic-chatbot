# Frontend: terminal test console

A small Next.js app for exercising the `/ws/chat` WebSocket endpoint by hand, instead of
`wscat`, plus an admin panel for triggering `/admin/ingest` without curl. Terminal-styled
(Iceland font, CRT-green scrollback), asks for the target base URL on first load, and remembers
sessions locally per base URL so you can pick up where you left off.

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

Either way, enter the backend's base URL once the page loads (e.g. `ws://localhost:9999` for the
docker-compose stack's `app` service, or `ws://localhost:8000` if you're running the backend
directly), and start chatting.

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
- **Admin panel** (`src/components/AdminPanel.tsx`, click "admin" in the titlebar): a separate
  endpoint field plus the `ADMIN_API_KEY` value, independent of the chat connection, since on a
  real deployment `/admin/*` only exists behind the bastion tunnel (`ssm-tunnel.sh admin`), a
  different host than the public chat endpoint. Neither the endpoint nor the key is persisted to
  `localStorage`, unlike chat sessions, admin actions are rare and there's no reason to keep a
  bearer credential sitting in browser storage between visits.

See `src/lib/storage.ts` for the storage schema and `src/lib/useChatSocket.ts` for the WebSocket
protocol handling.
