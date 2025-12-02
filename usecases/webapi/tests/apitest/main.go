package main

import (
	"context"
	"crypto/tls"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// TokenResponse represents OAuth2 token response
type TokenResponse struct {
	AccessToken string `json:"access_token"`
	TokenType   string `json:"token_type"`
	ExpiresIn   int    `json:"expires_in"`
}

// APIResponse represents a generic API response
type APIResponse struct {
	Status   string              `json:"status,omitempty"`
	Message  string              `json:"message,omitempty"`
	ServerID string              `json:"server_id,omitempty"`
	Headers  map[string][]string `json:"headers,omitempty"`
	Time     string              `json:"time,omitempty"`
	Error    string              `json:"error,omitempty"`
}

func main() {
	// Parse command line flags
	albURL := flag.String("alb-url", "", "ALB HTTPS URL")
	tokenURL := flag.String("token-url", "", "Cognito token endpoint URL")
	clientID := flag.String("client-id", "", "Cognito client ID")
	clientSecret := flag.String("client-secret", "", "Cognito client secret")
	scope := flag.String("scope", "", "OAuth2 scope")
	timeout := flag.Duration("timeout", 5*time.Minute, "Test timeout")
	flag.Parse()

	if *albURL == "" || *tokenURL == "" || *clientID == "" || *clientSecret == "" || *scope == "" {
		log.Fatal("All flags are required: --alb-url, --token-url, --client-id, --client-secret, --scope")
	}

	log.SetFlags(log.LstdFlags | log.Lmicroseconds)
	log.Println("=== WebAPI E2E Test Runner ===")
	log.Printf("ALB URL: %s", *albURL)
	log.Printf("Token URL: %s", *tokenURL)
	log.Printf("Client ID: %s", *clientID)
	log.Printf("Scope: %s", *scope)
	log.Printf("Timeout: %s", *timeout)

	ctx, cancel := context.WithTimeout(context.Background(), *timeout)
	defer cancel()

	// HTTP client with TLS skip verify (self-signed cert)
	httpClient := &http.Client{
		Timeout: 30 * time.Second,
		Transport: &http.Transport{
			TLSClientConfig: &tls.Config{
				InsecureSkipVerify: true, // Self-signed certificate
			},
		},
	}

	results := make(map[string]bool)
	var testsPassed, testsFailed int

	// Test 1: Health endpoint (unauthenticated)
	log.Println("")
	log.Println("Test 1: Health endpoint (no authentication)")
	log.Println("--------------------------------------------")
	if testHealthEndpoint(ctx, httpClient, *albURL) {
		results["health"] = true
		testsPassed++
	} else {
		results["health"] = false
		testsFailed++
	}

	// Test 2: API endpoint without token (should return 401)
	log.Println("")
	log.Println("Test 2: API endpoint without token (expect 401)")
	log.Println("------------------------------------------------")
	if testUnauthenticatedRejection(ctx, httpClient, *albURL) {
		results["unauthenticated_rejection"] = true
		testsPassed++
	} else {
		results["unauthenticated_rejection"] = false
		testsFailed++
	}

	// Test 3: Get access token
	log.Println("")
	log.Println("Test 3: Token acquisition via client_credentials")
	log.Println("-------------------------------------------------")
	accessToken, err := getAccessToken(ctx, httpClient, *tokenURL, *clientID, *clientSecret, *scope)
	if err != nil {
		log.Printf("[FAIL] Failed to get access token: %v", err)
		results["token_acquisition"] = false
		testsFailed++
	} else {
		log.Printf("[PASS] Access token acquired (length: %d)", len(accessToken))
		results["token_acquisition"] = true
		testsPassed++
	}

	// Test 4: API echo endpoint with token
	log.Println("")
	log.Println("Test 4: API echo endpoint with JWT token")
	log.Println("-----------------------------------------")
	if accessToken != "" && testAuthenticatedAccess(ctx, httpClient, *albURL, accessToken) {
		results["authenticated_access"] = true
		testsPassed++
	} else {
		results["authenticated_access"] = false
		testsFailed++
	}

	// Test 5: API whoami endpoint with token
	log.Println("")
	log.Println("Test 5: API whoami endpoint with JWT token")
	log.Println("-------------------------------------------")
	if accessToken != "" && testWhoamiEndpoint(ctx, httpClient, *albURL, accessToken) {
		results["whoami"] = true
		testsPassed++
	} else {
		results["whoami"] = false
		testsFailed++
	}

	// Print summary
	log.Println("")
	log.Println("========================================")
	log.Println("Test Summary")
	log.Println("========================================")
	for name, passed := range results {
		status := "PASS"
		if !passed {
			status = "FAIL"
		}
		log.Printf("  [%s] %s", status, name)
	}
	log.Println("")
	log.Printf("Total: %d passed, %d failed", testsPassed, testsFailed)

	if testsFailed > 0 {
		log.Println("")
		log.Println("========================================")
		log.Println("E2E TEST FAILED!")
		log.Println("========================================")
		log.Fatal("Some tests failed")
	}

	log.Println("")
	log.Println("========================================")
	log.Println("E2E TEST PASSED!")
	log.Println("========================================")
}

func testHealthEndpoint(ctx context.Context, client *http.Client, albURL string) bool {
	url := fmt.Sprintf("%s/health", albURL)
	log.Printf("GET %s", url)

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		log.Printf("[FAIL] Failed to create request: %v", err)
		return false
	}

	resp, err := client.Do(req)
	if err != nil {
		log.Printf("[FAIL] Request failed: %v", err)
		return false
	}
	defer resp.Body.Close()

	body, _ := io.ReadAll(resp.Body)
	log.Printf("Status: %d", resp.StatusCode)
	log.Printf("Body: %s", string(body))

	if resp.StatusCode != http.StatusOK {
		log.Printf("[FAIL] Expected status 200, got %d", resp.StatusCode)
		return false
	}

	var apiResp APIResponse
	if err := json.Unmarshal(body, &apiResp); err != nil {
		log.Printf("[FAIL] Failed to parse response: %v", err)
		return false
	}

	if apiResp.Status != "healthy" {
		log.Printf("[FAIL] Expected status 'healthy', got '%s'", apiResp.Status)
		return false
	}

	log.Printf("[PASS] Health check successful (server_id: %s)", apiResp.ServerID)
	return true
}

