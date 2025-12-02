#!/bin/bash
set -e
set -o pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(realpath "$SCRIPT_DIR/..")
INFRA_DIR="$PROJECT_ROOT/infra"

log() { echo "[APPLY] $1"; }
error() { echo "[APPLY] ERROR: $1" >&2; exit 1; }

# Load variables
eval "$("$SCRIPT_DIR/set-vars.sh")"

[[ -z "$AWS_ACCOUNT_ID" ]] && error "AWS_ACCOUNT_ID not set"

# --- Step 1: Deploy ECR ---
log "Step 1: Deploying ECR repositories..."
cd "$INFRA_DIR/01-ecr"
terraform init -upgrade
terraform apply -auto-approve

# --- Step 2: Build and push images ---
log "Step 2: Building and pushing container images..."
"$SCRIPT_DIR/build.sh"

# --- Step 3: Deploy ALB + Cognito ---
log "Step 3: Deploying ALB and Cognito..."
cd "$INFRA_DIR/02-alb"
terraform init -upgrade
terraform apply -auto-approve

# Reload variables (to get ALB outputs)
eval "$("$SCRIPT_DIR/set-vars.sh")"

# --- Step 4: Deploy Kubernetes resources ---
log "Step 4: Deploying Kubernetes resources..."

# Update kubeconfig to ensure we have the correct cluster endpoint
log "Updating kubeconfig for cluster $CLUSTER_NAME..."
aws eks update-kubeconfig --name "$CLUSTER_NAME" --region "$AWS_REGION" >/dev/null

cd "$INFRA_DIR/03-app"
terraform init -upgrade
terraform apply -auto-approve \
    -var="api_image_uri=$API_IMAGE_URI" \
    -var="target_group_arn=$TARGET_GROUP_ARN" \
    -var="alb_security_group_id=$ALB_SG_ID"

# --- Step 5: Wait for deployment ---
log "Step 5: Waiting for deployment to be ready..."
kubectl rollout status deployment/hello-eksauto-webapi-api -n "$NAMESPACE" --timeout=120s

# Reload variables for final output
eval "$("$SCRIPT_DIR/set-vars.sh")"

log ""
log "========================================="
log "Deployment complete!"
log "========================================="
log ""
log "ALB URL: $ALB_URL"
log "Cognito Token URL: $COGNITO_TOKEN_URL"
log ""
log "Test endpoints:"
log "  Health (no auth):  curl -k '$ALB_URL/health'"
log "  Echo (JWT):        curl -k -H 'Authorization: Bearer <token>' '$ALB_URL/api/echo'"
log "  Whoami (JWT):      curl -k -H 'Authorization: Bearer <token>' '$ALB_URL/api/whoami'"
