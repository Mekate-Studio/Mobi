## Why

Mobi selects the embeddable Kotlin compiler alongside the Swift exporter
and Kotlin/Native utility. A sampled dev build can currently reproduce
byte proofs for the latter two coordinates.

## What Changes

- Verify one exact published compiler JAR for the same prioritized dev build
  when both existing companion byte checks pass.
- Replay the compiler proof offline through the existing historical verifier.
- Scope the larger content allowance to the exact compiler member and registry
  paths while charging the existing aggregate provider budgets.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `release-source-identity`: corroborate the exact embeddable compiler JAR
  for a sampled Kotlin dev build.

## Impact

The build-channel collector, scoped provider transport and retained proof
reader gain the compiler check. The selected app tuple stays fixed.
