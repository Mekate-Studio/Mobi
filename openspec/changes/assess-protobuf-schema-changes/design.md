# Design

## Context

The existing source reader obtains full regular-file endpoints for supported formats with Git blob/SHA-256 identities, 256-KiB files and the existing 16-MiB aggregate text allowance. Add schemas to that same path.

## Decisions

Use a small deterministic tokenizer/parser for explicit proto2/proto3 headers, packages, nested messages/enums, ordinary/oneof fields and supported scalar options. Preserve schema owners, field tags/labels/types, enum values/order and options as canonical records. Ignore comments/whitespace only where lexical boundaries permit. Unknown constructs refuse the whole structural result; no partial facts gain credit.

Bound tokens (16,384), nesting (32), records (2,000), identifier/owner length (128/1,024 bytes) and serialized records (256 KiB) in addition to the existing text limits. Interpreted format results share a 16-MiB output allowance; overflow receives no structural credit. Do not invoke a compiler or generate code. Schema identifiers are not claimed as generated Java/Kotlin names. Changed schemas retain an explicit generated-owner gap and all four existing native checks, even with no authored reference matches. No ABI/wire compatibility or retirement is inferred.

## Risks / Trade-offs

A structural reader supports less than protoc. Imports, custom options, editions and unsupported constructs remain incomplete. Field-type resolution and selected generator/classloader ownership remain separate graph work.

## Migration Plan

Demonstrate regressions, implement the reader and integration, then replay the original immutable Git endpoints with source/index/packet bindings. Retain raw inventories locally. Run normal local and hosted gates; a fresh full assessment after merge remains necessary.
