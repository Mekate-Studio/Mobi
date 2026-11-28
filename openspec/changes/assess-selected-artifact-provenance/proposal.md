## Why

The assessment retains downloaded archive hashes and selected Gradle/compiler producers, but does not join them. It cannot distinguish an exact observed component-byte binding from an archive's embedded Maven claim.

## What Changes

- Derive bounded selected-artifact bindings from existing validated delegated scopes and compiler-plugin selections.
- Join exact SHA-256 and byte size; retain scope, variant and producer identities, duplicate selections and ambiguous component owners.
- Report unassigned/conflicting archives and plugin owners without guessing coordinates from names or embedded metadata.
- Carry compact coverage and selected-owner query origins into the security result; keep global classpath, shaded-code and service-consumption gaps.
- Replay both phases of retained evidence automatically and document coverage and execution cost.

## Capabilities

### New Capabilities

- `selected-artifact-provenance`: bounded, scope-preserving attribution of captured artifact bytes to observed selected Maven components.

### Modified Capabilities

None.

## Impact

Repo-owned assessment/security interpretation and contracts, using existing BuildInputs producers. No new resolver, provider requests, build defaults, workflow, dependency adoption or retirement.
