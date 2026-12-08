## Why

Mobi updates three Kotlin coordinates together, but the release catalog checks
only the exporter. It can miss compiler or native utility publication leads and
cannot explain whether an unbound build name appears in the checked channels.

## What Changes

- Collect the exact version lists for all three coordinates in the current Kotlin
  tuple and retain candidate and baseline membership separately.
- Separate unbound build leads that appear in a checked listing from leads that
  are absent from complete checked listings or lack complete coverage.
- Keep source and publication identity and the existing adoption gates independent.

## Capabilities

### New Capabilities

### Modified Capabilities

- `release-source-identity`: Record exact scoped publication listing checks
  alongside canonical source identity and blocked build leads.

## Impact

The bounded release assessor uses up to two additional Maven metadata requests
within its existing budgets. Partial evidence, missing tuple members and provider
gaps remain visible. No new schedule, workflow or native execution path is needed.
