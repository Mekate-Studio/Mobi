# Classified publication verification — December 6, 2026

The assessor now recognizes bounded explicit classifiers in direct JAR/AAR/KLIB
filenames following the [Maven repository layout](https://maven.apache.org/repositories/layout.html).
Leads and successful/incomplete references retain the classifier and exact URL.
Paired and queued collection keep different addresses separate. Filenames remain
unverified leads until independent publication bytes or SHA-256 evidence match.
Main-artifact and other-classifier references cannot substitute for that proof.

The supported classifier is 1–80 ASCII characters: an alphanumeric or underscore
followed by alphanumerics, underscores, dots or hyphens. Unsafe/malformed names,
version mismatches, snapshots, classified extracted folders and unsupported
members remain incomplete. The existing unclassified `classes.jar` AAR-member
layout is unchanged. No registry fallback, request/batch/byte-limit increase,
native guard change or schedule/workflow expansion was needed.

## Automated results

A hash-bound replay of the preceding captured inputs yields three classified
leads per phase under the same supported Maven endpoint. It performs no provider
lookup and renews no native/advisory freshness or approval. The fresh full
Kotlin-focused assessment then verifies all three in both phases:

| Component | Classifier | Independent reference |
| --- | --- | --- |
| Compose UI UIKit iOS simulator 1.12.1 | `cinterop-utils` | Published SHA-256 sidecar |
| atomicfu iOS simulator 0.32.1 | `cinterop-interop` | Published artifact bytes |
| Skiko iOS simulator 0.150.1 | `cinterop-uikit` | Published SHA-256 sidecar |

An independent bundle check rederives each lead, verifies receipt/file hashes,
matches exact URLs and classifier identities, and checks captured fingerprints
against the published reference. Each phase has 279 inputs, 263 publication
leads and 258 verified inputs: 167 direct matches and 91 AAR-member matches.
There are 162 verified scanned-archive intersections. These counts establish
publication correspondence within the captured model, not full resolver graphs,
shading, classloader execution or complete selected classpaths.

Five addressable inputs retain network failures. One nested AAR member, nine
SDK/local layouts and six directory inputs remain outside this publication
subset. Their ownership requirements are preserved; directory fingerprints are
not treated as published file identities. Earlier dated packets are unchanged.

Both baseline and coordinated RC2 candidate pass static quality, all 30 pinned
suites, Android/shared tests, the iOS PullRequest plan and both Debug builds.
All nine captured module settings agree within each phase: baseline 2.5.0-RC,
candidate 2.5.0-RC2. The bounded source-impact stage completes, and both owned
workspaces are removed.

## Security, cost and remaining work

Fresh advisory requests complete for both captured 630-query sets. The packet
retains 64 observed advisory IDs, including 32 blocking findings classified
29 High and 3 Critical. The broader comparison remains incomplete; observed
common IDs establish no complete coverage or security clearance. No prior risk
grant is reused or renewed.

The run uses 384/384 logical official acquisitions in about 38m53s
(19:54:47–20:33:40 UTC). Its failure ledger records 58 missing-sidecar HTTP 404s,
six network failures and 20 request-budget refusals. Native qualification passes;
provider gaps remain distinct from candidate regressions. Execution, concurrency,
provider and publication bounds are unchanged.

Catalog/publication identity, nested/local/directory input ownership, wider
selected graph/classpath/byte provenance, delegated conditions, archive limits
and provider coverage remain incomplete. Continue those automation gaps. Manual
new-release assessment and adoption stay gated. Merge, age/risk exceptions,
signing/delivery and workaround retirement remain human decisions. Adopted pins,
generated output and platform floors are unchanged; device/floor, restoration
and Shared Home UI acceptance remain separate.

## Verification

All 17 compiler-library and 17 publication-queue contracts pass, including
classifier bounds, exact URL separation, wrong bytes/sidecar filenames, lead
tampering and budget-paused references. All 30 pinned suites, static quality and
strict OpenSpec validation pass. Focused history restores with its original
timestamp through normal tuple/policy/channel/component checks; only scheduling
continuity transfers. Raw inventories, bodies and logs remain ignored.

- Assessment: `ffd7c3d83009911937a13ba5b8bc1075`.
- Qualification: `21fc222e4630cc30ebb6cc12f4bcfa8a`.
- Packet: `5936a75c1cc609df57a118bde60c9b63fa3ca32710479a04027688cc21b86ed9`.
- Frozen source: `637bc1555c19ad72763e9042e65405a2df446a4dd5b194efa2b20ecc54274a3a`.
- Source base: `f163bb7dc423732c8bf604341a58697ff7e33a42`.

The packet verified at 20:34 UTC with no integrity/freshness reasons and assessment
state `incomplete`, before result-note and checklist edits. That source/index
binding grants no adoption authority for a later source head.
