terraform {
  required_version = ">= 1.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }
    tls = {
      source  = "hashicorp/tls"
      version = ">= 4.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "ap-northeast-1"
}

variable "project_name" {
  description = "Project name prefix"
  type        = string
  default     = "hello-eksauto-webapi"
}

variable "cluster_name" {
  description = "EKS cluster name"
  type        = string
  default     = "hello-eksauto-cluster"
}

# Get current AWS account
data "aws_caller_identity" "current" {}

# Get current region
data "aws_region" "current" {}

# Get EKS cluster info for VPC/subnets
data "aws_eks_cluster" "cluster" {
  name = var.cluster_name
}

# Get VPC info from EKS cluster
data "aws_vpc" "cluster" {
  id = data.aws_eks_cluster.cluster.vpc_config[0].vpc_id
}

# Get public subnets (for ALB)
data "aws_subnets" "public" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.cluster.id]
  }
  filter {
    name   = "tag:kubernetes.io/role/elb"
    values = ["1"]
  }
}

# ============================================================================
# Cognito User Pool for JWT Authentication
# ============================================================================

resource "aws_cognito_user_pool" "api" {
  name = "${var.project_name}-pool"

  # Password policy
  password_policy {
    minimum_length    = 8
    require_lowercase = true
    require_numbers   = true
    require_symbols   = false
    require_uppercase = true
  }

  # Auto-verified attributes
  auto_verified_attributes = ["email"]

  tags = {
    Name    = "${var.project_name}-pool"
    Project = var.project_name
  }
}

# Domain for token endpoint
resource "aws_cognito_user_pool_domain" "api" {
  domain       = "${var.project_name}-${data.aws_caller_identity.current.account_id}"
  user_pool_id = aws_cognito_user_pool.api.id
}

# Resource server for custom scopes
resource "aws_cognito_resource_server" "api" {
  identifier   = "https://api.${var.project_name}.local"
  name         = "${var.project_name}-resource-server"
  user_pool_id = aws_cognito_user_pool.api.id

  scope {
    scope_name        = "read"
    scope_description = "Read access to API"
  }

  scope {
    scope_name        = "write"
    scope_description = "Write access to API"
  }
}

# App client for machine-to-machine authentication
resource "aws_cognito_user_pool_client" "api" {
  name         = "${var.project_name}-client"
  user_pool_id = aws_cognito_user_pool.api.id

  generate_secret = true

  # OAuth2 settings for client_credentials flow
  allowed_oauth_flows                  = ["client_credentials"]
  allowed_oauth_flows_user_pool_client = true
  allowed_oauth_scopes                 = ["${aws_cognito_resource_server.api.identifier}/read"]
  supported_identity_providers         = ["COGNITO"]

  # Token validity
  access_token_validity  = 1 # 1 hour
  id_token_validity      = 1 # 1 hour
  refresh_token_validity = 30 # 30 days

  token_validity_units {
    access_token  = "hours"
    id_token      = "hours"
    refresh_token = "days"
  }

  # Prevent user existence errors
  prevent_user_existence_errors = "ENABLED"
}

# ============================================================================
# Self-signed TLS Certificate
# ============================================================================

# Generate private key
resource "tls_private_key" "alb" {
  algorithm = "RSA"
  rsa_bits  = 2048
}

# Generate self-signed certificate
resource "tls_self_signed_cert" "alb" {
  private_key_pem = tls_private_key.alb.private_key_pem

  subject {
    common_name  = "api.${var.project_name}.local"
    organization = "hello-eksauto"
  }

  validity_period_hours = 8760 # 1 year

  allowed_uses = [
    "key_encipherment",
    "digital_signature",
    "server_auth",
  ]

  dns_names = [
    "api.${var.project_name}.local",
    "*.${var.project_name}.local",
    "localhost",
  ]
}

# Import certificate to ACM
resource "aws_acm_certificate" "alb" {
  private_key      = tls_private_key.alb.private_key_pem
  certificate_body = tls_self_signed_cert.alb.cert_pem

  tags = {
    Name    = "${var.project_name}-cert"
    Project = var.project_name
  }

  lifecycle {
    create_before_destroy = true
  }
}

# ============================================================================
# Application Load Balancer
# ============================================================================

