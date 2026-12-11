# Kotlin dev compiler artifact byte comparison

The fresh assessment matched the published `kotlin-compiler-embeddable` JAR
to the exact TeamCity archive member for `2.5.20-dev-7971`, build 6893230.
The utility and Swift exporter JARs also matched those from the same
verified checkout. The two older utility checks remained incomplete.

| Coordinate | JAR bytes | SHA-256 |
| --- | ---: | --- |
| `org.jetbrains.kotlin:kotlin-native-utils` | 332,348 | `d95471c9d7dc880cb0153c53749241df2882be078bd4329802699b28fda5bac9` |
| `org.jetbrains.kotlin:swift-export-embeddable` | 11,915,547 | `b8637639c154c419acb34fce11750f5fedf2ce5a69bdb43b0f81e14438973913` |
| `org.jetbrains.kotlin:kotlin-compiler-embeddable` | 52,867,504 | `ccda3a21c9f70012bf4c06a7ee2e3ea5cb3f2b35f4c08e7c7b230eece19ab6a8` |

The compiler comparison used four physical requests and recorded 105,735,216
response bytes. Both copies fit the 56 MiB content cap per copy. The build-channel
stage used 32 of its 36 allowed requests and recorded 130,302,556 response bytes.
The entire assessment recorded 195,798,024 response bytes. The shared budgets
remain 384 requests and 256 MiB.

The historical verifier reproduced all three matches from the new packet
with zero provider requests. It also reproduced the two original matches
from the older packet, preserving that packet's capture time and scope.
See the [command and limits](../release-assessment.md).

## Qualification

The adopted `2.5.0-RC` and candidate `2.5.0` both passed Android/shared tests,
the iOS PullRequest plan and both Debug builds.
Static quality, all 31 pinned contract suites, all 138 release-assessment
contracts and strict OpenSpec validation passed. Owned native workspaces were
cleaned.

The full assessment used 384 provider requests in 37 minutes and 19 seconds
(21:17:40–21:54:59 UTC). Both captured advisory sets completed 630 queries
each. The catalog has 4,034 unbound build tags, including 52 listed in the
checked build channels.
Upstream and security remain incomplete, so manual assessment and adoption
stay gated. See [maintenance workflow completion](../maintenance-completion.md).

- Prior packet `39aaeaa1046bef007819787a6b5525265660d2f140f3b20f4b9bf4dde22241d0`.
- Fresh assessment `0dd05ea61de62ba912c46c090a4485e2`.
- Native qualification `93fd4b85597d8dec98d1da680f8a1af2`.
- Fresh packet `4e37d2c48bae15f53663bd7e459ad45bd2a510524fbdcc6d8aa4e59bc7b70268`.
- Frozen source `12fb1fe40c914ce3b6013f2d684b44092b8308b18e64216b640fbf34dabd6198`.
- Source base `e4c0e7d702bb2cd716820632ac740a36acbb8a06`.
