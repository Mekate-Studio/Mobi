## Why

The retained Android SDK verifier confirms published bytes. Regular assessment
packets need the same proof for their own captured baseline and candidate.

## What Changes

- Collect the scoped publisher proof after both advisory phases and before the
  routine library publication queue.
- Report phase matches, gaps and measured provider cost in the sealed packet.

## Capabilities

### Modified Capabilities

- `compiler-library-provenance`

## Impact

The paired local release assessment and its review summary.
