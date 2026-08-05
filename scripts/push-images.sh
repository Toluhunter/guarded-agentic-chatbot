#!/usr/bin/env bash
# Builds the backend image and pushes Phoenix image
# into the ECR repos created by the target tier's first apply.
#
# Usage: scripts/push-images.sh [tag] [tier]
#   tag defaults to "latest", tier defaults to "tier1"

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
BACKEND_DIR="$PROJECT_ROOT/backend"
TAG="${1:-latest}"
TIER="${2:-tier1}"
INFRA_DIR="$PROJECT_ROOT/infra/$TIER"

for bin in docker aws terraform jq; do
  command -v "$bin" >/dev/null 2>&1 || { echo "Missing dependency: $bin"; exit 1; }
done

BUILD_PLATFORM="linux/arm64"
ARCH_SUFFIX="${BUILD_PLATFORM##*/}"
PUSH_TAG="${TAG}-${ARCH_SUFFIX}"

if [[ ! -d "$INFRA_DIR" ]]; then
  echo "No such tier: $INFRA_DIR"
  exit 1
fi

echo "Reading ECR repo URLs from Terraform outputs..."
APP_REPO=$(terraform -chdir="$INFRA_DIR" output -raw ecr_app_repository_url 2>/dev/null || true)
PHOENIX_REPO=$(terraform -chdir="$INFRA_DIR" output -raw ecr_phoenix_repository_url 2>/dev/null || true)

if [[ -z "$APP_REPO" || -z "$PHOENIX_REPO" ]]; then
  echo "Couldn't read ECR repo URLs. Run 'terraform apply' in $INFRA_DIR first" \
       "(container_image and phoenix_image can stay blank on that first apply)."
  exit 1
fi

# Both repos share the same registry, region is embedded in the URL itself rather than assumed
# from the caller's AWS CLI config, so this can't drift from whatever Terraform actually deployed.
REGISTRY="${APP_REPO%%/*}"
REGION="$(echo "$REGISTRY" | cut -d. -f4)"

echo "Logging in to $REGISTRY..."
aws ecr get-login-password --region "$REGION" | docker login --username AWS --password-stdin "$REGISTRY"

HOST_ARCH="$(uname -m)"
if [[ "$HOST_ARCH" != "arm64" && "$HOST_ARCH" != "aarch64" ]]; then
  echo "Checking arm64 emulation support (needed to build for Graviton on this $HOST_ARCH host)..."
  if ! docker run --rm --platform linux/arm64 busybox true >/dev/null 2>&1; then
    echo "Not registered yet, installing QEMU binfmt handlers for arm64..."
    docker run --privileged --rm tonistiigi/binfmt --install arm64
  fi
fi

echo "Building backend image for $BUILD_PLATFORM..."
docker build --platform "$BUILD_PLATFORM" -t "$APP_REPO:$PUSH_TAG" "$BACKEND_DIR"

echo "Pushing $APP_REPO:$PUSH_TAG..."
docker push "$APP_REPO:$PUSH_TAG"

echo "Resolving arizephoenix/phoenix:latest's $ARCH_SUFFIX digest..."
PHOENIX_DIGEST=$(docker manifest inspect arizephoenix/phoenix:latest \
  | jq -r --arg arch "$ARCH_SUFFIX" '.manifests[] | select(.platform.architecture == $arch and .platform.os == "linux") | .digest')

if [[ -z "$PHOENIX_DIGEST" || "$PHOENIX_DIGEST" == "null" ]]; then
  echo "Couldn't resolve a $ARCH_SUFFIX digest for arizephoenix/phoenix:latest"
  exit 1
fi

# Pulling by digest (rather than "arizephoenix/phoenix:latest") never touches the local :latest
# tag docker-compose.yml relies on for local dev, so this can't leave that tag pinned to the
# wrong architecture for a host running local dev afterward.
echo "Pulling arizephoenix/phoenix@$PHOENIX_DIGEST..."
docker pull "arizephoenix/phoenix@$PHOENIX_DIGEST"

echo "Retagging and pushing $PHOENIX_REPO:$PUSH_TAG..."
docker tag "arizephoenix/phoenix@$PHOENIX_DIGEST" "$PHOENIX_REPO:$PUSH_TAG"
docker push "$PHOENIX_REPO:$PUSH_TAG"

NO_BASTION_TFVARS="tfvars/deploy/deploy-images-no-bastion.tfvars"
WITH_BASTION_TFVARS="tfvars/deploy/deploy-images-with-bastion.tfvars"
mkdir -p "$INFRA_DIR/tfvars/deploy"

cat > "$INFRA_DIR/$NO_BASTION_TFVARS" <<EOF
container_image = "$APP_REPO:$PUSH_TAG"
phoenix_image   = "$PHOENIX_REPO:$PUSH_TAG"
enable_bastion  = false
EOF

cat > "$INFRA_DIR/$WITH_BASTION_TFVARS" <<EOF
container_image = "$APP_REPO:$PUSH_TAG"
phoenix_image   = "$PHOENIX_REPO:$PUSH_TAG"
enable_bastion  = true
EOF

echo
echo "Both images pushed. Wrote $INFRA_DIR/$NO_BASTION_TFVARS and $INFRA_DIR/$WITH_BASTION_TFVARS" \
     "(gitignored, same as any other *.tfvars in this tier)."
echo "Showing what 'terraform apply' would change (read-only, not applying):"
terraform -chdir="$INFRA_DIR" plan -var-file="$NO_BASTION_TFVARS"

echo
echo "When you're ready, apply whichever fits:"
echo "  terraform -chdir=$INFRA_DIR apply -var-file=$NO_BASTION_TFVARS    # workload only, leave it alone otherwise"
echo "  terraform -chdir=$INFRA_DIR apply -var-file=$WITH_BASTION_TFVARS  # workload + SSM bastion for admin access"
