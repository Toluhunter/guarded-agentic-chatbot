# ---- base: shared by every other stage ----
FROM node:22-alpine AS base
WORKDIR /app

# ---- deps: installed once, reused by dev and builder so neither reinstalls on its own ----
FROM base AS deps
COPY package.json package-lock.json* ./
RUN npm ci

# ---- dev: docker-compose's target, source is bind-mounted over this, node_modules/.next
# stay as anonymous volumes (see docker-compose.yml) so the container's own linux/musl
# installs aren't shadowed by whatever's in the host's node_modules. Turbopack's --reload
# picks up bind-mounted edits with no extra config needed on Linux hosts. ----
FROM base AS dev
ENV NODE_ENV=development
COPY --from=deps /app/node_modules ./node_modules
COPY . .
EXPOSE 3000
CMD ["npm", "run", "dev"]

# ---- builder: production build, Next's "standalone" output so the runner stage below
# only needs the trimmed server bundle, not the full node_modules tree ----
FROM base AS builder
ENV NODE_ENV=production
COPY --from=deps /app/node_modules ./node_modules
COPY . .
RUN npm run build

# ---- runner: default target, minimal image for testing the production build locally ----
FROM node:22-alpine AS runner
WORKDIR /app
ENV NODE_ENV=production
RUN addgroup --system --gid 1001 nodejs && adduser --system --uid 1001 nextjs
COPY --from=builder /app/public ./public
COPY --from=builder --chown=nextjs:nodejs /app/.next/standalone ./
COPY --from=builder --chown=nextjs:nodejs /app/.next/static ./.next/static
USER nextjs
EXPOSE 3000
ENV PORT=3000
HEALTHCHECK --interval=30s --timeout=5s --start-period=15s \
    CMD wget -q -O- http://localhost:3000/ || exit 1
CMD ["node", "server.js"]
