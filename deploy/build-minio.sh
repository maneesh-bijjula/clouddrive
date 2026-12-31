#!/bin/sh
set -eu
# Keep the upstream storage format and rebuild with patched dependency versions.
module=github.com/minio/minio@v0.0.0-20251015172955-9e49d5e7a648
go mod download "$module"
cp -R "$(go env GOMODCACHE)/$module" /build
cd /build
chmod u+w . go.mod go.sum
go get \
  filippo.io/edwards25519@v1.1.1 github.com/Azure/go-ntlmssp@v0.1.1 \
  github.com/apache/thrift@v0.24.0 github.com/buger/jsonparser@v1.1.2 \
  github.com/eclipse/paho.mqtt.golang@v1.5.1 github.com/go-jose/go-jose/v4@v4.1.6 \
  github.com/go-openapi/swag/yamlutils@v0.27.1 \
  github.com/klauspost/compress@v1.20.2 github.com/prometheus/prometheus@v0.311.3 \
  github.com/rabbitmq/amqp091-go@v1.14.0 go.mongodb.org/mongo-driver@v1.17.7 \
  go.opentelemetry.io/otel/sdk@v1.47.0 golang.org/x/net@v0.65.0 \
  google.golang.org/grpc@v1.86.0
go build -mod=mod -trimpath -ldflags="-s -w" -o /go/bin/minio .
