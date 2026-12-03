# Proposal

## Why

The assessor merges published releases and advertised tags by version name, then resolves mutable tag names independently for source intervals. It does not currently prove that the interval commits match the captured advertisement, or expose conflicting canonical aliases. This leaves a gap between collected publication evidence and the code actually assessed.

## What Changes

- Bind each canonical release and the baseline to its exact advertised tag, repository, object/peeled identity and complete inventory digest.
- Preserve ambiguous publication records and conflicting version aliases as blockers; require independent commit resolution to agree before collecting a source interval.
- Use explicit tag references and validate compare endpoints; retain verified identity through exact Git fallback.
- Exercise failure cases and retained evidence locally, then run a full automated assessment and publish compact results with normal local and hosted validation.

## Capabilities

### New Capabilities

- `release-source-identity`: Bind automated release intervals to captured official publication and source identities, with bounded ambiguity handling.

### Modified Capabilities

None.

## Impact

Repo-owned catalog/interval code, contracts and maintenance documentation. Existing provider budgets, native qualification, thin workflows and schedules remain. Naming inference does not gain canonical authority, build-publication leads remain blocked, and no manual release investigation or adoption is authorized.
