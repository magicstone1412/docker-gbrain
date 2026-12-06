---
spec_version: 0.1.0
date: 2026-12-06
status: draft-needs-version-verification
upstream:
  gbrain_version: v0.60.809.0
  candidate_skill_source_commit: 2d2cab6cafe272f648c13aacaedc7d342329bd10
consumer: Pi agent via GBrain MCP resource gbrain://skills
---

# Pi GBrain Shared Skills Specification

## 1. Purpose

Specify how a Pi agent discovers and reads a deliberately selected, operator-customizable set of GBrain skills through the MCP resource `gbrain://skills`.

GBrain is the canonical catalog, revision, and authorization boundary. The system MUST NOT expose every upstream skill by default, install a Codex/Claude plugin as a substitute for shared skills, or treat a file copied into the brain directory as automatically published or readable.

This specification describes the desired contract. It does not implement runtime changes. Items marked **Open / verification gate** must be resolved against the exact GBrain binary and Pi MCP client before implementation is considered complete.

## 2. Scope

In scope:

- A reviewed allowlist of seed skills, separate from upstream's full `skills/` and curated `plugin/skills/` collections.
- Persistent storage of selected and operator-authored skill content with the brain content source.
- Safe first-run seeding, if seeding is enabled.
- GBrain publication, authorization, and revision semantics required for Pi to discover the catalog.
- Pi's read path through `gbrain://skills`.
- Version compatibility and disposable-state acceptance tests.

Out of scope:

- Installing or configuring Codex/Claude plugins in the image.
- Automatically mirroring all upstream skills.
- Updating or replacing skills on every container start or image upgrade.
- Giving Pi skill-editor/publisher authority, extra MCP tools, arbitrary execution, or host filesystem access through the skill mechanism.
- Changing the published-image Compose deployment strategy unless separately approved.

## 3. Terms

- **Seed set**: explicitly allowlisted skill files packaged with or otherwise locally available to the image for optional first-run initialization.
- **Canonical skill**: a skill revision published and exposed by GBrain's shared-skills mechanism.
- **Brain content root**: the persistent content source mounted at `/data/brain` by the current deployment.
- **Pi principal**: the separately authorized MCP identity used by the Pi installation.
- **Qualified identity**: GBrain's source/brain-scoped skill identity returned by the catalog; clients must use the returned identity, not construct one from a display name.

## 4. Normative Requirements

### 4.1 Selection and provenance

1. The published set MUST be an explicit, reviewed allowlist. An absent or empty allowlist MUST NOT mean "copy all upstream skills".
2. The initial allowlist MUST be recorded in a version-controlled, reviewable form before implementation. Each entry MUST identify its upstream source path and pinned source revision, or be marked operator-authored.
3. The candidate upstream revision is `2d2cab6cafe272f648c13aacaedc7d342329bd10`; it MUST NOT be assumed compatible with the GBrain application tag `v0.60.809.0` until verified.
4. Only required files for selected skills may be seeded. Declared assets/dependencies MUST be reviewed and included only if the pinned GBrain publication model supports and authorizes them.
5. Skill text is instruction content, not an authority grant. Reading a skill MUST NOT itself grant tools, operations, credentials, filesystem paths, package installation, spending, or script execution.

**Open / verification gate:** choose and approve the actual skill names and file closure. This SPEC intentionally does not invent the allowlist.

### 4.2 Persistent ownership

1. Canonical skill content MUST be associated with the persistent brain content source, not a disposable container-only directory.
2. In the current Compose layout, `/data/brain` is the intended persistent root. The exact manifest/layout MUST follow the pinned GBrain version; the illustrative `skillpack.json` and `skills/<name>/SKILL.md` layout in the plan is not normative until validated.
3. Operator-customized skill content MUST survive container restart, recreation, and image upgrade.
4. Image-provided seed content MUST never overwrite an existing manifest, skill, or user file.
5. Startup MUST NOT fetch skill content from the network.
6. Image upgrades MUST NOT silently update canonical skill bodies or revisions.

### 4.3 Seed behavior

1. Seeding is permitted only for entries in the reviewed allowlist.
2. Seeding MUST be idempotent and limited to genuinely absent target files.
3. If a destination file exists, its bytes MUST be preserved. A mismatch between an existing manifest/skill and the seed MUST be reported as a conflict; it MUST NOT be auto-resolved by overwrite.
4. An incompatible or malformed existing manifest MUST NOT be replaced. Startup behavior for this conflict (fatal or warning) MUST be selected and documented before implementation.
5. Seeding MUST occur only after the persistent brain root is available and initialized, and before any required publication/sync step. Exact ordering depends on the pinned GBrain workflow.
6. Seeding MUST be explicitly controlled or use a documented Compose first-run default. Entrypoint and Compose defaults MUST be documented independently.

