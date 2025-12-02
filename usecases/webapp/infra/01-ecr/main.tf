terraform {
  required_version = ">= 1.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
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

# ECR Repository for Webapp server
resource "aws_ecr_repository" "webapp" {
  name                 = "${var.project_name}-webapp"
  image_tag_mutability = "MUTABLE"
  force_delete         = true

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = {
    Name    = "${var.project_name}-webapp"
    Project = var.project_name
  }
}

# ECR Repository for test runner
resource "aws_ecr_repository" "testrunner" {
  name                 = "${var.project_name}-testrunner"
  image_tag_mutability = "MUTABLE"
  force_delete         = true

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = {
    Name    = "${var.project_name}-testrunner"
    Project = var.project_name
  }
}

# Lifecycle policy for webapp repository
resource "aws_ecr_lifecycle_policy" "webapp" {
  repository = aws_ecr_repository.webapp.name

  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Keep last 10 images"
        selection = {
          tagStatus   = "any"
          countType   = "imageCountMoreThan"
          countNumber = 10
        }
        action = {
          type = "expire"
        }
      }
    ]
  })
}

# Lifecycle policy for test runner repository
resource "aws_ecr_lifecycle_policy" "testrunner" {
  repository = aws_ecr_repository.testrunner.name

  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Keep last 10 images"
        selection = {
          tagStatus   = "any"
          countType   = "imageCountMoreThan"
          countNumber = 10
        }
        action = {
          type = "expire"
        }
      }
    ]
  })
}

output "webapp_repository_url" {
  description = "ECR repository URL for webapp"
  value       = aws_ecr_repository.webapp.repository_url
}

output "testrunner_repository_url" {
  description = "ECR repository URL for test runner"
  value       = aws_ecr_repository.testrunner.repository_url
}

output "aws_region" {
  description = "AWS region"
  value       = var.aws_region
}
