#!/bin/bash
set -e
set -o pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(realpath "$SCRIPT_DIR/..")
SHARED_INFRA_DIR=$(realpath "$PROJECT_ROOT/../../infra/terraform")

log() { echo "[DESTROY] $1"; }
error() { echo "[DESTROY] ERROR: $1" >&2; exit 1; }

# Load variables
eval "$("$SCRIPT_DIR/set-vars.sh")" 2>/dev/null || true

# Get EKS cluster name for Pod Identity cleanup
EKS_CLUSTER_NAME=""
if [[ -f "$SHARED_INFRA_DIR/terraform.tfstate" ]]; then
    EKS_CLUSTER_NAME=$(cd "$SHARED_INFRA_DIR" && terraform output -raw eks_cluster_name 2>/dev/null || echo "")
fi

# --- Step 1: Delete Pod Identity association ---
log "Step 1: Deleting Pod Identity association..."
if [[ -n "$EKS_CLUSTER_NAME" ]]; then
    ASSOCIATION_ID=$(aws eks list-pod-identity-associations \
        --cluster-name "$EKS_CLUSTER_NAME" \
        --namespace hello-eksauto-backgroundjobs \
        --service-account hello-eksauto-backgroundjobs-sa \
        --query 'associations[0].associationId' \
        --output text 2>/dev/null || echo "")

    if [[ -n "$ASSOCIATION_ID" ]] && [[ "$ASSOCIATION_ID" != "None" ]]; then
        log "Deleting Pod Identity association: $ASSOCIATION_ID"
        aws eks delete-pod-identity-association \
            --cluster-name "$EKS_CLUSTER_NAME" \
            --association-id "$ASSOCIATION_ID" || true
    else
        log "No Pod Identity association found, skipping."
    fi
else
    log "EKS cluster name not found, skipping Pod Identity cleanup."
fi

# --- Step 2: Delete Kubernetes resources ---
log "Step 2: Deleting Kubernetes resources..."

# Try to delete the namespace (which will delete all resources in it)
if kubectl get namespace hello-eksauto-backgroundjobs &>/dev/null; then
    log "Deleting namespace hello-eksauto-backgroundjobs..."
    kubectl delete namespace hello-eksauto-backgroundjobs --ignore-not-found --wait=false

    # Wait for namespace deletion (with timeout)
    log "Waiting for namespace deletion (max 60s)..."
    for i in {1..12}; do
        if ! kubectl get namespace hello-eksauto-backgroundjobs &>/dev/null; then
            log "Namespace deleted."
            break
        fi
        sleep 5
    done
else
    log "Namespace hello-eksauto-backgroundjobs not found, skipping."
fi

# --- Step 3: Destroy SQS (Terraform) ---
log "Step 3: Destroying SQS queue and IAM role..."
cd "$PROJECT_ROOT/infra/02-sqs"

if [[ -f "terraform.tfstate" ]]; then
    terraform destroy -auto-approve -input=false
else
    log "SQS not deployed (no terraform.tfstate), skipping."
fi

# --- Step 4: Destroy ECR (Terraform) ---
log "Step 4: Destroying ECR repository..."
cd "$PROJECT_ROOT/infra/01-ecr"

if [[ -f "terraform.tfstate" ]]; then
    # First, delete all images in the repository
    if [[ -n "$AWS_REGION" ]]; then
        log "Deleting images from ECR repository..."
        REPO_NAME="hello-eksauto-backgroundjobs-app"
        IMAGES=$(aws ecr list-images --repository-name "$REPO_NAME" --query 'imageIds[*]' --output json 2>/dev/null || echo '[]')
        if [[ "$IMAGES" != "[]" ]]; then
            aws ecr batch-delete-image \
                --repository-name "$REPO_NAME" \
                --image-ids "$IMAGES" \
                --region "$AWS_REGION" 2>/dev/null || true
        fi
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
