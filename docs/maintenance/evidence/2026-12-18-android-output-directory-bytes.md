# Compiler bytes for selected Android output directories

The Android/shared tests and Android Debug build passed for both Kotlin
phases. The owned compiler probe supplied read-only snapshots of all six
selected Android Debug Kotlin output directories. Each snapshot matched
the corresponding executed producer's output and the post-build fingerprint.
The phase comparison also matched all six directory identities from the
earlier native qualification.

| Phase | Kotlin | Verified directories | Verified directory and consumer-span pairs | Android/shared tests |
| --- | --- | ---: | ---: | ---: |
| Baseline | 2.5.0-RC | 6 of 6 | 26 of 26 | 94 |
| Candidate | 2.5.0 | 6 of 6 | 26 of 26 | 94 |

The probe keeps the compiler's input order and uses the same snapshot wherever
one directory appears in both the classpath and friend arguments. It compares
the file paths, SHA-256 digests, executable bits, byte sizes, and entry counts
before and after the invocation. Each receipt binds to the module, Toolchain
process, and compiler span. The scope covers the exact directory bytes
supplied to Kotlin.

The six directory identities cover 730,603 bytes per phase. The probe copied
2,017,972 bytes per phase across all consumer pairs, using a local budget of
16 MiB and 2,048 entries per invocation. Both phases used zero assessment-provider
requests. The existing Android resource and SDK JAR proofs also matched.
Changed bytes, missing receipts, incorrect friend roles, and ambiguous
process or span bindings retain the directory provenance gap.

- Paired directory proof `635aab125b3a0fb01328f6a8d640f538b2859df477f2b28cbc4e38d5a49ae26e`.
- Earlier native qualification `f6031b9a38ea747dce8785afb4f77277`.
