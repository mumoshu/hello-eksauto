#!/bin/bash
set -e
set -o pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(realpath "$SCRIPT_DIR/..")
INFRA_DIR="$PROJECT_ROOT/infra"

log() { echo "[DESTROY] $1"; }
error() { echo "[DESTROY] ERROR: $1" >&2; exit 1; }

# Load variables
eval "$("$SCRIPT_DIR/set-vars.sh")"

# --- Step 1: Destroy Kubernetes resources ---
log "Step 1: Destroying Kubernetes resources..."
cd "$INFRA_DIR/03-app"
if [[ -f "terraform.tfstate" ]]; then
    terraform destroy -auto-approve \
        -var="webapp_image_uri=${WEBAPP_IMAGE_URI:-dummy}" \
        -var="target_group_arn=${TARGET_GROUP_ARN:-dummy}" \
        -var="alb_security_group_id=${ALB_SG_ID:-sg-dummy}" || true
fi

# --- Step 2: Destroy ALB + Cognito ---
log "Step 2: Destroying ALB and Cognito..."
cd "$INFRA_DIR/02-alb"
if [[ -f "terraform.tfstate" ]]; then
    terraform destroy -auto-approve || true
fi

# --- Step 3: Destroy ECR ---
log "Step 3: Destroying ECR repositories..."
cd "$INFRA_DIR/01-ecr"
if [[ -f "terraform.tfstate" ]]; then
    terraform destroy -auto-approve || true
fi

log ""
log "========================================="
log "Destroy complete!"
log "========================================="
