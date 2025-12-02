#!/bin/bash
# Generate environment variables for backend use case scripts
# Usage: eval "$("$SCRIPT_DIR/set-vars.sh")"

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(realpath "$SCRIPT_DIR/..")
SHARED_INFRA_DIR=$(realpath "$PROJECT_ROOT/../../infra/terraform")

# AWS configuration
echo "export AWS_REGION='ap-northeast-1'"

# Get AWS account ID
AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text 2>/dev/null)
echo "export AWS_ACCOUNT_ID='$AWS_ACCOUNT_ID'"

# Get shared infrastructure outputs
if [[ -f "$SHARED_INFRA_DIR/terraform.tfstate" ]]; then
    EKS_CLUSTER_NAME=$(cd "$SHARED_INFRA_DIR" && terraform output -raw eks_cluster_name 2>/dev/null)
    VPC_ID=$(cd "$SHARED_INFRA_DIR" && terraform output -raw vpc_id 2>/dev/null)
fi
echo "export EKS_CLUSTER_NAME='$EKS_CLUSTER_NAME'"
echo "export VPC_ID='$VPC_ID'"

# Get ECR repository URLs
if [[ -f "$PROJECT_ROOT/infra/01-ecr/terraform.tfstate" ]]; then
    BACKEND_ECR_URL=$(cd "$PROJECT_ROOT/infra/01-ecr" && terraform output -raw backend_repository_url 2>/dev/null)
    FRONTEND_ECR_URL=$(cd "$PROJECT_ROOT/infra/01-ecr" && terraform output -raw frontend_repository_url 2>/dev/null)
    TESTRUNNER_ECR_URL=$(cd "$PROJECT_ROOT/infra/01-ecr" && terraform output -raw testrunner_repository_url 2>/dev/null)
fi
echo "export BACKEND_ECR_URL='$BACKEND_ECR_URL'"
echo "export FRONTEND_ECR_URL='$FRONTEND_ECR_URL'"
echo "export TESTRUNNER_ECR_URL='$TESTRUNNER_ECR_URL'"

# Set image URIs (with latest tag)
if [[ -n "$BACKEND_ECR_URL" ]]; then
    echo "export BACKEND_IMAGE_URI='${BACKEND_ECR_URL}:latest'"
fi
if [[ -n "$FRONTEND_ECR_URL" ]]; then
    echo "export FRONTEND_IMAGE_URI='${FRONTEND_ECR_URL}:latest'"
fi
if [[ -n "$TESTRUNNER_ECR_URL" ]]; then
    echo "export TESTRUNNER_IMAGE_URI='${TESTRUNNER_ECR_URL}:latest'"
fi
