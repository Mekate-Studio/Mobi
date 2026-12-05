# Proposal

## Why

The full automated RC2 run changed only the standalone exporter dependency and failed Mobi's existing exporter/Native matching guard. Candidate preparation must preserve the compiler/exporter tuple across the actual project before native qualification can assess it.

## What Changes

- Prepare one atomic patch for every declared module's explicit Kotlin compiler version and the exporter's three compiler-owned dependencies.
- Refuse mixed, missing, ambiguous or unsupported declarations before native allocation; preserve source bytes, unrelated dependencies, guards and policy.
- Allow a bounded local component selection through the existing full assessor, with separate history and unchanged official discovery, eligibility, qualification and provider limits. Default scheduled rotation stays unchanged.
- Run that full automation locally, retain raw evidence ignored, and publish compact results plus remaining gaps after packet verification and cleanup.

## Capabilities

### New Capabilities

- `assessment-candidate-preparation`: Source-bound coherent candidate patches and bounded component selection for isolated automated qualification.

### Modified Capabilities

None. The existing main specifications concern map behavior.

## Impact

Repo-owned assessment preparation, CLI, contracts and maintenance documentation. No dependency adoption, source guard relaxation, workflow expansion, new schedule, manual release investigation or workaround retirement.
