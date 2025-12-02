# Troubleshooting

## ALB returns 401 Unauthorized

1. Check the JWT token is valid:
   ```bash
   # Decode the token (without verification)
   echo "$TOKEN" | cut -d'.' -f2 | base64 -d 2>/dev/null | jq .
   ```

2. Verify Cognito client credentials:
   ```bash
   eval "$(./scripts/set-vars.sh)"
   curl -X POST "$COGNITO_TOKEN_URL" \
     -H "Content-Type: application/x-www-form-urlencoded" \
     -d "grant_type=client_credentials&client_id=$COGNITO_CLIENT_ID&client_secret=$COGNITO_CLIENT_SECRET&scope=$COGNITO_SCOPE"
   ```

3. Check ALB listener rules:
   ```bash
   aws elbv2 describe-rules --listener-arn <listener-arn>
   ```

## Pods not receiving traffic

1. Check TargetGroupBinding status:
   ```bash
   kubectl get targetgroupbindings -n hello-eksauto-webapi -o yaml
   ```

2. Verify target group health:
   ```bash
   aws elbv2 describe-target-health --target-group-arn <target-group-arn>
   ```

3. Check pod readiness:
   ```bash
   kubectl get pods -n hello-eksauto-webapi -o wide
   kubectl describe pod <pod-name> -n hello-eksauto-webapi
   ```

## Certificate errors

The self-signed certificate requires `InsecureSkipVerify: true` in test clients. For curl:

```bash
curl -k https://<ALB_DNS>/health
```
