# Coordinated Kotlin candidate preparation — December 5, 2026

The assessor now prepares compiler and standalone exporter together. It verifies
the captured project/module inputs and produces one patch for all nine explicit
compiler selections plus the exporter's three compiler-owned dependencies.
Mixed, missing, ambiguous or unsupported declarations refuse before native
allocation. Scalar edits preserve unrelated pins/comments; parsed comparison
checks the intended semantic delta. The production version guard stays intact.

`assess-releases --component kotlin` runs the existing full pipeline with the
normal official catalogs, age/version rules and one-candidate/resource limits.
Focused scope/history cannot consume or advance default scheduled rotation.
No version-forcing option, provider fallback, schedule or workflow was added.
See the [guide](../release-assessment.md) for supported declaration limits.

## Full automated result

Normal eligible-version selection chose `2.5.0-RC2`. The isolated nine-file patch
changed every module compiler version and the exporter dependencies
`swift-export-embeddable`, `kotlin-native-utils` and
`kotlin-compiler-embeddable`. Original declarations remained on `2.5.0-RC`.

| Check | Baseline | Candidate |
| --- | --- | --- |
| Captured effective settings, all nine modules | 2.5.0-RC | 2.5.0-RC2 |
| Static quality and all 30 pinned suites | Passed | Passed |
| Android/shared tests and Android Debug | Passed | Passed |
| iOS PullRequest plan and iOS Debug | Passed | Passed |

The candidate passed the existing exporter/Native matching guard, generated one
Kotlin archive and eight Swift modules, and passed the native app checks. This
resolves the prior exporter-only preparation mismatch; the December 4 rejection
still applies to its original scoped patch. Historical packets are not edited.
Generated output, workaround guards and source adoption pins remain untouched.

Both owned workspaces were removed. The run took about 39m23s
(07:48:50–08:28:13 UTC), using 383/384 logical official acquisitions. The ledger
retains 67 HTTP 404 responses and seven network failures from publication-byte
checks; missing evidence remains incomplete. Existing request/byte/deadline,
concurrency, cache ownership and cleanup limits were not increased.

## Remaining assessment gaps

Advisory collection completed for each captured set of 633 queries. Each phase
observes 64 matching IDs: 29 High, three Critical and 32 Moderate. These are
matches for captured queries, including unresolved owner claims, not established
runtime reachability or a complete dependency/security inventory. Both phase
security states and the finding delta remain incomplete; no introduced/resolved
finding conclusion, security clearance or prior risk-grant reuse follows.

The exact Kotlin source interval collected, but primary-document history still
reports `authority_history_commit_unavailable`. Catalog interpretation/publication
binding remains incomplete, including 1,330 unknown Kotlin tag names and 57
Toolchain Maven-only leads. Source interpretation still blocks on
`.space/CODEOWNERS`. Selected owner/classpath coverage, archive limits, unsupported
library layouts/classifiers, independent byte provenance, missing sidecars,
transport failures and per-claim budget deferrals also remain explicit.

Continue automation for those named gaps. Native compatibility alone does not
close the assessment prerequisite. Manual new-release assessment stays gated;
adoption, age/risk exceptions, merge, signing/delivery and workaround retirement
remain human decisions. No adopted tuple, Renovate ceiling or platform floor
changed. Device/exact-OS-floor, restoration and Shared Home UI acceptance remain
separate.

## Verification and bindings

Preparation/refusal and focused-history controls pass within 69 assessment
contracts, including the actual current project's module coverage. All 30 pinned
suites, static checks and strict OpenSpec validation passed before the full run,
using the pinned Ruby 4.0.6 selected by the normal jobs.

- Assessment: `1a3adfdab87917d5c189b4f2ce82311d`.
- Qualification: `c41c4fddd2c0515b748565ed77f08a86`.
- Packet: `8e8dfd86cf32578a695e200f3bd7b909203060e56ee1a7d32522bdb17cd06fb1`.
- Frozen source: `ee62d7e072c66dece6df1578928e8dbadf60895c94bdcd5d8dda28443a130d85`.
- Candidate patch: `81239a160b13520771625b6524fd83d7193293bdf3d3807d42ea784806dd841e`.
- Source base: `373967e7dc1fe3d49e91be968daf5186cac655bb`.

Packet verification completed at 08:28:39 UTC with no integrity/freshness reasons
and assessment state `incomplete`. This source/index binding precedes result-note
and checklist edits; it grants no adoption authority for a later source head.
Default assessment history was absent and remained absent in this fresh checkout;
only the Kotlin-focused history was written. Raw logs/inventories stay ignored.
