# Webapp on EKS Auto Mode - Browser-based Authentication

This usecase demonstrates browser-based web application authentication using ALB `authenticate-cognito` action with Amazon Cognito User Pool on EKS Auto Mode.

## Architecture

```
                                    ┌──────────────────────────────┐
                                    │  Amazon Cognito User Pool    │
                                    │  - authorization_code flow   │
                                    │  - Hosted UI for login       │
                                    │  - Test user via Terraform   │
                                    └──────────────────────────────┘
                                       ▲                │
                          (2) Redirect │                │ (3) Auth code
                              to login │                ▼
┌─────────┐  (1) /app/*   ┌────────────────────────────────────────────┐
│ Browser │──────────────▶│  Application Load Balancer                 │
│         │◀──────────────│  - HTTPS listener (443) with self-signed   │
└─────────┘  (5) Response │  - authenticate-cognito for /app/*         │
      │                   │  - Session cookies (AWSELBAuthSessionCookie)│
      │                   └────────────────────────────────────────────┘
      │                                    │
      │ (2,3) Browser                      │ (4) Forward with OIDC headers
      │       handles                      │     (TargetGroupBinding)
      │       redirects                    ▼
      │                   ┌────────────────────────────────────────────┐
      │                   │  EKS Auto Mode                             │
      │                   │  ┌──────────────────────────────────────┐  │
      └──────────────────▶│  │  Webapp Pod                          │  │
                          │  │  - HTTP server on :8080              │  │
                          │  │  - /health (no auth)                 │  │
                          │  │  - /app/profile (receives headers):  │  │
                          │  │    • X-Amzn-Oidc-Identity            │  │
                          │  │    • X-Amzn-Oidc-Data (JWT)          │  │
                          │  │    • X-Amzn-Oidc-Accesstoken         │  │
                          │  └──────────────────────────────────────┘  │
                          └────────────────────────────────────────────┘

Flow:
(1) Browser requests /app/profile → ALB checks session cookie
(2) No session → ALB returns 302 redirect to Cognito Hosted UI
(3) User logs in → Cognito redirects back to ALB with auth code
(4) ALB exchanges code for tokens, sets session cookie, forwards to pod
(5) Pod receives request with OIDC headers, returns user profile
```

## Key Differences from Webapi

| Feature | Webapp (this) | Webapi |
|---------|---------------|--------|
| Auth Action | `authenticate-cognito` | `jwt-validation` |
| OAuth Flow | `authorization_code` | `client_credentials` |
| Target | Human users (browser) | Machine-to-machine |
| Session | Cookies | Bearer tokens |
| Login | Cognito Hosted UI | Token endpoint |

See [the webapi example](../webapi/) for more information.

## Directory Structure

```
webapp/
├── apps/
│   └── webapp/           # Go HTTP server
│       ├── main.go       # Handles /health and /app/profile
│       ├── go.mod
│       └── Dockerfile
├── infra/
│   ├── 01-ecr/           # ECR repositories
│   │   └── main.tf
│   ├── 02-alb/           # ALB + Cognito + TLS
│   │   └── main.tf
│   └── 03-app/           # K8s resources (Deployment, Service, TGB)
│       └── main.tf
├── scripts/
│   ├── set-vars.sh       # Environment variables
│   ├── build.sh          # Build and push images
│   ├── apply.sh          # Deploy infrastructure
│   ├── destroy.sh        # Tear down infrastructure
│   └── run-e2e.sh        # Run E2E test
├── tests/
│   └── webtest/          # HTTP-based test runner
│       ├── main.go
│       ├── go.mod
│       └── Dockerfile
└── README.md
```

## Prerequisites

- Shared infrastructure deployed (see [../../infra/README.md](../../infra/README.md))
- AWS CLI configured with appropriate credentials
- Docker installed for building images
- Go 1.23+ installed for test runner

## Quick Start

### Run E2E Test

```bash
cd usecases/webapp
./scripts/run-e2e.sh
```

This will:
1. Deploy ECR repositories
2. Build and push container images
3. Deploy ALB with Cognito authentication
4. Deploy K8s resources with TargetGroupBinding
5. Run E2E tests (HTTP-based, no browser needed)
6. Clean up all resources

### Deploy Only (No Cleanup)

```bash
./scripts/run-e2e.sh --no-cleanup
```

## Manual Deployment

```bash
# Deploy
./scripts/apply.sh

# Access the webapp (open in browser)
# You will be redirected to Cognito login page
curl -k https://<ALB_DNS>/app/profile

# Use test credentials:
# Email: testuser@example.com
# Password: TestPassword123

# Cleanup
./scripts/destroy.sh
```

## Authentication Flow

This is the authentication flow from the user's perspective. The E2E test below programmatically simulates this entire flow without a browser.

1. User opens `/app/profile` in browser
2. ALB `authenticate-cognito` action checks for session cookie
3. If no valid session, redirects to Cognito Hosted UI
4. User logs in with email/password
5. Cognito redirects back to ALB callback (`/oauth2/idpresponse`)
6. ALB sets `AWSELBAuthSessionCookie` and redirects to original URL
7. Request reaches webapp with OIDC headers:
   - `X-Amzn-Oidc-Identity`: User's subject (sub claim)
   - `X-Amzn-Oidc-Data`: JWT with user claims
   - `X-Amzn-Oidc-Accesstoken`: OAuth2 access token

## E2E Test Implementation

The test runner (`tests/webtest`) performs HTTP-based testing without a browser:

1. **Health check**: Verifies `/health` is accessible without auth
2. **Redirect test**: Verifies `/app/profile` returns 302 to Cognito
3. **Login flow**: Programmatically:
   - Follows redirect chain to Cognito login page
   - Extracts CSRF token from HTML
   - Submits login form with test credentials
   - Follows redirects back to ALB callback
   - Verifies session cookie is set
4. **Authenticated access**: Verifies `/app/profile` returns user data

## Troubleshooting

See [TROUBLESHOOTING.md](TROUBLESHOOTING.md) for common issues and solutions.
