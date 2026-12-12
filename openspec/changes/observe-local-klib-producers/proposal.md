## Why

Selected Mobi-built iOS simulator KLibs currently fall into the unsupported
Maven cache layout group. Their retained compiler traces and file fingerprints
can identify a local producer and its observed consumers.

## What Changes

- Match selected workspace KLib paths to exact observed Kotlin/Native library
  outputs in the same trace and target.
- Retain the selected file fingerprint and the producer and consumer evidence.
- Keep missing, conflicting and out-of-order observations unresolved.

## Capabilities

### Modified Capabilities

- `compiler-library-provenance`

## Impact

Selected-input provenance and its retained qualification evidence.
