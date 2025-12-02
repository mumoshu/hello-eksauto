# Build stage
FROM golang:1.25.4-alpine AS builder

WORKDIR /app

# Copy go mod file
COPY go.mod ./
RUN go mod download

# Copy source code
COPY . .

# Build the binary
RUN CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -a -installsuffix cgo -o /go-app .

# Run stage
FROM alpine:latest

WORKDIR /root/

# Copy the binary from builder
COPY --from=builder /go-app .

# Run the binary
CMD ["./go-app"]
