# Kotlin build-channel publication evidence

The assessor joins exact build-tag version tokens to four documented JetBrains
registry scopes. It checks the three Swift export coordinates in dev and the
compiler in bootstrap. The report retains the scope of each listing, complete
tag accounting and bounded examples. Canonical release and byte provenance
still require their own evidence.

## Replay and fresh assessment

The [retained historical publication packet](2026-12-09-historical-publication-targets.md)
replayed all six catalogs with zero provider requests or freshness renewal.
It retains 3,944 unbound build tags with
unavailable channel coverage because the earlier packet lacks those receipts.
The earlier catalog memberships and candidate list were preserved.

All four fresh listings completed.

| Channel | Artifact | Versions in listing |
| --- | --- | ---: |
| dev | `swift-export-embeddable` | 55 |
| dev | `kotlin-native-utils` | 84 |
| dev | `kotlin-compiler-embeddable` | 70 |
| bootstrap | `kotlin-compiler` | 262 |

Exact version spelling matched 50 of 3,960 unbound Kotlin build tags.
The remaining 3,910 were absent from those four listings at capture time.
The Kotlin inventory contains 49,099 tags, including 273 unknown names.
Two historical publication records remain unreadable.

Three exact dev POMs confirmed the artifact coordinates and official SCM
repository. All three lacked an immutable revision, leaving their source
claims unverified. The assessor deferred 47 listed tags for descriptor
checks. It used 10 physical requests and captured 27,747 body bytes. Each
POM used one scoped signed delivery hop with a query-free receipt.

The first run exposed the three redirects under the earlier transport rule.
It was interrupted and cleaned before the updated source was frozen. Its
native outcome remains inconclusive. The run IDs below identify both captures.

## Qualification and verification

The adopted Kotlin `2.5.0-RC` and stable `2.5.0`
passed static quality, all 31 pinned suites, Android/shared tests, the iOS
PullRequest plan and both Debug builds. Impact, constraints, evidence export
and owned-workspace cleanup completed.

Each captured advisory set completed 630 queries. The security comparison
remains incomplete with 64 retained IDs and 32 blocking findings (29 High
and 3 Critical). The full run used 384 of 384 allowed provider requests in
40 minutes and 32 seconds (20:40:42–21:21:14 UTC). The failure ledger records
38 missing checksum sidecars and six network failures.

All 118 release-assessment contracts passed, including scoped redirect and
per-hop accounting checks. Strict OpenSpec validation passed. The packet
verified against the frozen source and index before these evidence edits.
Replay reproduced all six fresh catalogs. Upstream and security remain
incomplete. Manual release assessment and adoption stay gated under the
[completion contract](../maintenance-completion.md).

- Retained replay packet: `ea714933f2494b37213660bc23e2e0e626012de7dfe84f2f9fd41d8c61095b9e`.
- Interrupted assessment: `77ddec6ae592bbbc8a91b82304e0412f`.
- Fresh assessment: `bc891d38db7467ec42f610427352cca4`.
- Qualification: `901b95b943c89c6fc884de492e6b52a4`.
- Fresh packet: `c10a5a1e4997c2d5e245b525fa607c4657e5d2d86dccc7d8535b36e794e47761`.
- Frozen source: `2999721898ef7c7cd66799b6bd5ba5906dd675f587c9f40ad77d94c2d7ec2fbd`.
- Source base: `28c5329ca590a315f787e1ca0bc079c6a7e108c4`.
