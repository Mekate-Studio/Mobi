## Why

The compiler publication queue reserves a full response for direct fallback even
when all selected whole-file fingerprints exceed the transport cap. Those bytes
cannot establish a match under the cap, and the reservation uses capacity that
other evidence could use.

## What Changes

- Retain the SHA-256 sidecar attempt for whole-file publications of any captured size.
- When fallback is allowed, acquire only whole files that could match a captured
  fingerprint within the existing cap. Record an explicit gap when none fit.
- Verify cost and byte-match behavior across phases against contracts and the
  retained Kotlin evidence.

## Capabilities

### Modified Capabilities

- `automated-release-assessment`

## Impact

Compiler-library reference acquisition, queue accounting and report gaps.
