# Verification

The [recorded results](benchmark-results.md) link the CI runs, packaged browser
reports, restore exercise and raw upload evidence. See the [README](../README.md#tests)
for the standard host test setup.

## Packaged integration and browser tests

The isolated packaged verification stack has its own network, database `clouddrive_verify_test`, bucket `clouddrive-verify-test`, and disposable service data. Ports are 18090 (API), 15436 (PostgreSQL), 16383 (Redis), and 19010 (S3). Check those ports are free before starting. Override the Compose project name with `-p` if another verification project is already in use, and choose different ports/configuration rather than stopping it.

```bash
# Start infrastructure only; do not start workers during truncating Python tests.
docker compose -f compose.verify.yaml build minio
docker compose -f compose.verify.yaml up -d --wait postgres redis minio
export CLOUDDRIVE_DATABASE_URL=postgresql+psycopg://clouddrive:clouddrive@localhost:15436/clouddrive_verify_test
export CLOUDDRIVE_REDIS_URL=redis://localhost:16383/0
export CLOUDDRIVE_S3_ENDPOINT=http://localhost:19010
export CLOUDDRIVE_S3_PUBLIC_ENDPOINT=http://localhost:19010
export CLOUDDRIVE_S3_BUCKET=clouddrive-verify-test
.venv/bin/python -m pytest --integration -q --junitxml=test-results/python.xml

# Build and verify the actual packaged API and real Celery worker/scheduler.
docker compose -f compose.verify.yaml build api
docker compose -f compose.verify.yaml up -d --wait api worker beat
export CLOUDDRIVE_TEST_PYTHON="$PWD/.venv/bin/python"
PLAYWRIGHT_EXTERNAL_SERVER=1 PLAYWRIGHT_BASE_URL=http://localhost:18090 npm run test:browser
# Add PLAYWRIGHT_CHANNEL=chrome if using installed Chrome instead of Chromium.

docker compose -f compose.verify.yaml down
```

The `expire-test-upload.py` browser helper rejects database/bucket names without `_test`/`-test` suffixes and only aborts the specified UPLOADING test session. Integration cleanup and populated migration schemas are also confined to the isolated test database. These suffix checks supplement isolated configuration; they do not make an arbitrary shared test database safe to truncate.

Ordinary host browser tests remain available with `compose.test.yaml` and `npm run test:browser`. Playwright clears only `test-results/browser`; API/worker logs and Python reports remain alongside that subdirectory. CI saves separate host and packaged HTML reports and logs, and runs all browser workflows in both modes.

## Named recovery matrix

The [20-case manifest](recovery-matrix.json) defines the interruption cases and
expected outcomes. The latest recorded CI run passed all 20 cases, with fault
proof, matching source/worker/download bytes, and one logical result per file.
An earlier campaign passed **60/60 attempts** across three complete passes.
[Latest machine-readable report](evidence/verified-runs/recovery-matrix.json) ·
[Earlier campaign and attempt history](https://github.com/maneesh-bijjula/clouddrive/blob/32727186644243ab68a0845941814a82776cfa6f/docs/sprint-3.md)

Use the **Named recovery matrix** workflow or run the same isolated profile from
the repository root after installing Python and Node test dependencies and
Playwright Chromium. The full three-pass run needs a clean committed checkout.
Use a fresh output path for each attempt. A one-pass run exercises all 20 cases.

```bash
mkdir -p test-results/recovery-control
chmod 777 test-results/recovery-control
docker compose -p clouddrive-verify-recovery -f compose.recovery.yaml up --build -d --wait
npm run test:recovery -- --project clouddrive-verify-recovery --passes 3 --output test-results/recovery/verify.json
docker compose -p clouddrive-verify-recovery -f compose.recovery.yaml down
```

The fixture profile uses ports 18092, 15438, 16385 and 19012, a dedicated
database and bucket, and the ignored control directory above. If using a
virtualenv, set `CLOUDDRIVE_TEST_PYTHON="$PWD/.venv/bin/python"`.
