# Assessment protocol and attribution — December 4, 2026

The assessor now negotiates provider-specific response media and distinguishes
explicit compiler/test failures from dependency inventory text. Command evidence
retains classification beside exit status, duration and the original log hash.
The [guide](../release-assessment.md) records the protocol and attribution limits.

## Transport result

The fresh automated run acquired both required YouTrack snapshots with
`Accept: application/json` at 22:52:19 UTC:

| Issue | Response bytes | Response SHA-256 |
| --- | ---: | --- |
| KT-64572 | 3,048 | `53cf3613fe76a830107ca0f5343706f64b462e1a1392a0d574a6c857c6e962cf` |
| KT-80305 | 1,584 | `00906249de76e000e38ad968cdfcb2a688bf56342c4b6cc9f3f0cb73e2f8eef2` |

These are issue snapshots, not proof that a release contains a fix. Primary
document history still reports `authority_history_commit_unavailable`; authority
coverage remains incomplete. The run records no HTTP/network acquisition failure,
which does not complete missing semantic coverage or publication identity.

GitHub retains its vendor JSON type and API-only credential channel. OSV uses
standard JSON; raw document/artifact hosts use `*/*`. Success/failure receipts
record `request_accept`. No credential forwarding, alternate-media retry,
endpoint fallback, acquisition increase or schedule was added.

## Failure attribution

The prior RC2 log was marked failed because `compile.*error` connected COMPILE
scope to an `error_prone` artifact path over 3,032 bytes of inventory text.
The retained log verifies as
`a12d1da226eed90a6950b5a1643f74a6143a923e91f3d338896a5202092904ad`.
The corrected classifier reports infrastructure, with baseline passed and
candidate inconclusive in the separate replay projection. It issues no requests
or native jobs and renews no evidence. The original packet/result stays unchanged.

Explicit source diagnostics, Kotlin/test markers, network/prerequisite precedence
and unsupported-target handling retain their controls. The focused suites pass
65 assessment contracts and 31 rehearsal contracts, including actual curl-header
and command-evidence checks. Process/resource contracts require host process
inspection; their initial sandbox permission failures were rerun successfully
with that access, not treated as source failures.

## Full automated outcome

The prior history snapshot validated for the current tuple/policy and retained
its original hash/timestamp. Normal rotation selected Kotlin `2.5.0-RC2`.
Both source endpoints verified against the advertisement and the source interval
collected successfully.

The baseline passed static quality, all 30 suites, Android/shared tests, the iOS
PullRequest plan and both Debug builds. The candidate passed static quality,
all 30 suites, Android/shared tests and Android Debug. Its iOS test build then
failed at Swift-export generation:
`The standalone exporter and Kotlin/Native versions must match`.
The existing guard stayed intact. Candidate iOS Debug was not attempted.

This rejects the scoped exporter-only patch against the selected Kotlin/Native
tuple; it establishes no release-wide Kotlin defect. The command records exit 65
and classification `failed`. No further candidate patch, coordinated compiler
selection, guard relaxation or adoption was attempted. Such candidate preparation
needs its own automation implementation and qualification.

Both owned workspaces were removed. The run used 29/384 logical acquisitions in
about 31m44s (22:51:46–23:23:29 UTC). Header/diagnostic contracts and retained replay
used no network. Existing byte/deadline/concurrency limits remain.

The assessment remains **incomplete**: primary history, unsupported source format,
catalog/publication and broader graph/provenance coverage remain open. Kotlin
retains 1,330 unknown names and 3,872 blocked inferred build leads; 57 Toolchain
Maven-only rows lack canonical publication/source binding. The failed candidate
provides no passing resolution pair for fresh advisory collection. No advisory
clearance, safe finding delta, approval renewal or old risk-grant reuse follows.

Manual new-release assessment stays gated. Adoption, exceptions, merges, signing
and workaround retirement remain human decisions. Device/exact-OS-floor,
restoration and Shared Home UI acceptance remain separate.

## Bindings

- Assessment: `b00ce19fbc3299c71f99f90a74f366f4`.
- Qualification: `306999d395ff2eff97694c91cd287026`.
- Packet: `45c5e8ba0821c8dd78729d7eb85ad2b6adef1104f0dfb8579231f392e67e3dd1`.
- Frozen source: `a54803d959c6d81342a476227ebc4c267e585bae5fdc97ca200bfe1b3ea44b53`.
- History: `7b4b1985a3986f277b082c2aedcff1c006e9d70313dd7751f744e49ad11265d7`, recorded December 3 at 20:34:28 UTC.
- Replayed historical packet: `edd24946b0a41193e40a83152fc50c64685eb7d2b242b10402c3baf8dcd2ca10`.

The packet verified at 23:24:43 UTC with no integrity/freshness reasons and
assessment state `incomplete`. This binding precedes result-note/checklist edits
and authorizes no adoption for a later source head.
