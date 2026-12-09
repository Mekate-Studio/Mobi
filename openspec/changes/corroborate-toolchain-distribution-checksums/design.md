## Context

The adopted Toolchain archive is 420,237,101 bytes. Both small official
wrappers embed the exact Maven version and SHA-256, and the registry provides
a separate SHA-256 sidecar for the exact archive name.

## Goals / Non-Goals

- Corroborate the declared distribution digest within the current provider
  limits and preserve the original source claim binding.
- Keep download verification, source-to-binary reproducibility, official
  notes and publication dates as independent evidence requirements.

## Decisions

- After the existing batch, take the first dev observation with an independently
  resolved revision. No other dev lead consumes distribution checks in that run.
- Read the two exact versioned wrappers as data. Use the same literal pin parser
  as Toolchain patch preparation. Neither the observation nor parser executes
  wrappers.
- Extend the existing precise JetBrains redirect rule to the two wrapper paths.
  The checksum sidecar uses only the original registry URL.
- Require all three SHA-256 declarations to match. Retain the exact version,
  companion revision, body digests and declared archive URL and checksum.
  Provider failure, malformed declarations or disagreement remain incomplete.

## Risks / Trade-offs

The two wrappers and sidecar all belong to the same official registry.
Agreement corroborates published declarations. Full archive verification
requires a bounded full download and hash comparison.

## Migration Plan

Verify the adopted control, refusal contracts and retained replay, followed by
one fresh automated assessment and the normal validation gates.