# Security group for ALB
resource "aws_security_group" "alb" {
  name        = "${var.project_name}-alb-sg"
  description = "Security group for ${var.project_name} ALB"
  vpc_id      = data.aws_vpc.cluster.id

  # HTTPS inbound
  ingress {
    description = "HTTPS from anywhere"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # HTTP inbound (for redirect)
  ingress {
    description = "HTTP from anywhere"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # All outbound
  egress {
    description = "All outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name    = "${var.project_name}-alb-sg"
    Project = var.project_name
  }
}

# ALB
resource "aws_lb" "api" {
  name               = "${var.project_name}-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = data.aws_subnets.public.ids

  enable_deletion_protection = false

  tags = {
    Name    = "${var.project_name}-alb"
    Project = var.project_name
  }
}

# Target group for API pods
resource "aws_lb_target_group" "api" {
  name        = "${var.project_name}-tg"
  port        = 8080
  protocol    = "HTTP"
  vpc_id      = data.aws_vpc.cluster.id
  target_type = "ip" # For EKS pods

  health_check {
    enabled             = true
    healthy_threshold   = 2
    unhealthy_threshold = 2
    timeout             = 5
    interval            = 10
    path                = "/health"
    port                = "traffic-port"
    protocol            = "HTTP"
    matcher             = "200"
  }

  tags = {
    Name                   = "${var.project_name}-tg"
    Project                = var.project_name
    "eks:eks-cluster-name" = var.cluster_name
  }
}

# HTTP listener (redirect to HTTPS)
resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.api.arn
  port              = "80"
  protocol          = "HTTP"

  default_action {
    type = "redirect"

    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }
}

# HTTPS listener
resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.api.arn
  port              = "443"
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = aws_acm_certificate.alb.arn

  # Default action - return 404 for unmatched paths
  default_action {
    type = "fixed-response"

    fixed_response {
      content_type = "application/json"
      message_body = "{\"error\": \"not_found\", \"message\": \"Endpoint not found\"}"
      status_code  = "404"
    }
  }
}

# Health endpoint rule (no authentication required)
resource "aws_lb_listener_rule" "health" {
  listener_arn = aws_lb_listener.https.arn
  priority     = 50

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.api.arn
  }

  condition {
    path_pattern {
      values = ["/health"]
    }
  }
}

# JWT-protected API endpoints
resource "aws_lb_listener_rule" "jwt_protected" {
  listener_arn = aws_lb_listener.https.arn
  priority     = 100

  # First action: JWT validation
  # By default, requests without valid JWT are denied (401 Unauthorized)
  action {
    type  = "jwt-validation"
    order = 1

    jwt_validation {
      issuer        = "https://cognito-idp.${var.aws_region}.amazonaws.com/${aws_cognito_user_pool.api.id}"
      jwks_endpoint = "https://cognito-idp.${var.aws_region}.amazonaws.com/${aws_cognito_user_pool.api.id}/.well-known/jwks.json"
    }
  }

  # Second action: Forward to target group
  action {
    type             = "forward"
    order            = 2
    target_group_arn = aws_lb_target_group.api.arn
  }

  condition {
    path_pattern {
      values = ["/api/*"]
    }
  }
}

# ============================================================================
# Outputs
# ============================================================================

output "alb_dns_name" {
  description = "ALB DNS name"
  value       = aws_lb.api.dns_name
}

output "alb_url" {
  description = "ALB HTTPS URL"
  value       = "https://${aws_lb.api.dns_name}"
}

output "target_group_arn" {
  description = "Target group ARN for TargetGroupBinding"
  value       = aws_lb_target_group.api.arn
}

output "cognito_user_pool_id" {
  description = "Cognito User Pool ID"
  value       = aws_cognito_user_pool.api.id
}

output "cognito_client_id" {
  description = "Cognito App Client ID"
  value       = aws_cognito_user_pool_client.api.id
}

output "cognito_client_secret" {
  description = "Cognito App Client Secret"
  value       = aws_cognito_user_pool_client.api.client_secret
  sensitive   = true
}

output "cognito_token_url" {
  description = "Cognito Token endpoint URL"
  value       = "https://${aws_cognito_user_pool_domain.api.domain}.auth.${var.aws_region}.amazoncognito.com/oauth2/token"
}

output "cognito_scope" {
  description = "OAuth2 scope for API access"
  value       = "${aws_cognito_resource_server.api.identifier}/read"
}

output "cognito_issuer" {
  description = "JWT issuer (Cognito User Pool)"
  value       = "https://cognito-idp.${var.aws_region}.amazonaws.com/${aws_cognito_user_pool.api.id}"
}

output "vpc_id" {
  description = "VPC ID"
  value       = data.aws_vpc.cluster.id
}

output "security_group_id" {
  description = "ALB security group ID"
  value       = aws_security_group.alb.id
}
