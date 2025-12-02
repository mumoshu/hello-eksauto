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
log "Step 1: Deploying ECR repository..."
cd "$PROJECT_ROOT/infra/01-ecr"
terraform init -input=false
terraform apply -auto-approve -input=false

# --- Step 2: Build and push Docker image ---
log "Step 2: Building and pushing Docker image..."
cd "$SCRIPT_DIR"
chmod +x build.sh
./build.sh

# Reload variables (now ECR_REPO_URL should be set)
eval "$("$SCRIPT_DIR/set-vars.sh")"

# --- Step 3: Configure kubectl ---
log "Step 3: Configuring kubectl..."
aws eks update-kubeconfig --name "$EKS_CLUSTER_NAME" --region "$AWS_REGION"

# --- Step 4: Deploy Kubernetes resources ---
log "Step 4: Deploying Kubernetes manifests..."
cd "$PROJECT_ROOT/infra/02-app"

# Set default TASK_INPUT if not provided
export TASK_INPUT="${TASK_INPUT:-{}}"

log "Applying namespace..."
envsubst < namespace.yaml | kubectl apply -f -

log "Applying service account..."
envsubst < serviceaccount.yaml | kubectl apply -f -

log "Note: Job manifest is a template. Use run-e2e.sh or create jobs manually."

log ""
log "========================================="
log "Deployment complete!"
log "========================================="
log ""
log "ECR Repository: $ECR_REPO_URL"
log "EKS Cluster: $EKS_CLUSTER_NAME"
log "Namespace: hello-eksauto-oneoff"
log ""
log "To run a job manually:"
log "  export IMAGE_URI='$IMAGE_URI'"
log "  export TASK_INPUT='{\"message\": \"Hello!\"}'"
log "  envsubst < $PROJECT_ROOT/infra/02-app/job.yaml | kubectl apply -f -"
log ""
log "To run the E2E test:"
log "  ./scripts/run-e2e.sh"
log ""
