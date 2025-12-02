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

# Build and push API image
log "Building API image..."
cd "$PROJECT_ROOT/apps/api"
docker build --platform linux/amd64 -t "$API_IMAGE_URI" .
log "Pushing API image to $API_IMAGE_URI..."
docker push "$API_IMAGE_URI"

# Build and push testrunner image
log "Building testrunner image..."
cd "$PROJECT_ROOT/apps/testrunner"
docker build --platform linux/amd64 -t "$TESTRUNNER_IMAGE_URI" .
log "Pushing testrunner image to $TESTRUNNER_IMAGE_URI..."
docker push "$TESTRUNNER_IMAGE_URI"

log "Build complete!"
log "  API image: $API_IMAGE_URI"
log "  Testrunner image: $TESTRUNNER_IMAGE_URI"
