# Proposal

## Why

The retained full assessment inspects 768 cache-first JARs while missing all 153 fingerprint-matched selected library JARs in each phase. The existing bounded allowance should inspect captured selected inputs before incidental downloaded archives.

## What Changes

- Capture existing compiler/plugin input evidence before metadata inspection and retain a bounded, source-bound priority manifest.
- Prioritize owned downloaded JAR paths whose fingerprints match that manifest, with deterministic remaining order and explicit unmatched/deferred counts under the unchanged 768-archive cap.
- Preserve byte revalidation, safe paths and explicit incomplete states. Inspection priority and embedded metadata grant no ownership, classloader or approval credit.
- Verify retained-input ordering and one fresh full automated run, with compact evidence, normal native hook and required CI.

## Capabilities

### New Capabilities

- `assessment-archive-inspection`: Bounded inspection coverage driven by captured input-byte hints, with explicit provenance limits.

### Modified Capabilities

None. Existing main specs concern native map behavior.

## Impact

Repo-owned assessment capture/scanner, contracts and maintenance documentation. No dependency adoption, native/runtime changes, expanded request/concurrency/inspection budgets, workflow YAML or duplicate schedule.
