## Why

Archive checks repeat some publication lookups after the selected compiler
library queue has already collected exact JAR evidence.

## What Changes

- Reuse the phase's verified publisher receipt for an exact primary JAR.
- Reserve the existing follow-up cap for claims that still require acquisition.
- Preserve mismatch and unresolved coverage in the archive result.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `compiler-library-provenance` shares evidence for exact archive claims.

## Impact

Local release assessment and its explanatory report. Provider limits, selected
classpath coverage and adoption decisions stay subject to their existing gates.
