---
spec_version: 0.2.1
date: 2026-12-06
status: draft-blocked-pending-upstream-and-pi-verification
reviewed_on: 2026-12-06
upstream:
  gbrain_version: v0.60.889.0
consumer: Pi agent via GBrain MCP resource gbrain://skills
---

# Pi GBrain Shared Skills Specification

## 1. Purpose

Specify how a Pi agent discovers and reads a deliberately selected, operator-customizable set of GBrain skills through the MCP resource `gbrain://skills`.

GBrain is the canonical catalog, revision, and authorization boundary. The system MUST NOT expose every upstream skill by default, install a Codex/Claude plugin as a substitute for shared skills, or treat a file copied into the brain directory as automatically published or readable.

This specification describes the desired contract. It does not implement runtime changes. Remaining compatibility gates must be resolved against the exact GBrain binary and Pi MCP client before implementation is considered complete.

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
- **Seed pack**: the complete reviewed seed set and its manifest in one seed operation. Conflict preflight and skip behavior apply to the whole pack, even when it contains multiple skills.
- **Canonical skill**: a skill revision published and exposed by GBrain's shared-skills mechanism.
- **Brain content root**: the persistent content source mounted at `/data/brain` by the current deployment.
- **Pi principal**: the separately authorized MCP identity used by the Pi installation.
- **Qualified identity**: GBrain's source/brain-scoped skill identity returned by the catalog; clients must use the returned identity, not construct one from a display name.

## 4. Normative Requirements

### 4.1 Selection and provenance

1. The published set MUST be an explicit, reviewed allowlist. An absent or empty allowlist MUST NOT mean "copy all upstream skills".
2. The initial allowlist MUST be recorded in a version-controlled, reviewable form before implementation. Each entry MUST identify its upstream source path and pinned source revision, or be marked operator-authored.
3. Seed content MUST come from the reviewed GBrain `v0.60.889.0` source tree unless a different source revision is separately verified for the pinned binary. Another revision MUST NOT be assumed layout- or schema-compatible.
4. Each allowlist entry MUST enumerate its exact relative file paths and pinned bytes; seeding MUST NOT use globs or recursively copy a source directory. Declared assets/dependencies MUST be reviewed and included only if the pinned GBrain publication model supports and authorizes them. The closure MUST be validated against the pinned version's inventory limits before any write: reject absolute paths, traversal, paths outside the pack, symlinks, hard links, excessive depth, and files/counts/total bytes over the verified limits. Record the verified limits used by implementation.
5. Skill text is instruction content, not an authority grant. Reading a skill MUST NOT itself grant tools, operations, credentials, filesystem paths, package installation, spending, or script execution.

**Open gate:** choose and approve the actual skill names and file closure. This SPEC intentionally does not invent the allowlist. Seeding is optional; deployments without an approved seed set use operator-authored content only.

### 4.2 Persistent ownership

1. Canonical skill content MUST be associated with the persistent brain content source, not a disposable container-only directory.
2. In the current Compose layout, `/data/brain` is the persistent source checkout. Shared-skill content root, manifest, and adoption flow MUST use the paths and schema supported by GBrain `v0.60.889.0`; do not assume that the checkout root itself is the shared-skill content root.
3. Operator-customized skill content MUST survive container restart, recreation, and image upgrade.
4. Image-provided seed content MUST never overwrite an existing manifest, skill, or user file.
5. Startup MUST NOT fetch skill content from the network.
6. Image upgrades MUST NOT silently update canonical skill bodies or revisions.

### 4.3 Seed behavior

