## Context

See proposal.md. The current observed-resolver join assigns no named owner to the two selected compiler plugins. Effective settings expose explicit dependencies and Compose enablement; the historical plugin resolver adapter only supports old Toolchain mappings. Existing AssessmentHTTP already owns request/deadline/cache/evidence/backoff limits and binary-safe bodies.

## Goals / Non-Goals

**Goals:** identify actual selected plugin bytes using configured reference leads and independent published JARs, preserving module/platform/argument identities and paired provider ordering.

**Non-Goals:** resolving transitive plugin graphs, complete compiler classpaths, shaded contents, plugin activation/behavior proof, dependency adoption or retirement. Invocations without selected plugin inputs do not establish activation coverage. Existing generic JVM trace labels remain outside this slice; an unsupported plugin-bearing scope fails incomplete.

## Decisions

- Retain executed Toolchain version and effective settings in owner inputs. For each plugin-bearing invocation, compare applicable platform fragment root sets; disagreement fails that scope. Explicit coordinates are leads only. Classifiers/packaging and additional enabled builtins remain unsupported rather than guessed.
- Resolve the executed Toolchain tag to an immutable official Git commit and read CompilerPluginConfig.kt through the existing GitHub API transport. Verify the file's Git blob identity, retain body/digests, and parse a narrow Compose mapping form. Unknown forms remain incomplete. This replaces manual version-specific mapping grants; the old historical adapter stays unchanged.
- After both phases' advisory batches and records, fetch each unique configured JAR once through the existing supported Maven endpoint. Match SHA-256 and byte length per invocation. Preserve ambiguous matches, missing roots and unassigned selected bytes; do not infer coordinates from local paths or treat a root declaration as successful selection.
- Bound settings to 1 MiB, source to 64 KiB, roots to 16 unique components across phases, each artifact to the existing 8-MiB HTTP cap, and aggregate reference bodies to 32 MiB. Reserve a full body allowance before each request. Existing HTTP/executor deadlines, request cap, Retry-After and evidence cleanup apply; no fallback repository, new resolver, native worker or schedule is introduced.
- Keep published-byte plugin bindings separate from observed delegated-resolver bindings. Both are scoped evidence; neither establishes complete classpaths or shaded/service ownership. Summaries carry counts/digests; raw source/artifacts remain ignored evidence.

## Risks / Trade-offs

- Future source/settings syntax → explicit incomplete mapping, with raw authority retained.
- Large plugins or exhausted provider budgets → incomplete references, never relaxed limits.
- Same artifact bytes under multiple coordinates → ambiguous ownership, not first-match selection.
- Missing transitive/target/shaded coverage → wider provenance gates remain open even when both selected plugin owners are identified.

## Migration Plan

Add focused adversarial contracts with capture/security regressions, replay both retained phase inputs automatically under bounded network cost, and publish compact evidence. Require normal local native and hosted gates. Manual new-release assessments remain gated.
