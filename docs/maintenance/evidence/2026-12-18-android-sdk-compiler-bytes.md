# Compiler bytes for the selected Android SDK JAR

The Android and shared test job and Android Debug build passed for both
Kotlin phases. The compiler evidence covered every captured Kotlin invocation
whose classpath selected the Android 37.0 SDK JAR.

| Phase | Kotlin | Verified invocations | Index mappings | Entry mappings | Cached index lookups |
| --- | --- | ---: | ---: | ---: | ---: |
| Baseline | 2.5.0-RC | 11 of 11 | 11 | 10 | 1 |
| Candidate | 2.5.0 | 11 of 11 | 11 | 10 | 2 |

The compiler read a 43,044,472-byte archive with SHA-256
`bf1b4387cc7ca94fc6ef684f040d9d16fbf16248e181819f020736ea2053f177`.
The managed reader streams each full mapping through a fixed 64 KiB buffer,
hashes the bytes it passes to Kotlin, and releases the unlinked temporary file
when the mapping is released. The existing 64 MiB SDK member ceiling applies.
Each receipt binds to the module argument, process, and compiler span. Cached
lookups require the earlier matching index receipt in that process. This
distinguishes overlapping compilations in the same Toolchain JVM.

The replay matched Google’s published revision 2 member using both retained
publisher bodies from the sealed packet. It made zero live assessment-provider
requests. The existing Android resource JAR proof also matched in both phases.
Refusal contracts cover a missing selected span, changed bytes, a different
compiler process or module, and a cached lookup without an earlier index. This
closes the SDK JAR timing gap for these captures. Compiler output directories,
local KLibs, and broader classpath and security coverage remain open.

- Paired SDK proof `7d2546afbe9cd5dba09bdd6a4a85c3ab2a8cdc8c8ffb9fe5b8432908a7644619`.
- Publisher packet `e6c71137590b9dfe6a99425fb5cae5aebb7897975b02995e2b0c58a79eb49d97`.
