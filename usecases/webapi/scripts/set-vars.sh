#!/bin/bash
# Set environment variables for the webapi use case
# Usage: eval "$(./scripts/set-vars.sh)"

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(realpath "$SCRIPT_DIR/..")
INFRA_DIR="$PROJECT_ROOT/infra"

# AWS Configuration
AWS_REGION="ap-northeast-1"
CLUSTER_NAME="hello-eksauto-cluster"
PROJECT_NAME="hello-eksauto-webapi"
NAMESPACE="hello-eksauto-webapi"

# Get AWS account ID
AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text 2>/dev/null)
if [[ -z "$AWS_ACCOUNT_ID" ]]; then
    echo "export AWS_ACCOUNT_ID=''" >&2
    echo "Warning: Could not get AWS account ID" >&2
else
    echo "export AWS_ACCOUNT_ID='$AWS_ACCOUNT_ID'"
fi

# ECR URLs
ECR_REGISTRY="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
API_IMAGE_URI="${ECR_REGISTRY}/${PROJECT_NAME}-api:latest"
TESTRUNNER_IMAGE_URI="${ECR_REGISTRY}/${PROJECT_NAME}-testrunner:latest"

echo "export AWS_REGION='$AWS_REGION'"
echo "export CLUSTER_NAME='$CLUSTER_NAME'"
echo "export PROJECT_NAME='$PROJECT_NAME'"
echo "export NAMESPACE='$NAMESPACE'"
echo "export ECR_REGISTRY='$ECR_REGISTRY'"
echo "export API_IMAGE_URI='$API_IMAGE_URI'"
echo "export TESTRUNNER_IMAGE_URI='$TESTRUNNER_IMAGE_URI'"
echo "export PROJECT_ROOT='$PROJECT_ROOT'"
echo "export INFRA_DIR='$INFRA_DIR'"

# Try to get outputs from 02-alb terraform
ALB_DIR="$INFRA_DIR/02-alb"
if [[ -d "$ALB_DIR" ]] && [[ -f "$ALB_DIR/terraform.tfstate" ]]; then
    ALB_URL=$(cd "$ALB_DIR" && terraform output -raw alb_url 2>/dev/null || echo "")
    TARGET_GROUP_ARN=$(cd "$ALB_DIR" && terraform output -raw target_group_arn 2>/dev/null || echo "")
    ALB_SG_ID=$(cd "$ALB_DIR" && terraform output -raw security_group_id 2>/dev/null || echo "")
    COGNITO_TOKEN_URL=$(cd "$ALB_DIR" && terraform output -raw cognito_token_url 2>/dev/null || echo "")
    COGNITO_CLIENT_ID=$(cd "$ALB_DIR" && terraform output -raw cognito_client_id 2>/dev/null || echo "")
    COGNITO_CLIENT_SECRET=$(cd "$ALB_DIR" && terraform output -raw cognito_client_secret 2>/dev/null || echo "")
    COGNITO_SCOPE=$(cd "$ALB_DIR" && terraform output -raw cognito_scope 2>/dev/null || echo "")

    [[ -n "$ALB_URL" ]] && echo "export ALB_URL='$ALB_URL'"
    [[ -n "$TARGET_GROUP_ARN" ]] && echo "export TARGET_GROUP_ARN='$TARGET_GROUP_ARN'"
    [[ -n "$ALB_SG_ID" ]] && echo "export ALB_SG_ID='$ALB_SG_ID'"
    [[ -n "$COGNITO_TOKEN_URL" ]] && echo "export COGNITO_TOKEN_URL='$COGNITO_TOKEN_URL'"
    [[ -n "$COGNITO_CLIENT_ID" ]] && echo "export COGNITO_CLIENT_ID='$COGNITO_CLIENT_ID'"
    [[ -n "$COGNITO_CLIENT_SECRET" ]] && echo "export COGNITO_CLIENT_SECRET='$COGNITO_CLIENT_SECRET'"
    [[ -n "$COGNITO_SCOPE" ]] && echo "export COGNITO_SCOPE='$COGNITO_SCOPE'"
fi
