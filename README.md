# CloudDrive

**[Open the live demo](https://clouddrive-live.onrender.com)** · [Run locally](#run-locally) · [Upload flow](#upload-and-processing-flow) · [Benchmark results](docs/benchmark-results.md) · [Verification guide](docs/verification.md)

[![GitHub release](https://img.shields.io/github/v/release/maneesh-bijjula/clouddrive)](https://github.com/maneesh-bijjula/clouddrive/releases/latest) [![Release containers](https://github.com/maneesh-bijjula/clouddrive/actions/workflows/packages.yml/badge.svg)](https://github.com/maneesh-bijjula/clouddrive/actions/workflows/packages.yml) · [Run the published images](docs/packages.md)

A private file workspace with resumable multipart uploads, direct object-storage transfers, and asynchronous integrity verification. Built with **FastAPI, PostgreSQL, S3 APIs, Celery, Redis, and TypeScript**.

1. Select **Upload a sample** to generate a text file in your browser. No account or personal file is needed.
2. Wait for **Verified**, then open **upload-check.txt** to inspect the preview and SHA-256 checksum.
3. Select **Download file** to get the verified bytes. Try opening the demo in a private window to see a separate workspace.

> **[Live demo note](deploy/README.md)** · The demo may take a minute to wake up. Use non-sensitive samples only. Files are limited to 20 MB each and 50 MB per workspace. Cleanup starts after one hour, and a restart or idle shutdown can reset the workspace sooner.

[![CloudDrive showing a verified sample upload](docs/screenshots/workspace.png)](https://clouddrive-live.onrender.com)

[Mobile view](docs/screenshots/mobile.png) · [Desktop view](docs/screenshots/workspace.png) · [Deployment details](deploy/README.md)

## What it does

The limits below describe the full Docker Compose stack. The live demo uses smaller quotas and the same multipart upload and verification flow.

- Upload files directly from the browser to private object storage using signed multipart requests. The default inclusive limit is **5 GB (5,000,000,000 bytes) per file**, with 8 MiB parts, up to ten active files, two hashing workers, ten global part slots, and up to three part loops per file.
- Pause an upload, reload the page, and resume by selecting the same file. A cancellable browser worker hashes the file in bounded chunks; full-file SHA-256 identifies the original content; confirmed parts are reused. Lost upload acknowledgements are reconciled against storage.
- Verify each part with SHA-256 at the storage boundary, then independently stream and verify the entire file in a Celery worker. Downloads stay blocked until verification passes.
- Browse files in compact pages, search across the whole workspace, sort across the whole workspace, inspect checksums, preview UTF-8 text, download, and delete files. The interface works on desktop and mobile.
- Keep processing requests in a PostgreSQL outbox during broker outages. Recover lost messages and expired worker claims, and prevent duplicate or stale workers from overwriting newer state.
- Export and import a private workspace access key to reopen the same workspace in another browser. Only the key hash is stored in PostgreSQL. When browser storage is blocked, the workspace stays open in the current tab. Export the key before refreshing or closing the tab.
- Back up metadata and committed objects with checksums, restore into an empty destination, and conservatively clean up stale orphan multipart sessions. See the [operations runbook](docs/operations.md).

## Measured large-file workflow

A hosted packaged-browser run uploaded **5,000,000,000 bytes**, paused/reloaded after three acknowledged parts, resumed without resending them, and verified all **597 parts** plus the downloaded SHA-256. Active transfer windows totaled **125.47 s**; the complete fixture-to-cleanup runner took **361.65 s**, including both full browser hashes. This was **one file, one attempt on MinIO**. [Measurement and evidence](docs/benchmark-results.md#5-gb-resume-measurement).

## Measured recovery

The latest recorded hosted run passed **20/20** named recovery cases. The original versioned recovery matrix passed **20/20 named cases in each of three complete local passes (60/60 attempts)**, with matching source/worker/download bytes and SHA-256, one logical result/object, and no multipart leaks. Coverage includes browser interruptions, actual process kills, broker-message loss, dependency outages, and explicitly labelled boundary exceptions. This used small deterministic fixtures on local MinIO; Linux CI separately passed 20/20 once. [Recovery matrix and results](docs/verification.md#named-recovery-matrix).

## Measured concurrent uploads

Three hosted cohorts passed **10 × 500 MB uploads each (30/30 outcomes)**, where every file is exactly **500,000,000 bytes**. All source/worker/download SHA-256 values matched, with ten actual byte transfers overlapping per run. Aggregate transfer-window rates were **68.20–73.22 MB/s**, with all ten READY in **117.20–123.22 s**. This used hosted Ubuntu/Chromium and local MinIO through TLS/HTTP2 with a declared brief shaping probe; it does not establish live AWS, default HTTP/1 or laptop capacity. [Measurement and evidence](docs/benchmark-results.md#concurrent-upload-measurement).

## Verified backup and restore

A hosted exercise recovered **3/3 committed objects (16,804,502 bytes total)** into a new isolated Compose project, preserved both workspace keys, and reverified pending processing. A separate unfinished 12,500,000-byte upload was restarted from its original source through the packaged browser. The original inventory remained unchanged. This is small-fixture MinIO recovery evidence; restore timings are not production RPO/RTO guarantees. [Restore evidence](docs/benchmark-results.md#regression-and-restore-results) · [Operations runbook](docs/operations.md).

## Run locally

Requires Docker with Compose v2. All application ports bind to the loopback interface.

```bash
git clone https://github.com/maneesh-bijjula/clouddrive.git
cd clouddrive
docker compose up --build -d --wait
```

Open **[localhost:8090](http://localhost:8090)**. The first build also compiles the pinned MinIO community security release from its official source; allow a few minutes.

| Service                 | Local port | Purpose                                           |
| ----------------------- | ---------- | ------------------------------------------------- |
| FastAPI + web interface | 8090       | Application and metadata API                      |
| PostgreSQL              | 5435       | Upload sessions, file metadata, processing outbox |
| Redis                   | 6382       | Celery task delivery                              |
| MinIO S3 API            | 9000       | Private multipart object storage                  |
| MinIO console           | 9001       | Local storage administration                      |

The Compose credentials are for local development: PostgreSQL `clouddrive / clouddrive`; MinIO `clouddrive / clouddrive-local`. Data persists in named volumes. `docker compose down` stops the stack while retaining those volumes.

Use **Manage access → Export access key** to back up your workspace before clearing browser storage. On narrow screens, use the key icon in the top bar. The exported JSON contains a secret: anyone holding it has full access to that workspace.

## Upload and processing flow

```mermaid
sequenceDiagram
    participant Browser
    participant API as FastAPI
    participant DB as PostgreSQL
    participant S3 as Object storage
    participant Worker as Celery + Redis
    Browser->>Browser: Incrementally hash file
    Browser->>API: Start idempotent upload session
    API->>DB: Persist metadata and multipart ID
    loop Each missing part
        Browser->>API: Request signed part URL + SHA-256
        Browser->>S3: Upload bytes directly
        Browser->>API: Acknowledge ETag and checksum
        API->>S3: Confirm stored part
        API->>DB: Save verified receipt
    end
    Browser->>API: Complete upload
    API->>DB: Persist FINALIZING intent
    API->>S3: Complete recorded part manifest
    API->>DB: PROCESSING + outbox in one transaction
    Worker->>DB: Claim outbox work
    Worker->>S3: Stream and hash full object
    Worker->>DB: READY only if size and SHA-256 match
    Browser->>API: Request download
    API-->>Browser: Short-lived signed download URL
```

### Recovery and consistency

Upload initiation uses a client-generated request ID unique within its workspace. Reusing it with different metadata returns a conflict. Part checksums cannot change within a session; acknowledgements must match the bytes, size, checksum, and ETag reported by object storage.

Completion records a durable `FINALIZING` state before completing the multipart upload. If storage completes successfully but the database update fails, a retry checks the unique object metadata and length and continues without completing the upload twice. The scheduler also retries abandoned finalizations after 30 seconds.

The transition to `PROCESSING` and creation of an outbox row share one PostgreSQL transaction. The dispatcher publishes before deleting that row. A crash between those steps can publish a duplicate; processing is idempotent. Workers use 90-second claims, renew them during streaming, and condition final writes on the current claim. Periodic reconciliation republishes processing work whose message was lost or whose claim expired. Transient task failures retry with backoff; exhausted retries become visible failures that can be retried from the UI.

Deletion first commits a durable `DELETING` intent, revokes the worker claim, and removes pending processing work. The file immediately disappears from browsing and download authorization. Cleanup then aborts any remaining multipart upload, removes the object, and commits `DELETED`. A retry or the scheduler completes interrupted cleanup after 30 seconds, including a crash after object removal. A stale worker cannot restore a deleted file.

PostgreSQL and object storage do not share a transaction. A failure immediately after creating a multipart upload can leave an unreferenced incomplete upload. Configure incomplete multipart expiration on the storage provider and monitor storage usage. MinIO manages stale multipart uploads through its own server settings. An explicit `NoSuchUpload` from storage marks the session `EXPIRED`; transient service errors leave it retryable. Choose **Restart upload** and reselect the original file. Its full SHA-256 must match before the browser replaces the expired session with a new request ID. Saved browser request IDs are scoped to the workspace, and deletion retires the corresponding ID so the same file can be uploaded again.

## Development

Requires Python 3.12 and Node.js 24 or later.

```bash
python3.12 -m venv .venv
source .venv/bin/activate
pip install -r requirements-dev.txt
npm ci
docker compose up -d --wait postgres redis minio
cp .env.example .env
npm run build
uvicorn clouddrive.api:app --host 127.0.0.1 --port 8090 --no-access-log
```

In two additional terminals with the virtual environment activated:

```bash
celery -A clouddrive.worker:celery worker --loglevel=INFO --concurrency=2
celery -A clouddrive.worker:celery beat --loglevel=INFO --schedule=/tmp/clouddrive-beat
```

`npm run dev` serves the frontend at port 5173 with an API proxy to port 8090. The API serves the compiled frontend directly after `npm run build`. Database migrations run at API startup under a PostgreSQL advisory lock, and applied migration checksums are verified.

Existing `.env` files retain their configured limit: update `CLOUDDRIVE_MAX_FILE_BYTES=5000000000` to enable the new 5 GB default in development. MB/GB use decimal bytes; MiB/GiB use powers of 1024.

Configuration uses `CLOUDDRIVE_` environment variables; see [.env.example](.env.example) and [config.py](clouddrive/config.py). The internal S3 endpoint must be reachable by the API and worker. The public endpoint must be reachable by the browser **with the same hostname used when signing**. Storage CORS must permit the browser origin, `PUT`, and `x-amz-checksum-sha256`, and expose `ETag`.

## Tests

[![CI](https://github.com/maneesh-bijjula/clouddrive/actions/workflows/ci.yml/badge.svg)](https://github.com/maneesh-bijjula/clouddrive/actions/workflows/ci.yml)

The separate [named recovery matrix](docs/verification.md#named-recovery-matrix) exercises 20 distinct recoverable faults with explicit injection proof and source/download integrity checks. Its three-pass release denominator is 60 attempts; development rehearsals and ordinary test counts are reported separately.

The implementation passes **52 unit tests, 88 real-service integration tests, 29 browser workflows, two pure scheduler checks, and nine lightweight benchmark-helper tests**. The browser workflows also pass against the packaged Docker stack. See [verification notes](docs/verification.md) for the tested failure cases and a repeatable broker-outage check.

Unit tests run without infrastructure:

```bash
python -m pytest -q
```

The integration stack has separate ports and ephemeral data. Cleanup refuses to run unless the database ends in `_test` and the bucket ends in `-test`.

```bash
docker compose -f compose.test.yaml up --build -d --wait
python -m pytest --integration -q
npm run build
npx playwright install chromium
npm run test:browser
docker compose -f compose.test.yaml down
```

Activate the virtual environment first. On a machine with Google Chrome installed, `PLAYWRIGHT_CHANNEL=chrome npm run test:browser` uses that browser instead. The browser test runner starts and stops its own API, Celery worker, and scheduler against the isolated services; keep port 8090 available. `PLAYWRIGHT_EXTERNAL_SERVER=1` runs the same browser tests against an already running application. The expiry browser test uses `scripts/expire-test-upload.py`, which refuses databases/buckets without the test suffixes. Use the dedicated packaged verification configuration and environment overrides in [verification notes](docs/verification.md).

Coverage includes multipart checksums, resumed uploads, duplicate initiation/completion, cross-workspace isolation, corrupt-content rejection, private downloads, deletion, broker publish failure, expired worker claims, and recovery after S3 completion followed by a failed database update. Browser tests exercise real Celery processing, byte-identical downloads, safe text previews, access-key transfer, mobile layout, and pause/resume across reloads. CI runs the browser suite against both host processes and a separately built packaged Docker stack, then uploads test artifacts. Recovery coverage includes a real SIGKILL after object deletion, forced PostgreSQL row-lock races, expired multipart restart, stale workers, all file operations under another workspace key, and an upgrade from populated baseline metadata. These regression counts are separate from the named recovery matrix.

## Limits and observability

The API defaults to ten active uploads per workspace and one hundred globally, counting upload, finalization and processing. It preserves existing upload request IDs at capacity and returns retryable admission responses for new work. The browser queues selections, cancels queued work on pause, and releases transfer buffers before retry backoff. New uploads also reserve their full declared size against configurable **10 GB/workspace and 50 GB/global** budgets; READY/FAILED/DELETING files retain reservations until cleanup. Existing data and idempotent replays remain available. Standard Compose forwards the documented knobs from `.env`/the shell. See [.env.example](.env.example) and [operations](docs/operations.md).

Workspace-authenticated `/api/metrics` exposes only that workspace's counts and timing observations. Optional `/api/ops` requires a separate private `CLOUDDRIVE_METRICS_KEY` in `X-Metrics-Key`; it is disabled by default. Every API response includes `X-Request-ID`, with credential-free structured API/worker events. Metrics are bounded, process-local observations; see [monitoring and incident response](docs/operations.md#monitoring-and-incident-response).

## Operating scope

This repository runs a complete local storage workflow. Integration and browser verification use **MinIO**, an S3-compatible service. Ordinary CI uses small fixtures and does not by itself verify target-size transfer or concurrency capacity. The opt-in [benchmark workflows](docs/benchmark-results.md#reproduction) document the measured transfer conditions.

Workspace keys are bearer credentials. The browser stores the key locally when permitted, with an in-memory fallback for the current tab. There are no user accounts, role permissions, access-key rotation, or recovery if every copy of a key is lost. Upload URLs last 15 minutes by default and two minutes in the demo. Download URLs last 60 seconds. Use HTTPS, restricted storage credentials, authentication controls, rate limits, backups, and operational monitoring before exposing a deployment beyond a trusted environment.

The file browser loads 50 files at a time with Load more and searches the entire workspace. Name/size sorting applies across the workspace; workspace totals cover all active files. Resume requires reselecting the original local file. Text previews are limited to 2,000 characters; unsupported binary content remains downloadable after integrity verification. Integrity verification checks byte consistency and does not scan for malware or establish that a file is safe to open.

Application code is licensed under [MIT](LICENSE). The separately built MinIO service is licensed under [GNU AGPLv3](https://github.com/minio/minio/blob/RELEASE.2025-10-15T17-29-55Z/LICENSE).
