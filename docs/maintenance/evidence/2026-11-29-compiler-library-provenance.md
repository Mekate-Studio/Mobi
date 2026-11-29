# Compiler library publication stage — November 29, 2026

The collector ran automatically over both bound retained compiler-input sets
from the [November 26 assessment](2026-11-26-automated-release-assessment.md),
with live publication and advisory requests. This is a scoped stage result;
the overall assessment prerequisite remains **incomplete**.

## Actual paired coverage

| Observation | Baseline | Candidate |
| --- | ---: | ---: |
| Explicit input paths | 278 | 278 |
| Supported publication leads | 260 | 260 |
| Independently verified input files | 45 | 45 |
| Direct-file publication bindings | 21 | 21 |
| Published AAR `classes.jar` member bindings | 24 | 24 |
| Previously unassigned archive matches with publication evidence | 29 | 29 |
| Conservative library-coordinate advisory queries | 195 | 195 |
| Verified input/query bindings | 45 | 45 |

Direct files use published SHA-256 correspondence or exact published artifact
bytes. Extracted members use independently downloaded AAR member hashes and
sizes. Publication leads follow the [Maven repository layout](https://maven.apache.org/repositories/layout.html);
the supported member is part of the [documented AAR structure](https://developer.android.com/studio/projects/android-library#aar-contents).
Original ordered invocation/target identities remain bound to the result.

Both advisory query sets completed before publication requests. No findings
were returned for this coordinate-lead subset. This does not clear the wider
Toolchain/compiler runtime graph, plugins, shaded/native contents, prior risk
packet or unknown inputs. Verified publication matches and observed resolver
ownership remain separate authorities; complete classpaths are not established.

## Cost and remaining gaps

The replay ran at 11:01:14–11:01:25 UTC in 10.382 seconds, with 34 HTTP requests
across both phases and zero native workers. Shared publications and equal
query batches were reused only within this run. Twenty-nine publication
references were collected. Two SHA-256 sidecars returned HTTP 404:
`com.google.guava:failureaccess:1.0.3` and
`javax.annotation:javax.annotation-api:1.3.2`.

The pair charged 25,211,085 reference bytes, including two conservative 8-MiB
failure allowances. One selected publication was deferred by the byte reserve;
later publications remained deferred by the 32-publication limit. Per phase,
212 inputs were publication-budget-deferred, one was byte-budget-deferred and
two lacked the checksum reference. Eighteen inputs had no usable lead: fourteen
cleaned outputs, three native KLib classifier forms and one nested repackaged
JAR. The old unbound SDK arguments and implicit-input/owner gaps remain visible.

Bounds were 240 seconds for the proof, 180 seconds/128 requests for its provider
stage, 32 publications, 32 MiB charged bodies, 8 MiB/body and 4 KiB/checksum.
AAR inspection retains the 10-second process deadline, 4,096-entry limit and
8-MiB member cap. No fallback registry, weaker digest or guessed transform was
used. Raw bodies, requirements and per-input/per-archive records remain ignored.

## Evidence bindings

- Main: `037f1db44f8f168ef7e3023567fa31608788bfd0` (PR #142).
- Original packet: `d663b664de12519f22638e01ff80865d409aa089d4cf1d044edaa04dc3796381`.
- Retained qualification result: `a9deab3b7efe47473782d280da406844a1bbcca83146d822569aa6748cc07e39`.
- Tested source snapshot: `77450c8ca50fb0ea124ffb6d6fab05200962eefed897bfce893e0981e8736499`.
- Stage proof: `58a3911bb9cf0aeaa6d35625cb84bfa91b6de64acffb1cd011d0726039d34ff2`.
- Proof file SHA-256: `892284b9fccfa74f896ba1ecce58ec5c5d973f27d4c50797b28e0c00aa3feb09`.
- Baseline security receipt: `62c33c48db91f8ea46b63204003a7dca01370825ab9a4ab761309313b76af34b`.
- Candidate security receipt: `2dfa8b19b329650eb410703a29b74612f906ab0f95fbf93654857e7f113a62f0`.

Original packet/native/phase/input identities, provider bodies, proof, receipts,
source and index were verified before adding this dated record. An earlier
trial was rejected after checklist bookkeeping changed its source snapshot;
only the subsequent frozen-source proof above is credited. Originals were not
modified. Fourteen focused contracts, all 28 pinned contract suites, static
quality and strict OpenSpec validation passed; full native/hosted receipts are
recorded on the implementation PR. This stage renews no old packet freshness,
approval, device/delivery acceptance or retirement. Manual new-release
assessment remains gated.
