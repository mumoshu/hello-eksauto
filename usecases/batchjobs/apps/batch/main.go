package main

import (
	"encoding/json"
	"fmt"
	"log"
	"os"
	"strconv"
	"time"
)

// BatchInput represents the input JSON structure
type BatchInput struct {
	JobID   string `json:"job_id"`
	TaskNum int    `json:"task_num"`
	Data    string `json:"data"`
}

// BatchOutput represents the output JSON structure
type BatchOutput struct {
	Status   string `json:"status"`
	JobID    string `json:"job_id"`
	PodIndex int    `json:"pod_index"`
	Message  string `json:"message"`
}

func main() {
	log.Println("Batch job started.")

	// JOB_COMPLETION_INDEX is auto-injected when completionMode: Indexed
	podIndexStr := os.Getenv("JOB_COMPLETION_INDEX")
	podIndex := 0
	if podIndexStr != "" {
		var err error
		podIndex, err = strconv.Atoi(podIndexStr)
		if err != nil {
			log.Printf("Warning: Failed to parse JOB_COMPLETION_INDEX: %v", err)
		}
	}
	log.Printf("Pod index: %d", podIndex)

	// Get batch input from environment variable
	inputJsonString := os.Getenv("BATCH_INPUT")
	if inputJsonString == "" {
		inputJsonString = "{}"
		log.Println("No BATCH_INPUT provided, using empty object.")
	}

	// Parse the input JSON
	var batchInput BatchInput
	if err := json.Unmarshal([]byte(inputJsonString), &batchInput); err != nil {
		log.Printf("Warning: Failed to parse BATCH_INPUT: %v", err)
	}

	log.Printf("Processing batch job: %s, task: %d", batchInput.JobID, batchInput.TaskNum)
	log.Printf("Pod index %d is processing this workload", podIndex)

	// Simulate batch processing work
	log.Println("Simulating batch processing work...")
	time.Sleep(5 * time.Second)

	// Output the result
	output := BatchOutput{
		Status:   "success",
		JobID:    batchInput.JobID,
		PodIndex: podIndex,
		Message:  fmt.Sprintf("Pod %d completed processing for job %s", podIndex, batchInput.JobID),
	}

	outputBytes, err := json.MarshalIndent(output, "", "  ")
	if err != nil {
		log.Fatalf("Error: Failed to marshal output: %v", err)
	}

	fmt.Println("--- Batch Output ---")
	fmt.Println(string(outputBytes))
	fmt.Println("--------------------")

	log.Println("Batch job completed successfully.")
}
