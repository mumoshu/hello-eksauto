# WebAPI on EKS Auto Mode - External API with JWT Authentication

This use case demonstrates an external API service protected by JWT authentication using AWS ALB's native `jwt-validation` action (November 2025 feature).

## Architecture

```
                                     ┌─────────────────────────────────────────────────────┐
                                     │                  Amazon Cognito                      │
                                     │                                                      │
                                     │  ┌──────────────┐    ┌──────────────────────────┐  │
                                     │  │  User Pool   │    │  Resource Server         │  │
                                     │  │              │    │  identifier: api.local   │  │
                                     │  │  OAuth2      │◄───│  scope: /read            │  │
                                     │  │  token       │    │                          │  │
                                     │  │  endpoint    │    │                          │  │
                                     │  └──────────────┘    └──────────────────────────┘  │
                                     │         ▲                                           │
                                     └─────────┼───────────────────────────────────────────┘
                                               │
            ┌──────────────────────────────────┼──────────────────────────────────────────┐
            │                                  │                                           │
            │  1. client_credentials           │                                           │
            │     grant flow                   │                                           │
            │                                  │                                           │
┌───────────┴───────────┐                      │                                           │
│                       │                      │                                           │
│  Test Client          │    2. Access Token   │                                           │
│  (apitest)            │◄─────────────────────┘                                           │
│                       │                                                                  │
└───────────┬───────────┘                                                                  │
            │                                                                              │
            │  3. API Request                                                              │
            │     + Bearer Token                                                           │
            ▼                                                                              │
┌───────────────────────────────────────────────────────────────────────────────────────┐ │
│                            Application Load Balancer                                   │ │
│                                                                                        │ │
│  ┌────────────────────────────────────────────────────────────────────────────────┐  │ │
│  │  HTTPS Listener (443) + Self-Signed Certificate                                │  │ │
│  │                                                                                 │  │ │
│  │  Rules:                                                                         │  │ │
│  │  ┌─────────────────────────────────────────────────────────────────────────┐   │  │ │
│  │  │  /health   →  forward (no auth)                                         │   │  │ │
│  │  └─────────────────────────────────────────────────────────────────────────┘   │  │ │
│  │  ┌─────────────────────────────────────────────────────────────────────────┐   │  │ │
│  │  │  /api/*    →  jwt-validation (JWKS from Cognito)  →  forward            │   │  │ │
│  │  └─────────────────────────────────────────────────────────────────────────┘   │  │ │
│  └────────────────────────────────────────────────────────────────────────────────┘  │ │
│                                                                                        │ │
└────────────────────────────────────────────────────────────────────────────────────────┘ │
            │                                                                              │
            │  4. Validated Request                                                        │
            │     (only if JWT valid)                                                      │
            ▼                                                                              │
┌───────────────────────────────────────────────────────────────────────────────────────┐ │
│                                EKS Auto Mode Cluster                                   │ │
│                                                                                        │ │
│  ┌──────────────────────────────────────────────────────────────────────────────────┐ │ │
│  │  Namespace: hello-eksauto-webapi                                                  │ │ │
│  │                                                                                   │ │ │
│  │  ┌────────────────────────────────────────────────────────────────────────────┐  │ │ │
│  │  │  TargetGroupBinding ─────────► Service (ClusterIP)                        │  │ │ │
│  │  │  (watches Service to discover Pod IPs, registers them as ALB targets)     │  │ │ │
│  │  └────────────────────────────────────────────────────────────────────────────┘  │ │ │
│  │                                     │                                             │ │ │
│  │                    ALB sends traffic directly to Pod IPs (not via Service)        │ │ │
│  │                    ┌────────────────┴────────────────┐                            │ │ │
│  │                    ▼                                 ▼                            │ │ │
│  │  ┌──────────────────────────┐      ┌──────────────────────────┐                  │ │ │
│  │  │  API Pod (replica 1)     │      │  API Pod (replica 2)     │                  │ │ │
│  │  │  - /health               │      │  - /health               │                  │ │ │
│  │  │  - /api/echo             │      │  - /api/echo             │                  │ │ │
│  │  │  - /api/whoami           │      │  - /api/whoami           │                  │ │ │
│  │  └──────────────────────────┘      └──────────────────────────┘                  │ │ │
│  │                                                                                   │ │ │
│  └──────────────────────────────────────────────────────────────────────────────────┘ │ │
│                                                                                        │ │
└────────────────────────────────────────────────────────────────────────────────────────┘ │
```

## Key Features

1. **ALB JWT Validation**: Uses AWS ALB's native `jwt-validation` action (November 2025 feature) to validate JWT tokens at the load balancer level
2. **Cognito OAuth2**: Uses Cognito User Pool with `client_credentials` flow for M2M (machine-to-machine) authentication
3. **Self-Signed TLS**: Uses Terraform tls provider for self-signed certificate (no Route53/ACM validation needed). Test clients must use `InsecureSkipVerify: true`.
4. **TargetGroupBinding**: Connects Terraform-managed ALB to Kubernetes Service via AWS Load Balancer Controller CRD. Security group rules allow ALB to reach pods on port 8080.

## Directory Structure

