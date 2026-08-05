#!/usr/bin/env bash
# Builds and pushes the load-test generator image into the ECR repo Terraform created, mirroring
# push-images.sh's pattern. Doesn't apply Terraform itself, review the plan and apply manually.
#
# Usage: scripts/push-loadtest-image.sh [tag] [tier]
#   tag defaults to "latest", tier defaults to "tier1"

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
LOADTEST_DIR="$PROJECT_ROOT/loadtest"
TAG="${1:-latest}"
TIER="${2:-tier1}"
INFRA_DIR="$PROJECT_ROOT/infra/$TIER"

for bin in docker aws terraform; do
  command -v "$bin" >/dev/null 2>&1 || { echo "Missing dependency: $bin"; exit 1; }
done

if [[ ! -d "$INFRA_DIR" ]]; then
  echo "No such tier: $INFRA_DIR"
  exit 1
fi

echo "Reading loadtest ECR repo URL from Terraform outputs..."
LOADTEST_REPO=$(terraform -chdir="$INFRA_DIR" output -raw ecr_loadtest_repository_url 2>/dev/null || true)
if [[ -z "$LOADTEST_REPO" ]]; then
  echo "Couldn't read the loadtest ECR repo URL. Run 'terraform apply' in $INFRA_DIR first."
  exit 1
fi

REGISTRY="${LOADTEST_REPO%%/*}"
REGION="$(echo "$REGISTRY" | cut -d. -f4)"
CLUSTER=$(terraform -chdir="$INFRA_DIR" output -raw ecs_cluster_name)

# Re-supplied below: terraform apply doesn't remember a previous invocation's vars, and their defaults scale app/Phoenix to zero.
BUSYBOX_PLACEHOLDER="public.ecr.aws/docker/library/busybox:latest"
echo "Reading the currently deployed app/Phoenix images..."
CURRENT_APP_IMAGE=$(aws ecs describe-task-definition --region "$REGION" --task-definition "$CLUSTER" \
  --query 'taskDefinition.containerDefinitions[0].image' --output text 2>/dev/null || true)
CURRENT_PHOENIX_IMAGE=$(aws ecs describe-task-definition --region "$REGION" --task-definition "${CLUSTER}-phoenix" \
  --query 'taskDefinition.containerDefinitions[0].image' --output text 2>/dev/null || true)

if [[ -z "$CURRENT_APP_IMAGE" || "$CURRENT_APP_IMAGE" == "$BUSYBOX_PLACEHOLDER" \
   || -z "$CURRENT_PHOENIX_IMAGE" || "$CURRENT_PHOENIX_IMAGE" == "$BUSYBOX_PLACEHOLDER" ]]; then
  echo "Tier 1 doesn't look fully deployed yet (app or Phoenix is still on the placeholder image)."
  echo "Follow the README's Deploying to AWS (Tier 1) steps first."
  exit 1
fi

BASTION_ID=$(terraform -chdir="$INFRA_DIR" output -raw bastion_instance_id 2>/dev/null || true)
ENABLE_BASTION_LINE=""
if [[ -n "$BASTION_ID" && "$BASTION_ID" != "null" ]]; then
  ENABLE_BASTION_LINE="enable_bastion  = true"
fi

# External LLM provider for the test run (e.g. Fireworks), avoids Bedrock's account-level RPM
# quota and real-provider per-token cost across repeated runs. Read from a gitignored env file
# instead of hand-maintained tfvars, so it can't drift like the rest of this script's output.
# Missing entirely = load-test against the app's own normally configured provider instead.
LOADTEST_LLM_ENV="$SCRIPT_DIR/loadtest-fireworks.env"
LOADTEST_LLM_LINES=""
if [[ -f "$LOADTEST_LLM_ENV" ]]; then
  echo "Reading external LLM backend config from $LOADTEST_LLM_ENV..."
  set -a
  # shellcheck source=/dev/null
  source "$LOADTEST_LLM_ENV"
  set +a
  LOADTEST_LLM_LINES=$(cat <<EOF
loadtest_llm_base_url                  = "${LOADTEST_LLM_BASE_URL:-}"
loadtest_llm_model_id                  = "${LOADTEST_LLM_MODEL_ID:-}"
loadtest_llm_embedding_model_id        = "${LOADTEST_LLM_EMBEDDING_MODEL_ID:-}"
loadtest_llm_embedding_dim             = ${LOADTEST_LLM_EMBEDDING_DIM:-0}
loadtest_llm_embedding_send_dimensions = ${LOADTEST_LLM_EMBEDDING_SEND_DIMENSIONS:-false}
EOF
)
else
  echo "No $LOADTEST_LLM_ENV found, load-testing against the app's own configured provider" \
       "(copy loadtest-fireworks.env.example to set one)."
