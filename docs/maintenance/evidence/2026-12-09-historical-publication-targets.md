# Kotlin historical publication target evidence

The assessor can place an exact short historical prerelease publication when
one of its two official labels omits an ordinal. It requires the complete
Kotlin release listing and exact tag advertisement, agreement on an older
namespace and prerelease family, and a numbered build at the same advertised
target. Conflicting records or targets preserve the blocker. The proof
accounts for a historical record and grants no canonical version or
independently resolved commit.

## Replay and fresh assessment

The [retained checksum-run packet](2026-12-09-toolchain-distribution-checksums.md)
replayed all six catalogs with zero provider requests or freshness renewal.
The rule moved one tag from unknown to historical, from 274
to 273 unknown tags. The remaining catalog data and
the candidate list matched the retained packet.

In the fresh run, the official record for `v1.2-rc1` and the numbered build
`build-1.2.0-rc-39` shared the advertised target
`3fcbb4307f57a6e836c0176dd83816a094cfe21c`. The run accounted for that historical publication.
The Kotlin catalog still has 273 unknown tags
and 3,944 unbound build tags across
49,083 tags. The two remaining unreadable records are
`M11.1-bootstrap` and `dot-operator`. This rule adds no provider requests.

Toolchain canonical publication and archive/source-binding gaps remain.
The Toolchain batch probed 4 publication leads and
left 58 deferred.

## Qualification and verification

The adopted Kotlin `2.5.0-RC` and stable `2.5.0`
passed static quality, all 31 pinned suites, Android/shared tests, the iOS
PullRequest plan and both Debug builds. Impact, constraints, evidence export
and owned-workspace cleanup completed. Stable Kotlin `2.5.0` cleared the age
gate. The one-candidate budget deferred `2.5.0-RC2`.

Each captured advisory set completed 630 queries. The security comparison
remains incomplete with 64 retained IDs and 32 blocking findings (29 High and
3 Critical). The run used 384 of 384 allowed provider requests in 41 minutes
and 23 seconds (16:08:12–16:49:35 UTC). The failure ledger records 42 missing
checksum sidecars, one missing Toolchain release record, six network failures
and 54 request-budget refusals.

All 114 release-assessment contracts passed, including missing, ambiguous,
conflicting and truncated evidence. Strict OpenSpec validation passed.
The packet verified against frozen source and index before these evidence and
checklist edits. Replay reproduced all six fresh catalogs. The recommendation
remains incomplete, with upstream and security evidence outstanding. Manual
release assessment and adoption remain gated under the
[completion contract](../maintenance-completion.md).

- Retained replay packet: `c7638d53ed9cd4027e6a23a4def084b15a1cb24cb17060499fc3ba41cd4d1b24`.
- Fresh assessment: `333e1f4177bdadc3c7177cf6c1c3eef0`.
- Qualification: `d0f10a69a9b3f66ef06e57fe68e643c4`.
- Fresh packet: `ea714933f2494b37213660bc23e2e0e626012de7dfe84f2f9fd41d8c61095b9e`.
- Frozen source: `87edf26d1c393d9e67f5d0c7e25f44588d54309734f8175dc098a303772fc5cc`.
- Source base: `2ff79f460b8e716fd016764ce86b53eabc852937`.
