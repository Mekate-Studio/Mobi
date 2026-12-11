## Why

Descriptor rotation can spend every slot on older TeamCity builds whose
artifact metadata is unavailable while current dev artifacts wait for wraparound.

## What Changes

- Reserve one existing slot for the newest dev lead with both supported
  artifact coordinates when the complete listing exceeds the descriptor budget.
- Use the other slots for the existing version cursor.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `release-source-identity`: sample current Kotlin dev artifact evidence
  alongside the rotating build descriptors.

## Impact

The scheduling and report change within the existing Kotlin build-channel
provider bounds. Each byte comparison retains its existing evidence requirements.
