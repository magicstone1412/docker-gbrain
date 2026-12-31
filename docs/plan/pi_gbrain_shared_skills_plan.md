# Pi GBrain Shared Skills Plan

## Goal

Make a deliberately selected, customizable set of GBrain skills available to the Pi agent through the GBrain MCP resource `gbrain://skills`. Do not install or expose every upstream skill by default.

## Checklist

- [ ] Verify the pinned GBrain version, seed candidates, manifest format, and shared-skills commands.
- [ ] Review and select an explicit allowlist of skills and their ownership policy.
- [ ] Verify source adoption, publication policy, MCP surface, and Pi authorization.
- [ ] If seeding is approved, define and implement it without overwriting operator content.
- [ ] Document any runtime variables, startup changes, mounts, and image pins.
- [ ] Test catalog discovery and revision-bound skill retrieval with disposable state.
- [ ] Verify persistence, publication changes, and permission boundaries; verify offline seeding if implemented.
- [ ] Record versions, policy and grant configuration, and acceptance results.

## Architecture

- GBrain is the canonical publisher and authorization boundary for skills.
- The persistent brain content source holds the selected skill pack alongside existing brain content. In this deployment, the intended persistent location is `/data/brain/`, backed by the Compose brain mount.
- Pi discovers the authorized catalog and revision-bound skill content through `gbrain://skills`; it does not load skills from a container-local plugin directory.
- Upstream `/app/plugin/skills/` may be used as a source for reviewed initial seed files. It is not the runtime catalog and must not be copied wholesale.
- The operator owns the selected set and may add, remove, or customize skills. The image can provide seed content but must not overwrite operator content after initialization.

Intended content shape (subject to the pinned GBrain version's actual manifest requirements):

```text
/data/brain/
  skillpack.json
  skills/
    <selected-skill>/SKILL.md
    <custom-skill>/SKILL.md
  ...existing brain content...
```

## Selection and Ownership

1. Maintain an explicit, reviewed allowlist of skills to seed; do not treat upstream `skills/` or `plugin/skills/` as an all-inclusive default.
2. Include only skills appropriate for the Pi workflows and granted MCP capabilities. Skill instructions do not themselves grant tools, filesystem access, credentials, or execution authority.
3. Keep canonical skill content in the persistent brain source so it survives container recreation and can be managed with the existing brain persistence/Git workflow.
4. Treat the container image as an optional source of first-run seed files only. Seed only missing files; never replace an existing manifest or skill body.
5. Do not fetch or update skills from the network during container startup. Pin the upstream source revision used to prepare seed content.
6. After initial seeding, changes are operator-controlled through reviewed brain/Git edits and the GBrain shared-skill publication workflow. Image upgrades must not silently change published skill content.

## GBrain Publication and Authorization

Files existing under the brain root are not by themselves proof that Pi can read a shared-skill catalog. The implementation must use the shared-skills mechanism supported by the exact GBrain version and complete its required source migration/adoption, publication policy, catalog projection, and client authorization steps.

Before enabling Pi access:

- Verify the pinned GBrain version supports the `gbrain://skills` resource and the expected resource payload.
- Verify the content root and `skillpack.json` format expected by that version; do not assume a manifest from a different upstream commit is compatible.
- Review the source's shared-skills policy and publish only the intended file classes and audiences.
- Grant the Pi principal only the discovery/read/follow permissions required for this workflow. Following skills is not editor or publisher authority.
- Confirm the MCP surface used by the deployment exposes shared-skill discovery. The upstream guide says the `starter` surface includes it while `verbs` does not; verify the actual deployed version and configuration.
- Verify Pi reads the catalog and fetches relevant skill bodies by qualified identity and immutable revision, rather than using an unqualified name or stale local copy.

## s6 and Deployment Changes (Future Implementation)

No runtime changes are part of this architecture document. If implementation is approved, keep startup behavior minimal:

1. Seed only when explicitly enabled or when the deployment's documented first-run default enables it.
2. Add an s6 initialization step under `rootfs/etc/cont-init.d/` after `30-git-repo` and before supervised services start. Run brain content operations as the configured target uid/gid; determine any additional ordering from the verified source and publication workflow.
3. Copy only allowlisted seed files that are absent from the persistent brain root.
4. Preserve all existing files and fail or warn clearly on incompatible manifests; never silently replace operator data.
5. Avoid runtime network access for seed installation.

Compose defaults and s6 runtime defaults must be documented separately, as is the existing repository convention. Any new variable, startup behavior, mount, or image pin must be documented in `README.md` and `AGENTS.md` in the same implementation change.

## Version and Compatibility Checks

Before implementing:

- Verify the deployed image's actual GBrain version: CI currently pins `v0.60.889.0` in `GBRAIN_VERSION`, while Compose uses a published image tag and a direct Docker build defaults to resolving the latest tag. Compare the verified build source with the requested upstream skills commit `2d2cab6cafe272f648c13aacaedc7d342329bd10`.
- Establish whether the current built `/app` contains a compatible `plugin/skills/` set and manifest. Do not assume `GBRAIN_VERSION` and the skills commit are equivalent.
- Inspect the exact seed candidates, dependencies/assets, licensing/provenance, and manifest schema.
- Confirm shared-skills migration/adoption and publication commands available in the pinned binary; upstream documentation can evolve independently of the image pin.
- Determine the Pi MCP connection's authorization and surface configuration, and test `gbrain://skills` end to end against a disposable brain.

## Acceptance Criteria

- Only explicitly selected skills are published; if seeding is implemented, only the explicit allowlist is seeded. Unrelated upstream skills are absent from the catalog.
- Existing user skill files and manifests survive container restart, recreation, and image upgrade unchanged.
- If seeding is implemented, a missing allowlisted seed can be initialized without network access for seed retrieval; PostgreSQL and other required startup dependencies remain available.
- A customized skill persists in the brain volume and is visible to Pi at its published revision.
- Pi can enumerate the authorized catalog and retrieve a selected skill body through `gbrain://skills`.
- Removing or changing a skill follows GBrain's revision/publication rules; no direct filesystem change is mistaken for a committed shared-skill revision.
- Skills do not implicitly expand Pi's MCP operations, credentials, or execution permissions.
- Verification uses disposable state and records the exact image/source versions and policy/grant configuration.
- Verify seed and publication behavior in both classic auto-commit/sync and managed refresh/sync modes without treating a Git change as a published revision.

## Out of Scope

- Installing a Codex or Claude Code plugin into the container.
- Copying every upstream skill into the brain.
- Updating skill content automatically on every container start or image upgrade.
- Granting Pi skill editing, publishing, arbitrary script execution, or additional MCP authority.
- Changing the current published-image Compose strategy unless a separate implementation decision requires it.

## Risks

- A seed directory or manifest incompatible with the pinned GBrain version may fail migration or remain invisible to the shared catalog.
- Correct files can remain undiscoverable if source adoption, publication policy, MCP surface, or Pi authorization is incomplete.
- Direct Git edits may be proposals rather than live catalog revisions once shared publication is active.
- Seeding must never overwrite user-managed brain content; the brain volume is persistent user data.
