package main

import (
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"os"
	"sort"
	"time"
)

// ServerID is unique identifier for this instance
var ServerID string

func init() {
	hostname, err := os.Hostname()
	if err != nil {
		hostname = "unknown"
	}
	ServerID = hostname
}

// HealthResponse represents the health check response
type HealthResponse struct {
	Status   string `json:"status"`
	ServerID string `json:"server_id"`
	Time     string `json:"time"`
}

// EchoResponse represents the echo endpoint response
type EchoResponse struct {
	Message  string `json:"message"`
	ServerID string `json:"server_id"`
	Time     string `json:"time"`
}

// WhoamiResponse represents the whoami endpoint response
type WhoamiResponse struct {
	ServerID string              `json:"server_id"`
	Headers  map[string][]string `json:"headers"`
	Time     string              `json:"time"`
}

func healthHandler(w http.ResponseWriter, r *http.Request) {
	log.Printf("[%s] Health check from %s", ServerID, r.RemoteAddr)

	resp := HealthResponse{
		Status:   "healthy",
		ServerID: ServerID,
		Time:     time.Now().UTC().Format(time.RFC3339),
	}

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(resp)
}

func echoHandler(w http.ResponseWriter, r *http.Request) {
	log.Printf("[%s] Echo request from %s", ServerID, r.RemoteAddr)

	// Get message from query parameter or use default
	message := r.URL.Query().Get("message")
	if message == "" {
		message = "Hello from hello-eksauto-webapi!"
	}

	resp := EchoResponse{
		Message:  message,
		ServerID: ServerID,
		Time:     time.Now().UTC().Format(time.RFC3339),
	}

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(resp)
}

func whoamiHandler(w http.ResponseWriter, r *http.Request) {
	log.Printf("[%s] Whoami request from %s", ServerID, r.RemoteAddr)

	// Copy headers to response (sorted for consistent output)
	headers := make(map[string][]string)
	var headerNames []string
	for name := range r.Header {
		headerNames = append(headerNames, name)
	}
	sort.Strings(headerNames)
	for _, name := range headerNames {
		headers[name] = r.Header[name]
	}

	resp := WhoamiResponse{
		ServerID: ServerID,
		Headers:  headers,
		Time:     time.Now().UTC().Format(time.RFC3339),
	}

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(resp)
}

func main() {
	log.SetFlags(log.LstdFlags | log.Lmicroseconds)
	log.Printf("Starting hello-eksauto-webapi server (ID: %s)", ServerID)

	// Get port from environment or use default
	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}

	// Register handlers
	http.HandleFunc("/health", healthHandler)
	http.HandleFunc("/api/echo", echoHandler)
	http.HandleFunc("/api/whoami", whoamiHandler)

	// Start server
	addr := fmt.Sprintf(":%s", port)
	log.Printf("Listening on %s", addr)
	log.Printf("Endpoints:")
	log.Printf("  GET /health     - Health check (unauthenticated)")
	log.Printf("  GET /api/echo   - Echo endpoint (JWT protected)")
	log.Printf("  GET /api/whoami - Request info (JWT protected)")

	if err := http.ListenAndServe(addr, nil); err != nil {
		log.Fatalf("Server failed: %v", err)
	}
}
