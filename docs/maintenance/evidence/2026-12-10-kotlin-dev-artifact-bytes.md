# Kotlin dev Maven artifact byte evidence

The assessor compares one exact Kotlin/Native utility coordinate in the
public TeamCity build archive and the JetBrains dev Maven registry. Each
comparison starts from a corroborated checkout and the exact dev listing.
The CI metadata must name the precise member and report a size within 1 MiB.
Both complete JARs must match on SHA-256. The assessor reads the named member
directly and charges both hops of the exact signed registry delivery.

## Replay and fresh assessment

The [retained CI checkout packet](2026-12-10-kotlin-ci-build-revisions.md)
replayed all six catalogs with zero provider requests or freshness renewal.
It preserved all three corroborated checkouts and reported unavailable
archive-member receipts.

All three sampled `org.jetbrains.kotlin:kotlin-native-utils` JARs matched.

| Exact version | TeamCity build ID | JAR bytes | SHA-256 |
| --- | ---: | ---: | --- |
| `2.5.20-dev-7790` | 6888622 | 332,347 | `efedeaf0edf43fe43daf30067b82f6a7a2b9ae14a1f288b25f379af15a1545d2` |
| `2.5.20-dev-7612` | 6883079 | 332,348 | `63219e4e8e2aed7f344c0852c43da7007450fb0cb01992fdf884c1c6fb0c70ed` |
| `2.5.20-dev-7447` | 6877782 | 332,348 | `662b896d32fb46290fea9b37253f96a0224c20b30d6c8e312e3047b7c5aab0fa` |

The comparison used 12 physical requests and captured 1,994,641 response
bytes. The entire build-channel stage used 28 physical requests and captured
2,091,384 bytes. The two acquisition receipts bind each matching JAR to its
checkout record. The Swift exporter and companion compiler JARs retain their
own byte provenance requirements.

The Kotlin inventory contains 49,120 tags and 273 unknown names. Of the 3,981
build tags awaiting canonical publication binding, 51 were listed in the
checked channels and 3,930 were absent. Descriptor checks were deferred for
48 listed tags. Two historical publications remain unreadable.

## Qualification and verification

The adopted Kotlin `2.5.0-RC` and stable `2.5.0`
passed static quality, all 31 pinned suites, Android/shared tests, the iOS
PullRequest plan and both Debug builds. Impact, constraints, evidence export
and owned-workspace cleanup completed.

The captured advisory sets each completed 630 queries. The security
comparison remains incomplete with 64 retained IDs and 32 blocking findings
(29 High and 3 Critical).
The full run used 384 of 384 allowed provider requests in
39 minutes and 43 seconds (17:29:22–18:09:05 UTC).
The failure ledger records 38 missing checksum sidecars and 8 network failures.

All 124 release-assessment contracts passed, including digest, size and
transport refusals. Strict OpenSpec validation passed. The packet verified
against frozen source and index before these evidence edits. Replay
reproduced all six fresh catalogs. Upstream and security remain incomplete,
so manual assessment and adoption stay gated.
See the [completion contract](../maintenance-completion.md).

- Retained replay packet: `b08fcf70569128496ef653fbb6898af36dcefdaabcb2fc2d1116a0601adbd179`.
- Fresh assessment: `378c18350bfb51edb009d249c54cf7d1`.
- Qualification: `f8bd839d9132c6893b05267c781ee0ec`.
- Fresh packet: `9acee0af3ef10caf8b67d974468d5bbc782d76127ae74a421a7bafe76c93ea0f`.
- Frozen source: `4f7b9aae3d79f35fab7864f8ae08175ead6e2e50522fa3551f39c2c916ce488f`.
- Source base: `28c1679848d2d46da53ba27ba4b70c73be0748ff`.