1. If seeding is implemented, it is permitted only for entries in the reviewed allowlist, using their exact enumerated file closure; recursive directory copies and unreviewed files are forbidden. Seeding is not required to enable shared-skill discovery.
2. If seeding is implemented, before writing anything startup MUST preflight the complete seed pack: its local closure, manifest compatibility, inventory limits, and every target path. Reject unsafe paths, symlinks, hard links, excessive directory depth, and any file/count/total-byte limit violation. A target conflicts if it exists with bytes different from the seed, has an incompatible type, or violates the manifest boundary. If any target conflicts, perform no writes from the seed pack.
3. Only after the whole seed pack passes preflight may seeding add genuinely absent target files. Existing files MUST retain their exact bytes; an existing target with identical bytes is preserved and is not a conflict.
4. An existing manifest is a pack boundary and MUST never be modified by seeding. Additional seed files may be added only when the valid existing manifest already declares that exact skill and compatible file closure under the pinned schema and every target in the seed pack passed preflight. If it does not declare the seed, is malformed, incompatible, or any target conflicts with the seed, report a conflict and add no files from that seed pack.
5. If no manifest exists, seed only when the brain root has no pre-existing skill-pack files that would become unmanifested or be claimed by the new manifest. Validate the complete reviewed manifest and file closure first, write only absent files, and install the new manifest last. Existing skill-pack files without a manifest are a conflict; preserve them and add nothing.
6. A conflict MUST preserve all existing content and prevent partial additions from the affected seed pack. Fatal-versus-warning startup behavior MUST be selected and documented before implementing seeding.
7. Seeding MUST occur only after the persistent brain root is available and initialized, and before any required publication/sync step. Exact ordering depends on the pinned GBrain workflow.
8. If seeding is implemented, its opt-in/default behavior and conflict diagnostics MUST be documented independently from the publication gate.

**Open gate (only if seeding is implemented):** decide whether seeding is enabled by default for fresh deployments, and define exact conflict exit behavior. Existing deployments must not receive an implicit destructive migration.

### 4.4 Publication and authorization

1. Pi MUST read skills from GBrain's authorized shared catalog, not directly from `/app/plugin/skills`, the container filesystem, or a locally copied stale cache treated as canonical.
2. Before Pi access is enabled, the selected brain source MUST complete the migration/adoption and publication steps required by the pinned GBrain version.
3. Publication policy MUST be reviewed and limited to the selected skill file classes and intended audience. Private content and unselected upstream skills MUST remain undisclosed.
4. The Pi principal MUST have only the discovery/read/follow capabilities required by the chosen GBrain flow. It MUST NOT receive `skill_editor`, `skill_publisher`, policy administration, or write permission solely to read/follow skills.
5. The MCP surface MUST expose shared-skill discovery and resource reads. A surface that omits skill discovery MUST fail acceptance; changing the surface must not silently broaden unrelated authority.
6. Filesystem or Git changes MUST NOT be reported as a published revision unless the pinned GBrain workflow has committed and projected that revision.
7. Pi MUST use the qualified identity and immutable revision returned by the catalog for subsequent body/asset reads. Ambiguous unqualified skill names MUST NOT be used to select content.
8. Authorization or policy denial MUST fail closed: Pi receives no body/assets it is not authorized to read.

**Blocking verification gate:** Before implementation, confirm that the deployed image actually runs `v0.60.889.0` (Compose uses a published image tag), then verify against that image that `mcp.publish_skills` exists, how it is initialized, and whether disabled/enabled behavior matches this specification. Static inspection of the pinned source shows that fresh `gbrain init` can set it to `true`, so the desired disabled deployment default is not an established upstream default. Record disposable-runtime test evidence and resolve any default mismatch before implementation. Also verify the exact migration/adoption, policy, principal grants, resource URI payload, MCP surface configuration, and Pi resource-read implementation. Until then, this paragraph is a proposed contract based on upstream documentation, not verified runtime evidence.

### 4.5 Pi read behavior

