package main

import (
	"encoding/json"
	"fmt"
	"log"
	"os"
	"time"
)

// ScheduleInput represents the input JSON structure for scheduled tasks
type ScheduleInput struct {
	TaskName string                 `json:"task_name"`
	Payload  map[string]interface{} `json:"payload,omitempty"`
}

// ScheduleOutput represents the output JSON structure
type ScheduleOutput struct {
	Status    string    `json:"status"`
	TaskName  string    `json:"task_name"`
	Timestamp time.Time `json:"timestamp"`
	Message   string    `json:"message"`
}

func main() {
	log.SetFlags(log.LstdFlags | log.Lmicroseconds)
	log.Println("Scheduled task starting...")

	// Read input from environment variable (optional)
	inputJSON := os.Getenv("SCHEDULE_INPUT")
	var input ScheduleInput

	if inputJSON != "" {
		if err := json.Unmarshal([]byte(inputJSON), &input); err != nil {
			log.Printf("Warning: Could not parse SCHEDULE_INPUT: %v", err)
			// Try to parse as generic map
			var genericInput map[string]interface{}
			if err := json.Unmarshal([]byte(inputJSON), &genericInput); err != nil {
				log.Printf("Warning: Failed to parse SCHEDULE_INPUT as map: %v", err)
			} else {
				input.Payload = genericInput
			}
		}
	} else {
		log.Println("No SCHEDULE_INPUT provided, using defaults.")
		input.TaskName = "default-task"
	}

	log.Printf("Task: %s, Payload: %v", input.TaskName, input.Payload)

	// Simulate work
	log.Println("Executing scheduled task...")
	time.Sleep(2 * time.Second)

	// Create output
	output := ScheduleOutput{
		Status:    "success",
		TaskName:  input.TaskName,
		Timestamp: time.Now(),
		Message:   fmt.Sprintf("Scheduled task '%s' completed successfully", input.TaskName),
	}

	// Output the result as JSON
	outputBytes, err := json.MarshalIndent(output, "", "  ")
	if err != nil {
		log.Fatalf("Error: Failed to marshal output: %v", err)
	}

	fmt.Println("--- Task Output ---")
	fmt.Println(string(outputBytes))
	fmt.Println("-------------------")

	// Print SUCCESS marker for test verification
	log.Printf("Scheduled task completed successfully at %s", time.Now().Format(time.RFC3339))
	fmt.Println("SUCCESS")
}
