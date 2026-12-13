## Why

Android SDK publisher evidence currently binds a post-build fingerprint. A changed SDK file during native qualification can leave that fingerprint looking valid.

## What Changes

- Capture the selected Android platform JAR immediately around each owned Android validation command.
- Bind matching endpoint fingerprints to the selected compiler spans and report their coverage with the existing SDK publisher evidence.
- Keep exact compile-time reads explicitly unproven.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `compiler-library-provenance` records bounded command-window SDK observations.

## Impact

Local release assessment and its compiler-input report. The regular builds and provider request bounds are unaffected.
