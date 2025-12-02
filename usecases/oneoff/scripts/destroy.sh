#!/bin/bash
set -e
set -o pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(realpath "$SCRIPT_DIR/..")

log() { echo "[DESTROY] $1"; }
error() { echo "[DESTROY] ERROR: $1" >&2; exit 1; }

# Load variables
eval "$("$SCRIPT_DIR/set-vars.sh")" 2>/dev/null || true

# --- Step 1: Delete Kubernetes resources ---
log "Step 1: Deleting Kubernetes resources..."

# Try to delete the namespace (which will delete all resources in it)
if kubectl get namespace hello-eksauto-oneoff &>/dev/null; then
    log "Deleting namespace hello-eksauto-oneoff..."
    kubectl delete namespace hello-eksauto-oneoff --ignore-not-found --wait=false

    # Wait for namespace deletion (with timeout)
    log "Waiting for namespace deletion (max 60s)..."
    for i in {1..12}; do
        if ! kubectl get namespace hello-eksauto-oneoff &>/dev/null; then
            log "Namespace deleted."
            break
        fi
        sleep 5
    done
else
    log "Namespace hello-eksauto-oneoff not found, skipping."
fi

# --- Step 2: Destroy ECR (Terraform) ---
log "Step 2: Destroying ECR repository..."
cd "$PROJECT_ROOT/infra/01-ecr"

if [[ -f "terraform.tfstate" ]]; then
    # First, delete all images in the repository
    if [[ -n "$AWS_REGION" ]]; then
        log "Deleting images from ECR repository..."
        REPO_NAME="hello-eksauto-oneoff-app"
        aws ecr batch-delete-image \
            --repository-name "$REPO_NAME" \
            --image-ids "$(aws ecr list-images --repository-name "$REPO_NAME" --query 'imageIds[*]' --output json 2>/dev/null || echo '[]')" \
            --region "$AWS_REGION" 2>/dev/null || true
    fi

    terraform destroy -auto-approve -input=false
else
    log "ECR not deployed (no terraform.tfstate), skipping."
fi

log ""
log "========================================="
log "Destroy complete!"
log "========================================="
log ""
log "Note: Shared infrastructure (infra/terraform) was NOT destroyed."
log "To destroy shared infrastructure, run:"
log "  cd ../../infra/terraform && terraform destroy"
log ""
