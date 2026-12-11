## Why

TeamCity can stop returning artifact metadata after a run captures a verified
byte match. The packet keeps the original receipts, but the normal verifier
requires the original app checkout and evaluates current evidence freshness.

## What Changes

- Add a repo-owned command to replay retained Kotlin dev artifact claims offline.
- Recheck the advertised tag, independently resolved checkout, exact dev listing,
  archive member and both complete JAR identities using captured provider bodies.
- Retain the original packet identity and report historical scope explicitly.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `release-source-identity`: independently replay captured dev artifact
  evidence from a retained assessment packet.

## Impact

The maintenance CLI gains a historical verification command. The normal
assessment verifier and adoption rules retain their existing policy.
