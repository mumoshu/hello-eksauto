# Hello EKS Auto Mode Use Cases Collection

This collection demonstrates different subsystems of a typical production system, all running on AWS EKS Auto Mode.

A typical production system consists of multiple layers: external-facing services that handle user and API traffic, internal services that encapsulate business logic, asynchronous workers that process messages and scheduled tasks, and utility tasks for operations like database migrations. Each use case in this collection maps to one of these architectural roles.

## System Architecture

```
                              ┌──────────────────────────────────────────────────────────────────┐
                              │                        TYPICAL SYSTEM                            │
                              └──────────────────────────────────────────────────────────────────┘

    ┌─────────────────────────────────────────────────────────────────────────────────────────────────┐
    │                                    EXTERNAL ACCESS LAYER                                         │
    │                                                                                                  │
    │    ┌─────────────────────────┐                        ┌─────────────────────────┐               │
    │    │       webapp            │                        │        webapi           │               │
    │    │  ┌─────────────────┐    │                        │  ┌─────────────────┐    │               │
    │    │  │  Browser/User   │    │                        │  │   API Client    │    │               │
    │    │  └────────┬────────┘    │                        │  │   (M2M/CLI)     │    │               │
    │    │           │             │                        │  └────────┬────────┘    │               │
    │    │           ▼             │                        │           │             │               │
    │    │  ┌─────────────────┐    │                        │           ▼             │               │
    │    │  │  ALB Ingress    │    │                        │  ┌─────────────────┐    │               │
    │    │  │ authenticate-   │    │                        │  │  ALB Ingress    │    │               │
    │    │  │    cognito      │    │                        │  │ jwt-validation  │    │               │
    │    │  │ (session cookie)│    │                        │  │ (Bearer token)  │    │               │
    │    │  └────────┬────────┘    │                        │  └────────┬────────┘    │               │
    │    │           │             │                        │           │             │               │
    │    │           ▼             │                        │           ▼             │               │
    │    │  ┌─────────────────┐    │                        │  ┌─────────────────┐    │               │
    │    │  │   Deployment    │    │                        │  │   Deployment    │    │               │
    │    │  │   (Web App)     │    │                        │  │   (API Server)  │    │               │
    │    │  └─────────────────┘    │                        │  └─────────────────┘    │               │
    │    └─────────────────────────┘                        └─────────────────────────┘               │
    │              │                                                    │                              │
    └──────────────┼────────────────────────────────────────────────────┼──────────────────────────────┘
                   │                                                    │
                   └────────────────────────┬───────────────────────────┘
                                            │
                                            ▼
    ┌─────────────────────────────────────────────────────────────────────────────────────────────────┐
    │                                    INTERNAL SERVICE LAYER                                        │
    │                                                                                                  │
    │                              ┌─────────────────────────┐                                         │
    │                              │        backend          │                                         │
    │                              │  ┌─────────────────┐    │                                         │
    │                              │  │   Kubernetes    │    │                                         │
    │                              │  │   Service DNS   │    │                                         │
    │                              │  └────────┬────────┘    │                                         │
    │                              │           │             │                                         │
    │                              │           ▼             │                                         │
    │                              │  ┌─────────────────┐    │                                         │
    │                              │  │   ClusterIP     │    │                                         │
    │                              │  │    Service      │    │                                         │
    │                              │  └────────┬────────┘    │                                         │
    │                              │           │             │                                         │
    │                              │     ┌─────┴─────┐       │                                         │
    │                              │     ▼           ▼       │                                         │
    │                              │ ┌───────┐  ┌───────┐    │                                         │
    │                              │ │Backend│  │Backend│    │                                         │
    │                              │ │  #1   │  │  #2   │    │                                         │
    │                              │ └───────┘  └───────┘    │                                         │
    │                              └─────────────────────────┘                                         │
    │                                                                                                  │
    └──────────────────────────────────────────────────────────────────────────────────────────────────┘
                                            │
                                            │ (internal calls, events, messages)
                                            ▼
    ┌─────────────────────────────────────────────────────────────────────────────────────────────────┐
    │                                    ASYNC PROCESSING LAYER                                        │
    │                                                                                                  │
    │   ┌─────────────────────────┐   ┌─────────────────────────┐   ┌─────────────────────────┐       │
    │   │     backgroundjobs      │   │     scheduledjobs       │   │       batchjobs         │       │
    │   │                         │   │                         │   │                         │       │
    │   │  ┌─────────────────┐    │   │  ┌─────────────────┐    │   │  ┌─────────────────┐    │       │
    │   │  │      SQS        │    │   │  │    CronJob      │    │   │  │     Kueue       │    │       │
    │   │  │ (with DLQ)      │    │   │  │   (Schedule)    │    │   │  │   Job Queue     │    │       │
    │   │  └────────┬────────┘    │   │  └────────┬────────┘    │   │  └────────┬────────┘    │       │
    │   │           │             │   │           │             │   │           │             │       │
    │   │           ▼             │   │           ▼             │   │           ▼             │       │
    │   │  ┌─────────────────┐    │   │  ┌─────────────────┐    │   │  ┌─────────────────┐    │       │
    │   │  │   Deployment    │    │   │  │   Kubernetes    │    │   │  │   Kubernetes    │    │       │
    │   │  │ (Long-running   │    │   │  │      Job        │    │   │  │      Jobs       │    │       │
    │   │  │  SQS poller)    │    │   │  └────────┬────────┘    │   │  └────────┬────────┘    │       │
    │   │  └─────────────────┘    │   │           │             │   │           │             │       │
    │   │                         │   │           ▼             │   │           ▼             │       │
    │   │                         │   │  ┌─────────────────┐    │   │  ┌─────────────────┐    │       │
    │   │                         │   │  │  Runs on        │    │   │  │  Parallel Jobs  │    │       │
    │   │                         │   │  │  schedule       │    │   │  │  (with quotas)  │    │       │
    │   │                         │   │  └─────────────────┘    │   │  └─────────────────┘    │       │
    │   └─────────────────────────┘   └─────────────────────────┘   └─────────────────────────┘       │
    │                                                                                                  │
    └──────────────────────────────────────────────────────────────────────────────────────────────────┘

    ┌─────────────────────────────────────────────────────────────────────────────────────────────────┐
    │                                    UTILITY / AD-HOC LAYER                                        │
    │                                                                                                  │
    │                              ┌─────────────────────────┐                                         │
    │                              │         oneoff          │                                         │
    │                              │                         │                                         │
    │                              │  ┌─────────────────┐    │                                         │
    │                              │  │  Kubernetes     │    │                                         │
    │                              │  │  Job            │    │                                         │
    │                              │  │  (single run,   │    │                                         │
    │                              │  │   exits when    │    │                                         │
    │                              │  │   done)         │    │                                         │
    │                              │  └─────────────────┘    │                                         │
    │                              │                         │                                         │
    │                              │  Use: DB migrations,    │                                         │
    │                              │  data imports, etc.     │                                         │
    │                              └─────────────────────────┘                                         │
    │                                                                                                  │
    └──────────────────────────────────────────────────────────────────────────────────────────────────┘
```

## Project Structure

Each use-case-specific project `usecases/$name/` is composed of:

- `apps/` contains the source code for the applications deployed to Kubernetes, in mostly Go, more languages coming
- `scripts/` shell scripts that serve as entrypoints to various tasks including running end-to-end tests
- `infra/01-ecr/` contains Terraform for ECR repository
- `infra/02-app/` contains Kubernetes manifests for the application
- `tests/` contains the source code for various automated tests against the deployed apps and infra

## Use Cases

Please refer to each use-case directory for more details:

- `oneoff/`: One-off tasks using Kubernetes Jobs
- `webapp/`: Web services behind ALB Ingress + Cognito User Pool
- `webapi/`: API-only Web services behind ALB Ingress JWT auth
- `backend/`: Internal-only backend services using Kubernetes Service DNS
- `backgroundjobs/`: Background jobs using SQS with Deployment
- `scheduledjobs/`: Scheduled jobs using CronJob
- `batchjobs/`: Batch jobs using Kueue

## Implementation Guide

For detailed implementation patterns including directory structure, Terraform templates, script patterns, and naming conventions, see [IMPLEMENTATION.md](IMPLEMENTATION.md)
