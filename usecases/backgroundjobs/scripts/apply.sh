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

# --- Step 3: Deploy SQS + IAM (Terraform) ---
log "Step 3: Deploying SQS queue and IAM role..."
cd "$PROJECT_ROOT/infra/02-sqs"
terraform init -input=false
terraform apply -auto-approve -input=false

# Reload variables (now SQS_QUEUE_URL and POD_ROLE_ARN should be set)
eval "$("$SCRIPT_DIR/set-vars.sh")"

if [[ -z "$SQS_QUEUE_URL" ]]; then
    error "SQS_QUEUE_URL not found after deploying SQS."
fi

if [[ -z "$POD_ROLE_ARN" ]]; then
    error "POD_ROLE_ARN not found after deploying SQS."
fi

# --- Step 4: Configure kubectl ---
log "Step 4: Configuring kubectl..."
aws eks update-kubeconfig --name "$EKS_CLUSTER_NAME" --region "$AWS_REGION"

# --- Step 5: Deploy Kubernetes namespace and service account ---
log "Step 5: Deploying Kubernetes namespace and service account..."
cd "$PROJECT_ROOT/infra/03-app"

log "Applying namespace..."
envsubst < namespace.yaml | kubectl apply -f -

log "Applying service account..."
envsubst < serviceaccount.yaml | kubectl apply -f -

# --- Step 6: Create EKS Pod Identity association ---
#
# IMPORTANT: The order of operations matters for EKS Pod Identity!
#
# Correct order:
#   1. Create namespace
#   2. Create ServiceAccount
#   3. Create Pod Identity association (links ServiceAccount to IAM role)
#   4. Create Deployment/Pods
#
# Why this order?
#   EKS Pod Identity works by injecting credentials into pods at startup time.
#   The EKS Pod Identity Agent (running on each node) intercepts pod creation
#   requests and checks if there's an association for the pod's ServiceAccount.
#   If found, it injects AWS_CONTAINER_CREDENTIALS_FULL_URI and related env vars
#   into the pod, which the AWS SDK uses to fetch temporary credentials.
#
# What happens if you deploy pods BEFORE creating the association?
#   - Pods start without the credential injection
#   - AWS SDK falls back to the default credential chain (EC2 IMDS, env vars, etc.)
#   - With EKS Auto Mode nodes, IMDS is typically not available, so you get errors like:
#     "failed to refresh cached credentials, no EC2 IMDS role found"
#   - The pods must be restarted (kubectl rollout restart) to pick up credentials
#
log "Step 6: Creating EKS Pod Identity association..."

# Check if association already exists
EXISTING_ASSOCIATION=$(aws eks list-pod-identity-associations \
    --cluster-name "$EKS_CLUSTER_NAME" \
    --namespace hello-eksauto-backgroundjobs \
    --service-account hello-eksauto-backgroundjobs-sa \
    --query 'associations[0].associationId' \
    --output text 2>/dev/null || echo "None")

if [[ "$EXISTING_ASSOCIATION" == "None" ]] || [[ -z "$EXISTING_ASSOCIATION" ]]; then
    log "Creating new Pod Identity association..."
    aws eks create-pod-identity-association \
        --cluster-name "$EKS_CLUSTER_NAME" \
        --namespace hello-eksauto-backgroundjobs \
        --service-account hello-eksauto-backgroundjobs-sa \
        --role-arn "$POD_ROLE_ARN"
else
    log "Pod Identity association already exists: $EXISTING_ASSOCIATION"
fi

# --- Step 7: Deploy the application ---
log "Step 7: Deploying application..."
cd "$PROJECT_ROOT/infra/03-app"

log "Applying deployment..."
envsubst < deployment.yaml | kubectl apply -f -

# --- Step 8: Wait for deployment to be ready ---
log "Step 8: Waiting for deployment to be ready..."
kubectl rollout status deployment/hello-eksauto-backgroundjobs-app \
    -n hello-eksauto-backgroundjobs \
    --timeout=300s

log ""
log "========================================="
log "Deployment complete!"
log "========================================="
log ""
log "ECR Repository: $ECR_REPO_URL"
log "SQS Queue URL: $SQS_QUEUE_URL"
log "EKS Cluster: $EKS_CLUSTER_NAME"
log "Namespace: hello-eksauto-backgroundjobs"
log ""
log "To view worker logs:"
log "  kubectl logs -f deployment/hello-eksauto-backgroundjobs-app -n hello-eksauto-backgroundjobs"
log ""
log "To run the E2E test:"
log "  ./scripts/run-e2e.sh"
log ""
