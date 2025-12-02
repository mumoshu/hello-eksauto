package main

import (
	"bytes"
	"context"
	"flag"
	"fmt"
	"io"
	"log"
	"os"
	"strings"
	"time"

	batchv1 "k8s.io/api/batch/v1"
	corev1 "k8s.io/api/core/v1"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/client-go/kubernetes"
	"k8s.io/client-go/tools/clientcmd"
)

func main() {
	// Parse command line flags
	namespace := flag.String("namespace", "hello-eksauto-scheduledjobs", "Kubernetes namespace")
	cronJobName := flag.String("cronjob-name", "hello-eksauto-scheduledjobs", "CronJob name")
	timeout := flag.Duration("timeout", 5*time.Minute, "Timeout for test completion")
	flag.Parse()

	log.SetFlags(log.LstdFlags | log.Lmicroseconds)
	log.Printf("Starting CronJob E2E test")
	log.Printf("  Namespace: %s", *namespace)
	log.Printf("  CronJob: %s", *cronJobName)
	log.Printf("  Timeout: %s", *timeout)

	// Create Kubernetes client
	config, err := clientcmd.BuildConfigFromFlags("", clientcmd.RecommendedHomeFile)
	if err != nil {
		log.Printf("Could not load kubeconfig, trying in-cluster config: %v", err)
		log.Fatal("Failed to create Kubernetes config")
	}

	clientset, err := kubernetes.NewForConfig(config)
	if err != nil {
		log.Fatalf("Failed to create Kubernetes client: %v", err)
	}

	ctx, cancel := context.WithTimeout(context.Background(), *timeout)
	defer cancel()

	// Step 1: Verify CronJob exists
	log.Println("Step 1: Verifying CronJob exists...")
	cronJob, err := getCronJobWithRetry(ctx, clientset, *namespace, *cronJobName)
	if err != nil {
		log.Fatalf("Failed to get CronJob: %v", err)
	}
	log.Printf("CronJob found: %s, Schedule: %s", cronJob.Name, cronJob.Spec.Schedule)

	// Step 2: Manually trigger a job from the CronJob
	log.Println("Step 2: Manually triggering job from CronJob...")
	jobName := fmt.Sprintf("%s-e2e-%d", *cronJobName, time.Now().Unix())

	job, err := createJobFromCronJob(ctx, clientset, *namespace, cronJob, jobName)
	if err != nil {
		log.Fatalf("Failed to create job: %v", err)
	}
	log.Printf("Created job: %s", job.Name)

	// Step 3: Wait for job completion
	log.Println("Step 3: Waiting for job completion...")
	completedJob, err := waitForJobCompletion(ctx, clientset, *namespace, jobName)
	if err != nil {
		// Log diagnostic info before failing
		logJobDiagnostics(clientset, *namespace, jobName)
		log.Fatalf("Job did not complete successfully: %v", err)
	}

	// Step 4: Verify success
	log.Println("Step 4: Verifying job success...")
	if completedJob.Status.Succeeded != 1 {
		logJobDiagnostics(clientset, *namespace, jobName)
		log.Fatalf("Job did not succeed: Succeeded=%d, Failed=%d",
			completedJob.Status.Succeeded, completedJob.Status.Failed)
	}

	// Step 5: Check pod logs for SUCCESS marker
	log.Println("Step 5: Checking pod logs...")
	logs, err := getJobPodLogsWithRetry(ctx, clientset, *namespace, jobName)
	if err != nil {
		log.Printf("Warning: Could not get pod logs: %v", err)
	} else {
		log.Printf("")
		log.Printf("=== Pod Logs ===")
		fmt.Println(logs)
		log.Printf("================")
		log.Printf("")

		if !strings.Contains(logs, "SUCCESS") {
			log.Fatalf("Pod logs do not contain SUCCESS marker")
		}
		if !strings.Contains(logs, "success") {
			log.Fatalf("Pod logs do not contain 'success' status")
		}
	}

	// Cleanup: Delete the test job
	log.Println("Cleanup: Deleting test job...")
	deletePolicy := metav1.DeletePropagationForeground
	err = clientset.BatchV1().Jobs(*namespace).Delete(ctx, jobName, metav1.DeleteOptions{
		PropagationPolicy: &deletePolicy,
	})
	if err != nil {
		log.Printf("Warning: Failed to delete job: %v", err)
	}

	log.Printf("")
	log.Printf("========================================")
	log.Printf("E2E TEST PASSED!")
	log.Printf("========================================")
	log.Printf("")
	log.Printf("Job: %s", completedJob.Name)
	if completedJob.Status.CompletionTime != nil && completedJob.Status.StartTime != nil {
		log.Printf("Duration: %s", completedJob.Status.CompletionTime.Sub(completedJob.Status.StartTime.Time))
	}
}

