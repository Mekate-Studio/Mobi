# Kotlin dev artifact priority sample

The offline replay selected `2.5.20-dev-7971` from the prior packet's captured
listings. The input lacked its descriptor receipt, so the replay kept that
attempt incomplete. It reproduced the two retained rotating results for
`2.5.20-dev-6687` and `2.5.20-dev-6677` with zero provider requests.

The fresh assessment restored the normal Kotlin cursor after
`2.5.20-dev-6666`. It selected `2.5.20-dev-7971` first as the newest exact lead
listed for both artifact coordinates. For the corroborated TeamCity build
6893230, both published JARs matched the exact CI archive members byte for
byte.

| Coordinate | JAR bytes | SHA-256 |
| --- | ---: | --- |
| `org.jetbrains.kotlin:kotlin-native-utils` | 332,348 | `d95471c9d7dc880cb0153c53749241df2882be078bd4329802699b28fda5bac9` |
| `org.jetbrains.kotlin:swift-export-embeddable` | 11,915,547 | `b8637639c154c419acb34fce11750f5fedf2ce5a69bdb43b0f81e14438973913` |

The rotating slots selected `2.5.20-dev-6526` and `2.5.20-dev-6313` and
advanced the cursor to `2.5.20-dev-6313`. Both checkouts were corroborated.
The utility checks still lacked archive metadata and remain incomplete.
The priority POM still lacks an immutable source revision. The two byte
proofs carry authority for the exact coordinates and build only.

The build-channel stage used 28 physical requests and captured 24,576,168
response bytes. The cap remains 32 physical requests and three descriptors.
Its two unavailable archive diagnostics used two requests. The full provider
budget remains 384 requests and 256 MiB.

The Kotlin inventory contains 52 listed leads and 3,965 absent from the
checked scopes. This run deferred 49 listed leads. Canonical release binding
remains open for all 4,017 build tags, alongside 273 unknown tags and two
unreadable historical publications.

## Qualification

The adopted `2.5.0-RC` and candidate `2.5.0` both passed Android/shared tests,
the iOS PullRequest plan and both Debug builds.
Static quality, all 31 pinned contract suites, all 133 release-assessment
contracts and strict OpenSpec validation passed. The assessment cleaned its
owned native workspaces.

The full assessment used 384 provider requests in 37 minutes and 42 seconds
(14:03:22–14:41:04 UTC). Both captured advisory sets completed 630 queries
each. The security comparison retained 64 IDs and 32 blocking findings
(29 High and 3 Critical).
The packet verified against frozen source and index. Offline replay reproduced
all six fresh catalogs. Upstream and security remain incomplete, so manual
assessment and adoption stay gated. See
[maintenance workflow completion](../maintenance-completion.md).

- Prior packet `37c8c8996aeea7e0623f02350fc0d3ebe009a0c35b77a97c1d5361d90e37f6fb`.
- Fresh assessment `9a378faf806a8d3de9c5b717af79438a`.
- Native qualification `cb6a95d1448b1212cd478dd66b02589b`.
- Fresh packet `adf4f2dc461da57724ddc2839411f443eb04377a054ebac77824ce6695584a4a`.
- Frozen source `7f542b4326151e542cc3fd8fe0170e6335ef982875692a67891ccb7ebbc71184`.
- Source base `6ed82a1a2c2bde0a5e862d13edeb84345e757fc7`.
