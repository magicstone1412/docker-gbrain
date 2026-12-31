# Operations Note: Syncing and Restoring a Brain from Git

This note covers operating `/data/brain` when it is stored in Git and another machine clones the repository, edits it, and pushes to a remote such as GitHub, as well as recovery after a failure when only the GitHub repository remains.

> **Scope:** The examples focus on `GBRAIN_MODE=managed`, which is the mode used by this repository's Compose deployment. Commands and refusal details can change between gbrain releases; when troubleshooting, follow the error and recovery suggestion from the version you are running.

## Prepare the brain repository

Start with the upstream recommended brain schema: [GBRAIN_RECOMMENDED_SCHEMA.md](https://github.com/garrytan/gbrain/blob/master/docs/GBRAIN_RECOMMENDED_SCHEMA.md). It describes the files and page conventions a brain repository should follow, so use it as the template when setting up `/data/brain` for the first time.

## Fresh initialization and startup failures

For a fresh database, mount an **empty** `/data/brain` (including no `.git` directory). Startup runs `gbrain init --content-root /data/brain` before creating the Git repository. It does not delete or adopt existing files; a populated directory needs an explicit upstream adoption or source registration workflow, which has not yet been verified here.

If fresh initialization fails, inspect `docker compose logs gbrain`, the database, configuration and brain directory. Startup leaves `$GBRAIN_HOME/.gbrain/.wrapper-init-pending` and blocks subsequent starts, including when a partial schema exists. Back up persistent data and resolve the cause and any partial initialization before removing the marker; delete data only in a disposable environment.

For an existing database, both classic and managed modes stop if the recorded nonempty source path differs from `BRAIN_DIR`. Startup does not rewrite it. Restore the intended mount/path or use a verified upstream migration procedure; back up the database and brain first.

These behaviors require an image containing the wrapper changes; Compose uses the published image, which must be rebuilt and published or replaced with an intentionally built local image.

## Enable or disable shared skills over MCP

Once the `gbrain` container is running, enable GBrain's shared-skills setting:

```sh
docker exec gbrain gbrain config set mcp.publish_skills true
```

Check the setting:

```sh
docker exec gbrain gbrain config get mcp.publish_skills
```

To disable it:

```sh
docker exec gbrain gbrain config set mcp.publish_skills false
```

The current Compose configuration bind-mounts `./.config` for GBrain configuration, so the setting normally persists across restarts. However, `gbrain init` can rewrite configuration; check the setting again after initialization or other configuration rewrites.

Enabling this setting does not itself grant client access or publish skill content. Access also depends on source policy, publication state, the MCP surface and client permissions; grant only the permissions needed. Remote and Pi access have not been verified end-to-end in this repository.

## Enable the shared-skills catalog

`mcp.publish_skills` is only the outer gate. Populating `gbrain://skills` (or the `list_skills`/`get_skill` MCP tools) requires the source-scoped shared-skills catalog introduced upstream in v0.53.0. The three layers are independent:

1. **Publication gate** — `mcp.publish_skills` (above). Controls whether skills can be published over remote MCP at all.
2. **Source adoption** — `config.shared_skills` per source. A source opts out by default until enabled:

   ```sh
   docker exec gbrain gbrain sources shared-skills default status --json
   docker exec gbrain gbrain sources shared-skills default on
   ```

   `conversations` (the DB-only archive) should stay off; it is not a skill-delivery path.

3. **Source policy + content** — the catalog is empty until skills are actually published into the source's content root (`/data/brain/skillpack.json` plus `/data/brain/skills/<name>/SKILL.md`) through `import_skill_proposal` or `put_skill`, and an owner-approved `set_skill_policy` exists for the classes/audiences you intend to share. Filesystem edits alone are proposals, not published revisions.

### One-time migration (writer protocol floor 2)

Enabling adoption for a source that already has a canonical root leaves the migration at `writer_not_quiesced` until the shared-skill writer protocol is activated. This is a one-time, host-side step:

```sh
# 1. Inspect what is pending
docker exec gbrain gbrain apply-migrations --migration 0.53.0 --dry-run --json

# 2. Quiesce writers. --confirm-quiesced is YOUR attestation that every
#    writer (serve, sync, autopilot, job worker, direct filesystem writers)
#    is stopped — gbrain does not isolate them for you.
#    s6-svc is NOT on the docker exec PATH; use the absolute path.
#    Down ALL five services; missing one leaves a hidden writer and
#    writer_not_quiesced will not clear. The container stays up so you can
#    still docker exec; only the MCP endpoint (serve) is briefly unavailable.
S6=/package/admin/s6/command/s6-svc
for s in autocommit autopilot-watchdog sync-loop serve job-worker; do
  docker exec gbrain $S6 -d /run/service/$s
done
# verify nothing is still running as a gbrain writer:
docker exec gbrain sh -c 'ps aux | grep "gbrain " | grep -v grep' || true

docker exec gbrain gbrain sources writer status --json   # take fresh admin_state
docker exec gbrain gbrain sources writer activate --shared-skills \
  --confirm-quiesced --dry-run --json
# review, then apply with the fresh admin_state:
docker exec gbrain gbrain sources writer activate --shared-skills \
  --confirm-quiesced --admin-intent writer_activate \
  --expected-state "<admin_state>" --json

# 3. Finish the migration and restart all services
#    Re-read admin_state first if any activate step already succeeded — it
#    changes after each applied command.
docker exec gbrain gbrain apply-migrations --migration 0.53.0 --yes
for s in autocommit autopilot-watchdog sync-loop serve job-worker; do
  docker exec gbrain $S6 -u /run/service/$s
done
# serve is the MCP endpoint; it should answer /health within a few seconds.
docker exec gbrain sh -c 'for i in 1 2 3 4 5 6 7 8 9 10; do wget -qO- http://127.0.0.1:7333/health && break || sleep 1; done' || true
```

The binding/claim for `default` → `/data/brain` usually already exists (it is created during managed-mode onboarding); check `sources writer status --json` `bindings` before attempting a `writer claim`. Do not downgrade the binary or disable the writer floor to undo activation — rollback means publishing a prior revision as a new revision.

### Publish skills after the catalog exists

- Validate a folder first: `gbrain skills check <folder> --target local --json`.
- Publish via `gbrain call --source default import_skill_proposal '<json>'` (requires `skill_editor`/`skill_publisher` scope on the token; the pi token is read-only and cannot publish).
- If no policy exists yet, an owner runs `set_skill_policy` (minimum prose-only example: `classes:["prose"]`, `audiences:["readers"]`, `allow_follow:true`, `expected_policy_epoch:null`).
- Clients then read `gbrain://skills` (schema_version 2) or call `list_skills`; both return the same authorized catalog.

This end-to-end flow has been exercised manually on the deployment host but is not yet covered by an automated check in this repository.
### Verify the writer activation

After `apply-migrations --migration 0.53.0 --yes` reports "no host action owed" for `default` and `/health` answers again:

```sh
# All five services should be back; serve owns the MCP endpoint.
docker exec gbrain sh -c 'ps aux | grep "gbrain " | grep -v grep'

# Writer status should show protocol_version 2 and no pending ownership stage.
docker exec gbrain gbrain sources writer status --json | grep -E 'protocol_version|skill_bundles|ownership|stage'

# The skills resource is now reachable but still empty until content is published.
docker exec gbrain gbrain call --source default list_skills '{"schema_version":2}' --json
```

### Publish the first skill

The catalog is empty until at least one skill is published into the source's content root. Two gates must be satisfied first:

1. **Source policy exists** — check with `gbrain call --source default get_skill_policy '{}' --json`. If absent, an owner token (`skill_publisher` scope; the pi token is read-only) approves one:

   ```sh
   docker exec gbrain gbrain call --source default set_skill_policy '{
     "classes": ["prose"],
     "audiences": ["readers"],
     "allow_follow": true,
     "expected_policy_epoch": null
   }' --json
   ```

2. **Skill content published** — `import_skill_proposal` requires the complete file set plus SHA-256 `expected_hashes` for every affected file and `skillpack.json`. For a first publish, build the proposal from a folder that already contains `SKILL.md` (plus any sibling files the skill references):

   ```sh
   # Stage files under the source content root first (this is a proposal,
   # not a published revision — import_skill_proposal is what commits it).
   docker exec gbrain gbrain skills check /path/to/skill --target local --json

   docker exec gbrain gbrain call --source default import_skill_proposal '<proposal-json>' --json
   ```

   `<proposal-json>` must include `source_id`, `expected_revision`, `request_id`, `files`, and `expected_hashes`. See upstream `docs/guides/shared-brain-skills.md` for the exact schema; the MCP `put_skill` tool accepts the same payload shape if you prefer calling it over `gbrain call`.

After publish, `list_skills` (schema_version 2) and the `gbrain://skills` resource return the same authorized catalog; `get_skill` still serves the legacy `cwd_walk_up` path for un-published local skills.


## Operating principles

- A commit pushed from another machine does **not automatically appear** in the brain host's checkout in managed mode.
- The upstream-supported way to bring remote commits into a managed checkout is:

  ```sh
  gbrain sources refresh default
  ```

  Then run the no-pull sync:

  ```sh
  gbrain sync --source default --no-pull
  ```

- This wrapper can refresh automatically before each sync cycle with:

  ```env
  GBRAIN_REFRESH_UPSTREAM=true
  ```

- **Do not run `git pull`, `git pull --rebase`, `git reset`, or manually edit page files in the managed checkout.** A managed worktree has its own owner/coordinator; direct Git writes may be refused or may leave the database and checkout out of sync.
- The safest way to change content from another machine is to use that machine as an **MCP client** and write through gbrain, rather than treating the brain host and the other machine as equal Git writers.

## Resolve file/database drift

### Understand drift

In `GBRAIN_MODE: managed`, every page write goes through gbrain so the database and file stay in sync. When you edit a file directly in `/data/brain`, the file differs from the database. gbrain calls this condition **drift**. A drifted page refuses coordinated writes (`source_changed`), and maintenance skips that page until you choose which side is authoritative.

### Check for drift

Run `gbrain doctor`. Drift is present if you see this line:

```text
[WARN] maintenance_write_drift: 1 page(s) have a canonical file that differs from the database ...
```

### Identify drifted pages

```bash
gbrain sources reconcile default --brain host --audit --conflicts
```

Only pay attention to slugs with `still_present.reason: "file_database_drift"` (`resolver` is the slug for `RESOLVER.md`). Slugs with `agrees` are old conflicts that are now reconciled, while `page_missing` means the page has been deleted. These two types need no action.

### Import the file into the database

Use `--prefer file`. Follow these steps:

```bash
# 1. Back up the file (very quick and recommended)
cp /data/brain/RESOLVER.md /tmp/RESOLVER.bak.md

# 2. Preview; nothing is written yet
gbrain repair file-drift --source default --all-drifted --prefer file

# 3. Apply, using the exact hash printed by step 2
gbrain repair file-drift --source default --all-drifted --prefer file --apply --expect <hash>

# 4. Check again
gbrain doctor
```

**When several pages have drifted, work through them one page at a time, starting with a preview.** For example, to fix drift in two files, RESOLVER.md and log.md, do the following:

**`resolver`:**

```bash
gbrain repair file-drift --source default --slug resolver --prefer file
```

**`log`:**

```bash
gbrain repair file-drift --source default --slug log --prefer file
```

Each command only prints a preview and its own hash. Read the list and the `exceptions` section carefully, then apply with the exact hash printed by **that preview command**:

```bash
gbrain repair file-drift --source default --slug resolver --prefer file --apply --expect <hash from the resolver preview>
```

The two pages have different hashes, so finish one page before running the preview for the other.

### Review the preview before applying

- `file-drift: 1 item(s) to repair` and `e.g. default:resolver`: the list contains only the page you edited. Because `--all-drifted` applies to every drifted page, stop if you see an unexpected page.
- `prefer_file: ... (exactly the preferred side)` and `import the file into the page`: gbrain will import the file content into the database.
- A line such as `unknown: ... page_missing` refers to pages that have been deleted. The command does not touch them, so you can ignore it.
- The `cost` line: normally one page needs to be embedded again, at nearly zero cost.

### What changes when preferring the file

According to the preview message, protected metadata remains from the database, tags are merged from both sides, protected takes and private fact rows are preserved. Your file is not changed because the command only imports the file into the database.

### Write the database over the file

Use `--prefer database` instead of `--prefer file`, following the same preview-then-apply process. Be careful because the file will be overwritten; back it up first.

### Handle `STOPPED: writer_lock_unavailable`

No. This is behavior also seen with `repair stale-atoms`: a one-off CLI command can lose write access partway through, while progress is saved. Run the same command again and it will continue. With only one file-drift page, it usually finishes immediately. Do not delete the `.lock` file or kill the `serve` process yourself.

### Resume autopilot

If you ran `gbrain autopilot pause`, remember to run `gbrain autopilot resume` when finished. The pause state survives `gbrain upgrade` and `--install`, so autopilot will not start running again automatically if you forget.

### Prevent drift from recurring

The most reliable approach is to edit pages through gbrain tools instead of editing files directly.

## Sync commits from another machine

Not by itself when the brain host is in managed mode.

This repository's entrypoint runs:

```sh
gbrain sync --source default --no-pull
```

That command does not pull or fast-forward the checkout from its remote. After another machine pushes to `origin`, the brain host may continue using the old checkout, and `gbrain doctor` may report that the upstream is ahead by one or more commits.

With `GBRAIN_REFRESH_UPSTREAM=false` (the default), refresh it manually on the brain host:

```sh
gbrain sources refresh default
gbrain sync --source default --no-pull
```

`refresh` fast-forwards the checkout and synchronizes the changes into the database. It is not an arbitrary merge operation.

## Refresh remote commits automatically

Yes. Set:

```env
GBRAIN_REFRESH_UPSTREAM=true
```

With Compose, put this in `.env` and recreate the service:

```sh
docker compose up -d --force-recreate gbrain
```

When enabled, the entrypoint performs this sequence before each sync cycle:

1. `gbrain sources refresh default`;
2. `gbrain sync --source default --no-pull`;
3. stale embedding, if an embedding key is configured.

The entrypoint's default `SYNC_INTERVAL` is `900` seconds; Compose overrides that default to `600` seconds.

Refresh is enabled only when:

- `GBRAIN_MODE=managed`; and
- the checkout has a remote named `origin`.

If refresh fails or is refused, the entrypoint logs the failure and still runs sync. Get the detailed reason with:

```sh
gbrain sources refresh default --dry-run
```

The variable is ignored in classic mode and when the repository has no `origin` remote.

## Risks of direct Git operations

It should not be the normal workflow in managed mode.

A managed checkout is a **managed worktree**. Page changes should go through gbrain's persistence coordinator (`put_page`, `edit_page`, `remember`, MCP, and similar paths), so the database, files, and Git durability are updated in the intended order.

A direct commit from another machine can produce several outcomes.

### 1. The remote is simply ahead

If the brain host has not written anything new, `sources refresh` can usually fast-forward the checkout to the other machine's commit. Sync then imports the change into the database.

### 2. Both sides have commits — history diverges

For example:

1. Another machine pushes commit `A` to the remote.
2. The brain host writes a page and creates local commit `B` before it sees `A`.
3. The remote and local checkout no longer have a simple fast-forward relationship.

Then:

- the owner's push may be rejected;
- `sources refresh` may be refused because the histories diverged or the checkout is busy;
- the page may already exist in the local database/files while its Git backup or remote synchronization is still pending;
- repeatedly failed effects may be parked and reported by `gbrain doctor` as `parked_effects`.

This is a **Git durability** problem. Do not solve it by arbitrarily rebasing or resetting a checkout that gbrain manages.

### 3. Both sides edit the same page

If the file and database change in incompatible ways, gbrain may refuse the operation with an error such as `file_database_drift` instead of silently overwriting one side.

If a remote commit has been detected but not imported, writes to that page may be refused with a state such as `pending_import`. Complete refresh/sync and read the exact `suggestion` in the error before retrying.

## Procedure when another machine must push

Keep the period with two active writers as short as possible:

1. **Prefer MCP/gbrain for writes**, rather than committing page files from another clone.
2. If you only need to read or draft, use a read-only clone; do not push to the canonical branch.
3. If committing from another machine is unavoidable:
   - verify the branch and remote before editing;
   - update that separate clone from the remote before starting;
   - edit only files the brain host is not currently writing;
   - make small commits and push promptly;
   - pause automated writers on the brain host while coordinating the handoff;
   - after the push, run on the brain host:

     ```sh
     gbrain sources refresh default --dry-run
     gbrain sources refresh default
     gbrain sync --source default --no-pull
     ```

   - verify:

     ```sh
     gbrain doctor --only sync_freshness
     gbrain doctor --only parked_effects
     gbrain sources writer status default --brain host --json
     ```

`git pull --rebase` on the **separate clone** is a preparation step for that clone. Do not run it in the managed checkout that gbrain uses as its canonical worktree.

## Handle a refused refresh

Do not remove owner markers, edit the database, reset `HEAD`, or force-push. First collect the specific reason:

```sh
gbrain sources refresh default --dry-run
gbrain sources writer status default --brain host --json
gbrain doctor --only sync_freshness
gbrain doctor --only parked_effects
```

Common causes include:

- **Diverged history:** local and remote each contain commits the other lacks. Follow the error's recovery instructions; do not guess with `git pull --rebase` on the canonical checkout.
- **Dirty checkout:** there are changes that the gbrain owner has not handled. Identify the process that made them before cleaning anything.
- **Another sync/refresh is active:** wait for it to finish, then retry.
- **Writer unavailable or refused:** inspect `writer status` and use the coordinator command named by the error.
- **Git push failure or parked effects:** fix the named cause (credentials, remote, branch protection, and so on), then use gbrain's recovery suggestion. Do not force-push to hide the failure.

If the situation is unclear, back up the database and the complete `brain/` directory before intervening. The database and Git checkout are separate data layers; one may contain a change even while the other is incomplete.

## Moving a VPS or brain host: handle `recovery_required` without `detail`

After moving the VPS or host that contains the brain, `write-request` may return `recovery_required` without a `detail`. This usually means the contents of `./brain` were preserved but the **root directory itself was recreated** on a different filesystem. Changing ownership with `chown` or moving the process to a non-root user is not the primary cause.

### Check the root fingerprint

Run these commands from the Compose directory to compare the reservation, stamp, database binding, and actual directory. Do not share the token or full owner IDs from their output.

```sh
# 1. Reservation: lock path and original fingerprint
grep -o '"\(root\|coordinationPath\|initialDevice\|initialInode\|initialBirth\)":"[^"]*"' ./state/.gbrain-owner-*.json

# 2. Stamp inside the brain directory
grep -o '"\(root\|device\|inode\|birth\)":"[^"]*"' ./brain/.gbrain-owner.json

# 3. Database binding
docker exec gbrain-postgres psql -U gbrain -d gbrain -Atc \
  "select local_path, coordination_path from persistence_host_bindings"

# 4. Actual directory identity
docker exec gbrain stat -c 'dev=%d ino=%i birth_sec=%W' /data/brain
```

The `root` and `coordinationPath` in the reservation, stamp, and database must be the expected paths. Compare the stamp/reservation `device`, `inode`, and creation time (`birth`) with the current `/data/brain`. For example, this indicates a recreated root:

| | At claim time (stamp = reservation) | Current (`/data/brain`) |
| --- | --- | --- |
| device | `65025` (`254:1`) | `2049` (`8:1`) |
| inode | `524624` | `266099` |
| directory creation time | 2026-06-15 13:50 UTC | **2026-11-22 12:11 UTC** |

When `inode` and `birth` both differ and `device` also differs, `/data/brain` is a different directory from the one that gbrain stamped. Copying or restoring the project with `cp -a` or `rsync -a` can preserve the `mtime` of `./brain` and its marker file while creating a new `inode`, `birth`, and possibly `device`. According to the upstream `assertPhysicalRootStamp`, this combination throws the generic `recovery_required` error without a `detail`.

### Fix with a self-transfer that confirms the relocated root

The upstream [`topologies.md#recreated-root`](https://github.com/garrytan/gbrain/blob/master/docs/architecture/topologies.md#recreated-root) runbook covers the case of the same path with a newly created root directory. `--confirm-relocated-root` only bypasses the physical-identity comparison. Gbrain still requires the token, brain ID, worktree ID, `root`, and `coordinationPath` in the stamp and reservation to match; otherwise it refuses the operation without changing anything.

Before proceeding, back up the database and ownership/configuration files:

```sh
docker exec gbrain-postgres pg_dump -U gbrain gbrain | gzip > gbrain-db-$(date +%F).sql.gz
tar czf gbrain-files-$(date +%F).tgz state brain/.gbrain-owner.json .config
```

For this Docker image, run each gbrain command as the host bind-mount user by adding `docker exec -u 1000:1000 gbrain` before the commands below. Replace `1000:1000` with the configured `PUID:PGID` when it differs.

```sh
# 1. Get the current admin_state and owner_epoch
docker exec -u 1000:1000 gbrain \
  gbrain sources writer status default --json | grep -E '"admin_state"|"owner_epoch"'

# 2. Prepare: read the result; this does not destroy data
docker exec -u 1000:1000 gbrain \
  gbrain sources writer transfer prepare default --self-transfer --confirm-relocated-root \
  --admin-intent writer_transfer_prepare --expected-state <admin_state>

# 3. Accept: get the manifest from step 2; fetch admin_state again before running
docker exec -u 1000:1000 gbrain \
  gbrain sources writer transfer accept default --path /data/brain \
  --expected-epoch <owner_epoch> --manifest <manifest_digest> \
  --self-transfer --confirm-relocated-root \
  --admin-intent writer_transfer_accept --expected-state <new_admin_state>
```

`admin_state` changes after every administrative operation, so do not reuse an old value from a log. `--confirm-relocated-root` must appear in **both prepare and accept**; omitting it from either step is refused with `writer_transfer_conflict`. If `prepare` is refused or fails, stop and inspect its output before running `accept`.

## Choose an operating mode

| Mode | Main behavior | Suitable for |
| --- | --- | --- |
| `classic` | The entrypoint runs an auto-commit watcher and `gbrain sync --repo /data/brain`. | A simple setup where the container is the only writer. |
| `managed` | The auto-commit watcher is disabled; gbrain's owner/coordinator handles writes; sync uses `--no-pull`. | A brain with explicit ownership, coordinated persistence, and remote MCP clients. |

In managed mode, `gbrain serve` must run with a source that has already been claimed and activated. Do not switch between modes while a writer is still active. Follow upstream's runbook to quiesce, deactivate/activate, and verify the state.

## Check data before a manual push

Not completely.

A push through gbrain's persistence path has its own durability and retry handling. A manual push from another clone does not pass through all of those safeguards; in particular, the owner's secret scan or other guards may not apply to a manual operation. Check secrets, the branch, and the content before pushing.

Do not commit:

- API keys, tokens, or credentials;
- private SSH keys;
- `.config`, runtime state, or sensitive data;
- files unrelated to the brain that happen to be inside the checkout.

## Recover when only the Git repository remains

According to the upstream documentation on rebuilding a brain from a Git repository (`system-of-record.md`, "Disaster recovery" section), the short answer is: **content that lives in files is recoverable; content that exists only in the database is not.** The steps below should be rehearsed in advance (see section 5).

### 1. What is recoverable from GitHub, and what is lost

Upstream declares the repository to be the system of record: the database is a derived cache, and `gbrain sync && gbrain extract all` rebuilds everything from the markdown. Read the limits of that claim carefully. A newer version of the same document states explicitly that the rebuild convention only applies to knowledge that actually lives in canonical files; DB-only pages, facts not yet written into fences, audit history, and site-specific credentials cannot be recovered from markdown. The README likewise notes that DB-only pages, unresolved facts, revision history, and operational state require a separate database backup. Your earlier `gbrain backup status` run warned about exactly this.

| Recoverable from Git | Lost (not in Git) |
|---|---|
| `.md` pages, frontmatter, tags | DB-only pages (written via `database_only`) |
| Links, timelines, takes, facts inside fences in files | Facts not yet written into fences, `page_versions` history |
| Chunks and embeddings (rebuilt, **costs embed spend**) | `oauth_clients`, `access_tokens` (Hermes must be re-issued) |
| `RESOLVER.md`, `schema.md`, `gbrain.yml` if committed | `.config` settings, custom schema packs, audit logs |
| | `raw_data`, job queues, `dream_verdicts` (the last one can be rebuilt with `dream retriage --force`) |
| | Owner state: reservation, stamp, `admin_state`, `git_durability` |
| | `trust claim-sources` classifications; pages under `db_only`/gitignored paths |

Also, **only what was actually pushed is recoverable.** Untracked files: if the machine is lost before durability is enabled, they are gone. Check regularly: `git -C ~/docker/gbrain/brain status` and `git -C ~/docker/gbrain/brain log origin/master..HEAD` must be empty.

### 2. What you need outside of Git

- The compose file, `entrypoint.sh`, and Dockerfile. `~/docker/gbrain` is **not a Git repository**, so it is lost with the machine. Put these files in a separate repository (no secrets) together with a `.env.example`.
- API keys (Voyage, OpenAI), the SSH key with access to the `brain` repository, and the Postgres password. They can be re-issued, but you need somewhere to keep them (a password manager).
- The image: `skywirex/gbrain` on Docker Hub, or the Dockerfile to rebuild it. Record the tag and digest.
- `~/gbrain-backup/` currently sits on the same VM; it does not help if the machine is lost.

### 3. Recovery procedure (fresh environment, only GitHub left)

1. Rebuild the wrapper directory: compose, `.env` (new keys), and **empty** `./.config` and `./state`.
2. Clone the repository into a **separate** directory for inspection and backup. Check `git -C <clone> ls-files | grep -i gbrain-owner` for committed old stamp files. Do not place this clone at `./brain` before fresh initialization: its `.git` directory makes the content root nonempty.
3. The previous clone-and-start procedure is incompatible with fresh initialization. A supported procedure to import or adopt the existing Git content into a fresh brain has not yet been verified for this wrapper; stop and validate the version-specific upstream workflow in a disposable environment before restoring production data.
4. If you want to be proactive: inside the container run `gbrain sync --repo /data/brain`, then `gbrain extract all` (rebuild links, timelines, facts, takes), then `gbrain embed --stale` (preview with `--dry-run` first because it costs money).
5. Verify: compare `gbrain stats` against the baseline numbers you saved (821 pages, 3843 chunks, 755 links, 148 tags, 118 timeline; the page count may differ slightly because the old DB still had soft-deleted pages), then `gbrain doctor`.

### 4. What to redo after the data is back

1. Re-issue credentials for Hermes (new token or OAuth client) and update its configuration.
2. `gbrain trust claim-sources` (reclassify "your notes").
3. Restore hand-tuned configuration keys (`backup.remote_timeout_ms`...); custom schema packs must be recreated.
4. **Claim + activate again** following `gbrain-managed-migration-plan.md` (phases 2 through 4, skipping the old backup parts), then enable `git-durability` immediately. This time it is easier because the brain is new and clean.
5. Clean up test data and verify that `ls-remote` matches HEAD.

A variant: if you lost only the database but still have `./brain`, `./state`, and `./.config`, do not reuse a checkout that already carries a stamp and reservation, because they reference a brain id that no longer exists in the database. I have not verified how gbrain handles that. Keep backups and validate a version-specific recovery procedure in a disposable environment before proceeding.

### 5. Prepare in advance so recovery actually works

1. **Verify GitHub is always up to date:** enable durability, run `gbrain backup check`, and periodically compare `git rev-parse HEAD` against `git ls-remote origin master`.
2. **`pg_dump` regularly to another machine** (object storage or another machine, encrypted). The DB-only items in the table above can only be saved this way.
3. **Once an import/adoption procedure is verified, rehearse recovery** in a separate compose project: different project name, its own Postgres and `./brain`, no published port 7333, no `BRAIN_REMOTE`, `AUTOPILOT_ENABLED=false`, no embed key (the entrypoint will run `--no-embedding`, costing nothing). Important: set `git remote set-url --push origin no_push` in the rehearsal checkout so it can never push to the real GitHub. Compare `gbrain stats` after `sync` and `extract all` against the baseline. Do this once a quarter.

## Upstream references for troubleshooting

- [Topologies — gbrain](https://github.com/garrytan/gbrain/blob/master/docs/architecture/topologies.md): ownership, claim/activate, and managed persistence.
- [Shared-checkout Git](https://github.com/garrytan/gbrain/blob/master/docs/guides/shared-checkout-git.md): why direct Git operations are unsafe on managed worktrees and how checkout/remote handling works.
- [Write refusals](https://github.com/garrytan/gbrain/blob/master/docs/guides/write-refusals.md): refusal codes, causes, and recovery suggestions.
- [Troubleshooting](https://github.com/garrytan/gbrain/blob/master/docs/guides/troubleshooting.md): doctor commands and sync/effect diagnosis.

The upstream `master` pages may describe a newer release than the image you are running. When they differ, use the error message, `gbrain --version`, and the documentation shipped for that exact version as the source of truth.
