# Kotlin build-channel descriptor rotation

## Result

An offline replay reproduced all six release catalogs from the previous
verified packet. The first Kotlin descriptor window covered `2.5.20-dev-7790`,
`2.5.20-dev-7612` and `2.5.20-dev-7447`. The replay made zero provider requests.
It derived a scheduling cursor from that window and kept the snapshot's
original timestamp.

A fresh full assessment accepted the validation snapshot in the same Kotlin
component scope. It continued after `2.5.20-dev-7447` and advanced the
cursor to `2.5.20-dev-7220`. The next three leads were disjoint from
the replayed window, and all three published `kotlin-native-utils` JARs
matched the corresponding TeamCity archive member byte for byte.

| Exact version | TeamCity build | JAR bytes | SHA-256 |
| --- | ---: | ---: | --- |
| `2.5.20-dev-7326` | 6874809 | 332,348 | `cd7a00fba4ac0a65f59ab6a77eef11a5dc2f0e1d1fc08b7bd4545f435063775d` |
| `2.5.20-dev-7312` | 6873907 | 332,348 | `67db525ff9b7d7f63d123809b48e7ea9711fdceb13ebd7f54e6877f7e6a759ff` |
| `2.5.20-dev-7220` | 6870069 | 332,347 | `198b2ebb286facacebee3f1ce2acc600385b1e0a891bf0f45febc33a567cc7f1` |

The build-channel stage used 28 physical requests and captured 2,136,328
response bytes. The cap remains 28 physical requests and three descriptor leads
per assessment. Of the 3,987 unbound build tags, 51 were listed and 3,936 were
absent in the checked scopes. This run deferred 48 listed leads. The Kotlin
catalog still contains 273 unknown tags and two unreadable historical
publications. The assessed POMs still lack immutable source revisions.
The checkout and byte proofs cover one coordinate. Canonical publication and
the other coordinates remain open.

## Qualification

The adopted `2.5.0-RC` and candidate `2.5.0` both passed static quality,
all 31 pinned contract suites, Android/shared tests,
the iOS PullRequest plan and both Debug builds. The focused release-assessment
suite passed all 126 contracts, including scope isolation, wraparound and
cursor holds. Strict OpenSpec validation passed. Owned native workspaces were
cleaned.

The full run used 384 of 384 provider requests in
38 minutes and 47 seconds (20:03:31–20:42:18 UTC).
Both captured advisory sets completed 630 queries each.
The security comparison retained 64 IDs and 32 blocking findings
(29 High and 3 Critical).

The packet verified against frozen source and index. Offline replay reproduced
all six fresh catalogs using captured provider receipts. Upstream and security
remain incomplete, so manual assessment and adoption stay gated. See
[maintenance workflow completion](../maintenance-completion.md).

- Prior packet `9acee0af3ef10caf8b67d974468d5bbc782d76127ae74a421a7bafe76c93ea0f`.
- Fresh assessment `2e2d0a10687d43a933e7a2ae7996f4c1`.
- Native qualification `17793551fc421973a413b88918eb7810`.
- Fresh packet `aae2fdf6b908e3bb8e31ef9a8cd287bc557be7be55bdf6964d60fecd30dcd204`.
- Frozen source `0db8fb34aa94d72c928de80e16e42cdaf0eaaa881d80069c4f527f387cfc333e`.
- Source base `472ed942c8bdf9628690d51ef68648d17b46f531`.
