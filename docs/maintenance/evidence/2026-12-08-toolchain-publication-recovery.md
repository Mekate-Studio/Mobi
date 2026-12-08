# Bounded Toolchain publication recovery

The assessor now attempts missing Toolchain evidence for up to four exact Maven
versions per run. It gives precedence to canonical advertised tags, where an
official release response and independent commit resolution can recover a
publication. For a Maven-only lead, the exact version's POM can corroborate an
immutable SCM revision. The POM path provides no canonical release date, notes or
artifact byte identity.

## Replay and fresh assessment

The [retained December 8 packet](2026-12-08-kotlin-tuple-listings.md) accounted
for 60 Toolchain leads. Replay attempted four with no retained POM receipts
and marked all four incomplete with 56 deferred. It used zero provider requests,
kept the input bytes identical and renewed no freshness.

The fresh Toolchain catalog listed 61 eligible Maven-only leads. All four POMs
in the bounded batch matched their exact coordinates and versions and lacked SCM
metadata. The report retained four body digests and recorded
`toolchain_descriptor_scm_unavailable` for each inspection. The batch used four
requests and retained 1,760 response bytes. No follow-up source lookup was
eligible. The remaining 57 leads were deferred, and the Toolchain catalog
remains incomplete. All six catalogs and the batch result replayed from the
digested fresh provider responses with complete tag accounting.

## Qualification and limits

The adopted baseline and coordinated Kotlin/exporter RC2 candidate passed static
quality, all 31 pinned suites, Android/shared tests, the iOS PullRequest plan and
both Debug builds. Impact, constraints, qualification, evidence export and
owned-workspace cleanup completed. Stable Kotlin 2.5.0 stayed age-blocked.

Both captured advisory sets completed 630 queries each. The broader comparison
remains incomplete and reports 64 observed IDs and 32 blocking findings
(29 High and 3 Critical). The run used 384 of 384 allowed logical acquisitions
in 38m26s (19:29:37–20:08:03 UTC). The failure ledger records 52 missing
checksum sidecars, six network failures and 32 request-budget refusals. The
Toolchain batch shares the existing limit.

MNT-01 still needs a source of Toolchain publication metadata for the Maven-only
leads. The four descriptor results establish only the attempted scope. The
fresh Kotlin inventory has 3,913 unbound build tags, 274 unknown tags and three
unresolved publication records. Provenance, security coverage and the generic
approved patch handoff also remain open. Manual release assessment stays gated
under the [completion contract](../maintenance-completion.md).

## Verification

All 104 release-assessment contracts passed, including five controls for
canonical recovery, immutable SCM observation, refusal and request bounds.
Strict OpenSpec validation passed. The assessment packet verified against frozen
source and index before these evidence and checklist edits. The recommendation
remains `incomplete` and adoption authorization is false.

- Retained replay packet: `bdb16db981923071ebea02f68c98593ee5dfba85392bca9e2e2b0bd104db11c2`.
- Fresh assessment: `e7b40509a3db577800b8c70c3125cbdf`.
- Qualification: `3ccd0c1dfca2698784a33d5a44ec3bc1`.
- Fresh packet: `35cdaae395b2e3849f421001705ab64fd999d558550c0f582e550bed7bb80b1d`.
- Frozen source: `c6c240a2346bc1fdc9d740c958a6fc09f1b5c1f2b35e5ef81766128198b08ebb`.
- Source base: `0b2b3fd9b4262f36c55d684f86796f1c96f35262`.
