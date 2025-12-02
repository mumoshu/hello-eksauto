#!/bin/bash
set -e
set -o pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(realpath "$SCRIPT_DIR/..")

log() { echo "[BUILD] $1"; }
error() { echo "[BUILD] ERROR: $1" >&2; exit 1; }

# Load variables
eval "$("$SCRIPT_DIR/set-vars.sh")"

if [[ -z "$BACKEND_ECR_URL" ]]; then
    error "BACKEND_ECR_URL not set. Deploy ECR first: cd infra/01-ecr && terraform apply"
fi
if [[ -z "$FRONTEND_ECR_URL" ]]; then
    error "FRONTEND_ECR_URL not set. Deploy ECR first: cd infra/01-ecr && terraform apply"
fi
if [[ -z "$TESTRUNNER_ECR_URL" ]]; then
    error "TESTRUNNER_ECR_URL not set. Deploy ECR first: cd infra/01-ecr && terraform apply"
fi

# Authenticate to ECR
log "Authenticating to ECR..."
aws ecr get-login-password --region "$AWS_REGION" | \
    docker login --username AWS --password-stdin "$AWS_ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com"

# Build backend image
log "Building backend Docker image..."
cd "$PROJECT_ROOT/apps/backend"
docker build --platform linux/amd64 -t "$BACKEND_ECR_URL:latest" .

log "Pushing backend image to ECR..."
docker push "$BACKEND_ECR_URL:latest"
log "Backend image pushed: $BACKEND_ECR_URL:latest"

# Build frontend image
log "Building frontend Docker image..."
cd "$PROJECT_ROOT/apps/frontend"
docker build --platform linux/amd64 -t "$FRONTEND_ECR_URL:latest" .

log "Pushing frontend image to ECR..."
docker push "$FRONTEND_ECR_URL:latest"
log "Frontend image pushed: $FRONTEND_ECR_URL:latest"

# Build testrunner image
log "Building testrunner Docker image..."
cd "$PROJECT_ROOT/apps/testrunner"
docker build --platform linux/amd64 -t "$TESTRUNNER_ECR_URL:latest" .

log "Pushing testrunner image to ECR..."
docker push "$TESTRUNNER_ECR_URL:latest"
log "Testrunner image pushed: $TESTRUNNER_ECR_URL:latest"

log ""
log "Build complete!"
log "  Backend:    $BACKEND_ECR_URL:latest"
log "  Frontend:   $FRONTEND_ECR_URL:latest"
log "  Testrunner: $TESTRUNNER_ECR_URL:latest"
