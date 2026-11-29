# Explicit compiler input stage — November 29, 2026

The new classpath collector was replayed automatically over both retained
phases of the [November 26 assessment](2026-11-26-automated-release-assessment.md).
It identifies explicit input arguments and byte matches while preserving
missing evidence. The overall result remains **incomplete**.

## Actual retained-input coverage

| Observation | Baseline | Candidate |
| --- | ---: | ---: |
| Invocation records | 20 | 20 |
| Android / iOS Simulator / JVM | 11 / 8 / 1 | 11 / 8 / 1 |
| Unique normalized explicit input paths | 278 | 278 |
| Paths with retained file fingerprints | 264 | 264 |
| Cleaned output paths without fingerprints | 14 | 14 |
| Unbound SDK argument occurrences | 11 | 11 |
| Inputs matching an observed named resolver owner | 3 | 3 |
| Scanned archives matching explicit input bytes | 37 | 37 |
| Matches from the previously unassigned archive set | 32 | 32 |

The 32 matches establish observed explicit compiler-argument byte correspondence
for part of the prior 689 unassigned archives. They do not establish Maven
ownership or irrelevance of the other downloads: compiler/build-tool runtime
inputs and implicit libraries remain separate surfaces. Conflicting embedded
claims retain their original provenance limits.

The retained input files total 260,191,364 baseline bytes and 260,205,602
candidate bytes. Ordered references include 746 classpath, 224 native-library,
six friend and one include occurrence per phase. Repeated paths retain their
positions. The JVM export tool is classified from its executed settings; the
historical default trace reader and original records were not rewritten.

## Live capture and boundaries

New assessments fingerprint explicit owned files/directories before workspace
cleanup, including the verified private SDK copy. Contracts exercise that live
path. The older retained records lack six output directories, seven KLib outputs
and one JAR output; their SDK argument paths were not normalized or fingerprinted
by the old producer. This replay neither recreates nor guesses those bytes.

JVM classpath splitting follows the [official Kotlin compiler reference](https://kotlinlang.org/docs/compiler-reference.html#classpath-path-cp-path).
Native repeated library arguments follow the [selected compiler's argument schema](https://github.com/JetBrains/kotlin/blob/v2.5.0-RC/compiler/arguments/src/org/jetbrains/kotlin/arguments/description/NativeCompilerArguments.kt).
Only supported single-path friend/include forms are interpreted; unfamiliar
lists, argfiles and ambiguous target declarations remain incomplete. JDK/cache
controls are recorded separately and are never recursively treated as selected
libraries. Directory digests have a distinct declared format. These are
post-build fingerprints, not compile-time read tracing or complete classpaths.

Interpretation limits are 32 MiB, 2,048 calls, 8,192 references and 1,024 unique
inputs. Live capture is bounded to 30 seconds, 256 MiB per file, 512 MiB total
and 20,000 entries. Symlinks and metadata drift deny fingerprint credit; the
completion check also detects mutation hidden by overlapping input trees.

## Evidence bindings

The replay ran at 09:22:44–09:22:45 UTC in 0.378 seconds under a 30-second
stage limit, with zero provider requests and zero native workers.

- Main: `6bc427b951e9e8bf0026732f324e3b367e42dfcd` (PR #141).
- Original packet: `d663b664de12519f22638e01ff80865d409aa089d4cf1d044edaa04dc3796381`.
- Retained qualification result: `a9deab3b7efe47473782d280da406844a1bbcca83146d822569aa6748cc07e39`.
- Tested source snapshot: `9d0a58f7d9953441adc70eb88571612a5e2269f99ed316fe11abd7d4b2c9f696`.
- Stage proof: `4e1e6cec1590b336d10c41f672080d75d3ef620cd5b975bdae5b1b530c841a48`.

Original packet/native/phase/trace/settings/fingerprint identities were verified.
The proof, source/index and output hashes were verified before this record was
added. Originals were read without modification; raw captures and observations
remain ignored evidence. Fifteen focused contracts pass; normal local/hosted
results are recorded on the implementation PR.

Missing outputs/SDK evidence, unresolved owners, implicit/complete target
classpaths, shading/native internals, service consumption and source/catalog
coverage keep the automation prerequisite open. No advisory freshness, old risk
approval, device acceptance or retirement was renewed. Manual new-release
assessments remain gated.
