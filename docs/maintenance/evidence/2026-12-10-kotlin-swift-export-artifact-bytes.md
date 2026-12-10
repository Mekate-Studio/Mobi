# Kotlin dev Swift exporter artifact bytes

An offline replay reproduced all six release catalogs from the prior verified
packet. The prior Kotlin window had no exporter archive-member receipt. The
new check kept its result incomplete, preserved the existing utility proofs,
and made zero provider requests.

A fresh full assessment restored the normal Kotlin scope after
`2.5.20-dev-7220`. It verified the complete dev Swift exporter JAR
against the exact TeamCity archive member for the same corroborated checkout.

| Coordinate | Version | TeamCity build | JAR bytes | SHA-256 |
| --- | --- | ---: | ---: | --- |
| `org.jetbrains.kotlin:swift-export-embeddable` | `2.5.20-dev-7101` | 6865954 | 11,801,214 | `6455873d2e95930c84a9f2f48b9f39b8629c158ccb7c32c94a374d8d6922d08e` |

The exporter comparison used four physical requests and captured 23,602,627
response bytes. The entire build-channel stage used 26 physical requests and
captured 24,324,040 bytes. The stage cap is 32 requests, with up to four for
the exporter. Both copies fit the 12 MiB route-specific cap. The generic
per-response cap stays at 8 MiB. All reads count against the existing
aggregate budget of 384 requests and 256 MiB.

The utility JAR also matched for `2.5.20-dev-7101`. For `2.5.20-dev-6958` and
`2.5.20-dev-6696`, TeamCity returned metadata that differed from the
expected utility member. Both utility checks stayed incomplete while their
checkout proofs remained visible. The assessment captured 51 listed and
3,941 absent build leads in its checked scopes. It deferred 48 listed leads.
Canonical release binding remains open for all 3,992 build tags, alongside
273 unknown tags and two unreadable historical publications. The exporter
proof covers one JAR. Wider exporter coverage and the compiler companion
remain open.

## Qualification

The adopted `2.5.0-RC` and candidate `2.5.0` both passed Android/shared tests,
the iOS PullRequest plan and both Debug builds. Static quality, all 31 pinned
contract suites, all 129 release-assessment contracts and strict OpenSpec
validation passed. The assessment cleaned its owned native workspaces.

The full assessment used 384 provider requests in 38 minutes and 42 seconds
(21:38:59–22:17:41 UTC). Both captured advisory sets completed 630 queries
each. The security comparison retained 64 IDs and 32 blocking findings
(29 High and 3 Critical).
The packet verified against frozen source and index. Offline replay reproduced
all six fresh catalogs. Upstream and security remain incomplete, so manual
assessment and adoption stay gated. See
[maintenance workflow completion](../maintenance-completion.md).

- Prior packet `aae2fdf6b908e3bb8e31ef9a8cd287bc557be7be55bdf6964d60fecd30dcd204`.
- Fresh assessment `ea026db6318af7620da4f4b3fee3938d`.
- Native qualification `647799f3be00024caac49b171536a738`.
- Fresh packet `86fa1d6a0276ba39930db1c42a83af1f2147b43ba0e06bcad05b65e211327f9c`.
- Frozen source `bf90800e93f7a1b575cdb1c710a3af296a1d9a7b95c699339571e3a5cde25697`.
- Source base `1b3faa84a7e6b1444f3306ad3e463ebb42f34bdf`.
