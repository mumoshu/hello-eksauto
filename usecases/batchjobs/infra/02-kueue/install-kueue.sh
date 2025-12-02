#!/bin/bash
set -e

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

log() { echo "[KUEUE] $1"; }
error() { echo "[KUEUE] ERROR: $1" >&2; exit 1; }

# Check if Kueue is already installed
if kubectl get deployment kueue-controller-manager -n kueue-system &>/dev/null; then
    log "Kueue is already installed. Skipping installation."
    exit 0
fi

# Fetch latest Kueue version from GitHub API
log "Fetching latest Kueue version..."
LATEST_VERSION=$(curl -s https://api.github.com/repos/kubernetes-sigs/kueue/releases/latest | jq -r .tag_name)
if [[ -z "$LATEST_VERSION" || "$LATEST_VERSION" == "null" ]]; then
    error "Failed to fetch latest Kueue version"
fi
log "Installing Kueue ${LATEST_VERSION}"

# Download manifests
MANIFEST_URL="https://github.com/kubernetes-sigs/kueue/releases/download/${LATEST_VERSION}/manifests.yaml"
log "Downloading manifests from ${MANIFEST_URL}..."
curl -sL "$MANIFEST_URL" -o /tmp/kueue-manifests.yaml

if [[ ! -s /tmp/kueue-manifests.yaml ]]; then
    error "Failed to download Kueue manifests"
fi

# Build and run the Go manifest converter
log "Building manifest converter..."
cd "$SCRIPT_DIR/tools/manifest-converter"
go mod tidy
go build -o /tmp/manifest-converter .

log "Converting manifests (Role -> ClusterRole, RoleBinding -> ClusterRoleBinding)..."
/tmp/manifest-converter /tmp/kueue-manifests.yaml /tmp/kueue-manifests-converted.yaml

# Apply manifests with server-side apply
log "Applying Kueue manifests..."
kubectl apply --server-side -f /tmp/kueue-manifests-converted.yaml

# Wait for Kueue controller to be ready
log "Waiting for Kueue controller to be ready..."
kubectl wait deploy/kueue-controller-manager -n kueue-system --for=condition=available --timeout=5m

log "Kueue ${LATEST_VERSION} installed successfully!"