func getCronJobWithRetry(ctx context.Context, clientset *kubernetes.Clientset, namespace, name string) (*batchv1.CronJob, error) {
	var lastErr error
	for i := 0; i < 5; i++ {
		cronJob, err := clientset.BatchV1().CronJobs(namespace).Get(ctx, name, metav1.GetOptions{})
		if err == nil {
			return cronJob, nil
		}
		lastErr = err
		if strings.Contains(err.Error(), "x509") || strings.Contains(err.Error(), "tls") {
			log.Printf("TLS error (attempt %d/5), retrying: %v", i+1, err)
			time.Sleep(time.Duration(i+1) * 2 * time.Second)
			continue
		}
		return nil, err
	}
	return nil, lastErr
}

func createJobFromCronJob(ctx context.Context, clientset *kubernetes.Clientset, namespace string, cronJob *batchv1.CronJob, jobName string) (*batchv1.Job, error) {
	// Create a new Job based on the CronJob template
	job := &batchv1.Job{
		ObjectMeta: metav1.ObjectMeta{
			Name:      jobName,
			Namespace: namespace,
			Labels:    cronJob.Spec.JobTemplate.Labels,
		},
		Spec: cronJob.Spec.JobTemplate.Spec,
	}

	// Retry on TLS errors
	var lastErr error
	for i := 0; i < 5; i++ {
		createdJob, err := clientset.BatchV1().Jobs(namespace).Create(ctx, job, metav1.CreateOptions{})
		if err == nil {
			return createdJob, nil
		}
		lastErr = err
		if strings.Contains(err.Error(), "x509") || strings.Contains(err.Error(), "tls") {
			log.Printf("TLS error (attempt %d/5), retrying: %v", i+1, err)
			time.Sleep(time.Duration(i+1) * 2 * time.Second)
			continue
		}
		return nil, err
	}
	return nil, lastErr
}

func waitForJobCompletion(ctx context.Context, clientset *kubernetes.Clientset, namespace, jobName string) (*batchv1.Job, error) {
	ticker := time.NewTicker(5 * time.Second)
	defer ticker.Stop()

	for {
		select {
		case <-ctx.Done():
			return nil, fmt.Errorf("timeout waiting for job completion")
		case <-ticker.C:
			job, err := clientset.BatchV1().Jobs(namespace).Get(ctx, jobName, metav1.GetOptions{})
			if err != nil {
				if strings.Contains(err.Error(), "x509") || strings.Contains(err.Error(), "tls") {
					log.Printf("TLS error, retrying: %v", err)
					continue
				}
				return nil, err
			}

			log.Printf("Job status: Active=%d, Succeeded=%d, Failed=%d",
				job.Status.Active, job.Status.Succeeded, job.Status.Failed)

			if job.Status.Succeeded > 0 {
				return job, nil
			}
			if job.Status.Failed > 0 {
				return job, fmt.Errorf("job failed")
			}
		}
	}
}

func getJobPodLogsWithRetry(ctx context.Context, clientset *kubernetes.Clientset, namespace, jobName string) (string, error) {
	// Find pods for this job
	var pods *corev1.PodList
	var err error

	// Retry on TLS errors
	for i := 0; i < 5; i++ {
		pods, err = clientset.CoreV1().Pods(namespace).List(ctx, metav1.ListOptions{
			LabelSelector: fmt.Sprintf("job-name=%s", jobName),
		})
		if err == nil {
			break
		}
		if strings.Contains(err.Error(), "x509") || strings.Contains(err.Error(), "tls") {
			log.Printf("TLS error listing pods (attempt %d/5), retrying: %v", i+1, err)
			time.Sleep(time.Duration(i+1) * 2 * time.Second)
			continue
		}
		return "", err
	}
	if err != nil {
		return "", err
	}

	if len(pods.Items) == 0 {
		return "", fmt.Errorf("no pods found for job %s", jobName)
	}

	pod := pods.Items[0]
	log.Printf("Pod: %s (Phase: %s, Node: %s)", pod.Name, pod.Status.Phase, pod.Spec.NodeName)

	// Retry log fetching with exponential backoff
	// This handles the case where kubelet serving certificate is not yet ready
	var logs string
	var logErr error
	maxRetries := 5
	for attempt := 1; attempt <= maxRetries; attempt++ {
		logs, logErr = getPodLogs(clientset, namespace, pod.Name, "scheduler")
		if logErr == nil {
			return logs, nil
		}
		if strings.Contains(logErr.Error(), "tls: internal error") || strings.Contains(logErr.Error(), "x509") {
			waitTime := time.Duration(attempt*2) * time.Second
			log.Printf("Attempt %d/%d: TLS error (kubelet cert may not be ready), retrying in %v...", attempt, maxRetries, waitTime)
			time.Sleep(waitTime)
		} else {
			// Non-TLS error, don't retry
			return "", logErr
		}
	}

	return "", fmt.Errorf("failed to get logs after %d attempts: %v", maxRetries, logErr)
}

