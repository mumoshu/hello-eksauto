terraform {
  required_version = ">= 1.4.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project = "hello-eksauto"
      UseCase = "backgroundjobs"
    }
  }
}

variable "region" {
  description = "AWS region"
  type        = string
  default     = "ap-northeast-1"
}

# Dead Letter Queue
resource "aws_sqs_queue" "dlq" {
  name                      = "hello-eksauto-backgroundjobs-dlq"
  message_retention_seconds = 1209600 # 14 days

  tags = {
    Name = "hello-eksauto-backgroundjobs-dlq"
  }
}

# Main queue with DLQ redrive policy
resource "aws_sqs_queue" "jobs" {
  name                       = "hello-eksauto-backgroundjobs-queue"
  visibility_timeout_seconds = 300 # 5 minutes
  receive_wait_time_seconds  = 20  # Long polling

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dlq.arn
    maxReceiveCount     = 3
  })

  tags = {
    Name = "hello-eksauto-backgroundjobs-queue"
  }
}

# IAM Role for EKS Pod Identity
resource "aws_iam_role" "pod" {
  name = "hello-eksauto-backgroundjobs-pod-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Service = "pods.eks.amazonaws.com"
      }
      Action = [
        "sts:AssumeRole",
        "sts:TagSession"
      ]
    }]
  })

  tags = {
    Name = "hello-eksauto-backgroundjobs-pod-role"
  }
}

# IAM Policy for SQS access
resource "aws_iam_role_policy" "sqs" {
  name = "sqs-access"
  role = aws_iam_role.pod.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "sqs:ReceiveMessage",
        "sqs:DeleteMessage",
        "sqs:GetQueueAttributes",
        "sqs:ChangeMessageVisibility"
      ]
      Resource = aws_sqs_queue.jobs.arn
    }]
  })
}

# Outputs
output "queue_url" {
  description = "SQS queue URL"
  value       = aws_sqs_queue.jobs.url
}

output "queue_arn" {
  description = "SQS queue ARN"
  value       = aws_sqs_queue.jobs.arn
}

output "dlq_url" {
  description = "Dead Letter Queue URL"
  value       = aws_sqs_queue.dlq.url
}

output "dlq_arn" {
  description = "Dead Letter Queue ARN"
  value       = aws_sqs_queue.dlq.arn
}

output "pod_role_arn" {
  description = "IAM role ARN for EKS Pod Identity"
  value       = aws_iam_role.pod.arn
}

output "pod_role_name" {
  description = "IAM role name for EKS Pod Identity"
  value       = aws_iam_role.pod.name
}
