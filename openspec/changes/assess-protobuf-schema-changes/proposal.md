# Proposal

## Why

The full automated assessment records a changed protobuf schema as unsupported. Patch-only declaration matching cannot preserve schema owners, field numbers, labels, types, enum values or options.

## What Changes

- Acquire complete, hash-bound schema endpoints through the existing bounded Git transport.
- Compare a bounded proto2/proto3 subset structurally and expose qualification obligations in the existing impact stage.
- Keep generated-code/selected-graph ownership, unsupported syntax and other source/binary gaps explicit.
- Prove behavior with contracts and an automated replay of the retained source interval.

## Capabilities

### New Capabilities

- `protobuf-source-assessment`: bounded structural schema observations for release-impact assessment.

### Modified Capabilities

None. Existing adoption, source transport and qualification gates remain.

## Impact

Source-format/impact scripts, contracts and maintenance documentation. No protoc dependency, generated-output edits, policy-ceiling change, new release investigation or workflow expansion.
