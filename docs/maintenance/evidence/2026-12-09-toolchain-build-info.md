# Toolchain development build-info evidence

The assessor checks the small official build-info sources JAR for Maven-only
Toolchain development builds. It reads the generated `AmperBuild.kt` member from
memory and requires the exact Maven version and a full Git revision. The official
commit resolver must return that same object. The reported state corroborates
the companion's source claim. It leaves canonical tags, release notes, dates
and distribution bytes as separate evidence.

## Replay and fresh assessment

The [December 8 packet](2026-12-08-toolchain-publication-recovery.md) replayed
unchanged with zero provider requests or freshness renewal. All 61 Toolchain
leads were accounted for, with four attempts reporting the companion receipts
unavailable and 57 deferred.

The new official path was checked on the adopted 0.14.1 artifact. Its generated
build information matched the captured adopted source tag. The legacy POM
probe remains for other Maven-only version shapes.

The fresh automated run attempted four of 61 Toolchain dev builds. Each
returned a source archive with an exact version and distinct revision. All four
revisions resolved through the official commit API. The batch consumed 12
requests: four registry reads, four HTTPS delivery hops and four commit reads.
It retained 7,537 bytes of companion artifacts and 86,308 bytes of commit
responses. Redirect receipts contain the exact query-free delivery path.
The remaining 57 leads were deferred. None of the four observations supplied
a canonical publication or qualified a Toolchain candidate.

Replaying all six fresh catalogs from the recorded provider responses
reproduced the four observations and complete tag accounting. The Kotlin
inventory contained 49,063 tags, with 3,924 unbound build tags and 274 unknown
tags. Three unresolved Kotlin publication records remain.

## Qualification and limits

Both native phases passed for the adopted Kotlin baseline and coordinated RC2.
Static quality, all 31 pinned suites, Android/shared tests, the iOS PullRequest
plan and both Debug builds passed. Impact, constraints, qualification, evidence
export and owned-workspace cleanup completed. Stable Kotlin 2.5.0 stayed
age-blocked.

Both captured advisory sets completed 630 queries each. The broader comparison
remains incomplete with 64 observed IDs and 32 blocking findings (29 High and
3 Critical). The run used 384 of 384 allowed provider acquisitions in about
39 minutes (06:31:40–07:10:39 UTC). The failure ledger records 45 missing
checksum sidecars, six network failures and 48 request-budget refusals. The
Toolchain batch shares this budget with selected byte and security evidence.

## Verification

All 108 release-assessment contracts passed, including companion source
identity, archive refusal, redirect scope and per-hop accounting. Strict
OpenSpec validation passed. The assessment packet verified against frozen
source and index before these evidence and checklist edits. The recommendation
remains `incomplete` and adoption authorization is false. Manual release
assessment stays gated under the [completion contract](../maintenance-completion.md).

- Retained replay packet: `35cdaae395b2e3849f421001705ab64fd999d558550c0f582e550bed7bb80b1d`.
- Fresh assessment: `772d19c196c617ace3400d2a27463dbf`.
- Qualification: `905eb27725bb56429bc9c277d7f83c90`.
- Fresh packet: `a63d06c92ef80f233d3116fbde06724eb7566f95ca82582627e1ce72bc036605`.
- Frozen source: `3cc6da72881841c9fbf3b3e1f9dcfd784462fd777dc16c2b251793a388217bb5`.
- Source base: `542a9ed56014254ccb1cee5a09cf94bc0dc26cd5`.
