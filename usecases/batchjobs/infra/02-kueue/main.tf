terraform {
  required_version = ">= 1.4.0"

  required_providers {
    null = {
      source  = "hashicorp/null"
      version = ">= 3.0"
    }
    kubectl = {
      source  = "gavinbunney/kubectl"
      version = ">= 1.14.0"
    }
  }
}

variable "namespace" {
  description = "Kubernetes namespace for LocalQueue"
  type        = string
  default     = "hello-eksauto-batchjobs"
}

# Install Kueue using the shell script
resource "null_resource" "kueue_install" {
  triggers = {
    # Re-run if the install script changes
    script_hash = filesha256("${path.module}/install-kueue.sh")
  }

  provisioner "local-exec" {
    command = "chmod +x ${path.module}/install-kueue.sh && ${path.module}/install-kueue.sh"
  }
}

# ResourceFlavor for default compute
resource "kubectl_manifest" "resource_flavor" {
  yaml_body = <<-YAML
apiVersion: kueue.x-k8s.io/v1beta1
kind: ResourceFlavor
metadata:
  name: default-flavor
YAML
  depends_on = [null_resource.kueue_install]
}

# ClusterQueue with quota
resource "kubectl_manifest" "cluster_queue" {
  yaml_body = <<-YAML
apiVersion: kueue.x-k8s.io/v1beta1
kind: ClusterQueue
metadata:
  name: hello-eksauto-cluster-queue
spec:
  namespaceSelector: {}
  resourceGroups:
  - coveredResources: ["cpu", "memory"]
    flavors:
    - name: default-flavor
      resources:
      - name: cpu
        nominalQuota: 4
      - name: memory
        nominalQuota: 8Gi
YAML
  depends_on = [kubectl_manifest.resource_flavor]
}

# LocalQueue in the namespace
resource "kubectl_manifest" "local_queue" {
  yaml_body = <<-YAML
apiVersion: kueue.x-k8s.io/v1beta1
kind: LocalQueue
metadata:
  name: hello-eksauto-batch-queue
  namespace: ${var.namespace}
spec:
  clusterQueue: hello-eksauto-cluster-queue
YAML
  depends_on = [kubectl_manifest.cluster_queue]
}

output "local_queue_name" {
  description = "Name of the LocalQueue"
  value       = "hello-eksauto-batch-queue"
}

output "cluster_queue_name" {
  description = "Name of the ClusterQueue"
  value       = "hello-eksauto-cluster-queue"
}
