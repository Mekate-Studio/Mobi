# Metro compiler factory JVM class origin on iOS

The assessment replayed the captured Mobi `shared-core` Kotlin/Native library
compile for `ios_simulator_arm64` on Metro 1.5.0 and 1.6.1 with Kotlin 2.5.0.
Each phase produced the simulator KLib from the captured Mobi source and
compiler arguments. The replay matched the retained Java runtime and
Kotlin/Native compiler JAR, and independently checked all 183 captured bundled
KLib identities per phase, including the standard library.

| Phase | Factory observed in the registrar selection path | Defining JAR reported by HotSpot |
| --- | --- | --- |
| Metro 1.5.0 | `k250_dev_10106.CompatContextImpl$Factory` | `compiler-1.5.0.jar` |
| Metro 1.6.1 | `k250.CompatContextImpl$Factory` | `compiler-1.6.1.jar` |

The class-load record and JFR factory call matched the same compiler JVM in
each phase. The assessment matched the defining JAR to its publisher bytes
and to the plugin argument in the captured simulator compilation.

The coordinator was killed after the baseline origin checkpoint. Resume
refused a missing JFR recording, a re-hashed log naming a different JAR, and
a changed bundled KLib. With the original evidence restored, it reverified the
baseline and recorded the candidate. The same ledger used **0 of 384 provider
requests and 0 of 268,435,456 bytes**. The compiler distribution and Maven
inputs came from retained local evidence, including the 291,209,946-byte
Kotlin/Native archive whose publisher digest was checked before extraction.

Run `948abe6da91a2bac0fc305bf1860e299` recorded packet SHA-256
`f3a702a37b468de2c424d95b3f4900a48b967a8bc03e8fcd0e7a099c6423cdbd`.
The origin proof covers these `shared-core` simulator compiles. The broader
source-impact stage remains incomplete.

[Metro Android JVM class origin](2026-12-28-metro-jvm-class-origin.md)
