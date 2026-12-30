# Metro protobuf metadata replay

The assessment bound the `metro_metadata.proto` blobs from the Metro 1.5.0
and 1.6.1 source endpoints to generated Wire classes in the exact publisher
compiler JARs selected by Mobi. It matched field tags, adapter types, Wire
labels, oneof membership, and numeric enum values. The proof records both
the generated message or enum class digest and the adapter class digest.

| Schema and publisher JAR | Generated classes | Fields | Enum values |
| --- | ---: | ---: | ---: |
| Metro 1.5.0 | 10 | 38 | 2 |
| Metro 1.6.1 | 11 | 42 | 6 |

Both phases rebuilt the captured Kotlin 2.5.0 iOS simulator compiles for
`shared-core`, `shared-feature-home`, `shared-feature-nearby-vehicle-map`,
and `shared-di`. The output KLibs from upstream modules were verified before
being used by dependent compiles. JFR and HotSpot class-load evidence tied
the following adapter calls to the selected compiler JAR in the same JVM.

- `shared-core` and both feature compiles encoded `MetroMetadata` and
  `InjectedClassProto`.
- `shared-di` compiled `SharedDependencies.kt`, decoded metadata from the
  upstream KLibs, and encoded `DependencyGraphProto` and
  `ProviderFactoryProto` for the graph.

The coordinator was killed after the baseline checkpoint. Resume refused a
missing consumer JFR recording and a re-sealed report with a changed
generated adapter digest. After restoring the genuine evidence, it
reverified the baseline and completed the candidate. The original ledger
stayed byte-for-byte identical with **0 of 384 provider requests and 0 of
268,435,456 bytes transferred**.

Run `cff6605725a12204f2214133627bf49c` recorded packet SHA-256
`f68404e182808ff156e1044e147141debd65eec397c01380475ca25d0676c51f`.
Generated protobuf ownership is verified for this pair. The observation
covers adapter execution, and field-level behavior and broader
source-impact findings remain open.

[Metro iOS simulator JVM class origin](2026-12-28-metro-ios-jvm-class-origin.md)
