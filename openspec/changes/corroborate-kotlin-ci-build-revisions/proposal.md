## Why

The dev registry confirmed three exact Maven descriptors without immutable
SCM revisions. The public Kotlin compiler and Maven-artifact build history
can supply a separate checkout observation.

## What Changes

- Verify an eligible exact Git tag independently and compare it with a
  public Kotlin TeamCity build record for the exact build number.
- Retain the checkout result separately from the descriptor source claim.
- Keep provider omissions, denied access, and ambiguous records visible.

## Capabilities

### New Capabilities

### Modified Capabilities

- `release-source-identity`: corroborate a public Kotlin build checkout.

## Impact

The catalog and verification contracts change. The existing provider budget,
candidate qualification and adoption requirements apply.
