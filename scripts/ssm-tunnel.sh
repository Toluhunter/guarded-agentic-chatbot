#!/usr/bin/env bash
# Port-forwards through the SSM-only bastion to Phoenix, the admin API, RDS, or ElastiCache, so
# you don't have to remember the bastion instance ID, the remote host/port, or the SSM document
# name.
#
# Usage: scripts/ssm-tunnel.sh <phoenix|admin|rds|redis> [local-port] [tier]
#   local-port defaults to the target's own port, tier defaults to "tier1"
#
# Blocks in the foreground for the life of the tunnel; Ctrl+C to end it.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
TARGET="${1:-}"
TIER="${3:-tier1}"
INFRA_DIR="$PROJECT_ROOT/infra/$TIER"

for bin in aws terraform; do
  command -v "$bin" >/dev/null 2>&1 || { echo "Missing dependency: $bin"; exit 1; }
done

case "$TARGET" in
  phoenix) REMOTE_PORT=6006; OUTPUT_NAME="internal_alb_dns_name" ;;
  # Same internal ALB as phoenix, different listener/port - see internal-alb.tf.
  # /admin/* is unreachable any other way.
  admin)   REMOTE_PORT=8000; OUTPUT_NAME="internal_alb_dns_name" ;;
  rds)     REMOTE_PORT=5432; OUTPUT_NAME="rds_endpoint" ;;
  redis)   REMOTE_PORT=6379; OUTPUT_NAME="elasticache_endpoint" ;;
  *)
    echo "Usage: $(basename "$0") <phoenix|admin|rds|redis> [local-port] [tier]"
    exit 1
    ;;
esac

LOCAL_PORT="${2:-$REMOTE_PORT}"

if [[ ! -d "$INFRA_DIR" ]]; then
  echo "No such tier: $INFRA_DIR"
  exit 1
fi

BASTION_ID=$(terraform -chdir="$INFRA_DIR" output -raw bastion_instance_id 2>/dev/null || true)
if [[ -z "$BASTION_ID" || "$BASTION_ID" == "null" ]]; then
  echo "No bastion running. Apply with -var-file=deploy-images-with-bastion.tfvars first."
  exit 1
fi

REMOTE_HOST=$(terraform -chdir="$INFRA_DIR" output -raw "$OUTPUT_NAME")

# Region is embedded in the ECR repo URL itself rather than assumed from the caller's AWS CLI
# config, same trick push-images.sh uses, so this can't drift from whatever Terraform deployed.
APP_REPO=$(terraform -chdir="$INFRA_DIR" output -raw ecr_app_repository_url 2>/dev/null || true)
REGISTRY="${APP_REPO%%/*}"
REGION="$(echo "$REGISTRY" | cut -d. -f4)"

echo "Tunneling localhost:$LOCAL_PORT -> $REMOTE_HOST:$REMOTE_PORT via bastion $BASTION_ID..."
aws ssm start-session \
  --region "$REGION" \
  --target "$BASTION_ID" \
  --document-name AWS-StartPortForwardingSessionToRemoteHost \
  --parameters "{\"host\":[\"$REMOTE_HOST\"],\"portNumber\":[\"$REMOTE_PORT\"],\"localPortNumber\":[\"$LOCAL_PORT\"]}"
