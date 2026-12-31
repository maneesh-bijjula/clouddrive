# Release images

[`ghcr.io/maneesh-bijjula/clouddrive`](https://github.com/maneesh-bijjula/clouddrive/pkgs/container/clouddrive)

The API, Celery worker and scheduler use the same image with different commands. The object store is built separately from the repository’s MinIO Dockerfile.

Keep the included MinIO service on loopback. Its [upstream repository](https://github.com/minio/minio) is archived. The build updates the Go toolchain and libraries, but the server itself still has [open advisories](https://github.com/advisories?query=ecosystem%3Ago+affects%3Agithub.com%2Fminio%2Fminio). Use a maintained S3 service for production.

## Run version 4.0.1

Use a clean checkout of [v4.0.1](https://github.com/maneesh-bijjula/clouddrive/releases/tag/v4.0.1) with Docker Compose. From the repository root, run these commands in a new shell.

```sh
export COMPOSE_FILE=compose.yaml:compose.packages.yaml
docker compose pull api
docker compose build minio
docker compose up -d --no-build --wait
```

Open [CloudDrive](http://localhost:8090) and upload a sample file. Use `docker compose down` in the same shell to stop the services and retain the volumes.

## Release policy

Images target Linux on AMD64. On other architectures, use Docker emulation or the [local build](../README.md). The numeric image tag corresponds to the GitHub release without its leading `v`. For an exact deployment, use the digest in the [release workflow summary](https://github.com/maneesh-bijjula/clouddrive/actions/workflows/packages.yml). The earlier v1 through v3 milestones contain source archives only.

Publishing a stable GitHub release starts the [workflow](../.github/workflows/packages.yml). It checks the current release tag, builds the images, runs a Compose smoke test, pushes the versioned images, and pulls them back for verification before updating `latest`. Regular commits and pull requests do not publish images. The hosted demo is deployed independently.
