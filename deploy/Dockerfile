FROM golang:1.26.12-alpine AS minio-build
RUN apk add --no-cache git
ENV CGO_ENABLED=0 GOMEMLIMIT=1200MiB GOMAXPROCS=2
COPY deploy/build-minio.sh /tmp/
RUN sh /tmp/build-minio.sh

FROM node:24-bookworm-slim AS frontend
WORKDIR /build
COPY package*.json ./
RUN npm ci --no-audit --no-fund
COPY tsconfig.json ./
COPY frontend ./frontend
ENV VITE_DEMO=1
RUN npm run build

FROM python:3.12-alpine3.23 AS base
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 PATH="/usr/libexec/postgresql17:${PATH}"
RUN apk upgrade --no-cache && apk add --no-cache postgresql17 postgresql17-client redis nginx tini curl openssl bash \
    && adduser -D -u 10001 app
WORKDIR /app
COPY requirements.txt ./
RUN pip install --no-cache-dir --upgrade pip==26.3.1 \
    && pip install --no-cache-dir --only-binary=:all: -r requirements.txt \
    && pip check && python -m pip uninstall -y pip
USER app
# Bake only the empty cluster into the image to reduce wake-up time.
RUN initdb -D /home/app/pg --locale=C -E UTF8 --auth=trust \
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
