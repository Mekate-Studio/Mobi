## Why

Mobi selects the embeddable Swift exporter, but the assessor currently verifies
only the Kotlin/Native utility JAR against public CI. The exporter member exceeds
the default provider response limit.

## What Changes

- Compare one listed dev exporter JAR per run with the exact TeamCity archive
  member for a corroborated checkout.
- Give only the named exporter content routes a 12 MiB ceiling per copy. Charge
  redirects, requests and bytes to the existing shared assessment budget.
- Preserve missing, oversized or mismatched evidence as incomplete.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `release-source-identity`: corroborate a bounded dev Swift exporter artifact
  with independently acquired CI and registry bytes.

## Impact

The build-channel collector, scoped provider transport, assessment summary
and contracts change. Mobi's selected dependency tuple and CI workflows keep
their existing behavior.
