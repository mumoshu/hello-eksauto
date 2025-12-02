#!/bin/bash
set -e
set -o pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(realpath "$SCRIPT_DIR/..")
TEST_DIR="$PROJECT_ROOT/tests/svctest"
NAMESPACE="hello-eksauto-backend"

log() { echo "[E2E] $1"; }
error() { echo "[E2E] ERROR: $1" >&2; exit 1; }

# Parse arguments
CLEANUP=true
for arg in "$@"; do
    case $arg in
        --no-cleanup)
            CLEANUP=false
            shift
            ;;
    esac
done

# Load variables
eval "$("$SCRIPT_DIR/set-vars.sh")"

# --- Step 1: Deploy infrastructure ---
log "Step 1: Deploying infrastructure..."
"$SCRIPT_DIR/apply.sh"

# Reload variables (to get ECR URLs)
eval "$("$SCRIPT_DIR/set-vars.sh")"

# --- Step 2: Build and run test ---
log "Step 2: Building test runner..."
cd "$TEST_DIR"
go mod tidy || log "Warning: go mod tidy had issues, continuing anyway"
go build -o svctest .

log "Step 3: Running E2E test..."
./svctest \
    --namespace "$NAMESPACE" \
    --image-uri "$TESTRUNNER_IMAGE_URI" \
    --timeout 5m

TEST_EXIT_CODE=$?

# --- Step 4: Cleanup (optional) ---
if [[ "$CLEANUP" == "true" ]]; then
    log "Step 4: Cleaning up..."
    "$SCRIPT_DIR/destroy.sh"
else
    log "Step 4: Skipping cleanup (--no-cleanup specified)"
fi

if [[ $TEST_EXIT_CODE -eq 0 ]]; then
    log ""
    log "========================================="
    log "E2E TEST PASSED!"
    log "========================================="
else
    log ""
    log "========================================="
    log "E2E TEST FAILED!"
    log "========================================="
    exit $TEST_EXIT_CODE
fi
