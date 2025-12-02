# One-off Tasks on EKS Auto Mode - Kubernetes Jobs

This use case demonstrates running one-off tasks using Kubernetes Jobs on EKS Auto Mode.

## Overview

One-off tasks are single-run jobs that execute once and exit. Common uses include:
- Database migrations
- Data imports/exports
- Maintenance scripts
- Ad-hoc processing tasks

## Architecture

```
                    ┌─────────────────────────┐
                    │      kubectl/API        │
                    │     (or automation)     │
                    └───────────┬─────────────┘
                                │
                                ▼
                    ┌─────────────────────────┐
                    │    Kubernetes Job       │
                    │                         │
                    │  ┌─────────────────┐    │
                    │  │      Pod        │    │
                    │  │                 │    │
                    │  │  ┌───────────┐  │    │
                    │  │  │ Container │  │    │
                    │  │  │  (task)   │  │    │
                    │  │  └───────────┘  │    │
                    │  │                 │    │
                    │  └─────────────────┘    │
                    │                         │
                    │  - Runs once            │
                    │  - Exits on completion  │
                    │  - Logs to stdout       │
                    └─────────────────────────┘
```

## Directory Structure

```
oneoff/
├── apps/
│   └── task/
│       ├── main.go         # Task application
│       ├── go.mod
│       ├── Dockerfile
│       └── .gitignore
├── infra/
│   ├── 01-ecr/             # ECR repository (Terraform)
│   │   └── main.tf
│   └── 02-app/             # Kubernetes manifests
│       ├── namespace.yaml
│       ├── serviceaccount.yaml
│       └── job.yaml
├── scripts/
│   ├── build.sh            # Build & push image
│   ├── apply.sh            # Deploy all
│   ├── destroy.sh          # Tear down
│   ├── set-vars.sh         # Environment setup
│   └── run-e2e.sh          # E2E test
├── tests/
│   └── jobrun/             # Test runner
│       ├── main.go
│       └── go.mod
└── README.md
```

## Prerequisites

- Shared infrastructure deployed (see [../../infra/README.md](../../infra/README.md))
- AWS CLI configured with appropriate credentials
- kubectl configured for the EKS cluster

## Quick Start

```bash
# Set AWS config (adjust profile name as needed for your environment)
export AWS_CONFIG_FILE=$(realpath ../../.aws.config)
export AWS_PROFILE=dev-admin  # Change this to your AWS profile name

# Run E2E test (deploys, tests, cleans up)
./scripts/run-e2e.sh

# Or deploy without cleanup for manual testing
./scripts/run-e2e.sh --no-cleanup
```

## Manual Deployment

```bash
# Deploy infrastructure
./scripts/apply.sh

# Run a job manually
export IMAGE_URI=$(cd infra/01-ecr && terraform output -raw repository_url):latest
export TASK_INPUT='{"message": "Hello!", "data": {"key": "value"}}'
envsubst < infra/02-app/job.yaml | kubectl apply -f -

# Watch job status
kubectl get jobs -n hello-eksauto-oneoff -w

# View pod logs
kubectl logs -n hello-eksauto-oneoff -l job-name=hello-eksauto-oneoff-task

# Clean up
./scripts/destroy.sh
```

## Implementation

### Application Pattern

The task application:
1. Reads input from `TASK_INPUT` environment variable (JSON string)
2. Processes the input
3. Outputs result to stdout (captured in pod logs)
4. Exits with code 0 on success, non-zero on failure

```go
// Get task input from environment variable
inputJsonString := os.Getenv("TASK_INPUT")

// Parse and process...

// Output result
fmt.Println(string(outputBytes))
```

### Kubernetes Job Pattern

```yaml
apiVersion: batch/v1
kind: Job
metadata:
  name: hello-eksauto-oneoff-task
  namespace: hello-eksauto-oneoff
spec:
  backoffLimit: 0              # Don't retry on failure
  ttlSecondsAfterFinished: 3600  # Clean up after 1 hour
  template:
    spec:
      restartPolicy: Never
      containers:
        - name: task
          image: ${IMAGE_URI}
          env:
            - name: TASK_INPUT
              value: '${TASK_INPUT}'
```

## Extending This Pattern

### Adding AWS Access

If your task needs AWS API access, add EKS Pod Identity:

1. Create an IAM role with required permissions
2. Create a Pod Identity Association linking the ServiceAccount to the IAM role
3. The pod will automatically receive AWS credentials

### Parameterizing Jobs

For different job configurations, use environment variable substitution:

```bash
export JOB_NAME="migration-$(date +%s)"
export TASK_INPUT='{"migration_version": "v2"}'
envsubst < job.yaml | kubectl apply -f -
```

### Monitoring Jobs

```bash
# List all jobs
kubectl get jobs -n hello-eksauto-oneoff

# Describe a specific job
kubectl describe job <job-name> -n hello-eksauto-oneoff

# Get pod logs
kubectl logs -n hello-eksauto-oneoff -l job-name=<job-name>
```
