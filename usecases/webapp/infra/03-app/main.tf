terraform {
  required_version = ">= 1.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = ">= 2.20"
    }
    kubectl = {
      source  = "alekc/kubectl"
      version = ">= 2.0"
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

variable "namespace" {
  description = "Kubernetes namespace"
  type        = string
  default     = "hello-eksauto-webapp"
}

variable "webapp_image_uri" {
  description = "Webapp container image URI"
  type        = string
}

variable "target_group_arn" {
  description = "ALB target group ARN"
  type        = string
}

variable "alb_security_group_id" {
  description = "ALB security group ID"
  type        = string
}

# Get EKS cluster info
data "aws_eks_cluster" "cluster" {
  name = var.cluster_name
}

data "aws_eks_cluster_auth" "cluster" {
  name = var.cluster_name
}

# Get VPC info
data "aws_vpc" "cluster" {
  id = data.aws_eks_cluster.cluster.vpc_config[0].vpc_id
}

# Get node security group (for allowing ALB traffic)
data "aws_security_groups" "node" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.cluster.id]
  }
  filter {
    name   = "tag:kubernetes.io/cluster/${var.cluster_name}"
    values = ["owned"]
  }
}

# Configure Kubernetes provider
provider "kubernetes" {
  host                   = data.aws_eks_cluster.cluster.endpoint
  cluster_ca_certificate = base64decode(data.aws_eks_cluster.cluster.certificate_authority[0].data)
  token                  = data.aws_eks_cluster_auth.cluster.token
}

# Configure kubectl provider for TargetGroupBinding CRD
provider "kubectl" {
  host                   = data.aws_eks_cluster.cluster.endpoint
  cluster_ca_certificate = base64decode(data.aws_eks_cluster.cluster.certificate_authority[0].data)
  token                  = data.aws_eks_cluster_auth.cluster.token
  load_config_file       = false
}

# ============================================================================
# Security Group Rule - Allow ALB to reach pods
# ============================================================================

resource "aws_vpc_security_group_ingress_rule" "alb_to_pods" {
  for_each = toset(data.aws_security_groups.node.ids)

  security_group_id            = each.value
  referenced_security_group_id = var.alb_security_group_id
  from_port                    = 8080
  to_port                      = 8080
  ip_protocol                  = "tcp"
  description                  = "Allow ALB to reach webapp pods"

  tags = {
    Name    = "${var.project_name}-alb-to-pods"
    Project = var.project_name
  }
}

# ============================================================================
# Kubernetes Resources
# ============================================================================

# Namespace
resource "kubernetes_namespace" "webapp" {
  metadata {
    name = var.namespace
    labels = {
      "app.kubernetes.io/name"    = var.project_name
      "app.kubernetes.io/part-of" = "hello-eksauto"
    }
  }
}

# Service Account
resource "kubernetes_service_account" "webapp" {
  metadata {
    name      = "${var.project_name}-sa"
    namespace = kubernetes_namespace.webapp.metadata[0].name
    labels = {
      "app.kubernetes.io/name"      = var.project_name
      "app.kubernetes.io/component" = "webapp"
      "app.kubernetes.io/part-of"   = "hello-eksauto"
    }
  }
}

# Deployment
resource "kubernetes_deployment" "webapp" {
  metadata {
    name      = "${var.project_name}-webapp"
    namespace = kubernetes_namespace.webapp.metadata[0].name
    labels = {
      "app.kubernetes.io/name"      = var.project_name
      "app.kubernetes.io/component" = "webapp"
      "app.kubernetes.io/part-of"   = "hello-eksauto"
    }
  }

  spec {
    replicas = 2

    selector {
      match_labels = {
        "app.kubernetes.io/name"      = var.project_name
        "app.kubernetes.io/component" = "webapp"
      }
    }

    template {
      metadata {
        labels = {
          "app.kubernetes.io/name"      = var.project_name
          "app.kubernetes.io/component" = "webapp"
          "app.kubernetes.io/part-of"   = "hello-eksauto"
        }
      }

      spec {
        service_account_name = kubernetes_service_account.webapp.metadata[0].name

        container {
          name  = "webapp"
          image = var.webapp_image_uri

          port {
            container_port = 8080
            name           = "http"
          }

          env {
            name  = "PORT"
            value = "8080"
          }

          resources {
            requests = {
              cpu    = "100m"
              memory = "128Mi"
            }
            limits = {
              cpu    = "500m"
              memory = "256Mi"
            }
          }

          liveness_probe {
            http_get {
              path = "/health"
              port = 8080
            }
            initial_delay_seconds = 5
            period_seconds        = 10
          }

          readiness_probe {
            http_get {
              path = "/health"
              port = 8080
            }
            initial_delay_seconds = 5
            period_seconds        = 5
          }
        }
      }
    }
  }

  depends_on = [kubernetes_namespace.webapp]
}

# Service (ClusterIP - ALB will target pods directly via IP)
resource "kubernetes_service" "webapp" {
  metadata {
    name      = "${var.project_name}-svc"
    namespace = kubernetes_namespace.webapp.metadata[0].name
    labels = {
      "app.kubernetes.io/name"      = var.project_name
      "app.kubernetes.io/component" = "webapp"
      "app.kubernetes.io/part-of"   = "hello-eksauto"
    }
  }

  spec {
    type = "ClusterIP"

    selector = {
      "app.kubernetes.io/name"      = var.project_name
      "app.kubernetes.io/component" = "webapp"
    }

    port {
      name        = "http"
      port        = 8080
      target_port = 8080
      protocol    = "TCP"
    }
  }

  depends_on = [kubernetes_namespace.webapp]
}

# ============================================================================
# TargetGroupBinding - Connect ALB to Kubernetes Service
# ============================================================================

resource "kubectl_manifest" "target_group_binding" {
  yaml_body = <<-YAML
    apiVersion: eks.amazonaws.com/v1
    kind: TargetGroupBinding
    metadata:
      name: ${var.project_name}-tgb
      namespace: ${kubernetes_namespace.webapp.metadata[0].name}
      labels:
        app.kubernetes.io/name: ${var.project_name}
        app.kubernetes.io/component: webapp
        app.kubernetes.io/part-of: hello-eksauto
    spec:
      serviceRef:
        name: ${kubernetes_service.webapp.metadata[0].name}
        port: 8080
      targetGroupARN: ${var.target_group_arn}
      targetType: ip
      networking:
        ingress:
          - from:
              - securityGroup:
                  groupID: ${var.alb_security_group_id}
            ports:
              - port: 8080
                protocol: TCP
  YAML

  depends_on = [kubernetes_service.webapp]
}

# ============================================================================
# Outputs
# ============================================================================

output "namespace" {
  description = "Kubernetes namespace"
  value       = kubernetes_namespace.webapp.metadata[0].name
}

output "service_name" {
  description = "Kubernetes service name"
  value       = kubernetes_service.webapp.metadata[0].name
}

output "deployment_name" {
  description = "Kubernetes deployment name"
  value       = kubernetes_deployment.webapp.metadata[0].name
}
