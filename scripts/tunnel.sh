#!/usr/bin/env bash
# Port-forwards to a Tier 2 droplet service that's deliberately loopback-only
# (127.0.0.1:<port>, see docker-compose.prod.yml), so it's never reachable from the
# public internet, only through a tunnel like this one.
#
# Usage: scripts/tunnel.sh <phoenix|postgres|redis|minio> [local-port]
#   local-port defaults to the target's own port
#
# Blocks in the foreground for the life of the tunnel; Ctrl+C to end it.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
TARGET="${1:-}"
SSH_KEY="${TUNNEL_SSH_KEY:-$HOME/.ssh/do_guarded_agentic_chatbot}"

for bin in ssh terraform; do
  command -v "$bin" >/dev/null 2>&1 || { echo "Missing dependency: $bin"; exit 1; }
done

case "$TARGET" in
  phoenix)  REMOTE_PORT=6006 ;;
  postgres) REMOTE_PORT=5432 ;;
  redis)    REMOTE_PORT=6379 ;;
  minio)    REMOTE_PORT=9001 ;;
  *)
    echo "Usage: $(basename "$0") <phoenix|postgres|redis|minio> [local-port]"
    exit 1
    ;;
esac

LOCAL_PORT="${2:-$REMOTE_PORT}"

DROPLET_IP=$(terraform -chdir="$PROJECT_ROOT/infra/tier2/digitalocean" output -raw droplet_ip)

echo "Tunneling localhost:$LOCAL_PORT -> $DROPLET_IP:$REMOTE_PORT (loopback-only on the droplet)..."
ssh -N -L "$LOCAL_PORT:localhost:$REMOTE_PORT" -i "$SSH_KEY" "root@$DROPLET_IP"
