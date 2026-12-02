# Design

## Context

See proposal.md. Compiler plugin publication collection already deduplicates downloads across phases and matches SHA-256 plus byte length against scoped selected inputs. Native workspaces are removed before publication collection, so inspect retained published bodies, not deleted caches.

## Goals / Non-Goals

Observe root service descriptors and same-archive provider class members in independently matched plugin bytes. Do not execute classes, infer actual ServiceLoader activation, infer absence from a partial classpath, derive protobuf generated owners or establish source-to-published build correspondence.

## Decisions

- Reuse the published-plugin transport and binding; no second download or new provider requests.
- Use a bounded stdlib ZIP reader in an isolated ten-second Python process. Validate duplicate/unsafe entries before credit; versioned provider-class and nested archive layouts stay incomplete; versioned metadata resources/module descriptors permit root inventory but remain uninterpreted. Read descriptor/provider bytes without extraction or execution. Class-file paths and hashes are member observations, not validated class definitions.
- Retain inventories with plugin publication references; compact phase observations keep artifact identities and invocation scopes. Service conclusions are supplemental to existing impact gaps. Matching a source provider name is a membership lead, not source-byte equivalence.
- Keep all existing incomplete/activation/security gaps and human decisions. No claim that an absent entry is unused.

## Risks / Trade-offs

- Malformed ZIPs or decompression amplification: bound compressed input, entries, member sizes, total reads, output and process lifetime; no partial credit on failure.
- Service merging or cross-JAR provider lookup: report descriptor membership separately from same-archive class membership; missing members remain explicit and never mean provider loading failed.
- Equal-byte ambiguous owners or phase drift: use the existing scoped publication-byte binding; ambiguous or unmatched inputs get no service ownership credit.