**Open / verification gate:** decide whether seeding is enabled by default for fresh deployments, and define exact conflict exit behavior. Existing deployments must not receive an implicit destructive migration.

### 4.4 Publication and authorization

1. Pi MUST read skills from GBrain's authorized shared catalog, not directly from `/app/plugin/skills`, the container filesystem, or a locally copied stale cache treated as canonical.
2. Before Pi access is enabled, the selected brain source MUST complete the migration/adoption and publication steps required by the pinned GBrain version.
3. Publication policy MUST be reviewed and limited to the selected skill file classes and intended audience. Private content and unselected upstream skills MUST remain undisclosed.
4. The Pi principal MUST have only the discovery/read/follow capabilities required by the chosen GBrain flow. It MUST NOT receive `skill_editor`, `skill_publisher`, policy administration, or write permission solely to read/follow skills.
5. The MCP surface MUST expose shared-skill discovery and resource reads. A surface that omits skill discovery MUST fail acceptance; changing the surface must not silently broaden unrelated authority.
6. Filesystem or Git changes MUST NOT be reported as a published revision unless the pinned GBrain workflow has committed and projected that revision.
7. Pi MUST use the qualified identity and immutable revision returned by the catalog for subsequent body/asset reads. Ambiguous unqualified skill names MUST NOT be used to select content.
8. Authorization or policy denial MUST fail closed: Pi receives no body/assets it is not authorized to read.

**Open / verification gate:** confirm the exact migration/adoption, policy, principal grant, resource URI payload, and MCP surface requirements for `v0.60.809.0`. Upstream documentation for another commit is informative, not proof of compatibility.

### 4.5 Pi read behavior

1. Pi MUST be able to request `gbrain://skills` using its configured GBrain MCP connection.
2. The catalog MUST identify available skills sufficiently for selection and return the qualified identity and revision required for a revision-bound read.
3. Pi MUST retrieve only relevant skill bodies and declared, authorized assets; it SHOULD NOT fetch the full body of every skill on every prompt.
4. If the catalog is empty, unavailable, unauthorized, or unsupported by the connected server, Pi MUST continue without pretending a skill was loaded. The failure MUST be observable to the operator without logging secrets.
5. If a requested revision is stale or unavailable, Pi MUST refresh/re-enumerate the authorized catalog and retry only with a currently returned identity/revision. It MUST NOT silently substitute a same-named skill from another source.
6. Skill content MUST NOT be executed merely because it was read. Any action remains subject to Pi's existing tools, permissions, and user/task policy.

**Open / verification gate:** validate the Pi MCP resource-read implementation and its behavior for pagination, resource links, revision errors, and cache invalidation.

### 4.6 Lifecycle and customization

1. Operators MUST be able to customize existing skills and add operator-authored skills through the GBrain-supported publication workflow.
2. Changes MUST create or update catalog revisions according to GBrain's concurrency and publication rules; a local file edit alone is not a successful publication receipt.
3. Removal MUST use the supported deletion/tombstone workflow when shared publication is active; deleting a file directly MUST NOT be assumed to revoke an already published revision.
4. Seed changes MUST NOT be used as an implicit upgrade mechanism for existing installations.
5. The owner MUST be able to inspect which skills and revisions are published and which Pi principal is authorized to follow/read them using supported GBrain operations.

## 5. Runtime and Repository Integration

No runtime variable or entrypoint behavior is introduced by this SPEC alone.

If a later implementation adds seeding or startup checks:

- Keep changes limited to the image, entrypoint, Compose, and documentation boundaries of this repository.
- Do not put skill logic in upstream application code, which is not maintained locally.
- Preserve existing brain data and current classic/managed sync semantics.
- Document any runtime variable, startup step, mount, or image/version change in `README.md` and `AGENTS.md` in the same change.
- Preserve Compose's published-image model unless a separate deployment decision approves local builds.
- Never log credentials, tokens, or credential-bearing URLs.

## 6. Error and Conflict Requirements

