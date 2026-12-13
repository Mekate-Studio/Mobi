## Why

The fresh paired assessment fingerprints six selected Android Kotlin
output directories and captures their producers. The classpath assessment
currently leaves them as unassigned directory inputs.

## What Changes

- Associate the selected directories with exact executed Android Debug
  compiler tasks in the bound trace capture.
- Preserve the post-build fingerprint, the consuming spans and the gap
  for invocation-time bytes.
- Recheck the bound compiler traces when resuming publication collection.

## Capabilities

### Modified Capabilities

- `compiler-library-provenance`

## Impact

The paired classpath report and publication checkpoint recovery.
