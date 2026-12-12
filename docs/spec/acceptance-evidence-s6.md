---
title: S6 migration acceptance evidence
date: 2026-12-12
status: partial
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

The following acceptance cases remain open: root-mode end-to-end, real SSH key/remote behavior, enabled-autopilot watchdog restart, an unknown `PUID`, full Compose stack, independent worker restart, upgrade dry-run, CRLF injection, and the unwritable-config failure path. Do not label the migration production-ready until these are run.
