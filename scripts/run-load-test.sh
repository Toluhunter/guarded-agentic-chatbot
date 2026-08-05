#!/usr/bin/env bash
# Launches the load-test generator as a one-off Fargate task against the live Tier 1 ALB, waits
# for the concurrency ramp to finish, then fetches its CloudWatch logs. Requires the loadtest
# image to already be pushed and applied: run scripts/push-loadtest-image.sh first.
#
# Usage: scripts/run-load-test.sh [tier]
#   tier defaults to "tier1"
#
# Optional overrides (unset = use loadtest.tf's baked-in defaults):
#   CONCURRENCY_STEPS, STEP_DURATION_SECONDS, MESSAGE_INTERVAL_SECONDS
#
# The app's rate limiter (30 msgs/60s per source IP) will cap this test unless widened first:
#   terraform -chdir=infra/<tier> apply -var rate_limit_messages_override=100000 -var rate_limit_window_seconds_override=60
# then reverted (re-apply without those -var flags) once you're done.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
TIER="${1:-tier1}"
INFRA_DIR="$PROJECT_ROOT/infra/$TIER"

for bin in aws terraform jq; do
  command -v "$bin" >/dev/null 2>&1 || { echo "Missing dependency: $bin"; exit 1; }
done

if [[ ! -d "$INFRA_DIR" ]]; then
  echo "No such tier: $INFRA_DIR"
  exit 1
fi

CLUSTER=$(terraform -chdir="$INFRA_DIR" output -raw ecs_cluster_name 2>/dev/null || true)
TASK_DEF_FAMILY=$(terraform -chdir="$INFRA_DIR" output -raw loadtest_task_definition_family 2>/dev/null || true)
SUBNET_IDS=$(terraform -chdir="$INFRA_DIR" output -json public_subnet_ids 2>/dev/null | jq -r 'join(",")')
SG_ID=$(terraform -chdir="$INFRA_DIR" output -raw loadtest_security_group_id 2>/dev/null || true)
APP_REPO=$(terraform -chdir="$INFRA_DIR" output -raw ecr_app_repository_url 2>/dev/null || true)

if [[ -z "$CLUSTER" || -z "$TASK_DEF_FAMILY" || -z "$SG_ID" || -z "$APP_REPO" ]]; then
  echo "Couldn't read Terraform outputs. Run 'terraform apply' in $INFRA_DIR first" \
       "(push and apply the loadtest image via scripts/push-loadtest-image.sh if you haven't)."
  exit 1
fi

REGISTRY="${APP_REPO%%/*}"
REGION="$(echo "$REGISTRY" | cut -d. -f4)"
LOG_GROUP="/ecs/${CLUSTER}-loadtest"

OVERRIDE_ENV="[]"
for var in CONCURRENCY_STEPS STEP_DURATION_SECONDS MESSAGE_INTERVAL_SECONDS; do
  if [[ -n "${!var:-}" ]]; then
    OVERRIDE_ENV=$(echo "$OVERRIDE_ENV" | jq --arg n "$var" --arg v "${!var}" '. + [{"name":$n,"value":$v}]')
  fi
done

RUN_TASK_ARGS=(--region "$REGION" --cluster "$CLUSTER" --task-definition "$TASK_DEF_FAMILY" --launch-type FARGATE
  --network-configuration "awsvpcConfiguration={subnets=[$SUBNET_IDS],securityGroups=[$SG_ID],assignPublicIp=ENABLED}")

if [[ "$OVERRIDE_ENV" != "[]" ]]; then
  OVERRIDES=$(jq -n --argjson env "$OVERRIDE_ENV" '{containerOverrides: [{name: "loadtest", environment: $env}]}')
  RUN_TASK_ARGS+=(--overrides "$OVERRIDES")
fi

echo "Launching load-test task on $CLUSTER..."
RUN_TASK_OUT=$(aws ecs run-task "${RUN_TASK_ARGS[@]}")
TASK_ARN=$(echo "$RUN_TASK_OUT" | jq -r '.tasks[0].taskArn // empty')

if [[ -z "$TASK_ARN" ]]; then
  echo "Failed to launch task:"
  echo "$RUN_TASK_OUT" | jq -r '.failures[]?.reason // "unknown reason"'
  exit 1
fi

TASK_ID="$(basename "$TASK_ARN")"
echo "Task started: $TASK_ID"
echo "Waiting for the concurrency ramp to finish (several minutes)..."
aws ecs wait tasks-stopped --region "$REGION" --cluster "$CLUSTER" --tasks "$TASK_ARN"

EXIT_CODE=$(aws ecs describe-tasks --region "$REGION" --cluster "$CLUSTER" --tasks "$TASK_ARN" \
  --query 'tasks[0].containers[0].exitCode' --output text)
echo "Task stopped (exit code $EXIT_CODE). Fetching logs..."

aws logs get-log-events \
  --region "$REGION" \
  --log-group-name "$LOG_GROUP" \
  --log-stream-name "loadtest/loadtest/$TASK_ID" \
  --query 'events[*].message' --output text