```
webapi/
├── apps/
│   ├── api/              # HTTP server with /health, /api/echo, /api/whoami
│   │   ├── main.go
│   │   ├── go.mod
│   │   └── Dockerfile
│   └── testrunner/       # In-cluster test runner container
│       ├── main.go
│       ├── go.mod
│       └── Dockerfile
├── infra/
│   ├── 01-ecr/           # ECR repositories
│   │   └── main.tf
│   ├── 02-alb/           # ALB + Cognito + TLS
│   │   └── main.tf
│   └── 03-app/           # Kubernetes resources + TargetGroupBinding
│       └── main.tf
├── scripts/
│   ├── set-vars.sh       # Environment variable setup
│   ├── build.sh          # Build and push container images
│   ├── apply.sh          # Deploy all infrastructure
│   ├── destroy.sh        # Destroy all infrastructure
│   └── run-e2e.sh        # Full E2E test
├── tests/
│   └── apitest/          # Local test runner
│       ├── main.go
│       └── go.mod
└── README.md
```

## Prerequisites

- Shared infrastructure deployed (see [../../infra/README.md](../../infra/README.md))
- AWS CLI configured with appropriate permissions
- Docker for building container images
- Go 1.23+ for building test runner
- kubectl configured for EKS cluster
- Terraform 1.0+

## Quick Start

### Full E2E Test (recommended)

```bash
./scripts/run-e2e.sh
```

This will:
1. Deploy all infrastructure (ECR, ALB, Cognito, Kubernetes resources)
2. Build and push container images
3. Run E2E tests
4. Clean up all resources

### Manual Deployment

```bash
# Deploy infrastructure
./scripts/apply.sh

# Check deployment
kubectl get pods -n hello-eksauto-webapi

# API Endpoints:
#   GET /health     - Health check (no auth), tested without token
#   GET /api/echo   - Echo endpoint (JWT required), tested with/without token
#   GET /api/whoami - Returns request headers (JWT required), tested with token

# Run tests only
cd tests/apitest
eval "$(../../scripts/set-vars.sh)"
go build -o apitest .
./apitest --alb-url "$ALB_URL" --token-url "$COGNITO_TOKEN_URL" \
    --client-id "$COGNITO_CLIENT_ID" --client-secret "$COGNITO_CLIENT_SECRET" \
    --scope "$COGNITO_SCOPE"

# Cleanup
./scripts/destroy.sh
```

## Test Cases

The `apitest` test runner (`tests/apitest/`) performs the E2E test, validating:

1. **Health endpoint (unauthenticated)**: Verifies /health is accessible without authentication
2. **Unauthenticated rejection**: Verifies /api/* endpoints return 401 without token
3. **Token acquisition**: Gets access token from Cognito using client_credentials flow
4. **Authenticated access**: Verifies /api/echo works with valid JWT
5. **Whoami endpoint**: Verifies /api/whoami returns request headers

## Authentication Flow

1. Client requests access token from Cognito token endpoint using `client_credentials` grant
2. Cognito returns JWT access token
3. Client includes token in `Authorization: Bearer <token>` header
4. ALB validates JWT signature against Cognito JWKS endpoint
5. If valid, request is forwarded to API pods
6. If invalid, ALB returns 401 Unauthorized

## Resource Server and Scope Configuration

OAuth2 scopes for M2M authentication require two components:

1. **Resource Server Identifier**: A logical identifier for your API (e.g., `https://api.hello-eksauto-webapi.local`). This doesn't need to be a real domain - `.local` is commonly used for internal/test APIs.
2. **Scope**: Permissions defined on the resource server (e.g., `read`, `write`). The full scope format is `{identifier}/{scope_name}`.

```
Terraform (infra/02-alb/main.tf)
├── aws_cognito_resource_server.api
│   ├── identifier: "https://api.hello-eksauto-webapi.local"
│   └── scope: "read"
│
├── aws_cognito_user_pool_client.api
│   └── allowed_oauth_scopes: ["https://api.hello-eksauto-webapi.local/read"]
│
└── output "cognito_scope"
    └── value: "https://api.hello-eksauto-webapi.local/read"
              │
              ▼
scripts/set-vars.sh
└── COGNITO_SCOPE=$(terraform output -raw cognito_scope)
              │
              ▼
tests/apitest/main.go
└── --scope flag → POST /oauth2/token (scope=https://api.hello-eksauto-webapi.local/read)
              │
              ▼
Cognito validates:
├── Scope exists on resource server? ✓
├── Client authorized for scope? ✓
└── Returns JWT with scope in claims
              │
              ▼
ALB jwt-validation
└── Validates signature only (scope NOT checked by ALB)
```

**What ALB validates**: The `jwt-validation` action only validates the token signature against Cognito's JWKS endpoint. It does NOT check scope claims or other token contents. Once the signature is valid, ALB [forwards the request with token as is](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/listener-verify-jwt.html) to the pod (the original JWT remains in the `Authorization` header).

**Why scopes matter**: Although ALB doesn't check scopes, they serve two purposes:
1. **Cognito-level access control**: Cognito validates that the client is authorized for the requested scope during token issuance. Invalid scope requests fail at token acquisition.
2. **Application-level authorization**: The app can decode the forwarded JWT to read the `scope` claim and make fine-grained authorization decisions (e.g., `read` scope allows GET, `write` scope allows POST/PUT/DELETE).

## Troubleshooting

See [TROUBLESHOOTING.md](TROUBLESHOOTING.md) for common issues and solutions.
