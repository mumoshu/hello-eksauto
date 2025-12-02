#!/bin/bash
set -e
set -o pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(realpath "$SCRIPT_DIR/..")

log() { echo "[DESTROY] $1"; }
error() { echo "[DESTROY] ERROR: $1" >&2; exit 1; }

# Load variables
eval "$("$SCRIPT_DIR/set-vars.sh")"

# --- Step 1: Delete Kubernetes resources ---
log "Step 1: Deleting Kubernetes namespace..."
kubectl delete namespace hello-eksauto-scheduledjobs --ignore-not-found --wait=false

# Wait for namespace deletion
log "Waiting for namespace deletion..."
kubectl wait --for=delete namespace/hello-eksauto-scheduledjobs --timeout=60s 2>/dev/null || true

# --- Step 2: Delete ECR images and destroy ECR ---
log "Step 2: Destroying ECR repository..."
cd "$PROJECT_ROOT/infra/01-ecr"
if [[ -f "terraform.tfstate" ]]; then
    # Delete all images first (required for force_delete)
    ECR_REPO_URL=$(terraform output -raw repository_url 2>/dev/null || echo "")
    if [[ -n "$ECR_REPO_URL" ]]; then
        log "Deleting ECR images..."
        REPO_NAME=$(echo "$ECR_REPO_URL" | cut -d'/' -f2)
        aws ecr batch-delete-image \
            --repository-name "$REPO_NAME" \
            --image-ids "$(aws ecr list-images --repository-name "$REPO_NAME" --query 'imageIds[*]' --output json)" \
            2>/dev/null || true
    fi
    terraform destroy -auto-approve -input=false
fi

log ""
log "========================================="
log "Destruction complete!"
log "========================================="
