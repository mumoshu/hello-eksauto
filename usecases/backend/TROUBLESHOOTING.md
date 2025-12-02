# Troubleshooting

## Backend pods not ready

```bash
kubectl describe deployment hello-eksauto-backend-backend -n hello-eksauto-backend
kubectl logs -l app.kubernetes.io/component=backend -n hello-eksauto-backend
```

## Frontend cannot reach backend

```bash
# Check DNS resolution from frontend pod
kubectl exec -it deploy/hello-eksauto-backend-frontend -n hello-eksauto-backend -- \
  wget -qO- http://hello-eksauto-backend-svc:8080/health

# Check endpoints are registered
kubectl get endpoints hello-eksauto-backend-svc -n hello-eksauto-backend
```

## Only one backend responding

```bash
# Check all backend pods are running
kubectl get pods -l app.kubernetes.io/component=backend -n hello-eksauto-backend

# Check readiness probe
kubectl describe pod -l app.kubernetes.io/component=backend -n hello-eksauto-backend
```
