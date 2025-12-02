# Troubleshooting

## Worker not receiving messages

1. Check Pod Identity association exists:
   ```bash
   aws eks list-pod-identity-associations \
     --cluster-name hello-eksauto-cluster \
     --namespace hello-eksauto-backgroundjobs
   ```

2. Verify IAM role has correct permissions:
   ```bash
   aws iam get-role-policy \
     --role-name hello-eksauto-backgroundjobs-pod-role \
     --policy-name sqs-access
   ```

3. Check worker logs for credential errors:
   ```bash
   kubectl logs deployment/hello-eksauto-backgroundjobs-app \
     -n hello-eksauto-backgroundjobs
   ```

## Messages going to DLQ

Messages go to DLQ after 3 failed processing attempts. Check:

1. Worker logs for processing errors
2. DLQ for failed messages:
   ```bash
   aws sqs receive-message --queue-url "$DLQ_URL" --max-number-of-messages 10
   ```
