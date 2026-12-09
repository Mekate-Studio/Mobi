# Toolchain development distribution checksum evidence

The assessor checks one Maven-only dev build whose companion archive declares an
exact version and a Git revision that resolves through the official commit API.
It requires the literal version and SHA-256 from both official wrappers to agree
with the registry sidecar for that version's distribution archive. One exact
signed delivery hop is allowed per wrapper. The assessor records each hop in
the request budget and excludes the signed query from its receipts.

## Control and replay

The adopted 0.14.1 control matched the repository's existing pin using five
physical requests and 25,124 response bytes. The adopted archive is 420,237,101
bytes, above the 128 MiB aggregate provider budget. The first 64 MiB did not
reach the build-info JAR. The new check reads only the checksum declarations.

The [build-info packet](2026-12-09-toolchain-build-info.md) replayed unchanged
with zero provider requests or freshness renewal. The replay preserved all four
companion revision observations and reported unavailable wrapper receipts for
the checksum check.

## Fresh assessment

The provider receipts reproduced all six catalogs. The Toolchain batch used
17 physical requests for four companion revisions and one checksum check.
Of the 61 Toolchain leads, 57 remain deferred. The checksum check took five
requests and captured 25,142 response bytes.

| Observed field | Value |
| --- | --- |
| Version | `0.16.0-dev-4693` |
| Companion source revision | `cf46a6d3c5aeb727b4f0827b708e0f6e30d786fc` |
| Declared distribution SHA-256 | `829dcef4ff3ae64a1526dc5cac0a0aa3360d1ab4a7f49c5225eaeffb8af7e32c` |

The registry and both wrappers agree on the declared SHA-256. The archive was
not downloaded or hashed, and the companion revision's link to its bytes
remains unverified. Canonical Toolchain tags, release notes and publication
dates are still missing for these leads. The Kotlin catalog contains 49,074
tags, including 3,935 unbound build tags and 274 unknown tags. Unreadable
publication records also remain.

## Qualification and verification

The adopted Kotlin 2.5.0-RC and coordinated RC2 candidate passed static quality,
all 31 pinned suites, Android/shared tests, the iOS PullRequest plan and both
Debug builds. Impact, constraints, evidence export and owned-workspace cleanup
completed. Stable Kotlin 2.5.0 remained age-blocked.

Each captured advisory set completed 630 queries. The broader comparison
remains incomplete with 64 retained IDs and 32 blocking findings (29 High and
3 Critical). The run used 384 of 384 allowed provider requests in 38 minutes and
22 seconds (11:22:15–12:00:37 UTC). The failure ledger records 41 missing
checksum sidecars and six network failures.

All 111 release-assessment contracts passed, including refusal and per-hop
accounting checks. Strict OpenSpec validation passed. The assessment packet
verified against the frozen source and index before these evidence and checklist
edits. Upstream and security remain incomplete and the packet grants no adoption
authority. Manual release assessment stays gated under the
[completion contract](../maintenance-completion.md).

- Retained replay packet: `a63d06c92ef80f233d3116fbde06724eb7566f95ca82582627e1ce72bc036605`.
- Fresh assessment: `90a8fb2b48e9de4e12a20f8f34671cba`.
- Qualification: `48cacb56a1af8bb66cb18a8e0279f57d`.
- Fresh packet: `c7638d53ed9cd4027e6a23a4def084b15a1cb24cb17060499fc3ba41cd4d1b24`.
- Frozen source: `b240393b063f5907fe24d834b450214c5c8526fb8c07eb5d86c410f6463e1bad`.
- Source base: `cd2c1743a4525f31784df5ab33d473161973ac4b`.
