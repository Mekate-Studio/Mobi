# Proposal

## Why

Four tag API pages cannot prove complete release-channel coverage in repositories with many historical tags. Historical records are also date-validated before version filtering, creating unrelated interval failures.

## What Changes

- Reuse the isolated Git transport for a complete bounded official tag advertisement, with retained digest evidence and explicit request, byte, time and ref limits.
- Filter recognized historical release versions before requiring interval publication metadata; retain unknown tags and malformed newer releases as explicit gaps.
- Preserve stable and prerelease candidates, publication evidence requirements, normal native validation and human adoption decisions.
- Demonstrate a full local automated assessment and record compact results without committing raw inventories.

## Capabilities

### New Capabilities

- `release-channel-inventory`: Bind bounded complete official tag inventories and conservative interval filtering to automated release assessment.

### Modified Capabilities

None.

## Impact

Assessment Git/HTTP transport, catalog normalization, contracts and maintenance documentation. No workflow expansion, dependency adoption, manual release investigation or new schedule.
