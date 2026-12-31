# CloudDrive live demo

This deployment is for temporary, non-sensitive sample files. The normal Compose stack and its storage defaults are unchanged.

## Run locally

From the repository root, build the demo and publish its HTTP port on loopback.

```sh
docker build -f deploy/Dockerfile -t clouddrive-demo .
docker run --rm --memory 512m --cpus 0.1 -p 127.0.0.1:10000:10000 clouddrive-demo
```

Open http://localhost:10000 after startup. To check the full path with Node.js 24, run these commands in a second terminal.

```sh
npm ci
npx playwright install chromium
node scripts/check-demo.mjs http://localhost:10000
```

The check creates an isolated workspace, uploads a generated text sample, compares the download with the preview and worker checksum, checks a separate mobile session with an expired key, and deletes the sample. Pass the public HTTPS origin to run it against the deployed demo.

## Hosting

Use a single Render Docker web service with the repository root as its context, `deploy/Dockerfile` and health path `/api/health`. Leave the start command unset. The entrypoint reads `PORT` and `RENDER_EXTERNAL_URL`. The public origin must match the browser address because the host is part of each signed request.

- nginx forwards the interface and API to FastAPI. Signed object PUT and GET requests go to MinIO on loopback, preserving the host and query string. The gateway passes only the host, range and part checksum from client headers. Keep this archived MinIO release isolated from public access. The gateway disables access logs. Treat signed URLs and exported access files as secrets.
- PostgreSQL and Redis use private Unix sockets. MinIO starts with fresh random credentials. The API checks the database and bucket before startup completes. The gateway waits for a scheduled Celery heartbeat, and the supervisor exits if a component stops or the heartbeat goes stale.
- A single Celery worker processes the existing PostgreSQL outbox. Only the demo worker runs the expiry job. It checks every minute for uploads at least an hour old and uses the normal deletion flow, including incomplete multipart uploads.
- Each file can be up to 20 MB. Each workspace can reserve 50 MB, with 500 MB across the service. API and transfer rate limits are shared. An idle shutdown, restart or deployment can reset the entire instance sooner. Workspace keys cannot restore lost objects.

For persistent local data, use the [regular Compose stack](../README.md#run-locally). The [recorded benchmarks](../docs/benchmark-results.md) use separate environments.
