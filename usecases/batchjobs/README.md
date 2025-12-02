# Batch Jobs on EKS Auto Mode - Kueue-Managed Batch Processing

## Overview

This usecase demonstrates Kubernetes batch job processing with **Kueue** - a Kubernetes-native job queueing system that provides quota management, fair sharing, and resource-aware job scheduling on EKS Auto Mode.

## What is Kueue?

[Kueue](https://kueue.sigs.k8s.io/) is a Kubernetes-native job queueing system that manages quota and fair sharing across namespaces/teams, holds jobs in suspended state until resources are available, and provides visibility into job queue status.

| Concept | Description |
|---------|-------------|
| **Job** | Standard Kubernetes batch resource that creates Pods and tracks completions |
| **Workload** | Kueue's internal representation of a queued Job for quota tracking |
| **LocalQueue** | Namespace-scoped queue that Jobs submit to |
| **ClusterQueue** | Cluster-scoped resource pool with quota limits (CPU, memory) |
| **ResourceFlavor** | Describes node characteristics (e.g., on-demand vs spot) |

## Architecture

```
                     ┌─────────────────────────────┐
                     │      ClusterQueue           │
                     │  hello-eksauto-cluster-queue│
                     │  (cpu: 4, memory: 8Gi)      │
                     └──────────────┬──────────────┘
                                    │
                     ┌──────────────▼──────────────┐
                     │        LocalQueue           │
                     │  hello-eksauto-batch-queue  │
                     │  (namespace scoped)         │
                     └──────────────┬──────────────┘
                                    │
           ┌────────────────────────┼────────────────────────┐
           │                        │                        │
    ┌──────▼──────┐          ┌──────▼──────┐          ┌──────▼──────┐
    │    Job 1    │          │    Job 2    │          │    Job 3    │
    │ (admitted)  │          │ (pending)   │          │ (pending)   │
    └──────┬──────┘          └─────────────┘          └─────────────┘
           │
  ┌────────┼────────┐
  │        │        │
┌─▼──┐ ┌───▼┐ ┌────▼┐
│Pod │ │Pod │ │Pod  │
│ 0  │ │ 1  │ │ 2   │
└────┘ └────┘ └─────┘
```

Job 1 is admitted and running with 3 pods (`parallelism: 3, completions: 3, completionMode: Indexed`). Each pod receives `JOB_COMPLETION_INDEX` 0, 1, or 2. Jobs 2 and 3 are pending in the queue, waiting for quota to become available when Job 1 completes.

## Key Differences: batchjobs vs oneoff

Use **batchjobs** when you need quota management, fair sharing across teams, or want to queue many jobs without overwhelming the cluster. Use [**oneoff**](../oneoff/) for simple, immediate job execution without queuing overhead.

| Aspect | batchjobs (this usecase) | oneoff |
|--------|-------------------------|--------|
| **Scheduling** | Kueue manages job admission | Immediate execution |
| **Quota** | ClusterQueue quota limits | No quota management |
| **Queue** | Jobs wait in LocalQueue | Jobs start immediately |
| **Parallelism** | Kueue can manage parallelism | Manual parallelism only |
| **Suspend** | Jobs created suspended | Jobs created active |

## How Kueue Takes Over Job Management

By default, the Kubernetes Job controller watches all Job resources and immediately creates Pods. Kueue uses the `suspend` field to control job execution:

```
1. User creates Job with suspend: true
   |
   +-> K8s Job Controller: "Job is suspended, I won't create Pods"
   +-> Kueue Controller: "New Job with queue label, creating Workload"

2. Kueue creates Workload, checks quota in ClusterQueue
   |
   +-> Workload status: Pending -> Admitted
   +-> Kueue: "Quota available! Patching Job to unsuspend"

3. Kueue patches Job: suspend: false
   |
   +-> K8s Job Controller: "Job unsuspended! Creating Pods now"

4. Normal K8s Job execution proceeds
   |
   +-> Pods created -> Running -> Completed
   +-> Job status: succeeded: N
```

### Why This Works

1. **When `suspend: true`**: Kubernetes Job controller does NOT create any Pods
2. **Kueue's Role**: Watches Jobs with `kueue.x-k8s.io/queue-name` label, creates Workloads, and controls when jobs start by setting `suspend: false`
3. **After Unsuspension**: Standard Kubernetes Job controller handles pod creation and tracking

This is **cooperative behavior**, not webhook interception:
- Jobs are created in suspended state (user's responsibility)
- Kueue controls WHEN jobs start by managing the `suspend` field
- K8s Job controller handles HOW jobs run once unsuspended

### Job vs Workload Relationship

A Kubernetes `Job` is the standard resource for running batch workloads - it manages Pod creation and tracks completions. A Kueue `Workload` is an internal representation that Kueue uses for queue management and quota tracking. Kueue automatically creates a `Workload` CR for each `Job` it manages - you create the Job, Kueue creates and manages the Workload.

| Purpose | Resource | Field/Status |
|---------|----------|--------------|
| **Queue admission** | Workload | `.status.conditions[type=Admitted]` |
| **Pod execution** | Job | `.status.active`, `.status.succeeded`, `.status.failed` |
| **Job completion** | Job | `.status.conditions[type=Complete]` |
| **Eviction/Requeue** | Workload | `.status.requeueState` |
| **Quota usage** | Workload | `.status.admission.podSetAssignments[].resourceUsage` |

## Directory Structure

```
usecases/batchjobs/
├── apps/
│   └── batch/
│       ├── main.go       # Batch processing app (uses JOB_COMPLETION_INDEX)
│       ├── go.mod
│       └── Dockerfile
├── infra/
│   ├── 01-ecr/
│   │   └── main.tf       # ECR repository
│   ├── 02-kueue/
│   │   ├── main.tf       # Kueue + ClusterQueue + LocalQueue
│   │   ├── install-kueue.sh
│   │   ├── uninstall-kueue.sh
│   │   └── tools/
│   │       └── manifest-converter/  # Go tool for YAML conversion
│   └── 03-app/
│       ├── namespace.yaml
│       ├── serviceaccount.yaml
│       └── job.yaml      # Kueue-managed Job template
├── scripts/
│   ├── set-vars.sh
│   ├── build.sh
│   ├── apply.sh
│   ├── destroy.sh
│   └── run-e2e.sh
├── tests/
│   └── batchtest/
│       ├── main.go       # Test runner (tracks Job + Workload)
│       └── go.mod
└── README.md
```

## Prerequisites

- Shared infrastructure deployed (see [../../infra/README.md](../../infra/README.md))
- kubectl configured
- Docker
- Go 1.23+
- Terraform
- AWS CLI
- jq

## Quick Start

Run the E2E test (deploys infrastructure, runs test, and cleans up):

```bash
./scripts/run-e2e.sh
```

To keep infrastructure after test:

```bash
./scripts/run-e2e.sh --no-cleanup
```

## Manual Deployment

1. **Deploy infrastructure:**
   ```bash
   ./scripts/apply.sh
   ```

2. **Create a batch job manually:**
   ```bash
   export IMAGE_URI='<your-ecr-repo-url>:latest'
   export JOB_ID="test-$(date +%s)"
   export BATCH_INPUT='{"job_id": "test-1", "task_num": 1}'
   export PARALLELISM=2
   export COMPLETIONS=4
   envsubst < infra/03-app/job.yaml | kubectl apply -f -
   ```

3. **Watch job progress:**
   ```bash
   # Watch Workload admission
   kubectl get workloads -n hello-eksauto-batchjobs -w

   # Watch Job progress
   kubectl get jobs -n hello-eksauto-batchjobs -w

   # Watch Pods
   kubectl get pods -n hello-eksauto-batchjobs -w
   ```

4. **Cleanup:**
   ```bash
   ./scripts/destroy.sh
   ```

## Pod Indexing for Parallel Jobs

When `completionMode: Indexed` is set, each pod receives a unique `JOB_COMPLETION_INDEX` environment variable (0, 1, 2, ...). The batch app uses this to determine which partition of work to process. See [Indexed Job for Parallel Processing with Static Work Assignment](https://kubernetes.io/docs/tasks/job/indexed-parallel-processing-static/) for details.

```go
podIndex, _ := strconv.Atoi(os.Getenv("JOB_COMPLETION_INDEX"))
// Pod 0 processes items 0-9
// Pod 1 processes items 10-19
// etc.
```

## Using Kueue with CronJob

Kueue can manage Jobs created by CronJob. When a CronJob creates a Job, Kueue will automatically create a Workload for it if the Job has the `kueue.x-k8s.io/queue-name` label. To use this:

1. Add `suspend: true` to the CronJob's `jobTemplate.spec`
2. Add `kueue.x-k8s.io/queue-name: <queue-name>` label to `jobTemplate.metadata.labels`

Kueue will then manage quota and admission for each Job created by the CronJob. See [scheduledjobs](../scheduledjobs/) for a basic CronJob example without Kueue, or the [Kueue documentation](https://kueue.sigs.k8s.io/docs/tasks/run/run_cronjobs/) for CronJob integration details.

## Troubleshooting

See [TROUBLESHOOTING.md](TROUBLESHOOTING.md) for common issues and solutions.
