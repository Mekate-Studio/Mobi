# Proposal

## Why

Full official tag inventories expose historical Kotlin naming families that the strict release-version parser cannot interpret. Unknown names currently collapse into undifferentiated gaps, while changing the parser broadly could give inferred aliases publication or source authority they have not earned.

## What Changes

- Derive bounded naming evidence from already collected official published tag/title correspondences for Kotlin.
- Classify strictly older numeric-core build names and exact corroborated historical short names, retaining evidence and counters.
- Keep same/newer inferred build names blocked as an explicit digest-bound group; preserve unknown names and contradictory publication metadata as gaps.
- Run a fresh full automated local assessment, preserve attribution/freshness/cleanup, and publish compact results before one implementation PR.

## Capabilities

### New Capabilities

- `release-name-interpretation`: Interpret corroborated historical release naming families conservatively while preserving blocked coverage for unbound identities.

### Modified Capabilities

None.

## Impact

Repo-owned catalog interpretation, contracts and maintenance documentation. Existing schedules, acquisition budgets, actual-code/graph assessment and native qualification remain in force. Adoption, exceptions and retirement remain human decisions; manual new-release assessment stays gated.
