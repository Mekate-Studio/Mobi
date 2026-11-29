## Why

The assessment observes two selected compiler-plugin byte identities but cannot assign their Maven owners through delegated Gradle graphs. Configured roots and the implicit Compose mapping need independent published-byte verification before they can establish an owner.

## What Changes

- Retain executed Toolchain version and scoped effective settings with compiler-input evidence.
- Derive explicit plugin leads per actual module/platform invocation; use version-bound official Toolchain source for the implicit Compose lead.
- Add plugin-root advisory queries, then compare published JAR bytes against actual selected plugin hashes and byte lengths.
- Deduplicate bounded reference requests across both phases after advisory batches/records and before optional archive checksum leads.
- Preserve missing, conflicting, unsupported and over-budget states, invocation scope and wider provenance/retirement gates.

## Capabilities

### New Capabilities

- `compiler-plugin-ownership`: scope-preserving published-byte attribution of actual selected compiler-plugin inputs.

### Modified Capabilities

None.

## Impact

Existing assessment capture, provider collection and summary scripts, focused contracts and compact automated replay evidence. No new resolver, executable artifact loading, workflow schedule, dependency adoption or policy exception.
