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
kubectl delete namespace hello-eksauto-backend --ignore-not-found --wait=false

# Wait for namespace deletion
log "Waiting for namespace deletion..."
kubectl wait --for=delete namespace/hello-eksauto-backend --timeout=60s 2>/dev/null || true

# --- Step 2: Delete ECR images and destroy ECR ---
log "Step 2: Destroying ECR repositories..."
cd "$PROJECT_ROOT/infra/01-ecr"
if [[ -f "terraform.tfstate" ]]; then
    # Delete all images first (force_delete should handle this, but let's be safe)
    for repo_name in "hello-eksauto-backend-backend" "hello-eksauto-backend-frontend" "hello-eksauto-backend-testrunner"; do
        log "Deleting images from $repo_name..."
        IMAGE_IDS=$(aws ecr list-images --repository-name "$repo_name" --query 'imageIds[*]' --output json 2>/dev/null || echo "[]")
        if [[ "$IMAGE_IDS" != "[]" && "$IMAGE_IDS" != "" ]]; then
            aws ecr batch-delete-image \
                --repository-name "$repo_name" \
                --image-ids "$IMAGE_IDS" \
                2>/dev/null || true
        fi
    done

    terraform destroy -auto-approve -input=false
fi

log ""
log "========================================="
log "Destruction complete!"
log "========================================="
