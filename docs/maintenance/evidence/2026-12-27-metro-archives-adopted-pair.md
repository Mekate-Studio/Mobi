# Metro release archives and the adopted Mobi pair

The local Metro 1.4.5 → 1.5.0 replay matched ten Maven Central archives
against the sizes and SHA-256 digests in their published Gradle module
metadata. The root runtime metadata points to the exact JVM and Apple
variants at each version, and their metadata links back to the root.
The packet joins the archives and POMs by publisher and release version
and binds each release to the resolved Git tag and source interval.
The binding covers published bytes and release identity. A build attestation
linking the archive bytes directly to the Git commit remains outside this evidence.

| Published archive | Metro 1.4.5 | Metro 1.5.0 | Digest across releases |
| --- | ---: | ---: | --- |
| Compiler plugin JAR | 5,966,028 bytes | 6,169,094 bytes | Changed |
| Common runtime metadata JAR | 56,728 bytes | 56,728 bytes | Identical |
| JVM runtime JAR | 155,776 bytes | 155,776 bytes | Identical |
| iOS ARM64 runtime KLIB | 147,474 bytes | 147,473 bytes | Changed |
| iOS Simulator ARM64 runtime KLIB | 147,540 bytes | 147,539 bytes | Changed |

[Metro 1.4.5 release evidence](2026-12-27-metro-historical-interval.md) ·
[Metro 1.4.5 runtime module metadata](https://repo.maven.apache.org/maven2/dev/zacsweers/metro/runtime/1.4.5/runtime-1.4.5.module) ·
[Metro 1.5.0 runtime module metadata](https://repo.maven.apache.org/maven2/dev/zacsweers/metro/runtime/1.5.0/runtime-1.5.0.module)

The replay verified the retained Kotlin qualification packet
`cf89915afec322dec292240087444723` and matched all nine candidate manifest
hashes to the adopted Mobi manifests. Native run
`2ce2a25c895019e3f157145e910614a0` passed the Android and iOS simulator app
tests and Debug builds with Metro 1.5.0 and final Kotlin 2.5.0. The captured
compiler plugin, Android JVM runtime and iOS simulator runtime fingerprints
matched the published archives byte for byte.
[Retained Kotlin qualification](2026-12-27-kotlin-provider-budget-replay.md)

| Platform | Kotlin 2.5.0 invocations with the exact Metro compiler and runtime |
| --- | ---: |
| Android | 10 across five modules |
| iOS ARM64 simulator | 4 across four modules |

This verifies the pair for Mobi's observed Android and iOS simulator checks.
Publisher guidance in the tag still covers Kotlin 2.5.0-Beta2. The device
KLIB has a publication proof, while the app evidence covers the simulator.
[Metro 1.5.0 compatibility table](https://github.com/ZacSweers/metro/blob/ef9ddf2a5e16456bfbc4803cd87727b6cd9fad27/docs/compatibility.md)

The coordinator stopped after saving the first compiler archive at
23 requests and 8,543,509 bytes. Resume rejected an edited ledger counter.
Restoring it preserved the same deadline, receipts and budget, and the final
packet `cfeabe2eb825c0e046b65024aa4daa8b` verified at **40 of 384 requests**
and **15,791,403 of 268,435,456 bytes**. Offline controls refused a missing or
changed archive, stale receipts, a resealed publisher checksum change and
a resealed retained Mobi packet identity change. The restored packet
verified again. Raw receipts, archives and build evidence remain in local
ignored storage.
