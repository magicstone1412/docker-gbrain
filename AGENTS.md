# AGENTS.md

## Repository scope

This repository is a Docker wrapper around upstream [`garrytan/gbrain`](https://github.com/garrytan/gbrain). The Bun application source is cloned into `/app` during the image build; it is not present locally. Keep changes focused on the image, entrypoint, Compose/deployment configuration, and documentation.

## Files and current state

- `Dockerfile` builds gbrain from an upstream tag and installs the runtime dependencies.
- `GBRAIN_VERSION` is the upstream tag pinned by CI; see the file for the current value.
- `Dockerfile` builds the s6-overlay image; `rootfs/` contains its init and supervised service scripts.
- `entrypoint.sh` is retained inside the image as `/entrypoint.legacy.sh` for rollback.
- `docker-compose.yml` is a managed-mode deployment template: it references the published image `skywirex/gbrain:s6`, starts its own healthy `pgvector/pgvector:pg16` database, and bind-mounts local state, brain, gbrain config, and SSH keys.
- `README.md` is the user-facing source of truth for runtime variables and deployment caveats.

## Validation

There are no local Bun, lint, or test commands. Validate image changes with Docker:

```sh
docker build -t docker-gbrain .
```

For runtime validation, use a PostgreSQL service/container resolvable as `gbrain-postgres:5432`, a valid `DATABASE_URL`, and disposable mounted state. The Compose stack can be started with `docker compose up -d`; it uses the published image, so local Dockerfile/entrypoint changes require a direct local image build or an intentional Compose `build: .` change.

Before committing, at minimum inspect the diff and run shell syntax validation where available:

```sh
sh -n entrypoint.sh
find rootfs/etc/cont-init.d rootfs/etc/services.d -type f -name run -o -name finish | xargs -r -n1 sh -n
git diff --check
git status --short
```

## Runtime contract

- The entrypoint readiness check is hard-coded to `gbrain-postgres:5432`, even if `DATABASE_URL` names another host.
- Since upstream `v0.60.806.0` the Postgres driver defaults to TLS (`sslmode=require`, TLS 1.3 minimum) for every non-loopback host and refuses legacy MD5 auth (`allow_md5_auth=true` / `GBRAIN_PG_ALLOW_MD5_AUTH=1` to opt back in); loopback hosts stay SSL-off. The compose `pgvector/pgvector:pg16` container ships with `ssl=on` (self-signed cert) and TLS 1.3, so it connects as-is; an external Postgres without SSL or with TLS 1.2 only needs `sslmode=disable` or `ssl_min_protocol_version=TLSv1.2` in `DATABASE_URL`.
- Embedding selection is `VOYAGE_API_KEY` → `OPENAI_API_KEY` → `--no-embedding`.
- Voyage persists as `voyage:voyage-4` with 1024 dimensions; OpenAI persists as `openai:text-embedding-3-large` with 3072 dimensions.
- `gbrain init` rewrites config, so embedding configuration and paid-run preapproval must be applied after init.
- Existing databases are detected through the `pages` table. First initialization and migration-only startup are intentionally separate paths.
- `/data/brain` is persistent user content. Fresh database initialization uses `--content-root "$BRAIN_DIR"` and requires an empty directory; startup then initializes/configures Git. Both modes reject an existing nonempty source path that differs from `BRAIN_DIR` rather than moving it. Fresh init failures leave `$GBRAIN_DIR/.wrapper-init-pending`, block later init steps and subsequent starts, and require operator inspection before removing the marker; never delete user content automatically.
- s6-overlay is PID 1. The container must start as root; `PUID`/`PGID` select the uid/gid for gbrain services. Direct non-root startup is unsupported.
- `GBRAIN_MODE=classic` (default) starts the 30-second auto-commit watcher and runs `gbrain sync --repo /data/brain`.
- `GBRAIN_MODE=managed` disables auto-commit and runs `gbrain sync --source default --no-pull`. Startup reads `gbrain sources writer status` and warns if `git_durability` is not `on`/`enabled` (it never changes it).
- `GBRAIN_REFRESH_UPSTREAM=true` (managed mode only, default false) runs `gbrain sources refresh <source>` before each sync cycle, fast-forwarding the checkout to origin. It is ignored in classic mode or without an `origin` remote, and a refused or failed refresh never stops the subsequent sync.
- Both modes run stale embedding on successful sync when an embedding key is configured. `SYNC_INTERVAL` defaults to 900 seconds and must be a positive integer; `EMBED_MAX_USD_PER_RUN` defaults to 1 USD, while an explicit empty value opts out.
- `AUTOPILOT_ENABLED=true` requires an embedding key. The entrypoint runs `gbrain autopilot --install --yes --no-inject --brain host` to prepare metadata/env, but does not execute its generated wrapper because that wrapper does not pass `--no-worker`. It launches `gbrain autopilot --no-worker --brain host` directly. Live env keys are mirrored into `~/.gbrain/env` (0600) each start.
- The entrypoint always starts exactly one independent `gbrain jobs work` worker, regardless of autopilot state. Autopilot uses `--no-worker` and dispatches jobs to the queue; it never owns or spawns a worker. Startup runs a read-only `timeout 30 gbrain autopilot --status --json` sanity check when launched (exit 1 stale/not-run/paused/stalled, exit 2 self-disabled) that never stops startup. An operator `autopilot pause` writes `~/.gbrain/autopilot-operator-paused` on the `.config` volume, surviving container restarts (kept by `--install` and `gbrain upgrade`); it holds daemon cycles and job claiming but not the sync+embed loop, and it is never lifted at startup — resume via `docker exec gbrain gbrain autopilot resume`. At startup the entrypoint deletes any surviving `~/.gbrain/autopilot.lock`/`autopilot.pid` (the bind-mounted `.config` volume keeps them, but the fresh PID namespace would make the daemon refuse to start) and rotates `autopilot.log` into timestamped copies (newest 5 kept). The autopilot watchdog relaunches the daemon in dispatch-only mode; the job worker continues independently.
- `GBRAIN_JOB_WORKER_START_DELAY` defaults to 5 positive-integer seconds before the job worker starts. It reduces the common startup race where `serve` and `jobs` begin before `serve` registers its `persistence_consumers` heartbeat; it does not guarantee ordering during a slow startup or simultaneous service restart. If `gbrain doctor` reports `two_consumers_on_host` after startup, first verify `serve` is healthy and its heartbeat is registered, then run `s6-svc -r /run/service/job-worker` in the container and verify `host.consumers[].mode` is `waiter_only` in `gbrain sources writer status --json`. An invalid delay makes the worker's `sleep` command fail.
- The supervised server is `gbrain serve --http --port 7333 --bind 0.0.0.0`; an optional `GBRAIN_PUBLIC_URL` is appended as `--public-url` so the OAuth issuer matches the URL clients actually call. An unexpected server crash halts the container; Compose uses `restart: unless-stopped`, because the s6 halt exit status is not a reliable failure signal for `on-failure` policies.

## Secrets and SSH

- Do not log or commit API keys, database credentials, SSH keys, `.config`, `brain`, or runtime state.
- Custom `OPENAI_BASE_URL` and `ANTHROPIC_BASE_URL` values are normalized with a `/v1` suffix when absent.
- Private brain remotes use host SSH keys mounted read-only at `/home/gbrain/.ssh`. Startup stages them in `/home/gbrain/.ssh-runtime`; `GIT_SSH_COMMAND` uses its writable `known_hosts`, never the read-only mount.
- `BRAIN_REMOTE` configures `origin` and branch tracking when SSH keys are available.
- The Compose file publishes port 7333 on all host interfaces. Treat the MCP endpoint as network-accessible and restrict it at the firewall/private network in real deployments.
- Compose defaults to the `skywirex/gbrain:s6` image, `GBRAIN_MODE=managed`, `SYNC_INTERVAL=600`, `AUTOPILOT_ENABLED=true`, and `GBRAIN_REFRESH_UPSTREAM=true`; do not confuse these deployment defaults with the rootfs service defaults (`classic`, 900, and false).

## Change guidance

1. Read the relevant shell, Docker, Compose, and workflow files before editing.
2. Preserve the existing runtime contract unless the task explicitly changes it.
3. Keep Docker validation container-oriented; there is no local application source to test.
4. If changing a runtime variable, startup step, mount, or image tag, update `README.md` and this file in the same change. For CI-pin-only bumps, update `GBRAIN_VERSION` and the documented version references, but do not change `AGENTS.md` unless the runtime contract changes. Refer to `GBRAIN_VERSION` here instead of duplicating its value.
5. If adding a deployment entrypoint or changing Compose to build locally, verify the referenced files actually exist and document the resulting startup path.
6. Keep changes minimal; do not add abstractions or dependencies for documentation/configuration-only work.
