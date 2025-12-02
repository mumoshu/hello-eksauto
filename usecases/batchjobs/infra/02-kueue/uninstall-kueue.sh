#!/bin/bash
set -e

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

log() { echo "[KUEUE] $1"; }

# Check if Kueue is installed
if ! kubectl get deployment kueue-controller-manager -n kueue-system &>/dev/null; then
    log "Kueue is not installed. Skipping uninstallation."
    exit 0
fi

# Get the installed version (or use latest)
log "Fetching latest Kueue version..."
LATEST_VERSION=$(curl -s https://api.github.com/repos/kubernetes-sigs/kueue/releases/latest | jq -r .tag_name)
if [[ -z "$LATEST_VERSION" || "$LATEST_VERSION" == "null" ]]; then
    log "Warning: Failed to fetch latest Kueue version, skipping uninstall"
    exit 0
fi

MANIFEST_URL="https://github.com/kubernetes-sigs/kueue/releases/download/${LATEST_VERSION}/manifests.yaml"

# Download and convert
log "Downloading manifests..."
curl -sL "$MANIFEST_URL" -o /tmp/kueue-manifests.yaml

if [[ ! -s /tmp/kueue-manifests.yaml ]]; then
    log "Warning: Failed to download Kueue manifests, skipping uninstall"
    exit 0
fi

log "Building manifest converter..."
cd "$SCRIPT_DIR/tools/manifest-converter"
go mod tidy 2>/dev/null || true
go build -o /tmp/manifest-converter . 2>/dev/null || {
    log "Warning: Failed to build manifest converter, skipping uninstall"
    exit 0
}

log "Converting manifests..."
/tmp/manifest-converter /tmp/kueue-manifests.yaml /tmp/kueue-manifests-converted.yaml

# Delete Kueue resources
log "Deleting Kueue resources..."
kubectl delete -f /tmp/kueue-manifests-converted.yaml --ignore-not-found --wait=false

# Wait for namespace deletion
log "Waiting for kueue-system namespace deletion..."
for i in {1..12}; do
    if ! kubectl get namespace kueue-system &>/dev/null; then
        log "Kueue uninstalled successfully!"
        exit 0
    fi
    sleep 5
done

log "Kueue uninstallation initiated (namespace may still be terminating)."
