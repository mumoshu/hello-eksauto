# Scheduled Jobs on EKS Auto Mode - Kubernetes CronJobs

This use case demonstrates scheduled task execution using Kubernetes CronJob on EKS Auto Mode. This is the Kubernetes-native equivalent of Step Functions + EventBridge.

## Architecture

```
┌─────────────────┐     ┌─────────────────┐     ┌─────────────────┐
│  K8s Scheduler  │────▶│   CronJob       │────▶│   Job (Pod)     │
│  (cron trigger) │     │  (template)     │     │   (execution)   │
└─────────────────┘     └─────────────────┘     └─────────────────┘
```

## Features

- **Native scheduling**: Kubernetes handles cron expressions
- **Concurrency control**: Forbid policy prevents overlapping runs
- **Job history**: Keeps recent successful/failed jobs for debugging
- **Clean execution**: Jobs succeed/fail based on exit code
- **No AWS dependencies**: Simpler than Step Functions approach

## Directory Structure

```
scheduledjobs/
├── apps/
│   └── scheduler/             # Go application
│       ├── main.go            # Scheduled task logic
│       ├── go.mod
│       └── Dockerfile
├── infra/
│   ├── 01-ecr/                # Terraform: ECR repository
│   │   └── main.tf
│   └── 02-app/                # Kubernetes manifests
│       ├── namespace.yaml
│       ├── serviceaccount.yaml
│       └── cronjob.yaml
├── scripts/
│   ├── set-vars.sh            # Environment variable exports
│   ├── build.sh               # Build & push Docker image
│   ├── apply.sh               # Deploy all infrastructure
│   ├── destroy.sh             # Tear down infrastructure
│   └── run-e2e.sh             # End-to-end test
└── tests/
    └── crontest/              # Test runner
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

### Manual Job Trigger

To test the CronJob without waiting for the schedule:

```bash
kubectl create job --from=cronjob/hello-eksauto-scheduledjobs manual-run \
  -n hello-eksauto-scheduledjobs
```

### Viewing Logs

```bash
# Get CronJob status
kubectl get cronjob -n hello-eksauto-scheduledjobs

# List recent jobs
kubectl get jobs -n hello-eksauto-scheduledjobs

# View job logs
kubectl logs job/hello-eksauto-scheduledjobs-XXXXX -n hello-eksauto-scheduledjobs
```

## CronJob Configuration

Default schedule runs every 5 minutes. Customize via environment:

```bash
# Set a custom schedule before deploying
export CRON_SCHEDULE="0 * * * *"  # Every hour
./scripts/apply.sh
```

See [Kubernetes CronJob documentation](https://kubernetes.io/docs/concepts/workloads/controllers/cron-jobs/#schedule-syntax) for cron expression syntax.

## Implementation

### Scheduler Application

The scheduler ([apps/scheduler/main.go](apps/scheduler/main.go)):
1. Reads `SCHEDULE_INPUT` environment variable (JSON)
2. Parses task name and payload
3. Simulates work (2 second sleep)
4. Outputs success status as JSON
5. Prints "SUCCESS" marker for test verification

### CronJob Configuration

The CronJob ([infra/02-app/cronjob.yaml](infra/02-app/cronjob.yaml)):
- **schedule**: Configurable via `CRON_SCHEDULE` env var
- **concurrencyPolicy**: `Forbid` prevents overlapping runs
- **successfulJobsHistoryLimit**: 3 (keeps last 3 successful jobs)
- **failedJobsHistoryLimit**: 1 (keeps last failed job)
- **ttlSecondsAfterFinished**: 3600 (cleanup after 1 hour)

### Key Differences from Fargate

| Fargate Approach | EKS Auto Mode Approach |
|------------------|------------------------|
| Step Functions | CronJob |
| EventBridge | Kubernetes Scheduler |
| Task Tokens | Exit Code |
| CloudWatch Logs | Pod Logs (stdout/stderr) |

## Troubleshooting

See [TROUBLESHOOTING.md](TROUBLESHOOTING.md) for common issues and solutions.
