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

# Reload variables (now ECR_REPO_URL is available)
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

log "Applying CronJob..."
envsubst < cronjob.yaml | kubectl apply -f -

log ""
log "========================================="
log "Deployment complete!"
log "========================================="
log ""
log "ECR Repository: $ECR_REPO_URL"
log "EKS Cluster: $EKS_CLUSTER_NAME"
log "Namespace: hello-eksauto-scheduledjobs"
log "Schedule: $CRON_SCHEDULE"
log ""
log "To view CronJob status:"
log "  kubectl get cronjob -n hello-eksauto-scheduledjobs"
log ""
log "To view recent jobs:"
log "  kubectl get jobs -n hello-eksauto-scheduledjobs"
log ""
log "To manually trigger a job:"
log "  kubectl create job --from=cronjob/hello-eksauto-scheduledjobs test-run -n hello-eksauto-scheduledjobs"
log ""
log "To run the E2E test:"
log "  ./scripts/run-e2e.sh"
log ""
