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
    random = {
      source  = "hashicorp/random"
      version = ">= 3.0"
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
  default     = "hello-eksauto-webapp"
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

# Random suffix for unique Cognito domain
resource "random_id" "suffix" {
  byte_length = 4
}

# ============================================================================
# Cognito User Pool for User Authentication (authorization_code flow)
# ============================================================================

resource "aws_cognito_user_pool" "webapp" {
  name = "${var.project_name}-pool"

  # Allow admin to create users
  admin_create_user_config {
    allow_admin_create_user_only = true
  }

  # Simple password policy for testing
  password_policy {
    minimum_length    = 8
    require_lowercase = false
    require_numbers   = false
    require_symbols   = false
    require_uppercase = false
  }

  tags = {
    Name    = "${var.project_name}-pool"
    Project = var.project_name
  }
}

# Cognito domain for hosted UI login
resource "aws_cognito_user_pool_domain" "webapp" {
  domain       = "${var.project_name}-${random_id.suffix.hex}"
  user_pool_id = aws_cognito_user_pool.webapp.id
}

# App Client configured for authorization_code flow (browser login)
resource "aws_cognito_user_pool_client" "webapp" {
  name         = "${var.project_name}-client"
  user_pool_id = aws_cognito_user_pool.webapp.id

  # Generate client secret for authenticate-cognito action
  generate_secret = true

  # OAuth configuration for authorization_code flow
  allowed_oauth_flows                  = ["code"]
  allowed_oauth_flows_user_pool_client = true
  allowed_oauth_scopes                 = ["openid", "email", "profile"]
  supported_identity_providers         = ["COGNITO"]

  # Callback URL for ALB
  callback_urls = ["https://${aws_lb.webapp.dns_name}/oauth2/idpresponse"]

  # Auth flows for testing
  explicit_auth_flows = [
    "ALLOW_ADMIN_USER_PASSWORD_AUTH",
    "ALLOW_USER_PASSWORD_AUTH",
    "ALLOW_REFRESH_TOKEN_AUTH"
  ]

  # Token validity
  access_token_validity  = 1  # 1 hour
  id_token_validity      = 1  # 1 hour
  refresh_token_validity = 30 # 30 days

  token_validity_units {
    access_token  = "hours"
    id_token      = "hours"
    refresh_token = "days"
  }
}

# Test user created via Terraform
resource "aws_cognito_user" "test_user" {
  user_pool_id = aws_cognito_user_pool.webapp.id
  username     = "testuser@example.com"

  # Set permanent password (MESSAGE_ACTION = SUPPRESS skips email verification)
  password             = "TestPassword123"
  message_action       = "SUPPRESS"
  force_alias_creation = false

  attributes = {
    email          = "testuser@example.com"
    email_verified = "true"
  }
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
    common_name  = "webapp.${var.project_name}.local"
    organization = "hello-eksauto"
  }

  validity_period_hours = 8760 # 1 year

  allowed_uses = [
    "key_encipherment",
    "digital_signature",
    "server_auth",
  ]

  dns_names = [
    "webapp.${var.project_name}.local",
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
resource "aws_lb" "webapp" {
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

# Target group for webapp pods
resource "aws_lb_target_group" "webapp" {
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
  load_balancer_arn = aws_lb.webapp.arn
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

# HTTPS listener with default forward action (for /health)
resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.webapp.arn
  port              = "443"
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = aws_acm_certificate.alb.arn

  # Default action: forward to target group (for unprotected /health)
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.webapp.arn
  }

  tags = {
    Name    = "${var.project_name}-https-listener"
    Project = var.project_name
  }
}

# Cognito-protected rule for /app/* paths
# Uses ALB authenticate-cognito action for user login flow
resource "aws_lb_listener_rule" "cognito_protected" {
  listener_arn = aws_lb_listener.https.arn
  priority     = 100

  # Action 1: Authenticate with Cognito (redirects to login page if not authenticated)
  action {
    type  = "authenticate-cognito"
    order = 1

    authenticate_cognito {
      user_pool_arn       = aws_cognito_user_pool.webapp.arn
      user_pool_client_id = aws_cognito_user_pool_client.webapp.id
      user_pool_domain    = aws_cognito_user_pool_domain.webapp.domain

      # Redirect unauthenticated requests to Cognito login
      on_unauthenticated_request = "authenticate"

      # Session configuration
      session_cookie_name = "AWSELBAuthSessionCookie"
      session_timeout     = 3600  # 1 hour

      # OAuth scopes to request
      scope = "openid email profile"
    }
  }

  # Action 2: Forward to target group if authenticated
  action {
    type             = "forward"
    order            = 2
    target_group_arn = aws_lb_target_group.webapp.arn
  }

  condition {
    path_pattern {
      values = ["/app/*"]
    }
  }

  tags = {
    Name    = "${var.project_name}-cognito-rule"
    Project = var.project_name
  }
}

# ============================================================================
# Outputs
# ============================================================================

output "alb_dns_name" {
  description = "ALB DNS name"
  value       = aws_lb.webapp.dns_name
}

output "alb_url" {
  description = "ALB HTTPS URL"
  value       = "https://${aws_lb.webapp.dns_name}"
}

output "target_group_arn" {
  description = "Target group ARN for TargetGroupBinding"
  value       = aws_lb_target_group.webapp.arn
}

output "cognito_user_pool_id" {
  description = "Cognito User Pool ID"
  value       = aws_cognito_user_pool.webapp.id
}

output "cognito_user_pool_arn" {
  description = "Cognito User Pool ARN"
  value       = aws_cognito_user_pool.webapp.arn
}

output "cognito_domain" {
  description = "Cognito domain for hosted UI"
  value       = aws_cognito_user_pool_domain.webapp.domain
}

output "cognito_login_url" {
  description = "Cognito hosted UI login URL"
  value       = "https://${aws_cognito_user_pool_domain.webapp.domain}.auth.${data.aws_region.current.name}.amazoncognito.com/login"
}

output "cognito_client_id" {
  description = "Cognito App Client ID"
  value       = aws_cognito_user_pool_client.webapp.id
}

output "cognito_client_secret" {
  description = "Cognito App Client Secret"
  value       = aws_cognito_user_pool_client.webapp.client_secret
  sensitive   = true
}

output "callback_url" {
  description = "OAuth2 callback URL for ALB"
  value       = "https://${aws_lb.webapp.dns_name}/oauth2/idpresponse"
}

output "test_user_email" {
  description = "Test user email"
  value       = aws_cognito_user.test_user.username
}

output "test_user_password" {
  description = "Test user password"
  value       = "TestPassword123"
  sensitive   = true
}

output "vpc_id" {
  description = "VPC ID"
  value       = data.aws_vpc.cluster.id
}

output "security_group_id" {
  description = "ALB security group ID"
  value       = aws_security_group.alb.id
}
