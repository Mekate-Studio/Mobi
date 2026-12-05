# Proposal

## Why

The automated Kotlin interval still reports .space/CODEOWNERS as an unsupported format. Review-routing declarations need a bounded structural interpretation that preserves their order without confusing reviewer labels with runtime or artifact owners.

## What Changes

- Acquire complete verified endpoint text for the exact root .space/CODEOWNERS path through the existing Git source transport.
- Parse a documented Space syntax subset into ordered pattern/owner declarations, retaining quotation, duplicates and occurrence counts; detect structural changes and preserve unsupported inputs as incomplete.
- Report upstream review metadata separately from runtime/API/configuration effects. Do not match upstream patterns against Mobi, resolve member identities, credit provenance, or infer retirement.
- Exercise contracts and one fresh full automated assessment, then retain compact results and remaining backlog with normal local and hosted validation.

## Capabilities

### New Capabilities

- `assessment-review-metadata`: Identity-bound structural observations of upstream review-routing declarations with explicit interpretation limits.

### Modified Capabilities

None. Existing main specifications concern map behavior.

## Impact

Repo-owned source-format acquisition/interpretation, impact classification, contracts and maintenance documentation. No dependency adoption, workflow/schedule expansion, extra provider allowance, native guard change or manual release investigation.
