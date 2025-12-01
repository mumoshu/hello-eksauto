# Shared Infrastructure

This directory contains the shared infrastructure for all Hello EKS Auto Mode use cases.

## What's Included

- **VPC** with public and private subnets across 2 availability zones
- **EKS Cluster** with Auto Mode enabled (AWS-managed node provisioning)
- **NAT Gateway** for outbound internet access from private subnets
- **IAM Roles** for cluster and nodes

## Prerequisites

- AWS CLI configured with appropriate credentials
- Terraform 1.4.0 or later

## Deployment

```bash
# Set AWS credentials (use your preferred method)
# Option 1: Use a config file and profile
export AWS_CONFIG_FILE=$(pwd)/../.aws.config
export AWS_PROFILE=your-profile-name

# Option 2: Use environment variables
# export AWS_ACCESS_KEY_ID=...
# export AWS_SECRET_ACCESS_KEY=...
# export AWS_REGION=...

# Initialize and apply
cd terraform
terraform init
terraform apply
```

## Configure kubectl

After the cluster is created, configure kubectl:

```bash
# Get cluster name and region from terraform outputs
CLUSTER_NAME=$(terraform output -raw eks_cluster_name)
REGION=$(terraform output -raw region)

aws eks update-kubeconfig --name "$CLUSTER_NAME" --region "$REGION"
```

## Outputs

After deployment, the following outputs are available for use cases:

| Output | Description |
|--------|-------------|
| `eks_cluster_name` | EKS cluster name |
| `eks_cluster_endpoint` | Kubernetes API endpoint |
| `vpc_id` | VPC ID |
| `private_subnet_ids` | Private subnet IDs for workloads |
| `public_subnet_ids` | Public subnet IDs for ALB |

## Cleanup

```bash
terraform destroy
```

**Note:** Destroy all use case infrastructure before destroying shared infrastructure.