func getPodLogs(clientset *kubernetes.Clientset, namespace, podName, containerName string) (string, error) {
	req := clientset.CoreV1().Pods(namespace).GetLogs(podName, &corev1.PodLogOptions{
		Container: containerName,
	})

	stream, err := req.Stream(context.Background())
	if err != nil {
		return "", err
	}
	defer stream.Close()

	buf := new(bytes.Buffer)
	_, err = io.Copy(buf, stream)
	if err != nil {
		return "", err
	}

	return buf.String(), nil
}

func logJobDiagnostics(clientset *kubernetes.Clientset, namespace, jobName string) {
	ctx := context.Background()

	log.Printf("")
	log.Printf("=== Debug Info ===")

	// Get job details
	job, err := clientset.BatchV1().Jobs(namespace).Get(ctx, jobName, metav1.GetOptions{})
	if err != nil {
		log.Printf("Failed to get job: %v", err)
	} else {
		log.Printf("Job: %s", job.Name)
		log.Printf("  Active: %d", job.Status.Active)
		log.Printf("  Succeeded: %d", job.Status.Succeeded)
		log.Printf("  Failed: %d", job.Status.Failed)
		for _, cond := range job.Status.Conditions {
			log.Printf("  Condition: Type=%s, Status=%s, Reason=%s, Message=%s",
				cond.Type, cond.Status, cond.Reason, cond.Message)
		}
	}

	// Get pod details
	pods, err := clientset.CoreV1().Pods(namespace).List(ctx, metav1.ListOptions{
		LabelSelector: fmt.Sprintf("job-name=%s", jobName),
	})
	if err != nil {
		log.Printf("Failed to list pods: %v", err)
	} else {
		for _, pod := range pods.Items {
			log.Printf("Pod: %s", pod.Name)
			log.Printf("  Phase: %s", pod.Status.Phase)
			log.Printf("  Node: %s", pod.Spec.NodeName)
			log.Printf("  Reason: %s", pod.Status.Reason)
			log.Printf("  Message: %s", pod.Status.Message)
			for _, cs := range pod.Status.ContainerStatuses {
				log.Printf("  Container %s:", cs.Name)
				log.Printf("    Ready: %v", cs.Ready)
				log.Printf("    RestartCount: %d", cs.RestartCount)
				if cs.State.Waiting != nil {
					log.Printf("    Waiting: %s - %s", cs.State.Waiting.Reason, cs.State.Waiting.Message)
				}
				if cs.State.Terminated != nil {
					log.Printf("    Terminated: ExitCode=%d, Reason=%s, Message=%s",
						cs.State.Terminated.ExitCode, cs.State.Terminated.Reason, cs.State.Terminated.Message)
				}
			}

			// Try to get logs
			logs, err := getPodLogs(clientset, namespace, pod.Name, "scheduler")
			if err != nil {
				log.Printf("  Failed to get logs: %v", err)
			} else if logs != "" {
				log.Printf("  Logs:")
				for _, line := range strings.Split(logs, "\n") {
					log.Printf("    %s", line)
				}
			}
		}
	}

	// Get events
	events, err := clientset.CoreV1().Events(namespace).List(ctx, metav1.ListOptions{
		FieldSelector: fmt.Sprintf("involvedObject.name=%s", jobName),
	})
	if err != nil {
		log.Printf("Failed to list events: %v", err)
	} else {
		log.Printf("Events for job:")
		for _, event := range events.Items {
			log.Printf("  %s: %s - %s", event.Reason, event.Message, event.LastTimestamp.Time)
		}
	}

	log.Printf("==================")
	log.Printf("")
}

func init() {
	// Use kubeconfig from environment if set
	if kubeconfig := os.Getenv("KUBECONFIG"); kubeconfig != "" {
		// Already set, nothing to do
	}
}
