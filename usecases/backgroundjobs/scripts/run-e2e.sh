#!/bin/bash
set -e
set -o pipefail

# End-to-end test script for the Background Jobs worker
# Usage:
#   ./scripts/run-e2e.sh              # Runs all steps including cleanup
#   ./scripts/run-e2e.sh --no-cleanup # Runs all steps EXCEPT cleanup

# --- Configuration & Flags ---
PERFORM_CLEANUP=true
if [[ "$1" == "--no-cleanup" ]]; then
    PERFORM_CLEANUP=false
    echo "INFO: Cleanup step will be skipped."
fi

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(realpath "$SCRIPT_DIR/..")
SHARED_INFRA_DIR=$(realpath "$PROJECT_ROOT/../../infra/terraform")
TEST_RUNNER_DIR="$PROJECT_ROOT/tests/sqstest"

# --- Helper Functions ---
log() {
    echo "[E2E] INFO: $1"
}

error() {
    echo "[E2E] ERROR: $1" >&2
    exit 1
}

check_command() {
    if ! command -v "$1" &> /dev/null; then
        error "Command '$1' not found. Please install it and ensure it's in your PATH."
    fi
}

# --- Sanity Checks ---
log "Running sanity checks..."
check_command docker
check_command go
check_command terraform
check_command kubectl
check_command aws
check_command envsubst

# --- Step 0: Check Shared Infrastructure ---
log "Step 0: Checking shared infrastructure..."
if [[ ! -f "$SHARED_INFRA_DIR/terraform.tfstate" ]]; then
    error "Shared infrastructure not deployed. Please run: cd $SHARED_INFRA_DIR && terraform apply"
fi

log "Fetching shared infrastructure outputs..."
cd "$SHARED_INFRA_DIR"
EKS_CLUSTER_NAME=$(terraform output -raw eks_cluster_name)
if [[ -z "$EKS_CLUSTER_NAME" ]]; then
    error "Failed to fetch eks_cluster_name from shared infrastructure."
fi
log "EKS Cluster: $EKS_CLUSTER_NAME"

# Configure kubectl
log "Configuring kubectl..."
AWS_REGION="${AWS_REGION:-ap-northeast-1}"
aws eks update-kubeconfig --name "$EKS_CLUSTER_NAME" --region "$AWS_REGION"

# --- Step 1: Deploy Infrastructure using apply.sh ---
log "Step 1: Deploying infrastructure using apply.sh..."
cd "$SCRIPT_DIR"
chmod +x apply.sh
./apply.sh || error "apply.sh failed."

# --- Step 2: Run test ---
log "Step 2: Running test..."

# Load variables
eval "$("$SCRIPT_DIR/set-vars.sh")"

if [[ -z "$SQS_QUEUE_URL" ]]; then
    error "SQS_QUEUE_URL not set. Ensure SQS infrastructure is deployed."
fi

cd "$TEST_RUNNER_DIR"
log "Building test-runner Go application..."
go mod tidy || log "Warning: go mod tidy had issues, continuing anyway"
go build -o test-runner . || error "Failed to build test-runner."

log "Executing test-runner..."
./test-runner \
    --queue-url="$SQS_QUEUE_URL" \
    --namespace="hello-eksauto-backgroundjobs" \
    --deployment="hello-eksauto-backgroundjobs-app" \
    || error "Test runner failed."

log "Test completed successfully!"

# --- Step 3: Cleanup using destroy.sh ---
if [[ "$PERFORM_CLEANUP" == true ]]; then
    log "Step 3: Cleaning up infrastructure using destroy.sh..."
    cd "$SCRIPT_DIR"
    chmod +x destroy.sh
    ./destroy.sh || error "destroy.sh failed."
    log "Infrastructure cleaned up successfully."
    log "Note: Shared infrastructure (infra/terraform) was NOT destroyed."
else
    log "Step 3: Skipping cleanup as requested."
fi

log "E2E script completed successfully!"
exit 0
