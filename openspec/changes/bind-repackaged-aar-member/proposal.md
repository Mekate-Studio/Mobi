## Why

Both Kotlin qualification phases select the extracted Emoji2
`libs/repackaged.jar`. The current publication check recognizes
`classes.jar` and leaves the other selected member unverified.

## What Changes

- Recognize the exact extracted `libs/repackaged.jar` path under a Maven AAR.
- Match its bytes against the exact named member in the official AAR.
- Share the existing bounded publication acquisition across members and phases.

## Capabilities

### Modified Capabilities

- `compiler-library-provenance`

## Impact

Selected compiler library provenance and its retained qualification evidence.
