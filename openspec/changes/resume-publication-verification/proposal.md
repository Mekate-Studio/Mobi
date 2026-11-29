# Proposal

## Why

The current collector repeatedly selects the same 32 publications, leaving 212 supported inputs deferred in the retained pair. Publication verification must advance through bounded batches and preserve valid evidence across interruption.

## What Changes

- Add a durable publication queue bound to exact source, policy, qualification pair, phase specifications and registry; rederive cached evidence and reject stale, mutated or mismatched checkpoints.
- Drain batches automatically during local assessment and provide a scoped publication-resume command for interrupted work, without renewing a full assessment packet or approval.
- Verify artifact bytes from the same configured registry when SHA-256 sidecars are unavailable.
- Make cost explicit: 384 whole-assessment requests/256 MiB responses; publication work has 256 requests, eight 32-publication batches, 128 MiB and ten minutes, within the unchanged 45-minute outer deadline.
- Publish actual automated paired progress, remaining blockers and costs; retain thin CI and the manual new-release assessment gate.

## Capabilities

### New Capabilities

- `publication-queue`: Durable bounded progress and evidence validation for paired publication verification.

### Modified Capabilities

None.

## Impact

Assessment HTTP transport, library verification, security orchestration, local CLI, focused contracts and documentation. Existing standalone HTTP callers keep their 128-request default. No new schedule, dependency adoption, private service, native rerun during scoped resume or approval transfer.
