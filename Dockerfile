FROM node:24-bookworm-slim AS frontend
WORKDIR /build
COPY package*.json ./
RUN npm ci
COPY tsconfig.json ./
COPY frontend ./frontend
RUN npm run build

FROM python:3.12-alpine3.23 AS runtime
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
RUN apk upgrade --no-cache && adduser -D -u 10001 app
WORKDIR /app
COPY requirements.txt ./
RUN pip install --no-cache-dir --upgrade pip==26.3.1 \
    && pip install --no-cache-dir --only-binary=:all: -r requirements.txt \
    && pip check && python -m pip uninstall -y pip
COPY clouddrive ./clouddrive
COPY --from=frontend /build/dist ./dist
USER app
EXPOSE 8090
CMD ["uvicorn", "clouddrive.api:app", "--host", "0.0.0.0", "--port", "8090", "--no-access-log"]
