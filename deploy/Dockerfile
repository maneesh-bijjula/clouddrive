# The demo uses the same MinIO release as Dockerfile.minio.
FROM golang:1.26-alpine AS minio-build
RUN apk add --no-cache git
ENV CGO_ENABLED=0 GOMEMLIMIT=1200MiB GOMAXPROCS=2
RUN go install -ldflags="-s -w" github.com/minio/minio@RELEASE.2025-10-15T17-29-55Z

FROM node:24-bookworm-slim AS frontend
WORKDIR /build
COPY package*.json ./
RUN npm ci --no-audit --no-fund
COPY tsconfig.json ./
COPY frontend ./frontend
ENV VITE_DEMO=1
RUN npm run build

FROM python:3.12-slim-bookworm AS base
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 PATH="/usr/lib/postgresql/15/bin:${PATH}"
RUN mkdir -p /etc/postgresql-common && echo 'create_main_cluster = false' > /etc/postgresql-common/createcluster.conf \
    && apt-get update && apt-get install -y --no-install-recommends postgresql-15 redis-server nginx tini curl openssl \
    && rm -rf /var/lib/apt/lists/* && useradd --create-home --uid 10001 app
WORKDIR /app
COPY requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt
USER app
# Bake only the empty cluster into the image to reduce wake-up time.
RUN initdb -D /home/app/pg --locale=C.UTF-8 -E UTF8 --auth=trust \
    && pg_ctl -D /home/app/pg -o "-k /tmp -c listen_addresses=''" -w start \
    && createuser -h /tmp clouddrive && createdb -h /tmp -O clouddrive clouddrive \
    && pg_ctl -D /home/app/pg -m fast -w stop

FROM base AS demo
COPY --from=minio-build /go/bin/minio /usr/local/bin/minio
COPY --from=frontend /build/dist ./dist
COPY clouddrive ./clouddrive
COPY deploy/jobs.py deploy/start.sh deploy/nginx.conf ./deploy/
EXPOSE 10000
ENTRYPOINT ["tini", "--", "bash", "deploy/start.sh"]
