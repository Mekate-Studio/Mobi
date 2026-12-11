# Retained Kotlin dev artifact replay

The public `verify-kotlin-dev-artifacts` command reproduced two byte matches
from the prior packet while running from a later Mobi checkout. It
verified the captured tag, checkout, listings, archive member metadata and
both copies of each JAR. The command made zero provider requests and kept
the original assessment timestamp and source identity. The normal packet
verifier continued to refuse the older packet on source drift.

The retained packet with four unavailable artifact checks returned
incomplete with zero matches. The executable contracts verified refusals for
resealed claims with changed tag targets or digests, duplicate or out-of-window
receipts, and missing, modified or symlinked bodies.

The fresh assessment captured the same two exact dev JARs for
`2.5.20-dev-7971` from TeamCity build 6893230. Both verifiers passed on the
fresh packet. Two older rotating utility checks remained incomplete.

| Coordinate | JAR bytes | SHA-256 |
| --- | ---: | --- |
| `org.jetbrains.kotlin:kotlin-native-utils` | 332,348 | `d95471c9d7dc880cb0153c53749241df2882be078bd4329802699b28fda5bac9` |
| `org.jetbrains.kotlin:swift-export-embeddable` | 11,915,547 | `b8637639c154c419acb34fce11750f5fedf2ce5a69bdb43b0f81e14438973913` |

The offline result establishes reproducibility of the captured provider
evidence for the specific coordinate, version and checkout. It leaves
freshness, canonical release binding and security assessment to their
existing checks. See the [command and limits](../release-assessment.md).

## Qualification

The adopted `2.5.0-RC` and candidate `2.5.0` both passed Android/shared tests,
the iOS PullRequest plan and both Debug builds.
Static quality, all 31 pinned contract suites, all 135 release-assessment
contracts and strict OpenSpec validation passed. Owned native workspaces were
cleaned.

The full assessment used 384 provider requests in 37 minutes and 15 seconds
(17:29:11–18:06:26 UTC). Both captured advisory sets completed 630 queries
each. The catalog has 4,027 unbound build tags, including 52 listed in the
checked build channels.
Upstream and security remain incomplete, so manual assessment and adoption
stay gated. See [maintenance workflow completion](../maintenance-completion.md).

- Prior packet `adf4f2dc461da57724ddc2839411f443eb04377a054ebac77824ce6695584a4a`.
- Unavailable-artifact packet `37c8c8996aeea7e0623f02350fc0d3ebe009a0c35b77a97c1d5361d90e37f6fb`.
- Fresh assessment `8ec23094e76092594f9806360ba0164c`.
- Native qualification `99c6700105a872296b84004c041c12fb`.
- Fresh packet `39aaeaa1046bef007819787a6b5525265660d2f140f3b20f4b9bf4dde22241d0`.
- Frozen source `ccb3e8ed06f159bf013caaf04e1c493e4974be39e2933f3874be792838f02dd6`.
- Source base `5255c169764efe988212e0a7c47b49cae6855b00`.
