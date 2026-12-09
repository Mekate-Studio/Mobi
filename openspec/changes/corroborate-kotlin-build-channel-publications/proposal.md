## Why

The Kotlin catalog has thousands of unresolved build tags. Its GitHub release
listing and Maven Central tuple listings cannot establish whether those exact
versions appeared on official development channels.

## What Changes

- Join exact unbound Kotlin build tags to bounded dev and bootstrap Maven
  listings. Retain scoped absence, missing coverage and exact matches.
- Check a bounded set of exact matches for versioned publication descriptors
  and immutable source claims verified against the advertised Git target.
- Keep publication dates, release notes, artifact hashes and qualification
  subject to their existing gates.

## Capabilities

### New Capabilities

### Modified Capabilities

- `release-source-identity`: corroborate current build channel publication evidence.

## Impact

The catalog and verification contracts change. The existing provider budget,
candidate selection and adoption workflow continue to apply.
