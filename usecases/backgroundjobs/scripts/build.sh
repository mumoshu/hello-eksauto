#!/bin/bash
set -e
set -o pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(realpath "$SCRIPT_DIR/..")
APP_DIR="$PROJECT_ROOT/apps/worker"

log() { echo "[BUILD] $1"; }
error() { echo "[BUILD] ERROR: $1" >&2; exit 1; }

# Load variables
eval "$("$SCRIPT_DIR/set-vars.sh")"

# Validate required variables
if [[ -z "$AWS_ACCOUNT_ID" ]]; then
    error "AWS_ACCOUNT_ID is not set"
fi

if [[ -z "$AWS_REGION" ]]; then
    error "AWS_REGION is not set"
fi

if [[ -z "$ECR_REPO_URL" ]]; then
    error "ECR_REPO_URL is not set. Deploy ECR first with: terraform apply in infra/01-ecr/"
fi

# Build Docker image
log "Building Docker image..."
cd "$APP_DIR"
docker build --platform linux/amd64 -t hello-eksauto-backgroundjobs-app:latest .

# Authenticate to ECR
log "Authenticating to ECR..."
aws ecr get-login-password --region "$AWS_REGION" | \
    docker login --username AWS --password-stdin "${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"

# Tag and push
log "Tagging image as ${ECR_REPO_URL}:latest..."
docker tag hello-eksauto-backgroundjobs-app:latest "${ECR_REPO_URL}:latest"

log "Pushing image to ECR..."
docker push "${ECR_REPO_URL}:latest"

log "Build complete! Image: ${ECR_REPO_URL}:latest"