func testUnauthenticatedRejection(ctx context.Context, client *http.Client, albURL string) bool {
	url := fmt.Sprintf("%s/api/echo", albURL)
	log.Printf("GET %s (no Authorization header)", url)

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		log.Printf("[FAIL] Failed to create request: %v", err)
		return false
	}

	resp, err := client.Do(req)
	if err != nil {
		log.Printf("[FAIL] Request failed: %v", err)
		return false
	}
	defer resp.Body.Close()

	body, _ := io.ReadAll(resp.Body)
	log.Printf("Status: %d", resp.StatusCode)
	log.Printf("Body: %s", string(body))

	if resp.StatusCode != http.StatusUnauthorized {
		log.Printf("[FAIL] Expected status 401, got %d", resp.StatusCode)
		return false
	}

	log.Printf("[PASS] Unauthenticated request correctly rejected with 401")
	return true
}

func getAccessToken(ctx context.Context, client *http.Client, tokenURL, clientID, clientSecret, scope string) (string, error) {
	log.Printf("POST %s", tokenURL)

	data := url.Values{}
	data.Set("grant_type", "client_credentials")
	data.Set("scope", scope)

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, tokenURL, strings.NewReader(data.Encode()))
	if err != nil {
		return "", fmt.Errorf("failed to create request: %w", err)
	}

	req.SetBasicAuth(clientID, clientSecret)
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")

	resp, err := client.Do(req)
	if err != nil {
		return "", fmt.Errorf("request failed: %w", err)
	}
	defer resp.Body.Close()

	body, _ := io.ReadAll(resp.Body)
	log.Printf("Status: %d", resp.StatusCode)

	if resp.StatusCode != http.StatusOK {
		return "", fmt.Errorf("token request failed with status %d: %s", resp.StatusCode, string(body))
	}

	var tokenResp TokenResponse
	if err := json.Unmarshal(body, &tokenResp); err != nil {
		return "", fmt.Errorf("failed to parse token response: %w", err)
	}

	log.Printf("Token type: %s, expires_in: %d", tokenResp.TokenType, tokenResp.ExpiresIn)
	return tokenResp.AccessToken, nil
}

func testAuthenticatedAccess(ctx context.Context, client *http.Client, albURL, token string) bool {
	url := fmt.Sprintf("%s/api/echo?message=HelloJWT", albURL)
	log.Printf("GET %s (with Authorization header)", url)

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		log.Printf("[FAIL] Failed to create request: %v", err)
		return false
	}

	req.Header.Set("Authorization", fmt.Sprintf("Bearer %s", token))

	resp, err := client.Do(req)
	if err != nil {
		log.Printf("[FAIL] Request failed: %v", err)
		return false
	}
	defer resp.Body.Close()

	body, _ := io.ReadAll(resp.Body)
	log.Printf("Status: %d", resp.StatusCode)
	log.Printf("Body: %s", string(body))

	if resp.StatusCode != http.StatusOK {
		log.Printf("[FAIL] Expected status 200, got %d", resp.StatusCode)
		return false
	}

	var apiResp APIResponse
	if err := json.Unmarshal(body, &apiResp); err != nil {
		log.Printf("[FAIL] Failed to parse response: %v", err)
		return false
	}

	if apiResp.Message != "HelloJWT" {
		log.Printf("[FAIL] Expected message 'HelloJWT', got '%s'", apiResp.Message)
		return false
	}

	log.Printf("[PASS] Authenticated request successful (server_id: %s)", apiResp.ServerID)
	return true
}

func testWhoamiEndpoint(ctx context.Context, client *http.Client, albURL, token string) bool {
	url := fmt.Sprintf("%s/api/whoami", albURL)
	log.Printf("GET %s (with Authorization header)", url)

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		log.Printf("[FAIL] Failed to create request: %v", err)
		return false
	}

	req.Header.Set("Authorization", fmt.Sprintf("Bearer %s", token))

	resp, err := client.Do(req)
	if err != nil {
		log.Printf("[FAIL] Request failed: %v", err)
		return false
	}
	defer resp.Body.Close()

	body, _ := io.ReadAll(resp.Body)
	log.Printf("Status: %d", resp.StatusCode)
	log.Printf("Body: %s", string(body))

	if resp.StatusCode != http.StatusOK {
		log.Printf("[FAIL] Expected status 200, got %d", resp.StatusCode)
		return false
	}

	var apiResp APIResponse
	if err := json.Unmarshal(body, &apiResp); err != nil {
		log.Printf("[FAIL] Failed to parse response: %v", err)
		return false
	}

	if apiResp.ServerID == "" {
		log.Printf("[FAIL] Missing server_id in response")
		return false
	}

	log.Printf("[PASS] Whoami request successful (server_id: %s)", apiResp.ServerID)
	return true
}
