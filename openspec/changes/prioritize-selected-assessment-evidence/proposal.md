## Why

A development compiler sample used about 102 MiB of the shared evidence budget
before the selected Kotlin release entered the publication queue. The sample
corroborates bytes for one development build outside the selected release.

## What Changes

- Collect the compiler byte sample after selected-candidate evidence.
- Keep the existing priority version, companion proofs, and rotation.
- Record when the remaining budget cannot support the complete comparison.

## Capabilities

### Modified Capabilities

- `automated-release-assessment`
