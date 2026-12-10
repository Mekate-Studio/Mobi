# Kotlin public CI build checkout evidence

The assessor checks exact published dev descriptors from the Kotlin registry.
When the exact coordinate and official SCM repository agree and the immutable
revision is missing, it verifies the exact Git tag and checks the public
TeamCity compiler and Maven-artifact configuration for that build number.
The query uses one configuration, asks for up to two rows and scans at most
5,000 builds. The CI match corroborates the build checkout. The registry
descriptor still lacks a link from that checkout to the Maven artifact bytes.

## Replay and fresh assessment

The [retained build-channel packet](2026-12-09-kotlin-build-channel-publications.md)
replayed all six catalogs with zero provider requests or freshness renewal.
It preserved the 50 listing matches and three POM observations. The new
checkout checks reported missing exact Git lookup receipts.

In the fresh run, 51 of 3,978 unbound build tags matched the four official
listings. The remaining 3,927 were absent from those scopes. Descriptor
checks were deferred for 48 listed tags. The captured advertisement, exact
GitHub tag and public TeamCity build agreed on these checkout revisions.

| Exact Git tag | TeamCity build ID | Checkout revision |
| --- | ---: | --- |
| `build-2.5.20-dev-7790` | 6888622 | `27f9ef0905fdfa775c3819fce7abd04db09442b7` |
| `build-2.5.20-dev-7612` | 6883079 | `0e9c3fcd15fefceec57f941bde0cdc053ed96bb4` |
| `build-2.5.20-dev-7447` | 6877782 | `cfa493ad2a477efc105699c12937c478f58e06f6` |

The three Git lookups and three TeamCity requests captured 68,750 body
bytes. The combined build-channel check used 16 physical requests and
captured 96,743 bytes. All three POMs retain the immutable revision gap.

## Qualification and verification

The first run produced the same three checkout matches and stopped at an
existing baseline executor fixture. Its packet verified with an inconclusive
baseline and complete cleanup. The executor suite passed in isolation and the
unchanged source was qualified in the retry.

The adopted Kotlin `2.5.0-RC` and stable `2.5.0`
passed static quality, all 31 pinned suites, Android/shared tests, the iOS
PullRequest plan and both Debug builds. Impact, constraints, evidence export
and owned-workspace cleanup completed.

Each captured advisory set completed 630 queries. The security comparison
remains incomplete with 64 retained IDs and 32 blocking findings (29 High
and 3 Critical). The full run used 384 of 384 allowed provider requests in
38 minutes and 42 seconds (12:04:16–12:42:58 UTC). The failure ledger records
38 missing checksum sidecars and six network failures.

All 121 release-assessment contracts passed, including scoped transport,
moved-tag, inconsistent checkout and unavailable provider cases. Strict
OpenSpec validation passed. The packet verified against frozen source and
index before these evidence edits. Replay reproduced all six fresh catalogs.
Upstream and security remain incomplete, so manual release assessment and
adoption stay gated. See the [completion contract](../maintenance-completion.md).

- Retained replay packet: `c10a5a1e4997c2d5e245b525fa607c4657e5d2d86dccc7d8535b36e794e47761`.
- Initial assessment: `767662ba38d17229c38c3e72bfe21ad8`.
- Fresh assessment: `a6e4699027670daebe257c8a8fd96518`.
- Qualification: `1751ff6e4144fe00ee19cf480368d251`.
- Fresh packet: `b08fcf70569128496ef653fbb6898af36dcefdaabcb2fc2d1116a0601adbd179`.
- Frozen source: `ae68e279ea20b47e4b742ad7e1ddbc32075de19cbcf2b703b5ad0fb7a185d357`.
- Source base: `4806fd4fabd26587f924227014205c5acb9e3151`.
