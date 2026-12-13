## Why

A standard checksum request reserves 4 KiB. Near the end of the provider byte budget this can defer ordinary 64-byte checksum bodies even while requests remain available.

## What Changes

- Allow a checksum-only reservation of 512 bytes when the existing aggregate budget cannot admit the standard reservation.
- Keep an oversized compact response pending and continue with other publications within the existing queue limits.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `publication-queue` can verify small checksum sidecars under aggregate byte pressure.

## Impact

The bounded publication queue and its completion report. Existing checkpoint and provider limits still apply.
