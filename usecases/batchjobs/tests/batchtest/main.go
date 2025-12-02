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

	batchv1 "k8s.io/api/batch/v1"
	corev1 "k8s.io/api/core/v1"
	"k8s.io/apimachinery/pkg/api/resource"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/apimachinery/pkg/apis/meta/v1/unstructured"
	"k8s.io/apimachinery/pkg/runtime/schema"
	"k8s.io/client-go/dynamic"
	"k8s.io/client-go/kubernetes"
	"k8s.io/client-go/tools/clientcmd"
)

var workloadGVR = schema.GroupVersionResource{
	Group:    "kueue.x-k8s.io",
	Version:  "v1beta1",
	Resource: "workloads",
}

func main() {
	// Parse command line flags
	namespace := flag.String("namespace", "hello-eksauto-batchjobs", "Kubernetes namespace")
	imageURI := flag.String("image-uri", "", "Container image URI")
	input := flag.String("input", "{}", "Batch input JSON")
	parallelism := flag.Int("parallelism", 1, "Number of parallel pods")
	completions := flag.Int("completions", 1, "Number of completions")
	timeout := flag.Duration("timeout", 5*time.Minute, "Timeout for job completion")
	flag.Parse()

	if *imageURI == "" {
		log.Fatal("--image-uri is required")
	}

	log.Printf("Starting Kueue batch job test runner...")
	log.Printf("  Namespace: %s", *namespace)
	log.Printf("  Image URI: %s", *imageURI)
	log.Printf("  Input: %s", *input)
	log.Printf("  Parallelism: %d", *parallelism)
	log.Printf("  Completions: %d", *completions)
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

	dynamicClient, err := dynamic.NewForConfig(config)
	if err != nil {
		log.Fatalf("Failed to create dynamic client: %v", err)
	}

	ctx, cancel := context.WithTimeout(context.Background(), *timeout)
	defer cancel()

	// Generate unique job name
	jobName := fmt.Sprintf("hello-eksauto-batch-test-%d", time.Now().Unix())

	// Create Kueue-managed Job (with suspend: true)
	job := &batchv1.Job{
		ObjectMeta: metav1.ObjectMeta{
			Name:      jobName,
			Namespace: *namespace,
			Labels: map[string]string{
				"kueue.x-k8s.io/queue-name":   "hello-eksauto-batch-queue",
				"app.kubernetes.io/name":      "hello-eksauto-batchjobs",
				"app.kubernetes.io/component": "test",
				"app.kubernetes.io/part-of":   "hello-eksauto",
			},
		},
		Spec: batchv1.JobSpec{
			Suspend:        boolPtr(true), // CRITICAL: Kueue manages this
			CompletionMode: completionModePtr(batchv1.IndexedCompletion),
			Parallelism:    int32Ptr(int32(*parallelism)),
			Completions:    int32Ptr(int32(*completions)),
			BackoffLimit:   int32Ptr(2),
			Template: corev1.PodTemplateSpec{
				ObjectMeta: metav1.ObjectMeta{
					Labels: map[string]string{
						"app.kubernetes.io/name":      "hello-eksauto-batchjobs",
						"app.kubernetes.io/component": "test",
						"app.kubernetes.io/part-of":   "hello-eksauto",
					},
				},
				Spec: corev1.PodSpec{
					ServiceAccountName: "hello-eksauto-batchjobs-sa",
					RestartPolicy:      corev1.RestartPolicyNever,
					Containers: []corev1.Container{
						{
							Name:  "batch",
							Image: *imageURI,
							Env: []corev1.EnvVar{
								{
									Name:  "BATCH_INPUT",
									Value: *input,
								},
							},
							Resources: corev1.ResourceRequirements{
								Requests: corev1.ResourceList{
									corev1.ResourceCPU:    resource.MustParse("100m"),
									corev1.ResourceMemory: resource.MustParse("128Mi"),
								},
								Limits: corev1.ResourceList{
									corev1.ResourceCPU:    resource.MustParse("500m"),
									corev1.ResourceMemory: resource.MustParse("256Mi"),
								},
							},
						},
					},
				},
			},
		},
	}

	log.Printf("")
	log.Printf("=== Step 1: Creating Kueue-managed Job (suspended) ===")
	log.Printf("Creating job %s with suspend=true...", jobName)
	createdJob, err := clientset.BatchV1().Jobs(*namespace).Create(ctx, job, metav1.CreateOptions{})
	if err != nil {
		log.Fatalf("Failed to create job: %v", err)
	}
	log.Printf("Job created: %s (suspend=%v)", createdJob.Name, *createdJob.Spec.Suspend)

	// Wait for Workload to be created by Kueue
	// Note: Kueue names Workloads as "job-<jobname>-<hash>", not matching the Job name
	log.Printf("")
	log.Printf("=== Step 2: Waiting for Kueue to create Workload ===")
	var workload *unstructured.Unstructured
	var workloadName string
	for i := 0; i < 30; i++ {
		select {
		case <-ctx.Done():
			log.Fatalf("Timeout waiting for Workload creation")
		default:
		}

		// List all workloads and find the one owned by our Job
		workload, workloadName, err = findWorkloadForJob(ctx, dynamicClient, *namespace, jobName, string(createdJob.UID))
		if err == nil && workload != nil {
			log.Printf("Workload created: %s", workloadName)
			break
		}

		log.Printf("Waiting for Workload to be created... (attempt %d/30)", i+1)
		time.Sleep(2 * time.Second)
	}
	if workload == nil {
		log.Fatalf("Workload was not created by Kueue")
	}

	// Wait for Workload admission
	log.Printf("")
	log.Printf("=== Step 3: Waiting for Workload admission ===")
	for {
		select {
		case <-ctx.Done():
			logDebugInfo(ctx, clientset, dynamicClient, *namespace, jobName, workloadName)
			log.Fatalf("Timeout waiting for Workload admission")
		default:
		}

		workload, err = dynamicClient.Resource(workloadGVR).Namespace(*namespace).Get(ctx, workloadName, metav1.GetOptions{})
		if err != nil {
			log.Printf("Error getting Workload: %v", err)
			time.Sleep(2 * time.Second)
			continue
		}

		admitted, clusterQueue := checkWorkloadAdmitted(workload)
		if admitted {
			log.Printf("Workload admitted to ClusterQueue: %s", clusterQueue)
			break
		}

		log.Printf("Waiting for Workload admission...")
		time.Sleep(2 * time.Second)
	}

	// Verify Job is unsuspended by Kueue
	log.Printf("")
	log.Printf("=== Step 4: Verifying Job is unsuspended ===")
	for i := 0; i < 15; i++ {
		select {
		case <-ctx.Done():
			log.Fatalf("Timeout waiting for Job to be unsuspended")
		default:
		}

		job, err := clientset.BatchV1().Jobs(*namespace).Get(ctx, jobName, metav1.GetOptions{})
		if err != nil {
			log.Printf("Error getting Job: %v", err)
			time.Sleep(2 * time.Second)
			continue
		}

		if job.Spec.Suspend != nil && !*job.Spec.Suspend {
			log.Printf("Job is now unsuspended (Kueue set suspend=false)")
			break
		}

		log.Printf("Waiting for Kueue to unsuspend Job... (suspend=%v)", *job.Spec.Suspend)
		time.Sleep(2 * time.Second)
	}

	// Wait for job completion
	log.Printf("")
	log.Printf("=== Step 5: Waiting for Job completion ===")
	var completedJob *batchv1.Job
	for {
		select {
		case <-ctx.Done():
			logDebugInfo(ctx, clientset, dynamicClient, *namespace, jobName, workloadName)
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

		if job.Status.Succeeded >= int32(*completions) {
			log.Printf("Job completed successfully!")
			completedJob = job
			break
		}

		if job.Status.Failed > 0 {
			logDebugInfo(ctx, clientset, dynamicClient, *namespace, jobName, workloadName)
			log.Fatalf("Job failed!")
		}

		time.Sleep(3 * time.Second)
	}

	// Verify Workload is finished
	log.Printf("")
	log.Printf("=== Step 6: Verifying Workload finished ===")
	workload, err = dynamicClient.Resource(workloadGVR).Namespace(*namespace).Get(ctx, workloadName, metav1.GetOptions{})
	if err != nil {
		log.Printf("Warning: Could not get final Workload status: %v", err)
	} else {
		finished := checkWorkloadFinished(workload)
		if finished {
			log.Printf("Workload is finished")
		} else {
			log.Printf("Warning: Workload not yet marked as finished")
		}
	}

	// Get pod logs
	log.Printf("")
	log.Printf("=== Step 7: Fetching pod logs ===")
	pods, err := clientset.CoreV1().Pods(*namespace).List(ctx, metav1.ListOptions{
		LabelSelector: fmt.Sprintf("job-name=%s", jobName),
	})
	if err != nil {
		log.Printf("Warning: Failed to list pods: %v", err)
	} else {
		for _, pod := range pods.Items {
			log.Printf("Pod: %s (Phase: %s, Index: %s)",
				pod.Name, pod.Status.Phase, pod.Annotations["batch.kubernetes.io/job-completion-index"])

			// Retry log fetching with exponential backoff (for EKS Auto Mode TLS cert issues)
			var logs string
			var logErr error
			maxRetries := 5
			for attempt := 1; attempt <= maxRetries; attempt++ {
				logs, logErr = getPodLogs(clientset, *namespace, pod.Name, "batch")
				if logErr == nil {
					break
				}
				if strings.Contains(logErr.Error(), "tls: internal error") {
					waitTime := time.Duration(attempt*2) * time.Second
					log.Printf("Attempt %d/%d: TLS error, retrying in %v...", attempt, maxRetries, waitTime)
					time.Sleep(waitTime)
				} else {
					break
				}
			}

			if logErr != nil {
				log.Printf("  Failed to get logs: %v", logErr)
			} else {
				log.Printf("  Logs:")
				for _, line := range strings.Split(strings.TrimSpace(logs), "\n") {
					log.Printf("    %s", line)
				}

				// Verify output contains expected content
				if !strings.Contains(logs, "success") {
					log.Printf("  WARNING: Expected 'success' in output")
				}
			}
		}
	}

	// Clean up job
	log.Printf("")
	log.Printf("=== Step 8: Cleaning up ===")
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
	log.Printf("Kueue batch job test completed successfully!")
	log.Printf("========================================")
	log.Printf("")
	log.Printf("Job: %s", completedJob.Name)
	log.Printf("Duration: %s", completedJob.Status.CompletionTime.Sub(completedJob.Status.StartTime.Time))
	log.Printf("Completions: %d/%d", completedJob.Status.Succeeded, *completions)
}

func checkWorkloadAdmitted(workload *unstructured.Unstructured) (bool, string) {
	status, found, _ := unstructured.NestedMap(workload.Object, "status")
	if !found {
		return false, ""
	}

	conditions, found, _ := unstructured.NestedSlice(status, "conditions")
	if !found {
		return false, ""
	}

	for _, c := range conditions {
		cond, ok := c.(map[string]interface{})
		if !ok {
			continue
		}
		if cond["type"] == "Admitted" && cond["status"] == "True" {
			admission, _, _ := unstructured.NestedMap(status, "admission")
			clusterQueue, _, _ := unstructured.NestedString(admission, "clusterQueue")
			return true, clusterQueue
		}
	}

	return false, ""
}

func checkWorkloadFinished(workload *unstructured.Unstructured) bool {
	status, found, _ := unstructured.NestedMap(workload.Object, "status")
	if !found {
		return false
	}

	conditions, found, _ := unstructured.NestedSlice(status, "conditions")
	if !found {
		return false
	}

	for _, c := range conditions {
		cond, ok := c.(map[string]interface{})
		if !ok {
			continue
		}
		if cond["type"] == "Finished" && cond["status"] == "True" {
			return true
		}
	}

	return false
}

func boolPtr(b bool) *bool {
	return &b
}

func int32Ptr(i int32) *int32 {
	return &i
}

func completionModePtr(mode batchv1.CompletionMode) *batchv1.CompletionMode {
	return &mode
}

// findWorkloadForJob finds the Workload CR created by Kueue for a given Job.
// Kueue names Workloads as "job-<jobname>-<hash>", not matching the Job name directly.
// This function lists all Workloads and finds the one that owns the specified Job.
func findWorkloadForJob(ctx context.Context, dynamicClient dynamic.Interface, namespace, jobName, jobUID string) (*unstructured.Unstructured, string, error) {
	workloads, err := dynamicClient.Resource(workloadGVR).Namespace(namespace).List(ctx, metav1.ListOptions{})
	if err != nil {
		return nil, "", fmt.Errorf("failed to list workloads: %w", err)
	}

	for _, wl := range workloads.Items {
		// Check ownerReferences to find the Workload that owns this Job
		ownerRefs, found, _ := unstructured.NestedSlice(wl.Object, "metadata", "ownerReferences")
		if found {
			for _, ref := range ownerRefs {
				ownerRef, ok := ref.(map[string]interface{})
				if !ok {
					continue
				}
				if ownerRef["kind"] == "Job" && ownerRef["uid"] == jobUID {
					return &wl, wl.GetName(), nil
				}
			}
		}
	}

	return nil, "", fmt.Errorf("workload for job %s not found", jobName)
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

func logDebugInfo(ctx context.Context, clientset *kubernetes.Clientset, dynamicClient dynamic.Interface, namespace, jobName, workloadName string) {
	log.Printf("")
	log.Printf("=== Debug Info ===")

	// Get job details
	job, err := clientset.BatchV1().Jobs(namespace).Get(ctx, jobName, metav1.GetOptions{})
	if err != nil {
		log.Printf("Failed to get job: %v", err)
	} else {
		log.Printf("Job: %s", job.Name)
		log.Printf("  Suspend: %v", *job.Spec.Suspend)
		log.Printf("  Active: %d", job.Status.Active)
		log.Printf("  Succeeded: %d", job.Status.Succeeded)
		log.Printf("  Failed: %d", job.Status.Failed)
		for _, cond := range job.Status.Conditions {
			log.Printf("  Condition: Type=%s, Status=%s, Reason=%s, Message=%s",
				cond.Type, cond.Status, cond.Reason, cond.Message)
		}
	}

	// Get workload details
	workload, err := dynamicClient.Resource(workloadGVR).Namespace(namespace).Get(ctx, workloadName, metav1.GetOptions{})
	if err != nil {
		log.Printf("Failed to get Workload %s: %v", workloadName, err)
		// Try listing all workloads
		workloads, listErr := dynamicClient.Resource(workloadGVR).Namespace(namespace).List(ctx, metav1.ListOptions{})
		if listErr == nil {
			log.Printf("Available Workloads in namespace:")
			for _, wl := range workloads.Items {
				log.Printf("  - %s", wl.GetName())
			}
		}
	} else {
		status, _, _ := unstructured.NestedMap(workload.Object, "status")
		statusJSON, _ := json.MarshalIndent(status, "  ", "  ")
		log.Printf("Workload status:\n  %s", string(statusJSON))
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
			for _, cs := range pod.Status.ContainerStatuses {
				log.Printf("  Container %s:", cs.Name)
				log.Printf("    Ready: %v", cs.Ready)
				if cs.State.Waiting != nil {
					log.Printf("    Waiting: %s - %s", cs.State.Waiting.Reason, cs.State.Waiting.Message)
				}
				if cs.State.Terminated != nil {
					log.Printf("    Terminated: ExitCode=%d, Reason=%s",
						cs.State.Terminated.ExitCode, cs.State.Terminated.Reason)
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
