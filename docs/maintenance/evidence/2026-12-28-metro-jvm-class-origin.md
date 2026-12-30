# Metro compiler factory JVM class origin

The assessment replayed the captured Mobi `shared-core` Android main Kotlin
compile for Metro 1.5.0 and 1.6.1 on Kotlin 2.5.0. It verified the Android
SDK and Java inputs, reconstructed the exact Kotlin compiler JAR from
retained publisher ranges, and compiled the three captured Mobi source
files using verified compiler and library bytes. Both compiles succeeded.

| Phase | Factory observed in the registrar selection path | Defining JAR reported by HotSpot |
| --- | --- | --- |
| Baseline | `k250_dev_10106.CompatContextImpl$Factory` | `compiler-1.5.0.jar` |
| Candidate | `k250.CompatContextImpl$Factory` | `compiler-1.6.1.jar` |

HotSpot reported the location that defined each factory class. JFR recorded
the corresponding attempt to create the context in the same JVM. The
assessment matched the logged JAR to its publisher bytes and the input in
the captured Mobi invocation. Other factory classes also appeared in the
class-load logs. The recorded calls identify which factory was observed in
the compiler registrar's selection path.

The coordinator was killed after the baseline checkpoint. Resume refused a
missing JFR recording and an alternate JAR origin even after the local
class-load receipt was re-hashed. With the genuine witness restored, resume
reverified the baseline and compiled the candidate. The original ledger
remained byte-for-byte identical through resume. It charged **1 of 384
requests and 1,577,052 of 268,435,456 bytes** for the captured
`kotlinx-coroutines-core-jvm:1.11.0` JAR, which both phases reused.

Run `b3cdfe57bed69946a55559793be47af2` recorded packet SHA-256
`e450f31f4d66cc06a8b58319d9540fd622aeb7def653757497b698f6284d0fba`.
The direct origin claim covers the focused Android compiler replays.
Direct class origin for the retained iOS invocations and the broader
source-impact stage remain open.

[Prior Metro compiler service impact replay](2026-12-28-metro-compiler-service-impact.md)
