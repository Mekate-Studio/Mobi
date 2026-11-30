# Proposal

## Why

The fresh full assessment on main exhausted 384 requests after repeating 22 missing-checksum lookups. Six candidate lookups were then capped despite the same URLs already having baseline 404 receipts.

## What Changes

- Share actual checksum 404 receipts within one paired collection, preserving original timestamps and incomplete phase results.
- Keep transient errors, successful byte comparisons and later collections independent.
- Demonstrate the correction with real-client contracts and a bounded replay of retained inputs.

## Capabilities

### New Capabilities

- `paired-checksum-failures`: collection-scoped reuse of attributable missing-checksum evidence.

### Modified Capabilities

None. Existing advisory ordering and human approval gates remain in force.

## Impact

AssessmentSecurity, its contracts and maintenance docs. No global HTTP negative cache, persisted cache, larger budget, alternate endpoint, dependency adoption or workflow change.
