## Why

Public Kotlin CI build records corroborate checkout revisions. The dev Maven
descriptors carry no immutable revision. TeamCity exposes individual members
of the build's Maven artifact archive, including a small companion used by Mobi.

## What Changes

- Compare exact `kotlin-native-utils` JAR bytes from the public build archive
  and the dev Maven registry for up to three corroborated checkouts.
- Bind the result to the checkout, listing and both content receipts.
- Preserve partial evidence and refuse wrong paths, sizes and bytes.

## Capabilities

### New Capabilities

### Modified Capabilities

- `release-source-identity`: bind a published Kotlin JAR to its CI checkout.

## Impact

The catalog and validation contracts change. The existing provider budget,
candidate qualification and adoption requirements apply.