1. Pi MUST be able to request `gbrain://skills` using its configured GBrain MCP connection.
2. The catalog MUST identify available skills sufficiently for selection and return the qualified identity and revision required for a revision-bound read.
3. Pi MUST retrieve only relevant skill bodies and declared, authorized assets; it SHOULD NOT fetch the full body of every skill on every prompt.
4. If the catalog is empty, unavailable, unauthorized, or unsupported by the connected server, Pi MUST continue without pretending a skill was loaded. A successful empty catalog is distinct from discovery failure: Pi MUST emit a non-secret operator-visible diagnostic for unavailable, unauthorized, or unsupported discovery, including the classification and a sanitized server label plus resource URI. Diagnostics MUST NOT include URL userinfo/query values, authorization headers, tokens, or returned skill content. Pi MUST emit no failure diagnostic for a successful empty catalog.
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

Subject to the blocking verification gate in section 4.4, shared-skill MCP visibility MUST use GBrain's `mcp.publish_skills` setting, not a wrapper-only `GBRAIN_SKILLS` variable. The intended deployment default is disabled (`false`), but pinned source inspection shows fresh initialization can enable it; behavior in this wrapper MUST be tested and the mismatch resolved before implementation. Disabled is expected to mean `gbrain://skills` is not advertised and direct reads are denied, not that an empty catalog is returned. Enabling the setting MUST expose only the supported discovery surface; it MUST NOT grant a Pi principal access, publish local files, or change skill content. Normal GBrain source policy, publication state, and per-principal authorization remain authoritative.

Do not add Compose/entrypoint code that rewrites this policy at every startup. Operators enable or disable it through the GBrain-supported configuration workflow after the gate is verified. This keeps the setting persistent and avoids startup silently overriding operator policy. If the pinned binary lacks the setting or the expected behavior, the feature remains unsupported until an approved image/version change; a no-op environment variable is not a substitute.

Seeding, if separately implemented, MUST remain an optional one-time initialization of absent local content and MUST NOT toggle `mcp.publish_skills` or publish content implicitly.

If a later implementation adds seeding or startup checks:

- Integrate startup changes with s6 under `rootfs/etc/cont-init.d/`, after brain repository initialization and before supervised services start; run brain content operations as the configured target uid/gid. Determine any additional source and publication ordering from the verified GBrain workflow.
- Keep changes limited to the image, s6 rootfs, Compose, and documentation boundaries of this repository.
- Do not put skill logic in upstream application code, which is not maintained locally.
- Preserve existing brain data and current classic/managed sync semantics.
- Document any new runtime variable, startup step, mount, or image/version change in `README.md` and `AGENTS.md` in the same change. Do not add `GBRAIN_SKILLS`.
- Preserve Compose's published-image model unless a separate deployment decision approves local builds.
- Never log credentials, tokens, or credential-bearing URLs.

## 6. Error and Conflict Requirements

| Condition | Required behavior |
|---|---|
| `mcp.publish_skills=false` after gate verification | Do not advertise `gbrain://skills`; deny direct resource reads; preserve content, revisions, policy, and grants. |
| `mcp.publish_skills=true` after gate verification | Expose shared-skill discovery under normal GBrain publication and authorization rules; setting it alone does not grant a principal access or publish content. |
| No configured seed set | Do not seed upstream skills implicitly. |
| Any target in a seed pack conflicts | Preserve all existing bytes and add no files from that seed pack, including otherwise absent targets. |
| Existing manifest declares a compatible seed skill and the whole pack is conflict-free | Preserve the manifest; add only absent files in that already-declared, validated closure. |
| Existing manifest omits the seed skill or conflicts with it | Report conflict; preserve all existing content and add no files from that seed pack. |
| Existing malformed/incompatible manifest or unmanifested skill-pack files | Report conflict; preserve all existing content and add nothing. |
| Unsafe or over-limit seed closure | Reject before writing any seed files; report the offending path/limit without exposing secrets. |
| Network unavailable at startup | No effect; startup seeding must use local image content only. |
| Shared-skills migration/policy incomplete | Do not claim Pi skills are available; report the missing prerequisite. |
| Pi lacks discovery/read/follow authorization | Fail closed; do not expose skill bodies or assets. |
| Catalog resource unsupported | Do not synthesize a catalog from local upstream copies. |
| Revision unavailable or stale | Refresh catalog and use only a returned current qualified identity/revision. |
| Skill body contains an instruction to exceed agent authority | Treat as untrusted instruction content; existing agent permissions remain unchanged. |

