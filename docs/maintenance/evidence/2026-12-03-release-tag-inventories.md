# Official release tag inventories — December 3, 2026

The full automated assessment from main `e537b42` collects complete official
Git tag advertisements for all six selected repositories. The former four-page
tag API bound is removed. Acquisition coverage and release interpretation remain
separate: unsupported tag names and published release records still block the
assessment prerequisite.

## Observed inventory

| Component | Unique tags | Advertised records | Annotated tags | Unrecognized names |
| --- | ---: | ---: | ---: | ---: |
| toolchain | 29 | 29 | 0 | 1 |
| kotlin | 48,949 | 97,570 | 48,621 | 47,601 |
| metro | 87 | 174 | 87 | 0 |
| tca | 163 | 163 | 0 | 0 |
| clocks | 17 | 17 | 0 | 0 |
| concurrency_extras | 14 | 14 | 0 | 0 |

Annotated tags contribute a tag object and a peeled record; these identities
remain separate and neither is promoted to a candidate commit. The official
commit resolver still supplies selected interval commit identities. All unknown
names remain counted gaps, with raw advertisements retained as ignored
digest-bound evidence. No historical-name allowlist or publication-date guess
was introduced. Recognized releases at/below baseline are filtered before
interval publication-date and notes validation; unknown published release tags
and malformed newer records retain conservative failures.

## Bounds and qualification

Each inventory uses the existing isolated Git launcher with one 30-second
operation, 8 MiB stdout/stderr per file and 150,000 advertised records. An empty
template-free Git directory is initialized and addressed explicitly, preventing
parent repository configuration inheritance when temporary storage is nested in
another checkout. Local-only contracts reproduce that inheritance failure and
verify the correction, including empty-stderr failures. No objects are fetched;
temporary stores are removed before qualification. The
[implementation guide](../release-assessment.md#official-tag-inventory-coverage)
records cache, transport and accounting limits.

The final run retained 7,222,104 raw tag bytes, lasted 39 minutes 31 seconds
(11:12:09–11:51:40 UTC), and used 358 of 384 logical official acquisitions,
including six Git inventories. Git protocol negotiation can involve multiple
HTTPS requests within one bounded invocation. Shared byte/deadline limits,
concurrency one, one age-eligible qualified candidate, the release API's separate
four-page bound and the Maven 4,000-version bound remain in force.

Both baseline and candidate passed static quality, all 30 pinned contract suites,
94 Android/shared tests, the iOS PullRequest plan and both Debug builds. The
focused assessment suite now has 48 contracts. Owned workspaces were removed.
The final run uses a fresh scoped history file; earlier histories and receipts
were preserved. Development also retained an interrupted parser-ceiling attempt
and a complete pre-isolation run; neither substitutes for the final source result.
Raw inventories, recordings and logs stay ignored or in the existing CI bundle.

## Remaining assessment gaps

Kotlin retains `unreadable_release_record` and `unrecognized_tag_catalog_entry`;
Toolchain retains `unrecognized_tag_catalog_entry`. Maven-only versions without
official release notes/publication dates remain explicitly blocked. Complete
advertisement acquisition does not classify opaque source/checkpoint tags or
establish supported equivalence for historical release-name formats.

Impact retains `service_provider_owner_unproven`,
`protobuf_generated_owner_unproven`, `unsupported_source_change_format` and
`opaque_runtime_binary_change`. Broader selected-classpath, archive, shading,
publication-byte and delegated configuration provenance remains incomplete.
Named advisory query sets completed 633 queries per phase, each reporting
64 findings: 32 Moderate, 29 High and three Critical. Provider evidence retains
58 HTTP 404 responses and four network failures. No safe finding delta or
retained risk-approval reuse is established.

Continue automated catalog interpretation using official publication evidence,
alongside the remaining actual-code and security/provenance coverage. Manual
new-release assessment remains gated. Adoption, exceptions, merges, signing and
workaround retirement remain human decisions. Physical-device/exact-OS-floor,
restoration, Shared Home UI and credentialed delivery acceptance remain separate.

## Bindings

- Assessment: `a54b3fd9fcd33ae7aa85e0a7f4f910a5`.
- Qualification: `8524f4f3c8f02dbafc732a33d195c4ad`.
- Packet: `d38e6b8b35e6b70fa6853ecbe7262c1d41c349627d2052a15bd59338f1313a12`.
- Assessment source: `aa80fb239e261d874967ce726c70a5ce8305c30315ddcf06abaa66576adfe5fc`.

The exact packet verified at 11:51:57 UTC with no integrity/freshness reasons and
assessment state `incomplete`. This source binding precedes the result note and
checklist updates; it is not an adoption approval for a later source head.
Frozen qualification evidence/check/result receipts were preserved.
