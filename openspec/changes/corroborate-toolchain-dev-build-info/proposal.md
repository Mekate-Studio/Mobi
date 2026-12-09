## Why

The retained Toolchain recovery checked four POMs that lacked source metadata.
The adopted Toolchain publishes a small companion source archive with an exact
version and revision. The assessor can use that format to check development
build source claims within the current publication batch.

## What Changes

- Read the exact build-info source artifact for supported Maven-only development
  versions and resolve its immutable revision in the official repository.
- Support one strictly scoped artifact redirect and account for its provider cost.
- Keep publication and artifact identity gaps explicit.

## Capabilities

### New Capabilities

### Modified Capabilities

- `release-source-identity`: Corroborate Toolchain development build revision
  claims using the official build-info companion.

## Impact

The existing assessor and schedule remain in use. The four-version batch and
aggregate provider budget stay in place. The dev evidence path can use at most
three requests per version, including the redirect.
