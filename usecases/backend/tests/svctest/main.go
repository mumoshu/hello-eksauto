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
	namespace := flag.String("namespace", "hello-eksauto-backend", "Kubernetes namespace")
	imageURI := flag.String("image-uri", "", "Test runner container image URI")
	timeout := flag.Duration("timeout", 5*time.Minute, "Timeout for job completion")
	flag.Parse()

	if *imageURI == "" {
		log.Fatal("--image-uri is required")
	}

	log.SetFlags(log.LstdFlags | log.Lmicroseconds)
	log.Printf("Starting backend service E2E test")
	log.Printf("  Namespace: %s", *namespace)
	log.Printf("  Image URI: %s", *imageURI)
	log.Printf("  Timeout: %s", *timeout)

	// Create Kubernetes client
	config, err := clientcmd.BuildConfigFromFlags("", clientcmd.RecommendedHomeFile)
	if err != nil {
		log.Printf("Could not load kubeconfig: %v", err)
		log.Fatal("Failed to create Kubernetes config")
	}

	clientset, err := kubernetes.NewForConfig(config)
	if err != nil {
		log.Fatalf("Failed to create Kubernetes client: %v", err)
	}

	ctx, cancel := context.WithTimeout(context.Background(), *timeout)
	defer cancel()

	// Step 1: Wait for deployments to be ready
	log.Println("")
	log.Println("Step 1: Waiting for deployments to be ready...")
	if err := waitForDeployment(ctx, clientset, *namespace, "hello-eksauto-backend-backend", 2); err != nil {
		log.Fatalf("Backend deployment not ready: %v", err)
	}
	log.Println("Backend deployment ready (2 replicas)")

	if err := waitForDeployment(ctx, clientset, *namespace, "hello-eksauto-backend-frontend", 1); err != nil {
		log.Fatalf("Frontend deployment not ready: %v", err)
	}
	log.Println("Frontend deployment ready (1 replica)")

	// Step 2: Create test runner Job
	log.Println("")
	log.Println("Step 2: Creating test runner Job...")

	jobName := fmt.Sprintf("hello-eksauto-backend-test-%d", time.Now().Unix())

	job := &batchv1.Job{
		ObjectMeta: metav1.ObjectMeta{
			Name:      jobName,
			Namespace: *namespace,
			Labels: map[string]string{
				"app.kubernetes.io/name":      "hello-eksauto-backend",
				"app.kubernetes.io/component": "test",
				"app.kubernetes.io/part-of":   "hello-eksauto",
			},
		},
		Spec: batchv1.JobSpec{
			BackoffLimit:            int32Ptr(0),
			TTLSecondsAfterFinished: int32Ptr(300), // Clean up after 5 minutes
			Template: corev1.PodTemplateSpec{
				ObjectMeta: metav1.ObjectMeta{
					Labels: map[string]string{
						"app.kubernetes.io/name":      "hello-eksauto-backend",
						"app.kubernetes.io/component": "test",
						"app.kubernetes.io/part-of":   "hello-eksauto",
					},
				},
				Spec: corev1.PodSpec{
					ServiceAccountName: "hello-eksauto-backend-sa",
					RestartPolicy:      corev1.RestartPolicyNever,
					Containers: []corev1.Container{
						{
							Name:  "testrunner",
							Image: *imageURI,
							Env: []corev1.EnvVar{
								{
									// Use the frontend ClusterIP service via DNS
									Name:  "FRONTEND_URL",
									Value: "http://hello-eksauto-backend-frontend-svc:8080",
								},
								{
									Name:  "REQUEST_COUNT",
									Value: "20",
								},
							},
						},
					},
				},
			},
		},
	}

	log.Printf("Creating job %s...", jobName)
	createdJob, err := clientset.BatchV1().Jobs(*namespace).Create(ctx, job, metav1.CreateOptions{})
	if err != nil {
		log.Fatalf("Failed to create job: %v", err)
	}
	log.Printf("Job created: %s", createdJob.Name)

	// Step 3: Wait for job completion
	log.Println("")
	log.Println("Step 3: Waiting for job completion...")

	var completedJob *batchv1.Job
	for {
		select {
		case <-ctx.Done():
			logJobDebugInfo(clientset, *namespace, jobName)
			log.Fatalf("Timeout waiting for job completion")
		default:
		}

		job, err := clientset.BatchV1().Jobs(*namespace).Get(ctx, jobName, metav1.GetOptions{})
		if err != nil {
			log.Printf("Error getting job status: %v", err)
			time.Sleep(2 * time.Second)
			continue
		}

		log.Printf("Job status: Active=%d, Succeeded=%d, Failed=%d",
			job.Status.Active, job.Status.Succeeded, job.Status.Failed)

		if job.Status.Succeeded > 0 {
			log.Printf("Job completed successfully!")
			completedJob = job
			break
		}

		if job.Status.Failed > 0 {
			logJobDebugInfo(clientset, *namespace, jobName)
			log.Fatalf("Job failed!")
		}

		time.Sleep(2 * time.Second)
	}

	// Step 4: Get pod logs
	log.Println("")
	log.Println("Step 4: Fetching test results...")

	pods, err := clientset.CoreV1().Pods(*namespace).List(ctx, metav1.ListOptions{
		LabelSelector: fmt.Sprintf("job-name=%s", jobName),
	})
	if err != nil {
		log.Printf("Warning: Failed to list pods: %v", err)
	} else if len(pods.Items) > 0 {
		pod := pods.Items[0]
		log.Printf("Pod: %s (Phase: %s, Node: %s)", pod.Name, pod.Status.Phase, pod.Spec.NodeName)

		// Retry log fetching with exponential backoff for TLS errors
		var logs string
		var logErr error
		maxRetries := 5
		for attempt := 1; attempt <= maxRetries; attempt++ {
			logs, logErr = getPodLogs(clientset, *namespace, pod.Name, "testrunner")
			if logErr == nil {
				break
			}
			if strings.Contains(logErr.Error(), "tls: internal error") {
				waitTime := time.Duration(attempt*2) * time.Second
				log.Printf("Attempt %d/%d: TLS error (kubelet cert may not be ready), retrying in %v...", attempt, maxRetries, waitTime)
				time.Sleep(waitTime)
			} else {
				break
			}
		}

		if logErr != nil {
			if strings.Contains(logErr.Error(), "tls: internal error") {
				log.Fatalf("Failed to get pod logs after %d attempts due to kubelet TLS error: %v", maxRetries, logErr)
			}
			log.Fatalf("Failed to get pod logs: %v", logErr)
		}

		log.Printf("")
		log.Printf("=== Test Runner Logs ===")
		fmt.Println(logs)
		log.Printf("========================")
		log.Printf("")

		// Verify test passed
		if !strings.Contains(logs, "E2E TEST PASSED") {
			log.Fatal("Test failed: Expected 'E2E TEST PASSED' in output")
		}
	}

	// Step 5: Clean up job
	log.Printf("Step 5: Cleaning up job %s...", jobName)
	propagationPolicy := metav1.DeletePropagationForeground
	err = clientset.BatchV1().Jobs(*namespace).Delete(ctx, jobName, metav1.DeleteOptions{
		PropagationPolicy: &propagationPolicy,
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
	log.Printf("Duration: %s", completedJob.Status.CompletionTime.Sub(completedJob.Status.StartTime.Time))
}

func int32Ptr(i int32) *int32 {
	return &i
}

func waitForDeployment(ctx context.Context, clientset *kubernetes.Clientset, namespace, name string, minReplicas int32) error {
	for {
		select {
		case <-ctx.Done():
			return ctx.Err()
		default:
		}

		dep, err := clientset.AppsV1().Deployments(namespace).Get(ctx, name, metav1.GetOptions{})
		if err != nil {
			if strings.Contains(err.Error(), "x509") || strings.Contains(err.Error(), "tls") {
				log.Printf("TLS error, retrying: %v", err)
				time.Sleep(5 * time.Second)
				continue
			}
			return err
		}

		log.Printf("  Deployment %s: Ready=%d/%d", name, dep.Status.ReadyReplicas, minReplicas)
		if dep.Status.ReadyReplicas >= minReplicas {
			return nil
		}
		time.Sleep(5 * time.Second)
	}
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

func logJobDebugInfo(clientset *kubernetes.Clientset, namespace, jobName string) {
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
			logs, err := getPodLogs(clientset, namespace, pod.Name, "testrunner")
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

	log.Printf("==================")
	log.Printf("")
}

func init() {
	// Use kubeconfig from environment if set
	if kubeconfig := os.Getenv("KUBECONFIG"); kubeconfig != "" {
		// Already set, nothing to do
	}
}
