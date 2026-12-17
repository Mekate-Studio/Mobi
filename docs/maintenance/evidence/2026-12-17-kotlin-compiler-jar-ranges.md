# Selected Kotlin compiler JAR bytes

The retained Kotlin run recorded a 404 for each compiler JAR's SHA-256
sidecar. In a scoped local verification, the configured Maven mirror returned
eight contiguous HTTP 206 responses per version. Every range agreed on the
object size and strong ETag for its phase. The independently streamed
SHA-256 and byte count matched each selected JAR and archive observation.

| Phase | Selected version | Bytes | SHA-256 |
| --- | --- | ---: | --- |
| Baseline | `2.5.0-RC` | 59,195,768 | `86c16fa65ce4e474d2b7b1100c3a26bac1d17c089a66178717190383c3ab2eb2` |
| Candidate | `2.5.0` | 59,197,151 | `16f389272d6bfd2a02dde9b2f5b99048de8a55ffa03877accb45ec46fba15b81` |

The verifier charged 118,392,919 bytes for 16 requests. The four batches
charged 33,554,432, 25,641,336, 33,554,432 and 25,642,719 bytes, within the
existing 32 MiB batch and 128 MiB publication limits. Before the proof, two
one-byte probes confirmed range support. The proof covers these retained
captures. Receipt reuse in a full assessment and broader provenance and
security coverage remain open.
[Baseline publication](https://maven-central.storage-download.googleapis.com/maven2/org/jetbrains/kotlin/kotlin-compiler-embeddable/2.5.0-RC/kotlin-compiler-embeddable-2.5.0-RC.jar)
and [candidate publication](https://maven-central.storage-download.googleapis.com/maven2/org/jetbrains/kotlin/kotlin-compiler-embeddable/2.5.0/kotlin-compiler-embeddable-2.5.0.jar).

- Retained packet `edc182fb58cd7c5614be32ca3b34a46403e7e50254e2822af6e0b590b47cf49b`.
- Retained native run `fb4eb8e9b65495edfe46b70460d4cbd6`.
- Scoped result `e82c79c84c15ccaf20617ada18dfd038351ca2f806635277e0649dfcaee0cf3e`.
