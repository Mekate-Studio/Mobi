## Why

TeamCity can return HTTP 200 with empty names for an unavailable artifact
member. The assessment currently reports that response as a path mismatch,
obscuring which provenance evidence needs recovery.

## What Changes

- Recognize the observed empty metadata as an unavailable member.
- Check metadata for the exact enclosing Maven archive once on that path.
- Keep the existing per-binding bounds and preserve source and byte proof rules.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `release-source-identity`: distinguish missing TeamCity member metadata
  from conflicting member identity and record enclosing archive availability.

## Impact

The scoped Kotlin dev artifact assessor and summary gain diagnostic evidence.
The checkout, publication and native qualification rules retain their authority.
