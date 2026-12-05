# Space review-metadata result — December 5, 2026

The assessor now recognizes the exact root `.space/CODEOWNERS` path, acquires
complete hash-bound endpoints and parses a bounded subset of Space declarations.
It preserves quotation, owner/rule order and duplicate occurrences. Structural
changes have a separate review-routing finding; labels never become Mobi API
matches, runtime effects, artifact owners or retirement evidence. Pattern
matching and identity resolution are not performed. See the [supported subset
and bounds](../release-assessment.md#what-is-assessed).

## Automated result and limit

One fresh Kotlin-focused full run acquired 45 changed files. Both complete Space
endpoints were captured: 34,709 baseline bytes and 34,764 candidate bytes, bound
to regular-file modes and these Git blobs:

- Baseline: `6a5f4b3114c29a4588bc90efce31bc2cdb1b1b3a`.
- Candidate: `f96ff5a57e7554ebd40eb03a55d106e33ca3dc2d`.

The full policy encountered `space_codeowners_owners_missing`. The supported
subset requires a nonempty owner list, so interpretation stays **incomplete**:
no baseline/candidate rules, structural delta or partial credit are emitted.
The prior generic unsupported-format gap is now a specific refusal, not a closed
source-impact gap. The changed hunk alone cannot establish the complete policy.
Further syntax support requires its own documented semantics and controls;
this result does not infer that the upstream policy is invalid or irrelevant.

Both baseline and candidate passed static quality, all 30 pinned suites,
Android/shared tests, the iOS PullRequest plan and both Debug builds. The earlier
candidate bootstrap 504 did not recur; its dated packet remains unchanged.
All nine executed compiler settings agree within each phase, and both owned
workspaces were removed. Native qualification does not resolve source impact.

Fresh advisory requests completed for both captured sets of 633 queries.
The packet retains 64 advisory IDs, including 32 blocking findings classified
29 High and 3 Critical. The broader comparison remains incomplete; observed
common IDs establish neither complete coverage nor security clearance. No prior
risk decision is reused or renewed.

The run used the full 384-acquisition allowance in about 38m28s
(16:12:09–16:50:37 UTC). Its failure ledger contains 59 missing-sidecar HTTP 404s,
six network failures and 18 request-budget refusals. Those are not native
candidate regressions. Selected classpaths/bytes, unsupported or missing compiler
inputs, delegated graph conditions, archive limits and publication provenance
remain incomplete. Official guide/sample/issue acquisition completes; catalog
publication/name bindings and review-policy interpretation remain open.

The overall assessment is **incomplete**. Manual new-release assessment and
adoption stay gated. Merge, age/risk exceptions, signing/delivery and workaround
retirement remain human decisions. Adopted pins, platform floors, generated
output and guards are unchanged. Device/floor, restoration and Shared Home UI
acceptance remain separate.

## Verification

All 30 source-format contracts pass, including duplicate/order changes,
malformed/oversized input, byte amplification, exact endpoint acquisition,
review-label isolation and unchanged native obligations for actual code changes.
All 30 pinned suites, static checks and strict OpenSpec validation pass.
Focused history was restored with its original timestamp through the normal
tuple/policy/channel/component checks; only scheduling continuity transfers.
Raw policies, inventories, recordings and logs remain ignored evidence.

- Assessment: `5796377d8749f197eaf093e13e6aebbb`.
- Qualification: `b47f9ec4024295b4f1c896ccd3c5f955`.
- Packet: `4196b4aff2ea44f984564c2b6963778e0f8d193f95f2fc20ee1c752ffdeea9a1`.
- Frozen source: `312a2bc9bedeb97387ee08985af9bd5c2110ce8aa246b8a85dd41c3fc6b2ee35`.
- Source base: `18c543640e9585bbc0519556177d757375c33eca`.

The packet verified at 16:51 UTC with no integrity/freshness reasons and assessment
state `incomplete`, before result-note and checklist edits. That source/index
binding grants no adoption authority for a later source head.
