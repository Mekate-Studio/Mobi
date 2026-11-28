## Context

See proposal.md. Impact analysis currently understands language declarations and configuration patches. Service lists require whole-file normalization; JVM dumps require owner and descriptor context. The existing exact Git transport already fetches changed text objects under time/storage/file/patch bounds.

## Goals / Non-Goals

**Goals:** reliable structural facts and authored-code reference leads for the two supported formats, with raw endpoint text retained only in ignored evidence.

**Non-Goals:** a complete ABI compatibility checker, Kotlin KLib dump support, selected classloader proof, test-fixture exclusions, dependency adoption or retirement decisions.

## Decisions

- Extend exact Git collection for these file paths, including small API compare intervals. Retain regular-file modes, full UTF-8 endpoint text and SHA-256 identities. Cap each file at 256 KiB and count endpoint text against the existing 16-MiB aggregate text budget. Patch-only decoding was rejected because omitted class context and unchanged duplicate provider entries can produce wrong deltas.
- Parse provider lists using documented whitespace/comment/duplicate handling, preserve provider order, and report membership/order changes. Restrict identifiers to an explicitly supported ASCII subset; unfamiliar identifiers remain incomplete. Changed service discovery always retains an owner/classloader evidence gap, even when an authored reference exists.
- Parse a bounded subset of the JVM `.api` dump dialect: classes, methods and fields, access flags, owners and JVM descriptors. Compare complete records so overload removals and descriptor/flag changes survive simple-name overlap. Reject malformed, unfamiliar and KLib dialects instead of treating them as understood.
- Reuse current source matching and native qualification obligations. Qualified service references are tracked independently to avoid treating a generic nested `Factory` name as proof of consumption. All matches remain leads; no symbol ownership, binary compatibility or retirement verdict is inferred.

## Risks / Trade-offs

- More endpoint text and Git work → existing 120-second/512-MiB transport limits remain; explicit per-file/aggregate limits fail incomplete.
- Unknown dump constructs → named format gaps, with the endpoint text retained in evidence.
- A service provider can live in a different archive → retain dynamic owner/classpath proof as a separate blocker.

## Migration Plan

Add parser, acquisition and impact contracts; exercise the source/impact stage automatically on a frozen recorded interval. Keep raw text ignored and commit a compact coverage result. Normal local and hosted gates apply to the implementation. Manual new-release assessments remain gated.
