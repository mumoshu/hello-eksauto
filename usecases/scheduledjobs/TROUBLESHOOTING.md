# Troubleshooting

## CronJob not triggering

1. Verify CronJob exists and schedule is correct:
   ```bash
   kubectl get cronjob -n hello-eksauto-scheduledjobs -o yaml
   ```

2. Check last scheduled time:
   ```bash
   kubectl describe cronjob hello-eksauto-scheduledjobs -n hello-eksauto-scheduledjobs
   ```

## Jobs failing

1. Check recent job status:
   ```bash
   kubectl get jobs -n hello-eksauto-scheduledjobs
   ```

2. View pod logs for failed job:
   ```bash
   kubectl logs job/hello-eksauto-scheduledjobs-XXXXX -n hello-eksauto-scheduledjobs
   ```

3. Check pod events:
   ```bash
   kubectl describe pod -l job-name=hello-eksauto-scheduledjobs-XXXXX -n hello-eksauto-scheduledjobs
   ```

## Image pull errors

1. Verify ECR repository exists:
   ```bash
   aws ecr describe-repositories --repository-names hello-eksauto-scheduledjobs-app
   ```

2. Check image was pushed:
   ```bash
   aws ecr list-images --repository-name hello-eksauto-scheduledjobs-app
   ```
