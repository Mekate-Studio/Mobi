## Why

The retained Kotlin assessment fingerprints the selected Android SDK JAR
in both phases. Its provenance still needs correspondence to an independent
publisher archive.

## What Changes

- Verify the official Android 37.0 SDK platform archive and its exact selected
  JAR using a bounded command against an owned assessment packet.
- Bind the archive's package properties to the retained SDK inventory.
- Report results individually for baseline and candidate.

## Capabilities

### Modified Capabilities

- `compiler-library-provenance`

## Impact

A scoped SDK publication verifier and its supporting evidence.
