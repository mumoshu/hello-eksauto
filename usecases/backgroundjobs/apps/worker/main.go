package main

import (
	"context"
	"encoding/json"
	"log"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/aws/aws-sdk-go-v2/config"
	"github.com/aws/aws-sdk-go-v2/service/sqs"
	"github.com/aws/aws-sdk-go-v2/service/sqs/types"
)

// JobMessage represents the message structure received from SQS
type JobMessage struct {
	JobID   string                 `json:"job_id"`
	Action  string                 `json:"action"`
	Payload map[string]interface{} `json:"payload,omitempty"`
}

func main() {
	log.Println("Background job worker started.")

	// Get SQS queue URL from environment variable
	queueURL := os.Getenv("SQS_QUEUE_URL")
	if queueURL == "" {
		log.Fatal("SQS_QUEUE_URL environment variable is required")
	}
	log.Printf("Queue URL: %s", queueURL)

	// Initialize AWS SDK with default credentials (from EKS Pod Identity)
	ctx := context.Background()
	cfg, err := config.LoadDefaultConfig(ctx)
	if err != nil {
		log.Fatalf("Failed to load AWS config: %v", err)
	}

	client := sqs.NewFromConfig(cfg)

	// Set up graceful shutdown
	sigChan := make(chan os.Signal, 1)
	signal.Notify(sigChan, syscall.SIGINT, syscall.SIGTERM)

	// Create a context that cancels on shutdown signal
	ctx, cancel := context.WithCancel(ctx)
	go func() {
		sig := <-sigChan
		log.Printf("Received signal %v, initiating graceful shutdown...", sig)
		cancel()
	}()

	log.Println("Starting SQS polling loop...")

	// Main polling loop
	for {
		select {
		case <-ctx.Done():
			log.Println("Shutdown signal received, exiting polling loop.")
			log.Println("Background job worker stopped gracefully.")
			return
		default:
			pollAndProcess(ctx, client, queueURL)
		}
	}
}

func pollAndProcess(ctx context.Context, client *sqs.Client, queueURL string) {
	// Long polling with 20 second wait time
	output, err := client.ReceiveMessage(ctx, &sqs.ReceiveMessageInput{
		QueueUrl:            &queueURL,
		MaxNumberOfMessages: 10,
		WaitTimeSeconds:     20,
		VisibilityTimeout:   300, // 5 minutes to process
	})

	if err != nil {
		// Check if context was cancelled
		if ctx.Err() != nil {
			return
		}
		log.Printf("Error receiving messages: %v", err)
		time.Sleep(5 * time.Second) // Back off on error
		return
	}

	if len(output.Messages) == 0 {
		log.Println("No messages received, continuing to poll...")
		return
	}

	log.Printf("Received %d message(s)", len(output.Messages))

	for _, msg := range output.Messages {
		if err := processMessage(ctx, client, queueURL, msg); err != nil {
			log.Printf("Error processing message: %v", err)
			// Message will return to queue after visibility timeout
			continue
		}
	}
}

func processMessage(ctx context.Context, client *sqs.Client, queueURL string, msg types.Message) error {
	// Handle the case where msg is from the slice
	if msg.Body == nil || msg.ReceiptHandle == nil {
		log.Printf("Message has nil body or receipt handle, skipping")
		return nil
	}

	// Parse the message body
	var jobMsg JobMessage
	if err := json.Unmarshal([]byte(*msg.Body), &jobMsg); err != nil {
		log.Printf("Failed to parse message body: %v (body: %s)", err, *msg.Body)
		// Delete malformed messages to avoid infinite retries
		return deleteMessage(ctx, client, queueURL, *msg.ReceiptHandle)
	}

	log.Printf("Processing job: job_id=%s, action=%s", jobMsg.JobID, jobMsg.Action)

	// Process the job based on action
	startTime := time.Now()
	if err := executeJob(jobMsg); err != nil {
		log.Printf("Job failed: job_id=%s, error=%v", jobMsg.JobID, err)
		// Return error to leave message in queue (will go to DLQ after max retries)
		return err
	}

	duration := time.Since(startTime)
	log.Printf("Job completed successfully: job_id=%s, action=%s, duration=%v, status=success",
		jobMsg.JobID, jobMsg.Action, duration)

	// Delete the message on success
	return deleteMessage(ctx, client, queueURL, *msg.ReceiptHandle)
}

func executeJob(job JobMessage) error {
	// Simulate job processing based on action
	switch job.Action {
	case "test":
		log.Printf("Executing test action for job_id=%s", job.JobID)
		// Simulate some work
		time.Sleep(100 * time.Millisecond)
		return nil

	case "process":
		log.Printf("Executing process action for job_id=%s with payload: %v", job.JobID, job.Payload)
		// Simulate processing work
		time.Sleep(500 * time.Millisecond)
		return nil

	default:
		log.Printf("Unknown action '%s' for job_id=%s, treating as success", job.Action, job.JobID)
		return nil
	}
}

func deleteMessage(ctx context.Context, client *sqs.Client, queueURL, receiptHandle string) error {
	_, err := client.DeleteMessage(ctx, &sqs.DeleteMessageInput{
		QueueUrl:      &queueURL,
		ReceiptHandle: &receiptHandle,
	})
	if err != nil {
		log.Printf("Failed to delete message: %v", err)
		return err
	}
	return nil
}
