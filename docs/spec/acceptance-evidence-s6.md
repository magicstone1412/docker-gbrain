---
title: S6 migration acceptance evidence
date: 2026-12-12
status: partial-with-review-fixes
---

# S6 migration acceptance evidence

Validated with Docker Engine 29.9.3 using `docker-gbrain-s6:latest`, s6-overlay v3.2.1.0, a disposable `pgvector/pgvector:pg16` database, network, and state mounts.

- The image built successfully. Checksums for the pinned x86_64 and noarch s6-overlay archives both passed.
- `sh -n` passed for cont-init and service scripts, and `git diff --check` passed.
- s6 started the cont-init scripts in order and all five longruns; `/init` was PID 1.
- With `PUID=1000 PGID=1000`, `gbrain serve` ran as `1000:1000`, and sync-loop, autocommit, autopilot-watchdog, and job-worker were supervised independently.
- A nested writer-lock path was writable by the dropped uid. A root-owned lock file was repaired to `1000:1000`. `/root` was `0710 root:1000`, giving traversal only to the selected group rather than world access.
- The fixture uses `sslmode=disable` because its disposable pgvector server does not enable TLS. Production deployments must use the database TLS policy appropriate to their server.
- After SIGTERM to the exact `serve` PID, s6 restarted `serve` and the container remained running. After SIGKILL to the replacement `serve` PID, s6 stopped its services and the container exited with code `0`.

Review fixes verified after the initial runtime pass:

- Compose renders `EMBED_MAX_USD_PER_RUN` as `"1"` when unset and preserves an explicit empty value as the opt-out.
- `PUID` and `PGID` are written to the s6 container environment; the refresh helper was invoked with a stub and confirmed to use `s6-applyuidgid -u 1234 -g 2345` for `gbrain sources refresh`.
- With a read-only fake SSH key mount and `PUID=1234 PGID=2345`, `.ssh-runtime`, copied private key, and `known_hosts` were created with expected ownership/modes (`1234:2345`, 0700/0600/0644).
- `SYNC_INTERVAL=0` fails initialization with a clear positive-integer validation error.
- Watchdog relaunch now confirms daemon liveness before counting a restart as successful; failed launches remain bounded by the retry limit.
- The image rebuilt successfully after the fixes.

Follow-up fixes pending validation:

- Autopilot env snapshots now use a same-directory temporary file created as the configured service user, so non-root installs can atomically replace `~/.gbrain/env`.
- Autopilot PID/log creation, redirection, and PID writes run as the configured service user. Before each launch, the root-owned watchdog only unlinks the PID path; the log is retained and appended across retries. It cannot follow a service-user-provided symlink with `chown` or `chmod`.
- The watchdog retries an initial failed launch, counts short-lived successful launches against its retry limit, resets that budget only after five minutes continuously alive, and records `running` after a confirmed later relaunch.
- Paid embedding caps must be a positive decimal (or explicitly empty); unsupported Docker builders fall back to `dpkg --print-architecture` when `TARGETARCH` is unavailable.

A disposable full container attempt also successfully reached all supervised services in classic mode; however the fixture database configuration did not support GBrain DB access after startup and therefore does not count as a full healthy database acceptance test. Managed mode rejected the fresh fixture’s source path before services started.

Still open: healthy database-backed startup and full Compose stack, root-mode end-to-end, real SSH remote/fingerprint behavior, enabled-autopilot watchdog relaunch, independent worker restart, upgrade dry-run, CRLF injection, unwritable-config failure, and managed-refresh identity against a real registered source. Do not label the migration production-ready until these are run.
