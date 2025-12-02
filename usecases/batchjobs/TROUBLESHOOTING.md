# Troubleshooting

## Workload stuck in Pending

Check ClusterQueue quota:
```bash
kubectl get clusterqueues hello-eksauto-cluster-queue -o yaml
```

## Job not unsuspending

Check Workload admission status:
```bash
kubectl get workload <job-name> -n hello-eksauto-batchjobs -o yaml
```

## Pods not scheduling

Check node availability and resource constraints:
```bash
kubectl describe pod <pod-name> -n hello-eksauto-batchjobs
```
