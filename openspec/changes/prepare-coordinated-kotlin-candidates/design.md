# Design

## Context

See proposal.md. All nine project modules select Kotlin explicitly. The exporter module owns swift-export-embeddable, kotlin-native-utils and kotlin-compiler-embeddable; the production generation script requires exporter/Native equality. Assessment patches are already digest-bound and applied only inside owned executor workspaces.

## Goals / Non-Goals

Prepare the actual selected tuple without changing runtime behavior, dependency policy or guards. Do not infer compatibility from matching versions or repair a candidate after qualification fails. Keep broader source, authority, catalog and security gaps visible.

## Decisions

- Enumerate project.yaml modules and require exact coverage by captured module files. Verify input hashes before interpretation. Require one explicit common settings.kotlin.version per module and exactly the three recognized Kotlin compiler dependencies in tools/swift-export. Reject conditional version overrides and unknown compiler-owned dependencies; defaults or additional compiler families require an explicit future adapter extension.
- Parse YAML safely, reject duplicate keys/aliases, and preserve source text with bounded replacements. Verify the parsed result differs only at intended fields. This avoids formatting churn while refusing unsupported syntax instead of making broad lexical substitutions.
- Add --component to the existing assessor, allowing only known component names. Keep all catalogs and age/version rules, but defer other components explicitly. Bind focused selection into scope and use a component-specific history file; scheduled/default history and rotation remain unchanged. No version-forcing option, new endpoint, retry or budget is added.
- Exercise actual current project preparation and refusal controls without providers. Then run one focused full automated assessment from frozen source; its observed graph and existing native guard establish what actually executed. Never treat patch consistency as native compatibility or security clearance.

## Risks / Trade-offs

- Future declaration syntax can refuse preparation → retain a specific incomplete reason before native allocation; no fallback to exporter-only edits.
- Matching compiler versions can still fail builds → retain baseline-versus-candidate attribution and cleanup; no guard bypass or automatic second proposal.
- Focused history could disturb scheduling → separate paths and scope, with tests for default continuity and cross-scope refusal.

## Migration Plan

Pass focused contracts, run and verify the full local assessment, record compact evidence and remaining backlog, then pass all pinned suites, static/OpenSpec validation, the normal full native commit hook and required CI in one implementation PR. Revert that PR for rollback. Leave merge, adoption, exceptions and retirement to the maintainer.
