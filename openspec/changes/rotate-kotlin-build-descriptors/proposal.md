## Why

Every automated assessment currently revisits the same three newest Kotlin
build-channel descriptors. Listed older versions can stay deferred even when
the history restores successfully and a fresh run has capacity.

## What Changes

- Continue from a version cursor in the existing scoped assessment snapshot.
- Report which window was attempted and continue to collect fresh evidence
  for every selected descriptor.
- Preserve catalog blockers and the existing per-run provider limits.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `release-source-identity`: rotate bounded Kotlin build-channel descriptor
  probes across successive automated assessments.

## Impact

The assessment collector, its existing history and its summary gain descriptor
scheduling state. There are no dependency, workflow or provider budget changes.
