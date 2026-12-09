## Context

The adopted Toolchain source generates a Maven version and full Git revision
in the AmperBuild Kotlin object. The published companion sources JAR at the
adopted version contains that object with values matching the adopted tag.

## Goals / Non-Goals

- Corroborate a source claim without executing or extracting artifact code.
- Record complete request cost and retain existing release eligibility rules.
- Keep dates, notes, distribution bytes and canonical tag identity separate.

## Decisions

- For Maven-only `-dev-<number>` leads, use one fixed build-info source
  artifact URL instead of repeating a POM probe. Other existing lanes remain.
- Accept one redirect from that exact URL to the known JetBrains Maven object
  on its HTTPS delivery host. Require the exact corresponding path. Pass the
  signed URL through stdin and omit its query from arguments and evidence.
- Charge both HTTP calls to the existing shared budget and preserve one deadline
  across both hops. Retain the artifact digest under the original registry URL.
- Read one exact bounded source member from memory. Refuse malformed, unsafe or
  ambiguous content. Require the same exact Maven version and one immutable
  Git revision, then resolve that revision through the existing official API.
- Keep state separate from canonical release identity. A successful companion
  observation cannot qualify a Maven-only candidate.

## Risks / Trade-offs

The companion may be absent or differently published. Scoped redirect evidence
intentionally refuses an unknown delivery host or path. The current batch still
defers leads outside its four-version limit.

## Migration Plan

Validate redirects, archive parsing, independence and refusal behavior. Replay
the retained catalog, then run one fresh assessment and normal validation gates.
