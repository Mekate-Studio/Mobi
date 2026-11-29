# Proposal

## Why

The fresh full assessment recorded 36 aggregate byte-budget failures on optional archive checksum requests. That older caller omitted the existing 4-KiB checksum transport limit, reserving the default 8-MiB artifact allowance instead.

## What Changes

- Pass the existing checksum limit to the existing HTTP client.
- Verify successful, missing, oversized and paired advisory-first paths through the real bounded client.
- Replay the recorded checksum inputs within the actual remaining byte allowance and retain compact evidence.

## Capabilities

No new or modified requirements: this tooling correction applies the existing checksum transport contract. Specs are explicitly skipped.

## Impact

AssessmentSecurity, its contract suite and maintenance documentation. No increased limits, endpoint fallback, dependency adoption, workflow/schedule changes or approval transfer.
