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
	namespace := flag.String("namespace", "hello-eksauto-oneoff", "Kubernetes namespace")
	imageURI := flag.String("image-uri", "", "Container image URI")
	input := flag.String("input", "{}", "Task input JSON")
	timeout := flag.Duration("timeout", 5*time.Minute, "Timeout for job completion")
	flag.Parse()

	if *imageURI == "" {
		log.Fatal("--image-uri is required")
	}

	log.Printf("Starting test runner...")
	log.Printf("  Namespace: %s", *namespace)
	log.Printf("  Image URI: %s", *imageURI)
	log.Printf("  Input: %s", *input)
	log.Printf("  Timeout: %s", *timeout)

	// Create Kubernetes client
	config, err := clientcmd.BuildConfigFromFlags("", clientcmd.RecommendedHomeFile)
	if err != nil {
		// Try in-cluster config
		log.Printf("Could not load kubeconfig, trying in-cluster config: %v", err)
		log.Fatal("Failed to create Kubernetes config")
	}

	clientset, err := kubernetes.NewForConfig(config)
	if err != nil {
		log.Fatalf("Failed to create Kubernetes client: %v", err)
	}

	ctx, cancel := context.WithTimeout(context.Background(), *timeout)
	defer cancel()

	// Generate unique job name
	jobName := fmt.Sprintf("hello-eksauto-oneoff-test-%d", time.Now().Unix())

	// Create Job
	job := &batchv1.Job{
		ObjectMeta: metav1.ObjectMeta{
			Name:      jobName,
			Namespace: *namespace,
			Labels: map[string]string{
				"app.kubernetes.io/name":      "hello-eksauto-oneoff",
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
						"app.kubernetes.io/name":      "hello-eksauto-oneoff",
						"app.kubernetes.io/component": "test",
						"app.kubernetes.io/part-of":   "hello-eksauto",
					},
				},
				Spec: corev1.PodSpec{
					ServiceAccountName: "hello-eksauto-oneoff-sa",
					RestartPolicy:      corev1.RestartPolicyNever,
					Containers: []corev1.Container{
						{
							Name:  "task",
							Image: *imageURI,
							Env: []corev1.EnvVar{
								{
									Name:  "TASK_INPUT",
									Value: *input,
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

	// Wait for job completion
	log.Printf("Waiting for job completion...")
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

	// Get pod logs with retry
	//
	// EKS Auto Mode nodes may need time for kubelet serving certificate to be issued.
	// When a new node joins the cluster, it submits a CSR (Certificate Signing Request)
	// for its kubelet serving certificate. The CSR must be approved and the certificate
	// issued before the API server can establish a TLS connection to the kubelet.
	// This process typically takes 10-20 seconds.
	//
	// If we try to fetch logs before the certificate is ready, we get:
	//   "remote error: tls: internal error"
	//
	// This is especially common with EKS Auto Mode because nodes are provisioned
	// on-demand and short-lived jobs may complete before the certificate is ready.
	log.Printf("Fetching pod logs...")
	pods, err := clientset.CoreV1().Pods(*namespace).List(ctx, metav1.ListOptions{
		LabelSelector: fmt.Sprintf("job-name=%s", jobName),
	})
	if err != nil {
		log.Printf("Warning: Failed to list pods: %v", err)
	} else if len(pods.Items) > 0 {
		pod := pods.Items[0]
		log.Printf("Pod: %s (Phase: %s, Node: %s)", pod.Name, pod.Status.Phase, pod.Spec.NodeName)

		// Retry log fetching with exponential backoff
		// This handles the case where kubelet serving certificate is not yet ready
		var logs string
		var logErr error
		maxRetries := 5
		for attempt := 1; attempt <= maxRetries; attempt++ {
			logs, logErr = getPodLogs(clientset, *namespace, pod.Name, "task")
			if logErr == nil {
				break
			}
			if strings.Contains(logErr.Error(), "tls: internal error") {
				waitTime := time.Duration(attempt*2) * time.Second
				log.Printf("Attempt %d/%d: TLS error (kubelet cert may not be ready), retrying in %v...", attempt, maxRetries, waitTime)
				time.Sleep(waitTime)
			} else {
				// Non-TLS error, don't retry
				break
			}
		}

		if logErr != nil {
			// Only TLS errors are retryable; other errors should fail immediately
			if strings.Contains(logErr.Error(), "tls: internal error") {
				log.Fatalf("Failed to get pod logs after %d attempts due to kubelet TLS error: %v", maxRetries, logErr)
			}
			log.Fatalf("Failed to get pod logs: %v", logErr)
		} else {
			log.Printf("")
			log.Printf("=== Pod Logs ===")
			fmt.Println(logs)
			log.Printf("================")
			log.Printf("")

			// Verify output contains expected content
			if !strings.Contains(logs, "success") {
				log.Fatal("Test failed: Expected 'success' in output")
			}
			if !strings.Contains(logs, "Task Output") {
				log.Fatal("Test failed: Expected 'Task Output' in output")
			}
		}
	}

	// Clean up job
	log.Printf("Cleaning up job %s...", jobName)
	propagationPolicy := metav1.DeletePropagationForeground
	err = clientset.BatchV1().Jobs(*namespace).Delete(ctx, jobName, metav1.DeleteOptions{
		PropagationPolicy: &propagationPolicy,
	})
	if err != nil {
		log.Printf("Warning: Failed to delete job: %v", err)
	}

	log.Printf("")
	log.Printf("========================================")
	log.Printf("Test completed successfully!")
	log.Printf("========================================")
	log.Printf("")
	log.Printf("Job: %s", completedJob.Name)
	log.Printf("Duration: %s", completedJob.Status.CompletionTime.Sub(completedJob.Status.StartTime.Time))
}

func int32Ptr(i int32) *int32 {
	return &i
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
			logs, err := getPodLogs(clientset, namespace, pod.Name, "task")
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
