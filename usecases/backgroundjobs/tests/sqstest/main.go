package main

import (
	"bytes"
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"log"
	"os"
	"strings"
	"time"

	"github.com/aws/aws-sdk-go-v2/config"
	"github.com/aws/aws-sdk-go-v2/service/sqs"
	"github.com/google/uuid"
	corev1 "k8s.io/api/core/v1"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/client-go/kubernetes"
	"k8s.io/client-go/tools/clientcmd"
)

// JobMessage represents the message structure sent to SQS
type JobMessage struct {
	JobID   string                 `json:"job_id"`
	Action  string                 `json:"action"`
	Payload map[string]interface{} `json:"payload,omitempty"`
}

func main() {
	// Parse command line flags
	queueURL := flag.String("queue-url", "", "SQS queue URL")
	namespace := flag.String("namespace", "hello-eksauto-backgroundjobs", "Kubernetes namespace")
	deploymentName := flag.String("deployment", "hello-eksauto-backgroundjobs-app", "Deployment name")
	timeout := flag.Duration("timeout", 2*time.Minute, "Timeout for test completion")
	flag.Parse()

	if *queueURL == "" {
		log.Fatal("--queue-url is required")
	}

	log.Printf("Starting SQS test runner...")
	log.Printf("  Queue URL: %s", *queueURL)
	log.Printf("  Namespace: %s", *namespace)
	log.Printf("  Deployment: %s", *deploymentName)
	log.Printf("  Timeout: %s", *timeout)

	// Create Kubernetes client
	k8sConfig, err := clientcmd.BuildConfigFromFlags("", clientcmd.RecommendedHomeFile)
	if err != nil {
		log.Printf("Could not load kubeconfig, trying in-cluster config: %v", err)
		log.Fatal("Failed to create Kubernetes config")
	}

	clientset, err := kubernetes.NewForConfig(k8sConfig)
	if err != nil {
		log.Fatalf("Failed to create Kubernetes client: %v", err)
	}

	// Create AWS SQS client
	ctx, cancel := context.WithTimeout(context.Background(), *timeout)
	defer cancel()

	awsCfg, err := config.LoadDefaultConfig(ctx)
	if err != nil {
		log.Fatalf("Failed to load AWS config: %v", err)
	}

	sqsClient := sqs.NewFromConfig(awsCfg)

	// Generate unique job ID
	jobID := uuid.New().String()
	log.Printf("Generated test job ID: %s", jobID)

	// Create test message
	testMsg := JobMessage{
		JobID:  jobID,
		Action: "test",
		Payload: map[string]interface{}{
			"timestamp": time.Now().Format(time.RFC3339),
			"test":      true,
		},
	}

	msgBytes, err := json.Marshal(testMsg)
	if err != nil {
		log.Fatalf("Failed to marshal test message: %v", err)
	}

	// Wait for deployment to have ready pods
	log.Printf("Waiting for deployment to have ready pods...")
	if err := waitForDeploymentReady(ctx, clientset, *namespace, *deploymentName); err != nil {
		log.Fatalf("Deployment not ready: %v", err)
	}

	// Send message to SQS
	log.Printf("Sending test message to SQS...")
	msgBody := string(msgBytes)
	_, err = sqsClient.SendMessage(ctx, &sqs.SendMessageInput{
		QueueUrl:    queueURL,
		MessageBody: &msgBody,
	})
	if err != nil {
		log.Fatalf("Failed to send message to SQS: %v", err)
	}
	log.Printf("Message sent successfully")

	// Poll pod logs to verify processing
	log.Printf("Polling pod logs to verify message processing...")
	if err := verifyMessageProcessed(ctx, clientset, *namespace, *deploymentName, jobID); err != nil {
		logDeploymentDebugInfo(clientset, *namespace, *deploymentName)
		log.Fatalf("Failed to verify message processing: %v", err)
	}

	log.Printf("")
	log.Printf("========================================")
	log.Printf("Test completed successfully!")
	log.Printf("========================================")
	log.Printf("")
	log.Printf("Job ID: %s", jobID)
	log.Printf("Action: test")
}

func waitForDeploymentReady(ctx context.Context, clientset *kubernetes.Clientset, namespace, deploymentName string) error {
	for {
		select {
		case <-ctx.Done():
			return fmt.Errorf("timeout waiting for deployment to be ready")
		default:
		}

		deployment, err := clientset.AppsV1().Deployments(namespace).Get(ctx, deploymentName, metav1.GetOptions{})
		if err != nil {
			log.Printf("Error getting deployment: %v", err)
			time.Sleep(2 * time.Second)
			continue
		}

		if deployment.Status.ReadyReplicas > 0 {
			log.Printf("Deployment has %d ready replicas", deployment.Status.ReadyReplicas)
			return nil
		}

		log.Printf("Waiting for deployment... (ready: %d, desired: %d)",
			deployment.Status.ReadyReplicas, *deployment.Spec.Replicas)
		time.Sleep(5 * time.Second)
	}
}

