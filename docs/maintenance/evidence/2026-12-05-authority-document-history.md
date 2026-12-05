# Dated primary-guide evidence — December 5, 2026

The assessor now resolves the official Swift-export guide from complete dated
trees of `JetBrains/kotlin-web-site`, instead of querying one hard-coded path.
Commit/tree/path/blob checks bind the acquired bytes. Candidate-pinned path
history must reach a proven baseline ancestor; unsupported lineage or overflow
stays incomplete. Changed snapshots, including reverts, retain an explicit
actual-code applicability gap. Sample and issue evidence keeps its supporting
role; acquisition grants no adoption or retirement authority.

## Automated source result

The corrected full run resolves `docs/topics/native/native-swift-export.md`:

| Endpoint | Release timestamp | Selected repository commit |
| --- | --- | --- |
| Baseline | November 11, 10:19:34 UTC | `8b6808e8d4914252b2cd551a06e4a30e34852848` |
| Candidate | November 25, 10:43:53 UTC | `8abe6f6ef9da89c5b0eae80a0672c24f0ecb0e7f` |

Both guide snapshots bind blob
`d77cbd986bf8e787cf55dbb2f2d3392c6faa73ed` and body SHA-256
`98acd95f087255175244232ec07a10ecdd73b627ed49f98d39b487017d62ecd8`.
Traversal reaches baseline ancestor
`bf3340f659e8454ff6a2dd5563ce1207058379d1`, with no intervening guide snapshots.
Primary acquisition and the bounded authority collection complete without the
old `authority_history_commit_unavailable` gap. This establishes no new guide
change in this interval under the reported path-history model, not semantic
equivalence of Kotlin implementations or proof that a release contains an issue
fix. The official sample and both required YouTrack snapshots also collected.

Ancestry comparisons use page two, where GitHub omits first-page changed-file
patches. The two retained responses are 10,722 and 7,531 bytes, within the
unchanged 512-KiB cap. Tree responses retain the shared 8-MiB cap and 100,000-entry
limit; at most 16 history records are examined. Nonempty guide bodies are bounded
to 256 KiB each and 2 MiB total. No request/time/byte/concurrency limit increase, larger
response retry, endpoint fallback or schedule was added. See the [collector
guide and protocol references](../release-assessment.md#what-is-assessed).

## Qualification and remaining gaps

The baseline passed static quality, all 30 pinned suites, Android/shared tests,
the iOS PullRequest plan and both Debug builds. The candidate passed static
quality and all 30 suites, then its first Toolchain `version` invocation failed
while downloading the unchanged Toolchain 0.14.1 distribution:
`curl: (56) The requested URL returned error: 504`.
It records exit 56 and classification `infrastructure`, with log SHA-256
`7e0a2ad406472554042acb8a527cfb969372ae7fd3e8450f8a782f36e0a34d10`.
Candidate native jobs were not reached. Baseline passed/candidate inconclusive
establishes no RC2 regression or compatibility conclusion.

Both owned workspaces were removed. The corrected run took about 23m19s
(12:00:19–12:23:37 UTC), using 38/384 logical official acquisitions. Its provider
ledger records no acquisition failures; the native bootstrap's separate 504
remains visible in qualification evidence. No passing resolution pair exists,
so fresh paired advisory collection was not performed. Earlier native/security
packets and risk grants are not reused or renewed.

The assessment remains **incomplete**: catalog/publication identity gaps,
`.space/CODEOWNERS` interpretation, candidate qualification and broader selected
graph/byte provenance remain. Continue those automation gaps. Manual release
assessment and adoption stay gated. Merge, age/risk exceptions, signing/delivery
and workaround retirement remain human decisions. No adopted pins, guards,
generated output, platform floors or Renovate ceilings changed; device/floor,
restoration and Shared Home UI acceptance remain separate.

## Correction and verification

The first live attempt recorded a generic comparison transport failure. It was
interrupted through the owned coordinator's recovery path, recording baseline
inconclusive/candidate not attempted and complete cleanup. Its packet verified
before source correction and remains unchanged. It used 31 acquisitions and
about 5m51s. The correction avoids first-page patch payloads and distinguishes
curl's size-limit exit 63 as `provider_response_size`; the original generic
failure is not retrospectively relabeled. Contracts exercise that distinction,
unchanged response caps, identity/lineage refusals and change-and-revert cases.

The 77 assessment contracts, all 30 pinned suites, static checks and strict
OpenSpec validation passed. Focused history was restored through the normal
tuple/policy/channel/component checks with its original timestamp, transferring
only scheduling continuity. Raw trees, bodies, inventories and logs stay ignored.

- Corrected assessment: `cc0f863e7f81d2a632eb231ad8f7a03b`.
- Qualification: `9337d07851021bffe28e211540ac0e72`.
- Packet: `d807d5c6b557b70b9c5af6c54d1a7a52d6b74d5dc7af14a03df835030c9e371c`.
- Frozen source: `951b3e2eb0a32b6588dac73e5b0214e64bc456e745a471c14a75ca37ccdfb8b4`.
- Source base: `8b77043488578959cd4813f6bba39769688a0128`.
- Interrupted assessment: `d984d96b71e561e7409d4db6ba26d2d2`.
- Interrupted packet: `e5cf3968ad41948e40fd2993c76e8cda8eaea1d68d9114e6b3e545ea36ab8859`.

The corrected packet verified at 14:19:54 UTC with no integrity/freshness reasons
and assessment state `incomplete`. This source/index binding precedes result-note
and checklist edits and grants no adoption authority for a later source head.