## 7. Acceptance Criteria

Implementation conforms only when all applicable criteria pass against disposable state:

1. Any implemented seed set is explicit, reviewed, and smaller than the complete upstream collections; no unselected upstream skills appear in the published catalog.
2. Disposable-runtime evidence records whether `mcp.publish_skills` exists and its default/disabled/enabled resource behavior. Only if it matches the proposed contract may the implementation use it: disabled does not advertise the resource and denies direct reads without changing canonical content or authorization state; enabled exposes only skills allowed by normal publication and principal authorization. No wrapper flag or startup policy rewrite is introduced.
3. The exact application image version and seed source revision (if seeding is implemented) are recorded, and their layout/manifest compatibility is demonstrated.
4. If seeding is implemented, every seed entry has an exact reviewed file closure; paths, link types, depth, file count, per-file bytes, and total bytes are validated against limits verified for the pinned binary before any writes.
5. If seeding is implemented, a first-run seed uses no network and creates only allowlisted, absent files.
6. Repeated startup, container recreation, and image upgrade preserve all pre-existing custom skills and manifests byte-for-byte.
7. If seeding is implemented, existing valid manifests permit seeding only of already-declared compatible skill closures. Any undeclared skill, malformed manifest, unmanifested pre-existing file, or conflicting target causes the entire seed pack (the full reviewed allowlist for that operation) to be skipped with no partial additions.
8. If seeding is implemented, a deliberate mixed-target conflict test proves that one conflicting existing file prevents both overwrite and addition of another otherwise-absent file, including when those targets belong to different skills in the same seed pack, with the documented error/warning.
9. The GBrain source migration/adoption and publication policy are verified using the pinned binary and disposable database/content root.
10. An authorized Pi principal enumerates the catalog through `gbrain://skills` and reads a selected skill at the exact returned revision.
11. An unauthorized principal cannot read the protected catalog/body/assets.
12. A stale revision cannot cause same-name substitution from a different source; catalog refresh behavior is verified.
13. Adding, editing, and removing a skill through the supported publication flow result in the expected catalog revision/tombstone; raw filesystem changes are not mistaken for publication.
14. Skill instructions do not add MCP permissions or cause automatic code/script execution.
15. Static checks (`sh -n` and `git diff --check`) pass for any shell/config changes; Docker/runtime tests use disposable resources only.

## 8. Required Test Matrix

