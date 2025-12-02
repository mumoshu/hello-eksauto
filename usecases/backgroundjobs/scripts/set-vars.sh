#!/bin/bash
# Outputs environment variable exports for use with eval
# Usage: eval $(./scripts/set-vars.sh)

set -e

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(realpath "$SCRIPT_DIR/..")
SHARED_INFRA_DIR=$(realpath "$PROJECT_ROOT/../../infra/terraform")

# Check required environment variables
if [[ -z "$AWS_REGION" ]]; then
    AWS_REGION="ap-northeast-1"
fi

# Try to get AWS account ID if not set
if [[ -z "$AWS_ACCOUNT_ID" ]]; then
    AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text 2>/dev/null || echo "")
fi

if [[ -z "$AWS_ACCOUNT_ID" ]]; then
    echo "export AWS_ACCOUNT_ID=''" >&2
    echo "# ERROR: AWS_ACCOUNT_ID not set and could not be determined" >&2
    exit 1
fi

# Get EKS cluster name from shared infra if available
EKS_CLUSTER_NAME=""
VPC_ID=""
if [[ -f "$SHARED_INFRA_DIR/terraform.tfstate" ]]; then
    EKS_CLUSTER_NAME=$(cd "$SHARED_INFRA_DIR" && terraform output -raw eks_cluster_name 2>/dev/null || echo "")
    VPC_ID=$(cd "$SHARED_INFRA_DIR" && terraform output -raw vpc_id 2>/dev/null || echo "")
fi

# Get ECR repository URL if deployed
ECR_REPO_URL=""
if [[ -f "$PROJECT_ROOT/infra/01-ecr/terraform.tfstate" ]]; then
    ECR_REPO_URL=$(cd "$PROJECT_ROOT/infra/01-ecr" && terraform output -raw repository_url 2>/dev/null || echo "")
fi

# Get SQS queue URL and Pod Role ARN if deployed
SQS_QUEUE_URL=""
POD_ROLE_ARN=""
if [[ -f "$PROJECT_ROOT/infra/02-sqs/terraform.tfstate" ]]; then
    SQS_QUEUE_URL=$(cd "$PROJECT_ROOT/infra/02-sqs" && terraform output -raw queue_url 2>/dev/null || echo "")
    POD_ROLE_ARN=$(cd "$PROJECT_ROOT/infra/02-sqs" && terraform output -raw pod_role_arn 2>/dev/null || echo "")
fi

# Output exports
echo "export AWS_ACCOUNT_ID='$AWS_ACCOUNT_ID'"
echo "export AWS_REGION='$AWS_REGION'"

if [[ -n "$EKS_CLUSTER_NAME" ]]; then
    echo "export EKS_CLUSTER_NAME='$EKS_CLUSTER_NAME'"
fi

if [[ -n "$VPC_ID" ]]; then
    echo "export VPC_ID='$VPC_ID'"
fi

if [[ -n "$ECR_REPO_URL" ]]; then
    echo "export ECR_REPO_URL='$ECR_REPO_URL'"
    echo "export IMAGE_URI='${ECR_REPO_URL}:latest'"
fi

if [[ -n "$SQS_QUEUE_URL" ]]; then
    echo "export SQS_QUEUE_URL='$SQS_QUEUE_URL'"
fi

if [[ -n "$POD_ROLE_ARN" ]]; then
    echo "export POD_ROLE_ARN='$POD_ROLE_ARN'"
fi
