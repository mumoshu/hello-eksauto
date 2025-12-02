#!/bin/bash
set -e
set -o pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(realpath "$SCRIPT_DIR/..")
APP_DIR="$PROJECT_ROOT/apps/scheduler"

log() { echo "[BUILD] $1"; }
error() { echo "[BUILD] ERROR: $1" >&2; exit 1; }

# Load variables
eval "$("$SCRIPT_DIR/set-vars.sh")"

if [[ -z "$ECR_REPO_URL" ]]; then
    error "ECR_REPO_URL not set. Deploy ECR first: cd infra/01-ecr && terraform apply"
fi

log "Building Docker image..."
cd "$APP_DIR"
docker build --platform linux/amd64 -t "$ECR_REPO_URL:latest" .

log "Authenticating to ECR..."
aws ecr get-login-password --region "$AWS_REGION" | \
    docker login --username AWS --password-stdin "$AWS_ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com"

log "Pushing image to ECR..."
docker push "$ECR_REPO_URL:latest"

log "Build complete: $ECR_REPO_URL:latest"
