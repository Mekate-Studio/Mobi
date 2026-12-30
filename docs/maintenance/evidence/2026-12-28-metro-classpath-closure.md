# Metro selected classpath closure

The replay used the sealed Metro 1.5.0 → 1.6.1 native captures and exact
five-file patch from assessment `86c9d80b653c21b6f6e616cd756eb626`. It reused
the Kotlin 2.5.0 compiler range chunks and Swift exporter publisher JAR from
assessment `cf89915afec322dec292240087444723`. Both Metro phases selected the
final Kotlin 2.5.0 compiler, so both matched the final Kotlin publisher proof
by exact path, size and digest.

| Replayed evidence | Baseline | Candidate |
| --- | ---: | ---: |
| Explicit paths verified | 279 of 279 | 279 of 279 |
| JVM compiler invocations with implicit inputs matched | 12 | 12 |
| Kotlin/Native invocations with bundled inputs matched | 8 | 8 |
| Swift exporter compile bindings matched | 8 of 8 | 8 of 8 |
| Swift exporter runtime bindings matched | 18 of 18 | 18 of 18 |
| Selected plugins matched | 2 | 2 |

The replay rederived selected arguments from the sealed traces and effective
settings. It matched SDK and publisher evidence, selected AAR members, local
producer outputs, default-library settings, and compiler and host runtime
inputs against each Metro phase. It independently reconstructed both closure
results from the captured qualification.

The coordinator was killed after the baseline checkpoint. Missing candidate
compiler traces, an altered retained compiler range chunk, and an altered
Swift exporter body were refused in disposable copies. Resume revalidated the
saved baseline and completed the candidate. A repeat invocation verified both
receipts. All checks used refresh ledger `df3e17f2f337260aaf626b8924ff8494` at
**40 of 384 requests and 12,600,727 of 268,435,456 bytes**, with zero added
requests or bytes. The original provider ledgers and deadline were preserved.

This closes classpath ownership for the captured Metro pair. The separate
embedded-content ownership and source-impact gaps remain open.

[Fresh Metro publisher and advisory evidence](2026-12-28-metro-security-refresh.md)
