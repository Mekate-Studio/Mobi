# Compiler-plugin ownership stage — November 29, 2026

The automated collector now identifies both actual selected compiler-plugin
inputs in each retained phase of the [November 26 assessment](2026-11-26-automated-release-assessment.md).
This **plugin identity stage is complete** for those recorded inputs. The
overall assessment prerequisite remains **incomplete**.

## Actual result

| Selected input | Baseline owner / invocation records | Candidate owner / invocation records |
| --- | --- | --- |
| Metro compiler | `dev.zacsweers.metro:compiler:1.5.0` / 14 | `dev.zacsweers.metro:compiler:1.6.0` / 14 |
| Compose compiler | `org.jetbrains.kotlin:kotlin-compose-compiler-plugin-embeddable:2.5.0-RC` / 4 | Same / 4 |
| Verified unique selected plugins | 2 / 2 | 2 / 2 |

Each owner required an independent published JAR matching the selected plugin's
SHA-256 **and** byte length, under its actual module/platform/argument identity.
The recorded candidate version was an input to this automated replay, not a
new release investigation or adoption recommendation.

Explicit reference leads came from the executed effective settings. The implicit
Compose lead came from the [official Toolchain source at the executed version's
immutable commit](https://github.com/JetBrains/kotlin-toolchain/blob/f53674bce744f0b5e9ff235110dcc1d565d2c114/sources/frontend/schema/src/org/jetbrains/amper/frontend/kotlin/CompilerPluginConfig.kt).
The collector verified Git blob/body identities and interpreted a narrow mapping
form. Configuration and filenames alone established no owner.

## Cost and bounds

The stage ran at 08:14:18–08:14:22 UTC on November 29 in 4.769 seconds. Five
assessment HTTP requests fetched the official commit/source and three distinct
JAR references. Shared requests served both phases; artifact bodies totalled
13,531,327 bytes. There were no provider failures or native workers.

The replay used a 180-second/12-request budget, existing per-request transport
limits and the explicitly selected supported Maven endpoint. The implementation
caps settings at 1 MiB, source at 64 KiB, unique roots at 16 across two phases,
artifact bodies at 8 MiB each and aggregate reference bodies at 32 MiB. It
reserves a full body allowance before each artifact request. Normal assessment
ordering keeps both advisory batches and shared finding records ahead of plugin
references; optional archive checksum leads follow. No fallback or new resolver
was introduced.

## Evidence and limits

- Main: `f3d66bcd83c8b5c87c0dc4073adba2c26337f073` (PR #140).
- Original packet: `d663b664de12519f22638e01ff80865d409aa089d4cf1d044edaa04dc3796381`.
- Retained qualification result: `a9deab3b7efe47473782d280da406844a1bbcca83146d822569aa6748cc07e39`.
- Tested source snapshot: `9212cca585f153d40962dc23717656e6c273e1768d9c491f43377cd5e26b0a76`.
- Stage proof: `18c5f986a06782be30d8a2b468c9b42861f6dd20b46df7b01c56c08210fa17ef`.

Packet/native/phase evidence identities were verified. Older provenance inputs
were supplemented only with separately retained settings and executed version
from the same bound phase. Originals were read without modification. Proof,
source/index and output hashes were verified before adding this record. Raw
source, JAR bodies, scoped bindings and logs remain ignored evidence.

Fifteen focused contracts cover binary bodies, mapping/source identities,
scoped conflicts, ambiguous owners, differing hashes/lengths, phase separation,
budgets, unsupported roots and advisory/reference ordering. Full local and
hosted results are recorded on the implementation PR.

Published plugin-byte identity is separate from the observed delegated-resolver
join. It does not establish transitive plugin graphs, plugin activation or
complete target classpaths. Unassigned archives, shaded/native bundle internals,
service ownership, source-format and catalog gaps remain. No advisory freshness,
old risk approval, physical-device acceptance or retirement was renewed.
Manual new-release assessments remain gated.
