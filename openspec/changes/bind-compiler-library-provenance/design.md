# Design

## Context

See proposal.md. AssessmentClasspaths already rederives capture/trace/settings bindings. AssessmentSecurity runs both advisory batches and shared finding records before plugin references and optional archive checksum leads. The retained data has direct Maven-cache JAR/AAR/KLib files and extracted AAR `classes.jar` inputs.

## Goals / Non-Goals

Verify supported publication byte correspondence with phase/invocation identity and bounded cost. Preserve resolver provenance as a separate authority. Implicit runtime inputs, arbitrary transforms, shaded internals, complete native ownership and approval decisions remain outside this increment.

## Decisions

- Parse only the observed normalized Kotlin Maven-cache layout and standard Maven filenames. Use coordinates as leads, never as owner proof. Reject classifiers, snapshots, traversal and unfamiliar nesting explicitly.
- Reuse AssessmentHTTP and the selected supported Maven endpoint. Verify direct file SHA-256 sidecars; retrieve published AARs when selected `classes.jar` needs a member comparison. ZIP inspection never extracts or executes content and rejects duplicate/encrypted/special/oversized entries.
- Group and deduplicate publications across phases; prioritize unassigned archive intersections, then deterministic paths. Limit to 32 publications, 32 MiB retrieved bodies, 8 MiB/body and 4 KiB/checksum. ZIP inspection has a 10-second deadline, 4,096 entries and 8 MiB/member. Reserve the HTTP body allowance before requests; unavailable or deferred roots stay explicit.
- Query safe coordinate leads conservatively in the initial paired advisory batches, labeled as unverified leads. After publication verification, attach exact verified-input/query bindings and label their origins separately. This preserves advisory-first collection without a second round of provider calls. Missing advisory coverage never gains credit through a byte match.
- Keep per-input and per-archive identities separate. Equal-byte competing coordinates and conflicting embedded claims remain ambiguous/conflicting. Published matches do not rewrite observed resolver ownership or clear global classpath/provenance gaps.

## Risks / Trade-offs

Missing SHA-256 sidecars and large AARs → explicit gaps, no fallback registry or weakened algorithm. A bounded subset cannot prove absent libraries unused → retain complete-classpath and implicit-input blockers. Extra conservative advisory leads → existing request/deadline cap and shared cache remain authoritative.

## Migration Plan

Add collector and contracts, integrate with existing paired flow, replay bound retained inputs with live publication requests, record compact coverage/cost, then run normal local and hosted gates. No workflow or selected dependency changes; reverting the implementation restores prior incomplete behavior.
