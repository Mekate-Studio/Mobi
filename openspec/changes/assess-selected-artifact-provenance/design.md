## Context

See proposal.md. BuildInputs already validates delegated graph artifacts and compiler-plugin byte fingerprints. The archive scanner binds embedded claims to downloaded bytes. These producers are retained in assessment evidence before workspace cleanup.

## Goals / Non-Goals

**Goals:** a deterministic join over existing producers, compact coverage in security summaries, auditable individual matches in ignored evidence.

**Non-Goals:** adding a resolver or querying publishers; complete compiler classpath capture; shaded-content attribution; resolving service providers; excluding fixtures or unassigned downloaded inputs.

## Decisions

- Reuse BuildInputs.delegated! for graph validation and join only file identities by SHA-256 plus byte length. Direct path/name matching was rejected because paths may be arbitrary and do not prove coordinates.
- Preserve configuration/variant and a digest of each delegated producer. All selected references to the same bytes are retained, including opaque references; a unique named component is an observed owner, not proof of published Maven origin. Multiple named components remain ambiguous.
- Cross-link actual compiler-plugin selections to the same index, retaining module/platform/argument identities. Their observed selection remains useful even when no named owner is available. Missing or extra plugin fingerprints invalidate the interpretation.
- Embedded metadata is never used to manufacture a selected owner. Disagreement with an observed component is explicit. Existing archive/security gaps stay intact, including partial archive inventory and global classpath coverage.
- Bound interpretation to 32 MiB, 4,096 delegated scopes, 8,192 selected references, 768 archives, 512 plugin artifacts and 2,048 compiler invocations. Index once by byte identity; overflow returns incomplete with no credited partial bindings. No provider calls, new workers or expanded workflow YAML.

## Risks / Trade-offs

- Hash equality binds captured bytes, not reproducible source/published origin → retain authority labels and independent-reference gaps.
- Download inventories include unselected files → report absence of observed selection, never irrelevance.
- Existing target coverage is partial → keep complete-classpath, shaded-code and dynamic service ownership blockers.

## Migration Plan

Add adversarial contracts, wire interpretation into existing capture/security paths, replay both frozen phase producers and publish only a compact dated result. Use normal local/hosted gates. Manual new-release assessment remains gated.
