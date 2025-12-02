#!/bin/bash
set -e
set -o pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(realpath "$SCRIPT_DIR/..")

log() { echo "[BUILD] $1"; }
error() { echo "[BUILD] ERROR: $1" >&2; exit 1; }

# Load variables
eval "$("$SCRIPT_DIR/set-vars.sh")"

[[ -z "$AWS_ACCOUNT_ID" ]] && error "AWS_ACCOUNT_ID not set"
[[ -z "$ECR_REGISTRY" ]] && error "ECR_REGISTRY not set"

# Login to ECR
log "Logging in to ECR..."
aws ecr get-login-password --region "$AWS_REGION" | docker login --username AWS --password-stdin "$ECR_REGISTRY"

# Build and push webapp image
log "Building webapp image..."
cd "$PROJECT_ROOT/apps/webapp"
docker build --platform linux/amd64 -t "$WEBAPP_IMAGE_URI" .
log "Pushing webapp image to $WEBAPP_IMAGE_URI..."
docker push "$WEBAPP_IMAGE_URI"

# Build and push testrunner image
log "Building testrunner image..."
cd "$PROJECT_ROOT/tests/webtest"
docker build --platform linux/amd64 -t "$TESTRUNNER_IMAGE_URI" .
log "Pushing testrunner image to $TESTRUNNER_IMAGE_URI..."
docker push "$TESTRUNNER_IMAGE_URI"

log "Build complete!"
log "  Webapp image: $WEBAPP_IMAGE_URI"
log "  Testrunner image: $TESTRUNNER_IMAGE_URI"
