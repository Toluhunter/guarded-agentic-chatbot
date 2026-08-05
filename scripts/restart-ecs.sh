#!/usr/bin/env bash
# Forces a new ECS deployment of the app service, so it picks up a changed secret (e.g. the real
# Phoenix API key, per the README's deploy steps) or a freshly pushed image tag with the same tag
# name, without needing to remember the cluster/service names or region.
#
# Usage: scripts/restart-ecs.sh [tier]
#   tier defaults to "tier1"

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
TIER="${1:-tier1}"
INFRA_DIR="$PROJECT_ROOT/infra/$TIER"

for bin in aws terraform; do
  command -v "$bin" >/dev/null 2>&1 || { echo "Missing dependency: $bin"; exit 1; }
done

if [[ ! -d "$INFRA_DIR" ]]; then
  echo "No such tier: $INFRA_DIR"
  exit 1
fi

CLUSTER=$(terraform -chdir="$INFRA_DIR" output -raw ecs_cluster_name 2>/dev/null || true)
SERVICE=$(terraform -chdir="$INFRA_DIR" output -raw ecs_service_name 2>/dev/null || true)
APP_REPO=$(terraform -chdir="$INFRA_DIR" output -raw ecr_app_repository_url 2>/dev/null || true)

if [[ -z "$CLUSTER" || -z "$SERVICE" || -z "$APP_REPO" ]]; then
  echo "Couldn't read Terraform outputs. Run 'terraform apply' in $INFRA_DIR first."
  exit 1
fi

# Region is embedded in the ECR repo URL itself rather than assumed from the caller's AWS CLI
# config, same trick push-images.sh uses, so this can't drift from whatever Terraform deployed.
REGISTRY="${APP_REPO%%/*}"
REGION="$(echo "$REGISTRY" | cut -d. -f4)"

echo "Forcing a new deployment of $SERVICE on cluster $CLUSTER ($REGION)..."
aws ecs update-service --region "$REGION" --cluster "$CLUSTER" --service "$SERVICE" \
  --force-new-deployment >/dev/null

echo "Waiting for the rollout to stabilize (this can take a minute or two)..."
aws ecs wait services-stable --region "$REGION" --cluster "$CLUSTER" --services "$SERVICE"

echo "Done, $SERVICE is stable on the new deployment."
