#!/bin/bash
# Set environment variables for the webapp use case
# Usage: eval "$(./scripts/set-vars.sh)"

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(realpath "$SCRIPT_DIR/..")
INFRA_DIR="$PROJECT_ROOT/infra"

# AWS Configuration
AWS_REGION="ap-northeast-1"
CLUSTER_NAME="hello-eksauto-cluster"
PROJECT_NAME="hello-eksauto-webapp"
NAMESPACE="hello-eksauto-webapp"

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
WEBAPP_IMAGE_URI="${ECR_REGISTRY}/${PROJECT_NAME}-webapp:latest"
TESTRUNNER_IMAGE_URI="${ECR_REGISTRY}/${PROJECT_NAME}-testrunner:latest"

echo "export AWS_REGION='$AWS_REGION'"
echo "export CLUSTER_NAME='$CLUSTER_NAME'"
echo "export PROJECT_NAME='$PROJECT_NAME'"
echo "export NAMESPACE='$NAMESPACE'"
echo "export ECR_REGISTRY='$ECR_REGISTRY'"
echo "export WEBAPP_IMAGE_URI='$WEBAPP_IMAGE_URI'"
echo "export TESTRUNNER_IMAGE_URI='$TESTRUNNER_IMAGE_URI'"
echo "export PROJECT_ROOT='$PROJECT_ROOT'"
echo "export INFRA_DIR='$INFRA_DIR'"

# Try to get outputs from 02-alb terraform
ALB_DIR="$INFRA_DIR/02-alb"
if [[ -d "$ALB_DIR" ]] && [[ -f "$ALB_DIR/terraform.tfstate" ]]; then
    ALB_URL=$(cd "$ALB_DIR" && terraform output -raw alb_url 2>/dev/null || echo "")
    TARGET_GROUP_ARN=$(cd "$ALB_DIR" && terraform output -raw target_group_arn 2>/dev/null || echo "")
    ALB_SG_ID=$(cd "$ALB_DIR" && terraform output -raw security_group_id 2>/dev/null || echo "")
    COGNITO_DOMAIN=$(cd "$ALB_DIR" && terraform output -raw cognito_domain 2>/dev/null || echo "")
    COGNITO_CLIENT_ID=$(cd "$ALB_DIR" && terraform output -raw cognito_client_id 2>/dev/null || echo "")
    COGNITO_CLIENT_SECRET=$(cd "$ALB_DIR" && terraform output -raw cognito_client_secret 2>/dev/null || echo "")
    TEST_USER_EMAIL=$(cd "$ALB_DIR" && terraform output -raw test_user_email 2>/dev/null || echo "")
    TEST_USER_PASSWORD=$(cd "$ALB_DIR" && terraform output -raw test_user_password 2>/dev/null || echo "")

    [[ -n "$ALB_URL" ]] && echo "export ALB_URL='$ALB_URL'"
    [[ -n "$TARGET_GROUP_ARN" ]] && echo "export TARGET_GROUP_ARN='$TARGET_GROUP_ARN'"
    [[ -n "$ALB_SG_ID" ]] && echo "export ALB_SG_ID='$ALB_SG_ID'"
    [[ -n "$COGNITO_DOMAIN" ]] && echo "export COGNITO_DOMAIN='$COGNITO_DOMAIN'"
    [[ -n "$COGNITO_CLIENT_ID" ]] && echo "export COGNITO_CLIENT_ID='$COGNITO_CLIENT_ID'"
    [[ -n "$COGNITO_CLIENT_SECRET" ]] && echo "export COGNITO_CLIENT_SECRET='$COGNITO_CLIENT_SECRET'"
    [[ -n "$TEST_USER_EMAIL" ]] && echo "export TEST_USER_EMAIL='$TEST_USER_EMAIL'"
    [[ -n "$TEST_USER_PASSWORD" ]] && echo "export TEST_USER_PASSWORD='$TEST_USER_PASSWORD'"
fi
