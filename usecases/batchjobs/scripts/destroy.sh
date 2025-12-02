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

# Delete Jobs first (they reference the LocalQueue)
if kubectl get jobs -n hello-eksauto-batchjobs &>/dev/null; then
    log "Deleting all Jobs in namespace..."
    kubectl delete jobs --all -n hello-eksauto-batchjobs --ignore-not-found
fi

# --- Step 2: Destroy Kueue queues and uninstall Kueue controller (Terraform) ---
log "Step 2: Destroying Kueue queues and uninstalling Kueue controller..."
cd "$PROJECT_ROOT/infra/02-kueue"
if [[ -f "terraform.tfstate" ]]; then
    terraform destroy -auto-approve -input=false || log "Warning: Kueue queue destruction had issues"

    # Uninstall Kueue controller (installed by apply.sh via install-kueue.sh)
    if [[ -f "uninstall-kueue.sh" ]]; then
        log "Uninstalling Kueue controller..."
        chmod +x uninstall-kueue.sh
        ./uninstall-kueue.sh || log "Warning: Kueue uninstall had issues"
    fi
else
    log "Kueue queues not deployed (no terraform.tfstate), skipping."
fi

# --- Step 3: Delete namespace ---
log "Step 3: Deleting namespace..."
if kubectl get namespace hello-eksauto-batchjobs &>/dev/null; then
    log "Deleting namespace hello-eksauto-batchjobs..."
    kubectl delete namespace hello-eksauto-batchjobs --ignore-not-found --wait=false

    # Wait for namespace deletion (with timeout)
    log "Waiting for namespace deletion (max 60s)..."
    for i in {1..12}; do
        if ! kubectl get namespace hello-eksauto-batchjobs &>/dev/null; then
            log "Namespace deleted."
            break
        fi
        sleep 5
    done
else
    log "Namespace hello-eksauto-batchjobs not found, skipping."
fi

# --- Step 4: Destroy ECR (Terraform) ---
log "Step 4: Destroying ECR repository..."
cd "$PROJECT_ROOT/infra/01-ecr"

if [[ -f "terraform.tfstate" ]]; then
    # First, delete all images in the repository
    if [[ -n "$AWS_REGION" ]]; then
        log "Deleting images from ECR repository..."
        REPO_NAME="hello-eksauto-batchjobs-app"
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
log "Note: Kueue controller was NOT uninstalled (shared across usecases)."
log ""
log "To uninstall Kueue (if no longer needed):"
log "  cd $PROJECT_ROOT/infra/02-kueue && ./uninstall-kueue.sh"
log ""
log "To destroy shared infrastructure, run:"
log "  cd ../../infra/terraform && terraform destroy"
log ""
