#!/bin/bash
set -e
set -o pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(realpath "$SCRIPT_DIR/..")
SHARED_INFRA_DIR=$(realpath "$PROJECT_ROOT/../../infra/terraform")

log() { echo "[APPLY] $1"; }
error() { echo "[APPLY] ERROR: $1" >&2; exit 1; }

# --- Sanity Checks ---
log "Running sanity checks..."
command -v docker &> /dev/null || error "docker not found"
command -v terraform &> /dev/null || error "terraform not found"
command -v kubectl &> /dev/null || error "kubectl not found"
command -v envsubst &> /dev/null || error "envsubst not found (install gettext)"
command -v aws &> /dev/null || error "aws not found"

# Check shared infrastructure
log "Checking shared infrastructure..."
if [[ ! -f "$SHARED_INFRA_DIR/terraform.tfstate" ]]; then
    error "Shared infrastructure not deployed. Please run: cd $SHARED_INFRA_DIR && terraform apply"
fi

# Load variables
eval "$("$SCRIPT_DIR/set-vars.sh")"

if [[ -z "$EKS_CLUSTER_NAME" ]]; then
    error "EKS_CLUSTER_NAME not found. Ensure shared infrastructure is deployed."
fi

log "Using EKS cluster: $EKS_CLUSTER_NAME"

# --- Step 1: Deploy ECR (Terraform) ---
log "Step 1: Deploying ECR repositories..."
cd "$PROJECT_ROOT/infra/01-ecr"
terraform init -input=false
terraform apply -auto-approve -input=false

# --- Step 2: Build and push Docker images ---
log "Step 2: Building and pushing Docker images..."
cd "$SCRIPT_DIR"
chmod +x build.sh
./build.sh

# Reload variables (now ECR URLs are available)
eval "$("$SCRIPT_DIR/set-vars.sh")"

# --- Step 3: Configure kubectl ---
log "Step 3: Configuring kubectl..."
aws eks update-kubeconfig --name "$EKS_CLUSTER_NAME" --region "$AWS_REGION"

# --- Step 4: Deploy Kubernetes resources ---
log "Step 4: Deploying Kubernetes manifests..."
cd "$PROJECT_ROOT/infra/02-app"

log "Applying namespace..."
envsubst < namespace.yaml | kubectl apply -f -

log "Applying service account..."
envsubst < serviceaccount.yaml | kubectl apply -f -

log "Applying backend service..."
envsubst < backend-service.yaml | kubectl apply -f -

log "Applying backend deployment..."
envsubst < backend-deployment.yaml | kubectl apply -f -

log "Applying frontend service..."
envsubst < frontend-service.yaml | kubectl apply -f -

log "Applying frontend deployment..."
envsubst < frontend-deployment.yaml | kubectl apply -f -

# --- Step 5: Wait for deployments to be ready ---
log "Step 5: Waiting for deployments to be ready..."
kubectl rollout status deployment/hello-eksauto-backend-backend -n hello-eksauto-backend --timeout=300s
kubectl rollout status deployment/hello-eksauto-backend-frontend -n hello-eksauto-backend --timeout=300s

log ""
log "========================================="
log "Deployment complete!"
log "========================================="
log ""
log "Backend ECR:  $BACKEND_ECR_URL"
log "Frontend ECR: $FRONTEND_ECR_URL"
log "EKS Cluster:  $EKS_CLUSTER_NAME"
log "Namespace:    hello-eksauto-backend"
log ""
log "Backend Service (internal only):"
log "  DNS: hello-eksauto-backend-svc:8080"
log ""
log "Frontend Service (NodePort for testing):"
log "  kubectl get nodes -o wide (get node IP)"
log "  curl http://<node-ip>:30080/health"
log "  curl http://<node-ip>:30080/api/test?requests=20"
log ""
log "To view deployments:"
log "  kubectl get deployments -n hello-eksauto-backend"
log ""
log "To view services:"
log "  kubectl get services -n hello-eksauto-backend"
log ""
log "To run the E2E test:"
log "  ./scripts/run-e2e.sh"
log ""
