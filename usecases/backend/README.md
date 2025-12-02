# Backend on EKS Auto Mode - Internal Service Communication

This use case demonstrates service-to-service communication using Kubernetes ClusterIP Service and DNS discovery on EKS Auto Mode.

## Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│                    EKS Auto Mode Cluster                        │
│                                                                 │
│  ┌─────────────────┐      ┌─────────────────────────────────┐  │
│  │    Frontend     │      │           Backend               │  │
│  │   (1 replica)   │      │         (2 replicas)            │  │
│  │                 │      │                                 │  │
│  │  ┌───────────┐  │      │  ┌───────────┐  ┌───────────┐  │  │
│  │  │   Pod     │──┼──────┼─▶│   Pod 1   │  │   Pod 2   │  │  │
│  │  │ :8080     │  │ DNS  │  │  :8080    │  │  :8080    │  │  │
│  │  └───────────┘  │      │  └───────────┘  └───────────┘  │  │
│  │       │         │      │       ▲              ▲         │  │
│  │       ▼         │      │       │              │         │  │
│  │  NodePort       │      │  ClusterIP Service              │  │
│  │  :30080         │      │  hello-eksauto-backend-svc      │  │
│  └─────────────────┘      │  (load balances via kube-proxy) │  │
│                           └─────────────────────────────────┘  │
└─────────────────────────────────────────────────────────────────┘
         │
         │ NodePort 30080
         ▼
    E2E Test Runner
```

## Key Differences from Fargate

| Fargate (Service Connect)      | EKS Auto Mode (This)                    |
|--------------------------------|-----------------------------------------|
| Service Connect namespace      | Kubernetes Namespace                    |
| Service Connect DNS            | Kubernetes DNS (CoreDNS)                |
| Service Connect service name   | ClusterIP Service                       |
| Client-side load balancing     | kube-proxy load balancing               |
| Container health checks        | Liveness/Readiness probes               |

## Key Features Demonstrated

1. **Kubernetes DNS Discovery**: Frontend calls backend using DNS name
   ```
   http://hello-eksauto-backend-svc.hello-eksauto-backend.svc.cluster.local:8080
   ```
   (Shortened to `http://hello-eksauto-backend-svc:8080` within same namespace)

2. **ClusterIP Service**: Internal-only access, no external exposure

3. **kube-proxy Load Balancing**: Requests distributed across backend pods

4. **Health Probes**: Liveness and readiness probes for traffic management

## Directory Structure

```
usecases/backend/
├── apps/
│   ├── backend/           # Internal backend service
│   │   ├── main.go
│   │   ├── go.mod
│   │   └── Dockerfile
│   └── frontend/          # Frontend that calls backend
│       ├── main.go
│       ├── go.mod
│       └── Dockerfile
├── infra/
│   ├── 01-ecr/           # ECR repositories
│   │   └── main.tf
│   └── 02-app/           # Kubernetes manifests
│       ├── namespace.yaml
│       ├── serviceaccount.yaml
│       ├── backend-deployment.yaml
│       ├── backend-service.yaml
│       ├── frontend-deployment.yaml
│       └── frontend-service.yaml
├── scripts/
│   ├── set-vars.sh       # Export environment variables
│   ├── build.sh          # Build and push Docker images
│   ├── apply.sh          # Deploy infrastructure
│   ├── destroy.sh        # Cleanup resources
│   └── run-e2e.sh        # Run E2E test
├── tests/
│   └── svctest/          # E2E test runner
│       ├── main.go
│       └── go.mod
└── README.md
```

## Prerequisites

- Shared infrastructure deployed (see [../../infra/README.md](../../infra/README.md))
- AWS CLI configured with appropriate credentials
- kubectl configured for cluster access
- Docker for building images
- Go 1.23+ for test runner

## Quick Start

### Run E2E Test

```bash
# Full test with cleanup
./scripts/run-e2e.sh

# Test without cleanup (for debugging)
./scripts/run-e2e.sh --no-cleanup
```

## Manual Deployment

```bash
# Load environment variables
eval "$(./scripts/set-vars.sh)"

# Deploy ECR and build images
./scripts/apply.sh

# Run test manually
cd tests/svctest
go build -o svctest .
./svctest --namespace hello-eksauto-backend --timeout 5m

# Cleanup
./scripts/destroy.sh
```

### Test Verification

```bash
# Check deployments
kubectl get deployments -n hello-eksauto-backend

# Check services
kubectl get services -n hello-eksauto-backend

# Check pods and their distribution
kubectl get pods -n hello-eksauto-backend -o wide

# Test frontend endpoint directly
NODE_IP=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')
curl "http://${NODE_IP}:30080/api/test?requests=10"
```

## Implementation

### Applications

- **Backend** (`apps/backend/`): Internal HTTP server
  - `/health` - Health check endpoint
  - `/api/echo` - Echo endpoint returning server ID

- **Frontend** (`apps/frontend/`): Service that calls backend via DNS
  - `/health` - Frontend health check
  - `/api/test?requests=N` - Makes N requests to backend, reports distribution

### Infrastructure

- **01-ecr**: Two ECR repositories (backend + frontend images)
- **02-app**: Kubernetes manifests
  - Namespace: `hello-eksauto-backend`
  - ServiceAccount with EKS Pod Identity
  - Backend: Deployment (2 replicas) + ClusterIP Service
  - Frontend: Deployment (1 replica) + NodePort Service

### Environment Variables

Templates in `infra/02-app/` use envsubst for image URIs:

| Variable | Description |
|----------|-------------|
| `BACKEND_IMAGE_URI` | Backend ECR image URI with tag |
| `FRONTEND_IMAGE_URI` | Frontend ECR image URI with tag |

### Test Success Criteria

The E2E test verifies:
1. Both deployments become ready (backend: 2 replicas, frontend: 1 replica)
2. Frontend can reach backend via Kubernetes DNS
3. Requests are distributed to at least 2 unique backend pods
4. At least 10 successful requests complete

## Troubleshooting

See [TROUBLESHOOTING.md](TROUBLESHOOTING.md) for common issues and solutions.