func verifyMessageProcessed(ctx context.Context, clientset *kubernetes.Clientset, namespace, deploymentName, jobID string) error {
	// Get pods for the deployment
	pods, err := clientset.CoreV1().Pods(namespace).List(ctx, metav1.ListOptions{
		LabelSelector: fmt.Sprintf("app.kubernetes.io/name=hello-eksauto-backgroundjobs,app.kubernetes.io/component=worker"),
	})
	if err != nil {
		return fmt.Errorf("failed to list pods: %w", err)
	}

	if len(pods.Items) == 0 {
		return fmt.Errorf("no pods found for deployment")
	}

	pod := pods.Items[0]
	log.Printf("Using pod: %s (Phase: %s, Node: %s)", pod.Name, pod.Status.Phase, pod.Spec.NodeName)

	// Poll logs until we find the job completion message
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
	// on-demand and may still be initializing when we first try to access logs.
	pollInterval := 2 * time.Second
	maxRetries := 5

	for {
		select {
		case <-ctx.Done():
			return fmt.Errorf("timeout waiting for job completion in logs")
		default:
		}

		// Get logs with TLS retry
		var logs string
		var logErr error
		for attempt := 1; attempt <= maxRetries; attempt++ {
			logs, logErr = getPodLogs(clientset, namespace, pod.Name, "worker")
			if logErr == nil {
				break
			}
			if strings.Contains(logErr.Error(), "tls: internal error") {
				waitTime := time.Duration(attempt*2) * time.Second
				log.Printf("Attempt %d/%d: TLS error (kubelet cert may not be ready), retrying in %v...",
					attempt, maxRetries, waitTime)
				time.Sleep(waitTime)
			} else {
				// Non-TLS error, don't retry
				break
			}
		}

		if logErr != nil {
			if strings.Contains(logErr.Error(), "tls: internal error") {
				log.Printf("Warning: TLS error persists after %d attempts, continuing to poll...", maxRetries)
			} else {
				log.Printf("Warning: Failed to get pod logs: %v", logErr)
			}
			time.Sleep(pollInterval)
			continue
		}

		// Check if our job was processed successfully
		if strings.Contains(logs, jobID) && strings.Contains(logs, "status=success") {
			log.Printf("")
			log.Printf("=== Found job completion in logs ===")
			// Print relevant log lines
			for _, line := range strings.Split(logs, "\n") {
				if strings.Contains(line, jobID) {
					log.Printf("  %s", line)
				}
			}
			log.Printf("====================================")
			return nil
		}

		log.Printf("Job not yet processed, continuing to poll...")
		time.Sleep(pollInterval)
	}
}

func getPodLogs(clientset *kubernetes.Clientset, namespace, podName, containerName string) (string, error) {
	req := clientset.CoreV1().Pods(namespace).GetLogs(podName, &corev1.PodLogOptions{
		Container: containerName,
		// Get last 100 lines to avoid fetching too much
		TailLines: int64Ptr(100),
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

func int64Ptr(i int64) *int64 {
	return &i
}

func logDeploymentDebugInfo(clientset *kubernetes.Clientset, namespace, deploymentName string) {
	ctx := context.Background()

	log.Printf("")
	log.Printf("=== Debug Info ===")

	// Get deployment details
	deployment, err := clientset.AppsV1().Deployments(namespace).Get(ctx, deploymentName, metav1.GetOptions{})
	if err != nil {
		log.Printf("Failed to get deployment: %v", err)
	} else {
		log.Printf("Deployment: %s", deployment.Name)
		log.Printf("  Replicas: %d", *deployment.Spec.Replicas)
		log.Printf("  Ready: %d", deployment.Status.ReadyReplicas)
		log.Printf("  Available: %d", deployment.Status.AvailableReplicas)
	}

	// Get pod details
	pods, err := clientset.CoreV1().Pods(namespace).List(ctx, metav1.ListOptions{
		LabelSelector: fmt.Sprintf("app.kubernetes.io/name=hello-eksauto-backgroundjobs,app.kubernetes.io/component=worker"),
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
			logs, err := getPodLogs(clientset, namespace, pod.Name, "worker")
			if err != nil {
				log.Printf("  Failed to get logs: %v", err)
			} else if logs != "" {
				log.Printf("  Last 20 log lines:")
				lines := strings.Split(logs, "\n")
				start := 0
				if len(lines) > 20 {
					start = len(lines) - 20
				}
				for _, line := range lines[start:] {
					if line != "" {
						log.Printf("    %s", line)
					}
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