fi

BUILD_PLATFORM="linux/arm64"
ARCH_SUFFIX="${BUILD_PLATFORM##*/}"
PUSH_TAG="${TAG}-${ARCH_SUFFIX}"

echo "Logging in to $REGISTRY..."
aws ecr get-login-password --region "$REGION" | docker login --username AWS --password-stdin "$REGISTRY"

HOST_ARCH="$(uname -m)"
if [[ "$HOST_ARCH" != "arm64" && "$HOST_ARCH" != "aarch64" ]]; then
  echo "Checking arm64 emulation support..."
  if ! docker run --rm --platform linux/arm64 busybox true >/dev/null 2>&1; then
    echo "Not registered yet, installing QEMU binfmt handlers for arm64..."
    docker run --privileged --rm tonistiigi/binfmt --install arm64
  fi
fi

echo "Building loadtest image for $BUILD_PLATFORM..."
docker build --platform "$BUILD_PLATFORM" -t "$LOADTEST_REPO:$PUSH_TAG" "$LOADTEST_DIR"

echo "Pushing $LOADTEST_REPO:$PUSH_TAG..."
docker push "$LOADTEST_REPO:$PUSH_TAG"

# Two files: TEST widens the rate limiter for the benchmark, REVERT restores the default after.
LOADTEST_TEST_TFVARS="tfvars/loadtest/loadtest-image.tfvars"
LOADTEST_REVERT_TFVARS="tfvars/loadtest/loadtest-image-revert.tfvars"
mkdir -p "$INFRA_DIR/tfvars/loadtest"

cat > "$INFRA_DIR/$LOADTEST_TEST_TFVARS" <<EOF
loadtest_image  = "$LOADTEST_REPO:$PUSH_TAG"
container_image = "$CURRENT_APP_IMAGE"
phoenix_image   = "$CURRENT_PHOENIX_IMAGE"
$ENABLE_BASTION_LINE
rate_limit_messages_override       = 100000
rate_limit_window_seconds_override = 60
$LOADTEST_LLM_LINES
EOF

cat > "$INFRA_DIR/$LOADTEST_REVERT_TFVARS" <<EOF
loadtest_image  = "$LOADTEST_REPO:$PUSH_TAG"
container_image = "$CURRENT_APP_IMAGE"
phoenix_image   = "$CURRENT_PHOENIX_IMAGE"
$ENABLE_BASTION_LINE
EOF

echo
echo "Pushed. Wrote $INFRA_DIR/$LOADTEST_TEST_TFVARS and $INFRA_DIR/$LOADTEST_REVERT_TFVARS" \
     "(gitignored, same as the other deploy-images tfvars)."
if [[ -n "$LOADTEST_LLM_LINES" ]]; then
  echo "Note: the provider API key itself comes from Secrets Manager (<project>/loadtest-llm-api-key)," \
       "not this file. Update it there if you haven't already, see README."
fi
echo "Showing what 'terraform apply' would change (read-only, not applying):"
terraform -chdir="$INFRA_DIR" plan -var-file="$LOADTEST_TEST_TFVARS"

echo
echo "When you're ready:"
echo "  1. terraform -chdir=$INFRA_DIR apply -var-file=$LOADTEST_TEST_TFVARS"
echo "  2. scripts/run-load-test.sh"
echo "  3. terraform -chdir=$INFRA_DIR apply -var-file=$LOADTEST_REVERT_TFVARS"