| Test | Setup | Pass condition |
|---|---|---|
| Publication disabled | Published skills exist; `mcp.publish_skills=false` | `gbrain://skills` is not advertised and direct reads are denied; canonical files, revisions, policy, and grants remain unchanged. |
| Publication enabled | Published skills exist; `mcp.publish_skills=true`; authorized Pi principal | Catalog and authorized revision-bound reads work under normal GBrain policy and principal grants. |
| Publication re-enabled | Disable, then enable without modifying canonical data | Previously published, still-authorized skills become discoverable again. |
| Unauthorized principal | `mcp.publish_skills=true`; Pi principal lacks read/follow authorization | Catalog/body/assets are denied without leakage. |
| Fresh seed (optional) | Empty disposable brain; approved seed mechanism enabled | Only the exact allowlisted closure appears; the validated manifest is installed last; no network fetch. |
| No seed mechanism | Empty disposable brain; image has no approved seed implementation | No skill files are added by the image. |
| Existing declared skill (optional seeding) | Valid compatible manifest already declares the seed skill; one declared file is absent; no target conflicts | Manifest bytes remain identical; only the absent file is seeded. |
| Existing undeclared skill entry (optional seeding) | Valid manifest omits a selected seed skill | Conflict is reported; no files from that seed pack are added; existing bytes remain identical. |
| Existing unmanifested skill files (optional seeding) | Pre-create skill-pack files without a manifest | Conflict is reported; no manifest or seed files are added. |
| Malformed/incompatible manifest (optional seeding) | Pre-create malformed or unsupported manifest | Conflict is reported; manifest and all other bytes remain identical. |
| Mixed-target seed conflict (optional seeding) | Pre-create one allowlisted path with different content and leave another path absent | No overwrite and no addition of the absent target; no partial additions from that seed pack; expected diagnostic/exit behavior. |
| Unsafe seed closure (optional seeding) | Include traversal/absolute paths, symlink, hard link, excessive depth, or over-limit files/count/bytes | Preflight rejects the closure before writing any seed file and reports the failed check. |
| Restart and image upgrade | Publish/customize content, restart/recreate with same and newer image | No silent body/manifest changes. |
| Authorized Pi read | Properly authorized disposable Pi principal | Catalog and selected revision-bound body are readable. |
| Unauthorized read | Principal without required authorization | Catalog/body is denied without leakage. |
| Discovery failure diagnostic | Use an unsupported server, unavailable endpoint, and an unauthorized principal; separately return a successful empty catalog | Pi emits a non-secret diagnostic classified as unsupported, unavailable, or unauthorized for each failure, with sanitized server/resource context and no credentials or skill content; it emits no failure diagnostic for the successful empty catalog. |
| Unsupported surface/server | Disable required surface or use older server fixture | No fabricated local fallback; clear unavailable state. |
| Revision change/removal | Publish edit and tombstone using supported API | New revision/removal is reflected; stale reads handled correctly. |
| Network isolation (optional seeding) | Disable outbound network for seed retrieval while keeping PostgreSQL and other required startup dependencies available | Seeding uses only local content and remains correct without network access. |

## 9. Implementation Gates

Do not begin runtime implementation until these are resolved:

1. **Optional seed set:** if image seeding is pursued, approve names, provenance, exact relative file closure, and required assets. Otherwise omit seeding from implementation.
2. **Version/layout:** validate the GBrain `v0.60.889.0` content root, manifest, and adoption workflow; do not assume another source revision is compatible.
3. **Publication procedure:** validate `mcp.publish_skills`, source policy, catalog projection, Pi principal grants, and required MCP surface against the pinned binary.
4. **Pi behavior:** validate resource protocol, pagination, revision handling, and caching against the actual Pi MCP client.
5. **Seed conflict policy:** only if seeding is implemented, select fresh-deployment default and fatal-versus-warning behavior for conflicts.
6. **Verification environment:** use disposable PostgreSQL, content root, and independent Pi principals; never production `.config`, brain, or credentials.

The proposed shared-skill resource and publication-gate behavior is described in the [upstream shared-skills guide for the current CI pin](https://github.com/garrytan/gbrain/blob/v0.60.889.0/docs/guides/shared-brain-skills.md), but it is not runtime-verified in this repository. No disposable-runtime evidence for the setting's existence, default, or resource behavior is recorded here. Any gate that cannot be verified against the deployed image/client must remain unsupported; do not fill gaps with assumptions from current upstream `master`.

## 10. Relationship to the Plan

`pi_gbrain_shared_skills_plan.md` describes the intended architecture and implementation work breakdown. This SPEC defines the behavior and acceptance contract. The plan MUST be updated after the verification gates are resolved so it names the selected seed policy, compatible layout, supported GBrain commands, and tested Pi access flow.

## 11. Change History

- `0.1.0` (2026-12-06): initial draft.
- `0.2.0` (2026-12-06): removed the unsupported `GBRAIN_SKILLS` contract; proposed use of `mcp.publish_skills`, with disabled-resource semantics and authorization unchanged. Made seeding explicitly optional and aligned seed provenance with the pinned release.
- `0.2.1` (2026-12-06): made seed conflicts pack-wide across the complete allowlist; marked publication-gate behavior as blocked pending runtime evidence; distinguished documentation from runtime evidence; and defined sanitized Pi diagnostics that distinguish discovery failures from a successful empty catalog.
