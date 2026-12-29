#!/usr/bin/env bash
set -euo pipefail
port=${PORT:-10000}
[[ $port =~ ^[1-9][0-9]{0,4}$ ]] && (( port <= 65535 )) || exit 1
run=$(mktemp -d)
export CLOUDDRIVE_DATABASE_URL="postgresql+psycopg://clouddrive@/clouddrive?host=$run"
export CLOUDDRIVE_REDIS_URL="redis+socket://$run/redis.sock"
export CLOUDDRIVE_S3_ENDPOINT=http://127.0.0.1:9000
export CLOUDDRIVE_S3_PUBLIC_ENDPOINT="${RENDER_EXTERNAL_URL:-http://localhost:$port}"
export MINIO_ROOT_USER="$(openssl rand -hex 10)"
export MINIO_ROOT_PASSWORD="$(openssl rand -hex 32)"
export CLOUDDRIVE_S3_ACCESS_KEY="$MINIO_ROOT_USER" CLOUDDRIVE_S3_SECRET_KEY="$MINIO_ROOT_PASSWORD"
export CLOUDDRIVE_MAX_FILE_BYTES=20000000 CLOUDDRIVE_MAX_STORAGE_BYTES_PER_WORKSPACE=50000000
export CLOUDDRIVE_MAX_STORAGE_BYTES_GLOBAL=500000000 CLOUDDRIVE_SIGNED_URL_SECONDS=120
export CLOUDDRIVE_DB_POOL_SIZE=4 CLOUDDRIVE_DB_MAX_OVERFLOW=2 CLOUDDRIVE_MAX_API_INFLIGHT=12
export CLOUDDRIVE_MAX_ACTIVE_UPLOADS_PER_WORKSPACE=3 CLOUDDRIVE_MAX_ACTIVE_UPLOADS_GLOBAL=20
export CLOUDDRIVE_BROWSER_ACTIVE_FILES=2 CLOUDDRIVE_BROWSER_GLOBAL_PARTS=2
export CLOUDDRIVE_BROWSER_PARTS_PER_FILE=1 CLOUDDRIVE_BROWSER_HASH_WORKERS=1
export DEMO_DIR="$run"

shutdown() {
  trap - EXIT INT TERM
  for pid in "${edge:-}" "${api:-}" "${worker:-}" "${store:-}" "${broker:-}" "${db:-}"; do
    [[ -n $pid ]] || continue
    kill -TERM "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  done
}
trap shutdown EXIT
trap 'exit 0' TERM INT

postgres -D /home/app/pg -k "$run" -c listen_addresses="" -c shared_buffers=16MB \
  -c max_connections=20 -c work_mem=1MB -c jit=off &
db=$!
redis-server --port 0 --unixsocket "$run/redis.sock" --unixsocketperm 600 \
  --save '' --appendonly no --maxmemory 20mb --dir "$run" &
broker=$!
MINIO_BROWSER=off GOMEMLIMIT=115MiB GOMAXPROCS=1 MINIO_API_REQUESTS_MAX=8 \
  minio server --quiet --address 127.0.0.1:9000 "$run/objects" &
store=$!

wait_http() {
  curl -fsS --max-time 8 --retry 90 --retry-delay 1 --retry-all-errors \
    --retry-max-time 90 --output /dev/null "$1" 2>"$run/http-error" || {
    cat "$run/http-error" >&2
    exit 1
  }
}
wait_http http://127.0.0.1:9000/minio/health/ready
pg_isready -q -h "$run" -U clouddrive -d clouddrive
redis-cli -s "$run/redis.sock" ping | grep -q PONG
uvicorn clouddrive.api:app --host 127.0.0.1 --port 8090 --no-access-log &
api=$!
wait_http http://127.0.0.1:8090/api/health
celery -A deploy.jobs:celery worker --pool=solo --concurrency=1 --beat \
  --schedule="$run/schedule" --without-mingle --without-gossip --loglevel=WARNING &
worker=$!
# Wait for the scheduled task to pass through Redis and the worker.
for attempt in {1..90}; do
  [[ -f "$run/beat" ]] && break
  kill -0 "$worker"
  sleep 1
done
[[ -f "$run/beat" ]] || { echo 'Worker startup timed out' >&2; exit 1; }
sed "s/@PORT@/$port/" deploy/nginx.conf > "$run/nginx.conf"
nginx -c "$run/nginx.conf" -g 'daemon off;' &
edge=$!
# A dead scheduler must not leave an apparently healthy upload service.
while sleep 5; do
  for pid in "$db" "$store" "$broker" "$api" "$worker" "$edge"; do kill -0 "$pid"; done
  (( $(date +%s) - $(stat -c %Y "$run/beat") < 120 )) || exit 1
done
