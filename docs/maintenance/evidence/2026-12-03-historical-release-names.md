# Historical release-name interpretation — December 3, 2026

The full automated assessment from main `da925d2` now distinguishes corroborated
historical Kotlin naming families from unresolved publication/source identities.
The interpreter reuses official metadata and the complete tag advertisement;
it adds no provider request, schedule, dependency adoption or retirement.

## Observed interpretation

| Kotlin snapshot result | Count |
| --- | ---: |
| Historical published names classified | 48 |
| Published names still unresolved | 3 |
| Additional historical Git name classifications | 42,447 |
| Same-core inferred build leads blocked | 2,417 |
| Newer-core inferred build leads blocked | 1,420 |
| Other unrecognized tag names | 1,330 |

All 48,962 unique tags are accounted for: 43,793 historical,
2 newer canonical, 1,330 unknown and 3,837 blocked inferred leads. The raw
advertisement has 97,596 records, including peeled annotations, and remains
ignored digest-bound evidence. The earlier retained-snapshot replay had 3,824
blocked leads; the fresh run observes 13 additional leads without inheriting
publication or eligibility evidence for them.

## Evidence and limits

The official published [build-1.0.0](https://github.com/JetBrains/kotlin/releases/tag/build-1.0.0)
and [build-1.0.1](https://github.com/JetBrains/kotlin/releases/tag/build-1.0.1)
tag/title pairs corroborate the build-prefix naming inference. They have distinct
older numeric cores. IDs, official URLs, publication timestamps, full record
hashes, exact baseline/core and interpreter hash bind that evidence. These
observations are not a formal upstream naming policy or canonical artifact proof.
Only strictly older numeric cores receive inferred historical classification.

Short historical names such as `v1.4-M3` need exact tag/title token agreement.
Their major/minor namespace must be strictly older; an omitted patch cannot order
a short name within the selected major/minor namespace. Missing ordinals are not
invented. `v1.2-rc1`, `M11.1-bootstrap` and `dot-operator` remain unresolved;
old publication dates alone do not waive their interpretation gaps.

Same-core prereleases remain blocked even when a version comparator orders their
labels before RC. The 3,837 same/newer inferred leads form one blocked group tied
to the complete advertisement digest. `per_version_assessment_complete` stays
false. Grouping preserves unresolved membership; it does not claim complete
individual-version assessment. A build label cannot borrow a canonical release's
notes/date/commit or enter qualification. The
[implementation guide](../release-assessment.md#historical-release-name-interpretation)
records the inference and acquisition bounds.

## Qualification, cost and remaining work

The fresh run lasted about 39 minutes 30 seconds (16:59:55–17:39:24 UTC), using
358 of 384 logical official acquisitions. Naming interpretation adds no requests.
Four release pages/400 records, at most four naming-proof records and the
existing tag/byte/deadline limits remain in force. Raw inventories, logs and
recordings stay ignored or in the existing CI bundle.

Both baseline and candidate passed static quality, all 30 pinned contract suites,
94 Android/shared tests, the iOS PullRequest plan and both Debug builds. The
focused assessment suite now has 54 contracts. Owned workspaces were removed.

The assessment remains **incomplete**. Kotlin retains unreadable published
records, unrecognized tags and unbound build-publication coverage; Toolchain
retains an unrecognized tag. Missing official dates/notes still block Maven-only
versions. Impact retains `service_provider_owner_unproven`,
`protobuf_generated_owner_unproven`, `unsupported_source_change_format` and
`opaque_runtime_binary_change`. Broader selected-classpath, archive, shading,
publication-byte and delegated configuration provenance remains incomplete.
Named advisory query sets completed 633 queries per phase, each reporting
64 findings: 32 Moderate, 29 High and three Critical. Provider evidence retains
58 HTTP 404 responses and four network failures. No safe finding delta or
retained risk-approval reuse is established.

Continue automated publication/source-identity binding and interpretation of the
remaining names, alongside actual-code and security/provenance coverage. Manual
new-release assessment remains gated. Adoption, exceptions, merges, signing and
workaround retirement remain human decisions. Physical-device/exact-OS-floor,
restoration, Shared Home UI and credentialed delivery acceptance remain separate.

## Bindings

- Assessment: `448b792751a524bb9b0fbe2a424c9de4`.
- Qualification: `e9badab51fc2f69ba79dd538d1c5d8e5`.
- Packet: `a81e0c5a0d4453bab69e50144e07358c6c757d47da2016295152d86ffa4e8df5`.
- Assessment source: `d50fa5ae34828b53565037bfa1db234e6d88cab98b6f11dc40c6276dc4a380a1`.
- Kotlin raw tag advertisement: `d1c34bf9cc730d314c44e292c700989c2726f74186dba919365a0dc62d27a40f`.

The exact packet verified at 17:40:46 UTC with no integrity/freshness reasons and
assessment state `incomplete`. This source binding precedes the result note and
checklist updates; it is not an adoption approval for a later source head.
Frozen qualification evidence/check/result receipts were preserved.
