## Why

Publication verification can spend its remaining provider requests on sidecars that a recent local assessment already fetched and verified against its retained response.

## What Changes

- Reuse qualifying whole-file checksum responses from one previous sealed local assessment.
- Preserve the original provider retrieval time and identify the source packet.
- Count reuse separately from provider requests. Fall back to the existing bounded acquisition for uncached, expired or unusable evidence.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `publication-queue` can verify selected whole-file inputs from fresh retained checksum receipts.

## Impact

Local release assessment, its publication checkpoint and its review summary. Provider budgets and approval boundaries still apply.
