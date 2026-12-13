## Why

Direct library artifacts still reserve 8 MiB when a publisher checksum is
unavailable. The captured whole-file sizes can bound these downloads and
keep more exact publication checks within the shared budget.

## What Changes

- Cap a direct artifact fallback at the largest selected whole-file size for
  its exact publication across both phases, up to the existing transport cap.
- Validate the derived cap in the request ledger and preserve existing
  checkpoint reservations.

## Capabilities

### Modified Capabilities

- `compiler-library-provenance`

## Impact

The bounded library publication queue and its retained receipts.
