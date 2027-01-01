# docker-gbrain

Docker wrapper for [gbrain](https://github.com/garrytan/gbrain). The image builds gbrain from upstream source, initializes it against PostgreSQL, persists the brain as a Git repository, and exposes gbrain's HTTP MCP server on port `7333`.

This repository contains the image build and the s6-overlay runtime. The checked-in Compose file is a managed-mode deployment template for the published image.

## What is in this repository

- `Dockerfile` — multi-stage Bun image build. By default it resolves the newest upstream `v*` tag and downloads that tag's source archive; CI passes the pinned value from `GBRAIN_VERSION`.
- `Dockerfile` and `rootfs/` — s6-overlay image build, initialization scripts, and supervised services.
- `entrypoint.sh` — retained as `/entrypoint.legacy.sh` for rollback.
- `docker-compose.yml` — managed-mode deployment template using the published `skywirex/gbrain:s6` image.
- `GBRAIN_VERSION` — upstream tag used by CI (see `GBRAIN_VERSION`).
- `docs/` — deployment guide, brain Q&A (syncing and recovery), and glossary, in English (`docs/en/`) and Vietnamese (`docs/vi/`).

## Documentation

- [Deployment guide (EN)](docs/en/deployment-guide.md) / [Deployment guide (VI)](docs/vi/deployment-guide.md) — build, run, embedding providers, runtime variables, classic vs managed modes, startup sequence, and security notes.
- [Brain sync & recovery operations note (EN)](docs/en/operation-note.md) / [Brain sync & recovery operations note (VI)](docs/vi/operation-note.md) — what happens when the brain repo is committed from another machine, how `GBRAIN_REFRESH_UPSTREAM` fits in, and how to restore the brain from its Git repository after a failure.
- [Glossary (EN)](docs/en/glossary.md) / [Glossary (VI)](docs/vi/glossary.md) — short definitions of the durability, writer status, managed vs classic, and admin-state terms used in the guide and Q&A.

## Requirements

- Docker with BuildKit/Buildx.
- PostgreSQL with the `pgvector` extension.
- A `DATABASE_URL` reachable from the container.
- The PostgreSQL host must be resolvable as `gbrain-postgres` because the entrypoint's readiness check is hard-coded to `gbrain-postgres:5432`, even when `DATABASE_URL` uses another host.
- An embedding key is optional, but without one vector search and background embedding are disabled.

## Build the image

Build the local image with the default upstream resolution:

```sh
docker build -t docker-gbrain .
```

Build a specific upstream tag:

```sh
docker build --build-arg GBRAIN_TAG=v0.60.896.0 -t docker-gbrain .
```

For reproducible CI builds, pin `GBRAIN_VERSION` to the latest published stable [upstream release](https://github.com/garrytan/gbrain/releases/latest), not merely the highest Git tag. The GitHub Actions workflow builds and publishes `linux/amd64` and `linux/arm64` images to GHCR and Docker Hub.

## Run with Docker

Create a Docker network and make PostgreSQL available as `gbrain-postgres`, then run:

```sh
docker run --rm \
  --name gbrain \
  --network gbrain-net \
  -e DATABASE_URL='postgresql://user:password@gbrain-postgres:5432/gbrain' \
  -e VOYAGE_API_KEY='pa-...' \
  -p 7333:7333 \
  -v gbrain-brain:/data/brain \
  docker-gbrain
```

The server is available at `http://localhost:7333` and the MCP endpoint is normally `http://localhost:7333/mcp`. The image starts as root so s6 can supervise PID 1; `PUID` and `PGID` select the uid/gid used by gbrain services. Direct non-root container startup is unsupported.

To inspect the running container:

```sh
docker exec -it gbrain /bin/bash
```

### Embedding and model variables

The entrypoint chooses the embedding provider in this order:

1. `VOYAGE_API_KEY` → `voyage:voyage-4`, 1024 dimensions.
2. `OPENAI_API_KEY` → `openai:text-embedding-3-large`, 3072 dimensions.
3. Neither key → `--no-embedding`.

Supported runtime variables:

| Variable | Default | Purpose |
| --- | --- | --- |
| `DATABASE_URL` | — | PostgreSQL connection string; required. Since gbrain `v0.60.806.0` non-loopback hosts connect over TLS by default (`sslmode=require`, TLS 1.3 minimum) and MD5 password auth is refused; the compose `pgvector/pgvector:pg16` service connects as-is. For an external Postgres without SSL set `?sslmode=disable` in the URL (TLS 1.2 only: `?ssl_min_protocol_version=TLSv1.2`; legacy MD5 roles: `?allow_md5_auth=true`). |
| `VOYAGE_API_KEY` | — | Voyage embedding provider. |
| `OPENAI_API_KEY` | — | OpenAI embedding provider and chat provider. |
| `ANTHROPIC_API_KEY` | — | Optional chat provider for autopilot. |
| `OPENAI_BASE_URL` | — | Optional OpenAI-compatible endpoint; a missing `/v1` suffix is added. |
| `ANTHROPIC_BASE_URL` | — | Optional Anthropic-compatible endpoint; a missing `/v1` suffix is added. |
| `SYNC_INTERVAL` | `900` | Positive integer seconds between sync/embed cycles. |
| `EMBED_MAX_USD_PER_RUN` | `1` | Per-run cap passed to background embedding. Set empty to disable the cap. |
| `GBRAIN_MODE` | `classic` | `classic` uses the Git auto-commit/sync flow; `managed` uses `gbrain sync --source default --no-pull` and disables the auto-commit watcher. |
| `GBRAIN_REFRESH_UPSTREAM` | `false` | Managed mode only: runs `gbrain sources refresh <source>` (fast-forward to origin) before each sync cycle, so commits pushed to the remote from another machine reach this checkout. Ignored without an `origin` remote; a refused or failed refresh never stops the sync. |
| `GBRAIN_JOB_WORKER_START_DELAY` | `5` | Positive integer seconds to wait before starting the independent jobs worker. This reduces the common startup race where `serve` and `jobs` begin before `serve` registers its `persistence_consumers` heartbeat. |
| `AUTOPILOT_ENABLED` | `false` | Set to `true` to install and start gbrain's autopilot daemon. An embedding key is required; chat phases also need OpenAI or Anthropic. |
| `BRAIN_REMOTE` | — | Optional SSH remote for the brain repository. |
| `GBRAIN_PUBLIC_URL` | — | Optional URL that clients actually call; passed as `gbrain serve --public-url` so the OAuth issuer matches. |
| `GBRAIN_HOME` | `/home/gbrain` | Parent directory for gbrain state; config is stored under `$GBRAIN_HOME/.gbrain`. |

`gbrain init` rewrites its config, so the entrypoint patches the selected embedding model and dimensions after initialization. Changing providers on an existing database requires re-embedding, for example:

```sh
gbrain embed --stale
```

## Persistent brain and SSH remotes

Mount `/data/brain`. A fresh database requires this directory to be empty: `gbrain init --content-root /data/brain` registers it as the default source, then startup initializes Git. Existing source paths are not moved; either mode stops if a nonempty recorded path differs from `BRAIN_DIR`. A nonempty directory with a fresh database requires an explicit upstream adoption or source registration workflow; startup will not delete its contents.

If fresh initialization fails, startup leaves `$GBRAIN_HOME/.gbrain/.wrapper-init-pending` and blocks subsequent starts to prevent a partially initialized database from being mistaken for a complete one. Inspect the database, config and brain directory and resolve the failure before removing that marker. Do not delete persistent data to retry unless it is disposable.

For a private SSH remote, mount host keys read-only and set `BRAIN_REMOTE`:

```sh
-e BRAIN_REMOTE='git@github.com:you/brain.git' \
-v "$HOME/.ssh:/home/gbrain/.ssh:ro"
```

The s6 initialization stages mounted keys and writable known hosts into `/home/gbrain/.ssh-runtime` because the source key mount is read-only. It configures `origin` and branch tracking when keys are present. Without keys, the repository remains local-only. Linux host key permissions work most reliably; Docker Desktop may expose permissions that SSH rejects.

## Docker Compose

The checked-in `docker-compose.yml` is a runnable managed-mode deployment template. It:

- uses the published `skywirex/gbrain:s6` image rather than building this directory;
- starts PostgreSQL `pgvector/pgvector:pg16` with database `gbrain`, user `gbrain`, and password `gbrain123`;
- waits for the PostgreSQL health check before starting gbrain;
- enables `GBRAIN_MODE=managed` and autopilot by default;
- uses `SYNC_INTERVAL=600` seconds by default;
- defaults `GBRAIN_REFRESH_UPSTREAM` to `true`, so a `gbrain sources refresh` fast-forwards the checkout to `origin` before each sync cycle (set it to `false` to disable);
- bind-mounts `./state` at `/data`, `./brain` at `/data/brain`, `./.config` at both `/home/gbrain/.gbrain` and the legacy `/root/.gbrain` path, and `${HOME}/.ssh` read-only at `/home/gbrain/.ssh`;
- starts s6 as PID 1 and uses `PUID`/`PGID` for supervised gbrain processes; `/root` remains inaccessible to unrelated container users;
- exposes port `7333` on all host interfaces; restrict it with a firewall or bind it to a private interface.

Start it with:

```sh
export VOYAGE_API_KEY=pa-...
docker compose up -d
```

Optional values can be placed in a `.env` file, including `OPENAI_API_KEY`, `OPENAI_BASE_URL`, `ANTHROPIC_API_KEY`, `SYNC_INTERVAL`, `EMBED_MAX_USD_PER_RUN`, `AUTOPILOT_ENABLED`, and `BRAIN_REMOTE`. The Compose database password is a development default; change it before using the stack outside a trusted environment.

The Compose service uses the published image. To test local image changes, build `docker-gbrain-s6` and run it directly, or deliberately change the Compose service to `build: .` and use the local tag.

## Startup behavior

s6-overlay runs the following initialization and supervised services:

1. Waits for `gbrain-postgres:5432`, validates identity and runtime settings, and exports normalized environment values to s6 services.
2. Detects an existing database by checking for the `pages` table. Fresh initialization selects `BRAIN_DIR` as content root and must succeed; existing initialization remains best-effort. Embedding and paid-run settings are reapplied.
3. Initializes `/data/brain` as Git and checks an existing source path against it without moving the source.
4. Supervises the classic auto-commit watcher when applicable, the sync/embed loop, one independent `gbrain jobs work` worker, and the optional dispatch-only autopilot watchdog.
5. Supervises `gbrain serve --http --port 7333 --bind 0.0.0.0`; an unexpected serve crash halts the container. Compose uses `restart: unless-stopped`; do not rely on `on-failure` because the s6 halt exit status may be zero.

Some repeatable initialization commands remain tolerant of non-zero exits so an existing installation can restart; fresh initialization failures stop the container.

If `gbrain doctor` reports `two_consumers_on_host` after startup, first verify that `serve` is healthy and has registered its heartbeat. Only then restart `job-worker` and inspect the consumer mode in the writer status output:

```sh
docker exec gbrain gbrain sources writer status --json
docker exec gbrain /package/admin/s6/command/s6-svc -r /run/service/job-worker
docker exec gbrain gbrain sources writer status --json
```

(`s6-svc` is not on the `docker exec` PATH; use the absolute path shown. For other service control — including quiescing all writers before `gbrain sources writer activate` — see invariant 19 in `docs/spec/spec_s6_migration.md`.)

The relevant value should be `host.consumers[].mode: waiter_only`. Set `GBRAIN_JOB_WORKER_START_DELAY` to a positive integer number of seconds; an invalid value can cause the worker's `sleep` command to fail.

## Security notes

- The Compose example uses a development database password and publishes MCP on `0.0.0.0`; change both for anything beyond a trusted network.
- The Compose template starts s6 as root and defaults gbrain services to `PUID=PGID=1000`; keep the root startup contract and set these values to match mounted file ownership.
- Never commit API keys, SSH keys, `.config`, `brain`, or runtime state. These paths are ignored by `.gitignore`.
