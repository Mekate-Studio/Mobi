# Early Kotlin publication accounting

The fresh automated catalog matched the two remaining early Kotlin prerelease
records to their exact GitHub release ID, advertised tag object and independently
resolved commit.

| Official publication | ID | Published at (UTC) | Resolved commit |
| --- | ---: | --- | --- |
| [M11.1-bootstrap](https://github.com/JetBrains/kotlin/releases/tag/M11.1-bootstrap) | 1099297 | 2015-03-27 18:16:15 | `c9e43fdf971416519ece1c530a99aa97bc861b91` |
| [dot-operator](https://github.com/JetBrains/kotlin/releases/tag/dot-operator) | 250943 | 2014-04-01 13:14:22 | `322d884b6295d14fea28aa1dfd23b5a77e80a731` |

The verifier confirmed the sealed assessment packet. The catalog accounted for
three historical records including the earlier `v1.2-rc1` proof. Unreadable records
fell from two to zero, and unrecognized tags fell from 273 to 271. The two
commit lookups captured 71,076 response bytes within the existing request
budget. The full assessment recorded 384 requests and 197,384,021 response
bytes. See the [previous catalog result](2026-12-11-kotlin-dev-compiler-artifact.md).

Both phases, adopted `2.5.0-RC` and candidate `2.5.0`, passed Android/shared tests,
the iOS PullRequest plan and both Debug builds. Owned native workspaces were
cleaned. All 31 pinned contract suites passed, including 141 release-assessment
contracts. The refusal cases cover moved, conflicting, unavailable and
mismatched evidence.

Kotlin still has 4,037 build tags without canonical publication binding and
271 unrecognized tags. Both advisory query sets completed 630 queries each.
The overall security stage remains incomplete, including selected-input owner
and provider-coverage gaps. The assessment prerequisite and adoption remain
gated. See [maintenance completion](../maintenance-completion.md).

- Assessment run `b8e66b91fc5770e722212518f28bc301`.
- Native run `d2388abad045335d6040dc1cdcb6ccfc`.
- Verified packet `bb4537f183588411e6604ecdea41605b6cfcf46d228da5df4f6d3673b991608c`.
- Frozen source `33d8146e8e30b51b9a61bac1908eef38c10103ddd6c11ff45d2fcd07b6aabb5e`.
- Source base `182b6a31dcc59644e35bd4eb2897b0109916a25e`.