| Condition | Required behavior |
|---|---|
| No configured seed set | Do not seed upstream skills implicitly. |
| Existing target skill file | Preserve bytes; do not overwrite. |
| Existing manifest conflicts with seed | Report conflict; preserve all existing content. Fatal-versus-warning behavior remains an implementation decision to resolve. |
| Network unavailable at startup | No effect; startup seeding must use local image content only. |
| Shared-skills migration/policy incomplete | Do not claim Pi skills are available; report the missing prerequisite. |
| Pi lacks discovery/read/follow authorization | Fail closed; do not expose skill bodies or assets. |
| Catalog resource unsupported | Do not synthesize a catalog from local upstream copies. |
| Revision unavailable or stale | Refresh catalog and use only a returned current qualified identity/revision. |
| Skill body contains an instruction to exceed agent authority | Treat as untrusted instruction content; existing agent permissions remain unchanged. |

## 7. Acceptance Criteria

Implementation conforms only when all applicable criteria pass against disposable state:

1. The selected allowlist is explicit, reviewed, and smaller than the complete upstream collections; no unselected upstream skills appear in the published catalog.
2. The exact application image version and skill source revision are recorded, and their layout/manifest compatibility is demonstrated.
3. A first-run seed uses no network and creates only allowlisted, absent files.
4. Repeated startup, container recreation, and image upgrade preserve all pre-existing custom skills and manifests byte-for-byte.
5. A deliberate conflict test proves that an existing file is never overwritten and produces the documented error/warning.
6. The GBrain source migration/adoption and publication policy are verified using the pinned binary and disposable database/content root.
7. An authorized Pi principal enumerates the catalog through `gbrain://skills` and reads a selected skill at the exact returned revision.
8. An unauthorized principal cannot read the protected catalog/body/assets.
9. A stale revision cannot cause same-name substitution from a different source; catalog refresh behavior is verified.
10. Adding, editing, and removing a skill through the supported publication flow result in the expected catalog revision/tombstone; raw filesystem changes are not mistaken for publication.
11. Skill instructions do not add MCP permissions or cause automatic code/script execution.
12. Static checks (`sh -n` and `git diff --check`) pass for any shell/config changes; Docker/runtime tests use disposable resources only.

## 8. Required Test Matrix

| Test | Setup | Pass condition |
|---|---|---|
| Fresh seed | Empty disposable brain; seed enabled | Only allowlisted files appear; no network fetch. |
| Seed disabled | Empty disposable brain; seed disabled | No skill files are added by the image. |
| Existing custom content | Pre-create a custom skill and manifest | Startup preserves exact bytes. |
| Seed conflict | Pre-create an allowlisted path with different content | No overwrite; expected diagnostic/exit behavior. |
| Restart and image upgrade | Publish/customize content, restart/recreate with same and newer image | No silent body/manifest changes. |
| Authorized Pi read | Properly authorized disposable Pi principal | Catalog and selected revision-bound body are readable. |
| Unauthorized read | Principal without required authorization | Catalog/body is denied without leakage. |
| Unsupported surface/server | Disable required surface or use older server fixture | No fabricated local fallback; clear unavailable state. |
| Revision change/removal | Publish edit and tombstone using supported API | New revision/removal is reflected; stale reads handled correctly. |
| Network isolation | Disable outbound network during startup | Seeding and startup behavior remain correct. |

## 9. Implementation Gates

Do not begin runtime implementation until these are resolved:

1. **Allowlist:** names, provenance, and required file/assets for each initial seed.
2. **Version compatibility:** whether GBrain `v0.60.809.0` supports this shared-skills resource and the candidate source commit's manifest/layout.
3. **Canonical layout:** exact content-root ownership and manifest schema required by the pinned binary.
4. **Publication procedure:** exact migration/adoption, source policy, catalog projection, Pi grant, and any required MCP surface setting.
5. **Pi behavior:** exact resource protocol, pagination, revision handling, and caching behavior.
6. **Conflict/default policy:** seed default for fresh deployments and fatal-versus-warning behavior for manifest or file conflicts.
7. **Verification environment:** disposable PostgreSQL, content root, and independent Pi principals; no production `.config`, brain, or credentials.

Any gate that cannot be verified against the pinned image must remain explicitly unsupported or require a GBrain image upgrade; it must not be filled by assumptions from current upstream `master` documentation.

## 10. Relationship to the Plan

`PI_GBRAIN_SHARED_SKILLS_PLAN.md` describes the intended architecture and implementation work breakdown. This SPEC defines the behavior and acceptance contract. The plan MUST be updated after the verification gates are resolved so it names the selected seed policy, compatible layout, supported GBrain commands, and tested Pi access flow.

## 11. Change History

- `0.1.0` (2026-12-06): initial draft. Captures selected/custom shared skills, persistent ownership, non-destructive seeding, GBrain publication/authorization, Pi resource reads, and explicit compatibility gates. Not runtime-verified.
