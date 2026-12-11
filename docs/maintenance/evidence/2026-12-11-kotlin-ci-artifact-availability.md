# Kotlin dev CI archive metadata availability

The retained replay reproduced all six release catalogs from the prior
verified packet. The utility metadata for `2.5.20-dev-6958` and
`2.5.20-dev-6696` contained empty names, so both results now read as
unavailable member metadata. The retained packet had no enclosing archive
metadata for those checks. The replay kept that diagnostic incomplete and
preserved the positive utility and exporter proofs. It made zero provider
requests.

A bounded TeamCity protocol control queried those same two builds and the
previously successful build 6865954. The provider returned empty member and
archive metadata for all three at that later capture. This observation
establishes no cause for unavailability. The earlier byte match retains its
original capture scope. See the [TeamCity artifact metadata API](https://www.jetbrains.com/help/teamcity/rest/manage-finished-builds.html#get-build-artifacts).

The fresh assessment resumed after `2.5.20-dev-6696` and corroborated
the three checkouts below. All four requested JARs had unavailable member and
archive metadata. Both coordinates on the first build shared its archive
lookup. Their byte proofs remain incomplete.

| Version | TeamCity build | Coordinates | Archive metadata |
| --- | ---: | --- | --- |
| `2.5.20-dev-6687` | 6851733 | `kotlin-native-utils`, `swift-export-embeddable` | Unavailable |
| `2.5.20-dev-6677` | 6851316 | `kotlin-native-utils` | Unavailable |
| `2.5.20-dev-6666` | 6850634 | `kotlin-native-utils` | Unavailable |

The archive diagnostics used three physical requests and captured 75 bytes.
The whole build-channel stage used 23 physical requests and captured 66,053
bytes. The stage cap remains 32 physical requests. The diagnostic reads
metadata from the same public build within the existing 384-request and
256 MiB provider budgets.

The Kotlin inventory contains 52 listed leads and 3,951 absent from the
checked scopes. This run deferred 49 listed leads. Canonical release binding
remains open for all 4,003 build tags, alongside 273 unknown tags and two
unreadable historical publications.

## Qualification

The adopted `2.5.0-RC` and candidate `2.5.0` both passed Android/shared tests,
the iOS PullRequest plan and both Debug builds.
Static quality, all 31 pinned contract suites, all 131 release-assessment
contracts and strict OpenSpec validation passed. The assessment cleaned its
owned native workspaces.

The full assessment used 384 provider requests in 38 minutes and 16 seconds
(08:26:07–09:04:23 UTC). Both captured advisory sets completed 630 queries
each. The security comparison retained 64 IDs and 32 blocking findings
(29 High and 3 Critical).
The packet verified against frozen source and index. Offline replay reproduced
all six fresh catalogs. Upstream and security remain incomplete, so manual
assessment and adoption stay gated. See
[maintenance workflow completion](../maintenance-completion.md).

- Prior packet `86fa1d6a0276ba39930db1c42a83af1f2147b43ba0e06bcad05b65e211327f9c`.
- Fresh assessment `5a61793e043eb1d931a30f6f5aeb3c4a`.
- Native qualification `cb7a43c34db99dc88eb318c22c38dd5b`.
- Fresh packet `37c8c8996aeea7e0623f02350fc0d3ebe009a0c35b77a97c1d5361d90e37f6fb`.
- Frozen source `518530e9e7167dcac1baa273d685b9a84fb9a529ebf1e2899b943413facc2550`.
- Source base `e3105ca0e0282d11a47cd99a4f453e799c8f52d5`.
