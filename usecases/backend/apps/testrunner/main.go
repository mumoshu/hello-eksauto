package main

import (
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"time"
)

// TestResponse matches the frontend's response structure
type TestResponse struct {
	TotalRequests  int            `json:"total_requests"`
	Successful     int            `json:"successful"`
	Failed         int            `json:"failed"`
	UniqueBackends int            `json:"unique_backends"`
	Distribution   map[string]int `json:"distribution"`
	FrontendID     string         `json:"frontend_id"`
	Result         string         `json:"result"`
}

func main() {
	log.SetFlags(log.LstdFlags | log.Lmicroseconds)
	log.Println("=== Backend Service E2E Test Runner ===")
	log.Println("Running inside the cluster to test service-to-service communication")

	// Get frontend URL from environment or use default
	frontendURL := os.Getenv("FRONTEND_URL")
	if frontendURL == "" {
		// Use the ClusterIP service DNS name
		frontendURL = "http://hello-eksauto-backend-frontend-svc:8080"
	}
	log.Printf("Frontend URL: %s", frontendURL)

	// Number of requests to make
	requestCount := 20
	if rc := os.Getenv("REQUEST_COUNT"); rc != "" {
		fmt.Sscanf(rc, "%d", &requestCount)
	}
	log.Printf("Request count: %d", requestCount)

	// Step 1: Wait for frontend to be healthy
	log.Println("")
	log.Println("Step 1: Waiting for frontend to be healthy...")
	client := &http.Client{Timeout: 10 * time.Second}

	healthURL := fmt.Sprintf("%s/health", frontendURL)
	maxRetries := 30
	for i := 0; i < maxRetries; i++ {
		resp, err := client.Get(healthURL)
		if err == nil && resp.StatusCode == http.StatusOK {
			resp.Body.Close()
			log.Println("Frontend is healthy!")
			break
		}
		if resp != nil {
			resp.Body.Close()
		}
		if i == maxRetries-1 {
			log.Fatalf("Frontend not healthy after %d retries: %v", maxRetries, err)
		}
		log.Printf("Waiting for frontend... (attempt %d/%d)", i+1, maxRetries)
		time.Sleep(5 * time.Second)
	}

	// Step 2: Test backend reachability via frontend
	log.Println("")
	log.Println("Step 2: Testing backend reachability via Kubernetes DNS...")

	testURL := fmt.Sprintf("%s/api/test?requests=%d", frontendURL, requestCount)
	log.Printf("Calling: %s", testURL)

	resp, err := client.Get(testURL)
	if err != nil {
		log.Fatalf("Failed to call frontend: %v", err)
	}
	defer resp.Body.Close()

	body, err := io.ReadAll(resp.Body)
	if err != nil {
		log.Fatalf("Failed to read response: %v", err)
	}

	var result TestResponse
	if err := json.Unmarshal(body, &result); err != nil {
		log.Fatalf("Failed to parse response: %v", err)
	}

	// Step 3: Display results
	log.Println("")
	log.Println("Step 3: Test Results")
	log.Println("--------------------")
	log.Printf("Total Requests: %d", result.TotalRequests)
	log.Printf("Successful: %d", result.Successful)
	log.Printf("Failed: %d", result.Failed)
	log.Printf("Unique Backends: %d", result.UniqueBackends)
	log.Printf("Frontend ID: %s", result.FrontendID)
	log.Println("")
	log.Println("Load Distribution:")
	for backendID, count := range result.Distribution {
		pct := float64(count) / float64(result.Successful) * 100
		log.Printf("  %s: %d requests (%.1f%%)", backendID, count, pct)
	}

	// Step 4: Verify success criteria
	log.Println("")
	log.Println("Step 4: Verification")
	log.Println("--------------------")

	success := true

	// Check unique backends (load balancing)
	if result.UniqueBackends >= 2 {
		log.Printf("[PASS] Load balancing verified: %d unique backends", result.UniqueBackends)
	} else {
		log.Printf("[FAIL] Load balancing not verified: only %d unique backends (expected >= 2)", result.UniqueBackends)
		success = false
	}

	// Check success rate
	if result.Successful >= 10 {
		log.Printf("[PASS] Success rate: %d/%d requests succeeded", result.Successful, result.TotalRequests)
	} else {
		log.Printf("[FAIL] Too many failures: only %d/%d requests succeeded", result.Successful, result.TotalRequests)
		success = false
	}

	log.Println("")
	if success {
		log.Println("========================================")
		log.Println("E2E TEST PASSED!")
		log.Println("========================================")
		log.Println("")
		log.Println("Service-to-service communication verified!")
		log.Println("  - Frontend called backend via Kubernetes DNS")
		log.Printf("  - Load balancing distributed requests to %d backends", result.UniqueBackends)
		log.Printf("  - Success rate: %d/%d requests", result.Successful, result.TotalRequests)
		os.Exit(0)
	} else {
		log.Println("========================================")
		log.Println("E2E TEST FAILED!")
		log.Println("========================================")
		os.Exit(1)
	}
}
