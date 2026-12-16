## Why

Equal advisory totals can hide changes to the queries that returned those
advisories. The completed provider query receipts can show such changes even
when selected-input provenance keeps the overall security comparison open.

## What Changes

- Compare the recorded baseline and candidate OSV query sets and their
  advisory bindings.
- Publish query overlap, advisory overlap, and changes to individual advisory
  bindings in the sealed assessment.
- Treat missing, incomplete, unbound, or over-limit receipts as incomplete.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `automated-release-assessment` reports a comparison of the exact paired
  provider query receipts.

## Impact

Local assessment results and their review summary. The comparison uses
retained phase data and requires zero additional provider requests.
