package main

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"
)

var (
	serverID   string
	backendURL string
)

func init() {
	var err error
	serverID, err = os.Hostname()
	if err != nil {
		serverID = "unknown"
	}
	// Backend service DNS name (Kubernetes Service)
	backendURL = os.Getenv("BACKEND_URL")
	if backendURL == "" {
		backendURL = "http://hello-eksauto-backend-svc:8080"
	}
}

// TestResponse represents the test endpoint response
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
	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}

	mux := http.NewServeMux()
	mux.HandleFunc("/health", healthHandler)
	mux.HandleFunc("/api/test", testHandler)

	server := &http.Server{
		Addr:         ":" + port,
		Handler:      mux,
		ReadTimeout:  60 * time.Second,
		WriteTimeout: 60 * time.Second,
		IdleTimeout:  120 * time.Second,
	}

	sigChan := make(chan os.Signal, 1)
	signal.Notify(sigChan, syscall.SIGINT, syscall.SIGTERM)

	go func() {
		sig := <-sigChan
		log.Printf("Received signal %v, shutting down...", sig)
		ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
		defer cancel()
		server.Shutdown(ctx)
	}()

	log.Printf("Frontend starting on port %s, backend at %s (Server ID: %s)", port, backendURL, serverID)
	if err := server.ListenAndServe(); err != http.ErrServerClosed {
		log.Fatalf("Server error: %v", err)
	}
	log.Println("Server stopped gracefully")
}

func healthHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]string{"status": "healthy", "server_id": serverID})
}

func testHandler(w http.ResponseWriter, r *http.Request) {
	requestCount := 20
	if n := r.URL.Query().Get("requests"); n != "" {
		if parsed, err := strconv.Atoi(n); err == nil && parsed > 0 {
			requestCount = parsed
		}
	}

	log.Printf("Starting test with %d requests to %s", requestCount, backendURL)

	distribution := make(map[string]int)
	successful, failed := 0, 0
	// Disable keep-alive to ensure each request creates a new TCP connection
	// This allows kube-proxy to load balance across different backend pods
	client := &http.Client{
		Timeout: 10 * time.Second,
		Transport: &http.Transport{
			DisableKeepAlives: true,
		},
	}

	for i := 0; i < requestCount; i++ {
		resp, err := client.Post(backendURL+"/api/echo", "application/json",
			strings.NewReader(fmt.Sprintf(`{"request_num":%d,"from":"%s"}`, i, serverID)))
		if err != nil {
			failed++
			log.Printf("Request %d failed: %v", i, err)
			continue
		}
		body, _ := io.ReadAll(resp.Body)
		resp.Body.Close()

		var echo struct {
			ServerID string `json:"server_id"`
		}
		if json.Unmarshal(body, &echo) == nil && echo.ServerID != "" {
			distribution[echo.ServerID]++
			successful++
		} else {
			failed++
		}
	}

	result := fmt.Sprintf("Sent %d requests, %d unique backends responded", requestCount, len(distribution))
	if len(distribution) < 2 && successful > 5 {
		result = "WARNING: Only 1 backend responded (check replica count)"
	}
	if successful == requestCount && len(distribution) >= 2 {
		result = fmt.Sprintf("SUCCESS: Sent %d requests, %d unique backends responded", requestCount, len(distribution))
	}

	log.Printf("Test complete: %s", result)
	for id, count := range distribution {
		pct := float64(count) / float64(successful) * 100
		log.Printf("  %s: %d requests (%.1f%%)", id, count, pct)
	}

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(TestResponse{
		TotalRequests:  requestCount,
		Successful:     successful,
		Failed:         failed,
		UniqueBackends: len(distribution),
		Distribution:   distribution,
		FrontendID:     serverID,
		Result:         result,
	})
}
