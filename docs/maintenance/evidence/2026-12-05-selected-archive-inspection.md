# Prioritized archive inspection — December 5, 2026

Downloaded-JAR inspection now uses captured compiler/library and plugin file
hints before incidental cache entries, under the same 768-archive cap. The
priority manifest binds both capture digests. Normalized owned paths, SHA-256
and byte sizes must match the downloaded inventory; actual files are rehashed
before metadata reads. Unsafe paths, conflicting identities and malformed
evidence refuse. Unavailable capture and unmatched/deferred hints stay explicit.

Inspection priority allocates coverage. It grants no ownership, publisher-byte,
classloader, complete-classpath, adoption or retirement authority. Embedded Maven
metadata keeps its existing claim-only role. See the [limits and interpretation
boundaries](../release-assessment.md#what-is-assessed).

## Retained ordering and fresh inspection

The preceding packet had 153 fingerprint-matched selected library JARs per phase
outside its cache-first inspection allowance. A hash-bound ordering replay adds
those 153 library hints and two plugin hints ahead of incidental entries, within
the existing cap. The replay schedules slots only; the old workspaces were
cleaned, so it performs no metadata reads or freshness/qualification renewal.

One fresh Kotlin-focused full run then executes the scanner:

| Phase | Matched hints actually inspected | Total JARs inspected | Priority JARs deferred | Other JARs deferred |
| --- | ---: | ---: | ---: | ---: |
| Baseline | 155 | 768 | 0 | 1,378 |
| Candidate | 155 | 768 | 0 | 1,377 |

An independent bundle check verifies actual archive-path membership, inventory
fingerprints, capture bindings and manifest hashes. Counts agree with the
scanner receipts. Both receipts remain `incomplete` because the total inventory
exceeds the cap; no complete downloaded-archive or selected-classpath claim is
made. Native evidence retains the manifest and receipt through the existing
bundle, without committing raw inventories.

Both baseline and coordinated RC2 candidate pass static quality, all 30 pinned
suites, Android/shared tests, the iOS PullRequest plan and both Debug builds.
All nine captured module settings agree within each phase: baseline 2.5.0-RC,
candidate 2.5.0-RC2. The bounded source-impact stage completes, and both owned
workspaces are removed. Prior dated packets remain unchanged.

## Security, cost and remaining work

Fresh advisory requests complete for both captured 630-query sets. The packet
retains 64 observed advisory IDs, including 32 blocking findings classified
29 High and 3 Critical. Inspection coverage changes the captured query sets;
counts establish no cross-run vulnerability resolution or security clearance.
The broader comparison remains incomplete, and no risk grant is reused/renewed.

The run uses 384/384 logical official acquisitions in about 39m46s
(20:25:39–21:05:25 UTC). The failure ledger records 59 missing-sidecar HTTP 404s,
six network failures and 12 request-budget refusals. Native qualification passes;
these provider limits remain distinct from candidate regressions. Execution,
concurrency, provider and inspection allowances were not increased.

Catalog/publication identity, independent archive-owner verification, directory
input ownership, selected classpaths/bytes, missing or unsupported compiler
inputs, delegated conditions and broader provenance remain incomplete. The
improved inspection exposes additional selected-archive ownership obligations;
priority alone cannot satisfy them.

The assessment prerequisite remains **incomplete**. Continue those automation
gaps; manual new-release assessment and adoption stay gated. Merge, age/risk
exceptions, signing/delivery and workaround retirement remain human decisions.
Adopted pins, native guards, generated output, floors and schedules are unchanged.
Device/floor, restoration and Shared Home UI acceptance remain separate.

## Verification

The scanner passes 12 contracts, and the assessment harness passes 78 contracts.
Controls cover cap/ordering behavior, planned versus actual reads, unmatched and
conflicting hints, capture fallback, paths/symlinks/special files, input bounds,
manifest binding and unchanged attribution limits. All 30 pinned suites, static
quality and strict OpenSpec validation pass. Focused history restores with its
original timestamp through normal tuple/policy/channel/component checks; only
scheduling continuity transfers. Raw evidence stays ignored.

- Assessment: `8551b8eefb944727197f133461f75394`.
- Qualification: `dfb4600ad8a3008fd68aff70186f3153`.
- Packet: `7338986bb66258b3209aa9f90bc7947dc46bfbdcd62dff5ec0977396bda0a51a`.
- Frozen source: `30f77bd27e6343b92cbcde7731a1d6d38356fcd9533273a8bf908351c7967482`.
- Source base: `3807b0c5a67d39873fc020357c9b8647f1ba4cfc`.

The packet verified at 21:06 UTC with no integrity/freshness reasons and assessment
state `incomplete`, before result-note and checklist edits. That source/index
binding grants no adoption authority for a later source head.
