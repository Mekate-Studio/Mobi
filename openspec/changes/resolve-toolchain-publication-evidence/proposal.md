## Why

The Toolchain catalog lists Maven versions whose source, publication date and
release notes are missing. The automated assessor needs a bounded way to obtain
additional official evidence and explain why a version remains incomplete.

## What Changes

- Recover a canonical release record by exact advertised tag and verify its
  target through the official commit resolver before using it.
- For Maven-only leads, read the exact Toolchain POM and verify any immutable
  source revision it explicitly names.
- Preserve blocked and deferred outcomes, provider costs and existing candidate
  and approval gates.

## Capabilities

### New Capabilities

### Modified Capabilities

- `release-source-identity`: Record bounded Toolchain catalog recovery for
  versions listed at the declared official Maven coordinate.

## Impact

The existing local assessor performs at most eight additional provider calls in
one batch and stays within its current aggregate limits. No new schedule,
dependency change or approval mechanism is needed.
