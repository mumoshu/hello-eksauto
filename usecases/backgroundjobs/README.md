# Background Jobs on EKS Auto Mode - SQS Queue Processing

This use case demonstrates long-running background job processing using a Kubernetes Deployment that continuously polls an SQS queue, processes messages, and uses a Dead Letter Queue (DLQ) for failed messages.

## Architecture

```
┌─────────────────┐     ┌─────────────────┐     ┌─────────────────┐
│   SQS Queue     │────▶│  Worker Pod     │────▶│     Logs        │
│  (with DLQ)     │     │  (Deployment)   │     │   (stdout)      │
└─────────────────┘     └─────────────────┘     └─────────────────┘
                              │
                              │ EKS Pod Identity
                              ▼
                       ┌─────────────────┐
                       │   IAM Role      │
                       │ (SQS access)    │
                       └─────────────────┘
```

## Features

- **Long polling**: 20-second wait reduces API calls and cost
- **Graceful shutdown**: Worker handles SIGTERM for clean pod termination
- **Dead Letter Queue**: Messages that fail 3 times move to DLQ
- **EKS Pod Identity**: Secure IAM access without managing credentials
- **Visibility timeout**: 5 minutes allows for message processing

## Directory Structure

```
backgroundjobs/
├── apps/
│   └── worker/              # Go application
│       ├── main.go          # SQS polling worker
│       ├── go.mod
│       ├── go.sum
│       └── Dockerfile
├── infra/
│   ├── 01-ecr/              # Terraform: ECR repository
│   ├── 02-sqs/              # Terraform: SQS queue + DLQ + IAM role
│   └── 03-app/              # Kubernetes manifests
│       ├── namespace.yaml
│       ├── serviceaccount.yaml
│       └── deployment.yaml
├── scripts/
│   ├── set-vars.sh          # Environment variable exports
│   ├── build.sh             # Build & push Docker image
│   ├── apply.sh             # Deploy all infrastructure
│   ├── destroy.sh           # Tear down infrastructure
│   └── run-e2e.sh           # End-to-end test
└── tests/
    └── sqstest/             # Test runner
        ├── main.go
        └── go.mod
```

## Prerequisites

- Shared infrastructure deployed (see [infra/README.md](../../infra/README.md))
- AWS CLI configured with appropriate credentials
- kubectl configured to access the EKS cluster
- Docker for building container images

## Quick Start

### Run End-to-End Test

```bash
# Run test with automatic cleanup
./scripts/run-e2e.sh

# Run test without cleanup (for debugging)
./scripts/run-e2e.sh --no-cleanup
```

### Deploy Everything

```bash
# Set AWS credentials
export AWS_CONFIG_FILE=$(pwd)/../../.aws.config
export AWS_PROFILE=your-profile-name

# Deploy all infrastructure
./scripts/apply.sh
```

### Cleanup

```bash
./scripts/destroy.sh
```

## Manual Deployment

### Sending Test Messages

You can send messages to the queue using the AWS CLI:

```bash
# Get queue URL
eval $(./scripts/set-vars.sh)

# Send a test message
aws sqs send-message \
  --queue-url "$SQS_QUEUE_URL" \
  --message-body '{"job_id": "test-123", "action": "test", "payload": {"message": "Hello!"}}'
```

### Viewing Logs

```bash
# Follow worker logs
kubectl logs -f deployment/hello-eksauto-backgroundjobs-app \
  -n hello-eksauto-backgroundjobs

# View recent logs
kubectl logs deployment/hello-eksauto-backgroundjobs-app \
  -n hello-eksauto-backgroundjobs --tail=100
```

## Implementation

### Message Format

The worker expects JSON messages in the following format:

```json
{
  "job_id": "unique-job-identifier",
  "action": "test",
  "payload": {
    "key": "value"
  }
}
```

#### Supported Actions

- `test`: Simple test action that logs and completes immediately
- `process`: Simulates processing work with a 500ms delay
- Other actions are logged and treated as successful

### Worker Application

The worker ([apps/worker/main.go](apps/worker/main.go)):
1. Initializes AWS SDK with default credentials (from Pod Identity)
2. Gets `SQS_QUEUE_URL` from environment variable
3. Sets up graceful shutdown handler for SIGINT/SIGTERM
4. Main loop: long-poll SQS, process messages, delete on success

### EKS Pod Identity

Instead of IRSA, this use case uses EKS Pod Identity for simpler IAM integration:
- IAM role has trust policy for `pods.eks.amazonaws.com`
- Pod Identity association links ServiceAccount to IAM role
- AWS SDK automatically picks up credentials

### Infrastructure

| Resource | Purpose |
|----------|---------|
| ECR Repository | Stores worker Docker images |
| SQS Queue | Job queue with long polling |
| SQS DLQ | Captures failed messages (max 3 retries) |
| IAM Role | SQS access for worker pods |
| Deployment | Long-running worker pod(s) |

## Troubleshooting

See [TROUBLESHOOTING.md](TROUBLESHOOTING.md) for common issues and solutions.
