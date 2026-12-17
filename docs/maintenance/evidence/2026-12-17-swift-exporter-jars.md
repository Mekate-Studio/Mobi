# Selected Swift exporter JAR bytes

Both SHA-256 sidecars returned 404 at the configured Maven Central endpoint.
The queue made one capture-sized fallback request per version. Each published
JAR matched the captured SHA-256 and length for its own Kotlin phase and bound
the corresponding selected archive.

| Phase | Selected version | Bytes | SHA-256 |
| --- | --- | ---: | --- |
| Baseline | `2.5.0-RC` | 11,527,103 | `9f2c4be874862ab53d8e03bc210cedcfb0a32a8356eac93789974f770d4b2731` |
| Candidate | `2.5.0` | 11,527,102 | `bffacac3da753f5d2a21afdbdef6a0fee690529bd49cb4f60253d83c77454474` |

The four requests charged 23,062,397 bytes in one batch, including both
4,096-byte sidecar reservations. The proof covers these retained captures.
Compiler JAR and wider provenance and security coverage remain open.
[Baseline publication](https://maven-central.storage-download.googleapis.com/maven2/org/jetbrains/kotlin/swift-export-embeddable/2.5.0-RC/swift-export-embeddable-2.5.0-RC.jar)
and [candidate publication](https://maven-central.storage-download.googleapis.com/maven2/org/jetbrains/kotlin/swift-export-embeddable/2.5.0/swift-export-embeddable-2.5.0.jar).

- Retained packet `edc182fb58cd7c5614be32ca3b34a46403e7e50254e2822af6e0b590b47cf49b`.
- Retained native run `fb4eb8e9b65495edfe46b70460d4cbd6`.
- Baseline provider receipt `61d3785cc0248cfb3236df3656a7f5bb1346b736d70095c57b7c6b68afe4086e`.
- Candidate provider receipt `b7aeb275062f24003509c78dd22e90f61b1f97c299d298e6bebaaa83736810ab`.
- Scoped result `920e1779bfc2a32eb85dff3810ff0523fc29d51f60422c71b56f1ca99d91cf24`.
